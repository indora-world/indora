# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## The whole game with a gamepad alone, event by event as a real one sends them: every button
## does what the help page says, one push is one step, every page opens with something
## selected, and from there the D-pad gets to every control and to the end of every text.
## The arrow keys take the same way as the D-pad.
##   godot --headless --path game -s res://tests/test_gamepad.gd [-- --only=<word,word>]
## Prints PASS/FAIL lines and exits with code 1 on any failure.

const DT := 1.0 / 60.0
const PULL := [0.12, 0.31, 0.47, 0.58, 0.7, 0.83, 0.94, 1.0, 0.98, 0.8, 0.62, 0.51, 0.3, 0.1, 0.0]
const LEFT := JOY_BUTTON_DPAD_LEFT
const UP := JOY_BUTTON_DPAD_UP
const RIGHT := JOY_BUTTON_DPAD_RIGHT
const DOWN := JOY_BUTTON_DPAD_DOWN

var failures := 0
var game: Node
var only := ""


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.trim_prefix("--only=")
	_run.call_deferred()


func _run() -> void:
	OS.low_processor_usage_mode_sleep_usec = 500      # without a window every frame sleeps, 7 ms by default
	var finished := 0
	for phone: bool in [false, true]:
		await _start_game(phone)
		for t: Callable in ([_phone_opens, _phone_ways] if phone else [_ride, _buttons, _steps, _beside, _reading, _ways]):
			if only == "" or Array(only.split(",")).any(func(w: String) -> bool: return w in str(t.get_method())):
				await t.call()
				finished += 1
		game.queue_free()
		await _frames(2)
	check("every part ran", finished == 8 or only != "")
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _start_game(phone: bool) -> void:
	root.size = Vector2i(2424, 1080) if phone else Vector2i(1920, 1080)
	var args := PackedStringArray(["--quality=0", "--traffic=0", "--vehicles=off", "--walkers=0", "--style=valley", "--route=lake"])
	if phone:      # only its menus: without a ride it starts sooner
		args.append_array(["--mobile=640", "--menu=home"])
	root.get_node("Settings").online_server = "http://127.0.0.1:9"
	game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.set("given_args", args)
	root.add_child(game)
	await _frames(4)
	if not phone:
		game.go_home()
	for real: Object in [game.system_media, game.audio_out]:      # the computer's own music and sound
		if real != null:
			real.enabled = false


# --- Input ----------------------------------------------------------------------------

func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _press(button: JoyButton, device := 0) -> void:
	for down: bool in [true, false]:
		var e := InputEventJoypadButton.new()
		e.device = device
		e.button_index = button
		e.pressed = down
		Input.parse_input_event(e)
	await _frames(3)


## A stick or a trigger on its way out and back.
func _push(axis: JoyAxis, values: Array) -> void:
	for v: float in values:
		var e := InputEventJoypadMotion.new()
		e.axis = axis
		e.axis_value = v
		Input.parse_input_event(e)
		await _frames(1)
	await _frames(2)


func _key(k: Key) -> void:
	for down: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		Input.parse_input_event(e)
	await _frames(3)


func _click(c: Control) -> void:
	for down: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = c.get_global_rect().get_center()
		e.global_position = e.position
		root.push_input(e, true)
		await _frames(3)


# --- Pages ----------------------------------------------------------------------------

func _screen(file: String) -> Node:
	return load("res://scripts/ui/screens/%s_screen.gd" % file).new()


## Opens a page from the start: a name in the bar, a tab of the settings, or a page of its own.
func _open(page: String) -> void:
	var m: Node = game.menu
	m.reset()
	if page.begins_with("SET_TAB_"):
		m.go("settings")
		m.top()._open_tab(page)
	elif load("res://scripts/ui/nav_bar.gd").TABS.any(func(t: Array) -> bool: return t[0] == page):
		m.go(page)
	else:
		m.go("ride")
		var s := _screen(page.get_slice(" ", 0))
		if " " in page:
			s.set("start_tab", int(page.get_slice(" ", 1)))
		m.open(s)
	await create_timer(0.4).timeout      # a sheet follows the selection from 0.3 s on


func _page() -> String:
	return "none" if game.menu.top() == null else str(game.menu.top().get_script().get_global_name())


func _selected() -> Control:
	return root.gui_get_focus_owner()


func _text(c: Control) -> String:
	if c == null:
		return "nothing"
	for n: Node in [c] + c.find_children("*", "Label", true, false):
		if n.get("text") != null and str(n.get("text")) != "":
			return str(n.get("text")).left(24)
	return c.tooltip_text if c.tooltip_text != "" else c.get_class()


