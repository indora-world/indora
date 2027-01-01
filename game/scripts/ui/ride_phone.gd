# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RidePhone
extends Control
## Interactive in-ride smartphone overlay hosting three apps:
##   - Music: the media controls of the operating system (SystemMedia) and the audio output
##   - Home:  Home Assistant automation viewer & quick controls + live MQTT status
##   - Meet:  meeting controls and calendar (PhoneMeetApp)

signal open_settings_requested(tab_index: int)
signal opened_changed(is_open: bool)
signal toggle_screenshare_requested

const ACCENT := Color(0.95, 0.72, 0.28)
const ACCENT_HI := Color(1.0, 0.80, 0.40)
const HA_BLUE := Color(0.22, 0.68, 0.94)
const HA_BLUE_HI := Color(0.35, 0.76, 0.98)
const MEET_PURPLE := Color(0.46, 0.49, 0.96)
const MEET_PURPLE_HI := Color(0.58, 0.61, 1.0)
const GOOD_GREEN := Color(0.24, 0.78, 0.45)
const BG_SCREEN := Color(0.07, 0.072, 0.08, 0.98)
const BG_CARD := Color(0.12, 0.125, 0.14, 0.96)
const BG_CARD_HOVER := Color(0.17, 0.18, 0.20, 0.98)
const MUTED := Color(0.68, 0.70, 0.74)
const PHONE_W := 386.0
const PHONE_H := 696.0
## The pages of the Music app.
const TAB_NOW := 0
const TAB_DEVICES := 1
const TAB_MUSIC_SETTINGS := 5
const TAB_HA_SETTINGS := 6
const TAB_MEET_SETTINGS := 7

static var _bold_font: FontVariation

var sys_media: SystemMedia
var audio_out: AudioOutputControl
var ha_api: HaApi
var ha_mqtt: HaMqtt
var meeting_ctrl: MeetingControl
var meeting_cal: MeetingCalendar
var _open := false
var _slide := 0.0                # 0 stowed .. 1 visible
## On the water the phone rides in a clear waterproof pouch (it stays usable).
var waterproof := false
var _pouch: Control
var _demo := false
var _app := 0                    # 0 Music, 1 Home Assistant, 2 Meetings
var _tab := TAB_NOW
var _demo_tracks: Array[Dictionary] = []
var _audio_outputs: Array[Dictionary] = []
var _ha_automations: Array[Dictionary] = []
var _ha_filter := ""
var _ha_triggered_id := ""
var _ha_feedback_t := 0.0
var _playback := {}
var _art_url := ""
var _art_tex: Texture2D
var _status_msg := ""
var _progress_acc := 0.0
var _vol_busy := false
var _listed_players: Array[Dictionary] = []      # in the list of devices

# Nodes
var _phone: PanelContainer
var _pill: PanelContainer
var _pill_label: Label
var _clock: Label
var _app_title_lbl: Label
var _acct_lbl: Label
var _app_btns: Array[Button] = []
var _music_tabs_row: HBoxContainer
var _tab_btns: Array[Button] = []
var _content: VBoxContainer
var _mini_bar: PanelContainer
var _mini_title: Label
var _mini_play: Button
var _ha_search_edit: LineEdit
var _ha_list_box: VBoxContainer
var _ha_mqtt_lbl: Label
var _meet_view: PhoneMeetApp
var _now_art: TextureRect
var _now_art_fallback: PanelContainer
var _now_title: Label
var _now_artist: Label
var _now_album: Label
var _now_prog: ProgressBar
var _now_time_l: Label
var _now_time_r: Label
var _now_play_btn: Button
var _now_dev_btn: Button
var _now_vol: HSlider
var _now_vol_row: HBoxContainer
var _dev_list_box: VBoxContainer
var _err_lbl: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)     # the parent may be sized already
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_pill()
	_build_phone()
	_build_pouch()
	_position_phone()
	resized.connect(_position_phone)


func bind_media(system_media: SystemMedia) -> void:
	sys_media = system_media
	if sys_media != null and not sys_media.playback_updated.is_connected(_on_system_playback):
		sys_media.playback_updated.connect(_on_system_playback)
	_sync_effective_playback()
	_update_pill()
	_rebuild_content()


func bind_home_assistant(api_node: HaApi, mqtt_node: HaMqtt) -> void:
	ha_api = api_node
	ha_mqtt = mqtt_node
	if ha_api != null:
		if not ha_api.automations_updated.is_connected(_on_ha_automations_updated):
			ha_api.automations_updated.connect(_on_ha_automations_updated)
		if not ha_api.status_changed.is_connected(_on_ha_status_changed):
			ha_api.status_changed.connect(_on_ha_status_changed)
	if ha_mqtt != null and not ha_mqtt.status_changed.is_connected(_on_ha_status_changed):
		ha_mqtt.status_changed.connect(_on_ha_status_changed)
	if _app == 1:
		_rebuild_content()


func bind_meetings(ctrl_node: MeetingControl, cal_node: MeetingCalendar) -> void:
	meeting_ctrl = ctrl_node
	meeting_cal = cal_node
	if meeting_ctrl != null:
		if not meeting_ctrl.state_changed.is_connected(_on_meet_changed):
			meeting_ctrl.state_changed.connect(_on_meet_changed)
		if not meeting_ctrl.status_changed.is_connected(_on_meet_changed):
			meeting_ctrl.status_changed.connect(_on_meet_changed)
	if meeting_cal != null and not meeting_cal.meetings_updated.is_connected(_on_meet_cal_updated):
		meeting_cal.meetings_updated.connect(_on_meet_cal_updated)
	if _app == 2:
		_meet_view = null
		_rebuild_content()


func bind_audio_output(ctrl: AudioOutputControl) -> void:
	audio_out = ctrl
	if audio_out != null:
		if not audio_out.devices_updated.is_connected(_on_audio_outputs_updated):
			audio_out.devices_updated.connect(_on_audio_outputs_updated)
		if not audio_out.switch_failed.is_connected(_on_audio_output_error):
			audio_out.switch_failed.connect(_on_audio_output_error)
		if not _demo:
			_audio_outputs = []
			for d: Dictionary in audio_out.devices:
				_audio_outputs.append(d.duplicate())
	if _app == 0 and _tab == TAB_DEVICES:
		_rebuild_content()


func select_music_tab(tab_idx: int) -> void:
	_app = 0
	_select_tab(clampi(tab_idx, TAB_NOW, TAB_DEVICES))


func select_app(app_idx: int) -> void:
	_app = clampi(app_idx, 0, 2)
	_set_error("")
	_update_app_styles()
	_rebuild_content()
	if _open:
		_refresh_active_view()


func is_open() -> bool:
	return _open


func is_typing() -> bool:
	if not _open:
		return false
	if _ha_search_edit != null and is_instance_valid(_ha_search_edit) and _ha_search_edit.has_focus():
		return true
	if _meet_view != null and is_instance_valid(_meet_view) and _meet_view.is_typing():
		return true
	return false


func open_phone() -> void:
	if _open:
		return
	_open = true
	_phone.visible = true
	_update_pill()
	_sfx_play("click")
	opened_changed.emit(true)
	_refresh_active_view()


func close_phone() -> void:
	if not _open:
		return
	_open = false
	if _ha_search_edit != null and is_instance_valid(_ha_search_edit) and _ha_search_edit.has_focus():
		_ha_search_edit.release_focus()
	if _meet_view != null and is_instance_valid(_meet_view):
		_meet_view.release_typing()
	_end_demo()
	_update_pill()
	_sfx_play("back")
	opened_changed.emit(false)


func toggle_phone() -> void:
	if _open:
		close_phone()
	else:
		open_phone()


