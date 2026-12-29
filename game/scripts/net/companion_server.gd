# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name CompanionServer
extends Node
## Local single-port HTTP + RFC 6455 WebSocket server for the Phone Companion
## PWA. Runs strictly on private LAN interfaces (or 127.0.0.1 in loopback
## tests) and never logs PINs, session tokens, chat text, names or client IPs.

signal state_changed
signal clients_changed(count: int)
signal command_received(cmd: String, args: Dictionary)

const PROTOCOL := 1
const TELEMETRY_HZ := 4.0
const WS_GUID := "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
const MAX_HTTP_HEADER := 8192
const MAX_HTTP_BODY := 16384
const MAX_WS_PAYLOAD := 32768
const MAX_HTTP_PEERS := 32
const MAX_WS_PEERS := 16
const HTTP_TIMEOUT_MS := 5000
const RATE_LIMIT_MAX := 5
const RATE_LIMIT_WINDOW_MS := 60000

const STATIC_FILES := {
	"/": ["res://companion/index.html", "text/html; charset=utf-8"],
	"/index.html": ["res://companion/index.html", "text/html; charset=utf-8"],
	"/style.css": ["res://companion/style.css", "text/css; charset=utf-8"],
	"/app.js": ["res://companion/app.js", "application/javascript; charset=utf-8"],
	"/manifest.webmanifest": ["res://companion/manifest.webmanifest", "application/manifest+json; charset=utf-8"],
	"/sw.js": ["res://companion/sw.js", "application/javascript; charset=utf-8"],
	"/icon.svg": ["res://companion/icon.svg", "image/svg+xml"],
}

## Optional callbacks provided by main.gd (or tests).
var snapshot_provider: Callable = Callable()
var route_provider: Callable = Callable()
var command_handler: Callable = Callable()

var _server: TCPServer
var _port := 7380
var _bind_host := "0.0.0.0"
var _listening := false
var _last_error := ""
var _pin := ""
var _qr_token := ""
var _tokens := {}               # token -> true
var _rate_limits := {}          # peer_key -> Array[int] (timestamps in msec)
var _http_peers: Array[Dictionary] = []
var _ws_peers: Array[Dictionary] = []
var _out := {}                  # peer -> SendBuffer
var _telemetry_t := 0.0
var _crypto := Crypto.new()


func _exit_tree() -> void:
	stop()


func _process(delta: float) -> void:
	if not _listening:
		return
	poll(delta)


## Non-blocking poll tick (also callable directly from headless tests).
func poll(delta := 0.0) -> void:
	if not _listening or _server == null:
		return
	while _server.is_connection_available():
		var tcp := _server.take_connection()
		if tcp == null:
			break
		var host := tcp.get_connected_host()
		if not is_private_ip(host) or _http_peers.size() >= MAX_HTTP_PEERS:
			tcp.disconnect_from_host()
			continue
		tcp.set_no_delay(true)
		_http_peers.append({
			peer = tcp,
			buf = PackedByteArray(),
			created_ms = Time.get_ticks_msec(),
			ip = host,
		})
	_poll_http_peers()
	_poll_ws_peers()
	if delta > 0.0 and not _ws_peers.is_empty() and snapshot_provider.is_valid():
		_telemetry_t -= delta
		if _telemetry_t <= 0.0:
			_telemetry_t = 1.0 / TELEMETRY_HZ
			var snap: Variant = snapshot_provider.call()
			if snap is Dictionary:
				broadcast_telemetry(snap as Dictionary)


## Starts the server on LAN interfaces (`0.0.0.0`) at `port`.
func start(listen_port := 7380) -> Error:
	return _start_on(listen_port, "0.0.0.0")


## Starts the server bound strictly to `127.0.0.1` (used by automated loopback tests).
func start_loopback(listen_port := 0) -> Error:
	return _start_on(listen_port, "127.0.0.1")


