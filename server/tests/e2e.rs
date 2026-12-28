// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! End-to-end: real HTTP and WebSocket clients against a running server.

mod common;

use std::time::Duration;

use common::*;
use futures_util::{SinkExt, StreamExt};
use indora_server::config::{Config, Role};
use indora_server::directory::JoinKind;
use indora_server::start_with_world;
use serde_json::json;
use tokio_tungstenite::tungstenite::Message;

#[tokio::test]
async fn sign_in_refresh_and_account() {
    let srv = server().await;
    let base = format!("http://{}", srv.addr);
    let c = Client::sign_up(&base, "  Flo  ").await;
    assert_eq!(c.account["name"], "Flo");
    let http = reqwest::Client::new();

    // Same device signs in again; a wrong secret does not.
    let (s, v) = post(&http, &format!("{base}/v1/auth/device"), None, json!({"device_id": c.device, "secret": c.secret})).await;
    assert_eq!(s, 200);
    assert_eq!(v["account"]["id"], c.account["id"]);
    let (_, wrong) = random_device();
    let (s, v) = post(&http, &format!("{base}/v1/auth/device"), None, json!({"device_id": c.device, "secret": wrong})).await;
    assert_eq!((s, v["error"].as_str()), (401, Some("auth_failed")));
    // New devices need a valid name; unknown fields are refused.
    let (dev, sec) = random_device();
    let (s, _) = post(&http, &format!("{base}/v1/auth/device"), None, json!({"device_id": dev, "secret": sec, "name": "x"})).await;
    assert_eq!(s, 400);
    let (s, v) =
        post(&http, &format!("{base}/v1/auth/device"), None, json!({"device_id": dev, "secret": sec, "name": "Ann", "admin": true})).await;
    assert_eq!((s, v["error"].as_str()), (400, Some("bad_request")));

    // Refresh tokens rotate; using one twice revokes the whole sign-in.
    let (s, r1) = post(&http, &format!("{base}/v1/auth/refresh"), None, json!({"refresh_token": c.refresh})).await;
    assert_eq!(s, 200);
    let (s, v) = post(&http, &format!("{base}/v1/auth/refresh"), None, json!({"refresh_token": c.refresh})).await;
    assert_eq!((s, v["error"].as_str()), (401, Some("token_reused")));
    let (s, _) = post(&http, &format!("{base}/v1/auth/refresh"), None, json!({"refresh_token": r1["refresh_token"]})).await;
    assert_eq!(s, 401);

    // Profile.
    let r = http
        .patch(format!("{base}/v1/me"))
        .bearer_auth(&c.access)
        .json(&json!({"name": "Flo R", "kit": 3, "figure": 1, "weight_kg": 68.5}))
        .send()
        .await
        .unwrap();
    assert_eq!(r.status(), 200);
    let me: serde_json::Value = http.get(format!("{base}/v1/me")).bearer_auth(&c.access).send().await.unwrap().json().await.unwrap();
    assert_eq!((me["name"].as_str(), me["kit"].as_u64(), me["figure"].as_u64()), (Some("Flo R"), Some(3), Some(1)));
    // The weight an older game sends is not kept.
    assert!(me.get("weight_kg").is_none() && me["last_seen_at"].as_i64() > Some(0), "{me}");
    let r = http.patch(format!("{base}/v1/me")).bearer_auth(&c.access).json(&json!({"figure": 99})).send().await.unwrap();
    assert_eq!(r.status(), 400);
    let r = http.get(format!("{base}/v1/me")).bearer_auth("nonsense").send().await.unwrap();
    assert_eq!(r.status(), 401);
    let r = http.get(format!("{base}/v1/me")).send().await.unwrap();
    assert_eq!(r.status(), 401);

    // Deleting the account removes it and its sign-ins.
    let r = http.delete(format!("{base}/v1/me")).bearer_auth(&c.access).send().await.unwrap();
    assert_eq!(r.status(), 204);
    let r = http.get(format!("{base}/v1/me")).bearer_auth(&c.access).send().await.unwrap();
    assert_eq!(r.status(), 404);
    srv.stop().await.unwrap();
}

