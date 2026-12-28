# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name TrailBuilder
extends RefCounted
## The mountain-bike trails: a trodden line that fades into the ground at its
## edges, with the roots and stones the wheels feel (WorldGen.Road.roots/stones)
## and what grows and lies along it: ferns, boulders, stumps, fallen wood.

const SHADER := preload("res://shaders/trail.gdshader")
const TEX := "res://assets/textures/"
const FOREST_DIR := "res://assets/forest/"
## Columns of the strip, metres off the centre line. The outer ones lie on the land.
const COLS: Array[float] = [-2.8, -2.0, -1.45, -1.0, -0.65, -0.32, 0.0, 0.32, 0.65, 1.0, 1.45, 2.0, 2.8]
const CHUNK := 60            # points per mesh: ~120 m, culled one by one
const CELL := 64.0           # metres: the dressing is batched per cell

var gen: WorldGen
var wb: WorldBuilder
var rng := RandomNumberGenerator.new()
var _verts := 0              # vertices in the mesh being built


func _init(builder: WorldBuilder) -> void:
	wb = builder
	gen = builder.gen
	rng.seed = 5150


func build(parent: Node3D) -> void:
	var root := Node3D.new()
	root.name = "Trails"
	parent.add_child(root)
	var mat := _material()
	for r in gen.roads.size():
		if gen.roads[r].surface == RidePhysics.SURFACE_TRAIL:
			_strip(root, r, mat)
	_dress(root)


func _material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.render_priority = -1   # under everything else that is see-through
	m.set_shader_parameter("noise_tex", wb.noise_tex)
	for layer in [["dirt", "trail_dirt"], ["rock", "trail_rock"]]:
		m.set_shader_parameter(layer[0] + "_col", load(TEX + layer[1] + "/Color.jpg"))
		m.set_shader_parameter(layer[0] + "_nrm", load(TEX + layer[1] + "/NormalGL.jpg"))
		m.set_shader_parameter(layer[0] + "_hgt", load(TEX + layer[1] + "/Height.png"))
	m.set_shader_parameter("litter_col", load(TEX + "forest_floor/Color.jpg"))
	m.set_shader_parameter("litter_nrm", load(TEX + "forest_floor/NormalGL.jpg"))
	if wb.fantasy:
		m.set_shader_parameter("dirt_tint", Color(0.86, 0.8, 0.82))
		m.set_shader_parameter("rock_tint", Color(0.82, 0.8, 0.88))
		m.set_shader_parameter("litter_tint", Color(0.62, 0.78, 0.6))
		m.set_shader_parameter("glow_amt", 0.8)
	elif wb.volcano:
		m.set_shader_parameter("dirt_tint", Color(0.82, 0.74, 0.7))
		m.set_shader_parameter("rock_tint", Color(0.7, 0.65, 0.62))
		m.set_shader_parameter("litter_tint", Color(0.62, 0.57, 0.5))
		m.set_shader_parameter("damp", 0.5)
	return m


