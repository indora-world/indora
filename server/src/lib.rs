// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Indora server: accounts and sign-in, room assignment, and realtime
//! rides where riders see each other, draft and chat.
//!
//! One binary, three roles (see `config::Role`): `all` for a single machine,
//! or one `api` node with any number of `realtime` nodes. Realtime nodes keep
//! no database and need only the public key, so they scale out freely; the API
//! assigns riders to rooms on them. See docs/SERVER.md.

pub mod api;
pub mod auth;
pub mod config;
pub mod db;
pub mod directory;
pub mod metrics;
pub mod protocol;
pub mod ratelimit;
pub mod realtime;
pub mod text;
pub mod validate;
pub mod world;

use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;

use anyhow::Context;
use tokio::sync::watch;
use tokio::task::JoinHandle;

use api::{AppState, Limits};
use auth::Keys;
use config::{Config, Role};
use db::Db;
use directory::Directory;
use metrics::Metrics;
use realtime::Realtime;
use world::World;

/// A running server.
pub struct Server {
    pub addr: SocketAddr,
    pub state: Arc<AppState>,
    shutdown: watch::Sender<bool>,
    task: JoinHandle<anyhow::Result<()>>,
}

impl Server {
    /// Stops accepting, closes every room (clients are told why) and waits up
    /// to ten seconds for connections to end.
    pub async fn stop(self) -> anyhow::Result<()> {
        let _ = self.shutdown.send(true);
        if let Some(rt) = &self.state.realtime {
            rt.shutdown().await;
        }
        keep_groups(&self.state).await;
        match tokio::time::timeout(Duration::from_secs(10), self.task).await {
            Ok(r) => r?,
            Err(_) => {
                tracing::warn!("connections still open after 10 s; stopping anyway");
                Ok(())
            }
        }
    }
}

/// Starts a node with `config` and returns once it is listening.
pub async fn start(config: Config) -> anyhow::Result<Server> {
    start_with_world(config, None).await
}

/// Like `start`, with map data given directly (tests).
pub async fn start_with_world(config: Config, world: Option<World>) -> anyhow::Result<Server> {
    config.validate()?;
    let world = Arc::new(match world {
        Some(w) => w,
        None => World::load(&config.world_dir)?,
    });
    let metrics = Arc::new(Metrics::default());
    let (shutdown_tx, shutdown_rx) = watch::channel(false);

    let keys = Arc::new(if config.role.has_api() {
        match &config.key_file {
            Some(path) => Keys::load_or_create(path)?,
            None => Keys::ephemeral(),
        }
    } else {
        fetch_public_key(&config).await?
    });
    let db = if config.role.has_api() { Some(Db::open(&config.database).await.context("opening the database")?) } else { None };
    let directory = config.role.has_api().then(|| Arc::new(Directory::new(config.room_capacity)));
    if let (Some(db), Some(d)) = (&db, &directory) {
        d.reopen(&config.node_id, db.groups().await?);
    }

    let listener = tokio::net::TcpListener::bind(config.bind).await.with_context(|| format!("binding {}", config.bind))?;
    let addr = listener.local_addr()?;
    // With port 0 (tests) the real port is only known now.
    let mut config = config;
    if config.bind.port() == 0 {
        config.public_url = config::local_url(addr);
    }
    if config.role.has_realtime() && !config.reachable_from_elsewhere() {
        tracing::warn!(url = %config.public_url, "INDORA_PUBLIC_URL is not https: only clients on this computer will connect");
    }
    let realtime = config.role.has_realtime().then(|| {
        Arc::new(Realtime::new(
            config.node_id.clone(),
            config.ws_url(),
            keys.clone(),
            world.clone(),
            metrics.clone(),
            config.room_capacity,
            config.tick_hz,
            config.max_connections,
            shutdown_rx.clone(),
        ))
    });
    let state = Arc::new(AppState { config, keys, world, metrics, db, directory, realtime, limits: Limits::default() });
    // Before the first rider asks: without a node there is no room to give.
    if let (Some(d), Some(rt)) = (&state.directory, &state.realtime) {
        d.heartbeat(rt.heartbeat());
    }
    spawn_background(state.clone(), shutdown_rx.clone());

    let app = api::router(state.clone()).into_make_service_with_connect_info::<SocketAddr>();
    let mut stop = shutdown_rx;
    let task = tokio::spawn(async move {
        axum::serve(listener, app)
            .with_graceful_shutdown(async move {
                let _ = stop.wait_for(|s| *s).await;
            })
            .await?;
        Ok(())
    });
    tracing::info!(%addr, role = ?state.config.role, node = %state.config.node_id, "listening");
    Ok(Server { addr, state, shutdown: shutdown_tx, task })
}

