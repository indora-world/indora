# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name AudioOutputControl
extends Node
## Cross-platform OS audio output device discovery and switching.
## Runs OS subprocess queries on demand via a background worker thread (never
## polling on a timer) and falls back to Godot's AudioServer output device list
## when no OS-level sink switcher is available.

signal devices_updated(devices: Array)
signal switch_failed(message: String)

var enabled := true
var devices: Array[Dictionary] = []
var last_error := ""

var _backend := ""           # main-thread only: "pactl", "wpctl", "switch_audio", "win_probe", "win_audiodevice", "godot_audio", ""
var _switch_audio_bin := ""
var _thread: Thread
var _mtx := Mutex.new()
var _stop := false
var _cmd_queue: Array[Array] = []
var _poll_now := false
var _dirty := false
var _shared_backend := ""
var _shared_devices: Array = []
var _shared_switch_failed := false
var _shared_switched_os := false


func _ready() -> void:
	_backend = _detect_backend()
	if not enabled or _backend == "":
		return
	if _backend == "godot_audio":
		_refresh_godot_devices()
	else:
		_start_worker()


func _exit_tree() -> void:
	_stop_worker()


func is_available() -> bool:
	return enabled and _backend != ""


func backend_name() -> String:
	match _backend:
		"pactl": return "PulseAudio / PipeWire"
		"wpctl": return "PipeWire"
		"switch_audio": return "CoreAudio"
		"win_audiodevice": return "Windows Audio"
		"godot_audio": return "AudioServer"
		_: return ""


func request_refresh() -> void:
	if not is_available():
		return
	if _backend == "godot_audio":
		_refresh_godot_devices()
		return
	_mtx.lock()
	_poll_now = true
	_mtx.unlock()


func select_device(device_id: String) -> void:
	if not is_available() or device_id == "":
		return
	last_error = ""
	if _backend == "godot_audio":
		var raw := AudioServer.get_output_device_list()
		if device_id in Array(raw):
			AudioServer.output_device = device_id
			_refresh_godot_devices()
		else:
			last_error = tr("MUSIC_AUDIO_SWITCH_ERR")
			switch_failed.emit(last_error)
		return
	_mtx.lock()
	_cmd_queue.append(["select", device_id])
	_poll_now = true
	_mtx.unlock()


func _process(_delta: float) -> void:
	_mtx.lock()
	if not _dirty:
		_mtx.unlock()
		return
	var shared_backend := _shared_backend
	var devs: Array[Dictionary] = []
	for d: Variant in _shared_devices:
		if d is Dictionary:
			devs.append((d as Dictionary).duplicate())
	var failed := _shared_switch_failed
	var switched_os := _shared_switched_os
	_shared_switch_failed = false
	_shared_switched_os = false
	_dirty = false
	_mtx.unlock()
	if shared_backend != "" and shared_backend != _backend:
		_backend = shared_backend
	if _backend == "godot_audio":
		_stop_worker()
		_refresh_godot_devices()
		return
	if switched_os and AudioServer.output_device != "Default":
		AudioServer.output_device = "Default"
	devices = devs
	devices_updated.emit(devices)
	if failed:
		last_error = tr("MUSIC_AUDIO_SWITCH_ERR")
		switch_failed.emit(last_error)


func _refresh_godot_devices() -> void:
	devices = normalize_godot_devices(AudioServer.get_output_device_list(), AudioServer.output_device)
	devices_updated.emit(devices)


func _start_worker() -> void:
	if _thread != null:
		return
	_mtx.lock()
	_stop = false
	_poll_now = true
	_shared_backend = _backend
	_mtx.unlock()
	_thread = Thread.new()
	_thread.start(_worker_loop)


func _stop_worker() -> void:
	if _thread == null:
		return
	_mtx.lock()
	_stop = true
	_mtx.unlock()
	_thread.wait_to_finish()
	_thread = null


