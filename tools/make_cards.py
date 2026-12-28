# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

r"""Bake foliage card textures (colour+alpha, normal) from CC0 ambientCG atlases and
Poly Haven scans.

Usage:  tools\.venv\Scripts\python.exe -I tools\make_cards.py <repo root> [beech_card|fir_card|bough_card|leaf_atlas|bark ...]

Inputs  assets-src/ambientcg/<id>/<id>_2K-JPG_{Color,Opacity,NormalGL}.jpg
        bough_card, leaf_atlas: assets-src/polyhaven/_boughs from tools/blender_boughs.py
Outputs game/assets/foliage/<card>_color.png (RGBA) and <card>_normal.png
"""
import math
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
SRC = ROOT / "assets-src" / "ambientcg"
OUT = ROOT / "game" / "assets" / "foliage"


def load_atlas(asset_id):
    d = SRC / asset_id
    col = Image.open(d / f"{asset_id}_2K-JPG_Color.jpg").convert("RGB")
    op = Image.open(d / f"{asset_id}_2K-JPG_Opacity.jpg").convert("L")
    nrm = Image.open(d / f"{asset_id}_2K-JPG_NormalGL.jpg").convert("RGB")
    return col, op, nrm


def find_sprites(op, min_px=60, down=4):
    """Bounding boxes of connected opaque regions (labelled on a downsampled mask)."""
    small = np.array(op.resize((op.width // down, op.height // down))) > 100
    h, w = small.shape
    seen = np.zeros_like(small, dtype=bool)
    boxes = []
    for y in range(h):
        for x in range(w):
            if not small[y, x] or seen[y, x]:
                continue
            stack = [(y, x)]
            seen[y, x] = True
            y0 = y1 = y
            x0 = x1 = x
            while stack:
                cy, cx = stack.pop()
                y0, y1, x0, x1 = min(y0, cy), max(y1, cy), min(x0, cx), max(x1, cx)
                for ny, nx in ((cy + 1, cx), (cy - 1, cx), (cy, cx + 1), (cy, cx - 1)):
                    if 0 <= ny < h and 0 <= nx < w and small[ny, nx] and not seen[ny, nx]:
                        seen[ny, nx] = True
                        stack.append((ny, nx))
            if (x1 - x0 + 1) * down >= min_px and (y1 - y0 + 1) * down >= min_px:
                boxes.append(((x0 - 1) * down, (y0 - 1) * down, (x1 + 2) * down, (y1 + 2) * down))
    return boxes


def sprites(asset_id, min_px=60):
    col, op, nrm = load_atlas(asset_id)
    out = []
    for b in find_sprites(op, min_px):
        b = (max(0, b[0]), max(0, b[1]), min(col.width, b[2]), min(col.height, b[3]))
        rgba = col.crop(b).copy()
        rgba.putalpha(op.crop(b))
        out.append((rgba, nrm.crop(b)))
    return out


def rotate_normal_map(n_img, angle_deg):
    """Rotate a tangent-space normal map image, including its XY vectors."""
    a = np.asarray(n_img).astype(np.float32) / 127.5 - 1.0
    t = math.radians(angle_deg)
    c, s = math.cos(t), math.sin(t)
    x, y = a[..., 0].copy(), a[..., 1].copy()
    a[..., 0] = x * c - y * s
    a[..., 1] = x * s + y * c
    img = Image.fromarray(np.clip((a + 1.0) * 127.5, 0, 255).astype(np.uint8))
    return img.rotate(angle_deg, resample=Image.BICUBIC, expand=True, fillcolor=(128, 128, 255))


class Card:
    def __init__(self, w, h):
        self.col = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        self.nrm = Image.new("RGB", (w, h), (128, 128, 255))

    def paste(self, sprite, center, scale, angle, shade=1.0, anchor_bottom=False, x_stretch=1.0):
        rgba, nrm = sprite
        size = (max(2, int(rgba.width * scale * x_stretch)), max(2, int(rgba.height * scale)))
        r = rgba.resize(size, Image.LANCZOS)
        n = nrm.resize(size, Image.LANCZOS)
        if shade != 1.0:
            arr = np.asarray(r).astype(np.float32)
            arr[..., :3] *= shade
            r = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")
        if anchor_bottom:
            # pivot at the bottom centre: pad so the pivot is the image centre
            pad = Image.new("RGBA", (r.width, r.height * 2), (0, 0, 0, 0))
            pad.paste(r, (0, 0))
            r = pad
            npad = Image.new("RGB", (n.width, n.height * 2), (128, 128, 255))
            npad.paste(n, (0, 0))
            n = npad
        r = r.rotate(angle, resample=Image.BICUBIC, expand=True)
        n = rotate_normal_map(n, angle)
        pos = (int(center[0] - r.width / 2), int(center[1] - r.height / 2))
        mask = r.split()[3]
        self.col.alpha_composite(r, pos)
        self.nrm.paste(n, pos, mask.point(lambda v: 255 if v > 110 else 0))

    def branch(self, a, b, width, colour):
        from PIL import ImageDraw
        d = ImageDraw.Draw(self.col)
        d.line([a, b], fill=colour, width=width)

    def save(self, name):
        OUT.mkdir(parents=True, exist_ok=True)
        # bleed colour into transparent pixels so mipmaps don't darken edges
        arr = np.asarray(self.col).astype(np.float32)
        alpha = arr[..., 3:4] / 255.0
        mean = (arr[..., :3] * alpha).sum((0, 1)) / max(alpha.sum(), 1.0)
        arr[..., :3] = arr[..., :3] * alpha + mean * (1.0 - alpha)
        Image.fromarray(arr.astype(np.uint8), "RGBA").save(OUT / f"{name}_color.png")
        self.nrm.save(OUT / f"{name}_normal.png")
        print("wrote", name, self.col.size)


def beech_card(rng):
    """A spray of twigs, about 1.8 m long in the game, so the leaves are palm-sized."""
    leaves = sprites("LeafSet024", 200)
    print("beech leaves:", len(leaves))
    c = Card(1024, 1024)
    twig = (70, 58, 44, 255)
    placements = []

    def shoot(x, y, ang, length, width, depth):
        """Grows a bent twig; side twigs alternate, leaves sit along the thin ends."""
        steps = max(4, int(length / 46))
        side = rng.choice((-1, 1))
        for k in range(steps):
            nx, ny = x + math.cos(ang) * length / steps, y - math.sin(ang) * length / steps
            c.branch((x, y), (nx, ny), max(2, round(width * (1 - 0.7 * k / steps))), twig)
            x, y = nx, ny
            t = (k + 1) / steps
            if depth < (2 if length > 300 else 1) and 0.12 < t < 0.95:
                side = -side
                shoot(x, y, ang + side * rng.uniform(0.5, 0.95), length * (0.56 - 0.24 * t) * rng.uniform(0.7, 1.15), width * 0.6, depth + 1)
            if (depth > 0 and rng.random() < 0.75) or t > 0.6:
                placements.append(((x, y), math.degrees(ang) - 90 + rng.choice((-1, 1)) * rng.uniform(25, 75)))
            ang += rng.uniform(-0.12, 0.12) + (math.pi / 2 - ang) * 0.02
        placements.append(((x, y), math.degrees(ang) - 90 + rng.uniform(-15, 15)))

    shoot(512, 1020, math.pi / 2, 800, 11, 0)
    # Nothing touches the card's edge, and the outline stays ragged instead of square.
    placements = [q for q in placements if math.hypot((q[0][0] - 512) / 420, (q[0][1] - 500) / 430) < rng.uniform(0.8, 1.0)]
    rng.shuffle(placements)
    n = len(placements)
    print("leaves on the card:", n)
    for i, (p, ang) in enumerate(placements):
        shade = 0.5 + 0.5 * (i / n) + rng.uniform(-0.08, 0.08)
        # Leaves hang at every angle to the viewer: some look narrow.
        c.paste(rng.choice(leaves), p, rng.uniform(0.095, 0.135), ang, shade, anchor_bottom=True, x_stretch=rng.uniform(0.45, 1.0))
    c.save("beech_card")


def fir_card(rng):
    """One spruce bough seen from above: the trunk end left, the tip right, side twigs
    shorter towards the tip, needles all around. Drawn here, not from photographs: the
    sprigs in scanned atlases fill a card like a plank, and the tree looks made of planks."""
    from PIL import ImageDraw
    w, h, up = 1024, 512, 2
    col = Image.new("RGBA", (w * up, h * up), (0, 0, 0, 0))
    nrm = Image.new("RGB", (w * up, h * up), (128, 128, 255))
    dc, dn = ImageDraw.Draw(col), ImageDraw.Draw(nrm)
    twigs = []        # [x, y, angle, length, depth]

    def bend(x):      # the bough sags a little and lifts its tip
        return h / 2 + 10 * math.sin(x / w * 5.0)

    x = 14.0
    side = 1
    while x < w - 70:
        t = x / w
        reach = (h * 0.5 - 26) * min(1.0, 0.45 + t * 3.2) * (1.0 - t ** 1.7) + 34
        side = -side
        ang = side * math.radians(rng.uniform(44, 62) - 16 * t)
        length = reach / max(abs(math.sin(ang)), 0.5) * rng.uniform(0.74, 1.04)
        twigs.append((x, bend(x), ang, min(length, (w - 24 - x) / math.cos(ang)), 1))
        x += rng.uniform(13, 21)

    def needles(x0, y0, ang, length, light):
        """A twig: needles in pairs, pointing forward, the fresh ones at its end lighter."""
        n = max(4, int(length / 3.0))
        for i in range(n):
            t = i / n
            px, py = x0 + math.cos(ang) * length * t, y0 + math.sin(ang) * length * t
            for s in (-1, 1):
                a = ang + s * math.radians(rng.uniform(30, 58) * (1.0 - 0.45 * t))
                ln = rng.uniform(13, 20) * (1.0 - 0.35 * t)
                q = (px + math.cos(a) * ln, py + math.sin(a) * ln)
                fresh = max(0.0, t - 0.55) / 0.45
                k = light * rng.uniform(0.78, 1.16) * (0.72 + 0.34 * t)
                c = (int(min(255, (58 + 46 * fresh) * k)), int(min(255, (92 + 46 * fresh) * k)), int(min(255, (46 + 10 * fresh) * k)), 255)
                line = [px * up, py * up, q[0] * up, q[1] * up]
                dc.line(line, fill=c, width=5)
                # Rounded over the twig: needles lean out to their side (image y runs down).
                dn.line(line, fill=(int(128 + 62 * math.cos(a)), int(128 - 62 * math.sin(a)), 220), width=5)

    stem = (74, 56, 42, 255)
    order = list(twigs)
    rng.shuffle(order)
    for k, (x0, y0, ang, length, _) in enumerate(order):
        light = 0.66 + 0.42 * k / len(order)          # the ones drawn last lie on top
        dc.line([x0 * up, y0 * up, (x0 + math.cos(ang) * length * 0.8) * up, (y0 + math.sin(ang) * length * 0.8) * up], fill=stem, width=5)
        if length > 90:
            m = 0
            at = 0.3
            while at < 0.86:
                m += 1
                a2 = ang + (1 if m % 2 else -1) * math.radians(rng.uniform(34, 50))
                needles(x0 + math.cos(ang) * length * at, y0 + math.sin(ang) * length * at, a2, length * (1.0 - at) * rng.uniform(0.42, 0.62) + 16, light * 0.95)
                at += rng.uniform(0.1, 0.16)
        needles(x0, y0, ang, length, light)
    pts = [(i * up, bend(i) * up) for i in range(0, w - 60, 16)]
    dc.line(pts, fill=stem, width=13)
    needles(w * 0.1, bend(w * 0.1), 0.0, w * 0.82, 1.05)
    c = Card(w, h)
    c.col = col.resize((w, h), Image.LANCZOS)
    c.nrm = nrm.resize((w, h), Image.LANCZOS)
    c.save("fir_card")


# Cells of the bough atlas, two per row (world_builder.gd reads them by the same order).
BOUGHS = ["fir_full_a", "fir_full_b", "fir_sparse", "fir_young", "pine_a", "pine_b", "fir_dead", "fir_top"]
BOUGH_MARGIN = 8      # empty pixels round each cell, so mipmaps don't mix neighbours
LEAVES = ["beech_dense", "beech_loose", "beech_tip", "beech_side", "rowan_a", "rowan_b", "rowan_c", "shrub"]
LEAF_CELL = 682       # 3 x 3 cells in the 2048 atlas


def spread(rgb, filled, steps):
    """Colours the pixels around `filled` from their neighbours, one ring per step."""
    rgb, filled = rgb.copy(), filled.copy()
    for _ in range(steps):
        total = np.zeros_like(rgb)
        count = np.zeros(filled.shape, np.float32)
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            f = np.roll(filled, (dy, dx), (0, 1))
            total += np.roll(rgb, (dy, dx), (0, 1)) * f[..., None]
            count += f
        ring = ~filled & (count > 0)
        rgb[ring] = total[ring] / count[ring][:, None]
        filled |= ring
    return rgb, filled


def sprig(renders, name, width, height):
    """One photograph of tools/blender_boughs.py at width x height, its empty margin
    included: colour shaded by ambient occlusion, alpha, normals."""
    size = (width - 2 * BOUGH_MARGIN, height - 2 * BOUGH_MARGIN)
    rgba = Image.open(renders / f"{name}_color.png").convert("RGBA").resize(size, Image.LANCZOS)
    nrm = Image.open(renders / f"{name}_normal.png").convert("RGB").resize(size, Image.LANCZOS)
    ao = Image.open(renders / f"{name}_ao.png").convert("L").resize(size, Image.LANCZOS)
    pad = lambda a: np.pad(a, ((BOUGH_MARGIN,) * 2, (BOUGH_MARGIN,) * 2) + ((0, 0),) * (a.ndim - 2))
    a = pad(np.asarray(rgba).astype(np.float32))
    rgb, alpha = a[..., :3], a[..., 3]
    rgb *= (0.5 + 0.5 * pad(np.asarray(ao).astype(np.float32)) / 255.0)[..., None]
    return rgb, alpha, pad(np.asarray(nrm).astype(np.float32))


def paste_sprig(atlas, atlas_n, at, rgb, alpha, n, widen):
    """Spreads colour into the transparent part (mipmaps), widens the alpha by one
    pixel if asked, flattens the normals and pastes both pictures into the atlases."""
    solid = alpha > 100
    rgb, filled = spread(np.clip(rgb, 0, 255), solid, 24)
    rgb[~filled] = rgb[solid].mean(0)
    if widen:
        wide = alpha.copy()
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            wide = np.maximum(wide, np.roll(alpha, (dy, dx), (0, 1)))
        alpha = wide
    n, filled_n = spread(n, solid, 8)
    n[~filled_n] = (128, 128, 255)
    n = n * 0.6 + np.array((128, 128, 255), np.float32) * 0.4   # needle by needle is noise
    atlas.paste(Image.fromarray(np.dstack([rgb, alpha]).round().astype(np.uint8), "RGBA"), at)
    atlas_n.paste(Image.fromarray(n.round().astype(np.uint8), "RGB"), at)
    return (alpha > 127).mean()


def mean_colour(card):
    ref = np.asarray(Image.open(OUT / f"{card}_color.png").convert("RGBA")).astype(np.float32)
    return ref[..., :3][ref[..., 3] > 127].mean(0)


def save_atlas(atlas, atlas_n, name):
    atlas.save(OUT / f"{name}_color.png", optimize=True)
    atlas_n.save(OUT / f"{name}_normal.png", optimize=True)
    print("wrote", name, atlas.size)


def bough_atlas():
    """Boughs photographed from scanned saplings (tools/blender_boughs.py), brought to
    the brightness and hue of the drawn fir card (near and far trees and the colour
    grade are tuned to it), needles a pixel wider so they survive the distance."""
    renders = ROOT / "assets-src" / "polyhaven" / "_boughs"
    target = mean_colour("fir_card")
    atlas = Image.new("RGBA", (2048, 2048), (0, 0, 0, 0))
    atlas_n = Image.new("RGB", (2048, 2048), (128, 128, 255))
    for i, name in enumerate(BOUGHS):
        rgb, alpha, n = sprig(renders, name, 1024, 512)
        # Fresh needles towards the tip of a bough are lighter.
        along = np.clip((np.arange(1024, dtype=np.float32) / 1024 - 0.45) / 0.5, 0, 1)
        rgb *= (0.86 + 0.4 * along * along * (3 - 2 * along))[None, :, None]
        if name != "fir_dead":   # dead wood keeps its grey brown
            rgb *= target / rgb[alpha > 100].mean(0)
        cover = paste_sprig(atlas, atlas_n, (i % 2 * 1024, i // 2 * 512), rgb, alpha, n, True)
        print("  %-10s coverage %.2f" % (name, cover))
    save_atlas(atlas, atlas_n, "bough_card")


def leaf_atlas():
    """Beech sprays, rowan twigs and a shrub's branches (tools/blender_boughs.py) in a
    3 x 3 grid, beech and shrub in the colour of the flat beech card, the rowan
    lighter and a little yellower."""
    renders = ROOT / "assets-src" / "polyhaven" / "_boughs"
    target = mean_colour("beech_card")
    atlas = Image.new("RGBA", (2048, 2048), (0, 0, 0, 0))
    atlas_n = Image.new("RGB", (2048, 2048), (128, 128, 255))
    for i, name in enumerate(LEAVES):
        rowan = name.startswith("rowan")
        rgb, alpha, n = sprig(renders, name, LEAF_CELL, LEAF_CELL)
        rgb *= target * ((1.1, 1.14, 1.0) if rowan else 1.0) / rgb[alpha > 100].mean(0)
        # small leaves and thin stems a pixel wider, or the mipmaps lose them
        cover = paste_sprig(atlas, atlas_n, (i % 3 * LEAF_CELL, i // 3 * LEAF_CELL), rgb, alpha, n, rowan or name == "shrub")
        print("  %-11s coverage %.2f" % (name, cover))
    save_atlas(atlas, atlas_n, "leaf_atlas")


def copy_bark():
    for asset_id, name in (("Bark014", "bark_spruce"), ("Bark006", "bark_beech")):
        d = SRC / asset_id
        OUT.mkdir(parents=True, exist_ok=True)
        Image.open(d / f"{asset_id}_2K-JPG_Color.jpg").resize((1024, 1024), Image.LANCZOS).save(OUT / f"{name}_color.jpg", quality=92)
        Image.open(d / f"{asset_id}_2K-JPG_NormalGL.jpg").resize((1024, 1024), Image.LANCZOS).save(OUT / f"{name}_normal.jpg", quality=95)
        print("wrote", name)


if __name__ == "__main__":
    only = sys.argv[2:]      # names of cards, none = all
    if not only or "beech_card" in only:
        beech_card(random.Random(42))
    if not only or "fir_card" in only:
        fir_card(random.Random(43))
    if not only or "bough_card" in only:
        bough_atlas()
    if not only or "leaf_atlas" in only:
        leaf_atlas()
    if not only or "bark" in only:
        copy_bark()
