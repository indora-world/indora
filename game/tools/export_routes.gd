# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Writes what the menus show of every map: res://routes/<map>.json (RouteCatalog)
## and the relief behind the route map, res://assets/previews/map_<map>.png:
##   godot --headless --path game -s res://tools/export_routes.gd
## Run it after changing roads, routes or the land, together with
## export_online_maps.gd; tests/test_menu.gd fails until then.

const RELIEF := 512


func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(RouteCatalog.DIR))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://assets/previews"))
	for m: String in WorldStyle.IDS:
		var w := WorldGen.new(7, m)
		w.generate()
		var routes := Route.all(w)
		var f := FileAccess.open(RouteCatalog.DIR + m + ".json", FileAccess.WRITE)
		f.store_string(RouteCatalog.to_text(RouteCatalog.export_map(w, routes)))
		f.close()
		_relief(w).save_png("res://assets/previews/map_%s.png" % m)
		print("%s: %d routes" % [m, routes.size()])
	quit()


## Shaded relief in the colours of dusk: the land from deep violet to warm rock
## and snow, lit from the north-west, with the water left dark.
func _relief(w: WorldGen) -> Image:
	var img := Image.create_empty(RELIEF, RELIEF, false, Image.FORMAT_RGB8)
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.12, 0.45, 0.8, 1.0])
	ramp.colors = PackedColorArray([Color("2b3040"), Color("343a48"), Color("5b5560"), Color("98837a"), Color("e6d6c4")])
	var light := Vector3(-0.6, 0.75, -0.55).normalized()
	var top := 0.0
	for h in w.heights:
		top = maxf(top, h)
	var e := WorldGen.SIZE / RELIEF
	for j in RELIEF:
		for i in RELIEF:
			var x := -WorldGen.HALF + (i + 0.5) * e
			var z := -WorldGen.HALF + (j + 0.5) * e
			var h := w.height_at(x, z)
			if h < 0.0:
				img.set_pixel(i, j, Color("141c2c").lerp(Color("1d2a3e"), clampf(1.0 + h / 6.0, 0.0, 1.0)))
				continue
			var dx := (w.height_at(x + e, z) - w.height_at(x - e, z)) / (2.0 * e)
			var dz := (w.height_at(x, z + e) - w.height_at(x, z - e)) / (2.0 * e)
			var lit := Vector3(-dx * 1.4, 1.0, -dz * 1.4).normalized().dot(light)
			var c := ramp.sample(clampf(h / top, 0.0, 1.0))
			img.set_pixel(i, j, (c * (0.35 + 0.95 * maxf(lit, 0.0))).clamp())
	return img
