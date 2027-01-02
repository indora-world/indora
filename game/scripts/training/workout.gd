# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Workout
extends RefCounted
## A structured workout: a list of steps with power targets relative to FTP.
##
## Step: {kind: "steady"|"ramp"|"free", duration: s, lo: FTP fraction, hi: FTP
## fraction (ramp end), cadence: rpm or 0, text: optional cue}.
## Sources: own JSON files in res://workouts and .zwo files (the common XML
## workout format) in Documents/Indora/Workouts.

const BUILTIN_DIR := "res://workouts/"
const EASY := 0.75            # up to this share of FTP a step is easy riding
const STRETCH := 2.0          # easy riding gets at most this much longer or shorter
const MOST_IN_ROUND := 40     # steps

var id := ""
var name := ""
var description := ""
var steps: Array[Dictionary] = []
var figures: Array[int] = []  # empty = available to all RiderProfile.FIGURES
var is_ramp_test := false     # open-ended: rides until failure, then sets FTP
var minutes := 0              # the length the rider chose (see resized), 0 = as written


func total_duration() -> float:
	var t := 0.0
	for s in steps:
		t += float(s.duration)
	return t


## State at workout time t: {index, step, step_t, remaining, frac, cadence, done}.
func state_at(t: float) -> Dictionary:
	var start := 0.0
	for i in steps.size():
		var s := steps[i]
		var d := float(s.duration)
		if t < start + d:
			var u := (t - start) / maxf(d, 0.001)
			var frac: float = lerpf(float(s.lo), float(s.hi), u) if s.kind == "ramp" else float(s.lo)
			return {index = i, step = s, step_t = t - start, remaining = start + d - t, frac = frac,
				cadence = int(s.get("cadence", 0)), done = false, free = s.kind == "free"}
		start += d
	return {index = steps.size(), step = {}, step_t = 0.0, remaining = 0.0, frac = 0.0, cadence = 0, done = true, free = true}


## Highest target in the workout (for graph scaling).
func peak_frac() -> float:
	var m := 0.0
	for s in steps:
		m = maxf(m, maxf(float(s.lo), float(s.hi)))
	return m


# --- Another length ----------------------------------------------------------------

## The same workout for about `to` minutes. Intervals keep their length and power, or it
## would be another training: there are more or fewer rounds of them, and the easy riding
## before, between and after makes up the rest. Comes as near to `to` as that allows.
func resized(to: int) -> Workout:
	var own := roundi(total_duration() / 60.0)
	if is_ramp_test or to <= 0 or to == own:
		return self
	var r := rounds_in(steps)
	if r.is_empty():
		r = {from = steps.size(), size = 0, rounds = 0, more = 0, last_hard = false}
	var tail: int = r.from + r.size * r.rounds
	var before := steps.slice(0, r.from)
	var after := steps.slice(tail + r.more)
	var easy := _easy_time(before, r.size > 0) + _easy_time(after, r.size > 0)
	var fixed := _time(before) + _time(after) + _time(steps.slice(tail, tail + r.more)) - easy
	var per_round := _time(steps.slice(r.from, r.from + r.size))
	var target := to * 60.0
	var rounds: int = r.rounds
	var stretch := 1.0
	var least := INF
	for n in range(0 if r.last_hard else mini(1, r.rounds), r.rounds * 2 + 2 if r.size > 0 else 1):
		var k := clampf((target - fixed - n * per_round) / easy, 1.0 / STRETCH, STRETCH) if easy > 0.0 else 1.0
		var off := absf(fixed + n * per_round + easy * k - target) + absf(log(k))      # the length first, then the gentlest change
		if off < least:
			least = off
			rounds = n
			stretch = k
	var w := Workout.new()
	w.id = id
	w.description = description
	w.figures = figures
	w.minutes = to
	_add_stretched(w, before, stretch, r.size > 0)
	for n in rounds:
		w.steps.append_array(steps.slice(r.from, r.from + r.size))
	w.steps.append_array(steps.slice(tail, tail + r.more))
	_add_stretched(w, after, stretch, r.size > 0)
	w._even_out(fixed + rounds * per_round + easy * stretch)
	w.name = _renamed(own, roundi(w.total_duration() / 60.0), r.rounds + int(r.last_hard), rounds + int(r.last_hard))
	return w


## The shortest and the longest that resized() can make of it, half to twice as long at most.
func minutes_range() -> Vector2i:
	var own := roundi(total_duration() / 60.0)
	return Vector2i(mini(own, ceili(resized(ceili(own / 2.0)).total_duration() / 60.0 - 0.01)),
		maxi(own, floori(resized(own * 2).total_duration() / 60.0 + 0.01)))