func _of_kind(kind: StringName, where: Node) -> Array:
	return where.find_children("*", "Control", true, false).filter(func(c: Node) -> bool:
		return c.is_visible_in_tree() and (c.is_class(kind) or (c.get_script() != null and c.get_script().get_global_name() == kind)))


# --- In the ride ----------------------------------------------------------------------

func _ride() -> void:
	game.ride_options.merge({route = "lake", laps = 0, partner = 0.0, ghost = false, bike = "road"}, true)
	game._begin_ride(game.ride_options, null, 200)
	game._waiting = false
	for i in 30:
		game._physics_frame(DT)
	var t: Node = game.trainer
	t.difficulty = 0.0
	await _push(JOY_AXIS_TRIGGER_RIGHT, PULL)
	check("ride: one pull of the right trigger adds 10 % of the slope", is_equal_approx(t.difficulty, 0.1), "(0 %% -> %.0f %%)" % (100.0 * t.difficulty))
	t.difficulty = 0.0
	await _push(JOY_AXIS_TRIGGER_RIGHT, [0.3, 0.52, 0.47, 0.55, 0.44, 0.9, 0.2, 0.0])
	check("ride: a finger that trembles in the middle of the way pulls once", is_equal_approx(t.difficulty, 0.1), "(0 %% -> %.0f %%)" % (100.0 * t.difficulty))
	t.difficulty = 1.0
	await _push(JOY_AXIS_TRIGGER_LEFT, PULL)
	await _push(JOY_AXIS_TRIGGER_LEFT, PULL)
	check("ride: two pulls of the left one take 20 % off", is_equal_approx(t.difficulty, 0.8), "(100 %% -> %.0f %%)" % (100.0 * t.difficulty))
	t.set_virtual_shifting(true)
	var shifted: Array = []
	for device in [0, 1, 3]:
		var gear: int = t.virtual_gear
		await _press(JOY_BUTTON_A, device)
		shifted.append(t.virtual_gear - gear)
	check("ride: A changes up on every gamepad, not only on the first", shifted == [1, 1, 1], str(shifted))
	var phone: Node = game.hud.ride_phone
	phone.open_phone()
	await create_timer(0.5).timeout
	var before: int = t.virtual_gear
	await _press(JOY_BUTTON_B)
	check("ride: B changes down, also with the phone out", t.virtual_gear == before - 1 and phone.is_open(), "(%+d)" % (t.virtual_gear - before))
	var home: Array = _of_kind(&"Button", phone).filter(func(b: Button) -> bool: return b.text.begins_with("⌂"))
	await _click(home[0])
	var power: float = t.sim_power
	await _key(KEY_UP)
	check("ride: after a click on the phone the keys still ride", t.sim_power == power + 10.0 and _selected() == null, "(%+d W, selected: %s)" % [t.sim_power - power, _text(_selected())])
	phone.close_phone()
	before = t.virtual_gear
	for button: JoyButton in [JOY_BUTTON_B, JOY_BUTTON_A]:
		await _press(JOY_BUTTON_START)
		await _frames(4)
		var paused: bool = game._paused and _page() == "PauseScreen"
		await _press(button)
		await _frames(4)
		check("ride: Start pauses, and %s rides on without changing gear" % ("B" if button == JOY_BUTTON_B else "A on the first button"),
			paused and not game._paused and _page() == "none" and t.virtual_gear == before, "(paused %s, then %s, %+d gears)" % [paused, _page(), t.virtual_gear - before])
	game.menu.reset()
	game.go_home()
	await _frames(6)


# --- In the menus ---------------------------------------------------------------------

func _buttons() -> void:
	await _open("profile")
	await _press(JOY_BUTTON_B)
	check("menus: B goes back", _page() == "HomeScreen", _page())
	await _open("settings")
	await _press(DOWN)
	var tab := _text(_selected())
	await _press(JOY_BUTTON_A)
	check("menus: A presses the button that is selected", game.menu.top()._tab == 1 and _text(_selected()) == tab, "('%s': tab %d)" % [tab, game.menu.top()._tab])
	await _open("SET_TAB_MEET")
	var list: OptionButton = _of_kind(&"OptionButton", game.menu.top())[0]
	while list.item_count < 3:
		list.add_item("-")
	list.grab_focus()
	await _press(JOY_BUTTON_A)
	var open := list.get_popup().visible
	await _press(JOY_BUTTON_B)
	check("menus: B closes a list that A opened, and not the page", open and not list.get_popup().visible and _page() == "SettingsScreen", "(open %s, then %s, %s)" % [open, list.get_popup().visible, _page()])


