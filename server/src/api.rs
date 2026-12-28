// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! HTTP API (JSON): sign-in, account, room assignment, node directory,
//! health and metrics; plus the WebSocket entry of the realtime part.
//! Endpoints and errors are listed in docs/PROTOCOL.md.

use std::net::{IpAddr, SocketAddr};
use std::sync::Arc;
use std::time::Duration;

use axum::Json;
use axum::Router;
use axum::body::Bytes;
use axum::extract::ws::WebSocketUpgrade;
use axum::extract::{ConnectInfo, DefaultBodyLimit, FromRequest, FromRequestParts, Request, State};
use axum::http::request::Parts;
use axum::http::{HeaderMap, HeaderValue, StatusCode, header};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post};
use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use serde_json::json;
use tower_http::limit::RequestBodyLimitLayer;
use tower_http::set_header::SetResponseHeaderLayer;
use tower_http::timeout::TimeoutLayer;
use tower_http::trace::TraceLayer;

use crate::auth::{self, AUD_API, AUD_REALTIME, Keys, Ticket, ct_eq, now_secs};
use crate::config::Config;
use crate::db::{Account, Db, RefreshUse};
use crate::directory::{AssignError, Directory, Heartbeat, JoinKind};
use crate::metrics::Metrics;
use crate::protocol::PROTOCOL;
use crate::ratelimit::{Bucket, KeyedLimiter, client_key, site_key};
use crate::realtime::{MAX_MESSAGE, Realtime, Reject};
use crate::world::World;

pub struct Limits {
    /// Sign-ins per client (IPv4 address, IPv6 /64).
    pub auth: KeyedLimiter<IpAddr>,
    /// Sign-ins per IPv6 site (/48).
    pub auth_site: KeyedLimiter<IpAddr>,
    /// New accounts, all clients together: caps how fast a flood of sign-ups
    /// from many addresses can grow the database.
    pub signups: std::sync::Mutex<Bucket>,
    pub join: KeyedLimiter<String>,
    /// New group rides per account (each holds a code for 30 minutes).
    pub groups: KeyedLimiter<String>,
}

impl Default for Limits {
    fn default() -> Self {
        Limits {
            auth: KeyedLimiter::per_minute(20.0, 10.0),
            auth_site: KeyedLimiter::per_minute(120.0, 60.0),
            signups: std::sync::Mutex::new(Bucket::new(300.0 / 3600.0, 100.0)),
            join: KeyedLimiter::per_minute(30.0, 10.0),
            groups: KeyedLimiter::per_minute(0.2, 3.0),
        }
    }
}

impl Limits {
    /// Forgets the buckets of clients that went quiet.
    pub fn prune(&self) {
        self.auth.prune();
        self.auth_site.prune();
        self.join.prune();
        self.groups.prune();
    }

    fn sign_in_allowed(&self, ip: IpAddr) -> bool {
        self.auth.check(&client_key(ip)) && site_key(ip).is_none_or(|k| self.auth_site.check(&k))
    }
}

pub struct AppState {
    pub config: Config,
    pub keys: Arc<Keys>,
    pub world: Arc<World>,
    pub metrics: Arc<Metrics>,
    pub db: Option<Db>,
    pub directory: Option<Arc<Directory>>,
    pub realtime: Option<Arc<Realtime>>,
    pub limits: Limits,
}

type Shared = Arc<AppState>;

pub fn router(state: Shared) -> Router {
    // Node-to-node endpoints exist only where realtime nodes report to this
    // node (an API node with a service token); elsewhere they are 404.
    let internal = state.config.role.has_api() && state.config.service_token.is_some();
    let mut http = Router::new()
        .route("/v1/info", get(info))
        .route("/v1/auth/device", post(auth_device))
        .route("/v1/auth/refresh", post(auth_refresh))
        .route("/v1/auth/logout", post(auth_logout))
        .route("/v1/me", get(me_get).patch(me_patch).delete(me_delete))
        .route("/v1/rides/join", post(join))
        .route("/healthz", get(|| async { "ok" }))
        .route("/readyz", get(ready))
        .route("/metrics", get(metrics));
    if internal {
        http = http.route("/internal/v1/heartbeat", post(heartbeat)).route("/internal/v1/key", get(public_key));
    }
    let http = http.layer(TimeoutLayer::with_status_code(StatusCode::REQUEST_TIMEOUT, Duration::from_secs(10)));
    Router::new()
        .route("/v1/realtime", get(realtime))
        .merge(http)
        .layer(DefaultBodyLimit::max(16 * 1024))
        .layer(RequestBodyLimitLayer::new(16 * 1024))
        .layer(SetResponseHeaderLayer::if_not_present(header::X_CONTENT_TYPE_OPTIONS, HeaderValue::from_static("nosniff")))
        .layer(TraceLayer::new_for_http())
        .with_state(state)
}

