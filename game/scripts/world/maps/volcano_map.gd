# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name VolcanoMap
extends RefCounted
## "Fire & ice": a volcanic island coast in the far north. Black sand beaches and
## a lagoon with icebergs in the south (it drains to the sea under a narrow
## bridge), a coastal plain with farms and lupine meadows, a basalt escarpment
## with waterfalls, a plateau with a geothermal field (geysers, hot pools,
## steam), colourful rhyolite mountains in the north-west and a snow-capped
## volcano in the north-east whose lava runs down its southern flank. In the
## south-east a fishing town behind lava walls under an erupting fissure (see
## VolcanoTown). The ring road goes round it all; side roads lead along the
## beach, up to the crater, over the mountains and down to the harbour town.
##
## Ground kinds (WorldGen.ground, RGBA8 on the gameplay grid): R old lava
## field (moss), G fresh black lava, B geothermal ground, A rhyolite.

const COAST_Z := 1230.0
const CLIFF_Z := 300.0
const PLATEAU := 50.0
const VOLC := Vector2(1200.0, -820.0)
const VOLC_R := 1100.0
const VOLC_H := 600.0
const CRATER_R := 120.0
const CRATER_D := 70.0
const GEO := Vector2(-1080.0, -380.0)       # geothermal field
const LAGOON := Vector2(-250.0, 760.0)
const LAGOON_R := Vector2(430.0, 165.0)
const OLD_LAVA := Vector2(900.0, 420.0)    # moss-covered lava field on the plain
const HEADLAND_X := -850.0
const FALLS_X: Array[float] = [-520.0, -40.0]


static func coast_z(gen: WorldGen, x: float) -> float:
	return COAST_Z + 60.0 * gen._warp.get_noise_1d(x * 0.12) + 150.0 * exp(-pow((x - HEADLAND_X) / 230.0, 2.0)) - 70.0 * exp(-pow((x - 900.0) / 400.0, 2.0))


## The escarpment's foot line (z) at x.
static func cliff_z(gen: WorldGen, x: float) -> float:
	return CLIFF_Z + 45.0 * gen._warp.get_noise_1d(x * 0.09 + 300.0) + 25.0 * gen._detail.get_noise_1d(x * 0.15)


## How much of the escarpment is a cliff at x (0: a long gentle slope instead).
static func cliff_span(x: float) -> float:
	return smoothstep(-1150.0, -880.0, x) * (1.0 - smoothstep(320.0, 600.0, x))


static func mountain_amount(gen: WorldGen, x: float, z: float) -> float:
	var e_n := smoothstep(-850.0, -1450.0, z)
	var e_w := smoothstep(-1300.0, -1800.0, x)
	var e_e := smoothstep(1550.0, 1950.0, x) * (1.0 - smoothstep(500.0, 900.0, z))
	var amt := maxf(maxf(e_n, e_w), e_e)
	amt *= smoothstep(250.0, 800.0, coast_z(gen, x) - z)          # not into the sea
	amt *= smoothstep(0.55, 1.0, Vector2(x, z).distance_to(VOLC) / VOLC_R)   # the volcano stands alone
	return amt


static func old_lava(gen: WorldGen, x: float, z: float) -> float:
	var d := Vector2(x, z).distance_to(OLD_LAVA) / 620.0
	d += 0.35 * gen._warp.get_noise_2d(x * 0.18, z * 0.18)
	var foot := smoothstep(1.0, 0.72, Vector2(x, z).distance_to(VOLC) / VOLC_R) * smoothstep(0.0, 1.0, (z - VOLC.y) / 600.0)
	return clampf(maxf(1.0 - smoothstep(0.75, 1.0, d), foot * 0.8), 0.0, 1.0) * smoothstep(120.0, 400.0, coast_z(gen, x) - z)


static func height(gen: WorldGen, x: float, z: float) -> float:
	var hills := gen._hills.get_noise_2d(x, z)
	var det := gen._detail.get_noise_2d(x, z)
	var dc := coast_z(gen, x) - z     # metres inland from the shoreline
	# Seabed, black beach with low dunes, then the coastal plain rising gently.
	var h: float
	if dc < 0.0:
		h = maxf(-30.0, dc * 0.06) - 0.8
	else:
		h = 3.2 * smoothstep(0.0, 50.0, dc) - 0.8 + dc * 0.012
		h += (hills * 0.5 + 0.5) * 9.0 * smoothstep(150.0, 600.0, dc)
		h += 1.4 * (gen._detail.get_noise_2d(x * 2.5, z * 2.5) * 0.5 + 0.5) * smoothstep(20.0, 70.0, dc) * (1.0 - smoothstep(160.0, 260.0, dc))
	# The headland: a basalt bluff dropping into the sea.
	h += 26.0 * exp(-pow((x - HEADLAND_X) / 170.0, 2.0)) * smoothstep(-6.0, 30.0, dc) * (1.0 - smoothstep(260.0, 520.0, dc))
	# The lagoon behind the beach.
	var ld := gen.lake_distance(x, z)
	if ld < 1.6:
		var basin := clampf((ld - 1.0) * 30.0, -9.0, 2.0)
		h = lerpf(minf(h, basin), h, smoothstep(1.05, 1.6, ld))
	# Escarpment (old sea cliff) up to the plateau; a long slope where it fades out.
	var cz := cliff_z(gen, x)
	var cliff := smoothstep(cz + 16.0, cz - 16.0, z)
	var ramp := smoothstep(cz + 520.0, cz - 380.0, z)
	var up := lerpf(ramp, cliff, cliff_span(x))
	h += (PLATEAU + 14.0 * hills + 4.0 * det) * up
	# Geothermal field: a shallow steaming basin.
	h -= 10.0 * (1.0 - smoothstep(120.0, 420.0, Vector2(x, z).distance_to(GEO)))
	# Old lava field: hummocky ground.
	var ol := old_lava(gen, x, z)
	if ol > 0.0:
		h += 2.4 * absf(gen._detail.get_noise_2d(x * 3.5, z * 3.5)) * ol
	# The volcano: a concave cone with ridges, a raised rim and a crater.
	var dv := Vector2(x, z).distance_to(VOLC)
	if dv < VOLC_R:
		var t := 1.0 - dv / VOLC_R
		var cone := VOLC_H * pow(t, 1.7)
		cone += (gen._mount.get_noise_2d(x * 1.6, z * 1.6) * 0.5 + 0.5) * 70.0 * t * (1.0 - t) * 3.0
		var rc := dv / CRATER_R
		cone += 18.0 * exp(-pow((rc - 1.0) / 0.25, 2.0))
		if rc < 1.0:
			cone -= CRATER_D * (1.0 - rc * rc)
		h += cone
	# Mountains round the north and west.
	var m_amt := mountain_amount(gen, x, z)
	if m_amt > 0.0:
		var ridge := gen._mount.get_noise_2d(x, z) * 0.5 + 0.5
		h += (pow(ridge, 1.5) * 420.0 + 50.0) * m_amt
	return h


