// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Server configuration from environment variables (`INDORA_*`), see docs/SERVER.md.

use std::net::{IpAddr, SocketAddr};
use std::path::PathBuf;
use std::time::Duration;

use anyhow::{Context, bail};

/// What a process does. `All` is one node with the API and a realtime part;
/// larger setups run one `Api` node and several `Realtime` nodes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Role {
    All,
    Api,
    Realtime,
}

impl Role {
    pub fn has_api(self) -> bool {
        matches!(self, Role::All | Role::Api)
    }

    pub fn has_realtime(self) -> bool {
        matches!(self, Role::All | Role::Realtime)
    }
}

#[derive(Clone, Debug)]
pub struct Config {
    pub role: Role,
    /// Address the HTTP / WebSocket listener binds to.
    pub bind: SocketAddr,
    /// Base URL clients reach this node at, e.g. `https://ride.example.org`.
    /// The realtime URL is derived from it (`ws(s)://.../v1/realtime`).
    pub public_url: String,
    /// SQLite database file, or `:memory:` (tests).
    pub database: String,
    /// Ed25519 signing key (API role). Created on first start if missing;
    /// `None` uses a key that lives only as long as the process (tests).
    pub key_file: Option<PathBuf>,
    /// Realtime-only nodes: where to send heartbeats and fetch the public key.
    pub api_url: Option<String>,
    /// Shared secret between the API and realtime nodes (internal endpoints).
    pub service_token: Option<String>,
    pub node_id: String,
    /// Exported route geometry (`<map>.json`, see game/tools/export_online_maps.gd).
    pub world_dir: PathBuf,
    /// Reverse proxies whose `X-Forwarded-For` header is trusted.
    pub trusted_proxies: Vec<IpAddr>,
    /// Bearer token for `/metrics`; without one only loopback clients may read it.
    pub metrics_token: Option<String>,
    /// Riders per room.
    pub room_capacity: usize,
    /// Snapshots per second.
    pub tick_hz: u32,
    /// Concurrent realtime connections per node.
    pub max_connections: usize,
    pub access_ttl: Duration,
    pub refresh_ttl: Duration,
    pub ticket_ttl: Duration,
    /// Accounts without a sign-in for this long are deleted.
    pub account_idle: Duration,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            role: Role::All,
            bind: "127.0.0.1:7350".parse().unwrap(),
            public_url: "http://127.0.0.1:7350".into(),
            database: "data/indora.db".into(),
            key_file: Some(PathBuf::from("data/signing.key")),
            api_url: None,
            service_token: None,
            node_id: crate::auth::random_id(8),
            world_dir: PathBuf::from("data/maps"),
            trusted_proxies: Vec::new(),
            metrics_token: None,
            room_capacity: 200,
            tick_hz: 5,
            max_connections: 5000,
            access_ttl: Duration::from_secs(15 * 60),
            refresh_ttl: Duration::from_secs(30 * 24 * 3600),
            ticket_ttl: Duration::from_secs(60),
            account_idle: Duration::from_secs(365 * 24 * 3600),
        }
    }
}

