# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Previews
extends RefCounted
## The menu pictures: photos of every route and the relief of every map, taken
## in the game itself (tools/make_previews.py, game/tools/export_routes.gd).

const DIR := "res://assets/previews/"
## The pictures a map introduces itself with, best first (route ids).
const GALLERY := {
	"valley": ["fondo_loop", "lake", "peaks_loop", "panorama", "forest_loop"],
	"fantasy": ["realm", "crag_loop", "star_loop", "mirror", "grand_loop"],
	"volcano": ["crater_loop", "coast", "ring", "highland_loop", "cinder_loop"],
}


static func of_route(route_id: String) -> Texture2D:
	return _load("route_%s.webp" % route_id.trim_suffix("_rev"))


static func of_map(map_id: String, i := 0) -> Texture2D:
	var g: Array = GALLERY[WorldStyle.valid(map_id)]
	return of_route(g[posmod(i, g.size())])


## The wide picture the home screen starts with (HomeScene at its first moment).
static func of_home(map_id: String) -> Texture2D:
	var t := _load("home_%s.webp" % WorldStyle.valid(map_id))
	return t if t else of_map(map_id)


## Shaded relief of the whole map, north up.
static func relief(map_id: String) -> Texture2D:
	return _load("map_%s.png" % WorldStyle.valid(map_id))


static func _load(file: String) -> Texture2D:
	return load(DIR + file) if ResourceLoader.exists(DIR + file) else null
