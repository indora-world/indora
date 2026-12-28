# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RouteOffer
extends PanelContainer
## Asks during a group ride whether to ride along on the leader's new route. It
## goes by itself after a while; the pause menu still leads there then.

signal accepted

const SHOW_FOR := 25.0      # s
const WIDTH := 640.0

var _title: Label
var _t := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size.x = WIDTH
	var sb := Ui.ride_box(18)
	sb.border_color = Color(Ui.ACCENT, 0.7)
	sb.set_border_width_all(2)
	add_theme_stylebox_override("panel", sb)
	var v := Ui.vbox(12)
	add_child(v)
	var head := Ui.hbox(12)
	v.add_child(head)
	head.add_child(Ui.icon("people", 28, Ui.ACCENT))
	var words := Ui.vbox(0)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(words)
	_title = Ui.ride_label(23, Color.WHITE)
	_title.add_theme_font_override("font", Ui.bold())
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	words.add_child(_title)
	var note := Ui.ride_label(17)
	note.text = tr("GROUP_OFFER_NOTE")
	words.add_child(note)
	var keys := Ui.hbox(12)
	v.add_child(keys)
	var go := _key(tr("GROUP_RIDE_ALONG") + ("" if Mobile.active else "   [G]"), true)
	go.pressed.connect(func() -> void: accepted.emit())
	keys.add_child(go)
	var stay := _key(tr("GROUP_STAY"), false)
	stay.pressed.connect(close)
	keys.add_child(stay)
	visible = false


## Never takes the focus: the arrow keys and Enter belong to the ride.
func _key(text: String, primary: bool) -> Button:
	var b := Ui.button(text, 0, 20, primary)
	b.custom_minimum_size.y = 72.0 if Mobile.active else 48.0
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.focus_mode = Control.FOCUS_NONE
	return b


func ask(text: String) -> void:
	_title.text = text
	_t = SHOW_FOR
	modulate.a = 1.0
	visible = true
	reset_size()


func close() -> void:
	_t = 0.0
	visible = false


func _process(delta: float) -> void:
	if _t <= 0.0 or not is_visible_in_tree():      # behind a menu it waits
		return
	_t -= delta
	modulate.a = clampf(_t, 0.0, 1.0)
	if _t <= 0.0:
		close()
