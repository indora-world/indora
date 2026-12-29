# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name FinishLine
extends Node3D
## Where a lap ends: a race-gantry finish arch with fluttering pennants,
## illuminated chase lights, breakaway finish tape, chequered road line,
## and a multi-stage celebration (3D foil confetti salvos, spiralling
## streamers, golden cold-spark fountains, cannon smoke, and aerial
## starburst fireworks) when the rider crosses it.

const DEPTH := 2.0          # of the chequered line, metres
const SQUARE := 0.5
const CLEAR := 4.35         # under the banner: clear of every car
const BANNER_H := 1.02
const TAPE_Y := 1.08
const TAPE_APPROACH := 120.0    # metres before the line where the tape is raised on a counted lap

const CONFETTI_SHADER := preload("res://shaders/confetti.gdshader")
const FIREWORK_SHADER := preload("res://shaders/firework.gdshader")
const FLAG_SHADER := preload("res://shaders/finish_flag.gdshader")

# Celebration colour palettes: festive metallic golds + vibrant cycling-race tones.
const PALETTE_FESTIVE: Array[Color] = [
	Color(1.0, 0.80, 0.22),     # champagne gold
	Color(1.0, 0.52, 0.08),     # vibrant amber / Indora accent
	Color(0.98, 0.16, 0.42),    # race crimson / rose
	Color(0.10, 0.72, 1.0),     # electric sky cyan
	Color(0.98, 0.96, 0.90),    # pearl silver-white
	Color(0.45, 0.90, 0.22),    # bright emerald
	Color(0.86, 0.25, 0.98),    # royal violet-magenta
]

const PALETTE_GOLD: Array[Color] = [
	Color(1.0, 0.86, 0.34),     # bright gold
	Color(1.0, 0.72, 0.14),     # rich amber gold
	Color(1.0, 0.96, 0.82),     # champagne shimmer
	Color(0.95, 0.96, 1.0),     # silver foil
	Color(1.0, 0.58, 0.12),     # warm copper gold
]

const FIREWORK_THEMES: Array[Array] = [
	[Color(1.0, 0.82, 0.28), Color(1.0, 0.56, 0.12), Color(1.0, 0.96, 0.82)],   # golden willow
	[Color(1.0, 0.22, 0.45), Color(1.0, 0.78, 0.25), Color(1.0, 0.92, 0.96)],   # crimson & gold
	[Color(0.18, 0.78, 1.0), Color(0.55, 0.94, 1.0), Color(1.0, 0.96, 0.86)],   # sapphire & silver
	[Color(0.92, 0.30, 1.0), Color(1.0, 0.74, 0.22), Color(1.0, 0.88, 0.98)],   # magenta & gold
	[Color(1.0, 0.88, 0.36), Color(1.0, 0.98, 0.90), Color(1.0, 0.65, 0.15)],   # grand gold brocade
]

# Primary confetti emitters (checked by tests/test_route_progress.gd).
var _burst: Array[CPUParticles3D] = []
var _ribbons: Array[CPUParticles3D] = []
var _fountains: Array[CPUParticles3D] = []
var _smoke: Array[CPUParticles3D] = []
var _fw_streaks: Array[CPUParticles3D] = []
var _fw_glitter: Array[CPUParticles3D] = []
var _fw_flashes: Array[CPUParticles3D] = []

var _arch: Node3D
var _arch_fwd := Vector3.FORWARD
var _arch_pos := Vector3.ZERO
var _led_mats: Array[StandardMaterial3D] = []
var _banner_trim_mat: StandardMaterial3D
var _tape_mats: Array[ShaderMaterial] = []
var _tape_nodes: Array[MeshInstance3D] = []
var _arch_light: OmniLight3D
var _fw_light: OmniLight3D

var _quality := 2
var _cheer_active := false
var _cheer_big := false
var _cheer_t := 0.0
var _cheer_dur := 0.0
var _cheer_origin := Vector3.ZERO
var _cheer_fwd := Vector3.FORWARD
var _cheer_right := Vector3.RIGHT
var _cheer_speed := 8.0
var _tape_dir := 1.0
var _tape_ready := false
var _fw_light_t := 0.0
var _fw_light_col := Color(1.0, 0.82, 0.35)
var _scheduled: Array[Dictionary] = []


## Adjusts particle density and dynamic celebration lights for the active preset.
func set_quality(q: int) -> void:
	_quality = clampi(q, 0, 3)
	if _arch_light != null and _quality == 0:
		_arch_light.visible = false
	if _fw_light != null and _quality == 0:
		_fw_light.visible = false


func _quality_scale() -> float:
	return [0.45, 0.70, 0.90, 1.0][_quality]


## Builds the finish line, race gantry arch, and celebration emitters at the
## start of the route's lap, replacing what stood before.
func setup(route: Route) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_burst.clear()
	_ribbons.clear()
	_fountains.clear()
	_smoke.clear()
	_fw_streaks.clear()
	_fw_glitter.clear()
	_fw_flashes.clear()
	_led_mats.clear()
	_tape_mats.clear()
	_tape_nodes.clear()
	_scheduled.clear()
	_cheer_active = false
	_cheer_t = 0.0
	_tape_ready = false
	_fw_light_t = 0.0

	var half := route.half_width_at(0.0)
	# Only the paved part is painted: up to the edge lines, never the gravel shoulders.
	var paved := 3.85 if route.world and route.world.map == "fantasy" else 3.24   # flagstones, asphalt
	_add_line(route, half * paved / WorldGen.ROAD_HALF_W)

	var fr := route.road_frame(0.0)
	_arch_pos = fr[0]
	var fwd: Vector3 = (fr[1] as Vector3).normalized()
	var right: Vector3 = (fr[2] as Vector3).normalized()
	_arch_fwd = Vector3(fwd.x, 0.0, fwd.z).normalized()
	_arch = Node3D.new()
	add_child(_arch)
	_arch.global_transform = Transform3D(Basis(right, Vector3.UP, -fwd).orthonormalized(), _arch_pos)

	var post_x := half + 0.65
	_build_gantry(route, half, post_x)
	_build_tape(post_x)
	_build_particles()
	_build_lights()


