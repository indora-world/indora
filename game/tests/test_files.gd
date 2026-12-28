# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Rides, ghosts, profile and settings when the game or the computer stops while a file
## is written.
##   godot --headless --path game -s res://tests/test_files.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

const FOLDER := "user://test_files"

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_clear()
	_test_history()
	_test_ghost()
	_test_profile()
	_test_settings()
	_clear()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _clear() -> void:
	DirAccess.make_dir_recursive_absolute(FOLDER)
	for f in DirAccess.get_files_at(FOLDER):
		DirAccess.remove_absolute(FOLDER.path_join(f))


func _text(path: String) -> String:
	return FileAccess.get_file_as_string(path)


func _put(path: String, text: String) -> void:
	FileAccess.open(path, FileAccess.WRITE).store_string(text)


## What a write that was cut off leaves behind.
func _cut(path: String) -> void:
	var text := _text(path)
	_put(path, text.left(text.length() / 2))


func _history(path: String, rides := 0) -> RideHistory:
	var h := RideHistory.new()
	h.path = path
	h.load_history()
	for i in rides:
		h.rides.append({date = 1000.0 + h.rides.size(), kj = 100})
		h.save_history()
	return h


func _test_history() -> void:
	var path := FOLDER + "/history.json"
	check("no file: an empty history", _history(path).rides.is_empty())
	_history(path, 30)
	check("30 rides are saved", _history(path).rides.size() == 30)
	_cut(path)
	check("a cut-off file costs the last change only", _history(path).rides.size() == 29, str(_history(path).rides.size()))
	_history(path, 1)
	check("... also after the next ride", _history(path).rides.size() == 30, str(_history(path).rides.size()))
	check("... and the damaged file is kept", FileAccess.file_exists(path + ".damaged"))
	_put(path, "")
	check("the same for an empty file", _history(path).rides.size() == 29, str(_history(path).rides.size()))
	_history(path, 1)
	# Stopped while the new version was being written aside ...
	_put(path + ".tmp", _text(path).left(100))
	check("a half-written new version is left alone", _history(path).rides.size() == 30, str(_history(path).rides.size()))
	# ... and between taking the old one away and putting the new one in its place.
	DirAccess.rename_absolute(path, path + ".tmp")
	check("a finished one counts", _history(path).rides.size() == 30, str(_history(path).rides.size()))
	_history(path, 1)
	_put(path, '{"rides": [null, {"date": 5.0}], "achievements": [], "active_plan": null, "secrets": {"ufo": 1.0}}')
	var h := _history(path)
	check("parts of another kind are left out, the rest counts", h.rides.size() == 1 and h.secrets.has("ufo") and h.active_plan.is_empty(), str(h.rides))
	DirAccess.remove_absolute(path)
	check("a file deleted on purpose stays deleted", _history(path).rides.is_empty())


func _test_ghost() -> void:
	const ROUTE := "test_files"
	var path := GhostRider.DIR + ROUTE + ".json"
	for best: float in [90.0, 80.0]:
		GhostRider.save_for(ROUTE, PackedFloat32Array([0.0, 40.0, best]))
	check("the ghost is saved", GhostRider.load_for(ROUTE) == PackedFloat32Array([0.0, 40.0, 80.0]))
	_cut(path)
	check("a cut-off ghost gives the one before", GhostRider.load_for(ROUTE) == PackedFloat32Array([0.0, 40.0, 90.0]), str(GhostRider.load_for(ROUTE)))
	for p: String in [path, path + ".bak"]:
		DirAccess.remove_absolute(p)
	check("no ghost, no times", GhostRider.load_for(ROUTE).is_empty())


func _test_profile() -> void:
	var path := FOLDER + "/profile.cfg"
	var p := RiderProfile.new()
	p.rider_name = "Test"
	p.ftp = 260
	p.weight = 71.5
	p.save_profile(path)
	p.ftp = 265
	p.save_profile(path)
	var q := RiderProfile.new()
	q.load_profile(path)
	check("the profile is saved", q.exists and q.ftp == 265 and q.weight == 71.5)
	_put(path, _text(path).left(_text(path).find("Color(") + 8))
	q = RiderProfile.new()
	q.load_profile(path)
	check("a cut-off profile costs the last change only", q.exists and q.rider_name == "Test" and q.ftp == 260 and q.weight == 71.5, "%s, %d W" % [q.rider_name, q.ftp])


func _test_settings() -> void:
	var path := FOLDER + "/settings.cfg"
	var s: Node = load("res://scripts/core/settings.gd").new()
	s.units = "mi"
	s.save_settings(path)
	s.save_settings(path)
	s.free()
	_put(path, "")
	s = load("res://scripts/core/settings.gd").new()
	s.load_settings(path)
	check("an empty settings file costs the last change only", s.units == "mi", s.units)
	s.free()
