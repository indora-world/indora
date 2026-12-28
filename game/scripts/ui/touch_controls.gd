# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name TouchControls
extends CanvasLayer
## The ride's buttons on a phone, for what a keyboard or a gamepad does on a PC.
## Each sends the same input action, so the game has one way through for all.
## Menu, camera and "more" are on the left. On the right is one key that
## brings out, in a row to its left, what changes the effort right now (power in
## the simulator or in ERG, or the gears): they are not there to be
## touched by the hand that holds the phone, and go again after a few seconds.

const SIZE := 92.0
const EDGE := 12.0
const TOP := 196.0        # below the trainer's status in the ride display
const REPEAT := 0.3       # a held power button steps again after this long
const INSET := 84.0       # the right-hand key stays this far from the edge the phone is held by
const OPEN_FOR := 6.0     # the effort keys go again after this long without a press

var game: Node
var _root: Control
var _menu: Button
var _left: VBoxContainer
var _corner: VBoxContainer       # the gear keys above the effort keys and the key that brings them out
var _tune: Button
var _base: BoxContainer          # the effort keys beside that key, or above it
var _open := 0.0                 # seconds the effort keys stay out
var _pinned := false
var _sheet: PanelContainer       # "more"
var _grid: GridContainer
var _effort: HBoxContainer       # power, gears or difficulty
var _workout: HBoxContainer
var _coast: Button
var _shown := ""                 # what the right side was built for
var _held := ""                  # the action of the held button
var _held_for := 0.0


func _init(g: Node) -> void:
	game = g
	layer = 5


func _ready() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = Ui.theme()
	add_child(_root)
	Mobile.fill_safe_area(_root)

	_menu = _icon("menu", "indora_pause")
	_menu.position = Vector2(EDGE, 8)
	_root.add_child(_menu)
	_left = Ui.vbox(10)
	_left.position = Vector2(EDGE, TOP)
	_root.add_child(_left)
	_left.add_child(_icon("camera", "indora_camera"))
	var more := _icon("more", "")      # beside the menu: the chart below wants the room
	more.pressed.connect(func() -> void:
		_sheet.visible = not _sheet.visible
		_open = 0.0)
	more.position = Vector2(EDGE * 2.0 + SIZE, 8)
	_root.add_child(more)

	_corner = Ui.vbox(10)
	_corner.alignment = BoxContainer.ALIGNMENT_END
	_corner.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_corner.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_corner.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_corner.offset_left = -EDGE - INSET
	_corner.offset_right = -EDGE - INSET
	_corner.offset_top = -EDGE
	_corner.offset_bottom = -EDGE
	_root.add_child(_corner)
	_workout = Ui.hbox(10)
	_workout.alignment = BoxContainer.ALIGNMENT_END
	_workout.visible = false
	_corner.add_child(_workout)
	_base = BoxContainer.new()
	_base.add_theme_constant_override("separation", 10)
	_base.alignment = BoxContainer.ALIGNMENT_END
	_corner.add_child(_base)
	_effort = Ui.hbox(10)
	_effort.visible = false
	_effort.size_flags_horizontal = Control.SIZE_SHRINK_END
	_base.add_child(_effort)
	_tune = _icon("sliders", "")
	_tune.pressed.connect(func() -> void:
		_sheet.visible = false
		_open = 0.0 if _open > 0.0 else OPEN_FOR)
	_tune.size_flags_horizontal = Control.SIZE_SHRINK_END
	_base.add_child(_tune)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)
	_sheet = PanelContainer.new()
	_sheet.add_theme_stylebox_override("panel", Ui.panel_box(0.94, 18, 16))
	_sheet.visible = false
	center.add_child(_sheet)
	_grid = GridContainer.new()
	_grid.columns = 4
	_grid.add_theme_constant_override("h_separation", 10)
	_grid.add_theme_constant_override("v_separation", 10)
	_sheet.add_child(_grid)


## Closes "more", or else the effort keys, if either is open, for the back button.
func close_sheet() -> bool:
	var was := visible and (_sheet.visible or _open > 0.0)
	_sheet.visible = false
	_open = 0.0
	_pinned = false
	return was


## Keeps the effort keys out (for screenshots).
func pin_keys() -> void:
	_pinned = true


## The extras, built on opening so that they speak the language chosen by then.
func _fill_sheet() -> void:
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	var entries := [["HOME_WORKOUTS", "indora_workouts"], ["TOUCH_DISPLAY", "indora_hud"], ["TOUCH_GEARS", "indora_virtual_shift"], ["TOUCH_ERG", "indora_erg"],
		["TOUCH_FAN_MODE", "indora_fan_mode"], ["TOUCH_FAN_LESS", "indora_fan_down"], ["TOUCH_FAN_MORE", "indora_fan_up"], ["TOUCH_RESCAN", "indora_rescan"],
		["TOUCH_EARLIER", "indora_time_back"], ["TOUCH_LATER", "indora_time_fwd"], ["TOUCH_CLOCK", "indora_time_auto"], ["TOUCH_PHOTO", "indora_screenshot"],
		["TOUCH_VELORETRO", "indora_veloretro"]]
	if game.navigator != null and game.navigator.can_uturn(game.route, game.distance):
		entries.append(["TOUCH_UTURN", "indora_uturn"])
	if game.online.status == OnlineRide.Status.ONLINE and Settings.online_chat:
		entries.append(["TOUCH_CHAT", "indora_chat"])
	for e: Array in entries:
		var b := _key(tr(e[0]), e[1], 210)
		if not str(e[1]) in ["indora_fan_down", "indora_fan_up", "indora_time_back", "indora_time_fwd"]:
			b.pressed.connect(func() -> void: _sheet.visible = false)
		_grid.add_child(b)


