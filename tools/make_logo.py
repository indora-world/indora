# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Draws the Indora logo as SVG files into assets-src/logo/ and the game.

The mark is a valley: two peaks with snow on their summits, and in the V between them the
evening sun, which lights the two inner faces. It has no frame and no ground: it stands on
dark ground as it is, and a second set of colours is made for light ground. In the big
versions the mountains fade out into the ground; the flat versions (icons, top bar) end
in a clean line. The lettering is drawn here too, so no font (and no font licence) is involved.

    python -I tools/make_logo.py
"""
import math
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets-src" / "logo"
INK, AMBER, WHITE, NAVY, ORANGE = "#0a0c13", "#ffb554", "#ffffff", "#1b2036", "#e8742c"
STROKE = 15                                  # of the letters, which are 100 high

# Colours on dark and on light ground. Each face is a gradient from the summit down: three colours.
DARK = {"lit": ("#ffd48a", "#f58a3c", "#f2703a"), "shade": ("#d4713f", "#a2442a", "#8a3321"),
        "lit2": ("#ffc880", "#f2813a", "#e8632f"), "shade2": ("#bb6035", "#8c3a25", "#74291c"),
        "snow": "#fff7e6", "snow_shade": "#f0cfa6", "sun": ("#fff1c9", "#ffb554")}
LIGHT = {"lit": ("#f6a53f", "#e0521f", "#d6481b"), "shade": ("#b24f25", "#7a2a1e", "#5e2016"),
         "lit2": ("#f19a38", "#dc5a24", "#cf4a1c"), "shade2": ("#9c4524", "#6a2519", "#521b13"),
         "snow": "#e6eefa", "snow_shade": "#b9c9e2", "sun": ("#ffcf6a", "#f2882f")}

# The valley, in its own units: the sun is a circle that touches both slopes of the V; the
# peaks stand on the V's two sides. `HALF` is the V's half opening, `SUN` the sun's radius.
HALF = math.radians(35)
SUN = 52.0
SADDLE = (270.0, 270.0)                      # the bottom of the V
LEFT_LEN, RIGHT_LEN = 250.0, 175.0          # the slopes from the saddle to the two summits
BASE = 390.0                                 # the foot line
FOOT_ANGLE = math.tan(math.radians(22))      # how far the outer slopes lean


def _on(p, q, t):
    return (p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t)


def _clip(poly, a, b, right):
    """The part of `poly` on the right (looking from a down to b) or on the left of the line a-b."""
    def side(p):
        return (b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0])
    out = []
    for i, p in enumerate(poly):
        q = poly[(i + 1) % len(poly)]
        sp, sq = side(p), side(q)
        in_p, in_q = (sp <= 0) == right, (sq <= 0) == right
        if in_p:
            out.append(p)
        if in_p != in_q:
            t = sp / (sp - sq)
            out.append((p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t))
    return out


def _path(points):
    return "M" + "L".join(f"{x:.1f} {y:.1f}" for x, y in points) + "Z"


def _cap(apex, left, right, depth, teeth):
    """Snow: from the summit down both edges to a share `depth` of them, with a jagged lower edge
    made of (position across, extra depth in units) points."""
    le, re = _on(apex, left, depth[0]), _on(apex, right, depth[1])
    zigzag = []
    for across, extra in teeth:
        x, y = _on(le, re, across)
        zigzag.append((x, y + extra))
    return [apex, le] + zigzag + [re]


def mark(pal, fade=True):
    """The valley in its own box: (svg, (left, top, right, bottom)). Its colours are gradients in the
    box's own coordinates, so it can be moved and scaled as one. `fade`: the peaks fade out at the
    foot instead of ending in a line."""
    s, c = math.sin(HALF), math.cos(HALF)
    sx, sy = SADDLE
    a = (sx - LEFT_LEN * s, sy - LEFT_LEN * c)                 # the big summit, left
    b = (sx + RIGHT_LEN * s, sy - RIGHT_LEN * c)               # the small one, right
    fl = (a[0] - (BASE - a[1]) * FOOT_ANGLE, BASE)
    fr = (b[0] + (BASE - b[1]) * FOOT_ANGLE, BASE)
    valley, ra, rb = (sx, BASE), (a[0] + 10, BASE), (b[0] - 8, BASE)   # the valley line and the two ridges
    sun = (sx, sy - SUN / s)
    end = 0 if fade else 1

    def gradient(name, cols):
        return (f'<linearGradient id="{name}" gradientUnits="userSpaceOnUse" x1="0" y1="{a[1]:.1f}" x2="0" y2="{BASE:g}">'
                f'<stop offset="0" stop-color="{cols[0]}"/><stop offset=".62" stop-color="{cols[1]}"/>'
                f'<stop offset="1" stop-color="{cols[2]}" stop-opacity="{end}"/></linearGradient>')
    out = "<defs>" + "".join(gradient(n, pal[n]) for n in ("lit", "shade", "lit2", "shade2"))
    out += (f'<linearGradient id="sun" gradientUnits="userSpaceOnUse" x1="0" y1="{sun[1] - SUN:.1f}" x2="0" y2="{sun[1] + SUN:.1f}">'
            f'<stop offset="0" stop-color="{pal["sun"][0]}"/><stop offset="1" stop-color="{pal["sun"][1]}"/></linearGradient></defs>')
    out += f'<circle cx="{sun[0]:.1f}" cy="{sun[1]:.1f}" r="{SUN:g}" fill="url(#sun)"/>'
    # Four faces, lit from the valley: the outer ones in shade, the inner ones in the sun.
    for name, face in (("shade", [fl, a, ra]), ("lit", [a, (sx, sy), valley, ra]),
                       ("lit2", [(sx, sy), b, rb, valley]), ("shade2", [b, fr, rb])):
        out += f'<path d="{_path(face)}" fill="url(#{name})"/>'
    caps = (_cap(a, fl, (sx, sy), (0.26, 0.30), [(0.14, 13), (0.28, -3), (0.5, 24), (0.66, 3), (0.82, 12)]),
            _cap(b, (sx, sy), fr, (0.30, 0.27), [(0.18, 10), (0.34, -2), (0.58, 18), (0.78, 5)]))
    for cap, (top, foot) in zip(caps, ((a, ra), (b, rb))):    # split along the ridge, like the faces below
        out += (f'<path d="{_path(_clip(cap, top, foot, False))}" fill="{pal["snow"]}"/>'
                f'<path d="{_path(_clip(cap, top, foot, True))}" fill="{pal["snow_shade"]}"/>')
    return out, (fl[0], min(a[1], sun[1] - SUN), fr[0], BASE)


def fit(body, box, x, y, w, h):
    """Moves and scales a mark's box to fit into the rectangle (x, y, w, h), centred."""
    l, t, r, bt = box
    k = min(w / (r - l), h / (bt - t))
    tx = x + (w - (r - l) * k) / 2 - l * k
    ty = y + (h - (bt - t) * k) / 2 - t * k
    return f'<g transform="translate({tx:.2f} {ty:.2f}) scale({k:.4f})">{body}</g>'


