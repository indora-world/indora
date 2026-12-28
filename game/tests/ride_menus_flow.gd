# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends RefCounted
## The part of test_ride_menus.gd that needs the game's classes.

const DT := 0.1


## What a server says about a group, without a server.
class Answers extends OnlineApi:
	var world := ""      # where the group rides; "": there is no such group

	func ensure_session(_name: String, _create := true) -> Dictionary:
		return {code = 200, body = {}, error = ""}

	func info() -> Dictionary:
		return {code = 200, body = {maps = {valley = "1", fantasy = "1", volcano = "1"}}, error = ""}

	func sync_profile(_p: RiderProfile) -> Dictionary:
		return {code = 200, body = {}, error = ""}

	func join(_map: String, _version: String, _group: String, _weight := 0.0) -> Dictionary:
		if world == "":
			return {code = 404, body = {}, error = "unknown_group"}
		return {code = 409, body = {map = world}, error = "group_map"}


var _tree: SceneTree
var _check: Callable
var _game: Node
var _finished := 0


func check(name: String, ok: bool, detail := "") -> void:
	_check.call(name, ok, detail)


func run(tree: SceneTree, report: Callable) -> void:
	_tree = tree
	_check = report
	tree.root.size = Vector2i(1920, 1080)
	Settings.screenshare_tablet = true
	_game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	_game.set("given_args", PackedStringArray(["--menu=home", "--route=lake"]))
	tree.root.add_child(_game)
	await _frames(3)
	_game.system_media.enabled = false
	_game.audio_out.enabled = false
	_no_share_at_home()
	await _group_that_is_gone()
	_game.set_process(false)          # from here on this test turns the pedals
	_game.set_physics_process(false)
	_tablet()
	await _language()
	_partner_on_the_phones_map()
	await _phone_over_water()
	await _resume_from_any_page()
	await _nothing_goes_on_behind_the_results()
	_game.go_home()
	await _group_in_another_world()
	_game.go_home()
	await _settings_page()
	check("every part ran to its end", _finished == 10, str(_finished))
	_game.queue_free()
	for p: AudioStreamPlayer in Sfx.get_children():
		p.stop()
	await tree.create_timer(0.2).timeout


func _frames(n: int) -> void:
	for i in n:
		await _tree.process_frame


func _ride(seconds := 0.0, id := "lake", partner := 0.0) -> void:
	_game.menu.reset()
	_game.ride_options.merge({route = id, laps = 0, partner = partner, ghost = false, bike = "road"}, true)
	_game._begin_ride(_game.ride_options, null, 0)
	_game._waiting = false
	_game._paused = false
	_advance(seconds)


func _advance(seconds: float) -> void:
	for i in roundi(seconds / DT):
		_game._physics_frame(DT)
		_game._process_frame(DT)
		_game.hud._process(DT)


# --- The ride's menus -------------------------------------------------------------------

func _no_share_at_home() -> void:
	var view: ScreenShareView = _game.hud.screenshare_view
	var capture := view.capture
	view.capture = null      # a test never looks at the windows of this computer
	var done: bool = _game.dispatch_companion_command("screenshare_toggle")
	view.capture = capture
	check("home: the phone cannot bring out the shared screen", not done and not _game.hud.visible and not _game.hud.screenshare_view.active)
	_finished += 1


func _tablet() -> void:
	check("tablet: on the handlebar when it is switched on in the settings", _game.rider._tablet_node != null and _game.rider._tablet_node.visible)
	_finished += 1


## Every part of the display: what can be seen, and the texts on it.
func _shown(n: Node, out: PackedStringArray) -> PackedStringArray:
	for c in n.get_children():
		if c is CanvasItem:
			var seen := (c as CanvasItem).is_visible_in_tree()
			out.append("%s %s" % [c.get_class(), "-" if not seen else (c as Label).text if c is Label else "seen"])
		_shown(c, out)
	return out


