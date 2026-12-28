# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideEffects
extends Node3D
## Dynamic sprint, effort, surface, and volcano-heat visuals around the rider:
##   - High-speed aerodynamic slipstream wind streaks and dynamic FOV boost
##   - Wet-road rear/front tyre mist plumes and water-droplet rooster tails
##   - Dirt/MTB trail dust clouds and kicked-up gravel flecks
##   - Drifting glowing embers on the volcano map
##   - Peripheral sprint/effort screen focus (Medium..Ultra; skipped on Low)
## Purely visual; never touches ride physics or training metrics.

const SPRAY_SHADER := preload("res://shaders/wheel_spray.gdshader")
const WIND_SHADER := preload("res://shaders/wind_streak.gdshader")
const ATMO_SHADER := preload("res://shaders/ride_atmosphere.gdshader")

# Speed (m/s) and effort (power / FTP) thresholds.
const SPEED_WIND_LO := 12.0     # ~43 km/h: wind streaks begin
const SPEED_WIND_HI := 21.0     # ~76 km/h: full downhill/sprint rush
const EFFORT_LO := 1.30         # 130% FTP: anaerobic effort focus begins
const EFFORT_HI := 1.95         # 195% FTP: all-out sprint peak
const MAX_FOV_BOOST := 3.8      # degrees added to chase/close/head cameras at peak speed

# Live smoothed state (0..1) exposed for camera integration and tests.
var speed_rush := 0.0
var effort_rush := 0.0
var spray_level := 0.0
var dust_level := 0.0
var heat_level := 0.0
var fov_boost := 0.0

var _quality := 2
var _frozen := false
var _spray_mist: CPUParticles3D
var _spray_mist_mat: ShaderMaterial
var _spray_drops: CPUParticles3D
var _spray_drops_mat: ShaderMaterial
var _front_spray: CPUParticles3D
var _trail_dust: CPUParticles3D
var _trail_dust_mat: ShaderMaterial
var _trail_gravel: CPUParticles3D
var _trail_gravel_mat: ShaderMaterial
var _wind_streaks: CPUParticles3D
var _wind_mat: ShaderMaterial
var _embers: CPUParticles3D
var _ember_mat: ShaderMaterial
var _overlay_layer: CanvasLayer
var _overlay_rect: ColorRect
var _overlay_mat: ShaderMaterial


func _ready() -> void:
	_build_emitters()
	_build_overlay()
	_apply_quality()


## Scales particle counts and toggles screen-space post effects by graphics preset (0..3).
func set_quality(q: int) -> void:
	_quality = clampi(q, 0, 3)
	_apply_quality()


func _all_emitters() -> Array[CPUParticles3D]:
	return [_spray_mist, _spray_drops, _front_spray, _trail_dust, _trail_gravel, _wind_streaks, _embers]


## Freezes or resumes all particle emitters (e.g. while the ride is paused).
func set_frozen(frozen: bool) -> void:
	if frozen == _frozen:
		return
	_frozen = frozen
	var s := 0.0 if frozen else 1.0
	for p: CPUParticles3D in _all_emitters():
		if p != null:
			p.speed_scale = s
	if frozen and _overlay_rect != null:
		_overlay_rect.visible = false


## Stops all active emitters and resets smoothed levels (e.g. when starting a new ride).
func reset() -> void:
	_frozen = false
	speed_rush = 0.0
	effort_rush = 0.0
	spray_level = 0.0
	dust_level = 0.0
	heat_level = 0.0
	fov_boost = 0.0
	for p: CPUParticles3D in _all_emitters():
		if p != null:
			p.emitting = false
			p.speed_scale = 1.0
	if _overlay_rect != null:
		_overlay_rect.visible = false


