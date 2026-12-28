# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RouteInfo
extends RefCounted
## What menus and charts show of a route: numbers, height profile, timed
## segments and ground plan. Route adds the road under the wheels, which needs
## the generated map; RouteCatalog has the facts alone, for every map.

const PROFILE_STEP := 10.0

var id := "lake"
var map := "valley"           # WorldStyle id
var name_key := "ROUTE_LAKE_LOOP"
var desc_key := "ROUTE_LAKE_DESC"
var length := 0.0
var climb := 0.0              # metres of climbing per lap
var max_grade := 0.0
var trail_fraction := 0.0     # 0..1 share of the lap on dirt MTB trails
var water := ""               # "" = on the road, else a WaterRoute kind (river, buoys, open)
var is_loop := true           # false: the end is not where it starts (a river run)
## {id, kind ("climb" | "sprint"), name_key, a, b (lap distance), grade, rise}
var segments: Array[Dictionary] = []
var profile := PackedFloat32Array()   # heights every PROFILE_STEP metres over one lap
var _trails := PackedFloat32Array()   # catalogue only: pairs from, to (lap distance) on trails
var _plan := PackedVector2Array()     # catalogue only: ground plan (x, z)


## "flat", "rolling" or "climb" by metres climbed per kilometre.
func kind() -> String:
	var per_km := climb / maxf(length / 1000.0, 0.01)
	return "flat" if per_km < 6.0 else ("climb" if per_km > 18.0 else "rolling")


## True when a substantial portion of the route is dirt MTB singletrack.
func is_mtb() -> bool:
	return trail_fraction >= 0.25


func is_water() -> bool:
	return water != ""


func is_reverse() -> bool:
	return id.ends_with("_rev")


func base_id() -> String:
	return id.trim_suffix("_rev")


## Surface kind ("road" or "trail") at ride distance d.
func surface_at(d: float) -> String:
	var lap := fposmod(d, length)
	for i in range(0, _trails.size(), 2):
		if lap >= _trails[i] and lap < _trails[i + 1]:
			return RidePhysics.SURFACE_TRAIL
	return RidePhysics.SURFACE_ROAD


## Height at a lap distance from the cached profile (cheap, for charts).
func profile_height(lap_d: float) -> float:
	# A river run ends at the lake: its chart does not climb back up to the source.
	var x := (fposmod(lap_d, length) if is_loop else clampf(lap_d, 0.0, length - PROFILE_STEP)) / PROFILE_STEP
	var i := int(x)
	var n := profile.size()
	return lerpf(profile[i % n], profile[(i + 1) % n], x - i)


## The lap seen from above (x, z), closed.
func ground_plan() -> PackedVector2Array:
	return _plan