func _worker_loop() -> void:
	_mtx.lock()
	var backend := _shared_backend
	_mtx.unlock()
	while true:
		_mtx.lock()
		var should_stop := _stop
		var cmds := _cmd_queue.duplicate()
		_cmd_queue.clear()
		var want_poll := _poll_now
		_poll_now = false
		_mtx.unlock()
		if should_stop:
			return
		if backend == "win_probe":
			backend = "win_audiodevice" if _probe_win_audiodevice() else "godot_audio"
			_mtx.lock()
			_shared_backend = backend
			if backend == "godot_audio":
				_dirty = true
				_mtx.unlock()
				return
			_mtx.unlock()
			want_poll = true
		var did_cmd := false
		var switch_ok := true
		var did_switch := false
		for c: Array in cmds:
			if str(c[0]) == "select":
				did_cmd = true
				did_switch = true
				if not _switch_os(backend, str(c[1])):
					switch_ok = false
		if did_cmd or want_poll:
			if did_cmd:
				OS.delay_msec(80)
			var devs := _poll_os(backend)
			_mtx.lock()
			_shared_devices = devs
			if did_switch:
				if switch_ok:
					_shared_switched_os = true
				else:
					_shared_switch_failed = true
			_dirty = true
			_mtx.unlock()
		OS.delay_msec(80)


func _detect_backend() -> String:
	if DisplayServer.get_name() == "headless":
		return ""
	var os_name := OS.get_name()
	if os_name == "Android" or os_name == "iOS":
		return ""     # the phone routes its sound itself
	if os_name == "Linux" or os_name == "FreeBSD":
		if _has_bin("pactl"):
			return "pactl"
		if _has_bin("wpctl"):
			return "wpctl"
		return "godot_audio"
	elif os_name == "macOS":
		_switch_audio_bin = _find_switch_audio_bin()
		if _switch_audio_bin != "":
			return "switch_audio"
		return "godot_audio"
	elif os_name == "Windows":
		return "win_probe"
	return "godot_audio"


static func _has_bin(bin: String) -> bool:
	var out: Array = []
	return OS.execute("which", [bin], out, false) == 0


static func _find_switch_audio_bin() -> String:
	var out: Array = []
	if OS.execute("which", ["SwitchAudioSource"], out, false) == 0 and not out.is_empty():
		var p := str(out[0]).strip_edges()
		if p != "":
			return p
	for candidate: String in ["/opt/homebrew/bin/SwitchAudioSource", "/usr/local/bin/SwitchAudioSource"]:
		if FileAccess.file_exists(candidate):
			return candidate
	return ""


static func _probe_win_audiodevice() -> bool:
	var out: Array = []
	var code := OS.execute("powershell", [
		"-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden",
		"-Command", "if (Get-Module -ListAvailable AudioDeviceCmdlets) { 'ok' }",
	], out, false)
	return code == 0 and not out.is_empty() and str(out[0]).strip_edges().contains("ok")


func _poll_os(backend: String) -> Array[Dictionary]:
	match backend:
		"pactl": return _poll_pactl()
		"wpctl": return _poll_wpctl()
		"switch_audio": return _poll_switch_audio()
		"win_audiodevice": return _poll_win_audiodevice()
	return []


func _switch_os(backend: String, device_id: String) -> bool:
	match backend:
		"pactl": return _switch_pactl(device_id)
		"wpctl": return _switch_wpctl(device_id)
		"switch_audio": return _switch_switch_audio(device_id)
		"win_audiodevice": return _switch_win_audiodevice(device_id)
	return false


static func _exec_c_locale(bin: String, args: Array[String], out: Array) -> int:
	var cmd := PackedStringArray(["-u", "LC_ALL", "LC_MESSAGES=C", "LANGUAGE=C", bin])
	for a: String in args:
		cmd.append(a)
	return OS.execute("env", cmd, out, false)


func _poll_pactl() -> Array[Dictionary]:
	var def_out: Array = []
	var default_sink := ""
	if _exec_c_locale("pactl", ["get-default-sink"], def_out) == 0 and not def_out.is_empty():
		default_sink = str(def_out[0]).strip_edges()
	else:
		var info_out: Array = []
		if _exec_c_locale("pactl", ["info"], info_out) == 0 and not info_out.is_empty():
			for ln: String in str(info_out[0]).split("\n", false):
				var t := ln.strip_edges()
				if t.begins_with("Default Sink:"):
					default_sink = t.substr(13).strip_edges()
					break
	var sinks_out: Array = []
	if _exec_c_locale("pactl", ["list", "sinks"], sinks_out) != 0 or sinks_out.is_empty():
		return []
	return parse_pactl_sinks(str(sinks_out[0]), default_sink)


