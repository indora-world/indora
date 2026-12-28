# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Graphics benchmark: the same places on every run, judged by picture and by cost.

  python tools/gfx_bench.py shots base            pictures + picture metrics
  python tools/gfx_bench.py perf base             GPU time per preset and GPU
  python tools/gfx_bench.py flicker base          restless fine detail, frame by frame
  python tools/gfx_bench.py sheet base new        before / after contact sheet
  python tools/gfx_bench.py report base new       metrics and cost side by side

Options: --scenes=a,b  --q=0,3  --size=1920x1080  --out=<folder>
The results go to <out>/<label>/ (default: a folder outside the repository).
Set GODOT to the console build of Godot.
"""
import concurrent.futures as cf
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
# Places all over the maps (not the start line), in the light they are ridden in.
SCENES = {
    "lake_dusk": "--route=lake --dist=1200 --hour=19.4 --cam=chase",
    "rain_road": "--route=lake --dist=1200 --hour=19.4 --cam=chase --weather=rain",
    "lake_vista": "--route=lake --dist=2600 --hour=18.6 --cam=vista",
    "climb_noon": "--route=summit_loop --dist=3800 --hour=13 --cam=chase",
    "col_wide": "--route=col_loop --dist=6200 --hour=17.5 --cam=wide",
    "village": "--route=fondo_loop --dist=9000 --hour=10 --cam=chase --vehicles=high",
    "forest": "--route=forest_loop --dist=1500 --hour=16 --cam=chase --bike=mtb",
    "rider": "--route=panorama --dist=2400 --hour=18.8 --cam=side",
    "night": "--route=lake --dist=3000 --hour=22 --cam=chase",
    "realm": "--route=castle_loop --style=fantasy --dist=3000 --hour=18.5 --cam=chase",
    "ring": "--route=ring --style=volcano --dist=1800 --hour=20 --cam=chase",
    "town": "--route=fissure --style=volcano --dist=2500 --hour=20 --cam=chase",
    "wet_town": "--route=fissure --style=volcano --dist=2500 --hour=20 --cam=chase --weather=after_rain",
    "shore": "--route=shore --dist=1800 --hour=19.8 --cam=shore",
}
PERF_SCENES = ["lake_dusk", "climb_noon", "forest", "realm", "ring"]
# GPU time allowed per frame in ms: (GPU index, driver, preset) -> budget.
# The fast card stands in for its class (see STATUS.md, GTX 1660 = x 4.5).
TARGETS = [(0, "d3d12", 3, 8.3), (0, "d3d12", 2, 6.0), (0, "d3d12", 1, 3.7), (1, "d3d12", 0, 50.0)]


def opts():
    o = {"q": "0,3", "size": "1920x1080", "scenes": ",".join(SCENES),
         "out": str(Path(tempfile.gettempdir()) / "indora-bench")}
    names = []
    for a in sys.argv[2:]:
        if a.startswith("--"):
            k, _, v = a[2:].partition("=")
            o[k] = v
        else:
            names.append(a)
    return o, names


def godot(args, gpu=0, driver="d3d12", timeout=150, extra=()):
    cmd = [os.environ["GODOT"], "--gpu-index", str(gpu), "--rendering-driver", driver, "--disable-vsync", *extra,
           "--path", str(ROOT / "game"), "--", *args]
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=timeout)
    return r.stdout + r.stderr


def metrics(path):
    """Numbers that go wrong when a picture does: clipping, flatness, missing detail."""
    im = np.asarray(Image.open(path).convert("RGB"), dtype=np.float32) / 255.0
    y = im @ np.array([0.2126, 0.7152, 0.0722], np.float32)
    mx, mn = im.max(2), im.min(2)
    lo, mid, hi = np.percentile(y, [2, 50, 98])
    small = np.asarray(Image.fromarray((y * 255).astype(np.uint8)).resize((240, 135), Image.BOX), np.float32) / 255.0
    ground = y[y.shape[0] // 2:]
    return {
        "range": round(float(hi - lo), 3), "median": round(float(mid), 3),
        "black%": round(float((y < 0.02).mean() * 100), 2), "white%": round(float((mn > 0.985).mean() * 100), 2),
        "sat": round(float(((mx - mn) / np.maximum(mx, 1e-3)).mean()), 3),
        "form": round(float(small.std()), 3),       # light and shade over the picture
        "detail": round(float(np.abs(np.diff(ground, axis=1)).mean() * 100), 2),
        "warmcool": round(float((im[..., 0] - im[..., 2]).std()), 3),
    }


def shots(o, label):
    out = Path(o["out"]) / label
    out.mkdir(parents=True, exist_ok=True)
    jobs = [(s, q) for s in o["scenes"].split(",") for q in o["q"].split(",")]

    def one(job):
        s, q = job
        f = out / f"{s}_q{q}.png"
        f.unlink(missing_ok=True)
        # A fixed time step: every run takes its picture at the same place on the road.
        log = godot([*SCENES[s].split(), f"--quality={q}", "--hud=0", "--speed=9", "--power=190", "--shotframe=150",
                     f"--size={o['size']}", f"--shot={f}"], extra=("--fixed-fps", "60"))
        errs = sorted({ln.strip() for ln in log.splitlines() if "ERROR" in ln})
        return job, f, errs

    res = json.loads((out / "metrics.json").read_text()) if (out / "metrics.json").exists() else {}
    with cf.ThreadPoolExecutor(3) as ex:
        for (s, q), f, errs in ex.map(one, jobs):
            res[f"{s}_q{q}"] = metrics(f) if f.exists() else {"missing": 1}
            print(s, "q" + q, res[f"{s}_q{q}"], *errs[:3])
    (out / "metrics.json").write_text(json.dumps(res, indent=1))


def perf(o, label):
    out = Path(o["out"]) / label
    out.mkdir(parents=True, exist_ok=True)
    f = out / "perf.json"
    res = json.loads(f.read_text()) if f.exists() else {}
    scenes = [s for s in o["scenes"].split(",") if s in PERF_SCENES]
    for gpu, drv, q, budget in TARGETS:
        if "q" in o and f"--q={o['q']}" in sys.argv and str(q) not in o["q"].split(","):
            continue
        row = []
        for s in scenes:
            args = [*SCENES[s].split(), f"--quality={q}", "--speed=9", "--power=190", "--perf=5"]
            if q == 0:
                args.append("--scale=0.48")     # where the adaptive resolution settles on the chip
            log = godot(args, gpu, drv)
            g = re.search(r"gpu render ([\d.]+)", log)
            t = re.search(r"([\d.]+) M triangles, (\d+) draw", log)
            ms = float(g.group(1)) if g else -1.0
            res[f"{s}_q{q}"] = {"gpu": ms, "mtri": float(t.group(1)) if t else 0, "draws": int(t.group(2)) if t else 0}
            row.append(ms)
        print(f"q{q} gpu{gpu}: " + "  ".join(f"{s} {m:.2f}" for s, m in zip(scenes, row)) + f"   budget {budget}", flush=True)
    f.write_text(json.dumps(res, indent=1))


def flicker(o, label):
    """Rides at walking pace and measures how far each pixel swings back and forth
    from frame to frame (0..255, mean per third of the picture: top, middle, bottom).
    Steady motion only moves a pixel's value one way; shimmer moves it there and back."""
    out = Path(o["out"]) / label
    out.mkdir(parents=True, exist_ok=True)
    f = out / "flicker.json"
    res = json.loads(f.read_text()) if f.exists() else {}
    for s in o["scenes"].split(","):
        for q in o["q"].split(","):
            with tempfile.TemporaryDirectory() as tmp:
                godot([*SCENES[s].split(), f"--quality={q}", "--hud=0", "--speed=1", "--power=20", "--shotframe=150", "--seq=10",
                       f"--size={o['size']}", f"--shot={Path(tmp) / 'f.png'}"], extra=("--fixed-fps", "60"))
                a = [np.asarray(Image.open(p).convert("L"), np.float32) for p in sorted(Path(tmp).glob("f_*.png"))]
            if len(a) < 3:
                print(s, "q" + q, "no pictures")
                continue
            d = np.diff(np.stack(a), axis=0)
            back = np.where(d[1:] * d[:-1] < 0, np.minimum(abs(d[1:]), abs(d[:-1])), 0).mean(0)
            res[f"{s}_q{q}"] = dict(zip(("top", "mid", "low"), (round(float(b.mean()), 3) for b in np.array_split(back, 3))))
            print(s, "q" + q, res[f"{s}_q{q}"], flush=True)
    f.write_text(json.dumps(res, indent=1))


