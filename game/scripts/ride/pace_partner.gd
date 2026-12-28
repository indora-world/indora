# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name PacePartner
extends Node3D
## A rider holding a steady W/kg (easing off downhill, a little on the flat
## variation of a real rider). Ride on its wheel to draft.

const TURN_SPEED := 3.5          # m/s, for a U-turn
const TURN_TIME := 2.4           # s from the old line to the new one
const TURN_FAR := 20.0           # metres: too far away to ride over in that time
const TURN_ROOM := 5.0           # metres of the road they need for it on either side
const TURN_BRAKE := 4.0          # m/s2, before it: somebody may be on their wheel

var route: Route                 # the player's, or the one they are turning onto
var nav: RideNavigator           # takes the player's turns at a junction
var way := {}                    # where they are on such a turn, see RideNavigator.step_maneuver
var wkg := 3.0
var mass := 75.0
var physics := RidePhysics.new()
var distance := 0.0          # unwrapped ride distance, like the player's
var prev_distance := 0.0
var avatar: RiderAvatar
var lat := 0.0            # sideways speed while changing line
var lane := 1.6
var power := 0.0
var _t := 0.0
var _turn_t := TURN_TIME
var _turn_from := Transform3D()
var _turn_off := Vector3.ZERO    # from the new line to where the turn began
var _turn_v := Vector3.ZERO      # speed there, seen from the new line
var _turn_y := 0.0               # height there above what _ground says


func setup(w: float, kit: Color, start: float, bike_type := RidePhysics.BIKE_ROAD, navigator := RideNavigator.new()) -> void:
	nav = navigator
	wkg = w
	physics.rider_mass = mass
	physics.set_bike(bike_type)
	distance = start
	prev_distance = start
	avatar = RiderAvatar.new()
	avatar.bike_type = bike_type
	avatar.ftp = wkg * mass / 0.95
	add_child(avatar)
	avatar.set_kit(kit)
	if avatar.bike:
		nav.wheels = Vector2(avatar.bike.wheelbase_rear(), avatar.bike.wheelbase_front())


func step(route: Route, dt: float) -> void:
	_t += dt
	var g := route.grade(distance)
	physics.set_surface(route.surface_at(distance))
	var target := wkg * mass * (1.0 + 0.04 * sin(_t * 0.21) + 0.02 * sin(_t * 0.73))
	# Downhill they sit up and spin easy, like anyone would.
	target *= clampf(1.0 + (g + 2.0) * 0.18, 0.25, 1.0) if g < -2.0 else 1.0
	power = target
	physics.step(power, g, dt)
	if nav.is_maneuvering():
		way = nav.step_maneuver(physics.speed, dt)
		physics.limit_speed(float(way.speed_cap), dt, 4.5)
		if way.done:
			var to := nav.pop_handoff()
			turn_onto(to.route, to.d, false)
		return
	physics.limit_speed(minf(route.corner_speed(distance, physics.speed), nav.approach_speed()), dt)
	prev_distance = distance
	distance += physics.speed * dt
	nav.update_turn(route, distance, lane * route.lane_scale(distance), physics.speed, distance - prev_distance)
	way = {}


## Goes on along another route, at distance d there: rides over to it, or
## (unseen) is there at once.
func turn_onto(to: Route, d: float, ride_over := true) -> void:
	nav.reset()
	route = to
	distance = d
	prev_distance = d
	lane = 1.6
	lat = 0.0
	_turn_t = 0.0 if ride_over else TURN_TIME
	_turn_from = avatar.global_transform


## Whether they are still riding over to their new line.
func is_turning() -> bool:
	return _turn_t < TURN_TIME


## Whether they are on their way through a junction where the player turns off.
func is_on_way() -> bool:
	return nav.is_maneuvering() and not way.is_empty()


## Puts the avatar on the road at distance s, or on its way there after a turn.
## Returns the road frame like Route.place_avatar.
func place(s: float, dt: float, lane_m: float, steer: float) -> Array:
	if is_on_way():
		avatar.global_transform = Transform3D(Basis.looking_at(way.fwd, Vector3.UP), way.pos)
		return [way.pos, way.flat, way.right, way.fwd, way.curvature]
	var fr := route.place_avatar(avatar, s, lane_m, steer)
	if _turn_t >= TURN_TIME:
		return fr
	var line := avatar.global_transform
	if _turn_t == 0.0:
		_turn_off = _turn_from.origin - line.origin
		_turn_v = (line.basis.z - _turn_from.basis.z) * physics.speed
		if _turn_off.length() > TURN_FAR or _turn_off.length() < 0.3 and _turn_v.length() < 1.0:
			_turn_t = TURN_TIME
			return fr
		_turn_y = _turn_from.origin.y - _ground(_turn_from.origin, s, fr, line.origin.y)
	_turn_t += dt
	var at := line.origin + _turn_offset(_turn_t)
	var to := line.origin + _turn_offset(_turn_t + 0.1) - line.basis.z * physics.speed * 0.1
	var y_off := _turn_y * (1.0 - smoothstep(0.0, 0.7, _turn_t / TURN_TIME))
	at.y = _ground(at, s, fr, line.origin.y) + y_off
	to.y = _ground(to, s, fr, line.origin.y) + y_off
	var dir := (to - at).normalized() if to.distance_to(at) > 0.02 else -_turn_from.basis.z
	dir = dir.slerp(-line.basis.z, smoothstep(0.6, 0.95, _turn_t / TURN_TIME)) if dir.dot(line.basis.z) < 0.9 else dir
	# Never more than a bike can turn on the spot.
	var was := -_turn_from.basis.z
	var most := 4.0 * dt
	if was.angle_to(dir) > most:
		dir = was.rotated(Vector3.UP, signf(was.cross(dir).y) * most)
	_turn_from.basis = Basis.looking_at(dir, Vector3.UP)
	avatar.global_transform = Transform3D(_turn_from.basis, at)
	return fr


func _turn_offset(t: float) -> Vector3:
	var u := minf(t / TURN_TIME, 1.0)
	return _turn_off * (1.0 + u * u * (2.0 * u - 3.0)) + _turn_v * (TURN_TIME * u * (1.0 - u) * (1.0 - u))


## Height of the road near distance s, or of the meadow beside it.
func _ground(p: Vector3, s: float, fr: Array, line_y: float) -> float:
	var off := p - (fr[0] as Vector3)
	var across := off.dot(fr[2])
	var off_road := smoothstep(4.0, 6.0, absf(across))
	var road_y := route.road_point(s + off.dot(fr[1]), across).y if off_road < 1.0 else line_y
	return lerpf(road_y, route.world.height_at(p.x, p.z), off_road)


## Drag factor for a rider `gap` metres behind (0.6..8 m), 1 = no shelter.
static func draft_factor(gap: float) -> float:
	if gap < 0.4 or gap > 8.0:
		return 1.0
	return lerpf(0.67, 1.0, smoothstep(2.0, 8.0, gap))
