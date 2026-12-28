# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name FantasyRealm
extends Node3D
## The enchanted realm on top of WorldBuilder's dressing: crystal outcrops and
## giant crystal spires, glowing mushrooms and giant mushroom trees, floating
## islands with trees and waterfalls, will-o'-wisps along the path, lily pads and
## lotus on the lake, elven arches over the road, the shrine's light, a dragon
## circling over the valley, and fireflies around the rider at dusk.
##
## Models: dragon "Dragon Flying Cycle" by RedCoreTimber and "Mushroom_ Tree" by
## Mahdi (both CC BY 4.0, Sketchfab); arch and buildings generated with Meshy.
## Everything else is built here in code.

const PROP := preload("res://shaders/magic_prop.gdshader")
const SPRITE := preload("res://shaders/glow_sprite.gdshader")
const ISLAND := preload("res://shaders/island.gdshader")
const FALLS := preload("res://shaders/waterfall.gdshader")
const DIR := "res://assets/fantasy/"
const BUILDINGS := "res://assets/buildings/"
const TEX := "res://assets/textures/"
const CRYSTAL_COLS := [Color(0.35, 0.95, 1.0), Color(0.7, 0.45, 1.0), Color(1.0, 0.5, 0.82), Color(0.45, 1.0, 0.72)]
const ARCH_WIDTH := 22.0    # metres across the pillars: the road and shoulders pass between them

var gen: WorldGen
var builder: WorldBuilder
var sky: SkyRig             # set by the game: glow and fireflies follow the light
var views := {}             # debug cameras: id -> [camera position, target]
var rng := RandomNumberGenerator.new()
var _t := 0.0
var _islands: Array[Dictionary] = []
var _dragon: Node3D
var _dragon_c := Vector3.ZERO
var _dragon_r := Vector2(760.0, 520.0)
var _dragon_alt := 300.0
var _fireflies: GPUParticles3D
var _glow_mats: Array[ShaderMaterial] = []
var _noise: NoiseTexture2D
var _island_mat: ShaderMaterial
var _quality := 2


func setup(world: WorldGen, b: WorldBuilder) -> void:
	gen = world
	builder = b
	rng.seed = 5150
	_noise = b.noise_tex
	_crystals()
	_glow_mushrooms()
	_mushroom_trees()
	_floating_islands()
	_wisps()
	_lily_pads()
	_shrine_light()
	_arches()
	_dragon_setup()
	_fireflies_setup()


func set_quality(q: int) -> void:
	_quality = q
	if _fireflies:
		_fireflies.amount = [220, 380, 600, 800][clampi(q, 0, 3)]


func _process(delta: float) -> void:
	_t += delta
	var dark := 0.0
	if sky:
		dark = 1.0 - smoothstep(-2.0, 14.0, sky.sun_elevation)
	for m in _glow_mats:
		m.set_shader_parameter("day_dim", lerpf(0.55, 1.15, dark))
	if builder.terrain_mat:
		builder.terrain_mat.set_shader_parameter("vein_glow", lerpf(0.35, 1.6, dark))
	if _island_mat:
		_island_mat.set_shader_parameter("vein_glow", lerpf(0.25, 1.2, dark))
	for isl in _islands:
		var n: Node3D = isl.node
		n.position = (isl.base as Vector3) + Vector3(0.0, sin(_t * TAU / float(isl.period) + float(isl.phase)) * float(isl.amp), 0.0)
	if _dragon:
		_fly_dragon()
	var cam := get_viewport().get_camera_3d()
	if _fireflies and cam:
		var c := cam.global_position
		_fireflies.global_position = Vector3(c.x, gen.height_at(c.x, c.z) + 2.5, c.z)
		_fireflies.amount_ratio = lerpf(0.18, 1.0, dark)


# --- Helpers ---------------------------------------------------------------------

func _prop_mat(crystal: bool, glow: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = PROP
	m.set_shader_parameter("crystal", crystal)
	m.set_shader_parameter("glow", glow)
	_glow_mats.append(m)
	return m


## Triangle facing `out`: Godot's front faces wind clockwise seen from the front,
## i.e. (b - a) x (c - a) points away from the viewer.
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, out: Vector3, em := Vector3.ZERO, col := Color.WHITE, flat := true) -> void:
	if (b - a).cross(c - a).dot(out) > 0.0:
		var t := b
		b = c
		c = t
		em = Vector3(em.x, em.z, em.y)
	var n := -(b - a).cross(c - a).normalized()
	var pts := [a, b, c]
	for i in 3:
		if flat:
			st.set_normal(n)
		st.set_color(col)
		st.set_uv2(Vector2(em[i], 0.0))
		st.add_vertex(pts[i])


func _add_multimesh(root: Node3D, mesh: Mesh, items: Array, view_range: float, shadows: bool) -> MultiMeshInstance3D:
	if items.is_empty():
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = items.size()
	for n in items.size():
		mm.set_instance_transform(n, items[n][0])
		mm.set_instance_color(n, items[n][1])
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.lod_bias = 4.0   # mushroom caps get corners with the coarser levels
	mmi.visibility_range_end = view_range
	mmi.visibility_range_end_margin = 50.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mmi)
	return mmi


## Buckets items into 512 m cells (view ranges are measured from each cell's box).
func _cells(items: Array, cell := 512.0) -> Dictionary:
	var out := {}
	for it: Array in items:
		var p: Vector3 = (it[0] as Transform3D).origin
		var key := Vector2i(int(floor(p.x / cell)), int(floor(p.z / cell)))
		if not out.has(key):
			out[key] = []
		out[key].append(it)
	return out


## Debug camera spot `dist` from the target with a clear line of sight (tries 24 directions).
func _vantage(target: Vector3, dist: float, up: float) -> Array:
	var best := Vector3.ZERO
	var best_clear := -INF
	for k in 24:
		var a := TAU * k / 24.0
		var cam := target + Vector3(cos(a) * dist, 0.0, sin(a) * dist)
		cam.y = maxf(target.y + up, gen.height_at(cam.x, cam.z) + 3.0)
		var clear := INF
		for i in range(1, 10):
			var q := cam.lerp(target, i / 10.0)
			clear = minf(clear, q.y - gen.height_at(q.x, q.z))
		clear -= (cam.y - target.y) * 0.05   # prefer lower, more natural spots
		if clear > best_clear:
			best_clear = clear
			best = cam
	return [best, target]


