// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! Terrain bakes: droplet hydraulic erosion and horizon maps (sun shadows from
//! distant mountains + sky occlusion). Pure functions on a square heightmap.

use std::f32::consts::TAU;

pub const HORIZON_DIRS: usize = 16;
/// Horizon angles are stored as byte = angle / MAX_HORIZON * 255.
pub const MAX_HORIZON_DEG: f32 = 60.0;

pub struct ErodeParams {
    pub droplets: usize,
    pub seed: u64,
    pub max_life: usize,
    pub inertia: f32,
    pub capacity: f32,
    pub min_capacity: f32,
    pub erode: f32,
    pub deposit: f32,
    pub evaporate: f32,
    pub gravity: f32,
    pub radius: i32,
}

impl Default for ErodeParams {
    fn default() -> Self {
        Self {
            droplets: 200_000,
            seed: 1,
            max_life: 48,
            inertia: 0.05,
            capacity: 4.0,
            min_capacity: 0.01,
            erode: 0.3,
            deposit: 0.3,
            evaporate: 0.015,
            gravity: 4.0,
            radius: 3,
        }
    }
}

struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }
    fn unit(&mut self) -> f32 {
        (self.next() >> 40) as f32 / (1u64 << 24) as f32
    }
}

fn height_grad(map: &[f32], res: usize, x: f32, y: f32) -> (f32, f32, f32) {
    let ix = x as usize;
    let iy = y as usize;
    let fx = x - ix as f32;
    let fy = y - iy as f32;
    let i = iy * res + ix;
    let (h00, h10, h01, h11) = (map[i], map[i + 1], map[i + res], map[i + res + 1]);
    let gx = (h10 - h00) * (1.0 - fy) + (h11 - h01) * fy;
    let gy = (h01 - h00) * (1.0 - fx) + (h11 - h10) * fx;
    let h = h00 * (1.0 - fx) * (1.0 - fy) + h10 * fx * (1.0 - fy) + h01 * (1.0 - fx) * fy + h11 * fx * fy;
    (h, gx, gy)
}

/// Droplet erosion (after Hans Theobald Beyer's method). `heights` in metres on a
/// res x res grid of `cell` metres; `mask` (0..1 per node) scales how much may erode.
pub fn erode(heights: &mut [f32], mask: &[f32], res: usize, cell: f32, p: &ErodeParams) {
    assert_eq!(heights.len(), res * res);
    assert_eq!(mask.len(), res * res);
    // Normalise to 0..1 like the reference implementation so its parameters apply.
    let _ = cell;
    let scale = heights.iter().fold(1.0f32, |m, h| m.max(*h));
    let mut map: Vec<f32> = heights.iter().map(|h| h / scale).collect();
    let mut brush: Vec<(i32, i32, f32)> = Vec::new();
    let r = p.radius;
    for oy in -r..=r {
        for ox in -r..=r {
            let d = ((ox * ox + oy * oy) as f32).sqrt();
            if d < r as f32 {
                brush.push((ox, oy, r as f32 - d));
            }
        }
    }
    let total: f32 = brush.iter().map(|b| b.2).sum();
    for b in &mut brush {
        b.2 /= total;
    }
    let mut rng = Rng(p.seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1);
    let lim = (res - 2) as f32;
    for _ in 0..p.droplets {
        // Start where erosion is allowed.
        let (mut x, mut y) = (0.0, 0.0);
        let mut found = false;
        for _ in 0..16 {
            x = 1.0 + rng.unit() * (lim - 1.0);
            y = 1.0 + rng.unit() * (lim - 1.0);
            if rng.unit() < mask[y as usize * res + x as usize] {
                found = true;
                break;
            }
        }
        if !found {
            continue;
        }
        let (mut dx, mut dy) = (0.0f32, 0.0f32);
        let (mut speed, mut water, mut sediment) = (1.0f32, 1.0f32, 0.0f32);
        for _ in 0..p.max_life {
            let ix = x as usize;
            let iy = y as usize;
            let fx = x - ix as f32;
            let fy = y - iy as f32;
            let (h, gx, gy) = height_grad(&map, res, x, y);
            dx = dx * p.inertia - gx * (1.0 - p.inertia);
            dy = dy * p.inertia - gy * (1.0 - p.inertia);
            let len = (dx * dx + dy * dy).sqrt();
            if len < 1e-6 {
                break;
            }
            dx /= len;
            dy /= len;
            x += dx;
            y += dy;
            if x < 1.0 || y < 1.0 || x >= lim || y >= lim {
                break;
            }
            let dh = height_grad(&map, res, x, y).0 - h;
            let cap = (-dh * speed * water * p.capacity).max(p.min_capacity);
            let i = iy * res + ix;
            if sediment > cap || dh > 0.0 {
                let amount = if dh > 0.0 { dh.min(sediment) } else { (sediment - cap) * p.deposit };
                sediment -= amount;
                // Deposits only where the mask allows: protected ground (road, lake) stays exact.
                let amount = amount * mask[i];
                map[i] += amount * (1.0 - fx) * (1.0 - fy);
                map[i + 1] += amount * fx * (1.0 - fy);
                map[i + res] += amount * (1.0 - fx) * fy;
                map[i + res + 1] += amount * fx * fy;
            } else {
                let amount = ((cap - sediment) * p.erode).min(-dh) * mask[i];
                for &(ox, oy, w) in &brush {
                    let nx = ix as i32 + ox;
                    let ny = iy as i32 + oy;
                    if nx < 0 || ny < 0 || nx >= res as i32 || ny >= res as i32 {
                        continue;
                    }
                    let n = ny as usize * res + nx as usize;
                    // Never dig below the current droplet height (no runaway pits).
                    let take = (amount * w).min((map[n] - (h + dh)).max(0.0));
                    map[n] -= take;
                    sediment += take;
                }
            }
            speed = (speed * speed - dh * p.gravity).max(0.0).sqrt();
            water *= 1.0 - p.evaporate;
        }
    }
    for (h, m) in heights.iter_mut().zip(map) {
        *h = m * scale;
    }
}