func _language() -> void:
	_game.trainer.sim_power = 0.0       # stands and waits, so that the numbers stay the same
	_ride(6.0)
	_game._waiting = true
	_game.hud.set_waiting(true)
	_game.trainer._fan_connected = true
	_game._on_fan_changed(_game.trainer.fan_percent(), _game.trainer.fan_mode(), true)
	_game._meet_prev_active = true      # a call that has been on for a while
	_game.meeting_ctrl.set_demo_meeting(true, false)
	_game.hud.screenshare_view.start_demo()
	_game.hud.screenshare_view.set_size_index(2)
	_game.hud._banner.hide()            # the start's message
	_advance(0.3)
	var before := _shown(_game.hud, PackedStringArray())
	_game.reload_menus()
	_game.menu.reset()
	_advance(0.3)
	var after := _shown(_game.hud, PackedStringArray())
	var lost := PackedStringArray()
	for i in mini(before.size(), after.size()):
		if before[i] != after[i]:
			lost.append("%s -> %s" % [before[i], after[i]])
	check("language: the display in the ride is complete again", before.size() == after.size() and lost.is_empty(), "%d parts, %d changed: %s" % [before.size(), lost.size(), "; ".join(lost.slice(0, 26))])
	var view: ScreenShareView = _game.hud.screenshare_view
	check("language: the shared screen stays", view.active and view.demo_mode and view.size_idx == 2, str([view.active, view.demo_mode, view.size_idx]))
	view.stop_capture()
	_game.trainer.sim_power = 150.0

	_game.hud.ride_phone.open_phone()
	_game.reload_menus()
	check("language: the rider puts the phone away with the display", _game.rider.phone_open == _game.hud.ride_phone.is_open(), str([_game.rider.phone_open, _game.hud.ride_phone.is_open()]))

	var t: TrainerService = _game.trainer
	var spoken := TranslationServer.get_locale()
	for what: String in ["no Bluetooth", "looking", "none found", "lost"]:
		TranslationServer.set_locale("de")
		t.simulated = false
		t.bluetooth_ok = what != "no Bluetooth"
		t._searched = what == "none found"
		t._lost = what == "lost"
		t._refresh_status()
		var german := t.status
		TranslationServer.set_locale("en")
		_game.reload_menus()
		var told: String = _game.trainer.status
		t._refresh_status()
		check("language: the trainer's state follows (%s)" % what, told == t.status and told != german, "%s -> %s" % [german.replace("\n", " "), told.replace("\n", " ")])
	TranslationServer.set_locale(spoken)
	t._lost = false
	t.simulated = true
	t._refresh_status()
	await _frames(1)
	_finished += 1


## A partner turns off a little before or after the player.
func _partner_on_the_phones_map() -> void:
	_ride(2.0, "lake", 3.0)
	var partner: PacePartner = _game.partner
	var road: Route = _game.routes.filter(func(r: Route) -> bool: return r.id == "fondo_loop")[0]
	partner.turn_onto(road, road.length * 0.5, false)
	var there := road.position(partner.distance)
	var marks: Array = CompanionSnapshot.build(_game).markers.filter(func(m: Dictionary) -> bool: return m.kind == "partner")
	var off := Vector2(marks[0].x - there.x, marks[0].z - there.z).length() if marks.size() == 1 else INF
	check("phone: the partner's mark is where they ride after a turn", off < 0.2, "%.1f m off" % off)
	_finished += 1


func _phone_over_water() -> void:
	_ride(0.0, "alpine_buoys")
	var before: bool = _game.hud.ride_phone.waterproof
	_game.reload_menus()
	check("language: the phone stays in its waterproof case", before and _game.hud.ride_phone.waterproof)
	await _frames(1)
	_finished += 1


func _resume_from_any_page() -> void:
	for page: String in ["pause", "settings", "end of the ride"]:
		for command: String in ["toggle_pause", "workout_resume"]:
			_ride(12.0)
			_game.open_pause()
			if page == "settings":
				_game.menu.open(SettingsScreen.new())
			elif page == "end of the ride":
				_game.open_summary()
			await _frames(1)
			var done: bool = _game.dispatch_companion_command(command)
			await _frames(1)
			check("phone: %s goes on from the page %s" % [command, page], done and not _game._paused and not _game.menu.is_open(),
				"paused %s, a page is open %s" % [_game._paused, _game.menu.is_open()])
	_finished += 1


