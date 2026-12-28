#!/usr/bin/env python3
# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Draws the pictures of the Windows installer from the game's logo.

Writes packaging/windows/wizard*.bmp (the side panel of the first and last page
and the corner mark of the others), each in two sizes for high-DPI screens.
Requires Pillow. Run again after the logo changes and commit the result.
"""

from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "packaging" / "windows"
BACKGROUND = (10, 12, 19)            # the boot splash colour
ICON = ROOT / "packaging" / "icons" / "hicolor" / "512x512" / "apps" / "world.indora.Indora.png"
LOGO = ROOT / "game" / "boot_logo.png"
WORDMARK_FROM = 0.38                 # the logo is the mark, then the word


def pasted(canvas: Image.Image, art: Image.Image, width: int, top: int) -> None:
    art = art.resize((width, round(art.height * width / art.width)), Image.LANCZOS)
    canvas.paste(art, ((canvas.width - width) // 2, top), art)


def main() -> None:
    icon = Image.open(ICON).convert("RGBA")
    logo = Image.open(LOGO).convert("RGBA")
    words = logo.crop((round(logo.width * WORDMARK_FROM), 0, logo.width, logo.height))
    # The splash has its background baked in: cut to the letters themselves.
    ink = words.convert("RGB").point(lambda v: 255 if v > 60 else 0).getbbox()
    words = words.crop(ink)

    for scale, suffix in ((1, ""), (2, "@2x")):
        side = Image.new("RGB", (164 * scale, 314 * scale), BACKGROUND)
        pasted(side, icon, 116 * scale, 58 * scale)
        pasted(side, words, 128 * scale, 200 * scale)
        side.save(OUT / f"wizard{suffix}.bmp")

        corner = Image.new("RGB", (55 * scale, 55 * scale), (255, 255, 255))
        pasted(corner, icon, 51 * scale, 2 * scale)
        corner.save(OUT / f"wizard-small{suffix}.bmp")
    print("wrote", ", ".join(p.name for p in sorted(OUT.glob("wizard*.bmp"))))


if __name__ == "__main__":
    main()
