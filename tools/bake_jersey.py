# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Bakes the folds of the riders' jerseys fluttering in the headwind.

The cloth is simulated once, here, over the rider's body as it sits on the bike; the
game only plays back the result (actor.gdshader, `cloth_tex`). The solver is NeDO
(https://github.com/zhojyu/nedo, Apache-2.0, not part of this repository), which is
made for NVIDIA cards. A jersey never touches itself, so the parts that need CUDA
(cloth against cloth) are switched off and the rest runs on any processor.

  git clone https://github.com/zhojyu/nedo <NEDO_DIR>
  a Python environment with torch (cpu), warp-lang, numpy, scipy, PyYAML, Pillow
  godot --headless --path game -s tools/dump_rider_pose.gd -- --out=<folder>
  python tools/bake_jersey.py <folder>          (NEDO_DIR set; a few minutes a rider)

Output, one loop of 16 frames each:
  *_cloth.png  4 x 4 tiles; red and green are the normal of the folds in tangent space
  *_lift.png   how far every vertex of the model is lifted off the body (128 = not at
               all, 255 = REACH): 128 vertices a row, the frames below each other. By
               vertex and not by UV, or the seams of the model would open. It follows
               the vertex numbers that make_rider_masks.py writes into the model: run
               that first, and bake again after changing a model.
"""
import json
import os
import sys
import time
import types
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "game/assets"
RIDERS = {
    "rider": (ASSETS / "rider/rider_kit_mask.png", ASSETS / "rider/rider_cloth.png"),
    "rider_woman": (ASSETS / "actors/rider_woman_mask.webp", ASSETS / "actors/rider_woman_cloth.png"),
}
GRID, CELL = 4, 512          # frames per side, texels per frame
REACH = 0.016                # metres at full white
ROW = 128                    # vertices in a row of the lift texture
GAP = 0.003                  # the cloth starts this far off the skin
SLACK = 1.035                # cut a little wider than the body
DT = 1.0 / 300.0
EVERY = 15                   # steps between two frames: 20 frames a second
SETTLE, BLEND = 240, 5       # steps before the loop; frames that fade its end into its start
WIND = 14.0                  # pressure of the headwind on the cloth (Pa)
CLOTH = {"density": 0.2, "tri_ke": 60.0, "tri_ka": 60.0, "edge_ke": 0.0006, "friction": 0.25}


def solver(rest, faces, body_faces, pinned):
    """NeDO without its CUDA parts."""
    sys.path.insert(0, os.environ["NEDO_DIR"])

    class Absent(types.ModuleType):     # triton, imported for CUDA kernels only
        __path__ = []

        def __getattr__(self, key):
            if key.startswith("__"):
                raise AttributeError(key)
            if key == "jit":
                return lambda *a, **k: a[0] if len(a) == 1 and callable(a[0]) else (lambda f: f)
            return Absent(key)

        def __call__(self, *args, **kwargs):
            return None

    name = "triton"
    for part in ("", ".language", ".extra", ".cuda", ".libdevice"):
        name += part
        sys.modules[name] = Absent(name)
    import torch
    import warp as wp
    wp.config.quiet = True
    wp.init()
    from nedo import warp_utils
    from nedo.config import Material, PhysicsConfig, SolverConfig, inference_weights, load_checkpoint
    from nedo.model import ModelBuilder
    from nedo.nn.network import LearnedOptimizer
    from nedo.solver.solver import Solver

    def launch(self, kernel, count, inputs, *, device=None):
        wp.launch(kernel, count, inputs=[warp_utils._to_warp_arg(v) for v in inputs], device="cpu")

    warp_utils.KernelLauncher.launch = launch
    Solver.inference_network = lambda self: self.network
    weights = inference_weights(load_checkpoint(Path(os.environ["NEDO_DIR"]) / "checkpoints/2026-12-05.pt"))
    net = LearnedOptimizer(**weights["config"]["network"]).eval()
    net.load_state_dict(weights["network"])
    model = ModelBuilder(torch.as_tensor(rest, dtype=torch.float32), torch.as_tensor(faces, dtype=torch.long),
                         pinned=torch.as_tensor(pinned)).build(Material(**CLOTH), PhysicsConfig(dt=DT, cloth_contact_stiffness=0.0, damping_rate=3.0))
    return Solver(model, net, torch.as_tensor(body_faces, dtype=torch.long), config=SolverConfig(iterations=30, cuda_graph=False, dat=False))


def normals(p, f):
    n = np.zeros_like(p)
    c = np.cross(p[f[:, 1]] - p[f[:, 0]], p[f[:, 2]] - p[f[:, 0]])
    for k in range(3):
        np.add.at(n, f[:, k], c)
    return n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)


def grow(sel, f, count):
    """Triangles that share a point with the chosen ones."""
    hit = np.zeros(count, bool)
    hit[f[sel]] = True
    return hit[f].any(1)


def boundary(f):
    e = np.sort(np.concatenate((f[:, :2], f[:, 1:], f[:, ::2])), axis=1)
    e, n = np.unique(e, axis=0, return_counts=True)
    return e[n == 1]


def gusts(q, t, period):
    """Eddies carried along the body by the wind, repeating after `period`: -1..1."""
    out = np.zeros(len(q))
    rng = np.random.default_rng(7)
    for _ in range(14):
        k = rng.normal(size=3) * np.array([24.0, 24.0, 15.0])
        turns = max(1, round(abs(k[2]) * 2.2 * period / (2 * np.pi)))     # whole turns per loop
        out += np.sin(q @ k - np.sign(k[2]) * turns * 2 * np.pi * t / period + rng.uniform(0, 6.28))
    return out / 14 ** 0.5


def bake(folder, name):
    import torch
    mask_file, out = RIDERS[name]
    d = json.loads((folder / f"{name}.json").read_text())
    raw, uv = np.array(d["p"]).reshape(-1, 3), np.array(d["uv"]).reshape(-1, 2)
    corner = np.array(d["f"], np.int64).reshape(-1, 3)[:, ::-1]     # Godot winds clockwise
    _, first, weld = np.unique(np.round(raw, 5), axis=0, return_index=True, return_inverse=True)
    body, f = raw[first], weld.reshape(-1)[corner]
    ok = (f[:, 0] != f[:, 1]) & (f[:, 1] != f[:, 2]) & (f[:, 0] != f[:, 2])
    f, corner = f[ok], corner[ok]
    mask = np.array(Image.open(mask_file).convert("L"))
    h, w = mask.shape
    c = uv[corner].mean(1) % 1.0
    sel = mask[(c[:, 1] * h).astype(int) % h, (c[:, 0] * w).astype(int) % w] > 100
    # Close the zip and the seams the mask leaves out, then keep the one big piece.
    for _ in range(3):
        sel = grow(sel, f, len(body))
    for _ in range(3):
        sel = ~grow(~sel, f, len(body))
    from scipy.sparse import coo_matrix
    from scipy.sparse.csgraph import connected_components
    g = f[sel]
    link = coo_matrix((np.ones(len(g) * 2), (np.r_[g[:, 0], g[:, 1]], np.r_[g[:, 1], g[:, 2]])), shape=(len(body),) * 2)
    _, piece = connected_components(link, directed=False)
    sel &= piece[f[:, 0]] == np.bincount(piece[g[:, 0]]).argmax()
    g, gc = f[sel], uv[corner[sel]]

    # Each triangle into four, so that folds of a centimetre fit.
    e = np.sort(g[:, [0, 1, 1, 2, 2, 0]].reshape(-1, 2), axis=1)
    e, inv = np.unique(e, axis=0, return_inverse=True)
    n0 = normals(body, f)
    pts = np.concatenate((body, body[e].mean(1)))
    nrm = np.concatenate((n0, n0[e].mean(1)))
    m = len(body) + inv.reshape(-1, 3)
    a, b, cc = g.T
    ab, bc, ca = m.T
    fine = np.concatenate([np.stack(t, 1) for t in ((a, ab, ca), (ab, b, bc), (ca, bc, cc), (ab, bc, ca))])
    ua, ub, uc = gc[:, 0], gc[:, 1], gc[:, 2]
    uab, ubc, uca = (ua + ub) / 2, (ub + uc) / 2, (uc + ua) / 2
    fine_uv = np.concatenate([np.stack(t, 1) for t in ((ua, uab, uca), (uab, ub, ubc), (uca, ubc, uc), (uab, ubc, uca))])
    used, fine = np.unique(fine, return_inverse=True)
    fine = fine.reshape(-1, 3)
    start = pts[used] + nrm[used] / np.linalg.norm(nrm[used], axis=1, keepdims=True) * GAP
    base_n = normals(start, fine)
    pinned = np.zeros(len(start), bool)
    pinned[boundary(fine)] = True
    print(f"{name}: {len(g)} jersey triangles, cloth of {len(start)} points, {pinned.sum()} held", flush=True)

    sim = solver(start * SLACK, fine, f, pinned)
    from nedo.state import Control, State
    skin = torch.tensor(body, dtype=torch.float32).contiguous()
    state = State(torch.tensor(start, dtype=torch.float32), torch.zeros(len(start), 3))
    ctl = Control(skin, skin, pin_targets=torch.tensor(start[pinned], dtype=torch.float32))
    frames, period = GRID * GRID, GRID * GRID * EVERY * DT
    shots, t0 = [], time.time()
    for step in range(SETTLE + (frames + BLEND) * EVERY):
        x = state.positions.numpy().astype(float)
        n = normals(x, fine)
        # The air comes from -Z: it presses the front on and lifts the back off.
        head = -n[:, 2]
        press = np.where(head > 0.0, -0.8 * head, 0.30) + 0.55 * gusts(x, step * DT, period) * (1.15 - np.clip(head, 0, 1))
        push = n * (press * WIND / CLOTH["density"])[:, None] * min(1.0, step / 60.0)
        push[pinned] = 0.0
        state.velocity = (state.velocity + torch.tensor(push * DT, dtype=torch.float32)).contiguous()
        sim.step(state, ctl, compute_energy=False)
        if step >= SETTLE and (step - SETTLE) % EVERY == 0:
            shots.append(state.positions.numpy().astype(float).copy())
        if step % 120 == 0:
            off = ((state.positions.numpy() - start) * base_n).sum(1) * 1000
            print(f"  step {step}: {time.time() - t0:.0f} s, off the body {off.min():.1f} .. {off.max():.1f} mm, spread {off.std():.2f}", flush=True)
    shots = np.array(shots)
    for k in range(BLEND):           # the frames past the end lead into the first ones
        t = (k + 1) / (BLEND + 1)
        shots[k] = shots[frames + k] * (1 - t) + shots[k] * t
    shots = shots[:frames]
    np.savez_compressed(folder / f"{name}_cloth.npz", shots=shots, faces=fine, start=start, body=body, body_faces=f)
    lift = np.zeros((len(shots), len(raw)))
    at = np.full(len(pts), -1)
    at[used] = np.arange(len(used))
    mine = at[weld.reshape(-1)]          # the point of the cloth over each vertex
    free = freedom(pinned, fine)
    for k, x in enumerate(shots):
        off = ((x - start) * base_n).sum(1) * free
        lift[k] = np.where(mine >= 0, off[mine], 0.0)
    places = np.array(d["id"], int)
    rows = -(-(places.max() + 1) // ROW)
    sheet = np.zeros((len(shots), rows * ROW))
    sheet[:, places] = lift / REACH
    sheet = np.clip(128 + sheet * 127, 0, 255).round().astype(np.uint8).reshape(-1, ROW)
    Image.fromarray(sheet).save(out.with_name(out.name.replace("_cloth", "_lift")), optimize=True)
    write(out, shots, start, base_n, fine, fine_uv, free, uv[corner[~sel]])


def freedom(pinned, f):
    """0 where the cloth is held, 1 a few points away: hems must not show a hard edge."""
    free, reach = np.where(pinned, 0.0, 1.0), pinned.copy()
    for ring in range(1, 5):
        wider = reach.copy()
        wider[f[reach[f].any(1)]] = True
        free[wider & ~reach] = ring / 5
        reach = wider
    return free


def write(out, shots, start, base_n, fine, fine_uv, free, others):
    # Tangent frame of every triangle, as the engine has it: U to the right, V down.
    p, q = start[fine], fine_uv
    e1, e2 = p[:, 1] - p[:, 0], p[:, 2] - p[:, 0]
    d1, d2 = q[:, 1] - q[:, 0], q[:, 2] - q[:, 0]
    det = d1[:, 0] * d2[:, 1] - d2[:, 0] * d1[:, 1]
    det = np.where(np.abs(det) < 1e-14, 1e-14, det)[:, None]
    tan = (e1 * d2[:, 1:] - e2 * d1[:, 1:]) / det
    bit = -(e2 * d1[:, :1] - e1 * d2[:, :1]) / det
    unit = lambda v: v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-12)
    n = base_n[fine]
    tan, bit = tan[:, None], bit[:, None]
    tan = unit(tan - n * (tan * n).sum(-1, keepdims=True))
    bit = unit(bit - n * (bit * n).sum(-1, keepdims=True))
    tri, bary = raster(fine_uv * CELL)
    sheet = np.zeros((GRID * CELL, GRID * CELL, 3), np.uint8)
    near = ndimage.distance_transform_edt(tri < 0, return_distances=True, return_indices=True)
    edge, (iy, ix) = near
    foreign = (raster(others * CELL)[0] >= 0) & (tri < 0)     # shorts, skin: nothing there may move
    for k, x in enumerate(shots):
        nn = normals(x, fine)[fine]
        up = np.maximum((nn * n).sum(-1), 0.3)
        sx, sy = (nn * tan).sum(-1) / up, (nn * bit).sum(-1) / up
        soft = free[fine] / np.maximum(np.hypot(sx, sy) / 0.9, 1.0)     # nothing steeper than 42 degrees
        sx, sy = sx * soft, sy * soft
        img = np.zeros((CELL, CELL, 3))
        on = tri >= 0
        for ch, val in enumerate((sx, sy)):
            img[on, ch] = (val[tri[on]] * bary[on]).sum(-1)
        img = img[iy, ix]                       # spread past the islands, for the filter
        img[(edge > 6) | foreign] = 0.0
        length = np.sqrt(img[..., 0] ** 2 + img[..., 1] ** 2 + 1.0)
        img[..., 0] /= length
        img[..., 1] /= length
        j, i = divmod(k, GRID)
        sheet[j * CELL:(j + 1) * CELL, i * CELL:(i + 1) * CELL] = np.clip(128 + img * 127, 0, 255).round()
    Image.fromarray(sheet).save(out, optimize=True)
    print(f"  {out.name}: {out.stat().st_size / 1e6:.1f} MB", flush=True)


def raster(q):
    """Which triangle covers each texel, and where in it."""
    tri = np.full((CELL, CELL), -1, np.int64)
    bary = np.zeros((CELL, CELL, 3))
    for i, (a, b, c) in enumerate(q):
        x0, y0 = np.floor(np.minimum(np.minimum(a, b), c)).astype(int) - 1
        x1, y1 = np.ceil(np.maximum(np.maximum(a, b), c)).astype(int) + 1
        det = (b[0] - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (b[1] - a[1])
        if abs(det) < 1e-9 or x1 - x0 > CELL // 2 or y1 - y0 > CELL // 2:
            continue
        x, y = np.meshgrid(np.arange(x0, x1 + 1), np.arange(y0, y1 + 1))
        u = ((x + 0.5 - a[0]) * (c[1] - a[1]) - (c[0] - a[0]) * (y + 0.5 - a[1])) / det
        v = ((b[0] - a[0]) * (y + 0.5 - a[1]) - (x + 0.5 - a[0]) * (b[1] - a[1])) / det
        hit = (u >= -0.02) & (v >= -0.02) & (u + v <= 1.02)
        ys, xs = y[hit] % CELL, x[hit] % CELL
        tri[ys, xs] = i
        bary[ys, xs] = np.stack((1 - u - v, u, v), -1)[hit]
    return tri, bary


if __name__ == "__main__":
    for rider in sys.argv[2:] or RIDERS:
        bake(Path(sys.argv[1]), rider)