## Fills in sample tracks, outputs and automations for UI previews and screenshots,
## until the phone is put away.
func enable_demo_mode(snap_open := false) -> void:
	_demo = true
	_demo_tracks = [
		{name = "Alpine Tempo", artist = "The Cadence Club", album = "Indora Sessions", duration_ms = 228000, image = ""},
		{name = "Switchback Sunrise", artist = "Headwind Echo", album = "High Pass", duration_ms = 204000, image = ""},
		{name = "Aero Tuck", artist = "Wattage", album = "Drafting", duration_ms = 191000, image = ""},
		{name = "Singletrack Flow", artist = "Trailhead", album = "Pine & Dust", duration_ms = 247000, image = ""},
	]
	_playback = {
		active = true,
		is_playing = true,
		progress_ms = 94000,
		device_name = "Music player",
		volume = 74,
		track = _demo_tracks[0],
	}
	_audio_outputs = [
		{id = "demo-speakers", name = "Desk Speakers", kind = "Speaker", is_active = true, scope = "system"},
		{id = "demo-bt", name = "Bluetooth Headphones", kind = "Bluetooth", is_active = false, scope = "system"},
		{id = "demo-hdmi", name = "Monitor HDMI Audio", kind = "HDMI", is_active = false, scope = "system"},
	]
	_ha_automations = [
		{entity_id = "automation.trainer_fan_auto_hr", name = "Trainer Fan — Auto HR", state = "on", last_triggered = "2026-12-12T18:14:00+00:00", mode = "restart"},
		{entity_id = "automation.pain_cave_leds_zone", name = "Pain Cave LEDs — Power Zone", state = "on", last_triggered = "2026-12-12T18:19:30+00:00", mode = "restart"},
		{entity_id = "automation.start_ride_cooling", name = "Start Ride — Cooling & Lights", state = "on", last_triggered = "2026-12-12T17:55:00+00:00", mode = "single"},
		{entity_id = "automation.post_ride_dehumidifier", name = "Post-Ride Dehumidifier", state = "off", last_triggered = "", mode = "single"},
	]
	_update_pill()
	_rebuild_content()
	if snap_open:
		_open = true
		_slide = 1.0
		_phone.visible = true
		_position_phone()
		opened_changed.emit(true)


## Back to the rider's own music, meetings and automations.
func _end_demo() -> void:
	if not _demo:
		return
	_demo = false
	if meeting_ctrl != null:
		meeting_ctrl.end_demo()
	_audio_outputs = []
	if audio_out != null:
		_audio_outputs.assign(audio_out.devices.duplicate(true))
	_ha_automations = []
	if ha_api != null:
		_ha_automations.assign(ha_api.automations.duplicate(true))
	_sync_effective_playback()
	_rebuild_content()


func _process(delta: float) -> void:
	var target := 1.0 if _open else 0.0
	if not is_equal_approx(_slide, target):
		_slide = move_toward(_slide, target, delta * 5.2)
		_position_phone()
		_phone.visible = _slide > 0.01
	_pouch.visible = waterproof and _phone.visible
	if _phone.visible and _clock != null:
		var td := Time.get_time_dict_from_system()
		_clock.text = "%02d:%02d" % [int(td.hour), int(td.minute)]
	if _ha_feedback_t > 0.0:
		_ha_feedback_t = maxf(0.0, _ha_feedback_t - delta)
		if _ha_feedback_t == 0.0:
			_ha_triggered_id = ""
			if _app == 1:
				_rebuild_ha_list()
	if bool(_playback.get("active", false)) and bool(_playback.get("is_playing", false)):
		_progress_acc += delta * 1000.0
		if _progress_acc >= 500.0:
			var step_ms := int(_progress_acc)
			_progress_acc -= float(step_ms)
			var trk: Dictionary = _playback.get("track", {})
			var dur := int(trk.get("duration_ms", 0))
			if dur > 0:
				_playback.progress_ms = mini(int(_playback.get("progress_ms", 0)) + step_ms, dur)
				_update_now_progress()


func _unhandled_input(event: InputEvent) -> void:
	if not _open:
		return
	if event.is_action_pressed("indora_pause"):      # not a gamepad's B: that changes gear in a ride
		close_phone()
		get_viewport().set_input_as_handled()


# --- UI Construction ------------------------------------------------------------

func _build_pill() -> void:
	_pill = PanelContainer.new()
	var sb := StyleBoxFlat.new()      # looks like the ride's cards (Ui.ride_box, which needs the whole game)
	sb.bg_color = Color(0.04, 0.047, 0.075, 0.8)
	sb.border_color = Color(1, 1, 1, 0.1)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 7
	sb.content_margin_bottom = 7
	_pill.add_theme_stylebox_override("panel", sb)
	_pill.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_pill.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_pill.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_pill.visible = false
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_pill.add_child(row)
	row.add_child(_lbl("♫", 16, ACCENT))
	_pill_label = _lbl("", 15, Color.WHITE)
	_pill_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_pill_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_pill_label)
	var btn := Button.new()
	btn.text = tr("PHONE_PILL_KEY")
	btn.add_theme_font_size_override("font_size", 13)
	btn.custom_minimum_size = Vector2(72, 26)
	btn.pressed.connect(open_phone)
	_sfx_wire(btn)
	row.add_child(btn)
	add_child(_pill)