static func erosion_weight(gen: WorldGen, x: float, z: float) -> float:
	var w := mountain_amount(gen, x, z)
	var dv := Vector2(x, z).distance_to(VOLC) / VOLC_R
	w = maxf(w, smoothstep(1.0, 0.75, dv) * smoothstep(0.1, 0.3, dv) * 0.8)
	return w


## Where the render grid gets rocky detail (mountains, the volcano's upper slopes).
static func rock_weight(gen: WorldGen, x: float, z: float) -> float:
	var m := mountain_amount(gen, x, z)
	var dv := Vector2(x, z).distance_to(VOLC) / VOLC_R
	m = maxf(m * m, smoothstep(0.72, 0.4, dv) * 0.7)
	return m


static func generate(gen: WorldGen) -> void:
	gen.lake_cx = LAGOON.x
	gen.lake_cz = LAGOON.y
	gen.lake_rx = LAGOON_R.x
	gen.lake_rz = LAGOON_R.y
	# The sea reaches to the horizon.
	gen.water_rect = Rect2(-20000.0, -20000.0, 40000.0, 40000.0)   # an island: sea to the horizon all round
	gen.features = {lava = [], geysers = [], pools = [], vents = [], falls = [], stacks = [], columns = []}
	var t := Time.get_ticks_msec()
	gen._build_heights()
	t = _lap("heights", t)
	_lava_paths(gen)
	VolcanoTown.reserve(gen)
	t = _lap("lava", t)
	_roads(gen)
	t = _lap("roads", t)
	gen._carve_road()
	gen._refine()
	t = _lap("carve, refine", t)
	_carve_lava(gen)
	_falls(gen)
	t = _lap("lava, falls", t)
	VolcanoTown.shape(gen)
	_outlet(gen)
	t = _lap("town, outlet", t)
	gen.river = Waterway.make(gen)
	t = _lap("river", t)
	_sites(gen)
	_sea_stacks(gen)
	t = _lap("sites", t)
	_bake_ground(gen)
	gen.heights = TerrainBake.downsample2(gen.fine_heights, WorldGen.FRES)
	_lap("ground", t)


static func _lap(what: String, t0: int) -> int:
	var t := Time.get_ticks_msec()
	print("  volcano %s: %d ms" % [what, t - t0])
	return t


# --- Lava ---------------------------------------------------------------------------

## Three lava rivers from the crater rim down the southern flank, meandering a
## little on the way; the roads keep off them.
static func _lava_paths(gen: WorldGen) -> void:
	var specs := [[80.0, 0.66], [54.0, 0.6], [106.0, 0.56]]
	for sp: Array in specs:
		var a := deg_to_rad(float(sp[0]))
		var dir := Vector2(cos(a), sin(a))
		var p := VOLC + dir * CRATER_R * 1.1
		var pts := PackedVector3Array()
		for step in 900:
			var e := 6.0
			var gx := gen.height_at(p.x + e, p.y) - gen.height_at(p.x - e, p.y)
			var gz := gen.height_at(p.x, p.y + e) - gen.height_at(p.x, p.y - e)
			var down := -Vector2(gx, gz).normalized()
			var wob := gen._warp.get_noise_1d(step * 0.6 + float(sp[0]) * 7.0) * 0.7
			dir = (dir * 0.8 + down.rotated(wob) * 0.2).normalized()
			p += dir * 4.0
			pts.append(Vector3(p.x, gen.height_at(p.x, p.y), p.y))
			if p.distance_to(VOLC) > VOLC_R * float(sp[1]):
				break
		gen.features.lava.append(pts)
		for k in range(0, pts.size(), 4):
			gen.block_disc(Vector2(pts[k].x, pts[k].z), 70.0)


