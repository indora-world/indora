# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks of what happens where a trail begins or ends: no vehicle and no dog
## walker vanishes in sight, and nobody is run over by the cars that drive straight on.
##   godot --headless --path game -s res://tests/test_trail_ends.gd

const DT := 1.0 / 60.0

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var valley := WorldGen.new(7, WorldStyle.VALLEY)
	valley.generate()
	var routes := Route.all(valley)
	_test_ride(Route.find(routes, "valley_dirt_loop"), 2350.0, true)
	_test_ride(Route.find(routes, "valley_dirt_loop"), 5950.0, false)
	_test_ride(Route.find(routes, "ridge_loop_rev"), 40.0, true)
	for r in routes:
		if r.trail_fraction > 0.0:
			_test_crossing(r)
	_test_walkers_turn(Route.find(routes, "forest_loop"))
	_test_walkers_meet(Route.find(routes, "forest_loop"))
	_test_left_behind(Route.find(routes, "forest_loop"), Route.find(routes, "lake_rev"))
	_test_comes_back(Route.find(routes, "panorama"), Route.find(routes, "fondo_loop"))
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


## Rides past the end of a trail in busy traffic.
func _test_ride(r: Route, from: float, onto: bool) -> void:
	var what := "onto a trail" if onto else "off a trail"
	var tr := Traffic.new()
	var vt := VehicleTraffic.new()
	var dw := DogWalkers.new()
	for n: Node in [tr, vt, dw]:
		get_root().add_child(n)
	tr.setup(r, 6, from)
	vt.setup(r, "busy", from)
	dw.setup(r, from)
	tr.vehicles = vt
	dw.vehicles = vt
	var d := from
	var vanished := PackedStringArray()
	var left := {}
	var through := 0
	for i in int(75.0 / DT):
		d += 7.5 * DT
		var here := r.place(d)
		var was := {}
		for v: VehicleTraffic.Vehicle in vt.vehicles + vt.leaving:
			if v.road >= 0 or absf(v.d - d) < VehicleTraffic.SHOW:
				was[v] = vt.spot(v)
		var walks := dw.pairs.map(func(p: DogWalkers.Pair) -> float: return p.d)
		tr.walkers = dw.road_users()
		tr.step(DT, d, 7.5, 1.6)
		dw.step(DT, d, 7.5)
		vt.step(DT, d, 7.5, 1.6, tr.road_users())
		for v: VehicleTraffic.Vehicle in was:
			var jump := vt.spot(v).distance_to(was[v])
			if jump > 2.0 and (was[v] as Vector3).distance_to(here) < VehicleTraffic.SHOW - 5.0:
				vanished.append("%s %.0f m away after %.0f s" % [v.kind, (was[v] as Vector3).distance_to(here), i * DT])
		for k in walks.size():
			if absf(dw.pairs[k].d - walks[k]) > 1.0 and absf(walks[k] - d) < DogWalkers.SHOW - 1.0:
				vanished.append("dog walker %.0f m away after %.0f s" % [absf(walks[k] - d), i * DT])
		for v in vt.leaving:
			left[v] = true
			through += int(_run_over(vt, v, r, d, 1.6 * r.lane_scale(d), 7.5) != "")
	check("%s, %s: nobody vanishes in sight" % [r.id, what], vanished.is_empty(), ", ".join(vanished.slice(0, 5)))
	check("%s, %s: cars drive on along the road and nobody is run over" % [r.id, what], (left.size() > 0 or not onto) and through == 0,
		"%d cars left, overlapping for %.2f s" % [left.size(), through * DT])
	for n: Node in [tr, vt, dw]:
		n.queue_free()


## Name of the one that a car which has left the course stands on, "" if nobody.
func _run_over(vt: VehicleTraffic, v: VehicleTraffic.Vehicle, r: Route, d: float, lane: float, speed: float) -> String:
	var sp: Dictionary = VehicleTraffic.SPECS[v.kind]
	var at := vt.spot(v)
	var fwd := vt._heading(v, 0.0)
	var p := r.road_point(d, lane) - at
	var u := VehicleTraffic.RoadUser.make(d, speed, 1.0, lane)
	if absf(p.dot(fwd)) < float(sp.half_len) + u.half_len * 0.5 and absf(p.dot(fwd.cross(Vector3.UP))) < float(sp.half_w) + u.half_w:
		return "player"
	return ""


