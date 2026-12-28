# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Turns the generated people and animals (tools/meshy.py) into game models.

    blender -b --factory-startup -P tools/blender_actors.py -- [NAME ...]

Reads the rigged model with its walking and running clip from
assets-src/meshy/<name>/ and writes to game/assets/actors/:
  <name>.glb           skinned mesh + clips, origin on the ground, facing +z
  <name>_color.webp, <name>_orm.webp, <name>_normal.webp
  <name>_mask.webp     people: the jacket (its colour is grey in the colour map, so
                       that the game can dye it: kit_tint in actor.gdshader);
                       horse: mane and tail
  actors.json          ground speed of the walk and run clips, height, length

Clips: people Walk, Run; animals Walk, Gallop, and made here for the same
skeleton: Eating (grazing), Idle, Idle_2 (looks around), Idle_Headlow.

The name "rider" stands for the man on the bike: only his colour texture is made here (shave).
"""
import json
import math
import sys
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix, Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_helmet  # noqa: E402
from blender_vehicles import blur, image_of, raster_positions, read, save, to_linear, to_srgb  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets-src" / "meshy"
OUT = ROOT / "game" / "assets" / "actors"

# jacket: hue from-to (degrees), least saturation, heights from-to and largest |x|
# (as parts of the body height, in the rest pose).
ACTORS = {
    "walker_woman": dict(kind="person", jacket=(165, 205, .25, .50, .90, 1)),
    "walker_man": dict(kind="person", jacket=(5, 28, .55, .50, .87, .17)),
    "walker_senior": dict(kind="person", jacket=(325, 359, .30, .47, .87, 1)),
    # Afterwards: tools/fit_riders.py on the .glb (skin weights for the riding position).
    "rider_woman": dict(kind="person", src="rider_woman_b", fingers=True, jersey=(.50, .852, .20), tan=(.90, .74, .63), white=.62,
                        young=True, blonde=(1.75, 1.62, 1.30), shorts=(.612, 1.0, .20),
                        helmet=dict(wide=.094, ahead=.124, behind=.128, y=.002, top=1.683, front=1.584, side=1.557, back=1.530)),
    "dog_calm": dict(kind="animal"),
    "dog_yappy": dict(kind="animal"),
    "cow": dict(kind="animal", lift=0.76),
    "sheep": dict(kind="animal"),
    "horse": dict(kind="animal", mane=True),
    "deer": dict(kind="animal"),
    "stag": dict(kind="animal"),
}
FPS = 24


def load(name: str, spec: dict):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = FPS
    tail = "_fingers" if spec.get("fingers") else ""
    clips = {}
    src = spec.get("src", name)
    for file, clip in (("walking", "Walk"), ("running", "Run" if spec["kind"] == "person" else "Gallop")):
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=str(SRC / src / f"{src}_{file}{tail}.glb"))
        for o in set(bpy.data.objects) - before:
            bpy.data.objects.remove(o)
        act = next(a for a in bpy.data.actions if a.name not in clips)
        act.name = clip
        act.use_fake_user = True
        clips[clip] = act
    bpy.ops.import_scene.gltf(filepath=str(SRC / src / f"{src}_rigged{tail}.glb"))
    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    ob = max((o for o in bpy.data.objects if o.type == "MESH"), key=lambda o: len(o.data.vertices))
    for o in list(bpy.data.objects):
        if o not in (arm, ob):
            bpy.data.objects.remove(o)
    arm.animation_data_create()
    return arm, ob, clips


def play(arm, act, frame: float) -> None:
    arm.animation_data.action = act
    if act is not None:
        arm.animation_data.action_slot = act.slots[0]
    bpy.context.scene.frame_set(int(frame), subframe=frame % 1)


def rest(arm) -> None:
    arm.animation_data.action = None
    for b in arm.pose.bones:
        b.matrix_basis.identity()
    bpy.context.view_layer.update()


def skin(ob) -> np.ndarray:
    """World positions of all vertices in the current pose."""
    o = ob.evaluated_get(bpy.context.evaluated_depsgraph_get())
    me = o.to_mesh()
    co = read(me.vertices, "co", 3)
    m = np.array(o.matrix_world)
    o.to_mesh_clear()
    return co @ m[:3, :3].T + m[:3, 3]


def fcurves(act):
    return act.layers[0].strips[0].channelbag(act.slots[0]).fcurves


def ground_and_speed(arm, ob, act) -> float:
    """Puts the clip on the ground; returns the speed (m/s) the feet push back with."""
    f0, f1 = act.frame_range
    steps = 24
    frames = [f0 + (f1 - f0) * i / steps for i in range(steps + 1)]
    poses = []
    for f in frames:
        play(arm, act, f)
        poses.append(skin(ob))
    low = min(p[:, 2].min() for p in poses)
    root = next(b for b in arm.data.bones if b.parent is None)
    shift = root.matrix_local.to_3x3().inverted() @ Vector((0, 0, -low))
    path = f'pose.bones["{root.name}"].location'
    for i in range(3):
        fc = next((c for c in fcurves(act) if c.data_path == path and c.array_index == i), None)
        if fc:
            for k in fc.keyframe_points:
                k.co.y += shift[i]
                k.handle_left.y += shift[i]
                k.handle_right.y += shift[i]
    # Feet that touch the ground move backwards (towards +y) at walking speed.
    dt = (f1 - f0) / steps / FPS
    toes = [b.name for b in arm.data.bones if "Toe." in b.name]
    if toes:
        way = []
        for f in frames:
            play(arm, act, f)
            way.append([tuple(arm.pose.bones[n].matrix.translation) for n in toes])
        way = np.array(way)
        dy = np.diff(way[..., 1], axis=0) / dt
        low_half = way[:-1, :, 2] < way[..., 2].min(0) + 0.35 * np.ptp(way[..., 2], axis=0)
        return float(np.median(dy[low_half & (dy > 0)]))
    size = np.ptp(poses[0][:, 2])
    v = []
    for a, b in zip(poses, poses[1:]):
        on = (a[:, 2] < low + 0.02 * size) & (b[:, 2] < low + 0.02 * size)
        if on.sum() > 3:
            v.append(np.median((b[on, 1] - a[on, 1]) / dt))
    return float(np.median(v))


# --- Clips made here --------------------------------------------------------------

def turn(arm, name: str, pitch=0.0, yaw=0.0, roll=0.0) -> None:
    """Turns a bone about the animal's own axes (degrees; pitch > 0 = nose down)."""
    pb = arm.pose.bones[name]
    r = (Matrix.Rotation(math.radians(yaw), 4, "Z") @ Matrix.Rotation(math.radians(roll), 4, "Y")
         @ Matrix.Rotation(math.radians(pitch), 4, "X"))
    h = Matrix.Translation(pb.matrix.translation)
    pb.matrix = h @ r @ h.inverted() @ pb.matrix
    bpy.context.view_layer.update()


