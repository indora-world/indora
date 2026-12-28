# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name VehicleTraffic
extends Node3D
## Motorized traffic sharing Alpine Valley and Fire & Ice roads and trails
## (Enchanted Realm remains completely vehicle-free).
##
## Six distinct vehicle types & driving personalities:
##   - "city"      : tiny city car — in no hurry at all, passes as wide as it can.
##   - "hatch"     : compact hatchback — calm, patient, obeys speed limits,
##                   passes wide & smooth.
##   - "suv"       : big SUV — aggressive, closes in behind the rider,
##                   flashes high beams & honks its dual-tone horn before passing close.
##   - "sports"    : low coupe — fast, composed, wide smooth overtaking.
##   - "sportbike" : road motorcycle — crazy pace, apex-carving leans, rapid late passes.
##   - "dirtbike"  : scrambler motorcycle — trails only, nimble leans, clean trail passes.

const LEVELS: Array[String] = ["off", "light", "medium", "busy"]
## Share of cars whose driver leans on horn and high beam behind a rider.
const IMPATIENT_SHARE := 0.1
const LEVEL_COUNTS := {"off": 0, "light": 1, "medium": 3, "busy": 10}

const WINDOW := 950.0
const SHOW := 340.0
const AUDIO_RANGE := 240.0
const LEAVE := 14.0                      # metres before a trail begins where a car stops following the course
const CROSSING := 45.0                   # metres round there in which it looks out for people crossing
const LIGHT_BEAM_RANGE := 120.0
const MAX_REMOTE_BEAMS := 3

const ROAD_WEIGHTS := [
	[VehicleModel.KIND_CITY, 0.24],
	[VehicleModel.KIND_SUV, 0.22],
	[VehicleModel.KIND_HATCH, 0.24],
	[VehicleModel.KIND_SPORTS, 0.15],
	[VehicleModel.KIND_SPORTBIKE, 0.15],
]

## Per-vehicle physical/AI tuning parameters (half_len/half_w used for strict
## vehicle-to-vehicle collision avoidance; limit_mult scales posted speed limits).
const SPECS := {
	VehicleModel.KIND_CITY: {
		"v_min": 12.5, "v_max": 15.0, "accel": 2.1, "brake": 6.2, "grip": 4.0,
		"keep": 1.90, "pass": -1.70, "lane_rate": 1.4, "max_lean": 0.22,
		"half_len": 1.71, "half_w": 0.84, "limit_mult": 0.96,
		"gears": [6.0, 10.5, 15.0, 20.5, 27.0],
		"pitch_lo": 0.95, "pitch_hi": 1.45, "unit_size": 7.0, "base_gain": 0.40, "road_gain": 0.70,
	},
	VehicleModel.KIND_SUV: {
		"v_min": 20.0, "v_max": 24.0, "accel": 4.5, "brake": 7.8, "grip": 5.5,
		"keep": 1.75, "pass": -0.78, "lane_rate": 3.1, "max_lean": 0.25,
		"half_len": 2.45, "half_w": 1.02, "limit_mult": 1.22,
		"gears": [7.5, 11.5, 15.5, 19.5, 24.0, 29.0, 34.0, 42.0],
		"pitch_lo": 0.72, "pitch_hi": 1.10, "unit_size": 9.0, "base_gain": 0.60, "road_gain": 0.90,
	},
	VehicleModel.KIND_HATCH: {
		"v_min": 14.0, "v_max": 17.0, "accel": 2.5, "brake": 6.4, "grip": 4.2,
		"keep": 1.88, "pass": -1.65, "lane_rate": 1.5, "max_lean": 0.20,
		"half_len": 1.98, "half_w": 0.88, "limit_mult": 1.0,
		"gears": [7.0, 12.0, 17.0, 23.0, 30.0],
		"pitch_lo": 0.85, "pitch_hi": 1.30, "unit_size": 8.0, "base_gain": 0.45, "road_gain": 0.90,
	},
	VehicleModel.KIND_SPORTS: {
		"v_min": 25.0, "v_max": 31.0, "accel": 6.6, "brake": 9.8, "grip": 7.8,
		"keep": 1.78, "pass": -1.75, "lane_rate": 2.1, "max_lean": 0.22,
		"half_len": 2.26, "half_w": 0.99, "limit_mult": 1.48,
		"gears": [10.0, 16.5, 23.5, 31.0, 39.0, 49.0],
		"pitch_lo": 0.72, "pitch_hi": 1.20, "unit_size": 11.0, "base_gain": 0.80, "road_gain": 0.90,
	},
	VehicleModel.KIND_SPORTBIKE: {
		"v_min": 28.0, "v_max": 36.0, "accel": 9.2, "brake": 10.8, "grip": 9.5,
		"keep": 1.65, "pass": -0.58, "lane_rate": 3.0, "max_lean": 0.72,
		"half_len": 1.08, "half_w": 0.36, "limit_mult": 1.68,
		"gears": [12.0, 19.0, 27.0, 35.5, 44.5, 55.0],
		"pitch_lo": 0.75, "pitch_hi": 1.30, "unit_size": 12.0, "base_gain": 0.85, "road_gain": 0.35,
	},
	VehicleModel.KIND_DIRTBIKE: {
		"v_min": 11.0, "v_max": 15.5, "accel": 5.2, "brake": 7.2, "grip": 6.2,
		"keep": 0.42, "pass": -0.64, "lane_rate": 2.8, "max_lean": 0.52,
		"half_len": 1.12, "half_w": 0.42, "limit_mult": 1.0,
		"gears": [5.5, 9.0, 13.0, 17.5, 23.0],
		"pitch_lo": 0.80, "pitch_hi": 1.30, "unit_size": 10.0, "base_gain": 0.75, "road_gain": 0.20,
	},
}


## Anyone on the road who is not a motor vehicle: the player, other riders, a pace
## partner, people online, walkers with a dog. Vehicles keep clear of them all.
class RoadUser:
	var route: Route         # the one `d` is on: the player's (also if null), or one they stayed on
	var d := 0.0             # on the route, unwrapped near the player
	var speed := 0.0
	var dir := 1.0           # +1 with the route, -1 oncoming
	var lane := 1.6          # metres right of centre, in its own direction
	var keep := 1.6          # the lane they usually keep to
	var want := 0.0          # the speed they would ride with nobody in front, if known
	var out := false         # moving out round someone, with room to do it
	var hold := 0.0          # seconds they still stay out, or (below 0) wait before they try again
	var half_len := 0.95
	var half_w := 0.3
	var walker := false
	var player := false
	var turning := 0.0       # turning off or round, or about to, 1 to the right, -1 to the left: nobody passes them now
	var mate: RoadUser       # turns off at the same time: the two keep their distance on the way round
	var online := false      # somebody on another computer, seen a moment late
	var give_way := INF      # on another road than the player: highest speed that lets the others go first
	var on_way := Callable() # the way through a junction of somebody the others let through, like Route.way_from()
	# For a vehicle that has left the course, its road instead of a route (see Vehicle):
	var road := -1
	var s := 0.0
	var way := 1.0

	static func make(at: float, v: float, heading: float, own_lane: float, on: Route = null) -> RoadUser:
		var u := RoadUser.new()
		u.route = on
		u.d = at
		u.speed = v
		u.dir = heading
		u.lane = own_lane
		return u

	func here() -> Vector3:
		if on_way.is_valid():
			return on_way.call(0.0)[0]
		return route.place(d) if road < 0 else route.world.roads[road].sample(s)

	## Where they will be in `t` seconds and which way they will be going then (flat).
	func later(t: float) -> Array:
		if on_way.is_valid():
			var there: Array = on_way.call(speed * t)
			return [there[0], Vector3.UP.cross(there[1])]
		if road >= 0:
			var rd := route.world.roads[road]
			var on := s + speed * way * t
			var along := VehicleTraffic._road_flat(rd, on) * way
			return [rd.sample(on) + along.cross(Vector3.UP) * lane, along]
		var at := d + speed * dir * t
		var fr := route.road_frame(at)
		var side := lane * dir * route.lane_scale(at) / maxf(route.lane_scale(d), 0.01)
		return [(fr[0] as Vector3) + (fr[2] as Vector3) * side, (fr[1] as Vector3) * dir]


class Vehicle:
	var model: VehicleModel
	var kind := VehicleModel.KIND_SUV
	var d := 0.0
	var prev_d := 0.0
	var dir := 1.0           # +1 with the route, -1 oncoming
	var speed := 18.0
	var cruise_speed := 20.0
	var lane := 1.75         # metres right of centre in travel direction
	var keep_lane := 1.75
	var prev_lane := 1.75
	var lean := 0.0
	var lat := 0.0           # sideways speed while changing line, m/s
	var turn := 0.0          # how far the body points out of the road's direction
	var steer := 0.0
	var braking := false
	var throttle := 0.5
	var impatient := false   # honks and flashes at riders in the way (IMPATIENT_SHARE)
	var flash_level := 0.0
	var flash_timer := 0.0
	var honk_cooldown := 0.0
	var honk_bursts := 0     # blasts emitted during current approach
	var honk_count := 0      # cumulative blasts emitted (for tests/metrics)
	var tailgate_t := 0.0
	var tailgate_wait := 1.1
	var pass_commit := 0.0   # hysteresis timer once committed to passing a rider
	var engine_player: AudioStreamPlayer3D
	var road_player: AudioStreamPlayer3D     # tyres on the road
	var horn_player: AudioStreamPlayer3D
	var rpm_pitch := 1.0
	var phase := 0.0
	var seed_val := 1
	var pinned := false
	var reach := WINDOW      # metres along the course from the player before it is used again
	# Once it has left the course (see `leaving`), the route it stays on, or where that goes
	# along a trail, its place on the road it drives on:
	var route: Route
	var road := -1
	var s := 0.0             # metres along that road
	var prev_s := 0.0
	var way := 1.0           # +1 the way the road runs, -1 against it
	var gone := 0.0          # metres driven since
	var near := 0.0          # where the course comes closest to it


