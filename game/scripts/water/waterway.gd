# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Waterway
extends RefCounted
## A whitewater river: from its source on a hillside down to the lake. It is made
## after the roads, whose heights must not change: a smooth course through the
## control points of the map, a water surface that only ever falls, and a bed
## carved into the ground. Where a road or trail crosses, the water passes under
## it (WaterWorld builds the bridge).

const STEP := 4.0          # metres between the points of the course
const STEEPEST := 0.2       # metres of fall per metre, at most
const DEPTH := 1.3
const UNDER := 3.4         # water below the surface of a road that crosses (m)
const REACH := 16.0        # how far beyond the water the ground is shaped
const CELL := 32.0

const COURSES := {
	"valley": {half = 8.0, control = [Vector2(-700, 950), Vector2(-674, 905), Vector2(-675, 814),
		Vector2(-681, 719), Vector2(-675, 623), Vector2(-642, 535), Vector2(-570, 471), Vector2(-505, 401),
		Vector2(-446, 324), Vector2(-385, 251), Vector2(-335, 190)]},
	"fantasy": {half = 7.5, control = [Vector2(700, -150), Vector2(696, -54), Vector2(725, 37), Vector2(711, 131),
		Vector2(675, 219), Vector2(648, 308), Vector2(554, 304), Vector2(459, 297), Vector2(368, 323),
		Vector2(272, 328), Vector2(177, 343), Vector2(80, 354)]},
	"volcano": {half = 7.0, control = [Vector2(400, 0), Vector2(360, 87), Vector2(391, 168), Vector2(460, 233),
		Vector2(467, 323), Vector2(401, 387), Vector2(309, 413), Vector2(225, 458), Vector2(151, 519),
		Vector2(99, 600), Vector2(56, 667), Vector2(20, 725)]},
}

var half := 8.0
var points := PackedVector3Array()    # centre line, y = water surface, source first
var wild := PackedFloat32Array()      # 0 calm .. 1 white water, per point
var mouth := 0                        # first point on the lake
var length := 0.0
var cut := 0.0                        # the deepest the water lies below the ground it had
var crossings: Array[Dictionary] = [] # {road: index, s: metres along it, i: point of the course}
var mask := PackedByteArray()         # FRES x FRES, how much of the bank is wet gravel
var _cells := {}                      # Vector2i -> indices into points


## Shapes the river of gen's map into its ground; null where a map has none.
static func make(gen: WorldGen) -> Waterway:
	if not COURSES.has(gen.map):
		return null
	var w := Waterway.new()
	var spec: Dictionary = COURSES[gen.map]
	w.half = float(spec.half)
	w._course(spec.control)
	var roads := w._road_cells(gen)
	w._surface(gen, roads)
	w._carve(gen, roads)
	w.length = (w.points.size() - 1) * STEP
	gen.heights = TerrainBake.downsample2(gen.fine_heights, WorldGen.FRES)
	return w


## Catmull-Rom through the control points, with small bends, every STEP metres.
func _course(control: Array) -> void:
	var line := PackedVector2Array()
	for k in control.size() - 1:
		var p0: Vector2 = control[maxi(k - 1, 0)]
		var p1: Vector2 = control[k]
		var p2: Vector2 = control[k + 1]
		var p3: Vector2 = control[mini(k + 2, control.size() - 1)]
		for i in 24:
			var t := i / 24.0
			line.append(0.5 * (2.0 * p1 + (p2 - p0) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t * t
				+ (3.0 * p1 - p0 - 3.0 * p2 + p3) * t * t * t))
	line.append(control[control.size() - 1])
	var total := 0.0
	for k in line.size() - 1:
		total += line[k].distance_to(line[k + 1])
	var at := 0.0
	var walked := 0.0
	for k in line.size() - 1:
		var seg := line[k].distance_to(line[k + 1])
		while at <= walked + seg and seg > 0.0:
			var p := line[k].lerp(line[k + 1], (at - walked) / seg)
			var right := (line[k + 1] - line[k]).normalized().orthogonal()
			var env := smoothstep(0.0, 70.0, at) * smoothstep(0.0, 90.0, total - at)
			p += right * (7.0 * sin(at / 27.0) + 2.5 * sin(at / 11.0 + 1.3)) * env
			points.append(Vector3(p.x, 0.0, p.y))
			at += STEP
		walked += seg


