# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideHud
extends CanvasLayer
## Ride HUD. Top: the numbers (RideBar), below them what your power would run and
## the meeting. Top left: trainer, mode, gear, fan. Top right: route map, whole lap
## and, online, who rides along. The bottom row, all of one height: left the route
## and the height profile ahead, in the middle the workout, right the lap with
## segment, partner and ghost. The song, the chat and the directions stand on it.

const EDGE := 24.0           # from every card to the edge of the screen
const GAP := 12.0            # between two cards
const ROW_HEIGHT := 168.0    # the bottom row: three events fit under the lap
const ROW_HEIGHT_PHONE := 120.0
const COLUMN := 250.0        # the cards in the upper corners
const SIDE := 394.0          # the cards beside the workout on a 16:9 screen: as wide as each other
const SIDE_LEAST := 300.0
const PROFILE_WIDEST := 660.0
const PROFILE_WIDEST_PHONE := 480.0
const EVENT_ROWS := 5
const EVENTS_WIDTH := 340.0  # a phone's card of events

var game: Node
var workout_panel: WorkoutPanel
var online_panel: OnlinePanel     # online rides: the chat, left
var online_card: OnlineCard       # and who rides along, right
var bar: RideBar
var screenshare_view: ScreenShareView
var ride_phone: RidePhone   # in-ride smartphone (Music, Home Assistant, Meetings), right; null on a phone
var _meet_pill: PanelContainer
var _meet_pill_lbl: Label
var _meet_flash := 0.0
var _meet_last_muted := false
var _turn_wrap: CenterContainer
var _turn_box: PanelContainer
var _turn_row: HBoxContainer
var _turn_warn: Label
var _turn_hint: Label
var _turn_sig := ""
var _analogy_pill: PanelContainer
var _analogy_icon: TextureRect
var _analogy_name: Label
var _analogy_id := ""
var _power_analogy := PowerAnalogy.new()
var _status: Label
var _status_dot: Panel
var _private: HBoxContainer       # the row that says that nobody else is here
var _shifter_status: HBoxContainer
var _fan_status: HBoxContainer
var _mode: Label
var _root: Control
var _gear_panel: PanelContainer
var _gear_val: Label
var _gear_detail_lbl: Label
var _gear_bar: Control
var _gear_num := VirtualGearing.DEFAULT_GEAR
var _gear_max := VirtualGearing.MAX_GEAR
var _gear_detail := ""
var _gear_flash := 0.0
var offer: RouteOffer          # "Anna now rides ...": ride along or stay
var _blink: ColorRect           # covers the picture when the rider is put somewhere else
var _banner: Label
var _banner_sub: Label
var _banner_t := 0.0
var _coach_wrap: CenterContainer
var coach_card: CoachCard
var _profile: Control
var _lap_card: Control
var _profile_box: PanelContainer
var _route_head: BoxContainer
var _route_name: Label
var _route_at: Label
var _lap_row: HBoxContainer      # a phone has no card for the lap: it stands with the route
var _lap: Label
var _lap_time: Label
var _best_lap: Label
var _map: Control
var _events: Array = []
var _fps: Label
var _hint: Label
var _touch_keys := true      # the phone's hint names the effort keys
var _loop: Control
var _loop_box: Control      # the whole lap under the map
var _waiting := false
var _wait: Label          # "start pedalling" until the first stroke
var _wait_t := 0.0
var _hint_t := 12.0
var _above_row := EDGE + ROW_HEIGHT + GAP      # from the lower edge to what stands on the bottom row
var _tick := 0.0
var _map_pts := PackedVector2Array()
var _map_rect := Rect2()
var _relief: Texture2D


