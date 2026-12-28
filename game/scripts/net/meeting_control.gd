# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name MeetingControl
extends Node
## Unified facade over Microsoft Teams local controls (Windows/macOS Teams Local
## WebSocket API + Linux teams-for-linux D-Bus + browser-only join fallback).

signal state_changed
signal status_changed

const MODES := ["auto", "teams_local", "teams_dbus", "browser"]

var mode := "auto"
var enabled := true
var transient := false
var demo := false

var teams_local: TeamsLocal
var teams_dbus: TeamsDbus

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


func _ready() -> void:
	teams_local = TeamsLocal.new()
	teams_local.name = "TeamsLocal"
	teams_local.transient = transient
	add_child(teams_local)
	teams_local.state_changed.connect(_sync_from_backend)
	teams_local.status_changed.connect(func() -> void: status_changed.emit())

	teams_dbus = TeamsDbus.new()
	teams_dbus.name = "TeamsDbus"
	add_child(teams_dbus)
	teams_dbus.state_changed.connect(_sync_from_backend)
	teams_dbus.status_changed.connect(func() -> void: status_changed.emit())


static func valid_mode(m: String) -> String:
	return m if m in MODES else "auto"


func configure(mode_name: String, is_enabled := true, ws_host := "127.0.0.1", ws_port := 8124) -> void:
	mode = valid_mode(mode_name)
	enabled = is_enabled
	var use_local := enabled and (mode == "teams_local" or (mode == "auto" and OS.get_name() in ["Windows", "macOS"]))
	var use_dbus := enabled and (mode == "teams_dbus" or (mode == "auto" and OS.get_name() == "Linux"))
	if teams_local != null:
		teams_local.host = ws_host
		teams_local.port = ws_port
		teams_local.enabled = use_local
		if use_local:
			teams_local.connect_client()
		else:
			teams_local.disconnect_client()
	if teams_dbus != null:
		teams_dbus.set_enabled(use_dbus)
	_sync_from_backend()
	status_changed.emit()


func active_backend() -> String:
	if demo:
		return "demo"
	if teams_local != null and teams_local.enabled and teams_local.connected:
		return "teams_local"
	if teams_dbus != null and teams_dbus.enabled and teams_dbus.available:
		return "teams_dbus"
	return "none"


func is_connected_client() -> bool:
	return active_backend() != "none"


func status_text() -> String:
	if demo:
		return tr("MEET_DEMO_BADGE")
	if not enabled or mode == "browser":
		return tr("MEET_STATUS_BROWSER")
	if teams_local != null and teams_local.enabled:
		if teams_local.connected:
			if bool(state.get("in_meeting", false)):
				return tr("MEET_STATUS_IN_CALL")
			return tr("MEET_STATUS_CONNECTED_LOCAL")
		if teams_local.last_error != "":
			return teams_local.last_error
		return tr("MEET_STATUS_WAITING_LOCAL")
	if teams_dbus != null and teams_dbus.enabled:
		if teams_dbus.available:
			return tr("MEET_STATUS_IN_CALL") if bool(state.get("in_meeting", false)) else tr("MEET_STATUS_CONNECTED_DBUS")
		return tr("MEET_STATUS_WAITING_DBUS")
	return tr("MEET_STATUS_OFF")


func set_demo_meeting(in_call := true, muted := true, video_on := false, hand := false) -> void:
	demo = true
	state = {
		in_meeting = in_call,
		muted = muted,
		video_on = video_on,
		hand_raised = hand,
		sharing = false,
		recording = false,
	}
	permissions = {
		can_toggle_mute = in_call,
		can_toggle_video = in_call,
		can_toggle_hand = in_call,
		can_leave = in_call,
		can_react = in_call,
		can_toggle_blur = in_call,
	}
	state_changed.emit()
	status_changed.emit()


## Back to the real meetings.
func end_demo() -> void:
	if not demo:
		return
	demo = false
	_sync_from_backend()
	status_changed.emit()


func toggle_mute() -> void:
	if demo:
		if bool(permissions.get("can_toggle_mute", false)):
			state.muted = not bool(state.get("muted", false))
			state_changed.emit()
		return
	match active_backend():
		"teams_local": teams_local.toggle_mute()
		"teams_dbus":
			teams_dbus.toggle_mute()
			state.muted = not bool(state.get("muted", false))
			state_changed.emit()


func toggle_video() -> void:
	if demo:
		if bool(permissions.get("can_toggle_video", false)):
			state.video_on = not bool(state.get("video_on", false))
			state_changed.emit()
		return
	match active_backend():
		"teams_local": teams_local.toggle_video()
		"teams_dbus":
			teams_dbus.toggle_video()
			state.video_on = not bool(state.get("video_on", false))
			state_changed.emit()


func toggle_hand() -> void:
	if demo:
		if bool(permissions.get("can_toggle_hand", false)):
			state.hand_raised = not bool(state.get("hand_raised", false))
			state_changed.emit()
		return
	match active_backend():
		"teams_local": teams_local.toggle_hand()
		"teams_dbus":
			teams_dbus.toggle_hand()
			state.hand_raised = not bool(state.get("hand_raised", false))
			state_changed.emit()


func react(kind: String) -> void:
	if demo:
		return
	if active_backend() == "teams_local":
		teams_local.send_reaction(kind)


func leave() -> void:
	if demo:
		state.in_meeting = false
		permissions = {
			can_toggle_mute = false, can_toggle_video = false, can_toggle_hand = false,
			can_leave = false, can_react = false, can_toggle_blur = false,
		}
		state_changed.emit()
		status_changed.emit()
		return
	match active_backend():
		"teams_local": teams_local.leave_call()
		"teams_dbus": teams_dbus.leave_call()


func query_state() -> void:
	if demo:
		return
	if teams_local != null and teams_local.enabled and teams_local.connected:
		teams_local.query_state()
	elif teams_dbus != null and teams_dbus.enabled:
		teams_dbus.request_refresh()


func open_join_url(raw_url: String) -> bool:
	var u := format_join_url(raw_url, mode != "browser")
	if u == "":
		return false
	return OS.shell_open(u) == OK


static func format_join_url(raw_url: String, prefer_desktop := true, os_name := "") -> String:
	var u := raw_url.strip_edges()
	if u == "":
		return ""
	if not (u.begins_with("https://") or u.begins_with("http://") or u.begins_with("msteams:")):
		return ""
	var os_n := os_name if os_name != "" else OS.get_name()
	if prefer_desktop and os_n in ["Windows", "macOS"]:
		if u.begins_with("https://teams.microsoft.com/l/meetup-join/"):
			return "msteams:" + u.trim_prefix("https://teams.microsoft.com")
	return u


func _sync_from_backend() -> void:
	if demo:
		return
	if teams_local != null and teams_local.enabled and teams_local.connected:
		state = teams_local.state.duplicate()
		permissions = teams_local.permissions.duplicate()
	elif teams_dbus != null and teams_dbus.enabled and teams_dbus.available:
		state = teams_dbus.state.duplicate()
		permissions = teams_dbus.permissions.duplicate()
	else:
		state = {
			in_meeting = false, muted = false, video_on = false,
			hand_raised = false, sharing = false, recording = false,
		}
		permissions = {
			can_toggle_mute = false, can_toggle_video = false, can_toggle_hand = false,
			can_leave = false, can_react = false, can_toggle_blur = false,
		}
	state_changed.emit()
