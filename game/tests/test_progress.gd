# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for routes, progression and imports:
##   godot --headless --path game -s res://tests/test_progress.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_test_history()
	_test_window_fits()
	_test_work_totals()
	_test_levels_and_weeks()
	_test_plans()
	_test_course_import()
	_test_ghost()
	_test_draft()
	_test_routes()
	_test_maps()
	_test_texts()
	_test_graphics()
	await _test_shadow_edges()
	_test_texture_sharpness()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _ride(watts: float, seconds: int) -> RideStats:
	var s := RideStats.new()
	for i in seconds * 10:
		s.add(0.1, watts, 0, 90.0)
	return s


func _test_work_totals() -> void:
	var stats := RideStats.new()
	for i in 125:
		stats.add(0.1, 200.0, 0, 90.0)
	var summary := stats.summary(200)
	var entry := RideHistory.make_entry(stats, 200, {route = "lake"})
	check("work: 12.5 seconds at 200 W accumulates 2500 J", is_equal_approx(stats.work_joules(), 2500.0), str(stats.work_joules()))
	check("work: live, summary and history totals agree at 3 kJ",
		stats.work_kj() == 3 and int(summary.kj) == 3 and int(entry.kj) == 3,
		"%d / %d / %d" % [stats.work_kj(), int(summary.kj), int(entry.kj)])


func _test_graphics() -> void:
	const CARD := RenderingDevice.DEVICE_TYPE_DISCRETE_GPU
	var wrong := ""
	for c: Array in [
			["AMD Radeon(TM) Graphics", CARD, 0], ["AMD Radeon 780M Graphics", CARD, 0], ["AMD Radeon(TM) RX Vega 10 Graphics", CARD, 0],
			["Intel(R) Iris(R) Xe Graphics", CARD, 0], ["Intel(R) UHD Graphics 620", CARD, 0], ["Intel(R) Arc(TM) Graphics", CARD, 0],
			["Something New", RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU, 0], ["Apple M2", RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU, 1],
			["NVIDIA GeForce GTX 1660 Ti", CARD, 1], ["NVIDIA GeForce MX450", CARD, 1], ["AMD Radeon RX 580 Series", CARD, 1],
			["NVIDIA GeForce RTX 3060", CARD, 2], ["AMD Radeon RX 9070 XT", CARD, 2], ["AMD Radeon RX 5700 XT", CARD, 2], ["Intel(R) Arc(TM) A770 Graphics", CARD, 2]]:
		if Quality.for_adapter(c[0], c[1]) != c[2]:
			wrong += "%s: %d; " % [c[0], Quality.for_adapter(c[0], c[1])]
	check("graphics: first preset fits the adapter", wrong.is_empty(), wrong)
	var a := AutoResolution.new()
	a._base = 0.67
	for i in 900:
		a._advance(60.0 * pow(a.scale_at(a.step) / 0.67, 2.0), 1.0 / 60.0)
	check("graphics: resolution drops on a slow chip", a.step > 0 and 1080.0 * a.scale_at(a.step) >= AutoResolution.MIN_LINES, "step %d" % a.step)
	var low := a.step
	for i in 2400:
		a._advance(24.0, 1.0 / 60.0)
	check("graphics: resolution stays put in between", a.step == low)
	for i in 2400:
		a._advance(8.0, 1.0 / 60.0)
	check("graphics: resolution comes back", a.step == 0)
	a.free()


func _test_shadow_edges() -> void:
	await process_frame
	# Without a temporal pass, soft shadows are a cloud of dots; the weather must not bring them back.
	var sky := SkyRig.new()
	root.add_child(sky)
	for q in Quality.PRESETS.size():
		sky.lean = Quality.is_lean(q)
		var soft := true
		var hard := true
		for cloud: float in [0.0, 1.0, 0.3]:
			sky.overcast = cloud
			soft = soft and sky.sun.light_angular_distance > 0.0
			hard = hard and sky.sun.light_angular_distance == 0.0
		check("graphics: shadow edges on preset %d" % q, hard if Quality.is_lean(q) else soft, "%.2f" % sky.sun.light_angular_distance)
	sky.free()


func _test_window_fits() -> void:
	# Leaving fullscreen must not put the title bar above the screen.
	var fit: Callable = preload("res://scripts/core/settings.gd").fit_rect
	var screen := Rect2i(0, 0, 3840, 1032)
	var got: Rect2i = fit.call(Rect2i(952, -31, 1936, 1100), screen)
	check("window: too tall comes down and fits", got == Rect2i(952, 0, 1936, 1032), str(got))
	got = fit.call(Rect2i(100, 50, 1280, 759), screen)
	check("window: one that fits stays", got == Rect2i(100, 50, 1280, 759), str(got))
	var left := Rect2i(-1920, 0, 1920, 1032)
	got = fit.call(Rect2i(-300, 600, 1296, 759), left)
	check("window: back onto its own screen", left.encloses(got) and got.size == Vector2i(1296, 759), str(got))


