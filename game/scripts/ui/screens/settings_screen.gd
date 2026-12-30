# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name SettingsScreen
extends MenuScreen
## Audio, graphics, ride, controls and online. Changes apply at once and are
## saved when the screen closes.

const TABS := [["SET_TAB_RIDE", "bike"], ["SET_TAB_COACH", "user"], ["SET_TAB_GRAPHICS", "screen"], ["SET_TAB_AUDIO", "speaker"], ["SET_TAB_CONTROLS", "keys"], ["SET_TAB_ONLINE", "people"], ["SET_TAB_MUSIC", "play"], ["SET_TAB_HA", "home"], ["SET_TAB_MEET", "clock"], ["SET_TAB_COMPANION", "link"], ["SET_TAB_ABOUT", "star"]]
const W := 420.0

var start_tab := -1             # an index into TABS; -1: the first tab, on a phone the list of them
var _tab := 0                   # -1: the list of tabs, on a phone
var _shown := -2                # the tab that is built
var _vshift_bike := ""
var _buttons: Array[Button] = []
var _head: Control              # phone: back to the list of tabs, with the name of this one
var _head_title: Label
var _body: VBoxContainer


func _init() -> void:
	nav = "settings"


## What the tabs are, as indices into TABS. Controls lists keys and buttons, which
## a phone has none of. Music and Meetings are for the phone in the ride, which a
## phone does not have. About (credits, licence, imprint, privacy, health) is for all.
static func shown_tabs(phone: bool) -> Array[int]:
	var out: Array[int] = []
	for i in TABS.size():
		var id: String = TABS[i][0]
		if phone and id in ["SET_TAB_CONTROLS", "SET_TAB_MUSIC", "SET_TAB_MEET"]:
			continue
		out.append(i)
	return out


func build() -> void:
	var shown := shown_tabs(Mobile.active)
	_tab = start_tab if shown.has(start_tab) else (-1 if Mobile.active else shown[0])
	var v := page(tr("HOME_SETTINGS"), 1440)
	if Mobile.active:
		_build_phone(v)
		return
	var cols := Ui.hbox(30)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(cols)
	var side := Ui.vbox(8)
	side.custom_minimum_size = Vector2(270, 0)
	if Mobile.active:       # nine tabs are taller than a phone
		var tabs := ScrollContainer.new()
		tabs.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		tabs.follow_focus = true
		tabs.add_child(side)
		cols.add_child(tabs)
	else:
		cols.add_child(side)
	var group := ButtonGroup.new()
	for i in shown:
		var b := Ui.chip(tr(TABS[i][0]), TABS[i][1], 19)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size = Vector2(270, 52)
		b.button_group = group
		b.button_pressed = i == _tab
		b.pressed.connect(_show_tab.bind(i))
		side.add_child(b)
		_buttons.append(b)
	_body = scroller(cols, 0)
	_show()


## A phone has no room for the tabs beside their settings: a list of them comes
## first, and a tab takes the whole screen, with a way back to the list.
func _build_phone(v: VBoxContainer) -> void:
	if v.get_child_count() > 0 and v.get_child(0) is HBoxContainer:      # in a ride the page has a header
		_head_title = (v.get_child(0) as HBoxContainer).get_child(1)
	else:
		var row := Ui.hbox(14)
		var back := Ui.icon_button("back", tr("UI_BACK"), 50)
		back.pressed.connect(on_cancel)
		row.add_child(back)
		_head_title = Ui.title("", 30)
		_head_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(_head_title)
		_head = row
		v.add_child(row)
	_body = scroller(v, 0)
	_show()


func _tab_list() -> void:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 12)
	_body.add_child(grid)
	for i in shown_tabs(true):
		var b := Ui.button(tr(TABS[i][0]), 0, 20, false, TABS[i][1])
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(_show_tab.bind(i))
		grid.add_child(b)


func first_focus() -> Control:
	return _find_focusable(_body) if _buttons.is_empty() else _buttons[_tab]


func on_back() -> void:
	Settings.save_settings()


## Back, on a phone, goes from a tab to the list of them before it leaves.
func can_go_back() -> bool:
	return not (Mobile.active and _tab >= 0)


func on_cancel() -> void:
	if Mobile.active and _tab >= 0:
		Settings.save_settings()
		_show_tab(-1)


func close() -> void:
	if can_go_back():
		super()
	else:
		on_cancel()


func _show_tab(i: int) -> void:
	_tab = i
	_select_page(false)
	menu.keep_focus(_show)


## A page with nothing to select can be selected itself, to read on with the keys.
func _select_page(on: bool) -> void:
	var list := _body.get_parent().get_parent() as ScrollContainer
	list.focus_mode = Control.FOCUS_ALL if on else Control.FOCUS_NONE
	list.draw_focus_border = on
	var ring := Ui.focus_ring(8)
	ring.set_expand_margin_all(0)      # the list cuts off what lies outside
	list.add_theme_stylebox_override("focus", ring)


## Opens a tab by its name, with its button lit beside the settings.
func _open_tab(id: String) -> void:
	var i := TABS.map(func(t: Array) -> String: return t[0]).find(id)
	var at := shown_tabs(Mobile.active).find(i)
	if at >= 0 and at < _buttons.size():
		_buttons[at].button_pressed = true
	_show_tab(i)


## Builds the tab. Also called by rows that change what the tab holds: then the
## page stays where it is, and the row keeps the focus.
func _show() -> void:
	var scroll := _body.get_parent().get_parent() as ScrollContainer
	var place: Array[int] = []
	if _shown == _tab:
		place = _place_of(get_viewport().gui_get_focus_owner())
	else:
		scroll.scroll_vertical = 0
	_shown = _tab
	for c in _body.get_children():
		_body.remove_child(c)
		c.queue_free()
	if Mobile.active:
		if _head != null:
			_head.visible = _tab >= 0
		_head_title.text = tr(TABS[_tab][0] if _tab >= 0 else "HOME_SETTINGS")
		if _tab < 0:
			_tab_list()
			return
	match TABS[_tab][0]:
		"SET_TAB_AUDIO": _audio()
		"SET_TAB_GRAPHICS": _graphics()
		"SET_TAB_RIDE": _ride()
		"SET_TAB_COACH": _coach()
		"SET_TAB_CONTROLS":
			HelpScreen.controls(_body)
			_select_page(true)
		"SET_TAB_ABOUT": HelpScreen.about(_body, self)
		"SET_TAB_ONLINE": _online()
		"SET_TAB_MUSIC": _music()
		"SET_TAB_HA": _home_assistant()
		"SET_TAB_MEET": _meetings()
		"SET_TAB_COMPANION": _companion()
	if not place.is_empty():
		scroll.follow_focus = false      # the new rows have no place yet
		_focus_place(place)
		scroll.follow_focus = true


## Where a control is in the tab, as the numbers of the children on the way to it.
func _place_of(c: Control) -> Array[int]:
	var out: Array[int] = []
	var n: Node = c
	while n != null and n != _body:
		out.push_front(n.get_index())
		n = n.get_parent()
	if n == null:
		out.clear()
	return out


func _focus_place(place: Array[int]) -> void:
	var n: Node = _body
	for i in place:
		if i >= n.get_child_count():
			return
		n = n.get_child(i)
	if n is Control and (n as Control).focus_mode == Control.FOCUS_ALL:
		(n as Control).grab_focus()


## A card of setting rows with fine lines between them.
func _group(caption: String, rows: Array, about := "") -> void:
	if _body.get_child_count() > 0:
		_body.add_child(Ui.gap(16))
	var c := Ui.card(_body, 26, 0.8, 12)
	if caption != "":
		c.add_child(Ui.caption(caption))
	if about != "":       # one sentence on what the player gets from it
		c.add_child(Ui.wrapped(about, 18, Ui.SOFT))
		c.add_child(Ui.hsep(0.06))
	for i in rows.size():
		if i > 0:
			c.add_child(Ui.hsep(0.06))
		c.add_child(rows[i])


## What only a computer can do stays built, so that the code feeding it still
## works, but is not shown on a phone.
func _hide_last_group() -> void:
	(_body.get_child(-1) as Control).visible = false
	if _body.get_child_count() > 1:
		(_body.get_child(-2) as Control).visible = false     # the gap above it