fn bilinear(h: &[f32], res: usize, x: f32, y: f32) -> f32 {
    let ix = (x as usize).min(res - 2);
    let iy = (y as usize).min(res - 2);
    let fx = x - ix as f32;
    let fy = y - iy as f32;
    let i = iy * res + ix;
    let a = h[i] + (h[i + 1] - h[i]) * fx;
    let b = h[i + res] + (h[i + res + 1] - h[i + res]) * fx;
    a + (b - a) * fy
}

/// Horizon elevation angle (radians, >= 0) seen from node (i, j) towards direction `d`
/// (azimuth d * TAU / HORIZON_DIRS in the XZ plane: x = cos, z = sin).
fn horizon_angle(h: &[f32], res: usize, cell: f32, i: usize, j: usize, d: usize, max_dist: f32) -> f32 {
    let phi = d as f32 * TAU / HORIZON_DIRS as f32;
    let (cx, cz) = (phi.cos(), phi.sin());
    let h0 = h[j * res + i] + 1.0; // eye slightly above ground: no self-shadowing on flats
    let lim = (res - 1) as f32;
    let mut best = 0.0f32;
    let mut t = cell;
    while t < max_dist {
        let x = i as f32 + cx * t / cell;
        let z = j as f32 + cz * t / cell;
        if x < 0.0 || z < 0.0 || x > lim || z > lim {
            break;
        }
        let s = (bilinear(h, res, x, z) - h0) / t;
        if s > best {
            best = s;
        }
        t = t * 1.07 + cell * 0.5;
    }
    best.atan()
}

/// Returns (horizon bytes, sky visibility bytes). Horizon bytes hold HORIZON_DIRS / 4
/// RGBA8 images one after another (channel c of image k = direction 4k + c).
pub fn horizon(h: &[f32], res: usize, cell: f32, max_dist: f32) -> (Vec<u8>, Vec<u8>) {
    let n = res * res;
    let mut hz = vec![0u8; n * HORIZON_DIRS];
    let mut ao = vec![0u8; n];
    let threads = std::thread::available_parallelism().map(|t| t.get()).unwrap_or(4).max(1);
    let rows_per = res.div_ceil(threads);
    let max_angle = MAX_HORIZON_DEG.to_radians();
    // Each thread fills whole rows: per-row slices of a direction-major scratch buffer.
    let mut scratch = vec![0u8; n * HORIZON_DIRS]; // layout: node-major, dirs inner
    std::thread::scope(|s| {
        for (chunk_idx, (sc, ao_rows)) in scratch
            .chunks_mut(rows_per * res * HORIZON_DIRS)
            .zip(ao.chunks_mut(rows_per * res))
            .enumerate()
        {
            s.spawn(move || {
                let j0 = chunk_idx * rows_per;
                for (local, node) in ao_rows.iter_mut().enumerate() {
                    let j = j0 + local / res;
                    let i = local % res;
                    let mut vis = 0.0f32;
                    for d in 0..HORIZON_DIRS {
                        let a = horizon_angle(h, res, cell, i, j, d, max_dist);
                        sc[local * HORIZON_DIRS + d] = ((a / max_angle).clamp(0.0, 1.0) * 255.0 + 0.5) as u8;
                        let sa = a.sin();
                        vis += 1.0 - sa * sa;
                    }
                    *node = ((vis / HORIZON_DIRS as f32).clamp(0.0, 1.0) * 255.0 + 0.5) as u8;
                }
            });
        }
    });
    let images = HORIZON_DIRS / 4;
    for node in 0..n {
        for d in 0..HORIZON_DIRS {
            let k = d / 4;
            let c = d % 4;
            hz[k * n * 4 + node * 4 + c] = scratch[node * HORIZON_DIRS + d];
        }
    }
    debug_assert_eq!(images * n * 4, hz.len());
    (hz, ao)
}