func _test_texture_sharpness() -> void:
	# The engine reads textures sharper than a reduced picture can show and counts on a
	# temporal pass to calm them. Low has none, and far mountains would sparkle.
	var vp := SubViewport.new()
	for scale: float in [0.5, 0.67, 1.0]:
		Quality.apply(0, scale, vp, null, null)
		var total := log(vp.scaling_3d_scale) / log(2.0) + vp.texture_mipmap_bias
		check("graphics: Low at %d %% reads textures as sharp as its pixels" % roundi(scale * 100.0), absf(total) < 0.01, "%.2f" % total)
	# On a slow chip Low goes down further while riding, and the textures have to follow.
	var a := AutoResolution.new()
	a._base = 0.67
	a.step = AutoResolution.STEPS.size() - 1
	a.use_step(vp)
	var left := log(vp.scaling_3d_scale) / log(2.0) + vp.texture_mipmap_bias
	check("graphics: textures follow a lowered resolution", vp.scaling_3d_scale < 0.5 and absf(left) < 0.01, "%.2f" % left)
	a.free()
	vp.free()


func _test_history() -> void:
	var h := RideHistory.new()
	h.transient = true
	var e1 := RideHistory.make_entry(_ride(200.0, 1800), 250, {route = "lake", distance = 15000.0, climbed = 150.0, laps = [600.0, 590.0], segments = {"lake:climb": 120.0}})
	var r1 := h.add_ride(e1)
	check("history: first ride sets records quietly", r1.records.is_empty(), str(r1.records))
	check("history: first ride achievements", r1.achievements.has("first_ride") and r1.achievements.has("first_lap"), str(r1.achievements))
	check("history: best lap kept", is_equal_approx(h.best("lap:lake"), 590.0))
	check("history: 5 min power", h.best("p300") == 200.0, str(h.best("p300")))
	check("history: live beats", h.beats("p300", 210.0) and not h.beats("p300", 190.0))
	check("history: unknown key never beats", not h.beats("p3600", 500.0))
	var e2 := RideHistory.make_entry(_ride(240.0, 1200), 250, {route = "lake", distance = 9000.0, laps = [570.0], segments = {"lake:climb": 110.0}})
	var r2 := h.add_ride(e2)
	var keys := []
	for rec: Array in r2.records:
		keys.append(rec[0])
	check("history: improvements announced", keys.has("p300") and keys.has("lap:lake") and keys.has("seg:lake:climb"), str(keys))
	check("history: slower lap is no record", is_equal_approx(h.best("lap:lake"), 570.0))
	check("history: segment record achievement", r2.achievements.has("segment_pr"), str(r2.achievements))
	check("history: xp earned = kJ + achievements", r2.xp == roundi(240.0 * 1200 / 1000.0) + 100 * r2.achievements.size(), "%d" % r2.xp)
	check("history: totals", is_equal_approx(h.total("distance"), 24000.0) and h.total_laps() == 3, "%f %d" % [h.total("distance"), h.total_laps()])
	var curve := h.power_curve()
	check("history: power curve takes the best", int(curve.get("300", 0)) == 240 and int(curve.get("1800", 0)) == 200, str(curve))
	var e3 := RideHistory.make_entry(_ride(150.0, 1800), 250, {route = "lake", laps = [565.0, 560.0, 562.0]})
	var r3 := h.add_ride(e3)
	var laps_rec: Array = r3.records.filter(func(r: Array) -> bool: return r[0] == "lap:lake")
	check("history: one lap record per ride, best lap vs old mark", laps_rec.size() == 1 and laps_rec[0][1] == 570.0 and laps_rec[0][2] == 560.0, str(laps_rec))
	var today := RideHistory.new()
	today.transient = true
	var second := {}
	for k in 2:
		second = today.add_ride(RideHistory.make_entry(_ride(200.0, 600), 250, {date = 1.8e9 + 3600.0 * k, segments = {"lake:climb": 110.0 + 20.0 * k}}))
	check("history: a slower segment an hour after the record is no record", not second.achievements.has("segment_pr"), str(second.achievements))
	var found := today.find_secret("ufo")
	var third := today.add_ride(RideHistory.make_entry(_ride(200.0, 600), 250, {date = 1.8e9 + 7200.0}), found)
	check("history: the achievement for a secret counts for the ride", found == ["secret_first"] and third.achievements == ["secret_first"] and third.xp == 220, "%s, %d XP" % [third.achievements, third.xp])


func _test_levels_and_weeks() -> void:
	check("levels: thresholds", RideHistory.level_for(0) == 1 and RideHistory.level_for(299) == 1 and RideHistory.level_for(300) == 2 and RideHistory.level_for(900) == 3)
	check("levels: xp_for_level inverse", RideHistory.level_for(RideHistory.xp_for_level(7)) == 7 and RideHistory.level_for(RideHistory.xp_for_level(7) - 1) == 6)
	var h := RideHistory.new()
	h.transient = true
	var now := Time.get_unix_time_from_system()
	var ws := RideHistory.week_start(now, 0)
	var local := Time.get_datetime_dict_from_unix_time(int(ws) + int(Time.get_time_zone_from_system().bias) * 60)
	check("weeks: week starts on local Monday 00:00", ws <= now and now - ws < 7 * 86400 and local.weekday == 1 and local.hour == 0, str(local))
	for k in 3:   # one 70-minute ride in each of the last three weeks
		var e := RideHistory.make_entry(_ride(180.0, 4200), 250, {date = RideHistory.week_start(now, k) + 3600.0})
		h.add_ride(e)
	check("weeks: minutes this week", is_equal_approx(h.week_minutes(0), 70.0), str(h.week_minutes(0)))
	h.weekly_goal_min = 60
	check("weeks: streak", h.streak_weeks() == 3, str(h.streak_weeks()))
	var tr := h.trend(30)
	check("trend: one point per day", tr.size() == 30 or tr.size() == 31, str(tr.size()))


