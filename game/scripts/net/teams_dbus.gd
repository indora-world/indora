# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name TeamsDbus
extends Node
## Linux backend for the community `teams-for-linux` desktop client over the
## session D-Bus (`gdbus`), running on a worker thread so ride frames never hitch.

signal state_changed
signal status_changed

const DEFAULT_BUS := "com.github.IsmaelMartinez.teams_for_linux"
const DEFAULT_PATH := "/com/github/IsmaelMartinez/teams_for_linux"
const DEFAULT_IFACE := "com.github.IsmaelMartinez.teams_for_linux.Control"
const POLL_MS := 3000

var enabled := false
var available := false
var detected_bus := ""
var state := {
	in_meeting = false,
	muted = false,
	video_on = false,
	hand_raised = false,
	sharing = false,
	recording = false,
}
var permissions := {
	can_toggle_mute = false,
	can_toggle_video = false,
	can_toggle_hand = false,
	can_leave = false,
	can_react = false,
	can_toggle_blur = false,
}

var _has_gdbus := false
var _thread: Thread
var _mtx := Mutex.new()
var _stop := false
var _cmd_queue: Array[String] = []
var _dirty_state := false
var _dirty_status := false
var _shared_state := {}
var _shared_bus := ""
var _poll_now := false
var _last_poll_ms := 0


func _ready() -> void:
	_has_gdbus = OS.get_name() == "Linux" and _check_gdbus()
	if enabled and _has_gdbus:
		_start_worker()


func _exit_tree() -> void:
	_stop_worker()


func set_enabled(on: bool) -> void:
	if enabled == on:
		return
	enabled = on
	if enabled and _has_gdbus:
		_start_worker()
	else:
		_stop_worker()
		available = false
		detected_bus = ""
		_reset_state()
		state_changed.emit()
		status_changed.emit()


func is_supported() -> bool:
	return _has_gdbus


func toggle_mute() -> void:
	_enqueue("ToggleMute")


func toggle_video() -> void:
	_enqueue("ToggleVideo")


func toggle_hand() -> void:
	_enqueue("ToggleHand")


func leave_call() -> void:
	_enqueue("LeaveCall")


func request_refresh() -> void:
	if not enabled or not _has_gdbus:
		return
	_mtx.lock()
	_poll_now = true
	_mtx.unlock()


func _enqueue(method_name: String) -> void:
	if not enabled or not _has_gdbus:
		return
	_mtx.lock()
	_cmd_queue.append(method_name)
	_poll_now = true
	_mtx.unlock()


func _reset_state() -> void:
	state = {
		in_meeting = false,
		muted = false,
		video_on = false,
		hand_raised = false,
		sharing = false,
		recording = false,
	}
	permissions = {
		can_toggle_mute = false,
		can_toggle_video = false,
		can_toggle_hand = false,
		can_leave = false,
		can_react = false,
		can_toggle_blur = false,
	}


func _process(_delta: float) -> void:
	var has_st := false
	var has_bus := false
	var new_st := {}
	var new_bus := ""
	_mtx.lock()
	if _dirty_state:
		has_st = true
		new_st = _shared_state.duplicate()
		_dirty_state = false
	if _dirty_status:
		has_bus = true
		new_bus = _shared_bus
		_dirty_status = false
	_mtx.unlock()
	if has_bus:
		detected_bus = new_bus
		available = new_bus != ""
		if not available:
			_reset_state()
			state_changed.emit()
		status_changed.emit()
	if has_st and not new_st.is_empty():
		state = new_st
		var ok_ctl := available
		permissions = {
			can_toggle_mute = ok_ctl,
			can_toggle_video = ok_ctl,
			can_toggle_hand = ok_ctl,
			can_leave = ok_ctl and bool(state.get("in_meeting", false)),
			can_react = false,
			can_toggle_blur = false,
		}
		state_changed.emit()


