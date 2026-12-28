# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Branch turns, U-turns and the rounded corners of routes keep both tyres on the
## road and trail meshes the player sees, and join the routes without a jump.
##   godot --headless --path game -s res://tests/test_turns.gd

const DT := 1.0 / 60.0

var failures := 0
var w: WorldGen
var nav: RideNavigator
var meshes := {}        # road -> [columns, vertices, distance of each row]
var roads_at := {}      # Vector2i cell of 16 m -> {road: true}
var worst := {}         # what -> [value, where]


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	for style: String in ["valley", "fantasy", "volcano"]:
		w = WorldGen.new(7, style)
		w.generate()
		var routes := Route.all(w)
		nav = RideNavigator.new()
		nav.build(w, routes)
		meshes.clear()
		roads_at.clear()
		for r in w.roads.size():
			for p in w.roads[r].points:
				for k in 9:
					var cell := Vector2i(floori(p.x / 16.0) + k % 3 - 1, floori(p.z / 16.0) + k / 3 - 1)
					if not roads_at.has(cell):
						roads_at[cell] = {}
					roads_at[cell][r] = true

		worst.clear()
		var turns := _uturns(routes)
		check("%s: U-turns run" % style, turns > 40, "%d" % turns)
		_report(style + " U-turns")

		worst.clear()
		turns = _branches(routes)
		check("%s: branch turns run" % style, turns > 30, "%d" % turns)
		check("%s: every branch offered leads down that road" % style, not worst.has("astray"), str(worst.get("astray", "")))
		_report(style + " branch turns")

		worst.clear()
		turns = _corners(routes)
		check("%s: routes ride their corners on the road" % style, turns > 20 and _worst("gap") < 0.06,
				"%d corners, %.3f m at %s" % [turns, _worst("gap"), worst.get("gap", [0.0, ""])[1]])
		_same_place(routes, style)
	print("%d failure(s)" % failures)
	quit(mini(failures, 1))


func _report(what: String) -> void:
	check("%s: both tyres on the road" % what, _worst("gap") < 0.08, _show("gap"))
	check("%s: begin and end where the routes are" % what, _worst("jump") < 0.03, _show("jump"))
	check("%s: begin and end without a kink" % what, _worst("kink") < 8.0, _show("kink"))
	check("%s: slow enough for the bend" % what, _worst("lean") < 1.25, _show("lean"))


func _worst(k: String) -> float:
	return float(worst.get(k, [0.0])[0])


func _show(k: String) -> String:
	return "worst %.3f at %s" % worst.get(k, [0.0, "-"])


func _note(k: String, v: float, where: String) -> void:
	if v > _worst(k):
		worst[k] = [v, where]


## U-turns all along the routes, from the usual lane and the passing lane, slow and fast.
func _uturns(routes: Array[Route]) -> int:
	var n := 0
	for r in routes:
		if r.is_water() or r.id.ends_with("_rev"):
			continue
		for k in 8:
			var d := r.length * (k + 0.37) / 8.0
			var v: float = [3.0, 7.0, 12.0][n % 3]
			var lane: float = [1.6, 1.6, 2.1, -2.4][n % 4] * r.lane_scale(d)
			nav.reset()
			if nav.start_uturn(r, d, lane, v):
				_ride(r, d, lane, v, "%s %.0f m, lane %.1f, %.0f m/s" % [r.id, d, lane, v])
				n += 1
	return n