var route: Route
var level := "light"
var audio_mix := 1.0
var vehicles: Array[Vehicle] = []        # on the course
var leaving: Array[Vehicle] = []         # drove on where the course turned off; used again once out of sight
var _rng := RandomNumberGenerator.new()
var _player_d := 0.0
var _player_v := 0.0
var _here := Vector3.ZERO                # where the player is
var rescues := 0                         # how often the last resort was needed (tests)
var crossings: Array[Rect2] = []         # where the player or their partner turns across the other side (RideNavigator.crossing)
var turning := 0.0                       # the player is turning, or about to (see RoadUser)
var _users: Array[RoadUser] = []         # everyone to keep clear of on the course, the player included
var _elsewhere: Array[RoadUser] = []     # those who went on along another road
var _temper := 0           # vehicles sent out so far, for IMPATIENT_SHARE
var _next_seed := 1
var _models: Array[Resource] = []        # keeps all vehicle models in memory


static func valid_level(lv: String) -> String:
	return lv if lv in LEVELS else "light"


static func count_for(lv: String, map_id: String) -> int:
	if map_id == WorldStyle.FANTASY:
		return 0
	return int(LEVEL_COUNTS.get(valid_level(lv), 0))


## True when two vehicles' physical footprints overlap on the route.
static func pair_collides(a: Vehicle, b: Vehicle) -> bool:
	var sa: Dictionary = SPECS[a.kind]
	var sb: Dictionary = SPECS[b.kind]
	var long_gap := absf(a.d - b.d)
	var min_long := float(sa.half_len) + float(sb.half_len)
	if long_gap >= min_long:
		return false
	var lat_gap := absf(a.lane * a.dir - b.lane * b.dir)
	var min_lat := float(sa.half_w) + float(sb.half_w)
	return lat_gap < min_lat


func setup(r: Route, traffic_level: String, player_d: float) -> void:
	_rng.seed = 42073
	_next_seed = 1
	level = valid_level(traffic_level)
	_put_player(r, player_d)
	_rebuild_pool()


func reset(r: Route, traffic_level: String, player_d: float) -> void:
	level = valid_level(traffic_level)
	_put_player(r, player_d)
	_clear_all()
	_rebuild_pool()


func _put_player(r: Route, d: float) -> void:
	route = r
	_player_d = d
	_here = r.place(d)


## Seamless route switch (U-turn or junction branch): remaps nearby vehicles on
## roads shared with `new_route` so traffic does not vanish in front of the player.
func remap_route(new_route: Route, new_player_d: float) -> void:
	var old_route := route
	_put_player(new_route, new_player_d)
	for v in leaving:
		v.gone = maxf(v.gone, CROSSING)
		v.near = route.closest(spot(v), _player_d, SHOW + 60.0)
	if old_route == null:
		return
	for v: Vehicle in vehicles.duplicate():
		if v.pinned:
			continue
		var spot := old_route.spot_on(new_route, v.d, v.dir, new_player_d)
		if not spot.is_empty() and absf(float(spot.d) - new_player_d) <= WINDOW:
			v.d = spot.d
			v.prev_d = v.d
			v.dir = spot.dir
			v.reach = WINDOW
			v.pass_commit = 0.0
		elif old_route.place(v.d).distance_to(_here) < SHOW:
			v.route = old_route
			_leave(v, CROSSING)
		else:
			_spawn(v, false)


func set_level(traffic_level: String) -> void:
	level = valid_level(traffic_level)
	_rebuild_pool()


## Spawns a deterministic vehicle of the given kind at `player_d + offset_m`
## for tests and screenshot staging.
func spawn_debug(kind: String, offset_m: float, dir := 1.0) -> Vehicle:
	var v := Vehicle.new()
	v.pinned = true
	v.seed_val = _next_seed
	_next_seed += 1
	_configure_vehicle(v, kind)
	v.dir = 1.0 if dir >= 0.0 else -1.0
	v.d = _player_d + offset_m
	v.prev_d = v.d
	var sp: Dictionary = SPECS[v.kind]
	v.cruise_speed = (float(sp.v_min) + float(sp.v_max)) * 0.5
	v.speed = v.cruise_speed
	v.keep_lane = float(sp.keep)
	v.lane = v.keep_lane
	v.prev_lane = v.lane
	v.tailgate_wait = 0.9
	vehicles.append(v)
	return v


func _clear_all() -> void:
	for v in vehicles + leaving:
		if v.model:
			v.model.queue_free()
	vehicles.clear()
	leaving.clear()


func _rebuild_pool() -> void:
	var target := count_for(level, route.world.map) if route != null and route.world != null else 0
	if target > 0 and _models.is_empty():
		_models = VehicleModel.warm_up(VehicleModel.KINDS)
	while vehicles.size() + leaving.size() > target:
		var v: Vehicle = vehicles.pop_back() if leaving.is_empty() else leaving.pop_back()
		if v.model:
			v.model.queue_free()
	while vehicles.size() + leaving.size() < target:
		var v := Vehicle.new()
		v.seed_val = _next_seed
		_next_seed += 1
		vehicles.append(v)
		_spawn(v, true)


func _configure_vehicle(v: Vehicle, kind: String) -> void:
	var valid_kind := kind if kind in VehicleModel.KINDS else VehicleModel.KIND_SUV
	if v.model != null and v.kind == valid_kind:
		return
	if v.model != null:
		v.model.queue_free()
		v.model = null
		v.engine_player = null
		v.road_player = null
		v.horn_player = null
	v.kind = valid_kind
	v.model = VehicleModel.new()
	v.model.setup(valid_kind, Color(-1, 0, 0), v.seed_val)
	v.model.visible = false
	add_child(v.model)
	var sp: Dictionary = SPECS[valid_kind]
	v.engine_player = _loop_player(engine_stream(valid_kind), float(sp.unit_size))
	v.model.add_child(v.engine_player)
	v.road_player = _loop_player(_sound("veh_road"), float(sp.unit_size))
	v.model.add_child(v.road_player)
	if valid_kind != VehicleModel.KIND_SPORTBIKE and valid_kind != VehicleModel.KIND_DIRTBIKE:
		v.horn_player = AudioStreamPlayer3D.new()
		v.horn_player.stream = Synth.get_stream("horn_suv")
		v.horn_player.bus = &"Ride"
		v.horn_player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		v.horn_player.unit_size = 28.0
		v.horn_player.max_distance = 320.0
		v.horn_player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_IDLE_STEP
		v.horn_player.max_db = -3.0
		v.model.add_child(v.horn_player)


## The recorded engine of a kind of vehicle, at one steady speed.
static func engine_stream(kind: String) -> AudioStream:
	return _sound("veh_engine_" + (VehicleModel.KIND_HATCH if kind == VehicleModel.KIND_CITY else kind))


static func _sound(name: String) -> AudioStream:
	var s := load("res://assets/audio/%s.ogg" % name) as AudioStreamOggVorbis
	s.loop = true
	return s


static func _loop_player(stream: AudioStream, unit: float) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.stream = stream
	p.bus = &"Ride"
	p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.unit_size = unit
	p.max_distance = AUDIO_RANGE
	# Vehicles move with the frames: tracked by the physics clock, the pitch would warble.
	p.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_IDLE_STEP
	p.max_db = 0.0
	p.volume_db = -80.0
	return p


func _pick_road_kind() -> String:
	var r := _rng.randf()
	var acc := 0.0
	for entry: Array in ROAD_WEIGHTS:
		acc += float(entry[1])
		if r <= acc:
			return str(entry[0])
	return VehicleModel.KIND_SUV


func _own_surface(kind: String) -> String:
	return RidePhysics.SURFACE_TRAIL if kind == VehicleModel.KIND_DIRTBIKE else RidePhysics.SURFACE_ROAD


func _spawn_too_close(cand_d: float, ignore: Vehicle) -> bool:
	for o in vehicles:
		if o == ignore or o.model == null:
			continue
		if absf(o.d - cand_d) < 38.0:
			return true
	return false


