# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name WorkoutPanel
extends PanelContainer
## In-ride workout display: current target (zone colour), time left in the
## step, the workout profile with progress, the next step, bias and cadence cue.
## Its columns reach from the upper to the lower edge, whatever height the HUD gives it.

const WIDTH := 1060.0
const LEAST_WIDTH := 860.0
const COLUMN := 200.0      # left and right of the profile: as wide as each other, so it stands in the middle

var player: WorkoutPlayer
var _step_lbl: Label
var _target_lbl: Label
var _left_lbl: Label
var _next_lbl: Label
var _info_lbl: Label
var _cue_lbl: Label
var _graph: Control
var _total_lbl: Label
var _ftp_lbl: Label


func _ready() -> void:
	add_theme_stylebox_override("panel", Ui.ride_box())
	custom_minimum_size = Vector2(LEAST_WIDTH, 0)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 22)
	add_child(row)

	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(COLUMN, 0)
	left.add_theme_constant_override("separation", -2)
	row.add_child(left)
	_step_lbl = Ui.ride_label(17)
	left.add_child(_step_lbl)
	_target_lbl = Ui.ride_label(44, Color.WHITE)
	_target_lbl.add_theme_font_override("font", Ui.bold())
	_target_lbl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_target_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	left.add_child(_target_lbl)
	_left_lbl = Ui.ride_label(28, Color.WHITE)
	left.add_child(_left_lbl)

	var mid := VBoxContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(mid)
	_graph = Control.new()
	_graph.custom_minimum_size = Vector2(0, 56)      # a cue below it takes its room, not more of the road
	_graph.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_graph.draw.connect(_draw_graph)
	mid.add_child(_graph)
	_total_lbl = Ui.ride_label(17)
	_total_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mid.add_child(_total_lbl)
	_cue_lbl = Ui.ride_label(17, Color(1.0, 0.82, 0.55))
	_cue_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_cue_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_cue_lbl.visible = false
	mid.add_child(_cue_lbl)

	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(COLUMN, 0)
	row.add_child(right)
	var nt := Ui.ride_label(17)
	nt.text = tr("WO_NEXT")
	right.add_child(nt)
	_next_lbl = Ui.ride_label(22, Color.WHITE)
	right.add_child(_next_lbl)
	_info_lbl = Ui.ride_label(17, Color(1.0, 0.82, 0.55))
	_info_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info_lbl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(_info_lbl)
	_ftp_lbl = Ui.ride_label(17)
	right.add_child(_ftp_lbl)


static func fmt_time(sec: float) -> String:
	var s := maxi(0, ceili(sec))
	if s >= 3600:
		return "%d:%02d:%02d" % [s / 3600, (s / 60) % 60, s % 60]
	return "%d:%02d" % [s / 60, s % 60]


func refresh(cadence: float) -> void:
	if player == null or player.workout == null:
		return
	var w := player.workout
	var s := player.state()
	if s.done or player.done:
		_step_lbl.text = w.name
		_target_lbl.text = tr("WO_DONE")
		_target_lbl.add_theme_color_override("font_color", Color.WHITE)
		_left_lbl.text = ""
		_next_lbl.text = "–"
	else:
		_step_lbl.text = tr("WO_STEP") % [int(s.index) + 1, w.steps.size()]
		var tw := player.target_watts()
		if s.free:
			_target_lbl.text = tr("WO_FREE")
			_target_lbl.add_theme_color_override("font_color", Color(1, 1, 1))
		else:
			_target_lbl.text = "%d W" % tw
			_target_lbl.add_theme_color_override("font_color", RideStats.zone_color(tw, player.ftp).lightened(0.15))
		_left_lbl.text = fmt_time(float(s.remaining))
		var ni := int(s.index) + 1
		if ni < w.steps.size():
			var nx := w.steps[ni]
			var nxt := tr("WO_FREE") if nx.kind == "free" else ("%d W" % player.target_for(float(nx.lo)) if nx.kind != "ramp" else "%d→%d W" % [player.target_for(float(nx.lo)), player.target_for(float(nx.hi))])
			_next_lbl.text = "%s · %s" % [nxt, fmt_time(float(nx.duration))]
		else:
			_next_lbl.text = tr("WO_COOLDOWN_END")
	var cue := ""
	if not s.done and not player.done:
		cue = str((s.step as Dictionary).get("text", ""))
	_cue_lbl.text = cue
	_cue_lbl.visible = cue != ""
	var info: Array[String] = []
	if int(s.get("cadence", 0)) > 0:
		info.append(tr("WO_CADENCE") % [int(s.cadence), roundi(cadence)])
	if absf(player.bias - 1.0) > 0.001:
		info.append(tr("WO_BIAS") % roundi(player.bias * 100.0))
	if player.released:
		info.append(tr("WO_RELEASED"))
	if w.is_ramp_test:
		info.append(tr("WO_RAMP_HINT"))
	_info_lbl.text = "\n".join(info)
	_total_lbl.text = "%s / %s" % [fmt_time(player.t), fmt_time(w.total_duration())]
	_ftp_lbl.text = "FTP %d W" % player.ftp
	_graph.queue_redraw()


func _draw_graph() -> void:
	if player and player.workout:
		draw_profile(_graph, Rect2(Vector2.ZERO, _graph.size), player.workout, player.ftp, player.t)


## Workout profile as zone-coloured blocks; elapsed part dimmed, marker at t.
const FREE_FRAC := 0.6        # a step without a target is drawn this high


## The top edge of the graph as a share of FTP.
static func top_frac(w: Workout) -> float:
	return maxf(w.peak_frac() * 1.08, 1.2)


static func draw_profile(ci: CanvasItem, r: Rect2, w: Workout, ftp: int, t := -1.0) -> void:
	var total := maxf(w.total_duration(), 1.0)
	var peak := top_frac(w)
	ci.draw_rect(r, Color(1, 1, 1, 0.06))
	var ftp_y := r.end.y - r.size.y / peak
	ci.draw_line(Vector2(r.position.x, ftp_y), Vector2(r.end.x, ftp_y), Color(1, 1, 1, 0.25), 1.0)
	var x0 := 0.0
	for s in w.steps:
		var d := float(s.duration)
		var xa := r.position.x + r.size.x * x0 / total
		var xb := r.position.x + r.size.x * (x0 + d) / total
		var lo := float(s.lo) if s.kind != "free" else FREE_FRAC
		var hi := float(s.hi) if s.kind == "ramp" else lo
		var col: Color = RideStats.zone_color(float(ftp) * maxf(lo, hi), ftp)
		if s.kind == "free":
			col = Color(0.85, 0.85, 0.85)
		var dim := t >= 0.0 and x0 + d <= t
		col.a = 0.45 if dim else 0.9
		var pts := PackedVector2Array([
			Vector2(xa, r.end.y), Vector2(xa, r.end.y - r.size.y * lo / peak),
			Vector2(xb, r.end.y - r.size.y * hi / peak), Vector2(xb, r.end.y)])
		ci.draw_colored_polygon(pts, col)
		x0 += d
	if t >= 0.0:
		var xm := r.position.x + r.size.x * clampf(t / total, 0.0, 1.0)
		ci.draw_line(Vector2(xm, r.position.y), Vector2(xm, r.end.y), Color.WHITE, 2.0)
