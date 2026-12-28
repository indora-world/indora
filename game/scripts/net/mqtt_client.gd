# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name MqttClient
extends Node
## Minimal non-blocking MQTT 3.1.1 TCP client (QoS 0, retained publish, Last
## Will & Testament, Keep-Alive ping, automatic reconnect backoff).

signal connected
signal disconnected(reason: String)
signal message_received(topic: String, payload: String)

enum State { IDLE, RESOLVING, CONNECTING_TCP, WAIT_CONNACK, CONNECTED }

const KEEP_ALIVE := 30
const ANSWER_SECONDS := 8.0

var host := ""
var port := 1883
var username := ""
var password := ""
var client_id := "indora"
var will_topic := ""
var will_payload := ""
var will_retain := true
var auto_reconnect := true

var state := State.IDLE
var last_error := ""

var _peer: StreamPeerTCP
var _out: SendBuffer
var _lookup := IP.RESOLVER_INVALID_ID
var _addresses: Array[String] = []      # of the broker, the ones not tried yet
var _rx := PackedByteArray()
var _packet_id := 0
var _ping_t := 0.0
var _wait_t := 0.0
var _retry_t := 0.0
var _backoff := 2.0


func is_broker_connected() -> bool:
	return state == State.CONNECTED


func connect_broker() -> void:
	disconnect_broker(false)
	var h := host.strip_edges()
	if h == "":
		last_error = "No MQTT broker host"
		return
	last_error = ""
	if h.is_valid_ip_address():
		_addresses = [h]
		_try_next_address()
		return
	# Not with connect_to_host(): it would stand still until the name is found, or is not.
	_lookup = IP.resolve_hostname_queue_item(h)
	state = State.RESOLVING
	_wait_t = ANSWER_SECONDS


func _find_addresses(delta: float) -> void:
	_wait_t -= delta
	var found := IP.get_resolve_item_status(_lookup)
	if found == IP.RESOLVER_STATUS_DONE:
		# Those of IPv4 first. An IPv6 one of a computer at home is often only valid with
		# the name of the network card.
		for v6 in [false, true]:
			for ip: String in IP.get_resolve_item_addresses(_lookup):
				if (":" in ip) == v6:
					_addresses.append(ip)
		_try_next_address()
	elif found != IP.RESOLVER_STATUS_WAITING or _wait_t <= 0.0:
		_fail("Cannot find MQTT broker %s" % host)


func _try_next_address() -> void:
	while not _addresses.is_empty():
		_peer = StreamPeerTCP.new()
		if _peer.connect_to_host(_addresses.pop_front(), clampi(port, 1, 65535)) == OK:
			_out = SendBuffer.new(_peer)
			state = State.CONNECTING_TCP
			_wait_t = ANSWER_SECONDS if _addresses.is_empty() else ANSWER_SECONDS / 2.0
			return
	_fail("Cannot reach MQTT broker %s:%d" % [host, port])


func _end_lookup() -> void:
	_addresses.clear()
	if _lookup != IP.RESOLVER_INVALID_ID:
		IP.erase_resolve_item(_lookup)
		_lookup = IP.RESOLVER_INVALID_ID


func disconnect_broker(send_packet := true) -> void:
	_end_lookup()
	if _peer != null:
		if send_packet and state == State.CONNECTED:
			# After a clean goodbye the broker throws the will away: say it here.
			if will_topic != "":
				_out.send(build_publish_packet(will_topic, will_payload.to_utf8_buffer(), will_retain))
			_out.send(build_disconnect_packet())
		_peer.disconnect_from_host()
		_peer = null
	var was := state != State.IDLE
	state = State.IDLE
	_rx.clear()
	_retry_t = 0.0
	if was and send_packet:
		disconnected.emit("")


func publish(topic: String, payload: String, retain := false) -> bool:
	if state != State.CONNECTED or _peer == null:
		return false
	if not _out.send(build_publish_packet(topic, payload.to_utf8_buffer(), retain)):
		_fail("Publish write failed")
		return false
	_ping_t = 0.0
	return true