## A channel along each lava river with raised levees (render grid).
static func _carve_lava(gen: WorldGen) -> void:
	var discs: Array = []
	for flow: PackedVector3Array in gen.features.lava:
		var n := flow.size()
		for k in range(0, n, 2):
			var f := float(k) / maxf(n - 1, 1)
			discs.append([Vector2(flow[k].x, flow[k].z), lerpf(5.0, 11.0, f), 2.2, 0.9])   # widens as it slows
	# Hot pools and the geysers' basins: bowls with a low sinter rim.
	for q: Dictionary in gen.features.pools:
		discs.append([Vector2(q.pos.x, q.pos.z), float(q.radius), 1.8, 0.35])
	for g: Dictionary in gen.features.geysers:
		discs.append([Vector2(g.pos.x, g.pos.z), 2.5 + 3.0 * float(g.size), 1.4, 0.5])
	_shape(gen, discs)
	for flow: PackedVector3Array in gen.features.lava:
		for k in flow.size():
			flow[k].y = gen.height_at(flow[k].x, flow[k].z)
	# Water level of each pool: just below the lowest point of its rim.
	for q: Dictionary in gen.features.pools + gen.features.geysers:
		var c := Vector2(q.pos.x, q.pos.z)
		var r: float = q.radius if q.has("radius") else 2.5 + 3.0 * float(q.size)
		var rim := INF
		for k in 16:
			var a := TAU * k / 16.0
			rim = minf(rim, gen.height_at(c.x + cos(a) * r * 1.05, c.y + sin(a) * r * 1.05))
		q.level = rim - 0.12
		q.pos = Vector3(c.x, gen.height_at(c.x, c.y), c.y)


## Digs discs [centre, radius, depth, levee height] into the render grid: where
## discs overlap the deepest dig and the highest levee win (nothing adds up).
static func _shape(gen: WorldGen, discs: Array) -> void:
	var dig := {}
	var lev := {}
	for dc: Array in discs:
		var c: Vector2 = dc[0]
		var w: float = dc[1]
		var depth: float = dc[2]
		var levee: float = dc[3]
		var reach := w * 2.2
		var i0 := maxi(0, int((c.x - reach + WorldGen.HALF) / WorldGen.FSTEP))
		var i1 := mini(WorldGen.FRES - 1, int((c.x + reach + WorldGen.HALF) / WorldGen.FSTEP) + 1)
		var j0 := maxi(0, int((c.y - reach + WorldGen.HALF) / WorldGen.FSTEP))
		var j1 := mini(WorldGen.FRES - 1, int((c.y + reach + WorldGen.HALF) / WorldGen.FSTEP) + 1)
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				var d := Vector2(-WorldGen.HALF + i * WorldGen.FSTEP, -WorldGen.HALF + j * WorldGen.FSTEP).distance_to(c) / w
				if d > 2.2:
					continue
				var k := j * WorldGen.FRES + i
				var dd := -depth * (1.0 - smoothstep(0.6, 1.0, d))
				if dd < float(dig.get(k, 0.0)):
					dig[k] = dd
				var lv := levee * exp(-pow((d - 1.35) / 0.3, 2.0))
				if lv > float(lev.get(k, 0.0)):
					lev[k] = lv
	for k: int in lev:
		if not dig.has(k) or float(dig[k]) > -0.05:
			gen.fine_heights[k] += float(lev[k])
	for k: int in dig:
		gen.fine_heights[k] += float(dig[k])


# --- Geothermal field ------------------------------------------------------------------

## Geysers (a big one that erupts every minute or two, a lively small one),
## hot pools and steam vents in the basin, just off the ring road.
static func _geothermal(gen: WorldGen) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5151
	var ring := gen.roads[0]
	var k := gen.nearest_index(ring, GEO)
	var rp := Vector2(ring.points[k].x, ring.points[k].z)
	var n := gen._normal_on(ring, k, GEO)
	var t := Vector2(-n.y, n.x)
	var spots := [
		{pos = rp + n * 62.0 + t * 10.0, size = 1.0, period = 95.0, offset = 20.0},
		{pos = rp + n * 70.0 - t * 75.0, size = 0.55, period = 24.0, offset = 0.0},
		{pos = rp + n * 150.0 + t * 90.0, size = 0.4, period = 41.0, offset = 9.0},
	]
	for g: Dictionary in spots:
		var p: Vector2 = g.pos
		g.pos = Vector3(p.x, gen.height_at(p.x, p.y), p.y)
		gen.features.geysers.append(g)
		gen.block_disc(p, 40.0)
	var centre := rp + n * 140.0
	gen.features.geo_centre = Vector3(centre.x, gen.height_at(centre.x, centre.y), centre.y)
	for i in 14:
		var a := rng.randf() * TAU
		var r := rng.randf_range(40.0, 190.0)
		var p := centre + Vector2(cos(a), sin(a)) * r
		if gen.road_distance(p.x, p.y) < 30.0:
			continue
		var near := false
		for g: Dictionary in gen.features.geysers:
			if Vector2(g.pos.x, g.pos.z).distance_to(p) < 30.0:
				near = true
		for q: Dictionary in gen.features.pools:
			if Vector2(q.pos.x, q.pos.z).distance_to(p) < 28.0:
				near = true
		if near or gen.features.pools.size() >= 6:
			continue
		gen.features.pools.append({pos = Vector3(p.x, gen.height_at(p.x, p.y), p.y), radius = rng.randf_range(5.0, 10.0), milky = rng.randf() < 0.5})
		gen.block_disc(p, 26.0)
	for i in 26:
		var a := rng.randf() * TAU
		var r := rng.randf_range(20.0, 300.0)
		var p := centre + Vector2(cos(a), sin(a)) * r
		if gen.road_distance(p.x, p.y) > 14.0:
			gen.features.vents.append(Vector3(p.x, gen.height_at(p.x, p.y), p.y))