## The crossing: a choreographed finish celebration (bigger when the ride's
## target laps are done), placed along the rider's path so it is seen and
## ridden right through.
func cheer(big: bool, rider_at: Vector3, fwd: Vector3, speed: float) -> void:
	var flat := Vector3(fwd.x, 0.0, fwd.z)
	flat = flat.normalized() if flat.length_squared() > 1e-4 else _arch_fwd
	var right := flat.cross(Vector3.UP).normalized()

	_cheer_active = true
	_cheer_big = big
	_cheer_t = 0.0
	_cheer_dur = 6.2 if big else 3.6
	_cheer_origin = rider_at
	_cheer_fwd = flat
	_cheer_right = right
	_cheer_speed = maxf(speed, 4.0)
	_tape_dir = 1.0 if flat.dot(_arch_fwd) >= 0.0 else -1.0
	_scheduled.clear()

	# Snap the finish tape cleanly in the direction of crossing.
	for i in _tape_mats.size():
		_tape_mats[i].set_shader_parameter("snap_progress", 0.0)
		_tape_mats[i].set_shader_parameter("fade_alpha", 1.0)
	for n in _tape_nodes:
		n.visible = true
		n.scale.z = _tape_dir

	# Warm flash on the gantry light (Medium..Ultra).
	if _arch_light != null and _quality >= 1:
		_arch_light.visible = true
		_arch_light.light_energy = 7.5 if big else 4.2

	# Wave 0 (immediate): dual road-side cannons + overhead gold shower + ribbons + fountains + smoke.
	var near_d := 2.4 + _cheer_speed * 0.42
	var mid_d := 5.2 + _cheer_speed * 0.92
	_fire_confetti_pair(0, near_d, 2.75, 1.9, big, false)
	_fire_overhead_shower(2, mid_d, big)
	_fire_ribbon_pair(0, near_d, 2.75, 2.1, big)
	_fire_fountain_pair(0, 1.8 + _cheer_speed * 0.30, 3.05, big)
	_fire_smoke_pair(0, near_d, 2.85, 1.85)

	# Staggered choreography for sustained visual spectacle as the rider rolls through.
	if big:
		var w1_d := 7.8 + _cheer_speed * 1.45
		var w2_d := 12.2 + _cheer_speed * 2.15
		_scheduled.append({t = 0.14, kind = "fw", slot = 0, dist = 20.0 + _cheer_speed * 0.9, side = -6.2, h = 11.5, theme = 0})
		_scheduled.append({t = 0.32, kind = "fountain", slot = 2, dist = 6.0 + _cheer_speed * 0.95, spread = 3.15})
		_scheduled.append({t = 0.42, kind = "confetti", slot = 4, dist = w1_d, spread = 2.85, h = 2.1, gold = false})
		_scheduled.append({t = 0.42, kind = "ribbon", slot = 2, dist = w1_d, spread = 2.85, h = 2.2})
		_scheduled.append({t = 0.42, kind = "smoke", slot = 2, dist = w1_d, spread = 2.95, h = 2.0})
		_scheduled.append({t = 0.46, kind = "fw", slot = 1, dist = 24.0 + _cheer_speed * 1.2, side = 6.5, h = 12.8, theme = 1})
		_scheduled.append({t = 0.82, kind = "fw", slot = 2, dist = 28.0 + _cheer_speed * 1.5, side = -1.2, h = 14.5, theme = 2})
		_scheduled.append({t = 1.05, kind = "confetti", slot = 6, dist = w2_d, spread = 2.9, h = 2.4, gold = true})
		_scheduled.append({t = 1.24, kind = "fw", slot = 3, dist = 32.0 + _cheer_speed * 1.8, side = -7.8, h = 13.0, theme = 3})
		_scheduled.append({t = 1.62, kind = "fw", slot = 4, dist = 35.0 + _cheer_speed * 2.1, side = 5.4, h = 15.0, theme = 4})
	else:
		var w1_d := 6.5 + _cheer_speed * 1.15
		_scheduled.append({t = 0.18, kind = "fw", slot = 0, dist = 21.0 + _cheer_speed * 0.8, side = -5.0, h = 11.0, theme = 0})
		_scheduled.append({t = 0.35, kind = "confetti", slot = 4, dist = w1_d, spread = 2.75, h = 2.0, gold = true})
		_scheduled.append({t = 0.56, kind = "fw", slot = 1, dist = 25.0 + _cheer_speed * 1.1, side = 5.2, h = 12.2, theme = 4})


## Shows the intact finish tape only as the rider approaches on a counted lap.
## Never interrupts an active breakaway celebration animation.
func set_tape_ready(ready: bool) -> void:
	_tape_ready = ready
	if _cheer_active:
		return
	for m in _tape_mats:
		m.set_shader_parameter("snap_progress", 0.0)
		m.set_shader_parameter("fade_alpha", 1.0)
	for n in _tape_nodes:
		n.visible = ready
		n.scale.z = 1.0


func _process(delta: float) -> void:
	# Animate gantry LEDs gently when idle, and enthusiastically during a celebration.
	var now := Time.get_ticks_msec() * 0.001
	var celebrate_k := 0.0
	if _cheer_active:
		_cheer_t += delta
		celebrate_k = 1.0 - smoothstep(_cheer_dur - 1.2, _cheer_dur, _cheer_t)

		# Fire any scheduled celebration waves whose trigger time arrived.
		var i := 0
		while i < _scheduled.size():
			var ev: Dictionary = _scheduled[i]
			if _cheer_t >= float(ev.t):
				_run_scheduled(ev)
				_scheduled.remove_at(i)
			else:
				i += 1

		# Breakaway finish tape animation: whips forward & outward, fades, then resets.
		var snap := clampf(_cheer_t / 1.25, 0.0, 1.0)
		var tape_alpha := 1.0 - smoothstep(0.70, 1.25, _cheer_t)
		for m in _tape_mats:
			m.set_shader_parameter("snap_progress", snap)
			m.set_shader_parameter("fade_alpha", tape_alpha)
		if _cheer_t >= 1.35:
			for n in _tape_nodes:
				n.visible = false

		# Dynamic gantry celebration light fades smoothly with the spark fountains.
		if _arch_light != null and _quality >= 1:
			var peak := 6.5 if _cheer_big else 3.8
			var pulse := 0.82 + 0.18 * sin(_cheer_t * 22.0)
			var env := (1.0 - smoothstep(0.4, 3.2 if _cheer_big else 2.0, _cheer_t)) * pulse
			_arch_light.light_energy = peak * env
			_arch_light.visible = env > 0.02

		if _cheer_t >= _cheer_dur:
			_cheer_active = false
			if _arch_light != null:
				_arch_light.visible = false
			# Reset tape neatly; keep hidden until the rider approaches on a counted lap.
			for m in _tape_mats:
				m.set_shader_parameter("snap_progress", 0.0)
				m.set_shader_parameter("fade_alpha", 1.0)
			for n in _tape_nodes:
				n.visible = _tape_ready
				n.scale.z = 1.0

	# Aerial firework burst light decay.
	if _fw_light != null and _fw_light_t > 0.0:
		_fw_light_t = maxf(_fw_light_t - delta, 0.0)
		if _quality >= 1 and _fw_light_t > 0.0:
			var k := pow(_fw_light_t / 0.55, 1.8)
			_fw_light.visible = true
			_fw_light.light_color = _fw_light_col
			_fw_light.light_energy = 14.0 * k
		else:
			_fw_light.visible = false

	# Update the 4-phase gantry marquee LED chase lights.
	var speed_hz := lerpf(1.6, 11.5 if _cheer_big else 8.0, celebrate_k)
	var base_e := lerpf(1.3, 4.8 if _cheer_big else 3.4, celebrate_k)
	for phase in _led_mats.size():
		var wave := 0.5 + 0.5 * sin(now * speed_hz - float(phase) * PI * 0.5)
		var pulse := pow(wave, 2.2)
		var m := _led_mats[phase]
		m.emission_energy_multiplier = lerpf(0.55, base_e, pulse)
		if celebrate_k > 0.05:
			m.emission = Color(1.0, 0.78, 0.25).lerp(Color(1.0, 0.96, 0.85), pulse)
		else:
			m.emission = Color(1.0, 0.76, 0.28)
	if _banner_trim_mat != null:
		_banner_trim_mat.emission_energy_multiplier = lerpf(0.85, 3.2, celebrate_k * (0.65 + 0.35 * sin(now * 14.0)))