impl Config {
    /// Reads `INDORA_*` variables; anything unset keeps its default.
    pub fn from_env() -> anyhow::Result<Config> {
        let mut c = Config::default();
        let var = |k: &str| std::env::var(k).ok().filter(|v| !v.trim().is_empty());
        if let Some(v) = var("INDORA_ROLE") {
            c.role = match v.as_str() {
                "all" => Role::All,
                "api" => Role::Api,
                "realtime" => Role::Realtime,
                _ => bail!("INDORA_ROLE must be all, api or realtime"),
            };
        }
        if let Some(v) = var("INDORA_BIND") {
            c.bind = v.parse().context("INDORA_BIND")?;
        }
        // Without a public address, clients on this computer reach the node
        // at its bind address.
        c.public_url = match var("INDORA_PUBLIC_URL") {
            Some(v) => v.trim_end_matches('/').to_string(),
            None => local_url(c.bind),
        };
        if let Some(v) = var("INDORA_DATABASE") {
            c.database = v;
        }
        if let Some(v) = var("INDORA_KEY_FILE") {
            // "ephemeral": a new key every start (tests, development); every
            // sign-in ends with a restart.
            c.key_file = (v != "ephemeral").then(|| PathBuf::from(v));
        }
        c.api_url = var("INDORA_API_URL").map(|v| v.trim_end_matches('/').to_string());
        c.service_token = var("INDORA_SERVICE_TOKEN");
        if let Some(v) = var("INDORA_NODE_ID") {
            c.node_id = v;
        }
        if let Some(v) = var("INDORA_WORLD_DIR") {
            c.world_dir = PathBuf::from(v);
        }
        if let Some(v) = var("INDORA_TRUSTED_PROXIES") {
            c.trusted_proxies = v.split(',').map(|s| s.trim().parse()).collect::<Result<_, _>>().context("INDORA_TRUSTED_PROXIES")?;
        }
        c.metrics_token = var("INDORA_METRICS_TOKEN");
        if let Some(v) = var("INDORA_ROOM_CAPACITY") {
            c.room_capacity = v.parse().context("INDORA_ROOM_CAPACITY")?;
        }
        if let Some(v) = var("INDORA_TICK_HZ") {
            c.tick_hz = v.parse().context("INDORA_TICK_HZ")?;
        }
        if let Some(v) = var("INDORA_MAX_CONNECTIONS") {
            c.max_connections = v.parse().context("INDORA_MAX_CONNECTIONS")?;
        }
        c.validate()?;
        Ok(c)
    }

    pub fn validate(&self) -> anyhow::Result<()> {
        if !(1..=20).contains(&self.tick_hz) {
            bail!("tick rate must be 1..20 Hz");
        }
        if !(2..=1000).contains(&self.room_capacity) {
            bail!("room capacity must be 2..1000");
        }
        if !(self.public_url.starts_with("http://") || self.public_url.starts_with("https://")) {
            bail!("INDORA_PUBLIC_URL must start with http:// or https://");
        }
        if self.role == Role::Realtime && (self.api_url.is_none() || self.service_token.is_none()) {
            bail!("a realtime node needs INDORA_API_URL and INDORA_SERVICE_TOKEN");
        }
        if let Some(t) = &self.service_token
            && t.len() < 32
        {
            bail!("INDORA_SERVICE_TOKEN must be at least 32 characters");
        }
        Ok(())
    }

    /// True if clients on other computers can use this node: they only
    /// connect over https / wss.
    pub fn reachable_from_elsewhere(&self) -> bool {
        self.public_url.starts_with("https://")
    }

    /// The realtime endpoint clients connect to on this node. A path in `public_url` is kept, so
    /// nodes behind one domain can be told apart (`https://host/rt1`).
    pub fn ws_url(&self) -> String {
        let url = self.public_url.trim_end_matches('/');
        let base = if let Some(rest) = url.strip_prefix("https://") {
            format!("wss://{rest}")
        } else {
            format!("ws://{}", url.trim_start_matches("http://"))
        };
        format!("{base}/v1/realtime")
    }
}

/// http://<bind address>, with 127.0.0.1 for an unspecified address.
pub fn local_url(bind: SocketAddr) -> String {
    let mut a = bind;
    if a.ip().is_unspecified() {
        a.set_ip(std::net::Ipv4Addr::LOCALHOST.into());
    }
    format!("http://{a}")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ws_url_follows_scheme() {
        let mut c = Config { public_url: "https://ride.example.org".into(), ..Config::default() };
        assert_eq!(c.ws_url(), "wss://ride.example.org/v1/realtime");
        c.public_url = "http://127.0.0.1:7350".into();
        assert_eq!(c.ws_url(), "ws://127.0.0.1:7350/v1/realtime");
        c.public_url = "https://ride.example.org/rt2/".into();
        assert_eq!(c.ws_url(), "wss://ride.example.org/rt2/v1/realtime");
    }

    #[test]
    fn realtime_node_needs_api_and_secret() {
        let c = Config { role: Role::Realtime, ..Config::default() };
        assert!(c.validate().is_err());
        let c = Config {
            role: Role::Realtime,
            api_url: Some("http://10.0.0.1:7350".into()),
            service_token: Some("short".into()),
            ..Config::default()
        };
        assert!(c.validate().is_err());
    }
}
