# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name BoatWake
extends Node3D
## What a boat does to the water: foam and a shadow round the hull, the bow wave
## and the V behind it, puddles where a blade pulled, droplets at the catch and
## the release, and spray over the bow in white water. A BoatAvatar owns one and
## feeds it its pace; the avatar's origin lies on the waterline.
##
## The look is one flat quad (shaders/boat_wake.gdshader) plus a handful of small
## ones and a few droplets, all alpha blended: a few draw calls a boat.

const WAKE_SHADER := preload("res://shaders/boat_wake.gdshader")
const RIPPLE_SHADER := preload("res://shaders/ripple.gdshader")
const PUDDLES := 20
const DROPLETS := 4              # emitters, used in turn
const PUDDLE_LIFE := 2.6
const PUDDLE_EVERY := 0.3       # seconds between two puddles of one blade

static var _noise: NoiseTexture2D
## The Low preset: no droplets and no spray, fewer puddles (Quality.apply sets it).
static var lean := false

var _mat: ShaderMaterial
var _ripple_mat: ShaderMaterial
var _plane: MeshInstance3D
var _travel := 0.0
var _puddles: Array[MeshInstance3D] = []
var _ages: Array[float] = []
var _next_puddle := 0
var _since: Array[float] = [9.0, 9.0]       # per blade: seconds since its last puddle
var _drops: Array[CPUParticles3D] = []
var _next_drop := 0
var _bow: CPUParticles3D
var _drop_mat: StandardMaterial3D
var _day := 1.0
var _current := Vector3.ZERO       # where the water runs, m/s


## `hull`: half length and half beam at the waterline. `strength`: how much of a
## wake it makes (a racing scull hardly any, a raft a lot).
func setup(hull: Vector2, strength := 1.0) -> void:
	name = "Wake"
	_mat = ShaderMaterial.new()
	_mat.shader = WAKE_SHADER
	_mat.render_priority = 10          # over the river's ribbon, which writes depth
	_mat.set_shader_parameter("noise_tex", _noise_tex())
	_mat.set_shader_parameter("hull", hull)
	_mat.set_shader_parameter("strength", strength)
	var extent := Vector2(6.0, hull.x + 26.0)
	_mat.set_shader_parameter("extent", extent)
	var plane := PlaneMesh.new()
	var front := hull.x + 3.8
	plane.size = Vector2(extent.x * 2.0, extent.y + front)
	plane.center_offset = Vector3(0.0, 0.0, (extent.y - front) * 0.5)
	_plane = MeshInstance3D.new()
	_plane.mesh = plane
	_plane.material_override = _mat
	_plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_plane.extra_cull_margin = 4.0
	add_child(_plane)
	_ripple_mat = ShaderMaterial.new()
	_ripple_mat.shader = RIPPLE_SHADER
	_ripple_mat.render_priority = 11
	_ripple_mat.set_shader_parameter("noise_tex", _noise_tex())
	_ripple_mat.set_shader_parameter("life", PUDDLE_LIFE)
	var quad := PlaneMesh.new()
	quad.size = Vector2.ONE
	for i in PUDDLES:
		var m := MeshInstance3D.new()
		m.mesh = quad
		m.material_override = _ripple_mat
		m.top_level = true             # stays where the water was pulled
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.visible = false
		add_child(m)
		_puddles.append(m)
		_ages.append(99.0)
	_drop_mat = StandardMaterial3D.new()
	_drop_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_drop_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_drop_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_drop_mat.vertex_color_use_as_albedo = true
	_drop_mat.albedo_color = Color(0.86, 0.93, 0.98)
	var bead := SphereMesh.new()
	bead.radius = 0.0085
	bead.height = 0.028
	bead.radial_segments = 10
	bead.rings = 5
	bead.material = _drop_mat
	for i in DROPLETS:
		_drops.append(_emitter(bead, 22, 0.58, 0.9, 2.5, true))
	_bow = _emitter(bead, 42, 0.65, 1.1, 2.4, false)
	_bow.position = Vector3(0.0, 0.12, -hull.x + 0.25)
	_bow.direction = Vector3(0.0, 1.0, -0.35)
	_bow.spread = 65.0
	_bow.emitting = false


