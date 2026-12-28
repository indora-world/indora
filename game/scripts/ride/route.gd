# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Route
extends RouteInfo
## A way to ride the road network: legs along roads, joined at junctions with
## rounded corners, from the start / finish line back to it. Sampled every metre
## (position, and which road, where on it and which way) so the bike rides the
## real road surface; analysed for the timed segments (hardest climb, a sprint).

var world: WorldGen
var curve := Curve3D.new()            # centre line of one lap (closed)
var _road := PackedInt32Array()       # per SAMPLE metres: road index,
var _s := PackedFloat32Array()        # distance along that road,
var _sign := PackedFloat32Array()     # +1 riding with the road's direction, -1 against,
var _lat := PackedFloat32Array()      # centre-line offset from the road centre (corners)
var _parts := PackedInt32Array()      # first sample of each stretch along one road one way, then their number
var _corner := {}                          # samples in the rounded corner of a junction -> {road: s} of both roads
var _lane_scale := PackedFloat32Array()   # smoothed lateral lane multiplier per SAMPLE metres
var _kappa := PackedFloat32Array()    # |curvature| every KAPPA_STEP metres

const SAMPLE := 1.0
const PART_STEP := 1.5 * SAMPLE       # within one of _parts, _s moves no further from sample to sample
const CORNER := 11.0          # metres each side of a junction that get rounded
const KAPPA_STEP := 5.0
const LEAN_ACCEL := 4.0       # m/s² sideways a rider takes through a bend
const BRAKE_ACCEL := 3.5      # m/s² braking before one
const SAME_SPOT := 1.0        # metres between two routes where they still are on the same line


## Climb segment names by the road they are on.
const CLIMB_NAMES := {"lake": "SEG_CLIMB", "shore": "SEG_CLIMB", "climb": "SEG_SUMMIT", "rim": "SEG_RIM", "pass": "SEG_PASS",
	"summit_east": "SEG_SUMMIT_EAST", "pass_west": "SEG_PASS_WEST", "balcony": "SEG_BALCONY",
	"castle": "SEG_CASTLE", "star": "SEG_STAR", "castle_east": "SEG_CASTLE_EAST", "star_east": "SEG_STAR_EAST", "moon": "SEG_MOON",
	"crater": "SEG_CRATER", "highland": "SEG_HIGHLAND", "crater_west": "SEG_CRATER_WEST", "highland_east": "SEG_HIGHLAND_EAST",
	"forest_trail": "SEG_FOREST_TRAIL", "ridge_trail": "SEG_RIDGE_TRAIL",
	"whisper_trail": "SEG_WHISPER_TRAIL", "crag_trail": "SEG_CRAG_TRAIL",
	"lava_trail": "SEG_LAVA_TRAIL", "cinder_trail": "SEG_CINDER_TRAIL",
	"woods_lane": "SEG_WOODS_LANE", "north_meadow": "SEG_NORTH_MEADOW", "slope": "SEG_SLOPE"}


