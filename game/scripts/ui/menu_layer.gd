# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name MenuLayer
extends CanvasLayer
## Stack of menu screens. Without a ride they stand on a picture of the chosen
## route (MenuBackdrop) with the navigation bar on top; during a ride they lie
## over the paused world. Esc / gamepad B goes back; the screen below is hidden
## unless the one on top is an overlay.

signal emptied

const MOVES: Array[StringName] = [&"ui_up", &"ui_down", &"ui_left", &"ui_right", &"ui_focus_next", &"ui_focus_prev", &"ui_accept"]

var game: Node
var backdrop: MenuBackdrop
var nav: NavBar
var _root: Control            # one root for all, so the focus can move between bar and page
var _pages: Control
var _stack: Array[MenuScreen] = []


func _ready() -> void:
	layer = 10
	backdrop = MenuBackdrop.new()      # outside _root: it also fills beside a camera cut-out
	backdrop.visible = false
	add_child(backdrop)
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = Ui.theme()
	add_child(_root)
	Mobile.fill_safe_area(_root)
	Mobile.grow_text(_root, 1.0, 20)       # a phone on a stand is read from an arm's length
	_pages = Control.new()
	_pages.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pages.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_pages)
	_make_nav()
	get_viewport().gui_focus_changed.connect(_show_ring, CONNECT_DEFERRED)      # after the list has followed


func _make_nav() -> void:
	if nav:
		nav.queue_free()
	nav = NavBar.new(game, self)
	nav.visible = false
	_root.add_child(nav)


## Builds the navigation bar again (after the language changed).
func retranslate() -> void:
	_make_nav()
	_update_frame()


func open(screen: MenuScreen) -> MenuScreen:
	if not _stack.is_empty():
		if screen.overlay:
			screen.came_from = get_viewport().gui_get_focus_owner()
		_cover(_stack.back(), true, screen.overlay)
	screen.game = game
	screen.menu = self
	screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pages.add_child(screen)
	_stack.append(screen)
	_update_frame()
	screen.modulate.a = 0.0
	create_tween().tween_property(screen, "modulate:a", 1.0, 0.18)
	_focus(screen)
	return screen


## Closes the top screen (Back).
func back() -> void:
	if _stack.is_empty():
		return
	var s: MenuScreen = _stack.pop_back()
	s.queue_free()
	Sfx.play("back")
	if _stack.is_empty():
		_update_frame()
		emptied.emit()
	else:
		var t: MenuScreen = _stack.back()
		_cover(t, false, s.overlay)
		t.refresh()
		_update_frame()
		_focus(t, s.came_from if s.overlay and is_instance_valid(s.came_from) else null)      # the page may have been rebuilt meanwhile


## Closes every page at once, as if the player had gone back from each.
func leave() -> void:
	for s in _stack:
		s.on_back()
	if is_open():
		Sfx.play("back")
	reset()


## Replaces the whole stack with one screen (or nothing).
func reset(screen: MenuScreen = null) -> void:
	for s in _stack:
		s.queue_free()
	_stack.clear()
	if screen:
		open(screen)
	else:
		_update_frame()


## Shows a main page (NavBar.TABS) over the home screen.
func go(tab: String) -> void:
	if tab == current_tab() and not (_stack.back() as MenuScreen).overlay:
		return
	for s in _stack:
		s.on_back()
	reset()
	var home := HomeScreen.new()
	if tab == "home":
		open(home)
		return
	open(home)
	home.modulate.a = 1.0
	open(_page(tab))


func _page(tab: String) -> MenuScreen:
	match tab:
		"ride": return RideSetupScreen.new()
		"together": return GroupRideScreen.new()
		"workouts": return WorkoutScreen.new()
		"progress": return ProgressScreen.new()
		"profile": return ProfileScreen.new()
		"devices": return DevicesScreen.new()
	return SettingsScreen.new()


func current_tab() -> String:
	for i in range(_stack.size() - 1, -1, -1):
		if not _stack[i].overlay:
			return _stack[i].nav
	return ""


func top() -> MenuScreen:
	return null if _stack.is_empty() else _stack.back()


func is_open() -> bool:
	return not _stack.is_empty()


func ask_quit() -> void:
	if top() is ConfirmScreen:
		return
	var c := ConfirmScreen.new()
	c.title = tr("QUIT_TITLE")
	c.yes = tr("HOME_QUIT")
	c.no = tr("QUIT_STAY")
	c.action = game.quit_game
	open(c)


