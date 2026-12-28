# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Textures for the mountain-bike trails from the Poly Haven scans (CC0) in
assets-src/polyhaven/: trodden earth and loose stones with their height maps, the
leaves of ferns and herbs with the alpha map in one image, and the litter under the
trees (beech leaves of ambientCG LeafSet024 and needles on the trodden earth).

  python -I tools/polyhaven.py texture forest_ground_04 rocky_trail
  python -I tools/polyhaven.py model fern_02
  python -I tools/polyhaven.py model nettle_plant periwinkle_plant dandelion_01 weed_plant_02 --res 1k
  blender -b -P tools/blender_forest.py -- assets-src/polyhaven game/assets/forest --herbs
  python -I tools/make_trail_textures.py
"""
import json
import math
import random
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets-src" / "polyhaven"
DST = ROOT / "game" / "assets"
SETS = {"trail_dirt": "forest_ground_04", "trail_rock": "rocky_trail"}
SIZE = 2048
AO_MIX = 0.7


def stretch(h: Image.Image) -> Image.Image:
    """8 bit height, its small-scale relief only, stretched to the full range."""
    h = h.point(lambda v: v / 256).convert("L") if h.mode.startswith("I") else h.convert("L")
    h = h.resize((1024, 1024), Image.LANCZOS)
    pad = Image.new("L", (1536, 1536))
    for x in (-768, 256, 1280):
        for y in (-768, 256, 1280):
            pad.paste(h, (x, y))
    low = pad.filter(ImageFilter.GaussianBlur(90)).crop((256, 256, 1280, 1280))
    h = ImageChops.add(ImageChops.subtract(h, low, 1.0, 128), Image.new("L", h.size, 0))
    hist, total, lo, hi = h.histogram(), 1024 * 1024, 0, 255
    while sum(hist[: lo + 1]) < total * 0.004:
        lo += 1
    while sum(hist[hi:]) < total * 0.004:
        hi -= 1
    return h.point(lambda v: max(0, min(255, round((v - lo) * 255 / (hi - lo)))))


HERBS = {"nettle": "nettle_plant", "periwinkle": "periwinkle_plant", "dandelion": "dandelion_01", "weed": "weed_plant_02"}


def woodland_periwinkle(col: Image.Image) -> Image.Image:
    """The scan is the pink tropical periwinkle: blue-violet flowers like Vinca minor's,
    and greener leaves where it has yellow ones."""
    h, s, v = col.convert("HSV").split()
    pink = ImageChops.multiply(h.point(lambda x: 255 if x > 200 or x < 12 else 0), s.point(lambda x: 255 if x > 70 else 0))
    pink = ImageChops.multiply(pink, v.point(lambda x: 255 if x > 90 else 0))
    yellow = h.point(lambda x: 255 if 22 <= x < 48 else 0)
    h = Image.composite(Image.new("L", h.size, 182), Image.composite(h.point(lambda x: min(255, x + 24)), h, yellow), pink)
    v = Image.composite(v.point(lambda x: int(x * 0.75)), v, yellow)
    s = Image.composite(s.point(lambda x: int(x * 0.85)), s, pink)
    return Image.merge("HSV", (h, s, v)).convert("RGB")


def herb(kind: str, scan: str) -> None:
    tex = SRC / scan / "textures"
    col = Image.open(tex / f"{scan}_diff_1k.jpg").convert("RGB")
    w, h = col.size
    # Only what the scan's triangles show: periwinkle has its outlines modelled, not painted.
    cover = Image.new("L", col.size, 0)
    draw = ImageDraw.Draw(cover)
    for tri in json.loads((SRC / "_herbs" / f"{kind}.json").read_text()):
        draw.polygon([(u * w, (1.0 - v) * h) for u, v in tri], fill=255)
    alpha_file = tex / f"{scan}_alpha_1k.png"
    if alpha_file.exists():
        cover = ImageChops.multiply(cover.filter(ImageFilter.MaxFilter(3)), Image.open(alpha_file).convert("L"))
    else:
        cover = cover.filter(ImageFilter.MinFilter(3))   # no dark rim from the background
    if kind == "periwinkle":
        col = woodland_periwinkle(col)
    col.putalpha(cover)
    col.resize((512, 512), Image.LANCZOS).save(DST / "foliage" / f"herb_{kind}_color.png", optimize=True)
    nrm = Image.open(tex / f"{scan}_nor_gl_1k.jpg").convert("RGB")
    nrm.resize((512, 512), Image.LANCZOS).save(DST / "foliage" / f"herb_{kind}_normal.png", optimize=True)
    print(kind)


def leaf_cuts(count: int = 40) -> list:
    """Single leaves (greyscale, alpha) out of the ambientCG leaf set."""
    folder = ROOT / "assets-src" / "ambientcg" / "LeafSet024"
    grey = Image.open(next(folder.glob("*_Color.jpg"))).convert("L")
    opacity = Image.open(next(folder.glob("*_Opacity.jpg"))).convert("L")
    small = opacity.resize((256, 256)).point(lambda v: 1 if v > 128 else 0)
    px = small.load()
    seen, cuts = set(), []
    for y in range(256):
        for x in range(256):
            if not px[x, y] or (x, y) in seen:
                continue
            stack, found = [(x, y)], []
            seen.add((x, y))
            while stack:
                cx, cy = stack.pop()
                found.append((cx, cy))
                for nx, ny in ((cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)):
                    if 0 <= nx < 256 and 0 <= ny < 256 and px[nx, ny] and (nx, ny) not in seen:
                        seen.add((nx, ny))
                        stack.append((nx, ny))
            if len(found) < 80:
                continue
            k = opacity.width / 256
            box = (int(min(c[0] for c in found) * k), int(min(c[1] for c in found) * k),
                   int((max(c[0] for c in found) + 1) * k), int((max(c[1] for c in found) + 1) * k))
            cuts.append((grey.crop(box), opacity.crop(box)))
    return cuts[:count]


def litter(size: int = 1024) -> None:
    """The floor under trees, 3 m a tile: fallen beech leaves, needles and twigs."""
    r = random.Random(41)
    base = Image.open(DST / "textures" / "trail_dirt" / "Color.jpg").convert("RGB").resize((size, size), Image.LANCZOS)
    base = base.point(lambda v: int(v * 0.78))
    height = Image.new("L", (size, size), 40)

    def stamp(colour: Image.Image, mask: Image.Image, x: int, y: int, level: int) -> None:
        """Pastes with a soft shadow, wrapped round the edges so the tile repeats."""
        soft = mask.filter(ImageFilter.GaussianBlur(2)).point(lambda v: int(v * 0.5))
        for dx in (-size, 0, size):
            for dy in (-size, 0, size):
                px, py = x + dx, y + dy
                if px + mask.width < -4 or px > size + 4 or py + mask.height < -4 or py > size + 4:
                    continue
                base.paste((12, 9, 6), (px + 3, py + 3), soft)
                base.paste(colour, (px, py), mask)
                height.paste(level, (px, py), mask)

    def needles(count: int) -> None:
        tones = [(150, 98, 48), (128, 84, 44), (168, 118, 58), (98, 70, 44), (182, 140, 82)]
        for _ in range(count):
            a, long = r.uniform(0, math.tau), r.uniform(7, 15)
            x, y = r.uniform(0, size), r.uniform(0, size)
            tone = r.choice(tones)
            for dx in (-size, 0, size):
                for dy in (-size, 0, size):
                    line = [(x + dx, y + dy), (x + dx + math.cos(a) * long, y + dy + math.sin(a) * long)]
                    ImageDraw.Draw(base).line(line, fill=tone, width=1)

    cuts = leaf_cuts()
    browns = [(126, 86, 50), (104, 72, 44), (142, 106, 62), (90, 66, 46), (156, 126, 80), (112, 86, 58)]
    needles(5000)
    for n in range(1200):
        grey, mask = r.choice(cuts)
        long = r.uniform(17, 30)
        scale = long / max(mask.size)
        box = (max(2, int(mask.width * scale)), max(2, int(mask.height * scale)))
        turn = r.uniform(0, 360)
        mask = mask.resize(box, Image.LANCZOS).rotate(turn, Image.BICUBIC, expand=True)
        grey = grey.resize(box, Image.LANCZOS).rotate(turn, Image.BICUBIC, expand=True)
        tone = r.choice(browns)
        light = r.uniform(0.75, 1.15) * (0.8 + 0.2 * n / 1200)   # the upper ones are fresher
        channels = [grey.point(lambda v, t=t: max(0, min(255, int(t * light * (0.45 + v / 200.0))))) for t in tone]
        stamp(Image.merge("RGB", channels), mask, int(r.uniform(0, size)), int(r.uniform(0, size)), 60 + int(150 * n / 1200))
    needles(2500)
    draw = ImageDraw.Draw(base)
    for _ in range(45):
        x, y, a = r.uniform(0, size), r.uniform(0, size), r.uniform(0, math.tau)
        for _step in range(r.randint(3, 8)):
            a += r.uniform(-0.45, 0.45)
            nx, ny = x + math.cos(a) * 18, y + math.sin(a) * 18
            draw.line([(x, y), (nx, ny)], fill=(70, 52, 36), width=3)
            x, y = nx, ny
    out = DST / "textures" / "forest_litter"
    out.mkdir(parents=True, exist_ok=True)
    base.save(out / "Color.jpg", quality=90)
    soft = height.filter(ImageFilter.GaussianBlur(1.2))
    right, up = ImageChops.offset(soft, -1, 0), ImageChops.offset(soft, 0, 1)
    left, down = ImageChops.offset(soft, 1, 0), ImageChops.offset(soft, 0, -1)
    slope_x = ImageChops.subtract(left, right, 1.0, 128)   # falls to the right: leans right
    slope_y = ImageChops.subtract(down, up, 1.0, 128)      # OpenGL: green is up the picture
    Image.merge("RGB", (slope_x, slope_y, Image.new("L", soft.size, 235))).save(out / "NormalGL.jpg", quality=92)
    print("litter")


def main() -> None:
    for name, scan in SETS.items():
        out = DST / "textures" / name
        out.mkdir(parents=True, exist_ok=True)
        col = Image.open(SRC / scan / "Diffuse.jpg").convert("RGB").resize((SIZE, SIZE), Image.LANCZOS)
        ao = Image.open(SRC / scan / "AO.jpg").convert("L").resize((SIZE, SIZE), Image.LANCZOS)
        ao = ao.point(lambda v: round(255 * (1 - AO_MIX) + v * AO_MIX))
        ImageChops.multiply(col, Image.merge("RGB", (ao, ao, ao))).save(out / "Color.jpg", quality=90)
        Image.open(SRC / scan / "nor_gl.jpg").convert("RGB").resize((SIZE, SIZE), Image.LANCZOS).save(out / "NormalGL.jpg", quality=92)
        stretch(Image.open(SRC / scan / "Displacement.png")).save(out / "Height.png", optimize=True)
        print(name)
    tex = SRC / "fern_02" / "textures"
    fern = Image.open(tex / "fern_02_diff_1k.jpg").convert("RGB")
    fern.putalpha(Image.open(tex / "fern_02_alpha_1k.png").convert("L"))
    fern.save(DST / "foliage" / "fern_color.png", optimize=True)
    Image.open(tex / "fern_02_nor_gl_1k.jpg").convert("RGB").save(DST / "foliage" / "fern_normal.png", optimize=True)
    print("fern")
    for kind, scan in HERBS.items():
        herb(kind, scan)
    litter()


if __name__ == "__main__":
    main()