func _test_plans() -> void:
	var lib := Workout.library("en")
	var ids := {}
	for w in lib:
		ids[w.id] = true
	var plans := Workout.plans("en")
	check("plans: four plans", plans.size() >= 4, str(plans.size()))
	var missing := []
	for p in plans:
		for week: Array in p.weeks:
			for wid in week:
				if not ids.has(str(wid)):
					missing.append(str(wid))
	check("plans: every plan workout exists", missing.is_empty(), str(missing))
	var h := RideHistory.new()
	h.transient = true
	var plan: Dictionary = plans[0]
	h.set_plan(str(plan.id))
	var first: Array = h.plan_next(plan)
	check("plans: starts at week 1", first.size() == 3 and first[0] == 0 and first[1] == 0, str(first))
	var e := RideHistory.make_entry(_ride(200.0, 600), 250, {workout = "x", workout_id = first[2], compliance = 0.9})
	e.date = Time.get_unix_time_from_system() + 5.0
	h.add_ride(e)
	var nxt: Array = h.plan_next(plan)
	check("plans: done workout advances the plan", nxt != first, "%s -> %s" % [first, nxt])
	var weak := RideHistory.make_entry(_ride(100.0, 600), 250, {workout = "x", workout_id = nxt[2], compliance = 0.2})
	weak.date = Time.get_unix_time_from_system() + 10.0
	h.add_ride(weak)
	check("plans: a failed workout does not count", h.plan_next(plan) == nxt)

	var de_return := Workout.plans("de").filter(func(p: Dictionary) -> bool: return str(p.id) == "easy_return")
	check("plans: the easy return plan is there and localised", de_return.size() == 1 and str(de_return[0].name) == "Sanfter Wiedereinstieg", str(de_return))
	check("plans: a plan can be kept to one figure", Workout.allowed_for_figure([] as Array[int], 1)
		and Workout.allowed_for_figure([0] as Array[int], 0) and not Workout.allowed_for_figure([0] as Array[int], 1))
	var en_check: Workout = null
	var de_check: Workout = null
	for w in Workout.library("en", 200, 0):
		if w.id == "gentle_saddle_check":
			en_check = w
	for w in Workout.library("de", 200, 0):
		if w.id == "gentle_saddle_check":
			de_check = w
	check("plans: easy return step cues localised (en/de)", en_check != null and de_check != null and str(en_check.steps[0].text) != "" and str(de_check.steps[0].text) != "" and str(en_check.steps[0].text) != str(de_check.steps[0].text))
	check("plans: the first easy return workout stays gentle", en_check != null and en_check.peak_frac() <= 0.55 and is_equal_approx(en_check.total_duration(), 900.0))


func _test_course_import() -> void:
	var dir := OS.get_cache_dir().path_join("indora_test")
	DirAccess.make_dir_recursive_absolute(dir)
	var erg := dir.path_join("test.erg")
	var f := FileAccess.open(erg, FileAccess.WRITE)
	f.store_string("[COURSE HEADER]\nVERSION = 2\nFILE NAME = Watts test\nFTP = 250\nMINUTES WATTS\n[END COURSE HEADER]\n[COURSE DATA]\n0.00\t125\n5.00\t125\n5.00\t250\n10.00\t250\n10.00\t100\n12.00\t200\n[END COURSE DATA]\n")
	f.close()
	var w := Workout.from_course(erg, 200)
	check("import: .erg parsed", w != null and w.steps.size() == 3, str(w.steps.size()) if w else "null")
	if w:
		check("import: .erg watts relative to file FTP", absf(float(w.steps[0].lo) - 0.5) < 0.001 and absf(float(w.steps[1].lo) - 1.0) < 0.001, str(w.steps[0]))
		check("import: .erg ramp step", w.steps[2].kind == "ramp" and absf(float(w.steps[2].hi) - 0.8) < 0.001, str(w.steps[2]))
		check("import: .erg duration", is_equal_approx(w.total_duration(), 720.0), str(w.total_duration()))
		check("import: name from header", w.name == "Watts test", w.name)
	var mrc := dir.path_join("test.mrc")
	f = FileAccess.open(mrc, FileAccess.WRITE)
	f.store_string("[COURSE HEADER]\nVERSION = 2\nMINUTES PERCENT\n[END COURSE HEADER]\n[COURSE DATA]\n0.00 50\n10.00 50\n10.00 95\n20.00 95\n[END COURSE DATA]\n")
	f.close()
	var m := Workout.from_course(mrc, 200)
	check("import: .mrc percent", m != null and m.steps.size() == 2 and absf(float(m.steps[1].lo) - 0.95) < 0.001, str(m.steps) if m else "null")
	var bad := dir.path_join("empty.mrc")
	f = FileAccess.open(bad, FileAccess.WRITE)
	f.store_string("nothing here\n")
	f.close()
	check("import: empty file rejected", Workout.from_course(bad) == null)


