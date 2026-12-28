// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! `indora-server`: configured with `INDORA_*` environment variables
//! (docs/SERVER.md). Logs go to stderr; `INDORA_LOG_FORMAT=json` for log shippers,
//! `RUST_LOG` for the level (default `info`).

use indora_server::config::Config;
use tracing_subscriber::EnvFilter;

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    // `indora-server healthcheck`: for container health checks (the
    // runtime image has no shell or curl).
    if std::env::args().nth(1).as_deref() == Some("healthcheck") {
        return healthcheck().await;
    }
    let filter = EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info,tower_http=warn"));
    let json = std::env::var("INDORA_LOG_FORMAT").is_ok_and(|v| v == "json");
    // Colours only on a terminal: not in files or the systemd journal.
    let ansi = std::io::IsTerminal::is_terminal(&std::io::stderr());
    let builder = tracing_subscriber::fmt().with_env_filter(filter).with_writer(std::io::stderr).with_ansi(ansi);
    if json {
        builder.json().init();
    } else {
        builder.init();
    }

    let config = Config::from_env()?;
    tracing::info!("starting: {}", indora_server::describe(&config));
    let server = indora_server::start(config).await?;
    wait_for_signal().await;
    tracing::info!("shutting down");
    server.stop().await
}

async fn healthcheck() -> anyhow::Result<()> {
    let config = Config::from_env()?;
    let mut addr = config.bind;
    if addr.ip().is_unspecified() {
        addr.set_ip(std::net::Ipv4Addr::LOCALHOST.into());
    }
    let r =
        reqwest::Client::builder().timeout(std::time::Duration::from_secs(3)).build()?.get(format!("http://{addr}/readyz")).send().await?;
    anyhow::ensure!(r.status().is_success(), "not ready: {}", r.status());
    Ok(())
}

async fn wait_for_signal() {
    #[cfg(unix)]
    {
        use tokio::signal::unix::{SignalKind, signal};
        let mut term = signal(SignalKind::terminate()).expect("SIGTERM handler");
        tokio::select! {
            _ = tokio::signal::ctrl_c() => {}
            _ = term.recv() => {}
        }
    }
    #[cfg(not(unix))]
    {
        let _ = tokio::signal::ctrl_c().await;
    }
}