## Every way to turn off at every junction, once, chosen as soon as the arrows show.
func _branches(routes: Array[Route]) -> int:
	var n := 0
	var seen := {}
	for r in routes:
		if r.is_water():
			continue
		nav.reset()
		var d := 0.0
		while d < r.length:
			var near := INF
			for j in nav.junctions:
				near = minf(near, r.position(d).distance_to(j.pos))
			if near > 70.0:
				d += near - 60.0
				continue
			d += 8.0
			nav.update_approach(r, d, 1.6, 7.0, 0.1)
			if not nav.has_choice() or nav.dist_to_junction < 25.0:
				continue
			var from := r.road_at(d)
			var junction := nav.active_junction.id
			for b: RideNavigator.Branch in nav.active_options.slice(1):
				var key := "%d %d %d %d %d" % [junction, from.road, from.sign, b.road, b.sign]
				if seen.has(key):
					continue
				seen[key] = true
				var v: float = [4.0, 8.0, 12.0][n % 3]
				var x := d
				while not nav.is_maneuvering() and x < d + 60.0:
					for k in nav.active_options.size():
						if nav.active_options[k].road == b.road and nav.active_options[k].sign == b.sign:
							nav.selected_idx = k
					var dt := DT if nav.dist_to_junction < 18.0 else 0.1
					v = maxf(minf(v, minf(r.corner_speed(x, v), nav.approach_speed())), v - 4.0 * dt)
					x += v * dt
					nav.update_approach(r, x, 1.6 * r.lane_scale(x), v, dt)
				if nav.is_maneuvering():
					var where := "%s %.0f m to %s, %.0f m/s" % [r.id, x, w.roads[b.road].id, v]
					var h := _ride(r, x, 1.6 * r.lane_scale(x), v, where)
					var end: Vector3 = (h.route as Route).position(float(h.d))
					if absf(w.roads[b.road].locate(end, b.s + 18.0 * b.sign).y) > 3.0:
						worst["astray"] = where
					n += 1
				nav.reset()
				nav.update_approach(r, d, 1.6, 7.0, 0.1)
	return n


## Rides the turn that has just begun, like the game does; returns the handoff.
func _ride(r: Route, d: float, lane: float, v: float, where: String) -> Dictionary:
	var av := Node3D.new()
	root.add_child(av)
	r.place_avatar(av, d, lane)
	var was := av.global_transform
	var i := 0
	while nav.is_maneuvering() and i < 3000:
		var st := nav.step_maneuver(v, DT)
		var cap := float(st.speed_cap)
		if v > cap:
			v = maxf(cap, v - 4.5 * DT)
		var now := Transform3D(Basis.looking_at(st.fwd, Vector3.UP), st.pos)
		if i == 0:
			_note("jump", now.origin.distance_to(was.origin) - maxf(v, 2.8) * DT, where)
			_note("kink", rad_to_deg(now.basis.z.angle_to(was.basis.z)), where)
		if nav.mode == RideNavigator.Mode.BRANCH:
			_note("lean", v * v * absf(float(st.curvature)) / Route.LEAN_ACCEL, where)
		if i % 10 == 0:
			for z: float in [nav.wheels.x, -nav.wheels.y]:
				_gap(now * Vector3(0.0, 0.0, z), where)
		was = now
		i += 1
	var h := nav.pop_handoff()
	(h.route as Route).place_avatar(av, float(h.d), float(h.lane) * (h.route as Route).lane_scale(float(h.d)))
	_note("jump", av.global_position.distance_to(was.origin), where)
	_note("kink", rad_to_deg(av.global_basis.z.angle_to(was.basis.z)), where)
	av.free()
	return h


## The rounded corners at the junctions, as riders and vehicles follow them.
func _corners(routes: Array[Route]) -> int:
	var seen := {}
	for r in routes:
		if r.is_water():
			continue
		for i: int in r._corner:
			var d := r.length * i / r._lat.size()
			var p := r.road_point(d, 1.6 * r.lane_scale(d))
			var spot := Vector2i(int(p.x / 2.0), int(p.z / 2.0))
			if not seen.has(spot):
				seen[spot] = true
				_gap(p, "%s %.0f m" % [r.id, d])
	return seen.size()


## Notes how far p is from the road meshes seen from above there. Where one road's edge
## lies a little higher than the next road, the tyre may roll over that step.
func _gap(p: Vector3, where: String) -> void:
	var low := _top(p)
	if low == -INF:
		_note("gap", 9.0, where)
		return
	var high := low
	if absf(p.y - low) > 0.05:
		for k in 8:
			var y := _top(p + Vector3(0.35, 0.0, 0.0).rotated(Vector3.UP, TAU * k / 8.0))
			if y > -INF:
				low = minf(low, y)
				high = maxf(high, y)
	_note("gap", maxf(p.y - high, low - p.y), where)


