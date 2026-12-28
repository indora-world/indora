# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideSetupScreen
extends MenuScreen
## Choose a map and a route by their pictures, then how to ride it. Nothing of
## the map is built here (RouteCatalog, Previews): that happens when the ride
## starts. Also used to pick the route for a workout, for a group and for the
## rest of a running ride.

const LAPS := [0, 1, 2, 3, 5, 10]
const FILTERS := [["all", "", "FILTER_ALL"], ["flat", "flat", "FILTER_FLAT"], ["rolling", "wave", "FILTER_ROLLING"], ["climb", "climb", "FILTER_CLIMB"], ["trail", "mtb", "FILTER_TRAIL"], ["water", "wave", "FILTER_WATER"]]
const SIDE_W := 560.0
const ROW_W := 290.0
const ROW_LABEL_W := 150.0

var workout: Workout = null       # set when starting a workout
var workout_ftp := 0
var pick := Callable()            # only choose: called with the RouteInfo, nothing is started here
var pick_title := ""
var _riding: RouteInfo = null     # choosing during a ride: the route it is on
var _before := {}                 # what was chosen, for Back
var _map := ""
var _route: RouteInfo
var _reverse := false
var _filter := "all"
var _maps := {}                   # map id -> PictureCard
var _cards := {}                  # base route id -> PictureCard
var _grid: GridContainer
var _scroll: ScrollContainer
var _none: Label
var _photo: Picture
var _plan: RouteMap
var _name: Label
var _facts: Label
var _profile: Control
var _info: Label
var _bike_note: Label
var _bike_row: Control
var _boat_row: Control
var _rider_button: Button
var _group_button: Control
var _direction: Stepper
var _more: Button
var _start: Button
var _last_on_map := {}            # the route last looked at on each map


func _init() -> void:
	nav = "ride"


func build() -> void:
	var opts: Dictionary = game.ride_options
	_route = game.chosen_route()
	_map = _route.map
	_reverse = _route.is_reverse()
	var title := ""
	if workout:
		nav = "workouts"
		title = tr("SETUP_TITLE_WORKOUT") % workout.name
	elif pick.is_valid():
		nav = "" if Mobile.active else "together"      # a phone's page needs the title and Back
		title = pick_title
		_before = {route = opts.get("route", ""), world = opts.get("world", "")}
		if game.is_riding():
			_riding = RouteCatalog.find(game.route.id)
			_route = _riding
			_map = _riding.map
			_reverse = _riding.is_reverse()
		elif _route.is_water():
			_route = road_on(_map)
			_reverse = false
	var v := page(title)
	var cols := Ui.hbox(24 if Mobile.active else 36)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(cols)

	# Maps and routes.
	var left := Ui.vbox(18)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(left)
	if _riding != null:       # the ride stays in its world: no maps, but why
		left.add_child(Ui.wrapped(tr("PICK_WORLD_GROUP" if game.online.in_group() else "PICK_WORLD") % tr(WorldStyle.name_key(_map)), 19, Ui.SOFT))
	var maps := Ui.hbox(18)
	left.add_child(maps)
	for id: String in (WorldStyle.IDS if _riding == null else []):
		var n := _choices(id).size()
		var c := PictureCard.new(Previews.of_map(id), tr(WorldStyle.name_key(id)), tr("SETUP_ROUTES") % n, "", Vector2(0, 148), 22 if Mobile.active else 26)
		c.pressed.connect(_pick_map.bind(id))
		maps.add_child(c)
		_maps[id] = c
	if not Mobile.active:      # a phone has no room for a filter row: its list just scrolls
		var filters := FILTERS.filter(func(f: Array) -> bool: return f[0] != "water" or not pick.is_valid())
		var items := filters.map(func(f: Array) -> Array: return [tr(f[2]), f[1]])
		left.add_child(Ui.segments(items, 0, func(i: int) -> void:
			_filter = filters[i][0]
			_fill_routes()))
	var body := scroller(left, 0)
	_scroll = body.get_parent().get_parent()
	_grid = GridContainer.new()
	_grid.columns = 3
	_grid.add_theme_constant_override("h_separation", 18)
	_grid.add_theme_constant_override("v_separation", 18)
	body.add_child(_grid)
	_none = Ui.label(tr("FILTER_NONE"), 19, Ui.MUTED)
	body.add_child(_none)

	cols.add_child(_build_side(opts))
	_show_map()
	_show_route(false)


