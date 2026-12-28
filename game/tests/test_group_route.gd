# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks of the route in a group ride: who leads, how the others hear
## about a new route, riding along, changing the route on the way and leaving.
## Needs no server: the other riders are put in by hand.
##   godot --headless --path game -s res://tests/test_group_route.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	# Loaded here, not by name: the game uses the autoloads, which are not there
	# yet when this script is compiled.
	var flow := load("res://tests/group_route_flow.gd") as GDScript
	if flow == null or not flow.can_instantiate():
		check("the flow compiles", false)      # else a broken script would pass with nothing checked
	else:
		await flow.new().run(self, check)
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
