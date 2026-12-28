# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name TouchTap
extends RefCounted
## Tells a tap from the start of a swipe. On a phone a control that would act as
## soon as it is touched acts when the finger lifts without having moved, so a
## thumb that scrolls the list changes nothing.

const SLOP := 14.0           # movement that still counts as a tap, units

var _from := Vector2.ZERO
var _held := false


## Give it the control's input events; true when one ends a tap.
func read(event: InputEvent) -> bool:
	var motion := event as InputEventMouseMotion
	if motion != null and _held and motion.global_position.distance_to(_from) >= SLOP:
		_held = false
	var button := event as InputEventMouseButton
	if button == null or button.button_index != MOUSE_BUTTON_LEFT:
		return false
	if button.pressed:
		_from = button.global_position
		_held = true
		return false
	var tap := _held and button.global_position.distance_to(_from) < SLOP
	_held = false
	return tap


## The list began to scroll: whatever was under the finger stays as it was.
func cancel() -> void:
	_held = false
