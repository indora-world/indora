# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name BikeModel
extends Node3D
## Procedural bicycle built from swept and lathed meshes. Supports two models:
##   - "road": endurance road bike (size ~56), 2x11 drivetrain (50/34 x 11-30),
##     deep carbon rims with tan-wall 28 mm tyres, drop bar with hoods/levers.
##   - "hardtail": 29er XC/trail hardtail mountain bike, 1x12 drivetrain
##     (32T x 10-51), telescopic front suspension fork, 29x2.25" knobby tyres,
##     wide riser flat bar with lock-on grips and hydraulic brake levers.
##
## Space: x right, y up, -z forward, origin on the ground under the bottom bracket.
## Moving parts: steering (fork, front wheel, cockpit), suspension lowers (MTB),
## wheels, cranks, pedals, rear derailleur cage, chain. Call update() every frame.

const R_TYRE := 0.336
const R_TYRE_MTB := 0.365
const CRANK := 0.1725
const ST_ANGLE := deg_to_rad(73.5)
const ST_ANGLE_MTB := deg_to_rad(74.5)
const CHAINRINGS := [50, 34]
const CHAINRINGS_MTB := [32]
const COGS := [11, 12, 13, 14, 15, 17, 19, 21, 24, 27, 30]
const COGS_MTB := [10, 12, 14, 16, 18, 21, 24, 28, 32, 36, 42, 51]
const PITCH := 0.0127
const CHAIN_SHADER := preload("res://shaders/chain.gdshader")
const ACTOR_SHADER := preload("res://shaders/actor.gdshader")
const LIGHT_GLOW_SHADER := preload("res://shaders/bike_light_glow.gdshader")

const LIGHTS_OFF := 0
const LIGHTS_EMISSIVE := 1
const LIGHTS_REMOTE := 2
const LIGHTS_FULL := 3
const REAR_LENS_EMISSION := 5.5
const REAR_GLOW_INTENSITY := 1.35
const REAR_SPOT_ENERGY := 1.1
const RD_P_LOCAL := Vector3(0.0, 0.024, 0.006)   # P-knuckle above the upper jockey

@export var bike_type := RidePhysics.BIKE_ROAD
@export var frame_col := Color(0.05, 0.22, 0.5)
@export var accent_col := Color(0.95, 0.55, 0.12)
@export var bidon_color := Color(0.92, 0.93, 0.92)
@export var bidon_accent := Color(0.95, 0.55, 0.12)
@export var trim_col := Color(0.075, 0.08, 0.095)
@export var tyre_col := Color(0.60, 0.44, 0.27)
var bidon_pattern := 0.0
var bidon_overlay: Texture2D
var bidon_use_overlay := false
var bike_pattern := 0.0
var bike_overlay: Texture2D
var bike_use_overlay := false

var bb := Vector3(0, 0.268, 0.0)
var rear_axle := Vector3(0, R_TYRE, 0.408)
var front_axle := Vector3(0, R_TYRE, -0.581)
var ht_top := Vector3(0, 0.823, -0.385)
var axis_dir := Vector3(0, -cos(deg_to_rad(17.0)), -sin(deg_to_rad(17.0)))  # steering axis, pointing down
var saddle_y := 0.95
var saddle_top := Vector3.ZERO      # saddle clamp, top surface height
var bar_centre := Vector3.ZERO      # bar clamp, in the (unsteered) steering frame
var gear_front := 0
var gear_rear := 5
var bottle: Node3D                  # the rider takes this one out of its cage
var bottle_home := Transform3D.IDENTITY

static var _meshes := {}             # of all bikes, by part: working them out takes tens of milliseconds
var _part := 0                       # counts the parts while they are put together
var _mats := {}
var _steer: Node3D
var _fork_lowers: Node3D
var _front_wheel: Node3D
var _rear_wheel: Node3D
var _cranks: Node3D
var _pedals: Array[Node3D] = []
var _rd_cage: Node3D
var _rd_hanger := Vector3.ZERO        # fixed B-knuckle pivot on the hanger
var _rd_link_a: Node3D
var _rd_link_b: Node3D
var _jockeys: Array[Node3D] = []
var _chain: MeshInstance3D
var _chain_mat: ShaderMaterial
var _chain_built := Vector2i(-1, -1)
var _cage_pos := Vector3.ZERO
var _ring_r: Array[float] = []
var _front_light: Node3D
var _rear_light: Node3D
var _front_spot: SpotLight3D
var _front_wide_spot: SpotLight3D
var _rear_spot: SpotLight3D
var _front_lens_mat: StandardMaterial3D
var _rear_lens_mat: StandardMaterial3D
var _front_glow_mat: ShaderMaterial
var _rear_glow_mat: ShaderMaterial
var _light_mode := LIGHTS_OFF
var _light_shadows := true
var _st_angle := ST_ANGLE
var _seat_cluster_t := 0.5
var _fork_travel := 0.0


func is_mtb() -> bool:
	return bike_type == RidePhysics.BIKE_HARDTAIL


func r_tyre() -> float:
	return R_TYRE_MTB if is_mtb() else R_TYRE


func chainrings() -> Array:
	return CHAINRINGS_MTB if is_mtb() else CHAINRINGS


func cogs() -> Array:
	return COGS_MTB if is_mtb() else COGS


func wheelbase_rear() -> float:
	return rear_axle.z


func wheelbase_front() -> float:
	return -front_axle.z


## Applies frame/axle geometry for the selected bike_type (call before fitting rider).
func configure_geometry() -> void:
	bike_type = RidePhysics.valid_bike(bike_type)
	if is_mtb():
		bb = Vector3(0, 0.310, 0.0)
		rear_axle = Vector3(0, R_TYRE_MTB, 0.435)
		ht_top = Vector3(0, 0.945, -0.445)
		axis_dir = Vector3(0, -cos(deg_to_rad(22.0)), -sin(deg_to_rad(22.0)))
		var crown := ht_top + axis_dir * 0.135
		var perp_fwd := Vector3(0, sin(deg_to_rad(22.0)), -cos(deg_to_rad(22.0)))
		var fork_len := (crown.y + perp_fwd.y * 0.044 - R_TYRE_MTB) / -axis_dir.y
		front_axle = crown + axis_dir * fork_len + perp_fwd * 0.044
		_st_angle = ST_ANGLE_MTB
		_seat_cluster_t = 0.42
		gear_front = 0
		gear_rear = 6
	else:
		bb = Vector3(0, 0.268, 0.0)
		rear_axle = Vector3(0, R_TYRE, 0.408)
		front_axle = Vector3(0, R_TYRE, -0.581)
		ht_top = Vector3(0, 0.823, -0.385)
		axis_dir = Vector3(0, -cos(deg_to_rad(17.0)), -sin(deg_to_rad(17.0)))
		_st_angle = ST_ANGLE
		_seat_cluster_t = 0.5
		gear_front = 0
		gear_rear = 5


func setup(saddle_height: float) -> void:
	configure_geometry()
	saddle_y = saddle_height
	_ring_r.clear()
	for t: int in chainrings():
		_ring_r.append(PITCH / (2.0 * sin(PI / t)))
	_make_materials()
	if is_mtb():
		_build_mtb_frame()
		_build_mtb_steering()
		_rear_wheel = _wheel(rear_axle, 32, true)
	else:
		_build_frame()
		_build_steering()
		_rear_wheel = _wheel(rear_axle, 24, true)
	add_child(_rear_wheel)
	_build_drivetrain()
	_build_extras()
	_build_lights()
	_rebuild_chain()


# --- Public geometry ------------------------------------------------------------

## Pedal spindle centre for a side (+1 right) at crank angle (0 = right crank up).
func pedal_pos(side: float, angle: float) -> Vector3:
	var a := angle + (PI if side > 0.0 else 0.0)
	return bb + Vector3((0.118 if is_mtb() else 0.11) * side, -cos(a) * CRANK, sin(a) * CRANK)


## Wrist target, hand direction and held bar point for a grip (0 hoods, 1 drops, 2 tops) on one
## side, in bike space with the current steering applied. On the hardtail all kinds map to the flat grips.
func grip(kind: int, side: float) -> Array:
	var w: Vector3
	var d: Vector3
	var held: Vector3   # centre of the bar / hood the fingers close round
	if is_mtb():
		w = Vector3(0.315 * side, 0.056, 0.095)
		d = Vector3(-0.12 * side, -0.65, -1.0)
		held = Vector3(0.31 * side, 0.022, 0.032)
		return [_steer.transform * (bar_centre + w), (_steer.transform.basis * d).normalized(), _steer.transform * (bar_centre + held)]
	match kind:
		1:
			w = Vector3(0.208 * side, -0.085, 0.06)
			d = Vector3(0.0, -0.45, -1.0)
			held = Vector3(0.21 * side, -0.124, 0.005)
		2:
			w = Vector3(0.13 * side, 0.055, 0.065)
			d = Vector3(-0.05 * side, -0.8, -1.0)
			held = Vector3(0.12 * side, 0.0, 0.0)
		_:
			w = Vector3(0.2 * side, 0.085, -0.03)
			d = Vector3(0.02 * side, -1.6, -1.0)
			held = Vector3(0.205 * side, 0.018, -0.09)
	return [_steer.transform * (bar_centre + w), (_steer.transform.basis * d).normalized(), _steer.transform * (bar_centre + held)]


func update(crank_angle: float, wheel_angle: float, steer: float, pedal_pitch: Array, dt: float, fork_compress := 0.0) -> void:
	_cranks.basis = Basis(Vector3.RIGHT, -crank_angle)
	for i in 2:
		# Pedals pivot on their spindles and follow the foot's pitch.
		_pedals[i].basis = Basis(Vector3.RIGHT, crank_angle + float(pedal_pitch[i]))
	_front_wheel.basis = Basis(Vector3.RIGHT, -wheel_angle)
	_rear_wheel.basis = Basis(Vector3.RIGHT, -wheel_angle)
	var rot := Basis(-axis_dir, steer)
	_steer.transform = Transform3D(rot, ht_top - rot * ht_top)
	if _fork_lowers != null:
		var want_travel := clampf(fork_compress, 0.0, 0.035)
		_fork_travel = lerpf(_fork_travel, want_travel, 1.0 - exp(-dt * 18.0))
		_fork_lowers.position = -axis_dir * _fork_travel
	# The rear derailleur cage travels to the selected cog, then the chain follows.
	var want := _cage_target(gear_rear)
	_cage_pos = _cage_pos.move_toward(want, dt * 0.25)
	_rd_cage.position = _cage_pos
	_update_rd_links()
	var rings := chainrings()
	var rf := clampi(gear_front, 0, rings.size() - 1)
	var turns := crank_angle * float(rings[rf]) / 11.0
	_jockeys[0].basis = Basis(Vector3.RIGHT, turns)
	_jockeys[1].basis = Basis(Vector3.RIGHT, -turns)
	if _chain_built != Vector2i(rf, gear_rear) and _cage_pos.distance_to(want) < 0.0005:
		_rebuild_chain()
	_chain_mat.set_shader_parameter("offset", crank_angle / TAU * float(rings[rf]))


func gear_ratio(front: int, rear: int) -> float:
	var rings := chainrings()
	var cg := cogs()
	return float(rings[clampi(front, 0, rings.size() - 1)]) / float(cg[clampi(rear, 0, cg.size() - 1)])


## Enables/disables the night lights (LIGHTS_OFF .. LIGHTS_FULL).
func set_lights(mode: int) -> void:
	var clamped := clampi(mode, LIGHTS_OFF, LIGHTS_FULL)
	if clamped == _light_mode:
		return
	_light_mode = clamped
	_apply_light_mode()


## Enables/disables shadow casting for the player's front headlight (LIGHTS_FULL).
func set_light_shadows(enabled: bool) -> void:
	if enabled == _light_shadows:
		return
	_light_shadows = enabled
	if _front_spot and _light_mode == LIGHTS_FULL:
		_front_spot.shadow_enabled = _light_shadows


func light_mode() -> int:
	return _light_mode


# --- Materials ------------------------------------------------------------------