func _process(delta: float) -> void:
	var on: bool = game.is_riding() and not game.menu.is_open() and not game.is_loading()
	visible = on
	if not on:
		_sheet.visible = false
		_held = ""
		_open = 0.0
		return
	if _sheet.visible != (_grid.get_child_count() > 0):
		if _sheet.visible:
			_fill_sheet()
		else:
			for c in _grid.get_children():
				_grid.remove_child(c)
				c.queue_free()
	if _pinned:
		_open = OPEN_FOR
	_refresh_effort()
	var keys := _effort.get_child_count() > 0      # a ride on the road's slope has none: no key either
	_corner.visible = keys
	if _held != "":
		_open = OPEN_FOR     # the keys stay while one is held
		_held_for += delta
		if _held_for >= REPEAT:
			_held_for -= REPEAT
			_send(_held)
	else:
		_open = maxf(0.0, _open - delta)
	_effort.visible = _open > 0.0
	_base.vertical = game.wplayer.running      # beside the key they would cover the workout panel
	_base.add_theme_constant_override("separation", _lift())
	_workout.visible = _effort.visible and _workout.get_child_count() > 0
	_tune.modulate = Ui.ACCENT if _effort.visible else Color.WHITE
	if game.hud != null:      # the lap card and the riders make room while the keys are out
		game.hud.set_touch_keys(keys)
		var taken := _corner.get_combined_minimum_size().x if _effort.visible else _tune.size.x
		var top := _corner.get_global_transform_with_canvas().origin.y if _effort.visible and _corner.visible else INF
		game.hud.keep_right(taken + EDGE + INSET if _corner.visible else 0.0, top)


## The room between the effort keys and the key below them: in a workout they
## stand above its panel, which reaches under them.
func _lift() -> int:
	var panel: Control = game.hud.workout_panel if game.hud != null else null
	if not _base.vertical or panel == null or not panel.visible:
		return 10
	var key := _tune.get_global_transform_with_canvas()
	var over := key.origin.y - panel.get_global_transform_with_canvas().origin.y
	return maxi(10, ceili(over / key.get_scale().y) + 8)


## Rebuilds the right side when the kind of ride changes.
func _refresh_effort() -> void:
	var t: TrainerService = game.trainer
	var erg := t.mode == TrainerService.Mode.ERG
	var gears := t.virtual_shifting and t.mode == TrainerService.Mode.SIM
	var workout: bool = game.wplayer.running
	var want := "%s %s %s %s %s" % [t.simulated, erg, gears, workout, TranslationServer.get_locale()]
	if want != _shown:
		_shown = want
		_held = ""
		for row: HBoxContainer in [_effort, _workout]:
			for c in row.get_children():
				row.remove_child(c)
				c.queue_free()
		_coast = null
		# Less to the left, more to the right, as on a slider.
		if t.simulated or erg:
			if t.simulated:
				_coast = _key(tr("TOUCH_COAST"), "indora_coast", SIZE)
				_effort.add_child(_coast)
			_effort.add_child(_key("− W", "indora_power_down", SIZE, true))
			_effort.add_child(_key("+ W", "indora_power_up", SIZE, true))
		elif gears:
			_effort.add_child(_key("−\n" + tr("TOUCH_GEAR"), "indora_gear_down", SIZE))
			_effort.add_child(_key("+\n" + tr("TOUCH_GEAR"), "indora_gear_up", SIZE))
		# Else the road sets the effort: a ride keeps the difficulty it was started with, and a
		# workout keeps its targets (the menu has Stop workout). No keys for either.
		if not workout and t.simulated and gears:
			_workout.add_child(_key("−\n" + tr("TOUCH_GEAR"), "indora_gear_down", SIZE))
			_workout.add_child(_key("+\n" + tr("TOUCH_GEAR"), "indora_gear_up", SIZE))
	if _coast != null:
		_coast.modulate = Ui.ACCENT if t.sim_coast else Color.WHITE


func _icon(icon_name: String, action: String) -> Button:
	var b := Ui.icon_button(icon_name, "", SIZE)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_stylebox_override("normal", _face())
	if action != "":
		b.pressed.connect(_send.bind(action))
	return b


## Dark enough to be found on a bright sky or a sunlit road.
static func _face() -> StyleBox:
	return Ui.box(Color(Ui.INK, 0.66), 14, 1, Color(1, 1, 1, 0.2))


func _key(text: String, action: String, width := SIZE, repeats := false) -> Button:
	var b := Ui.button(text, width, 18)
	b.custom_minimum_size = Vector2(width, SIZE)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_override("font", Ui.bold())
	b.add_theme_stylebox_override("normal", _face())
	if repeats:
		b.button_down.connect(func() -> void:
			_send(action)
			_open = OPEN_FOR
			_held = action
			_held_for = 0.0)
		b.button_up.connect(func() -> void: _held = "")
	else:
		b.pressed.connect(func() -> void:
			_open = OPEN_FOR if _effort.visible else 0.0     # the keys of "more" are not these
			_send(action))
	return b


func _send(action: String) -> void:
	game._emit_ui_action(action)
