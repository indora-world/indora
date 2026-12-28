# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name HrZones
extends RefCounted
## Five heart-rate zones, from the maximum or the threshold heart rate or set by
## hand. The zones are described by their limits: the lowest heart rate of zones
## 2 to 5, rising. No limits (an empty array) means that the zones are unknown.
## For display only: nothing here reaches the trainer.

enum From { MAXIMUM, THRESHOLD, MANUAL }

const COUNT := 5
## Lower limits of zones 2..5 as fractions of the maximum and the threshold.
const OF_MAXIMUM := [0.60, 0.70, 0.80, 0.90]
const OF_THRESHOLD := [0.81, 0.90, 0.94, 1.00]
const LOWEST := 70
const HIGHEST := 215
const COLORS := [RideStats.ZONE_COLORS[0], RideStats.ZONE_COLORS[1], RideStats.ZONE_COLORS[2],
	RideStats.ZONE_COLORS[3], RideStats.ZONE_COLORS[5]]


## Limits from a reference heart rate (0 = unknown).
static func from_reference(bpm: int, fractions: Array) -> PackedInt32Array:
	var out := PackedInt32Array()
	if bpm > 0:
		for f: float in fractions:
			out.append(roundi(bpm * f))
	return out


## Zone 0..4 of a heart rate; -1 without a signal or without limits.
static func zone_of(bpm: int, limits: PackedInt32Array) -> int:
	if bpm <= 0 or limits.size() != COUNT - 1:
		return -1
	var z := 0
	while z < limits.size() and bpm >= limits[z]:
		z += 1
	return z


## One limit moved by hand; its neighbours make room, so the limits keep rising.
static func moved(limits: PackedInt32Array, index: int, bpm: int) -> PackedInt32Array:
	var out := limits.duplicate()
	out[index] = clampi(bpm, lowest(index), highest(index))
	for i in range(index + 1, out.size()):
		out[i] = maxi(out[i], out[i - 1] + 1)
	for i in range(index - 1, -1, -1):
		out[i] = mini(out[i], out[i + 1] - 1)
	return out


## The range of one limit: leaves room for the others below and above it.
static func lowest(index: int) -> int:
	return LOWEST + index


static func highest(index: int) -> int:
	return HIGHEST - (COUNT - 2 - index)


## Limits from a file, in order and in range; empty if they are not usable.
static func cleaned(raw: Variant) -> PackedInt32Array:
	var out := PackedInt32Array()
	if not (raw is PackedInt32Array or raw is Array) or raw.size() != COUNT - 1:
		return out
	for i in COUNT - 1:
		var low := lowest(i) if i == 0 else maxi(lowest(i), out[i - 1] + 1)
		out.append(clampi(int(raw[i]), low, highest(i)))
	return out


## "114–132" for zone 2; the first and the last zone are open.
static func range_text(zone: int, limits: PackedInt32Array) -> String:
	if zone == 0:
		return "< %d" % limits[0]
	if zone == COUNT - 1:
		return "≥ %d" % limits[zone - 1]
	return "%d–%d" % [limits[zone - 1], limits[zone] - 1]
