# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name CompanionPairModal
extends MenuScreen
## Overlay modal showing the active Phone Companion LAN URL, scannable QR code,
## ephemeral 6-digit PIN and connected device count (opened from PauseScreen).

var _close_btn: Button
var _qr: QrCode
var _url_lbl: Label
var _pin_lbl: Label
var _clients_lbl: Label


func _init() -> void:
	overlay = true


func build() -> void:
	var v := dialog(900 if Mobile.active else 540, 0.62)
	v.add_child(Ui.caption(tr("SET_COMP_CAP")))
	v.add_child(Ui.title(tr("COMP_MODAL_TITLE"), 30))
	var hint := Ui.wrapped(tr("SET_COMP_QR_HINT"), 16, Ui.SOFT)

	var qr_center := CenterContainer.new()
	_qr = QrCode.new()
	_qr.custom_minimum_size = Vector2(220, 220)
	qr_center.add_child(_qr)
	var facts: VBoxContainer = v
	if Mobile.active:      # side by side: the code and the PIN are in view together
		var row := Ui.hbox(24)
		v.add_child(row)
		row.add_child(qr_center)
		facts = Ui.vbox(10)
		facts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(facts)
		facts.add_child(hint)
	else:
		v.add_child(hint)
		v.add_child(qr_center)

	_url_lbl = Ui.label("", 18, Ui.ACCENT, HORIZONTAL_ALIGNMENT_CENTER)
	facts.add_child(_url_lbl)

	var pin_row := Ui.hbox(12)
	pin_row.alignment = BoxContainer.ALIGNMENT_CENTER
	pin_row.add_child(Ui.label(tr("SET_COMP_PIN") + ":", 18, Ui.MUTED))
	_pin_lbl = Ui.title("", 28)
	pin_row.add_child(_pin_lbl)
	facts.add_child(pin_row)

	_clients_lbl = Ui.label("", 16, Ui.MUTED, HORIZONTAL_ALIGNMENT_CENTER)
	facts.add_child(_clients_lbl)

	var btn_row := Ui.hbox(12)
	btn_row.alignment = BoxContainer.ALIGNMENT_CENTER
	var regen_b := Ui.button(tr("SET_COMP_REGEN"), 230, 17)
	regen_b.pressed.connect(func() -> void:
		var srv: CompanionServer = game.get("companion_server")
		if srv != null:
			srv.regenerate_pin())
	btn_row.add_child(regen_b)
	_close_btn = Ui.button(tr("COMP_MODAL_CLOSE"), 180, 17, true)
	_close_btn.pressed.connect(close)
	btn_row.add_child(_close_btn)
	footer(v).add_child(btn_row)

	var srv: CompanionServer = game.get("companion_server")
	if srv != null:
		srv.state_changed.connect(_sync)
		srv.clients_changed.connect(_on_clients)
		tree_exiting.connect(func() -> void:
			if srv != null and srv.state_changed.is_connected(_sync):
				srv.state_changed.disconnect(_sync)
			if srv != null and srv.clients_changed.is_connected(_on_clients):
				srv.clients_changed.disconnect(_on_clients))
	_sync()


func first_focus() -> Control:
	return _close_btn


func _on_clients(_n: int) -> void:
	_sync()


func _sync() -> void:
	var srv: CompanionServer = game.get("companion_server") if game != null else null
	if srv == null or not srv.is_listening():
		_url_lbl.text = tr("SET_COMP_OFF")
		_pin_lbl.text = "------"
		_clients_lbl.text = ""
		_qr.set_payload("")
		return
	_url_lbl.text = srv.lan_url()
	_pin_lbl.text = srv.pin()
	_clients_lbl.text = tr("SET_COMP_CLIENTS") % srv.client_count()
	_qr.set_payload(srv.qr_url())
