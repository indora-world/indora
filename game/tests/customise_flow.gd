# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends RefCounted
## The customiser screen and its entry points, run by test_customise.gd once the
## autoloads exist (the screen scripts need Settings and Sfx).


func run(tree: SceneTree, check: Callable) -> void:
	var game: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.set("given_args", PackedStringArray(["--menu=customise", "--route=lake"]))
	tree.root.add_child(game)
	await tree.process_frame
	await tree.process_frame
	var s := game.menu.top() as RiderCustomiseScreen
	check.call("ui: customiser opens directly", s != null and s._preview != null and s._form != null and s.first_focus() != null)
	if s == null:
		game.queue_free()
		return
	var p: RiderProfile = game.profile
	p.reset_style()
	s._preview.show_profile(p)
	s._on_color("jersey", false, Color(0.2, 0.4, 0.8, 1))
	check.call("ui: jersey colour change applies live", p.jersey_color.is_equal_approx(Color(0.2, 0.4, 0.8, 1)) and p.kit == RiderProfile.nearest_kit(p.jersey_color)
		and (game.rider._rider_mats[0].get_shader_parameter("kit_tint") as Color).is_equal_approx(p.jersey_color))
	s._on_color("shorts", true, Color(0.9, 0.8, 0.1, 1))
	check.call("ui: shorts accent change", p.shorts_accent.is_equal_approx(Color(0.9, 0.8, 0.1, 1)))
	s._on_color("bidon", false, Color(0.1, 0.8, 0.4, 1))
	check.call("ui: bidon colour change", p.bidon_color.is_equal_approx(Color(0.1, 0.8, 0.4, 1))
		and (game.rider.bike._mats.bottle.get_shader_parameter("albedo") as Color).is_equal_approx(p.bidon_color))
	s._on_color("helmet", false, Color(0.2, 0.55, 0.3, 1))
	s._on_color("helmet", true, Color(0.95, 0.8, 0.2, 1))
	check.call("ui: helmet colour change applies live", p.helmet_color.is_equal_approx(Color(0.2, 0.55, 0.3, 1))
		and p.helmet_accent.is_equal_approx(Color(0.95, 0.8, 0.2, 1))
		and (game.rider._rider_mats[0].get_shader_parameter("helmet_tint") as Color).is_equal_approx(p.helmet_color)
		and game.rider._rider_mats[0].get_shader_parameter("use_helmet_mask") == true)
	s._on_color("bike", false, Color(0.72, 0.18, 0.70, 1))
	check.call("ui: bike frame colour change", p.bike_frame.is_equal_approx(Color(0.72, 0.18, 0.70, 1))
		and (game.rider.bike._mats.paint.get_shader_parameter("albedo") as Color).is_equal_approx(p.bike_frame))
	s._on_color("bike", true, Color(0.96, 0.82, 0.18, 1))
	s._on_bike_part_color("trim", Color(0.9, 0.1, 0.1, 1))
	s._on_bike_part_color("tyre", Color(0.33, 0.68, 0.92, 1))
	check.call("ui: bike accent, trim and tyres change", p.bike_accent.is_equal_approx(Color(0.96, 0.82, 0.18, 1))
		and p.bike_trim.is_equal_approx(Color(0.9, 0.1, 0.1, 1)) and p.bike_tyre.is_equal_approx(Color(0.33, 0.68, 0.92, 1))
		and (game.rider.bike._mats.tan.get_shader_parameter("albedo") as Color).is_equal_approx(p.bike_tyre))
	s._on_pattern("jersey", "hoops")
	s._on_pattern("shorts", "checker")
	s._on_pattern("bidon", "dots")
	s._on_pattern("helmet", "camo")
	s._on_pattern("bike", "diagonal")
	check.call("ui: patterns chosen", p.jersey_pattern == "hoops" and p.shorts_pattern == "checker" and p.bidon_pattern == "dots"
		and p.helmet_pattern == "camo" and p.bike_pattern == "diagonal")
	s._on_skin(9)
	check.call("ui: skin tone chosen", p.skin == 9 and (game.rider._rider_mats[0].get_shader_parameter("skin_tint") as Color).is_equal_approx(RiderProfile.skin_color(9)))
	s._on_figure(1)
	check.call("ui: figure can change here", p.figure == 1)
	s._on_figure(0)

	for tab in 6:
		s._on_tab(tab)
		await tree.process_frame
		check.call("ui: tab %d builds" % tab, s._form.get_child_count() > 0)
	s._on_tab(4)
	await tree.process_frame
	s._on_overlay_choice("bike", 2)
	check.call("ui: bike SVG overlay chosen", p.bike_overlay == "preset:stars" and s._overlay_info != null and s._overlay_info.text.contains(tr("OVERLAY_STARS")), p.bike_overlay)
	s._on_tab(3)
	await tree.process_frame
	s._on_overlay_choice("helmet", 2)
	check.call("ui: helmet SVG overlay chosen", p.helmet_overlay == "preset:stars" and s._overlay_info != null
		and s._overlay_info.text.contains(tr("OVERLAY_STARS")) and game.rider._rider_mats[0].get_shader_parameter("use_helmet_overlay") == true, p.helmet_overlay)
	s._on_tab(0)
	await tree.process_frame
	s._on_overlay_choice("jersey", 1)
	check.call("ui: premade SVG overlay chosen", p.jersey_overlay == "preset:band" and s._overlay_info != null and s._overlay_info.text.contains(tr("OVERLAY_BAND")), p.jersey_overlay)

	var svg_path := "user://test_ui_overlay.svg"
	var f := FileAccess.open(svg_path, FileAccess.WRITE)
	f.store_string('<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" fill="#00ff00"/></svg>')
	f.close()
	s._pending_overlay = ["shorts", s._overlay_stepper, s._overlay_start_index]
	s._on_overlay_file(svg_path)
	check.call("ui: custom SVG file chosen", p.shorts_overlay == svg_path and s._overlay_info.text.contains("test_ui_overlay.svg"), p.shorts_overlay)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(svg_path))
	var bad_path := "user://test_ui_bad.svg"
	f = FileAccess.open(bad_path, FileAccess.WRITE)
	f.store_string("not an svg")
	f.close()
	s._on_tab(0)
	await tree.process_frame
	s._pending_overlay = ["bidon", s._overlay_stepper, s._overlay_start_index]
	s._on_overlay_file(bad_path)
	check.call("ui: broken SVG shows an error and keeps the old overlay", p.bidon_overlay == "" and s._error.visible, p.bidon_overlay)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(bad_path))

	await _keys_past_the_colours(tree, s, check)
	s.close()
	await tree.process_frame
	check.call("ui: customiser closes back to the page below", game.menu.top() is HomeScreen)
	game.menu.go("ride")
	await tree.process_frame
	var setup := game.menu.top() as RideSetupScreen
	check.call("ui: ride setup has the customise button", setup != null and setup._rider_button != null)
	if setup != null and setup._rider_button != null:
		setup._rider_button.pressed.emit()
		await tree.process_frame
		check.call("ui: ride setup opens the customiser before a ride", game.menu.top() is RiderCustomiseScreen)
		var again := game.menu.top() as RiderCustomiseScreen
		if again != null:
			again.close()
			await tree.process_frame
	await _profile_follows(tree, game, check)
	game.queue_free()
	await tree.process_frame