## Every route of the map w was generated for (the valley's here, the other
## maps list theirs in maps/).
static func all(w: WorldGen) -> Array[Route]:
	match w.map:
		"volcano": return VolcanoMap.routes(w)
		"fantasy": return RealmMap.routes(w)
	var out: Array[Route] = []
	var lake_len := w.roads[0].length
	out.append(Route.make(w, "lake", "ROUTE_LAKE_LOOP", "ROUTE_LAKE_DESC", [[0, 0.0, lake_len]]))
	out.append(Route.make(w, "lake_rev", "ROUTE_LAKE_REV", "ROUTE_LAKE_REV_DESC", [[0, 0.0, -lake_len]]))
	if w.roads.size() > 1:
		# Flat: the lake loop without the hill, back along the shore road.
		var shore := w.roads[1]
		var j1 := float(shore.joins[0].s)   # where the shore road leaves the loop
		var j2 := float(shore.joins[1].s)   # where it rejoins
		var flat_len := fposmod(j1 - j2, lake_len)
		var west := fposmod(j2 + 0.5 * flat_len, lake_len)
		out.append(Route.make(w, "shore", "ROUTE_SHORE", "ROUTE_SHORE_DESC",
			[[0, west, fposmod(j1 - west, lake_len)], [1, 0.0, shore.length], [0, j2, fposmod(west - j2, lake_len)]]))
		out.append(Route.make(w, "shore_rev", "ROUTE_SHORE_REV", "ROUTE_SHORE_REV_DESC",
			[[0, west, -fposmod(west - j2, lake_len)], [1, shore.length, -shore.length], [0, j1, -fposmod(j1 - west, lake_len)]]))
	var ci := w.road_index("climb")
	var pi := w.road_index("pass")
	var ri := w.road_index("rim")
	var cei := w.road_index("summit_east")
	var pwi := w.road_index("pass_west")
	var wi := w.road_index("balcony")
	if ci < 0 or pi < 0 or ri < 0 or cei < 0 or pwi < 0 or wi < 0:
		return out
	# The lake loop runs east (s = 0), south, west, north. Junctions in that order:
	var rim := w.roads[ri]
	var je := float(w.roads[cei].joins[1].s)     # south-east, down from the summit chapel
	var j2 := float(w.roads[1].joins[1].s)       # south, the shore road rejoins
	var jc := float(w.roads[ci].joins[0].s)      # south, up to the summit chapel
	var jb := float(w.roads[wi].joins[1].s)      # west, down from the balcony road
	var ks := float(rim.joins[0].s)              # west, the panorama road leaves
	var j1 := float(w.roads[1].joins[0].s)       # north-east, the shore road leaves
	var ke := float(rim.joins[1].s)              # north-east, the panorama road rejoins
	# On the panorama road, from its west end:
	var rb := float(w.roads[wi].joins[0].s)      # up to the balcony road
	var rw := float(w.roads[pwi].joins[1].s)     # down from the hut
	var rp := float(w.roads[pi].joins[0].s)      # up the hairpins to the hut
	var lr := rim.length
	var summit := Route.over(w, ci, ci + 1, cei)
	var pass_over := Route.over(w, pi, pi + 1, pwi)
	var balcony := w.roads[wi].length
	out.append(Route.make(w, "panorama", "ROUTE_PANORAMA", "ROUTE_PANORAMA_DESC",
		[[0, 0.0, ks], [ri, 0.0, lr], [0, ke, lake_len - ke]]))
	out.append(Route.make(w, "panorama_rev", "ROUTE_PANORAMA_REV", "ROUTE_PANORAMA_REV_DESC",
		[[0, 0.0, -(lake_len - ke)], [ri, lr, -lr], [0, ks, -ks]]))
	# Summit chapel: round the west of the lake, up the south valley, down the
	# eastern slopes and home over the hill.
	var north := ks + 0.5 * (j1 - ks)
	add_pair(out, w, "summit_loop", [[0, north, -(north - jc)]] + summit + [[0, je, -(je + lake_len - north)]])
	# North col: over the hill, up the hairpins, down the western flank.
	add_pair(out, w, "col_loop", [[0, 0.0, -(lake_len - ke)], [ri, lr, -(lr - rp)]] + pass_over + [[ri, rw, -rw], [0, ks, -ks]])
	# Two peaks: the chapel and the hut in one round.
	var st := lerpf(jc, jb, 0.6)
	add_pair(out, w, "peaks_loop", [[0, st, -(st - jc)]] + summit + [[0, je, -(je + lake_len - ke)], [ri, lr, -(lr - rp)]]
		+ pass_over + [[ri, rw, -rw], [0, ks, -(ks - st)]])
	# Gran Fondo: chapel, hut and balcony road, home round the north of the lake
	# and along the shore.
	var fs := j1 - 400.0
	add_pair(out, w, "fondo_loop", [[0, fs, 400.0], [1, 0.0, w.roads[1].length], [0, j2, jc - j2]] + summit
		+ [[0, je, -(je + lake_len - ke)], [ri, lr, -(lr - rp)]] + pass_over
		+ [[ri, rw, -(rw - rb)], [wi, 0.0, balcony], [0, jb, fs - jb]])
	# Flat: along the shore, round the southern woods, back to the lake, through
	# the western meadow and over the north meadow, all of it gentle.
	var wl := w.road_index("woods_lane")
	var li := w.road_index("south_lane")
	var ml := w.road_index("west_lane")
	var mw := w.road_index("meadow_west")
	var me := w.road_index("meadow")
	if wl >= 0 and li >= 0 and ml >= 0 and mw >= 0 and me >= 0:
		var a := float(w.roads[wl].joins[0].s)    # on the lake loop, south-east: to the woods
		var b := float(w.roads[li].joins[1].s)    # south, down from the summit road
		var c := float(w.roads[ml].joins[0].s)    # south-west, into the western meadow
		var d := float(w.roads[ml].joins[1].s)    # west, back from it
		var e := float(w.roads[mw].joins[0].s)    # north-west, up to the panorama road
		var f := float(w.roads[me].joins[1].s)    # north, down from it over the meadow
		var c1 := float(w.roads[wl].joins[1].s)   # on the summit road
		var c2 := float(w.roads[li].joins[0].s)
		var r1 := float(w.roads[mw].joins[1].s)   # on the panorama road
		var r2 := float(w.roads[me].joins[0].s)
		var mid := lerpf(f, j1, 0.5)
		add_pair(out, w, "meadow_loop", [[0, mid, j1 - mid], [1, 0.0, w.roads[1].length], [0, j2, a - j2], [wl, 0.0, w.roads[wl].length],
			[ci, c1, c2 - c1], [li, 0.0, w.roads[li].length], [0, b, c - b], [ml, 0.0, w.roads[ml].length], [0, d, e - d],
			[mw, 0.0, w.roads[mw].length], [ri, r1, r2 - r1], [me, 0.0, w.roads[me].length], [0, f, mid - f]])
	# Singletrack: the southern woods, the larch ridge over the east shore, and
	# both of them on one lap of the lake.
	var fi := w.road_index("forest_trail")
	var gi := w.road_index("ridge_trail")
	add_trail(out, w, "forest_loop", fi)
	add_trail(out, w, "ridge_loop", gi)
	if fi >= 0 and gi >= 0:
		var fa := float(w.roads[fi].joins[0].s)   # the western trailhead of the woods
		var fb := float(w.roads[fi].joins[1].s)   # the eastern one
		var ga := float(w.roads[gi].joins[0].s)   # up to the ridge
		var gb := float(w.roads[gi].joins[1].s)   # down from it
		add_pair(out, w, "valley_dirt_loop", [[0, north, -(north - fa)], [fi, 0.0, w.roads[fi].length], [0, fb, -(fb - ga)],
			[gi, 0.0, w.roads[gi].length], [0, gb, -(gb - north)]])
	return out


