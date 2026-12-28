# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name KeyboardPan
extends Node
## Keeps the text field that is being typed into above a phone's keyboard: the
## layer it is on slides up by what would be covered, and back when the keyboard
## or the focus goes.

const GAP := 12.0            # between the field and the keyboard, screen units

var pretend := -1.0          # a keyboard height for the tests, screen units

var _layer: CanvasLayer      # the one that is slid up


func _process(_delta: float) -> void:
	var field := get_viewport().gui_get_focus_owner() as LineEdit
	var high := _keyboard() if field != null else 0.0
	var layer: CanvasLayer = null
	var up: Node = field if high > 0.0 else null
	while up != null and layer == null:
		layer = up as CanvasLayer
		up = up.get_parent()
	if is_instance_valid(_layer) and _layer != layer:
		_layer.offset.y = 0.0
	_layer = layer
	if layer == null:
		return
	var bottom := (field.get_global_transform_with_canvas() * Vector2(0, field.size.y)).y - layer.offset.y
	layer.offset.y = minf(0.0, get_viewport().get_visible_rect().size.y - high - GAP - bottom)


func _keyboard() -> float:
	if pretend >= 0.0:
		return pretend
	var pixels := float(DisplayServer.virtual_keyboard_get_height())
	if pixels <= 0.0:
		return 0.0
	return pixels * get_viewport().get_visible_rect().size.y / float(DisplayServer.window_get_size().y)
