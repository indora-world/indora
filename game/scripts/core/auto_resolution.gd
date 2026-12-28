# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name AutoResolution
extends Node
## Lowers the 3D resolution while the GPU can't keep up, and raises it again when
## there is room. Only runs with the Low preset (Quality.is_lean): that one has no
## temporal upscaling whose history a change of size would throw away. The HUD
## always stays sharp.

const STEPS := [1.0, 0.85, 0.72, 0.6]   # on top of the render scale in the settings
const SLOW_MS := 29.0                   # below ~35 fps: one step down
const FAST_MS := 18.0                   # one step up costs at most 1.45 times the pixels
const DOWN_S := 1.5
const UP_S := 8.0
const MIN_LINES := 430.0                # never fewer lines than this

var step := 0
var _base := 1.0
var _mean := 0.0
var _slow := 0.0
var _fast := 0.0
var _settle := 2.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


## Starts again from the render scale in the settings.
func reset(base: float, on: bool) -> void:
	_base = minf(base, 1.0)
	step = 0
	_settled()
	_settle = 2.0   # shaders and the reflection map are made anew
	set_process(on)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), on)


func _process(delta: float) -> void:
	if get_tree().paused:
		return
	var old := step
	_advance(RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()), minf(delta, 0.25))
	if step != old:
		use_step(get_viewport())


func use_step(vp: Viewport) -> void:
	vp.scaling_3d_scale = scale_at(step)
	Quality.calm_textures(vp)


func scale_at(s: int) -> float:
	return _base * float(STEPS[s])


## One frame that took the GPU `ms`.
func _advance(ms: float, delta: float) -> void:
	if _settle > 0.0:
		_settle -= delta
		return
	if ms <= 0.0:
		return   # this driver doesn't tell
	_mean = ms if _mean <= 0.0 else lerpf(_mean, ms, minf(1.0, delta * 4.0))
	_slow = _slow + delta if _mean > SLOW_MS else 0.0
	_fast = _fast + delta if _mean < FAST_MS else 0.0
	if _slow > DOWN_S and step < STEPS.size() - 1 and window_lines() * scale_at(step + 1) >= MIN_LINES:
		step += 1
		_settled()
	elif _fast > UP_S and step > 0:
		step -= 1
		_settled()


func window_lines() -> float:
	return float(get_window().size.y) if is_inside_tree() else 1080.0


func _settled() -> void:
	_settle = 0.5
	_mean = 0.0
	_slow = 0.0
	_fast = 0.0