func subscribe(topic: String) -> bool:
	if state != State.CONNECTED or _peer == null:
		return false
	_packet_id = (_packet_id % 65535) + 1
	if not _out.send(build_subscribe_packet(_packet_id, topic)):
		_fail("Subscribe write failed")
		return false
	_ping_t = 0.0
	return true


func _exit_tree() -> void:
	disconnect_broker(true)


func _process(delta: float) -> void:
	if state == State.IDLE:
		if auto_reconnect and _retry_t > 0.0:
			_retry_t -= delta
			if _retry_t <= 0.0 and host.strip_edges() != "":
				connect_broker()
		return
	if state == State.RESOLVING:
		_find_addresses(delta)
		return
	if _peer == null:
		_fail("Connection lost")
		return
	_peer.poll()
	var st := _peer.get_status()
	match state:
		State.CONNECTING_TCP:
			_wait_t -= delta
			if st == StreamPeerTCP.STATUS_CONNECTED:
				var pkt := build_connect_packet(client_id, username, password, KEEP_ALIVE, will_topic, will_payload, will_retain)
				if not _out.send(pkt):
					_fail("Failed to send MQTT CONNECT")
					return
				state = State.WAIT_CONNACK
				_wait_t = ANSWER_SECONDS
			elif st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE or _wait_t <= 0.0:
				_peer.disconnect_from_host()
				_try_next_address()
		State.WAIT_CONNACK:
			_wait_t -= delta
			if st != StreamPeerTCP.STATUS_CONNECTED:
				_fail("Broker closed during handshake")
				return
			_read_available()
			var ack := parse_connack(_rx)
			if ack >= 0:
				_rx = _rx.slice(4)
				if ack == 0:
					state = State.CONNECTED
					_ping_t = 0.0
					_backoff = 2.0
					last_error = ""
					connected.emit()
				else:
					_fail(_connack_reason(ack))
			elif _wait_t <= 0.0:
				_fail("MQTT CONNACK timed out")
		State.CONNECTED:
			if st != StreamPeerTCP.STATUS_CONNECTED:
				_fail("MQTT broker disconnected")
				return
			_ping_t += delta
			var ping := _ping_t >= float(KEEP_ALIVE) * 0.75
			if ping:
				_ping_t = 0.0
			if not _out.send(build_pingreq_packet() if ping else PackedByteArray()):
				_fail("MQTT broker does not take any more data")
				return
			_read_available()
			_drain_incoming()


func _drain_incoming() -> void:
	while not _rx.is_empty():
		var pkt := parse_incoming_packet(_rx)
		if pkt.is_empty():
			if _rx.size() > 65536:
				_rx.clear()
			return
		var consumed := int(pkt.consumed)
		_rx = _rx.slice(consumed)
		if int(pkt.type) == 3:
			message_received.emit(str(pkt.topic), str(pkt.payload))


func _read_available() -> void:
	var avail := _peer.get_available_bytes()
	if avail > 0:
		var res := _peer.get_data(avail)
		if int(res[0]) == OK:
			_rx.append_array(res[1] as PackedByteArray)


func _fail(reason: String) -> void:
	_end_lookup()
	if _peer != null:
		_peer.disconnect_from_host()
		_peer = null
	state = State.IDLE
	last_error = reason
	_rx.clear()
	if auto_reconnect and host.strip_edges() != "":
		_retry_t = _backoff
		_backoff = minf(_backoff * 2.0, 30.0)
	disconnected.emit(reason)


static func _connack_reason(code: int) -> String:
	match code:
		1: return "Unacceptable MQTT protocol version"
		2: return "MQTT client identifier rejected"
		3: return "MQTT broker unavailable"
		4: return "Bad MQTT username or password"
		5: return "MQTT not authorized"
		_: return "MQTT rejected (code %d)" % code


# --- Pure MQTT 3.1.1 Packet Encoders (unit-tested) ------------------------------

static func encode_remaining_length(length: int) -> PackedByteArray:
	var out := PackedByteArray()
	var x := maxi(0, length)
	while true:
		var b := x % 128
		x /= 128
		if x > 0:
			b |= 0x80
		out.append(b)
		if x == 0:
			break
	return out


static func encode_string(s: String) -> PackedByteArray:
	var utf := s.to_utf8_buffer()
	var out := PackedByteArray()
	out.append((utf.size() >> 8) & 0xFF)
	out.append(utf.size() & 0xFF)
	out.append_array(utf)
	return out


