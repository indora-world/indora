# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Fits the two rider models for the bike: skin weights at the hips, an athletic build.

Automatic rigging ties the belly and the waist to the thighs, up to 20 cm above the
hip joint. Standing that goes unnoticed; on a bike, with the thighs raised, it drags
the belly in and pinches the waist. Here the thighs end at the crease of the hip, as
on a body: high and sharp in front, low and soft behind (the seat stretches over the
saddle). This part may be run again on the same file.

--build also shapes the body like a trained rider's: broader shoulders, narrower waist,
toned thighs, calves and arms. Only once, so always from the generated model:

  python -I tools/fit_riders.py --build assets-src/meshy/rider/rider_rigged_fingers.glb game/assets/rider/rider.glb
  python -I tools/fit_riders.py game/assets/actors/rider_woman.glb      (after tools/blender_actors.py)
"""
import json
import struct
import sys


def smooth(a: float, b: float, x: float) -> float:
    t = min(max((x - a) / (b - a), 0.0), 1.0)
    return t * t * (3.0 - 2.0 * t)


def mix(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def thigh_share(up: float, front: float, out: float) -> float:
    """How much a point belongs to the thigh: metres above, in front of and outwards of the hip joint."""
    f = smooth(-0.09, 0.09, front)                       # 0 = seat, 1 = belly
    top = mix(0.05, 0.025, f)
    bottom = mix(-0.15, -0.065, f)
    return 1.0 - smooth(bottom, top, up)


def bump(t: float, peak: float, wide: float) -> float:
    return max(0.0, 1.0 - ((t - peak) / wide) ** 2) ** 2


# Muscles: bone, next bone, where along it (0..1), how wide, how much fuller, and
# which side bulges more (+1 front, -1 back, 0 all round). The legs stay modest:
# a strong calf bias on top of the scanned calves read as a balloon behind the knee.
MUSCLES = [
    ("UpLeg", "Leg", 0.42, 0.55, 0.065, 0.6), ("UpLeg", "Leg", 0.80, 0.16, 0.032, 1.0),
    ("Leg", "Foot", 0.27, 0.30, 0.075, -1.0), ("Leg", "Foot", 0.78, 0.25, -0.03, 0.0),
    ("Arm", "ForeArm", 0.12, 0.34, 0.10, 0.0), ("Arm", "ForeArm", 0.58, 0.30, 0.07, 0.6),
    ("ForeArm", "Hand", 0.25, 0.32, 0.07, 0.0),
]


def build(p: list[float], have: dict, bone: dict, rest, mid: list[float], neck: float) -> list[float]:
    """The athletic shape of a point in the rest pose."""
    x, y, z = p
    trunk = sum(have.get(bone[b], 0.0) for b in ("Hips", "Spine", "Spine1", "Spine2", "LeftShoulder", "RightShoulder"))
    h = (y - mid[1]) / (neck - mid[1])                   # 0 = hip joints, 1 = neck
    waist, chest = bump(h, 0.44, 0.36), bump(h, 0.80, 0.30)
    dx, dz = x - mid[0], z - mid[2]
    q = [x + trunk * dx * (0.06 * chest - 0.11 * waist), y, z + trunk * dz * (0.04 * chest - 0.09 * waist)]
    for s in ("Left", "Right"):
        for a, b, peak, wide, much, front in MUSCLES:
            w = have.get(bone[s + a], 0.0)
            if w < 0.02:
                continue
            pa, pb = rest(s + a), rest(s + b)
            ab = [pb[i] - pa[i] for i in range(3)]
            t = sum((p[i] - pa[i]) * ab[i] for i in range(3)) / sum(c * c for c in ab)
            r = [p[i] - pa[i] - ab[i] * t for i in range(3)]
            size = sum(c * c for c in r) ** 0.5 or 1.0
            side = 1.0 + front * r[2] / size if front else 1.0
            for i in range(3):
                q[i] += r[i] * w * much * side * bump(t, peak, wide)
    return q


def main(path: str, out_path: str, shaped: bool) -> None:
    data = bytearray(open(path, "rb").read())
    n = struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20:20 + n])
    base = 20 + n + 8

    def view(index: int) -> tuple[int, int, int]:
        acc = doc["accessors"][index]
        bv = doc["bufferViews"][acc["bufferView"]]
        width = {5126: 4, 5121: 1, 5123: 2}[acc["componentType"]] * {"VEC3": 3, "VEC4": 4, "MAT4": 16}[acc["type"]]
        return base + bv.get("byteOffset", 0) + acc.get("byteOffset", 0), bv.get("byteStride", width), acc["count"]

    skin = doc["skins"][0]
    bone = {doc["nodes"][j]["name"].split(":")[-1]: k for k, j in enumerate(skin["joints"])}
    at, step, _ = view(skin["inverseBindMatrices"])

    def rest(name: str) -> list[float]:                  # joint position: inverse of (R, t) is (-R^T t)
        m = struct.unpack_from("<16f", data, at + step * bone[name])
        s2 = m[0] ** 2 + m[1] ** 2 + m[2] ** 2
        return [-(m[4 * r] * m[12] + m[4 * r + 1] * m[13] + m[4 * r + 2] * m[14]) / s2 for r in range(3)]

    left, right = rest("LeftUpLeg"), rest("RightUpLeg")
    mid = [(a + b) * 0.5 for a, b in zip(left, right)]
    half = abs(left[0] - right[0]) * 0.5
    side = 1.0 if left[0] > right[0] else -1.0
    thighs = {bone["LeftUpLeg"], bone["RightUpLeg"]}
    trunk = {bone[b] for b in ("Hips", "Spine", "Spine1", "Spine2")}
    changed = 0
    known: dict[str, list[float]] = {}

    def joint(name: str) -> list[float]:
        if name not in known:
            known[name] = rest(name)
        return known[name]

    neck = joint("Neck")[1]
    for mesh in doc["meshes"]:
        for prim in mesh["primitives"]:
            a = prim["attributes"]
            if "JOINTS_0" not in a:
                continue
            (p0, ps, count), (j0, js, _), (w0, ws, _) = view(a["POSITION"]), view(a["JOINTS_0"]), view(a["WEIGHTS_0"])
            for v in range(count):
                x, y, z = struct.unpack_from("<3f", data, p0 + v * ps)          # up +y, facing +z
                ids = struct.unpack_from("<4B", data, j0 + v * js)
                wgt = struct.unpack_from("<4f", data, w0 + v * ws)
                have = {}
                for i, w in zip(ids, wgt):
                    if w > 0.0:
                        have[i] = have.get(i, 0.0) + w
                if shaped:
                    struct.pack_into("<3f", data, p0 + v * ps, *build([x, y, z], have, bone, joint, mid, neck))
                if sum(w for i, w in have.items() if i in thighs or i in trunk) < 0.8 or not mid[1] - 0.17 < y < mid[1] + 0.30:
                    continue
                out = (x - mid[0]) * side
                t = thigh_share(y - mid[1], z - mid[2], abs(out))
                # Between the legs the skin stays on the saddle, with the pelvis.
                t *= mix(smooth(0.0, 0.05, abs(out)), 1.0, smooth(-0.09, -0.16, y - mid[1]) if y < mid[1] - 0.09 else 0.0)
                lw = smooth(-0.015, 0.015, out)
                rest_w = {i: w for i, w in have.items() if i in trunk}
                total = sum(rest_w.values())
                new = {i: w / total * (1.0 - t) for i, w in rest_w.items()} if total > 0.02 else {bone["Hips"]: 1.0 - t}
                new[bone["LeftUpLeg"]] = t * lw
                new[bone["RightUpLeg"]] = t * (1.0 - lw)
                best = sorted(((w, i) for i, w in new.items() if w > 1e-4), reverse=True)[:4]
                s = sum(w for w, _ in best)
                best += [(0.0, 0)] * (4 - len(best))
                struct.pack_into("<4B", data, j0 + v * js, *(i for _, i in best))
                struct.pack_into("<4f", data, w0 + v * ws, *(w / s for w, _ in best))
                changed += 1
    open(out_path, "wb").write(data)
    print(f"{out_path}: hip joints at {mid[1]:.3f} m, {half * 2:.3f} m apart, {changed} points attached anew")


if __name__ == "__main__":
    if sys.argv[1] == "--build":
        main(sys.argv[2], sys.argv[3], True)
    else:
        for file in sys.argv[1:]:
            main(file, file, False)