func _test_ghost() -> void:
	var g := GhostRider.new()
	var t := PackedFloat32Array()
	for k in 545:   # 5440 m at a steady 8 m/s, then the finish
		t.append(k * GhostRider.STEP / 8.0)
	t.append(680.0)
	g.times = t
	g.lap_time = 680.0
	check("ghost: distance at time", absf(g.distance_at(100.0) - 800.0) < 0.01, str(g.distance_at(100.0)))
	check("ghost: time at distance", absf(g.time_at(800.0) - 100.0) < 0.01, str(g.time_at(800.0)))
	check("ghost: waits at the line after the lap", absf(g.distance_at(900.0) - 5450.0) < 0.01, str(g.distance_at(900.0)))
	g.update(100.0, 0.1)
	g.update(100.1, 0.1)
	check("ghost: speed", absf(g.speed - 8.0) < 0.05, str(g.speed))
	g.free()


func _test_draft() -> void:
	check("draft: none when side by side or far", PacePartner.draft_factor(0.0) == 1.0 and PacePartner.draft_factor(12.0) == 1.0)
	check("draft: strongest close on the wheel", absf(PacePartner.draft_factor(1.0) - 0.67) < 0.001)
	check("draft: fades with the gap", PacePartner.draft_factor(3.0) < PacePartner.draft_factor(6.0) and PacePartner.draft_factor(6.0) < 1.0)
	# A rider on the wheel needs much less power for the same speed.
	var solo := RidePhysics.new()
	var wheel := RidePhysics.new()
	wheel.draft_factor = PacePartner.draft_factor(1.0)
	for i in 6000:
		solo.step(250.0, 0.0, 0.01)
		wheel.step(250.0, 0.0, 0.01)
	check("draft: faster on the wheel", wheel.speed > solo.speed * 1.08, "%.2f vs %.2f m/s" % [wheel.speed, solo.speed])