func _run_scheduled(ev: Dictionary) -> void:
	match str(ev.kind):
		"confetti":
			_fire_confetti_pair(int(ev.slot), float(ev.dist), float(ev.spread), float(ev.h), _cheer_big, bool(ev.gold))
		"ribbon":
			_fire_ribbon_pair(int(ev.slot), float(ev.dist), float(ev.spread), float(ev.h), _cheer_big)
		"fountain":
			_fire_fountain_pair(int(ev.slot), float(ev.dist), float(ev.spread), _cheer_big)
		"smoke":
			_fire_smoke_pair(int(ev.slot), float(ev.dist), float(ev.spread), float(ev.h))
		"fw":
			_fire_firework(int(ev.slot), float(ev.dist), float(ev.side), float(ev.h), int(ev.theme))


func _fire_confetti_pair(slot: int, dist: float, spread_x: float, height: float, big: bool, gold_only: bool) -> void:
	var q := _quality_scale()
	var base_n := (220 if big else 110) if slot < 2 else (190 if big else 90)
	var count := maxi(24, roundi(float(base_n) * q))
	var ahead := _cheer_origin + _cheer_fwd * dist
	for k in 2:
		if slot + k >= _burst.size():
			continue
		var p := _burst[slot + k]
		var side := -1.0 if k == 0 else 1.0
		p.global_position = ahead + _cheer_right * (side * spread_x) + Vector3.UP * height
		p.direction = (-_cheer_right * side * 0.56 + Vector3.UP * 0.88 + _cheer_fwd * 0.24).normalized()
		p.initial_velocity_min = 4.6 if big else 3.8
		p.initial_velocity_max = 10.4 if big else 7.6
		Emitters.set_amount(p, count)
		p.lifetime = 4.8 if big else 3.3
		p.explosiveness = 0.78 if slot == 0 else 0.86
		p.color_initial_ramp = _palette_gradient(PALETTE_GOLD if gold_only else PALETTE_FESTIVE)
		p.restart()


func _fire_overhead_shower(slot: int, dist: float, big: bool) -> void:
	var q := _quality_scale()
	var count := maxi(24, roundi(float(240 if big else 110) * q))
	var ahead := _cheer_origin + _cheer_fwd * dist
	for k in 2:
		if slot + k >= _burst.size():
			continue
		var p := _burst[slot + k]
		var side := -1.0 if k == 0 else 1.0
		p.global_position = ahead + _cheer_right * (side * 1.4) + Vector3.UP * 4.8
		p.direction = (_cheer_fwd * 0.25 + Vector3.UP * 0.55 - _cheer_right * side * 0.15).normalized()
		p.initial_velocity_min = 1.6
		p.initial_velocity_max = 4.8 if big else 3.6
		Emitters.set_amount(p, count)
		p.lifetime = 5.0 if big else 3.5
		p.explosiveness = 0.55
		p.color_initial_ramp = _palette_gradient(PALETTE_GOLD if k == 1 else PALETTE_FESTIVE)
		p.restart()


func _fire_ribbon_pair(slot: int, dist: float, spread_x: float, height: float, big: bool) -> void:
	var q := _quality_scale()
	var count := maxi(10, roundi(float(46 if big else 24) * q))
	var ahead := _cheer_origin + _cheer_fwd * dist
	for k in 2:
		if slot + k >= _ribbons.size():
			continue
		var p := _ribbons[slot + k]
		var side := -1.0 if k == 0 else 1.0
		p.global_position = ahead + _cheer_right * (side * spread_x) + Vector3.UP * height
		p.direction = (-_cheer_right * side * 0.52 + Vector3.UP * 0.92 + _cheer_fwd * 0.28).normalized()
		p.initial_velocity_min = 5.4
		p.initial_velocity_max = 10.8 if big else 8.4
		Emitters.set_amount(p, count)
		p.lifetime = 4.6 if big else 3.2
		p.restart()


func _fire_fountain_pair(slot: int, dist: float, spread_x: float, big: bool) -> void:
	var q := _quality_scale()
	var count := maxi(40, roundi(float(180 if big else 110) * q))
	var ahead := _cheer_origin + _cheer_fwd * dist
	for k in 2:
		if slot + k >= _fountains.size():
			continue
		var p := _fountains[slot + k]
		var side := -1.0 if k == 0 else 1.0
		p.global_position = ahead + _cheer_right * (side * spread_x) + Vector3.UP * 0.25
		p.direction = (-_cheer_right * side * 0.14 + Vector3.UP * 0.99).normalized()
		p.initial_velocity_min = 6.2
		p.initial_velocity_max = 11.2 if big else 9.0
		Emitters.set_amount(p, count)
		p.lifetime = 1.65 if big else 1.25
		p.restart()


func _fire_smoke_pair(slot: int, dist: float, spread_x: float, height: float) -> void:
	var q := _quality_scale()
	var count := maxi(8, roundi(18.0 * q))
	var ahead := _cheer_origin + _cheer_fwd * dist
	for k in 2:
		if slot + k >= _smoke.size():
			continue
		var p := _smoke[slot + k]
		var side := -1.0 if k == 0 else 1.0
		p.global_position = ahead + _cheer_right * (side * spread_x) + Vector3.UP * height
		p.direction = (-_cheer_right * side * 0.55 + Vector3.UP * 0.85 + _cheer_fwd * 0.2).normalized()
		Emitters.set_amount(p, count)
		p.restart()