func _spawn(v: Vehicle, initial: bool) -> void:
	if route == null:
		return
	# Evenly spread over all the cars that come by, without touching the dice.
	_temper += 1
	v.lat = 0.0
	v.turn = 0.0
	v.impatient = fposmod(_temper * 0.618034, 1.0) < IMPATIENT_SHARE
	v.reach = WINDOW
	v.route = null
	v.road = -1
	var player_surf := route.surface_at(_player_d)
	var best_d := _player_d + 200.0
	var best_dir := 1.0
	var best_surf := player_surf
	var found := false
	for attempt in 18:
		var cand_dir := 1.0 if _rng.randf() < 0.58 else -1.0
		var off: float
		if initial:
			off = _rng.randf_range(95.0, WINDOW * 0.92) * (1.0 if _rng.randf() < 0.5 else -1.0)
		elif cand_dir < 0.0:
			off = _rng.randf_range(SHOW + 55.0, WINDOW)
		else:
			off = -_rng.randf_range(SHOW + 55.0, WINDOW)
		var cand_d := _player_d + off
		if _spawn_too_close(cand_d, v) or not initial and _in_sight(cand_d):
			continue
		var surf := route.surface_at(cand_d)
		# Verify a clean stretch ahead in travel direction so it doesn't immediately hit a transition.
		var surf_mid := route.surface_at(cand_d + 45.0 * cand_dir)
		var surf_far := route.surface_at(cand_d + 90.0 * cand_dir)
		if surf == surf_mid and surf == surf_far:
			if surf == player_surf or attempt >= 7:
				best_d = cand_d
				best_dir = cand_dir
				best_surf = surf
				found = true
				break
	if not found:
		best_dir = 1.0 if _rng.randf() < 0.58 else -1.0
		var off := SHOW + 80.0 + float(_next_seed % 7) * 45.0
		while off < 3.0 * WINDOW and _in_sight(_player_d - off * best_dir):
			off += 60.0      # a road that winds so much that all of it is close by
		v.reach = maxf(off, WINDOW)
		best_d = _player_d - off * best_dir
		best_surf = route.surface_at(best_d)

	var kind := VehicleModel.KIND_DIRTBIKE if best_surf == RidePhysics.SURFACE_TRAIL else _pick_road_kind()
	v.seed_val = _next_seed
	_next_seed += 1
	_configure_vehicle(v, kind)
	var sp: Dictionary = SPECS[kind]
	v.dir = best_dir
	v.d = best_d
	v.prev_d = best_d
	v.cruise_speed = _rng.randf_range(float(sp.v_min), float(sp.v_max))
	v.speed = minf(v.cruise_speed, route.corner_speed(v.d, v.cruise_speed, v.dir, float(sp.grip), float(sp.brake)))
	v.keep_lane = float(sp.keep) + _rng.randf_range(-0.08, 0.08)
	v.lane = v.keep_lane
	v.prev_lane = v.lane
	v.lean = 0.0
	v.steer = 0.0
	v.braking = false
	v.throttle = 0.45
	v.flash_level = 0.0
	v.flash_timer = 0.0
	v.honk_cooldown = 0.0
	v.honk_bursts = 0
	v.tailgate_t = 0.0
	v.tailgate_wait = _rng.randf_range(0.85, 1.45)
	v.pass_commit = 0.0
	v.phase = _rng.randf() * TAU
	v.rpm_pitch = 1.0
	if v.model:
		v.model.visible = false
		v.model.set_lights(VehicleModel.LIGHTS_OFF)
	if v.engine_player and v.engine_player.playing:
		v.engine_player.stop()
		v.road_player.stop()


## Whether a place on the course is so close to the player, as the crow flies, that a
## vehicle there can be seen: the road beyond the next bend may be right beside them.
func _in_sight(d: float) -> bool:
	return route.place(d).distance_to(_here) < SHOW + 10.0


## True when a vehicle's footprint overlaps a rider or walker.
static func hits(v: Vehicle, u: RoadUser) -> bool:
	var sp: Dictionary = SPECS[v.kind]
	return absf(v.d - u.d) < float(sp.half_len) + u.half_len \
		and absf(v.lane * v.dir - u.lane * u.dir) < float(sp.half_w) + u.half_w


