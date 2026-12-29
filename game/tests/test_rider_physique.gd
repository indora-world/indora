# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Weight and FTP rider physique adaptation checks:
## verifies top-fitness baseline, bounded semi-realistic ranges, fitness vs. mass
## distinction (heavy sprinter vs. heavy beginner), male/female figure scaling,
## and live shader uniform updates.
##   godot --headless --path game -s res://tests/test_rider_physique.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	# 1. Top fitness matches the base athletic models closely.
	var m_top := RiderAvatar.body_build_for(70.0, 315.0, false)
	var f_top := RiderAvatar.body_build_for(58.0, 235.0, true)
	check("male top fitness near base model", absf(m_top.x) < 0.05 and absf(m_top.y) < 0.05, str(m_top))
	check("female top fitness near base model", absf(f_top.x) < 0.05 and absf(f_top.y) < 0.05, str(f_top))

	# 2. Same heavy weight: high-FTP powerhouse is firmer & stronger-legged than low-FTP beginner.
	var m_sprinter := RiderAvatar.body_build_for(95.0, 420.0, false)
	var m_heavy_beg := RiderAvatar.body_build_for(95.0, 160.0, false)
	check("male heavy sprinter firmer than heavy beginner", m_sprinter.x < m_heavy_beg.x - 0.35,
		"sprinter=%.2f beginner=%.2f" % [m_sprinter.x, m_heavy_beg.x])
	check("male heavy sprinter stronger legs than heavy beginner", m_sprinter.z > m_heavy_beg.z + 0.5,
		"sprinter=%.2f beginner=%.2f" % [m_sprinter.z, m_heavy_beg.z])

	var f_sprinter := RiderAvatar.body_build_for(76.0, 300.0, true)
	var f_heavy_beg := RiderAvatar.body_build_for(76.0, 120.0, true)
	check("female heavy sprinter firmer than heavy beginner", f_sprinter.x < f_heavy_beg.x - 0.35,
		"sprinter=%.2f beginner=%.2f" % [f_sprinter.x, f_heavy_beg.x])
	check("female heavy sprinter stronger legs than heavy beginner", f_sprinter.z > f_heavy_beg.z + 0.5,
		"sprinter=%.2f beginner=%.2f" % [f_sprinter.z, f_heavy_beg.z])

	# 3. Lightweight climber is gently trimmer than top-fitness baseline, never extreme.
	var m_climb := RiderAvatar.body_build_for(56.0, 300.0, false)
	var f_climb := RiderAvatar.body_build_for(47.0, 220.0, true)
	check("male climber gently trimmer than baseline", m_climb.y < m_top.y and m_climb.y >= -0.30, str(m_climb))
	check("female climber gently trimmer than baseline", f_climb.y < f_top.y and f_climb.y >= -0.30, str(f_climb))

	# 4. Extreme profile slider bounds stay dignified and strictly clamped.
	for is_f: bool in [false, true]:
		for pair: Array in [[35.0, 80.0], [35.0, 500.0], [150.0, 80.0], [150.0, 500.0]]:
			var b := RiderAvatar.body_build_for(float(pair[0]), float(pair[1]), is_f)
			var ok := b.x >= -0.25 and b.x <= 1.0 and b.y >= -0.30 and b.y <= 1.0 \
				and b.z >= -0.25 and b.z <= 1.0 and b.w >= -0.25 and b.w <= 0.85
			check("bounds (%s %.0fkg/%.0fW)" % ["F" if is_f else "M", pair[0], pair[1]], ok, str(b))

	# 5. Live RiderAvatar material uniform updates & figure switch.
	var r := RiderAvatar.new()
	root.add_child(r)
	await process_frame
	check("default NPC rider starts at base build", r.body_build() == Vector4.ZERO)
	r.set_body(105.0, 175.0)
	var b_m := r.body_build()
	check("male avatar updates body_build", b_m.x > 0.6 and b_m.y > 0.6, str(b_m))
	var mat_val: Vector4 = r._rider_mats[0].get_shader_parameter("body_build")
	check("male shader uniform matches body_build", mat_val.distance_to(b_m) < 1e-4)
	r.set_person("rider_woman")
	var b_f := r.body_build()
	check("switching figure recomputes female body_build", b_f.x > 0.6 and r._muscle_geo.w > 1.2,
		"build=%s neck_y=%.3f" % [str(b_f), r._muscle_geo.w])
	var mat_val_f: Vector4 = r._rider_mats[0].get_shader_parameter("body_build")
	check("female shader uniform matches body_build", mat_val_f.distance_to(b_f) < 1e-4)
	r.clear_body()
	check("clear_body resets avatar back to base build",
		r.body_build() == Vector4.ZERO
		and (r._rider_mats[0].get_shader_parameter("body_build") as Vector4) == Vector4.ZERO)

	# 6. Translations for the physique toggle exist in every supported language.
	for loc: String in ["en", "de", "fr", "it", "es"]:
		TranslationServer.set_locale(loc)
		for key: String in ["SET_RIDER_PHYSIQUE", "SET_RIDER_PHYSIQUE_HINT"]:
			var txt := TranslationServer.translate(key)
			check("i18n %s/%s translated" % [loc, key], txt != key and txt != "", txt)

	r.queue_free()
	await process_frame
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
