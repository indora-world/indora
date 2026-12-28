# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideNavigator
extends RefCounted
## Dynamic in-ride navigation: builds the road junction graph, detects upcoming
## directional choices a few seconds ahead, and rides the way from one route to
## the next for alternate branch turns and 180-degree U-turns (with high-speed
## rear-tyre slip). That way stays on the roads, both tyres on their surface. Disabled on boats and forbids U-turns on singletrack MTB trails.

enum Mode { NONE, BRANCH, UTURN }

const LOOKAHEAD_MIN := 42.0       # minimum metres before a junction to show arrows
const LOOKAHEAD_MAX := 92.0       # maximum metres before a junction to show arrows
const LOOKAHEAD_TIME := 5.0       # seconds ahead of a junction to show arrows
const COMMIT_DIST := 15.0         # metres before junction centre where an alternate turn commits
const JUNCTION_MERGE := 10.0      # metres within which join endpoints share one junction node
const COOLDOWN_DIST := 28.0       # metres after a junction before re-detecting the same node
const BRANCH_IN := 18.0           # metres into the branch where its route takes over
const CORNER_TRAIL := 8.0         # metres each side of a junction rounded onto or off a singletrack (else Route.CORNER)
const WAY_STEP := 0.4             # metres between the points of a turn
const WAY_PAD := 3                # points of the way behind its start and past its end, for the wheels
const VERGE := 3.3                # metres from the centre a U-turn may use of the road
const SWING := 2.5                # metres ridden per metre moved sideways before and after a U-turn
const BRANCH_ERR := 3.0           # a route rides a branch if it comes this close (metres along the road)
const KEEP_CLEAR := 4.0           # seconds before a turn to the left from which nobody comes into it
const TOO_LATE := 4.0             # metres before a junction from which nobody can turn off any more
const OTHER_SIDE := Vector2(-3.6, 0.2)   # what it crosses, metres right of the route's line

## Localization key for each road id shown on the HUD turn prompt.
const ROAD_NAMES := {
	"lake": "ROAD_LAKE",
	"shore": "ROAD_SHORE",
	"climb": "SEG_SUMMIT",
	"summit_east": "SEG_SUMMIT_EAST",
	"rim": "SEG_RIM",
	"pass": "SEG_PASS",
	"pass_west": "SEG_PASS_WEST",
	"balcony": "SEG_BALCONY",
	"forest_trail": "SEG_FOREST_TRAIL",
	"ridge_trail": "SEG_RIDGE_TRAIL",
	"realm": "ROAD_REALM",
	"glade": "ROAD_GLADE",
	"moon": "SEG_MOON",
	"castle": "SEG_CASTLE",
	"castle_east": "SEG_CASTLE_EAST",
	"star": "SEG_STAR",
	"star_east": "SEG_STAR_EAST",
	"whisper_trail": "SEG_WHISPER_TRAIL",
	"crag_trail": "SEG_CRAG_TRAIL",
	"ring": "ROAD_RING",
	"coast": "ROAD_COAST",
	"harbour": "ROAD_HARBOUR",
	"crater": "SEG_CRATER",
	"crater_west": "SEG_CRATER_WEST",
	"highland": "SEG_HIGHLAND",
	"highland_east": "SEG_HIGHLAND_EAST",
	"lava_trail": "SEG_LAVA_TRAIL",
	"cinder_trail": "SEG_CINDER_TRAIL",
	"meadow_west": "SIGN_NORTH_MEADOW",
	"meadow": "SIGN_NORTH_MEADOW",
	"woods_lane": "SIGN_WOODS_LANE",
	"south_lane": "SIGN_SOUTH_LANE",
	"west_lane": "SIGN_WEST_LANE",
	"east_meadow": "SIGN_EAST_MEADOW",
	"north_meadow": "SIGN_NORTH_MEADOW",
	"moor": "SIGN_MOOR",
	"lagoon": "SIGN_LAGOON",
	"slope": "SIGN_SLOPE",
	"moss": "SIGN_MOSS",
	"dunes": "SIGN_DUNES",
	"headland": "SIGN_HEADLAND",
	"beach": "SIGN_BEACH",
	"plain": "SIGN_PLAIN",
}


class Branch extends RefCounted:
	var road := 0
	var s := 0.0
	var sign := 1.0
	var dir := Vector3.FORWARD    # flat unit outgoing direction
	var is_trail := false
	var name_key := ""
	var turn_kind := "straight"   # "left", "straight", "right"
	var angle := 0.0              # from straight on, positive to the left
	var match_info := {}          # {route, index, d}
	var matched := false          # match_info has been looked up


class Junction extends RefCounted:
	var id := 0
	var pos := Vector3.ZERO
	var branches: Array[Branch] = []


