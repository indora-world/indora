# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for Wahoo KICKR HEADWIND fan control: config sanitization,
## direct/fixed control, virtual speed & heart-rate curves with configurable
## increments and hysteresis, Settings round-trip, and simulator-only
## TrainerService fan lifecycle. Never scans for or touches Bluetooth.
##   godot --headless --path game -s res://tests/test_fan_control.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_test_sanitize_and_steps()
	_test_fixed_and_direct_override()
	_test_speed_mode_and_hysteresis()
	_test_heart_rate_mode()
	_test_hardware_notifications_and_throttling()
	_test_settings_roundtrip()
	_test_trainer_service_fan()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _test_sanitize_and_steps() -> void:
	var c := FanControl.sanitize_config({
		mode = "invalid",
		fixed_pct = 150,
		fixed_step_pct = 7,
		speed_min_kmh = 30.0,
		speed_max_kmh = 20.0,
		speed_min_fan_pct = 90,
		speed_step_pct = 25,
		hr_min_bpm = 150,
		hr_max_bpm = 140,
		hr_min_fan_pct = -10,
		hr_step_pct = 1,
	})
	check("sanitize: invalid mode falls back to speed", str(c.mode) == FanControl.MODE_SPEED, str(c.mode))
	check("sanitize: clamps fixed_pct and snaps fixed_step_pct to nearest valid step",
		int(c.fixed_pct) == 100 and int(c.fixed_step_pct) == 5, str(c))
	check("sanitize: enforces speed_max >= speed_min + 5 and min_fan <= 50",
		float(c.speed_max_kmh) >= 35.0 and int(c.speed_min_fan_pct) == 50 and int(c.speed_step_pct) == 25, str(c))
	check("sanitize: enforces hr_max >= hr_min + 10 and min_fan >= 0",
		int(c.hr_max_bpm) >= 160 and int(c.hr_min_fan_pct) == 0 and int(c.hr_step_pct) == 1, str(c))


func _test_fixed_and_direct_override() -> void:
	var fc := FanControl.new()
	fc.on_connected()
	fc.set_config({mode = FanControl.MODE_FIXED, fixed_pct = 40, fixed_step_pct = 20})
	var sent := fc.update(0.0, 0, false, false, 0.1)
	check("fixed: honours target even when not riding", sent == 40 and fc.display_pct() == 40, str(sent))

	var up := fc.step_power(1)
	check("fixed: step up uses configured 20% increment", up == 60 and int(fc.config.fixed_pct) == 60, str(up))
	var dn := fc.step_power(-1)
	check("fixed: step down returns to 40%", dn == 40, str(dn))

	# Direct override from speed mode switches into fixed mode from current fan %.
	fc.set_config({mode = FanControl.MODE_SPEED, speed_min_kmh = 10.0, speed_max_kmh = 50.0, speed_step_pct = 10, fixed_step_pct = 5})
	fc.update(30.0 / 3.6, 0, true, false, 0.0) # 30 km/h -> 50%
	var nudged := fc.step_power(1)
	check("direct override: stepping in speed mode switches to fixed at 55%",
		fc.mode() == FanControl.MODE_FIXED and nudged == 55, "mode=%s pct=%d" % [fc.mode(), nudged])

	var next_m := fc.cycle_mode()
	check("cycle_mode: fixed -> speed -> heart_rate -> fixed",
		next_m == FanControl.MODE_SPEED
		and fc.cycle_mode() == FanControl.MODE_HR
		and fc.cycle_mode() == FanControl.MODE_FIXED)