## Server address, what others see, the consent to it, and the online account:
## what is stored of it, and deleting it.
func _online() -> void:
	var state := OnlineStatusRow.new(game.online_api, Settings.online_server, "", 17, 0.0)
	var show_server := [Callable()]      # below: consent and account are for one server
	var address := Ui.input_row(tr("SET_ONLINE_SERVER"), Settings.online_server, "https://ride.example.org", func(t: String) -> void:
		state.set_url(t, true)
		if t.strip_edges() == "" or OnlineApi.check_url(t) == "":
			Settings.online_server = t.strip_edges()
			(show_server[0] as Callable).call(), "", 560)
	var chat := Ui.toggle_row(tr("SET_ONLINE_CHAT"), Settings.online_chat, func(on: bool) -> void: Settings.online_chat = on, tr("SET_ONLINE_CHAT_HINT"))
	_group("", [address, state, chat])
	var api: OnlineApi = game.online_api
	var del := Ui.button(tr("SET_ONLINE_DELETE"), W, 18)
	var result := Ui.wrapped("", 16, Ui.MUTED)
	var consent := Ui.button(tr("SET_ONLINE_WITHDRAW"), W, 18)
	var since := str(Settings.online_consent.get("on", "")).split("-")       # 2026-12-31 → 31.12.2026
	since.reverse()
	var consent_row := Ui.setting(tr("SET_ONLINE_CONSENT"), consent, tr("SET_ONLINE_CONSENT_ON") % ".".join(since))
	consent.pressed.connect(func() -> void:
		game.withdraw_online_consent()
		consent_row.visible = false
		result.visible = true
		result.text = tr("SET_ONLINE_WITHDRAWN"))
	var data := Ui.button(tr("SET_ONLINE_DATA_SHOW"), W, 18)
	var stored := {}
	data.pressed.connect(func() -> void:
		if not stored.is_empty():
			DisplayServer.clipboard_set(JSON.stringify(stored, "\t"))
			data.text = tr("SET_ONLINE_DATA_COPIED")
			return
		data.disabled = true
		var server := Settings.online_server
		var r: Dictionary = await api.my_data(server)
		if not is_instance_valid(data) or server != Settings.online_server:       # left meanwhile, or changed
			return
		data.disabled = false
		result.visible = true
		if int(r.code) == 200:
			stored.merge(r.body)
			data.text = tr("SET_ONLINE_DATA_COPY")
			result.text = _account_text(stored)
		else:
			result.text = tr("SET_ONLINE_DATA_NONE" if int(r.code) == 404 else "SET_ONLINE_DELETE_FAILED"))
	var armed := [false]
	del.pressed.connect(func() -> void:
		if not armed[0]:
			armed[0] = true
			del.text = tr("SET_ONLINE_DELETE_CONFIRM")
			return
		del.disabled = true
		var server := Settings.online_server
		var r: Dictionary = await api.delete_account(server)
		if server != Settings.online_server:       # another one was entered meanwhile
			return
		var ok: bool = int(r.code) in [200, 204, 404]
		if ok:
			game.withdraw_online_consent()
		if not is_instance_valid(del):       # the page was left meanwhile
			return
		if ok:
			stored.clear()
			data.text = tr("SET_ONLINE_DATA_SHOW")
			consent_row.visible = false
		data.disabled = not api.has_account(server)
		result.visible = true
		result.text = tr("SET_ONLINE_DELETED") if ok else tr("SET_ONLINE_DELETE_FAILED")
		del.text = tr("SET_ONLINE_DELETE")
		armed[0] = false
		del.disabled = not api.has_account(server))
	show_server[0] = func() -> void:
		stored.clear()
		armed[0] = false
		data.text = tr("SET_ONLINE_DATA_SHOW")
		data.disabled = not api.has_account(Settings.online_server)
		del.text = tr("SET_ONLINE_DELETE")
		del.disabled = data.disabled
		consent_row.visible = Settings.online_consented()
		result.visible = false
	(show_server[0] as Callable).call()
	var notice := Ui.button(tr("SET_ONLINE_PRIVACY_OPEN"), 0, 17)
	notice.pressed.connect(_open_tab.bind("SET_TAB_ABOUT"))
	_group(tr("SET_ONLINE_PRIVACY"), [Ui.wrapped(tr(Mobile.text_key("SET_ONLINE_NOTE")), 17, Ui.SOFT), notice, consent_row,
		Ui.setting(tr("SET_ONLINE_DATA"), data), Ui.setting(tr("SET_ONLINE_ACCOUNT"), del)])
	(_body.get_child(-1).get_child(0) as Control).add_child(result)


## What the server keeps of an account, in words.
func _account_text(a: Dictionary) -> String:
	var day := func(key: String) -> String:
		return Time.get_datetime_string_from_unix_time(int(a[key]), true) + " UTC" if a.has(key) else "–"
	return tr("SET_ONLINE_DATA_TEXT") % [str(a.get("id", "")), str(a.get("name", "")), int(a.get("kit", 0)), int(a.get("figure", 0)),
		day.call("created_at"), day.call("last_seen_at")]


## The media controls of the operating system, which work with any player.
func _music() -> void:
	var sys: SystemMedia = game.system_media
	var sys_tog := Ui.toggle_row(tr("SET_MUSIC_SYS_ENABLE"), Settings.system_media, func(on: bool) -> void:
		Settings.system_media = on
		if sys != null:
			sys.set_enabled(on)
		_show())
	var sys_st_txt := tr("SET_MUSIC_SYS_OFF")
	var sys_st_col := Ui.MUTED
	if sys != null and sys.is_available():
		var active_dev := str(sys.playback.get("device_name", ""))
		if bool(sys.playback.get("active", false)) and active_dev != "":
			sys_st_txt = "● " + (tr("SET_MUSIC_SYS_ACTIVE") % [sys.backend_name(), active_dev])
			sys_st_col = Ui.GOOD
		else:
			sys_st_txt = "○ " + (tr("SET_MUSIC_SYS_READY") % sys.backend_name())
			sys_st_col = Ui.ACCENT
	_group(tr("SET_MUSIC_SYS_CAP"), [sys_tog, Ui.wrapped(sys_st_txt, 16, sys_st_col)], tr("SET_MUSIC_SYS_ABOUT"))