## The profile page lies under the customiser and is not built again when that closes:
## its rider and its choices have to take over what was chosen.
func _profile_follows(tree: SceneTree, game: Node, check: Callable) -> void:
	var p: RiderProfile = game.profile
	game.menu.go("profile")
	await tree.process_frame
	var page := game.menu.top() as ProfileScreen
	var shown: RiderAvatar = page._rider._rider
	var figure := (p.figure + 1) % RiderProfile.FIGURES.size()
	var s := game.menu.open(RiderCustomiseScreen.new()) as RiderCustomiseScreen
	await tree.process_frame
	s._on_figure(figure)
	s._on_color("jersey", false, RiderProfile.kit_color((p.kit + 1) % RiderProfile.KITS.size()))
	s._on_color("bike", false, Color(0.1, 0.7, 0.3, 1))
	s.close()
	await tree.process_frame
	check.call("ui: back on the profile page", game.menu.top() == page)
	check.call("ui: its rider wears the new jersey", (shown._rider_mats[0].get_shader_parameter("kit_tint") as Color).is_equal_approx(p.jersey_color), str(shown._rider_mats[0].get_shader_parameter("kit_tint")))
	check.call("ui: and rides the new bike", (shown.bike._mats.paint.get_shader_parameter("albedo") as Color).is_equal_approx(p.bike_frame))
	check.call("ui: and is the new figure", shown.person == RiderProfile.PERSONS[figure], shown.person)
	var choices := page._form.find_children("*", "Stepper", true, false)      # the rider, then the jersey
	check.call("ui: its choices show both", choices[0].index == figure and choices[1].index == p.kit, "%d %d" % [choices[0].index, choices[1].index])


## Up and down choose another row of colours, and past the last one they go on to the
## next setting: with the keys or a gamepad there is no other way through the page.
func _keys_past_the_colours(tree: SceneTree, s: RiderCustomiseScreen, check: Callable) -> void:
	s._on_tab(0)
	await tree.process_frame
	var picker := s._form.find_children("*", "SwatchPicker", true, false)[0] as SwatchPicker
	for action: String in ["ui_down", "ui_up"]:
		picker.show_index(0 if action == "ui_down" else picker.colors.size() - 1)
		picker.grab_focus()
		var rows := []
		for i in picker._rows():
			rows.append(int(picker.index / picker.columns))
			for down: bool in [true, false]:
				var e := InputEventAction.new()
				e.action = action
				e.pressed = down
				tree.root.push_input(e)
			await tree.process_frame
		var owner := tree.root.gui_get_focus_owner()
		check.call("ui: %s goes through the colours and on to the next setting" % action, owner != null and owner != picker, "rows %s, then %s" % [rows, owner])
