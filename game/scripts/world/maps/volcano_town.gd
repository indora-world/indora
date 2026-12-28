# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name VolcanoTown
extends RefCounted
## The fishing town under the fissure, on the south-east coast of the fire-and-ice
## map. On the lava field above it a fissure is erupting from a row of spatter
## cones; the lava runs along the outside of the earthen walls that shield the
## town and pours into the sea. An older flow crossed the road below the power
## plant: the road was rebuilt over it as a gravel track, and the old asphalt runs
## into the lava on both sides. The ground has torn through the town: cracks run
## across gardens and streets, steel plates bridge them on the main road. Up the
## road, a geothermal power plant with its pipelines and a milky-blue spa lagoon
## in the black lava. The road "harbour" leaves the ring road, passes all that,
## threads through a gap in the wall into the town, runs along the harbour and
## follows the coast west to the beach road.
##
## Land, road and placement here (features.town); VolcanoTownDress builds it.

const FISS_A := Vector2(1180.0, 640.0)
const FISS_B := Vector2(1430.0, 800.0)
const PLANT := Vector2(990.0, 465.0)
const SPA := Vector2(880.0, 548.0)
const TOWN := Vector2(1110.0, 990.0)
const GATE := Vector2(1030.0, 866.0)
const BASIN_X := Vector2(1012.0, 1148.0)
## The earthen wall round the north and east of the town: west to east, then
## south to the shore. The town lies on its right-hand side.
const WALL: Array[Vector2] = [Vector2(885.0, 842.0), Vector2(960.0, 856.0), Vector2(1040.0, 866.0), Vector2(1150.0, 872.0),
	Vector2(1265.0, 882.0), Vector2(1355.0, 930.0), Vector2(1418.0, 1015.0), Vector2(1448.0, 1100.0), Vector2(1464.0, 1192.0)]
## The fresh lava: capsules [from, to, radius, heat]. Heat 1 round the fissure
## (black, glowing cracks); 0.72 for the older flow across the road (cold).
const FIELD := [
	[Vector2(1180.0, 640.0), Vector2(1430.0, 800.0), 75.0, 1.0],
	[Vector2(1290.0, 730.0), Vector2(1325.0, 830.0), 60.0, 1.0],
	[Vector2(1210.0, 690.0), Vector2(1172.0, 812.0), 50.0, 1.0],
	[Vector2(1180.0, 655.0), Vector2(1010.0, 705.0), 50.0, 0.72],
	[Vector2(1010.0, 705.0), Vector2(872.0, 690.0), 44.0, 0.72],
]
## The lava river from the main vent along the outside of the wall to the shore.
const RIVER: Array[Vector2] = [Vector2(1317.5, 728.0), Vector2(1338.0, 850.0), Vector2(1392.0, 893.0), Vector2(1452.0, 975.0),
	Vector2(1488.0, 1062.0), Vector2(1504.0, 1150.0), Vector2(1512.0, 1214.0)]
## Spatter cones along the fissure: [position 0..1 along it, radius, height, erupting].
## The main vent (0.55) is where the river starts.
const CONES := [[0.04, 16.0, 5.0, false], [0.18, 20.0, 8.0, false], [0.33, 24.0, 10.0, false], [0.55, 34.0, 16.0, true],
	[0.7, 22.0, 9.0, false], [0.82, 27.0, 12.0, true], [0.96, 15.0, 5.0, false]]
## The spa lagoon: discs [offset from SPA, radius].
const SPA_DISCS := [[Vector2(0.0, 0.0), 26.0], [Vector2(-22.0, 14.0), 17.0], [Vector2(26.0, -8.0), 20.0], [Vector2(6.0, 27.0), 16.0],
	[Vector2(-10.0, -24.0), 15.0]]
const WALL_COLS := [[Color(0.93, 0.93, 0.9), 5.0, false], [Color(0.78, 0.79, 0.78), 2.0, false], [Color(0.92, 0.86, 0.72), 2.0, false],
	[Color(0.95, 0.84, 0.5), 1.0, false], [Color(0.66, 0.15, 0.11), 1.2, true], [Color(0.24, 0.41, 0.62), 1.0, true],
	[Color(0.34, 0.54, 0.42), 0.8, true], [Color(0.86, 0.62, 0.3), 0.6, true]]
const ROOF_COLS := [[Color(0.62, 0.15, 0.1), 4.0], [Color(0.2, 0.21, 0.22), 3.0], [Color(0.2, 0.42, 0.3), 2.0], [Color(0.2, 0.32, 0.52), 1.0],
	[Color(0.45, 0.24, 0.14), 2.0], [Color(0.08, 0.08, 0.09), 1.0]]


# --- Geometry helpers ---------------------------------------------------------------

static func _seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-6), 0.0, 1.0)
	return p.distance_to(a + ab * t)


static func _poly_dist(p: Vector2, poly: Array) -> float:
	var best := INF
	for k in poly.size() - 1:
		best = minf(best, _seg_dist(p, poly[k], poly[k + 1]))
	return best


## True on the town's side of the wall (near it).
static func town_side(p: Vector2) -> bool:
	if p.x < 860.0 or p.x > 1500.0 or p.y < 820.0 or p.y > 1300.0:
		return false
	var best := INF
	var cross := 0.0
	for k in WALL.size() - 1:
		var a: Vector2 = WALL[k]
		var b: Vector2 = WALL[k + 1]
		var d := _seg_dist(p, a, b)
		if d < best:
			best = d
			cross = (b - a).cross(p - a)
	return cross > 0.0


