# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RealmMap
extends RefCounted
## The enchanted realm's own land: a wide mirror lake in the south-west, a
## steep crag in the north-east with the castle on top, rolling meadows round
## them and a ring of jagged mountains. The realm road runs round it all; the
## glade road cuts through the middle between the water and the crag, the
## castle road winds up the crag and the star road climbs into the northern
## mountains to a shrine.

const LAKE := Vector2(-450.0, 380.0)
const LAKE_R := Vector2(600.0, 360.0)
const CRAG := Vector2(620.0, -470.0)
const CRAG_R := 430.0
const CRAG_H := 215.0


static func height(gen: WorldGen, x: float, z: float) -> float:
	var ld := gen.lake_distance(x, z)
	var r := Vector2(x, z).length()
	var basin := clampf((ld - 1.0) * 40.0, -14.0, 3.0) + clampf((ld - 1.07) * 8.0, 0.0, 3.0)
	var hills := (gen._hills.get_noise_2d(x, z) * 0.5 + 0.5) * 48.0 * smoothstep(1.1, 2.0, ld)
	var h := basin + hills + gen._detail.get_noise_2d(x, z) * 1.5
	# The crag: steep flanks, a broad top for the castle.
	var dc := Vector2(x, z).distance_to(CRAG)
	if dc < CRAG_R:
		var t := 1.0 - dc / CRAG_R
		var crag := CRAG_H * pow(smoothstep(0.0, 0.78, t), 1.25)
		crag += 14.0 * gen._mount.get_noise_2d(x * 2.0, z * 2.0) * t * (1.0 - smoothstep(0.6, 0.78, t))
		h = maxf(h, hills * 0.5 + crag)
	# Jagged mountains all round.
	var m_amt := smoothstep(1500.0, 2050.0, r)
	var ridge := gen._mount.get_noise_2d(x * 1.15, z * 1.15) * 0.5 + 0.5
	h += (pow(ridge, 1.35) * 640.0 + 70.0) * m_amt
	return h


static func erosion_weight(gen: WorldGen, x: float, z: float) -> float:
	var m := smoothstep(1500.0, 2050.0, Vector2(x, z).length())
	var dc := Vector2(x, z).distance_to(CRAG) / CRAG_R
	return clampf(maxf(m, smoothstep(1.0, 0.6, dc) * 0.5), 0.0, 1.0)


static func rock_weight(gen: WorldGen, x: float, z: float) -> float:
	var m := smoothstep(1550.0, 2100.0, Vector2(x, z).length())
	return m * m


static func generate(gen: WorldGen) -> void:
	gen.lake_cx = LAKE.x
	gen.lake_cz = LAKE.y
	gen.lake_rx = LAKE_R.x
	gen.lake_rz = LAKE_R.y
	gen.water_rect = Rect2(LAKE.x - LAKE_R.x * 1.3, LAKE.y - LAKE_R.y * 1.3, LAKE_R.x * 2.6, LAKE_R.y * 2.6)
	gen.features = {}
	gen._build_heights()
	_roads(gen)
	gen._carve_road()
	gen._refine()
	gen.river = Waterway.make(gen)
	_sites(gen)
	gen.heights = TerrainBake.downsample2(gen.fine_heights, WorldGen.FRES)


