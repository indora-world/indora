# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Workouts in a ride: what the trainer is told, a pause, the ramp test's result,
## and that nothing of a workout is left in the next ride.
##   godot --headless --path game -s res://tests/test_workout_ride.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

const DT := 0.1


## Stands in for the radio and keeps the targets it is given.
class Radio extends Node:
	var connected := true
	var targets: Array[int] = []

	func set_target_power(watts: int) -> void:
		targets.append(watts)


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
	game.set("given_args", PackedStringArray(["--style=valley", "--route=lake", "--traffic=0", "--vehicles=off", "--walkers=0", "--quality=0"]))
	root.add_child(game)
	await process_frame
	game.set_process(false)          # from here on this test turns the pedals
	game.set_physics_process(false)
	game.trainer.erg_hold = true
	_test_free_ride_after_a_workout()
	_test_panel_of_a_stopped_workout()
	_test_ftp_of_one_ride()
	await _test_length_from_the_page()
	_test_erg_by_hand_and_a_pause()
	_test_commands_for_the_trainer()
	_test_asked_watts()
	_test_ramp_left_in_the_warm_up()
	_test_ramp_ended_with_the_ride()
	_test_ramp_with_the_simulator()
	game.queue_free()
	for p: AudioStreamPlayer in root.get_node("Sfx").get_children():
		p.stop()
	await create_timer(0.2).timeout
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


# --- Riding ---------------------------------------------------------------------------

func _workout(id: String) -> Workout:
	for w in Workout.library("en"):
		if w.id == id:
			return w
	return null


func _start(w: Workout = null, ftp := 0) -> void:
	game.ride_options.merge({route = "lake", laps = 0, partner = 0.0, ghost = false, bike = "road"}, true)
	game._begin_ride(game.ride_options, w, ftp)
	game._waiting = false


func _ride(seconds: float) -> void:
	for i in roundi(seconds / DT):
		game._physics_frame(DT)


## Rides on until the workout's step `index` has begun.
func _ride_to_step(index: int) -> void:
	while game.wplayer.running and int(game.wplayer.state().index) < index:
		_ride(1.0)


func _panel_seconds(seconds: float) -> float:
	var shown := 0.0
	for i in roundi(seconds / DT):
		game._process_frame(DT)
		shown += DT if game.hud.workout_panel.visible else 0.0
	return shown


# --- Tests ------------------------------------------------------------------------------

func _test_free_ride_after_a_workout() -> void:
	game.profile.ftp = 260
	_start(_workout("recovery_spin"), 260)
	_ride(20.0)
	check("a workout shows its panel", _panel_seconds(1.0) > 0.8)
	game.finish_ride(true)
	check("... and is saved with the ride", str(game.history.rides[-1].workout_id) == "recovery_spin")
	game.go_home()
	_start()
	_ride(20.0)
	check("the next ride without one shows no panel", _panel_seconds(1.0) == 0.0)
	game.finish_ride(true)
	var saved: Dictionary = game.history.rides[-1]
	check("... and is saved as a free ride", str(saved.get("workout_id", "")) == "" and str(saved.get("workout", "")) == "", str(saved.get("workout", "")))
	game.go_home()


func _test_panel_of_a_stopped_workout() -> void:
	_start(_workout("recovery_spin"), 260)
	_ride(5.0)
	game.stop_workout()
	check("a stopped workout's panel stays away", _panel_seconds(25.0) == 0.0)
	game.go_home()
	_start(_workout("recovery_spin"), 260)
	while game.wplayer.running:
		game.wplayer.skip()
		_ride(DT)
	var shown := _panel_seconds(25.0)
	check("a finished one says so for a while", shown > 15.0 and shown < 21.0, "%.1f s" % shown)
	game.go_home()


func _test_ftp_of_one_ride() -> void:
	game.profile.ftp = 260
	_start(_workout("recovery_spin"), 180)
	check("another FTP counts for the workout", game.wplayer.ftp == 180)
	check("... and the profile keeps its own", game.profile.ftp == 260, "%d W" % game.profile.ftp)
	game.go_home()


## The two sliders of the workout page: what they show is what is ridden.
func _test_length_from_the_page() -> void:
	game.menu.go("workouts")
	await process_frame
	var page: Node = game.menu.top()      # no class names of the menu here: they need the autoloads
	var i := 0
	while page._workouts[i].id != "sweet_spot_3x10":
		i += 1
	page._select(i)
	var sliders: Array = page._detail.find_children("*", "HSlider", true, false)
	check("page: a slider for the length and one for the FTP", sliders.size() == 2)
	(sliders[0] as HSlider).value = 72
	(sliders[1] as HSlider).value = 300
	var shown: String = page._steps.get_parsed_text().replace("\u00a0", " ")
	check("page: the steps in minutes and watts", shown.contains("4 × (10 min 270 W + 4 min 165 W)"), shown)
	check("page: the graph shows the same", absf(page._graph.workout.total_duration() - 72 * 60.0) < 1.0 and page._graph.ftp == 300)
	check("page: and so do the figures", (page._stats.get_child(0).get_child(0) as Label).text == "1:12:00" and (page._stats.get_child(3).get_child(0) as Label).text == "270 W")
	page._select(0)
	check("page: the ramp test has no length to choose", page._detail.find_children("*", "HSlider", true, false).size() == 1)
	page._select(i)
	check("page: a choice is kept while looking at others", absf(page._graph.workout.total_duration() - 72 * 60.0) < 1.0)
	page._go.pressed.emit()
	await process_frame
	var setup: Node = game.menu.top()
	check("page: on to the route with it", setup.workout != null and absf(setup.workout.total_duration() - 72 * 60.0) < 1.0 and setup.workout_ftp == 300)
	game.start_workout_now(setup.workout, setup.workout_ftp)
	var player: WorkoutPlayer = game.wplayer
	check("page: this is what is ridden", player.running and absf(player.workout.total_duration() - 72 * 60.0) < 1.0 and player.ftp == 300, str(player.workout.total_duration()))
	player.t = 30.0 * 60.0
	var target := player.target_watts()
	var saved: Dictionary = JSON.parse_string(JSON.stringify(player.snapshot()))
	var again: Workout = game._saved_workout(saved)
	check("page: an interrupted ride goes on with it", str(again.steps) == str(player.workout.steps) and again.name == player.workout.name)
	saved.erase("minutes")
	check("page: one saved before lengths could be chosen, too", absf(game._saved_workout(saved).total_duration() - 58 * 60.0) < 1.0 and target > 0)
	game.stop_workout()
	player.clear()