## How much fresh lava covers (x, z) (0..1) and its heat (see FIELD).
static func field(gen: WorldGen, x: float, z: float) -> Vector2:
	var p := Vector2(x, z)
	var warp := 0.7 * gen._warp.get_noise_2d(x * 0.9, z * 0.9) + 0.3 * gen._warp.get_noise_2d(x * 2.6 + 70.0, z * 2.6)
	var best := Vector2.ZERO
	for f: Array in FIELD:
		var r := float(f[2]) * (1.0 + 0.3 * warp)
		var m := clampf((1.0 - _seg_dist(p, f[0], f[1]) / r) * 4.0, 0.0, 1.0)
		if m > best.x:
			best = Vector2(m, float(f[3]))
	if best.x > 0.0 and town_side(p):
		best.x = 0.0
	return best


static func _cone_pos(c: Array) -> Vector2:
	return FISS_A.lerp(FISS_B, float(c[0]))


## Levels the render grid to y within `radius` (blending out over `blend`),
## never within `guard` metres of a road.
static func _level(gen: WorldGen, p: Vector2, y: float, radius: float, blend: float, guard := 12.0) -> void:
	var reach := radius + blend
	var i0 := maxi(0, int((p.x - reach + WorldGen.HALF) / WorldGen.FSTEP))
	var i1 := mini(WorldGen.FRES - 1, int((p.x + reach + WorldGen.HALF) / WorldGen.FSTEP) + 1)
	var j0 := maxi(0, int((p.y - reach + WorldGen.HALF) / WorldGen.FSTEP))
	var j1 := mini(WorldGen.FRES - 1, int((p.y + reach + WorldGen.HALF) / WorldGen.FSTEP) + 1)
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			var q := Vector2(-WorldGen.HALF + i * WorldGen.FSTEP, -WorldGen.HALF + j * WorldGen.FSTEP)
			var w := (1.0 - smoothstep(radius, reach, q.distance_to(p))) * smoothstep(guard - 3.0, guard + 3.0, gen.road_distance(q.x, q.y))
			if w > 0.0:
				var k := j * WorldGen.FRES + i
				gen.fine_heights[k] = lerpf(gen.fine_heights[k], y, w)


static func _mean_height(gen: WorldGen, p: Vector2, r: float) -> float:
	var y := gen.height_at(p.x, p.y)
	for k in 8:
		var a := k * TAU / 8.0
		y += gen.height_at(p.x + cos(a) * r, p.y + sin(a) * r)
	return y / 9.0


static func _resample(poly: Array, step: float) -> Array[Vector2]:
	var out: Array[Vector2] = [poly[0]]
	for k in range(1, poly.size()):
		var a: Vector2 = poly[k - 1]
		var b: Vector2 = poly[k]
		var n := maxi(1, int(a.distance_to(b) / step))
		for i in range(1, n + 1):
			out.append(a.lerp(b, float(i) / n))
	return out


## Unit vector to the right of road rd at distance s (ground plan).
static func _right(rd: WorldGen.Road, s: float) -> Vector2:
	var t := rd.sample(s + 3.0) - rd.sample(s - 3.0)
	var f := Vector2(t.x, t.z).normalized()
	return Vector2(-f.y, f.x)


static func _at(rd: WorldGen.Road, s: float) -> Vector2:
	var p := rd.sample(s)
	return Vector2(p.x, p.z)


# --- Before the roads -----------------------------------------------------------------

## What the road search must keep off, and the lava river (before the lava carve).
static func reserve(gen: WorldGen) -> void:
	for f: Array in FIELD:
		if float(f[3]) > 0.9:
			_block_line(gen, [f[0], f[1]], float(f[2]) + 20.0)
	_block_line(gen, RIVER, 45.0)
	gen.block_disc(PLANT, 90.0)
	gen.block_disc(SPA, 55.0)
	_block_line(gen, WALL, 16.0, GATE, 26.0)
	for x: float in [1020.0, 1050.0, 1080.0, 1110.0, 1140.0]:
		gen.block_disc(Vector2(x, 1150.0), 38.0)
	# The river: from the main vent along the wall, stopping short of the shore
	# (the dress lets it steam into the sea there).
	var pts := PackedVector3Array()
	var line := _resample(RIVER, 4.0)
	for k in line.size():
		var p: Vector2 = line[k]
		var wob := gen._warp.get_noise_1d(k * 0.5 + 300.0) * 3.0
		var n := (line[mini(k + 1, line.size() - 1)] - line[maxi(k - 1, 0)]).normalized()
		p += Vector2(-n.y, n.x) * wob
		if VolcanoMap.coast_z(gen, p.x) - p.y < 38.0:
			break
		pts.append(Vector3(p.x, gen.height_at(p.x, p.y), p.y))
	gen.features.lava.append(pts)
	gen.features.town_river = gen.features.lava.size() - 1


static func _block_line(gen: WorldGen, poly: Array, radius: float, free_at := Vector2.INF, free_r := 0.0) -> void:
	for p: Vector2 in _resample(poly, 6.0):
		if free_at != Vector2.INF and p.distance_to(free_at) < free_r:
			continue
		gen.block_disc(p, radius)