func _ground(x: float, z: float) -> Vector3:
	var g := Vector3(x, gen.height_at(x, z), z)
	gen.props.append(g)
	return g


func _ok_land(x: float, z: float, road_clear: float, max_slope := 0.35) -> bool:
	var y := gen.height_at(x, z)
	if y < WorldGen.WATER_LEVEL + 0.6 or gen.lake_distance(x, z) < 1.04 or gen.river_near(x, z, 1.5):
		return false
	if gen.road_distance(x, z) < road_clear or gen.near_site(x, z, 6.0):
		return false
	return 1.0 - gen.normal_at(x, z).y < max_slope


## Imported model: [mesh, transform from the scene root to the mesh, its box in root space].
func _model(path: String) -> Array:
	if not ResourceLoader.exists(path):
		return []
	var inst := (load(path) as PackedScene).instantiate() as Node3D
	var mi := inst.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var xf := Transform3D.IDENTITY
	var cur: Node = mi
	while cur != inst and cur is Node3D:
		xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	var out := [mi.mesh, xf, xf * mi.mesh.get_aabb()]
	inst.free()
	return out


# --- Crystals ----------------------------------------------------------------------

## Cluster of hexagonal crystals, ~1 m tall, base at y=0. UV2.x: glow (tips brightest).
func _crystal_mesh(seed: int, n: int, spread := 0.2) -> ArrayMesh:
	var r := RandomNumberGenerator.new()
	r.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in n:
		var h := 1.0 if k == 0 else r.randf_range(0.3, 0.75)
		var rad := h * r.randf_range(0.11, 0.17)
		var axis := Vector3(r.randf_range(-1, 1), 0.0, r.randf_range(-1, 1)).normalized()
		var tilt := Basis() if k == 0 else Basis(axis, deg_to_rad(r.randf_range(14.0, 48.0)))
		tilt = tilt * Basis(Vector3.UP, r.randf() * TAU)
		var base := Vector3.ZERO if k == 0 else Vector3(r.randf_range(-spread, spread), 0.0, r.randf_range(-spread, spread))
		base.y = -0.08
		var col := Color(1, 1, 1).lerp(Color(0.8, 0.86, 1.0), r.randf())
		var body := h * r.randf_range(0.7, 0.82)
		for i in 6:
			var a0 := TAU * i / 6.0
			var a1 := TAU * (i + 1) / 6.0
			var p0 := Vector3(cos(a0) * rad, 0.0, sin(a0) * rad)
			var p1 := Vector3(cos(a1) * rad, 0.0, sin(a1) * rad)
			var b0 := base + tilt * p0
			var b1 := base + tilt * p1
			var t0 := base + tilt * (p0 * 0.92 + Vector3(0, body, 0))
			var t1 := base + tilt * (p1 * 0.92 + Vector3(0, body, 0))
			var tip := base + tilt * Vector3(0, h, 0)
			var out := tilt * ((p0 + p1) * 0.5).normalized()
			_tri(st, b0, t0, t1, out, Vector3(0.05, 0.55, 0.55), col)
			_tri(st, b0, t1, b1, out, Vector3(0.05, 0.55, 0.05), col)
			_tri(st, t0, tip, t1, (out + tilt * Vector3.UP * 0.6).normalized(), Vector3(0.55, 1.0, 0.55), col)
	return st.commit()


func _crystals() -> void:
	var root := Node3D.new()
	root.name = "Crystals"
	add_child(root)
	var meshes: Array[ArrayMesh] = []
	for k in 4:
		var m := _crystal_mesh(900 + k, [5, 7, 4, 9][k])
		m.surface_set_material(0, _prop_mat(true, 1.6))
		meshes.append(m)
	var scatter := FastNoiseLite.new()
	scatter.seed = 77
	scatter.frequency = 0.006
	var items := []
	for m in meshes.size():
		items.append([])
	# Outcrops on rocky ground and in scree, in colour families by area.
	var spacing := 22.0
	var count := int(WorldGen.SIZE / spacing)
	for j in count:
		for i in count:
			var x := -WorldGen.HALF + (i + rng.randf()) * spacing
			var z := -WorldGen.HALF + (j + rng.randf()) * spacing
			var y := gen.height_at(x, z)
			if y < 8.0 or y > 650.0:
				continue
			var slope := 1.0 - gen.normal_at(x, z).y
			var cl := scatter.get_noise_2d(x, z) * 0.5 + 0.5
			var p := 0.05 * smoothstep(0.12, 0.3, slope) + 0.5 * smoothstep(0.72, 0.9, cl) * (0.3 + slope)
			if rng.randf() > p or not _ok_land(x, z, 10.0, 0.6):
				continue
			var size := rng.randf_range(0.8, 2.6) * (1.0 + 2.0 * pow(rng.randf(), 4.0))
			var up := Vector3.UP.lerp(gen.normal_at(x, z), 0.5).normalized()
			var basis := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, rng.randf() * TAU)
			var fam := int(floor(cl * 7.0 + x * 0.0004)) % CRYSTAL_COLS.size()
			var col: Color = (CRYSTAL_COLS[fam] as Color).lerp(Color(1, 1, 1), rng.randf_range(0.0, 0.25))
			items[rng.randi() % meshes.size()].append([Transform3D(basis.scaled(Vector3.ONE * size), Vector3(x, y - 0.1 * size, z)), col])
	# By the path: a cluster every few hundred metres, just off the verge.
	for rd in gen.roads:
		var s := rng.randf_range(60.0, 200.0)
		while s < rd.length - 30.0:
			var c := rd.sample(s)
			var t := rd.sample(s + 3.0) - rd.sample(s - 3.0)
			var right := Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			var q := c + right * side * rng.randf_range(9.0, 16.0)
			if _ok_land(q.x, q.z, 8.5, 0.5):
				var size := rng.randf_range(2.2, 4.5)
				var col: Color = CRYSTAL_COLS[rng.randi() % CRYSTAL_COLS.size()]
				var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * size)
				items[rng.randi() % meshes.size()].append([Transform3D(basis, _ground(q.x, q.z) - Vector3(0, 0.15, 0)), col])
				if not views.has("crystal"):
					views["crystal"] = [c - right * side * 4.0 + Vector3.UP * 2.0, q + Vector3.UP * 1.2]
			s += rng.randf_range(160.0, 320.0)
	for m in meshes.size():
		for cell: Array in _cells(items[m]).values():
			_add_multimesh(root, meshes[m], cell, 1100.0, false)
	# Giant spires on the mountainsides, seen from all over the valley.
	var spire := _crystal_mesh(4242, 6, 0.28)
	spire.surface_set_material(0, _prop_mat(true, 2.2))
	var placed := 0
	var tries := 0
	while placed < 14 and tries < 4000:
		tries += 1
		var a := rng.randf() * TAU
		var d := rng.randf_range(900.0, 1900.0)
		var x := gen.lake_cx + cos(a) * d
		var z := gen.lake_cz + sin(a) * d
		var y := gen.height_at(x, z)
		if y < 180.0 or y > 620.0 or gen.road_distance(x, z) < 70.0 or 1.0 - gen.normal_at(x, z).y > 0.45:
			continue
		var h := rng.randf_range(22.0, 48.0)
		var mi := MeshInstance3D.new()
		mi.mesh = _tinted(spire, CRYSTAL_COLS[placed % CRYSTAL_COLS.size()])
		mi.transform = Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * h), Vector3(x, y - 1.5, z))
		root.add_child(mi)
		if placed == 0:
			views["spire"] = _vantage(Vector3(x, y + h * 0.5, z), h * 3.5, h * 0.3)
		placed += 1