## Strip mesh of trail r: the rows follow WorldGen.road_surface in the middle (what
## the wheels ride on) and the terrain mesh towards the edges, where it fades out.
## UV = metres off the centre, metres along; COLOR = woods, rockiness, fade at the ends.
func _strip(root: Node3D, r: int, mat: Material) -> void:
	var rd := gen.roads[r]
	var n := rd.points.size()
	var row := COLS.size()
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var cols := PackedColorArray()
	verts.resize(n * row)
	uvs.resize(n * row)
	cols.resize(n * row)
	var trims := [0.0, 0.0]
	for j: Dictionary in rd.joins:
		trims[int(j.end)] = gen.roads[int(j.road)].half_width
	var s := 0.0
	for k in n:
		if k > 0:
			s += rd.points[k].distance_to(rd.points[k - 1])
		var p := rd.points[k]
		var right := rd.right_at(k)
		var slope := 1.0 - gen.normal_at(p.x, p.z).y
		var woods := 0.0 if wb.volcano else smoothstep(0.0, 0.16, gen.forest_noise(p.x, p.z))
		var c := Color(woods, gen.rockiness(p.x, p.z, slope), smoothstep(0.0, 2.2, minf(s - trims[0] + 1.2, rd.length - s - trims[1] + 1.2)))
		for q in row:
			var lat := COLS[q]
			var v := p + right * lat
			var ground := gen.ground_at_mesh(v.x, v.z) + 0.02
			var w := smoothstep(0.7, 1.9, absf(lat))
			var y := lerpf(p.y + gen.road_surface(s, lat, r), ground, w)
			if absf(lat) > 0.6:
				y = maxf(y, ground)
			var i := k * row + q
			verts[i] = Vector3(v.x, y, v.z)
			uvs[i] = Vector2(lat, s)
			cols[i] = c
	var k0 := 0
	while k0 < n - 1:
		var k1 := mini(k0 + CHUNK, n - 1)
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for i in range(k0 * row, (k1 + 1) * row):
			st.set_uv(uvs[i])
			st.set_color(cols[i])
			st.add_vertex(verts[i])
		for k in k1 - k0:
			for q in row - 1:
				var b := k * row + q
				var c := b + row
				for v: int in [b, c, b + 1, b + 1, c, c + 1]:
					st.add_index(v)
		st.generate_normals()
		st.generate_tangents()
		var mi := MeshInstance3D.new()
		mi.name = "Trail_%s_%d" % [rd.id, k0 / CHUNK]
		mi.mesh = st.commit()
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = 1400.0
		root.add_child(mi)
		k0 = k1


# --- What lies and grows along the trails --------------------------------------------

func _dress(root: Node3D) -> void:
	var batches := {}   # [mesh name, cell] -> items
	var put := func(kind: String, xf: Transform3D, tint: Color) -> void:
		var key := [kind, Vector2i(floori(xf.origin.x / CELL), floori(xf.origin.z / CELL))]
		if not batches.has(key):
			batches[key] = []
		batches[key].append([xf, tint])
	for r in gen.roads.size():
		var rd := gen.roads[r]
		if rd.surface == RidePhysics.SURFACE_TRAIL:
			_obstacles(rd, r, put)
			_border(rd, put)
	var meshes := {}
	for key: Array in batches:
		var kind: String = key[0]
		if not meshes.has(kind):
			meshes[kind] = _mesh(kind)
		if meshes[kind] == null:
			continue
		var big := kind.begins_with("stump") or kind.begins_with("trunk") or kind.begins_with("boulder")
		wb._add_multimesh(root, meshes[kind], batches[key], 260.0 if big else (95.0 if kind.begins_with("fern") else 75.0), not kind.begins_with("pebble"))


func _stone_tint() -> Color:
	if wb.fantasy:
		return Color.from_hsv(rng.randf_range(0.72, 0.92), rng.randf_range(0.04, 0.12), rng.randf_range(0.5, 0.72))
	if wb.volcano:
		return Color.from_hsv(rng.randf_range(0.03, 0.08), rng.randf_range(0.08, 0.22), rng.randf_range(0.4, 0.62))
	return Color.from_hsv(rng.randf_range(0.05, 0.12), rng.randf_range(0.03, 0.14), rng.randf_range(0.55, 0.85))


