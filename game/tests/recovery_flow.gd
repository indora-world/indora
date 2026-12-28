# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends RefCounted
## The part of test_recovery.gd that runs the game (loaded at run time, when the
## autoloads are there).

var tree: SceneTree
var check: Callable
var dir := OS.get_cache_dir().path_join("indora_test_recovery")
var journal := dir.path_join("journal.jsonl")


func run(scene_tree: SceneTree, checker: Callable) -> void:
	tree = scene_tree
	check = checker
	_clean()
	DirAccess.make_dir_recursive_absolute(dir)
	await _continue_and_save()
	await _save_as_it_is()
	await _turned()
	await _discard()
	await _damaged()
	await _no_place_for_the_file()
	_clean()


func _clean() -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))
	DirAccess.remove_absolute(dir)


func _fits() -> Array:
	return Array(DirAccess.get_files_at(dir)).filter(func(f: String) -> bool: return f.ends_with(".fit"))


## A new run of the game, or null if it is not safely in test mode.
func _start(rides := dir) -> Node:
	var args := PackedStringArray(["--menu=home", "--route=lake", "--power=250", "--journal=" + journal, "--ridesdir=" + rides])
	var game: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.set("given_args", args)
	if game.get("given_args") != args:
		check.call("test mode", false)      # never run a test with the real trainer and files
		tree.quit(1)
		return null
	tree.root.add_child(game)
	await tree.process_frame
	await tree.process_frame
	return game


func _ride(game: Node, seconds: float) -> void:
	for i in int(seconds / 0.1):
		game._physics_process(0.1)


## Ends the game in the middle of a ride: nothing is finished or closed.
func _crash(game: Node) -> void:
	game.queue_free()
	await tree.process_frame
	await tree.process_frame


## Rides for `seconds` and crashes; returns what was on the screen then.
func _interrupted(seconds: float, workout := false) -> Dictionary:
	var game := await _start()
	await game.start_ride(game.ride_options, game.workout_library()[0] if workout else null)
	_ride(game, seconds)
	var out := {distance = game.distance - game._start_distance, seconds = game.stats.seconds(),
		samples = game.recorder.sample_count(), climbed = game.climbed, work = game.stats.work_joules(),
		workout_t = game.wplayer.t, laps = game.laps.size()}
	await _crash(game)
	return out


func _button(node: Node, key: String) -> Button:
	if node is Button and (node as Button).text == TranslationServer.translate(key):
		return node as Button
	for c in node.get_children():
		var found := _button(c, key)
		if found != null:
			return found
	return null


func _continue(game: Node) -> void:
	_button(game.menu.top(), "RECOVER_CONTINUE").pressed.emit()
	var until := Time.get_ticks_msec() + 120000      # the map is built first
	while (not game.is_riding() or game.is_loading()) and Time.get_ticks_msec() < until:
		await tree.process_frame


