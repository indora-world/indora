# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Turns the generated vehicles (tools/meshy.py) into game models.

    blender -b --factory-startup -P tools/blender_vehicles.py -- [--views DIR] [NAME ...]

Reads assets-src/meshy/<name>/<name>_model.glb and writes to game/assets/vehicles/:
  <name>.glb         body + one object per wheel, each with its origin in the axle;
                     metres, origin on the ground between the axles, nose to -z
  <name>_color.webp  colour without the paint (sRGB)
  <name>_mask.webp   r = how much paint (0.5 = full), g = headlight, b = tail light
  <name>_orm.webp    g = roughness, b = metal (glTF order)
  <name>_normal.webp tangent space normals
  models.json        axles, wheel radius, size, lamp positions (read by VehicleModel)

The paint is taken out by colour: every model is generated in one vivid colour
that occurs nowhere else on it, so the share of paint in a texel can be solved
exactly, also along the edges. --views writes orthographic pictures with a
10 cm ruler, to find the lamp boxes of a new model.
"""
import json
import math
import sys
from pathlib import Path

import bpy
import numpy as np

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets-src" / "meshy"
OUT = ROOT / "game" / "assets" / "vehicles"
SIZE = 2048

# src: folder of the generated model when it is not the name (a second try).
# turn: degrees about the vertical axis that bring the nose to +y (Blender).
# head / tail: lamp boxes in metres: |x| from-to, height from-to, and how deep
# the box reaches into the car from its front or rear end.
# fused: a wheel that is one piece with its fork: y and z of the axle, radius and
# half the width, to cut it out.
# paint_over: (end, |x| from-to, height from-to): anything that looks like a badge
# or a stray mark gets body colour. plates: clean blank number plates, same format.
MODELS = {
    "car_city": dict(length=3.42, turn=-90, wheels=4, paint="green",
                     glass=(.98, 9, .80), head=[(.33, .74, .65, .93, .75)], tail=[(.42, .76, .97, 1.18, .5)]),
    "car_hatch": dict(length=4.05, turn=-90, wheels=4, paint="green",
                      glass=(.93, 9, .84), head=[(.49, .81, .62, .91, .7)], tail=[(.59, .80, .79, 1.03, .5)],
                      paint_over=[("rear", 0, .08, .935, 1.035)]),
    "car_suv": dict(src="car_suv_b", length=4.90, turn=-90, wheels=4, paint="green",
                    glass=(1.16, 1.62, .90), head=[(.49, .90, .81, .99, .8)], tail=[(.66, .97, .97, 1.16, .5)],
                    paint_over=[("rear", .42, .70, .592, .625)],
                    plates=[("front", .235, .51, .615), ("rear", .26, .79, .90)]),
    "car_sports": dict(length=4.25, turn=-90, wheels=4, paint="green",
                       glass=(.86, 9, .84), head=[(.47, .86, .55, .74, .8)], tail=[(.38, .86, .73, .92, .5)],
                       paint_over=[("rear", .34, .47, .32, .38)],
                       plates=[("front", .25, .34, .452), ("rear", .26, .79, .885)]),
    "moto_sport": dict(length=2.06, turn=-90, wheels=2, paint="magenta",
                       glass=(.98, 1.20, .25, .62), head=[(0, .10, .76, .96, .45)], tail=[(0, .08, .82, .91, .35)]),
    "moto_enduro": dict(src="moto_enduro_b", length=2.16, turn=-90, wheels=2, paint="magenta",
                        fused=(.7396, .339, .336, .055), head=[(0, .055, .94, 1.025, .8)], tail=[]),
}


def load(name: str, spec: dict):
    """One mesh object in game scale and orientation (still z up)."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(SRC / spec.get("src", name) / f"{spec.get('src', name)}_model.glb"))
    ob = next(o for o in bpy.data.objects if o.type == "MESH")
    world = np.array(ob.matrix_world)
    ob.parent = None
    ob.matrix_world.identity()
    me = ob.data
    co = read(me.vertices, "co", 3) @ world[:3, :3].T + world[:3, 3]
    a = math.radians(spec["turn"])
    co = co @ np.array([[math.cos(a), -math.sin(a), 0], [math.sin(a), math.cos(a), 0], [0, 0, 1]]).T
    co *= spec["length"] / np.ptp(co[:, 1])
    co -= [(co[:, 0].min() + co[:, 0].max()) / 2, 0, co[:, 2].min()]
    return ob, me, co


