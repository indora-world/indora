# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name DevicesScreen
extends MenuScreen
## What is connected: trainer, heart rate, cadence and shifters, what else is in
## sight, help when something is missing, and the simulator switch. Opened from
## the navigation bar, from the pause menu, or in front of a ride when there is
## no trainer.

const CARDS := [["trainer", "bike", "DEV_TRAINER", "W"], ["heart_rate", "heart", "DEV_HEART", "bpm"],
	["cadence", "cadence", "DEV_CADENCE", "rpm"], ["shifter", "swap", "DEV_SHIFTERS", ""],
	["fan", "device_fan", "DEV_FAN", "%"]]

var ride: Dictionary = {}     # {opts, workout, ftp} while a ride waits for a trainer

var _cards := {}
var _banner: PanelContainer
var _banner_title: Label
var _banner_text: Label
var _start: Button
var _allow: Button             # a phone: lets the app use Bluetooth
var _use_sim: Button
var _search: Button
var _nearby: VBoxContainer
var _sim_switch: CheckButton
var _scan_lbl: Label
var _listed := "?"


func build() -> void:
	nav = "devices"
	var t: TrainerService = game.trainer
	t.watching = true
	var col := page(tr("DEV_TITLE"))
	if Mobile.active:      # more than a phone's height holds: the whole page scrolls
		col = MenuScreen.scroller(col, 14)

	_banner = PanelContainer.new()
	var sb := Ui.box(Color(Ui.ACCENT, 0.16), 16, 1, Color(Ui.ACCENT, 0.55))
	sb.set_content_margin_all(20)
	_banner.add_theme_stylebox_override("panel", sb)
	col.add_child(_banner)
	var row := Ui.hbox(18)
	_banner.add_child(row)
	var words := Ui.vbox(4)
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_banner_title = Ui.label("", 24, Color.WHITE)
	_banner_title.add_theme_font_override("font", Ui.bold())
	words.add_child(_banner_title)
	_banner_text = Ui.wrapped("", 17, Ui.SOFT)
	words.add_child(_banner_text)
	row.add_child(words)
	_use_sim = Ui.button(tr("DEV_USE_SIM"), 260, 19, false, "keys")
	_use_sim.pressed.connect(func() -> void: game.trainer.set_simulator(true))
	_use_sim.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_use_sim)
	_allow = Ui.button("", 230, 20, true)
	_allow.pressed.connect(_allow_bluetooth)
	_allow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_allow)
	_start = Ui.button(tr("DEV_START_RIDE"), 230, 20, true, "play")
	_start.pressed.connect(_start_ride)
	_start.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_start)

	var cards := Ui.hbox(16)
	col.add_child(cards)
	for c: Array in CARDS:
		cards.add_child(_make_card(c))

	var lower := Ui.hbox(16)
	lower.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(lower)
	var left := Ui.card(lower, 22, 0.78, 10)
	var left_panel: Control = left.get_parent()
	left_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_panel.size_flags_stretch_ratio = 1.25
	var head := Ui.hbox(14)
	var cap := Ui.caption(tr("DEV_NEARBY"))
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(cap)
	_scan_lbl = Ui.label("", 15, Ui.MUTED)
	head.add_child(_scan_lbl)
	_search = Ui.button(tr("HOME_SEARCH"), 220, 17, false, "link")
	_search.pressed.connect(func() -> void: game.trainer.rescan())
	head.add_child(_search)
	left.add_child(head)
	if Mobile.active:
		_nearby = Ui.vbox(8)
		left.add_child(_nearby)
	else:
		_nearby = MenuScreen.scroller(left, 8)

	var right := Ui.card(lower, 22, 0.78, 12)
	var right_panel: Control = right.get_parent()
	right_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_child(Ui.caption(tr("DEV_TIPS_TITLE")))
	for key: String in ["DEV_TIP_POWER", "DEV_TIP_APPS", "DEV_TIP_BT", "DEV_TIP_STRAP"]:
		var tip := Ui.hbox(10)
		var bullet := Ui.label("•", 17, Ui.ACCENT)
		bullet.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		tip.add_child(bullet)
		tip.add_child(Ui.wrapped(tr(Mobile.text_key(key) if key == "DEV_TIP_BT" else key), 16, Ui.SOFT))
		right.add_child(tip)
	right.add_child(Ui.spring())
	right.add_child(Ui.hsep())
	var sim_row := Ui.toggle_row(tr("DEV_SIM"), t.simulated, func(on: bool) -> void: game.trainer.set_simulator(on), tr(Mobile.text_key("DEV_SIM_HINT")), 320)
	_sim_switch = sim_row.get_child(1)
	right.add_child(sim_row)

	t.devices_changed.connect(_sync)
	t.shifter_status_changed.connect(func(_x: String) -> void: _sync())
	t.fan_changed.connect(func(_p: int, _m: String, _c: bool) -> void: _sync())
	_sync()
	if t.has_bluetooth() and not t.scanning:
		t.rescan()


