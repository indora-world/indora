# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## The rider pedals as soon as there is power, also while the trainer has not sent a
## cadence yet, sends one far too low or never sends one (#166).
##   godot --headless --path game -s res://tests/test_pedalling.gd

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
	_estimate()
	await _ride()
	print("%d failure(s)" % failures)
	quit(mini(failures, 1))


## Lets `t` pedal for some seconds; returns the lowest and highest value and the largest step.
func _pedal(t: TrainerService, speed: float, seconds: float) -> Vector3:
	var lo := INF
	var hi := 0.0
	var step := 0.0
	for i in roundi(seconds / DT):
		var was := t.pedal_cadence
		var now := t.pedal(speed, DT)
		lo = minf(lo, now)
		hi = maxf(hi, now)
		step = maxf(step, absf(now - was))
	return Vector3(lo, hi, step)


func _estimate() -> void:
	var t := TrainerService.new()
	_pedal(t, 0.0, 1.0)
	check("no power: the legs rest", t.pedal_cadence == 0.0)
	t._on_power(8, 0.0)
	_pedal(t, 5.0, 1.0)
	check("a trainer's few idle watts: the legs rest", t.pedal_cadence == 0.0)

	t._on_power(180, 0.0)
	_pedal(t, 0.0, 2.0)
	var slow := t.pedal_cadence
	check("power without a cadence, standing: starts slowly", slow > 25.0 and slow < 50.0, "%.0f rpm" % slow)
	var r := _pedal(t, 8.0, 3.0)
	check("... and picks up with the speed", t.pedal_cadence > 70.0 and t.pedal_cadence < 95.0, "%.0f rpm" % t.pedal_cadence)
	check("the measured value stays as it is", t.cadence == 0.0)

	t._on_power(180, 3.0)      # the first reading after a stop spans the whole stop
	r = _pedal(t, 8.0, 1.0)
	check("3 rpm at 180 W is not believed", r.x > 60.0, "%.0f rpm" % r.x)
	t._on_power(180, 96.0)
	r = _pedal(t, 8.0, 2.0)
	check("a real cadence takes over", absf(t.pedal_cadence - 96.0) < 0.01, "%.1f rpm" % t.pedal_cadence)
	check("... without a jump", r.z < 1.1, "%.2f rpm a frame" % r.z)
	t._on_power(250, 45.0)
	_pedal(t, 2.0, 2.0)
	check("a slow cadence uphill is believed", absf(t.pedal_cadence - 45.0) < 0.01, "%.1f rpm" % t.pedal_cadence)

	t._on_power(180, 100.0)
	_pedal(t, 8.0, 90.0)
	t._on_power(180, 0.0)
	_pedal(t, 8.0, 3.0)
	check("the estimate learns what the rider likes", t.pedal_cadence > 95.0 and t.pedal_cadence <= 100.0, "%.0f rpm" % t.pedal_cadence)
	t._on_power(0, 0.0)
	_pedal(t, 8.0, DT)
	check("no power any more: coasting at once", t.pedal_cadence == 0.0)
	t._on_power(0, 70.0)
	_pedal(t, 8.0, 3.0)
	check("legs that turn without power are shown", absf(t.pedal_cadence - 70.0) < 0.01)

	t._on_power(0, 0.0)
	t._on_rowing(18.0, 10, 125, 180, 4)
	_pedal(t, 4.0, 3.0)
	check("a rowing machine's strokes are left alone", absf(t.pedal_cadence - 18.0) < 0.01, "%.1f" % t.pedal_cadence)
	t.free()


## A start in the real game with a trainer whose cadence comes late, or never.
func _ride() -> void:
	game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.set("given_args", PackedStringArray(["--sim", "--style=valley", "--route=lake", "--traffic=0", "--quality=0"]))
	root.add_child(game)
	game.set_process(false)
	game.set_physics_process(false)
	var trainer: TrainerService = game.trainer
	trainer.simulated = false
	for late: float in [3.0, INF]:
		var what := "cadence after %.0f s" % late if late < INF else "no cadence at all"
		trainer._on_power(0, 0.0)
		for i in 240:
			game.physics.speed = 0.0
			_frame()
		check("%s: stands still first" % what, game.rider.coasting() > 0.99)
		var from: float = game.distance
		var angle: float = game.rider.crank_angle
		var turned := 0.0
		var began := INF
		var stalled := 0.0
		var rolled := 0.0
		for i in 60 * 6:
			if i % 60 == 0:
				trainer._on_power(180, 85.0 if i * DT >= late else 0.0)
			_frame()
			var step := fposmod(game.rider.crank_angle - angle, TAU)
			angle = game.rider.crank_angle
			turned += step
			if turned > 0.3 and began == INF:
				began = i * DT
				rolled = game.distance - from
			elif began < INF and step < 0.01:
				stalled += DT
		check("%s: the legs start with the bike" % what, began < 0.5 and rolled < 0.3, "after %.2f s and %.2f m" % [began, rolled])
		check("%s: and keep turning" % what, stalled == 0.0 and turned > 4.0 * TAU, "%.1f turns in 6 s" % (turned / TAU))
	trainer._on_power(0, 0.0)
	for i in 60:
		_frame()
	check("coasts when the power is gone", game.rider.coasting() > 0.99 and game.physics.speed > 1.0)
	game.queue_free()
	await process_frame


func _frame() -> void:
	game._physics_frame(DT)
	game._process_frame(DT)
