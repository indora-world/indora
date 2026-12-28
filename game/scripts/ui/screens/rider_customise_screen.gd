# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RiderCustomiseScreen
extends MenuScreen
## Rider and bike kit before a ride: jersey, shorts and bidon colours, premade
## patterns, SVG overlays on any of them, bike paint/trim/tyres and the rider's
## skin tone. Changes apply live to the preview and the avatar behind the menus,
## and are saved when it closes.

const GARMENTS: Array[String] = ["jersey", "shorts", "bidon", "helmet"]
const TAB_KEYS: Array[String] = ["CUSTOMISE_TAB_JERSEY", "CUSTOMISE_TAB_SHORTS", "CUSTOMISE_TAB_BIDON", "CUSTOMISE_TAB_HELMET", "CUSTOMISE_TAB_BIKE", "CUSTOMISE_TAB_SKIN"]
const LABEL_W := 210.0
const ROW_W := 430.0
const SWATCH_COLS := 11

var start_tab := 0
var _tab := 0
var _tabs_panel: PanelContainer
var _form: VBoxContainer
var _preview: RiderPreview
var _done: Button
var _error: Label
var _overlay_info: Label
var _overlay_stepper: Stepper
var _overlay_start_index := 0
var _overlay_options_count := 0
var _file_dialog: FileDialog
var _pending_overlay: Array = []      # [garment, stepper, previous index]


func _init() -> void:
	overlay = true


func build() -> void:
	var p: RiderProfile = game.profile
	_tab = clampi(start_tab, 0, TAB_KEYS.size() - 1)
	var v := dialog(1500, 0.55, false)     # it has a scrolling column of its own
	v.custom_minimum_size.y = view_height() - 56.0 if Mobile.active else 760.0
	if not Mobile.active:
		header(tr("CUSTOMISE_TITLE"), v)
	# A phone has one row for back, the tabs, reset and done: the height is for the choices.
	var top := Ui.hbox(14)
	if Mobile.active:
		var b := Ui.icon_button("back", tr("UI_BACK"), 50)
		b.pressed.connect(close)
		top.add_child(b)
		v.add_child(top)
	var cols := Ui.hbox(28)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(cols)

	var left := Ui.vbox(12)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(left)
	if not Mobile.active:
		left.add_child(Ui.wrapped(tr("CUSTOMISE_INTRO"), 16, Ui.SOFT))
	_tabs_panel = Ui.segments(TAB_KEYS.map(func(k: String) -> Array: return [tr(k)]), _tab, _on_tab)
	(top if Mobile.active else left).add_child(_tabs_panel)
	_form = scroller(left, 10)
	_error = Ui.label("", 15, Ui.BAD)
	_error.visible = false
	left.add_child(_error)

	var side := PanelContainer.new()
	side.custom_minimum_size = Vector2(300 if Mobile.active else 480, 0)
	side.add_theme_stylebox_override("panel", Ui.panel_box(0.6, 20, 18))
	cols.add_child(side)
	var sv := Ui.vbox(8)
	side.add_child(sv)
	_preview = RiderPreview.new(Vector2(270, 300) if Mobile.active else Vector2(450, 450))
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sv.add_child(_preview)
	_preview.show_profile(p)
	var cap := Ui.caption(tr("CUSTOMISE_PREVIEW"))
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sv.add_child(cap)

	var foot := top
	if Mobile.active:
		foot.add_child(Ui.spring())
	else:
		foot = Ui.hbox(14)
		foot.alignment = BoxContainer.ALIGNMENT_END
		v.add_child(foot)
	var reset := Ui.button(tr("CUSTOMISE_RESET"), 0 if Mobile.active else 200, 18, false, "swap")
	reset.pressed.connect(_on_reset)
	foot.add_child(reset)
	_done = Ui.button(tr("UI_DONE"), 160 if Mobile.active else 240, 20, true, "check")
	_done.pressed.connect(close)
	foot.add_child(_done)

	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.use_native_dialog = Mobile.active     # Android's own file picker
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.filters = PackedStringArray(["*.svg ; SVG overlay"])
	_file_dialog.title = tr("CUSTOMISE_OVERLAY_PICK")
	_file_dialog.size = Vector2i(900, 620)
	_file_dialog.file_selected.connect(_on_overlay_file)
	_file_dialog.canceled.connect(_on_overlay_cancel)
	add_child(_file_dialog)
	_show_tab()


func first_focus() -> Control:
	return _done


func on_back() -> void:
	(game.profile as RiderProfile).save_profile()