func _ready() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = Ui.theme()
	add_child(root)
	_root = root
	if Mobile.active:
		Mobile.scale_layer(self, root)
		Mobile.grow_text(root, 1.0, 19)     # captions: at least 1.5 mm

	_blink = ColorRect.new()
	_blink.color = Color.BLACK
	_blink.set_anchors_preset(Control.PRESET_FULL_RECT)
	_blink.offset_left = -240.0       # a phone's display keeps clear of the camera cut-out, this does not
	_blink.offset_right = 240.0
	_blink.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_blink.visible = false
	root.add_child(_blink)
	_make_top(root)
	_make_status_card(root)

	# Route map, top right.
	var mp := _glass(Vector2(COLUMN, COLUMN))
	mp.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	mp.position = Vector2(-EDGE - COLUMN, EDGE)
	root.add_child(mp)
	_map = Control.new()
	_map.custom_minimum_size = Vector2(226, 226)
	_map.clip_contents = true
	_map.draw.connect(_draw_map)
	mp.add_child(_map)

	# The whole lap under the map, and below that who is around.
	var lap := _glass(Vector2(COLUMN, 84))
	lap.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	lap.position = Vector2(-EDGE - COLUMN, EDGE + COLUMN + GAP)
	root.add_child(lap)
	_loop_box = lap
	_loop = Control.new()
	_loop.custom_minimum_size = Vector2(226, 60)
	_loop.draw.connect(_draw_loop)
	lap.add_child(_loop)
	online_card = OnlineCard.new()
	online_card.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	online_card.position = Vector2(-EDGE - COLUMN, EDGE + COLUMN + GAP + 84.0 + GAP)
	online_card.visible = false
	root.add_child(online_card)

	# Height profile, bottom left.
	var pp := _glass(Vector2(SIDE_LEAST, 0))
	_profile_box = pp
	pp.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	pp.grow_vertical = Control.GROW_DIRECTION_BEGIN
	root.add_child(pp)
	var pv := VBoxContainer.new()
	pv.add_theme_constant_override("separation", 4)
	pp.add_child(pv)
	pv.add_child(_make_route_head())
	_profile = Control.new()
	_profile.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_profile.draw.connect(_draw_profile)
	pv.add_child(_profile)

	# The lap, and segment / partner / ghost, bottom right.
	var ip := _glass(Vector2(EVENTS_WIDTH if Mobile.active else 0.0, 0))
	_lap_card = ip
	ip.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	ip.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	ip.grow_vertical = Control.GROW_DIRECTION_BEGIN
	ip.offset_left = -EDGE - EVENTS_WIDTH
	ip.offset_right = -EDGE
	ip.visible = not Mobile.active
	root.add_child(ip)
	var events := Ui.vbox(4)
	ip.add_child(events)
	if not Mobile.active:
		events.add_child(_make_lap_head())
	for i in EVENT_ROWS:
		events.add_child(_make_event_row())

	online_panel = OnlinePanel.new()
	online_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	online_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	online_panel.offset_left = 156.0 if Mobile.active else EDGE     # phone: beside the ride buttons
	root.add_child(online_panel)

	workout_panel = WorkoutPanel.new()
	workout_panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	workout_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	workout_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	workout_panel.visible = false
	root.add_child(workout_panel)

	_banner = _label(36, Color.WHITE)
	_banner.add_theme_font_override("font", Ui.bold())
	_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_banner.position = Vector2(-700, 178)
	_banner.custom_minimum_size = Vector2(1400, 0)
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.visible = false
	root.add_child(_banner)
	_banner_sub = _label(22, Color(1.0, 0.85, 0.6))
	_banner_sub.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_banner_sub.position = Vector2(-700, 228)
	_banner_sub.custom_minimum_size = Vector2(1400, 0)
	_banner_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner_sub.visible = false
	root.add_child(_banner_sub)
	# A question for the group stands below the banner, where no thumb rests on a phone.
	var ask := CenterContainer.new()
	ask.set_anchors_preset(Control.PRESET_TOP_WIDE)
	ask.offset_top = 274
	ask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(ask)
	offer = RouteOffer.new()
	offer.accepted.connect(func() -> void: game._emit_ui_action("indora_follow"))
	ask.add_child(offer)

	_coach_wrap = CenterContainer.new()
	_coach_wrap.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_coach_wrap.offset_top = CoachCard.BASE_TOP
	_coach_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_coach_wrap)
	coach_card = CoachCard.new()
	coach_card.custom_minimum_size = Vector2(560 if Mobile.active else 660, 0)
	_coach_wrap.add_child(coach_card)
	_hint = _label(17, Ui.TEXT)
	_hint.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hint.offset_left = -400
	_hint.offset_right = 400
	_hint.custom_minimum_size = Vector2(800, 0)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.text = tr(Mobile.text_key("HUD_HINT"))
	root.add_child(_hint)
	for l: Label in [_banner, _banner_sub, _hint]:      # bare text: an edge that holds against snow and clouds
		l.add_theme_constant_override("outline_size", 8)
		l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.5))
	_wait = _label(30, Color.WHITE)
	_wait.add_theme_font_override("font", Ui.bold())
	_wait.set_anchors_preset(Control.PRESET_CENTER)
	_wait.position = Vector2(-500, -190)   # above the rider, below the banner
	_wait.add_theme_constant_override("outline_size", 8)
	_wait.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.45))
	_wait.custom_minimum_size = Vector2(1000, 0)
	_wait.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_wait.text = tr("HUD_PEDAL_TO_START")
	_wait.visible = false
	root.add_child(_wait)

	screenshare_view = ScreenShareView.new()
	root.add_child(screenshare_view)
	if not Mobile.active:       # a phone is held in the hand: it has no second phone to bring out
		ride_phone = RidePhone.new()
		root.add_child(ride_phone)

	# Semi-transparent junction turn-choice prompt (bottom-centre above workout panel).
	var turn_wrap := CenterContainer.new()
	turn_wrap.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	turn_wrap.grow_vertical = Control.GROW_DIRECTION_BEGIN
	turn_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(turn_wrap)
	_turn_wrap = turn_wrap
	_turn_box = PanelContainer.new()
	var tsb := Ui.box(Color(Ui.INK, 0.68), 16, 1, Color(1.0, 0.82, 0.35, 0.35))
	tsb.content_margin_left = 8 if Mobile.active else 18
	tsb.content_margin_right = tsb.content_margin_left
	tsb.content_margin_top = 8 if Mobile.active else 10
	tsb.content_margin_bottom = tsb.content_margin_top
	_turn_box.add_theme_stylebox_override("panel", tsb)
	_turn_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_turn_box.visible = false
	var tv := Ui.vbox(5)
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_turn_box.add_child(tv)
	_turn_row = Ui.hbox(14)
	_turn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_turn_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tv.add_child(_turn_row)
	_turn_warn = _label(14, Color(1.0, 0.72, 0.24))
	_turn_warn.add_theme_font_override("font", Ui.bold())
	_turn_warn.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_turn_warn.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_turn_warn.visible = false
	tv.add_child(_turn_warn)
	_turn_hint = _label(13, Color(1, 1, 1, 0.65))
	_turn_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_turn_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_turn_hint.text = tr("NAV_SWITCH_HINT")
	_turn_hint.visible = not Mobile.active      # no keys there: the directions are buttons
	tv.add_child(_turn_hint)
	turn_wrap.add_child(_turn_box)

	workout_panel.visibility_changed.connect(_place_bottom)
	root.resized.connect(_place_bottom)
	for card: Control in [workout_panel, _lap_card]:      # one that needs more room raises the whole row
		card.minimum_size_changed.connect(_place_bottom)
	_place_bottom()