func _fire_firework(slot: int, dist: float, side_off: float, height: float, theme_idx: int) -> void:
	if slot >= _fw_streaks.size():
		return
	var q := _quality_scale()
	var pos := _cheer_origin + _cheer_fwd * dist + _cheer_right * side_off + Vector3.UP * height
	var theme: Array = FIREWORK_THEMES[theme_idx % FIREWORK_THEMES.size()]
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	ramp.colors = PackedColorArray([theme[0] as Color, theme[1] as Color, theme[2] as Color])

	var st := _fw_streaks[slot]
	st.global_position = pos
	Emitters.set_amount(st, maxi(36, roundi(float(125 if _cheer_big else 78) * q)))
	st.initial_velocity_min = 6.0
	st.initial_velocity_max = 13.5 if _cheer_big else 10.5
	st.color_initial_ramp = ramp
	st.restart()

	var gl := _fw_glitter[slot]
	gl.global_position = pos
	Emitters.set_amount(gl, maxi(18, roundi(float(55 if _cheer_big else 34) * q)))
	gl.initial_velocity_min = 2.8
	gl.initial_velocity_max = 8.2 if _cheer_big else 6.4
	gl.color_initial_ramp = ramp
	gl.restart()

	var fl := _fw_flashes[slot]
	fl.global_position = pos
	fl.color_initial_ramp = ramp
	fl.restart()

	if _fw_light != null and _quality >= 1:
		_fw_light.global_position = pos
		_fw_light_col = theme[0] as Color
		_fw_light_t = 0.55


# --- Gantry & arch architecture ------------------------------------------------------

func _build_gantry(route: Route, half: float, post_x: float) -> void:
	var metal := _material(Color(0.14, 0.16, 0.20), 0.36, 0.78)
	var steel := _material(Color(0.26, 0.29, 0.34), 0.32, 0.82)
	var plinth_mat := _material(Color(0.22, 0.23, 0.25), 0.82, 0.12)
	var gold_mat := _material(Color(0.95, 0.72, 0.20), 0.26, 0.85)
	_banner_trim_mat = _material(Ui.ACCENT, 0.3, 0.35)
	_banner_trim_mat.emission_enabled = true
	_banner_trim_mat.emission = Ui.ACCENT
	_banner_trim_mat.emission_energy_multiplier = 0.85

	var y := CLEAR + BANNER_H * 0.5
	var top_y := CLEAR + BANNER_H + 0.14
	var chord_z := 0.17

	# Twin lattice truss towers with grounded plinth bases, cross-braces, cannons and flags.
	for side: float in [-1.0, 1.0]:
		var foot := route.road_point(0.0, side * half).y - _arch_pos.y
		var base_y := foot - 0.35
		var tower_h := top_y - base_y + 0.22
		var x := side * post_x

		# Grounded plinth pedestal.
		var plinth := BoxMesh.new()
		plinth.size = Vector3(0.56, 0.58, 0.68)
		_add_mesh(_arch, plinth, plinth_mat, Vector3(x, foot + 0.02, 0.0))
		var plinth_cap := BoxMesh.new()
		plinth_cap.size = Vector3(0.60, 0.07, 0.72)
		_add_mesh(_arch, plinth_cap, gold_mat, Vector3(x, foot + 0.33, 0.0))

		# Fore and aft vertical truss chords.
		for cz: float in [-chord_z, chord_z]:
			var chord := CylinderMesh.new()
			chord.top_radius = 0.055
			chord.bottom_radius = 0.062
			chord.height = tower_h
			_add_mesh(_arch, chord, metal, Vector3(x, base_y + tower_h * 0.5, cz))

		# Horizontal rungs and diagonal truss cross-braces.
		var bays := 6
		var bay_h := (top_y - (foot + 0.36)) / float(bays)
		for b in bays:
			var y0 := foot + 0.36 + float(b) * bay_h
			var y1 := y0 + bay_h
			var rung := CylinderMesh.new()
			rung.top_radius = 0.024
			rung.bottom_radius = 0.024
			rung.height = chord_z * 2.0
			var r_mi := _add_mesh(_arch, rung, steel, Vector3(x, y1, 0.0))
			r_mi.rotation.x = PI * 0.5

			var p0 := Vector3(x, y0, -chord_z if b % 2 == 0 else chord_z)
			var p1 := Vector3(x, y1, chord_z if b % 2 == 0 else -chord_z)
			_add_strut(_arch, p0, p1, 0.020, steel)

		# Tower top cap, gold finial orb, and fluttering race pennant.
		var cap := BoxMesh.new()
		cap.size = Vector3(0.28, 0.12, chord_z * 2.0 + 0.16)
		_add_mesh(_arch, cap, metal, Vector3(x, top_y + 0.24, 0.0))
		var pole := CylinderMesh.new()
		pole.top_radius = 0.022
		pole.bottom_radius = 0.028
		pole.height = 1.35
		_add_mesh(_arch, pole, steel, Vector3(x, top_y + 0.92, 0.0))
		var finial := SphereMesh.new()
		finial.radius = 0.085
		finial.height = 0.17
		_add_mesh(_arch, finial, gold_mat, Vector3(x, top_y + 1.62, 0.0))
		_add_pennant(_arch, Vector3(x, top_y + 1.28, 0.0), side, 1.05, 0.44, side * 1.3)

		# Confetti cannon / sparkler mortar barrels mounted at lower & upper gantry corners.
		_add_cannon(_arch, Vector3(x - side * 0.24, foot + 0.52, 0.0), Vector3(-side * 0.35, 1.0, 0.0).normalized(), metal, gold_mat)
		_add_cannon(_arch, Vector3(x - side * 0.18, CLEAR - 0.08, 0.0), Vector3(-side * 0.62, 0.82, 0.0).normalized(), metal, gold_mat)

		# Flanking podium feather sail flag just outside each tower.
		var fx := side * (post_x + 0.88)
		var f_foot := route.road_point(0.0, side * (half + 1.4)).y - _arch_pos.y
		var f_base := CylinderMesh.new()
		f_base.top_radius = 0.18
		f_base.bottom_radius = 0.22
		f_base.height = 0.14
		_add_mesh(_arch, f_base, plinth_mat, Vector3(fx, f_foot + 0.05, 0.0))
		var f_pole := CylinderMesh.new()
		f_pole.top_radius = 0.020
		f_pole.bottom_radius = 0.032
		f_pole.height = 3.75
		_add_mesh(_arch, f_pole, steel, Vector3(fx, f_foot + 1.88, 0.0))
		_add_feather_flag(_arch, Vector3(fx, f_foot + 0.95, 0.0), side, 0.62, 2.75, side * 2.1 + 0.7)

	# Overhead span truss chords framing the banner.
	var span := post_x * 2.0 + 0.16
	for cy: float in [CLEAR - 0.06, CLEAR + BANNER_H + 0.08]:
		for cz: float in [-chord_z, chord_z]:
			var beam := CylinderMesh.new()
			beam.top_radius = 0.044
			beam.bottom_radius = 0.044
			beam.height = span
			var mi := _add_mesh(_arch, beam, metal, Vector3(0.0, cy, cz))
			mi.rotation.z = PI * 0.5

	# Main overhead race banner + glowing gold accent trim strips.
	var banner := BoxMesh.new()
	banner.size = Vector3(post_x * 2.0 - 0.08, BANNER_H, 0.14)
	_add_mesh(_arch, banner, _material(Color(0.08, 0.10, 0.15), 0.58, 0.15), Vector3(0.0, y, 0.0))

	for row: float in [-1.0, 1.0]:
		var trim := BoxMesh.new()
		trim.size = Vector3(post_x * 2.0, 0.045, 0.17)
		_add_mesh(_arch, trim, _banner_trim_mat, Vector3(0.0, y + row * (BANNER_H * 0.5 - 0.155), 0.0))

	# Chequered racing bands above and below the banner lettering.
	var cells := int(post_x * 2.0 / 0.24)
	var cell := post_x * 2.0 / float(cells)
	var white_tile := _material(Color(0.84, 0.84, 0.82), 0.72)
	var black_tile := _material(Color(0.04, 0.04, 0.05), 0.75)
	for row: float in [-1.0, 1.0]:
		for i in cells:
			var tile := BoxMesh.new()
			tile.size = Vector3(cell, 0.135, 0.16)
			var white := (i + int(row > 0.0)) % 2 == 0
			_add_mesh(_arch, tile, white_tile if white else black_tile,
				Vector3(-post_x + cell * (float(i) + 0.5), y + row * (BANNER_H * 0.5 - 0.068), 0.0))

	# Illuminated chase LED bulbs along top and bottom rim (4 animated chase phases).
	for p_idx in 4:
		var lm := StandardMaterial3D.new()
		lm.albedo_color = Color(1.0, 0.92, 0.70)
		lm.roughness = 0.2
		lm.emission_enabled = true
		lm.emission = Color(1.0, 0.78, 0.28)
		lm.emission_energy_multiplier = 1.2
		_led_mats.append(lm)
	var bulb_mesh := SphereMesh.new()
	bulb_mesh.radius = 0.042
	bulb_mesh.height = 0.084
	bulb_mesh.radial_segments = 8
	bulb_mesh.rings = 4
	var bulb_count := 18
	for row: float in [-1.0, 1.0]:
		var by := CLEAR + BANNER_H + 0.08 if row > 0.0 else CLEAR - 0.06
		for bi in bulb_count:
			var frac := (float(bi) + 0.5) / float(bulb_count)
			var bx := lerpf(-post_x + 0.25, post_x - 0.25, frac)
			var mat := _led_mats[(bi + (0 if row > 0.0 else 2)) % 4]
			for face: float in [-1.0, 1.0]:
				var bmi := _add_mesh(_arch, bulb_mesh, mat, Vector3(bx, by, face * (chord_z + 0.03)))
				bmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# Bold FINISH lettering readable from both directions, subtly luminous at night.
	for face: float in [1.0, -1.0]:
		var words := Label3D.new()
		words.text = tr("FINISH_BANNER")
		words.font = Ui.font(700)
		words.font_size = 136
		words.pixel_size = 0.0038 if half > 2.0 else 0.0028
		words.outline_size = 10
		words.outline_modulate = Color(0.05, 0.06, 0.10)
		words.modulate = Ui.ACCENT
		words.shaded = false
		words.position = Vector3(0.0, y, 0.085 * face)
		words.rotation.y = 0.0 if face > 0.0 else PI
		_arch.add_child(words)