func _make_materials() -> void:
	_mats.paint = _mat(frame_col, 0.34 if is_mtb() else 0.2, 0.35 if is_mtb() else 0.5)
	_mats.accent = _mat(accent_col, 0.3, 0.2)
	_mats.carbon = _mat(Color(0.035, 0.035, 0.04), 0.3, 0.15)
	_mats.matte = _mat(Color(0.03, 0.03, 0.032), 0.75)
	_mats.rubber = _mat(Color(0.025, 0.025, 0.025), 0.85)
	_mats.tan = _mat(tyre_col, 0.8)
	_mats.alu = _mat(Color(0.74, 0.75, 0.77), 0.28, 0.95)
	_mats.steel = _mat(Color(0.5, 0.51, 0.53), 0.35, 0.9)
	_mats.dark_metal = _mat(Color(0.13, 0.13, 0.14), 0.35, 0.8)
	_mats.stanchion = _mat(Color(0.76, 0.58, 0.26), 0.14, 0.92)   # anodized suspension stanchions
	_mats.tape = _mat(trim_col, 0.7)
	_mats.saddle = _mat(trim_col, 0.45)
	_mats.bottle = _mat(bidon_color, 0.35)
	_mats.cap = _mat(bidon_accent, 0.4)
	_mats.screen = _mat(Color(0.2, 0.24, 0.22), 0.12)
	# Lacquer on the frame; on a mountain bike mud splashed up from the trail.
	_mats.paint.set_shader_parameter("clearcoat", 1.0)
	_mats.accent.set_shader_parameter("clearcoat", 0.6)
	_mats.carbon.set_shader_parameter("clearcoat", 0.8)
	if is_mtb():
		for k: String in ["paint", "accent", "carbon", "matte", "dark_metal", "alu", "steel"]:
			_mats[k].set_shader_parameter("dirt", 0.75)
	_chain_mat = ShaderMaterial.new()
	_chain_mat.shader = CHAIN_SHADER
	_apply_bike_look()
	_apply_bidon_look()


## Frame paint, accent, bar tape, saddle, tyre wall, pattern and SVG overlay.
func set_bike_look(look: Dictionary) -> void:
	frame_col = look.get("bike_frame", frame_col)
	accent_col = look.get("bike_accent", accent_col)
	trim_col = look.get("bike_trim", trim_col)
	tyre_col = look.get("bike_tyre", tyre_col)
	bike_pattern = float(look.get("bike_pattern", 0.0))
	bike_overlay = look.get("bike_overlay_tex", bike_overlay)
	bike_use_overlay = bike_overlay != null and look.has("bike_overlay_tex")
	_apply_bike_look()


func _apply_bike_look() -> void:
	if not _mats.has("paint"):
		return
	var paint: ShaderMaterial = _mats.paint
	paint.set_shader_parameter("albedo", frame_col)
	paint.set_shader_parameter("bike_paint", true)
	paint.set_shader_parameter("bike_pattern", bike_pattern)
	paint.set_shader_parameter("bike_pattern_col", accent_col)
	paint.set_shader_parameter("use_bike_overlay", bike_use_overlay)
	if bike_overlay != null:
		paint.set_shader_parameter("bike_overlay_tex", bike_overlay)
	(_mats.accent as ShaderMaterial).set_shader_parameter("albedo", accent_col)
	(_mats.tape as ShaderMaterial).set_shader_parameter("albedo", trim_col)
	(_mats.saddle as ShaderMaterial).set_shader_parameter("albedo", trim_col)
	(_mats.tan as ShaderMaterial).set_shader_parameter("albedo", tyre_col)


## Bidon colours, pattern number and optional SVG overlay (see RiderStyle).
func set_bidon_look(look: Dictionary) -> void:
	bidon_color = look.get("bidon", bidon_color)
	bidon_accent = look.get("bidon_accent", bidon_accent)
	bidon_pattern = float(look.get("bidon_pattern", 0.0))
	bidon_overlay = look.get("bidon_overlay_tex", bidon_overlay)
	bidon_use_overlay = bidon_overlay != null and look.has("bidon_overlay_tex")
	_apply_bidon_look()


func _apply_bidon_look() -> void:
	if not _mats.has("bottle"):
		return
	var bottle: ShaderMaterial = _mats.bottle
	bottle.set_shader_parameter("albedo", bidon_color)
	bottle.set_shader_parameter("bidon_material", true)
	bottle.set_shader_parameter("bidon_pattern", bidon_pattern)
	bottle.set_shader_parameter("bidon_pattern_col", bidon_accent)
	bottle.set_shader_parameter("use_bidon_overlay", bidon_use_overlay)
	if bidon_overlay != null:
		bottle.set_shader_parameter("bidon_overlay_tex", bidon_overlay)
	var cap: ShaderMaterial = _mats.cap
	cap.set_shader_parameter("albedo", bidon_accent)


func _mat(c: Color, rough: float, metal := 0.0) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = ACTOR_SHADER
	m.set_shader_parameter("albedo", c)
	m.set_shader_parameter("roughness", rough)
	m.set_shader_parameter("metallic", metal)
	return m


# --- Mesh building --------------------------------------------------------------

## Indexed triangle soup with per-vertex normals. Winding is fixed up from the
## normals when committed, so the helpers only need correct normals.
class Geo:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var idx := PackedInt32Array()
	var skip := false      # its mesh is there already
	var _n := Vector3.UP
	var _uv := Vector2.ZERO

	func set_normal(x: Vector3) -> void:
		_n = x

	func set_uv(x: Vector2) -> void:
		_uv = x

	func add_vertex(p: Vector3) -> void:
		v.append(p)
		n.append(_n)
		uv.append(_uv)

	func add_index(i: int) -> void:
		idx.append(i)

	func count() -> int:
		return v.size()

	func arrays() -> Array:
		for t in range(0, idx.size(), 3):
			var a := idx[t]
			var b := idx[t + 1]
			var c := idx[t + 2]
			if (v[b] - v[a]).cross(v[c] - v[a]).dot(n[a] + n[b] + n[c]) > 0.0:
				idx[t + 1] = c
				idx[t + 2] = b
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = v
		arr[Mesh.ARRAY_NORMAL] = n
		arr[Mesh.ARRAY_TEX_UV] = uv
		arr[Mesh.ARRAY_INDEX] = idx
		return arr


## Geometry grouped by material, committed as one multi-surface mesh, which all bikes with
## the same `key` share.
class Builder:
	var parts := {}
	var _key: String

	func _init(key: String) -> void:
		_key = key

	func st(mat: String) -> Geo:
		if not parts.has(mat):
			parts[mat] = Geo.new()
			parts[mat].skip = BikeModel._meshes.has(_key)
		return parts[mat]

	func commit(parent: Node3D, mats: Dictionary) -> MeshInstance3D:
		if not BikeModel._meshes.has(_key):
			var mesh := ArrayMesh.new()
			for k: String in parts:
				var g: Geo = parts[k]
				if g.idx.is_empty():
					continue
				mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, g.arrays())
				mesh.surface_set_name(mesh.get_surface_count() - 1, k)
			BikeModel._meshes[_key] = mesh
		var mi := MeshInstance3D.new()
		mi.mesh = BikeModel._meshes[_key]
		for i in mi.mesh.get_surface_count():
			mi.set_surface_override_material(i, mats[(mi.mesh as ArrayMesh).surface_get_name(i)])
		parent.add_child(mi)
		return mi


## For the next part of this bike. All bikes of a kind with the saddle at the same height
## are put together in the same order from the same parts; only the colours differ.
func _builder() -> Builder:
	_part += 1
	return Builder.new("%s %.4f %d" % [bike_type, saddle_y, _part])


## Tube along a path with elliptical cross-sections (rx along the side axis,
## ry across), parallel-transported frames. side_hint picks the side axis.
static func sweep(g: Geo, pts: Array, rx: Array, ry: Array, sides := 14, side_hint := Vector3.RIGHT, caps := true) -> void:
	if g.skip:
		return
	var cnt := pts.size()
	var base := g.count()
	var side := Vector3.ZERO
	for i in cnt:
		var p: Vector3 = pts[i]
		var t: Vector3 = ((pts[mini(i + 1, cnt - 1)] as Vector3) - (pts[maxi(i - 1, 0)] as Vector3)).normalized()
		if i == 0:
			side = side_hint - t * t.dot(side_hint)
			if side.length() < 0.01:
				side = Vector3.UP - t * t.dot(Vector3.UP)
		else:
			side = side - t * t.dot(side)
		side = side.normalized()
		var up := t.cross(side).normalized()
		var a_rx: float = rx[i]
		var a_ry: float = ry[i]
		for k in sides + 1:
			var a := TAU * float(k) / sides
			g.set_normal((side * cos(a) / maxf(a_rx, 1e-4) + up * sin(a) / maxf(a_ry, 1e-4)).normalized())
			g.set_uv(Vector2(float(k) / sides, float(i) / maxf(cnt - 1, 1)))
			g.add_vertex(p + side * cos(a) * a_rx + up * sin(a) * a_ry)
	for i in cnt - 1:
		for k in sides:
			var a := base + i * (sides + 1) + k
			var b := a + sides + 1
			g.add_index(a)
			g.add_index(b)
			g.add_index(a + 1)
			g.add_index(a + 1)
			g.add_index(b)
			g.add_index(b + 1)
	if caps:
		for e: int in [0, cnt - 1]:
			var t: Vector3 = ((pts[mini(e + 1, cnt - 1)] as Vector3) - (pts[maxi(e - 1, 0)] as Vector3)).normalized() * (-1.0 if e == 0 else 1.0)
			var c := g.count()
			g.set_normal(t)
			g.add_vertex(pts[e])
			var ring := base + e * (sides + 1)
			for k in sides:
				g.add_index(c)
				g.add_index(ring + k)
				g.add_index(ring + k + 1)


## Surface of revolution around the local X axis. prof: Vector2(radius, x)
## points, ordered so the outside lies to the right of the walk in (x, r).
static func lathe(g: Geo, xf: Transform3D, prof: Array, segs := 48) -> void:
	if g.skip:
		return
	var base := g.count()
	var m := prof.size()
	for j in m:
		var pr: Vector2 = prof[j]
		var tan2 := ((prof[mini(j + 1, m - 1)] as Vector2) - (prof[maxi(j - 1, 0)] as Vector2)).normalized()
		var n2 := Vector2(tan2.y, -tan2.x)   # (dr, dx) outward
		for k in segs + 1:
			var a := TAU * float(k) / segs
			var radial := Vector3(0, cos(a), sin(a))
			g.set_normal((xf.basis * (radial * n2.x + Vector3.RIGHT * n2.y)).normalized())
			g.set_uv(Vector2(float(k) / segs, float(j) / maxf(m - 1, 1)))
			g.add_vertex(xf * (radial * pr.x + Vector3.RIGHT * pr.y))
	for j in m - 1:
		for k in segs:
			var a := base + j * (segs + 1) + k
			var b := a + segs + 1
			g.add_index(a)
			g.add_index(a + 1)
			g.add_index(b)
			g.add_index(a + 1)
			g.add_index(b + 1)
			g.add_index(b)


## Toothed disc (chainring, cog, jockey) in the local YZ plane, thickness along X.
static func toothed(g: Geo, xf: Transform3D, teeth: int, r_pitch: float, r_inner: float, thick: float) -> void:
	if g.skip:
		return
	var pts: Array[Vector2] = []
	var steps := teeth * 4
	for i in steps:
		var a := TAU * float(i) / steps
		var ph := i % 4
		var r := r_pitch - 0.003
		if ph == 1 or ph == 2:
			r = r_pitch + 0.0045
			a += (0.25 if ph == 1 else -0.25) * TAU / steps
		pts.append(Vector2(cos(a), sin(a)) * r)
	var hx := thick * 0.5
	for sgn: float in [1.0, -1.0]:
		var b := g.count()
		g.set_normal(xf.basis * Vector3(sgn, 0, 0))
		for i in steps:
			var o := pts[i]
			var inner := o.normalized() * r_inner
			g.add_vertex(xf * Vector3(hx * sgn, o.x, o.y))
			g.add_vertex(xf * Vector3(hx * sgn, inner.x, inner.y))
		for i in steps:
			var a := b + i * 2
			var c := b + ((i + 1) % steps) * 2
			g.add_index(a)
			g.add_index(c)
			g.add_index(a + 1)
			g.add_index(a + 1)
			g.add_index(c)
			g.add_index(c + 1)
	var b2 := g.count()
	for i in steps:
		var o := pts[i]
		g.set_normal(xf.basis * Vector3(0, o.x, o.y).normalized())
		g.add_vertex(xf * Vector3(hx, o.x, o.y))
		g.add_vertex(xf * Vector3(-hx, o.x, o.y))
	for i in steps:
		var a := b2 + i * 2
		var c := b2 + ((i + 1) % steps) * 2
		g.add_index(a)
		g.add_index(a + 1)
		g.add_index(c)
		g.add_index(c)
		g.add_index(a + 1)
		g.add_index(c + 1)