## At both ends of a route's trails: cars that arrive there together with the player.
func _test_crossing(r: Route) -> void:
	var ends: Array[Vector2] = []      # distance, the way a car drives towards the trail
	for k in int(r.length):
		var now := r.surface_at(k) == RidePhysics.SURFACE_TRAIL
		if now != (r.surface_at(k + 1.0) == RidePhysics.SURFACE_TRAIL):
			ends.append(Vector2(k, -1.0 if now else 1.0))
	var through := 0
	var runs := 0
	var stuck := 0
	for e in ends:
		for early in [-3.0, -1.5, 0.0, 1.5, 3.0]:
			for speed: float in [4.0, 9.0]:
				var vt := VehicleTraffic.new()
				get_root().add_child(vt)
				var d := e.x - speed * 8.0
				vt.setup(r, "off", d)
				var v := vt.spawn_debug("city", 0.0, e.y)
				v.pinned = false
				v.d = e.x - e.y * maxf(v.speed * (8.0 + early), 40.0)
				v.prev_d = v.d
				v.speed = minf(v.speed, r.corner_speed(v.d, v.speed, v.dir))
				runs += 1
				for i in int(18.0 / DT):
					d += speed * DT
					vt.step(DT, d, speed, 1.6)
					if v in vt.leaving:
						through += int(_run_over(vt, v, r, d, 1.6 * r.lane_scale(d), speed) != "")
				stuck += int(v.speed < 1.0 or v in vt.vehicles)
				vt.free()
	check("%s: cars at the ends of the trail let the rider cross" % r.id, runs > 0 and through == 0 and stuck == 0,
		"%d meetings, overlapping for %.2f s, %d cars got stuck" % [runs, through * DT, stuck])


## A walk ends before the trail does: they turn round and come back.
func _test_walkers_turn(r: Route) -> void:
	var end := 0.0
	while r.surface_at(end) != RidePhysics.SURFACE_TRAIL or r.surface_at(end + 1.0) == RidePhysics.SURFACE_TRAIL:
		end += 1.0
	var dw := DogWalkers.new()
	get_root().add_child(dw)
	dw.put_player(r, end - 60.0)
	var p := dw.spawn_debug(DogWalkers.PERS_CALM, 40.0, 1.0)
	p.pinned = false
	var furthest := 0.0
	var turn := 0.0
	for i in int(30.0 / DT):
		var yaw := p.yaw
		dw.step(DT, end - 60.0, 0.0)
		furthest = maxf(furthest, p.d)
		turn = maxf(turn, absf(p.yaw - yaw))
	check("dog walkers turn round before the trail ends", furthest < end - 8.0 and p.dir < 0.0 and p.d < furthest - 8.0 and turn < 0.1,
		"came to %.0f m before the end, now %.0f m before it" % [end - furthest, end - p.d])
	dw.queue_free()


## Two people with dogs who meet, or one who overtakes the other, make room.
func _test_walkers_meet(r: Route) -> void:
	for way: float in [-1.0, 1.0]:
		var dw := DogWalkers.new()
		get_root().add_child(dw)
		dw.put_player(r, 260.0)
		var a := dw.spawn_debug(DogWalkers.PERS_CALM, 0.0, 1.0)
		var b := dw.spawn_debug(DogWalkers.PERS_YAPPY, 18.0, way)
		a.speed = 2.2
		var least := INF      # metres from one line to the other while they are side by side
		for i in int(30.0 / DT):
			dw.step(DT, 100.0, 0.0)
			if absf(a.d - b.d) < 1.2:
				least = minf(least, absf(dw._lane(a) - dw._lane(b)))
		check("dog walkers %s make room" % ("who meet" if way < 0.0 else "who overtake others"), a.d > b.d + 2.0 and least > 0.8 and least < INF, "%.2f m apart" % least)
		dw.free()