## Copy of a single-surface mesh with its vertex colours tinted (same material).
func _tinted(src: ArrayMesh, col: Color) -> ArrayMesh:
	var arrays := src.surface_get_arrays(0)
	var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	for i in cols.size():
		cols[i] = cols[i] * col
	arrays[Mesh.ARRAY_COLOR] = cols
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	m.surface_set_material(0, src.surface_get_material(0))
	return m


# --- Mushrooms ---------------------------------------------------------------------

## Glowing mushroom: pale stem, coloured cap, glowing gills and spots. ~0.5 m tall.
func _mushroom_mesh(cap: Color, seed: int) -> ArrayMesh:
	var r := RandomNumberGenerator.new()
	r.seed = seed
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var stem := Color(0.9, 0.88, 0.8)
	var seg := 8
	for m in r.randi_range(2, 4):
		var o := Vector3(r.randf_range(-0.25, 0.25), 0.0, r.randf_range(-0.25, 0.25)) if m > 0 else Vector3.ZERO
		var h := (0.5 if m == 0 else r.randf_range(0.22, 0.4))
		var cr := h * r.randf_range(0.45, 0.6)
		var sr := cr * 0.16
		var lean := Vector3(r.randf_range(-0.12, 0.12), 0.0, r.randf_range(-0.12, 0.12)) * h
		var top := o + Vector3(0, h, 0) + lean
		for i in seg:
			var a0 := TAU * i / seg
			var a1 := TAU * (i + 1) / seg
			var d0 := Vector3(cos(a0), 0, sin(a0))
			var d1 := Vector3(cos(a1), 0, sin(a1))
			# stem
			_tri(st, o + d0 * sr * 1.3, top + d0 * sr, top + d1 * sr, (d0 + d1) * 0.5, Vector3(0.1, 0.25, 0.25), stem, false)
			_tri(st, o + d0 * sr * 1.3, top + d1 * sr, o + d1 * sr * 1.3, (d0 + d1) * 0.5, Vector3(0.1, 0.25, 0.1), stem, false)
			# gills (underside, glowing)
			var rim0 := top + d0 * cr + Vector3(0, -0.02, 0)
			var rim1 := top + d1 * cr + Vector3(0, -0.02, 0)
			_tri(st, top + d0 * sr, rim0, rim1, Vector3.DOWN, Vector3(1.0, 1.0, 1.0), cap.lerp(Color(1, 1, 1), 0.4), false)
			_tri(st, top + d0 * sr, rim1, top + d1 * sr, Vector3.DOWN, Vector3(1.0, 1.0, 1.0), cap.lerp(Color(1, 1, 1), 0.4), false)
			# cap dome: two rings to the crown
			var mid0 := top + d0 * cr * 0.72 + Vector3(0, cr * 0.42, 0)
			var mid1 := top + d1 * cr * 0.72 + Vector3(0, cr * 0.42, 0)
			var crown := top + Vector3(0, cr * 0.6, 0)
			var spot := 0.85 if (i + m) % 3 == 0 else 0.3
			_tri(st, rim0, mid0, mid1, (d0 + d1) * 0.5 + Vector3.UP * 0.4, Vector3(0.3, spot, spot), cap, false)
			_tri(st, rim0, mid1, rim1, (d0 + d1) * 0.5 + Vector3.UP * 0.4, Vector3(0.3, spot, 0.3), cap, false)
			_tri(st, mid0, crown, mid1, Vector3.UP + (d0 + d1) * 0.2, Vector3(spot, 0.5, spot), cap, false)
	st.index()
	st.generate_normals()
	return st.commit()