static func box(g: Geo, xf: Transform3D, size: Vector3) -> void:
	if g.skip:
		return
	var h := size * 0.5
	for axis in 3:
		for sgn: float in [-1.0, 1.0]:
			var nrm := Vector3.ZERO
			nrm[axis] = sgn
			var u := Vector3.ZERO
			u[(axis + 1) % 3] = h[(axis + 1) % 3]
			var w := Vector3.ZERO
			w[(axis + 2) % 3] = h[(axis + 2) % 3]
			var c := nrm * h[axis]
			var b := g.count()
			g.set_normal((xf.basis * nrm).normalized())
			for q: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
				g.add_vertex(xf * (c + u * q.x + w * q.y))
			g.add_index(b)
			g.add_index(b + 1)
			g.add_index(b + 2)
			g.add_index(b)
			g.add_index(b + 2)
			g.add_index(b + 3)


static func _fill(v: float, cnt: int) -> Array:
	var a := []
	for i in cnt:
		a.append(v)
	return a


## Catmull-Rom resample of a control path (sub points per segment).
static func _smooth_path(ctrl: Array, sub: int) -> Array:
	var out := []
	var cnt := ctrl.size()
	for i in cnt - 1:
		var p0: Vector3 = ctrl[maxi(i - 1, 0)]
		var p1: Vector3 = ctrl[i]
		var p2: Vector3 = ctrl[i + 1]
		var p3: Vector3 = ctrl[mini(i + 2, cnt - 1)]
		for k in sub:
			var t := float(k) / sub
			out.append(0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t * t + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t * t * t))
	out.append(ctrl[cnt - 1])
	return out


# --- Frame ----------------------------------------------------------------------

static func _lettering(pixel_size: float) -> TextMesh:
	var key := "lettering %s" % pixel_size
	if not _meshes.has(key):
		var tm := TextMesh.new()
		tm.text = "INDORA"
		tm.font_size = 18
		tm.pixel_size = pixel_size
		tm.depth = 0.0006
		_meshes[key] = tm
	return _meshes[key]


func _st_point(t: float) -> Vector3:
	return bb + Vector3(0, sin(_st_angle), cos(_st_angle)) * t


func _build_frame() -> void:
	var b := _builder()
	var paint := b.st("paint")
	var ht_bot := ht_top + axis_dir * 0.15
	var seat_cluster := _st_point(0.5)
	# Head tube, tapered towards the bottom.
	sweep(paint, [ht_top - axis_dir * 0.012, ht_top + axis_dir * 0.075, ht_bot], [0.019, 0.021, 0.026], [0.022, 0.024, 0.028], 16)
	# Top tube: sloping, slightly flattened.
	var tt_a := ht_top + axis_dir * 0.025 + Vector3(0, 0, 0.012)
	sweep(paint, [tt_a, tt_a.lerp(seat_cluster, 0.5) + Vector3(0, 0.004, 0), seat_cluster + Vector3(0, 0.01, -0.01)], [0.018, 0.016, 0.015], [0.016, 0.014, 0.015], 14)
	# Down tube: big and oval with a gentle bend.
	var dt_a := ht_bot - axis_dir * 0.03 + Vector3(0, 0, 0.01)
	var dt_b := bb + Vector3(0, 0.002, -0.002)      # all tubes meet inside the shell
	sweep(paint, [dt_a, dt_a.lerp(dt_b, 0.5) + Vector3(0, -0.006, 0), dt_a.lerp(dt_b, 0.9), dt_b], [0.024, 0.023, 0.027, 0.03], [0.026, 0.024, 0.026, 0.026], 16)
	# Seat tube, flaring into the bottom bracket.
	sweep(paint, [bb, _st_point(0.06), _st_point(0.2), _st_point(0.43), seat_cluster + Vector3(0, 0.02, 0.006)], [0.026, 0.022, 0.016, 0.0155, 0.0155], [0.026, 0.023, 0.019, 0.018, 0.018], 14)
	lathe(paint, Transform3D(Basis.IDENTITY, bb), [Vector2(0.0, -0.045), Vector2(0.026, -0.045), Vector2(0.0295, -0.034), Vector2(0.0295, 0.034), Vector2(0.026, 0.045), Vector2(0.0, 0.045)], 24)
	for side: float in [-1.0, 1.0]:
		var drop := rear_axle + Vector3(0.07 * side, 0, 0)
		# Chainstays pass inside the chainrings, then widen to the dropouts.
		sweep(paint, [bb + Vector3(0.026 * side, 0.0, 0.012), bb + Vector3(0.05 * side, 0.008, 0.13), drop.lerp(bb, 0.35) + Vector3(-0.008 * side, 0, 0), drop + Vector3(-0.004 * side, 0.004, -0.02)], [0.009, 0.011, 0.01, 0.008], [0.017, 0.016, 0.012, 0.01], 10)
		# Dropped seat stays.
		var ss_a := _st_point(0.4) + Vector3(0.012 * side, 0, 0.012)
		sweep(paint, [ss_a, ss_a.lerp(drop, 0.5) + Vector3(0.02 * side, 0, 0), drop + Vector3(0, 0.02, -0.006)], [0.008, 0.008, 0.007], [0.011, 0.009, 0.008], 10)
		box(b.st("dark_metal"), Transform3D(Basis.IDENTITY, drop), Vector3(0.008, 0.04, 0.03))
	# Seatpost and clamp.
	var post_top := _st_point((saddle_y - 0.045 - bb.y) / sin(ST_ANGLE))
	sweep(b.st("carbon"), [seat_cluster - (seat_cluster - bb).normalized() * 0.05, post_top], [0.0135, 0.0135], [0.0135, 0.0135], 14)
	box(b.st("dark_metal"), Transform3D(Basis(Vector3.RIGHT, -0.1), post_top + Vector3(0, 0.008, 0.005)), Vector3(0.03, 0.02, 0.05))
	saddle_top = Vector3(0, saddle_y, post_top.z)
	# Accent bands.
	var acc := b.st("accent")
	var dt_dir := (dt_b - dt_a).normalized()
	sweep(acc, [dt_a + dt_dir * 0.06, dt_a + dt_dir * 0.075], [0.0245, 0.0245], [0.0265, 0.0265], 16, Vector3.RIGHT, false)
	sweep(acc, [_st_point(0.36), _st_point(0.372)], [0.0162, 0.0162], [0.0187, 0.0187], 14, Vector3.RIGHT, false)
	b.commit(self, _mats)
	# Name on both sides of the down tube, reading towards the head tube.
	for side: float in [-1.0, 1.0]:
		var label := MeshInstance3D.new()
		label.mesh = _lettering(0.0016)
		label.material_override = _mats.accent
		label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var x_axis := -dt_dir * side
		var z_axis := Vector3(side, 0, 0)
		var y_axis := z_axis.cross(x_axis).normalized()
		label.transform = Transform3D(Basis(x_axis, y_axis, z_axis), dt_a.lerp(dt_b, 0.5) + Vector3(0.0235 * side, 0, 0))
		add_child(label)


# --- Steering: fork, front wheel, cockpit ---------------------------------------

func _build_steering() -> void:
	_steer = Node3D.new()
	_steer.name = "Steering"
	add_child(_steer)
	var b := _builder()
	var carbon := b.st("carbon")
	var ht_bot := ht_top + axis_dir * 0.15
	var crown := ht_bot + axis_dir * 0.025
	for side: float in [-1.0, 1.0]:
		var top := crown + Vector3(0.05 * side, 0, 0)
		var tip := front_axle + Vector3(0.052 * side, 0, 0)
		var mid := top.lerp(tip, 0.6) + Vector3(0.004 * side, 0, -0.012)
		sweep(carbon, [top, top.lerp(mid, 0.5), mid, tip + Vector3(0, 0.015, 0.002)], [0.012, 0.011, 0.009, 0.008], [0.02, 0.018, 0.015, 0.011], 12)
	sweep(carbon, [crown + Vector3(-0.058, 0, 0), crown, crown + Vector3(0.058, 0, 0)], [0.016, 0.02, 0.016], [0.016, 0.02, 0.016], 12, Vector3.UP)
	# Spacers, stem, top cap.
	var steer_top := ht_top - axis_dir * 0.045
	sweep(b.st("matte"), [ht_top - axis_dir * 0.005, steer_top], [0.0165, 0.0165], [0.0165, 0.0165], 16)
	var fwd := Vector3(0, 0.1, -1.0).normalized()
	bar_centre = steer_top + Vector3(0, -0.012, 0) + fwd * 0.1
	sweep(b.st("matte"), [steer_top + Vector3(0, -0.012, 0.012), steer_top + Vector3(0, -0.012, 0) + fwd * 0.05, bar_centre], [0.018, 0.014, 0.017], [0.02, 0.015, 0.02], 12)
	lathe(b.st("dark_metal"), Transform3D(Basis(Vector3.BACK, PI / 2.0), steer_top), [Vector2(0.0, -0.002), Vector2(0.017, 0.0), Vector2(0.016, 0.004), Vector2(0.0, 0.004)], 16)
	# Drop bar: bare carbon centre, taped from the clamp area out; hoods, levers, hoses.
	for side: float in [-1.0, 1.0]:
		var path := [Vector3(0.0, 0, 0), Vector3(0.06, 0, 0), Vector3(0.12, 0, 0.0), Vector3(0.17, 0.0, -0.004), Vector3(0.197, -0.002, -0.028),
			Vector3(0.206, -0.01, -0.058), Vector3(0.209, -0.026, -0.084), Vector3(0.21, -0.052, -0.097), Vector3(0.21, -0.082, -0.093),
			Vector3(0.21, -0.106, -0.073), Vector3(0.21, -0.121, -0.043), Vector3(0.21, -0.126, -0.008), Vector3(0.21, -0.124, 0.035)]
		var pts := []
		for p: Vector3 in path:
			pts.append(bar_centre + Vector3(p.x * side, p.y, p.z))
		sweep(b.st("carbon"), pts.slice(0, 3), [0.0128, 0.0128, 0.0118], [0.0128, 0.0128, 0.0118], 14, Vector3.UP, false)
		var taped: Array = pts.slice(2)
		sweep(b.st("tape"), taped, _fill(0.0135, taped.size()), _fill(0.0135, taped.size()), 14, Vector3.UP, true)
		var h0 := bar_centre + Vector3(0.205 * side, 0.004, -0.062)
		sweep(b.st("rubber"), [h0, h0 + Vector3(0, 0.012, -0.03), h0 + Vector3(0, 0.022, -0.058), h0 + Vector3(0, 0.036, -0.074)], [0.0135, 0.0155, 0.013, 0.008], [0.016, 0.019, 0.016, 0.009], 12, Vector3.RIGHT)
		var l0 := h0 + Vector3(0, 0.012, -0.068)
		sweep(b.st("carbon"), [l0, l0 + Vector3(0, -0.04, -0.004), l0 + Vector3(0, -0.085, 0.008), l0 + Vector3(0, -0.118, 0.03)], [0.0045, 0.004, 0.0035, 0.003], [0.009, 0.008, 0.007, 0.006], 8, Vector3.RIGHT)
		var hose := _smooth_path([h0 + Vector3(-0.01 * side, -0.012, 0.015), bar_centre + Vector3(0.14 * side, -0.02, 0.02), bar_centre + Vector3(0.05 * side, -0.05, 0.04), ht_top + Vector3(0.03 * side, -0.02, -0.035), ht_top + axis_dir * 0.08 + Vector3(0.024 * side, 0, -0.02)], 3)
		sweep(b.st("matte"), hose, _fill(0.0026, hose.size()), _fill(0.0026, hose.size()), 6, Vector3.UP, false)
	# Out-front mount and head unit.
	var mount := bar_centre + Vector3(0, 0.0, -0.045)
	box(b.st("matte"), Transform3D(Basis.IDENTITY, mount + Vector3(0, -0.004, 0.02)), Vector3(0.018, 0.01, 0.05))
	box(b.st("matte"), Transform3D(Basis(Vector3.RIGHT, 0.35), mount + Vector3(0, 0.012, -0.02)), Vector3(0.05, 0.016, 0.08))
	box(b.st("screen"), Transform3D(Basis(Vector3.RIGHT, 0.35), mount + Vector3(0, 0.0205, -0.0185)), Vector3(0.042, 0.002, 0.058))
	# Front caliper behind the left fork leg.
	box(b.st("dark_metal"), Transform3D(Basis(Vector3.RIGHT, -0.5), front_axle + Vector3(-0.066, 0.05, 0.055)), Vector3(0.022, 0.06, 0.035))
	b.commit(_steer, _mats)
	_front_wheel = _wheel(front_axle, 24, false)
	_steer.add_child(_front_wheel)


