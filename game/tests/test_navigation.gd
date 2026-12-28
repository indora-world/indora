# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Dynamic navigation (junction choices, smooth U-turns, rear-tyre slip,
## singletrack/boat restrictions), smooth MTB trailhead transitions, and
## traffic anti-wobble / anti-stuck / route-remapping checks.
##   godot --headless --path game -s res://tests/test_navigation.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run()


func _run() -> void:
	var w := WorldGen.new(7, "valley")
	w.generate()
	var routes := Route.all(w)
	var water_routes := WaterRoute.all_of(w)
	var lake := Route.find(routes, "lake")
	var forest := Route.find(routes, "forest_loop")

	# 1. Smooth MTB trailhead transitions: lane_scale has no sudden step jumps.
	var max_dls := 0.0
	var max_dsurf := 0.0
	var prev_ls := forest.lane_scale(0.0)
	var prev_sf := forest.surface(0.0, 1.6 * prev_ls)
	var d := 0.5
	while d < forest.length:
		var ls := forest.lane_scale(d)
		var sf := forest.surface(d, 1.6 * ls)
		max_dls = maxf(max_dls, absf(ls - prev_ls) / 0.5)
		max_dsurf = maxf(max_dsurf, absf(sf - prev_sf) / 0.5)
		prev_ls = ls
		prev_sf = sf
		d += 0.5
	check("trailhead: lane_scale is smooth (no teleports)", max_dls < 0.08, "max |d(ls)/dd|=%.4f" % max_dls)
	check("trailhead: surface height has no sharp step", max_dsurf < 0.45, "max |d(surf)/dd|=%.4f" % max_dsurf)

	# 2. Junction graph & restrictions (paved road vs singletrack MTB vs boat).
	var nav := RideNavigator.new()
	nav.build(w, routes)
	check("nav: junctions built on valley", nav.junctions.size() >= 6, "count=%d" % nav.junctions.size())
	check("nav: U-turn allowed on paved road", nav.can_uturn(lake, 100.0))

	var trail_d := -1.0
	for k in int(forest.length / 5.0):
		var td := float(k) * 5.0
		if forest.surface_at(td) == RidePhysics.SURFACE_TRAIL:
			trail_d = td
			break
	check("nav: found singletrack sample on forest_loop", trail_d >= 0.0, "d=%.0f" % trail_d)
	check("nav: U-turn forbidden on singletrack MTB", not nav.can_uturn(forest, trail_d))
	check("nav: U-turn forbidden on boat route", not nav.can_uturn(water_routes[0], 50.0))

	# 3. Upcoming junction detection, switch direction, and smooth branch splice.
	nav.reset()
	var found_j_d := -1.0
	var scan := 0.0
	while scan < lake.length:
		nav.update_approach(lake, scan, 1.6, 10.0, 0.1)
		if nav.has_choice():
			found_j_d = scan
			break
		scan += 20.0
	check("nav: detects upcoming junction on lake", found_j_d >= 0.0 and nav.active_options.size() >= 2,
		"d=%.0f opts=%d" % [found_j_d, nav.active_options.size()])
	var by_side := nav.options_by_side()
	var from_left := true
	for i in range(1, by_side.size()):
		from_left = from_left and nav.active_options[by_side[i - 1]].angle >= nav.active_options[by_side[i]].angle
	check("nav: directions are listed from left to right", from_left and by_side.size() == nav.active_options.size(), str(by_side))
	check("nav: choosing the direction already chosen keeps it", not nav.choose(0) and nav.selected_idx == 0)
	check("nav: a direction that is not there cannot be chosen", not nav.choose(nav.active_options.size()) and not nav.choose(-1))
	var chosen := nav.choose(1)
	check("nav: another direction can be chosen", chosen and nav.selected_idx == 1)
	nav.choose(0)
	var switched := nav.switch_direction(1)
	check("nav: switch_direction toggles away from default", switched and nav.selected_idx == 1)

	# Advance up to commit point and run branch spline to completion.
	var cur_d := found_j_d
	var steps := 0
	while not nav.is_maneuvering() and steps < 200:
		cur_d += 1.0
		nav.update_approach(lake, cur_d, 1.6, 10.0, 0.1)
		steps += 1
	check("nav: commits to alternate branch near junction", nav.mode == RideNavigator.Mode.BRANCH, "steps=%d" % steps)
	var branch_steps := 0
	var max_jump := 0.0
	var last_pos := Vector3.INF
	while nav.is_maneuvering() and branch_steps < 600:
		var st := nav.step_maneuver(9.0, 1.0 / 60.0)
		var pos: Vector3 = st.pos
		if last_pos != Vector3.INF:
			max_jump = maxf(max_jump, pos.distance_to(last_pos))
		last_pos = pos
		branch_steps += 1
	var branch_handoff := nav.pop_handoff()
	check("nav: branch splice completes smoothly", not branch_handoff.is_empty() and max_jump < 0.5,
		"route=%s max_jump=%.3f" % [str(branch_handoff.route.id) if not branch_handoff.is_empty() else "none", max_jump])
	check("nav: branch switches to a different route", not branch_handoff.is_empty() and branch_handoff.route.id != lake.id)

	# 4. Smooth U-turn at low speed vs high speed (rear-tyre slip check).
	nav.reset()
	var start_fwd: Vector3 = lake.road_frame(200.0)[1]
	var ok_lo := nav.start_uturn(lake, 200.0, 1.6, 3.5)
	check("nav: low-speed U-turn starts", ok_lo and nav.mode == RideNavigator.Mode.UTURN)
	var peak_slip_lo := 0.0
	var end_fwd_lo := start_fwd
	var ut_jump_lo := 0.0
	last_pos = Vector3.INF
	for i in 600:
		if not nav.is_maneuvering():
			break
		var st := nav.step_maneuver(3.5, 1.0 / 60.0)
		peak_slip_lo = maxf(peak_slip_lo, absf(float(st.rear_slip)))
		end_fwd_lo = st.flat
		if last_pos != Vector3.INF:
			ut_jump_lo = maxf(ut_jump_lo, (st.pos as Vector3).distance_to(last_pos))
		last_pos = st.pos
	var handoff_lo := nav.pop_handoff()
	check("nav: low-speed U-turn reverses route smoothly",
		not handoff_lo.is_empty() and handoff_lo.route.id == "lake_rev" and start_fwd.dot(end_fwd_lo) < -0.8 and ut_jump_lo < 0.35,
		"dot=%.2f jump=%.3f" % [start_fwd.dot(end_fwd_lo), ut_jump_lo])
	check("nav: low-speed U-turn has minimal rear-tyre slip", peak_slip_lo < 0.02, "peak=%.4f" % peak_slip_lo)

	nav.reset()
	var ok_hi := nav.start_uturn(lake, 200.0, 1.6, 12.0)
	check("nav: high-speed U-turn starts", ok_hi and nav.mode == RideNavigator.Mode.UTURN)
	var peak_slip_hi := 0.0
	var av := RiderAvatar.new()
	root.add_child(av)
	await process_frame
	var peak_avatar_slip := 0.0
	var spd := 12.0
	for i in 600:
		if not nav.is_maneuvering():
			break
		var st := nav.step_maneuver(spd, 1.0 / 60.0)
		spd = move_toward(spd, minf(spd, float(st.speed_cap)), 4.5 / 60.0)
		peak_slip_hi = maxf(peak_slip_hi, absf(float(st.rear_slip)))
		av.animate(spd, 80.0, 1.0 / 60.0, 180.0, 0.0, float(st.curvature), 0.0, float(st.rear_slip))
		peak_avatar_slip = maxf(peak_avatar_slip, absf(av.rear_slip_angle()))
	for i in 120:
		av.animate(8.0, 80.0, 1.0 / 60.0, 180.0, 0.0, 0.0, 0.0, 0.0)
	check("nav: high-speed U-turn produces rear-tyre slip", peak_slip_hi > 0.12 and peak_avatar_slip > 0.08,
		"target=%.3f avatar=%.3f" % [peak_slip_hi, peak_avatar_slip])
	check("nav: rear-tyre slip recovers to zero after U-turn", absf(av.rear_slip_angle()) < 0.005,
		"after=%.4f" % av.rear_slip_angle())
	av.free()

	# 5. Traffic anti-wobble, anti-stuck, and route remapping.
	var trf := Traffic.new()
	var veh := VehicleTraffic.new()
	root.add_child(trf)
	root.add_child(veh)
	trf.setup(lake, 8, 2500.0)
	veh.setup(lake, "busy", 2500.0)
	var phys := RidePhysics.new()
	phys.speed = 9.0
	var pd := 2500.0
	var lane := 1.6
	var lane_v := 0.0
	var sign_flips := 0
	var prev_lv_sign := 0.0
	var min_speed := INF
	var dt := 1.0 / 30.0
	for step_i in 900:   # 30 seconds of busy riding
		var g := lake.grade(pd)
		phys.step(220.0, g, dt)
		var desired_v := minf(phys.steady_speed(220.0, g), lake.corner_speed(pd, phys.speed))
		var ls := lake.lane_scale(pd)
		phys.limit_speed(lake.corner_speed(pd, phys.speed), dt)
		phys.limit_speed(minf(veh.speed_behind(pd, 1.0, lane * ls, phys.speed), trf.speed_behind(pd, lane)), dt, 5.0)
		pd += phys.speed * dt
		if step_i > 60:
			min_speed = minf(min_speed, phys.speed)
		trf.vehicles = veh
		trf.step(dt, pd, phys.speed, lane)
		veh.step(dt, pd, phys.speed, lane, trf.road_users())
		var target_lane := trf.steer_player(dt, pd, phys.speed, lane, desired_v)
		var moved := Traffic.ease_lane(lane, lane_v, target_lane, minf(0.8 / maxf(ls, 0.28), 2.2), dt)
		lane = moved.x
		lane_v = moved.y
		if absf(lane_v) > 0.12:
			var sgn := signf(lane_v)
			if prev_lv_sign != 0.0 and sgn != prev_lv_sign:
				sign_flips += 1
			prev_lv_sign = sgn
	check("traffic: player does not get stuck in busy traffic", min_speed > 3.5 and (pd - 2500.0) > 180.0,
		"min_v=%.2f m/s dist=%.0f m" % [min_speed, pd - 2500.0])
	check("traffic: no rapid lateral wobbling", sign_flips <= 12, "flips=%d" % sign_flips)

	# Remapping keeps traffic intact on reversed route.
	var lake_rev := Route.find(routes, "lake_rev")
	var info := lake.road_at(pd)
	var rev_d := lake_rev.find_road_pos(int(info.road), float(info.s), -float(info.sign))
	trf.remap_route(lake_rev, rev_d)
	veh.remap_route(lake_rev, rev_d)
	check("traffic: remap_route updates route cleanly", trf.route == lake_rev and veh.route == lake_rev and trf.npcs.size() == 8)

	trf.free()
	veh.free()

	# 6. Other maps also build valid junction graphs.
	for map_id: String in ["fantasy", "volcano"]:
		var wm := WorldGen.new(7, map_id)
		wm.generate()
		var rm := Route.all(wm)
		var nm := RideNavigator.new()
		nm.build(wm, rm)
		check("nav: junctions built on %s" % map_id, nm.junctions.size() >= 4, "count=%d" % nm.junctions.size())

	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
