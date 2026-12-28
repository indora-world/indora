# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name WaterRoute
extends Route
## A way for a boat: down the whitewater river into the lake, round a course
## marked with buoys, or wandering over open water. Sampled like a road route so
## that the HUD, laps, records and cameras need not know the difference. Kept
## apart from Route.all(): the online server only knows the roads.

const RIVER := "river"      # from the source down to the lake, laps round it, to the finish line
const BUOYS := "buoys"      # a marked loop on the lake
const OPEN := "open"        # waypoints picked at random, new every ride
const IDS := {
	"valley": ["alpine_rapids", "alpine_buoys", "alpine_open"],
	"fantasy": ["mirror_rapids", "mirror_buoys", "mirror_open"],
	"volcano": ["lagoon_rapids", "lagoon_buoys", "lagoon_open"],
}
const KINDS := [RIVER, BUOYS, OPEN]
const START_AT := 18.0       # metres down the river where a run starts: water behind the boat
const LAKE_TARGET := 2400.0  # about how far a run goes round the lake after the rapids, metres
const LINE_GAP := 30         # loop points (2 m each) from where the way joins the buoy loop to the lap line
const TAIL := 12             # loop points run on past the finish line

var river_end := 0.0         # distance at which the river reaches the lake (river runs)


static func is_water_id(route_id: String) -> bool:
	return map_of_water(route_id) != ""


static func map_of_water(route_id: String) -> String:
	for m: String in IDS:
		if route_id in IDS[m]:
			return m
	return ""


## The water routes of the map w was generated for. `seed_value` picks the
## waypoints of the open water.
static func all_of(w: WorldGen, seed_value := 1) -> Array[Route]:
	var out: Array[Route] = []
	var ids: Array = IDS[w.map]
	for k in ids.size():
		if KINDS[k] == RIVER and w.river == null:
			continue
		out.append(make_water(w, ids[k], KINDS[k], seed_value))
	return out


## `laps`: how often a river run goes round the lake (-1 = as many as make a good
## workout there).
static func make_water(w: WorldGen, route_id: String, kind_id: String, seed_value := 1, laps := -1) -> WaterRoute:
	var r := WaterRoute.new()
	r.world = w
	r.map = w.map
	r.id = route_id
	r.water = kind_id
	r.name_key = "ROUTE_" + route_id.to_upper()
	r.desc_key = r.name_key + "_DESC"
	match kind_id:
		RIVER:
			r._trace(river_line(w, laps), false)
			# The weaving line is longer than the river: measure where it leaves it.
			r.river_end = r.curve.get_closest_offset(w.river.line_at(w.river.mouth * Waterway.STEP - 1.0))
			r.segments = [{id = route_id + ":rapids", kind = "sprint", name_key = "SEG_RAPIDS",
				a = 2.0, b = r.river_end - 20.0, grade = 0.0, rise = 0.0}]
		BUOYS:
			r._trace(buoy_line(w), true)
		_:
			r._trace(open_line(w, seed_value), true)
	r._build_profile()
	r.climb = 0.0
	r.max_grade = 0.0
	return r


# --- The lines ----------------------------------------------------------------------

## A point over the lake: `angle` round its middle, `k` of the way to the shore.
static func on_lake(w: WorldGen, angle: float, k: float) -> Vector2:
	var dir := Vector2(cos(angle) * w.lake_rx, sin(angle) * w.lake_rz)
	var c := Vector2(w.lake_cx, w.lake_cz)
	var lo := 0.0
	var hi := 1.6
	for i in 24:      # the shore is bent by noise: find the point by halving
		var mid := (lo + hi) * 0.5
		var p := c + dir * mid
		if w.lake_distance(p.x, p.y) < k:
			lo = mid
		else:
			hi = mid
	return c + dir * lo


## Where nothing may float into a course: [centre, radius].
static func obstacles(w: WorldGen) -> Array:
	var out := []
	for b: Array in (w.features.get("ice", {}) as Dictionary).get("bergs", []):
		var p: Vector3 = b[0]
		out.append([Vector2(p.x, p.z), float(b[1]) * 2.2])
	return out


