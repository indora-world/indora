# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Turns the generated boats (tools/meshy.py) and the downloaded water toys
(assets-src/sketchfab, CC BY, see assets-src/manifest.json) into game models.

    blender -b --factory-startup -P tools/blender_boats.py -- [--views DIR] [NAME ...]

Reads assets-src/meshy/<name>/<name>_model.glb and writes
game/assets/boats/<name>.glb (toys: assets/water): one still mesh, metres, the length along Godot's z
(Blender y), the keel on z = 0 and the middle at the origin, textures as WebP.
--views writes pictures from the side and from above with a 0.5 m ruler, to
place the paddlers (game/scripts/water/boat_model.gd).
"""
import math
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets-src" / "meshy"
TOYS = ROOT / "assets-src" / "sketchfab"
OUT = ROOT / "game" / "assets" / "boats"

# length in metres; turn: degrees about the vertical after the long axis is on y.
MODELS = {
    "kayak": {"length": 3.5, "turn": 180.0, "texture": 1024},
    "raft": {"length": 4.3, "turn": 0.0, "texture": 1024},
    "canoe": {"length": 4.5, "turn": 0.0, "texture": 2048},
    "mallard": {"length": 0.55, "turn": 180.0, "pitch": -90.0, "texture": 512, "toy": True, "faces": 6000},
    "duckling": {"length": 0.24, "turn": 180.0, "texture": 512, "toy": True},
    "rubber_duck": {"length": 4.2, "turn": 180.0, "texture": 512, "toy": True, "faces": 10000},
    "duck_float": {"length": 1.7, "turn": 90.0, "texture": 512, "toy": True},
}


def load(name: str, spec: dict):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    toy = spec.get("toy", False)
    bpy.ops.import_scene.gltf(filepath=str(TOYS / name / f"{name}.glb" if toy else SRC / name / f"{name}_model.glb"))
    for o in bpy.context.scene.objects:
        if o.type == "ARMATURE":
            o.data.pose_position = "REST"       # they float: no walking
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH" and o.users_collection and not o.name.startswith("Icosphere")]
    graph = bpy.context.evaluated_depsgraph_get()
    for o in meshes:
        if any(m.type == "ARMATURE" for m in o.modifiers):
            o.data = bpy.data.meshes.new_from_object(o.evaluated_get(graph))
            o.modifiers.clear()
        world = o.matrix_world.copy()
        o.parent = None
        o.matrix_world = world
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    ob = bpy.context.view_layer.objects.active
    ob.data.transform(ob.matrix_world)
    ob.matrix_world = Matrix.Identity(4)
    # The long side of the hull goes along y.
    xs = [v.co.x for v in ob.data.vertices]
    ys = [v.co.y for v in ob.data.vertices]
    if not toy and max(xs) - min(xs) > max(ys) - min(ys):
        ob.data.transform(Matrix.Rotation(math.radians(90.0), 4, "Z"))
    if spec.get("pitch"):
        ob.data.transform(Matrix.Rotation(math.radians(spec["pitch"]), 4, "X"))
    if spec["turn"]:
        ob.data.transform(Matrix.Rotation(math.radians(spec["turn"]), 4, "Z"))
    lo = Vector([min(v.co[k] for v in ob.data.vertices) for k in range(3)])
    hi = Vector([max(v.co[k] for v in ob.data.vertices) for k in range(3)])
    ob.data.transform(Matrix.Translation((-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, -lo.z)))
    ob.data.transform(Matrix.Scale(spec["length"] / (hi.y - lo.y), 4))
    ob.name = name
    return ob


def build(name: str, spec: dict) -> None:
    ob = load(name, spec)
    for img in bpy.data.images:
        if img.size[0] > spec["texture"]:
            img.scale(spec["texture"], spec["texture"])
            img.pack()
    if spec.get("faces") and len(ob.data.polygons) > spec["faces"]:
        bpy.context.view_layer.objects.active = ob
        mod = ob.modifiers.new("less", "DECIMATE")
        mod.ratio = spec["faces"] / len(ob.data.polygons)
        bpy.ops.object.modifier_apply(modifier=mod.name)
    out = OUT.parent / "water" if spec.get("toy") else OUT
    out.mkdir(parents=True, exist_ok=True)
    for o in list(bpy.context.scene.objects):
        if o != ob:
            bpy.data.objects.remove(o)
    bpy.ops.export_scene.gltf(filepath=str(out / f"{name}.glb"), export_format="GLB",
                              export_image_format="WEBP", export_image_quality=86, export_animations=False)
    hi = [max(v.co[k] for v in ob.data.vertices) for k in range(3)]
    print(f"BOAT {name}: {2 * hi[0]:.2f} wide, {2 * hi[1]:.2f} long, {hi[2]:.2f} high, {len(ob.data.polygons)} faces")


def views(name: str, spec: dict, folder: Path) -> None:
    ob = load(name, spec)
    s = bpy.context.scene
    s.render.engine = "BLENDER_WORKBENCH"
    s.display.shading.light = "STUDIO"
    s.display.shading.color_type = "TEXTURE"
    s.render.resolution_x, s.render.resolution_y = 900, 600
    s.render.film_transparent = False
    bpy.context.view_layer.update()
    size = max(ob.dimensions)
    mid = ob.dimensions.z / 2
    for view, loc, rot in (("side", (12.0, 0.0, mid), (90, 0, 90)), ("top", (0.0, 0.0, 12.0), (0, 0, 90))):
        cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
        cam.data.type = "ORTHO"
        cam.data.ortho_scale = size * 1.15
        cam.location = loc
        cam.rotation_euler = [math.radians(a) for a in rot]
        s.collection.objects.link(cam)
        s.camera = cam
        s.render.filepath = str(folder / f"{name}_{view}.png")
        bpy.ops.render.render(write_still=True)


def main() -> None:
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    folder = None
    if args[:1] == ["--views"]:
        folder = Path(args[1])
        args = args[2:]
    for name in args or MODELS:
        if folder:
            views(name, MODELS[name], folder)
        else:
            build(name, MODELS[name])


main()
