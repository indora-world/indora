# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name ProgressScreen
extends MenuScreen
## Level, weekly volume, fitness trend, power curve, records, ride history and
## achievements.

const FATIGUE := Color(0.95, 0.5, 0.62)
const FORM := Color(0.62, 0.72, 1.0)

var start_tab := 0
var _tab := 0
var _tabs: Control
var _body: VBoxContainer
var _hist: RideHistory


func _init() -> void:
	nav = "progress"


func build() -> void:
	_hist = game.history
	_tab = start_tab
	var v := page(tr("HOME_PROGRESS"))
	var head := Ui.hbox(30)
	if v.get_child_count() > 0:      # a phone's page has no title
		v.get_child(0).reparent(head, false)
	head.add_child(Ui.spring())
	_tabs = Ui.segments([[tr("PR_TAB_OVERVIEW"), "chart"], [tr("PR_TAB_POWER"), "bolt"], [tr("PR_TAB_HISTORY"), "clock"], [tr("PR_TAB_ACHIEVEMENTS"), "trophy"]],
		_tab, func(i: int) -> void:
			_tab = i
			_show())
	head.add_child(_tabs)
	v.add_child(head)
	_body = Ui.vbox(0)
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(_body)
	_show()


func first_focus() -> Control:
	return (_tabs.get_child(0) as Control).get_child(_tab)


func _show() -> void:
	for c in _body.get_children():
		_body.remove_child(c)
		c.queue_free()
	match _tab:
		0: _overview()
		1: _power()
		2: _history()
		3: _achievements()


func _card(parent: Control, caption: String) -> VBoxContainer:
	var v := Ui.card(parent, 24, 0.8, 12)
	(v.get_parent() as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(Ui.caption(caption))
	return v


## A friendly note where numbers would be before the first ride.
func _empty(parent: Control, text: String, symbol := "bike") -> void:
	var c := CenterContainer.new()
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(c)
	var v := Ui.vbox(14)
	v.custom_minimum_size = Vector2(440, 0)
	c.add_child(v)
	var i := Ui.icon(symbol, 64, Color(1, 1, 1, 0.3))
	i.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(i)
	var l := Ui.wrapped(text, 19)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(l)


func _overview() -> void:
	var v := Ui.vbox(20)
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(v)
	var top := Ui.hbox(20)
	v.add_child(top)
	# Level and totals.
	var c := _card(top, tr("PR_LEVEL"))
	var lv := Ui.hbox(26)
	var lvl := _hist.level()
	lv.add_child(HomeScreen.level_ring(_hist, 128.0))
	var lvc := Ui.vbox(6)
	lvc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lvc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lvc.add_child(Ui.title(tr("HOME_LEVEL") % lvl, 28))
	lvc.add_child(Ui.label(tr("PR_XP") % [_hist.xp(), RideHistory.xp_for_level(lvl + 1)], 18, Ui.ACCENT))
	lvc.add_child(Ui.wrapped(tr("PR_XP_HOW"), 16))
	lv.add_child(lvc)
	c.add_child(lv)
	c = _card(top, tr("PR_TOTALS"))
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 70)
	grid.add_theme_constant_override("v_separation", 12)
	var dist: Array = Settings.distance_text(_hist.total("distance"), 0)
	var up: Array = Settings.height_text(_hist.total("climbed"))
	grid.add_child(Ui.stat(str(_hist.rides.size()), tr("PR_RIDES")))
	grid.add_child(Ui.stat(Ui.fmt_hours(_hist.total("seconds")), tr("SUM_TIME")))
	grid.add_child(Ui.stat("%s %s" % dist, tr("HUD_DISTANCE")))
	grid.add_child(Ui.stat("%s %s" % up, tr("HUD_ELEVATION")))
	grid.add_child(Ui.stat("%d kJ" % roundi(_hist.total("kj")), tr("SUM_KJ")))
	grid.add_child(Ui.stat(str(_hist.total_laps()), tr("PR_LAPS")))
	c.add_child(grid)
	# Weekly bars and the fitness trend.
	var bottom := Ui.hbox(20)
	bottom.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(bottom)
	c = _card(bottom, tr("PR_WEEKS") % _hist.weekly_goal_min)
	var mins: Array = []
	var labels: Array = []
	for k in range(11, -1, -1):
		mins.append(_hist.week_minutes(k))
		labels.append(tr("PR_NOW") if k == 0 else "-%d" % k)
	var bars := Control.new()
	bars.custom_minimum_size = Vector2(0, 300)
	bars.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bars.draw.connect(func() -> void: Charts.bars(bars, Rect2(Vector2.ZERO, bars.size), mins, labels, Ui.ACCENT, _hist.weekly_goal_min, 11))
	c.add_child(bars)
	c = _card(bottom, tr("PR_TREND"))
	if _hist.rides.is_empty():
		_empty(c, tr("PR_TREND_EMPTY"), "chart")
		return
	var tr_data := _hist.trend(90)
	var fit: Array = tr_data.map(func(e: Array) -> float: return e[0])
	var fat: Array = tr_data.map(func(e: Array) -> float: return e[1])
	var form: Array = tr_data.map(func(e: Array) -> float: return e[2])
	var chart := Control.new()
	chart.custom_minimum_size = Vector2(0, 240)
	chart.size_flags_vertical = Control.SIZE_EXPAND_FILL
	chart.draw.connect(func() -> void: Charts.lines(chart, Rect2(Vector2.ZERO, chart.size),
		[[fit, Ui.SPRINT, 3.0], [fat, FATIGUE, 2.0], [form, FORM, 2.0]],
		[tr("PR_DAYS_AGO") % 90, tr("PR_DAYS_AGO") % 60, tr("PR_DAYS_AGO") % 30, tr("PR_TODAY")]))
	c.add_child(chart)
	var legend := Ui.hbox(28)
	var last: Array = tr_data.back() if not tr_data.is_empty() else [0.0, 0.0, 0.0]
	legend.add_child(_key(Ui.SPRINT, tr("PR_FITNESS") + " %d" % roundi(last[0])))
	legend.add_child(_key(FATIGUE, tr("PR_FATIGUE") + " %d" % roundi(last[1])))
	legend.add_child(_key(FORM, tr("PR_FORM") + " %+d" % roundi(last[2])))
	c.add_child(legend)
	c.add_child(Ui.wrapped(tr("PR_TREND_HOW"), 15))


