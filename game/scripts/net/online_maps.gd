# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name OnlineMaps
extends RefCounted
## Route geometry for the server, which checks rider positions against it, and
## the map version client and server compare when a rider joins (a rider whose
## roads differ from the server's would be placed wrongly for everyone else).
##
## tools/export_online_maps.gd writes server/data/maps/<map>.json from this;
## tests/test_online.gd fails when the committed files no longer match the maps.

const FORMAT := 1
const STEP := 20.0          # metres between points

static var _versions := {}  # map id -> version, computed once per run


## Map data for the server: every route of the map (in Route.all order, the
## route index of the protocol), one point every STEP metres, decimetres.
static func export_routes(map_id: String, routes: Array[Route]) -> Dictionary:
	var out := []
	for r in routes:
		var length_cm := roundi(r.length * 100.0)
		# One point every STEP from 0 up to (not including) the lap length.
		var n := ceili(length_cm / (STEP * 100.0))
		var pts := []
		pts.resize(n * 3)
		for i in n:
			var p := r.position(i * STEP)
			pts[i * 3] = roundi(p.x * 10.0)
			pts[i * 3 + 1] = roundi(p.y * 10.0)
			pts[i * 3 + 2] = roundi(p.z * 10.0)
		out.append({id = r.id, length_cm = length_cm, points = pts})
	var data := {format = FORMAT, map = map_id, step = STEP, routes = out}
	data.version = _hash(data)
	return data


## Version of a map's geometry (cached; the roads never change during a run).
static func version_of(map_id: String, routes: Array[Route]) -> String:
	if not _versions.has(map_id):
		_versions[map_id] = export_routes(map_id, routes).version
	return _versions[map_id]


## Index of a route id in the list (the protocol sends indices), or -1.
static func route_index(routes: Array[Route], route_id: String) -> int:
	for i in routes.size():
		if routes[i].id == route_id:
			return i
	return -1


static func _hash(data: Dictionary) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	# Sorted keys and integer points: the same geometry gives the same text.
	ctx.update(JSON.stringify({format = data.format, map = data.map, step = data.step, routes = data.routes}, "", true).to_utf8_buffer())
	return ctx.finish().hex_encode().substr(0, 16)
