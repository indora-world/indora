# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name HomeScreen
extends MenuScreen
## Start screen over the chosen map, where two riders are out already (HomeScene):
## ride the chosen route at once or pick another on the left; level, week, next
## workout and what is connected on the right.

const SIDE := 96.0
const FOOT := 72.0
const TOD_SHORT := ["TOD_GOLDEN", "TOD_MORNING", "TOD_MIDDAY", "TOD_AFTERNOON", "TOD_NIGHT", "TOD_CLOCK", "TOD_TIMELAPSE"]

var _hero: VBoxContainer
var _cards: VBoxContainer
var _start: Button
var _group: Button
var _trainer_lbl: Label
var _trainer_dot: Panel
var _shifter_row: HBoxContainer
var _shifter_lbl: Label


func _init() -> void:
	nav = "home"
	sharp_backdrop = true


func build() -> void:
	var phone := Mobile.active
	var side := 24.0 if phone else SIDE
	var foot := 14.0 if phone else FOOT
	if phone:      # the text lies on a live picture: a dark edge keeps it readable
		var fade := Gradient.new()
		fade.set_color(0, Color(Ui.INK, 0.82))
		fade.set_color(1, Color(Ui.INK, 0.0))
		var tex := GradientTexture2D.new()
		tex.gradient = fade
		tex.width = 256
		tex.height = 4
		tex.fill_from = Vector2(0.0, 0.5)
		tex.fill_to = Vector2(1.0, 0.5)
		var scrim := TextureRect.new()
		scrim.texture = tex
		scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		scrim.stretch_mode = TextureRect.STRETCH_SCALE
		scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
		scrim.set_anchors_preset(Control.PRESET_LEFT_WIDE)
		scrim.offset_left = -240.0
		scrim.offset_right = 860.0
		scrim.offset_top = NavBar.height()
		add_child(scrim)
	_hero = Ui.vbox(8 if phone else 14)
	_hero.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_hero.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_hero.offset_left = side
	_hero.offset_right = side + 700.0
	_hero.offset_bottom = -foot
	_hero.offset_top = -foot
	add_child(_hero)
	if phone:      # the cards do not all fit the height: they scroll
		var column := Ui.vbox(0)
		column.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
		column.offset_left = -side - 390.0
		column.offset_right = -side + 12.0
		column.offset_top = NavBar.height() + 8.0
		column.offset_bottom = -8.0
		add_child(column)
		_cards = scroller(column, 12)
	else:
		_cards = Ui.vbox(16)
		_cards.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		_cards.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_cards.offset_left = -side - 410.0
		_cards.offset_right = -side
		_cards.offset_bottom = -foot
		_cards.offset_top = -foot
		add_child(_cards)
	_fill()


func first_focus() -> Control:
	return _start


func can_go_back() -> bool:
	return false


func on_cancel() -> void:
	menu.ask_quit()


func refresh() -> void:
	for box: Control in [_hero, _cards]:
		for c in box.get_children():
			box.remove_child(c)
			c.queue_free()
	_fill()


func _fill() -> void:
	_fill_hero()
	_fill_cards()


func _fill_hero() -> void:
	var r: RouteInfo = game.chosen_route()
	var hist: RideHistory = game.history
	menu.backdrop.show_home(r.map)
	_hero.add_child(Ui.facts([["route", tr(WorldStyle.name_key(r.map))], [Ui.route_icon(r), Ui.route_kind(r)]], 19, Color(Ui.ACCENT, 0.95)))
	var t := Ui.title(tr(r.name_key), 44 if Mobile.active else 66)
	t.add_theme_font_override("font", Ui.font(700))
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	t.add_theme_constant_override("line_spacing", -8)
	_hero.add_child(t)
	var about := Ui.wrapped(tr(r.desc_key), 18 if Mobile.active else 20, Ui.SOFT)
	if Mobile.active:
		about.max_lines_visible = 2
		about.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_hero.add_child(about)
	_hero.add_child(Ui.gap(2))
	var nums := Ui.hbox(30 if Mobile.active else 46)
	nums.add_child(Ui.stat(Ui.route_length(r), tr("HUD_DISTANCE"), 30))
	if not r.is_water():
		nums.add_child(Ui.stat(Ui.route_climb(r), tr("HUD_ELEVATION"), 30))
		nums.add_child(Ui.stat("%.0f %%" % r.max_grade, tr("ROUTE_STEEPEST"), 30))
	var best: float = hist.best("lap:" + r.id)
	if best > 0.0:
		nums.add_child(Ui.stat(Ui.fmt_duration(best), tr("ROUTE_BEST_LAP"), 30))
	_hero.add_child(nums)
	var prof := Control.new()
	prof.custom_minimum_size = Vector2(0, 54 if Mobile.active else 84)
	prof.draw.connect(func() -> void: Charts.route_profile(prof, Rect2(Vector2.ZERO, prof.size), r, 0.0, r.length, -1.0, [], false, 0.85))
	_hero.add_child(prof)
	_hero.add_child(Ui.gap(0 if Mobile.active else 4))
	var row := Ui.hbox(16)
	_start = Ui.button(tr("RIDE_START"), 250, 23, true, "play")
	_start.custom_minimum_size.y = 64
	_start.pressed.connect(func() -> void:
		Sfx.play("confirm")
		game.start_ride(game.ride_options))
	row.add_child(_start)
	_group = Ui.accent_button(tr("HOME_GROUP_RIDE"), 250, 22, "people")
	_group.custom_minimum_size.y = 64
	_group.pressed.connect(func() -> void: menu.go("together"))
	row.add_child(_group)
	var change := Ui.button(tr("HOME_CHANGE_ROUTE"), 220, 20, false, "route")
	change.custom_minimum_size.y = 64
	change.pressed.connect(func() -> void: menu.go("ride"))
	row.add_child(change)
	_hero.add_child(row)
	_hero.add_child(Ui.label(options_text(game.ride_options, r.is_water()), 16, Ui.MUTED))
	_group.visible = not r.is_water()      # no group rides on the water yet


