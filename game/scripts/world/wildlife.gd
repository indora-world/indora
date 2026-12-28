# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Wildlife
extends Node3D
## Animals: cow herds on the farm pastures, deer and stags at forest edges in
## sight of the road (they bolt into the forest when the rider comes close), and
## bird flocks over the valley and the lake (boids).
##
## Models: see Figure. Only animals near the camera are animated; far ones
## freeze, very far ones hide.

## Size relative to the model (cow 2.4 m long, horse 2.4, deer and stag 1.7, sheep 1.1).
const SIZE := {cow = 1.0, deer = 0.95, stag = 1.05, horse = 0.94, sheep = 1.0}
const WALK := {cow = 1.05, deer = 1.3, stag = 1.2, horse = 1.4, sheep = 0.85}      # m/s
## Coats of the herds (multiplied with the model's colours): how often, tint, grey.
const COATS := {
	cow = [[4, Color(1.0, 1.0, 1.0), 0.0], [3, Color(1.12, 0.94, 0.80), 0.0], [2, Color(0.62, 0.58, 0.56), 0.35]],
	sheep = [[7, Color(1.0, 1.0, 1.0), 0.0], [2, Color(0.90, 0.85, 0.78), 0.0], [1, Color(0.34, 0.27, 0.22), 0.0]],
	deer = [[1, Color(0.92, 0.95, 0.98), 0.12], [1, Color(0.80, 0.80, 0.82), 0.2]],
	stag = [[1, Color(0.92, 0.95, 0.98), 0.1]],
	horse = [[1, Color(1.0, 1.0, 1.0), 0.0]],
}
## Fire and ice: coat and mane colours of the small island horses.
const HORSE_COATS := [[Color(0.42, 0.2, 0.09), Color(0.62, 0.5, 0.32)], [Color(0.28, 0.15, 0.07), Color(0.06, 0.05, 0.04)],
	[Color(0.07, 0.06, 0.06), Color(0.05, 0.04, 0.04)], [Color(0.62, 0.5, 0.32), Color(0.2, 0.15, 0.1)],
	[Color(0.82, 0.8, 0.76), Color(0.78, 0.76, 0.72)], [Color(0.5, 0.42, 0.36), Color(0.25, 0.2, 0.17)]]
const ANIMATE_RANGE := 280.0
const VISIBLE_RANGE := 650.0
const FLEE_RANGE := 55.0

var gen: WorldGen
var rider: Node3D
## WorldStyle id: the enchanted realm has unicorn herds instead of cows.
var style := WorldStyle.VALLEY
var rng := RandomNumberGenerator.new()
var animals: Array[Animal] = []
var _mats := {}                      # kind and coat -> shared material
var _horn: ArrayMesh
var _birds: Birds
var _lod_timer := 0.0


class Animal:
	var kind: String
	var node: Figure
	var anim: AnimationPlayer
	var pace := 1.0                  # speed (m/s) of the walk clip on this animal
	var run := 8.0                   # the same for the gallop
	var home: Vector3
	var radius: float
	var state := "graze"
	var target: Vector3
	var timer := 0.0
	var speed := 0.0
	var yaw := 0.0
	var active := true
	var playing := ""


func setup(world: WorldGen, rider_node: Node3D) -> void:
	gen = world
	rider = rider_node
	rng.seed = 4242
	var fantasy := style == WorldStyle.FANTASY
	var volcano := style == WorldStyle.VOLCANO
	if volcano:
		_place_cows("horse", false)
		_place_sheep()
	elif fantasy:
		_place_cows("horse")
	else:
		_place_cows("cow")
	if not volcano:
		_place_deer()
	_birds = Birds.new()
	add_child(_birds)
	_birds.setup(gen, rng)
	print("wildlife: %d animals, %d birds" % [animals.size(), _birds.count()])


func _spawn(kind: String, pos: Vector3, home: Vector3, radius: float) -> void:
	var a := Animal.new()
	a.kind = kind
	a.node = Figure.make(kind, false, _coat(kind))
	add_child(a.node)
	a.node.scale = Vector3.ONE * float(SIZE[kind]) * rng.randf_range(0.94, 1.06) * (0.82 if style == WorldStyle.VOLCANO and kind == "horse" else 1.0)
	a.anim = a.node.anim
	a.pace = a.node.clip_speed("Walk") * a.node.scale.x
	a.run = a.node.clip_speed("Gallop") * a.node.scale.x
	a.home = home
	a.radius = radius
	a.yaw = rng.randf() * TAU
	a.node.position = Vector3(pos.x, gen.height_at(pos.x, pos.z), pos.z)
	a.node.rotation.y = a.yaw
	a.timer = rng.randf_range(0.0, 12.0)
	_play(a, ["Eating", "Idle_Headlow", "Idle"][rng.randi() % 3], rng.randf_range(0.85, 1.1))
	a.anim.seek(rng.randf() * 3.0, true)
	animals.append(a)


