# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Picture
extends ColorRect
## A picture that fills its rectangle without stretching, with rounded corners.
## show_picture() crossfades to another one; `zoom` crops in (slow camera drift).

const SHADER := preload("res://shaders/ui_picture.gdshader")

var zoom := 1.0:
	set(v):
		zoom = v
		_layout()
## Where a crop stays: 0.5 the middle, 0 the top or left, 1 the bottom or right.
var anchor := Vector2(0.5, 0.5):
	set(v):
		anchor = v
		_layout()
var _mat := ShaderMaterial.new()
var _now: Texture2D
var _next: Texture2D
var _tween: Tween


func _init(tex: Texture2D = null, corner := 0.0) -> void:
	_mat.shader = SHADER
	material = _mat
	color = Color.WHITE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_param("radius", corner)
	resized.connect(_layout)
	if tex:
		_now = tex
		_mat.set_shader_parameter("tex_a", tex)
		_mat.set_shader_parameter("tex_b", tex)


## Shader settings: radius, blur, bright, shade_bottom, shade_top, shade_left, shade_right.
func set_param(key: String, v: float) -> void:
	_mat.set_shader_parameter(key, v)


func fade_param(key: String, v: float, seconds: float) -> void:
	var from: Variant = _mat.get_shader_parameter(key)
	create_tween().tween_method(func(x: float) -> void: _mat.set_shader_parameter(key, x), float(from) if from != null else 0.0, v, seconds)


func picture() -> Texture2D:
	return _next if _next else _now


func show_picture(tex: Texture2D, seconds := 0.5) -> void:
	if tex == null or tex == picture():
		return
	if _tween:
		_tween.kill()
		_settle()
	if _now == null or seconds <= 0.0 or not is_inside_tree():
		_now = tex
		_next = null
		_settle()
		return
	_next = tex
	_mat.set_shader_parameter("tex_b", tex)
	_layout()
	_tween = create_tween()
	_tween.tween_method(func(x: float) -> void: _mat.set_shader_parameter("blend", x), 0.0, 1.0, seconds).set_trans(Tween.TRANS_SINE)
	_tween.tween_callback(_settle)


func _settle() -> void:
	if _next:
		_now = _next
		_next = null
	_mat.set_shader_parameter("tex_a", _now)
	_mat.set_shader_parameter("tex_b", _now)
	_mat.set_shader_parameter("blend", 0.0)
	_layout()


func _layout() -> void:
	_mat.set_shader_parameter("size", size)
	_mat.set_shader_parameter("window_a", _window(_now))
	_mat.set_shader_parameter("window_b", _window(_next if _next else _now))


## The part of the picture shown: as large as fits, keeping its proportions.
func _window(tex: Texture2D) -> Vector4:
	if tex == null or size.x < 1.0 or size.y < 1.0:
		return Vector4(0, 0, 1, 1)
	var t := tex.get_size()
	var k := minf(t.x / size.x, t.y / size.y) / maxf(zoom, 1.0)
	var part := size * k / t
	var off := (Vector2.ONE - part) * anchor
	return Vector4(off.x, off.y, part.x, part.y)