func _test_routes() -> void:
	var t0 := Time.get_ticks_msec()
	var w := WorldGen.new()
	w.generate()
	var routes := Route.all(w)
	print("  (world and routes %d ms)" % (Time.get_ticks_msec() - t0))
	var ids := []
	for r in routes:
		ids.append(r.id)
	var bases := ["lake", "shore", "summit_loop", "panorama", "col_loop", "peaks_loop", "fondo_loop", "meadow_loop", "forest_loop", "ridge_loop", "valley_dirt_loop"]
	var want_ids := []
	for b in bases:
		want_ids.append_array([b, b + "_rev"])
	var sorted_ids := ids.duplicate()
	sorted_ids.sort()
	want_ids.sort()
	check("routes: eleven routes, each both ways", sorted_ids == want_ids, str(ids))
	for b in bases:
		check("routes: %s reverse id" % b, Route.reverse_id(b) == b + "_rev" and Route.reverse_id(b + "_rev") == b)
	var fwd := Route.find(routes, "lake")
	var rev := Route.find(routes, "lake_rev")
	check("routes: unknown id falls back", Route.find(routes, "nope") == routes[0])
	_check_roads_clear(w)
	_check_mouths(w)
	_check_corners(w, routes)
	check("routes: lap length = road length", absf(fwd.length - w.road_length) < 1.0 and absf(rev.length - w.road_length) < 1.0)
	check("routes: lap index and position", fwd.lap_index(fwd.length * 2.5) == 2 and absf(fwd.lap_pos(fwd.length * 2.5) - fwd.length * 0.5) < 0.01)
	var worst := 0.0
	for d in range(0, int(fwd.length), 97):
		# The same piece of road ridden the other way has the opposite grade.
		var d_rev := fposmod(-float(d), rev.length)
		worst = maxf(worst, absf(fwd.grade(float(d)) + rev.grade(d_rev)))
	check("routes: reverse grade mirrors forward", worst < 0.3, "worst %.2f %%" % worst)
	var kinds := {"lake": "rolling", "shore": "flat", "summit_loop": "climb", "panorama": "rolling", "col_loop": "climb", "peaks_loop": "climb", "fondo_loop": "climb", "meadow_loop": "rolling",
		"forest_loop": "climb", "ridge_loop": "climb", "valley_dirt_loop": "climb"}
	for k: String in kinds.keys():
		kinds[k + "_rev"] = kinds[k]
	for r in routes:
		_check_round_course(r)
		check("routes: %s is %s" % [r.id, kinds[r.id]], r.kind() == kinds[r.id], "%s, %.0f m up in %.1f km" % [r.kind(), r.climb, r.length / 1000.0])
		var segs := []
		for sg in r.segments:
			segs.append(sg.kind)
			check("routes: %s %s inside the lap" % [r.id, sg.kind], float(sg.a) >= 0.0 and float(sg.b) <= r.length and float(sg.b) > float(sg.a))
			if sg.kind == "climb":
				check("routes: %s climb is a real climb" % r.id, float(sg.grade) >= 3.0, "%.1f %%" % float(sg.grade))
		check("routes: %s has a sprint" % r.id, segs.has("sprint"), str(segs))
		if r.kind() != "flat" and not r.is_mtb():   # trails go up and down all the time
			check("routes: %s has a climb" % r.id, segs.has("climb"), str(segs))
		# No jumps anywhere (junction corners included), and the wheels stay on the road.
		var jump := 0.0
		var lo := INF
		var hi := -INF
		var prev := r.position(0.0)
		var d := 1.0
		while d <= r.length + 1.0:
			var p := r.position(d)
			jump = maxf(jump, p.distance_to(prev))
			prev = p
			var h := r.surface(d, 1.6 * r.lane_scale(d))
			lo = minf(lo, h)
			hi = maxf(hi, h)
			d += 1.0
		check("routes: %s continuous" % r.id, jump < 1.3, "%.2f m" % jump)
		check("routes: %s surface sane" % r.id, lo > -0.2 and hi < 0.3, "%.3f .. %.3f" % [lo, hi])
		var vmin := INF
		d = 0.0
		while d < r.length:
			vmin = minf(vmin, r.corner_speed(d, 15.0))
			d += 5.0
		check("routes: %s bends rideable" % r.id, vmin > 4.5, "%.1f m/s" % vmin)
	var lake_v := INF
	for d in range(0, int(fwd.length), 5):
		lake_v = minf(lake_v, fwd.corner_speed(float(d), 15.0))
	check("routes: no braking on the lake loop", lake_v > 14.0, "%.1f m/s" % lake_v)
	var summit := Route.find(routes, "summit_loop")
	for sg in summit.segments:
		if sg.kind == "climb":
			check("routes: summit climb", float(sg.rise) > 120.0 and float(sg.grade) > 5.0 and str(sg.name_key) == "SEG_SUMMIT", "%.0f m at %.1f %%" % [float(sg.rise), float(sg.grade)])
	# Long rides: a 20-30 km route both ways.
	for id in ["fondo_loop", "fondo_loop_rev"]:
		var lr := Route.find(routes, id)
		check("routes: %s is 20-30 km" % id, lr.length > 20000.0 and lr.length < 31000.0, "%.1f km" % (lr.length / 1000.0))
	var col := Route.find(routes, "col_loop")
	check("routes: col has the hairpin climb", col.segments.any(func(sg: Dictionary) -> bool: return sg.kind == "climb" and str(sg.name_key) == "SEG_PASS" and float(sg.rise) > 180.0 and float(sg.grade) > 5.0), str(col.segments))
	var peaks := Route.find(routes, "peaks_loop")
	var n_climbs := peaks.segments.filter(func(sg: Dictionary) -> bool: return sg.kind == "climb").size()
	check("routes: two peaks has two climbs or more", n_climbs >= 2, str(n_climbs))
	# Network: side roads end on the road they join, at its height; grades rideable.
	check("network: seventeen roads and trails", w.roads.size() == 17, str(w.roads.size()))
	for r in w.roads.size():
		var rd := w.roads[r]
		var g := 0.0
		var s := 0.0
		while s < rd.length:
			g = maxf(g, absf(w.grade_at(s, 8.0, r)))
			s += 8.0
		var max_g := 16.5 if rd.surface == RidePhysics.SURFACE_TRAIL else 11.0
		check("network: %s grades" % rd.id, g < max_g, "%.1f %%" % g)
		for j: Dictionary in rd.joins:
			var end := rd.points[0] if int(j.end) == 0 else rd.points[rd.points.size() - 1]
			var at := w.roads[int(j.road)].sample(float(j.s))
			check("network: %s meets %s" % [rd.id, w.roads[int(j.road)].id], end.distance_to(at) < 0.6, "%.2f m apart" % end.distance_to(at))
	check("network: summit chapel", w.summit != Vector3.INF and w.sites.any(func(st: Dictionary) -> bool: return st.kind == "chapel" and (st.pos as Vector3).distance_to(w.summit) < 1.0))
	check("sites: hut at the col", w.sites.any(func(st: Dictionary) -> bool: return st.kind == "hut" and (st.pos as Vector3).distance_to(w.pass_top) < 30.0))
	check("sites: crop field", w.sites.any(func(st: Dictionary) -> bool: return st.kind == "crop"))
	var rim_farms := w.sites.filter(func(st: Dictionary) -> bool:
		var q: Vector3 = st.pos
		return st.kind == "farmhouse" and w.roads[4].curve.get_closest_point(q).distance_to(q) < 60.0)
	check("sites: farms on the panorama road", rim_farms.size() >= 2, str(rim_farms.size()))
	_test_landmarks(w)
	_test_world_styles()
	_test_traffic(Route.find(routes, "summit_loop"))