## The shared material of one of the herd's coats.
func _coat(kind: String) -> ShaderMaterial:
	var total := 0
	for c: Array in COATS[kind]:
		total += int(c[0])
	var pick := rng.randi() % total
	for i in (COATS[kind] as Array).size():
		var c: Array = COATS[kind][i]
		pick -= int(c[0])
		if pick < 0:
			return _material(kind, c[1], float(c[2]), Color(0, 0, 0, 0))
	return null


func _material(kind: String, tint: Color, grey: float, mane: Color) -> ShaderMaterial:
	var key := "%s %s %.2f %s" % [kind, tint.to_html(), grey, mane.to_html()]
	if not _mats.has(key):
		var f := Figure.make(kind)
		f.coat(tint, grey)
		if mane.a > 0.0:
			f.dye(mane)
		_mats[key] = f.material
		f.free()
	return _mats[key]


func _wear(a: Animal, mat: ShaderMaterial) -> void:
	a.node.material = mat
	a.node.mesh.material_override = mat


## Position of the first bird in flock fi (debug camera).
func bird_position(fi: int) -> Vector3:
	for i in _birds.pos.size():
		if _birds.flock_of[i] == fi:
			return _birds.pos[i]
	return Vector3.ZERO


func _ok_ground(p: Vector3, road_clear: float) -> bool:
	if gen.road_distance(p.x, p.z) < road_clear or gen.near_site(p.x, p.z, 8.0):
		return false
	if gen.lake_distance(p.x, p.z) < 1.12:
		return false
	return gen.normal_at(p.x, p.z).y > 0.94


## Land from a to b, seen every four metres: no river, no lake and no sea in the way.
func _dry_way(a: Vector3, b: Vector3) -> bool:
	var n := ceili(a.distance_to(b) / 4.0)
	for k in range(1, n + 1):
		var p := a.lerp(b, float(k) / n)
		if gen.river_near(p.x, p.z, 4.0) or gen.lake_distance(p.x, p.z) < 1.1 or gen.height_at(p.x, p.z) < WorldGen.WATER_LEVEL + 0.5:
			return false
	return true


## Where a deer at `pos` runs to: straight away from the rider, or to the side and not as
## far if it would end in water, on a road or on a steep slope there.
func _way_out(pos: Vector3, away: Vector3) -> Vector3:
	var far := rng.randf_range(70.0, 110.0)
	for part: float in [1.0, 0.75, 0.5]:
		for turn: float in [0.0, 0.4, -0.4, 0.8, -0.8, 1.2, -1.2, 1.6, -1.6]:
			var to := pos + away.rotated(Vector3.UP, turn) * far * part
			if _ok_ground(to, 12.0) and _dry_way(pos, to):
				return to
	return pos + away * 30.0


## The white horse becomes a unicorn: a glowing spiral horn on its forehead.
func _add_horn(f: Figure) -> void:
	var head := f.rig.get_bone_global_rest(f.rig.find_bone("head"))
	# A point just below the skin of the forehead of horse.glb at rest.
	var at := Transform3D(Basis(Quaternion(Vector3.UP, Vector3(0.0, 0.74, 0.67).normalized())), Vector3(0.0, 1.735, 1.045))
	var att := BoneAttachment3D.new()
	f.rig.add_child(att)
	att.bone_name = "head"
	var horn := MeshInstance3D.new()
	if _horn == null:
		_horn = _horn_mesh()
	horn.mesh = _horn
	horn.transform = head.affine_inverse() * at
	horn.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	att.add_child(horn)