# --- Roads ---------------------------------------------------------------------------

static func _roads(gen: WorldGen) -> void:
	# Ring road: along the foot of the escarpment, up the long slope east of it,
	# across the plateau past the geothermal field, down the long western slope.
	var p0 := Vector2(-260.0, 455.0)
	var goals: Array[Vector2] = [Vector2(560.0, 470.0), Vector2(680.0, 180.0), Vector2(330.0, -380.0),
		Vector2(-150.0, -480.0), Vector2(-700.0, -450.0), GEO + Vector2(30.0, 120.0), Vector2(-1260.0, 60.0),
		Vector2(-1120.0, 440.0)]
	if not gen.loop_through(p0, Vector2.RIGHT, goals, 0.05, "ring"):
		return
	var ring := gen.roads[0]
	gen._road_dist.resize(0)
	_ring_distance(gen)
	_geothermal(gen)
	# Beach road: off the ring west of the lagoon, along the spit between the
	# lagoon and the sea, back up to the ring east of it.
	var k1 := gen.nearest_index(ring, Vector2(-1000.0, 470.0))
	var k2 := gen.nearest_index(ring, Vector2(430.0, 480.0))
	gen.detour(0, k1, k2, [Vector2(-930.0, 820.0), Vector2(-560.0, 1050.0), Vector2(60.0, 1065.0), Vector2(380.0, 900.0)],
		"coast", 0.03, 4.0, Vector2(-250.0, 1100.0))
	# Crater road: round the volcano's foot below the lava fronts and up its
	# flank to a turning loop under the rim.
	var kc := gen.nearest_index(ring, Vector2(330.0, -380.0))
	var dir := Vector2(cos(deg_to_rad(150.0)), sin(deg_to_rad(150.0)))
	gen.features.crater_view = gen.climb_to(0, kc, VOLC + dir * 330.0, "crater", "crater_top", 0.065)
	# Highland road: up into the coloured mountains to a hut on a shoulder.
	var kh := gen.nearest_index(ring, Vector2(-780.0, -450.0))
	var top := gen.find_shoulder(Vector2(-950.0, -1150.0), 380.0, 250.0)
	gen.features.hut = gen.climb_to(0, kh, top, "highland", "highland_top", 0.065, WorldGen.HUT_R)
	# Harbour road: from the ring road down through the fissure town to the beach road.
	VolcanoTown.road(gen)
	# The other ways down, so that the climbs are round courses.
	gen.way_down("crater_top", Vector2(600.0, -700.0), 0, gen.nearest_index(ring, Vector2(160.0, -590.0)), [], "crater_west", 0.065, 8.5, Vector2(300.0, -900.0))
	gen.way_down("highland_top", Vector2(-500.0, -1200.0), 0, gen.nearest_index(ring, Vector2(-470.0, -520.0)),
		[Vector2(-70.0, -1085.0), Vector2(-480.0, -930.0)], "highland_east", 0.065, 8.5, Vector2(-470.0, -900.0))
	# Singletrack (after all paved roads): across the plateau between the steaming
	# field and the lip of the waterfalls, and over the rhyolite ridge in the west.
	gen.trail(0, gen.nearest_index(ring, Vector2(420.0, -70.0)), 0, gen.nearest_index(ring, Vector2(450.0, 60.0)),
		[Vector2(250.0, -240.0), Vector2(0.0, -340.0), Vector2(-240.0, -250.0), Vector2(-460.0, -390.0), Vector2(-680.0, -290.0),
		Vector2(-900.0, -120.0), Vector2(-1060.0, 60.0), Vector2(-880.0, 190.0), Vector2(-600.0, 225.0), Vector2(-400.0, 70.0),
		Vector2(-180.0, 225.0), Vector2(60.0, 90.0), Vector2(250.0, 170.0)],
		"lava_trail", Vector2(-300.0, 0.0))
	gen.trail(0, gen.nearest_index(ring, Vector2(-1250.0, 110.0)), 0, gen.nearest_index(ring, Vector2(-1200.0, 350.0)),
		[Vector2(-1420.0, 50.0), Vector2(-1570.0, 180.0), Vector2(-1690.0, 340.0), Vector2(-1760.0, 520.0), Vector2(-1650.0, 670.0),
		Vector2(-1490.0, 740.0), Vector2(-1350.0, 600.0)],
		"cinder_trail", Vector2(-1800.0, 300.0))
	# Quiet, gentle roads for the flat tour (after everything else, so that the older
	# roads and trails stay as they are): along the eastern slope, over the old lava
	# below it, round the lighthouse headland and the western beach, and over the plain.
	var coast := gen.road_index("coast")
	var town := gen.road_index("harbour")
	gen.gentle(0, Vector2(288.0, 456.0), [Vector2(262.0, 525.0), Vector2(242.0, 615.0), Vector2(231.0, 705.0), Vector2(236.0, 800.0), Vector2(266.0, 884.0), Vector2(320.0, 884.0),
		Vector2(348.0, 815.0), Vector2(326.0, 730.0), Vector2(310.0, 650.0), Vector2(318.0, 570.0), Vector2(334.0, 520.0)],
		0, Vector2(352.0, 458.0), "lagoon", 4.6)
	gen.gentle(0, Vector2(700.0, 278.0), [Vector2(785.0, 255.0), Vector2(865.0, 212.0), Vector2(970.0, 190.0), Vector2(1090.0, 178.0), Vector2(1210.0, 171.0), Vector2(1330.0, 167.0),
		Vector2(1440.0, 167.0), Vector2(1540.0, 184.0), Vector2(1590.0, 240.0), Vector2(1535.0, 294.0), Vector2(1400.0, 280.0), Vector2(1280.0, 262.0),
		Vector2(1200.0, 252.0), Vector2(1115.0, 252.0), Vector2(1072.0, 297.0), Vector2(1118.0, 342.0), Vector2(1200.0, 348.0), Vector2(1280.0, 350.0),
		Vector2(1370.0, 354.0), Vector2(1475.0, 362.0), Vector2(1578.0, 402.0), Vector2(1570.0, 480.0), Vector2(1450.0, 504.0), Vector2(1320.0, 488.0),
		Vector2(1210.0, 466.0), Vector2(1130.0, 415.0), Vector2(1050.0, 364.0), Vector2(950.0, 345.0), Vector2(860.0, 350.0), Vector2(795.0, 362.0)],
		town, Vector2(716.0, 393.0), "slope", 4.6)
	gen.gentle(town, Vector2(797.0, 432.0), [Vector2(772.0, 500.0), Vector2(715.0, 550.0), Vector2(675.0, 610.0), Vector2(600.0, 610.0), Vector2(510.0, 610.0), Vector2(476.0, 690.0),
		Vector2(484.0, 810.0), Vector2(530.0, 905.0), Vector2(590.0, 865.0), Vector2(592.0, 750.0), Vector2(638.0, 672.0), Vector2(688.0, 740.0),
		Vector2(684.0, 860.0), Vector2(672.0, 965.0), Vector2(735.0, 1012.0), Vector2(788.0, 945.0), Vector2(775.0, 840.0), Vector2(770.0, 740.0),
		Vector2(820.0, 695.0)],
		town, Vector2(889.0, 659.0), "moss", 4.6)
	gen.gentle(town, Vector2(640.0, 1084.0), [Vector2(618.0, 1140.0), Vector2(550.0, 1158.0), Vector2(480.0, 1120.0), Vector2(440.0, 1045.0), Vector2(388.0, 985.0), Vector2(322.0, 998.0),
		Vector2(285.0, 1080.0), Vector2(215.0, 1138.0), Vector2(120.0, 1145.0), Vector2(35.0, 1125.0)],
		coast, Vector2(0.0, 1056.0), "dunes", 4.6)
	gen.gentle(coast, Vector2(-520.0, 1038.0), [Vector2(-528.0, 1098.0), Vector2(-590.0, 1140.0), Vector2(-660.0, 1180.0), Vector2(-735.0, 1225.0), Vector2(-815.0, 1258.0), Vector2(-900.0, 1255.0),
		Vector2(-990.0, 1220.0), Vector2(-1062.0, 1155.0), Vector2(-1025.0, 1098.0), Vector2(-940.0, 1092.0), Vector2(-850.0, 1112.0), Vector2(-770.0, 1090.0),
		Vector2(-722.0, 1020.0)],
		coast, Vector2(-690.0, 938.0), "headland", 4.6)
	gen.gentle(coast, Vector2(-800.0, 888.0), [Vector2(-850.0, 945.0), Vector2(-930.0, 985.0), Vector2(-1030.0, 1005.0), Vector2(-1130.0, 1060.0), Vector2(-1250.0, 1110.0), Vector2(-1400.0, 1120.0),
		Vector2(-1550.0, 1125.0), Vector2(-1700.0, 1140.0), Vector2(-1850.0, 1148.0), Vector2(-1935.0, 1138.0), Vector2(-1960.0, 1100.0), Vector2(-1925.0, 1066.0),
		Vector2(-1830.0, 1062.0), Vector2(-1720.0, 1050.0), Vector2(-1600.0, 1020.0), Vector2(-1460.0, 990.0), Vector2(-1340.0, 950.0), Vector2(-1250.0, 870.0),
		Vector2(-1215.0, 760.0), Vector2(-1213.0, 650.0), Vector2(-1195.0, 555.0), Vector2(-1140.0, 510.0), Vector2(-1083.0, 560.0), Vector2(-1078.0, 670.0),
		Vector2(-1078.0, 770.0), Vector2(-1030.0, 840.0)],
		coast, Vector2(-938.0, 812.0), "beach", 4.6)
	gen.gentle(coast, Vector2(-959.0, 590.0), [Vector2(-895.0, 588.0), Vector2(-858.0, 540.0), Vector2(-845.0, 460.0), Vector2(-785.0, 405.0), Vector2(-715.0, 430.0), Vector2(-705.0, 530.0),
		Vector2(-760.0, 620.0), Vector2(-815.0, 700.0), Vector2(-805.0, 785.0), Vector2(-745.0, 795.0), Vector2(-725.0, 710.0), Vector2(-685.0, 620.0),
		Vector2(-640.0, 540.0), Vector2(-625.0, 460.0), Vector2(-570.0, 430.0), Vector2(-525.0, 490.0), Vector2(-475.0, 490.0)],
		0, Vector2(-425.0, 402.0), "plain", 4.6)


