# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name OnlineApi
extends Node
## Client of the server's HTTP API (docs/PROTOCOL.md): sign-in, profile and
## joining rides. Every call is a coroutine returning {code, body, error}.
##
## The account belongs to this computer and to one server: a random device id
## and secret are made on first use and kept in user://online.cfg with the
## current refresh token (no password, no e-mail), for every server its own.
## Access tokens stay in memory. Other hosts than this computer are only
## reached over https.

const PATH := "user://online.cfg"
const TIMEOUT := 10.0

## What this computer signs in to one server with. Nothing of it goes to another.
class Keys:
	var server := ""
	var device_id := ""
	var secret := ""
	var refresh := ""
	var access := ""
	var access_until := 0.0
	var account := {}           # {id, name, kit, figure, ...} once signed in


var base_url := ""
var transient := false          # tests: keep nothing on disk
var _keys: Dictionary[String, Keys] = {}        # by server


func _ready() -> void:
	if not transient:
		load_keys()


func load_keys(cfg_path := PATH) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(cfg_path) != OK:
		return
	var servers: Variant = cfg.get_value("online", "servers", {})
	if servers is Dictionary:
		for server: Variant in servers:
			if servers[server] is Dictionary:
				_put_keys(str(server), servers[server])
	# A file from before every server had its own keys: they are for the one in use.
	if cfg.has_section_key("device", "id") and base_url.strip_edges() != "" and not has_account():
		_put_keys(base_url, {id = cfg.get_value("device", "id"), secret = cfg.get_value("device", "secret", ""),
			refresh = cfg.get_value("session", "refresh", "")})


func save_keys(cfg_path := PATH) -> void:
	if transient and cfg_path == PATH:
		return
	var servers := {}
	for k: Keys in _keys.values():
		if k.device_id != "":
			servers[k.server] = {id = k.device_id, secret = k.secret, refresh = k.refresh}
	var cfg := ConfigFile.new()
	cfg.set_value("online", "servers", servers)
	cfg.save(cfg_path)


func _put_keys(url: String, v: Dictionary) -> void:
	var k := _keys_for(url)
	k.device_id = str(v.get("id", ""))
	k.secret = str(v.get("secret", ""))
	k.refresh = str(v.get("refresh", ""))


## The keys for the server at url, still empty before the first sign-in there.
func _keys_for(url: String) -> Keys:
	var server := one_spelling(url)
	if not _keys.has(server):
		_keys[server] = Keys.new()
		_keys[server].server = server
	return _keys[server]


## "" if url can be used as the server address, else a string key why not.
static func check_url(url: String) -> String:
	var u := url.strip_edges()
	if u == "":
		return "ONLINE_ERR_NO_SERVER"
	if u.begins_with("https://"):
		return ""
	if u.begins_with("http://"):
		var host := u.trim_prefix("http://").get_slice("/", 0)
		if host.begins_with("["):
			host = host.substr(0, host.find("]") + 1)
		elif host.contains(":"):
			host = host.get_slice(":", 0)
		if host in ["localhost", "127.0.0.1", "[::1]"]:
			return ""
		return "ONLINE_ERR_HTTPS"
	return "ONLINE_ERR_URL"


## The server's name in an address, for the player to read.
static func host_of(url: String) -> String:
	return url.strip_edges().get_slice("://", 1).get_slice("/", 0)


## An address as it is kept, however it was typed: "https://Example.org/ride/"
## is the same server as "https://example.org/ride".
static func one_spelling(url: String) -> String:
	var u := url.strip_edges().rstrip("/")
	var host := host_of(u)
	return u.replace("://" + host, "://" + host.to_lower())