## The keys belong to the ride: a button that was clicked on the display gives them back.
## A text field keeps them until it is left.
func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and not event.pressed:
		_free_keys.call_deferred()


func _free_keys() -> void:
	var c := get_viewport().gui_get_focus_owner()
	if c != null and is_ancestor_of(c) and not (c is LineEdit or c is TextEdit):
		c.release_focus()


func _glass(min_size: Vector2) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", Ui.ride_box())
	p.custom_minimum_size = min_size
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


## Short centred message; `sub` is an optional second line.
func show_banner(text: String, seconds := 4.0, sub := "") -> void:
	_banner.text = text
	_banner.visible = true
	_banner.modulate.a = 1.0
	_banner_sub.text = sub
	_banner_sub.visible = sub != ""
	_banner_sub.modulate.a = 1.0
	_banner_t = seconds


## Shows a live coach or commentator broadcast line on the HUD.
func show_coach_line(payload: Dictionary) -> void:
	if coach_card != null:
		coach_card.show_line(payload)


## Lets the picture come up from black: the rider is somewhere else at once.
func blink() -> void:
	_blink.visible = true
	_blink.modulate.a = 1.0
	var t := create_tween()
	t.tween_interval(0.1)
	t.tween_property(_blink, "modulate:a", 0.0, 0.5)
	t.tween_callback(func() -> void: _blink.visible = false)


## The line above the rider: "pedal to start", or what is missing.
func set_missing(on: bool) -> void:
	if on:
		_wait.text = tr(Mobile.text_key("HUD_NO_TRAINER"))
		_wait.visible = true
	elif _wait.text == tr(Mobile.text_key("HUD_NO_TRAINER")):
		_wait.text = tr("HUD_PEDAL_TO_START")
		_wait.visible = _waiting


func set_waiting(on: bool) -> void:
	_waiting = on
	_wait.visible = on
	_wait_t = 0.0


func show_hint() -> void:
	_hint_t = 10.0
	_hint.visible = true


func _process(delta: float) -> void:
	# Banners wait while a menu is open, so nothing shows through it.
	var in_menu: bool = game != null and game.menu != null and game.menu.is_open()
	_root.visible = not in_menu
	if _banner_t > 0.0:
		if not in_menu:
			_banner_t -= delta
		_banner.modulate.a = 0.0 if in_menu else clampf(_banner_t, 0.0, 1.0)
		_banner_sub.modulate.a = _banner.modulate.a
		if _banner_t <= 0.0:
			_banner.visible = false
			_banner_sub.visible = false
	if coach_card != null:
		coach_card.tick(delta, in_menu, _banner_t > 0.0 or (offer != null and offer.visible), _coach_wrap)
	if _hint_t > 0.0:
		_hint_t -= delta
		_hint.modulate.a = clampf(_hint_t, 0.0, 1.0)
		_hint.visible = _hint_t > 0.0 and not (_turn_box.visible and (Mobile.active or workout_panel.visible))
	if _wait.visible:
		_wait_t += delta
		_wait.modulate.a = 0.0 if in_menu else 0.8 + 0.2 * cos(_wait_t * 3.0)
	_fps.visible = Settings.show_fps
	if Settings.show_fps:
		_fps.text = "%d fps" % Engine.get_frames_per_second()
	if _gear_flash > 0.0:
		_gear_flash = maxf(0.0, _gear_flash - delta * 2.0)
		_gear_val.add_theme_color_override("font_color", Color.WHITE.lerp(Ui.ACCENT, _gear_flash))
		_gear_bar.queue_redraw()
	if _meet_flash > 0.0 and _meet_pill != null:
		_meet_flash = maxf(0.0, _meet_flash - delta * 2.5)
		_meet_pill.scale = Vector2.ONE * (1.0 + 0.06 * _meet_flash)
	_tick -= delta
	if _tick <= 0.0 and game and visible:
		_tick = 0.1
		_profile.queue_redraw()
		_map.queue_redraw()
		_loop.queue_redraw()
		_update_riders()
		_update_info()


