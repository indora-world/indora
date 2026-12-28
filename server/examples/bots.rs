// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Load test: starts a server in this process and lets bots ride on it over
//! real WebSocket connections, then prints throughput and tick times.
//!
//!     cargo run --release --example bots -- [bots=1000] [seconds=30] [room_capacity=200]
//!
//! Or a few riders on a running server, e.g. to see them in the game (signed
//! in like players, on a real map, spaced out from `--from` metres on):
//!
//!     cargo run --example bots -- --url=http://127.0.0.1:7350 --map=valley --route=0 --bots=6 --from=40 --seconds=120
//!
//! Bots and server share the machine, so the numbers are a lower bound for
//! the server alone. The hot path measured here (state in, interest
//! selection, snapshot out) is the same as in production; sign-in is not
//! (tickets are issued directly, the HTTP API has its own rate limits).

use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use futures_util::{SinkExt, StreamExt};
use indora_server::auth::{AUD_REALTIME, Ticket};
use indora_server::config::{Config, Role};
use indora_server::directory::JoinKind;
use indora_server::protocol::{self, RiderState};
use indora_server::validate;
use indora_server::world::{RouteGeo, World};
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;

#[derive(Default)]
struct Stats {
    connected: AtomicU64,
    failed: AtomicU64,
    states: AtomicU64,
    snapshots: AtomicU64,
    entries: AtomicU64,
    bytes: AtomicU64,
}