## Every point of every road and trail, by cell: Vector3 and half width.
func _road_cells(gen: WorldGen) -> Dictionary:
	var cells := {}
	for ri in gen.roads.size():
		var rd := gen.roads[ri]
		for k in rd.points.size():
			var p := rd.points[k]
			var c := Vector2i(floori(p.x / CELL), floori(p.z / CELL))
			if not cells.has(c):
				cells[c] = []
			(cells[c] as Array).append([p, rd.half_width, ri, k])
	return cells


## The nearest road to (x, z): [distance from its edge, its height, road, point], or [].
func _road_near(cells: Dictionary, x: float, z: float) -> Array:
	var best := []
	var bd := INF
	var cx := floori(x / CELL)
	var cz := floori(z / CELL)
	for a in range(-1, 2):
		for b in range(-1, 2):
			for e: Array in cells.get(Vector2i(cx + a, cz + b), []):
				var p: Vector3 = e[0]
				var d := Vector2(p.x - x, p.z - z).length() - float(e[1])
				if d < bd:
					bd = d
					best = [d, p.y, e[2], e[3]]
	return best


## The water's height: under the ground it runs through, under every road that
## crosses, never rising on the way down, and level with the lake at the end.
func _surface(gen: WorldGen, roads: Dictionary) -> void:
	var n := points.size()
	var cap := PackedFloat32Array()
	cap.resize(n)
	var at_ground := PackedFloat32Array()
	var found := {}      # road index -> [distance, point of the course, point of the road]
	mouth = -1
	for i in n:
		var p := points[i]
		var dir := points[mini(i + 1, n - 1)] - points[maxi(i - 1, 0)]
		var right := dir.cross(Vector3.UP).normalized() * half
		var ground := minf(gen.height_at(p.x, p.z), minf(gen.height_at(p.x + right.x, p.z + right.z), gen.height_at(p.x - right.x, p.z - right.z)))
		cap[i] = ground - 0.7
		at_ground.append(gen.height_at(p.x, p.z))
		var r := _road_near(roads, p.x, p.z)
		if not r.is_empty() and float(r[0]) < half + 3.0:
			cap[i] = minf(cap[i], float(r[1]) - UNDER)
			var key := "%d:%d" % [int(r[2]), int(i / 24)]
			if float(r[0]) < 1.0 and (not found.has(key) or float(r[0]) < float(found[key][0])):
				found[key] = [float(r[0]), i, int(r[3]), int(r[2])]
		if mouth < 0 and i > 40 and gen.lake_distance(p.x, p.z) < 0.98 and gen.height_at(p.x, p.z) < 0.3:
			mouth = i
	if mouth < 0:
		mouth = n - 1
	var at_points := found.values()
	at_points.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	for e: Array in at_points:       # the closest first; one bridge per crossing
		var rd := gen.roads[int(e[3])]
		if not crossings.any(func(c: Dictionary) -> bool: return int(c.road) == int(e[3]) and absi(int(c.i) - int(e[1])) < 24):
			crossings.append({road = int(e[3]), s = rd.s_of(int(e[2])), i = int(e[1])})
	# Falling only, then eased so that the steps do not show.
	var y := PackedFloat32Array()
	y.resize(n)
	var low := cap[0]
	for i in n:
		low = minf(low, cap[i])
		y[i] = low
	var eased := y.duplicate()
	for i in range(1, n - 1):
		var sum := 0.0
		var k := 0
		var r := mini(4, mini(i, n - 1 - i))      # evenly around i, or the ends would be dug in
		for j in range(i - r, i + r + 1):
			sum += y[j]
			k += 1
		eased[i] = sum / k
	low = eased[0]
	for i in n:
		low = minf(low, minf(eased[i], cap[i]))
		points[i].y = maxf(0.0, minf(low, (mouth - i) * STEP * 0.14))      # down to the lake at the end
	# A boat can run rapids, not fall off a cliff: where the land drops away the
	# water cuts back into it and leaves a gorge.
	for i in range(mini(mouth, n - 1) - 1, -1, -1):
		points[i].y = minf(points[i].y, points[i + 1].y + STEP * STEEPEST)
	for i in mouth - 20:
		cut = maxf(cut, at_ground[i] - points[i].y)
	n = mini(n, mouth + 14)
	points.resize(n)
	wild.resize(n)
	for i in n:
		var drop := points[maxi(i - 3, 0)].y - points[mini(i + 3, n - 1)].y
		wild[i] = clampf(0.3 + drop / (6.0 * STEP) * 9.0, 0.5, 1.0) * smoothstep(0.0, 8.0, float(mouth - i))
		var c := Vector2i(floori(points[i].x / CELL), floori(points[i].z / CELL))
		if not _cells.has(c):
			_cells[c] = []
		(_cells[c] as Array).append(i)