## A seamless noise for the foam, made once.
static func _noise_tex() -> NoiseTexture2D:
	if _noise == null:
		var n := FastNoiseLite.new()
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.frequency = 0.035
		n.fractal_octaves = 3
		_noise = NoiseTexture2D.new()
		_noise.noise = n
		_noise.seamless = true
		_noise.width = 256
		_noise.height = 256
	return _noise


func _emitter(mesh: Mesh, amount: int, life: float, v_min: float, v_max: float, burst: bool) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.mesh = mesh
	Emitters.set_amount(p, amount)
	p.lifetime = life
	p.local_coords = false            # droplets keep falling where they were thrown
	p.one_shot = burst
	p.explosiveness = 1.0 if burst else 0.0
	p.direction = Vector3.UP
	p.spread = 52.0
	p.initial_velocity_min = v_min
	p.initial_velocity_max = v_max
	p.gravity = Vector3(0.0, -9.8, 0.0)
	p.particle_flag_align_y = true
	p.scale_amount_min = 0.45
	p.scale_amount_max = 1.15
	var fade := Gradient.new()
	fade.colors = PackedColorArray([Color(1, 1, 1, 0.72), Color(1, 1, 1, 0.52), Color(1, 1, 1, 0.0)])
	fade.offsets = PackedFloat32Array([0.0, 0.65, 1.0])
	p.color_ramp = fade
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.emitting = false
	add_child(p)
	return p


## Every frame. `v`: metres a second over the ground, `current`: how fast the water
## itself runs along the bow. `wild` 0..1: white water.
func update(dt: float, v: float, wild: float, night: bool, current := 0.0) -> void:
	_current = -global_transform.basis.z * current
	v = maxf(v - current, 0.0)             # through the water
	_travel = fposmod(_travel + v * dt, 512.0)
	_mat.set_shader_parameter("speed", clampf(v / 4.0, 0.0, 1.3))
	_mat.set_shader_parameter("travel", _travel)
	_mat.set_shader_parameter("rough", wild)
	var day := 0.0 if night else 1.0
	if not is_equal_approx(day, _day):
		_day = day
		_mat.set_shader_parameter("day", day)
		_ripple_mat.set_shader_parameter("day", day)
		_drop_mat.albedo_color = Color(0.86, 0.93, 0.98) * lerpf(0.25, 1.0, day)
	# Over the white water's humps, which can stand 20 cm high.
	_plane.position.y = 0.03 + 0.1 * wild
	for i in PUDDLES:
		if _ages[i] < PUDDLE_LIFE:
			_ages[i] += dt
			var m := _puddles[i]
			m.global_position += _current * dt       # they drift with the river
			m.set_instance_shader_parameter("age", _ages[i])
			m.visible = _ages[i] < PUDDLE_LIFE
	for k in _since.size():
		_since[k] += dt
	_bow.emitting = v * wild > 0.9 and not lean


## A blade is in the water at `at` (world): `blade` 0 or 1; `entering` in the frame it gets there.
func pull(blade: int, at: Vector3, entering: bool, strength := 1.0) -> void:
	if entering:
		_throw(at, 1.0)
		_puddle(at, 1.0, 0.9 * strength)
		_since[blade] = 0.0
	elif _since[blade] > PUDDLE_EVERY:
		_since[blade] = 0.0
		_puddle(at, 0.7, 0.55 * strength)


## The blade comes out of the water at `at` (world): droplets and a last puddle.
func lift(at: Vector3, strength := 1.0) -> void:
	_throw(at + Vector3(0.0, 0.05, 0.0), 1.0 * strength)
	_puddle(at, 0.9, 0.7 * strength)


func _puddle(at: Vector3, size: float, power: float) -> void:
	var i := _next_puddle
	_next_puddle = (i + 1) % (PUDDLES / 2 if lean else PUDDLES)
	var m := _puddles[i]
	m.global_position = Vector3(at.x, global_position.y + 0.04, at.z)
	m.scale = Vector3.ONE * (1.0 * size)
	m.rotation.y = randf() * TAU
	_ages[i] = 0.0
	m.set_instance_shader_parameter("age", 0.0)
	m.set_instance_shader_parameter("power", power)
	m.set_instance_shader_parameter("seed", randf())
	m.visible = true


func _throw(at: Vector3, power: float) -> void:
	if lean:
		return
	var p := _drops[_next_drop]
	_next_drop = (_next_drop + 1) % DROPLETS
	p.global_position = at
	p.initial_velocity_max = 2.9 * power
	p.restart()
	p.emitting = true
