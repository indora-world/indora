# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for what differs on a phone:
##   godot --headless --path game -s res://tests/test_mobile.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

const FOLDER := "user://test_import"

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_test_wording()
	_test_import()
	_test_scale()
	_test_loops()
	_test_slider_pad.call_deferred()


## Every text that has a phone wording has one in each language, and every text
## the code asks a phone wording for has one.
func _test_wording() -> void:
	var mobile: GDScript = load("res://scripts/core/mobile.gd")
	check("wording: a PC keeps the key", mobile.text_key("HUD_HINT") == "HUD_HINT")
	var asked := {}
	var literal := RegEx.create_from_string("text_key\\(\"([A-Z0-9_]+)\"\\)")
	var folders := ["res://scripts"]
	while not folders.is_empty():
		var folder: String = folders.pop_back()
		for sub in DirAccess.get_directories_at(folder):
			folders.append(folder.path_join(sub))
		for file in DirAccess.get_files_at(folder):
			if file.ends_with(".gd"):
				for hit in literal.search_all(FileAccess.get_file_as_string(folder.path_join(file))):
					asked[hit.get_string(1)] = file
	check("wording: the code asks for some", asked.size() > 10, str(asked.size()))
	var missing: Array[String] = []
	var old := TranslationServer.get_locale()
	for locale: String in ["en", "de", "fr", "it", "es"]:
		TranslationServer.set_locale(locale)
		for key: String in asked:
			var touch := key + "_TOUCH"
			if str(TranslationServer.translate(touch)) == touch:
				missing.append("%s %s (%s)" % [locale, touch, asked[key]])
	TranslationServer.set_locale(old)
	check("wording: each has its phone text", missing.is_empty(), ", ".join(missing))


## A wide phone keeps the finger-sized scale; a squarer one makes room in width.
func _test_scale() -> void:
	var mobile: GDScript = load("res://scripts/core/mobile.gd")
	mobile.set("height", 600.0)
	var wide: float = mobile.menu_height(Vector2(2282, 1080))
	check("scale: a wide phone is laid out by its size", wide == 600.0, str(wide))
	var squarer: float = mobile.menu_height(Vector2(1920, 1080))
	check("scale: a 16:9 phone is wide enough", is_equal_approx(squarer * 1920.0 / 1080.0, float(mobile.get_script_constant_map()["MENU_WIDTH"])), str(squarer))
	var finger: float = mobile.touch_size(squarer)
	check("scale: a finger's target stays as big there", is_equal_approx(finger / squarer, mobile.touch_size(wide) / wide) and finger > mobile.touch_size(wide), str(finger))


## The mixer reads up to loop_end: past the samples it crashes a phone.
func _test_loops() -> void:
	var synth: GDScript = load("res://scripts/audio/synth.gd")
	var named := RegEx.create_from_string("\"(\\w+)\": return _")
	var looping := 0
	var past: Array[String] = []
	for hit in named.search_all(FileAccess.get_file_as_string(synth.resource_path)):
		var stream: AudioStreamWAV = synth.make(hit.get_string(1))
		if stream.loop_mode == AudioStreamWAV.LOOP_DISABLED:
			continue
		looping += 1
		var frames := stream.data.size() / (4 if stream.stereo else 2)
		if stream.loop_end >= frames:
			past.append("%s %d of %d" % [hit.get_string(1), stream.loop_end, frames])
	check("sound: there are loops to check", looping >= 5, str(looping))
	check("sound: loops stay inside their samples", past.is_empty(), ", ".join(past))


## A file from Android's picker is told apart by its contents.
func _test_import() -> void:
	var workout: GDScript = load("res://scripts/training/workout.gd")
	var mobile: GDScript = load("res://scripts/core/mobile.gd")
	var zwo := "<workout_file><name>Test</name><workout><SteadyState Duration=\"60\" Power=\"0.7\"/></workout></workout_file>"
	var erg := "[COURSE HEADER]\nFTP = 200\nMINUTES WATTS\n[END COURSE HEADER]\n[COURSE DATA]\n0\t100\n1\t100\n[END COURSE DATA]\n"
	for case: Array in [["picked_zwo", zwo, true, "zwo"], ["picked_erg", erg, true, "erg"],
			["other", "just some text", false, ""], ["broken", "<workout_file>", false, "zwo"]]:
		var source := "user://" + str(case[0])     # no extension, like a content URI
		var file := FileAccess.open(source, FileAccess.WRITE)
		file.store_string(case[1])
		file.close()
		check("import: %s" % case[0], workout.import_file(source, FOLDER) == case[2])
		var copy := FOLDER.path_join("%s.%s" % [case[0], case[3]])
		check("import: %s is kept only if it reads" % case[0], FileAccess.file_exists(copy) == case[2])
		if FileAccess.file_exists(copy):
			DirAccess.remove_absolute(copy)
		DirAccess.remove_absolute(source)
	check("import: a missing file", not workout.import_file("user://nothing_there", FOLDER))
	# Android's picker hands out an address: the file keeps the name it came with.
	var address := "content://files/document/raw%3A%2Fstorage%2FDownload%2FHill%20day.zwo"
	check("import: the name inside an address", mobile.file_name(address) == "Hill day.zwo")
	var picked := FileAccess.open("user://picked", FileAccess.WRITE)
	picked.store_string("[COURSE HEADER]\nMINUTES WATTS\n[END COURSE HEADER]\n[COURSE DATA]\n0\t100\n5\t100\n[END COURSE DATA]\n")
	picked.close()
	check("import: under the name it came with", workout.import_file("user://picked", FOLDER, "Hill day.erg")
		and FileAccess.file_exists(FOLDER.path_join("Hill day.erg")))
	DirAccess.remove_absolute(FOLDER.path_join("Hill day.erg"))
	DirAccess.remove_absolute("user://picked")
	DirAccess.remove_absolute(FOLDER)


func _finger(pad: Control, at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = at
	pad._gui_input(event)


func _move(pad: Control, at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	pad._gui_input(event)


## The pad over a slider covers it, also when the slider already has its size, and
## moves it for a sideways drag or a tap but not for a finger scrolling past.
func _test_slider_pad() -> void:
	var slider := HSlider.new()
	slider.max_value = 100.0
	slider.value = 20.0
	slider.size = Vector2(400, 84)
	root.add_child(slider)
	await process_frame
	var pad: Control = load("res://scripts/ui/touch_slider_pad.gd").new()
	slider.add_child(pad)
	await process_frame
	check("slider: the pad covers it", pad.size == slider.size, "%s %s" % [pad.size, slider.size])
	_finger(pad, Vector2(90, 40), true)
	_move(pad, Vector2(92, 200))
	_finger(pad, Vector2(92, 200), false)
	check("slider: scrolling past leaves it", slider.value == 20.0, str(slider.value))
	_finger(pad, Vector2(90, 40), true)
	_move(pad, Vector2(300, 42))
	_finger(pad, Vector2(300, 42), false)
	check("slider: a sideways drag moves it", slider.value > 60.0, str(slider.value))
	_finger(pad, Vector2(40, 40), true)
	_finger(pad, Vector2(40, 40), false)
	check("slider: a tap sets it", slider.value < 20.0, str(slider.value))
	slider.queue_free()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
