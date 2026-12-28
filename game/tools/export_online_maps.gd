# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Writes the route geometry of every map for the server:
##   godot --headless --path game -s res://tools/export_online_maps.gd
## Run it after changing roads or routes and commit server/data/maps/*.json;
## tests/test_online.gd fails until then.


func _init() -> void:
	var dir := ProjectSettings.globalize_path("res://").path_join("../server/data/maps").simplify_path()
	DirAccess.make_dir_recursive_absolute(dir)
	for m: String in Route.MAP_ROUTES:
		var w := WorldGen.new(7, m)
		w.generate()
		var data := OnlineMaps.export_routes(m, Route.all(w))
		var f := FileAccess.open(dir.path_join(m + ".json"), FileAccess.WRITE)
		if f == null:
			push_error("cannot write %s" % dir.path_join(m + ".json"))
			quit(1)
			return
		f.store_string(JSON.stringify(data, "", true) + "\n")
		f.close()
		print("%s: %d routes, version %s" % [m, (data.routes as Array).size(), data.version])
	quit()
