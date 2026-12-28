# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Laps, sections, the pace partner and the ghost when the rider changes to
## another route: rides the whole game through U-turns and junctions. Also what is
## announced on the way, records and secrets, and what stays of a ride afterwards.
##   godot --headless --path game -s res://tests/test_route_progress.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

const DT := 1.0 / 60.0

var failures := 0
var game: Node


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.set("given_args", PackedStringArray(["--style=valley", "--route=lake", "--traffic=0", "--vehicles=off", "--walkers=0", "--quality=0", "--laps=2"]))
	root.add_child(game)
	await process_frame
	game.set_process(false)          # from here on this test turns the pedals
	game.set_physics_process(false)
	_test_laps_belong_to_the_route()
	_test_turn_at_the_line()
	_test_part_of_a_lap()
	_test_finish_celebration()
	_test_sections()
	_test_partner_turns_too()
	_test_ghost_of_the_route()
	_test_announcements()
	_test_what_stays()
	game.queue_free()
	await process_frame
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


# --- Riding ---------------------------------------------------------------------------

func _start(more := {}) -> void:
	var o: Dictionary = game.ride_options.duplicate()
	o.merge({route = "lake", laps = 2, partner = 0.0, ghost = false, bike = "road"}, true)
	o.merge(more, true)
	game.ride_options.merge(o, true)
	game._begin_ride(game.ride_options, null, 0)
	game._waiting = false
	for p: CPUParticles3D in game.finish._burst:
		p.emitting = false


func _ride(seconds: float, speed := 8.0) -> void:
	for i in roundi(seconds / DT):
		game.physics.speed = speed
		game._physics_frame(DT)


func _skip_to(lap_d: float) -> void:
	game.distance = game.route.lap_index(game.distance) * game.route.length + lap_d
	game._prev_distance = game.distance
	_ride(0.05)


## Over the line, from 10 m before it.
func _finish_the_lap() -> void:
	_skip_to(game.route.length - 10.0)
	_ride(2.0)


func _turn_round() -> void:
	game._request_uturn()
	for i in 1200:
		_ride(DT)
		if not game.navigator.is_maneuvering():
			return


## Takes the way at the next junction that leads to `to`.
func _turn_off(to: String) -> bool:
	for i in 6000:
		_ride(DT)
		var n: RefCounted = game.navigator
		if n.has_choice():
			for k in n.active_options.size():
				if k > 0 and n.active_options[k].match_info.route.id == to:
					n.selected_idx = k
		if game.route.id == to:
			return true
	return false


# --- Checks ---------------------------------------------------------------------------

func _test_laps_belong_to_the_route() -> void:
	_start()
	_finish_the_lap()
	check("lap: one round of the lake", game.laps.size() == 1)
	_skip_to(280.0)
	check("lap: turned onto the ridge", _turn_off("ridge_loop"), game.route.id)
	check("lap: the ridge starts with none, and not at its line", game.laps.is_empty() and not game._lap_valid)
	_finish_the_lap()
	check("lap: the way there is not a lap", game.laps.is_empty())
	_finish_the_lap()
	check("lap: one lap of the ridge is not two", game.laps.size() == 1 and _lines().contains("2 / 2"), _lines())
	_finish_the_lap()
	check("lap: the second one is", game.laps.size() == 2)
	game.stats.add(20.0, 200.0, 0, 90.0)
	var n: int = game.history.rides.size()
	game.finish_ride(true)
	var e: Dictionary = game.history.rides.back() if game.history.rides.size() > n else {}
	check("lap: saved with the route they were ridden on", str(e.get("route")) == "ridge_loop" and (e.get("laps", []) as Array).size() == 2
		and (e.get("other_laps", {}) as Dictionary).keys() == ["lake"], str([e.get("route"), e.get("laps"), e.get("other_laps")]))
	check("lap: each route keeps its record", game.history.best("lap:lake") > 0.0 and game.history.best("lap:ridge_loop") > 0.0)
	check("lap: all of them count", game.history.total_laps() >= 3, str(game.history.total_laps()))

	_start()
	_finish_the_lap()
	_skip_to(1000.0)
	_turn_round()
	check("lap: the other way round is another route", game.route.id == "lake_rev" and game.laps.is_empty(), game.route.id)
	_turn_round()
	check("lap: back again, the first lap still counts", game.route.id == "lake" and game.laps.size() == 1)
	check("lap: the interrupted one does not", not game._lap_valid)
	_finish_the_lap()
	check("lap: nor at the line", game.laps.size() == 1)
	_finish_the_lap()
	check("lap: the next one does", game.laps.size() == 2)


	# These two share the line and the first 420 m.
	_start({route = "lake_rev"})
	_skip_to(300.0)
	game.ride_time += 40.0
	check("lap: turned off on the way both routes share", _turn_off("panorama_rev"), game.route.id)
	check("lap: it goes on, and so does its clock", game._lap_valid and game.ride_time - game._lap_start > 45.0)
	_finish_the_lap()
	check("lap: and counts at the line", game.laps.size() == 1 and game.laps[0] > 45.0, str(game.laps))