## The roots and stones in the tread, where WorldGen laid them.
func _obstacles(rd: WorldGen.Road, r: int, put: Callable) -> void:
	for q in rd.roots:
		var f := _frame(rd, q[0])
		var right: Vector3 = f[1]
		var fwd: Vector3 = f[2]
		var along := (right * cos(q[2]) + fwd * sin(q[2])).normalized()
		var mid: Vector3 = f[0] + right * q[1]
		# From end to end on the surface, half sunk in.
		var ends: Array[Vector3] = []
		for side: float in [-1.0, 1.0]:
			var e := mid + along * q[3] * side
			e.y = maxf(gen.ground_at_mesh(e.x, e.z) - 0.02, mid.y + rd.bank_at(q[0]) * (q[1] + cos(q[2]) * q[3] * side) - 0.12)
			ends.append(e)
		var x := (ends[1] - ends[0]) * 0.5
		var c := (ends[0] + ends[1]) * 0.5
		c.y = lerpf(c.y, mid.y + WorldGen.ROAD_LIFT - 0.045 + rd.bank_at(q[0]) * q[1], 0.75)
		var up := x.cross(Vector3.UP).cross(x).normalized()
		if rng.randf() < 0.5:
			x = -x   # thick end on the other side
		var basis := Basis(x, up * q[4], x.normalized().cross(up) * q[4])
		put.call("root%d" % (rng.randi() % 6), Transform3D(basis, c + up * q[4] * 0.2), Color.from_hsv(rng.randf_range(0.06, 0.09), rng.randf_range(0.15, 0.35), rng.randf_range(0.5, 0.8)))
	for q in rd.stones:
		var f := _frame(rd, q[0])
		var p: Vector3 = f[0] + (f[1] as Vector3) * q[1]
		p.y += WorldGen.ROAD_LIFT + rd.bank_at(q[0]) * q[1] - 0.05 * (1.0 - smoothstep(0.2, 0.85, absf(q[1])))
		var size := q[2] * 2.2
		# The scans are 1 m across their longest side; only the top stands out.
		var basis := Basis(Vector3.UP, q[4]).scaled(Vector3(size, size * 0.55, size))
		put.call("boulder%d" % (rng.randi() % WorldBuilder.ROCKS.size()) if size > 0.3 else "pebble%d" % (rng.randi() % WorldBuilder.ROCKS.size()),
			Transform3D(basis, p + Vector3.UP * (q[3] - size * 0.55 * 0.62)), _stone_tint())


func _frame(rd: WorldGen.Road, s: float) -> Array:
	var p := rd.sample(s)
	var t := rd.sample(s + 1.0) - rd.sample(s - 1.0)
	var fwd := Vector3(t.x, 0.0, t.z).normalized()
	return [p, fwd.cross(Vector3.UP), fwd]


## Both sides of the path.
func _border(rd: WorldGen.Road, put: Callable) -> void:
	var s := 10.0
	var next_wood := 20.0
	while s < rd.length - 10.0:
		var f := _frame(rd, s)
		var c: Vector3 = f[0]
		var right: Vector3 = f[1]
		var slope := 1.0 - gen.normal_at(c.x, c.z).y
		var rocky := gen.rockiness(c.x, c.z, slope)
		var woods := 0.0 if wb.volcano else smoothstep(-0.02, 0.14, gen.forest_noise(c.x, c.z)) * (1.0 - smoothstep(200.0, 280.0, c.y))
		for side: float in [-1.0, 1.0]:
			# Stones kicked or built to the side, now and then a boulder.
			if rng.randf() < 0.1 + 0.55 * rocky:
				var big := rng.randf() < 0.06 + 0.14 * rocky
				var size := rng.randf_range(0.5, 1.3) if big else rng.randf_range(0.1, 0.42) * (0.7 + 0.5 * rocky)
				var lat := side * (rng.randf_range(0.75, 1.9) + size * 0.5)
				_drop(put, ("boulder%d" if size > 0.3 else "pebble%d") % (rng.randi() % WorldBuilder.ROCKS.size()), c + right * lat, size, size * rng.randf_range(0.55, 0.95), 0.3, _stone_tint())
			# Ferns in the shade.
			var clump := smoothstep(0.35, 0.7, gen.ground_wave(c.x + right.x * side * 3.0, c.z + right.z * side * 3.0))
			for k in 3:
				if rng.randf() < woods * (0.12 + 0.6 * clump):
					var lat := side * rng.randf_range(1.15, 5.5)
					var size := rng.randf_range(0.8, 1.7)
					var tint := Color.from_hsv(rng.randf_range(0.2, 0.3), rng.randf_range(0.0, 0.25), rng.randf_range(0.85, 1.2))
					if wb.fantasy:
						tint = Color.from_hsv(rng.randf_range(0.35, 0.5), rng.randf_range(0.1, 0.35), rng.randf_range(1.0, 1.35))
					_drop(put, "fern%d" % (rng.randi() % 4), c + right * lat + (f[2] as Vector3) * rng.randf_range(-0.8, 0.8), size, size, 0.0, tint)
		if woods > 0.2 and s > next_wood:
			next_wood = s + rng.randf_range(9.0, 30.0)
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			var u := rng.randf()
			var tint := Color.from_hsv(0.09, rng.randf_range(0.0, 0.12), rng.randf_range(0.8, 1.05))
			if u < 0.28:
				_drop(put, "stump%d" % (rng.randi() % 2), c + right * side * rng.randf_range(2.2, 5.0), rng.randf_range(0.75, 1.1), rng.randf_range(0.8, 1.2), 0.1, tint)
			elif u < 0.45:
				# A fallen tree beside the path, sawn off where it would lie across it.
				var dist := rng.randf_range(2.6, 5.0)
				_lay(put, "trunk0", c + right * side * dist, (f[2] as Vector3).rotated(Vector3.UP, rng.randf_range(-0.35, 0.35)), 2.0, tint)
			else:
				for k in rng.randi_range(1, 3):
					_drop(put, "branch%d" % (rng.randi() % 3), c + right * side * rng.randf_range(0.9, 3.2) + (f[2] as Vector3) * rng.randf_range(-1.5, 1.5), rng.randf_range(0.8, 1.5), 1.0, 0.1, tint)
		s += 1.5