static func _roads(gen: WorldGen) -> void:
	# Realm road: round the lake and the crag, at the foot of the mountains in the north.
	var p0 := Vector2(-450.0, 860.0)
	var goals: Array[Vector2] = [Vector2(380.0, 720.0), Vector2(900.0, 160.0), Vector2(1180.0, -460.0),
		Vector2(700.0, -1040.0), Vector2(0.0, -980.0), Vector2(-800.0, -660.0), Vector2(-1260.0, -60.0),
		Vector2(-1220.0, 560.0)]
	if not gen.loop_through(p0, Vector2.RIGHT, goals, 0.05, "realm"):
		return
	var ring := gen.roads[0]
	# Glade road: through the middle, between the north shore and the crag.
	var ke := gen.nearest_index(ring, Vector2(900.0, 160.0))
	var kw := gen.nearest_index(ring, Vector2(-1260.0, -60.0))
	gen.detour(0, ke, kw, [Vector2(420.0, 40.0), Vector2(-150.0, -60.0), Vector2(-700.0, -80.0)],
		"glade", 0.04, 6.0, Vector2(0.0, -60.0))
	# Castle road: up the crag from the glade road to the castle gate.
	var gi := gen.road_index("glade")
	if gi >= 0:
		var kc := gen.nearest_index(gen.roads[gi], CRAG + Vector2(-180.0, 380.0))
		gen.summit = gen.climb_to(gi, kc, CRAG + Vector2(0.0, 10.0), "castle", "castle_top", 0.065)
	# Star road: from the realm road's north side up into the mountains.
	var ks := gen.nearest_index(ring, Vector2(-300.0, -900.0))
	var top := gen.find_shoulder(Vector2(-450.0, -1620.0), 330.0, 320.0)
	gen.pass_top = gen.climb_to(0, ks, top, "star", "star_top", 0.065, WorldGen.HUT_R)
	# The other ways down, so that the climbs are round courses.
	gen.way_down("castle_top", CRAG + Vector2(400.0, 0.0), 0, gen.nearest_index(ring, Vector2(300.0, -905.0)),
		[CRAG + Vector2(290.0, 0.0), CRAG + Vector2(30.0, -370.0)], "castle_east", 0.065, 9.2, CRAG)
	gen.way_down("star_top", Vector2(400.0, -1800.0), 0, gen.nearest_index(ring, Vector2(560.0, -1015.0)), [], "star_east", 0.06, 8.0, Vector2(560.0, -1500.0))
	# Moon road: from the mirror lake's south shore round the southern mountains to its west shore.
	gen.detour(0, gen.nearest_index(ring, Vector2(60.0, 780.0)), gen.nearest_index(ring, Vector2(-1400.0, 330.0)),
		[gen.find_shoulder(Vector2(-400.0, 1650.0), 350.0, 200.0), Vector2(-1050.0, 1215.0), Vector2(-1370.0, 760.0)],
		"moon", 0.06, 8.0, Vector2(-700.0, 3000.0))
	# Singletrack (after all paved roads): the whispering woods south of the lake,
	# and up the eastern crags to a ledge over the realm and down again.
	gen.trail(0, gen.nearest_index(ring, Vector2(-250.0, 862.0)), 0, gen.nearest_index(ring, Vector2(-500.0, 866.0)),
		[Vector2(-90.0, 990.0), Vector2(300.0, 950.0), Vector2(780.0, 840.0), Vector2(1130.0, 850.0), Vector2(1020.0, 1080.0),
		Vector2(620.0, 1240.0), Vector2(120.0, 1370.0), Vector2(-380.0, 1340.0), Vector2(-780.0, 1180.0), Vector2(-680.0, 980.0)],
		"whisper_trail", Vector2(-100.0, 3000.0))
	gen.block_disc(Vector2(1360.0, -650.0), 110.0)   # not right below the star road's bend
	gen.trail(0, gen.nearest_index(ring, Vector2(1080.0, -180.0)), 0, gen.nearest_index(ring, Vector2(990.0, 0.0)),
		[Vector2(1500.0, -310.0), Vector2(1770.0, 60.0), Vector2(1590.0, 570.0), Vector2(1480.0, 180.0)],
		"crag_trail", Vector2(2000.0, 0.0))
	# Quiet, gentle roads for the flat tour (after everything else, so that the older
	# roads and trails stay as they are): through the eastern meadows, over the wide
	# northern meadow with a long climb along the foot of the mountains, and across the
	# moor between the realm road and the glade.
	gen.gentle(0, Vector2(591.0, 476.0), [Vector2(680.0, 525.0), Vector2(820.0, 570.0), Vector2(970.0, 590.0), Vector2(1110.0, 568.0), Vector2(1240.0, 592.0), Vector2(1345.0, 562.0),
		Vector2(1400.0, 455.0), Vector2(1375.0, 330.0), Vector2(1265.0, 245.0), Vector2(1140.0, 190.0), Vector2(1030.0, 135.0)],
		0, Vector2(925.0, 45.0), "east_meadow", 4.6)
	gen.gentle(0, Vector2(200.0, -885.0), [Vector2(205.0, -1010.0), Vector2(320.0, -1100.0), Vector2(490.0, -1120.0), Vector2(600.0, -1210.0), Vector2(740.0, -1245.0), Vector2(820.0, -1340.0),
		Vector2(720.0, -1430.0), Vector2(570.0, -1435.0), Vector2(430.0, -1480.0), Vector2(280.0, -1540.0), Vector2(120.0, -1575.0), Vector2(-60.0, -1585.0),
		Vector2(-240.0, -1572.0), Vector2(-400.0, -1530.0), Vector2(-540.0, -1494.0), Vector2(-675.0, -1428.0), Vector2(-790.0, -1325.0), Vector2(-880.0, -1205.0),
		Vector2(-945.0, -1075.0), Vector2(-895.0, -960.0), Vector2(-760.0, -955.0), Vector2(-650.0, -1050.0), Vector2(-655.0, -1190.0), Vector2(-625.0, -1330.0),
		Vector2(-505.0, -1390.0), Vector2(-395.0, -1310.0), Vector2(-385.0, -1170.0), Vector2(-420.0, -1030.0), Vector2(-355.0, -930.0), Vector2(-235.0, -950.0),
		Vector2(-185.0, -1065.0), Vector2(-205.0, -1210.0), Vector2(-195.0, -1350.0), Vector2(-90.0, -1420.0), Vector2(20.0, -1360.0), Vector2(20.0, -1220.0),
		Vector2(-15.0, -1110.0)],
		0, Vector2(-15.0, -996.0), "north_meadow", 4.6)
	gen.gentle(0, Vector2(-499.0, -754.0), [Vector2(-485.0, -630.0), Vector2(-370.0, -545.0), Vector2(-215.0, -565.0), Vector2(-95.0, -655.0), Vector2(40.0, -690.0), Vector2(165.0, -620.0),
		Vector2(205.0, -490.0), Vector2(150.0, -350.0), Vector2(20.0, -265.0), Vector2(-110.0, -310.0), Vector2(-210.0, -425.0), Vector2(-330.0, -455.0),
		Vector2(-430.0, -370.0), Vector2(-470.0, -240.0), Vector2(-600.0, -168.0), Vector2(-725.0, -220.0), Vector2(-760.0, -345.0), Vector2(-850.0, -385.0)],
		0, Vector2(-970.0, -385.0), "moor", 4.6)


