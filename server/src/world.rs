// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Route geometry of every map, exported from the game
//! (game/tools/export_online_maps.gd). The server uses it to place riders in
//! the world (who is near whom) and for the plausibility checks (grade).
//! A map's `version` must match the client's, so both see the same roads.

use std::collections::HashMap;
use std::path::Path;
use std::sync::Arc;

use anyhow::{Context, bail};
use serde::Deserialize;

#[derive(Deserialize)]
struct MapFile {
    format: u32,
    map: String,
    version: String,
    step: f32,
    routes: Vec<RouteFile>,
}

#[derive(Deserialize)]
struct RouteFile {
    id: String,
    length_cm: u64,
    /// x, y, z in decimetres, every `step` metres along one lap.
    points: Vec<i32>,
}

pub struct RouteGeo {
    pub id: String,
    pub length: f32,
    step: f32,
    points: Vec<[f32; 3]>,
}

impl RouteGeo {
    fn wrap(&self, d: f32) -> f32 {
        d.rem_euclid(self.length)
    }

    /// World position at lap distance `d` (metres, wraps).
    pub fn position(&self, d: f32) -> [f32; 3] {
        let d = self.wrap(d);
        let n = self.points.len();
        let i = ((d / self.step) as usize).min(n - 1);
        let j = (i + 1) % n;
        // The last segment closes the lap and is usually shorter than a step.
        let seg = if j == 0 { self.length - i as f32 * self.step } else { self.step };
        let t = ((d - i as f32 * self.step) / seg.max(1e-3)).clamp(0.0, 1.0);
        let (a, b) = (self.points[i], self.points[j]);
        [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]
    }

    /// Grade in percent in the riding direction, over ±`step` metres.
    pub fn grade(&self, d: f32) -> f32 {
        let a = self.position(d - self.step);
        let b = self.position(d + self.step);
        let run = ((b[0] - a[0]).powi(2) + (b[2] - a[2]).powi(2)).sqrt();
        if run < 0.5 { 0.0 } else { (b[1] - a[1]) / run * 100.0 }
    }

    /// Shortest signed distance from lap position `from` to `to` (handles the
    /// start / finish line).
    pub fn delta(&self, from: f32, to: f32) -> f32 {
        let mut d = (to - from).rem_euclid(self.length);
        if d > self.length * 0.5 {
            d -= self.length;
        }
        d
    }
}

pub struct MapGeo {
    pub id: String,
    pub version: String,
    pub routes: Vec<RouteGeo>,
}

#[derive(Default)]
pub struct World {
    maps: HashMap<String, Arc<MapGeo>>,
}

impl World {
    /// Loads every `<map>.json` in `dir`.
    pub fn load(dir: &Path) -> anyhow::Result<World> {
        let mut w = World::default();
        let entries = std::fs::read_dir(dir).with_context(|| format!("map data folder {}", dir.display()))?;
        for e in entries {
            let path = e?.path();
            if path.extension().is_some_and(|x| x == "json") {
                let text = std::fs::read_to_string(&path)?;
                let m = World::parse(&text).with_context(|| format!("map file {}", path.display()))?;
                w.maps.insert(m.id.clone(), Arc::new(m));
            }
        }
        if w.maps.is_empty() {
            bail!("no map data in {}", dir.display());
        }
        Ok(w)
    }

    pub fn parse(text: &str) -> anyhow::Result<MapGeo> {
        let f: MapFile = serde_json::from_str(text)?;
        if f.format != 1 {
            bail!("unknown map format {}", f.format);
        }
        if !(1.0..=100.0).contains(&f.step) || f.routes.is_empty() || f.routes.len() > 250 {
            bail!("implausible map data");
        }
        let mut routes = Vec::new();
        for r in f.routes {
            if r.points.len() < 9 || r.points.len() % 3 != 0 || r.length_cm < 10_000 {
                bail!("route {} has too few points", r.id);
            }
            // One point every step from 0 up to (not including) the lap length.
            let length = r.length_cm as f32 / 100.0;
            if r.points.len() / 3 != (r.length_cm as f64 / (f.step as f64 * 100.0)).ceil() as usize {
                bail!("route {}: {} points do not fit its length", r.id, r.points.len() / 3);
            }
            let points = r.points.chunks(3).map(|p| [p[0] as f32 / 10.0, p[1] as f32 / 10.0, p[2] as f32 / 10.0]).collect();
            routes.push(RouteGeo { id: r.id, length, step: f.step, points });
        }
        Ok(MapGeo { id: f.map, version: f.version, routes })
    }

