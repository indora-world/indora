# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Passing and meeting other people on roads and trails, ridden in the whole game:
## one move out and back in, nobody rides through anybody, nobody waits for ever.
##   godot --headless --path game -s res://tests/test_overtaking.gd [-- --only=<word,word> --log]
## Prints PASS/FAIL lines and exits with code 1 on any failure.

const DT := 1.0 / 60.0
const BIKE_LONG := 1.6       # metres along the road in which two bikes are beside each other
const BIKE_WIDE := 0.4       # and the room between their middles they need then
const WALKER_LONG := 1.0
const WALKER_WIDE := 0.45

var failures := 0
var game: Node
var only := ""
var talk := false
var cost := Vector2()
var seen := {}               # what happened in the current ride, see _look


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.trim_prefix("--only=")
		elif a == "--log":
			talk = true
	_run.call_deferred()


func _run() -> void:
	await _world("valley", [_one_move, _two_riders_in_a_row, _busy_road, _partner_waits, _people_online, _online_wheel, _meet_on_a_trail, _busy_trail, _walker_and_dog, _second_try])
	print("%d failure(s)  physics %.1f s, pictures %.1f s" % [failures, cost.x / 1e6, cost.y / 1e6])
	quit(1 if failures > 0 else 0)


func _world(style: String, tests: Array[Callable]) -> void:
	tests = tests.filter(func(t: Callable) -> bool:
		return only == "" or Array(only.split(",")).any(func(w: String) -> bool: return w in str(t.get_method())))
	if tests.is_empty():
		return
	game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.set("given_args", PackedStringArray(["--style=" + style, "--traffic=1", "--vehicles=off", "--walkers=0", "--quality=0"]))
	root.add_child(game)
	await process_frame
	# From here on this test turns the pedals.
	game.process_mode = Node.PROCESS_MODE_DISABLED
	for t in tests:
		await t.call()
	game.queue_free()
	await process_frame


# --- Riding ---------------------------------------------------------------------------

func _start(route: String, d: float, power: float, bike: String, riders: int, partner := 0.0) -> void:
	var o: Dictionary = game.ride_options.duplicate()
	o.merge({route = route, laps = 0, partner = partner, ghost = false, bike = bike}, true)
	game.trainer.sim_power = power
	game._begin_ride(o, null, 0)
	game._place_at(d)
	game._waiting = false
	var tr: Traffic = game.traffic
	tr.set_count(0)
	tr._rng.seed = 90210
	tr.reset(game.route, d)
	tr.set_count(riders)
	var dw: DogWalkers = game.dog_walkers
	for p in dw.pairs:
		p.root.queue_free()
	dw.pairs.clear()
	dw.put_player(game.route, d)
	_forget()


func _forget() -> void:
	seen = {moves = 0, through = 0.0, closest = INF, near = INF, met = 0.0, dog = 0.0, out = 0.0, out_long = 0.0, was = false, waited = 0.0, who = {}, outs = {}, others_long = 0.0}


func _rider(x: Traffic.Npc, ahead: float, dir: float, speed: float, wkg: float, keep: float, lane := INF) -> void:
	x.dir = dir
	x.d = game.distance + ahead
	x.prev_d = x.d
	x.wkg = wkg
	x.physics.rider_mass = 75.0
	x.keep = keep
	x.lane = keep if lane == INF else lane
	x.physics.speed = speed


func _ride(seconds: float) -> void:
	for i in roundi(seconds / DT):
		var t0 := Time.get_ticks_usec()
		game._physics_frame(DT)
		var t1 := Time.get_ticks_usec()
		if i % 3 == 2:
			game._process_frame(DT * 3.0)     # 20 pictures a second are enough here
		if i % 60 == 0:
			await process_frame     # the engine tidies up between two pictures only
		cost.x += t1 - t0
		cost.y += Time.get_ticks_usec() - t1
		_look(i)


