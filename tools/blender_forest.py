# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Forest floor dressing for the trails from Poly Haven scans (CC0): stumps, a
fallen trunk, dead branches and ferns, decimated; and the herbs beside paths and
under trees, rebuilt leaf by leaf.

  python -I tools/polyhaven.py model fern_02 tree_stump_01 tree_stump_02 dead_tree_trunk_02 dry_branches_medium_01
  blender -b -P tools/blender_forest.py -- assets-src/polyhaven game/assets/forest [--herbs]

With --herbs only the herbs are made (the other files stay as they are): every leaf
of the scan becomes a few triangles bent like the leaf, its outline left to the
texture's alpha. The UV triangles of the scan go to assets-src/polyhaven/_herbs for
tools/make_trail_textures.py, which cuts that alpha.

Ferns come without a material (the game uses its foliage shader); their colour
and alpha map are joined by tools/make_trail_textures.py.
"""
import json
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix

argv = sys.argv[sys.argv.index("--") + 1:]
src_dir, out_dir = (os.path.abspath(a) for a in argv[:2])
os.makedirs(out_dir, exist_ok=True)

# scan: (triangles per piece, with material)
SOURCES = {"tree_stump_01": (1800, True), "tree_stump_02": (1800, True), "dead_tree_trunk_02": (2600, True),
           "dry_branches_medium_01": (420, True), "fern_02": (900, False)}


# herb: (scan, variants, segments along and across a leaf)
HERBS = {"nettle": ("nettle_plant", ["medium_a", "medium_b", "tall_a"], (2, 2)),
         "periwinkle": ("periwinkle_plant", ["04", "05", "06"], (2, 1)),
         "dandelion": ("dandelion_01", ["c", "d", "e"], (2, 1)),
         "weed": ("weed_plant_02", ["a", "b", "d"], (3, 2))}


def tris(obj):
    return sum(len(p.vertices) - 2 for p in obj.data.polygons)


def parts_of(me):
    """The vertex sets of the connected pieces (seams welded)."""
    co = np.array([v.co for v in me.vertices])
    _, weld = np.unique(np.round(co * 20000).astype(np.int64), axis=0, return_inverse=True)
    weld = weld.reshape(-1)
    parent = list(range(int(weld.max()) + 1))

    def root(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for poly in me.polygons:
        first = root(int(weld[poly.vertices[0]]))
        for v in poly.vertices[1:]:
            parent[root(int(weld[v]))] = first
    out = {}
    for i, poly in enumerate(me.polygons):
        out.setdefault(root(int(weld[poly.vertices[0]])), []).append(i)
    return list(out.values())


def leaf_grid(uv, co, along, across):
    """Grid over the leaf's box in the texture (turned to its longest direction), bent
    by the quadratic surface that fits the scan. None for stems: tubes don't fit."""
    mid = uv.mean(0)
    _, _, axes = np.linalg.svd(uv - mid, full_matrices=False)
    q = (uv - mid) @ axes.T
    low, high = q.min(0), q.max(0)
    size = high - low
    if size.min() < 1e-4:
        return None
    s, t = q[:, 0], q[:, 1]
    terms = np.stack([np.ones_like(s), s, t, s * s, s * t, t * t], 1)
    ridge = np.diag([0.0, 0.0, 0.0, 1.0, 1.0, 1.0]) * len(s) * float(size.max()) ** 4 * 2e-3
    coef = np.linalg.solve(terms.T @ terms + ridge, terms.T @ co)
    error = np.sqrt(((terms @ coef - co) ** 2).sum(1).mean())
    extent = np.linalg.norm(co.max(0) - co.min(0))
    if error > 0.1 * extent:
        return None
    pts, uvs = [], []
    for j in range(along + 1):
        for i in range(across + 1):
            a = low[0] + size[0] * j / along
            b = low[1] + size[1] * i / across
            pts.append(np.array([1.0, a, b, a * a, a * b, b * b]) @ coef)
            uvs.append(mid + np.array([a, b]) @ axes)
    faces = []
    for j in range(along):
        for i in range(across):
            k = j * (across + 1) + i
            faces.append([k, k + 1, k + across + 2, k + across + 1])
    return pts, uvs, faces


def stem_ribbon(uv, co, segments=3):
    """A flat strip along a stem, textured with the stem's whole box."""
    mid = co.mean(0)
    _, _, axes = np.linalg.svd(co - mid, full_matrices=False)
    along = (co - mid) @ axes[0]
    length = float(np.ptp(along))
    if length < 0.005:
        return None
    centre, radius = [], []
    for j in range(segments + 1):
        at = along.min() + length * j / segments
        near = np.abs(along - at) <= length / segments * 0.6
        if not near.any():
            near = np.argsort(np.abs(along - at))[:4]
        c = co[near].mean(0)
        centre.append(c)
        radius.append(float(np.linalg.norm(co[near] - c - np.outer((co[near] - c) @ axes[0], axes[0]), axis=1).mean()))
    low, high = uv.min(0), uv.max(0)
    flat = int(np.argmax(high - low))   # the box's long side runs along the stem
    pts, uvs = [], []
    for j in range(segments + 1):
        d = centre[min(j + 1, segments)] - centre[max(j - 1, 0)]
        side = np.cross(d, (0.0, 0.0, 1.0))
        if np.linalg.norm(side) < 1e-6:
            side = np.cross(d, (1.0, 0.0, 0.0))
        side *= max(radius[j], 0.0012) / max(np.linalg.norm(side), 1e-9)
        for i, sign in enumerate((-1.0, 1.0)):
            pts.append(centre[j] + side * sign)
            uv_at = low.copy()
            uv_at[flat] += (high - low)[flat] * j / segments
            uv_at[1 - flat] += (high - low)[1 - flat] * (0.3 + 0.4 * i)
            uvs.append(uv_at)
    faces = [[j * 2, j * 2 + 1, j * 2 + 3, j * 2 + 2] for j in range(segments)]
    return pts, uvs, faces