var world: WorldGen
var routes: Array[Route] = []
var junctions: Array[Junction] = []

var mode := Mode.NONE
## Active upcoming junction prompt (empty when none in lookahead window).
var active_junction: Junction = null
var active_options: Array[Branch] = []   # index 0 is always the default route path
var selected_idx := 0
var dist_to_junction := INF
var prompt_alpha := 0.0
var uturn_due := 0.0                     # seconds a U-turn still waits for others to go past

var _active_j_id := -1
var _last_passed_j_id := -1
var _cooldown_d := 0.0
var _turn_speed := INF           # fastest speed to begin the chosen turn with ...
var _turn_key := Vector3i.ZERO   # ... and which turn that is

## Rear and front axle of the player's bike, metres behind and ahead of its origin.
var wheels := Vector2(0.408, 0.581)

# The way of the active turn (BRANCH or UTURN).
var _pts := PackedVector3Array()
var _cum := PackedFloat32Array()
var _cap := PackedFloat32Array()   # fastest speed at each point that still makes the bend ahead
var _start_u := 0.0
var _end_u := 0.0
var _near := {}                    # the roads around it, see WorldGen.road_under()
var _progress := 0.0
var _entry_speed := 0.0
var _arc := Vector2.ZERO           # where a U-turn needs the other side, metres from its start
var _cross := Vector2.ZERO         # where the chosen turn does, metres from the junction ...
var _crossed := 0.0                # ... and how far into that turn the rider is across
var _target := {}                # {route, index, d}
var _handoff := {}               # populated on completion, consumed by main.gd
var _cur_pos := Vector3.ZERO
var _cur_fwd := Vector3.FORWARD
var _cur_flat := Vector3.FORWARD
var _cur_curv := 0.0
var _cur_slip := 0.0
var _cur_speed_cap := INF


## Builds the junction graph from `w.roads` and `all_routes`.
func build(w: WorldGen, all_routes: Array[Route]) -> void:
	world = w
	routes = all_routes
	junctions.clear()
	reset()
	if world == null or world.roads.is_empty():
		return
	for ri in world.roads.size():
		var rd := world.roads[ri]
		for j: Dictionary in rd.joins:
			var parent_idx := int(j.road)
			if parent_idx < 0 or parent_idx >= world.roads.size():
				continue
			var parent := world.roads[parent_idx]
			var parent_s := parent.wrap_s(float(j.s))
			var jpos := parent.sample(parent_s)
			var node := _find_or_add_junction(jpos)
			# Parent road outgoing branches (+1 and -1 from parent_s).
			if parent.closed or parent_s < parent.length - 20.0:
				_add_branch(node, parent_idx, parent_s, 1.0)
			if parent.closed or parent_s > 20.0:
				_add_branch(node, parent_idx, parent_s, -1.0)
			# Child road outgoing branch from the joined end.
			var end_idx := int(j.end)
			var child_s := 0.0 if end_idx == 0 else rd.length
			var child_sign := 1.0 if end_idx == 0 else -1.0
			_add_branch(node, ri, child_s, child_sign)


## For somebody else on the same roads, who takes the turns of this rider: take_turn_of().
func for_another() -> RideNavigator:
	var other := RideNavigator.new()
	other.world = world
	other.routes = routes
	other.junctions = junctions
	return other


func reset() -> void:
	mode = Mode.NONE
	active_junction = null
	active_options.clear()
	selected_idx = 0
	dist_to_junction = INF
	prompt_alpha = 0.0
	uturn_due = 0.0
	_active_j_id = -1
	_last_passed_j_id = -1
	_cooldown_d = 0.0
	_handoff = {}
	_cur_slip = 0.0
	_cur_curv = 0.0
	_cur_speed_cap = INF


func is_maneuvering() -> bool:
	return mode != Mode.NONE


func has_choice() -> bool:
	return mode == Mode.NONE and active_junction != null and active_options.size() >= 2


## Returns and clears a completed route handoff `{route, index, d, lane}`, or `{}`.
func pop_handoff() -> Dictionary:
	var out := _handoff
	_handoff = {}
	return out


## The route the rider is turning onto and where they are on it, counted back
## from the end of the turn: `{route, d}`.
func turn_target() -> Dictionary:
	return {route = _target.route, d = float(_target.d) - (turn_length() - _progress)}


## Metres from the beginning of a turn to its end, also of the last one.
func turn_length() -> float:
	return _end_u - _start_u


## The way through a turn like Route.way_from(): metres ahead -> [place, right].
func way_ahead(ahead: float) -> Array:
	var u := _start_u + _progress + ahead
	if u < _end_u:
		return [_sample_way(u), _heading(u).cross(Vector3.UP)]
	var fr := (_target.route as Route).road_frame(float(_target.d) + u - _end_u)
	return [(fr[0] as Vector3) + (fr[2] as Vector3) * 1.6, fr[2]]


