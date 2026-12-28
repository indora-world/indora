# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name VehicleModel
extends Node3D
## Motor vehicles of the traffic. All of them are invented designs without names,
## badges or lettering (pictures and models: tools/meshy.py, made ready for the
## game by tools/blender_vehicles.py). Six kinds:
##   - "city"      : tiny five-door city car with a dark roof (calm, cheerful colours)
##   - "hatch"     : round compact hatchback (calm)
##   - "suv"       : tall family SUV (aggressive, keeps close)
##   - "sports"    : low coupe (fast & smooth)
##   - "sportbike" : fully faired motorcycle + rider in leathers (crazy road riding)
##   - "dirtbike"  : scrambler motorcycle + rider (trails)
##
## Space: x right, y up, -z forward, origin on the ground at wheelbase centre.

const KIND_CITY := "city"
const KIND_SUV := "suv"
const KIND_HATCH := "hatch"
const KIND_SPORTS := "sports"
const KIND_DIRTBIKE := "dirtbike"
const KIND_SPORTBIKE := "sportbike"
const KINDS: Array[String] = [KIND_CITY, KIND_SUV, KIND_HATCH, KIND_SPORTS, KIND_DIRTBIKE, KIND_SPORTBIKE]

const FOLDER := "res://assets/vehicles/"
const FILES := {
	KIND_CITY: "car_city", KIND_SUV: "car_suv", KIND_HATCH: "car_hatch", KIND_SPORTS: "car_sports",
	KIND_DIRTBIKE: "moto_enduro", KIND_SPORTBIKE: "moto_sport",
}
const SHADER := preload("res://shaders/vehicle.gdshader")
const LIGHT_GLOW_SHADER := preload("res://shaders/bike_light_glow.gdshader")

const LIGHTS_OFF := 0
const LIGHTS_EMISSIVE := 1
const LIGHTS_REMOTE := 2

## Paint colours, and how metallic the paint is.
const PAINTS := {
	KIND_CITY: [Color(0.62, 0.05, 0.05), Color(0.23, 0.50, 0.56), Color(0.86, 0.86, 0.83), Color(0.80, 0.36, 0.06),
		Color(0.36, 0.52, 0.16), Color(0.30, 0.10, 0.24)],
	KIND_SUV: [Color(0.10, 0.11, 0.13), Color(0.05, 0.10, 0.20), Color(0.82, 0.83, 0.83), Color(0.22, 0.20, 0.17),
		Color(0.08, 0.15, 0.12), Color(0.34, 0.06, 0.06)],
	KIND_HATCH: [Color(0.55, 0.57, 0.59), Color(0.84, 0.80, 0.68), Color(0.50, 0.06, 0.07), Color(0.12, 0.28, 0.46),
		Color(0.18, 0.36, 0.33), Color(0.78, 0.58, 0.14)],
	KIND_SPORTS: [Color(0.60, 0.03, 0.03), Color(0.82, 0.52, 0.03), Color(0.50, 0.52, 0.54), Color(0.05, 0.28, 0.46),
		Color(0.03, 0.12, 0.07), Color(0.78, 0.76, 0.70)],
	KIND_DIRTBIKE: [Color(0.76, 0.22, 0.03), Color(0.06, 0.18, 0.46), Color(0.52, 0.05, 0.04), Color(0.80, 0.72, 0.50)],
	KIND_SPORTBIKE: [Color(0.62, 0.03, 0.04), Color(0.04, 0.12, 0.42), Color(0.78, 0.78, 0.76), Color(0.05, 0.05, 0.06),
		Color(0.80, 0.48, 0.03)],
}
const METALLIC := {KIND_CITY: 0.12, KIND_SUV: 0.45, KIND_HATCH: 0.3, KIND_SPORTS: 0.4, KIND_DIRTBIKE: 0.1, KIND_SPORTBIKE: 0.25}

@export var kind := KIND_SUV
@export var paint_col := Color(0.12, 0.13, 0.15)

static var _info := {}

var _body: Node3D
var _steer_nodes: Array[Node3D] = []
var _wheels: Array[Node3D] = []
var _wheel_r: Array[float] = []
var _mat: ShaderMaterial
var _tail_lamp: StandardMaterial3D      # only where the model itself has no tail light
var _head_glow_mat: ShaderMaterial
var _tail_glow_mat: ShaderMaterial
var _head_spot: SpotLight3D
var _head_glows: Array[MeshInstance3D] = []
var _tail_glows: Array[MeshInstance3D] = []
var _head_e := 0.0
var _tail_e := 0.0

var _wb_front := 1.45
var _wb_rear := 1.45
var _wheel_way := 0.0                   # metres rolled
var _light_mode := LIGHTS_OFF
var _flash := 0.0
var _braking := false