func _build_phone() -> void:
	_phone = PanelContainer.new()
	var bezel := StyleBoxFlat.new()
	bezel.bg_color = Color(0.09, 0.095, 0.11, 0.98)
	bezel.border_color = Color(0.35, 0.37, 0.42, 0.78)
	bezel.set_border_width_all(2)
	bezel.set_corner_radius_all(34)
	bezel.set_content_margin_all(11)
	bezel.shadow_color = Color(0, 0, 0, 0.55)
	bezel.shadow_size = 24
	_phone.add_theme_stylebox_override("panel", bezel)
	_phone.custom_minimum_size = Vector2(PHONE_W, PHONE_H)
	_phone.size = Vector2(PHONE_W, PHONE_H)
	_phone.visible = false
	add_child(_phone)

	var screen := PanelContainer.new()
	var sc_box := StyleBoxFlat.new()
	sc_box.bg_color = BG_SCREEN
	sc_box.set_corner_radius_all(24)
	sc_box.content_margin_left = 14
	sc_box.content_margin_right = 14
	sc_box.content_margin_top = 10
	sc_box.content_margin_bottom = 10
	screen.add_theme_stylebox_override("panel", sc_box)
	_phone.add_child(screen)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 7)
	screen.add_child(root)

	# Phone status bar with Dynamic Island pill.
	var sbar := HBoxContainer.new()
	sbar.add_theme_constant_override("separation", 6)
	root.add_child(sbar)
	_clock = _lbl("12:00", 13, Color(0.92, 0.93, 0.95))
	_clock.add_theme_font_override("font", _bold())
	_clock.custom_minimum_size = Vector2(56, 0)
	sbar.add_child(_clock)
	var island_wrap := CenterContainer.new()
	island_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sbar.add_child(island_wrap)
	var island := PanelContainer.new()
	var isb := StyleBoxFlat.new()
	isb.bg_color = Color(0.02, 0.02, 0.025, 1.0)
	isb.set_corner_radius_all(9)
	island.add_theme_stylebox_override("panel", isb)
	island.custom_minimum_size = Vector2(88, 18)
	island_wrap.add_child(island)
	sbar.add_child(_lbl("5G  88%", 12, MUTED))
	var close_b := _icon_btn("✕", 26, Color(0.18, 0.19, 0.21))
	close_b.tooltip_text = tr("PHONE_CLOSE_TIP")
	close_b.pressed.connect(close_phone)
	sbar.add_child(close_b)

	# 3-app switcher pill: Music | Home | Meet
	var apps := HBoxContainer.new()
	apps.add_theme_constant_override("separation", 5)
	root.add_child(apps)
	var app_specs := [["♫ " + tr("PHONE_APP_MUSIC"), 0], ["⌂ " + tr("PHONE_APP_HOME"), 1], ["☎ " + tr("PHONE_APP_MEET"), 2]]
	for sp: Array in app_specs:
		var ab := Button.new()
		ab.text = str(sp[0])
		ab.toggle_mode = true
		ab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ab.custom_minimum_size = Vector2(0, 30)
		ab.add_theme_font_size_override("font_size", 12)
		ab.add_theme_font_override("font", _bold())
		ab.pressed.connect(select_app.bind(int(sp[1])))
		_sfx_wire(ab)
		apps.add_child(ab)
		_app_btns.append(ab)

	# Active app header row.
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 8)
	root.add_child(hdr)
	_app_title_lbl = _lbl("♫  " + tr("MUSIC_APP_TITLE"), 18, Color.WHITE)
	_app_title_lbl.add_theme_font_override("font", _bold())
	hdr.add_child(_app_title_lbl)
	_acct_lbl = _lbl("", 12, MUTED)
	_acct_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_acct_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_acct_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	hdr.add_child(_acct_lbl)
	var ref_b := _icon_btn("↻", 28, BG_CARD)
	ref_b.pressed.connect(_refresh_active_view)
	hdr.add_child(ref_b)

	# The pages of the Music app (hidden in the other apps).
	_music_tabs_row = HBoxContainer.new()
	_music_tabs_row.add_theme_constant_override("separation", 4)
	root.add_child(_music_tabs_row)
	var tab_keys := ["MUSIC_TAB_NOW", "MUSIC_TAB_DEVICES"]
	for i in tab_keys.size():
		var tb := Button.new()
		tb.text = tr(tab_keys[i])
		tb.toggle_mode = true
		tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tb.custom_minimum_size = Vector2(0, 30)
		tb.add_theme_font_size_override("font_size", 12)
		tb.pressed.connect(_select_tab.bind(i))
		_sfx_wire(tb)
		_music_tabs_row.add_child(tb)
		_tab_btns.append(tb)

	_err_lbl = _lbl("", 12, Color(1.0, 0.55, 0.45))
	_err_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_err_lbl.visible = false
	root.add_child(_err_lbl)

	# Main dynamic screen content.
	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 7)
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(_content)

	# Docked Mini Now-Playing bar (shown on the Devices page).
	_mini_bar = PanelContainer.new()
	var mb := StyleBoxFlat.new()
	mb.bg_color = Color(0.14, 0.15, 0.16, 0.98)
	mb.border_color = Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.4)
	mb.set_border_width_all(1)
	mb.set_corner_radius_all(12)
	mb.content_margin_left = 10
	mb.content_margin_right = 8
	mb.content_margin_top = 6
	mb.content_margin_bottom = 6
	_mini_bar.add_theme_stylebox_override("panel", mb)
	var mrow := HBoxContainer.new()
	mrow.add_theme_constant_override("separation", 6)
	_mini_bar.add_child(mrow)
	_mini_title = _lbl("", 13, Color.WHITE)
	_mini_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mini_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	mrow.add_child(_mini_title)
	_mini_play = _icon_btn("▶", 30, ACCENT, Color(0.08, 0.06, 0.03))
	_mini_play.pressed.connect(_on_toggle_play)
	mrow.add_child(_mini_play)
	var mnext := _icon_btn("⏭", 30, BG_CARD)
	mnext.pressed.connect(_on_next)
	mrow.add_child(mnext)
	_mini_bar.visible = false
	root.add_child(_mini_bar)

	# Home gesture bar at bottom of phone screen.
	var home_wrap := CenterContainer.new()
	var hbar := PanelContainer.new()
	var hsb := StyleBoxFlat.new()
	hsb.bg_color = Color(1, 1, 1, 0.28)
	hsb.set_corner_radius_all(3)
	hbar.add_theme_stylebox_override("panel", hsb)
	hbar.custom_minimum_size = Vector2(110, 5)
	home_wrap.add_child(hbar)
	root.add_child(home_wrap)

	_update_app_styles()
	_update_tab_styles()
	_rebuild_content()


func _position_phone() -> void:
	var eased := _slide * _slide * (3.0 - 2.0 * _slide)
	var vp := get_viewport_rect().size
	if vp.x < 10.0:
		vp = Vector2(1920, 1080)
	_phone.size = Vector2(PHONE_W, PHONE_H)
	var x := vp.x - PHONE_W - 28.0
	var y_open := vp.y - PHONE_H - 28.0
	var y_closed := vp.y + 40.0
	_phone.position = Vector2(x, lerpf(y_closed, y_open, eased))
	if _pouch:
		_pouch.position = _phone.position - Vector2(13, 40)
		_pouch.size = Vector2(PHONE_W, PHONE_H) + Vector2(26, 54)


# --- The waterproof pouch ----------------------------------------------------------

func _build_pouch() -> void:
	_pouch = Control.new()
	_pouch.mouse_filter = Control.MOUSE_FILTER_IGNORE      # touches go through the film
	_pouch.visible = false
	_pouch.draw.connect(_draw_pouch)
	add_child(_pouch)


func _draw_pouch() -> void:
	var r := Rect2(Vector2.ZERO, _pouch.size)
	var film := StyleBoxFlat.new()
	film.bg_color = Color(0.72, 0.88, 1.0, 0.05)
	film.border_color = Color(0.86, 0.95, 1.0, 0.5)
	film.set_border_width_all(3)
	film.set_corner_radius_all(30)
	_pouch.draw_style_box(film, r)
	var weld := film.duplicate() as StyleBoxFlat
	weld.bg_color = Color.TRANSPARENT
	weld.border_color = Color(0.86, 0.95, 1.0, 0.22)
	weld.set_border_width_all(1)
	weld.set_corner_radius_all(26)
	_pouch.draw_style_box(weld, r.grow(-7.0))
	# The folded seal with its clips, and the lanyard it hangs from.
	_pouch.draw_rect(Rect2(10, 8, r.size.x - 20, 24), Color(0.8, 0.92, 1.0, 0.14))
	for k in 3:
		_pouch.draw_line(Vector2(16, 13 + k * 7), Vector2(r.size.x - 16, 13 + k * 7), Color(0.9, 0.97, 1.0, 0.4), 1.5, true)
	var clip := StyleBoxFlat.new()
	clip.bg_color = Color(0.11, 0.13, 0.16, 0.96)
	clip.set_corner_radius_all(5)
	for x: float in [6.0, r.size.x - 28.0]:
		_pouch.draw_style_box(clip, Rect2(x, 3, 22, 34))
	_pouch.draw_arc(Vector2(r.size.x * 0.5, 8), 17.0, PI, TAU, 24, Color(1.0, 0.45, 0.1), 5.0, true)
	# Light on the film.
	var w := r.size.x
	var h := r.size.y
	_pouch.draw_colored_polygon(PackedVector2Array([Vector2(w * 0.08, h * 0.5), Vector2(w * 0.62, 40), Vector2(w * 0.75, 40), Vector2(w * 0.08, h * 0.63)]), Color(1, 1, 1, 0.045))
	_pouch.draw_colored_polygon(PackedVector2Array([Vector2(w * 0.55, h - 14), Vector2(w - 10, h * 0.58), Vector2(w - 10, h * 0.64), Vector2(w * 0.63, h - 14)]), Color(1, 1, 1, 0.035))
	# Drops, mostly round the edges where they do not hide anything.
	var rng := RandomNumberGenerator.new()
	rng.seed = 12
	for i in 34:
		var at := Vector2(rng.randf() * w, rng.randf_range(40.0, h - 6.0))
		if i % 4 != 0:
			at.x = rng.randf_range(3.0, 24.0) if i % 2 == 0 else w - rng.randf_range(3.0, 24.0)
		var size := rng.randf_range(1.6, 5.0)
		_pouch.draw_circle(at + Vector2(0.8, 1.2), size, Color(0, 0, 0, 0.22), true, -1.0, true)
		_pouch.draw_circle(at, size, Color(0.75, 0.9, 1.0, 0.16), true, -1.0, true)
		_pouch.draw_circle(at - Vector2(size, size) * 0.3, size * 0.32, Color(1, 1, 1, 0.75), true, -1.0, true)