## A display name the server accepts: 3-24 characters of letters, digits,
## spaces and - _ . ' with at least two letters or digits.
static func usable_name(n: String) -> String:
	var s := ""
	var alnum := 0
	for c in n.strip_edges():
		var letter := c.to_upper() != c.to_lower() or c.is_valid_int()
		if letter or c in " -_.'":
			s += c
			alnum += 1 if letter else 0
	s = s.strip_edges().left(24)
	return s if s.length() >= 3 and alnum >= 2 else "Rider %04d" % (randi() % 10000)


## There are keys for the server at url.
func has_account(url := base_url) -> bool:
	var k: Keys = _keys.get(one_spelling(url))
	return k != null and k.device_id != ""


## Signs in (refreshing or with the device secret) unless a token is still valid.
## A device the server does not know gets an account, unless create is off: then
## the answer is 404 no_account.
func ensure_session(rider_name: String, create := true) -> Dictionary:
	return await _sign_in(_keys_for(base_url), rider_name, create)


func _sign_in(k: Keys, rider_name: String, create: bool) -> Dictionary:
	if k.access != "" and Time.get_ticks_msec() / 1000.0 < k.access_until - 30.0:
		return {code = 200, body = k.account, error = ""}
	if k.refresh != "":
		var r := await _call(k.server, HTTPClient.METHOD_POST, "/v1/auth/refresh", {refresh_token = k.refresh})
		if r.code == 200:
			_take_session(k, r.body)
			return r
		k.refresh = ""
		if r.code != 401:
			return r
	if k.device_id == "":
		if not create:
			return {code = 404, body = {}, error = "no_account"}
		k.device_id = "gh-" + Crypto.new().generate_random_bytes(18).hex_encode()
		k.secret = _b64url(Crypto.new().generate_random_bytes(32))
	var who := {device_id = k.device_id, secret = k.secret}
	if create:
		who.name = usable_name(rider_name)
	var r2 := await _call(k.server, HTTPClient.METHOD_POST, "/v1/auth/device", who)
	if r2.code == 200:
		_take_session(k, r2.body)
	elif not create and r2.code == 400 and r2.error == "name":     # only a new device needs one
		return {code = 404, body = {}, error = "no_account"}
	return r2


## Asks for a place in a ride: group "" (public), "new" or a group code.
## weight (kg, 0: not told) serves the server's plausibility checks of this ride.
## Returns the server's answer: body {ws_url, ticket, room, code, tick_hz}.
func join(map_id: String, map_version: String, group: String, weight := 0.0) -> Dictionary:
	var k := _keys_for(base_url)
	var body := {map = map_id, map_version = map_version, protocol = RealtimeClient.PROTOCOL}
	if group != "":
		body.group = group
	if weight > 0.0 and not k.account.has("weight_kg"):     # older servers refuse the field
		body.weight_kg = clampf(roundf(weight), 30.0, 200.0)
	return await _call_signed_in(k, HTTPClient.METHOD_POST, "/v1/rides/join", body)


## What the server offers: {protocol, maps: {id: version}, ...}.
func info() -> Dictionary:
	return await _call(base_url, HTTPClient.METHOD_GET, "/v1/info")


## Keeps the account's name, kit and figure like the local profile.
func sync_profile(p: RiderProfile) -> Dictionary:
	var k := _keys_for(base_url)
	var want := {name = usable_name(p.rider_name), kit = p.kit}
	if k.account.has("figure"):     # older servers refuse the field
		want.figure = p.figure
	if str(k.account.get("name", "")) == want.name and int(k.account.get("kit", -1)) == want.kit \
			and int(k.account.get("figure", 0)) == int(want.get("figure", 0)):
		return {code = 200, body = k.account, error = ""}
	var r := await _call_signed_in(k, HTTPClient.METHOD_PATCH, "/v1/me", want)
	if r.code == 200:
		k.account = r.body
	return r


## Everything the server at url stores about the account there (never makes one).
func my_data(url := base_url) -> Dictionary:
	var k := _keys_for(url)
	var r := await _sign_in(k, "", false)
	if r.code != 200:
		return r
	return await _call_signed_in(k, HTTPClient.METHOD_GET, "/v1/me")