func _start_on(listen_port: int, bind_addr: String) -> Error:
	stop()
	var req_port := listen_port if listen_port == 0 else clampi(listen_port, 1024, 65535)
	_server = TCPServer.new()
	var err := _server.listen(req_port, bind_addr)
	if err != OK:
		_server = null
		_listening = false
		_last_error = "port_unavailable"
		state_changed.emit()
		return err
	_port = _server.get_local_port()
	_bind_host = bind_addr
	_listening = true
	_last_error = ""
	_generate_credentials()
	_telemetry_t = 0.0
	state_changed.emit()
	clients_changed.emit(0)
	return OK


## Stops listening, closes all connected peers, and clears all ephemeral secrets.
func stop() -> void:
	var had_clients := not _ws_peers.is_empty()
	for entry: Dictionary in _ws_peers:
		var p: StreamPeerTCP = entry.peer
		_send_ws_close(p, 1001, "stopped")
		_drop(p)
	_ws_peers.clear()
	for entry: Dictionary in _http_peers:
		_drop(entry.peer)
	_http_peers.clear()
	if _server != null:
		_server.stop()
		_server = null
	_listening = false
	_pin = ""
	_qr_token = ""
	_tokens.clear()
	_rate_limits.clear()
	if had_clients:
		clients_changed.emit(0)
	state_changed.emit()


## Rotates the PIN and QR bootstrap token, revoking all issued sessions and closing WS peers.
func regenerate_pin() -> void:
	if not _listening:
		return
	var had_clients := not _ws_peers.is_empty()
	for entry: Dictionary in _ws_peers:
		var p: StreamPeerTCP = entry.peer
		_send_ws_close(p, 4401, "revoked")
		_drop(p)
	_ws_peers.clear()
	_tokens.clear()
	_rate_limits.clear()
	_generate_credentials()
	if had_clients:
		clients_changed.emit(0)
	state_changed.emit()


func is_listening() -> bool:
	return _listening


func port() -> int:
	return _port


func pin() -> String:
	return _pin


func qr_token() -> String:
	return _qr_token


func last_error() -> String:
	return _last_error


func client_count() -> int:
	return _ws_peers.size()


## Returns the preferred LAN URL (`http://<private-ipv4>:<port>`), or loopback URL.
func lan_url() -> String:
	var ip := "127.0.0.1" if _bind_host == "127.0.0.1" else pick_lan_ip()
	return "http://%s:%d" % [ip, _port]


## Returns the QR bootstrap URL carrying the ephemeral token in the URL fragment only.
func qr_url() -> String:
	return "%s/#t=%s" % [lan_url(), _qr_token]


## Broadcasts a telemetry snapshot to all authenticated WebSocket clients. One that has not
## read the last one yet gets the next.
func broadcast_telemetry(snapshot: Dictionary) -> void:
	if _ws_peers.is_empty():
		return
	_broadcast_json({t = "telemetry", data = snapshot}, true)


## Notifies all connected WebSocket clients that the active route changed.
func notify_route_changed(version: int, route_id: String) -> void:
	if _ws_peers.is_empty():
		return
	_broadcast_json({t = "route_changed", version = version, route_id = route_id})


## Picks the preferred local private IPv4 address (192.168.*, then 10.*, then 172.16-31.*).
static func pick_lan_ip() -> String:
	var best := ""
	var best_rank := 99
	for addr: String in IP.get_local_addresses():
		if addr.contains(":"):
			continue
		var rank := 99
		if addr.begins_with("192.168."):
			rank = 1
		elif addr.begins_with("10."):
			rank = 2
		elif _is_172_private(addr):
			rank = 3
		elif addr.begins_with("169.254."):
			rank = 4
		if rank < best_rank:
			best_rank = rank
			best = addr
	return best if best != "" else "127.0.0.1"