## Physics tick: speeds, posted speed limits, corner braking, overtaking
## personalities, SUV flash/horn, strict collision avoidance, and recycling.
func step(dt: float, player_d: float, player_v: float, player_lane: float, others: Array[RoadUser] = []) -> void:
	_player_v = player_v
	if route == null or vehicles.is_empty() and leaving.is_empty():
		return
	_put_player(route, player_d)
	var me := RoadUser.make(player_d, player_v, 1.0, player_lane * route.lane_scale(player_d))
	me.player = true
	me.route = route
	me.turning = turning
	_users.clear()
	_elsewhere.clear()
	for u in others:
		if u.route == null:
			u.route = route
		(_users if u.route == route else _elsewhere).append(u)
	_users.append(me)
	var strangers := _elsewhere + as_users(leaving)
	var theirs := strangers.map(func(u: RoadUser) -> Vector3: return u.here())
	var off: Array[Vehicle] = []
	for v in vehicles:
		var sp: Dictionary = SPECS[v.kind]
		var own_surf := _own_surface(v.kind)
		if not v.pinned:
			var s_now := route.surface_at(v.d)
			var s_ahead := route.surface_at(v.d + LEAVE * v.dir)
			if s_now != own_surf or s_ahead != own_surf:
				# Nobody vanishes in sight: motorbikes go on along the road, cars past the trail.
				if not _in_sight(v.d):
					_spawn(v, false)
					continue
				if v.kind != VehicleModel.KIND_DIRTBIKE:
					off.append(v)
					continue

		# Base desired speed: cruise capped by posted speed limit (weighted by driver personality) & upcoming bends.
		var g := route.grade(v.d) * v.dir
		var grade_factor := clampf(1.0 - maxf(g, 0.0) * 0.014, 0.72, 1.0)
		var v_corner := route.corner_speed(v.d, v.speed, v.dir, float(sp.grip), float(sp.brake))
		var desired_cruise := v.cruise_speed * grade_factor
		var lim_kmh := route.speed_limit_kmh(v.d)
		if lim_kmh > 0:
			desired_cruise = minf(desired_cruise, (float(lim_kmh) / 3.6) * float(sp.limit_mult))
		var target_v := minf(desired_cruise, v_corner)
		# A motorbike keeps right on a road like everybody else.
		var on_road := inverse_lerp(0.18, 1.0, route.lane_scale(v.d)) if v.kind == VehicleModel.KIND_DIRTBIKE else 0.0
		var keep_lane := v.keep_lane + 1.2 * on_road
		var target_lane := keep_lane
		var lane_rate := float(sp.lane_rate)
		var wants_flash := false

		v.honk_cooldown = maxf(0.0, v.honk_cooldown - dt)

		# Inspect nearest oncoming & same-direction lead vehicles.
		var oncoming := _nearest_oncoming_info(v)
		var oncoming_gap: float = oncoming[0]
		var oncoming_v: float = oncoming[1]
		var lead := _nearest_lead_info(v)
		var lead_gap: float = lead[0]
		var lead_veh: Vehicle = lead[1]
		var near := _users_near(v)
		for u in near:
			if u.dir != v.dir and not u.walker:
				var ugap := (u.d - v.d) * v.dir - float(sp.half_len) - u.half_len
				if ugap > -1.0 and ugap < oncoming_gap:
					oncoming_gap = ugap
					oncoming_v = u.speed
		# Whoever is on another road ahead may come round the corner.
		if not theirs.is_empty():
			var at := route.place(v.d)
			var fwd := _flat(v.d) * v.dir
			for k in theirs.size():
				var to: Vector3 = (theirs[k] as Vector3) - at
				if to.length() < oncoming_gap and to.dot(fwd) > 0.0:
					oncoming_gap = to.length()
					oncoming_v = strangers[k].speed

		# The usual line, where nobody has to be passed.
		if v.kind == VehicleModel.KIND_SPORTBIKE:
			var curv := _curvature_at(v.d, v.dir)
			if v.dir > 0.0:
				target_lane = clampf(v.keep_lane + clampf(-curv * 48.0, -1.05, 0.85), 0.25, 2.45)
			else:
				target_lane = clampf(v.keep_lane + clampf(-curv * 40.0, -0.75, 0.75), 0.55, 2.35)
		elif v.kind == VehicleModel.KIND_DIRTBIKE and v.dir < 0.0 and on_road < 0.5 and absf(v.d - player_d) < 35.0:
			target_lane = 0.64

		var trail_at := _trail_ahead(v) if not v.pinned and v.kind != VehicleModel.KIND_DIRTBIKE else INF
		var turn_at := _turn_ahead(v)

		# The rider going the same way who is to be passed next, or is being passed.
		var ahead := _rider_ahead(v, near)
		var pgap := INF              # >0: the rider is ahead of the vehicle, <0: it has been passed
		if ahead != null:
			pgap = (ahead.d - v.d) * v.dir
			var rider_v := ahead.speed
			var p_actual_lane := ahead.lane
			var room := 0.2 if v.kind == VehicleModel.KIND_DIRTBIKE else 0.9
			var pass_lane := minf(float(sp.pass), ahead.lane - float(sp.half_w) - ahead.half_w - room)
			# Dynamic oncoming clearance required to finish overtaking safely before meeting oncoming traffic.
			var dist_to_clear := maxf(pgap, 0.0) + 14.0
			var pass_v := maxf(desired_cruise, rider_v + 4.5)
			var t_clear := dist_to_clear / maxf(pass_v - rider_v, 3.5)
			var req_oncoming := (pass_v + oncoming_v) * (t_clear + 1.4) + 28.0
			var oncoming_clear := oncoming_gap > req_oncoming
			var pass_lane_free := _lane_clear(v, pass_lane, -12.0, maxf(pgap + 14.0, 18.0))
			var safe_to_pass := oncoming_clear and pass_lane_free
			if safe_to_pass and pgap < 36.0 and pgap > -4.0:
				v.pass_commit = maxf(v.pass_commit, 0.85)
			else:
				v.pass_commit = maxf(0.0, v.pass_commit - dt)
			if v.pass_commit > 0.0 and oncoming_gap > (v.speed + oncoming_v) * 2.2 + 24.0 and pass_lane_free:
				safe_to_pass = true
			# Nobody is overtaken who may be turning off onto a trail, or where somebody turns.
			if minf(trail_at, turn_at) < pgap + rider_v * t_clear + 40.0:
				safe_to_pass = false

			match v.kind:
				VehicleModel.KIND_SUV:
					if pgap > -7.5 and pgap < 50.0:
						if pgap > 3.5:
							if pgap < 34.0:
								v.tailgate_t += dt
							var still_tailgating := (pgap > 9.0 and v.tailgate_t < v.tailgate_wait) or not safe_to_pass
							if still_tailgating:
								target_lane = clampf(p_actual_lane - 0.12, 1.0, 1.95)
								var follow_v := rider_v + clampf((pgap - 9.0) * 0.85, -3.5, 9.0)
								target_v = minf(target_v, maxf(follow_v, rider_v + 0.2 if pgap > 9.0 else 0.0))
								if pgap < 42.0:
									wants_flash = true
								if ahead.player and pgap < 34.0 and v.honk_cooldown <= 0.0 and v.honk_bursts < 2:
									_trigger_horn(v)
							else:
								target_lane = pass_lane
								if pgap > 2.0 and pgap < 28.0:
									wants_flash = true
								if ahead.player and pgap < 22.0 and v.honk_cooldown <= 0.0 and v.honk_bursts < 1:
									_trigger_horn(v)
						else:
							target_lane = pass_lane
					else:
						v.tailgate_t = 0.0
						if pgap > 60.0 or pgap < -40.0:
							v.honk_bursts = 0
				VehicleModel.KIND_HATCH, VehicleModel.KIND_CITY:
					if pgap > -11.0 and pgap < 44.0:
						if pgap > 4.0 and not safe_to_pass:
							target_lane = keep_lane
							var follow_v := rider_v + clampf((pgap - 15.0) * 0.55, -5.0, 4.0)
							target_v = minf(target_v, maxf(follow_v, 0.0))
						else:
							target_lane = pass_lane
							if pgap > -4.0 and pgap < 24.0:
								target_v = minf(target_v, maxf(rider_v + 4.5, desired_cruise * 0.92))
				VehicleModel.KIND_SPORTS:
					if pgap > -14.0 and pgap < 64.0:
						if pgap > 4.0 and not safe_to_pass:
							target_lane = keep_lane
							var follow_v := rider_v + clampf((pgap - 16.0) * 0.65, -6.0, 5.0)
							target_v = minf(target_v, maxf(follow_v, 0.0))
						else:
							target_lane = pass_lane
				VehicleModel.KIND_SPORTBIKE:
					if pgap > -8.0 and pgap < 26.0:
						if pgap > 3.0 and not safe_to_pass:
							target_lane = keep_lane
							var follow_v := rider_v + clampf((pgap - 11.0) * 0.75, -6.0, 5.0)
							target_v = minf(target_v, maxf(follow_v, 0.0))
						else:
							target_lane = minf(-1.10, pass_lane) if oncoming_gap > 95.0 else pass_lane
				VehicleModel.KIND_DIRTBIKE:
					if pgap > -6.5 and pgap < 22.0:
						if pgap > 2.5 and oncoming_gap < maxf(48.0, req_oncoming * 0.7):
							target_lane = keep_lane
							target_v = minf(target_v, maxf(rider_v + (pgap - 8.0) * 0.6, 0.0))
						else:
							target_lane = pass_lane

		# The impatient ones of the other cars do what an SUV driver does behind a rider.
		if v.impatient and v.kind != VehicleModel.KIND_SUV and ahead != null and ahead.player:
			if pgap > 2.0 and pgap < 34.0:
				wants_flash = true
				if v.honk_cooldown <= 0.0 and v.honk_bursts < 1:
					_trigger_horn(v)
			elif pgap > 60.0 or pgap < -40.0:
				v.honk_bursts = 0

		# Active oncoming conflict resolution: if an oncoming vehicle is closing fast while
		# this vehicle is out in the left lane (or vice versa), yield right cleanly!
		var abort_dist := (v.speed + oncoming_v) * 2.1 + 24.0
		if oncoming_gap < abort_dist and oncoming_gap > -10.0:
			if target_lane < 0.25 or v.lane < 0.25:
				if pgap > 2.5 or pgap < -2.0:
					target_lane = keep_lane
					lane_rate = maxf(lane_rate, 5.2)
					if pgap > 2.5 and pgap < 24.0:
						target_v = minf(target_v, maxf(ahead.speed + (pgap - 9.0) * 0.7, 0.0))
				else:
					# Directly beside the cyclist: stay tight to centre line while completing pass.
					target_lane = -0.25 if v.kind != VehicleModel.KIND_DIRTBIKE else -0.55
					lane_rate = maxf(lane_rate, 4.5)
			elif _oncoming_encroaching(v, oncoming_gap):
				# An oncoming passer is still tucking back in: nudge slightly toward our own shoulder.
				var shoulder := 2.45 if v.kind != VehicleModel.KIND_DIRTBIKE else 0.72
				target_lane = maxf(target_lane, shoulder)
				lane_rate = maxf(lane_rate, 4.2)

		# Strict same-direction car-following & overtaking avoidance (prevents rear-ending or merging into peers).
		if lead_veh != null:
			var safe_follow := 5.0 + v.speed * 0.42
			if lead_gap < safe_follow + 22.0:
				var can_pass_lead := (v.kind != VehicleModel.KIND_HATCH and v.kind != VehicleModel.KIND_CITY
					and v.kind != VehicleModel.KIND_DIRTBIKE
					and desired_cruise > lead_veh.speed + 2.5
					and oncoming_gap > (v.speed + oncoming_v) * 3.8 + 45.0
					and turn_at > lead_gap + 80.0
					and _lane_clear(v, float(sp.pass), -14.0, lead_gap + 22.0))
				if can_pass_lead and lead_gap > 3.5:
					target_lane = minf(target_lane, float(sp.pass))
				else:
					var match_v := lead_veh.speed + (lead_gap - safe_follow) * 0.95
					if lead_gap < 2.5:
						match_v = minf(match_v, maxf(0.0, lead_veh.speed - 3.0))
					target_v = minf(target_v, maxf(0.0, match_v))

		# Never merge laterally into a rider or another same-direction vehicle alongside,
		# and never drive faster than stops behind whoever is in the way.
		target_lane = _steer_clear(v, target_lane, near)
		target_lane = _avoid_lateral_sideswipe(v, target_lane)
		target_v = minf(target_v, _rider_speed_cap(v, near, target_lane, lane_rate))
		target_v = minf(target_v, speed_before(_room_before_turns(v), v.speed, 0.7 * float(sp.brake)))
		# Those from another road let everyone go first, but one may stand in the way.
		if not strangers.is_empty():
			target_v = minf(target_v, meeting_cap(route.way_from(v.d, v.dir), v.speed, v.lane, Vector2(float(sp.half_len), float(sp.half_w)), float(sp.brake), strangers, 1))
		if trail_at < CROSSING:
			var at := route.road_at(v.d)
			target_v = minf(target_v, _crossing_cap(v, _road_line(int(at.road), float(at.s), float(at.sign) * v.dir), near, as_users(leaving)))

		_drive(v, target_v, target_lane, lane_rate, _curvature_at(v.d, v.dir), g, dt)

		# Double high-beam flash pulse pattern.
		if wants_flash and v.impatient:
			v.flash_timer += dt
			var cyc := fposmod(v.flash_timer, 1.35)
			var on := (cyc < 0.19) or (cyc >= 0.32 and cyc < 0.54)
			v.flash_level = lerpf(v.flash_level, 1.0 if on else 0.0, 1.0 - exp(-dt * 28.0))
		else:
			v.flash_timer = 0.0
			v.flash_level = move_toward(v.flash_level, 0.0, dt * 8.0)

		# Advance along route.
		v.prev_d = v.d
		v.d += v.speed * dt * v.dir

		# Update simulated multi-gear RPM pitch for 3D engine audio.
		_update_engine_pitch(v, dt)

	for v in off:
		_follow_road(v, route.road_at(v.d))
		_leave(v)
	_step_leaving(dt)

	# Hard post-step separation guard so no pair of vehicles can ever overlap,
	# nor a vehicle and anyone else.
	_enforce_separation()
	_enforce_rider_clearance()

	# Recycle vehicles far outside the active window.
	for v in vehicles:
		if not v.pinned and absf(v.d - player_d) > v.reach + 40.0 and not _in_sight(v.d):
			_spawn(v, false)


## Metres somebody has left to the part of the road the player needs for a turn, below 0 in it;
## INF if they do not come through. `half`: half their length and width.
static func room_before(turn: Rect2, d: float, dir: float, lane: float, half: Vector2) -> float:
	var from := (turn.position.x - d) * dir
	var to := (turn.end.x - d) * dir
	var side := lane * dir
	if not turn.has_area() or maxf(from, to) < -half.x or side + half.y < turn.position.y or side - half.y > turn.end.y:
		return INF
	return minf(from, to) - half.x