/// Weights that pick the horizon value for a sun azimuth (radians, atan2(z, x)):
/// two neighbouring directions, linearly blended.
pub fn sun_weights(phi: f32) -> [f32; HORIZON_DIRS] {
    let f = phi.rem_euclid(TAU) / TAU * HORIZON_DIRS as f32;
    let i0 = f.floor() as usize % HORIZON_DIRS;
    let t = f - f.floor();
    let mut w = [0.0; HORIZON_DIRS];
    w[i0] += 1.0 - t;
    w[(i0 + 1) % HORIZON_DIRS] += t;
    w
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cone(res: usize, cell: f32) -> Vec<f32> {
        let c = (res / 2) as f32;
        (0..res * res)
            .map(|k| {
                let (i, j) = ((k % res) as f32, (k / res) as f32);
                let d = ((i - c).powi(2) + (j - c).powi(2)).sqrt() * cell;
                (300.0 - d * 0.6).max(0.0)
            })
            .collect()
    }

    #[test]
    fn horizon_sees_the_mountain() {
        let (res, cell) = (129, 8.0);
        let h = cone(res, cell);
        let (hz, ao) = horizon(&h, res, cell, 2000.0);
        let n = res * res;
        // Node on flat ground west of the cone (x small): looking +x (dir 0) sees the peak.
        let (i, j) = (2usize, res / 2);
        let node = j * res + i;
        let east = hz[node * 4] as f32 / 255.0 * MAX_HORIZON_DEG;
        let west = hz[2 * n * 4 + node * 4] as f32 / 255.0 * MAX_HORIZON_DEG; // dir 8
        // Peak 300 m high at ~(64-2)*8 = 496 m: atan(300/496) ~ 31 deg.
        assert!((east - 31.0).abs() < 3.0, "east horizon {east}");
        assert!(west < 1.0, "west horizon {west}");
        assert!(ao[node] < 250 && ao[node] > 150);
        // The summit sees an open sky.
        assert!(ao[(res / 2) * res + res / 2] > 250);
    }

    #[test]
    fn erosion_lowers_slopes_and_keeps_mass_roughly() {
        let (res, cell) = (161, 8.0);
        let mut h = cone(res, cell);
        let before: f32 = h.iter().sum();
        let mask = vec![1.0; res * res];
        let p = ErodeParams { droplets: 20_000, ..Default::default() };
        erode(&mut h, &mask, res, cell, &p);
        let after: f32 = h.iter().sum();
        assert!(h.iter().all(|v| v.is_finite()));
        // Material moves downhill; total changes only by sediment still in flight.
        assert!((after - before).abs() / before < 0.05, "{before} -> {after}");
        let changed = h.iter().zip(cone(res, cell)).filter(|(a, b)| (**a - b).abs() > 0.05).count();
        assert!(changed > res * res / 20);
    }

    #[test]
    fn sun_weights_blend_neighbours() {
        let w = sun_weights(TAU / 32.0);
        assert!((w[0] - 0.5).abs() < 1e-4 && (w[1] - 0.5).abs() < 1e-4);
        let w = sun_weights(-0.001);
        assert!(w[0] > 0.9 && w[15] < 0.1);
        let w = sun_weights(-0.2);
        assert!(w[15] > 0.4);
    }
}

