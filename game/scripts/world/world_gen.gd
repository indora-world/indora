# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name WorldGen
extends RefCounted
## Procedural heightmap, road network and building sites of one map. The
## valley (an alpine lake basin ringed by rolling hills and mountains) is built
## here; the other maps (see WorldStyle) shape their own land and roads in
## maps/ with the same tools.

const SIZE := 4096.0
const RES := 513
const STEP := SIZE / float(RES - 1)
# Render grid: 2x finer, with rock detail on the mountains (see _refine).
const FRES := (RES - 1) * 2 + 1
const FSTEP := SIZE / float(FRES - 1)
const HALF := SIZE * 0.5
const WATER_LEVEL := 0.0
const LAKE_RX := 700.0
const LAKE_RZ := 450.0
const LAKE_CZ := -100.0
const ROAD_SPACING := 4.0
const MAX_GRADE := 9.0


## Map id (WorldStyle): which land, roads and routes.
var map := "valley"
## The lake: an ellipse (centre, radii) bent by noise (see lake_distance).
var lake_cx := 0.0
var lake_cz := LAKE_CZ
var lake_rx := LAKE_RX
var lake_rz := LAKE_RZ
## Area the water plane covers (the lake; on the coast map the sea as well).
var water_rect := Rect2(-LAKE_RX * 1.3, LAKE_CZ - LAKE_RZ * 1.3, LAKE_RX * 2.6, LAKE_RZ * 2.6)
## Map-specific things for the dressing (geysers, lava flows, waterfalls ...).
var features := {}
var river: Waterway                  # the whitewater river, made after the roads
## Places where something stands on the ground (signs, crystals ...), filled while
## the world is dressed: the rock faces keep clear of them.
var props := PackedVector3Array()
## Ground kinds on the render grid (FRES², 4 bytes each, see the map scripts);
## empty on the valley.
var ground := PackedByteArray()
var heights := PackedFloat32Array()        # gameplay grid (RES), kept in sync with fine_heights
var fine_heights := PackedFloat32Array()   # render grid (FRES)
var _road_dist := PackedFloat32Array()
var road_mask := PackedByteArray()        # 1 = road clearance, 2 = trail clearance (narrower)
var road_points := PackedVector3Array()   # centre line, ROAD_SPACING apart, closed loop
var road_curve := Curve3D.new()
var road_length := 0.0
## The road network: roads[0] is the lake loop (road_points / road_curve above);
## the others meet it, or each other, at T-junctions.
var roads: Array[Road] = []
var erosion_droplets := 120000
## Building sites: {kind, pos: Vector3, yaw: float, radius: float}, ground flattened under each.
var sites: Array[Dictionary] = []
## Trees per 64 m cell (filled by the world builder), for the soundscape.
const TREE_CELL := 64.0
var tree_counts := PackedInt32Array()

var _hills := FastNoiseLite.new()
var _mount := FastNoiseLite.new()
var _warp := FastNoiseLite.new()
var _detail := FastNoiseLite.new()


func _init(seed_value := 7, map_id := "valley") -> void:
	map = map_id
	_hills.seed = seed_value
	_hills.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_hills.frequency = 0.0011
	_hills.fractal_octaves = 4
	_mount.seed = seed_value + 1
	_mount.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_mount.frequency = 0.0008
	_mount.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_mount.fractal_octaves = 5
	_warp.seed = seed_value + 2
	_warp.frequency = 0.01
	_detail.seed = seed_value + 3
	_detail.frequency = 0.02
	_detail.fractal_octaves = 2
	_road_bumps.seed = seed_value + 9
	_road_bumps.frequency = 1.0
	_road_bumps.fractal_octaves = 2
	_forest.seed = 99
	_forest.frequency = 0.0035
	_forest.fractal_octaves = 3


func generate() -> void:
	match map:
		"volcano":
			VolcanoMap.generate(self)
		"fantasy":
			RealmMap.generate(self)
		_:
			_build_heights()
			_build_road()
			_build_network()
			_carve_road()
			_refine()
			river = Waterway.make(self)
			_place_sites()
	_slope_mouths()
	_clear_roads()


## Whether (x, z) is in the river or within `margin` of it.
func river_near(x: float, z: float, margin := 0.0) -> bool:
	return river != null and river.near(x, z, margin)


## 1.0 on the shoreline. The ellipse is bent by low-frequency noise into bays and
## headlands (at most ~18%, so the road at 1.32 keeps clear).
func lake_distance(x: float, z: float) -> float:
	var lx := (x - lake_cx) / lake_rx
	var lz := (z - lake_cz) / lake_rz
	var shore := 1.0 + 0.11 * _warp.get_noise_2d(x * 0.22, z * 0.22) + 0.06 * _warp.get_noise_2d(x * 0.7 + 50.0, z * 0.7) + 0.025 * _detail.get_noise_2d(x * 0.12, z * 0.12)
	return sqrt(lx * lx + lz * lz) / shore


func _base_height(x: float, z: float) -> float:
	match map:
		"volcano": return VolcanoMap.height(self, x, z)
		"fantasy": return RealmMap.height(self, x, z)
	var ld := lake_distance(x, z)
	var r := Vector2(x, z).length()
	# Steep-ish shore (narrow beach), then a gentle rise to the valley floor.
	var basin := clampf((ld - 1.0) * 40.0, -14.0, 3.0) + clampf((ld - 1.07) * 8.0, 0.0, 3.0)
	var hills := (_hills.get_noise_2d(x, z) * 0.5 + 0.5) * 60.0
	var hills_amt := smoothstep(1.1, 2.2, ld)
	var mount_amt := smoothstep(1150.0, 1950.0, r)
	var ridge := _mount.get_noise_2d(x, z) * 0.5 + 0.5
	var mountain := (pow(ridge, 1.6) * 560.0 + 70.0) * mount_amt
	return basin + hills * hills_amt + mountain + _detail.get_noise_2d(x, z) * 1.5


func _erosion_weight(x: float, z: float) -> float:
	match map:
		"volcano": return VolcanoMap.erosion_weight(self, x, z)
		"fantasy": return RealmMap.erosion_weight(self, x, z)
	var mount_amt := smoothstep(1150.0, 1950.0, Vector2(x, z).length())
	var hills_amt := smoothstep(1.1, 2.2, lake_distance(x, z))
	return clampf(mount_amt + 0.4 * hills_amt * (1.0 - mount_amt), 0.0, 1.0)


func _build_heights() -> void:
	heights.resize(RES * RES)
	road_mask.resize(RES * RES)
	road_mask.fill(0)
	var mask := PackedFloat32Array()
	mask.resize(RES * RES)
	for j in RES:
		var z := -HALF + j * STEP
		for i in RES:
			var x := -HALF + i * STEP
			heights[j * RES + i] = _base_height(x, z)
			mask[j * RES + i] = _erosion_weight(x, z)
	# Hydraulic erosion (native): gullies, ridges and debris fans on the mountains.
	heights = TerrainBake.erode(heights, mask, RES, STEP, erosion_droplets, 5)