func _nothing_goes_on_behind_the_results() -> void:
	for command: String in ["toggle_pause", "workout_resume"]:
		_ride(12.0)
		_game.open_summary()
		var page := ResultsScreen.new()
		page.result = _game.finish_ride(true)
		_game.menu.reset(page)
		var done: bool = _game.dispatch_companion_command(command)
		await _frames(1)
		check("phone: %s leaves a saved ride alone" % command, not done and _game._paused and _game.menu.top() == page)
	_finished += 1


# --- Joining a group ----------------------------------------------------------------------

func _yes(page: Node) -> void:
	for b: Button in page.find_children("*", "Button", true, false):
		if b != page._no:
			b.pressed.emit()
			return


func _group_that_is_gone() -> void:
	Settings.online_server = "http://127.0.0.1:9"      # nobody there
	Settings.give_online_consent()
	var answers := Answers.new()
	_game.add_child(answers)
	_game.online.api = answers
	var plan: Workout = Workout.library("en")[0]
	_game.ride_options.merge({route = "lake", world = "valley", laps = 0, partner = 0.0, ghost = false, bike = "road", online = "off", group = ""}, true)
	var group: Dictionary = _game.ride_options.duplicate()
	group.merge({online = "join", group = "ABC-123", group_once = true}, true)

	await _game.start_ride(group.duplicate())
	var asked := _game.menu.top() as ConfirmScreen
	check("group: one that is gone is told", asked != null and not _game.is_riding())
	if asked == null:
		return
	asked.close()
	check("group: after 'Back' the next ride is not this group again", _game.ride_options.online == "off" and _game.ride_options.group == "", str([_game.ride_options.online, _game.ride_options.group]))

	await _game.start_ride(group.duplicate(), plan, 210)
	asked = _game.menu.top() as ConfirmScreen
	_yes(asked)
	var until := Time.get_ticks_msec() + 90000
	while (not _game.is_riding() or _game.is_loading()) and Time.get_ticks_msec() < until:
		await _tree.process_frame
	check("group: 'Ride alone' keeps the workout", _game.is_riding() and _game.wplayer.running and _game.wplayer.workout == plan and _game.wplayer.ftp == 210 and not _game.online.is_active(),
		str([_game.is_riding(), _game.wplayer.running, _game.wplayer.ftp]))
	_finished += 1


func _group_in_another_world() -> void:
	(_game.online.api as Answers).world = "fantasy"
	Settings.map_routes["fantasy"] = "mirror_rapids"      # last there: in a boat
	var opts: Dictionary = _game.ride_options.duplicate()
	opts.merge({route = "lake", world = "valley", bike = "road", online = "join", group = "ABC-123", group_once = true}, true)
	_game.set_process(true)
	await _game.start_ride(opts)
	_game.set_process(false)
	check("group: joined in another world on a road", _game.is_riding() and _game.built_map == "fantasy" and not _game.route.is_water(), str([_game.built_map, _game.route.id]))
	_game.online.stop()
	_finished += 1


# --- Settings --------------------------------------------------------------------------------

func _press(action: String) -> void:
	for down: bool in [true, false]:
		var e := InputEventAction.new()
		e.action = action
		e.pressed = down
		_tree.root.push_input(e)
	await _frames(2)


## The control in the row with this name.
func _control(page: Node, key: String) -> Control:
	for l: Label in page.find_children("*", "Label", true, false):
		if l.text == TranslationServer.translate(key) and l.is_visible_in_tree():
			var row := l.get_parent().get_parent()
			return row.get_child(row.get_child_count() - 1) if row is HBoxContainer else null
	return null


func _slider(page: Node, key: String) -> HSlider:
	return _control(page, key).get_child(0)


## The number beside a slider, as the player reads it.
func _read(page: Node, key: String) -> String:
	return (_control(page, key).get_child(1) as Label).text