## Metres ridden since a turn at a junction began.
func ridden() -> float:
	return _progress if mode == Mode.BRANCH else 0.0


## The route that the turn chosen at a junction leads to, null for straight on.
func turn_route() -> Route:
	if mode == Mode.BRANCH:
		return _target.route
	return active_options[selected_idx].match_info.get("route") if has_choice() and selected_idx > 0 else null


## Takes the same turn at the junction ahead as `other`, or none. `ahead`: metres in front of them.
func take_turn_of(other: RideNavigator, ahead: float) -> void:
	active_junction = other.active_junction
	active_options.assign(other.active_options)
	selected_idx = other.selected_idx
	dist_to_junction = other.dist_to_junction - ahead
	_active_j_id = other._active_j_id
	_turn_speed = other._turn_speed
	_cross = other._cross
	if dist_to_junction < TOO_LATE:
		reset()


## Per physics tick for somebody who has such a turn ahead: `moved` metres on, and into it.
func update_turn(route: Route, distance: float, lane_m: float, speed: float, moved: float) -> void:
	if mode != Mode.NONE or active_junction == null:
		return
	dist_to_junction -= moved
	if selected_idx > 0 and dist_to_junction <= COMMIT_DIST:
		_start_branch(route, distance, lane_m, speed, active_options[selected_idx])
	if mode == Mode.NONE and dist_to_junction < TOO_LATE:
		reset()


## True if a U-turn is allowed at the rider's current position (paved road only;
## never on singletrack MTB or on a boat).
func can_uturn(route: Route, distance: float) -> bool:
	if mode != Mode.NONE or route == null or route.is_water():
		return false
	return route.surface_at(distance) != RidePhysics.SURFACE_TRAIL


## The part of the road the rider needs to turn across the other side, now or in a moment:
## metres along the route and right of its line. Empty if they stay on their own side.
func crossing(distance: float, speed: float) -> Rect2:
	var part := Vector2.ZERO
	if mode == Mode.UTURN:
		part = _arc
	elif uturn_due > 0.0:
		part = Vector2(-1.0, _run_in(speed) + 3.4)
	elif _cross.y > _cross.x and (_progress < _crossed if mode == Mode.BRANCH else _turns_soon(speed)):
		part = _cross + Vector2.ONE * dist_to_junction
	return Rect2(distance + part.x, OTHER_SIDE.x, part.y - part.x, OTHER_SIDE.y - OTHER_SIDE.x)


## The side the rider turns to now or in a moment: 1 to the right, -1 to the left, else 0.
func turns_to(speed: float) -> float:
	if mode == Mode.UTURN or uturn_due > 0.0:
		return -1.0
	return -signf(active_options[selected_idx].angle) if mode == Mode.BRANCH or _turns_soon(speed) else 0.0


## Whether the turn chosen at the junction ahead is only moments away. Nobody waits for a
## rider who takes a rest before it.
func _turns_soon(speed: float) -> bool:
	return selected_idx > 0 and speed > 1.0 and dist_to_junction < maxf(speed * KEEP_CLEAR, 25.0)


## Finds out where the way that has just been laid crosses the other side of the route's
## road. It begins at `d`, `ahead` metres before the junction.
func _find_crossing(route: Route, d: float, ahead: float) -> void:
	_cross = Vector2(INF, -INF)
	_crossed = 0.0
	var at := Vector2(d, 0.0)
	for i in range(WAY_PAD, _pts.size(), 2):
		at = route.beside(_pts[i], at.x)
		if at.y < OTHER_SIDE.x - 0.5:
			break
		if at.y < OTHER_SIDE.y:
			_cross = Vector2(minf(_cross.x, at.x), maxf(_cross.y, at.x))
			_crossed = _cum[i] - _start_u + 1.0
	_cross += Vector2(-1.0, 1.0) - Vector2.ONE * (d + ahead)


## Metres straight on before the half circle, so that fast U-turns feel natural.
static func _run_in(speed: float) -> float:
	return clampf(speed * 0.45, 2.2, 6.0)


## The options as the rider sees them, from left to right: indices into `active_options`.
func options_by_side() -> Array[int]:
	var order: Array[int] = []
	order.assign(range(active_options.size()))
	order.sort_custom(func(a: int, b: int) -> bool: return active_options[a].angle > active_options[b].angle)
	return order


## Moves on to the next direction at an upcoming junction: 1 to the right, -1 to the left.
## Returns true if the selection changed.
func switch_direction(step := 1) -> bool:
	if not has_choice():
		return false
	var order := options_by_side()
	return choose(order[posmod(order.find(selected_idx) + step, order.size())])


