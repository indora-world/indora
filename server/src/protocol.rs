// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Realtime wire format (docs/PROTOCOL.md). Rider state and snapshots are
//! small little-endian binary frames; rare control messages are JSON text.

use serde::{Deserialize, Serialize};

/// Bumped on any incompatible change; the API refuses other versions.
pub const PROTOCOL: u32 = 1;

pub const KIND_STATE: u8 = 1;
pub const KIND_SNAPSHOT: u8 = 2;
pub const STATE_LEN: usize = 15;
pub const ENTRY_LEN: usize = 14;
pub const SNAPSHOT_HEADER: usize = 10;
/// Most riders in one snapshot.
pub const MAX_ENTRIES: usize = 255;

pub const FLAG_PAUSED: u8 = 1;
pub const FLAG_WAITING: u8 = 2;
pub const FLAG_STANDING: u8 = 4;
/// Set by the server: the plausibility checks failed for this rider.
pub const FLAG_UNVERIFIED: u8 = 128;
const CLIENT_FLAGS: u8 = FLAG_PAUSED | FLAG_WAITING | FLAG_STANDING;

/// One rider's state: where on which route, how fast, how hard.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct RiderState {
    pub route: u8,
    /// Lap distance on the route, metres.
    pub d: f32,
    /// Metres right of the route centre line.
    pub lane: f32,
    /// m/s
    pub speed: f32,
    pub power: u16,
    pub cadence: u8,
    pub flags: u8,
}

impl RiderState {
    fn write(&self, out: &mut Vec<u8>) {
        out.push(self.route);
        out.extend_from_slice(&self.d.to_le_bytes());
        out.push((self.lane * 10.0).round().clamp(-127.0, 127.0) as i8 as u8);
        out.extend_from_slice(&((self.speed * 100.0).round().clamp(0.0, 65535.0) as u16).to_le_bytes());
        out.extend_from_slice(&self.power.to_le_bytes());
        out.push(self.cadence);
        out.push(self.flags);
    }

    fn read(b: &[u8]) -> RiderState {
        RiderState {
            route: b[0],
            d: f32::from_le_bytes([b[1], b[2], b[3], b[4]]),
            lane: b[5] as i8 as f32 / 10.0,
            speed: u16::from_le_bytes([b[6], b[7]]) as f32 / 100.0,
            power: u16::from_le_bytes([b[8], b[9]]),
            cadence: b[10],
            flags: b[11],
        }
    }
}

/// Client → server: `kind, seq:u16, state`.
pub fn encode_state(seq: u16, s: &RiderState) -> Vec<u8> {
    let mut out = Vec::with_capacity(STATE_LEN);
    out.push(KIND_STATE);
    out.extend_from_slice(&seq.to_le_bytes());
    s.write(&mut out);
    out
}

#[derive(Debug, PartialEq)]
pub enum DecodeError {
    Length,
    Kind,
    Value,
}

pub fn decode_state(b: &[u8]) -> Result<(u16, RiderState), DecodeError> {
    if b.len() != STATE_LEN {
        return Err(DecodeError::Length);
    }
    if b[0] != KIND_STATE {
        return Err(DecodeError::Kind);
    }
    let seq = u16::from_le_bytes([b[1], b[2]]);
    let mut s = RiderState::read(&b[3..]);
    if !s.d.is_finite() || s.d < 0.0 || s.d > 1.0e6 || s.lane.abs() > 6.0 || s.speed > 40.0 || s.power > 3000 || s.cadence > 220 {
        return Err(DecodeError::Value);
    }
    s.flags &= CLIENT_FLAGS;
    Ok((seq, s))
}

/// Server → client: `kind, tick:u32, server_ms:u32, count:u8`, then per rider
/// `id:u16, state`.
pub fn encode_snapshot(tick: u32, server_ms: u32, entries: &[(u16, RiderState)]) -> Vec<u8> {
    let n = entries.len().min(MAX_ENTRIES);
    let mut out = Vec::with_capacity(SNAPSHOT_HEADER + n * ENTRY_LEN);
    out.push(KIND_SNAPSHOT);
    out.extend_from_slice(&tick.to_le_bytes());
    out.extend_from_slice(&server_ms.to_le_bytes());
    out.push(n as u8);
    for (id, s) in &entries[..n] {
        out.extend_from_slice(&id.to_le_bytes());
        s.write(&mut out);
    }
    out
}

/// A decoded snapshot: tick, server time (ms) and (rider id, state) entries.
pub type Snapshot = (u32, u32, Vec<(u16, RiderState)>);

