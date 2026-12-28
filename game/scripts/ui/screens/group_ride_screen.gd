# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name GroupRideScreen
extends MenuScreen
## Riding with others, its own page: start a group and share its code, join a
## friend's group with theirs, or ride in the open with whoever is out now. The
## group's route is chosen from here and leads back here.

const CODE_LENGTH := 6
const PICTURE_H := 240.0

var _first: Control
var _code: LineEdit
var _join: Button
var _count: Label
var _where: Label
var _public: Button
var _world := ""              # the map "ride with everyone" goes to
var _server := ""             # the address the page was built for
var _shown := ""              # and the route


func _init() -> void:
	nav = "together"


func build() -> void:
	_server = Settings.online_server.strip_edges()
	var v := page(tr("HOME_GROUP_RIDE"))
	v.add_child(Ui.wrapped(tr("GROUP_INTRO"), 20, Ui.SOFT))
	if _server == "":
		_build_setup(v)
		return
	var route := group_route()
	_shown = route.id
	_world = route.map
	var row := Ui.hbox(14 if Mobile.active else 22)
	(scroller(v) if Mobile.active else v).add_child(row)

	var c := _card(row, Previews.of_route(route.id), "GROUP_START_TITLE", tr("GROUP_START_NOTE"))
	c.add_child(_route_line(route))
	var change := Ui.button(tr("GROUP_CHOOSE_ROUTE"), 0, 18, false, "route")
	change.pressed.connect(choose_route)
	c.add_child(change)
	_first = Ui.button(tr("GROUP_START"), 0, 20, true, "people")
	_first.custom_minimum_size.y = 62
	_first.pressed.connect(_ride.bind("new"))
	c.add_child(_first)

	c = _card(row, Previews.of_map(route.map, 2), "GROUP_JOIN_TITLE", tr("GROUP_JOIN_NOTE"))
	_code = LineEdit.new()
	_code.max_length = CODE_LENGTH
	_code.placeholder_text = "ABC234"
	_code.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_code.add_theme_font_size_override("font_size", 30)
	_code.custom_minimum_size = Vector2(0, 58)
	_code.text_changed.connect(_typed)
	_code.text_submitted.connect(func(_t: String) -> void:
		if not _join.disabled:
			_ride("join"))
	c.add_child(_code)
	_join = Ui.button(tr("GROUP_JOIN"), 0, 20, false, "play")
	_join.custom_minimum_size.y = 62
	_join.disabled = true
	_join.pressed.connect(_ride.bind("join"))
	c.add_child(_join)

	c = _card(row, Previews.of_home(route.map), "GROUP_NOW_TITLE", tr("GROUP_NOW_NOTE"))
	_count = Ui.wrapped("", 26, Color.WHITE)
	_count.add_theme_font_override("font", Ui.bold())
	c.add_child(_count)
	_where = Ui.wrapped("", 17, Ui.SOFT)
	c.add_child(_where)
	var status := OnlineStatusRow.new(game.online_api, _server, "", 16, 0.0)
	status.show_riders = false
	status.checked.connect(_out_now)
	c.add_child(status)
	_public = Ui.accent_button(tr("GROUP_PUBLIC"), 0, 20, "people")
	_public.custom_minimum_size.y = 62
	_public.pressed.connect(_ride.bind("public"))
	c.add_child(_public)
	if not Mobile.active:
		_explain(v)


## The road route a group of yours would ride: the chosen one, or on its map when
## that is a river.
func group_route() -> RouteInfo:
	var r: RouteInfo = game.chosen_route()
	return RideSetupScreen.road_on(r.map) if r.is_water() else r


