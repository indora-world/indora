# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Photographs figures and vehicles on a plain stage, to judge the models:
##   godot --path game -s res://tools/showroom.gd -- --out=<folder> --show=suv,hatch [--views=front,side] [--night=1]
## Needs a window (not --headless). What can be shown is listed in showroom_stage.gd.


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	# Loaded here: the models use the autoloads, which this script is compiled before.
	await (load("res://tools/showroom_stage.gd") as GDScript).new().run(self, args)
	quit()
