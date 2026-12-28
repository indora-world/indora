# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Veloretro
extends Node
## Late-90s CRT television retro mode ("véloretro" in all languages).
## Toggled solely during an active ride via the magic shortcut; never persisted
## in Settings and always inactive when starting a ride or returning home.
##
## Architecture:
##   - Layer 0 (behind RideHud): 240p pixelated + 15-bit Bayer-dithered 3D pass.
##   - Layer 1 (with RideHud): brief green-phosphor CRT OSD badge ("véloretro").
##   - Layer 2 (over RideHud, under TouchControls & MenuLayer): curved CRT tube,
##     240p scanlines, RGB aperture grille, edge convergence, bezel & degauss.

const WORLD_SHADER := preload("res://shaders/veloretro_world.gdshader")
const CRT_SHADER := preload("res://shaders/veloretro_crt.gdshader")

const POWER_ON_TIME := 0.30
const POWER_OFF_TIME := 0.18
const DEGAUSS_TIME := 0.65
const OSD_SECONDS := 3.0

var active := false

var _world_layer: CanvasLayer
var _world_rect: ColorRect
var _world_mat: ShaderMaterial
var _osd_layer: CanvasLayer
var _osd_box: Control
var _osd_title: Label
var _crt_layer: CanvasLayer
var _crt_rect: ColorRect
var _crt_mat: ShaderMaterial

var _power_t := 0.0
var _degauss := 0.0
var _osd_t := 0.0
var _menu_open := false
var _taa_overridden := false
var _saved_taa := true


func _ready() -> void:
	_build_layers()


## Toggles véloretro on or off during a ride; returns the new active state.
func toggle() -> bool:
	set_active(not active, false)
	return active


## Enables or disables véloretro. Use `instant = true` when resetting between rides.
func set_active(on: bool, instant := false) -> void:
	if on == active and not instant:
		return
	active = on
	if on:
		_disable_taa()
		_power_t = 1.0 if instant else 0.02
		_degauss = 0.0 if instant else 1.0
		_osd_t = 0.0 if instant else OSD_SECONDS
		_set_layers_visible(true)
		_sync_shaders()
		if not instant:
			_play_cue("retro_on")
	else:
		_restore_taa()
		_degauss = 0.0
		_osd_t = 0.0
		if instant:
			_power_t = 0.0
			_set_layers_visible(false)
			_sync_shaders()
		else:
			_power_t = minf(_power_t, 0.99)
			_play_cue("retro_off")
	_update_osd_visibility()


## Immediately disables véloretro (used when starting a new ride or leaving to home).
func deactivate(instant := true) -> void:
	set_active(false, instant)


## Keeps the retro OSD hidden while a menu covers the screen.
func set_menu_open(open: bool) -> void:
	_menu_open = open
	_update_osd_visibility()


## Updates the OSD label after a language change.
func retranslate() -> void:
	if _osd_title == null:
		return
	var title_text := tr("VELORETRO_NAME")
	_osd_title.text = "véloretro" if title_text == "VELORETRO_NAME" else title_text


## Called after Quality.apply() so turning véloretro off restores the new preset's TAA.
func on_quality_applied() -> void:
	if not active:
		return
	var vp := get_viewport()
	if vp != null:
		_saved_taa = vp.use_taa
		vp.use_taa = false
		_taa_overridden = true


func _process(delta: float) -> void:
	if _crt_rect == null:
		return
	if active:
		if _power_t < 1.0:
			_power_t = minf(1.0, _power_t + delta / POWER_ON_TIME)
		if _degauss > 0.0:
			_degauss = maxf(0.0, _degauss - delta / DEGAUSS_TIME)
		if _osd_t > 0.0 and not _menu_open:
			_osd_t = maxf(0.0, _osd_t - delta)
			_update_osd_visibility()
		_sync_shaders()
	elif _crt_rect.visible:
		_power_t = maxf(0.0, _power_t - delta / POWER_OFF_TIME)
		_sync_shaders()
		if _power_t <= 0.0:
			_set_layers_visible(false)


func _build_layers() -> void:
	# Layer 0: 240p pixelated & 15-bit dithered 3D framebuffer (strictly behind RideHud).
	_world_layer = CanvasLayer.new()
	_world_layer.layer = 0
	add_child(_world_layer)
	_world_mat = ShaderMaterial.new()
	_world_mat.shader = WORLD_SHADER
	_world_rect = _full_rect(_world_mat)
	_world_layer.add_child(_world_rect)

	# Layer 1: brief green-phosphor TV OSD ("véloretro") drawn before the CRT glass warp.
	_osd_layer = CanvasLayer.new()
	_osd_layer.layer = 1
	add_child(_osd_layer)
	var osd_root := Control.new()
	osd_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	osd_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_osd_layer.add_child(osd_root)
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	box.position = Vector2(-320, 166)
	box.custom_minimum_size = Vector2(640, 0)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 2)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.visible = false
	osd_root.add_child(box)
	_osd_box = box

	var phosphor_green := Color(0.32, 1.0, 0.45)
	var title_text := tr("VELORETRO_NAME")
	if title_text == "VELORETRO_NAME":
		title_text = "véloretro"
	_osd_title = _osd_label(title_text, 48, phosphor_green)
	box.add_child(_osd_title)

	# Layer 2: curved CRT tube, scanlines, aperture grille & bezel (over HUD, under menus).
	_crt_layer = CanvasLayer.new()
	_crt_layer.layer = 2
	add_child(_crt_layer)
	_crt_mat = ShaderMaterial.new()
	_crt_mat.shader = CRT_SHADER
	_crt_rect = _full_rect(_crt_mat)
	_crt_layer.add_child(_crt_rect)
	_sync_shaders()


func _full_rect(mat: ShaderMaterial) -> ColorRect:
	var r := ColorRect.new()
	r.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.material = mat
	r.visible = false
	return r


func _osd_label(text: String, size_px: int, col: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0.02, 0.08, 0.03, 0.92))
	l.add_theme_constant_override("outline_size", 8)
	l.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	l.add_theme_constant_override("shadow_offset_x", 3)
	l.add_theme_constant_override("shadow_offset_y", 3)
	return l


func _set_layers_visible(vis: bool) -> void:
	if _world_rect != null:
		_world_rect.visible = vis
	if _crt_rect != null:
		_crt_rect.visible = vis
	if not vis and _osd_box != null:
		_osd_box.visible = false


func _update_osd_visibility() -> void:
	if _osd_box == null:
		return
	var show := active and not _menu_open and _osd_t > 0.0
	_osd_box.visible = show
	if show:
		_osd_box.modulate.a = clampf(_osd_t * 1.4, 0.0, 1.0)


func _sync_shaders() -> void:
	if _world_mat != null:
		_world_mat.set_shader_parameter("amount", clampf(_power_t * 1.6, 0.0, 1.0))
	if _crt_mat != null:
		_crt_mat.set_shader_parameter("power_t", _power_t)
		_crt_mat.set_shader_parameter("degauss", _degauss)


func _disable_taa() -> void:
	var vp := get_viewport()
	if vp == null or _taa_overridden:
		return
	_saved_taa = vp.use_taa
	vp.use_taa = false
	_taa_overridden = true


func _restore_taa() -> void:
	if not _taa_overridden:
		return
	var vp := get_viewport()
	if vp != null:
		vp.use_taa = _saved_taa
	_taa_overridden = false


func _play_cue(name_str: String) -> void:
	var sfx := get_node_or_null("/root/Sfx")
	if sfx != null and sfx.has_method("cue"):
		sfx.call("cue", name_str)