func first_focus() -> Control:
	return _start if not _start.disabled else _cards.get(_route.base_id(), _find_focusable(_grid))


func on_back() -> void:
	if not _before.is_empty():
		game.ride_options.merge(_before, true)


# --- The chosen route and how to ride it ------------------------------------------

func _build_side(opts: Dictionary) -> Control:
	var p := PanelContainer.new()
	# A phone at 16:9 is narrow: the filters and world names get the room.
	p.custom_minimum_size = Vector2(SIDE_W - 40.0 if Mobile.active else SIDE_W, 0)
	p.add_theme_stylebox_override("panel", Ui.panel_box(0.82, 20, 20))
	var col := Ui.vbox(6)
	p.add_child(col)
	# Its picture with the route drawn on the relief in the corner.
	var top := Control.new()
	top.custom_minimum_size = Vector2(0, 112 if Mobile.active else 226)
	col.add_child(top)
	_photo = Picture.new(null, 14)
	_photo.set_anchors_preset(Control.PRESET_FULL_RECT)
	_photo.set_param("shade_bottom", 0.9)
	top.add_child(_photo)
	var plan_size := 96.0 if Mobile.active else 148.0
	_plan = RouteMap.new(Vector2(plan_size, plan_size))
	var frame := RouteMap.framed(_plan)
	frame.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	frame.offset_left = -12 - plan_size
	frame.offset_right = -12
	frame.offset_top = 8 if Mobile.active else 12
	frame.offset_bottom = frame.offset_top + plan_size
	top.add_child(frame)
	var names := Ui.vbox(0)
	names.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	names.grow_vertical = Control.GROW_DIRECTION_BEGIN
	names.offset_left = 18
	names.offset_right = -(plan_size + 24.0) if Mobile.active else -18
	names.offset_top = -12
	names.offset_bottom = -12
	top.add_child(names)
	_name = Ui.title("", 28)
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	names.add_child(_name)
	_facts = Ui.label("", 17, Ui.SOFT)
	names.add_child(_facts)
	_profile = Control.new()
	_profile.custom_minimum_size = Vector2(0, 56 if Mobile.active else 78)
	_profile.draw.connect(func() -> void: Charts.route_profile(_profile, Rect2(Vector2.ZERO, _profile.size), _route, 0.0, _route.length))
	col.add_child(_profile)
	var texts := scroller(col, 8)        # long texts scroll instead of pushing the button away
	_info = Ui.wrapped("", 16, Ui.SOFT)
	texts.add_child(_info)
	opts.bike = RidePhysics.valid_bike(str(opts.get("bike", Settings.bike_type)))
	opts.boat = RidePhysics.valid_boat(str(opts.get("boat", Settings.boat_type)))
	if pick.is_valid():
		if not Mobile.active:
			col.add_child(Ui.hsep())
		_pick_rows(col, opts)
	elif Mobile.active:
		# A phone has no room for the options beside the routes: they are one list of
		# their own, in a sheet, and the panel keeps the route and the start button.
		_more = Ui.button("", 0, 17, false, "sliders")
		_more.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_more.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_more.pressed.connect(func() -> void:
			var sheet := RideOptionsScreen.new()
			sheet.setup = self
			menu.open(sheet))
		col.add_child(_more)
	else:
		col.add_child(Ui.hsep())
		_ride_rows(col, opts)
	_start = Ui.button(tr("PICK_USE") if pick.is_valid() else (tr("RIDE_START") if workout == null else tr("WO_START")), 0, 23, true, "check" if pick.is_valid() else "play")
	_start.custom_minimum_size.y = 62
	_start.pressed.connect(_go)
	col.add_child(_start)
	if workout == null and not pick.is_valid() and not Mobile.active:      # the Together page and the home screen have it
		var group := Ui.accent_button(tr("HOME_GROUP_RIDE"), 0, 20, "people")
		_group_button = group
		group.custom_minimum_size.y = 52
		group.pressed.connect(func() -> void: menu.go("together"))
		col.add_child(group)
	refresh()
	return p