func _label(size: int, col: Color) -> Label:
	return Ui.ride_label(size, col)


func set_metrics(m: Dictionary) -> void:
	bar.set_metrics(m)
	var dt := float(m.get("dt", 0.016))
	var device := _power_analogy.update(bar.power, dt)
	var device_id := str(device.get("id", ""))
	_analogy_pill.visible = Settings.show_power_analogies and not RideBar.essentials() and device_id != ""
	if device_id != _analogy_id:
		_analogy_id = device_id
		if device_id != "":
			_analogy_icon.texture = Ui.tex(str(device.icon))
			_analogy_name.text = tr("HUD_POWER_RUNS") % tr(str(device.name_key))


## Starts a new ride without carrying over old smoothed power or selections.
func reset_ride() -> void:
	bar.reset()
	_power_analogy.reset()
	_analogy_id = ""
	_analogy_pill.visible = false
	if coach_card != null:
		coach_card.clear_line()


func set_status(text: String) -> void:
	_status.text = text


## The light before the trainer's name.
func set_trainer_light(ready_to_ride: bool, simulated: bool) -> void:
	_status_dot.self_modulate = Ui.ACCENT if simulated else (Ui.GOOD if ready_to_ride else Ui.BAD)


## Nobody else is in this ride: said where the ride's other facts are.
func set_private(on: bool) -> void:
	_private.visible = on


func set_shifter_status(text: String) -> void:
	(_shifter_status.get_child(1) as Label).text = text
	_shifter_status.visible = text != ""


func set_fan_status(percent: int, mode: String, connected: bool) -> void:
	if _fan_status == null:
		return
	_fan_status.visible = connected
	if connected:
		(_fan_status.get_child(1) as Label).text = tr("HUD_FAN_STATUS") % [clampi(percent, 0, 100), tr(FanControl.mode_name_key(mode))]


func set_mode(text: String) -> void:
	_mode.text = text


## On a phone the directions stand on free road below the rider, between the height
## profile and the keys. What does not fit there goes above them, or above the workout panel.
func _place_turn_box() -> void:
	var middle := _root.size.x * 0.5
	var half := _turn_box.size.x * 0.5 + 10.0
	var fits := middle - half > _profile_box.position.x + _profile_box.size.x and middle + half < _root.size.x + _lap_card.offset_right
	_turn_wrap.offset_bottom = -EDGE if fits and not workout_panel.visible else -_above_row


## Shows the directions at the next junction, from left to right. Each is a button.
func set_turn_choice(nav: RideNavigator, is_road_bike: bool) -> void:
	if _turn_box == null:
		return
	var show := nav != null and nav.has_choice() and nav.prompt_alpha > 0.02
	_turn_box.visible = show
	if Mobile.active:
		_place_turn_box()
		# With the effort keys out the lap card stands in the middle too: it waits.
		_lap_card.modulate.a = 0.0 if show and _turn_box.get_global_rect().intersects(_lap_card.get_global_rect()) else 1.0
	if not show:
		_turn_sig = ""
		return
	_turn_box.modulate.a = smoothstep(0.0, 1.0, nav.prompt_alpha)
	var sig := "%d:%d:%s" % [nav.active_junction.id, nav.selected_idx, str(is_road_bike)]
	if sig == _turn_sig:
		return
	_turn_sig = sig
	for c in _turn_row.get_children():
		_turn_row.remove_child(c)
		c.queue_free()
	var show_warn := false
	for i in nav.options_by_side():
		var b: RideNavigator.Branch = nav.active_options[i]
		var sel := i == nav.selected_idx
		var glyph := "←" if b.turn_kind == "left" else ("→" if b.turn_kind == "right" else "↑")
		var warn_tag := "  ⚠" if (is_road_bike and b.is_trail) else ""
		if sel and is_road_bike and b.is_trail:
			show_warn = true
		var pill := PanelContainer.new()
		pill.gui_input.connect(func(ev: InputEvent) -> void:
			var click := ev as InputEventMouseButton
			if click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
				game.choose_turn(i))
		var psb := Ui.box(Color(1.0, 0.78, 0.25, 0.24) if sel else Color(1, 1, 1, 0.06), 10, 1,
			Color(1.0, 0.80, 0.28, 0.85) if sel else Color(1, 1, 1, 0.14))
		psb.content_margin_left = 24 if Mobile.active else 12
		psb.content_margin_right = psb.content_margin_left
		psb.content_margin_top = 5
		psb.content_margin_bottom = 5
		pill.add_theme_stylebox_override("panel", psb)
		if Mobile.active:      # a thumb has to hit it while riding
			pill.custom_minimum_size.y = Mobile.TOUCH / float(get_meta("ui_scale", 1.0))
		var lbl := _label((22 if sel else 21) if Mobile.active else (17 if sel else 15), Color(1.0, 0.88, 0.55) if sel else Color(1, 1, 1, 0.62))
		if sel:
			lbl.add_theme_font_override("font", Ui.bold())
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl.text = "%s  %s%s" % [glyph, tr(b.name_key), warn_tag]
		pill.add_child(lbl)
		_turn_row.add_child(pill)
	_turn_warn.visible = show_warn
	if show_warn:
		_turn_warn.text = "⚠  %s" % tr("NAV_TRAIL_BIKE_WARN")


