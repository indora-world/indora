# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name ScreenShareView
extends Control
## Resizable HUD Picture-in-Picture & Focus Mode viewer for live OS window /
## display capture (backed by the Rust `ScreenShare` GDExtension class).
##
## Features:
##   - 4 sizes: S (480x270), M (768x432), L (1152x648), Focus (1600x900 centred
##     with world dim while keeping the top telemetry strip readable)
##   - Configurable corner + opacity, automatically shifting clear of the phone
##   - Live header with source title, streaming indicator, and MeetingControl
##     mute badge
##   - Emits `texture_changed(tex)` so the optional 3D handlebar tablet shares
##     the exact same GPU ImageTexture.

signal visibility_toggled(shown: bool)
signal texture_changed(tex: Texture2D)

const EDGE := 24.0       # as the ride's cards
const TOP := 132.0       # below the ride's numbers
const SIZES := [
	Vector2(480, 270),
	Vector2(768, 432),
	Vector2(1152, 648),
	Vector2(1600, 900),
]
const SIZE_NAMES := ["S", "M", "L", "Focus"]
const CORNERS := ["top_left", "top_right", "bottom_left", "bottom_right"]

const GOOD_GREEN := Color(0.24, 0.78, 0.45)
const ACCENT := Color(0.95, 0.72, 0.28)
const DANGER_RED := Color(0.92, 0.34, 0.34)
const MUTED := Color(0.70, 0.73, 0.78)

static var _bold_font: FontVariation

var capture: RefCounted          # native ScreenShare instance when available
var active := false
var size_idx := 1                # default M (768x432)
var corner := "top_left"
var pip_opacity := 0.96
var phone_open := false
var source_id := ""
var source_label := ""
var demo_mode := false

var _dimmer: ColorRect
var _frame: PanelContainer
var _dot_lbl: Label
var _title_lbl: Label
var _mute_lbl: Label
var _size_btn: Button
var _tex_rect: TextureRect
var _placeholder: PanelContainer
var _placeholder_lbl: Label
var _tex: ImageTexture
var _tex_size := Vector2i.ZERO
var _has_frame := false
var _last_status := ""
var _meet_state := {}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)     # the parent may be sized already
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if ClassDB.class_exists("ScreenShare"):
		capture = ClassDB.instantiate("ScreenShare")
	_build_ui()
	_apply_layout()
	resized.connect(_apply_layout)


func _exit_tree() -> void:
	stop_capture()


func is_native_available() -> bool:
	return capture != null and bool(capture.call("is_available"))


func has_capture_class() -> bool:
	return capture != null


func list_sources() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if capture == null:
		return out
	var raw: Array = capture.call("list_sources")
	for it: Variant in raw:
		if it is Dictionary:
			out.append(it)
	return out


## Finds the first open window matching Microsoft Teams / teams-for-linux.
func find_teams_source() -> Dictionary:
	for s: Dictionary in list_sources():
		if str(s.get("kind", "")) != "window":
			continue
		var t := str(s.get("title", "")).to_lower()
		var a := str(s.get("app", "")).to_lower()
		if t.contains("teams") or a.contains("teams"):
			return s
	return {}


func start_source(src_id: String, label := "", max_width := 1280, fps := 15) -> bool:
	if capture == null:
		_show_placeholder(tr("SS_UNAVAILABLE"))
		return false
	demo_mode = false
	source_id = src_id
	source_label = label if label != "" else src_id
	_has_frame = false
	var ok := bool(capture.call("start", src_id, max_width, fps))
	active = true
	_frame.visible = true
	_dimmer.visible = size_idx == 3
	_update_header()
	if not ok:
		_show_placeholder(tr("SS_WAITING"))
	else:
		_show_placeholder(tr("SS_CONNECTING"))
	_apply_layout()
	visibility_toggled.emit(true)
	return ok


func start_demo(width := 960, height := 540) -> bool:
	demo_mode = true
	source_id = "demo"
	source_label = tr("SS_DEMO_TITLE")
	_has_frame = false
	active = true
	_frame.visible = true
	_dimmer.visible = size_idx == 3
	if capture != null:
		capture.call("start_test_pattern", width, height)
		_poll_and_upload()
	else:
		_show_placeholder(tr("SS_UNAVAILABLE"))
	_update_header()
	_apply_layout()
	visibility_toggled.emit(true)
	return true


func stop_capture() -> void:
	if capture != null:
		capture.call("stop")
	var was := active
	active = false
	demo_mode = false
	_has_frame = false
	if _frame != null:
		_frame.visible = false
	if _dimmer != null:
		_dimmer.visible = false
	if was:
		visibility_toggled.emit(false)


