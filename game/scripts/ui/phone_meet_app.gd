# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name PhoneMeetApp
extends VBoxContainer
## "Meet" app rendered inside the in-ride smartphone (`RidePhone`).
##
## Out of a meeting: shows Teams client status, "Next up" countdown card with
## one-click Join, remaining meetings today, and a manual paste-link field.
## In a meeting: shows live status, large Mute button, Camera, Raise Hand,
## Reactions row, Screenshare PiP shortcut, and a 2-press Leave button.
##
## Intentionally avoids compile-time autoload references so headless tests can
## instantiate it directly.

signal open_settings_requested
signal screenshare_requested

const PURPLE := Color(0.46, 0.49, 0.96)
const PURPLE_HI := Color(0.58, 0.61, 1.0)
const GOOD_GREEN := Color(0.24, 0.78, 0.45)
const DANGER_RED := Color(0.90, 0.30, 0.30)
const DANGER_HI := Color(0.98, 0.40, 0.40)
const BG_CARD := Color(0.12, 0.125, 0.14, 0.96)
const BG_CARD_HI := Color(0.17, 0.18, 0.21, 0.98)
const MUTED := Color(0.68, 0.70, 0.74)

static var _bold_font: FontVariation

var ctrl: MeetingControl
var cal: MeetingCalendar
var demo := false
var demo_meetings: Array[Dictionary] = []

var _paste_edit: LineEdit
var _leave_armed := false
var _leave_timer := 0.0
var _leave_btn: Button
var _react_feedback := ""
var _react_t := 0.0
var _msg_lbl: Label
var _next_id := ""          # the meeting on the "Next up" card
var _next_lbl: Label        # and the line that says when it starts
var _clock_t := 0.0


func _init() -> void:
	add_theme_constant_override("separation", 8)
	size_flags_vertical = Control.SIZE_EXPAND_FILL


func _process(delta: float) -> void:
	_clock_t -= delta
	if _clock_t <= 0.0:
		_clock_t = 5.0
		_follow_clock()
	if _leave_timer > 0.0:
		_leave_timer = maxf(0.0, _leave_timer - delta)
		if _leave_timer == 0.0 and _leave_armed:
			_leave_armed = false
			if _leave_btn != null:
				rebuild()
	if _react_t > 0.0:
		_react_t = maxf(0.0, _react_t - delta)
		if _react_t == 0.0:
			_react_feedback = ""
			if _msg_lbl != null and is_instance_valid(_msg_lbl):
				_msg_lbl.visible = false


## The countdown goes on, and the next meeting gets the card when it is its turn.
func _follow_clock() -> void:
	if _paste_edit == null:      # in a meeting
		return
	var now_u := int(Time.get_unix_time_from_system())
	var nxt := MeetingCalendar.next_meeting(_effective_meetings(), now_u)
	if str(nxt.get("id", "")) != _next_id:
		if not is_typing() and _paste_edit.text == "":
			rebuild()
	elif _next_lbl != null:
		_next_lbl.text = _countdown_text(nxt, now_u)


func is_typing() -> bool:
	return _paste_edit != null and is_instance_valid(_paste_edit) and _paste_edit.has_focus()


func release_typing() -> void:
	if _paste_edit != null and is_instance_valid(_paste_edit) and _paste_edit.has_focus():
		_paste_edit.release_focus()


func enable_demo_meetings(now_unix := 0) -> void:
	demo = true
	var now_u := now_unix if now_unix > 0 else int(Time.get_unix_time_from_system())
	demo_meetings = [
		{
			id = "demo-m1", title = "Engineering Stand-up",
			start_unix = now_u + 180, end_unix = now_u + 1980,
			start_hm = MeetingCalendar.fmt_hm(now_u + 180), end_hm = MeetingCalendar.fmt_hm(now_u + 1980),
			join_url = "https://teams.microsoft.com/l/meetup-join/demo-standup",
			location = "Microsoft Teams", all_day = false,
		},
		{
			id = "demo-m2", title = "Architecture Review — Screenshare",
			start_unix = now_u + 3600, end_unix = now_u + 7200,
			start_hm = MeetingCalendar.fmt_hm(now_u + 3600), end_hm = MeetingCalendar.fmt_hm(now_u + 7200),
			join_url = "https://teams.microsoft.com/l/meetup-join/demo-arch",
			location = "Microsoft Teams", all_day = false,
		},
		{
			id = "demo-m3", title = "1:1 Coffee Sync",
			start_unix = now_u + 10800, end_unix = now_u + 12600,
			start_hm = MeetingCalendar.fmt_hm(now_u + 10800), end_hm = MeetingCalendar.fmt_hm(now_u + 12600),
			join_url = "https://teams.microsoft.com/meet/demo-sync",
			location = "Microsoft Teams", all_day = false,
		},
	]


