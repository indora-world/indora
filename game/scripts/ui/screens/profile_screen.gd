# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name ProfileScreen
extends MenuScreen
## Rider profile with the chosen rider and jersey beside it; with `first_run`
## it is the welcome screen (language and units first) and cannot be skipped.

var _w := 300.0 if Mobile.active else 400.0      # the rows' controls

var first_run := false
var _go: Button
var _wkg: Label
var _form: VBoxContainer
var _rider: RiderPreview
var _figure: Stepper
var _kit: Stepper          # not in the first-run setup
var _weight_lbl: Label
var _hr_threshold: Control
var _hr_hand: VBoxContainer
var _hr_sliders: Array[HSlider] = []
var _hr_zones: HBoxContainer
var _hr_missing: Label


func _init() -> void:
	nav = "profile"


func build() -> void:
	var p: RiderProfile = game.profile
	var v: VBoxContainer
	if first_run:
		nav = ""
		menu.backdrop.show_route(game.chosen_route())
		v = _column(64.0)
		if not Mobile.active:        # a phone has no height to spare for the brand
			v.add_child(Ui.facts([["sun", "Indora"]], 22, Ui.ACCENT))
		v.add_child(Ui.title(tr("SETUP_WELCOME"), 30 if Mobile.active else 44))
		var intro := Ui.wrapped(tr("SETUP_INTRO"), 16 if Mobile.active else 19, Ui.SOFT)
		intro.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		intro.custom_minimum_size = Vector2(minf(1000.0, view_width() - 48.0), 0)
		v.add_child(intro)
	else:
		v = page(tr("HOME_PROFILE"), 1440)
	var cols := Ui.hbox(40)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(cols)
	_form = scroller(cols, 16)
	(_form.get_parent().get_parent().get_parent() as Control).size_flags_stretch_ratio = 1.35
	if first_run:
		var langs := Settings.LANGUAGES
		var units := ["metric", "imperial"]
		_group([
			Ui.option_row(tr("SET_LANGUAGE"), Settings.LANGUAGE_NAMES, maxi(0, langs.find(Settings.supported_lang())), func(i: int) -> void:
				Settings.language = langs[i]
				Settings.apply_language()
				Settings.save_settings()
				game.reload_menus(), "", _w),
			Ui.option_row(tr("SET_UNITS"), [tr("SET_METRIC"), tr("SET_IMPERIAL")], units.find(Settings.units), func(i: int) -> void:
				Settings.units = units[i]
				_weight_lbl.text = "%s %s" % Settings.weight_text(p.weight)
				_show_weight(), "", _w)])
	var name_row := Ui.input_row(tr("PROF_NAME"), p.rider_name, tr("PROF_NAME_HINT"), func(t: String) -> void: p.rider_name = t.strip_edges(), "", _w)
	(name_row.get_child(1) as LineEdit).max_length = 24
	var figure := Ui.option_row(tr("PROF_FIGURE"), RiderProfile.FIGURES.map(func(k: String) -> String: return tr(k)), p.figure, func(i: int) -> void:
		p.figure = i
		_rider.show_profile(p)
		game.apply_kit(), "", _w)
	var kit := Ui.option_row(tr("PROF_KIT"), RiderProfile.KITS.map(func(k: String) -> String: return tr(k)), p.kit, func(i: int) -> void:
		p.kit = i
		p.jersey_color = RiderProfile.kit_color(i)
		_rider.show_profile(p)
		game.apply_kit(), "", _w)
	_figure = figure.get_child(1)
	_kit = kit.get_child(1)
	var customise := Ui.button(tr("RIDER_CUSTOMISE"), _w, 18, false, "user")
	customise.pressed.connect(func() -> void: menu.open(RiderCustomiseScreen.new()))
	var look := [name_row, figure, kit, Ui.setting(tr("PROF_CUSTOMISE"), customise)]
	var weight := Ui.slider_row(tr("PROF_WEIGHT"), p.weight, 35.0, 150.0, 0.5,
		func(x: float) -> String: return "%s %s" % Settings.weight_text(x),
		func(x: float) -> void:
			p.weight = x
			_show_weight(), tr("PROF_WEIGHT_HINT"), _w)
	_weight_lbl = weight.get_child(1).get_child(1)
	var rows := [weight,
		Ui.slider_row(tr("PROF_FTP"), p.ftp, 80.0, 500.0, 5.0,
			func(x: float) -> String: return "%d W" % roundi(x),
			func(x: float) -> void:
				p.ftp = roundi(x)
				_show_weight(), tr("PROF_FTP_HINT"), _w),
		Ui.slider_row(tr("PROF_MAX_HR"), p.max_hr, 0.0, 220.0, 1.0,
			func(x: float) -> String: return tr("PROF_UNKNOWN") if x < 100.0 else "%d bpm" % roundi(x),
			func(x: float) -> void:
				p.max_hr = 0 if x < 100.0 else roundi(x)
				_show_hr_zones(), "", _w)]
	if first_run:
		rows.append(Ui.slider_row(tr("SET_WEEKLY_GOAL"), game.history.weekly_goal_min, 60, 900, 15,
			func(x: float) -> String: return Ui.fmt_hours(x * 60.0),
			func(x: float) -> void: game.history.weekly_goal_min = roundi(x), "", _w))
	if first_run:
		_group(rows)      # first what the speed and every workout depend on
		look.erase(kit)   # one of the choices behind the button below it
		kit.free()
		_kit = null
		_group(look)
	else:
		_group(look)
		_group(rows)
		_hr_group()

	# The rider.
	var side := PanelContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.add_theme_stylebox_override("panel", Ui.panel_box(0.6, 20, 24))
	cols.add_child(side)
	var sv := Ui.vbox(10)
	side.add_child(sv)
	_rider = RiderPreview.new(Vector2(260, 180) if Mobile.active else Vector2(460, 420))
	_rider.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sv.add_child(_rider)
	_rider.show_profile(p)
	_wkg = Ui.title("", 30)
	_wkg.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sv.add_child(_wkg)
	var cap := Ui.caption(tr("PROF_WKG_HINT"))
	cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sv.add_child(cap)
	if first_run:
		_go = Ui.button(tr("SETUP_GO"), 260 if Mobile.active else 360, 23, true, "check")
		_go.custom_minimum_size.y = 62
		_go.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_go.pressed.connect(func() -> void:
			_save()
			game.history.save_history()
			menu.reset(HomeScreen.new()))
		sv.add_child(_go)      # in the card: below it the form would have less room
	_show_weight()


