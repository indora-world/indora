# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name SwatchPicker
extends Control
## A keyboard, gamepad and mouse friendly grid of colour swatches. The selected
## colour's name is drawn under the row; arrows move the selection and clicking
## a circle chooses it.

signal changed(index: int)

const CELL_W := 34.0
const CELL_H := 34.0
const PAD_X := 12.0
const PAD_Y := 10.0
const NAME_H := 24.0
const RADIUS := 13.0
const TOUCH_CELL := 62.0       # a phone: each colour is a target for a finger
const TOUCH_RADIUS := 22.0

var colors: Array[Color] = []
var names: Array[String] = []
var index := 0
var columns := 10
var _hover := -1
var _cell := Vector2(CELL_W, CELL_H)
var _radius := RADIUS
var _tap := TouchTap.new()      # on a phone: a tap, not the start of a swipe


func _init(opts_colors: Array[Color] = [], opts_names: Array[String] = [], selected := 0, per_row := 10) -> void:
	colors = opts_colors
	names = opts_names
	index = clampi(selected, 0, maxi(0, colors.size() - 1))
	columns = clampi(per_row, 1, maxi(1, colors.size()))
	focus_mode = Control.FOCUS_ALL
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if Mobile.active:
		_cell = Vector2(TOUCH_CELL, TOUCH_CELL)
		_radius = TOUCH_RADIUS
	custom_minimum_size = _need_size()
	focus_entered.connect(func() -> void: queue_redraw())
	focus_exited.connect(func() -> void: queue_redraw())
	mouse_exited.connect(func() -> void:
		_hover = -1
		queue_redraw())


func _ready() -> void:
	Sfx.wire(self)


func _rows() -> int:
	return maxi(1, int(ceil(float(colors.size()) / float(columns))))


func _need_size() -> Vector2:
	return Vector2(PAD_X * 2.0 + columns * _cell.x, PAD_Y * 2.0 + _rows() * _cell.y + NAME_H)


## Sets the value without telling anyone.
func show_index(i: int) -> void:
	index = clampi(i, 0, maxi(0, colors.size() - 1))
	queue_redraw()


func _cell_at(pos: Vector2) -> int:
	var col := int(floor((pos.x - PAD_X) / _cell.x))
	var row := int(floor((pos.y - PAD_Y) / _cell.y))
	if col < 0 or col >= columns or row < 0 or row >= _rows():
		return -1
	var i := row * columns + col
	return i if i >= 0 and i < colors.size() else -1


func _choose(i: int) -> void:
	if i < 0 or i >= colors.size() or i == index:
		return
	index = i
	Sfx.play("click")
	changed.emit(index)
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_SCROLL_BEGIN:
		_tap.cancel()


func _gui_input(event: InputEvent) -> void:
	if Mobile.active and event is InputEventMouse:      # a swipe scrolls the list instead
		if _tap.read(event):
			grab_focus()
			var cell := _cell_at((event as InputEventMouse).position)
			if cell >= 0:
				_choose(cell)
		return
	if event is InputEventMouseMotion:
		var i := _cell_at((event as InputEventMouseMotion).position)
		if i != _hover:
			_hover = i
			queue_redraw()
	elif event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		grab_focus()
		var i := _cell_at((event as InputEventMouseButton).position)
		if i >= 0:
			_choose(i)
			accept_event()
	elif event.is_action_pressed("ui_left", true):
		_choose(index - 1 if index % columns > 0 else index)
		accept_event()
	elif event.is_action_pressed("ui_right", true):
		_choose(index + 1 if index % columns < columns - 1 else index)
		accept_event()
	elif event.is_action_pressed("ui_up", true) and _step_row(-1):
		accept_event()
	elif event.is_action_pressed("ui_down", true) and _step_row(1):
		accept_event()


## False at the edge: the key then takes the focus to the next control.
func _step_row(by: int) -> bool:
	var row := int(index / columns) + by
	if row < 0 or row >= _rows():
		return false
	_choose(mini(row * columns + index % columns, colors.size() - 1))      # the last row may be shorter
	return true


func _draw() -> void:
	draw_style_box(Ui.box(Color(1, 1, 1, 0.035), 12, 1, Color(1, 1, 1, 0.08)), Rect2(Vector2.ZERO, size))
	if has_focus():
		draw_style_box(Ui.focus_ring(12), Rect2(Vector2.ZERO, size))
	for i in colors.size():
		var col := i % columns
		var row := int(i / columns)
		var c := Vector2(PAD_X + (col + 0.5) * _cell.x, PAD_Y + (row + 0.5) * _cell.y)
		var swatch := colors[i]
		draw_circle(c, _radius + 1.5, Color(0, 0, 0, 0.35))
		draw_circle(c, _radius, swatch)
		draw_arc(c, _radius, 0.0, TAU, 28, Color(1, 1, 1, 0.28 if i != _hover else 0.65), 1.5, true)
		if i == index:
			draw_arc(c, _radius + 3.6, 0.0, TAU, 32, Color.WHITE if not has_focus() else Ui.TEXT, 2.6, true)
			draw_arc(c, _radius + 5.2, 0.0, TAU, 32, Ui.ACCENT, 1.8, true)
	var show := _hover if _hover >= 0 else index
	if show >= 0 and show < names.size():
		var font := Ui.font(500)
		var y := PAD_Y + _rows() * _cell.y + 18.0
		draw_string(font, Vector2(PAD_X + 2.0, y), names[show], HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Ui.SOFT)
