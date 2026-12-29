# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends RefCounted
## The part of test_menu.gd that runs the game: the menus, a ride, another map.


## Keeps what the ride sends to the others.
class Wire extends RealtimeClient:
	var speeds: Array[float] = []
	var flags: Array[int] = []

	func is_open() -> bool:
		return true

	func send_state(_route: int, _d: float, _lane: float, speed: float, _power: float, _cadence: float, rider_flags: int) -> void:
		speeds.append(speed)
		flags.append(rider_flags)


## The real game without trainer or saving: menus, a ride, another map.
func run(tree: SceneTree, check: Callable) -> void:
	_server_default(check)
	var game: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.set("given_args", PackedStringArray(["--menu=home", "--route=lake"]))
	if game.get("given_args") != PackedStringArray(["--menu=home", "--route=lake"]):
		check.call("menu: test mode", false)      # never run a test with the real trainer and files
		return
	tree.root.add_child(game)
	await tree.process_frame
	check.call("menu: test mode", game.test_mode and game.trainer.simulated)
	check.call("menu: the test never writes your settings", Settings.transient)
	check.call("menu: home without a world", game.menu.top() is HomeScreen and game.built_map == "" and game.world.heights.is_empty())
	for tab: String in ["ride", "together", "workouts", "progress", "profile", "settings", "home", "ride"]:
		game.menu.go(tab)
		await tree.process_frame
		check.call("menu: page " + tab, game.menu.current_tab() == tab, game.menu.current_tab())
	var setup := game.menu.top() as RideSetupScreen
	await _legal(tree, game, check)
	await _together(tree, game, check)
	await _consent(tree, game, check)
	await _heart_rate_zones(tree, game, check)
	await _first_page(tree, game, check)
	await _licences(tree, game, check)
	game.menu.go("ride")
	await tree.process_frame
	setup = game.menu.top() as RideSetupScreen
	for m: String in WorldStyle.IDS:
		setup._pick_map(m)
		await tree.process_frame
		check.call("menu: choosing %s shows it without building it" % m, game.chosen_route().map == m and game.built_map == "")
	await _preparing_graphics(tree, game, check)
	game.menu.go("ride")
	await tree.process_frame
	setup = game.menu.top() as RideSetupScreen
	setup._pick_map("valley")
	setup._pick_route("lake")
	check.call("menu: the catalogue leads to the route", game.ride_options.route == "lake")

	await game.start_ride(game.ride_options)
	check.call("ride: started on the chosen map", game.is_riding() and game.built_map == "valley" and game.route.id == "lake" and not game.is_loading())
	check.call("ride: no menu in the way", not game.menu.is_open())
	for i in 20:
		await tree.process_frame
	game.trainer.sim_power = 0.0
	for i in 120:
		if game.trainer.power <= 0.0:
			break
		await tree.physics_frame
	check.call("ride: simulator reaches zero power", game.trainer.power <= 0.0, str(game.trainer.power))
	var work_at_zero_power: float = game.stats.work_joules()
	for i in 20:
		await tree.physics_frame
	check.call("ride: zero simulator power adds no work",
		is_equal_approx(game.stats.work_joules(), work_at_zero_power), str(game.stats.work_joules()))
	var work_before_pause: float = game.stats.work_joules()
	var world: Node = game.world_root
	game.open_pause()
	await tree.process_frame
	check.call("ride: pause", game.menu.top() is PauseScreen)
	for i in 20:
		await tree.physics_frame
	check.call("ride: paused time adds no work",
		is_equal_approx(game.stats.work_joules(), work_before_pause), str(game.stats.work_joules()))
	_paused_online(game, check)
	check.call("ride: no invite without a server", (game.menu.top() as PauseScreen)._group == null)
	await _consent_in_ride(tree, game, check)
	game.go_home()
	await tree.process_frame
	check.call("menu: home after a ride, the map stays", game.menu.top() is HomeScreen and game.world_root == world and game.built_map == "valley")
	for i in 20:
		await tree.process_frame
	check.call("menu: it comes alive behind the home screen", game.home.visible and game.home.map == "valley" and not game.traffic.visible and game.menu.backdrop.live > 0.0)
	game.menu.go("progress")
	for i in 60:
		await tree.process_frame
	check.call("menu: but not behind the other pages", not game.home.visible and world.process_mode == Node.PROCESS_MODE_DISABLED)

	var info := RouteCatalog.bases("fantasy")[0]
	game.ride_options.route = info.id
	await game.start_ride(game.ride_options)
	for i in 20:
		await tree.process_frame
	check.call("ride: another map replaces the first", game.built_map == "fantasy" and game.route.id == info.id and not is_instance_valid(world))
	game.go_home()
	await tree.process_frame
	var t0 := Time.get_ticks_msec()
	await game.start_ride(game.ride_options)
	check.call("ride: again on the same map without loading", game.is_riding() and Time.get_ticks_msec() - t0 < 1500, "%d ms" % (Time.get_ticks_msec() - t0))
	await _boats(tree, game, check)
	game.queue_free()
	await tree.process_frame
	await _simulated_start(tree, check)


