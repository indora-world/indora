# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name WorkoutChart
extends Control
## A workout as it will be ridden: watts against minutes, with the power and the
## length written into every step that has room for them.

const LEFT := 76.0            # room for the watts
const BELOW := 26.0           # and for the minutes
const WATT_STEPS := [25, 50, 100, 200, 250, 500]
const MINUTE_STEPS := [1, 2, 5, 10, 15, 20, 30, 60]
const MOST_PIECES := 30       # of a long imported file the description names only the first steps
const NBSP := "\u00a0"

var workout: Workout
var ftp := 200


func _init(height := 300.0) -> void:
	custom_minimum_size = Vector2(0, height)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func show_workout(w: Workout, rider_ftp: int) -> void:
	workout = w
	ftp = rider_ftp
	queue_redraw()


func _draw() -> void:
	if workout == null:
		return
	var r := Rect2(LEFT, 0, size.x - LEFT, size.y - BELOW)
	WorkoutPanel.draw_profile(self, r, workout, ftp)
	_draw_watts(r)
	_draw_minutes(r)
	_draw_steps(r)


func _draw_watts(r: Rect2) -> void:
	var top := WorkoutPanel.top_frac(workout) * ftp
	var step: int = WATT_STEPS[-1]
	for s: int in WATT_STEPS:
		if r.size.y * s / top >= 44.0:
			step = s
			break
	var ftp_y := r.end.y - r.size.y * ftp / top
	for w in range(step, ceili(top), step):
		var y := r.end.y - r.size.y * w / top
		if absf(y - ftp_y) > 18.0 and y > 12.0:
			draw_line(Vector2(r.position.x, y), Vector2(r.end.x, y), Color(1, 1, 1, 0.08), 1.0)
			_text(Vector2(0, y + 5), "%d W" % w, LEFT - 12, HORIZONTAL_ALIGNMENT_RIGHT, Ui.MUTED)
	draw_dashed_line(Vector2(r.position.x, ftp_y), Vector2(r.end.x, ftp_y), Color(Ui.ACCENT, 0.9), 1.5, 7.0)
	_text(Vector2(0, ftp_y + 5), "FTP %d" % ftp, LEFT - 12, HORIZONTAL_ALIGNMENT_RIGHT, Ui.ACCENT)


func _draw_minutes(r: Rect2) -> void:
	var total := maxf(workout.total_duration() / 60.0, 0.1)
	var step: int = MINUTE_STEPS[-1]
	for s: int in MINUTE_STEPS:
		if r.size.x * s / total >= 64.0:
			step = s
			break
	var end := "%d min" % roundi(total)
	_text(Vector2(r.end.x - 90, size.y - 4), end, 90, HORIZONTAL_ALIGNMENT_RIGHT, Ui.SOFT)
	for m in range(0, ceili(total), step):
		var x := r.position.x + r.size.x * m / total
		if x < r.end.x - 84.0:
			_text(Vector2(x - 30 if m > 0 else x, size.y - 4), str(m), 60, HORIZONTAL_ALIGNMENT_CENTER if m > 0 else HORIZONTAL_ALIGNMENT_LEFT, Ui.MUTED)


func _draw_steps(r: Rect2) -> void:
	var total := maxf(workout.total_duration(), 1.0)
	var unit := r.size.y / WorkoutPanel.top_frac(workout)
	var at := 0.0
	var before := 0.0      # how high the step before this one ends
	for s in workout.steps:
		var x := r.position.x + r.size.x * at / total
		var wide := r.size.x * float(s.duration) / total
		var starts := unit * (WorkoutPanel.FREE_FRAC if s.kind == "free" else float(s.lo))
		var ends := unit * float(s.hi) if s.kind == "ramp" else starts
		if at > 0.0 and wide > 4.0:
			draw_line(Vector2(x, r.end.y - maxf(before, starts)), Vector2(x, r.end.y), Color(Ui.INK, 0.55), 1.0)
		at += float(s.duration)
		before = ends
		_label(step_power(s, ftp), step_length(float(s.duration)), Vector2(x, r.end.y), wide, minf(starts, ends))


## Power over length at the foot of a step, smaller in a narrow one, left out where there is no room.
func _label(power: String, length: String, foot: Vector2, wide: float, high: float) -> void:
	for font_size: int in [16, 13]:
		if Ui.font(600).get_string_size(power, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x + 8.0 > wide or high < 24.0:
			continue
		var two := high > 46.0 and Ui.font(450).get_string_size(length, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size - 1).x + 8.0 <= wide
		if two:
			_text(foot - Vector2(0, 9), length, wide, HORIZONTAL_ALIGNMENT_CENTER, Color(Ui.INK, 0.85), font_size - 1)
		_text(foot - Vector2(0, 28 if two else 9), power, wide, HORIZONTAL_ALIGNMENT_CENTER, Ui.INK, font_size, 600)
		return


func _text(at: Vector2, text: String, width: float, align: HorizontalAlignment, col: Color, font_size := 15, weight := 450) -> void:
	draw_string(Ui.font(weight), at, text, align, width, font_size, col)


## "180 W", "90–150 W" for a ramp.
static func step_power(s: Dictionary, rider_ftp: int) -> String:
	if s.kind == "free":
		return TranslationServer.translate("WO_FREE")
	var lo := roundi(float(s.lo) * rider_ftp)
	var hi := roundi(float(s.hi) * rider_ftp)
	return "%d–%d W" % [lo, hi] if s.kind == "ramp" and lo != hi else "%d W" % lo


## "10 min", "2:45 min", "40 s".
static func step_length(seconds: float) -> String:
	var s := roundi(seconds)
	if s < 60:
		return "%d s" % s
	return "%d min" % (s / 60) if s % 60 == 0 else "%d:%02d min" % [s / 60, s % 60]


## All steps in words, as BBCode, what repeats only once:
## "8 min 90–150 W · 3 × (10 min 180 W + 4 min 110 W) · 6 min 120–90 W".
static func in_words(w: Workout, rider_ftp: int) -> String:
	var all := _pieces(w.steps, rider_ftp)
	if all.size() > MOST_PIECES:
		all = all.slice(0, MOST_PIECES)
		all.append("…")
	return "  ·  ".join(all)


static func _pieces(steps: Array[Dictionary], rider_ftp: int) -> PackedStringArray:
	var out := PackedStringArray()
	var r := Workout.rounds_in(steps)
	if r.is_empty() or int(r.rounds) < 2:
		for s in steps:
			out.append(_piece(s, rider_ftp))
		return out
	out.append_array(_pieces(steps.slice(0, r.from), rider_ftp))
	out.append("[color=#%s]%d%s×[/color]%s(%s)" % [Color.WHITE.to_html(false), r.rounds, NBSP, NBSP,
		" + ".join(_pieces(steps.slice(r.from, r.from + r.size), rider_ftp))])
	out.append_array(_pieces(steps.slice(r.from + r.size * r.rounds), rider_ftp))
	return out


static func _piece(s: Dictionary, rider_ftp: int) -> String:
	var col := Color(0.85, 0.85, 0.85)
	if s.kind != "free":
		col = RideStats.zone_color(rider_ftp * maxf(float(s.lo), float(s.hi)), rider_ftp)
	var text := "%s [color=#%s]%s[/color]" % [step_length(float(s.duration)), col.to_html(false), step_power(s, rider_ftp)]
	if int(s.get("cadence", 0)) > 0:
		text += " %d rpm" % int(s.cadence)
	return text.replace(" ", NBSP)      # a step is not torn apart at the end of a line
