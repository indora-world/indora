// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! The realtime part of a node: admits riders with a ticket from the API,
//! runs their WebSocket connections and the rooms they ride in.
//!
//! A ticket is checked before the WebSocket upgrade (signature, audience,
//! this node, not used before), so unauthenticated clients never get a
//! socket. Each connection has a message budget; chat has its own, smaller one.

pub mod room;

use std::collections::HashMap;
use std::sync::Arc;
use std::sync::Mutex;
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};

use axum::extract::ws::{CloseFrame, Message, Utf8Bytes, WebSocket};
use futures_util::{SinkExt, StreamExt};
use tokio::sync::{oneshot, watch};

use crate::auth::{AUD_REALTIME, Keys, TokenError, now_secs};
use crate::directory::{Heartbeat, RoomInfo};
use crate::metrics::Metrics;
use crate::protocol::{self, ClientMsg};
use crate::ratelimit::Bucket;
use crate::until_set;
use crate::world::World;
use room::{Cmd, Member, Room, RoomHandle, notice};

/// A client that sends nothing for this long is disconnected (it sends its
/// state several times a second while riding).
const IDLE: Duration = Duration::from_secs(20);
const PING_EVERY: Duration = Duration::from_secs(10);
pub const MAX_MESSAGE: usize = 4096;
/// Malformed or excess messages tolerated before the connection is closed.
const MAX_STRIKES: u32 = 20;

#[derive(Debug, PartialEq)]
pub enum Reject {
    Ticket,
    WrongNode,
    Reused,
    UnknownMap,
    Full,
    Busy,
}

/// Tells the client the server is shutting down; returns the close frame.
async fn going_away<S: SinkExt<Message> + Unpin>(sink: &mut S) -> Message {
    let _ = sink.send(Message::Text(notice("shutdown"))).await;
    Message::Close(Some(CloseFrame { code: 1001, reason: Utf8Bytes::from_static("server shutdown") }))
}

pub struct Admission {
    pub member: Member,
    pub account: String,
    kick: oneshot::Receiver<()>,
    generation: u64,
}

pub struct Realtime {
    pub node_id: String,
    pub ws_url: String,
    keys: Arc<Keys>,
    world: Arc<World>,
    metrics: Arc<Metrics>,
    room_capacity: usize,
    tick_hz: u32,
    max_connections: usize,
    rooms: Mutex<HashMap<String, RoomHandle>>,
    /// Ticket ids already used, until they expire.
    used: Mutex<HashMap<String, u64>>,
    /// One connection per account on this node: a new one replaces the old.
    accounts: Mutex<HashMap<String, (u64, oneshot::Sender<()>)>>,
    generation: std::sync::atomic::AtomicU64,
    shutdown: watch::Receiver<bool>,
}