## The road from the ring road past the plant and the lagoon, over the old flow,
## through the gap in the wall, down the main street to the harbour and west
## along the coast to the beach road.
static func road(gen: WorldGen) -> void:
	var ci := gen.road_index("coast")
	if ci < 0:
		return
	var ring := gen.roads[0]
	var coast := gen.roads[ci]
	var ka := gen.nearest_index(ring, Vector2(690.0, 330.0))
	var kb := gen.nearest_index(coast, Vector2(418.0, 850.0))
	ka = gen._flattest(ring, ka - 12, ka + 12)
	kb = gen._flattest(coast, kb - 12, kb + 12)
	var goals: Array[Vector2] = [Vector2(812.0, 560.0), Vector2(925.0, 712.0), GATE + Vector2(-16.0, -34.0), GATE + Vector2(16.0, 34.0),
		Vector2(1098.0, 990.0), Vector2(1110.0, 1066.0), Vector2(1030.0, 1093.0), Vector2(880.0, 1096.0), Vector2(640.0, 1082.0)]
	var p0 := Vector2(ring.points[ka].x, ring.points[ka].z)
	var pe := Vector2(coast.points[kb].x, coast.points[kb].z)
	var out := gen._normal_on(ring, ka, goals[0])
	var back := gen._normal_on(coast, kb, goals[goals.size() - 1])
	goals.append(pe + back * 50.0)
	var plan := gen._search_plan(p0, out, goals, gen._blocked_mask([p0, pe], 90.0, 40.0), 0.04, [pe + back * 24.0, pe])
	if plan.size() < 8:
		push_warning("VolcanoTown: no harbour road found")
		return
	var rd := gen._make_branch("harbour", plan, ring.points[ka].y, coast.points[kb].y, WorldGen.MAX_GRADE)
	rd.joins = [{end = 0, road = 0, s = ring.s_of(ka)}, {end = 1, road = ci, s = coast.s_of(kb)}]
	gen.roads.append(rd)


# --- After the road carve ---------------------------------------------------------------

## The land of the district and everything the dress needs, in features.town.
static func shape(gen: WorldGen) -> void:
	var ri := gen.road_index("harbour")
	if ri < 0:
		return
	var rd := gen.roads[ri]
	var rng := RandomNumberGenerator.new()
	rng.seed = 4711
	var t := {}
	# Where the road crosses the old flow (rebuilt as gravel over the lava).
	var s_in := -1.0
	var s_out := -1.0
	var s := 0.0
	while s < rd.length:
		var p := _at(rd, s)
		var f := field(gen, p.x, p.y)
		if f.x > 0.3 and f.y < 0.9:
			if s_in < 0.0:
				s_in = s
			s_out = s
		s += 2.0
	t.gravel = Vector2(s_in - 25.0, s_out + 25.0) if s_in >= 0.0 else Vector2(-1.0, -1.0)
	var s_gate := rd.curve.get_closest_offset(Vector3(GATE.x, gen.height_at(GATE.x, GATE.y), GATE.y))
	t.s_gate = s_gate
	var s_end := rd.length
	s = s_gate
	while s < rd.length:
		var p := _at(rd, s)
		if p.x < 960.0 and p.y > 1040.0:
			s_end = s
			break
		s += 4.0
	t.s_end = s_end
	if s_in >= 0.0:
		_old_road(gen, rd, t, s_in, s_out)
	_lava_field(gen)
	_cones(gen, t)
	_walls(gen, rd, t)
	_spa(gen, t)
	_plant(gen, rd, t, rng)
	_harbour(gen, rd, t)
	_cracks(gen, rd, t)
	_streets_and_houses(gen, rd, t, rng)
	_pipes(gen, rd, t, s_in, s_out)
	gen.features.town = t
	gen.features.clear = [[TOWN + Vector2(40.0, 10.0), 270.0], [PLANT, 140.0], [SPA, 85.0]]


## The old asphalt where the new gravel road leaves its line: it bends away and
## vanishes under the lava front, on both sides of the flow (heights before the lava).
static func _old_road(gen: WorldGen, rd: WorldGen.Road, t: Dictionary, s_in: float, s_out: float) -> void:
	var sp := rd.curve.get_closest_offset(Vector3(PLANT.x, 0.0, PLANT.y))
	var side := signf(_right(rd, sp).dot(PLANT - _at(rd, sp)))
	var stubs: Array = []
	for end: Array in [[s_in - 95.0, s_in + 8.0, true], [s_out - 8.0, s_out + 95.0, false]]:
		var pts := PackedVector3Array()
		var a: float = end[0]
		var b: float = end[1]
		var ss := a
		while ss <= b:
			var u := smoothstep(a, a + 70.0, ss) if bool(end[2]) else 1.0 - smoothstep(b - 70.0, b, ss)
			var p := _at(rd, ss) + _right(rd, ss) * side * (6.0 + 9.0 * u)
			pts.append(Vector3(p.x, gen.height_at(p.x, p.y), p.y))
			ss += 3.0
		stubs.append(pts)
	t.stubs = stubs


## Raises the fresh lava: a rough sheet a few metres thick with a steep front,
## kept off the road (which runs through it in a shallow cutting).
static func _lava_field(gen: WorldGen) -> void:
	var i0 := int((800.0 + WorldGen.HALF) / WorldGen.FSTEP)
	var i1 := int((1580.0 + WorldGen.HALF) / WorldGen.FSTEP)
	var j0 := int((540.0 + WorldGen.HALF) / WorldGen.FSTEP)
	var j1 := int((960.0 + WorldGen.HALF) / WorldGen.FSTEP)
	for j in range(j0, j1 + 1):
		var z := -WorldGen.HALF + j * WorldGen.FSTEP
		for i in range(i0, i1 + 1):
			var x := -WorldGen.HALF + i * WorldGen.FSTEP
			var f := field(gen, x, z)
			if f.x <= 0.0:
				continue
			var keep := smoothstep(6.5, 12.0, gen.road_distance(x, z))
			if keep <= 0.0:
				continue
			var rough := absf(gen._detail.get_noise_2d(x * 4.0, z * 4.0)) * 1.7 + 0.5 * gen._detail.get_noise_2d(x * 11.0, z * 11.0)
			gen.fine_heights[j * WorldGen.FRES + i] += (2.3 * smoothstep(0.0, 0.2, f.x) + rough * smoothstep(0.0, 0.35, f.x)) * keep


