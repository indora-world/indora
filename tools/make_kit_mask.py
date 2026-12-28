# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Bakes the jersey mask for the rider texture (kit colours).

  python tools/make_kit_mask.py game/assets/rider/rider_Image_0.jpg game/assets/rider/rider_kit_mask.png

The jersey is a neutral mid-grey knit. Grey pixels are selected, the dark
stitch lines filled (closing), specks removed (opening), and the edge softened.
Prints the mean linear luminance of the masked area (the shader's kit_ref_lum).
"""
import sys
from PIL import Image, ImageChops, ImageFilter


def main(src, out):
    img = Image.open(src).convert("RGB")
    w, h = img.size
    small = img.resize((w // 2, h // 2), Image.BILINEAR)
    hsv = small.convert("HSV")
    _, s, v = hsv.split()
    grey = s.point(lambda x: 255 if x < 48 else 0)
    mid = v.point(lambda x: 255 if 45 <= x <= 150 else 0)
    m = ImageChops.multiply(grey, mid)
    m = m.filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.MinFilter(5))    # fill stitches
    m = m.filter(ImageFilter.MinFilter(7)).filter(ImageFilter.MaxFilter(7))    # drop specks
    m = m.filter(ImageFilter.GaussianBlur(1.2))
    m = m.resize((w, h), Image.BILINEAR)
    m.save(out)
    # Mean linear luminance of the masked pixels.
    px = img.resize((256, 256)).load()
    mk = m.resize((256, 256)).load()
    tot = wsum = 0.0
    for y in range(256):
        for x in range(256):
            a = mk[x, y] / 255.0
            if a > 0.5:
                r, g, b = (((c / 255.0 + 0.055) / 1.055) ** 2.4 for c in px[x, y])
                tot += (0.3 * r + 0.55 * g + 0.15 * b)
                wsum += 1
    print("mask %dx%d, coverage %.1f %%, mean linear lum %.4f" % (w, h, wsum / 655.36, tot / max(wsum, 1)))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