def herbs():
    cuts = os.path.join(src_dir, "_herbs")
    os.makedirs(cuts, exist_ok=True)
    for kind, (sid, variants, (along, across)) in HERBS.items():
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.gltf(filepath=os.path.join(src_dir, sid, sid + "_1k.gltf"))
        objects = {o.name: o for o in bpy.context.scene.objects if o.type == "MESH"}
        coverage = []
        for n, variant in enumerate(variants):
            obj = next(o for name, o in objects.items() if name.startswith("%s_%s" % (sid.replace("_01", ""), variant))
                       or name.startswith("%s_%s" % (sid, variant)) or name.endswith("_%s_LOD0" % variant))
            me = obj.data
            world = np.array(obj.matrix_world)
            co_all = np.array([v.co for v in me.vertices]) @ world[:3, :3].T
            uv_all = np.array([d.uv for d in me.uv_layers.active.data])
            pts, uvs, faces = [], [], []
            for polys in parts_of(me):
                loops = [li for i in polys for li in me.polygons[i].loop_indices]
                for i in polys:
                    coverage.append([[float(uv_all[li][0]), float(uv_all[li][1])] for li in me.polygons[i].loop_indices])
                if len(polys) < 3:
                    continue
                co = co_all[[me.loops[li].vertex_index for li in loops]]
                uv = uv_all[loops]
                piece = leaf_grid(uv, co, along, across) or stem_ribbon(uv, co)
                if piece is None:
                    continue
                start = len(pts)
                pts.extend(piece[0])
                uvs.extend(piece[1])
                faces.extend([[start + k for k in f] for f in piece[2]])
            co = np.array(pts)
            co[:, :2] -= (co[:, :2].max(0) + co[:, :2].min(0)) / 2   # stands on the origin
            co[:, 2] -= co[:, 2].min()
            name = "herb_%s_%d" % (kind, n)
            mesh = bpy.data.meshes.new(name)
            mesh.from_pydata(co.tolist(), [], faces)
            layer = mesh.uv_layers.new(name="UVMap")
            layer.data.foreach_set("uv", np.array([uvs[v] for f in faces for v in f], np.float32).ravel())
            mesh.update()
            out = bpy.data.objects.new(name, mesh)
            bpy.context.scene.collection.objects.link(out)
            for p_ in mesh.polygons:
                p_.use_smooth = True
            for o in bpy.context.scene.objects:
                o.select_set(o == out)
            bpy.ops.export_scene.gltf(filepath=os.path.join(out_dir, name + ".glb"), export_format="GLB",
                                      use_selection=True, export_materials="NONE")
            d = co.max(0) - co.min(0)
            print("HERB %s: %d tris, %.2f x %.2f x %.2f m" % (name, tris(out), d[0], d[1], d[2]))
        with open(os.path.join(cuts, kind + ".json"), "w") as f:
            json.dump(coverage, f)


if "--herbs" in argv:
    herbs()
    SOURCES = {}


for sid, (budget, textured) in SOURCES.items():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=os.path.join(src_dir, sid, sid + "_1k.gltf"))
    for img in bpy.data.images:
        if img.size[0] > 512 and "_arm_" in img.name:
            img.scale(512, 512)
    meshes = sorted((o for o in bpy.context.scene.objects if o.type == "MESH"), key=lambda o: o.name)
    for o in meshes:
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        o.location = (0, 0, 0)
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
        if textured:
            for _ in range(6):
                if tris(o) <= budget * 1.05:
                    break
                bpy.ops.object.mode_set(mode="EDIT")
                bpy.ops.mesh.select_all(action="SELECT")
                bpy.ops.mesh.remove_doubles(threshold=0.0005)
                bpy.ops.object.mode_set(mode="OBJECT")
                mod = o.modifiers.new("dec", "DECIMATE")
                mod.ratio = max(budget / tris(o), 0.02)
                mod.use_collapse_triangulate = True
                bpy.ops.object.modifier_apply(modifier=mod.name)
            if len(meshes) > 1:   # loose branches: lay their middle on the origin
                xs, ys = [v.co.x for v in o.data.vertices], [v.co.y for v in o.data.vertices]
                o.data.transform(Matrix.Translation((-(min(xs) + max(xs)) / 2, -(min(ys) + max(ys)) / 2, 0)))
        elif tris(o) > budget:
            mod = o.modifiers.new("dec", "DECIMATE")
            mod.ratio = budget / tris(o)
            bpy.ops.object.modifier_apply(modifier=mod.name)
        bpy.ops.object.shade_smooth()
        d = o.dimensions
        print(f"FOREST {o.name}: {tris(o)} tris, {d.x:.2f} x {d.y:.2f} x {d.z:.2f} m")
    # Pieces with the same textures go into one file, ferns (without any) into one each.
    for name, objs in [(sid, meshes)] if textured else [(o.name, [o]) for o in meshes]:
        for o in bpy.context.scene.objects:
            o.select_set(o in objs)
        bpy.ops.export_scene.gltf(filepath=os.path.join(out_dir, name + ".glb"), export_format="GLB", use_selection=True,
                                  export_image_format="JPEG", export_jpeg_quality=84,
                                  export_materials="EXPORT" if textured else "NONE")