## True when `ip` belongs to a loopback or private LAN address range.
static func is_private_ip(ip: String) -> bool:
	var s := ip.strip_edges().to_lower()
	if s == "":
		return false
	if s.begins_with("::ffff:"):
		s = s.substr(7)
	if s == "::1" or s == "0:0:0:0:0:0:0:1":
		return true
	if s.contains(":"):
		var first := s.get_slice(":", 0)
		if first.length() == 4:
			var hi := ("0x" + first).hex_to_int()
			# fc00::/7 (ULA) and fe80::/10 (link-local).
			if (hi & 0xFE00) == 0xFC00 or (hi & 0xFFC0) == 0xFE80:
				return true
		return false
	var parts := s.split(".")
	if parts.size() != 4:
		return false
	for p in parts:
		if not p.is_valid_int():
			return false
		var v := int(p)
		if v < 0 or v > 255:
			return false
	var a := int(parts[0])
	var b := int(parts[1])
	if a == 127 or a == 10:
		return true
	if a == 192 and b == 168:
		return true
	if a == 172 and b >= 16 and b <= 31:
		return true
	if a == 169 and b == 254:
		return true
	return false


static func _is_172_private(addr: String) -> bool:
	if not addr.begins_with("172."):
		return false
	var parts := addr.split(".")
	if parts.size() != 4 or not parts[1].is_valid_int():
		return false
	var b := int(parts[1])
	return b >= 16 and b <= 31


## Computes the RFC 6455 Sec-WebSocket-Accept header value from Sec-WebSocket-Key.
static func ws_accept_key(sec_key: String) -> String:
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA1)
	hc.update((sec_key.strip_edges() + WS_GUID).to_utf8_buffer())
	return Marshalls.raw_to_base64(hc.finish())


static func _const_time_eq(a: String, b: String) -> bool:
	var ba := a.to_utf8_buffer()
	var bb := b.to_utf8_buffer()
	var diff := ba.size() ^ bb.size()
	var n := mini(ba.size(), bb.size())
	for i in n:
		diff |= ba[i] ^ bb[i]
	return diff == 0


func _generate_credentials() -> void:
	var r_pin := _crypto.generate_random_bytes(4)
	var num := (int(r_pin[0]) << 24) | (int(r_pin[1]) << 16) | (int(r_pin[2]) << 8) | int(r_pin[3])
	_pin = "%06d" % (absi(num) % 1000000)
	_qr_token = _crypto.generate_random_bytes(16).hex_encode()


func _is_valid_token(candidate: String) -> bool:
	if candidate == "":
		return false
	var found := false
	for tok: String in _tokens.keys():
		if _const_time_eq(candidate, tok):
			found = true
	return found


func _issue_token() -> String:
	var tok := _crypto.generate_random_bytes(16).hex_encode()
	_tokens[tok] = true
	return tok


func _poll_http_peers() -> void:
	var now_ms := Time.get_ticks_msec()
	var keep: Array[Dictionary] = []
	for entry: Dictionary in _http_peers:
		var p: StreamPeerTCP = entry.peer
		p.poll()
		if entry.has("answered"):
			_close_when_sent(entry, keep)
			continue
		var st := p.get_status()
		if st == StreamPeerTCP.STATUS_NONE or st == StreamPeerTCP.STATUS_ERROR:
			_drop(p)
			continue
		if st == StreamPeerTCP.STATUS_CONNECTING:
			if now_ms - int(entry.created_ms) < HTTP_TIMEOUT_MS:
				keep.append(entry)
			else:
				_drop(p)
			continue
		var avail := p.get_available_bytes()
		if avail > 0:
			var got := p.get_partial_data(mini(avail, MAX_HTTP_HEADER + MAX_HTTP_BODY))
			if int(got[0]) == OK and got[1] is PackedByteArray:
				var buf: PackedByteArray = entry.buf
				buf.append_array(got[1] as PackedByteArray)
				entry.buf = buf
		var buf_ref: PackedByteArray = entry.buf
		var sep := _find_header_end(buf_ref)
		if sep < 0:
			if buf_ref.size() > MAX_HTTP_HEADER or now_ms - int(entry.created_ms) > HTTP_TIMEOUT_MS:
				_send_http_json(p, 400, "Bad Request", {error = "bad_request"})
				_close_when_sent(entry, keep)
			else:
				keep.append(entry)
			continue
		var head_str := buf_ref.slice(0, sep).get_string_from_utf8()
		var parsed := _parse_http_head(head_str)
		if parsed.is_empty():
			_send_http_json(p, 400, "Bad Request", {error = "bad_request"})
			_close_when_sent(entry, keep)
			continue
		var headers: Dictionary = parsed.headers
		var content_len := int(str(headers.get("content-length", "0")))
		if content_len < 0 or content_len > MAX_HTTP_BODY:
			_send_http_json(p, 413, "Payload Too Large", {error = "payload_too_large"})
			_close_when_sent(entry, keep)
			continue
		var body_start := sep + 4
		if buf_ref.size() - body_start < content_len:
			if now_ms - int(entry.created_ms) > HTTP_TIMEOUT_MS:
				_drop(p)
			else:
				keep.append(entry)
			continue
		var body_bytes := buf_ref.slice(body_start, body_start + content_len)
		var upgraded := _handle_http_request(p, str(parsed.method), str(parsed.path), parsed.query as Dictionary, headers, body_bytes, str(entry.ip), buf_ref.slice(body_start + content_len))
		if not upgraded:
			_close_when_sent(entry, keep)
	_http_peers = keep


