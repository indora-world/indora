# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends Node
## Prints where the game stands still: every picture that took over 200 ms, and a
## sum for each step. In a window, with a new empty user folder for a first start:
##   --menu=home --stalls=cold,home:8,go:55,end:3,quality:6:0
## A step is name:seconds[:value]. `cold` (always first) makes the shaders new, as
## on a computer that never ran the game: graphics drivers have a cache of their own.
##   home, go, end    the home screen; into a ride (value: time of day); back home
##   quality, route   another preset; the route of the next ride
##   rain             it starts to rain

const LONG := 200.0      # ms
const INFO := {canvas = RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS, mesh = RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH,
	surface = RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE, draw = RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW,
	special = RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION}

var main: Node
var steps: PackedStringArray
var _phase := "start"
var _last := 0
var _made := {}
var _sums := {}
var _new_shaders: Array[Shader] = []


func _ready() -> void:
	process_priority = -1000
	if steps[0] == "cold":
		steps.remove_at(0)
		_make_shaders_new()
	_last = Time.get_ticks_usec()
	print("stall: ready for the first picture after %d ms" % Time.get_ticks_msec())
	_run()


func _make_shaders_new() -> void:
	var salt := randf_range(1.0, 1000.0)
	for f in ResourceLoader.list_directory("res://shaders"):
		if not f.ends_with(".gdshader"):
			continue
		var sh := load("res://shaders/" + f) as Shader
		var at := sh.code.find("void fragment() {")
		if sh.get_mode() == Shader.MODE_SPATIAL and at >= 0:
			sh.code = sh.code.insert(at + "void fragment() {".length(), " if (FRAGCOORD.x < -%.6f) { ALBEDO.r = %.6f; } " % [salt, salt])
			_new_shaders.append(sh)


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var ms := (now - _last) / 1000.0
	_last = now
	var where := _phase + (" (loading screen)" if main.is_loading() else "")
	var s: Dictionary = _sums.get_or_add(where, {frames = 0, over50 = 0, over200 = 0, worst = 0.0, total = 0.0})
	s.frames += 1
	s.total += ms
	s.worst = maxf(s.worst, ms)
	s.over50 += int(ms > 50.0)
	s.over200 += int(ms > LONG)
	var made := ""
	for k: String in INFO:
		var n := RenderingServer.get_rendering_info(INFO[k])
		if n != int(_made.get(k, 0)):
			made += " %s+%d" % [k, n - int(_made.get(k, 0))]
		_made[k] = n
	if ms > LONG:
		print("stall: %5.1f s  %-24s %5.0f ms %s" % [now / 1e6, where, ms, made])


func _run() -> void:
	for s in steps:
		var p := s.split(":")
		_phase = p[0]
		match p[0]:
			"go":
				if p.size() > 2:
					main.ride_options.tod = int(p[2])
				await main.start_ride(main.ride_options)
			"end":
				main.go_home()
			"quality":
				await main.set_quality(int(p[2]))
			"route":
				main.ride_options.route = p[2]
			"rain":
				main.weather.force("rain")
		await get_tree().create_timer(float(p[1])).timeout
	for where: String in _sums:
		var s: Dictionary = _sums[where]
		print("stall: SUM %-24s %6.1f s %5d pictures, over 50 ms: %4d, over 200 ms: %3d, longest %5.0f ms" % [where, s.total / 1000.0, s.frames, s.over50, s.over200, s.worst])
	get_tree().quit()
