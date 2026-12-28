# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Weather
extends Node
## Rain, wet ground and the air in between. Drives the shader globals `wetness` and
## `rain`, the cloud cover and the light of the SkyRig, and the particles that move with
## the camera: rain, pollen in backlight and a few falling leaves in the wood.
## Purely visual and audible; nothing here touches the ride physics or the training.

enum Mode { DRY, CHANGEABLE }

const STATES := ["dry", "haze", "rain", "after_rain"]
## What the sky moves towards in each state: wetness, rain, overcast, haze.
const LOOK := {
	"dry": Vector4(0.0, 0.0, 0.0, 0.0),
	"haze": Vector4(0.0, 0.0, 0.15, 1.0),
	"rain": Vector4(1.0, 1.0, 1.0, 0.6),
	"after_rain": Vector4(0.8, 0.0, 0.7, 0.4),
}
## How long a state lasts at least and at most (seconds); the change takes over a minute more.
const HOLD := {
	"dry": Vector2(240.0, 480.0), "haze": Vector2(150.0, 240.0),
	"rain": Vector2(150.0, 300.0), "after_rain": Vector2(180.0, 300.0),
}
## A ride's weather: dry, hazy, rain, wet and drying, dry again. Haze sometimes clears.
const NEXT := {"dry": ["haze"], "haze": ["rain", "rain", "dry"], "rain": ["after_rain"], "after_rain": ["dry", "dry", "haze"]}
const START := ["dry", "dry", "dry", "haze", "rain", "after_rain"]   # a ride starts in any of them
const RISE_S := 75.0     # every quantity needs at least this long for its whole range
const DRY_OUT_S := 200.0

const RAIN_SHADER := preload("res://shaders/rain.gdshader")
const DUST_SHADER := preload("res://shaders/air_dust.gdshader")
const RAIN_AMOUNT := [0, 600, 1500, 3000]   # streaks per quality; none on Low
const RAIN_FALL := 9.0       # m/s
const RAIN_LIFE := 2.6       # s: a streak falls about 23 m, from above the camera to below it

## How hard it rains right now (0..1), for the sound.
static var rain_level := 0.0

var sky: SkyRig
var camera: Camera3D
var mode := Mode.DRY
var state := "dry"         # what the sky is moving towards
var forced := false        # a debug state (--weather=) stays as it is

var _wet := 0.0
var _rain := 0.0
var _over := 0.0
var _haze := 0.0
var _hold := 0.0
var _quality := 2
var _rng := RandomNumberGenerator.new()
var _rain_fx: GPUParticles3D
var _rain_mat: ShaderMaterial
var _dust_fx: GPUParticles3D
var _dust_mat: ShaderMaterial
var _leaf_fx: GPUParticles3D
var _last_cam := Vector3.ZERO
var _vel := Vector3.ZERO
var _slow := 0.0
var _pushed := Vector2(-1.0, -1.0)   # overcast and haze as the sky last got them
var _slow_wood := 0.0
var _wood := false


func _ready() -> void:
	_rng.randomize()
	_build_rain()
	_build_dust()
	_build_leaves()
	_configure()
	_snap()


## Dry always, or a weather that comes and goes over the ride.
func set_mode(m: int, quality: int) -> void:
	_quality = quality
	_configure()
	if forced or m == mode:
		return
	mode = m as Mode
	if mode == Mode.CHANGEABLE:
		state = String(START[_rng.randi() % START.size()])
		_hold = _rng.randf_range(HOLD[state].x, HOLD[state].y)
	else:
		state = "dry"
	_snap()


## A fixed state for pictures and measurements: debug argument --weather=.
func force(name: String) -> void:
	if not STATES.has(name):
		push_error("Weather: unknown state " + name)
		return
	forced = true
	state = name
	_snap()


func wetness() -> float:
	return _wet


func raining() -> float:
	return _rain


func _snap() -> void:
	var look: Vector4 = LOOK[state]
	_wet = look.x
	_rain = look.y
	_over = look.z
	_haze = look.w
	_push(true)