## The page and its data can be more than the other side takes at once.
func _close_when_sent(entry: Dictionary, keep: Array[Dictionary]) -> void:
	entry.answered = true
	var p: StreamPeerTCP = entry.peer
	if _out_to(p).send() and not _out_to(p).is_empty():
		keep.append(entry)
	else:
		_drop(p)


func _handle_http_request(p: StreamPeerTCP, method: String, path: String, query: Dictionary, headers: Dictionary, body: PackedByteArray, peer_ip: String, trailing: PackedByteArray) -> bool:
	if method == "OPTIONS":
		_send_http_raw(p, 204, "No Content", "text/plain", PackedByteArray())
		return false
	if method == "GET" and path == "/ws":
		return _handle_ws_upgrade(p, query, headers, trailing)
	if method == "GET" and STATIC_FILES.has(path):
		var spec: Array = STATIC_FILES[path]
		var res_path: String = spec[0]
		var ctype: String = spec[1]
		if not FileAccess.file_exists(res_path):
			_send_http_json(p, 404, "Not Found", {error = "not_found"})
			return false
		var content := FileAccess.get_file_as_bytes(res_path)
		_send_http_raw(p, 200, "OK", ctype, content)
		return false
	if method == "GET" and path == "/api/info":
		var lang := TranslationServer.get_locale().substr(0, 2).to_lower()
		if not ["en", "de", "fr", "it", "es"].has(lang):
			lang = "en"
		var settings_node := get_node_or_null("/root/Settings")
		var units := str(settings_node.get("units")) if settings_node != null else "metric"
		_send_http_json(p, 200, "OK", {
			name = "Indora",
			lang = lang,
			units = units,
			protocol = PROTOCOL,
		})
		return false
	if method == "POST" and path == "/api/pair":
		_handle_pair(p, body, peer_ip)
		return false
	if method == "GET" and path == "/api/route":
		var tok := _extract_token(headers, query)
		if not _is_valid_token(tok):
			_send_http_json(p, 401, "Unauthorized", {error = "unauthorized"})
			return false
		var payload: Dictionary = CompanionSnapshot.route_json(null, 0)
		if route_provider.is_valid():
			var res: Variant = route_provider.call()
			if res is Dictionary:
				payload = res as Dictionary
		_send_http_json(p, 200, "OK", payload)
		return false
	_send_http_json(p, 404, "Not Found", {error = "not_found"})
	return false