static func _sites(gen: WorldGen) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2424
	# The castle in the turning loop on the crag, the shrine at the star road's end.
	if gen.summit != Vector3.INF:
		var rd := gen.roads[gen.road_index("castle")]
		var k_end := rd.points[rd.points.size() - 1]
		gen._flatten(Vector2(gen.summit.x, gen.summit.z), gen.summit.y, WorldGen.RING_R - 6.0, 10.0)
		var d := Vector2(k_end.x - gen.summit.x, k_end.z - gen.summit.z).normalized()
		gen.sites.append({kind = "chapel", pos = gen.summit, yaw = atan2(d.x, d.y), radius = 9.0})
	if gen.pass_top != Vector3.INF:
		var rd := gen.roads[gen.road_index("star")]
		var arrive := rd.points[rd.points.size() - 1]
		gen._flatten(Vector2(gen.pass_top.x, gen.pass_top.z), gen.pass_top.y, WorldGen.HUT_R - 7.0, 9.0)
		var dh := Vector2(arrive.x - gen.pass_top.x, arrive.z - gen.pass_top.z).normalized()
		gen.sites.append({kind = "chapel", pos = gen.pass_top, yaw = atan2(dh.x, dh.y), radius = 8.0})
	# Cottages and towers along the roads.
	gen._farms_along(gen.roads[0], 5, rng)
	var gi := gen.road_index("glade")
	if gi >= 0:
		gen._farms_along(gen.roads[gi], 1, rng)