func _lines() -> String:
	return str(game.route_head().lap)


func _test_turn_at_the_line() -> void:
	for turns: int in [1, 2]:
		_start({laps = 1})
		for i in turns:
			_turn_round()
		var id: String = game.route.id
		check("line: %d turn(s) at the start" % turns, id == ("lake_rev" if turns == 1 else "lake"), id)
		var t0: float = game.ride_time
		_finish_the_lap()
		check("line: a whole round counts after %d turn(s)" % turns, game.laps.size() == 1 and game.laps[0] <= game.ride_time - t0 + 1.0, str(game.laps))


func _test_part_of_a_lap() -> void:
	_start()
	_ride(6.0)
	_turn_round()
	var goes_on: float = game.route.length - game.route.lap_pos(game.distance)
	check("part: turned round after a few metres", goes_on < 80.0, "%.0f m to the line" % goes_on)
	_ride(goes_on / 8.0 + 1.0)
	check("part: back over the line without a lap", game.route.lap_index(game.distance) == 1 and game.laps.is_empty())
	check("part: no confetti for it", not game.finish._burst.any(func(p: CPUParticles3D) -> bool: return p.emitting))
	check("part: no recording of the way not ridden", game._ghost_rec.size() < 5, str(game._ghost_rec.size()))
	_finish_the_lap()
	check("part: the whole round after it counts", game.laps.size() == 1)
	check("part: with confetti", game.finish._burst.any(func(p: CPUParticles3D) -> bool: return p.emitting))


func _test_finish_celebration() -> void:
	# Intermediate lap: tape hidden at start, raised on approach, snaps on crossing.
	_start({laps = 2})
	game.finish.set_quality(3)
	check("finish: tape hidden at start of ride",
		game.finish._tape_nodes.all(func(n: MeshInstance3D) -> bool: return not n.visible))
	game.distance = game.route.length - 40.0
	game._track_progress(0.05)
	check("finish: tape shown when approaching on a counted lap",
		game.finish._tape_nodes.all(func(n: MeshInstance3D) -> bool: return n.visible))
	# A non-counted lap stays without tape on approach.
	game._lap_valid = false
	game._track_progress(0.05)
	check("finish: tape hidden on approach when lap does not count",
		game.finish._tape_nodes.all(func(n: MeshInstance3D) -> bool: return not n.visible))
	game._lap_valid = true
	_finish_the_lap()
	check("finish: lap triggers ribbons and fountains",
		game.finish._ribbons.any(func(p: CPUParticles3D) -> bool: return p.emitting)
		and game.finish._fountains.any(func(p: CPUParticles3D) -> bool: return p.emitting))
	check("finish: lap schedules aerial fireworks", not game.finish._scheduled.is_empty())
	check("finish: lap triggers rider fistpump", game.rider._event == "fistpump", game.rider._event)
	# Final target lap: full two-armed victory salute + larger scheduled spectacle.
	_start({laps = 1})
	game.finish.set_quality(3)
	_finish_the_lap()
	check("finish: final lap triggers rider victory salute", game.rider._event == "celebrate", game.rider._event)
	check("finish: final lap schedules extra waves", game.finish._scheduled.size() >= 8, str(game.finish._scheduled.size()))
	# Advance through scheduled waves and verify aerial fireworks fire and tape stays hidden after celebration.
	for i in 120:
		game.finish._process(0.06)
	check("finish: fireworks fired and celebration finished cleanly",
		game.finish._scheduled.is_empty() and not game.finish._cheer_active
		and game.finish._tape_nodes.all(func(n: MeshInstance3D) -> bool: return not n.visible))
	# Low quality disables dynamic celebration lights and trims particle counts.
	game.finish.set_quality(0)
	_start({laps = 1})
	_finish_the_lap()
	check("finish: low quality keeps dynamic lights off", not game.finish._arch_light.visible and not game.finish._fw_light.visible)