def read(seq, attr: str, width: int, dtype=np.float64) -> np.ndarray:
    a = np.empty(len(seq) * width, dtype)
    seq.foreach_get(attr, a)
    return a.reshape(-1, width) if width > 1 else a


def parts(me, co: np.ndarray) -> np.ndarray:
    """Number of the connected part for every vertex (vertices welded by position)."""
    _, inv = np.unique(np.round(co / 2e-5).astype(np.int64), axis=0, return_inverse=True)
    inv = inv.ravel()
    parent = np.arange(inv.max() + 1)

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for p in me.polygons:
        v = [inv[i] for i in p.vertices]
        r = find(v[0])
        for q in v[1:]:
            parent[find(q)] = r
    root = np.array([find(i) for i in range(len(parent))])
    return np.unique(root[inv], return_inverse=True)[1].ravel()


def find_wheels(co: np.ndarray, part: np.ndarray, count: int, fused: tuple | None) -> list[dict]:
    """Tyres are the round parts that stand on the ground."""
    tyres = []
    for k in range(part.max() + 1):
        c = co[part == k]
        lo, hi = c.min(0), c.max(0)
        d = hi - lo
        if lo[2] < 0.04 and d[2] > 0.4 and abs(d[1] / d[2] - 1.0) < 0.12 and d[0] < 0.5:
            tyres.append(dict(y=(lo[1] + hi[1]) / 2, z=(lo[2] + hi[2]) / 2, r=d[1:].max() / 2, x=(lo[0] + hi[0]) / 2,
                              x0=lo[0], x1=hi[0], n=len(c)))
    if count == 4 and len(tyres) == 3:      # one is fused to the body: take its twin
        for t in tyres:
            if not any(o is not t and abs(o["y"] - t["y"]) < 0.2 for o in tyres):
                tyres.append(dict(t, x=-t["x"], x0=-t["x1"], x1=-t["x0"], twin=tyres.index(t)))
                break
    if fused:
        y, z, r, w = fused
        tyres = [t for t in tyres if abs(t["y"] - y) > 0.3]
        tyres.append(dict(y=y, z=z, r=r, x=0.0, x0=-w, x1=w, n=0, cut=True))
    if len(tyres) != count:
        raise SystemExit(f"found {len(tyres)} tyres instead of {count}")
    return tyres


def split_wheels(co: np.ndarray, part: np.ndarray, tyres: list[dict]) -> np.ndarray:
    """Index of the wheel a vertex belongs to, -1 = body. Whole parts only."""
    owner = np.full(len(co), -1)
    for k in range(part.max() + 1):
        sel = part == k
        c = co[sel]
        for i, t in enumerate(tyres):
            r = np.hypot(c[:, 1] - t["y"], c[:, 2] - t["z"]).max()
            width = max(0.03, (t["x1"] - t["x0"]) * 0.5)
            if r < t["r"] * 1.06 and c[:, 0].min() > t["x0"] - width and c[:, 0].max() < t["x1"] + width * 0.6:
                owner[sel] = i
                break
    for i, t in enumerate(tyres):
        if "cut" in t:
            r = np.hypot(co[:, 1] - t["y"], co[:, 2] - t["z"])
            wide = np.where(r > t["r"] * 0.65, 1.3, 1.0) * t["x1"]      # the tyre bulges over the rim
            owner[(owner < 0) & (r < t["r"] * 1.07) & (np.abs(co[:, 0]) < wide)] = i
        if "twin" in t:
            r = np.hypot(co[:, 1] - t["y"], co[:, 2] - t["z"])
            owner[(owner < 0) & (r < t["r"] * 1.01) & (co[:, 0] > t["x0"] - 0.02) & (co[:, 0] < t["x1"] + 0.03)] = i
    return owner


