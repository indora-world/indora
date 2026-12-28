// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Where riders go: the API keeps a directory of realtime nodes (from their
//! heartbeats) and hands out rooms. Public rooms are filled before new ones
//! open, so riders meet; group rides get a short code friends can share.
//! Rooms are created lazily by the node when the first ticket arrives, so
//! assigning a room needs no call to the node.

use std::collections::{BTreeMap, HashMap};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};

/// Code alphabet without look-alikes (0/O, 1/I/L).
const CODE_CHARS: &[u8] = b"ABCDEFGHJKMNPQRSTUVWXYZ23456789";
const CODE_LEN: usize = 6;
/// Public rooms take new riders up to this share of their capacity, so groups
/// of friends joining one by one still fit.
const SOFT_FILL: f32 = 0.8;
const NODE_TIMEOUT: Duration = Duration::from_secs(15);
const PLANNED_TTL: Duration = Duration::from_secs(90);
const GROUP_IDLE: Duration = Duration::from_secs(30 * 60);
/// Open group codes at most (memory bound; codes of empty groups expire after
/// `GROUP_IDLE`).
const MAX_GROUPS: usize = 20_000;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct RoomInfo {
    pub id: String,
    pub map: String,
    #[serde(default)]
    pub code: Option<String>,
    pub riders: usize,
    pub capacity: usize,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct Heartbeat {
    pub node: String,
    pub ws_url: String,
    pub max_connections: usize,
    pub connections: usize,
    pub rooms: Vec<RoomInfo>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Assignment {
    pub node: String,
    pub ws_url: String,
    pub room: String,
    pub map: String,
    pub code: Option<String>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum JoinKind {
    Public,
    CreateGroup,
    Group(String),
}

#[derive(Debug, PartialEq)]
pub enum AssignError {
    NoNodes,
    UnknownGroup,
    /// The group rides on another map.
    GroupMap(String),
    Full,
}

struct Planned {
    map: String,
    code: Option<String>,
    joins: usize,
    at: Instant,
}

struct Node {
    hb: Heartbeat,
    seen: Instant,
    /// Rooms and joins handed out since the last heartbeat.
    planned: HashMap<String, Planned>,
}

impl Node {
    fn load(&self) -> f32 {
        let pending: usize = self.planned.values().map(|p| p.joins).sum();
        (self.hb.connections + pending) as f32 / self.hb.max_connections.max(1) as f32
    }

    /// Riders in a room including planned joins.
    fn riders(&self, room: &str) -> usize {
        let live = self.hb.rooms.iter().find(|r| r.id == room).map_or(0, |r| r.riders);
        live + self.planned.get(room).map_or(0, |p| p.joins)
    }
}

/// A group ride as the database keeps it over a restart. Not who rides in it.
#[derive(Clone, Debug, PartialEq)]
pub struct OpenGroup {
    pub code: String,
    pub map: String,
}

struct Group {
    node: String,
    room: String,
    map: String,
    last_active: Instant,
}

#[derive(Default)]
struct Inner {
    nodes: HashMap<String, Node>,
    groups: HashMap<String, Group>,
}

pub struct Directory {
    inner: Mutex<Inner>,
    room_capacity: usize,
    /// Kept up to date by heartbeats and prune, so `/v1/info` (public, not
    /// rate limited) never needs the directory's lock.
    online: Mutex<Online>,
}

/// Riders online on all nodes: in all and per map (maps with riders only).
/// Numbers only: who rides is never public.
#[derive(Clone, Debug, Default, Serialize, PartialEq)]
pub struct Online {
    pub riders: usize,
    pub maps: BTreeMap<String, usize>,
}

impl Online {
    fn of(g: &Inner) -> Online {
        let mut o = Online::default();
        for r in g.nodes.values().flat_map(|n| n.hb.rooms.iter()).filter(|r| r.riders > 0) {
            o.riders += r.riders;
            *o.maps.entry(r.map.clone()).or_default() += r.riders;
        }
        o
    }
}

impl Directory {
    pub fn new(room_capacity: usize) -> Directory {
        Directory { inner: Mutex::new(Inner::default()), room_capacity, online: Mutex::new(Online::default()) }
    }

    pub fn heartbeat(&self, hb: Heartbeat) {
        let mut g = self.inner.lock().unwrap();
        let now = Instant::now();
        for r in &hb.rooms {
            let Some(code) = &r.code else { continue };
            match g.groups.get_mut(code) {
                Some(grp) if grp.room == r.id && r.riders > 0 => grp.last_active = now,
                Some(_) => {}
                // A group this API node does not know (it restarted): the
                // realtime node still has the room, so the code keeps working.
                None => {
                    let grp = Group { node: hb.node.clone(), room: r.id.clone(), map: r.map.clone(), last_active: now };
                    g.groups.insert(code.clone(), grp);
                }
            }
        }
        let node = g.nodes.entry(hb.node.clone()).or_insert_with(|| Node { hb: hb.clone(), seen: now, planned: HashMap::new() });
        // Joins the node now reports replace the planned ones.
        node.planned.retain(|id, p| !hb.rooms.iter().any(|r| &r.id == id) && now.duration_since(p.at) < PLANNED_TTL);
        node.hb = hb;
        node.seen = now;
        *self.online.lock().unwrap() = Online::of(&g);
    }

    /// Riders online now (as of the last heartbeats).
    pub fn online(&self) -> Online {
        self.online.lock().unwrap().clone()
    }

    pub fn assign(&self, map: &str, kind: JoinKind) -> Result<Assignment, AssignError> {
        let mut g = self.inner.lock().unwrap();
        let now = Instant::now();
        g.nodes.retain(|_, n| now.duration_since(n.seen) < NODE_TIMEOUT);
        let cap = self.room_capacity;
        let (node_id, room, code) = match kind {
            JoinKind::Public => {
                let soft = ((cap as f32 * SOFT_FILL) as usize).max(1);
                let mut best: Option<(String, String, usize)> = None;
                for (nid, n) in &g.nodes {
                    let rooms = n.hb.rooms.iter().filter(|r| r.code.is_none() && r.map == map).map(|r| r.id.clone());
                    let planned = n.planned.iter().filter(|(_, p)| p.code.is_none() && p.map == map).map(|(id, _)| id.clone());
                    for id in rooms.chain(planned) {
                        let riders = n.riders(&id);
                        if riders < soft && best.as_ref().is_none_or(|b| riders > b.2) {
                            best = Some((nid.clone(), id, riders));
                        }
                    }
                }
                match best {
                    Some((nid, room, _)) => (nid, room, None),
                    None => (least_loaded(&g)?, crate::auth::random_id(9), None),
                }
            }
            JoinKind::CreateGroup => {
                if g.groups.len() >= MAX_GROUPS {
                    return Err(AssignError::NoNodes);
                }
                let mut code = new_code();
                while g.groups.contains_key(&code) {
                    code = new_code();
                }
                let nid = least_loaded(&g)?;
                let room = crate::auth::random_id(9);
                g.groups.insert(code.clone(), Group { node: nid.clone(), room: room.clone(), map: map.into(), last_active: now });
                (nid, room, Some(code))
            }
            JoinKind::Group(code) => {
                let code = code.trim().to_ascii_uppercase();
                let live: Vec<String> = g.nodes.keys().cloned().collect();
                let fallback = least_loaded(&g).ok();
                let Some(grp) = g.groups.get_mut(&code) else { return Err(AssignError::UnknownGroup) };
                if grp.map != map {
                    return Err(AssignError::GroupMap(grp.map.clone()));
                }
                if !live.contains(&grp.node) {
                    // Its node went away: the group moves to a new room.
                    grp.node = fallback.ok_or(AssignError::NoNodes)?;
                    grp.room = crate::auth::random_id(9);
                }
                grp.last_active = now;
                let (nid, room) = (grp.node.clone(), grp.room.clone());
                if g.nodes[&nid].riders(&room) >= cap {
                    return Err(AssignError::Full);
                }
                (nid, room, Some(code))
            }
        };
        let node = g.nodes.get_mut(&node_id).ok_or(AssignError::NoNodes)?;
        let p = node.planned.entry(room.clone()).or_insert_with(|| Planned { map: map.into(), code: code.clone(), joins: 0, at: now });
        p.joins += 1;
        p.at = now;
        Ok(Assignment { node: node_id, ws_url: node.hb.ws_url.clone(), room, map: map.into(), code })
    }

    /// Forgets dead nodes and idle group codes.
    pub fn prune(&self) {
        let mut g = self.inner.lock().unwrap();
        let now = Instant::now();
        g.nodes.retain(|_, n| now.duration_since(n.seen) < NODE_TIMEOUT);
        g.groups.retain(|_, grp| now.duration_since(grp.last_active) < GROUP_IDLE);
        *self.online.lock().unwrap() = Online::of(&g);
    }

    /// The open group rides of this node, whose rooms end when it restarts.
    /// The other nodes report theirs again.
    pub fn groups_of(&self, node: &str) -> Vec<OpenGroup> {
        let g = self.inner.lock().unwrap();
        let own = g.groups.iter().filter(|(_, grp)| grp.node == node);
        own.map(|(code, grp)| OpenGroup { code: code.clone(), map: grp.map.clone() }).collect()
    }

    /// Opens the group rides from before a restart again, each in a new room.
    pub fn reopen(&self, node: &str, groups: Vec<OpenGroup>) {
        let last_active = Instant::now();
        let mut g = self.inner.lock().unwrap();
        for o in groups {
            g.groups.insert(o.code, Group { node: node.into(), room: crate::auth::random_id(9), map: o.map, last_active });
        }
    }

    /// (live nodes, rooms, riders)
    pub fn stats(&self) -> (usize, usize, usize) {
        let g = self.inner.lock().unwrap();
        let rooms = g.nodes.values().map(|n| n.hb.rooms.len()).sum();
        let riders = g.nodes.values().flat_map(|n| n.hb.rooms.iter()).map(|r| r.riders).sum();
        (g.nodes.len(), rooms, riders)
    }
}

fn least_loaded(g: &Inner) -> Result<String, AssignError> {
    g.nodes
        .iter()
        .filter(|(_, n)| n.load() < 1.0)
        .min_by(|a, b| a.1.load().total_cmp(&b.1.load()).then_with(|| a.0.cmp(b.0)))
        .map(|(id, _)| id.clone())
        .ok_or(AssignError::NoNodes)
}

fn new_code() -> String {
    // Rejection sampling: every character equally likely.
    let limit = (256 / CODE_CHARS.len() * CODE_CHARS.len()) as u8;
    let mut code = String::with_capacity(CODE_LEN);
    while code.len() < CODE_LEN {
        for b in crate::auth::random_bytes::<16>() {
            if b < limit && code.len() < CODE_LEN {
                code.push(CODE_CHARS[b as usize % CODE_CHARS.len()] as char);
            }
        }
    }
    code
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hb(node: &str, rooms: Vec<RoomInfo>) -> Heartbeat {
        let connections = rooms.iter().map(|r| r.riders).sum();
        Heartbeat { node: node.into(), ws_url: format!("ws://{node}/v1/realtime"), max_connections: 100, connections, rooms }
    }

    fn room(id: &str, map: &str, riders: usize, code: Option<&str>) -> RoomInfo {
        RoomInfo { id: id.into(), map: map.into(), code: code.map(Into::into), riders, capacity: 10 }
    }

    #[test]
    fn online_counts_riders_per_map() {
        let d = Directory::new(10);
        assert_eq!(d.online(), Online::default());
        d.heartbeat(hb("a", vec![room("r1", "valley", 3, None), room("r2", "volcano", 1, Some("ABC234")), room("r3", "fantasy", 0, None)]));
        d.heartbeat(hb("b", vec![room("r4", "valley", 2, None)]));
        let o = d.online();
        assert_eq!(o.riders, 6);
        assert_eq!(o.maps, BTreeMap::from([("valley".to_string(), 5), ("volcano".to_string(), 1)]));
        d.heartbeat(hb("b", vec![]));
        assert_eq!(d.online().riders, 4);
    }

    #[test]
    fn no_nodes_no_rooms() {
        let d = Directory::new(10);
        assert_eq!(d.assign("valley", JoinKind::Public), Err(AssignError::NoNodes));
    }

    #[test]
    fn public_rooms_fill_before_new_ones_open() {
        let d = Directory::new(10);
        d.heartbeat(hb("a", vec![room("r1", "valley", 3, None), room("r2", "valley", 5, None), room("r3", "fantasy", 1, None)]));
        assert_eq!(d.assign("valley", JoinKind::Public).unwrap().room, "r2");
        assert_eq!(d.assign("valley", JoinKind::Public).unwrap().room, "r2");
        assert_eq!(d.assign("valley", JoinKind::Public).unwrap().room, "r2"); // 8 of 10: soft limit
        assert_eq!(d.assign("valley", JoinKind::Public).unwrap().room, "r1");
        // A map without rooms gets a new one, and the next rider joins it too.
        let a = d.assign("volcano", JoinKind::Public).unwrap();
        assert_eq!(d.assign("volcano", JoinKind::Public).unwrap().room, a.room);
    }

    #[test]
    fn new_rooms_go_to_the_least_loaded_node() {
        let d = Directory::new(10);
        d.heartbeat(hb("a", vec![room("r1", "valley", 8, None)]));
        d.heartbeat(hb("b", vec![room("r2", "valley", 2, Some("XYZ"))]));
        let a = d.assign("fantasy", JoinKind::Public).unwrap();
        assert_eq!(a.node, "b");
        assert_eq!(a.ws_url, "ws://b/v1/realtime");
    }

    #[test]
    fn groups() {
        let d = Directory::new(3);
        d.heartbeat(hb("a", vec![]));
        let host = d.assign("valley", JoinKind::CreateGroup).unwrap();
        let code = host.code.clone().unwrap();
        assert_eq!(code.len(), CODE_LEN);
        let friend = d.assign("valley", JoinKind::Group(code.to_lowercase())).unwrap();
        assert_eq!(friend.room, host.room);
        assert_eq!(d.assign("fantasy", JoinKind::Group(code.clone())), Err(AssignError::GroupMap("valley".into())));
        assert_eq!(d.assign("valley", JoinKind::Group("NOPE22".into())), Err(AssignError::UnknownGroup));
        d.assign("valley", JoinKind::Group(code.clone())).unwrap();
        assert_eq!(d.assign("valley", JoinKind::Group(code.clone())), Err(AssignError::Full));
        // Public riders never land in a group's room.
        assert_ne!(d.assign("valley", JoinKind::Public).unwrap().room, host.room);
    }

    #[test]
    fn groups_survive_an_api_restart() {
        // A fresh directory learns the group from the realtime node's heartbeat.
        let d = Directory::new(10);
        d.heartbeat(hb("a", vec![room("r1", "valley", 2, Some("ABC234"))]));
        let friend = d.assign("valley", JoinKind::Group("abc234".into())).unwrap();
        assert_eq!((friend.node.as_str(), friend.room.as_str()), ("a", "r1"));
    }

    /// Only the rooms of the node that restarts end. A group on another node
    /// stays where it is, even if somebody joins before its next heartbeat.
    #[test]
    fn a_node_reopens_its_own_groups() {
        let elsewhere = || hb("b", vec![room("r2", "volcano", 1, Some("XYZ789"))]);
        let d = Directory::new(10);
        d.heartbeat(hb("a", vec![room("r1", "valley", 2, Some("ABC234"))]));
        d.heartbeat(elsewhere());
        let kept = d.groups_of("a");
        assert_eq!(kept, [OpenGroup { code: "ABC234".into(), map: "valley".into() }]);

        let d = Directory::new(10);
        d.reopen("a", kept);
        d.heartbeat(hb("a", vec![]));
        let first = d.assign("valley", JoinKind::Group("ABC234".into())).unwrap();
        let second = d.assign("valley", JoinKind::Group("ABC234".into())).unwrap();
        assert_eq!((first.node.as_str(), &first.room), ("a", &second.room));
        assert_eq!(d.assign("volcano", JoinKind::Group("XYZ789".into())), Err(AssignError::UnknownGroup));
        d.heartbeat(elsewhere());
        assert_eq!(d.assign("volcano", JoinKind::Group("XYZ789".into())).unwrap().room, "r2");
    }

    #[test]
    fn codes_use_the_whole_alphabet() {
        let mut seen = std::collections::HashSet::new();
        for _ in 0..400 {
            let c = new_code();
            assert_eq!(c.len(), CODE_LEN);
            seen.extend(c.bytes());
        }
        assert!(seen.iter().all(|b| CODE_CHARS.contains(b)));
        assert_eq!(seen.len(), CODE_CHARS.len());
    }

    #[test]
    fn heartbeats_replace_planned_joins() {
        let d = Directory::new(10);
        d.heartbeat(hb("a", vec![]));
        let a = d.assign("valley", JoinKind::Public).unwrap();
        d.heartbeat(hb("a", vec![room(&a.room, "valley", 1, None)]));
        assert_eq!(d.stats(), (1, 1, 1));
        assert_eq!(d.assign("valley", JoinKind::Public).unwrap().room, a.room);
    }
}
