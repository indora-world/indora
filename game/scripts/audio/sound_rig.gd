# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name SoundRig
extends Node3D
## The ride soundscape. Ride sounds follow speed and cadence (wind, tyres, chain,
## freewheel, shifts); ambience follows the place and the hour (birds by time of
## day, louder in the forest, skylark over open meadows, leaves, lake water at the
## shore, cowbells on the herds, the chapel bell when you come near).

const AUDIO := "res://assets/audio/"
const RIDE_GAIN := 0.5        # mix: ride sounds vs. ambience
const AMB_GAIN := 1.6

var world: WorldGen
var rider: RiderAvatar
var wildlife: Wildlife
var sky: SkyRig

var _wind: AudioStreamPlayer
var _tyre: AudioStreamPlayer
var _tyre_dirt: AudioStreamPlayer
var _chain: AudioStreamPlayer
var _freewheel: AudioStreamPlayer
var _shift: AudioStreamPlayer
var _dirt_mix := 0.0
var _rain_bed: AudioStreamPlayer
var _rain := 0.0                    # how hard it rains (Weather); the other beds give way to it
var _beds := {}                     # name -> AudioStreamPlayer (non-positional ambience)
var _lake: AudioStreamPlayer3D
var _bell: AudioStreamPlayer3D
var _bell_cool := 0.0
var _wind_lp: AudioEffectLowPassFilter
var _gust := 0.0
var _gust_target := 0.0
var _gust_timer := 0.0
var _gear := Vector2i(-1, -1)
var _shift_cool := 0.0
var _t := 0.0
var _env_timer := 0.0
var _forest := 0.0
var _lake_near := 0.0
var _rng := RandomNumberGenerator.new()
var _insect_on := 0.0               # the insect chorus comes and goes
var _insect_want := 0.0
var _insect_timer := 20.0
## Ride sounds (wind, tyres, chain) in the mix: full while riding, low behind the
## menus, silent while paused. Fades smoothly.
var ride_mix := 1.0
var _ride_mix := 1.0
## WorldStyle id (the enchanted realm adds a soft shimmer of chimes).
var style := WorldStyle.VALLEY
const CHIME_SCALE := [1.0, 1.125, 1.25, 1.5, 1.6667, 2.0, 0.75]   # pentatonic around C6
var _chimes: Array[AudioStreamPlayer] = []
var _chime_next := 0
var _chime_timer := 5.0
var _chime_notes: Array[float] = []


func setup(w: WorldGen, r: RiderAvatar, wl: Wildlife, s: SkyRig) -> void:
	world = w
	rider = r
	wildlife = wl
	sky = s
	_rng.seed = 77
	_wind = _loop(Synth.get_stream("wind"), "Wind")
	_tyre = _loop(Synth.get_stream("tyre"), "Ride")
	_tyre_dirt = _loop(Synth.get_stream("tyre_dirt"), "Ride")
	_chain = _loop(Synth.get_stream("chain"), "Ride")
	_freewheel = _loop(Synth.get_stream("freewheel"), "Ride")
	_shift = AudioStreamPlayer.new()
	_shift.stream = Synth.get_stream("shift")
	_shift.bus = "Ride"
	add_child(_shift)
	var wi := AudioServer.get_bus_index("Wind")
	if wi >= 0 and AudioServer.get_bus_effect_count(wi) > 0:
		_wind_lp = AudioServer.get_bus_effect(wi, 0) as AudioEffectLowPassFilter
	_rain_bed = _loop(Synth.get_stream("rain"), "Ambience")
	for name in ["amb_birds_morning", "amb_meadow_village", "amb_insects", "amb_leaves", "amb_skylark", "amb_cowbells_far"]:
		var p := _loop(_ogg(name), "Ambience")
		if p != null:
			p.play(_rng.randf() * 20.0)
			_beds[name] = p
	_lake = _loop3d(_ogg("amb_lake"), 26.0, 300.0)
	if _lake:
		_lake.attenuation_filter_cutoff_hz = 2400.0
	_bell = AudioStreamPlayer3D.new()
	_bell.stream = _ogg("sfx_church_bell", false)
	_bell.bus = "Ambience"
	_bell.unit_size = 220.0
	_bell.max_distance = 3000.0
	_bell.attenuation_filter_cutoff_hz = 3500.0
	add_child(_bell)
	for site in world.sites:
		if site.kind == "chapel" or site.kind == "church":
			_bell.position = site.pos + Vector3(0, 12, 0)
	_attach_cowbells()
	if style == WorldStyle.FANTASY:
		for k in 4:
			var c := AudioStreamPlayer.new()
			c.stream = Synth.get_stream("chime")
			c.bus = "Ambience"
			add_child(c)
			_chimes.append(c)


func _ogg(name: String, loop := true) -> AudioStream:
	var path := AUDIO + name + ".ogg"
	if not ResourceLoader.exists(path):
		push_warning("SoundRig: missing " + path)
		return null
	var s := load(path) as AudioStreamOggVorbis
	if s:
		s.loop = loop
	return s