func set_meeting_state(st: Dictionary) -> void:
	if _meet_pill == null or _meet_pill_lbl == null:
		return
	var in_call := bool(st.get("in_meeting", false))
	var muted := bool(st.get("muted", false))
	if in_call and _meet_pill.visible and muted != _meet_last_muted:
		_meet_flash = 1.0
	_meet_last_muted = muted
	_meet_pill.visible = in_call
	if not in_call:
		return
	var mic_word := tr("MEET_PILL_MUTED") if muted else tr("MEET_PILL_LIVE")
	_meet_pill_lbl.text = "● %s  ·  %s  ·  M" % [tr("MEET_STATUS_IN_CALL"), mic_word]
	var sb := _meet_pill.get_theme_stylebox("panel") as StyleBoxFlat
	if sb != null:
		sb.border_color = Color(0.95, 0.36, 0.36, 0.85) if muted else Color(0.28, 0.85, 0.50, 0.85)
		sb.bg_color = Color(0.24, 0.10, 0.12, 0.88) if muted else Color(0.09, 0.20, 0.14, 0.88)


func set_gear(gear: int, flash := false, gear_max := -1, detail := "") -> void:
	if gear_max > 0:
		_gear_max = gear_max
	_gear_num = clampi(gear, VirtualGearing.MIN_GEAR, maxi(_gear_max, 1))
	_gear_val.text = "%d / %d" % [_gear_num, _gear_max]
	if detail != "" or gear_max > 0:
		_gear_detail = detail
		_gear_detail_lbl.text = _gear_detail
		_gear_detail_lbl.visible = _gear_detail != ""
	if flash:
		_gear_flash = 1.0
		_gear_val.add_theme_color_override("font_color", Ui.ACCENT)
	_gear_bar.queue_redraw()


func set_gear_visible(on: bool, gear: int, gear_max := -1, detail := "") -> void:
	_gear_panel.visible = on
	var want_max := gear_max if gear_max > 0 else _gear_max
	if on and (gear != _gear_num or want_max != _gear_max or detail != _gear_detail):
		set_gear(gear, false, want_max, detail)


func _draw_gear_bar() -> void:
	var sz := _gear_bar.size
	_gear_bar.draw_rect(Rect2(Vector2.ZERO, sz), Color(1, 1, 1, 0.14))
	var denom := maxf(float(_gear_max), 1.0)
	var frac := float(_gear_num) / denom
	var col := Ui.ACCENT.lerp(Color.WHITE, _gear_flash * 0.35)
	_gear_bar.draw_rect(Rect2(Vector2.ZERO, Vector2(sz.x * frac, sz.y)), col)
	if _gear_max <= 16:
		for i in range(1, _gear_max):
			var x := sz.x * float(i) / denom
			_gear_bar.draw_line(Vector2(x, 0.0), Vector2(x, sz.y), Color(0, 0, 0, 0.4), 1.0)
	else:
		for q: float in [0.25, 0.5, 0.75]:
			var x := sz.x * q
			_gear_bar.draw_line(Vector2(x, 0.0), Vector2(x, sz.y), Color(0, 0, 0, 0.45), 1.0)


# --- Map, profile, info ----------------------------------------------------------