func _on_tab(i: int) -> void:
	_tab = i
	_show_tab()


func _show_tab() -> void:
	for c in _form.get_children():
		_form.remove_child(c)
		c.queue_free()
	_overlay_info = null
	_overlay_stepper = null
	_error.visible = false
	_pending_overlay.clear()
	if _tab == 5:
		_build_skin_tab()
	elif _tab == 4:
		_build_bike_tab()
	else:
		_build_garment_tab(GARMENTS[_tab])


func _palette_colors() -> Array[Color]:
	var palette: Array[Color] = []
	for sw: Dictionary in RiderProfile.COLORS:
		palette.append(sw.color)
	return palette


func _palette_names() -> Array[String]:
	var names: Array[String] = []
	for sw: Dictionary in RiderProfile.COLORS:
		names.append(tr(str(sw.name)))
	return names


func _pattern_names() -> Array[String]:
	var pat_names: Array[String] = []
	for id: String in RiderProfile.PATTERNS:
		pat_names.append(tr(str(RiderProfile.PATTERN_KEYS[id])))
	return pat_names


func _add_overlay_row(card: Control, p: RiderProfile, g: String) -> void:
	var opts: Array[String] = [tr("OVERLAY_NONE")]
	for o: Dictionary in RiderStyle.OVERLAYS:
		opts.append(tr(str(o.key)))
	opts.append(tr("OVERLAY_CUSTOM"))
	_overlay_options_count = opts.size()
	var spec := _get_overlay(p, g)
	_overlay_start_index = _overlay_index(spec, opts.size())
	var row := Ui.option_row(tr("CUSTOMISE_OVERLAY"), opts, _overlay_start_index,
		func(i: int) -> void: _on_overlay_choice(g, i), tr("CUSTOMISE_OVERLAY_HINT"), ROW_W, LABEL_W)
	card.add_child(row)
	_overlay_stepper = row.get_child(1) as Stepper
	_overlay_info = Ui.label(_overlay_summary(spec), 16, Ui.SOFT)
	card.add_child(_overlay_info)


## The colours beside their name; on a phone below it, where they have the width.
func _add_colours(card: Control, text: String, picker: SwatchPicker) -> void:
	if Mobile.active:
		card.add_child(Ui.label(text, 19))
		card.add_child(picker)
	else:
		card.add_child(Ui.setting(text, picker, "", LABEL_W))


func _build_garment_tab(g: String) -> void:
	var p: RiderProfile = game.profile
	_form.add_child(Ui.wrapped(tr("CUSTOMISE_HINT_" + g.to_upper()), 16, Ui.SOFT))
	var card := Ui.card(_form, 22, 0.55, 12)
	var palette := _palette_colors()
	var names := _palette_names()

	var base := SwatchPicker.new(palette, names, _nearest_color(palette, _get_color(p, g)), SWATCH_COLS)
	base.changed.connect(func(i: int) -> void: _on_color(g, false, palette[i]))
	_add_colours(card, tr("CUSTOMISE_BASE"), base)
	card.add_child(Ui.hsep(0.06))

	var accent := SwatchPicker.new(palette, names, _nearest_color(palette, _get_accent(p, g)), SWATCH_COLS)
	accent.changed.connect(func(i: int) -> void: _on_color(g, true, palette[i]))
	_add_colours(card, tr("CUSTOMISE_ACCENT"), accent)
	card.add_child(Ui.hsep(0.06))

	card.add_child(Ui.option_row(tr("CUSTOMISE_PATTERN"), _pattern_names(), RiderProfile.pattern_index(_get_pattern(p, g)),
		func(i: int) -> void: _on_pattern(g, RiderProfile.PATTERNS[i]), tr("CUSTOMISE_PATTERN_HINT"), ROW_W, LABEL_W))
	card.add_child(Ui.hsep(0.06))
	_add_overlay_row(card, p, g)