## Updates all sprint, effort, wheel-spray, trail-dust, and volcano-heat visuals.
func update_effects(delta: float, rider_pos: Vector3, fwd: Vector3, speed: float, power: float, ftp: float,
		wetness: float, is_trail: bool, is_volcano: bool, volcano_heat: float, rear_slip: float,
		wb_rear: float, wb_front: float, afloat: bool, show_screen_fx: bool) -> void:
	if _spray_mist == null:
		return
	var flat := Vector3(fwd.x, 0.0, fwd.z)
	flat = flat.normalized() if flat.length_squared() > 1e-4 else Vector3.FORWARD
	var k := 1.0 - exp(-maxf(delta, 0.0) * 5.0)
	if delta <= 0.0:
		k = 1.0

	var eff := power / maxf(ftp, 80.0)
	var target_speed_rush := 0.0 if afloat else smoothstep(SPEED_WIND_LO, SPEED_WIND_HI, speed)
	var target_effort_rush := 0.0 if (afloat or speed < 4.5) else smoothstep(EFFORT_LO, EFFORT_HI, eff)
	var target_spray := 0.0 if (afloat or wetness < 0.12) else smoothstep(3.8, 12.5, speed) * smoothstep(0.12, 0.75, wetness)
	var slip_boost := clampf(absf(rear_slip) * 4.5, 0.0, 0.65)
	var target_dust := 0.0 if (afloat or not is_trail) else clampf(
		smoothstep(3.0, 10.5, speed) * (0.75 + 0.35 * target_effort_rush + slip_boost) * lerpf(1.0, 0.42, wetness),
		0.0, 1.0)
	var target_heat := 0.0 if (afloat or not is_volcano) else clampf(volcano_heat * (1.0 - 0.65 * wetness), 0.0, 1.0)

	speed_rush = lerpf(speed_rush, target_speed_rush, k)
	effort_rush = lerpf(effort_rush, target_effort_rush, k)
	spray_level = lerpf(spray_level, target_spray, k)
	dust_level = lerpf(dust_level, target_dust, k)
	heat_level = lerpf(heat_level, target_heat, k)
	fov_boost = MAX_FOV_BOOST * clampf(maxf(speed_rush, effort_rush * 0.65), 0.0, 1.0)

	var rear_pt := rider_pos - flat * (wb_rear + 0.14)
	var front_pt := rider_pos + flat * (wb_front - 0.14)

	# 1. Wet-road tyre spray mist & water-droplet rooster tail.
	var spray_on := spray_level > 0.04
	_spray_mist.emitting = spray_on
	_spray_drops.emitting = spray_on
	_front_spray.emitting = spray_on and _quality >= 1
	if spray_on:
		var spd := maxf(speed, 4.0)
		_spray_mist.global_position = rear_pt + Vector3.UP * 0.08
		_spray_mist.direction = (-flat * 0.82 + Vector3.UP * 0.56).normalized()
		_spray_mist.initial_velocity_min = 0.8 + spd * 0.05
		_spray_mist.initial_velocity_max = 1.6 + spd * 0.11
		_spray_mist_mat.set_shader_parameter("opacity", clampf(0.06 + 0.08 * spray_level, 0.0, 0.14))

		_spray_drops.global_position = rear_pt + Vector3.UP * 0.06
		_spray_drops.direction = (-flat * 0.68 + Vector3.UP * 0.72).normalized()
		_spray_drops.initial_velocity_min = spd * 0.14
		_spray_drops.initial_velocity_max = spd * 0.30
		_spray_drops_mat.set_shader_parameter("opacity", clampf(0.20 + 0.24 * spray_level, 0.0, 0.44))

		_front_spray.global_position = front_pt + Vector3.UP * 0.05
		_front_spray.direction = (-flat * 0.88 + Vector3.UP * 0.46).normalized()
		_front_spray.initial_velocity_min = 0.6 + spd * 0.04
		_front_spray.initial_velocity_max = 1.3 + spd * 0.09

	# 2. Dirt / MTB trail dust plume & gravel flecks.
	var dust_on := dust_level > 0.04
	_trail_dust.emitting = dust_on
	_trail_gravel.emitting = dust_on
	if dust_on:
		var spd := maxf(speed, 3.5)
		_trail_dust.global_position = rear_pt + Vector3.UP * 0.08
		_trail_dust.direction = (-flat * 0.84 + Vector3.UP * 0.50).normalized()
		_trail_dust.initial_velocity_min = 0.8 + spd * 0.07
		_trail_dust.initial_velocity_max = 1.8 + spd * 0.14
		_trail_dust_mat.set_shader_parameter("opacity", clampf(0.15 + 0.16 * dust_level, 0.0, 0.31))

		_trail_gravel.global_position = rear_pt + Vector3.UP * 0.06
		_trail_gravel.direction = (-flat * 0.66 + Vector3.UP * 0.74).normalized()
		_trail_gravel.initial_velocity_min = spd * 0.18
		_trail_gravel.initial_velocity_max = spd * (0.36 + 0.12 * target_effort_rush)
		_trail_gravel_mat.set_shader_parameter("opacity", clampf(0.36 + 0.26 * dust_level, 0.0, 0.62))

	# 3. High-speed / sprint 3D slipstream wind streaks around the peripheral flight tunnel.
	var rush := maxf(speed_rush, effort_rush * 0.78)
	var wind_on := rush > 0.04
	_wind_streaks.emitting = wind_on
	if wind_on:
		var right := flat.cross(Vector3.UP).normalized()
		var basis := Basis(right, Vector3.UP, -flat).orthonormalized()
		var anchor := rider_pos + flat * (8.5 + speed * 0.35) + Vector3.UP * 1.55
		_wind_streaks.global_transform = Transform3D(basis, anchor)
		_wind_streaks.direction = Vector3(0.0, 0.0, 1.0)    # local +Z is world -flat (rushing past camera)
		_wind_streaks.initial_velocity_min = maxf(speed * 1.15, 14.0)
		_wind_streaks.initial_velocity_max = maxf(speed * 1.70, 22.0)
		_wind_mat.set_shader_parameter("intensity", clampf(0.20 + 0.48 * rush, 0.0, 0.68))
		_wind_mat.set_shader_parameter("sprint_warmth", effort_rush)

	# 4. Volcanic floating embers.
	var ember_on := heat_level > 0.08
	_embers.emitting = ember_on
	if ember_on:
		_embers.global_position = rider_pos + flat * 9.0 + Vector3.UP * 1.5
		_ember_mat.set_shader_parameter("intensity", clampf(0.45 + 0.90 * heat_level, 0.0, 1.35))

	# 5. Screen-space sprint focus (Medium..Ultra only).
	var screen_active := show_screen_fx and _quality >= 1 and (speed_rush > 0.015 or effort_rush > 0.015)
	if _overlay_rect != null:
		_overlay_rect.visible = screen_active
		if screen_active:
			_overlay_mat.set_shader_parameter("speed_rush", speed_rush)
			_overlay_mat.set_shader_parameter("effort_rush", effort_rush)


