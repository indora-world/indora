# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name GhostRider
extends Node3D
## Your best lap on a route, ridden again as a see-through rider. The lap is
## stored as the time at every STEP metres (user://ghosts/<route>.json).

const STEP := 10.0
const DIR := "user://ghosts/"

var times := PackedFloat32Array()     # lap time when passing k * STEP metres
var lap_time := 0.0
var avatar: RiderAvatar
var lap_d := 0.0                      # where the ghost is in the current lap
var prev_lap_d := 0.0
var speed := 0.0


static func load_for(route_id: String) -> PackedFloat32Array:
	return PackedFloat32Array(SafeFile.read_json(DIR + route_id + ".json", "times").get("times", []))


static func save_for(route_id: String, t: PackedFloat32Array) -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	SafeFile.store(DIR + route_id + ".json", JSON.stringify({times = Array(t)}))


func setup(t: PackedFloat32Array, bike_type := RidePhysics.BIKE_ROAD) -> void:
	times = t
	lap_time = t[t.size() - 1]
	avatar = RiderAvatar.new()
	avatar.bike_type = bike_type
	add_child(avatar)
	avatar.set_kit(Color(0.85, 0.92, 1.0, 1.0))
	for mi in avatar.find_children("*", "GeometryInstance3D", true, false):
		var g := mi as GeometryInstance3D
		g.transparency = 0.55
		g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Lap distance the ghost has reached `t` seconds into the lap.
func distance_at(t: float) -> float:
	if times.is_empty():
		return 0.0
	if t >= lap_time:
		return (times.size() - 1) * STEP
	var lo := 0
	var hi := times.size() - 1
	while hi - lo > 1:
		var mid := (lo + hi) / 2
		if times[mid] <= t:
			lo = mid
		else:
			hi = mid
	var u := (t - times[lo]) / maxf(times[hi] - times[lo], 0.001)
	return (lo + clampf(u, 0.0, 1.0)) * STEP


## Lap time the ghost had at lap distance d (for the gap display).
func time_at(d: float) -> float:
	var x := d / STEP
	var i := clampi(int(x), 0, times.size() - 2)
	return lerpf(times[i], times[i + 1], clampf(x - i, 0.0, 1.0))


func update(t: float, dt: float) -> void:
	prev_lap_d = lap_d
	lap_d = distance_at(t)
	speed = (lap_d - prev_lap_d) / maxf(dt, 0.001) if lap_d >= prev_lap_d else 0.0
