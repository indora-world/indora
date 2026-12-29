# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends RefCounted
## The part of test_phone_ui.gd that needs the game's classes.

const SCAN_LINK := """extends Node
var connected := false
var scans := 0
func scan(_seconds: float) -> void: scans += 1
"""
const KEYS_GAME := """extends Node
var trainer := TrainerService.new()
var wplayer := WorkoutPlayer.new()
var hud = null
var menu = null
var sent: Array = []
func is_riding() -> bool: return true
func is_loading() -> bool: return false
func _emit_ui_action(action: String) -> void: sent.append(action)
"""
const KEYS_HUD := """extends CanvasLayer
var workout_panel := Control.new()
func keep_right(_taken: float, _top := INF) -> void: pass
func set_touch_keys(_on: bool) -> void: pass
"""
const TURN_GAME := """extends Node
var turns: Array = []
func choose_turn(option: int) -> void: turns.append(option)
"""
const KEYS_MENU := """extends RefCounted
func is_open() -> bool: return false
"""


## Collects what the engine reports as an error; a script goes on after most of them.
class ErrorLog extends Logger:
	var found := PackedStringArray()
	var _lock := Mutex.new()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor: bool, type: int, traces: Array[ScriptBacktrace]) -> void:
		if type == ERROR_TYPE_WARNING:
			return
		_lock.lock()
		found.append("%s %s %s" % [code, rationale, traces[0].format() if not traces.is_empty() else ""])
		_lock.unlock()


var _finished := 0


func run(tree: SceneTree, check: Callable) -> void:
	_tabs(check)
	_bike_note(check)
	_quality(check)
	Mobile.active = true
	await _keys(tree, check)
	await _ride_display(tree, check)
	await _swipes(tree, check)
	await _menus(tree, check)
	check.call("every part ran to its end", _finished == 4)      # an error would only cut it short
	Mobile.active = false


func _tabs(check: Callable) -> void:
	var ids := func(list: Array[int]) -> Array:
		return list.map(func(i: int) -> String: return SettingsScreen.TABS[i][0])
	var phone: Array = ids.call(SettingsScreen.shown_tabs(true))
	var pc: Array = ids.call(SettingsScreen.shown_tabs(false))
	check.call("settings: a phone has no list of keys and buttons", not phone.has("SET_TAB_CONTROLS"))
	check.call("settings: but the credits, licence and notices, as About, on a computer too", phone.has("SET_TAB_ABOUT") and pc.has("SET_TAB_ABOUT"))
	check.call("settings: a computer keeps its controls", pc.has("SET_TAB_CONTROLS"))
	check.call("settings: music and meetings are for the phone in the ride, which a phone does not bring out", not phone.has("SET_TAB_MUSIC") and not phone.has("SET_TAB_MEET") and pc.has("SET_TAB_MUSIC") and pc.has("SET_TAB_MEET"))
	check.call("settings: the stream to Home Assistant stays", phone.has("SET_TAB_HA"))
	check.call("settings: both have the rest", ["SET_TAB_RIDE", "SET_TAB_GRAPHICS", "SET_TAB_AUDIO", "SET_TAB_ONLINE"].all(func(t: String) -> bool: return phone.has(t) and pc.has(t)))
	var missing := PackedStringArray()
	var old := TranslationServer.get_locale()
	for locale: String in Settings.LANGUAGES:
		TranslationServer.set_locale(locale)
		for key: String in ["SET_TAB_ABOUT", "SETUP_RIDE_SETTINGS", "SETUP_RIDE", "HUD_HINT_TOUCH"]:
			if str(TranslationServer.translate(key)) == key:
				missing.append(locale + " " + key)
	TranslationServer.set_locale(old)
	check.call("settings: the new texts are in both languages", missing.is_empty(), ", ".join(missing))


