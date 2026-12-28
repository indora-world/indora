# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name TeamsLocal
extends Node
## Client for the official Microsoft Teams Third-Party App Local WebSocket API
## (ws://127.0.0.1:8124, protocol-version 2.0.0) on Windows and macOS.
##
## Works with corporate SSO/MFA accounts with zero cloud registration: the user
## enables Settings -> Privacy -> Third-party app API in new Teams desktop, and
## accepts the Allow prompt on first command. The paired token is persisted
## locally in user://teams.cfg (skipped when transient == true).

signal state_changed
signal status_changed
signal token_updated(new_token: String)

const SECRETS_PATH := "user://teams.cfg"
const PROTOCOL_VERSION := "2.0.0"
const APP_NAME := "Indora"
const APP_VERSION := "1.0.0"

var enabled := false
var host := "127.0.0.1"
var port := 8124
var token := ""
var transient := false

var connected := false
var last_error := ""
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

var _ws: WebSocketPeer
var _was_open := false
var _retry_t := 0.0
var _backoff := 2.0
var _req_id := 1


func _ready() -> void:
	if not transient:
		_load_secrets()


func _exit_tree() -> void:
	disconnect_client()


func load_secrets() -> void:
	if not transient:
		_load_secrets()


func _load_secrets() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SECRETS_PATH) != OK:
		return
	token = str(cfg.get_value("teams", "token", ""))


func save_secrets() -> void:
	if transient:
		return
	var cfg := ConfigFile.new()
	cfg.load(SECRETS_PATH)
	cfg.set_value("teams", "token", token.strip_edges())
	cfg.save(SECRETS_PATH)


func clear_token() -> void:
	token = ""
	save_secrets()
	status_changed.emit()


func connect_url() -> String:
	var q := PackedStringArray([
		"token=" + token.strip_edges().uri_encode(),
		"protocol-version=" + PROTOCOL_VERSION,
		"manufacturer=" + APP_NAME.uri_encode(),
		"device=" + APP_NAME.uri_encode(),
		"app=" + APP_NAME.uri_encode(),
		"app-version=" + APP_VERSION,
	])
	return "ws://%s:%d/?%s" % [host.strip_edges(), clampi(port, 1, 65535), "&".join(q)]


func connect_client() -> void:
	disconnect_client(false)
	if not enabled:
		return
	last_error = ""
	_ws = WebSocketPeer.new()
	var err := _ws.connect_to_url(connect_url())
	if err != OK:
		_ws = null
		_schedule_retry("WebSocket error %d" % err)
		return
	_was_open = false
	status_changed.emit()


func disconnect_client(emit := true) -> void:
	if _ws != null:
		if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			_ws.close(1000, "bye")
		_ws = null
	var changed := connected
	connected = false
	_was_open = false
	_retry_t = 0.0
	if changed:
		_reset_meeting_state()
		if emit:
			state_changed.emit()
	if emit:
		status_changed.emit()


func send_action(action: String, params: Dictionary = {}) -> int:
	if _ws == null or _ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return -1
	var rid := _req_id
	_req_id += 1
	var payload := build_action(action, params, rid)
	var err := _ws.send_text(JSON.stringify(payload))
	return rid if err == OK else -1


func query_state() -> int:
	return send_action("query-state")


func toggle_mute() -> int:
	return send_action("toggle-mute")


func toggle_video() -> int:
	return send_action("toggle-video")


func toggle_hand() -> int:
	return send_action("toggle-hand")


func toggle_blur() -> int:
	return send_action("toggle-background-blur")


func leave_call() -> int:
	return send_action("leave-call")


func send_reaction(kind: String) -> int:
	var valid := kind if kind in ["like", "love", "applause", "laugh", "wow"] else "like"
	return send_action("send-reaction", {"type": valid})


func _process(delta: float) -> void:
	if not enabled:
		if _ws != null:
			disconnect_client()
		return
	if _ws == null:
		if _retry_t > 0.0:
			_retry_t -= delta
			if _retry_t <= 0.0:
				connect_client()
		return
	_ws.poll()
	var rs := _ws.get_ready_state()
	match rs:
		WebSocketPeer.STATE_OPEN:
			if not _was_open:
				_was_open = true
				connected = true
				_backoff = 2.0
				last_error = ""
				status_changed.emit()
				query_state()
			while _ws.get_available_packet_count() > 0:
				var pkt := _ws.get_packet()
				if _ws.was_string_packet():
					_handle_message(pkt.get_string_from_utf8())
		WebSocketPeer.STATE_CLOSED:
			var was := connected
			connected = false
			_ws = null
			if was:
				_reset_meeting_state()
				state_changed.emit()
			_schedule_retry("")


