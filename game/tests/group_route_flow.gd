# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends RefCounted
## The part of test_group_route.gd that needs the game's classes.

const ME := 2

var _tree: SceneTree
var _check: Callable
var game: Node
var _finished := 0


func check(name: String, ok: bool, detail := "") -> void:
	_check.call(name, ok, detail)


func run(tree: SceneTree, report: Callable) -> void:
	_tree = tree
	_check = report
	TranslationServer.set_locale("en")
	_test_lead()
	game = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	game.set("given_args", PackedStringArray(["--menu=home", "--route=lake"]))
	if game.get("given_args") != PackedStringArray(["--menu=home", "--route=lake"]):
		check("test mode", false)      # never run a test with the real trainer and files
		return
	tree.root.add_child(game)
	await tree.process_frame
	Settings.online_server = "http://127.0.0.1:9"       # nobody answers there
	await _test_group_page()
	await _test_ride_options()
	await game.start_ride(game.ride_options)
	check("riding", game.is_riding() and game.route.id == "lake")
	await _test_solo_change()
	await _test_follow()
	await _test_pause_menu()
	await _test_leave()
	check("every part ran to its end", _finished == 7)


# --- Who leads (no game needed) -----------------------------------------------------

func _lead(l: GroupLead, leader: Dictionary, mine: int, seconds := 0.5) -> Array:
	var news := []
	var t := 0.0
	while t < seconds:
		var n := l.update(leader, mine, 0.5)
		if n != GroupLead.News.NOTHING:
			news.append(n)
		t += 0.5
	return news


func _test_lead() -> void:
	var l := GroupLead.new()
	var anna := {id = 1, name = "Anna", route = 0, you = false}
	check("lead: nothing to say while together", _lead(l, anna, 0, 5.0).is_empty())
	anna.route = 3
	check("lead: a new route is not said at once", _lead(l, anna, 0, 1.0).is_empty())
	check("lead: but once it lasts", _lead(l, anna, 0, 2.0) == [GroupLead.News.NEW_ROUTE] and l.offered == 3)
	check("lead: and only once", _lead(l, anna, 0, 30.0).is_empty())
	check("lead: riding along settles it", _lead(l, anna, 3, 3.0) == [GroupLead.News.TOGETHER] and l.offered == -1)
	check("lead: going your own way is no news", _lead(l, anna, 5, 10.0).is_empty())
	anna.route = 4
	_lead(l, anna, 3, 0.5)
	anna.route = 3
	check("lead: a choice taken back at a junction is no news", _lead(l, anna, 3, 5.0).is_empty())
	check("lead: a lost connection is no news", _lead(l, {}, 3, 5.0).is_empty())
	check("lead: nor is a leader without a position", _lead(l, {id = 1, name = "Anna", route = -1, you = false}, 3, 5.0).is_empty())
	var ben := {id = 2, name = "Ben", route = 3, you = false}
	check("lead: somebody else takes over", _lead(l, ben, 3, 3.0) == [GroupLead.News.OTHER_LEADS])
	check("lead: you take over", _lead(l, {id = 3, name = "", route = -1, you = true}, 3, 3.0) == [GroupLead.News.YOU_LEAD])
	l.reset()
	check("lead: starting a group needs no message", _lead(l, {id = 1, name = "", route = -1, you = true}, 0, 3.0).is_empty())
	_finished += 1


# --- Before the ride ----------------------------------------------------------------

func _test_group_page() -> void:
	game.menu.go("together")
	await _tree.process_frame
	var page := game.menu.top() as GroupRideScreen
	check("page: shows the group's route", _has_text(page, game.tr("ROUTE_LAKE")) or _has_text(page, game.tr(page.group_route().name_key)))
	page.choose_route()
	await _tree.process_frame
	var pick := game.menu.top() as RideSetupScreen
	check("page: the choice stays with riding together", pick != null and game.menu.current_tab() == "together", game.menu.current_tab())
	check("page: it has no way into a ride alone", pick._group_button == null and pick._start.text == game.tr("PICK_USE"), pick._start.text)
	check("page: and no rivers", pick._cards.values().size() == RouteCatalog.bases("valley").size())
	pick._pick_route("shore")
	check("page: another route is chosen", game.ride_options.route == "shore", str(game.ride_options.route))
	pick.close()
	await _tree.process_frame
	check("page: Back keeps the route from before", game.menu.top() == page and game.ride_options.route == "lake" and page.group_route().id == "lake", str(game.ride_options.route))
	page.choose_route()
	await _tree.process_frame
	pick = game.menu.top() as RideSetupScreen
	pick._pick_route("shore")
	pick._go()
	await _tree.process_frame
	check("page: Use this route leads back, nothing starts", game.menu.top() == page and not game.is_riding() and not game.is_loading())
	check("page: with the new route", page.group_route().id == "shore" and _has_text(page, game.tr(RouteCatalog.find("shore").name_key)))
	game.ride_options.route = RouteCatalog.water("valley")[0].id
	check("page: a group never gets a river", not page.group_route().is_water())
	game.ride_options.route = "lake"
	_finished += 1


