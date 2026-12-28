# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Prepares the two rider models for the clothes that actor.gdshader draws on them.

  python3 tools/make_rider_masks.py

First closes holes, splits long edges under the clothes and smooths the bone weights
there. All of that leaves a model alone that has been through it.

Then bakes a mask of the painted skin (head and fingers), so that the skin tone can be
changed there, and prints the mean linear luminance under it: `skin_ref_lum` in
rider_avatar.gd. Arms, legs, jersey and shorts need no mask: rider_garments.py
measures where the hems are. Everything per vertex goes into both GLBs as UV channels,
so run this again after replacing a rider model:

  TEXCOORD_1  rest position x, y         UV2
  TEXCOORD_2  rest position z, collar    CUSTOM0.xy
  TEXCOORD_3  helmet shell, vertex id    CUSTOM0.zw  (id: the place in *_lift.png)
  TEXCOORD_4  torso u, v                 CUSTOM1.xy
  TEXCOORD_5  arm u, v                   CUSTOM1.zw
  TEXCOORD_6  leg u, v                   CUSTOM2.xy
  TEXCOORD_7  front, 0                   CUSTOM2.zw

The numbers it prints at the end belong into RiderAvatar.FIT.
"""
import collections
import json
import struct
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

import rider_garments

ROOT = Path(__file__).resolve().parent.parent
RIDERS = [
    dict(name="man", glb=ROOT / "game/assets/rider/rider.glb",
         tex=ROOT / "game/assets/rider/rider_Image_0.jpg",
         skin=ROOT / "game/assets/rider/rider_skin_mask.png",
         lift=ROOT / "game/assets/rider/rider_lift.png"),
    dict(name="woman", glb=ROOT / "game/assets/actors/rider_woman.glb",
         tex=ROOT / "game/assets/actors/rider_woman_color.webp",
         skin=ROOT / "game/assets/actors/rider_woman_skin_mask.png",
         lift=ROOT / "game/assets/actors/rider_woman_lift.png"),
]

ROUGH = 6.0          # weights smoother than this are left alone


def load_glb(path):
    data = path.read_bytes()
    off = 12
    raw = None
    buf = None
    while off < len(data):
        length, kind = struct.unpack("<II", data[off:off + 8])
        off += 8
        chunk = data[off:off + length]
        off += length
        if kind == 0x4E4F534A:
            raw = json.loads(chunk)
        elif kind == 0x004E4942:
            buf = chunk
    return raw, buf


def accessor(raw, buf, index):
    a = raw["accessors"][index]
    bv = raw["bufferViews"][a["bufferView"]]
    dtype = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16,
             5125: np.uint32, 5126: np.float32}[a["componentType"]]
    width = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[a["type"]]
    start = bv.get("byteOffset", 0) + a.get("byteOffset", 0)
    stride = bv.get("byteStride", 0)
    item = np.dtype(dtype).itemsize * width
    if stride and stride != item:
        arr = np.ndarray((a["count"], width), dtype=dtype, buffer=buf, offset=start, strides=(stride, item))
    else:
        arr = np.frombuffer(buf, dtype=dtype, count=a["count"] * width, offset=start).reshape(a["count"], width)
    return arr[:, 0] if width == 1 else arr


def polygon_mask(size, uv, tris, keep):
    out = Image.new("L", (size, size), 0)
    draw = ImageDraw.Draw(out)
    for t in np.nonzero(keep)[0]:
        draw.polygon([(float(u) * size, float(v) * size) for u, v in uv[t]], fill=255)
    return np.array(out) > 128


def clean(mask):
    img = Image.fromarray(mask.astype(np.uint8) * 255)
    img = img.filter(ImageFilter.MinFilter(5)).filter(ImageFilter.MaxFilter(5))   # remove specks
    img = img.filter(ImageFilter.MaxFilter(7)).filter(ImageFilter.MinFilter(7))   # close pinholes
    img = img.filter(ImageFilter.GaussianBlur(1.0))
    return img


def linear_lum(rgb):
    lin = np.where(rgb <= 0.04045, rgb / 12.92, ((rgb + 0.055) / 1.055) ** 2.4)
    return lin @ np.array([0.3, 0.55, 0.15])


def reference(rgb, mask):
    lum = linear_lum(rgb)
    return float(lum[mask > 0.5].mean())


def write_glb(path, raw, buf):
    """Writes JSON and BIN chunks back, aligned to 4 bytes."""
    while len(buf) % 4:
        buf.append(0)
    raw["buffers"][0]["byteLength"] = len(buf)
    js = json.dumps(raw, separators=(",", ":")).encode("utf-8")
    js += b" " * ((4 - len(js) % 4) % 4)
    total = 12 + 8 + len(js) + 8 + len(buf)
    with open(path, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, total))
        f.write(struct.pack("<I4s", len(js), b"JSON"))
        f.write(js)
        f.write(struct.pack("<I4s", len(buf), b"BIN\x00"))
        f.write(buf)


def sample_image(arr, uv):
    """Bilinear sample of a 2D or 3D image at atlas UVs (texel centres at +0.5)."""
    h, w = arr.shape[:2]
    x = np.clip(uv[:, 0] * w - 0.5, 0.0, w - 1.0)
    y = np.clip(uv[:, 1] * h - 0.5, 0.0, h - 1.0)
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    x1 = np.minimum(x0 + 1, w - 1)
    y1 = np.minimum(y0 + 1, h - 1)
    fx = (x - x0).astype(np.float32)
    fy = (y - y0).astype(np.float32)
    if arr.ndim == 3:
        fx = fx[:, None]
        fy = fy[:, None]
    return ((arr[y0, x0] * (1.0 - fx) + arr[y0, x1] * fx) * (1.0 - fy)
            + (arr[y1, x0] * (1.0 - fx) + arr[y1, x1] * fx) * fy)


def replace(path, raw, buf, arrays):
    """Writes the model with new contents, of any length, for some accessors."""
    parts = {}
    for index, data in arrays.items():
        acc = raw["accessors"][index]
        dtype = {5121: "u1", 5123: "<u2", 5125: "<u4", 5126: "<f4"}[acc["componentType"]]
        if acc["bufferView"] in parts or acc.get("byteOffset", 0) or sum(x.get("bufferView") == acc["bufferView"] for x in raw["accessors"]) > 1:
            raise ValueError("unexpected layout of the model")
        parts[acc["bufferView"]] = data.astype(dtype).tobytes()
        raw["bufferViews"][acc["bufferView"]].pop("byteStride", None)
        acc["count"] = len(data)
        if "min" in acc:
            acc.update(min=data.astype("<f4").min(0).tolist(), max=data.astype("<f4").max(0).tolist())
    out = bytearray()
    for k, bv in enumerate(raw["bufferViews"]):
        old = bv.get("byteOffset", 0)
        part = parts.get(k, buf[old:old + bv["byteLength"]])
        out += b"\0" * (-len(out) % 4)
        bv.update(byteOffset=len(out), byteLength=len(part))
        out += part
    write_glb(path, raw, out)


def close_holes(path, below):
    """Fills small holes of the mesh lower than `below` (hers has one in the shorts)."""
    raw, buf = load_glb(path)
    prim = raw["meshes"][0]["primitives"][0]
    pos = accessor(raw, buf, prim["attributes"]["POSITION"])
    idx = accessor(raw, buf, prim["indices"]).astype(np.int64).reshape(-1, 3)
    _, first, inv = np.unique(np.round(pos, 5), axis=0, return_index=True, return_inverse=True)
    f = inv.reshape(-1)[idx]
    ways = collections.Counter((t[k], t[(k + 1) % 3]) for t in f.tolist() for k in range(3))
    need = {}                                                  # the missing sides of the open edges
    for (a, b), count in ways.items():
        if count > ways[b, a] and max(pos[first[a], 1], pos[first[b], 1]) < below:
            need.setdefault(b, []).extend([a] * (count - ways[b, a]))
    add = []
    for size in (3, 4, 5, 6):                                  # smallest holes first
        for start in list(need):
            rounds = [[start]]
            for _ in range(size - 1):
                rounds = [r + [v] for r in rounds for v in set(need.get(r[-1], ())) if v not in r]
            loop = next((r for r in rounds if start in need.get(r[-1], ())), None)
            if loop:
                for a, b in zip(loop, loop[1:] + loop[:1]):
                    need[a].remove(b)
                add += [(loop[0], loop[k], loop[k + 1]) for k in range(1, size - 1)]
    if not add:
        return
    idx = np.concatenate((idx, first[np.array(add)]))
    replace(path, raw, buf, {prim["indices"]: idx.reshape(-1)})
    print("%s: closed holes with %d triangles" % (path.name, len(add)))


def join_normals(path):
    """Copies of a vertex get one normal: cloth moves along it and would tear open there."""
    raw, buf = load_glb(path)
    prim = raw["meshes"][0]["primitives"][0]
    pos = accessor(raw, buf, prim["attributes"]["POSITION"]).astype(float)
    acc = raw["accessors"][prim["attributes"]["NORMAL"]]
    nrm = accessor(raw, buf, prim["attributes"]["NORMAL"]).astype(float)
    f = accessor(raw, buf, prim["indices"]).astype(np.int64).reshape(-1, 3)
    _, first, inv = np.unique(np.round(pos, 5), axis=0, return_index=True, return_inverse=True)
    inv = inv.reshape(-1)
    torn = np.bincount(inv, (nrm * nrm[first][inv]).sum(1) < 0.9998) > 0
    if not torn.any():
        return
    face = np.cross(pos[f[:, 1]] - pos[f[:, 0]], pos[f[:, 2]] - pos[f[:, 0]])
    mean = np.stack([np.bincount(inv[f].ravel(), np.repeat(face[:, k], 3), len(first)) for k in range(3)], 1)
    mean /= np.maximum(np.linalg.norm(mean, axis=1, keepdims=True), 1e-12)
    fix = torn[inv]
    nrm[fix] = mean[inv[fix]]
    bv = raw["bufferViews"][acc["bufferView"]]
    if acc["componentType"] != 5126 or bv.get("byteStride", 12) != 12:
        raise ValueError("unexpected normals")
    data, off = nrm.astype("<f4").tobytes(), bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    out = bytearray(buf)
    out[off:off + len(data)] = data
    write_glb(path, raw, out)
    print("%s: joined %d normals" % (path.name, fix.sum()))


def bendable(raw, buf, p, full):
    """1 on the body and on upper arms and legs, fading out towards knees, elbows and neck."""
    at = joints(raw, buf)
    names = [raw["nodes"][j]["name"].split(":")[-1] for j in raw["skins"][0]["joints"]]
    keep = np.full(len(p), 1.0)
    for up, low in (("LeftArm", "LeftForeArm"), ("RightArm", "RightForeArm"), ("LeftUpLeg", "LeftLeg"), ("RightUpLeg", "RightLeg")):
        axis = (at[up] - at[low]) / np.linalg.norm(at[up] - at[low])
        above = (p - at[low]) @ axis
        near = np.linalg.norm(p - at[low] - np.maximum(above, -1.0)[:, None] * axis, axis=1) < 0.16
        keep = np.where(near & (above < 0.13), np.clip((above - 0.05) / 0.08, 0.0, 1.0), keep)
    keep *= np.clip((at["Neck"][1] + 0.06 - p[:, 1]) / 0.06, 0.0, 1.0)
    ends = [i for i, x in enumerate(names) if any(w in x.lower() for w in ("hand", "foot", "toe", "head"))]
    keep[full[:, ends].sum(1) > 0.02] = 0.0
    return keep


def full_weights(raw, bone, weight):
    full = np.zeros((len(bone), len(raw["skins"][0]["joints"])))
    for k in range(4):
        np.add.at(full, (np.arange(len(bone)), bone[:, k]), weight[:, k])
    return full


def four_weights(full):
    """The four strongest bones. Less the fifth, so that none of them jumps in or out."""
    best = np.argsort(-full, axis=1)[:, :5]
    top = np.take_along_axis(full, best, 1)
    top = top[:, :4] - top[:, 4:]
    return best[:, :4], top / top.sum(1, keepdims=True)


def refine(spec, longest=0.016):
    """Splits long edges under the clothes, along the curve that the normals describe.

    Bent over the bike the coarse body had corners at hips and back, and so had every
    line on it. The new points get their folds in the wind from their neighbours."""
    path = spec["glb"]
    added = 0
    for _ in range(4):
        raw, buf = load_glb(path)
        prim = raw["meshes"][0]["primitives"][0]
        a = prim["attributes"]
        data = {k: accessor(raw, buf, i).astype(float) for k, i in a.items()}
        f = accessor(raw, buf, prim["indices"]).astype(np.int64).reshape(-1, 3)
        pos = data["POSITION"]
        _, first, inv = np.unique(np.round(pos, 5), axis=0, return_index=True, return_inverse=True)
        inv = inv.reshape(-1)
        full = full_weights(raw, data["JOINTS_0"].astype(np.int64), data["WEIGHTS_0"])
        soft = bendable(raw, buf, pos[first], full[first])[inv]
        sides = np.stack([f[:, [0, 1]], f[:, [1, 2]], f[:, [2, 0]]], 1)              # triangle, side, end
        split = (np.linalg.norm(pos[sides[..., 0]] - pos[sides[..., 1]], axis=2) > longest) & (soft[sides].min(2) > 0.0)
        if split.sum() < 0.02 * (soft[f].min(1) > 0.0).sum():
            break
        ends, which = np.unique(np.sort(sides[split], 1), axis=0, return_inverse=True)
        mid = np.full(split.shape, -1, np.int64)
        mid[split] = which.reshape(-1) + len(pos)
        i, j = ends.T
        new = {k: (v[i] + v[j]) / 2 for k, v in data.items()}
        ni, nj = data["NORMAL"][first[inv[i]]], data["NORMAL"][first[inv[j]]]
        along = pos[j] - pos[i]
        new["POSITION"] -= ((along * ni).sum(1)[:, None] * ni - (along * nj).sum(1)[:, None] * nj) / 8
        unit = ni + nj
        new["NORMAL"] = unit / np.linalg.norm(unit, axis=1, keepdims=True)
        if "TANGENT" in new:
            new["TANGENT"][:, :3] /= np.maximum(np.linalg.norm(new["TANGENT"][:, :3], axis=1, keepdims=True), 1e-9)
            new["TANGENT"][:, 3] = data["TANGENT"][i, 3]
        new["JOINTS_0"], new["WEIGHTS_0"] = four_weights((full[i] + full[j]) / 2)
        tris = []
        for t, m in zip(f.tolist(), mid.tolist()):
            count = sum(x >= 0 for x in m)
            if count == 0:
                tris.append(t)
            elif count == 3:
                tris += [[t[0], m[0], m[2]], [m[0], t[1], m[1]], [m[2], m[1], t[2]], m]
            else:
                k = next(k for k in range(3) if m[k] >= 0 and m[k - 1] < 0) if count == 1 else next(k for k in range(3) if m[k] < 0)
                if count == 1:                                      # side k: from the middle to the far corner
                    tris += [[t[k], m[k], t[k - 1]], [m[k], t[(k + 1) % 3], t[k - 1]]]
                else:                                               # side k stays whole
                    a0, a1, far, m1, m2 = t[k], t[(k + 1) % 3], t[k - 1], m[(k + 1) % 3], m[k - 1]
                    tris.append([m1, far, m2])
                    flat = np.linalg.norm(pos[a0] - new["POSITION"][m1 - len(pos)]) < np.linalg.norm(pos[a1] - new["POSITION"][m2 - len(pos)])
                    tris += [[a0, a1, m1], [a0, m1, m2]] if flat else [[a0, a1, m2], [a1, m1, m2]]
        arrays = {a[k]: np.concatenate((data[k], new[k])) for k in a}
        arrays[prim["indices"]] = np.array(tris).reshape(-1)
        lift = np.array(Image.open(spec["lift"]))
        frames = lift.reshape(16, -1)[:, :len(pos)].astype(float)
        frames = np.concatenate((frames, (frames[:, i] + frames[:, j]) / 2), 1)
        frames = np.pad(frames, ((0, 0), (0, -frames.shape[1] % 128)), constant_values=128)
        replace(path, raw, buf, arrays)
        Image.fromarray(np.round(frames).astype(np.uint8).reshape(-1, 128)).save(spec["lift"], optimize=True)
        added += len(ends)
    if added:
        print("%s: %d new points, now %d triangles" % (path.name, added, len(tris)))


def smooth_weights(path, reach=0.085):
    """Neighbours on the body and the upper arms and legs follow the bones alike.

    The models came with weights that jump from vertex to vertex. Bent over the bike, the
    cloth between them sheared, and every straight line on it turned into a zigzag."""
    raw, buf = load_glb(path)
    a = raw["meshes"][0]["primitives"][0]["attributes"]
    pos = accessor(raw, buf, a["POSITION"]).astype(float)
    f = accessor(raw, buf, raw["meshes"][0]["primitives"][0]["indices"]).astype(np.int64).reshape(-1, 3)
    _, first, inv = np.unique(np.round(pos, 5), axis=0, return_index=True, return_inverse=True)
    inv = inv.reshape(-1)
    p, n = pos[first], len(first)
    full = full_weights(raw, accessor(raw, buf, a["JOINTS_0"]).astype(np.int64)[first], accessor(raw, buf, a["WEIGHTS_0"]).astype(float)[first])
    e = np.unique(np.sort(np.concatenate([inv[f][:, [0, 1]], inv[f][:, [1, 2]], inv[f][:, [2, 0]]]), 1), axis=0)
    e = e[e[:, 0] != e[:, 1]]
    length = np.maximum(np.linalg.norm(p[e[:, 0]] - p[e[:, 1]], axis=1), 0.004)
    # Heat flow over the surface: as far as `reach`, however dense the mesh is.
    area = np.bincount(inv[f].ravel(), np.repeat(np.linalg.norm(np.cross(pos[f[:, 1]] - pos[f[:, 0]], pos[f[:, 2]] - pos[f[:, 0]]), axis=1) / 6, 3), n)
    pull = np.full(len(e), 0.577)                               # cotangent weight of even triangles
    area = np.maximum(area, 1e-6)
    keep = bendable(raw, buf, p, full)
    busy = keep > 0.5

    def flow(value):
        d = (value[e[:, 1]] - value[e[:, 0]]) * pull[:, None]
        out = np.zeros_like(value)
        np.add.at(out, e[:, 0], d)
        np.add.at(out, e[:, 1], -d)
        return out / area[:, None]

    def bend(value):
        """Mean change of the weights per metre from an edge to the next."""
        d = np.abs(value[e[:, 1]] - value[e[:, 0]]).sum(1) / length
        return d[busy[e].all(1)].std()

    rough = bend(full)
    if rough < ROUGH:
        print("%s: bone weights are smooth, %.2f" % (path.name, rough))
        return
    degree = np.bincount(e.ravel(), np.repeat(pull, 2), n) / area
    step = 0.9 / degree                                         # largest stable step, per vertex
    even = np.median(step[busy])
    step = np.minimum(step, even)
    for _ in range(int(np.ceil(reach ** 2 / 4 / even))):
        full += (keep * step)[:, None] * flow(full)
    best, top = four_weights(full)
    replace(path, raw, buf, {a["JOINTS_0"]: best[inv], a["WEIGHTS_0"]: top[inv]})
    print("%s: smoothed bone weights, %.2f -> %.2f" % (path.name, rough, bend(full_weights(raw, best, top))))


def joints(raw, buf):
    """Rest position of every joint, from the inverse bind matrices."""
    skin = raw["skins"][0]
    inv = accessor(raw, buf, skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1)
    names = [raw["nodes"][j]["name"].split(":")[-1] for j in skin["joints"]]
    return {n: np.linalg.inv(m.astype(float))[:3, 3] for n, m in zip(names, inv)}


def shared(pos, value):
    """One value for all copies of a vertex: a seam in the atlas must not open."""
    _, inv = np.unique(np.round(pos, 5), axis=0, return_inverse=True)
    inv = inv.reshape(-1)
    return (np.bincount(inv, value) / np.bincount(inv))[inv].astype(np.float32)


def add_vertex_data(spec, helmet_mask, cut):
    """Adds the channels listed at the top as float UVs."""
    raw, buf = load_glb(spec["glb"])
    out = bytearray(buf)
    for mesh in raw["meshes"]:
        for prim in mesh["primitives"]:
            a = prim["attributes"]
            if "JOINTS_0" not in a or "TEXCOORD_0" not in a:
                continue
            pos = accessor(raw, buf, a["POSITION"]).astype(np.float32)
            if len(helmet_mask) != len(pos):
                continue
            zero = np.zeros(len(pos))
            pairs = [(pos[:, 0], pos[:, 1]), (pos[:, 2], cut["collar"]), (shared(pos, helmet_mask), np.arange(len(pos))),
                     (cut["torso_u"], cut["torso_v"]), (cut["arm_u"], cut["arm_v"]), (cut["leg_u"], cut["leg_v"]),
                     (cut["front"], zero)]
            channels = [np.column_stack(p).astype(np.float32) for p in pairs]
            names = ["TEXCOORD_%d" % (k + 1) for k in range(7)]
            for name, data in zip(names, channels):
                raw_bytes = data.astype("<f4").tobytes()
                if a.get(name) is not None:
                    acc = raw["accessors"][a[name]]
                    bv = raw["bufferViews"][acc["bufferView"]]
                    if (acc["componentType"] != 5126 or acc["type"] != "VEC2"
                            or acc["count"] != len(data) or bv.get("byteStride", 8) != 8):
                        raise ValueError("unexpected existing rider vertex channel")
                    off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
                    out[off:off + len(raw_bytes)] = raw_bytes
                    continue
                while len(out) % 4:
                    out.append(0)
                off = len(out)
                out.extend(raw_bytes)
                raw["bufferViews"].append(dict(buffer=0, byteOffset=off, byteLength=len(raw_bytes)))
                raw["accessors"].append(dict(bufferView=len(raw["bufferViews"]) - 1, componentType=5126,
                                             count=int(len(data)), type="VEC2"))
                a[name] = len(raw["accessors"]) - 1
    write_glb(spec["glb"], raw, out)
    print("%s vertex data -> %s" % (spec["name"], spec["glb"].relative_to(ROOT)))


def make(spec):
    close_holes(spec["glb"], 0.95)
    join_normals(spec["glb"])
    refine(spec)
    smooth_weights(spec["glb"])
    raw, buf = load_glb(spec["glb"])
    prim = raw["meshes"][0]["primitives"][0]
    pos = accessor(raw, buf, prim["attributes"]["POSITION"])
    uv = accessor(raw, buf, prim["attributes"]["TEXCOORD_0"])
    idx = accessor(raw, buf, prim["indices"]).astype(np.int64).reshape(-1, 3)
    puv = uv[idx]
    cent = pos[idx].mean(axis=1)
    tall = float(pos[:, 1].max())
    scale = tall / 1.78

    # Skin covers the head, arms and legs (never the jersey or shoes).
    skin_keep = ((cent[:, 1] > 1.15 * scale) | (cent[:, 1] < 0.52 * scale)
                 | ((np.abs(cent[:, 0]) > 0.20 * scale) & (cent[:, 1] < 1.45 * scale)))
    size = 1024
    skin_region = polygon_mask(size, puv, idx, skin_keep)

    im = Image.open(spec["tex"]).convert("RGB").resize((size, size), Image.BILINEAR)
    rgb = np.array(im).astype(float) / 255.0
    mx, mn = rgb.max(-1), rgb.min(-1)
    sat = (mx - mn) / np.maximum(mx, 1e-5)
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    hue = np.where(mx == r, (g - b) / np.maximum(mx - mn, 1e-5) % 6,
                   np.where(mx == g, (b - r) / np.maximum(mx - mn, 1e-5) + 2,
                            (r - g) / np.maximum(mx - mn, 1e-5) + 4)) * 60.0
    skin = (hue > 2.0) & (hue < 38.0) & (sat > 0.18) & (sat < 0.72) & (mx > 0.24)

    img = clean(skin & skin_region)
    img.save(spec["skin"])
    lin = np.where(rgb <= 0.04045, rgb / 12.92, ((rgb + 0.055) / 1.055) ** 2.4)
    tone = lin[np.array(img) > 128].mean(0)
    tone = np.where(tone <= 0.0031308, tone * 12.92, 1.055 * tone ** (1 / 2.4) - 0.055)
    print("%s skin: ref lum %.4f, mean colour (%.3f, %.3f, %.3f) -> %s" % (
        spec["name"], reference(rgb, np.array(img) / 255.0), *tone, spec["skin"].relative_to(ROOT)))
    # Helmet-shell mask per vertex: neutral bright shell in the upper head.
    jn = accessor(raw, buf, prim["attributes"]["JOINTS_0"])
    wt = accessor(raw, buf, prim["attributes"]["WEIGHTS_0"])
    bone_names = [raw["nodes"][j]["name"].split(":")[-1] for j in raw["skins"][0]["joints"]]
    head = bone_names.index("Head") if "Head" in bone_names else -1
    head_w = np.zeros(len(pos), np.float32)
    if head >= 0:
        for k in range(4):
            head_w += wt[:, k] * (jn[:, k] == head)
    vcol = sample_image(rgb, uv)
    vmx = vcol.max(axis=1)
    vmn = vcol.min(axis=1)
    vsat = (vmx - vmn) / np.maximum(vmx, 1e-5)
    vlum = vcol.mean(axis=1)
    helmet = ((head_w > 0.5) & (pos[:, 1] > 1.61 * scale) & (vsat < 0.16) & (vlum > 0.30)).astype(np.float32)
    ref = float(linear_lum(vcol[helmet > 0.5]).mean())
    shell = pos[helmet > 0.5]
    print("%s helmet: ref lum %.4f, y %.3f to %.3f, middle z %.3f" % (
        spec["name"], ref, shell[:, 1].min(), shell[:, 1].max(), (shell[:, 2].min() + shell[:, 2].max()) / 2))
    paint = sample_image(rgb, puv.mean(1))
    warm = (paint[:, 0] - paint[:, 2]) / np.maximum(paint.max(1), 0.05) > 0.18
    cut, info, _ = rider_garments.measure(spec["name"], pos, idx, joints(raw, buf), linear_lum(paint), warm)
    hole = rider_garments.ARMHOLE[spec["name"]]
    print("  armhole = Vector4(%.3f, %.3f, %.3f, %.3f), ends = Vector4(%.4f, %.4f, %.3f, %.3f)" % (
        *hole["pit"], *hole["top"], info["wrist"], info["sock"], info["half"], info["height"]))
    add_vertex_data(spec, helmet, cut)


def main():
    for spec in RIDERS:
        make(spec)


if __name__ == "__main__":
    main()