func _schedule_retry(err_msg: String) -> void:
	last_error = err_msg
	_retry_t = _backoff
	_backoff = minf(_backoff * 2.0, 30.0)
	status_changed.emit()


func _reset_meeting_state() -> void:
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


func _handle_message(text: String) -> void:
	var msg := parse_message(text)
	var tok := str(msg.get("token", "")).strip_edges()
	if tok != "" and tok != token:
		token = tok
		save_secrets()
		token_updated.emit(token)
		status_changed.emit()
	if str(msg.get("error", "")) != "":
		last_error = str(msg.error)
		status_changed.emit()
	if msg.get("has_state", false):
		state = (msg.state as Dictionary).duplicate()
		permissions = (msg.permissions as Dictionary).duplicate()
		state_changed.emit()


# --- Pure Protocol Helpers (unit-tested) ---------------------------------------

static func build_action(action: String, params: Dictionary = {}, request_id: int = 1) -> Dictionary:
	var svc := "call"
	match action:
		"toggle-mute": svc = "toggle-mute"
		"toggle-video": svc = "toggle-video"
		"toggle-hand": svc = "raise-hand"
		"toggle-background-blur": svc = "background-blur"
		"query-state": svc = "query-meeting-state"
		"send-reaction": svc = "call"
		"leave-call": svc = "call"
	var out := {
		"apiVersion": PROTOCOL_VERSION,
		"service": svc,
		"action": action,
		"manufacturer": APP_NAME,
		"device": APP_NAME,
		"timestamp": Time.get_ticks_msec(),
		"requestId": request_id,
	}
	if not params.is_empty():
		out["parameters"] = params
	return out


## Parses both Teams v2.0.0 flat payloads (`meetingUpdate` / `tokenRefresh`)
## and JSON-RPC wrapper payloads (`method == "meetingUpdate"`, `params`).
static func parse_message(text: String) -> Dictionary:
	var out := {
		kind = "unknown",
		has_state = false,
		state = {},
		permissions = {},
		token = "",
		request_id = 0,
		response = "",
		error = "",
	}
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return out
	var d: Dictionary = parsed
	if d.has("tokenRefresh"):
		out.token = str(d.get("tokenRefresh", ""))
		out.kind = "token_refresh"
	if d.has("requestId"):
		out.request_id = int(d.get("requestId", 0))
	if d.has("response"):
		out.response = str(d.get("response", ""))
		if out.kind == "unknown":
			out.kind = "response"
	if d.has("errorMsg") and str(d.get("errorMsg", "")) != "":
		out.error = str(d.get("errorMsg", ""))

	var mu: Variant = null
	if d.get("meetingUpdate") is Dictionary:
		mu = d.get("meetingUpdate")
	elif str(d.get("method", "")) == "meetingUpdate" and d.get("params") is Dictionary:
		mu = d.get("params")

	if mu is Dictionary:
		var md: Dictionary = mu
		var ms: Dictionary = md.get("meetingState", {}) if md.get("meetingState") is Dictionary else {}
		var mp: Dictionary = md.get("meetingPermissions", {}) if md.get("meetingPermissions") is Dictionary else {}
		var in_meet := bool(ms.get("isInMeeting", ms.get("isMeetingActive", false)))
		var video_on := bool(ms.get("isVideoOn", ms.get("isCameraOn", false)))
		var muted := bool(ms.get("isMuted", false))
		var hand := bool(ms.get("isHandRaised", false))
		var sharing := bool(ms.get("isSharing", false))
		var recording := bool(ms.get("isRecordingOn", ms.get("isRecording", false)))
		var can_mute := bool(mp.get("canToggleMute", in_meet))
		var can_vid := bool(mp.get("canToggleVideo", in_meet))
		var can_hand := bool(mp.get("canToggleHand", mp.get("canRaiseHand", in_meet)))
		var can_leave := bool(mp.get("canLeave", in_meet))
		var can_react := bool(mp.get("canReact", in_meet))
		var can_blur := bool(mp.get("canToggleBlur", false))
		# Some Teams builds omit isInMeeting and only signal via permissions.
		if not in_meet and (can_leave or bool(mp.get("canToggleMute", false))):
			in_meet = true
		out.kind = "meeting_update"
		out.has_state = true
		out.state = {
			in_meeting = in_meet,
			muted = muted,
			video_on = video_on,
			hand_raised = hand,
			sharing = sharing,
			recording = recording,
		}
		out.permissions = {
			can_toggle_mute = can_mute,
			can_toggle_video = can_vid,
			can_toggle_hand = can_hand,
			can_leave = can_leave,
			can_react = can_react,
			can_toggle_blur = can_blur,
		}
	return out
