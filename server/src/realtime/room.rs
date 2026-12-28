// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! One room: riders on one map who see each other. Each room is a task that
//! owns its state (no locks): connections send it commands, and on every tick
//! it builds one snapshot per rider with the riders that matter to them.
//!
//! Interest management: the `NEAR` closest riders are in every snapshot, the
//! rest about once a second. Snapshots go through a `watch` channel, so a
//! client that falls behind skips old snapshots instead of queueing them.

use std::collections::HashMap;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};

use axum::extract::ws::Utf8Bytes;
use bytes::Bytes;
use tokio::sync::{mpsc, oneshot, watch};

use crate::metrics::Metrics;
use crate::protocol::{self, FLAG_UNVERIFIED, RiderInfo, RiderState, ServerMsg};
use crate::ratelimit::Bucket;
use crate::validate::Validator;
use crate::world::MapGeo;

/// Riders every snapshot carries at full rate.
pub const NEAR: usize = 48;
/// A rider without state for this long is left out of snapshots.
const STALE: Duration = Duration::from_secs(10);
/// An empty room lives this long before it closes.
const EMPTY_TTL: Duration = Duration::from_secs(60);
/// Control messages queued per connection. Roster changes are batched per
/// tick and chat is limited, so only a stuck connection fills this.
const EVENT_QUEUE: usize = 128;
/// Chat lines a room relays per second (and as a burst), whoever sends them.
const ROOM_CHAT: (f64, f64) = (10.0, 30.0);

pub enum Cmd {
    Join {
        account: String,
        name: String,
        kit: u8,
        figure: u8,
        weight: f32,
        reply: oneshot::Sender<Result<Member, JoinError>>,
    },
    State {
        id: u16,
        state: RiderState,
        at: Instant,
    },
    Chat {
        id: u16,
        text: String,
    },
    Leave {
        id: u16,
    },
    /// A notice for one rider only (e.g. "rate_limited").
    Notice {
        id: u16,
        code: &'static str,
    },
    Shutdown,
}

#[derive(Debug, PartialEq)]
pub enum JoinError {
    Full,
}

/// What a connection gets when it joins.
pub struct Member {
    pub id: u16,
    pub welcome: String,
    pub snapshots: watch::Receiver<Bytes>,
    pub events: mpsc::Receiver<Utf8Bytes>,
    room: mpsc::Sender<Cmd>,
}

impl Member {
    pub fn room(&self) -> &mpsc::Sender<Cmd> {
        &self.room
    }
}

impl Drop for Member {
    /// Leaving is guaranteed, also when the upgrade or the connection fails.
    fn drop(&mut self) {
        let room = self.room.clone();
        let id = self.id;
        if room.try_send(Cmd::Leave { id }).is_err() {
            tokio::spawn(async move {
                let _ = room.send(Cmd::Leave { id }).await;
            });
        }
    }
}

/// Shared view of a room for the node (heartbeats, admission).
pub struct RoomHandle {
    pub tx: mpsc::Sender<Cmd>,
    pub map: String,
    pub code: Option<String>,
    pub riders: Arc<AtomicUsize>,
    pub capacity: usize,
}

struct Rider {
    info: RiderInfo,
    account: String,
    state: Option<RiderState>,
    pos: [f32; 3],
    last_at: Instant,
    validator: Validator,
    snapshots: watch::Sender<Bytes>,
    events: mpsc::Sender<Utf8Bytes>,
}

pub struct Room {
    id: String,
    map: Arc<MapGeo>,
    code: Option<String>,
    capacity: usize,
    tick_hz: u32,
    riders: HashMap<u16, Rider>,
    next_id: u16,
    tick: u32,
    started: Instant,
    count: Arc<AtomicUsize>,
    metrics: Arc<Metrics>,
    /// Roster changes for the next tick.
    joined: Vec<RiderInfo>,
    left: Vec<u16>,
    chat: Bucket,
    /// Reused per tick: (squared distance, index into the live riders).
    scratch: Vec<(f32, usize)>,
}