func _test_sections() -> void:
	_start()
	var sprint: Dictionary = {}
	for r: RefCounted in game.routes:
		if r.id == "lake_rev":
			for sg: Dictionary in r.segments:
				if sg.kind == "sprint":
					sprint = sg
	# Turning round right where the section begins, a few millimetres past its start.
	var there: RefCounted = game.routes[0]
	for r: RefCounted in game.routes:
		if r.id == "lake_rev":
			var at: Dictionary = r.road_at(float(sprint.a) + 0.002)
			there = r
			_skip_to(game.route.find_road_pos(at.road, at.s, -at.sign))
			game.distance = game.route.find_road_pos(at.road, at.s, -at.sign)
	_turn_round()
	var over: float = game.route.lap_pos(game.distance) - float(sprint.a)
	check("section: turned round on its start", game.route == there and absf(over) < 0.05, "%.4f m" % over)
	_ride(1.0)
	check("section: runs from there", str(game._seg_active.get("id", "")) == "lake_rev:sprint", str(game._seg_active.get("id", "")))
	_ride((float(sprint.b) - float(sprint.a)) / 8.0 + 1.0)
	check("section: and gets a time", game._seg_times.has("lake_rev:sprint"), str(game._seg_times))
	_skip_to(float(sprint.a) + 100.0)
	check("section: not from the middle", game._seg_active.is_empty())

	# Some routes begin with a section.
	_start()
	var first := {id = "test:start", kind = "sprint", name_key = "SEG_SPRINT", a = 0.0, b = 40.0, grade = 0.0, rise = 0.0}
	game.route.segments.push_front(first)
	_start()
	_ride(6.0)
	check("section: one that begins at the line, from the start", game._seg_times.has("test:start"), str(game._seg_times))
	game._seg_times.clear()
	_finish_the_lap()
	_ride(6.0)
	check("section: and in the next lap", game._seg_times.has("test:start"), str(game._seg_times))
	game.route.segments.erase(first)


func _test_partner_turns_too() -> void:
	for ahead: float in [6.0, -10.0]:
		_partner_ride(ahead, "lake_rev", func() -> void: _step_drawn(1), 200.0)
	for ahead: float in [6.0, 20.0, 60.0, -10.0]:
		_partner_ride(ahead, "ridge_loop", Callable(), 370.0)


var _jump := 0.0
var _far := 0.0
var _spin := 0.0


func _partner_ride(ahead: float, to: String, uturn: Callable, from: float) -> void:
	_start({partner = 3.0})
	_skip_to(from)
	var pa: Node3D = game.partner
	pa.distance = game.distance + ahead
	pa.prev_distance = pa.distance
	pa.physics.speed = 8.0
	_jump = 0.0
	_far = 0.0
	_spin = 0.0
	_step_drawn(30)
	_jump = 0.0
	_spin = 0.0
	if uturn.is_valid():
		game._request_uturn()
	for i in 1500:
		if not game.navigator.is_maneuvering():
			pa.physics.speed = 8.0
		_step_drawn(1)
		var n: RefCounted = game.navigator
		if not uturn.is_valid() and n.has_choice():
			for k in n.active_options.size():
				if k > 0 and n.active_options[k].match_info.route.id == to:
					n.selected_idx = k
		if game.route.id == to:
			break
	_step_drawn(200)
	for i in 15:          # one who missed the turn comes after the player when out of sight
		if pa.route != game.route:
			_ride(1.0)
			_step_drawn(1)
	var what := "%s with the partner %.0f m ahead" % [to, ahead]
	check("partner: " + what, game.route.id == to and pa.route == game.route, game.route.id)
	check("partner: stays near", _far < absf(ahead) + 50.0, "%.1f m" % _far)
	check("partner: does not jump in sight", _jump < 0.45, "%.2f m in a frame" % _jump)
	check("partner: turns like a rider", _spin < 0.1, "%.2f rad in a frame" % _spin)
	check("partner: the gap is told right", absf(absf(game._partner_gap()) - pa.avatar.global_position.distance_to(game.rider.global_position)) < 6.0,
		"%.1f m, %.1f m apart" % [game._partner_gap(), pa.avatar.global_position.distance_to(game.rider.global_position)])


func _step_drawn(frames: int) -> void:
	var av: Node3D = game.partner.avatar
	for i in frames:
		var was := av.global_transform
		_ride(DT, clampf(game.partner.physics.speed, 4.0, 9.0))
		game._process_frame(DT)
		if game.camera.is_position_in_frustum(was.origin) or game.camera.is_position_in_frustum(av.global_position):
			_jump = maxf(_jump, was.origin.distance_to(av.global_position))
			_spin = maxf(_spin, was.basis.z.angle_to(av.global_basis.z))
		_far = maxf(_far, av.global_position.distance_to(game.rider.global_position))


