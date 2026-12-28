# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Traffic
extends Node3D
## Other riders out on the route: some going your way at their own pace, some
## coming the other way. They exist within WINDOW metres of you, keep right,
## move out to pass, brake for bends, and are only drawn and animated when near.
## Where you turn off, those in sight ride on along their own way. Nobody comes or
## goes in sight. You can sit on the wheel of one going your way.

const WINDOW := 700.0        # metres ahead / behind the player they exist in
const SHOW := 240.0          # drawn within this distance
const ANIM_FULL := 70.0      # animated every frame within this, every other frame beyond
const LIGHT_BEAM_RANGE := 85.0   # metres within which NPCs may cast a headlight beam at night
const MAX_REMOTE_BEAMS := 4
const PASS_LANE := 0.55      # metres right of the centre line while overtaking
const CLEAR := 8.0           # metres between a newcomer and everyone already there
const STOPS := 3.5           # m/s² riders brake with to let the player turn
const PULL_IN := 6.0         # metres past someone before moving back into line
const PULL_IN_TRAIL := 3.0   # the same on a trail, where being out is in everyone's way
const PASS_LANE_TRAIL := -2.4   # the same on a trail, where lanes are scaled to its width (Route.lane_scale)
# On a trail everyone makes room for the others, metres right of its centre:
const ROOM := 0.5            # for someone who comes or passes
const ROOM_FOR_TWO := 1.06   # for two who come side by side
const ROOM_OUT := -0.34      # the one passing, while someone comes
const PASSES := -0.1         # who rides further left than this is passing
const BIKE := 1.9            # metres along the road one bike takes up
const FASTER := 0.35         # m/s: so much slower are those worth passing ...
const FASTER_WHEEL := 0.65   # ... and those the player may want to draft,
const WHEEL_TIME := 5.0      # for so many seconds: who still pushes harder then wants past
const FASTER_STILL := 0.25   # them, if so much faster
const SPURT := 1.15          # how much harder the riders here push while they pass
const EASE_OFF := 0.6        # m/s: behind someone online nobody falls back faster than this
const FASTER_PART := 0.12    # or this part of their speed, if that is less (steep climbs)
const KITS: Array[Color] = [
	Color(0.85, 0.12, 0.12), Color(0.95, 0.75, 0.1), Color(0.1, 0.55, 0.3), Color(0.92, 0.92, 0.9),
	Color(0.55, 0.15, 0.6), Color(0.05, 0.6, 0.75), Color(0.95, 0.4, 0.55), Color(0.2, 0.2, 0.22),
	Color(0.9, 0.45, 0.1), Color(0.35, 0.5, 0.9),
]
## What goes with them: pattern of the jersey (see RiderProfile.PATTERNS), its second
## colour and the helmet. A third of the riders wear plain ones.
const DESIGNS := [
	{pattern = "none", accent = Color(0.95, 0.95, 0.93), helmet = Color(0.9, 0.9, 0.89)},
	{pattern = "fade", accent = Color(0.85, 0.3, 0.08), helmet = Color(0.12, 0.12, 0.14)},
	{pattern = "contours", accent = Color(0.8, 0.92, 0.7), helmet = Color(0.9, 0.9, 0.89)},
	{pattern = "hoops", accent = Color(0.08, 0.16, 0.42), helmet = Color(0.08, 0.16, 0.42)},
	{pattern = "facets", accent = Color(0.9, 0.35, 0.55), helmet = Color(0.9, 0.9, 0.89)},
	{pattern = "none", accent = Color(0.06, 0.12, 0.3), helmet = Color(0.06, 0.12, 0.3)},
	{pattern = "fade", accent = Color(0.4, 0.12, 0.45), helmet = Color(0.9, 0.9, 0.89)},
	{pattern = "chevron", accent = Color(0.75, 0.78, 0.2), helmet = Color(0.12, 0.12, 0.14)},
	{pattern = "none", accent = Color(0.12, 0.12, 0.14), helmet = Color(0.9, 0.45, 0.1)},
	{pattern = "stripes", accent = Color(0.92, 0.92, 0.9), helmet = Color(0.9, 0.9, 0.89)},
]


class Npc:
	var avatar: RiderAvatar
	var physics := RidePhysics.new()
	var bike_type := RidePhysics.BIKE_ROAD
	var d := 0.0             # position on the route, unwrapped like the player's
	var prev_d := 0.0
	var dir := 1.0           # +1 with the route, -1 against it
	var lane := 1.8          # metres right of the centre line, in its own direction
	var keep := 1.8          # its usual line
	var lat := 0.0           # sideways speed, lane units per second
	var turn := 0.0          # how far the bike points out of the road's direction
	var swerve := 0.0        # curvature of that move, for the lean
	var wkg := 2.5
	var power := 0.0
	var phase := 0.0
	var anim_dt := 0.0
	var frame := 0
	var route: Route         # the player's, or the one they went on along when the player turned off
	var near := 0.0          # where the player's route then comes closest to them
	var reach := WINDOW      # metres along the road from the player before they are used again
	var me := VehicleTraffic.RoadUser.new()   # as the others see them (lane not scaled)


	func show() -> void:
		me.route = route
		me.d = d
		me.speed = physics.speed
		me.dir = dir
		me.lane = lane
		me.keep = keep