func _glow_mushrooms() -> void:
	var root := Node3D.new()
	root.name = "Mushrooms"
	add_child(root)
	var caps := [Color(0.3, 0.9, 1.0), Color(0.75, 0.45, 1.0), Color(1.0, 0.62, 0.3)]
	var meshes: Array[ArrayMesh] = []
	for k in caps.size():
		var m := _mushroom_mesh(caps[k], 300 + k)
		m.surface_set_material(0, _prop_mat(false, 2.2))
		meshes.append(m)
	var items := [[], [], []]
	# Clusters on the forest floor in sight of the path.
	for rd in gen.roads:
		var s := 0.0
		while s < rd.length:
			s += rng.randf_range(25.0, 60.0)
			var c := rd.sample(s)
			var t := rd.sample(s + 3.0) - rd.sample(s - 3.0)
			var right := Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)
			var q := c + right * (1.0 if rng.randf() < 0.5 else -1.0) * rng.randf_range(7.0, 40.0)
			if gen.tree_density(q.x, q.z) < 0.18 and rng.randf() > 0.25:
				continue
			var kind := rng.randi() % caps.size()
			for n in rng.randi_range(4, 10):
				var p := q + Vector3(rng.randf_range(-3.0, 3.0), 0.0, rng.randf_range(-3.0, 3.0))
				if not _ok_land(p.x, p.z, 6.5, 0.45):
					continue
				var size := rng.randf_range(0.9, 2.6) * (1.6 if n == 0 else 1.0)
				var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * size)
				items[kind].append([Transform3D(basis, _ground(p.x, p.z) - Vector3(0, 0.03, 0)), Color(1, 1, 1) * rng.randf_range(0.85, 1.1)])
				if not views.has("mushroom"):
					views["mushroom"] = [c + Vector3.UP * 1.6 + (q - c).normalized() * 2.0, p + Vector3.UP * 0.3]
	for k in caps.size():
		for cell: Array in _cells(items[k]).values():
			_add_multimesh(root, meshes[k], cell, 240.0, false)


## Giant mushroom trees (Sketchfab model) in groves near the path.
func _mushroom_trees() -> void:
	var md := _model(DIR + "mushroom_tree.glb")
	if md.is_empty():
		return
	var mesh: Mesh = md[0]
	var xf: Transform3D = md[1]
	var box: AABB = md[2]
	var k := 1.0 / box.size.y                       # 1 m tall, base at y = 0
	var norm := Transform3D(Basis.from_scale(Vector3.ONE * k), Vector3(-box.get_center().x * k, -box.position.y * k, -box.get_center().z * k)) * xf
	var root := Node3D.new()
	root.name = "MushroomTrees"
	add_child(root)
	var items := []
	var groves := FastNoiseLite.new()
	groves.seed = 404
	groves.frequency = 0.004
	for rd in gen.roads:
		var s := rng.randf_range(100.0, 300.0)
		while s < rd.length:
			s += rng.randf_range(90.0, 220.0)
			var c := rd.sample(s)
			if groves.get_noise_2d(c.x, c.z) < 0.15:
				continue
			var t := rd.sample(s + 3.0) - rd.sample(s - 3.0)
			var right := Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)
			for n in rng.randi_range(1, 3):
				var q := c + right * (1.0 if rng.randf() < 0.5 else -1.0) * rng.randf_range(14.0, 45.0) + t.normalized() * rng.randf_range(-12.0, 12.0)
				if not _ok_land(q.x, q.z, 12.0, 0.3):
					continue
				var h := rng.randf_range(7.0, 14.0)
				var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * h)
				items.append([Transform3D(basis, _ground(q.x, q.z) - Vector3(0, 0.3, 0)) * norm, Color(1, 1, 1)])
				if not views.has("mushroom_tree"):
					views["mushroom_tree"] = [c - right * 6.0 + Vector3.UP * 2.0, q + Vector3.UP * h * 0.5]
	for cell: Array in _cells(items).values():
		_add_multimesh(root, mesh, cell, 1400.0, true)


# --- Floating islands --------------------------------------------------------------

## Island in local space: grassy top around y=0, a craggy underside of several
## hanging lobes (one big, a few smaller and offset) so it never reads as a cone.
## Returns [mesh, rim radii (per segment), segment count].
func _island_mesh(radius: float, depth: float, seed: int) -> Array:
	var nz := FastNoiseLite.new()
	nz.seed = seed
	nz.frequency = 0.06
	var seg := 48
	var rim: Array[float] = []
	for i in seg:
		var a := TAU * i / seg
		rim.append(radius * (0.78 + 0.34 * (nz.get_noise_2d(cos(a) * 30.0, sin(a) * 30.0) * 0.5 + 0.5)))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top_col := Color(1, 0, 0)
	var rock_col := Color(0, 0, 0)
	# Grassy top: rings from the centre to the rim.
	var top_rings := 6
	var rings: Array = []
	for j in range(1, top_rings + 1):
		var f := float(j) / top_rings
		var ring: Array[Vector3] = []
		for i in seg:
			var a := TAU * i / seg
			var rr := rim[i] * f
			var y := (1.0 - f * f) * radius * 0.07 + nz.get_noise_2d(cos(a) * rr, sin(a) * rr) * 1.2 * f
			ring.append(Vector3(cos(a) * rr, y, sin(a) * rr))
		rings.append(ring)
	var centre := Vector3(0, radius * 0.07, 0)
	for i in seg:
		var r0: Array = rings[0]
		_tri(st, centre, r0[i], r0[(i + 1) % seg], Vector3.UP, Vector3.ZERO, top_col, false)
	for j in rings.size() - 1:
		var ra: Array = rings[j]
		var rb: Array = rings[j + 1]
		for i in seg:
			var i1 := (i + 1) % seg
			_quad(st, ra[i], rb[i], rb[i1], ra[i1], Vector3.UP, top_col, top_col)
	# Main underside: hangs from the rim, bulges a little, then tapers unevenly.
	var rim_ring: Array = rings[rings.size() - 1]
	var under: Array = [rim_ring]
	var cols: Array = [top_col]
	var steps := 10
	for k in range(1, steps + 1):
		var t := float(k) / steps
		var ring: Array[Vector3] = []
		for i in seg:
			var a := TAU * i / seg
			var jag := 1.0 + 0.3 * nz.get_noise_2d(i * 7.0, k * 9.0) + 0.15 * nz.get_noise_2d(i * 23.0, k * 31.0)
			var bulge := 1.06 if k == 1 else 1.0
			var rr := rim[i] * pow(1.0 - t, 0.7) * jag * bulge
			var y := -1.2 - depth * 0.62 * pow(t, 1.1) + nz.get_noise_2d(i * 3.0 + 50.0, k * 5.0) * 3.0 * t
			ring.append(Vector3(cos(a) * rr, y, sin(a) * rr))
		under.append(ring)
		cols.append(rock_col)
	for j in under.size() - 1:
		var ra: Array = under[j]
		var rb: Array = under[j + 1]
		for i in seg:
			var i1 := (i + 1) % seg
			var mid: Vector3 = (ra[i] + rb[i1]) * 0.5
			_quad(st, ra[i], rb[i], rb[i1], ra[i1], Vector3(mid.x, mid.y + depth * 0.3, mid.z), cols[j], cols[j + 1])
	var last: Array = under[under.size() - 1]
	var tip := Vector3(0, -1.2 - depth * 0.66, 0)
	for i in seg:
		_tri(st, tip, last[i], last[(i + 1) % seg], Vector3.DOWN, Vector3.ZERO, rock_col, false)
	# Hanging lobes: smaller craggy spikes, one of them the deepest point.
	var r := RandomNumberGenerator.new()
	r.seed = seed
	for l in r.randi_range(3, 5):
		var la := r.randf() * TAU
		var ld := r.randf_range(0.1, 0.5) * radius
		var lr := radius * r.randf_range(0.22, 0.42)
		var ldep := depth * (r.randf_range(0.85, 1.05) if l == 0 else r.randf_range(0.45, 0.8))
		var c0 := Vector3(cos(la) * ld, -depth * 0.12, sin(la) * ld)
		_lobe(st, c0, lr, ldep, nz, l * 100 + 7, rock_col)
	st.index()
	st.generate_normals()
	return [st.commit(), rim, seg]