func height_at(x: float, z: float) -> float:
	var fine := not fine_heights.is_empty()
	var res := FRES if fine else RES
	var step := FSTEP if fine else STEP
	var h := fine_heights if fine else heights
	var fx := clampf((x + HALF) / step, 0.0, res - 1.001)
	var fz := clampf((z + HALF) / step, 0.0, res - 1.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var tz := fz - j
	var h00 := h[j * res + i]
	var h10 := h[j * res + i + 1]
	var h01 := h[(j + 1) * res + i]
	var h11 := h[(j + 1) * res + i + 1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)


func normal_at(x: float, z: float) -> Vector3:
	var e := STEP
	var hx := height_at(x + e, z) - height_at(x - e, z)
	var hz := height_at(x, z + e) - height_at(x, z - e)
	return Vector3(-hx, 2.0 * e, -hz).normalized()


## Road surface above the centre-line height at road distance s, `lateral` metres
## right of the centre: crowned asphalt on roads, hollowed & bumpy dirt on MTB trails.
## Shared by the road/trail mesh and the rider.
func road_surface(s: float, lateral: float, road := 0) -> float:
	var is_trail := road >= 0 and road < roads.size() and roads[road].surface == RidePhysics.SURFACE_TRAIL
	var hw := roads[road].half_width if (road >= 0 and road < roads.size()) else ROAD_HALF_W
	var u := clampf(lateral / maxf(hw, 0.5), -1.2, 1.2)
	var sn := s + road * 5003.0
	var h: float
	if is_trail:
		# Singletrack: a hollow trodden into the ground, banked in the bends, bumpy,
		# with the roots and stones that lie across it.
		var hollow := -0.05 * (1.0 - smoothstep(0.2, 0.85, absf(lateral)))
		var bumps := 0.045 * _road_bumps.get_noise_2d(sn * 0.08, 7.0) + 0.026 * _road_bumps.get_noise_2d(sn * 0.22, lateral * 0.45 + 61.0)
		h = ROAD_LIFT + hollow + bumps + roads[road].bank_at(s) * clampf(lateral, -1.4, 1.4) + roads[road].bump_at(s, lateral)
	else:
		var crown := ROAD_CROWN * (1.0 - u * u)
		var swell := 0.022 * _road_bumps.get_noise_2d(sn * 0.06, 3.0) + 0.009 * _road_bumps.get_noise_2d(sn * 0.14, lateral * 0.25 + 40.0)
		var sag := -0.035 * smoothstep(3.0, 4.4, absf(lateral)) * (0.6 + 0.4 * _road_bumps.get_noise_2d(sn * 0.05, signf(lateral) * 70.0))
		h = ROAD_LIFT + crown + swell + sag
		if road >= 0 and road < roads.size() and roads[road].closed and s > roads[road].length - 8.0:
			# A loop ends with the bumps it begins with.
			h = lerpf(h, road_surface(s - roads[road].length, lateral, road), 1.0 - (roads[road].length - s) / 8.0)
	if road > 0 and road < roads.size():
		# At a junction mouth the branch meets the other road's edge level.
		for j: Dictionary in roads[road].joins:
			var d := s if int(j.end) == 0 else roads[road].length - s
			var target_hw := roads[int(j.road)].half_width if int(j.road) < roads.size() else ROAD_HALF_W
			var blend := JOIN_BLEND if not is_trail else 10.0
			if d < blend:
				# All along the mouth, also where that road climbs or descends past it.
				var slope: Vector2 = j.get("slope", Vector2.ZERO)
				h = lerpf(ROAD_LIFT - 0.012 + slope.x * d + slope.y * lateral, h, smoothstep(target_hw, blend, d))
	return h


## Height of what a wheel stands on at p (x, z): the surface of the road there, as
## its mesh shows it, or the ground beside it. `near`: the roads around p with the
## distance along each, {road: s}; the distances are moved along to p. Where one
## road goes over into the other, so does the height.
func road_under(p: Vector3, near: Dictionary) -> float:
	var y := 0.0
	var room := 0.0      # metres to the edge of the road, or to the one it starts from
	var y2 := 0.0
	var room2 := 0.0
	for r: int in near:
		var rd := roads[r]
		var at := rd.locate(p, float(near[r]))
		near[r] = at.x
		var m := rd.half_width - absf(at.y)
		if not rd.closed:
			m = minf(m, minf(at.x, rd.length - at.x) + 0.01)
		for j: Dictionary in rd.joins:
			m = minf(m, (at.x if int(j.end) == 0 else rd.length - at.x) - (roads[int(j.road)].half_width - 0.4))
		m += 0.5             # its edge goes on that far, over the gap where two roads meet at an angle
		if m <= room2:
			continue
		var h := rd.sample(at.x).y + road_surface(at.x, at.y, r)
		if rd.surface == RidePhysics.SURFACE_TRAIL and absf(at.y) > 0.6:
			var ground := ground_at_mesh(p.x, p.z) + 0.02
			h = maxf(lerpf(h, ground, smoothstep(0.7, 1.9, absf(at.y))), ground)
		if m > room:
			y2 = y
			room2 = room
			y = h
			room = m
		else:
			y2 = h
			room2 = m
	if room <= 0.0:
		return ground_at_mesh(p.x, p.z) + 0.02
	return y if room2 <= 0.0 else lerpf(y, y2, maxf(0.0, 0.5 - 0.5 * (room - room2)))


## Distance to the road centre line in metres (INF beyond ~48 m), bilinear.
func road_distance(x: float, z: float) -> float:
	var fx := clampf((x + HALF) / STEP, 0.0, RES - 1.001)
	var fz := clampf((z + HALF) / STEP, 0.0, RES - 1.001)
	var i := int(fx)
	var j := int(fz)
	var d00 := _road_dist[j * RES + i]
	var d10 := _road_dist[j * RES + i + 1]
	var d01 := _road_dist[(j + 1) * RES + i]
	var d11 := _road_dist[(j + 1) * RES + i + 1]
	if maxf(maxf(d00, d10), maxf(d01, d11)) > 1e8:
		return minf(minf(d00, d10), minf(d01, d11)) if minf(minf(d00, d10), minf(d01, d11)) < 1e8 else INF
	var tx := fx - i
	var tz := fz - j
	return lerpf(lerpf(d00, d10, tx), lerpf(d01, d11, tx), tz)


func near_road(x: float, z: float) -> bool:
	var i := clampi(roundi((x + HALF) / STEP), 0, RES - 1)
	var j := clampi(roundi((z + HALF) / STEP), 0, RES - 1)
	return road_mask[j * RES + i] != 0


func near_trail_only(x: float, z: float) -> bool:
	var i := clampi(roundi((x + HALF) / STEP), 0, RES - 1)
	var j := clampi(roundi((z + HALF) / STEP), 0, RES - 1)
	return road_mask[j * RES + i] == 2


func _build_road() -> void:
	# Raw loop around the lake; bulges east into the hills for a climb.
	var raw: Array[Vector2] = []
	var n := 2400
	for k in n:
		var a := TAU * k / n
		var bulge := pow(maxf(0.0, cos(a - 0.35)), 4.0) * 0.55
		var f := 1.32 + bulge + 0.035 * _warp.get_noise_2d(cos(a) * 220.0, sin(a) * 220.0)
		raw.append(Vector2(cos(a) * LAKE_RX * f, LAKE_CZ + sin(a) * LAKE_RZ * f))
	raw.append(raw[0])
	# Resample by arc length.
	var pts2: Array[Vector2] = [raw[0]]
	var carry := 0.0
	for k in range(1, raw.size()):
		var a2 := raw[k - 1]
		var b2 := raw[k]
		var seg := a2.distance_to(b2)
		var t := ROAD_SPACING - carry
		while t <= seg:
			pts2.append(a2.lerp(b2, t / seg))
			t += ROAD_SPACING
		carry = seg - (t - ROAD_SPACING)
	pts2.pop_back()
	# Smooth the ground plan (circular moving average) to remove tight kinks.
	var mp := pts2.size()
	for _pass in 4:
		var smp: Array[Vector2] = []
		smp.resize(mp)
		for k in mp:
			var acc_p := Vector2.ZERO
			for o in range(-8, 9):
				acc_p += pts2[(k + o + mp) % mp]
			smp[k] = acc_p / 17.0
		pts2 = smp
	_finish_loop(pts2, "lake")


## Closes a ground plan (points ROAD_SPACING apart, the last one next to the
## first) into the network's main loop, roads[0]: heights from the terrain,
## smoothed (circular) and limited to MAX_GRADE by cut and fill.
func _finish_loop(pts2: Array[Vector2], id: String) -> void:
	# Heights from terrain, then smooth (circular) to keep grades rideable.
	var m := pts2.size()
	var ys := PackedFloat32Array()
	ys.resize(m)
	for k in m:
		ys[k] = maxf(height_at(pts2[k].x, pts2[k].y), WATER_LEVEL + 1.2)
	for _pass in 4:
		var sm := PackedFloat32Array()
		sm.resize(m)
		for k in m:
			var acc := 0.0
			for o in range(-10, 11):
				acc += ys[(k + o + m) % m]
			sm[k] = acc / 21.0
		ys = sm
	# Limit grades to MAX_GRADE: cut through hills / build embankments.
	var dmax := MAX_GRADE / 100.0 * ROAD_SPACING
	# Cut envelope (min-plus cone) and fill envelope (max-minus cone) are both
	# exactly dmax-Lipschitz; their mean balances cuts against embankments.
	var cut := ys.duplicate()
	var fill := ys.duplicate()
	for _round in 2:
		for k in range(1, m + 1):
			cut[k % m] = minf(cut[k % m], cut[k - 1] + dmax)
			fill[k % m] = maxf(fill[k % m], fill[k - 1] - dmax)
		for k in range(m - 2, -2, -1):
			var i := (k + m) % m
			var nx := (k + 1) % m
			cut[i] = minf(cut[i], cut[nx] + dmax)
			fill[i] = maxf(fill[i], fill[nx] - dmax)
	for k in m:
		ys[k] = 0.5 * (cut[k] + fill[k])
	for _pass in 2:
		var sm2 := PackedFloat32Array()
		sm2.resize(m)
		for k in m:
			var acc2 := 0.0
			for o in range(-4, 5):
				acc2 += ys[(k + o + m) % m]
			sm2[k] = acc2 / 9.0
		ys = sm2
	road_points.resize(m)
	road_curve.clear_points()
	road_curve.bake_interval = 0.5
	for k in m:
		var p := Vector3(pts2[k].x, ys[k], pts2[k].y)
		road_points[k] = p
		road_curve.add_point(p)
	road_curve.add_point(road_points[0])
	road_length = road_curve.get_baked_length()
	var lake := Road.new()
	lake.id = id
	lake.closed = true
	lake.points = road_points
	lake.curve = road_curve
	lake.length = road_length
	roads = [lake]


func _carve_road() -> void:
	var best := PackedFloat32Array()    # distance to the nearest road or trail
	best.resize(RES * RES)
	best.fill(1e9)
	var paved := best.duplicate()       # to the nearest paved road
	# Height the ground is pulled to: inverse-distance mean of the road points
	# around (not just the nearest), so it slopes evenly between two stacked
	# legs of a hairpin instead of stepping where the nearest point changes.
	var wsum := PackedFloat32Array()
	wsum.resize(RES * RES)
	var tsum := PackedFloat32Array()
	tsum.resize(RES * RES)
	for rd in roads:
		var is_trail := rd.surface == RidePhysics.SURFACE_TRAIL
		var radius := 18.0 if is_trail else 48.0
		var clear_r := 5.5 if is_trail else 12.0
		var cells := int(ceil(radius / STEP))
		for pk in range(0, rd.points.size(), 2 if is_trail else 1):
			var p := rd.points[pk]
			var ci := roundi((p.x + HALF) / STEP)
			var cj := roundi((p.z + HALF) / STEP)
			for dj in range(-cells, cells + 1):
				var j := cj + dj
				if j < 0 or j >= RES:
					continue
				for di in range(-cells, cells + 1):
					var i := ci + di
					if i < 0 or i >= RES:
						continue
					var x := -HALF + i * STEP
					var z := -HALF + j * STEP
					var d := Vector2(x - p.x, z - p.z).length()
					if d > radius:
						continue
					var idx := j * RES + i
					best[idx] = minf(best[idx], d)
					if not is_trail:
						paved[idx] = minf(paved[idx], d)
						var wi := 1.0 / pow(maxf(d, 1.0), 4.0)
						wsum[idx] += wi
						tsum[idx] += wi * p.y
					if d < clear_r:
						if not is_trail:
							road_mask[idx] = 1
						elif road_mask[idx] == 0:
							road_mask[idx] = 2
	_road_dist = best
	# Only the paved roads shape this grid; the trails are fitted to the finer one (_fit_trails).
	for idx in RES * RES:
		if paved[idx] <= 48.0:
			heights[idx] = lerpf(heights[idx], tsum[idx] / wsum[idx] - 0.12, 1.0 - smoothstep(8.0, 48.0, paved[idx]))


## Render grid: 2x upsampled heights plus ridged rock detail and a fine erosion pass,
## only on the mountains and never within reach of the road.
func _refine() -> void:
	var mask := PackedFloat32Array()
	mask.resize(RES * RES)
	for j in RES:
		var z := -HALF + j * STEP
		for i in RES:
			var x := -HALF + i * STEP
			var m := 0.0
			match map:
				"volcano": m = VolcanoMap.rock_weight(self, x, z)
				"fantasy": m = RealmMap.rock_weight(self, x, z)
				_:
					m = smoothstep(1200.0, 1900.0, Vector2(x, z).length())
					m *= m   # ~0 where the road's east climb reaches the mountain ring
			if _road_dist[j * RES + i] < 1e8:   # within the carved road corridor
				m = 0.0
			mask[j * RES + i] = m
	fine_heights = TerrainBake.refine(heights, mask, RES, STEP, 28.0, 260000, 9)
	_fit_trails()
	heights = TerrainBake.downsample2(fine_heights, FRES)


## Lays the ground along the trails: a narrow bench at the height of the path that
## runs out into the slope within a few metres, and nowhere above its surface.
func _fit_trails() -> void:
	_trail_cells = _line_cells(true)
	_paved_cells = _line_cells(false)
	var near := {}   # grid node -> [distance, height of the path]
	for rd in roads:
		if rd.surface != RidePhysics.SURFACE_TRAIL:
			continue
		for p in rd.points:
			var ci := roundi((p.x + HALF) / FSTEP)
			var cj := roundi((p.z + HALF) / FSTEP)
			for j in range(maxi(cj - 5, 0), mini(cj + 6, FRES)):
				for i in range(maxi(ci - 5, 0), mini(ci + 6, FRES)):
					var d := Vector2(-HALF + i * FSTEP - p.x, -HALF + j * FSTEP - p.z).length()
					var k := j * FRES + i
					if d < 20.0 and (not near.has(k) or d < float(near[k][0])):
						near[k] = [d, p.y]
	for k: int in near:
		var d := float(near[k][0])
		var y := float(near[k][1]) - 0.1
		var off := maxf(d - 2.2, 0.0)
		# Dug into the slope above, built up below, never steeper than earth would lie.
		var h := clampf(fine_heights[k], y - off * 0.75, y + off * 1.1)
		h = lerpf(h, y, 1.0 - smoothstep(1.8, 5.5, d))
		# The land along the paved roads stays as they shaped it.
		var keep := 1.0 - smoothstep(9.0, 15.0, _line_distance(_paved_cells, -HALF + (k % FRES) * FSTEP, -HALF + int(k / float(FRES)) * FSTEP))
		fine_heights[k] = lerpf(h, fine_heights[k], maxf(smoothstep(14.0, 20.0, d), keep))
	for r in roads.size():
		var rd := roads[r]
		if rd.surface != RidePhysics.SURFACE_TRAIL:
			continue
		for k in rd.points.size():
			var p := rd.points[k]
			var right := rd.right_at(k)
			for lat: float in [-0.9, 0.0, 0.9]:
				var q := p + right * lat
				if _line_distance(_paved_cells, q.x, q.z) < 11.0:
					continue
				var over := ground_at_mesh(q.x, q.z) - (p.y + road_surface(k * TRAIL_SPACING, lat, r) - 0.05)
				if over > 0.0:
					var i := int((q.x + HALF) / FSTEP)
					var j := int((q.z + HALF) / FSTEP)
					for n: int in [j * FRES + i, j * FRES + i + 1, (j + 1) * FRES + i, (j + 1) * FRES + i + 1]:
						fine_heights[n] -= over


## How the other road climbs past the mouth of a side road, joins[].slope: rise per metre
## away from it along the side road, and per metre to the side road's right.
func _slope_mouths() -> void:
	for rd in roads:
		for j: Dictionary in rd.joins:
			var main := roads[int(j.road)]
			var climb := main.sample(main.wrap_s(float(j.s) + 5.0)) - main.sample(main.wrap_s(float(j.s) - 5.0))
			var rise := climb.y
			climb.y = 0.0
			climb *= rise / climb.length_squared()
			var starts := int(j.end) == 0
			var away := rd.sample(10.0) - rd.sample(0.0) if starts else rd.sample(rd.length - 10.0) - rd.sample(rd.length)
			away.y = 0.0
			away = away.normalized()
			j.slope = Vector2(climb.dot(away), climb.dot(away.cross(Vector3.UP)) * (1.0 if starts else -1.0))


## Lowers the ground where it reaches over a paved road. Beside a drop the smooth curve
## through the grid rises before it falls, and between two legs of a hairpin road the
## slope can start on the road.
func _clear_roads() -> void:
	var lines: Array[PackedVector3Array] = []
	for rd in roads:
		if rd.surface != RidePhysics.SURFACE_TRAIL:
			lines.append(rd.points.duplicate())
			if rd.closed:
				lines[-1].append(rd.points[0])
	# 7 cm: the surface is a few centimetres below the centre line at the edges (road_surface).
	fine_heights = TerrainBake.clear_roads(fine_heights, FRES, FSTEP, lines, ROAD_HALF_W, 0.07)
	# At a sloping mouth one side of the road lies lower than its centre line.
	lines.clear()
	for r in roads.size():
		var rd := roads[r]
		if rd.surface == RidePhysics.SURFACE_TRAIL:
			continue
		for j: Dictionary in rd.joins:
			var from := 0.0 if int(j.end) == 0 else rd.length - JOIN_BLEND
			for lat: float in [-3.9, -2.6, -1.3, 1.3, 2.6, 3.9]:
				var line := PackedVector3Array()
				for k in 8:
					var s := from + JOIN_BLEND * k / 7.0
					var t := rd.sample(s + 0.5) - rd.sample(s - 0.5)
					var right := Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)
					line.append(rd.sample(s) + right * lat + Vector3.UP * road_surface(s, lat, r))
				lines.append(line)
	fine_heights = TerrainBake.clear_roads(fine_heights, FRES, FSTEP, lines, 0.7, 0.08)
	heights = TerrainBake.downsample2(fine_heights, FRES)