## Sets a piece on the ground (sunk by `sink` of its height), clear of every path and road.
func _drop(put: Callable, kind: String, at: Vector3, wide: float, high: float, sink: float, tint: Color) -> void:
	var keep := 0.55 + 0.4 * wide
	if kind.begins_with("fern"):
		keep = 0.95
	elif kind.begins_with("branch"):
		keep = 0.9
	if gen.trail_distance(at.x, at.z) < keep or (gen.near_road(at.x, at.z) and not gen.near_trail_only(at.x, at.z)) or gen.near_site(at.x, at.z, 2.0):
		return
	var y := gen.ground_at_mesh(at.x, at.z)
	if y < 1.0:
		return
	var up := Vector3.UP.lerp(gen.normal_at(at.x, at.z), 0.7).normalized()
	var basis := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, rng.randf() * TAU)
	put.call(kind, Transform3D(basis.scaled_local(Vector3(wide, high, wide)), Vector3(at.x, y - sink * high, at.z)), tint)


## Lays a long piece (along its x axis) with both ends on the ground.
func _lay(put: Callable, kind: String, at: Vector3, dir: Vector3, half: float, tint: Color) -> void:
	var a := at - dir * half
	var b := at + dir * half
	for q: Vector3 in [a, at, b]:
		if gen.trail_distance(q.x, q.z) < 1.6 or (gen.near_road(q.x, q.z) and not gen.near_trail_only(q.x, q.z)) or gen.near_site(q.x, q.z, 3.0):
			return
	a.y = gen.ground_at_mesh(a.x, a.z)
	b.y = gen.ground_at_mesh(b.x, b.z)
	var x := (b - a).normalized()
	var z := x.cross(Vector3.UP).normalized()
	put.call(kind, Transform3D(Basis(x, z.cross(x).normalized(), z), (a + b) * 0.5 + Vector3.UP * 0.12), tint)


# --- Meshes ---------------------------------------------------------------------------

func _mesh(kind: String) -> Mesh:
	var i := int(kind.lstrip("abcdefghijklmnopqrstuvwxyz"))
	if kind.begins_with("root"):
		return _root_mesh(i)
	if kind.begins_with("boulder") or kind.begins_with("pebble"):
		return wb.rock_mesh(WorldBuilder.ROCKS[i])
	if kind.begins_with("fern"):
		return _fern_mesh(["fern_02_a", "fern_02_b", "fern_02_c", "fern_02_d"][i])
	if kind.begins_with("stump"):
		return scan_mesh(["tree_stump_01", "tree_stump_02"][i], 0)
	if kind.begins_with("trunk"):
		return scan_mesh("dead_tree_trunk_02", 0)
	return scan_mesh("dry_branches_medium_01", i)


