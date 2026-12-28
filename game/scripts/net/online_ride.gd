# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name OnlineRide
extends Node
## One online ride: gets a place in a room from the API, connects to the
## room's realtime node, sends the rider's state SEND_HZ times a second and
## keeps RemoteRiders up to date. A dropped connection is retried with growing
## pauses (a new ticket each time, possibly another node); problems that a
## retry cannot fix (old game version, unknown group) end it.

signal status_changed
signal chat_received(rider_name: String, text: String, own: bool)
signal message(text_key: String)

enum Status {OFF, CONNECTING, ONLINE, RETRYING, FAILED}

const SEND_HZ := 5.0
const BACKOFF := [1.0, 2.0, 4.0, 8.0, 15.0, 30.0]
## Answers a retry cannot change.
const FINAL_ERRORS := ["map_version", "protocol", "unknown_group", "group_map", "group_full", "map", "name",
	"ONLINE_ERR_NO_SERVER", "ONLINE_ERR_HTTPS", "ONLINE_ERR_URL"]

var api: OnlineApi
var remotes: RemoteRiders
var status := Status.OFF
var error_key := ""                 # why it failed or is retrying
var group_code := ""                # the group's code (group rides)
var unverified := false
var _client: RealtimeClient
var _map := ""
var _routes: Array[Route] = []
var _group := ""
var _profile: RiderProfile
var _send_t := 0.0
var _attempt := 0
var _retry_t := -1.0
var _replaced := false
var _generation := 0                # bumped by stop(): stale coroutines see it and end


## Starts riding online on map_id. group: "" public, "new" start one, or a code.
func start(map_id: String, routes: Array[Route], group: String, profile: RiderProfile) -> void:
	stop()
	_map = map_id
	_routes = routes
	_group = group.strip_edges().to_upper() if group != "new" else group
	_profile = profile
	remotes.routes = routes
	_attempt = 0
	_connect()


func stop() -> void:
	_generation += 1
	if _client:
		_client.close()
		_client = null
	if remotes:
		remotes.clear()
	_retry_t = -1.0
	group_code = ""
	unverified = false
	_set_status(Status.OFF, "")


func is_active() -> bool:
	return status != Status.OFF


## A group ride is running or being set up (not a public ride).
func in_group() -> bool:
	return _group != "" and status not in [Status.OFF, Status.FAILED]


## A public ride is running or being set up (not a group ride).
func in_public() -> bool:
	return _group == "" and status not in [Status.OFF, Status.FAILED]


func rider_count() -> int:
	return remotes.count() + 1 if status == Status.ONLINE else 0


## The map a group rides on, asked before the map is built: {map, error}
## (error: a translation key). `guess` is the map chosen here.
func group_map(code: String, guess: String, profile: RiderProfile) -> Dictionary:
	var r := await api.ensure_session(profile.rider_name)
	if r.code != 200:
		return {map = "", error = _error_text_key(r.error)}
	var about := await api.info()
	var versions: Variant = about.body.get("maps", {})
	if about.code != 200 or not versions is Dictionary or not versions.has(guess):
		return {map = "", error = _error_text_key(about.error if about.error != "" else "map")}
	var j := await api.join(guess, str(versions[guess]), code.strip_edges().to_upper())
	if j.code == 200:
		return {map = guess, error = ""}
	if j.error == "group_map":
		return {map = str(j.body.get("map", "")), error = ""}
	return {map = "", error = _error_text_key(j.error)}


## Other riders in the room.
func others() -> int:
	return remotes.riders.values().filter(func(r: RemoteRiders.Remote) -> bool: return _client == null or r.id != _client.my_id).size()


## Who leads the group, {} outside one or while unknown: {id, name, route (-1: not
## known yet), you}. It is the rider who has been in it longest.
func leader() -> Dictionary:
	if not in_group() or _client == null or status != Status.ONLINE:
		return {}
	var first: RemoteRiders.Remote = null
	for r: RemoteRiders.Remote in remotes.riders.values():
		if r.id != _client.my_id and (first == null or r.id < first.id):
			first = r
	if first == null or _client.my_id < first.id:
		return {id = _client.my_id, name = "", route = -1, you = true}
	return {id = first.id, name = first.rider_name, route = -1 if first.samples.is_empty() else int(first.samples[-1].route), you = false}


## Where the group's host is now, {} while unknown: {route, d, speed, name}. The
## host is the rider who has been there longest (ids are given out in order).
func host_state() -> Dictionary:
	if _client == null or status != Status.ONLINE:
		return {}
	var host: RemoteRiders.Remote = null
	for r: RemoteRiders.Remote in remotes.riders.values():
		if r.id != _client.my_id and not r.samples.is_empty() and (host == null or r.id < host.id):
			host = r
	if host == null:
		return {}
	var s: Dictionary = host.samples[-1]
	var age := clampf(_client.server_now_ms() - float(s.ms), 0.0, 3000.0) / 1000.0
	var speed := 0.0 if RemoteRiders.stands(int(s.flags)) else float(s.speed)
	return {route = int(s.route), d = float(s.d) + speed * age, speed = speed, name = host.rider_name}


## The local rider's state; sent SEND_HZ times a second while connected.
func send(dt: float, route_index: int, d: float, lane: float, speed: float, power: float, cadence: float, flags: int) -> void:
	_send_t -= dt
	if _send_t > 0.0 or _client == null or not _client.is_open():
		return
	_send_t += 1.0 / SEND_HZ
	if _send_t < 0.0:
		_send_t = 0.0
	_client.send_state(route_index, d, lane, speed, power, cadence, flags)