func _build_bike_tab() -> void:
	var p: RiderProfile = game.profile
	_form.add_child(Ui.wrapped(tr("CUSTOMISE_HINT_BIKE"), 16, Ui.SOFT))
	var card := Ui.card(_form, 22, 0.55, 12)
	var palette := _palette_colors()
	var names := _palette_names()
	var base := SwatchPicker.new(palette, names, _nearest_color(palette, p.bike_frame), SWATCH_COLS)
	base.changed.connect(func(i: int) -> void: _on_color("bike", false, palette[i]))
	_add_colours(card, tr("CUSTOMISE_BASE"), base)
	card.add_child(Ui.hsep(0.06))
	var accent := SwatchPicker.new(palette, names, _nearest_color(palette, p.bike_accent), SWATCH_COLS)
	accent.changed.connect(func(i: int) -> void: _on_color("bike", true, palette[i]))
	_add_colours(card, tr("CUSTOMISE_BIKE_ACCENT"), accent)
	card.add_child(Ui.hsep(0.06))
	card.add_child(Ui.option_row(tr("CUSTOMISE_PATTERN"), _pattern_names(), RiderProfile.pattern_index(p.bike_pattern),
		func(i: int) -> void: _on_pattern("bike", RiderProfile.PATTERNS[i]), tr("CUSTOMISE_BIKE_PATTERN_HINT"), ROW_W, LABEL_W))
	card.add_child(Ui.hsep(0.06))
	_add_overlay_row(card, p, "bike")
	card.add_child(Ui.hsep(0.06))
	var trim := SwatchPicker.new(palette, names, _nearest_color(palette, p.bike_trim), SWATCH_COLS)
	trim.changed.connect(func(i: int) -> void: _on_bike_part_color("trim", palette[i]))
	_add_colours(card, tr("CUSTOMISE_BIKE_TRIM"), trim)
	card.add_child(Ui.hsep(0.06))
	var tyre := SwatchPicker.new(palette, names, _nearest_color(palette, p.bike_tyre), SWATCH_COLS)
	tyre.changed.connect(func(i: int) -> void: _on_bike_part_color("tyre", palette[i]))
	_add_colours(card, tr("CUSTOMISE_BIKE_TYRE"), tyre)


func _build_skin_tab() -> void:
	var p: RiderProfile = game.profile
	_form.add_child(Ui.wrapped(tr("CUSTOMISE_HINT_SKIN"), 16, Ui.SOFT))
	var card := Ui.card(_form, 22, 0.55, 12)
	card.add_child(Ui.option_row(tr("CUSTOMISE_FIGURE"),
		RiderProfile.FIGURES.map(func(k: String) -> String: return tr(k)), p.figure,
		func(i: int) -> void: _on_figure(i), "", ROW_W, LABEL_W))
	card.add_child(Ui.hsep(0.06))
	var colors: Array[Color] = []
	var names: Array[String] = []
	for tone: Dictionary in RiderProfile.SKIN_TONES:
		colors.append(tone.color)
		names.append(tr(str(tone.name)))
	var picker := SwatchPicker.new(colors, names, p.skin, 6)
	picker.changed.connect(func(i: int) -> void: _on_skin(i))
	_add_colours(card, tr("CUSTOMISE_SKIN"), picker)
	card.add_child(Ui.wrapped(tr("CUSTOMISE_SKIN_NOTE"), 15, Ui.MUTED))


func _apply() -> void:
	game.apply_kit()
	_preview.show_profile(game.profile)


func _on_reset() -> void:
	var p: RiderProfile = game.profile
	p.reset_style()
	_apply()
	_show_tab()


func _on_figure(i: int) -> void:
	var p: RiderProfile = game.profile
	p.figure = i
	_apply()


func _on_skin(i: int) -> void:
	var p: RiderProfile = game.profile
	p.skin = i
	_apply()


func _on_color(g: String, accent: bool, col: Color) -> void:
	var p: RiderProfile = game.profile
	match g:
		"jersey":
			if accent:
				p.jersey_accent = col
			else:
				p.jersey_color = col
				p.kit = RiderProfile.nearest_kit(col)
		"shorts":
			if accent:
				p.shorts_accent = col
			else:
				p.shorts_color = col
		"bidon":
			if accent:
				p.bidon_accent = col
			else:
				p.bidon_color = col
		"helmet":
			if accent:
				p.helmet_accent = col
			else:
				p.helmet_color = col
		"bike":
			if accent:
				p.bike_accent = col
			else:
				p.bike_frame = col
	_apply()


func _on_bike_part_color(part: String, col: Color) -> void:
	var p: RiderProfile = game.profile
	match part:
		"trim": p.bike_trim = col
		"tyre": p.bike_tyre = col
	_apply()


func _on_pattern(g: String, id: String) -> void:
	var p: RiderProfile = game.profile
	match g:
		"jersey": p.jersey_pattern = id
		"shorts": p.shorts_pattern = id
		"bidon": p.bidon_pattern = id
		"helmet": p.helmet_pattern = id
		"bike": p.bike_pattern = id
	_apply()