## Home Assistant REST API (automations on the in-ride phone) + HA MQTT Auto-Discovery stream.
func _home_assistant() -> void:
	var api: HaApi = game.ha_api
	var mqtt: HaMqtt = game.ha_mqtt

	var url_row := HBoxContainer.new()
	url_row.add_theme_constant_override("separation", 12)
	var url_l := Ui.label(tr("SET_HA_URL"), 18)
	url_l.custom_minimum_size = Vector2(240, 0)
	url_row.add_child(url_l)
	var url_e := LineEdit.new()
	url_e.text = Settings.ha_url
	url_e.placeholder_text = "http://homeassistant.local:8123"
	url_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	url_e.custom_minimum_size = Vector2(300, 40)
	url_row.add_child(url_e)
	var test_b := Ui.button(tr("SET_HA_TEST"), 180, 16, true)
	test_b.custom_minimum_size = Vector2(180, 40)
	url_row.add_child(test_b)
	var clear_b := Ui.button(tr("SET_HA_CLEAR"), 140, 16)
	clear_b.custom_minimum_size = Vector2(140, 40)
	url_row.add_child(clear_b)

	var tok_row := HBoxContainer.new()
	tok_row.add_theme_constant_override("separation", 12)
	var tok_l := Ui.label(tr("SET_HA_TOKEN"), 18)
	tok_l.custom_minimum_size = Vector2(240, 0)
	tok_row.add_child(tok_l)
	var tok_e := LineEdit.new()
	tok_e.secret = true
	tok_e.text = api.token if api != null else ""
	tok_e.placeholder_text = tr("SET_HA_TOKEN_HINT")
	tok_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tok_e.custom_minimum_size = Vector2(360, 40)
	tok_row.add_child(tok_e)

	var api_status := Ui.label("", 16, Ui.MUTED)
	_group(tr("SET_HA_API_CAP"), [url_row, tok_row, api_status], tr("SET_HA_API_ABOUT"))
	if Mobile.active:       # its automations are for the phone in the ride: the stream to Home Assistant stays
		_hide_last_group()

	var mqtt_tog := Ui.toggle_row(tr("SET_HA_MQTT_ENABLE"), Settings.ha_mqtt_enabled, func(on: bool) -> void:
		Settings.ha_mqtt_enabled = on
		Settings.save_settings()
		game.apply_ha_mqtt())

	var broker_row := HBoxContainer.new()
	broker_row.add_theme_constant_override("separation", 12)
	var host_l := Ui.label(tr("SET_HA_MQTT_BROKER"), 18)
	host_l.custom_minimum_size = Vector2(240, 0)
	broker_row.add_child(host_l)
	var host_e := LineEdit.new()
	host_e.text = Settings.ha_mqtt_host
	host_e.placeholder_text = "homeassistant.local"
	host_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host_e.custom_minimum_size = Vector2(240, 40)
	broker_row.add_child(host_e)
	var port_l := Ui.label(tr("SET_HA_MQTT_PORT"), 16, Ui.MUTED)
	broker_row.add_child(port_l)
	var port_sb := SpinBox.new()
	port_sb.min_value = 1
	port_sb.max_value = 65535
	port_sb.step = 1
	port_sb.value = Settings.ha_mqtt_port
	port_sb.custom_minimum_size = Vector2(110, 40)
	broker_row.add_child(port_sb)
	var apply_b := Ui.button(tr("SET_HA_MQTT_APPLY"), 200, 16)
	apply_b.custom_minimum_size = Vector2(200, 40)
	broker_row.add_child(apply_b)

	var auth_row := HBoxContainer.new()
	auth_row.add_theme_constant_override("separation", 12)
	var user_l := Ui.label(tr("SET_HA_MQTT_AUTH"), 18)
	user_l.custom_minimum_size = Vector2(240, 0)
	auth_row.add_child(user_l)
	var user_e := LineEdit.new()
	user_e.text = Settings.ha_mqtt_user
	user_e.placeholder_text = tr("SET_HA_MQTT_USER_HINT")
	user_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	user_e.custom_minimum_size = Vector2(220, 40)
	auth_row.add_child(user_e)
	var pass_e := LineEdit.new()
	pass_e.secret = true
	pass_e.text = api.mqtt_password if api != null else ""
	pass_e.placeholder_text = tr("SET_HA_MQTT_PASS_HINT")
	pass_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pass_e.custom_minimum_size = Vector2(220, 40)
	auth_row.add_child(pass_e)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 12)
	var top_l := Ui.label(tr("SET_HA_MQTT_TOPICS"), 18)
	top_l.custom_minimum_size = Vector2(240, 0)
	top_row.add_child(top_l)
	var pref_e := LineEdit.new()
	pref_e.text = Settings.ha_mqtt_prefix
	pref_e.placeholder_text = "indora"
	pref_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pref_e.custom_minimum_size = Vector2(220, 40)
	top_row.add_child(pref_e)
	var disc_e := LineEdit.new()
	disc_e.text = Settings.ha_mqtt_discovery
	disc_e.placeholder_text = "homeassistant"
	disc_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	disc_e.custom_minimum_size = Vector2(220, 40)
	top_row.add_child(disc_e)

	var mqtt_status := Ui.label("", 16, Ui.MUTED)
	var note := Ui.wrapped(tr("SET_HA_NOTE"), 14, Ui.MUTED)
	_group(tr("SET_HA_MQTT_CAP"), [mqtt_tog, broker_row, auth_row, top_row, mqtt_status, note], tr("SET_HA_MQTT_ABOUT"))

	var refresh_ha := func() -> void:
		if not is_instance_valid(api_status) or not is_instance_valid(mqtt_status):
			return
		if api != null and api.connected:
			api_status.text = "● " + (tr("SET_HA_STATUS_CONNECTED") % api.automations.size())
			api_status.add_theme_color_override("font_color", Ui.GOOD)
		elif api != null and api.last_error != "":
			api_status.text = "● " + api.last_error
			api_status.add_theme_color_override("font_color", Color(1.0, 0.5, 0.42))
		elif api != null and api.is_configured():
			api_status.text = "○ " + tr("SET_HA_STATUS_READY")
			api_status.add_theme_color_override("font_color", Ui.ACCENT)
		else:
			api_status.text = "○ " + tr("SET_HA_STATUS_OFF")
			api_status.add_theme_color_override("font_color", Ui.MUTED)
		test_b.disabled = api == null or not api.is_configured()
		clear_b.disabled = api == null or api.token.strip_edges() == ""

		if mqtt != null and mqtt.is_streaming():
			mqtt_status.text = "● " + mqtt.status_text()
			mqtt_status.add_theme_color_override("font_color", Ui.GOOD)
		elif mqtt != null and mqtt.enabled:
			mqtt_status.text = "○ " + mqtt.status_text()
			mqtt_status.add_theme_color_override("font_color", Ui.ACCENT)
		else:
			mqtt_status.text = "○ " + tr("HA_MQTT_OFF")
			mqtt_status.add_theme_color_override("font_color", Ui.MUTED)

	url_e.text_changed.connect(func(t: String) -> void:
		Settings.ha_url = t.strip_edges()
		if api != null:
			api.base_url = Settings.ha_url
		refresh_ha.call())
	tok_e.text_changed.connect(func(t: String) -> void:
		if api != null:
			api.token = t.strip_edges()
			api.save_secrets()
		refresh_ha.call())
	test_b.pressed.connect(func() -> void:
		Settings.save_settings()
		if api == null:
			return
		api.base_url = Settings.ha_url
		api.save_secrets()
		test_b.disabled = true
		api_status.text = "● " + tr("SET_HA_TESTING")
		api_status.add_theme_color_override("font_color", Ui.ACCENT)
		await api.test_connection()
		refresh_ha.call())
	clear_b.pressed.connect(func() -> void:
		if api != null:
			api.clear_credentials()
		tok_e.text = ""
		refresh_ha.call())
	host_e.text_changed.connect(func(t: String) -> void: Settings.ha_mqtt_host = t.strip_edges())
	port_sb.value_changed.connect(func(v: float) -> void: Settings.ha_mqtt_port = roundi(v))
	user_e.text_changed.connect(func(t: String) -> void: Settings.ha_mqtt_user = t.strip_edges())
	pass_e.text_changed.connect(func(t: String) -> void:
		if api != null:
			api.mqtt_password = t
			api.save_secrets())
	pref_e.text_changed.connect(func(t: String) -> void: Settings.ha_mqtt_prefix = t.strip_edges())
	disc_e.text_changed.connect(func(t: String) -> void: Settings.ha_mqtt_discovery = t.strip_edges())
	apply_b.pressed.connect(func() -> void:
		Settings.save_settings()
		if api != null:
			api.save_secrets()
		game.apply_ha_mqtt()
		refresh_ha.call())

	if api != null:
		api.status_changed.connect(refresh_ha)
	if mqtt != null:
		mqtt.status_changed.connect(refresh_ha)
	api_status.tree_exiting.connect(func() -> void:
		if api != null and api.status_changed.is_connected(refresh_ha):
			api.status_changed.disconnect(refresh_ha)
		if mqtt != null and mqtt.status_changed.is_connected(refresh_ha):
			mqtt.status_changed.disconnect(refresh_ha))
	refresh_ha.call()


## The line below the calendar: how much there is in it, or why it can't be read.
func _calendar_status(cal: MeetingCalendar) -> Label:
	var line := Ui.wrapped("", 16)
	var fill := func() -> void:
		var text := cal.status_text()
		line.visible = text != ""
		line.text = ("○ " if cal.is_reading() else "● ") + text
		line.add_theme_color_override("font_color", Ui.MUTED if cal.is_reading() else (Ui.GOOD if cal.last_error == "" else Ui.BAD))
	cal.status_changed.connect(fill)
	line.tree_exiting.connect(func() -> void: cal.status_changed.disconnect(fill))
	fill.call()
	return line


