# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Menu pictures from raw screenshots: game/assets/previews/{route_<id>,home_<map>}.webp.

The spots are in game/tools/photos_<map>.json. To take them again, for each map:
  godot --path game -- --quality=3 --scale=1.0 --power=200 --traffic=0 --kit=1 \\
        --style=<map> --tour=tools/photos_<map>.json --tourdir=<folder>

The home screen starts with a very wide picture of its living scene, HomeScene, at
its first moment (so take it again when the scene or its start changes):
  godot --path game -- --menu=home --quality=3 --scale=1.0 --kit=1 --style=<map> \\
        --size=3840x1080 --hometour=tools/photos_home_<map>.json --tourdir=<folder>

then: python tools/make_previews.py <folder>   (needs Pillow, for routes also numpy)
"""
import pathlib
import sys

from PIL import Image

OUT = pathlib.Path(__file__).resolve().parent.parent / "game" / "assets" / "previews"
MEAN = 0.40          # average brightness the pictures are gently pulled towards


def develop(path: pathlib.Path) -> Image.Image:
    import numpy as np

    a = np.asarray(Image.open(path).convert("RGB"), np.float32) / 255.0
    lum = float((a @ np.array([0.2126, 0.7152, 0.0722], np.float32)).mean())
    gamma = np.clip(np.log(MEAN) / np.log(max(lum, 0.02)), 0.78, 1.12)
    a = a ** gamma
    a = a + (a - 0.5) * 0.06                       # a touch of contrast
    return Image.fromarray((np.clip(a, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8))


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for src in sorted(pathlib.Path(sys.argv[1]).glob("route_*.png")):
        dst = OUT / (src.stem + ".webp")
        develop(src).save(dst, quality=86, method=6)
        print(dst.name, dst.stat().st_size // 1024, "KB")
    for src in sorted(pathlib.Path(sys.argv[1]).glob("home_*.png")):
        dst = OUT / (src.stem + ".webp")           # as it is: it fades into the scene itself
        Image.open(src).convert("RGB").save(dst, quality=84, method=6)
        print(dst.name, dst.stat().st_size // 1024, "KB")


if __name__ == "__main__":
    main()
