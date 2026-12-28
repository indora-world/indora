# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name FanControl
extends RefCounted
## Pure Wahoo KICKR HEADWIND control model: direct/fixed power, virtual speed,
## and heart-rate curves with configurable step increments, EMA smoothing,
## Schmitt-trigger hysteresis, and BLE write throttling.

const MODE_FIXED := "fixed"
const MODE_SPEED := "speed"
const MODE_HR := "heart_rate"
const MODES: Array[String] = [MODE_FIXED, MODE_SPEED, MODE_HR]

const POWER_STEPS: Array[int] = [1, 5, 10, 20, 25]

const SPEED_MIN_LO := 0.0
const SPEED_MIN_HI := 40.0
const SPEED_MAX_LO := 15.0
const SPEED_MAX_HI := 80.0
const SPEED_MIN_SPAN := 5.0

const HR_MIN_LO := 60
const HR_MIN_HI := 160
const HR_MAX_LO := 100
const HR_MAX_HI := 220
const HR_MIN_SPAN := 10

const MIN_FAN_MAX := 50

const SPEED_TAU := 1.5
const HR_TAU := 3.0
const HYSTERESIS := 0.65
const SEND_INTERVAL := 0.5

const HW_MODE_OFF := 0x01
const HW_MODE_HR := 0x02
const HW_MODE_SPEED := 0x03
const HW_MODE_MANUAL := 0x04

var config: Dictionary = default_config()
var target_pct := 0
var reported_pct := -1
var reported_hw_mode := -1
var external_override := false

var _speed_smooth_kmh := 0.0
var _hr_smooth := 0.0
var _hr_active := false
var _quantized := -1
var _last_sent := -1
var _send_timer := SEND_INTERVAL
var _dirty := false


static func valid_mode(mode: String) -> String:
	return mode if mode in MODES else MODE_SPEED


static func valid_step(step: int) -> int:
	if step in POWER_STEPS:
		return step
	var best := POWER_STEPS[0]
	var best_err := absi(step - best)
	for s: int in POWER_STEPS:
		var err := absi(step - s)
		if err < best_err:
			best_err = err
			best = s
	return best


static func mode_name_key(mode: String) -> String:
	match valid_mode(mode):
		MODE_FIXED:
			return "FAN_MODE_FIXED"
		MODE_HR:
			return "FAN_MODE_HR"
		_:
			return "FAN_MODE_SPEED"


static func default_config() -> Dictionary:
	return {
		mode = MODE_SPEED,
		fixed_pct = 50,
		fixed_step_pct = 10,
		speed_min_kmh = 10.0,
		speed_max_kmh = 45.0,
		speed_min_fan_pct = 0,
		speed_step_pct = 10,
		hr_min_bpm = 110,
		hr_max_bpm = 175,
		hr_min_fan_pct = 0,
		hr_step_pct = 10,
	}


static func sanitize_config(raw: Dictionary) -> Dictionary:
	var def := default_config()
	var mode := valid_mode(str(raw.get("mode", def.mode)))
	var fixed_pct := clampi(int(raw.get("fixed_pct", def.fixed_pct)), 0, 100)
	var fixed_step := valid_step(int(raw.get("fixed_step_pct", def.fixed_step_pct)))

	var s_min := snappedf(clampf(float(raw.get("speed_min_kmh", def.speed_min_kmh)), SPEED_MIN_LO, SPEED_MIN_HI), 1.0)
	var s_max := snappedf(clampf(float(raw.get("speed_max_kmh", def.speed_max_kmh)), maxf(SPEED_MAX_LO, s_min + SPEED_MIN_SPAN), SPEED_MAX_HI), 1.0)
	var s_min_fan := clampi(int(raw.get("speed_min_fan_pct", def.speed_min_fan_pct)), 0, MIN_FAN_MAX)
	var s_step := valid_step(int(raw.get("speed_step_pct", def.speed_step_pct)))

	var h_min := clampi(int(raw.get("hr_min_bpm", def.hr_min_bpm)), HR_MIN_LO, HR_MIN_HI)
	var h_max := clampi(int(raw.get("hr_max_bpm", def.hr_max_bpm)), maxi(HR_MAX_LO, h_min + HR_MIN_SPAN), HR_MAX_HI)
	var h_min_fan := clampi(int(raw.get("hr_min_fan_pct", def.hr_min_fan_pct)), 0, MIN_FAN_MAX)
	var h_step := valid_step(int(raw.get("hr_step_pct", def.hr_step_pct)))

	return {
		mode = mode,
		fixed_pct = fixed_pct,
		fixed_step_pct = fixed_step,
		speed_min_kmh = s_min,
		speed_max_kmh = s_max,
		speed_min_fan_pct = s_min_fan,
		speed_step_pct = s_step,
		hr_min_bpm = h_min,
		hr_max_bpm = h_max,
		hr_min_fan_pct = h_min_fan,
		hr_step_pct = h_step,
	}