## Microsoft Teams meeting controls, calendar integration, and live screenshare PiP.
func _meetings() -> void:
	var mc: MeetingControl = game.meeting_ctrl
	var cal: MeetingCalendar = game.meeting_cal
	var ss: ScreenShareView = game.hud.screenshare_view if (game.hud != null) else null

	var mode_labels := [tr("SET_MEET_MODE_AUTO"), tr("SET_MEET_MODE_LOCAL"), tr("SET_MEET_MODE_DBUS"), tr("SET_MEET_MODE_BROWSER")]
	var mode_row := Ui.option_row(tr("SET_MEET_CLIENT"), mode_labels, maxi(0, MeetingControl.MODES.find(Settings.meet_client)), func(i: int) -> void:
		Settings.meet_client = MeetingControl.MODES[i]
		Settings.save_settings()
		game.apply_meetings(), "", W)

	var st_row := HBoxContainer.new()
	st_row.add_theme_constant_override("separation", 12)
	var st_lbl := Ui.label("", 16, Ui.MUTED)
	st_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	st_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	st_row.add_child(st_lbl)
	var pair_b := Ui.button(tr("SET_MEET_REFRESH"), 180, 16)
	pair_b.custom_minimum_size = Vector2(180, 40)
	pair_b.pressed.connect(func() -> void:
		game.apply_meetings()
		if mc != null:
			mc.query_state())
	st_row.add_child(pair_b)

	var cal_sources := [MeetingCalendar.SOURCE_NONE, MeetingCalendar.SOURCE_HA, MeetingCalendar.SOURCE_ICS]
	var cal_labels := [tr("SET_MEET_CAL_NONE"), tr("SET_MEET_CAL_HA"), tr("SET_MEET_CAL_ICS")]
	var cal_row := Ui.option_row(tr("SET_MEET_CAL_SOURCE"), cal_labels, maxi(0, cal_sources.find(Settings.meet_cal_source)), func(i: int) -> void:
		Settings.meet_cal_source = cal_sources[i]
		Settings.save_settings()
		game.apply_meetings()
		_show(), "", W)

	var cal_rows := [mode_row, st_row, cal_row]
	if Settings.meet_cal_source == MeetingCalendar.SOURCE_HA:
		var ha_row := HBoxContainer.new()
		ha_row.add_theme_constant_override("separation", 12)
		var ha_l := Ui.label(tr("SET_MEET_HA_CAL"), 18)
		ha_l.custom_minimum_size = Vector2(240, 0)
		ha_row.add_child(ha_l)
		var ha_e := LineEdit.new()
		ha_e.text = Settings.meet_ha_calendar
		ha_e.placeholder_text = "calendar.work"
		ha_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ha_e.custom_minimum_size = Vector2(300, 40)
		ha_e.text_changed.connect(func(t: String) -> void:
			Settings.meet_ha_calendar = t.strip_edges()
			game.apply_meetings())
		ha_row.add_child(ha_e)
		var ha_ref := Ui.button(tr("SET_MEET_CAL_SYNC"), 170, 16)
		ha_ref.custom_minimum_size = Vector2(170, 40)
		ha_ref.pressed.connect(func() -> void:
			Settings.save_settings()
			game.apply_meetings()
			if cal != null:
				await cal.refresh())
		ha_row.add_child(ha_ref)
		cal_rows.append(ha_row)
	elif Settings.meet_cal_source == MeetingCalendar.SOURCE_ICS:
		var ics_row := HBoxContainer.new()
		ics_row.add_theme_constant_override("separation", 12)
		var ics_l := Ui.label(tr("SET_MEET_ICS_URL"), 18)
		ics_l.custom_minimum_size = Vector2(240, 0)
		ics_row.add_child(ics_l)
		var ics_e := LineEdit.new()
		ics_e.text = Settings.meet_ics_url
		ics_e.placeholder_text = "https://outlook.office365.com/owa/calendar/.../calendar.ics"
		ics_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ics_e.custom_minimum_size = Vector2(300, 40)
		ics_e.text_changed.connect(func(t: String) -> void:
			Settings.meet_ics_url = t.strip_edges()
			game.apply_meetings())
		ics_row.add_child(ics_e)
		var ics_ref := Ui.button(tr("SET_MEET_CAL_SYNC"), 170, 16)
		ics_ref.custom_minimum_size = Vector2(170, 40)
		ics_ref.pressed.connect(func() -> void:
			Settings.save_settings()
			game.apply_meetings()
			if cal != null:
				await cal.refresh())
		ics_row.add_child(ics_ref)
		cal_rows.append(ics_row)
	if Settings.meet_cal_source != MeetingCalendar.SOURCE_NONE and cal != null:
		cal_rows.append(_calendar_status(cal))

	cal_rows.append(Ui.slider_row(tr("SET_MEET_REMIND"), Settings.meet_remind_min, 0, 15, 1,
		func(v: float) -> String: return tr("TRAFFIC_OFF") if roundi(v) == 0 else ("%d min" % roundi(v)),
		func(v: float) -> void: Settings.meet_remind_min = roundi(v), "", W))
	cal_rows.append(Ui.slider_row(tr("SET_MEET_DUCK"), Settings.meet_duck_db, 0.0, 24.0, 2.0,
		func(v: float) -> String: return tr("TRAFFIC_OFF") if v < 0.5 else ("−%d dB" % roundi(v)),
		func(v: float) -> void: Settings.meet_duck_db = v, "", W))
	_group(tr("SET_MEET_CAP"), cal_rows, tr("SET_MEET_ABOUT"))

	# Screenshare PiP card.
	var src_row := HBoxContainer.new()
	src_row.add_theme_constant_override("separation", 12)
	var src_l := Ui.label(tr("SET_SS_SOURCE"), 18)
	src_l.custom_minimum_size = Vector2(240, 0)
	src_row.add_child(src_l)
	var src_opt := OptionButton.new()
	src_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	src_opt.custom_minimum_size = Vector2(280, 40)
	var src_ids: Array[String] = []
	var fill_sources := func() -> void:
		src_opt.clear()
		src_ids.clear()
		src_opt.add_item(tr("SET_SS_AUTO_TEAMS"))
		src_ids.append("")
		if ss != null:
			for s: Dictionary in ss.list_sources():
				src_opt.add_item("[%s] %s" % [str(s.kind).capitalize(), str(s.title)])
				src_ids.append(str(s.id))
		var cur_i := src_ids.find(ss.source_id) if ss != null else 0
		src_opt.selected = maxi(0, cur_i)
	fill_sources.call()
	src_opt.item_selected.connect(func(i: int) -> void:
		if ss != null and i >= 0 and i < src_ids.size():
			ss.source_id = src_ids[i]
			ss.source_label = src_opt.get_item_text(i))
	src_row.add_child(src_opt)
	var ref_src_b := Ui.button(tr("SET_MEET_REFRESH"), 140, 16)
	ref_src_b.custom_minimum_size = Vector2(140, 40)
	ref_src_b.pressed.connect(fill_sources)
	src_row.add_child(ref_src_b)

	var corners := ScreenShareView.CORNERS
	var corner_names := [tr("SET_SS_CORNER_TL"), tr("SET_SS_CORNER_TR"), tr("SET_SS_CORNER_BL"), tr("SET_SS_CORNER_BR")]
	var ss_rows := [
		src_row,
		Ui.toggle_row(tr("SET_SS_AUTO"), Settings.screenshare_auto, func(on: bool) -> void: Settings.screenshare_auto = on),
		Ui.option_row(tr("SET_SS_CORNER"), corner_names, maxi(0, corners.find(Settings.screenshare_corner)), func(i: int) -> void:
			Settings.screenshare_corner = corners[i]
			if ss != null:
				ss.set_corner(corners[i]), "", W),
		Ui.slider_row(tr("SET_SS_FPS"), Settings.screenshare_fps, 5, 30, 5,
			func(v: float) -> String: return "%d fps" % roundi(v),
			func(v: float) -> void: Settings.screenshare_fps = roundi(v), "", W),
		Ui.slider_row(tr("SET_SS_MAX_W"), Settings.screenshare_max_w, 640, 1920, 160,
			func(v: float) -> String: return "%d px" % roundi(v),
			func(v: float) -> void: Settings.screenshare_max_w = roundi(v), "", W),
		Ui.slider_row(tr("SET_SS_OPACITY"), Settings.screenshare_opacity * 100.0, 50.0, 100.0, 5.0,
			func(v: float) -> String: return "%d %%" % roundi(v),
			func(v: float) -> void:
				Settings.screenshare_opacity = v / 100.0
				if ss != null:
					ss.set_pip_opacity(Settings.screenshare_opacity), "", W),
		Ui.toggle_row(tr("SET_SS_TABLET"), Settings.screenshare_tablet, func(on: bool) -> void:
			Settings.screenshare_tablet = on
			if game.rider != null:
				game.rider.set_tablet_visible(on)),
		Ui.wrapped(tr("SET_SS_PRIVACY_NOTE"), 14, Ui.MUTED),
	]
	_group(tr("SET_SS_CAP"), ss_rows, tr("SET_SS_ABOUT"))
	if Mobile.active:
		_hide_last_group()

	var refresh_meet := func() -> void:
		if not is_instance_valid(st_lbl):
			return
		var ok := mc != null and mc.is_connected_client()
		st_lbl.text = ("● " if ok else "○ ") + (mc.status_text() if mc != null else tr("MEET_STATUS_OFF"))
		st_lbl.add_theme_color_override("font_color", Ui.GOOD if ok else Ui.MUTED)
	if mc != null:
		mc.status_changed.connect(refresh_meet)
		mc.state_changed.connect(refresh_meet)
	st_lbl.tree_exiting.connect(func() -> void:
		if mc != null and mc.status_changed.is_connected(refresh_meet):
			mc.status_changed.disconnect(refresh_meet)
		if mc != null and mc.state_changed.is_connected(refresh_meet):
			mc.state_changed.disconnect(refresh_meet))
	refresh_meet.call()


## The companion page for a phone on the same network.
func _companion() -> void:
	var srv: CompanionServer = game.get("companion_server")

	var comp_tog := Ui.toggle_row(tr("SET_COMP_ENABLE"), Settings.companion_enabled, func(on: bool) -> void:
		Settings.companion_enabled = on
		Settings.save_settings()
		game.call("apply_companion"))

	var comp_status_row := Ui.hbox(10)
	var comp_dot := Ui.dot(Ui.MUTED, 11.0)
	var comp_status_lbl := Ui.label("", 17, Ui.MUTED)
	comp_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var comp_clients_lbl := Ui.label("", 16, Ui.SOFT, HORIZONTAL_ALIGNMENT_RIGHT)
	comp_status_row.add_child(comp_dot)
	comp_status_row.add_child(comp_status_lbl)
	comp_status_row.add_child(comp_clients_lbl)

	var pair_box := Ui.hbox(24)
	var qr := QrCode.new()
	qr.custom_minimum_size = Vector2(220, 220)
	pair_box.add_child(qr)

	var pair_info := Ui.vbox(8)
	pair_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pair_info.add_child(Ui.wrapped(tr("SET_COMP_QR_HINT"), 15, Ui.SOFT))
	pair_info.add_child(Ui.caption(tr("SET_COMP_URL")))
	var url_lbl := Ui.label("", 18, Ui.ACCENT)
	pair_info.add_child(url_lbl)
	pair_info.add_child(Ui.caption(tr("SET_COMP_PIN")))
	var pin_lbl := Ui.title("", 30)
	pair_info.add_child(pin_lbl)
	var regen_b := Ui.button(tr("SET_COMP_REGEN"), 280, 17)
	regen_b.pressed.connect(func() -> void:
		if srv != null:
			srv.regenerate_pin())
	pair_info.add_child(regen_b)
	pair_box.add_child(pair_info)

	var comp_note := Ui.wrapped(tr("SET_COMP_WAKELOCK_NOTE"), 14, Ui.MUTED)
	_group(tr("SET_COMP_CAP"), [comp_tog, comp_status_row, pair_box, comp_note], tr("SET_COMP_ABOUT"))

	var refresh_comp := func() -> void:
		if not is_instance_valid(comp_status_lbl):
			return
		var on := srv != null and srv.is_listening()
		pair_box.visible = on
		if on:
			comp_dot.self_modulate = Ui.GOOD
			comp_status_lbl.text = tr("SET_COMP_LISTENING") % srv.port()
			comp_status_lbl.add_theme_color_override("font_color", Ui.GOOD)
			comp_clients_lbl.text = tr("SET_COMP_CLIENTS") % srv.client_count()
			url_lbl.text = srv.lan_url()
			pin_lbl.text = srv.pin()
			qr.set_payload(srv.qr_url())
		elif srv != null and srv.last_error() != "":
			comp_dot.self_modulate = Ui.BAD
			comp_status_lbl.text = tr("SET_COMP_ERROR")
			comp_status_lbl.add_theme_color_override("font_color", Ui.BAD)
			comp_clients_lbl.text = ""
		else:
			comp_dot.self_modulate = Ui.MUTED
			comp_status_lbl.text = tr("SET_COMP_OFF")
			comp_status_lbl.add_theme_color_override("font_color", Ui.MUTED)
			comp_clients_lbl.text = ""

	var on_clients := func(_n: int) -> void:
		refresh_comp.call()

	if srv != null:
		srv.state_changed.connect(refresh_comp)
		srv.clients_changed.connect(on_clients)
	comp_status_lbl.tree_exiting.connect(func() -> void:
		if srv != null and srv.state_changed.is_connected(refresh_comp):
			srv.state_changed.disconnect(refresh_comp)
		if srv != null and srv.clients_changed.is_connected(on_clients):
			srv.clients_changed.disconnect(on_clients))
	refresh_comp.call()