## Adds a route and the same one the other way round (its texts: ROUTE_<ID>, ..._DESC, ..._REV, ..._REV_DESC).
static func add_pair(out: Array[Route], w: WorldGen, route_id: String, legs: Array) -> void:
	var key := "ROUTE_" + route_id.to_upper()
	out.append(Route.make(w, route_id, key, key + "_DESC", legs))
	out.append(Route.make(w, route_id + "_rev", key + "_REV", key + "_REV_DESC", reverse_legs(legs, w)))


## A singletrack round: the whole trail ti and the piece of the main loop
## between its two ends, where it starts and finishes.
static func add_trail(out: Array[Route], w: WorldGen, route_id: String, ti: int) -> void:
	if ti < 0:
		return
	var t := w.roads[ti]
	var total := w.roads[0].length
	var back := wrapf(float(t.joins[0].s) - float(t.joins[1].s), -0.5 * total, 0.5 * total)   # the shorter way round
	var b := float(t.joins[1].s)
	add_pair(out, w, route_id, [[0, b + 0.5 * back, 0.5 * back], [ti, 0.0, t.length], [0, b, 0.5 * back]])


## Legs over a mountain: up one road, the longer way round the turning loop at
## the top, down the other road.
static func over(w: WorldGen, up: int, loop: int, down: int) -> Array:
	var n := w.roads[loop].length
	var x := float(w.roads[down].joins[0].s)   # the way down leaves here, the way up arrives at 0
	return [[up, 0.0, w.roads[up].length], [loop, 0.0, x if x > 0.5 * n else x - n], [down, 0.0, w.roads[down].length]]


## Base route ids per map (each also has an "_rev" variant).
const MAP_ROUTES := {
	"valley": ["lake", "shore", "panorama", "summit_loop", "col_loop", "peaks_loop", "fondo_loop", "meadow_loop", "forest_loop", "ridge_loop", "valley_dirt_loop"],
	"fantasy": ["realm", "mirror", "castle_loop", "star_loop", "grand_loop", "silver_loop", "whisper_loop", "crag_loop"],
	"volcano": ["ring", "coast", "crater_loop", "highland_loop", "fissure", "saga_loop", "moss_loop", "lava_loop", "cinder_loop"],
}

## Out-and-back routes that are not offered any more. Their ids stay known because
## saved rides and records can name them.
const OLD_ROUTES := {
	"valley": ["summit", "col", "peaks", "fondo", "marathon", "forest_xc", "ridge_mtb", "valley_dirt"],
	"fantasy": ["castle", "star", "grand", "whisper_mtb", "crag_mtb"],
	"volcano": ["crater", "highland", "saga", "lava_mtb", "cinder_mtb"],
}


## Name key of a route by its id, without the map it belongs to.
static func name_key_of(route_id: String) -> String:
	return "ROUTE_LAKE_LOOP" if route_id == "lake" else "ROUTE_" + route_id.to_upper()


## Map (WorldStyle id) a route id belongs to.
static func map_of(route_id: String) -> String:
	var base := route_id.trim_suffix("_rev")
	if WaterRoute.is_water_id(base):
		return WaterRoute.map_of_water(base)
	for m: String in MAP_ROUTES:
		if base in MAP_ROUTES[m] or base in OLD_ROUTES[m]:
			return m
	return "valley"


## The legs of a route ridden the other way round.
static func reverse_legs(legs: Array, w: WorldGen) -> Array:
	var out := []
	for i in range(legs.size() - 1, -1, -1):
		var leg: Array = legs[i]
		out.append([leg[0], float(leg[1]) + float(leg[2]), -float(leg[2])])
	return out


## The route ridden the other way ("x" <-> "x_rev"), or "" if there is none.
static func reverse_id(route_id: String) -> String:
	return route_id.trim_suffix("_rev") if route_id.ends_with("_rev") else route_id + "_rev"


static func find(list: Array[Route], route_id: String) -> Route:
	for r in list:
		if r.id == route_id:
			return r
	return list[0]