# --- Textures -------------------------------------------------------------------

def image_of(me, socket: str) -> np.ndarray:
    """Pixels (rows from the top, linear values 0..1) of the texture behind a socket."""
    nodes = me.materials[0].node_tree.nodes
    bsdf = next(n for n in nodes if n.type == "BSDF_PRINCIPLED")
    todo = [bsdf.inputs[socket]]
    while todo:
        for link in todo.pop().links:
            if link.from_node.type == "TEX_IMAGE":
                im = link.from_node.image
                w, h = im.size
                px = np.empty(w * h * 4, np.float32)
                im.pixels.foreach_get(px)
                return px.reshape(h, w, 4)[::-1, :, :3].copy()
            todo += list(link.from_node.inputs)
    raise SystemExit("no texture on " + socket)


def to_linear(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def to_srgb(c):
    c = np.clip(c, 0, 1)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - 0.055)


def split_paint(lin: np.ndarray, kind: str) -> tuple[np.ndarray, np.ndarray]:
    """(share of paint, colour without it)."""
    r, g, b = lin[..., 0], lin[..., 1], lin[..., 2]
    chroma = g - np.maximum(r, b) if kind == "green" else np.minimum(r, b) - g
    strong = chroma > np.percentile(chroma, 90) * 0.6
    paint = np.median(lin[strong], axis=0)
    ref = paint[1] - max(paint[0], paint[2]) if kind == "green" else min(paint[0], paint[2]) - paint[1]
    share = np.clip(chroma / ref, 0, 2)
    share[share < 0.04] = 0
    rest = np.clip(lin - share[..., None] * paint, 0, 1)
    # What is left over on painted texels is only noise: keep its brightness.
    grey = rest.mean(-1, keepdims=True)
    w = np.clip(share * 2.0, 0, 1)[..., None]
    rest = rest * (1 - w) + grey * w * 0.6
    if kind == "magenta":      # its reflection in metal leaves the opposite colour behind
        rest[..., 1:] = np.minimum(rest[..., 1:], rest[..., :1])
    # The borders of the paint keep a rim in a tint of it: no hue there.
    near = (share > 0.1).astype(np.float32)
    for _ in range(6):
        near = blur(near)
    near = np.clip(near * 6, 0, 1)[..., None]
    return share, rest * (1 - near) + rest.min(-1, keepdims=True) * near


def raster_positions(me, co: np.ndarray, size: int) -> tuple[np.ndarray, np.ndarray]:
    """Object position for every texel that a triangle covers."""
    me.calc_loop_triangles()
    loops = read(me.loop_triangles, "loops", 3, np.int32)
    verts = read(me.loop_triangles, "vertices", 3, np.int32)
    uv = read(me.uv_layers[0].uv, "vector", 2)
    pos = np.zeros((size, size, 3), np.float32)
    hit = np.zeros((size, size), bool)
    for lt, vt in zip(loops, verts):
        t = uv[lt] * [size, -size] + [0, size] - 0.5
        lo = np.maximum(np.floor(t.min(0)).astype(int) - 1, 0)
        hi = np.minimum(np.ceil(t.max(0)).astype(int) + 2, size)
        if (hi <= lo).any():
            continue
        xs, ys = np.meshgrid(np.arange(lo[0], hi[0]), np.arange(lo[1], hi[1]))
        (ax, ay), (bx, by), (cx, cy) = t
        det = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
        if abs(det) < 1e-9:
            continue
        u = ((by - cy) * (xs - cx) + (cx - bx) * (ys - cy)) / det
        v = ((cy - ay) * (xs - cx) + (ax - cx) * (ys - cy)) / det
        w = 1 - u - v
        tol = -0.9 / max(math.sqrt(abs(det)), 1.0)
        m = (u >= tol) & (v >= tol) & (w >= tol)
        yy, xx = ys[m], xs[m]
        pos[yy, xx] = u[m][:, None] * co[vt[0]] + v[m][:, None] * co[vt[1]] + w[m][:, None] * co[vt[2]]
        hit[yy, xx] = True
    return pos, hit