# Letters: width, centre lines, filled parts (even-odd, so a hole is a part inside a part)
LETTERS = {
    "I": (15, "M7.5 0V100", ""),
    "N": (84, "M7.5 0V100M76.5 0V100", "M0 0H17.5L84 100H66.5Z"),
    "D": (90, "M7.5 7.5H40A42.5 42.5 0 0 1 40 92.5H7.5Z", ""),
    "O": (100, "M92.5 50A42.5 42.5 0 1 1 7.5 50A42.5 42.5 0 1 1 92.5 50Z", ""),
    "R": (72, "M7.5 100V7.5H39A23.5 23.5 0 0 1 39 54.5H7.5", "M32 54H50L72 100H54Z"),
    "A": (96, "", "M0 100L37 0H59L96 100H79.5L71 77H25L16.5 100ZM48 14.9L65.4 62H30.6Z"),
}
# Space before a pair that would look too far apart otherwise
KERN = {"DO": -4, "OR": -2, "RA": -9}


def word(text, color, accent=None, track=20):
    """Letters 100 high from (0, 0), and their width. The letter `accent[0]` gets the colour `accent[1]`."""
    out, x = [], 0.0
    for i, ch in enumerate(text):
        if i:
            x += track + KERN.get(text[i - 1:i + 1], 0)
        w, lines, solid = LETTERS[ch]
        c = accent[1] if accent and accent[0] == i else color
        out.append(f'<g transform="translate({x:g} 0)">'
                   + (f'<path d="{lines}" fill="none" stroke="{c}" stroke-width="{STROKE}"/>' if lines else "")
                   + (f'<path d="{solid}" fill="{c}" fill-rule="evenodd"/>' if solid else "") + "</g>")
        x += w
    return "".join(out), x


def svg(name, w, h, body, folder=OUT):
    folder.mkdir(parents=True, exist_ok=True)
    text = f'<svg xmlns="http://www.w3.org/2000/svg" width="{w:g}" height="{h:g}" viewBox="0 0 {w:g} {h:g}">{body}</svg>\n'
    (folder / name).write_text(text, encoding="utf-8", newline="\n")


def alone(name, pal, folder=OUT, fade=True, pad=8):
    body, box = mark(pal, fade)
    w, h = round(box[2] - box[0]), round(box[3] - box[1])
    svg(name, w + 2 * pad, h + 2 * pad, fit(body, box, pad, pad, w, h), folder)


def square(name, size, folder, margin):
    """The flat mark in a square, centred, for icons: no ground."""
    body, box = mark(DARK, fade=False)
    inner = size - 2 * margin
    svg(name, size, size, fit(body, box, margin, margin, inner, inner), folder)


def lockup(name, pal, first, accent):
    """The mark beside the word, whose O is the accent colour."""
    body, box = mark(pal)
    mw, mh = box[2] - box[0], box[3] - box[1]
    a, wa = word("INDORA", first, (3, accent))
    s, gap, pad = 1.5, 56.0, 10.0
    svg(name, round(mw + gap + wa * s + 2 * pad), round(mh + 2 * pad),
        fit(body, box, pad, pad, mw, mh)
        + f'<g transform="translate({pad + mw + gap:.1f} {pad + mh / 2 - 50 * s:.1f}) scale({s})">{a}</g>')


def main():
    alone("mark.svg", DARK)                    # on dark ground
    alone("mark_light.svg", LIGHT)             # on light ground
    alone("mark_flat.svg", DARK, fade=False)
    lockup("logo_dark.svg", DARK, WHITE, AMBER)      # the README picks by the reader's theme
    lockup("logo_light.svg", LIGHT, NAVY, ORANGE)
    square("icon.svg", 256, ROOT / "game", 10)                       # the window icon and the source of the others
    square("logo.svg", 96, ROOT / "game" / "assets" / "ui", 2)      # the top bar
    # The icon of the phone app (the companion web page) must fill its square: phones crop it.
    body, box = mark(DARK, fade=False)
    svg("icon.svg", 192, 192, f'<rect width="192" height="192" fill="{INK}"/>' + fit(body, box, 26, 26, 140, 140),
        ROOT / "game" / "companion")


if __name__ == "__main__":
    main()
