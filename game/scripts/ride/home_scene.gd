# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name HomeScene
extends Node3D
## What moves behind the home screen: the player and a friend riding through the
## scenery of the chosen map, two abreast, and a camera that drifts around them
## (it keeps to the left, over the road, where nothing stands in the way). It
## starts exactly where the still picture of the map was taken (Previews.of_home),
## so the picture seems to come alive.

## Where each map starts: route, share of the lap, time of day.
const STARTS := {
	"valley": {route = "lake", at = 0.325, hour = 18.9},
	"fantasy": {route = "realm", at = 0.275, hour = 19.0},
	"volcano": {route = "coast", at = 0.55, hour = 18.6},
}
## Camera moves, one after the other: degrees from straight ahead towards the left,
## metres away, metres up.
const MOVES: Array[Vector3] = [
	Vector3(42, 9.3, 1.3), Vector3(88, 8.8, 1.5), Vector3(142, 9.6, 2.0), Vector3(174, 12.2, 3.2),
	Vector3(150, 8.8, 1.3), Vector3(100, 10.5, 2.5), Vector3(28, 11.0, 1.9),
]
const MOVE_SECONDS := 16.0
const FOV := 28.0             # a long lens: a wide one stretches the riders
## Middle of the space the home screen leaves free, from the centre of the
## picture, in half picture heights (right, down).
const FRAME := Vector2(0.27, 0.30)
const LANE := 1.0
const FRIEND_LANE := 2.35

var camera: Camera3D
var map := ""
var hour := 19.0
var _rider: RiderAvatar
var _friend: RiderAvatar
var _route: Route
var _gen: WorldGen
var _d := 0.0
var _v := 8.5
var _t := 0.0
var _heading := Vector3.FORWARD
var _ground := 0.0


func _init() -> void:
	name = "HomeScene"
	camera = Camera3D.new()
	camera.fov = FOV
	camera.near = 0.1
	camera.far = 9000.0
	add_child(camera)


## Takes the player's avatar to the start of a map.
func begin(map_id: String, gen: WorldGen, routes: Array[Route], rider: RiderAvatar, start: Dictionary = STARTS[map_id]) -> void:
	map = map_id
	_gen = gen
	_rider = rider
	hour = start.hour
	_route = Route.find(routes, start.route)
	_d = float(start.at) * _route.length
	_t = 0.0
	_v = 8.5
	_heading = _route.road_frame(_d)[1]
	_ground = -INF
	if _friend == null:
		_friend = RiderAvatar.new()
		_friend.person = _other()
		_friend.bike_type = rider.bike_type
		add_child(_friend)
		_friend.set_kit(Color(0.16, 0.45, 0.62, 1.0))
	for av: RiderAvatar in [_rider, _friend]:
		av.crank_angle = 0.6 if av == _rider else 2.1
	for i in 60:            # into the riding position
		_place(1.0 / 60.0)
	_film(0.0)


func advance(delta: float) -> void:
	delta = minf(delta, 0.1)
	_t += delta
	var want := clampf(8.6 - _route.grade(_d) * 0.55, 4.2, 12.5)
	_v += (want - _v) * (1.0 - exp(-delta * 0.3))
	_d = fposmod(_d + _v * delta, _route.length)
	_place(delta)
	_film(delta)


## The one the player did not choose rides along.
func _other() -> String:
	return RiderProfile.PERSONS[0 if _rider.person != "" else 1]


func _place(delta: float) -> void:
	_friend.set_person(_other())
	_ride(_rider, _d, LANE + 0.10 * sin(_t * 0.31), 84.0, 185.0, delta)
	if _friend.bike_type != _rider.bike_type:
		_friend.set_bike_type(_rider.bike_type)
		_friend.set_kit(Color(0.16, 0.45, 0.62, 1.0))
	_ride(_friend, _d - 1.25 + 0.35 * sin(_t * 0.13), FRIEND_LANE + 0.08 * sin(_t * 0.37 + 1.0), 89.0, 160.0, delta)


func _ride(av: RiderAvatar, d: float, lane: float, cadence: float, power: float, delta: float) -> void:
	var fr := _route.place_avatar(av, d, lane * _route.lane_scale(d))
	var g := _route.grade(d)
	var easy := g < -3.0
	av.set_lights(BikeModel.LIGHTS_OFF)
	av.animate(_v, 0.0 if easy else cadence, delta, 0.0 if easy else power + maxf(g, 0.0) * 14.0, g / 100.0, fr[4], 0.0)


func _film(delta: float) -> void:
	var i := int(_t / MOVE_SECONDS)
	var k := smoothstep(0.45, 1.0, _t / MOVE_SECONDS - i)
	var m := MOVES[i % MOVES.size()].lerp(MOVES[(i + 1) % MOVES.size()], k)
	var ahead: Vector3 = (_route.road_frame(_d - 8.0)[1] + _route.road_frame(_d + 12.0)[1]).normalized()
	_heading = _heading.lerp(ahead, 1.0 - exp(-delta * 1.6)).normalized()
	var fr := _route.road_frame(_d)
	var p: Vector3 = fr[0] + (fr[2] as Vector3) * (lerpf(LANE, FRIEND_LANE, 0.3) * _route.lane_scale(_d)) + Vector3.UP * 0.95
	var yaw := deg_to_rad(m.x)
	var at := p + _heading.rotated(Vector3.UP, yaw) * m.y + Vector3.UP * (m.z - 0.95 + 0.12 * sin(_t * 0.23))
	# Over banks and cuttings, without following every bump.
	var ground := _gen.height_at(at.x, at.z) + 0.7
	_ground = ground if _ground == -INF else lerpf(_ground, ground, 1.0 - exp(-delta * 2.5))
	at.y = maxf(at.y, maxf(_ground, _gen.height_at(at.x, at.z) + 0.35))
	var half := tan(deg_to_rad(FOV * 0.5)) * at.distance_to(p)
	camera.look_at_from_position(at, p, Vector3.UP)
	camera.h_offset = -FRAME.x * half
	camera.v_offset = FRAME.y * half
