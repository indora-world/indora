# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name HelpScreen
extends MenuScreen
## Keyboard and gamepad controls, then the version, credits, licence, imprint, privacy and health notice (About). On a phone just About.

const ROWS := [
	["HELP_PAUSE", "Esc", "Start"],
	["HELP_CAMERA", "C", "Y"],
	["HELP_WORKOUTS", "W", "Back"],
	["HELP_ERG", "E", "X"],
	["HELP_SKIP", "N", "RB"],
	["HELP_INTENSITY", "Page_↑ / Page_↓", "D-pad ← / →"],
	["HELP_DIFFICULTY", "+ / −", "LT / RT"],
	["HELP_VSHIFT_TOGGLE", "V", "—"],
	["HELP_VIRTUAL_SHIFT", "← / →  ·  , / .", "B / A  ·  − / +"],
	["HELP_FAN_MODE", "F", "—"],
	["HELP_FAN_POWER", "F7 / F8", "—"],
	["HELP_SIM_POWER", "↑ / ↓", "D-pad ↑ / ↓"],
	["HELP_TIME", "[ / ]   ·   T", "—"],
	["HELP_HUD", "H", "LB"],
	["HELP_RESCAN", "R", "—"],
	["HELP_CHAT", "Enter", "—"],
	["HELP_PHONE", "P", "—"],
	["HELP_MEET_MUTE", "M", "—"],
	["HELP_SCREENSHARE", "S  ·  X", "—"],
	["HELP_SCREENSHOT", "F12", "—"],
	["HELP_TURN_SWITCH", "Tab  ·  D", "R3"],
	["HELP_UTURN", "U", "L3"],
	["HELP_FOLLOW", "G", "—"],
	["HELP_VELORETRO", "9", "—"],
	["HELP_MENU_NAV", "↑ ↓ ← →  Enter  Esc", "D-pad / Stick A B"],
]


func build() -> void:
	var v := page(tr("HELP_TITLE") if not Mobile.active else tr("SET_TAB_ABOUT"), 1200)
	var body := scroller(v, 18)
	if not Mobile.active:      # a phone has no keys or buttons to list
		controls(body)
	about(body, self)


## Version, credits and licence, then the notices the law asks for.
static func about(parent: Control, screen: MenuScreen = null) -> void:
	credits(parent, screen)
	LegalNotices.add_to(parent)


static func credits(parent: Control, screen: MenuScreen = null) -> void:
	var c := Ui.card(parent)
	c.add_child(Ui.label(AppVersion.label(), 18))
	c.add_child(Ui.caption(TranslationServer.translate("HELP_CREDITS")))
	c.add_child(Ui.wrapped(TranslationServer.translate("HELP_CREDITS_TEXT"), 16))
	c.add_child(Ui.caption(TranslationServer.translate("HELP_LICENSE")))
	c.add_child(Ui.wrapped(TranslationServer.translate("HELP_LICENSE_TEXT"), 16))
	if screen != null:
		var b := Ui.button(TranslationServer.translate("LICENSES_OPEN"), 260, 18)
		b.pressed.connect(func() -> void: screen.menu.open(LicensesScreen.new()))
		c.add_child(b)


## Every action with its keys and gamepad buttons, drawn as key caps.
static func controls(parent: Control) -> void:
	var c := Ui.card(parent, 28, 0.8, 4)
	var head := Ui.hbox(24)
	for d: Array in [["", 0], ["HELP_KEYBOARD", 360], ["HELP_GAMEPAD", 320]]:
		var l := Ui.caption(TranslationServer.translate(d[0]) if d[0] != "" else "")
		l.custom_minimum_size = Vector2(d[1], 0)
		if d[1] == 0:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(l)
	c.add_child(head)
	for r: Array in ROWS:
		c.add_child(Ui.hsep(0.06))
		var row := Ui.hbox(24)
		row.custom_minimum_size = Vector2(0, 40)
		var a := Ui.label(TranslationServer.translate(r[0]), 18)
		a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(a)
		row.add_child(_caps(r[1], 360))
		row.add_child(_caps(r[2], 320))
		c.add_child(row)


## "← / →  ·  , / ." as key caps with the separators between them.
static func _caps(text: String, width: float) -> HBoxContainer:
	var row := Ui.hbox(8)
	row.custom_minimum_size = Vector2(width, 0)
	for word: String in text.split(" ", false):
		if word in ["/", "·", "—"]:
			row.add_child(Ui.label(word, 17, Ui.MUTED))
			continue
		var p := PanelContainer.new()
		var sb := Ui.box(Color(1, 1, 1, 0.1), 7, 1, Color(1, 1, 1, 0.14))
		sb.border_width_bottom = 3
		sb.content_margin_left = 10
		sb.content_margin_right = 10
		sb.content_margin_top = 2
		sb.content_margin_bottom = 2
		p.add_theme_stylebox_override("panel", sb)
		p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		p.add_child(Ui.label(word.replace("_", " "), 16))
		row.add_child(p)
	return row