## Height of the terrain mesh (its two triangles per grid cell, not bilinear).
func ground_at_mesh(x: float, z: float) -> float:
	var fx := clampf((x + HALF) / FSTEP, 0.0, FRES - 1.001)
	var fz := clampf((z + HALF) / FSTEP, 0.0, FRES - 1.001)
	var i := int(fx)
	var j := int(fz)
	var tx := fx - i
	var tz := fz - j
	var h10 := fine_heights[j * FRES + i + 1]
	var h01 := fine_heights[(j + 1) * FRES + i]
	if tx + tz <= 1.0:
		var h00 := fine_heights[j * FRES + i]
		return h00 + (h10 - h00) * tx + (h01 - h00) * tz
	var h11 := fine_heights[(j + 1) * FRES + i + 1]
	return h11 + (h01 - h11) * (1.0 - tx) + (h10 - h11) * (1.0 - tz)


## Distance to the centre line of the nearest trail in metres, 99 beyond ~12 m.
func trail_distance(x: float, z: float) -> float:
	if _road_dist[clampi(roundi((z + HALF) / STEP), 0, RES - 1) * RES + clampi(roundi((x + HALF) / STEP), 0, RES - 1)] > 1e8:
		return 99.0
	return _line_distance(_trail_cells, x, z)


## Points of the trails' (or the paved roads') centre lines in 16 m cells.
func _line_cells(trails: bool) -> Dictionary:
	var cells := {}
	for rd in roads:
		if (rd.surface == RidePhysics.SURFACE_TRAIL) == trails:
			for p in rd.points:
				var c := Vector2i(floori(p.x / 16.0), floori(p.z / 16.0))
				if not cells.has(c):
					cells[c] = PackedVector2Array()
				cells[c].append(Vector2(p.x, p.z))
	return cells


## Distance to the nearest of those points, 99 beyond 16 m or more.
func _line_distance(cells: Dictionary, x: float, z: float) -> float:
	var best := 99.0 * 99.0
	var q := Vector2(x, z)
	var c0 := Vector2i(floori(x / 16.0), floori(z / 16.0))
	for dj in range(-1, 2):
		for di in range(-1, 2):
			for p: Vector2 in cells.get(c0 + Vector2i(di, dj), PackedVector2Array()):
				best = minf(best, p.distance_squared_to(q))
	return sqrt(best)


## A slow wave over the land, 0..1 (clumps of ferns).
func ground_wave(x: float, z: float) -> float:
	return _detail.get_noise_2d(x * 1.7 + 900.0, z * 1.7) * 0.5 + 0.5


## How wooded the land is: above 0.12 forest grows (world_builder plants by it).
## The trails through the woods have more of it around them.
func forest_noise(x: float, z: float) -> float:
	if _woods.is_empty():
		_woods.resize(WOODS_RES * WOODS_RES)
		for rd in roads:
			var more: float = TRAIL_WOODS.get(rd.id, 0.0)
			if more == 0.0:
				continue
			for pk in range(0, rd.points.size(), 4):
				var p := rd.points[pk]
				var ci := int((p.x + HALF) / WOODS_STEP)
				var cj := int((p.z + HALF) / WOODS_STEP)
				for j in range(maxi(cj - 4, 0), mini(cj + 5, WOODS_RES)):
					for i in range(maxi(ci - 4, 0), mini(ci + 5, WOODS_RES)):
						var d := Vector2(-HALF + i * WOODS_STEP - p.x, -HALF + j * WOODS_STEP - p.z).length()
						_woods[j * WOODS_RES + i] = maxf(_woods[j * WOODS_RES + i], more * (1.0 - smoothstep(22.0, 62.0, d)))
	var fx := clampf((x + HALF) / WOODS_STEP, 0.0, WOODS_RES - 1.001)
	var fz := clampf((z + HALF) / WOODS_STEP, 0.0, WOODS_RES - 1.001)
	var k := int(fz) * WOODS_RES + int(fx)
	var tx := fx - int(fx)
	return _forest.get_noise_2d(x, z) + lerpf(lerpf(_woods[k], _woods[k + 1], tx), lerpf(_woods[k + WOODS_RES], _woods[k + WOODS_RES + 1], tx), fz - int(fz))


# --- Building sites ------------------------------------------------------------

const FARM_COUNT := 7
const ROAD_HALF_W := 4.6     # asphalt 3.5 m each side + 1.1 m gravel shoulder
const TRAIL_HALF_W := 1.9    # MTB dirt track ~1.4 m each side + 0.5 m mossy/grassy edge
const TRAIL_MAX_GRADE := 14.0
const ROAD_LIFT := 0.05
const ROAD_CROWN := 0.11    # centre above the edges: ~2 % cross-fall in the lanes
var _road_bumps := FastNoiseLite.new()
var _forest := FastNoiseLite.new()
var _woods := PackedFloat32Array()   # added to the forest noise around TRAIL_WOODS
var _trail_cells := {}
var _paved_cells := {}

func _road_clearance(p: Vector2) -> float:
	var best := INF
	for rd in roads:
		for q in rd.points:
			best = minf(best, p.distance_squared_to(Vector2(q.x, q.z)))
	return sqrt(best)


func _site_ok(p: Vector2, radius: float, max_rise := 0.45) -> bool:
	if absf(p.x) > HALF - 100.0 or absf(p.y) > HALF - 100.0:
		return false
	if map != "valley" and height_at(p.x, p.y) < WATER_LEVEL + 2.0:
		return false
	if lake_distance(p.x, p.y) < 1.15 or _road_clearance(p) < radius + 24.0:   # pad blend (14 m) stays off the road skirt
		return false
	for s in sites:
		var q: Vector3 = s.pos
		if p.distance_to(Vector2(q.x, q.z)) < radius + s.radius + 6.0:
			return false
	# Not too steep: the pad must not need a wall several metres high.
	var hs: Array[float] = []
	for k in 8:
		var a := k * TAU / 8.0
		hs.append(height_at(p.x + cos(a) * radius, p.y + sin(a) * radius))
	return hs.max() - hs.min() < radius * max_rise


func _add_site(kind: String, p: Vector2, face: Vector2, radius: float) -> void:
	var y := 0.0
	for k in 9:
		var a := k * TAU / 8.0
		var r := 0.0 if k == 8 else radius * 0.7
		y += height_at(p.x + cos(a) * r, p.y + sin(a) * r)
	y /= 9.0
	_flatten(p, y, radius, 14.0)
	# Yaw so the model's +Z (its front) points towards `face`.
	var d := (face - p).normalized()
	sites.append({kind = kind, pos = Vector3(p.x, y, p.y), yaw = atan2(d.x, d.y), radius = radius})


func _flatten(p: Vector2, y: float, radius: float, blend: float) -> void:
	var reach := radius + blend
	var i0 := maxi(0, int((p.x - reach + HALF) / FSTEP))
	var i1 := mini(FRES - 1, int((p.x + reach + HALF) / FSTEP) + 1)
	var j0 := maxi(0, int((p.y - reach + HALF) / FSTEP))
	var j1 := mini(FRES - 1, int((p.y + reach + HALF) / FSTEP) + 1)
	for j in range(j0, j1 + 1):
		for i in range(i0, i1 + 1):
			var d := Vector2(-HALF + i * FSTEP, -HALF + j * FSTEP).distance_to(p)
			var w := 1.0 - smoothstep(radius, reach, d)
			if w > 0.0:
				var k := j * FRES + i
				fine_heights[k] = lerpf(fine_heights[k], y, w)


## Chapel at the top of the climb, farms (house + barn) beside the valley road.
func _place_sites() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var n := road_points.size()
	# Summit chapel in the middle of the turning loop, at the loop's level.
	if summit != Vector3.INF:
		var climb := roads[2]
		var k_end := climb.points[climb.points.size() - 1]
		_flatten(Vector2(summit.x, summit.z), summit.y, RING_R - 6.0, 10.0)
		var d := Vector2(k_end.x - summit.x, k_end.z - summit.z).normalized()
		sites.append({kind = "chapel", pos = summit, yaw = atan2(d.x, d.y), radius = 9.0})
	# Mountain hut in the turning loop at the top of the pass road, its door
	# towards the arriving road.
	if pass_top != Vector3.INF:
		var pr := roads[5]
		var arrive := pr.points[pr.points.size() - 1]
		_flatten(Vector2(pass_top.x, pass_top.z), pass_top.y, HUT_R - 7.0, 9.0)
		var dh := Vector2(arrive.x - pass_top.x, arrive.z - pass_top.z).normalized()
		sites.append({kind = "hut", pos = pass_top, yaw = atan2(dh.x, dh.y), radius = 8.0})
	# Chapel: highest road point, set back on the uphill side.
	var top := 0
	for k in n:
		if road_points[k].y > road_points[top].y:
			top = k
	var tp := road_points[top]
	var tdir := Vector2(road_points[(top + 1) % n].x - road_points[(top - 1 + n) % n].x, road_points[(top + 1) % n].z - road_points[(top - 1 + n) % n].z).normalized()
	var side := Vector2(-tdir.y, tdir.x)
	var placed := false
	for rise: float in [0.5, 0.8, 1.2]:   # summit ground is steep: accept a pad wall if needed
		for dist: float in [34.0, 42.0, 52.0, 64.0, 78.0]:
			for sgn: float in [1.0, -1.0]:
				if placed:
					break
				var p := Vector2(tp.x, tp.z) + side * sgn * dist
				if not _site_ok(p, 9.0, rise):
					continue
				_add_site("chapel", p, Vector2(tp.x, tp.z), 9.0)
				placed = true
	# Farms along the low part of the loop, spread out.
	var start := rng.randi_range(0, n - 1)
	var stride := maxi(1, n / (FARM_COUNT * 3))
	var farms := 0
	var last_farm := -INF
	for step in range(0, n, stride):
		if farms >= FARM_COUNT:
			break
		var k := (start + step) % n
		var rp := road_points[k]
		if rp.y < 2.0 or rp.y > 120.0 or float(step) * ROAD_SPACING - last_farm < 450.0:
			continue
		var dir := Vector2(road_points[(k + 1) % n].x - rp.x, road_points[(k + 1) % n].z - rp.z).normalized()
		var nrm := Vector2(-dir.y, dir.x) * (1.0 if rng.randf() < 0.5 else -1.0)
		for attempt in 2:
			var off := nrm * (-1.0 if attempt == 1 else 1.0)
			var house := Vector2(rp.x, rp.z) + off * rng.randf_range(42.0, 62.0)
			var barn := house + dir * rng.randf_range(26.0, 32.0) * (1.0 if rng.randf() < 0.5 else -1.0) + off * rng.randf_range(4.0, 12.0)
			if _site_ok(house, 12.0) and _site_ok(barn, 10.0):
				_add_site("farmhouse", house, Vector2(rp.x, rp.z), 12.0)
				# Barn: door towards the farmyard between the buildings.
				_add_site("barn", barn, house.lerp(Vector2(rp.x, rp.z), 0.5), 10.0)
				farms += 1
				last_farm = float(step) * ROAD_SPACING
				break
	# Two more farms along the rim road at the foot of the mountains.
	if roads.size() > 4:
		_farms_along(roads[4], 2, rng)
		_place_crop_field(roads[4])
	heights = TerrainBake.downsample2(fine_heights, FRES)


## A round wheat field in a meadow on the valley side of the rim road (it has
## visitors at night... and in the day). Kind "crop": no building, no grass.
func _place_crop_field(rd: Road) -> void:
	var pts := rd.points
	var n := pts.size()
	for frac: float in [0.45, 0.55, 0.35, 0.65, 0.3, 0.7]:
		var k := clampi(int(frac * n), 2, n - 3)
		var rp := pts[k]
		var dir := Vector2(pts[k + 1].x - pts[k - 1].x, pts[k + 1].z - pts[k - 1].z).normalized()
		var nrm := Vector2(-dir.y, dir.x)
		if nrm.dot(-Vector2(rp.x, rp.z)) < 0.0:
			nrm = -nrm   # towards the valley
		for dist: float in [80.0, 100.0, 125.0, 150.0]:
			var p := Vector2(rp.x, rp.z) + nrm * dist
			if lake_distance(p.x, p.y) > 1.3 and _site_ok(p, 30.0, 0.3):
				_add_site("crop", p, Vector2(rp.x, rp.z), 30.0)
				return