# --- Hardtail MTB frame & suspension fork --------------------------------------

func _build_mtb_frame() -> void:
	var b := _builder()
	var paint := b.st("paint")
	var ht_bot := ht_top + axis_dir * 0.115
	var seat_cluster := _st_point(_seat_cluster_t)
	# Tapered MTB head tube.
	sweep(paint, [ht_top - axis_dir * 0.01, ht_top + axis_dir * 0.06, ht_bot], [0.024, 0.026, 0.031], [0.026, 0.028, 0.033], 16)
	# Sloping trail top tube with hydroformed profile and seat-tube gusset.
	var tt_a := ht_top + axis_dir * 0.028 + Vector3(0, 0, 0.015)
	var tt_mid := tt_a.lerp(seat_cluster, 0.5) + Vector3(0, 0.012, 0)
	sweep(paint, [tt_a, tt_mid, seat_cluster + Vector3(0, 0.006, -0.01)], [0.024, 0.019, 0.017], [0.019, 0.017, 0.017], 14)
	# Beefy hydroformed down tube.
	var dt_a := ht_bot - axis_dir * 0.024 + Vector3(0, 0, 0.012)
	var dt_b := bb + Vector3(0, 0.002, -0.002)
	sweep(paint, [dt_a, dt_a.lerp(dt_b, 0.5) + Vector3(0, -0.012, 0), dt_a.lerp(dt_b, 0.9), dt_b], [0.029, 0.027, 0.032, 0.035], [0.032, 0.029, 0.031, 0.031], 16)
	# Seat tube (shorter for standover) + wide Boost bottom bracket shell.
	sweep(paint, [bb, _st_point(0.06), _st_point(0.18), _st_point(0.36), seat_cluster + Vector3(0, 0.022, 0.006)], [0.029, 0.024, 0.0185, 0.0185, 0.0185], [0.029, 0.025, 0.0195, 0.0195, 0.0195], 14)
	lathe(paint, Transform3D(Basis.IDENTITY, bb), [Vector2(0.0, -0.048), Vector2(0.03, -0.048), Vector2(0.0335, -0.036), Vector2(0.0335, 0.036), Vector2(0.03, 0.048), Vector2(0.0, 0.048)], 24)
	for side: float in [-1.0, 1.0]:
		var drop := rear_axle + Vector3(0.076 * side, 0, 0)
		# Wide Boost chainstays clearing the 29x2.25" tyre.
		sweep(paint, [bb + Vector3(0.03 * side, 0.0, 0.012), bb + Vector3(0.062 * side, 0.012, 0.14), drop.lerp(bb, 0.34) + Vector3(0.006 * side, 0.004, 0), drop + Vector3(-0.004 * side, 0.005, -0.02)], [0.011, 0.013, 0.012, 0.01], [0.019, 0.018, 0.014, 0.012], 10)
		# Dropped seatstays continuing the sloping top-tube line.
		var ss_a := _st_point(_seat_cluster_t - 0.035) + Vector3(0.016 * side, 0, 0.014)
		sweep(paint, [ss_a, ss_a.lerp(drop, 0.45) + Vector3(0.044 * side, 0.014, 0), drop + Vector3(0, 0.022, -0.008)], [0.0095, 0.0095, 0.0085], [0.012, 0.011, 0.0095], 10)
		box(b.st("dark_metal"), Transform3D(Basis.IDENTITY, drop), Vector3(0.01, 0.046, 0.034))
	# Dropper seatpost: outer collar + matte stanchion shaft.
	var post_top_t := (saddle_y - 0.045 - bb.y) / sin(_st_angle)
	var post_top := _st_point(post_top_t)
	var collar_t := minf(_seat_cluster_t + 0.055, post_top_t - 0.04)
	var collar := _st_point(collar_t)
	sweep(b.st("matte"), [seat_cluster - (seat_cluster - bb).normalized() * 0.04, collar], [0.0165, 0.0165], [0.0165, 0.0165], 14)
	sweep(b.st("dark_metal"), [collar - (seat_cluster - bb).normalized() * 0.005, collar + (seat_cluster - bb).normalized() * 0.018], [0.0195, 0.0195], [0.0195, 0.0195], 14)
	sweep(b.st("carbon"), [collar, post_top], [0.0145, 0.0145], [0.0145, 0.0145], 14)
	box(b.st("dark_metal"), Transform3D(Basis(Vector3.RIGHT, -0.08), post_top + Vector3(0, 0.008, 0.005)), Vector3(0.034, 0.022, 0.054))
	saddle_top = Vector3(0, saddle_y, post_top.z)
	# Accent bands + chainstay protector.
	var acc := b.st("accent")
	var dt_dir := (dt_b - dt_a).normalized()
	sweep(acc, [dt_a + dt_dir * 0.07, dt_a + dt_dir * 0.092], [0.0295, 0.0295], [0.0325, 0.0325], 16, Vector3.RIGHT, false)
	sweep(acc, [_st_point(0.28), _st_point(0.296)], [0.0192, 0.0192], [0.0202, 0.0202], 14, Vector3.RIGHT, false)
	b.commit(self, _mats)
	# Down-tube brand mark.
	for side: float in [-1.0, 1.0]:
		var label := MeshInstance3D.new()
		label.mesh = _lettering(0.0017)
		label.material_override = _mats.accent
		label.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var x_axis := -dt_dir * side
		var z_axis := Vector3(side, 0, 0)
		var y_axis := z_axis.cross(x_axis).normalized()
		label.transform = Transform3D(Basis(x_axis, y_axis, z_axis), dt_a.lerp(dt_b, 0.5) + Vector3(0.028 * side, 0, 0))
		add_child(label)


func _build_mtb_steering() -> void:
	_steer = Node3D.new()
	_steer.name = "Steering"
	add_child(_steer)
	var b := _builder()
	var ht_bot := ht_top + axis_dir * 0.115
	var crown := ht_bot + axis_dir * 0.020
	var leg_x := 0.064
	# Forged alloy fork crown + lockout/air caps on top of both legs.
	sweep(b.st("dark_metal"), [crown + Vector3(-leg_x - 0.01, 0, 0), crown + Vector3(0, 0.008, 0), crown + Vector3(leg_x + 0.01, 0, 0)], [0.022, 0.026, 0.022], [0.022, 0.024, 0.022], 14, Vector3.UP)
	for side: float in [-1.0, 1.0]:
		var c_top := crown + Vector3(leg_x * side, 0, 0)
		# Upper stanchion (34 mm gold/bronze anodized tube extending into the lowers).
		sweep(b.st("stanchion"), [c_top, c_top + axis_dir * 0.165], [0.017, 0.017], [0.017, 0.017], 14)
		# Top crown adjuster dial (accent blue/amber on right, dark air cap on left).
		sweep(b.st("accent" if side > 0.0 else "matte"), [c_top - axis_dir * 0.002, c_top - axis_dir * 0.016], [0.014, 0.013], [0.014, 0.013], 12)
	# Spacers, short 52 mm trail stem, top cap.
	var steer_top := ht_top - axis_dir * 0.032
	sweep(b.st("matte"), [ht_top - axis_dir * 0.004, steer_top], [0.0185, 0.0185], [0.0185, 0.0185], 16)
	var fwd := Vector3(0, 0.14, -1.0).normalized()
	bar_centre = steer_top + Vector3(0, -0.008, 0) + fwd * 0.052
	sweep(b.st("dark_metal"), [steer_top + Vector3(0, -0.008, 0.01), steer_top + Vector3(0, -0.008, 0) + fwd * 0.026, bar_centre], [0.021, 0.018, 0.021], [0.022, 0.019, 0.022], 12)
	lathe(b.st("dark_metal"), Transform3D(Basis(Vector3.BACK, PI / 2.0), steer_top), [Vector2(0.0, -0.002), Vector2(0.0185, 0.0), Vector2(0.0175, 0.004), Vector2(0.0, 0.004)], 16)
	# Wide 740 mm riser flat bar, lock-on rubber grips, hydraulic brake levers, right thumb shifter.
	for side: float in [-1.0, 1.0]:
		var bar_pts := [
			Vector3(0.0, 0.0, 0.0),
			Vector3(0.07, 0.002, 0.002),
			Vector3(0.14, 0.014, 0.008),
			Vector3(0.24, 0.021, 0.022),
			Vector3(0.37, 0.022, 0.042),
		]
		var pts := []
		for p: Vector3 in bar_pts:
			pts.append(bar_centre + Vector3(p.x * side, p.y, p.z))
		sweep(b.st("carbon"), pts.slice(0, 4), [0.0165, 0.014, 0.0118, 0.0115], [0.0165, 0.014, 0.0118, 0.0115], 14, Vector3.UP, false)
		# Lock-on MTB rubber grips + anodized lock rings.
		var g0: Vector3 = pts[3]
		var g1: Vector3 = pts[4]
		sweep(b.st("rubber"), [g0, g0.lerp(g1, 0.5), g1], [0.0165, 0.0165, 0.0165], [0.0165, 0.0165, 0.0165], 14, Vector3.UP, true)
		sweep(b.st("accent"), [g0, g0.lerp(g1, 0.08)], [0.0175, 0.0175], [0.0175, 0.0175], 14, Vector3.UP, false)
		sweep(b.st("dark_metal"), [g0.lerp(g1, 0.94), g1], [0.0175, 0.0175], [0.0175, 0.0175], 14, Vector3.UP, true)
		# Hydraulic brake master cylinder + 2-finger blade.
		var brk := bar_centre + Vector3(0.215 * side, 0.018, 0.014)
		box(b.st("dark_metal"), Transform3D(Basis(Vector3.UP, -0.22 * side) * Basis(Vector3.RIGHT, 0.25), brk + Vector3(0, 0.004, -0.024)), Vector3(0.022, 0.022, 0.055))
		sweep(b.st("alu"), [brk + Vector3(0.008 * side, -0.006, -0.042), brk + Vector3(0.055 * side, -0.012, -0.036), brk + Vector3(0.095 * side, -0.014, -0.022)], [0.0035, 0.0035, 0.004], [0.008, 0.007, 0.007], 8, Vector3.UP)
		# Hydraulic hose to head tube.
		var hose := _smooth_path([brk + Vector3(-0.01 * side, 0.002, -0.05), bar_centre + Vector3(0.11 * side, -0.018, -0.06), ht_top + Vector3(0.034 * side, -0.02, -0.04), ht_top + axis_dir * 0.08 + Vector3(0.028 * side, 0, -0.025)], 3)
		sweep(b.st("matte"), hose, _fill(0.0028, hose.size()), _fill(0.0028, hose.size()), 6, Vector3.UP, false)
	# Right-hand 1x12 trigger shifter pod under the bar.
	var sh := bar_centre + Vector3(0.195, -0.004, 0.022)
	box(b.st("matte"), Transform3D(Basis(Vector3.RIGHT, 0.2), sh), Vector3(0.032, 0.024, 0.038))
	box(b.st("alu"), Transform3D(Basis(Vector3.RIGHT, 0.35), sh + Vector3(0.018, -0.012, 0.018)), Vector3(0.024, 0.007, 0.022))
	# Trail head unit on top of stem/out-front arm.
	var mount := bar_centre + Vector3(0, 0.004, -0.038)
	box(b.st("matte"), Transform3D(Basis.IDENTITY, mount + Vector3(0, -0.004, 0.018)), Vector3(0.018, 0.01, 0.045))
	box(b.st("matte"), Transform3D(Basis(Vector3.RIGHT, 0.42), mount + Vector3(0, 0.012, -0.015)), Vector3(0.05, 0.016, 0.072))
	box(b.st("screen"), Transform3D(Basis(Vector3.RIGHT, 0.42), mount + Vector3(0, 0.0205, -0.0135)), Vector3(0.042, 0.002, 0.052))
	b.commit(_steer, _mats)

	# Suspension fork lowers, arch brace, front brake caliper, and front wheel.
	_fork_lowers = Node3D.new()
	_fork_lowers.name = "ForkLowers"
	_steer.add_child(_fork_lowers)
	var lb := _builder()
	var seal_off := axis_dir * 0.125
	for side: float in [-1.0, 1.0]:
		var seal := crown + seal_off + Vector3(leg_x * side, 0, 0)
		var drop := front_axle + Vector3(0.062 * side, 0, 0)
		# Rubber dust wiper seal lip.
		sweep(lb.st("rubber"), [seal - axis_dir * 0.008, seal + axis_dir * 0.012], [0.0225, 0.0225], [0.0225, 0.0225], 14)
		# Lower fork leg casting tapering to the Boost thru-axle dropout.
		sweep(lb.st("matte"), [seal + axis_dir * 0.01, seal.lerp(drop, 0.55), drop + Vector3(0, 0.012, 0.004)], [0.0215, 0.0205, 0.0175], [0.023, 0.022, 0.021], 14)
		# Fork lower decal accent band.
		sweep(lb.st("accent"), [seal.lerp(drop, 0.25), seal.lerp(drop, 0.34)], [0.0218, 0.0214], [0.0233, 0.0228], 14, Vector3.RIGHT, false)
	# Horseshoe fork arch connecting the two lowers clear above the 29er tyre.
	var arch_l := crown + axis_dir * 0.132 + Vector3(-leg_x, 0, 0)
	var arch_r := crown + axis_dir * 0.132 + Vector3(leg_x, 0, 0)
	var perp_fwd := Vector3(0, sin(deg_to_rad(22.0)), -cos(deg_to_rad(22.0)))
	var arch_top := crown + axis_dir * 0.105 + perp_fwd * 0.044
	var arch_pts := _smooth_path([arch_l, arch_l.lerp(arch_top, 0.55) + Vector3(-0.012, 0.014, -0.008), arch_top, arch_r.lerp(arch_top, 0.55) + Vector3(0.012, 0.014, -0.008), arch_r], 3)
	sweep(lb.st("matte"), arch_pts, _fill(0.011, arch_pts.size()), _fill(0.015, arch_pts.size()), 10, Vector3.UP)
	# Front hydraulic disc caliper behind left lower leg.
	box(lb.st("dark_metal"), Transform3D(Basis(Vector3.RIGHT, -0.45), front_axle + Vector3(-0.068, 0.058, 0.062)), Vector3(0.026, 0.065, 0.038))
	lb.commit(_fork_lowers, _mats)
	_front_wheel = _wheel(front_axle, 32, false)
	_fork_lowers.add_child(_front_wheel)