func _draw_map() -> void:
	var route: Route = game.route
	if route == null:
		return
	var r := Rect2(Vector2(6, 6), _map.size - Vector2(12, 12))
	if _map_pts.is_empty() or _map_rect != r or get_meta("map_route", "") != route.id:
		_map_rect = r
		set_meta("map_route", route.id)
		_relief = Previews.relief(route.map)
		_map_pts = route.ground_plan()
		var lo := Vector2(INF, INF)
		var hi := Vector2(-INF, -INF)
		for p in _map_pts:
			lo = lo.min(p)
			hi = hi.max(p)
		var sc := minf(r.size.x / (hi.x - lo.x), r.size.y / (hi.y - lo.y))
		var off := r.position + (r.size - (hi - lo) * sc) * 0.5
		set_meta("map_xf", [lo, sc, off])
		for i in _map_pts.size():
			_map_pts[i] = off + (_map_pts[i] - lo) * sc
		# The other roads, faint, for orientation.
		var others: Array[PackedVector2Array] = []
		for rd: WorldGen.Road in game.world.roads:
			var line := PackedVector2Array()
			for k in range(0, rd.points.size(), 2):
				line.append(off + (Vector2(rd.points[k].x, rd.points[k].z) - lo) * sc)
			if rd.closed:
				line.append(line[0])
			others.append(line)
		set_meta("map_roads", others)
	var xf: Array = get_meta("map_xf")
	var to_map := func(p: Vector3) -> Vector2: return xf[2] + (Vector2(p.x, p.z) - xf[0]) * xf[1]
	if _relief:
		var corner: Vector2 = to_map.call(Vector3(-WorldGen.HALF, 0, -WorldGen.HALF))
		_map.draw_texture_rect(_relief, Rect2(corner, Vector2.ONE * WorldGen.SIZE * float(xf[1])), false, Color(1, 1, 1, 0.75))
	for line: PackedVector2Array in get_meta("map_roads"):
		_map.draw_polyline(line, Color(1, 1, 1, 0.22), 2.0, true)
	_map.draw_polyline(_map_pts, Color(0, 0, 0, 0.5), 6.0, true)
	_map.draw_polyline(_map_pts, Color(1, 1, 1, 0.8), 3.0, true)
	for s: Dictionary in route.segments:
		var seg := PackedVector2Array()
		var d := float(s.a)
		while d <= float(s.b):
			seg.append(to_map.call(route.position(d)))
			d += 40.0
		_map.draw_polyline(seg, Ui.CLIMB if s.kind == "climb" else Ui.SPRINT, 4.0, true)
	var start: Vector2 = to_map.call(route.position(0.0))
	_map.draw_rect(Rect2(start - Vector2(5, 5), Vector2(10, 10)), Color.WHITE)
	for m: Array in game.map_markers():
		var c: Vector2 = to_map.call(m[0])
		var size := float(m[2])
		if m.size() > 3:     # someone online: a white ring, so they stand out on the line
			_map.draw_circle(c, size + 3.5, Color(0, 0, 0, 0.6))
			_map.draw_circle(c, size + 2.0, Color.WHITE)
		else:
			_map.draw_circle(c, size + 2.0, Color(0, 0, 0, 0.6))
		_map.draw_circle(c, size, m[1])


## On a phone the ride buttons take the right edge: the rider list and the lap card
## stand left of them, the card above the workout panel when that is up. `taken` is in the menus' units,
## `top` is how high on the screen the keys reach while they are out.
func keep_right(taken: float, top := INF) -> void:
	var off := taken / float(get_meta("ui_scale", 1.0))
	online_card.offset_left = -EDGE - COLUMN - off
	online_card.offset_right = -EDGE - off
	_lap_card.offset_left = -EDGE - EVENTS_WIDTH - off
	_lap_card.offset_right = -EDGE - off
	if top < INF:      # the keys are out, and the lap card stands where the hint is
		_hint_t = 0.0
		_hint.visible = false
	# Keys standing high on the right reach the small lap under the map: it waits.
	_loop_box.visible = top >= (_loop_box.get_global_transform_with_canvas() * Vector2(0, _loop_box.size.y)).y


## A phone's hint names the effort keys only while there are some.
func set_touch_keys(on: bool) -> void:
	if on == _touch_keys:
		return
	_touch_keys = on
	_hint.text = tr("HUD_HINT_TOUCH" if on else "HUD_HINT_TOUCH_BARE")


## The cards along the lower edge are one row: the same height, the same gaps. The
## height profile makes room for the workout in the middle, and what stands on the
## row (song, chat, directions, the key hint) starts at one height.
func _place_bottom() -> void:
	var phone := Mobile.active
	var beside := workout_panel.visible
	var middle := clampf(_root.size.x - 2.0 * (EDGE + SIDE_LEAST + GAP), WorkoutPanel.LEAST_WIDTH, WorkoutPanel.WIDTH)
	var width := PROFILE_WIDEST_PHONE if phone else PROFILE_WIDEST
	if beside:
		width = clampf((_root.size.x - middle) * 0.5 - GAP - EDGE, SIDE_LEAST, width)
	if phone:
		_route_head.vertical = width < 470.0      # beside a workout: the lap below the route
		_lap_row.alignment = BoxContainer.ALIGNMENT_BEGIN if _route_head.vertical else BoxContainer.ALIGNMENT_END
	var row := ROW_HEIGHT_PHONE if phone else maxf(ROW_HEIGHT, _lap_card.get_combined_minimum_size().y)
	if beside:
		row = maxf(row, workout_panel.get_combined_minimum_size().y)
	_above_row = EDGE + row + GAP

	_span(_profile_box, EDGE, EDGE + width, row)
	_span(workout_panel, -middle * 0.5, middle * 0.5, row)
	if phone:      # keep_right() says how far from the edge
		_lap_card.offset_bottom = -_above_row if beside else -EDGE
		_lap_card.offset_top = _lap_card.offset_bottom
	else:
		_span(_lap_card, -EDGE - SIDE, -EDGE, row)
		_turn_wrap.offset_bottom = -_above_row
	_hint.offset_bottom = -_above_row if beside else -EDGE
	_hint.offset_top = _hint.offset_bottom
	online_panel.stand_above(_above_row)
	if ride_phone != null:
		ride_phone.place_pill(EDGE, SIDE, _above_row)