## Low has shaders of its own, and making them stops the game for seconds: a
## loading screen has to stand in front of that, and only then.
func _preparing_graphics(tree: SceneTree, game: Node, check: Callable) -> void:
	var quality: int = Settings.quality
	var scale: float = Settings.render_scale
	var ready := Settings.shaders_ready
	Settings.shaders_ready = PackedStringArray()
	Settings.quality = 2
	game.apply_quality()
	var page := SettingsScreen.new()
	page.start_tab = _tab_index("SET_TAB_GRAPHICS")
	game.menu.open(page)
	await tree.process_frame
	var choice: Stepper = page.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n is Stepper)[0]
	choice.changed.emit(1)
	check.call("graphics: nothing to wait for between Medium and High", not game.is_loading() and Settings.quality == 1)
	await tree.process_frame
	choice = page.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n is Stepper and not n.is_queued_for_deletion())[0]
	choice.changed.emit(0)
	check.call("graphics: a loading screen before Low is applied", game.is_loading() and game._preparing != null and not game.sky.lean)
	check.call("graphics: keys pressed meanwhile do nothing", game._preparing._holds_keys)
	check.call("graphics: it says that this takes long the first time", _label_texts(game._preparing).has(TranslationServer.translate("LOAD_GRAPHICS_FIRST")))
	var back := InputEventAction.new()
	back.action = "ui_cancel"
	back.pressed = true
	tree.root.push_input(back)
	var drawn := false
	for i in 100:
		if not game.is_loading():
			break
		drawn = drawn or (game.sky.lean and not game.get_viewport().disable_3d)
		await tree.process_frame
	check.call("graphics: the world is drawn with the new shaders behind it", drawn)
	check.call("graphics: then it goes away and the page is still open", not game.is_loading() and game.sky.lean and game.menu.top() == page and game.get_viewport().disable_3d)
	check.call("graphics: remembered as ready", Settings.shaders_ready == PackedStringArray([Quality.shader_set(0)]) and Quality.shader_set(0) != Quality.shader_set(2))
	game.set_quality(2)
	while game.is_loading():
		await tree.process_frame
	game.set_quality(0)
	check.call("graphics: the second time it does not promise a long wait", not _label_texts(game._preparing).has(TranslationServer.translate("LOAD_GRAPHICS_FIRST")))
	while game.is_loading():
		await tree.process_frame
	game.menu.back()
	Settings.quality = quality
	Settings.render_scale = scale
	Settings.shaders_ready = ready
	game.apply_quality()