## Maps an input value linearly from [lo, hi] to [min_fan, 100].
static func map_linear(value: float, lo: float, hi: float, min_fan := 0) -> float:
	var floor_pct := clampf(float(min_fan), 0.0, 100.0)
	if value <= lo:
		return floor_pct
	if value >= hi:
		return 100.0
	var frac := (value - lo) / maxf(hi - lo, 0.001)
	return lerpf(floor_pct, 100.0, clampf(frac, 0.0, 1.0))


## Quantizes a continuous percentage to multiples of `step` with hysteresis around `prev_pct`.
static func quantize(raw_pct: float, step: int, prev_pct := -1) -> int:
	var clamped := clampf(raw_pct, 0.0, 100.0)
	var st := valid_step(step)
	if st <= 1:
		return clampi(roundi(clamped), 0, 100)
	if prev_pct < 0:
		return clampi(roundi(clamped / float(st)) * st, 0, 100)
	var cur := clampi(roundi(float(prev_pct) / float(st)) * st, 0, 100)
	var margin := HYSTERESIS * float(st)
	while cur + st <= 100 and clamped >= float(cur) + margin:
		cur += st
	while cur - st >= 0 and clamped <= float(cur) - margin:
		cur -= st
	return clampi(cur, 0, 100)


## Compact 1-line summary of the active Speed or Heart Rate curve for Settings.
static func summary_text(cfg: Dictionary, units := "metric") -> String:
	var c := sanitize_config(cfg)
	var mode := str(c.mode)
	if mode == MODE_SPEED:
		var lo := float(c.speed_min_kmh)
		var hi := float(c.speed_max_kmh)
		var unit := "km/h"
		if units == "imperial":
			lo *= 0.621371
			hi *= 0.621371
			unit = "mph"
		var min_f := int(c.speed_min_fan_pct)
		var fan_rng := ("%d–100 %%" % min_f) if min_f > 0 else "0–100 %"
		return "%d–%d %s · %s · %d %% %s" % [roundi(lo), roundi(hi), unit, fan_rng, int(c.speed_step_pct), TranslationServer.translate("FAN_STEPS_WORD")]
	if mode == MODE_HR:
		var min_f := int(c.hr_min_fan_pct)
		var fan_rng := ("%d–100 %%" % min_f) if min_f > 0 else "0–100 %"
		return "%d–%d bpm · %s · %d %% %s" % [int(c.hr_min_bpm), int(c.hr_max_bpm), fan_rng, int(c.hr_step_pct), TranslationServer.translate("FAN_STEPS_WORD")]
	return "%d %% · ±%d %%" % [int(c.fixed_pct), int(c.fixed_step_pct)]


func mode() -> String:
	return str(config.mode)


func display_pct() -> int:
	if external_override and reported_pct >= 0:
		return reported_pct
	return target_pct


func set_config(raw: Dictionary) -> Dictionary:
	config = sanitize_config(raw)
	external_override = false
	_quantized = -1
	_dirty = true
	if str(config.mode) == MODE_FIXED:
		target_pct = int(config.fixed_pct)
	return config.duplicate()


func set_mode(next_mode: String) -> String:
	var valid := valid_mode(next_mode)
	config.mode = valid
	external_override = false
	_quantized = -1
	_dirty = true
	if valid == MODE_FIXED:
		target_pct = int(config.fixed_pct)
	return valid


func cycle_mode() -> String:
	var idx := MODES.find(str(config.mode))
	return set_mode(MODES[(idx + 1) % MODES.size()])


