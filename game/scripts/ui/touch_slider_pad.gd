# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name TouchSliderPad
extends Control
## Lies over a slider on a phone, so that a finger scrolling the list does not
## move it: it takes a drag that goes sideways, or a tap. An up-or-down drag is
## left to the list the slider stands in.

const SLOP := 14.0           # movement that still counts as a tap, units

var _from := Vector2.ZERO
var _held := false
var _sliding := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS


func _notification(what: int) -> void:
	if what == NOTIFICATION_SCROLL_BEGIN and not _sliding:
		_held = false


func _gui_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	var motion := event as InputEventMouseMotion
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		if button.pressed:
			_held = true
			_sliding = false
			_from = button.position
		elif _held:
			_held = false
			if _sliding or button.position.distance_to(_from) < SLOP:
				_set_to(button.position.x)
	elif motion != null and _held:
		var moved := motion.position - _from
		if not _sliding and absf(moved.x) > SLOP and absf(moved.x) > absf(moved.y):
			_sliding = true
		if _sliding:
			_set_to(motion.position.x)
			accept_event()     # the list must not scroll along


func _set_to(x: float) -> void:
	var slider := get_parent() as HSlider
	if slider == null or not slider.editable:
		return
	var grabber := float(slider.get_theme_icon("grabber").get_width())
	var share := clampf((x - grabber * 0.5) / maxf(1.0, size.x - grabber), 0.0, 1.0)
	slider.value = slider.min_value + share * (slider.max_value - slider.min_value)