var route: Route
var npcs: Array[Npc] = []
var player := VehicleTraffic.RoadUser.new()   # lane not scaled
var vehicles: VehicleTraffic                # the motor traffic they share the road with, if any
var others: Array[VehicleTraffic.RoadUser] = []:  # riders besides the player: pace partner, people online (lanes not scaled)
	set(value):
		others = value
		_gather()
var walkers: Array[VehicleTraffic.RoadUser] = []
var crossings: Array[Rect2] = []            # where the player or their partner turns across the other side (RideNavigator.crossing)
var _rng := RandomNumberGenerator.new()
var _player_d := 0.0
var _player_v := 0.0
var _here := Vector3.ZERO        # where the player is
var _on_wheel := 0.0             # seconds the player has been held up behind someone
var _riders: Array[VehicleTraffic.RoadUser] = []   # the player, `others` and everyone here
var _strangers: Array[VehicleTraffic.RoadUser] = []   # on another road than the player: riders and vehicles
var _tick := 0
var _frame := 0
var _t := 0.0                    # seconds ridden, for the slow swing in everyone's power


## Lane for passing another rider (before scaling with Route.lane_scale `ls`).
static func pass_lane(ls: float, on_road := PASS_LANE) -> float:
	return lerpf(PASS_LANE_TRAIL, on_road, clampf((ls - 0.18) / 0.82, 0.0, 1.0))


## One step sideways, easing into the move and out of it: (lane, lateral speed).
static func ease_lane(lane: float, lat: float, target: float, rate: float, dt: float) -> Vector2:
	lat = move_toward(lat, clampf((target - lane) * 2.5, -rate, rate), rate * 4.0 * dt)
	return Vector2(lane + lat * dt, lat)


## Whether two lanes are so close that one rider has to wait behind the other
## (`reach` metres on the road, less on a trail).
static func in_line(a: float, b: float, ls: float, reach := 0.65) -> bool:
	return absf(a - b) * ls < reach * lerpf(0.66, 1.0, clampf((ls - 0.18) / 0.82, 0.0, 1.0))


func setup(r: Route, count: int, player_d: float) -> void:
	_rng.seed = 90210
	_put_player(r, player_d)
	set_count(count)


func set_count(n: int) -> void:
	while npcs.size() > n:
		var x: Npc = npcs.pop_back()
		x.avatar.queue_free()
	while npcs.size() < n:
		var x := Npc.new()
		x.avatar = RiderAvatar.new()
		x.avatar.person = "rider_woman" if npcs.size() % 2 == 1 else ""
		add_child(x.avatar)
		x.avatar.set_look(kit_look(npcs.size()))
		if npcs.size() < 2:      # their other bike is ready when someone gets it in the ride
			x.avatar.set_bike_type(RidePhysics.BIKE_HARDTAIL)
		npcs.append(x)
		_spawn(x, true)
	_gather()


func _gather() -> void:
	_riders.assign([player])
	_riders.append_array(others)
	player.route = route
	for u in others:
		if u.route == null:
			u.route = route
	for x in npcs:
		_riders.append(x.me)


func _put_player(r: Route, d: float) -> void:
	route = r
	_player_d = d
	_here = r.place(d)


static func kit_look(i: int) -> Dictionary:
	var d: Dictionary = DESIGNS[i % DESIGNS.size()]
	return {jersey = KITS[i % KITS.size()], jersey_accent = d.accent, jersey_pattern = RiderProfile.pattern_index(d.pattern), helmet = d.helmet}


## A new route (or a jump along it): everyone gets a fresh place around the player.
func reset(r: Route, player_d: float) -> void:
	_put_player(r, player_d)
	player.out = false
	player.hold = 0.0
	for x in npcs:
		_spawn(x, true)
	_gather()


## Seamless route switch (U-turn or junction branch): those on a road that `new_route`
## goes along too are on it from now on. The others in sight ride on along their own.
func remap_route(new_route: Route, new_player_d: float) -> void:
	_put_player(new_route, new_player_d)
	player.out = false
	player.hold = 0.0
	for x in npcs:
		if _join(x):
			continue
		if _away(x) > SHOW:
			_spawn(x, false)
		else:
			x.near = route.closest(x.route.place(x.d), _player_d, SHOW + 60.0)
	_gather()


