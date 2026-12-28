# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

r"""Bake tileable 3D noise for the volumetric cloud sky shader.

Usage:  tools\.venv\Scripts\python.exe -I tools\make_cloud_noise.py <repo root>

Writes game/assets/sky/
  cloud_shape.png   128^3 as 16x8 slices: R = Perlin-Worley, G/B/A = Worley fBm (x2, x4, x8)
  cloud_detail.png   64^3 as 8x8 slices:  R/G/B = Worley fBm at three frequencies
Both are imported by Godot as Texture3D (see the .import files written alongside).
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
OUT = ROOT / "game" / "assets" / "sky"
rng = np.random.default_rng(1234)


def grid(n):
    c = (np.arange(n, dtype=np.float32) + 0.5) / n
    return np.meshgrid(c, c, c, indexing="ij")


def worley(n, cells):
    """1 - distance to the nearest feature point, tileable with period `cells`."""
    pts = rng.random((cells, cells, cells, 3), dtype=np.float32)
    x, y, z = (g * cells for g in grid(n))
    ix, iy, iz = np.floor(x).astype(np.int32), np.floor(y).astype(np.int32), np.floor(z).astype(np.int32)
    best = np.full(x.shape, 9.0, dtype=np.float32)
    for dx in (-1, 0, 1):
        for dy in (-1, 0, 1):
            for dz in (-1, 0, 1):
                cx, cy, cz = ix + dx, iy + dy, iz + dz
                f = pts[cx % cells, cy % cells, cz % cells]
                d = (x - (cx + f[..., 0])) ** 2 + (y - (cy + f[..., 1])) ** 2 + (z - (cz + f[..., 2])) ** 2
                np.minimum(best, d, out=best)
    return 1.0 - np.clip(np.sqrt(best), 0.0, 1.0)


def worley_fbm(n, cells):
    return worley(n, cells) * 0.625 + worley(n, cells * 2) * 0.25 + worley(n, cells * 4) * 0.125


def perlin(n, period):
    """Tileable gradient noise in [-1, 1]."""
    g = rng.normal(size=(period, period, period, 3)).astype(np.float32)
    g /= np.linalg.norm(g, axis=-1, keepdims=True)
    x, y, z = (c * period for c in grid(n))
    i0 = [np.floor(c).astype(np.int32) for c in (x, y, z)]
    f = [c - i for c, i in zip((x, y, z), i0)]
    fade = [t * t * t * (t * (t * 6 - 15) + 10) for t in f]
    out = np.zeros(x.shape, dtype=np.float32)
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                gv = g[(i0[0] + dx) % period, (i0[1] + dy) % period, (i0[2] + dz) % period]
                dot = gv[..., 0] * (f[0] - dx) + gv[..., 1] * (f[1] - dy) + gv[..., 2] * (f[2] - dz)
                w = (fade[0] if dx else 1 - fade[0]) * (fade[1] if dy else 1 - fade[1]) * (fade[2] if dz else 1 - fade[2])
                out += w * dot
    return out * 1.6


def perlin_fbm(n, period, octaves=5):
    total, amp, norm = 0.0, 1.0, 0.0
    for o in range(octaves):
        total = total + perlin(n, period * 2 ** o) * amp
        norm += amp
        amp *= 0.5
    return total / norm


def remap(v, lo, hi, nlo, nhi):
    return nlo + (v - lo) / (hi - lo) * (nhi - nlo)


def norm01(v):
    return (v - v.min()) / (v.max() - v.min())


def to_slices(vol, cols, rows):
    """vol[x, y, z] in 0..1 (C channels last) -> image with z slices left-to-right, top-to-bottom."""
    n = vol.shape[0]
    img = np.zeros((rows * n, cols * n, vol.shape[-1]), dtype=np.uint8)
    for k in range(n):
        r, c = divmod(k, cols)
        # image rows = y, columns = x
        img[r * n:(r + 1) * n, c * n:(c + 1) * n] = (np.clip(vol[:, :, k], 0, 1) * 255 + 0.5).astype(np.uint8).transpose(1, 0, 2)
    return img


def import_file(name, cols, rows):
    return f"""[remap]

importer="3d_texture"
type="CompressedTexture3D"

[deps]

source_file="res://assets/sky/{name}"

[params]

compress/mode=0
compress/high_quality=false
compress/lossy_quality=0.7
compress/hdr_compression=1
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
slices/horizontal={cols}
slices/vertical={rows}
"""


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    n = 128
    print("shape noise ...")
    pf = norm01(perlin_fbm(n, 4))
    w1 = worley_fbm(n, 4)
    pw = np.clip(remap(pf, w1 - 1.0, 1.0, 0.0, 1.0), 0, 1)  # Perlin-Worley
    shape = np.stack([norm01(pw), norm01(worley_fbm(n, 8)), norm01(worley_fbm(n, 16)), norm01(worley_fbm(n, 32))], -1)
    Image.fromarray(to_slices(shape, 16, 8), "RGBA").save(OUT / "cloud_shape.png")
    (OUT / "cloud_shape.png.import").write_text(import_file("cloud_shape.png", 16, 8))
    print("detail noise ...")
    n = 64
    detail = np.stack([norm01(worley_fbm(n, 2)), norm01(worley_fbm(n, 4)), norm01(worley_fbm(n, 8))], -1)
    Image.fromarray(to_slices(detail, 8, 8), "RGB").save(OUT / "cloud_detail.png")
    (OUT / "cloud_detail.png.import").write_text(import_file("cloud_detail.png", 8, 8))
    print("done")


if __name__ == "__main__":
    main()