func _exit_tree() -> void:
	if game != null and game.trainer != null:
		game.trainer.watching = false


func first_focus() -> Control:
	if _start.visible and not _start.disabled:
		return _start
	if _allow.visible:
		return _allow
	return _use_sim if _use_sim.visible else _search


## Android's own question, or the settings when it does not ask any more.
func _allow_bluetooth() -> void:
	if Mobile.asks_for_bluetooth(Settings.bluetooth_asked):
		Settings.bluetooth_asked = true
		Settings.save_settings()
		OS.request_permissions()
	else:
		Mobile.open_app_settings()


func _make_card(c: Array) -> Control:
	var panel := PanelContainer.new()
	var sb := Ui.box(Color(Ui.INK, 0.78), 18, 1, Ui.LINE)
	sb.set_content_margin_all(20)
	panel.add_theme_stylebox_override("panel", sb)
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(0, 260)
	var v := Ui.vbox(8)
	panel.add_child(v)
	var head := Ui.hbox(10)
	var symbol := Ui.icon(c[1], 30, Ui.ACCENT)
	head.add_child(symbol)
	var title := Ui.label(tr(c[2]), 21, Color.WHITE)
	title.add_theme_font_override("font", Ui.bold())
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	head.add_child(title)
	v.add_child(head)
	var state := Ui.hbox(8)
	var dot := Ui.dot()
	state.add_child(dot)
	var state_lbl := Ui.label("", 16, Ui.SOFT)
	state.add_child(state_lbl)
	v.add_child(state)
	var name_lbl := Ui.label("", 17, Color.WHITE)
	name_lbl.clip_text = true
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(name_lbl)
	var big := Ui.hbox(6)
	var value := Ui.title("–", 46)
	big.add_child(value)
	var unit := Ui.label(c[3], 18, Ui.MUTED)
	unit.size_flags_vertical = Control.SIZE_SHRINK_END
	big.add_child(unit)
	v.add_child(big)
	var detail := Ui.wrapped("", 15)
	detail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(detail)
	var button := Ui.button("", 0, 17)
	button.pressed.connect(_card_action.bind(c[0]))
	v.add_child(button)
	_cards[c[0]] = {dot = dot, state = state_lbl, name = name_lbl, value = value, unit = unit, detail = detail, button = button}
	return panel


func _card_action(kind: String) -> void:
	var t: TrainerService = game.trainer
	var d := t.device_of(kind)
	if d.is_empty():
		t.rescan()
	elif d.state == "failed":
		t.connect_to(d.address)
	else:
		t.disconnect_from(d.address)


func _sync() -> void:
	var t: TrainerService = game.trainer
	for c: Array in CARDS:
		var kind: String = c[0]
		var w: Dictionary = _cards[kind]
		var d := t.device_of(kind)
		var state := str(d.get("state", ""))
		var col := Ui.MUTED
		var text := tr("DEV_STATE_NONE")
		var button := ""
		var detail := tr("DEV_NONE_" + kind.to_upper())
		var names := str(d.get("name", ""))
		match state:
			"connected":
				col = Ui.GOOD
				text = tr("DEV_STATE_ON")
				button = tr("DEV_DISCONNECT")
				detail = tr("DEV_BATTERY") % int(d.battery) if int(d.get("battery", -1)) >= 0 else ""
				if kind == "trainer":
					detail = str(d.get("proto", ""))
				elif kind == "shifter":
					detail = tr("DEV_SHIFT_HINT")
					var all := PackedStringArray()
					for n: String in t.shifter_names.values():
						if not all.has(n):
							all.append(n)
					names = ", ".join(all)
				elif kind == "fan":
					detail = tr(FanControl.mode_name_key(t.fan_mode()))
			"connecting":
				col = Ui.ACCENT
				text = tr("DEV_STATE_CONNECTING")
				detail = ""
			"failed":
				col = Ui.BAD
				text = tr("DEV_STATE_FAILED")
				button = tr("DEV_RETRY")
				detail = tr("DEV_FAILED_HINT")
			_:
				if kind == "trainer" and t.simulated:
					col = Color(1, 1, 1, 0.4)
					text = tr("DEV_STATE_SIM")
				elif t.is_searching():
					col = Ui.ACCENT
					text = tr("DEV_STATE_SEARCHING")
		(w.dot as Panel).self_modulate = col
		(w.state as Label).text = text
		(w.name as Label).text = names if names != "" else str(d.get("address", ""))
		(w.detail as Label).text = detail
		(w.button as Button).text = button
		(w.button as Button).visible = button != ""
	_sim_switch.set_pressed_no_signal(t.simulated)
	_sim_switch.disabled = t.is_connected_trainer()
	_sync_banner()
	_sync_nearby()