## Puts a rider on the player's route, if it goes where they are.
func _join(x: Npc) -> bool:
	var spot := x.route.spot_on(route, x.d, x.dir, _player_d)
	if spot.is_empty() or absf(float(spot.d) - _player_d) > WINDOW:
		return false
	var aside := x.lane * x.route.lane_scale(x.d)
	x.route = route
	x.d = spot.d
	x.prev_d = x.d
	x.dir = spot.dir
	x.lane = aside / route.lane_scale(x.d)
	x.reach = WINDOW
	x.show()
	return true


## The same while they ride on along another route: as soon as they come onto the road that
## the player's route takes.
func _rejoin(x: Npc) -> void:
	var fr := x.route.road_frame(x.d)
	var spot := (fr[0] as Vector3) + (fr[2] as Vector3) * (x.lane * x.route.lane_scale(x.d) * x.dir)
	var at := route.joins(spot, (fr[1] as Vector3) * x.dir, int(x.route.road_at(x.d).road), x.near)
	x.near = at.near
	if not at.has("d"):
		return
	x.route = route
	x.d = at.d
	x.dir = at.dir
	x.lane = float(at.lane) * x.dir / route.lane_scale(x.d)
	x.reach = WINDOW
	x.me.give_way = INF
	x.show()


## Metres from the player as the crow flies: the road beyond the next bend may be close by.
func _away(x: Npc) -> float:
	return x.route.place(x.d).distance_to(_here)


## The speed a rider's own power gives at `d`, no faster than the bends there allow.
func _pace(x: Npc, d: float) -> float:
	var g := x.route.grade(d) * x.dir
	var v := x.physics.steady_speed(_effort(x, g), g)
	return minf(v, x.route.corner_speed(d, v, x.dir))


func _spawn(x: Npc, initial: bool) -> void:
	x.route = route
	x.me.give_way = INF
	x.dir = 1.0 if _rng.randf() < 0.6 else -1.0
	x.bike_type = RidePhysics.BIKE_HARDTAIL if ((route.is_mtb() and _rng.randf() < 0.85) or (not route.is_mtb() and _rng.randf() < 0.12)) else RidePhysics.BIKE_ROAD
	x.avatar.set_bike_type(x.bike_type)
	x.wkg = _rng.randf_range(1.8, 3.8)
	x.physics.rider_mass = _rng.randf_range(62.0, 88.0)
	x.physics.set_bike(x.bike_type, route.surface_at(_player_d))
	x.physics.cda *= _rng.randf_range(0.95, 1.12)
	x.keep = _rng.randf_range(1.5, 2.3)
	x.lane = x.keep
	x.lat = 0.0
	x.turn = 0.0
	x.swerve = 0.0
	x.phase = _rng.randf() * TAU
	x.avatar.ftp = x.wkg * x.physics.rider_mass / 0.95
	# From out of sight: the faster ones catch up from behind, the others come or are
	# caught up with ahead. On a winding road that can be further away than WINDOW.
	var from := 60.0 if initial else SHOW + 60.0
	var side := 1.0 if x.dir < 0.0 or _pace(x, _player_d) <= _player_v else -1.0
	var best := -INF
	for k in 18:
		var off := _rng.randf_range(from, WINDOW if k < 10 else 2.5 * WINDOW)
		if initial:
			side = 1.0 if _rng.randf() < 0.5 else -1.0
		var at := _player_d + off * side
		var good := INF if initial else route.place(at).distance_to(_here)
		if not is_free(at, x):
			good = -1.0
		if good > best:
			best = good
			x.d = at
			x.reach = maxf(off, WINDOW)
		if best > SHOW + 10.0:
			break
	x.prev_d = x.d
	x.physics.set_surface(route.surface_at(x.d))
	x.physics.speed = _pace(x, x.d)
	x.me.want = x.physics.speed
	x.me.out = false
	x.me.hold = 0.0
	x.show()
	x.avatar.visible = false


## Whether nobody rides within a few metres of a place on the player's route (but `me`).
func is_free(at: float, me: Npc = null) -> bool:
	return not npcs.any(func(x: Npc) -> bool: return x != me and x.route == route and absf(x.d - at) < CLEAR)


## The watts a rider puts out on a gradient.
static func _effort(x: Npc, g: float) -> float:
	var watts := x.wkg * x.physics.rider_mass
	if g < -2.0:
		return watts * clampf(1.0 + (g + 2.0) * 0.18, 0.15, 1.0)   # sit up and roll downhill
	return watts * 1.08 if g > 3.0 else watts