## "Road bike · Endless · Golden hour · With others", as the ride would start now.
static func options_text(o: Dictionary, on_water := false) -> String:
	var say := func(key: String) -> String: return TranslationServer.translate(key)
	var parts := PackedStringArray()
	if on_water:
		parts.append(say.call("BOAT_" + RidePhysics.valid_boat(str(o.get("boat", Settings.boat_type))).to_upper()))
	else:
		parts.append(say.call("BIKE_" + RidePhysics.valid_bike(str(o.get("bike", ""))).to_upper()))
	var laps := int(o.get("laps", 0))
	parts.append(say.call("RIDE_ENDLESS") if laps == 0 else say.call("RIDE_LAPS") % laps)
	parts.append(say.call(TOD_SHORT[clampi(int(o.get("tod", 0)), 0, TOD_SHORT.size() - 1)]))
	if float(o.get("partner", 0.0)) > 0.0 and not on_water:
		parts.append("%s %s" % [say.call("RIDE_PARTNER"), say.call("RIDE_PARTNER_WKG") % float(o.partner)])
	var online := str(o.get("online", "off"))
	if online != "off" and not on_water:
		parts.append(say.call("RIDE_ONLINE_" + online.to_upper()))
	return "  ·  ".join(parts)


func _fill_cards() -> void:
	var prof: RiderProfile = game.profile
	var hist: RideHistory = game.history
	# Rider and level.
	var c := Ui.card(_cards, 22, 0.72)
	var row := Ui.hbox(18)
	c.add_child(row)
	row.add_child(level_ring(hist, 72.0))
	var col := Ui.vbox(2)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var who := Ui.title(prof.rider_name if prof.rider_name != "" else tr("HOME_RIDER"), 24)
	who.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	col.add_child(who)
	col.add_child(Ui.label(tr("HOME_FTP") % [prof.ftp, prof.wkg()], 17, Ui.MUTED))
	row.add_child(col)
	var customise := Ui.button(tr("HOME_CUSTOMISE_RIDER"), 0, 16, false, "user")
	customise.custom_minimum_size.y = 40
	customise.alignment = HORIZONTAL_ALIGNMENT_LEFT
	customise.pressed.connect(func() -> void: menu.open(RiderCustomiseScreen.new()))
	c.add_child(customise)

	# This week.
	c = Ui.card(_cards, 22, 0.72)
	var wk := hist.week_totals(0)
	var mins := float(wk.seconds) / 60.0
	var frac := mins / maxf(hist.weekly_goal_min, 1)
	var head := Ui.hbox(8)
	head.add_child(Ui.caption(tr("HOME_WEEK")))
	head.add_child(Ui.spring())
	head.add_child(Ui.label(tr("HOME_WEEK_MIN") % [roundi(mins), hist.weekly_goal_min], 17))
	c.add_child(head)
	c.add_child(Ui.bar(frac, Ui.GOOD if frac >= 1.0 else Ui.ACCENT, 10))
	var line := tr("HOME_NO_RIDES_YET")
	if int(wk.rides) > 0:
		line = "%s %s  ·  %s %s  ·  %s" % (Settings.distance_text(wk.distance, 1) + Settings.height_text(wk.climbed) + [tr("HOME_RIDES") % wk.rides])
	var streak := hist.streak_weeks()
	if streak > 0:
		line += "\n" + tr("HOME_STREAK") % streak
	c.add_child(Ui.wrapped(line, 16))

	# Next workout from the plan, or a nudge to find the FTP.
	c = Ui.card(_cards, 22, 0.72)
	c.add_child(Ui.caption(tr("HOME_NEXT")))
	var next: Dictionary = game.next_planned_workout()
	var go: Button
	if not next.is_empty():
		c.add_child(Ui.wrapped(str(next.title), 21, Ui.TEXT))
		c.add_child(Ui.wrapped(str(next.detail), 16))
		go = Ui.button(tr("HOME_START_NEXT"), 0, 18, false, "play")
		go.pressed.connect(func() -> void: game.start_planned(next))
	elif not hist.achievements.has("ramp_test"):
		c.add_child(Ui.wrapped(tr("HOME_TRY_RAMP"), 17, Ui.SOFT))
		go = Ui.button(tr("HOME_OPEN_WORKOUTS"), 0, 18, false, "bolt")
		go.pressed.connect(func() -> void: menu.go("workouts"))
	else:
		c.add_child(Ui.wrapped(tr("HOME_PICK_PLAN"), 17, Ui.SOFT))
		go = Ui.button(tr("HOME_OPEN_PLANS"), 0, 18, false, "chart")
		go.pressed.connect(func() -> void:
			menu.go("workouts")
			(menu.top() as WorkoutScreen).show_tab(1))
	go.custom_minimum_size.y = 46
	c.add_child(go)

	# What is connected.
	c = Ui.card(_cards, 22, 0.72)
	if Mobile.active:      # a phone's bar does not show it: it comes first here
		_cards.move_child(c.get_parent(), 0)
	var dev := Ui.hbox(12)
	_trainer_dot = Ui.dot()
	dev.add_child(_trainer_dot)
	_trainer_lbl = Ui.wrapped("", 17, Ui.SOFT)
	_trainer_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dev.add_child(_trainer_lbl)
	c.add_child(dev)
	_shifter_row = Ui.hbox(12)
	_shifter_row.add_child(Ui.dot(Ui.GOOD))
	_shifter_lbl = Ui.wrapped("", 17, Ui.SOFT)
	_shifter_row.add_child(_shifter_lbl)
	c.add_child(_shifter_row)
	if Settings.online_server.strip_edges() != "":
		var online := OnlineStatusRow.new(game.online_api, Settings.online_server, "", 17, 0.0)
		online.checked.connect(_others_online)
		c.add_child(online)
	var devices := Ui.button(tr("HOME_MANAGE_DEVICES"), 0, 18, false, "link")
	devices.custom_minimum_size.y = 46
	devices.pressed.connect(func() -> void: menu.go("devices"))
	c.add_child(devices)
	_update_trainer()


