# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideSummaryView
extends VBoxContainer
## End-of-ride summary: headline numbers, best powers, power chart coloured by
## zone (workout targets overlaid) and time in each zone; with a heart-rate strap
## also the heart-rate curve and the time in each heart-rate zone.

var stats: RideStats
var ftp := 200
var hr_limits := PackedInt32Array()     # heart-rate zones (HrZones), empty = unknown
var workout: Workout
var extra := {}     # distance, climbed, compliance, new_ftp ...


func _ready() -> void:
	add_theme_constant_override("separation", 14)
	var s := stats.summary(ftp, hr_limits)
	var row1 := [
		[tr("SUM_TIME"), WorkoutPanel.fmt_time(float(s.seconds)), ""],
		[tr("HUD_DISTANCE")] + Settings.distance_text(float(extra.get("distance", 0.0))),
		[tr("HUD_ELEVATION")] + Settings.height_text(float(extra.get("climbed", 0.0))),
		[tr("SUM_AVG"), str(s.avg), "W"],
		[tr("SUM_WP"), str(s.np), "W"],
		[tr("SUM_INT"), "%.2f" % s.if_, ""],
		[tr("SUM_LOAD"), str(s.tss), ""],
		[tr("SUM_KJ"), str(s.kj), "kJ"],
	]
	add_child(_stat_row(row1, 30))
	var best: Dictionary = s.best
	var row2 := [
		[tr("SUM_MAX"), str(s.max), "W"],
		[tr("SUM_BEST") % "5 s", str(best.get(5, "–")), "W"],
		[tr("SUM_BEST") % "1 min", str(best.get(60, "–")), "W"],
		[tr("SUM_BEST") % "5 min", str(best.get(300, "–")), "W"],
		[tr("SUM_BEST") % "20 min", str(best.get(1200, "–")), "W"],
		[tr("SUM_HR"), ("%d / %d" % [s.avg_hr, s.max_hr]) if s.max_hr > 0 else "–", "bpm"],
		[tr("HUD_CADENCE"), str(s.avg_cad), "rpm"],
	]
	add_child(_stat_row(row2, 22))
	var chart := Control.new()
	chart.custom_minimum_size = Vector2(1000, 170)
	chart.draw.connect(func() -> void: _draw_chart(chart))
	add_child(chart)
	var zones := Control.new()
	zones.custom_minimum_size = Vector2(1000, 74)
	zones.draw.connect(func() -> void: _draw_zones(zones, s.zones, RideStats.ZONE_COLORS))
	add_child(zones)
	if s.max_hr > 0:
		_add_heart_rate(s.hr_zones)
	if Settings.show_power_analogies:
		_add_energy_equivalents()
	var notes: Array[String] = []
	if extra.has("workout") and not (workout and workout.is_ramp_test):
		notes.append(tr("SUM_WORKOUT") % [extra.workout, roundi(float(extra.get("compliance", 1.0)) * 100.0)])
	if extra.has("new_ftp"):
		notes.append(tr("SUM_RAMP") % [extra.best60, extra.new_ftp])
	if not notes.is_empty():
		var n := _label(20, Color(1.0, 0.82, 0.55))
		n.text = "\n".join(notes)
		n.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		add_child(n)


func _add_heart_rate(in_zones: PackedFloat32Array) -> void:
	var block := Ui.vbox(6)
	block.name = "HeartRate"
	block.add_child(Ui.caption(tr("HUD_HR")))
	var curve := Control.new()
	curve.custom_minimum_size = Vector2(1000, 84)
	curve.draw.connect(func() -> void: _draw_hr(curve))
	block.add_child(curve)
	if not hr_limits.is_empty():
		var zones := Control.new()
		zones.name = "Zones"
		zones.custom_minimum_size = Vector2(1000, 56)
		zones.draw.connect(func() -> void: _draw_zones(zones, in_zones, HrZones.COLORS))
		block.add_child(zones)
	add_child(block)


func _add_energy_equivalents() -> void:
	var block := Ui.vbox(5)
	block.add_child(Ui.caption(tr("SUM_ENERGY_EQUIV")))
	var values := Ui.hbox(24)
	values.alignment = BoxContainer.ALIGNMENT_CENTER
	var work_joules := stats.work_joules()
	values.add_child(Ui.label(tr("SUM_TOAST_EQUIV") % PowerAnalogy.completed_toast_slices(work_joules), 18, Ui.ACCENT))
	values.add_child(Ui.label(tr("SUM_CAKE_EQUIV") % PowerAnalogy.cake_pieces(work_joules), 18, Ui.ACCENT))
	block.add_child(values)
	block.add_child(Ui.wrapped(tr("SUM_ENERGY_EQUIV_NOTE"), 14, Ui.MUTED))
	add_child(block)


func _label(size: int, col: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	return l


func _stat_row(items: Array, size: int) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 30)
	for it: Array in items:
		var b := VBoxContainer.new()
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_constant_override("separation", -2)
		var t := _label(15, Ui.MUTED)
		t.text = str(it[0])
		b.add_child(t)
		var v := _label(size, Color.WHITE)
		v.add_theme_font_override("font", Ui.bold())
		v.text = str(it[1]) + ("" if it[2] == "" else " " + str(it[2]))
		b.add_child(v)
		row.add_child(b)
	return row