func _key(col: Color, text: String) -> HBoxContainer:
	var h := Ui.hbox(8)
	h.add_child(Ui.dot(col))
	h.add_child(Ui.label(text, 17, Ui.SOFT))
	return h


func _power() -> void:
	var v := Ui.hbox(20)
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(v)
	var c := _card(v, tr("PR_CURVE"))
	(c.get_parent() as Control).size_flags_stretch_ratio = 1.25
	var all := _hist.power_curve()
	if all.is_empty():
		_empty(c, tr("PR_CURVE_EMPTY"), "bolt")
	else:
		var recent := _hist.power_curve(42)
		var chart := Control.new()
		chart.custom_minimum_size = Vector2(0, 420)
		chart.size_flags_vertical = Control.SIZE_EXPAND_FILL
		chart.draw.connect(func() -> void: Charts.power_curve(chart, Rect2(Vector2.ZERO, chart.size),
			[[all, Ui.ACCENT], [recent, Ui.SPRINT]], RideHistory.CURVE))
		c.add_child(chart)
		var legend := Ui.hbox(28)
		legend.add_child(_key(Ui.ACCENT, tr("PR_ALL_TIME")))
		legend.add_child(_key(Ui.SPRINT, tr("PR_LAST_6W")))
		c.add_child(legend)
	c = _card(v, tr("PR_RECORDS"))
	if _hist.records.is_empty():
		_empty(c, tr("PR_RECORDS_EMPTY"), "trophy")
		return
	var list := scroller(c, 8)
	var w := float(game.profile.weight)
	for d: int in RideHistory.CURVE:
		var r: Variant = _hist.records.get("p%d" % d)
		if r != null:
			list.add_child(_record_row("bolt", tr("SUM_BEST") % Charts.dur_label(d), "%d W · %.2f W/kg" % [roundi(r.value), float(r.value) / w], float(r.date)))
	var lr: Variant = _hist.records.get("longest")
	if lr != null:
		list.add_child(_record_row("clock", tr("PR_LONGEST"), Ui.fmt_duration(lr.value), float(lr.date)))
	for m: String in WorldStyle.IDS:
		for route in RouteCatalog.of(m).routes + RouteCatalog.water(m):
			var lap: Variant = _hist.records.get("lap:" + route.id)
			if lap != null:
				list.add_child(_record_row("lap", tr("PR_LAP_OF") % tr(route.name_key), Ui.fmt_duration(lap.value), float(lap.date)))
			for s: Dictionary in route.segments:
				var sr: Variant = _hist.records.get("seg:" + str(s.id))
				if sr != null:
					list.add_child(_record_row("climb" if s.kind == "climb" else "next", "%s (%s)" % [tr(s.name_key), tr(route.name_key)], Ui.fmt_duration(sr.value), float(sr.date)))