## The route and the direction are those at the crash, not those at the start.
func _turned() -> void:
	_clean()
	DirAccess.make_dir_recursive_absolute(dir)
	var game := await _start()
	await game.start_ride(game.ride_options)
	_ride(game, 900.0)
	check.call("turned: a lap before it", game.route.id == "lake" and game.laps.size() == 1, str(game.laps))
	game._request_uturn()
	_ride(game, 60.0)
	check.call("turned: riding the other way", game.route.id == "lake_rev" and not game.navigator.is_maneuvering())
	var at: Vector3 = game.route.position(game.distance)
	var ridden: float = game.distance - game._start_distance
	await _crash(game)

	game = await _start()
	check.call("turned: offered", game.menu.top() is RecoveryScreen)
	await _continue(game)
	check.call("turned: still the other way after a crash", game.route.id == "lake_rev", game.route.id)
	check.call("turned: online riders are told the same", game.routes[game._route_index] == game.route)
	var off: float = game.route.position(game.distance).distance_to(at)
	check.call("turned: at the same place", off < 150.0, "%.0f m" % off)
	_ride(game, 1.0)
	var d: float = game.distance
	_ride(game, 11.0)
	check.call("turned: and on towards where they were", game.distance > d and game.route.position(game.distance).distance_to(at) < 150.0)
	check.call("turned: the ride counts on", absf(game.distance - game._start_distance - ridden) < 200.0)
	check.call("turned: the lap stays with its route", game.laps.is_empty() and (game._route_laps.lake as Array).size() == 1)
	check.call("turned: and is still the best of this ride", game._ghost_laps.has("lake"))

	game.change_route(RouteCatalog.find("shore"))
	_ride(game, 30.0)
	var track: Array = RideJournal.read(journal).track
	var breaks := track.filter(func(r: Array) -> bool: return r[9] == 1.0).size()
	check.call("route changed: the crash and the jump are breaks in the recording", breaks == 2, str(breaks))
	var last: Array = track[-1]
	var there: Vector3 = game.route.position(game.distance)
	check.call("route changed: the journal has the place for GPS", Vector2(last[7], last[8]).distance_to(Vector2(there.x, there.z)) < 150.0)
	await _crash(game)

	game = await _start()
	_button(game.menu.top(), "RECOVER_SAVE").pressed.emit()
	await tree.process_frame
	var e: Dictionary = game.history.rides[0] if game.history.rides.size() == 1 else {}
	check.call("route changed: saved under the last route", e.get("route") == "shore", str(e.get("route")))
	check.call("route changed: with the lap of the first", e.get("laps") == [] and (e.get("other_laps", {}) as Dictionary).get("lake", []).size() == 1, str(e.get("other_laps")))
	check.call("route changed: and a FIT file", _fits().size() == 1)
	if _fits().size() == 1:      # for a look with a FIT reader: KEEP_FIT=<file>
		var keep := OS.get_environment("KEEP_FIT")
		if keep != "":
			DirAccess.copy_absolute(dir.path_join(_fits()[0]), keep)
	await _crash(game)


func _continue_and_save() -> void:
	var before := await _interrupted(605.0, true)
	check.call("journal: a crashed ride leaves a file", FileAccess.file_exists(journal))
	# The crash cut a line in half.
	var f := FileAccess.open(journal, FileAccess.READ_WRITE)
	f.seek_end()
	f.store_string('{"stats":[[250,0,')
	f.close()

	var game := await _start()
	var screen := game.menu.top() as RecoveryScreen
	check.call("start: the ride is offered", screen != null)
	if screen == null:
		await _crash(game)
		return
	check.call("start: Esc does not close it", not screen.can_go_back())
	await _continue(game)
	check.call("continue: riding again", game.is_riding() and game.route.id == "lake")
	var lost: int = before.seconds - game.stats.seconds()
	check.call("continue: at most the last 10 s are missing", lost >= 0 and lost <= 10, "%d s" % lost)
	check.call("continue: the recording is back", before.samples - game.recorder.sample_count() <= 10, str(game.recorder.sample_count()))
	var metres: float = game.distance - game._start_distance
	check.call("continue: at the same place on the road", metres <= before.distance + 1.0 and before.distance - metres < 200.0, "%.0f of %.0f m" % [metres, before.distance])
	check.call("continue: work and laps", game.stats.work_joules() <= before.work + 1.0 and game.stats.work_joules() > before.work * 0.95 and game.laps.size() == before.laps)
	check.call("continue: the workout goes on", game.wplayer.running and game.wplayer.t >= before.workout_t - 10.5 and game.wplayer.t <= before.workout_t + 1.0, "%.0f of %.0f s" % [game.wplayer.t, before.workout_t])
	var at_continue: int = game.stats.seconds()
	_ride(game, 60.0)
	check.call("continue: it counts on", game.stats.seconds() >= at_continue + 58)
	var again := RideJournal.read(journal)
	check.call("continue: and the file is whole again", not again.is_empty() and (again.stats as Array).size() >= at_continue + 50)
	var res: Dictionary = game.finish_ride(true)
	check.call("save: a FIT file", str(res.get("fit_error", "?")) == "" and FileAccess.file_exists(str(res.get("fit_path", ""))))
	check.call("save: one ride in the history", game.history.rides.size() == 1)
	check.call("save: the journal is gone", not FileAccess.file_exists(journal))
	await _crash(game)


