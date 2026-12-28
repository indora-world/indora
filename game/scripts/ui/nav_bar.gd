# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name NavBar
extends PanelContainer
## The bar over every main page: the pages on the left, what is connected on the
## right. Shoulder buttons and Page up / down step through the pages too.

const TABS := [["home", "home", "NAV_HOME"], ["ride", "route", "HOME_RIDE"], ["together", "people", "NAV_TOGETHER"], ["workouts", "bolt", "HOME_WORKOUTS"],
	["progress", "chart", "HOME_PROGRESS"], ["profile", "user", "HOME_PROFILE"], ["devices", "link", "NAV_DEVICES"], ["settings", "gear", "HOME_SETTINGS"]]
const HEIGHT := 76.0

var game: Node
var menu: MenuLayer
var _tabs := {}
var _trainer: HBoxContainer
var _trainer_dot: Panel
var _trainer_lbl: Label


func _init(g: Node, m: MenuLayer) -> void:
	game = g
	menu = m
	set_anchors_preset(Control.PRESET_TOP_WIDE)
	offset_bottom = height()
	var sb := Ui.box(Color(Ui.INK, 0.62), 0)
	sb.border_width_bottom = 1
	sb.border_color = Ui.LINE
	sb.content_margin_left = 16 if Mobile.active else 48
	sb.content_margin_right = 16 if Mobile.active else 40
	sb.content_margin_top = 6 if Mobile.active else 12
	sb.content_margin_bottom = 6 if Mobile.active else 12
	if Mobile.active:       # the shading reaches the edges past a camera cut-out
		sb.expand_margin_left = 240.0
		sb.expand_margin_right = 240.0
	add_theme_stylebox_override("panel", sb)


static func height() -> float:
	return Mobile.touch + 12.0 if Mobile.active else HEIGHT


func _ready() -> void:
	var row := Ui.hbox(4 if Mobile.active else 6)
	add_child(row)
	if not Mobile.active:
		row.add_child(Ui.icon("logo", 48, Color.WHITE))
		row.add_child(Ui.gap(0, 4))
	var logo := Ui.label("Indora", 25, Color.WHITE)
	logo.add_theme_font_override("font", Ui.font(700))
	logo.visible = not Mobile.active
	row.add_child(logo)
	row.add_child(Ui.gap(0, 0 if Mobile.active else 34))
	for t: Array in TABS:
		var b := Ui.chip(tr(t[2]), t[1], 19 if Mobile.active else 18)
		b.custom_minimum_size.y = 46
		if Mobile.active:          # every page by name, its symbol above: nothing moves when one is chosen
			b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
			b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL      # the pages share the bar: wide targets
			b.add_theme_constant_override("icon_max_width", 32)
			b.add_theme_constant_override("h_separation", 2)
			b.clip_text = false
			for s: String in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
				var box := b.get_theme_stylebox(s) as StyleBoxFlat
				box.content_margin_left = 4
				box.content_margin_right = 4
				box.content_margin_top = 3
				box.content_margin_bottom = 3
		b.pressed.connect(func() -> void:
			b.set_pressed_no_signal(menu.current_tab() == t[0])
			menu.go(t[0]))
		row.add_child(b)
		_tabs[t[0]] = b
	if not Mobile.active:
		row.add_child(Ui.spring())
	else:
		row.add_child(Ui.gap(0, 8))
	if not Mobile.active:      # a phone has no room for it: Home and Devices show what is connected
		_trainer = Ui.hbox(10)
		_trainer.mouse_filter = Control.MOUSE_FILTER_STOP
		_trainer.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		_trainer.gui_input.connect(func(e: InputEvent) -> void:
			if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
				menu.go("devices"))
		_trainer_dot = Ui.dot()
		_trainer.add_child(_trainer_dot)
		_trainer_lbl = Ui.label("", 17, Ui.SOFT)
		_trainer.add_child(_trainer_lbl)
		row.add_child(_trainer)
		row.add_child(Ui.gap(0, 14))
	var quit := Ui.icon_button("power", tr("HOME_QUIT"))
	quit.pressed.connect(menu.ask_quit)
	row.add_child(quit)


func show_tab(id: String) -> void:
	for k: String in _tabs:
		(_tabs[k] as Button).set_pressed_no_signal(k == id)


func tab_button(id: String) -> Button:
	return _tabs.get(id)


func _process(_delta: float) -> void:
	if _trainer == null or not is_visible_in_tree() or game.trainer == null:
		return
	var t: TrainerService = game.trainer
	var on := t.is_connected_trainer()
	_trainer_lbl.text = tr("NAV_TRAINER_ON") if on else (tr("NAV_TRAINER_SIM") if t.simulated else tr("NAV_TRAINER_SEARCH") if t.bluetooth_ok else tr("TRAINER_NO_BT"))
	_trainer_dot.self_modulate = Ui.GOOD if on else (Color(1, 1, 1, 0.4) if t.simulated else Ui.ACCENT)
	_trainer.tooltip_text = t.status
