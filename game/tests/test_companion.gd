# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless loopback (127.0.0.1) automated checks for the phone companion.
## Never touches real BLE or external networks.

var failures := 0


func check(test_name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", test_name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_settings_defaults_and_persistence()
	_test_qr_code()
	_test_private_ip_filter()
	_test_snapshot_route_json()
	await _test_companion_server_loopback()
	await _test_sleeping_phone()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _test_settings_defaults_and_persistence() -> void:
	var settings_script: GDScript = load("res://scripts/core/settings.gd")
	var s: Node = settings_script.new()
	s.set("transient", true)
	check("settings: companion disabled by default", bool(s.get("companion_enabled")) == false and int(s.get("companion_port")) == 7380)
	var tmp := OS.get_cache_dir().path_join("indora_test_companion_settings.cfg")
	s.set("companion_enabled", true)
	s.set("companion_port", 7490)
	s.call("save_settings", tmp)
	var s2: Node = settings_script.new()
	s2.set("transient", true)
	s2.call("load_settings", tmp)
	check("settings: persistence",
		bool(s2.get("companion_enabled")) == true and int(s2.get("companion_port")) == 7490)
	var raw_cfg := FileAccess.get_file_as_string(tmp)
	check("settings: no secrets or device labels persisted",
		not raw_cfg.contains("pin") and not raw_cfg.contains("token") and not raw_cfg.contains("device_label"))
	DirAccess.remove_absolute(tmp)
	s.free()
	s2.free()


func _test_qr_code() -> void:
	var qr := QrCode.new()
	check("qr: short payload encodes as Version 1 (21x21)", qr.set_payload("hello") and qr.matrix_size() == 21)
	check("qr: top-left finder center dark", qr.module_at(3, 3) and qr.module_at(0, 0) and not qr.module_at(1, 1))
	check("qr: top-right & bottom-left finders intact", qr.module_at(17, 3) and qr.module_at(3, 17))
	var v1_timing_ok := true
	for i in range(8, qr.matrix_size() - 8):
		var expect := (i % 2) == 0
		if qr.module_at(i, 6) != expect or qr.module_at(6, i) != expect:
			v1_timing_ok = false
			break
	check("qr: V1 timing patterns intact across (8..dim-9)", v1_timing_ok)
	var url62 := "http://192.168.100.100:7380/#t=0123456789abcdef0123456789abcdef"
	check("qr: 62-byte pairing URL encodes cleanly", qr.set_payload(url62) and qr.matrix_size() >= 33, "size=%d" % qr.matrix_size())
	var dim := qr.matrix_size()
	var url_timing_ok := true
	for i in range(8, dim - 8):
		var expect := (i % 2) == 0
		if qr.module_at(i, 6) != expect or qr.module_at(6, i) != expect:
			url_timing_ok = false
			break
	check("qr: URL timing patterns intact across (8..dim-9)", url_timing_ok)
	check("qr: dark module set at (8, dim-8)", qr.module_at(8, dim - 8))
	check("qr: empty payload rejected", not qr.set_payload("") and qr.matrix_size() == 0)
	check("qr: oversize payload rejected cleanly", not qr.set_payload("a".repeat(200)))
	qr.free()


func _test_private_ip_filter() -> void:
	for ok_ip: String in ["127.0.0.1", "192.168.1.5", "10.0.0.2", "172.16.0.1", "172.31.255.254", "169.254.1.1", "::1", "0:0:0:0:0:0:0:1", "fc00::1", "fe80::1", "::ffff:192.168.0.10"]:
		check("ip: private allowed (%s)" % ok_ip, CompanionServer.is_private_ip(ok_ip))
	for bad_ip: String in ["8.8.8.8", "1.1.1.1", "172.15.0.1", "172.32.0.1", "192.169.0.1", "2001:db8::1", ""]:
		check("ip: public rejected (%s)" % bad_ip, not CompanionServer.is_private_ip(bad_ip))


func _test_snapshot_route_json() -> void:
	var r := RouteInfo.new()
	r.id = "lake"
	r.length = 12345.0
	r.climb = 180.0
	r._plan = PackedVector2Array([Vector2(0, 0), Vector2(100, 200), Vector2(0, 0)])
	r.profile = PackedFloat32Array([10.0, 25.0, 10.0])
	r.segments = [{id = "s1", kind = "climb", name_key = "SEG_TEST", a = 100.0, b = 500.0, grade = 5.5}]
	var rj := CompanionSnapshot.route_json(r, 3)
	check("snapshot: route_json fields", int(rj.version) == 3 and str(rj.id) == "lake" and (rj.plan as Array).size() == 3 and (rj.segments as Array).size() == 1)


func _test_companion_server_loopback() -> void:
	var srv := CompanionServer.new()
	root.add_child(srv)
	var dispatched: Array[String] = []
	var test_route := RouteInfo.new()
	test_route.id = "lake"
	test_route.length = 8000.0
	test_route.climb = 90.0
	test_route._plan = PackedVector2Array([Vector2(0, 0), Vector2(500, 0), Vector2(500, 500), Vector2(0, 0)])
	test_route.profile = PackedFloat32Array([50.0, 75.0, 60.0, 50.0])
	srv.snapshot_provider = func() -> Dictionary:
		return {riding = true, power_w = 235, cadence_rpm = 90, hr_bpm = 152, route_id = "lake", route_version = 1}
	srv.route_provider = func() -> Dictionary:
		return CompanionSnapshot.route_json(test_route, 1)
	srv.command_handler = func(cmd: String, _args: Dictionary) -> bool:
		dispatched.append(cmd)
		return cmd in ["shift_up", "camera_cycle", "toggle_pause", "workout_skip"]

	var err := srv.start_loopback(0)
	check("server: starts on 127.0.0.1 ephemeral port", err == OK and srv.is_listening() and srv.port() > 0, "port=%d" % srv.port())
	check("server: 6-digit PIN & 32-hex QR token generated", srv.pin().length() == 6 and srv.qr_token().length() == 32)
	var port := srv.port()

	# Static PWA bundle & path traversal check.
	var r_idx := await _http_req(srv, port, "GET", "/", {}, "")
	check("http: GET / serves index.html (200)", r_idx.code == 200 and str(r_idx.body).contains("Indora Companion"))
	var r_man := await _http_req(srv, port, "GET", "/manifest.webmanifest", {}, "")
	check("http: GET /manifest.webmanifest (200)", r_man.code == 200 and str(r_man.body).contains("standalone"))
	var r_trav := await _http_req(srv, port, "GET", "/../project.godot", {}, "")
	check("http: path traversal rejected (404)", r_trav.code == 404)

	# /api/info open, /api/route & /ws require auth.
	var r_info := await _http_req(srv, port, "GET", "/api/info", {}, "")
	var info_json: Variant = JSON.parse_string(str(r_info.body))
	check("http: GET /api/info returns protocol 1", r_info.code == 200 and info_json is Dictionary and int((info_json as Dictionary).get("protocol", 0)) == 1)

	var r_noauth := await _http_req(srv, port, "GET", "/api/route", {}, "")
	check("auth: unauthenticated GET /api/route returns 401", r_noauth.code == 401)
	var r_ws_noauth := await _http_req(srv, port, "GET", "/ws", {"Upgrade": "websocket", "Connection": "Upgrade", "Sec-WebSocket-Key": "dGhlIHNhbXBsZSBub25jZQ=="}, "")
	check("auth: unauthenticated GET /ws returns 401", r_ws_noauth.code == 401)

	# PIN exchange succeeds, QR token exchange succeeds.
	var r_pair := await _http_req(srv, port, "POST", "/api/pair", {"Content-Type": "application/json"}, JSON.stringify({pin = srv.pin()}))
	var pair_json: Variant = JSON.parse_string(str(r_pair.body))
	var token := str((pair_json as Dictionary).get("token", "")) if pair_json is Dictionary else ""
	check("auth: valid PIN exchange grants 32-hex session token", r_pair.code == 200 and token.length() == 32)

	var r_qr := await _http_req(srv, port, "POST", "/api/pair", {"Content-Type": "application/json"}, JSON.stringify({qr_token = srv.qr_token()}))
	var qr_json: Variant = JSON.parse_string(str(r_qr.body))
	var qr_sess := str((qr_json as Dictionary).get("token", "")) if qr_json is Dictionary else ""
	check("auth: valid QR token exchange grants session token", r_qr.code == 200 and qr_sess.length() == 32)

	# Authenticated GET /api/route.
	var r_route := await _http_req(srv, port, "GET", "/api/route", {"Authorization": "Bearer " + token}, "")
	var route_json: Variant = JSON.parse_string(str(r_route.body))
	check("http: authenticated GET /api/route returns geometry",
		r_route.code == 200 and route_json is Dictionary and str((route_json as Dictionary).get("id", "")) == "lake"
		and ((route_json as Dictionary).get("plan", []) as Array).size() == 4)

	# WebSocket handshake, live telemetry, route_changed, and command dispatch.
	var ws := WebSocketPeer.new()
	var ws_err := ws.connect_to_url("ws://127.0.0.1:%d/ws?token=%s" % [port, token])
	check("ws: connect_to_url initiated", ws_err == OK)
	var opened := false
	for _i in 60:
		srv.poll(0.05)
		ws.poll()
		if ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			opened = true
			break
		await process_frame
	check("ws: RFC 6455 upgrade succeeded", opened and srv.client_count() == 1)

	var got_telemetry := false
	var got_route_changed := false
	var acked: Array[String] = []
	if opened:
		srv.notify_route_changed(2, "lake_rev")
		for cmd: String in ["shift_up", "camera_cycle", "toggle_pause", "workout_skip"]:
			ws.send_text(JSON.stringify({t = "cmd", cmd = cmd, args = {}}))
		for _i in 60:
			srv.poll(0.05)
			ws.poll()
			while ws.get_available_packet_count() > 0:
				var pkt := ws.get_packet().get_string_from_utf8()
				var msg: Variant = JSON.parse_string(pkt)
				if msg is Dictionary:
					var d: Dictionary = msg
					if str(d.get("t", "")) == "telemetry" and int((d.get("data", {}) as Dictionary).get("power_w", 0)) == 235:
						got_telemetry = true
					elif str(d.get("t", "")) == "route_changed" and int(d.get("version", 0)) == 2:
						got_route_changed = true
					elif str(d.get("t", "")) == "ack" and bool(d.get("ok", false)):
						acked.append(str(d.get("cmd", "")))
			if got_telemetry and got_route_changed and acked.size() == 4:
				break
			await process_frame
	check("ws: received live telemetry JSON", got_telemetry)
	check("ws: received route_changed event", got_route_changed)
	check("ws: all 4 core commands dispatched & acked", acked.size() == 4 and dispatched.size() == 4, str(acked))

	# Unmasked client WS frame rejected with RFC 6455 close code 1002.
	var unmasked_code := await _ws_send_unmasked_and_read_close(srv, port, qr_sess)
	check("ws: unmasked client frame closed with 1002", unmasked_code == 1002, "code=%d" % unmasked_code)

	# Regenerate PIN -> closes active WS with 4401 and invalidates old token.
	var old_pin := srv.pin()
	srv.regenerate_pin()
	check("auth: regenerate_pin rotates PIN & drops clients", srv.pin() != old_pin and srv.client_count() == 0)
	var closed_code := -1
	for _i in 30:
		srv.poll(0.02)
		ws.poll()
		if ws.get_ready_state() == WebSocketPeer.STATE_CLOSED:
			closed_code = ws.get_close_code()
			break
		await process_frame
	check("ws: active peer closed with 4401 on PIN regen", closed_code == 4401, "code=%d" % closed_code)
	var r_revoked := await _http_req(srv, port, "GET", "/api/route", {"Authorization": "Bearer " + token}, "")
	check("auth: previous session token invalidated after regen", r_revoked.code == 401)

	# Rate limiting: 5 bad PINs -> 401, 6th -> 429.
	var bad_codes: Array[int] = []
	for _k in 5:
		var rb := await _http_req(srv, port, "POST", "/api/pair", {"Content-Type": "application/json"}, JSON.stringify({pin = "999999"}))
		bad_codes.append(rb.code)
	var r_rate := await _http_req(srv, port, "POST", "/api/pair", {"Content-Type": "application/json"}, JSON.stringify({pin = "999999"}))
	check("auth: 5 failed PIN attempts return 401, 6th returns 429",
		bad_codes == [401, 401, 401, 401, 401] and r_rate.code == 429, "codes=%s,6th=%d" % [str(bad_codes), r_rate.code])

	srv.stop()
	check("server: stop() closes listener & clears PIN", not srv.is_listening() and srv.pin() == "")
	srv.queue_free()


## A phone that went to sleep is still connected, but takes nothing any more.
func _test_sleeping_phone() -> void:
	var srv := CompanionServer.new()
	get_root().add_child(srv)
	srv.set_process(false)
	srv.start_loopback(0)
	var token := srv._issue_token()
	var phone := await _ask(srv, "GET /ws?token=%s HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n" % token)
	var values := CompanionSnapshot.build(null)
	var start := Time.get_ticks_msec()
	for i in 2400:        # ten minutes of riding
		values.nr = i
		srv.broadcast_telemetry(values)
	var took := Time.get_ticks_msec() - start
	check("ws: a sleeping phone does not hold the game up", took < 2000 and srv.client_count() == 1, "%d ms" % took)

	var got := await _read_all(srv, phone)
	values.nr = 9999
	srv.broadcast_telemetry(values)
	got.append_array(await _read_all(srv, phone))
	var nrs := _telemetry_numbers(got)
	check("ws: once awake it gets whole messages, and the newest", nrs.size() > 10 and nrs[-1] == 9999, "%d messages, the last one nr. %s" % [nrs.size(), nrs[-1] if not nrs.is_empty() else "-"])

	for i in 2400:
		srv.broadcast_telemetry(values)
	for buffer: SendBuffer in srv._out.values():
		buffer._took_ms -= SendBuffer.GIVE_UP_MS
	srv.poll(0.0)
	check("ws: a phone that sleeps on is dropped", srv.client_count() == 0 and srv._out.is_empty())

	srv.route_provider = func() -> Dictionary: return {points = range(300000)}
	var slow := await _ask(srv, "GET /api/route?token=%s HTTP/1.1\r\nHost: x\r\n\r\n" % token)
	for _i in 20:
		srv.poll(0.0)
		await process_frame
	var answer := (await _read_all(srv, slow)).get_string_from_ascii()
	var length := int(answer.get_slice("Content-Length: ", 1).get_slice("\r\n", 0))
	check("http: a long answer reaches a slow phone whole", length > 1500000 and answer.length() - answer.find("\r\n\r\n") - 4 == length, "%d of %d bytes" % [answer.length(), length])
	check("http: and the connection is closed after it", srv._http_peers.is_empty() and srv._out.is_empty())
	srv.stop()
	srv.queue_free()


## Sends a request and does not read the answer.
func _ask(srv: CompanionServer, request: String) -> StreamPeerTCP:
	var tcp := StreamPeerTCP.new()
	tcp.connect_to_host("127.0.0.1", srv.port())
	while tcp.get_status() == StreamPeerTCP.STATUS_CONNECTING:
		tcp.poll()
		await process_frame
	tcp.put_data(request.to_ascii_buffer())
	for _i in 10:
		srv.poll(0.0)
		await process_frame
	return tcp


## Reads until nothing has come for a while.
func _read_all(srv: CompanionServer, tcp: StreamPeerTCP) -> PackedByteArray:
	var out := PackedByteArray()
	var quiet := 0
	while quiet < 20:
		srv.poll(0.0)
		tcp.poll()
		var got: Array = tcp.get_partial_data(1 << 20) if tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED else [ERR_CONNECTION_ERROR]
		if got[0] == OK and not got[1].is_empty():
			out.append_array(got[1])
			quiet = 0
		else:
			quiet += 1
			await process_frame
	return out


## The numbers of the telemetry messages in what a phone read, an answer to the upgrade first.
func _telemetry_numbers(raw: PackedByteArray) -> Array[int]:
	var out: Array[int] = []
	var at := raw.get_string_from_ascii().find("\r\n\r\n") + 4
	while at + 4 <= raw.size():
		var length := int(raw[at + 1])
		at += 2
		if length == 126:
			length = raw[at] * 256 + raw[at + 1]
			at += 2
		var message: Variant = JSON.parse_string(raw.slice(at, at + length).get_string_from_utf8())
		if not (message is Dictionary and message.get("t") == "telemetry"):
			return []       # not whole
		out.append(int(message.data.get("nr", -1)))
		at += length
	return out


func _http_req(srv: CompanionServer, port: int, method: String, path: String, headers: Dictionary, body: String) -> Dictionary:
	var tcp := StreamPeerTCP.new()
	if tcp.connect_to_host("127.0.0.1", port) != OK:
		return {code = 0, body = ""}
	for _i in 40:
		tcp.poll()
		srv.poll(0.01)
		if tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			break
		await process_frame
	var body_bytes := body.to_utf8_buffer()
	var req := "%s %s HTTP/1.1\r\nHost: 127.0.0.1:%d\r\n" % [method, path, port]
	for k: String in headers:
		req += "%s: %s\r\n" % [k, str(headers[k])]
	if not body_bytes.is_empty():
		req += "Content-Length: %d\r\n" % body_bytes.size()
	req += "Connection: close\r\n\r\n"
	tcp.put_data(req.to_utf8_buffer())
	if not body_bytes.is_empty():
		tcp.put_data(body_bytes)
	var resp := PackedByteArray()
	for _i in 80:
		srv.poll(0.01)
		tcp.poll()
		var st := tcp.get_status()
		if st == StreamPeerTCP.STATUS_CONNECTED:
			var avail := tcp.get_available_bytes()
			if avail > 0:
				var got := tcp.get_partial_data(avail)
				if int(got[0]) == OK and got[1] is PackedByteArray:
					resp.append_array(got[1] as PackedByteArray)
		elif not resp.is_empty() or st == StreamPeerTCP.STATUS_ERROR:
			break
		await process_frame
	tcp.disconnect_from_host()
	var raw := resp.get_string_from_utf8()
	var split := raw.find("\r\n\r\n")
	if split < 0:
		return {code = 0, body = raw}
	var status_line := raw.substr(0, raw.find("\r\n"))
	var parts := status_line.split(" ")
	var code := int(parts[1]) if parts.size() >= 2 else 0
	return {code = code, body = raw.substr(split + 4)}


func _ws_send_unmasked_and_read_close(srv: CompanionServer, port: int, token: String) -> int:
	var tcp := StreamPeerTCP.new()
	if tcp.connect_to_host("127.0.0.1", port) != OK:
		return 0
	for _i in 40:
		tcp.poll()
		srv.poll(0.01)
		if tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			break
		await process_frame
	var req := "GET /ws?token=%s HTTP/1.1\r\nHost: 127.0.0.1:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n" % [token, port]
	tcp.put_data(req.to_utf8_buffer())
	var buf := PackedByteArray()
	var upgraded := false
	for _i in 40:
		srv.poll(0.01)
		tcp.poll()
		if tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			var avail := tcp.get_available_bytes()
			if avail > 0:
				var got := tcp.get_partial_data(avail)
				if int(got[0]) == OK and got[1] is PackedByteArray:
					buf.append_array(got[1] as PackedByteArray)
		for k in buf.size() - 3:
			if buf[k] == 13 and buf[k + 1] == 10 and buf[k + 2] == 13 and buf[k + 3] == 10:
				upgraded = true
				break
		if upgraded:
			break
		await process_frame
	if not upgraded:
		tcp.disconnect_from_host()
		return 0
	# Send unmasked text frame (FIN=1, opcode=1, MASK=0, len=2, payload="hi").
	tcp.put_data(PackedByteArray([0x81, 0x02, 0x68, 0x69]))
	var rx := PackedByteArray()
	for _i in 40:
		srv.poll(0.01)
		tcp.poll()
		var st := tcp.get_status()
		if st == StreamPeerTCP.STATUS_CONNECTED:
			var avail := tcp.get_available_bytes()
			if avail > 0:
				var got := tcp.get_partial_data(avail)
				if int(got[0]) == OK and got[1] is PackedByteArray:
					rx.append_array(got[1] as PackedByteArray)
		elif not rx.is_empty() or st == StreamPeerTCP.STATUS_ERROR:
			break
		await process_frame
	tcp.disconnect_from_host()
	# Scan server WS frames for a Close frame (0x88) and read its 2-byte big-endian close code.
	for i in rx.size() - 3:
		if rx[i] == 0x88 and int(rx[i + 1]) >= 2:
			return (int(rx[i + 2]) << 8) | int(rx[i + 3])
	return 0
