// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Rock faces near the roads: a dense mesh laid over the steep parts of the
//! render-grid terrain and pushed outwards by the displacement map of the rock
//! scan the terrain shader draws there, at two scales (crags, then blocks).
//! Where the land gets gentle, near the road and around buildings the mesh dives
//! under the terrain, which itself stays as it is.

use std::collections::HashMap;

const CHUNK: usize = 32; // terrain cells per chunk side
const SINK: f32 = 0.7; // metres below the terrain where there is no rock

pub struct CliffParams {
    pub tile: f32,      // metres per repeat of the scan (blocks)
    pub tile_big: f32,  // ... and of its enlarged copy (crags)
    pub amp: f32,       // metres the blocks stand out
    pub amp_big: f32,   // ... and the crags
    pub range: f32,     // metres from a road
    pub slope: [f32; 2],// 1 - normal.y where rock starts / is full
    pub outcrops: f32,  // share of the hillsides below that slope with rock coming through, 0..1
}

pub struct Input<'a> {
    pub heights: &'a [f32], // render grid
    pub res: usize,
    pub cell: f32,
    pub half: f32,
    pub road_dist: &'a [f32], // render grid, metres
    pub disp: &'a [u8],       // square 8-bit displacement map
    pub keep_out: &'a [[f32; 3]], // x, z, radius
}

#[derive(Default)]
pub struct CliffChunk {
    pub verts: Vec<[f32; 3]>,
    pub normals: Vec<[f32; 3]>,
    pub uvs: Vec<[f32; 2]>,  // x, z of the point on the crags the blocks stand on
    pub uv2s: Vec<[f32; 2]>, // its height, unused
    pub tangents: Vec<f32>,
    pub indices: Vec<i32>,
}

/// Distance to the nearest road for every node, from the exact values near it
/// (anything above 1e8 is unknown) by a two-pass chamfer transform.
pub fn spread_distance(d: &mut [f32], res: usize, cell: f32) {
    let diag = cell * std::f32::consts::SQRT_2;
    for _ in 0..2 {
        for j in 0..res {
            for i in 0..res {
                let k = j * res + i;
                let mut v = d[k];
                if i > 0 { v = v.min(d[k - 1] + cell); }
                if j > 0 {
                    v = v.min(d[k - res] + cell);
                    if i > 0 { v = v.min(d[k - res - 1] + diag); }
                    if i + 1 < res { v = v.min(d[k - res + 1] + diag); }
                }
                d[k] = v;
            }
        }
        for j in (0..res).rev() {
            for i in (0..res).rev() {
                let k = j * res + i;
                let mut v = d[k];
                if i + 1 < res { v = v.min(d[k + 1] + cell); }
                if j + 1 < res {
                    v = v.min(d[k + res] + cell);
                    if i + 1 < res { v = v.min(d[k + res + 1] + diag); }
                    if i > 0 { v = v.min(d[k + res - 1] + diag); }
                }
                d[k] = v;
            }
        }
    }
}

fn smoothstep(a: f32, b: f32, x: f32) -> f32 {
    let t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

fn norm(v: [f32; 3]) -> [f32; 3] {
    let l = (v[0] * v[0] + v[1] * v[1] + v[2] * v[2]).sqrt().max(1e-9);
    [v[0] / l, v[1] / l, v[2] / l]
}

/// Smooth value noise, 0..1, one cell per unit.
fn noise(x: f32, y: f32) -> f32 {
    let (fx, fy) = (x.floor(), y.floor());
    let hash = |i: i32, j: i32| {
        let mut h = (i as u32).wrapping_mul(0x9E37_79B1) ^ (j as u32).wrapping_mul(0x85EB_CA77);
        h = (h ^ (h >> 15)).wrapping_mul(0x2C1B_3C6D);
        h = (h ^ (h >> 12)).wrapping_mul(0x297A_2D39);
        ((h ^ (h >> 15)) & 0xFFFF) as f32 / 65535.0
    };
    let (i, j) = (fx as i32, fy as i32);
    let (u, v) = (smoothstep(0.0, 1.0, x - fx), smoothstep(0.0, 1.0, y - fy));
    let top = hash(i, j) * (1.0 - u) + hash(i + 1, j) * u;
    let bot = hash(i, j + 1) * (1.0 - u) + hash(i + 1, j + 1) * u;
    top * (1.0 - v) + bot * v
}

/// Triplanar weights; must match rock_weights() in terrain.gdshader.
pub fn rock_weights(n: [f32; 3]) -> [f32; 3] {
    let b = [n[0].abs().powi(6), (n[1].abs() * 0.6).powi(6), n[2].abs().powi(6)];
    let s = (b[0] + b[1] + b[2]).max(1e-9);
    [b[0] / s, b[1] / s, b[2] / s]
}

struct Field<'a> {
    inp: &'a Input<'a>,
    p: &'a CliffParams,
    normals: Vec<[f32; 3]>,
    weight: Vec<f32>,
    disp_n: usize,
}

