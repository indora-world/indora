# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## A map build that is given up must leave nothing running: the game crashes if
## it quits while a task of the builder is still at work. And the far land gets its
## slopes from a picture with mipmaps, or it flickers.
##   godot --headless --path game -s res://tests/test_map_build.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var b := MapBuild.new(WorldStyle.VALLEY)
	b.start()
	# Give it up right after the step that sends the scatter off to a worker.
	while not b.is_done() and (b.builder == null or b.builder._scatter_task < 0):
		RenderingServer.force_sync()
		OS.delay_msec(1)
	check("map build: caught with the scatter under way", b.builder._scatter_task >= 0)
	b.dispose(true)
	check("map build: giving up waits for the scatter", b.builder._scatter_task < 0)
	_slopes()
	# And the ground gets them. (A second build: the first one had to stop before the ground.)
	b = MapBuild.new(WorldStyle.VALLEY)
	b.start()
	while not b.is_done() and (b.builder == null or b.builder.terrain_mat == null):
		RenderingServer.force_sync()
		OS.delay_msec(1)
	var mat := b.builder.terrain_mat
	check("far land: the ground has its slopes", mat != null and mat.get_shader_parameter("land_nrm") is Texture2D)
	b.dispose(true)
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


## A ramp that rises 1 m in 2 m towards +x and falls 1 m in 4 m towards +z.
func _slopes() -> void:
	const N := 65
	const STEP := 4.0
	var heights := PackedFloat32Array()
	for z in N:
		for x in N:
			heights.append(100.0 + x * STEP * 0.5 - z * STEP * 0.25)
	var img := WorldBuilder.land_normals(heights, N, STEP)
	var want := Vector3(-0.5, 1.0, 0.25).normalized()
	var worst := 0.0
	for p: Vector2i in [Vector2i(0, 0), Vector2i(30, 30), Vector2i(N - 1, 3), Vector2i(3, N - 1), Vector2i(N - 1, N - 1)]:
		var c := img.get_pixelv(p)
		worst = maxf(worst, (Vector3(c.r, c.b, 1.0 - c.g) * 2.0 - Vector3.ONE).angle_to(want))
	check("far land: slopes point the right way, up to the last row", worst < 0.02, "%.3f rad off" % worst)
	check("far land: a far pixel gets the mean slope (mipmaps)", img.has_mipmaps())