static func scan_mesh(name: String, part: int) -> Mesh:
	var path := FOREST_DIR + name + ".glb"
	if not ResourceLoader.exists(path):
		return null
	var inst := (load(path) as PackedScene).instantiate()
	var mi := inst.find_children("*", "MeshInstance3D", true, false)[part] as MeshInstance3D
	var mesh := mi.mesh.duplicate() as ArrayMesh
	for s in mesh.get_surface_count():
		var m := mi.get_active_material(s)
		var am := ActorMaterial.from_standard(m) if m else null
		if am is ShaderMaterial:
			am.set_shader_parameter("use_instance_color", true)
			am.set_shader_parameter("moss", 0.3)
		mesh.surface_set_material(s, am)
	inst.free()
	return mesh


func _fern_mesh(name: String) -> Mesh:
	var path := FOREST_DIR + name + ".glb"
	if not ResourceLoader.exists(path):
		return null
	var inst := (load(path) as PackedScene).instantiate()
	var mi := inst.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var arrays := mi.mesh.surface_get_arrays(0)
	# Fronds are lit as one soft plant, not leaf by leaf.
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for k in norms.size():
		var nrm := norms[k] if norms[k].y >= 0.0 else -norms[k]
		norms[k] = (nrm * 0.5 + Vector3(verts[k].x, 0.35, verts[k].z).normalized() * 0.6 + Vector3.UP * 0.35).normalized()
	arrays[Mesh.ARRAY_NORMAL] = norms
	var mat := wb._card_material("fern", 0.45, 0.06)
	mat.set_shader_parameter("flutter", 0.004)
	mat.set_shader_parameter("alpha_cut", 0.35)
	mat.set_shader_parameter("canopy_scatter", 0.15)
	mat.set_shader_parameter("under_canopy", true)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, mat)
	inst.free()
	return mesh


## A root: a crooked tube along x from -1 to 1 (cross-section 1 = its radius), thick
## on one end, with a thinner one branching off.
func _root_mesh(i: int) -> Mesh:
	var r := RandomNumberGenerator.new()
	r.seed = 300 + i
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_verts = 0
	var main := PackedVector3Array()
	var ph := r.randf() * TAU
	for k in 17:
		var x := -1.0 + k / 8.0
		main.append(Vector3(x, -1.3 * x * x * x * x + 0.3 * sin(x * 5.0 + ph), 2.4 * sin(x * 2.1 + ph) + 1.0 * sin(x * 5.3 + ph * 2.0) + 0.35 * sin(x * 13.0 + ph)))
	_crooked(st, main, 1.0, 0.4)
	var at := r.randi_range(4, 10)
	var off := PackedVector3Array()
	var side := 1.0 if r.randf() < 0.5 else -1.0
	for k in 7:
		var t := k / 6.0
		off.append(main[at] + Vector3(t * 0.55, -0.2 - 1.2 * t * t, side * (7.0 * t + sin(t * 4.0) * 1.2)))
	_crooked(st, off, 0.65, 0.2)
	st.generate_normals()
	st.generate_tangents()
	var mesh := st.commit()
	var bark := wb._bark_tex_material("bark_beech" if i % 2 else "bark_spruce")
	bark.vertex_color_use_as_albedo = true
	bark.albedo_color = Color(0.82, 0.74, 0.66)
	mesh.surface_set_material(0, bark)
	return mesh


func _crooked(st: SurfaceTool, line: PackedVector3Array, r0: float, r1: float) -> void:
	var segs := 7
	var base := _verts
	for k in line.size():
		var t := float(k) / (line.size() - 1)
		var rad := lerpf(r0, r1, t) * (1.0 + 0.18 * sin(k * 2.7))
		for q in segs + 1:
			var a := TAU * q / segs
			st.set_uv(Vector2(float(q) / segs * 0.35, line[k].x * 2.0 + line[k].z * 0.1))
			st.set_color(Color.WHITE)
			st.add_vertex(line[k] + Vector3(0.0, cos(a) * rad, sin(a) * rad * 1.15))
	for k in line.size() - 1:
		for q in segs:
			var b := base + k * (segs + 1) + q
			var c := b + segs + 1
			for v: int in [b, c, b + 1, b + 1, c, c + 1]:
				st.add_index(v)
	_verts = base + line.size() * (segs + 1)
