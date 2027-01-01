# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends RefCounted
## The part of test_ride_display.gd that needs the game's classes.

const GAME := """extends Node
var menu = null
var route = null
var distance := 0.0
var events := []
var riders := []
func route_head() -> Dictionary: return {name = "Panoramastraße rückwärts", at = "12.50 / 15.44 km", lap = "Runde 12 / 24", time = "1:12:34", best = "Beste 1:09:58"}
func event_rows() -> Array: return events
func rider_list() -> Array: return riders
"""

## A hard moment: four digits of power and long totals.
const FULL := {power = 1288.0, avg = 1105, cadence = 118.0, hr = 188, hr_zone = 4, speed = 28.7, grade = -14.6,
	distance = 128500.0, climbed = 2840.0, time = 35999.0, dt = 0.2, ftp = 250, kj = 3120}

var _tree: SceneTree
var _check: Callable
var _finished := 0


func check(name: String, ok: bool, detail := "") -> void:
	_check.call(name, ok, detail)


func run(tree: SceneTree, report: Callable) -> void:
	_tree = tree
	_check = report
	tree.root.size = Vector2i(1920, 1080)
	_test_contrast()
	for lang: String in Settings.LANGUAGES:
		TranslationServer.set_locale(lang)
		await _test_layout(lang)
	TranslationServer.set_locale("en")
	await _test_values()
	await _test_essentials()
	await _test_online_card()
	for size: Vector2i in [Vector2i(1920, 1080), Vector2i(3840, 1080), Vector2i(1920, 1440)]:
		tree.root.size = size
		await _test_rows(size)
	tree.root.size = Vector2i(1920, 1080)
	check("every part ran to its end", _finished == Settings.LANGUAGES.size() + 6)


func _display() -> RideHud:
	var game: Node = _stub(GAME)
	_tree.root.add_child(game)
	var hud := RideHud.new()
	hud.process_mode = Node.PROCESS_MODE_DISABLED
	hud.game = game
	game.add_child(hud)
	for i in 3:
		await _tree.process_frame
	return hud


func _stub(source: String) -> Object:
	var gd := GDScript.new()
	gd.source_code = source
	gd.reload()
	return gd.new()


func _feed(hud: RideHud, m: Dictionary, times := 40) -> void:
	for i in times:
		hud.set_metrics(m)


# WCAG 2: relative luminance and contrast.
func _luminance(c: Color) -> float:
	var l := c.srgb_to_linear()
	return 0.2126 * l.r + 0.7152 * l.g + 0.0722 * l.b


func _contrast(a: Color, b: Color) -> float:
	var x := _luminance(a)
	var y := _luminance(b)
	return (maxf(x, y) + 0.05) / (minf(x, y) + 0.05)


## 4.5 : 1 is the least for text; the brightest picture behind a card is white.
func _test_contrast() -> void:
	var behind := Color.WHITE.blend(Ui.ride_box().bg_color)
	for text: Array in [["captions", Ui.SOFT], ["the ERG target", Ui.ACCENT], ["climbs", Ui.CLIMB], ["the partner", Ui.PARTNER]]:
		var c := _contrast(behind.blend(text[1]), behind)
		check("readable over snow: %s" % text[0], c >= 4.5, "%.1f : 1" % c)


func _test_layout(lang: String) -> void:
	var hud := await _display()
	hud.set_status("KICKR CORE 5A3F verbunden (FTMS)")
	hud.set_mode("Steigungsmodus · Schwierigkeit 60%")
	hud.set_gear_visible(true, 12, 24, "3.12")
	hud.set_fan_status(80, "speed", true)
	hud.set_private(true)
	var m := FULL.duplicate()
	m.target = 1250
	_feed(hud, m)
	hud._analogy_pill.visible = true
	hud.game.events = [{what = "Sprint am schwarzen Strand", value = "12:04  ·  0.40 km", color = Ui.SPRINT, live = true},
		{what = "Partner  3.0 W/kg", value = "Windschatten −28 %", color = Ui.PARTNER, live = true}]
	hud._update_info()
	for i in 3:
		await _tree.process_frame
	var screen := Rect2(Vector2.ZERO, Vector2(1920, 1080))
	var cards := {bar = hud.bar, status = hud._status_dot.get_parent().get_parent().get_parent().get_parent(), map = hud._map.get_parent(),
		route = hud._profile_box, events = hud._lap_card}
	var names := cards.keys()
	for i in names.size():
		var r: Rect2 = (cards[names[i]] as Control).get_global_rect()
		check("%s: %s is on the screen" % [lang, names[i]], screen.encloses(r), str(r))
		for k in range(i + 1, names.size()):
			var o: Rect2 = (cards[names[k]] as Control).get_global_rect()
			check("%s: %s and %s keep apart" % [lang, names[i], names[k]], not r.grow(4.0).intersects(o), "%s %s" % [r, o])
	for key: String in ["_target", "_avg"]:
		var l: Label = hud.bar.get(key)
		check("%s: %s is not cut off" % [lang, key], l.size.x >= _text_width(l), "%s %.0f" % [l.text, l.size.x])
	var wide := hud.bar.size.x
	var calm := FULL.duplicate()
	calm.merge({power = 90.0, cadence = 60.0, hr = 95, speed = 2.0, grade = 0.0}, true)
	_feed(hud, calm)
	await _tree.process_frame
	check("%s: the bar keeps its place when the numbers change" % lang, absf(hud.bar.size.x - wide) <= 12.0, "%.0f %.0f" % [wide, hud.bar.size.x])
	hud.game.queue_free()
	await _tree.process_frame
	_finished += 1