/// Heartbeats, directory and token clean-up, metric gauges.
fn spawn_background(s: Arc<AppState>, mut stop: watch::Receiver<bool>) {
    tokio::spawn(async move {
        let client = reqwest::Client::builder().timeout(Duration::from_secs(5)).build().ok();
        let mut every = tokio::time::interval(Duration::from_secs(2));
        let mut n: u64 = 0;
        loop {
            tokio::select! {
                _ = every.tick() => {}
                _ = until_set(&mut stop) => break,
            }
            n += 1;
            if let Some(rt) = &s.realtime {
                let hb = rt.heartbeat();
                if let Some(d) = &s.directory {
                    d.heartbeat(hb);
                } else if let (Some(c), Some(api), Some(token)) = (&client, &s.config.api_url, &s.config.service_token) {
                    let r = c.post(format!("{api}/internal/v1/heartbeat")).bearer_auth(token).json(&hb).send().await;
                    if let Err(e) = r.and_then(|r| r.error_for_status()) {
                        tracing::warn!(error = %e, "heartbeat to the API failed");
                    }
                }
                if n.is_multiple_of(5) {
                    rt.housekeeping();
                }
            }
            if n.is_multiple_of(30) {
                s.limits.prune();
                if let Some(d) = &s.directory {
                    d.prune();
                    keep_groups(&s).await;
                }
            }
            if n.is_multiple_of(1800)
                && let Some(db) = &s.db
            {
                let now = auth::now_secs() as i64;
                if let Err(e) = db.purge(now).await {
                    tracing::warn!(error = %e, "purging expired tokens failed");
                }
                match db.delete_idle(now - s.config.account_idle.as_secs() as i64).await {
                    Ok(0) => {}
                    Ok(count) => tracing::info!(count, "deleted accounts nobody used any more"),
                    Err(e) => tracing::warn!(error = %e, "deleting unused accounts failed"),
                }
            }
        }
    });
}

/// Writes the open group rides of this node down, for the next start.
async fn keep_groups(s: &AppState) {
    if let (Some(db), Some(d)) = (&s.db, &s.directory)
        && let Err(e) = db.save_groups(&d.groups_of(&s.config.node_id)).await
    {
        tracing::warn!(error = %e, "keeping the open group rides failed");
    }
}

/// Realtime-only nodes get the public key from the API (retrying while the
/// API starts up).
async fn fetch_public_key(config: &Config) -> anyhow::Result<Keys> {
    let (Some(api), Some(token)) = (&config.api_url, &config.service_token) else {
        anyhow::bail!("a realtime node needs INDORA_API_URL and INDORA_SERVICE_TOKEN");
    };
    let client = reqwest::Client::builder().timeout(Duration::from_secs(5)).build()?;
    let mut last = None;
    for _ in 0..30 {
        match client.get(format!("{api}/internal/v1/key")).bearer_auth(token).send().await.and_then(|r| r.error_for_status()) {
            Ok(r) => {
                let v: serde_json::Value = r.json().await?;
                let key = v["public_key"].as_str().context("no public key in the answer")?;
                return Keys::from_public_b64(key);
            }
            Err(e) => last = Some(e),
        }
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
    Err(anyhow::anyhow!("could not get the public key from {api}: {last:?}"))
}

/// Resolves once the flag in `rx` is set (shutdown signals).
pub async fn until_set(rx: &mut watch::Receiver<bool>) {
    let _ = rx.wait_for(|s| *s).await;
}

/// One line on what this process runs.
pub fn describe(config: &Config) -> String {
    match config.role {
        Role::All => format!("api + realtime on {}", config.bind),
        Role::Api => format!("api on {}", config.bind),
        Role::Realtime => format!("realtime on {} (api {})", config.bind, config.api_url.as_deref().unwrap_or("?")),
    }
}
