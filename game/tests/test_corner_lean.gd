# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Verifies fast-corner lean targets, responsive roll dynamics, MTB vs road
## posture cues, pedal ground clearance, and coasting outside-foot-down logic.
##   godot --headless --path game -s res://tests/test_corner_lean.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	# 1. Slow turns stay close to pure physical balance (no exaggerated low-speed lean).
	var slow_road := RiderAvatar.corner_lean_target(3.0, 0.05, false)
	var slow_mtb := RiderAvatar.corner_lean_target(3.0, 0.05, true)
	var phys_slow := atan(3.0 * 3.0 * 0.05 / RiderAvatar.G)
	check("slow road turn matches physical lean", absf(slow_road - phys_slow) < 0.005,
		"got=%.4f phys=%.4f" % [slow_road, phys_slow])
	check("slow MTB turn matches physical lean", absf(slow_mtb - phys_slow) < 0.005,
		"got=%.4f phys=%.4f" % [slow_mtb, phys_slow])

	# 2. Fast corners lean deeper than pure physical atan(v^2*k/g), especially on MTB.
	var fast_road := RiderAvatar.corner_lean_target(13.5, 0.024, false)
	var phys_road := atan(13.5 * 13.5 * 0.024 / RiderAvatar.G)
	check("fast road corner leans deeper than baseline", fast_road > phys_road + 0.14 and fast_road <= 0.64 + 1e-5,
		"got=%.1fdeg phys=%.1fdeg" % [rad_to_deg(fast_road), rad_to_deg(phys_road)])

	var fast_mtb := RiderAvatar.corner_lean_target(8.5, 0.048, true)
	var phys_mtb := atan(8.5 * 8.5 * 0.048 / RiderAvatar.G)
	check("fast MTB trail corner leans much deeper than baseline", fast_mtb > phys_mtb + 0.22 and fast_mtb <= 0.72 + 1e-5,
		"got=%.1fdeg phys=%.1fdeg" % [rad_to_deg(fast_mtb), rad_to_deg(phys_mtb)])
	check("at same speed/curve MTB leans more than road",
		RiderAvatar.corner_lean_target(9.0, 0.045, true) > RiderAvatar.corner_lean_target(9.0, 0.045, false) + 0.10,
		"mtb=%.1fdeg road=%.1fdeg" % [
			rad_to_deg(RiderAvatar.corner_lean_target(9.0, 0.045, true)),
			rad_to_deg(RiderAvatar.corner_lean_target(9.0, 0.045, false)),
		])

	# 3. Symmetry & caps at extreme inputs.
	check("lean target is antisymmetric", absf(RiderAvatar.corner_lean_target(12.0, -0.04, false) + RiderAvatar.corner_lean_target(12.0, 0.04, false)) < 1e-5)
	check("road lean stays clamped at 0.64 rad", absf(RiderAvatar.corner_lean_target(25.0, 0.2, false) - 0.64) < 1e-5)
	check("MTB lean stays clamped at 0.72 rad", absf(RiderAvatar.corner_lean_target(25.0, 0.2, true) - 0.72) < 1e-5)

	# 4. Live RiderAvatar dynamics + body language + pedal clearance on MTB and Road.
	var mtb_av := RiderAvatar.new()
	mtb_av.bike_type = RidePhysics.BIKE_HARDTAIL
	root.add_child(mtb_av)
	var straight_lean := mtb_av._p_lean
	# Corner right at 9.0 m/s, curv = +0.055 (fast singletrack right-hander) for 0.7 s.
	for _i in 42:
		mtb_av.animate(9.0, 82.0, 1.0 / 60.0, 260.0, -0.03, 0.055, 1.0)
	check("MTB reaches responsive lean within 0.7 s", mtb_av.lean_angle() > 0.50,
		"lean=%.1fdeg" % rad_to_deg(mtb_av.lean_angle()))
	check("MTB crouches lower into fast corner", mtb_av._p_lean > straight_lean + 0.08,
		"straight=%.3f corner=%.3f" % [straight_lean, mtb_av._p_lean])
	check("MTB drops inside shoulder into right turn", mtb_av._p_roll > 0.05,
		"p_roll=%.3f" % mtb_av._p_roll)
	check("MTB counter-rolls head toward horizon", mtb_av._p_head_roll < -0.18,
		"head_roll=%.3f" % mtb_av._p_head_roll)
	# Verify bottom-dead-centre inside pedal stays above ground at max MTB lean.
	var inside_pedal: Vector3 = mtb_av._body.transform * mtb_av.bike.pedal_pos(1.0, PI)
	check("MTB inside pedal clears ground at full corner lean", inside_pedal.y > 0.01,
		"y=%.4fm" % inside_pedal.y)

	# 5. Freewheeling in a steep left corner drops the outside (right) pedal down (~PI).
	mtb_av.crank_angle = PI * 0.5
	for _i in 90:
		mtb_av.animate(10.0, 0.0, 1.0 / 60.0, 0.0, -0.06, -0.055, 1.0)
	var dist_to_pi := absf(angle_difference(mtb_av.crank_angle, PI))
	check("coasting left turn drops outside (right) pedal down", dist_to_pi < 0.15,
		"crank=%.2f diff_pi=%.3f" % [mtb_av.crank_angle, dist_to_pi])

	# 6. Road bike checks (male and female).
	var road_av := RiderAvatar.new()
	road_av.bike_type = RidePhysics.BIKE_ROAD
	road_av.person = "rider_woman"
	root.add_child(road_av)
	for _i in 45:
		road_av.animate(14.0, 88.0, 1.0 / 60.0, 220.0, -0.06, 0.026, 0.0)
	check("road bike leans ~32+ deg in fast alpine bend", road_av.lean_angle() > 0.52,
		"lean=%.1fdeg" % rad_to_deg(road_av.lean_angle()))
	var road_pedal: Vector3 = road_av._body.transform * road_av.bike.pedal_pos(1.0, PI)
	check("road inside pedal stays above ground at fast corner lean", road_pedal.y > 0.005,
		"y=%.4fm" % road_pedal.y)
	# Recovers cleanly back to upright on straight road.
	for _i in 90:
		road_av.animate(12.0, 88.0, 1.0 / 60.0, 220.0, 0.0, 0.0, 0.0)
	check("recovers upright on straight road", absf(road_av.lean_angle()) < 0.01,
		"lean=%.4f" % road_av.lean_angle())

	mtb_av.queue_free()
	road_av.queue_free()

	# 7. Traffic lean_bounds: 3D leaned collision clearance on singletrack & road.
	var w := WorldGen.new(7, "valley")
	w.generate()
	var routes := Route.all(w)
	var trail: Route
	var road: Route
	for r: Route in routes:
		if r.id == "forest_loop":
			trail = r
		elif r.id == "col_loop":
			road = r
	var tr := Traffic.new()
	root.add_child(tr)
	# Find a singletrack spot on forest_loop where lane_scale == 0.18.
	var td := 1170.0
	var ls := trail.lane_scale(td)
	tr.route = trail
	tr.player = VehicleTraffic.RoadUser.make(td, 8.5, 1.0, 0.50 / ls, trail)
	tr._riders = [tr.player]
	# Empty trail: completely unconstrained.
	var empty_b := tr.lean_bounds(tr.player, 0.36, -0.05)
	check("empty trail leaves corner lean unconstrained", empty_b.x <= -0.99 and empty_b.y >= 0.99,
		"bounds=%s" % str(empty_b))
	# Oncoming MTB rider at +0.50 m in their direction (= -0.50 m in player frame, dx = -1.00 m).
	var oncoming := VehicleTraffic.RoadUser.make(td + 2.0, 8.0, -1.0, 0.50 / ls, trail)
	tr._riders = [tr.player, oncoming]
	var meet_b := tr.lean_bounds(tr.player, 0.36, -0.05)
	check("oncoming singletrack rider caps lean toward left gap", meet_b.x > -0.10 and meet_b.y >= 0.99,
		"bounds=%s" % str(meet_b))
	# Verify 3D leaned helmet/shoulder clearance in BOTH bend directions!
	# In player frame (+X = player right = oncoming left): oncoming +lean moves toward -X.
	for bend: float in [-0.05, 0.05]:
		var pb := tr.lean_bounds(tr.player, 0.36, bend)
		var ob := tr.lean_bounds(oncoming, 0.36, -bend)
		var pl := clampf(RiderAvatar.corner_lean_target(8.5, bend, true), pb.x, pb.y)
		var ol := clampf(RiderAvatar.corner_lean_target(8.0, -bend, true), ob.x, ob.y)
		var p_top_x := 0.50 + 1.42 * sin(pl)
		var o_top_x := -0.50 - 1.42 * sin(ol)
		check("oncoming singletrack riders keep >0.20m 3D upper-body clearance (bend=%+.2f)" % bend,
			(p_top_x - o_top_x) - 0.72 > 0.20,
			"clear=%.2fm p_lean=%.1fdeg o_lean=%.1fdeg" % [p_top_x - o_top_x - 0.72, rad_to_deg(pl), rad_to_deg(ol)])

	# Overtaking a slower MTB rider on singletrack: player passing at -0.43m, slower rider at +0.50m (dx = +0.93m).
	tr.player = VehicleTraffic.RoadUser.make(td, 9.0, 1.0, -0.43 / ls, trail)
	var slower := VehicleTraffic.RoadUser.make(td + 1.0, 4.0, 1.0, 0.50 / ls, trail)
	tr._riders = [tr.player, slower]
	var pass_right_b := tr.lean_bounds(tr.player, 0.36, 0.05)
	var pass_lean := clampf(RiderAvatar.corner_lean_target(9.0, 0.05, true), pass_right_b.x, pass_right_b.y)
	var slow_lean := RiderAvatar.corner_lean_target(4.0, 0.05, true)
	var pass_top_x := -0.43 + 1.42 * sin(pass_lean)
	var slow_top_x := 0.50 + 1.42 * sin(slow_lean)
	check("overtaking on singletrack keeps 3D upper-body clearance in right bend",
		(slow_top_x - pass_top_x) - 0.72 > 0.10,
		"clear=%.2fm pass=%.1fdeg slow=%.1fdeg" % [slow_top_x - pass_top_x - 0.72, rad_to_deg(pass_lean), rad_to_deg(slow_lean)])
	check("overtaking on singletrack still allows full lean away from overtaken rider",
		pass_right_b.x <= -0.99, "min_lean=%.2f" % pass_right_b.x)

	# Dog walker on left verge (-0.84m) while player rides at +0.30m (dx = -1.14m).
	tr.player = VehicleTraffic.RoadUser.make(td, 8.5, 1.0, 0.30 / ls, trail)
	tr._riders = [tr.player]
	var walker := VehicleTraffic.RoadUser.make(td + 1.5, 1.3, -1.0, 0.84, trail)   # -0.84 in player frame
	walker.half_len = 1.3
	walker.half_w = 0.45
	walker.walker = true
	tr.walkers = [walker]
	var walk_b := tr.lean_bounds(tr.player, 0.36, -0.05)
	var walk_lean := clampf(RiderAvatar.corner_lean_target(8.5, -0.05, true), walk_b.x, walk_b.y)
	var w_clear := (0.30 + 1.42 * sin(walk_lean)) - (-0.84) - (0.36 + 0.45)
	check("singletrack rider clears dog walker in left corner", w_clear > 0.10 and walk_b.y >= 0.99,
		"clear=%.2fm lean=%.1fdeg" % [w_clear, rad_to_deg(walk_lean)])

	# Wide paved road oncoming rider (dx = -3.6m): zero restriction on fast road carve.
	tr.route = road
	tr.walkers = []
	tr.player = VehicleTraffic.RoadUser.make(7100.0, 14.0, 1.0, 1.8, road)
	var road_opp := VehicleTraffic.RoadUser.make(7103.0, 12.0, -1.0, 1.8, road)
	tr._riders = [tr.player, road_opp]
	var road_b := tr.lean_bounds(tr.player, 0.30, -0.025)
	check("wide paved road oncoming rider does not restrict corner lean",
		road_b.x <= -0.99 and road_b.y >= 0.99, "bounds=%s" % str(road_b))

	tr.queue_free()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