func _loop(stream: AudioStream, bus: String) -> AudioStreamPlayer:
	if stream == null:
		return null
	var p := AudioStreamPlayer.new()
	p.stream = stream
	p.bus = bus
	p.volume_db = -80.0
	add_child(p)
	p.play()
	return p


func _loop3d(stream: AudioStream, unit: float, max_d: float) -> AudioStreamPlayer3D:
	if stream == null:
		return null
	var p := AudioStreamPlayer3D.new()
	p.stream = stream
	p.bus = "Ambience"
	p.unit_size = unit
	p.max_distance = max_d
	p.volume_db = -80.0
	add_child(p)
	p.play(_rng.randf() * 20.0)
	return p


## One bell loop per few cows: the sound walks with the herd.
func _attach_cowbells() -> void:
	var stream := _ogg("amb_cowbells_near")
	if stream == null or wildlife == null:
		return
	var n := 0
	for a in wildlife.animals:
		if a.kind != "cow":
			continue
		if n % 3 == 0:
			var p := AudioStreamPlayer3D.new()
			p.stream = stream
			p.bus = "Ambience"
			p.unit_size = 9.0
			p.max_distance = 260.0
			p.pitch_scale = _rng.randf_range(0.9, 1.12)
			p.volume_db = -3.0
			a.node.add_child(p)
			p.play(_rng.randf() * 40.0)
		n += 1


func update(delta: float, speed: float, cadence: float, listener: Vector3, surface := RidePhysics.SURFACE_ROAD) -> void:
	_t += delta
	_ride_mix = move_toward(_ride_mix, ride_mix, delta * 0.8)
	_dirt_mix = move_toward(_dirt_mix, 1.0 if surface == RidePhysics.SURFACE_TRAIL else 0.0, delta * 3.0)
	var v := speed
	# Gusts: a slow random walk the wind and leaves share.
	_gust_timer -= delta
	if _gust_timer <= 0.0:
		_gust_target = _rng.randf_range(-0.25, 0.35)
		_gust_timer = _rng.randf_range(2.0, 6.0)
	_gust = lerpf(_gust, _gust_target, 1.0 - exp(-delta * 0.8))
	# Wind: louder and brighter with speed (drag grows with v²).
	var w := clampf(v / 13.0, 0.0, 1.4)
	_fade(_wind, (pow(w, 1.6) * (1.0 + _gust * 0.5) * 0.5 + 0.02) * RIDE_GAIN * _ride_mix, delta)
	if _wind_lp:
		_wind_lp.cutoff_hz = lerpf(_wind_lp.cutoff_hz, 260.0 + 85.0 * v + 300.0 * maxf(_gust, 0.0), 1.0 - exp(-delta * 3.0))
	# Tyres: rumble rises with speed; knobby MTB tyres buzz louder on pavement, dirt trails crunch.
	var mtb := rider != null and rider.bike != null and rider.bike.is_mtb()
	var spd_g := clampf(v / 12.0, 0.0, 1.0) * RIDE_GAIN * _ride_mix
	_fade(_tyre, spd_g * (0.38 if mtb else 0.3) * (1.0 - _dirt_mix * 0.85), delta)
	_tyre.pitch_scale = clampf((0.48 if mtb else 0.55) + v / 14.0, 0.45, 1.9)
	_fade(_tyre_dirt, spd_g * 0.42 * _dirt_mix, delta)
	if _tyre_dirt:
		_tyre_dirt.pitch_scale = clampf(0.6 + v / 12.0, 0.5, 2.0)
	# Chain: only while pedalling.
	var coast := rider.coasting() if rider else 0.0
	var pedal := clampf(cadence / 60.0, 0.0, 1.0) * (1.0 - coast)
	_fade(_chain, pedal * 0.12 * RIDE_GAIN * _ride_mix, delta)
	var ring_t := 50.0
	if rider != null and rider.bike != null:
		var rings := rider.bike.chainrings()
		ring_t = float(rings[clampi(rider.bike.gear_front, 0, rings.size() - 1)])
	var links := cadence / 60.0 * ring_t
	_chain.pitch_scale = clampf(links / 100.0, 0.3, 2.5)
	# Freewheel: ticks at the wheel's pawl rate when coasting.
	var r_tyre := rider.bike.r_tyre() if (rider != null and rider.bike != null) else BikeModel.R_TYRE
	var wheel_rev := v / (TAU * r_tyre)
	var ticks := wheel_rev * 26.0
	_fade(_freewheel, coast * clampf(v / 3.0, 0.0, 1.0) * 0.2 * RIDE_GAIN * _ride_mix, delta)
	_freewheel.pitch_scale = clampf(ticks / 100.0, 0.15, 3.0)
	# Gear shifts.
	_shift_cool = maxf(_shift_cool - delta, 0.0)
	if rider and rider.bike:
		var g := Vector2i(rider.bike.gear_front, rider.bike.gear_rear)
		if _gear != Vector2i(-1, -1) and g != _gear:
			play_shift(g.x != _gear.x)
		_gear = g
	_update_ambience(delta, listener)


