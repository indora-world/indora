# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for virtual shifting (24-speed gear ratios, grade-offset
## fallback, BikeModel drivetrain mapping, and simulator-only TrainerService
## shift logic). Never scans for or touches Bluetooth.
##   godot --headless --path game -s res://tests/test_virtual_shifting.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_test_ratios()
	_test_grade_offset()
	_test_visual_drivetrain()
	_test_presets_and_custom()
	_test_per_bike_settings()
	_test_devices()
	_test_trainer_service()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _test_ratios() -> void:
	check("gearing: 24 virtual gears", VirtualGearing.RATIOS.size() == 24, str(VirtualGearing.RATIOS.size()))
	check("gearing: bounds 0.75..5.49", is_equal_approx(VirtualGearing.ratio(1), 0.75) and is_equal_approx(VirtualGearing.ratio(24), 5.49))
	check("gearing: clamping", VirtualGearing.clamp_gear(0) == 1 and VirtualGearing.clamp_gear(99) == 24)
	var mono := true
	for g in range(1, VirtualGearing.MAX_GEAR):
		if VirtualGearing.ratio(g + 1) <= VirtualGearing.ratio(g):
			mono = false
	check("gearing: ratios strictly increasing", mono)


func _test_grade_offset() -> void:
	check("fallback: neutral at default gear 12", absf(VirtualGearing.grade_offset(VirtualGearing.DEFAULT_GEAR)) < 1e-4)
	check("fallback: gear 1 eases climbs strongly", VirtualGearing.grade_offset(1) < -9.0, "%.2f" % VirtualGearing.grade_offset(1))
	check("fallback: gear 24 adds heavy sprint load", VirtualGearing.grade_offset(24) > 6.5, "%.2f" % VirtualGearing.grade_offset(24))
	var mono := true
	for g in range(1, VirtualGearing.MAX_GEAR):
		if VirtualGearing.grade_offset(g + 1) <= VirtualGearing.grade_offset(g):
			mono = false
	check("fallback: grade offsets strictly increasing", mono)


func _test_visual_drivetrain() -> void:
	var valid := true
	var non_decreasing := true
	var prev_ratio := 0.0
	for g in range(VirtualGearing.MIN_GEAR, VirtualGearing.MAX_GEAR + 1):
		var v := VirtualGearing.visual_drivetrain(g)
		if v.x < 0 or v.x >= BikeModel.CHAINRINGS.size() or v.y < 0 or v.y >= BikeModel.COGS.size():
			valid = false
			continue
		var r := float(BikeModel.CHAINRINGS[v.x]) / float(BikeModel.COGS[v.y])
		if r + 1e-4 < prev_ratio:
			non_decreasing = false
		prev_ratio = r
	check("visual: all 24 gears map to valid BikeModel indices", valid)
	check("visual: mechanical ratios non-decreasing", non_decreasing)
	var mtb_valid := true
	var mtb_mono := true
	var mtb_prev := 0.0
	for g in range(VirtualGearing.MIN_GEAR, VirtualGearing.MAX_GEAR + 1):
		var v := VirtualGearing.visual_drivetrain(g, RidePhysics.BIKE_HARDTAIL)
		if v.x != 0 or v.y < 0 or v.y >= BikeModel.COGS_MTB.size():
			mtb_valid = false
			continue
		var r := float(BikeModel.CHAINRINGS_MTB[0]) / float(BikeModel.COGS_MTB[v.y])
		if r + 1e-4 < mtb_prev:
			mtb_mono = false
		mtb_prev = r
	check("visual MTB: all 24 gears map to valid 1x12 indices", mtb_valid)
	check("visual MTB: mechanical ratios non-decreasing", mtb_mono)


