# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name GroupLead
extends RefCounted
## Watches who leads the group and on which route, and says when the player has to
## hear about it. Whoever has been in the group longest leads: they choose the
## route, and the others are asked to ride along, never moved.

enum News {
	NOTHING,
	YOU_LEAD,        # the one who led has gone: now it is the player
	OTHER_LEADS,     # and now it is somebody else
	NEW_ROUTE,       # they ride another route than the player: offer to ride along
	TOGETHER,        # the offer is settled: both are on the same route
}

const STEADY := 1.0        # s a new route has to last: at a junction it can change back and forth

var offered := -1          # the route the player was asked to ride along on, -1: none
var _id := -1
var _route := -1           # the leader's route the player knows about
var _next := -1
var _next_t := 0.0


func reset() -> void:
	offered = -1
	_id = -1
	_route = -1
	_next = -1
	_next_t = 0.0


## leader: OnlineRide.leader(); mine: the player's route index.
func update(leader: Dictionary, mine: int, dt: float) -> News:
	if leader.is_empty():        # not known yet, or the connection is being mended
		return News.NOTHING
	var id: int = leader.id
	var before := _id
	if id != before:
		_id = id
		_route = mine if before < 0 else -1      # a new leader's route is news, unless it is the player's
		_next = -1
		offered = -1
		if leader.you:
			return News.NOTHING if before < 0 else News.YOU_LEAD
		if before >= 0:
			return News.OTHER_LEADS
	if leader.you or int(leader.route) < 0:
		return News.NOTHING
	var theirs: int = leader.route
	if theirs == mine:
		_route = theirs
		_next = -1
		if offered < 0:
			return News.NOTHING
		offered = -1
		return News.TOGETHER
	if theirs == _route:
		_next = -1
		return News.NOTHING
	if theirs != _next:
		_next = theirs
		_next_t = 0.0
		return News.NOTHING
	_next_t += dt
	if _next_t < STEADY:
		return News.NOTHING
	_route = theirs
	_next = -1
	offered = theirs
	return News.NEW_ROUTE
