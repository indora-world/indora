# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Prints the road profile: steepest climbs/descents and sharpest bends, to pick
## test spots. Run: godot --headless -s res://tools/grade_scan.gd


func _init() -> void:
	var w := WorldGen.new()
	w.generate()
	print("road length %.0f m" % w.road_length)
	var s := 0.0
	var rows := []
	while s < w.road_length:
		var a := w.road_curve.sample_baked(fposmod(s - 5.0, w.road_length))
		var b := w.road_curve.sample_baked(s)
		var c := w.road_curve.sample_baked(fposmod(s + 5.0, w.road_length))
		var f1 := Vector3(b.x - a.x, 0, b.z - a.z).normalized()
		var f2 := Vector3(c.x - b.x, 0, c.z - b.z).normalized()
		rows.append([s, w.grade_at(s, 30.0), -f1.cross(f2).y / 5.0])
		s += 25.0
	rows.sort_custom(func(x, y): return x[1] > y[1])
	print("climbs:   ", rows.slice(0, 6).map(func(r): return "%.0f m %.1f%%" % [r[0], r[1]]))
	print("descents: ", rows.slice(rows.size() - 6).map(func(r): return "%.0f m %.1f%%" % [r[0], r[1]]))
	rows.sort_custom(func(x, y): return absf(x[2]) > absf(y[2]))
	print("bends:    ", rows.slice(0, 8).map(func(r): return "%.0f m r=%.0f m %s" % [r[0], 1.0 / absf(r[2]), "R" if r[2] > 0 else "L"]))
	quit()