func _bike_note(check: Callable) -> void:
	var road: RouteInfo = null
	var trail: RouteInfo = null
	var water: RouteInfo = null
	for m: String in WorldStyle.IDS:
		for r in RouteCatalog.bases(m):
			if r.is_mtb():
				trail = r
			elif road == null:
				road = r
		for r in RouteCatalog.water(m):
			water = r
	var hardtail := RidePhysics.BIKE_HARDTAIL
	var racer: String = RidePhysics.BIKES.filter(func(b: String) -> bool: return b != hardtail)[0]
	check.call("bike note: there are routes of each kind", road != null and trail != null and water != null)
	check.call("bike note: a road bike on the road says nothing", RideSetupScreen.bike_note(racer, road) == "")
	check.call("bike note: a mountain bike on a trail says nothing", RideSetupScreen.bike_note(hardtail, trail) == "")
	check.call("bike note: a mountain bike on the road does", RideSetupScreen.bike_note(hardtail, road) != "")
	check.call("bike note: a road bike on a trail does", RideSetupScreen.bike_note(racer, trail) != "")
	check.call("bike note: on the water it does not", RideSetupScreen.bike_note(hardtail, water) == "")


## A computer keeps the preset it chose; only a phone is fixed (OS feature "mobile").
func _quality(check: Callable) -> void:
	var path := "user://test_quality.cfg"
	var cfg := ConfigFile.new()
	cfg.set_value("graphics", "quality", 3)
	cfg.save(path)
	var before: int = Settings.quality
	Settings.load_settings(path)
	check.call("quality: a computer keeps its choice", Settings.quality == 3 and not Quality.fixed())
	Settings.quality = before
	DirAccess.remove_absolute(path)


func _stub(source: String) -> Object:
	var script := GDScript.new()
	script.source_code = source
	script.reload()
	return script.new()


## The effort keys of the ride: out of reach until the key on the right is pressed.
func _keys(tree: SceneTree, check: Callable) -> void:
	var game: Node = _stub(KEYS_GAME)
	game.menu = _stub(KEYS_MENU)
	game.trainer.simulated = true
	tree.root.add_child(game)
	var touch := TouchControls.new(game)
	game.add_child(touch)
	await tree.process_frame
	await tree.process_frame
	check.call("touch: only one key is on the right at first", touch._tune.is_visible_in_tree() and not touch._effort.visible)
	check.call("touch: and it is not at the edge", touch._corner.offset_right <= -(TouchControls.EDGE + TouchControls.INSET))
	for c in touch._left.get_children():
		if c is Button:
			(c as Button).pressed.emit()
	check.call("touch: no key brings out a phone in the ride", not game.sent.has("indora_phone"), str(game.sent))
	game.sent.clear()
	touch._tune.pressed.emit()
	touch._process(0.0)
	check.call("touch: it brings out power, coast", touch._effort.visible and touch._effort.get_child_count() == 3)
	game.sent.clear()
	var more: Button = touch._effort.get_child(2)     # coast, − W, + W
	more.button_down.emit()
	check.call("touch: + W sends its action", game.sent == ["indora_power_up"], str(game.sent))
	more.button_up.emit()
	touch._process(TouchControls.OPEN_FOR - 1.0)
	check.call("touch: the keys stay for a while after a press", touch._effort.visible)
	touch._process(2.0)
	check.call("touch: and go again", not touch._effort.visible)

	touch._tune.pressed.emit()
	touch._process(0.0)
	game.sent.clear()
	more.button_down.emit()
	touch._process(TouchControls.OPEN_FOR * 2.0)
	check.call("touch: a held key repeats and keeps them out", touch._effort.visible and game.sent.size() >= 2, str(game.sent.size()))
	more.button_up.emit()
	touch._process(TouchControls.OPEN_FOR + 1.0)
	check.call("touch: let go, they go again", not touch._effort.visible)

	touch._tune.pressed.emit()
	touch._process(0.0)
	check.call("touch: back closes them first", touch.close_sheet())
	touch._process(0.0)
	check.call("touch: and then there is nothing to close", not touch._effort.visible and not touch.close_sheet())
	touch._tune.pressed.emit()
	touch._process(0.0)
	touch._tune.pressed.emit()
	touch._process(0.0)
	check.call("touch: the key brings them out and puts them away", not touch._effort.visible)
	game.wplayer.running = true
	game.hud = _stub(KEYS_HUD)
	var shown: Control = game.hud.workout_panel
	shown.size = Vector2(1060, 146)
	shown.position = Vector2(100, tree.root.get_visible_rect().size.y - 200.0)
	game.hud.add_child(shown)
	game.add_child(game.hud)
	touch._tune.pressed.emit()
	for i in 4:
		await tree.process_frame
	var panel: Rect2 = game.hud.workout_panel.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, game.hud.workout_panel.size)
	var row: Rect2 = touch._effort.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, touch._effort.size)
	check.call("touch: the effort keys do not cover the workout panel %.0f/%.0f" % [row.end.y, panel.position.y],
		game.hud.workout_panel.visible and row.end.y <= panel.position.y)
	check.call("touch: in a workout they stand above the key, clear of its panel", touch._effort.visible
		and touch._effort.get_global_rect().end.y <= touch._tune.get_global_rect().position.y)
	check.call("touch: a workout adds no skip or percent keys", touch._workout.get_child_count() == 0 and not touch._workout.visible)
	game.queue_free()
	await tree.process_frame

	# On the road's slope (no simulator, no gears) there is nothing to change: no key at all.
	var slope: Node = _stub(KEYS_GAME)
	slope.menu = _stub(KEYS_MENU)
	tree.root.add_child(slope)
	var bare := TouchControls.new(slope)
	slope.add_child(bare)
	for i in 3:
		await tree.process_frame
	check.call("touch: on the slope there are no effort keys, so no key", bare._effort.get_child_count() == 0 and not bare._corner.visible)
	slope.queue_free()
	await tree.process_frame
	_finished += 1


