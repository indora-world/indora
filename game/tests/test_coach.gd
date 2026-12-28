# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless tests for the configurable coach, dramatic commentator, privacy
## filtering, settings UI, and optional AI connection (using a local fake HTTP
## server; never calls any real AI service).
##   godot --headless --path game -s res://tests/test_coach.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	# Loaded here, not by name: CoachCard / SettingsScreen / RideCoach use the
	# autoloads, which are not there yet when this SceneTree script is compiled.
	await (load("res://tests/coach_flow.gd") as GDScript).new().run(self, check)
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