func _process(delta: float) -> void:
	if mode == Mode.CHANGEABLE and not forced:
		_hold -= delta
		if _hold <= 0.0:
			var options: Array = NEXT[state]
			state = String(options[_rng.randi() % options.size()])
			_hold = _rng.randf_range(HOLD[state].x, HOLD[state].y)
	var look: Vector4 = LOOK[state]
	_wet = move_toward(_wet, look.x, delta / (RISE_S if look.x > _wet else DRY_OUT_S))
	_rain = move_toward(_rain, look.y, delta / RISE_S)
	_over = move_toward(_over, look.z, delta / RISE_S)
	_haze = move_toward(_haze, look.w, delta / RISE_S)
	_push(false)
	_follow(delta)


func _push(now: bool) -> void:
	RenderingServer.global_shader_parameter_set("wetness", _wet)
	RenderingServer.global_shader_parameter_set("rain", _rain)
	rain_level = _rain
	if sky == null:
		return
	# Light and fog are many properties: a few times a second is plenty for a slow change.
	_slow -= get_process_delta_time()
	if not now and _slow > 0.0:
		return
	_slow = 0.25
	if absf(_over - _pushed.x) > 0.003 or absf(_haze - _pushed.y) > 0.003 or now:
		_pushed = Vector2(_over, _haze)
		sky.overcast = _over
		sky.haze = _haze


func _build_rain() -> void:
	_rain_fx = GPUParticles3D.new()
	_rain_fx.name = "Rain"
	_rain_fx.amount = 600
	_rain_fx.lifetime = RAIN_LIFE
	_rain_fx.preprocess = RAIN_LIFE
	_rain_fx.local_coords = false
	_rain_fx.emitting = false
	_rain_fx.visible = false
	_rain_fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rain_fx.visibility_aabb = AABB(Vector3(-30, -30, -30), Vector3(60, 60, 60))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(10.0, 0.5, 10.0)
	pm.direction = Vector3.DOWN
	pm.spread = 0.0
	pm.initial_velocity_min = RAIN_FALL * 0.94
	pm.initial_velocity_max = RAIN_FALL * 1.06
	pm.gravity = Vector3.ZERO
	_rain_fx.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	_rain_mat = ShaderMaterial.new()
	_rain_mat.shader = RAIN_SHADER
	quad.material = _rain_mat
	_rain_fx.draw_pass_1 = quad
	add_child(_rain_fx)


func _build_dust() -> void:
	_dust_fx = GPUParticles3D.new()
	_dust_fx.name = "Pollen"
	_dust_fx.amount = 200
	_dust_fx.lifetime = 9.0
	_dust_fx.preprocess = 9.0
	_dust_fx.local_coords = false
	_dust_fx.emitting = false
	_dust_fx.visible = false
	_dust_fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_dust_fx.visibility_aabb = AABB(Vector3(-20, -10, -20), Vector3(40, 20, 40))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(11.0, 2.5, 11.0)
	pm.direction = Vector3.UP
	pm.spread = 180.0
	pm.initial_velocity_min = 0.05
	pm.initial_velocity_max = 0.3
	pm.gravity = Vector3(0.0, -0.01, 0.0)
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 0.5
	pm.turbulence_noise_scale = 2.0
	_dust_fx.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.04, 0.04)
	_dust_mat = ShaderMaterial.new()
	_dust_mat.shader = DUST_SHADER
	quad.material = _dust_mat
	_dust_fx.draw_pass_1 = quad
	add_child(_dust_fx)


## A single leaf: an ellipse of eight triangles, lit from both sides.
func _leaf_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 8
	for i in n:
		var a0 := TAU * i / n
		var a1 := TAU * (i + 1) / n
		for p: Vector3 in [Vector3.ZERO, Vector3(cos(a0) * 0.04, sin(a0) * 0.075, 0.0), Vector3(cos(a1) * 0.04, sin(a1) * 0.075, 0.0)]:
			st.set_normal(Vector3.BACK)
			st.add_vertex(p)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT_WRAP
	mat.roughness = 0.7
	var mesh := st.commit()
	mesh.surface_set_material(0, mat)
	return mesh


