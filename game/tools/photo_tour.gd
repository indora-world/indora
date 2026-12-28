# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends RefCounted
## Takes a list of pictures in one run (menu pictures, checking many places):
##   godot --path game -- --style=valley --tour=<list.json> --tourdir=<folder>
## The list holds one dictionary per picture: {name, route, d (metres, or a
## share of the lap below 1), hour, bike, cam} with cam a camera name, or
## "photo" with at / look = [forward, right, up] metres from the rider and fov,
## or with `view`, the name of a landmark's view (see --look), without the rider.
## `hud` = true keeps the ride display.
## With `hours`, a list of times of day, the world stands still and is taken once
## at each of them (name_00, name_01, ...): an evening at one place.

const SETTLE := 75          # frames before each picture (camera, exposure, TAA)
const HOUR_SETTLE := 24     # between two hours of the same place (sky light, TAA)


static func run(game: Node, list_path: String, out_dir: String) -> void:
	var list: Array = JSON.parse_string(FileAccess.get_file_as_string(list_path))
	DirAccess.make_dir_recursive_absolute(out_dir)
	var tree := game.get_tree()
	if game._parse_args().has("size"):
		_resize(game, str(game._parse_args().size))
	game.hud.visible = false
	for v: Dictionary in list:
		var r: Route = game._find_route(str(v.route))
		var d := float(v.get("d", 0.0))
		game.route = r
		game.distance = d * r.length if d < 1.0 else d
		game._prev_distance = game.distance
		game.set_bike_type(str(v.get("bike", RidePhysics.BIKE_HARDTAIL if r.is_mtb() else RidePhysics.BIKE_ROAD)))
		game.sky.hour = float(v.get("hour", 18.6))
		game.ride_options.boat = str(v.get("boat", RidePhysics.BOAT_KAYAK))
		game._board()      # a boat on the water, the bike on the road
		game.physics.speed = float(v.get("speed", 3.0 if r.is_water() else (6.0 if r.is_mtb() else 8.5)))
		if game.traffic:
			game.traffic.reset(r, game.distance)
		elif not r.is_water():
			game._make_road_users(int(Quality.preset(Settings.quality).riders), "off")
		game.photo_at = _vec(v.get("at", [-8.0, -2.6, 2.6]))
		game.photo_look = _vec(v.get("look", [30.0, 1.5, 1.6]))
		game.photo_fov = float(v.get("fov", 55.0))
		game._look_id = str(v.get("view", ""))
		game.rider.visible = not v.has("view") and not r.is_water()
		game.set_camera("secret" if v.has("view") else str(v.get("cam", "photo")))
		game.hud.visible = bool(v.get("hud", false))
		for i in int(v.get("settle", SETTLE)):
			await tree.process_frame
		if v.has("hours"):
			await _hours(game, v, out_dir)
			continue
		game.get_viewport().get_texture().get_image().save_png(out_dir.path_join(str(v.name) + ".png"))
		print("photo ", v.name)
	tree.quit()


static func _hours(game: Node, v: Dictionary, out_dir: String) -> void:
	Engine.time_scale = 0.0
	var i := 0
	for h: float in v.hours:
		game.sky.hour = h
		for f in HOUR_SETTLE:
			await game.get_tree().process_frame
		game.get_viewport().get_texture().get_image().save_png(out_dir.path_join("%s_%02d.png" % [v.name, i]))
		i += 1
	Engine.time_scale = 1.0
	print("photo ", v.name)


## Pictures of the home scene, without the menu: how it looks t seconds after a
## start at some place (menu pictures home_<map>, finding good places):
##   godot --path game -- --menu=home --style=valley --hometour=<list.json> --tourdir=<folder> --size=3840x1080
## with {name, route, at (share of the lap), hour, t}; without route: as in HomeScene.STARTS.
static func run_home(game: Node, list_path: String, out_dir: String) -> void:
	var list: Array = JSON.parse_string(FileAccess.get_file_as_string(list_path))
	DirAccess.make_dir_recursive_absolute(out_dir)
	var tree := game.get_tree()
	var home: HomeScene = game.home
	_resize(game, str(game._parse_args().get("size", "3840x1080")))
	while game.menu.backdrop.live < 1.0:
		await tree.process_frame
	game.menu.visible = false
	for v: Dictionary in list:
		var start: Dictionary = v if v.has("route") else HomeScene.STARTS[home.map]
		home.begin(home.map, game.world, game.routes, game.rider, start)
		game.sky.hour = float(start.hour)
		for i in int(float(v.get("t", 0.0)) * 20.0):
			home.advance(0.05)
		for i in int(v.get("settle", 40)):
			await tree.process_frame
		game.get_viewport().get_texture().get_image().save_png(out_dir.path_join(str(v.name) + ".png"))
		print("photo ", v.name)
	tree.quit()


## The window may be larger than the screen: the pictures are taken from its viewport.
static func _resize(game: Node, size: String) -> void:
	var s := size.split("x")
	var win: Window = game.get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = Vector2i(int(s[0]), int(s[1]))


static func _vec(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])