## Selects one of `active_options`, until the turn has begun.
## Returns true if the selection changed.
func choose(option: int) -> bool:
	if not has_choice() or dist_to_junction <= COMMIT_DIST * 0.7:
		return false
	if option == selected_idx or option < 0 or option >= active_options.size():
		return false
	selected_idx = option
	return true


## Starts a smooth 180-degree U-turn on a paved road.
func start_uturn(route: Route, distance: float, lane_m: float, speed: float) -> bool:
	uturn_due = 0.0
	if not can_uturn(route, distance):
		return false
	var cur := route.road_at(distance)
	if cur.is_empty():
		return false
	var prefer := Route.reverse_id(route.id)
	var target := Route.find_matching_route(routes, int(cur.road), float(cur.s), -float(cur.sign), prefer)
	if target.is_empty():
		return false
	var target_route: Route = target.route
	var back_m := 1.6 * target_route.lane_scale(float(target.d))

	# A half circle to the left, in metres ahead and right of the route's line, between the
	# lane ridden and the one back; from the passing lane the rider swings out first.
	var radius := clampf((lane_m + back_m) * 0.5, 1.6, 2.4)
	var arc_m := clampf((lane_m - back_m) * 0.5 + radius, 2.0 * radius - VERGE, VERGE)
	# Some metres straight on before it, but not into a singletrack.
	var run_in := maxf(_run_in(speed), absf(arc_m - lane_m) * SWING + 0.5)
	while run_in > 0.5 and route.surface_at(distance + run_in + radius) == RidePhysics.SURFACE_TRAIL:
		run_in = maxf(run_in - 0.5, 0.5)
	arc_m = clampf(arc_m, lane_m - (run_in - 0.5) / SWING, lane_m + (run_in - 0.5) / SWING)
	var roll_out := maxf(run_in, absf(arc_m - 2.0 * radius + back_m) * SWING)
	var back_x := run_in - roll_out      # where it ends: here, or a little further back
	var target_d := _nearest_d(target_route, float(target.d), back_m, route.road_point(distance + back_x, -back_m))
	target.d = target_d
	back_m = 1.6 * target_route.lane_scale(target_d)

	var way := PackedVector3Array()
	var n := maxi(2, ceili(run_in / WAY_STEP))
	for k in range(-WAY_PAD, n):
		var x := run_in * k / n if k >= 0 else WAY_STEP * k
		way.append(route.road_point(distance + x, lerpf(lane_m, arc_m, _ease(x / run_in))))
	n = ceili(PI * radius / WAY_STEP)
	for k in range(n + 1):
		var a := PI * k / n
		way.append(route.road_point(distance + run_in + sin(a) * radius, arc_m - radius + cos(a) * radius))
	n = maxi(2, ceili(roll_out / WAY_STEP))
	for k in range(1, n + 1 + WAY_PAD):
		var x := roll_out * k / n if k <= n else roll_out + WAY_STEP * (k - n)
		var f := _ease(x / roll_out)
		way.append(route.road_point(distance + run_in - x, lerpf(arc_m - 2.0 * radius, -back_m, f)).lerp(
				target_route.road_point(target_d + x - roll_out, back_m), f))
	_arc = Vector2(minf(back_x, 0.0) - 1.0, run_in + radius + 1.0)
	_begin_way(Mode.UTURN, way, cur, target, speed)
	active_junction = null
	active_options.clear()
	selected_idx = 0
	prompt_alpha = 0.0
	return true


