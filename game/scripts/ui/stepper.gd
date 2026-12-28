# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Stepper
extends Control
## One of several options, stepped through in place: "‹ value ›". Left and right
## (keys, gamepad, shifters) or the arrows change it, Enter takes the next one.

signal changed(index: int)

const HEIGHT := 44.0

var options: Array = []
var index := 0
var disabled := false:
	set(v):
		disabled = v
		focus_mode = Control.FOCUS_NONE if v else Control.FOCUS_ALL
		queue_redraw()
var _side := 0        # arrow under the mouse: -1 left, 1 right
var _push := 0.0      # the value slides in from the side it came from
var _tap := TouchTap.new()      # on a phone: a tap, not the start of a swipe


func _init(opts: Array = [], i := 0, width := 300.0) -> void:
	options = opts
	index = clampi(i, 0, maxi(0, opts.size() - 1))
	custom_minimum_size = Vector2(width, maxf(HEIGHT, Mobile.touch) if Mobile.active else HEIGHT)      # a finger needs more
	focus_mode = Control.FOCUS_ALL
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	mouse_exited.connect(func() -> void:
		_side = 0
		queue_redraw())
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)


func _ready() -> void:
	Sfx.wire(self)


func step(by: int) -> void:
	if disabled or options.size() < 2:
		return
	index = posmod(index + by, options.size())
	_push = float(signi(by))
	create_tween().tween_method(func(x: float) -> void:
		_push = x
		queue_redraw(), _push, 0.0, 0.16).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	Sfx.play("click")
	changed.emit(index)


## Sets the value without telling anyone.
func show_index(i: int) -> void:
	index = clampi(i, 0, options.size() - 1)
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_SCROLL_BEGIN:
		_tap.cancel()


func _gui_input(event: InputEvent) -> void:
	if disabled:
		return
	if Mobile.active and event is InputEventMouse:      # a swipe scrolls the list instead
		if _tap.read(event):
			grab_focus()
			step(-1 if (event as InputEventMouse).position.x < size.x * 0.4 else 1)
		return
	if event is InputEventMouseMotion:
		var s := -1 if (event as InputEventMouseMotion).position.x < size.x * 0.4 else 1
		if s != _side:
			_side = s
			queue_redraw()
	elif event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		grab_focus()
		accept_event()
		step(-1 if (event as InputEventMouseButton).position.x < size.x * 0.4 else 1)
	elif event.is_action_pressed("ui_left", true):
		accept_event()      # first: a page that is built again takes this out of the tree
		step(-1)
	elif event.is_action_pressed("ui_right", true) or event.is_action_pressed("ui_accept"):
		accept_event()
		step(1)


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	var focused := has_focus()
	draw_style_box(Ui.box(Color(1, 1, 1, 0.03 if disabled else (0.12 if focused or _side != 0 else 0.075)), 12, 1, Color(1, 1, 1, 0.08)), r)
	if focused:
		draw_style_box(Ui.focus_ring(12), r)
	if options.is_empty():
		return
	var font := Ui.font(500)
	var text := str(options[index])
	var fs := 18
	var room := size.x - 84.0
	while fs > 13 and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > room:
		fs -= 1
	var y := (size.y + font.get_ascent(fs) - font.get_descent(fs)) * 0.5
	var col := Color(Ui.TEXT, (0.4 if disabled else 1.0) * (1.0 - 0.7 * absf(_push)))
	draw_string(font, Vector2(42.0 + _push * 22.0, y), text, HORIZONTAL_ALIGNMENT_CENTER, room, fs, col)
	if disabled or options.size() < 2:
		return
	for s: int in [-1, 1]:
		var c := Vector2(21.0 if s < 0 else size.x - 21.0, size.y * 0.5)
		var a := 1.0 if _side == s else (0.85 if focused else 0.5)
		draw_polyline(PackedVector2Array([c + Vector2(-3.5 * s, -6.5), c + Vector2(3.5 * s, 0), c + Vector2(-3.5 * s, 6.5)]), Color(Ui.ACCENT if focused or _side == s else Ui.TEXT, a), 2.2, true)