impl Room {
    /// Starts the room task.
    pub fn spawn(id: String, map: Arc<MapGeo>, code: Option<String>, capacity: usize, tick_hz: u32, metrics: Arc<Metrics>) -> RoomHandle {
        let (tx, rx) = mpsc::channel(1024);
        let count = Arc::new(AtomicUsize::new(0));
        let handle = RoomHandle { tx, map: map.id.clone(), code: code.clone(), riders: count.clone(), capacity };
        let room = Room {
            id,
            map,
            code,
            capacity,
            tick_hz,
            riders: HashMap::new(),
            next_id: 1,
            tick: 0,
            started: Instant::now(),
            count,
            metrics,
            joined: Vec::new(),
            left: Vec::new(),
            chat: Bucket::new(ROOM_CHAT.0, ROOM_CHAT.1),
            scratch: Vec::new(),
        };
        tokio::spawn(room.run(rx, handle.tx.clone()));
        handle
    }

    async fn run(mut self, mut rx: mpsc::Receiver<Cmd>, me: mpsc::Sender<Cmd>) {
        Metrics::inc(&self.metrics.rooms);
        let mut tick = tokio::time::interval(Duration::from_secs_f64(1.0 / self.tick_hz as f64));
        tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        let mut empty_since = Some(Instant::now());
        loop {
            tokio::select! {
                cmd = rx.recv() => {
                    let Some(cmd) = cmd else { break };
                    if matches!(cmd, Cmd::Shutdown) {
                        break;
                    }
                    self.handle(cmd, &me);
                    empty_since = if self.riders.is_empty() { empty_since.or(Some(Instant::now())) } else { None };
                }
                _ = tick.tick() => {
                    if let Some(t) = empty_since && t.elapsed() > EMPTY_TTL {
                        break;
                    }
                    self.snapshot();
                }
            }
        }
        Metrics::sub(&self.metrics.riders, self.riders.len() as u64);
        Metrics::dec(&self.metrics.rooms);
        tracing::debug!(room = %self.id, "room closed");
    }

    fn handle(&mut self, cmd: Cmd, me: &mpsc::Sender<Cmd>) {
        match cmd {
            Cmd::Join { account, name, kit, figure, weight, reply } => {
                let r = self.join(account, name, kit, figure, weight, me);
                let _ = reply.send(r);
            }
            Cmd::State { id, state, at } => self.state(id, state, at),
            Cmd::Chat { id, text } => {
                let Some(r) = self.riders.get(&id) else { return };
                if !self.chat.take() {
                    Metrics::inc(&self.metrics.rate_limited_total);
                    let _ = r.events.try_send(notice("rate_limited"));
                    return;
                }
                let msg = ServerMsg::Chat { id, name: r.info.name.clone(), text };
                Metrics::inc(&self.metrics.chat_messages_total);
                self.broadcast(&msg);
            }
            Cmd::Leave { id } => {
                self.remove(id);
            }
            Cmd::Notice { id, code } => {
                if let Some(r) = self.riders.get(&id) {
                    let _ = r.events.try_send(notice(code));
                }
            }
            Cmd::Shutdown => {}
        }
    }