## Hides a screen, or only takes the focus from it while an overlay is open.
func _cover(s: MenuScreen, on: bool, by_overlay: bool) -> void:
	s.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if on else Control.FOCUS_BEHAVIOR_INHERITED
	if not by_overlay:
		s.visible = not on


func _update_frame() -> void:
	var t := top()
	var riding: bool = game.is_riding()
	backdrop.visible = t != null and not riding
	var page: MenuScreen = null
	for s in _stack:
		if not s.overlay:
			page = s
	if page:
		backdrop.set_sharp(page.sharp_backdrop)
	nav.visible = page != null and not riding and page.nav != "" and not (Mobile.active and t.overlay)     # a sheet takes the whole height
	nav.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if t != null and t.overlay else Control.FOCUS_BEHAVIOR_INHERITED
	if nav.visible:
		nav.show_tab(page.nav)


func _focus(screen: MenuScreen, control: Control = null) -> void:
	await get_tree().process_frame
	if is_instance_valid(screen) and screen == top() and screen.visible:
		var f := control if is_instance_valid(control) and screen.can_start_on(control) else _start_of(screen)
		if f:
			f.grab_focus()


func _start_of(screen: MenuScreen) -> Control:
	var f := screen.first_focus()
	return f if f != null and screen.can_start_on(f) else screen._find_focusable(screen)


## Lets a page build itself anew. If the row that was selected with the keys is gone then,
## the first one is. After a click or a tap nothing gets lit.
func keep_focus(rebuild: Callable) -> void:
	var from := get_viewport().gui_get_focus_owner()
	var with_keys := from != null and from.has_focus(true)
	rebuild.call()
	if with_keys and get_viewport().gui_get_focus_owner() == null:
		_focus(top())


func _show_ring(c: Control) -> void:
	if _root.is_ancestor_of(c):
		MenuKeys.show_ring(c)


## Tells the engine where an arrow key or the D-pad leads. The selected control still gets the
## key first: a slider moves.
func _input(event: InputEvent) -> void:
	var from := get_viewport().gui_get_focus_owner()
	if from == null or not _root.is_ancestor_of(from):
		return
	for action: StringName in MenuKeys.SIDES:
		if event.is_action_pressed(action, true):
			var to := _next_to(from, MenuKeys.SIDES[action])
			# Nothing lies beside _root, which fills the window: the key goes on to _unhandled_input().
			from.set_focus_neighbor(MenuKeys.SIDES[action], from.get_path_to(to if to else _root))


## Between the page and the bar it goes from the page's start to its lit name and back.
func _next_to(from: Control, side: Side) -> Control:
	var in_bar := nav.is_ancestor_of(from)
	if in_bar and side == SIDE_BOTTOM:
		return _start_of(top())
	var to := MenuKeys.beside(from, side, _root, nav)
	return nav.tab_button(current_tab()) if to != null and nav.is_ancestor_of(to) and not in_bar else to


func _unhandled_input(event: InputEvent) -> void:
	if _stack.is_empty() or game.is_loading():
		return
	var s: MenuScreen = _stack.back()
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("indora_pause"):
		get_viewport().set_input_as_handled()
		if s.can_go_back():
			s.on_back()
			back()
		else:
			s.on_cancel()
	elif get_viewport().gui_get_focus_owner() == null and MOVES.any(func(a: StringName) -> bool: return event.is_action_pressed(a)):
		get_viewport().set_input_as_handled()      # nothing is selected to go on from
		_focus(s)
	elif event.is_action_pressed("ui_down", true) or event.is_action_pressed("ui_up", true):
		get_viewport().set_input_as_handled()      # no control further on: there is text to read
		var down := event.is_action_pressed("ui_down", true)
		MenuKeys.read_on(s, get_viewport().gui_get_focus_owner(), SIDE_BOTTOM if down else SIDE_TOP, event.is_echo())
	elif nav.visible and not s.overlay:
		var step := 0
		if event is InputEventJoypadButton and event.pressed:
			match (event as InputEventJoypadButton).button_index:
				JOY_BUTTON_LEFT_SHOULDER: step = -1
				JOY_BUTTON_RIGHT_SHOULDER: step = 1
		elif event is InputEventKey and event.pressed and not event.echo:
			match (event as InputEventKey).keycode:
				KEY_PAGEUP: step = -1
				KEY_PAGEDOWN: step = 1
		if step != 0:
			get_viewport().set_input_as_handled()
			var ids := NavBar.TABS.map(func(x: Array) -> String: return x[0])
			go(ids[posmod(ids.find(current_tab()) + step, ids.size())])