func send_chat(text: String) -> void:
	if _client:
		_client.send_chat(text)


func _process(delta: float) -> void:
	if _client:
		_client.poll()
	if _retry_t > 0.0:
		_retry_t -= delta
		if _retry_t <= 0.0:
			_retry_t = -1.0
			_connect()


## Places the other riders (call once per frame after the local rider moved).
func update_riders(dt: float, near: Vector3, night := false) -> void:
	if _client and remotes:
		remotes.update(dt, _client.server_now_ms(), near, night)


func _connect() -> void:
	var gen := _generation
	_replaced = false
	_set_status(Status.CONNECTING if _attempt == 0 else Status.RETRYING, error_key)
	var r := await api.ensure_session(_profile.rider_name)
	if gen != _generation:
		return
	if r.code != 200:
		_failed(r.error)
		return
	await api.sync_profile(_profile)          # name, kit and figure others see
	if gen != _generation:
		return
	var j := await api.join(_map, OnlineMaps.version_of(_map, _routes), _group, _profile.weight)
	if gen != _generation:
		return
	if j.code != 200:
		_failed(j.error)
		return
	var url := str(j.body.get("ws_url", ""))
	# A realtime node elsewhere is only reached encrypted, like the API.
	if OnlineApi.check_url(url.replace("wss://", "https://").replace("ws://", "http://")) != "":
		_failed("ONLINE_ERR_HTTPS")
		return
	var code: Variant = j.body.get("code")
	group_code = str(code) if code != null else ""
	if _group == "new" and group_code != "":
		_group = group_code                  # a reconnect goes back to the same group
	_client = RealtimeClient.new()
	_client.welcomed.connect(_on_welcome)
	_client.roster.connect(_on_roster)
	_client.snapshot.connect(func(ms: int, entries: Array) -> void: remotes.push(ms, entries))
	_client.chat.connect(_on_chat)
	_client.notice.connect(_on_notice)
	_client.closed.connect(_on_closed.bind(_client))
	if _client.connect_to(url, str(j.body.get("ticket", ""))) != OK:
		_client = null
		_failed("ONLINE_ERR_NETWORK")


func _failed(err: String) -> void:
	error_key = err
	if err in FINAL_ERRORS:
		_set_status(Status.FAILED, err)
		message.emit(_error_text_key(err))
		return
	# Network trouble, a full or restarting server: try again a bit later.
	var wait: float = BACKOFF[mini(_attempt, BACKOFF.size() - 1)] * randf_range(0.8, 1.2)
	_attempt += 1
	_retry_t = wait
	_set_status(Status.RETRYING, err)


func _on_welcome(msg: Dictionary) -> void:
	_attempt = 0
	error_key = ""
	remotes.clear()
	for info: Dictionary in msg.get("riders", []):
		remotes.set_info(int(info.id), str(info.name), int(info.get("kit", 0)), int(info.get("figure", 0)))
	_set_status(Status.ONLINE, "")


func _on_roster(joined: Array, left: Array) -> void:
	for id: Variant in left:
		remotes.remove(int(id))
	for info: Dictionary in joined:
		if int(info.id) != _client.my_id:
			remotes.set_info(int(info.id), str(info.name), int(info.get("kit", 0)), int(info.get("figure", 0)))
	status_changed.emit()


func _on_chat(id: int, rider_name: String, text: String) -> void:
	chat_received.emit(rider_name, text, _client != null and id == _client.my_id)


func _on_notice(code: String) -> void:
	match code:
		"replaced":
			_replaced = true
		"unverified":
			unverified = true
			message.emit("ONLINE_UNVERIFIED")
		"rate_limited":
			message.emit("ONLINE_SLOW_DOWN")
		"shutdown":
			message.emit("ONLINE_SERVER_RESTART")


func _on_closed(_code: int, _reason: String, which: RealtimeClient) -> void:
	if which != _client:
		return
	_client = null
	remotes.clear()
	if _replaced:
		# This account rides somewhere else now (another window or computer).
		_set_status(Status.FAILED, "replaced")
		message.emit("ONLINE_REPLACED")
		return
	_failed("ONLINE_ERR_LOST")


func _set_status(s: Status, err: String) -> void:
	status = s
	error_key = err
	status_changed.emit()


## Translation key for an error code from the API or this class.
static func _error_text_key(err: String) -> String:
	if err.begins_with("ONLINE_"):
		return err
	match err:
		"map_version", "protocol":
			return "ONLINE_ERR_UPDATE"
		"unknown_group":
			return "ONLINE_ERR_GROUP"
		"group_map":
			return "ONLINE_ERR_GROUP_MAP"
		"group_full":
			return "ONLINE_ERR_GROUP_FULL"
	return "ONLINE_ERR_SERVER"


## What the ride display's card says below its head: that it connects, why it
## does not, or that nobody else is here yet; "" when all is well.
func note() -> String:
	match status:
		Status.CONNECTING:
			return tr("ONLINE_CARD_CONNECTING")
		Status.ONLINE:
			if rider_count() > 1:
				return ""
			return tr("ONLINE_CARD_SHARE" if group_code != "" else "ONLINE_CARD_ALONE")
		Status.RETRYING:
			return tr("ONLINE_CARD_RETRYING")
		Status.FAILED:
			return tr(_error_text_key(error_key)) if error_key != "replaced" else tr("ONLINE_REPLACED")
	return ""
