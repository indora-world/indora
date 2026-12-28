# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name LoadingScreen
extends CanvasLayer
## Shown while the map of a ride is built: pictures of where it goes, what the
## builder is doing and a tip. step() names the work and how much is done.
## `preparing`: shown while the graphics card gets new shaders instead. That holds
## up everything, so there is no bar, and `first` says how long it can take.

const TIPS := ["TIP_DRAFT", "TIP_CAMERA", "TIP_GHOST", "TIP_SECRETS", "TIP_DIFFICULTY", "TIP_WORKOUT", "TIP_SHIFT", "TIP_WEEK"]
const PICTURE_SECONDS := 3.6

var _root: Control
var _pic: Picture
var _bar: ProgressBar
var _label: Label
var _pictures: Array[Texture2D] = []
var _i := 0
var _t := 0.0
var _target := 0.0
var _holds_keys := false


func _init(route: RouteInfo, preparing := false, first := false) -> void:
	_holds_keys = preparing
	layer = 50
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.theme = Ui.theme()
	add_child(_root)
	var win := DisplayServer.window_get_size()
	if win.x > win.y * 2.1:      # the others would lose half their height
		_pictures.append(Previews.of_home(route.map))
	else:
		_pictures.append(Previews.of_route(route.id))
		for i in Previews.GALLERY[route.map].size():
			var t := Previews.of_map(route.map, i)
			if t and not _pictures.has(t):
				_pictures.append(t)
	_pic = Picture.new(_pictures[0])
	_pic.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pic.mouse_filter = Control.MOUSE_FILTER_STOP        # nothing below can be clicked
	_pic._mat.set_shader_parameter("ink", Ui.INK)
	for d: Array in [["shade_bottom", 0.95], ["shade_left", 0.45], ["shade_top", 0.3]]:
		_pic.set_param(d[0], d[1])
	_root.add_child(_pic)
	var v := Ui.vbox(10)
	v.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	v.grow_vertical = Control.GROW_DIRECTION_BEGIN
	v.offset_left = HomeScreen.SIDE
	v.offset_right = -HomeScreen.SIDE
	v.offset_top = -64
	v.offset_bottom = -64
	_root.add_child(v)
	if not preparing:
		v.add_child(Ui.facts([["route", TranslationServer.translate(WorldStyle.name_key(route.map))]], 20, Ui.ACCENT))
	var t := Ui.title(TranslationServer.translate("LOAD_GRAPHICS" if preparing else route.name_key), 64)
	t.add_theme_font_override("font", Ui.font(700))
	v.add_child(t)
	if not preparing:
		v.add_child(Ui.facts([["flag", Ui.route_length(route)], ["climb", Ui.route_climb(route)]], 20))
	elif first:
		v.add_child(Ui.wrapped(TranslationServer.translate("LOAD_GRAPHICS_FIRST"), 20, Ui.SOFT))
	v.add_child(Ui.gap(20))
	_bar = Ui.bar(0.0, Ui.ACCENT, 8)
	_bar.visible = not preparing
	v.add_child(_bar)
	var row := Ui.hbox(20)
	v.add_child(row)
	_label = Ui.label("", 18, Ui.SOFT)
	row.add_child(_label)
	row.add_child(Ui.spring())
	row.add_child(Ui.icon("star", 18, Ui.ACCENT))
	var tip: String = TIPS[randi() % TIPS.size()]
	if tip == "TIP_CAMERA" or tip == "TIP_WORKOUT":
		tip = Mobile.text_key(tip)     # no keys on a phone
	row.add_child(Ui.label(TranslationServer.translate(tip), 18, Ui.SOFT))


## Keys pressed while everything stood still would all act at once afterwards.
func _input(_event: InputEvent) -> void:
	if _holds_keys:
		get_viewport().set_input_as_handled()


func step(key: String, done: float) -> void:
	_label.text = TranslationServer.translate(key)
	_target = clampf(done, 0.0, 1.0)


## Nothing but the picture moves, and only while there is time for it: long
## pieces of work on the main thread would make it stutter.
func _process(delta: float) -> void:
	_bar.value = move_toward(_bar.value, _target, maxf(_target - _bar.value, 0.02) * minf(delta, 0.05) * 5.0)
	_t += minf(delta, 0.05)
	if _t > PICTURE_SECONDS and _pictures.size() > 1:
		_t = 0.0
		_i = (_i + 1) % _pictures.size()
		_pic.show_picture(_pictures[_i], 0.8)


## Fades out over the ride and goes away.
func finish() -> void:
	_bar.value = 1.0
	_holds_keys = false
	_pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tw := create_tween()
	tw.tween_property(_root, "modulate:a", 0.0, 0.5)
	tw.tween_callback(queue_free)
