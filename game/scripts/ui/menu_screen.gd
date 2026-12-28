# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name MenuScreen
extends Control
## Base for menu screens: built in build(), focus on first_focus(), refreshed
## when they come back to the top of the stack.

const WIDTH := 1740.0          # widest a page gets (21:9 screens keep it centred)
const FROST := preload("res://shaders/ui_frost.gdshader")

var game: Node
var menu: MenuLayer
var nav := ""                  # the page's tab in the navigation bar; "" = no bar
var overlay := false           # drawn over the screen below, which stays visible
var sharp_backdrop := false
var came_from: Control         # overlay: takes the focus back when it closes


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	build()


func build() -> void:
	pass


func refresh() -> void:
	pass


func first_focus() -> Control:
	return _find_focusable(self)


## Whether a page can open with `c` selected. On a phone a text field would pull up the
## keyboard before anyone asked for it.
func can_start_on(c: Control) -> bool:
	return c.is_visible_in_tree() and not (Mobile.active and (c is LineEdit or c is TextEdit))


func can_go_back() -> bool:
	return true


func on_back() -> void:
	pass


## Esc on a screen that cannot be left.
func on_cancel() -> void:
	pass


func close() -> void:
	on_back()
	menu.back()


func _find_focusable(n: Node) -> Control:
	for c in n.get_children():
		if c is Control and (c as Control).focus_mode == Control.FOCUS_ALL and can_start_on(c) and not (c is BaseButton and (c as BaseButton).disabled):
			return c
		var f := _find_focusable(c)
		if f:
			return f
	return null


## The paused ride behind, blurred and darkened.
func frost(alpha := 0.62) -> void:
	var m := ShaderMaterial.new()
	m.shader = FROST
	m.set_shader_parameter("ink", Color(Ui.INK, alpha))
	var r := ColorRect.new()
	r.material = m
	r.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bleed(r)
	add_child(r)


## A phone's menus keep clear of the camera cut-out; what dims the ride behind
## them does not. (Past the screen's edge nothing is drawn.)
func _bleed(r: Control) -> void:
	if Mobile.active:
		r.offset_left = -240.0
		r.offset_right = 240.0


## Units across the screen (the menus' own, on a phone).
func view_width() -> float:
	var root := get_parent_control()
	return root.size.x if root != null and root.size.x > 0.0 else get_viewport_rect().size.x


func view_height() -> float:
	var root := get_parent_control()
	return root.size.y if root != null and root.size.y > 0.0 else get_viewport_rect().size.y


## The room of a full page: below the navigation bar, or during a ride under a
## header with the title and Back. Returns a column filling it.
func page(title: String, width := WIDTH) -> VBoxContainer:
	var riding: bool = game.is_riding()
	if riding:
		frost()
	if Mobile.active:
		width = minf(width, view_width() - 24.0)
	var v := Ui.vbox(14 if Mobile.active else 22)
	v.anchor_left = 0.5
	v.anchor_right = 0.5
	v.anchor_bottom = 1.0
	v.offset_left = -width * 0.5
	v.offset_right = width * 0.5
	v.offset_top = 40.0 if riding else NavBar.height() + (10.0 if Mobile.active else 34.0)
	if Mobile.active and (riding or nav == ""):      # no bar above: a phone needs the height
		v.offset_top = 14.0
	v.offset_bottom = -12.0 if Mobile.active else -40.0
	add_child(v)
	if riding or nav == "":
		header(title, v)
	elif title != "" and not Mobile.active:      # on a phone the bar above already names the page
		v.add_child(Ui.title(title, 38))
	return v


## Title row with a back button.
func header(text: String, parent: Control) -> HBoxContainer:
	var row := Ui.hbox(20)
	var b := Ui.icon_button("back", tr("UI_BACK"), 50)
	b.pressed.connect(close)
	row.add_child(b)
	var t := Ui.title(text, 38)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(t)
	parent.add_child(row)
	return row


## A centred card over everything else; returns its content column. On a phone
## a card taller than the screen scrolls, unless `scrolls` is off.
func dialog(width: float, dim := 0.55, scrolls := true) -> VBoxContainer:
	var shade := ColorRect.new()
	shade.color = Color(Ui.INK, dim)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bleed(shade)
	add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var v := Ui.card(center, 20 if Mobile.active else 36, 0.96, 14 if Mobile.active else 20)
	v.custom_minimum_size = Vector2(minf(width, view_width() - 80.0) if Mobile.active else width, 0)
	if not (Mobile.active and scrolls):
		return v
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# A sheet opens at its top, not at the button that gets the focus. From then on
	# it follows the focus, for a gamepad.
	scroll.ready.connect(func() -> void:
		scroll.create_tween().tween_callback(scroll.set_follow_focus.bind(true)).set_delay(0.3))
	v.add_child(scroll)      # after that: it is ready at once if the page is on the screen
	var pad := MarginContainer.new()      # room for focus rings, which the scrolling would cut
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side: String in ["left", "top", "right", "bottom"]:
		pad.add_theme_constant_override("margin_" + side, 6)
	scroll.add_child(pad)
	var content := Ui.vbox(14)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.custom_minimum_size = v.custom_minimum_size - Vector2(12, 0)
	pad.add_child(content)
	var fit := func() -> void:
		var room := view_height() - 56.0
		for c: Control in v.get_children():
			if c != scroll:       # a footer() below
				room -= c.get_combined_minimum_size().y + 14.0
		scroll.custom_minimum_size.y = minf(pad.get_combined_minimum_size().y, room)
	content.minimum_size_changed.connect(fit, CONNECT_DEFERRED)
	v.child_entered_tree.connect(func(_c: Node) -> void: fit.call_deferred())
	return content


## Where a sheet's buttons go: on a phone below the part that scrolls.
static func footer(content: VBoxContainer) -> Container:
	return (content.get_parent().get_parent().get_parent() if Mobile.active else content) as Container


## A scrolling column that fills what is left of its parent.
static func scroller(parent: Control, separation := 14) -> VBoxContainer:
	var s := ScrollContainer.new()
	s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	s.size_flags_vertical = Control.SIZE_EXPAND_FILL
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.follow_focus = true
	var out := MarginContainer.new()    # so that the content lines up with what is around it
	out.size_flags_vertical = Control.SIZE_EXPAND_FILL
	out.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	out.add_theme_constant_override("margin_left", -8)
	out.add_theme_constant_override("margin_top", -8)
	out.add_child(s)
	parent.add_child(out)
	var m := MarginContainer.new()      # room for focus rings and the scroll bar
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.size_flags_vertical = Control.SIZE_EXPAND_FILL
	m.add_theme_constant_override("margin_left", 8)
	m.add_theme_constant_override("margin_right", 18)
	m.add_theme_constant_override("margin_top", 8)
	m.add_theme_constant_override("margin_bottom", 8)
	s.add_child(m)
	var v := Ui.vbox(separation)
	m.add_child(v)
	return v
