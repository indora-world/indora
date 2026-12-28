# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RiderPreview
extends SubViewportContainer
## The rider in the chosen jersey and on the chosen bike, pedalling on a slowly
## turning stand. Has its own little world, so no map is needed.

## What the camera has to see to each side and up and down, as tangents: helmet to
## tyres and wheel to wheel, over the whole turn of the stand, with a little air.
const ACROSS := 0.128
const DOWN := 0.108

const AWAY := 9.0      # metres: from close by the nearer wheel would take the most room

var _rider: RiderAvatar
var _cam: Camera3D
var _t := 0.0


func _init(min_size := Vector2(560, 560)) -> void:
	custom_minimum_size = min_size
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.size = Vector2i(custom_minimum_size)
	add_child(vp)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.05, 0.06, 0.1, 0.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.7, 0.95)
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)
	for d: Array in [[Vector3(-35, 40, 0), Color(1.0, 0.86, 0.68), 2.2], [Vector3(-15, 215, 0), Color(1.0, 0.62, 0.35), 1.6]]:
		var l := OmniLight3D.new()       # the sun of the maps is dimmed by their mountains; lamps are not
		l.position = Basis.from_euler((d[0] as Vector3) * PI / 180.0) * Vector3(0, 0, 4.2) + Vector3.UP
		l.light_color = d[1]
		l.light_energy = float(d[2]) * 2.0
		l.omni_range = 12.0
		vp.add_child(l)
	_rider = RiderAvatar.new()
	_rider.bike_type = Settings.bike_type
	vp.add_child(_rider)
	_cam = Camera3D.new()
	vp.add_child(_cam)
	_cam.make_current()
	_fit()
	resized.connect(_fit)
	_process(0.0)


## Shows the whole rider and bike, however wide or low the picture is.
func _fit() -> void:
	var wide := size.x * DOWN > size.y * ACROSS
	_cam.keep_aspect = Camera3D.KEEP_HEIGHT if wide else Camera3D.KEEP_WIDTH
	_cam.fov = rad_to_deg(2.0 * atan(DOWN if wide else ACROSS))


func show_rider(figure: int, kit: int) -> void:
	_rider.set_person(RiderProfile.PERSONS[clampi(figure, 0, RiderProfile.PERSONS.size() - 1)])
	_rider.set_look(RiderStyle.from_kit(kit))


## Shows the full customised rider of a profile (figure, physique, kit colours,
## patterns, SVG overlays and skin tone).
func show_profile(p: RiderProfile) -> void:
	_rider.set_person(RiderProfile.PERSONS[clampi(p.figure, 0, RiderProfile.PERSONS.size() - 1)])
	_rider.set_look(RiderStyle.look(p))
	show_body(p.weight, float(p.ftp))


## Updates the preview rider's physique live as weight or FTP sliders move.
func show_body(weight_kg: float, ftp_w: float) -> void:
	if Settings.rider_physique:
		_rider.set_body(weight_kg, ftp_w)
	else:
		_rider.clear_body()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_t += delta
	var a := deg_to_rad(52.0) + 0.55 * sin(_t * 0.35)
	_cam.look_at_from_position(Vector3(sin(a) * AWAY, 1.6, -cos(a) * AWAY), Vector3(0, 0.76, 0))
	_rider.animate(8.0, 84.0, delta, 170.0, 0.0, 0.0, 0.0)