func _steps() -> void:
	for kind: StringName in [&"SwatchPicker", &"Stepper"]:
		await _open("rider_customise" if kind == &"SwatchPicker" else "profile")
		var c: Control = _of_kind(kind, game.menu.top()).reduce(func(a: Control, b: Control) -> Control: return b if _choices(b) > _choices(a) else a)
		c.show_index(0)
		c.grab_focus()
		await _push(JOY_AXIS_LEFT_X, PULL)
		check("menus: one push of the stick is one step (%s)" % kind, c.index == 1, "(1 -> %d of %d)" % [c.index + 1, _choices(c)])


func _choices(c: Control) -> int:
	return (c.get("options") if c.get("options") != null else c.get("colors")).size()


func _beside() -> void:
	for tab: String in ["SET_TAB_GRAPHICS", "SET_TAB_AUDIO", "SET_TAB_COMPANION"]:
		await _open(tab)
		var from := _selected()
		await _press(RIGHT)
		var to := _selected()
		var off := absf(to.get_global_rect().get_center().y - from.get_global_rect().get_center().y)
		check("menus: right of a tab of the settings lies its page (%s)" % tab, game.menu.top().is_ancestor_of(to) and to != from and (off < 60.0 or tab == "SET_TAB_COMPANION"),
			"('%s' -> '%s', %d units up or down)" % [_text(from), _text(to), off])      # the companion's has nothing that far down
	await _open("SET_TAB_AUDIO")
	var lit := _selected()
	_of_kind(&"CheckButton", game.menu.top()).back().grab_focus()
	await _press(LEFT)
	check("menus: and left of the page the tab that is open", _selected() == lit, "('%s')" % _text(_selected()))
	game.menu.nav.tab_button("settings").grab_focus()
	var way: Array = [_text(_selected())]
	for button: JoyButton in [RIGHT, LEFT]:
		await _press(button)
		way.append(_text(_selected()) if game.menu.nav.is_ancestor_of(_selected()) else "a control of the page")
	check("menus: right of the last name in the bar lies the button that quits", way == [tr("HOME_SETTINGS"), tr("HOME_QUIT"), tr("HOME_SETTINGS")], " -> ".join(way))


func _reading() -> void:
	for page: String in ["help", "licenses", "SET_TAB_CONTROLS", "SET_TAB_ABOUT", "SET_TAB_RIDE"]:
		await _open(page)
		if page == "SET_TAB_ABOUT" or page == "SET_TAB_RIDE":
			await _press(RIGHT)
		var list: ScrollContainer = _of_kind(&"ScrollContainer", game.menu.top()).back()
		var bar := list.get_v_scroll_bar()
		var length := bar.max_value - bar.page
		await _as_far_as_it_goes(DOWN)
		var down := list.scroll_vertical
		await _as_far_as_it_goes(UP)
		check("menus: a long page is read with the D-pad alone (%s)" % page, length > 100.0 and down > length - 20.0 and list.scroll_vertical == 0, "(%d units below the window, down to %d, back up to %d)" % [length, down, list.scroll_vertical])


func _as_far_as_it_goes(button: JoyButton) -> int:
	for i in 150:
		var before := _state()
		await _press(button)
		if _state() == before:
			return i
	return 150


## What a press can change: the selection, how far the lists are scrolled, a colour.
func _state() -> String:
	var c := _selected()
	return "%s %s %s" % [_place(c), _of_kind(&"ScrollContainer", game.menu).map(func(s: ScrollContainer) -> int: return s.scroll_vertical), c.get("index") if c else ""]


func _ways() -> void:
	for page: String in ["ride", "workouts", "SET_TAB_RIDE", "SET_TAB_AUDIO", "SET_TAB_MEET"]:
		await _open(page)
		await _get_everywhere(page, 20)
	# The help page in a ride: there is no bar above it then.
	game._begin_ride(game.ride_options, null, 200)
	await _press(JOY_BUTTON_START)
	game.menu.open(_screen("help"))
	await create_timer(0.4).timeout
	await _get_everywhere("help in the ride", 2)
	game.menu.reset()
	game.go_home()
	await _frames(6)


# --- On a phone -----------------------------------------------------------------------