func _record_row(symbol: String, what: String, value: String, date: float) -> HBoxContainer:
	var row := Ui.hbox(14)
	row.add_child(Ui.icon(symbol, 18, Ui.MUTED))
	var a := Ui.label(what, 17)
	a.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	a.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(a)
	row.add_child(Ui.label(value, 17, Ui.ACCENT))
	var d := Ui.label(_date(date), 15, Ui.MUTED, HORIZONTAL_ALIGNMENT_RIGHT)
	d.custom_minimum_size = Vector2(92, 0)
	row.add_child(d)
	return row


static func _date(unix: float) -> String:
	var d := Time.get_datetime_dict_from_unix_time(int(unix + float(Time.get_time_zone_from_system().get("bias", 0)) * 60.0))
	return "%02d.%02d.%d" % [d.day, d.month, d.year]


const COLUMNS := [130, 0, 120, 130, 120, 120, 110]


func _history() -> void:
	var c := Ui.card(_body, 24, 0.8, 6)
	(c.get_parent() as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	if _hist.rides.is_empty():
		_empty(c, tr("PR_NO_RIDES"))
		return
	var head := MarginContainer.new()
	head.add_theme_constant_override("margin_left", 8)
	head.add_theme_constant_override("margin_right", 24)
	head.add_child(_row([tr("PR_DATE"), tr("PR_WHAT"), tr("SUM_TIME"), tr("HUD_DISTANCE"), tr("HUD_ELEVATION"), tr("SUM_AVG"), tr(Mobile.text_key("SUM_LOAD"))], Ui.MUTED, 16))
	c.add_child(head)
	var list := scroller(c, 0)
	for i in range(_hist.rides.size() - 1, -1, -1):
		var r: Dictionary = _hist.rides[i]
		var what := str(r.get("workout", ""))
		var route := tr(Route.name_key_of(str(r.get("route", "lake"))))
		what = route if what == "" else "%s (%s)" % [what, route]
		var dist: Array = Settings.distance_text(float(r.distance), 1)
		var up: Array = Settings.height_text(float(r.climbed))
		list.add_child(Ui.hsep(0.05))
		var row := _row([_date(float(r.date)), what, Ui.fmt_duration(float(r.seconds)), "%s %s" % dist, "%s %s" % up, "%d W" % int(r.avg), str(int(r.load))], Ui.TEXT, 18)
		row.custom_minimum_size = Vector2(0, 42)
		list.add_child(row)


func _row(cells: Array, col: Color, size: int) -> HBoxContainer:
	var row := Ui.hbox(16)
	for i in cells.size():
		var l := Ui.label(str(cells[i]), size, col if i != 0 else Ui.MUTED, HORIZONTAL_ALIGNMENT_LEFT if i < 2 else HORIZONTAL_ALIGNMENT_RIGHT)
		l.custom_minimum_size = Vector2(COLUMNS[i], 0)
		if i == 1:
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(l)
	return row


func _achievements() -> void:
	var got_n := 0
	for id: String in RideHistory.ACHIEVEMENTS:
		got_n += 1 if _hist.achievements.has(id) else 0
	var head := Ui.hbox(18)
	head.add_child(Ui.label(tr("PR_ACH_COUNT") % [got_n, RideHistory.ACHIEVEMENTS.size()], 18, Ui.SOFT))
	var b := Ui.bar(float(got_n) / RideHistory.ACHIEVEMENTS.size())
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(b)
	_body.add_child(head)
	_body.add_child(Ui.gap(8))
	var body := scroller(_body, 0)
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 16)
	body.add_child(grid)
	for id: String in RideHistory.ACHIEVEMENTS:
		var got: bool = _hist.achievements.has(id)
		var p := PanelContainer.new()
		var sb := Ui.panel_box(0.8 if got else 0.5, 16, 18)
		sb.border_color = Color(Ui.ACCENT, 0.7) if got else Ui.LINE
		p.add_theme_stylebox_override("panel", sb)
		p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		p.custom_minimum_size = Vector2(0, 112)
		var row := Ui.hbox(16)
		p.add_child(row)
		row.add_child(Ui.icon("trophy" if got else "star", 34, Ui.ACCENT if got else Color(1, 1, 1, 0.22)))
		var v := Ui.vbox(3)
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(v)
		v.add_child(Ui.wrapped(tr("ACH_" + id.to_upper()), 19, Color.WHITE if got else Color(1, 1, 1, 0.6)))
		v.add_child(Ui.wrapped(tr("ACH_" + id.to_upper() + "_D"), 15, Ui.SOFT if got else Color(1, 1, 1, 0.45)))
		if got:
			v.add_child(Ui.label(_date(float(_hist.achievements[id])), 14, Ui.ACCENT))
		grid.add_child(p)
