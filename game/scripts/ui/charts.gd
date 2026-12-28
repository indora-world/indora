# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Charts
extends RefCounted
## Small chart painters shared by the HUD and the menus. Each draws into a
## rectangle of any CanvasItem (call from its draw signal).

const GRID := Color(1, 1, 1, 0.08)
const AXIS_TEXT := Color(1, 1, 1, 0.5)


static func grade_color(g: float) -> Color:
	# Muted, warm-leaning scale: warm grey downhill, sage flat, sand, amber, coral red.
	if g < -1.0:
		return Color(0.6, 0.6, 0.58)
	if g < 2.0:
		return Color(0.5, 0.72, 0.56)
	if g < 4.5:
		return Color(0.93, 0.8, 0.46)
	if g < 7.0:
		return Color(0.98, 0.6, 0.32)
	return Color(0.93, 0.38, 0.33)


## Height profile of a route from lap distance `from` over `span` metres,
## coloured by grade; segments are bracketed, `marker` (lap distance) is the rider.
static func route_profile(ci: CanvasItem, r: Rect2, route: RouteInfo, from: float, span: float, marker := -1.0, others := [], show_segments := true, alpha := 1.0) -> void:
	var cols := int(r.size.x / 3.0)
	var hs := PackedFloat32Array()
	hs.resize(cols + 1)
	var lo := INF
	var hi := -INF
	for i in cols + 1:
		var h := route.profile_height(from + span * i / cols)
		hs[i] = h
		lo = minf(lo, h)
		hi = maxf(hi, h)
	# Keep small rises looking small: at least 40 m of height range.
	var rng := maxf(hi - lo, 40.0)
	lo -= rng * 0.08
	var y_of := func(h: float) -> float: return r.position.y + r.size.y - (h - lo) / (rng * 1.12) * r.size.y
	var dx := r.size.x / cols
	for i in cols:
		var x := r.position.x + i * dx
		var y0: float = y_of.call(hs[i])
		var y1: float = y_of.call(hs[i + 1])
		var g := (hs[i + 1] - hs[i]) / (span / cols) * 100.0
		var c := grade_color(g)
		c.a = 0.85 * alpha
		var poly := PackedVector2Array([Vector2(x, y0), Vector2(x + dx + 0.6, y1), Vector2(x + dx + 0.6, r.end.y), Vector2(x, r.end.y)])
		ci.draw_colored_polygon(poly, c)
		if route.surface_at(from + span * (i + 0.5) / cols) == RidePhysics.SURFACE_TRAIL:
			ci.draw_rect(Rect2(x, r.end.y - 4.0, dx + 0.6, 4.0), Color(0.62, 0.44, 0.24, 0.92 * alpha))
	var line := PackedVector2Array()
	for i in cols + 1:
		line.append(Vector2(r.position.x + i * dx, y_of.call(hs[i])))
	ci.draw_polyline(line, Color(1, 1, 1, 0.9 * alpha), 2.0, true)
	if show_segments:
		for s: Dictionary in route.segments:
			for lap_off: float in [-route.length, 0.0, route.length]:
				var a := (float(s.a) + lap_off - from) / span
				var b := (float(s.b) + lap_off - from) / span
				if b < 0.0 or a > 1.0:
					continue
				var xa := r.position.x + clampf(a, 0.0, 1.0) * r.size.x
				var xb := r.position.x + clampf(b, 0.0, 1.0) * r.size.x
				var col := Color(Ui.CLIMB, 0.9 * alpha) if s.kind == "climb" else Color(Ui.SPRINT, 0.9 * alpha)
				ci.draw_rect(Rect2(xa, r.position.y + 2, xb - xa, 4), col)
				if a >= 0.0:
					ci.draw_line(Vector2(xa, r.position.y + 2), Vector2(xa, r.end.y), Color(col, 0.5 * alpha), 1.0)
				if b <= 1.0:
					ci.draw_line(Vector2(xb, r.position.y + 2), Vector2(xb, r.end.y), Color(col, 0.5 * alpha), 1.0)
	for o: Array in others:    # [lap distance, colour]
		_marker(ci, r, route, from, span, float(o[0]), o[1], y_of, 6.0)
	if marker >= 0.0:
		_marker(ci, r, route, from, span, marker, Color.WHITE, y_of, 8.0)


static func _marker(ci: CanvasItem, r: Rect2, route: RouteInfo, from: float, span: float, d: float, col: Color, y_of: Callable, size: float) -> void:
	var u := fposmod(d - from, route.length) / span
	if u < 0.0 or u > 1.0:
		return
	var x := r.position.x + u * r.size.x
	var y: float = y_of.call(route.profile_height(d))
	ci.draw_line(Vector2(x, y), Vector2(x, r.end.y), Color(col, 0.6), 2.0)
	ci.draw_circle(Vector2(x, y), size, Color(0, 0, 0, 0.5))
	ci.draw_circle(Vector2(x, y), size - 2.0, col)


