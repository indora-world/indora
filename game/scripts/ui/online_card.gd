# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name OnlineCard
extends PanelContainer
## Riding online, everything in one card at the right: the kind of ride and how
## many are in it, the group's code to pass on, a line when something needs
## saying (connecting, nobody here yet), and the riders around the player.

const ROWS := 9
const WIDTH := 250.0
const ROW_HEIGHT := 27.0      # the arrows come from another font, which makes a line higher

var _title: Label
var _count: Label
var _code_row: HBoxContainer
var _code: Label
var _note: Label
var _lead: Label               # who leads the group
var _line: ColorRect
var _rows: Array = []
var _more: Label


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size.x = WIDTH
	add_theme_stylebox_override("panel", Ui.ride_box())
	var v := Ui.vbox(2)
	add_child(v)
	var head := Ui.hbox(8)
	head.add_child(Ui.icon("people", 20, Ui.TEXT))
	_title = Ui.ride_label(17, Ui.TEXT)
	_title.add_theme_font_override("font", Ui.bold())
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.clip_text = true
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(_title)
	_count = Ui.ride_label(17, Ui.SOFT)
	head.add_child(_count)
	v.add_child(head)
	_code_row = Ui.hbox(8)
	var word := Ui.ride_label(17, Ui.SOFT)
	word.text = tr("ONLINE_CARD_CODE")
	word.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	word.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_code_row.add_child(word)
	_code = Ui.ride_label(28, Ui.ACCENT)
	_code.add_theme_font_override("font", Ui.bold())
	_code_row.add_child(_code)
	v.add_child(_code_row)
	_lead = Ui.ride_label(16, Ui.TEXT)
	_lead.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lead.custom_minimum_size.x = WIDTH - 24.0
	v.add_child(_lead)
	_note = Ui.ride_label(16, Ui.SOFT)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size.x = WIDTH - 24.0
	v.add_child(_note)
	_line = Ui.hsep(0.16)
	v.add_child(_line)
	for i in ROWS:
		v.add_child(_rider_row())
	_more = Ui.ride_label(16, Ui.SOFT)
	v.add_child(_more)
	show_riders([])


func _rider_row() -> Control:
	var row := Ui.hbox(7)
	row.custom_minimum_size.y = ROW_HEIGHT
	var dot := Ui.dot(Color.WHITE, 10.0)
	row.add_child(dot)
	var who := Ui.ride_label(17, Color.WHITE)
	who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.clip_text = true
	who.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(who)
	var star := Ui.icon("star", 16, Ui.ACCENT)
	star.visible = false
	row.add_child(star)
	var watts := Ui.ride_label(16, Ui.SOFT)
	watts.custom_minimum_size.x = 48
	watts.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(watts)
	var gap := Ui.ride_label(16, Color.WHITE)
	gap.custom_minimum_size.x = 64
	gap.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	gap.size_flags_stretch_ratio = 1.8      # for a route's name
	row.add_child(gap)
	_rows.append({row = row, dot = dot, who = who, star = star, watts = watts, gap = gap})
	return row


## The head: what kind of ride, how many ride in it (0: not known yet), the
## group's code ("" outside one), a note, which `trouble` marks as a problem, and
## who leads the group.
func show_state(title: String, count: int, code: String, note := "", trouble := false, lead := "") -> void:
	_lead.text = lead
	_lead.visible = lead != ""
	_title.text = title
	_count.text = str(count) if count > 0 else ""
	_code.text = code
	_code_row.visible = code != ""
	_note.text = note
	_note.visible = note != ""
	_note.add_theme_color_override("font_color", Ui.CLIMB if trouble else Ui.SOFT)


## The nearest riders, ahead on top, with the player in their place among them
## (the entries of `rider_list()` in main.gd).
func show_riders(list: Array) -> void:
	var me := 0
	for i in list.size():
		if list[i].you:
			me = i
	var first := clampi(me - ROWS / 2, 0, maxi(0, list.size() - ROWS))
	_line.visible = not list.is_empty()
	for i in ROWS:
		var at := first + i
		(_rows[i].row as Control).visible = at < list.size()
		if at < list.size():
			_show_rider(_rows[i], list[at])
	_more.text = tr("HUD_MORE_RIDERS") % (list.size() - ROWS)
	_more.visible = list.size() > ROWS


func _show_rider(w: Dictionary, e: Dictionary) -> void:
	(w.dot as Panel).self_modulate = e.color
	(w.who as Label).text = e.name
	(w.star as Control).visible = e.get("leads", false)
	(w.who as Label).add_theme_color_override("font_color", Ui.ACCENT if e.you else Color.WHITE)
	(w.watts as Label).text = tr("HUD_PAUSED_SHORT") if e.paused else "%d W" % roundi(e.power)
	var gap := w.gap as Label
	var elsewhere: bool = e.route != ""
	(w.watts as Label).visible = not elsewhere     # the route's name needs the room
	gap.clip_text = elsewhere
	gap.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS if elsewhere else TextServer.OVERRUN_NO_TRIMMING
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL if elsewhere else Control.SIZE_FILL
	gap.text = ""
	var col := Ui.SOFT
	if elsewhere:
		gap.text = str(e.route)
	elif not e.you:
		var ahead: bool = e.gap >= 0.0
		var d: Array = Settings.distance_text(absf(e.gap), 1) if absf(e.gap) >= 1000.0 else []
		gap.text = ("▲ " if ahead else "▼ ") + ("%s %s" % d if not d.is_empty() else "%d m" % roundi(absf(e.gap)))
		col = Color(1.0, 0.72, 0.55) if ahead else Color(0.62, 0.92, 0.66)
	gap.add_theme_color_override("font_color", col)