func _test_speed_mode_and_hysteresis() -> void:
	var fc := FanControl.new()
	fc.on_connected()
	fc.set_config({
		mode = FanControl.MODE_SPEED,
		speed_min_kmh = 10.0,
		speed_max_kmh = 50.0,
		speed_min_fan_pct = 0,
		speed_step_pct = 25,
	})
	# Idle / home stays at 0%.
	var idle := fc.update(0.0, 0, false, false, 0.0)
	check("speed: idle/home outputs 0%", idle == 0 and fc.target_pct == 0, str(idle))

	# 30 km/h is halfway between 10 and 50 -> raw 50% -> quantized 50%.
	fc.update(30.0 / 3.6, 0, true, false, 0.0)
	check("speed: 30 km/h maps to 50% with 25% steps", fc.target_pct == 50, str(fc.target_pct))

	# Hysteresis: 58% raw (< 50 + 0.65*25 = 66.25) must stay at 50%.
	var q_hold := FanControl.quantize(58.0, 25, 50)
	var q_up := FanControl.quantize(67.0, 25, 50)
	var q_down_hold := FanControl.quantize(42.0, 25, 50)
	var q_down := FanControl.quantize(33.0, 25, 50)
	check("hysteresis: resists chatter around 25% step boundary",
		q_hold == 50 and q_up == 75 and q_down_hold == 50 and q_down == 25,
		"%d/%d/%d/%d" % [q_hold, q_up, q_down_hold, q_down])

	# Smooth 1% step mode.
	check("quantize: 1% step ramps smoothly", FanControl.quantize(37.4, 1, 30) == 37)

	# Minimum fan floor while actively riding.
	fc.set_config({
		mode = FanControl.MODE_SPEED,
		speed_min_kmh = 15.0,
		speed_max_kmh = 45.0,
		speed_min_fan_pct = 20,
		speed_step_pct = 10,
	})
	fc.update(5.0 / 3.6, 0, true, false, 0.0)
	check("speed: riding below min speed holds min_fan_pct (20%)", fc.target_pct == 20, str(fc.target_pct))
	fc.update(0.0, 0, false, true, 0.0)
	check("speed: paused drops to 0%", fc.target_pct == 0, str(fc.target_pct))


func _test_heart_rate_mode() -> void:
	var fc := FanControl.new()
	fc.on_connected()
	fc.set_config({
		mode = FanControl.MODE_HR,
		hr_min_bpm = 110,
		hr_max_bpm = 170,
		hr_min_fan_pct = 0,
		hr_step_pct = 10,
	})
	# Missing HR falls back safely to 0%.
	fc.update(8.0, 0, true, false, 0.0)
	check("hr: missing HR sensor (0 bpm) outputs 0%", fc.target_pct == 0, str(fc.target_pct))

	# 140 bpm is midpoint between 110 and 170 -> 50%.
	fc.update(8.0, 140, true, false, 0.0)
	check("hr: 140 bpm maps to 50% with 10% steps", fc.target_pct == 50, str(fc.target_pct))

	# Paused ride keeps cooling while HR stays elevated.
	fc.update(0.0, 155, false, true, 0.0)
	check("hr: paused ride continues cooling when HR is elevated", fc.target_pct >= 70, str(fc.target_pct))

	# Home screen drops to 0%.
	fc.update(0.0, 155, false, false, 0.0)
	check("hr: home screen drops to 0%", fc.target_pct == 0, str(fc.target_pct))


func _test_hardware_notifications_and_throttling() -> void:
	var fc := FanControl.new()
	fc.on_connected()
	fc.set_config({mode = FanControl.MODE_SPEED, speed_min_kmh = 10.0, speed_max_kmh = 50.0, speed_step_pct = 10})
	var first := fc.update(30.0 / 3.6, 0, true, false, 0.0)
	check("throttle: initial connect write dispatches immediately (50%)", first == 50, str(first))
	var dup := fc.update(30.0 / 3.6, 0, true, false, 0.1)
	check("throttle: unchanged target sends no duplicate BLE write", dup == -1, str(dup))

	# Rapid change within SEND_INTERVAL waits until interval elapses.
	var too_soon := fc.update(50.0 / 3.6, 0, true, false, 0.0)
	check("throttle: suppresses write inside 0.5s window", too_soon == -1, str(too_soon))
	var after_wait := fc.update(50.0 / 3.6, 0, true, false, 0.5)
	check("throttle: dispatches once interval elapses", after_wait >= 60, str(after_wait))

	# Standby (0x01) reported while app requested 0% must NOT lock out auto ramping.
	var fc_idle := FanControl.new()
	fc_idle.on_connected()
	fc_idle.set_config({mode = FanControl.MODE_SPEED, speed_min_kmh = 10.0, speed_max_kmh = 50.0, speed_step_pct = 10})
	fc_idle.update(0.0, 0, false, false, 0.0) # sends 0%
	fc_idle.on_hardware_state(0, FanControl.HW_MODE_OFF)
	var ramped := fc_idle.update(30.0 / 3.6, 0, true, false, 1.0)
	check("hardware notify: standby at 0% does not trigger external_override",
		not fc_idle.external_override and ramped > 0, "ext=%s ramped=%d" % [str(fc_idle.external_override), ramped])

	# Physical button pressing on Headwind leaving manual mode sets external_override.
	var changed := fc.on_hardware_state(75, FanControl.HW_MODE_SPEED)
	check("hardware notify: external mode sets override and displays reported %",
		changed and fc.external_override and fc.display_pct() == 75)
	check("hardware notify: app does not overwrite physical override until user intervenes",
		fc.update(10.0 / 3.6, 0, true, false, 2.0) == -1)
	fc.set_direct_power(40)
	check("hardware notify: explicit in-app power clears override",
		not fc.external_override and fc.display_pct() == 40)