func toggle_visible(max_width := 1280, fps := 15) -> void:
	if active:
		stop_capture()
		return
	if source_id != "" and source_id != "demo":
		start_source(source_id, source_label, max_width, fps)
		return
	var found := find_teams_source()
	if not found.is_empty():
		start_source(str(found.id), str(found.title), max_width, fps)
		return
	# If no live source is selected/found, fall back gracefully to demo preview
	# or show placeholder so pressing S always gives clear feedback.
	if not is_native_available():
		active = true
		_frame.visible = true
		_dimmer.visible = size_idx == 3
		source_label = tr("SS_TITLE_DEFAULT")
		_show_placeholder(tr("SS_UNAVAILABLE"))
		_update_header()
		_apply_layout()
		visibility_toggled.emit(true)
	else:
		active = true
		_frame.visible = true
		_dimmer.visible = size_idx == 3
		source_label = tr("SS_TITLE_DEFAULT")
		_show_placeholder(tr("SS_NO_SOURCE_HINT"))
		_update_header()
		_apply_layout()
		visibility_toggled.emit(true)


## Goes on where the view of an earlier display was: it is built again when the
## language changes.
func take_over(old: ScreenShareView, max_width: int, fps: int) -> void:
	set_size_index(old.size_idx)
	source_id = old.source_id
	source_label = old.source_label
	var was_active := old.active
	var demo := old.demo_mode
	old.stop_capture()
	if demo:
		start_demo()
	elif was_active:
		toggle_visible(max_width, fps)


func cycle_size() -> void:
	set_size_index((size_idx + 1) % SIZES.size())


func set_size_index(idx: int) -> void:
	size_idx = clampi(idx, 0, SIZES.size() - 1)
	if _size_btn != null:
		_size_btn.text = SIZE_NAMES[size_idx]
	if _dimmer != null:
		_dimmer.visible = active and size_idx == 3
	_apply_layout()


func set_corner(c: String) -> void:
	corner = c if c in CORNERS else "top_left"
	_apply_layout()


func set_pip_opacity(op: float) -> void:
	pip_opacity = clampf(op, 0.5, 1.0)
	if _frame != null:
		_frame.modulate.a = pip_opacity


func set_phone_open(open: bool) -> void:
	if phone_open == open:
		return
	phone_open = open
	_apply_layout()


func set_meeting_state(st: Dictionary) -> void:
	_meet_state = st.duplicate()
	_update_header()


func current_texture() -> Texture2D:
	return _tex


func _process(_delta: float) -> void:
	if not active or capture == null:
		return
	_poll_and_upload()


func _poll_and_upload() -> void:
	if capture == null:
		return
	if bool(capture.call("poll_frame")):
		var img: Image = capture.call("get_image")
		if img != null and not img.is_empty():
			var sz := img.get_size()
			if _tex == null or _tex_size != sz:
				_tex = ImageTexture.create_from_image(img)
				_tex_size = sz
				if _tex_rect != null:
					_tex_rect.texture = _tex
				texture_changed.emit(_tex)
			else:
				_tex.update(img)
			_has_frame = true
			if _placeholder != null:
				_placeholder.visible = false
			if _tex_rect != null:
				_tex_rect.visible = true
	var st := str(capture.call("status"))
	if st != _last_status:
		_last_status = st
		_update_header()
		if st.begins_with("waiting:") and not _has_frame:
			_show_placeholder(tr("SS_WAITING"))