## legs: [[road index, from s, length], ...]; a negative length rides against
## the road's direction. The last leg must end where the first one starts.
static func make(w: WorldGen, route_id: String, key: String, desc: String, legs: Array) -> Route:
	var r := Route.new()
	r.world = w
	r.map = w.map
	r.id = route_id
	r.name_key = key
	r.desc_key = desc
	r._build_path(legs)
	r._build_profile()
	r._find_segments()
	return r


## Surface kind ("road" or "trail") at ride distance d.
func surface_at(d: float) -> String:
	var n := _road.size()
	if n == 0:
		return RidePhysics.SURFACE_ROAD
	var i := int(fposmod(d, length) / length * n) % n
	return world.roads[_road[i]].surface


## Half-width (m) of the road or trail under the rider at distance d.
func half_width_at(d: float) -> float:
	var n := _road.size()
	if n == 0:
		return WorldGen.ROAD_HALF_W
	var i := int(fposmod(d, length) / length * n) % n
	return world.roads[_road[i]].half_width


## Posted speed limit (km/h) along a paved WorldGen road at distance `s`,
## shared by Landmarks (traffic signs) and VehicleTraffic (AI compliance).
## Returns 0 on dirt trails or on the vehicle-free Enchanted Realm map.
static func road_speed_limit_kmh(w: WorldGen, rd: WorldGen.Road, s: float) -> int:
	if w == null or rd == null or w.map == WorldStyle.FANTASY or rd.surface == RidePhysics.SURFACE_TRAIL:
		return 0
	var p := rd.sample(s)
	# Settlement / village / harbour / chapel zones: 50 km/h.
	for site: Dictionary in w.sites:
		if str(site.get("kind", "")) == "crop":
			continue
		var sp: Vector3 = site.pos
		if Vector2(p.x - sp.x, p.z - sp.z).length() < 135.0:
			return 50
	# Tight summit/pass loops & hairpins: 40 km/h; steep mountain climbs: 50 km/h.
	if rd.id in ["ring_top", "hut", "summit_ring", "crater_top", "highland_top"]:
		return 40
	var a := rd.sample(s - 8.0)
	var b := rd.sample(s + 8.0)
	var run := Vector2(b.x - a.x, b.z - a.z).length()
	var g := 0.0 if run < 0.01 else absf((b.y - a.y) / run * 100.0)
	if rd.id in ["climb", "summit_east", "pass", "pass_west", "crater", "crater_west", "highland", "highland_east"] or g >= 5.5:
		var fa := rd.sample(s) - rd.sample(s - 10.0)
		var fb := rd.sample(s + 10.0) - rd.sample(s)
		var f1 := Vector2(fa.x, fa.z).normalized()
		var f2 := Vector2(fb.x, fb.z).normalized()
		if absf(f1.cross(f2)) > 0.22:
			return 40
		return 50
	if rd.id in ["shore", "rim", "balcony", "coast", "harbour", "meadow_west", "meadow", "woods_lane", "south_lane", "west_lane",
		"lagoon", "slope", "moss", "dunes", "headland", "beach", "plain"]:
		return 70
	return 80


## Posted speed limit (km/h) at route distance `d` (0 on dirt trails or Fantasy map).
func speed_limit_kmh(d: float) -> int:
	var n := _road.size()
	if n == 0 or world == null:
		return 0
	var x := fposmod(d, length) / length * n
	var i := int(x) % n
	var s := _s[i] + _sign[i] * (x - floorf(x)) * length / n
	return Route.road_speed_limit_kmh(world, world.roads[_road[i]], s)


## Lateral lane multiplier (1.0 on paved road, 0.18 on narrow dirt singletrack),
## smoothly blended with a cosine ramp over ~28 m across trailhead transitions.
func lane_scale(d: float) -> float:
	var n := _lane_scale.size()
	if n == 0:
		return 1.0
	var x := fposmod(d, length) / length * n
	var i := int(x) % n
	return lerpf(_lane_scale[i], _lane_scale[(i + 1) % n], x - floorf(x))


## Which road, road distance s, direction sign (+1/-1) and corner offset at ride distance d.
func road_at(d: float) -> Dictionary:
	var n := _road.size()
	if n == 0 or world == null:
		return {}
	var x := fposmod(d, length) / length * n
	var i := int(x) % n
	var frac := x - floorf(x)
	var step_m := length / float(n)
	var rd := world.roads[_road[i]]
	var s := rd.wrap_s(_s[i] + _sign[i] * frac * step_m)
	return {road = _road[i], s = s, sign = _sign[i], lat = _lat[i]}