func _switch_pactl(device_id: String) -> bool:
	var out: Array = []
	if _exec_c_locale("pactl", ["set-default-sink", device_id], out) != 0:
		return false
	var inputs_out: Array = []
	if _exec_c_locale("pactl", ["list", "short", "sink-inputs"], inputs_out) == 0 and not inputs_out.is_empty():
		for inp_id: String in parse_pactl_sink_inputs(str(inputs_out[0])):
			var mv_out: Array = []
			_exec_c_locale("pactl", ["move-sink-input", inp_id, device_id], mv_out)
	return true


func _poll_wpctl() -> Array[Dictionary]:
	var out: Array = []
	if _exec_c_locale("wpctl", ["status"], out) != 0 or out.is_empty():
		return []
	return parse_wpctl_sinks(str(out[0]))


func _switch_wpctl(device_id: String) -> bool:
	var out: Array = []
	return _exec_c_locale("wpctl", ["set-default", device_id], out) == 0


func _poll_switch_audio() -> Array[Dictionary]:
	if _switch_audio_bin == "":
		return []
	var list_out: Array = []
	if OS.execute(_switch_audio_bin, ["-a", "-t", "output"], list_out, false) != 0 or list_out.is_empty():
		return []
	var cur_out: Array = []
	var cur := ""
	if OS.execute(_switch_audio_bin, ["-c", "-t", "output"], cur_out, false) == 0 and not cur_out.is_empty():
		cur = str(cur_out[0])
	return parse_switch_audio_list(str(list_out[0]), cur)


func _switch_switch_audio(device_id: String) -> bool:
	if _switch_audio_bin == "":
		return false
	var out: Array = []
	return OS.execute(_switch_audio_bin, ["-s", device_id, "-t", "output"], out, false) == 0


const PS_LIST := "$r=Get-AudioDevice -List | Where-Object {$_.Type -eq 'Playback'} | Select-Object ID,Name,Default; " + SystemMedia.PS_JSON


func _poll_win_audiodevice() -> Array[Dictionary]:
	var out: Array = []
	var code := OS.execute("powershell", [
		"-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden",
		"-Command", PS_LIST,
	], out, false)
	if code != 0 or out.is_empty():
		return []
	return parse_win_audiodevice_json(str(out[0]))


func _switch_win_audiodevice(device_id: String) -> bool:
	var esc := device_id.replace("'", "''")
	var out: Array = []
	return OS.execute("powershell", [
		"-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden",
		"-Command", "Set-AudioDevice -ID '%s'" % esc,
	], out, false) == 0


# --- Pure static parsers & helpers (unit-tested in test_music.gd) -------------

static func classify_device_kind(raw_id: String, display_name: String) -> String:
	var text := (raw_id + " " + display_name).to_lower()
	for tok: String in ["bluez", "bluetooth", "airpods", "buds", "wh-", "wf-"]:
		if text.contains(tok):
			return "Bluetooth"
	for tok: String in ["headphone", "headset", "earphone"]:
		if text.contains(tok):
			return "Headphones"
	for tok: String in ["hdmi", "displayport", "dp-"]:
		if text.contains(tok):
			return "HDMI"
	if text.contains("usb"):
		return "USB"
	for tok: String in ["speaker", "analog", "built-in", "internal"]:
		if text.contains(tok):
			return "Speaker"
	return "Output"


static func _append_pactl_sink(out: Array[Dictionary], dev_id: String, desc: String, default_id: String) -> void:
	if dev_id == "":
		return
	var nm := desc if desc != "" else dev_id
	out.append({
		id = dev_id,
		name = nm,
		kind = classify_device_kind(dev_id, nm),
		is_active = dev_id == default_id,
		scope = "system",
	})


