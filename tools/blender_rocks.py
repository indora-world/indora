# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Decimate Poly Haven rock scans (CC0) to game budgets and export one GLB per rock.

Run: blender -b -P tools/blender_rocks.py -- <src_dir> <out_dir>
Each source folder holds <id>_1k.gltf. Sets with several loose rocks are split
into one GLB per object. Origins move to the bottom centre so rocks can be
placed on the terrain directly; up to ~2600 triangles per rock.
"""
import os
import sys

import bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
src_dir, out_dir = argv[0], argv[1]
os.makedirs(out_dir, exist_ok=True)

TARGET_TRIS = 2600
SOURCES = ["boulder_01", "rock_face_02", "rock_moss_set_01", "rock_moss_set_02",
           "namaqualand_boulder_02", "namaqualand_boulder_03", "namaqualand_boulder_04"]


def clear():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def tri_count(obj):
    return sum(len(p.vertices) - 2 for p in obj.data.polygons)


def process(obj, name):
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    # Collapse stalls on some scans (UV seams), so repeat until on budget.
    for _ in range(6):
        tris = tri_count(obj)
        if tris <= TARGET_TRIS * 1.05:
            break
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.mesh.remove_doubles(threshold=0.0005)
        bpy.ops.object.mode_set(mode="OBJECT")
        mod = obj.modifiers.new("dec", "DECIMATE")
        mod.ratio = max(TARGET_TRIS / tri_count(obj), 0.02)
        mod.use_collapse_triangulate = True
        bpy.ops.object.modifier_apply(modifier=mod.name)
    # Bottom-centre origin.
    corners = [obj.matrix_world @ Vector(c) for c in obj.bound_box]
    lo = Vector((min(c.x for c in corners), min(c.y for c in corners), min(c.z for c in corners)))
    hi = Vector((max(c.x for c in corners), max(c.y for c in corners), max(c.z for c in corners)))
    pivot = Vector(((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, lo.z))
    obj.data.transform(__import__("mathutils").Matrix.Translation(-pivot))
    obj.location = (0, 0, 0)
    bpy.ops.object.shade_smooth()
    path = os.path.join(out_dir, name + ".glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True,
                              export_image_format="JPEG", export_jpeg_quality=88)
    size = hi - lo
    print(f"ROCK {name}: {tri_count(obj)} tris, size {size.x:.2f} x {size.y:.2f} x {size.z:.2f} m")


for sid in SOURCES:
    clear()
    bpy.ops.import_scene.gltf(filepath=os.path.join(src_dir, sid, sid + "_1k.gltf"))
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    # Drop parents/empties so transforms bake cleanly.
    for o in meshes:
        if o.parent:
            mw = o.matrix_world.copy()
            o.parent = None
            o.matrix_world = mw
    if len(meshes) == 1:
        process(meshes[0], sid)
    else:
        for i, o in enumerate(sorted(meshes, key=lambda m: m.name)):
            for other in meshes:
                other.select_set(False)
            process(o, f"{sid}_{i}")
