# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Generate Windows .ico, macOS .icns, and Linux hicolor PNG icons from game/icon.svg.

Requires `rsvg-convert` (librsvg) and Python Pillow (`pip install pillow`).
Usage:
    python3 tools/generate_icons.py
"""
from __future__ import annotations

import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SRC_SVG = ROOT / "game" / "icon.svg"
WIN_ICO = ROOT / "game" / "icon.ico"
MAC_ICNS = ROOT / "game" / "icon.icns"
LINUX_ICONS_DIR = ROOT / "packaging" / "icons" / "hicolor"

ICO_SIZES = [16, 32, 48, 64, 128, 256]
ICNS_SIZES = [16, 32, 64, 128, 256, 512, 1024]
LINUX_SIZES = [64, 128, 256, 512]


def render_svg(size: int, out_png: Path) -> None:
    out_png.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ["rsvg-convert", "-w", str(size), "-h", str(size), str(SRC_SVG), "-o", str(out_png)],
        check=True,
    )


def main() -> None:
    if not shutil.which("rsvg-convert"):
        raise SystemExit("rsvg-convert not found; install librsvg")

    for size in LINUX_SIZES:
        out_png = LINUX_ICONS_DIR / f"{size}x{size}" / "apps" / "world.indora.Indora.png"
        render_svg(size, out_png)
        print(f"Wrote {out_png.relative_to(ROOT)}")

    with tempfile.TemporaryDirectory() as tmp:
        tmp_dir = Path(tmp)
        frames: list[Image.Image] = []
        for size in ICO_SIZES:
            png_path = tmp_dir / f"icon_{size}.png"
            render_svg(size, png_path)
            frames.append(Image.open(png_path).convert("RGBA"))
        # Pillow embeds all provided sizes cleanly when given the largest image + append_images.
        frames[-1].save(
            WIN_ICO,
            format="ICO",
            sizes=[(s, s) for s in ICO_SIZES],
            append_images=frames[:-1],
        )
        print(f"Wrote {WIN_ICO.relative_to(ROOT)}")

        icns_frames: list[Image.Image] = []
        for size in ICNS_SIZES:
            png_path = tmp_dir / f"icns_{size}.png"
            render_svg(size, png_path)
            icns_frames.append(Image.open(png_path).convert("RGBA"))
        icns_frames[-1].save(
            MAC_ICNS,
            format="ICNS",
            append_images=icns_frames[:-1],
        )
        print(f"Wrote {MAC_ICNS.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