## Everybody on the way: [place, sideways metres right of the route, direction, name].
func _people() -> Array:
	var r: Route = game.route
	var out := [[game.distance, game._lane * r.lane_scale(game.distance), 1.0, "you"]]
	for i in game.traffic.npcs.size():
		var x: Traffic.Npc = game.traffic.npcs[i]
		out.append([x.d, x.lane * r.lane_scale(x.d) * x.dir, x.dir, "rider %d" % i])
	if game.partner:
		out.append([game.partner.distance, game.partner.lane * r.lane_scale(game.partner.distance), 1.0, "partner"])
	return out


func _look(i: int) -> void:
	var out: bool = game.traffic.player.out
	if out != seen.was:
		seen.was = out
		seen.moves += int(out)
		if talk:
			print("   %6.1f s  %s  lane %.2f  %.1f m/s (%.1f free)  %s" % [i * DT, "out" if out else "in ", game._lane, game.physics.speed, game._desired_speed, _near()])
	if game._lane < 1.2:
		seen.out += DT
		seen.out_long = maxf(seen.out_long, seen.out)
	else:
		seen.out = 0.0
	for x: Traffic.Npc in game.traffic.npcs:
		var t: float = seen.outs.get(x, 0.0) + DT if x.me.out else 0.0
		seen.outs[x] = t
		seen.others_long = maxf(seen.others_long, t)
	var all := _people()
	for a in all.size():
		for b in range(a + 1, all.size()):
			var along := absf(float(all[a][0]) - float(all[b][0]))
			if along > BIKE_LONG:
				continue
			var side := absf(float(all[a][1]) - float(all[b][1]))
			var key := "met" if all[a][2] != all[b][2] else "through"
			if key == "met":
				seen.near = minf(seen.near, side)
			elif a == 0:
				seen.closest = minf(seen.closest, side)
			if side < BIKE_WIDE:
				_note(key, str(all[a][3]) + " / " + str(all[b][3]), i, side)
	var dw: DogWalkers = game.dog_walkers
	for p in dw.pairs:
		for w: Array in [["walker", p.d, dw._lane(p)], ["dog", _dog_at(p).x, _dog_at(p).y]]:
			for q: Array in all:
				var side := absf(float(q[1]) - float(w[2]))
				if absf(float(q[0]) - float(w[1])) < WALKER_LONG and side < WALKER_WIDE:
					_note("dog", str(q[3]) + " / " + str(w[0]), i, side)


func _note(key: String, who: String, i: int, side: float) -> void:
	seen[key] += DT
	if talk and i - int(seen.who.get(who, -999)) > 30:
		print("   %6.1f s  %s %s, %.2f m, lane %.2f  %s" % [i * DT, key, who, side, game._lane, _near()])
	seen.who[who] = i


func _near() -> String:
	var out := ""
	for q: Array in _people().slice(1):
		if absf(float(q[0]) - game.distance) < 40.0:
			out += "%s%s %+.1f m at %.2f  " % [q[3], "" if q[2] > 0.0 else " (coming)", float(q[0]) - game.distance, q[1]]
	return out


## Where the dog of a pair is: x along the route, y metres right of it.
func _dog_at(p: DogWalkers.Pair) -> Vector2:
	return game.dog_walkers.dog_place(p, p.d)


func _summary() -> String:
	return "%d moves, %.2f s inside others, %.2f s through oncoming, %.2f s through walkers, passed at %.2f m, met at %.2f m, out for %.0f s, the others %.0f s" % [
		seen.moves, seen.through, seen.met, seen.dog, seen.closest, seen.near, seen.out_long, seen.others_long]


# --- Rides ----------------------------------------------------------------------------

## A slower rider ahead: out, past and in again, once.
func _one_move() -> void:
	for spec: Array in [["shore", 0.0, 165.0, "road", 2.1, 4.0, 1.8], ["ridge_loop", 600.0, 230.0, "hardtail", 2.1, 3.0, 1.8]]:
		_start(spec[0], spec[1], spec[2], spec[3], 1)
		await _ride(8.0)
		var x: Traffic.Npc = game.traffic.npcs[0]
		_rider(x, 14.0, 1.0, spec[5], spec[6], spec[4])
		seen.moves = 0
		await _ride(45.0)
		check("%s: one move past a slower rider" % spec[0], seen.moves == 1 and x.d < game.distance - 5.0 and game._lane > 1.4 and seen.through == 0.0, "%s, %.0f m ahead" % [_summary(), game.distance - x.d])