func _sync_banner() -> void:
	var t: TrainerService = game.trainer
	var ready := t.ready_to_ride()
	var head := ""
	var text := ""
	var asks := Mobile.asks_for_bluetooth(Settings.bluetooth_asked)
	if not ready:
		if not t.bluetooth_allowed:
			head = tr("DEV_ALLOW_BT")
			text = tr("DEV_ALLOW_BT_TEXT" if asks else "DEV_ALLOW_BT_SETTINGS")
		elif not t.bluetooth_ok:
			head = tr("DEV_NO_BT")
			text = tr(Mobile.text_key("DEV_NO_BT_TEXT"))
		elif t.device_of("trainer").get("state", "") == "connecting":
			head = t.status
			text = tr("DEV_WAIT_TEXT")
		else:
			head = tr("DEV_NO_TRAINER")
			text = tr("DEV_NO_TRAINER_TEXT")
	elif not ride.is_empty():
		head = tr("DEV_READY")
		text = t.status.replace("\n", " · ")
	elif t.simulated:
		head = tr("DEV_SIM_ON")
		text = tr(Mobile.text_key("DEV_SIM_ON_TEXT"))
	_banner.visible = head != ""
	_banner_title.text = head
	_banner_text.text = text
	_use_sim.visible = not ready
	_start.visible = not ride.is_empty() and (ready or t.bluetooth_allowed)
	_allow.visible = not t.bluetooth_allowed and not _start.visible
	_allow.text = tr("DEV_ALLOW" if asks else "DEV_OPEN_SETTINGS")
	_search.visible = t.bluetooth_allowed
	var was := _start.disabled
	_start.disabled = not ready
	if was and ready and _start.visible:
		_start.grab_focus.call_deferred()


func _sync_nearby() -> void:
	var t: TrainerService = game.trainer
	var others := t.device_list().filter(func(d: Dictionary) -> bool:
		return d.state == "found" or d.state == "failed" and t.device_of(d.kind).get("address", "") != d.address)
	var sig := str(others.map(func(d: Dictionary) -> String: return "%s:%s:%s" % [d.address, d.state, d.name])) + str(t.bluetooth_ok) + str(t.bluetooth_allowed)
	if sig == _listed:
		return
	_listed = sig
	for c in _nearby.get_children():
		c.queue_free()
	for d: Dictionary in others:
		var row := Ui.hbox(14)
		var symbol := "bike"
		for c: Array in CARDS:
			if c[0] == d.kind:
				symbol = c[1]
		row.add_child(Ui.icon(symbol, 22, Ui.SOFT))
		var name_lbl := Ui.label(str(d.name) if str(d.name) != "" else str(d.address), 18, Color.WHITE)
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.clip_text = true
		row.add_child(name_lbl)
		row.add_child(Ui.label(tr("DEV_STATE_FAILED") if d.state == "failed" else tr(_kind_key(d.kind)), 15, Ui.BAD if d.state == "failed" else Ui.MUTED))
		var b := Ui.button(tr("DEV_CONNECT"), 160, 16)
		var address: String = d.address
		b.pressed.connect(func() -> void: game.trainer.connect_to(address))
		row.add_child(b)
		_nearby.add_child(row)
	if others.is_empty():
		var none := "DEV_NEARBY_NOT_ALLOWED" if not t.bluetooth_allowed else ("DEV_NEARBY_NONE" if t.bluetooth_ok else "DEV_NO_BT")
		if t.bluetooth_ok and not t.has_bluetooth() and t.devices.is_empty():
			none = "DEV_NEARBY_OFF"
		_nearby.add_child(Ui.wrapped(tr(none), 16))


func _kind_key(kind: String) -> String:
	for c: Array in CARDS:
		if c[0] == kind:
			return c[2]
	return ""


func _start_ride() -> void:
	var r := ride
	menu.back()
	game.start_ride(r.opts, r.workout, int(r.ftp))


func _process(_delta: float) -> void:
	var t: TrainerService = game.trainer
	_scan_lbl.text = tr("DEV_SEARCHING") if t.is_searching() else ""
	var values := {trainer = "%d" % roundi(t.power), heart_rate = "%d" % t.heart_rate if t.heart_rate > 0 else "–",
		cadence = "%d" % roundi(t.cadence), shifter = "%d" % t.virtual_gear, fan = "%d" % t.fan_percent()}
	for kind: String in _cards:
		var on: bool = t.device_of(kind).get("state", "") == "connected"
		(_cards[kind].value as Label).text = values[kind] if on else "–"