func _save_as_it_is() -> void:
	_clean()
	DirAccess.make_dir_recursive_absolute(dir)
	var before := await _interrupted(125.0)
	var game := await _start()
	var screen := game.menu.top() as RecoveryScreen
	check.call("save as it is: offered", screen != null)
	if screen == null:
		await _crash(game)
		return
	# Starting another ride first must not overwrite it.
	screen.close()
	await game.start_ride(game.ride_options)
	check.call("save as it is: a new ride asks first", not game.is_riding() and game.menu.top() is RecoveryScreen)
	_button(game.menu.top(), "RECOVER_SAVE").pressed.emit()
	await tree.process_frame
	check.call("save as it is: the results", game.menu.top() is ResultsScreen)
	check.call("save as it is: in the history", game.history.rides.size() == 1 and before.seconds - int(game.history.rides[0].seconds) <= 10)
	var files := _fits()
	check.call("save as it is: a FIT file", files.size() == 1, str(files))
	if files.size() == 1:
		var bytes := FileAccess.get_file_as_bytes(dir.path_join(files[0]))
		check.call("save as it is: with a FIT header and records", bytes.slice(8, 12).get_string_from_ascii() == ".FIT" and bytes.size() > 100 * 15, str(bytes.size()))
	check.call("save as it is: the journal is gone", not FileAccess.file_exists(journal))
	await _crash(game)


func _discard() -> void:
	_clean()
	DirAccess.make_dir_recursive_absolute(dir)
	await _interrupted(65.0)
	var game := await _start()
	var button := _button(game.menu.top(), "RECOVER_DISCARD")
	button.pressed.emit()
	check.call("discard: asks twice", FileAccess.file_exists(journal))
	button.pressed.emit()
	await tree.process_frame
	check.call("discard: gone, nothing saved", not FileAccess.file_exists(journal) and game.menu.top() is HomeScreen and game.history.rides.is_empty() and _fits().is_empty())
	# Leaving a ride on purpose leaves nothing to recover.
	await game.start_ride(game.ride_options)
	_ride(game, 30.0)
	check.call("discard: a ride is being written", FileAccess.file_exists(journal))
	game.finish_ride(false)
	check.call("discard: quitting without saving removes it", not FileAccess.file_exists(journal))
	await _crash(game)


func _damaged() -> void:
	var header := '{"v":1,"route":"lake"}\n'
	for text: String in ["", "\u0001\u0002 not json", "[1,2]\n", '{"v":1}\n', header + '{"stats":5}\n',
			header + '{"stats":[["a",1,2,0]],"track":[],"ghost":[],"ghost_laps":{},"state":{}}\n']:
		var f := FileAccess.open(journal, FileAccess.WRITE)
		f.store_string(text)
		f.close()
		var game := await _start()
		check.call("damaged: the game starts, nothing offered", game.menu.top() is HomeScreen, text.left(30).c_escape())
		await _crash(game)


## The FIT file cannot be written, however often it is tried: the ride counts once.
func _no_place_for_the_file() -> void:
	_clean()
	DirAccess.make_dir_recursive_absolute(dir)
	await _interrupted(65.0)
	var blocked := dir.path_join("blocked")
	FileAccess.open(blocked, FileAccess.WRITE).store_string("a file, not a folder")
	var added := []
	for i in 3:
		var game := await _start(blocked.path_join("Rides"))
		check.call("no FIT file: offered again, start %d" % (i + 1), game.menu.top() is RecoveryScreen)
		if game.menu.top() is RecoveryScreen:
			_button(game.menu.top(), "RECOVER_SAVE").pressed.emit()
		await tree.process_frame
		added.append(game.history.rides.size())
		await _crash(game)
	check.call("no FIT file: in the history once", added == [1, 0, 0], str(added))
