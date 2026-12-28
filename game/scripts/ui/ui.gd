# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Ui
extends RefCounted
## Shared look for every screen: ink-blue glass, amber accent, one typeface in
## several weights, and focus rings that work with keyboard, gamepad and shifters.
## Small builders for labels, buttons, cards and setting rows.

const ACCENT := Color(1.0, 0.71, 0.33)
const ACCENT_DARK := Color(0.85, 0.52, 0.2)
const INK := Color(0.04, 0.047, 0.075)            # behind everything
const ON_ACCENT := Color(0.13, 0.08, 0.02)        # text on amber
const TEXT := Color(0.96, 0.95, 0.93)
const SOFT := Color(0.96, 0.95, 0.93, 0.82)
const MUTED := Color(0.9, 0.92, 0.97, 0.62)
const PANEL := Color(0.066, 0.076, 0.115, 0.86)
const LINE := Color(1, 1, 1, 0.09)
const OVER_ROAD := 0.8       # how dense the ride display's cards are: text has to be read over snow
const GOOD := Color(0.45, 0.85, 0.5)
const BAD := Color(1.0, 0.45, 0.4)
# Ride palette: warm gold for you, coral climbs, jade sprints, lilac partner, silver ghost.
const CLIMB := Color(1.0, 0.56, 0.45)
const SPRINT := Color(0.47, 0.86, 0.75)
const PARTNER := Color(0.79, 0.72, 1.0)
const GHOST := Color(0.86, 0.9, 0.95)

const ICONS := "res://assets/ui/%s.svg"
const ROW_LABEL := 300.0      # setting rows: least width of the name
const ROW_CONTROL := 340.0    # and the width of what it sets

static var _theme: Theme
static var _base: SystemFont
static var _fonts := {}       # weight -> FontVariation


# --- Type and icons ---------------------------------------------------------------

## The interface typeface in a weight from 300 (light) to 700 (bold): Bahnschrift,
## which every Windows 10 and 11 has, or the closest installed relative.
static func font(weight := 400) -> Font:
	if _base == null:
		_base = SystemFont.new()
		_base.font_names = PackedStringArray(["Bahnschrift", "DIN Alternate", "Barlow", "Segoe UI", "Noto Sans", "sans-serif"])
		_base.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO
	if not _fonts.has(weight):
		var v := FontVariation.new()
		v.base_font = _base
		if _base.get_supported_variation_list().is_empty():   # no variable font: embolden
			v.variation_embolden = clampf((weight - 400) / 400.0, 0.0, 0.8)
		else:
			var tag := TextServerManager.get_primary_interface().name_to_tag("wght")
			v.variation_opentype = {tag: weight}
		_fonts[weight] = v
	return _fonts[weight]


static func bold() -> Font:
	return font(650)


static func tex(icon_name: String) -> Texture2D:
	return load(ICONS % icon_name)


static func icon(icon_name: String, size := 22.0, col := TEXT) -> TextureRect:
	var r := TextureRect.new()
	r.texture = tex(icon_name)
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	r.custom_minimum_size = Vector2(size, size)
	r.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.self_modulate = col
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