impl Field<'_> {
    fn tex(&self, u: f32, v: f32) -> f32 {
        let n = self.disp_n as i32;
        let (x, y) = (u * n as f32 - 0.5, v * n as f32 - 0.5);
        let (fx, fy) = (x.floor(), y.floor());
        let (tx, ty) = (x - fx, y - fy);
        let (i, j) = ((fx as i32).rem_euclid(n), (fy as i32).rem_euclid(n));
        let (i1, j1) = ((i + 1) % n, (j + 1) % n);
        let at = |a: i32, b: i32| self.inp.disp[(b * n + a) as usize] as f32;
        let top = at(i, j) * (1.0 - tx) + at(i1, j) * tx;
        let bot = at(i, j1) * (1.0 - tx) + at(i1, j1) * tx;
        (top * (1.0 - ty) + bot * ty) / 255.0
    }

    fn tri(&self, p: [f32; 3], n: [f32; 3], tile: f32) -> f32 {
        let w = rock_weights(n);
        let mut h = 0.0;
        if w[0] > 0.002 { h += w[0] * self.tex(p[2] / tile, -p[1] / tile); }
        if w[1] > 0.002 { h += w[1] * self.tex(p[0] / tile, p[2] / tile); }
        if w[2] > 0.002 { h += w[2] * self.tex(p[0] / tile, -p[1] / tile); }
        h
    }

    /// Terrain surface (the exact triangles drawn), smooth normal and rock weight.
    fn base(&self, x: f32, z: f32) -> ([f32; 3], [f32; 3], f32, f32) {
        let (res, cell, half) = (self.inp.res, self.inp.cell, self.inp.half);
        let fx = ((x + half) / cell).clamp(0.0, res as f32 - 1.001);
        let fz = ((z + half) / cell).clamp(0.0, res as f32 - 1.001);
        let (i, j) = (fx as usize, fz as usize);
        let (tx, tz) = (fx - i as f32, fz - j as f32);
        let k = [j * res + i, j * res + i + 1, (j + 1) * res + i, (j + 1) * res + i + 1];
        let h = self.inp.heights;
        let y = if tx + tz <= 1.0 {
            h[k[0]] + tx * (h[k[1]] - h[k[0]]) + tz * (h[k[2]] - h[k[0]])
        } else {
            h[k[3]] + (1.0 - tx) * (h[k[2]] - h[k[3]]) + (1.0 - tz) * (h[k[1]] - h[k[3]])
        };
        let c = [(1.0 - tx) * (1.0 - tz), tx * (1.0 - tz), (1.0 - tx) * tz, tx * tz];
        let mut n = [0.0; 3];
        let (mut w, mut d) = (0.0, 0.0);
        for q in 0..4 {
            for (a, v) in n.iter_mut().enumerate() { *v += c[q] * self.normals[k[q]][a]; }
            w += c[q] * self.weight[k[q]];
            d += c[q] * self.inp.road_dist[k[q]];
        }
        ([x, y, z], norm(n), w, d)
    }

    /// Point on the crags above (x, z), its rock weight and how far it may stand out.
    fn crag(&self, x: f32, z: f32) -> ([f32; 3], f32, f32) {
        let (p, n, w, d) = self.base(x, z);
        // Never over the road: the closer, the less it may stand out.
        let room = ((d - 6.5) * 0.4).max(0.0);
        let out = (w * (0.25 + self.p.amp_big * self.tri(p, n, self.p.tile_big))).min(room) - (1.0 - w) * SINK;
        ([p[0] + n[0] * out, p[1] + n[1] * out, p[2] + n[2] * out], w, room - out.max(0.0))
    }

    fn point(&self, x: f32, z: f32) -> ([f32; 3], [f32; 3], [f32; 3]) {
        let (p, w, room) = self.crag(x, z);
        let e = 0.8;
        let (a, b) = (self.crag(x - e, z).0, self.crag(x + e, z).0);
        let (c, d) = (self.crag(x, z - e).0, self.crag(x, z + e).0);
        let (u, v) = ([b[0] - a[0], b[1] - a[1], b[2] - a[2]], [d[0] - c[0], d[1] - c[1], d[2] - c[2]]);
        let mut n = norm([v[1] * u[2] - v[2] * u[1], v[2] * u[0] - v[0] * u[2], v[0] * u[1] - v[1] * u[0]]);
        if n[1] < 0.0 { n = self.base(x, z).1; } // folded over itself
        let out = (w * self.p.amp * self.tri(p, n, self.p.tile)).min(room.max(0.0));
        ([p[0] + n[0] * out, p[1] + n[1] * out, p[2] + n[2] * out], n, p)
    }

    /// Subdivisions per terrain cell: fine beside the road; 0 = no rock here.
    fn level(&self, i: i32, j: i32) -> usize {
        let res = self.inp.res as i32;
        if i < 0 || j < 0 || i >= res - 1 || j >= res - 1 { return 0; }
        let k = (j * res + i) as usize;
        let r = self.inp.res;
        let ks = [k, k + 1, k + r, k + r + 1];
        if ks.iter().all(|&q| self.weight[q] <= 0.0) { return 0; }
        let d = ks.iter().fold(f32::MAX, |m, &q| m.min(self.inp.road_dist[q]));
        if d < 45.0 { 8 } else if d < 130.0 { 4 } else { 2 }
    }

    fn chunk(&self, ci: usize, cj: usize) -> CliffChunk {
        let mut out = CliffChunk::default();
        let mut ids: HashMap<(i32, i32), i32> = HashMap::new();
        let (cell, half) = (self.inp.cell, self.inp.half);
        for j in cj * CHUNK..(cj + 1) * CHUNK {
            for i in ci * CHUNK..(ci + 1) * CHUNK {
                let (ii, jj) = (i as i32, j as i32);
                let lv = self.level(ii, jj);
                if lv == 0 { continue; }
                // Along an edge shared with a coarser cell the points sit on its edge.
                let side = |di: i32, dj: i32| match self.level(ii + di, jj + dj) { 0 => lv, n => n.min(lv) };
                let (w, e, n, s) = (side(-1, 0), side(1, 0), side(0, -1), side(0, 1));
                let mut grid = Vec::with_capacity((lv + 1) * (lv + 1));
                for b in 0..=lv {
                    for a in 0..=lv {
                        let key = (ii * 8 + (a * 8 / lv) as i32, jj * 8 + (b * 8 / lv) as i32);
                        if let Some(&id) = ids.get(&key) { grid.push(id); continue; }
                        let at = |fa: f32, fb: f32| {
                            self.point(-half + (i as f32 + fa / lv as f32) * cell, -half + (j as f32 + fb / lv as f32) * cell)
                        };
                        let (mut pos, nrm, foot) = at(a as f32, b as f32);
                        let along = if a == 0 || a == lv { Some((b, if a == 0 { w } else { e }, false)) }
                            else if b == 0 || b == lv { Some((a, if b == 0 { n } else { s }, true)) } else { None };
                        if let Some((t, el, in_x)) = along {
                            let st = lv / el;
                            if t % st != 0 {
                                let (lo, hi) = (t / st * st, t / st * st + st);
                                let f = (t - lo) as f32 / st as f32;
                                let (q0, q1) = if in_x { (at(lo as f32, b as f32).0, at(hi as f32, b as f32).0) } else { (at(a as f32, lo as f32).0, at(a as f32, hi as f32).0) };
                                for x in 0..3 { pos[x] = q0[x] * (1.0 - f) + q1[x] * f; }
                            }
                        }
                        let id = out.verts.len() as i32;
                        out.verts.push(pos);
                        out.normals.push(nrm);
                        out.uvs.push([foot[0], foot[2]]);
                        out.uv2s.push([foot[1], 0.0]);
                        let t = norm([1.0 - nrm[0] * nrm[0], -nrm[1] * nrm[0], -nrm[2] * nrm[0]]);
                        out.tangents.extend_from_slice(&[t[0], t[1], t[2], 1.0]);
                        ids.insert(key, id);
                        grid.push(id);
                    }
                }
                let r = lv + 1;
                for b in 0..lv {
                    for a in 0..lv {
                        let (p, q, t) = (grid[b * r + a], grid[b * r + a + 1], grid[(b + 1) * r + a]);
                        let u = grid[(b + 1) * r + a + 1];
                        out.indices.extend_from_slice(&[p, q, t, q, u, t]);
                    }
                }
            }
        }
        out
    }
}