## A craggy downward spike starting at c0 (its top ring sits inside the island body).
func _lobe(st: SurfaceTool, c0: Vector3, radius: float, depth: float, nz: FastNoiseLite, off: int, col: Color) -> void:
	var seg := 14
	var steps := 7
	var prev: Array[Vector3] = []
	for k in steps + 1:
		var t := float(k) / steps
		var ring: Array[Vector3] = []
		var drift := Vector3(nz.get_noise_1d(off + 3.0) , 0.0, nz.get_noise_1d(off + 9.0)) * radius * 0.8 * t
		for i in seg:
			var a := TAU * i / seg
			var jag := 1.0 + 0.35 * nz.get_noise_2d(i * 11.0 + off, k * 13.0)
			var rr := radius * pow(1.0 - t, 0.9) * jag
			ring.append(c0 + drift + Vector3(cos(a) * rr, -depth * t + nz.get_noise_2d(i * 5.0, off + k * 7.0) * 1.5 * t, sin(a) * rr))
		if k > 0:
			for i in seg:
				var i1 := (i + 1) % seg
				var mid: Vector3 = (prev[i] + ring[i1]) * 0.5 - c0 - drift
				_quad(st, prev[i], ring[i], ring[i1], prev[i1], Vector3(mid.x, 0.15 * radius, mid.z), col, col)
		prev = ring
	var tip := prev[0]
	for p in prev:
		tip = tip + p
	tip = tip / float(prev.size() + 1) + Vector3(0, -depth * 0.08, 0)
	for i in seg:
		_tri(st, tip, prev[i], prev[(i + 1) % seg], Vector3.DOWN, Vector3.ZERO, col, false)


func _quad(st: SurfaceTool, a0: Vector3, b0: Vector3, b1: Vector3, a1: Vector3, out: Vector3, ca: Color, cb: Color) -> void:
	for tri: Array in [[a0, b0, b1, ca, cb, cb], [a0, b1, a1, ca, cb, ca]]:
		var p: Array = [tri[0], tri[1], tri[2]]
		var c: Array = [tri[3], tri[4], tri[5]]
		if (p[1] - p[0]).cross(p[2] - p[0]).dot(out) > 0.0:
			p = [p[0], p[2], p[1]]
			c = [c[0], c[2], c[1]]
		for i in 3:
			st.set_color(c[i])
			st.set_uv2(Vector2.ZERO)
			st.add_vertex(p[i])