## Whether somebody who comes through a turn is too close to it to stop: they go on.
static func too_late(room: float, speed: float, brake: float) -> bool:
	return room < INF and (room < 0.0 or speed * speed > 2.0 * brake * room)


## Highest speed for stopping before the player's turn; INF for those who are too late.
static func speed_before(room: float, speed: float, brake: float) -> float:
	return INF if room == INF or too_late(room, speed, brake) else sqrt(1.6 * brake * maxf(room - 1.0, 0.0))


## Metres to the next place where somebody turns, 0 in it.
func _turn_ahead(v: Vehicle) -> float:
	var at := INF
	for turn in crossings:
		var from := (turn.position.x - v.d) * v.dir
		var to := (turn.end.x - v.d) * v.dir
		if turn.has_area() and maxf(from, to) > 0.0:
			at = minf(at, maxf(minf(from, to), 0.0))
	for u in _users:
		if u.turning != 0.0 and (u.d - v.d) * v.dir > 0.0:
			at = minf(at, (u.d - v.d) * v.dir)
	return at


## The same for the turn a vehicle comes to first.
func _room_before_turns(v: Vehicle) -> float:
	var sp: Dictionary = SPECS[v.kind]
	var room := INF
	for turn in crossings:
		room = minf(room, room_before(turn, v.d, v.dir, v.lane, Vector2(float(sp.half_len), float(sp.half_w))))
	return room


## Whether somebody can turn there now: every vehicle that comes through can still stop for it.
func can_turn(turn: Rect2) -> bool:
	return not vehicles.any(func(v: Vehicle) -> bool:
		var sp: Dictionary = SPECS[v.kind]
		var room := room_before(turn, v.d, v.dir, v.lane, Vector2(float(sp.half_len), float(sp.half_w)))
		return too_late(room, v.speed, 0.7 * float(sp.brake)))


## One tick of speed, line, steering and lean towards the wanted speed and lane.
func _drive(v: Vehicle, target_v: float, target_lane: float, lane_rate: float, curv: float, grade: float, dt: float) -> void:
	var sp: Dictionary = SPECS[v.kind]
	# Longitudinal acceleration / braking.
	var prev_v := v.speed
	if target_v >= v.speed:
		v.speed = minf(target_v, v.speed + float(sp.accel) * dt)
		v.braking = false
	else:
		var decel := float(sp.brake)
		v.speed = maxf(target_v, v.speed - decel * dt)
		v.braking = (prev_v - v.speed) / maxf(dt, 0.001) > 1.4
	v.throttle = clampf((target_v - prev_v) * 0.25 + 0.35 + maxf(grade, 0.0) * 0.04, 0.1, 1.0)

	# Lateral lane update & steering estimate: eased, so that nothing snaps sideways.
	v.prev_lane = v.lane
	var was_lat := v.lat
	v.lat = move_toward(v.lat, clampf((target_lane - v.lane) * 3.0, -lane_rate, lane_rate), lane_rate * 4.0 * dt)
	v.lane += v.lat * dt
	var lat_v := v.lat
	v.turn = lerpf(v.turn, clampf(lat_v / maxf(v.speed, 5.0), -0.2, 0.2), 1.0 - exp(-dt * 6.0))
	var target_steer := clampf(curv * 4.5 + lat_v / maxf(v.speed, 4.0) * 1.4, -0.42, 0.42)
	v.steer = lerpf(v.steer, target_steer, 1.0 - exp(-dt * 9.0))

	# Lean angle for motorcycles (and subtle roll reference for cars).
	var lat_accel := v.speed * v.speed * curv + (v.lat - was_lat) / maxf(dt, 0.001) * 0.6
	var target_lean := clampf(atan2(lat_accel, 9.81), -float(sp.max_lean), float(sp.max_lean))
	v.lean = lerpf(v.lean, target_lean, 1.0 - exp(-dt * 8.0))


## Metres to the next trail on the course in front of a vehicle, INF if it is far.
func _trail_ahead(v: Vehicle) -> float:
	if route.trail_fraction > 0.0:
		for m in range(4, 160, 6):
			if route.surface_at(v.d + m * v.dir) == RidePhysics.SURFACE_TRAIL:
				return m
	return INF


## Lets a vehicle drive on along the road it is on (see Route.road_at), whatever its route does.
func _follow_road(v: Vehicle, on: Dictionary) -> void:
	v.road = int(on.road)
	v.s = float(on.s)
	v.prev_s = v.s
	v.way = float(on.sign) * v.dir
	v.lane += float(on.lat) * v.way


## Takes a vehicle off the course: it has a road or a route of its own from now on.
func _leave(v: Vehicle, gone := 0.0) -> void:
	v.gone = gone
	v.near = route.closest(spot(v), _player_d, SHOW + 60.0)
	vehicles.erase(v)
	leaving.append(v)


## Takes a vehicle back onto the course once that goes along the road it is on.
func _rejoin(v: Vehicle) -> bool:
	var at := route.joins(spot(v), _heading(v, 0.0), v.road if v.road >= 0 else int(v.route.road_at(v.d).road), v.near)
	v.near = at.near
	if not at.has("d"):
		return false
	var own := _own_surface(v.kind)
	if route.surface_at(at.d) != own or route.surface_at(float(at.d) + LEAVE * float(at.dir)) != own:
		return false
	v.route = null
	v.road = -1
	v.d = at.d
	v.prev_d = v.d
	v.dir = at.dir
	v.lane = float(at.lane) * v.dir
	v.reach = WINDOW
	v.pass_commit = 0.0
	return true


## Those who have left the course: on along their route or road until out of sight.
func _step_leaving(dt: float) -> void:
	for v: Vehicle in leaving.duplicate():
		if _rejoin(v):
			leaving.erase(v)
			vehicles.append(v)
	if leaving.is_empty():
		return
	var all := _users + _elsewhere + as_users(vehicles)
	for v in leaving:
		var sp: Dictionary = SPECS[v.kind]
		if v.road < 0 and v.kind != VehicleModel.KIND_DIRTBIKE and v.route.surface_at(v.d + LEAVE * v.dir) == RidePhysics.SURFACE_TRAIL:
			_follow_road(v, v.route.road_at(v.d))
		var rd := route.world.roads[v.road] if v.road >= 0 else null
		var target_v := minf(v.cruise_speed, _road_corner_speed(v))
		var lim_kmh := Route.road_speed_limit_kmh(route.world, rd, v.s) if rd else v.route.speed_limit_kmh(v.d)
		if lim_kmh > 0:
			target_v = minf(target_v, lim_kmh / 3.6 * float(sp.limit_mult))
		if rd and not rd.closed:      # waits where the road ends
			var left := rd.length - v.s if v.way > 0.0 else v.s
			target_v = minf(target_v, sqrt(float(sp.brake) * maxf(left - 10.0, 0.0)))
		var line := _road_line(v.road, v.s, v.way) if rd else v.route.way_from(v.d, v.dir)
		var rest := as_users(leaving.filter(func(o: Vehicle) -> bool: return o != v))
		var lane := _free_lane(v, all + rest)
		var others := all
		if v.kind == VehicleModel.KIND_DIRTBIKE:      # past the people on its trail as on the course
			var near := all.filter(func(u: RoadUser) -> bool: return u.route == v.route)
			others = all.filter(func(u: RoadUser) -> bool: return u.route != v.route)
			lane = _steer_clear(v, lane, near)
			target_v = minf(target_v, _rider_speed_cap(v, near, lane, float(sp.lane_rate)))
		target_v = minf(target_v, _crossing_cap(v, line, others, rest))
		var curv := -_heading(v, -5.0).cross(_heading(v, 5.0)).y / 10.0
		_drive(v, target_v, lane, float(sp.lane_rate), curv, 0.0, dt)
		var moved := v.speed * dt
		v.flash_level = move_toward(v.flash_level, 0.0, dt * 8.0)
		v.prev_s = v.s
		v.s += moved * v.way
		v.gone += moved
		v.prev_d = v.d
		v.d += moved * v.dir
		_update_engine_pitch(v, dt)
	for v: Vehicle in leaving.duplicate():
		if spot(v).distance_to(_here) > SHOW + 10.0:
			leaving.erase(v)
			vehicles.append(v)
			_spawn(v, false)


## Its own lane again for a vehicle that has left the course, once nobody is beside it there.
func _free_lane(v: Vehicle, users: Array[RoadUser]) -> float:
	var own := maxf(v.keep_lane, 0.64)      # on a trail others can come past there
	var over := own - v.lane
	if absf(over) < 0.05:
		return own
	var sp: Dictionary = SPECS[v.kind]
	var fwd := _heading(v, 0.0)
	var right := fwd.cross(Vector3.UP)
	for u in users:
		var off := (u.later(0.0)[0] as Vector3) - spot(v)
		var room := absf(off.dot(fwd)) - float(sp.half_len) - u.half_len
		var beside := off.dot(right) * signf(over)
		var closing := (v.speed - u.speed) * signf(off.dot(fwd))
		if room < 1.5 + maxf(closing, 0.0) * 1.5 and beside > 0.0 and beside < absf(over) + float(sp.half_w) + u.half_w + 0.3:
			return v.lane
	return own


