# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for the training code:
##   godot --headless --path game -s res://tests/test_training.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_test_stats()
	_test_hr_zones()
	_test_hr_profile()
	_test_work_accumulator()
	_test_power_analogy()
	_test_work_equivalents()
	_test_setting_persistence()
	_test_library()
	_test_length()
	_test_zwo()
	_test_player()
	_test_ramp()
	_run_summary_view_format_tests.call_deferred()


func _run_summary_view_format_tests() -> void:
	var stats := RideStats.new()
	for i in 3000:
		stats.add(0.1, 300.0, 0, 90.0)
	var old_locale := TranslationServer.get_locale()
	var settings: Node = root.get_node("Settings")
	var old_analogies := bool(settings.get("show_power_analogies"))
	settings.set("show_power_analogies", true)
	for locale: String in ["en", "de"]:
		TranslationServer.set_locale(locale)
		var view_script := load("res://scripts/ui/ride_summary_view.gd") as GDScript
		var view: Node = view_script.new()
		view.set("stats", stats)
		view.set("ftp", 200)
		root.add_child(view)
		await process_frame
		var expected := "0.1 cake pieces" if locale == "en" else "0.1 Kuchenstücke"
		check("summary view: cake placeholder formats in %s" % locale,
			_contains_label_text(view, expected), expected)
		view.queue_free()
		await process_frame
	await _test_summary_heart_rate()
	TranslationServer.set_locale(old_locale)
	settings.set("show_power_analogies", old_analogies)
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


## The heart-rate block appears only with a strap, its zones only if they are known.
func _test_summary_heart_rate() -> void:
	for c: Array in [[0, [114, 133, 152, 171], false, false], [140, [], true, false], [140, [114, 133, 152, 171], true, true]]:
		var stats := RideStats.new()
		for i in 300:
			stats.add(0.1, 180.0, c[0], 90.0)
		var view: Node = (load("res://scripts/ui/ride_summary_view.gd") as GDScript).new()
		view.set("stats", stats)
		view.set("hr_limits", PackedInt32Array(c[1]))
		root.add_child(view)
		await process_frame
		check("summary view: %d bpm, %d limits" % [c[0], c[1].size()],
			view.has_node("HeartRate") == c[2] and view.has_node("HeartRate/Zones") == c[3])
		view.queue_free()
		await process_frame


func _contains_label_text(node: Node, expected: String) -> bool:
	for child: Node in node.get_children():
		if child is Label and (child as Label).text == expected:
			return true
		if _contains_label_text(child, expected):
			return true
	return false


func _test_stats() -> void:
	var s := RideStats.new()
	for i in 3600 * 10:
		s.add(0.1, 200.0, 140, 90.0)
	var r := s.summary(200)
	check("stats: one sample per second", s.seconds() == 3600, str(s.seconds()))
	check("stats: steady hour at FTP -> load 100", r.tss == 100 and r.np == 200 and absf(r.if_ - 1.0) < 0.001, str(r))
	check("stats: all time in zone 4", r.zones[3] == 3600.0)
	var v := RideStats.new()
	for k in 60:   # 30 s at 400 W, 30 s at 0 W, for an hour
		for i in 600:
			v.add(0.1, 400.0 if i < 300 else 0.0, 0, 90.0)
	var rv := v.summary(250)
	check("stats: weighted power above average for on/off riding", rv.np > rv.avg + 40, "avg %d weighted %d" % [rv.avg, rv.np])
	check("stats: best 5 s", rv.best[5] == 400)