## Up to `count` farms (house + barn) beside an open road, 600 m apart or more.
func _farms_along(rd: Road, count: int, rng: RandomNumberGenerator) -> void:
	var pts := rd.points
	var per := rd.length / float(pts.size() - 1)
	var gap := int(600.0 / per)
	var k := int(250.0 / per)
	var placed := 0
	while k < pts.size() - int(250.0 / per) and placed < count:
		var rp := pts[k]
		var dir := Vector2(pts[k + 1].x - pts[k - 1].x, pts[k + 1].z - pts[k - 1].z).normalized()
		var nrm := Vector2(-dir.y, dir.x)
		var ok := false
		for attempt in 2:
			var off := nrm * (1.0 if attempt == 0 else -1.0)
			var house := Vector2(rp.x, rp.z) + off * rng.randf_range(42.0, 60.0)
			var barn := house + dir * rng.randf_range(26.0, 32.0) * (1.0 if rng.randf() < 0.5 else -1.0) + off * rng.randf_range(4.0, 12.0)
			if rp.y < 120.0 and _site_ok(house, 12.0) and _site_ok(barn, 10.0):
				_add_site("farmhouse", house, Vector2(rp.x, rp.z), 12.0)
				_add_site("barn", barn, house.lerp(Vector2(rp.x, rp.z), 0.5), 10.0)
				ok = true
				break
		if ok:
			placed += 1
			k += gap
		else:
			k += maxi(1, int(40.0 / per))


func add_tree(x: float, z: float) -> void:
	var n := int(SIZE / TREE_CELL)
	if tree_counts.size() != n * n:
		tree_counts.resize(n * n)
	var i := clampi(int((x + HALF) / TREE_CELL), 0, n - 1)
	var j := clampi(int((z + HALF) / TREE_CELL), 0, n - 1)
	tree_counts[j * n + i] += 1


## 0 (open land) .. 1 (closed forest) around a point, averaged over ~190 m.
## Ground mask at a point (fire and ice: r old lava, g fresh lava, b geothermal,
## a rhyolite); all zero on the other maps.
func ground_at(x: float, z: float) -> Color:
	if ground.is_empty():
		return Color(0, 0, 0, 0)
	var i := clampi(roundi((x + HALF) / STEP), 0, RES - 1)
	var j := clampi(roundi((z + HALF) / STEP), 0, RES - 1)
	var k := (j * RES + i) * 4
	return Color(ground[k] / 255.0, ground[k + 1] / 255.0, ground[k + 2] / 255.0, ground[k + 3] / 255.0)


func tree_density(x: float, z: float) -> float:
	var n := int(SIZE / TREE_CELL)
	if tree_counts.size() != n * n:
		return 0.0
	var ci := int((x + HALF) / TREE_CELL)
	var cj := int((z + HALF) / TREE_CELL)
	var total := 0
	for dj in range(-1, 2):
		for di in range(-1, 2):
			var i := ci + di
			var j := cj + dj
			if i >= 0 and j >= 0 and i < n and j < n:
				total += tree_counts[j * n + i]
	return clampf(float(total) / (9.0 * 45.0), 0.0, 1.0)


func near_site(x: float, z: float, margin := 6.0) -> bool:
	for s in sites:
		var q: Vector3 = s.pos
		if Vector2(x, z).distance_to(Vector2(q.x, q.z)) < s.radius + margin:
			return true
	# Areas kept free of trees, rocks and animals: [centre, radius] (the fishing town).
	for c: Array in features.get("clear", []):
		if Vector2(x, z).distance_to(c[0]) < float(c[1]) + margin:
			return true
	return false


## Road profile helpers (distance along a road, metres).
func road_transform(s: float, road := 0) -> Transform3D:
	var rd := roads[road]
	return rd.curve.sample_baked_with_rotation(rd.wrap_s(s), true, false)


func grade_at(s: float, span := 8.0, road := 0) -> float:
	var rd := roads[road]
	var a := rd.sample(s - span)
	var b := rd.sample(s + span)
	var run := Vector2(b.x - a.x, b.z - a.z).length()
	if run < 0.01:
		return 0.0
	return (b.y - a.y) / run * 100.0


# --- Road network -------------------------------------------------------------

const JOIN_BLEND := 14.0     # metres over which a branch meets the edge level of the road it joins
const RING_R := 34.0         # radius of the turning loop at the top of the climb
const CLIMB_TOP := 165.0     # target height of the summit (m above the lake)
## Centre of the summit turning loop (where the chapel stands).
var summit := Vector3.INF


## One road of the network: points ROAD_SPACING apart, closed roads wrap.
## joins: T-junctions at the ends, {end = 0 (first point) or 1 (last), road, s}.
class Road extends RefCounted:
	var id := ""
	var surface := RidePhysics.SURFACE_ROAD
	var half_width := ROAD_HALF_W
	var points := PackedVector3Array()
	var curve := Curve3D.new()
	var length := 0.0
	var closed := false
	var joins: Array[Dictionary] = []
	# Trails only (points TRAIL_SPACING apart):
	var bank := PackedFloat32Array()            # rise per metre to the right, at each point
	var roots: Array[PackedFloat32Array] = []   # [s, lateral, angle to the path's right, half length, radius]
	var stones: Array[PackedFloat32Array] = []  # [s, lateral, radius, how far it stands out, yaw]
	var _bumps := {}                            # whole metre -> indices of roots (and ~stones) there

	func bank_at(s: float) -> float:
		if bank.is_empty():
			return 0.0
		var x := clampf(s / TRAIL_SPACING, 0.0, bank.size() - 1.001)
		var i := int(x)
		return lerpf(bank[i], bank[i + 1], x - i)

	## Direction to the right of the path at point k (flat).
	func right_at(k: int) -> Vector3:
		var t := points[mini(k + 1, points.size() - 1)] - points[maxi(k - 1, 0)]
		return Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)

	func add_root(r: PackedFloat32Array) -> void:
		roots.append(r)
		var reach := absf(sin(r[2])) * r[3] + 0.4
		_index(r[0] - reach, r[0] + reach, roots.size() - 1)

	func add_stone(r: PackedFloat32Array) -> void:
		stones.append(r)
		_index(r[0] - r[2] - 0.2, r[0] + r[2] + 0.2, -stones.size())

	func _index(s0: float, s1: float, id: int) -> void:
		for m in range(int(s0), int(s1) + 1):
			if not _bumps.has(m):
				_bumps[m] = PackedInt32Array()
			_bumps[m].append(id)

	## What a wheel feels of the roots and stones at s, `lateral` metres off the centre.
	func bump_at(s: float, lateral: float) -> float:
		var h := 0.0
		for id: int in _bumps.get(int(s), PackedInt32Array()):
			if id >= 0:
				var r := roots[id]
				var ds := s - r[0]
				var dl := lateral - r[1]
				var across := ds * cos(r[2]) - dl * sin(r[2])
				var along := absf(dl * cos(r[2]) + ds * sin(r[2]))
				h = maxf(h, r[4] * 1.1 * exp(-across * across / 0.016) * (1.0 - smoothstep(r[3] * 0.6, r[3], along)))
			else:
				var t := stones[-id - 1]
				var d := Vector2(s - t[0], lateral - t[1]).length()
				h = maxf(h, t[3] * (1.0 - smoothstep(t[2] * 0.5, t[2] + 0.12, d)))
		return h

	func bake() -> void:
		curve = Curve3D.new()
		curve.bake_interval = 0.5
		for p in points:
			curve.add_point(p)
		if closed:
			curve.add_point(points[0])
		length = curve.get_baked_length()

	func wrap_s(s: float) -> float:
		return fposmod(s, length) if closed else clampf(s, 0.0, length)

	func sample(s: float, cubic := false) -> Vector3:
		return curve.sample_baked(wrap_s(s), cubic)

	## Where p lies on this road, searched from s on: (distance along, metres right of the centre).
	func locate(p: Vector3, s: float) -> Vector2:
		var c := Vector3.ZERO
		var t := Vector3.FORWARD
		for i in 8:
			s = wrap_s(s)
			c = sample(s)
			t = sample(s + 1.0) - sample(s - 1.0)
			t = Vector3(t.x, 0.0, t.z).normalized()
			var ds := (p - c).dot(t)
			if absf(ds) < 0.01:
				break
			s += ds
		return Vector2(wrap_s(s), (p - c).dot(t.cross(Vector3.UP)))

	## Distance along the road of point k.
	func s_of(k: int) -> float:
		return curve.get_closest_offset(points[k])


func _build_network() -> void:
	# Shore road: leaves the lake loop north-east of the hill and follows the
	# water to rejoin it south-east, a flat way around the lake.
	var k1 := _lake_index_at(-0.66)
	var k2 := _lake_index_at(1.32)
	var shore_plan := _shore_plan(k1, k2)
	var shore := _make_branch("shore", shore_plan, road_points[k1].y, road_points[k2].y, 3.5)
	shore.joins = [{end = 0, road = 0, s = roads[0].s_of(k1)}, {end = 1, road = 0, s = roads[0].s_of(k2)}]
	roads.append(shore)
	# Climb: from the south of the loop up the valley to a turning loop at the top.
	var kc := _lake_index_at(PI * 0.5)
	var plan := _climb_plan(kc)
	if plan.size() < 8:
		push_warning("WorldGen: no climb road found")
		return
	var climb := _make_branch("climb", plan, road_points[kc].y, NAN, MAX_GRADE)
	climb.joins = [{end = 0, road = 0, s = roads[0].s_of(kc)}]
	roads.append(climb)
	summit = _turning_loop(roads.size() - 1, "summit")
	_build_rim()
	_build_pass()
	_build_ways_down()
	_build_valley_trails()
	_build_valley_lanes()


## Index of the lake-loop point nearest to a polar angle around the lake.
func _lake_index_at(a: float) -> int:
	var best := 0
	var bd := INF
	for k in road_points.size():
		var p := road_points[k]
		var d := absf(angle_difference(atan2((p.z - LAKE_CZ) / LAKE_RZ, p.x / LAKE_RX), a))
		if d < bd:
			bd = d
			best = k
	return best


## Unit vector square to the lake loop at point k, on the side of `toward`.
func _road_normal(k: int, toward: Vector2) -> Vector2:
	var n := road_points.size()
	var a := road_points[(k - 1 + n) % n]
	var b := road_points[(k + 1) % n]
	var t := Vector2(b.x - a.x, b.z - a.z).normalized()
	var nrm := Vector2(-t.y, t.x)
	return nrm if nrm.dot(toward - Vector2(road_points[k].x, road_points[k].z)) > 0.0 else -nrm


## Ellipse factor of the shoreline in a polar direction (1 = the plain ellipse).
func _shore_factor(a: float) -> float:
	var lo := 0.7
	var hi := 1.6
	for _i in 22:
		var f := 0.5 * (lo + hi)
		if lake_distance(cos(a) * LAKE_RX * f, LAKE_CZ + sin(a) * LAKE_RZ * f) < 1.0:
			lo = f
		else:
			hi = f
	return hi


func _shore_plan(k1: int, k2: int) -> Array[Vector2]:
	var centre := Vector2(0.0, LAKE_CZ)
	var p1 := Vector2(road_points[k1].x, road_points[k1].z)
	var p2 := Vector2(road_points[k2].x, road_points[k2].z)
	var in1 := _road_normal(k1, centre)
	var in2 := _road_normal(k2, centre)
	var raw: Array[Vector2] = [p1, p1 + in1 * 20.0, p1 + in1 * 40.0]
	var a1 := atan2((p1.y - LAKE_CZ) / LAKE_RZ, p1.x / LAKE_RX) + 0.12
	var a2 := atan2((p2.y - LAKE_CZ) / LAKE_RZ, p2.x / LAKE_RX) - 0.12
	if a2 < a1:
		a2 += TAU
	var steps := 70
	for i in steps + 1:
		var a := lerpf(a1, a2, float(i) / steps)
		var loop_f := 1.32 + pow(maxf(0.0, cos(a - 0.35)), 4.0) * 0.55
		var f := clampf(_shore_factor(a) + 0.1, 1.2, loop_f - 0.09)
		raw.append(Vector2(cos(a) * LAKE_RX * f, LAKE_CZ + sin(a) * LAKE_RZ * f))
	raw.append(p2 + in2 * 40.0)
	raw.append(p2 + in2 * 20.0)
	raw.append(p2)
	return raw