## Builds the page again. The link somebody is typing stays, and so does the focus.
func rebuild() -> void:
	var typing := is_typing()
	var typed := _paste_edit.text if _paste_edit != null else ""
	var caret := _paste_edit.caret_column if _paste_edit != null else 0
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_paste_edit = null
	_leave_btn = null
	_msg_lbl = null
	_next_lbl = null

	# Top status strip + gear shortcut to Settings -> Meetings.
	var st_card := PanelContainer.new()
	var ssb := StyleBoxFlat.new()
	ssb.bg_color = Color(0.11, 0.115, 0.16, 0.96)
	ssb.border_color = Color(PURPLE.r, PURPLE.g, PURPLE.b, 0.42)
	ssb.set_border_width_all(1)
	ssb.set_corner_radius_all(10)
	ssb.content_margin_left = 10
	ssb.content_margin_right = 8
	ssb.content_margin_top = 6
	ssb.content_margin_bottom = 6
	st_card.add_theme_stylebox_override("panel", ssb)
	var srow := HBoxContainer.new()
	srow.add_theme_constant_override("separation", 8)
	st_card.add_child(srow)
	var connected := ctrl != null and ctrl.is_connected_client()
	var in_call := ctrl != null and bool(ctrl.state.get("in_meeting", false))
	var st_col := GOOD_GREEN if (in_call or connected) else MUTED
	var st_txt := ("●  " if (in_call or connected) else "○  ") + (ctrl.status_text() if ctrl != null else tr("MEET_STATUS_OFF"))
	var slbl := _lbl(st_txt, 12, st_col)
	slbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	srow.add_child(slbl)
	var cfg_b := Button.new()
	cfg_b.text = "⚙"
	cfg_b.custom_minimum_size = Vector2(26, 24)
	cfg_b.add_theme_font_size_override("font_size", 13)
	cfg_b.tooltip_text = tr("MEET_OPEN_SETTINGS")
	cfg_b.pressed.connect(func() -> void: open_settings_requested.emit())
	_sfx_wire(cfg_b)
	srow.add_child(cfg_b)
	add_child(st_card)

	_msg_lbl = _lbl(_react_feedback, 12, PURPLE_HI, HORIZONTAL_ALIGNMENT_CENTER)
	_msg_lbl.visible = _react_feedback != ""
	add_child(_msg_lbl)

	if in_call:
		_build_in_meeting()
		return
	_build_idle_view()
	_paste_edit.text = typed
	_paste_edit.caret_column = caret
	if typing:
		_paste_edit.grab_focus()