func _has_text(n: Node, text: String) -> bool:
	if (n is Label or n is Button) and str(n.get("text")).contains(text):
		return true
	return n.get_children().any(func(c: Node) -> bool: return _has_text(c, text))


# --- During the ride ----------------------------------------------------------------

func _ridden() -> float:
	return game.distance - game._start_distance


## The options of a ride know only alone and public: there is one way into a group.
func _test_ride_options() -> void:
	game.menu.go("ride")
	var sheet := RideOptionsScreen.new()
	game.menu.open(sheet)
	await _tree.process_frame
	check("options: alone or public", RideOptionsScreen.ONLINE == ["off", "public"])
	check("options: no code to enter", sheet.find_children("*", "LineEdit", true, false).is_empty())
	check("options: they say where groups are", sheet.find_children("*", "Label", true, false).any(
		func(l: Label) -> bool: return l.text == TranslationServer.translate("SETUP_ONLINE_HINT")))
	game.menu.back()      # the button of the home page that had the focus before is gone by now
	for i in 2:
		await _tree.process_frame
	check("options: closing them leaves a button in focus", game.menu.top().is_ancestor_of(_tree.root.gui_get_focus_owner()))
	game.menu.go("home")
	await _tree.process_frame
	_finished += 1


func _test_solo_change() -> void:
	game._place_at(1200.0)
	game._start_distance = 0.0
	game.physics.speed = 0.0
	var before := _ridden()
	game.change_route(RouteCatalog.find("shore"))
	check("alone: the ride goes on at the start of the new route", game.route.id == "shore" and game.route.lap_pos(game.distance) < 5.0, "%s %.1f" % [game.route.id, game.distance])
	check("alone: what was ridden stays", absf(_ridden() - before) < 1.0, "%.1f, before %.1f" % [_ridden(), before])
	check("alone: no lap was made of the jump", game.laps.is_empty(), str(game.laps))
	check("alone: the rider stands on the new road", game.rider.global_position.distance_to(game.route.place(game.distance)) < 12.0)
	check("alone: the next ride suggests this route", game.ride_options.route == "shore")
	check("alone: nobody is asked", not game.hud.offer.visible and game.lead_text() == "" and game.leader_elsewhere().is_empty())
	game.change_route(RouteCatalog.find("lake"))
	check("alone: and back", game.route.id == "lake")
	await _tree.process_frame
	_finished += 1


## Others in the group, as if the server had said so.
func _join_group(names: Dictionary) -> void:
	var o: OnlineRide = game.online
	o.set_process(false)
	o._client = RealtimeClient.new()
	o._client.my_id = ME
	o._group = "ABC234"
	o.group_code = "ABC234"
	o.remotes.routes = game.routes
	for id: int in names:
		o.remotes.set_info(id, names[id], 0)
	o._set_status(OnlineRide.Status.ONLINE, "")


func _put(id: int, route_id: String, d: float) -> void:
	var r: RemoteRiders.Remote = game.online.remotes.riders[id]
	r.active = true
	r.route = game.routes.find(Route.find(game.routes, route_id))
	r.d = d
	r.samples.clear()
	r.samples.append({ms = Time.get_ticks_msec(), route = r.route, d = d, lane = 1.6, speed = 0.0, power = 150.0, cadence = 80.0, flags = 0})


func _watch(seconds: float) -> void:
	var t := 0.0
	while t < seconds:
		game._watch_leader(0.5)
		t += 0.5


func _press(action: String) -> void:
	game._emit_ui_action(action)
	for i in 3:
		await _tree.process_frame


