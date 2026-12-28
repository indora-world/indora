# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name PictureCard
extends Button
## A picture to choose: name and a few facts over its darkened foot, a symbol in
## the corner, an amber frame while it is the chosen one.

const RADIUS := 16

var _pic: Picture
var _frame: Panel
var _check: Control


func _init(tex: Texture2D, title: String, sub: String, symbol := "", min_size := Vector2(360, 210), title_size := 22, note := "") -> void:
	toggle_mode = true
	custom_minimum_size = min_size
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for s: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		add_theme_stylebox_override(s, StyleBoxEmpty.new())
	add_theme_stylebox_override("focus", Ui.focus_ring(RADIUS, Color.WHITE))
	_pic = Picture.new(tex, RADIUS)
	_pic.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pic.set_param("shade_bottom", 0.92)
	_pic.set_param("shade_top", 0.25)
	_pic.set_param("bright", 0.92)
	add_child(_pic)
	_frame = Panel.new()
	_frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_frame)
	var texts := Ui.vbox(1)
	texts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	texts.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	texts.grow_vertical = Control.GROW_DIRECTION_BEGIN
	texts.offset_left = 18
	texts.offset_right = -16
	texts.offset_bottom = -13
	texts.offset_top = -13
	add_child(texts)
	var t := Ui.title(title, title_size)
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	texts.add_child(t)
	var l := Ui.label(sub, 16, Ui.SOFT)
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	texts.add_child(l)
	if symbol != "":
		_corner(Ui.icon(symbol, 20, Color.WHITE), Control.PRESET_TOP_LEFT)
	if note != "":
		var n := Ui.label(note, 15, Ui.ACCENT)
		_corner(n, Control.PRESET_TOP_RIGHT)
	_check = _corner(Ui.icon("check", 18, Ui.ON_ACCENT), Control.PRESET_TOP_RIGHT, Ui.ACCENT)
	toggled.connect(func(_on: bool) -> void: _show_state())
	for s: Signal in [mouse_entered, mouse_exited, focus_entered, focus_exited]:
		s.connect(_show_state)
	Sfx.wire(self)
	_show_state()


func _corner(c: Control, at: Control.LayoutPreset, bg := Color(Ui.INK, 0.55)) -> Control:
	var p := PanelContainer.new()
	var sb := Ui.box(bg, 17)
	sb.set_content_margin_all(7)
	if c is Label:
		sb.content_margin_left = 12
		sb.content_margin_right = 12
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(c)
	add_child(p)
	p.set_anchors_preset(at)
	p.offset_top = 12
	if at == Control.PRESET_TOP_RIGHT:
		p.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		p.offset_right = -12
		p.offset_left = -12
	else:
		p.offset_left = 12
	return p


func choose(on: bool) -> void:
	set_pressed_no_signal(on)
	_show_state()


func _show_state() -> void:
	var lit := is_hovered() or has_focus()
	var sb := Ui.box(Color.TRANSPARENT, RADIUS, 3 if button_pressed else 1, Ui.ACCENT if button_pressed else Color(1, 1, 1, 0.28 if lit else 0.1))
	sb.draw_center = false
	_frame.add_theme_stylebox_override("panel", sb)
	_check.visible = button_pressed
	if is_inside_tree():
		create_tween().tween_property(_pic, "zoom", 1.06 if lit else 1.0, 0.25).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