func _build_in_meeting() -> void:
	var st: Dictionary = ctrl.state if ctrl != null else {}
	var perm: Dictionary = ctrl.permissions if ctrl != null else {}
	var muted := bool(st.get("muted", false))
	var video_on := bool(st.get("video_on", false))
	var hand_up := bool(st.get("hand_raised", false))
	var sharing := bool(st.get("sharing", false))
	var recording := bool(st.get("recording", false))

	# Call status badges.
	var badges := PackedStringArray([tr("MEET_BADGE_LIVE")])
	if sharing:
		badges.append(tr("MEET_BADGE_SHARING"))
	if recording:
		badges.append(tr("MEET_BADGE_REC"))
	var b_lbl := _lbl("  ·  ".join(badges), 12, Color(0.84, 0.87, 0.96), HORIZONTAL_ALIGNMENT_CENTER)
	add_child(b_lbl)

	# Large Mute / Unmute primary button.
	var mute_b := _pill_btn(
		("●  " + tr("MEET_BTN_UNMUTE")) if muted else ("●  " + tr("MEET_BTN_MUTE")),
		54, DANGER_RED if muted else GOOD_GREEN,
		DANGER_HI if muted else GOOD_GREEN.lightened(0.12),
		Color.WHITE if muted else Color(0.04, 0.08, 0.05), 16)
	mute_b.disabled = not bool(perm.get("can_toggle_mute", false))
	mute_b.pressed.connect(func() -> void:
		if ctrl != null:
			ctrl.toggle_mute())
	add_child(mute_b)

	# Camera + Raise Hand row.
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 8)
	add_child(row2)
	var cam_b := _pill_btn(
		("◉  " + tr("MEET_CAM_ON")) if video_on else ("○  " + tr("MEET_CAM_OFF")),
		42, PURPLE if video_on else BG_CARD, PURPLE_HI if video_on else BG_CARD_HI,
		Color(0.05, 0.06, 0.12) if video_on else Color.WHITE, 13)
	cam_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cam_b.disabled = not bool(perm.get("can_toggle_video", false))
	cam_b.pressed.connect(func() -> void:
		if ctrl != null:
			ctrl.toggle_video())
	row2.add_child(cam_b)

	var hand_b := _pill_btn(
		("▲  " + tr("MEET_HAND_UP")) if hand_up else ("△  " + tr("MEET_HAND_RAISE")),
		42, Color(0.95, 0.72, 0.28) if hand_up else BG_CARD,
		Color(1.0, 0.80, 0.40) if hand_up else BG_CARD_HI,
		Color(0.08, 0.06, 0.03) if hand_up else Color.WHITE, 13)
	hand_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hand_b.disabled = not bool(perm.get("can_toggle_hand", false))
	hand_b.pressed.connect(func() -> void:
		if ctrl != null:
			ctrl.toggle_hand())
	row2.add_child(hand_b)

	# Reactions row (uses crisp BMP symbols that render on every OS font).
	add_child(_lbl(tr("MEET_REACTIONS_CAP").to_upper(), 11, MUTED))
	var rrow := HBoxContainer.new()
	rrow.add_theme_constant_override("separation", 6)
	add_child(rrow)
	var can_react := bool(perm.get("can_react", false))
	for spec: Array in [["like", "+1", "Like"], ["love", "❤", "Love"], ["applause", "★", "Applause"], ["laugh", "☺", "Laugh"], ["wow", "!", "Wow"]]:
		var rb := _pill_btn(str(spec[1]), 38, BG_CARD, BG_CARD_HI, Color.WHITE, 15)
		rb.tooltip_text = str(spec[2])
		rb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rb.disabled = not can_react
		var rkind := str(spec[0])
		var rlabel := str(spec[2])
		rb.pressed.connect(func() -> void:
			if ctrl != null:
				ctrl.react(rkind)
			_react_feedback = tr("MEET_SENT_REACTION") % rlabel
			_react_t = 1.6
			if _msg_lbl != null and is_instance_valid(_msg_lbl):
				_msg_lbl.text = _react_feedback
				_msg_lbl.visible = true)
		rrow.add_child(rb)

	# Quick toggle for Phase 2 Screenshare PiP.
	var ss_b := _pill_btn("▣  " + tr("MEET_BTN_SCREENSHARE"), 38, Color(0.15, 0.17, 0.24), Color(0.22, 0.25, 0.34), Color.WHITE, 13)
	ss_b.pressed.connect(func() -> void: screenshare_requested.emit())
	add_child(ss_b)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(spacer)

	# Two-press Leave confirmation button.
	_leave_btn = _pill_btn(
		("✕  " + tr("MEET_BTN_LEAVE_CONFIRM")) if _leave_armed else ("✕  " + tr("MEET_BTN_LEAVE")),
		42, DANGER_RED if _leave_armed else Color(0.36, 0.14, 0.16),
		DANGER_HI if _leave_armed else Color(0.52, 0.18, 0.20), Color.WHITE, 14)
	_leave_btn.disabled = not bool(perm.get("can_leave", false))
	_leave_btn.pressed.connect(_on_leave_pressed)
	add_child(_leave_btn)


func _on_leave_pressed() -> void:
	if not _leave_armed:
		_leave_armed = true
		_leave_timer = 3.0
		if _leave_btn != null and is_instance_valid(_leave_btn):
			_leave_btn.text = "✕  " + tr("MEET_BTN_LEAVE_CONFIRM")
		return
	_leave_armed = false
	_leave_timer = 0.0
	if ctrl != null:
		ctrl.leave()