## `--simulate` rides ahead before the first frame: a lap crossed on the way must
## find the finish line already standing.
func _simulated_start(tree: SceneTree, check: Callable) -> void:
	var args := PackedStringArray(["--route=lake", "--power=450", "--simulate=900"])
	var game: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.set("given_args", args)
	if game.get("given_args") != args:
		check.call("simulate: test mode", false)
		return
	tree.root.add_child(game)
	await tree.process_frame
	await tree.process_frame
	check.call("simulate: the finish line stands", game.finish != null and game.finish.is_inside_tree())
	check.call("simulate: a lap crossed on the way is counted", game.laps.size() >= 1 and game._lap_index >= 1, "%d laps, index %d" % [game.laps.size(), game._lap_index])
	game.queue_free()
	await tree.process_frame


## From the road onto the river, over its end and back onto the bike.
func _boats(tree: SceneTree, game: Node, check: Callable) -> void:
	game.go_home()
	await tree.process_frame
	var run: RouteInfo = RouteCatalog.water("fantasy")[0]
	game.ride_options.merge({route = run.id, boat = RidePhysics.BOAT_CANOE, partner = 2.0, ghost = true, laps = 0}, true)
	await game.start_ride(game.ride_options)
	for i in 20:
		await tree.process_frame
	check.call("boats: a canoe on the river, the bike put away", game.is_riding() and game.route.id == run.id and game.boat != null and game.physics.boat == RidePhysics.BOAT_CANOE and not game.rider.visible)
	check.call("boats: no traffic, partner or ghost on the water", game.traffic == null and game.partner == null and game.ghost == null)
	check.call("boats: the phone is in its pouch", game.hud.ride_phone.waterproof)
	# Over the finish line: the run starts again at the source.
	game._place_at(game.route.length - 3.0)
	game._lap_valid = true      # as if ridden from the source
	game._waiting = false
	game.physics.speed = 4.0
	var climbed: float = game.climbed
	for i in 200:
		await tree.physics_frame
		if game.route.lap_index(game.distance) > 0:
			break
	for i in 5:
		await tree.process_frame
	check.call("boats: the next run starts at the top", game.route.lap_index(game.distance) == 1 and game.laps.size() == 1, "%d laps" % game.laps.size())
	check.call("boats: going back up is not climbing", game.climbed == climbed)
	game.go_home()
	await tree.process_frame
	check.call("boats: ashore again", game.boat == null and game.rider.visible and not game.hud.ride_phone.waterproof)
	game.ride_options.merge({route = RouteCatalog.bases("fantasy")[0].id, partner = 0.0}, true)
	await game.start_ride(game.ride_options)
	for i in 20:
		await tree.process_frame
	check.call("boats: back on the bike, with the traffic", game.boat == null and game.physics.boat == "" and game.traffic != null)
	game.go_home()
	await tree.process_frame


## The page for riding with others, without and with a server address (nothing
## listens on the one used here).
func _together(tree: SceneTree, game: Node, check: Callable) -> void:
	var settings: Node = tree.root.get_node("Settings")
	var before: String = settings.online_server
	settings.online_server = ""
	game.menu.go("together")
	await tree.process_frame
	var page := game.menu.top() as GroupRideScreen
	check.call("together: without a server it offers to set one up", page != null and page._join == null and page.first_focus() != null)
	settings.online_server = "http://127.0.0.1:9"
	page.refresh()
	await tree.process_frame
	check.call("together: with a server, join needs a whole code", page._join != null and page._join.disabled)
	page._code.text = "abc234"
	page._typed(page._code.text)
	check.call("together: a code can be joined", not page._join.disabled and page._code.text == "ABC234")
	var here: String = game.chosen_route().map
	var away: String = WorldStyle.IDS.filter(func(id: String) -> bool: return id != here)[0]
	page._out_now(3, {away: 3})
	check.call("together: it leads to where the others are", page._world == away, page._world)
	page._out_now(4, {here: 1, away: 3})
	check.call("together: but stays with those on your map", page._world == here, page._world)
	settings.online_server = before


