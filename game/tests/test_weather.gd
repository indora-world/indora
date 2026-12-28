# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## The weather: Dry stays dry, Changeable changes slowly and visits every state, a
## fixed debug state stays, and nothing of it needs a camera or a sky to run. And the
## enchanted realm glows all night.
##   godot --headless --path game -s res://tests/test_weather.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run()


func _run() -> void:
	var w := Weather.new()
	root.add_child(w)
	await process_frame

	# Dry: no weather, however long it runs.
	w.set_mode(Weather.Mode.DRY, 3)
	for i in 600:
		w._process(1.0)
	check("weather: dry stays dry", w.wetness() == 0.0 and w.raining() == 0.0)

	# Changeable: it rains at some point within a day of riding, and no value jumps.
	w.set_mode(Weather.Mode.CHANGEABLE, 3)
	var seen := {}
	var biggest := 0.0
	var last_rain := w.raining()
	var last_wet := w.wetness()
	for i in 86400:
		w._process(1.0)
		seen[w.state] = true
		biggest = maxf(biggest, maxf(absf(w.raining() - last_rain), absf(w.wetness() - last_wet)))
		last_rain = w.raining()
		last_wet = w.wetness()
	check("weather: changeable visits every state", seen.size() == Weather.STATES.size(), str(seen.keys()))
	check("weather: a change takes more than a minute", biggest <= 1.0 / 60.0 + 0.0001, "per second %.4f" % biggest)

	# Back to Dry: dry at once.
	w.set_mode(Weather.Mode.DRY, 3)
	check("weather: dry setting clears the sky", w.wetness() == 0.0 and w.raining() == 0.0 and w.state == "dry")

	# A fixed state (--weather=) stays, whatever the setting says.
	w.force("rain")
	w.set_mode(Weather.Mode.CHANGEABLE, 3)
	for i in 3000:
		w._process(1.0)
	check("weather: a forced state stays", w.state == "rain" and w.raining() == 1.0 and w.wetness() == 1.0)
	w.force("after_rain")
	check("weather: after rain is wet without rain", w.raining() == 0.0 and w.wetness() > 0.5)

	# The rain particles follow the quality: none on Low, 3000 on Ultra.
	check("weather: streaks by quality", Weather.RAIN_AMOUNT == [0, 600, 1500, 3000], str(Weather.RAIN_AMOUNT))
	w.set_mode(Weather.Mode.DRY, 3)
	check("weather: Ultra draws 3000 streaks", w._rain_fx.amount == 3000)

	w.free()

	# The realm: crystals dim by day, bright from dusk to dawn, whatever stands in the sky.
	var realm := FantasyRealm.new()
	realm.builder = WorldBuilder.new(null)
	realm.sky = SkyRig.new()
	root.add_child(realm.sky)
	root.add_child(realm)
	realm.sky.set_style(WorldStyle.FANTASY)
	realm._glow_mats = [ShaderMaterial.new()]
	var glow := func(hour: float) -> float:
		realm.sky.hour = hour
		realm._process(0.0)
		return realm._glow_mats[0].get_shader_parameter("day_dim")
	var nights := PackedStringArray()
	for hour: float in [21.2, 21.5, 23.0, 1.0, 3.0, 5.5]:
		if glow.call(hour) < 1.0:
			nights.append("%.1f h %.2f" % [hour, glow.call(hour)])
	check("weather: the realm glows from dusk to dawn", nights.is_empty(), ", ".join(nights))
	check("weather: the realm's glow is dim at noon", glow.call(12.0) < 0.6)
	realm.sky.free()
	realm.free()

	_clouds_never_jump()

	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


## The shaders' clock starts again now and then: by then the clouds have drifted a whole
## number of tiles, in the sky and in their shadows, so nobody sees it.
func _clouds_never_jump() -> void:
	var rollover: float = ProjectSettings.get_setting("rendering/limits/time/time_rollover_secs")
	var code := FileAccess.get_file_as_string("res://shaders/sky_clouds.gdshader")
	var number := func(pattern: String, group := 1) -> float:
		var m := RegEx.create_from_string(pattern).search(code)
		return float(m.get_string(group)) if m else NAN
	var wind := Vector2(number.call("vec2 wind = vec2\\(([\\d.]+), ([\\d.]+)\\)"), number.call("vec2 wind = vec2\\(([\\d.]+), ([\\d.]+)\\)", 2))
	var tiles := {}
	for tile: String in ["weather", "shape", "detail"]:
		tiles[tile] = number.call("float %s_scale = ([\\d.]+)" % tile)
	var off := PackedStringArray()
	for tile: String in tiles:
		for way: float in [wind.x * rollover, wind.y * rollover]:
			var n: float = way / tiles[tile]
			if not absf(n - roundf(n)) < 0.0001:
				off.append("%s: %.3f tiles" % [tile, n])
	check("weather: the clouds do not jump when the shaders' clock starts again", off.is_empty(), ", ".join(off))
	var shadows: Vector4 = (ProjectSettings.get_setting("shader_globals/cl_scales") as Dictionary).value
	check("weather: the shadows use the tiles of the sky", is_equal_approx(shadows.x, tiles.weather) and is_equal_approx(shadows.y, tiles.shape), "%s %s" % [shadows, tiles])