func _build_leaves() -> void:
	_leaf_fx = GPUParticles3D.new()
	_leaf_fx.name = "Leaves"
	_leaf_fx.amount = 16
	_leaf_fx.lifetime = 7.0
	_leaf_fx.preprocess = 7.0
	_leaf_fx.local_coords = false
	_leaf_fx.emitting = false
	_leaf_fx.visible = false
	_leaf_fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_leaf_fx.visibility_aabb = AABB(Vector3(-14, -14, -14), Vector3(28, 28, 28))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(7.0, 0.5, 7.0)
	pm.direction = Vector3.DOWN
	pm.spread = 25.0
	pm.initial_velocity_min = 0.2
	pm.initial_velocity_max = 0.8
	pm.gravity = Vector3(0.0, -1.6, 0.0)
	pm.damping_min = 1.1   # drag: a leaf drifts down at about a metre a second
	pm.damping_max = 1.4
	pm.turbulence_enabled = true
	pm.turbulence_noise_strength = 1.4
	pm.turbulence_noise_scale = 3.0
	pm.turbulence_influence_min = 0.15
	pm.turbulence_influence_max = 0.3
	pm.particle_flag_rotate_y = true
	pm.angle_min = 0.0
	pm.angle_max = 360.0
	pm.angular_velocity_min = -220.0
	pm.angular_velocity_max = 220.0
	var ramp := Gradient.new()
	ramp.colors = PackedColorArray([Color(0.42, 0.36, 0.1), Color(0.55, 0.5, 0.14), Color(0.5, 0.26, 0.09)])
	ramp.offsets = PackedFloat32Array([0.0, 0.6, 1.0])
	var tex := GradientTexture1D.new()
	tex.gradient = ramp
	pm.color_initial_ramp = tex
	_leaf_fx.process_material = pm
	_leaf_fx.draw_pass_1 = _leaf_mesh()
	add_child(_leaf_fx)


## What the quality allows: the number of streaks, and pollen and leaves from High.
func _configure() -> void:
	if _rain_fx == null:
		return
	var n: int = RAIN_AMOUNT[clampi(_quality, 0, RAIN_AMOUNT.size() - 1)]
	if n > 0 and _rain_fx.amount != n:
		_rain_fx.amount = n


func _set_emitting(fx: GPUParticles3D, on: bool) -> void:
	if fx.emitting == on:
		return
	fx.emitting = on
	fx.visible = on
	if on:
		fx.restart()   # runs the preprocess again: the air is full at once


func _follow(delta: float) -> void:
	if camera == null or not camera.is_inside_tree() or _rain_fx == null:
		return
	var cam := camera.global_position
	if delta > 0.0:
		_vel = _vel.lerp(((cam - _last_cam) / delta).limit_length(40.0), minf(1.0, delta * 8.0))
	_last_cam = cam
	var fwd := -camera.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
	var daylight := 1.0 if sky == null else clampf(0.25 + sin(deg_to_rad(sky.sun_elevation)) * 0.9, 0.1, 1.0)

	var rain_on := _quality >= 1 and _rain > 0.02
	_set_emitting(_rain_fx, rain_on)
	if rain_on:
		_rain_fx.amount_ratio = clampf(_rain, 0.05, 1.0)
		_rain_fx.global_position = cam + fwd * 8.0 + Vector3.UP * 10.0
		_rain_mat.set_shader_parameter("rel_vel", Vector3(0.0, -RAIN_FALL, 0.0) - _vel)
		_rain_mat.set_shader_parameter("tint", Color(0.8, 0.86, 0.94, 0.55) * Color(daylight, daylight, daylight, 1.0))

	var air_on := _quality >= 2 and _rain < 0.3 and sky != null and sky.sun_elevation > 1.0
	_set_emitting(_dust_fx, air_on)
	if air_on:
		_dust_fx.global_position = cam + fwd * 8.0 + Vector3.UP * 1.5
		_dust_mat.set_shader_parameter("strength", clampf(1.0 - _rain * 3.0, 0.0, 1.0) * smoothstep(1.0, 12.0, sky.sun_elevation))

	_slow_wood -= delta
	if _slow_wood <= 0.0:
		_slow_wood = 0.5
		_wood = _quality >= 2 and WorldBuilder.canopy_at(cam.x, cam.z) > 0.35
	_set_emitting(_leaf_fx, _wood)
	if _wood:
		_leaf_fx.global_position = cam + Vector3.UP * 7.0