## Bike or boat, direction, laps, time of day, the rider and more, beside the route.
func _ride_rows(rows: VBoxContainer, opts: Dictionary) -> void:
	var w := ROW_W
	var lw := ROW_LABEL_W
	_add_bike_row(rows, opts)
	_boat_row = Ui.option_row(tr("RIDE_BOAT"), RidePhysics.BOATS.map(func(id: String) -> String: return tr("BOAT_" + id.to_upper())),
		maxi(0, RidePhysics.BOATS.find(opts.boat)), func(i: int) -> void: opts.boat = RidePhysics.BOATS[i], "", w, lw)
	rows.add_child(_boat_row)
	_add_bike_note(rows)
	_add_direction_row(rows)
	rows.add_child(laps_row(w, lw))
	rows.add_child(tod_row(w, lw))
	_rider_button = Ui.button(tr("RIDER_CUSTOMISE"), 0, 17, false, "user")
	_rider_button.custom_minimum_size.y = 46
	_rider_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_rider_button.clip_text = true
	_rider_button.pressed.connect(func() -> void: menu.open(RiderCustomiseScreen.new()))
	rows.add_child(_rider_button)
	_more = Ui.button("", 0, 17, false, "sliders")
	_more.custom_minimum_size.y = 46
	_more.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_more.clip_text = true
	_more.pressed.connect(func() -> void: menu.open(RideOptionsScreen.new()))
	rows.add_child(_more)


## Only choosing: the direction, and the bike before a ride (during one it stays;
## a phone has no room for it here, its Training page has it).
func _pick_rows(rows: VBoxContainer, opts: Dictionary) -> void:
	if _riding == null and not Mobile.active:
		_add_bike_row(rows, opts)
	_add_bike_note(rows)
	_add_direction_row(rows)


func _add_bike_row(rows: VBoxContainer, opts: Dictionary) -> void:
	_bike_row = Ui.option_row(tr("RIDE_BIKE"), RidePhysics.BIKES.map(func(id: String) -> String: return tr("BIKE_" + id.to_upper())),
		maxi(0, RidePhysics.BIKES.find(opts.bike)), func(i: int) -> void:
			opts.bike = RidePhysics.BIKES[i]
			_update_bike_note(), "", ROW_W, ROW_LABEL_W)
	rows.add_child(_bike_row)


func _add_bike_note(rows: VBoxContainer) -> void:
	_bike_note = Ui.wrapped("", 15)
	rows.add_child(_bike_note)


func _add_direction_row(rows: VBoxContainer) -> void:
	var dir := Ui.option_row(tr("RIDE_DIRECTION"), [tr("RIDE_DIR_FWD"), tr("RIDE_DIR_REV")], 1 if _reverse else 0, func(i: int) -> void: set_reverse(i == 1), "", ROW_W, ROW_LABEL_W)
	_direction = dir.get_child(1)
	rows.add_child(dir)
	dir.name = "Direction"


func laps_row(w: float, lw: float) -> HBoxContainer:
	var opts: Dictionary = game.ride_options
	return Ui.option_row(tr("RIDE_LAP_COUNT"), LAPS.map(func(n: int) -> String: return tr("RIDE_ENDLESS") if n == 0 else str(n)),
		maxi(0, LAPS.find(int(opts.get("laps", 0)))), func(i: int) -> void: opts.laps = LAPS[i], "", w, lw)


func tod_row(w: float, lw: float) -> HBoxContainer:
	var opts: Dictionary = game.ride_options
	return Ui.option_row(tr("RIDE_TOD"), HomeScreen.TOD_SHORT.map(func(k: String) -> String: return tr(k)),
		int(opts.get("tod", 0)), func(i: int) -> void: opts.tod = i, "", w, lw)


## The route in the other direction (the options sheet of a phone asks for it).
func set_reverse(on: bool) -> void:
	_reverse = on
	_route = _variant(_route.base_id())
	_show_route()


func is_reverse() -> bool:
	return _reverse


func is_afloat() -> bool:
	return _route.is_water()