## Finds the lap distance d (0..length) where this route rides `road_idx` near `road_s`
## in direction `road_sign`, or -1.0 if this route does not cover that stretch.
func find_road_pos(road_idx: int, road_s: float, road_sign: float, max_err := 16.0) -> float:
	var n := _road.size()
	if n == 0 or world == null or road_idx < 0 or road_idx >= world.roads.size():
		return -1.0
	var rd := world.roads[road_idx]
	var target_s := rd.wrap_s(road_s)
	var best_err := max_err
	var best_i := -1
	for k in _parts.size() - 1:
		var i := _parts[k]
		if _road[i] != road_idx or _sign[i] * road_sign < 0.0:
			continue
		while i < _parts[k + 1]:
			var diff := _road_gap(rd, _s[i], target_s)
			if diff < best_err:
				best_err = diff
				best_i = i
			i += maxi(1, int((diff - best_err) / PART_STEP))      # none of those between can be closer
	if best_i < 0:
		return -1.0
	var step_m := length / float(n)
	var signed_diff := target_s - _s[best_i]
	if rd.closed:
		signed_diff = wrapf(signed_diff, -0.5 * rd.length, 0.5 * rd.length)
	return fposmod(float(best_i) * step_m + signed_diff * _sign[best_i], length)


## Metres between two places on a road, the shorter way round if it is a loop.
static func _road_gap(rd: WorldGen.Road, a: float, b: float) -> float:
	var gap := absf(a - b)
	return minf(gap, rd.length - gap) if rd.closed else gap


## Where somebody at `d`, riding this route onwards (`dir` 1) or backwards (-1), is on `other`:
## `{d, dir}` with `d` unwrapped near `near_d`, or `{}` if it does not go there. A spot counts
## as the same only if nobody would be seen to jump.
func spot_on(other: Route, d: float, dir: float, near_d: float) -> Dictionary:
	var at := road_at(d)
	if at.is_empty():
		return {}
	for way: float in [1.0, -1.0]:
		var there := other.find_road_pos(int(at.road), float(at.s), float(at.sign) * dir * way)
		if there >= 0.0 and other.place(there).distance_to(place(d)) < SAME_SPOT:
			return {d = near_d + wrapf(there - other.lap_pos(near_d), -0.5 * other.length, 0.5 * other.length), dir = way}
	return {}


## Where a point in the world is beside this route, looked for from `near` on: metres along
## it and right of its line.
func beside(p: Vector3, near: float) -> Vector2:
	var d := near
	var fr := road_frame(d)
	for k in 3:
		d += (p - (fr[0] as Vector3)).dot(fr[1])
		fr = road_frame(d)
	return Vector2(d, (p - (fr[0] as Vector3)).dot(fr[2]))


## The same for somebody who may be on this route's road: {d, lane, dir}, or {} if they are
## not on it or go across it. `fwd`: the way they go (flat); `road`: the one they are on.
func joins(p: Vector3, fwd: Vector3, road: int, near: float) -> Dictionary:
	var at := beside(p, near)
	var fr := road_frame(at.x)
	var off := p - (fr[0] as Vector3)
	var along := fwd.dot(fr[1])
	if off.length_squared() > 12.0 or absf(along) < 0.97 or int(road_at(at.x).road) != road:
		return {near = at.x}
	return {near = at.x, d = at.x, lane = at.y, dir = signf(along)}


## The way ahead of somebody at `d` for VehicleTraffic.meeting_cap(): metres ahead -> [centre
## of the road, what is right for them].
func way_from(d: float, dir: float) -> Callable:
	return func(ahead: float) -> Array:
		var fr := road_frame(d + ahead * dir)
		return [fr[0], (fr[2] as Vector3) * dir]


## Where this route comes closest to a point, no further than `reach` metres from `near`.
func closest(p: Vector3, near: float, reach: float) -> float:
	var best := near
	var least := INF
	var d := near - reach
	while d <= near + reach:
		var off := place(d).distance_squared_to(p)
		if off < least:
			least = off
			best = d
		d += 12.0
	return best


## Finds the best predefined route covering (road_idx, road_s, road_sign).
## Prefers `prefer_id` when given (e.g. reverse route for U-turns), otherwise the shortest match.
static func find_matching_route(all_routes: Array[Route], road_idx: int, road_s: float, road_sign: float, prefer_id := "", max_err := 16.0) -> Dictionary:
	var best := {}
	var best_len := INF
	for i in all_routes.size():
		var r := all_routes[i]
		if r == null or r.is_water():
			continue
		var d := r.find_road_pos(road_idx, road_s, road_sign, max_err)
		if d < 0.0:
			continue
		if prefer_id != "" and r.id == prefer_id:
			return {route = r, index = i, d = d}
		if r.length < best_len:
			best_len = r.length
			best = {route = r, index = i, d = d}
	return best


# --- Lookups (d = ride distance, wraps every lap) ----------------------------------------

func position(d: float) -> Vector3:
	return curve.sample_baked(fposmod(d, length), true)


## The same point for everything that is seen moving. position() runs unevenly
## within each metre (the curve's own steps: up to 4 cm ahead or behind), which
## shows as a shiver from the side. Grades, records and the server keep to position().
func place(d: float) -> Vector3:
	var n := _road.size()
	if n < 4:
		return position(d)
	var x := fposmod(d, length) / length * n
	var i := int(x) % n
	return curve.get_point_position(i).cubic_interpolate(curve.get_point_position((i + 1) % n),
			curve.get_point_position((i - 1 + n) % n), curve.get_point_position((i + 2) % n), x - floorf(x))


func height(d: float) -> float:
	return position(d).y