func _draw_chart(c: Control) -> void:
	var r := Rect2(Vector2.ZERO, c.size)
	c.draw_rect(r, Color(1, 1, 1, 0.05))
	var p := stats.power
	var n := p.size()
	if n < 2:
		return
	var peak := 0.0
	for v in p:
		peak = maxf(peak, v)
	peak = maxf(peak * 1.05, ftp * 1.3)
	var ftp_y := r.end.y - r.size.y * ftp / peak
	c.draw_line(Vector2(0, ftp_y), Vector2(r.end.x, ftp_y), Color(1, 1, 1, 0.3), 1.0)
	c.draw_string(Ui.font(400), Vector2(6, ftp_y - 4), "FTP %d W" % ftp, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.55))
	# One column per pixel: 5 s smoothed power, zone coloured.
	var cols := int(r.size.x)
	for x in cols:
		var i0 := int(float(x) / cols * n)
		var i1 := maxi(i0 + 1, int(float(x + 1) / cols * n))
		var sum := 0.0
		var cnt := 0
		for i in range(maxi(0, i0 - 2), mini(n, i1 + 2)):
			sum += p[i]
			cnt += 1
		var v := sum / maxf(cnt, 1)
		var h := r.size.y * v / peak
		c.draw_line(Vector2(x + 0.5, r.end.y), Vector2(x + 0.5, r.end.y - h), RideStats.zone_color(v, ftp).darkened(0.1), 1.0)
	# What the workout asked for, with a gap where it asked for nothing.
	var prev := Vector2(-1, -1)
	for x in range(0, cols, 2):
		var watts := stats.asked[int(float(x) / cols * n)]
		if watts <= 0.0:
			prev = Vector2(-1, -1)
			continue
		var pt := Vector2(x, clampf(r.end.y - r.size.y * watts / peak, r.position.y, r.end.y))
		if prev.x >= 0.0:
			c.draw_line(prev, pt, Color(1, 1, 1, 0.85), 1.5)
		prev = pt


## The heart rate over the ride, coloured by zone; a gap where the strap was silent.
func _draw_hr(c: Control) -> void:
	var r := Rect2(Vector2.ZERO, c.size)
	c.draw_rect(r, Color(1, 1, 1, 0.05))
	var hr := stats.hr
	var n := hr.size()
	var lo := 999
	var hi := 0
	for v in hr:
		if v > 0:
			lo = mini(lo, v)
			hi = maxi(hi, v)
	if n < 2 or hi == 0:
		return
	var mid := (lo + hi) * 0.5
	var span := maxf(hi - lo + 12.0, 40.0)     # a steady ride stays a calm line
	var y_of := func(bpm: float) -> float: return r.end.y - r.size.y * ((bpm - mid) / span + 0.5)
	var font := Ui.font(400)
	for i in hr_limits.size():
		var y: float = y_of.call(float(hr_limits[i]))
		if y < 14.0 or y > r.end.y - 2.0:
			continue
		c.draw_line(Vector2(0, y), Vector2(r.end.x, y), Color(HrZones.COLORS[i + 1], 0.35), 1.0)
		c.draw_string(font, Vector2(6, y - 3), "Z%d  %d" % [i + 2, hr_limits[i]], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.55))
	var cols := mini(int(r.size.x / 2.0), n)
	var prev := Vector2(-1, -1)
	for x in cols:
		var i0 := int(float(x) / cols * n)
		var i1 := maxi(i0 + 1, int(float(x + 1) / cols * n))
		var sum := 0.0
		var cnt := 0
		for i in range(i0, mini(n, i1)):
			if hr[i] > 0:
				sum += hr[i]
				cnt += 1
		if cnt == 0:
			prev = Vector2(-1, -1)
			continue
		var bpm := sum / cnt
		var pt := Vector2((x + 0.5) * r.size.x / cols, y_of.call(bpm))
		var z := HrZones.zone_of(roundi(bpm), hr_limits)
		if prev.x >= 0.0:
			c.draw_line(prev, pt, HrZones.COLORS[z] if z >= 0 else Color(1, 1, 1, 0.85), 2.0, true)
		prev = pt


func _draw_zones(c: Control, zones: PackedFloat32Array, colors: Array) -> void:
	var total := 0.0
	for z in zones:
		total += z
	if total <= 0.0:
		return
	var w := c.size.x / zones.size()
	var font := Ui.font(400)
	for i in zones.size():
		var share := zones[i] / total
		var x := i * w
		var h := (c.size.y - 30.0) * share
		c.draw_rect(Rect2(x + 6, c.size.y - 18 - h, w - 12, h), colors[i])
		c.draw_string(font, Vector2(x + 6, c.size.y - 2), "Z%d  %s  %d%%" % [i + 1, WorkoutPanel.fmt_time(zones[i]), roundi(share * 100.0)], HORIZONTAL_ALIGNMENT_LEFT, w - 12, 13, Color(1, 1, 1, 0.75))
