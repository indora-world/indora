# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for online rides:
##   godot --headless --path game -s res://tests/test_online.gd [-- --server=http://127.0.0.1:17350]
## Without a server: the wire format (same bytes as the server's tests), the
## physics the server checks riders with, the exported map data, addresses,
## names, remote-rider interpolation, the HUD's online line, checking bad
## server addresses and the accounts on two servers. With --server (test.ps1 starts one): two riders sign in,
## meet in a ride, see each other, chat, are counted as online and ride a group.
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0
var _server := ""


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--server="):
			_server = a.trim_prefix("--server=")
	_run.call_deferred()


func _run() -> void:
	_test_codec()
	_test_physics_reference()
	_test_addresses_and_names()
	var valley := _test_maps()
	_test_remote_riders(valley)
	_test_note()
	await _test_server_check_offline()
	await _test_accounts()
	if _server != "":
		await _test_server(valley)
	else:
		print("  (no --server: skipping the end-to-end ride)")
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


## The same bytes the server's protocol test expects (server/src/protocol.rs).
func _test_codec() -> void:
	var b := RealtimeClient.encode_state(77, 3, 1234.5, 1.6, 9.87, 245, 91, RealtimeClient.FLAG_STANDING)
	check("codec: state golden vector", b.hex_encode() == "014d000300509a4410db03f5005b04", b.hex_encode())
	var no_server_flags := RealtimeClient.encode_state(1, 0, 0.0, 0.0, 0.0, 0, 0, 0xFF)
	check("codec: clients cannot set server flags", no_server_flags[14] == 7, str(no_server_flags[14]))
	var clamped := RealtimeClient.encode_state(1, 0, -5.0, 99.0, 99.0, 9999, 999, 0)
	check("codec: values clamped to what the server accepts",
		clamped.decode_float(4) == 0.0 and clamped.decode_s8(8) == 60 and clamped.decode_u16(9) == 4000 and clamped.decode_u16(11) == 3000 and clamped[13] == 220)
	# A snapshot with two riders, as encode_snapshot writes it.
	var s := StreamPeerBuffer.new()
	s.put_u8(2)
	s.put_u32(42)
	s.put_u32(123456)
	s.put_u8(2)
	for e: Array in [[7, 1, 100.25, 16, 812, 230, 88, 0], [9, 0, 5.5, -4, 0, 0, 0, 129]]:
		s.put_u16(e[0])
		s.put_u8(e[1])
		s.put_float(e[2])
		s.put_8(e[3])
		s.put_u16(e[4])
		s.put_u16(e[5])
		s.put_u8(e[6])
		s.put_u8(e[7])
	var snap := RealtimeClient.decode_snapshot(s.data_array)
	check("codec: snapshot header", snap.get("tick") == 42 and snap.get("server_ms") == 123456)
	var es: Array = snap.get("entries", [])
	check("codec: snapshot entries", es.size() == 2 and es[0].id == 7 and is_equal_approx(es[0].d, 100.25)
		and is_equal_approx(es[0].lane, 1.6) and is_equal_approx(es[0].speed, 8.12) and es[0].power == 230
		and es[1].id == 9 and is_equal_approx(es[1].lane, -0.4) and es[1].flags == 129, str(es))
	var cut := s.data_array.slice(0, s.data_array.size() - 1)
	check("codec: truncated snapshot rejected", RealtimeClient.decode_snapshot(cut).is_empty())


## Steady speeds the server's validator model computes (server/src/validate.rs).
func _test_physics_reference() -> void:
	for c: Array in [[200.0, 0.0, 9.426], [250.0, 6.0, 4.332]]:
		var p := RidePhysics.new()
		p.rider_mass = 75.0
		for i in 60 * 600:
			p.step(c[0], c[1], 1.0 / 60.0)
		check("physics: %d W at %d %% like the server" % [c[0], c[1]], absf(p.speed - c[2]) < 0.01, "%.3f m/s" % p.speed)


