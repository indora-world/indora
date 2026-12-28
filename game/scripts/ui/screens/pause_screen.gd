# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name PauseScreen
extends MenuScreen
## Esc during a ride: the ride is paused (the trainer goes easy) until resumed.

var _resume: Button
var _public: Button             # switch a private/solo ride into the public room
var _group: Button              # invite to the ride, or its code to copy
var _with: Button               # go to whoever leads the group
var _leave: Button              # ride on alone


func build() -> void:
	frost(0.4)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var v: Container = Ui.card(center, 20 if Mobile.active else 36, 0.86, 12)
	v.custom_minimum_size = Vector2(900 if Mobile.active else 460, 0)
	v.add_child(Ui.caption(tr("PAUSE_TITLE")))
	v.add_child(Ui.title(tr(game.route.name_key), 34))
	var line: String = game.ride_line()
	v.add_child(Ui.wrapped(line.substr(line.find(" · ") + 3), 18, Ui.SOFT))
	v.add_child(Ui.gap(0 if Mobile.active else 8))
	_resume = _item("PAUSE_RESUME", "play", menu.back, true)
	v.add_child(_resume)
	if Mobile.active:       # three columns: the list is taller than a phone
		var grid := GridContainer.new()
		grid.columns = 3
		grid.add_theme_constant_override("h_separation", 12)
		grid.add_theme_constant_override("v_separation", 12)
		grid.child_entered_tree.connect(func(c: Node) -> void: (c as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL)
		v.add_child(grid)
		v = grid
	if not game.route.is_water():
		v.add_child(_item("HOME_CHANGE_ROUTE", "route", change_route))
	if game.wplayer.running:
		v.add_child(_item("PAUSE_STOP_WORKOUT", "bolt", func() -> void:
			game.stop_workout()
			menu.back()))
	else:
		v.add_child(_item("HOME_WORKOUTS", "bolt", func() -> void: menu.open(WorkoutScreen.new())))
	_line(v)
	if Settings.online_server.strip_edges() != "" and (game.route == null or not game.route.is_water()):
		_with = _item("GROUP_RIDE_WITH", "swap", func() -> void:
			game.ride_along()
			menu.back())
		v.add_child(_with)
		_public = _item("PAUSE_PUBLIC", "people", _public_pressed)
		v.add_child(_public)
		_group = _item("PAUSE_INVITE", "people", _group_pressed)
		v.add_child(_group)
		_leave = _item("GROUP_LEAVE", "back", func() -> void:
			game.leave_online()
			menu.back())
		v.add_child(_leave)
		game.online.status_changed.connect(_update_online)
		_update_online()
		_line(v)
	v.add_child(_item("NAV_DEVICES", "link", func() -> void: menu.open(DevicesScreen.new())))
	var srv: CompanionServer = game.get("companion_server")
	if Settings.companion_enabled or (srv != null and srv.is_listening()):
		v.add_child(_item("PAUSE_COMPANION", "link", func() -> void: menu.open(CompanionPairModal.new())))
	v.add_child(_item("HOME_SETTINGS", "gear", func() -> void: menu.open(SettingsScreen.new())))
	if not Mobile.active:       # no keys or buttons to list on a phone
		v.add_child(_item("HELP_TITLE", "keys", func() -> void: menu.open(HelpScreen.new())))
	_line(v)
	v.add_child(_item("PAUSE_END", "flag", func() -> void: game.open_summary()))


func refresh() -> void:
	if _group:
		_update_online()


func _update_online() -> void:
	if _public:
		_public.visible = not game.online.in_public() and not game.online.in_group()
	var code: String = game.online.group_code if game.online.is_active() else ""
	var waiting: bool = code == "" and game.online.in_group()
	var leader: Dictionary = game.leader_elsewhere()
	_with.visible = not leader.is_empty()
	if _with.visible:
		_with.text = tr("GROUP_RIDE_WITH") % leader.name
	_leave.visible = game.online.is_active()
	_leave.text = tr("GROUP_LEAVE_PUBLIC" if game.online.in_public() else "GROUP_LEAVE")
	_group.text = tr("GROUP_COPY") % code if code != "" else tr("PAUSE_INVITE_WAIT" if waiting else "PAUSE_INVITE")
	_group.disabled = waiting


## Between the ride, the company, the settings and the end. A phone's columns
## have no room for lines.
func _line(v: Control) -> void:
	if not Mobile.active:
		v.add_child(Ui.hsep())


## Another route for the rest of this ride.
func change_route() -> void:
	var s := RideSetupScreen.new()
	s.pick_title = tr("HOME_CHANGE_ROUTE")
	s.pick = func(r: RouteInfo) -> void:
		menu.back()
		game.change_route(r)
		menu.back()
	menu.open(s)


## Switch a private/solo ride into the public online room and resume.
func _public_pressed() -> void:
	game.with_online_consent(func() -> void:
		game.join_public()
		menu.back())


## Without a group yet: makes one of this ride. With one: copies its code.
func _group_pressed() -> void:
	var code: String = game.online.group_code if game.online.is_active() else ""
	if code == "":
		game.with_online_consent(game.invite_friends)
		return
	DisplayServer.clipboard_set(code)
	_group.text = tr("GROUP_COPIED") % code


func _item(key: String, symbol: String, action: Callable, primary := false) -> Button:
	var b := Ui.button(tr(key), 0 if Mobile.active else 388, 20, primary, symbol)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size.y = 56
	if action.is_valid():
		b.pressed.connect(action)
	return b


func first_focus() -> Control:
	return _resume
