# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""A racing single scull: the hull, the slide rails, the foot stretcher and the two
carbon riggers with the oarlocks. The seat and the oars move, so the game builds
those (game/scripts/water/boat_avatar.gd).

    blender -b --factory-startup -P tools/blender_scull.py -- [--code] [--views DIR]

The hull is the one generated for this (assets-src/meshy/scull/scull_model.glb,
Meshy image to 3D from a text prompt: a glossy white shell with a red stripe, the
bow ball and the fin). It comes with shoes, a stretcher and a seat moulded into the
cockpit, much too big for the game's rower: those are cut away and replaced by the
parts built here. It is squeezed to a racing shape and thinned to 40 000 faces,
the textures to 2048. Without that file, or with --code, the hull is modelled in
code instead (8.2 m, blue deck, no textures).

Writes game/assets/boats/scull.glb: metres, the fin's tip on z = 0 (the hull's
keel at 0.02), the middle at the origin, the bow on +y (Godot's -z). The oarlock
pins stand at x = +-0.80, y = -0.35 (1.6 m between them), the gate's middle at
z = 0.335; the foot stretcher is at y = -0.62.
--views writes pictures from the side, from above, from the stern and the cockpit.
"""
import math
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "game" / "assets" / "boats"

MESHY = ROOT / "assets-src" / "meshy" / "scull" / "scull_model.glb"
# The generated hull: length (m), the squeeze across and in height, faces, texture size, and the
# loose parts inside the cockpit to cut away (those that lie between these two y), and the ones
# between the "lining" y that are the cockpit's lining.
SHAPE = {"length": 6.5, "beam": 0.85, "depth": 0.85, "faces": 40000, "texture": 2048, "cut": (-0.55, 0.30), "lining": (-1.0, 0.70)}
FLOOR = 0.07                    # the generated cockpit's floor, above the fin's tip
LENGTH = 8.2                    # the hull built in code; set to the generated one's when that is used
HALF = LENGTH / 2
BEAM = 0.165                    # half width at the gunwale, amidships
COCKPIT = (-0.85, 0.80)         # y of the open part of the deck
OARLOCK = Vector((0.80, -0.35, 0.27))
LEFT_LIFT = 0.025               # the pin at +x (the rower's left) stands higher: the handles pass over each other
STRETCHER_Y = -0.62


def srgb(r: float, g: float, b: float) -> tuple[float, float, float]:
    """The colour as the game shows it -> Blender's linear value."""
    return tuple(((c + 0.055) / 1.055) ** 2.4 if c > 0.04045 else c / 12.92 for c in (r, g, b))


# index -> (name, colour, roughness, metallic)
MATERIALS = [
    ("hull", srgb(0.94, 0.94, 0.92), 0.22, 0.0),
    ("deck", srgb(0.04, 0.22, 0.62), 0.22, 0.0),
    ("carbon", srgb(0.05, 0.05, 0.06), 0.35, 0.0),
    ("metal", srgb(0.72, 0.74, 0.77), 0.28, 0.9),
    ("floor", srgb(0.12, 0.13, 0.15), 0.7, 0.0),
    ("ball", srgb(0.92, 0.12, 0.06), 0.4, 0.0),
    ("plate", srgb(0.17, 0.18, 0.20), 0.4, 0.5),
]
HULL, DECK, CARBON, METAL, FLOOR_COL, BALL, PLATE = range(len(MATERIALS))


def make_materials() -> list:
    out = []
    for name, col, rough, metal in MATERIALS:
        m = bpy.data.materials.new(name)
        m.use_nodes = True
        bsdf = m.node_tree.nodes["Principled BSDF"]
        bsdf.inputs["Base Color"].default_value = (*col, 1.0)
        bsdf.inputs["Roughness"].default_value = rough
        bsdf.inputs["Metallic"].default_value = metal
        m.diffuse_color = (*col, 1.0)
        out.append(m)
    return out


def object_of(name: str, bm: bmesh.types.BMesh, mats: list):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for m in mats:
        me.materials.append(m)
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


# --- The hull -------------------------------------------------------------------------

def section(y: float) -> tuple[float, float, float, float]:
    """Half width, keel, gunwale and crown heights at y."""
    t = abs(y) / HALF
    b = 0.014 + (BEAM - 0.014) * (1.0 - t ** 2.6) ** 0.6
    keel = 0.10 * max(0.0, (t - 0.45) / 0.55) ** 2
    gun = 0.195 - 0.055 * t * t
    crown = 0.035 * (1.0 - t * t)
    return b, keel, gun, crown


def hull(mats: list):
    bm = bmesh.new()
    deck_n, side_n = 4, 8
    stations = int(LENGTH / 0.1) + 1
    rings: list[list] = []
    flat: list[list[bool]] = []
    for s in range(stations):
        y = -HALF + s * LENGTH / (stations - 1)
        b, keel, gun, crown = section(y)
        deck = [Vector((b * k / deck_n, y, gun + crown * (1.0 - (k / deck_n) ** 2))) for k in range(deck_n + 1)]
        # The gunwale is a hard crease: the side starts with a point of its own.
        side = []
        for j in range(side_n + 1):
            th = (side_n - j) / side_n * math.pi / 2
            side.append(Vector((b * math.sin(th), y, keel + (gun - keel) * (1.0 - math.cos(th)))))
        ring = deck + side + [Vector((-p.x, p.y, p.z)) for p in reversed(side[:-1])] \
            + [Vector((-p.x, p.y, p.z)) for p in reversed(deck[1:])]
        flags = [True] * len(deck) + [False] * len(side) + [False] * (len(side) - 1) + [True] * (len(deck) - 1)
        rings.append([bm.verts.new(p) for p in ring])
        flat.append(flags)
    n = len(rings[0])
    for s in range(stations - 1):
        y_mid = -HALF + (s + 0.5) * LENGTH / (stations - 1)
        for i in range(n):
            j = (i + 1) % n
            if (rings[s][i].co - rings[s][j].co).length < 1e-7:
                continue                          # the crease: no face between its two points
            deck = flat[s][i] and flat[s][j]
            if deck and COCKPIT[0] < y_mid < COCKPIT[1]:
                continue                          # the open cockpit
            f = bm.faces.new((rings[s][i], rings[s][j], rings[s + 1][j], rings[s + 1][i]))
            f.material_index = DECK if deck else HULL
            f.smooth = True
    for end, rev in ((0, False), (stations - 1, True)):
        ring = rings[end][::-1] if rev else rings[end]
        f = bm.faces.new(ring)
        f.material_index = HULL
    bm.normal_update()
    # The faces should look outwards: the side at the gunwale gets +x on the right.
    sample = min(bm.faces, key=lambda f: abs(f.calc_center_median().y) + abs(f.calc_center_median().x - BEAM) * 4)
    if sample.normal.x < 0:
        bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
    ob = object_of("hull", bm, mats)
    wall = ob.modifiers.new("wall", "SOLIDIFY")
    wall.thickness = 0.007
    wall.offset = -1.0
    wall.use_even_offset = True
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.modifier_apply(modifier="wall")
    return ob


def meshy_hull(liner):
    """The generated hull as one mesh with its textures, bow on +y, fin's tip on z = 0.
    The cockpit's lining (floor, walls, ends) gets the plain black material `liner`: its
    texture shows pale patches where the shoes were."""
    bpy.ops.import_scene.gltf(filepath=str(MESHY))
    ob = next(o for o in bpy.context.scene.objects if o.type == "MESH")
    ob.parent = None
    ob.data.transform(ob.matrix_world)
    ob.matrix_world = Matrix.Identity(4)
    me = ob.data
    xs = [v.co.x for v in me.vertices]
    ys = [v.co.y for v in me.vertices]
    if max(xs) - min(xs) > max(ys) - min(ys):
        me.transform(Matrix.Rotation(math.radians(-90.0), 4, "Z"))
    lo = Vector([min(v.co[k] for v in me.vertices) for k in range(3)])
    hi = Vector([max(v.co[k] for v in me.vertices) for k in range(3)])
    me.transform(Matrix.Translation((-(lo.x + hi.x) / 2, -(lo.y + hi.y) / 2, -lo.z)))
    me.transform(Matrix.Scale(SHAPE["length"] / (hi.y - lo.y), 4))
    me.transform(Matrix.Diagonal((SHAPE["beam"], 1.0, SHAPE["depth"], 1.0)))
    if min(me.vertices, key=lambda v: v.co.z).co.y > 0.0:          # the fin is at the stern
        me.transform(Matrix.Rotation(math.pi, 4, "Z"))
    # The loose parts in the cockpit's middle are the shoes, the stretcher and the seat.
    bm = bmesh.new()
    bm.from_mesh(me)
    me.materials.append(liner)
    black = len(me.materials) - 1
    seen: set[int] = set()
    cut: list = []
    lining: set[int] = set()
    for v in bm.verts:
        if v.index in seen:
            continue
        seen.add(v.index)
        part, stack = [], [v]
        while stack:
            a = stack.pop()
            part.append(a)
            for e in a.link_edges:
                b = e.other_vert(a)
                if b.index not in seen:
                    seen.add(b.index)
                    stack.append(b)
        near, far = min(p.co.y for p in part), max(p.co.y for p in part)
        if SHAPE["cut"][0] < near and far < SHAPE["cut"][1]:
            cut += part
        elif SHAPE["lining"][0] < near and far < SHAPE["lining"][1]:
            lining.update(p.index for p in part)
    for f in bm.faces:
        if f.verts[0].index in lining:
            f.material_index = black
    bmesh.ops.delete(bm, geom=cut, context="VERTS")
    bm.to_mesh(me)
    bm.free()
    for img in bpy.data.images:
        if img.size[0] > SHAPE["texture"]:
            img.scale(SHAPE["texture"], SHAPE["texture"])
            img.pack()
    bpy.context.view_layer.objects.active = ob
    if len(me.polygons) > SHAPE["faces"]:
        mod = ob.modifiers.new("less", "DECIMATE")
        mod.ratio = SHAPE["faces"] / len(me.polygons)
        bpy.ops.object.modifier_apply(modifier=mod.name)
    global LENGTH, HALF, BEAM
    LENGTH = SHAPE["length"]
    HALF = LENGTH / 2
    BEAM = 0.215                                                   # where the riggers meet the deck
    return ob


# --- The rest ---------------------------------------------------------------------------

class Parts:
    """Boxes and tubes in one mesh."""

    def __init__(self) -> None:
        self.bm = bmesh.new()

    def box(self, centre, size, mat: int, turn=(0.0, 0.0, 0.0)) -> None:
        geo = bmesh.ops.create_cube(self.bm, size=1.0)
        verts = geo["verts"]
        m = Matrix.Translation(Vector(centre)) @ Matrix.Rotation(turn[2], 4, "Z") @ Matrix.Rotation(turn[1], 4, "Y") \
            @ Matrix.Rotation(turn[0], 4, "X") @ Matrix.Diagonal((*size, 1.0))
        bmesh.ops.transform(self.bm, matrix=m, verts=verts)
        self._paint(verts, mat)

    def tube(self, a, b, radius: float, mat: int, segments: int = 8) -> None:
        a, b = Vector(a), Vector(b)
        axis = b - a
        geo = bmesh.ops.create_cone(self.bm, cap_ends=True, cap_tris=False, segments=segments, radius1=radius,
                                    radius2=radius, depth=axis.length)
        verts = geo["verts"]
        q = Vector((0.0, 0.0, 1.0)).rotation_difference(axis.normalized())
        bmesh.ops.transform(self.bm, matrix=Matrix.Translation((a + b) / 2) @ q.to_matrix().to_4x4(), verts=verts)
        self._paint(verts, mat)

    def ball(self, centre, radius: float, mat: int) -> None:
        geo = bmesh.ops.create_uvsphere(self.bm, u_segments=14, v_segments=8, radius=radius)
        bmesh.ops.translate(self.bm, vec=Vector(centre), verts=geo["verts"])
        self._paint(geo["verts"], mat)

    def _paint(self, verts, mat: int) -> None:
        for f in {f for v in verts for f in v.link_faces}:
            f.material_index = mat
            f.smooth = False


def parts(mats: list, generated: bool):
    p = Parts()
    # Where the cockpit's floor is, and how wide the stretcher may be.
    rise = FLOOR - 0.042 if generated else 0.0
    wide = 0.34 if generated else 0.42
    if not generated:
        p.box((0.0, (COCKPIT[0] + COCKPIT[1]) / 2, 0.036), (0.15, COCKPIT[1] - COCKPIT[0] - 0.1, 0.012), FLOOR_COL)
    if generated:
        # The shoes pierced the generated floor and walls: a mat over the holes, and the stretcher's side rails.
        p.box((0.0, -0.125, FLOOR + 0.004), (0.29, 0.90, 0.008), CARBON)
        for side in (-0.19, 0.19):
            p.box((side, -0.36, 0.205), (0.03, 0.36, 0.09), CARBON)
    # Slide rails and their ends.
    for side in (-0.085, 0.085):
        p.box((side, 0.1, 0.062 + rise), (0.016, 0.98, 0.022), METAL)
    for y in (-0.38, 0.58):
        p.box((0.0, y, 0.05 + rise), (0.19, 0.03, 0.02), METAL)
    # The foot stretcher: a plate leaning back, with a heel rail and the two shoes' straps.
    p.box((0.0, STRETCHER_Y, 0.13 + rise), (wide, 0.012, 0.22), PLATE, turn=(math.radians(-32.0), 0.0, 0.0))
    p.box((0.0, STRETCHER_Y + 0.07, 0.035 + rise), (0.30, 0.05, 0.03), CARBON)
    for x in (-0.12, 0.12):
        p.box((x, STRETCHER_Y + 0.025, 0.11 + rise), (0.10, 0.035, 0.09), CARBON, turn=(math.radians(-32.0), 0.0, 0.0))
    # The two riggers: a triangle of carbon tubes out to each oarlock.
    base = BEAM + 0.005 if generated else 0.17
    low = 0.235 if generated else 0.195                       # the gunwale's height
    for s in (-1.0, 1.0):
        pin = Vector((OARLOCK.x * s, OARLOCK.y, OARLOCK.z + (LEFT_LIFT if s > 0 else 0.0)))
        for dy in (0.55, -0.55):
            p.tube((s * base, OARLOCK.y + dy, low), pin - Vector((0.0, 0.0, 0.02)), 0.0125, CARBON)
        p.tube((s * base, OARLOCK.y + 0.55, low - 0.005), (s * base, OARLOCK.y - 0.55, low - 0.005), 0.011, CARBON)
        p.tube((s * 0.50, OARLOCK.y, low + 0.005), pin - Vector((0.0, 0.0, 0.02)), 0.010, CARBON)
        p.tube((s * base, OARLOCK.y, low - 0.005), (s * 0.50, OARLOCK.y, low + 0.005), 0.010, CARBON)
        p.tube(pin - Vector((0.0, 0.0, 0.02)), pin + Vector((0.0, 0.0, 0.05)), 0.013, METAL, 10)    # the pin
        p.tube((pin.x, pin.y, pin.z + 0.05), (pin.x, pin.y, pin.z + 0.066), 0.02, METAL, 10)            # the gate's base
    if not generated:                                                # the generated hull has them
        p.box((0.0, -2.75, -0.05), (0.008, 0.30, 0.14), CARBON, turn=(0.0, 0.0, 0.0))
        p.ball((0.0, HALF + 0.015, section(HALF)[1] + 0.07), 0.022, BALL)
    return object_of("parts", p.bm, mats)


def build(generated: bool) -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    mats = make_materials()
    h = meshy_hull(mats[CARBON]) if generated else hull(mats)
    pp = parts(mats, generated)
    bpy.ops.object.select_all(action="DESELECT")
    h.select_set(True)
    pp.select_set(True)
    bpy.context.view_layer.objects.active = h
    bpy.ops.object.join()
    ob = bpy.context.view_layer.objects.active
    ob.name = "scull"
    xs = [v.co.x for v in ob.data.vertices]
    ys = [v.co.y for v in ob.data.vertices]
    zs = [v.co.z for v in ob.data.vertices]
    print(f"SCULL {max(xs) - min(xs):.2f} wide, {max(ys) - min(ys):.2f} long, z {min(zs):.2f}..{max(zs):.2f}, {len(ob.data.polygons)} faces")


def export() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(filepath=str(OUT / "scull.glb"), export_format="GLB", export_animations=False,
                              export_image_format="WEBP", export_image_quality=86)


def views(folder: Path) -> None:
    s = bpy.context.scene
    s.render.engine = "BLENDER_WORKBENCH"
    s.display.shading.light = "STUDIO"
    s.display.shading.color_type = "TEXTURE"
    s.render.resolution_x, s.render.resolution_y = 1400, 500
    big = LENGTH * 1.1
    for name, loc, rot, size in (("side", (14.0, 0.0, 0.3), (90, 0, 90), big), ("top", (0.0, 0.0, 14.0), (0, 0, 0), big),
                                 ("stern", (0.0, -7.0, 1.2), (80, 0, 0), 3.2), ("cockpit", (2.4, -1.2, 1.4), (70, 0, 55), 2.6)):
        cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
        cam.data.type = "ORTHO" if name in ("side", "top") else "PERSP"
        if cam.data.type == "ORTHO":
            cam.data.ortho_scale = size
        else:
            cam.data.lens = 40
        cam.location = loc
        cam.rotation_euler = [math.radians(a) for a in rot]
        s.collection.objects.link(cam)
        s.camera = cam
        s.render.filepath = str(folder / f"scull_{name}.png")
        bpy.ops.render.render(write_still=True)


def main() -> None:
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    generated = MESHY.exists() and "--code" not in args
    build(generated)
    if "--views" in args:
        folder = Path(args[args.index("--views") + 1])
        folder.mkdir(parents=True, exist_ok=True)
        views(folder)
    else:
        export()


main()
