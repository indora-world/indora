# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name HealthNoticeScreen
extends MenuScreen
## The health notice, over the home screen each time the game starts. It stays
## until the rider confirms it: Esc and the Back button do not close it.

var _ok: Button


func _init() -> void:
	overlay = true


func build() -> void:
	var v := dialog(900 if Mobile.active else 640)      # a phone has the room across, not down
	v.add_child(Ui.title(tr("HEALTH_START_TITLE"), 30))
	for text: String in LegalNotices.health_paragraphs():
		v.add_child(Ui.wrapped(text, 18))
	_ok = Ui.button(tr("HEALTH_START_OK"), 0, 19, true)
	_ok.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer(v).add_child(_ok)        # on a phone below the part that scrolls
	_ok.pressed.connect(close)


func can_go_back() -> bool:
	return false


func first_focus() -> Control:
	return _ok