## Where the climb should end: a broad shoulder near CLIMB_TOP in the south valley.
func _summit_target() -> Vector2:
	var best := Vector2(0.0, 1450.0)
	var bs := -INF
	for z in range(1150, 1800, 16):
		for x in range(-700, 701, 16):
			var h := height_at(x, z)
			if absf(h - CLIMB_TOP) > 40.0:
				continue
			var lo := INF
			var hi := -INF
			for k in 8:
				var a := k * TAU / 8.0
				var hh := height_at(x + cos(a) * 48.0, z + sin(a) * 48.0)
				lo = minf(lo, hh)
				hi = maxf(hi, hh)
			var score := -absf(h - CLIMB_TOP) * 0.8 - (hi - lo) * 2.0 - absf(x) * 0.02
			if score > bs:
				bs = score
				best = Vector2(x, z)
	return best


## Ground plan of the climb: square off the loop, then the native road search
## (winding at ~6.5 %, switchbacks where the valley steepens).
func _climb_plan(kc: int) -> Array[Vector2]:
	var p0 := Vector2(road_points[kc].x, road_points[kc].z)
	var out := -_road_normal(kc, Vector2(0.0, LAKE_CZ))
	var target := _summit_target()
	var blocked := PackedByteArray()
	blocked.resize(RES * RES)
	for idx in RES * RES:
		if heights[idx] < WATER_LEVEL + 2.0:
			blocked[idx] = 1
	var reach := int(ceil(40.0 / STEP))
	for p in road_points:
		if Vector2(p.x, p.z).distance_to(p0) < 70.0:
			continue
		var ci := roundi((p.x + HALF) / STEP)
		var cj := roundi((p.z + HALF) / STEP)
		for dj in range(-reach, reach + 1):
			for di in range(-reach, reach + 1):
				var i := ci + di
				var j := cj + dj
				if i >= 0 and j >= 0 and i < RES and j < RES and Vector2(di, dj).length() * STEP <= 40.0:
					blocked[j * RES + i] = 1
	var start := p0 + out * 44.0
	var si := Vector2i(roundi((start.x + HALF) / STEP), roundi((start.y + HALF) / STEP))
	var gi := Vector2i(roundi((target.x + HALF) / STEP), roundi((target.y + HALF) / STEP))
	var nodes := TerrainBake.road_path(heights, blocked, RES, STEP, si, gi, out, 2, 0.065)
	if nodes.is_empty():
		return []
	var ctrl: Array[Vector2] = [p0, p0 + out * 22.0]
	for q in range(0, nodes.size(), 2):
		ctrl.append(Vector2(-HALF + nodes[q] * STEP, -HALF + nodes[q + 1] * STEP))
	# Catmull-Rom through the lattice nodes: smooth without shrinking the bends.
	return _through(ctrl)


## Catmull-Rom curve through the points, about every 3 m.
func _through(ctrl: Array[Vector2]) -> Array[Vector2]:
	var plan: Array[Vector2] = []
	for k in ctrl.size() - 1:
		var a := ctrl[maxi(k - 1, 0)]
		var b := ctrl[k]
		var c := ctrl[k + 1]
		var d := ctrl[mini(k + 2, ctrl.size() - 1)]
		var seg := maxi(2, int(b.distance_to(c) / 3.0))
		for i in seg:
			var t := float(i) / seg
			var t2 := t * t
			var t3 := t2 * t
			plan.append(0.5 * ((2.0 * b) + (c - a) * t + (2.0 * a - 5.0 * b + 4.0 * c - d) * t2 + (3.0 * b - a - 3.0 * c + d) * t3))
	plan.append(ctrl[ctrl.size() - 1])
	return plan


## Turning loop: a circle through a branch's free end, square to it. Returns its centre.
func _turning_loop(branch: int, id: String, radius := RING_R) -> Vector3:
	var rd := roads[branch]
	var n := rd.points.size()
	var k_end := rd.points[n - 1]
	var arrive := Vector2(k_end.x - rd.points[n - 4].x, k_end.z - rd.points[n - 4].z).normalized()
	var c := Vector2(k_end.x, k_end.z) + arrive * radius
	var ring := Road.new()
	ring.id = id
	ring.surface = rd.surface
	ring.half_width = rd.half_width
	ring.closed = true
	var a0 := atan2(k_end.z - c.y, k_end.x - c.x)
	var m := roundi(TAU * radius / ROAD_SPACING)
	for k in m:
		var a := a0 + TAU * k / m
		ring.points.append(Vector3(c.x + cos(a) * radius, k_end.y, c.y + sin(a) * radius))
	ring.bake()
	roads.append(ring)
	rd.joins.append({end = 1, road = roads.size() - 1, s = 0.0})
	return Vector3(c.x, k_end.y, c.y)


const RIM_R := 1240.0        # the rim road keeps to the foot of the mountains, about this far out
const RIM_GRADE := 7.0
const PASS_TOP := 270.0      # target height of the pass (m above the lake)
## Centre of the turning loop at the pass (the mountain hut).
var pass_top := Vector3.INF


## Rim road: leaves the lake loop in the west, follows the foot of the mountains
## round the north and comes back down to the loop north-east of the lake.
func _build_rim() -> void:
	var centre := Vector2(0.0, LAKE_CZ)
	var ks := _flattest(roads[0], _lake_index_at(PI - 0.2), _lake_index_at(PI + 0.12))
	var p0 := Vector2(road_points[ks].x, road_points[ks].z)
	var out := -_road_normal(ks, centre)
	var ke := _flattest(roads[0], _lake_index_at(-0.46), _lake_index_at(-0.2))
	var pe := Vector2(road_points[ke].x, road_points[ke].z)
	var oute := -_road_normal(ke, centre)
	var goals: Array[Vector2] = []
	var a0 := atan2(p0.y, p0.x)
	var a1 := atan2(pe.y, pe.x)
	while a1 < a0:
		a1 += TAU
	var steps := maxi(2, roundi((a1 - a0) / deg_to_rad(22.0)))
	for i in range(1, steps):
		goals.append(_rim_point(lerpf(a0, a1, float(i) / steps)))
	goals.append(pe + oute * 50.0)
	var plan := _search_plan(p0, out, goals, _blocked_mask([p0, pe], 90.0, 40.0), 0.04, [pe + oute * 24.0, pe])
	if plan.size() < 8:
		push_warning("WorldGen: no rim road found")
		return
	var rim := _make_branch("rim", plan, road_points[ks].y, road_points[ke].y, RIM_GRADE)
	rim.joins = [{end = 0, road = 0, s = roads[0].s_of(ks)}, {end = 1, road = 0, s = roads[0].s_of(ke)}]
	roads.append(rim)


## Pass road: from the rim road's northern stretch straight up the mountainside
## in a stack of hairpins to a turning loop by a mountain hut.
func _build_pass() -> void:
	var ri := roads.size() - 1
	var rim := roads[ri]
	if rim.id != "rim":
		return
	var kn := 0
	for k in rim.points.size():
		if rim.points[k].z < rim.points[kn].z:
			kn = k
	kn = _flattest(rim, kn - 40, kn + 40)
	var p0 := Vector2(rim.points[kn].x, rim.points[kn].z)
	var fwd := _normal_on(rim, kn, p0 * 2.0)   # up the slope, away from the valley
	var y0 := rim.points[kn].y
	var plan := _serpentine(p0, fwd, y0)
	if plan.size() < 8:
		push_warning("WorldGen: no pass road found")
		return
	var pr := _make_graded("pass", plan, y0, PASS_GRADE)
	pr.joins = [{end = 0, road = ri, s = rim.s_of(kn)}]
	roads.append(pr)
	pass_top = _turning_loop(roads.size() - 1, "hut", HUT_R)


## The other ways down, so that the climbs are round courses: from the summit
## chapel along the eastern slopes to the lake, from the hut round the western
## flank to the panorama road.
func _build_ways_down() -> void:
	var lake := roads[0]
	way_down("summit", Vector2(700.0, 1500.0), 0, nearest_index(lake, Vector2(1030.0, 385.0)),
		[Vector2(880.0, 1030.0), Vector2(1110.0, 700.0)], "summit_east", 0.06, 8.5, Vector2(1100.0, 700.0))
	var ri := road_index("rim")
	if ri >= 0:
		way_down("hut", Vector2(-600.0, -1700.0), ri, nearest_index(roads[ri], Vector2(-800.0, -900.0)), [], "pass_west", 0.06, 8.0, Vector2(-1400.0, -1400.0))
		# West balcony: off the panorama road, high above the west shore and down to the lake.
		var kr := _flattest(roads[ri], nearest_index(roads[ri], Vector2(-1090.0, -520.0)) - 12, nearest_index(roads[ri], Vector2(-1090.0, -520.0)) + 12)
		var kl := nearest_index(lake, Vector2(-860.0, 110.0))
		kl = _flattest(lake, kl - 12, kl + 12)
		_link(ri, kr, Vector2(-1500.0, -500.0), 0, kl, Vector2(-1200.0, 150.0),
			[Vector2(-1560.0, -60.0), Vector2(-1250.0, 330.0)],
			"balcony", 0.06, 8.5, 60.0, 40.0, 50.0, 24.0, 36.0)


const PASS_R := 24.0         # hairpin radius
const PASS_U := 230.0        # the legs reach this far either side of the way up
const PASS_GRADE := 0.068
const PASS_V0 := 75.0        # straight run up from the rim road before the first bend
const HUT_R := 22.0          # turning loop by the hut (cut into the mountainside)


## Ground plan of a hairpin stack in a frame u (across the slope) / v (up it):
## a straight run up, then legs across the slope joined by hairpins. Each leg
## sits where the ground is as high as the road will be there and bends with
## the contours on the way across, so the climb follows the mountainside.
func _serpentine(p0: Vector2, fwd: Vector2, y0: float, top := PASS_TOP) -> Array[Vector2]:
	var side := Vector2(-fwd.y, fwd.x)
	var g := PASS_GRADE
	var R := PASS_R
	var U := PASS_U
	var ground := func(u: float, v: float) -> float:
		var q := p0 + side * u + fwd * v
		return height_at(q.x, q.y)
	var mean_h := func(v: float) -> float:
		var acc := 0.0
		for k in 9:
			acc += float(ground.call(lerpf(-U, U, k / 8.0), v))
		return acc / 9.0
	var loc: Array[Vector2] = []
	_arc_line(loc, Vector2(0.0, 0.0), Vector2(0.0, PASS_V0))
	var sgn := 1.0
	_arc(loc, Vector2(sgn * R, PASS_V0), R, PI if sgn > 0.0 else 0.0, PI * 0.5)
	var v := PASS_V0 + R
	var s := PASS_V0 + PI * R * 0.5
	s += _contour_leg(loc, ground, sgn * R, sgn * U, v, y0 + g * s, g)
	var hairpins := 0
	while hairpins < 14:
		var h_end := y0 + g * s
		if h_end > top - 25.0:
			break
		# Next leg: where the ground is as high as the road at that leg's middle.
		var want := h_end + g * (PI * R + U)
		var v_next := v + 2.0 * R
		while v_next < 900.0 and float(mean_h.call(v_next)) < want:
			v_next += 4.0
		if v_next > 880.0:
			break
		# Hairpin round the outside of the stack (a straight piece if the next leg is further up).
		var cu := sgn * U
		if v_next - v > 2.0 * R + 1.0:
			_arc(loc, Vector2(cu, v + R), R, -PI * 0.5, 0.0 if sgn > 0.0 else -PI)
			_arc_line(loc, Vector2(cu + sgn * R, v + R), Vector2(cu + sgn * R, v_next - R))
			_arc(loc, Vector2(cu, v_next - R), R, 0.0 if sgn > 0.0 else -PI, PI * 0.5 if sgn > 0.0 else -PI * 1.5)
			s += PI * R + (v_next - v - 2.0 * R)
		else:
			v_next = v + 2.0 * R
			_arc(loc, Vector2(cu, v + R), R, -PI * 0.5, PI * 0.5 if sgn > 0.0 else -PI * 1.5)
			s += PI * R
		sgn = -sgn
		v = v_next
		hairpins += 1
		# The last leg only goes halfway across: the hut's loop continues along it.
		var last := y0 + g * (s + 2.0 * U) > top - 25.0
		s += _contour_leg(loc, ground, -sgn * U, sgn * (0.0 if last else U), v, y0 + g * s, g)
		if last:
			break
	var out: Array[Vector2] = []
	for q in loc:
		out.append(p0 + side * q.x + fwd * q.y)
	return out