# --- Wheels ---------------------------------------------------------------------

func _wheel(axle: Vector3, spokes: int, rear: bool) -> Node3D:
	var pivot := Node3D.new()
	pivot.position = axle
	var b := _builder()
	var id := Transform3D.IDENTITY
	var mtb := is_mtb()
	if mtb:
		# 29x2.25" knobby MTB tyre (outer radius R_TYRE_MTB = 0.365 m, ~57 mm wide).
		var tyre_prof := []
		for i in 21:
			var th := deg_to_rad(-130.0 + 13.0 * i)
			tyre_prof.append(Vector2(0.336 + 0.027 * cos(th), 0.0285 * sin(th)))
		tyre_prof.push_front(Vector2(0.3125, -0.0155))     # beads, into the rim (0.314)
		tyre_prof.append(Vector2(0.3125, 0.0155))
		lathe(b.st("rubber"), id, tyre_prof, 64)
		# Sculpted centre & shoulder tread knobs around the tyre circumference.
		var kn := b.st("rubber")
		var n_knobs := 36
		for k in n_knobs:
			var a := TAU * float(k) / n_knobs
			var rot := Basis(Vector3.RIGHT, a)
			# Centre tread block (alternating longitudinal/chevron).
			var cw := 0.015 if k % 2 == 0 else 0.021
			box(kn, Transform3D(rot, rot * Vector3(0.0, 0.3635, 0.0)), Vector3(cw, 0.0045, 0.014))
			# Paired aggressive shoulder knobs on both edges.
			var a2 := a + TAU / (n_knobs * 2.0)
			var rot2 := Basis(Vector3.RIGHT, a2)
			for side: float in [-1.0, 1.0]:
				var kb := rot2 * Basis(Vector3.FORWARD, -0.45 * side)
				box(kn, Transform3D(kb, rot2 * Vector3(0.020 * side, 0.357, 0.0)), Vector3(0.009, 0.005, 0.016))
		# Wide shallow MTB rim (32 mm outer width, 21 mm depth) with accent stripe.
		var rim_m := [Vector2(0.314, 0.016), Vector2(0.308, 0.0165), Vector2(0.298, 0.0145), Vector2(0.293, 0.008),
			Vector2(0.292, 0.0), Vector2(0.293, -0.008), Vector2(0.298, -0.0145), Vector2(0.308, -0.0165), Vector2(0.314, -0.016)]
		lathe(b.st("carbon"), id, rim_m, 64)
		lathe(b.st("accent"), id, [Vector2(0.305, 0.0168), Vector2(0.300, 0.0158)], 64)
		lathe(b.st("accent"), id, [Vector2(0.300, -0.0158), Vector2(0.305, -0.0168)], 64)
	else:
		# 28 mm tyre: black tread, tan sidewalls.
		var tread := []
		var wall_r := []
		var wall_l := []
		for i in 13:
			var th := deg_to_rad(-48.0 + 8.0 * i)
			tread.append(Vector2(0.3225 + 0.0135 * cos(th), 0.0128 * sin(th)))
		for i in 9:
			var th := deg_to_rad(48.0 + 10.0 * i)
			wall_r.append(Vector2(0.3225 + 0.0135 * cos(th), 0.0128 * sin(th)))
			var th2 := deg_to_rad(-128.0 + 10.0 * i)
			wall_l.append(Vector2(0.3225 + 0.0135 * cos(th2), 0.0128 * sin(th2)))
		# The beads reach into the rim (outer radius 0.311), else the scenery shows
		# through a slit between sidewall and rim.
		wall_l.push_front(Vector2(0.3092, -0.0108))
		wall_r.append(Vector2(0.3092, 0.0108))
		lathe(b.st("rubber"), id, tread, 72)
		lathe(b.st("tan"), id, wall_r, 72)
		lathe(b.st("tan"), id, wall_l, 72)
		# 45 mm carbon rim with an accent stripe.
		var rim := [Vector2(0.311, 0.0118), Vector2(0.308, 0.0128), Vector2(0.296, 0.0136), Vector2(0.283, 0.0132), Vector2(0.273, 0.0105),
			Vector2(0.2675, 0.006), Vector2(0.266, 0.0), Vector2(0.2675, -0.006), Vector2(0.273, -0.0105), Vector2(0.283, -0.0132),
			Vector2(0.296, -0.0136), Vector2(0.308, -0.0128), Vector2(0.311, -0.0118)]
		lathe(b.st("carbon"), id, rim, 72)
		lathe(b.st("accent"), id, [Vector2(0.293, 0.0139), Vector2(0.286, 0.0136)], 72)
		lathe(b.st("accent"), id, [Vector2(0.286, -0.0136), Vector2(0.293, -0.0139)], 72)
	# Hub with flanges (Boost 110/148 mm on MTB).
	var w := (0.074 if rear else 0.055) if mtb else (0.068 if rear else 0.05)
	var fl_x := 0.036 if mtb else 0.03
	lathe(b.st("dark_metal"), id, [Vector2(0.0, -w), Vector2(0.011, -w), Vector2(0.013, -w + 0.004), Vector2(0.029, -fl_x - 0.004), Vector2(0.031, -fl_x),
		Vector2(0.018, -fl_x + 0.005), Vector2(0.019, 0.0), Vector2(0.018, fl_x - 0.005), Vector2(0.031, fl_x), Vector2(0.029, fl_x + 0.004),
		Vector2(0.013, w - 0.004), Vector2(0.011, w), Vector2(0.0, w)], 20)
	# Spokes: road front radial / rear two-cross; MTB two-cross front and rear.
	var sp := b.st("steel")
	var rim_in := 0.292 if mtb else 0.267
	for i in spokes:
		var a := TAU * float(i) / spokes
		var side := 1.0 if i % 2 == 0 else -1.0
		var ha := a
		if rear or mtb:
			ha += 0.5 if int(i / 2.0) % 2 == 0 else -0.5
		sweep(sp, [Vector3(fl_x * side, cos(ha) * 0.028, sin(ha) * 0.028), Vector3(0.003 * side, cos(a) * rim_in, sin(a) * rim_in)], [0.0012, 0.0012], [0.0012, 0.0012], 4, Vector3.RIGHT, false)
	sweep(sp, [Vector3(0, rim_in, 0.0), Vector3(0, rim_in - 0.02, 0.0)], [0.0022, 0.0022], [0.0022, 0.0022], 6, Vector3.RIGHT)
	# Disc rotor (left): 180 mm front on MTB, 160 mm otherwise.
	var r_out := 0.090 if (mtb and not rear) else 0.080
	var r_in := r_out - 0.020
	var rx := Transform3D(Basis.IDENTITY, Vector3(-0.056 if (mtb and rear) else (-0.052 if (mtb or rear) else -0.047), 0, 0))
	lathe(b.st("steel"), rx, [Vector2(r_in, -0.0011), Vector2(r_out, -0.0011), Vector2(r_out, 0.0011), Vector2(r_in, 0.0011), Vector2(r_in, -0.0011)], 48)
	for k in 6:
		var a := TAU * k / 6.0
		sweep(b.st("dark_metal"), [rx * Vector3(0, cos(a) * 0.019, sin(a) * 0.019), rx * Vector3(0, cos(a + 0.25) * (r_in + 0.001), sin(a + 0.25) * (r_in + 0.001))], [0.0016, 0.0016], [0.0055, 0.0055], 6, Vector3.RIGHT, false)
	if rear:
		var cg := cogs()
		for g in cg.size():
			var r := PITCH / (2.0 * sin(PI / cg[g]))
			var mat_name := "dark_metal" if (mtb and g == cg.size() - 1) else ("alu" if g % 2 == 0 else "steel")
			var inner_r := maxf(0.017, r - 0.018) if (mtb and g >= cg.size() - 3) else 0.017
			toothed(b.st(mat_name), Transform3D(Basis.IDENTITY, Vector3(_cog_x(g), 0, 0)), cg[g], r, inner_r, 0.0018)
		lathe(b.st("dark_metal"), Transform3D(Basis.IDENTITY, Vector3(_cog_x(0) + 0.003, 0, 0)), [Vector2(0.0, -0.002), Vector2(0.016, -0.002), Vector2(0.016, 0.002), Vector2(0.0, 0.002)], 16)
	b.commit(pivot, _mats)
	return pivot


## X position of a cog (0 = smallest cog, outermost).
func _cog_x(g: int) -> float:
	if is_mtb():
		return 0.068 - g * 0.0036
	return 0.0625 - g * 0.00395


# --- Drivetrain -----------------------------------------------------------------