## Some vehicles as those on another road see them.
func as_users(some: Array[Vehicle]) -> Array[RoadUser]:
	var out: Array[RoadUser] = []
	for v in some:
		var u := RoadUser.make(v.d, v.speed, v.dir, v.lane, route if v.route == null else v.route)
		u.half_len = SPECS[v.kind].half_len
		u.half_w = SPECS[v.kind].half_w
		u.road = v.road
		u.s = v.s
		u.way = v.way
		out.append(u)
	return out


## Where a vehicle is in the world.
func spot(v: Vehicle) -> Vector3:
	return _wheel_point(v, v.d if v.road < 0 else v.s, v.lane)


## A point on the ground, `lane` metres right of the centre line in the vehicle's own
## direction: `at` metres along the course, or along its route or road once it has left.
func _wheel_point(v: Vehicle, at: float, lane: float) -> Vector3:
	if v.road < 0:
		return _point(at, lane * v.dir, v.route)
	var rd := route.world.roads[v.road]
	var side := lane * v.way
	return rd.sample(at, true) + _road_flat(rd, at).cross(Vector3.UP) * side + Vector3.UP * route.world.road_surface(rd.wrap_s(at), side, v.road)


static func _road_flat(rd: WorldGen.Road, at: float) -> Vector3:
	var a := rd.sample(at - 6.0)
	var b := rd.sample(at + 6.0)
	return Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()


## The way a vehicle that has left the course will be going `ahead` metres further on (flat).
func _heading(v: Vehicle, ahead: float) -> Vector3:
	if v.road < 0:
		return _flat(v.d + ahead * v.dir, v.route) * v.dir
	return _road_flat(route.world.roads[v.road], v.s + ahead * v.way) * v.way


## Like Route.way_from, for somebody at `s` of a road.
func _road_line(road: int, s: float, way: float) -> Callable:
	var rd := route.world.roads[road]
	return func(ahead: float) -> Array:
		return [rd.sample(s + ahead * way), _road_flat(rd, s + ahead * way).cross(Vector3.UP) * way]


## Like Route.corner_speed, for a vehicle that has left the course.
func _road_corner_speed(v: Vehicle) -> float:
	var sp: Dictionary = SPECS[v.kind]
	var cap := INF
	var was := _heading(v, 0.0)
	for k in 8:
		var next := _heading(v, 10.0 * (k + 1))
		var bend := absf(was.angle_to(next)) / 10.0
		cap = minf(cap, sqrt(float(sp.grip) / maxf(bend, 0.0005) + float(sp.brake) * 10.0 * k))
		was = next
	return cap


## Highest speed for driving on along `line` where the course turns off or comes in: behind the
## `rest` who do so, and short of any of the `users` whose way crosses in the next seconds.
func _crossing_cap(v: Vehicle, line: Callable, users: Array[RoadUser], rest: Array[RoadUser]) -> float:
	var sp: Dictionary = SPECS[v.kind]
	var half := Vector2(float(sp.half_len), float(sp.half_w))
	var brake := 1.1 * float(sp.brake)
	return minf(meeting_cap(line, v.speed, v.lane, half, brake, users), meeting_cap(line, v.speed, v.lane, half, brake, rest, 1))


## Highest speed for somebody whose way others will be in within the next seconds: behind
## those who go along it, short of where the others cross it. `line`: the way so many metres
## ahead, as [centre, right] (Route.way_from); `half`: half their length and width; `looks`: 1
## for only those who are in the way now, but anyway those who are to be let through.
static func meeting_cap(line: Callable, speed: float, lane: float, half: Vector2, brake: float, users: Array[RoadUser], looks := 6) -> float:
	var cap := INF
	var start: Array = line.call(0.0)
	var base: Vector3 = start[0]
	var fwd := Vector3.UP.cross(start[1])
	for u in users:
		if u.here().distance_to(base) > CROSSING + 15.0:
			continue
		var was := Vector2(INF, 0.0)
		for look in (6 if u.on_way.is_valid() else looks):
			var t := 0.7 * look
			var there := u.later(t)
			var p: Vector3 = there[0]
			var now := Vector2((p - base).dot(fwd), 0.0)      # metres ahead, metres right
			if look == 0 and now.x < 0.0 and (there[1] as Vector3).dot(fwd) > 0.7:
				break      # coming up behind: they brake themselves
			if absf(now.x) > CROSSING + 15.0:
				was.x = INF
				continue
			var at: Array = line.call(now.x)
			now.y = (p - (at[0] as Vector3)).dot(at[1]) - lane
			var ahead := now.x
			var beside := absf(now.y)
			if was.x < INF and was.y * now.y < 0.0:      # they get across between two looks
				var k := was.y / (was.y - now.y)
				ahead = lerpf(was.x, now.x, k)
				t -= 0.7 * (1.0 - k)
				beside = 0.0
			was = now
			# Those who come from the side are as wide as they are long.
			var along := (there[1] as Vector3).dot(Vector3.UP.cross(at[1]))
			var askew := absf((there[1] as Vector3).dot(at[1]))
			var in_line := sqrt(maxf(1.0 - askew * askew, 0.0))
			var size := Vector2(in_line * u.half_len + askew * u.half_w, in_line * u.half_w + askew * u.half_len)
			var spare := 0.1 if along < -0.9 else 0.4      # there is not more room where two meet on a trail
			if beside < half.y + size.y + spare and ahead > -half.x - size.x and speed * t < ahead + half.x + size.x + 1.0:
				cap = minf(cap, _speed_behind_gap(ahead - half.x - size.x - 1.5, maxf((there[1] as Vector3).dot(fwd) * u.speed, 0.0), brake))
	return cap


## Behind somebody who may brake as hard as they can.
static func _speed_behind_gap(gap: float, lead_v: float, brake: float) -> float:
	var room := brake * maxf(gap, 0.0)
	return maxf(minf(lead_v + sqrt(room), sqrt(lead_v * lead_v + 1.6 * room)) - (1.0 if gap < 0.0 else 0.0), 0.0)


## Vehicles a rider can have right in front: those on the course, and those just leaving it.
func _on_course() -> Array[Vehicle]:
	if leaving.is_empty():
		return vehicles
	return vehicles + leaving.filter(func(v: Vehicle) -> bool: return v.gone < LEAVE)


## Riders and walkers close enough to matter to a vehicle.
func _users_near(v: Vehicle) -> Array[RoadUser]:
	var out: Array[RoadUser] = []
	for u in _users:
		if absf(u.d - v.d) < 190.0:
			out.append(u)
	return out


## The rider going the vehicle's way who matters next: the nearest one alongside or
## ahead, else the one just left behind.
func _rider_ahead(v: Vehicle, near: Array[RoadUser]) -> RoadUser:
	var ahead: RoadUser = null
	var ahead_rel := INF
	var passed: RoadUser = null
	var passed_rel := -14.0
	for u in near:
		if u.dir != v.dir or u.walker or u.turning != 0.0:
			continue
		var rel := (u.d - v.d) * v.dir
		if rel > -2.0 and rel < ahead_rel:
			ahead = u
			ahead_rel = rel
		elif rel <= -2.0 and rel > passed_rel:
			passed = u
			passed_rel = rel
	return passed if passed != null and ahead_rel > 30.0 else ahead


## Bends the wanted lane so that it leaves room to everyone alongside or about to be met.
func _steer_clear(v: Vehicle, target: float, near: Array[RoadUser]) -> float:
	var sp: Dictionary = SPECS[v.kind]
	var trail := v.kind == VehicleModel.KIND_DIRTBIKE
	var edge := 1.26 if trail else 2.6
	var spare := 0.08 if trail else 0.4
	# Lines that are taken, as [from, to]: by those alongside (everything beyond them
	# too, it stays on its side) and by those it is about to meet.
	var beside: Array[Vector2] = []
	var met: Array[Vector2] = []
	for u in near:
		var rel := (u.d - v.d) * v.dir
		var gap := absf(rel) - float(sp.half_len) - u.half_len
		var closing := (v.speed - u.speed * u.dir * v.dir) * (1.0 if rel > 0.0 else -1.0)
		if gap > 1.5 + maxf(closing, 0.0) * 2.2:
			continue
		var lane_t := u.lane * u.dir * v.dir
		var need := float(sp.half_w) + u.half_w + spare
		if gap < 1.5 and absf(v.lane - lane_t) > need * 0.6:
			beside.append(Vector2(-INF, lane_t + need) if v.lane > lane_t else Vector2(lane_t - need, INF))
		elif (u.dir != v.dir or u.walker) and u.turning == 0.0:
			met.append(Vector2(lane_t - need, lane_t + need))
		# Someone ahead going the same way: stay behind until there is room to pass.
	var line := _free_line(target, beside + met, edge)
	if line == INF:      # no way through: it brakes, on this side
		line = _free_line(target, beside, maxf((1.7 if trail else 4.6) - float(sp.half_w), absf(v.lane)))
	target = line if line < INF else v.lane
	# Somebody on each side: through the middle.
	var lo := -INF
	var hi := INF
	for u in near:
		if absf(u.d - v.d) > float(sp.half_len) + u.half_len + 1.5:
			continue
		var lane_t := u.lane * u.dir * v.dir
		var clear := float(sp.half_w) + u.half_w
		if lane_t < v.lane:
			lo = maxf(lo, lane_t + clear)
		else:
			hi = minf(hi, lane_t - clear)
	if lo > -INF and hi < INF and (target < lo or target > hi or hi - lo < 2.0 * spare):
		target = (lo + hi) * 0.5
	return target