## What repeats in a list of steps: `rounds` times `size` steps from `from` on, and then the
## first `more` of them once again; `last_hard` = that rest has the round's hardest step.
## Read from the steps, as imported files do not say it. {} = nothing repeats.
static func rounds_in(list: Array[Dictionary]) -> Dictionary:
	var best := {}
	var longest := 0.0
	for size in range(2, mini(MOST_IN_ROUND, list.size() - 1) + 1):
		var run := 0
		for k in range(size, list.size() + 1):
			if k < list.size() and _same(list[k - size], list[k]):
				run += 1
				continue
			var all := run + size
			if run >= size or (run == 1 and size == 2):      # two whole rounds, or work, rest, work
				var t := _time(list.slice(k - all, k))
				if t > longest + 0.5:
					longest = t
					best = {from = k - all, size = size, rounds = all / size, more = all % size}
			run = 0
	if not best.is_empty():
		var hardest := 0
		for i: int in best.size:
			if _effort(list[best.from + i]) > _effort(list[best.from + hardest]):
				hardest = i
		best.last_hard = hardest < best.more
	return best


static func _same(a: Dictionary, b: Dictionary) -> bool:
	return a.kind == b.kind and absf(a.duration - b.duration) < 0.5 and absf(a.lo - b.lo) < 0.005 and absf(a.hi - b.hi) < 0.005 \
		and int(a.get("cadence", 0)) == int(b.get("cadence", 0))


## A short step without a target is a sprint.
static func _effort(s: Dictionary) -> float:
	return (2.0 if float(s.duration) < 120.0 else 0.0) if s.kind == "free" else maxf(float(s.lo), float(s.hi))


static func _time(list: Array[Dictionary]) -> float:
	var t := 0.0
	for s in list:
		t += float(s.duration)
	return t


## Easy riding, which may be longer or shorter. In a workout without rounds, a long
## steady block below the threshold too: there is nothing else to change.
static func _is_easy(s: Dictionary, has_rounds: bool) -> bool:
	if float(s.duration) < 60.0:
		return false
	if s.kind == "ramp":
		return _effort(s) <= EASY + 0.1      # warming up ends a little higher
	return _effort(s) <= EASY or (not has_rounds and float(s.duration) >= 600.0 and _effort(s) <= 0.9)


static func _easy_time(list: Array[Dictionary], has_rounds: bool) -> float:
	var t := 0.0
	for s in list:
		if _is_easy(s, has_rounds):
			t += float(s.duration)
	return t


static func _add_stretched(w: Workout, list: Array[Dictionary], by: float, has_rounds: bool) -> void:
	for s in list:
		var c := s.duplicate()
		if _is_easy(s, has_rounds):
			c.duration = maxf(30.0, snappedf(float(s.duration) * by, 30.0))
			c.stretched = true
		w.steps.append(c)


## Half minutes are easier to read; what rounding to them lost goes to the longest easy step.
func _even_out(total: float) -> void:
	var most: Dictionary = {}
	for s in steps:
		if s.has("stretched"):
			s.erase("stretched")
			if most.is_empty() or float(s.duration) > float(most.duration):
				most = s
	if not most.is_empty():
		most.duration = maxf(30.0, float(most.duration) + total - total_duration())


## "Sweet spot 3 × 10" with four rounds is "Sweet spot 4 × 10", "Foundation 45" for an
## hour "Foundation 60".
func _renamed(own: int, now: int, rounds: int, new_rounds: int) -> String:
	var count := RegEx.create_from_string("\\b%d(\\s*[x×]\\s*\\d)" % rounds)
	if count.search(name) != null:
		return count.sub(name, "%d$1" % new_rounds)
	return RegEx.create_from_string("\\b%d$" % own).sub(name, str(now))


static func _step(kind: String, duration: float, lo: float, hi := -1.0, cadence := 0, text := "") -> Dictionary:
	return {kind = kind, duration = duration, lo = lo, hi = lo if hi < 0.0 else hi, cadence = cadence, text = text}


## Own JSON format: {"name": {"en":..,"de":..}, "description": {..}, "steps": [...]}
## where a step is [kind, minutes, lo%, hi%?, cadence?, text?] or {"repeat": n, "steps": [...]}.
static func from_json(file_id: String, data: Dictionary, lang: String) -> Workout:
	var w := Workout.new()
	w.id = file_id
	w.name = _localised(data.get("name", file_id), lang)
	w.description = _localised(data.get("description", ""), lang)
	w.figures = _parse_figures(data.get("figures", []))
	w.is_ramp_test = bool(data.get("ramp_test", false))
	_append_json_steps(w, data.get("steps", []), lang)
	return w


