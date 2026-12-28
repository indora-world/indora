# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""A vented road helmet, modelled here, and how it replaces the generated one
(used by tools/blender_actors.py). Lengths in metres, the figure stands in its
rest pose and looks along -y."""
import math

import bmesh
import bpy
import numpy as np

from blender_vehicles import raster_positions, read

# Lines of the cage from ear to ear and from front to back, both -1..1. A vent is
# a cell column between two of them: (column, first row, last row), and mirrored.
ACROSS = [-1, -.87, -.73, -.59, -.45, -.32, -.19, -.065, .065, .19, .32, .45, .59, .73, .87, 1]
ALONG = [-1, -.88, -.72, -.44, -.16, -.02, .12, .38, .64, .82, .93, 1]
VENTS = [(7, 2, 3), (7, 6, 7), (5, 1, 4), (5, 6, 8), (3, 2, 4), (3, 6, 8), (1, 3, 4), (1, 6, 7)]
WALL = 0.019
PATCH = 64                        # texels of each of the two plain colours in a 2048 map


def surface(u: float, v: float, size: dict) -> tuple[float, float, float]:
    """A point of the shell: the square (u, v) becomes a disc, the disc a dome."""
    v += 0.10 * u * u * (1 - v * v)                       # vents sweep back at the sides
    x, y = u * math.sqrt(1 - v * v / 2), v * math.sqrt(1 - u * u / 2)
    r = min(math.hypot(x, y), 1.0)
    dx, dy = (x / r, y / r) if r > 1e-6 else (0.0, 0.0)
    a = r * math.pi / 2
    s = lambda t: t * t * (3 - 2 * t)
    rim = size["front"] + (size["side"] - size["front"]) * s(min(dy + 1, 1)) + (size["back"] - size["side"]) * s(max(dy, 0))
    length = size["ahead"] if dy < 0 else size["behind"]
    return (size["wide"] * math.sin(a) * dx, size["y"] + length * math.sin(a) * dy, rim + (size["top"] - rim) * math.cos(a) ** 0.80)


def shell(size: dict):
    """The helmet as a new object: material 0 = shell, 1 = the dark foam inside."""
    nu, nv = len(ACROSS), len(ALONG)
    holes = {(c, r) for c0, a, b in VENTS for r in range(a, b + 1) for c in (c0, nu - 2 - c0)}
    verts = [surface(u, v, size) for v in ALONG for u in ACROSS]
    faces = [(r * nu + c, r * nu + c + 1, (r + 1) * nu + c + 1, (r + 1) * nu + c)
             for r in range(nv - 1) for c in range(nu - 1) if (c, r) not in holes]
    me = bpy.data.meshes.new("helmet")
    me.from_pydata(verts, [], faces)
    ob = bpy.data.objects.new("helmet", me)
    bpy.context.scene.collection.objects.link(ob)
    for k in ("shell", "foam"):
        me.materials.append(bpy.data.materials.new(k))
    wall = ob.modifiers.new("wall", "SOLIDIFY")
    wall.thickness = WALL
    wall.offset = -1
    wall.use_even_offset = True
    wall.material_offset = wall.material_offset_rim = 1
    round_ = ob.modifiers.new("round", "SUBSURF")
    round_.levels = round_.render_levels = 2
    bpy.context.view_layer.objects.active = ob
    for m in ("wall", "round"):
        bpy.ops.object.modifier_apply(modifier=m)
    # A closed dark cap inside: nobody looks through the vents onto the scalp or the sky.
    n = len(ob.data.vertices)
    inner = dict(size, wide=size["wide"] - 0.015, ahead=size["ahead"] - 0.015, behind=size["behind"] - 0.015, top=size["top"] - 0.016,
                 front=size["front"] + 0.006, side=size["side"] + 0.006, back=size["back"] + 0.006)
    steps = [i / 10 - 1 for i in range(21)]
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    cap = [bm.verts.new(surface(u, v, inner)) for v in steps for u in steps]
    for i in range(20):
        for k in range(20):
            a = i * 21 + k
            bm.faces.new((cap[a], cap[a + 1], cap[a + 22], cap[a + 21])).material_index = 1
    bm.to_mesh(ob.data)
    bm.free()
    print("cap: %d points" % (len(ob.data.vertices) - n))
    for p in ob.data.polygons:
        p.use_smooth = True
    return ob


def free_patch(hit: np.ndarray, w: int, h: int, margin: int) -> tuple[int, int]:
    """Row and column of an unused w x h rectangle of a texture."""
    s = np.pad(hit.astype(np.int64).cumsum(0).cumsum(1), ((1, 0), (1, 0)))
    W, H = w + 2 * margin, h + 2 * margin
    used = s[H:, W:] - s[:-H, W:] - s[H:, :-W] + s[:-H, :-W]
    at = np.argwhere(used == 0)
    if not len(at):
        raise SystemExit("no free place in the texture for the helmet")
    return int(at[0][0]) + margin, int(at[0][1]) + margin


def replace(ob, co: np.ndarray, size: dict, texels: int) -> tuple[int, int]:
    """Takes the old helmet (the loose part with the highest point) off the figure and
    puts the new one on. Returns where in the texture its two colours belong."""
    me = ob.data
    _, inv = np.unique(np.round(co, 5), axis=0, return_inverse=True)
    inv = inv.ravel()
    e = inv[read(me.edges, "vertices", 2, np.int32)]
    part = np.arange(inv.max() + 1)
    while True:
        low = np.minimum(part[e[:, 0]], part[e[:, 1]])
        old = part.copy()
        np.minimum.at(part, e[:, 0], low)
        np.minimum.at(part, e[:, 1], low)
        part = part[part]
        if (part == old).all():
            break
    gone = part[inv] == part[inv[co[:, 2].argmax()]]
    if gone.sum() > len(co) / 2:
        raise SystemExit("the helmet is no loose part of this model")
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.verts.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[bm.verts[i] for i in np.flatnonzero(gone)], context="VERTS")
    bm.to_mesh(me)
    bm.free()
    _, hit = raster_positions(ob.data, co[~gone], texels)
    row, col = free_patch(hit, 2 * PATCH, PATCH, 16)
    new = shell(size)
    new.data.transform(ob.matrix_world.inverted())
    new.matrix_world = ob.matrix_world.copy()
    uv = new.data.uv_layers.new(name=ob.data.uv_layers.active.name)
    for p in new.data.polygons:
        at = ((col + PATCH * (0.5 + p.material_index)) / texels, 1 - (row + PATCH * 0.5) / texels)
        for i in p.loop_indices:
            uv.data[i].uv = at
        p.material_index = 0
    new.data.materials.clear()
    head = next(g.name for g in ob.vertex_groups if g.name.endswith("Head"))
    new.vertex_groups.new(name=head).add(range(len(new.data.vertices)), 1.0, "REPLACE")
    count = len(new.data.polygons)
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    new.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.join()
    print("helmet: %d points off, %d faces on, colours at %d, %d" % (gone.sum(), count, row, col))
    return row, col


def paint(im: np.ndarray, at: tuple[int, int], texels: int, shell_, foam) -> None:
    """Fills the two patches of a texture map (a margin around them too, for the mipmaps)."""
    k = im.shape[0] / texels
    r, c, p, m = at[0] * k, at[1] * k, PATCH * k, 12 * k
    im[int(r - m):int(r + p + m), int(c - m):int(c + p)] = shell_
    im[int(r - m):int(r + p + m), int(c + p):int(c + 2 * p + m)] = foam