## Says on the button when others are out, so that it is not missed.
func _others_online(riders: int, _maps: Dictionary) -> void:
	_group.text = tr("HOME_TOGETHER_ONLINE") % riders if riders > 0 else tr("HOME_GROUP_RIDE")


## The rider's level in a ring that fills up to the next one.
static func level_ring(hist: RideHistory, size: float) -> Control:
	var ring := Control.new()
	ring.custom_minimum_size = Vector2(size, size)
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var lvl := hist.level()
	var prog := hist.level_progress()
	ring.draw.connect(func() -> void:
		var c := Vector2.ONE * size * 0.5
		Charts.ring(ring, c, size * 0.5 - 5.0, prog, Ui.ACCENT, size * 0.085)
		var fs := int(size * 0.36)
		ring.draw_string(Ui.bold(), Vector2(0, c.y + fs * 0.24), str(lvl), HORIZONTAL_ALIGNMENT_CENTER, size, fs, Color.WHITE)
		ring.draw_string(Ui.font(500), Vector2(0, c.y + fs * 0.24 + size * 0.17), TranslationServer.translate("HOME_LEVEL_SHORT"), HORIZONTAL_ALIGNMENT_CENTER, size, int(size * 0.15), Ui.MUTED))
	return ring


func _process(_delta: float) -> void:
	if is_visible_in_tree():
		_update_trainer()


func _update_trainer() -> void:
	var t: TrainerService = game.trainer
	_trainer_lbl.text = t.status
	_trainer_dot.self_modulate = Ui.GOOD if t.is_connected_trainer() else (Ui.ACCENT if not t.simulated else Color(1, 1, 1, 0.4))
	var st := t.shifter_status()
	_shifter_row.visible = st != ""
	_shifter_lbl.text = st