## Riding with others waits for the rider's consent: before it nothing is sent.
func _consent(tree: SceneTree, game: Node, check: Callable) -> void:
	var before: String = Settings.online_server
	Settings.online_server = "http://127.0.0.1:9"
	Settings.online_consent = {}
	game.menu.go("ride")
	await tree.process_frame
	var opts: Dictionary = game.ride_options.duplicate()
	opts.merge({online = "public", route = "lake", world = "valley"}, true)
	game.start_ride(opts)
	await tree.process_frame
	var page := game.menu.top() as OnlineConsentScreen
	check.call("consent: a ride with others asks first", page != null and not game.is_loading() and not game.is_riding() and not game.online.is_active() and not game.online_api.has_account())
	if page == null:
		Settings.online_server = before
		return
	var texts := _label_texts(page)
	check.call("consent: it says what goes where", OnlineConsentScreen.paragraphs().all(func(p: String) -> bool: return texts.has(p))
		and OnlineConsentScreen.paragraphs()[0].contains("127.0.0.1:9"))
	check.call("consent: riding alone is the other answer", texts.has(TranslationServer.translate("ONLINE_RIDE_ALONE")) and page.can_go_back() and page.first_focus() == page._no)
	page.close()
	await tree.process_frame
	check.call("consent: going back starts nothing", game.menu.top() is RideSetupScreen and not Settings.online_consented() and not game.is_loading())
	opts.group_once = true
	game.start_ride(opts)
	await tree.process_frame
	page = game.menu.top() as OnlineConsentScreen
	check.call("consent: from the group page the other answer is not now", page != null and _label_texts(page).has(TranslationServer.translate("ONLINE_CONSENT_NO")))
	page.close()
	await tree.process_frame

	var went := [0]
	var then := func() -> void: went[0] += 1
	game.with_online_consent(then)
	await tree.process_frame
	page = game.menu.top() as OnlineConsentScreen
	page._yes.pressed.emit()
	await tree.process_frame
	check.call("consent: agreeing goes on and is kept", went[0] == 1 and Settings.online_consented() and game.menu.top() is RideSetupScreen and str(Settings.online_consent.on) != "")
	game.with_online_consent(then)
	check.call("consent: it is asked once", went[0] == 2 and game.menu.top() is RideSetupScreen)
	Settings.online_server = "http://127.0.0.1:10"
	check.call("consent: another server needs its own", not Settings.online_consented())
	Settings.online_server = "http://127.0.0.1:9"
	Settings.online_consent.version = Settings.CONSENT_VERSION - 1
	check.call("consent: so does a changed text", not Settings.online_consented())

	Settings.give_online_consent()
	var online := SettingsScreen.new()
	online.start_tab = _tab_index("SET_TAB_ONLINE")
	game.menu.open(online)
	await tree.process_frame
	var withdraw := _button(online, TranslationServer.translate("SET_ONLINE_WITHDRAW"))
	check.call("consent: settings show it, and no data without an account", withdraw != null and withdraw.is_visible_in_tree() and _button(online, TranslationServer.translate("SET_ONLINE_DATA_SHOW")).disabled)
	withdraw.pressed.emit()
	check.call("consent: and take it back", not Settings.online_consented() and not withdraw.is_visible_in_tree() and _label_texts(online).has(TranslationServer.translate("SET_ONLINE_WITHDRAWN")))
	# Consent and account are those for the server whose address is entered.
	Settings.give_online_consent()
	game.online_api._keys_for(Settings.online_server).device_id = "gh-test"
	var address := online.find_children("*", "LineEdit", true, false)[0] as LineEdit
	var data := _button(online, TranslationServer.translate("SET_ONLINE_DATA_SHOW"))
	var del := _button(online, TranslationServer.translate("SET_ONLINE_DELETE"))
	address.text_changed.emit("http://127.0.0.1:10")
	check.call("account: none on another server", data.disabled and del.disabled and not withdraw.is_visible_in_tree())
	address.text_changed.emit("http://127.0.0.1:9")
	check.call("account: there again with the first address", not data.disabled and not del.disabled and withdraw.is_visible_in_tree())
	del.pressed.emit()
	var asked := del.text == TranslationServer.translate("SET_ONLINE_DELETE_CONFIRM")
	address.text_changed.emit("http://127.0.0.1:10")
	check.call("account: deleting it asks again after a change of the server", asked and del.text == TranslationServer.translate("SET_ONLINE_DELETE"))
	game.online_api._keys.clear()
	game.menu.back()
	await tree.process_frame
	Settings.online_server = before