func _icon_btn(txt: String, sz: int, bg: Color, fg := Color.WHITE) -> Button:
	var b := Button.new()
	b.text = txt
	b.custom_minimum_size = Vector2(sz, sz)
	b.add_theme_font_size_override("font_size", maxi(12, sz / 2))
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(sz / 2)
	s.set_content_margin_all(2)
	b.add_theme_stylebox_override("normal", s)
	var sh := s.duplicate() as StyleBoxFlat
	sh.bg_color = bg.lightened(0.14)
	b.add_theme_stylebox_override("hover", sh)
	b.add_theme_color_override("font_color", fg)
	b.add_theme_color_override("font_hover_color", fg)
	_sfx_wire(b)
	return b


func _update_app_styles() -> void:
	for i in _app_btns.size():
		var active := i == _app
		_app_btns[i].button_pressed = active
		var accent := MEET_PURPLE if i == 2 else (HA_BLUE if i == 1 else ACCENT)
		var accent_hi := MEET_PURPLE_HI if i == 2 else (HA_BLUE_HI if i == 1 else ACCENT_HI)
		var s := StyleBoxFlat.new()
		s.bg_color = accent if active else Color(0.11, 0.115, 0.13, 0.96)
		s.set_corner_radius_all(12)
		s.content_margin_left = 6
		s.content_margin_right = 6
		s.content_margin_top = 4
		s.content_margin_bottom = 4
		_app_btns[i].add_theme_stylebox_override("normal", s)
		_app_btns[i].add_theme_stylebox_override("pressed", s)
		var sh := s.duplicate() as StyleBoxFlat
		sh.bg_color = accent_hi if active else BG_CARD_HOVER
		_app_btns[i].add_theme_stylebox_override("hover", sh)
		var fc := Color(0.05, 0.06, 0.08) if active else Color(0.84, 0.86, 0.90)
		_app_btns[i].add_theme_color_override("font_color", fc)
		_app_btns[i].add_theme_color_override("font_pressed_color", fc)
		_app_btns[i].add_theme_color_override("font_hover_color", fc)
	if _music_tabs_row != null:
		_music_tabs_row.visible = _app == 0


func _select_tab(i: int) -> void:
	_tab = i
	_update_app_styles()
	_update_tab_styles()
	_rebuild_content()
	_refresh_active_view()


func _update_tab_styles() -> void:
	for i in _tab_btns.size():
		var active := i == _tab
		_tab_btns[i].button_pressed = active
		var s := StyleBoxFlat.new()
		s.bg_color = ACCENT if active else BG_CARD
		s.set_corner_radius_all(12)
		s.content_margin_left = 4
		s.content_margin_right = 4
		s.content_margin_top = 4
		s.content_margin_bottom = 4
		_tab_btns[i].add_theme_stylebox_override("normal", s)
		_tab_btns[i].add_theme_stylebox_override("pressed", s)
		var sh := s.duplicate() as StyleBoxFlat
		sh.bg_color = ACCENT_HI if active else BG_CARD_HOVER
		_tab_btns[i].add_theme_stylebox_override("hover", sh)
		var fc := Color(0.08, 0.06, 0.03) if active else Color(0.88, 0.90, 0.92)
		_tab_btns[i].add_theme_color_override("font_color", fc)
		_tab_btns[i].add_theme_color_override("font_pressed_color", fc)
		_tab_btns[i].add_theme_color_override("font_hover_color", fc)


func _set_error(msg: String) -> void:
	_status_msg = msg
	if _err_lbl != null:
		_err_lbl.text = msg
		_err_lbl.visible = msg != ""


# --- View Builders --------------------------------------------------------------

func _rebuild_content() -> void:
	if _app == 2 and _meet_view != null and _meet_view.demo == _demo:
		_update_meet_header()
		_meet_view.rebuild()      # the same page: somebody may be typing on it
		return
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	_ha_search_edit = null
	_ha_list_box = null
	_ha_mqtt_lbl = null
	_meet_view = null
	_now_art = null
	_now_art_fallback = null
	_now_title = null
	_now_artist = null
	_now_album = null
	_now_prog = null
	_now_time_l = null
	_now_time_r = null
	_now_play_btn = null
	_now_dev_btn = null
	_now_vol = null
	_now_vol_row = null
	_dev_list_box = null

	if _music_tabs_row != null:
		_music_tabs_row.visible = _app == 0

	if _app == 1:
		if _app_title_lbl != null:
			_app_title_lbl.text = "⌂  " + tr("HA_APP_TITLE")
		_update_ha_header_status()
		_build_ha_app()
		_update_mini_bar()
		return

	if _app == 2:
		if _app_title_lbl != null:
			_app_title_lbl.text = "☎  " + tr("MEET_APP_TITLE")
		_update_meet_header()
		_meet_view = PhoneMeetApp.new()
		_meet_view.ctrl = meeting_ctrl
		_meet_view.cal = meeting_cal
		if _demo:
			_meet_view.enable_demo_meetings()
		_meet_view.open_settings_requested.connect(func() -> void:
			close_phone()
			open_settings_requested.emit(TAB_MEET_SETTINGS))
		_meet_view.screenshare_requested.connect(func() -> void:
			toggle_screenshare_requested.emit())
		_content.add_child(_meet_view)
		_meet_view.rebuild()
		_update_mini_bar()
		return

	if _app_title_lbl != null:
		_app_title_lbl.text = "♫  " + tr("MUSIC_APP_TITLE")

	if _acct_lbl != null:
		if _demo:
			_acct_lbl.text = tr("PHONE_DEMO_BADGE")
			_acct_lbl.add_theme_color_override("font_color", ACCENT)
		elif sys_media != null and sys_media.is_available():
			_acct_lbl.text = tr("MUSIC_SOURCE_SYSTEM") % sys_media.backend_name()
			_acct_lbl.add_theme_color_override("font_color", ACCENT)
		else:
			_acct_lbl.text = tr("MUSIC_SYSTEM_OFF")
			_acct_lbl.add_theme_color_override("font_color", MUTED)
	if _tab == TAB_DEVICES:
		_build_devices_tab()
	else:
		_build_now_tab()
	_update_mini_bar()


func _update_meet_header() -> void:
	if _demo:
		_acct_lbl.text = tr("MEET_DEMO_BADGE")
		_acct_lbl.add_theme_color_override("font_color", MEET_PURPLE_HI)
	elif meeting_ctrl != null and bool(meeting_ctrl.state.get("in_meeting", false)):
		_acct_lbl.text = "● " + tr("MEET_STATUS_IN_CALL")
		_acct_lbl.add_theme_color_override("font_color", GOOD_GREEN)
	else:
		_acct_lbl.text = tr("MEET_TEAMS_TAG")
		_acct_lbl.add_theme_color_override("font_color", MUTED)