## Physics tick: pace, grade, bends, passing.
func step(dt: float, player_d: float, player_v: float, player_lane: float) -> void:
	_put_player(route, player_d)
	_player_v = player_v
	_see_player(player_d, player_v, player_lane)
	_t += dt
	_tick += 1
	for x in npcs:
		x.show()
	_strangers = _riders.filter(func(u: VehicleTraffic.RoadUser) -> bool: return u.route != route)
	if vehicles != null:
		_strangers.append_array(vehicles.as_users(vehicles.leaving))
	for i in npcs.size():
		var x := npcs[i]
		if x.route != route:
			if (_tick + i * 7) % 60 == 0:
				x.near = route.closest(x.route.place(x.d), _player_d, SHOW + 60.0)
			_rejoin(x)
		var g := x.route.grade(x.d) * x.dir
		x.physics.set_surface(x.route.surface_at(x.d))
		x.power = _effort(x, g) * (1.0 + 0.05 * sin(_t * 0.19 + x.phase)) * (SPURT if x.me.out else 1.0)
		x.physics.step(x.power, g, dt)
		x.physics.limit_speed(x.route.corner_speed(x.d, x.physics.speed, x.dir), dt)
		if (_tick + i) % 10 == 0:
			x.me.want = _pace(x, x.d)
		x.prev_d = x.d
		x.d += x.physics.speed * dt * x.dir
		x.show()
		# Overtake on the left when someone slower is close ahead in its line.
		var ls := x.route.lane_scale(x.d)
		var target := steer(x.me, pass_lane(ls), dt)
		var lane_rate := minf(0.8 / maxf(ls, 0.28), 2.2)
		var moved := ease_lane(x.lane, x.lat, target, lane_rate, dt)
		x.lane = moved.x
		x.me.lane = x.lane
		x.lat = moved.y
		var turn := clampf(x.lat * ls / maxf(x.physics.speed, 3.0), -0.25, 0.25)
		var was := x.turn
		x.turn = lerpf(x.turn, turn, 1.0 - exp(-dt * 8.0))
		x.swerve = clampf((x.turn - was) / maxf(dt, 0.001) / maxf(x.physics.speed, 3.0), -0.08, 0.08)
		x.physics.limit_speed(speed_behind_all(x.me), dt, 5.0)
		if (x.route != route or absf(x.d - player_d) > x.reach + 20.0) and _away(x) > SHOW + 10.0:
			_spawn(x, false)


func _see_player(d: float, v: float, lane: float) -> void:
	player.d = d
	player.speed = v
	player.lane = lane


## Whether a rider is out of line with another one right beside them, or no more than
## `past` metres behind them.
func _beside(me: VehicleTraffic.RoadUser, past := BIKE) -> bool:
	var ls := me.route.lane_scale(me.d)
	for u in _riders:
		if u == me or u.route != me.route or u.dir != me.dir or me.lane >= u.lane - 0.3 / ls:
			continue
		var gap := (u.d - me.d) * me.dir
		if gap < BIKE and gap > -past:
			return true
	return false


## The lane a rider steers for: `pass_at` to pass someone slower (or because they `must`
## get out of line), back in line, or aside on a trail.
func steer(me: VehicleTraffic.RoadUser, pass_at: float, dt: float, must := false, stay := false) -> float:
	var ls := me.route.lane_scale(me.d)
	var was_out := me.out
	stay = stay or me.turning != 0.0 and not _beside(me, PULL_IN)      # not right before turning off
	var go := (must or has_to_pass(me)) and not stay
	var room := (go or me.hold > 0.0) and room_to_pass(me.d, me.dir, me.lane, maxf(me.speed, me.want), me)
	if go and not _beside(me):
		if not room and (me.lane > pass_at + 0.2 / maxf(ls, 0.25) or ls < 0.6):
			go = false           # someone is coming or passing: wait behind, and do not dither
			me.hold = -1.0
		elif me.hold < 0.0:
			go = false
	if go:
		me.hold = 1.0
	elif me.hold > 0.0:
		me.hold = maxf(0.0, me.hold - dt)
		go = was_out and room and not stay
		if not go:
			me.hold = -1.0
	else:
		me.hold = minf(0.0, me.hold + dt)
	me.out = go
	return line_for(me, pass_at if go else me.keep)


## Whether there is someone slower to move out for, or (when out) to stay out for.
## Speeds are those they would ride with nobody in front, so that waiting behind
## someone does not make a rider look as weak.
func has_to_pass(me: VehicleTraffic.RoadUser) -> bool:
	var ls := me.route.lane_scale(me.d)
	var mine := maxf(me.speed, me.want)
	for u in _riders:
		if u == me or u.route != me.route or u.dir != me.dir or u.mate == me or u == me.mate:
			continue
		var gap := (u.d - me.d) * me.dir
		if gap > 60.0 or gap < -PULL_IN:
			continue
		if absf(gap) < BIKE and me.lane < u.lane - 0.3 / ls:
			return true          # still beside them
		if u.turning != 0.0:
			continue
		var faster := mine - maxf(u.speed, u.want)
		var least := 0.05
		if not me.out:
			# A wheel held on purpose is not passed.
			least = minf(FASTER_WHEEL if me == player and u in others else FASTER, FASTER_PART * maxf(u.speed, 1.0))
			if me == player and _on_wheel > WHEEL_TIME:
				least = minf(least, FASTER_STILL)
		if faster < least or not _in_lane_of(u, me.keep, ls):
			continue
		# Looked for further out the faster one closes, so that the move starts in time;
		# out already, they stay there until well past.
		var past := (PULL_IN if ls > 0.6 else PULL_IN_TRAIL) if me.out else 1.0
		if gap > -past and gap < maxf(9.0, faster * 4.0):
			return true
	return false


