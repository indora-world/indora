// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Road layout over a heightmap: A* over (lattice node, heading) states.
//!
//! The road moves between nodes of a lattice `step` map cells apart in one of 16
//! headings and may turn by at most two heading steps (~45°) per move, so bends
//! keep a drivable radius and steep ground is climbed by winding traverses and
//! switchbacks instead of straight up. Ground steeper than `grade_ok` costs
//! quadratically more; bumps between two nodes (cut and fill) cost extra.

use std::cmp::Ordering;
use std::collections::BinaryHeap;

/// Heading vectors in lattice units, counter-clockwise, roughly 22.5° apart.
const DIRS: [(i32, i32); 16] = [
    (1, 0), (2, 1), (1, 1), (1, 2), (0, 1), (-1, 2), (-1, 1), (-2, 1),
    (-1, 0), (-2, -1), (-1, -1), (-1, -2), (0, -1), (1, -2), (1, -1), (2, -1),
];

pub struct PathParams {
    pub step: i32,
    pub grade_ok: f32,
    pub start_dir: usize,
}

#[derive(Copy, Clone)]
struct Open {
    f: f32,
    state: usize,
}

impl PartialEq for Open {
    fn eq(&self, o: &Self) -> bool {
        self.f == o.f
    }
}
impl Eq for Open {}
impl PartialOrd for Open {
    fn partial_cmp(&self, o: &Self) -> Option<Ordering> {
        Some(self.cmp(o))
    }
}
impl Ord for Open {
    fn cmp(&self, o: &Self) -> Ordering {
        // Min-heap on f.
        o.f.partial_cmp(&self.f).unwrap_or(Ordering::Equal)
    }
}

/// Heading index (0..16) closest to a direction.
pub fn heading_of(dx: f32, dz: f32) -> usize {
    let a = dz.atan2(dx);
    let mut best = 0;
    let mut bd = f32::MAX;
    for (k, d) in DIRS.iter().enumerate() {
        let b = (d.1 as f32).atan2(d.0 as f32);
        let mut diff = (a - b).abs() % std::f32::consts::TAU;
        if diff > std::f32::consts::PI {
            diff = std::f32::consts::TAU - diff;
        }
        if diff < bd {
            bd = diff;
            best = k;
        }
    }
    best
}

