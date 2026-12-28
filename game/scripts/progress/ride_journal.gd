# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideJournal
extends RefCounted
## The ride in progress on disk (user://ride_journal.jsonl), so that a crash or a
## power cut does not lose it. One JSON object per line: a header, then every
## INTERVAL seconds the samples since the last line and the state of the ride.
## A line cut off by a crash is ignored, and so is everything after it.
##
## A ride read back is a Dictionary: {header, state, saved, stats: [[watts, bpm,
## rpm, target]], track: [[time, m, m/s, altitude, watts, rpm, bpm, x, z, break]],
## ghost: [s], ghost_laps: {route: [s]}}.

const PATH := "user://ride_journal.jsonl"
const VERSION := 1
const INTERVAL := 10.0
const MIN_SECONDS := 10        # less than this cannot be saved (see SummaryScreen)

var path := PATH
var enabled := true            # off in tests and with --sim
var writing := false           # this run of the game owns the file

var _since := 0.0
var _track: Array = []         # recorder samples not yet on disk
var _stats_done := 0
var _ghost_done := 0
var _lap := 0.0                # lap_start of the ghost on disk
var _best := {}                # route id -> time of the best lap on disk
var _break := false            # the next sample follows a jump


## Starts the file for a new ride, or again for a ride read back.
func begin(header: Dictionary, ride: Dictionary = {}) -> void:
	writing = false
	_since = 0.0
	_track = []
	_stats_done = 0
	_ghost_done = 0
	_lap = 0.0
	_best = {}
	_break = false
	if not enabled:
		return
	var lines := JSON.stringify(header.merged({v = VERSION}, true)) + "\n"
	if not ride.is_empty():
		lines += JSON.stringify({stats = ride.stats, track = ride.track, ghost = ride.ghost,
			ghost_laps = ride.ghost_laps, state = ride.state}) + "\n"
		if ride.saved:
			lines += JSON.stringify({saved = true}) + "\n"
		_stats_done = (ride.stats as Array).size()
		_ghost_done = (ride.ghost as Array).size()
		_lap = _num(ride.state.get("lap_start"))
		for id: String in ride.ghost_laps:
			_best[id] = float(ride.ghost_laps[id][-1])
	# Written aside and renamed: the old file stays whole until the new one is.
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(lines)
	f.close()
	writing = DirAccess.rename_absolute(tmp, path) == OK


## One recorder sample, as given to RideRecorder.add_sample.
func add_sample(sample: Array) -> void:
	if writing:
		_track.append(sample + [int(_break)])
		_break = false


## The rider jumps to another place, see RideRecorder.mark_break.
func mark_break() -> void:
	_break = true


## True when INTERVAL seconds have passed since the last line.
func due(delta: float) -> bool:
	if not writing:
		return false
	_since += delta
	return _since >= INTERVAL


## `ghost`: the lap being ridden. `ghost_laps`: the best of this ride, by route.
func write(stats: RideStats, ghost: PackedFloat32Array, ghost_laps: Dictionary, state: Dictionary) -> void:
	if not writing:
		return
	_since = 0.0
	var samples: Array = []
	for i in range(_stats_done, stats.power.size()):
		samples.append([stats.power[i], stats.hr[i], stats.cadence[i], stats.asked[i]])
	var lap := _num(state.get("lap_start"))
	if lap != _lap or ghost.size() < _ghost_done:     # a new lap started
		_ghost_done = 0
		_lap = lap
	var new_laps := {}
	for id: String in ghost_laps:
		var times: PackedFloat32Array = ghost_laps[id]
		if not times.is_empty() and _best.get(id) != times[-1]:
			new_laps[id] = Array(times)
			_best[id] = times[-1]
	_append({stats = samples, track = _track, ghost = Array(ghost.slice(_ghost_done)),
		ghost_from = _ghost_done, ghost_laps = new_laps, state = state})
	_stats_done = stats.power.size()
	_ghost_done = ghost.size()
	_track = []


