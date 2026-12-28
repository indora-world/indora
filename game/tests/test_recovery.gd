# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for crash-safe rides (RideJournal): a simulated ride is
## dropped without being finished, then ridden on, saved or discarded by a new
## run of the game:
##   godot --headless --path game -s res://tests/test_recovery.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	await (load("res://tests/recovery_flow.gd") as GDScript).new().run(self, check)
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
