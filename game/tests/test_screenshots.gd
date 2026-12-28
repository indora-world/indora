# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for automatic peak-power and hotkey ride screenshots.
##   godot --headless --path game -s res://tests/test_screenshots.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_auto_peak_per_20min()
	_test_manual_unlimited()
	_test_save_alongside_single_and_multi()
	_test_input_action_registered()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _solid_image(col: Color) -> Callable:
	return func() -> Image:
		var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		img.fill(col)
		return img


func _test_auto_peak_per_20min() -> void:
	var rs := RideScreenshots.new()
	# Warmup and low power are ignored.
	check("ignores warmup before 10s", not rs.maybe_capture_auto(5.0, 250.0, _solid_image(Color.RED)))
	check("ignores power below 20W", not rs.maybe_capture_auto(30.0, 10.0, _solid_image(Color.RED)))
	check("still 0 auto shots", rs.auto_count() == 0)

	# First valid peak in window 0 (0..20 min).
	check("captures initial peak in window 0", rs.maybe_capture_auto(15.0, 180.0, _solid_image(Color.RED)))
	check("cooldown suppresses immediate capture", not rs.maybe_capture_auto(17.0, 260.0, _solid_image(Color.GREEN)))
	check("lower power after cooldown ignored", not rs.maybe_capture_auto(25.0, 170.0, _solid_image(Color.GREEN)))
	check("higher power after cooldown replaces window 0", rs.maybe_capture_auto(30.0, 320.0, _solid_image(Color.BLUE)))
	check("still only 1 auto shot in first 20 min", rs.auto_count() == 1)

	# Window 1 (20..40 min) and window 2 (40..60 min).
	check("captures peak in window 1 (20..40m)", rs.maybe_capture_auto(1250.0, 210.0, _solid_image(Color.YELLOW)))
	check("replaces peak in window 1", rs.maybe_capture_auto(1400.0, 290.0, _solid_image(Color.CYAN)))
	check("captures peak in window 2 (40..60m)", rs.maybe_capture_auto(2500.0, 240.0, _solid_image(Color.MAGENTA)))
	check("exactly 3 auto shots across 42 min ride", rs.auto_count() == 3)


func _test_manual_unlimited() -> void:
	var rs := RideScreenshots.new()
	for i in 12:
		check("manual capture #%d succeeds" % (i + 1), rs.capture_manual(20.0 + float(i), _solid_image(Color.WHITE)))
	check("all 12 manual shots kept without cap", rs.manual_count() == 12 and rs.auto_count() == 0)


func _test_save_alongside_single_and_multi() -> void:
	var tmp_dir := OS.get_temp_dir().path_join("indora_ss_test_%d" % Time.get_ticks_usec())
	var fit_single := tmp_dir.path_join("2026-12-15_21-00-00_Test.fit")

	# Single screenshot -> <base>.png
	var rs1 := RideScreenshots.new()
	rs1.maybe_capture_auto(40.0, 300.0, _solid_image(Color(0.2, 0.5, 0.8)))
	var saved1 := rs1.save_alongside(fit_single)
	check("single shot saves as <base>.png",
		saved1.size() == 1 and saved1[0] == tmp_dir.path_join("2026-12-15_21-00-00_Test.png")
		and FileAccess.file_exists(saved1[0]))
	var loaded := Image.new()
	check("saved PNG loads back cleanly", loaded.load(saved1[0]) == OK and loaded.get_width() == 8)

	# Multiple screenshots (auto + manual) -> <base>_01.png, _02.png, _03.png in chronological order
	var fit_multi := tmp_dir.path_join("2026-12-15_22-00-00_Multi.fit")
	var rs2 := RideScreenshots.new()
	rs2.capture_manual(10.0, _solid_image(Color(1.0, 0.0, 0.0)))
	rs2.maybe_capture_auto(50.0, 350.0, _solid_image(Color(0.0, 1.0, 0.0)))
	rs2.capture_manual(90.0, _solid_image(Color(0.0, 0.0, 1.0)))
	var saved2 := rs2.save_alongside(fit_multi)
	check("multi shot saves 3 numbered PNGs",
		saved2.size() == 3
		and saved2[0].ends_with("_01.png")
		and saved2[1].ends_with("_02.png")
		and saved2[2].ends_with("_03.png"))

	# Verify chronological ordering by pixel color (red -> green -> blue).
	var colors: Array[Color] = []
	for p: String in saved2:
		var im := Image.new()
		im.load(p)
		colors.append(im.get_pixel(0, 0))
	check("saved PNGs ordered chronologically",
		colors[0].r > 0.9 and colors[1].g > 0.9 and colors[2].b > 0.9)

	# The ride is not saved: only what the rider took.
	var saved3 := rs2.save_alongside(tmp_dir.path_join("2026-12-15_23-00-00_Discarded.fit"), true)
	check("without the ride: the two taken by hand", saved3.size() == 2)
	check("... and none that the game took", rs1.save_alongside(fit_single, true).is_empty())

	# Cleanup temp files.
	for p: String in saved1:
		DirAccess.remove_absolute(p)
	for p: String in saved2 + saved3:
		DirAccess.remove_absolute(p)
	DirAccess.remove_absolute(tmp_dir)


func _test_input_action_registered() -> void:
	check("indora_screenshot action is in Settings.ACTIONS", Settings.ACTIONS.has("indora_screenshot"))