func _test_settings_roundtrip() -> void:
	var tmp := OS.get_cache_dir().path_join("indora_test_fan.cfg")
	var SettingsScript: GDScript = load("res://scripts/core/settings.gd")
	var s1: Node = SettingsScript.new()
	s1.transient = true
	s1.fan_config = {
		mode = FanControl.MODE_HR,
		fixed_pct = 65,
		fixed_step_pct = 5,
		speed_min_kmh = 12.0,
		speed_max_kmh = 48.0,
		speed_min_fan_pct = 15,
		speed_step_pct = 20,
		hr_min_bpm = 115,
		hr_max_bpm = 180,
		hr_min_fan_pct = 10,
		hr_step_pct = 5,
	}
	s1.save_settings(tmp)

	var s2: Node = SettingsScript.new()
	s2.transient = true
	s2.load_settings(tmp)
	var f: Dictionary = s2.fan_config
	check("settings: fan config round-trips cleanly",
		str(f.mode) == FanControl.MODE_HR
		and int(f.fixed_pct) == 65 and int(f.fixed_step_pct) == 5
		and is_equal_approx(float(f.speed_min_kmh), 12.0) and is_equal_approx(float(f.speed_max_kmh), 48.0)
		and int(f.speed_min_fan_pct) == 15 and int(f.speed_step_pct) == 20
		and int(f.hr_min_bpm) == 115 and int(f.hr_max_bpm) == 180
		and int(f.hr_min_fan_pct) == 10 and int(f.hr_step_pct) == 5,
		str(f))
	DirAccess.remove_absolute(tmp)
	s1.free()
	s2.free()


func _test_trainer_service_fan() -> void:
	var t := TrainerService.new()
	t.force_simulator = true
	t._ready()
	check("service: classifies KICKR HEADWIND as fan, never trainer",
		t._kind_of("KICKR HEADWIND 1234", PackedStringArray()) == "fan"
		and t._kind_of("HEADWIND 9999", PackedStringArray(["fan"])) == "fan"
		and t._kind_of("KICKR CORE 1234", PackedStringArray(["ftms"])) == "trainer")

	var events: Array = []
	t.fan_changed.connect(func(p: int, m: String, c: bool) -> void: events.append([p, m, c]))

	t._on_fan_connected("FA:01", "HEADWIND 4102")
	check("service: fan_connected updates device state & flag",
		t.is_connected_fan() and str(t.device_of("fan").get("state", "")) == "connected")

	t.set_fan_power(70)
	check("service: direct set_fan_power updates percent & mode",
		t.fan_percent() == 70 and t.fan_mode() == FanControl.MODE_FIXED)

	t.step_fan_power(1)
	check("service: step_fan_power advances by configured increment", t.fan_percent() == 80, str(t.fan_percent()))

	t._on_fan_disconnected("FA:01")
	check("service: fan_disconnected clears state",
		not t.is_connected_fan() and t.device_of("fan").is_empty() and events.size() >= 3)
	t.free()