## One leg across the slope at v from u0 to u1, bent up or down the slope (at
## most 0.7 R, none at the ends) to where the ground matches the road. Returns
## its length.
func _contour_leg(pts: Array[Vector2], ground: Callable, u0: float, u1: float, v: float, h0: float, g: float) -> float:
	var n := maxi(2, ceili(absf(u1 - u0) / 4.0))
	var dmax := PASS_R * 0.7
	var dv := PackedFloat32Array()
	dv.resize(n + 1)
	for i in n + 1:
		var u := lerpf(u0, u1, float(i) / n)
		var want := h0 + g * absf(u - u0)
		var best := 0.0
		var be := INF
		for k in range(-7, 8):
			var d := dmax * k / 7.0
			var e := absf(float(ground.call(u, v + d)) - want) + absf(d) * 0.05
			if e < be:
				be = e
				best = d
		dv[i] = best
	for _pass in 4:   # smooth (±24 m), taper to 0 over 40 m at both ends
		var sm := dv.duplicate()
		for i in n + 1:
			var acc := 0.0
			for o in range(-6, 7):
				acc += dv[clampi(i + o, 0, n)]
			sm[i] = acc / 13.0 * minf(1.0, minf(i, n - i) * 4.0 / 40.0)
		dv = sm
	var length := 0.0
	var prev := Vector2(u0, v)
	for i in range(1, n + 1):
		var p := Vector2(lerpf(u0, u1, float(i) / n), v + dv[i])
		length += prev.distance_to(p)
		pts.append(p)
		prev = p
	return length


## Points every ~2 m from a to b (a left out when it repeats the last point).
func _arc_line(pts: Array[Vector2], a: Vector2, b: Vector2) -> void:
	var n := maxi(1, ceili(a.distance_to(b) / 2.0))
	var first := 0 if pts.is_empty() or pts[pts.size() - 1].distance_to(a) > 0.5 else 1
	for i in range(first, n + 1):
		pts.append(a.lerp(b, float(i) / n))


## Points every ~2 m round centre c from angle a0 to a1 (radians, either way).
func _arc(pts: Array[Vector2], c: Vector2, r: float, a0: float, a1: float) -> void:
	var n := maxi(2, ceili(absf(a1 - a0) * r / 2.0))
	for i in range(1, n + 1):
		var a := lerpf(a0, a1, float(i) / n)
		pts.append(c + Vector2(cos(a), sin(a)) * r)


## A road at an even grade from y0 (flat at the junction, easing in and out):
## the ground is shaped to it, not the other way round.
func _make_graded(id: String, plan: Array[Vector2], y0: float, grade: float) -> Road:
	var pts := _resample(plan, ROAD_SPACING)
	pts = _smooth_open(pts, 1, 5, 2)
	var m := pts.size()
	var flat := int(JOIN_BLEND / ROAD_SPACING) + 1
	var total := 0.0
	for k in range(1, m):
		total += pts[k].distance_to(pts[k - 1])
	var climb_len := total - flat * ROAD_SPACING
	var rd := Road.new()
	rd.id = id
	var y := y0
	var s := 0.0
	for k in m:
		if k > 0:
			var ds := pts[k].distance_to(pts[k - 1])
			s += ds
			var c := s - flat * ROAD_SPACING
			if c > 0.0:
				y += ds * grade * minf(1.0, c / 40.0) * clampf((climb_len - c) / 30.0, 0.0, 1.0)
		rd.points.append(Vector3(pts[k].x, y, pts[k].y))
	rd.bake()
	return rd


## A waypoint for the rim road in direction a (from the centre): the lowest
## ground between 1100 and 1380 m out, preferring RIM_R.
func _rim_point(a: float) -> Vector2:
	var best := Vector2(cos(a), sin(a)) * RIM_R
	var bs := INF
	for r in range(1100, 1381, 20):
		var p := Vector2(cos(a), sin(a)) * r
		var h := height_at(p.x, p.y)
		if h < WATER_LEVEL + 3.0:
			continue
		var score := h + 0.25 * absf(r - RIM_R)
		if score < bs:
			bs = score
			best = p
	return best


## Index between k0 and k1 where the road is flattest (over 32 m): junctions go there.
func _flattest(rd: Road, k0: int, k1: int) -> int:
	var n := rd.points.size()
	var best := k0
	var bg := INF
	for k in range(k0, k1 + 1):
		var a := k - 4
		var b := k + 4
		if not rd.closed and (a < 0 or b >= n):
			continue
		var g := absf(rd.points[posmod(b, n)].y - rd.points[posmod(a, n)].y)
		if g < bg:
			bg = g
			best = posmod(k, n)
	return best


## Unit vector square to road rd at point k, on the side of `toward`.
func _normal_on(rd: Road, k: int, toward: Vector2) -> Vector2:
	var n := rd.points.size()
	var a := rd.points[clampi(k - 1, 0, n - 1)]
	var b := rd.points[clampi(k + 1, 0, n - 1)]
	var t := Vector2(b.x - a.x, b.z - a.z).normalized()
	var nrm := Vector2(-t.y, t.x)
	return nrm if nrm.dot(toward - Vector2(rd.points[k].x, rd.points[k].z)) > 0.0 else -nrm


## Cells the road search must avoid: water, the world's margin, and 40 m round
## every road so far except within `free_r` of the given junctions.
func _blocked_mask(junctions: Array[Vector2], free_r: float, keep_off: float) -> PackedByteArray:
	var blocked := PackedByteArray()
	blocked.resize(RES * RES)
	var margin := int(160.0 / STEP)
	for j in RES:
		for i in RES:
			if heights[j * RES + i] < WATER_LEVEL + 2.0 or i < margin or j < margin or i >= RES - margin or j >= RES - margin:
				blocked[j * RES + i] = 1
			elif not no_road.is_empty() and no_road[j * RES + i] != 0:
				blocked[j * RES + i] = 1
	var reach := int(ceil(keep_off / STEP))
	for rd in roads:
		for k in range(0, rd.points.size(), 2):
			var p := rd.points[k]
			var free := false
			for q in junctions:
				if Vector2(p.x, p.z).distance_to(q) < free_r:
					free = true
					break
			if free:
				continue
			var ci := roundi((p.x + HALF) / STEP)
			var cj := roundi((p.z + HALF) / STEP)
			for dj in range(-reach, reach + 1):
				for di in range(-reach, reach + 1):
					var i := ci + di
					var j := cj + dj
					if i >= 0 and j >= 0 and i < RES and j < RES and Vector2(di, dj).length() * STEP <= keep_off:
						blocked[j * RES + i] = 1
	return blocked


func _block(mask: PackedByteArray, p: Vector2, radius: float) -> void:
	var ci := roundi((p.x + HALF) / STEP)
	var cj := roundi((p.y + HALF) / STEP)
	var reach := int(ceil(radius / STEP))
	for dj in range(-reach, reach + 1):
		for di in range(-reach, reach + 1):
			var i := ci + di
			var j := cj + dj
			if i >= 0 and j >= 0 and i < RES and j < RES and Vector2(di, dj).length() * STEP <= radius:
				mask[j * RES + i] = 1


## Ground plan by the native road search through `goals` in turn: leaves p0
## along `out`, ends with the `tail` points; Catmull-Rom through the nodes.
## `own` > 0: the way to each goal keeps that far from the way before it, except
## for the last bit (room for a hairpin at the goal).
func _search_plan(p0: Vector2, out: Vector2, goals: Array[Vector2], blocked: PackedByteArray, grade_ok: float, tail: Array[Vector2], own := 0.0) -> Array[Vector2]:
	var ctrl: Array[Vector2] = [p0, p0 + out * 22.0]
	var start := p0 + out * 44.0
	var dir := out
	for g in goals:
		var si := Vector2i(roundi((start.x + HALF) / STEP), roundi((start.y + HALF) / STEP))
		var gi := Vector2i(roundi((g.x + HALF) / STEP), roundi((g.y + HALF) / STEP))
		var nodes := TerrainBake.road_path(heights, blocked, RES, STEP, si, gi, dir, 2, grade_ok)
		if nodes.is_empty():
			push_warning("WorldGen: road search failed towards %s" % g)
			return []
		for q in range(0, nodes.size(), 2):
			var p := Vector2(-HALF + nodes[q] * STEP, -HALF + nodes[q + 1] * STEP)
			if ctrl[ctrl.size() - 1].distance_to(p) > 1.0:
				ctrl.append(p)
		start = ctrl[ctrl.size() - 1]
		dir = (start - ctrl[ctrl.size() - 2]).normalized()
		if own > 0.0:
			for q in ctrl:
				if q.distance_to(start) > own * 1.95:
					_block(blocked, q, own)
	ctrl.append_array(tail)
	var plan: Array[Vector2] = []
	for k in ctrl.size() - 1:
		var a := ctrl[maxi(k - 1, 0)]
		var b := ctrl[k]
		var c := ctrl[k + 1]
		var d := ctrl[mini(k + 2, ctrl.size() - 1)]
		var seg := maxi(2, int(b.distance_to(c) / 3.0))
		for i in seg:
			var t := float(i) / seg
			var t2 := t * t
			var t3 := t2 * t
			plan.append(0.5 * ((2.0 * b) + (c - a) * t + (2.0 * a - 5.0 * b + 4.0 * c - d) * t2 + (3.0 * b - a - 3.0 * c + d) * t3))
	plan.append(ctrl[ctrl.size() - 1])
	return plan


## A road from a ground plan: resampled, lightly smoothed (junction stubs kept
## straight), heights from the ground, grade-limited by cut and fill, flat for
## JOIN_BLEND at the ends (y1 = NAN: free end, still flat for the turning loop).
func _make_branch(id: String, plan: Array[Vector2], y0: float, y1: float, max_grade: float) -> Road:
	var pts := _resample(plan, ROAD_SPACING)
	var pin := 5
	for _pass in 3:
		pts = _smooth_open(pts, 2, pin, pin if not is_nan(y1) else 2)
	var m := pts.size()
	var ys := PackedFloat32Array()
	ys.resize(m)
	for k in m:
		ys[k] = maxf(height_at(pts[k].x, pts[k].y), WATER_LEVEL + 1.2)
	var flat := int(JOIN_BLEND / ROAD_SPACING) + 1
	var dmax := max_grade / 100.0 * ROAD_SPACING
	for _round in 4:
		var sm := ys.duplicate()
		for k in m:
			var acc := 0.0
			var cnt := 0
			for o in range(-6, 7):
				acc += ys[clampi(k + o, 0, m - 1)]
				cnt += 1
			sm[k] = acc / cnt
		ys = sm
		for k in flat:
			ys[k] = y0
			if not is_nan(y1):
				ys[m - 1 - k] = y1
		var cut := ys.duplicate()
		var fill := ys.duplicate()
		for k in range(1, m):
			cut[k] = minf(cut[k], cut[k - 1] + dmax)
			fill[k] = maxf(fill[k], fill[k - 1] - dmax)
		for k in range(m - 2, -1, -1):
			cut[k] = minf(cut[k], cut[k + 1] + dmax)
			fill[k] = maxf(fill[k], fill[k + 1] - dmax)
		for k in m:
			ys[k] = 0.5 * (cut[k] + fill[k])
	for k in flat:
		ys[k] = y0
		ys[m - 1 - k] = y1 if not is_nan(y1) else ys[m - 1 - flat]
	# The envelopes' mean can leave a step at the pinned ends: ramp away from them.
	var lim := dmax * 0.97
	for k in range(flat, m - flat):
		ys[k] = clampf(ys[k], ys[k - 1] - lim, ys[k - 1] + lim)
	if not is_nan(y1):
		for k in range(m - flat - 1, flat - 1, -1):
			ys[k] = clampf(ys[k], ys[k + 1] - lim, ys[k + 1] + lim)
	elif map != "valley":   # the clamp above can move the free end's base: level the end to it again
		for k in flat:
			ys[m - 1 - k] = ys[m - 1 - flat]
	var rd := Road.new()
	rd.id = id
	for k in m:
		rd.points.append(Vector3(pts[k].x, ys[k], pts[k].y))
	rd.bake()
	return rd


func _resample(raw: Array[Vector2], spacing: float) -> Array[Vector2]:
	var out: Array[Vector2] = [raw[0]]
	var carry := 0.0
	for k in range(1, raw.size()):
		var a := raw[k - 1]
		var b := raw[k]
		var seg := a.distance_to(b)
		if seg < 1e-4:
			continue
		var t := spacing - carry
		while t <= seg:
			out.append(a.lerp(b, t / seg))
			t += spacing
		carry = seg - (t - spacing)
	var last := raw[raw.size() - 1]
	if out[out.size() - 1].distance_to(last) > spacing * 0.4:
		out.append(last)
	else:
		out[out.size() - 1] = last
	return out