func _test_addresses_and_names() -> void:
	check("url: https anywhere", OnlineApi.check_url("https://ride.example.org") == "")
	check("url: http on this computer", OnlineApi.check_url("http://127.0.0.1:7350") == "" and OnlineApi.check_url("http://localhost:7350/")== ""
		and OnlineApi.check_url("http://[::1]:7350") == "")
	check("url: http elsewhere refused", OnlineApi.check_url("http://ride.example.org") == "ONLINE_ERR_HTTPS"
		and OnlineApi.check_url("http://localhost.evil.org") == "ONLINE_ERR_HTTPS" and OnlineApi.check_url("http://127.0.0.1.evil.org:80") == "ONLINE_ERR_HTTPS")
	check("url: other schemes refused", OnlineApi.check_url("ftp://x") == "ONLINE_ERR_URL" and OnlineApi.check_url("") == "ONLINE_ERR_NO_SERVER")
	check("name: kept when usable", OnlineApi.usable_name("  Flo Fürst ") == "Flo Fürst")
	check("name: odd characters dropped", OnlineApi.usable_name("Flo!<b>") == "Flob", OnlineApi.usable_name("Flo!<b>"))
	check("url: the server's name for the player", OnlineApi.host_of("https://indora.world/server") == "indora.world" and OnlineApi.host_of(" http://127.0.0.1:7350 ") == "127.0.0.1:7350")
	check("url: one spelling for the same server", OnlineApi.one_spelling(" https://Ride.Example.org/Game/ ") == "https://ride.example.org/Game"
		and OnlineApi.one_spelling("http://[::1]:7350/") == "http://[::1]:7350" and OnlineApi.one_spelling("") == "", OnlineApi.one_spelling(" https://Ride.Example.org/Game/ "))
	check("name: too short gets a default", OnlineApi.usable_name("x").begins_with("Rider "))


## The committed server map data still matches the maps (else the server would
## check riders against roads that are no longer there).
func _test_maps() -> Array[Route]:
	var dir := ProjectSettings.globalize_path("res://").path_join("../server/data/maps").simplify_path()
	var valley: Array[Route] = []
	for m: String in Route.MAP_ROUTES:
		var w := WorldGen.new(7, m)
		w.generate()
		var routes := Route.all(w)
		if m == WorldStyle.VALLEY:
			valley = routes
		var data := OnlineMaps.export_routes(m, routes)
		var text := FileAccess.get_file_as_string(dir.path_join(m + ".json"))
		var saved: Variant = JSON.parse_string(text)
		var ok: bool = saved is Dictionary and str(saved.get("version")) == data.version
		check("maps: %s matches server/data/maps (re-run tools/export_online_maps.gd if not)" % m, ok,
			"%s vs %s" % [data.version, str(saved.get("version")) if saved is Dictionary else "missing"])
		check("maps: %s version is cached" % m, OnlineMaps.version_of(m, routes) == data.version)
		var ids: Array = (data.routes as Array).map(func(r: Dictionary) -> String: return r.id)
		check("maps: %s route order is Route.all" % m, ids == routes.map(func(r: Route) -> String: return r.id))
	return valley


