# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## The menus and the way into a ride. The menus show routes and pictures from
## files, so these must match the maps; and no map may be built before a ride
## starts:
##   godot --headless --path game -s res://tests/test_menu.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_test_catalogue()
	_test_pictures()
	_run.call_deferred()


func _run() -> void:
	# Loaded here, not by name: the screens use the autoloads, which are not there
	# yet when this script is compiled.
	await (load("res://tests/menu_flow.gd") as GDScript).new().run(self, check)
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _test_catalogue() -> void:
	for m: String in WorldStyle.IDS:
		var w := WorldGen.new(7, m)
		w.generate()
		var f := FileAccess.open(RouteCatalog.DIR + m + ".json", FileAccess.READ)
		var same := f != null and f.get_as_text() == RouteCatalog.to_text(RouteCatalog.export_map(w, Route.all(w)))
		check("menu: routes/%s.json matches the map" % m, same, "" if same else "run tools/export_routes.gd")


func _test_pictures() -> void:
	for m: String in WorldStyle.IDS:
		var missing := PackedStringArray()
		for r in RouteCatalog.bases(m):
			if Previews.of_route(r.id) == null:
				missing.append(r.id)
		check("menu: a picture of every route of " + m, missing.is_empty(), ", ".join(missing))
		check("menu: relief of " + m, Previews.relief(m) != null)
		# The blur behind the menu pages takes the smaller copies of a picture.
		check("menu: home picture of %s has mipmaps" % m, Previews.of_home(m).get_image().has_mipmaps())
		check("menu: gallery of " + m, range(Previews.GALLERY[m].size()).all(func(i: int) -> bool: return Previews.of_map(m, i) != null))
