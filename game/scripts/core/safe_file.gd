# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name SafeFile
extends RefCounted
## Files the rider would miss: rides, ghosts, profile, settings. A new version is written
## aside and takes the old one's place once it is whole, and the old one stays as ".bak".
## So a crash or a power cut costs the last change at most.

static var _damaged := {}      # paths of files that could not be read


## Replaces the text of a file. False when it could not be written; the old one is
## still there then.
static func store(path: String, text: String) -> bool:
	var aside := path + ".tmp"
	if not _write(aside, text):
		DirAccess.remove_absolute(aside)
		return false
	if FileAccess.file_exists(path):      # a damaged one must not push out a good spare
		DirAccess.rename_absolute(path, path + (".damaged" if _damaged.erase(path) else ".bak"))
	if DirAccess.rename_absolute(aside, path) == OK:
		return true
	var written := _write(path, text)      # another program holds the file: write into it
	if written:
		DirAccess.remove_absolute(aside)
	return written


## What `parse` makes of a file's text, or of its spares when it returns null for a
## damaged one. Null when there is nothing to read.
static func read(path: String, parse: Callable) -> Variant:
	if not FileAccess.file_exists(path) and not FileAccess.file_exists(path + ".tmp"):
		return null        # never written, or deleted on purpose
	for p: String in [path, path + ".tmp", path + ".bak"]:
		if not FileAccess.file_exists(p):
			continue
		var data: Variant = parse.call(FileAccess.get_file_as_string(p))
		if data != null:
			return data
		push_warning("%s is damaged" % p.get_file())
		if p == path:
			_damaged[path] = true
	return null


## A JSON object with a list under `key`; empty when there is none.
static func read_json(path: String, key: String) -> Dictionary:
	var data: Variant = read(path, func(text: String) -> Variant:
		var json := JSON.new()
		return json.data if json.parse(text) == OK and json.data is Dictionary and json.data.get(key) is Array else null)
	return data if data != null else {}


static func read_config(path: String) -> ConfigFile:
	return read(path, func(text: String) -> ConfigFile:
		var cfg := ConfigFile.new()
		return cfg if cfg.parse(text) == OK and not cfg.get_sections().is_empty() else null)


static func _write(path: String, text: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.flush()
	return f.get_error() == OK
