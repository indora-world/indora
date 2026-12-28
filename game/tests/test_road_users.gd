# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Turning round and off among other people, ridden in the whole game: whoever is in sight
## rides on along their road, nobody pops up, vanishes or jumps, and nobody is ridden through.
##   godot --headless --path game -s res://tests/test_road_users.gd [-- --only=<word,word> --seed=N]
## Prints PASS/FAIL lines and exits with code 1 on any failure.

const DT := 1.0 / 60.0
const SIGHT := 150.0         # metres from the player within which everybody is watched
const FASTEST := 45.0        # m/s: more than that is a jump
const BIKE := Vector2(0.95, 0.25)       # half length and half width

var failures := 0
var game: Node
var only := ""
var rng := RandomNumberGenerator.new()
var first_seed := 0
var was := {}                # who was where in the last picture, see _look
var inside := {}             # who is in whom at the moment
var seen := {}               # what happened in the current ride: kind -> [text]


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.trim_prefix("--only=")
		elif a.begins_with("--seed="):
			first_seed = int(a.trim_prefix("--seed="))
	_run.call_deferred()


func _run() -> void:
	game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.set("given_args", PackedStringArray(["--style=valley", "--traffic=8", "--vehicles=busy", "--walkers=1", "--quality=0"]))
	root.add_child(game)
	await process_frame
	# From here on this test turns the pedals.
	game.process_mode = Node.PROCESS_MODE_DISABLED
	for t: Callable in [_turn_round_in_traffic, _turn_off_in_traffic, _hairpins, _somebody_in_the_way, _partner_far_behind, _camera_on_the_way_round]:
		if only == "" or Array(only.split(",")).any(func(w: String) -> bool: return w in str(t.get_method())):
			await t.call()
	game.queue_free()
	await process_frame
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


# --- Riding ---------------------------------------------------------------------------

func _start(route: String, d: float, more := {}) -> void:
	seed(5 + first_seed)      # the simulator's power wavers: the same way every time
	var o: Dictionary = game.ride_options.duplicate()
	o.merge({route = route, laps = 0, partner = 0.0, ghost = false, bike = "road", vehicles = "busy"}, true)
	o.merge(more, true)
	root.get_node("Settings").vehicle_traffic = o.vehicles
	game.trainer.sim_power = 230.0
	game._begin_ride(o, null, 0)
	game._waiting = false
	game._place_at(d)
	game.traffic.set_count(int(o.get("riders", 8)))
	if game.partner:
		_put_partner(6.0)
	_forget()


func _put_partner(ahead: float, lane := 1.6) -> void:
	game.partner.distance = game.distance + ahead
	game.partner.prev_distance = game.partner.distance
	game.partner.lane = lane
	game.partner.physics.speed = game.physics.speed


func _forget() -> void:
	was.clear()
	inside.clear()
	seen.clear()


func _ride(seconds: float) -> void:
	for i in roundi(seconds / DT):
		game._physics_frame(DT)
		if i % 3 == 2:
			game._process_frame(DT * 3.0)     # 20 pictures a second are enough here
			_look()
		if i % 60 == 0:
			await process_frame     # the engine tidies up between two pictures only


func _note(what: String, detail: String) -> void:
	if not seen.has(what):
		seen[what] = PackedStringArray()
	seen[what].append("%s@%.0f %s" % [game.route.id, game.route.lap_pos(game.distance), detail])


func _count(words: Array[String]) -> int:
	var n := 0
	for k: String in seen:
		if words.any(func(w: String) -> bool: return w in k):
			n += seen[k].size()
	return n


func _show(words: Array[String]) -> String:
	var out := PackedStringArray()
	for k: String in seen:
		if words.any(func(w: String) -> bool: return w in k):
			out.append("%d x %s (%s)" % [seen[k].size(), k, seen[k][0]])
	return ", ".join(out)


## Everybody else: what it is, how large, and whether they can be seen.
func _everybody() -> Dictionary:
	var out := {}
	for x: Traffic.Npc in game.traffic.npcs:
		out[x.avatar.get_instance_id()] = ["cyclist", x.avatar, BIKE]
	for v: VehicleTraffic.Vehicle in game.vehicles.vehicles + game.vehicles.leaving:
		var sp: Dictionary = VehicleTraffic.SPECS[v.kind]
		out[v.model.get_instance_id()] = [v.kind, v.model, Vector2(sp.half_len, sp.half_w)]
	for w: DogWalkers.Pair in game.dog_walkers.pairs:
		out[w.root.get_instance_id()] = ["walker", w.walker, Vector2(0.3, 0.25)]
	if game.partner:
		out[0] = ["partner", game.partner.avatar, BIKE]
	return out