// --- Detail refinement (render grid) ---------------------------------------------

fn hash2(i: i32, j: i32, seed: u32) -> u32 {
    let mut h = (i as u32).wrapping_mul(374_761_393) ^ (j as u32).wrapping_mul(668_265_263) ^ seed.wrapping_mul(0x9E37_79B9);
    h = (h ^ (h >> 13)).wrapping_mul(1_274_126_177);
    h ^ (h >> 16)
}

/// 2D gradient noise in about [-1, 1].
pub fn gradient_noise(x: f32, y: f32, seed: u32) -> f32 {
    let (i, j) = (x.floor() as i32, y.floor() as i32);
    let (fx, fy) = (x - i as f32, y - j as f32);
    let fade = |t: f32| t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
    let corner = |di: i32, dj: i32| {
        let a = hash2(i + di, j + dj, seed) as f32 / u32::MAX as f32 * TAU;
        a.cos() * (fx - di as f32) + a.sin() * (fy - dj as f32)
    };
    let (u, v) = (fade(fx), fade(fy));
    let a = corner(0, 0) + (corner(1, 0) - corner(0, 0)) * u;
    let b = corner(0, 1) + (corner(1, 1) - corner(0, 1)) * u;
    (a + (b - a) * v) * 1.41
}

/// Ridged multifractal (0..~1): sharp crests like rock ribs and cliff bands.
pub fn ridged(x: f32, y: f32, seed: u32, octaves: u32) -> f32 {
    let (mut sum, mut amp, mut freq, mut norm, mut prev) = (0.0, 1.0, 1.0, 0.0, 1.0f32);
    for o in 0..octaves {
        let n = 1.0 - gradient_noise(x * freq, y * freq, seed.wrapping_add(o * 101)).abs();
        let n = n * n;
        sum += n * amp * prev.clamp(0.35, 1.0);
        prev = n;
        norm += amp;
        amp *= 0.5;
        freq *= 2.03;
    }
    sum / norm
}

fn catmull(p0: f32, p1: f32, p2: f32, p3: f32, t: f32) -> f32 {
    0.5 * (2.0 * p1 + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t * t + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t * t * t)
}

/// Catmull-Rom upsampling by 2: (res-1)*2+1 nodes per side.
pub fn upsample2(h: &[f32], res: usize) -> Vec<f32> {
    let fres = (res - 1) * 2 + 1;
    let at = |i: isize, j: isize| h[(j.clamp(0, res as isize - 1) as usize) * res + i.clamp(0, res as isize - 1) as usize];
    let mut out = vec![0.0; fres * fres];
    for fj in 0..fres {
        let cj = (fj / 2) as isize;
        let tj = if fj % 2 == 1 { 0.5 } else { 0.0 };
        for fi in 0..fres {
            let ci = (fi / 2) as isize;
            let ti = if fi % 2 == 1 { 0.5 } else { 0.0 };
            let row = |dj: isize| catmull(at(ci - 1, cj + dj), at(ci, cj + dj), at(ci + 1, cj + dj), at(ci + 2, cj + dj), ti);
            out[fj * fres + fi] = catmull(row(-1), row(0), row(1), row(2), tj);
        }
    }
    out
}

/// Render-grid heights: upsample x2, add ridged rock detail where `mask` (coarse, 0..1)
/// allows (stronger on steep ground), then a light erosion pass to connect gullies.
pub fn refine(coarse: &[f32], mask: &[f32], res: usize, cell: f32, amplitude: f32, droplets: usize, seed: u64) -> Vec<f32> {
    let fres = (res - 1) * 2 + 1;
    let fcell = cell * 0.5;
    let mut h = upsample2(coarse, res);
    let fmask = upsample2(mask, res).into_iter().map(|m| m.clamp(0.0, 1.0)).collect::<Vec<_>>();
    let base = h.clone();
    let s = seed as u32;
    for j in 1..fres - 1 {
        for i in 1..fres - 1 {
            let k = j * fres + i;
            let m = fmask[k];
            if m <= 0.001 {
                continue;
            }
            let gx = (base[k + 1] - base[k - 1]) / (2.0 * fcell);
            let gz = (base[k + fres] - base[k - fres]) / (2.0 * fcell);
            let slope = (gx * gx + gz * gz).sqrt();
            let steep = (slope / 0.9).clamp(0.0, 1.0);
            let (x, z) = (i as f32 * fcell, j as f32 * fcell);
            // Warp so ribs are not grid-aligned; 180 m base wavelength.
            let wx = x + gradient_noise(x / 400.0, z / 400.0, s ^ 7) * 60.0;
            let wz = z + gradient_noise(x / 400.0 + 31.0, z / 400.0, s ^ 7) * 60.0;
            let r = ridged(wx / 180.0, wz / 180.0, s, 5);
            h[k] += (r - 0.45) * amplitude * m * (0.35 + 0.65 * steep);
        }
    }
    if droplets > 0 {
        let p = ErodeParams { droplets, seed: seed ^ 0xABCD, max_life: 40, radius: 2, ..Default::default() };
        erode(&mut h, &fmask, fres, fcell, &p);
    }
    h
}