## Per-physics-tick update when following a route: detects upcoming junctions,
## fades arrows, and commits alternate branch turns at COMMIT_DIST.
func update_approach(route: Route, distance: float, lane_m: float, speed: float, dt: float) -> void:
	if mode != Mode.NONE or route == null or route.is_water() or junctions.is_empty():
		active_junction = null
		active_options.clear()
		prompt_alpha = move_toward(prompt_alpha, 0.0, dt * 4.0)
		return
	if _last_passed_j_id >= 0 and absf(distance - _cooldown_d) > COOLDOWN_DIST:
		_last_passed_j_id = -1

	var look_m := clampf(speed * LOOKAHEAD_TIME, LOOKAHEAD_MIN, LOOKAHEAD_MAX)
	var found := _scan_next_junction(route, distance, look_m)
	if found.is_empty():
		if active_junction != null:
			_last_passed_j_id = active_junction.id
			_cooldown_d = distance
		active_junction = null
		active_options.clear()
		selected_idx = 0
		_active_j_id = -1
		dist_to_junction = INF
		prompt_alpha = move_toward(prompt_alpha, 0.0, dt * 4.0)
		return

	var j: Junction = found.junction
	var j_dist: float = float(found.dist)
	var opts: Array[Branch] = found.options
	if j.id != _active_j_id:
		_active_j_id = j.id
		selected_idx = 0
	else:
		selected_idx = clampi(selected_idx, 0, opts.size() - 1)
	active_junction = j
	active_options = opts
	dist_to_junction = j_dist
	prompt_alpha = move_toward(prompt_alpha, 1.0, dt * 3.5)

	# How fast the chosen turn can be ridden, worked out once.
	if selected_idx > 0:
		var b := opts[selected_idx]
		var key := Vector3i(j.id + 1, b.road, int(b.sign))
		if key != _turn_key:
			_turn_key = key
			_turn_speed = INF
			_cross = Vector2.ZERO
			var begin := maxf(j_dist - COMMIT_DIST, 0.0)
			var at := route.road_at(distance + begin)
			if not at.is_empty() and not b.match_info.is_empty():
				_lay_way(_branch_way(route, distance + begin, 1.6 * route.lane_scale(distance + begin), at, b, b.match_info, j_dist - begin), at)
				_find_crossing(route, distance + begin, j_dist - begin)
				_turn_speed = _cap[WAY_PAD]

	# Commit to alternate branch when reaching the junction transition zone.
	if selected_idx > 0 and j_dist <= COMMIT_DIST:
		_start_branch(route, distance, lane_m, speed, opts[selected_idx])


## Fastest speed (m/s) that still lets the rider brake for the turn chosen at the next
## junction; the route's own bends are up to Route.corner_speed().
func approach_speed() -> float:
	if not has_choice() or selected_idx <= 0:
		return INF
	return sqrt(_turn_speed * _turn_speed + 2.0 * Route.BRAKE_ACCEL * maxf(dist_to_junction - COMMIT_DIST, 0.0))


## Metres each side of a junction that a turn rounds.
func _corner_of(trail: bool) -> float:
	return CORNER_TRAIL if trail else Route.CORNER


## Steps the active maneuver spline (BRANCH or UTURN) by dt.
## Returns the current world-space placement dictionary:
## {pos, fwd, flat, right, curvature, rear_slip, speed_cap, done}.
func step_maneuver(speed: float, dt: float) -> Dictionary:
	if mode == Mode.NONE or _pts.size() < 2:
		return {done = true}
	var span := maxf(_end_u - _start_u, 0.01)
	var frac := clampf(_progress / span, 0.0, 1.0)
	# Speed cap: smooth braking into a U-turn or tight branch turn.
	if mode == Mode.UTURN:
		var apex_k := sin(frac * PI)
		_cur_speed_cap = lerpf(maxf(_entry_speed, 6.0), 4.6, smoothstep(0.0, 0.45, apex_k))
	else:
		_cur_speed_cap = _cap[_segment(_start_u + _progress)]

	# Minimum forward progress floor during U-turn so a coasting rider never stalls mid-turn.
	var move_v := maxf(speed, 2.8) if mode == Mode.UTURN else maxf(speed, 1.2)
	_progress += move_v * dt
	var done := _progress >= span
	var u := _start_u + clampf(_progress, 0.0, span)
	# Both tyres on the road, as Route.place_avatar() does it.
	var rear := _wheel_point(u - wheels.x)
	var front := _wheel_point(u + wheels.y)
	_cur_pos = rear.lerp(front, wheels.x / (wheels.x + wheels.y))
	_cur_fwd = (front - rear).normalized()
	_cur_flat = Vector3(_cur_fwd.x, 0.0, _cur_fwd.z).normalized()
	var right := _cur_flat.cross(Vector3.UP).normalized()

	# Curvature (+ = right turn, - = left turn).
	_cur_curv = _curvature(u)

	# High-speed rear-tyre slip/drift: kicks rear outward around the apex when going fast.
	var new_frac := clampf(_progress / span, 0.0, 1.0)
	if mode == Mode.UTURN:
		var fast_k := smoothstep(5.5, 13.5, _entry_speed)
		var pulse := sin(clampf((new_frac - 0.14) / 0.62, 0.0, 1.0) * PI)
		_cur_slip = 0.22 * fast_k * pulse
	else:
		var lat_accel := speed * speed * absf(_cur_curv)
		var slip_k := smoothstep(6.5, 13.5, speed) * smoothstep(2.6, 7.5, lat_accel)
		_cur_slip = -signf(_cur_curv) * 0.19 * slip_k

	if done:
		var target_route: Route = _target.route
		_handoff = {
			route = target_route,
			index = int(_target.index),
			d = float(_target.d),
			lane = 1.6,
		}
		_last_passed_j_id = _active_j_id
		_cooldown_d = float(_target.d)
		mode = Mode.NONE
		active_junction = null
		active_options.clear()
		selected_idx = 0
		_active_j_id = -1
		_cur_speed_cap = INF

	return {
		pos = _cur_pos,
		fwd = _cur_fwd,
		flat = _cur_flat,
		right = right,
		curvature = _cur_curv,
		rear_slip = _cur_slip,
		speed_cap = _cur_speed_cap,
		done = done,
	}