## Computes volcanic heat intensity (0..1) from the rider's position on the volcano map.
static func sample_volcano_heat(world: WorldGen, pos: Vector3) -> float:
	if world == null:
		return 0.0
	var heat := 0.35    # warm volcanic atmosphere baseline
	var best_d2 := INF
	for flow: PackedVector3Array in world.features.get("lava", []):
		for i in range(0, flow.size(), 4):
			var d2 := pos.distance_squared_to(flow[i])
			if d2 < best_d2:
				best_d2 = d2
	if best_d2 < INF:
		heat = maxf(heat, 1.0 - smoothstep(25.0, 260.0, sqrt(best_d2)))
	# More embers high up, near the crater rim.
	heat = maxf(heat, smoothstep(140.0, 340.0, pos.y) * 0.92)
	return clampf(heat, 0.0, 1.0)


# --- Builders ------------------------------------------------------------------------

func _apply_quality() -> void:
	if _spray_mist == null:
		return
	var q := _quality
	Emitters.set_amount(_spray_mist, [14, 24, 34, 46][q])
	Emitters.set_amount(_spray_drops, [20, 36, 54, 74][q])
	Emitters.set_amount(_front_spray, [6, 10, 14, 18][q])
	Emitters.set_amount(_trail_dust, [18, 30, 48, 66][q])
	Emitters.set_amount(_trail_gravel, [16, 28, 42, 56][q])
	Emitters.set_amount(_wind_streaks, [18, 30, 46, 64][q])
	Emitters.set_amount(_embers, [22, 40, 64, 90][q])
	if _overlay_rect != null and q == 0:
		_overlay_rect.visible = false