func _floating_islands() -> void:
	var mat := ShaderMaterial.new()
	_island_mat = mat
	mat.shader = ISLAND
	mat.set_shader_parameter("rock_col", load(TEX + "rock_alpine/Color.jpg"))
	mat.set_shader_parameter("grass_col", load(TEX + "grass_lush/Color.jpg"))
	mat.set_shader_parameter("noise_tex", _noise)
	var falls_mat := ShaderMaterial.new()
	falls_mat.shader = FALLS
	falls_mat.set_shader_parameter("noise_tex", _noise)
	var hang := _crystal_mesh(777, 6, 0.3)
	hang.surface_set_material(0, _prop_mat(true, 2.0))
	var root := Node3D.new()
	root.name = "Islands"
	add_child(root)
	# [angle around the lake, distance, height above the ground, radius, falls]
	var plan := [[0.0, 0.0, 190.0, 46.0, true], [0.6, 1250.0, 210.0, 70.0, true], [1.7, 1500.0, 260.0, 38.0, false],
		[2.5, 1150.0, 230.0, 55.0, true], [3.4, 1700.0, 300.0, 80.0, false], [4.2, 1300.0, 200.0, 32.0, false],
		[5.0, 1600.0, 280.0, 60.0, true], [5.7, 900.0, 170.0, 26.0, false], [1.1, 2100.0, 320.0, 90.0, true]]
	for n in plan.size():
		var pl: Array = plan[n]
		var a: float = pl[0]
		var d: float = pl[1]
		var r: float = pl[3]
		var x := gen.lake_cx + cos(a) * d
		var z := gen.lake_cz + sin(a) * d * 0.8
		var ground := 0.0
		for k in 13:   # the island must clear everything below it
			var aa := TAU * k / 12.0
			var rr := 0.0 if k == 12 else r * 1.4
			ground = maxf(ground, gen.height_at(x + cos(aa) * rr, z + sin(aa) * rr))
		var depth := r * rng.randf_range(0.9, 1.4)
		var y := ground + float(pl[2]) + depth
		var md := _island_mesh(r, depth, 600 + n)
		var node := Node3D.new()
		node.name = "Island_%d" % n
		root.add_child(node)
		var mi := MeshInstance3D.new()
		mi.mesh = md[0]
		mi.material_override = mat
		node.add_child(mi)
		var rim: Array = md[1]
		var seg: int = md[2]
		# Trees on top (the realm's own colourful kinds), a few crystals hanging below.
		var trees := {}
		for k in int(r * r / 120.0) + 3:
			var ta := rng.randf() * TAU
			var i := int(ta / TAU * seg) % seg
			var tr := sqrt(rng.randf()) * float(rim[i]) * 0.78
			var f := tr / float(rim[i])
			var ty := (1.0 - f * f) * r * 0.07 - 0.3
			var conifer := rng.randf() < 0.25
			var kind := rng.randi() % (builder.conifer_meshes.size() if conifer else builder.broad_meshes.size())
			var key := ("c%d" if conifer else "b%d") % kind
			if not trees.has(key):
				trees[key] = []
			var sc := rng.randf_range(0.8, 1.3)
			trees[key].append([Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * sc), Vector3(cos(ta) * tr, ty, sin(ta) * tr)), Color.from_hsv(rng.randf(), 0.05, rng.randf_range(0.9, 1.1))])
		for key: String in trees:
			var mesh: Mesh = (builder.conifer_meshes if key.begins_with("c") else builder.broad_meshes)[int(key.substr(1))]
			var mm := _add_multimesh(node, mesh, trees[key], 4000.0, true)
			mm.visibility_range_end = 0.0
		var hangs := []
		for k in rng.randi_range(3, 7):
			var ha := rng.randf() * TAU
			var hr := rng.randf_range(0.15, 0.45) * r
			var ht := 1.0 - pow(hr / r, 1.0 / 0.7)   # underside ring at this radius
			var hy := -1.2 - depth * 0.62 * pow(ht, 1.1) + 1.5
			var hs := rng.randf_range(3.0, 8.0)
			hangs.append([Transform3D(Basis(Vector3.RIGHT, PI).scaled(Vector3.ONE * hs), Vector3(cos(ha) * hr, hy, sin(ha) * hr)), CRYSTAL_COLS[rng.randi() % CRYSTAL_COLS.size()]])
		var hm := _add_multimesh(node, hang, hangs, 4000.0, false)
		hm.visibility_range_end = 0.0
		if pl[4]:
			var fi := rng.randi() % seg
			var fa := TAU * fi / seg
			var fr := float(rim[fi]) * 0.97
			var lip := Vector3(cos(fa) * fr, 0.2, sin(fa) * fr)
			var fall_len := minf(y - ground - 10.0, rng.randf_range(90.0, 140.0))
			var falls := MeshInstance3D.new()
			falls.mesh = _falls_mesh(rng.randf_range(9.0, 15.0), fall_len, Vector3(cos(fa), 0.0, sin(fa)))
			var fm := falls_mat.duplicate() as ShaderMaterial
			fm.set_shader_parameter("length_m", fall_len)
			falls.material_override = fm
			falls.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			falls.position = lip
			node.add_child(falls)
		var base := Vector3(x, y, z)
		node.position = base
		_islands.append({node = node, base = base, phase = rng.randf() * TAU, period = rng.randf_range(40.0, 70.0), amp = rng.randf_range(1.5, 3.5)})
		if n == 0:
			views["island"] = [base + Vector3(r * 3.2, -depth * 0.3, r * 2.4), base + Vector3(0, -depth * 0.3, 0)]


## Ribbon falling from a lip: arcs outwards at first, then straight down, wider below.
func _falls_mesh(width: float, length: float, out: Vector3) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var side := out.cross(Vector3.UP).normalized()
	var rows := 24
	var prev_l := Vector3.ZERO
	var prev_r := Vector3.ZERO
	for k in rows + 1:
		var t := float(k) / rows
		var drop := length * t
		var fwd := out * (6.0 * sqrt(t) + 2.0 * t)
		var w := width * (1.0 + 0.9 * t)
		var c := fwd - Vector3(0, drop, 0)
		var l := c - side * w * 0.5
		var r := c + side * w * 0.5
		if k > 0:
			for tri: Array in [[prev_l, l, r, Vector2(0, (k - 1.0) / rows), Vector2(0, t), Vector2(1, t)], [prev_l, r, prev_r, Vector2(0, (k - 1.0) / rows), Vector2(1, t), Vector2(1, (k - 1.0) / rows)]]:
				for i in 3:
					st.set_normal(out)
					st.set_uv(tri[3 + i])
					st.add_vertex(tri[i])
		prev_l = l
		prev_r = r
	return st.commit()


# --- Wisps, lily pads, shrine -------------------------------------------------------

func _wisps() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	var m := ShaderMaterial.new()
	m.shader = SPRITE
	m.set_shader_parameter("drift", 1.2)
	m.set_shader_parameter("intensity", 3.0)
	_glow_mats.append(m)
	quad.material = m
	var cols := [Color(0.55, 1.0, 0.9), Color(0.75, 0.95, 0.5), Color(1.0, 0.85, 0.5), Color(0.85, 0.7, 1.0)]
	var items := []
	for rd in gen.roads:
		var s := rng.randf_range(0.0, 40.0)
		while s < rd.length:
			s += rng.randf_range(28.0, 55.0)
			var c := rd.sample(s)
			if gen.tree_density(c.x, c.z) < 0.22:
				continue
			var t := rd.sample(s + 3.0) - rd.sample(s - 3.0)
			var right := Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)
			var q := c + right * (1.0 if rng.randf() < 0.5 else -1.0) * rng.randf_range(6.5, 14.0)
			var g := _ground(q.x, q.z)
			var sc := rng.randf_range(0.5, 0.9)
			items.append([Transform3D(Basis.from_scale(Vector3.ONE * sc), g + Vector3.UP * rng.randf_range(1.1, 2.6)), cols[rng.randi() % cols.size()]])
			if not views.has("wisp"):
				views["wisp"] = [c + Vector3.UP * 1.8 - right * 3.0, g + Vector3.UP * 1.6]
	var root := Node3D.new()
	root.name = "Wisps"
	add_child(root)
	for cell: Array in _cells(items).values():
		_add_multimesh(root, quad, cell, 320.0, false)