## Grade in percent in the riding direction.
func grade(d: float) -> float:
	var a := position(d - 8.0)
	var b := position(d + 8.0)
	var run := Vector2(b.x - a.x, b.z - a.z).length()
	return 0.0 if run < 0.01 else (b.y - a.y) / run * 100.0


## Road surface above the centre line, `lane` metres right of it (riding direction).
## Interpolates across sample boundaries so trailheads and rounded corners have no vertical step.
func surface(d: float, lane: float) -> float:
	var n := _road.size()
	if n == 0 or world == null:
		return 0.0
	var x := fposmod(d, length) / length * n
	var i := int(x) % n
	var j := (i + 1) % n
	var f := x - floorf(x)
	if _corner.has(i) or _corner.has(j):
		# Between two roads: whichever is under the wheels.
		var fr := road_frame(d)
		var c: Vector3 = fr[0]
		return world.road_under(c + (fr[2] as Vector3) * lane, (_corner.get(i, _corner.get(j)) as Dictionary).duplicate()) - c.y
	var step_m := length / float(n)
	var h0 := world.road_surface(_s[i] + _sign[i] * f * step_m, lane * _sign[i], _road[i])
	if _road[i] == _road[j]:
		return h0
	return lerpf(h0, world.road_surface(_s[j] - _sign[j] * (1.0 - f) * step_m, lane * _sign[j], _road[j]), f)


## Fastest speed (m/s) at d that still lets a rider or vehicle brake for the
## bends ahead (dir -1: riding the route backwards).
func corner_speed(d: float, v: float, dir := 1.0, lean_accel := LEAN_ACCEL, brake_accel := BRAKE_ACCEL) -> float:
	var best := INF
	var ahead := v * 3.0 + 15.0
	var x := 0.0
	var n := _kappa.size()
	while x <= ahead:
		var k := _kappa[int(fposmod(d + x * dir, length) / KAPPA_STEP) % n]
		if k > 0.0005:
			var vb := sqrt(lean_accel / k)
			best = minf(best, sqrt(vb * vb + 2.0 * brake_accel * x))
		x += KAPPA_STEP
	return best


func lap_pos(d: float) -> float:
	return fposmod(d, length)


func lap_index(d: float) -> int:
	return floori(d / length)


## The lap's centre line every `step` metres (map drawing).
func outline(step := 8.0) -> PackedVector3Array:
	var out := PackedVector3Array()
	var d := 0.0
	while d < length:
		out.append(position(d))
		d += step
	return out


func ground_plan() -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in outline(RouteCatalog.PLAN_STEP):
		out.append(Vector2(p.x, p.z))
	if is_loop:
		out.append(out[0])
	return out


# --- Placing riders ---------------------------------------------------------------------

## Road frame at ride distance s: [centre, flat forward, right, forward incl. slope].
## Direction comes from points 6 m behind/ahead, so it turns smoothly.
func road_frame(s: float) -> Array:
	var c := place(s)
	var a := place(s - 6.0)
	var b := place(s + 6.0)
	var flat := Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()
	return [c, flat, flat.cross(Vector3.UP), (b - a).normalized()]


## A point on the road surface, lane metres right of the centre line.
func road_point(s: float, lane: float) -> Vector3:
	var fr := road_frame(s)
	return (fr[0] as Vector3) + (fr[2] as Vector3) * lane + Vector3.UP * surface(s, lane)


## Puts a rider (and bike) on the road: both tyres on the surface, so the bike
## pitches over every bump. Returns the road frame plus the curvature.
func place_avatar(av: Node3D, s: float, lane: float, turn := 0.0) -> Array:
	var fr := road_frame(s)
	var wb_r := 0.408
	var wb_f := 0.581
	if av is RiderAvatar and (av as RiderAvatar).bike != null:
		var bk := (av as RiderAvatar).bike
		wb_r = bk.wheelbase_rear()
		wb_f = bk.wheelbase_front()
	var rear := road_point(s - wb_r, lane)
	var front := road_point(s + wb_f, lane)
	var fwd := (front - rear).normalized()
	fwd = (fwd + (fr[2] as Vector3) * turn).normalized()   # steering into a change of line
	av.global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), rear.lerp(front, wb_r / (wb_r + wb_f)))
	var f1 := road_frame(s - 3.5)[1] as Vector3
	var f2 := road_frame(s + 3.5)[1] as Vector3
	fr.append(atan2(-f1.cross(f2).y, f1.dot(f2)) / 7.0)
	return fr


# --- Building ------------------------------------------------------------------------

