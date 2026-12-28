# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## The water: the whitewater rivers and lake courses of every map, the cyclists and
## animals beside them, the boats' physics and the rowing machine's readings.
##   godot --headless --path game -s res://tests/test_water.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run()


func _run() -> void:
	await process_frame
	for m: String in WorldStyle.IDS:
		_test_map(m)
	_test_boats()
	await _test_scull()
	await _test_wake()
	_test_rowing()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _test_map(m: String) -> void:
	var w := WorldGen.new(7, m)
	w.generate()
	var river := w.river
	check("water: %s has a river" % m, river != null)
	if river == null:
		return
	var rising := 0
	for i in range(1, river.points.size()):
		if river.points[i].y > river.points[i - 1].y + 0.001:
			rising += 1
	check("water: %s river only runs downhill" % m, rising == 0, "%d rises" % rising)
	check("water: %s river ends level with the lake" % m, absf(river.points[river.points.size() - 1].y) < 0.01)
	var lowest := INF
	for c: Dictionary in river.crossings:
		var road := w.roads[int(c.road)].sample(float(c.s))
		lowest = minf(lowest, road.y - river.points[int(c.i)].y)
	check("water: %s roads cross on bridges, clear of the water" % m, not river.crossings.is_empty() and lowest > 2.0, "%.1f m" % lowest)

	var routes := WaterRoute.all_of(w)
	check("water: %s has three water routes" % m, routes.size() == 3)
	for r: WaterRoute in routes:
		var dry := 0
		var iced := 0
		var d := 0.0
		while d < r.length:
			var p := r.position(d)
			if (r.water != WaterRoute.RIVER or d > r.river_end + 30.0) and w.lake_distance(p.x, p.z) > 0.97:
				dry += 1
			for o: Array in WaterRoute.obstacles(w):
				if Vector2(p.x, p.z).distance_to(o[0]) < float(o[1]):
					iced += 1
			d += 4.0
		check("water: %s stays on the water" % r.id, dry == 0, "%d points ashore" % dry)
		check("water: %s steers clear of the ice" % r.id, iced == 0, "%d points" % iced)
		check("water: %s is a route of some length" % r.id, r.length > 500.0 and r.is_water() and Route.map_of(r.id) == m, "%.0f m" % r.length)
		check("water: %s is in the catalogue" % r.id, RouteCatalog.find(r.id) != null and Previews.of_route(r.id) != null)
		check("water: %s never asks the trainer to climb" % r.id, r.climb == 0.0 and r.max_grade == 0.0)
		if r.water == WaterRoute.RIVER:      # the rapids are quick, but not a waterfall
			var top := r.current_at(r.river_end * 0.4)
			check("water: %s carries a boat gently" % r.id, top > 0.8 and top < 1.6, "%.2f m/s" % top)
			check("water: %s goes on round the lake, a run of 3 to 5 km" % r.id, r.length > r.river_end + 1500.0 and r.length > 3000.0 and r.length < 5000.0, "%.0f m" % r.length)
			var line := WaterRoute.lake_course(w)
			var at: Vector3 = (line.loop as PackedVector3Array)[int(line.line)]
			var passes := 0
			var inside := false
			var d2 := r.river_end
			while d2 < r.length:
				var near := r.position(d2).distance_to(at) < 5.0
				if near and not inside:
					passes += 1
				inside = near
				d2 += 2.0
			check("water: %s runs under the lap line once for every lap, and ends there" % r.id, passes == WaterRoute.lake_laps(w) + 1, "%d times, %d laps" % [passes, WaterRoute.lake_laps(w)])
	_test_shore_riders(w)
	_test_animals(w)