## The buoy course: a loop over the lake, bent round the icebergs.
static func buoy_line(w: WorldGen) -> PackedVector3Array:
	var wild := WorldGen.WATER_LEVEL
	var start := PI * 0.5
	if w.river != null:
		var m := w.river.points[w.river.mouth]
		start = atan2((m.z - w.lake_cz) / w.lake_rz, (m.x - w.lake_cx) / w.lake_rx)
	var k := 0.62 if w.map == "volcano" else 0.7
	var ctl: Array[Vector2] = []
	for i in 14:
		var a := start + TAU * i / 14.0
		ctl.append(on_lake(w, a, k * (1.0 + 0.09 * sin(i * 2.7))))
	return _round(w, ctl, wild)


## Random waypoints over open water, in the order they lie round the middle so
## that the way never crosses itself.
static func open_line(w: WorldGen, seed_value: int) -> PackedVector3Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var ctl: Array[Vector2] = []
	var n := 11
	var turn := rng.randf() * TAU
	for i in n:
		var a := turn + TAU * (i + rng.randf_range(-0.3, 0.3)) / n
		ctl.append(on_lake(w, a, rng.randf_range(0.28, 0.76 if w.map != "volcano" else 0.66)))
	return _round(w, ctl, WorldGen.WATER_LEVEL)


## A closed, smooth line through the points, every ~2 m, clear of the obstacles.
static func _round(w: WorldGen, ctl: Array[Vector2], y: float) -> PackedVector3Array:
	var line: Array[Vector2] = []
	var n := ctl.size()
	for i in n:
		var p0 := ctl[(i - 1 + n) % n]
		var p1 := ctl[i]
		var p2 := ctl[(i + 1) % n]
		var p3 := ctl[(i + 2) % n]
		var steps := maxi(2, int(p1.distance_to(p2) / 2.0))
		for s in steps:
			var t := float(s) / steps
			line.append(0.5 * (2.0 * p1 + (p2 - p0) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t * t + (3.0 * p1 - p0 - 3.0 * p2 + p3) * t * t * t))
	var block := obstacles(w)
	for pass_no in 6:
		for i in line.size():
			for o: Array in block:
				var off: Vector2 = line[i] - (o[0] as Vector2)
				var need := float(o[1]) + 6.0
				if off.length() < need:
					line[i] = (o[0] as Vector2) + off.normalized() * need
		for i in line.size():      # smooth out the kinks that pushing made
			line[i] = (line[(i - 1 + line.size()) % line.size()] + line[i] * 2.0 + line[(i + 1) % line.size()]) * 0.25
	var out := PackedVector3Array()
	for p in line:
		out.append(Vector3(p.x, y, p.y))
	return out


## Down the river, over the lake to the buoy loop and its lap line:
## {lead = the way from the river to the loop (stops short of it), loop = the
## buoy loop, join = where the way meets the loop, line = where the lap line
## stands on it (indices into loop)}.
static func lake_course(w: WorldGen) -> Dictionary:
	var lead := PackedVector3Array()
	var river := w.river
	var end := river.mouth * Waterway.STEP
	var d := START_AT
	while d < end:
		lead.append(river.line_at(d))
		d += 2.0
	var loop := buoy_line(w)
	var n := loop.size()
	var m2 := Vector2(lead[lead.size() - 1].x, lead[lead.size() - 1].z)
	var back := lead[lead.size() - 8]
	var dir := (m2 - Vector2(back.x, back.z)).normalized()
	# Join the loop where the way in runs along it: a straight line from the river
	# mouth that is a tangent of the loop, ahead of the boat.
	var join := 0
	var best := INF
	for i in range(0, n, 2):
		var q := Vector2(loop[i].x, loop[i].z)
		var tan2 := Vector2(loop[(i + 3) % n].x - loop[i].x, loop[(i + 3) % n].z - loop[i].z).normalized()
		var to := q - m2
		var far := to.length()
		if far < 60.0:
			continue
		var cost := 1.0 - to.normalized().dot(tan2) + 0.5 * maxf(0.0, 0.4 - to.normalized().dot(dir)) + far * 0.0004
		if cost < best:
			best = cost
			join = i
	var goal := Vector2(loop[join].x, loop[join].z)
	var way: Array[Vector2] = []
	var p := m2
	for step in 400:
		if p.distance_to(goal) < 4.0:
			break
		dir = dir.lerp((goal - p).normalized(), 0.1).normalized()
		p += dir * 2.0
		way.append(p)
	_keep_clear(w, way)
	for q in way:
		lead.append(Vector3(q.x, WorldGen.WATER_LEVEL, q.y))
	return {lead = lead, loop = loop, join = join, line = (join + LINE_GAP) % n}