## Plays the synthesized derailleur shift sound (rate-limited to avoid double clicks).
func play_shift(front := false) -> void:
	if _shift == null or _shift_cool > 0.0:
		return
	_shift.pitch_scale = _rng.randf_range(0.92, 1.08) * (0.85 if front else 1.0)
	_shift.volume_db = -14.0
	_shift.play()
	_shift_cool = 0.06


func _update_ambience(delta: float, at: Vector3) -> void:
	_env_timer -= delta
	if _env_timer <= 0.0:
		_env_timer = 0.5
		_forest = world.tree_density(at.x, at.z)
		_lake_near = world.lake_distance(at.x, at.z)
		if _lake:
			# The water sits on the shoreline point towards the rider.
			var c := Vector3(world.lake_cx, 0.0, world.lake_cz)
			var d := Vector3(at.x, 0.0, at.z) - c
			_lake.global_position = c + d / maxf(_lake_near, 0.01) + Vector3(0, 1, 0)
	_rain = Weather.rain_level
	_fade(_rain_bed, _rain * 0.3 * AMB_GAIN, delta, 1.0)
	var h := fposmod(sky.hour if sky else 12.0, 24.0)
	var morning := _bump(h, 4.5, 6.5, 10.0, 12.0)
	var day := _bump(h, 9.0, 11.0, 16.5, 19.0)
	var evening := _bump(h, 15.0, 17.5, 21.5, 23.0)
	var night := 1.0 - clampf(morning + day + evening, 0.0, 1.0)
	var f := _forest
	var birds := 0.35 + 0.65 * f
	_bed("amb_birds_morning", (morning * 0.9 + evening * 0.35) * birds, delta)
	var village := 0.45 if style == WorldStyle.FANTASY else (0.6 if style == WorldStyle.VOLCANO else 1.0)
	_bed("amb_meadow_village", (day * 0.75 + morning * 0.25) * (0.5 + 0.5 * (1.0 - f)) * village, delta)
	_update_chimes(delta, evening + night, f)
	# Insects: a chorus that swells in for a while, then leaves you in peace.
	_insect_timer -= delta
	if _insect_timer <= 0.0:
		var on := _rng.randf() < 0.35
		_insect_want = 1.0 if on else 0.0
		_insect_timer = _rng.randf_range(15.0, 35.0) if on else _rng.randf_range(40.0, 100.0)
	_insect_on = move_toward(_insect_on, _insect_want, delta * 0.15)
	_bed("amb_insects", (evening * 0.5 + day * 0.16 + night * 0.35) * (1.0 - 0.5 * f) * (0.15 + 0.85 * _insect_on), delta)
	_bed("amb_skylark", day * (1.0 - f) * 0.5 * (0.6 + 0.4 * sin(_t * 0.05)), delta)
	_bed("amb_leaves", f * (0.45 + 0.4 * maxf(_gust, 0.0)), delta)
	_bed("amb_cowbells_far", 0.0, delta)
	if _lake:
		_lake.volume_db = lerpf(_lake.volume_db, -6.0, 1.0 - exp(-delta * 2.0))
	# Chapel bell: rings when you come within reach, then rests for a while.
	_bell_cool -= delta
	if _bell and _bell_cool <= 0.0 and h > 6.0 and h < 21.5:
		if at.distance_to(_bell.global_position) < 1100.0:
			_bell.play()
			_bell_cool = 600.0


## Enchanted realm: now and then a few soft chime notes drift by, more often at dusk.
func _update_chimes(delta: float, dusk: float, forest: float) -> void:
	if _chimes.is_empty():
		return
	_chime_timer -= delta
	if _chime_timer <= 0.0:
		_chime_timer = _rng.randf_range(8.0, 20.0) * (1.5 - 0.6 * clampf(dusk, 0.0, 1.0))
		var t := 0.0
		for k in _rng.randi_range(2, 5):
			_chime_notes.append(t)
			t += _rng.randf_range(0.14, 0.5)
	for i in range(_chime_notes.size() - 1, -1, -1):
		_chime_notes[i] -= delta
		if _chime_notes[i] <= 0.0:
			_chime_notes.remove_at(i)
			var p := _chimes[_chime_next % _chimes.size()]
			_chime_next += 1
			p.pitch_scale = CHIME_SCALE[_rng.randi() % CHIME_SCALE.size()]
			p.volume_db = linear_to_db(_rng.randf_range(0.05, 0.12) * (0.7 + 0.5 * forest) * AMB_GAIN)
			p.play()


static func _bump(x: float, a: float, b: float, c: float, d: float) -> float:
	return smoothstep(a, b, x) * (1.0 - smoothstep(c, d, x))


func _bed(name: String, gain: float, delta: float) -> void:
	if _beds.has(name):
		_fade(_beds[name], gain * AMB_GAIN * (1.0 - 0.85 * _rain), delta, 0.8)


func _fade(p: AudioStreamPlayer, gain: float, delta: float, rate := 6.0) -> void:
	if p == null:
		return
	var want := linear_to_db(maxf(gain, 0.0005))
	p.volume_db = lerpf(p.volume_db, want, 1.0 - exp(-delta * rate))