func _span(card: Control, left: float, right: float, height: float) -> void:
	card.offset_left = left
	card.offset_right = right
	card.offset_top = -EDGE - height
	card.offset_bottom = -EDGE


func _draw_profile() -> void:
	var route: Route = game.route
	if route == null:
		return
	var here := route.lap_pos(game.distance)
	# A river run does not lead back up to its source: show just the run.
	var from := here - 300.0 if route.is_loop else 0.0
	Charts.route_profile(_profile, Rect2(Vector2.ZERO, _profile.size), route, from, 2400.0 if route.is_loop else route.length, here, game.profile_markers())


func _draw_loop() -> void:
	var route: Route = game.route
	if route == null:
		return
	Charts.route_profile(_loop, Rect2(0, 4, _loop.size.x, _loop.size.y - 4), route, 0.0, route.length, route.lap_pos(game.distance), game.profile_markers())


## The riders around the player, while anybody else is there.
func _update_riders() -> void:
	if online_card.visible:
		online_card.show_riders(game.rider_list())


func _update_info() -> void:
	var head: Dictionary = game.route_head()
	_route_name.text = head.name
	_route_at.text = head.at
	_lap.text = head.lap
	_lap_time.text = head.time
	_best_lap.text = head.best
	_best_lap.visible = head.best != "" and not Mobile.active
	var rows: Array = game.event_rows()
	_lap_card.visible = not (Mobile.active and rows.is_empty())      # with the lap on it, it always stands there
	for i in _events.size():
		var w: Dictionary = _events[i]
		(w.row as Control).visible = i < rows.size()
		if i >= rows.size():
			continue
		var e: Dictionary = rows[i]
		(w.dot as Panel).self_modulate = e.color
		(w.what as Label).text = e.what
		(w.value as Label).text = e.value
		(w.value as Label).add_theme_color_override("font_color", e.color if e.live else Color.WHITE)


# --- Building it ------------------------------------------------------------------

## The numbers, and under them the power's household device and the meeting.
func _make_top(root: Control) -> void:
	var strip := Ui.vbox(8)
	strip.set_anchors_preset(Control.PRESET_TOP_WIDE)
	strip.offset_top = EDGE
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(strip)
	bar = RideBar.new()
	bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	strip.add_child(bar)
	var pills := Ui.hbox(8)
	pills.alignment = BoxContainer.ALIGNMENT_CENTER
	pills.mouse_filter = Control.MOUSE_FILTER_IGNORE
	strip.add_child(pills)

	_analogy_pill = PanelContainer.new()
	_analogy_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_analogy_pill.visible = false
	_analogy_pill.add_theme_stylebox_override("panel", _pill_box(Color(Ui.INK, Ui.OVER_ROAD), Color(1, 1, 1, 0.1)))
	var device := Ui.hbox(8)
	_analogy_icon = Ui.icon("device_led_lamp", 20, Ui.SOFT)
	device.add_child(_analogy_icon)
	_analogy_name = _label(16, Ui.SOFT)
	device.add_child(_analogy_name)
	_analogy_pill.add_child(device)
	pills.add_child(_analogy_pill)

	_meet_pill = PanelContainer.new()       # while in a Teams meeting
	_meet_pill.add_theme_stylebox_override("panel", _pill_box(Color(0.14, 0.12, 0.24, 0.88), Color(0.55, 0.58, 1.0, 0.65)))
	_meet_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_meet_pill.visible = false
	_meet_pill_lbl = _label(16, Color.WHITE)
	_meet_pill_lbl.add_theme_font_override("font", Ui.bold())
	_meet_pill.add_child(_meet_pill_lbl)
	pills.add_child(_meet_pill)


func _pill_box(bg: Color, edge: Color) -> StyleBoxFlat:
	var sb := Ui.box(bg, 16, 1, edge)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