/// One mesh per 32 x 32-cell chunk with rock in it, and the rock weight per node.
pub fn build(inp: &Input, p: &CliffParams) -> (Vec<CliffChunk>, Vec<f32>) {
    let (res, cell, half) = (inp.res, inp.cell, inp.half);
    let h = inp.heights;
    let at = |i: usize, j: usize| h[j.min(res - 1) * res + i.min(res - 1)];
    let mut normals = vec![[0.0f32, 1.0, 0.0]; res * res];
    for j in 0..res {
        for i in 0..res {
            let (l, r) = (at(i.saturating_sub(1), j), at(i + 1, j));
            let (d, u) = (at(i, j.saturating_sub(1)), at(i, j + 1));
            normals[j * res + i] = norm([l - r, 2.0 * cell, d - u]);
        }
    }
    // Buildings, signs and everything else standing on the ground stay free.
    let mut free = vec![1.0f32; res * res];
    for q in inp.keep_out {
        let reach = q[2] + 8.0;
        let node = |v: f32| (((v + half) / cell).max(0.0) as usize).min(res - 1);
        for j in node(q[1] - reach)..=node(q[1] + reach) {
            for i in node(q[0] - reach)..=node(q[0] + reach) {
                let (x, z) = (-half + i as f32 * cell, -half + j as f32 * cell);
                let e = ((x - q[0]).powi(2) + (z - q[1]).powi(2)).sqrt();
                let f = &mut free[j * res + i];
                *f = f.min(smoothstep(q[2], reach, e));
            }
        }
    }
    let mut weight = vec![0.0f32; res * res];
    for j in 1..res - 1 {
        for i in 1..res - 1 {
            let k = j * res + i;
            let d = inp.road_dist[k];
            if d > p.range { continue; }
            // Slope over the neighbourhood, so single nodes don't flicker in and out.
            let slope = 1.0 - (2.0 * normals[k][1] + normals[k - 1][1] + normals[k + 1][1] + normals[k - res][1] + normals[k + res][1]) / 6.0;
            let mut w = smoothstep(p.slope[0], p.slope[1], slope);
            if w < 1.0 && slope > 0.05 && p.outcrops > 0.0 {
                // Rock comes through the hillsides in patches, more of it the steeper they are.
                let (x, z) = (i as f32 * cell, j as f32 * cell);
                let n = noise(x / 52.0, z / 52.0) * 0.65 + noise(x / 19.0 + 7.3, z / 19.0) * 0.35;
                let edge = 1.0 - p.outcrops * (0.25 + 0.75 * smoothstep(0.05, p.slope[0], slope));
                w = w.max(smoothstep(edge, edge + 0.12, n) * smoothstep(0.05, 0.09, slope) * 0.9);
            }
            w *= smoothstep(7.5, 13.0, d) * (1.0 - smoothstep(p.range * 0.8, p.range * 0.98, d)) * smoothstep(0.5, 2.5, h[k]) * free[k];
            weight[k] = if w < 0.01 { 0.0 } else { w };
        }
    }
    let disp_n = (inp.disp.len() as f64).sqrt() as usize;
    assert_eq!(disp_n * disp_n, inp.disp.len());
    let field = Field { inp, p, normals, weight, disp_n };
    let side = (res - 1) / CHUNK;
    let workers = std::thread::available_parallelism().map_or(4, |n| n.get()).min(16);
    let mut parts: Vec<(usize, CliffChunk)> = std::thread::scope(|s| {
        let handles: Vec<_> = (0..workers)
            .map(|t| {
                let f = &field;
                s.spawn(move || {
                    (t..side * side).step_by(workers).map(|c| (c, f.chunk(c % side, c / side))).filter(|(_, m)| !m.indices.is_empty()).collect::<Vec<_>>()
                })
            })
            .collect();
        handles.into_iter().flat_map(|h| h.join().expect("cliff worker")).collect()
    });
    parts.sort_by_key(|(c, _)| *c);
    (parts.into_iter().map(|(_, m)| m).collect(), field.weight)
}