pub fn decode_snapshot(b: &[u8]) -> Result<Snapshot, DecodeError> {
    if b.len() < SNAPSHOT_HEADER {
        return Err(DecodeError::Length);
    }
    if b[0] != KIND_SNAPSHOT {
        return Err(DecodeError::Kind);
    }
    let tick = u32::from_le_bytes([b[1], b[2], b[3], b[4]]);
    let ms = u32::from_le_bytes([b[5], b[6], b[7], b[8]]);
    let n = b[9] as usize;
    if b.len() != SNAPSHOT_HEADER + n * ENTRY_LEN {
        return Err(DecodeError::Length);
    }
    let entries = b[SNAPSHOT_HEADER..].chunks(ENTRY_LEN).map(|c| (u16::from_le_bytes([c[0], c[1]]), RiderState::read(&c[2..]))).collect();
    Ok((tick, ms, entries))
}

/// Another rider as the client sees them.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct RiderInfo {
    pub id: u16,
    pub name: String,
    pub kit: u8,
    #[serde(default)]
    pub figure: u8,
}

/// JSON control messages, server → client.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum ServerMsg {
    Welcome {
        id: u16,
        room: String,
        map: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        code: Option<String>,
        tick_hz: u32,
        server_ms: u32,
        riders: Vec<RiderInfo>,
    },
    /// Riders who joined or left since the last tick, sent at most once per
    /// tick. `joined` entries are upserts (they may repeat riders from the
    /// welcome and include the receiver itself); apply `left` first.
    Roster {
        joined: Vec<RiderInfo>,
        left: Vec<u16>,
    },
    Chat {
        id: u16,
        name: String,
        text: String,
    },
    /// `code`: "rate_limited", "shutdown", "replaced", "unverified".
    Notice {
        code: String,
    },
}

/// JSON control messages, client → server.
#[derive(Clone, Debug, Deserialize, Serialize, PartialEq)]
#[serde(tag = "t", rename_all = "snake_case")]
pub enum ClientMsg {
    Chat { text: String },
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample() -> RiderState {
        RiderState { route: 3, d: 1234.5, lane: 1.6, speed: 9.87, power: 245, cadence: 91, flags: FLAG_STANDING }
    }

    #[test]
    fn state_round_trip() {
        let b = encode_state(77, &sample());
        assert_eq!(b.len(), STATE_LEN);
        let (seq, s) = decode_state(&b).unwrap();
        assert_eq!(seq, 77);
        assert_eq!(s, sample());
    }

    /// The same bytes are checked by game/tests/test_online.gd, so client and
    /// server agree on the format.
    #[test]
    fn state_golden_vector() {
        let b = encode_state(77, &sample());
        let hex: String = b.iter().map(|x| format!("{x:02x}")).collect();
        assert_eq!(hex, "014d000300509a4410db03f5005b04");
    }

    #[test]
    fn state_rejects_bad_input() {
        let mut b = encode_state(1, &sample());
        assert_eq!(decode_state(&b[..14]), Err(DecodeError::Length));
        b[0] = 9;
        assert_eq!(decode_state(&b), Err(DecodeError::Kind));
        let nan = RiderState { d: f32::NAN, ..sample() };
        assert_eq!(decode_state(&encode_state(1, &nan)), Err(DecodeError::Value));
        let fast = RiderState { speed: 60.0, ..sample() };
        assert_eq!(decode_state(&encode_state(1, &fast)), Err(DecodeError::Value));
        // Clients cannot set server flags.
        let sneaky = RiderState { flags: FLAG_UNVERIFIED | FLAG_PAUSED, ..sample() };
        assert_eq!(decode_state(&encode_state(1, &sneaky)).unwrap().1.flags, FLAG_PAUSED);
    }

    #[test]
    fn snapshot_round_trip() {
        let entries = vec![(1, sample()), (9, RiderState { route: 0, ..sample() })];
        let b = encode_snapshot(42, 9000, &entries);
        assert_eq!(b.len(), SNAPSHOT_HEADER + 2 * ENTRY_LEN);
        let (tick, ms, back) = decode_snapshot(&b).unwrap();
        assert_eq!((tick, ms), (42, 9000));
        assert_eq!(back, entries);
        assert_eq!(decode_snapshot(&b[..b.len() - 1]), Err(DecodeError::Length));
    }

    #[test]
    fn control_json() {
        let m = ServerMsg::Roster { joined: vec![RiderInfo { id: 2, name: "Ann".into(), kit: 1, figure: 1 }], left: vec![4] };
        assert_eq!(serde_json::to_string(&m).unwrap(), r#"{"t":"roster","joined":[{"id":2,"name":"Ann","kit":1,"figure":1}],"left":[4]}"#);
        let c: ClientMsg = serde_json::from_str(r#"{"t":"chat","text":"hi"}"#).unwrap();
        assert_eq!(c, ClientMsg::Chat { text: "hi".into() });
        assert!(serde_json::from_str::<ClientMsg>(r#"{"t":"admin"}"#).is_err());
    }
}
