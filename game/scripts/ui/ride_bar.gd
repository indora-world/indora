# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideBar
extends PanelContainer
## The ride's numbers along the top, in groups by what they are for: the effort
## (power as a 3 s average in its zone's colour, zone or ERG target, average,
## zone bar), the body (cadence, heart rate), the road (speed, grade; on the
## water stroke rate and pace) and, smaller, the ride so far. A phone, and
## "Essentials" in the settings, leave out what is not needed while riding.

const ZONE_TOP := 1.5          # the zone bar ends at this share of FTP ...
const SMOOTH := 30             # samples of power at 10 Hz: 3 s
const EFFORT_WIDTH := 286.0    # fixed: the words beside the power give way to a fourth digit
const GAP := 20                # between a group and the line beside it

## What the numbers stand for: the word under or beside each.
const TITLES := {
	cadence = "HUD_CADENCE", hr = "HUD_HR", speed = "HUD_SPEED", grade = "HUD_GRADE",
	time = "HUD_TIME", distance = "HUD_DISTANCE", climbed = "HUD_CLIMBED", kj = "SUM_KJ",
}

var power := 0.0               # what the bar shows, W
var _values := {}
var _units := {}
var _titles := {}
var _boxes := {}
var _target: Label             # ERG target, or the zone's name
var _avg: Label
var _zones: Control
var _so_far: GridContainer
var _ftp := 200
var _goal := 0                 # ERG target, W; 0 without one
var _afloat := false
var _hr_seen := false          # a strap has sent something in this ride
var _hr_zone := -2
var _p3 := PackedFloat32Array()
var _p3_t := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := Ui.ride_box()
	sb.content_margin_left = 24
	sb.content_margin_right = 24
	add_theme_stylebox_override("panel", sb)
	var row := Ui.hbox(GAP)
	add_child(row)
	row.add_child(_effort())
	_line(row)
	var body := Ui.hbox(14)
	body.add_child(_metric("cadence", 98))
	body.add_child(_metric("hr", 98))
	row.add_child(body)
	_line(row)
	var road := Ui.hbox(14)
	road.add_child(_metric("speed", 132))
	road.add_child(_metric("grade", 92))
	row.add_child(road)
	_line(row)
	_so_far = GridContainer.new()
	_so_far.add_theme_constant_override("h_separation", 24)
	_so_far.add_theme_constant_override("v_separation", 2)
	_so_far.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	for m: Array in [["time", 88], ["climbed", 66], ["distance", 88], ["kj", 66]]:
		_so_far.add_child(_total(m[0], m[1]))
	row.add_child(_so_far)
	_units.hr.text = "bpm"
	_units.grade.text = "%"
	_units.kj.text = "kJ"


## A ride starts: nothing is carried over from the one before.
func reset() -> void:
	_p3.clear()
	_p3_t = 0.0
	_hr_seen = false


static func essentials() -> bool:
	return Mobile.active or Settings.hud_essentials


func set_metrics(m: Dictionary) -> void:
	_smooth(float(m.power), float(m.get("dt", 0.016)))
	_ftp = int(m.get("ftp", 200))
	_show_effort(int(m.get("target", 0)), int(m.get("avg", 0)))
	# On the water: strokes for the cadence, the time for 500 m for the grade.
	var afloat := m.has("stroke_rate")
	if afloat != _afloat:
		_afloat = afloat
		_titles.cadence.text = tr("HUD_STROKE_RATE" if afloat else "HUD_CADENCE")
		_titles.grade.text = tr("HUD_PACE" if afloat else "HUD_GRADE")
	_values.cadence.text = str(roundi(m.stroke_rate if afloat else m.cadence))
	_units.cadence.text = "spm" if afloat else "rpm"
	_show_heart(int(m.hr), int(m.get("hr_zone", -1)))
	_set_value("speed", Settings.speed_text(m.speed))
	if afloat:
		var pace := int(m.pace500)
		_values.grade.text = "%d:%02d" % [pace / 60, pace % 60] if pace > 0 and pace < 600 else "–"
		_units.grade.text = "/500 m"
		_values.grade.add_theme_color_override("font_color", Color.WHITE)
	else:
		_values.grade.text = "%.1f" % m.grade
		_units.grade.text = "%"
		_values.grade.add_theme_color_override("font_color", Color.WHITE.lerp(Charts.grade_color(m.grade), 0.5) if absf(m.grade) >= 2.0 else Color.WHITE)
	var s := int(m.time)
	_values.time.text = "%d:%02d:%02d" % [s / 3600, (s / 60) % 60, s % 60]
	_set_value("distance", Settings.distance_text(m.distance))
	_set_value("climbed", Settings.height_text(m.climbed))
	_values.kj.text = str(int(m.get("kj", 0)))
	var few := essentials()
	_avg.visible = not few
	_so_far.columns = 1 if few else 2
	_boxes.climbed.visible = not few and not afloat
	_boxes.kj.visible = not few and Settings.show_ride_kj


## The mean of the last 3 s: steadier to ride by than the raw value.
func _smooth(watts: float, dt: float) -> void:
	_p3_t += dt
	if _p3_t >= 0.1 or _p3.is_empty():
		_p3_t = 0.0
		_p3.append(watts)
		if _p3.size() > SMOOTH:
			_p3.remove_at(0)
	power = 0.0
	for v in _p3:
		power += v
	power /= _p3.size()