func is_motorcycle() -> bool:
	return kind == KIND_DIRTBIKE or kind == KIND_SPORTBIKE


func wheelbase_front() -> float:
	return _wb_front


func wheelbase_rear() -> float:
	return _wb_rear


func wheel_count() -> int:
	return _wheels.size()


func flash_level() -> float:
	return _flash


func light_mode() -> int:
	return _light_mode


## How bright the lamps are right now (0 = off).
func head_energy() -> float:
	return _head_e


func tail_energy() -> float:
	return _tail_e


## Axles, sizes and lamp positions of one model.
static func info(k: String) -> Dictionary:
	if _info.is_empty():
		_info = JSON.parse_string(FileAccess.get_file_as_string(FOLDER + "models.json"))
	return _info[FILES[k]]


## Loads the models of these kinds now, so that nothing stutters later on.
static func warm_up(kinds: Array) -> Array[Resource]:
	var out: Array[Resource] = []
	for k: String in kinds:
		var f: String = FOLDER + FILES[k]
		for ending: String in [".glb", "_color.webp", "_mask.webp", "_orm.webp", "_normal.webp"]:
			out.append(load(f + ending))
	return out


func setup(vehicle_kind: String, paint := Color(-1, 0, 0), seed_val := 1) -> void:
	kind = vehicle_kind if vehicle_kind in KINDS else KIND_SUV
	var pal: Array = PAINTS[kind]
	paint_col = paint if paint.r >= 0.0 else pal[posmod(seed_val, pal.size())]
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	var f: String = FOLDER + FILES[kind]
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	_mat.set_shader_parameter("color_tex", load(f + "_color.webp"))
	_mat.set_shader_parameter("mask_tex", load(f + "_mask.webp"))
	_mat.set_shader_parameter("orm_tex", load(f + "_orm.webp"))
	_mat.set_shader_parameter("normal_tex", load(f + "_normal.webp"))
	_mat.set_shader_parameter("paint", paint_col)
	_mat.set_shader_parameter("paint_metallic", METALLIC[kind])
	var model := (load(f + ".glb") as PackedScene).instantiate() as Node3D
	var data := info(kind)
	_take(model, "body", _body)
	for w: Dictionary in data.wheels:
		var p: Array = w.pos
		var holder := Node3D.new()
		holder.position = Vector3(p[0], p[1], p[2])
		_body.add_child(holder)
		var spin := Node3D.new()
		holder.add_child(spin)
		_take(model, w.name, spin)
		_wheels.append(spin)
		_wheel_r.append(float(w.r))
		if float(p[2]) < 0.0:
			_steer_nodes.append(holder)
			_wb_front = -float(p[2])
		else:
			_wb_rear = float(p[2])
	model.free()
	var base := _wb_front + _wb_rear
	ContactShadow.add_to(self, Vector2(1.1, base + 0.9) if is_motorcycle() else Vector2(2.5, base + 2.3),
			0.6 if is_motorcycle() else 0.82, base if is_motorcycle() else 0.0, Vector3(0.0, 0.0, (_wb_rear - _wb_front) * 0.5))
	_build_lamps(data)
	_apply_lights()


## Moves one mesh of the imported scene under `parent`.
func _take(model: Node3D, part: String, parent: Node3D) -> void:
	var mi := model.find_child(part, true, false) as MeshInstance3D
	mi.get_parent().remove_child(mi)
	mi.owner = null
	mi.transform = Transform3D.IDENTITY
	mi.material_override = _mat
	parent.add_child(mi)


func set_lights(mode: int) -> void:
	var clamped := clampi(mode, LIGHTS_OFF, LIGHTS_REMOTE)
	if clamped == _light_mode:
		return
	_light_mode = clamped
	_apply_lights()


func update(speed: float, steer: float, lean: float, braking: bool, flash: float, dt: float) -> void:
	_wheel_way = fposmod(_wheel_way + speed * dt, 1.0e4)
	for i in _wheels.size():
		_wheels[i].basis = Basis(Vector3.RIGHT, -fposmod(_wheel_way / _wheel_r[i], TAU))
	# A motorcycle's fork is part of the body: only a hint of steering there.
	var st_angle := steer if not is_motorcycle() else clampf(steer * 0.4, -0.08, 0.08)
	for st in _steer_nodes:
		st.basis = Basis(Vector3.UP, -st_angle)
	if is_motorcycle():
		_body.basis = Basis(Vector3.FORWARD, lean)
	else:
		# Subtle suspension body roll on cars in corners.
		_body.basis = Basis(Vector3.FORWARD, clampf(-lean * 0.14, -0.07, 0.07))
	var nf := clampf(flash, 0.0, 1.0)
	if not is_equal_approx(nf, _flash) or braking != _braking:
		_flash = nf
		_braking = braking
		_apply_lights()