## A round course: no turning back and no stretch of road ridden twice in a lap.
func _check_round_course(r: Route) -> void:
	var seen := {}
	var twice := 0
	for i in r._road.size():
		var at := Vector2i(r._road[i], int(r._s[i] / 4.0))
		if seen.has(at) and i - int(seen[at]) > 30 and r._road.size() - i > 30:
			twice += 1
		elif not seen.has(at):
			seen[at] = i
	check("%s: no road twice in a lap" % r.id, twice == 0, "%d of %d samples" % [twice, r._road.size()])
	var sharpest := 0.0
	var d := 0.0
	while d < r.length:
		var a := r.position(d) - r.position(d - 20.0)
		var b := r.position(d + 20.0) - r.position(d)
		sharpest = maxf(sharpest, absf(rad_to_deg(Vector2(a.x, a.z).angle_to(Vector2(b.x, b.z)))))
		d += 4.0
	check("%s: no turning back" % r.id, sharpest < 110.0, "%.0f degrees within 40 m" % sharpest)


func _test_world_styles() -> void:
	check("styles: unknown ids fall back to the valley", WorldStyle.valid("bogus") == WorldStyle.VALLEY)
	check("styles: fantasy and volcano are valid ids", WorldStyle.valid("fantasy") == WorldStyle.FANTASY and WorldStyle.valid("volcano") == WorldStyle.VOLCANO)
	check("styles: name keys", WorldStyle.name_key("fantasy") == "WORLD_FANTASY" and WorldStyle.name_key("volcano") == "WORLD_VOLCANO")
	var all := []
	for m: String in Landmarks.MAP_SECRETS:
		for id: String in Landmarks.MAP_SECRETS[m]:
			if not all.has(id):
				all.append(id)
	all.sort()
	var want: Array = RideHistory.SECRETS.duplicate()
	want.sort()
	check("secrets: every secret is on a map", all == want, "%d of %d" % [all.size(), want.size()])


## A key that is in the text table twice shows only its last text.
func _test_texts() -> void:
	var csv := FileAccess.open("res://i18n/strings.csv", FileAccess.READ)
	var seen := {}
	var twice := PackedStringArray()
	while not csv.eof_reached():
		var key := csv.get_csv_line()[0]
		if key != "" and seen.has(key):
			twice.append(key)
		seen[key] = true
	check("texts: every key is there once", seen.size() > 1000 and twice.is_empty(), ", ".join(twice))


## No earth lies on the paved roads: the ground stays below them up to the edge.
func _check_roads_clear(w: WorldGen) -> void:
	var covered := 0
	var worst := 0.0
	var where := ""
	for r in w.roads.size():
		var rd := w.roads[r]
		if rd.surface == RidePhysics.SURFACE_TRAIL:
			continue
		for s in int(rd.length):
			var c := rd.sample(s)
			var t := rd.sample(s + 1.0) - c
			var right := Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)
			var over := 0.0
			for lat: float in [-4.2, -2.1, 0.0, 2.1, 4.2]:
				var p := c + right * lat
				over = maxf(over, w.ground_at_mesh(p.x, p.z) - c.y - w.road_surface(s, lat, r))
			if over > 0.02:
				covered += 1
			if over > worst:
				worst = over
				where = "%s at %d m" % [rd.id, s]
	check("%s: no earth on the paved roads" % w.map, covered == 0, "%d m covered, %.2f m deep on %s" % [covered, worst, where])


## A side road begins as high as the road it leaves, from one edge to the other, also
## where that road climbs.
func _check_mouths(w: WorldGen) -> void:
	var worst := 0.0
	var where := ""
	for r in w.roads.size():
		var rd := w.roads[r]
		for j: Dictionary in rd.joins:
			var main := w.roads[int(j.road)]
			var s := main.half_width if int(j.end) == 0 else rd.length - main.half_width
			var c := rd.sample(s)
			var t := rd.sample(s + 1.0) - rd.sample(s - 1.0)
			var right := Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)
			for k in range(-4, 5):
				var lat := rd.half_width * 0.9 * k / 4.0
				var at := main.locate(c + right * lat, float(j.s))
				var edge := main.sample(at.x).y + w.road_surface(at.x, clampf(at.y, -main.half_width, main.half_width), int(j.road))
				var step := absf(c.y + w.road_surface(s, lat, r) - edge)
				if step > worst:
					worst = step
					where = "%s, %.1f m off its middle" % [rd.id, lat]
	check("%s: side roads begin as high as the road they leave" % w.map, worst < 0.06, "%.2f m at %s" % [worst, where])


## The wheels go over from one road to the next, and past the seam of a loop, without a step.
func _check_corners(w: WorldGen, routes: Array[Route]) -> void:
	var worst := 0.0
	var where := ""
	for r in routes:
		if r.is_water():
			continue
		var step_m := r.length / r._road.size()
		for i: int in r._corner.keys() + [r._road.size() - 1]:
			if r.surface_at(i * step_m) == RidePhysics.SURFACE_TRAIL:
				continue
			var last := 0.0
			for k in 11:
				var d := (i + k * 0.1) * step_m
				var y := r.height(d) + r.surface(d, 1.6 * r.lane_scale(d))
				if k > 0 and absf(y - last) > worst:
					worst = absf(y - last)
					where = "%s at %.1f m" % [r.id, d]
				last = y
	check("%s: no step from one road to the next" % w.map, worst < 0.03, "%.2f m within 10 cm, on %s" % [worst, where])