// --- Errors ------------------------------------------------------------------------

/// A JSON request body. A body that does not parse is answered like every
/// other error (`{"error": "bad_request"}`), without the parser's message.
pub struct ApiJson<T>(pub T);

impl<T: DeserializeOwned, S: Send + Sync> FromRequest<S> for ApiJson<T> {
    type Rejection = ApiError;

    async fn from_request(req: Request, state: &S) -> Result<Self, Self::Rejection> {
        match Json::<T>::from_request(req, state).await {
            Ok(Json(v)) => Ok(ApiJson(v)),
            Err(rejection) => Err(match rejection.status() {
                StatusCode::PAYLOAD_TOO_LARGE => ApiError::new(StatusCode::PAYLOAD_TOO_LARGE, "too_large"),
                StatusCode::UNSUPPORTED_MEDIA_TYPE => ApiError::new(StatusCode::UNSUPPORTED_MEDIA_TYPE, "content_type"),
                _ => ApiError::new(StatusCode::BAD_REQUEST, "bad_request"),
            }),
        }
    }
}

pub struct ApiError {
    status: StatusCode,
    code: &'static str,
    extra: Option<serde_json::Value>,
}

impl ApiError {
    fn new(status: StatusCode, code: &'static str) -> ApiError {
        ApiError { status, code, extra: None }
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        let mut body = json!({ "error": self.code });
        if let (Some(extra), Some(obj)) = (self.extra, body.as_object_mut())
            && let Some(e) = extra.as_object()
        {
            obj.extend(e.clone());
        }
        let mut r = (self.status, Json(body)).into_response();
        r.headers_mut().insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
        r
    }
}

impl From<anyhow::Error> for ApiError {
    fn from(e: anyhow::Error) -> Self {
        tracing::error!(error = %e, "internal error");
        ApiError::new(StatusCode::INTERNAL_SERVER_ERROR, "internal")
    }
}

fn bad(code: &'static str) -> ApiError {
    ApiError::new(StatusCode::BAD_REQUEST, code)
}

fn unauthorized(code: &'static str) -> ApiError {
    ApiError::new(StatusCode::UNAUTHORIZED, code)
}

fn too_many(m: &Metrics) -> ApiError {
    Metrics::inc(&m.rate_limited_total);
    ApiError::new(StatusCode::TOO_MANY_REQUESTS, "rate_limited")
}

fn api_parts(s: &AppState) -> Result<&Db, ApiError> {
    s.db.as_ref().ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "not_found"))
}

// --- Helpers -----------------------------------------------------------------------

fn bearer(headers: &HeaderMap) -> Option<&str> {
    headers.get(header::AUTHORIZATION)?.to_str().ok()?.strip_prefix("Bearer ").map(str::trim)
}

/// The client address: the socket peer, or the right-most `X-Forwarded-For`
/// entry when the peer is a trusted reverse proxy.
fn client_ip(s: &AppState, peer: SocketAddr, headers: &HeaderMap) -> IpAddr {
    let ip = peer.ip();
    if s.config.trusted_proxies.contains(&ip)
        && let Some(xff) = headers.get("x-forwarded-for").and_then(|v| v.to_str().ok())
        && let Some(last) = xff.rsplit(',').next()
        && let Ok(real) = last.trim().parse()
    {
        return real;
    }
    ip
}

/// The signed-in account of a request (access token).
pub struct Auth(pub String);

impl FromRequestParts<Shared> for Auth {
    type Rejection = ApiError;

    async fn from_request_parts(parts: &mut Parts, s: &Shared) -> Result<Self, Self::Rejection> {
        let token = bearer(&parts.headers).ok_or_else(|| unauthorized("no_token"))?;
        let claims = s.keys.verify(token, AUD_API).map_err(|_| unauthorized("bad_token"))?;
        Ok(Auth(claims.sub))
    }
}

#[derive(Serialize)]
struct Session {
    access_token: String,
    expires_in: u64,
    refresh_token: String,
    account: Account,
}