func _test_hr_zones() -> void:
	var by_max := HrZones.from_reference(190, HrZones.OF_MAXIMUM)
	check("hr zones: from the maximum", by_max == PackedInt32Array([114, 133, 152, 171]), str(by_max))
	var by_threshold := HrZones.from_reference(170, HrZones.OF_THRESHOLD)
	check("hr zones: from the threshold", by_threshold == PackedInt32Array([138, 153, 160, 170]), str(by_threshold))
	check("hr zones: unknown reference gives none", HrZones.from_reference(0, HrZones.OF_MAXIMUM).is_empty())
	var got: Array = [60, 113, 114, 132, 133, 152, 170, 171, 230].map(func(b: int) -> int: return HrZones.zone_of(b, by_max))
	check("hr zones: limits belong to the zone above", got == [0, 0, 1, 1, 2, 3, 3, 4, 4], str(got))
	check("hr zones: none without a signal or limits", HrZones.zone_of(0, by_max) == -1 and HrZones.zone_of(140, PackedInt32Array()) == -1)
	var pushed := HrZones.moved(by_max, 1, 160)
	check("hr zones: moving a limit up pushes the next", pushed == PackedInt32Array([114, 160, 161, 171]), str(pushed))
	pushed = HrZones.moved(by_max, 2, 100)
	check("hr zones: moving a limit down pushes the ones below", pushed == PackedInt32Array([98, 99, 100, 171]), str(pushed))
	for i in 4:
		for bpm: int in [0, 999]:
			var l := HrZones.moved(by_max, i, bpm)
			check("hr zones: limit %d at %d stays in order and range" % [i, bpm], l == HrZones.cleaned(l), str(l))
	check("hr zones: bad values from a file", HrZones.cleaned([1, 2]).is_empty() and HrZones.cleaned("x").is_empty()
		and HrZones.cleaned([300, 5, 5, 5]) == HrZones.cleaned(HrZones.cleaned([300, 5, 5, 5])))
	# A strap that drops out for half of the ride, in the middle of a second.
	var s := RideStats.new()
	for i in 1200:
		s.add(0.1, 180.0, 140 if i < 605 else 0, 90.0)
	var r := s.summary(200, by_max)
	check("hr zones: silence counts in no zone", r.hr_zones == PackedFloat32Array([0, 0, 61, 0, 0]), str(r.hr_zones))
	check("hr zones: a drop-out does not lower the average", r.avg_hr == 140 and r.max_hr == 140, str(r.avg_hr))
	check("hr zones: power numbers do not depend on them", s.summary(200).zones == r.zones and s.summary(200).hr_zones == PackedFloat32Array([0, 0, 0, 0, 0]))


func _test_hr_profile() -> void:
	var p := RiderProfile.new()
	p.transient = true
	check("hr profile: no zones until a heart rate is known", p.hr_limits().is_empty())
	p.use_hr_basis(HrZones.From.MANUAL)
	check("hr profile: zones by hand start with usable values", p.hr_limits().size() == 4)
	p = RiderProfile.new()
	p.transient = true
	p.max_hr = 190
	var before := p.hr_limits()
	p.use_hr_basis(HrZones.From.MANUAL)
	check("hr profile: zones by hand start from the ones in use", p.hr_limits() == before and before.size() == 4)
	p.hr_manual = HrZones.moved(p.hr_manual, 0, 120)
	p.use_hr_basis(HrZones.From.THRESHOLD)
	check("hr profile: threshold is asked for, not guessed", p.hr_limits().is_empty())
	p.threshold_hr = 170
	check("hr profile: threshold sets the zones", p.hr_limits()[3] == 170)
	p.use_hr_basis(HrZones.From.MANUAL)
	check("hr profile: values set by hand are kept", p.hr_limits()[0] == 120)
	var path := "user://test_profile.cfg"
	p.save_profile(path)
	var q := RiderProfile.new()
	q.load_profile(path)
	check("hr profile: saved and loaded", q.hr_basis == HrZones.From.MANUAL and q.hr_limits() == p.hr_limits() and q.threshold_hr == 170 and q.max_hr == 190, str(q.hr_limits()))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_work_accumulator() -> void:
	var s := RideStats.new()
	for i in 125:
		s.add(0.1, 200.0, 0, 90.0)
	check("work: exact joules include partial final second", is_equal_approx(s.work_joules(), 2500.0), str(s.work_joules()))
	check("work: integer kJ rounds from accumulated joules", s.work_kj() == 3, str(s.work_kj()))
	s.add(0.1, -100.0, 0, 0.0)
	check("work: non-positive input adds no work", is_equal_approx(s.work_joules(), 2500.0), str(s.work_joules()))
	var no_time := RideStats.new()
	no_time.add(-1.0, 200.0, 0, 0.0)
	check("work: negative time adds no work", no_time.work_joules() == 0.0)
	var unsampled := RideStats.new()
	unsampled.add(0.5, 2500.0, 0, 0.0)
	check("work: summary includes work before first sample", unsampled.seconds() == 0 and int(unsampled.summary(200).kj) == 1)


