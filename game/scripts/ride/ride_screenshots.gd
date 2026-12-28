# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideScreenshots
extends RefCounted
## Collects ride screenshots (automatic peak-power moments and user hotkey
## captures) and saves them alongside the ride's FIT file.
##
## Automatic captures keep at most one screenshot per 20 minutes of riding
## (the highest-power moment in each 20-minute window). User-triggered
## screenshots are unlimited.

const AUTO_WINDOW_SEC := 1200.0
const AUTO_MIN_ELAPSED_SEC := 10.0
const AUTO_MIN_POWER_W := 20.0
const AUTO_COOLDOWN_SEC := 5.0

var _auto_buckets: Dictionary = {}   # int bucket -> {image: Image, power_w: float, elapsed_s: float}
var _manual: Array[Dictionary] = []  # [{image: Image, elapsed_s: float}]
var _last_auto_elapsed := -1e9


func clear() -> void:
	_auto_buckets.clear()
	_manual.clear()
	_last_auto_elapsed = -1e9


func auto_count() -> int:
	return _auto_buckets.size()


func manual_count() -> int:
	return _manual.size()


func total_count() -> int:
	return _auto_buckets.size() + _manual.size()


## Considers capturing an automatic peak-power screenshot for the current
## 20-minute riding window. Replaces the window's stored image whenever power
## sets a new peak after the short capture cooldown.
func maybe_capture_auto(elapsed_s: float, power_w: float, capture_fn: Callable) -> bool:
	if elapsed_s < AUTO_MIN_ELAPSED_SEC or power_w < AUTO_MIN_POWER_W:
		return false
	if elapsed_s - _last_auto_elapsed < AUTO_COOLDOWN_SEC:
		return false
	var bucket := int(floor(elapsed_s / AUTO_WINDOW_SEC))
	if _auto_buckets.has(bucket) and power_w <= float(_auto_buckets[bucket].power_w):
		return false
	var img := _grab(capture_fn)
	if img == null:
		return false
	_auto_buckets[bucket] = {image = img, power_w = power_w, elapsed_s = elapsed_s}
	_last_auto_elapsed = elapsed_s
	return true


## Captures a user-triggered screenshot. Never capped by the automatic limit.
func capture_manual(elapsed_s: float, capture_fn: Callable) -> bool:
	var img := _grab(capture_fn)
	if img == null:
		return false
	_manual.append({image = img, elapsed_s = elapsed_s})
	return true


## Saves the captured screenshots as PNGs next to `fit_path`, ordered by ride time:
## all of them, or only those taken `by_hand` when the ride itself is not saved.
## Returns the list of saved file paths.
func save_alongside(fit_path: String, by_hand := false) -> PackedStringArray:
	var out := PackedStringArray()
	var entries: Array[Dictionary] = []
	for b: int in _auto_buckets if not by_hand else {}:
		var e: Dictionary = _auto_buckets[b]
		entries.append({image = e.image, elapsed_s = float(e.elapsed_s), kind = 0})
	for e: Dictionary in _manual:
		entries.append({image = e.image, elapsed_s = float(e.elapsed_s), kind = 1})
	if fit_path == "" or entries.is_empty():
		return out
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if not is_equal_approx(a.elapsed_s, b.elapsed_s):
			return a.elapsed_s < b.elapsed_s
		return int(a.kind) < int(b.kind)
	)
	var dir := fit_path.get_base_dir()
	if dir != "":
		DirAccess.make_dir_recursive_absolute(dir)
	var base := fit_path.get_basename()
	for i in entries.size():
		var path := "%s.png" % base if entries.size() == 1 else "%s_%02d.png" % [base, i + 1]
		var img: Image = entries[i].image
		if img.save_png(path) == OK:
			out.append(path)
	return out


static func _grab(capture_fn: Callable) -> Image:
	if not capture_fn.is_valid():
		return null
	var raw: Variant = capture_fn.call()
	if not (raw is Image):
		return null
	var img := raw as Image
	if img.is_empty():
		return null
	if img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGB8)
	return img