func _test_presets_and_custom() -> void:
	check("presets: at least 8 choices including custom", VirtualGearing.PRESET_IDS.size() >= 8 and VirtualGearing.PRESET_IDS.has(VirtualGearing.PRESET_CUSTOM))
	for pid: String in VirtualGearing.PRESET_IDS:
		var cfg := VirtualGearing.sanitize_config({preset = pid})
		var rs := VirtualGearing.ratios_for(cfg)
		var mono := rs.size() == VirtualGearing.gear_count(cfg) and rs.size() >= VirtualGearing.CUSTOM_MIN_STEPS
		for i in rs.size() - 1:
			if rs[i + 1] <= rs[i]:
				mono = false
		var def_g := VirtualGearing.default_gear(cfg)
		var det := VirtualGearing.gear_detail(1, cfg)
		check("preset %s: monotonic & valid (%d gears, %.2f..%.2f, g1=%s)" % [pid, rs.size(), rs[0], rs[-1], det],
			mono and def_g >= 1 and def_g <= rs.size() and det != "")

	var mtb_def := VirtualGearing.default_config_for_bike(RidePhysics.BIKE_HARDTAIL)
	var road_def := VirtualGearing.default_config_for_bike(RidePhysics.BIKE_ROAD)
	var future_def := VirtualGearing.default_config_for_bike("gravel")
	check("defaults: road uses all_round_24", str(road_def.preset) == VirtualGearing.PRESET_ALL_ROUND and VirtualGearing.gear_count(road_def) == 24)
	check("defaults: hardtail uses mtb_1x12 (12 gears)", str(mtb_def.preset) == VirtualGearing.PRESET_MTB_1X12 and VirtualGearing.gear_count(mtb_def) == 12)
	check("defaults: future bike type falls back cleanly", str(future_def.preset) == VirtualGearing.PRESET_ALL_ROUND)
	check("mtb_1x12: tooth labels formatted", VirtualGearing.gear_detail(1, mtb_def) == "32×52" and VirtualGearing.gear_detail(12, mtb_def) == "32×10")

	var pro := VirtualGearing.sanitize_config({preset = VirtualGearing.PRESET_ROAD_PRO})
	check("presets: mtb_1x12 gear 1 climbs easier than pro road gear 1",
		VirtualGearing.grade_offset(1, mtb_def) < VirtualGearing.grade_offset(1, pro) - 5.0,
		"%.2f vs %.2f" % [VirtualGearing.grade_offset(1, mtb_def), VirtualGearing.grade_offset(1, pro)])
	check("presets: pro road top gear sprints harder than mtb_1x12 top gear",
		VirtualGearing.grade_offset(VirtualGearing.gear_count(pro), pro) > VirtualGearing.grade_offset(12, mtb_def) + 2.0)

	# Custom config bounds & geometric spacing.
	var custom := VirtualGearing.sanitize_config({preset = VirtualGearing.PRESET_CUSTOM, steps = 10, min_ratio = 0.60, max_ratio = 4.20})
	var crs := VirtualGearing.ratios_for(custom)
	check("custom: 10 steps spanning 0.60..4.20", crs.size() == 10 and is_equal_approx(crs[0], 0.60) and is_equal_approx(crs[9], 4.20))
	var clamped := VirtualGearing.sanitize_config({preset = VirtualGearing.PRESET_CUSTOM, steps = 99, min_ratio = 0.10, max_ratio = 1.0})
	check("custom: clamps steps & enforces ratio bounds", int(clamped.steps) == VirtualGearing.CUSTOM_MAX_STEPS and float(clamped.min_ratio) >= VirtualGearing.CUSTOM_MIN_RATIO_LO and float(clamped.max_ratio) >= VirtualGearing.CUSTOM_MAX_RATIO_LO)
	var nearest := VirtualGearing.nearest_gear_for_ratio(2.00, mtb_def)
	check("nearest_gear_for_ratio: maps 2.00 to 32x16 (gear 9)", nearest == 9, str(nearest))


func _test_per_bike_settings() -> void:
	var tmp := OS.get_cache_dir().path_join("indora_test_vgear.cfg")
	var SettingsScript: GDScript = load("res://scripts/core/settings.gd")
	var s1: Node = SettingsScript.new()
	s1.transient = true
	s1.set_bike_gearing(RidePhysics.BIKE_ROAD, {preset = VirtualGearing.PRESET_ROAD_CLIMBING, gear = 5})
	s1.set_bike_gearing(RidePhysics.BIKE_HARDTAIL, {preset = VirtualGearing.PRESET_MTB_1X12, gear = 3})
	s1.set_bike_gearing("gravel", {preset = VirtualGearing.PRESET_CUSTOM, steps = 14, min_ratio = 0.80, max_ratio = 4.40, gear = 9})
	s1.save_settings(tmp)

	var s2: Node = SettingsScript.new()
	s2.transient = true
	s2.load_settings(tmp)
	var r: Dictionary = s2.get_bike_gearing(RidePhysics.BIKE_ROAD)
	var m: Dictionary = s2.get_bike_gearing(RidePhysics.BIKE_HARDTAIL)
	var g: Dictionary = s2.get_bike_gearing("gravel")
	check("settings: road gearing round-trips", str(r.preset) == VirtualGearing.PRESET_ROAD_CLIMBING and int(r.gear) == 5, str(r))
	check("settings: hardtail gearing round-trips independently", str(m.preset) == VirtualGearing.PRESET_MTB_1X12 and int(m.gear) == 3, str(m))
	check("settings: future bike custom gearing round-trips", str(g.preset) == VirtualGearing.PRESET_CUSTOM and int(g.steps) == 14 and is_equal_approx(float(g.min_ratio), 0.80) and is_equal_approx(float(g.max_ratio), 4.40) and int(g.gear) == 9, str(g))

	# Legacy settings migration (only [ride] virtual_gear, no per-bike sections).
	var legacy := ConfigFile.new()
	legacy.set_value("ride", "virtual_gear", 17)
	legacy.save(tmp)
	var s3: Node = SettingsScript.new()
	s3.transient = true
	s3.load_settings(tmp)
	var migrated: Dictionary = s3.get_bike_gearing(RidePhysics.BIKE_ROAD)
	check("settings: migrates legacy virtual_gear to road bike", str(migrated.preset) == VirtualGearing.PRESET_ALL_ROUND and int(migrated.gear) == 17, str(migrated))
	DirAccess.remove_absolute(tmp)
	s1.free()
	s2.free()
	s3.free()