func _build_idle_view() -> void:
	var items := _effective_meetings()
	var now_u := int(Time.get_unix_time_from_system())
	var nxt := MeetingCalendar.next_meeting(items, now_u)
	_next_id = str(nxt.get("id", ""))

	if not nxt.is_empty():
		var hero := PanelContainer.new()
		var hsb := StyleBoxFlat.new()
		hsb.bg_color = Color(0.13, 0.14, 0.22, 0.98)
		hsb.border_color = Color(PURPLE.r, PURPLE.g, PURPLE.b, 0.55)
		hsb.set_border_width_all(1)
		hsb.set_corner_radius_all(13)
		hsb.set_content_margin_all(12)
		hero.add_theme_stylebox_override("panel", hsb)
		var hv := VBoxContainer.new()
		hv.add_theme_constant_override("separation", 6)
		hero.add_child(hv)
		hv.add_child(_lbl(tr("MEET_NEXT_UP").to_upper(), 10, PURPLE_HI))
		var t_lbl := _lbl(str(nxt.get("title", "Meeting")), 15, Color.WHITE)
		t_lbl.add_theme_font_override("font", _bold())
		t_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		hv.add_child(t_lbl)
		_next_lbl = _lbl(_countdown_text(nxt, now_u), 12, MUTED)
		hv.add_child(_next_lbl)
		var jurl := str(nxt.get("join_url", ""))
		if jurl != "":
			var jb := _pill_btn("▶  " + tr("MEET_BTN_JOIN"), 36, PURPLE, PURPLE_HI, Color(0.05, 0.06, 0.12), 13)
			jb.pressed.connect(func() -> void: _join_url(jurl))
			hv.add_child(jb)
		add_child(hero)
	else:
		var empty_c := PanelContainer.new()
		var esb := StyleBoxFlat.new()
		esb.bg_color = BG_CARD
		esb.set_corner_radius_all(12)
		esb.set_content_margin_all(12)
		empty_c.add_theme_stylebox_override("panel", esb)
		var ev := VBoxContainer.new()
		ev.add_theme_constant_override("separation", 6)
		empty_c.add_child(ev)
		var why := _lbl(cal.last_error if cal != null and cal.last_error != "" and not demo else tr("MEET_NO_UPCOMING"), 13, MUTED)
		why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ev.add_child(why)
		var cfg := _pill_btn(tr("MEET_OPEN_SETTINGS"), 32, Color(0.18, 0.20, 0.26), BG_CARD_HI, Color.WHITE, 12)
		cfg.pressed.connect(func() -> void: open_settings_requested.emit())
		ev.add_child(cfg)
		add_child(empty_c)

	# Remaining meetings today.
	var others := items.filter(func(m: Dictionary) -> bool: return str(m.get("id", "")) != _next_id and int(m.get("end_unix", 0)) > now_u)
	if not others.is_empty():
		add_child(_lbl(tr("MEET_TODAY_CAP").to_upper(), 11, MUTED))
		var sc := ScrollContainer.new()
		sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
		sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		add_child(sc)
		var list := VBoxContainer.new()
		list.add_theme_constant_override("separation", 6)
		list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sc.add_child(list)
		for m: Dictionary in others:
			list.add_child(_meeting_row(m))
	else:
		var sp := Control.new()
		sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
		add_child(sp)

	# Manual "Paste meeting link" row for ad-hoc invites.
	add_child(_lbl(tr("MEET_PASTE_CAP").to_upper(), 10, MUTED))
	var prow := HBoxContainer.new()
	prow.add_theme_constant_override("separation", 6)
	add_child(prow)
	_paste_edit = LineEdit.new()
	_paste_edit.placeholder_text = tr("MEET_PASTE_HINT")
	_paste_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_paste_edit.custom_minimum_size = Vector2(0, 34)
	_paste_edit.text_submitted.connect(func(t: String) -> void: _join_url(t))
	_paste_edit.gui_input.connect(func(ev: InputEvent) -> void:
		if ev.is_action_pressed("ui_cancel") or ev.is_action_pressed("indora_pause"):
			_paste_edit.release_focus()
			accept_event())
	prow.add_child(_paste_edit)
	var go_b := _pill_btn(tr("MEET_BTN_JOIN"), 34, PURPLE, PURPLE_HI, Color(0.05, 0.06, 0.12), 12)
	go_b.custom_minimum_size = Vector2(58, 34)
	go_b.pressed.connect(func() -> void: _join_url(_paste_edit.text))
	prow.add_child(go_b)


