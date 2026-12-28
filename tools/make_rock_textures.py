# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Game-ready ground textures from the Poly Haven scans in assets-src/polyhaven/.

Color.jpg has part of the ambient occlusion baked in; Height.png is the
displacement map, 8 bit, stretched to its full range (the shader uses it for
cavities, TerrainBake.cliffs to shape the rock faces).

  python -I tools/polyhaven.py texture marble_cliff_06 marble_cliff_03 marble_cliff_02 rocks_ground_01
  python -I tools/make_rock_textures.py
"""
from pathlib import Path

from PIL import Image, ImageChops, ImageStat

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets-src" / "polyhaven"
DST = ROOT / "game" / "assets" / "textures"
# game folder: (scan, colour size, with height map)
SETS = {
    "cliff_valley": ("marble_cliff_06", 2048, True),
    "cliff_fantasy": ("marble_cliff_03", 2048, True),
    "cliff_volcano": ("marble_cliff_02", 2048, True),
    "scree": ("rocks_ground_01", 1024, False),
}
AO_MIX = 0.6


def main() -> None:
    for name, (scan, size, height) in SETS.items():
        out = DST / name
        out.mkdir(parents=True, exist_ok=True)
        col = Image.open(SRC / scan / "Diffuse.jpg").convert("RGB").resize((size, size), Image.LANCZOS)
        ao = Image.open(SRC / scan / "AO.jpg").convert("L").resize((size, size), Image.LANCZOS)
        ao = ao.point(lambda v: round(255 * (1 - AO_MIX) + v * AO_MIX))
        col = ImageChops.multiply(col, Image.merge("RGB", (ao, ao, ao)))
        col.save(out / "Color.jpg", quality=92)
        Image.open(SRC / scan / "nor_gl.jpg").convert("RGB").resize((size, size), Image.LANCZOS).save(out / "NormalGL.jpg", quality=94)
        if height:
            h = Image.open(SRC / scan / "Displacement.png")
            h = h.point(lambda v: v / 256).convert("L") if h.mode.startswith("I") else h.convert("L")
            h = h.resize((1024, 1024), Image.LANCZOS)
            hist, total, lo, hi = h.histogram(), 1024 * 1024, 0, 255
            while sum(hist[: lo + 1]) < total * 0.002:
                lo += 1
            while sum(hist[hi:]) < total * 0.002:
                hi -= 1
            h.point(lambda v: max(0, min(255, round((v - lo) * 255 / (hi - lo))))).save(out / "Height.png", optimize=True)
        lin = [ImageStat.Stat(c.point(lambda v: round(255 * (v / 255) ** 2.2))).mean[0] / 255 for c in col.split()]
        print(name, "mean linear colour", [round(v, 3) for v in lin])


if __name__ == "__main__":
    main()