def sheet(o, labels):
    base = Path(o["out"])
    w, h = 640, 360
    for q in o["q"].split(","):
        scenes = o["scenes"].split(",")
        cols = len(labels) if len(labels) > 1 else 3
        cells = [(s, lb) for s in scenes for lb in labels]
        rows = (len(cells) + cols - 1) // cols
        im = Image.new("RGB", (cols * w, rows * h))
        d = ImageDraw.Draw(im)
        for i, (s, lb) in enumerate(cells):
            f = base / lb / f"{s}_q{q}.png"
            x, y = i % cols * w, i // cols * h
            if f.exists():
                im.paste(Image.open(f).convert("RGB").resize((w, h), Image.LANCZOS), (x, y))
            d.text((x + 6, y + 4), f"{s} {lb} q{q}", fill=(255, 255, 0), stroke_width=2, stroke_fill=(0, 0, 0))
        out = base / f"sheet_{'_'.join(labels)}_q{q}.jpg"
        im.save(out, quality=88)
        print(out)


def report(o, labels):
    for name in ("metrics", "perf", "flicker"):
        data = []
        for lb in labels:
            f = Path(o["out"]) / lb / f"{name}.json"
            data.append(json.loads(f.read_text()) if f.exists() else {})
        print(f"== {name}: " + " -> ".join(labels))
        for k in data[0]:
            cells = [f"{m} " + " -> ".join(str(d.get(k, {}).get(m, "-")) for d in data) for m in data[0][k]]
            print(f"{k:16s} " + " | ".join(cells))


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    o, names = opts()
    {"shots": lambda: shots(o, names[0]), "perf": lambda: perf(o, names[0]),
     "flicker": lambda: flicker(o, names[0]),
     "sheet": lambda: sheet(o, names), "report": lambda: report(o, names)}[sys.argv[1]]()
