# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Trainer, sensors and fan that fail, get lost and come back. The radio is a
## stand-in: nothing real is ever connected.
##   godot --headless --path game -s res://tests/test_devices.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

const TRAINER := "AA"
const STRAP := "BB"
const FAN := "CC"

var failures := 0


class Radio extends Node:
	var calls: Array[String] = []
	var connected := true      # the trainer

	func scan(_seconds: float) -> void:
		calls.append("scan")

	func connect_device(address: String) -> void:
		calls.append("connect " + address)

	func disconnect_device() -> void:
		calls.append("disconnect")

	func connect_sensor(address: String, _kind: String) -> void:
		calls.append("connect " + address)

	func disconnect_sensor(address: String) -> void:
		calls.append("disconnect " + address)

	func connect_shifter(address: String) -> void:
		calls.append("connect " + address)

	func disconnect_shifters() -> void:
		calls.append("disconnect shifters")

	func set_simulation(_grade: float, _crr: float, _cw: float, _wind := 0.0) -> void:
		pass

	func connect_fan(address: String) -> void:
		calls.append("connect " + address)

	func set_fan_mode(_mode: int) -> void:
		pass

	func set_fan_speed(_percent: int) -> void:
		pass


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_trainer_that_failed_first()
	_test_other_trainer()
	_test_lost_sensors()
	_test_pair_of_shifters()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


# --- A trainer service without a real radio -----------------------------------------------

func _new() -> TrainerService:
	var s := TrainerService.new()
	s.force_simulator = true
	root.add_child(s)
	s.set_process(false)
	s.simulated = false
	s._link = Radio.new()
	s.memory = load("res://scripts/core/settings.gd").new()
	s.memory.transient = true
	return s


func _end(s: TrainerService) -> void:
	s._link.free()
	s._link = null
	s.memory.free()
	s.memory = null
	s.free()


## Lets time pass; a search ends after its eight seconds. Returns how many began.
func _pass(s: TrainerService, seconds: float) -> int:
	s._link.calls.clear()
	for i in roundi(seconds / 0.5):
		s._process(0.5)
		if s.scanning and s._scan_age >= TrainerService.SCAN_SECONDS:
			s._on_scan_finished()
	return s._link.calls.count("scan")


## What the radio was told to do.
func _told(s: TrainerService) -> String:
	return ", ".join(s._link.calls)


func _see(s: TrainerService, address: String, service: String) -> void:
	s._on_device_found(address, "Device " + address, PackedStringArray([service]), -50)


# --- Tests --------------------------------------------------------------------------------

func _test_trainer_that_failed_first() -> void:
	for failed: bool in [false, true]:
		var s := _new()
		_see(s, TRAINER, "ftms")
		if failed:
			s._on_connect_failed(TRAINER, "busy")
			s.connect_to(TRAINER)
		s._on_connected(TRAINER, "Trainer", "ftms")
		s._link.calls.clear()
		s._on_disconnected()
		_see(s, TRAINER, "ftms")
		check("trainer%s: comes back when the connection drops" % (" that failed first" if failed else ""), _told(s) == "scan, connect AA", _told(s))
		_end(s)


func _test_other_trainer() -> void:
	var s := _new()
	_see(s, TRAINER, "ftms")
	s._on_connected(TRAINER, "Trainer", "ftms")
	_see(s, "DD", "ftms")
	s._link.calls.clear()
	s.connect_to("DD")
	check("another trainer: the old one goes", _told(s) == "disconnect, connect DD", _told(s))
	s._on_connected("DD", "Other", "ftms")
	s._on_disconnected()
	s._link.calls.clear()
	_see(s, TRAINER, "ftms")
	check("... and stays away until asked for", _told(s) == "", _told(s))
	_end(s)


func _test_lost_sensors() -> void:
	for kind: String in ["heart_rate", "cadence", "fan"]:
		var address := FAN if kind == "fan" else STRAP
		var s := _new()
		s._on_connected(TRAINER, "Trainer", "ftms")
		_connected(s, address, kind)
		_pass(s, 90.0)
		check(kind + ": all there, the radio is quiet", _pass(s, 600.0) == 0)
		_lost(s, address, kind)
		var first := _pass(s, 60.0)
		var later := _pass(s, 600.0)
		check(kind + ": lost after ten minutes, looked for closely, then now and then", first in [2, 3] and later >= 6 and later <= 10, "%d in a minute, %d in the next ten" % [first, later])
		s._link.calls.clear()
		_see(s, address, kind)
		check(kind + ": comes back by itself", _told(s) == "connect " + address, _told(s))
		_connected(s, address, kind)
		_pass(s, 60.0)
		check(kind + ": ... and the radio is quiet again", _pass(s, 600.0) == 0)
		s.disconnect_from(address)
		_lost(s, address, kind)
		check(kind + ": disconnected by hand, not looked for", _pass(s, 600.0) == 0)
		_end(s)


## The radio drops the left and the right shifter together, so both are forgotten.
func _test_pair_of_shifters() -> void:
	var s := _new()
	for a: String in ["L", "R"]:
		_see(s, a, "shifter")
		s._on_shifter_connected(a, "Shifter " + a)
	check("shifters: both are remembered", s.memory.known_devices.has("L") and s.memory.known_devices.has("R"), str(s.memory.known_devices))
	s.disconnect_from("L")
	check("shifters: one disconnected by hand, neither comes back at the next start", s.shifter_names.is_empty() and s.memory.known_devices.is_empty(), str(s.memory.known_devices))
	_end(s)


func _connected(s: TrainerService, address: String, kind: String) -> void:
	if kind == "fan":
		s._on_fan_connected(address, "Fan")
	else:
		s._on_sensor_connected(address, "Sensor", kind, 90)


func _lost(s: TrainerService, address: String, kind: String) -> void:
	if kind == "fan":
		s._on_fan_disconnected(address)
	else:
		s._on_sensor_disconnected(address)
