# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RecoveryScreen
extends MenuScreen
## A ride that a crash or a power cut interrupted (RideJournal): ride on, save it
## as it is, or discard it. Esc and Back do not close it.

var ride := {}
var _buttons: VBoxContainer
var _armed := false


func _init() -> void:
	overlay = true


func build() -> void:
	var v := dialog(600)
	v.add_child(Ui.title(tr("RECOVER_TITLE"), 30))
	var st: Dictionary = ride.state
	var id := str(st.get("route", ride.header.route))
	var info := RouteCatalog.find(id)
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var when := Time.get_datetime_string_from_unix_time(int(st.get("date", 0)) + bias, true).left(16)
	var d: Array = Settings.distance_text(float(st.get("distance", 0.0)) - float(st.get("start_distance", 0.0)))
	v.add_child(Ui.wrapped("%s · %s\n%s · %s %s" % [tr(info.name_key) if info else id, when,
		Ui.fmt_duration(float(st.get("ride_time", 0.0))), d[0], d[1]], 20, Ui.TEXT))
	v.add_child(Ui.wrapped(tr("RECOVER_TEXT"), 18))
	_buttons = Ui.vbox(10)
	footer(v).add_child(_buttons)
	# A ride already in the history only lacks its FIT file.
	if info and not ride.saved:
		var cont := Ui.button(tr("RECOVER_CONTINUE"), 0, 19, true, "play")
		cont.pressed.connect(func() -> void:
			menu.back()
			game.continue_recovered(ride))
		_buttons.add_child(cont)
	var save := Ui.button(tr("RECOVER_SAVE"), 0, 19, _buttons.get_child_count() == 0, "check")
	save.pressed.connect(func() -> void:
		var r := ResultsScreen.new()
		r.result = game.save_recovered(ride)
		menu.reset(r))
	_buttons.add_child(save)
	var discard := Ui.button(tr("RECOVER_DISCARD"), 0, 19)
	discard.pressed.connect(func() -> void:
		if _armed:
			game.journal.discard()
			menu.back()
		else:
			_armed = true
			discard.text = tr("END_DISCARD_SURE"))
	_buttons.add_child(discard)


func can_go_back() -> bool:
	return false


func first_focus() -> Control:
	return _buttons.get_child(0)