/// Clears an 8-bit map-wide mask (grass) where the rock stands out of the ground.
pub fn clear_rock(mask: &mut [u8], n: usize, weight: &[f32], res: usize) {
    for j in 0..n {
        for i in 0..n {
            let (x, y) = ((i as f32 + 0.5) / n as f32 * (res - 1) as f32, (j as f32 + 0.5) / n as f32 * (res - 1) as f32);
            let (a, b) = ((x as usize).min(res - 2), (y as usize).min(res - 2));
            let (u, v) = (x - a as f32, y - b as f32);
            let k = b * res + a;
            let w = (weight[k] * (1.0 - u) + weight[k + 1] * u) * (1.0 - v) + (weight[k + res] * (1.0 - u) + weight[k + res + 1] * u) * v;
            if w > 0.0 {
                let m = &mut mask[j * n + i];
                *m = (*m as f32 * (1.0 - smoothstep(0.08, 0.3, w))) as u8;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const RES: usize = 65;

    /// Flat land on the left, a steep ramp on the right; the road runs at x = 0.
    fn scene() -> (Vec<f32>, Vec<f32>) {
        let h = (0..RES * RES).map(|k| 5.0 + (((k % RES) as f32 - 20.0).max(0.0) * 4.0) * 1.5).collect();
        let d = (0..RES * RES).map(|k| (k % RES) as f32 * 4.0).collect();
        (h, d)
    }

    fn run(keep_out: &[[f32; 3]]) -> Vec<CliffChunk> {
        let (h, d) = scene();
        let disp: Vec<u8> = (0..64 * 64).map(|k| ((k * 37) % 251) as u8).collect();
        let inp = Input { heights: &h, res: RES, cell: 4.0, half: 128.0, road_dist: &d, disp: &disp, keep_out };
        build(&inp, &CliffParams { tile: 8.0, tile_big: 35.0, amp: 1.0, amp_big: 4.0, range: 400.0, slope: [0.18, 0.32], outcrops: 0.5 }).0
    }

    #[test]
    fn rock_only_on_the_steep_side_and_within_reach() {
        let chunks = run(&[]);
        assert!(!chunks.is_empty());
        for c in &chunks {
            assert_eq!(c.verts.len(), c.normals.len());
            assert_eq!(c.verts.len() * 4, c.tangents.len());
            assert!(c.indices.iter().all(|&i| (i as usize) < c.verts.len()));
            for v in &c.verts {
                assert!(v.iter().all(|x| x.is_finite()));
                assert!(v[0] > -128.0 + 17.0 * 4.0 - 6.0, "rock on flat land at {v:?}");
            }
        }
    }

    #[test]
    fn keep_out_leaves_a_gap() {
        let all: usize = run(&[]).iter().map(|c| c.indices.len()).sum();
        let gap: usize = run(&[[40.0, 0.0, 40.0]]).iter().map(|c| c.indices.len()).sum();
        assert!(gap < all);
    }

    #[test]
    fn cells_of_different_detail_share_their_edges() {
        // Every edge used once must lie on the border of the rock or of a chunk,
        // not between two cells: count open edges by position inside one chunk.
        for c in run(&[]) {
            let q = |v: [f32; 3]| [(v[0] * 64.0).round() as i32, (v[1] * 64.0).round() as i32, (v[2] * 64.0).round() as i32];
            let mut open: HashMap<([i32; 3], [i32; 3]), i32> = HashMap::new();
            for t in c.indices.chunks(3) {
                for e in 0..3 {
                    let (a, b) = (q(c.verts[t[e] as usize]), q(c.verts[t[(e + 1) % 3] as usize]));
                    *open.entry(if a < b { (a, b) } else { (b, a) }).or_default() += 1;
                }
            }
            assert!(open.values().all(|&n| n <= 2));
        }
    }

    #[test]
    fn grass_is_cleared_under_rock() {
        let mut w = vec![0.0f32; 25];
        w[2] = 1.0;
        w[7] = 1.0;
        let mut m = vec![255u8; 64];
        clear_rock(&mut m, 8, &w, 5);
        assert!(m[4] < 60 && m[0] == 255 && m[63] == 255);
    }

    #[test]
    fn distance_spreads_from_known_nodes() {
        let mut d = vec![1e9f32; 25];
        d[0] = 0.0;
        spread_distance(&mut d, 5, 8.0);
        assert!((d[4] - 32.0).abs() < 1e-3 && (d[24] - 45.25).abs() < 0.1);
    }
}