func _meeting_row(m: Dictionary) -> PanelContainer:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = BG_CARD
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 10
	sb.content_margin_right = 8
	sb.content_margin_top = 7
	sb.content_margin_bottom = 7
	card.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	card.add_child(row)
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 2)
	row.add_child(col)
	var n := _lbl(str(m.get("title", "Meeting")), 13, Color.WHITE)
	n.add_theme_font_override("font", _bold())
	n.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(n)
	col.add_child(_lbl(_span_text(m), 11, MUTED))
	var jurl := str(m.get("join_url", ""))
	if jurl != "":
		var jb := _pill_btn("▶", 30, PURPLE, PURPLE_HI, Color(0.05, 0.06, 0.12), 12)
		jb.custom_minimum_size = Vector2(32, 30)
		jb.pressed.connect(func() -> void: _join_url(jurl))
		row.add_child(jb)
	return card


func _join_url(raw: String) -> void:
	var u := MeetingCalendar.extract_join_url(raw)
	if u == "":
		u = raw.strip_edges()
	if demo and u != "":
		if ctrl != null:
			ctrl.set_demo_meeting(true, true, false, false)
		return
	if ctrl != null and ctrl.open_join_url(u):
		_react_feedback = tr("MEET_OPENING_TEAMS")
		_react_t = 2.0
		if _msg_lbl != null and is_instance_valid(_msg_lbl):
			_msg_lbl.text = _react_feedback
			_msg_lbl.visible = true


func _effective_meetings() -> Array[Dictionary]:
	if demo:
		return demo_meetings
	return cal.meetings if cal != null else []


static func _countdown_text(m: Dictionary, now_u: int) -> String:
	var st := int(m.get("start_unix", 0))
	var diff_min := roundi(float(st - now_u) / 60.0)
	var span := _span_text(m)
	if bool(m.get("all_day", false)):
		return span
	if diff_min <= 0:
		return "%s · %s" % [TranslationServer.translate("MEET_NOW"), span]
	if diff_min < 60:
		return "%s · %s" % [TranslationServer.translate("MEET_IN_MIN") % diff_min, span]
	return span


static func _span_text(m: Dictionary) -> String:
	if bool(m.get("all_day", false)):
		return TranslationServer.translate("MEET_ALL_DAY")
	return "%s – %s" % [str(m.get("start_hm", "")), str(m.get("end_hm", ""))]


func _pill_btn(txt: String, h: int, bg: Color, bg_hi: Color, fg: Color, fsz: int) -> Button:
	var b := Button.new()
	b.text = txt
	b.custom_minimum_size = Vector2(0, h)
	b.add_theme_font_size_override("font_size", fsz)
	b.add_theme_font_override("font", _bold())
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(10)
	s.content_margin_left = 10
	s.content_margin_right = 10
	b.add_theme_stylebox_override("normal", s)
	var sh := s.duplicate() as StyleBoxFlat
	sh.bg_color = bg_hi
	b.add_theme_stylebox_override("hover", sh)
	var sd := s.duplicate() as StyleBoxFlat
	sd.bg_color = Color(0.14, 0.15, 0.17, 0.65)
	b.add_theme_stylebox_override("disabled", sd)
	b.add_theme_color_override("font_color", fg)
	b.add_theme_color_override("font_hover_color", fg)
	b.add_theme_color_override("font_disabled_color", Color(0.45, 0.47, 0.50))
	_sfx_wire(b)
	return b


static func _bold() -> FontVariation:
	if _bold_font == null:
		_bold_font = FontVariation.new()
		_bold_font.base_font = ThemeDB.fallback_font
		_bold_font.variation_embolden = 0.7
	return _bold_font


static func _lbl(text: String, size := 14, col := Color.WHITE, align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.horizontal_alignment = align
	return l


func _sfx_wire(c: Control) -> void:
	var sfx := get_node_or_null("/root/Sfx")
	if sfx != null:
		sfx.call("wire", c)