## How often a run goes round the lake after the rapids.
static func lake_laps(w: WorldGen) -> int:
	var loop := buoy_line(w)
	var len_m := 0.0
	for i in loop.size():
		len_m += loop[i].distance_to(loop[(i + 1) % loop.size()])
	return maxi(1, roundi(LAKE_TARGET / len_m))


## The whole run: the river, the way to the lake, `laps` times round the buoy
## loop from the lap line, and a little way on beyond it (-1 laps: as many as
## make a good workout).
static func river_line(w: WorldGen, laps := -1) -> PackedVector3Array:
	var c := lake_course(w)
	var out: PackedVector3Array = c.lead
	var loop: PackedVector3Array = c.loop
	var n := loop.size()
	var at := int(c.join)
	var line := int(c.line)
	if laps < 0:
		laps = lake_laps(w)
	for k in LINE_GAP + 1:                   # on to the lap line
		out.append(loop[(at + k) % n])
	for lap in laps:                       # each ends on the lap line
		for k in range(1, n + 1):
			out.append(loop[(line + k) % n])
	for k in range(1, TAIL + 1):
		out.append(loop[(line + k) % n])
	return out


## Points of an open line pushed out of the obstacles and smoothed again.
static func _keep_clear(w: WorldGen, line: Array[Vector2]) -> void:
	var block := obstacles(w)
	if block.is_empty() or line.size() < 3:
		return
	for pass_no in 6:
		for i in line.size():
			for o: Array in block:
				var off: Vector2 = line[i] - (o[0] as Vector2)
				var need := float(o[1]) + 6.0
				if off.length() < need:
					line[i] = (o[0] as Vector2) + off.normalized() * need
		for i in range(1, line.size() - 1):
			line[i] = (line[i - 1] + line[i] * 2.0 + line[i + 1]) * 0.25


func _trace(pts: PackedVector3Array, closed: bool) -> void:
	is_loop = closed
	curve = Curve3D.new()
	curve.bake_interval = 0.5
	for p in pts:
		curve.add_point(p)
	if closed:
		curve.add_point(pts[0])
	length = curve.get_baked_length()
	trail_fraction = 0.0


# --- What differs from a road --------------------------------------------------------

func surface_at(_d: float) -> String:
	return "water"


func half_width_at(_d: float) -> float:
	return 6.0


func surface(_d: float, _lane: float) -> float:
	return 0.0


func speed_limit_kmh(_d: float) -> int:
	return 0


func lane_scale(_d: float) -> float:
	return 1.0


func corner_speed(_d: float, _v: float, _dir := 1.0, _lean := LEAN_ACCEL, _brake := BRAKE_ACCEL) -> float:
	return INF


func place(d: float) -> Vector3:
	return position(d)


## An open run does not look across its end to its start.
func road_frame(s: float) -> Array:
	var c := position(s)
	var at := fposmod(s, length)
	var a := position(s - 6.0 if is_loop or at > 6.0 else s - at)
	var b := position(s + 6.0 if is_loop or at < length - 6.0 else s - at + length - 0.01)
	var flat := Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()
	return [c, flat, flat.cross(Vector3.UP), (b - a).normalized()]


func place_avatar(av: Node3D, s: float, lane: float, turn := 0.0) -> Array:
	var fr := road_frame(s)
	var fwd := ((fr[3] as Vector3) + (fr[2] as Vector3) * turn).normalized()      # bow down the rapids
	av.global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), (fr[0] as Vector3) + (fr[2] as Vector3) * lane)
	var f1 := road_frame(s - 5.0)[1] as Vector3
	var f2 := road_frame(s + 5.0)[1] as Vector3
	fr.append(-f1.cross(f2).y / 10.0)
	return fr


## How fast the water itself carries a boat at d, m/s.
func current_at(d: float) -> float:
	if water != RIVER or world.river == null:
		return 0.0
	var at := fposmod(d, length)
	if at >= river_end:
		return 1.3 * clampf(1.0 - (at - river_end) / 60.0, 0.0, 1.0)
	return 0.5 + 0.9 * world.river.wild_at(_down(at))


## 0 calm .. 1 white water.
func wild_at(d: float) -> float:
	var at := fposmod(d, length)
	return world.river.wild_at(_down(at)) if water == RIVER and world.river != null and at < river_end else 0.0


## Metres down the river at a distance along the run.
func _down(at: float) -> float:
	var end := world.river.mouth * Waterway.STEP
	return START_AT + at * (end - START_AT) / river_end