## The same from the pause menu: open ride and invitation.
func _consent_in_ride(tree: SceneTree, game: Node, check: Callable) -> void:
	var before: String = Settings.online_server
	Settings.online_server = "http://127.0.0.1:9"
	Settings.online_consent = {}
	game.menu.back()
	game.open_pause()
	await tree.process_frame
	var pause := game.menu.top() as PauseScreen
	for ask: Callable in [pause._public_pressed, pause._group_pressed]:
		ask.call()
		await tree.process_frame
		check.call("consent: the pause menu asks first", game.menu.top() is OnlineConsentScreen and not game.online.is_active())
		game.menu.back()
		await tree.process_frame
		check.call("consent: not now leads back to the pause menu", game.menu.top() == pause and not game.online.is_active())
	pause._public_pressed()
	await tree.process_frame
	(game.menu.top() as OnlineConsentScreen)._yes.pressed.emit()
	await tree.process_frame
	check.call("consent: agreeing joins the open ride and rides on", game.online.is_active() and not game.menu.is_open())
	game.withdraw_online_consent()
	check.call("consent: withdrawing ends the shared ride, not the ride", not game.online.is_active() and game.is_riding())
	Settings.online_server = before
	game.open_pause()
	await tree.process_frame


## The first page asks for weight and FTP before name and look, and shows all of it
## at once on a computer, in both languages.
func _first_page(tree: SceneTree, game: Node, check: Callable) -> void:
	var lang := TranslationServer.get_locale()
	for l: String in Settings.LANGUAGES:
		TranslationServer.set_locale(l)
		var page := ProfileScreen.new()
		page.first_run = true
		game.menu.reset(page)
		for i in 3:
			await tree.process_frame
		var name_edit := page._form.find_children("*", "LineEdit", true, false)[0] as LineEdit
		check.call("first page, %s: weight before the name" % l, page._weight_lbl.global_position.y < name_edit.global_position.y,
			"%s %s" % [page._weight_lbl.global_position.y, name_edit.global_position.y])
		var scroll: Node = page._form
		while not scroll is ScrollContainer:
			scroll = scroll.get_parent()
		var room := (scroll as ScrollContainer).size.y - (page.size.y - 1080.0)      # on a screen of 16:9
		check.call("first page, %s: nothing is cut off" % l, page._form.size.y > 300.0 and page._form.get_combined_minimum_size().y <= room,
			"%d of %d" % [page._form.get_combined_minimum_size().y, room])
		check.call("first page, %s: the button is on the screen" % l, page.get_global_rect().encloses(page._go.get_global_rect()))
	TranslationServer.set_locale(lang)
	game.menu.reset(HomeScreen.new())
	await tree.process_frame