func _handle_pair(p: StreamPeerTCP, body: PackedByteArray, peer_ip: String) -> void:
	var now_ms := Time.get_ticks_msec()
	var bucket: Array = _prune_rate_bucket(peer_ip, now_ms)
	if bucket.size() >= RATE_LIMIT_MAX:
		_send_http_json(p, 429, "Too Many Requests", {error = "rate_limited"})
		return
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if not (parsed is Dictionary):
		bucket.append(now_ms)
		_rate_limits[peer_ip] = bucket
		_send_http_json(p, 400, "Bad Request", {error = "invalid_json"})
		return
	var d: Dictionary = parsed
	var ok := false
	if d.has("qr_token") and _qr_token != "":
		ok = _const_time_eq(str(d.get("qr_token", "")).strip_edges(), _qr_token)
	elif d.has("pin") and _pin != "":
		ok = _const_time_eq(str(d.get("pin", "")).strip_edges(), _pin)
	if not ok:
		bucket.append(now_ms)
		_rate_limits[peer_ip] = bucket
		_send_http_json(p, 401, "Unauthorized", {error = "invalid_pin"})
		return
	_rate_limits.erase(peer_ip)
	var tok := _issue_token()
	_send_http_json(p, 200, "OK", {token = tok})


func _prune_rate_bucket(peer_ip: String, now_ms: int) -> Array:
	var raw: Array = _rate_limits.get(peer_ip, [])
	var kept: Array = []
	for ts: Variant in raw:
		if now_ms - int(ts) < RATE_LIMIT_WINDOW_MS:
			kept.append(int(ts))
	return kept


func _handle_ws_upgrade(p: StreamPeerTCP, query: Dictionary, headers: Dictionary, trailing: PackedByteArray) -> bool:
	var tok := _extract_token(headers, query)
	if not _is_valid_token(tok):
		_send_http_json(p, 401, "Unauthorized", {error = "unauthorized"})
		return false
	if _ws_peers.size() >= MAX_WS_PEERS:
		_send_http_json(p, 503, "Service Unavailable", {error = "too_many_clients"})
		return false
	var upgrade := str(headers.get("upgrade", "")).to_lower()
	var sec_key := str(headers.get("sec-websocket-key", "")).strip_edges()
	if not upgrade.contains("websocket") or sec_key == "":
		_send_http_json(p, 400, "Bad Request", {error = "invalid_upgrade"})
		return false
	var accept := ws_accept_key(sec_key)
	var resp := "HTTP/1.1 101 Switching Protocols\r\n" + \
		"Upgrade: websocket\r\n" + \
		"Connection: Upgrade\r\n" + \
		"Sec-WebSocket-Accept: %s\r\n\r\n" % accept
	if not _out_to(p).send(resp.to_utf8_buffer()):
		return false
	var entry := {
		peer = p,
		rx_buf = trailing.duplicate(),
		token = tok,
		frag_buf = PackedByteArray(),
		frag_opcode = 0,
	}
	_ws_peers.append(entry)
	clients_changed.emit(_ws_peers.size())
	state_changed.emit()
	if snapshot_provider.is_valid():
		var snap: Variant = snapshot_provider.call()
		if snap is Dictionary:
			_send_ws_text(p, JSON.stringify({t = "telemetry", data = snap}))
	return true


func _poll_ws_peers() -> void:
	if _ws_peers.is_empty():
		return
	var keep: Array[Dictionary] = []
	var changed := false
	for entry: Dictionary in _ws_peers:
		var p: StreamPeerTCP = entry.peer
		p.poll()
		if not _out_to(p).send():
			_drop(p)
			changed = true
			continue
		var avail := p.get_available_bytes()
		if avail > 0:
			var got := p.get_partial_data(mini(avail, MAX_WS_PAYLOAD + 16))
			if int(got[0]) != OK:
				_drop(p)
				changed = true
				continue
			if got[1] is PackedByteArray:
				var buf: PackedByteArray = entry.rx_buf
				buf.append_array(got[1] as PackedByteArray)
				entry.rx_buf = buf
		if _drain_ws_frames(entry):
			keep.append(entry)
		else:
			_drop(p)
			changed = true
	if changed:
		_ws_peers = keep
		clients_changed.emit(_ws_peers.size())
		state_changed.emit()