## Deletes the account on the server at url and forgets this computer's keys for it.
func delete_account(url := base_url) -> Dictionary:
	var k := _keys_for(url)
	var r := {code = 200, body = {}, error = ""}
	if k.device_id != "":
		r = await _sign_in(k, "", false)
		if r.code == 200:
			r = await _call_signed_in(k, HTTPClient.METHOD_DELETE, "/v1/me")
	if r.code in [200, 204, 404]:
		_keys.erase(k.server)
		save_keys()
	return r


func _take_session(k: Keys, b: Dictionary) -> void:
	k.access = str(b.get("access_token", ""))
	k.access_until = Time.get_ticks_msec() / 1000.0 + float(b.get("expires_in", 0))
	k.refresh = str(b.get("refresh_token", ""))
	k.account = b.get("account", {})
	save_keys()


## Asks the server at url for /v1/info and calls done({state, riders, maps}):
## state is "ok", "unreachable", "not_server", "update" (another protocol)
## or a check_url() key; riders is -1 if the server gives no count, maps
## {map id: riders}. done is skipped when its object is gone (a closed screen).
func check_server(url: String, done: Callable) -> void:
	var r := await _call(url, HTTPClient.METHOD_GET, "/v1/info")
	var body: Dictionary = r.body
	var out := {state = "ok", riders = -1, maps = {}}
	if int(r.code) == 0:
		out.state = str(r.error) if str(r.error) != "ONLINE_ERR_NETWORK" else "unreachable"
	elif int(r.code) != 200 or not body.has("protocol"):
		out.state = "not_server"
	elif int(body.protocol) != RealtimeClient.PROTOCOL:
		out.state = "update"
	var online: Variant = body.get("online")
	if out.state == "ok" and online is Dictionary:
		out.riders = int(online.get("riders", 0))
		var maps: Variant = online.get("maps")
		out.maps = maps if maps is Dictionary else {}
	if done.is_valid():
		done.call(out)


## A call for somebody who is signed in. A server that refuses the token before its
## time is over (it was set up anew, or this computer slept) gets a new sign-in.
func _call_signed_in(k: Keys, method: HTTPClient.Method, path: String, body: Variant = null) -> Dictionary:
	var r := await _call(k.server, method, path, body, k.access)
	if r.code != 401:
		return r
	k.access = ""
	var again := await _sign_in(k, "", false)
	return await _call(k.server, method, path, body, k.access) if again.code == 200 else r


func _call(url: String, method: HTTPClient.Method, path: String, body: Variant = null, access := "") -> Dictionary:
	var root := url.strip_edges()
	var why := check_url(root)
	if why != "":
		return {code = 0, body = {}, error = why}
	var headers := PackedStringArray(["Accept: application/json"])
	if body != null:
		headers.append("Content-Type: application/json")
	if access != "":
		headers.append("Authorization: Bearer " + access)
	var req := HTTPRequest.new()
	req.timeout = TIMEOUT
	req.max_redirects = 0
	add_child(req)
	var err := req.request(root.trim_suffix("/") + path, headers, method, JSON.stringify(body) if body != null else "")
	if err != OK:
		req.queue_free()
		return {code = 0, body = {}, error = "ONLINE_ERR_NETWORK"}
	var res: Array = await req.request_completed
	req.queue_free()
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS:
		return {code = 0, body = {}, error = "ONLINE_ERR_NETWORK"}
	var code := int(res[1])
	var text := (res[3] as PackedByteArray).get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(text) if text.strip_edges().begins_with("{") else null
	var data: Dictionary = parsed if parsed is Dictionary else {}
	return {code = code, body = data, error = str(data.get("error", "http_%d" % code)) if code >= 400 else ""}


static func _b64url(b: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(b).replace("+", "-").replace("/", "_").replace("=", "")
