# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks of the ride display: values in their groups, readable over
## anything, nothing cut off or on top of another card, in English and German.
##   godot --headless --path game -s res://tests/test_ride_display.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	# Loaded here, not by name: the display uses the autoloads, which are not there
	# yet when this script is compiled.
	var flow := load("res://tests/ride_display_flow.gd") as GDScript
	if flow == null or not flow.can_instantiate():
		check("the flow compiles", false)      # else a broken script would pass with nothing checked
	else:
		await flow.new().run(self, check)
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