static func parse_pactl_sinks(sinks_out: String, default_sink: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var def_id := default_sink.strip_edges()
	var cur_id := ""
	var cur_desc := ""
	var in_sink := false
	for raw_ln: String in sinks_out.split("\n", false):
		var trimmed := raw_ln.strip_edges()
		if trimmed.begins_with("Sink #"):
			if in_sink:
				_append_pactl_sink(out, cur_id, cur_desc, def_id)
			in_sink = true
			cur_id = ""
			cur_desc = ""
			continue
		if not in_sink:
			continue
		if cur_id == "" and trimmed.begins_with("Name:"):
			cur_id = trimmed.substr(5).strip_edges()
		elif cur_desc == "" and trimmed.begins_with("Description:"):
			cur_desc = trimmed.substr(12).strip_edges()
	if in_sink:
		_append_pactl_sink(out, cur_id, cur_desc, def_id)
	return out


static func parse_pactl_sink_inputs(inputs_out: String) -> Array[String]:
	var out: Array[String] = []
	for raw_ln: String in inputs_out.split("\n", false):
		var t := raw_ln.strip_edges()
		if t == "":
			continue
		var space_idx := t.find(" ")
		var tab_idx := t.find("\t")
		var cut := -1
		if space_idx >= 0 and tab_idx >= 0:
			cut = mini(space_idx, tab_idx)
		else:
			cut = maxi(space_idx, tab_idx)
		var tok := t if cut < 0 else t.substr(0, cut)
		if tok.is_valid_int():
			out.append(tok)
	return out


static func _strip_tree_prefix(s: String) -> String:
	var i := 0
	while i < s.length():
		var ch := s.substr(i, 1)
		if ch in ["│", "├", "└", "─", " ", "\t"]:
			i += 1
		else:
			break
	return s.substr(i)


static func parse_wpctl_sinks(status_out: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var in_audio := false
	var in_sinks := false
	for raw_ln: String in status_out.split("\n", false):
		var trimmed := raw_ln.strip_edges()
		if trimmed == "Audio":
			in_audio = true
			in_sinks = false
			continue
		if trimmed in ["Video", "Settings"]:
			in_audio = false
			in_sinks = false
			continue
		if not in_audio:
			continue
		var clean := _strip_tree_prefix(trimmed)
		if clean == "":
			continue
		if not clean.contains(".") and clean.ends_with(":"):
			in_sinks = (clean == "Sinks:")
			continue
		if not in_sinks:
			continue
		var active := false
		if clean.begins_with("*"):
			active = true
			clean = clean.substr(1).strip_edges()
		var dot_idx := clean.find(".")
		if dot_idx <= 0:
			continue
		var dev_id := clean.substr(0, dot_idx).strip_edges()
		if not dev_id.is_valid_int():
			continue
		var rest := clean.substr(dot_idx + 1).strip_edges()
		var vol_idx := rest.find("[vol:")
		if vol_idx >= 0:
			rest = rest.substr(0, vol_idx).strip_edges()
		if rest == "":
			continue
		out.append({
			id = dev_id,
			name = rest,
			kind = classify_device_kind(dev_id, rest),
			is_active = active,
			scope = "system",
		})
	return out


static func parse_switch_audio_list(list_out: String, current_out: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var cur := current_out.strip_edges()
	for raw_ln: String in list_out.split("\n", false):
		var nm := raw_ln.strip_edges()
		if nm == "":
			continue
		out.append({
			id = nm,
			name = nm,
			kind = classify_device_kind(nm, nm),
			is_active = nm == cur,
			scope = "system",
		})
	return out


static func parse_win_audiodevice_json(raw_json: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var txt := raw_json.strip_edges()
	if txt == "":
		return out
	var parsed: Variant = JSON.parse_string(txt)
	var items: Array = []
	if parsed is Array:
		items = parsed
	elif parsed is Dictionary:
		items = [parsed]
	else:
		return out
	for item: Variant in items:
		if not (item is Dictionary):
			continue
		var d: Dictionary = item
		var dev_id := str(d.get("ID", "")).strip_edges()
		var dev_name := str(d.get("Name", "")).strip_edges()
		if dev_id == "" or dev_name == "":
			continue
		out.append({
			id = dev_id,
			name = dev_name,
			kind = classify_device_kind(dev_id, dev_name),
			is_active = bool(d.get("Default", false)),
			scope = "system",
		})
	return out


static func normalize_godot_devices(raw_list: PackedStringArray, active_name: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for dev_name: String in raw_list:
		if dev_name == "":
			continue
		var kind := "Output" if dev_name == "Default" else classify_device_kind(dev_name, dev_name)
		out.append({
			id = dev_name,
			name = dev_name,
			kind = kind,
			is_active = dev_name == active_name,
			scope = "game",
		})
	return out