func refresh() -> void:
	if _more == null:
		return
	if Mobile.active:
		_more.text = "%s\n%s" % [tr("SETUP_RIDE_SETTINGS"), _ride_summary()]
	else:
		_more.text = "%s:  %s" % [tr("SETUP_MORE"), _more_text()]


## What the options sheet of a phone is set to, in a few words.
func _ride_summary() -> String:
	var o: Dictionary = game.ride_options
	var laps := int(o.get("laps", 0))
	var parts := PackedStringArray()
	if _route.is_water():
		parts.append(tr("BOAT_" + str(o.get("boat", Settings.boat_type)).to_upper()))
	else:
		parts.append(tr("BIKE_" + str(o.get("bike", Settings.bike_type)).to_upper()))
		parts.append(tr("RIDE_DIR_REV" if _reverse else "RIDE_DIR_FWD"))
	parts.append(tr("RIDE_ENDLESS") if laps == 0 else "%s %d" % [tr("RIDE_LAP_COUNT"), laps])
	parts.append(tr(HomeScreen.TOD_SHORT[clampi(int(o.get("tod", 0)), 0, HomeScreen.TOD_SHORT.size() - 1)]))
	var online := str(o.get("online", "off"))
	if online != "off" and not _route.is_water():
		parts.append(tr("RIDE_ONLINE_" + online.to_upper()))
	return " · ".join(parts)


## What the "more options" sheet is set to, in a few words.
func _more_text() -> String:
	var o: Dictionary = game.ride_options
	var parts := PackedStringArray()
	if float(o.get("partner", 0.0)) > 0.0:
		parts.append("%s %s" % [tr("RIDE_PARTNER"), tr("RIDE_PARTNER_WKG") % float(o.partner)])
	if bool(o.get("ghost", true)):
		parts.append(tr("SETUP_GHOST"))
	var lv := VehicleTraffic.valid_level(str(o.get("vehicles", Settings.vehicle_traffic)))
	if _map != WorldStyle.FANTASY and lv != "off":
		parts.append(tr("SETUP_TRAFFIC") % tr("TRAFFIC_" + lv.to_upper()))
	var online := str(o.get("online", "off"))
	if online != "off":
		parts.append(tr("RIDE_ONLINE_" + online.to_upper()))
	return " · ".join(parts) if not parts.is_empty() else tr("SETUP_MORE_NONE")


# --- Maps and routes --------------------------------------------------------------

func _pick_map(id: String) -> void:
	if id != _map:
		_last_on_map[_map] = _route.base_id()
		_map = id
		var bases := _choices(id)
		var keep := str(_last_on_map.get(id, Settings.map_routes.get(id, "")))
		_route = bases[0]
		for r in bases:
			if r.id == keep:
				_route = r
		_route = _variant(_route.id)
		_show_map()
		_show_route()
	else:
		_maps[id].choose(true)


## The routes offered on a map: groups ride the roads, and so does a ride that
## has begun there.
func _choices(id: String) -> Array:
	return RouteCatalog.bases(id) if pick.is_valid() else RouteCatalog.bases(id) + RouteCatalog.water(id)


## The road route last ridden on a map, else its first.
static func road_on(id: String) -> RouteInfo:
	var last := RouteCatalog.find(str(Settings.map_routes.get(id, "")))
	return last if last and last.map == id and not last.is_water() else RouteCatalog.bases(id)[0]


func _show_map() -> void:
	for id: String in _maps:
		(_maps[id] as PictureCard).choose(id == _map)
	_fill_routes()


func _fill_routes() -> void:
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	_cards.clear()
	for r: RouteInfo in _choices(_map):
		var fits := _filter == "all" or (_filter == "water" if r.is_water() else (_filter == "trail") == r.is_mtb() and (r.is_mtb() or r.kind() == _filter))
		if not fits:
			continue
		var best: float = game.history.best("lap:" + r.id)
		var c := PictureCard.new(Previews.of_route(r.id), tr(r.name_key), "%s  ·  %s" % [Ui.route_length(r), Ui.route_kind(r) if r.is_water() else Ui.route_climb(r)],
			Ui.route_icon(r), Vector2(0, 206), 20, "★ " + Ui.fmt_duration(best) if best > 0.0 else "")
		c.pressed.connect(_pick_route.bind(r.id))
		c.choose(_route != null and r.id == _route.base_id())
		_grid.add_child(c)
		_cards[r.id] = c
	_none.visible = _cards.is_empty()
	if _route and _cards.has(_route.base_id()):
		_reveal.call_deferred(_cards[_route.base_id()])