impl Realtime {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        node_id: String,
        ws_url: String,
        keys: Arc<Keys>,
        world: Arc<World>,
        metrics: Arc<Metrics>,
        room_capacity: usize,
        tick_hz: u32,
        max_connections: usize,
        shutdown: watch::Receiver<bool>,
    ) -> Realtime {
        Realtime {
            node_id,
            ws_url,
            keys,
            world,
            metrics,
            room_capacity,
            tick_hz,
            max_connections,
            rooms: Mutex::new(HashMap::new()),
            used: Mutex::new(HashMap::new()),
            accounts: Mutex::new(HashMap::new()),
            generation: Default::default(),
            shutdown,
        }
    }

    /// Checks a ticket and joins its room (created on first use).
    pub async fn admit(&self, token: &str) -> Result<Admission, Reject> {
        let claims = self.keys.verify(token, AUD_REALTIME).map_err(|e| match e {
            TokenError::Expired | TokenError::BadSignature | TokenError::Malformed | TokenError::WrongIssuerOrAudience => Reject::Ticket,
        })?;
        let ticket = claims.ticket.ok_or(Reject::Ticket)?;
        if ticket.node != self.node_id {
            return Err(Reject::WrongNode);
        }
        if self.metrics.ws_connections.load(Ordering::Relaxed) as usize >= self.max_connections {
            return Err(Reject::Busy);
        }
        {
            let mut used = self.used.lock().unwrap();
            if used.insert(claims.jti.clone(), claims.exp).is_some() {
                return Err(Reject::Reused);
            }
        }
        let tx = {
            let mut rooms = self.rooms.lock().unwrap();
            if let Some(h) = rooms.get(&ticket.room).filter(|h| !h.tx.is_closed()) {
                h.tx.clone()
            } else {
                let map = self.world.map(&ticket.map).ok_or(Reject::UnknownMap)?;
                let h = Room::spawn(ticket.room.clone(), map, ticket.code.clone(), self.room_capacity, self.tick_hz, self.metrics.clone());
                let tx = h.tx.clone();
                rooms.insert(ticket.room.clone(), h);
                tx
            }
        };
        // An older connection of this account goes first, so that it is
        // told why before its room lets go of it.
        let generation = self.generation.fetch_add(1, Ordering::Relaxed);
        let (kick_tx, kick) = oneshot::channel();
        if let Some((_, old)) = self.accounts.lock().unwrap().insert(claims.sub.clone(), (generation, kick_tx)) {
            let _ = old.send(());
        }
        let (reply, rx) = oneshot::channel();
        let join = Cmd::Join {
            account: claims.sub.clone(),
            name: ticket.name,
            kit: ticket.kit,
            figure: ticket.figure,
            weight: ticket.weight,
            reply,
        };
        let joined = match tx.send(join).await {
            Ok(()) => rx.await.ok().and_then(Result::ok),
            Err(_) => None,
        };
        let Some(member) = joined else {
            self.forget(&claims.sub, generation);
            return Err(Reject::Full);
        };
        Ok(Admission { member, account: claims.sub, kick, generation })
    }

    fn forget(&self, account: &str, generation: u64) {
        let mut accounts = self.accounts.lock().unwrap();
        if accounts.get(account).is_some_and(|(g, _)| *g == generation) {
            accounts.remove(account);
        }
    }

    /// Runs one rider's connection until it ends.
    pub async fn run(self: Arc<Self>, socket: WebSocket, adm: Admission) {
        Metrics::inc(&self.metrics.ws_connections);
        Metrics::inc(&self.metrics.ws_connections_total);
        let Admission { mut member, account, kick, generation } = adm;
        let id = member.id;
        let welcome = std::mem::take(&mut member.welcome);
        let room = member.room().clone();
        let mut snapshots = member.snapshots.clone();
        let mut events = std::mem::replace(&mut member.events, tokio::sync::mpsc::channel(1).1);
        let mut shutdown = self.shutdown.clone();
        let (mut sink, mut stream) = socket.split();
        let mut writer = tokio::spawn(async move {
            if sink.send(Message::Text(welcome.into())).await.is_err() {
                return;
            }
            let mut kick = kick;
            let mut ping = tokio::time::interval(PING_EVERY);
            ping.tick().await;
            let close = |code: u16, reason: &'static str| Message::Close(Some(CloseFrame { code, reason: Utf8Bytes::from_static(reason) }));
            loop {
                // Biased: a kick or shutdown wins, and queued control messages
                // go out before the room's channels are seen as closed.
                let msg = tokio::select! {
                    biased;
                    _ = &mut kick => {
                        let _ = sink.send(Message::Text(notice("replaced"))).await;
                        close(1000, "replaced")
                    }
                    _ = until_set(&mut shutdown) => going_away(&mut sink).await,
                    e = events.recv() => match e {
                        // Whatever else is queued goes out with it, in one flush.
                        Some(text) => {
                            let mut msg = Message::Text(text);
                            for _ in 0..32 {
                                let Ok(next) = events.try_recv() else { break };
                                let _ = sink.feed(msg).await;
                                msg = Message::Text(next);
                            }
                            msg
                        }
                        None if *shutdown.borrow() => going_away(&mut sink).await,
                        None => close(1008, "removed"),
                    },
                    r = snapshots.changed() => match r {
                        Ok(()) => Message::Binary(snapshots.borrow_and_update().clone()),
                        // The room ends on shutdown (the signal is set first) or on an error.
                        Err(_) if *shutdown.borrow() => going_away(&mut sink).await,
                        Err(_) => close(1011, "room closed"),
                    },
                    _ = ping.tick() => Message::Ping(Default::default()),
                };
                let closing = matches!(msg, Message::Close(_));
                if sink.send(msg).await.is_err() || closing {
                    break;
                }
            }
            let _ = sink.close().await;
        });

        let mut budget = Bucket::new(30.0, 60.0);
        let mut chat_budget = Bucket::new(0.5, 3.0);
        let mut strikes = 0u32;
        loop {
            let next = tokio::select! {
                n = tokio::time::timeout(IDLE, stream.next()) => n,
                _ = &mut writer => break,
            };
            let Ok(Some(Ok(msg))) = next else { break };
            if !matches!(msg, Message::Pong(_) | Message::Ping(_)) && !budget.take() {
                strikes += 1;
                Metrics::inc(&self.metrics.rate_limited_total);
                continue;
            }
            match msg {
                Message::Binary(b) => match protocol::decode_state(&b) {
                    Ok((_, state)) => {
                        Metrics::inc(&self.metrics.state_messages_total);
                        let _ = room.try_send(Cmd::State { id, state, at: Instant::now() });
                    }
                    Err(_) => strikes += 1,
                },
                Message::Text(t) => match serde_json::from_str::<ClientMsg>(t.as_str()) {
                    Ok(ClientMsg::Chat { text }) => {
                        if !chat_budget.take() {
                            Metrics::inc(&self.metrics.rate_limited_total);
                            let _ = room.try_send(Cmd::Notice { id, code: "rate_limited" });
                        } else if let Some(text) = crate::text::chat(&text) {
                            let _ = room.send(Cmd::Chat { id, text }).await;
                        }
                    }
                    Err(_) => strikes += 1,
                },
                Message::Close(_) => break,
                Message::Ping(_) | Message::Pong(_) => {}
            }
            if strikes > MAX_STRIKES {
                tracing::info!("closing a connection that broke the protocol");
                Metrics::inc(&self.metrics.ws_rejected_total);
                break;
            }
        }
        writer.abort();
        drop(member); // sends Leave
        self.forget(&account, generation);
        Metrics::dec(&self.metrics.ws_connections);
    }

    /// This node's state for the API.
    pub fn heartbeat(&self) -> Heartbeat {
        let rooms = self.rooms.lock().unwrap();
        let rooms: Vec<RoomInfo> = rooms
            .iter()
            .filter(|(_, h)| !h.tx.is_closed())
            .map(|(id, h)| RoomInfo {
                id: id.clone(),
                map: h.map.clone(),
                code: h.code.clone(),
                riders: h.riders.load(Ordering::Relaxed),
                capacity: h.capacity,
            })
            .collect();
        Heartbeat {
            node: self.node_id.clone(),
            ws_url: self.ws_url.clone(),
            max_connections: self.max_connections,
            connections: self.metrics.ws_connections.load(Ordering::Relaxed) as usize,
            rooms,
        }
    }

    /// Drops closed rooms and expired ticket ids; resets the tick gauge.
    pub fn housekeeping(&self) {
        self.rooms.lock().unwrap().retain(|_, h| !h.tx.is_closed());
        let now = now_secs();
        self.used.lock().unwrap().retain(|_, exp| *exp + 60 > now);
        Metrics::set(&self.metrics.tick_micros_max, 0);
    }

    /// Closes every room. Call after setting the shutdown signal, so that
    /// connections close with "going away" rather than as an error.
    pub async fn shutdown(&self) {
        let rooms: Vec<_> = self.rooms.lock().unwrap().values().map(|h| h.tx.clone()).collect();
        for tx in rooms {
            let _ = tx.send(Cmd::Shutdown).await;
        }
    }

    pub fn room_count(&self) -> usize {
        self.rooms.lock().unwrap().len()
    }
}
