# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RealtimeClient
extends RefCounted
## WebSocket connection to a realtime node (docs/PROTOCOL.md): the rider's
## state goes out as 15-byte binary messages, snapshots of the riders nearby
## come in as binary, everything else is JSON text. Call poll() every frame.

signal welcomed(msg: Dictionary)
signal roster(joined: Array, left: Array)
signal chat(id: int, rider_name: String, text: String)
signal notice(code: String)
signal snapshot(server_ms: int, entries: Array)
signal closed(code: int, reason: String)

const PROTOCOL := 1             # server/src/protocol.rs PROTOCOL; bump both together
const KIND_STATE := 1
const KIND_SNAPSHOT := 2
const STATE_LEN := 15
const SNAPSHOT_HEADER := 10
const ENTRY_LEN := 14
const FLAG_PAUSED := 1
const FLAG_WAITING := 2
const FLAG_STANDING := 4
const FLAG_UNVERIFIED := 128
const CHAT_MAX := 200

var my_id := -1
## Server clock minus local clock (ms): follows the fastest-arriving snapshots.
var clock_offset := 0.0
var _ws := WebSocketPeer.new()
var _seq := 0
var _ended := false
var _have_offset := false


func connect_to(url: String, ticket: String) -> Error:
	_ws.handshake_headers = PackedStringArray(["Authorization: Bearer " + ticket])
	return _ws.connect_to_url(url)


func is_open() -> bool:
	return _ws.get_ready_state() == WebSocketPeer.STATE_OPEN


func is_ended() -> bool:
	return _ended


## Server time now (ms), for interpolation.
func server_now_ms() -> float:
	return Time.get_ticks_msec() + clock_offset


func poll() -> void:
	if _ended:
		return
	_ws.poll()
	while _ws.get_available_packet_count() > 0:
		var pkt := _ws.get_packet()
		if _ws.was_string_packet():
			_on_text(pkt.get_string_from_utf8())
		else:
			_on_binary(pkt)
	if _ws.get_ready_state() == WebSocketPeer.STATE_CLOSED:
		_ended = true
		closed.emit(_ws.get_close_code(), _ws.get_close_reason())


func close() -> void:
	if not _ended:
		_ws.close(1000, "bye")


func send_state(route_index: int, d: float, lane: float, speed: float, power: float, cadence: float, flags: int) -> void:
	if not is_open():
		return
	_seq = (_seq + 1) & 0xFFFF
	_ws.put_packet(encode_state(_seq, route_index, d, lane, speed, power, cadence, flags))


func send_chat(text: String) -> void:
	var t := text.strip_edges().left(CHAT_MAX)
	if t != "" and is_open():
		_ws.send_text(JSON.stringify({t = "chat", text = t}))


# --- Codec (little-endian, see docs/PROTOCOL.md) -----------------------------------

static func encode_state(seq: int, route_index: int, d: float, lane: float, speed: float, power: float, cadence: float, flags: int) -> PackedByteArray:
	var b := StreamPeerBuffer.new()     # little-endian
	b.put_u8(KIND_STATE)
	b.put_u16(seq & 0xFFFF)
	b.put_u8(clampi(route_index, 0, 255))
	b.put_float(maxf(d, 0.0))
	b.put_8(clampi(roundi(lane * 10.0), -60, 60))
	b.put_u16(clampi(roundi(speed * 100.0), 0, 4000))
	b.put_u16(clampi(roundi(power), 0, 3000))
	b.put_u8(clampi(roundi(cadence), 0, 220))
	b.put_u8(flags & (FLAG_PAUSED | FLAG_WAITING | FLAG_STANDING))
	return b.data_array


## {tick, server_ms, entries: [{id, route, d, lane, speed, power, cadence, flags}]}, or {} if malformed.
static func decode_snapshot(pkt: PackedByteArray) -> Dictionary:
	if pkt.size() < SNAPSHOT_HEADER or pkt[0] != KIND_SNAPSHOT:
		return {}
	var n := pkt[9]
	if pkt.size() != SNAPSHOT_HEADER + n * ENTRY_LEN:
		return {}
	var entries := []
	var o := SNAPSHOT_HEADER
	for i in n:
		entries.append({
			id = pkt.decode_u16(o), route = pkt[o + 2], d = pkt.decode_float(o + 3), lane = pkt.decode_s8(o + 7) / 10.0,
			speed = pkt.decode_u16(o + 8) / 100.0, power = pkt.decode_u16(o + 10), cadence = pkt[o + 12], flags = pkt[o + 13],
		})
		o += ENTRY_LEN
	return {tick = pkt.decode_u32(1), server_ms = pkt.decode_u32(5), entries = entries}


func _on_binary(pkt: PackedByteArray) -> void:
	var s := decode_snapshot(pkt)
	if s.is_empty():
		return
	_sync_clock(float(s.server_ms))
	snapshot.emit(int(s.server_ms), s.entries)


func _on_text(text: String) -> void:
	var m: Variant = JSON.parse_string(text)
	if not (m is Dictionary):
		return
	var msg: Dictionary = m
	match str(msg.get("t", "")):
		"welcome":
			my_id = int(msg.get("id", -1))
			_sync_clock(float(msg.get("server_ms", 0)))
			welcomed.emit(msg)
		"roster":
			roster.emit(msg.get("joined", []), msg.get("left", []))
		"chat":
			chat.emit(int(msg.get("id", -1)), str(msg.get("name", "")), str(msg.get("text", "")))
		"notice":
			notice.emit(str(msg.get("code", "")))


## The smallest delay seen is the best estimate: jump up at once, drift down
## slowly (clocks drift, routes change).
func _sync_clock(server_ms: float) -> void:
	var off := server_ms - Time.get_ticks_msec()
	if not _have_offset or off > clock_offset:
		clock_offset = off
		_have_offset = true
	else:
		clock_offset = lerpf(clock_offset, off, 0.01)