func _build_tape(post_x: float) -> void:
	# Breakaway satin finish tape split into left & right halves anchored at the towers.
	# Both halves share consistent front-facing winding so there is zero seam before snapping.
	var half_span := post_x - 0.10
	for k in 2:
		var side := -1.0 if k == 0 else 1.0
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var segs := 14
		var h := 0.13
		for i in segs:
			var u0 := float(i) / float(segs)
			var u1 := float(i + 1) / float(segs)
			var x0 := side * half_span * (1.0 - u0)
			var x1 := side * half_span * (1.0 - u1)
			var lx := minf(x0, x1)
			var rx := maxf(x0, x1)
			var lu := u0 if x0 <= x1 else u1
			var ru := u1 if x0 <= x1 else u0
			var pts := [
				Vector3(lx, -h * 0.5, 0.0), Vector3(rx, -h * 0.5, 0.0),
				Vector3(rx, h * 0.5, 0.0), Vector3(lx, h * 0.5, 0.0),
			]
			var uvs := [Vector2(lu, 0.0), Vector2(ru, 0.0), Vector2(ru, 1.0), Vector2(lu, 1.0)]
			for idx: int in [0, 1, 2, 0, 2, 3]:
				st.set_uv(uvs[idx])
				st.set_normal(Vector3(0.0, 0.0, 1.0))
				st.add_vertex(pts[idx])
		var sm := ShaderMaterial.new()
		sm.shader = FLAG_SHADER
		sm.set_shader_parameter("base_color", Ui.ACCENT)
		sm.set_shader_parameter("stripe_color", Color(0.98, 0.97, 0.94))
		sm.set_shader_parameter("is_tape", true)
		sm.set_shader_parameter("tape_side", side)
		sm.set_shader_parameter("snap_progress", 0.0)
		sm.set_shader_parameter("fade_alpha", 1.0)
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.material_override = sm
		mi.position = Vector3(0.0, TAPE_Y, 0.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.extra_cull_margin = 4.0
		mi.visible = false
		_arch.add_child(mi)
		_tape_mats.append(sm)
		_tape_nodes.append(mi)


func _build_particles() -> void:
	# 8 confetti emitters: 0..1 Wave 0 cannons, 2..3 overhead showers, 4..5 Wave 1 cannons, 6..7 Wave 2 gold finale.
	var confetti_mat := ShaderMaterial.new()
	confetti_mat.shader = CONFETTI_SHADER
	confetti_mat.set_shader_parameter("ribbon_mode", false)
	confetti_mat.set_shader_parameter("foil_chance", 0.42)
	confetti_mat.set_shader_parameter("glint_strength", 3.4)
	confetti_mat.set_shader_parameter("wind_flutter", 0.24)
	var confetti_mesh := QuadMesh.new()
	confetti_mesh.size = Vector2(0.095, 0.135)
	confetti_mesh.subdivide_width = 1
	confetti_mesh.subdivide_depth = 1
	confetti_mesh.material = confetti_mat

	for i in 8:
		var shower := (i == 2 or i == 3)
		var p := _make_confetti_emitter(confetti_mesh, shower)
		add_child(p)
		_burst.append(p)

	# 4 spiralling satin ribbon/streamer emitters (Wave 0 and Wave 1 pairs).
	var ribbon_mat := ShaderMaterial.new()
	ribbon_mat.shader = CONFETTI_SHADER
	ribbon_mat.set_shader_parameter("ribbon_mode", true)
	ribbon_mat.set_shader_parameter("foil_chance", 0.9)
	ribbon_mat.set_shader_parameter("glint_strength", 3.0)
	ribbon_mat.set_shader_parameter("wind_flutter", 0.30)
	var ribbon_mesh := QuadMesh.new()
	ribbon_mesh.size = Vector2(0.056, 0.96)
	ribbon_mesh.subdivide_width = 1
	ribbon_mesh.subdivide_depth = 12
	ribbon_mesh.material = ribbon_mat

	for i in 4:
		var rp := _make_ribbon_emitter(ribbon_mesh)
		add_child(rp)
		_ribbons.append(rp)

	# 4 golden cold-spark fountain ("sparkular") emitters.
	var spark_mat := ShaderMaterial.new()
	spark_mat.shader = FIREWORK_SHADER
	spark_mat.set_shader_parameter("streak_mode", true)
	spark_mat.set_shader_parameter("day_intensity", 3.3)
	spark_mat.set_shader_parameter("night_intensity", 2.4)
	spark_mat.set_shader_parameter("twinkle", 0.42)
	var spark_mesh := _crossed_streak_mesh(0.048, 0.36)
	spark_mesh.surface_set_material(0, spark_mat)

	for i in 4:
		var fp := _make_fountain_emitter(spark_mesh)
		add_child(fp)
		_fountains.append(fp)

	# 4 cannon smoke puff emitters (soft additive/alpha clouds at launch).
	for i in 4:
		var sp := _make_smoke_emitter()
		add_child(sp)
		_smoke.append(sp)

	# 5 aerial firework shell slots (streaks + twinkling glitter + core bloom flash).
	var fw_streak_mat := ShaderMaterial.new()
	fw_streak_mat.shader = FIREWORK_SHADER
	fw_streak_mat.set_shader_parameter("streak_mode", true)
	fw_streak_mat.set_shader_parameter("day_intensity", 5.2)
	fw_streak_mat.set_shader_parameter("night_intensity", 3.6)
	fw_streak_mat.set_shader_parameter("twinkle", 0.25)
	var fw_streak_mesh := _crossed_streak_mesh(0.13, 1.45)
	fw_streak_mesh.surface_set_material(0, fw_streak_mat)

	var fw_star_mat := ShaderMaterial.new()
	fw_star_mat.shader = FIREWORK_SHADER
	fw_star_mat.set_shader_parameter("streak_mode", false)
	fw_star_mat.set_shader_parameter("day_intensity", 4.8)
	fw_star_mat.set_shader_parameter("night_intensity", 3.4)
	fw_star_mat.set_shader_parameter("twinkle", 0.55)
	var fw_star_mesh := QuadMesh.new()
	fw_star_mesh.size = Vector2(0.46, 0.46)
	fw_star_mesh.material = fw_star_mat

	var fw_flash_mat := ShaderMaterial.new()
	fw_flash_mat.shader = FIREWORK_SHADER
	fw_flash_mat.set_shader_parameter("streak_mode", false)
	fw_flash_mat.set_shader_parameter("day_intensity", 5.5)
	fw_flash_mat.set_shader_parameter("night_intensity", 4.0)
	fw_flash_mat.set_shader_parameter("twinkle", 0.0)
	var fw_flash_mesh := QuadMesh.new()
	fw_flash_mesh.size = Vector2(5.2, 5.2)
	fw_flash_mesh.material = fw_flash_mat

	for i in 5:
		var fs := _make_fw_streak_emitter(fw_streak_mesh)
		add_child(fs)
		_fw_streaks.append(fs)
		var fg := _make_fw_glitter_emitter(fw_star_mesh)
		add_child(fg)
		_fw_glitter.append(fg)
		var ff := _make_fw_flash_emitter(fw_flash_mesh)
		add_child(ff)
		_fw_flashes.append(ff)


func _build_lights() -> void:
	_arch_light = OmniLight3D.new()
	_arch_light.light_color = Color(1.0, 0.80, 0.36)
	_arch_light.omni_range = 18.0
	_arch_light.omni_attenuation = 1.6
	_arch_light.shadow_enabled = false
	_arch_light.visible = false
	_arch_light.position = Vector3(0.0, CLEAR - 0.3, 0.0)
	_arch.add_child(_arch_light)

	_fw_light = OmniLight3D.new()
	_fw_light.light_color = Color(1.0, 0.82, 0.35)
	_fw_light.omni_range = 38.0
	_fw_light.omni_attenuation = 1.4
	_fw_light.shadow_enabled = false
	_fw_light.visible = false
	add_child(_fw_light)


## Black and white squares lying on the road, following its camber, framed by
## crisp painted border lines.
func _add_line(route: Route, half: float) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var across := int(ceil(half * 2.0 / SQUARE))
	var w := half * 2.0 / float(across)
	var rows := int(DEPTH / SQUARE)
	var white := Color(0.4, 0.4, 0.38)     # vertex colours are linear
	var black := Color(0.012, 0.012, 0.014)
	for r in rows:
		var s0 := -DEPTH * 0.5 + float(r) * SQUARE
		for i in across:
			var x0 := -half + float(i) * w
			var col := white if (r + i) % 2 == 0 else black
			_emit_road_quad(st, route, s0, s0 + SQUARE, x0, x0 + w, col)
	# Thin fore and aft painted border lines framing the chequered strip.
	var border := 0.11
	for end_s: float in [-DEPTH * 0.5 - border, DEPTH * 0.5]:
		for i in across:
			var x0 := -half + float(i) * w
			_emit_road_quad(st, route, end_s, end_s + border, x0, x0 + w, white)
	var line := MeshInstance3D.new()
	line.mesh = st.commit()
	line.material_override = _paint_material()
	line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(line)


## Worn road paint: thinner on the grain of the asphalt and chipped here and there,
## so the road shows through and the line lies on it, not over it.
static func _paint_material() -> StandardMaterial3D:
	var m := _material(Color.WHITE, 0.85)
	m.vertex_color_use_as_albedo = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.render_priority = -1       # under the other see-through things
	var chips := FastNoiseLite.new()
	chips.seed = 7
	chips.frequency = 0.05
	var grain := FastNoiseLite.new()
	grain.seed = 8
	grain.frequency = 0.45
	var c := chips.get_seamless_image(256, 256)
	var g := grain.get_seamless_image(256, 256)
	var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	for y in 256:
		for x in 256:
			var stone := g.get_pixel(x, y).r
			var shade := 0.8 + 0.4 * stone
			var cover := 0.93 - 0.5 * smoothstep(0.62, 0.8, stone) - 0.6 * smoothstep(0.66, 0.78, c.get_pixel(x, y).r)
			img.set_pixel(x, y, Color(shade, shade, shade, clampf(cover, 0.0, 1.0)))
	img.generate_mipmaps()
	m.albedo_texture = ImageTexture.create_from_image(img)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE * 0.4       # the pattern repeats every 2.5 m
	return m


static func _emit_road_quad(st: SurfaceTool, route: Route, s0: float, s1: float, x0: float, x1: float, col: Color) -> void:
	var quad: Array[Vector3] = [
		route.road_point(s0, x0), route.road_point(s0, x1),
		route.road_point(s1, x1), route.road_point(s1, x0),
	]
	for k: int in [0, 3, 1, 1, 3, 2]:
		st.set_color(col)
		st.set_normal(Vector3.UP)
		st.add_vertex(quad[k] + Vector3.UP * 0.012)


# --- Gantry mesh helpers -------------------------------------------------------------

static func _material(col: Color, rough: float, metallic := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metallic
	return m


static func _add_mesh(parent: Node3D, mesh: Mesh, mat: Material, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = at
	parent.add_child(mi)
	return mi


static func _add_strut(parent: Node3D, a: Vector3, b: Vector3, radius: float, mat: Material) -> void:
	var diff := b - a
	var len_d := diff.length()
	if len_d < 1e-4:
		return
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = len_d
	var mi := MeshInstance3D.new()
	mi.mesh = cyl
	mi.material_override = mat
	mi.transform = Transform3D(Basis(Quaternion(Vector3.UP, diff / len_d)), (a + b) * 0.5)
	parent.add_child(mi)


static func _add_cannon(parent: Node3D, at: Vector3, aim_dir: Vector3, metal: Material, gold: Material) -> void:
	var n := Node3D.new()
	n.transform = Transform3D(Basis(Quaternion(Vector3.UP, aim_dir)), at)
	parent.add_child(n)
	var barrel := CylinderMesh.new()
	barrel.top_radius = 0.062
	barrel.bottom_radius = 0.052
	barrel.height = 0.42
	_add_mesh(n, barrel, metal, Vector3(0.0, 0.14, 0.0))
	var collar := CylinderMesh.new()
	collar.top_radius = 0.072
	collar.bottom_radius = 0.072
	collar.height = 0.055
	_add_mesh(n, collar, gold, Vector3(0.0, 0.31, 0.0))


static func _add_pennant(parent: Node3D, at: Vector3, side: float, length: float, height: float, phase: float) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs := 8
	for i in segs:
		var u0 := float(i) / float(segs)
		var u1 := float(i + 1) / float(segs)
		var x0 := side * u0 * length
		var x1 := side * u1 * length
		var h0 := height * 0.5 * (1.0 - 0.72 * u0)
		var h1 := height * 0.5 * (1.0 - 0.72 * u1)
		var pts := [
			Vector3(x0, -h0, 0.0), Vector3(x1, -h1, 0.0),
			Vector3(x1, h1, 0.0), Vector3(x0, h0, 0.0),
		]
		var uvs := [Vector2(u0, 0.0), Vector2(u1, 0.0), Vector2(u1, 1.0), Vector2(u0, 1.0)]
		for idx: int in [0, 1, 2, 0, 2, 3]:
			st.set_uv(uvs[idx])
			st.set_normal(Vector3(0.0, 0.0, 1.0))
			st.add_vertex(pts[idx])
	var sm := ShaderMaterial.new()
	sm.shader = FLAG_SHADER
	sm.set_shader_parameter("base_color", Ui.ACCENT)
	sm.set_shader_parameter("stripe_color", Color(0.98, 0.97, 0.94))
	sm.set_shader_parameter("phase_offset", phase)
	sm.set_shader_parameter("wind_amp", 0.08 + 0.04 * clampf(length, 0.5, 1.5))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = sm
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


static func _add_feather_flag(parent: Node3D, at: Vector3, side: float, width: float, height: float, phase: float) -> void:
	# Sleek curved cycling-race feather/sail banner rising along the flanking pole.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rows := 10
	var cols := 5
	for r in rows:
		var v0 := float(r) / float(rows)
		var v1 := float(r + 1) / float(rows)
		# Curved sail profile: tapers smoothly at bottom and rounds gracefully at the top.
		var w0 := width * sin(pow(v0, 0.65) * PI) * (0.35 + 0.65 * smoothstep(0.0, 0.25, v0))
		var w1 := width * sin(pow(v1, 0.65) * PI) * (0.35 + 0.65 * smoothstep(0.0, 0.25, v1))
		var y0 := v0 * height
		var y1 := v1 * height
		for c in cols:
			var u0 := float(c) / float(cols)
			var u1 := float(c + 1) / float(cols)
			var pts := [
				Vector3(side * u0 * w0, y0, 0.0), Vector3(side * u1 * w0, y0, 0.0),
				Vector3(side * u1 * w1, y1, 0.0), Vector3(side * u0 * w1, y1, 0.0),
			]
			var uvs := [Vector2(u0, v0), Vector2(u1, v0), Vector2(u1, v1), Vector2(u0, v1)]
			for idx: int in [0, 1, 2, 0, 2, 3]:
				st.set_uv(uvs[idx])
				st.set_normal(Vector3(0.0, 0.0, 1.0))
				st.add_vertex(pts[idx])
	var sm := ShaderMaterial.new()
	sm.shader = FLAG_SHADER
	sm.set_shader_parameter("base_color", Color(0.11, 0.14, 0.20))
	sm.set_shader_parameter("stripe_color", Ui.ACCENT)
	sm.set_shader_parameter("phase_offset", phase)
	sm.set_shader_parameter("wind_amp", 0.09)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = sm
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)


# --- Particle emitter builders -------------------------------------------------------

static func _palette_gradient(colors: Array[Color]) -> Gradient:
	var g := Gradient.new()
	var offs := PackedFloat32Array()
	var cols := PackedColorArray()
	var n := colors.size()
	for i in n:
		offs.append(float(i) / float(maxi(n - 1, 1)))
		cols.append(colors[i])
	g.offsets = offs
	g.colors = cols
	return g


static func _fade_ramp(fade_in: float, fade_out_start: float) -> Gradient:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, fade_in, fade_out_start, 1.0])
	g.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	return g