## Top left: what the trainer does and what is connected to it, a row for each.
func _make_status_card(root: Control) -> void:
	var tp := _glass(Vector2(COLUMN, 0))
	# A phone: under the ride buttons at the top and beside the one below them, so that it may grow.
	var k := float(get_meta("ui_scale", 1.0))
	tp.position = Vector2(maxf(156.0, (TouchControls.SIZE + 2.0 * TouchControls.EDGE) / k), maxf(132.0, (TouchControls.SIZE + 16.0) / k)) if Mobile.active else Vector2(EDGE, EDGE)
	root.add_child(tp)
	if not Mobile.active:      # beside the numbers, and as high as they are
		bar.resized.connect(func() -> void: tp.custom_minimum_size.y = bar.size.y)
	var tl := Ui.vbox(6)
	tl.alignment = BoxContainer.ALIGNMENT_CENTER
	tl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tp.add_child(tl)
	var trainer_row := Ui.hbox(9)
	_status_dot = Ui.dot(Ui.MUTED, 10.0)
	_status_dot.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var drop := MarginContainer.new()
	drop.add_theme_constant_override("margin_top", 7)
	drop.add_child(_status_dot)
	trainer_row.add_child(drop)
	_status = _label(17, Ui.TEXT)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	trainer_row.add_child(_status)
	tl.add_child(trainer_row)
	_mode = _label(17, Color(1.0, 0.82, 0.55))
	_mode.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tl.add_child(_mode)
	_gear_panel = PanelContainer.new()
	_gear_panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_gear_panel.visible = false
	var gv := Ui.vbox(4)
	_gear_panel.add_child(gv)
	var grow := Ui.hbox(10)
	gv.add_child(grow)
	var gt := _label(17, Ui.SOFT)
	gt.text = tr("HUD_GEAR")
	gt.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	grow.add_child(gt)
	_gear_val = _label(28, Color.WHITE)
	_gear_val.add_theme_font_override("font", Ui.bold())
	_gear_val.text = "%d / %d" % [_gear_num, _gear_max]
	grow.add_child(_gear_val)
	_gear_detail_lbl = _label(16, Ui.SOFT)
	_gear_detail_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gear_detail_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_gear_detail_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	grow.add_child(_gear_detail_lbl)
	_gear_bar = Control.new()
	_gear_bar.custom_minimum_size = Vector2(0, 8)
	_gear_bar.draw.connect(_draw_gear_bar)
	gv.add_child(_gear_bar)
	tl.add_child(_gear_panel)
	_shifter_status = _status_row("keys")
	_fan_status = _status_row("device_fan")
	_private = _status_row("user")
	(_private.get_child(1) as Label).text = tr("ONLINE_PRIVATE")
	for row: Control in [_shifter_status, _fan_status, _private]:
		row.visible = false
		tl.add_child(row)
	_fps = _label(16, Color(0.6, 1.0, 0.6))
	tl.add_child(_fps)


func _status_row(icon_name: String) -> HBoxContainer:
	var row := Ui.hbox(8)
	var ic := Ui.icon(icon_name, 18, Ui.SOFT)
	row.add_child(ic)
	var l := _label(16, Ui.SOFT)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	return row


## Over the height profile: the route and how far it is, on a phone the lap and its time too.
func _make_route_head() -> Control:
	_route_head = BoxContainer.new()
	_route_head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_route_head.add_theme_constant_override("separation", 2)
	var on := Ui.hbox(10)
	_route_name = _label(17, Ui.TEXT)
	_route_name.add_theme_font_override("font", Ui.bold())
	on.add_child(_route_name)
	if not Mobile.active:      # from edge to edge of the profile under it
		on.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_route_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_route_name.clip_text = true
		_route_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_route_at = _label(17, Ui.SOFT)
	on.add_child(_route_at)
	_route_head.add_child(on)
	if not Mobile.active:
		return _route_head
	_lap_row = Ui.hbox(10)
	_lap_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lap = _label(17, Ui.SOFT)
	_lap_row.add_child(_lap)
	_lap_time = _label(18, Color.WHITE)
	_lap_time.add_theme_font_override("font", Ui.bold())
	_lap_row.add_child(_lap_time)
	_best_lap = _label(17, Ui.SOFT)
	_lap_row.add_child(_best_lap)
	_route_head.add_child(_lap_row)
	return _route_head


## The top of the card bottom right: which lap, the best one, and large how long this one takes.
func _make_lap_head() -> Control:
	var head := Ui.vbox(-2)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.size_flags_vertical = Control.SIZE_EXPAND_FILL      # the events stand at the lower edge
	var on := Ui.hbox(10)
	on.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_lap = _label(17, Ui.SOFT)
	_lap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	on.add_child(_lap)
	_best_lap = _label(17, Ui.SOFT)
	on.add_child(_best_lap)
	head.add_child(on)
	_lap_time = _label(36, Color.WHITE)
	_lap_time.add_theme_font_override("font", Ui.bold())
	_lap_time.size_flags_vertical = Control.SIZE_EXPAND_FILL      # in the middle of the free room, as the workout's target
	_lap_time.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(_lap_time)
	return head


## A row of the card bottom right: whose colour it is, what, and how it stands.
func _make_event_row() -> Control:
	var row := Ui.hbox(8)
	var dot := Ui.dot(Color.WHITE, 10.0)
	row.add_child(dot)
	var what := _label(17, Ui.TEXT)
	what.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	what.clip_text = true
	what.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(what)
	var value := _label(17, Color.WHITE)
	value.add_theme_font_override("font", Ui.bold())
	row.add_child(value)
	_events.append({row = row, dot = dot, what = what, value = value})
	return row