## Configurable coach & dramatic commentator, optional local/cloud AI, and data controls.
func _coach() -> void:
	var ai: CoachAi = game.get("coach_ai")
	var coach: RideCoach = game.get("coach")
	var chars := CoachLines.CHARACTERS
	var char_labels := chars.map(func(id: String) -> String: return tr(str(CoachLines.meta(id).name_key)))
	var char_idx := maxi(0, chars.find(CoachLines.valid(Settings.coach_character)))

	var desc_lbl := Ui.wrapped("", 16, Ui.SOFT)
	var sample_card := PanelContainer.new()
	var sample_sb := Ui.box(Color(1.0, 1.0, 1.0, 0.04), 12, 1, Color(Ui.ACCENT, 0.35))
	sample_sb.content_margin_left = 14
	sample_sb.content_margin_right = 14
	sample_sb.content_margin_top = 10
	sample_sb.content_margin_bottom = 10
	sample_card.add_theme_stylebox_override("panel", sample_sb)
	var sample_row := Ui.hbox(12)
	var sample_ic := Ui.icon("user", 20.0, Ui.ACCENT)
	var sample_lbl := Ui.wrapped("", 17, Ui.TEXT)
	var sample_btn := Ui.button(tr("SET_COACH_SAMPLE_BTN"), 160, 16)
	sample_btn.custom_minimum_size = Vector2(160, 38)
	sample_row.add_child(sample_ic)
	sample_row.add_child(sample_lbl)
	sample_row.add_child(sample_btn)
	sample_card.add_child(sample_row)

	var preview_used := {}
	var show_sample := func() -> void:
		var ch := CoachLines.valid(Settings.coach_character)
		var m: Dictionary = CoachLines.meta(ch)
		desc_lbl.text = tr(str(m.desc_key))
		sample_card.visible = CoachLines.is_active(ch)
		if not sample_card.visible:
			return
		var col: Color = m.color
		sample_sb.border_color = Color(col, 0.42)
		sample_ic.texture = Ui.tex(str(m.icon))
		sample_ic.self_modulate = col
		var lang := CoachLines.lang_code()
		var moment: String = CoachLines.MOMENTS[randi() % CoachLines.MOMENTS.size()]
		var sample_ctx := {
			route = tr("ROUTE_LAKE_LOOP"),
			power_w = 215,
			target_w = 220,
			grade_pct = 6.4,
			rides_total = maxi(1, game.history.rides.size() + 1) if game != null and game.history != null else 12,
			record_label = tr("COACH_SAMPLE_RECORD"),
			secret_name = tr("SECRET_LAKE_MONSTER"),
		}
		var picked := CoachLines.pick_line(ch, moment, lang, preview_used, sample_ctx)
		if picked.is_empty():
			preview_used.clear()
			picked = CoachLines.pick_line(ch, moment, lang, preview_used, sample_ctx)
		if not picked.is_empty():
			preview_used[str(picked.id)] = true
			sample_lbl.text = "“%s”" % str(picked.text)

	sample_btn.pressed.connect(show_sample)

	var char_row := Ui.option_row(tr("SET_COACH_CHAR"), char_labels, char_idx, func(i: int) -> void:
		Settings.coach_character = chars[i]
		Settings.save_settings()
		if coach != null:
			coach.sync_from_settings()
		preview_used.clear()
		show_sample.call(), "", W)

	_group(tr("SET_COACH_CAP"), [char_row, desc_lbl, sample_card], tr("SET_COACH_ABOUT"))
	show_sample.call()

	# Optional AI server connection (local or cloud OpenAI-compatible API).
	var set_ai_visible: Array[Callable] = [Callable()]
	var ai_tog := Ui.toggle_row(tr("SET_COACH_AI_ENABLE"), Settings.coach_ai_enabled, func(on: bool) -> void:
		Settings.coach_ai_enabled = on
		Settings.save_settings()
		if coach != null:
			coach.sync_from_settings()
		if set_ai_visible[0].is_valid():
			set_ai_visible[0].call(on), tr("SET_COACH_AI_HINT"))

	var url_row := HBoxContainer.new()
	url_row.add_theme_constant_override("separation", 12)
	var url_l := Ui.label(tr("SET_COACH_URL"), 18)
	url_l.custom_minimum_size = Vector2(240, 0)
	url_row.add_child(url_l)
	var url_e := LineEdit.new()
	url_e.text = Settings.coach_ai_url
	url_e.placeholder_text = "http://localhost:11434/v1"
	url_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	url_e.custom_minimum_size = Vector2(280, 40)
	url_row.add_child(url_e)

	var model_row := HBoxContainer.new()
	model_row.add_theme_constant_override("separation", 12)
	var model_l := Ui.label(tr("SET_COACH_MODEL"), 18)
	model_l.custom_minimum_size = Vector2(240, 0)
	model_row.add_child(model_l)
	var model_e := LineEdit.new()
	model_e.text = Settings.coach_ai_model
	model_e.placeholder_text = "llama3.2"
	model_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	model_e.custom_minimum_size = Vector2(280, 40)
	model_row.add_child(model_e)

	var key_row := HBoxContainer.new()
	key_row.add_theme_constant_override("separation", 12)
	var key_l := Ui.label(tr("SET_COACH_KEY"), 18)
	key_l.custom_minimum_size = Vector2(240, 0)
	key_row.add_child(key_l)
	var key_e := LineEdit.new()
	key_e.secret = true
	key_e.text = ai.api_key if ai != null else ""
	key_e.placeholder_text = tr("SET_COACH_KEY_HINT")
	key_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	key_e.custom_minimum_size = Vector2(280, 40)
	key_row.add_child(key_e)

	var headers_box := Ui.vbox(4)
	var headers_row := HBoxContainer.new()
	headers_row.add_theme_constant_override("separation", 12)
	var headers_l := Ui.label(tr("SET_COACH_HEADERS"), 18)
	headers_l.custom_minimum_size = Vector2(240, 0)
	headers_row.add_child(headers_l)
	var headers_e := LineEdit.new()
	headers_e.text = Settings.coach_ai_headers
	headers_e.placeholder_text = tr("SET_COACH_HEADERS_PLACEHOLDER")
	headers_e.max_length = CoachAi.MAX_CUSTOM_HEADERS_CHARS
	headers_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	headers_e.custom_minimum_size = Vector2(280, 40)
	headers_row.add_child(headers_e)
	headers_box.add_child(headers_row)
	headers_box.add_child(Ui.wrapped(tr("SET_COACH_HEADERS_HINT"), 15))

	var max_req_row := Ui.slider_row(tr("SET_COACH_MAX_REQ"), float(Settings.coach_ai_max_requests), 3.0, 40.0, 1.0,
		func(v: float) -> String: return "%d" % roundi(v),
		func(v: float) -> void:
			Settings.coach_ai_max_requests = roundi(v)
			if coach != null:
				coach.sync_from_settings(), tr("SET_COACH_MAX_REQ_HINT"), W)

	var no_cap_tog := Ui.toggle_row(tr("SET_COACH_NO_TOKEN_CAP"), Settings.coach_ai_no_token_cap, func(on: bool) -> void:
		Settings.coach_ai_no_token_cap = on
		Settings.save_settings()
		if ai != null:
			ai.no_token_cap = on
		if coach != null:
			coach.sync_from_settings(), tr("SET_COACH_NO_TOKEN_CAP_HINT"))

	var match_style_tog := Ui.toggle_row(tr("SET_COACH_MATCH_STYLE"), Settings.coach_ai_match_style, func(on: bool) -> void:
		Settings.coach_ai_match_style = on
		Settings.save_settings()
		if ai != null:
			ai.match_builtin_style = on
		if coach != null:
			coach.sync_from_settings(), tr("SET_COACH_MATCH_STYLE_HINT"))

	var prompt_box := Ui.vbox(4)
	var prompt_row := HBoxContainer.new()
	prompt_row.add_theme_constant_override("separation", 12)
	var prompt_l := Ui.label(tr("SET_COACH_PROMPT"), 18)
	prompt_l.custom_minimum_size = Vector2(240, 0)
	prompt_row.add_child(prompt_l)
	var prompt_e := LineEdit.new()
	prompt_e.text = Settings.coach_ai_custom_prompt
	prompt_e.placeholder_text = tr("SET_COACH_PROMPT_PLACEHOLDER")
	prompt_e.max_length = CoachAi.MAX_CUSTOM_PROMPT_CHARS
	prompt_e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prompt_e.custom_minimum_size = Vector2(280, 40)
	prompt_row.add_child(prompt_e)
	prompt_box.add_child(prompt_row)
	prompt_box.add_child(Ui.wrapped(tr("SET_COACH_PROMPT_HINT"), 15))

	var act_row := Ui.hbox(12)
	var test_b := Ui.button(tr("SET_COACH_TEST"), 200, 16)
	test_b.custom_minimum_size = Vector2(200, 40)
	var clear_b := Ui.button(tr("SET_COACH_CLEAR_KEY"), 180, 16)
	clear_b.custom_minimum_size = Vector2(180, 40)
	act_row.add_child(test_b)
	act_row.add_child(clear_b)

	var ai_status := Ui.wrapped("", 16, Ui.MUTED)
	var ai_reply := Ui.wrapped("", 15, Ui.SOFT)
	ai_reply.visible = false

	var ai_details := Ui.vbox(12)
	ai_details.add_child(Ui.hsep(0.06))
	var detail_rows: Array[Control] = [url_row, model_row, key_row, headers_box, max_req_row, no_cap_tog, match_style_tog, prompt_box, act_row, ai_status, ai_reply]
	for i in detail_rows.size():
		if i > 0 and detail_rows[i] != ai_reply:
			ai_details.add_child(Ui.hsep(0.06))
		ai_details.add_child(detail_rows[i])

	_group(tr("SET_COACH_AI_CAP"), [ai_tog], tr("SET_COACH_AI_ABOUT"))
	ai_tog.get_parent().add_child(ai_details)

	var refresh_ai := func() -> void:
		if not is_instance_valid(ai_status):
			return
		if ai != null and ai.connected:
			ai_status.text = "● " + tr("SET_COACH_STATUS_OK")
			ai_status.add_theme_color_override("font_color", Ui.GOOD)
		elif ai != null and ai.last_error != "":
			ai_status.text = "● " + ai.last_error
			ai_status.add_theme_color_override("font_color", Ui.BAD)
		elif ai != null and ai.is_configured():
			ai_status.text = "○ " + tr("SET_COACH_STATUS_READY")
			ai_status.add_theme_color_override("font_color", Ui.ACCENT)
		else:
			ai_status.text = "○ " + tr("SET_COACH_STATUS_OFF")
			ai_status.add_theme_color_override("font_color", Ui.MUTED)
		test_b.disabled = ai == null or not ai.is_configured()
		clear_b.disabled = ai == null or ai.api_key.strip_edges() == ""

	url_e.text_changed.connect(func(t: String) -> void:
		Settings.coach_ai_url = t.strip_edges()
		if ai != null:
			ai.base_url = Settings.coach_ai_url
			ai.connected = false
			key_e.text = ai.api_key
		refresh_ai.call())
	model_e.text_changed.connect(func(t: String) -> void:
		Settings.coach_ai_model = t.strip_edges()
		if ai != null:
			ai.model = Settings.coach_ai_model
			ai.connected = false
		refresh_ai.call())
	key_e.text_changed.connect(func(t: String) -> void:
		if ai != null:
			ai.api_key = t.strip_edges()
			ai.save_secrets()
		refresh_ai.call())
	headers_e.text_changed.connect(func(t: String) -> void:
		Settings.coach_ai_headers = CoachAi.sanitize_custom_headers(t)
		if ai != null:
			ai.custom_headers = Settings.coach_ai_headers
			ai.connected = false
		refresh_ai.call())
	prompt_e.text_changed.connect(func(t: String) -> void:
		Settings.coach_ai_custom_prompt = CoachAi.sanitize_custom_prompt(t)
		if ai != null:
			ai.custom_prompt = Settings.coach_ai_custom_prompt
		ai.custom_headers = Settings.coach_ai_headers)
	test_b.pressed.connect(func() -> void:
		Settings.save_settings()
		if ai == null:
			return
		ai.base_url = Settings.coach_ai_url
		ai.model = Settings.coach_ai_model
		ai.no_token_cap = Settings.coach_ai_no_token_cap
		ai.match_builtin_style = Settings.coach_ai_match_style
		ai.custom_prompt = Settings.coach_ai_custom_prompt
		ai.custom_headers = Settings.coach_ai_headers
		ai.save_secrets()
		test_b.disabled = true
		ai_reply.visible = false
		ai_status.text = "● " + tr("SET_COACH_TESTING")
		ai_status.add_theme_color_override("font_color", Ui.ACCENT)
		var ch := Settings.coach_character if CoachLines.is_active(Settings.coach_character) else CoachLines.ENCOURAGING
		var res := await ai.test_connection(ch)
		if is_instance_valid(ai_reply) and bool(res.get("ok", false)) and str(res.get("reply", "")) != "":
			ai_reply.text = "“%s”" % str(res.reply)
			ai_reply.visible = true
		refresh_ai.call())
	clear_b.pressed.connect(func() -> void:
		if ai != null:
			ai.clear_key()
		key_e.text = ""
		ai_reply.visible = false
		refresh_ai.call())

	if ai != null:
		ai.status_changed.connect(refresh_ai)
	ai_status.tree_exiting.connect(func() -> void:
		if ai != null and ai.status_changed.is_connected(refresh_ai):
			ai.status_changed.disconnect(refresh_ai))
	refresh_ai.call()

	# Data & privacy controls: transparent list + per-item opt-in toggles.
	var sync_priv := func() -> void:
		Settings.save_settings()
		if coach != null:
			coach.sync_from_settings()
	var priv_rows := [
		Ui.wrapped(tr("SET_COACH_SENT_ALWAYS"), 15, Ui.SOFT),
		Ui.wrapped(tr("SET_COACH_SENT_NEVER"), 15, Ui.MUTED),
		Ui.toggle_row(tr("SET_COACH_SHARE_NAME"), Settings.coach_share_name, func(on: bool) -> void:
			Settings.coach_share_name = on
			sync_priv.call()),
		Ui.toggle_row(tr("SET_COACH_SHARE_WEIGHT"), Settings.coach_share_weight, func(on: bool) -> void:
			Settings.coach_share_weight = on
			sync_priv.call()),
		Ui.toggle_row(tr("SET_COACH_SHARE_HR"), Settings.coach_share_hr, func(on: bool) -> void:
			Settings.coach_share_hr = on
			sync_priv.call()),
		Ui.toggle_row(tr("SET_COACH_SHARE_HISTORY"), Settings.coach_share_history, func(on: bool) -> void:
			Settings.coach_share_history = on
			sync_priv.call()),
		Ui.wrapped(tr("SET_COACH_KEY_LOCAL_NOTE"), 14, Ui.MUTED),
	]
	_group(tr("SET_COACH_PRIVACY_CAP"), priv_rows, tr("SET_COACH_PRIVACY_ABOUT"))
	var priv_card := _body.get_child(-1) as Control
	var priv_gap := _body.get_child(-2) as Control
	set_ai_visible[0] = func(on: bool) -> void:
		ai_details.visible = on
		priv_card.visible = on
		priv_gap.visible = on
	set_ai_visible[0].call(Settings.coach_ai_enabled)