/// A 6 km loop with rolling hills, so riders spread out like on a real route.
fn world() -> World {
    let n = 300;
    let r = 6000.0 / std::f32::consts::TAU;
    let mut pts = Vec::new();
    for i in 0..n {
        let a = i as f32 / n as f32 * std::f32::consts::TAU;
        let (x, z, y) = (r * a.cos(), r * a.sin(), 20.0 * (3.0 * a).sin());
        pts.extend([(x * 10.0) as i32, (y * 10.0) as i32, (z * 10.0) as i32]);
    }
    let text = serde_json::json!({"format": 1, "map": "bench", "version": "v1", "step": 20.0,
        "routes": [{"id": "loop", "length_cm": 600000, "points": pts}]})
    .to_string();
    let mut w = World::default();
    w.insert(World::parse(&text).expect("bench map"));
    w
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    let opt = |name: &str| std::env::args().find_map(|a| a.strip_prefix(&format!("--{name}=")).map(str::to_string));
    if let Some(url) = opt("url") {
        let n = |name: &str, default: f32| opt(name).and_then(|v| v.parse().ok()).unwrap_or(default);
        return visit(
            &url,
            &opt("map").unwrap_or("valley".into()),
            n("route", 0.0) as usize,
            n("bots", 6.0) as usize,
            n("from", 40.0),
            n("seconds", 120.0),
        )
        .await;
    }
    let args: Vec<usize> = std::env::args().skip(1).filter_map(|a| a.parse().ok()).collect();
    let bots = args.first().copied().unwrap_or(1000);
    let seconds = args.get(1).copied().unwrap_or(30) as u64;
    let capacity = args.get(2).copied().unwrap_or(200);

    let config = Config {
        role: Role::All,
        bind: "127.0.0.1:0".parse()?,
        database: ":memory:".into(),
        key_file: None,
        room_capacity: capacity,
        max_connections: bots + 100,
        ..Config::default()
    };
    let tick_hz = config.tick_hz;
    let map = world().map("bench").expect("bench map");
    let srv = indora_server::start_with_world(config, Some(world())).await?;
    let state = srv.state.clone();
    let directory = state.directory.clone().expect("api role");
    // The first heartbeat registers the node.
    while directory.assign("bench", JoinKind::Public).is_err() {
        tokio::time::sleep(Duration::from_millis(100)).await;
    }

    let stats = Arc::new(Stats::default());
    let stop = Instant::now() + Duration::from_secs(seconds + 3);
    let mut tasks = Vec::new();
    println!("{bots} bots, {seconds} s, rooms of {capacity}, {tick_hz} Hz");
    for i in 0..bots {
        let a = directory.assign("bench", JoinKind::Public).expect("assign");
        let ticket = Ticket {
            node: a.node,
            room: a.room,
            map: a.map,
            code: None,
            name: format!("Bot {i}"),
            kit: (i % 6) as u8,
            figure: (i % 2) as u8,
            weight: 60.0 + (i % 30) as f32,
        };
        let (token, _) = state.keys.issue(&format!("bot-{i}"), AUD_REALTIME, 60, Some(ticket))?;
        let ws_url = a.ws_url;
        let stats = stats.clone();
        let map = map.clone();
        tasks.push(tokio::spawn(async move { ride(i, &ws_url, &token, stop, &stats, &map.routes[0]).await }));
        if i % 50 == 49 {
            // Stagger like real arrivals; lets heartbeats register new rooms.
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }
    tokio::time::sleep(Duration::from_secs(3)).await;
    let m = &state.metrics;
    let base = (stats.snapshots.load(Ordering::Relaxed), stats.entries.load(Ordering::Relaxed), stats.bytes.load(Ordering::Relaxed));
    let base_states = stats.states.load(Ordering::Relaxed);
    m.tick_micros_max.store(0, Ordering::Relaxed);
    let t0 = Instant::now();
    let mut worst_tick = 0;
    while t0.elapsed() < Duration::from_secs(seconds) {
        tokio::time::sleep(Duration::from_secs(1)).await;
        worst_tick = worst_tick.max(m.tick_micros_max.load(Ordering::Relaxed));
    }
    let secs = t0.elapsed().as_secs_f64();
    let snaps = stats.snapshots.load(Ordering::Relaxed) - base.0;
    let entries = stats.entries.load(Ordering::Relaxed) - base.1;
    let bytes = stats.bytes.load(Ordering::Relaxed) - base.2;
    let states = stats.states.load(Ordering::Relaxed) - base_states;
    let connected = stats.connected.load(Ordering::Relaxed);
    println!("connected            {connected} (failed {})", stats.failed.load(Ordering::Relaxed));
    println!("rooms                {}", m.rooms.load(Ordering::Relaxed));
    println!("states in            {:.0}/s", states as f64 / secs);
    println!(
        "snapshots out        {:.0}/s ({:.2} per bot per tick)",
        snaps as f64 / secs,
        snaps as f64 / secs / connected.max(1) as f64 / tick_hz as f64
    );
    println!("riders per snapshot  {:.1}", entries as f64 / snaps.max(1) as f64);
    println!("downstream per bot   {:.1} kB/s", bytes as f64 / secs / connected.max(1) as f64 / 1000.0);
    println!("worst room tick      {:.2} ms (budget {} ms)", worst_tick as f64 / 1000.0, 1000 / tick_hz);
    println!("unverified flags     {}", m.plausibility_flags_total.load(Ordering::Relaxed));
    println!("slow clients dropped {}", m.slow_clients_dropped_total.load(Ordering::Relaxed));
    for t in tasks {
        let _ = t.await;
    }
    srv.stop().await
}

/// Bots that sign in and join like players, on a running server.
async fn visit(url: &str, map_id: &str, route_index: usize, bots: usize, from: f32, seconds: f32) -> anyhow::Result<()> {
    let world = World::load(&std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("data/maps"))?;
    let map = world.map(map_id).ok_or_else(|| anyhow::anyhow!("no map {map_id}"))?;
    anyhow::ensure!(route_index < map.routes.len(), "map {map_id} has {} routes", map.routes.len());
    let http = reqwest::Client::new();
    let stats = Arc::new(Stats::default());
    let stop = Instant::now() + Duration::from_secs_f32(seconds);
    let mut tasks = Vec::new();
    for i in 0..bots {
        let (device, secret) =
            (format!("bot-{}", indora_server::auth::random_id(12)), indora_server::auth::b64(&indora_server::auth::random_bytes::<32>()));
        let s: serde_json::Value = http
            .post(format!("{url}/v1/auth/device"))
            .json(&serde_json::json!({"device_id": device, "secret": secret, "name": format!("Bot {}", i + 1)}))
            .send()
            .await?
            .error_for_status()?
            .json()
            .await?;
        let access = s["access_token"].as_str().unwrap_or_default().to_string();
        let kit = (i % 5 + 1) as u8;
        http.patch(format!("{url}/v1/me")).bearer_auth(&access).json(&serde_json::json!({"kit": kit, "figure": i % 2})).send().await?;
        let j: serde_json::Value = http
            .post(format!("{url}/v1/rides/join"))
            .bearer_auth(&access)
            .json(&serde_json::json!({"map": map_id, "map_version": map.version, "protocol": protocol::PROTOCOL, "weight_kg": 60 + i % 30}))
            .send()
            .await?
            .error_for_status()?
            .json()
            .await?;
        let (ws_url, ticket) = (j["ws_url"].as_str().unwrap_or_default().to_string(), j["ticket"].as_str().unwrap_or_default().to_string());
        let (stats, map) = (stats.clone(), map.clone());
        let start = from + i as f32 * 7.0;
        // The first bot says hello after a while (to see the chat).
        let chat = (i == 0).then(|| "Hi! Nice evening for a ride".to_string());
        tasks.push(tokio::spawn(async move {
            let route = &map.routes[route_index];
            ride_from(i, &ws_url, &ticket, stop, &stats, route, route_index as u8, start, chat).await
        }));
    }
    println!("{bots} bots riding on {map_id} route {route_index} from {from} m for {seconds} s");
    for t in tasks {
        let _ = t.await;
    }
    println!("states sent {}, snapshots received {}", stats.states.load(Ordering::Relaxed), stats.snapshots.load(Ordering::Relaxed));
    Ok(())
}

async fn ride(i: usize, url: &str, ticket: &str, stop: Instant, stats: &Stats, route: &RouteGeo) {
    let d = (i * 37 % 6000) as f32;
    ride_from(i, url, ticket, stop, stats, route, 0, d, None).await
}

#[allow(clippy::too_many_arguments)]
async fn ride_from(
    i: usize,
    url: &str,
    ticket: &str,
    stop: Instant,
    stats: &Stats,
    route: &RouteGeo,
    route_index: u8,
    start: f32,
    mut chat: Option<String>,
) {
    let mut req = url.into_client_request().expect("url");
    req.headers_mut().insert("authorization", format!("Bearer {ticket}").parse().expect("header"));
    let Ok((ws, _)) = tokio_tungstenite::connect_async(req).await else {
        stats.failed.fetch_add(1, Ordering::Relaxed);
        return;
    };
    stats.connected.fetch_add(1, Ordering::Relaxed);
    let (mut tx, mut rx) = ws.split();
    // Riders spread over the loop, 180-260 W, speed from the game's physics.
    let power = 180.0 + (i % 80) as f32;
    let weight = 60.0 + (i % 30) as f32;
    let mut speed = 0.0f32;
    let mut d = start;
    let mut every = tokio::time::interval(Duration::from_millis(200));
    let mut seq: u16 = 0;
    let end = tokio::time::Instant::from_std(stop);
    loop {
        tokio::select! {
            _ = tokio::time::sleep_until(end) => break,
            _ = every.tick() => {
                for _ in 0..12 {
                    speed = validate::step(speed, power, route.grade(d), weight, 1.0, 1.0 / 60.0);
                    d = (d + speed / 60.0) % route.length;
                }
                seq = seq.wrapping_add(1);
                if seq.is_multiple_of(90)
                    && let Some(text) = chat.take()
                {
                    let _ = tx.send(Message::Text(serde_json::json!({"t": "chat", "text": text}).to_string().into())).await;
                }
                let s = RiderState { route: route_index, d, lane: 1.6, speed, power: power as u16, cadence: 90, flags: 0 };
                if tx.send(Message::Binary(protocol::encode_state(seq, &s).into())).await.is_err() {
                    break;
                }
                stats.states.fetch_add(1, Ordering::Relaxed);
            }
            m = rx.next() => match m {
                Some(Ok(Message::Binary(b))) => {
                    stats.snapshots.fetch_add(1, Ordering::Relaxed);
                    stats.bytes.fetch_add(b.len() as u64, Ordering::Relaxed);
                    if let Ok((_, _, e)) = protocol::decode_snapshot(&b) {
                        stats.entries.fetch_add(e.len() as u64, Ordering::Relaxed);
                    }
                }
                Some(Ok(_)) => {}
                _ => break,
            }
        }
    }
    let _ = tx.close().await;
}
