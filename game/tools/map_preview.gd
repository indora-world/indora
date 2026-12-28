# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Top-down preview of a map's land and roads (development tool):
##   godot --headless --path game -s tools/map_preview.gd -- --map=volcano --out=C:/x.png


func _init() -> void:
	var args := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			args[kv[0]] = kv[1]
	var map := str(args.get("map", "valley"))
	var t0 := Time.get_ticks_msec()
	var w := WorldGen.new(7, map)
	w.generate()
	print("%s generated in %d ms" % [map, Time.get_ticks_msec() - t0])
	var n := 1024
	var img := Image.create(n, n, false, Image.FORMAT_RGB8)
	var px := WorldGen.SIZE / n
	for j in n:
		for i in n:
			var x := -WorldGen.HALF + (i + 0.5) * px
			var z := -WorldGen.HALF + (j + 0.5) * px
			var h := w.height_at(x, z)
			var nrm := w.normal_at(x, z)
			var shade := clampf(nrm.dot(Vector3(-0.5, 0.7, -0.5).normalized()), 0.0, 1.0)
			var c: Color
			if h < WorldGen.WATER_LEVEL:
				c = Color(0.15, 0.3, 0.5).lerp(Color(0.05, 0.12, 0.25), clampf(-h / 20.0, 0.0, 1.0))
			else:
				var t := clampf(h / 600.0, 0.0, 1.0)
				c = Color(0.35, 0.55, 0.3).lerp(Color(0.6, 0.5, 0.4), smoothstep(0.05, 0.4, t)).lerp(Color(0.95, 0.95, 0.97), smoothstep(0.7, 0.85, t))
				if not w.ground.is_empty():
					var gi := clampi(roundi((x + WorldGen.HALF) / WorldGen.STEP), 0, WorldGen.RES - 1)
					var gj := clampi(roundi((z + WorldGen.HALF) / WorldGen.STEP), 0, WorldGen.RES - 1)
					var k := (gj * WorldGen.RES + gi) * 4
					c = c.lerp(Color(0.45, 0.55, 0.25), w.ground[k] / 255.0 * 0.6)
					c = c.lerp(Color(0.1, 0.1, 0.1), w.ground[k + 1] / 255.0 * 0.8)
					c = c.lerp(Color(0.85, 0.75, 0.3), w.ground[k + 2] / 255.0 * 0.6)
					c = c.lerp(Color(0.85, 0.45, 0.25), w.ground[k + 3] / 255.0 * 0.5)
				c = c * (0.45 + 0.75 * shade)
				# contour lines every 25 m
				if fmod(h, 25.0) < 0.9:
					c = c.darkened(0.15)
			img.set_pixel(i, j, c)
	var cols := [Color.WHITE, Color.YELLOW, Color.ORANGE_RED, Color.MAGENTA, Color.CYAN, Color.LIME, Color.HOT_PINK, Color.AQUA]
	for r in w.roads.size():
		var rd := w.roads[r]
		var col: Color = cols[r % cols.size()]
		for p in rd.points:
			var i := int((p.x + WorldGen.HALF) / px)
			var j := int((p.z + WorldGen.HALF) / px)
			for o in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1)]:
				if i + o.x >= 0 and j + o.y >= 0 and i + o.x < n and j + o.y < n:
					img.set_pixel(i + o.x, j + o.y, col)
		print("road %d %s: %.0f m, %d joins" % [r, rd.id, rd.length, rd.joins.size()])
	for s in w.sites:
		var p: Vector3 = s.pos
		var i := int((p.x + WorldGen.HALF) / px)
		var j := int((p.z + WorldGen.HALF) / px)
		for dj in range(-4, 5):
			for di in range(-4, 5):
				if i + di >= 0 and j + dj >= 0 and i + di < n and j + dj < n:
					img.set_pixel(i + di, j + dj, Color.RED)
		print("site %s at (%.0f, %.0f, %.0f)" % [s.kind, p.x, p.y, p.z])
	for key: String in w.features:
		var v: Variant = w.features[key]
		var pts: Array = []
		if v is Array:
			for e: Variant in v:
				if e is Dictionary and e.has("pos"):
					pts.append(e.pos)
				elif e is Vector3:
					pts.append(e)
				elif e is PackedVector3Array:
					for q in e:
						pts.append(q)
				elif e is Dictionary and e.has("top"):
					pts.append(e.top)
		elif v is Vector3 and v != Vector3.INF:
			pts.append(v)
		for p: Vector3 in pts:
			var i := int((p.x + WorldGen.HALF) / px)
			var j := int((p.z + WorldGen.HALF) / px)
			if i >= 1 and j >= 1 and i < n - 1 and j < n - 1:
				var c := Color.ORANGE if key == "lava" else Color.BLUE
				img.set_pixel(i, j, c)
				img.set_pixel(i + 1, j, c)
				img.set_pixel(i, j + 1, c)
	var routes := Route.all(w)
	for r in routes:
		var worst := 0.0
		var wd := 0.0
		var d := 0.0
		while d < r.length:
			var g := absf(r.grade(d))
			if g > worst:
				worst = g
				wd = d
			d += 4.0
		var wp := r.position(wd)
		print("route %s: %.1f km, %.0f m up, max %.1f %% (steepest %.1f %% at %.0f m, (%.0f, %.0f, %.0f) on %s)" % [r.id, r.length / 1000.0, r.climb, r.max_grade, worst, wd, wp.x, wp.y, wp.z, w.roads[r._road[int(wd / r.length * r._road.size())]].id])
	img.save_png(str(args.get("out", "user://map.png")))
	quit()