## Whether someone rides where a rider who keeps to `keep` wants to ride: on a trail
## that is everyone who is not passing.
static func _in_lane_of(u: VehicleTraffic.RoadUser, keep: float, ls: float) -> bool:
	return in_line(u.lane, keep, ls, 1.0) if ls > 0.6 else u.lane * ls > PASSES


## The lane to steer for instead of `lane`: on a trail everyone makes room for those who
## come and those who pass.
func line_for(me: VehicleTraffic.RoadUser, lane: float) -> float:
	var ls := me.route.lane_scale(me.d)
	if ls > 0.6:
		return lane
	var m := lane * ls
	for u in _riders:
		if u == me or u.route != me.route:
			continue
		var gap := (u.d - me.d) * me.dir
		if gap < -PULL_IN or gap > 80.0:
			continue
		var passes := u.lane * u.route.lane_scale(u.d) < PASSES
		if u.dir != me.dir:
			if gap > -BIKE and gap < 5.0 + (u.speed + me.speed) * 3.0:
				m = maxf(m, ROOM_OUT if me.out else (ROOM_FOR_TWO if passes else ROOM))
		elif passes and gap < BIKE and not me.out:
			m = maxf(m, ROOM)
	if vehicles != null and me.route == route:
		m = maxf(m, vehicles.room_for_coming(me.d, me.dir, me.speed, ROOM_OUT if me.out else ROOM))
	return m / ls


## The lane the player steers for. `want`: the speed their power gives with nobody in
## front. `stay`: do not pass (the pace partner beside them makes the room).
func steer_player(dt: float, d: float, v: float, lane: float, want: float, stay := false) -> float:
	_see_player(d, v, lane)
	player.want = want
	_on_wheel = _on_wheel + dt if _speed_behind(player) < want - 0.1 else 0.0
	var ls := route.lane_scale(d)
	var slow_vehicle := vehicles != null and vehicles.slow_ahead(d, 1.0, lane * ls, maxf(v, want))
	var to := steer(player, pass_lane(ls, 0.6), dt, slow_vehicle, stay)
	return 2.1 if slow_vehicle and not player.out and ls > 0.6 else to


## Highest speed at which a rider does not ride into someone in front of them, or into
## somebody who turns.
func speed_behind_all(me: VehicleTraffic.RoadUser) -> float:
	var cap := _speed_behind(me)
	if me.route != route:
		if _tick % 4 == 0:
			me.give_way = _give_way(me)
		return minf(cap, me.give_way)
	if vehicles != null:
		cap = minf(cap, vehicles.speed_behind(me.d, me.dir, me.lane * route.lane_scale(me.d), me.speed))
	for turn in crossings:
		cap = minf(cap, VehicleTraffic.speed_before(_room_before(turn, me), me.speed, STOPS))
	return minf(cap, _speed_behind_strangers(me))


## Those from another road let everyone go first, but one may stand in the way.
func _speed_behind_strangers(me: VehicleTraffic.RoadUser) -> float:
	if _strangers.is_empty():
		return INF
	return VehicleTraffic.meeting_cap(route.way_from(me.d, me.dir), me.speed, me.lane * route.lane_scale(me.d), Vector2(me.half_len, me.half_w), STOPS, _strangers, 1)


## Highest speed at which somebody on another road than the player lets everyone go first
## who comes into their way: they meet at junctions.
func _give_way(me: VehicleTraffic.RoadUser) -> float:
	var all: Array[VehicleTraffic.RoadUser] = [VehicleTraffic.RoadUser.make(player.d, player.speed, player.dir, player.lane * route.lane_scale(player.d), route)]
	var through := me.on_way.is_valid()      # they let me through, unless they are there already
	for u in road_users(me):
		if u.route != me.route or u.on_way.is_valid() or through:
			all.append(u)
	if vehicles != null:
		all.append_array(vehicles.as_users(vehicles.vehicles + vehicles.leaving))
	var line := me.on_way if through else me.route.way_from(me.d, me.dir)
	var lane := 0.0 if through else me.lane * me.route.lane_scale(me.d)
	return VehicleTraffic.meeting_cap(line, me.speed, lane, Vector2(me.half_len, me.half_w), STOPS, all, 1 if through else 6)


func _room_before(turn: Rect2, u: VehicleTraffic.RoadUser) -> float:
	return VehicleTraffic.room_before(turn, u.d, u.dir, u.lane * route.lane_scale(u.d), Vector2(u.half_len, u.half_w))