static func build_connect_packet(cid: String, user := "", passw := "", keep_alive := 30,
		lwt_topic := "", lwt_payload := "", lwt_retain := true) -> PackedByteArray:
	var flags := 0x02   # Clean Session
	var has_will := lwt_topic != ""
	var has_user := user != ""
	var has_pass := has_user and passw != ""
	if has_will:
		flags |= 0x04
		if lwt_retain:
			flags |= 0x20
	if has_user:
		flags |= 0x80
	if has_pass:
		flags |= 0x40

	var body := PackedByteArray()
	body.append_array(encode_string("MQTT"))
	body.append(0x04)   # Protocol Level 4 = MQTT 3.1.1
	body.append(flags)
	body.append((keep_alive >> 8) & 0xFF)
	body.append(keep_alive & 0xFF)
	body.append_array(encode_string(cid))
	if has_will:
		body.append_array(encode_string(lwt_topic))
		body.append_array(encode_string(lwt_payload))
	if has_user:
		body.append_array(encode_string(user))
	if has_pass:
		body.append_array(encode_string(passw))

	var pkt := PackedByteArray([0x10])
	pkt.append_array(encode_remaining_length(body.size()))
	pkt.append_array(body)
	return pkt


static func build_publish_packet(topic: String, payload: PackedByteArray, retain := false) -> PackedByteArray:
	var body := encode_string(topic)
	body.append_array(payload)
	var pkt := PackedByteArray([0x31 if retain else 0x30])
	pkt.append_array(encode_remaining_length(body.size()))
	pkt.append_array(body)
	return pkt


static func build_subscribe_packet(packet_id: int, topic: String) -> PackedByteArray:
	var body := PackedByteArray()
	body.append((packet_id >> 8) & 0xFF)
	body.append(packet_id & 0xFF)
	body.append_array(encode_string(topic))
	body.append(0x00)   # QoS 0
	var pkt := PackedByteArray([0x82])
	pkt.append_array(encode_remaining_length(body.size()))
	pkt.append_array(body)
	return pkt


static func build_pingreq_packet() -> PackedByteArray:
	return PackedByteArray([0xC0, 0x00])


static func build_disconnect_packet() -> PackedByteArray:
	return PackedByteArray([0xE0, 0x00])


## Returns CONNACK return code (0..5) when a complete 4-byte CONNACK is present, else -1.
static func parse_connack(buf: PackedByteArray) -> int:
	if buf.size() < 4 or buf[0] != 0x20 or buf[1] != 0x02:
		return -1
	return int(buf[3])


## Parses one complete MQTT 3.1.1 packet from `buf`. Returns `{}` if incomplete.
## For PUBLISH (type 3), includes `topic` and `payload` strings.
static func parse_incoming_packet(buf: PackedByteArray) -> Dictionary:
	if buf.size() < 2:
		return {}
	var header := int(buf[0])
	var pkt_type := (header >> 4) & 0x0F
	var rem_len := 0
	var mult := 1
	var pos := 1
	while true:
		if pos >= buf.size():
			return {}
		var b := int(buf[pos])
		pos += 1
		rem_len += (b & 0x7F) * mult
		if (b & 0x80) == 0:
			break
		mult *= 128
		if mult > 128 * 128 * 128:
			return {consumed = pos, type = 0}
	var total := pos + rem_len
	if buf.size() < total:
		return {}
	if pkt_type != 3:
		return {consumed = total, type = pkt_type}
	if pos + 2 > total:
		return {consumed = total, type = 0}
	var tlen := (int(buf[pos]) << 8) | int(buf[pos + 1])
	pos += 2
	if pos + tlen > total:
		return {consumed = total, type = 0}
	var topic := buf.slice(pos, pos + tlen).get_string_from_utf8()
	pos += tlen
	var qos := (header >> 1) & 0x03
	if qos > 0:
		if pos + 2 > total:
			return {consumed = total, type = 0}
		pos += 2
	var payload := buf.slice(pos, total).get_string_from_utf8()
	return {consumed = total, type = 3, topic = topic, payload = payload}