async fn issue_session(s: &AppState, db: &Db, account: Account, family: Option<String>) -> Result<Response, ApiError> {
    let (access, _) = s.keys.issue(&account.id, AUD_API, s.config.access_ttl.as_secs(), None)?;
    let refresh = auth::random_id(32);
    let family = family.unwrap_or_else(|| auth::random_id(12));
    let expires = (now_secs() + s.config.refresh_ttl.as_secs()) as i64;
    db.store_refresh(&auth::refresh_hash(&refresh), &account.id, &family, expires).await?;
    db.touch(&account.id, now_secs() as i64).await?;
    Metrics::inc(&s.metrics.auth_ok_total);
    let body = Session { access_token: access, expires_in: s.config.access_ttl.as_secs(), refresh_token: refresh, account };
    let mut r = Json(body).into_response();
    r.headers_mut().insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    Ok(r)
}

// --- Handlers -------------------------------------------------------------------

async fn info(State(s): State<Shared>) -> Json<serde_json::Value> {
    let mut v = json!({
        "protocol": PROTOCOL,
        "maps": s.world.versions(),
        "tick_hz": s.config.tick_hz,
        // Where the source of this server is (AGPL-3.0, section 13): a changed server names its own.
        "source": env!("CARGO_PKG_REPOSITORY"),
    });
    if let Some(d) = &s.directory {
        v["online"] = json!(d.online());
    }
    Json(v)
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct DeviceAuth {
    device_id: String,
    secret: String,
    #[serde(default)]
    name: Option<String>,
}

fn valid_device_id(id: &str) -> bool {
    (16..=64).contains(&id.len()) && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

async fn auth_device(
    State(s): State<Shared>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    ApiJson(req): ApiJson<DeviceAuth>,
) -> Result<Response, ApiError> {
    let db = api_parts(&s)?;
    if !s.limits.sign_in_allowed(client_ip(&s, peer, &headers)) {
        return Err(too_many(&s.metrics));
    }
    if !valid_device_id(&req.device_id) {
        return Err(bad("device_id"));
    }
    let secret = auth::unb64(&req.secret).filter(|b| b.len() == 32).ok_or_else(|| bad("secret"))?;
    let hash = auth::device_secret_hash(&req.device_id, &secret);
    let account = match db.device(&req.device_id).await? {
        Some((account_id, stored)) => {
            if !ct_eq(&stored, &hash) {
                Metrics::inc(&s.metrics.auth_failed_total);
                return Err(unauthorized("auth_failed"));
            }
            db.account(&account_id).await?.ok_or_else(|| unauthorized("auth_failed"))?
        }
        None => {
            let name = req.name.as_deref().and_then(crate::text::display_name).ok_or_else(|| bad("name"))?;
            if !s.limits.signups.lock().unwrap().take() {
                return Err(too_many(&s.metrics));
            }
            let a = db.create_account(&name, &req.device_id, &hash, now_secs() as i64).await.map_err(|e| {
                if e.to_string().contains("UNIQUE") { ApiError::new(StatusCode::CONFLICT, "retry") } else { ApiError::from(e) }
            })?;
            Metrics::inc(&s.metrics.accounts_created_total);
            a
        }
    };
    issue_session(&s, db, account, None).await
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RefreshReq {
    refresh_token: String,
}

async fn auth_refresh(
    State(s): State<Shared>,
    ConnectInfo(peer): ConnectInfo<SocketAddr>,
    headers: HeaderMap,
    ApiJson(req): ApiJson<RefreshReq>,
) -> Result<Response, ApiError> {
    let db = api_parts(&s)?;
    if !s.limits.sign_in_allowed(client_ip(&s, peer, &headers)) {
        return Err(too_many(&s.metrics));
    }
    if req.refresh_token.len() > 128 {
        return Err(bad("refresh_token"));
    }
    match db.use_refresh(&auth::refresh_hash(&req.refresh_token), now_secs() as i64).await? {
        RefreshUse::Valid { account_id, family } => {
            let account = db.account(&account_id).await?.ok_or_else(|| unauthorized("auth_failed"))?;
            issue_session(&s, db, account, Some(family)).await
        }
        RefreshUse::Reused => {
            Metrics::inc(&s.metrics.refresh_reuse_total);
            Metrics::inc(&s.metrics.auth_failed_total);
            tracing::warn!("refresh token used twice; its sign-in was revoked");
            Err(unauthorized("token_reused"))
        }
        RefreshUse::Invalid => {
            Metrics::inc(&s.metrics.auth_failed_total);
            Err(unauthorized("auth_failed"))
        }
    }
}

async fn auth_logout(State(s): State<Shared>, ApiJson(req): ApiJson<RefreshReq>) -> Result<StatusCode, ApiError> {
    let db = api_parts(&s)?;
    if let Some(family) = db.family_of(&auth::refresh_hash(&req.refresh_token)).await? {
        db.revoke_family(&family).await?;
    }
    Ok(StatusCode::NO_CONTENT)
}

async fn me_get(State(s): State<Shared>, Auth(id): Auth) -> Result<Json<Account>, ApiError> {
    let db = api_parts(&s)?;
    db.account(&id).await?.map(Json).ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "no_account"))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct MePatch {
    name: Option<String>,
    kit: Option<u8>,
    figure: Option<u8>,
    /// Sent by games from before the weight moved to the join: taken, not kept.
    #[serde(rename = "weight_kg")]
    _weight_kg: Option<serde::de::IgnoredAny>,
}

async fn me_patch(State(s): State<Shared>, Auth(id): Auth, ApiJson(req): ApiJson<MePatch>) -> Result<Json<Account>, ApiError> {
    let db = api_parts(&s)?;
    let name = match &req.name {
        Some(n) => Some(crate::text::display_name(n).ok_or_else(|| bad("name"))?),
        None => None,
    };
    if req.kit.is_some_and(|k| k > 15) {
        return Err(bad("kit"));
    }
    if req.figure.is_some_and(|f| f > 15) {
        return Err(bad("figure"));
    }
    db.update_account(&id, name.as_deref(), req.kit, req.figure)
        .await?
        .map(Json)
        .ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "no_account"))
}