## Height of the highest road mesh at p (x, z), -INF where there is none.
func _top(p: Vector3) -> float:
	var top := -INF
	for r: int in roads_at.get(Vector2i(floori(p.x / 16.0), floori(p.z / 16.0)), {}):
		var m := _mesh(r)
		var rows: PackedFloat32Array = m[2]
		var rd := w.roads[r]
		var at := rd.locate(p, rd.curve.get_closest_offset(p))
		if absf(at.y) > 6.0:
			continue
		var cols: int = m[0]
		var v: PackedVector3Array = m[1]
		var k0 := rows.bsearch(at.x)
		for i in range(k0 - 4, k0 + 4):
			var k := posmod(i, rows.size() - 1) if rd.closed else clampi(i, 0, rows.size() - 2)
			for c in cols - 1:
				var a := k * cols + c
				top = maxf(top, _over(p, v[a], v[a + cols], v[a + 1]))
				top = maxf(top, _over(p, v[a + 1], v[a + cols], v[a + cols + 1]))
	return top


## Height of the triangle a b c at p (x, z), -INF beside it.
func _over(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> float:
	var det := (b.z - c.z) * (a.x - c.x) + (c.x - b.x) * (a.z - c.z)
	if absf(det) < 1e-9:
		return -INF
	var u := ((b.z - c.z) * (p.x - c.x) + (c.x - b.x) * (p.z - c.z)) / det
	var t := ((c.z - a.z) * (p.x - c.x) + (a.x - c.x) * (p.z - c.z)) / det
	if u < -0.001 or t < -0.001 or u + t > 1.001:
		return -INF
	return u * a.y + t * b.y + (1.0 - u - t) * c.y


## Road r as it is drawn: [columns, vertices row by row, distance of each row].
func _mesh(r: int) -> Array:
	if meshes.has(r):
		return meshes[r]
	var builder := WorldBuilder.new(w)
	var parts: Array[Mesh] = []
	var cols := 17
	if w.roads[r].surface == RidePhysics.SURFACE_TRAIL:
		var node := Node3D.new()
		TrailBuilder.new(builder)._strip(node, r, null)
		for mi: MeshInstance3D in node.get_children():
			parts.append(mi.mesh)
		node.free()
		cols = TrailBuilder.COLS.size()
	else:
		parts.append(builder._road_mesh(r))
	var v := PackedVector3Array()
	var rows := PackedFloat32Array()
	for mesh in parts:
		var arrays := mesh.surface_get_arrays(0)
		var pts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		if uv[0].y != uv[1].y:
			# SurfaceTool numbers the points as the triangles use them: the first two rows take turns.
			var mixed := pts.slice(0, 2 * cols)
			for c in cols:
				pts[c] = mixed[2 * c]
				pts[cols + c] = mixed[2 * c + 1]
			var second := uv[1]
			uv[0] = Vector2(0.0, uv[0].y)
			uv[cols] = second
		v.append_array(pts)
		for i in range(0, uv.size(), cols):
			rows.append(uv[i].y)
	meshes[r] = [cols, v, rows]
	return meshes[r]


## Route.find_road_pos() looks at few of a route's samples: it has to find what looking at
## all of them does.
func _same_place(routes: Array[Route], style: String) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var found := 0
	var other := PackedStringArray()
	for r in routes:
		if r.is_water():
			continue
		for k in 12:
			var at := r.road_at(rng.randf_range(0.0, r.length))
			var s := float(at.s) + rng.randf_range(-30.0, 30.0)
			var way := float(at.sign) * (1.0 if k % 4 > 0 else -1.0)
			var rd := w.roads[int(at.road)]
			var best := -1
			var least := 16.0
			for i in r._road.size():
				var gap := absf(r._s[i] - rd.wrap_s(s))
				gap = minf(gap, rd.length - gap) if rd.closed else gap
				if r._road[i] == int(at.road) and r._sign[i] * way > 0.0 and gap < least:
					least = gap
					best = i
			var d := r.find_road_pos(int(at.road), s, way)
			var step := r.length / float(r._road.size())
			if best < 0:
				if d >= 0.0:
					other.append("%s: %.0f instead of none" % [r.id, d])
			elif d < 0.0 or absf(wrapf(d - best * step, -0.5 * r.length, 0.5 * r.length)) > step + least:
				other.append("%s: %.0f instead of %.0f" % [r.id, d, best * step])
			found += int(best >= 0)
	check("%s: places on a route are found" % style, found > 100 and other.is_empty(), "%d, wrong: %s" % [found, ", ".join(other.slice(0, 4))])