    fn join(
        &mut self,
        account: String,
        name: String,
        kit: u8,
        figure: u8,
        weight: f32,
        me: &mpsc::Sender<Cmd>,
    ) -> Result<Member, JoinError> {
        // The same account again (a reconnect): the old rider goes now, so
        // nobody sees it twice. Its connection was told by the node.
        let old: Vec<u16> = self.riders.iter().filter(|(_, r)| r.account == account).map(|(id, _)| *id).collect();
        for id in old {
            self.remove(id);
        }
        if self.riders.len() >= self.capacity {
            return Err(JoinError::Full);
        }
        let mut id = self.next_id;
        while id == 0 || self.riders.contains_key(&id) {
            id = id.wrapping_add(1);
        }
        self.next_id = id.wrapping_add(1);
        let info = RiderInfo { id, name, kit, figure };
        let welcome = ServerMsg::Welcome {
            id,
            room: self.id.clone(),
            map: self.map.id.clone(),
            code: self.code.clone(),
            tick_hz: self.tick_hz,
            server_ms: self.now_ms(),
            riders: self.riders.values().map(|r| r.info.clone()).collect(),
        };
        self.joined.push(info.clone());
        let (snap_tx, snap_rx) = watch::channel(Bytes::new());
        let (ev_tx, ev_rx) = mpsc::channel(EVENT_QUEUE);
        self.riders.insert(
            id,
            Rider {
                info,
                account,
                state: None,
                pos: [0.0; 3],
                last_at: Instant::now(),
                validator: Validator::new(weight),
                snapshots: snap_tx,
                events: ev_tx,
            },
        );
        self.count.store(self.riders.len(), Ordering::Relaxed);
        Metrics::inc(&self.metrics.riders);
        Ok(Member { id, welcome: serde_json::to_string(&welcome).unwrap_or_default(), snapshots: snap_rx, events: ev_rx, room: me.clone() })
    }

    fn state(&mut self, id: u16, state: RiderState, at: Instant) {
        let t = at.duration_since(self.started).as_secs_f64();
        let Some(r) = self.riders.get_mut(&id) else { return };
        let Some(route) = self.map.routes.get(state.route as usize) else { return };
        let mut state = state;
        state.d = state.d.rem_euclid(route.length);
        let was_flagged = r.validator.flagged;
        if let Some(issue) = r.validator.check(t, &state, route)
            && !was_flagged
            && r.validator.flagged
        {
            Metrics::inc(&self.metrics.plausibility_flags_total);
            tracing::warn!(room = %self.id, ?issue, "rider marked unverified");
            let _ = r.events.try_send(notice("unverified"));
        }
        if r.validator.flagged {
            state.flags |= FLAG_UNVERIFIED;
        }
        r.pos = route.position(state.d);
        r.state = Some(state);
        r.last_at = at;
    }

    /// Removes a rider; the others learn it with the next roster.
    fn remove(&mut self, id: u16) -> bool {
        if self.riders.remove(&id).is_none() {
            return false;
        }
        Metrics::dec(&self.metrics.riders);
        self.count.store(self.riders.len(), Ordering::Relaxed);
        match self.joined.iter().position(|r| r.id == id) {
            // Joined and left within one tick: nobody needs to hear of it.
            Some(k) => {
                self.joined.swap_remove(k);
            }
            None => self.left.push(id),
        }
        true
    }

    /// Sends the roster changes since the last tick, if any.
    fn flush_roster(&mut self) {
        if self.joined.is_empty() && self.left.is_empty() {
            return;
        }
        let msg = ServerMsg::Roster { joined: std::mem::take(&mut self.joined), left: std::mem::take(&mut self.left) };
        self.broadcast(&msg);
    }