## Parses all complete RFC 6455 frames in `entry.rx_buf`. Returns false if peer should close.
func _drain_ws_frames(entry: Dictionary) -> bool:
	var buf: PackedByteArray = entry.rx_buf
	var p: StreamPeerTCP = entry.peer
	while buf.size() >= 2:
		var b0 := int(buf[0])
		var b1 := int(buf[1])
		var fin := (b0 & 0x80) != 0
		var opcode := b0 & 0x0F
		var masked := (b1 & 0x80) != 0
		if not masked:
			_send_ws_close(p, 1002, "protocol_error")
			return false
		var plen := b1 & 0x7F
		var off := 2
		if plen == 126:
			if buf.size() < off + 2:
				break
			plen = (int(buf[off]) << 8) | int(buf[off + 1])
			off += 2
		elif plen == 127:
			if buf.size() < off + 8:
				break
			plen = 0
			for i in 8:
				plen = (plen << 8) | int(buf[off + i])
			off += 8
		if plen < 0 or plen > MAX_WS_PAYLOAD:
			_send_ws_close(p, 1009, "too_large")
			return false
		var mask_len := 4
		if buf.size() < off + mask_len + plen:
			break
		var payload := PackedByteArray()
		payload.resize(plen)
		var m0 := int(buf[off])
		var m1 := int(buf[off + 1])
		var m2 := int(buf[off + 2])
		var m3 := int(buf[off + 3])
		var base := off + 4
		for i in plen:
			var mk := m0 if (i & 3) == 0 else (m1 if (i & 3) == 1 else (m2 if (i & 3) == 2 else m3))
			payload[i] = int(buf[base + i]) ^ mk
		buf = buf.slice(off + mask_len + plen)
		entry.rx_buf = buf

		match opcode:
			0x8:
				_send_ws_close(p, 1000, "bye")
				return false
			0x9:
				_send_ws_frame(p, 0xA, payload)
			0xA:
				pass
			0x1:
				if fin:
					_handle_ws_text(p, payload.get_string_from_utf8())
				else:
					entry.frag_opcode = 0x1
					entry.frag_buf = payload
			0x0:
				if int(entry.frag_opcode) == 0:
					entry.frag_buf = PackedByteArray()
					continue
				var fb: PackedByteArray = entry.frag_buf
				if fb.size() + payload.size() > MAX_WS_PAYLOAD:
					_send_ws_close(p, 1009, "too_large")
					return false
				fb.append_array(payload)
				entry.frag_buf = fb
				if fin and int(entry.frag_opcode) == 0x1:
					_handle_ws_text(p, fb.get_string_from_utf8())
					entry.frag_buf = PackedByteArray()
					entry.frag_opcode = 0
			_:
				pass
	return true


func _handle_ws_text(p: StreamPeerTCP, text: String) -> void:
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return
	var d: Dictionary = parsed
	if str(d.get("t", "")) != "cmd":
		return
	var cmd := str(d.get("cmd", "")).strip_edges()
	if cmd == "":
		return
	var args: Dictionary = d.get("args", {}) if d.get("args") is Dictionary else {}
	var ok := false
	if command_handler.is_valid():
		ok = bool(command_handler.call(cmd, args))
	command_received.emit(cmd, args)
	_send_ws_text(p, JSON.stringify({t = "ack", cmd = cmd, ok = ok}))


func _out_to(p: StreamPeerTCP) -> SendBuffer:
	if not _out.has(p):
		_out[p] = SendBuffer.new(p)
	return _out[p]


func _drop(p: StreamPeerTCP) -> void:
	_out.erase(p)
	p.disconnect_from_host()