func _horn_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var seg := 10
	var rings := 14
	var h := 0.5
	for r in rings:
		for q in seg:
			for c: Vector2i in [Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(0, 0), Vector2i(1, 1), Vector2i(1, 0)]:
				var t := float(r + c.y) / rings
				var a := TAU * float(q + c.x) / seg
				var rad := 0.045 * (1.0 - t) * (0.85 + 0.15 * cos(a * 2.0 - t * 22.0))   # spiral ridge
				st.set_normal(Vector3(cos(a), 0.3, sin(a)).normalized())
				st.add_vertex(Vector3(cos(a) * rad, t * h, sin(a) * rad))
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(1.0, 0.93, 0.78)
	m.metallic = 0.6
	m.roughness = 0.25
	m.emission_enabled = true
	m.emission = Color(1.0, 0.85, 0.55)
	m.emission_energy_multiplier = 1.4
	var mesh := st.commit()
	mesh.surface_set_material(0, m)
	return mesh


func _place_cows(kind := "cow", unicorns := true) -> void:
	for s in gen.sites:
		if s.kind != "barn":
			continue
		var pos: Vector3 = s.pos
		var road_pt := gen.road_curve.get_closest_point(pos)
		var away := Vector3(pos.x - road_pt.x, 0.0, pos.z - road_pt.z).normalized()
		var side := away.cross(Vector3.UP)
		for tries in 8:
			var c := pos + away * rng.randf_range(35.0, 70.0) + side * rng.randf_range(-40.0, 40.0)
			if not _ok_ground(c, 16.0):
				continue
			var n := rng.randi_range(4, 7) if kind == "cow" else rng.randi_range(3, 5)
			# Each unicorn herd has its own mane colour.
			var mane := Color.from_hsv(rng.randf_range(0.7, 1.05), 0.45, 1.0)
			for k in n:
				var p := c + Vector3(rng.randf_range(-18.0, 18.0), 0.0, rng.randf_range(-18.0, 18.0))
				if _ok_ground(p, 12.0):
					_spawn(kind, p, c, 26.0)
					if kind == "horse" and unicorns:
						_wear(animals[-1], _material(kind, Color.WHITE, 0.0, mane))
						_add_horn(animals[-1].node)
					elif kind == "horse":   # island horses: every coat colour
						var coat: Array = HORSE_COATS[rng.randi() % HORSE_COATS.size()]
						_wear(animals[-1], _material(kind, coat[0], 0.0, coat[1]))
			break


## Fire and ice: small flocks of sheep all over the grassland, within sight of the roads.
func _place_sheep() -> void:
	var flocks := 0
	for rd in gen.roads:
		var s := rng.randf_range(80.0, 250.0)
		while s < rd.length - 50.0 and flocks < 28:
			var c := rd.sample(s)
			var t := rd.sample(s + 3.0) - rd.sample(s - 3.0)
			var right := Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			var p := c + right * side * rng.randf_range(30.0, 110.0)
			var gc := gen.ground_at(p.x, p.z)
			if _ok_ground(p, 20.0) and gc.g < 0.05 and gc.b < 0.3 and gen.height_at(p.x, p.z) > 3.0:
				for k in rng.randi_range(3, 7):
					var q := p + Vector3(rng.randf_range(-12.0, 12.0), 0.0, rng.randf_range(-12.0, 12.0))
					if _ok_ground(q, 14.0):
						_spawn("sheep", q, p, 18.0)
				flocks += 1
			s += rng.randf_range(300.0, 520.0)


func _place_deer() -> void:
	# Same forest field as WorldBuilder._scatter_trees.
	var forest := FastNoiseLite.new()
	forest.seed = 99
	forest.frequency = 0.0035
	forest.fractal_octaves = 3
	var groups := 0
	var s := 150.0
	while s < gen.road_length and groups < 16:
		var xf := gen.road_transform(s)
		var c := xf.origin
		var right := xf.basis.x.normalized()
		for side: float in [1.0, -1.0]:
			for off in range(30, 110, 6):
				var p := c + right * side * float(off)
				var f := forest.get_noise_2d(p.x, p.z)
				var f2 := forest.get_noise_2d(p.x + right.x * side * 20.0, p.z + right.z * side * 20.0)
				if f > 0.02 and f < 0.12 and f2 >= 0.12 and _ok_ground(p, 26.0) and gen.height_at(p.x, p.z) < 380.0:
					var n := rng.randi_range(1, 3)
					for k in n:
						var q := p + Vector3(rng.randf_range(-7.0, 7.0), 0.0, rng.randf_range(-7.0, 7.0))
						var kind := "stag" if k == 0 and rng.randf() < 0.4 else "deer"
						_spawn(kind, q, p, 14.0)
					groups += 1
					if OS.get_cmdline_user_args().has("--deerlog"):
						print("deer group at road s=%.0f, %.0f m" % [s, float(off)])
					break
		s += rng.randf_range(260.0, 420.0)