## Spatter cones along the fissure, each with a crater; the main vent is
## breached towards the river.
static func _cones(gen: WorldGen, t: Dictionary) -> void:
	var river_dir := (RIVER[1] - RIVER[0]).normalized()
	var cones: Array = []
	for c: Array in CONES:
		var at := _cone_pos(c)
		var big := float(c[1])
		var hgt := float(c[2])
		var main := absf(float(c[0]) - 0.55) < 0.01
		var cr := big * 0.32
		var rim := hgt * pow(1.0 - cr / big, 1.3)
		var floor_add := rim - hgt * 0.55
		var i0 := maxi(0, int((at.x - big + WorldGen.HALF) / WorldGen.FSTEP))
		var i1 := mini(WorldGen.FRES - 1, int((at.x + big + WorldGen.HALF) / WorldGen.FSTEP) + 1)
		var j0 := maxi(0, int((at.y - big + WorldGen.HALF) / WorldGen.FSTEP))
		var j1 := mini(WorldGen.FRES - 1, int((at.y + big + WorldGen.HALF) / WorldGen.FSTEP) + 1)
		var base := gen.height_at(at.x, at.y)
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				var q := Vector2(-WorldGen.HALF + i * WorldGen.FSTEP, -WorldGen.HALF + j * WorldGen.FSTEP)
				var d := q.distance_to(at)
				if d >= big:
					continue
				var add := hgt * pow(1.0 - d / big, 1.3)
				if d < cr:
					add = rim - hgt * 0.55 * (1.0 - (d / cr) * (d / cr))
				if main and d > cr * 0.6 and (q - at).normalized().dot(river_dir) > 0.9:
					add = minf(add, floor_add + 0.5)   # the breach the river leaves by
				add *= 0.88 + 0.24 * (gen._detail.get_noise_2d(q.x * 6.0, q.y * 6.0) * 0.5 + 0.5)
				var k := j * WorldGen.FRES + i
				gen.fine_heights[k] = maxf(gen.fine_heights[k], base + add)
		cones.append({pos = Vector3(at.x, base + floor_add, at.y), radius = big, crater = cr, rim = base + rim, active = bool(c[3]), main = main})
	t.cones = cones
	# The river runs out of the breach: its heights again.
	var ri: int = gen.features.get("town_river", -1)
	if ri >= 0:
		var flow: PackedVector3Array = gen.features.lava[ri]
		for k in flow.size():
			flow[k].y = gen.height_at(flow[k].x, flow[k].z)
		gen.features.lava[ri] = flow


## The wall, cut where the road passes: the two ends turn and run alongside the
## road for a stretch (one outside, one inside), so lava cannot pour straight in.
static func _walls(gen: WorldGen, rd: WorldGen.Road, t: Dictionary) -> void:
	var road2: Array[Vector2] = []
	for p in rd.points:
		road2.append(Vector2(p.x, p.z))
	var runs: Array = []
	var cur: Array[Vector2] = []
	for p: Vector2 in _resample(WALL, 3.0):
		var near := INF
		for q: Vector2 in road2:
			near = minf(near, p.distance_squared_to(q))
		if sqrt(near) < 24.0:
			if cur.size() > 1:
				runs.append(cur)
			cur = []
		else:
			cur.append(p)
	if cur.size() > 1:
		runs.append(cur)
	for i in runs.size() - 1:
		# Gap between runs[i] (ends at it) and runs[i + 1] (starts at it).
		var e: Vector2 = (runs[i] as Array)[(runs[i] as Array).size() - 1]
		var se := rd.curve.get_closest_offset(Vector3(e.x, gen.height_at(e.x, e.y), e.y))
		var side := signf(_right(rd, se).dot(e - _at(rd, se)))
		for a in range(0, 46, 4):
			(runs[i] as Array).append(_at(rd, se - a) + _right(rd, se - a) * side * 19.0)
		var b: Vector2 = (runs[i + 1] as Array)[0]
		var sb := rd.curve.get_closest_offset(Vector3(b.x, gen.height_at(b.x, b.y), b.y))
		var side_b := signf(_right(rd, sb).dot(b - _at(rd, sb)))
		var arm: Array[Vector2] = []
		for a in range(44, -1, -4):
			arm.append(_at(rd, sb + a) + _right(rd, sb + a) * side_b * 19.0)
		arm.append_array(runs[i + 1])
		runs[i + 1] = arm
	t.walls = runs


## The spa lagoon: a level pad dug into a milky pool of rounded lobes.
static func _spa(gen: WorldGen, t: Dictionary) -> void:
	var y := _mean_height(gen, SPA, 35.0)
	_level(gen, SPA, y, 58.0, 22.0)
	var discs: Array = []
	for d: Array in SPA_DISCS:
		discs.append([SPA + (d[0] as Vector2), float(d[1])])
	var reach := 80.0
	var i0 := int((SPA.x - reach + WorldGen.HALF) / WorldGen.FSTEP)
	var i1 := int((SPA.x + reach + WorldGen.HALF) / WorldGen.FSTEP)
	var j0 := int((SPA.y - reach + WorldGen.HALF) / WorldGen.FSTEP)
	var j1 := int((SPA.y + reach + WorldGen.HALF) / WorldGen.FSTEP)
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			var q := Vector2(-WorldGen.HALF + i * WorldGen.FSTEP, -WorldGen.HALF + j * WorldGen.FSTEP)
			var dn := INF
			for dc: Array in discs:
				dn = minf(dn, q.distance_to(dc[0]) / float(dc[1]))
			if dn < 1.15:
				gen.fine_heights[j * WorldGen.FRES + i] -= 1.8 * (1.0 - smoothstep(0.45, 1.05, dn))
	var rim := INF
	for dc: Array in discs:
		for k in 24:
			var a := TAU * k / 24.0
			var q: Vector2 = (dc[0] as Vector2) + Vector2(cos(a), sin(a)) * float(dc[1]) * 1.1
			var inside := false
			for other: Array in discs:
				if other != dc and q.distance_to(other[0]) < float(other[1]) * 1.1:
					inside = true
			if not inside:
				rim = minf(rim, gen.height_at(q.x, q.y))
	t.spa = {pos = Vector3(SPA.x, y, SPA.y), level = rim - 0.15, discs = discs}


