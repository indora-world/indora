# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name OnlineConsentScreen
extends MenuScreen
## Asked before the first ride with others on a server: what goes there and who
## sees it. Nothing is sent, and no account made, before the rider agrees.
## Settings → Online takes the consent back.

var agreed := Callable()        # goes on once the rider agreed
var alone := Callable()         # rides without the others; not set: only the way back
var _yes: Button
var _no: Button


func _init() -> void:
	overlay = true


static func paragraphs() -> Array[String]:
	var out: Array[String] = []
	for key: String in ["ONLINE_CONSENT_1", "ONLINE_CONSENT_2", "ONLINE_CONSENT_3", "ONLINE_CONSENT_4"]:
		out.append(TranslationServer.translate(key))
	out[0] = out[0] % OnlineApi.host_of(Settings.online_server)
	return out


func build() -> void:
	var v := dialog(680)
	v.add_child(Ui.title(tr("ONLINE_CONSENT_TITLE"), 30))
	for text: String in paragraphs():
		v.add_child(Ui.wrapped(text, 18))
	var notice := Ui.button(tr("SET_ONLINE_PRIVACY_OPEN"), 0, 17)
	notice.pressed.connect(func() -> void:
		var s := SettingsScreen.new()
		s.start_tab = SettingsScreen.TABS.map(func(t: Array) -> String: return t[0]).find("SET_TAB_ABOUT")
		menu.open(s))
	v.add_child(notice)
	var row := Ui.hbox(14)
	footer(v).add_child(row)        # on a phone below the part that scrolls
	# Both answers look alike, and Enter does not agree by accident.
	_yes = Ui.button(tr("ONLINE_CONSENT_YES"), 0, 19)
	_no = Ui.button(tr("ONLINE_RIDE_ALONE" if alone.is_valid() else "ONLINE_CONSENT_NO"), 0, 19)
	for b: Button in [_yes, _no]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(b)
	_yes.pressed.connect(func() -> void:
		Settings.give_online_consent()
		Settings.save_settings()
		close()
		agreed.call())
	_no.pressed.connect(func() -> void:
		close()
		if alone.is_valid():
			alone.call())


func first_focus() -> Control:
	return _no