def blur(a: np.ndarray) -> np.ndarray:
    for ax in (0, 1):
        a = (np.roll(a, 1, ax) + 2 * a + np.roll(a, -1, ax)) / 4
    return a


def lamp_mask(pos, hit, share, boxes, front: bool, ends: tuple[float, float]) -> np.ndarray:
    m = np.zeros(hit.shape, bool)
    for x0, x1, z0, z1, depth in boxes:
        y = ends[1] - pos[..., 1] if front else pos[..., 1] - ends[0]
        ax = np.abs(pos[..., 0])
        m |= (ax >= x0) & (ax <= x1) & (pos[..., 2] >= z0) & (pos[..., 2] <= z1) & (y <= depth)
    return blur((m & hit).astype(np.float32)) * np.clip(1 - share * 3, 0, 1)


def at_end(pos, end: str, ends: tuple[float, float]) -> np.ndarray:
    return pos[..., 1] > ends[1] - 0.45 if end == "front" else pos[..., 1] < ends[0] + 0.45


def save(a: np.ndarray, path: Path, size: int, quality: int) -> None:
    """a: rows from the top, already in file values (no colour conversion)."""
    h, w = a.shape[:2]
    while w > size:
        a = (a[0::2, 0::2] + a[1::2, 0::2] + a[0::2, 1::2] + a[1::2, 1::2]) / 4
        h, w = a.shape[:2]
    im = bpy.data.images.new(path.stem, w, h, alpha=False)
    im.colorspace_settings.name = "Non-Color"
    px = np.ones((h, w, 4), np.float32)
    px[..., :3] = np.clip(a, 0, 1)[::-1]
    im.pixels.foreach_set(px.ravel())
    s = bpy.context.scene
    s.render.image_settings.file_format = "WEBP"
    s.render.image_settings.quality = quality
    s.view_settings.view_transform = "Raw"
    im.save_render(str(path), scene=s)


# --- Export ---------------------------------------------------------------------

