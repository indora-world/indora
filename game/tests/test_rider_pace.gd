# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks of the pace the computer riders start at.
##   godot --headless --path game -s res://tests/test_rider_pace.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_start_pace()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


## Riders are put on the course at the pace their power gives there: nobody shoots up a climb.
func _test_start_pace() -> void:
	var w := WorldGen.new(7, WorldStyle.VALLEY)
	w.generate()
	var r := Route.find(Route.all(w), "ridge_loop")
	var tr := Traffic.new()
	get_root().add_child(tr)
	tr.setup(r, 1, 700.0)
	var x: Traffic.Npc = tr.npcs[0]
	var climbs := 0
	var most := 0.0
	var least := INF
	for i in 400:
		tr._spawn(x, i % 2 == 0)
		var g := r.grade(x.d) * x.dir
		if g < 4.0:
			continue
		climbs += 1
		var share := x.physics.power_for_speed(x.physics.speed, g) / (x.wkg * x.physics.rider_mass)
		most = maxf(most, share)
		least = minf(least, share)
	check("start pace: riders on a climb start at what their power gives", climbs > 40 and most < 1.15 and least > 0.8,
		"%d riders, %.2f to %.2f of their power" % [climbs, least, most])
	var p := RidePhysics.new()
	check("start pace: the steady speed fits the power", absf(p.power_for_speed(p.steady_speed(200.0, 6.0), 6.0) - 200.0) < 1.0 and p.steady_speed(0.0, 3.0) < 0.01)
	tr.queue_free()