func _build_drivetrain() -> void:
	_cranks = Node3D.new()
	_cranks.name = "Cranks"
	_cranks.position = bb
	add_child(_cranks)
	var b := _builder()
	var mtb := is_mtb()
	var rings := chainrings()
	if mtb:
		toothed(b.st("dark_metal"), Transform3D(Basis.IDENTITY, Vector3(0.052, 0, 0)), rings[0], _ring_r[0], _ring_r[0] - 0.013, 0.004)
		for k in 4:
			var a := TAU * k / 4.0 + 0.4
			sweep(b.st("dark_metal"), [Vector3(0.056, cos(a) * 0.018, sin(a) * 0.018), Vector3(0.053, cos(a) * (_ring_r[0] - 0.009), sin(a) * (_ring_r[0] - 0.009))], [0.0045, 0.0035], [0.01, 0.008], 8, Vector3.RIGHT, true)
	else:
		toothed(b.st("dark_metal"), Transform3D(Basis.IDENTITY, Vector3(0.0435, 0, 0)), rings[0], _ring_r[0], _ring_r[0] - 0.014, 0.0035)
		toothed(b.st("alu"), Transform3D(Basis.IDENTITY, Vector3(0.036, 0, 0)), rings[1], _ring_r[1], _ring_r[1] - 0.012, 0.003)
		for k in 4:
			var a := TAU * k / 4.0 + 0.4
			sweep(b.st("carbon"), [Vector3(0.05, cos(a) * 0.02, sin(a) * 0.02), Vector3(0.046, cos(a) * (_ring_r[0] - 0.01), sin(a) * (_ring_r[0] - 0.01))], [0.004, 0.003], [0.009, 0.007], 8, Vector3.RIGHT, true)
	var sp_w := 0.076 if mtb else 0.07
	sweep(b.st("steel"), [Vector3(-sp_w, 0, 0), Vector3(sp_w, 0, 0)], [0.012, 0.012], [0.012, 0.012], 14, Vector3.UP)
	for side: float in [-1.0, 1.0]:
		var x0 := (0.074 if mtb else 0.068) * side
		var x1 := (0.088 if mtb else 0.082) * side
		sweep(b.st("dark_metal" if mtb else "carbon"), [Vector3(x0, 0, 0), Vector3(lerpf(x0, x1, 0.5), side * CRANK * 0.5, 0), Vector3(x1, side * CRANK, 0)], [0.0085, 0.007, 0.007], [0.018, 0.013, 0.012], 10, Vector3.RIGHT)
		lathe(b.st("dark_metal"), Transform3D(Basis.IDENTITY, Vector3(x0 + 0.005 * side, 0, 0)), [Vector2(0.0, -0.004), Vector2(0.015, -0.004), Vector2(0.015, 0.004), Vector2(0.0, 0.004)], 16)
		var pedal := Node3D.new()
		pedal.position = Vector3((0.118 if mtb else 0.11) * side, side * CRANK, 0)
		_cranks.add_child(pedal)
		var pb := _builder()
		sweep(pb.st("steel"), [Vector3(-0.028 * side, 0, 0), Vector3(-0.008 * side, 0, 0)], [0.0055, 0.0055], [0.0055, 0.0055], 10, Vector3.UP)
		if mtb:
			# Wide MTB trail platform pedal.
			box(pb.st("dark_metal"), Transform3D(Basis.IDENTITY, Vector3(0.014 * side, 0.003, -0.002)), Vector3(0.082, 0.015, 0.092))
			box(pb.st("accent"), Transform3D(Basis.IDENTITY, Vector3(0.014 * side, 0.011, -0.002)), Vector3(0.068, 0.003, 0.072))
		else:
			box(pb.st("matte"), Transform3D(Basis.IDENTITY, Vector3(0.012 * side, 0.004, -0.004)), Vector3(0.05, 0.016, 0.075))
			box(pb.st("accent"), Transform3D(Basis.IDENTITY, Vector3(0.012 * side, 0.0125, -0.004)), Vector3(0.04, 0.003, 0.06))
		pb.commit(pedal, _mats)
		_pedals.append(pedal)
	b.commit(_cranks, _mats)
	if not mtb:
		# Front derailleur: clamp band, forged body, twin curved cage around the
		# top of the big ring, linkage bridge and adjustment details.
		var fd := _builder()
		var st_dir := Vector3(0, sin(_st_angle), cos(_st_angle)).normalized()
		var st_pos := _st_point(0.17)
		sweep(fd.st("dark_metal"), [st_pos - st_dir * 0.014, st_pos - st_dir * 0.009, st_pos + st_dir * 0.009, st_pos + st_dir * 0.014],
			[0.0185, 0.0205, 0.0205, 0.0185], [0.0185, 0.0205, 0.0205, 0.0185], 16, Vector3.RIGHT)
		box(fd.st("dark_metal"), Transform3D(Basis.IDENTITY, st_pos + Vector3(0.020, 0.002, -0.002)), Vector3(0.014, 0.020, 0.020))
		lathe(fd.st("alu"), Transform3D(Basis.IDENTITY, st_pos + Vector3(0.028, 0.002, -0.002)),
			[Vector2(0.0, -0.004), Vector2(0.0045, -0.004), Vector2(0.005, 0.0), Vector2(0.0045, 0.004), Vector2(0.0, 0.004)], 6)
		var cage_r := _ring_r[0] + 0.018
		var fd_cage_pts := []
		for k in 6:
			var ang := -0.10 + 0.65 * float(k) / 5.0
			fd_cage_pts.append(bb + Vector3(0.0435, cos(ang) * cage_r, sin(ang) * cage_r))
		var fd_body := bb + Vector3(0.056, _ring_r[0] + 0.030, 0.015)
		# Clamp arm sweeps back to the braze-on body.
		sweep(fd.st("carbon"), [st_pos + Vector3(0.010, 0.004, -0.008), st_pos.lerp(fd_body, 0.55) + Vector3(0.012, 0.004, -0.004), fd_body + Vector3(0.002, 0.010, 0.0)],
			[0.0075, 0.009, 0.008], [0.012, 0.013, 0.011], 12, Vector3.RIGHT)
		# Cast upper body with limit screws and cable anchor.
		sweep(fd.st("dark_metal"), [fd_body + Vector3(0, 0.012, -0.006), fd_body + Vector3(0, 0.002, 0.002), fd_body + Vector3(0, -0.011, 0.007)],
			[0.0065, 0.0085, 0.0065], [0.011, 0.013, 0.010], 12, Vector3.RIGHT)
		for k in 2:
			var screw_p := fd_body + Vector3(0.011, -0.004 - 0.007 * k, 0.012)
			lathe(fd.st("steel"), Transform3D(Basis.IDENTITY, screw_p),
				[Vector2(0.0, -0.004), Vector2(0.0028, -0.004), Vector2(0.0028, 0.002), Vector2(0.0, 0.002)], 8)
		lathe(fd.st("alu"), Transform3D(Basis.IDENTITY, fd_body + Vector3(0.012, 0.006, -0.006)),
			[Vector2(0.0, -0.005), Vector2(0.0045, -0.005), Vector2(0.005, 0.0), Vector2(0.0045, 0.004), Vector2(0.0, 0.004)], 6)
		# Twin cage plates following the top of the big chainring.
		var plate_w: Array[float] = [0.006, 0.009, 0.011, 0.011, 0.009, 0.005]
		for sgn: float in [-1.0, 1.0]:
			var pts := []
			for p: Vector3 in fd_cage_pts:
				pts.append(p + Vector3(0.0062 * sgn, 0.0, 0.0))
			sweep(fd.st("carbon" if sgn > 0 else "dark_metal"), pts, _fill(0.0015, pts.size()), plate_w, 8, Vector3.RIGHT, false)
		# Link bridge from the cast body to the outer cage plate.
		var fd_pivot: Vector3 = fd_cage_pts[2] + Vector3(0.0075, 0.0, 0.0)
		sweep(fd.st("dark_metal"), [fd_body + Vector3(0.007, -0.010, 0.008), fd_pivot + Vector3(0, 0.006, 0.0)],
			[0.004, 0.005], [0.008, 0.009], 10, Vector3.RIGHT, true)
		lathe(fd.st("accent"), Transform3D(Basis.IDENTITY, fd_pivot + Vector3(0.005, 0, 0)),
			[Vector2(0.0, -0.003), Vector2(0.0045, -0.003), Vector2(0.005, 0.0), Vector2(0.0045, 0.003), Vector2(0.0, 0.003)], 6)
		fd.commit(self, _mats)
	# Rear derailleur: fixed hanger/B-knuckle, two parallelogram link bars, and
	# the moving P-knuckle, clutch, cage plates and jockey wheels.
	var rd := _builder()
	var hanger := rear_axle + Vector3((0.078 if mtb else 0.072), -0.012, 0.005)
	var rd_b := hanger + Vector3(0.006, -0.020, 0.013)
	_rd_hanger = rd_b
	box(rd.st("dark_metal"), Transform3D(Basis(Vector3.RIGHT, 0.32), hanger + Vector3(-0.004, -0.004, 0.002)), Vector3(0.006, 0.030, 0.022))
	lathe(rd.st("dark_metal"), Transform3D(Basis.IDENTITY, hanger + Vector3(0.009, -0.004, 0.004)),
		[Vector2(0.0, -0.003), Vector2(0.010, -0.003), Vector2(0.010, 0.002), Vector2(0.0, 0.002)], 16)
	lathe(rd.st("alu"), Transform3D(Basis.IDENTITY, hanger + Vector3(0.013, -0.004, 0.004)),
		[Vector2(0.0, -0.003), Vector2(0.006, -0.003), Vector2(0.006, 0.003), Vector2(0.0, 0.003)], 6)
	sweep(rd.st("dark_metal"), [hanger + Vector3(0.005, -0.004, 0.006), hanger.lerp(rd_b, 0.55) + Vector3(0.006, -0.006, 0.006), rd_b + Vector3(0, 0.009, -0.002)],
		[0.006, 0.0085, 0.0095], [0.011, 0.013, 0.012], 12, Vector3.RIGHT)
	# Knurled barrel adjuster with accent lock ring on the back of the B-knuckle.
	var adj_a := hanger + Vector3(0.006, 0.004, 0.016)
	var adj_b := adj_a + Vector3(0.0, 0.010, 0.011)
	sweep(rd.st("alu"), [adj_a, adj_a.lerp(adj_b, 0.55), adj_b], [0.0038, 0.0045, 0.0038], [0.0038, 0.0045, 0.0038], 10, Vector3.RIGHT, true)
	sweep(rd.st("accent"), [adj_a.lerp(adj_b, 0.25), adj_a.lerp(adj_b, 0.36)], [0.0049, 0.0049], [0.0049, 0.0049], 10, Vector3.RIGHT, false)
	# Two limit screws on the outer/lower flank of the B-knuckle.
	for k in 2:
		var sp := rd_b + Vector3(0.011, -0.010, -0.006 + 0.012 * k)
		lathe(rd.st("steel"), Transform3D(Basis.IDENTITY, sp),
			[Vector2(0.0, -0.004), Vector2(0.003, -0.004), Vector2(0.003, 0.002), Vector2(0.0, 0.002)], 8)
	# B-knuckle pivot drum and anodised cap.
	lathe(rd.st("carbon"), Transform3D(Basis.IDENTITY, rd_b),
		[Vector2(0.0, -0.009), Vector2(0.010, -0.009), Vector2(0.0135, -0.006), Vector2(0.014, 0.0), Vector2(0.0135, 0.006), Vector2(0.010, 0.009), Vector2(0.0, 0.009)], 18)
	lathe(rd.st("accent"), Transform3D(Basis.IDENTITY, rd_b + Vector3(0.010, 0, 0)),
		[Vector2(0.0, -0.003), Vector2(0.0045, -0.003), Vector2(0.005, 0.0), Vector2(0.0045, 0.003), Vector2(0.0, 0.003)], 6)
	rd.commit(self, _mats)
	_rd_cage = Node3D.new()
	add_child(_rd_cage)
	var low := _jockey_low_offset()
	var rk := _builder()
	# Forged P-knuckle connecting the upper jockey to the link pivot.
	sweep(rk.st("dark_metal"), [Vector3(0, 0.002, 0), RD_P_LOCAL + Vector3(0, -0.008, 0.002)], [0.009, 0.010], [0.008, 0.010], 12, Vector3.RIGHT)
	lathe(rk.st("carbon"), Transform3D(Basis.IDENTITY, RD_P_LOCAL),
		[Vector2(0.0, -0.008), Vector2(0.009, -0.008), Vector2(0.0135, -0.005), Vector2(0.014, 0.0), Vector2(0.0135, 0.005), Vector2(0.009, 0.008), Vector2(0.0, 0.008)], 18)
	lathe(rk.st("accent"), Transform3D(Basis.IDENTITY, RD_P_LOCAL + Vector3(0.009, 0, 0)),
		[Vector2(0.0, -0.003), Vector2(0.0045, -0.003), Vector2(0.005, 0.0), Vector2(0.0045, 0.003), Vector2(0.0, 0.003)], 6)
	if mtb:
		# Clutch housing and cam lever at the P-knuckle.
		lathe(rk.st("dark_metal"), Transform3D(Basis.IDENTITY, RD_P_LOCAL + Vector3(-0.010, 0.0, 0.0)),
			[Vector2(0.0, -0.008), Vector2(0.012, -0.008), Vector2(0.014, -0.005), Vector2(0.014, 0.005), Vector2(0.012, 0.008), Vector2(0.0, 0.008)], 18)
		box(rk.st("accent"), Transform3D(Basis(Vector3.RIGHT, 0.5), RD_P_LOCAL + Vector3(-0.002, 0.016, 0.010)), Vector3(0.006, 0.018, 0.006))
	# Twin cage plates, top pivot axle and outer bolts.
	var top_cage := Vector3(0.0, 0.020, 0.010)
	var bot_cage := low + Vector3(0.0, -0.013, -0.007)
	var cage_w: Array[float] = [0.006, 0.012, 0.016, 0.017, 0.016, 0.014, 0.010]
	var cage_pts: Array[Vector3] = []
	for k in cage_w.size():
		var t := float(k) / float(cage_w.size() - 1)
		cage_pts.append(top_cage.lerp(bot_cage, t))
	for sgn: float in [-1.0, 1.0]:
		var pts: Array[Vector3] = []
		for p: Vector3 in cage_pts:
			pts.append(p + Vector3((0.0084 if sgn > 0.0 else -0.0075) * 1.0, 0.0, 0.0))
		sweep(rk.st("carbon" if sgn > 0.0 else "dark_metal"), pts, _fill(0.0014 if sgn > 0.0 else 0.0012, pts.size()), cage_w, 9, Vector3.RIGHT, true)
	for jp: Vector3 in [Vector3.ZERO, low]:
		sweep(rk.st("steel"), [jp + Vector3(-0.0072, 0, 0), jp + Vector3(0.0085, 0, 0)], [0.0032, 0.0032], [0.0032, 0.0032], 10, Vector3.UP, true)
		lathe(rk.st("alu"), Transform3D(Basis.IDENTITY, jp + Vector3(0.0095, 0, 0)),
			[Vector2(0.0, -0.0025), Vector2(0.0045, -0.0025), Vector2(0.0045, 0.0025), Vector2(0.0, 0.0025)], 6)
	rk.commit(_rd_cage, _mats)
	for jp: Vector3 in [Vector3.ZERO, low]:
		var j := Node3D.new()
		j.position = jp
		_rd_cage.add_child(j)
		var jb := _builder()
		toothed(jb.st("matte"), Transform3D.IDENTITY, 12 if mtb else 11, PITCH / (2.0 * sin(PI / (12.0 if mtb else 11.0))), 0.005, 0.005)
		jb.commit(j, _mats)
		_jockeys.append(j)
	# Parallelogram links between the fixed B-knuckle and moving P-knuckle.
	_rd_link_a = Node3D.new()
	add_child(_rd_link_a)
	var link_a := _builder()
	sweep(link_a.st("carbon"), [Vector3(0, 0, 0), Vector3(0, 0.5, 0), Vector3(0, 1, 0)], [0.0022, 0.0028, 0.0022], [0.0055, 0.0065, 0.0055], 8, Vector3.RIGHT, true)
	link_a.commit(_rd_link_a, _mats)
	_rd_link_b = Node3D.new()
	add_child(_rd_link_b)
	var link_b := _builder()
	sweep(link_b.st("dark_metal"), [Vector3(0, 0, 0), Vector3(0, 0.5, 0), Vector3(0, 1, 0)], [0.0020, 0.0025, 0.0020], [0.0052, 0.0060, 0.0052], 8, Vector3.RIGHT, true)
	link_b.commit(_rd_link_b, _mats)
	_cage_pos = _cage_target(gear_rear)
	_rd_cage.position = _cage_pos
	_update_rd_links()
	_chain = MeshInstance3D.new()
	_chain.material_override = _chain_mat
	add_child(_chain)