## The other maps: their own roads and routes, joined, closed and rideable, with
## their buildings and secrets.
func _test_maps() -> void:
	var csv := FileAccess.get_file_as_string("res://i18n/strings.csv")
	for m: String in Route.MAP_ROUTES:
		if m == WorldStyle.VALLEY:   # checked in detail by _test_routes()
			continue
		var t0 := Time.get_ticks_msec()
		var w := WorldGen.new(7, m)
		w.generate()
		var routes := Route.all(w)
		print("  (%s map and routes %d ms)" % [m, Time.get_ticks_msec() - t0])
		var want := []
		for b: String in Route.MAP_ROUTES[m]:
			want.append_array([b, b + "_rev"])
			check("%s: %s has names" % [m, b], csv.contains("\nROUTE_%s," % b.to_upper()) and csv.contains("\nROUTE_%s_REV_DESC," % b.to_upper()))
		var ids := routes.map(func(r: Route) -> String: return r.id)
		_check_roads_clear(w)
		_check_mouths(w)
		_check_corners(w, routes)
		check("%s: every route both ways" % m, ids.size() == want.size() and want.all(func(i: String) -> bool: return ids.has(i)), str(ids))
		var longest := 0.0
		for r in routes:
			longest = maxf(longest, r.length)
			check("%s: %s on its map" % [m, r.id], Route.map_of(r.id) == m)
			_check_round_course(r)
			var jump := 0.0
			var lo := INF
			var hi := -INF
			var prev := r.position(0.0)
			var d := 1.0
			while d <= r.length + 1.0:
				var p := r.position(d)
				jump = maxf(jump, p.distance_to(prev))
				prev = p
				var h := r.surface(d, 1.6 * r.lane_scale(d))
				lo = minf(lo, h)
				hi = maxf(hi, h)
				d += 1.0
			check("%s: %s continuous" % [m, r.id], jump < 1.3, "%.2f m" % jump)
			# What is seen moves evenly: no shiver within each metre.
			var slow := INF
			var fast := 0.0
			for k in 600:
				var at := r.length * k / 600.0
				var run := r.place(at).distance_to(r.place(at + 0.1)) / 0.1
				slow = minf(slow, run)
				fast = maxf(fast, run)
			check("%s: %s even" % [m, r.id], slow > 0.93 and fast < 1.07, "%.3f .. %.3f" % [slow, fast])
			check("%s: %s surface sane" % [m, r.id], lo > -0.2 and hi < 0.3, "%.3f .. %.3f" % [lo, hi])
			check("%s: %s closes" % [m, r.id], r.position(0.0).distance_to(r.position(r.length - 0.5)) < 2.0)
			var vmin := INF
			d = 0.0
			while d < r.length:
				vmin = minf(vmin, r.corner_speed(d, 15.0))
				d += 5.0
			check("%s: %s bends rideable" % [m, r.id], vmin > 4.5, "%.1f m/s" % vmin)
			check("%s: %s has a sprint" % [m, r.id], r.segments.any(func(sg: Dictionary) -> bool: return sg.kind == "sprint"))
		check("%s: a 20-30 km route" % m, longest > 20000.0 and longest < 31000.0, "%.1f km" % (longest / 1000.0))
		for r in w.roads.size():
			var rd := w.roads[r]
			var g := 0.0
			var s := 0.0
			while s < rd.length:
				g = maxf(g, absf(w.grade_at(s, 8.0, r)))
				s += 8.0
			var max_g := 16.5 if rd.surface == RidePhysics.SURFACE_TRAIL else 11.0
			check("%s: %s grades" % [m, rd.id], g < max_g, "%.1f %%" % g)
			for j: Dictionary in rd.joins:
				var end := rd.points[0] if int(j.end) == 0 else rd.points[rd.points.size() - 1]
				var at := w.roads[int(j.road)].sample(float(j.s))
				check("%s: %s meets %s" % [m, rd.id, w.roads[int(j.road)].id], end.distance_to(at) < 0.6, "%.2f m apart" % end.distance_to(at))
		var kinds := w.sites.map(func(st: Dictionary) -> String: return st.kind)
		var need: Array = ["church", "lighthouse", "turf", "hut", "farmhouse", "barn"] if m == "volcano" else ["chapel", "farmhouse", "barn"]
		for k: String in need:
			check("%s: has a %s" % [m, k], kinds.has(k))
		if m == "volcano":
			for f: String in ["lava", "geysers", "pools", "vents", "falls", "stacks", "columns"]:
				check("volcano: %s" % f, not (w.features.get(f, []) as Array).is_empty())
			var town: Dictionary = w.features.get("town", {})
			check("volcano: fishing town", not town.is_empty() and (town.houses as Array).size() > 40 and (town.streets as Array).size() >= 3,
				"%d houses" % (town.get("houses", []) as Array).size())
			check("volcano: lava walls with a gap for the road", (town.get("walls", []) as Array).size() >= 2)
			var gv: Vector2 = town.get("gravel", Vector2(-1.0, -1.0))
			check("volcano: gravel over the new lava, plates over the cracks", gv.y > gv.x + 40.0 and not (town.get("plates", []) as Array).is_empty(), str(gv))
			check("volcano: erupting cones", (town.get("cones", []) as Array).any(func(c: Dictionary) -> bool: return c.active))
			check("volcano: no houses on the lava", (town.get("houses", []) as Array).all(func(h: Dictionary) -> bool: return VolcanoTown.field(w, (h.pos as Vector3).x, (h.pos as Vector3).z).x < 0.05))
			var ice: Dictionary = w.features.get("ice", {})
			check("volcano: icebergs and ice on the beach", (ice.get("bergs", []) as Array).size() > 15 and (ice.get("chunks", []) as Array).size() > 20)
			check("volcano: bridge over the outlet", w.features.has("bridge"))
		else:
			check("fantasy: castle on the crag, shrine at the top of the star road", w.summit != Vector3.INF and w.pass_top != Vector3.INF)
		var lm := Landmarks.new()
		lm.style = m
		lm.setup(w, "Tester")
		for id: String in Landmarks.MAP_SECRETS[m]:
			var best := INF
			for rd in w.roads:
				for p in rd.points:
					best = minf(best, (p + Vector3.UP).distance_to(lm.secret_pos.get(id, Vector3.INF)))
			check("%s: secret %s within reach of a road" % [m, id], best < float(Landmarks.SPOT_RANGE[id]) * 0.8, "%.0f m" % best)
		lm.free()