func _test_power_analogy() -> void:
	for i in PowerAnalogy.DEVICES.size():
		var device: Dictionary = PowerAnalogy.DEVICES[i]
		var selector := PowerAnalogy.new()
		var selected := selector.update(float(device.threshold), 1.0)
		check("analogy: exact %d W threshold selects %s" % [int(device.threshold), str(device.id)],
			str(selected.get("id", "")) == str(device.id), str(selected))
		if i + 1 < PowerAnalogy.DEVICES.size():
			var next: Dictionary = PowerAnalogy.DEVICES[i + 1]
			var between := (float(device.threshold) + float(next.threshold)) * 0.5
			selector.reset()
			selected = selector.update(between, 1.0)
			check("analogy: %.1f W selects highest lower threshold" % between,
				str(selected.get("id", "")) == str(device.id), str(selected))
	check("analogy: below 10 W has no device", PowerAnalogy.new().update(9.99, 1.0).is_empty())
	check("analogy: above 800 W selects toaster",
		str(PowerAnalogy.new().update(1200.0, 1.0).get("id", "")) == "toaster")

	var selector := PowerAnalogy.new()
	check("analogy: initial choice waits for one second", selector.update(10.0, 0.999).is_empty())
	check("analogy: initial choice appears at one second", str(selector.update(10.0, 0.001).get("id", "")) == "led_lamp")
	check("analogy: threshold change remains pending", str(selector.update(80.0, 0.6).get("id", "")) == "led_lamp")
	check("analogy: changed candidate restarts the hold", str(selector.update(100.0, 0.4).get("id", "")) == "led_lamp")
	check("analogy: restarted hold is not yet complete", str(selector.update(100.0, 0.59).get("id", "")) == "led_lamp")
	check("analogy: changed candidate switches at one second", str(selector.update(100.0, 0.01).get("id", "")) == "sewing_machine")
	check("analogy: returning to current selection clears pending hold", str(selector.update(120.0, 0.7).get("id", "")) == "sewing_machine"
		and str(selector.update(100.0, 0.1).get("id", "")) == "sewing_machine")
	check("analogy: return restarts the next hold", str(selector.update(120.0, 0.9).get("id", "")) == "sewing_machine"
		and str(selector.update(120.0, 0.09).get("id", "")) == "sewing_machine")
	check("analogy: device changes after restarted hold", str(selector.update(120.0, 0.01).get("id", "")) == "fan")
	check("analogy: no-device transition also waits", str(selector.update(0.0, 0.99).get("id", "")) == "fan")
	check("analogy: no device after threshold hold", selector.update(0.0, 0.01).is_empty())
	selector.update(10.0, 1.0)
	selector.update(80.0, 0.5)
	selector.reset()
	check("analogy: reset clears current and pending choices", selector.update(10.0, 0.5).is_empty())
	check("analogy: reset selector can select again", str(selector.update(10.0, 0.5).get("id", "")) == "led_lamp")


func _test_work_equivalents() -> void:
	check("equivalents: toast slices require a complete 24 kJ", PowerAnalogy.completed_toast_slices(23999.0) == 0
		and PowerAnalogy.completed_toast_slices(24000.0) == 1)
	check("equivalents: toast slices count whole multiples", PowerAnalogy.completed_toast_slices(72000.0) == 3)
	check("equivalents: cake value rounds to one decimal",
		is_equal_approx(PowerAnalogy.cake_pieces(600000.0), 0.5)
		and is_equal_approx(PowerAnalogy.cake_pieces(1260000.0), 1.1))