## Keeps the two parallelogram links joining the hanger B-knuckle to the
## moving P-knuckle as the cage follows the cassette.
func _update_rd_links() -> void:
	if _rd_link_a == null or _rd_link_b == null:
		return
	var p := _cage_pos + RD_P_LOCAL
	var d := p - _rd_hanger
	var length := d.length()
	if length < 1e-4:
		return
	var dir := d / length
	var x := Vector3.RIGHT - dir * dir.dot(Vector3.RIGHT)
	if x.length() < 1e-4:
		x = Vector3(0, 0, 1) - dir * dir.dot(Vector3(0, 0, 1))
	x = x.normalized()
	var z := x.cross(dir).normalized()
	var basis := Basis(x, d, z)
	_rd_link_a.transform = Transform3D(basis, _rd_hanger + x * 0.0040 + z * 0.0075)
	_rd_link_b.transform = Transform3D(basis, _rd_hanger - x * 0.0015 - z * 0.0075)


## Upper jockey centre for a cog: just below and behind it, a constant gap away.
func _cage_target(g: int) -> Vector3:
	var cg := cogs()
	var gi := clampi(g, 0, cg.size() - 1)
	var rr := PITCH / (2.0 * sin(PI / cg[gi]))
	var rj := PITCH / (2.0 * sin(PI / (12.0 if is_mtb() else 11.0)))
	var d := Vector3(0, -1.0, 0.3).normalized() * (rr + rj + 0.014)
	return Vector3(_cog_x(gi) - 0.002, rear_axle.y + d.y, rear_axle.z + d.z)


func _jockey_low_offset() -> Vector3:
	return Vector3(0, -0.088, -0.044) if is_mtb() else Vector3(0, -0.066, -0.034)


## Chain loop for the current gear: chainring, top run, cog, the derailleur's
## S-bend over both jockeys, bottom run. Worked out in the (z, y) plane; x moves
## from the chainring line to the cog line along the runs.
func _rebuild_chain() -> void:
	var rings := chainrings()
	var cg := cogs()
	var rf_idx := clampi(gear_front, 0, rings.size() - 1)
	var rr_idx := clampi(gear_rear, 0, cg.size() - 1)
	_chain_built = Vector2i(rf_idx, rr_idx)
	var key := "%s chain %s" % [bike_type, _chain_built]
	if _meshes.has(key):
		_chain.mesh = _meshes[key]
		return
	var rf: float = _ring_r[rf_idx]
	var rr := PITCH / (2.0 * sin(PI / cg[rr_idx]))
	var rj := PITCH / (2.0 * sin(PI / (12.0 if is_mtb() else 11.0)))
	var xf := 0.052 if is_mtb() else (0.0435 if rf_idx == 0 else 0.036)
	var xr := _cog_x(rr_idx)
	var up := _cage_target(rr_idx)
	var low := up + _jockey_low_offset()
	# [centre (z, y), radius, wrap sense: 1 clockwise seen from the right]
	var circles := [
		[Vector2(bb.z, bb.y), rf, 1.0],
		[Vector2(rear_axle.z, rear_axle.y), rr, 1.0],
		[Vector2(up.z, up.y), rj, -1.0],
		[Vector2(low.z, low.y), rj, 1.0],
	]
	var tangents := []
	for i in 4:
		var c1: Array = circles[i]
		var c2: Array = circles[(i + 1) % 4]
		tangents.append(_belt_tangent(c1[0], c1[1] * c1[2], c2[0], c2[1] * c2[2]))
	var path := []   # Vector3(z, y, 0 at the chainring .. 1 at the cassette)
	for i in 4:
		var c: Array = circles[i]
		var centre: Vector2 = c[0]
		var r: float = c[1]
		var arrive: Vector2 = tangents[(i + 3) % 4][1]
		var leave: Vector2 = tangents[i][0]
		var a0 := (arrive - centre).angle()
		var a1 := (leave - centre).angle()
		var span := wrapf(a1 - a0, -TAU, 0.0) if float(c[2]) > 0.0 else wrapf(a1 - a0, 0.0, TAU)
		var steps := maxi(2, int(absf(span) * r / 0.005))
		var xw := 0.0 if i == 0 else 1.0
		for k in steps + 1:
			var a := a0 + span * float(k) / steps
			var p := centre + Vector2(cos(a), sin(a)) * r
			path.append(Vector3(p.x, p.y, xw))
	path.append(path[0])
	var pts: Array[Vector3] = []
	var cum := PackedFloat32Array()
	var length := 0.0
	for i in path.size() - 1:
		var a: Vector3 = path[i]
		var b: Vector3 = path[i + 1]
		var cnt := maxi(1, int(Vector2(b.x - a.x, b.y - a.y).length() / 0.008))
		for k in cnt:
			var q := a.lerp(b, float(k) / cnt)
			var p3 := Vector3(lerpf(xf, xr, q.z), q.y, q.x)
			if not pts.is_empty():
				length += p3.distance_to(pts[pts.size() - 1])
			pts.append(p3)
			cum.append(length)
	length += pts[pts.size() - 1].distance_to(pts[0])
	pts.append(pts[0])
	cum.append(length)
	# Rectangular section: two side faces (plates) and the top/bottom (rollers).
	var g := Geo.new()
	var hw := 0.0037
	var hh := 0.0046
	var m := pts.size()
	for f in 4:
		var base := g.count()
		for i in m:
			var t := (pts[mini(i + 1, m - 1)] - pts[maxi(i - 1, 0)]).normalized()
			if i == m - 1 or i == 0:
				t = (pts[1] - pts[m - 2]).normalized()
			var side := Vector3.RIGHT
			var upv := side.cross(t).normalized()
			var nrm: Vector3
			var o1: Vector3
			var o2: Vector3
			var s := 1.0 if f % 2 == 0 else -1.0
			if f < 2:
				nrm = side * s
				o1 = side * hw * s + upv * hh
				o2 = side * hw * s - upv * hh
			else:
				nrm = upv * s
				o1 = upv * hh * s + side * hw
				o2 = upv * hh * s - side * hw
			var u := cum[i] / PITCH
			g.set_normal(nrm)
			g.set_uv(Vector2(u, 1.0 if f < 2 else 0.5))
			g.add_vertex(pts[i] + o1)
			g.set_uv(Vector2(u, 0.0 if f < 2 else 0.5))
			g.add_vertex(pts[i] + o2)
		for i in m - 1:
			var a := base + i * 2
			g.add_index(a)
			g.add_index(a + 2)
			g.add_index(a + 1)
			g.add_index(a + 1)
			g.add_index(a + 2)
			g.add_index(a + 3)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, g.arrays())
	_meshes[key] = mesh
	_chain.mesh = mesh


## Tangent between two circles with signed radii (sign = wrap sense): direct when
## the signs match, crossed otherwise. Returns [point on c1, point on c2].
static func _belt_tangent(c1: Vector2, r1: float, c2: Vector2, r2: float) -> Array:
	var d := c2 - c1
	var l := d.length()
	var k := clampf((r1 - r2) / l, -0.999, 0.999)
	var dn := d / l
	var perp := Vector2(-dn.y, dn.x)
	var nrm := dn * k + perp * sqrt(1.0 - k * k)
	return [c1 + nrm * r1, c2 + nrm * r2]


# --- Saddle, bottles --------------------------------------------------------------

func _build_extras() -> void:
	var b := _builder()
	# Saddle lofted from the wide tail (+z) to the narrow nose, with a slight dip.
	var top := saddle_top + Vector3(0, -0.012, 0)
	var stations := [[0.13, 0.068, 0.014], [0.11, 0.072, 0.017], [0.07, 0.066, 0.018], [0.03, 0.048, 0.017], [-0.02, 0.03, 0.016],
		[-0.07, 0.022, 0.015], [-0.11, 0.018, 0.014], [-0.14, 0.015, 0.012], [-0.152, 0.008, 0.008]]
	var pts := []
	var rx := []
	var ry := []
	for s: Array in stations:
		var z: float = s[0]
		var dip := -0.004 * exp(-pow((z - 0.02) / 0.05, 2.0)) + 0.006 * smoothstep(0.08, 0.13, z)
		pts.append(top + Vector3(0, dip, z))
		rx.append(s[1])
		ry.append(s[2])
	sweep(b.st("saddle"), pts, rx, ry, 18, Vector3.RIGHT, true)
	sweep(b.st("accent"), [top + Vector3(0, 0.0035, 0.118), top + Vector3(0, 0.0035, 0.13)], [0.0712, 0.069], [0.0175, 0.0155], 18, Vector3.RIGHT, false)
	for side: float in [-1.0, 1.0]:
		var rail := _smooth_path([top + Vector3(0.03 * side, -0.005, 0.1), top + Vector3(0.022 * side, -0.03, 0.06), top + Vector3(0.022 * side, -0.03, -0.04), top + Vector3(0.012 * side, -0.01, -0.12)], 3)
		sweep(b.st("steel"), rail, _fill(0.0035, rail.size()), _fill(0.0035, rail.size()), 6, Vector3.UP)
	b.commit(self, _mats)
	# Bottles: down tube (the rider drinks from this one) and seat tube (road only).
	var ht_bot := ht_top + axis_dir * (0.115 if is_mtb() else 0.15)
	var dt_a := ht_bot - axis_dir * (0.024 if is_mtb() else 0.03)
	var dt_b := bb + Vector3(0, 0.038 if is_mtb() else 0.035, -0.038 if is_mtb() else -0.035)
	var dt_dir := (dt_a - dt_b).normalized()           # up the down tube
	var dt_up := dt_dir.cross(Vector3.RIGHT).normalized()
	if dt_up.y < 0.0:
		dt_up = -dt_up
	var dt_base := dt_b.lerp(dt_a, 0.36 if is_mtb() else 0.48)
	bottle_home = Transform3D(_basis_y(dt_dir), dt_base + dt_up * (0.066 if is_mtb() else 0.06))
	bottle = _bottle()
	add_child(bottle)
	bottle.transform = bottle_home
	_cage(dt_base, dt_dir, dt_up)
	if not is_mtb():
		var st_dir := (_st_point(0.4) - bb).normalized()
		var st_up := st_dir.cross(Vector3.RIGHT).normalized()
		if st_up.z > 0.0:
			st_up = -st_up
		var b2 := _bottle()
		add_child(b2)
		b2.transform = Transform3D(_basis_y(st_dir), _st_point(0.265) + st_up * 0.055)
		_cage(_st_point(0.265), st_dir, st_up)


