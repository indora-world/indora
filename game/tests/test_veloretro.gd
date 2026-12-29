# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## véloretro late-90s CRT mode checks:
## verifies inactive start, toggle lifecycle, TAA save/restore, OSD hiding on menus,
## audio cues, absence of Settings persistence, and identical "véloretro" name across locales.
##   godot --headless --path game -s res://tests/test_veloretro.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var retro := Veloretro.new()
	root.add_child(retro)
	await process_frame

	# 1. Cannot start active.
	check("init: starts inactive", not retro.active)
	check("init: CRT layers hidden at start", not retro._world_rect.visible and not retro._crt_rect.visible and not retro._osd_box.visible)
	check("init: layer order puts world behind HUD and CRT over HUD",
		retro._world_layer.layer == 0 and retro._osd_layer.layer == 1 and retro._crt_layer.layer == 2)

	# 2. Toggle ON enables CRT + 240p world pass, shows OSD, and disables TAA.
	root.use_taa = true
	var now_on := retro.toggle()
	check("toggle on: active is true", now_on and retro.active)
	check("toggle on: world, CRT and OSD visible",
		retro._world_rect.visible and retro._crt_rect.visible and retro._osd_box.visible)
	check("toggle on: OSD reads véloretro", retro._osd_title.text == "véloretro", retro._osd_title.text)
	check("toggle on: viewport TAA disabled for crisp retro edges", not root.use_taa)

	# 3. Menu open hides OSD while keeping CRT layers behind the menu.
	retro.set_menu_open(true)
	check("menu open: OSD hidden while CRT stays behind menu", not retro._osd_box.visible and retro._crt_rect.visible)
	retro.set_menu_open(false)
	check("menu closed: OSD visible again", retro._osd_box.visible)

	# 4. Quality change while active updates saved TAA without re-enabling TAA prematurely.
	root.use_taa = true
	retro.on_quality_applied()
	check("quality change while active: keeps TAA off", not root.use_taa)

	# 5. Toggle OFF restores TAA and collapses CRT cleanly.
	var now_off := retro.toggle()
	check("toggle off: active is false", not now_off and not retro.active)
	check("toggle off: restores viewport TAA", root.use_taa)
	for i in 20:
		retro._process(0.02)
	check("toggle off: layers hidden after collapse", not retro._world_rect.visible and not retro._crt_rect.visible)

	# 6. Instant deactivate resets immediately (used on ride start / home return).
	retro.set_active(true, true)
	check("instant on: active and visible", retro.active and retro._crt_rect.visible)
	retro.retranslate()
	check("retranslate: keeps OSD text and active state intact", retro.active and retro._osd_title.text == "véloretro")
	retro.deactivate(true)
	check("deactivate: immediately off and hidden",
		not retro.active and not retro._world_rect.visible and not retro._crt_rect.visible and root.use_taa)

	# 7. Procedural retro audio cues synthesize cleanly.
	var s_on := Synth.make("retro_on")
	var s_off := Synth.make("retro_off")
	check("audio: retro_on and retro_off streams valid",
		s_on.data.size() > 1000 and s_off.data.size() > 1000,
		"on=%d off=%d" % [s_on.data.size(), s_off.data.size()])

	# 8. Input action exists in Settings.ACTIONS, and Settings has no veloretro setting.
	var settings_script: GDScript = load("res://scripts/core/settings.gd")
	var actions: Dictionary = settings_script.get("ACTIONS")
	check("input: indora_veloretro action registered", actions.has("indora_veloretro"))
	var prop_names := PackedStringArray()
	for p: Dictionary in settings_script.get_script_property_list():
		prop_names.append(str(p.name).to_lower())
	var has_setting := false
	for pn in prop_names:
		if pn.contains("retro"):
			has_setting = true
	check("settings: no veloretro setting exists", not has_setting)

	# 9. Translations say "véloretro" in every supported language.
	for loc: String in settings_script.get("LANGUAGES"):
		var tr_res: Translation = load("res://i18n/strings.%s.translation" % loc)
		check("i18n (%s): translation resource loads" % loc, tr_res != null)
		if tr_res != null:
			var n := tr_res.get_message("VELORETRO_NAME")
			var h := tr_res.get_message("HELP_VELORETRO")
			var t := tr_res.get_message("TOUCH_VELORETRO")
			check("i18n (%s): called véloretro everywhere" % loc,
				n == "véloretro" and h == "véloretro" and t == "véloretro",
				"%s / %s / %s" % [n, h, t])

	retro.queue_free()
	await process_frame
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