func _pct(v: float) -> String:
	return "%d %%" % roundi(v * 100.0)


func _audio() -> void:
	var rows := []
	for d: Array in [["Master", "SET_VOL_MASTER"], ["Ride", "SET_VOL_RIDE"], ["Ambience", "SET_VOL_AMBIENCE"], ["Cues", "SET_VOL_CUES"], ["UI", "SET_VOL_UI"]]:
		var bus: String = d[0]
		rows.append(Ui.slider_row(tr(d[1]), Settings.volume[bus], 0.0, 1.0, 0.05, _pct, func(v: float) -> void:
			Settings.volume[bus] = v
			Settings.apply_audio()
			if bus == "UI":
				Sfx.play("click")
			elif bus == "Cues":
				Sfx.cue("tick"), "", W))
	_group("", rows)
	var mode_labels := [tr("TRAFFIC_OFF"), "−6 dB", "−12 dB", "−18 dB", tr("SET_MUSIC_DUCK_MUTE")]
	var mode_idx := maxi(0, Settings.MUSIC_DUCK_MODES.find(Settings.music_duck_mode))
	_group(tr("SET_MUSIC_AUDIO_CAP"), [
		Ui.option_row(tr("SET_MUSIC_DUCK"), mode_labels, mode_idx, func(i: int) -> void:
			Settings.music_duck_mode = Settings.MUSIC_DUCK_MODES[i]
			Settings.apply_audio(), tr("SET_MUSIC_DUCK_HINT"), W),
		Ui.toggle_row(tr("SET_MUSIC_KEEP_RIDE"), Settings.music_keep_ride, func(on: bool) -> void:
			Settings.music_keep_ride = on
			Settings.apply_audio(), tr("SET_MUSIC_KEEP_RIDE_HINT")),
		Ui.toggle_row(tr("SET_MUSIC_KEEP_CUES"), Settings.music_keep_cues, func(on: bool) -> void:
			Settings.music_keep_cues = on
			Settings.apply_audio(), tr("SET_MUSIC_KEEP_CUES_HINT")),
	])
	_body.add_child(Ui.gap(14))
	_body.add_child(Ui.wrapped(tr("SET_AUDIO_NOTE"), 16))


func _graphics() -> void:
	var weather := Ui.option_row(tr("SET_WEATHER"), [tr("WEATHER_DRY"), tr("WEATHER_CHANGEABLE")], Settings.weather, func(i: int) -> void:
		Settings.weather = i
		game.apply_quality(), tr("SET_WEATHER_HINT"), W)
	if Mobile.active:       # the preset and the 3D resolution are the phone's own: it adapts them to its chip
		_group("", [weather])
	else:
		_quality_group(weather)
	_display_group()


