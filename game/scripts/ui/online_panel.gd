# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name OnlinePanel
extends VBoxContainer
## The chat of an online ride, left side: the last lines (fading after
## LINE_SECONDS) and the input, opened with the chat key (Enter) and sent with
## Enter, closed with Escape. Who rides along is in OnlineCard.

signal chat_sent(text: String)

const LINES := 6
const WIDTH := 620.0          # of the longest line
const LINE_SECONDS := 15.0

var _above := 200.0            # the panel's distance from the bottom edge, as the HUD places it
var _box: PanelContainer       # behind the lines
var _lines: Array[Label] = []
var _ages: Array[float] = []
var _input: LineEdit


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 4)
	custom_minimum_size = Vector2(660, 0)
	_box = PanelContainer.new()
	_box.add_theme_stylebox_override("panel", Ui.ride_box())
	_box.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.visible = false
	add_child(_box)
	var lines := Ui.vbox(4)
	_box.add_child(lines)
	for i in LINES:
		var l := Ui.ride_label(18, Color.WHITE)
		l.visible = false
		lines.add_child(l)
		_lines.append(l)
		_ages.append(INF)
	_input = LineEdit.new()
	_input.max_length = RealtimeClient.CHAT_MAX
	_input.placeholder_text = tr(Mobile.text_key("ONLINE_CHAT_HINT"))
	_input.custom_minimum_size = Vector2(660, 40)
	_input.visible = false
	_input.text_submitted.connect(_submit)
	_input.gui_input.connect(_input_key)
	add_child(_input)


## A chat line (or a notice when rider_name is "").
func add_line(rider_name: String, text: String, own := false) -> void:
	# Oldest at the top, newest at the bottom (just above the input).
	for i in LINES - 1:
		_lines[i].text = _lines[i + 1].text
		_lines[i].modulate = _lines[i + 1].modulate
		_ages[i] = _ages[i + 1]
	var last := _lines[LINES - 1]
	last.text = text if rider_name == "" else "%s: %s" % [rider_name, text]
	for l in _lines:      # only a long line takes the whole width and wraps
		var wide := Ui.font().get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x > WIDTH
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if wide else TextServer.AUTOWRAP_OFF
		l.custom_minimum_size.x = WIDTH if wide else 0.0
	last.modulate = Color(1.0, 0.85, 0.6) if rider_name == "" else (Color(0.75, 0.9, 1.0) if own else Color.WHITE)
	_ages[LINES - 1] = 0.0
	_show_lines()


func is_typing() -> bool:
	return _input.visible


func open_chat() -> void:
	_input.visible = true
	_input.text = ""
	_input.grab_focus()
	for i in LINES:
		_ages[i] = minf(_ages[i], LINE_SECONDS - 3.0)   # keep the recent lines readable
	_show_lines()


func close_chat() -> void:
	_input.release_focus()
	_input.visible = false


func _process(delta: float) -> void:
	if Mobile.active:       # a phone's keyboard covers the lower half: the chat stands above it
		_stand(maxf(_above, Mobile.keyboard_units(self) + 16.0) if _input.visible else _above)
	for i in LINES:
		_ages[i] += delta
	_show_lines()


## The chat stands on the cards along the lower edge, `above` units over it.
func stand_above(above: float) -> void:
	_above = above
	_stand(above)


func _stand(above: float) -> void:
	offset_top = -above
	offset_bottom = -above


func _show_lines() -> void:
	var strongest := 0.0
	for i in LINES:
		var l := _lines[i]
		var age := _ages[i]
		l.visible = l.text != "" and (age < LINE_SECONDS or _input.visible)
		l.self_modulate.a = 1.0 if _input.visible else clampf((LINE_SECONDS - age) / 2.0, 0.0, 1.0)
		if l.visible:
			strongest = maxf(strongest, l.self_modulate.a)
	_box.visible = strongest > 0.0
	_box.self_modulate.a = strongest


func _submit(text: String) -> void:
	if text.strip_edges() != "":
		chat_sent.emit(text)
	close_chat()


func _input_key(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("indora_pause"):
		close_chat()
		accept_event()