func _test_setting_persistence() -> void:
	var settings_script := load("res://scripts/core/settings.gd") as GDScript
	var path := OS.get_cache_dir().path_join("indora_issue81_settings.cfg")
	for values: Array in [[true, true], [true, false], [false, true], [false, false]]:
		var source: Node = settings_script.new()
		source.set("show_ride_kj", values[0])
		source.set("show_power_analogies", values[1])
		source.call("save_settings", path)
		var loaded: Node = settings_script.new()
		loaded.call("load_settings", path)
		check("settings: independent display preferences round-trip %s/%s" % [values[0], values[1]],
			bool(loaded.get("show_ride_kj")) == values[0] and bool(loaded.get("show_power_analogies")) == values[1])
		source.free()
		loaded.free()

	var old_cfg := ConfigFile.new()
	old_cfg.set_value("graphics", "quality", 2)
	old_cfg.save(path)
	var old_settings: Node = settings_script.new()
	old_settings.call("load_settings", path)
	check("settings: old config defaults both preferences on",
		bool(old_settings.get("show_ride_kj")) and bool(old_settings.get("show_power_analogies")))
	old_settings.free()
	DirAccess.remove_absolute(path)


func _test_library() -> void:
	var lib := Workout.library("de")
	check("library: 8 built-in workouts", lib.size() >= 8, str(lib.size()))
	var ids := lib.map(func(w: Workout) -> String: return w.id)
	check("library: ids from file names", ids.has("ramp_test") and ids.has("sweet_spot_3x10"), str(ids))
	for w in lib:
		if w.id == "sweet_spot_3x10":
			check("library: sweet spot is 58 min", is_equal_approx(w.total_duration(), 58 * 60.0), str(w.total_duration()))
			check("library: German name", w.name == "Sweet Spot 3 × 10")


## The steps that make the workout what it is: everything above easy riding, and sprints.
func _hard_steps(w: Workout) -> Array:
	var out := []
	for s in w.steps:
		var what := "%s %.0f %.2f %.2f" % [s.kind, s.duration, s.lo, s.hi]
		if Workout._effort(s) > 0.86 and not out.has(what):
			out.append(what)
	out.sort()
	return out


func _test_length() -> void:
	var lib := {}
	for w in Workout.library("en"):
		if w.id.begins_with("file:"):
			continue
		lib[w.id] = w
		var own := roundi(w.total_duration() / 60.0)
		var r := w.minutes_range()
		if w.is_ramp_test:
			check("length: the ramp test has only one", r == Vector2i(own, own) and w.resized(50) == w)
			continue
		var as_written := str(w.steps)
		var missed := []
		var changed := []
		for m in range(r.x, r.y + 1):
			var c := w.resized(m)
			if absf(c.total_duration() - m * 60.0) > 1.0:
				missed.append(m)
			if _hard_steps(c) != _hard_steps(w):
				changed.append(m)
		check("length: %s from %d to %d min" % [w.id, r.x, r.y], r.x <= own * 0.7 and r.y >= own * 1.6, "written for %d" % own)
		check("length: %s is as long as asked" % w.id, missed.is_empty(), str(missed))
		check("length: %s keeps its intervals" % w.id, changed.is_empty(), str(changed))
		check("length: %s itself stays as written" % w.id, str(w.steps) == as_written and w.resized(own) == w and w.resized(0) == w)

	var sweet: Workout = lib.sweet_spot_3x10
	var longer := sweet.resized(72)
	check("length: a round more in 72 min", longer.steps.filter(func(s: Dictionary) -> bool: return is_equal_approx(s.lo, 0.9)).size() == 4 and longer.name == "Sweet spot 4 × 10", longer.name)
	check("length: still the same workout in the history", longer.id == sweet.id)
	check("length: two blocks without a rest after the second", (lib.threshold_2x15 as Workout).resized(29).name == "Threshold 1 × 15")
	check("length: minutes in the name", (lib.foundation_45 as Workout).resized(60).name == "Foundation 60")
	var over := Workout.rounds_in((lib.over_unders as Workout).steps)
	check("length: rounds within rounds: the outer ones count", over.size == 7 and over.rounds == 3, str(over))

	var block := Workout.new()
	block.steps.append(Workout._step("steady", 1200.0, 0.95))
	check("length: a block at the threshold alone cannot change", block.minutes_range() == Vector2i(20, 20), str(block.minutes_range()))
	block.steps[0].lo = 0.7
	block.steps[0].hi = 0.7
	check("length: an easy one can", block.minutes_range() == Vector2i(10, 40), str(block.minutes_range()))