func _build_ui() -> void:
	_dimmer = ColorRect.new()
	_dimmer.color = Color(0.03, 0.04, 0.06, 0.72)
	_dimmer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dimmer.offset_top = TOP   # keep top telemetry strip uncovered in Focus mode
	_dimmer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dimmer.visible = false
	add_child(_dimmer)

	_frame = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.07, 0.11, 0.94)
	sb.border_color = Color(0.46, 0.49, 0.96, 0.65)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 8
	sb.content_margin_bottom = 10
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 18
	_frame.add_theme_stylebox_override("panel", sb)
	_frame.modulate.a = pip_opacity
	_frame.visible = false
	add_child(_frame)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	_frame.add_child(v)

	# Compact header bar.
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 8)
	v.add_child(hdr)
	_dot_lbl = _lbl("●", 13, ACCENT)
	hdr.add_child(_dot_lbl)
	_title_lbl = _lbl(tr("SS_TITLE_DEFAULT"), 13, Color.WHITE)
	_title_lbl.add_theme_font_override("font", _bold())
	_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	hdr.add_child(_title_lbl)

	_mute_lbl = _lbl("", 12, MUTED)
	_mute_lbl.visible = false
	hdr.add_child(_mute_lbl)

	_size_btn = Button.new()
	_size_btn.text = SIZE_NAMES[size_idx]
	_size_btn.custom_minimum_size = Vector2(54, 24)
	_size_btn.add_theme_font_size_override("font_size", 11)
	_size_btn.pressed.connect(cycle_size)
	_sfx_wire(_size_btn)
	hdr.add_child(_size_btn)

	var close_b := Button.new()
	close_b.text = "✕"
	close_b.custom_minimum_size = Vector2(26, 24)
	close_b.add_theme_font_size_override("font_size", 12)
	close_b.pressed.connect(stop_capture)
	_sfx_wire(close_b)
	hdr.add_child(close_b)

	# Video viewport area.
	var body := Control.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.clip_contents = true
	v.add_child(body)

	_tex_rect = TextureRect.new()
	_tex_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_tex_rect.visible = false
	body.add_child(_tex_rect)

	_placeholder = PanelContainer.new()
	_placeholder.set_anchors_preset(Control.PRESET_FULL_RECT)
	var psb := StyleBoxFlat.new()
	psb.bg_color = Color(0.09, 0.10, 0.14, 0.95)
	psb.set_corner_radius_all(8)
	_placeholder.add_theme_stylebox_override("panel", psb)
	var pc := CenterContainer.new()
	_placeholder_lbl = _lbl(tr("SS_WAITING"), 14, MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	_placeholder_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_placeholder_lbl.custom_minimum_size = Vector2(300, 0)
	pc.add_child(_placeholder_lbl)
	_placeholder.add_child(pc)
	body.add_child(_placeholder)


func _show_placeholder(msg: String) -> void:
	if _placeholder_lbl != null:
		_placeholder_lbl.text = msg
	if _placeholder != null:
		_placeholder.visible = true
	if _tex_rect != null:
		_tex_rect.visible = false


func _update_header() -> void:
	if _title_lbl != null:
		_title_lbl.text = source_label if source_label != "" else tr("SS_TITLE_DEFAULT")
	if _dot_lbl != null:
		var live := _last_status == "streaming"      # not while the window is closed
		_dot_lbl.add_theme_color_override("font_color", GOOD_GREEN if live else ACCENT)
	if _mute_lbl != null:
		var in_call := bool(_meet_state.get("in_meeting", false))
		_mute_lbl.visible = in_call
		if in_call:
			var muted := bool(_meet_state.get("muted", false))
			_mute_lbl.text = ("● " + tr("MEET_PILL_MUTED")) if muted else ("● " + tr("MEET_PILL_LIVE"))
			_mute_lbl.add_theme_color_override("font_color", DANGER_RED if muted else GOOD_GREEN)


func _apply_layout() -> void:
	if _frame == null:
		return
	var vp := get_viewport_rect().size
	if vp.x < 100.0:
		vp = Vector2(1920, 1080)
	var content_sz: Vector2 = SIZES[size_idx]
	var total := Vector2(minf(content_sz.x + 20.0, vp.x - 48.0), minf(content_sz.y + 44.0, vp.y - TOP - EDGE))
	_frame.custom_minimum_size = total
	_frame.size = total
	if size_idx == 3:
		# Focus mode: centred below the top metrics strip.
		_frame.position = Vector2((vp.x - total.x) * 0.5, maxf(TOP, (vp.y - total.y) * 0.5 + 36.0))
		return
	var margin_x := EDGE
	var top_y := 152.0
	var bot_y := vp.y - total.y - EDGE
	var right_x := vp.x - total.x - margin_x
	if phone_open and corner in ["top_right", "bottom_right"]:
		right_x = maxf(margin_x, right_x - 414.0)
	match corner:
		"top_left": _frame.position = Vector2(margin_x, top_y)
		"top_right": _frame.position = Vector2(right_x, top_y)
		"bottom_left": _frame.position = Vector2(margin_x, bot_y)
		"bottom_right": _frame.position = Vector2(right_x, bot_y)


static func _bold() -> FontVariation:
	if _bold_font == null:
		_bold_font = FontVariation.new()
		_bold_font.base_font = ThemeDB.fallback_font
		_bold_font.variation_embolden = 0.7
	return _bold_font


static func _lbl(text: String, size := 14, col := Color.WHITE, align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.horizontal_alignment = align
	return l


func _sfx_wire(c: Control) -> void:
	var sfx := get_node_or_null("/root/Sfx")
	if sfx != null:
		sfx.call("wire", c)