func _play(a: Animal, name: String, speed := 1.0) -> void:
	if not a.anim.has_animation(name):
		name = "Eating" if a.anim.has_animation("Eating") else "Idle"
	a.anim.speed_scale = speed
	if a.playing != name:
		a.anim.play(name, 0.35)
		a.playing = name


func _process(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var cp := cam.global_position
	var rp := rider.global_position if rider else cp
	_lod_timer -= delta
	var do_lod := _lod_timer <= 0.0
	if do_lod:
		_lod_timer = 0.4
	for a in animals:
		if do_lod:
			var d := a.node.position.distance_to(cp)
			a.node.visible = d < VISIBLE_RANGE
			var act := d < ANIMATE_RANGE
			if act != a.active:
				a.active = act
				a.anim.active = act
		if a.active or a.state == "flee":
			_think(a, delta, rp)


func _think(a: Animal, delta: float, rider_pos: Vector3) -> void:
	var pos := a.node.position
	var is_deer := a.kind == "deer" or a.kind == "stag"
	if is_deer and a.state != "flee":
		var to_r := Vector2(pos.x - rider_pos.x, pos.z - rider_pos.z)
		if to_r.length() < FLEE_RANGE:
			# Bolt away from the rider, into the forest behind.
			var away := Vector3(to_r.x, 0.0, to_r.y).normalized()
			a.target = _way_out(pos, away)
			a.state = "flee"
			a.speed = rng.randf_range(8.0, 10.5)
			_play(a, "Gallop", a.speed / a.run)
	match a.state:
		"graze":
			a.timer -= delta
			if a.timer <= 0.0:
				for tries in 6:
					var t := a.home + Vector3(rng.randf_range(-a.radius, a.radius), 0.0, rng.randf_range(-a.radius, a.radius))
					if gen.road_distance(t.x, t.z) > 12.0 and _dry_way(pos, t):
						a.target = t
						a.state = "walk"
						a.speed = float(WALK[a.kind])
						_play(a, "Walk", a.speed / a.pace)
						break
				a.timer = 4.0
		"walk", "flee":
			var d := Vector3(a.target.x - pos.x, 0.0, a.target.z - pos.z)
			if d.length() < 1.0:
				if a.state == "flee":
					a.home = a.target    # settle where it fled to
				a.state = "graze"
				a.timer = rng.randf_range(8.0, 25.0)
				_play(a, ["Eating", "Idle_Headlow", "Idle", "Idle_2"][rng.randi() % 4], rng.randf_range(0.85, 1.1))
				return
			var want := atan2(d.x, d.z)
			a.yaw = lerp_angle(a.yaw, want, 1.0 - exp(-delta * (6.0 if a.state == "flee" else 2.0)))
			var fwd := Vector3(sin(a.yaw), 0.0, cos(a.yaw))
			pos += fwd * a.speed * delta
			pos.y = gen.height_at(pos.x, pos.z)
			a.node.position = pos
			a.node.rotation.y = a.yaw


# --- Birds ----------------------------------------------------------------------

class Birds extends MultiMeshInstance3D:
	const SHADER := preload("res://shaders/bird.gdshader")
	var gen: WorldGen
	var flocks: Array[Dictionary] = []
	var pos: PackedVector3Array = []
	var vel: PackedVector3Array = []
	var flock_of: PackedInt32Array = []
	var t := 0.0

	func count() -> int:
		return pos.size()

	func setup(world: WorldGen, rng: RandomNumberGenerator) -> void:
		gen = world
		# Swallows low over the lake, crows/kites over the meadows.
		flocks = [
			{c = Vector2(world.lake_cx, world.lake_cz), r = Vector2(world.lake_rx * 0.6, world.lake_rz * 0.58), h = 4.0, hv = 3.0, speed = 12.0, period = 70.0, n = 16, size = 0.4},
			{c = Vector2(-700, 700), r = Vector2(500, 350), h = 45.0, hv = 15.0, speed = 10.0, period = 110.0, n = 12, size = 1.0},
			{c = Vector2(900, -500), r = Vector2(450, 500), h = 60.0, hv = 20.0, speed = 10.0, period = 130.0, n = 10, size = 1.0},
			{c = Vector2(300, 900), r = Vector2(600, 250), h = 30.0, hv = 10.0, speed = 11.0, period = 95.0, n = 14, size = 0.6},
		]
		for fi in flocks.size():
			var f: Dictionary = flocks[fi]
			var centre := _flock_target(fi, 0.0)
			for k in int(f.n):
				pos.append(centre + Vector3(rng.randf_range(-12, 12), rng.randf_range(-3, 3), rng.randf_range(-12, 12)))
				vel.append(Vector3(rng.randf_range(-1, 1), 0.0, rng.randf_range(-1, 1)).normalized() * float(f.speed))
				flock_of.append(fi)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _bird_mesh()
		mm.instance_count = pos.size()
		multimesh = mm
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		custom_aabb = AABB(Vector3(-3000, -100, -3000), Vector3(6000, 1200, 6000))
		_update_instances()

	## Flock goal: a slow Lissajous loop, kept above the ground.
	func _flock_target(fi: int, time: float) -> Vector3:
		var f: Dictionary = flocks[fi]
		var w := TAU / float(f.period)
		var c: Vector2 = f.c
		var r: Vector2 = f.r
		var x := c.x + r.x * sin(time * w + fi)
		var z := c.y + r.y * sin(time * w * 2.0 + fi * 1.7) * 0.7 + r.y * 0.3 * cos(time * w)
		var g := maxf(gen.height_at(x, z), WorldGen.WATER_LEVEL)
		return Vector3(x, g + float(f.h) + float(f.hv) * sin(time * w * 3.0 + fi), z)

	func _bird_mesh() -> ArrayMesh:
		# Body plus two swept wings, ~1 m span before per-flock scaling.
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var v := [
			# left wing
			Vector3(0.0, 0.0, 0.12), Vector3(-0.5, 0.0, -0.08), Vector3(0.0, 0.0, -0.1),
			# right wing
			Vector3(0.0, 0.0, 0.12), Vector3(0.0, 0.0, -0.1), Vector3(0.5, 0.0, -0.08),
			# body
			Vector3(0.0, 0.02, 0.28), Vector3(-0.05, 0.0, -0.05), Vector3(0.05, 0.0, -0.05),
			# tail
			Vector3(0.0, 0.0, -0.05), Vector3(-0.08, 0.0, -0.28), Vector3(0.08, 0.0, -0.28),
		]
		for p: Vector3 in v:
			st.set_normal(Vector3.UP)
			st.add_vertex(p)
		var mesh := st.commit()
		var mat := ShaderMaterial.new()
		mat.shader = SHADER
		mesh.surface_set_material(0, mat)
		return mesh

	func _process(delta: float) -> void:
		var cam := get_viewport().get_camera_3d()
		if cam == null:
			return
		delta = minf(delta, 0.05)
		t += delta
		var goals: Array[Vector3] = []
		for fi in flocks.size():
			goals.append(_flock_target(fi, t))
		for i in pos.size():
			var fi := flock_of[i]
			var f: Dictionary = flocks[fi]
			var p := pos[i]
			var acc := (goals[fi] - p).limit_length(40.0) * 0.12
			var align := Vector3.ZERO
			for j in range(maxi(0, i - 4), mini(pos.size(), i + 5)):
				if j == i or flock_of[j] != fi:
					continue
				var d := p - pos[j]
				var l := d.length()
				if l < 4.0:
					acc += d / maxf(l * l, 0.2) * 6.0
				align += vel[j]
			acc += (align.normalized() * float(f.speed) - vel[i]) * 0.4
			var ground := maxf(gen.height_at(p.x, p.z), WorldGen.WATER_LEVEL)
			if p.y < ground + 2.0:
				acc.y += (ground + 2.0 - p.y) * 4.0
			var v := (vel[i] + acc * delta)
			v = v.normalized() * clampf(v.length(), float(f.speed) * 0.7, float(f.speed) * 1.3)
			vel[i] = v
			pos[i] = p + v * delta
		_update_instances()

	func _update_instances() -> void:
		for i in pos.size():
			var v := vel[i]
			var fwd := v.normalized()
			var right := fwd.cross(Vector3.UP).normalized()
			# Bank into turns a little.
			var up := right.cross(fwd).normalized()
			var sz := float(flocks[flock_of[i]].size)
			var b := Basis(right * sz, up * sz, fwd * sz)
			multimesh.set_instance_transform(i, Transform3D(b, pos[i]))