func _settings_page() -> void:
	Settings.units = "metric"
	Settings.system_media = true      # switched off below: a test doesn't look for players
	Settings.fan_config = {mode = FanControl.MODE_SPEED}
	_game.menu.reset()
	var page := SettingsScreen.new()
	_game.menu.open(page)
	await _frames(3)
	page._open_tab("SET_TAB_RIDE")
	await _frames(3)

	# One of two limits moves the other.
	_slider(page, "SET_FAN_SPEED_MAX").value = 40.0
	_slider(page, "SET_FAN_SPEED_MIN").value = 38.0
	check("settings: the fan's upper speed follows the lower one", _read(page, "SET_FAN_SPEED_MAX") == "43 km/h" and Settings.fan_config.speed_max_kmh == 43.0, "%s, stored %s" % [_read(page, "SET_FAN_SPEED_MAX"), Settings.fan_config.speed_max_kmh])
	_slider(page, "SET_FAN_SPEED_MIN").value = 25.0
	_slider(page, "SET_FAN_SPEED_MAX").value = 20.0
	check("settings: the fan's upper speed stays above the lower one", _read(page, "SET_FAN_SPEED_MAX") == "30 km/h" and _slider(page, "SET_FAN_SPEED_MAX").value == 30.0, "%s, stored %s" % [_read(page, "SET_FAN_SPEED_MAX"), Settings.fan_config.speed_max_kmh])

	# Another unit reaches every row of the page, and the page stays where it is.
	var scroll := page._body.get_parent().get_parent() as ScrollContainer
	scroll.scroll_vertical = 60
	await _frames(2)
	_control(page, "SET_UNITS").grab_focus()
	await _frames(2)
	var place := scroll.scroll_vertical
	await _press("ui_right")
	check("settings: other units in the fan's rows", _read(page, "SET_FAN_SPEED_MIN") == "16 mph" and _read(page, "SET_FAN_SPEED_MAX") == "19 mph", "%s, %s" % [_read(page, "SET_FAN_SPEED_MIN"), _read(page, "SET_FAN_SPEED_MAX")])
	check("settings: other units leave the page where it was", Settings.units == "imperial" and scroll.scroll_vertical == place, "%d -> %d" % [place, scroll.scroll_vertical])

	# Rows that build the page again keep the focus, or a gamepad is stuck.
	for row: Array in [["SET_TAB_RIDE", "SET_UNITS"], ["SET_TAB_RIDE", "SET_VSHIFT_BIKE"], ["SET_TAB_RIDE", "SET_VSHIFT_PRESET"], ["SET_TAB_RIDE", "SET_FAN_MODE"],
			["SET_TAB_GRAPHICS", "SET_QUALITY"], ["SET_TAB_MUSIC", "SET_MUSIC_SYS_ENABLE"], ["SET_TAB_MEET", "SET_MEET_CAL_SOURCE"]]:
		page._open_tab(row[0])
		await _frames(2)
		var c := _control(page, row[1])
		if c == null:
			check("settings: there is a row " + str(row[1]), false)
			continue
		c.grab_focus()
		await _press("ui_accept" if c is Button else "ui_right")
		var owner := _tree.root.gui_get_focus_owner()
		check("settings: %s keeps the focus" % row[1], owner != null and owner == _control(page, row[1]), str(owner))

	_heart_rate_limits(page)
	_game.menu.reset()
	_finished += 1


func _heart_rate_limits(page: SettingsScreen) -> void:
	Settings.fan_config = {mode = FanControl.MODE_HR}
	page._open_tab("SET_TAB_RIDE")
	_slider(page, "SET_FAN_HR_MIN").value = 150.0
	_slider(page, "SET_FAN_HR_MAX").value = 120.0
	check("settings: the fan's upper heart rate stays above the lower one", _read(page, "SET_FAN_HR_MAX") == "160 bpm", "%s, stored %s" % [_read(page, "SET_FAN_HR_MAX"), Settings.fan_config.hr_max_bpm])