func _test_zwo() -> void:
	var path := OS.get_cache_dir().path_join("indora_test.zwo")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("""<workout_file>
	<name>Test intervals</name>
	<description>Short test</description>
	<workout>
		<Warmup Duration="300" PowerLow="0.40" PowerHigh="0.75"/>
		<IntervalsT Repeat="3" OnDuration="60" OffDuration="120" OnPower="1.10" OffPower="0.55" Cadence="100"/>
		<SteadyState Duration="600" Power="0.88"/>
		<FreeRide Duration="30"/>
		<Cooldown Duration="240" PowerLow="0.6" PowerHigh="0.4"/>
	</workout>
</workout_file>""")
	f.close()
	var w := Workout.from_zwo(path)
	check("zwo: parsed", w != null)
	if w == null:
		return
	check("zwo: name/description", w.name == "Test intervals" and w.description == "Short test", w.name)
	check("zwo: 10 steps", w.steps.size() == 10, str(w.steps.size()))
	check("zwo: total 1710 s", is_equal_approx(w.total_duration(), 1710.0), str(w.total_duration()))
	var long := w.resized(40)
	check("zwo: 40 min of it", absf(long.total_duration() - 2400.0) < 1.0 and _hard_steps(long) == _hard_steps(w), str(long.total_duration()))
	var st := w.state_at(150.0)
	check("zwo: warm-up ramps", absf(float(st.frac) - 0.575) < 0.001, str(st.frac))
	st = w.state_at(330.0)
	check("zwo: interval on with cadence", is_equal_approx(float(st.frac), 1.1) and int(st.cadence) == 100)
	st = w.state_at(1450.0)
	check("zwo: free ride", st.free)
	DirAccess.remove_absolute(path)


func _test_player() -> void:
	var w := Workout.new()
	w.steps = [Workout._step("steady", 60.0, 0.5), Workout._step("steady", 60.0, 1.0)]
	var p := WorkoutPlayer.new()
	p.start(w, 300)
	check("player: first target", p.target_watts() == 150)
	for i in 700:
		p.update(0.1, 150.0, 90.0)
	check("player: second target", p.target_watts() == 300, str(p.target_watts()))
	p.bias = 1.1
	check("player: bias", p.target_watts() == 330)
	p.bias = 1.0
	for i in 40:
		p.update(0.1, 0.0, 0.0)
	check("player: ERG eases off at zero cadence", p.released and p.target_watts() == 150)
	p.update(0.1, 300.0, 90.0)
	check("player: resumes when pedalling", not p.released)
	p.skip()
	p.update(0.1, 300.0, 90.0)
	check("player: skip to the end finishes", p.done)
	p.bias = 0.8
	p.released = true
	p.start(w, 200)
	check("player: a new workout starts afresh", p.target_watts() == 100 and p.compliance() == 1.0 and not p.done, "%d W, %.2f" % [p.target_watts(), p.compliance()])
	p.clear()
	check("player: no workout after clear()", p.workout == null and not p.running and p.target_watts() == 0)


func _test_ramp() -> void:
	var lib := Workout.library("en")
	var w: Workout
	for x in lib:
		if x.id == "ramp_test":
			w = x
	var p := WorkoutPlayer.new()
	var result := {}
	p.finished.connect(func(r: Dictionary) -> void: result.merge(r))   # lambdas capture locals by value
	p.start(w, 250)
	# A rider who can hold at most 330 W.
	var guard := 0
	while not p.done and guard < 40000:
		var tw := float(p.target_watts())
		var spent := tw > 330.0
		p.update(0.1, 198.0 if spent else tw, 40.0 if spent else 90.0)
		guard += 1
	check("ramp: ends on failure", p.done and result.has("ftp"), str(result))
	if result.has("ftp"):
		check("ramp: FTP = 75 % of best minute", int(result.ftp) == roundi(int(result.best60) * 0.75) and int(result.best60) > 300 and int(result.best60) <= 330, str(result))
	# The next test counts only its own minutes, and its easy ones decide nothing.
	p.start(w, 250)
	for i in 3700:
		p.update(0.1, 130.0, 90.0)
	check("ramp: no result in the easy minutes", int(p.state().index) == 2 and p.ramp_result().is_empty(), str(p.ramp_result()))
	for i in 600:
		p.update(0.1, 160.0, 90.0)
	check("ramp: nothing left of the test before", p.ramp_result().get("best60", 0) in range(150, 161), str(p.ramp_result()))