/// Every second node of a (res-1)*2+1 grid.
pub fn downsample2(fine: &[f32], fres: usize) -> Vec<f32> {
    let res = (fres - 1) / 2 + 1;
    let mut out = vec![0.0; res * res];
    for j in 0..res {
        for i in 0..res {
            out[j * res + i] = fine[(j * 2) * fres + i * 2];
        }
    }
    out
}

/// Lowers the ground of the render grid where it reaches over a road. `line`: the road's
/// centre line in metres from the middle of the map, `width`: how far the road goes to
/// each side of it. The ground ends up `below` metres under the line there, or lower.
pub fn clear_road(h: &mut [f32], res: usize, cell: f32, line: &[[f32; 3]], width: f32, below: f32) {
    let half = (res - 1) as f32 * cell * 0.5;
    let last = res as f32 - 1.001;
    let across = (width * 2.0).ceil() as i32;   // looks every half metre
    for ends in line.windows(2) {
        let (a, b) = (ends[0], ends[1]);
        let (dx, dy, dz) = (b[0] - a[0], b[1] - a[1], b[2] - a[2]);
        let len = (dx * dx + dz * dz).sqrt().max(1e-3);
        let along = (len * 2.0).ceil() as i32;
        for step in 0..=along {
            let t = step as f32 / along as f32;
            for side in -across..=across {
                let lat = side as f32 / across as f32 * width / len;
                let x = ((a[0] + dx * t - dz * lat + half) / cell).clamp(0.0, last);
                let z = ((a[2] + dz * t + dx * lat + half) / cell).clamp(0.0, last);
                let k = z as usize * res + x as usize;
                let (tx, tz) = (x.fract(), z.fract());
                // The same two triangles per cell as in chunk_arrays().
                let ground = if tx + tz <= 1.0 {
                    h[k] + (h[k + 1] - h[k]) * tx + (h[k + res] - h[k]) * tz
                } else {
                    h[k + res + 1] + (h[k + res] - h[k + res + 1]) * (1.0 - tx) + (h[k + 1] - h[k + res + 1]) * (1.0 - tz)
                };
                let over = ground - (a[1] + dy * t - below);
                if over > 0.0 {
                    for n in [k, k + 1, k + res, k + res + 1] {
                        h[n] -= over;
                    }
                }
            }
        }
    }
}

pub struct ChunkArrays {
    pub verts: Vec<[f32; 3]>,
    pub normals: Vec<[f32; 3]>,
    pub uvs: Vec<[f32; 2]>,
    pub tangents: Vec<f32>,
    pub indices: Vec<i32>,
}

/// Mesh arrays for the chunk of `cells` x `cells` starting at node (i0, j0).
pub fn chunk_arrays(h: &[f32], res: usize, cell: f32, half: f32, i0: usize, j0: usize, cells: usize) -> ChunkArrays {
    let n = cells + 1;
    let mut a = ChunkArrays { verts: Vec::with_capacity(n * n), normals: Vec::with_capacity(n * n), uvs: Vec::with_capacity(n * n), tangents: Vec::with_capacity(n * n * 4), indices: Vec::with_capacity(cells * cells * 6) };
    let at = |i: usize, j: usize| h[j.min(res - 1) * res + i.min(res - 1)];
    for j in 0..n {
        for i in 0..n {
            let (gi, gj) = (i0 + i, j0 + j);
            let (x, z) = (-half + gi as f32 * cell, -half + gj as f32 * cell);
            let hl = at(gi.saturating_sub(1), gj);
            let hr = at(gi + 1, gj);
            let hd = at(gi, gj.saturating_sub(1));
            let hu = at(gi, gj + 1);
            let (nx, ny, nz) = (hl - hr, 2.0 * cell, hd - hu);
            let len = (nx * nx + ny * ny + nz * nz).sqrt();
            let nrm = [nx / len, ny / len, nz / len];
            // tangent = RIGHT - n * n.x, normalised
            let (tx, ty, tz) = (1.0 - nrm[0] * nrm[0], -nrm[1] * nrm[0], -nrm[2] * nrm[0]);
            let tl = (tx * tx + ty * ty + tz * tz).sqrt().max(1e-6);
            a.verts.push([x, at(gi, gj), z]);
            a.normals.push(nrm);
            a.uvs.push([x, z]);
            a.tangents.extend_from_slice(&[tx / tl, ty / tl, tz / tl, 1.0]);
        }
    }
    for j in 0..cells {
        for i in 0..cells {
            let a0 = (j * n + i) as i32;
            let (b, c) = (a0 + 1, a0 + n as i32);
            let d = c + 1;
            a.indices.extend_from_slice(&[a0, b, c, b, d, c]);
        }
    }
    a
}