func _build_now_tab() -> void:
	# Uncropped album artwork with an 8 px corner radius.
	var art_center := CenterContainer.new()
	_content.add_child(art_center)
	var art_wrap := PanelContainer.new()
	var asb := StyleBoxFlat.new()
	asb.bg_color = Color(0.11, 0.12, 0.14)
	asb.set_corner_radius_all(8)
	asb.set_content_margin_all(0)
	art_wrap.add_theme_stylebox_override("panel", asb)
	art_wrap.custom_minimum_size = Vector2(180, 180)
	art_wrap.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	art_center.add_child(art_wrap)
	_now_art = TextureRect.new()
	_now_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_now_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_now_art.custom_minimum_size = Vector2(180, 180)
	_now_art.visible = _art_tex != null
	if _art_tex != null:
		_now_art.texture = _art_tex
	art_wrap.add_child(_now_art)
	_now_art_fallback = PanelContainer.new()
	_now_art_fallback.add_theme_stylebox_override("panel", asb)
	_now_art_fallback.custom_minimum_size = Vector2(180, 180)
	_now_art_fallback.visible = _art_tex == null
	var fb_v := VBoxContainer.new()
	fb_v.alignment = BoxContainer.ALIGNMENT_CENTER
	fb_v.add_child(_lbl("♫", 62, ACCENT, HORIZONTAL_ALIGNMENT_CENTER))
	_now_art_fallback.add_child(fb_v)
	art_wrap.add_child(_now_art_fallback)

	_now_title = _lbl("", 18, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	_now_title.add_theme_font_override("font", _bold())
	_now_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_content.add_child(_now_title)
	_now_artist = _lbl("", 14, Color(0.76, 0.78, 0.80), HORIZONTAL_ALIGNMENT_CENTER)
	_now_artist.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_content.add_child(_now_artist)
	_now_album = _lbl("", 12, MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	_now_album.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_content.add_child(_now_album)

	# Progress bar + timestamps.
	_now_prog = ProgressBar.new()
	_now_prog.show_percentage = false
	_now_prog.custom_minimum_size = Vector2(0, 7)
	var pbg := StyleBoxFlat.new()
	pbg.bg_color = Color(1, 1, 1, 0.14)
	pbg.set_corner_radius_all(3)
	var pfg := StyleBoxFlat.new()
	pfg.bg_color = ACCENT
	pfg.set_corner_radius_all(3)
	_now_prog.add_theme_stylebox_override("background", pbg)
	_now_prog.add_theme_stylebox_override("fill", pfg)
	_content.add_child(_now_prog)

	var trow := HBoxContainer.new()
	_now_time_l = _lbl("0:00", 12, MUTED)
	_now_time_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_now_time_r = _lbl("0:00", 12, MUTED, HORIZONTAL_ALIGNMENT_RIGHT)
	trow.add_child(_now_time_l)
	trow.add_child(_now_time_r)
	_content.add_child(trow)

	# Transport controls: Prev / Play-Pause / Next.
	var ctrl := HBoxContainer.new()
	ctrl.alignment = BoxContainer.ALIGNMENT_CENTER
	ctrl.add_theme_constant_override("separation", 22)
	_content.add_child(ctrl)
	var prev_b := _icon_btn("⏮", 44, BG_CARD)
	prev_b.pressed.connect(_on_prev)
	ctrl.add_child(prev_b)
	_now_play_btn = _icon_btn("▶", 54, ACCENT, Color(0.08, 0.06, 0.03))
	_now_play_btn.pressed.connect(_on_toggle_play)
	ctrl.add_child(_now_play_btn)
	var next_b := _icon_btn("⏭", 44, BG_CARD)
	next_b.pressed.connect(_on_next)
	ctrl.add_child(next_b)

	# Volume slider, for players that tell their volume.
	var vrow := HBoxContainer.new()
	_now_vol_row = vrow
	vrow.add_theme_constant_override("separation", 10)
	vrow.add_child(_lbl("🔊", 15, MUTED))
	_now_vol = HSlider.new()
	_now_vol.min_value = 0.0
	_now_vol.max_value = 100.0
	_now_vol.step = 5.0
	_now_vol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_now_vol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_now_vol.drag_started.connect(func() -> void: _vol_busy = true)
	_now_vol.drag_ended.connect(func(changed: bool) -> void:
		_vol_busy = false
		if changed:
			_on_volume(roundi(_now_vol.value)))
	vrow.add_child(_now_vol)
	_content.add_child(vrow)

	# Active player/device pill.
	_now_dev_btn = Button.new()
	_now_dev_btn.custom_minimum_size = Vector2(0, 32)
	_now_dev_btn.add_theme_font_size_override("font_size", 13)
	_now_dev_btn.pressed.connect(_select_tab.bind(TAB_DEVICES))
	_sfx_wire(_now_dev_btn)
	_content.add_child(_now_dev_btn)

	_populate_now_tab()


func _populate_now_tab() -> void:
	if _now_title == null:
		return
	var active := bool(_playback.get("active", false))
	var playing := bool(_playback.get("is_playing", false))
	var trk: Dictionary = _playback.get("track", {}) if _playback.get("track") is Dictionary else {}
	var vol := int(_playback.get("volume", -1))
	_now_vol_row.visible = vol >= 0
	if not active or trk.is_empty():
		_now_title.text = tr("MUSIC_NOTHING_PLAYING")
		_now_artist.text = tr("MUSIC_SYSTEM_HINT")
		_now_album.text = ""
		_now_play_btn.text = "▶"
		_now_dev_btn.text = "🎧 " + tr("MUSIC_NO_PLAYER")
		_now_prog.value = 0.0
		_now_time_l.text = "0:00"
		_now_time_r.text = "0:00"
		_art_url = ""
		_show_cover(null)
		return
	_now_title.text = str(trk.get("name", ""))
	_now_artist.text = str(trk.get("artist", ""))
	_now_album.text = str(trk.get("album", ""))
	_now_play_btn.text = "⏸" if playing else "▶"
	var dev_n := str(_playback.get("device_name", ""))
	_now_dev_btn.text = "🎧 " + (dev_n if dev_n != "" else tr("MUSIC_NO_PLAYER"))
	if not _vol_busy and vol >= 0:
		_now_vol.set_value_no_signal(float(vol))
	_update_now_progress()
	var img_url := str(trk.get("image", ""))
	if img_url != "" and img_url != _art_url and not _demo:
		_art_url = img_url
		_load_cover(img_url)
	elif img_url == "":
		_art_url = ""
		_art_tex = null
	_show_cover(_art_tex)


func _load_cover(url: String) -> void:
	var tex: ImageTexture = await sys_media.load_cover(url) if sys_media != null else null
	if url == _art_url:
		_show_cover(tex)


func _show_cover(tex: Texture2D) -> void:
	_art_tex = tex
	if _now_art != null and is_instance_valid(_now_art):
		_now_art.texture = tex
		_now_art.visible = tex != null
	if _now_art_fallback != null and is_instance_valid(_now_art_fallback):
		_now_art_fallback.visible = tex == null


func _update_now_progress() -> void:
	if _now_prog == null:
		return
	var trk: Dictionary = _playback.get("track", {}) if _playback.get("track") is Dictionary else {}
	var dur := maxi(1, int(trk.get("duration_ms", 0)))
	var pos := clampi(int(_playback.get("progress_ms", 0)), 0, dur)
	_now_prog.max_value = float(dur)
	_now_prog.value = float(pos)
	_now_time_l.text = _fmt_dur(float(pos) / 1000.0)
	_now_time_r.text = _fmt_dur(float(dur) / 1000.0)


func _build_devices_tab() -> void:
	_dev_list_box = _make_scroll_list()
	_rebuild_device_list()


## Fills the list again, scrolled to the same place.
func _rebuild_device_list() -> void:
	var list := _dev_list_box
	if list == null:
		return
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	list.add_child(_lbl(tr("MUSIC_AUDIO_OUTPUT_CAP").to_upper(), 12, MUTED))
	for d: Dictionary in _audio_outputs:
		var active := bool(d.get("is_active", false))
		var sub := "%s · %s" % [_audio_kind_label(str(d.get("kind", "Output"))), _audio_scope_label(str(d.get("scope", "system")))]
		var b := _card_button(("● " if active else "○ ") + str(d.name), sub, active)
		b.pressed.connect(_select_audio_output.bind(d))
		list.add_child(b)
	if _audio_outputs.is_empty():
		list.add_child(_lbl(tr("MUSIC_AUDIO_OUTPUT_EMPTY"), 13, MUTED))
	_listed_players = sys_media.players if sys_media != null else [] as Array[Dictionary]
	if not _listed_players.is_empty():
		list.add_child(_lbl(tr("MUSIC_PLAYERS_CAP").to_upper(), 12, MUTED))
		for p: Dictionary in _listed_players:
			var active := bool(p.get("is_active", false))
			var sub := sys_media.backend_name()
			if int(p.volume) >= 0:
				sub += " · %d %%" % int(p.volume)
			var b := _card_button(("● " if active else "○ ") + str(p.name), sub, active)
			b.pressed.connect(_select_player.bind(p))
			list.add_child(b)
	var settings_b := Button.new()
	settings_b.text = tr("MUSIC_OPEN_SETTINGS")
	settings_b.custom_minimum_size = Vector2(0, 36)
	settings_b.add_theme_font_size_override("font_size", 13)
	settings_b.pressed.connect(func() -> void:
		close_phone()
		open_settings_requested.emit(TAB_MUSIC_SETTINGS))
	_sfx_wire(settings_b)
	list.add_child(settings_b)


func _make_scroll_list() -> VBoxContainer:
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_content.add_child(sc)
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 6)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(list)
	return list


func _card_button(title: String, subtitle: String, highlight := false) -> Button:
	var b := Button.new()
	b.text = "%s\n%s" % [title, subtitle] if subtitle != "" else title
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.custom_minimum_size = Vector2(0, 48)
	b.add_theme_font_size_override("font_size", 13)
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.22, 0.18, 0.10, 0.96) if highlight else BG_CARD
	s.set_corner_radius_all(10)
	s.content_margin_left = 12
	s.content_margin_right = 10
	s.content_margin_top = 6
	s.content_margin_bottom = 6
	b.add_theme_stylebox_override("normal", s)
	var sh := s.duplicate() as StyleBoxFlat
	sh.bg_color = BG_CARD_HOVER
	b.add_theme_stylebox_override("hover", sh)
	b.add_theme_color_override("font_color", ACCENT_HI if highlight else Color.WHITE)
	_sfx_wire(b)
	return b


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