## Returns true if the currently selected upcoming branch is an MTB trail.
func selected_is_trail() -> bool:
	return has_choice() and selected_idx < active_options.size() and active_options[selected_idx].is_trail


## Returns the currently selected Branch, or null.
func selected_branch() -> Branch:
	if not has_choice() or selected_idx >= active_options.size():
		return null
	return active_options[selected_idx]


func _start_branch(route: Route, distance: float, lane_m: float, speed: float, branch: Branch) -> void:
	var target := branch.match_info
	if target.is_empty():
		target = Route.find_matching_route(routes, branch.road, branch.s + branch.sign * BRANCH_IN, branch.sign, "", BRANCH_ERR)
	if target.is_empty():
		return
	var cur := route.road_at(distance)
	if cur.is_empty():
		return
	_begin_way(Mode.BRANCH, _branch_way(route, distance, lane_m, cur, branch, target, dist_to_junction), cur, target, speed)
	_find_crossing(route, distance, dist_to_junction)
	prompt_alpha = 0.0


## The way from `lane_m` on `route` into a branch. `cur`: the road it begins on
## (Route.road_at), `target`: where it ends, `ahead_m`: metres to the junction.
func _branch_way(route: Route, distance: float, lane_m: float, cur: Dictionary, branch: Branch, target: Dictionary, ahead_m: float) -> PackedVector3Array:
	var target_route: Route = target.route
	var target_d := float(target.d)
	var target_m := 1.6 * target_route.lane_scale(target_d)
	var from := int(cur.road)
	var s0 := float(cur.s)
	var dir := float(cur.sign)
	var rd := world.roads[from]
	var to := world.roads[branch.road]

	# The centre line: on along the road, round the junction, down the branch.
	var line := PackedVector3Array()
	var straight := (branch.s - s0) * dir
	if rd.closed:
		straight = wrapf(straight, -0.5 * rd.length, 0.5 * rd.length)
	var turn_x := 0.0      # metres to the junction
	if branch.road == from and branch.sign * dir > 0.0 and straight > -BRANCH_IN * 0.5 and straight < COMMIT_DIST * 2.0:
		# The route turns off here and the rider goes straight on.
		turn_x = maxf(straight, 0.0)
		var n := ceili((straight + BRANCH_IN) / WAY_STEP)
		for k in range(-WAY_PAD, n + 1 + WAY_PAD):
			line.append(_beside(from, s0 + (straight + BRANCH_IN) * k / n * dir, dir, 0.0))
	else:
		var p_to := to.sample(branch.s)
		var s_off := rd.locate(p_to, s0 + ahead_m * dir).x
		var ahead := (s_off - s0) * dir
		if rd.closed:
			ahead = wrapf(ahead, -0.5 * rd.length, 0.5 * rd.length)
		turn_x = maxf(ahead, 1.0)
		var corner := _corner_of(RidePhysics.SURFACE_TRAIL in [rd.surface, to.surface])
		var c0 := minf(corner, turn_x)
		var n := ceili((turn_x - c0) / WAY_STEP)
		for k in range(-WAY_PAD, n):
			line.append(_beside(from, s0 + (WAY_STEP * k if k < 0 else (turn_x - c0) * k / n) * dir, dir, 0.0))
		# Like Route's corners: a quadratic curve with the junction as its control point
		# (two of them where the branches of one junction start a few metres apart).
		var a := _beside(from, s0 + (turn_x - c0) * dir, dir, 0.0)
		var b := _beside(branch.road, branch.s + corner * branch.sign, branch.sign, 0.0)
		var ca := a.lerp(rd.sample(s_off), 2.0 / 3.0)
		var cb := b.lerp(p_to, 2.0 / 3.0)
		n = ceili((c0 + corner) / WAY_STEP)
		for k in n:
			line.append(a.bezier_interpolate(ca, cb, b, float(k) / n))
		n = ceili((BRANCH_IN - corner) / WAY_STEP)
		for k in range(n + 1 + WAY_PAD):
			line.append(_beside(branch.road, branch.s + (corner + (BRANCH_IN - corner) * k / n) * branch.sign, branch.sign, 0.0))

	# The lane beside it. It narrows before a singletrack and widens behind one, and
	# meets the lines of the two routes at the ends.
	var x := PackedFloat32Array([0.0])
	for i in range(1, line.size()):
		x.append(x[i - 1] + Vector2(line[i].x - line[i - 1].x, line[i].z - line[i - 1].z).length())
	var x0 := x[WAY_PAD]
	for i in x.size():
		x[i] -= x0
	var end_x := x[x.size() - 1 - WAY_PAD]
	var off_trail := rd.surface == RidePhysics.SURFACE_TRAIL and to.surface != RidePhysics.SURFACE_TRAIL
	var way := PackedVector3Array()
	for i in line.size():
		var t := line[mini(i + 4, line.size() - 1)] - line[maxi(i - 4, 0)]
		var right := Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)
		var f := smoothstep(turn_x, end_x, x[i]) if off_trail else smoothstep(0.0, turn_x, x[i])
		var pt := line[i] + right * lerpf(lane_m, target_m, f)
		var k0 := 1.0 - smoothstep(0.0, 4.0, x[i])
		var k1 := smoothstep(end_x - 5.0, end_x, x[i])
		if k0 > 0.0:
			pt = pt.lerp(route.road_point(distance + x[i], lane_m), k0)
		if k1 > 0.0:
			pt = pt.lerp(target_route.road_point(target_d + x[i] - end_x, target_m), k1)
		way.append(pt)
	return way