static func _localised(v: Variant, lang: String) -> String:
	if v is Dictionary:
		return str(v.get(lang, v.get("en", "")))
	return str(v)


static func _parse_figures(v: Variant) -> Array[int]:
	var out: Array[int] = []
	if v is Array:
		for item: Variant in v:
			if item is String:
				var s := (item as String).strip_edges().to_lower()
				if s in ["male", "figure_male"]:
					out.append(0)
				elif s in ["female", "figure_female"]:
					out.append(1)
			else:
				out.append(int(item))
	return out


## True when an optional figure filter allows `figure` (negative = unfiltered).
static func allowed_for_figure(allowed: Array[int], figure: int) -> bool:
	return figure < 0 or allowed.is_empty() or allowed.has(figure)


static func _append_json_steps(w: Workout, list: Array, lang := "en") -> void:
	for e: Variant in list:
		if e is Dictionary and e.has("repeat"):
			for k in int(e.repeat):
				_append_json_steps(w, e.steps, lang)
		elif e is Array:
			var kind := str(e[0])
			var minutes := float(e[1])
			var lo := float(e[2]) / 100.0 if e.size() > 2 else 0.5
			var hi := float(e[3]) / 100.0 if e.size() > 3 and kind == "ramp" else lo
			var cad := int(e[4]) if e.size() > 4 else 0
			var cue := _localised(e[5], lang) if e.size() > 5 else ""
			w.steps.append(_step(kind, minutes * 60.0, lo, hi, cad, cue))


## Parse the common XML workout format (.zwo). Unknown elements are skipped.
static func from_zwo(path: String) -> Workout:
	var xml := XMLParser.new()
	if xml.open(path) != OK:
		return null
	var w := Workout.new()
	w.id = "file:" + path
	w.name = path.get_file().get_basename()
	var in_tag := ""
	while xml.read() == OK:
		var nt := xml.get_node_type()
		if nt == XMLParser.NODE_ELEMENT:
			var tag := xml.get_node_name().to_lower()
			var a := func(key: String, def := 0.0) -> float:
				for i in xml.get_attribute_count():
					if xml.get_attribute_name(i).to_lower() == key.to_lower():
						return float(xml.get_attribute_value(i))
				return def
			var cad := int(a.call("Cadence", 0.0))
			match tag:
				"name", "description":
					in_tag = tag
				"warmup", "cooldown", "ramp":
					w.steps.append(_step("ramp", a.call("Duration"), a.call("PowerLow", 0.5), a.call("PowerHigh", 0.75), cad))
				"steadystate":
					w.steps.append(_step("steady", a.call("Duration"), a.call("Power", a.call("PowerLow", 0.6)), -1.0, cad))
				"intervalst":
					for k in int(a.call("Repeat", 1.0)):
						w.steps.append(_step("steady", a.call("OnDuration"), a.call("OnPower", a.call("PowerOnLow", 1.0)), -1.0, int(a.call("Cadence", 0.0))))
						w.steps.append(_step("steady", a.call("OffDuration"), a.call("OffPower", a.call("PowerOffLow", 0.5)), -1.0, int(a.call("CadenceResting", 0.0))))
				"freeride", "maxeffort":
					w.steps.append(_step("free", a.call("Duration"), 0.0))
		elif nt == XMLParser.NODE_TEXT and in_tag != "":
			var txt := xml.get_node_data().strip_edges()
			if txt != "":
				if in_tag == "name":
					w.name = txt
				else:
					w.description = txt
		elif nt == XMLParser.NODE_ELEMENT_END:
			in_tag = ""
	return w if not w.steps.is_empty() else null


static func user_dir() -> String:
	if OS.has_feature("android"):      # apps may not read the shared folders
		return "user://workouts"
	return OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("Indora").path_join("Workouts")


## Copies a workout file into the user's folder, told apart by its contents: a
## file from Android's picker has no usable name.
static func import_file(path: String, folder := user_dir(), called := "") -> bool:
	var source := FileAccess.open(path, FileAccess.READ)
	if source == null or source.get_length() > 1 << 20:
		return false
	var bytes := source.get_buffer(source.get_length())
	var text := bytes.get_string_from_utf8()
	var ext := ""
	if text.contains("<workout_file"):
		ext = "zwo"
	elif text.contains("[COURSE DATA]"):
		ext = "erg" if text.to_upper().contains("MINUTES WATTS") else "mrc"
	if ext == "":
		return false
	DirAccess.make_dir_recursive_absolute(folder)
	var name := (called if called != "" else path.get_file()).get_basename().validate_filename()
	if name == "" or name.is_valid_int():
		name = "workout-%d" % int(Time.get_unix_time_from_system())
	var target := folder.path_join(name + "." + ext)
	var out := FileAccess.open(target, FileAccess.WRITE)
	if out == null:
		return false
	out.store_buffer(bytes)
	out.close()
	var read := from_zwo(target) if ext == "zwo" else from_course(target)
	if read == null:
		DirAccess.remove_absolute(target)
	return read != null