## The next junction: straight on is the route's own way, and there is a road on each side.
func _junction() -> RideNavigator:
	var nav := RideNavigator.new()
	nav.active_junction = RideNavigator.Junction.new()
	nav.dist_to_junction = 60.0
	nav.prompt_alpha = 1.0
	for way: Array in [["straight", 0.0], ["left", 1.4], ["right", -1.4]]:
		var b := RideNavigator.Branch.new()
		b.turn_kind = way[0]
		b.angle = way[1]
		nav.active_options.append(b)
	return nav


func _turns(hud: RideHud, check: Callable) -> void:
	var game: Node = _stub(TURN_GAME)
	hud.game = game
	var nav := _junction()
	hud.set_turn_choice(nav, true)
	var shown := ""
	var high := true
	for pill: Control in hud._turn_row.get_children():
		shown += (pill.get_child(0) as Label).text.left(1)
		high = high and pill.custom_minimum_size.y * float(hud.get_meta("ui_scale", 1.0)) >= Mobile.TOUCH - 0.1
		pill.gui_input.emit(_mouse(Vector2(5, 5), true))
		pill.gui_input.emit(_mouse(Vector2(5, 5), false))
	check.call("ride: the directions stand from left to right", shown == "←↑→", shown)
	check.call("ride: a thumb can hit them", high)
	check.call("ride: a tap chooses the direction under it", game.turns == [1, 0, 2], str(game.turns))
	hud.game = null
	game.free()


func _ride_display(tree: SceneTree, check: Callable) -> void:
	var hud := RideHud.new()
	hud.process_mode = Node.PROCESS_MODE_DISABLED      # there is no ride to show
	hud.visible = false      # nor a route to draw
	tree.root.add_child(hud)
	await tree.process_frame
	await tree.process_frame
	hud.show_hint()
	hud.keep_right(100.0)
	check.call("ride: the hint shows while the lap card is out of its way", hud._hint.visible)
	hud.keep_right(300.0, 0.0)
	check.call("ride: and goes when the keys push the lap card there", not hud._hint.visible)
	check.call("ride: keys that stand high take the small lap's place", not hud._loop_box.visible)
	hud.keep_right(100.0)
	check.call("ride: and it comes back when they go", hud._loop_box.visible)
	check.call("ride: a phone brings out no phone of its own", hud.ride_phone == null)
	_turns(hud, check)
	hud.queue_free()
	await tree.process_frame
	_finished += 1


func _mouse(at: Vector2, down: bool) -> InputEventMouseButton:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	e.position = at
	e.global_position = at
	return e