    /// Builds and publishes one snapshot per rider.
    fn snapshot(&mut self) {
        let t0 = Instant::now();
        self.flush_roster();
        self.tick = self.tick.wrapping_add(1);
        let ms = self.now_ms();
        let live: Vec<(u16, [f32; 3], RiderState)> = self
            .riders
            .iter()
            .filter(|(_, r)| t0.duration_since(r.last_at) < STALE)
            .filter_map(|(id, r)| r.state.map(|s| (*id, r.pos, s)))
            .collect();
        let slow_tick = self.tick % self.tick_hz;
        let mut bytes = 0u64;
        let mut entries: Vec<(u16, RiderState)> = Vec::with_capacity(live.len().min(protocol::MAX_ENTRIES));
        for (&me, r) in &self.riders {
            self.scratch.clear();
            let p = r.pos;
            for (i, (id, q, _)) in live.iter().enumerate() {
                if *id != me {
                    let dx = p[0] - q[0];
                    let dz = p[2] - q[2];
                    self.scratch.push((dx * dx + dz * dz, i));
                }
            }
            if self.scratch.len() > NEAR {
                self.scratch.select_nth_unstable_by(NEAR, |a, b| a.0.total_cmp(&b.0));
            }
            entries.clear();
            for (k, &(_, i)) in self.scratch.iter().enumerate() {
                if entries.len() >= protocol::MAX_ENTRIES {
                    break;
                }
                let (id, _, s) = live[i];
                // Far riders about once a second, spread over the ticks.
                if k < NEAR || (id as u32) % self.tick_hz == slow_tick {
                    entries.push((id, s));
                }
            }
            let frame = Bytes::from(protocol::encode_snapshot(self.tick, ms, &entries));
            bytes += frame.len() as u64;
            r.snapshots.send_replace(frame);
        }
        Metrics::add(&self.metrics.snapshot_bytes_total, bytes);
        Metrics::max(&self.metrics.tick_micros_max, t0.elapsed().as_micros() as u64);
    }

    /// Sends a control message to everyone; the text is shared, not copied.
    /// Riders whose queue is full cannot keep up and are removed.
    fn broadcast(&mut self, msg: &ServerMsg) {
        let text = Utf8Bytes::from(serde_json::to_string(msg).unwrap_or_default());
        let mut slow = Vec::new();
        for (id, r) in &self.riders {
            if r.events.try_send(text.clone()).is_err() {
                slow.push((*id, !r.events.is_closed()));
            }
        }
        for (id, was_slow) in slow {
            // Dropping its senders makes the connection close; a closed
            // channel means it is already going.
            if self.remove(id) && was_slow {
                Metrics::inc(&self.metrics.slow_clients_dropped_total);
            }
        }
    }

    fn now_ms(&self) -> u32 {
        self.started.elapsed().as_millis() as u32
    }
}