func _build_path(legs: Array) -> void:
	var pos := PackedVector3Array()
	var road := PackedInt32Array()
	var ss := PackedFloat32Array()
	var sg := PackedFloat32Array()
	var joints: Array[int] = []
	for li in legs.size():
		var leg: Array = legs[li]
		var r := int(leg[0])
		var rd := world.roads[r]
		var s0 := float(leg[1])
		var span := float(leg[2])
		var dirn := signf(span)
		var n := maxi(1, roundi(absf(span) / SAMPLE))
		var stepl := absf(span) / n
		if li > 0 and road[road.size() - 1] != r:
			joints.append(pos.size())
		for i in n:
			var s := rd.wrap_s(s0 + dirn * i * stepl)
			pos.append(rd.curve.sample_baked(s, true))
			road.append(r)
			ss.append(s)
			sg.append(dirn)
	var lat := PackedFloat32Array()
	lat.resize(pos.size())
	var corner := {}
	# Round the junction corners: a quadratic curve with the junction as control point.
	var c := int(CORNER / SAMPLE)
	for j in joints:
		var a := j - c
		var b := j + c
		if a < 0 or b >= pos.size():
			continue
		var pa := pos[a]
		var pj := pos[j]
		var pb := pos[b]
		var r_in := road[a]
		var r_out := road[b]
		var sg_in := sg[a]
		var sg_out := sg[b]
		corner[a] = {r_in: ss[a], r_out: world.roads[r_out].curve.get_closest_offset(pa)}
		for i in range(a + 1, b):
			var t := float(i - a) / (b - a)
			var p := pa * (1.0 - t) * (1.0 - t) + pj * 2.0 * (1.0 - t) * t + pb * t * t
			pos[i] = p
			# Which road is under the wheels here, and where on it.
			var best := [r_in, 0.0, INF]
			corner[i] = {}
			for rr: int in [r_in, r_out]:
				var rd := world.roads[rr]
				var s := rd.curve.get_closest_offset(p)
				corner[i][rr] = s
				if not rd.closed and (s < 0.5 or s > rd.length - 0.5):
					continue
				var base := rd.curve.sample_baked(s)
				var tg := rd.sample(s + 1.0) - rd.sample(s - 1.0)
				var right := Vector3(tg.x, 0.0, tg.z).normalized().cross(Vector3.UP)
				var off := (p - base).dot(right)
				if absf(off) < absf(float(best[2])):
					best = [rr, s, off]
			if float(best[2]) < INF:
				road[i] = int(best[0])
				ss[i] = float(best[1])
				lat[i] = float(best[2])
				sg[i] = sg_in if road[i] == r_in else sg_out
	# Resample to an even spacing (the rounded corners are shorter).
	var m := pos.size()
	var cum := PackedFloat32Array()
	cum.resize(m + 1)
	for i in m:
		cum[i + 1] = cum[i] + pos[i].distance_to(pos[(i + 1) % m])
	var total := cum[m]
	var n_out := int(total / SAMPLE)
	var step_out := total / n_out
	curve = Curve3D.new()
	curve.bake_interval = 0.5
	_road.resize(n_out)
	_s.resize(n_out)
	_sign.resize(n_out)
	_lat.resize(n_out)
	var i := 0
	var trail_samples := 0
	for k in n_out:
		var d := k * step_out
		while i < m - 1 and cum[i + 1] <= d:
			i += 1
		var f := (d - cum[i]) / maxf(cum[i + 1] - cum[i], 1e-5)
		curve.add_point(pos[i].lerp(pos[(i + 1) % m], f))
		_road[k] = road[i]
		if world.roads[road[i]].surface == RidePhysics.SURFACE_TRAIL:
			trail_samples += 1
		_s[k] = ss[i] + sg[i] * f * (cum[i + 1] - cum[i])
		_sign[k] = sg[i]
		_lat[k] = lat[i]
		if corner.has(i):
			_corner[k] = corner[i]
		if k == 0 or _road[k] != _road[k - 1] or _sign[k] != _sign[k - 1] \
				or _road_gap(world.roads[_road[k]], _s[k], _s[k - 1]) > PART_STEP:
			_parts.append(k)
	_parts.append(n_out)
	trail_fraction = float(trail_samples) / maxf(float(n_out), 1.0)
	_lane_scale.resize(n_out)
	if trail_samples == 0:
		_lane_scale.fill(1.0)
	elif trail_samples == n_out:
		_lane_scale.fill(0.18)
	else:
		# C1-smooth ramp over 28 m on the paved-road side of every trailhead so the
		# rider narrows smoothly on the tarmac and is always at 0.18 on singletrack.
		const RAMP_M := 28.0
		var dist_trail := PackedFloat32Array()
		dist_trail.resize(n_out)
		for k in n_out:
			dist_trail[k] = 0.0 if world.roads[_road[k]].surface == RidePhysics.SURFACE_TRAIL else RAMP_M
		# Forward and backward circular passes to compute distance (m) to nearest trail sample.
		for pass_i in 2:
			for k in n_out:
				var prev_k := (k - 1 + n_out) % n_out
				dist_trail[k] = minf(dist_trail[k], dist_trail[prev_k] + step_out)
			for k in range(n_out - 1, -1, -1):
				var next_k := (k + 1) % n_out
				dist_trail[k] = minf(dist_trail[k], dist_trail[next_k] + step_out)
		for k in n_out:
			_lane_scale[k] = lerpf(0.18, 1.0, smoothstep(0.0, RAMP_M, dist_trail[k]))
	curve.add_point(curve.get_point_position(0))
	length = curve.get_baked_length()
	var nk := int(ceil(length / KAPPA_STEP))
	_kappa.resize(nk)
	for k in nk:
		var p0 := position(k * KAPPA_STEP - 5.0)
		var p1 := position(k * KAPPA_STEP)
		var p2 := position(k * KAPPA_STEP + 5.0)
		var h1 := Vector2(p1.x - p0.x, p1.z - p0.z).normalized()
		var h2 := Vector2(p2.x - p1.x, p2.z - p1.z).normalized()
		_kappa[k] = absf(h1.angle_to(h2)) / 5.0