## Text course files: .mrc (MINUTES PERCENT) and .erg (MINUTES WATTS, converted
## with the file's FTP line or the rider's FTP). Points are joined linearly.
static func from_course(path: String, rider_ftp := 200) -> Workout:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var w := Workout.new()
	w.id = "file:" + path
	w.name = path.get_file().get_basename()
	var watts := path.to_lower().ends_with(".erg")
	var ftp := float(rider_ftp)
	var in_data := false
	var pts: Array[Vector2] = []
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		var up := line.to_upper()
		if up.begins_with("[COURSE DATA]"):
			in_data = true
		elif up.begins_with("[END COURSE DATA]"):
			in_data = false
		elif up.begins_with("[COURSE TEXT]"):
			in_data = false
		elif not in_data and "=" in line:
			var kv := line.split("=", true, 1)
			var key := kv[0].strip_edges().to_upper()
			var val := kv[1].strip_edges()
			if key == "FTP" and val.is_valid_float():
				ftp = float(val)
			elif key == "DESCRIPTION":
				w.description = val
			elif key == "FILE NAME" and val != "":
				w.name = val.get_basename()
		elif not in_data and up.contains("PERCENT"):
			watts = false
		elif not in_data and up.contains("WATTS"):
			watts = true
		elif in_data and line != "":
			var parts := line.split_floats("\t" if "\t" in line else " ", false)
			if parts.size() >= 2:
				pts.append(Vector2(parts[0], parts[1]))
	for i in range(1, pts.size()):
		var a := pts[i - 1]
		var b := pts[i]
		var dur := (b.x - a.x) * 60.0
		if dur < 0.5:
			continue
		var lo := a.y / (ftp if watts else 100.0)
		var hi := b.y / (ftp if watts else 100.0)
		w.steps.append(_step("steady" if absf(hi - lo) < 0.005 else "ramp", dur, lo, hi))
	return w if not w.steps.is_empty() else null


## Training plans (res://plans): {id, name, description, weeks: [[workout id, ...], ...], figures}
## When `figure >= 0`, only plans allowed for that RiderProfile.figure are returned.
static func plans(lang: String, figure := -1) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var names: Array = []
	for f in DirAccess.get_files_at("res://plans/"):
		var n := f.trim_suffix(".remap")
		if n.ends_with(".json") and not names.has(n):
			names.append(n)
	names.sort()
	for f: String in names:
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://plans/" + f))
		if data is Dictionary:
			var figs := _parse_figures(data.get("figures", []))
			if not allowed_for_figure(figs, figure):
				continue
			out.append({id = f.get_basename().substr(3), name = _localised(data.get("name", f), lang),
				description = _localised(data.get("description", ""), lang), weeks = data.get("weeks", []), figures = figs})
	return out


## Built-in workouts first (file order), then the user's files (.zwo, .mrc, .erg).
## When `figure >= 0`, built-in workouts restricted to other rider figures are omitted.
static func library(lang: String, rider_ftp := 200, figure := -1) -> Array[Workout]:
	var out: Array[Workout] = []
	var files := DirAccess.get_files_at(BUILTIN_DIR)
	var names: Array = []
	for f in files:
		var n := f.trim_suffix(".remap")
		if n.ends_with(".json") and not names.has(n):
			names.append(n)
	names.sort()
	for f: String in names:
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(BUILTIN_DIR + f))
		if data is Dictionary:
			var w := from_json(f.get_basename().substr(3) if f.substr(2, 1) == "_" else f.get_basename(), data, lang)
			if allowed_for_figure(w.figures, figure):
				out.append(w)
	var ud := user_dir()
	if DirAccess.dir_exists_absolute(ud):
		for f in DirAccess.get_files_at(ud):
			var low := f.to_lower()
			var w: Workout = null
			if low.ends_with(".zwo"):
				w = from_zwo(ud.path_join(f))
			elif low.ends_with(".mrc") or low.ends_with(".erg"):
				w = from_course(ud.path_join(f), rider_ftp)
			if w:
				out.append(w)
	return out