## Starts riding along the points of `way`. `at`: the road it begins on (Route.road_at).
func _begin_way(m: Mode, way: PackedVector3Array, at: Dictionary, target: Dictionary, speed: float) -> void:
	_lay_way(way, at)
	mode = m
	uturn_due = 0.0
	_turn_key = Vector3i.ZERO      # from the next route on, the same turn is another one
	_progress = 0.0
	_entry_speed = speed
	_target = target
	_handoff = {}
	_cur_pos = _sample_way(_start_u)
	_cur_flat = _heading(_start_u)
	_cur_fwd = _cur_flat
	_cur_curv = 0.0
	_cur_slip = 0.0
	_cur_speed_cap = INF


## Puts `way` on the roads and works out how fast each point of it can be ridden.
func _lay_way(way: PackedVector3Array, at: Dictionary) -> void:
	var n := way.size()
	_near = {int(at.road): float(at.s)}
	for j in junctions:
		if Vector2(j.pos.x - way[0].x, j.pos.z - way[0].z).length() < 30.0:
			for b in j.branches:
				if not _near.has(b.road):
					_near[b.road] = b.s
	_pts = way
	_cum.resize(n)
	_cap.resize(n)
	var near := _near.duplicate()
	for i in n:
		_pts[i].y = world.road_under(way[i], near)
		_cum[i] = 0.0 if i == 0 else _cum[i - 1] + _pts[i - 1].distance_to(_pts[i])
	_start_u = _cum[WAY_PAD]
	_end_u = _cum[n - 1 - WAY_PAD]
	var v2 := INF
	for i in range(n - 1, -1, -1):
		if i < n - 1:
			v2 += 2.0 * Route.BRAKE_ACCEL * (_cum[i + 1] - _cum[i])
		v2 = minf(v2, Route.LEAN_ACCEL / maxf(absf(_curvature(_cum[i])), 0.0005))
		_cap[i] = sqrt(v2)


## The point `lane` metres right of road r's centre at s, looking along `dir`; the road
## goes on straight past its ends.
func _beside(r: int, s: float, dir: float, lane: float) -> Vector3:
	var rd := world.roads[r]
	var at := rd.wrap_s(s)
	var t := rd.sample(at + 2.0) - rd.sample(at - 2.0)
	t = Vector3(t.x, 0.0, t.z).normalized()
	var over := 0.0 if rd.closed else s - at
	return rd.sample(at, true) + t * over + t.cross(Vector3.UP) * (lane * dir)


## Like smoothstep, but it also starts and stops turning gently.
func _ease(f: float) -> float:
	f = clampf(f, 0.0, 1.0)
	return f * f * f * (f * (f * 6.0 - 15.0) + 10.0)


## The distance on `r` within a few metres of d where its lane passes closest to p.
func _nearest_d(r: Route, d: float, lane: float, p: Vector3) -> float:
	var best := d
	var best_d2 := INF
	for k in range(-40, 41):
		var x := d + k * 0.4
		var q := r.road_point(x, lane)
		var d2 := Vector2(q.x - p.x, q.z - p.z).length_squared()
		if d2 < best_d2 - 0.0001:
			best_d2 = d2
			best = x
	return fposmod(best, r.length)


## Where a wheel stands at u: on the road there.
func _wheel_point(u: float) -> Vector3:
	var p := _sample_way(u)
	p.y = world.road_under(p, _near)
	return p


## The point before u on the way.
func _segment(u: float) -> int:
	return clampi(_cum.bsearch(u, false) - 1, 0, _pts.size() - 2)


