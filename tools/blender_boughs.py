# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Photograph the sprigs for the tree card atlases that tools/make_cards.py assembles:
single boughs of the Poly Haven fir and pine saplings (CC0), rowan twigs cut from
Poly Haven's tree_small_02, its shrub_04 as a shrub's sprig, and beech sprays built here from the scanned leaves of
ambientCG LeafSet024 (CC0).

  python -I tools/polyhaven.py model fir_sapling_medium pine_sapling_small --res 2k
  python -I tools/polyhaven.py model tree_small_02 shrub_04 --res 1k
  (LeafSet024, 2K-JPG, from ambientcg.com into assets-src/ambientcg/LeafSet024)
  blender -b --factory-startup -P tools/blender_boughs.py -- assets-src/polyhaven assets-src/polyhaven/_boughs [--only=fir,pine,rowan,beech,shrub] [--list]

Every sprig is written as three pictures: unlit colour with alpha, normals as the
card shader reads them (green up), and ambient occlusion. A bough (1024x512) runs
along +X from its base at the left edge with the upper side to the camera; a leaf
sprig (1024x1024) grows upwards from its base at the bottom edge.
"""
import glob
import math
import os
import random
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.kdtree import KDTree

argv = sys.argv[sys.argv.index("--") + 1:]
src_dir, out_dir = (os.path.abspath(a) for a in argv[:2])
LIST = "--list" in argv
ONLY = next((a[7:].split(",") for a in argv if a.startswith("--only=")), ["fir", "pine", "rowan", "beech", "shrub"])
os.makedirs(out_dir, exist_ok=True)

SIZE = (1024, 512)
CARD_WD = 0.34        # card half width per length in the game (CONIFERS.wd)
AO_DISTANCE = 0.12    # metres: needles shade their neighbours, not the whole bough
SCANS = {"fir": ("fir_sapling_medium", "2k"), "pine": ("pine_sapling_small", "2k"), "rowan": ("tree_small_02", "1k"), "shrub": ("shrub_04", "1k")}
# atlas name: (scan, kind, crop, layers). A layer is (sapling, pick, turn in degrees,
# size); the first lies on top. A sapling's branch is airy, so a full bough is two or
# three of them fanned out from one base. crop: share of the bare inner stem left out.
# "bough": pick-th primary branch in the order --list prints. "dead": its wood without
# needles. "top": the uppermost `pick` metres laid on their side (the pine saplings are
# small trees whose upper part looks like a pine bough).
PICKS = {
    "fir_full_a": ("fir", "bough", 0.17, [("a", 7, 0, 1.0), ("a", 4, 15, 0.82), ("a", 10, -17, 0.76), ("a", 1, 7, 0.7), ("a", 0, -8, 0.62)]),
    "fir_full_b": ("fir", "bough", 0.17, [("a", 4, 0, 1.0), ("a", 3, -14, 0.84), ("a", 9, 16, 0.72), ("a", 2, -6, 0.66), ("a", 8, 8, 0.6)]),
    "fir_sparse": ("fir", "bough", 0.17, [("a", 5, 0, 1.0), ("a", 6, -15, 0.72), ("a", 0, 13, 0.66)]),
    "fir_young": ("fir", "bough", 0.2, [("c", 11, 0, 1.0), ("b", 11, 19, 0.7), ("c", 10, -21, 0.66), ("c", 9, 8, 0.6)]),
    "fir_top": ("fir", "top", 0.0, [("c", 0.6, 0, 1.0)]),
    "fir_dead": ("fir", "dead", 0.0, [("a", 4, 0, 1.0), ("a", 5, 27, 0.55), ("a", 6, -31, 0.48), ("a", 3, 52, 0.3), ("a", 8, -55, 0.26)]),
    "pine_a": ("pine", "top", 0.0, [("a", 1.1, 0, 1.0)]),
    "pine_b": ("pine", "top", 0.0, [("b", 0.98, 0, 1.0)]),
}


def components(count, edges):
    """Label of the connected component of every vertex."""
    label = np.arange(count)
    while True:
        a, b = label[edges[:, 0]], label[edges[:, 1]]
        low = np.minimum(a, b)
        new = label.copy()
        np.minimum.at(new, a, low)
        np.minimum.at(new, b, low)
        while True:
            jumped = new[new]
            if np.array_equal(jumped, new):
                break
            new = jumped
        if np.array_equal(new, label):
            return label
        label = new


class Geometry:
    """The triangles of a scan mesh, and the connected piece each belongs to."""

    def __init__(self, obj, weld_per_metre=2000):
        me = obj.data
        world = np.array(obj.matrix_world)
        n = len(me.vertices)
        co = np.empty(n * 3, np.float32)
        me.vertices.foreach_get("co", co)
        self.co = co.reshape(n, 3) @ world[:3, :3].T + world[:3, 3]
        me.calc_loop_triangles()
        m = len(me.loop_triangles)
        tri = np.empty(m * 3, np.int32)
        me.loop_triangles.foreach_get("vertices", tri)
        self.tri = tri.reshape(m, 3)
        loops = np.empty(m * 3, np.int32)
        me.loop_triangles.foreach_get("loops", loops)
        uv = np.empty(len(me.loops) * 2, np.float32)
        me.uv_layers.active.data.foreach_get("uv", uv)
        self.uv = uv.reshape(-1, 2)[loops]
        normal = np.empty(len(me.loops) * 3, np.float32)
        me.corner_normals.foreach_get("vector", normal)
        self.normal = normal.reshape(-1, 3)[loops] @ world[:3, :3].T
        mat = np.empty(m, np.int32)
        me.loop_triangles.foreach_get("material_index", mat)
        self.mat = mat
        self.materials = list(me.materials)

        # weld by position: the exporter splits vertices at UV seams
        _, weld = np.unique(np.round(self.co * weld_per_metre).astype(np.int64), axis=0, return_inverse=True)
        t = weld.reshape(-1)[self.tri]
        label = components(int(weld.max()) + 1, np.concatenate([t[:, :2], t[:, 1:]]))
        self.part = label[t[:, 0]]      # connected piece of every triangle


class Sapling(Geometry):
    """One sapling of a scan: its triangles, and which branch each of them belongs to."""

    def __init__(self, obj):
        super().__init__(obj)
        names = [x.name for x in self.materials]
        wood = [i for i, x in enumerate(names) if x.endswith("_branches") or x.endswith("_bark")]
        dead = [i for i, x in enumerate(names) if x.endswith("_dead")]

        self.axis = self.co[:, :2].mean(0)

        wood_tris = np.isin(self.mat, wood)
        pieces = {}
        for p in np.unique(self.part[wood_tris]):
            verts = np.unique(self.tri[(self.part == p) & wood_tris])
            pieces[int(p)] = self.co[verts]
        trunk = max(pieces, key=lambda p: np.ptp(pieces[p][:, 2]))
        radius = {p: np.linalg.norm(v[:, :2] - self.axis, axis=1) for p, v in pieces.items()}
        primary = [p for p in pieces if p != trunk and radius[p].min() < 0.25 and radius[p].max() > 0.3]

        # Every other piece (twigs, side wood) goes to the wood it grows on.
        points = np.concatenate([pieces[p] for p in pieces])
        owner = np.concatenate([np.full(len(pieces[p]), p) for p in pieces])
        tree = KDTree(len(points))
        for i, v in enumerate(points):
            tree.insert(v, i)
        tree.balance()
        other = np.flatnonzero(~wood_tris)
        centre = self.co[self.tri[other]].mean(1)
        parts, inverse = np.unique(self.part[other], return_inverse=True)
        best = np.full(len(parts), 1e9)
        best_owner = np.full(len(parts), trunk)
        order = np.argsort(inverse, kind="stable")
        starts = np.searchsorted(inverse[order], np.arange(len(parts) + 1))
        for k in range(len(parts)):
            ids = order[starts[k]:starts[k + 1]]
            for i in ids[::max(1, len(ids) // 6)]:
                _, index, dist = tree.find(centre[i])
                if dist < best[k]:
                    best[k], best_owner[k] = dist, owner[index]
        self.belongs = self.part.copy()
        self.belongs[other] = best_owner[inverse]
        self.bare = wood_tris | np.isin(self.mat, dead)
        # side wood joins the nearest primary branch
        ends = np.concatenate([pieces[p] for p in primary]) if primary else np.empty((0, 3))
        end_owner = np.concatenate([np.full(len(pieces[p]), p) for p in primary]) if primary else []
        main = KDTree(len(ends))
        for i, v in enumerate(ends):
            main.insert(v, i)
        main.balance()
        for p, v in pieces.items():
            if primary and p != trunk and p not in primary:
                _, index, dist = min((main.find(c) for c in v), key=lambda f: f[2])
                if dist < 0.08:
                    self.belongs[self.belongs == p] = end_owner[index]

        self.branches = []
        for p in primary:
            own = self.belongs == p
            v = self.co[self.tri[own]].reshape(-1, 3)
            r = np.linalg.norm(v[:, :2] - self.axis, axis=1)
            tip = v[r >= np.quantile(r, 0.995)].mean(0)
            wood_v = pieces[p]
            base = wood_v[radius[p].argmin()]
            self.branches.append({"id": p, "length": float(np.linalg.norm(tip - base)), "base": base, "tip": tip,
                    "tris": int((own & ~wood_tris).sum()), "z": float(base[2])})
        self.branches.sort(key=lambda b: (-round(b["length"], 2), b["z"]))


def load(scan):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    name, res = SCANS[scan]
    bpy.ops.import_scene.gltf(filepath=os.path.join(src_dir, name, "%s_%s.gltf" % (name, res)))
    out = {}
    for o in bpy.context.scene.objects:
        if o.type == "MESH":
            suffix = o.name.replace(name + "_", "")[:1]
            out[suffix] = o
    return out


def build(sapling, keep, co, rot, name):
    """A new object from the chosen triangles, at their place `co` on the card."""
    ids = np.flatnonzero(keep)
    _, index = np.unique(sapling.tri[ids], return_inverse=True)
    me = bpy.data.meshes.new(name)
    me.from_pydata(co.tolist(), [], index.reshape(-1, 3).tolist())
    corners = (np.arange(len(ids))[:, None] * 3 + np.arange(3)).reshape(-1)
    loop_of = (ids[:, None] * 3 + np.arange(3)).reshape(-1)
    layer = me.uv_layers.new(name="UVMap")
    layer.data.foreach_set("uv", sapling.uv[loop_of].astype(np.float32).ravel())
    for m in sapling.materials:
        me.materials.append(m)
    me.polygons.foreach_set("material_index", sapling.mat[ids].astype(np.int32))
    normals = sapling.normal[loop_of] @ rot.T
    normals /= np.maximum(np.linalg.norm(normals, axis=1, keepdims=True), 1e-9)
    me.normals_split_custom_set(normals[corners].tolist())
    me.update()
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    return obj


def alpha_image(mat):
    """The separate transparency map of a scan material, if it has one."""
    for scan, res in SCANS.values():
        path = os.path.join(src_dir, scan, "textures", "%s_alpha_%s.png" % (mat.name, res))
        if os.path.exists(path):
            image = bpy.data.images.load(path, check_existing=True)
            image.colorspace_settings.name = "Non-Color"
            return image
    return None


def base_image(mat):
    """The colour map a glTF material feeds into Base Color."""
    for node in mat.node_tree.nodes:
        if node.type == "BSDF_PRINCIPLED":
            link = node.inputs["Base Color"].links
            while link and link[0].from_node.type != "TEX_IMAGE":
                inputs = [s for s in link[0].from_node.inputs if s.links]
                link = inputs[0].links if inputs else []
            if link:
                return link[0].from_node.image
    raise RuntimeError("no colour map in " + mat.name)


def pass_material(kind, image, alpha, ao_distance=AO_DISTANCE, light=1.0):
    mat = bpy.data.materials.new(kind)
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    nodes.clear()
    out = nodes.new("ShaderNodeOutputMaterial")
    emit = nodes.new("ShaderNodeEmission")
    if alpha:
        cut = nodes.new("ShaderNodeTexImage")
        cut.image = alpha
        mix = nodes.new("ShaderNodeMixShader")
        clear = nodes.new("ShaderNodeBsdfTransparent")
        links.new(cut.outputs["Color"], mix.inputs["Fac"])
        links.new(clear.outputs[0], mix.inputs[1])
        links.new(emit.outputs[0], mix.inputs[2])
        links.new(mix.outputs[0], out.inputs["Surface"])
    else:
        links.new(emit.outputs[0], out.inputs["Surface"])
    if kind == "color" and isinstance(image, tuple):
        emit.inputs["Color"].default_value = image
    elif kind == "color":
        emit.inputs["Strength"].default_value = light
        tex = nodes.new("ShaderNodeTexImage")
        tex.image = image
        links.new(tex.outputs["Color"], emit.inputs["Color"])
    elif kind == "ao":
        ao = nodes.new("ShaderNodeAmbientOcclusion")
        ao.inputs["Distance"].default_value = ao_distance
        ao.samples = 8
        links.new(ao.outputs["Color"], emit.inputs["Color"])
    else:
        # Towards the camera (+Z), then into 0..1; the view is straight down, so world
        # axes are the card's: X along the bough, Y up in the picture.
        geo = nodes.new("ShaderNodeNewGeometry")
        sep = nodes.new("ShaderNodeSeparateXYZ")
        sign = nodes.new("ShaderNodeMath")
        sign.operation = "SIGN"
        flip = nodes.new("ShaderNodeVectorMath")
        flip.operation = "SCALE"
        half = nodes.new("ShaderNodeVectorMath")
        half.operation = "MULTIPLY_ADD"
        half.inputs[1].default_value = (0.5, 0.5, 0.5)
        half.inputs[2].default_value = (0.5, 0.5, 0.5)
        links.new(geo.outputs["Normal"], sep.inputs[0])
        links.new(sep.outputs["Z"], sign.inputs[0])
        links.new(geo.outputs["Normal"], flip.inputs[0])
        links.new(sign.outputs[0], flip.inputs["Scale"])
        links.new(flip.outputs[0], half.inputs[0])
        links.new(half.outputs[0], emit.inputs["Color"])
    return mat


def render(objects, name, centre, width, size=SIZE, maps=None, ao_distance=AO_DISTANCE):
    """The three pictures of one sprig: a view straight down, `width` metres across.
    `maps`: (colour, alpha[, brightness]) per material of each object, for objects not
    from a scan."""
    scene = bpy.context.scene
    cam = bpy.data.cameras.new("cam")
    cam.type = "ORTHO"
    cam.ortho_scale = width
    camera = bpy.data.objects.new("cam", cam)
    camera.location = (centre[0], centre[1], 10.0)
    scene.collection.objects.link(camera)
    scene.camera = camera
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.use_denoising = False
    scene.cycles.filter_width = 1.2
    scene.cycles.transparent_max_bounces = 64   # many needles lie over each other
    scene.render.resolution_x, scene.render.resolution_y = size
    scene.render.film_transparent = True
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    originals = [list(o.data.materials) for o in objects]
    images = maps or [[(base_image(m), alpha_image(m)) for m in mats] for mats in originals]
    for kind, transform in [("color", "Standard"), ("normal", "Raw"), ("ao", "Raw")]:
        for obj, pairs in zip(objects, images):
            for i, (image, alpha, *light) in enumerate(pairs):
                obj.data.materials[i] = pass_material(kind, image, alpha, ao_distance, *light)
        scene.view_settings.view_transform = transform
        scene.cycles.samples = 24
        scene.render.filepath = os.path.join(out_dir, f"{name}_{kind}.png")
        bpy.ops.render.render(write_still=True)
    for obj, mats in zip(objects, originals):
        for i, m in enumerate(mats):
            obj.data.materials[i] = m
    bpy.data.objects.remove(camera)


def frame_branch(sapling, branch):
    """Rotation that lays a branch along +X with its upper side up, and its base."""
    base, tip = Vector(branch["base"].tolist()), Vector(branch["tip"].tolist())
    d = tip - base
    yaw = Matrix.Rotation(-math.atan2(d.y, d.x), 4, "Z")
    flat = yaw @ d
    pitch = Matrix.Rotation(math.atan2(flat.z, flat.x), 4, "Y")
    return pitch @ yaw, base


def layer(sapling, kind, pick):
    """Triangles of one layer, and the rotation and origin that lay it along +X."""
    if kind == "top":
        top = float(sapling.co[:, 2].max())
        centre = sapling.co[sapling.tri].mean(1)
        # the leader and the shoots close to it, not the whole whorl
        keep = (centre[:, 2] > top - pick) & (np.linalg.norm(centre[:, :2] - sapling.axis, axis=1) < 0.3 * pick)
        matrix = Matrix.Rotation(math.pi / 2, 4, "Y")   # up becomes +X
        return keep, matrix, (sapling.axis[0], sapling.axis[1], top - pick)
    branch = sapling.branches[pick]
    keep = sapling.belongs == branch["id"]
    if kind == "dead":
        keep &= sapling.bare
    matrix, origin = frame_branch(sapling, branch)
    return keep, matrix, origin


def photograph(layers, crop, name):
    """layers: (sapling, triangles, rotation, origin, turn, size)."""
    placed = []
    for n, (sapling, keep, matrix, origin, turn, size) in enumerate(layers):
        rot = np.array((Matrix.Rotation(math.radians(turn), 4, "Z") @ matrix).to_3x3())
        co = (sapling.co[np.unique(sapling.tri[keep])] - np.array(origin)) @ rot.T * size
        co[:, 2] -= 0.12 * n   # later layers lie underneath
        placed.append((sapling, keep, co, rot))
    low = min(float(c[2][:, 0].min()) for c in placed)
    high = max(float(c[2][:, 0].max()) for c in placed)
    start = low + crop * (high - low)
    length = high - start
    half = max(float(np.abs(c[2][:, 1]).max()) for c in placed)
    # The card is 2 * CARD_WD wide per length, the picture half as high as wide: this
    # scale keeps the bough's own proportions on the card. Wider ones are squeezed to fit.
    y_scale = min(1.0 / (4.0 * CARD_WD), 0.94 * 0.5 * length / (2.0 * half))
    objects = []
    for sapling, keep, co, rot in placed:
        co[:, 0] -= start
        co[:, 1] *= y_scale
        objects.append(build(sapling, keep, co, rot, name))
    render(objects, name, (length * 0.5, 0.0), length * 1.02)
    for o in objects:
        bpy.data.objects.remove(o)
    print("BOUGH %s length %.2f y_scale %.2f tris %d" % (name, length, y_scale, sum(int(c[1].sum()) for c in placed)))


def rowan_twigs(count=3):
    """The leafiest outer twigs of the rowan scan, each laid flat and growing upwards."""
    objects = load("rowan")
    for o in objects.values():
        o.hide_render = True
    g = Geometry(next(iter(objects.values())), 5000)
    names = [x.name for x in g.materials]
    leaf = next(i for i, x in enumerate(names) if x.endswith("_leaves"))
    wood = next(i for i, x in enumerate(names) if x.endswith("_branches"))
    parts, first, inverse = np.unique(g.part, return_index=True, return_inverse=True)
    centre = np.zeros((len(parts), 3))
    np.add.at(centre, inverse, g.co[g.tri].mean(1))
    centre /= np.bincount(inverse)[:, None]
    kind = g.mat[first]
    leaves = np.flatnonzero(kind == leaf)
    crown = centre[leaves].mean(0)
    spread = np.quantile(np.linalg.norm(centre[leaves, :2] - crown[:2], axis=1), 0.9)

    def near(points, a, b, radius):
        """Which points lie within `radius` of the stretch a..b."""
        d = b - a
        t = np.clip((points - a) @ d / (d @ d), 0.0, 1.0)
        return np.linalg.norm(points - a - t[:, None] * d, axis=1) < radius

    found = []
    for p in np.flatnonzero(kind == wood):
        v = g.co[np.unique(g.tri[g.part == parts[p]])]
        axis = np.linalg.svd(v - v.mean(0), full_matrices=False)[2][0]
        along = v @ axis
        ends = [v[along.argmin()], v[along.argmax()]]
        base, tip = sorted(ends, key=lambda e: np.linalg.norm(e[:2] - crown[:2]))
        d = tip - base
        length = np.linalg.norm(d)
        if not 0.3 < length < 0.75 or abs(d[2]) > 0.45 * length or np.linalg.norm(tip[:2] - crown[:2]) < 0.6 * spread:
            continue
        found.append((int(near(centre[leaves], base, base + d * 1.15, 0.2).sum()), float(length), base, base + d * 1.15))
    found.sort(key=lambda f: -f[0])
    chosen = []
    for f in found:
        mid = (f[2] + f[3]) / 2
        if all(np.linalg.norm(mid - (c[2] + c[3]) / 2) > 0.8 for c in chosen):
            chosen.append(f)
        if len(chosen) == count:
            break
    for n, (score, length, base, end) in enumerate(chosen):
        name = "rowan_" + "abc"[n]
        take = near(centre, base, end, 0.2) & ((kind == leaf) | (kind == wood))
        keep = np.isin(g.part, parts[take])
        d = end - base
        yaw = Matrix.Rotation(-math.atan2(d[1], d[0]), 4, "Z")
        flat = yaw @ Vector(d.tolist())
        rot = np.array((Matrix.Rotation(math.atan2(flat.z, flat.x), 4, "Y") @ yaw).to_3x3())
        # roll about the twig until its leaves lie flat to the camera, upper side up
        q = (centre[take & (kind == leaf)] - base) @ rot.T
        cross = q[:, 1:] - q[:, 1:].mean(0)
        wide = np.linalg.svd(cross, full_matrices=False)[2][0]
        roll = -math.atan2(wide[1], wide[0])
        if (np.array(Matrix.Rotation(roll, 3, "X")) @ rot @ (0.0, 0.0, 1.0))[2] < 0.0:
            roll += math.pi
        rot = np.array(Matrix.Rotation(math.pi / 2, 3, "Z")) @ np.array(Matrix.Rotation(roll, 3, "X")) @ rot
        co = (g.co[np.unique(g.tri[keep])] - base) @ rot.T
        co[:, 1] -= co[:, 1].min()
        width = max(2.0 * float(np.abs(co[:, 0]).max()), float(co[:, 1].max())) * 1.02
        obj = build(g, keep, co, rot, name)
        render([obj], name, (0.0, width / 2), width, (1024, 1024), ao_distance=0.06)
        bpy.data.objects.remove(obj)
        print("SPRIG %s leaves %d twig %.2f m, %.2f m across" % (name, score, length, width))


def shrub_sprig():
    """One branch of the shrub scan, growing upwards. The scan is four branches in a
    row along its longest axis, each reaching across it."""
    obj = next(iter(load("shrub").values()))
    obj.hide_render = True
    g = Geometry(obj)
    co = g.co
    row = int(np.argmax(np.ptp(co, axis=0)))
    reach = int(np.argsort(np.ptp(co, axis=0))[1])
    # the biggest branch: the connected pieces past the last wide gap along the row
    at = np.sort(co[:, row])
    gaps = np.flatnonzero(np.diff(at) > 0.012)
    edges = [at[0]] + [float(at[i + 1]) for i in gaps] + [at[-1] + 1.0]
    bands = [(int(((co[:, row] >= a) & (co[:, row] < b)).sum()), a, b) for a, b in zip(edges, edges[1:])]
    _, low, high = max(bands)
    mine = (co[g.tri, row].mean(1) >= low) & (co[g.tri, row].mean(1) < high)
    used = np.unique(g.tri[mine])
    # reach -> up, row -> across, the third towards the camera: a turn, not a mirror image
    third = 3 - row - reach
    handed = 1.0 if (row, reach, third) in [(0, 1, 2), (1, 2, 0), (2, 0, 1)] else -1.0
    turned = np.stack([co[used, row], co[used, reach], handed * co[used, third]], 1)
    stem = turned[turned[:, 1] < turned[:, 1].min() + 0.02]
    turned[:, 0] -= stem[:, 0].mean()
    turned[:, 1] -= turned[:, 1].min()
    width = max(2.0 * float(np.abs(turned[:, 0]).max()), float(turned[:, 1].max())) * 1.02
    out = build(g, mine, turned, np.array([[1.0, 0, 0], [0, 1, 0], [0, 0, 1]]), "shrub")
    render([out], "shrub", (0.0, width / 2), width, (1024, 1024), ao_distance=0.05)
    bpy.data.objects.remove(out)
    print("SPRIG shrub %.2f m, %d bands %s" % (width, len(bands), [b[0] for b in bands]))


def leaf_boxes(opacity):
    """UV boxes of the single leaves of an atlas, found in its opacity map."""
    w, h = opacity.size
    px = np.empty(w * h * 4, np.float32)
    opacity.pixels.foreach_get(px)
    mask = px[0::4].reshape(h, w)[::8, ::8] > 0.5
    rows, cols = mask.shape
    ids = np.arange(rows * cols).reshape(rows, cols)
    across, up = mask[:, 1:] & mask[:, :-1], mask[1:] & mask[:-1]
    edges = np.concatenate([np.stack([ids[:, 1:][across], ids[:, :-1][across]], 1), np.stack([ids[1:][up], ids[:-1][up]], 1)])
    label = components(rows * cols, edges).reshape(rows, cols)
    boxes = []
    for value in np.unique(label[mask]):
        y, x = np.nonzero((label == value) & mask)
        if len(y) > 60:
            boxes.append((x.min() / cols, y.min() / rows, (x.max() + 1) / cols, (y.max() + 1) / rows))
    return boxes


class Spray:
    """A beech spray about one unit tall, growing along +Y: stems and bent leaf planes."""

    def __init__(self, boxes):
        self.boxes = boxes
        self.verts, self.faces, self.uvs, self.mats = [], [], [], []

    SHADES = (0.68, 0.86, 1.0, 1.14)    # leaf materials; the stem is the next one

    def face(self, corners, uvs, mat):
        start = len(self.verts)
        self.verts.extend(corners)
        self.faces.append(list(range(start, start + len(corners))))
        self.uvs.extend(uvs)
        self.mats.append(mat)

    def stem(self, points, r0, r1, sides=5):
        rings = []
        for i, p in enumerate(points):
            d = (points[min(i + 1, len(points) - 1)] - points[max(i - 1, 0)]).normalized()
            a = d.orthogonal().normalized()
            b = d.cross(a)
            r = r0 + (r1 - r0) * i / (len(points) - 1)
            rings.append([p + (a * math.cos(math.tau * k / sides) + b * math.sin(math.tau * k / sides)) * r for k in range(sides)])
        for lower, upper in zip(rings, rings[1:]):
            for k in range(sides):
                j = (k + 1) % sides
                self.face([lower[k], lower[j], upper[j], upper[k]], [(0.0, 0.0)] * 4, len(self.SHADES))

    def leaf(self, rng, base, heading, roll, pitch, length):
        """One leaf from `base`: `heading` in the picture plane (0 = up), rolled about
        its midrib and pitched out of the plane; folded along the midrib and curled."""
        u0, v0, u1, v1 = self.boxes[rng.randrange(len(self.boxes))]
        width = length * (u1 - u0) / (v1 - v0)
        turn = Matrix.Rotation(heading, 3, "Z") @ Matrix.Rotation(pitch, 3, "X") @ Matrix.Rotation(roll, 3, "Y")
        fold, curl = rng.uniform(0.05, 0.35), rng.uniform(-0.05, 0.22)
        grid = []
        for j in range(7):
            t = j / 6.0
            row = []
            for i in range(5):
                x = (i / 4.0 - 0.5) * width
                local = Vector((x, t * length, fold * abs(x) - curl * length * t * t))
                row.append((base + turn @ local, (u0 + (u1 - u0) * i / 4.0, v0 + (v1 - v0) * t)))
            grid.append(row)
        shade = rng.choices(range(len(self.SHADES)), (2, 3, 4, 2))[0]
        for lower, upper in zip(grid, grid[1:]):
            for i in range(4):
                quad = [lower[i], lower[i + 1], upper[i + 1], upper[i]]
                self.face([q[0] for q in quad], [q[1] for q in quad], shade)

    def twig(self, rng, start, heading, length, k, depth):
        """A bent side twig with leaves left and right, one at its end, and maybe a twig of its own."""
        points = [start.copy()]
        for i in range(4):
            heading *= 0.9   # towards the light
            step = Vector((-math.sin(heading), math.cos(heading), rng.uniform(-0.12, 0.12))) * length / 4.0
            points.append(points[-1] + step)
        self.stem(points, k["twig"] * (0.6 if depth else 1.0), 0.0012)
        count = max(3, int(length / k["spacing"]))
        side = rng.choice((-1, 1))
        for i in range(count + 1):
            f = min((i + 0.6) / count, 1.0) * 4.0
            at = points[int(min(f, 3.999))].lerp(points[int(min(f, 3.999)) + 1], f - int(min(f, 3.999)))
            side = -side
            own = heading + (0.0 if i == count else side * math.radians(rng.uniform(*k["splay"])))
            self.leaf(rng, at, own, math.radians(rng.uniform(-k["roll"], k["roll"])), math.radians(rng.uniform(-k["pitch"], k["pitch"])),
                      k["leaf"] * rng.uniform(0.75, 1.2))
        if depth == 0 and rng.random() < k["sub"]:
            turn = heading + rng.choice((-1, 1)) * math.radians(rng.uniform(35, 60))
            self.twig(rng, points[1].lerp(points[2], rng.random()), turn, length * 0.55, k, 1)

    def grow(self, rng, k):
        top = k["top"]
        sway = rng.uniform(-0.06, 0.06)
        main = [Vector((sway * math.sin(t * math.pi * 1.6), t * top, 0.03 * math.sin(t * 5.0))) for t in [i / 8.0 for i in range(9)]]
        self.stem(main, 0.0075, 0.0018)
        side = rng.choice((-1, 1))
        for i in range(k["sides"]):
            t = 0.1 + 0.8 * (i + rng.uniform(0.2, 0.8)) / k["sides"]
            f = t * 8.0
            at = main[int(f)].lerp(main[int(f) + 1], f - int(f)) + Vector((0.0, 0.0, rng.uniform(-0.06, 0.06)))
            side = -side
            heading = side * math.radians(rng.uniform(*k["angle"]))
            self.twig(rng, at, heading, (0.52 - 0.3 * t) * k["reach"] * rng.uniform(0.8, 1.15), k, 0)
        self.twig(rng, main[-1], rng.uniform(-0.2, 0.2), 0.14, k, 1)

    def build(self, name):
        me = bpy.data.meshes.new(name)
        me.from_pydata([list(v) for v in self.verts], [], self.faces)
        layer = me.uv_layers.new(name="UVMap")
        layer.data.foreach_set("uv", np.array(self.uvs, np.float32).ravel())
        for mat in ["leaves%d" % i for i in range(len(self.SHADES))] + ["stem"]:
            me.materials.append(bpy.data.materials.new(mat))
        me.polygons.foreach_set("material_index", np.array(self.mats, np.int32))
        me.update()
        obj = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(obj)
        return obj


# lengths in spray heights; angle: side twigs from the stem, splay: leaves from their twig,
# roll/pitch: how far a leaf turns out of the picture (degrees); sub: chance of a twig's twig
BEECH = {
    "beech_dense": dict(seed=5, top=0.82, sides=12, angle=(38, 70), reach=1.0, sub=0.85, leaf=0.084, spacing=0.033, splay=(32, 72), roll=42, pitch=34, twig=0.003),
    "beech_loose": dict(seed=8, top=0.82, sides=10, angle=(46, 82), reach=1.05, sub=0.55, leaf=0.088, spacing=0.04, splay=(38, 80), roll=46, pitch=38, twig=0.003),
    "beech_tip": dict(seed=13, top=0.9, sides=11, angle=(26, 52), reach=0.86, sub=0.65, leaf=0.074, spacing=0.03, splay=(30, 66), roll=40, pitch=30, twig=0.0027),
    "beech_side": dict(seed=21, top=0.8, sides=11, angle=(48, 86), reach=1.0, sub=0.8, leaf=0.088, spacing=0.035, splay=(42, 86), roll=70, pitch=46, twig=0.003),
}


def beech_sprays():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    folder = os.path.join(src_dir, "..", "ambientcg", "LeafSet024")
    maps = {}
    for key in ("Color", "Opacity"):
        maps[key] = bpy.data.images.load(glob.glob(os.path.join(folder, "*_%s.jpg" % key))[0])
    maps["Opacity"].colorspace_settings.name = "Non-Color"
    boxes = leaf_boxes(maps["Opacity"])
    print("SPRIG beech leaves in the atlas:", len(boxes))
    for name, k in BEECH.items():
        rng = random.Random(k["seed"])
        spray = Spray(boxes)
        spray.grow(rng, k)
        co = np.array(spray.verts)
        low, high = float(co[:, 1].min()), float(co[:, 1].max())
        width = max(2.0 * float(np.abs(co[:, 0]).max()), high - low) * 1.02
        obj = spray.build(name)
        render([obj], name, (0.0, low + width / 2), width, (1024, 1024),
               [[(maps["Color"], maps["Opacity"], x) for x in Spray.SHADES] + [((0.085, 0.07, 0.042, 1.0), None)]], 0.1)
        bpy.data.objects.remove(obj)
        print("SPRIG %s leaves %d, %.2f across" % (name, sum(m < len(Spray.SHADES) for m in spray.mats) // 24, width))


for scan in [s for s in ("fir", "pine") if s in ONLY]:
    objects = load(scan)
    for o in objects.values():
        o.hide_render = True
    picks = {k: v for k, v in PICKS.items() if v[0] == scan}
    wanted = set(objects) if LIST else {part[0] for v in picks.values() for part in v[3]}
    saplings = {suffix: Sapling(objects[suffix]) for suffix in sorted(wanted)}
    if LIST:
        for suffix, sapling in saplings.items():
            print("SAPLING %s %s branches %d" % (scan, suffix, len(sapling.branches)))
            for i, b in enumerate(sapling.branches[:12]):
                az = math.degrees(math.atan2(*(b["tip"] - b["base"])[1::-1]))
                rise = math.degrees(math.asin((b["tip"][2] - b["base"][2]) / b["length"]))
                print("  %2d length %.2f z %.2f twig tris %6d azimuth %4.0f rise %4.0f" % (i, b["length"], b["z"], b["tris"], az, rise))
        continue
    for name, (_, kind, crop, parts) in picks.items():
        layers = []
        for suffix, pick, turn, size in parts:
            keep, matrix, origin = layer(saplings[suffix], kind, pick)
            layers.append((saplings[suffix], keep, matrix, origin, turn, size))
        photograph(layers, crop, name)
if "rowan" in ONLY and not LIST:
    rowan_twigs()
if "shrub" in ONLY and not LIST:
    shrub_sprig()
if "beech" in ONLY and not LIST:
    beech_sprays()