async fn me_delete(State(s): State<Shared>, Auth(id): Auth) -> Result<StatusCode, ApiError> {
    let db = api_parts(&s)?;
    db.delete_account(&id).await?;
    tracing::info!("account deleted on request");
    Ok(StatusCode::NO_CONTENT)
}

/// Assumed when a game does not send the rider weight.
const DEFAULT_WEIGHT_KG: f32 = 75.0;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct JoinReq {
    map: String,
    map_version: String,
    protocol: u32,
    /// None: a public room; "new": start a group ride; otherwise a group code.
    #[serde(default)]
    group: Option<String>,
    /// For the plausibility checks of this ride; kept in memory only.
    #[serde(default)]
    weight_kg: Option<f32>,
}

async fn join(State(s): State<Shared>, Auth(id): Auth, ApiJson(req): ApiJson<JoinReq>) -> Result<Response, ApiError> {
    let db = api_parts(&s)?;
    let directory = s.directory.as_ref().ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "not_found"))?;
    if !s.limits.join.check(&id) {
        return Err(too_many(&s.metrics));
    }
    if req.protocol != PROTOCOL {
        return Err(ApiError { extra: Some(json!({ "protocol": PROTOCOL })), ..ApiError::new(StatusCode::UPGRADE_REQUIRED, "protocol") });
    }
    let map = s.world.map(&req.map).ok_or_else(|| bad("map"))?;
    if map.version != req.map_version {
        return Err(ApiError::new(StatusCode::CONFLICT, "map_version"));
    }
    if req.weight_kg.is_some_and(|w| !(30.0..=200.0).contains(&w)) {
        return Err(bad("weight_kg"));
    }
    let account = db.account(&id).await?.ok_or_else(|| unauthorized("no_account"))?;
    let kind = match req.group.as_deref().map(str::trim) {
        None | Some("") => JoinKind::Public,
        Some("new") => JoinKind::CreateGroup,
        Some(code) if code.len() <= 12 => JoinKind::Group(code.into()),
        Some(_) => return Err(bad("group")),
    };
    if matches!(kind, JoinKind::CreateGroup) && !s.limits.groups.check(&id) {
        return Err(too_many(&s.metrics));
    }
    let a = directory.assign(&req.map, kind).map_err(|e| match e {
        AssignError::NoNodes => ApiError::new(StatusCode::SERVICE_UNAVAILABLE, "no_capacity"),
        AssignError::UnknownGroup => ApiError::new(StatusCode::NOT_FOUND, "unknown_group"),
        AssignError::GroupMap(m) => ApiError { extra: Some(json!({ "map": m })), ..ApiError::new(StatusCode::CONFLICT, "group_map") },
        AssignError::Full => ApiError::new(StatusCode::CONFLICT, "group_full"),
    })?;
    let ticket = Ticket {
        node: a.node,
        room: a.room.clone(),
        map: a.map.clone(),
        code: a.code.clone(),
        name: account.name,
        kit: account.kit,
        figure: account.figure,
        weight: req.weight_kg.unwrap_or(DEFAULT_WEIGHT_KG),
    };
    let (token, _) = s.keys.issue(&id, AUD_REALTIME, s.config.ticket_ttl.as_secs(), Some(ticket))?;
    Metrics::inc(&s.metrics.joins_total);
    let body = json!({
        "ws_url": a.ws_url, "ticket": token, "room": a.room, "map": a.map, "code": a.code,
        "tick_hz": s.config.tick_hz, "expires_in": s.config.ticket_ttl.as_secs(),
    });
    let mut r = Json(body).into_response();
    r.headers_mut().insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    Ok(r)
}