## The cyclists on the bank ride to and fro in one go: none jumps from place to place,
## leaves the road or rides through another.
func _test_shore_riders(w: WorldGen) -> void:
	var water := WaterWorld.new()
	root.add_child(water)
	water.gen = w
	water.set_shore_riders(true)
	var cam := Camera3D.new()       # far from all of them
	root.add_child(cam)
	cam.global_position = Vector3(0.0, 3000.0, 0.0)
	var dt := 1.0 / 20.0
	var last: Array[Vector3] = []
	var fastest := 0.0
	var nearest := INF
	var beside := 0.0
	for r: Dictionary in water._shore:
		water._move_shore(r, dt, cam)
		last.append((r.node as Node3D).position)
	for f in 600 * 20:
		for k in last.size():
			var r: Dictionary = water._shore[k]
			water._move_shore(r, dt, cam)
			var p := (r.node as Node3D).position
			fastest = maxf(fastest, p.distance_to(last[k]) / dt)
			last[k] = p
			for i in k:
				nearest = minf(nearest, p.distance_to(last[i]))
			if f % 20 == 0:
				beside = maxf(beside, w.road_distance(p.x, p.z))
	check("water: %s has cyclists on the bank" % w.map, last.size() >= 4, str(last.size()))
	check("water: %s cyclists ride on, none jumps" % w.map, fastest > 5.0 and fastest < 12.0, "%.0f m/s" % fastest)
	check("water: %s cyclists stay on the road and clear of each other" % w.map, beside < 5.5 and nearest > 3.0, "%.1f m beside it, %.1f m apart" % [beside, nearest])
	cam.free()
	water.free()


## Nobody grazes in the river, and a deer that runs from a rider stops on dry land beside the roads.
func _test_animals(w: WorldGen) -> void:
	var rider := Node3D.new()
	var herd := Wildlife.new()
	herd.style = w.map
	herd.setup(w, rider)
	var roads: Array[Vector3] = []
	for rd in w.roads:
		for s in range(0, int(rd.length), 5):
			roads.append(rd.sample(s))
	var far := Vector3(0.0, 0.0, 1e5)
	var wet := 0
	var bolts := 0
	var bad := 0
	for a in herd.animals:
		for t in 1800:       # half an hour on their own
			herd._think(a, 1.0, far)
			var p := a.node.position
			if a.state == "walk" and (p.y < 0.0 or w.lake_distance(p.x, p.z) < 1.0 or w.river_near(p.x, p.z)):
				wet += 1
		if a.kind != "deer" and a.kind != "stag":
			continue
		for hop in 40:
			var p := a.node.position
			var near := roads.filter(func(q: Vector3) -> bool: return absf(Vector2(q.x - p.x, q.z - p.z).length() - 50.0) < 4.0)
			if near.is_empty():      # too far from every road by now
				break
			herd._think(a, 0.0, near[hop * 7 % near.size()])
			bolts += 1
			var to := a.target
			if w.height_at(to.x, to.z) < 0.0 or w.lake_distance(to.x, to.z) < 1.0 or w.river_near(to.x, to.z) or w.road_distance(to.x, to.z) < 6.0:
				bad += 1
			a.node.position = Vector3(to.x, w.height_at(to.x, to.z), to.z)
			a.state = "graze"
	check("water: %s animals graze on dry land" % w.map, wet == 0, "%d s in the water" % wet)
	if bolts > 0:
		check("water: %s deer run to dry land beside the roads" % w.map, bad == 0, "%d of %d end in water or on a road" % [bad, bolts])
	herd.free()
	rider.free()


func _speed(boat: String, watts: float, turbulence := 0.0) -> float:
	var p := RidePhysics.new()
	p.set_boat(boat)
	p.turbulence = turbulence
	for i in 120 * 30:
		p.step(watts, 0.0, 1.0 / 30.0)
	return p.speed