# --- Lamps ------------------------------------------------------------------------

func _build_lamps(data: Dictionary) -> void:
	_head_glow_mat = _glow_mat(Color(1.0, 0.97, 0.90), 2.0, -1.0, 0.12, 0.018, 2.8)
	_tail_glow_mat = _glow_mat(Color(1.0, 0.08, 0.04), 1.4, 1.0, 0.2, 0.014, 2.0)
	var h: Array = data.head
	var head := Vector3(h[0], h[1], h[2])
	for s: float in ([-1.0, 1.0] if head.x > 0.0 else [1.0]):
		_add_glow(Vector3(head.x * s, head.y, head.z - 0.09), 0.36, _head_glow_mat, _head_glows)
	var t: Array = data.tail
	var tail := Vector3(0.0, 0.85, 1.02)
	if t.is_empty():
		_tail_lamp = StandardMaterial3D.new()
		_tail_lamp.albedo_color = Color(0.45, 0.03, 0.03)
		_tail_lamp.roughness = 0.15
		_tail_lamp.emission_enabled = true
		_tail_lamp.emission = Color(1.0, 0.07, 0.04)
		var lens := SphereMesh.new()
		lens.radius = 0.036
		lens.height = 0.05
		lens.radial_segments = 16
		lens.rings = 8
		lens.material = _tail_lamp
		var mi := MeshInstance3D.new()
		mi.mesh = lens
		mi.position = tail
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_body.add_child(mi)
	else:
		tail = Vector3(t[0], t[1], t[2])
	for s: float in ([-1.0, 1.0] if tail.x > 0.0 else [1.0]):
		_add_glow(Vector3(tail.x * s, tail.y, tail.z + 0.12), 0.32, _tail_glow_mat, _tail_glows)

	_head_spot = SpotLight3D.new()
	_head_spot.name = "HeadlightSpot"
	_head_spot.light_color = Color(1.0, 0.97, 0.90)
	_head_spot.spot_attenuation = 0.85
	_head_spot.spot_angle_attenuation = 2.2
	_head_spot.shadow_enabled = false
	_head_spot.transform = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-4.5)), Vector3(0.0, head.y, float(data.front) - 0.08))
	_body.add_child(_head_spot)


func _glow_mat(col: Color, intensity: float, dir_sign: float, side_spread: float, dist_grow: float, max_scale: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = LIGHT_GLOW_SHADER
	m.set_shader_parameter("light_col", col)
	m.set_shader_parameter("intensity", intensity)
	m.set_shader_parameter("dir_sign", dir_sign)
	m.set_shader_parameter("side_spread", side_spread)
	m.set_shader_parameter("dist_grow", dist_grow)
	m.set_shader_parameter("max_scale", max_scale)
	return m


func _add_glow(pos: Vector3, size: float, mat: ShaderMaterial, list: Array[MeshInstance3D]) -> void:
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = mat
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 1.5
	_body.add_child(mi)
	list.append(mi)


func _apply_lights() -> void:
	if _mat == null:
		return
	var night := _light_mode != LIGHTS_OFF
	var flashing := _flash > 0.02
	# Headlights: daytime running light, bright at night, blazing during high-beam flash.
	_head_e = 11.0 if night else 0.5
	if flashing:
		_head_e = maxf(_head_e, lerpf(6.0, 32.0, _flash))
	_mat.set_shader_parameter("head_energy", _head_e)
	var show_hg := night or flashing
	for g in _head_glows:
		g.visible = show_hg
	if show_hg:
		_head_glow_mat.set_shader_parameter("intensity", lerpf(2.2, 6.5, _flash) if flashing else 2.6)
	if _head_spot:
		var beam_on := _light_mode == LIGHTS_REMOTE or flashing
		_head_spot.visible = beam_on
		if beam_on:
			_head_spot.light_energy = lerpf(22.0, 95.0, _flash) if flashing else (26.0 if not is_motorcycle() else 18.0)
			_head_spot.spot_range = 105.0 if flashing else 52.0
			_head_spot.spot_angle = 48.0 if flashing else 40.0
	# Taillights: dim red at night, bright when braking (even in daylight).
	_tail_e = 7.0 if _braking else (2.2 if night else 0.0)
	_mat.set_shader_parameter("tail_energy", _tail_e)
	if _tail_lamp:
		_tail_lamp.emission_energy_multiplier = _tail_e * 1.4
	var show_tg := night or _braking
	for g in _tail_glows:
		g.visible = show_tg
	if show_tg:
		_tail_glow_mat.set_shader_parameter("intensity", 2.4 if _braking else 1.2)