func _text_width(l: Label) -> float:
	return l.get_theme_font("font").get_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x


func _test_values() -> void:
	var hud := await _display()
	var bar := hud.bar
	var m := FULL.duplicate()
	m.merge({power = 226.0, avg = 0, hr = 0, hr_zone = -1}, true)
	_feed(hud, m)
	check("heart: hidden until a strap sends something", not bar._boxes.hr.visible)
	check("power: the zone stands beside it", bar._target.text == "Z4 · Threshold", bar._target.text)
	m.merge({hr = 142, hr_zone = 2, target = 230}, true)
	_feed(hud, m)
	check("heart: then it is there, with its zone", bar._boxes.hr.visible and bar._values.hr.text == "142" and "Z3" in bar._titles.hr.text)
	check("power: in ERG the target stands beside it", bar._target.text == "Target 230 W", bar._target.text)
	m.hr = 0
	_feed(hud, m, 1)
	check("heart: a lost strap shows a dash, not a gap", bar._boxes.hr.visible and bar._values.hr.text == "–")
	hud.reset_ride()
	_feed(hud, m, 1)
	check("heart: the next ride starts without", not bar._boxes.hr.visible)
	m.merge({stroke_rate = 28.0, pace500 = 125.0}, true)
	_feed(hud, m, 1)
	check("water: strokes and pace", bar._values.cadence.text == "28" and bar._values.grade.text == "2:05" and bar._titles.grade.text == "Pace")
	check("water: no climbing there", not bar._boxes.climbed.visible)
	hud.game.events = []
	hud._update_info()
	check("events: without one the lap still stands there", hud._lap_card.visible and hud._lap_time.is_visible_in_tree() and hud._events.all(func(w: Dictionary) -> bool: return not w.row.visible))
	hud.game.queue_free()
	await _tree.process_frame
	_finished += 1


func _test_essentials() -> void:
	var hud := await _display()
	var before := Settings.hud_essentials
	for few: bool in [true, false]:
		Settings.hud_essentials = few
		_feed(hud, FULL, 1)
		await _tree.process_frame
		var bar := hud.bar
		check("essentials %s: average, climbed and work" % few, bar._avg.visible != few and bar._boxes.climbed.visible != few and bar._boxes.kj.visible != few)
		check("essentials %s: time and distance stay" % few, bar._boxes.time.visible and bar._boxes.distance.visible)
	Settings.hud_essentials = before
	hud.game.queue_free()
	await _tree.process_frame
	_finished += 1


func _test_online_card() -> void:
	var hud := await _display()
	var card := hud.online_card
	card.visible = true
	card.show_state("Group ride", 1, "JJGA3B", "Nobody else is here yet. Pass the code on.")
	card.show_riders([])
	check("online: the code, and what to do with it", card._code_row.visible and card._code.text == "JJGA3B" and card._note.visible)
	var list := []
	for i in 14:
		list.append({name = "Rider with a long name %d" % i, gap = 9870.0 if i == 5 else 870.0 - i * 100.0, power = 200, color = Color.WHITE, route = "Panorama road" if i == 6 else "", paused = false, you = i == 7})
	card.show_state("Group ride", 14, "")
	card.show_riders(list)
	for i in 2:
		await _tree.process_frame
	var shown := card._rows.filter(func(w: Dictionary) -> bool: return w.row.visible)
	check("online: nine riders, the player among them", shown.size() == OnlineCard.ROWS and shown.any(func(w: Dictionary) -> bool: return w.who.text.ends_with(" 7")))
	var cut := shown.filter(func(w: Dictionary) -> bool: return w.gap.text != "" and not w.gap.clip_text and w.gap.size.x < _text_width(w.gap))
	check("online: no distance is cut off", cut.is_empty(), str(cut.map(func(w: Dictionary) -> String: return w.gap.text)))
	check("online: all rows are equally high", shown.all(func(w: Dictionary) -> bool: return is_equal_approx(w.row.size.y, shown[0].row.size.y)), str(shown.map(func(w: Dictionary) -> float: return w.row.size.y)))
	check("online: and how many more", card._more.visible and "5" in card._more.text, card._more.text)
	check("online: no code row in a public ride", not card._code_row.visible and not card._note.visible)
	check("online: the card keeps its width", is_equal_approx(card.size.x, OnlineCard.WIDTH), str(card.size.x))
	hud.game.queue_free()
	await _tree.process_frame
	_finished += 1


