# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name OnlineStatusRow
extends HBoxContainer
## One line about the online server, with a coloured dot: whether it can be
## reached and how many riders are online (in all, and in map_id's world when
## given). Checks when shown, after the address changed (set_url) and every
## REFRESH seconds while visible.

## After every check. riders < 0: the server could not be asked or did not say.
signal checked(riders: int, maps: Dictionary)

const REFRESH := 20.0
const DEBOUNCE := 0.6           # while the address is being typed
const GREY := Color(1, 1, 1, 0.35)

var api: OnlineApi
var map_id := ""
var show_riders := true         # false where the rider count is shown elsewhere
var _url := ""
var _dot: Panel
var _text: Label
var _wait := -1.0               # seconds to the next check; -1 while none is due
var _gen := 0                   # bumped by set_url: older answers are dropped


func _init(online_api: OnlineApi, url: String, map := "", font_size := 17, width := 700.0) -> void:
	api = online_api
	map_id = map
	add_theme_constant_override("separation", 12)
	_dot = Ui.dot(GREY)
	add_child(_dot)
	_text = Ui.label("", font_size, Ui.MUTED)
	_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.custom_minimum_size = Vector2(width, 0)
	add_child(_text)
	set_url(url)


## A new address: checked after DEBOUNCE seconds (debounce) or right away.
func set_url(url: String, debounce := false) -> void:
	_url = url.strip_edges()
	_gen += 1
	_wait = -1.0
	if _url == "":
		_show(GREY, tr("ONLINE_STATE_NO_SERVER"))
		return
	var why := OnlineApi.check_url(_url)
	if why != "":
		_show(Ui.BAD, tr(why))
		return
	_show(GREY, tr("ONLINE_STATE_CHECKING"))
	_wait = DEBOUNCE if debounce else 0.0


## The text shown now (tests).
func text() -> String:
	return _text.text


func _process(delta: float) -> void:
	if _wait < 0.0 or not is_visible_in_tree():
		return
	_wait -= delta
	if _wait <= 0.0:
		_wait = -1.0
		api.check_server(_url, _checked.bind(_gen))


func _checked(r: Dictionary, gen: int) -> void:
	if gen != _gen:
		return
	_wait = REFRESH
	match str(r.state):
		"ok":
			var t := tr("ONLINE_STATE_OK")
			var n := int(r.riders)
			if n >= 0 and show_riders:
				t += "  ·  " + tr("ONLINE_STATE_RIDERS") % n
				if map_id != "" and n > 0:
					t += " " + tr("ONLINE_STATE_HERE") % int((r.maps as Dictionary).get(map_id, 0))
			_show(Ui.GOOD, t)
		"unreachable":
			_show(Ui.BAD, tr("ONLINE_STATE_UNREACHABLE"))
		"not_server":
			_show(Ui.BAD, tr("ONLINE_STATE_WRONG"))
		"update":
			_show(Ui.ACCENT, tr("ONLINE_ERR_UPDATE"))
		var key:
			_show(Ui.BAD, tr(str(key)))
	var ok := str(r.state) == "ok"
	checked.emit(int(r.riders) if ok else -1, r.maps if ok else {})


func _show(col: Color, t: String) -> void:
	_dot.self_modulate = col
	_text.text = t