def neck_chain(arm) -> list[str]:
    out, b = [], arm.data.bones["head"].parent
    while b is not None and b.name.startswith("neck"):
        out.insert(0, b.name)
        b = b.parent
    return out


def chain(arm, start: str) -> list[str]:
    return [b.name for b in arm.data.bones if b.name.startswith(start)]


def bend_neck(arm, neck: list[str], total: float, head: float, yaw=0.0, reach=0.0) -> None:
    """Most of the bend sits at the base of the neck, the rest along it. reach: how
    much longer the neck gets (grazing animals stretch it), spread over all joints."""
    for i, n in enumerate(neck):
        part = 0.62 if i == 0 else 0.38 / max(len(neck) - 1, 1)
        turn(arm, n, pitch=total * (part if len(neck) > 1 else 1.0), yaw=yaw / (len(neck) + 1))
    turn(arm, "head", pitch=head, yaw=yaw / (len(neck) + 1))
    if reach:
        pb = arm.pose.bones
        along = (pb["head"].matrix.translation - pb[neck[0]].matrix.translation).normalized()
        for n in neck + ["head"]:
            pb[n].matrix = Matrix.Translation(along * reach / (len(neck) + 1)) @ pb[n].matrix
            bpy.context.view_layer.update()


def below(a, b) -> float:
    """How far the line from a to b points down (degrees, 90 = straight down)."""
    return math.degrees(math.atan2(a[2] - b[2], math.hypot(a[0] - b[0], a[1] - b[1])) if b[1] <= a[1]
                        else math.pi - math.atan2(a[2] - b[2], math.hypot(a[0] - b[0], a[1] - b[1])))