static func _crossed_streak_mesh(width: float, length: float) -> ArrayMesh:
	# Two perpendicular quads crossing along Y so velocity-aligned streaks stay crisp from any angle.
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


static func _make_confetti_emitter(mesh: Mesh, shower: bool) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	Emitters.set_amount(p, 160)
	p.lifetime = 4.2
	p.explosiveness = 0.55 if shower else 0.80
	p.randomness = 0.35
	p.spread = 72.0 if shower else 46.0
	p.direction = Vector3(0.0, 1.0, 0.0)
	p.initial_velocity_min = 2.0 if shower else 5.0
	p.initial_velocity_max = 5.4 if shower else 11.2
	p.gravity = Vector3(0.0, -2.15, 0.0)
	p.damping_min = 1.15
	p.damping_max = 2.25
	p.scale_amount_min = 0.78
	p.scale_amount_max = 1.48
	if shower:
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
		p.emission_box_extents = Vector3(4.8, 1.2, 4.2)
	else:
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		p.emission_sphere_radius = 0.25
	p.mesh = mesh
	p.color_initial_ramp = _palette_gradient(PALETTE_FESTIVE)
	p.color_ramp = _fade_ramp(0.03, 0.78)
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.extra_cull_margin = 16.0
	return p


static func _make_ribbon_emitter(mesh: Mesh) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	Emitters.set_amount(p, 36)
	p.lifetime = 4.2
	p.explosiveness = 0.88
	p.randomness = 0.28
	p.spread = 40.0
	p.direction = Vector3(0.0, 1.0, 0.0)
	p.initial_velocity_min = 5.6
	p.initial_velocity_max = 11.4
	p.gravity = Vector3(0.0, -2.25, 0.0)
	p.damping_min = 1.1
	p.damping_max = 2.1
	p.scale_amount_min = 0.85
	p.scale_amount_max = 1.35
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.20
	p.mesh = mesh
	p.color_initial_ramp = _palette_gradient(PALETTE_FESTIVE)
	p.color_ramp = _fade_ramp(0.04, 0.76)
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.extra_cull_margin = 16.0
	return p