func _test_ghost_of_the_route() -> void:
	_start({ghost = true})
	game._ghost_laps = {"lake": _recording(5440.0, 9.0), "lake_rev": _recording(5440.0, 7.0), "ridge_loop": PackedFloat32Array()}
	game._call_ghost()
	check("ghost: rides the lake", game.ghost != null and is_equal_approx(game.ghost.lap_time, 5440.0 / 9.0))
	_skip_to(500.0)
	_turn_round()
	check("ghost: the other way round has its own", game.ghost != null and is_equal_approx(game.ghost.lap_time, 5440.0 / 7.0) and is_equal_approx(game._ghost_best, 5440.0 / 7.0))
	_turn_round()
	_skip_to(280.0)
	check("ghost: none on a route never ridden", _turn_off("ridge_loop") and game.ghost == null and game._ghost_best == 0.0)
	_start({ghost = false})
	game._ghost_laps = {"lake": _recording(5440.0, 60.0)}
	game._call_ghost()
	_skip_to(1000.0)
	game.ride_time += 300.0
	_finish_the_lap()
	check("ghost: switched off, a slow lap does not replace the best", game.laps.size() == 1 and game._ghost_laps.lake[-1] < 100.0, str(game.laps))


func _recording(length: float, speed: float) -> PackedFloat32Array:
	var t := PackedFloat32Array()
	for k in int(length / GhostRider.STEP) + 1:
		t.append(k * GhostRider.STEP / speed)
	return t


func _test_announcements() -> void:
	_start()
	var hist: RideHistory = game.history
	hist.records = {p5 = {value = 200.0, date = 0.0}}
	hist.secrets = {}
	hist.achievements = {}
	for watts: float in [200.4, 200.6]:
		for i in 150:
			game.stats.add(0.1, watts, 0, 90.0)
		game._record_check = 0.0
		_ride(DT)
		check("record of 200 W, then %.1f W: %s" % [watts, "nothing" if watts < 200.5 else "a new record"], game._announced.has(5) == (watts > 200.5), str(game._announced))
	game._secret_found("ufo")
	var told: String = game.hud._banner_sub.text
	check("the first secret tells its achievement", told.contains(tr("ACH_SECRET_FIRST")), told)
	var out: Dictionary = game.finish_ride(true)
	check("... and the results list it", out.earned.achievements.has("secret_first"), str(out.earned.achievements))
	_start()
	check("... but not those of the next ride", not game.finish_ride(true).get("earned", {achievements = []}).achievements.has("secret_first"))


func _test_what_stays() -> void:
	const GHOST := "test_ghost"
	var folder := ProjectSettings.globalize_path("user://test_rides")
	var picture := func() -> Image: return Image.create(8, 8, false, Image.FORMAT_RGB8)
	DirAccess.make_dir_recursive_absolute(GhostRider.DIR)
	var forget := func() -> void:
		for f: String in DirAccess.get_files_at(GhostRider.DIR):
			if f.begins_with(GHOST):
				DirAccess.remove_absolute(GhostRider.DIR + f)
	var documents: String = game.rides_dir
	game.rides_dir = folder
	forget.call()
	for save: bool in [false, true]:
		_start()
		var lake: Route = game.route
		_ride(12.0)
		lake.id = GHOST              # not the ghost of whoever runs this
		game.test_mode = false       # tests save nothing: only for this lap
		_finish_the_lap()
		game.screenshots.clear()
		game.screenshots.capture_manual(5.0, picture)
		game.screenshots.maybe_capture_auto(11.0, 200.0, picture)
		var out: Dictionary = game.finish_ride(save)
		game.test_mode = true
		lake.id = "lake"
		var files := Array(DirAccess.get_files_at(folder))
		var pictures := files.filter(func(f: String) -> bool: return f.ends_with(".png")).size()
		var what := "a saved ride" if save else "a discarded ride"
		check("%s: %s" % [what, "both pictures and the file" if save else "the picture taken by hand"],
				pictures == (2 if save else 1) and files.size() - pictures == int(save) and out.screenshots.size() == pictures, str(files))
		check("%s: %s" % [what, "its best lap is the ghost" if save else "the ghost stays as it was"], GhostRider.load_for(GHOST).is_empty() != save)
		for f: String in files:
			DirAccess.remove_absolute(folder.path_join(f))
	game.rides_dir = documents
	DirAccess.remove_absolute(folder)
	forget.call()