/// A coarser index list for a chunk of `chunk_arrays`: the error in metres it makes,
/// and its triangles. The rim keeps every node, so neighbours of any level meet
/// without cracks.
pub struct ChunkLod {
    pub error: f32,
    pub indices: Vec<i32>,
}

/// Levels of detail that keep every 2nd, 4th, 8th .. node (`steps` of them).
pub fn chunk_lods(h: &[f32], res: usize, i0: usize, j0: usize, cells: usize, steps: usize) -> Vec<ChunkLod> {
    let n = cells + 1;
    let at = |i: usize, j: usize| h[(j0 + j).min(res - 1) * res + (i0 + i).min(res - 1)];
    let id = |i: usize, j: usize| (j * n + i) as i32;
    let mut out: Vec<ChunkLod> = Vec::new();
    for level in 1..=steps {
        let s = 1usize << level;
        if cells % s != 0 || cells / s < 2 {
            break;
        }
        let mut idx = Vec::new();
        let mut sum = 0.0f64;
        let mut count = 0usize;
        for j in (0..cells).step_by(s) {
            for i in (0..cells).step_by(s) {
                let (a, b, c, d) = (at(i, j), at(i + s, j), at(i, j + s), at(i + s, j + s));
                for v in 0..=s {
                    for u in 0..=s {
                        let (fu, fv) = (u as f32 / s as f32, v as f32 / s as f32);
                        let flat = if fu + fv <= 1.0 { a + (b - a) * fu + (c - a) * fv } else { d + (c - d) * (1.0 - fu) + (b - d) * (1.0 - fv) };
                        sum += f64::from(at(i + u, j + v) - flat).powi(2);
                        count += 1;
                    }
                }
                if i > 0 && j > 0 && i + s < cells && j + s < cells {
                    idx.extend_from_slice(&[id(i, j), id(i + s, j), id(i, j + s), id(i + s, j), id(i + s, j + s), id(i, j + s)]);
                    continue;
                }
                // On the rim: a fan around the middle, with every node on the outer sides.
                let mut ring = vec![];
                let fine = |outer: bool| if outer { 1 } else { s };
                ring.extend((0..s).step_by(fine(j == 0)).map(|k| id(i + k, j)));
                ring.extend((0..s).step_by(fine(i + s == cells)).map(|k| id(i + s, j + k)));
                ring.extend((0..s).step_by(fine(j + s == cells)).map(|k| id(i + s - k, j + s)));
                ring.extend((0..s).step_by(fine(i == 0)).map(|k| id(i, j + s - k)));
                let mid = id(i + s / 2, j + s / 2);
                for k in 0..ring.len() {
                    idx.extend_from_slice(&[mid, ring[k], ring[(k + 1) % ring.len()]]);
                }
            }
        }
        // 2.5 standard deviations; always more than the level before.
        let error = ((sum / count as f64).sqrt() * 2.5) as f32;
        let last = out.last().map_or(0.02, |l| l.error);
        out.push(ChunkLod { error: error.max(last * 1.05), indices: idx });
    }
    out
}

#[cfg(test)]
mod road_tests {
    use super::*;

