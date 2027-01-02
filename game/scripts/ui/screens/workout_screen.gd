# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name WorkoutScreen
extends MenuScreen
## Workout library (built-in and imported files) and training plans.

const ROW_H := 76.0

var start_tab := 0
var _tab := 0
var _tabs: PanelContainer
var _over_list := false
var _body: VBoxContainer
var _rows: Array[Button] = []
var _detail: VBoxContainer
var _actions: HBoxContainer      # a phone: the buttons below the detail
var _workouts: Array[Workout] = []
var _sel := 0
var _ftp := 200
var _minutes := {}               # workout id -> the length chosen for it on this page
var _name: Label
var _graph: WorkoutChart
var _stats: HBoxContainer
var _steps: RichTextLabel
var _hint: Label
var _first: Control
var _go: Button


func _init() -> void:
	nav = "workouts"


func build() -> void:
	_ftp = game.profile.ftp
	_tab = start_tab
	var v := page(tr("HOME_WORKOUTS"))
	var head: Control = v.get_child(0) if v.get_child_count() > 0 else null
	_tabs = Ui.segments([[tr("WO_TAB_LIBRARY"), "bolt"], [tr("WO_TAB_PLANS"), "chart"]], _tab, show_tab)
	_over_list = head == null       # a phone's bar names the page: the tabs sit over the list, in no row of their own
	if not _over_list:
		if not head is HBoxContainer:        # title and tabs in one line
			v.remove_child(head)
			var row := Ui.hbox(30)
			row.add_child(head)
			v.add_child(row)
			head = row
		head.add_child(Ui.spring())
		head.add_child(_tabs)
	_body = Ui.vbox(0)
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(_body)
	_show()


func first_focus() -> Control:
	return _first


## 0 = library, 1 = training plans.
func show_tab(i: int) -> void:
	_tab = i
	Ui.show_segment(_tabs, i)
	menu.keep_focus(_show)


func _show() -> void:
	if _over_list and _tabs.get_parent() != null:
		_tabs.get_parent().remove_child(_tabs)      # the body's pages are freed, the tabs stay
	for c in _body.get_children():
		_body.remove_child(c)
		c.queue_free()
	_first = null
	_rows.clear()
	if _tab == 0:
		_build_library()
	else:
		_build_plans()


# --- Library ---------------------------------------------------------------------

func _build_library() -> void:
	_workouts = game.workout_library()
	var cols := Ui.hbox(30)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(cols)
	var side: Control = cols
	if _over_list:
		side = Ui.vbox(4)
		cols.add_child(side)
		side.add_child(_tabs)
	var list := scroller(side, 10)
	var column: Control = side if _over_list else list.get_parent().get_parent().get_parent()
	column.custom_minimum_size = Vector2(470 if Mobile.active else 690, 0)
	column.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	for i in _workouts.size():
		var b := _workout_row(i)
		list.add_child(b)
		_rows.append(b)
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_detail = Ui.vbox(10 if Mobile.active else 20)
	p.add_child(_detail)
	_actions = null
	if Mobile.active:       # the detail scrolls by itself; its buttons stay in reach below it
		var right := Ui.vbox(10)
		right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cols.add_child(right)
		var scroll := scroller(right, 0)
		p.size_flags_vertical = Control.SIZE_FILL
		scroll.add_child(p)
		_actions = Ui.hbox(16)
		right.add_child(_actions)
	else:                   # an imported file may say a lot: the card scrolls then, and the page keeps its height
		var room := ScrollContainer.new()
		room.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		room.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		room.follow_focus = true
		room.add_child(p)
		cols.add_child(room)
	_select(clampi(_sel, 0, _workouts.size() - 1))
	_first = _rows[_sel]


func _workout_row(i: int) -> Button:
	var w := _workouts[i]
	var b := Ui.button("", 0, 19)
	b.toggle_mode = true
	b.custom_minimum_size = Vector2(0, ROW_H)
	var row := Ui.hbox(18)
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 20
	row.offset_right = -18
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(row)
	var names := Ui.vbox(0)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	names.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var t := Ui.label(w.name, 20, Color.WHITE)
	t.add_theme_font_override("font", Ui.font(550))
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	names.add_child(t)
	var sub := tr("WO_OPEN_END") if w.is_ramp_test else Ui.fmt_hours(w.total_duration())
	if not w.is_ramp_test:
		sub += "  ·  %s %d" % [tr("SUM_LOAD"), roundi(_estimate_load(w).load)]
	names.add_child(Ui.label(sub, 16, Color(1, 1, 1, 0.66)))
	row.add_child(names)
	if _times_done(w.id) > 0:
		row.add_child(Ui.icon("check", 20, Ui.GOOD))
	var thumb := Control.new()
	thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	thumb.custom_minimum_size = Vector2(130 if Mobile.active else 210, 48)
	thumb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	thumb.draw.connect(func() -> void: WorkoutPanel.draw_profile(thumb, Rect2(Vector2.ZERO, thumb.size), w, _ftp))
	row.add_child(thumb)
	b.focus_entered.connect(_select.bind(i))
	b.pressed.connect(func() -> void:          # chosen: on to the start button
		_select(i)
		_go.grab_focus())
	return b