## Devices while the phone's owner has not allowed Bluetooth, after that, and with Bluetooth off.
func _bluetooth(tree: SceneTree, game: Node, check: Callable) -> void:
	var t: TrainerService = game.trainer
	var link: Node = _stub(SCAN_LINK)
	t._link = link
	t.set_simulator(false)
	t.may_use_bluetooth = func() -> bool: return false
	game.menu.go("devices")
	for i in 3:
		await tree.process_frame
	var page := game.menu.top() as DevicesScreen
	check.call("bluetooth: no search before it is allowed", link.scans == 0 and not t.is_searching())
	check.call("bluetooth: Devices says why and has the button for it", _shown(page, "DEV_ALLOW_BT") and page._allow.is_visible_in_tree() and page.first_focus() == page._allow)
	check.call("bluetooth: the other pages lead there", t.status == TranslationServer.translate("TRAINER_NOT_ALLOWED"), t.status)
	t.may_use_bluetooth = func() -> bool: return true
	t.rescan()
	check.call("bluetooth: once allowed it searches", link.scans == 1 and t.is_searching() and not page._allow.visible and _shown(page, "DEV_STATE_SEARCHING"))
	t._on_adapter_missing("")
	t.rescan()
	check.call("bluetooth: while it is off no card claims to search", link.scans == 2 and _shown(page, "DEV_NO_BT") and not _shown(page, "DEV_STATE_SEARCHING"))
	t._link = null
	link.free()
	t._on_scan_finished()
	t.set_simulator(true)
	game.menu.go("home")
	await tree.process_frame


## A thumb that scrolls a list must not change what it starts on.
func _swipes(tree: SceneTree, check: Callable) -> void:
	var stepper := Stepper.new(["a", "b", "c"], 0, 300)
	var picker := SwatchPicker.new([Color.RED, Color.BLUE], ["red", "blue"], 0, 2)
	tree.root.add_child(stepper)
	tree.root.add_child(picker)
	await tree.process_frame
	var on_stepper := Vector2(250, 30)
	var on_blue := Vector2(SwatchPicker.PAD_X + SwatchPicker.TOUCH_CELL * 1.5, SwatchPicker.PAD_Y + SwatchPicker.TOUCH_CELL * 0.5)
	for control: Array in [[stepper, on_stepper], [picker, on_blue]]:
		var c: Control = control[0]
		var at: Vector2 = control[1]
		var what := "stepper" if c == stepper else "colour"
		c._gui_input(_mouse(at, true))
		check.call("swipe: touching a %s changes nothing yet" % what, c.index == 0)
		c._gui_input(_mouse(at + Vector2(0, -60), false))
		check.call("swipe: nor does a swipe that starts on the %s" % what, c.index == 0)
		c._gui_input(_mouse(at, true))
		c.notification(Control.NOTIFICATION_SCROLL_BEGIN)
		c._gui_input(_mouse(at, false))
		check.call("swipe: nor once the list scrolls under the %s" % what, c.index == 0)
		c._gui_input(_mouse(at, true))
		c._gui_input(_mouse(at, false))
		check.call("swipe: a tap on the %s does" % what, c.index == 1, str(c.index))
	check.call("swipe: the colours are big enough for a finger", picker.custom_minimum_size.y >= SwatchPicker.TOUCH_CELL)
	stepper.queue_free()
	picker.queue_free()
	await tree.process_frame


## Whether `c` moves when a list is scrolled.
	_finished += 1


func _scrolls_away(c: Node) -> bool:
	var up := c.get_parent()
	while up != null:
		if up is ScrollContainer:
			return true
		up = up.get_parent()
	return false


func _button(node: Node, key: String) -> Button:
	if node is Button and (node as Button).text == TranslationServer.translate(key):
		return node
	for c in node.get_children():
		var found := _button(c, key)
		if found != null:
			return found
	return null


func _texts(node: Node, out: PackedStringArray) -> PackedStringArray:
	if node is Label:
		out.append((node as Label).text)
	elif node is BaseButton:
		out.append((node as Button).text)
	for c in node.get_children():
		_texts(c, out)
	return out


func _has_text(node: Node, key: String) -> bool:
	return _texts(node, PackedStringArray()).has(TranslationServer.translate(key))