## The plant's level yard and its wells on the lava round it.
static func _plant(gen: WorldGen, rd: WorldGen.Road, t: Dictionary, rng: RandomNumberGenerator) -> void:
	var y := _mean_height(gen, PLANT, 40.0)
	_level(gen, PLANT, y, 62.0, 22.0)
	var sp := rd.curve.get_closest_offset(Vector3(PLANT.x, y, PLANT.y))
	var to_road := (_at(rd, sp) - PLANT).normalized()
	t.plant = {pos = Vector3(PLANT.x, y, PLANT.y), yaw = atan2(to_road.x, to_road.y)}
	var wells: Array = []
	var a0 := rng.randf() * TAU
	for k in 9:
		var a := a0 + k * TAU / 9.0
		var p := PLANT + Vector2(cos(a), sin(a)) * rng.randf_range(140.0, 200.0)
		if gen.road_distance(p.x, p.y) < 45.0 or p.distance_to(SPA) < 95.0 or field(gen, p.x, p.y).x > 0.0:
			continue
		if gen.normal_at(p.x, p.y).y < 0.95 or wells.size() >= 4:
			continue
		var wy := _mean_height(gen, p, 6.0)
		_level(gen, p, wy, 7.0, 6.0)
		wells.append(Vector3(p.x, wy, p.y))
	t.wells = wells


## The harbour: a basin dug behind a quay along the road, two breakwaters of
## rock enclosing it, a light at each head.
static func _harbour(gen: WorldGen, rd: WorldGen.Road, t: Dictionary) -> void:
	# Quay line: 15 m seaward of the road centre along the harbour front.
	var quay := PackedVector3Array()
	var x := BASIN_X.x
	while x <= BASIN_X.y + 0.1:
		var rz := -INF
		for p in rd.points:
			if absf(p.x - x) < 4.0 and p.z > 1040.0:
				rz = maxf(rz, p.z)
		var qz := maxf(rz + 15.0, 1104.0) if rz > -INF else 1108.0
		quay.append(Vector3(x, gen.height_at(x, qz - 3.0), qz))
		x += 4.0
	var i0 := int((BASIN_X.x + WorldGen.HALF) / WorldGen.FSTEP)
	var i1 := int((BASIN_X.y + WorldGen.HALF) / WorldGen.FSTEP)
	for i in range(i0, i1 + 1):
		var xx := -WorldGen.HALF + i * WorldGen.FSTEP
		var qi := clampi(roundi((xx - BASIN_X.x) / 4.0), 0, quay.size() - 1)
		var qz := quay[qi].z
		var corner := minf(xx - BASIN_X.x, BASIN_X.y - xx)
		for j in range(int((qz + WorldGen.HALF) / WorldGen.FSTEP), int((1250.0 + WorldGen.HALF) / WorldGen.FSTEP) + 1):
			var zz := -WorldGen.HALF + j * WorldGen.FSTEP
			if zz < qz + maxf(0.0, 10.0 - corner):
				continue
			var k := j * WorldGen.FRES + i
			gen.fine_heights[k] = minf(gen.fine_heights[k], -4.5)
	var arms: Array = []
	for arm: Array in [[Vector2(1004.0, 1130.0), Vector2(1010.0, 1196.0), Vector2(1036.0, 1230.0), Vector2(1060.0, 1240.0)],
			[Vector2(1156.0, 1130.0), Vector2(1152.0, 1200.0), Vector2(1126.0, 1234.0), Vector2(1100.0, 1246.0)]]:
		var line := _resample(arm, 2.0)
		var reach := 16.0
		var lo := Vector2(INF, INF)
		var hi := -lo
		for p: Vector2 in line:
			lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
			hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
		for j in range(int((lo.y - reach + WorldGen.HALF) / WorldGen.FSTEP), int((hi.y + reach + WorldGen.HALF) / WorldGen.FSTEP) + 2):
			for i in range(int((lo.x - reach + WorldGen.HALF) / WorldGen.FSTEP), int((hi.x + reach + WorldGen.HALF) / WorldGen.FSTEP) + 2):
				var q := Vector2(-WorldGen.HALF + i * WorldGen.FSTEP, -WorldGen.HALF + j * WorldGen.FSTEP)
				var d := _poly_dist(q, line)
				if d < reach:
					var k := j * WorldGen.FRES + i
					gen.fine_heights[k] = maxf(gen.fine_heights[k], 2.4 - 0.55 * d)
		var crest := PackedVector3Array()
		for p: Vector2 in line:
			crest.append(Vector3(p.x, 2.4, p.y))
		arms.append(crest)
	t.harbour = {quay = quay, arms = arms, lights = [arms[0][arms[0].size() - 1], arms[1][arms[1].size() - 1]]}