## The preset and the resolution of the 3D world, with the weather: a computer's choice.
func _quality_group(weather: Control) -> void:
	var names := Settings.QUALITY_NAMES.map(func(k: String) -> String: return tr(k))
	var quality := Ui.option_row(tr("SET_QUALITY"), names, Settings.quality, func(i: int) -> void:
		await game.set_quality(i)
		_show()
		((_body.get_child(0).get_child(0).get_child(0) as Control).get_child(1) as Control).grab_focus(), tr("SET_QUALITY_INFO_%d" % Settings.quality), W)
	var scale := Ui.slider_row(tr("SET_RENDER_SCALE"), Settings.render_scale, 0.5, 1.0, 0.01,
		func(v: float) -> String: return "%d %%" % roundi(v * 100.0),
		func(v: float) -> void:
			Settings.render_scale = v
			game.apply_quality(), tr("SET_RENDER_SCALE_HINT"), W)
	_group("", [quality, scale, weather])


func _display_group() -> void:
	var fps_labels := [tr("SET_FPS_UNLIMITED"), "60 fps", "120 fps"]
	var fps_idx := maxi(0, Settings.FPS_CAPS.find(Settings.max_fps))
	var screen_rows := [] if Mobile.active else [     # a phone app always fills its screen
		Ui.toggle_row(tr("SET_FULLSCREEN"), Settings.fullscreen, func(on: bool) -> void:
			Settings.fullscreen = on
			Settings.apply_display()),
		Ui.toggle_row(tr("SET_VSYNC"), Settings.vsync, func(on: bool) -> void:
			Settings.vsync = on
			Settings.apply_display())]
	_group("", screen_rows + [
		Ui.option_row(tr("SET_FPS_CAP"), fps_labels, fps_idx, func(i: int) -> void:
			Settings.max_fps = Settings.FPS_CAPS[i]
			Settings.apply_display(), "", W),
		Ui.toggle_row(tr("SET_FPS"), Settings.show_fps, func(on: bool) -> void: Settings.show_fps = on)])
	_body.add_child(Ui.gap(14))
	_body.add_child(Ui.label(tr("SET_GPU") % RenderingServer.get_video_adapter_name(), 16, Ui.MUTED))


func _ride() -> void:
	var units := ["metric", "imperial"]
	var langs: Array[String] = [""]
	langs.append_array(Settings.LANGUAGES)
	var lang_labels: Array[String] = [tr("SET_LANG_SYSTEM")]
	lang_labels.append_array(Settings.LANGUAGE_NAMES)
	_group(tr("SET_GROUP_GENERAL"), [
		Ui.option_row(tr("SET_LANGUAGE"), lang_labels, maxi(0, langs.find(Settings.language)), func(i: int) -> void:
			Settings.language = langs[i]
			if langs[i] == "":
				TranslationServer.set_locale(OS.get_locale_language())
			Settings.apply_language()
			Settings.save_settings()
			game.reload_menus(), "", W),
		Ui.option_row(tr("SET_UNITS"), [tr("SET_METRIC"), tr("SET_IMPERIAL")], units.find(Settings.units), func(i: int) -> void:
			Settings.units = units[i]
			_show(), "", W),
		Ui.slider_row(tr("SET_WEEKLY_GOAL"), game.history.weekly_goal_min, 60, 900, 15,
			func(v: float) -> String: return Ui.fmt_hours(v * 60.0),
			func(v: float) -> void:
				game.history.weekly_goal_min = roundi(v)
				game.history.save_history(), "", W)])
	var cams: Array = game.GAME_CAMS
	_group(tr("HOME_TRAINER"), [
		Ui.slider_row(tr("RIDE_DIFFICULTY"), Settings.difficulty * 100.0, 0.0, 100.0, 5.0,
			func(v: float) -> String: return "%d %%" % roundi(v),
			func(v: float) -> void:
				Settings.difficulty = v / 100.0
				game.trainer.difficulty = Settings.difficulty, tr("RIDE_DIFFICULTY_NOTE"), W)])
	_virtual_shifting_group()
	_fan_group()
	_group("", [
		Ui.option_row(tr("SET_CAMERA"), cams.map(func(c: String) -> String: return tr("CAM_" + c.to_upper())), maxi(0, cams.find(Settings.camera)), func(i: int) -> void:
			Settings.camera = cams[i]
			if game.is_riding():
				game.set_camera(cams[i]), "", W),
		Ui.toggle_row(tr("SET_RIDER_PHYSIQUE"), Settings.rider_physique, func(on: bool) -> void:
			Settings.rider_physique = on
			game.apply_profile(), tr("SET_RIDER_PHYSIQUE_HINT"))])
	if Mobile.active:       # a phone always shows the essentials
		return
	var extras: Array[Control] = [
		Ui.toggle_row(tr("SET_SHOW_RIDE_KJ"), Settings.show_ride_kj, func(on: bool) -> void:
			Settings.show_ride_kj = on),
		Ui.toggle_row(tr("SET_SHOW_POWER_ANALOGIES"), Settings.show_power_analogies, func(on: bool) -> void:
			Settings.show_power_analogies = on),
	]
	var show_extras := func() -> void:
		for row in extras:
			row.visible = not Settings.hud_essentials
	show_extras.call()
	_group(tr("SET_GROUP_HUD"), [Ui.option_row(tr("SET_HUD_VALUES"), [tr("SET_HUD_ALL"), tr("SET_HUD_ESSENTIALS")], 1 if Settings.hud_essentials else 0, func(i: int) -> void:
		Settings.hud_essentials = i == 1
		show_extras.call(), tr("SET_HUD_VALUES_NOTE"), W)] + extras)


func _virtual_shifting_group() -> void:
	var active_bike := RidePhysics.valid_bike(str(game.ride_options.get("bike", Settings.bike_type)))
	if _vshift_bike == "" or not RidePhysics.BIKES.has(_vshift_bike):
		_vshift_bike = active_bike
	var cfg := Settings.get_bike_gearing(_vshift_bike)
	var bike_names := RidePhysics.BIKES.map(func(id: String) -> String: return tr("BIKE_" + id.to_upper()))
	var preset_names := VirtualGearing.PRESET_IDS.map(func(pid: String) -> String: return tr(VirtualGearing.preset_name_key(pid)))
	var summary_lbl := Ui.label("", 15, Ui.MUTED)
	var range_bar := Control.new()
	range_bar.custom_minimum_size = Vector2(0, 26)
	var bar_state := [cfg]

	var update_preview := func(c: Dictionary) -> void:
		bar_state[0] = c
		var m := VirtualGearing.summary_metrics(c)
		summary_lbl.text = tr("SET_VSHIFT_SUMMARY") % [int(m.count), float(m.min_ratio), float(m.max_ratio), roundi(float(m.range_pct)), float(m.avg_step_pct)]
		range_bar.queue_redraw()

	range_bar.draw.connect(func() -> void:
		var c: Dictionary = bar_state[0]
		var rs := VirtualGearing.ratios_for(c)
		var sz := range_bar.size
		var y_mid := sz.y * 0.5
		var lo_scale := 0.50
		var hi_scale := 6.00
		var to_x := func(r: float) -> float:
			return clampf((r - lo_scale) / (hi_scale - lo_scale), 0.0, 1.0) * sz.x
		range_bar.draw_rect(Rect2(Vector2(0.0, y_mid - 3.0), Vector2(sz.x, 6.0)), Color(1, 1, 1, 0.12))
		var x0: float = to_x.call(rs[0])
		var x1: float = to_x.call(rs[rs.size() - 1])
		range_bar.draw_rect(Rect2(Vector2(x0, y_mid - 3.0), Vector2(maxf(x1 - x0, 2.0), 6.0)), Color(Ui.ACCENT, 0.45))
		for r in rs:
			var xr: float = to_x.call(r)
			range_bar.draw_line(Vector2(xr, y_mid - 8.0), Vector2(xr, y_mid + 8.0), Ui.ACCENT, 2.0)
		var xref: float = to_x.call(VirtualGearing.FALLBACK_REF_RATIO)
		range_bar.draw_line(Vector2(xref, 2.0), Vector2(xref, sz.y - 2.0), Color(1, 1, 1, 0.35), 1.0))

	var rows := [
		Ui.toggle_row(tr("SET_VIRTUAL_SHIFT"), Settings.virtual_shifting, func(on: bool) -> void:
			Settings.virtual_shifting = on
			game.trainer.set_virtual_shifting(on)),
		Ui.toggle_row(tr("SET_SWAP_SHIFTERS"), Settings.swap_shifters, func(on: bool) -> void:
			Settings.swap_shifters = on
			game.trainer.swap_shifters = on),
		Ui.option_row(tr("SET_VSHIFT_BIKE"), bike_names, maxi(0, RidePhysics.BIKES.find(_vshift_bike)), func(i: int) -> void:
			_vshift_bike = RidePhysics.BIKES[i]
			_show(), tr("SET_VSHIFT_BIKE_HINT"), W),
		Ui.option_row(tr("SET_VSHIFT_PRESET"), preset_names, maxi(0, VirtualGearing.PRESET_IDS.find(str(cfg.preset))), func(i: int) -> void:
			var next_pid := VirtualGearing.PRESET_IDS[i]
			var cur := Settings.get_bike_gearing(_vshift_bike)
			cur.preset = next_pid
			if next_pid != VirtualGearing.PRESET_CUSTOM:
				cur.gear = VirtualGearing.default_gear(cur)
			var clean := Settings.set_bike_gearing(_vshift_bike, cur)
			game.apply_bike_gearing(_vshift_bike, true)
			update_preview.call(clean)
			_show(), "", W),
	]

	if str(cfg.preset) == VirtualGearing.PRESET_CUSTOM:
		rows.append(Ui.slider_row(tr("SET_VSHIFT_STEPS"), float(cfg.steps), float(VirtualGearing.CUSTOM_MIN_STEPS), float(VirtualGearing.CUSTOM_MAX_STEPS), 1.0,
			func(v: float) -> String: return "%d" % roundi(v),
			func(v: float) -> void:
				var cur := Settings.get_bike_gearing(_vshift_bike)
				cur.steps = roundi(v)
				var clean := Settings.set_bike_gearing(_vshift_bike, cur)
				game.apply_bike_gearing(_vshift_bike, true)
				update_preview.call(clean), "", W))
		rows.append(Ui.slider_row(tr("SET_VSHIFT_MIN_RATIO"), float(cfg.min_ratio), VirtualGearing.CUSTOM_MIN_RATIO_LO, VirtualGearing.CUSTOM_MIN_RATIO_HI, 0.05,
			func(v: float) -> String: return "%.2f×" % v,
			func(v: float) -> void:
				var cur := Settings.get_bike_gearing(_vshift_bike)
				cur.min_ratio = v
				if float(cur.max_ratio) < v + VirtualGearing.CUSTOM_MIN_SPAN:
					cur.max_ratio = v + VirtualGearing.CUSTOM_MIN_SPAN
				var clean := Settings.set_bike_gearing(_vshift_bike, cur)
				game.apply_bike_gearing(_vshift_bike, true)
				update_preview.call(clean), "", W))
		rows.append(Ui.slider_row(tr("SET_VSHIFT_MAX_RATIO"), float(cfg.max_ratio), VirtualGearing.CUSTOM_MAX_RATIO_LO, VirtualGearing.CUSTOM_MAX_RATIO_HI, 0.05,
			func(v: float) -> String: return "%.2f×" % v,
			func(v: float) -> void:
				var cur := Settings.get_bike_gearing(_vshift_bike)
				cur.max_ratio = v
				var clean := Settings.set_bike_gearing(_vshift_bike, cur)
				game.apply_bike_gearing(_vshift_bike, true)
				update_preview.call(clean), "", W))

	var preview_box := Ui.vbox(6)
	preview_box.add_child(summary_lbl)
	preview_box.add_child(range_bar)
	rows.append(preview_box)
	update_preview.call(cfg)
	_group(tr("SET_GROUP_VSHIFT"), rows)


