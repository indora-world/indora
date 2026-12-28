# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends RefCounted
## The stage of showroom.gd: --show takes vehicle kinds, "rider", "rider_mtb",
## "rider_woman" (each also with the pedals turned: "rider:25"), "walker<n>", "dog_calm<n>", "dog_yappy<n>" or the path of a .glb.

const VIEWS := {front = [35.0, 12.0], side = [90.0, 6.0], rear = [145.0, 12.0], top = [40.0, 45.0], face = [8.0, 4.0], back = [180.0, 6.0]}

var tree: SceneTree


func run(t: SceneTree, args: Dictionary) -> void:
	tree = t
	t.root.size = Vector2i(1280, 720)
	var night := args.has("night")
	var env := Environment.new()
	var sky := Sky.new()
	var ps := ProceduralSkyMaterial.new()
	ps.sky_top_color = Color(0.22, 0.4, 0.7)
	ps.sky_horizon_color = Color(0.85, 0.8, 0.74)
	ps.ground_horizon_color = Color(0.55, 0.52, 0.48)
	ps.ground_bottom_color = Color(0.25, 0.24, 0.22)
	sky.sky_material = ps
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.15 if night else 0.75
	env.background_energy_multiplier = 0.08 if night else 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.ssao_enabled = true
	var we := WorldEnvironment.new()
	we.environment = env
	t.root.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38, 150, 0)
	sun.light_color = Color(1.0, 0.93, 0.82)
	sun.light_energy = 0.05 if night else 1.7
	sun.shadow_enabled = true
	t.root.add_child(sun)
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(60, 60)
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.3, 0.3, 0.31)
	fm.roughness = 0.95
	floor_mesh.material = fm
	var fl := MeshInstance3D.new()
	fl.mesh = floor_mesh
	t.root.add_child(fl)
	var cam := Camera3D.new()
	cam.fov = 28.0
	t.root.add_child(cam)
	cam.make_current()
	t.root.msaa_3d = Viewport.MSAA_4X
	DirAccess.make_dir_recursive_absolute(str(args.out))
	for what: String in str(args.show).split(","):
		var n := _make(what)
		if n == null:
			print("unknown: ", what)
			continue
		t.root.add_child(n)
		for i in 8:
			await t.process_frame
		var box := _bounds(n)
		if what.ends_with(".glb"):      # raw models: on the floor, facing away like everything in the game
			n.rotation.y = PI
			n.position.y = -box.position.y
			await t.process_frame
			box = _bounds(n)
		print("%s: %.2f x %.2f x %.2f m, %d triangles, %d surfaces" % [what, box.size.x, box.size.y, box.size.z, _triangles(n), _surfaces(n)])
		for v: String in str(args.get("views", "front,side,rear")).split(","):
			var a := deg_to_rad(VIEWS[v][0])
			var e := deg_to_rad(VIEWS[v][1])
			var dir := Vector3(sin(a) * cos(e), sin(e), -cos(a) * cos(e))
			var c := box.get_center()
			var r := maxf(box.size.y * 1.1, maxf(box.size.x, box.size.z) * (0.62 if v != "face" else 0.45)) * float(args.get("zoom", 1.0))
			cam.look_at_from_position(c + dir * r / tan(deg_to_rad(14.0)) * 0.62, c)
			for i in 6:
				await t.process_frame
			t.root.get_texture().get_image().save_png(str(args.out).path_join("%s_%s.png" % [what.get_file().get_basename().replace(":", "_"), v]))
		n.queue_free()
		await t.process_frame


func _make(what: String) -> Node3D:
	var night := false
	if what in VehicleModel.KINDS or what.get_slice(":", 0) in VehicleModel.KINDS:
		var m := VehicleModel.new()
		m.setup(what.get_slice(":", 0), Color(-1, 0, 0), int(what.get_slice(":", 1)) if what.contains(":") else 1)
		m.set_lights(VehicleModel.LIGHTS_EMISSIVE if night else VehicleModel.LIGHTS_OFF)
		return m
	if what.begins_with("figure:"):      # figure:<actor>[:<clip>[:<second>]]
		var part := what.split(":")
		var f := Figure.make(part[1], true)
		if part.size() > 2:
			f.anim.play(part[2])
			f.anim.seek(float(part[3]) if part.size() > 3 else 0.0, true)
			f.anim.pause()
		return f
	if what.begins_with("rider"):
		RiderAvatar.cloth_on = not what.contains("plain")
		var r := RiderAvatar.new()
		if what.contains("mtb"):
			r.bike_type = RidePhysics.BIKE_HARDTAIL
		if what.contains("woman"):
			r.person = "rider_woman"
			r.ready.connect(func() -> void: r.set_kit(Traffic.KITS[1]))
		r.ready.connect(func() -> void:
			for i in 30:
				r.animate(8.0, 84.0, 0.016, 170.0, 0.0, 0.0, 0.0)
			if what.contains(":"):      # rider:<percent of a pedal turn>
				r.crank_angle = float(what.get_slice(":", 1)) / 100.0 * TAU
				r.animate(8.0, 84.0, 0.0001, 170.0, 0.0, 0.0, 0.0))
		return r
	if ResourceLoader.exists(what):
		return (load(what) as PackedScene).instantiate()
	if FileAccess.file_exists(what):
		var doc := GLTFDocument.new()
		var st := GLTFState.new()
		if doc.append_from_file(what, st) == OK:
			return doc.generate_scene(st)
	return null


func _meshes(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for c in n.find_children("*", "MeshInstance3D", true, false):
		if (c as MeshInstance3D).is_visible_in_tree() and (c as MeshInstance3D).mesh:
			out.append(c)
	return out


func _bounds(n: Node) -> AABB:
	var b := AABB()
	for m in _meshes(n):
		if m.mesh is QuadMesh:      # light glows
			continue
		var x := m.global_transform * m.get_aabb()
		b = x if b.size == Vector3.ZERO else b.merge(x)
	return b


func _triangles(n: Node) -> int:
	var t := 0
	for m in _meshes(n):
		for i in m.mesh.get_surface_count():
			var a := m.mesh.surface_get_arrays(i)
			t += (a[Mesh.ARRAY_INDEX].size() if a[Mesh.ARRAY_INDEX] else a[Mesh.ARRAY_VERTEX].size()) / 3
	return t


func _surfaces(n: Node) -> int:
	var s := 0
	for m in _meshes(n):
		s += m.mesh.get_surface_count()
	return s
