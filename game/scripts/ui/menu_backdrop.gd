# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name MenuBackdrop
extends Picture
## The picture behind the menus while no ride is on. The home screen has a clear
## one of its map, which fades into the living scene behind it (HomeScene); the
## other pages have the chosen route's, soft and dark.

const FADE := 0.9          # seconds from the still picture to the living scene

## How much of the living scene shows: 0 = only the still picture.
var live := 0.0
var _live_to := 0.0
var _sharp := -1


func _init() -> void:
	super()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_mat.set_shader_parameter("ink", Ui.INK)


func _process(delta: float) -> void:
	if live == _live_to:
		return
	live = move_toward(live, _live_to, delta / (FADE if _live_to > 0.0 else 0.3))
	set_param("live", smoothstep(0.0, 1.0, live))


func show_route(r: RouteInfo) -> void:
	if r:
		show_picture(Previews.of_route(r.id), 0.7)


func show_home(map_id: String) -> void:
	show_picture(Previews.of_home(map_id), 0.7)


func set_live(on: bool) -> void:
	_live_to = 1.0 if on else 0.0


func is_sharp() -> bool:
	return _sharp == 1 and visible


func set_sharp(on: bool) -> void:
	if _sharp == int(on):
		return
	var sec := 0.0 if _sharp < 0 else 0.35
	_sharp = int(on)
	for d: Array in [["blur", 0.0, 4.0], ["bright", 1.0, 0.5], ["shade_left", 0.8, 0.0], ["shade_right", 0.45, 0.0], ["shade_bottom", 0.3, 0.35], ["shade_top", 0.4, 0.55]]:
		var v: float = d[1] if on else d[2]
		if sec <= 0.0:
			set_param(d[0], v)
		else:
			fade_param(d[0], v, sec)