## Whether a label of this text is on show, not just in the tree.
func _shown(node: Node, key: String) -> bool:
	if node is Label and (node as Label).text == TranslationServer.translate(key) and (node as Label).is_visible_in_tree():
		return true
	for c in node.get_children():
		if _shown(c, key):
			return true
	return false


func _count(node: Node, type: String) -> int:
	var n := 1 if node.is_class(type) or node.get_script() != null and (node.get_script() as Script).get_global_name() == type else 0
	for c in node.get_children():
		n += _count(c, type)
	return n


## The control of a setting row, found by the text of its name.
func _row_control(node: Node, key: String) -> Control:
	if node is HBoxContainer and node.get_child_count() == 2 and node.get_child(0) is VBoxContainer and node.get_child(0).get_child_count() > 0:
		var name := node.get_child(0).get_child(0)
		if name is Label and (name as Label).text == TranslationServer.translate(key):
			return node.get_child(1)
	for c in node.get_children():
		var found := _row_control(c, key)
		if found != null:
			return found
	return null


## The rider on the stand, in a low, a high and a computer's picture: nothing is cut off.
func _rider_picture(tree: SceneTree, check: Callable) -> void:
	for size: Vector2 in [Vector2(420, 180), Vector2(270, 480), Vector2(460, 420)]:
		var preview := RiderPreview.new(size)
		tree.root.add_child(preview)
		preview.size = size
		var out := ""
		for k in 8:
			preview._t = float(k) / 8.0 * TAU / 0.35      # once around the stand's turn
			for i in 2:
				await tree.process_frame
			var rider := preview._rider
			var points: Array[Vector3] = [rider.global_transform * (rider._head_pos + Vector3.UP * 0.2)]
			for wheel: Node3D in [rider.bike._front_wheel, rider.bike._rear_wheel]:
				for way: Vector3 in [Vector3.DOWN, Vector3.FORWARD, Vector3.BACK]:
					points.append(wheel.global_position + way * 0.34)
			for p in points:
				var at := preview._cam.unproject_position(p)
				if not Rect2(Vector2.ZERO, size).has_point(at):
					out = "%s at %s" % [p, at]
		check.call("rider: helmet and wheels are in a picture of %d × %d" % [size.x, size.y], out == "", out)
		preview.queue_free()


## The health notice is read in one piece, without scrolling.
func _health(tree: SceneTree, game: Node, check: Callable) -> void:
	var locale := TranslationServer.get_locale()
	for lang: String in Settings.LANGUAGES:
		TranslationServer.set_locale(lang)
		var notice := HealthNoticeScreen.new()
		game.menu.open(notice)
		for i in 4:
			await tree.process_frame
		var scroll := notice.find_children("*", "ScrollContainer", true, false)[0] as ScrollContainer
		var text := (scroll.get_child(0) as Control).get_combined_minimum_size().y
		var room := 600.0 - 70.0 - Mobile.TOUCH      # what dialog() leaves on the lowest phone
		check.call("health: all of it shows at once (%s)" % lang, text > 100.0 and text <= room, "%.0f in %.0f" % [text, room])
		notice.close()
		await tree.process_frame
	TranslationServer.set_locale(locale)