## The line closest to `target` outside all the `taken` stretches [from, to] and at most
## `edge` from the centre, the right one if two are as close; INF if there is none.
static func _free_line(target: float, taken: Array[Vector2], edge: float) -> float:
	var lines: Array[float] = [target]
	for t in taken:
		lines.append(t.y)
		lines.append(t.x)
	var best := INF
	for line in lines:
		if line != target and absf(line) > edge or absf(line - target) >= absf(best - target):
			continue
		if taken.all(func(t: Vector2) -> bool: return line <= t.x + 0.001 or line >= t.y - 0.001):
			best = line
	return best


## Highest speed that still lets a vehicle slow down behind those it would hit.
func _rider_speed_cap(v: Vehicle, near: Array[RoadUser], target: float, lane_rate: float) -> float:
	var sp: Dictionary = SPECS[v.kind]
	var cap := INF
	for u in near:
		var gap := (u.d - v.d) * v.dir - float(sp.half_len) - u.half_len
		if gap < -1.5:
			continue
		var lane_t := u.lane * u.dir * v.dir
		# Less than _steer_clear leaves, or it would wait beside them for ever.
		var clear := float(sp.half_w) + u.half_w + (0.01 if v.kind == VehicleModel.KIND_DIRTBIKE else 0.12)
		var now := absf(v.lane - lane_t)
		var along := u.speed * u.dir * v.dir
		if absf(target - lane_t) >= clear and not (u.turning != 0.0 and u.dir == v.dir):
			if now >= clear:
				continue
			# On its way out of the line: fine if that is done in time.
			if (clear - now) / lane_rate * 1.15 + 0.1 < gap / maxf(v.speed - along, 0.1):
				continue
		var follow := maxf(along, 0.0)
		cap = minf(cap, follow + sqrt(2.0 * 0.55 * float(sp.brake) * maxf(gap - 1.5, 0.0)) - (1.0 if gap < 1.0 else 0.0))
	return maxf(cap, 0.0)


## The last resort, should a rider swerve: fall in behind, or move over.
func _enforce_rider_clearance() -> void:
	for v in vehicles:
		var sp: Dictionary = SPECS[v.kind]
		for u in _users:
			if not hits(v, u):
				continue
			rescues += 1
			var min_long := float(sp.half_len) + u.half_len
			var rel := (u.d - v.d) * v.dir
			if u.dir == v.dir and rel > 0.0 and min_long - rel < 1.0:
				v.d = u.d - min_long * v.dir
				v.speed = clampf(v.speed, 0.0, maxf(u.speed, 0.0))
				v.braking = true
			else:
				var lane_t := u.lane * u.dir * v.dir
				var side := signf(v.lane - lane_t) if absf(v.lane - lane_t) > 0.05 else (-1.0 if u.dir == v.dir else 1.0)
				v.lane = lane_t + side * (float(sp.half_w) + u.half_w + 0.02)


func anyone_near(d: float, reach: float, on := route) -> bool:
	for v in vehicles + leaving:
		if v.road < 0 and (route if v.route == null else v.route) == on and absf(v.d - d) < reach:
			return true
	return false


## Highest speed (m/s) at which a rider does not run into a vehicle ahead of them.
## Ignores vehicles pulling away quickly or already moving out into the passing lane.
func speed_behind(d: float, dir: float, lane: float, rider_v := 0.0) -> float:
	var cap := INF
	for v in _on_course():
		if v.dir != dir:
			continue
		var sp: Dictionary = SPECS[v.kind]
		var rel := (v.d - d) * dir
		var gap := rel - float(sp.half_len) - 0.95
		if rel < 0.0 or gap > 45.0 or absf(v.lane - lane) >= float(sp.half_w) + 0.35:
			continue
		if gap > 2.2 and v.speed > rider_v + 1.5:
			continue
		if gap > 0.8 and v.lane < 0.35 and v.lat < -0.15:
			continue
		cap = minf(cap, v.speed + sqrt(2.0 * 2.5 * maxf(gap - 1.5, 0.0)) - (0.8 if gap < 1.0 else 0.0))
		if v.braking:      # it may stop, and needs half the way for that
			cap = minf(cap, sqrt(2.0 * 4.0 * maxf(gap - 1.5, 0.0) + 0.5 * v.speed * v.speed))
	return maxf(cap, 0.0)


## True if a slower or stopped same-direction vehicle is blocking `lane` ahead of the rider.
func slow_ahead(d: float, dir: float, lane: float, rider_v: float) -> bool:
	for v in _on_course():
		if v.dir != dir:
			continue
		var sp: Dictionary = SPECS[v.kind]
		var rel := (v.d - d) * dir
		var gap := rel - float(sp.half_len) - 0.95
		if gap > -1.0 and gap < 18.0 and v.speed < rider_v - 0.4 and absf(v.lane - lane) < float(sp.half_w) + 0.45:
			return true
	return false


## The line (metres right of the centre) that makes `room` for a motorbike coming along a
## trail; -INF if none does.
func room_for_coming(d: float, dir: float, speed: float, room: float) -> float:
	for v in vehicles:
		var gap := (v.d - d) * dir
		if v.dir != dir and gap > -float(SPECS[v.kind].half_len) - 1.0 and gap < 5.0 + (v.speed + speed) * 3.0:
			return room
	return -INF


## Whether a rider can move out from `lane` to `out` to pass another (metres):
## nothing is passing them or has pulled out to, and nothing comes along there.
## `now`: their speed, `speed`: the one they pass with.
func room_to_move_out(d: float, dir: float, lane: float, out: float, speed: float, now: float) -> bool:
	for v in vehicles:
		var sp: Dictionary = SPECS[v.kind]
		var rel := (v.d - d) * dir
		var reach := float(sp.half_len) + 0.95
		if v.dir != dir:
			if rel > -reach and rel < reach + 8.0 + (v.speed + speed) * 2.5 and absf(-v.lane - out) < float(sp.half_w) + 0.5:
				return false
			continue
		if rel > reach + 2.0 or rel < -(reach + 4.0 + maxf(v.speed - now, 0.0) * 1.6):
			continue
		if v.lane < lane - 0.2 and v.lane + float(sp.half_w) > out - 0.7:
			return false
	return true


func _enforce_separation() -> void:
	var n := vehicles.size()
	for i in n:
		var a := vehicles[i]
		var sa: Dictionary = SPECS[a.kind]
		for j in range(i + 1, n):
			var b := vehicles[j]
			var sb: Dictionary = SPECS[b.kind]
			var min_long := float(sa.half_len) + float(sb.half_len) + 0.6
			var min_lat := float(sa.half_w) + float(sb.half_w) + 0.25
			if a.dir == b.dir:
				var lat_gap := absf(a.lane - b.lane)
				var raw := (b.d - a.d) * a.dir
				if lat_gap < min_lat and absf(raw) < min_long:
					var lead := b if raw >= 0.0 else a
					var trail := a if raw >= 0.0 else b
					trail.d = lead.d - min_long * lead.dir
					trail.speed = minf(trail.speed, lead.speed)
					trail.braking = true
			else:
				if absf(a.d - b.d) < min_long + 2.5:
					var rl_a := a.lane * a.dir
					var rl_b := b.lane * b.dir
					if absf(rl_a - rl_b) < min_lat:
						var sep := (min_lat - absf(rl_a - rl_b)) * 0.5 + 0.15
						a.lane = maxf(a.lane + sep, a.keep_lane)
						b.lane = maxf(b.lane + sep, b.keep_lane)


func _trigger_horn(v: Vehicle) -> void:
	if not v.impatient:
		return
	v.honk_count += 1
	v.honk_bursts += 1
	v.honk_cooldown = _rng.randf_range(2.0, 2.8)
	if v.horn_player != null and audio_mix > 0.001 and absf(v.d - _player_d) < 300.0:
		v.horn_player.pitch_scale = _rng.randf_range(0.97, 1.03)
		v.horn_player.volume_db = linear_to_db(maxf(0.5 * audio_mix, 0.0001))
		v.horn_player.play()


## Returns [bumper_gap_m, oncoming_speed_ms] of nearest oncoming vehicle ahead.
func _nearest_oncoming_info(v: Vehicle) -> Array:
	var best := INF
	var best_v := 20.0
	var sv: Dictionary = SPECS[v.kind]
	for o in vehicles:
		if o == v or o.dir == v.dir:
			continue
		var so: Dictionary = SPECS[o.kind]
		var gap := (o.d - v.d) * v.dir - (float(sv.half_len) + float(so.half_len))
		if gap > -12.0 and gap < best:
			best = gap
			best_v = o.speed
	return [best, best_v]


func _oncoming_encroaching(v: Vehicle, max_gap: float) -> bool:
	var sv: Dictionary = SPECS[v.kind]
	for o in vehicles:
		if o == v or o.dir == v.dir:
			continue
		var so: Dictionary = SPECS[o.kind]
		var gap := (o.d - v.d) * v.dir - (float(sv.half_len) + float(so.half_len))
		if gap > -6.0 and gap <= max_gap + 5.0 and o.lane < 0.65:
			return true
	return false


