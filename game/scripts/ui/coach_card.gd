# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name CoachCard
extends PanelContainer
## Frosted-glass HUD broadcast card for live coach and commentator lines, plus
## the matching review card shown on SummaryScreen and ResultsScreen.

const BASE_TOP := 178.0
const BELOW_BANNER_TOP := 278.0
const FADE_IN := 0.28
const FADE_OUT := 0.65

var _accent_bar: Panel
var _icon: TextureRect
var _badge: Label
var _ai_pill: PanelContainer
var _quote: Label
var _time_left := 0.0
var _age := 0.0
var _target_top := BASE_TOP


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false
	modulate.a = 0.0
	var sb := Ui.box(Color(Ui.INK, 0.86), 16, 1, Color(Ui.ACCENT, 0.35))
	sb.content_margin_left = 14
	sb.content_margin_right = 20
	sb.content_margin_top = 12
	sb.content_margin_bottom = 13
	add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(row)

	_accent_bar = Panel.new()
	_accent_bar.custom_minimum_size = Vector2(4, 0)
	_accent_bar.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_accent_bar.add_theme_stylebox_override("panel", Ui.box(Ui.ACCENT, 2, 0))
	_accent_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_accent_bar)

	var col := Ui.vbox(5)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(col)

	var head := Ui.hbox(8)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_icon = Ui.icon("user", 18.0, Ui.ACCENT)
	head.add_child(_icon)
	_badge = Ui.ride_label(14, Ui.ACCENT)
	_badge.add_theme_font_override("font", Ui.bold())
	_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(_badge)

	_ai_pill = PanelContainer.new()
	var psb := Ui.box(Color(1.0, 1.0, 1.0, 0.12), 6, 1, Color(1.0, 1.0, 1.0, 0.22))
	psb.content_margin_left = 7
	psb.content_margin_right = 7
	psb.content_margin_top = 1
	psb.content_margin_bottom = 1
	_ai_pill.add_theme_stylebox_override("panel", psb)
	_ai_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ai_lbl := Ui.ride_label(11, Ui.SOFT)
	ai_lbl.add_theme_font_override("font", Ui.bold())
	ai_lbl.text = tr("COACH_AI_BADGE")
	ai_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ai_pill.add_child(ai_lbl)
	_ai_pill.visible = false
	head.add_child(_ai_pill)
	col.add_child(head)

	_quote = Ui.ride_label(21 if Mobile.active else 20, Ui.TEXT)
	_quote.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_quote.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_quote.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_quote)


func show_line(payload: Dictionary) -> void:
	var ch := CoachLines.valid(str(payload.get("character", CoachLines.OFF)))
	var text := str(payload.get("text", "")).strip_edges()
	if ch == CoachLines.OFF or text == "":
		return
	var m: Dictionary = CoachLines.meta(ch)
	var col: Color = m.color
	var bar_sb := _accent_bar.get_theme_stylebox("panel") as StyleBoxFlat
	if bar_sb != null:
		bar_sb.bg_color = col
	_icon.texture = Ui.tex(str(m.icon))
	_icon.self_modulate = col
	_badge.text = tr(str(m.badge_key)).to_upper()
	_badge.add_theme_color_override("font_color", col)
	_ai_pill.visible = bool(payload.get("from_ai", false))
	_quote.text = text
	var sb := get_theme_stylebox("panel") as StyleBoxFlat
	if sb != null:
		sb.border_color = Color(col, 0.42)
	_time_left = clampf(4.8 + float(text.length()) * 0.035, 5.8, 9.5)
	_age = 0.0
	visible = true
	modulate.a = 0.0


func clear_line() -> void:
	_time_left = 0.0
	_age = 0.0
	visible = false
	modulate.a = 0.0