func _test_boats() -> void:
	var kayak := _speed(RidePhysics.BOAT_KAYAK, 200.0)
	var canoe := _speed(RidePhysics.BOAT_CANOE, 200.0)
	check("boats: a kayak at 200 W goes like a kayak", kayak > 2.5 and kayak < 5.0, "%.2f m/s" % kayak)
	check("boats: a canoe is slower than a kayak", canoe > 2.0 and canoe < kayak - 0.2, "%.2f m/s" % canoe)
	check("boats: no power, no way", _speed(RidePhysics.BOAT_KAYAK, 0.0) < 0.05)
	var wild := _speed(RidePhysics.BOAT_KAYAK, 150.0, 0.85)
	var calm := _speed(RidePhysics.BOAT_KAYAK, 150.0)
	check("boats: white water holds a kayak back", wild < calm * 0.85, "%.2f against %.2f m/s" % [wild, calm])
	var p := RidePhysics.new()
	p.set_boat(RidePhysics.BOAT_CANOE)
	p.set_bike(RidePhysics.BIKE_ROAD)
	check("boats: choosing a bike puts the boat away", p.boat == "")
	check("boats: unknown boats fall back to the rowing scull", RidePhysics.valid_boat("submarine") == RidePhysics.BOAT_SCULL)
	check("boats: the scull is the first boat of the list", RidePhysics.BOATS[0] == RidePhysics.BOAT_SCULL)
	var scull := _speed(RidePhysics.BOAT_SCULL, 150.0)
	check("boats: a scull at 150 W holds a 2:15 pace or better", scull > 500.0 / 135.0 and scull < 4.6, "%.2f m/s" % scull)
	check("boats: a scull is the fastest boat", scull > _speed(RidePhysics.BOAT_KAYAK, 150.0) + 0.2)


## The rower: feet stay on the stretcher and hands on the oar handles all through a stroke.
func _test_scull() -> void:
	var av := BoatAvatar.make(BoatAvatar.SCULL, RandomNumberGenerator.new(), true)
	root.add_child(av)
	await process_frame
	await process_frame
	var c: Dictionary = av._crew[0]
	var f: Figure = c.figure
	var here := av._rock.global_transform
	var hands := 0.0
	var feet := 0.0
	var seat_lo := 9.0
	var seat_hi := -9.0
	for k in 48:
		await process_frame          # the skeleton settles between two frames, as in the game
		av._pose(c, TAU * k / 48.0, true)
		seat_lo = minf(seat_lo, f.position.z)
		seat_hi = maxf(seat_hi, f.position.z)
		for i in 2:
			var half := "Right" if i == 0 else "Left"
			var grip := here * ((c.oars[i] as Node3D).transform * Vector3(0.0, 0.13, 0.0))
			var wrist := f.bone_point("mixamorig_%sHand" % half)
			var palm := wrist.lerp(f.bone_point("mixamorig_%sHandMiddle4" % half), 0.35)      # the hand lies on the handle
			var oar := c.oars[i] as Node3D
			var near := Geometry3D.get_closest_point_to_segment(palm, here * oar.transform.origin,
				here * (oar.transform * Vector3(0.0, 0.26, 0.0)))
			hands = maxf(hands, palm.distance_to(near))
			if k == 0 and i == 0:
				print("  (the grip point is %.3f m from the palm)" % palm.distance_to(grip))
			var ankle := here * Vector3((-1.0 if i == 0 else 1.0) * BoatAvatar.ANKLE.x, BoatAvatar.ANKLE.y - av._draft, BoatAvatar.ANKLE.z)
			feet = maxf(feet, f.bone_point("mixamorig_%sFoot" % half).distance_to(ankle))
	check("scull: the hands lie on the oar handles", hands < 0.06, "%.3f m off" % hands)
	check("scull: the feet stay on the stretcher", feet < 0.03, "%.3f m off" % feet)
	check("scull: the seat slides at least 40 cm", seat_hi - seat_lo > 0.4, "%.2f m" % (seat_hi - seat_lo))
	av.queue_free()


