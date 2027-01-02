# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name WorkoutPlayer
extends RefCounted
## Runs a Workout against live power/cadence: the target in watts, skip, bias,
## ERG auto-release when cadence collapses, compliance and the ramp test result.

signal step_changed(index: int)
signal finished(result: Dictionary)

const RELEASE_CADENCE := 50.0    # below this for RELEASE_TIME, ERG eases off
const RELEASE_TIME := 3.0
const RESUME_CADENCE := 70.0
const RAMP_DECIDES := 3          # first step of a ramp test that can end it with a result

var workout: Workout
var ftp := 200
var bias := 1.0                    # 0.5 .. 1.5 multiplier on all targets
var t := 0.0
var running := false
var done := false
var released := false              # ERG eased off because the rider stopped pedalling
var _low_cad := 0.0
var _index := -1
var _in_target := 0.0
var _counted := 0.0
var _window: PackedFloat32Array = []  # 1 s power samples (ramp test)
var _sum60 := 0.0
var _sec_t := 0.0
var _sec_p := 0.0
var _best60 := 0.0
var _ramp_fail := 0.0


func start(w: Workout, rider_ftp: int) -> void:
	clear()
	workout = w
	ftp = rider_ftp
	running = true


## No workout, and nothing left of the last one.
func clear() -> void:
	workout = null
	bias = 1.0
	t = 0.0
	running = false
	done = false
	released = false
	_low_cad = 0.0
	_index = -1
	_in_target = 0.0
	_counted = 0.0
	_window = []
	_sum60 = 0.0
	_sec_t = 0.0
	_sec_p = 0.0
	_best60 = 0.0
	_ramp_fail = 0.0


## What a ride journal keeps of a running or finished workout.
const SAVED := ["t", "bias", "done", "_in_target", "_counted", "_sum60", "_sec_t", "_sec_p", "_best60", "_ramp_fail"]


func snapshot() -> Dictionary:
	var out := {id = workout.id, minutes = workout.minutes, ftp = ftp, window = Array(_window)}
	for k: String in SAVED:
		out[k] = get(k)
	return out


## Puts back a snapshot, after start() with the same workout.
func restore(data: Dictionary) -> void:
	for k: String in SAVED:
		if data.has(k):
			set(k, data[k])
	_window = PackedFloat32Array(data.get("window", []))
	running = not done


func state() -> Dictionary:
	return workout.state_at(t) if workout else {done = true}


## Target power in watts right now (0 for free-ride steps or when finished).
func target_watts() -> int:
	var s := state()
	if s.done or s.free:
		return 0
	var w := float(ftp) * float(s.frac) * bias
	if released:
		w *= 0.5
	return roundi(w)


func target_for(frac: float) -> int:
	return roundi(float(ftp) * frac * bias)


## Advance by dt seconds (1 Hz is enough; called every physics frame).
func update(dt: float, power: float, cadence: float) -> void:
	if not running or done:
		return
	t += dt
	var s := state()
	if s.done:
		_finish()
		return
	if int(s.index) != _index:
		_index = int(s.index)
		step_changed.emit(_index)
	# ERG auto-release: stop forcing watts into legs that have stopped. Not in the
	# ramp test, where collapsing cadence is the end of the test.
	if workout.is_ramp_test:
		pass
	elif cadence < RELEASE_CADENCE:
		_low_cad += dt
		if _low_cad > RELEASE_TIME:
			released = true
	else:
		_low_cad = 0.0
		if cadence >= RESUME_CADENCE:
			released = false
	# Compliance: share of target seconds within ±10 %.
	var tw := target_watts()
	if tw > 0 and not released:
		_counted += dt
		if absf(power - tw) <= tw * 0.1:
			_in_target += dt
	# Ramp test: best 60 s power; failure when cadence collapses past the warm-up.
	if workout.is_ramp_test:
		_sec_t += dt
		_sec_p += power * dt
		if _sec_t >= 0.9995:
			_window.append(_sec_p / _sec_t)
			_sum60 += _sec_p / _sec_t
			if _window.size() > 60:
				_sum60 -= _window[_window.size() - 61]
			if _window.size() >= 60:
				_best60 = maxf(_best60, _sum60 / 60.0)
			_sec_t = 0.0
			_sec_p = 0.0
		if int(s.index) >= RAMP_DECIDES and (cadence < 45.0 or power < tw * 0.6):
			_ramp_fail += dt
			if _ramp_fail > 5.0:
				_finish()
		else:
			_ramp_fail = 0.0


func skip() -> void:
	if not running or done:
		return
	var s := state()
	if workout.is_ramp_test and int(s.index) >= 1:
		_finish()    # skipping during the ramp ends the test
		return
	t += float(s.remaining) + 0.01


func stop() -> void:
	if running and not done:
		_finish()


func compliance() -> float:
	return _in_target / _counted if _counted > 0.0 else 1.0


## What a ramp test gives when it ends now: {best60, ftp}. Empty for other workouts
## and during the easy minutes, which everybody can hold.
func ramp_result() -> Dictionary:
	if workout == null or not workout.is_ramp_test or _best60 <= 0.0 or int(state().index) < RAMP_DECIDES:
		return {}
	return {best60 = roundi(_best60), ftp = roundi(_best60 * 0.75)}


func _finish() -> void:
	done = true
	running = false
	var result := {compliance = compliance(), time = t, workout = workout.name}
	result.merge(ramp_result())
	finished.emit(result)