## Two riders, one of them just passing the other: wait behind both until there is room.
func _two_riders_in_a_row() -> void:
	_start("shore", 0.0, 230.0, "road", 2)
	await _ride(8.0)
	for i in 2:
		var x: Traffic.Npc = game.traffic.npcs[i]
		x.physics.cda = 0.4
		_rider(x, 11.0 - 3.0 * i, 1.0, 7.0, 2.0, 1.8, 0.55 if i == 1 else INF)
	game.physics.speed = 7.5
	seen.moves = 0
	await _ride(70.0)
	var last := INF
	for x: Traffic.Npc in game.traffic.npcs:
		last = minf(last, game.distance - x.d)
	check("shore: not into the one who is passing", seen.through == 0.0, _summary())
	check("shore: past both in the end", last > 5.0 and seen.moves <= 3, "%.0f m ahead, %s" % [last, _summary()])


## Twelve riders close together and the pace partner.
func _busy_road() -> void:
	for route: String in ["shore"]:
		_start(route, 1500.0, 230.0, "road", 12, 2.6)
		game.physics.speed = 7.0
		_crowd()
		await _ride(5.0)
		_forget()
		var from: float = game.distance
		await _ride(60.0)
		check("%s: a crowd, nobody rides through anybody" % route, seen.through + seen.met == 0.0, _summary())
		check("%s: and nobody stays out" % route, seen.out_long < 40.0 and game.distance - from > 250.0, "rode %.0f m" % (game.distance - from))


## Everyone here in a row, some ahead and some behind.
func _crowd() -> void:
	for i in game.traffic.npcs.size():
		var x: Traffic.Npc = game.traffic.npcs[i]
		x.d = game.distance - 50.0 + 14.0 * i
		x.prev_d = x.d


## The pace partner is slower and someone comes: stay behind them until there is room.
func _partner_waits() -> void:
	_start("ridge_loop", 600.0, 230.0, "hardtail", 0, 2.2)
	await _ride(8.0)
	game.partner.distance = game.distance + 8.0
	game.partner.physics.speed = 3.0
	game.dog_walkers.spawn_debug("calm", 60.0, -1.0)
	await _ride(60.0)
	check("ridge_loop: not through the pace partner", seen.through == 0.0, _summary())
	check("ridge_loop: past the pace partner after the walker", game._partner_gap() < 0.0, "%.1f m" % game._partner_gap())
	check("ridge_loop: nor through the walker and the dog", seen.dog == 0.0, _summary())


## Riders online are waited for like all others.
func _people_online() -> void:
	_start("ridge_loop", 600.0, 230.0, "hardtail", 0)
	await _ride(8.0)
	game.dog_walkers.spawn_debug("calm", 50.0, -1.0)
	var u := VehicleTraffic.RoadUser.make(game.distance + 10.0, 1.5, 1.0, 1.6)
	var beside := 0.0
	var tr: Traffic = game.traffic
	for i in roundi(60.0 / DT):
		u.d += u.speed * DT
		game._physics_frame(DT)
		tr.others = [u]
		game._process_frame(DT)
		var ls: float = game.route.lane_scale(game.distance)
		if absf(u.d - game.distance) < BIKE_LONG and absf(u.lane - game._lane) * ls < BIKE_WIDE:
			beside += DT
		_look(i)
	check("ridge_loop: not through a rider online", beside == 0.0 and game.distance > u.d + 5.0, "%.2f s inside, %.0f m ahead, %s" % [beside, game.distance - u.d, _summary()])