func _test_remote_riders(routes: Array[Route]) -> void:
	var rr := RemoteRiders.new()
	rr.draw_avatars = false
	rr.routes = routes
	root.add_child(rr)
	rr.set_info(5, "Ann", 2)
	var r: Route = routes[0]
	var e := func(d: float, speed: float, flags := 0) -> Dictionary:
		return {id = 5, route = 0, d = d, lane = 1.6, speed = speed, power = 200, cadence = 90, flags = flags}
	rr.push(1000, [e.call(10.0, 10.0)])
	rr.push(1200, [e.call(12.0, 10.0)])
	rr.push(1100, [e.call(99.0, 10.0)])       # out of order: ignored
	var near := r.position(11.0)
	rr.update(0.016, 1100.0 + RemoteRiders.INTERP_MS, near)
	var x: RemoteRiders.Remote = rr.riders[5]
	check("remote: interpolated between snapshots", absf(x.d - 11.0) < 0.01, "%.2f" % x.d)
	rr.update(0.016, 1500.0 + RemoteRiders.INTERP_MS, near)
	check("remote: extrapolated a little past the newest", absf(x.d - 15.0) < 0.01, "%.2f" % x.d)
	rr.update(0.016, 9000.0 + RemoteRiders.INTERP_MS, near)
	check("remote: gone after a long silence", not x.active)
	# Across the start / finish line it moves forward, not back round the lap.
	rr.push(10000, [e.call(r.length - 1.0, 10.0)])
	rr.push(10200, [e.call(1.0, 10.0)])
	rr.update(0.016, 10100.0 + RemoteRiders.INTERP_MS, near)
	check("remote: crosses the line forwards", x.d < 0.1 or x.d > r.length - 0.1, "%.2f of %.0f" % [x.d, r.length])
	# Paused at speed: the speed they will go on with is not one they ride now.
	rr.push(10300, [e.call(20.0, 9.0, RealtimeClient.FLAG_PAUSED)])
	rr.update(0.016, 10600.0 + RemoteRiders.INTERP_MS, near)
	check("remote: paused riders stand still", x.speed == 0.0 and absf(x.d - 20.0) < 0.01, "%.1f m/s at %.2f" % [x.speed, x.d])
	# Drafting: 3 m behind on the same line, not beside it, not when far.
	rr.push(10400, [e.call(53.0, 9.0)])
	rr.push(10600, [e.call(53.0, 9.0)])
	rr.update(0.016, 10600.0 + RemoteRiders.INTERP_MS, near)
	var fr := r.road_frame(50.0)
	var me := (fr[0] as Vector3) + (fr[2] as Vector3) * 1.6
	var f := rr.draft_factor(me, fr[1])
	check("remote: draft on the wheel", absf(f - PacePartner.draft_factor(3.0)) < 0.03, "%.3f (want %.3f)" % [f, PacePartner.draft_factor(3.0)])
	var beside := (fr[0] as Vector3) + (fr[2] as Vector3) * -0.4
	check("remote: no draft beside", rr.draft_factor(beside, fr[1]) == 1.0)
	check("remote: no draft ahead of it", rr.draft_factor(r.road_point(60.0, 1.6), r.road_frame(60.0)[1]) == 1.0)
	# Others see the chosen figure, also after a change; unknown ones fall back.
	rr.set_info(6, "Bea", 2, 1)
	check("remote: figure", (rr.riders[6] as RemoteRiders.Remote).figure == 1 and x.figure == 0)
	rr._make_avatar(rr.riders[6])
	var av: RiderAvatar = rr.riders[6].avatar
	check("remote: figure rides", av.person == "rider_woman" and av._figure != null)
	rr.set_info(6, "Bea", 2, 0)
	check("remote: figure changed", av.person == "" and av._figure == null and av._sk != null)
	rr.set_info(6, "Bea", 2, 99)
	check("remote: newer figure falls back", av.person in RiderProfile.PERSONS)
	rr.remove(6)
	rr.remove(5)
	check("remote: removed", rr.count() == 0)
	rr.queue_free()


## The HUD line: alone, or how many and who (the first names, then "+n").
func _test_note() -> void:
	var o := OnlineRide.new()
	o.remotes = RemoteRiders.new()
	o.remotes.draw_avatars = false
	check("hud: off is neither public nor group", not o.in_public() and not o.in_group())
	o.status = OnlineRide.Status.ONLINE
	check("hud: online without group is public", o.in_public() and not o.in_group())
	check("hud: nobody else in public", o.note() == tr("ONLINE_CARD_ALONE"), o.note())
	o.group_code = "ABC234"
	check("hud: nobody else in the group: pass the code on", o.note() == tr("ONLINE_CARD_SHARE"), o.note())
	var names := ["Gil", "anna", "Ben", "Cleo", "Dan", "Eve", "Finn"]
	for i in names.size():
		o.remotes.set_info(i + 1, names[i], 0)
	check("hud: rider count, the player included", o.rider_count() == 8, str(o.rider_count()))
	check("hud: with company there is nothing to say", o.note() == "", o.note())
	o.status = OnlineRide.Status.RETRYING
	check("hud: a lost connection is said", o.note() == tr("ONLINE_CARD_RETRYING"), o.note())
	o.remotes.clear()
	o.remotes.free()
	o.free()


