# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name TurnArrows
extends Node3D
## Semi-transparent 3D directional road arrows shown above an upcoming junction:
## the currently selected path glows warm amber ("where you will go"), while
## alternate choices appear cooler and dimmer ("where you could go"). Also shows
## a small amber warning sign next to an MTB trail branch when on a road bike.

const MAX_ARROWS := 4
const ACTIVE_COL := Color(1.0, 0.78, 0.24, 0.76)
const ALT_COL := Color(0.84, 0.92, 1.0, 0.34)
const WARN_COL := Color(1.0, 0.62, 0.15, 0.88)

var _arrows: Array[MeshInstance3D] = []
var _mats: Array[StandardMaterial3D] = []
var _warns: Array[MeshInstance3D] = []
var _warn_mats: Array[StandardMaterial3D] = []
var _pulse_t := 0.0
var _pop := 0.0
var _last_sel := -1


func _ready() -> void:
	var arrow_mesh := _make_arrow_mesh()
	var warn_mesh := _make_warn_mesh()
	for i in MAX_ARROWS:
		var mi := MeshInstance3D.new()
		mi.mesh = arrow_mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		mat.albedo_color = ALT_COL
		mi.material_override = mat
		add_child(mi)
		_arrows.append(mi)
		_mats.append(mat)

		var wm := MeshInstance3D.new()
		wm.mesh = warn_mesh
		wm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		wm.visible = false
		var wmat := StandardMaterial3D.new()
		wmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		wmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		wmat.cull_mode = BaseMaterial3D.CULL_DISABLED
		wmat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		wmat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
		wmat.albedo_color = WARN_COL
		wm.material_override = wmat
		add_child(wm)
		_warns.append(wm)
		_warn_mats.append(wmat)


## Refreshes arrow placement and colours from `nav` each frame.
func update_from(nav: RideNavigator, world: WorldGen, is_road_bike: bool, dt: float) -> void:
	if nav == null or world == null or not nav.has_choice() or nav.prompt_alpha <= 0.01:
		for i in MAX_ARROWS:
			_arrows[i].visible = false
			_warns[i].visible = false
		_last_sel = -1
		return

	_pulse_t += dt
	if nav.selected_idx != _last_sel:
		_last_sel = nav.selected_idx
		_pop = 1.0
	_pop = maxf(0.0, _pop - dt * 4.0)

	var j := nav.active_junction
	var opts := nav.active_options
	var fade := smoothstep(0.0, 1.0, nav.prompt_alpha)
	var pulse := 0.5 + 0.5 * sin(_pulse_t * 5.0)
	var count := mini(opts.size(), MAX_ARROWS)

	for i in MAX_ARROWS:
		if i >= count:
			_arrows[i].visible = false
			_warns[i].visible = false
			continue
		var b: RideNavigator.Branch = opts[i]
		var selected := i == nav.selected_idx
		var rd := world.roads[b.road]
		var out_s := rd.wrap_s(b.s + b.sign * (7.5 if selected else 7.0))
		var p_base := rd.sample(out_s)
		var p_ahead := rd.sample(rd.wrap_s(out_s + b.sign * 3.5))
		var fwd := (p_ahead - p_base).normalized()
		if fwd.length_squared() < 1e-4:
			fwd = b.dir
		var lift := 0.34 + (0.04 * pulse if selected else 0.0)
		var pos := p_base + Vector3.UP * (WorldGen.ROAD_LIFT + lift) + fwd * (0.35 * pulse if selected else 0.0)
		var sc := (1.16 + 0.12 * _pop) if selected else 0.92
		_arrows[i].global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP).scaled(Vector3.ONE * sc), pos)
		var col := ACTIVE_COL if selected else ALT_COL
		col.a *= fade * (0.92 + 0.08 * pulse if selected else 1.0)
		_mats[i].albedo_color = col
		_arrows[i].visible = true

		# Small floating amber warning triangle above MTB trail branches when on a road bike.
		var show_warn := is_road_bike and b.is_trail
		_warns[i].visible = show_warn
		if show_warn:
			_warns[i].global_position = pos + Vector3.UP * 1.15
			var wc := WARN_COL
			wc.a *= fade * (1.0 if selected else 0.65)
			_warn_mats[i].albedo_color = wc


## Flat double-chevron directional arrow pointing along -Z (in local XZ plane).
static func _make_arrow_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Two bold forward-pointing chevrons + a subtle rear tail bar.
	_add_chevron(st, -0.75, 1.35, 0.85, 0.36)
	_add_chevron(st, 0.55, 1.15, 0.72, 0.30)
	return st.commit()


static func _add_chevron(st: SurfaceTool, z_tip: float, half_w: float, depth: float, thick: float) -> void:
	var tip := Vector3(0.0, 0.0, z_tip)
	var inner := Vector3(0.0, 0.0, z_tip + thick * 1.25)
	var l_out := Vector3(-half_w, 0.0, z_tip + depth)
	var l_in := Vector3(-half_w + thick * 0.75, 0.0, z_tip + depth + thick * 0.45)
	var r_out := Vector3(half_w, 0.0, z_tip + depth)
	var r_in := Vector3(half_w - thick * 0.75, 0.0, z_tip + depth + thick * 0.45)
	# Left wing
	_tri(st, tip, l_out, l_in)
	_tri(st, tip, l_in, inner)
	# Right wing
	_tri(st, tip, inner, r_in)
	_tri(st, tip, r_in, r_out)


## Compact vertical warning triangle (!) facing the camera.
static func _make_warn_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Outer triangle border (hollow look via 3 bars) + exclamation mark inside.
	var top := Vector3(0.0, 0.42, 0.0)
	var bl := Vector3(-0.36, -0.22, 0.0)
	var br := Vector3(0.36, -0.22, 0.0)
	var itop := Vector3(0.0, 0.25, 0.0)
	var ibl := Vector3(-0.21, -0.13, 0.0)
	var ibr := Vector3(0.21, -0.13, 0.0)
	_quad(st, top, bl, ibl, itop)
	_quad(st, bl, br, ibr, ibl)
	_quad(st, br, top, itop, ibr)
	# Exclamation stem + dot.
	_quad(st, Vector3(-0.035, 0.16, 0.0), Vector3(-0.025, -0.01, 0.0), Vector3(0.025, -0.01, 0.0), Vector3(0.035, 0.16, 0.0))
	_quad(st, Vector3(-0.03, -0.05, 0.0), Vector3(-0.03, -0.11, 0.0), Vector3(0.03, -0.11, 0.0), Vector3(0.03, -0.05, 0.0))
	return st.commit()


static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	_tri(st, a, b, c)
	_tri(st, a, c, d)