    #[test]
    fn no_ground_above_the_road_beside_a_drop() {
        // A road at 10 m, the hillside falls away beside it: the smooth curve rises first.
        let (res, cell) = (33, 8.0);
        let coarse: Vec<f32> = (0..res * res).map(|k| 9.9 - ((k % res) as f32 - 16.0).max(0.0) * 5.0).collect();
        let (fres, fcell) = (res * 2 - 1, cell * 0.5);
        let mut h = upsample2(&coarse, res);
        let line: Vec<[f32; 3]> = (-20..=20).map(|k| [0.0, 10.0, k as f32 * 4.0]).collect();
        // The highest ground on the road, from 4 m left to 4 m right of its centre.
        let highest = |h: &[f32]| (22..=42).flat_map(|j| (31..=33).map(move |i| j * fres + i)).map(|k| h[k]).fold(f32::MIN, f32::max);
        assert!(highest(&h) > 10.15, "{}", highest(&h));
        let beside = h[32 * fres + 36];
        clear_road(&mut h, fres, fcell, &line, 4.6, 0.07);
        assert!(highest(&h) < 9.96, "{}", highest(&h));
        assert_eq!(h[32 * fres + 36], beside);
    }
}

#[cfg(test)]
mod lod_tests {
    use super::*;

    #[test]
    fn levels_cover_the_chunk_once_and_face_up() {
        let res = 33;
        let h: Vec<f32> = (0..res * res).map(|k| ((k % res) as f32 * 0.4).sin() * 3.0 + ((k / res) as f32 * 0.3).cos() * 2.0).collect();
        let cells = 16;
        let full = chunk_arrays(&h, res, 2.0, 32.0, 8, 8, cells);
        let lods = chunk_lods(&h, res, 8, 8, cells, 3);
        assert_eq!(lods.len(), 3);
        let mut before = full.indices.len();
        for l in &lods {
            assert!(l.indices.len() < before && l.error > 0.0);
            before = l.indices.len();
            let mut area = 0.0;
            for t in l.indices.chunks(3) {
                let p = |k: usize| full.verts[t[k] as usize];
                let (a, b, c) = (p(0), p(1), p(2));
                // Same winding as the full mesh: (b - a) x (c - a) has one sign in plan view.
                let cross = (b[0] - a[0]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[0] - a[0]);
                assert!(cross > 0.0, "{cross}");
                area += cross * 0.5;
            }
            assert!((area - 32.0 * 32.0).abs() < 1e-2, "{area}");
            // Every node of the rim is used, or neighbours would leave cracks.
            for k in 0..=cells {
                for id in [k, k * (cells + 1), cells * (cells + 1) + k, k * (cells + 1) + cells] {
                    assert!(l.indices.contains(&(id as i32)));
                }
            }
        }
    }
}

#[cfg(test)]
mod refine_tests {
    use super::*;

    #[test]
    fn upsample_keeps_coarse_nodes_and_is_smooth() {
        let res = 9;
        let h: Vec<f32> = (0..res * res).map(|k| ((k % res) as f32 * 0.7).sin() * 10.0 + (k / res) as f32).collect();
        let f = upsample2(&h, res);
        let fres = 17;
        for j in 0..res {
            for i in 0..res {
                assert!((f[(2 * j) * fres + 2 * i] - h[j * res + i]).abs() < 1e-4);
            }
        }
        assert_eq!(downsample2(&f, fres), h);
    }

    #[test]
    fn refine_leaves_masked_out_ground_alone() {
        let res = 33;
        let h: Vec<f32> = (0..res * res).map(|k| (k % res) as f32 * 4.0).collect();
        let mut mask = vec![0.0; res * res];
        for j in 0..res {
            for i in res / 2..res {
                mask[j * res + i] = 1.0;
            }
        }
        let f = refine(&h, &mask, res, 8.0, 20.0, 0, 3);
        let fres = 65;
        let up = upsample2(&h, res);
        // Left quarter untouched, right part changed.
        assert!((0..fres).all(|j| (0..fres / 4).all(|i| (f[j * fres + i] - up[j * fres + i]).abs() < 1e-3)));
        assert!((0..fres).any(|j| (f[j * fres + fres - 5] - up[j * fres + fres - 5]).abs() > 1.0));
    }

    #[test]
    fn chunk_has_expected_sizes() {
        let res = 17;
        let h = vec![1.0; res * res];
        let a = chunk_arrays(&h, res, 4.0, 32.0, 0, 0, 16);
        assert_eq!(a.verts.len(), 17 * 17);
        assert_eq!(a.indices.len(), 16 * 16 * 6);
        assert!((a.normals[5][1] - 1.0).abs() < 1e-6);
    }
}