func _smooth_open(p: Array[Vector2], half: int, pin0: int, pin1: int) -> Array[Vector2]:
	var n := p.size()
	var out := p.duplicate()
	for k in range(pin0, n - pin1):
		var acc := Vector2.ZERO
		for o in range(-half, half + 1):
			acc += p[clampi(k + o, 0, n - 1)]
		out[k] = acc / (2 * half + 1)
	return out


# --- Tools for the other maps (maps/*.gd) ---------------------------------------

## Cells (gameplay grid) the road search must keep off (lava, geysers ...).
var no_road := PackedByteArray()


## Marks the gameplay cells within `radius` of p as no-road.
func block_disc(p: Vector2, radius: float) -> void:
	if no_road.size() != RES * RES:
		no_road.resize(RES * RES)
	_block(no_road, p, radius)


## The main loop through `goals` (in turn, by the native road search), from p0
## heading `out` and back to it from the opposite side: becomes roads[0].
func loop_through(p0: Vector2, out: Vector2, goals: Array[Vector2], grade_ok: float, id: String) -> bool:
	var g := goals.duplicate()
	g.append(p0 - out * 50.0)
	var plan := _search_plan(p0, out, g, _blocked_mask([], 0.0, 0.0), grade_ok, [p0 - out * 24.0, p0])
	if plan.size() < 16:
		push_warning("WorldGen: no %s loop found" % id)
		return false
	var pts := _resample(plan, ROAD_SPACING)
	if pts[pts.size() - 1].distance_to(pts[0]) < ROAD_SPACING * 0.6:
		pts.pop_back()
	var m := pts.size()
	for _pass in 3:
		var sm: Array[Vector2] = []
		sm.resize(m)
		for k in m:
			var acc := Vector2.ZERO
			for o in range(-3, 4):
				acc += pts[(k + o + m) % m]
			sm[k] = acc / 7.0
		pts = sm
	_finish_loop(pts, id)
	return true


## Index of the point of road rd nearest to p (ground plan).
func nearest_index(rd: Road, p: Vector2) -> int:
	var best := 0
	var bd := INF
	for k in rd.points.size():
		var d := Vector2(rd.points[k].x, rd.points[k].z).distance_squared_to(p)
		if d < bd:
			bd = d
			best = k
	return best


## A side road that leaves road ri at point k1 and rejoins it at k2, through
## `goals`, leaving and arriving on the side of `away`.
func detour(ri: int, k1: int, k2: int, goals: Array[Vector2], id: String, grade_ok: float, max_grade: float, away: Vector2) -> Road:
	var rd := roads[ri]
	k1 = _flattest(rd, k1 - 12, k1 + 12)
	k2 = _flattest(rd, k2 - 12, k2 + 12)
	return _link(ri, k1, away, ri, k2, away, goals, id, grade_ok, max_grade, 90.0, 40.0, 50.0, 24.0)


## A fast, gentle road in wide bends: leaves road ri near p1 towards the first of
## the points `via`, follows them in a smooth curve and joins road rj near p2.
## No path search: the points have to keep clear of water, steep ground and (by
## 60 m, away from the two junctions) of every other road and trail.
func gentle(ri: int, p1: Vector2, via: Array[Vector2], rj: int, p2: Vector2, id: String, max_grade: float, run_in := 48.0) -> Road:
	var r1 := roads[ri]
	var r2 := roads[rj]
	var k1 := nearest_index(r1, p1)
	var k2 := nearest_index(r2, p2)
	k1 = _flattest(r1, k1 - 6, k1 + 6)
	k2 = _flattest(r2, k2 - 6, k2 + 6)
	var a := Vector2(r1.points[k1].x, r1.points[k1].z)
	var b := Vector2(r2.points[k2].x, r2.points[k2].z)
	var out := _normal_on(r1, k1, via[0])
	var back := _normal_on(r2, k2, via[via.size() - 1])
	var ctrl: Array[Vector2] = [a, a + out * run_in * 0.5, a + out * run_in]
	ctrl.append_array(via)
	ctrl.append_array([b + back * run_in, b + back * run_in * 0.5, b])
	var plan := _resample(_through(ctrl), ROAD_SPACING)
	for _pass in 3:
		plan = _smooth_open(plan, 5, 8, 8)
	var br := _make_branch(id, plan, r1.points[k1].y, r2.points[k2].y, max_grade)
	br.joins = [{end = 0, road = ri, s = r1.s_of(k1)}, {end = 1, road = rj, s = r2.s_of(k2)}]
	roads.append(br)
	return br


## The other way down from a climb: from the turning loop `top` (a road id) on
## the side of `exit_to` through `goals` to road rj near point k, arriving on the
## side of `away`. Climb, loop and this road make a round course.
func way_down(top: String, exit_to: Vector2, rj: int, k: int, goals: Array[Vector2], id: String, grade_ok: float, max_grade: float, away: Vector2) -> Road:
	var ti := road_index(top)
	if ti < 0:
		return null
	k = _flattest(roads[rj], k - 12, k + 12)
	return _link(ti, _loop_exit(roads[ti], exit_to), exit_to, rj, k, away, goals, id, grade_ok, max_grade, 48.0, 40.0, 50.0, 24.0, 36.0)


## Point of a turning loop on the side of `toward`, at least a fifth of the loop
## away from where the climb arrives (its point 0).
func _loop_exit(ring: Road, toward: Vector2) -> int:
	var n := ring.points.size()
	var c := Vector2.ZERO
	for p in ring.points:
		c += Vector2(p.x, p.z) / n
	var best := n / 2
	var bd := -INF
	for k in range(ceili(n * 0.2), int(n * 0.8) + 1):
		var d := (Vector2(ring.points[k].x, ring.points[k].z) - c).dot((toward - c).normalized())
		if d > bd:
			bd = d
			best = k
	return best


## A road from point k1 of road ri to point k2 of road rj through `goals` (native
## search), square off both, on the sides of away1 and away2. Other roads within
## `free_r` of the junctions may be approached, all others keep `keep_off` away.
func _link(ri: int, k1: int, away1: Vector2, rj: int, k2: int, away2: Vector2, goals: Array[Vector2], id: String, grade_ok: float, max_grade: float,
		free_r: float, keep_off: float, run_in: float, tail: float, own := 0.0) -> Road:
	var r1 := roads[ri]
	var r2 := roads[rj]
	var p0 := Vector2(r1.points[k1].x, r1.points[k1].z)
	var pe := Vector2(r2.points[k2].x, r2.points[k2].z)
	var out := _normal_on(r1, k1, away1)
	var oute := _normal_on(r2, k2, away2)
	var g := goals.duplicate()
	g.append(pe + oute * run_in)
	var plan := _search_plan(p0, out, g, _blocked_mask([p0, pe], free_r, keep_off), grade_ok, [pe + oute * tail, pe], own)
	if plan.size() < 8:
		push_warning("WorldGen: no %s road found" % id)
		return null
	var br := _make_branch(id, plan, r1.points[k1].y, r2.points[k2].y, max_grade)
	br.joins = [{end = 0, road = ri, s = r1.s_of(k1)}, {end = 1, road = rj, s = r2.s_of(k2)}]
	roads.append(br)
	return br


## A climb from road ri at point k towards `target` (native search, winding at
## about `grade_ok`), ending in a turning loop. Returns the loop's centre.
func climb_to(ri: int, k: int, target: Vector2, id: String, loop_id: String, grade_ok := 0.065, radius := RING_R) -> Vector3:
	var rd := roads[ri]
	k = _flattest(rd, k - 12, k + 12)
	var p0 := Vector2(rd.points[k].x, rd.points[k].z)
	var out := _normal_on(rd, k, target)
	var plan := _search_plan(p0, out, [target], _blocked_mask([p0], 70.0, 40.0), grade_ok, [])
	if plan.size() < 8:
		push_warning("WorldGen: no %s road found" % id)
		return Vector3.INF
	var br := _make_branch(id, plan, rd.points[k].y, NAN, MAX_GRADE)
	br.joins = [{end = 0, road = ri, s = rd.s_of(k)}]
	roads.append(br)
	return _turning_loop(roads.size() - 1, loop_id, radius)


## Hairpins straight up the slope from road ri at point k (towards `toward`)
## to about `top`, ending in a turning loop. Returns the loop's centre.
func hairpins_to(ri: int, k: int, toward: Vector2, top: float, id: String, loop_id: String) -> Vector3:
	var rd := roads[ri]
	k = _flattest(rd, k - 30, k + 30)
	var p0 := Vector2(rd.points[k].x, rd.points[k].z)
	var fwd := _normal_on(rd, k, toward)
	var plan := _serpentine(p0, fwd, rd.points[k].y, top)
	if plan.size() < 8:
		push_warning("WorldGen: no %s road found" % id)
		return Vector3.INF
	var pr := _make_graded(id, plan, rd.points[k].y, PASS_GRADE)
	pr.joins = [{end = 0, road = ri, s = rd.s_of(k)}]
	roads.append(pr)
	return _turning_loop(roads.size() - 1, loop_id, HUT_R)


## Singletrack of the valley (after all paved roads, so their indices and shapes
## do not depend on it): a round through the woods of the southern basin and a
## climb to the larch plateau over the east shore with another way down.
func _build_valley_trails() -> void:
	var lake := roads[0]
	trail(0, nearest_index(lake, Vector2(390.0, 492.0)), 0, nearest_index(lake, Vector2(640.0, 474.0)),
		[Vector2(330.0, 660.0), Vector2(0.0, 720.0), Vector2(-350.0, 760.0), Vector2(-640.0, 830.0), Vector2(-660.0, 980.0),
		Vector2(-400.0, 1060.0), Vector2(-130.0, 1170.0), Vector2(180.0, 1090.0), Vector2(450.0, 1110.0), Vector2(720.0, 990.0),
		Vector2(820.0, 800.0), Vector2(660.0, 640.0)], "forest_trail", Vector2(300.0, 1200.0))
	trail(0, nearest_index(lake, Vector2(1190.0, 250.0)), 0, nearest_index(lake, Vector2(1080.0, -310.0)),
		[Vector2(1225.0, 570.0), Vector2(1350.0, 90.0), Vector2(1370.0, 510.0), Vector2(1560.0, 110.0), Vector2(1720.0, -70.0), Vector2(1590.0, -290.0)],
		"ridge_trail", Vector2(1900.0, 30.0))


## Quiet, gentle roads for the flat tour: over the north meadow up to the rim road
## and down again, round the southern woods, and through the western meadow.
## After everything else, so that the older roads and trails stay as they are.
func _build_valley_lanes() -> void:
	var ri := road_index("rim")
	var ci := road_index("climb")
	if ri < 0 or ci < 0:
		return
	gentle(0, Vector2(-760.0, -450.0), [Vector2(-745.0, -570.0), Vector2(-650.0, -650.0), Vector2(-545.0, -685.0), Vector2(-480.0, -750.0), Vector2(-535.0, -810.0), Vector2(-640.0, -790.0),
		Vector2(-725.0, -830.0), Vector2(-690.0, -905.0), Vector2(-590.0, -920.0), Vector2(-505.0, -970.0), Vector2(-475.0, -1060.0)],
		ri, Vector2(-470.0, -1137.0), "meadow_west", 4.6)
	gentle(ri, Vector2(800.0, -860.0), [Vector2(745.0, -775.0), Vector2(670.0, -755.0), Vector2(610.0, -830.0), Vector2(605.0, -930.0), Vector2(545.0, -1000.0), Vector2(480.0, -940.0),
		Vector2(470.0, -830.0), Vector2(440.0, -725.0), Vector2(365.0, -722.0), Vector2(335.0, -840.0), Vector2(335.0, -980.0), Vector2(320.0, -1115.0),
		Vector2(255.0, -1145.0), Vector2(200.0, -1050.0), Vector2(200.0, -920.0), Vector2(185.0, -785.0), Vector2(110.0, -750.0), Vector2(65.0, -850.0),
		Vector2(60.0, -980.0), Vector2(35.0, -1105.0), Vector2(-35.0, -1110.0), Vector2(-70.0, -970.0), Vector2(-80.0, -840.0), Vector2(-135.0, -760.0),
		Vector2(-195.0, -840.0), Vector2(-230.0, -940.0), Vector2(-300.0, -920.0), Vector2(-335.0, -790.0)],
		0, Vector2(-425.0, -640.0), "meadow", 4.6)
	gentle(0, Vector2(770.0, 460.0), [Vector2(800.0, 560.0), Vector2(890.0, 580.0), Vector2(950.0, 650.0), Vector2(935.0, 755.0), Vector2(890.0, 860.0), Vector2(835.0, 960.0),
		Vector2(750.0, 1045.0), Vector2(610.0, 1125.0), Vector2(430.0, 1185.0), Vector2(290.0, 1225.0), Vector2(150.0, 1262.0), Vector2(0.0, 1245.0),
		Vector2(-160.0, 1236.0), Vector2(-300.0, 1205.0), Vector2(-460.0, 1175.0), Vector2(-610.0, 1100.0), Vector2(-720.0, 1000.0), Vector2(-770.0, 890.0),
		Vector2(-840.0, 800.0)],
		ci, Vector2(-860.0, 698.0), "woods_lane", 5.0)
	gentle(ci, Vector2(-150.0, 576.0), [Vector2(-142.0, 534.0), Vector2(-158.0, 515.0), Vector2(-184.0, 507.0), Vector2(-230.0, 507.0), Vector2(-295.0, 512.0), Vector2(-350.0, 512.0),
		Vector2(-388.0, 497.0)],
		0, Vector2(-428.0, 428.0), "south_lane", 4.6, 32.0)
	gentle(0, Vector2(-690.0, 299.0), [Vector2(-735.0, 375.0), Vector2(-705.0, 480.0), Vector2(-725.0, 590.0), Vector2(-810.0, 625.0), Vector2(-862.0, 540.0), Vector2(-850.0, 430.0),
		Vector2(-905.0, 335.0), Vector2(-975.0, 365.0), Vector2(-1000.0, 440.0), Vector2(-1058.0, 448.0), Vector2(-1100.0, 370.0), Vector2(-1100.0, 265.0),
		Vector2(-1025.0, 208.0), Vector2(-945.0, 232.0), Vector2(-868.0, 262.0), Vector2(-825.0, 248.0)],
		0, Vector2(-780.0, 213.0), "west_lane", 4.6)