func _look() -> void:
	var here: Vector3 = game.rider.global_position
	var all := _everybody()
	var now := {"you": {pos = here, fwd = -game.rider.global_basis.z, half = BIKE, kind = "you", shown = true, near = true}}
	for id: Variant in all:
		var n: Node3D = all[id][1]
		if not is_instance_valid(n) or not n.is_inside_tree():
			continue
		var p := n.global_position
		var shown := n.is_visible_in_tree()
		var near := p.distance_to(here) < SIGHT
		if all[id][0] == "partner":        # they may come after the player unseen
			near = near and game.camera.is_position_in_frustum(p)
		now[id] = {pos = p, fwd = -n.global_basis.z, half = all[id][2], kind = all[id][0], shown = shown, near = near}
	for id: Variant in was:
		var o: Dictionary = was[id]
		var n: Dictionary = now.get(id, {pos = o.pos, shown = false, near = false})
		var where := "%.0f m away" % here.distance_to(o.pos)
		if o.shown and o.near and not n.shown:
			_note("%s vanishes" % o.kind, where)
		elif not o.shown and n.shown and n.near:
			_note("%s appears" % o.kind, "%.0f m away" % here.distance_to(n.pos))
		elif o.shown and o.near and n.near and o.pos.distance_to(n.pos) > FASTEST * DT * 3.0 + 0.8:
			_note("%s jumps" % o.kind, "%.1f m, %s" % [o.pos.distance_to(n.pos), where])
	if not was.is_empty():
		for id: Variant in now:
			if not was.has(id) and now[id].shown and now[id].near:
				_note("%s appears" % now[id].kind, "%.0f m away" % here.distance_to(now[id].pos))
	was = now
	var ids := now.keys()
	for i in ids.size():
		for j in range(i + 1, ids.size()):
			var a: Dictionary = now[ids[i]]
			var b: Dictionary = now[ids[j]]
			if not a.shown or not b.shown or not a.near or not b.near or a.pos.distance_squared_to(b.pos) > 36.0:
				continue
			var key := "%s %s" % [ids[i], ids[j]]
			if not _meet(a, b):
				inside.erase(key)
			elif not inside.has(key):
				inside[key] = true
				_note("%s in %s" % [a.kind, b.kind], "%.0f m away" % here.distance_to(a.pos))


## Whether two of them are in each other, seen from above. Tyres may touch.
static func _meet(a: Dictionary, b: Dictionary) -> bool:
	if absf(a.pos.y - b.pos.y) > 1.5:
		return false
	var rel := Vector2(b.pos.x - a.pos.x, b.pos.z - a.pos.z)
	var a1 := Vector2(a.fwd.x, a.fwd.z).normalized()
	var b1 := Vector2(b.fwd.x, b.fwd.z).normalized()
	for axis: Vector2 in [a1, a1.orthogonal(), b1, b1.orthogonal()]:
		var reach: float = a.half.x * absf(axis.dot(a1)) + a.half.y * absf(axis.dot(a1.orthogonal())) \
				+ b.half.x * absf(axis.dot(b1)) + b.half.y * absf(axis.dot(b1.orthogonal())) - 0.3
		if absf(rel.dot(axis)) >= reach:
			return false
	return true


# --- Rides ----------------------------------------------------------------------------

func _turn_round_in_traffic() -> void:
	for spec: Array in [["panorama_rev", 5600.0], ["shore", 1100.0]]:
		rng.seed = 11 + first_seed
		_start(spec[0], spec[1], {partner = 2.6})
		var turns := 0
		await _ride(4.0)
		for k in 4:
			turns += int(game._request_uturn())
			await _ride(rng.randf_range(10.0, 14.0))
		_report("turning round on %s" % spec[0], turns)


func _turn_off_in_traffic() -> void:
	rng.seed = 23 + first_seed
	for spec: Array in [["panorama", 3000.0], ["valley_dirt_loop", 0.0]]:
		_start(spec[0], spec[1], {partner = 2.6})
		var turns := 0
		for k in 3:
			var next: Dictionary = game.navigator._scan_next_junction(game.route, game.distance + 60.0, 8000.0)
			if next.is_empty():
				break
			game._place_at(game.distance + 60.0 + float(next.dist) - 110.0)
			_put_partner(rng.randf_range(3.0, 12.0) * (1.0 if k % 2 == 0 else -1.0))
			was.clear()
			var from: String = game.route.id
			for i in 30:
				await _ride(1.0)
				if game.navigator.has_choice() and game.navigator.selected_idx == 0 and game.route.id == from:
					game._request_turn_switch(1)
				if game.route.id != from:
					turns += 1
					break
			await _ride(8.0)
		_report("turning off on %s" % spec[0], turns)


func _hairpins() -> void:
	_start("col_loop_rev", 7900.0, {riders = 12})
	await _ride(30.0)
	_report("down the hairpins", 0)