func _build_emitters() -> void:
	# Shared puff quad and crossed-streak meshes.
	_spray_mist_mat = ShaderMaterial.new()
	_spray_mist_mat.shader = SPRAY_SHADER
	_spray_mist_mat.set_shader_parameter("streak_mode", false)
	_spray_mist_mat.set_shader_parameter("gloss", 0.55)
	var mist_mesh := QuadMesh.new()
	mist_mesh.size = Vector2(0.24, 0.24)
	mist_mesh.material = _spray_mist_mat
	_spray_mist = _make_plume_emitter(mist_mesh, 0.34, 9.0, Vector3(0.0, -0.9, 0.0),
		Color(0.62, 0.69, 0.76), Color(0.50, 0.58, 0.66), 0.35, 1.35)
	add_child(_spray_mist)

	_front_spray = _make_plume_emitter(mist_mesh, 0.26, 8.5, Vector3(0.0, -1.2, 0.0),
		Color(0.62, 0.69, 0.76), Color(0.50, 0.58, 0.66), 0.22, 0.85)
	add_child(_front_spray)

	_spray_drops_mat = ShaderMaterial.new()
	_spray_drops_mat.shader = SPRAY_SHADER
	_spray_drops_mat.set_shader_parameter("streak_mode", true)
	_spray_drops_mat.set_shader_parameter("gloss", 0.72)
	var drop_mesh := _crossed_streak_mesh(0.009, 0.14)
	drop_mesh.surface_set_material(0, _spray_drops_mat)
	_spray_drops = _make_streak_spray_emitter(drop_mesh, 0.32, 9.5, Vector3(0.0, -9.8, 0.0),
		Color(0.74, 0.81, 0.88), Color(0.56, 0.66, 0.76))
	add_child(_spray_drops)

	# Dirt trail dust plume & gravel flecks.
	_trail_dust_mat = ShaderMaterial.new()
	_trail_dust_mat.shader = SPRAY_SHADER
	_trail_dust_mat.set_shader_parameter("streak_mode", false)
	_trail_dust_mat.set_shader_parameter("gloss", 0.05)
	var dust_mesh := QuadMesh.new()
	dust_mesh.size = Vector2(0.46, 0.46)
	dust_mesh.material = _trail_dust_mat
	_trail_dust = _make_plume_emitter(dust_mesh, 0.78, 20.0, Vector3(0.0, -0.40, 0.0),
		Color(0.70, 0.56, 0.39), Color(0.53, 0.41, 0.28), 0.36, 1.90)
	add_child(_trail_dust)

	_trail_gravel_mat = ShaderMaterial.new()
	_trail_gravel_mat.shader = SPRAY_SHADER
	_trail_gravel_mat.set_shader_parameter("streak_mode", true)
	_trail_gravel_mat.set_shader_parameter("gloss", 0.0)
	var gravel_mesh := _crossed_streak_mesh(0.022, 0.10)
	gravel_mesh.surface_set_material(0, _trail_gravel_mat)
	_trail_gravel = _make_streak_spray_emitter(gravel_mesh, 0.44, 15.0, Vector3(0.0, -10.5, 0.0),
		Color(0.40, 0.31, 0.20), Color(0.24, 0.18, 0.12))
	add_child(_trail_gravel)

	# High-speed slipstream wind streaks in a hollow peripheral ring around the rider.
	_wind_mat = ShaderMaterial.new()
	_wind_mat.shader = WIND_SHADER
	_wind_mat.set_shader_parameter("ember_mode", false)
	var wind_mesh := _crossed_streak_mesh(0.012, 1.85)
	wind_mesh.surface_set_material(0, _wind_mat)
	_wind_streaks = CPUParticles3D.new()
	_wind_streaks.emitting = false
	_wind_streaks.local_coords = false
	Emitters.set_amount(_wind_streaks, 46)
	_wind_streaks.lifetime = 0.62
	_wind_streaks.randomness = 0.35
	_wind_streaks.spread = 3.0
	_wind_streaks.gravity = Vector3.ZERO
	_wind_streaks.particle_flag_align_y = true
	_wind_streaks.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
	_wind_streaks.emission_ring_axis = Vector3(0.0, 0.0, 1.0)
	_wind_streaks.emission_ring_radius = 5.4
	_wind_streaks.emission_ring_inner_radius = 2.45
	_wind_streaks.emission_ring_height = 7.0
	_wind_streaks.scale_amount_min = 0.70
	_wind_streaks.scale_amount_max = 1.25
	_wind_streaks.mesh = wind_mesh
	_wind_streaks.color_ramp = _fade_ramp(0.20, 0.65)
	_wind_streaks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_wind_streaks.extra_cull_margin = 18.0
	add_child(_wind_streaks)

	# Glowing floating volcanic embers.
	_ember_mat = ShaderMaterial.new()
	_ember_mat.shader = WIND_SHADER
	_ember_mat.set_shader_parameter("ember_mode", true)
	var ember_mesh := QuadMesh.new()
	ember_mesh.size = Vector2(0.10, 0.10)
	ember_mesh.material = _ember_mat
	_embers = CPUParticles3D.new()
	_embers.emitting = false
	_embers.local_coords = false
	Emitters.set_amount(_embers, 64)
	_embers.lifetime = 3.0
	_embers.randomness = 0.45
	_embers.direction = Vector3(0.25, 1.0, 0.15).normalized()
	_embers.spread = 55.0
	_embers.initial_velocity_min = 0.7
	_embers.initial_velocity_max = 2.0
	_embers.gravity = Vector3(0.0, 0.32, 0.0)
	_embers.damping_min = 0.35
	_embers.damping_max = 0.85
	_embers.scale_amount_min = 0.50
	_embers.scale_amount_max = 1.20
	_embers.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	_embers.emission_box_extents = Vector3(9.5, 2.6, 9.0)
	_embers.mesh = ember_mesh
	var ecols := Gradient.new()
	ecols.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	ecols.colors = PackedColorArray([Color(1.0, 0.42, 0.08), Color(1.0, 0.72, 0.18), Color(1.0, 0.88, 0.36)])
	_embers.color_initial_ramp = ecols
	_embers.color_ramp = _fade_ramp(0.15, 0.72)
	_embers.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_embers.extra_cull_margin = 20.0
	add_child(_embers)


