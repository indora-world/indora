# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Bike model checks: builds the bike, walks every gear and reports the chain
## length (links) the derailleur has to take up. Run headless:
##   godot --headless --path game -s res://tests/test_bike.gd


func _init() -> void:
	var b := BikeModel.new()
	b.setup(0.94)
	get_root().add_child(b)
	var lo := INF
	var hi := 0.0
	var fails := 0
	for f in 2:
		for r in BikeModel.COGS.size():
			b.gear_front = f
			b.gear_rear = r
			b._rebuild_chain()
			var m: ArrayMesh = b._chain.mesh
			var uv: PackedVector2Array = m.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV]
			var links := uv[uv.size() - 1].x
			lo = minf(lo, links)
			hi = maxf(hi, links)
			if links < 95.0 or links > 125.0:
				fails += 1
				print("FAIL %d/%d: %.1f links" % [BikeModel.CHAINRINGS[f], BikeModel.COGS[r], links])
	print("chain %.1f .. %.1f links over 22 gears (derailleur take-up %.1f links)" % [lo, hi, hi - lo])
	if b._rd_cage == null or b._rd_link_a == null or b._rd_link_b == null:
		fails += 1
		print("FAIL rear derailleur cage/parallelogram links missing")
	var p := b.pedal_pos(1.0, 0.0)
	if absf(p.y - (b.bb.y + BikeModel.CRANK)) > 1e-4:
		fails += 1
		print("FAIL right pedal not at top at angle 0: ", p)

	# --- Road water bottles: must not intersect inside the frame triangle -----
	var bottle_nodes: Array[Node3D] = []
	for child in b.get_children():
		if child is Node3D and child != b._steer and child != b._rear_wheel and child != b._cranks \
				and child != b._rd_cage and child != b._rd_link_a and child != b._rd_link_b \
				and child != b._rear_light and child.get_child_count() == 1 and child.get_child(0) is MeshInstance3D:
			var mi := child.get_child(0) as MeshInstance3D
			if mi.mesh != null and mi.mesh.get_surface_count() >= 2:
				bottle_nodes.append(child as Node3D)
	if bottle_nodes.size() < 2:
		fails += 1
		print("FAIL expected two water bottles on road bike, found ", bottle_nodes.size())
	else:
		var a0: Vector3 = bottle_nodes[0].transform * Vector3(0.0, -0.10, 0.0)
		var a1: Vector3 = bottle_nodes[0].transform * Vector3(0.0, 0.11, 0.0)
		var b0: Vector3 = bottle_nodes[1].transform * Vector3(0.0, -0.10, 0.0)
		var b1: Vector3 = bottle_nodes[1].transform * Vector3(0.0, 0.11, 0.0)
		var pts := Geometry3D.get_closest_points_between_segments(a0, a1, b0, b1)
		var clearance := pts[0].distance_to(pts[1]) - 0.070   # two 35 mm-radius bottles
		if clearance < 0.008:
			fails += 1
			print("FAIL road bike bottles collide/too close (clearance %.4f m)" % clearance)

	# --- Night lights: geometry, tiers, steering, steady rear glow ------------
	if b._front_light == null or b._rear_light == null:
		fails += 1
		print("FAIL bike light nodes missing")
	else:
		if b.light_mode() != BikeModel.LIGHTS_OFF or b._front_light.visible or b._rear_light.visible:
			fails += 1
			print("FAIL lights should be hidden by default (daytime)")
		if b._front_light.get_parent() != b._steer:
			fails += 1
			print("FAIL front light must be parented under _steer")
		if b._front_wide_spot == null or b._front_wide_spot.get_parent() != b._front_light:
			fails += 1
			print("FAIL wide front fill light missing or not parented under _front_light")
		var spot_pos: Vector3 = b._front_light.position + b._front_spot.position
		if absf(spot_pos.x) > 0.005 or spot_pos.y >= b.bar_centre.y or spot_pos.z >= b.bar_centre.z:
			fails += 1
			print("FAIL front light should be centered underslung forward of bar_centre: ", spot_pos, " bar: ", b.bar_centre)
		var seat_cluster_y := b._st_point(0.5).y
		if b._rear_light.position.y <= seat_cluster_y or b._rear_light.position.y >= b.saddle_top.y:
			fails += 1
			print("FAIL rear light should sit on the exposed seatpost: ", b._rear_light.position.y)

		b.set_light_shadows(false)
		b.set_lights(BikeModel.LIGHTS_FULL)
		var full_energy := b._front_spot.light_energy
		if not b._front_light.visible or not b._rear_light.visible or not b._front_spot.visible or not b._rear_spot.visible:
			fails += 1
			print("FAIL LIGHTS_FULL should show housings, front spot, and rear spot")
		if b._front_spot.shadow_enabled:
			fails += 1
			print("FAIL set_light_shadows(false) did not disable front spot shadows")
		b.set_light_shadows(true)
		if not b._front_spot.shadow_enabled:
			fails += 1
			print("FAIL set_light_shadows(true) did not enable front spot shadows")
		if absf(b._front_spot.spot_angle - 44.0) > 1e-4:
			fails += 1
			print("FAIL main flashlight angle changed from 44 degrees")
		if not b._front_wide_spot.visible or b._front_wide_spot.shadow_enabled:
			fails += 1
			print("FAIL wide fill should be visible and unshadowed in LIGHTS_FULL")
		if b._front_wide_spot.light_energy >= b._front_spot.light_energy or b._front_wide_spot.spot_range >= b._front_spot.spot_range or b._front_wide_spot.spot_angle <= b._front_spot.spot_angle:
			fails += 1
			print("FAIL wide fill should be weaker, shorter-range, and wider than the flashlight")
		if b._front_wide_spot.spot_angle_attenuation < 2.0:
			fails += 1
			print("FAIL wide fill angular falloff should be soft to avoid a hard cutoff line under the bike")

		b.set_lights(BikeModel.LIGHTS_REMOTE)
		if not b._front_spot.visible or b._front_spot.shadow_enabled or b._rear_spot.visible or b._front_spot.light_energy >= full_energy:
			fails += 1
			print("FAIL LIGHTS_REMOTE should use lighter unshadowed spot and no rear spot")
		if b._front_wide_spot.visible:
			fails += 1
			print("FAIL LIGHTS_REMOTE should hide the wide fill light")

		b.set_lights(BikeModel.LIGHTS_EMISSIVE)
		if not b._front_light.visible or not b._rear_light.visible or b._front_spot.visible or b._rear_spot.visible:
			fails += 1
			print("FAIL LIGHTS_EMISSIVE should show housings/lenses only with dynamic lights off")
		if b._front_wide_spot.visible:
			fails += 1
			print("FAIL LIGHTS_EMISSIVE should hide the wide fill light")

		# Steady rear light: stays positive and constant across frames (no flashing).
		b.set_lights(BikeModel.LIGHTS_FULL)
		var lens0: float = b._rear_lens_mat.emission_energy_multiplier
		var glow0 := float(b._rear_glow_mat.get_shader_parameter("intensity"))
		var spot0: float = b._rear_spot.light_energy
		if lens0 <= 0.0 or glow0 <= 0.0 or spot0 <= 0.0:
			fails += 1
			print("FAIL steady rear light should stay positive: ", lens0, glow0, spot0)
		for step in 30:
			b.update(0.0, 0.0, 0.2, [0.0, 0.0], 1.35 / 30.0)
			if absf(b._rear_lens_mat.emission_energy_multiplier - lens0) > 1e-6 or absf(float(b._rear_glow_mat.get_shader_parameter("intensity")) - glow0) > 1e-6 or absf(b._rear_spot.light_energy - spot0) > 1e-6:
				fails += 1
				print("FAIL rear light flickered at frame ", step)
				break
		var steered_xf: Transform3D = b._steer.transform * b._front_light.transform * b._front_spot.transform
		var steered_dir := (steered_xf.basis * Vector3.FORWARD).normalized()
		if absf(steered_dir.x) < 0.05:
			fails += 1
			print("FAIL front headlight did not turn with steering: ", steered_dir)

		b.set_lights(BikeModel.LIGHTS_OFF)
		if b._front_light.visible or b._rear_light.visible:
			fails += 1
			print("FAIL LIGHTS_OFF did not hide light assemblies")

	# --- SkyRig night detection -----------------------------------------------
	var sky := SkyRig.new()
	get_root().add_child(sky)
	for day_h: float in [7.5, 13.0, 16.5, 19.4]:
		sky.hour = day_h
		if sky.is_night():
			fails += 1
			print("FAIL SkyRig.is_night() should be false at hour %.1f (elev=%.2f)" % [day_h, sky.sun_elevation])
	for night_h: float in [22.5, 2.0, 5.5]:
		sky.hour = night_h
		if not sky.is_night():
			fails += 1
			print("FAIL SkyRig.is_night() should be true at hour %.1f (elev=%.2f)" % [night_h, sky.sun_elevation])
	sky.set_style(WorldStyle.VOLCANO)
	sky.hour = 1.0
	if sky.is_night():
		fails += 1
		print("FAIL SkyRig.is_night() should stay false under volcano midnight sun (elev=%.2f)" % sky.sun_elevation)

	# --- Hardtail MTB model: 1x12 drivetrain, 29er geometry, fork, flat grips, lights ---
	var mtb := BikeModel.new()
	mtb.bike_type = RidePhysics.BIKE_HARDTAIL
	mtb.setup(0.98)
	get_root().add_child(mtb)
	if not mtb.is_mtb() or mtb.r_tyre() <= BikeModel.R_TYRE:
		fails += 1
		print("FAIL hardtail did not configure 29er MTB geometry")
	if mtb.wheelbase_rear() + mtb.wheelbase_front() <= b.wheelbase_rear() + b.wheelbase_front() + 0.08:
		fails += 1
		print("FAIL hardtail wheelbase should be longer than road bike")
	if mtb._fork_lowers == null or mtb._fork_lowers.get_parent() != mtb._steer:
		fails += 1
		print("FAIL hardtail suspension fork lowers missing or not parented under _steer")
	var m_lo := INF
	var m_hi := 0.0
	for r in BikeModel.COGS_MTB.size():
		mtb.gear_front = 0
		mtb.gear_rear = r
		mtb._rebuild_chain()
		var mm: ArrayMesh = mtb._chain.mesh
		var muv: PackedVector2Array = mm.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV]
		var mlinks := muv[muv.size() - 1].x
		m_lo = minf(m_lo, mlinks)
		m_hi = maxf(m_hi, mlinks)
		if mlinks < 95.0 or mlinks > 140.0:
			fails += 1
			print("FAIL MTB 32/%d: %.1f links" % [BikeModel.COGS_MTB[r], mlinks])
	print("MTB chain %.1f .. %.1f links over 12 gears (derailleur take-up %.1f links)" % [m_lo, m_hi, m_hi - m_lo])
	if mtb._rd_link_a == null or mtb._rd_link_b == null or mtb._jockeys.size() != 2:
		fails += 1
		print("FAIL MTB rear derailleur parts missing")
	var g_l := mtb.grip(0, -1.0)
	var g_r := mtb.grip(0, 1.0)
	var bar_w := absf((g_r[2] as Vector3).x - (g_l[2] as Vector3).x)
	if bar_w < 0.55 or absf((g_r[2] as Vector3).x + (g_l[2] as Vector3).x) > 1e-4:
		fails += 1
		print("FAIL hardtail flat bar grips should be wide and symmetric: width=%.3f" % bar_w)
	mtb.update(0.2, 0.5, 0.1, [0.0, 0.0], 0.1, 0.02)
	if mtb._fork_lowers.position.length() < 0.001:
		fails += 1
		print("FAIL hardtail suspension fork did not compress on trail bump")
	if mtb._front_light == null or mtb._rear_light == null or mtb._front_light.get_parent() != mtb._steer:
		fails += 1
		print("FAIL hardtail lights missing or wrongly parented")
	if mtb._front_wide_spot == null or mtb._front_wide_spot.get_parent() != mtb._front_light:
		fails += 1
		print("FAIL hardtail wide front fill missing or not parented under _front_light")
	var mtb_seat_y := mtb._st_point(mtb._seat_cluster_t).y
	if mtb._rear_light.position.y <= mtb_seat_y or mtb._rear_light.position.y >= mtb.saddle_top.y:
		fails += 1
		print("FAIL hardtail rear light not on exposed seatpost: ", mtb._rear_light.position.y)
	mtb.set_lights(BikeModel.LIGHTS_FULL)
	if not mtb._front_wide_spot.visible or mtb._front_wide_spot.shadow_enabled or absf(mtb._front_spot.spot_angle - 44.0) > 1e-4:
		fails += 1
		print("FAIL hardtail LIGHTS_FULL front light state invalid")
	var mtb_lens0: float = mtb._rear_lens_mat.emission_energy_multiplier
	var mtb_glow0 := float(mtb._rear_glow_mat.get_shader_parameter("intensity"))
	var mtb_spot0: float = mtb._rear_spot.light_energy
	for step in 10:
		mtb.update(0.0, 0.0, 0.1, [0.0, 0.0], 0.1)
		if absf(mtb._rear_lens_mat.emission_energy_multiplier - mtb_lens0) > 1e-6 or absf(float(mtb._rear_glow_mat.get_shader_parameter("intensity")) - mtb_glow0) > 1e-6 or absf(mtb._rear_spot.light_energy - mtb_spot0) > 1e-6:
			fails += 1
			print("FAIL hardtail rear light flickered at frame ", step)
			break
	mtb.set_lights(BikeModel.LIGHTS_OFF)

	# --- Another bike of the same kind: the same meshes in its own colours ------
	for old: BikeModel in [b, mtb]:
		var twin := BikeModel.new()
		twin.bike_type = old.bike_type
		twin.frame_col = Color.RED
		var was: Color = old._mats.paint.get_shader_parameter("albedo")
		twin.setup(old.saddle_y)
		get_root().add_child(twin)
		var known := _parts(old).map(func(mi: MeshInstance3D) -> Mesh: return mi.mesh)
		var parts := _parts(twin)
		var made := 0
		var red := 0
		for mi: MeshInstance3D in parts:
			if mi != twin._chain and not known.has(mi.mesh):
				made += 1
			for i in mi.mesh.get_surface_count():
				var m := mi.get_active_material(i) as ShaderMaterial
				if m != null and m.get_shader_parameter("albedo") == Color.RED:
					red += 1
		if made > 0 or parts.size() != known.size():
			fails += 1
			print("FAIL second %s made %d of its %d meshes anew" % [old.bike_type, made, parts.size()])
		if red == 0 or old._mats.paint.get_shader_parameter("albedo") != was:
			fails += 1
			print("FAIL second %s: %d red parts, the first one is now %s" % [old.bike_type, red, old._mats.paint.get_shader_parameter("albedo")])

	# --- Baked jersey folds: stored by vertex, so they must fit the models ------
	for pair: Array in [["res://assets/rider/rider.glb", "res://assets/rider/rider_lift.png"],
			["res://assets/actors/rider_woman.glb", "res://assets/actors/rider_woman_lift.png"]]:
		var model := (load(pair[0]) as PackedScene).instantiate()
		var mi: MeshInstance3D = model.find_children("*", "MeshInstance3D", true, false)[0]
		var count := (mi.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		var lift := load(pair[1]) as Texture2D
		if lift.get_width() != 128 or lift.get_height() != 16 * ceili(count / 128.0):
			fails += 1
			print("FAIL %s does not fit its model (%d vertices): run tools/bake_jersey.py" % [pair[1], count])
		model.free()

	print("bike checks: %d failures" % fails)
	quit(1 if fails > 0 else 0)


## All that is worked out for a bike (the glow of the lights is only two triangles).
func _parts(bike: BikeModel) -> Array:
	return bike.find_children("*", "MeshInstance3D", true, false).filter(func(mi: MeshInstance3D) -> bool: return not mi.mesh is QuadMesh)
