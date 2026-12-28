# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for mountain bike physics (hardtail speed penalty on paved
## roads, road bike penalty on dirt trails), MTB route generation across all
## three maps, and live RiderAvatar bike switching.
##   godot --headless --path game -s res://tests/test_mtb.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_physics_penalties()
	_test_avatar_switching()
	_test_mtb_routes()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _steady_speed(bike_type: String, surface: String, power: float, grade: float) -> float:
	var p := RidePhysics.new()
	p.rider_mass = 75.0
	p.set_bike(bike_type, surface)
	for i in 60 * 600:
		p.step(power, grade, 1.0 / 60.0)
	return p.speed


func _test_physics_penalties() -> void:
	var road_flat := _steady_speed(RidePhysics.BIKE_ROAD, RidePhysics.SURFACE_ROAD, 200.0, 0.0)
	var mtb_flat := _steady_speed(RidePhysics.BIKE_HARDTAIL, RidePhysics.SURFACE_ROAD, 200.0, 0.0)
	var road_climb := _steady_speed(RidePhysics.BIKE_ROAD, RidePhysics.SURFACE_ROAD, 250.0, 6.0)
	var mtb_climb := _steady_speed(RidePhysics.BIKE_HARDTAIL, RidePhysics.SURFACE_ROAD, 250.0, 6.0)
	var road_dirt := _steady_speed(RidePhysics.BIKE_ROAD, RidePhysics.SURFACE_TRAIL, 200.0, 0.0)
	var mtb_dirt := _steady_speed(RidePhysics.BIKE_HARDTAIL, RidePhysics.SURFACE_TRAIL, 200.0, 0.0)
	var penalty := (road_flat - mtb_flat) / road_flat

	check("physics: road on road matches server baseline", absf(road_flat - 9.426) < 0.01, "%.3f m/s" % road_flat)
	check("physics: hardtail on road has 10-16% speed penalty", penalty > 0.10 and penalty < 0.16,
		"road=%.2f mtb=%.2f (-%.1f%%)" % [road_flat, mtb_flat, penalty * 100.0])
	check("physics: hardtail slower on paved climb", mtb_climb < road_climb * 0.94,
		"road=%.2f mtb=%.2f m/s" % [road_climb, mtb_climb])
	check("physics: hardtail faster than road bike on dirt trail", mtb_dirt > road_dirt * 1.10,
		"mtb=%.2f road=%.2f m/s" % [mtb_dirt, road_dirt])

	var dyn := RidePhysics.new()
	dyn.set_bike(RidePhysics.BIKE_HARDTAIL, RidePhysics.SURFACE_ROAD)
	var crr_road := dyn.crr
	dyn.set_surface(RidePhysics.SURFACE_TRAIL)
	check("physics: dynamic surface change updates crr", dyn.crr > crr_road and dyn.bike_mass == 12.0,
		"road=%.4f trail=%.4f" % [crr_road, dyn.crr])


func _test_avatar_switching() -> void:
	var av := RiderAvatar.new()
	av.bike_type = RidePhysics.BIKE_ROAD
	get_root().add_child(av)
	check("avatar: starts on road bike", av.bike != null and not av.bike.is_mtb())
	av.set_bike_type(RidePhysics.BIKE_HARDTAIL)
	check("avatar: switches cleanly to hardtail", av.bike != null and av.bike.is_mtb())
	av.animate(7.5, 84.0, 0.05, 210.0, 0.04, 0.01, 1.0)
	check("avatar: animates hardtail on rough trail", av.bike._fork_travel > 0.0)
	av.set_bike_type(RidePhysics.BIKE_ROAD)
	av.animate(9.0, 88.0, 0.05, 200.0, 0.0, 0.0, 0.0)
	check("avatar: switches cleanly back to road bike", av.bike != null and not av.bike.is_mtb())
	var saddle := av.bike.saddle_y
	for _i in 20:
		av.animate(9.0, 0.0, 0.05, 0.0)
	av.set_bike_type(RidePhysics.BIKE_HARDTAIL)
	av.set_bike_type(RidePhysics.BIKE_ROAD)
	check("avatar: a bike taken while freewheeling has its saddle as high", is_equal_approx(av.bike.saddle_y, saddle),
		"%.4f, before %.4f m" % [av.bike.saddle_y, saddle])
	av.queue_free()


func _test_mtb_routes() -> void:
	var expected := {
		"valley": ["forest_loop", "ridge_loop", "valley_dirt_loop"],
		"fantasy": ["whisper_loop", "crag_loop"],
		"volcano": ["lava_loop", "cinder_loop"],
	}
	for m: String in expected:
		var w := WorldGen.new(7, m)
		w.generate()
		var routes := Route.all(w)
		var by_id := {}
		for r in routes:
			by_id[r.id] = r
		for rid: String in expected[m]:
			for suffix: String in ["", "_rev"]:
				var full := rid + suffix
				var ok_has: bool = by_id.has(full)
				check("route %s/%s exists" % [m, full], ok_has)
				if not ok_has:
					continue
				var r: Route = by_id[full]
				var gap := r.position(0.0).distance_to(r.position(r.length - 0.01))
				check("route %s/%s valid MTB loop" % [m, full],
					r.is_mtb() and r.length > 1500.0 and r.max_grade < 17.5 and gap < 2.0,
					"len=%.2f km trail=%.0f%% max=%.1f%% gap=%.2f m" % [r.length / 1000.0, r.trail_fraction * 100.0, r.max_grade, gap])
				var saw_trail := false
				var d := 0.0
				while d < r.length:
					if r.surface_at(d) == RidePhysics.SURFACE_TRAIL:
						saw_trail = true
						break
					d += 25.0
				check("route %s/%s samples trail surface" % [m, full], saw_trail and r.lane_scale(d) < 0.5)
