# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RouteMap
extends Control
## A route seen from above on the shaded relief of its map, with the other roads
## faint, its timed segments coloured and the start marked.

const MARGIN := 1.28           # land shown around the route

var route: RouteInfo:
	set(v):
		route = v
		_relief = Previews.relief(v.map) if v else null
		queue_redraw()
var _relief: Texture2D


func _init(min_size := Vector2(200, 200)) -> void:
	custom_minimum_size = min_size
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## A RouteMap with rounded corners and a fine border.
static func framed(map: RouteMap, radius := 14) -> Control:
	var mask := Panel.new()
	mask.add_theme_stylebox_override("panel", Ui.box(Color.WHITE, radius))
	mask.clip_children = CanvasItem.CLIP_CHILDREN_ONLY
	mask.custom_minimum_size = map.custom_minimum_size
	mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	map.set_anchors_preset(Control.PRESET_FULL_RECT)
	mask.add_child(map)
	return mask


func _draw() -> void:
	if route == null or size.x < 4.0:
		return
	var plan := route.ground_plan()
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in plan:
		lo = lo.min(p)
		hi = hi.max(p)
	var mid := (lo + hi) * 0.5
	var px := maxf((hi.x - lo.x) / size.x, (hi.y - lo.y) / size.y) * MARGIN    # metres per pixel
	var to_px := func(p: Vector2) -> Vector2: return (p - mid) / px + size * 0.5
	draw_rect(Rect2(Vector2.ZERO, size), Color("1d2331"))
	if _relief:
		var a: Vector2 = to_px.call(Vector2(-WorldGen.HALF, -WorldGen.HALF))
		draw_texture_rect(_relief, Rect2(a, Vector2.ONE * WorldGen.SIZE / px), false, Color(1.25, 1.25, 1.25))
	for road in RouteCatalog.of(route.map).roads:
		draw_polyline(_project(road, to_px), Color(1, 1, 1, 0.22), 1.5, true)
	var line := _project(plan, to_px)
	draw_polyline(line, Color(0, 0, 0, 0.45), 8.0, true)
	draw_polyline(line, Color.WHITE, 3.5, true)
	for s: Dictionary in route.segments:
		var i0 := int(float(s.a) / route.length * (plan.size() - 1))
		var i1 := mini(plan.size() - 1, ceili(float(s.b) / route.length * (plan.size() - 1)))
		if i1 > i0:
			draw_polyline(line.slice(i0, i1 + 1), Ui.CLIMB if s.kind == "climb" else Ui.SPRINT, 4.0, true)
	draw_circle(line[0], 7.0, Color(0, 0, 0, 0.5))
	draw_circle(line[0], 5.0, Ui.ACCENT)


static func _project(pts: PackedVector2Array, to_px: Callable) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(to_px.call(p))
	return out