## Road distances for the geothermal placement (the full carve comes later).
static func _ring_distance(gen: WorldGen) -> void:
	var d := PackedFloat32Array()
	d.resize(WorldGen.RES * WorldGen.RES)
	d.fill(1e9)
	for p in gen.roads[0].points:
		var ci := roundi((p.x + WorldGen.HALF) / WorldGen.STEP)
		var cj := roundi((p.z + WorldGen.HALF) / WorldGen.STEP)
		for dj in range(-6, 7):
			for di in range(-6, 7):
				var i := ci + di
				var j := cj + dj
				if i >= 0 and j >= 0 and i < WorldGen.RES and j < WorldGen.RES:
					var x := -WorldGen.HALF + i * WorldGen.STEP
					var z := -WorldGen.HALF + j * WorldGen.STEP
					var k := j * WorldGen.RES + i
					d[k] = minf(d[k], Vector2(x - p.x, z - p.z).length())
	gen._road_dist = d


# --- Waterfalls and sea stacks ------------------------------------------------------------

## Two waterfalls over the escarpment: a notch at the lip, a plunge pool below.
static func _falls(gen: WorldGen) -> void:
	for x: float in FALLS_X:
		var cz := cliff_z(gen, x)
		var top := Vector2(x, cz - 22.0)
		var bottom := Vector2(x, cz + 24.0)
		# Notch in the lip, pool at the foot.
		_shape(gen, [[top, 9.0, 2.5, 0.0], [bottom, 13.0, 3.0, 0.6]])
		var ty := gen.height_at(top.x, top.y)
		var by := gen.height_at(bottom.x, bottom.y)
		gen.features.falls.append({top = Vector3(x, ty + 0.6, cz - 14.0), bottom = Vector3(x, by, bottom.y), width = 9.0,
			pool = Vector3(bottom.x, by + 1.6, bottom.y), pool_r = 14.0})
		# Basalt columns flank the fall.
		for side: float in [-1.0, 1.0]:
			for k in 4:
				var cx := x + side * (16.0 + k * 9.0)
				gen.features.columns.append(Vector3(cx, gen.height_at(cx, cz + 6.0), cz + 6.0))