def make_idles(arm, ob, clips: dict, stretch: bool) -> None:
    neck = neck_chain(arm)
    tail = chain(arm, "tail")
    ears = [n for n in ("ear.L", "ear.R") if n in arm.data.bones]
    rest(arm)
    co = skin(ob)
    nose = int(np.argmin(co[:, 1]))             # the foremost point of the body
    high = co[nose, 2]

    def lowered(neck_down: float, face_down: float) -> tuple[float, float, float]:
        """Neck and head pitch for these directions, and the nose height then."""
        total, head = 0.0, 0.0
        for _ in range(5):
            rest(arm)
            bend_neck(arm, neck, total, head)
            pb = arm.pose.bones
            base, skull = pb[neck[0]].matrix.translation.copy(), pb["head"].matrix.translation.copy()
            tip = skin(ob)[nose]
            d = neck_down - below(base, skull)
            total += d
            head += face_down - below(skull, tip) - d
        rest(arm)
        bend_neck(arm, neck, total, head)
        return total, head, skin(ob)[nose, 2]

    for down in range(40, 76, 5):
        graze, graze_head, at = lowered(down, 76)
        if at < high * 0.06:
            break
    reach = 0.0
    if stretch and at > high * 0.08:
        reach = min((at - high * 0.08) / math.sin(math.radians(down)), high * 0.34)
    calm, calm_head, _ = lowered(12, 52)
    print("graze", down, round(graze), round(graze_head), "nose at", round(float(at), 2), "stretch", round(float(reach), 2))
    poses = {
        # name: (seconds, neck pitch, head pitch, side to side, its cycles, nibbling)
        "Eating": (6.0, graze, graze_head, 9.0, 1, 2.5),
        "Idle": (5.0, 0.0, 0.0, 7.0, 1, 0.8),
        "Idle_2": (7.0, -4.0, 2.0, 46.0, 1, 0.6),
        "Idle_Headlow": (6.0, calm, calm_head, 6.0, 1, 0.8),
    }
    for clip, (secs, pitch, head, side, cycles, nibble) in poses.items():
        act = bpy.data.actions.new(clip)
        act.use_fake_user = True
        frames = int(secs * FPS)
        moved = neck + ["head"] + tail + ears
        rest(arm)
        arm.animation_data.action = act
        for f in range(0, frames + 1, 4):
            t = f / frames * math.tau
            for n in moved:
                arm.pose.bones[n].matrix_basis.identity()
            bpy.context.view_layer.update()
            # Looks left, waits, looks right: a flattened sine.
            sway = math.tanh(1.6 * math.sin(t * cycles)) / math.tanh(1.6)
            bend_neck(arm, neck, pitch + 1.2 * math.sin(2 * t), head + nibble * math.sin(9 * t) + nibble * math.sin(5 * t), side * sway,
                      reach if clip == "Eating" else 0.0)
            for i, n in enumerate(tail):
                turn(arm, n, yaw=(5 + 3 * i) * math.sin(3 * t - i * 0.5) / max(len(tail) * 0.4, 1))
            for i, n in enumerate(ears):
                flick = max(0.0, math.sin(2 * t + i * 2.1)) ** 12
                turn(arm, n, yaw=(1 if i else -1) * 22 * flick)
            for n in moved:
                arm.pose.bones[n].rotation_mode = "QUATERNION"
                arm.pose.bones[n].keyframe_insert("rotation_quaternion", frame=f)
                arm.pose.bones[n].keyframe_insert("location", frame=f)
        clips[clip] = act


# --- Young faces -------------------------------------------------------------------

def is_skin(color: np.ndarray) -> np.ndarray:
    h, s = hue_sat(color)
    lum = to_linear(color) @ np.array([0.3, 0.55, 0.15])
    return ((h < 28) | (h > 345)) & (s > 0.18) & (s < 0.7) & (lum > 0.16)