/// Path from `start` to `goal` (map cell coordinates), as map cell coordinates
/// of the lattice nodes visited. Empty when the goal cannot be reached.
pub fn road_path(h: &[f32], blocked: &[u8], res: usize, cell: f32, start: (i32, i32), goal: (i32, i32), p: &PathParams) -> Vec<(i32, i32)> {
    let step = p.step.max(1);
    // Lattice anchored at the start node.
    let a_min = -(start.0 / step);
    let b_min = -(start.1 / step);
    let w = ((res as i32 - 1 - start.0) / step - a_min + 1) as usize;
    let hgt = ((res as i32 - 1 - start.1) / step - b_min + 1) as usize;
    let to_cell = |a: i32, b: i32| (start.0 + a * step, start.1 + b * step);
    let node = |a: i32, b: i32| ((b - b_min) as usize) * w + (a - a_min) as usize;
    let inside = |i: i32, j: i32| i >= 0 && j >= 0 && (i as usize) < res && (j as usize) < res;
    let hat = |i: i32, j: i32| h[j as usize * res + i as usize];
    let free = |i: i32, j: i32| inside(i, j) && blocked[j as usize * res + i as usize] == 0;
    let goal_ab = ((goal.0 - start.0) as f32 / step as f32, (goal.1 - start.1) as f32 / step as f32);
    let unit = step as f32 * cell;
    let heur = |a: i32, b: i32| ((a as f32 - goal_ab.0).powi(2) + (b as f32 - goal_ab.1).powi(2)).sqrt() * unit;

    let states = w * hgt * 16;
    let mut g = vec![f32::INFINITY; states];
    let mut came = vec![usize::MAX; states];
    let mut heap = BinaryHeap::new();
    let s0 = node(0, 0) * 16 + p.start_dir % 16;
    g[s0] = 0.0;
    heap.push(Open { f: heur(0, 0), state: s0 });
    let mut reached = usize::MAX;
    while let Some(Open { f: _, state }) = heap.pop() {
        let n = state / 16;
        let d = state % 16;
        let a = (n % w) as i32 + a_min;
        let b = (n / w) as i32 + b_min;
        if heur(a, b) <= unit * 1.01 {
            reached = state;
            break;
        }
        let gc = g[state];
        let (ci, cj) = to_cell(a, b);
        let h0 = hat(ci, cj);
        for t in -2i32..=2 {
            let nd = ((d as i32 + t).rem_euclid(16)) as usize;
            let (dx, dz) = DIRS[nd];
            let (na, nb) = (a + dx, b + dz);
            let (ni, nj) = to_cell(na, nb);
            let (mi, mj) = ((ci + ni) / 2, (cj + nj) / 2);
            if !free(ni, nj) || !free(mi, mj) {
                continue;
            }
            let len = ((dx * dx + dz * dz) as f32).sqrt() * unit;
            let h1 = hat(ni, nj);
            let hm = hat(mi, mj);
            let grade = (h1 - h0).abs() / len;
            let over = (grade - p.grade_ok).max(0.0);
            let bump = (hm - 0.5 * (h0 + h1)).abs();
            let turn = [0.0, 0.03, 0.15][t.unsigned_abs() as usize];
            let cost = len * (1.0 + 0.5 * grade + 900.0 * over * over + turn) + bump * 4.0;
            let ns = node(na, nb) * 16 + nd;
            let ng = gc + cost;
            if ng < g[ns] {
                g[ns] = ng;
                came[ns] = state;
                heap.push(Open { f: ng + heur(na, nb), state: ns });
            }
        }
    }
    if reached == usize::MAX {
        return Vec::new();
    }
    let mut out = Vec::new();
    let mut s = reached;
    loop {
        let n = s / 16;
        out.push(to_cell((n % w) as i32 + a_min, (n / w) as i32 + b_min));
        if came[s] == usize::MAX {
            break;
        }
        s = came[s];
    }
    out.reverse();
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A cone 160 m high: the road must wind up instead of going straight.
    #[test]
    fn climbs_a_cone_within_the_grade() {
        let res = 257;
        let cell = 8.0;
        let mut h = vec![0.0f32; res * res];
        for j in 0..res {
            for i in 0..res {
                let d = (((i as f32 - 128.0).powi(2) + (j as f32 - 128.0).powi(2)).sqrt()) * cell;
                h[j * res + i] = (160.0 - d * 0.25).max(0.0);
            }
        }
        let blocked = vec![0u8; res * res];
        let p = PathParams { step: 2, grade_ok: 0.07, start_dir: 0 };
        let path = road_path(&h, &blocked, res, cell, (20, 128), (126, 128), &p);
        assert!(path.len() > 10, "no path");
        let mut length = 0.0;
        let mut worst: f32 = 0.0;
        for k in 1..path.len() {
            let (a, b) = (path[k - 1], path[k]);
            let l = (((a.0 - b.0).pow(2) + (a.1 - b.1).pow(2)) as f32).sqrt() * cell;
            let dh = (h[b.1 as usize * res + b.0 as usize] - h[a.1 as usize * res + a.0 as usize]).abs();
            length += l;
            worst = worst.max(dh / l);
        }
        let direct = (126.0 - 20.0) * cell;
        assert!(length > direct * 1.8, "road {length} m vs direct {direct} m");
        assert!(worst < 0.12, "worst grade {worst}");
    }

    #[test]
    fn headings() {
        assert_eq!(heading_of(1.0, 0.0), 0);
        assert_eq!(heading_of(0.0, 1.0), 4);
        assert_eq!(heading_of(-1.0, 0.0), 8);
        assert_eq!(heading_of(0.0, -1.0), 12);
    }
}