## One other person close to a player who turns round.
func _somebody_in_the_way() -> void:
	for spec: Array in [
			["the partner beside", "partner", 0.0, 1.6, 0.0],
			["the partner a wheel ahead", "partner", 2.4, 1.6, 0.0],
			["the partner a wheel behind", "partner", -2.4, 1.6, 0.0],
			["a cyclist who is passing", "cyclist", -5.0, 0.55, 2.5],
			["a cyclist coming", "cyclist", 26.0, 1.6, -8.0],
			["a car behind", "suv", -22.0, 1.75, 6.0],
			["a car coming", "suv", 48.0, 1.75, -14.0],
			["a motorbike coming", "sportbike", 60.0, 1.6, -22.0]]:
		_start("meadow_loop", 3000.0, {riders = 1 if spec[1] == "cyclist" else 0, partner = 2.6 if spec[1] == "partner" else 0.0, vehicles = "off"})
		game.physics.speed = 8.0
		await _ride(1.5)
		var beside: bool = spec[1] == "partner" and absf(spec[2]) < 1.0
		if spec[1] == "partner":
			_put_partner(spec[2], spec[3])
			if beside:             # the player is just passing them
				game._lane = Traffic.PASS_LANE
				game.traffic.player.out = true
		elif spec[1] == "cyclist":
			var x: Traffic.Npc = game.traffic.npcs[0]
			x.dir = 1.0 if spec[4] > 0.0 else -1.0
			x.d = game.distance + float(spec[2])
			x.prev_d = x.d
			x.wkg = 4.5
			x.lane = spec[3]
			x.physics.speed = game.physics.speed + spec[4] if spec[4] > 0.0 else -float(spec[4])
			x.me.out = spec[4] > 0.0
		else:
			var v: VehicleTraffic.Vehicle = game.vehicles.spawn_debug(spec[1], float(spec[2]) + game.distance - game.vehicles._player_d, signf(spec[4]))
			v.speed = game.physics.speed + spec[4] if spec[4] > 0.0 else -float(spec[4])
		_forget()
		var asked: bool = game._request_uturn()
		var waited := 0.0
		while waited < 14.0 and game.route.id != "meadow_loop_rev":
			await _ride(0.25)
			waited += 0.25
		await _ride(3.0)
		check("turning round with %s: nobody is ridden through" % spec[0], asked and _count([" in "]) == 0, _show([" in "]))
		check("turning round with %s: does not take for ever" % spec[0], game.route.id == "meadow_loop_rev" and waited < 13.0, "%.1f s" % waited)


## Turning off with the partner far behind. The new route comes to this junction from the
## other side: the same distance back along it is a place in front of the player.
func _partner_far_behind() -> void:
	_start("panorama", 3190.0, {partner = 2.6, riders = 0, vehicles = "off"})
	game.physics.speed = 7.0
	_put_partner(-127.0)
	var last: Vector3 = game.partner.avatar.global_position
	var leap := 0.0
	var where := ""
	for i in 440:
		await _ride(0.05)
		if game.navigator.has_choice() and game.navigator.selected_idx == 0 and game.route.id == "panorama":
			game._request_turn_switch(1)
		var at: Vector3 = game.partner.avatar.global_position
		var off: Vector3 = at - game.rider.global_position
		if at.distance_to(last) > leap and off.dot(-game.rider.global_basis.z) > 0.0:
			leap = at.distance_to(last)
			where = "%.0f m, to %.0f m in front of the player" % [leap, off.length()]
		last = at
	check("a partner far behind is not suddenly ahead after a turn", game.route.id != "panorama" and leap < 3.0, "%s on %s" % [where, game.route.id])


func _report(what: String, turns: int) -> void:
	check("%s: nobody pops up, vanishes or jumps" % what, _count(["appears", "vanishes", "jumps"]) == 0, _show(["appears", "vanishes", "jumps"]))
	check("%s: nobody is ridden through" % what, _count([" in "]) == 0, _show([" in "]))
	print("      %d turns" % turns)


## Another camera halfway through a U-turn stays with the rider and looks where they ride.
func _camera_on_the_way_round() -> void:
	_start("lake", 900.0, {riders = 0, vehicles = "off"})
	await _ride(3.0)
	game._request_uturn()
	for i in 100:
		if game.navigator.is_maneuvering():
			break
		await _ride(0.1)
	await _ride(2.0)
	var at: Vector3 = game.rider.global_position
	var ahead: Vector3 = -game.rider.global_basis.z
	var here: String = game.cam_name
	game.set_camera("wide")
	var off := rad_to_deg(Vector2(ahead.x, ahead.z).angle_to(Vector2(game._cam_heading.x, game._cam_heading.z)))
	var moved: float = at.distance_to(game.rider.global_position)
	check("another camera halfway round looks where the rider rides", game.navigator.is_maneuvering() and absf(off) < 10.0 and moved < 0.5, "%.0f degrees and %.1f m off" % [off, moved])
	game.set_camera(here)