func _select(i: int) -> void:
	_sel = i
	for k in _rows.size():
		_rows[k].set_pressed_no_signal(k == i)
	for c in _detail.get_children():
		_detail.remove_child(c)
		c.queue_free()
	var w := _workouts[i]
	_name = Ui.title(w.name, 34)
	_detail.add_child(_name)
	_detail.add_child(Ui.wrapped(w.description, 18, Ui.SOFT))
	_graph = WorkoutChart.new(150 if Mobile.active else 250)
	_detail.add_child(_graph)
	_stats = Ui.hbox(22 if Mobile.active else 52)
	_detail.add_child(_stats)
	_detail.add_child(Ui.hsep())
	var control := 330 if Mobile.active else 420
	var label := 160 if Mobile.active else 200
	var span := w.minutes_range()
	if span.x < span.y:
		_detail.add_child(Ui.slider_row(tr("WO_DURATION"), _chosen().total_duration() / 60.0, span.x, span.y, 1,
			func(v: float) -> String: return Ui.fmt_hours(roundf(w.resized(roundi(v)).total_duration() / 60.0) * 60.0),
			func(v: float) -> void:
				_minutes[w.id] = roundi(v)
				_preview(), tr(Mobile.text_key("WO_LENGTH_HINT")) % roundi(w.total_duration() / 60.0), control, label))
	_detail.add_child(Ui.slider_row(tr("WO_YOUR_FTP"), _ftp, 80, 500, 5, func(v: float) -> String: return "%d W" % roundi(v),
		func(v: float) -> void:
			_ftp = roundi(v)
			_preview(), tr("WO_FTP_HINT"), control, label))
	_steps = RichTextLabel.new()      # below the sliders, which must not move while they are dragged
	_steps.bbcode_enabled = true
	_steps.fit_content = true
	_steps.scroll_active = false
	_steps.autowrap_mode = TextServer.AUTOWRAP_WORD
	_steps.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_steps.add_theme_font_size_override("normal_font_size", 18)
	_steps.add_theme_color_override("default_color", Ui.SOFT)
	if w.is_ramp_test:         # a minute for every step, as the graph shows
		_steps.hide()
	else:
		_detail.add_child(Ui.hsep())
	_detail.add_child(_steps)
	_preview()
	var row := _actions if _actions != null else Ui.hbox(16)
	for c in row.get_children():
		row.remove_child(c)
		c.queue_free()
	_go = Ui.button(tr("WO_START") if game.is_riding() else tr("WO_CHOOSE_ROUTE"), 250 if Mobile.active else 340, 21, true, "play" if game.is_riding() else "route")
	_go.custom_minimum_size.y = 58
	_go.pressed.connect(_choose)
	row.add_child(_go)
	var folder := Ui.button(tr(Mobile.text_key("WO_OPEN_FOLDER")), 0, 18, false, "folder")
	folder.custom_minimum_size.y = 58
	if Mobile.active:
		folder.pressed.connect(func() -> void: Mobile.pick_file(_import))
	else:
		folder.pressed.connect(func() -> void:
			DirAccess.make_dir_recursive_absolute(Workout.user_dir())
			OS.shell_open(Workout.user_dir()))
	row.add_child(folder)
	if _actions == null:
		_detail.add_child(row)
	var hint := tr(Mobile.text_key("WO_IMPORT_HINT"))
	_hint = Ui.wrapped(hint % Workout.user_dir() if hint.contains("%s") else hint, 15)
	_detail.add_child(_hint)


## The selected workout in the length chosen for it.
func _chosen() -> Workout:
	var w := _workouts[_sel]
	return w.resized(int(_minutes.get(w.id, 0)))


## Shows what the two sliders make of the selected workout.
func _preview() -> void:
	var w := _chosen()
	_name.text = w.name
	_graph.show_workout(w, _ftp)
	_steps.text = WorkoutChart.in_words(w, _ftp)
	for c in _stats.get_children():
		_stats.remove_child(c)
		c.queue_free()
	_stats.add_child(Ui.stat(tr("WO_OPEN_END") if w.is_ramp_test else Ui.fmt_duration(roundf(w.total_duration())), tr("WO_DURATION")))
	if not w.is_ramp_test:
		var load := _estimate_load(w)
		_stats.add_child(Ui.stat("%d" % roundi(load.load), tr("SUM_LOAD")))
		_stats.add_child(Ui.stat("%.2f" % load.intensity, tr("SUM_INT")))
		_stats.add_child(Ui.stat("%d W" % roundi(w.peak_frac() * _ftp), tr("WO_PEAK")))
	var done := _times_done(w.id)
	if done > 0:
		_stats.add_child(Ui.stat("%d×" % done, tr("WO_DONE_COUNT")))


