# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name BoatRide
extends Node3D
## The player on the water: their boat and crew figure, how it steers round what
## floats ahead, the splash of the blade and the fade from the end of a river run
## back to its source. Main keeps riding the route with the (hidden) rider, so
## cameras, records and the world see a boat where they saw a bike.

var avatar: BoatAvatar
var lane := 0.0              # metres right of the course
var rate := 0.0              # strokes a minute

var _lane_v := 0.0
var _turn := 0.0
var _splash: AudioStreamPlayer
var _catch := 0
var _prev_phase := 0.0
var _cover: ColorRect
var _lap := 0


func setup(kind: String, person: String, jacket: Color) -> void:
	avatar = BoatAvatar.make(RidePhysics.valid_boat(kind), null, true)
	add_child(avatar)
	avatar.set_rider(person, jacket)
	_splash = AudioStreamPlayer.new()
	_splash.stream = Synth.get_stream("paddle")
	_splash.bus = "Ride"
	_splash.volume_db = -7.0
	add_child(_splash)
	var layer := CanvasLayer.new()
	layer.layer = -1          # over the world, under the HUD
	add_child(layer)
	_cover = ColorRect.new()
	_cover.color = Color(0, 0, 0, 0)
	_cover.set_anchors_preset(Control.PRESET_FULL_RECT)
	_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_cover)


## Strokes a minute: the rowing machine's own, else read off the cadence.
static func stroke_rate(trainer: TrainerService) -> float:
	if trainer.stroke_rate > 0.0:
		return trainer.stroke_rate
	if trainer.power < 5.0:
		return 0.0
	return clampf(trainer.pedal_cadence * 0.45, 18.0, 46.0)


## The sideways place for this frame and how far the bow points into the move:
## [lane, turn]. `ahead` is the way the course runs.
func steer(dt: float, route: WaterRoute, s: float, speed: float, ahead: Vector3, water: WaterWorld) -> Array:
	var river := not route.is_loop and route.lap_pos(s) < route.river_end
	var most := (route.world.river.half - 1.8) if river else 9.0
	var shift := water.give_way(avatar.global_position, ahead, avatar) if water else 0.0
	var want := clampf(lane + shift, -most, most) if shift != 0.0 else 0.0
	var moved := Traffic.ease_lane(lane, _lane_v, want, 1.5, dt)
	lane = moved.x
	_lane_v = moved.y
	if dt > 0.0:
		_turn = lerpf(_turn, clampf(_lane_v / maxf(speed, 2.0), -0.3, 0.3), 1.0 - exp(-dt * 5.0))
	return [lane, _turn]


## Puts the boat where the ride is and lets the crew paddle.
func follow(at: Transform3D, dt: float, trainer: TrainerService, wild: float, night: bool, current := 0.0) -> void:
	avatar.global_transform = at
	avatar.current = current
	rate = stroke_rate(trainer)
	avatar.animate(dt, rate, wild, night)
	# Two blades to a kayak's cycle, one to a canoe's or a scull's.
	var half := PI if avatar.kind == BoatAvatar.KAYAK else TAU
	var now := int(avatar.phase / half)
	var wrapped := avatar.phase < _prev_phase
	_prev_phase = avatar.phase
	if (now != _catch or wrapped) and rate > 0.5 and dt > 0.0:
		_splash.pitch_scale = randf_range(0.9, 1.12)
		_splash.play()
	_catch = now


## Darkens the picture round the jump from the finish back to the source. True
## in the frame of the jump.
func fade(route: WaterRoute, s: float, start: float) -> bool:
	var a := 0.0
	var lap := route.lap_index(s)
	var jumped := lap != _lap
	_lap = lap
	if not route.is_loop:
		var at := route.lap_pos(s)
		a = smoothstep(route.length - 16.0, route.length - 2.0, at)
		if s - start > 40.0:
			a = maxf(a, 1.0 - smoothstep(0.0, 14.0, at))
	_cover.color.a = a
	return jumped and not route.is_loop


func head_position() -> Vector3:
	return avatar.head_position()