## Whether `me` can turn there now: every rider who comes through can still stop for it.
func can_turn(turn: Rect2, me: VehicleTraffic.RoadUser) -> bool:
	# Those who go the same way are in it as soon as they are on that side. And from the
	# passing lane a rider swings out to the other first, towards the one being passed.
	var beside := turn
	beside.end.y = maxf(turn.end.y, me.lane * route.lane_scale(me.d) - me.half_w - 0.1)
	return not _riders.any(func(u: VehicleTraffic.RoadUser) -> bool:
		if u == me or u.route != route:
			return false
		var gap := (u.d - me.d) * me.dir
		return u.dir == me.dir and (me.out and absf(gap) < BIKE + 0.5
				or gap > 0.0 and gap < BIKE + 2.5 and u.speed < maxf(me.speed, 2.8) - 0.5) \
				or VehicleTraffic.too_late(_room_before(beside if u.dir == me.dir else turn, u), u.speed, STOPS))


func _speed_behind(me: VehicleTraffic.RoadUser) -> float:
	var ls := me.route.lane_scale(me.d)
	var cap := INF
	for u in _riders:
		if u == me or u.route != me.route or u.dir != me.dir or u.mate == me or u == me.mate:
			continue
		var gap := (u.d - me.d) * me.dir
		var follow := in_line(u.lane, me.lane, ls)
		if not follow:      # on the way out or back into line, those there count already
			follow = me.lane > u.lane and in_line(u.lane, pass_lane(ls), ls) if me.out else me.lane < u.lane and _in_lane_of(u, me.keep, ls)
		if u.turning != 0.0 and not follow:
			# Nobody goes past someone who turns, on neither side. Who is beside them already
			# and in their way drops back, but not the player: only one of two may give way.
			if absf(gap) > BIKE + 0.5:
				follow = true
			elif me != player and (u.out if u.lane < me.lane else u.turning < 0.0 and gap > -1.0):
				cap = minf(cap, maxf(u.speed - 2.0, 0.0))
		if follow:
			# Only the one being passed is left behind; someone out there too is not.
			var v := follow_speed(gap, u.speed, me.out and not in_line(u.lane, pass_lane(ls), ls))
			if u.turning != 0.0 and me.turning == 0.0 and gap > 0.3:      # they will brake
				v = minf(v, sqrt(2.0 * STOPS * maxf(gap - 2.1, 0.0) + 0.6 * u.speed * u.speed))
			# Where people online are is known roughly: no hard braking for them, and all
			# may start from the same spot.
			cap = minf(cap, maxf(v, u.speed - EASE_OFF) if u.online else v)
	return cap


## Highest speed at which the player does not ride into the rider in front, while
## there is no room to move out.
func speed_behind(player_d: float, player_lane: float) -> float:
	_see_player(player_d, player.speed, player_lane)
	return _speed_behind(player)


## Whether a rider can move out to pass another: nobody is passing them already, no
## vehicle is passing or coming, and on a trail nobody else is coming either.
func room_to_pass(d: float, dir: float, lane: float, speed: float, me: VehicleTraffic.RoadUser = null) -> bool:
	var on := me.route if me != null else route
	var ls := on.lane_scale(d)
	var out := pass_lane(ls)
	var now := me.speed if me != null else speed
	if vehicles != null and on == route and not vehicles.room_to_move_out(d, dir, lane * ls, out * ls, speed, now):
		return false
	var moving := not in_line(lane, out, ls)
	var start := moving and (me == null or not me.out)     # on the way out nobody turns back for a metre
	for u in _riders:
		if u == me or u.route != on:
			continue
		var gap := (u.d - d) * dir
		if u.dir != dir:
			if ls <= 0.6 and _meets(gap, u.speed + speed, start):
				return false
		elif moving and gap < BIKE and gap > -BIKE - maxf(u.speed - now, 0.0) * 2.0 and (in_line(u.lane, out, ls) or (start and u.out)):
			return false
	if ls > 0.6 or not moving:
		return true      # walkers step aside for those who are out already
	for u in walkers:
		if u.route == on and _meets((u.d - d) * dir, u.speed * u.dir * -dir + speed, start):
			return false
	return true


## Whether someone who comes is too near to start passing, or to go on with it.
static func _meets(gap: float, closing: float, start: bool) -> bool:
	return gap > -2.0 and gap < 10.0 + closing * (5.0 if start else 3.0)


static func follow_speed(gap: float, lead_speed: float, passing := false) -> float:
	if gap < 0.3 or gap > 40.0:
		return INF
	if passing and gap > 2.0:          # pulling out with room: no need to brake yet
		return lead_speed + minf((gap - 2.0) * 3.0, sqrt(8.0 * (gap - 2.0)))
	var closing := (gap - 2.1) * 1.2
	if closing > 4.0:                  # still far: no faster than can be braked off in time
		closing = sqrt(5.0 * (gap - 2.1))
	return maxf(lead_speed + closing, 0.0)