## Basalt sea stacks off the headland, and columns along its cliffs.
static func _sea_stacks(gen: WorldGen) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 909
	for k in 5:
		var x := HEADLAND_X + 260.0 + k * 55.0 + rng.randf_range(-15.0, 15.0)
		var z := coast_z(gen, x) + 90.0 + rng.randf_range(0.0, 120.0)
		gen.features.stacks.append({pos = Vector3(x, gen.height_at(x, z), z), height = rng.randf_range(28.0, 62.0), radius = rng.randf_range(8.0, 16.0)})


## The lagoon drains to the sea under the beach road (a narrow bridge); icebergs
## drift in it and the surf strands lumps of ice on the black sand by the mouth.
static func _outlet(gen: WorldGen) -> void:
	var ci := gen.road_index("coast")
	if ci < 0:
		return
	var coast := gen.roads[ci]
	var best := -1
	var bd := INF
	for k in range(20, coast.points.size() - 20):
		var p := coast.points[k]
		var d := absf(p.x - (LAGOON.x + 60.0))
		if p.z > LAGOON.y and d < bd:
			bd = d
			best = k
	if best < 0:
		return
	var rp := coast.points[best]
	var mid := Vector2(rp.x, rp.z)
	var a := Vector2(rp.x - 20.0, LAGOON.y + LAGOON_R.y * 0.55)
	var b := Vector2(rp.x + 25.0, coast_z(gen, rp.x + 25.0) + 30.0)
	var line: Array[Vector2] = []
	for seg: Array in [[a, mid], [mid, b]]:
		var n := int((seg[0] as Vector2).distance_to(seg[1]) / 2.0)
		for i in n:
			line.append((seg[0] as Vector2).lerp(seg[1], float(i) / n))
	line.append(b)
	var reach := 22.0
	var lo := Vector2(minf(a.x, b.x) - reach, a.y - reach)
	var hi := Vector2(maxf(a.x, b.x) + reach, b.y + reach)
	for j in range(int((lo.y + WorldGen.HALF) / WorldGen.FSTEP), int((hi.y + WorldGen.HALF) / WorldGen.FSTEP) + 1):
		for i in range(int((lo.x + WorldGen.HALF) / WorldGen.FSTEP), int((hi.x + WorldGen.HALF) / WorldGen.FSTEP) + 1):
			var q := Vector2(-WorldGen.HALF + i * WorldGen.FSTEP, -WorldGen.HALF + j * WorldGen.FSTEP)
			var d := INF
			for k in line.size() - 1:
				d = minf(d, VolcanoTown._seg_dist(q, line[k], line[k + 1]))
			if d < reach:
				var k := j * WorldGen.FRES + i
				gen.fine_heights[k] = minf(gen.fine_heights[k], lerpf(-2.4, gen.fine_heights[k], smoothstep(8.0, reach, d)))
	gen.features.bridge = {road = ci, s = coast.s_of(best), half = 21.0}
	# Icebergs, most of them near the outlet; a few in it and out at sea.
	var rng := RandomNumberGenerator.new()
	rng.seed = 1717
	var bergs: Array = []
	var tries := 0
	while bergs.size() < 26 and tries < 600:
		tries += 1
		var p := Vector2(LAGOON.x + rng.randf_range(-0.9, 0.9) * LAGOON_R.x, LAGOON.y + rng.randf_range(-0.85, 0.85) * LAGOON_R.y)
		if gen.lake_distance(p.x, p.y) > 0.86 or gen.height_at(p.x, p.y) > -2.0:
			continue
		if rng.randf() > 0.3 + 0.7 * (1.0 - smoothstep(0.0, 380.0, absf(p.x - a.x))):
			continue
		var size := rng.randf_range(2.5, 6.0) * (1.0 + 1.6 * pow(rng.randf(), 3.0))
		var free := true
		for o: Array in bergs:
			if p.distance_to(Vector2((o[0] as Vector3).x, (o[0] as Vector3).z)) < (size + float(o[1])) * 1.3:
				free = false
		if free:
			bergs.append([Vector3(p.x, 0.0, p.y), size, rng.randf() * TAU])
	for k in 3:
		var p := mid.lerp(b, 0.35 + 0.18 * k) + Vector2(rng.randf_range(-3.0, 3.0), 0.0)
		bergs.append([Vector3(p.x, 0.0, p.y), rng.randf_range(1.2, 2.2), rng.randf() * TAU])
	for k in 6:
		var p := b + Vector2(rng.randf_range(-70.0, 70.0), rng.randf_range(0.0, 60.0))
		if gen.height_at(p.x, p.y) < -1.5:
			bergs.append([Vector3(p.x, 0.0, p.y), rng.randf_range(1.5, 3.8), rng.randf() * TAU])
	var chunks: Array = []
	for k in 160:
		if chunks.size() >= 55:
			break
		var x := b.x + rng.randf_range(-110.0, 110.0)
		if absf(x - b.x) < 14.0:
			continue
		var z := coast_z(gen, x) - rng.randf_range(-4.0, 22.0)
		var y := gen.height_at(x, z)
		if y < 0.12 or y > 1.6:
			continue
		chunks.append([Vector3(x, y, z), rng.randf_range(0.3, 1.0) * (1.0 + pow(rng.randf(), 3.0)), rng.randf() * TAU])
	gen.features.ice = {bergs = bergs, chunks = chunks}