## The ride is in the history: a recovery must not add it a second time.
func mark_saved() -> void:
	if writing:
		_append({saved = true})


## Stops writing and leaves the file, for another try at the next start.
func keep() -> void:
	writing = false


## The ride was saved or discarded. Leaves a ride waiting for recovery alone.
func close() -> void:
	if writing:
		discard()
	writing = false


func discard() -> void:
	writing = false
	for p: String in [path, path + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


func _append(line: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.READ_WRITE)
	if f == null:
		return
	f.seek_end()
	f.store_string(JSON.stringify(line) + "\n")
	f.close()
	if ClassDB.class_exists("RideRecorder"):
		ClassDB.class_call_static("RideRecorder", "sync_to_disk", ProjectSettings.globalize_path(path))


## The ride left behind, or {} when there is none worth offering. Never fails on
## a damaged file.
func pending() -> Dictionary:
	if writing or not enabled or not FileAccess.file_exists(path):
		return {}
	var ride := read(path)
	if ride.is_empty() or (ride.stats as Array).size() < MIN_SECONDS:
		return {}
	return ride


static func read(file: String) -> Dictionary:
	var f := FileAccess.open(file, FileAccess.READ)
	if f == null:
		return {}
	var header: Variant = _parse(f.get_line())
	if not (header is Dictionary and int(_num(header.get("v"))) == VERSION and header.get("route") is String):
		return {}
	var ride := {header = header, state = {}, saved = false, stats = [], track = [], ghost = [], ghost_laps = {}}
	while not f.eof_reached():
		var line: Variant = _parse(f.get_line())
		if not line is Dictionary:
			break
		if line.get("saved") == true:
			ride.saved = true
			continue
		if not (_rows(line.get("stats"), 4) and _rows(line.get("track"), 10) and line.get("ghost") is Array
				and _rows((line.get("ghost_laps") as Dictionary).values() if line.get("ghost_laps") is Dictionary else null) and line.get("state") is Dictionary):
			break
		ride.stats.append_array(line.stats)
		ride.track.append_array(line.track)
		var from := int(_num(line.get("ghost_from")))
		ride.ghost = (ride.ghost as Array).slice(0, from) + line.ghost
		ride.ghost_laps.merge(line.ghost_laps, true)
		ride.state = line.state
	return ride


static func _parse(text: String) -> Variant:
	var json := JSON.new()     # quiet about a cut-off line, unlike parse_string
	return json.data if text != "" and json.parse(text) == OK else null


static func _num(v: Variant) -> float:
	return float(v) if v is float or v is int else 0.0


## Whether v is a list of lists of numbers, each `width` long (0: any length but none).
static func _rows(v: Variant, width := 0) -> bool:
	if not v is Array:
		return false
	for row: Variant in v:
		if not (row is Array and (row.size() == width or width == 0 and not row.is_empty())):
			return false
		for x: Variant in row:
			if not (x is float or x is int):
				return false
	return true


## The statistics of a ride read back.
static func stats_of(ride: Dictionary) -> RideStats:
	var s := RideStats.new()
	s.restore(ride.stats, _num(ride.state.get("work_j")))
	return s


static func ghost_laps_of(ride: Dictionary) -> Dictionary:
	var out := {}
	for id: String in ride.ghost_laps:
		out[id] = PackedFloat32Array(ride.ghost_laps[id])
	return out


## A RideRecorder filled with the ride's samples, or null without the extension.
static func recorder_of(ride: Dictionary) -> RefCounted:
	if not ClassDB.class_exists("RideRecorder"):
		return null
	var r: RefCounted = ClassDB.instantiate("RideRecorder")
	for s: Array in ride.track:
		if s[9]:
			r.mark_break()
		r.add_sample(float(s[0]), float(s[1]), float(s[2]), float(s[3]), int(s[4]), float(s[5]), int(s[6]), float(s[7]), float(s[8]))
	return r