## Everyone on a bike, the player first; their lanes are not scaled. Not all are on the
## player's route (see RoadUser.route).
func riders() -> Array[VehicleTraffic.RoadUser]:
	return _riders


## Everyone but the player, as seen by the motor traffic; without `me`.
func road_users(me: VehicleTraffic.RoadUser = null) -> Array[VehicleTraffic.RoadUser]:
	var out: Array[VehicleTraffic.RoadUser] = []
	for x in npcs:
		out.append(VehicleTraffic.RoadUser.make(x.d, x.physics.speed, x.dir, x.lane * x.route.lane_scale(x.d), x.route))
	for u in others:
		if u != me:
			out.append(VehicleTraffic.RoadUser.make(u.d, u.speed, u.dir, u.lane * u.route.lane_scale(u.d), u.route))
			out[-1].on_way = u.on_way
	out.append_array(walkers)
	return out


## Safe (min_lean, max_lean) bounds in radians for rider `me` so their leaned
## handlebars and shoulders never clip oncoming riders, walkers, passing vehicles,
## or slower cyclists being overtaken in a tight corner.
func lean_bounds(me: VehicleTraffic.RoadUser, my_half_w := 0.36, curv := 0.0) -> Vector2:
	if me == null or me.route == null:
		return Vector2(-1.0, 1.0)
	const REACH_H := 1.42
	var on := me.route
	var ls := on.lane_scale(me.d)
	var my_x := me.lane * ls
	var min_lean := -1.0
	var max_lean := 1.0
	for u in _riders:
		if u == me or u.route != on:
			continue
		var gap := (u.d - me.d) * me.dir
		var same_dir := u.dir == me.dir
		var closing := maxf(me.speed - u.speed * (u.dir * me.dir), 0.0)
		var u_x := u.lane * on.lane_scale(u.d) * (u.dir * me.dir)
		var dx := u_x - my_x
		if absf(dx) > 2.8:
			continue
		if same_dir and absf(dx) < 0.35:
			continue      # riding single file in the same line: lean together
		var back := -(BIKE + 1.8)
		var near_back := -(BIKE + 0.8)
		var near_ahead := (BIKE + 2.5 if same_dir else BIKE + 3.5) + closing * 0.45
		var far_ahead := near_ahead + 3.0 + closing * 0.45
		if gap < back or gap > far_ahead:
			continue
		var prox := smoothstep(back, near_back, gap) * (1.0 - smoothstep(near_ahead, far_ahead, gap))
		if prox <= 0.001:
			continue
		var avail := 0.0
		if not same_dir:
			# Both oncoming riders may lean into the gap between them: split clearance evenly.
			avail = maxf(absf(dx) * 0.5 - my_half_w - 0.12, 0.0)
		else:
			var u_lean := RiderAvatar.corner_lean_target(u.speed, curv, ls < 0.6)
			var u_reach := REACH_H * sin(absf(u_lean)) if u_lean * dx > 0.0 else 0.0
			avail = maxf(absf(dx) - (my_half_w + 0.36 + 0.14), 0.0) + u_reach
		var cap := lerpf(1.0, asin(clampf(avail / REACH_H, 0.0, 1.0)), prox)
		if dx >= 0.0:
			max_lean = minf(max_lean, cap)
		else:
			min_lean = maxf(min_lean, -cap)
	for u in walkers:
		if u.route != on:
			continue
		var gap := (u.d - me.d) * me.dir
		var closing := maxf(me.speed - u.speed * (u.dir * me.dir), 0.0)
		var back := -(u.half_len + 2.0)
		var near_back := -(u.half_len + 0.9)
		var near_ahead := u.half_len + 3.0 + closing * 0.45
		var far_ahead := near_ahead + 3.0 + closing * 0.45
		if gap < back or gap > far_ahead:
			continue
		var dx := u.lane * (u.dir * me.dir) - my_x
		if absf(dx) > 2.6:
			continue
		var prox := smoothstep(back, near_back, gap) * (1.0 - smoothstep(near_ahead, far_ahead, gap))
		if prox <= 0.001:
			continue
		var avail := maxf(absf(dx) - (my_half_w + u.half_w + 0.14), 0.0)
		var cap := lerpf(1.0, asin(clampf(avail / REACH_H, 0.0, 1.0)), prox)
		if dx >= 0.0:
			max_lean = minf(max_lean, cap)
		else:
			min_lean = maxf(min_lean, -cap)
	if vehicles != null and on == route:
		for v in vehicles.vehicles:
			if v.road >= 0 or (v.route != null and v.route != on):
				continue
			var sp: Dictionary = VehicleTraffic.SPECS[v.kind]
			var v_len := float(sp.half_len)
			var v_w := float(sp.half_w)
			var gap := (v.d - me.d) * me.dir
			var closing := maxf(absf(me.speed - v.speed * (v.dir * me.dir)), 0.0)
			var back := -(v_len + 2.2)
			var near_back := -(v_len + 1.0)
			var near_ahead := v_len + 3.5 + closing * 0.4
			var far_ahead := near_ahead + 4.0 + closing * 0.4
			if gap < back or gap > far_ahead:
				continue
			var dx := v.lane * (v.dir * me.dir) - my_x
			if absf(dx) > v_w + 2.2:
				continue
			var prox := smoothstep(back, near_back, gap) * (1.0 - smoothstep(near_ahead, far_ahead, gap))
			if prox <= 0.001:
				continue
			var avail := maxf(absf(dx) - (my_half_w + v_w + 0.16), 0.0)
			var cap := lerpf(1.0, asin(clampf(avail / REACH_H, 0.0, 1.0)), prox)
			if dx >= 0.0:
				max_lean = minf(max_lean, cap)
			else:
				min_lean = maxf(min_lean, -cap)
	return Vector2(min_lean, max_lean)