## Advances fade/slide animations and keeps clear of the main HUD banner.
func tick(delta: float, in_menu: bool, banner_visible: bool, wrap: Control) -> void:
	if _time_left <= 0.0:
		visible = false
		return
	if not in_menu:
		_age += delta
		_time_left -= delta
	var alpha := 1.0
	if _age < FADE_IN:
		alpha = smoothstep(0.0, 1.0, _age / FADE_IN)
	elif _time_left < FADE_OUT:
		alpha = clampf(_time_left / FADE_OUT, 0.0, 1.0)
	modulate.a = 0.0 if in_menu else alpha
	visible = _time_left > 0.0
	if wrap != null:
		var want := BELOW_BANNER_TOP if banner_visible else BASE_TOP
		_target_top = lerpf(_target_top, want, clampf(delta * 10.0, 0.0, 1.0))
		var slide := (1.0 - minf(_age / FADE_IN, 1.0)) * -10.0
		wrap.offset_top = _target_top + slide


## Builds a styled post-ride coach review & next-ride suggestion card for
## SummaryScreen and ResultsScreen. Call `update_review_card(card, review)`
## later if an async AI review finishes while the screen is open.
static func make_review_card(review: Dictionary) -> PanelContainer:
	var card := PanelContainer.new()
	var sb := Ui.box(Color(1.0, 1.0, 1.0, 0.045), 14, 1, Color(Ui.ACCENT, 0.35))
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 14
	sb.content_margin_bottom = 14
	card.add_theme_stylebox_override("panel", sb)

	var v := Ui.vbox(8)
	card.add_child(v)

	var head := Ui.hbox(10)
	var ic := Ui.icon("user", 20.0, Ui.ACCENT)
	head.add_child(ic)
	var title := Ui.label("", 16, Ui.ACCENT)
	title.add_theme_font_override("font", Ui.bold())
	head.add_child(title)
	var ai_tag := Ui.label(TranslationServer.translate("COACH_AI_BADGE"), 12, Ui.SOFT)
	ai_tag.add_theme_font_override("font", Ui.bold())
	head.add_child(ai_tag)
	v.add_child(head)

	var body := Ui.wrapped("", 18, Ui.TEXT)
	v.add_child(body)

	var sug_row := Ui.hbox(10)
	var sug_ic := Ui.icon("route", 18.0, Ui.SOFT)
	sug_row.add_child(sug_ic)
	var sug := Ui.wrapped("", 16, Ui.SOFT)
	sug_row.add_child(sug)
	v.add_child(sug_row)

	card.set_meta("icon", ic)
	card.set_meta("title", title)
	card.set_meta("ai_tag", ai_tag)
	card.set_meta("body", body)
	card.set_meta("sug_row", sug_row)
	card.set_meta("sug", sug)
	update_review_card(card, review)
	return card


static func update_review_card(card: PanelContainer, review: Dictionary) -> void:
	if card == null or review.is_empty():
		return
	var ch := CoachLines.valid(str(review.get("character", CoachLines.OFF)))
	if ch == CoachLines.OFF:
		card.visible = false
		return
	var m: Dictionary = CoachLines.meta(ch)
	var col: Color = m.color
	var sb := card.get_theme_stylebox("panel") as StyleBoxFlat
	if sb != null:
		sb.border_color = Color(col, 0.4)
	var ic := card.get_meta("icon") as TextureRect
	ic.texture = Ui.tex(str(m.icon))
	ic.self_modulate = col
	var title := card.get_meta("title") as Label
	title.text = "%s · %s" % [TranslationServer.translate("COACH_REVIEW_TITLE"), TranslationServer.translate(str(m.badge_key))]
	title.add_theme_color_override("font_color", col)
	var ai_tag := card.get_meta("ai_tag") as Label
	ai_tag.visible = bool(review.get("from_ai", false))
	var body := card.get_meta("body") as Label
	body.text = str(review.get("review", ""))
	var sug_txt := str(review.get("suggestion", "")).strip_edges()
	var sug_row := card.get_meta("sug_row") as HBoxContainer
	sug_row.visible = sug_txt != ""
	var sug := card.get_meta("sug") as Label
	sug.text = sug_txt
	card.visible = body.text != ""