## Zones by hand on the profile page: they start from the maximum, and a limit
## that is moved takes the next slider with it.
func _heart_rate_zones(tree: SceneTree, game: Node, check: Callable) -> void:
	var p: RiderProfile = game.profile
	var before := [p.max_hr, p.threshold_hr, p.hr_basis, p.hr_manual]
	p.max_hr = 190
	p.threshold_hr = 0
	p.hr_basis = HrZones.From.MAXIMUM
	p.hr_manual = PackedInt32Array()
	game.menu.go("profile")
	await tree.process_frame
	var page := game.menu.top() as ProfileScreen
	check.call("profile: heart-rate zones from the maximum", page._hr_zones.visible and not page._hr_hand.visible
		and (page._hr_zones.get_child(1) as Label).text == "Z2  114–132", (page._hr_zones.get_child(1) as Label).text)
	p.use_hr_basis(HrZones.From.THRESHOLD)
	page._show_hr_zones()
	check.call("profile: an unknown threshold is asked for", page._hr_threshold.visible and page._hr_missing.visible and not page._hr_zones.visible)
	p.use_hr_basis(HrZones.From.MAXIMUM)
	p.use_hr_basis(HrZones.From.MANUAL)
	page._show_hr_zones()
	page._hr_sliders[1].value = 160
	check.call("profile: a limit set by hand moves the next one", p.hr_limits() == PackedInt32Array([114, 160, 161, 171])
		and page._hr_sliders.map(func(s: HSlider) -> int: return roundi(s.value)) == [114, 160, 161, 171], str(p.hr_limits()))
	p.max_hr = before[0]
	p.threshold_hr = before[1]
	p.hr_basis = before[2]
	p.hr_manual = before[3]


## The licence texts the game ships, and the way to them from the credits.
func _licences(tree: SceneTree, game: Node, check: Callable) -> void:
	var source := FileAccess.get_file_as_string(LicensesScreen.FILE)
	var pages := LicensesScreen.pages(source)
	var all := "\n".join(pages)
	check.call("licences: the game ships the licence texts", pages.size() >= 2 and source.length() > 100000, str(pages.size()))
	check.call("licences: they hold the licences we are under",
		all.contains("Apache License") and all.contains("Permission is hereby granted") and all.contains("Mozilla Public License")
		and all.contains("Redistribution and use in source and binary forms"))
	check.call("licences: and the engine's components", all.contains("Godot Engine") and all.contains("FreeType"))
	check.call("licences: as plain text, in pages of a size a phone can show",
		not all.contains("```") and not all.contains("<!--") and pages.size() <= 40
		and Array(pages).all(func(p: String) -> bool: return p.length() < LicensesScreen.PAGE_CHARS * 2))
	var presets := FileAccess.get_file_as_string("res://export_presets.cfg")
	check.call("licences: every export preset packs them",
		presets.count("include_filter=\"") > 0 and presets.count("legal/*.md") == presets.count("include_filter=\"workouts"))
	var csv := FileAccess.open("res://i18n/strings.csv", FileAccess.READ)
	var credits := PackedStringArray()
	while not csv.eof_reached():
		var cells := csv.get_csv_line()
		if cells.size() >= 3 and cells[0] == "HELP_CREDITS_TEXT":
			credits = cells
	var all_cc_by := credits.size() == Settings.LANGUAGES.size() + 1
	for i in range(1, credits.size()):
		if not credits[i].contains("creativecommons.org/licenses/by/4.0"):
			all_cc_by = false
	check.call("licences: the CC BY credits carry the licence link, in every language", all_cc_by)
	var help := HelpScreen.new()
	game.menu.open(help)
	await tree.process_frame
	var button := _button(help, TranslationServer.translate("LICENSES_OPEN"))
	check.call("licences: the credits lead to them", button != null)
	if button == null:
		return
	button.pressed.emit()
	await tree.process_frame
	var screen := game.menu.top() as LicensesScreen
	check.call("licences: the screen opens", screen != null)
	if screen == null:
		return
	check.call("licences: with the first page", screen._text.text == pages[0] and screen._prev.disabled and not screen._next.disabled)
	screen._next.pressed.emit()
	await tree.process_frame
	check.call("licences: next turns the page", screen._page == 1 and screen._text.text == pages[1] and not screen._prev.disabled)
	for i in pages.size():
		screen._next.pressed.emit()
	check.call("licences: the last page has no next", screen._page == pages.size() - 1 and screen._next.disabled and screen._text.text == pages[-1])
	screen.close()
	await tree.process_frame
	check.call("licences: back returns to the credits", game.menu.top() == help)