pub fn notice(code: &str) -> Utf8Bytes {
    Utf8Bytes::from(serde_json::to_string(&ServerMsg::Notice { code: code.into() }).unwrap_or_default())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::decode_snapshot;
    use crate::world::tests::square_map;

    async fn join(h: &RoomHandle, name: &str) -> Member {
        let (tx, rx) = oneshot::channel();
        h.tx.send(Cmd::Join { account: name.into(), name: name.into(), kit: 1, figure: 0, weight: 70.0, reply: tx }).await.unwrap();
        rx.await.unwrap().unwrap()
    }

    fn st(d: f32) -> RiderState {
        RiderState { route: 0, d, lane: 1.6, speed: 8.0, power: 180, cadence: 88, flags: 0 }
    }

    #[tokio::test]
    async fn riders_see_each_other() {
        let h = Room::spawn("r".into(), Arc::new(square_map()), None, 10, 20, Arc::new(Metrics::default()));
        let mut a = join(&h, "a").await;
        let mut b = join(&h, "b").await;
        assert!(b.welcome.contains(r#""name":"a""#));
        let roster = a.events.recv().await.unwrap();
        assert!(roster.as_str().starts_with(r#"{"t":"roster","joined":["#) && roster.as_str().contains(r#""name":"b""#), "{roster}");
        let now = Instant::now();
        h.tx.send(Cmd::State { id: a.id, state: st(10.0), at: now }).await.unwrap();
        h.tx.send(Cmd::State { id: b.id, state: st(30.0), at: now }).await.unwrap();
        tokio::time::sleep(Duration::from_millis(120)).await;
        let snap = b.snapshots.borrow_and_update().clone();
        let (_, _, entries) = decode_snapshot(&snap).unwrap();
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].0, a.id);
        assert!((entries[0].1.d - 10.0).abs() < 0.01);
        h.tx.send(Cmd::Chat { id: a.id, text: "hi".into() }).await.unwrap();
        let mut chat = b.events.recv().await.unwrap();
        while chat.as_str().contains("roster") {
            chat = b.events.recv().await.unwrap();
        }
        assert!(chat.as_str().contains(r#""text":"hi""#), "{chat}");
        let aid = a.id;
        drop(a);
        let left = b.events.recv().await.unwrap();
        assert_eq!(left.as_str(), format!(r#"{{"t":"roster","joined":[],"left":[{aid}]}}"#));
        assert_eq!(h.riders.load(Ordering::Relaxed), 1);
    }

    #[tokio::test]
    async fn full_rooms_refuse() {
        let h = Room::spawn("r".into(), Arc::new(square_map()), None, 2, 5, Arc::new(Metrics::default()));
        let _a = join(&h, "a").await;
        let _b = join(&h, "b").await;
        let (tx, rx) = oneshot::channel();
        h.tx.send(Cmd::Join { account: "c".into(), name: "c".into(), kit: 0, figure: 0, weight: 70.0, reply: tx }).await.unwrap();
        assert_eq!(rx.await.unwrap().err(), Some(JoinError::Full));
    }

    #[tokio::test]
    async fn far_riders_come_once_a_second() {
        let h = Room::spawn("r".into(), Arc::new(square_map()), None, 200, 5, Arc::new(Metrics::default()));
        let mut members = Vec::new();
        for i in 0..80 {
            let mut m = join(&h, &format!("r{i}")).await;
            // A connection drains its events; without that the room drops it as too slow.
            let mut ev = std::mem::replace(&mut m.events, mpsc::channel(1).1);
            tokio::spawn(async move { while ev.recv().await.is_some() {} });
            members.push(m);
        }
        let now = Instant::now();
        for (i, m) in members.iter().enumerate() {
            h.tx.send(Cmd::State { id: m.id, state: st(i as f32 * 4.0), at: now }).await.unwrap();
        }
        let me = &mut members[0];
        let mut seen = std::collections::HashSet::new();
        let mut sizes = Vec::new();
        for _ in 0..2 {
            me.snapshots.changed().await.unwrap(); // the room may tick before all states are in
        }
        me.snapshots.borrow_and_update();
        for _ in 0..6 {
            me.snapshots.changed().await.unwrap();
            let (_, _, e) = decode_snapshot(&me.snapshots.borrow_and_update()).unwrap();
            sizes.push(e.len());
            seen.extend(e.iter().map(|x| x.0));
        }
        // 48 near riders every tick plus a fifth of the other 31.
        assert!(sizes.iter().all(|n| (NEAR..NEAR + 12).contains(n)), "{sizes:?}");
        assert_eq!(seen.len(), 79, "everyone within a second");
    }

    #[tokio::test]
    async fn speed_cheats_are_marked() {
        let h = Room::spawn("r".into(), Arc::new(square_map()), None, 10, 20, Arc::new(Metrics::default()));
        let mut cheat = join(&h, "cheat").await;
        let mut other = join(&h, "other").await;
        let t0 = Instant::now();
        for i in 0..100 {
            let at = t0 + Duration::from_millis(200 * i);
            let s = RiderState { route: 0, d: 50.0 + i as f32 * 3.6, lane: 1.6, speed: 18.0, power: 100, cadence: 90, flags: 0 };
            h.tx.send(Cmd::State { id: cheat.id, state: s, at }).await.unwrap();
        }
        h.tx.send(Cmd::State { id: other.id, state: st(10.0), at: t0 }).await.unwrap();
        let mut noticed = false;
        while let Ok(Some(m)) = tokio::time::timeout(Duration::from_millis(300), cheat.events.recv()).await {
            noticed |= m.as_str().contains("unverified");
        }
        assert!(noticed);
        tokio::time::sleep(Duration::from_millis(100)).await;
        let (_, _, e) = decode_snapshot(&other.snapshots.borrow_and_update()).unwrap();
        assert!(e.iter().any(|x| x.0 == cheat.id && x.1.flags & FLAG_UNVERIFIED != 0));
    }
}