func _build_profile() -> void:
	var n := int(ceil(length / PROFILE_STEP))
	profile.resize(n)
	climb = 0.0
	max_grade = 0.0
	for i in n:
		profile[i] = height(i * PROFILE_STEP)
		if i > 0:
			climb += maxf(0.0, profile[i] - profile[i - 1])
	for i in range(0, n, 2):
		max_grade = maxf(max_grade, grade(i * PROFILE_STEP))


## The hardest climbs (300 m .. 6 km each, trimmed to where they get steep, up
## to three that do not overlap) and the flattest 400 m away from them.
func _find_segments() -> void:
	segments.clear()
	var n := profile.size()
	var max_w := int(6000.0 / PROFILE_STEP)
	var min_w := int(300.0 / PROFILE_STEP)
	# Climbs start in a dip and end on a crest: only those pairs are scored.
	var lows: Array[int] = []
	var highs: Array[int] = []
	for i in n:
		var lo := true
		var hi := true
		for o in range(-3, 4):
			var k := clampi(i + o, 0, n - 1)
			lo = lo and profile[i] <= profile[k]
			hi = hi and profile[i] >= profile[k]
		if lo:
			lows.append(i)
		if hi:
			highs.append(i)
	var taken: Array[Vector2i] = []
	for pick in 3:
		# Score rise x average grade (rise² / length): a short steep wall and a long
		# steady climb both rate well, a long drag does not.
		var best_score := 0.0
		var bi := -1
		var bj := -1
		for i in lows:
			for j in highs:
				var k := j - i
				if k < min_w or k > max_w:
					continue
				var free := true
				for t in taken:
					if j > t.x - 30 and i < t.y + 30:
						free = false
						break
				if not free:
					continue
				var rise := profile[j] - profile[i]
				var score := rise * rise / (k * PROFILE_STEP)
				if rise > 0.0 and score > best_score:
					best_score = score
					bi = i
					bj = j
		if bi < 0:
			break
		# Trim gentle run-ins and run-outs (below 1.5 %).
		while bj - bi > min_w and (profile[bi + 3] - profile[bi]) / (3.0 * PROFILE_STEP) < 0.015:
			bi += 1
		while bj - bi > min_w and (profile[bj] - profile[bj - 3]) / (3.0 * PROFILE_STEP) < 0.015:
			bj -= 1
		var rise := profile[bj] - profile[bi]
		if rise < (20.0 if pick == 0 else 45.0):
			break
		taken.append(Vector2i(bi, bj))
		var a := bi * PROFILE_STEP
		var b := bj * PROFILE_STEP
		var road_id: String = world.roads[_road[int((a + b) * 0.5 / length * _road.size()) % _road.size()]].id
		segments.append({id = id + (":climb" if pick == 0 else ":climb%d" % (pick + 1)), kind = "climb",
			name_key = CLIMB_NAMES.get(road_id, "SEG_CLIMB"), a = a, b = b, grade = rise / (b - a) * 100.0, rise = rise})
	# Sprint: 400 m with the least total grade, at least 300 m clear of the climb.
	var sw := int(400.0 / PROFILE_STEP)
	var best_flat := INF
	var si := -1
	for i in range(0, n - sw):
		var a2 := i * PROFILE_STEP
		var b2 := a2 + sw * PROFILE_STEP
		var clear := true
		for s: Dictionary in segments:
			if b2 > float(s.a) - 300.0 and a2 < float(s.b) + 300.0:
				clear = false
		if not clear:
			continue
		var cost := 0.0
		for k in sw:
			cost += absf(profile[i + k + 1] - profile[i + k])
		# Prefer straight road for a sprint.
		var h0 := (position(a2 + 20.0) - position(a2)).normalized()
		var h1 := (position(b2) - position(b2 - 20.0)).normalized()
		cost += (1.0 - h0.dot(h1)) * 8.0
		if cost < best_flat:
			best_flat = cost
			si = i
	if si >= 0:
		var a3 := si * PROFILE_STEP
		var sprint_key := "SEG_SPRINT" if world.map == "valley" else "SEG_SPRINT_" + world.map.to_upper()
		segments.append({id = id + ":sprint", kind = "sprint", name_key = sprint_key, a = a3, b = a3 + sw * PROFILE_STEP, grade = 0.0, rise = 0.0})
	segments.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return float(x.a) < float(y.a))