func _lily_pads() -> void:
	var pad_st := SurfaceTool.new()
	pad_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var green := Color(0.1, 0.22, 0.07)
	var seg := 14
	for i in seg:
		var a0 := TAU * (i + 0.5) / (seg + 1)
		var a1 := TAU * (i + 1.5) / (seg + 1)
		_tri(pad_st, Vector3.ZERO, Vector3(cos(a0), 0.0, sin(a0)) * 0.5, Vector3(cos(a1), 0.0, sin(a1)) * 0.5, Vector3.UP, Vector3.ZERO, green)
	var pad := pad_st.commit()
	var pm := _prop_mat(false, 0.0)
	pad.surface_set_material(0, pm)
	var lotus_st := SurfaceTool.new()
	lotus_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var petal := Color(1.0, 0.7, 0.85)
	for ring in 2:
		for i in 8:
			var a := TAU * (i + 0.5 * ring) / 8.0
			var d := Vector3(cos(a), 0.0, sin(a))
			var s := d.cross(Vector3.UP)
			var lift := 0.55 + 0.35 * ring
			var len := 0.22 - 0.06 * ring
			var b := Vector3(0, 0.04, 0)
			var tip := b + (d * (1.0 - lift) + Vector3.UP * lift).normalized() * len
			var mid := b + d * len * 0.45 + Vector3.UP * len * 0.3
			_tri(lotus_st, b, mid + s * 0.06, tip, d + Vector3.UP, Vector3(0.2, 0.5, 1.0), petal, false)
			_tri(lotus_st, b, tip, mid - s * 0.06, d + Vector3.UP, Vector3(0.2, 1.0, 0.5), petal, false)
	lotus_st.index()
	lotus_st.generate_normals()
	var lotus := lotus_st.commit()
	lotus.surface_set_material(0, _prop_mat(false, 1.6))
	var pads := []
	var flowers := []
	var clump := FastNoiseLite.new()
	clump.seed = 12
	clump.frequency = 0.02
	var tries := 0
	while pads.size() < 2600 and tries < 120000:
		tries += 1
		var a := rng.randf() * TAU
		var f := rng.randf_range(0.8, 1.0)
		var x := gen.lake_cx + cos(a) * gen.lake_rx * f * 1.05
		var z := gen.lake_cz + sin(a) * gen.lake_rz * f * 1.05
		var depth := WorldGen.WATER_LEVEL - gen.height_at(x, z)
		if depth < 0.35 or depth > 3.0 or clump.get_noise_2d(x, z) < 0.1:
			continue
		var sc := rng.randf_range(0.7, 1.7)
		var p := Vector3(x, WorldGen.WATER_LEVEL + 0.02, z)
		var pad_col := Color(1, 1, 1).lerp(Color(1.5, 1.0, 0.6) if rng.randf() < 0.5 else Color(0.8, 1.15, 0.8), rng.randf() * 0.6)
		pads.append([Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * sc), p), pad_col * rng.randf_range(0.75, 1.1)])
		if rng.randf() < 0.14:
			var fc := Color(1, 1, 1) if rng.randf() < 0.5 else Color(1.0, 0.85, 0.95)
			flowers.append([Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(1.2, 1.8)), p + Vector3(rng.randf_range(-0.2, 0.2), 0.0, rng.randf_range(-0.2, 0.2))), fc])
			if not views.has("lotus"):
				var to_c := Vector3(gen.lake_cx - x, 0.0, gen.lake_cz - z).normalized()
				views["lotus"] = [p - to_c * 6.0 + Vector3.UP * 2.0, p]
	var root := Node3D.new()
	root.name = "LilyPads"
	add_child(root)
	for cell: Array in _cells(pads).values():
		_add_multimesh(root, pad, cell, 300.0, false)
	for cell: Array in _cells(flowers).values():
		_add_multimesh(root, lotus, cell, 300.0, false)


## Soft cyan light in the elven shrine (the chapel site that is not the summit).
func _shrine_light() -> void:
	for s in gen.sites:
		if s.kind != "chapel" or (s.pos as Vector3).is_equal_approx(gen.summit):
			continue
		var l := OmniLight3D.new()
		l.light_color = Color(0.5, 1.0, 0.95)
		l.light_energy = 3.0
		l.omni_range = 16.0
		l.shadow_enabled = false
		l.position = (s.pos as Vector3) + Vector3(0, 2.4, 0)
		add_child(l)
		views["shrine"] = _vantage((s.pos as Vector3) + Vector3.UP * 5.0, 30.0, 4.0)
	if gen.summit != Vector3.INF:
		views["castle"] = _vantage(gen.summit + Vector3(0, 16.0, 0), 95.0, 12.0)


# --- Arches over the path -----------------------------------------------------------