func _start_worker() -> void:
	if _thread != null:
		return
	_stop = false
	_poll_now = true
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
	while true:
		var cmds: Array[String] = []
		var do_poll := false
		_mtx.lock()
		var stopping := _stop
		if not _cmd_queue.is_empty():
			cmds = _cmd_queue.duplicate()
			_cmd_queue.clear()
		if _poll_now:
			do_poll = true
			_poll_now = false
		_mtx.unlock()
		if stopping:
			return

		var now := Time.get_ticks_msec()
		if not cmds.is_empty() or do_poll or now - _last_poll_ms >= POLL_MS:
			_last_poll_ms = now
			var bus := _find_running_bus()
			for m: String in cmds:
				if bus != "":
					_run_gdbus(build_call_args(m, bus))
			var st := {}
			if bus != "":
				var raw := _run_gdbus(build_call_args("GetState", bus))
				st = parse_state_output(raw)
			_mtx.lock()
			if bus != _shared_bus:
				_shared_bus = bus
				_dirty_status = true
			if not st.is_empty():
				_shared_state = st
				_dirty_state = true
			elif bus != "" and _shared_state.is_empty():
				_shared_state = {
					in_meeting = false, muted = false, video_on = false,
					hand_raised = false, sharing = false, recording = false,
				}
				_dirty_state = true
			_mtx.unlock()
		OS.delay_msec(120)


func _find_running_bus() -> String:
	var out := _run_gdbus(PackedStringArray([
		"call", "--session",
		"--dest", "org.freedesktop.DBus",
		"--object-path", "/org/freedesktop/DBus",
		"--method", "org.freedesktop.DBus.ListNames",
	]))
	return detect_bus_name(out)


static func _check_gdbus() -> bool:
	var out := []
	return OS.execute("which", PackedStringArray(["gdbus"]), out, true) == 0


static func _run_gdbus(args: PackedStringArray) -> String:
	var out := []
	var rc := OS.execute("gdbus", args, out, true)
	if rc != 0 or out.is_empty():
		return ""
	return str(out[0])


# --- Pure D-Bus Helpers (unit-tested) ------------------------------------------

static func build_call_args(method_name: String, bus_name := DEFAULT_BUS,
		obj_path := DEFAULT_PATH, iface := DEFAULT_IFACE) -> PackedStringArray:
	return PackedStringArray([
		"call", "--session",
		"--dest", bus_name,
		"--object-path", obj_path,
		"--method", "%s.%s" % [iface, method_name],
	])


static func detect_bus_name(list_names_output: String) -> String:
	var re := RegEx.new()
	re.compile("'([^']*teams_for_linux[^']*)'")
	var m := re.search(list_names_output)
	return m.get_string(1) if m != null else ""


static func parse_state_output(output: String) -> Dictionary:
	var txt := output.strip_edges()
	if txt == "":
		return {}
	# Support JSON payload wrapped in gdbus string tuple: ('{"isMuted":true,...}',)
	var j_start := txt.find("{")
	var j_end := txt.rfind("}")
	if j_start >= 0 and j_end > j_start:
		var candidate := txt.substr(j_start, j_end - j_start + 1).replace("\\'", "'")
		if candidate.contains("\""):
			var parsed: Variant = JSON.parse_string(candidate)
			if parsed is Dictionary:
				var d: Dictionary = parsed
				return {
					in_meeting = bool(d.get("inMeeting", d.get("isInCall", d.get("inCall", false)))),
					muted = bool(d.get("isMuted", d.get("muted", false))),
					video_on = bool(d.get("isVideoOn", d.get("videoOn", false))),
					hand_raised = bool(d.get("isHandRaised", d.get("handRaised", false))),
					sharing = bool(d.get("isSharing", d.get("sharing", false))),
					recording = bool(d.get("isRecording", false)),
				}
	# Support GVariant dict output: ({'isMuted': <true>, 'isInCall': <true>},)
	var re_b := RegEx.new()
	re_b.compile("'([A-Za-z0-9_]+)'\\s*:\\s*<(true|false)>")
	var vals := {}
	for m: RegExMatch in re_b.search_all(txt):
		vals[m.get_string(1)] = m.get_string(2) == "true"
	if vals.is_empty():
		return {}
	return {
		in_meeting = bool(vals.get("inMeeting", vals.get("isInCall", vals.get("inCall", false)))),
		muted = bool(vals.get("isMuted", vals.get("muted", false))),
		video_on = bool(vals.get("isVideoOn", vals.get("videoOn", false))),
		hand_raised = bool(vals.get("isHandRaised", vals.get("handRaised", false))),
		sharing = bool(vals.get("isSharing", vals.get("sharing", false))),
		recording = bool(vals.get("isRecording", false)),
	}