func set_direct_power(pct: int) -> int:
	var clamped := clampi(pct, 0, 100)
	config.mode = MODE_FIXED
	config.fixed_pct = clamped
	target_pct = clamped
	external_override = false
	_quantized = clamped
	_dirty = true
	return clamped


## Direct +/- nudge. In Speed or HR mode, switches immediately into Fixed mode
## anchored at the current active fan percentage.
func step_power(dir: int) -> int:
	var step := int(config.fixed_step_pct)
	var base := int(config.fixed_pct) if str(config.mode) == MODE_FIXED else display_pct()
	var snapped := roundi(float(base) / float(step)) * step
	var delta := signi(dir) * step
	if delta == 0:
		return set_direct_power(base)
	return set_direct_power(clampi(snapped + delta, 0, 100))


func on_connected() -> void:
	_last_sent = -1
	_send_timer = SEND_INTERVAL
	external_override = false
	_dirty = true


func on_disconnected() -> void:
	reported_pct = -1
	reported_hw_mode = -1
	_last_sent = -1
	external_override = false


## Processes a hardware status notification from the Headwind. Returns true if
## the visible fan state changed.
func on_hardware_state(pct: int, hw_mode: int) -> bool:
	var prev_disp := display_pct()
	var prev_ext := external_override
	reported_pct = clampi(pct, 0, 100)
	reported_hw_mode = hw_mode
	if hw_mode != HW_MODE_MANUAL and _last_sent >= 0:
		# Headwind may report standby (0x01) when idle at 0%: keep app control active
		# so auto modes ramp cleanly as soon as the rider starts pedalling.
		external_override = not (hw_mode == HW_MODE_OFF and _last_sent == 0)
	elif hw_mode == HW_MODE_MANUAL:
		external_override = false
		if _last_sent >= 0 and str(config.mode) == MODE_FIXED and _send_timer > 0.35 and absi(reported_pct - _last_sent) >= 2:
			config.fixed_pct = reported_pct
			target_pct = reported_pct
			_quantized = reported_pct
			_last_sent = reported_pct
	return display_pct() != prev_disp or external_override != prev_ext


## Steps the controller. Returns `0..100` when a BLE speed write should be sent,
## or `-1` when no write is needed.
func update(speed_mps: float, hr_bpm: int, active_ride: bool, paused: bool, dt: float) -> int:
	var step_dt := maxf(dt, 0.0)
	var speed_kmh := maxf(0.0, speed_mps) * 3.6 if active_ride else 0.0
	if step_dt > 0.0:
		_speed_smooth_kmh = lerpf(_speed_smooth_kmh, speed_kmh, 1.0 - exp(-step_dt / SPEED_TAU))
	else:
		_speed_smooth_kmh = speed_kmh

	if hr_bpm > 0:
		if not _hr_active or step_dt <= 0.0:
			_hr_smooth = float(hr_bpm)
			_hr_active = true
		else:
			_hr_smooth = lerpf(_hr_smooth, float(hr_bpm), 1.0 - exp(-step_dt / HR_TAU))
	else:
		_hr_smooth = 0.0
		_hr_active = false

	match str(config.mode):
		MODE_FIXED:
			target_pct = int(config.fixed_pct)
		MODE_SPEED:
			if not active_ride:
				target_pct = 0
				_quantized = 0
			else:
				var raw := map_linear(_speed_smooth_kmh, float(config.speed_min_kmh), float(config.speed_max_kmh), int(config.speed_min_fan_pct))
				target_pct = quantize(raw, int(config.speed_step_pct), _quantized)
				_quantized = target_pct
		MODE_HR:
			if (not active_ride and not paused) or hr_bpm <= 0:
				target_pct = 0
				_quantized = 0
			else:
				var raw := map_linear(_hr_smooth, float(config.hr_min_bpm), float(config.hr_max_bpm), int(config.hr_min_fan_pct))
				target_pct = quantize(raw, int(config.hr_step_pct), _quantized)
				_quantized = target_pct

	if external_override:
		return -1

	_send_timer += step_dt
	var force := _dirty
	if force or (target_pct != _last_sent and _send_timer >= SEND_INTERVAL):
		_dirty = false
		if target_pct != _last_sent or force:
			_send_timer = 0.0
			_last_sent = target_pct
			return target_pct
	return -1