static func routes(w: WorldGen) -> Array[Route]:
	var out: Array[Route] = []
	var ring := w.roads[0]
	var L := ring.length
	var add := func(id: String, legs: Array) -> void:
		Route.add_pair(out, w, id, legs)
	add.call("realm", [[0, 0.0, L]])
	var gi := w.road_index("glade")
	var ci := w.road_index("castle")
	var si := w.road_index("star")
	var cei := w.road_index("castle_east")
	var sei := w.road_index("star_east")
	var mi := w.road_index("moon")
	if gi < 0 or ci < 0 or si < 0 or cei < 0 or sei < 0 or mi < 0:
		return out
	# Junctions on the realm road, in riding order from the lake's south shore (s = 0).
	var glade := w.roads[gi]
	var jm := float(w.roads[mi].joins[0].s)     # south shore, the moon road leaves
	var je := float(glade.joins[0].s)           # east, the glade road leaves
	var jse := float(w.roads[sei].joins[1].s)   # north-east, down from the star shrine
	var jce := float(w.roads[cei].joins[1].s)   # north, down from the castle
	var js := float(w.roads[si].joins[0].s)     # north, up to the star shrine
	var jw := float(glade.joins[1].s)           # west, the glade road comes back
	var jmw := float(w.roads[mi].joins[1].s)    # west, the moon road comes back
	var jc := float(w.roads[ci].joins[0].s)     # on the glade road: up to the castle
	var lg := glade.length
	var lm := w.roads[mi].length
	var castle := Route.over(w, ci, ci + 1, cei)
	var star := Route.over(w, si, si + 1, sei)
	# Mirror lake: the southern half of the realm road and the glade road.
	add.call("mirror", [[0, 0.0, je], [gi, 0.0, lg], [0, jw, L - jw]])
	# Castle: into the glade, the spiral up the crag, down the other spiral and
	# home round the west of the lake.
	add.call("castle_loop", [[0, 0.0, je], [gi, 0.0, jc]] + castle + [[0, jce, L - jce]])
	# Star road: west round the lake, the balcony road to the shrine, down the
	# eastern mountainside and home under the crag.
	add.call("star_loop", [[0, L, -(L - js)]] + star + [[0, jse, -jse]])
	# Grand tour: star road, castle and the moon road through the southern
	# mountains in one round.
	var st := jm + 150.0
	add.call("grand_loop", [[0, st, jse - st]] + Route.reverse_legs(star, w) + [[0, js, -(js - jce)]]
		+ Route.reverse_legs(castle, w) + [[gi, jc, lg - jc], [0, jw, jmw - jw], [mi, lm, -lm], [0, jm, st - jm]])
	# Flat: the realm road with the eastern meadows, the northern meadow and the moor.
	var ea := w.road_index("east_meadow")
	var no := w.road_index("north_meadow")
	var mo := w.road_index("moor")
	if ea >= 0 and no >= 0 and mo >= 0:
		var e1 := float(w.roads[ea].joins[0].s)
		var e2 := float(w.roads[ea].joins[1].s)
		var n1 := float(w.roads[no].joins[0].s)
		var n2 := float(w.roads[no].joins[1].s)
		var m1 := float(w.roads[mo].joins[0].s)
		var m2 := float(w.roads[mo].joins[1].s)
		add.call("silver_loop", [[0, 0.0, e1], [ea, 0.0, w.roads[ea].length], [0, e2, n1 - e2], [no, 0.0, w.roads[no].length],
			[0, n2, m1 - n2], [mo, 0.0, w.roads[mo].length], [0, m2, L - m2]])
	# Singletrack: the whispering woods, and over the eastern crags.
	Route.add_trail(out, w, "whisper_loop", w.road_index("whisper_trail"))
	Route.add_trail(out, w, "crag_loop", w.road_index("crag_trail"))
	return out