fn service_ok(s: &AppState, headers: &HeaderMap) -> bool {
    match (&s.config.service_token, bearer(headers)) {
        (Some(want), Some(got)) => ct_eq(want.as_bytes(), got.as_bytes()),
        _ => false,
    }
}

async fn heartbeat(State(s): State<Shared>, headers: HeaderMap, body: Bytes) -> Result<StatusCode, ApiError> {
    // The token first: nothing of an unauthenticated request gets parsed.
    if !service_ok(&s, &headers) {
        return Err(unauthorized("service"));
    }
    let hb: Heartbeat = serde_json::from_slice(&body).map_err(|_| bad("heartbeat"))?;
    let directory = s.directory.as_ref().ok_or_else(|| ApiError::new(StatusCode::NOT_FOUND, "not_found"))?;
    if hb.rooms.len() > 10_000 || !(hb.ws_url.starts_with("ws://") || hb.ws_url.starts_with("wss://")) {
        return Err(bad("heartbeat"));
    }
    directory.heartbeat(hb);
    Ok(StatusCode::NO_CONTENT)
}

async fn public_key(State(s): State<Shared>, headers: HeaderMap) -> Result<Json<serde_json::Value>, ApiError> {
    if !service_ok(&s, &headers) || !s.keys.can_sign() {
        return Err(unauthorized("service"));
    }
    Ok(Json(json!({ "public_key": s.keys.public_b64() })))
}

async fn ready(State(s): State<Shared>) -> StatusCode {
    match &s.db {
        Some(db) if !db.ping().await => StatusCode::SERVICE_UNAVAILABLE,
        _ => StatusCode::OK,
    }
}

async fn metrics(State(s): State<Shared>, ConnectInfo(peer): ConnectInfo<SocketAddr>, headers: HeaderMap) -> Response {
    let allowed = match &s.config.metrics_token {
        Some(t) => bearer(&headers).is_some_and(|got| ct_eq(t.as_bytes(), got.as_bytes())),
        None => peer.ip().is_loopback(),
    };
    if !allowed {
        return StatusCode::FORBIDDEN.into_response();
    }
    if let Some(d) = &s.directory {
        let (nodes, _, _) = d.stats();
        let mut text = s.metrics.render();
        text.push_str(&format!("# HELP indora_nodes Live realtime nodes.\n# TYPE indora_nodes gauge\nindora_nodes {nodes}\n"));
        return ([(header::CONTENT_TYPE, "text/plain; version=0.0.4")], text).into_response();
    }
    ([(header::CONTENT_TYPE, "text/plain; version=0.0.4")], s.metrics.render()).into_response()
}

async fn realtime(State(s): State<Shared>, headers: HeaderMap, ws: WebSocketUpgrade) -> Response {
    let Some(rt) = s.realtime.clone() else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let Some(token) = bearer(&headers) else {
        Metrics::inc(&s.metrics.ws_rejected_total);
        return ApiError::new(StatusCode::UNAUTHORIZED, "no_ticket").into_response();
    };
    match rt.admit(token).await {
        Ok(adm) => ws.max_message_size(MAX_MESSAGE).max_frame_size(MAX_MESSAGE).on_upgrade(move |socket| rt.run(socket, adm)),
        Err(e) => {
            Metrics::inc(&s.metrics.ws_rejected_total);
            let (status, code) = match e {
                Reject::Ticket => (StatusCode::UNAUTHORIZED, "bad_ticket"),
                Reject::Reused => (StatusCode::UNAUTHORIZED, "ticket_used"),
                Reject::WrongNode => (StatusCode::MISDIRECTED_REQUEST, "wrong_node"),
                Reject::UnknownMap => (StatusCode::BAD_REQUEST, "map"),
                Reject::Full => (StatusCode::CONFLICT, "room_full"),
                Reject::Busy => (StatusCode::SERVICE_UNAVAILABLE, "busy"),
            };
            ApiError::new(status, code).into_response()
        }
    }
}