## Like page(), without the navigation bar or a header.
func _column(top: float) -> VBoxContainer:
	var v := Ui.vbox(16)
	v.anchor_left = 0.5
	v.anchor_right = 0.5
	v.anchor_bottom = 1.0
	var half := minf(720.0, view_width() * 0.5 - 16.0) if Mobile.active else 720.0
	v.offset_left = -half
	v.offset_right = half
	v.offset_top = 12.0 if Mobile.active else top
	v.offset_bottom = -12 if Mobile.active else -48
	add_child(v)
	return v


func _group(rows: Array) -> void:
	var c := Ui.card(_form, 26, 0.8, 12)
	for i in rows.size():
		if i > 0:
			c.add_child(Ui.hsep(0.06))
		c.add_child(rows[i])


## Heart-rate zones: what they are based on, the values for it, and the result.
func _hr_group() -> void:
	var p: RiderProfile = game.profile
	var c := Ui.card(_form, 26, 0.8, 12)
	c.add_child(Ui.option_row(tr("PROF_HR_ZONES"), [tr("PROF_HR_BY_MAX"), tr("PROF_HR_BY_THRESHOLD"), tr("PROF_HR_BY_HAND")], p.hr_basis, func(i: int) -> void:
		p.use_hr_basis(i as HrZones.From)
		_show_hr_zones(), "", _w))
	_hr_threshold = Ui.slider_row(tr("PROF_THRESHOLD_HR"), p.threshold_hr, 0.0, 210.0, 1.0,
		func(x: float) -> String: return tr("PROF_UNKNOWN") if x < 90.0 else "%d bpm" % roundi(x),
		func(x: float) -> void:
			p.threshold_hr = 0 if x < 90.0 else roundi(x)
			_show_hr_zones(), tr("PROF_THRESHOLD_HR_HINT"), _w)
	c.add_child(_hr_threshold)
	_hr_hand = Ui.vbox(6)
	c.add_child(_hr_hand)
	_hr_sliders.clear()
	for i in HrZones.COUNT - 1:
		var row := Ui.slider_row(tr("PROF_HR_FROM") % (i + 2), HrZones.lowest(i), HrZones.lowest(i), HrZones.highest(i), 1.0,
			func(x: float) -> String: return "%d bpm" % roundi(x),
			func(x: float) -> void:
				if p.hr_manual.size() > i and p.hr_manual[i] != roundi(x):
					p.hr_manual = HrZones.moved(p.hr_manual, i, roundi(x))
					_show_hr_zones(), "", _w)
		_hr_sliders.append(row.get_child(1).get_child(0) as HSlider)
		_hr_hand.add_child(row)
	c.add_child(Ui.hsep(0.06))
	_hr_zones = Ui.hbox(8)
	for i in HrZones.COUNT:
		var l := Ui.label("", 17, HrZones.COLORS[i])
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_hr_zones.add_child(l)
	c.add_child(_hr_zones)
	_hr_missing = Ui.wrapped("")
	c.add_child(_hr_missing)
	_show_hr_zones()


func _show_hr_zones() -> void:
	if _hr_zones == null:
		return      # the first-run setup asks only for the maximum
	var p: RiderProfile = game.profile
	_hr_threshold.visible = p.hr_basis == HrZones.From.THRESHOLD
	_hr_hand.visible = p.hr_basis == HrZones.From.MANUAL
	var limits := p.hr_limits()
	if p.hr_basis == HrZones.From.MANUAL:
		for i in _hr_sliders.size():
			_hr_sliders[i].value = limits[i]
	_hr_zones.visible = not limits.is_empty()
	_hr_missing.visible = limits.is_empty()
	_hr_missing.text = tr("PROF_HR_NEED_THRESHOLD" if p.hr_basis == HrZones.From.THRESHOLD else "PROF_HR_NEED_MAX")
	if not limits.is_empty():
		for i in HrZones.COUNT:
			(_hr_zones.get_child(i) as Label).text = "Z%d  %s" % [i + 1, HrZones.range_text(i, limits)]


## Back from the customiser, which changes the same rider.
func refresh() -> void:
	var p: RiderProfile = game.profile
	_figure.show_index(p.figure)
	if _kit != null:
		_kit.show_index(p.kit)
	_rider.show_profile(p)


func can_go_back() -> bool:
	return not first_run


func on_cancel() -> void:
	menu.ask_quit()


func on_back() -> void:
	if not first_run:
		_save()


func _save() -> void:
	game.profile.save_profile()
	Settings.save_settings()
	game.apply_profile()


func _show_weight() -> void:
	var p: RiderProfile = game.profile
	if _wkg:
		_wkg.text = "%.2f W/kg" % p.wkg()
	if _rider:
		_rider.show_body(p.weight, float(p.ftp))