## Frame update: place, show near ones, animate (less often further away).
func place(delta: float, frac: float, night := false) -> void:
	_frame += 1
	var beam_candidates: Array = []
	for x in npcs:
		var s := lerpf(x.prev_d, x.d, frac)
		var far := x.route.place(s).distance_to(_here)
		x.avatar.visible = far < SHOW
		if not x.avatar.visible:
			x.avatar.set_lights(BikeModel.LIGHTS_OFF)
			continue
		if not night:
			x.avatar.set_lights(BikeModel.LIGHTS_OFF)
		elif far < LIGHT_BEAM_RANGE:
			beam_candidates.append([far, x])
		else:
			x.avatar.set_lights(BikeModel.LIGHTS_EMISSIVE)
		var ls := x.route.lane_scale(s)
		var wb_r := x.avatar.bike.wheelbase_rear() if x.avatar.bike else 0.408
		var wb_f := x.avatar.bike.wheelbase_front() if x.avatar.bike else 0.581
		var rear := _point(x.route, s - wb_r * x.dir, x.lane * ls * x.dir)
		var front := _point(x.route, s + wb_f * x.dir, x.lane * ls * x.dir)
		var fwd := (front - rear).normalized()
		fwd = (fwd + fwd.cross(Vector3.UP) * x.turn).normalized()
		x.avatar.global_transform = Transform3D(Basis.looking_at(fwd, Vector3.UP), rear.lerp(front, wb_r / (wb_r + wb_f)))
		x.anim_dt += delta
		if far > ANIM_FULL and (_frame + npcs.find(x)) % 2 == 1:
			continue
		var f1 := _flat(x.route, s - 3.5 * x.dir) * x.dir
		var f2 := _flat(x.route, s + 3.5 * x.dir) * x.dir
		var npc_curv := atan2(-f1.cross(f2).y, f1.dot(f2)) / 7.0 + x.swerve
		var cad := 0.0 if x.power < 40.0 else 84.0 + 6.0 * sin(x.phase)
		var rough := 1.0 if x.route.surface_at(s) == RidePhysics.SURFACE_TRAIL else 0.0
		var half_w := 0.36 if x.bike_type == RidePhysics.BIKE_HARDTAIL else 0.30
		x.avatar.animate(x.physics.speed, cad, x.anim_dt, x.power, x.route.grade(s) * x.dir / 100.0, npc_curv, rough, 0.0, lean_bounds(x.me, half_w, npc_curv))
		x.anim_dt = 0.0
	if night and not beam_candidates.is_empty():
		beam_candidates.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
		for i in beam_candidates.size():
			var npc: Npc = beam_candidates[i][1]
			npc.avatar.set_lights(BikeModel.LIGHTS_REMOTE if i < MAX_REMOTE_BEAMS else BikeModel.LIGHTS_EMISSIVE)


## Gap (m) to the nearest moving rider going the player's way just ahead in about the
## player's line (measured in metres across both roads and trails), for drafting; INF if none.
func draft_gap(player_d: float, player_lane: float) -> float:
	if route == null:
		return INF
	var ls := route.lane_scale(player_d)
	var best := INF
	for x in npcs:
		if x.route != route or x.dir < 0.0 or x.physics.speed < 1.0:
			continue
		if absf((x.lane - player_lane) * ls) > 0.85:
			continue
		var gap := x.d - player_d
		if gap > 0.4 and gap < best:
			best = gap
	return best


static func _flat(on: Route, s: float) -> Vector3:
	var a := on.place(s - 6.0)
	var b := on.place(s + 6.0)
	return Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()


static func _point(on: Route, s: float, route_lane: float) -> Vector3:
	var right := _flat(on, s).cross(Vector3.UP)
	return on.place(s) + right * route_lane + Vector3.UP * on.surface(s, route_lane)