func _show_effort(goal: int, avg: int) -> void:
	var zone := RideStats.zone_of(power, _ftp)
	var col: Color = Color.WHITE.lerp(RideStats.ZONE_COLORS[zone], 0.45) if power > 1.0 else Color.WHITE
	_values.power.text = str(roundi(power))
	_values.power.add_theme_color_override("font_color", col)
	_target.text = tr("HUD_TARGET") % goal if goal > 0 else ("Z%d · %s" % [zone + 1, tr("ZONE_%d" % (zone + 1))] if power > 1.0 else "")
	_target.add_theme_color_override("font_color", Ui.ACCENT if goal > 0 else col)
	_avg.text = "Ø %s W" % (str(avg) if avg > 0 else "–")
	_goal = goal
	_zones.queue_redraw()


## Only for riders who wear a strap: a dash all ride long tells nothing.
func _show_heart(bpm: int, zone: int) -> void:
	_hr_seen = _hr_seen or bpm > 0
	_boxes.hr.visible = _hr_seen
	_values.hr.text = str(bpm) if bpm > 0 else "–"
	if zone == _hr_zone:
		return
	_hr_zone = zone
	_titles.hr.text = tr("HUD_HR") if zone < 0 else tr("HUD_HR_ZONE") % (zone + 1)
	_values.hr.add_theme_color_override("font_color", Color.WHITE if zone < 0 else Color.WHITE.lerp(HrZones.COLORS[zone], 0.45))


func _set_value(key: String, text: Array) -> void:
	_values[key].text = text[0]
	_units[key].text = text[1]


# --- Building it ------------------------------------------------------------------

func _effort() -> Control:
	var box := Ui.vbox(4)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.custom_minimum_size.x = EFFORT_WIDTH
	var top := Ui.hbox(18)
	box.add_child(top)
	top.add_child(_number("power", 56, 88, 21))
	_units.power.text = "W"
	var side := Ui.vbox(0)
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_target = Ui.ride_label(19, Color.WHITE)
	_target.add_theme_font_override("font", Ui.bold())
	_target.clip_text = true
	side.add_child(_target)
	_avg = Ui.ride_label(18, Ui.SOFT)
	side.add_child(_avg)
	top.add_child(side)
	_zones = Control.new()
	_zones.custom_minimum_size.y = 14
	_zones.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_zones.draw.connect(_draw_zones)
	box.add_child(_zones)
	return box


## A large number with its unit, the word for it below.
func _metric(key: String, width: float) -> Control:
	var box := Ui.vbox(-2)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.custom_minimum_size.x = width     # fixed, so nothing jumps as numbers change
	box.add_child(_number(key, 38, 0, 18))
	box.add_child(_title(key))
	_boxes[key] = box
	return box


## A line of the ride so far: the word, then the number.
func _total(key: String, width: float) -> Control:
	var row := Ui.hbox(10)
	var t := _title(key)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(t)
	var n := _number(key, 22, 0, 17)
	n.alignment = BoxContainer.ALIGNMENT_END
	n.custom_minimum_size.x = width
	row.add_child(n)
	_boxes[key] = row
	return row


func _number(key: String, size_: int, least: float, unit_size: int) -> HBoxContainer:
	var line := Ui.hbox(5)
	var v := Ui.ride_label(size_, Color.WHITE)
	v.add_theme_font_override("font", Ui.bold())
	v.custom_minimum_size.x = least
	v.text = "–"
	line.add_child(v)
	var u := Ui.ride_label(unit_size, Ui.SOFT)
	# On the number's base line: labels of two sizes only share their bottom edge.
	var drop := Ui.bold().get_descent(size_) - Ui.font().get_descent(unit_size)
	var foot := MarginContainer.new()
	foot.size_flags_vertical = Control.SIZE_SHRINK_END
	foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	foot.add_theme_constant_override("margin_bottom", roundi(drop))
	foot.add_child(u)
	line.add_child(foot)
	_values[key] = v
	_units[key] = u
	return line


func _title(key: String) -> Label:
	var t := Ui.ride_label(17, Ui.SOFT)
	t.text = tr(TITLES[key])
	_titles[key] = t
	return t


func _line(row: Control) -> void:
	var r := ColorRect.new()
	r.color = Color(1, 1, 1, 0.16)
	r.custom_minimum_size = Vector2(1, 0)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(r)


## The seven zones side by side, lit up to the power, and a mark at the ERG target.
func _draw_zones() -> void:
	var w := _zones.size.x
	var bar := Rect2(0, 3, w, 8)
	var from := 0.0
	var at := clampf(power / (_ftp * ZONE_TOP), 0.0, 1.0)
	for i in RideStats.ZONE_COLORS.size():
		var to: float = minf(1.0, RideStats.ZONES[i] / ZONE_TOP) if i < RideStats.ZONES.size() else 1.0
		if to <= from:
			break
		var col: Color = RideStats.ZONE_COLORS[i]
		var part := Rect2(bar.position.x + from * w, bar.position.y, (to - from) * w - 2.0, bar.size.y)
		_zones.draw_rect(part, Color(col, 0.28))
		if at > from:
			part.size.x = minf(part.size.x, (at - from) * w)
			_zones.draw_rect(part, col)
		from = to
	if _goal > 0:
		var x := clampf(_goal / (_ftp * ZONE_TOP), 0.0, 1.0) * w
		_zones.draw_rect(Rect2(x - 3.0, 0, 6, 14), Color(0, 0, 0, 0.7))
		_zones.draw_rect(Rect2(x - 1.5, 0, 3, 14), Color.WHITE)