## Two cracks (a sunken strip between them) across the town; steel plates where
## they cross the main road.
static func _cracks(gen: WorldGen, rd: WorldGen.Road, t: Dictionary) -> void:
	var c0 := gen.nearest_index(rd, Vector2(1100.0, 985.0))
	var cp := Vector2(rd.points[c0].x, rd.points[c0].z)
	var tan := Vector2(rd.points[c0 + 2].x - rd.points[c0 - 2].x, rd.points[c0 + 2].z - rd.points[c0 - 2].z).normalized()
	var dir := tan.rotated(deg_to_rad(62.0))
	var nrm := Vector2(-dir.y, dir.x)
	var lines: Array = []
	var plates: Array = []
	for off: float in [-15.0, 15.0]:
		var line := PackedVector3Array()
		for a in range(-240, 241, 2):
			var q := cp + dir * a + nrm * (off + 1.4 * gen._warp.get_noise_1d(a * 0.9 + off * 10.0) + 0.35 * gen._detail.get_noise_1d(a * 3.0 + off))
			var ok := town_side(q) and VolcanoMap.coast_z(gen, q.x) - q.y > 35.0 and _poly_dist(q, WALL) > 16.0
			ok = ok and not (q.x > BASIN_X.x - 12.0 and q.x < BASIN_X.y + 12.0 and q.y > 1095.0)
			if not ok:
				if line.size() > 6:
					lines.append(line)
				line = PackedVector3Array()
				continue
			var w := 0.3 + 1.3 * smoothstep(-0.3, 0.6, gen._warp.get_noise_1d(a * 0.4 + off * 3.0))
			line.append(Vector3(q.x, w, q.y))
		if line.size() > 6:
			lines.append(line)
		# Where it crosses the road.
		var prev := INF
		for k in rd.points.size():
			var q := Vector2(rd.points[k].x, rd.points[k].z)
			if q.distance_to(cp) > 260.0:
				prev = INF
				continue
			var lat := (q - cp).dot(nrm) - off
			var real := town_side(q) and VolcanoMap.coast_z(gen, q.x) - q.y > 35.0 and absf((q - cp).dot(dir)) < 235.0
			if prev != INF and signf(lat) != signf(prev) and plates.size() < 4 and real:
				plates.append(rd.s_of(k))
			prev = lat
	t.cracks = lines
	t.plates = plates
	# The strip between them sinks (not under the road).
	var reach := 250.0
	var i0 := int((cp.x - reach + WorldGen.HALF) / WorldGen.FSTEP)
	var i1 := int((cp.x + reach + WorldGen.HALF) / WorldGen.FSTEP)
	var j0 := int((cp.y - reach + WorldGen.HALF) / WorldGen.FSTEP)
	var j1 := int((cp.y + reach + WorldGen.HALF) / WorldGen.FSTEP)
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			var q := Vector2(-WorldGen.HALF + i * WorldGen.FSTEP, -WorldGen.HALF + j * WorldGen.FSTEP)
			var along := (q - cp).dot(dir)
			var lat := absf((q - cp).dot(nrm))
			if lat > 15.0 or absf(along) > 240.0 or not town_side(q) or gen.height_at(q.x, q.y) < 2.0:
				continue
			var sink := 0.6 * (1.0 - smoothstep(13.0, 15.0, lat)) * (1.0 - smoothstep(200.0, 240.0, absf(along)))
			gen.fine_heights[j * WorldGen.FRES + i] -= sink * smoothstep(6.5, 11.0, gen.road_distance(q.x, q.y))
	t.graben = {centre = cp, dir = dir, half = 15.0}


## Side streets off the main road and houses along all of them; a fish factory
## at the harbour.
static func _streets_and_houses(gen: WorldGen, rd: WorldGen.Road, t: Dictionary, rng: RandomNumberGenerator) -> void:
	var s_gate: float = t.s_gate
	var s_end: float = t.s_end
	var walls: Array = t.walls
	var streets: Array = []      # PackedVector3Array centre lines (y: surface)
	var flat: Array = []         # the same as Array[Vector2] for distance tests
	var houses: Array = []
	var g: Dictionary = t.graben
	# The fish factory beside the basin, facing the water (first: the streets keep off it).
	_try_house(gen, houses, flat, walls, g, Vector2(BASIN_X.y + 40.0, 1092.0), Vector2(-1.0, 0.0), rng, {w = 34.0, d = 18.0, storeys = 2, kind = "factory"})
	var s := s_gate + 50.0
	while s < s_end - 50.0:
		for side: float in [1.0, -1.0]:
			if rng.randf() > 0.9:
				continue
			var st := _street(gen, rd, s, side, rng.randf_range(120.0, 230.0), walls, flat, houses)
			if st.size() >= 12:
				streets.append(st)
				var f2: Array[Vector2] = []
				for p in st:
					f2.append(Vector2(p.x, p.z))
				flat.append(f2)
		s += rng.randf_range(44.0, 56.0)
	# Level each street's corridor to its profile.
	for st: PackedVector3Array in streets:
		for k in st.size():
			_level(gen, Vector2(st[k].x, st[k].z), st[k].y - 0.06, 4.6, 4.0, 7.0)
	# Along the main road.
	s = s_gate + 30.0
	while s < s_end - 8.0:
		for side: float in [1.0, -1.0]:
			var c := _at(rd, s)
			var r := _right(rd, s) * side
			var d := rng.randf_range(6.5, 9.0)
			_try_house(gen, houses, flat, walls, g, c + r * (4.6 + rng.randf_range(6.0, 8.5) + d * 0.5), -r, rng, {d = d})
		s += rng.randf_range(17.0, 23.0)
	# Along the side streets.
	for si in streets.size():
		var st: PackedVector3Array = streets[si]
		var along := rng.randf_range(10.0, 16.0)
		while along < (st.size() - 1) * 4.0 - 6.0:
			var k := int(along / 4.0)
			var a := Vector2(st[k].x, st[k].z)
			var b := Vector2(st[mini(k + 1, st.size() - 1)].x, st[mini(k + 1, st.size() - 1)].z)
			var f := (b - a).normalized()
			for side: float in [1.0, -1.0]:
				var r := Vector2(-f.y, f.x) * side
				var d := rng.randf_range(6.5, 9.0)
				_try_house(gen, houses, flat, walls, g, a + r * (3.5 + rng.randf_range(5.0, 7.5) + d * 0.5), -r, rng, {d = d, own = si})
			along += rng.randf_range(17.0, 23.0)
	t.streets = streets
	t.houses = houses