func _reveal(c: Control) -> void:
	await get_tree().process_frame
	if is_instance_valid(c) and c.is_inside_tree():
		_scroll.ensure_control_visible(c)


func _pick_route(base: String) -> void:
	var again := _route.base_id() == base
	if _riding != null and not again:       # the way round belongs to the route ridden so far, often from a U-turn
		_reverse = base == _riding.base_id() and _riding.is_reverse()
	_route = _variant(base)
	_show_route()
	if again:          # a second press on the chosen route goes on to the start button
		_start.grab_focus()


## The route in the chosen direction.
func _variant(base: String) -> RouteInfo:
	var rev := RouteCatalog.find(base + "_rev") if _reverse else null
	return rev if rev else RouteCatalog.find(base)


func _show_route(animate := true) -> void:
	var r := _route
	game.ride_options.route = r.id
	game.ride_options.world = r.map
	for id: String in _cards:
		(_cards[id] as PictureCard).choose(id == r.base_id())
	if _direction != null:
		_direction.show_index(1 if r.is_reverse() else 0)
	_photo.show_picture(Previews.of_route(r.id), 0.35 if animate else 0.0)
	menu.backdrop.show_route(r)
	_plan.route = r
	_name.text = tr(r.name_key)
	var afloat := r.is_water()
	_facts.text = "%s  ·  %s" % [Ui.route_length(r), Ui.route_kind(r)] if afloat else "%s  ·  %s  ·  %s" % [Ui.route_length(r), Ui.route_climb(r), tr("ROUTE_MAX") % r.max_grade]
	if _bike_row != null:
		_bike_row.visible = not afloat
	if _boat_row != null:
		_boat_row.visible = afloat
		(_direction.get_parent() as Control).visible = not afloat
	if _riding != null:
		var same := r.id == _riding.id
		_start.disabled = same
		_start.text = tr("PICK_SAME" if same else "PICK_RIDE")
	if _more != null:
		_more.visible = Mobile.active or not afloat       # partner, ghost, traffic and groups are for the road
	if _group_button:
		_group_button.visible = not afloat
	var lines := PackedStringArray([tr(r.desc_key)])
	for s: Dictionary in r.segments:
		var dist: Array = Settings.distance_text(float(s.b) - float(s.a), 2)
		if s.kind == "climb":
			lines.append("▲ " + tr("SEG_CLIMB_INFO") % [tr(s.name_key), dist[0], dist[1], float(s.grade)])
		else:
			lines.append("» " + tr("SEG_SPRINT_INFO") % [tr(s.name_key), dist[0], dist[1]])
	var best: float = game.history.best("lap:" + r.id)
	if best > 0.0:
		lines.append("★ " + tr("RIDE_BEST_LAP") % Ui.fmt_duration(best))
	_info.text = "\n".join(lines)
	_update_bike_note()
	refresh()
	_profile.queue_redraw()


## Only says something when bike and route do not go together.
func _update_bike_note() -> void:
	if _bike_note == null:
		return
	var note := bike_note(str(game.ride_options.bike) if _riding == null else game.physics.bike_type, _route)
	_bike_note.visible = note != ""
	_bike_note.text = note
	_bike_note.add_theme_color_override("font_color", Ui.ACCENT)


## What to say when the bike and the route do not go together; "" when they do.
static func bike_note(bike: String, route: RouteInfo) -> String:
	var mtb := bike == RidePhysics.BIKE_HARDTAIL
	if route.is_water() or mtb == route.is_mtb():
		return ""
	return TranslationServer.translate("BIKE_NOTE_MTB_ON_ROAD" if mtb else "BIKE_NOTE_ROAD_ON_TRAIL")


func _go() -> void:
	if pick.is_valid():
		Sfx.play("confirm")
		_before = {}
		pick.call(_route)
		return
	Sfx.play("confirm")
	game.start_ride(game.ride_options, workout, workout_ftp)