func _button(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node as Button
	for c in node.get_children():
		var found := _button(c, text)
		if found != null:
			return found
	return null


## The imprint, the privacy notice and the health notice, and the notice that starts the game.
func _legal(tree: SceneTree, game: Node, check: Callable) -> void:
	var missing: Array[String] = []
	var spoiled: Array[String] = []
	var email := RegEx.create_from_string("[\\w.+-]+@[\\w-]+\\.[\\w.-]*\\w")
	for loc: String in Settings.LANGUAGES:
		var t := TranslationServer.get_translation_object(loc)
		for key: String in LegalNotices.keys():
			var text := str(t.get_message(key)).strip_edges()
			if text == "":
				missing.append(loc + ":" + key)
			for address in email.search_all(text):
				if not address.get_string().ends_with("@indora.world"):
					spoiled.append(loc + ":" + key)
	check.call("legal: every text is there, in English and German", missing.is_empty(), str(missing))
	check.call("legal: they name addresses of the project only", spoiled.is_empty(), str(spoiled))
	var de := TranslationServer.get_translation_object("de")
	var imprint := " ".join(LegalNotices.IMPRINT.map(func(k: String) -> String: return str(de.get_message(k))))
	check.call("legal: the imprint names the provider, the partners and a contact",
		imprint.contains("Indora GbR") and imprint.contains("Hauptstraße 57b") and imprint.contains("63927 Bürgstadt")
		and imprint.contains("Florian Fürst") and imprint.contains("Brendan Le Foll") and imprint.contains("@indora.world"))
	var privacy := " ".join(LegalNotices.PRIVACY.map(func(p: Array) -> String: return str(de.get_message(p[1]))))
	check.call("legal: the privacy notice says who, what, why, how long and the rights",
		privacy.contains("privacy@indora.world") and privacy.contains("Art. 6") and privacy.contains("Konto löschen")
		and privacy.contains("Aufsichtsbehörde") and privacy.contains("Herzfrequenz wird nie gesendet"))
	check.call("legal: and the consent, the withdrawal, the year without use, the backups and the right to object",
		privacy.contains("Art. 9 Abs. 2 lit. a") and privacy.contains("widerrufen") and privacy.contains("12 Monate")
		and privacy.contains("sieben Wochen") and privacy.contains("Dieselbe Seite zeigt") and str(de.get_message("LEGAL_PRIV_OBJECT")).contains("Art. 21"))
	check.call("legal: and what the host's access log keeps of the IP address, and for how long",
		privacy.contains("Zugriffsprotokoll") and privacy.contains("IP-Adresse in gekürzter Form") and privacy.contains("nach 8 Tagen gelöscht"))

	var rules := " ".join(LegalNotices.RULES.map(func(k: String) -> String: return str(de.get_message(k))))
	check.call("legal: the rules name a contact for reports and the way to object", rules.contains("conduct@indora.world") and rules.contains("prüfen es erneut"))

	check.call("health: a test run starts without the notice", not (game.menu.top() is HealthNoticeScreen))
	var below: MenuScreen = game.menu.top()
	game.menu.open(HealthNoticeScreen.new())
	await tree.process_frame
	var notice := game.menu.top() as HealthNoticeScreen
	var texts := _label_texts(notice)
	check.call("health: the notice has its title, every paragraph and the button",
		notice != null and texts.has(TranslationServer.translate("HEALTH_START_TITLE")) and texts.has(TranslationServer.translate("HEALTH_START_OK"))
		and LegalNotices.health_paragraphs().all(func(p: String) -> bool: return texts.has(p)))
	check.call("health: Esc and Back do not close it, the button has the focus", not notice.can_go_back() and notice.first_focus() is Button)
	notice.on_cancel()
	await tree.process_frame
	check.call("health: so it is still there", game.menu.top() == notice)
	(notice.first_focus() as Button).pressed.emit()
	await tree.process_frame
	check.call("health: the button leads back to the screen below", game.menu.top() == below)

	var about := _tab_index("SET_TAB_ABOUT")
	var st := SettingsScreen.new()
	st.start_tab = about
	game.menu.open(st)
	await tree.process_frame
	texts = _label_texts(st)
	check.call("legal: About has the credits, licence, imprint, privacy and health notice on a computer too",
		texts.has(TranslationServer.translate("HELP_CREDITS")) and texts.has(TranslationServer.translate("LEGAL_IMPRINT"))
		and texts.has(TranslationServer.translate("LEGAL_PRIVACY")) and texts.has(TranslationServer.translate("LEGAL_HEALTH")))
	check.call("about: and the version", texts.has(AppVersion.label()), AppVersion.label())
	game.menu.back()
	var online := SettingsScreen.new()
	online.start_tab = _tab_index("SET_TAB_ONLINE")
	game.menu.open(online)
	await tree.process_frame
	var open_notice: Button
	for b: Node in online.find_children("*", "Button", true, false):
		if (b as Button).text == TranslationServer.translate("SET_ONLINE_PRIVACY_OPEN"):
			open_notice = b
	check.call("legal: the online page leads to the privacy notice", open_notice != null)
	if open_notice != null:
		open_notice.pressed.emit()
		await tree.process_frame
		check.call("legal: and the notice opens", online._tab == about and _label_texts(online).has(TranslationServer.translate("LEGAL_PRIVACY")))
	game.menu.back()
	await tree.process_frame


func _tab_index(id: String) -> int:
	return SettingsScreen.TABS.map(func(t: Array) -> String: return t[0]).find(id)


func _label_texts(node: Node, out := PackedStringArray()) -> PackedStringArray:
	if node is Label:
		out.append((node as Label).text)
	elif node is Button:
		out.append((node as Button).text)
	for c in node.get_children():
		_label_texts(c, out)
	return out


## The server takes a jump from 0 to riding speed for cheating, so a paused ride
## tells it the speed it goes on with.
func _paused_online(game: Node, check: Callable) -> void:
	var wire := Wire.new()
	var speed: float = game.physics.speed
	game.physics.speed = 8.0
	game.online._client = wire
	game.online.status = OnlineRide.Status.ONLINE
	game._send_online(1.0)
	check.call("ride: a pause is sent with the speed the ride goes on with",
		wire.speeds.size() == 1 and wire.speeds[0] == 8.0 and wire.flags[0] == RealtimeClient.FLAG_PAUSED, "%s %s" % [wire.speeds, wire.flags])
	game.online.status = OnlineRide.Status.OFF
	game.online._client = null
	game.physics.speed = speed


## A new install uses the preset server; an own address and a field cleared on purpose stay.
func _server_default(check: Callable) -> void:
	var script := load("res://scripts/core/settings.gd") as GDScript
	var preset: String = script.get_script_constant_map().DEFAULT_SERVER
	var path := "user://test_server.cfg"
	check.call("settings: the preset is the address of the server", preset == "https://indora.world/server")
	for c: Array in [["never saved", null, preset], ["cleared", "", ""], ["an own address", "https://own.example", "https://own.example"]]:
		var cfg := ConfigFile.new()
		cfg.set_value("online", "chat", c[1] == null)
		if c[1] != null:
			cfg.set_value("online", "server", c[1])
		cfg.save(path)
		var settings: Node = script.new()
		settings.load_settings(path)
		check.call("settings: server address, " + c[0], settings.online_server == c[2] and settings.online_chat == (c[1] == null), settings.online_server)
		settings.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