## Without a trainer nothing moves until the simulator is switched on by hand;
## a heart-rate strap counts, and leaves no stale pulse behind.
func _test_devices() -> void:
	var t := TrainerService.new()
	check("devices: no simulator by itself", not t.simulated and not t.ready_to_ride())
	t.set_simulator(true)
	check("devices: the simulator by hand", t.ready_to_ride() and t.sim_manual)
	t.set_simulator(false)
	check("devices: and off again", not t.ready_to_ride() and t.power == 0.0)
	t._on_sensor_connected("bb", "Strap", "heart_rate", 80)
	t._on_sensor_hr(140)
	check("devices: heart rate from the strap", t.heart_rate == 140 and str(t.device_of("heart_rate").get("state", "")) == "connected")
	t._on_sensor_disconnected("bb")
	check("devices: strap gone, no stale heart rate", t.heart_rate == 0 and t.device_of("heart_rate").is_empty())
	t.free()


func _test_trainer_service() -> void:
	var t := TrainerService.new()
	t.force_simulator = true
	t._ready()
	var seen: Array[int] = []
	t.gear_changed.connect(func(g: int, _r: float) -> void: seen.append(g))

	check("service: starts in simulator at default gear", t.simulated and t.virtual_gear == 12)
	check("service: shift up to 13", t.shift_up() and t.virtual_gear == 13)
	check("service: shift down to 12", t.shift_down() and t.virtual_gear == 12)
	check("service: gear_changed emitted twice", seen == [13, 12], str(seen))

	t.set_virtual_gear(1)
	check("service: clamp at gear 1", not t.shift_down() and t.virtual_gear == 1)
	t.set_virtual_gear(24)
	check("service: clamp at gear 24", not t.shift_up() and t.virtual_gear == 24)

	# Shifter button handling: auto-enables virtual shifting and honours swap_shifters.
	t.set_virtual_gear(12)
	t.virtual_shifting = false
	t._on_shifter_button("shift_up")
	check("service: shifter button auto-enables and shifts up", t.virtual_shifting and t.virtual_gear == 13)
	t.swap_shifters = true
	t._on_shifter_button("shift_up")
	check("service: swap_shifters inverts direction", t.virtual_gear == 12)
	t.swap_shifters = false
	t._on_shifter_button("gear_set:17")
	check("service: OpenBikeControl gear set selects the gear", t.virtual_gear == 17)
	t.set_virtual_gear(12)

	# The gear is an offset on the grade sent to the trainer.
	t._grade_filtered = 5.0
	t.virtual_shifting = true
	t.set_virtual_gear(1)
	check("service: low gear subtracts grade", t._sim_grade_to_send() < 0.0, "%.2f" % t._sim_grade_to_send())
	t.virtual_shifting = false
	check("service: without virtual shifting the road grade is sent", is_equal_approx(t._sim_grade_to_send(), 5.0), "%.2f" % t._sim_grade_to_send())

	# Downhill there is always something to pedal against.
	t.virtual_shifting = false
	for i in 600:
		t.update(-14.0, 1.0 / 60.0)
	check("descent: the trainer never gets steeper than -1 %", t._sim_grade_to_send() >= -1.01, "%.2f" % t._sim_grade_to_send())
	t.virtual_shifting = true
	var rising := true
	var last := -INF
	for grade: float in [-12.0, -4.0, -1.0, 0.0, 3.0, 8.0]:
		t._grade_filtered = maxf(grade * t.difficulty, TrainerService.DOWNHILL_FLOOR) if grade < 0.0 else grade * t.difficulty
		var sent := t._sim_grade_to_send()
		rising = rising and sent >= last - 1e-4
		last = sent
	check("descent: in an easy gear resistance still only rises with the road", rising)
	t._grade_filtered = 0.0
	var flat := t._sim_grade_to_send()
	t._grade_filtered = -1.0
	check("descent: never lighter than the flat road in that gear", t._sim_grade_to_send() >= flat - 1e-4, "%.2f vs %.2f" % [t._sim_grade_to_send(), flat])
	t.set_virtual_gear(12)

	var bike := RidePhysics.new()
	for i in 60 * 90:
		bike.step(0.0, -18.0, 1.0 / 60.0)
	var coasting := bike.speed
	check("descent: coasting down the steepest road ends near 80 km/h", coasting * 3.6 > 65.0 and coasting * 3.6 < 82.0, "%.1f km/h" % (coasting * 3.6))
	for i in 60 * 30:
		bike.step(300.0, -18.0, 1.0 / 60.0)
	check("descent: pedalling still gains speed", bike.speed > coasting + 0.3, "%.2f > %.2f m/s" % [bike.speed, coasting])
	check("descent: flat riding is as before", is_equal_approx(bike.air_drag(12.0), 0.5 * RidePhysics.RHO * bike.cda * 144.0))

	# Shifter status formatting and reconnect cooldown / missing-shifter detection.
	var SettingsScript: GDScript = load("res://scripts/core/settings.gd")
	var mem: Node = SettingsScript.new()
	mem.transient = true
	t.memory = mem
	t._on_shifter_connected("AA:BB", "BikeControl")
	check("service: shifter status lists device", t.has_shifter() and t.shifter_status().contains("BikeControl"), t.shifter_status())
	check("service: remembered shifter connected -> not missing", not t._missing_remembered_shifter())
	t._on_shifter_disconnected("AA:BB")
	check("service: shifter disconnect clears status", not t.has_shifter() and t.shifter_status() == "")
	check("service: remembered shifter disconnected -> flagged missing", t._missing_remembered_shifter())
	var bridge := t._entry("AA:BB", "shifter")
	bridge.state = "connecting"
	bridge.tries = TrainerService.MAX_TRIES - 1
	t._on_connect_failed("AA:BB", "timeout")
	check("service: failed shifter hits max tries", bridge.state == "failed" and int(bridge.tries) == TrainerService.MAX_TRIES)
	var trainer_stub := TrainerLink.new()
	trainer_stub.connected = true
	t._link = trainer_stub  # unparented TrainerLink stub (never starts BLE thread)
	t._rescan_in = 999.0
	t._process(TrainerService.SHIFTER_RETRY_COOLDOWN + 0.5)
	check("service: failed shifter resets tries after cooldown", int(bridge.tries) == 0, str(bridge.tries))
	# Absent optional HR strap stops scanning after startup window (reduces BT radio contention).
	mem.remember_device("CC:DD", "heart_rate", "TICKR")
	t._on_shifter_connected("AA:BB", "BikeControl")
	t._missing_for = 10.0
	check("service: absent HR strap scans during startup window", t._wants_scan())
	t._missing_for = 70.0
	check("service: absent HR strap stops scanning after startup window", not t._wants_scan())
	t._on_shifter_disconnected("AA:BB")
	check("service: missing remembered shifter resumes scanning", t._wants_scan())
	t._link.free()
	t._link = null
	t.memory = null
	mem.free()

	# Switching gearing config: clamping, ratio preservation, and detail readout.
	t.set_gearing_config(VirtualGearing.default_config_for_bike(RidePhysics.BIKE_HARDTAIL), false)
	check("service: mtb_1x12 has 12 gears and defaults to gear 7", t.gear_count() == 12 and t.virtual_gear == 7 and t.virtual_gear_detail() == "32×21")
	t.set_virtual_gear(12)
	check("service: clamps at preset max (12)", not t.shift_up() and t.virtual_gear == 12 and t.virtual_gear_detail() == "32×10")
	var ratio_before := t.virtual_gear_ratio()
	t.set_gearing_config({preset = VirtualGearing.PRESET_ROAD_COMPACT}, true)
	check("service: preserve_ratio keeps close ratio on preset switch",
		t.gear_count() == 15 and absf(t.virtual_gear_ratio() - ratio_before) < 0.25,
		"%.2f -> %.2f (g%d)" % [ratio_before, t.virtual_gear_ratio(), t.virtual_gear])
	t.free()