## Basis whose Y axis is `y` and whose X axis stays close to world right.
static func _basis_y(y: Vector3) -> Basis:
	var x := (Vector3.RIGHT - y * y.dot(Vector3.RIGHT)).normalized()
	return Basis(x, y, x.cross(y)).orthonormalized()


## Bottle along its local +Y (cap end), 0.21 m tall, centred at the origin.
func _bottle() -> Node3D:
	var node := Node3D.new()
	var b := _builder()
	var xf := Transform3D(Basis(Vector3.BACK, PI / 2.0), Vector3.ZERO)   # lathe X axis -> +Y
	lathe(b.st("bottle"), xf, [Vector2(0.0, -0.1), Vector2(0.03, -0.1), Vector2(0.035, -0.095), Vector2(0.034, -0.05), Vector2(0.031, -0.03),
		Vector2(0.035, 0.0), Vector2(0.035, 0.06), Vector2(0.03, 0.075), Vector2(0.018, 0.085)], 24)
	lathe(b.st("cap"), xf, [Vector2(0.018, 0.085), Vector2(0.02, 0.087), Vector2(0.02, 0.1), Vector2(0.008, 0.102), Vector2(0.006, 0.112), Vector2(0.0, 0.113)], 16)
	b.commit(node, _mats)
	return node


func _cage(base: Vector3, dir: Vector3, up: Vector3) -> void:
	var b := _builder()
	var side := dir.cross(up).normalized()
	for s: float in [-1.0, 1.0]:
		var p := _smooth_path([base + up * 0.01 - dir * 0.08, base + up * 0.03 + side * 0.03 * s - dir * 0.06, base + up * 0.04 + side * 0.034 * s + dir * 0.03, base + up * 0.02 + side * 0.02 * s + dir * 0.07], 3)
		sweep(b.st("carbon"), p, _fill(0.0025, p.size()), _fill(0.0035, p.size()), 6, up, false)
	b.commit(self, _mats)


# --- Night lights: underslung headlight, seatpost square taillight --------------

func _build_lights() -> void:
	_front_lens_mat = StandardMaterial3D.new()
	_front_lens_mat.albedo_color = Color(0.95, 0.97, 1.0)
	_front_lens_mat.roughness = 0.1
	_front_lens_mat.emission_enabled = true
	_front_lens_mat.emission = Color(1.0, 0.96, 0.88)
	_front_lens_mat.emission_energy_multiplier = 14.0

	_rear_lens_mat = StandardMaterial3D.new()
	_rear_lens_mat.albedo_color = Color(0.45, 0.02, 0.02)
	_rear_lens_mat.roughness = 0.18
	_rear_lens_mat.emission_enabled = true
	_rear_lens_mat.emission = Color(1.0, 0.06, 0.03)
	_rear_lens_mat.emission_energy_multiplier = REAR_LENS_EMISSION

	_build_front_light()
	_build_rear_light()
	_apply_light_mode()


## Flashlight-style front light mounted underslung beneath the out-front computer mount.
func _build_front_light() -> void:
	_front_light = Node3D.new()
	_front_light.name = "FrontLight"
	_front_light.position = bar_centre
	_steer.add_child(_front_light)

	var b := _builder()
	# Underslung adapter fin and thumb-screw pivot hanging from the computer arm.
	box(b.st("matte"), Transform3D(Basis.IDENTITY, Vector3(0.0, -0.015, -0.044)), Vector3(0.014, 0.016, 0.018))
	lathe(b.st("dark_metal"), Transform3D(Basis.IDENTITY, Vector3(0.0, -0.022, -0.044)), [
		Vector2(0.0, -0.012), Vector2(0.0042, -0.012), Vector2(0.0042, 0.012), Vector2(0.0, 0.012),
	], 12)

	var body_xf := Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-3.5)), Vector3(0.0, -0.038, -0.054))
	# Rotate lathe +X axis onto flashlight -Z (forward) so profile walks tail -> bezel.
	var axis_xf := body_xf * Transform3D(Basis(Vector3.UP, PI / 2.0), Vector3.ZERO)
	# Clamp collar holding the barrel beneath the adapter fin.
	lathe(b.st("matte"), axis_xf, [
		Vector2(0.0135, -0.018), Vector2(0.0168, -0.018), Vector2(0.0168, 0.002), Vector2(0.0135, 0.002),
	], 18)
	# Anodized cylindrical flashlight body: beveled tail cap, grip barrel, 3 cooling fins, flared bezel.
	lathe(b.st("dark_metal"), axis_xf, [
		Vector2(0.0, -0.055), Vector2(0.0115, -0.055), Vector2(0.0138, -0.052), Vector2(0.0138, -0.044),
		Vector2(0.0130, -0.042), Vector2(0.0135, -0.038), Vector2(0.0135, 0.014),
		Vector2(0.0148, 0.016), Vector2(0.0172, 0.017), Vector2(0.0172, 0.0195), Vector2(0.0148, 0.0205),
		Vector2(0.0148, 0.0225), Vector2(0.0174, 0.0235), Vector2(0.0174, 0.0260), Vector2(0.0148, 0.0270),
		Vector2(0.0148, 0.0290), Vector2(0.0178, 0.0300), Vector2(0.0178, 0.0325), Vector2(0.0155, 0.0335),
		Vector2(0.0185, 0.039), Vector2(0.0185, 0.055), Vector2(0.0162, 0.055), Vector2(0.0156, 0.050),
	], 22)
	# Machined silver bezel trim ring and inner parabolic reflector.
	lathe(b.st("alu"), axis_xf, [
		Vector2(0.0186, 0.049), Vector2(0.0188, 0.055), Vector2(0.0164, 0.055),
	], 22)
	lathe(b.st("alu"), axis_xf, [
		Vector2(0.005, 0.042), Vector2(0.0156, 0.050),
	], 20)
	b.commit(_front_light, _mats)

	var lb := _builder()
	lathe(lb.st("lens"), axis_xf, [
		Vector2(0.0156, 0.0512), Vector2(0.009, 0.0526), Vector2(0.0, 0.0532),
	], 20)
	var lens_mi := lb.commit(_front_light, {"lens": _front_lens_mat})
	lens_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_front_spot = SpotLight3D.new()
	_front_spot.name = "HeadlightSpot"
	_front_spot.light_color = Color(1.0, 0.96, 0.88)
	_front_spot.shadow_bias = 0.04
	_front_spot.shadow_normal_bias = 1.0
	_front_spot.transform = body_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, -0.060))
	_front_light.add_child(_front_spot)

	# Weaker, wider fill optic sharing the same housing, steered with the headlight.
	_front_wide_spot = SpotLight3D.new()
	_front_wide_spot.name = "HeadlightWideSpot"
	_front_wide_spot.light_color = Color(1.0, 0.96, 0.88)
	_front_wide_spot.shadow_enabled = false
	_front_wide_spot.transform = body_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, -0.060))
	_front_light.add_child(_front_wide_spot)

	_front_glow_mat = _light_glow_mat(Color(1.0, 0.96, 0.88), 2.4, -1.0, 0.05, 0.016, 2.2)
	var fg := _glow_quad(0.14, _front_glow_mat)
	fg.transform = body_xf * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, -0.056))
	_front_light.add_child(fg)


## Steady square red tail light mounted on the exposed seatpost.
func _build_rear_light() -> void:
	var post_top_t := (saddle_y - 0.045 - bb.y) / sin(_st_angle)
	var base_t := _seat_cluster_t + (0.065 if is_mtb() else 0.0)
	var post_t := clampf(lerpf(base_t, post_top_t, 0.48), base_t + 0.025, maxf(base_t + 0.025, post_top_t - 0.035))
	_rear_light = Node3D.new()
	_rear_light.name = "RearLight"
	_rear_light.position = _st_point(post_t)
	add_child(_rear_light)

	var b := _builder()
	# Rubber mounting strap wrapping the angled seatpost + level wedge bracket.
	var st_axis := Vector3(0.0, sin(_st_angle), cos(_st_angle))
	sweep(b.st("rubber"), [-st_axis * 0.011, st_axis * 0.011], [0.0155, 0.0155], [0.0155, 0.0155], 14)
	box(b.st("matte"), Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.020)), Vector3(0.022, 0.024, 0.020))
	# Crisp 38x38 mm square matte housing facing straight back (+Z).
	box(b.st("matte"), Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.037)), Vector3(0.038, 0.038, 0.018))
	b.commit(_rear_light, _mats)

	var rb := _builder()
	# Inset square red LED lens + slim side-visibility slits on the housing flanks.
	box(rb.st("lens"), Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.0465)), Vector3(0.031, 0.031, 0.004))
	box(rb.st("lens"), Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.0415)), Vector3(0.040, 0.022, 0.005))
	var rear_mi := rb.commit(_rear_light, {"lens": _rear_lens_mat})
	rear_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_rear_spot = SpotLight3D.new()
	_rear_spot.name = "TaillightSpot"
	_rear_spot.light_color = Color(1.0, 0.1, 0.06)
	_rear_spot.light_energy = REAR_SPOT_ENERGY
	_rear_spot.spot_range = 5.5
	_rear_spot.spot_attenuation = 1.3
	_rear_spot.spot_angle = 68.0
	_rear_spot.spot_angle_attenuation = 1.6
	_rear_spot.light_volumetric_fog_energy = 0.6
	_rear_spot.shadow_enabled = false
	# Aim straight back (+Z) and slightly down so the red wash hits the road without lighting the rider.
	_rear_spot.transform = Transform3D(Basis(Vector3.UP, PI) * Basis(Vector3.RIGHT, deg_to_rad(-12.0)), Vector3(0.0, 0.0, 0.052))
	_rear_light.add_child(_rear_spot)

	_rear_glow_mat = _light_glow_mat(Color(1.0, 0.08, 0.04), REAR_GLOW_INTENSITY, 1.0, 0.25, 0.012, 1.8)
	var rg := _glow_quad(0.085, _rear_glow_mat)
	rg.position = Vector3(0.0, 0.0, 0.050)
	_rear_light.add_child(rg)


func _light_glow_mat(col: Color, intensity: float, dir_sign: float, side_spread: float, dist_grow: float, max_scale: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = LIGHT_GLOW_SHADER
	m.set_shader_parameter("light_col", col)
	m.set_shader_parameter("intensity", intensity)
	m.set_shader_parameter("dir_sign", dir_sign)
	m.set_shader_parameter("side_spread", side_spread)
	m.set_shader_parameter("dist_grow", dist_grow)
	m.set_shader_parameter("max_scale", max_scale)
	return m


func _glow_quad(size: float, mat: ShaderMaterial) -> MeshInstance3D:
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 1.0
	return mi


func _apply_light_mode() -> void:
	if _front_light == null or _rear_light == null:
		return
	var on := _light_mode != LIGHTS_OFF
	_front_light.visible = on
	_rear_light.visible = on
	if not on:
		return
	match _light_mode:
		LIGHTS_FULL:
			_front_spot.visible = true
			_front_spot.light_energy = 45.0
			_front_spot.spot_range = 95.0
			_front_spot.spot_attenuation = 0.85
			_front_spot.spot_angle = 44.0
			_front_spot.spot_angle_attenuation = 2.8
			_front_spot.light_volumetric_fog_energy = 1.8
			_front_spot.shadow_enabled = _light_shadows
			_front_wide_spot.visible = true
			_front_wide_spot.light_energy = 6.5
			_front_wide_spot.spot_range = 34.0
			_front_wide_spot.spot_attenuation = 1.35
			_front_wide_spot.spot_angle = 70.0
			_front_wide_spot.spot_angle_attenuation = 2.4
			_front_wide_spot.light_volumetric_fog_energy = 0.18
			_front_wide_spot.shadow_enabled = false
			_rear_spot.visible = true
		LIGHTS_REMOTE:
			_front_spot.visible = true
			_front_spot.light_energy = 16.0
			_front_spot.spot_range = 42.0
			_front_spot.spot_attenuation = 1.0
			_front_spot.spot_angle = 36.0
			_front_spot.spot_angle_attenuation = 2.4
			_front_spot.light_volumetric_fog_energy = 0.9
			_front_spot.shadow_enabled = false
			_front_wide_spot.visible = false
			_rear_spot.visible = false
		_:   # LIGHTS_EMISSIVE
			_front_spot.visible = false
			_front_wide_spot.visible = false
			_rear_spot.visible = false