func _broadcast_json(obj: Dictionary, can_skip := false) -> void:
	var raw := _encode_ws_frame(0x1, JSON.stringify(obj).to_utf8_buffer())
	var keep: Array[Dictionary] = []
	var changed := false
	for entry: Dictionary in _ws_peers:
		var p: StreamPeerTCP = entry.peer
		var busy := can_skip and not _out_to(p).is_empty()
		if _out_to(p).send(PackedByteArray() if busy else raw):
			keep.append(entry)
		else:
			_drop(p)
			changed = true
	if changed:
		_ws_peers = keep
		clients_changed.emit(_ws_peers.size())
		state_changed.emit()


static func _encode_ws_frame(opcode: int, payload: PackedByteArray) -> PackedByteArray:
	var n := payload.size()
	var frame := PackedByteArray()
	frame.append(0x80 | (opcode & 0x0F))
	if n < 126:
		frame.append(n)
	elif n <= 0xFFFF:
		frame.append(126)
		frame.append((n >> 8) & 0xFF)
		frame.append(n & 0xFF)
	else:
		frame.append(127)
		for shift in [56, 48, 40, 32, 24, 16, 8, 0]:
			frame.append((n >> shift) & 0xFF)
	frame.append_array(payload)
	return frame


func _send_ws_frame(p: StreamPeerTCP, opcode: int, payload: PackedByteArray) -> void:
	_out_to(p).send(_encode_ws_frame(opcode, payload))


func _send_ws_text(p: StreamPeerTCP, text: String) -> void:
	_send_ws_frame(p, 0x1, text.to_utf8_buffer())


func _send_ws_close(p: StreamPeerTCP, code: int, reason: String) -> void:
	var pl := PackedByteArray([(code >> 8) & 0xFF, code & 0xFF])
	pl.append_array(reason.to_utf8_buffer())
	_send_ws_frame(p, 0x8, pl)


func _send_http_json(p: StreamPeerTCP, code: int, status: String, obj: Dictionary) -> void:
	_send_http_raw(p, code, status, "application/json; charset=utf-8", JSON.stringify(obj).to_utf8_buffer())


func _send_http_raw(p: StreamPeerTCP, code: int, status: String, ctype: String, body: PackedByteArray) -> void:
	var head := "HTTP/1.1 %d %s\r\n" % [code, status] + \
		"Content-Type: %s\r\n" % ctype + \
		"Content-Length: %d\r\n" % body.size() + \
		"Cache-Control: no-store\r\n" + \
		"X-Content-Type-Options: nosniff\r\n" + \
		"Connection: close\r\n\r\n"
	_out_to(p).send(head.to_utf8_buffer() + body)


static func _find_header_end(buf: PackedByteArray) -> int:
	var n := buf.size()
	for i in n - 3:
		if buf[i] == 13 and buf[i + 1] == 10 and buf[i + 2] == 13 and buf[i + 3] == 10:
			return i
	return -1


static func _parse_http_head(head_str: String) -> Dictionary:
	var lines := head_str.split("\r\n")
	if lines.is_empty():
		return {}
	var req := lines[0].split(" ")
	if req.size() < 2:
		return {}
	var method := req[0].strip_edges().to_upper()
	var target := req[1].strip_edges()
	var path := target.get_slice("?", 0)
	var query := {}
	if target.contains("?"):
		var qs := target.get_slice("?", 1)
		for part: String in qs.split("&", false):
			var kv := part.split("=", true, 1)
			var k := kv[0].uri_decode()
			var v := kv[1].uri_decode() if kv.size() > 1 else ""
			query[k] = v
	var headers := {}
	for i in range(1, lines.size()):
		var ln := lines[i]
		var col := ln.find(":")
		if col > 0:
			headers[ln.substr(0, col).strip_edges().to_lower()] = ln.substr(col + 1).strip_edges()
	return {method = method, path = path, query = query, headers = headers}


static func _extract_token(headers: Dictionary, query: Dictionary) -> String:
	var auth := str(headers.get("authorization", "")).strip_edges()
	if auth.to_lower().begins_with("bearer "):
		return auth.substr(7).strip_edges()
	return str(query.get("token", "")).strip_edges()