func _build_overlay() -> void:
	_overlay_layer = CanvasLayer.new()
	_overlay_layer.layer = 0    # strictly behind RideHud (layer 1) and menus (layer 10)
	add_child(_overlay_layer)
	_overlay_mat = ShaderMaterial.new()
	_overlay_mat.shader = ATMO_SHADER
	_overlay_rect = ColorRect.new()
	_overlay_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_rect.material = _overlay_mat
	_overlay_rect.visible = false
	_overlay_layer.add_child(_overlay_rect)


static func _make_plume_emitter(mesh: Mesh, life: float, spread: float, grav: Vector3,
		col_a: Color, col_b: Color, sc_start: float, sc_end: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.local_coords = false
	Emitters.set_amount(p, 64)
	p.lifetime = life
	p.randomness = 0.38
	p.spread = spread
	p.gravity = grav
	p.damping_min = 1.6
	p.damping_max = 3.2
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.06
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, sc_start))
	curve.add_point(Vector2(0.45, lerpf(sc_start, sc_end, 0.6)))
	curve.add_point(Vector2(1.0, sc_end))
	p.scale_amount_curve = curve
	p.mesh = mesh
	var cols := Gradient.new()
	cols.offsets = PackedFloat32Array([0.0, 1.0])
	cols.colors = PackedColorArray([col_a, col_b])
	p.color_initial_ramp = cols
	p.color_ramp = _fade_ramp(0.10, 0.55)
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.extra_cull_margin = 10.0
	return p


static func _make_streak_spray_emitter(mesh: Mesh, life: float, spread: float, grav: Vector3,
		col_a: Color, col_b: Color) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.local_coords = false
	Emitters.set_amount(p, 80)
	p.lifetime = life
	p.randomness = 0.35
	p.spread = spread
	p.gravity = grav
	p.damping_min = 0.6
	p.damping_max = 1.5
	p.particle_flag_align_y = true
	p.scale_amount_min = 0.7
	p.scale_amount_max = 1.35
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.05
	p.mesh = mesh
	var cols := Gradient.new()
	cols.offsets = PackedFloat32Array([0.0, 1.0])
	cols.colors = PackedColorArray([col_a, col_b])
	p.color_initial_ramp = cols
	p.color_ramp = _fade_ramp(0.06, 0.65)
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.extra_cull_margin = 10.0
	return p


static func _fade_ramp(fade_in: float, fade_out_start: float) -> Gradient:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, fade_in, fade_out_start, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	return g


static func _crossed_streak_mesh(width: float, length: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hw := width * 0.5
	var hh := length * 0.5
	for plane in 2:
		var a := Vector3(-hw, hh, 0.0) if plane == 0 else Vector3(0.0, hh, -hw)
		var b := Vector3(hw, hh, 0.0) if plane == 0 else Vector3(0.0, hh, hw)
		var c := Vector3(hw, -hh, 0.0) if plane == 0 else Vector3(0.0, -hh, hw)
		var d := Vector3(-hw, -hh, 0.0) if plane == 0 else Vector3(0.0, -hh, -hw)
		var pts := [a, b, c, d]
		var uvs := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
		for idx: int in [0, 1, 2, 0, 2, 3]:
			st.set_uv(uvs[idx])
			st.add_vertex(pts[idx])
	return st.commit()