static func _make_fountain_emitter(mesh: Mesh) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	Emitters.set_amount(p, 160)
	p.lifetime = 1.55
	p.explosiveness = 0.14
	p.randomness = 0.35
	p.spread = 11.5
	p.direction = Vector3(0.0, 1.0, 0.0)
	p.initial_velocity_min = 6.2
	p.initial_velocity_max = 11.0
	p.gravity = Vector3(0.0, -9.8, 0.0)
	p.damping_min = 0.8
	p.damping_max = 1.8
	p.particle_flag_align_y = true
	p.scale_amount_min = 0.75
	p.scale_amount_max = 1.45
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	p.emission_sphere_radius = 0.12
	p.mesh = mesh
	var cols := Gradient.new()
	cols.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	cols.colors = PackedColorArray([Color(1.0, 0.96, 0.82), Color(1.0, 0.76, 0.24), Color(1.0, 0.52, 0.10)])
	p.color_initial_ramp = cols
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.08, 0.62, 1.0])
	fade.colors = PackedColorArray([Color(1.0, 0.98, 0.92, 0.0), Color(1.0, 0.94, 0.76, 1.0), Color(1.0, 0.62, 0.18, 0.85), Color(1.0, 0.32, 0.06, 0.0)])
	p.color_ramp = fade
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.extra_cull_margin = 12.0
	return p