func _on_overlay_choice(g: String, i: int) -> void:
	if i == _overlay_options_count - 1:
		_pending_overlay = [g, _overlay_stepper, _overlay_start_index]
		_file_dialog.popup_centered_ratio(0.72)
		return
	_overlay_start_index = i
	var spec := "" if i == 0 else RiderStyle.preset_spec(str(RiderStyle.OVERLAYS[i - 1].id))
	_set_overlay(g, spec)
	if _overlay_info != null:
		_overlay_info.text = _overlay_summary(spec)
	_error.visible = false
	_apply()


func _on_overlay_file(path: String) -> void:
	if _pending_overlay.is_empty():
		return
	var g := str(_pending_overlay[0])
	var stepper := _pending_overlay[1] as Stepper
	var previous := int(_pending_overlay[2])
	_pending_overlay.clear()
	var tex := RiderStyle.refresh_overlay(path)
	if tex == null:
		if is_instance_valid(stepper):
			stepper.show_index(previous)
		_error.text = tr("CUSTOMISE_OVERLAY_ERROR")
		_error.visible = true
		return
	_set_overlay(g, path)
	_overlay_start_index = _overlay_options_count - 1
	if _overlay_info != null:
		_overlay_info.text = _overlay_summary(path)
	_error.visible = false
	_apply()


func _on_overlay_cancel() -> void:
	if _pending_overlay.is_empty():
		return
	var stepper := _pending_overlay[1] as Stepper
	if is_instance_valid(stepper):
		stepper.show_index(int(_pending_overlay[2]))
	_pending_overlay.clear()


func _get_color(p: RiderProfile, g: String) -> Color:
	match g:
		"jersey": return p.jersey_color
		"shorts": return p.shorts_color
		"helmet": return p.helmet_color
		"bike": return p.bike_frame
	return p.bidon_color


func _get_accent(p: RiderProfile, g: String) -> Color:
	match g:
		"jersey": return p.jersey_accent
		"shorts": return p.shorts_accent
		"helmet": return p.helmet_accent
		"bike": return p.bike_accent
	return p.bidon_accent


func _get_pattern(p: RiderProfile, g: String) -> String:
	match g:
		"jersey": return p.jersey_pattern
		"shorts": return p.shorts_pattern
		"helmet": return p.helmet_pattern
		"bike": return p.bike_pattern
	return p.bidon_pattern


func _get_overlay(p: RiderProfile, g: String) -> String:
	match g:
		"jersey": return p.jersey_overlay
		"shorts": return p.shorts_overlay
		"helmet": return p.helmet_overlay
		"bike": return p.bike_overlay
	return p.bidon_overlay


func _set_overlay(g: String, spec: String) -> void:
	var p: RiderProfile = game.profile
	match g:
		"jersey": p.jersey_overlay = spec
		"shorts": p.shorts_overlay = spec
		"bidon": p.bidon_overlay = spec
		"helmet": p.helmet_overlay = spec
		"bike": p.bike_overlay = spec


func _nearest_color(palette: Array[Color], col: Color) -> int:
	var best := 0
	var best_d := INF
	for i in palette.size():
		var c := palette[i]
		var d := pow(c.r - col.r, 2.0) + pow(c.g - col.g, 2.0) + pow(c.b - col.b, 2.0)
		if d < best_d:
			best_d = d
			best = i
	return best


func _overlay_index(spec: String, count: int) -> int:
	if spec == "":
		return 0
	if spec.begins_with(RiderStyle.PRESET_PREFIX):
		var id := RiderStyle.preset_id(spec)
		for i in RiderStyle.OVERLAYS.size():
			if str(RiderStyle.OVERLAYS[i].id) == id:
				return i + 1
		return 0
	return count - 1


func _overlay_summary(spec: String) -> String:
	if spec == "":
		return tr("CUSTOMISE_OVERLAY_NONE")
	if spec.begins_with(RiderStyle.PRESET_PREFIX):
		var id := RiderStyle.preset_id(spec)
		for o: Dictionary in RiderStyle.OVERLAYS:
			if str(o.id) == id:
				return tr("CUSTOMISE_OVERLAY_ACTIVE") % tr(str(o.key))
		return tr("CUSTOMISE_OVERLAY_NONE")
	if RiderStyle.resolve_overlay_texture(spec) == null:
		return tr("CUSTOMISE_OVERLAY_MISSING")
	return tr("CUSTOMISE_OVERLAY_FILE") % spec.get_file()