func _menus(tree: SceneTree, check: Callable) -> void:
	var args := PackedStringArray(["--menu=home", "--route=lake", "--mobile=620"])
	var game: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.set("given_args", args)
	if game.get("given_args") != args:
		check.call("phone: test mode", false)      # never run a test with the real trainer and files
		return
	tree.root.add_child(game)
	await tree.process_frame
	check.call("phone: test mode, with the ride buttons", game.test_mode and game.touch != null and Mobile.active)
	check.call("phone: no music or meetings are set up, and no phone in the ride", game.system_media == null and game.meeting_ctrl == null and game.hud.ride_phone == null)

	await _rider_picture(tree, check)
	await _health(tree, game, check)

	game.menu.go("settings")
	for i in 3:
		await tree.process_frame
	var st := game.menu.top() as SettingsScreen
	check.call("settings: a phone opens at the list of tabs", st != null and st._tab == -1 and st.can_go_back())
	check.call("settings: with a button for each tab", _count(st, "Button") >= SettingsScreen.shown_tabs(true).size() and _has_text(st, "SET_TAB_GRAPHICS") and not _has_text(st, "SET_TAB_CONTROLS"))
	st._show_tab(SettingsScreen.TABS.map(func(t: Array) -> String: return t[0]).find("SET_TAB_HA"))
	await tree.process_frame
	check.call("home assistant: the stream stays, its automations are for the phone in the ride", _shown(st, "SET_HA_MQTT_CAP") and not _shown(st, "SET_HA_API_CAP"))
	st._show_tab(SettingsScreen.TABS.map(func(t: Array) -> String: return t[0]).find("SET_TAB_GRAPHICS"))
	await tree.process_frame
	check.call("graphics: a phone has no preset or resolution to choose", not _has_text(st, "SET_QUALITY") and not _has_text(st, "SET_RENDER_SCALE") and _has_text(st, "SET_WEATHER"))
	check.call("settings: back goes to the list before it leaves", not st.can_go_back())
	st.on_cancel()
	await tree.process_frame
	check.call("settings: and then leaves", st._tab == -1 and st.can_go_back())
	st._show_tab(SettingsScreen.TABS.map(func(t: Array) -> String: return t[0]).find("SET_TAB_ABOUT"))
	await tree.process_frame
	check.call("about: the credits and licence are there", _has_text(st, "HELP_CREDITS") and _has_text(st, "HELP_LICENSE"))
	check.call("about: and the version", _has_text(st, "ABOUT_DEV_BUILD"))
	check.call("about: and the way to the open-source licences", _has_text(st, "LICENSES_OPEN"))
	check.call("about: and the imprint, the privacy notice and the health notice", _has_text(st, "LEGAL_IMPRINT") and _has_text(st, "LEGAL_PRIVACY") and _has_text(st, "LEGAL_HEALTH"))

	game.menu.go("ride")
	for i in 3:
		await tree.process_frame
	var setup := game.menu.top() as RideSetupScreen
	check.call("training: the panel holds the route, no option rows", setup != null and setup._bike_row == null and setup._direction == null)
	check.call("training: one button says what the ride is set to", setup._more.text.begins_with(TranslationServer.translate("SETUP_RIDE_SETTINGS")) and setup._more.text.contains(TranslationServer.translate("RIDE_DIR_FWD")))
	setup._more.pressed.emit()
	for i in 3:
		await tree.process_frame
	var sheet := game.menu.top() as RideOptionsScreen
	check.call("training: it opens the sheet with the rows", sheet != null and sheet.setup == setup)
	var done := _button(sheet, "UI_DONE")
	check.call("training: Done stays below what scrolls", done != null and not _scrolls_away(done))
	var direction := _row_control(sheet, "RIDE_DIRECTION") as Stepper
	check.call("training: bike, direction, laps and time of day are in it", _row_control(sheet, "RIDE_BIKE") != null and direction != null
		and _row_control(sheet, "RIDE_LAP_COUNT") != null and _row_control(sheet, "RIDE_TOD") != null)
	direction.changed.emit(1)
	check.call("training: the direction there turns the route", setup.is_reverse() and game.chosen_route().is_reverse())
	game.menu.back()
	await tree.process_frame
	check.call("training: back on the page it shows it", game.menu.top() == setup and setup._more.text.contains(TranslationServer.translate("RIDE_DIR_REV")))
	setup.set_reverse(false)

	setup._pick_route("alpine_rapids")
	await tree.process_frame
	setup._more.pressed.emit()
	for i in 3:
		await tree.process_frame
	var boat_sheet := game.menu.top() as RideOptionsScreen
	check.call("training: on the water the sheet has the boat, not the bike or company", boat_sheet != null and setup.is_afloat() and _row_control(boat_sheet, "RIDE_BOAT") != null
		and _row_control(boat_sheet, "RIDE_BIKE") == null and _row_control(boat_sheet, "RIDE_PARTNER") == null)
	game.menu.back()
	await tree.process_frame
	setup._pick_route("lake")

	game.menu.open(HelpScreen.new())
	for i in 3:
		await tree.process_frame
	var help := game.menu.top() as HelpScreen
	check.call("help: a phone gets the credits, no keys", help != null and _has_text(help, "HELP_CREDITS") and not _has_text(help, "HELP_KEYBOARD"))
	game.menu.back()

	var field := LineEdit.new()
	var number := SpinBox.new()
	game.add_child(field)
	game.add_child(number)
	for i in 3:
		await tree.process_frame
	check.call("swipe: a text field brings no keyboard by itself", not field.virtual_keyboard_enabled)
	field.gui_input.emit(_mouse(Vector2(20, 20), true))
	field.gui_input.emit(_mouse(Vector2(20, 90), false))
	check.call("swipe: nor after a swipe over it", not field.virtual_keyboard_enabled)
	field.gui_input.emit(_mouse(Vector2(20, 20), true))
	field.gui_input.emit(_mouse(Vector2(20, 20), false))
	check.call("swipe: a tap brings it", field.virtual_keyboard_enabled)
	check.call("swipe: a number cannot be dragged", number.mouse_filter == Control.MOUSE_FILTER_IGNORE)
	field.queue_free()
	number.queue_free()

	var pan := tree.root.get_node_or_null("KeyboardPan") as KeyboardPan
	check.call("keyboard: a phone watches for it", pan != null)
	var view := tree.root.get_visible_rect().size.y
	var layer := CanvasLayer.new()
	var low := LineEdit.new()
	low.position = Vector2(40, view - 120.0)
	layer.add_child(low)
	game.add_child(layer)
	for i in 3:
		await tree.process_frame
	low.grab_focus()
	pan.pretend = view * 0.6
	for i in 2:
		await tree.process_frame
	var bottom := (low.get_global_transform_with_canvas() * Vector2(0, low.size.y)).y
	check.call("keyboard: a field it would cover slides up clear of it", layer.offset.y < 0.0 and bottom <= view - pan.pretend, "%.0f, %.0f" % [layer.offset.y, bottom])
	pan.pretend = 0.0
	for i in 2:
		await tree.process_frame
	check.call("keyboard: and back when it goes", layer.offset.y == 0.0)
	pan.pretend = -1.0
	layer.queue_free()

	await _bluetooth(tree, game, check)

	game.menu.go("workouts")
	for i in 3:
		await tree.process_frame
	var workouts := game.menu.top() as WorkoutScreen
	check.call("workouts: the start button stays below what scrolls", workouts != null and workouts._go != null and not _scrolls_away(workouts._go))

	var custom := RiderCustomiseScreen.new()
	game.menu.open(custom)
	for i in 3:
		await tree.process_frame
	check.call("customise: back, tabs and Done are one row", custom._done.get_parent() == custom._tabs_panel.get_parent() and not _scrolls_away(custom._done))
	game.menu.back()
	await tree.process_frame

	var address: String = Settings.online_server
	Settings.online_server = "http://127.0.0.1:1"      # nobody there: only the page is looked at
	game.menu.go("together")
	for i in 3:
		await tree.process_frame
	var together := game.menu.top() as GroupRideScreen
	check.call("together: a phone leaves out the pictures, so that start and join show", together != null and _count(together, "Picture") == 0 and together._join != null)
	game.menu.go("home")
	Settings.online_server = address

	var errors := ErrorLog.new()
	OS.add_logger(errors)
	for tab: Array in NavBar.TABS:
		if tab[0] == "together":
			continue      # it would ask the server; looked at above
		errors.found.clear()
		game.menu.go(tab[0])
		for i in 3:
			await tree.process_frame
		check.call("menu: %s opens without an error" % tab[0], errors.found.is_empty(), "; ".join(errors.found))
	OS.remove_logger(errors)
	game.menu.go("home")

	# A computer keeps everything.
	Mobile.active = false
	var pc := SettingsScreen.new()
	pc.start_tab = SettingsScreen.TABS.map(func(t: Array) -> String: return t[0]).find("SET_TAB_GRAPHICS")
	game.menu.open(pc)
	for i in 3:
		await tree.process_frame
	check.call("graphics: a computer chooses the preset and the resolution", _has_text(pc, "SET_QUALITY") and _has_text(pc, "SET_RENDER_SCALE") and pc.can_go_back())
	Mobile.active = true
	game.queue_free()
	await tree.process_frame
	_finished += 1
