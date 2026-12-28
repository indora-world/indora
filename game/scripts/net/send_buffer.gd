# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name SendBuffer
extends RefCounted
## Sends over TCP without waiting for the other side. StreamPeerTCP.put_data() only returns
## when everything is on its way, and a phone that went to sleep takes nothing: the whole
## game would stand still.

const GIVE_UP_MS := 10000

var _peer: StreamPeerTCP
var _rest := PackedByteArray()
var _took_ms := 0       # when the other side took something last


func _init(peer: StreamPeerTCP) -> void:
	_peer = peer


## Whether everything is on its way.
func is_empty() -> bool:
	return _rest.is_empty()


## Sends `data` after what is still waiting, as much as the other side takes now. Call it
## again without data to go on with the rest. False if the connection is gone, or if the
## other side has not taken anything for GIVE_UP_MS.
func send(data := PackedByteArray()) -> bool:
	if _peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		return false
	var now := Time.get_ticks_msec()
	if _rest.is_empty():
		_took_ms = now
	_rest.append_array(data)
	if _rest.is_empty():
		return true
	var res := _peer.put_partial_data(_rest)
	if int(res[0]) != OK:
		return false
	if int(res[1]) > 0:
		_rest = _rest.slice(int(res[1]))
		_took_ms = now
	return now - _took_ms < GIVE_UP_MS