# --- Buildings ---------------------------------------------------------------------------

static func _sites(gen: WorldGen) -> void:
	var ring := gen.roads[0]
	var rng := RandomNumberGenerator.new()
	rng.seed = 3131
	# Church on the plain between the ring road and the lagoon.
	for x: float in [-120.0, -40.0, -220.0, 60.0, -320.0]:
		var k := gen.nearest_index(ring, Vector2(x, 455.0))
		var rp := ring.points[k]
		var done := false
		for d: float in [50.0, 65.0, 80.0]:
			if gen.try_site("church", Vector2(rp.x, rp.z + d), Vector2(rp.x, rp.z), 9.0):
				done = true
				break
		if done:
			break
	# Lighthouse on the headland.
	var hx := HEADLAND_X
	for dz: float in [70.0, 90.0, 110.0, 130.0]:
		var p := Vector2(hx, coast_z(gen, hx) - dz)
		if gen.try_site("lighthouse", p, Vector2(hx, coast_z(gen, hx) + 300.0), 6.0, 0.8):
			break
	# Farms along the ring road on the plain, a turf farmstead by the geothermal field.
	gen._farms_along(ring, 4, rng)
	for a in 12:
		var ang := a * TAU / 12.0
		var p := GEO + Vector2(cos(ang), sin(ang)) * 300.0
		if gen.try_site("turf", p, GEO, 11.0):
			break
	var ci := gen.road_index("coast")
	if ci >= 0:
		var coast := gen.roads[ci]
		var k := int(coast.points.size() * 0.15)
		var rp := coast.points[k]
		for d: float in [45.0, 60.0, -45.0, -60.0]:
			if gen.try_site("turf", Vector2(rp.x + d, rp.z - absf(d) * 0.5), Vector2(rp.x, rp.z), 11.0):
				break
	if gen.features.get("hut", Vector3.INF) != Vector3.INF:
		var hut: Vector3 = gen.features.hut
		var hi := gen.road_index("highland")
		var arrive := gen.roads[hi].points[gen.roads[hi].points.size() - 1]
		gen._flatten(Vector2(hut.x, hut.z), hut.y, WorldGen.HUT_R - 7.0, 9.0)
		var dh := Vector2(arrive.x - hut.x, arrive.z - hut.z).normalized()
		gen.sites.append({kind = "hut", pos = hut, yaw = atan2(dh.x, dh.y), radius = 8.0})


# --- Ground kinds -----------------------------------------------------------------------

static func _bake_ground(gen: WorldGen) -> void:
	var res := WorldGen.RES
	var g := PackedByteArray()
	g.resize(res * res * 4)
	for j in res:
		var z := -WorldGen.HALF + j * WorldGen.STEP
		for i in res:
			var x := -WorldGen.HALF + i * WorldGen.STEP
			var k := (j * res + i) * 4
			g[k] = int(old_lava(gen, x, z) * 255.0)
			var dg := Vector2(x, z).distance_to(GEO) / 290.0 + 0.25 * gen._warp.get_noise_2d(x * 0.3, z * 0.3)
			g[k + 2] = int((1.0 - smoothstep(0.55, 1.0, dg)) * 255.0)
			var rhy := mountain_amount(gen, x, z) * smoothstep(400.0, -600.0, x)
			g[k + 3] = int(clampf(rhy * 1.4, 0.0, 1.0) * 255.0)
	# Fresh lava: a black apron round each river, wider down the flow.
	for flow: PackedVector3Array in gen.features.lava:
		var n := flow.size()
		for q in range(0, n, 3):
			var p := flow[q]
			var r := lerpf(26.0, 70.0, float(q) / maxf(n - 1, 1))
			_stamp(g, Vector2(p.x, p.z), r, 1)
	# The upper cone is fresh cinder too.
	for j in res:
		var z := -WorldGen.HALF + j * WorldGen.STEP
		for i in res:
			var x := -WorldGen.HALF + i * WorldGen.STEP
			var dv := Vector2(x, z).distance_to(VOLC) / VOLC_R
			if dv < 0.5:
				var k := (j * res + i) * 4 + 1
				g[k] = maxi(g[k], int(smoothstep(0.5, 0.2, dv) * 200.0))
	VolcanoTown.ground(gen, g)
	gen.ground = g


