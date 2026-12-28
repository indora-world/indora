# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name PowerAnalogy
extends RefCounted
## Stable power-to-device comparisons and playful work equivalents.

const HOLD_SECONDS := 1.0
const DEVICES: Array[Dictionary] = [
	{id = "led_lamp", threshold = 10, name_key = "POWER_DEVICE_LED_LAMP", icon = "device_led_lamp"},
	{id = "ceiling_fan", threshold = 80, name_key = "POWER_DEVICE_CEILING_FAN", icon = "device_ceiling_fan"},
	{id = "sewing_machine", threshold = 100, name_key = "POWER_DEVICE_SEWING_MACHINE", icon = "device_sewing_machine"},
	{id = "fan", threshold = 120, name_key = "POWER_DEVICE_FAN", icon = "device_fan"},
	{id = "fridge", threshold = 150, name_key = "POWER_DEVICE_FRIDGE", icon = "device_fridge"},
	{id = "heated_blanket", threshold = 200, name_key = "POWER_DEVICE_HEATED_BLANKET", icon = "device_heated_blanket"},
	{id = "desktop_pc", threshold = 230, name_key = "POWER_DEVICE_DESKTOP_PC", icon = "device_desktop_pc"},
	{id = "kitchen_mixer", threshold = 275, name_key = "POWER_DEVICE_KITCHEN_MIXER", icon = "device_kitchen_mixer"},
	{id = "blender", threshold = 300, name_key = "POWER_DEVICE_BLENDER", icon = "device_blender"},
	{id = "toaster", threshold = 800, name_key = "POWER_DEVICE_TOASTER", icon = "device_toaster"},
]

var _selected_id := ""
var _pending_id := ""
var _pending_seconds := 0.0
var _has_pending := false


## Updates the selected device after its threshold has held for one second.
func update(smoothed_watts: float, dt: float) -> Dictionary:
	var candidate := _candidate(smoothed_watts)
	var candidate_id := str(candidate.get("id", ""))
	if candidate_id == _selected_id:
		_clear_pending()
	elif not _has_pending or candidate_id != _pending_id:
		_pending_id = candidate_id
		_pending_seconds = maxf(dt, 0.0)
		_has_pending = true
	else:
		_pending_seconds += maxf(dt, 0.0)
	if _has_pending and _pending_seconds >= HOLD_SECONDS:
		_selected_id = _pending_id
		_clear_pending()
	return _device(_selected_id)


## Clears the current device and any threshold change in progress.
func reset() -> void:
	_selected_id = ""
	_clear_pending()


## Number of fully completed 24 kJ toast slices.
static func completed_toast_slices(work_joules: float) -> int:
	return floori(maxf(work_joules, 0.0) / 24000.0)


## Cake energy equivalents, rounded to one decimal place.
static func cake_pieces(work_joules: float) -> float:
	return roundf(maxf(work_joules, 0.0) / 120000.0) / 10.0


func _candidate(smoothed_watts: float) -> Dictionary:
	var best := {}
	for device: Dictionary in DEVICES:
		if smoothed_watts < int(device.threshold):
			break
		best = device
	return best


func _device(device_id: String) -> Dictionary:
	for device: Dictionary in DEVICES:
		if str(device.id) == device_id:
			return device.duplicate()
	return {}


func _clear_pending() -> void:
	_pending_id = ""
	_pending_seconds = 0.0
	_has_pending = false