## What the boat does to the water: foam round it, puddles where the blades pull,
## droplets, all pooled; the Low preset leaves the droplets and half the puddles out.
func _test_wake() -> void:
	var rng := RandomNumberGenerator.new()
	var av := BoatAvatar.make(BoatAvatar.SCULL, rng, true)
	root.add_child(av)
	check("wake: a scull has one", av.wake != null and av.wake.get_parent() == av)
	check("wake: a floating toy has none", BoatAvatar.make(BoatAvatar.FLOAT, rng, false).wake == null)
	var most := 0
	var drops := 0
	for i in 150:
		await process_frame
		av.global_position.z -= 4.0 / 30.0
		av.animate(1.0 / 30.0, 28.0, 0.0, false)
		var seen := 0
		for m: MeshInstance3D in av.wake._puddles:
			seen += 1 if m.visible else 0
		most = maxi(most, seen)
		for d: CPUParticles3D in av.wake._drops:
			drops += 1 if d.emitting else 0
	check("wake: it feels the pace", absf(av.speed - 4.0) < 0.6, "%.2f m/s" % av.speed)
	check("wake: the blades leave puddles, never more than the pool", most >= 2 and most <= BoatWake.PUDDLES, "%d at most" % most)
	check("wake: the pool is not used up by one stroke", most < BoatWake.PUDDLES, "%d of %d" % [most, BoatWake.PUDDLES])
	for i in 30:
		av.wake.update(0.1, 4.0, 0.0, false)
	var left := 0
	for m: MeshInstance3D in av.wake._puddles:
		left += 1 if m.visible else 0
	check("wake: the puddles fade out again", left == 0, "%d left" % left)
	check("wake: the blades throw droplets", drops > 0)
	# The current carries the puddles along.
	av.current = 2.0
	var m0: MeshInstance3D = av.wake._puddles[0]
	av.wake._puddle(Vector3.ZERO, 1.0, 1.0)
	var at := m0.global_position
	av.wake._ages[0] = 0.0
	av.wake.update(0.5, 4.0, 0.0, false, 2.0)
	check("wake: puddles drift with the river", m0.global_position.distance_to(at) > 0.9, "%.2f m" % m0.global_position.distance_to(at))
	# Low: no droplets, half the pool.
	BoatWake.lean = true
	for d: CPUParticles3D in av.wake._drops:
		d.emitting = false
	av.wake._throw(Vector3.ZERO, 1.0)
	var thrown := 0
	for d: CPUParticles3D in av.wake._drops:
		thrown += 1 if d.emitting else 0
	check("wake: the Low preset throws no droplets", thrown == 0)
	for i in BoatWake.PUDDLES * 2:
		av.wake._puddle(Vector3.ZERO, 1.0, 1.0)
	check("wake: the Low preset keeps to half the puddles", av.wake._next_puddle < BoatWake.PUDDLES / 2)
	BoatWake.lean = false
	av.queue_free()


func _test_rowing() -> void:
	var t := TrainerService.new()
	check("rowing: starts as non-rower", not t.is_rower)
	t._on_rowing(28.0, 10, 125, 180, 4)
	check("rowing: stroke rate and power arrive", t.stroke_rate == 28.0 and t.power == 180.0 and t.cadence == 28.0)
	check("rowing: marks trainer as rower", t.is_rower)
	t._on_rowing(-1.0, -1, -1, 210, -1)      # the other half of a split reading
	check("rowing: a split reading keeps what it does not carry", t.stroke_rate == 28.0 and t.power == 210.0)
	check("rowing: the crew paddles at the machine's rate", BoatRide.stroke_rate(t) == 28.0)
	t._on_disconnected()
	check("rowing: disconnect clears rower flag", not t.is_rower)
	t.stroke_rate = 0.0
	t.power = 150.0
	t.cadence = 90.0
	t.pedal(5.0, 2.0)
	check("rowing: on a bike the rate follows the cadence", BoatRide.stroke_rate(t) > 35.0 and BoatRide.stroke_rate(t) <= 46.0)
	t.free()