## Checking a server address without a server: refused and bad addresses.
func _test_server_check_offline() -> void:
	var api := OnlineApi.new()
	api.transient = true
	root.add_child(api)
	var r := await _server_state(api, "http://127.0.0.1:9")
	check("check: nobody listening", r.state == "unreachable", str(r))
	r = await _server_state(api, "ftp://example.org")
	check("check: bad address", r.state == "ONLINE_ERR_URL", str(r))
	r = await _server_state(api, "http://192.0.2.1")
	check("check: plain http to another computer", r.state == "ONLINE_ERR_HTTPS", str(r))
	api.queue_free()


func _server_state(api: OnlineApi, url: String) -> Dictionary:
	var box := {}
	api.check_server(url, func(r: Dictionary) -> void: box.r = r)
	while not box.has("r"):
		await process_frame
	return box.r


## A small server for signing in and joining. It writes down what it is sent.
class StandIn extends Node:
	var url := ""
	var label := ""
	var epoch := 1                      # goes up: the access tokens given out so far are refused
	var got := ""                       # everything it was sent
	var secrets: Array[String] = []     # what only this server and the game may know
	var devices := {}
	var deleted := 0
	var _tcp := TCPServer.new()
	var _open: Dictionary[StreamPeerTCP, PackedByteArray] = {}

	func _init(l: String) -> void:
		label = l
		_tcp.listen(0, "127.0.0.1")
		url = "http://127.0.0.1:%d" % _tcp.get_local_port()

	func _process(_dt: float) -> void:
		while _tcp.is_connection_available():
			_open[_tcp.take_connection()] = PackedByteArray()
		for p: StreamPeerTCP in _open.keys():
			p.poll()
			if p.get_status() != StreamPeerTCP.STATUS_CONNECTED:
				_open.erase(p)
				continue
			if p.get_available_bytes() > 0:
				_open[p] += p.get_data(p.get_available_bytes())[1]
			var text := _open[p].get_string_from_utf8()
			var body := text.substr(text.find("\r\n\r\n") + 4) if text.contains("\r\n\r\n") else ""
			if text.begins_with("POST") and not body.ends_with("}") or not text.contains("\r\n\r\n"):
				continue          # the rest is still on its way
			got += text
			var answer := _answer(text.get_slice(" ", 0) + " " + text.get_slice(" ", 1), text, JSON.parse_string(body) if body != "" else {})
			var out := JSON.stringify(answer[1])
			p.put_data(("HTTP/1.1 %d X\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [answer[0], out.length(), out]).to_utf8_buffer())
			p.disconnect_from_host()
			_open.erase(p)

	func _answer(call: String, text: String, body: Dictionary) -> Array:
		var access := "access-%s-%d" % [label, epoch]
		match call:
			"POST /v1/auth/device":
				if not devices.has(body.device_id) and not body.has("name"):
					return [400, {error = "name"}]
				devices[body.device_id] = body.secret
				secrets.append_array([body.device_id, body.secret])
				return [200, _session(access)]
			"POST /v1/auth/refresh":
				return [200, _session(access)] if str(body.refresh_token).begins_with("refresh-" + label) else [401, {error = "auth_failed"}]
		if not text.contains("Bearer " + access + "\r\n"):
			return [401, {error = "bad_token"}]
		if call == "DELETE /v1/me":
			deleted += 1
		return [200, {id = label}]

	func _session(access: String) -> Dictionary:
		var refresh := "refresh-%s-%d" % [label, epoch]
		secrets.append_array([access, refresh])
		return {access_token = access, expires_in = 900, refresh_token = refresh, account = {id = label, name = "Anna", kit = 1, figure = 0}}


## Every server has its own account, and gets nothing that belongs to another one.
func _test_accounts() -> void:
	var a := StandIn.new("one")
	var b := StandIn.new("two")
	root.add_child(a)
	root.add_child(b)
	var api := OnlineApi.new()
	api.transient = true
	root.add_child(api)
	check("account: a ride on one server", await _ride_at(a, api) == 200)
	check("account: and on another one right after it", await _ride_at(b, api) == 200)
	check("account: that one gets nothing the first one knows", a.secrets.size() == 4 and not a.secrets.any(func(s: String) -> bool: return b.got.contains(s)))
	check("account: back on the first one with the same account", await _ride_at(a, api) == 200 and a.devices.size() == 1
		and not b.secrets.any(func(s: String) -> bool: return a.got.contains(s)))
	a.epoch = 2
	check("account: a sign-in the server no longer takes is replaced at once", await _ride_at(a, api) == 200 and a.devices.size() == 1)
	# The file with the keys: for every server its own.
	var file := "user://test_online_keys.cfg"
	api._put_keys("http://[::1]:7350", {id = "gh-six", secret = "s", refresh = "r"})
	api.save_keys(file)
	api.queue_free()
	api = OnlineApi.new()
	api.transient = true
	root.add_child(api)
	api.load_keys(file)
	check("account: the keys are there after a restart", api.has_account(a.url + "/") and api.has_account(b.url) and api.has_account("http://[::1]:7350") and not api.has_account("https://example.org"))
	check("account: and the server knows them", await _ride_at(b, api) == 200 and b.devices.size() == 1)
	var gone: Dictionary = await api.delete_account(b.url)
	check("account: deleting it on one server leaves the others alone", gone.code == 200 and b.deleted == 1 and a.deleted == 0 and not api.has_account(b.url) and api.has_account(a.url), "%s, %d and %d deleted" % [gone, b.deleted, a.deleted])
	# A file from before: one set of keys, for the server in the settings.
	var old := ConfigFile.new()
	old.set_value("device", "id", a.devices.keys()[0])
	old.set_value("device", "secret", a.devices.values()[0])
	old.set_value("session", "refresh", "refresh-one-1")
	old.save(file)
	api.queue_free()
	api = OnlineApi.new()
	api.transient = true
	api.base_url = a.url
	root.add_child(api)
	api.load_keys(file)
	check("account: keys from an older version go on with the server in use", api.has_account(a.url) and not api.has_account(b.url)
		and await _ride_at(a, api) == 200 and a.devices.size() == 1)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
	for n: Node in [api, a, b]:
		n.queue_free()


func _ride_at(server: StandIn, api: OnlineApi) -> int:
	api.base_url = server.url
	await api.ensure_session("Anna")
	return (await api.join("valley", "1", "")).code


## Two riders against a real server.
func _test_server(routes: Array[Route]) -> void:
	var a := await _rider("Anna")
	var b := await _rider("Ben")
	if a.is_empty() or b.is_empty():
		check("server: sign in", false)
		return
	var version := OnlineMaps.version_of("valley", routes)
	var ja: Dictionary = await (a.api as OnlineApi).join("valley", version, "", 68.4)
	var jb: Dictionary = await (b.api as OnlineApi).join("valley", version, "")
	check("server: join", ja.code == 200 and jb.code == 200, "%d %d %s" % [ja.code, jb.code, ja.error])
	if ja.code != 200 or jb.code != 200:
		return
	check("server: same public room", ja.body.room == jb.body.room)
	var old: Dictionary = await (a.api as OnlineApi).join("valley", "0000", "")
	check("server: old map version refused", old.code == 409 and old.error == "map_version", str(old))
	var ca := _client(ja.body)
	var cb := _client(jb.body)
	var seen := {a = [], b = [], chat = []}
	cb.snapshot.connect(func(_ms: int, entries: Array) -> void: seen.b.append_array(entries))
	ca.chat.connect(func(_id: int, n: String, text: String) -> void: seen.chat.append("%s: %s" % [n, text]))
	var t := 0.0
	var d := 100.0
	while t < 3.0:
		await process_frame
		var dt := 1.0 / 30.0
		t += dt
		ca.poll()
		cb.poll()
		if ca.is_open() and cb.is_open():
			d += 8.0 * dt
			if fmod(t, 0.2) < dt:
				ca.send_state(0, d, 1.6, 8.0, 200, 90, 0)
				cb.send_state(0, d - 5.0, 1.6, 8.0, 200, 90, 0)
		if absf(t - 1.5) < dt * 0.5:
			cb.send_chat("on your wheel")
		OS.delay_msec(int(dt * 1000.0))
	check("server: welcome with ids", ca.my_id > 0 and cb.my_id > 0 and ca.my_id != cb.my_id)
	var of_a: Array = (seen.b as Array).filter(func(x: Dictionary) -> bool: return x.id == ca.my_id)
	check("server: B sees A", of_a.size() >= 3, "%d states" % of_a.size())
	check("server: A's position arrives", not of_a.is_empty() and absf(float(of_a[-1].d) - d) < 10.0,
		"%.1f vs %.1f" % [float(of_a[-1].d) if not of_a.is_empty() else -1.0, d])
	check("server: chat", "Ben: on your wheel" in seen.chat, str(seen.chat))
	# Both are counted in /v1/info (after the realtime part's next heartbeat).
	var info := {}
	for i in 30:
		info = await _server_state(a.api, _server)
		if int(info.riders) >= 2:
			break
		for k in 6:
			await process_frame
			ca.poll()
			cb.poll()
			OS.delay_msec(16)
	check("check: server reachable, riders counted", info.state == "ok" and int(info.riders) >= 2 and int((info.maps as Dictionary).get("valley", 0)) >= 2, str(info))
	var wrong := await _server_state(a.api, _server.trim_suffix("/") + "/nope")
	check("check: no game server there", wrong.state == "not_server", str(wrong))
	ca.close()
	cb.close()
	# Group ride: a code for the host, the friend joins with it.
	var g: Dictionary = await (a.api as OnlineApi).join("valley", version, "new")
	var code := str(g.body.get("code", ""))
	var f: Dictionary = await (b.api as OnlineApi).join("valley", version, code.to_lower())
	check("server: group ride", g.code == 200 and code.length() == 6 and f.code == 200 and f.body.room == g.body.room, "code %s, %d / %d" % [code, g.code, f.code])
	var none: Dictionary = await (b.api as OnlineApi).join("valley", version, "ZZZZZZ")
	check("server: unknown group", none.code == 404 and none.error == "unknown_group")
	# Joining by code alone: whatever map is guessed, the group's own comes back.
	var ride := OnlineRide.new()
	ride.api = b.api
	var profile := RiderProfile.new()
	profile.rider_name = "Ben"
	var same: Dictionary = await ride.group_map(code, "valley", profile)
	var other: Dictionary = await ride.group_map(code.to_lower(), "volcano", profile)
	check("server: a group's map is found from its code", same.error == "" and same.map == "valley" and other.error == "" and other.map == "valley", "%s / %s" % [same, other])
	var gone: Dictionary = await ride.group_map("ZZZZZZ", "valley", profile)
	check("server: a wrong code says so", gone.map == "" and gone.error != "", str(gone))
	ride.free()
	var api: OnlineApi = a.api
	var mine: Dictionary = await api.my_data()
	check("server: a rider can see everything stored, and no weight is",
		mine.code == 200 and mine.body.get("name") == "Anna" and str(mine.body.get("id", "")) != "" and mine.body.has("last_seen_at") and not mine.body.has("weight_kg"), str(mine))
	var del: Dictionary = await api.delete_account()
	check("server: account deleted", del.code == 204 and not api.has_account(), str(del.code))
	var none_left: Dictionary = await api.my_data()
	check("server: looking at the data makes no account", none_left.code == 404 and not api.has_account(), str(none_left))
	# An account the server gave up after a year.
	api._put_keys(_server, {id = "gh-000000000000000000000000000000000000", secret = OnlineApi._b64url(Crypto.new().generate_random_bytes(32))})
	none_left = await api.my_data()
	check("server: nor does it for a device the server forgot", none_left.code == 404 and none_left.error == "no_account", str(none_left))
	del = await api.delete_account()
	check("server: deleting it then clears this computer", del.code == 404 and not api.has_account(), str(del.code))


func _rider(rider_name: String) -> Dictionary:
	var api := OnlineApi.new()
	api.transient = true
	api.base_url = _server
	root.add_child(api)
	var r: Dictionary = await api.ensure_session(rider_name)
	check("server: %s signs in" % rider_name, r.code == 200 and api._keys_for(_server).account.get("name") == rider_name, "%d %s" % [r.code, r.error])
	return {api = api} if r.code == 200 else {}


func _client(join: Dictionary) -> RealtimeClient:
	var c := RealtimeClient.new()
	c.connect_to(str(join.ws_url), str(join.ticket))
	return c