func _test_erg_by_hand_and_a_pause() -> void:
	_start()
	_ride(2.0)
	game.trainer.set_erg_target(170)
	game.trainer.set_erg(true)
	game.open_pause()
	check("the trainer is let go in a pause", game.trainer.mode == TrainerService.Mode.SIM)
	game.menu.back()
	check("ERG switched on by hand is on again after it", game.trainer.mode == TrainerService.Mode.ERG and game.trainer.erg_target == 170)
	game.go_home()


func _test_commands_for_the_trainer() -> void:
	for ftp: int in [100, 260]:      # at 100 W the workout stays below the 50 W a trainer is given at least
		_start(_workout("recovery_spin"), ftp)
		var radio := Radio.new()
		game.trainer._link = radio
		for i in 600:
			game._update_workout(DT)
		var changes := 0
		for i in range(1, radio.targets.size()):
			changes += int(radio.targets[i] != radio.targets[i - 1])
		check("a target is sent once, FTP %d W" % ftp, radio.targets.size() <= changes + 1, "%d commands, %d changes" % [radio.targets.size(), changes])
		game.trainer._link = null
		radio.free()
		game.go_home()
	var radio := Radio.new()
	_start()
	game.trainer.set_erg_target(300)
	game.trainer._link = radio
	game._start_workout(_workout("recovery_spin"), 200)
	check("a workout starts with its own target", radio.targets == [game.wplayer.target_watts()], str(radio.targets))
	game.trainer._link = null
	radio.free()
	game.go_home()


## The ride keeps what the workout asked for in each second, for the chart at the end.
func _test_asked_watts() -> void:
	_start()
	_ride(10.0)
	var w := _workout("sweet_spot_3x10")
	game._start_workout(w, 200)
	_ride(5.0)
	game.wplayer.skip()      # the warm-up
	_ride(5.0)
	var step := roundi(200.0 * float(w.steps[1].lo))
	var asked: PackedFloat32Array = game.stats.asked
	check("as many targets as seconds", asked.size() == game.stats.seconds(), "%d, %d" % [asked.size(), game.stats.seconds()])
	check("no target before the workout", asked[5] == 0.0, "%.0f W" % asked[5])
	check("the target after a skipped step", roundi(asked[18]) == step, "%.0f W, step %d W" % [asked[18], step])
	game.wplayer.bias = 0.8
	_ride(5.0)
	asked = game.stats.asked
	check("the target at a lower intensity", roundi(asked[23]) == roundi(step * 0.8), "%.0f W" % asked[23])
	game.go_home()


func _test_ramp_left_in_the_warm_up() -> void:
	game.profile.ftp = 250
	_start(_workout("ramp_test"), 250)
	_ride(90.0)
	game.go_home()
	check("a ramp test left in the warm-up keeps the FTP", game.profile.ftp == 250, "%d W" % game.profile.ftp)
	game.profile.ftp = 250
	_start(_workout("ramp_test"), 250)
	_ride_to_step(1)
	_ride(30.0)
	game.stop_workout()
	check("... and so does one stopped in the easy minutes", game.profile.ftp == 250, "%d W" % game.profile.ftp)
	game.go_home()


func _test_ramp_ended_with_the_ride() -> void:
	game.profile.ftp = 250
	game.history.achievements.erase("ramp_test")
	_start(_workout("ramp_test"), 250)
	_ride_to_step(8)
	var best: Dictionary = game.wplayer.ramp_result()
	game.open_summary()
	check("the page before saving knows the result", game.menu.top().details.extra.get("new_ftp", 0) == best.ftp and game.profile.ftp == 250, str(best))
	var out: Dictionary = game.finish_ride(true)
	check("a ramp test ended with the ride sets the FTP", game.profile.ftp == best.ftp, "%d W" % game.profile.ftp)
	check("... is saved as a ramp test", game.history.rides[-1].ramp and "ramp_test" in out.earned.achievements, str(out.earned.achievements))
	check("... and the results page tells it", out.get("ramp", {}).get("ftp", 0) == best.ftp)
	game.go_home()
	game.profile.ftp = 250
	_start(_workout("ramp_test"), 250)
	_ride_to_step(8)
	game.finish_ride(false)
	check("thrown away, it changes nothing", game.profile.ftp == 250, "%d W" % game.profile.ftp)


func _test_ramp_with_the_simulator() -> void:
	game.profile.ftp = 250
	_start(_workout("ramp_test"), 250)
	game.trainer.sim_manual = true      # switched on under Devices, not by this test
	_ride_to_step(8)
	game.stop_workout()
	check("the simulator's ramp test changes no FTP", game.profile.ftp == 250, "%d W" % game.profile.ftp)
	game.trainer.sim_manual = false
	game.go_home()