## Someone online who is only a little slower is not a wall, and a group that starts
## from the same spot gets going together.
func _online_wheel() -> void:
	_start("shore", 0.0, 180.0, "road", 0)
	await _ride(25.0)
	var u := VehicleTraffic.RoadUser.make(game.distance + 7.0, game.physics.speed, 1.0, 1.6)
	u.online = true
	var one: Array[VehicleTraffic.RoadUser] = [u]
	for i in roundi(60.0 / DT):
		u.speed = maxf(game._desired_speed - 0.6, 3.0)
		u.d += u.speed * DT
		game._physics_frame(DT)
		game.traffic.others = one
		if i % 3 == 2:
			game._process_frame(DT * 3.0)
	check("shore: past somebody online who is 0.6 m/s slower", u.d - game.distance < -2.0, "%.1f m ahead" % (game.distance - u.d))
	_start("shore", 0.0, 180.0, "road", 0)
	var others: Array[VehicleTraffic.RoadUser] = []
	for k in 5:
		others.append(VehicleTraffic.RoadUser.make(0.2 * k, 0.0, 1.0, 1.6))
		others[k].online = true
	var free := 0.0
	var speed := 0.0
	for i in roundi(15.0 / DT):
		speed = minf(speed + 0.6 * DT, 6.0)
		free += speed * DT
		for o in others:
			o.speed = speed
			o.d += speed * DT
		game._physics_frame(DT)
		game.traffic.others = others
		if i % 3 == 2:
			game._process_frame(DT * 3.0)
	check("shore: a group starts from one spot", game.distance > free - 4.0, "%.1f m behind them" % (free - game.distance))


## Two who come towards each other on a trail each keep to their side.
func _meet_on_a_trail() -> void:
	for behind: bool in [false, true]:
		_start("forest_loop", 700.0, 230.0, "hardtail", 2 if behind else 1)
		await _ride(8.0)
		var from: float = game.distance
		_rider(game.traffic.npcs[0], 80.0, -1.0, 5.0, 2.5, 1.6)
		if behind:
			_rider(game.traffic.npcs[1], 12.0, 1.0, 2.5, 1.2, 1.8)
		await _ride(40.0)
		check("forest_loop: room for someone who comes%s" % (" while a slower one is ahead" if behind else ""), seen.met == 0.0 and seen.through == 0.0 and seen.near > 0.9, _summary())
		check("forest_loop: and goes on riding", game.distance - from > 90.0, "%.0f m" % (game.distance - from))


func _busy_trail() -> void:
	_start("forest_loop", 700.0, 280.0, "hardtail", 10)
	game.dog_walkers.setup(game.route, game.distance)
	var from: float = game.distance
	_crowd()
	await _ride(5.0)
	_forget()
	await _ride(110.0)
	check("forest_loop: busy, nobody rides through anybody", seen.met + seen.through == 0.0, _summary())
	check("forest_loop: nor through walkers and dogs", seen.dog == 0.0, _summary())
	check("forest_loop: and on they go", game.distance - from > 350.0, "%.0f m" % (game.distance - from))


## Walkers make room for a rider who passes them, and for two side by side.
func _walker_and_dog() -> void:
	for dir: float in [-1.0, 1.0]:
		for pers: String in ["calm", "yappy"]:
			_start("ridge_loop", 600.0, 230.0, "hardtail", 1)
			await _ride(8.0)
			_rider(game.traffic.npcs[0], 12.0, 1.0, 2.5, 1.2, 1.8)
			game.dog_walkers.spawn_debug(pers, 45.0, dir)
			await _ride(60.0)
			check("ridge_loop: past a %s dog walked %s" % [pers, "with us" if dir > 0.0 else "towards us"], seen.dog == 0.0 and seen.through == 0.0 and game.distance > game.traffic.npcs[0].d, _summary())


## No room at first: out as soon as there is.
func _second_try() -> void:
	_start("ridge_loop", 600.0, 230.0, "hardtail", 1)
	await _ride(8.0)
	var x: Traffic.Npc = game.traffic.npcs[0]
	_rider(x, 14.0, 1.0, 2.5, 1.2, 2.1)
	game.dog_walkers.spawn_debug("calm", 50.0, -1.0)
	await _ride(60.0)
	check("ridge_loop: past the slower rider once the walker is gone", game.distance > x.d + 5.0 and seen.moves == 1, "%.0f m ahead, %s" % [game.distance - x.d, _summary()])
	check("ridge_loop: through nobody", seen.through + seen.dog == 0.0, _summary())