func _sample_way(u: float) -> Vector3:
	var i := _segment(u)
	return _pts[i].lerp(_pts[i + 1], clampf((u - _cum[i]) / maxf(_cum[i + 1] - _cum[i], 1e-5), 0.0, 1.0))


## Flat direction of the way at u.
func _heading(u: float) -> Vector3:
	var v := _sample_way(u + 0.5) - _sample_way(u - 0.5)
	return Vector3(v.x, 0.0, v.z).normalized()


func _curvature(u: float) -> float:
	var a := clampf(u - 1.5, 0.5, _cum[_cum.size() - 1] - 0.5)
	var b := clampf(u + 1.5, 0.5, _cum[_cum.size() - 1] - 0.5)
	return -_heading(a).cross(_heading(b)).y / maxf(b - a, 0.5)


func _scan_next_junction(route: Route, distance: float, look_m: float) -> Dictionary:
	var best_j: Junction = null
	var best_dist := INF
	var scan := 6.0
	while scan <= look_m:
		var p := route.position(distance + scan)
		for j in junctions:
			if j.id == _last_passed_j_id:
				continue
			var d2 := Vector2(p.x - j.pos.x, p.z - j.pos.z).length()
			if d2 < 14.0 and scan < best_dist:
				# Refine exact closest route distance to junction centre.
				var refined := scan
				var ref_best := d2
				for off in range(-6, 7):
					var cand := scan + float(off)
					if cand < 4.0:
						continue
					var q := route.position(distance + cand)
					var qd := Vector2(q.x - j.pos.x, q.z - j.pos.z).length()
					if qd < ref_best:
						ref_best = qd
						refined = cand
				if refined < best_dist:
					best_dist = refined
					best_j = j
		scan += 4.0
	if best_j == null:
		return {}

	var j_d := distance + best_dist
	var incoming := (route.road_frame(j_d - 14.0)[1] as Vector3).normalized()
	var after := route.road_at(j_d + 18.0)
	if after.is_empty():
		return {}

	var default_b: Branch = null
	var alts: Array[Branch] = []
	for b in best_j.branches:
		# Ignore the direction we just came from.
		if incoming.dot(b.dir) < -0.55:
			continue
		var copy := _clone_branch(b, incoming)
		if b.road == int(after.road) and b.sign * float(after.sign) > 0.0:
			default_b = copy
		else:
			if not b.matched:   # searches every route, so only once
				b.matched = true
				b.match_info = Route.find_matching_route(routes, b.road, b.s + b.sign * BRANCH_IN, b.sign, "", BRANCH_ERR)
			if not b.match_info.is_empty():
				copy.match_info = b.match_info
				alts.append(copy)
	if default_b == null or alts.is_empty():
		return {}

	# Sort alternates left -> straight -> right for consistent cycling.
	alts.sort_custom(func(a: Branch, b: Branch) -> bool:
		return incoming.cross(a.dir).y > incoming.cross(b.dir).y)
	var options: Array[Branch] = [default_b]
	options.append_array(alts)
	return {junction = best_j, dist = best_dist, options = options}


func _clone_branch(src: Branch, incoming: Vector3) -> Branch:
	var b := Branch.new()
	b.road = src.road
	b.s = src.s
	b.sign = src.sign
	b.dir = src.dir
	b.is_trail = src.is_trail
	b.name_key = src.name_key
	b.angle = incoming.signed_angle_to(b.dir, Vector3.UP)
	var cross_y := incoming.cross(b.dir).y
	if cross_y > 0.28:
		b.turn_kind = "left"
	elif cross_y < -0.28:
		b.turn_kind = "right"
	else:
		b.turn_kind = "straight"
	return b


func _find_or_add_junction(pos: Vector3) -> Junction:
	for j in junctions:
		if Vector2(j.pos.x - pos.x, j.pos.z - pos.z).length() < JUNCTION_MERGE:
			return j
	var j := Junction.new()
	j.id = junctions.size()
	j.pos = pos
	junctions.append(j)
	return j


func _add_branch(j: Junction, road_idx: int, road_s: float, road_sign: float) -> void:
	for existing in j.branches:
		if existing.road == road_idx and existing.sign * road_sign > 0.0:
			return
	var rd := world.roads[road_idx]
	var p0 := rd.sample(road_s)
	var p1 := rd.sample(rd.wrap_s(road_s + road_sign * 8.0))
	var d := Vector3(p1.x - p0.x, 0.0, p1.z - p0.z)
	if d.length_squared() < 1e-4:
		return
	var b := Branch.new()
	b.road = road_idx
	b.s = road_s
	b.sign = road_sign
	b.dir = d.normalized()
	b.is_trail = rd.surface == RidePhysics.SURFACE_TRAIL
	b.name_key = str(ROAD_NAMES.get(rd.id, "ROAD_DEFAULT"))
	j.branches.append(b)