static func _fmt_dur(sec: float) -> String:
	var s := maxi(0, int(sec))
	return "%d:%02d" % [s / 60, s % 60]


func _sfx_play(sound_name: String) -> void:
	var sfx := get_node_or_null("/root/Sfx")
	if sfx != null:
		sfx.call("play", sound_name)


func _sfx_wire(c: Control) -> void:
	var sfx := get_node_or_null("/root/Sfx")
	if sfx != null:
		sfx.call("wire", c)


func _update_mini_bar() -> void:
	var active := bool(_playback.get("active", false))
	var trk: Dictionary = _playback.get("track", {}) if _playback.get("track") is Dictionary else {}
	_mini_bar.visible = _app == 0 and _tab != TAB_NOW and active and not trk.is_empty()
	if _mini_bar.visible:
		_mini_title.text = "%s · %s" % [str(trk.get("name", "")), str(trk.get("artist", ""))]
		_mini_play.text = "⏸" if bool(_playback.get("is_playing", false)) else "▶"


## The song stands on the card bottom right: as wide, as far from the right `edge`, and
## `above` units over the lower one.
func place_pill(edge: float, width: float, above: float) -> void:
	_pill.offset_left = -edge - width
	_pill.offset_right = -edge
	_pill.offset_top = -above
	_pill.offset_bottom = -above


func _update_pill() -> void:
	if _pill == null:
		return
	if _open:
		_pill.visible = false
		return
	var trk: Dictionary = _playback.get("track", {}) if _playback.get("track") is Dictionary else {}
	if bool(_playback.get("active", false)) and not trk.is_empty():
		_pill_label.text = "%s · %s" % [str(trk.get("name", "")), str(trk.get("artist", ""))]
		_pill.visible = true
	else:
		_pill.visible = false


# --- Source Sync & Actions ------------------------------------------------------

func _sync_effective_playback() -> void:
	if _demo:
		return
	if sys_media != null and sys_media.is_available() and bool(sys_media.playback.get("active", false)):
		_playback = sys_media.playback.duplicate(true)
	else:
		_playback = {active = false, is_playing = false}


func _on_system_playback(_st: Dictionary) -> void:
	if _demo:
		return
	_sync_effective_playback()
	_progress_acc = 0.0
	_update_pill()
	_update_mini_bar()
	if _app == 0:
		if _tab == TAB_NOW:
			_populate_now_tab()
		elif _tab == TAB_DEVICES and sys_media.players != _listed_players:
			_rebuild_device_list()


func _refresh_active_view() -> void:
	_set_error("")
	if _app == 1:
		if _demo:
			_rebuild_content()
			return
		if ha_api == null or not ha_api.is_configured() or _ha_list_box == null:
			_rebuild_content()
		if ha_api == null or not ha_api.is_configured():
			return
		var rh := await ha_api.fetch_automations()      # and the list with it
		if not bool(rh.ok) and _app == 1:
			_set_error(str(rh.error))
			_update_ha_header_status()
		return
	if _app == 2:
		if not _demo:
			if meeting_ctrl != null:
				meeting_ctrl.query_state()
			if meeting_cal != null:
				await meeting_cal.refresh()
		if _app == 2:      # still on this page
			_rebuild_content()
		return
	if _demo:
		_rebuild_content()
		return
	if sys_media != null and sys_media.is_available():
		sys_media.request_refresh()
	if _tab == TAB_DEVICES and audio_out != null and audio_out.is_available():
		audio_out.request_refresh()
	_rebuild_content()


func _on_toggle_play() -> void:
	if not _demo:
		if sys_media == null or not sys_media.is_available():
			return
		sys_media.toggle_play()
	_playback.is_playing = not bool(_playback.get("is_playing", false))
	_populate_now_tab()
	_update_mini_bar()


func _on_next() -> void:
	if _demo:
		_cycle_demo_track(1)
	elif sys_media != null and sys_media.is_available():
		sys_media.next_track()


func _on_prev() -> void:
	if _demo:
		_cycle_demo_track(-1)
	elif sys_media != null and sys_media.is_available():
		sys_media.previous_track()


func _cycle_demo_track(delta_i: int) -> void:
	_playback.track = _demo_tracks[posmod(_demo_tracks.find(_playback.track) + delta_i, _demo_tracks.size())]
	_playback.progress_ms = 0
	_playback.is_playing = true
	_populate_now_tab()
	_update_mini_bar()
	_update_pill()


func _on_volume(pct: int) -> void:
	_playback.volume = pct
	if not _demo and sys_media != null and sys_media.is_available():
		sys_media.set_volume(pct)


func _select_player(player: Dictionary) -> void:
	_set_error("")
	if sys_media != null:
		sys_media.select_player(str(player.id))
		_rebuild_device_list()