## A side street from the main road at s towards `side`; stops before walls,
## the shore, the harbour, the lava and other streets. Centre line with heights.
static func _street(gen: WorldGen, rd: WorldGen.Road, s: float, side: float, length: float, walls: Array, others: Array,
		houses: Array) -> PackedVector3Array:
	var start := rd.sample(s)
	var dir := _right(rd, s) * side
	var p := Vector2(start.x, start.z) + dir * 4.0
	var pts: Array[Vector2] = [p]
	var bend := gen._warp.get_noise_1d(s * 0.7) * 0.012
	while pts.size() * 4.0 < length:
		dir = dir.rotated(bend)
		var q := p + dir * 4.0
		var ok := town_side(q) and VolcanoMap.coast_z(gen, q.x) - q.y > 45.0 and field(gen, q.x, q.y).x <= 0.0
		ok = ok and not (q.x > BASIN_X.x - 20.0 and q.x < BASIN_X.y + 50.0 and q.y > 1085.0)
		ok = ok and gen.height_at(q.x, q.y) > 3.0
		for w: Array in walls:
			ok = ok and _poly_dist(q, w) > 24.0
		if pts.size() > 4:
			ok = ok and gen.road_distance(q.x, q.y) > 16.0
		for o: Array in others:
			ok = ok and _poly_dist(q, o) > 34.0
		for h: Dictionary in houses:
			ok = ok and q.distance_to(Vector2(h.pos.x, h.pos.z)) > float(h.r) + 8.0
		if not ok:
			break
		pts.append(q)
		p = q
	var out := PackedVector3Array()
	if pts.size() < 12:
		return out
	# Heights: the ground smoothed, starting at the road's edge level.
	var ys := PackedFloat32Array()
	for q: Vector2 in pts:
		ys.append(gen.height_at(q.x, q.y))
	for _pass in 3:
		var sm := ys.duplicate()
		for k in ys.size():
			sm[k] = (ys[maxi(k - 1, 0)] + ys[k] + ys[mini(k + 1, ys.size() - 1)]) / 3.0
		ys = sm
	var y0 := start.y + WorldGen.ROAD_LIFT - 0.03
	for k in pts.size():
		var y := lerpf(y0, ys[k], smoothstep(0.0, 4.0, float(k)))
		out.append(Vector3(pts[k].x, y, pts[k].y))
	return out


## Places a house at p facing `face` (towards its street) if it fits; levels its pad.
static func _try_house(gen: WorldGen, houses: Array, streets: Array, walls: Array, graben: Dictionary, p: Vector2, face: Vector2,
		rng: RandomNumberGenerator, opt: Dictionary) -> void:
	var w: float = opt.get("w", rng.randf_range(8.5, 12.5))
	var d: float = opt.get("d", rng.randf_range(6.5, 9.0))
	var r := 0.5 * sqrt(w * w + d * d)
	if gen.height_at(p.x, p.y) < 2.8 or not town_side(p) or field(gen, p.x, p.y).x > 0.0:
		return
	if gen.road_distance(p.x, p.y) < r + 5.0:
		return
	for wl: Array in walls:
		if _poly_dist(p, wl) < r + 13.0:
			return
	for si in streets.size():
		var need := r + 3.2 if si == int(opt.get("own", -1)) else r + 4.5
		if _poly_dist(p, streets[si]) < need:
			return
	for h: Dictionary in houses:
		if p.distance_to(Vector2(h.pos.x, h.pos.z)) < r + float(h.r) + 2.5:
			return
	var lo := INF
	var hi := -INF
	for k in 8:
		var a := k * TAU / 8.0
		var y := gen.height_at(p.x + cos(a) * r, p.y + sin(a) * r)
		lo = minf(lo, y)
		hi = maxf(hi, y)
	if hi - lo > 1.4:
		return
	var y0 := _mean_height(gen, p, r * 0.7)
	_level(gen, p, y0, r * 0.85, 4.0, 7.0)
	var factory := str(opt.get("kind", "")) == "factory"
	var wall_c := _pick(WALL_COLS, rng)
	var roof_c := _pick(ROOF_COLS, rng)
	var h := {pos = Vector3(p.x, y0, p.y), yaw = atan2(face.x, face.y), w = w, d = d, r = r,
		storeys = int(opt.get("storeys", 2 if rng.randf() < 0.22 else 1)),
		roof = 2 if factory else (0 if rng.randf() < 0.62 else 1), pitch = rng.randf_range(0.42, 0.62),
		wall = Color(0.42, 0.5, 0.56) if factory else wall_c[0], iron = true if factory else bool(wall_c[2]),
		roof_col = Color(0.22, 0.24, 0.26) if factory else roof_c[0], tilt = Vector2.ZERO, factory = factory}
	# Houses on the sunken strip lean a little.
	var gc: Vector2 = graben.centre
	var gd: Vector2 = graben.dir
	if absf((p - gc).dot(Vector2(-gd.y, gd.x))) < float(graben.half) and absf((p - gc).dot(gd)) < 230.0:
		h.tilt = Vector2(rng.randf_range(-0.05, 0.05), rng.randf_range(-0.04, 0.04))
	houses.append(h)