const TRAIL_SPACING := 2.0      # metres between the points of a trail
const WOODS_STEP := 16.0
const WOODS_RES := 257
## Trails that lead through forest: how much more of it grows around them.
const TRAIL_WOODS := {"forest_trail": 0.42, "whisper_trail": 0.42, "ridge_trail": 0.16, "crag_trail": 0.2}
const TRAIL_GRADE := 11.5       # planned; the rollers come on top
var _trail_noise := FastNoiseLite.new()


## Singletrack from point k1 of road ri to point k2 of road rj through `goals`,
## leaving and arriving on the side of `away`: a narrow path that winds between
## the trees and rolls over the ground instead of cutting through it.
func trail(ri: int, k1: int, rj: int, k2: int, goals: Array[Vector2], id: String, away: Vector2, grade_ok := 0.08) -> Road:
	var r1 := roads[ri]
	var r2 := roads[rj]
	k1 = _flattest(r1, k1 - 10, k1 + 10)
	k2 = _flattest(r2, k2 - 10, k2 + 10)
	var p0 := Vector2(r1.points[k1].x, r1.points[k1].z)
	var pe := Vector2(r2.points[k2].x, r2.points[k2].z)
	var oute := _normal_on(r2, k2, away)
	var g := goals.duplicate()
	g.append(pe + oute * 46.0)
	var plan := _search_plan(p0, _normal_on(r1, k1, away), g, _blocked_mask([p0, pe], 62.0, 26.0), grade_ok, [pe + oute * 20.0, pe], 26.0)
	if plan.size() < 8:
		push_warning("WorldGen: no %s found" % id)
		return null
	var rd := _make_trail(id, plan, r1.points[k1].y, r2.points[k2].y)
	rd.joins = [{end = 0, road = ri, s = r1.s_of(k1)}, {end = 1, road = rj, s = r2.s_of(k2)}]
	roads.append(rd)
	return rd


## A trail from its ground plan: winding, then heights that follow the ground,
## graded by cut and fill like a road's, with rollers and dips on top.
func _make_trail(id: String, plan: Array[Vector2], y0: float, y1: float) -> Road:
	_trail_noise.seed = 4711 + roads.size() * 13
	_trail_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_trail_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	_trail_noise.frequency = 1.0
	var pin := 7
	var pts := _resample(plan, TRAIL_SPACING)
	for _pass in 4:
		pts = _smooth_open(pts, 4, pin, pin)
	pts = _resample(_wind(pts), TRAIL_SPACING)
	_open_bends(pts, 6.5, pin)
	pts = _resample(pts, TRAIL_SPACING)
	var m := pts.size()
	var ys := PackedFloat32Array()
	ys.resize(m)
	for k in m:
		ys[k] = maxf(height_at(pts[k].x, pts[k].y), WATER_LEVEL + 1.2)
	var flat := 6
	var dmax := TRAIL_GRADE / 100.0 * TRAIL_SPACING
	for _round in 4:
		var sm := ys.duplicate()
		for k in m:
			var acc := 0.0
			for o in range(-5, 6):
				acc += ys[clampi(k + o, 0, m - 1)]
			sm[k] = acc / 11.0
		ys = sm
		for k in flat:
			ys[k] = y0
			ys[m - 1 - k] = y1
		var cut := ys.duplicate()
		var fill := ys.duplicate()
		for k in range(1, m):
			cut[k] = minf(cut[k], cut[k - 1] + dmax)
			fill[k] = maxf(fill[k], fill[k - 1] - dmax)
		for k in range(m - 2, -1, -1):
			cut[k] = minf(cut[k], cut[k + 1] + dmax)
			fill[k] = maxf(fill[k], fill[k + 1] - dmax)
		for k in m:
			ys[k] = 0.5 * (cut[k] + fill[k])
	for k in flat:
		ys[k] = y0
		ys[m - 1 - k] = y1
	for k in range(flat, m - flat):
		ys[k] = clampf(ys[k], ys[k - 1] - dmax, ys[k - 1] + dmax)
	for k in range(m - flat - 1, flat - 1, -1):
		ys[k] = clampf(ys[k], ys[k + 1] - dmax, ys[k + 1] + dmax)
	var rolled := ys.duplicate()
	for k in range(flat, m - flat):
		var s := k * TRAIL_SPACING
		var g := absf(ys[mini(k + 4, m - 1)] - ys[maxi(k - 4, 0)]) / (8.0 * TRAIL_SPACING)
		var amp := smoothstep(float(flat), flat + 12.0, float(mini(k, m - 1 - k))) * (1.0 - 0.6 * smoothstep(0.05, 0.11, g))
		rolled[k] += amp * (0.42 * _trail_noise.get_noise_2d(s / 30.0, 11.0) + 0.16 * _trail_noise.get_noise_2d(s / 12.0, 23.0))
	var rd := Road.new()
	rd.id = id
	rd.surface = RidePhysics.SURFACE_TRAIL
	rd.half_width = TRAIL_HALF_W
	for k in m:
		rd.points.append(Vector3(pts[k].x, rolled[k], pts[k].y))
	rd.bake()
	_bank_bends(rd)
	_lay_obstacles(rd)
	return rd


## Bends ride up on their outside like ridden-in ones.
func _bank_bends(rd: Road) -> void:
	var n := rd.points.size()
	var raw := PackedFloat32Array()
	raw.resize(n)
	for k in range(3, n - 3):
		var a := rd.points[k] - rd.points[k - 3]
		var b := rd.points[k + 3] - rd.points[k]
		var turn := Vector2(a.x, a.z).angle_to(Vector2(b.x, b.z)) / (3.0 * TRAIL_SPACING)   # > 0: to the right
		raw[k] = -clampf(turn * 2.4, -0.26, 0.26) * smoothstep(3.0, 14.0, float(mini(k, n - 1 - k)))
	rd.bank.resize(n)
	for k in n:
		var acc := 0.0
		for o in range(-2, 3):
			acc += raw[clampi(k + o, 0, n - 1)]
		rd.bank[k] = acc / 5.0


## Roots across the path where it runs through forest, in batches, and stones
## in the tread, most of them on steep ground.
func _lay_obstacles(rd: Road) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 977 + roads.size() * 31
	var s := 16.0
	while s < rd.length - 16.0:
		var p := rd.sample(s)
		var woods := 0.0 if map == "volcano" else smoothstep(-0.02, 0.14, _forest.get_noise_2d(p.x, p.z) + float(TRAIL_WOODS.get(rd.id, 0.0))) * (1.0 - smoothstep(190.0, 260.0, p.y))
		var batch := smoothstep(0.0, 0.25, _trail_noise.get_noise_2d(s / 34.0, 71.0)) * woods
		if rng.randf() < batch * 0.95 + woods * 0.08:
			rd.add_root(PackedFloat32Array([s, rng.randf_range(-0.6, 0.6), rng.randf_range(-0.7, 0.7), rng.randf_range(0.8, 1.7), rng.randf_range(0.03, 0.065)]))
		s += rng.randf_range(0.3, 1.1)
	s = 14.0
	while s < rd.length - 14.0:
		var p := rd.sample(s)
		var slope := 1.0 - normal_at(p.x, p.z).y
		var rocky := rockiness(p.x, p.z, slope) * smoothstep(-0.15, 0.35, _trail_noise.get_noise_2d(s / 27.0, 97.0))
		if rng.randf() < rocky:
			var lat := rng.randf_range(-0.95, 0.95)
			var size := rng.randf_range(0.07, 0.2)
			rd.add_stone(PackedFloat32Array([s, lat, size, rng.randf_range(0.015, 0.05) * (0.6 + absf(lat)), rng.randf() * TAU]))
		s += rng.randf_range(0.5, 1.6)


## How stony a trail is at a place, 0..1.
func rockiness(x: float, z: float, slope: float) -> float:
	var g := ground_at(x, z)
	var base := 0.35 if map == "volcano" else 0.12
	return clampf(base + 2.6 * smoothstep(0.02, 0.16, slope) * 0.35 + 0.5 * maxf(g.r * 0.6, maxf(g.g, g.a)) + 0.3 * smoothstep(150.0, 260.0, height_at(x, z)), 0.0, 1.0)


## A path swinging from side to side of the given line (points TRAIL_SPACING
## apart), less where the line already bends and not at all near its ends.
func _wind(p: Array[Vector2]) -> Array[Vector2]:
	var n := p.size()
	var out := p.duplicate()
	for k in range(6, n - 6):
		var s := k * TRAIL_SPACING
		var t0 := (p[k] - p[k - 6]).normalized()
		var t1 := (p[k + 6] - p[k]).normalized()
		var bend := absf(t0.angle_to(t1)) / (6.0 * TRAIL_SPACING)
		var amp := smoothstep(8.0, 40.0, float(mini(k, n - 1 - k))) * (1.0 - 0.8 * smoothstep(0.015, 0.06, bend))
		var t := (t0 + t1).normalized()
		out[k] = p[k] + Vector2(-t.y, t.x) * amp * (6.0 * _trail_noise.get_noise_2d(s / 52.0, 3.0) + 1.8 * _trail_noise.get_noise_2d(s / 23.0, 41.0))
	return out


## Relaxes bends tighter than `radius` metres.
func _open_bends(p: Array[Vector2], radius: float, pin: int) -> void:
	for _pass in 60:
		var tight := false
		for k in range(pin, p.size() - pin):
			var a := p[k - 2]
			var b := p[k + 2]
			var turn := absf((p[k] - a).angle_to(b - p[k]))
			if turn / maxf(0.5 * ((p[k] - a).length() + (b - p[k]).length()), 0.1) > 1.0 / radius:
				p[k] = p[k].lerp((a + b) * 0.5, 0.35)
				tight = true
		if not tight:
			break


## Index of the road by id, -1 if there is none.
func road_index(id: String) -> int:
	for i in roads.size():
		if roads[i].id == id:
			return i
	return -1


## Flattens a disc for a building (as the valley's sites): kind, position,
## facing, radius. Returns false where the ground does not allow it.
func try_site(kind: String, p: Vector2, face: Vector2, radius: float, max_rise := 0.45) -> bool:
	if not _site_ok(p, radius, max_rise):
		return false
	_add_site(kind, p, face, radius)
	return true


## A broad shoulder near `want_h` metres within `radius` of `around` (where a
## climb can end in a turning loop).
func find_shoulder(around: Vector2, radius: float, want_h: float) -> Vector2:
	var best := around
	var bs := -INF
	for z in range(int(around.y - radius), int(around.y + radius) + 1, 16):
		for x in range(int(around.x - radius), int(around.x + radius) + 1, 16):
			if Vector2(x, z).distance_to(around) > radius:
				continue
			var h := height_at(x, z)
			if absf(h - want_h) > 60.0:
				continue
			var lo := INF
			var hi := -INF
			for k in 8:
				var a := k * TAU / 8.0
				var hh := height_at(x + cos(a) * 48.0, z + sin(a) * 48.0)
				lo = minf(lo, hh)
				hi = maxf(hi, hh)
			var score := -absf(h - want_h) * 0.8 - (hi - lo) * 2.0
			if score > bs:
				bs = score
				best = Vector2(x, z)
	return best