## The cards along the lower edge are one row: one height, equal gaps, and everything
## that stands on them starts at one height, whatever the cards say.
func _test_rows(size: Vector2i) -> void:
	var hud := await _display()
	var panel := hud.workout_panel
	var event := {what = "Sprint am schwarzen Strand", value = "12:04  ·  0.40 km", color = Ui.SPRINT, live = true}
	hud.ride_phone._pill_label.text = "A long name of a song · and of the people who play it"
	hud.ride_phone._pill.visible = true
	hud.online_panel.add_line("Anna", "Hello")
	hud._turn_box.visible = true
	var usual := 0.0
	for workout: bool in [false, true]:
		panel.visible = workout
		for state: Array in [[0, "", ""], [1, "Cadence 95", "Breathe out"], [5, "", ""], [0, "1\n2\n3\n4\n5", "Breathe out"], [0, "", ""]]:
			hud.game.events = range(state[0]).map(func(_i: int) -> Dictionary: return event)
			hud._update_info()
			panel._info_lbl.text = state[1]
			panel._cue_lbl.text = state[2]
			panel._cue_lbl.visible = state[2] != ""
			for i in 4:
				await _tree.process_frame
			var what := "row %s, workout %s, %d events, %d lines" % [size, workout, state[0], str(state[1]).count("\n") + 1]
			var left := hud._profile_box.get_global_rect()
			var right := hud._lap_card.get_global_rect()
			var row: Array[Rect2] = [left, right]
			if workout:
				row.insert(1, panel.get_global_rect())
			check("%s: one upper and one lower edge" % what, row.all(func(r: Rect2) -> bool: return absf(r.position.y - left.position.y) < 0.6 and absf(r.end.y - (size.y - RideHud.EDGE)) < 0.6), str(row))
			check("%s: the same margin left and right" % what, absf(left.position.x - RideHud.EDGE) < 0.6 and absf(right.end.x - (size.x - RideHud.EDGE)) < 0.6, str(row))
			if workout:
				var gaps := [row[1].position.x - left.end.x, right.position.x - row[1].end.x]
				check("%s: nothing overlaps" % what, gaps.min() >= RideHud.GAP - 0.6, str(gaps))
				check("%s: the workout stands in the middle" % what, absf(row[1].get_center().x - size.x * 0.5) < 0.6, str(row[1]))
				if size.x == 1920:
					check("%s: the gaps are equal" % what, absf(gaps[0] - gaps[1]) < 0.6 and absf(gaps[0] - RideHud.GAP) < 0.6, str(gaps))
			if state[0] <= 1 and not str(state[1]).contains("\n"):      # a cue or an event moves nothing
				usual = left.size.y if usual == 0.0 else usual
				check("%s: the usual height" % what, is_equal_approx(left.size.y, usual), "%.1f %.1f" % [left.size.y, usual])
			var on_it := {song = hud.ride_phone._pill, chat = hud.online_panel, directions = hud._turn_box}
			if workout:
				on_it.hint = hud._hint
			for key: String in on_it:
				var end := (on_it[key] as Control).get_global_rect().end.y
				check("%s: %s stands on the row" % [what, key], absf(left.position.y - RideHud.GAP - end) < 1.1, "%.1f %.1f" % [end, left.position.y])
	# The upper edge: the numbers and the card beside them are as high, and the right column has one gap.
	var status: Control = hud._status_dot.get_parent().get_parent().get_parent().get_parent()
	var numbers := hud.bar.get_global_rect()
	var map: Rect2 = (hud._map.get_parent() as Control).get_global_rect()
	var loop := hud._loop_box.get_global_rect()
	hud.online_card.visible = true
	await _tree.process_frame
	var riders := hud.online_card.get_global_rect()
	check("top %s: one upper edge" % size, [status.get_global_rect(), numbers, map].all(func(r: Rect2) -> bool: return absf(r.position.y - RideHud.EDGE) < 0.6))
	check("top %s: the first card is as high as the numbers" % size, absf(status.size.y - numbers.size.y) < 0.6, "%.1f %.1f" % [status.size.y, numbers.size.y])
	check("right %s: equal gaps, one edge" % size, absf(loop.position.y - map.end.y - RideHud.GAP) < 0.6 and absf(riders.position.y - loop.end.y - RideHud.GAP) < 0.6
		and absf(loop.end.x - map.end.x) < 0.6 and absf(riders.end.x - map.end.x) < 0.6, "%s %s %s" % [map, loop, riders])
	hud.game.queue_free()
	await _tree.process_frame
	_finished += 1