static func label(text: String, size := 19, col := TEXT, align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.horizontal_alignment = align
	return l


static func title(text: String, size := 34) -> Label:
	var l := label(text, size, Color.WHITE)
	l.add_theme_font_override("font", bold())
	return l


## Small heading over a value or a group.
static func caption(text: String) -> Label:
	var l := label(text, 16, MUTED)
	l.add_theme_font_override("font", font(500))
	return l


## Text that wraps inside its container instead of pushing it wider.
static func wrapped(text: String, size := 17, col := MUTED) -> Label:
	var l := label(text, size, col)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


# --- Theme ------------------------------------------------------------------------

static func theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font = font(400)
	t.default_font_size = 19
	t.set_color("font_color", "Label", TEXT)
	t.set_color("font_shadow_color", "Label", Color(0, 0, 0, 0.35))
	t.set_constant("shadow_offset_x", "Label", 0)
	t.set_constant("shadow_offset_y", "Label", 1)
	t.set_constant("line_spacing", "Label", 2)
	for cls: String in ["Button", "CheckButton", "CheckBox"]:
		t.set_stylebox("normal", cls, box(Color(1, 1, 1, 0.075), 12, 1, Color(1, 1, 1, 0.08)))
		t.set_stylebox("hover", cls, box(Color(1, 1, 1, 0.14), 12, 1, Color(1, 1, 1, 0.16)))
		t.set_stylebox("pressed", cls, box(Color(ACCENT, 0.24), 12, 1, Color(ACCENT, 0.6)))
		t.set_stylebox("hover_pressed", cls, box(Color(ACCENT, 0.32), 12, 1, Color(ACCENT, 0.7)))
		t.set_stylebox("focus", cls, focus_ring(12))
		t.set_stylebox("disabled", cls, box(Color(1, 1, 1, 0.03), 12, 1, Color(1, 1, 1, 0.04)))
		t.set_color("font_color", cls, TEXT)
		for s: String in ["font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
			t.set_color(s, cls, Color.WHITE)
		t.set_color("font_disabled_color", cls, Color(1, 1, 1, 0.32))
		t.set_color("icon_normal_color", cls, SOFT)
		t.set_color("icon_disabled_color", cls, Color(1, 1, 1, 0.28))
		t.set_constant("h_separation", cls, 12)
		t.set_constant("icon_max_width", cls, 22)
		t.set_font("font", cls, font(500))
	for s: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var none := box(Color.TRANSPARENT, 14, 0)
		none.set_content_margin_all(2)
		t.set_stylebox(s, "CheckButton", none)
	t.set_constant("icon_max_width", "CheckButton", 0)
	t.set_icon("checked", "CheckButton", _switch(true))
	t.set_icon("unchecked", "CheckButton", _switch(false))
	t.set_icon("checked_disabled", "CheckButton", _switch(true, 0.4))
	t.set_icon("unchecked_disabled", "CheckButton", _switch(false, 0.4))
	# Sliders: thin track, amber fill, white knob.
	var track := box(Color(1, 1, 1, 0.16), 3, 0)
	var fill := box(ACCENT, 3, 0)
	for sb: StyleBoxFlat in [track, fill]:
		sb.content_margin_top = 3
		sb.content_margin_bottom = 3
	t.set_stylebox("slider", "HSlider", track)
	t.set_stylebox("grabber_area", "HSlider", fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", fill)
	t.set_icon("grabber", "HSlider", _circle(20, Color.WHITE))
	t.set_icon("grabber_highlight", "HSlider", _circle(24, Color.WHITE))
	t.set_icon("grabber_disabled", "HSlider", _circle(20, Color(1, 1, 1, 0.4)))
	t.set_stylebox("focus", "HSlider", focus_ring(8))
	t.set_stylebox("panel", "PanelContainer", panel_box())
	for sb_name: String in ["scroll", "scroll_focus"]:
		var rail := box(Color(1, 1, 1, 0.04), 3, 0)
		rail.set_content_margin_all(3)
		t.set_stylebox(sb_name, "VScrollBar", rail)
	for d: Array in [["grabber", Color(1, 1, 1, 0.22)], ["grabber_highlight", Color(1, 1, 1, 0.4)], ["grabber_pressed", ACCENT]]:
		var g := box(d[1], 3, 0)
		g.set_content_margin_all(3)
		t.set_stylebox(d[0], "VScrollBar", g)
	t.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	t.set_stylebox("focus", "ScrollContainer", StyleBoxEmpty.new())
	t.set_stylebox("normal", "LineEdit", box(Color(1, 1, 1, 0.075), 12, 1, Color(1, 1, 1, 0.12)))
	t.set_stylebox("focus", "LineEdit", focus_ring(12))
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_color("font_placeholder_color", "LineEdit", Color(1, 1, 1, 0.35))
	t.set_color("caret_color", "LineEdit", ACCENT)
	t.set_color("selection_color", "LineEdit", Color(ACCENT, 0.35))
	t.set_stylebox("panel", "TooltipPanel", box(Color(0.09, 0.1, 0.15, 0.98), 8, 1, LINE))
	t.set_color("font_color", "TooltipLabel", TEXT)
	t.set_font("font", "TooltipLabel", font(400))
	t.set_font_size("font_size", "TooltipLabel", 16)
	_theme = t
	return t


static func box(bg: Color, radius: int, border := 0, border_col := Color.TRANSPARENT) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(radius)
	s.set_border_width_all(border)
	s.border_color = border_col
	s.content_margin_left = 18
	s.content_margin_right = 18
	s.content_margin_top = 10
	s.content_margin_bottom = 10
	s.anti_aliasing = true
	return s


## The ring around whatever has the focus, a little outside its edge.
static func focus_ring(radius: int, col := ACCENT) -> StyleBoxFlat:
	var s := box(Color.TRANSPARENT, radius + 4, 2, col)
	s.draw_center = false
	s.set_expand_margin_all(4)
	return s


static func panel_box(alpha := 0.86, radius := 18, margin := 28) -> StyleBoxFlat:
	var s := box(Color(PANEL, alpha), radius, 1, LINE)
	s.set_content_margin_all(margin)
	s.shadow_color = Color(0, 0, 0, 0.22)
	s.shadow_size = 14
	return s


## The background of everything that lies over the ride's picture.
static func ride_box(margin := 12) -> StyleBoxFlat:
	var s := box(Color(INK, OVER_ROAD), 14, 1, Color(1, 1, 1, 0.1))
	s.set_content_margin_all(margin)
	return s


## Text over the ride's picture, with a small shadow.
static func ride_label(size: int, col := SOFT) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.5))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func _circle(size: int, col: Color) -> ImageTexture:
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var c := (size - 1) * 0.5
	for y in size:
		for x in size:
			var d := Vector2(x - c, y - c).length()
			img.set_pixel(x, y, Color(col, col.a * clampf(c - d + 0.5, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


## The two states of a toggle switch, 54 x 30.
static func _switch(on: bool, alpha := 1.0) -> ImageTexture:
	var w := 54
	var h := 30
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var track := ACCENT if on else Color(1, 1, 1, 0.2)
	var knob := Vector2(w - 15 if on else 15, 15)
	for y in h:
		for x in w:
			var p := Vector2(x + 0.5, y + 0.5)
			var d := p.distance_to(Vector2(clampf(p.x, 15.0, w - 15.0), 15.0)) - 14.5
			var c := Color(track, track.a * clampf(0.5 - d, 0.0, 1.0))
			c = c.blend(Color(ON_ACCENT if on else Color.WHITE, clampf(10.5 - p.distance_to(knob), 0.0, 1.0)))
			img.set_pixel(x, y, Color(c, c.a * alpha))
	return ImageTexture.create_from_image(img)


# --- Pieces -----------------------------------------------------------------------

static func button(text: String, min_w := 220.0, size := 19, primary := false, icon_name := "") -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(min_w, 52)
	b.add_theme_font_size_override("font_size", size)
	if icon_name != "":
		b.icon = tex(icon_name)
		b.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	if primary:
		b.add_theme_stylebox_override("normal", box(ACCENT, 12))
		b.add_theme_stylebox_override("hover", box(ACCENT.lightened(0.25), 12))
		b.add_theme_stylebox_override("pressed", box(ACCENT_DARK, 12))
		b.add_theme_stylebox_override("focus", focus_ring(12, Color.WHITE))
		b.add_theme_font_override("font", bold())
		for s: String in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color"]:
			b.add_theme_color_override(s, ON_ACCENT)
		for s: String in ["icon_normal_color", "icon_hover_color", "icon_focus_color", "icon_pressed_color"]:
			b.add_theme_color_override(s, ON_ACCENT)
	Sfx.wire(b)
	return b


## A button that stands out next to the primary one: outlined and tinted.
static func accent_button(text: String, min_w := 220.0, size := 19, icon_name := "") -> Button:
	var b := button(text, min_w, size, false, icon_name)
	b.add_theme_stylebox_override("normal", box(Color(ACCENT, 0.2), 12, 2, ACCENT))
	b.add_theme_stylebox_override("hover", box(Color(ACCENT, 0.4), 12, 2, ACCENT.lightened(0.25)))
	b.add_theme_stylebox_override("pressed", box(Color(ACCENT, 0.55), 12, 2, ACCENT))
	b.add_theme_stylebox_override("focus", focus_ring(12, Color.WHITE))
	b.add_theme_font_override("font", bold())
	return b


## A square button with only a symbol; `hint` says what it does.
static func icon_button(icon_name: String, hint: String, size := 46.0) -> Button:
	var b := button("", size, 19, false, icon_name)
	b.custom_minimum_size = Vector2(size, size)
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.tooltip_text = hint
	for s: String in ["normal", "hover", "pressed"]:
		var sb: StyleBoxFlat = theme().get_stylebox(s, "Button").duplicate()
		sb.set_content_margin_all(8)
		b.add_theme_stylebox_override(s, sb)
	return b


## A pill that stays pressed: filters and tabs.
static func chip(text: String, icon_name := "", size := 17) -> Button:
	var b := button(text, 0, size, false, icon_name)
	b.toggle_mode = true
	b.custom_minimum_size = Vector2(0, 40)
	b.add_theme_constant_override("icon_max_width", 19)
	b.add_theme_constant_override("h_separation", 8)
	var styles := {normal = box(Color.TRANSPARENT, 20), hover = box(Color(1, 1, 1, 0.1), 20),
		pressed = box(ACCENT, 20), hover_pressed = box(ACCENT.lightened(0.2), 20), focus = focus_ring(20)}
	for s: String in styles:
		(styles[s] as StyleBoxFlat).content_margin_left = 16
		(styles[s] as StyleBoxFlat).content_margin_right = 16
		(styles[s] as StyleBoxFlat).content_margin_top = 6
		(styles[s] as StyleBoxFlat).content_margin_bottom = 6
		b.add_theme_stylebox_override(s, styles[s])
	b.add_theme_color_override("font_color", SOFT)
	for s: String in ["font_pressed_color", "font_hover_pressed_color", "icon_pressed_color", "icon_hover_pressed_color"]:
		b.add_theme_color_override(s, ON_ACCENT)
	return b


## A row of chips of which one is chosen: [[text, icon], ...].
static func segments(items: Array, index: int, on_change: Callable) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := box(Color(1, 1, 1, 0.06), 24, 1, Color(1, 1, 1, 0.06))
	sb.set_content_margin_all(4)
	p.add_theme_stylebox_override("panel", sb)
	p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	p.add_child(row)
	var group := ButtonGroup.new()
	for i in items.size():
		var b := chip(str(items[i][0]), str(items[i][1]) if items[i].size() > 1 else "")
		b.button_group = group
		b.button_pressed = i == index
		b.pressed.connect(func() -> void: on_change.call(i))
		row.add_child(b)
	return p


## Shows another choice of segments() without calling back.
static func show_segment(p: PanelContainer, index: int) -> void:
	for b: Button in p.get_child(0).get_children():
		b.set_pressed_no_signal(b.get_index() == index)


## A glass card; returns its content column (the card is its parent).
static func card(parent: Node, margin := 24, alpha := 0.8, separation := 10) -> VBoxContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", panel_box(alpha, 18, margin))
	parent.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", separation)
	p.add_child(v)
	return v


static func hbox(separation := 16) -> HBoxContainer:
	var b := HBoxContainer.new()
	b.add_theme_constant_override("separation", separation)
	return b


static func vbox(separation := 12) -> VBoxContainer:
	var b := VBoxContainer.new()
	b.add_theme_constant_override("separation", separation)
	return b


static func gap(height := 0.0, width := 0.0) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(width, height)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


## Takes all the room left over in a row or column.
static func spring() -> Control:
	var c := Control.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


static func hsep(alpha := 0.09) -> ColorRect:
	var r := ColorRect.new()
	r.color = Color(1, 1, 1, alpha)
	r.custom_minimum_size = Vector2(0, 1)
	return r


## A round status light.
static func dot(col := MUTED, size := 10.0) -> Panel:
	var p := Panel.new()
	p.add_theme_stylebox_override("panel", box(Color.WHITE, int(size)))
	p.custom_minimum_size = Vector2(size, size)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.self_modulate = col
	return p


static func bar(frac: float, col := ACCENT, height := 8.0) -> ProgressBar:
	var b := ProgressBar.new()
	b.show_percentage = false
	b.max_value = 1.0
	b.step = 0.0
	b.value = clampf(frac, 0.0, 1.0)
	b.custom_minimum_size = Vector2(0, height)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var back := box(Color(1, 1, 1, 0.13), int(height * 0.5))
	var front := box(col, int(height * 0.5))
	for sb: StyleBoxFlat in [back, front]:
		sb.set_content_margin_all(0)
	b.add_theme_stylebox_override("background", back)
	b.add_theme_stylebox_override("fill", front)
	return b


## Value over its caption, for rows and grids of numbers.
static func stat(value: String, caption_text: String, size := 30) -> VBoxContainer:
	var v := vbox(0)
	var l := label(value, size, Color.WHITE)
	l.add_theme_font_override("font", bold())
	v.add_child(l)
	v.add_child(caption(caption_text))
	return v


## A line of small facts with their symbols: [[icon, text], ...].
static func facts(items: Array, size := 17, col := SOFT) -> HBoxContainer:
	var row := hbox(22)
	for it: Array in items:
		var one := hbox(8)
		if str(it[0]) != "":
			one.add_child(icon(it[0], size + 2, Color(col, col.a * 0.85)))
		one.add_child(label(str(it[1]), size, col))
		row.add_child(one)
	return row


# --- Setting rows -----------------------------------------------------------------

## "Name ................ <control>", with an optional explanation under the name.
static func setting(text: String, control: Control, hint := "", label_w := ROW_LABEL) -> HBoxContainer:
	var row := hbox(24)
	var names := vbox(1)
	names.custom_minimum_size = Vector2(label_w, 0)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	names.add_child(label(text, 19))
	if hint != "":
		names.add_child(wrapped(hint, 15))
	row.add_child(names)
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(control)
	return row


## "Name ........ ———●——— 80 %"
static func slider_row(text: String, value: float, lo: float, hi: float, step: float, fmt: Callable, on_change: Callable, hint := "", width := ROW_CONTROL, label_w := ROW_LABEL) -> HBoxContainer:
	var both := hbox(16)
	both.custom_minimum_size = Vector2(width, 44)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = value
	s.custom_minimum_size = Vector2(0, 26)
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.draw.connect(func() -> void:      # the engine draws no ring around a slider
		if s.has_focus(true):
			s.draw_style_box(s.get_theme_stylebox("focus"), Rect2(Vector2.ZERO, s.size)))
	both.add_child(s)
	var v := label(fmt.call(value), 18, ACCENT, HORIZONTAL_ALIGNMENT_RIGHT)
	v.custom_minimum_size = Vector2(96, 0)
	both.add_child(v)
	s.value_changed.connect(func(x: float) -> void:
		v.text = fmt.call(x)
		on_change.call(x))
	Sfx.wire(s)
	var row := setting(text, both, hint, label_w)
	row.set_meta("show", func(x: float) -> void:
		s.set_value_no_signal(x)
		v.text = fmt.call(s.value))
	return row


## The value of a slider's row was changed elsewhere: shows it, without telling anyone.
static func show_slider(row: Control, x: float) -> void:
	(row.get_meta("show") as Callable).call(x)


## "Name ........ ‹ value ›": one of several options (Stepper).
static func option_row(text: String, options: Array, index: int, on_change: Callable, hint := "", width := ROW_CONTROL, label_w := ROW_LABEL) -> HBoxContainer:
	var s := Stepper.new(options, index, width)
	s.changed.connect(on_change)
	return setting(text, s, hint, label_w)


static func toggle_row(text: String, on: bool, on_change: Callable, hint := "", label_w := ROW_LABEL) -> HBoxContainer:
	var c := CheckButton.new()
	c.button_pressed = on
	c.toggled.connect(func(x: bool) -> void: on_change.call(x))
	Sfx.wire(c)
	return setting(text, c, hint, label_w)


static func input_row(text: String, value: String, placeholder: String, on_change: Callable, hint := "", width := ROW_CONTROL, label_w := ROW_LABEL) -> HBoxContainer:
	var e := LineEdit.new()
	e.text = value
	e.placeholder_text = placeholder
	e.custom_minimum_size = Vector2(width, 46)
	e.text_changed.connect(func(t: String) -> void: on_change.call(t))
	return setting(text, e, hint, label_w)


# --- Texts ------------------------------------------------------------------------

static func fmt_duration(sec: float) -> String:
	var s := int(sec)
	if s >= 3600:
		return "%d:%02d:%02d" % [s / 3600, (s / 60) % 60, s % 60]
	return "%d:%02d" % [s / 60, s % 60]


static func fmt_hours(sec: float) -> String:
	var m := int(sec / 60.0)
	return "%d h %02d min" % [m / 60, m % 60] if m >= 60 else "%d min" % m


## "12.4 km" and "240 m" of a route, in the player's units.
static func route_length(r: RouteInfo) -> String:
	return "%s %s" % Settings.distance_text(r.length, 1)


static func route_climb(r: RouteInfo) -> String:
	return "%s %s" % Settings.height_text(r.climb)


const KIND_ICONS := {flat = "flat", rolling = "wave", climb = "climb"}


## Symbol of a route: what makes it what it is.
static func route_icon(r: RouteInfo) -> String:
	if r.is_water():
		return "wave"
	return "mtb" if r.is_mtb() else KIND_ICONS[r.kind()]


## "Whitewater", "Climb", ...: what sort of route it is, in words.
static func route_kind(r: RouteInfo) -> String:
	if r.is_water():
		return TranslationServer.translate("WATER_" + r.water.to_upper())
	return TranslationServer.translate("ROUTE_TRAIL" if r.is_mtb() else "ROUTE_KIND_" + r.kind().to_upper())
