# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Draw the grass and flower card textures (colour with alpha, and normal map).

grass_card: a tuft of fine blades, tall in the middle and leaning out at the
sides, so crossed cards read as clumps instead of strips. meadow_card: taller,
with straw stems and seed heads. flowers_*: the same blades with daisies,
buttercups, bellflowers or lupines. No source images.

  python -I tools/make_grass.py
"""
import math
import random
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

OUT = Path(__file__).resolve().parent.parent / "game" / "assets" / "foliage"
W, H, SS = 1024, 512, 3     # final size, supersampling


def curve(x0, y0, x1, y1, x2, y2, n):
    return [((1 - t) ** 2 * x0 + 2 * t * (1 - t) * x1 + t * t * x2, (1 - t) ** 2 * y0 + 2 * t * (1 - t) * y1 + t * t * y2) for t in (k / n for k in range(n + 1))]


def mix(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def blade(dc, dn, pts, width, base, tip, shade):
    """Tapered ribbon along pts: two halves, the fold catches light differently."""
    n = len(pts) - 1
    for k in range(n):
        t0, t1 = k / n, (k + 1) / n
        (ax, ay), (bx, by) = pts[k], pts[k + 1]
        dx, dy = bx - ax, by - ay
        ln = math.hypot(dx, dy) or 1.0
        nx, ny = -dy / ln, dx / ln
        prof = lambda t: width * (0.75 + 0.45 * t) if t < 0.35 else width * 0.9075 * (1 - ((t - 0.35) / 0.65) ** 1.8)
        w0, w1 = prof(t0) / 2 + 0.4, prof(t1) / 2 + 0.4
        col = mix(base, tip, t0 ** 0.8)
        for side, light in ((-1, 0.9), (1, 1.08)):
            poly = [(ax, ay), (bx, by), (bx + side * nx * w1, by + side * ny * w1), (ax + side * nx * w0, ay + side * ny * w0)]
            c = tuple(max(0, min(255, round(v * light * shade))) for v in col)
            dc.polygon(poly, fill=c + (255,))
            # Facing the viewer, tilted to its side; up in the image is +G.
            tx, ty = side * nx * 0.45, -side * ny * 0.45
            dn.polygon(poly, fill=(round(128 + tx * 127), round(128 + ty * 127), round(255 * math.sqrt(max(0.0, 1 - tx * tx - ty * ty)) * 0.5 + 127)))


def seed_head(dc, dn, x, y, angle, size, col, rng):
    for k in range(16):
        t = k / 15
        r = size * 0.09 * math.sin(math.pi * (0.15 + 0.8 * t)) + 1
        px, py = x + math.cos(angle) * size * t, y + math.sin(angle) * size * t
        for _ in range(3):
            ox, oy = rng.uniform(-r, r), rng.uniform(-r, r)
            s = size * 0.03 + 1
            b = rng.uniform(0.75, 1.1)
            c = tuple(max(0, min(255, round(v * b))) for v in col)
            dc.ellipse([px + ox - s, py + oy - s * 1.6, px + ox + s, py + oy + s * 1.6], fill=c + (255,))
            dn.ellipse([px + ox - s, py + oy - s * 1.6, px + ox + s, py + oy + s * 1.6], fill=(128, 140, 250))


def disc(dc, dn, x, y, r, flat, col):
    dc.ellipse([x - r, y - r * flat, x + r, y + r * flat], fill=tuple(round(v) for v in col) + (255,))
    dn.ellipse([x - r, y - r * flat, x + r, y + r * flat], fill=(128, 150, 248))


def daisy(dc, dn, x, y, size, rng):
    flat, turn = rng.uniform(0.35, 0.85), rng.random()
    for k in range(15):
        a = math.tau * (k + turn) / 15
        px, py = math.cos(a), math.sin(a) * flat
        b = rng.uniform(0.82, 1.0) * (0.86 if py > 0 else 1.0)
        for t in (0.45, 0.6, 0.75, 0.88):
            disc(dc, dn, x + px * size * t, y + py * size * t, size * 0.15, 0.8, (244 * b, 243 * b, 236 * b))
    disc(dc, dn, x, y - size * 0.06, size * 0.3, max(0.6, flat), (206, 150, 28))
    disc(dc, dn, x - size * 0.05, y - size * 0.12, size * 0.18, max(0.6, flat), (232, 184, 48))


def buttercup(dc, dn, x, y, size, rng):
    flat = rng.uniform(0.5, 0.9)
    for k in range(5):
        a = math.tau * (k / 5 + 0.05)
        b = rng.uniform(0.8, 1.0)
        disc(dc, dn, x + math.cos(a) * size * 0.45, y + math.sin(a) * size * 0.45 * flat, size * 0.42, 0.85, (238 * b, 190 * b, 22 * b))
    disc(dc, dn, x, y, size * 0.24, flat, (190, 148, 20))


def bellflower(dc, dn, x, y, size, rng):
    for k in range(rng.randint(3, 6)):
        ox, oy = rng.uniform(-0.8, 0.8) * size, k * size * 0.75
        b = rng.uniform(0.75, 1.05)
        disc(dc, dn, x + ox, y + oy, size * 0.48, 1.15, (128 * b, 88 * b, 186 * b))
        disc(dc, dn, x + ox, y + oy + size * 0.3, size * 0.3, 0.6, (166 * b, 126 * b, 214 * b))


def lupine(dc, dn, x, y, size, rng):
    """A candle of small pea flowers in whorls: open and pale below, dark buds on top."""
    length = size * rng.uniform(8.0, 11.0)
    for k in range(17):
        t = k / 16
        w = size * (1.15 - 0.95 * t ** 1.3)
        cy = y + length * (1 - t)
        for _ in range(7):
            ox = rng.uniform(-1, 1)
            b = rng.uniform(0.7, 1.05) * (1.0 - 0.25 * abs(ox))
            col = mix((118, 112, 196), (70, 62, 140), t) if rng.random() > 0.22 * (1 - t) else (176, 168, 216)
            disc(dc, dn, x + ox * w, cy + rng.uniform(-0.2, 0.2) * size, size * (0.36 - 0.16 * t), 1.1, tuple(v * b for v in col))


def lupine_leaf(dc, dn, x, y, size, rng):
    for k in range(8):
        a = -math.pi / 2 + (k - 3.5) * 0.55
        tip = (x + math.cos(a) * size, y + math.sin(a) * size * 0.55)
        b = rng.uniform(0.85, 1.1)
        blade(dc, dn, curve(x, y, (x + tip[0]) / 2, (y + tip[1]) / 2 - size * 0.12, *tip, 6), size * 0.2, (62 * b, 88 * b, 50 * b), (106 * b, 134 * b, 82 * b), 1.0)


def make(name, seed, count, top, stems, flower=None, size=0.0, heads=0):
    rng = random.Random(seed)
    w, h = W * SS, H * SS
    col = Image.new("RGBA", (w, h), (70, 92, 38, 0))
    nrm = Image.new("RGB", (w, h), (128, 128, 255))
    dc, dn = ImageDraw.Draw(col), ImageDraw.Draw(nrm)
    items = []
    for i in range(count):
        depth = i / count           # back to front
        u = max(-0.98, min(0.98, rng.gauss(0, 0.42)))
        dome = 1 - 0.62 * abs(u) ** 1.7
        ht = h * top * dome * rng.uniform(0.42, 1.0) * (1.0 if depth < 0.6 else 0.72)
        lean = (u * 0.35 + rng.gauss(0, 0.16)) * ht
        items.append((depth, u, ht, lean))
    for depth, u, ht, lean in items:
        x0 = w / 2 + u * w * 0.40
        x2 = max(w * 0.01, min(w * 0.99, x0 + lean))
        droop = rng.uniform(0.0, 0.16) * ht * min(1.0, abs(lean) / (0.25 * ht + 1))
        pts = curve(x0, h + 4, x0 + lean * 0.22, h - ht * 0.72, x2, h - ht + droop, 12)
        green = rng.random()
        if green < 0.10:            # last year's straw, a few only
            base, tip = (112, 106, 60), (176, 164, 104)
        else:
            g = rng.random()
            base = mix((46, 66, 24), (58, 78, 30), g)
            tip = mix((104, 134, 52), (140, 152, 68), g)
        blade(dc, dn, pts, rng.uniform(4.6, 8.2) * SS, base, tip, 0.66 + 0.4 * depth)
    for _ in range(stems):
        u = rng.uniform(-0.75, 0.75)
        ht = h * rng.uniform(0.68, 0.9)
        lean = (u * 0.25 + rng.gauss(0, 0.1)) * ht
        x0 = w / 2 + u * w * 0.38
        pts = curve(x0, h + 4, x0 + lean * 0.2, h - ht * 0.7, x0 + lean, h - ht, 14)
        straw = mix((150, 146, 82), (186, 168, 108), rng.random())
        blade(dc, dn, pts, 3.4 * SS, (92, 106, 46), straw, 1.0)
        (ax, ay), (bx, by) = pts[-2], pts[-1]
        seed_head(dc, dn, bx, by, math.atan2(by - ay, bx - ax), h * rng.uniform(0.08, 0.14), straw, rng)
    if flower == lupine:
        for _ in range(34):
            lx, ly = w / 2 + rng.gauss(0, 0.21) * w, h * rng.uniform(0.5, 0.94)
            blade(dc, dn, curve(lx + rng.uniform(-30, 30), h + 4, lx, (h + ly) / 2, lx, ly, 6), 4 * SS, (64, 82, 40), (92, 116, 62), 0.9)
            lupine_leaf(dc, dn, lx, ly, rng.uniform(44, 66) * SS, rng)
    for _ in range(heads):
        u = max(-0.9, min(0.9, rng.gauss(0, 0.45)))
        ht = h * rng.uniform(0.5, 0.94) * (1 - 0.25 * abs(u))
        x0, x2 = w / 2 + u * w * 0.38, w / 2 + u * w * 0.46 + rng.gauss(0, 14) * SS
        s = size * SS * rng.uniform(0.8, 1.2)
        y2 = h - ht + s
        blade(dc, dn, curve(x0, h + 4, x0, h - ht * 0.6, x2, y2, 12), (5.5 if flower == lupine else 3.6) * SS, (60, 80, 34), (100, 124, 58), 1.0)
        flower(dc, dn, x2, y2, s, rng)
    # Colour under the transparent parts: spread so mipmaps don't darken the edges.
    rgb, a = col.convert("RGB"), col.getchannel("A")
    soft = Image.new("RGB", (w, h), (84, 108, 42))
    soft.paste(rgb, mask=a)
    soft = soft.resize((W // 4, H // 4), Image.BOX).filter(ImageFilter.GaussianBlur(5)).resize((w, h), Image.BICUBIC)
    soft.paste(rgb, mask=a)
    out = soft.resize((W, H), Image.LANCZOS).convert("RGBA")
    out.putalpha(a.resize((W, H), Image.BOX))
    out.save(OUT / f"{name}_color.png", optimize=True)
    nrm.resize((W, H), Image.LANCZOS).save(OUT / f"{name}_normal.png", optimize=True)
    print(name, "coverage", round(sum(a.resize((W, H), Image.BOX).histogram()[128:]) / (W * H), 2))


if __name__ == "__main__":
    make("grass_card", 11, 270, 0.86, 0)
    make("meadow_card", 12, 130, 0.7, 14)
    make("flowers_white", 13, 60, 0.55, 2, daisy, 21, 17)
    make("flowers_yellow", 14, 60, 0.55, 2, buttercup, 14, 24)
    make("flowers_purple", 15, 60, 0.6, 3, bellflower, 12, 18)
    make("flowers_lupine", 16, 30, 0.5, 0, lupine, 13, 13)