static func _pick(list: Array, rng: RandomNumberGenerator) -> Array:
	var total := 0.0
	for e: Array in list:
		total += float(e[1])
	var u := rng.randf() * total
	for e: Array in list:
		u -= float(e[1])
		if u <= 0.0:
			return e
	return list[0]


## Pipelines: from the wells to the plant, from the plant down along the road to
## the town (under the old flow it is cut: the lava buried it).
static func _pipes(gen: WorldGen, rd: WorldGen.Road, t: Dictionary, s_in: float, s_out: float) -> void:
	var plant: Dictionary = t.plant
	var pc := Vector2(plant.pos.x, plant.pos.z)
	var pipes: Array = []
	for wv: Vector3 in t.wells:
		var w2 := Vector2(wv.x, wv.z)
		var from := pc + (w2 - pc).normalized() * 50.0
		var mid := from.lerp(w2, 0.5) + (w2 - pc).normalized().orthogonal() * 12.0
		pipes.append(_pipe_line(gen, [from, mid, w2 + (pc - w2).normalized() * 6.0]))
	var sp := rd.curve.get_closest_offset(Vector3(pc.x, 0.0, pc.y))
	var side := -signf(_right(rd, sp).dot(pc - _at(rd, sp)))   # the far side of the road from the plant
	var runs: Array = [[sp, s_in - 14.0]] if s_in >= 0.0 else [[sp, float(t.s_gate) - 40.0]]
	if s_in >= 0.0:
		runs.append([s_out + 14.0, float(t.s_gate) - 40.0])
	for run: Array in runs:
		var pts: Array = []
		var s := float(run[0])
		while s <= float(run[1]):
			var u := fposmod(s - sp, 150.0)
			var loop := smoothstep(60.0, 63.0, u) * (1.0 - smoothstep(71.0, 74.0, u))   # expansion loop
			pts.append(_at(rd, s) + _right(rd, s) * side * (18.0 + 9.0 * loop))
			s += 2.0
		if pts.size() > 4:
			pipes.append(_pipe_line(gen, pts))
	# From the plant to the road (it goes under the road to the main line).
	var road_pt := _at(rd, sp)
	var r := _right(rd, sp)
	pipes.append(_pipe_line(gen, [pc + (road_pt - pc).normalized() * 55.0, road_pt - r * side * 11.0]))
	pipes.append(_pipe_line(gen, [road_pt + r * side * 11.0, road_pt + r * side * 18.0]))
	t.pipes = pipes


static func _pipe_line(gen: WorldGen, poly: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	var pts := _resample(poly, 2.0) if poly.size() > 1 else poly
	var ys := PackedFloat32Array()
	for p: Vector2 in pts:
		ys.append(gen.height_at(p.x, p.y) + 1.1)
	for _pass in 4:
		var sm := ys.duplicate()
		for k in ys.size():
			sm[k] = maxf((ys[maxi(k - 2, 0)] + ys[maxi(k - 1, 0)] + ys[k] + ys[mini(k + 1, ys.size() - 1)] + ys[mini(k + 2, ys.size() - 1)]) / 5.0,
				gen.height_at(pts[k].x, pts[k].y) + 0.7)
		ys = sm
	for k in pts.size():
		out.append(Vector3(pts[k].x, ys[k], pts[k].y))
	return out


# --- Ground kinds -------------------------------------------------------------------------

## Fresh lava (g) on the field and the cones, black lava round the spa lagoon,
## geothermal clay at the wells; no lava inside the walls.
static func ground(gen: WorldGen, g: PackedByteArray) -> void:
	if not gen.features.has("town"):
		return
	var t: Dictionary = gen.features.town
	var res := WorldGen.RES
	var i0 := int((760.0 + WorldGen.HALF) / WorldGen.STEP)
	var i1 := int((1600.0 + WorldGen.HALF) / WorldGen.STEP)
	var j0 := int((380.0 + WorldGen.HALF) / WorldGen.STEP)
	var j1 := int((1280.0 + WorldGen.HALF) / WorldGen.STEP)
	for j in range(j0, j1 + 1):
		var z := -WorldGen.HALF + j * WorldGen.STEP
		for i in range(i0, i1 + 1):
			var x := -WorldGen.HALF + i * WorldGen.STEP
			var p := Vector2(x, z)
			var k := (j * res + i) * 4
			if town_side(p):
				g[k + 1] = 0
				continue
			var f := field(gen, x, z)
			if f.x > 0.0:
				g[k + 1] = maxi(g[k + 1], int(f.x * f.y * 255.0))
			for c: Dictionary in t.cones:
				var d := p.distance_to(Vector2(c.pos.x, c.pos.z)) / float(c.radius)
				if d < 1.2:
					g[k + 1] = maxi(g[k + 1], int((1.0 - smoothstep(0.9, 1.2, d)) * 255.0))
			var ds := p.distance_to(SPA) / 75.0
			if ds < 1.0:
				g[k + 1] = maxi(g[k + 1], int((1.0 - smoothstep(0.55, 1.0, ds)) * 150.0))
			for wv: Vector3 in t.wells:
				var dw := p.distance_to(Vector2(wv.x, wv.z)) / 26.0
				if dw < 1.0:
					g[k + 2] = maxi(g[k + 2], int((1.0 - smoothstep(0.3, 1.0, dw)) * 200.0))