## The player has turned off a trail: those still on it get past one another.
func _test_left_behind(trail: Route, road: Route) -> void:
	var near := Vector2(INF, 0.0)      # where the road comes closest to the trail, and how close
	var from := 260.0
	for d in range(0, int(road.length), 10):
		var dist := road.place(d).distance_to(trail.place(from))
		if dist < near.x:
			near = Vector2(dist, d)
	for who: String in ["walker", "cyclist", "dirtbike"]:
		for way: float in [-1.0, 1.0]:
			if who != "walker" and way > 0.0:
				continue      # it stays behind those
			var vt := VehicleTraffic.new()
			var tr := Traffic.new()
			var dw := DogWalkers.new()
			for n: Node in [vt, tr, dw]:
				get_root().add_child(n)
			tr.vehicles = vt
			dw.vehicles = vt
			dw.traffic = tr
			vt.setup(trail, "off", from)
			tr.setup(trail, 1 if who == "cyclist" else 0, from)
			dw.put_player(trail, from)
			var v := vt.spawn_debug("dirtbike", -90.0)
			v.pinned = false
			var o: VehicleTraffic.Vehicle = null
			if who == "walker":
				dw.spawn_debug(DogWalkers.PERS_CALM, -40.0, way)
			elif who == "dirtbike":
				o = vt.spawn_debug("dirtbike", 20.0, way)
				o.pinned = false
			else:
				var x := tr.npcs[0]
				x.d = from - 40.0
				x.dir = way
				x.physics.speed = 4.0
			vt.remap_route(road, near.y)
			tr.remap_route(road, near.y)
			dw.remap_route(road, near.y)
			var other := func() -> VehicleTraffic.RoadUser:
				return vt.as_users([o] as Array[VehicleTraffic.Vehicle])[0] if o else dw.road_users()[0] if who == "walker" else tr.road_users()[0]
			var through := 0
			var least := INF
			var past := 0.0
			for i in int(25.0 / DT):
				tr.walkers = dw.road_users()
				tr.step(DT, near.y, 0.0, 1.6)
				dw.step(DT, near.y, 0.0)
				vt.step(DT, near.y, 0.0, 1.6, tr.road_users() + dw.road_users())
				var u: VehicleTraffic.RoadUser = other.call()
				if u.route != v.route or v not in vt.leaving:
					break
				through += int(vt.hits(v, u))
				past = maxf(past, v.d - u.d)
				if past < 5.0:
					least = minf(least, v.speed)
			check("a dirt bike left on the trail gets past a %s %s" % [who, "coming towards it" if way < 0.0 else "ahead"], past > 5.0 and through == 0,
				"%.0f m past, overlapping for %.2f s, slowest %.1f m/s" % [past, through * DT, least])
			for n: Node in [vt, tr, dw]:
				n.free()


## A car that goes straight on where the player turns off belongs to their course again when
## they come back to its road, also a lap later.
func _test_comes_back(r: Route, other: Route) -> void:
	var at := 0.0      # just before their ways part
	while r.spot_on(other, at, 1.0, 0.0).is_empty() or not r.spot_on(other, at + 20.0, 1.0, 0.0).is_empty():
		at += 10.0
	var vt := VehicleTraffic.new()
	get_root().add_child(vt)
	vt.setup(r, "off", at)
	var v := vt.spawn_debug("city", 70.0)
	v.pinned = false
	var there := float(r.spot_on(other, at, 1.0, 0.0).d)
	var jump := 0.0
	var left := false
	for i in int(6.0 / DT):
		var was := vt.spot(v)
		if i == 30:
			vt.remap_route(other, there)
			left = v in vt.leaving
		elif i == 240:
			vt.remap_route(r, at + r.length)
		vt.step(DT, [at, there, at + r.length][int(i >= 30) + int(i >= 240)], 0.0, 1.6)
		jump = maxf(jump, vt.spot(v).distance_to(was) - v.speed * DT)
	check("a car that went straight on is back on the course when the player comes back",
		left and v in vt.vehicles and absf(v.d - at - r.length) < 200.0 and jump < 0.3, "%.0f m ahead, moved %.2f m at once" % [v.d - at - r.length, jump])
	vt.free()