## Returns [bumper_gap_m, lead_vehicle] of nearest same-direction vehicle sharing our lane.
func _nearest_lead_info(v: Vehicle) -> Array:
	var best := INF
	var best_o: Vehicle = null
	var sv: Dictionary = SPECS[v.kind]
	for o in vehicles:
		if o == v or o.dir != v.dir:
			continue
		var so: Dictionary = SPECS[o.kind]
		var min_lat := float(sv.half_w) + float(so.half_w) + 0.55
		if absf(o.lane - v.lane) >= min_lat:
			continue
		var gap := (o.d - v.d) * v.dir - (float(sv.half_len) + float(so.half_len))
		if gap > -2.0 and gap < best:
			best = gap
			best_o = o
	return [best, best_o]


## True if no same-direction vehicle occupies `cand_lane` within `[back_m, front_m]`.
func _lane_clear(v: Vehicle, cand_lane: float, back_m: float, front_m: float) -> bool:
	var sv: Dictionary = SPECS[v.kind]
	for o in vehicles:
		if o == v or o.dir != v.dir:
			continue
		var so: Dictionary = SPECS[o.kind]
		var rel := (o.d - v.d) * v.dir
		if rel < back_m - float(sv.half_len) - float(so.half_len) or rel > front_m + float(sv.half_len) + float(so.half_len):
			continue
		if absf(o.lane - cand_lane) < float(sv.half_w) + float(so.half_w) + 0.5:
			return false
	return true


func _avoid_lateral_sideswipe(v: Vehicle, target_lane: float) -> float:
	var sv: Dictionary = SPECS[v.kind]
	var out := target_lane
	for o in vehicles:
		if o == v or o.dir != v.dir:
			continue
		var so: Dictionary = SPECS[o.kind]
		var min_long := float(sv.half_len) + float(so.half_len) + 2.5
		if absf(o.d - v.d) >= min_long:
			continue
		var min_lat := float(sv.half_w) + float(so.half_w) + 0.45
		if absf(out - o.lane) < min_lat:
			out = o.lane + min_lat if v.lane >= o.lane else o.lane - min_lat
	return out


func _update_engine_pitch(v: Vehicle, dt: float) -> void:
	var sp: Dictionary = SPECS[v.kind]
	var gears: Array = sp.gears
	var gi := 0
	var lo_v := 0.0
	var hi_v := float(gears[0])
	for i in gears.size():
		if v.speed <= float(gears[i]) or i == gears.size() - 1:
			gi = i
			lo_v = 0.0 if i == 0 else float(gears[i - 1]) * 0.68
			hi_v = float(gears[i])
			break
	var norm := clampf((v.speed - lo_v) / maxf(hi_v - lo_v, 1.0), 0.0, 1.15)
	var target_pitch := lerpf(float(sp.pitch_lo), float(sp.pitch_hi), clampf(norm * 0.88 + v.throttle * 0.14, 0.0, 1.15))
	if gi > 0:
		target_pitch *= 0.96
	v.rpm_pitch = lerpf(v.rpm_pitch, target_pitch, 1.0 - exp(-dt * 7.5))


## Frame update: place visible vehicles cleanly on the road surface, animate
## wheels/steering/lean/lights/flashing, and drive 3D engine audio.
func place(delta: float, frac: float, night := false) -> void:
	if route == null or vehicles.is_empty() and leaving.is_empty():
		return
	var beam_candidates: Array = []
	for v in vehicles + leaving:
		var off := v.road >= 0
		var s := lerpf(v.prev_s, v.s, frac) if off else lerpf(v.prev_d, v.d, frac)
		var way := v.way if off else v.dir
		var far := _here.distance_to(_wheel_point(v, s, 0.0) if off or v.route else route.place(s))
		var vis := far < SHOW
		v.model.visible = vis
		if not vis:
			v.model.set_lights(VehicleModel.LIGHTS_OFF)
			_update_audio(v, far, false)
			continue
		var wb_r := v.model.wheelbase_rear()
		var wb_f := v.model.wheelbase_front()
		var rear := _wheel_point(v, s - wb_r * way, v.lane)
		var front := _wheel_point(v, s + wb_f * way, v.lane)
		var fwd := (front - rear).normalized()
		if fwd.length_squared() < 1e-6:
			fwd = Vector3.FORWARD
		fwd = (fwd + fwd.cross(Vector3.UP) * v.turn).normalized()
		v.model.global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), rear.lerp(front, wb_r / (wb_r + wb_f)))
		v.model.update(v.speed, v.steer, v.lean, v.braking, v.flash_level, delta)
		if not night:
			v.model.set_lights(VehicleModel.LIGHTS_OFF)
		elif far < LIGHT_BEAM_RANGE:
			beam_candidates.append([far, v])
		else:
			v.model.set_lights(VehicleModel.LIGHTS_EMISSIVE)
		_update_audio(v, far, true)

	if night and not beam_candidates.is_empty():
		beam_candidates.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
		for i in beam_candidates.size():
			var veh: Vehicle = beam_candidates[i][1]
			veh.model.set_lights(VehicleModel.LIGHTS_REMOTE if i < MAX_REMOTE_BEAMS else VehicleModel.LIGHTS_EMISSIVE)


func _update_audio(v: Vehicle, far: float, vis: bool) -> void:
	if v.engine_player == null:
		return
	var audible := vis and far < AUDIO_RANGE and audio_mix > 0.001
	if not audible:
		if v.engine_player.playing:
			v.engine_player.stop()
			v.road_player.stop()
		return
	var sp: Dictionary = SPECS[v.kind]
	var load_gain := lerpf(0.68, 1.15, v.throttle) * clampf(0.45 + v.speed / 28.0, 0.45, 1.25)
	var lin := float(sp.base_gain) * load_gain * audio_mix
	v.engine_player.volume_db = linear_to_db(maxf(lin, 0.0001))
	v.engine_player.pitch_scale = clampf(v.rpm_pitch, 0.45, 2.4)
	# Past walking pace a car is mostly the rush of its tyres.
	var roll := pow(clampf(v.speed / 25.0, 0.0, 1.3), 1.6)
	v.road_player.volume_db = linear_to_db(maxf(float(sp.road_gain) * roll * audio_mix, 0.0001))
	v.road_player.pitch_scale = lerpf(0.75, 1.15, clampf(v.speed / 30.0, 0.0, 1.0))
	if not v.engine_player.playing:
		v.engine_player.play(_rng.randf() * 4.0)
		v.road_player.play(_rng.randf() * 30.0)


## Aerodynamic drag factor (0.60..1.0) `gap` metres behind the rear bumper/tyre of
## a motor vehicle of `kind`. Cars and SUVs create a deeper, longer wake than bikes.
static func vehicle_draft_factor(gap: float, kind: String) -> float:
	var min_f := 0.60
	var peak := 3.8
	var reach := 14.0
	match kind:
		VehicleModel.KIND_SUV:
			min_f = 0.60
			peak = 4.5
			reach = 16.0
		VehicleModel.KIND_SPORTS:
			min_f = 0.62
			peak = 3.2
			reach = 13.0
		VehicleModel.KIND_SPORTBIKE, VehicleModel.KIND_DIRTBIKE:
			min_f = 0.64
			peak = 2.5
			reach = 10.5
	if gap < 0.3 or gap > reach:
		return 1.0
	return lerpf(min_f, 1.0, smoothstep(peak, reach, gap))


## Best slipstream behind any same-direction moving motor vehicle ahead of the
## player on `on`: `{factor, gap, kind}` (`factor = 1.0` and `kind = ""` if none).
func draft_info(player_d: float, player_lane_m: float, on: Route = null) -> Dictionary:
	var target := route if on == null else on
	var best_f := 1.0
	var best_gap := INF
	var best_kind := ""
	for v in vehicles:
		if v.road >= 0 or v.dir < 0.0 or v.speed < 1.5:
			continue
		if v.route != null and target != null and v.route != target:
			continue
		var sp: Dictionary = SPECS[v.kind]
		var lat := absf(v.lane - player_lane_m)
		var inner := float(sp.half_w)
		var outer := inner + 0.55
		if lat >= outer:
			continue
		var gap := (v.d - float(sp.half_len)) - player_d
		if gap < 0.3 or gap > 16.0:
			continue
		var f := lerpf(vehicle_draft_factor(gap, v.kind), 1.0, smoothstep(inner, outer, lat))
		if f < best_f:
			best_f = f
			best_gap = gap
			best_kind = v.kind
	return {factor = best_f, gap = best_gap, kind = best_kind}


func _curvature_at(s: float, dir: float) -> float:
	var f1 := _flat(s - 5.0 * dir) * dir
	var f2 := _flat(s + 5.0 * dir) * dir
	return -f1.cross(f2).y / 10.0


func _flat(s: float, on: Route = null) -> Vector3:
	if on == null:
		on = route
	var a := on.place(s - 6.0)
	var b := on.place(s + 6.0)
	return Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()


func _point(s: float, route_lane: float, on: Route = null) -> Vector3:
	if on == null:
		on = route
	var right := _flat(s, on).cross(Vector3.UP)
	return on.place(s) + right * route_lane + Vector3.UP * on.surface(s, route_lane)