static func _make_smoke_emitter() -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	Emitters.set_amount(p, 16)
	p.lifetime = 0.82
	p.explosiveness = 0.94
	p.randomness = 0.3
	p.spread = 26.0
	p.initial_velocity_min = 1.8
	p.initial_velocity_max = 4.8
	p.gravity = Vector3(0.0, 0.9, 0.0)
	p.damping_min = 3.2
	p.damping_max = 5.2
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.4))
	curve.add_point(Vector2(0.35, 1.25))
	curve.add_point(Vector2(1.0, 2.2))
	p.scale_amount_curve = curve
	var sm := ShaderMaterial.new()
	sm.shader = FIREWORK_SHADER
	sm.set_shader_parameter("streak_mode", false)
	sm.set_shader_parameter("day_intensity", 0.55)
	sm.set_shader_parameter("night_intensity", 0.45)
	sm.set_shader_parameter("twinkle", 0.0)
	var q := QuadMesh.new()
	q.size = Vector2(0.95, 0.95)
	q.material = sm
	p.mesh = q
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.12, 0.55, 1.0])
	fade.colors = PackedColorArray([Color(1.0, 0.95, 0.86, 0.0), Color(1.0, 0.96, 0.90, 0.72), Color(0.96, 0.94, 0.90, 0.28), Color(0.92, 0.92, 0.92, 0.0)])
	p.color_ramp = fade
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.extra_cull_margin = 8.0
	return p


static func _make_fw_streak_emitter(mesh: Mesh) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	Emitters.set_amount(p, 110)
	p.lifetime = 1.75
	p.explosiveness = 0.98
	p.randomness = 0.25
	p.spread = 180.0
	p.direction = Vector3(0.0, 1.0, 0.0)
	p.initial_velocity_min = 6.0
	p.initial_velocity_max = 13.0
	p.gravity = Vector3(0.0, -3.4, 0.0)
	p.damping_min = 2.6
	p.damping_max = 4.2
	p.particle_flag_align_y = true
	p.scale_amount_min = 0.75
	p.scale_amount_max = 1.35
	p.mesh = mesh
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.06, 0.58, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 0.92, 0.80, 0.85), Color(1, 0.7, 0.4, 0)])
	p.color_ramp = fade
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.extra_cull_margin = 24.0
	return p


static func _make_fw_glitter_emitter(mesh: Mesh) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	Emitters.set_amount(p, 50)
	p.lifetime = 2.35
	p.explosiveness = 0.95
	p.randomness = 0.45
	p.spread = 180.0
	p.direction = Vector3(0.0, 1.0, 0.0)
	p.initial_velocity_min = 3.0
	p.initial_velocity_max = 8.0
	p.gravity = Vector3(0.0, -1.8, 0.0)
	p.damping_min = 2.0
	p.damping_max = 3.6
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.4
	p.mesh = mesh
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.14, 0.70, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 0), Color(1, 1, 1, 1), Color(1, 0.96, 0.85, 0.9), Color(1, 0.85, 0.5, 0)])
	p.color_ramp = fade
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.extra_cull_margin = 24.0
	return p


static func _make_fw_flash_emitter(mesh: Mesh) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.emitting = false
	p.one_shot = true
	Emitters.set_amount(p, 1)
	p.lifetime = 0.34
	p.explosiveness = 1.0
	p.initial_velocity_min = 0.0
	p.initial_velocity_max = 0.0
	p.gravity = Vector3.ZERO
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.35))
	curve.add_point(Vector2(0.22, 1.25))
	curve.add_point(Vector2(1.0, 0.15))
	p.scale_amount_curve = curve
	p.mesh = mesh
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.15, 0.6, 1.0])
	fade.colors = PackedColorArray([Color(1, 1, 1, 0.9), Color(1, 0.98, 0.92, 1.0), Color(1, 0.86, 0.55, 0.45), Color(1, 0.6, 0.2, 0.0)])
	p.color_ramp = fade
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.extra_cull_margin = 12.0
	return p