## A workout file chosen with Android's picker, copied into the app's folder.
func _import(path: String) -> void:
	if Workout.import_file(path, Workout.user_dir(), Mobile.file_name(path)):
		_show()
	elif _hint != null:
		_hint.text = tr("WO_IMPORT_FAILED")
		_hint.add_theme_color_override("font_color", Ui.BAD)


func _choose() -> void:
	var w := _chosen()
	if game.is_riding():
		game.start_workout_now(w, _ftp)
		return
	var setup := RideSetupScreen.new()
	setup.workout = w
	setup.workout_ftp = _ftp
	menu.open(setup)


func _times_done(wid: String) -> int:
	var n := 0
	for r: Dictionary in game.history.rides:
		if str(r.get("workout_id", "")) == wid:
			n += 1
	return n


## Load and intensity of a workout ridden exactly on target.
static func _estimate_load(w: Workout) -> Dictionary:
	var t := 0.0
	var acc4 := 0.0
	var dt := 5.0
	var total := w.total_duration()
	while t < total:
		var st := w.state_at(t)
		var f: float = 0.75 if st.free else float(st.frac)
		acc4 += pow(f, 4.0) * dt
		t += dt
	var intensity := pow(acc4 / maxf(total, 1.0), 0.25)
	return {load = total / 3600.0 * intensity * intensity * 100.0, intensity = intensity}


# --- Plans -----------------------------------------------------------------------

func _build_plans() -> void:
	var plans: Array[Dictionary] = Workout.plans(TranslationServer.get_locale().substr(0, 2), game.profile.figure)
	var lib := {}
	for w in game.workout_library():
		lib[w.id] = w
	var active: Dictionary = game.history.active_plan
	if _over_list:
		_body.add_child(_tabs)
	var list := scroller(_body, 20)
	var mine := {}
	for p: Dictionary in plans:
		if str(active.get("id", "")) == str(p.id):
			mine = p
	var sorted := plans.duplicate()
	if not mine.is_empty():          # the plan being followed first
		sorted.erase(mine)
		sorted.push_front(mine)
	for p: Dictionary in sorted:
		_plan_card(list, p, p == mine, lib)


func _plan_card(list: Control, p: Dictionary, is_active: bool, lib: Dictionary) -> void:
	var v := Ui.card(list, 28, 0.8, 14)
	var top := Ui.hbox(18)
	v.add_child(top)
	var names := Ui.vbox(4)
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(names)
	var head := Ui.hbox(18)
	head.add_child(Ui.title(str(p.name), 27))
	if is_active:
		head.add_child(Ui.facts([["check", tr("PLAN_ACTIVE")]], 17, Ui.GOOD))
	names.add_child(head)
	names.add_child(Ui.wrapped(str(p.description), 17, Ui.SOFT))
	var weeks: Array = p.weeks
	var done: Dictionary = game.history.plan_done(p) if is_active else {}
	var b := Ui.button(tr("PLAN_STOP") if is_active else tr("PLAN_START"), 220, 18, not is_active)
	b.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	b.pressed.connect(func() -> void:
		game.history.set_plan("" if is_active else str(p.id))
		_show()
		if _first:
			_first.grab_focus())
	top.add_child(b)
	if _first == null:
		_first = b
	var total := 0
	for w: Array in weeks:
		total += w.size()
	if is_active:
		v.add_child(Ui.bar(float(done.size()) / maxf(total, 1.0), Ui.GOOD, 8))
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 14)
	v.add_child(grid)
	for wi in weeks.size():
		var cell := PanelContainer.new()
		var sb := Ui.box(Color(1, 1, 1, 0.045), 12)
		sb.set_content_margin_all(14)
		cell.add_theme_stylebox_override("panel", sb)
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(cell)
		var col := Ui.vbox(3)
		cell.add_child(col)
		col.add_child(Ui.label(tr("PLAN_WEEK") % (wi + 1), 16, Ui.ACCENT))
		for k in (weeks[wi] as Array).size():
			var wid: String = weeks[wi][k]
			var wk: Workout = lib.get(wid)
			var is_done := done.has("%d:%d" % [wi, k])
			var line := Ui.hbox(8)
			line.add_child(Ui.icon("check", 16, Ui.GOOD) if is_done else Ui.dot(Color(1, 1, 1, 0.3), 6))
			var l := Ui.label(wk.name if wk else wid, 16, Ui.GOOD if is_done else Ui.SOFT)
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			line.add_child(l)
			if wk and not wk.is_ramp_test:
				line.add_child(Ui.label("%d min" % roundi(wk.total_duration() / 60.0), 15, Ui.MUTED))
			col.add_child(line)