    pub fn insert(&mut self, m: MapGeo) {
        self.maps.insert(m.id.clone(), Arc::new(m));
    }

    pub fn map(&self, id: &str) -> Option<Arc<MapGeo>> {
        self.maps.get(id).cloned()
    }

    pub fn versions(&self) -> HashMap<String, String> {
        self.maps.iter().map(|(k, m)| (k.clone(), m.version.clone())).collect()
    }
}

#[cfg(test)]
pub mod tests {
    use super::*;

    /// A square loop 400 m round, rising 10 m on the first side.
    pub fn square_map() -> MapGeo {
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
        let json = serde_json::json!({"format": 1, "map": "test", "version": "v1", "step": 20.0,
            "routes": [{"id": "square", "length_cm": 40000, "points": pts}]});
        World::parse(&json.to_string()).unwrap()
    }

    #[test]
    fn samples_and_grades() {
        let m = square_map();
        let r = &m.routes[0];
        let p = r.position(50.0);
        assert!((p[0] - 50.0).abs() < 0.01 && (p[1] - 5.0).abs() < 0.01);
        assert!((r.grade(50.0) - 10.0).abs() < 0.1);
        assert!((r.position(450.0)[0] - 50.0).abs() < 0.01);
        assert!((r.delta(390.0, 10.0) - 20.0).abs() < 0.01);
        assert!((r.delta(10.0, 390.0) + 20.0).abs() < 0.01);
    }

    #[test]
    fn the_last_segment_closes_the_lap() {
        // 10 points every 20 m on a straight line, lap 190 m: the closing
        // segment (180 m -> 0) is 10 m long and must end exactly at the start.
        let pts: Vec<i32> = (0..10).flat_map(|i| [i * 200, 0, 0]).collect();
        let json = serde_json::json!({"format": 1, "map": "t", "version": "v", "step": 20.0,
            "routes": [{"id": "r", "length_cm": 19000, "points": pts}]});
        let m = World::parse(&json.to_string()).unwrap();
        let r = &m.routes[0];
        assert!((r.position(185.0)[0] - 90.0).abs() < 0.01, "{:?}", r.position(185.0));
        assert!(r.position(189.99)[0].abs() < 0.2);
        // Point counts must fit the length.
        let bad = serde_json::json!({"format": 1, "map": "t", "version": "v", "step": 20.0,
            "routes": [{"id": "r", "length_cm": 30000, "points": pts}]});
        assert!(World::parse(&bad.to_string()).is_err());
    }

    #[test]
    fn rejects_bad_files() {
        assert!(World::parse(r#"{"format":2,"map":"x","version":"v","step":20,"routes":[]}"#).is_err());
        assert!(
            World::parse(r#"{"format":1,"map":"x","version":"v","step":20,"routes":[{"id":"r","length_cm":40000,"points":[1,2]}]}"#)
                .is_err()
        );
    }

    #[test]
    fn loads_the_exported_maps() {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("data/maps");
        if dir.exists() {
            let w = World::load(&dir).unwrap();
            for id in ["valley", "fantasy", "volcano"] {
                let m = w.map(id).unwrap_or_else(|| panic!("map {id}"));
                assert!(m.routes.len() >= 10, "{id} routes");
                for r in &m.routes {
                    assert!(r.length > 1000.0, "{} length", r.id);
                    assert!(r.grade(r.length * 0.5).abs() < 30.0);
                }
            }
        }
    }
}
