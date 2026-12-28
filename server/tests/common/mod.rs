// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Helpers for the end-to-end tests: a server on a free port with an
//! in-memory database and a small test map, and real HTTP / WebSocket clients.

#![allow(dead_code)]

use std::time::Duration;

use futures_util::{SinkExt, StreamExt};
use indora_server::config::{Config, Role};
use indora_server::protocol::{self, RiderState};
use indora_server::world::World;
use indora_server::{Server, start_with_world};
use serde_json::{Value, json};
use tokio::net::TcpStream;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::{MaybeTlsStream, WebSocketStream};

pub const SERVICE_TOKEN: &str = "test-service-token-0123456789abcdef";

/// A 400 m square loop with one 10 % climb (map "test", version "v1").
pub fn world() -> World {
    let mut pts = Vec::new();
    for i in 0..20 {
        let d = i as f32 * 20.0;
        let (x, z) = match (d / 100.0) as i32 {
            0 => (d, 0.0),
            1 => (100.0, d - 100.0),
            2 => (300.0 - d, 100.0),
            _ => (0.0, 400.0 - d),
        };
        let y = if d <= 100.0 {
            d * 0.1
        } else if d >= 300.0 {
            (400.0 - d) * 0.1
        } else {
            10.0
        };
        pts.extend([(x * 10.0) as i32, (y * 10.0) as i32, (z * 10.0) as i32]);
    }
    let text = json!({"format": 1, "map": "test", "version": "v1", "step": 20.0,
        "routes": [{"id": "square", "length_cm": 40000, "points": pts}]})
    .to_string();
    let mut w = World::default();
    w.insert(World::parse(&text).unwrap());
    w
}

pub fn config(role: Role) -> Config {
    Config {
        role,
        bind: "127.0.0.1:0".parse().unwrap(),
        database: ":memory:".into(),
        key_file: None,
        service_token: Some(SERVICE_TOKEN.into()),
        tick_hz: 10,
        ..Config::default()
    }
}

pub async fn server() -> Server {
    start_with_world(config(Role::All), Some(world())).await.unwrap()
}

pub struct Client {
    pub base: String,
    pub http: reqwest::Client,
    pub device: String,
    pub secret: String,
    pub access: String,
    pub refresh: String,
    pub account: Value,
}

pub fn random_device() -> (String, String) {
    let id = format!("dev-{}", indora_server::auth::random_id(12));
    let secret = indora_server::auth::b64(&indora_server::auth::random_bytes::<32>());
    (id, secret)
}

pub async fn post(http: &reqwest::Client, url: &str, token: Option<&str>, body: Value) -> (u16, Value) {
    let mut req = http.post(url).json(&body);
    if let Some(t) = token {
        req = req.bearer_auth(t);
    }
    let r = req.send().await.unwrap();
    let status = r.status().as_u16();
    (status, r.json().await.unwrap_or(Value::Null))
}

impl Client {
    pub async fn sign_up(base: &str, name: &str) -> Client {
        let http = reqwest::Client::new();
        let (device, secret) = random_device();
        let (status, v) =
            post(&http, &format!("{base}/v1/auth/device"), None, json!({"device_id": device, "secret": secret, "name": name})).await;
        assert_eq!(status, 200, "sign up: {v}");
        Client {
            base: base.into(),
            http,
            device,
            secret,
            access: v["access_token"].as_str().unwrap().into(),
            refresh: v["refresh_token"].as_str().unwrap().into(),
            account: v["account"].clone(),
        }
    }

    pub async fn join(&self, group: Option<&str>) -> (u16, Value) {
        let mut body = json!({"map": "test", "map_version": "v1", "protocol": protocol::PROTOCOL});
        if let Some(g) = group {
            body["group"] = json!(g);
        }
        post(&self.http, &format!("{}/v1/rides/join", self.base), Some(&self.access), body).await
    }
}

pub type Ws = WebSocketStream<MaybeTlsStream<TcpStream>>;

pub async fn connect(ws_url: &str, ticket: &str) -> Result<Ws, u16> {
    let mut req = ws_url.into_client_request().unwrap();
    req.headers_mut().insert("authorization", format!("Bearer {ticket}").parse().unwrap());
    match tokio_tungstenite::connect_async(req).await {
        Ok((ws, _)) => Ok(ws),
        Err(tokio_tungstenite::tungstenite::Error::Http(r)) => Err(r.status().as_u16()),
        Err(e) => panic!("connect: {e}"),
    }
}

/// Next JSON control message (skips snapshots and pings).
pub async fn next_text(ws: &mut Ws) -> Value {
    loop {
        match tokio::time::timeout(Duration::from_secs(5), ws.next()).await.expect("timed out").expect("closed").unwrap() {
            Message::Text(t) => return serde_json::from_str(t.as_str()).unwrap(),
            Message::Close(f) => return json!({"closed": f.map(|f| u16::from(f.code))}),
            _ => {}
        }
    }
}

/// The first control message that matches `pred` (others are skipped).
pub async fn wait_for(ws: &mut Ws, what: &str, pred: impl Fn(&Value) -> bool) -> Value {
    for _ in 0..100 {
        let m = next_text(ws).await;
        if pred(&m) {
            return m;
        }
        assert!(m.get("closed").is_none(), "closed while waiting for {what}");
    }
    panic!("no {what}");
}

/// A roster that lists `name` as joined.
pub fn joined(m: &Value, name: &str) -> bool {
    m["t"] == "roster" && m["joined"].as_array().is_some_and(|j| j.iter().any(|r| r["name"] == name))
}

/// A roster that lists `id` as left.
pub fn left(m: &Value, id: u64) -> bool {
    m["t"] == "roster" && m["left"].as_array().is_some_and(|l| l.iter().any(|x| x.as_u64() == Some(id)))
}

/// Next snapshot (skips control messages).
pub async fn next_snapshot(ws: &mut Ws) -> Vec<(u16, RiderState)> {
    loop {
        if let Message::Binary(b) =
            tokio::time::timeout(Duration::from_secs(5), ws.next()).await.expect("timed out").expect("closed").unwrap()
        {
            return protocol::decode_snapshot(&b).unwrap().2;
        }
    }
}

/// The newest snapshot that arrives within `wait` (older ones are skipped).
pub async fn latest_snapshot(ws: &mut Ws, wait: Duration) -> Vec<(u16, RiderState)> {
    let mut last = Vec::new();
    let end = tokio::time::Instant::now() + wait;
    while let Ok(Some(Ok(m))) = tokio::time::timeout_at(end, ws.next()).await {
        if let Message::Binary(b) = m {
            last = protocol::decode_snapshot(&b).unwrap().2;
        }
    }
    last
}

pub async fn send_state(ws: &mut Ws, seq: u16, d: f32) {
    let s = RiderState { route: 0, d, lane: 1.6, speed: 8.0, power: 200, cadence: 90, flags: 0 };
    ws.send(Message::Binary(protocol::encode_state(seq, &s).into())).await.unwrap();
}