func _test_follow() -> void:
	_join_group({1: "Anna", 3: "Cleo"})
	game._place_at(500.0)
	game._start_distance = -2000.0
	game.physics.speed = 0.0
	game.trainer.sim_power = 0.0
	_put(1, "lake", 520.0)
	_put(3, "lake", 480.0)
	_watch(3.0)
	check("group: the longest in it leads", game.online.leader().get("name", "") == "Anna" and not game.online.leader().you)
	check("group: the display says so", game.lead_text().contains("Anna"), game.lead_text())
	check("group: and marks them in the list", game.rider_list().filter(func(r: Dictionary) -> bool: return r.leads).size() == 1)
	check("group: together there is nothing to ask", not game.hud.offer.visible and game.leader_elsewhere().is_empty())
	_put(1, "shore", 900.0)
	_watch(2.5)
	var shore: String = game.tr(RouteCatalog.find("shore").name_key)
	check("group: a new route of the leader is offered", game.hud.offer.visible and _has_text(game.hud.offer, "Anna") and _has_text(game.hud.offer, shore))
	check("group: nobody is moved without agreeing", game.route.id == "lake")
	check("group: the display names their route", game.lead_text().contains(shore), game.lead_text())
	var before := _ridden()
	await _press("indora_follow")
	check("group: one key rides along", game.route.id == "shore" and absf(game.route.lap_pos(game.distance) - (900.0 - game.JOIN_BEHIND)) < 4.0, "%s %.1f" % [game.route.id, game.distance])
	check("group: what was ridden stays", absf(_ridden() - before) < 4.0, "%.1f, before %.1f" % [_ridden(), before])
	check("group: the jump is told as waiting", game._hold_waiting > 0.0)
	check("group: the question is gone", not game.hud.offer.visible)
	_put(1, "lake", 100.0)
	_watch(2.5)
	check("group: the next change is offered again", game.hud.offer.visible)
	game.hud.offer.close()
	_watch(5.0)
	check("group: staying is asked only once", not game.hud.offer.visible and game.route.id == "shore")
	await _press("indora_follow")
	check("group: without a question the key does nothing", game.route.id == "shore")
	check("group: the way back stays open", game.leader_elsewhere().get("name", "") == "Anna")
	game.ride_along()
	check("group: and leads to them", game.route.id == "lake")
	_put(1, "lake", 2500.0)
	check("group: also when they are far ahead", not game.leader_elsewhere().is_empty())
	game.ride_along()
	check("group: right behind them", absf(game.route.lap_pos(game.distance) - (2500.0 - game.JOIN_BEHIND)) < 4.0, "%.1f" % game.distance)
	game.change_route(RouteCatalog.find("shore"))
	_watch(5.0)
	check("group: your own way is not questioned", game.route.id == "shore" and not game.hud.offer.visible)
	_finished += 1


func _test_pause_menu() -> void:
	game.open_pause()
	await _tree.process_frame
	var pause := game.menu.top() as PauseScreen
	check("pause: leads to the leader by name", pause._with.visible and pause._with.text.contains("Anna"), pause._with.text)
	check("pause: and out of the group", pause._leave.visible and pause._leave.text == game.tr("GROUP_LEAVE"))
	check("pause: fits the screen", pause.get_child(1).get_child(0).get_combined_minimum_size().y < 1040.0, str(pause.get_child(1).get_child(0).get_combined_minimum_size()))
	pause.change_route()
	await _tree.process_frame
	var pick := game.menu.top() as RideSetupScreen
	check("pause: only routes of this world", pick._maps.is_empty() and pick._cards.size() == RouteCatalog.bases("valley").size())
	check("pause: not the one being ridden", pick._route.id == "shore" and pick._start.disabled)
	pick.set_reverse(true)
	check("pause: the other way round counts as another route", not pick._start.disabled)
	pick._pick_route("lake")
	check("pause: a new route starts in its own direction", pick._route.id == "lake", pick._route.id)
	check("pause: another one can be taken", not pick._start.disabled and pick._start.text == game.tr("PICK_RIDE"))
	pick.close()
	await _tree.process_frame
	check("pause: Back changes nothing", game.menu.top() == pause and game.route.id == "shore" and game.ride_options.route == "shore")
	pause.change_route()
	await _tree.process_frame
	pick = game.menu.top() as RideSetupScreen
	pick._pick_route("lake")
	pick._go()
	await _tree.process_frame
	check("pause: the ride goes on there at once", not game.menu.is_open() and game.route.id == "lake" and not game._paused)
	_finished += 1


func _test_leave() -> void:
	game.online.remotes.remove(1)
	_watch(2.0)
	check("leave: the next one takes over", game.online.leader().you and game.lead_text() == game.tr("GROUP_YOU_LEAD"), game.lead_text())
	check("leave: nobody to follow then", game.leader_elsewhere().is_empty())
	var before := _ridden()
	game.leave_online()
	check("leave: the ride goes on alone", game.is_riding() and not game.online.is_active() and absf(_ridden() - before) < 1.0)
	check("leave: the group's card is gone", not game.hud.online_card.visible and game.lead_text() == "")
	_finished += 1
