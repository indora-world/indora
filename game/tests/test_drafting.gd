# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Verifies universal drafting across motor vehicles (cars, SUVs, motorbikes),
## random NPC cyclists on both roads and MTB trails, real online riders with
## sustained follow boost, server anti-cheat draft floor (>= 0.60), and HUD rows.
##   godot --headless --path game -s res://tests/test_drafting.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	# 1. Vehicle draft curves: SUV > Car > Motorbike > Cyclist, always >= 0.60 (server BEST_DRAFT).
	var f_suv := VehicleTraffic.vehicle_draft_factor(3.0, VehicleModel.KIND_SUV)
	var f_car := VehicleTraffic.vehicle_draft_factor(3.0, VehicleModel.KIND_HATCH)
	var f_moto := VehicleTraffic.vehicle_draft_factor(2.0, VehicleModel.KIND_SPORTBIKE)
	var f_dirt := VehicleTraffic.vehicle_draft_factor(2.0, VehicleModel.KIND_DIRTBIKE)
	check("SUV gives −40 % close draft (0.60)", absf(f_suv - 0.60) < 0.001, "f=%.3f" % f_suv)
	check("hatchback gives −40 % close draft (0.60)", absf(f_car - 0.60) < 0.001, "f=%.3f" % f_car)
	check("motorbike gives −36 % close draft (0.64)", absf(f_moto - 0.64) < 0.001 and absf(f_dirt - 0.64) < 0.001,
		"sport=%.3f dirt=%.3f" % [f_moto, f_dirt])
	check("SUV wake reaches further than motorbike at 11 m",
		VehicleTraffic.vehicle_draft_factor(11.0, VehicleModel.KIND_SUV) < 0.90
		and VehicleTraffic.vehicle_draft_factor(11.0, VehicleModel.KIND_SPORTBIKE) == 1.0,
		"suv11=%.3f moto11=%.3f" % [
			VehicleTraffic.vehicle_draft_factor(11.0, VehicleModel.KIND_SUV),
			VehicleTraffic.vehicle_draft_factor(11.0, VehicleModel.KIND_SPORTBIKE),
		])
	check("no vehicle draft when ahead or beyond 16 m",
		VehicleTraffic.vehicle_draft_factor(0.0, VehicleModel.KIND_SUV) == 1.0
		and VehicleTraffic.vehicle_draft_factor(17.0, VehicleModel.KIND_SUV) == 1.0)

	# 2. VehicleTraffic.draft_info() spatial matching (rear bumper gap, width, direction, speed).
	var w := WorldGen.new(7, "valley")
	w.generate()
	var routes := Route.all(w)
	var lake: Route
	var forest: Route
	for r: Route in routes:
		if r.id == "lake":
			lake = r
		elif r.id == "forest_loop":
			forest = r
	var vt := VehicleTraffic.new()
	root.add_child(vt)
	vt.route = lake
	var suv := VehicleTraffic.Vehicle.new()
	suv.kind = VehicleModel.KIND_SUV
	suv.route = lake
	suv.d = 105.0    # half_len = 2.45 -> rear bumper at 102.55 -> 2.55 m ahead of player at 100
	suv.dir = 1.0
	suv.speed = 18.0
	suv.lane = 1.75
	vt.vehicles = [suv]
	var vi := vt.draft_info(100.0, 1.6, lake)
	check("draft_info detects same-direction SUV ahead",
		absf(float(vi.factor) - 0.60) < 0.001 and str(vi.kind) == VehicleModel.KIND_SUV,
		"info=%s" % str(vi))
	# Lateral edge tapers smoothly rather than jumping all-or-nothing.
	var vi_edge := vt.draft_info(100.0, 1.75 - 1.30, lake)    # half_w = 1.02 -> mid-taper (1.02..1.57)
	check("draft_info tapers smoothly across lateral wake edge",
		float(vi_edge.factor) > 0.65 and float(vi_edge.factor) < 0.95,
		"edge=%.3f" % float(vi_edge.factor))
	var vi_far_lane := vt.draft_info(100.0, -1.6, lake)
	check("draft_info ignores SUV in opposite lane", float(vi_far_lane.factor) == 1.0)
	suv.dir = -1.0
	check("draft_info ignores oncoming SUV", float(vt.draft_info(100.0, 1.6, lake).factor) == 1.0)
	suv.dir = 1.0
	suv.speed = 0.5
	check("draft_info ignores stopped SUV", float(vt.draft_info(100.0, 1.6, lake).factor) == 1.0)
	# Dirtbike on singletrack trail.
	var db := VehicleTraffic.Vehicle.new()
	db.kind = VehicleModel.KIND_DIRTBIKE
	db.route = forest
	db.d = 504.0     # half_len = 1.12 -> rear tyre at 502.88 -> 2.88 m ahead of 500
	db.dir = 1.0
	db.speed = 11.0
	db.lane = 0.42
	vt.vehicles = [db]
	var dbi := vt.draft_info(500.0, 0.30, forest)
	check("draft_info detects trail dirtbike ahead",
		float(dbi.factor) < 0.70 and str(dbi.kind) == VehicleModel.KIND_DIRTBIKE,
		"info=%s" % str(dbi))

	# 3. Traffic.draft_gap() works in actual metres on both paved roads AND narrow MTB trails.
	var tr := Traffic.new()
	root.add_child(tr)
	tr.route = forest
	var ls := forest.lane_scale(1170.0)
	var npc := Traffic.Npc.new()
	npc.route = forest
	npc.d = 1173.0
	npc.dir = 1.0
	npc.physics.speed = 8.0
	# 0.30 m laterally apart on singletrack (= 1.67 unscaled lane units, which broke the old > 0.7 check!).
	npc.lane = (0.30 + 0.30) / ls
	tr.npcs = [npc]
	var t_gap := tr.draft_gap(1170.0, 0.30 / ls)
	check("NPC cyclist drafts cleanly on singletrack trail at 0.30 m lateral offset",
		absf(t_gap - 3.0) < 0.01, "gap=%.2f ls=%.2f" % [t_gap, ls])
	npc.physics.speed = 0.2
	check("stopped NPC cyclist gives no draft", tr.draft_gap(1170.0, 0.30 / ls) == INF)

	# 4. Real online rider follow boost (deepens to 0.60 & extends to 10.5 m, never below server BEST_DRAFT).
	check("real rider instant draft matches PacePartner",
		absf(RemoteRiders.follow_draft_factor(3.0, 0.0) - PacePartner.draft_factor(3.0)) < 1e-5)
	var f_real_base := RemoteRiders.follow_draft_factor(1.5, 0.0)
	var f_real_boost := RemoteRiders.follow_draft_factor(1.5, 1.0)
	check("sustained follow behind real rider boosts draft from 0.67 to 0.60",
		absf(f_real_base - 0.67) < 0.001 and absf(f_real_boost - 0.60) < 0.001,
		"base=%.3f boost=%.3f" % [f_real_base, f_real_boost])
	check("sustained follow behind real rider extends elastic wake to 9.0 m",
		RemoteRiders.follow_draft_factor(9.0, 0.0) == 1.0 and RemoteRiders.follow_draft_factor(9.0, 1.0) < 0.98,
		"f9=%.3f" % RemoteRiders.follow_draft_factor(9.0, 1.0))

	# 5. Live RemoteRiders.draft_info() returns rider name and catches wheels on bends.
	var rr := RemoteRiders.new()
	rr.routes = routes
	rr.draw_avatars = false
	root.add_child(rr)
	var ridx := routes.find(lake)
	rr.set_info(42, "Alex", 0, 0)
	var sample := {id = 42, route = ridx, d = 53.0, lane = 1.6, speed = 10.0, power = 240.0, cadence = 88.0, flags = 0}
	rr.push(1000, [sample])
	rr.push(1200, [sample])
	var fr := lake.road_frame(50.0)
	var me_pos := (fr[0] as Vector3) + (fr[2] as Vector3) * 1.6
	rr.update(0.016, 1200.0 + RemoteRiders.INTERP_MS, me_pos)
	var ri := rr.draft_info(me_pos, fr[1], 10.5)
	check("RemoteRiders.draft_info finds real rider name & gap",
		str(ri.name) == "Alex" and absf(float(ri.gap) - 3.0) < 0.2 and float(ri.factor) < 0.85,
		"info=%s" % str(ri))

	# 6. Translations exist in every supported language.
	for loc: String in ["en", "de", "fr", "it", "es"]:
		TranslationServer.set_locale(loc)
		for key: String in ["HUD_SLIPSTREAM", "HUD_DRAFT_BOOST", "HUD_DRAFT_RIDER", "HUD_DRAFT_CAR", "HUD_DRAFT_SUV", "HUD_DRAFT_MOTO"]:
			var txt := TranslationServer.translate(key)
			check("i18n %s/%s translated" % [loc, key], txt != key and txt != "", txt)

	vt.queue_free()
	tr.queue_free()
	rr.queue_free()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