#[tokio::test]
async fn riders_meet_draft_and_chat() {
    let srv = server().await;
    let base = format!("http://{}", srv.addr);
    let a = Client::sign_up(&base, "Anna").await;
    let b = Client::sign_up(&base, "Ben").await;

    let (s, v) =
        post(&a.http, &format!("{base}/v1/rides/join"), Some(&a.access), json!({"map": "test", "map_version": "old", "protocol": 1})).await;
    assert_eq!((s, v["error"].as_str()), (409, Some("map_version")));
    let (s, v) =
        post(&a.http, &format!("{base}/v1/rides/join"), Some(&a.access), json!({"map": "test", "map_version": "v1", "protocol": 99})).await;
    assert_eq!((s, v["error"].as_str()), (426, Some("protocol")));

    let (s, ja) = a.join(None).await;
    assert_eq!(s, 200, "{ja}");
    let (_, jb) = b.join(None).await;
    assert_eq!(ja["room"], jb["room"], "public riders share a room");

    let mut wa = connect(ja["ws_url"].as_str().unwrap(), ja["ticket"].as_str().unwrap()).await.unwrap();
    let welcome = next_text(&mut wa).await;
    assert_eq!(welcome["t"], "welcome");
    assert_eq!(welcome["map"], "test");
    let a_id = welcome["id"].as_u64().unwrap() as u16;
    let mut wb = connect(jb["ws_url"].as_str().unwrap(), jb["ticket"].as_str().unwrap()).await.unwrap();
    let wel_b = next_text(&mut wb).await;
    assert_eq!(wel_b["riders"][0]["name"], "Anna");
    let b_id = wel_b["id"].as_u64().unwrap();
    wait_for(&mut wa, "Ben joining", |m| joined(m, "Ben")).await;

    // A ticket works once only; forged and missing tickets never.
    assert_eq!(connect(ja["ws_url"].as_str().unwrap(), ja["ticket"].as_str().unwrap()).await.err(), Some(401));
    assert_eq!(connect(ja["ws_url"].as_str().unwrap(), "x.y.z").await.err(), Some(401));
    assert_eq!(connect(ja["ws_url"].as_str().unwrap(), &a.access).await.err(), Some(401));

    // Riding: B sees A in its snapshots.
    for i in 0..5 {
        send_state(&mut wa, i, 100.0 + i as f32 * 1.6).await;
        send_state(&mut wb, i, 95.0 + i as f32 * 1.6).await;
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
    let snap = latest_snapshot(&mut wb, Duration::from_millis(400)).await;
    let seen = snap.iter().find(|(id, _)| *id == a_id).expect("A in B's snapshot");
    assert!((seen.1.d - 106.4).abs() < 2.0, "{:?}", seen.1);

    // Chat is cleaned and relayed to everyone in the room.
    let line = serde_json::json!({"t": "chat", "text": format!("  on your wheel {} ", '\u{202e}')});
    wb.send(Message::Text(line.to_string().into())).await.unwrap();
    let got = wait_for(&mut wa, "chat", |m| m["t"] == "chat").await;
    assert_eq!((got["name"].as_str(), got["text"].as_str()), (Some("Ben"), Some("on your wheel")));

    // Chat flood: only a few lines get through, then a notice.
    for _ in 0..6 {
        wb.send(Message::Text(r#"{"t":"chat","text":"spam"}"#.into())).await.unwrap();
    }
    wait_for(&mut wb, "rate limit notice", |m| m["code"] == "rate_limited").await;

    // B leaves: A is told.
    wb.close(None).await.unwrap();
    wait_for(&mut wa, "Ben leaving", |m| left(m, b_id)).await;

    // Shutdown: A is told and the connection closes with "going away".
    srv.stop().await.unwrap();
    let mut code = None;
    for _ in 0..30 {
        let m = next_text(&mut wa).await;
        if let Some(c) = m.get("closed") {
            code = c.as_u64();
            break;
        }
    }
    assert_eq!(code, Some(1001));
}

#[tokio::test]
async fn group_rides() {
    let srv = server().await;
    let base = format!("http://{}", srv.addr);
    let host = Client::sign_up(&base, "Host").await;
    let friend = Client::sign_up(&base, "Friend").await;
    let stranger = Client::sign_up(&base, "Stranger").await;
    let (s, g) = host.join(Some("new")).await;
    assert_eq!(s, 200);
    let code = g["code"].as_str().unwrap().to_string();
    let (_, f) = friend.join(Some(&code.to_lowercase())).await;
    assert_eq!(f["room"], g["room"]);
    let (_, p) = stranger.join(None).await;
    assert_ne!(p["room"], g["room"], "public riders stay out of group rides");
    // The weight comes with the join and goes into the ticket, nowhere else.
    for (weight, status) in [(json!(68), 200), (json!(5), 400), (json!(500), 400), (json!("68"), 400)] {
        let body = json!({"map": "test", "map_version": "v1", "protocol": 1, "weight_kg": weight});
        let (s, v) = post(&host.http, &format!("{base}/v1/rides/join"), Some(&host.access), body).await;
        assert_eq!(s, status, "{weight}: {v}");
        if s == 200 {
            use base64::Engine;
            let claims = v["ticket"].as_str().unwrap().split('.').nth(1).unwrap();
            let claims: serde_json::Value =
                serde_json::from_slice(&base64::engine::general_purpose::URL_SAFE_NO_PAD.decode(claims).unwrap()).unwrap();
            assert_eq!(claims["ticket"]["weight"].as_f64(), Some(68.0));
        }
    }
    let (s, v) = stranger.join(Some("ZZZZZZ")).await;
    assert_eq!((s, v["error"].as_str()), (404, Some("unknown_group")));
    let mut ws = connect(g["ws_url"].as_str().unwrap(), g["ticket"].as_str().unwrap()).await.unwrap();
    let w = next_text(&mut ws).await;
    assert_eq!(w["code"].as_str(), Some(code.as_str()));
    // The rider counts in /v1/info (numbers only) after the next heartbeat.
    let mut online = serde_json::Value::Null;
    for _ in 0..40 {
        let info: serde_json::Value = reqwest::get(format!("{base}/v1/info")).await.unwrap().json().await.unwrap();
        online = info["online"].clone();
        if online["riders"] == 1 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    assert_eq!(online, json!({"riders": 1, "maps": {"test": 1}}));
    srv.stop().await.unwrap();
}

/// Riders who lost the server ask again at once. The first one gets a room, too.
#[tokio::test]
async fn a_server_has_room_from_the_first_moment() {
    let srv = server().await;
    let a = srv.state.directory.as_ref().unwrap().assign("test", JoinKind::Public);
    assert!(a.is_ok(), "{a:?}");
    srv.stop().await.unwrap();
}

/// One machine that restarts, for an update: its groups keep their codes, and
/// their riders meet in one room again.
#[tokio::test]
async fn group_rides_outlive_a_restart() {
    let dir = std::env::temp_dir().join(format!("indora-restart-{}", indora_server::auth::random_id(8)));
    let kept =
        Config { database: dir.join("indora.db").to_str().unwrap().into(), key_file: Some(dir.join("signing.key")), ..config(Role::All) };
    let srv = start_with_world(kept.clone(), Some(world())).await.unwrap();
    let base = format!("http://{}", srv.addr);
    let mut host = Client::sign_up(&base, "Host").await;
    let mut friend = Client::sign_up(&base, "Friend").await;
    let (_, g) = host.join(Some("new")).await;
    let code = g["code"].as_str().unwrap().to_string();
    srv.stop().await.unwrap();

    // The id of the node is new with each start, unless it is set.
    for node_id in [kept.node_id.clone(), "another".into()] {
        let srv = start_with_world(Config { node_id, ..kept.clone() }, Some(world())).await.unwrap();
        host.base = format!("http://{}", srv.addr);
        friend.base = host.base.clone();
        let (s, g) = host.join(Some(&code)).await;
        assert_eq!((s, g["code"].as_str()), (200, Some(code.as_str())), "{g}");
        let (_, f) = friend.join(Some(&code)).await;
        assert_eq!(f["room"], g["room"]);
        let mut ws = connect(g["ws_url"].as_str().unwrap(), g["ticket"].as_str().unwrap()).await.unwrap();
        assert_eq!(next_text(&mut ws).await["code"].as_str(), Some(code.as_str()));
        let (s, v) = friend.join(Some("ZZZZZZ")).await;
        assert_eq!((s, v["error"].as_str()), (404, Some("unknown_group")));
        srv.stop().await.unwrap();
    }
    // The database closes a moment after the server.
    for _ in 0..40 {
        if std::fs::remove_dir_all(&dir).is_ok() {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

#[tokio::test]
async fn a_new_connection_replaces_the_old_one() {
    let srv = server().await;
    let base = format!("http://{}", srv.addr);
    let a = Client::sign_up(&base, "Anna").await;
    let (_, j1) = a.join(None).await;
    let mut w1 = connect(j1["ws_url"].as_str().unwrap(), j1["ticket"].as_str().unwrap()).await.unwrap();
    next_text(&mut w1).await;
    let (_, j2) = a.join(None).await;
    let mut w2 = connect(j2["ws_url"].as_str().unwrap(), j2["ticket"].as_str().unwrap()).await.unwrap();
    assert_eq!(next_text(&mut w2).await["t"], "welcome");
    let m = wait_for(&mut w1, "replaced notice", |m| m.get("code").is_some()).await;
    assert_eq!(m["code"], "replaced", "{m}");
    assert_eq!(next_text(&mut w1).await["closed"], 1000);
    srv.stop().await.unwrap();
}

#[tokio::test]
async fn protocol_abuse_closes_the_connection() {
    let srv = server().await;
    let base = format!("http://{}", srv.addr);
    let a = Client::sign_up(&base, "Anna").await;
    let (_, j) = a.join(None).await;
    let mut ws = connect(j["ws_url"].as_str().unwrap(), j["ticket"].as_str().unwrap()).await.unwrap();
    next_text(&mut ws).await;
    for _ in 0..30 {
        if ws.send(Message::Binary(vec![9u8; 7].into())).await.is_err() {
            break;
        }
    }
    let mut closed = false;
    for _ in 0..50 {
        match tokio::time::timeout(Duration::from_secs(3), ws.next()).await {
            Ok(Some(Ok(Message::Close(_)))) | Ok(None) | Ok(Some(Err(_))) => {
                closed = true;
                break;
            }
            Ok(Some(Ok(_))) => {}
            Err(_) => break,
        }
    }
    assert!(closed);
    // Oversized messages are refused by the WebSocket layer.
    let (_, j) = a.join(None).await;
    let mut ws = connect(j["ws_url"].as_str().unwrap(), j["ticket"].as_str().unwrap()).await.unwrap();
    next_text(&mut ws).await;
    let _ = ws.send(Message::Binary(vec![1u8; 100_000].into())).await;
    let r = tokio::time::timeout(Duration::from_secs(3), async {
        loop {
            match ws.next().await {
                Some(Ok(Message::Close(_))) | None | Some(Err(_)) => return true,
                _ => {}
            }
        }
    })
    .await;
    assert_eq!(r, Ok(true));
    srv.stop().await.unwrap();
}

#[tokio::test]
async fn sign_ins_are_rate_limited() {
    let srv = server().await;
    let base = format!("http://{}", srv.addr);
    let http = reqwest::Client::new();
    let mut codes = Vec::new();
    for _ in 0..14 {
        let (dev, sec) = random_device();
        let (s, _) = post(&http, &format!("{base}/v1/auth/device"), None, json!({"device_id": dev, "secret": sec, "name": "Rider"})).await;
        codes.push(s);
    }
    assert!(codes[..10].iter().all(|c| *c == 200), "{codes:?}");
    assert!(codes.contains(&429));
    srv.stop().await.unwrap();
}

/// An IPv6 client owns a whole network: another address from it doesn't help,
/// neither to sign in nor to renew a sign-in.
#[tokio::test]
async fn renewing_a_sign_in_is_limited_per_network() {
    let srv =
        start_with_world(Config { trusted_proxies: vec!["127.0.0.1".parse().unwrap()], ..config(Role::All) }, Some(world())).await.unwrap();
    let url = format!("http://{}/v1/auth/refresh", srv.addr);
    let http = reqwest::Client::new();
    let mut codes = Vec::new();
    for i in 1..=14 {
        let req = http.post(&url).header("x-forwarded-for", format!("2001:db8::{i:x}")).json(&json!({"refresh_token": "unknown"}));
        codes.push(req.send().await.unwrap().status().as_u16());
    }
    assert!(codes[..10].iter().all(|c| *c == 401), "{codes:?}");
    assert!(codes.contains(&429), "{codes:?}");
    srv.stop().await.unwrap();
}

#[tokio::test]
async fn health_info_and_metrics() {
    let srv = server().await;
    let base = format!("http://{}", srv.addr);
    let http = reqwest::Client::new();
    assert_eq!(http.get(format!("{base}/healthz")).send().await.unwrap().status(), 200);
    assert_eq!(http.get(format!("{base}/readyz")).send().await.unwrap().status(), 200);
    let info: serde_json::Value = http.get(format!("{base}/v1/info")).send().await.unwrap().json().await.unwrap();
    assert_eq!(info["maps"]["test"], "v1");
    assert_eq!(info["online"]["riders"], 0);
    let text = http.get(format!("{base}/metrics")).send().await.unwrap().text().await.unwrap();
    assert!(text.contains("indora_ws_connections 0"));
    // Internal endpoints need the service token.
    let r = http.get(format!("{base}/internal/v1/key")).send().await.unwrap();
    assert_eq!(r.status(), 401);
    let r = http.get(format!("{base}/internal/v1/key")).bearer_auth(SERVICE_TOKEN).send().await.unwrap();
    assert_eq!(r.status(), 200);
    srv.stop().await.unwrap();
}

/// One API node and two realtime nodes: rooms are spread over the realtime
/// nodes, which know nothing but the public key.
#[tokio::test]
async fn api_and_realtime_nodes() {
    let api = start_with_world(config(Role::Api), Some(world())).await.unwrap();
    let api_url = format!("http://{}", api.addr);
    let mut nodes = Vec::new();
    for n in ["rt-1", "rt-2"] {
        let mut c = config(Role::Realtime);
        c.api_url = Some(api_url.clone());
        c.node_id = n.into();
        nodes.push(start_with_world(c, Some(world())).await.unwrap());
    }
    let a = Client::sign_up(&api_url, "Anna").await;
    // Wait for the first heartbeats.
    let mut joined = None;
    for _ in 0..50 {
        let (s, v) = a.join(Some("new")).await;
        if s == 200 {
            joined = Some(v);
            break;
        }
        assert_eq!(s, 503);
        tokio::time::sleep(Duration::from_millis(200)).await;
    }
    let g = joined.expect("a realtime node registered");
    let ws_url = g["ws_url"].as_str().unwrap();
    assert!(nodes.iter().any(|n| ws_url.contains(&n.addr.to_string())), "{ws_url}");
    let mut ws = connect(ws_url, g["ticket"].as_str().unwrap()).await.unwrap();
    assert_eq!(next_text(&mut ws).await["t"], "welcome");
    // A ticket for one node is refused by the other.
    let (_, g2) = a.join(Some(g["code"].as_str().unwrap())).await;
    let other = nodes.iter().find(|n| !ws_url.contains(&n.addr.to_string())).unwrap();
    let other_url = format!("ws://{}/v1/realtime", other.addr);
    assert_eq!(connect(&other_url, g2["ticket"].as_str().unwrap()).await.err(), Some(421));
    // The API itself runs no rooms.
    let api_ws = format!("ws://{}/v1/realtime", api.addr);
    assert_eq!(connect(&api_ws, g2["ticket"].as_str().unwrap()).await.err(), Some(404));
    for n in nodes {
        n.stop().await.unwrap();
    }
    api.stop().await.unwrap();
}

/// Bad request bodies get the API's own short error, never the parser's text.
#[tokio::test]
async fn malformed_requests_get_plain_errors() {
    let srv = server().await;
    let base = format!("http://{}", srv.addr);
    let http = reqwest::Client::new();
    let url = format!("{base}/v1/auth/refresh");
    let send = |body: &'static str, json: bool| {
        let mut r = http.post(&url).body(body);
        if json {
            r = r.header("Content-Type", "application/json");
        }
        r.send()
    };
    for body in [r#"{"refresh_token":"x","admin":true}"#, r#"{"refresh_token":"#, "[]"] {
        let r = send(body, true).await.unwrap();
        assert_eq!(r.status(), 400, "{body}");
        assert_eq!(r.text().await.unwrap(), r#"{"error":"bad_request"}"#);
    }
    let r = send(r#"{"refresh_token":"x"}"#, false).await.unwrap();
    assert_eq!(r.status(), 415);
    assert_eq!(r.text().await.unwrap(), r#"{"error":"content_type"}"#);
    let big = format!(r#"{{"refresh_token":"{}"}}"#, "a".repeat(20_000));
    let r = http.post(&url).header("Content-Type", "application/json").body(big).send().await.unwrap();
    assert_eq!(r.status(), 413);
    srv.stop().await.unwrap();
}

/// Node-to-node endpoints check the token before reading anything, and do
/// not exist at all on a single node without a service token.
#[tokio::test]
async fn internal_endpoints() {
    let srv = server().await;
    let base = format!("http://{}", srv.addr);
    let http = reqwest::Client::new();
    let r = http.post(format!("{base}/internal/v1/heartbeat")).header("Content-Type", "application/json").body("{").send().await.unwrap();
    assert_eq!(r.status(), 401, "token before body");
    srv.stop().await.unwrap();

    let mut c = config(Role::All);
    c.service_token = None;
    let single = start_with_world(c, Some(world())).await.unwrap();
    let base = format!("http://{}", single.addr);
    for (method, path) in [("GET", "/internal/v1/key"), ("POST", "/internal/v1/heartbeat")] {
        let r = http.request(method.parse().unwrap(), format!("{base}{path}")).send().await.unwrap();
        assert_eq!(r.status(), 404, "{path}");
    }
    single.stop().await.unwrap();
}

/// Each new group ride holds a code for a while, so an account may only start
/// a few in a row.
#[tokio::test]
async fn starting_group_rides_is_limited() {
    let srv = server().await;
    let base = format!("http://{}", srv.addr);
    let host = Client::sign_up(&base, "Host").await;
    let mut codes = Vec::new();
    for _ in 0..4 {
        codes.push(host.join(Some("new")).await.0);
    }
    assert_eq!(codes, [200, 200, 200, 429]);
    // Public rides and joining a group stay possible.
    assert_eq!(host.join(None).await.0, 200);
    srv.stop().await.unwrap();
}