## The group's route by name, with its length and climbing.
func _route_line(r: RouteInfo) -> Control:
	var row := Ui.hbox(12)
	row.add_child(Ui.icon(Ui.route_icon(r), 30, Ui.ACCENT))
	var v := Ui.vbox(0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(v)
	var l := Ui.label(tr(r.name_key), 21, Color.WHITE)
	l.add_theme_font_override("font", Ui.bold())
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(l)
	v.add_child(Ui.label("%s  ·  %s" % [Ui.route_length(r), Ui.route_climb(r)], 17, Ui.SOFT))
	return row


func choose_route() -> void:
	var s := RideSetupScreen.new()
	s.pick_title = tr("PICK_TITLE_GROUP")
	s.pick = func(_r: RouteInfo) -> void: menu.back()      # it is chosen in ride_options by now
	menu.open(s)


## Who decides what once the group rides, in three steps.
func _explain(v: Control) -> void:
	var card := Ui.card(v, 24, 0.7, 14)
	card.add_child(Ui.caption(tr("GROUP_HOW")))
	var row := Ui.hbox(40)
	card.add_child(row)
	for s: Array in [["star", "GROUP_HOW_LEAD"], ["route", "GROUP_HOW_ROUTE"], ["people", "GROUP_HOW_BACK"]]:
		var h := Ui.hbox(14)
		h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(Ui.icon(s[0], 26, Ui.ACCENT))
		var words := Ui.vbox(2)
		words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(words)
		words.add_child(Ui.label(tr(s[1]), 19, Color.WHITE))
		words.add_child(Ui.wrapped(tr(s[1] + "_TEXT"), 17, Ui.SOFT))
		row.add_child(h)


func refresh() -> void:
	if Settings.online_server.strip_edges() == _server and (_server == "" or group_route().id == _shown):
		return
	for c in get_children():        # the address or the route was changed meanwhile
		remove_child(c)
		c.queue_free()
	build()


func first_focus() -> Control:
	return _first


func _build_setup(v: Control) -> void:
	var c := Ui.card(v, 32, 0.85, 18)
	(c.get_parent() as Control).size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	c.custom_minimum_size = Vector2(640, 0)
	c.add_child(Ui.wrapped(tr("RIDE_ONLINE_NO_SERVER"), 19, Ui.SOFT))
	_first = Ui.button(tr("GROUP_SETUP_SERVER"), 0, 20, true, "gear")
	_first.custom_minimum_size.y = 62
	_first.pressed.connect(func() -> void:
		var s := SettingsScreen.new()
		s.start_tab = SettingsScreen.TABS.map(func(t: Array) -> String: return t[0]).find("SET_TAB_ONLINE")
		menu.open(s))
	c.add_child(_first)


## One of the ways to ride together: picture, title, what happens, then (below,
## added by the caller) its controls at the foot of the card.
func _card(row: Control, picture: Texture2D, title_key: String, note: String) -> VBoxContainer:
	var v := Ui.card(row, 22, 0.85, 14)
	(v.get_parent() as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not Mobile.active:      # a phone needs the height for the buttons
		var p := Picture.new(picture, 12)
		p.custom_minimum_size = Vector2(0, PICTURE_H)
		v.add_child(p)
	v.add_child(Ui.title(tr(title_key), 26))
	var l := Ui.wrapped(note, 17, Ui.SOFT)
	l.size_flags_vertical = Control.SIZE_EXPAND_FILL     # pushes the controls down
	l.custom_minimum_size.y = 52
	v.add_child(l)
	return v


## Who is out there, from the server's answer (riders < 0: it could not say).
func _out_now(riders: int, maps: Dictionary) -> void:
	_world = game.chosen_route().map
	_count.visible = riders >= 0
	_where.visible = riders > 0
	_public.text = tr("GROUP_PUBLIC")
	if riders < 0:
		return
	_count.text = tr("GROUP_NOW_NONE") if riders == 0 else tr("GROUP_NOW_COUNT") % riders
	if riders == 0:
		return
	var places := PackedStringArray()
	var most := 0
	var here := int(maps.get(_world, 0))
	for id: String in WorldStyle.IDS:
		var n := int(maps.get(id, 0))
		if n <= 0:
			continue
		places.append("%s: %d" % [tr(WorldStyle.name_key(id)), n])
		if here == 0 and n > most:      # nobody on the chosen map: go where they are
			most = n
			_world = id
	_where.text = "  ·  ".join(places)
	if _world != game.chosen_route().map:
		_public.text = tr("GROUP_NOW_JOIN") % tr(WorldStyle.name_key(_world))


func _typed(t: String) -> void:
	var caret := _code.caret_column
	_code.text = t.strip_edges().to_upper()
	_code.caret_column = caret
	_join.disabled = _code.text.length() < CODE_LENGTH


## Off we go, with the route and bike chosen for the next ride. The next plain
## start is alone again (see main.go_home).
func _ride(mode: String) -> void:
	Sfx.play("confirm")
	var opts: Dictionary = game.ride_options.duplicate()
	opts.merge({online = mode, group = _code.text if mode == "join" else "", group_once = true}, true)
	var chosen: RouteInfo = game.chosen_route()
	# Groups ride the roads: of the public world's map, else of the chosen one.
	if chosen.is_water() or mode == "public" and _world != chosen.map:
		var map: String = _world if mode == "public" else chosen.map
		opts.route = RideSetupScreen.road_on(map).id
		opts.world = map
	game.start_ride(opts)