def build(name: str, spec: dict, meta: dict) -> None:
    ob, me, co = load(name, spec)
    part = parts(me, co)
    tyres = find_wheels(co, part, spec["wheels"], spec.get("fused"))
    ys = [t["y"] for t in tyres]
    mid = (max(ys) + min(ys)) / 2
    co[:, 1] -= mid
    for t in tyres:
        t["y"] -= mid
    owner = split_wheels(co, part, tyres)

    color = image_of(me, "Base Color")
    share, rest = split_paint(to_linear(color), spec["paint"])
    pos, hit = raster_positions(me, co, color.shape[0])
    ends = (co[:, 1].min(), co[:, 1].max())
    normal = image_of(me, "Normal")
    ax, up = np.abs(pos[..., 0]), pos[..., 2]
    for end, x0, x1, z0, z1 in spec.get("paint_over", []):
        m = hit & at_end(pos, end, ends) & (ax >= x0) & (ax <= x1) & (up >= z0) & (up <= z1)
        share[m], rest[m], normal[m] = 1.0, 0.0, (0.5, 0.5, 1.0)
    for end, x1, z0, z1 in spec.get("plates", []):
        m = hit & at_end(pos, end, ends) & (ax <= x1) & (up >= z0) & (up <= z1)
        rim = m & ((ax > x1 - 0.008) | (up < z0 + 0.008) | (up > z1 - 0.008))
        share[m], rest[m], normal[m] = 0.0, 0.72, (0.5, 0.5, 1.0)
        rest[rim] = 0.02
    rough = image_of(me, "Roughness")
    tail = lamp_mask(pos, hit, share, spec["tail"], False, ends)[..., None]
    head = lamp_mask(pos, hit, share, spec["head"], True, ends)[..., None]
    for t in tyres:
        head[np.hypot(pos[..., 1] - t["y"], up - t["z"]) < t["r"] * 1.03] = 0.0
    if "glass" in spec:
        z0, z1, x1, *deep = spec["glass"]
        m = hit & (up >= z0) & (up <= z1) & (ax <= x1) & (share < 0.1) & (tail[..., 0] < 0.1)
        if deep:
            m &= pos[..., 1] > ends[1] - deep[0]
        m = blur(blur(m.astype(np.float32)))[..., None]
        rest = rest * (1 - m) + np.minimum(rest * 0.30, 0.02) * m
        rough = rough * (1 - m) + np.array([1.0, 0.045, 0.0]) * m
    # Reflector and glass of the headlights: deeper, with contrast.
    rest = rest * (1 - head) + np.clip(rest * 1.1, 0, 1) ** 1.5 * 0.8 * head
    rough = rough * (1 - head) + np.array([1.0, 0.08, 0.1]) * head
    lum = rest @ np.array([0.3, 0.55, 0.15])
    rest = rest * (1 - tail) + (0.10 + lum[..., None] * 0.9) * np.array([0.9, 0.035, 0.03]) * tail
    mask = np.stack([share * 0.5, head[..., 0],
                     tail[..., 0]], -1)
    OUT.mkdir(parents=True, exist_ok=True)
    save(to_srgb(rest), OUT / f"{name}_color.webp", SIZE, 88)
    save(mask, OUT / f"{name}_mask.webp", SIZE // 2, 92)
    save(rough, OUT / f"{name}_orm.webp", SIZE // 2, 86)
    save(normal, OUT / f"{name}_normal.webp", SIZE, 90)

    me.vertices.foreach_set("co", co.ravel())
    ob.name = "body"
    tri_owner = owner[read(me.loops, "vertex_index", 1, np.int32)[read(me.polygons, "loop_start", 1, np.int32)]]
    wheels = []
    for i, t in enumerate(tyres):
        tag = ("f" if t["y"] > 0 else "r") + ("" if spec["wheels"] == 2 else ("r" if t["x"] > 0 else "l"))
        w = ob.copy()
        w.data = me.copy()
        w.name = "wheel_" + tag
        bpy.context.collection.objects.link(w)
        keep_faces(w.data, tri_owner == t.get("twin", i))
        c = np.array([t["x"], t["y"], t["z"]])
        shape = read(w.data.vertices, "co", 3)
        if "twin" in t:
            shape = shape * [-1, 1, 1]
            w.data.flip_normals()
        w.data.vertices.foreach_set("co", (shape - c).ravel())
        w.location = c
        wheels.append(dict(name=w.name, pos=[round(float(v), 4) for v in (c[0], c[2], -c[1])], r=round(float(t["r"]), 4)))
    keep_faces(me, tri_owner == -1)
    if "panes" in spec:
        dark = (up > 1.2) & hit & (share < 0.02) & (rest.max(-1) < 0.02) & (rough[..., 1] < 0.06)
        y, x = np.argwhere(dark)[dark.sum() // 2]
        add_panes(me, spec["panes"], mid, ((x + 0.5) / len(dark), 1 - (y + 0.5) / len(dark)))
    for o in bpy.data.objects:
        o.data.materials.clear()
        o.data.update()
    bpy.ops.export_scene.gltf(filepath=str(OUT / f"{name}.glb"), export_format="GLB", export_materials="NONE",
                              export_tangents=True, export_yup=True, export_apply=True)
    size = np.ptp(co, axis=0)

    def lamp(channel: int, boxes) -> list[float]:
        """Middle of the right-hand lamp (game axes: x right, y up, -z ahead)."""
        if not boxes:
            return []
        x0, x1, z0, z1 = boxes[0][:4]
        m = (mask[..., channel] > 0.5) & (pos[..., 0] >= 0) & (up >= z0) & (up <= z1) & (ax >= x0) & (ax <= x1)
        if not m.any():
            raise SystemExit(f"{name}: no lamp in the box {boxes[0]}")
        c = np.median(pos[m], axis=0)
        return [0.0 if x0 == 0 else round(float(c[0]), 3), round(float(c[2]), 3), round(float(-c[1]), 3)]

    meta[name] = dict(wheels=wheels, size=[round(float(size[0]), 3), round(float(size[2]), 3), round(float(size[1]), 3)],
                      front=round(float(-ends[1]), 3), rear=round(float(-ends[0]), 3), head=lamp(1, spec["head"]), tail=lamp(2, spec["tail"]))
    print("OK", name, "tris", len(tri_owner), "wheel tris", [int((tri_owner == i).sum()) for i in range(len(tyres))], meta[name])


def add_panes(me, panes, mid: float, uv) -> None:
    """Flat glass on both sides, textured with one dark glassy texel."""
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(me)
    layer = bm.loops.layers.uv[0]
    for corners in panes:
        for side in (1, -1):
            # corners run clockwise seen from the right-hand side
            v = [bm.verts.new((x * side, y - mid, z)) for x, y, z in (corners[::-1] if side > 0 else corners)]
            f = bm.faces.new(v)
            f.normal_update()
            if f.normal.x * side < 0:
                f.normal_flip()
            for loop in f.loops:
                loop[layer].uv = uv
    bm.to_mesh(me)
    bm.free()


def keep_faces(me, keep: np.ndarray) -> None:
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.faces.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[bm.faces[int(i)] for i in np.flatnonzero(~keep)], context="FACES")
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context="VERTS")
    bm.to_mesh(me)
    bm.free()


def views(name: str, spec: dict, folder: Path) -> None:
    ob, me, co = load(name, spec)
    me.vertices.foreach_set("co", co.ravel())
    me.update()
    s = bpy.context.scene
    s.render.engine = "BLENDER_WORKBENCH"
    s.display.shading.light = "FLAT"
    s.display.shading.color_type = "TEXTURE"
    s.view_settings.view_transform = "Standard"
    lo, hi = co.min(0), co.max(0)
    bar = bpy.data.meshes.new("bar")
    bar.from_pydata([(-.5, -.5, -.5), (.5, -.5, -.5), (.5, .5, -.5), (-.5, .5, -.5), (-.5, -.5, .5), (.5, -.5, .5), (.5, .5, .5), (-.5, .5, .5)],
                    [], [(0, 1, 2, 3), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)])
    for side, ang in (("front", 180), ("rear", 0)):
        w = max(hi[0] - lo[0], hi[2]) * 1.12
        cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
        cam.data.type = "ORTHO"
        cam.data.ortho_scale = w
        y = hi[1] + 2 if side == "front" else lo[1] - 2
        cam.location = (0, y, w / 2 - 0.05)
        cam.rotation_euler = (math.pi / 2, 0, math.radians(ang))
        cam.data.clip_end = 50
        bpy.context.collection.objects.link(cam)
        for k in range(-12, 24):
            thick = 0.006 if k % 5 == 0 else 0.002
            for hor in (True, False):
                if hor and k < 0:
                    continue
                o = bpy.data.objects.new("rule", bar)
                o.location = (0, y - math.copysign(0.5, y), k * 0.1) if hor else (k * 0.1, y - math.copysign(0.5, y), 1)
                o.scale = (3, 0.001, thick) if hor else (thick, 0.001, 3)
                bpy.context.collection.objects.link(o)
        s.camera = cam
        s.render.resolution_x = s.render.resolution_y = 900
        s.render.filepath = str(folder / f"{name}_{side}.png")
        bpy.ops.render.render(write_still=True)
        for o in [o for o in bpy.data.objects if o != ob]:
            bpy.data.objects.remove(o)


def main() -> None:
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    folder = None
    if args[:1] == ["--views"]:
        folder = Path(args[1])
        folder.mkdir(parents=True, exist_ok=True)
        args = args[2:]
    info = OUT / "models.json"
    meta = json.loads(info.read_text(encoding="utf-8")) if info.exists() else {}
    for name in args or MODELS:
        if folder:
            views(name, MODELS[name], folder)
        else:
            build(name, MODELS[name], meta)
            info.write_text(json.dumps(meta, indent=1) + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
