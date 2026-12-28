# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name ConfirmScreen
extends MenuScreen
## A short question over the current screen.

var title := ""
var text := ""
var yes := ""
var no := ""
var action := Callable()
var _no: Button


func _init() -> void:
	overlay = true


func build() -> void:
	var v := dialog(520)
	v.add_child(Ui.title(title, 30))
	if text != "":
		v.add_child(Ui.wrapped(text, 18))
	var row := Ui.hbox(14)
	v.add_child(row)
	var y := Ui.button(yes, 0, 19, true)
	_no = Ui.button(no, 0, 19)
	for b: Button in [y, _no]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(b)
	y.pressed.connect(func() -> void: action.call())
	_no.pressed.connect(close)


func first_focus() -> Control:
	return _no