## Every secret is placed, found only under its condition, and counted once.
func _test_landmarks(w: WorldGen) -> void:
	var lm := Landmarks.new()
	lm.setup(w, "Tester")
	for id: String in Landmarks.MAP_SECRETS["valley"]:
		var best := INF
		for rd in w.roads:
			for p in rd.points:
				best = minf(best, (p + Vector3.UP).distance_to(lm.secret_pos.get(id, Vector3.INF)))
		check("secrets: %s placed within reach of a road" % id, best < float(Landmarks.SPOT_RANGE[id]) * 0.8, "%.0f m" % best)
	check("secrets: nothing found far away", lm.update(0.1, Vector3(0, 2000, 0), 10.0).is_empty())
	var radar: Vector3 = lm.secret_pos.get("radar", Vector3.ZERO)
	check("secrets: radar ignores slow riders", not lm.update(0.1, radar, 9.0).has("radar"))
	check("secrets: radar catches fast riders", lm.update(0.1, radar, 12.0).has("radar"))
	check("secrets: radar shows the speed", lm._radar_digits.text == "43", lm._radar_digits.text)
	check("secrets: found once per ride", not lm.update(0.1, radar, 12.0).has("radar"))
	var found := []
	for id: String in ["ufo", "yeti", "gnomes", "sofa", "graffiti"]:
		found.append_array(lm.update(0.1, lm.secret_pos[id] + Vector3.UP * 1.5, 8.0))
	check("secrets: the rest found when passing by", found.size() == 5, str(found))
	# The lake monster only counts while it is up.
	var at: Vector3 = lm.secret_pos["lake_monster"]
	var seen_down := false
	var seen_up := false
	for i in 1000:
		var got := lm.update(0.1, at, 8.0)
		if got.has("lake_monster"):
			seen_up = lm._monster_up > 0.6
			break
		seen_down = seen_down or lm._monster_up < 0.01
	check("secrets: lake monster seen when it surfaces", seen_down and seen_up)
	lm.free()
	var h := RideHistory.new()
	h.transient = true
	check("secrets: first one unlocks an achievement", h.find_secret("ufo") == ["secret_first"])
	check("secrets: a repeat changes nothing", h.find_secret("ufo").is_empty() and h.secrets.size() == 1)
	var last := []
	for id: String in RideHistory.SECRETS:
		last = h.find_secret(id)
	check("secrets: all found unlocks the second", last == ["secret_all"] and h.achievements.has("secret_all"), str(last))


func _test_traffic(r: Route) -> void:
	var tr := Traffic.new()
	root.add_child(tr)
	tr.setup(r, 8, 0.0)
	var player := 0.0
	var dt := 1.0 / 60.0
	var worst_gap := 0.0
	var v_hi := 0.0
	var lane_ok := true
	for i in 60 * 600:
		player += 8.0 * dt
		tr.step(dt, player, 8.0, 1.6)
		for x in tr.npcs:
			worst_gap = maxf(worst_gap, absf(x.d - player))
			v_hi = maxf(v_hi, x.physics.speed)
			lane_ok = lane_ok and x.lane > 0.4 and x.lane < 2.5
	check("traffic: riders stay around the player", worst_gap < Traffic.WINDOW + 40.0, "%.0f m" % worst_gap)
	check("traffic: sane speeds", v_hi > 4.0 and v_hi < 24.0, "max %.1f m/s" % v_hi)
	check("traffic: keep to their side", lane_ok)
	tr.set_count(3)
	check("traffic: count follows quality", tr.npcs.size() == 3 and tr.get_child_count() >= 3)
	tr.queue_free()
