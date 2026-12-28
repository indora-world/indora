# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Sprint, effort, wheel-spray, trail-dust and volcano ember visual effects:
## checks activation thresholds, quality scaling, water-route suppression and reset,
## and that sparks, confetti and spray draw nothing before they first run.
##   godot --headless --path game -s res://tests/test_ride_effects.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


## Emitters below a node whose graphics memory still holds what was found in it.
func _left_as_found(top: Node) -> PackedStringArray:
	var out := PackedStringArray()
	for p: CPUParticles3D in top.find_children("*", "CPUParticles3D", true, false):
		var data := RenderingServer.multimesh_get_buffer(p.get_base())
		if data.size() != p.amount * Emitters.STRIDE or data.count(0.0) != data.size():
			out.append("%d particles: %d values" % [p.amount, data.size()])
	return out


## Scripts that set the number of particles past Emitters.set_amount.
func _amounts_set_directly(dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	for sub in DirAccess.get_directories_at(dir):
		out.append_array(_amounts_set_directly(dir.path_join(sub)))
	for file in DirAccess.get_files_at(dir):
		if file.ends_with(".gd") and file != "emitters.gd":
			var text := FileAccess.get_file_as_string(dir.path_join(file))
			if text.contains("CPUParticles3D.new()") and text.contains(".amount = "):
				out.append(file)
	return out


## The engine draws an emitter that has not run yet with whatever lies in the graphics
## memory it was given: after a change of map that covered half the picture.
func _nothing_before_the_first_run() -> void:
	var fx := RideEffects.new()
	root.add_child(fx)
	for q in 4:
		fx.set_quality(q)
		var left := _left_as_found(fx)
		check("idle: ride effects draw nothing, quality %d" % q, left.is_empty(), str(left))
	fx.queue_free()
	var line: Node3D = (load("res://scripts/world/finish_line.gd") as GDScript).new()
	root.add_child(line)
	line.call("_build_particles")
	var wake := BoatWake.new()
	root.add_child(wake)
	wake.setup(Vector2(2.0, 0.4))
	for n: Node in [line, wake]:
		var left := _left_as_found(n)
		check("idle: %s draws nothing" % (n.get_script() as Script).get_global_name(),
			left.is_empty() and not n.find_children("*", "CPUParticles3D", true, false).is_empty(), str(left))
		n.queue_free()
	var direct := _amounts_set_directly("res://scripts")
	check("idle: particles are counted out by Emitters.set_amount", direct.is_empty(), str(direct))


func _run() -> void:
	_nothing_before_the_first_run()
	var fx := RideEffects.new()
	root.add_child(fx)
	await process_frame
	fx.set_quality(3)

	# Calm dry cruise on paved road: every effect stays off.
	fx.update_effects(0.0, Vector3.ZERO, Vector3.FORWARD, 8.0, 180.0, 250.0,
		0.0, false, false, 0.0, 0.0, 0.41, 0.58, false, true)
	check("cruise: no wind streaks or FOV boost",
		not fx._wind_streaks.emitting and fx.speed_rush < 0.01 and fx.effort_rush < 0.01 and fx.fov_boost < 0.01)
	check("cruise: no wheel spray, trail dust or embers",
		not fx._spray_mist.emitting and not fx._spray_drops.emitting and not fx._trail_dust.emitting and not fx._embers.emitting)
	check("cruise: screen overlay hidden when idle", not fx._overlay_rect.visible)

	# High-speed all-out sprint: wind streaks, FOV boost, and screen focus turn on.
	fx.update_effects(0.0, Vector3.ZERO, Vector3.FORWARD, 17.5, 520.0, 250.0,
		0.0, false, false, 0.0, 0.0, 0.41, 0.58, false, true)
	check("sprint: wind streaks emit", fx._wind_streaks.emitting)
	check("sprint: speed and effort rush active", fx.speed_rush > 0.5 and fx.effort_rush > 0.8,
		"speed=%.2f effort=%.2f" % [fx.speed_rush, fx.effort_rush])
	check("sprint: FOV boost rises smoothly", fx.fov_boost > 1.8 and fx.fov_boost <= RideEffects.MAX_FOV_BOOST,
		"%.2f deg" % fx.fov_boost)
	check("sprint: screen overlay active on Ultra", fx._overlay_rect.visible)

	# Low quality keeps 3D wind streaks active but disables the screen-space copy pass.
	fx.set_quality(0)
	fx.update_effects(0.0, Vector3.ZERO, Vector3.FORWARD, 17.5, 520.0, 250.0,
		0.0, false, false, 0.0, 0.0, 0.41, 0.58, false, true)
	check("low: wind streaks stay on with trimmed count", fx._wind_streaks.emitting and fx._wind_streaks.amount <= 45,
		str(fx._wind_streaks.amount))
	check("low: screen-space overlay stays disabled", not fx._overlay_rect.visible)

	# Wet road spray rooster tail on Ultra.
	fx.set_quality(3)
	fx.update_effects(0.0, Vector3.ZERO, Vector3.FORWARD, 12.0, 260.0, 250.0,
		0.95, false, false, 0.0, 0.0, 0.41, 0.58, false, true)
	check("rain: rear mist, droplets and front spray emit",
		fx._spray_mist.emitting and fx._spray_drops.emitting and fx._front_spray.emitting and fx.spray_level > 0.7)
	check("rain: dry trail dust stays off on asphalt", not fx._trail_dust.emitting)

	# Dirt trail dust plume and gravel kick-up.
	fx.update_effects(0.0, Vector3.ZERO, Vector3.FORWARD, 9.5, 340.0, 250.0,
		0.0, true, false, 0.0, 0.12, 0.44, 0.68, false, true)
	check("trail: dust plume and gravel flecks emit",
		fx._trail_dust.emitting and fx._trail_gravel.emitting and fx.dust_level > 0.5,
		"dust=%.2f" % fx.dust_level)
	check("trail: wet road spray stays off when dry", not fx._spray_mist.emitting)

	# Volcano: floating embers, and nothing that bends the picture.
	fx.update_effects(0.0, Vector3(0.0, 280.0, 0.0), Vector3.FORWARD, 5.0, 150.0, 250.0,
		0.0, false, true, 0.9, 0.0, 0.41, 0.58, false, true)
	check("volcano: embers emit, the picture stays as it is",
		fx._embers.emitting and fx.heat_level > 0.8 and not fx._overlay_rect.visible,
		"heat=%.2f" % fx.heat_level)

	# Water routes suppress all bicycle/road effects.
	fx.update_effects(0.0, Vector3.ZERO, Vector3.FORWARD, 18.0, 500.0, 250.0,
		1.0, true, true, 1.0, 0.2, 0.41, 0.58, true, true)
	check("water: all bicycle sprint/spray/dust/heat effects suppressed",
		not fx._wind_streaks.emitting and not fx._spray_mist.emitting and not fx._trail_dust.emitting
		and not fx._embers.emitting and not fx._overlay_rect.visible and fx.fov_boost < 0.01)

	# Freezing pauses all emitters and hides the screen overlay; unfreezing/reset restores speed_scale.
	fx.update_effects(0.0, Vector3.ZERO, Vector3.FORWARD, 17.5, 520.0, 250.0,
		0.95, false, false, 0.0, 0.0, 0.41, 0.58, false, true)
	fx.set_frozen(true)
	check("frozen: emitters paused and overlay hidden",
		fx._wind_streaks.speed_scale == 0.0 and fx._spray_mist.speed_scale == 0.0 and not fx._overlay_rect.visible)
	fx.set_frozen(false)
	check("unfrozen: emitters resume normal speed_scale",
		fx._wind_streaks.speed_scale == 1.0 and fx._spray_mist.speed_scale == 1.0)

	# Reset clears everything cleanly, including frozen state.
	fx.set_frozen(true)
	fx.reset()
	check("reset: all levels zeroed and emitters unfrozen",
		fx.speed_rush == 0.0 and fx.effort_rush == 0.0 and fx.fov_boost == 0.0
		and not fx._wind_streaks.emitting and fx._wind_streaks.speed_scale == 1.0)

	fx.queue_free()
	await process_frame
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)