func _select_audio_output(dev: Dictionary) -> void:
	_set_error("")
	if _demo:
		for d: Dictionary in _audio_outputs:
			d.is_active = str(d.id) == str(dev.id)
		_rebuild_device_list()
		return
	if audio_out != null:
		audio_out.select_device(str(dev.id))


func _on_audio_outputs_updated(items: Array) -> void:
	if _demo:
		return
	_audio_outputs = []
	for d: Variant in items:
		if d is Dictionary:
			_audio_outputs.append((d as Dictionary).duplicate())
	_rebuild_device_list()


func _on_audio_output_error(msg: String) -> void:
	if _app == 0 and _tab == TAB_DEVICES:
		_set_error(msg)


func _audio_kind_label(kind: String) -> String:
	match kind:
		"Speaker": return tr("MUSIC_AUDIO_KIND_SPEAKER")
		"Bluetooth": return tr("MUSIC_AUDIO_KIND_BLUETOOTH")
		"Headphones": return tr("MUSIC_AUDIO_KIND_HEADPHONES")
		"HDMI": return tr("MUSIC_AUDIO_KIND_HDMI")
		"USB": return tr("MUSIC_AUDIO_KIND_USB")
		_: return tr("MUSIC_AUDIO_KIND_OUTPUT")


func _audio_scope_label(scope: String) -> String:
	return tr("MUSIC_AUDIO_SCOPE_GAME") if scope == "game" else tr("MUSIC_AUDIO_SCOPE_SYSTEM")


# --- Home Assistant App ---------------------------------------------------------

func _update_ha_header_status() -> void:
	if _acct_lbl == null:
		return
	if _demo:
		_acct_lbl.text = tr("HA_DEMO_BADGE")
		_acct_lbl.add_theme_color_override("font_color", HA_BLUE)
	elif ha_api != null and ha_api.connected:
		_acct_lbl.text = "● " + (tr("HA_COUNT_SHORT") % _ha_automations.size())
		_acct_lbl.add_theme_color_override("font_color", GOOD_GREEN)
	elif ha_api != null and ha_api.is_configured():
		_acct_lbl.text = "○ " + tr("HA_STATUS_CONFIGURED")
		_acct_lbl.add_theme_color_override("font_color", ACCENT)
	else:
		_acct_lbl.text = "○ " + tr("HA_STATUS_OFF")
		_acct_lbl.add_theme_color_override("font_color", MUTED)


func _build_ha_app() -> void:
	# Compact MQTT telemetry status pill (always visible at top of Home app).
	var mcard := PanelContainer.new()
	var msb := StyleBoxFlat.new()
	msb.bg_color = Color(0.10, 0.12, 0.15, 0.96)
	msb.border_color = Color(HA_BLUE.r, HA_BLUE.g, HA_BLUE.b, 0.35)
	msb.set_border_width_all(1)
	msb.set_corner_radius_all(10)
	msb.content_margin_left = 10
	msb.content_margin_right = 10
	msb.content_margin_top = 6
	msb.content_margin_bottom = 6
	mcard.add_theme_stylebox_override("panel", msb)
	var mrow := HBoxContainer.new()
	mrow.add_theme_constant_override("separation", 8)
	mcard.add_child(mrow)
	_ha_mqtt_lbl = _lbl("", 12, MUTED)
	_ha_mqtt_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ha_mqtt_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	mrow.add_child(_ha_mqtt_lbl)
	var cfg_mini := Button.new()
	cfg_mini.text = "⚙"
	cfg_mini.custom_minimum_size = Vector2(26, 24)
	cfg_mini.add_theme_font_size_override("font_size", 13)
	cfg_mini.tooltip_text = tr("HA_OPEN_SETTINGS")
	cfg_mini.pressed.connect(func() -> void:
		close_phone()
		open_settings_requested.emit(TAB_HA_SETTINGS))
	_sfx_wire(cfg_mini)
	mrow.add_child(cfg_mini)
	_content.add_child(mcard)
	_refresh_ha_mqtt_pill()

	if not _demo and (ha_api == null or not ha_api.is_configured()):
		_build_ha_setup_prompt()
		return

	# Live filter input for automations.
	_ha_search_edit = LineEdit.new()
	_ha_search_edit.text = _ha_filter
	_ha_search_edit.placeholder_text = tr("HA_FILTER_HINT")
	_ha_search_edit.custom_minimum_size = Vector2(0, 34)
	_ha_search_edit.text_changed.connect(func(t: String) -> void:
		_ha_filter = t
		_rebuild_ha_list())
	_ha_search_edit.gui_input.connect(func(ev: InputEvent) -> void:
		if ev.is_action_pressed("ui_cancel") or ev.is_action_pressed("indora_pause"):
			_ha_search_edit.release_focus()
			accept_event())
	_content.add_child(_ha_search_edit)

	var cap := _lbl(tr("HA_AUTOMATIONS_CAP").to_upper(), 11, MUTED)
	_content.add_child(cap)
	_ha_list_box = _make_scroll_list()
	_rebuild_ha_list()


func _refresh_ha_mqtt_pill() -> void:
	if _ha_mqtt_lbl == null or not is_instance_valid(_ha_mqtt_lbl):
		return
	if _demo:
		_ha_mqtt_lbl.text = "MQTT  ●  " + tr("HA_MQTT_DEMO_BADGE")
		_ha_mqtt_lbl.add_theme_color_override("font_color", GOOD_GREEN)
	elif ha_mqtt != null and ha_mqtt.is_streaming():
		_ha_mqtt_lbl.text = "MQTT  ●  " + (tr("HA_MQTT_STREAMING") % ha_mqtt.state_topic())
		_ha_mqtt_lbl.add_theme_color_override("font_color", GOOD_GREEN)
	elif ha_mqtt != null and ha_mqtt.enabled:
		_ha_mqtt_lbl.text = "MQTT  ○  " + ha_mqtt.status_text()
		_ha_mqtt_lbl.add_theme_color_override("font_color", ACCENT)
	else:
		_ha_mqtt_lbl.text = "MQTT  ○  " + tr("HA_MQTT_OFF")
		_ha_mqtt_lbl.add_theme_color_override("font_color", MUTED)