func _carve(gen: WorldGen, roads: Dictionary) -> void:
	var res := WorldGen.FRES
	var step := WorldGen.FSTEP
	var reach := half + REACH
	var near := {}      # grid node -> Vector2(distance to the course, water height there)
	for i in points.size() - 1:
		var a := Vector2(points[i].x, points[i].z)
		var b := Vector2(points[i + 1].x, points[i + 1].z)
		var ab := b - a
		var l2 := maxf(ab.length_squared(), 1e-6)
		for j in range(maxi(0, int((minf(a.y, b.y) - reach + WorldGen.HALF) / step)), mini(res, int((maxf(a.y, b.y) + reach + WorldGen.HALF) / step) + 1)):
			for k in range(maxi(0, int((minf(a.x, b.x) - reach + WorldGen.HALF) / step)), mini(res, int((maxf(a.x, b.x) + reach + WorldGen.HALF) / step) + 1)):
				var q := Vector2(-WorldGen.HALF + k * step, -WorldGen.HALF + j * step)
				var t := clampf((q - a).dot(ab) / l2, 0.0, 1.0)
				var d := q.distance_to(a + ab * t)
				var at := j * res + k
				if d < reach and (not near.has(at) or d < (near[at] as Vector2).x):
					near[at] = Vector2(d, lerpf(points[i].y, points[i + 1].y, t))
	mask.resize(res * res)
	mask.fill(0)
	for at: int in near:
		var d: float = (near[at] as Vector2).x
		var wy: float = (near[at] as Vector2).y
		var x := -WorldGen.HALF + (at % res) * step
		var z := -WorldGen.HALF + int(at / res) * step
		var h := gen.fine_heights[at]
		var road := _road_near(roads, x, z)
		var on_road := not road.is_empty() and float(road[0]) < 4.0
		if d <= half:
			var bed := wy - 0.35 - DEPTH * (1.0 - pow(d / half, 2.0))
			h = minf(h, bed) if wy < 0.3 else bed
		elif not on_road:
			if d < half + 2.5 and wy > 0.3:
				h = clampf(h, wy + 0.25, wy + 0.25 + (d - half) * 0.6)
			else:
				h = minf(h, lerpf(wy + 1.75 + maxf(d - half - 2.5, 0.0) * 0.55, h, smoothstep(half + 8.0, reach, d)))
		gen.fine_heights[at] = h
		if not on_road or d <= half:
			mask[at] = int(255.0 * (1.0 - smoothstep(half + 0.5, half + 6.0, d)))


# --- Questions ----------------------------------------------------------------------

## Whether (x, z) is within `margin` of the water.
func near(x: float, z: float, margin := 0.0) -> bool:
	var cx := floori(x / CELL)
	var cz := floori(z / CELL)
	var r := half + margin
	for a in range(-1, 2):
		for b in range(-1, 2):
			for i: int in _cells.get(Vector2i(cx + a, cz + b), []):
				if Vector2(points[i].x - x, points[i].z - z).length_squared() < r * r:
					return true
	return false


## Unit vector across the river at point i, to the right going downstream.
func right_at(i: int) -> Vector3:
	var dir := points[mini(i + 1, points.size() - 1)] - points[maxi(i - 1, 0)]
	return Vector3(dir.x, 0.0, dir.z).normalized().cross(Vector3.UP)


## Where a boat or a paddler goes `d` metres down from the source: weaving
## between the boulders where the water is wild.
func line_at(d: float) -> Vector3:
	var x := clampf(d / STEP, 0.0, points.size() - 1.001)
	var i := int(x)
	var p := points[i].lerp(points[i + 1], x - i)
	return p + right_at(i) * weave(d)


func weave(d: float) -> float:
	var x := clampf(d / STEP, 0.0, points.size() - 1.001)
	return half * 0.36 * sin(d / 19.0) * clampf(wild[int(x)] * 1.6, 0.0, 1.0)


func wild_at(d: float) -> float:
	return wild[clampi(int(d / STEP), 0, wild.size() - 1)]