func _fan_group() -> void:
	var cfg := FanControl.sanitize_config(Settings.fan_config)
	var mode := str(cfg.mode)
	var mode_labels := FanControl.MODES.map(func(m: String) -> String: return tr(FanControl.mode_name_key(m)))
	var step_labels := FanControl.POWER_STEPS.map(func(s: int) -> String: return "%d %%" % s)
	var summary_lbl := Ui.label(FanControl.summary_text(cfg, Settings.units), 15, Ui.MUTED)

	var apply_fan := func(next_cfg: Dictionary) -> Dictionary:
		var clean := FanControl.sanitize_config(next_cfg)
		Settings.fan_config = clean
		if game != null and game.trainer != null:
			game.trainer.set_fan_config(clean)
		summary_lbl.text = FanControl.summary_text(clean, Settings.units)
		return clean

	var rows := [
		Ui.option_row(tr("SET_FAN_MODE"), mode_labels, maxi(0, FanControl.MODES.find(mode)), func(i: int) -> void:
			var cur := FanControl.sanitize_config(Settings.fan_config)
			cur.mode = FanControl.MODES[i]
			apply_fan.call(cur)
			_show(), "", W),
	]

	if mode == FanControl.MODE_FIXED:
		var step := int(cfg.fixed_step_pct)
		rows.append(Ui.slider_row(tr("SET_FAN_POWER"), float(cfg.fixed_pct), 0.0, 100.0, float(step),
			func(v: float) -> String: return "%d %%" % roundi(v),
			func(v: float) -> void:
				var cur := FanControl.sanitize_config(Settings.fan_config)
				cur.fixed_pct = roundi(v)
				apply_fan.call(cur), "", W))
		rows.append(Ui.option_row(tr("SET_FAN_STEP"), step_labels, maxi(0, FanControl.POWER_STEPS.find(step)), func(i: int) -> void:
			var cur := FanControl.sanitize_config(Settings.fan_config)
			cur.fixed_step_pct = FanControl.POWER_STEPS[i]
			apply_fan.call(cur)
			_show(), "", W))
	elif mode == FanControl.MODE_SPEED:
		var imp := Settings.units == "imperial"
		var factor := 0.621371 if imp else 1.0
		var unit_s := "mph" if imp else "km/h"
		var show_limits := func(clean: Dictionary) -> void:      # one of them may have moved the other
			Ui.show_slider(rows[1], float(clean.speed_min_kmh) * factor)
			Ui.show_slider(rows[2], float(clean.speed_max_kmh) * factor)
		rows.append(Ui.slider_row(tr("SET_FAN_SPEED_MIN"), float(cfg.speed_min_kmh) * factor,
			0.0, 25.0 if imp else FanControl.SPEED_MIN_HI, 1.0,
			func(v: float) -> String: return "%d %s" % [roundi(v), unit_s],
			func(v: float) -> void:
				var cur := FanControl.sanitize_config(Settings.fan_config)
				cur.speed_min_kmh = snappedf(v / factor, 1.0)
				if float(cur.speed_max_kmh) < float(cur.speed_min_kmh) + FanControl.SPEED_MIN_SPAN:
					cur.speed_max_kmh = float(cur.speed_min_kmh) + FanControl.SPEED_MIN_SPAN
				show_limits.call(apply_fan.call(cur)), "", W))
		rows.append(Ui.slider_row(tr("SET_FAN_SPEED_MAX"), float(cfg.speed_max_kmh) * factor,
			10.0 if imp else FanControl.SPEED_MAX_LO, 50.0 if imp else FanControl.SPEED_MAX_HI, 1.0,
			func(v: float) -> String: return "%d %s" % [roundi(v), unit_s],
			func(v: float) -> void:
				var cur := FanControl.sanitize_config(Settings.fan_config)
				cur.speed_max_kmh = snappedf(v / factor, 1.0)
				show_limits.call(apply_fan.call(cur)), "", W))
		rows.append(Ui.slider_row(tr("SET_FAN_MIN_POWER"), float(cfg.speed_min_fan_pct), 0.0, float(FanControl.MIN_FAN_MAX), 5.0,
			func(v: float) -> String: return "%d %%" % roundi(v),
			func(v: float) -> void:
				var cur := FanControl.sanitize_config(Settings.fan_config)
				cur.speed_min_fan_pct = roundi(v)
				apply_fan.call(cur), "", W))
		rows.append(Ui.option_row(tr("SET_FAN_STEP"), step_labels, maxi(0, FanControl.POWER_STEPS.find(int(cfg.speed_step_pct))), func(i: int) -> void:
			var cur := FanControl.sanitize_config(Settings.fan_config)
			cur.speed_step_pct = FanControl.POWER_STEPS[i]
			apply_fan.call(cur), "", W))
		rows.append(summary_lbl)
	else:
		var show_limits := func(clean: Dictionary) -> void:
			Ui.show_slider(rows[1], float(clean.hr_min_bpm))
			Ui.show_slider(rows[2], float(clean.hr_max_bpm))
		rows.append(Ui.slider_row(tr("SET_FAN_HR_MIN"), float(cfg.hr_min_bpm), float(FanControl.HR_MIN_LO), float(FanControl.HR_MIN_HI), 5.0,
			func(v: float) -> String: return "%d bpm" % roundi(v),
			func(v: float) -> void:
				var cur := FanControl.sanitize_config(Settings.fan_config)
				cur.hr_min_bpm = roundi(v)
				if int(cur.hr_max_bpm) < int(cur.hr_min_bpm) + FanControl.HR_MIN_SPAN:
					cur.hr_max_bpm = int(cur.hr_min_bpm) + FanControl.HR_MIN_SPAN
				show_limits.call(apply_fan.call(cur)), "", W))
		rows.append(Ui.slider_row(tr("SET_FAN_HR_MAX"), float(cfg.hr_max_bpm), float(FanControl.HR_MAX_LO), float(FanControl.HR_MAX_HI), 5.0,
			func(v: float) -> String: return "%d bpm" % roundi(v),
			func(v: float) -> void:
				var cur := FanControl.sanitize_config(Settings.fan_config)
				cur.hr_max_bpm = roundi(v)
				show_limits.call(apply_fan.call(cur)), "", W))
		rows.append(Ui.slider_row(tr("SET_FAN_MIN_POWER"), float(cfg.hr_min_fan_pct), 0.0, float(FanControl.MIN_FAN_MAX), 5.0,
			func(v: float) -> String: return "%d %%" % roundi(v),
			func(v: float) -> void:
				var cur := FanControl.sanitize_config(Settings.fan_config)
				cur.hr_min_fan_pct = roundi(v)
				apply_fan.call(cur), "", W))
		rows.append(Ui.option_row(tr("SET_FAN_STEP"), step_labels, maxi(0, FanControl.POWER_STEPS.find(int(cfg.hr_step_pct))), func(i: int) -> void:
			var cur := FanControl.sanitize_config(Settings.fan_config)
			cur.hr_step_pct = FanControl.POWER_STEPS[i]
			apply_fan.call(cur), "", W))
		rows.append(summary_lbl)

	_group(tr("SET_GROUP_FAN"), rows)