func _build_ha_setup_prompt() -> void:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = BG_CARD
	sb.set_corner_radius_all(16)
	sb.set_content_margin_all(18)
	card.add_theme_stylebox_override("panel", sb)
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content.add_child(card)
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 12)
	card.add_child(v)
	v.add_child(_lbl("⌂", 44, HA_BLUE, HORIZONTAL_ALIGNMENT_CENTER))
	var h := _lbl(tr("HA_PHONE_SETUP_TITLE"), 18, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)
	h.add_theme_font_override("font", _bold())
	v.add_child(h)
	var body := _lbl(tr("HA_PHONE_SETUP_DESC"), 13, MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(body)
	var open_set := Button.new()
	open_set.text = tr("HA_OPEN_SETTINGS")
	open_set.custom_minimum_size = Vector2(0, 42)
	open_set.add_theme_font_size_override("font_size", 14)
	var gs := StyleBoxFlat.new()
	gs.bg_color = HA_BLUE
	gs.set_corner_radius_all(21)
	open_set.add_theme_stylebox_override("normal", gs)
	var gsh := gs.duplicate() as StyleBoxFlat
	gsh.bg_color = HA_BLUE_HI
	open_set.add_theme_stylebox_override("hover", gsh)
	open_set.add_theme_color_override("font_color", Color(0.04, 0.06, 0.09))
	open_set.add_theme_color_override("font_hover_color", Color(0.04, 0.06, 0.09))
	open_set.add_theme_font_override("font", _bold())
	open_set.pressed.connect(func() -> void:
		close_phone()
		open_settings_requested.emit(TAB_HA_SETTINGS))
	_sfx_wire(open_set)
	v.add_child(open_set)
	var demo_b := Button.new()
	demo_b.text = tr("PHONE_TRY_DEMO")
	demo_b.custom_minimum_size = Vector2(0, 36)
	demo_b.add_theme_font_size_override("font_size", 13)
	demo_b.pressed.connect(func() -> void: enable_demo_mode(false))
	_sfx_wire(demo_b)
	v.add_child(demo_b)


func _rebuild_ha_list() -> void:
	if _ha_list_box == null or not is_instance_valid(_ha_list_box):
		return
	for c in _ha_list_box.get_children():
		_ha_list_box.remove_child(c)
		c.queue_free()
	var items := filtered_ha_automations()
	if _ha_automations.is_empty():
		_ha_list_box.add_child(_lbl(tr("HA_NO_AUTOMATIONS"), 13, MUTED))
		return
	if items.is_empty():
		_ha_list_box.add_child(_lbl(tr("HA_NO_MATCH"), 13, MUTED))
		return
	for a: Dictionary in items:
		_ha_list_box.add_child(_ha_card(a))


func filtered_ha_automations() -> Array[Dictionary]:
	var q := _ha_filter.strip_edges().to_lower()
	if q == "":
		return _ha_automations
	var out: Array[Dictionary] = []
	for a: Dictionary in _ha_automations:
		if str(a.get("name", "")).to_lower().contains(q) or str(a.get("entity_id", "")).to_lower().contains(q):
			out.append(a)
	return out


func _ha_card(a: Dictionary) -> PanelContainer:
	var eid := str(a.get("entity_id", ""))
	var is_on := str(a.get("state", "off")) == "on"
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.145, 0.175, 0.96) if is_on else BG_CARD
	sb.border_color = Color(HA_BLUE.r, HA_BLUE.g, HA_BLUE.b, 0.42) if is_on else Color(1, 1, 1, 0.08)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(11)
	sb.content_margin_left = 10
	sb.content_margin_right = 8
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	card.add_theme_stylebox_override("panel", sb)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	card.add_child(row)

	var txt_col := VBoxContainer.new()
	txt_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	txt_col.add_theme_constant_override("separation", 2)
	row.add_child(txt_col)

	var name_lbl := _lbl(str(a.get("name", eid)), 13, Color.WHITE if is_on else Color(0.76, 0.78, 0.82))
	name_lbl.add_theme_font_override("font", _bold())
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	txt_col.add_child(name_lbl)

	var state_word := tr("HA_STATE_ON") if is_on else tr("HA_STATE_OFF")
	var last_s := _format_ha_time(str(a.get("last_triggered", "")))
	var sub := ("%s · %s" % [state_word, last_s]) if last_s != "" else state_word
	var sub_lbl := _lbl(sub, 11, HA_BLUE_HI if is_on else MUTED)
	sub_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	txt_col.add_child(sub_lbl)

	var tog := Button.new()
	tog.text = tr("HA_BTN_ON") if is_on else tr("HA_BTN_OFF")
	tog.custom_minimum_size = Vector2(46, 30)
	tog.add_theme_font_size_override("font_size", 11)
	tog.add_theme_font_override("font", _bold())
	var ts := StyleBoxFlat.new()
	ts.bg_color = HA_BLUE if is_on else Color(0.20, 0.21, 0.24)
	ts.set_corner_radius_all(8)
	tog.add_theme_stylebox_override("normal", ts)
	var tsh := ts.duplicate() as StyleBoxFlat
	tsh.bg_color = HA_BLUE_HI if is_on else Color(0.27, 0.28, 0.32)
	tog.add_theme_stylebox_override("hover", tsh)
	var tfc := Color(0.04, 0.06, 0.09) if is_on else Color(0.84, 0.86, 0.90)
	tog.add_theme_color_override("font_color", tfc)
	tog.add_theme_color_override("font_hover_color", tfc)
	tog.pressed.connect(_on_ha_toggle.bind(eid, not is_on))
	_sfx_wire(tog)
	row.add_child(tog)

	var just_ran := _ha_triggered_id == eid and _ha_feedback_t > 0.0
	var run_b := Button.new()
	run_b.text = "✓" if just_ran else "▶"
	run_b.tooltip_text = tr("HA_RUN_TIP")
	run_b.custom_minimum_size = Vector2(32, 30)
	run_b.add_theme_font_size_override("font_size", 12)
	var rs := StyleBoxFlat.new()
	rs.bg_color = GOOD_GREEN if just_ran else Color(0.18, 0.20, 0.23)
	rs.set_corner_radius_all(8)
	run_b.add_theme_stylebox_override("normal", rs)
	var rsh := rs.duplicate() as StyleBoxFlat
	rsh.bg_color = GOOD_GREEN.lightened(0.12) if just_ran else Color(0.26, 0.28, 0.32)
	run_b.add_theme_stylebox_override("hover", rsh)
	run_b.add_theme_color_override("font_color", Color(0.05, 0.08, 0.06) if just_ran else Color.WHITE)
	run_b.pressed.connect(_on_ha_trigger.bind(eid))
	_sfx_wire(run_b)
	row.add_child(run_b)
	return card


## When an automation ran last, on the clock of this computer. With the date if that was not today.
static func _format_ha_time(iso: String, now := int(Time.get_unix_time_from_system()), local := MeetingCalendar.local_offset()) -> String:
	var u := MeetingCalendar.parse_iso_unix(iso)
	if u <= 0:
		return ""
	var hm := MeetingCalendar.fmt_hm(u, local)
	if (u + local) / MeetingCalendar.DAY == (now + local) / MeetingCalendar.DAY:
		return hm
	var d := Time.get_datetime_dict_from_unix_time(u + local)
	return "%02d.%02d. %s" % [d.day, d.month, hm]


func _on_ha_toggle(entity_id: String, next_on: bool) -> void:
	_set_error("")
	if _demo:
		for a: Dictionary in _ha_automations:
			if str(a.entity_id) == entity_id:
				a.state = "on" if next_on else "off"
				break
		_rebuild_ha_list()
		return
	if ha_api == null:
		return
	var r := await ha_api.set_automation_enabled(entity_id, next_on)
	if not bool(r.ok):
		_set_error(str(r.error))
	else:
		_ha_automations = ha_api.automations.duplicate(true)
		_rebuild_ha_list()


func _on_ha_trigger(entity_id: String) -> void:
	_set_error("")
	if _demo:
		_ha_triggered_id = entity_id
		_ha_feedback_t = 1.6
		_rebuild_ha_list()
		return
	if ha_api == null:
		return
	var r := await ha_api.trigger_automation(entity_id)
	if not bool(r.ok):
		_set_error(str(r.error))
	else:
		_ha_triggered_id = entity_id
		_ha_feedback_t = 1.6
		_rebuild_ha_list()


func _on_ha_automations_updated(items: Array) -> void:
	if _demo:
		return
	var typed: Array[Dictionary] = []
	for it: Variant in items:
		if it is Dictionary:
			typed.append(it)
	_ha_automations = typed
	if _app == 1:
		_update_ha_header_status()
		_rebuild_ha_list()


func _on_ha_status_changed() -> void:
	if _app == 1:
		_update_ha_header_status()
		_refresh_ha_mqtt_pill()


func _on_meet_changed() -> void:
	if _app == 2:
		_rebuild_content()


func _on_meet_cal_updated(_items: Array) -> void:
	if _app == 2:
		_rebuild_content()