func _arches() -> void:
	var md := _model(BUILDINGS + "fantasy_arch.glb")
	if md.is_empty():
		return
	var inst := (load(BUILDINGS + "fantasy_arch.glb") as PackedScene).instantiate() as Node3D
	ActorMaterial.convert_tree(inst)
	var box: AABB = md[2]
	var wide_x := box.size.x >= box.size.z
	var k := ARCH_WIDTH / maxf(box.size.x, box.size.z)
	var placed: Array[Vector3] = []
	for ri: int in [0, 2, 1, 4, 5, 3, 6]:
		if ri >= gen.roads.size():
			continue
		var rd := gen.roads[ri]
		var s := rd.length * rng.randf_range(0.08, 0.2)
		var count := 0
		while s < rd.length - 60.0 and count < 2 and placed.size() < 8:
			s += 37.0
			var c := rd.sample(s)
			var a := rd.sample(s - 12.0)
			var b := rd.sample(s + 12.0)
			var f := Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()
			var right := f.cross(Vector3.UP)
			# Straight, gentle and level across: both pillars stand on ground at road height.
			var straight := f.dot(Vector3(c.x - a.x, 0.0, c.z - a.z).normalized()) > 0.995
			var hl := gen.height_at(c.x - right.x * ARCH_WIDTH * 0.45, c.z - right.z * ARCH_WIDTH * 0.45)
			var hr := gen.height_at(c.x + right.x * ARCH_WIDTH * 0.45, c.z + right.z * ARCH_WIDTH * 0.45)
			if not straight or absf(b.y - a.y) > 1.2 or absf(hl - c.y) > 0.9 or absf(hr - c.y) > 0.9:
				continue
			var near_other := false
			for q in placed:
				if q.distance_to(c) < 1400.0:
					near_other = true
			for st in gen.sites:
				if (st.pos as Vector3).distance_to(c) < 60.0:
					near_other = true
			if near_other:
				continue
			var arch := inst.duplicate() as Node3D
			add_child(arch)
			# The model's wide axis goes across the road.
			var yaw := atan2(-right.z, right.x) if wide_x else atan2(right.x, right.z)
			arch.transform = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * k), Vector3(c.x, minf(hl, hr) - 0.4, c.z) - Basis(Vector3.UP, yaw) * Vector3(box.get_center().x, box.position.y, box.get_center().z) * k)
			placed.append(c)
			count += 1
			if not views.has("arch"):
				views["arch"] = [c - f * 45.0 + Vector3.UP * 3.0, c + Vector3.UP * 9.0]
			s += 900.0
	inst.free()


# --- Dragon ------------------------------------------------------------------------

func _dragon_setup() -> void:
	var path := DIR + "dragon.glb"
	if not ResourceLoader.exists(path):
		return
	var inst := (load(path) as PackedScene).instantiate() as Node3D
	var box := AABB()
	var first := true
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var xf := Transform3D.IDENTITY
		var cur: Node = mi
		while cur != inst and cur is Node3D:
			xf = (cur as Node3D).transform * xf
			cur = cur.get_parent()
		var bb := xf * mi.get_aabb()
		box = bb if first else box.merge(bb)
		first = false
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var k := 30.0 / maxf(box.size.x, maxf(box.size.y, box.size.z))   # ~30 m wingspan
	inst.scale = Vector3.ONE * k
	inst.position = -box.get_center() * k
	_dragon = Node3D.new()
	_dragon.name = "Dragon"
	add_child(_dragon)
	_dragon.add_child(inst)
	var ap := inst.find_children("*", "AnimationPlayer", true, false)
	if not ap.is_empty():
		var p := ap[0] as AnimationPlayer
		var names := p.get_animation_list()
		if not names.is_empty():
			p.get_animation(names[0]).loop_mode = Animation.LOOP_LINEAR
			p.play(names[0])
			p.speed_scale = 0.8
	var c := gen.summit if gen.summit != Vector3.INF else Vector3(0, 150, -600)
	_dragon_c = Vector3((c.x + gen.lake_cx) * 0.5, 0.0, (c.z + gen.lake_cz) * 0.5)
	_dragon_alt = maxf(c.y + 150.0, 260.0)
	_fly_dragon()


func _dragon_pos(t: float) -> Vector3:
	var a := t * TAU / 170.0
	var p := _dragon_c + Vector3(cos(a) * _dragon_r.x, 0.0, sin(a) * _dragon_r.y)
	p.y = maxf(_dragon_alt + 40.0 * sin(a * 2.0), gen.height_at(p.x, p.z) + 110.0)
	return p


func _fly_dragon() -> void:
	var p := _dragon_pos(_t)
	var ahead := _dragon_pos(_t + 1.5)
	var fwd := (ahead - p).normalized()
	var flat := Vector3(fwd.x, 0.0, fwd.z).normalized()
	var turn := flat.cross(Vector3(_dragon_pos(_t + 4.0) - ahead).normalized()).y
	var basis := Basis.looking_at(fwd, Vector3.UP, true)
	basis = basis * Basis(Vector3.BACK, clampf(turn * 2.0, -0.3, 0.3))   # bank into the turn (model front is +Z)
	_dragon.transform = Transform3D(basis, p)
	views["dragon"] = [p - fwd * 60.0 + Vector3(0, 14.0, 0) + flat.cross(Vector3.UP) * 30.0, p]


# --- Fireflies ---------------------------------------------------------------------

func _fireflies_setup() -> void:
	var p := GPUParticles3D.new()
	p.name = "Fireflies"
	p.amount = 600
	p.lifetime = 9.0
	p.preprocess = 9.0
	p.local_coords = false
	p.visibility_aabb = AABB(Vector3(-110, -40, -110), Vector3(220, 80, 220))
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(75.0, 5.0, 75.0)
	pm.gravity = Vector3.ZERO
	pm.direction = Vector3.UP
	pm.spread = 180.0
	pm.initial_velocity_min = 0.1
	pm.initial_velocity_max = 0.5
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.5
	pm.turbulence_noise_scale = 3.0
	pm.scale_min = 0.16
	pm.scale_max = 0.3
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 0))
	fade.set_color(1, Color(1, 1, 1, 0))
	fade.add_point(0.2, Color(1, 1, 1, 1))
	fade.add_point(0.8, Color(1, 1, 1, 1))
	var ft := GradientTexture1D.new()
	ft.gradient = fade
	pm.color_ramp = ft
	var hues := Gradient.new()
	hues.set_color(0, Color(0.85, 1.0, 0.45))
	hues.set_color(1, Color(0.45, 1.0, 0.9))
	hues.add_point(0.5, Color(1.0, 0.85, 0.4))
	var ht := GradientTexture1D.new()
	ht.gradient = hues
	pm.color_initial_ramp = ht
	p.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(1, 1)
	var m := ShaderMaterial.new()
	m.shader = SPRITE
	m.set_shader_parameter("blink", true)
	m.set_shader_parameter("intensity", 4.0)
	quad.material = m
	p.draw_pass_1 = quad
	add_child(p)
	_fireflies = p
	set_quality(_quality)