func _phone_opens() -> void:
	var nothing := PackedStringArray()
	for page: String in ["home", "ride", "together", "workouts", "progress", "profile", "devices", "settings", "SET_TAB_RIDE", "SET_TAB_AUDIO", "SET_TAB_ONLINE", "SET_TAB_ABOUT", "help", "licenses", "ride_options", "rider_customise"]:
		await _open(page)
		if not _selected_in_page():
			nothing.append(page)
	check("phone: every page opens with something selected", nothing.is_empty(), "(not: %s)" % ", ".join(nothing) if not nothing.is_empty() else "")
	await _open("settings")
	await _press(JOY_BUTTON_A)
	await _frames(4)
	var on_page := _selected_in_page()
	await _press(JOY_BUTTON_B)
	await _frames(4)
	check("phone: a page of the settings too, and the list after it", on_page and _selected_in_page() and _page() == "SettingsScreen", "(page %s, list '%s')" % [on_page, _text(_selected())])
	await _open("workouts")
	nothing.clear()
	for tab: Button in _of_kind(&"Button", game.menu.top()._tabs):
		tab.grab_focus()
		await _key(KEY_ENTER)
		if not _selected_in_page():
			nothing.append(tab.text)
	check("phone: the tabs of the workouts keep something selected", nothing.is_empty(), "(not: %s)" % ", ".join(nothing) if not nothing.is_empty() else "")
	game.menu.top().get_viewport().gui_release_focus()
	await _press(DOWN)
	check("phone: with nothing selected, the D-pad starts with the page", _selected_in_page(), _text(_selected()))


func _selected_in_page() -> bool:
	return _selected() != null and game.menu.top().is_ancestor_of(_selected()) and _selected().is_visible_in_tree()


func _phone_ways() -> void:
	for page: String in ["home", "workouts", "profile", "ride_options", "rider_customise 5", "settings", "SET_TAB_RIDE", "SET_TAB_AUDIO"]:
		await _open(page)
		await _get_everywhere("phone, " + page, 5)


# --- Every way through a page ---------------------------------------------------------

## Goes on in all four directions from every control it gets to, beginning with the one
## that is selected when the page opens. All of the page's controls have to be among them,
## and the page has to follow: what is selected is in sight.
func _get_everywhere(page: String, at_least: int) -> void:
	var todo: Array[String] = [_place(_selected())]
	var been := {todo[0]: true}
	var hidden := {}
	while not todo.is_empty() and todo[0] != "":
		var place: String = todo.pop_front()
		for button: JoyButton in [LEFT, UP, RIGHT, DOWN]:
			var c := _at(place)
			if c == null or (button in [LEFT, RIGHT] and _uses_sideways(c)):
				continue
			c.grab_focus()
			await _frames(2)
			if _selected() != null and not _in_sight(_selected()):
				hidden[_text(_selected())] = true
			for i in 40:      # it may scroll first, or go through the rows of a colour picker
				var before := _state()
				await _press(button)
				if _place(_selected()) != place or _state() == before:
					break
			var to := _place(_selected())
			if not been.has(to):
				been[to] = true
				todo.append(to)
	var left_out: Array = _of_kind(&"Control", game.menu).filter(func(c: Control) -> bool:
		return c.get_focus_mode_with_override() == Control.FOCUS_ALL and not (c is BaseButton and c.disabled) and not been.has(_place(c)))
	check("%s: the D-pad gets to every control, and all are in sight then" % page, been.size() >= at_least and left_out.is_empty() and hidden.is_empty(),
		"(%d reached%s%s)" % [been.size(), ", not: " + ", ".join(left_out.map(_text)) if not left_out.is_empty() else "", ", out of sight: " + ", ".join(hidden.keys()) if not hidden.is_empty() else ""])


## Left and right change the value, or move the cursor.
func _uses_sideways(c: Control) -> bool:
	return c is Slider or c is LineEdit or c.get("index") != null


## The way to a control through the tree, as numbers: a page that is built again keeps them.
func _place(c: Node) -> String:
	var way := PackedStringArray()
	while c != null and c != game.menu:
		way.append(str(c.get_index()))
		c = c.get_parent()
	way.reverse()
	return "/".join(way)


func _at(place: String) -> Control:
	var n: Node = game.menu
	for i in place.split("/"):
		if int(i) >= n.get_child_count():
			return null
		n = n.get_child(int(i))
	return n as Control


## With the ring around it, unless the control is higher than its list.
func _in_sight(c: Control) -> bool:
	var n := c.get_parent()
	while n != game.menu and not n is ScrollContainer:
		n = n.get_parent()
	var ring := c.get_global_rect().grow(4.0)
	return n == game.menu or ring.size.y > n.size.y or (ring.position.y >= n.global_position.y and ring.end.y <= n.global_position.y + n.size.y)
