# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RouteCatalog
extends RefCounted
## The routes of every map without generating one: the menus show them, and the
## map is only built when the ride starts. Read from res://routes/<map>.json,
## written by tools/export_routes.gd; tests/test_menu.gd fails when the files no
## longer match the maps.

const DIR := "res://routes/"
const PLAN_STEP := 16.0       # metres between points of a ground plan
const ROAD_STEP := 24.0


class MapInfo:
	var id := ""
	var routes: Array[RouteInfo] = []
	var water: Array[RouteInfo] = []             # for boats (WaterRoute)
	var roads: Array[PackedVector2Array] = []    # centre lines (x, z), for the route map


static var _maps := {}        # WorldStyle id -> MapInfo


static func of(map_id: String) -> MapInfo:
	map_id = WorldStyle.valid(map_id)
	if not _maps.has(map_id):
		_maps[map_id] = _read(map_id)
	return _maps[map_id]


## A route by its id, from whichever map it belongs to; null if no map offers it.
static func find(route_id: String) -> RouteInfo:
	var m := of(Route.map_of(route_id))
	for r in m.routes + m.water:
		if r.id == route_id:
			return r
	return null


## The routes on the water of a map.
static func water(map_id: String) -> Array[RouteInfo]:
	return of(map_id).water


## The routes as buttons show them: one per pair, ridden the normal way.
static func bases(map_id: String) -> Array[RouteInfo]:
	var out: Array[RouteInfo] = []
	for r in of(map_id).routes:
		if not r.is_reverse():
			out.append(r)
	return out


static func _read(map_id: String) -> MapInfo:
	var m := MapInfo.new()
	m.id = map_id
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(DIR + map_id + ".json"))
	if not data is Dictionary:
		push_error("no routes for map " + map_id)
		return m
	for line: Array in data.roads:
		m.roads.append(_points(line))
	var all: Array = data.routes + data.get("water", [])
	for d: Dictionary in all:
		var r := RouteInfo.new()
		r.id = d.id
		r.map = map_id
		r.name_key = d.name_key
		r.desc_key = d.desc_key
		r.length = float(d.length)
		r.climb = float(d.climb)
		r.max_grade = float(d.max_grade)
		r.trail_fraction = float(d.trail_fraction)
		r.water = str(d.get("water", ""))
		r.is_loop = bool(d.get("loop", true))
		r.profile = PackedFloat32Array((d.profile as Array).map(func(h: float) -> float: return h * 0.1))
		r._trails = PackedFloat32Array(d.trails)
		r._plan = _points(d.plan)
		for s: Dictionary in d.segments:
			r.segments.append({id = str(s.id), kind = str(s.kind), name_key = str(s.name_key),
				a = float(s.a), b = float(s.b), grade = float(s.grade), rise = float(s.rise)})
		(m.water if r.is_water() else m.routes).append(r)
	return m


static func _points(flat: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in range(0, flat.size(), 2):
		out.append(Vector2(flat[i], flat[i + 1]))
	return out


# --- Export -----------------------------------------------------------------------

## Everything _read needs, rounded (profile in decimetres, plans in metres).
static func export_map(w: WorldGen, routes: Array[Route]) -> Dictionary:
	var out := []
	var water_out := []
	for r: Route in routes + WaterRoute.all_of(w):
		var trails := []
		var on := false
		var d := 0.0
		while d < r.length:
			if (r.surface_at(d) == RidePhysics.SURFACE_TRAIL) != on:
				on = not on
				trails.append(roundi(d))
			d += 5.0
		if on:
			trails.append(ceili(r.length))
		var segs := r.segments.map(func(s: Dictionary) -> Dictionary:
			return {id = s.id, kind = s.kind, name_key = s.name_key, a = roundi(s.a), b = roundi(s.b),
				grade = snappedf(s.grade, 0.01), rise = snappedf(s.rise, 0.1)})
		var entry := {id = r.id, name_key = r.name_key, desc_key = r.desc_key, length = snappedf(r.length, 0.1),
			climb = snappedf(r.climb, 0.1), max_grade = snappedf(r.max_grade, 0.01), trail_fraction = snappedf(r.trail_fraction, 0.001),
			profile = Array(r.profile).map(func(h: float) -> int: return roundi(h * 10.0)),
			trails = trails, segments = segs, plan = _flat(r.ground_plan())}
		if r.is_water():
			entry.merge({water = r.water, loop = r.is_loop})
			water_out.append(entry)
		else:
			out.append(entry)
	var roads := []
	for rd in w.roads:
		var line := PackedVector2Array()
		var n := maxi(1, int(rd.length / ROAD_STEP))
		for i in n + 1:
			var p := rd.sample(rd.length * i / n)
			line.append(Vector2(p.x, p.z))
		roads.append(_flat(line))
	return {map = w.map, routes = out, water = water_out, roads = roads}


static func to_text(data: Dictionary) -> String:
	return JSON.stringify(data, "", true) + "\n"


static func _flat(pts: PackedVector2Array) -> Array:
	var out := []
	for p in pts:
		out.append(roundi(p.x))
		out.append(roundi(p.y))
	return out