static func _stamp(g: PackedByteArray, c: Vector2, r: float, ch: int) -> void:
	var res := WorldGen.RES
	var ci := roundi((c.x + WorldGen.HALF) / WorldGen.STEP)
	var cj := roundi((c.y + WorldGen.HALF) / WorldGen.STEP)
	var reach := int(ceil(r / WorldGen.STEP))
	for dj in range(-reach, reach + 1):
		for di in range(-reach, reach + 1):
			var i := ci + di
			var j := cj + dj
			if i < 0 or j < 0 or i >= res or j >= res:
				continue
			var d := Vector2(di, dj).length() * WorldGen.STEP / r
			if d < 1.0:
				var k := (j * res + i) * 4 + ch
				g[k] = maxi(g[k], int((1.0 - smoothstep(0.5, 1.0, d)) * 255.0))


# --- Routes ------------------------------------------------------------------------------

static func routes(w: WorldGen) -> Array[Route]:
	var out: Array[Route] = []
	var ring := w.roads[0]
	var L := ring.length
	var add := func(id: String, legs: Array) -> void:
		Route.add_pair(out, w, id, legs)
	add.call("ring", [[0, 0.0, L]])
	var bi := w.road_index("coast")
	var ci := w.road_index("crater")
	var hi := w.road_index("highland")
	var ti := w.road_index("harbour")
	var cwi := w.road_index("crater_west")
	var hei := w.road_index("highland_east")
	if bi < 0 or ci < 0 or hi < 0 or ti < 0 or cwi < 0 or hei < 0:
		return out
	# Junctions on the ring road, in riding order from under the cliffs (s = 0).
	var coast := w.roads[bi]
	var town := w.roads[ti]
	var j2 := float(coast.joins[1].s)           # south-east, the beach road comes back
	var jt := float(town.joins[0].s)            # east, down to the harbour
	var jc := float(w.roads[ci].joins[0].s)     # north-east, up to the crater
	var jcw := float(w.roads[cwi].joins[1].s)   # north, down from the crater
	var jhe := float(w.roads[hei].joins[1].s)   # north, down from the hut
	var jh := float(w.roads[hi].joins[0].s)     # north-west, up to the hut
	var j1 := float(coast.joins[0].s)           # south-west, the beach road leaves
	var jx := float(town.joins[1].s)            # on the beach road: from the harbour
	var crater := Route.over(w, ci, ci + 1, cwi)
	var high := Route.over(w, hi, hi + 1, hei)
	# Black beach: east along the escarpment, back west by the sea.
	add.call("coast", [[0, 0.0, j2], [bi, coast.length, -coast.length], [0, j1, L - j1]])
	# Crater: round the volcano's foot and up its flank, down the north side.
	add.call("crater_loop", [[0, 0.0, jc]] + crater + [[0, jcw, L - jcw]])
	# Rainbow mountains: up the long western slope and through the steaming field
	# to the hut, down the eastern side and home past the crater.
	add.call("highland_loop", [[0, L, -(L - jh)]] + high + [[0, jhe, -jhe]])
	# Lava walls: down past the lagoon and through the walls to the harbour, home along the black beach.
	add.call("fissure", [[0, 0.0, jt], [ti, 0.0, town.length], [bi, jx, -jx], [0, j1, L - j1]])
	# Saga: crater, rainbow mountains, black beach and the harbour town in one round.
	var st := maxf(j2, jt) + 100.0
	add.call("saga_loop", [[0, st, jc - st]] + crater + [[0, jcw, jhe - jcw]] + Route.reverse_legs(high, w)
		+ [[0, jh, j1 - jh], [bi, 0.0, jx], [ti, town.length, -town.length], [0, jt, st - jt]])
	# Flat: up the ring road's gentle side, along the eastern slope and over the old
	# lava to the harbour, back by the dunes, round the headland and over the plain.
	var fi := PackedInt32Array()
	for id: String in ["lagoon", "slope", "moss", "dunes", "headland", "beach", "plain"]:
		fi.append(w.road_index(id))
	if not fi.has(-1):
		var a := PackedFloat32Array()  # where each of them leaves its road
		var b := PackedFloat32Array()  # and where it ends
		var legs: Array = []           # each of them whole
		for i in fi:
			a.append(float(w.roads[i].joins[0].s))
			b.append(float(w.roads[i].joins[1].s))
			legs.append([i, 0.0, w.roads[i].length])
		add.call("moss_loop", [[0, 0.0, a[0]], legs[0], [0, b[0], a[1] - b[0]], legs[1], [ti, b[1], a[2] - b[1]], legs[2],
			[ti, b[2], a[3] - b[2]], legs[3], [bi, b[3], a[4] - b[3]], legs[4], [bi, b[4], a[5] - b[4]], legs[5],
			[bi, b[5], a[6] - b[5]], legs[6], [0, b[6], L - b[6]]])
	# Singletrack: across the plateau, and over the rhyolite ridge.
	Route.add_trail(out, w, "lava_loop", w.road_index("lava_trail"))
	Route.add_trail(out, w, "cinder_loop", w.road_index("cinder_trail"))
	return out