def ramp(v: np.ndarray, a: float, b: float) -> np.ndarray:
    t = np.clip((v - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def fill_cheeks(ob, co: np.ndarray) -> None:
    """Takes the sculpted smile folds and the hollows out of the cheeks: the skin
    between glasses, nose, lips and jaw is relaxed until it is evenly round."""
    me = ob.data
    me.calc_loop_triangles()
    color = image_of(me, "Base Color")
    uv = read(me.uv_layers.active.data, "uv", 2)
    loop_v = read(me.loops, "vertex_index", 1, np.int32).ravel()
    n = color.shape[0]
    at = np.zeros((len(co), 2))
    at[loop_v] = uv
    skin_v = is_skin(color[np.clip(((1 - at[:, 1] % 1) * n).astype(int), 0, n - 1), np.clip((at[:, 0] % 1 * n).astype(int), 0, n - 1)])
    _, first, same = np.unique(np.round(co, 5), axis=0, return_index=True, return_inverse=True)
    same = same.ravel()
    p = co[first].copy()
    ok = np.ones(len(p))
    np.minimum.at(ok, same, skin_v.astype(float))
    tall = co[:, 2].max()
    x, y, z = np.abs(p[:, 0]), p[:, 1], p[:, 2] / tall
    # The mouth and the nose keep their shape.
    lips = 1 - ramp(np.hypot(x / 0.028, (p[:, 2] - 0.880 * tall) / 0.012), 1.0, 1.3)
    nose = (1 - ramp(x, 0.014, 0.022)) * ramp(z, 0.889, 0.893)
    other = p[(ok < 1) & (z > 0.84) & (z < 0.93) & (np.hypot(x / 0.032, (p[:, 2] - 0.880 * tall) / 0.016) > 1)]
    gap = np.full(len(p), 1.0)
    near = np.flatnonzero((z > 0.84) & (z < 0.92) & (y < 0))
    gap[near] = np.sqrt(((p[near, None] - other[None]) ** 2).sum(-1)).min(1)     # to strap and glasses
    w = ok * ramp(gap, 0.002, 0.010) * ramp(z, 0.846, 0.856) * (1 - ramp(z, 0.900, 0.908)) * (1 - ramp(y, -0.035, -0.015)) * (1 - lips) * (1 - nose)
    e = same[read(me.edges, "vertices", 2, np.int32)]
    e = e[e[:, 0] != e[:, 1]]
    e = e[(ok[e[:, 0]] > 0) & (ok[e[:, 1]] > 0)]      # straps and glasses do not pull
    count = np.zeros(len(p))
    np.add.at(count, e.ravel(), 1)
    tri = same[np.array([t.vertices for t in me.loop_triangles] or [[0, 0, 0]], dtype=np.int32)]

    def normals() -> np.ndarray:
        f = np.cross(p[tri[:, 1]] - p[tri[:, 0]], p[tri[:, 2]] - p[tri[:, 0]])
        out = np.zeros_like(p)
        for i in range(3):
            np.add.at(out, tri[:, i], f)
        return out / np.maximum(np.linalg.norm(out, axis=1), 1e-12)[:, None]

    start = p.copy()
    for _ in range(60):
        mean = np.zeros_like(p)
        np.add.at(mean, e[:, 0], p[e[:, 1]])
        np.add.at(mean, e[:, 1], p[e[:, 0]])
        step = np.where(count[:, None] > 0, mean / np.maximum(count, 1)[:, None] - p, 0)
        out = (step * normals()).sum(1)               # hollows fill up quickly, humps hardly go down
        p += step * (w * np.where(out > 0, 0.6, 0.12))[:, None]
        way = p - start
        far = np.linalg.norm(way, axis=1)
        p = start + way * (np.minimum(far, 0.007) / np.maximum(far, 1e-9))[:, None]
    print("cheeks: %d points, moved up to %.1f mm" % ((w > 0.05).sum(), 1000 * np.linalg.norm(p - start, axis=1).max()))
    m = np.linalg.inv(np.array(ob.matrix_world))
    q = p[same]
    me.vertices.foreach_set("co", (q @ m[:3, :3].T + m[:3, 3]).astype(np.float32).ravel())
    old = read(me.corner_normals, "vector", 3)
    new = (normals() @ m[:3, :3].T)
    new /= np.maximum(np.linalg.norm(new, axis=1), 1e-12)[:, None]
    k = ramp(w, 0.0, 0.3)[same][loop_v][:, None]
    mixed = old * (1 - k) + new[same][loop_v] * k
    mixed /= np.maximum(np.linalg.norm(mixed, axis=1), 1e-12)[:, None]
    me.update()
    me.normals_split_custom_set([tuple(v) for v in mixed])


def shape_profile(ob, co: np.ndarray) -> None:
    """Seen from the side: a chin that does not fall back from the lips, and a finer
    tip of the nose."""
    me = ob.data
    _, first, same = np.unique(np.round(co, 5), axis=0, return_index=True, return_inverse=True)
    same = same.ravel()
    p = co[first].copy()
    tall = co[:, 2].max()
    # Only the body: glasses and straps stay where they are.
    part = np.arange(len(p))
    e = same[read(me.edges, "vertices", 2, np.int32)]
    for _ in range(400):
        low = np.minimum(part[e[:, 0]], part[e[:, 1]])
        old = part.copy()
        np.minimum.at(part, e[:, 0], low)
        np.minimum.at(part, e[:, 1], low)
        part = part[part]
        if (part == old).all():
            break
    body = part == np.bincount(part).argmax()
    x, y, z = p[:, 0] - 0.001, p[:, 1], p[:, 2] * 1.700 / tall

    def hill(v: np.ndarray, at: float, wide: float) -> np.ndarray:
        return np.exp(-((v - at) / wide) ** 2)

    front = ramp(-y, 0.008, 0.040)
    chin = front * hill(x, 0, 0.024) * (0.0240 * hill(z, 1.4495, 0.0105) + 0.0040 * hill(z, 1.4605, 0.0065))
    tip = ramp(-y, 0.088, 0.096) * (1 - ramp(np.abs(x), 0.010, 0.020)) * ramp(z, 1.510, 1.516) * (1 - ramp(z, 1.538, 1.546))
    back = 0.0065 * hill(z, 1.5175, 0.0050) * tip
    q = p.copy()
    q[:, 1] += (back - chin) * body
    q[:, 2] += (0.0015 * hill(z, 1.520, 0.006) * tip - 0.16 * chin) * body
    q[:, 0] -= 0.16 * x * tip * body
    moved = np.linalg.norm(q - p, axis=1)
    print("profile: %d points, moved up to %.1f mm" % ((moved > 0.0003).sum(), 1000 * moved.max()))
    me.calc_loop_triangles()
    tri = same[np.array([t.vertices for t in me.loop_triangles], dtype=np.int32)]

    def normals(c: np.ndarray) -> np.ndarray:
        f = np.cross(c[tri[:, 1]] - c[tri[:, 0]], c[tri[:, 2]] - c[tri[:, 0]])
        out = np.zeros_like(c)
        for i in range(3):
            np.add.at(out, tri[:, i], f)
        return out / np.maximum(np.linalg.norm(out, axis=1), 1e-12)[:, None]

    m = np.linalg.inv(np.array(ob.matrix_world))
    loop_v = read(me.loops, "vertex_index", 1, np.int32).ravel()
    old = read(me.corner_normals, "vector", 3)
    turn_by = (normals(q) - normals(p)) @ m[:3, :3].T      # only the change: creases stay
    mixed = old + turn_by[same][loop_v]
    mixed /= np.maximum(np.linalg.norm(mixed, axis=1), 1e-12)[:, None]
    me.vertices.foreach_set("co", (q[same] @ m[:3, :3].T + m[:3, 3]).astype(np.float32).ravel())
    me.update()
    me.normals_split_custom_set([tuple(v) for v in mixed])


# --- Textures ---------------------------------------------------------------------

def hue_sat(c: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    mx, mn = c.max(-1), c.min(-1)
    d = np.maximum(mx - mn, 1e-5)
    r, g, b = c[..., 0], c[..., 1], c[..., 2]
    h = np.where(mx == r, (g - b) / d % 6, np.where(mx == g, (b - r) / d + 2, (r - g) / d + 4)) * 60
    return h, d / np.maximum(mx, 1e-5)


def bleed(m: np.ndarray, hit: np.ndarray) -> np.ndarray:
    """Continues a mask past the borders of the texture islands (no seam lines)."""
    h = hit.astype(np.float32)
    for _ in range(12):
        near = blur(h)
        m = np.where(h > 0.5, m, blur(m * h) / np.maximum(near, 1e-3))
        h = np.maximum(h, (near > 0.02).astype(np.float32))
    return m


def textures(name: str, spec: dict, ob, co: np.ndarray) -> float:
    color = image_of(ob.data, "Base Color")
    ref = 0.0
    if "lift" in spec:
        color = to_srgb(to_linear(color) ** spec["lift"])
    if "jacket" in spec:
        h0, h1, sat, z0, z1, x1 = spec["jacket"]
        pos, hit = raster_positions(ob.data, co, color.shape[0])
        tall = co[:, 2].max()
        h, s = hue_sat(color)
        m = hit & (h >= h0) & (h <= h1) & (s >= sat) & (pos[..., 2] > z0 * tall) & (pos[..., 2] < z1 * tall) & (np.abs(pos[..., 0]) < x1 * tall)
        m = bleed(m.astype(np.float32), hit)
        for _ in range(3):          # close the pinholes, then soften
            m = blur(m)
        m = blur(np.clip((m - 0.35) * 4, 0, 1))
        lin = to_linear(color)
        lum = lin @ np.array([0.3, 0.55, 0.15])
        ref = float(np.median(lum[m > 0.9]))
        color = to_srgb(lin * (1 - m[..., None]) + lum[..., None] * m[..., None])
        save(np.repeat(m[..., None], 3, -1), OUT / f"{name}_mask.webp", 1024, 90)
    if "tan" in spec:
        h, s = hue_sat(color)
        lin = to_linear(color)
        lum = lin @ np.array([0.3, 0.55, 0.15])
        m = ((h > 345) | (h < 42)) * np.clip((s - 0.10) * 12, 0, 1) * np.clip((0.75 - s) * 8, 0, 1) * np.clip((lum - 0.10) * 10, 0, 1)
        m = blur(m.astype(np.float32))[..., None]
        color = to_srgb(lin * (1 - m) + lin * np.array(spec["tan"]) * m)
    if "blonde" in spec:
        pos, hit = raster_positions(ob.data, co, color.shape[0])
        tall = co[:, 2].max()
        h, s = hue_sat(color)
        m = hit & (h > 27.5) & (h < 48) & (s > 0.15) & (pos[..., 2] > 0.75 * tall) & (np.abs(pos[..., 0]) < 0.07 * tall)
        m = blur(bleed(m.astype(np.float32), hit))[..., None]
        lin = to_linear(color)
        color = to_srgb(np.clip(lin * (1 - m) + lin * np.array(spec["blonde"]) * m, 0, 1))
    if "white" in spec:             # white things reflect less than all light, or the sun burns out their folds
        lin = to_linear(color)
        _, s = hue_sat(color)
        lum = lin @ np.array([0.3, 0.55, 0.15])
        m = (np.clip((0.16 - s) * 14, 0, 1) * np.clip((lum - 0.35) * 5, 0, 1))[..., None]
        deep = lin ** 1.35 * spec["white"] / 0.8
        color = to_srgb(lin * (1 - m) + deep * m)
    if "helmet" in spec:            # scraps of the old helmet on the temples become strap
        pos, hit = raster_positions(ob.data, co, color.shape[0])
        _, s = hue_sat(color)
        m = hit & (pos[..., 2] > 1.535) & (s < 0.20) & (color.mean(-1) > 0.35)
        m = np.clip(blur(blur(bleed(m.astype(np.float32), hit))) * 2, 0, 1)[..., None]
        color = color * (1 - m) + 0.13 * m
    if "jersey" in spec:
        z0, z1, x1 = spec["jersey"]
        pos, hit = raster_positions(ob.data, co, color.shape[0])
        tall = co[:, 2].max()
        _, s = hue_sat(color)
        lum = to_linear(color) @ np.array([0.3, 0.55, 0.15])
        m = hit & (s < 0.30) & (lum > 0.022) & (lum < 0.30)
        m &= (pos[..., 2] > z0 * tall) & (pos[..., 2] < z1 * tall) & (np.abs(pos[..., 0]) < x1 * tall)
        m = bleed(m.astype(np.float32), hit)
        for _ in range(3):
            m = blur(m)
        m = blur(np.clip((m - 0.35) * 4, 0, 1))
        ref = float(np.median(lum[m > 0.9]))
        save(np.repeat(m[..., None], 3, -1), OUT / f"{name}_mask.webp", 1024, 90)
    if spec.get("mane"):
        pos, hit = raster_positions(ob.data, co, color.shape[0])
        lum = to_linear(color) @ np.array([0.3, 0.55, 0.15])
        lo, hi = co.min(0), co.max(0)
        along = (pos[..., 1] - lo[1]) / (hi[1] - lo[1])     # 0 = nose, 1 = tail
        up = pos[..., 2] / hi[2]
        where = ((along > 0.86) & (up > 0.25) & (np.abs(pos[..., 0]) < 0.10)) | ((up > 0.62) & (along > 0.13) & (along < 0.50))
        m = bleed((hit & where).astype(np.float32) * np.clip((0.62 - lum) * 6, 0, 1), hit)
        for _ in range(2):
            m = blur(m)
        m = np.clip((m - 0.25) * 2.2, 0, 1)
        ref = float(np.median(lum[m > 0.9]))
        save(np.repeat(m[..., None], 3, -1), OUT / f"{name}_mask.webp", 1024, 90)
    rough, normal = image_of(ob.data, "Roughness"), image_of(ob.data, "Normal")
    if "shorts" in spec:            # bare patches on the inside of the thighs and at the seat become cloth
        z0, z1, x1 = spec["shorts"]
        pos, hit = raster_positions(ob.data, co, color.shape[0])
        h, s = hue_sat(color)
        z = pos[..., 2]
        bare = hit & (z > z0) & (z < z1) & (np.abs(pos[..., 0]) < x1) & ((h < 45) | (h > 340)) & (s > 0.12) & (color.mean(-1) > 0.07)
        m = blur(blur(bare.astype(np.float32)))            # their brownish edges too
        m = np.clip(bleed(np.where(hit & (z > z0) & (z < z1), m * 6, 0).astype(np.float32).clip(0, 1), hit), 0, 1)[..., None]
        color = color * (1 - m) + np.array([0.039, 0.039, 0.043]) * m
        rough = rough * (1 - m) + np.median(rough[hit & ~bare & (z > z0 + 0.05) & (z < z1 - 0.1) & (np.abs(pos[..., 0]) < x1)], 0) * m
        print("shorts: %.1f %% of the cloth mended" % (100 * bare.sum() / (hit & (z > z0) & (z < z1) & (np.abs(pos[..., 0]) < x1)).sum()))
    if "patch" in spec:
        for im, shell, foam in ((color, (.87, .87, .86), (.055, .055, .06)), (rough, (1, .32, 0), (1, .8, 0)), (normal, (.5, .5, 1), (.5, .5, 1))):
            blender_helmet.paint(im, spec["patch"], 2048, shell, foam)
    save(color, OUT / f"{name}_color.webp", 2048, 88)
    save(rough, OUT / f"{name}_orm.webp", 1024, 86)
    save(normal, OUT / f"{name}_normal.webp", 1024 if spec["kind"] == "animal" else 2048, 90)
    return ref


def shave() -> None:
    """The man's colour texture: no stubble around the mouth, skin less orange,
    a jersey without stains. His model
    itself comes from tools/fit_riders.py."""
    game = ROOT / "game" / "assets" / "rider"
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(SRC / "rider" / "rider_rigged_fingers.glb"))
    ob = max((o for o in bpy.data.objects if o.type == "MESH"), key=lambda o: len(o.data.vertices))
    co = skin(ob)
    co[:, 2] -= co[:, 2].min()
    color = image_of(ob.data, "Base Color")
    pos, hit = raster_positions(ob.data, co, color.shape[0])
    lin = to_linear(color)
    x, y, z = np.abs(pos[..., 0]), pos[..., 1], pos[..., 2]
    h, s = hue_sat(color)
    flesh = hit & (h > 2) & (h < 40) & (s > 0.25) & (lin.mean(-1) > 0.06)
    cheek = flesh & (y < -0.03) & (z > 1.585) & (z < 1.61) & (x > 0.025) & (x < 0.05)
    tone = np.median(lin[cheek], 0)
    lips = np.hypot(x / 0.0265, (z - 1.567) / 0.0088)
    w = ramp(z, 1.515, 1.525) * (1 - ramp(z, 1.588, 1.594)) * (1 - ramp(y, -0.03, 0.0)) * ramp(lips, 0.95, 1.2)
    w = blur(np.where(flesh | (hit & (x < 0.042) & (z > 1.54)), w, 0).astype(np.float32))[..., None]
    grain = (lin / tone).mean(-1, keepdims=True).clip(0.6, 1.2) ** 0.3
    lin = lin * (1 - 0.85 * w) + tone * grain * 0.85 * w
    m = blur(flesh.astype(np.float32))[..., None]
    lin = lin * (1 - m) + lin * np.array([0.90, 1.02, 1.28]) * m
    # The jersey: one even, neutral grey. The shader leaves coloured accents undyed, and
    # the bluish cloth was taken for one in places (looked like rust on an amber jersey).
    im = bpy.data.images.load(str(game / "rider_kit_mask.png"))
    k = np.empty(im.size[0] * im.size[1] * 4, np.float32)
    im.pixels.foreach_get(k)
    k = k.reshape(im.size[1], im.size[0], 4)[::-1, :, :1]
    # The helmet does not take the colour of the jersey.
    small = pos.shape[0] // k.shape[0]
    head = bleed((z[::small, ::small] > 1.54).astype(np.float32), hit[::small, ::small])[..., None] > 0.5
    k = k * ~head
    flat = np.ones((*k.shape[:2], 4), np.float32)
    flat[..., :3] = k
    im.pixels.foreach_set(flat[::-1].ravel())
    im.file_format = "PNG"
    im.filepath_raw = str(game / "rider_kit_mask.png")
    im.save()
    k = np.repeat(np.repeat(k, color.shape[0] // k.shape[0], 0), color.shape[1] // k.shape[1], 1)
    lum = (lin @ np.array([0.3, 0.55, 0.15]))[..., None]
    even = float(np.median(lum[k > 0.9]))
    k = k * (lin[..., :1] < lin[..., 2:] * 1.3)          # not the orange piping
    lin = lin * (1 - k) + lum * (even / np.maximum(lum, 0.004)) ** 0.6 * k
    print("jersey", round(even, 4))
    out = np.ones((*color.shape[:2], 4), np.float32)
    out[..., :3] = to_srgb(np.clip(lin, 0, 1))
    im = bpy.data.images.new("rider", color.shape[1], color.shape[0])
    im.pixels.foreach_set(out[::-1].ravel())
    im.file_format = "JPEG"
    im.filepath_raw = str(game / "rider_Image_0.jpg")
    im.save(quality=92)
    print("OK shaved", tone.round(3))


def build(name: str, spec: dict, meta: dict) -> None:
    arm, ob, clips = load(name, spec)
    rest(arm)
    co = skin(ob)
    # Feet on the ground, centred (applied to the rest pose of mesh and skeleton).
    move = Matrix.Translation((0, 0, -co[:, 2].min()))
    arm.matrix_world = move @ arm.matrix_world
    bpy.context.view_layer.update()
    ob.parent = None if ob.parent is None else ob.parent
    bpy.ops.object.select_all(action="DESELECT")
    for o in (arm, ob):
        o.select_set(True)
    bpy.context.view_layer.objects.active = arm
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    rest(arm)
    co = skin(ob)
    OUT.mkdir(parents=True, exist_ok=True)
    if spec.get("young"):
        fill_cheeks(ob, co)
        co = skin(ob)
        shape_profile(ob, co)
        co = skin(ob)
    if "helmet" in spec:
        spec["patch"] = blender_helmet.replace(ob, co, spec["helmet"], 2048)
        co = skin(ob)
    ref = textures(name, spec, ob, co)
    info = dict(height=round(float(np.ptp(co[:, 2])), 3), length=round(float(np.ptp(co[:, 1])), 3), jacket_lum=round(ref, 4))
    for clip in list(clips):
        info[clip.lower() + "_speed"] = round(ground_and_speed(arm, ob, clips[clip]), 3)
    if spec["kind"] == "animal":
        make_idles(arm, ob, clips, not name.startswith("dog"))
    rest(arm)
    for m in ob.material_slots:
        m.material = None
    ob.data.materials.clear()
    ob.name = "Figure"
    arm.name = "Rig"
    bpy.ops.export_scene.gltf(filepath=str(OUT / f"{name}.glb"), export_format="GLB", export_materials="NONE",
                              export_tangents=True, export_yup=True, export_animations=True, export_animation_mode="ACTIONS",
                              export_force_sampling=True, export_optimize_animation_size=True, export_frame_range=False,
                              export_anim_single_armature=True)
    meta[name] = info
    print("OK", name, neck_chain(arm) if spec["kind"] == "animal" else "", info, [(a.name, tuple(round(v, 1) for v in a.frame_range)) for a in clips.values()])


def main() -> None:
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    f = OUT / "actors.json"
    meta = json.loads(f.read_text(encoding="utf-8")) if f.exists() else {}
    if "rider" in args:
        args.remove("rider")
        shave()
        if not args:
            return
    for name in args or ACTORS:
        build(name, ACTORS[name], meta)
        f.write_text(json.dumps(meta, indent=1) + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