## Vertical bars with optional goal line; labels under each bar.
static func bars(ci: CanvasItem, r: Rect2, values: Array, labels: Array, col: Color, goal := -1.0, highlight := -1) -> void:
	var font := Ui.font(400)
	var mx := goal * 1.15 if goal > 0.0 else 1.0
	for v in values:
		mx = maxf(mx, float(v) * 1.1)
	var n := values.size()
	var w := r.size.x / n
	var plot_h := r.size.y - 24.0
	for i in n:
		var h := float(values[i]) / mx * plot_h
		var c := col if i != highlight else Ui.ACCENT
		if goal > 0.0 and float(values[i]) >= goal:
			c = Ui.GOOD if i != highlight else Ui.ACCENT
		ci.draw_rect(Rect2(r.position.x + i * w + w * 0.18, r.position.y + plot_h - h, w * 0.64, h), c)
		if i < labels.size():
			ci.draw_string(font, Vector2(r.position.x + i * w, r.end.y - 4), str(labels[i]), HORIZONTAL_ALIGNMENT_CENTER, w, 13, AXIS_TEXT)
	if goal > 0.0:
		var gy := r.position.y + plot_h - goal / mx * plot_h
		ci.draw_dashed_line(Vector2(r.position.x, gy), Vector2(r.end.x, gy), Color(1, 1, 1, 0.5), 1.5, 6.0)


## Line series [values: Array, colour, width]; shared y range, zero line if it is inside.
static func lines(ci: CanvasItem, r: Rect2, series: Array, labels := []) -> void:
	var lo := INF
	var hi := -INF
	for s: Array in series:
		for v in s[0]:
			lo = minf(lo, float(v))
			hi = maxf(hi, float(v))
	if lo == INF:
		return
	if hi - lo < 10.0:
		hi = lo + 10.0
	var pad := (hi - lo) * 0.1
	lo -= pad
	hi += pad
	var plot := Rect2(r.position, r.size - Vector2(0, 20))
	for k in 5:
		var y := plot.position.y + plot.size.y * k / 4.0
		ci.draw_line(Vector2(plot.position.x, y), Vector2(plot.end.x, y), GRID, 1.0)
	if lo < 0.0 and hi > 0.0:
		var zy := plot.end.y - (0.0 - lo) / (hi - lo) * plot.size.y
		ci.draw_line(Vector2(plot.position.x, zy), Vector2(plot.end.x, zy), Color(1, 1, 1, 0.3), 1.0)
	for s: Array in series:
		var vals: Array = s[0]
		if vals.size() < 2:
			continue
		var pts := PackedVector2Array()
		for i in vals.size():
			pts.append(Vector2(plot.position.x + plot.size.x * i / (vals.size() - 1), plot.end.y - (float(vals[i]) - lo) / (hi - lo) * plot.size.y))
		ci.draw_polyline(pts, s[1], float(s[2]), true)
	var font := Ui.font(400)
	for i in labels.size():
		var x := plot.position.x + plot.size.x * i / maxf(labels.size() - 1, 1)
		ci.draw_string(font, Vector2(x - 40, r.end.y - 2), str(labels[i]), HORIZONTAL_ALIGNMENT_CENTER, 80, 13, AXIS_TEXT)


## Power curve on a log time axis: curves = [[{ "5": W, ... }, colour], ...]
static func power_curve(ci: CanvasItem, r: Rect2, curves: Array, durations: Array) -> void:
	var font := Ui.font(400)
	var hi := 100.0
	for c: Array in curves:
		for k: String in c[0]:
			hi = maxf(hi, float(c[0][k]))
	hi = ceilf(hi * 1.1 / 100.0) * 100.0
	var plot := Rect2(r.position + Vector2(50, 0), r.size - Vector2(50, 24))
	var lmin := log(float(durations[0]))
	var lmax := log(float(durations[durations.size() - 1]))
	var x_of := func(d: float) -> float: return plot.position.x + (log(d) - lmin) / (lmax - lmin) * plot.size.x
	for k in 5:
		var w := hi * k / 4.0
		var y := plot.end.y - w / hi * plot.size.y
		ci.draw_line(Vector2(plot.position.x, y), Vector2(plot.end.x, y), GRID, 1.0)
		ci.draw_string(font, Vector2(r.position.x, y + 5), "%d W" % roundi(w), HORIZONTAL_ALIGNMENT_RIGHT, 44, 13, AXIS_TEXT)
	for d in durations:
		var x: float = x_of.call(float(d))
		ci.draw_line(Vector2(x, plot.position.y), Vector2(x, plot.end.y), GRID, 1.0)
		ci.draw_string(font, Vector2(x - 30, r.end.y - 2), dur_label(int(d)), HORIZONTAL_ALIGNMENT_CENTER, 60, 13, AXIS_TEXT)
	for c: Array in curves:
		var pts := PackedVector2Array()
		for d in durations:
			var v: Variant = (c[0] as Dictionary).get(str(d))
			if v != null:
				pts.append(Vector2(x_of.call(float(d)), plot.end.y - float(v) / hi * plot.size.y))
		if pts.size() >= 2:
			ci.draw_polyline(pts, c[1], 3.0, true)
		for p in pts:
			ci.draw_circle(p, 4.0, c[1])


static func dur_label(s: int) -> String:
	if s < 60:
		return "%ds" % s
	if s < 3600:
		return "%dm" % (s / 60)
	return "%dh" % (s / 3600)


## Ring progress (0..1) with a centred value.
static func ring(ci: CanvasItem, centre: Vector2, radius: float, frac: float, col: Color, width := 10.0) -> void:
	ci.draw_arc(centre, radius, 0.0, TAU, 64, Color(1, 1, 1, 0.1), width, true)
	if frac > 0.0:
		ci.draw_arc(centre, radius, -PI * 0.5, -PI * 0.5 + TAU * clampf(frac, 0.0, 1.0), 64, col, width, true)
