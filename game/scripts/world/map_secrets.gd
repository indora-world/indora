# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name MapSecrets
extends RefCounted
## Secrets of the fire-and-ice island and of the enchanted realm (the valley's are
## in Landmarks): built from simple shapes with Landmarks' helpers, registered in
## its secret_pos and views, animated from Landmarks.update().
##
## Island: a troll turned to stone by the sunrise, sheep in a hot pool, doors of
## the hidden folk in a mossy lava rock, a barbecue at the lava front, an old
## plane wreck on the black beach, the hot dog stand at the harbour.
## Realm: the frog king, a sword in a stone, a gingerbread house, a dragon egg.

var lm: Landmarks
var gen: WorldGen
var rng := RandomNumberGenerator.new()
var _t := 0.0
var _throat: Node3D
var _egg: Node3D
var _egg_light: OmniLight3D
var _duck: Node3D
var _duck_c := Vector3.ZERO


func _init(owner: Landmarks) -> void:
	lm = owner
	gen = owner.gen
	rng.seed = 8086


func build() -> void:
	match gen.map:
		"volcano":
			_troll()
			_hot_tub()
			_elf_doors()
			_lava_bbq()
			_plane()
			_hot_dog()
		"fantasy":
			_frog_king()
			_sword_stone()
			_gingerbread()
			_dragon_egg()


func update(dt: float, _player: Vector3) -> void:
	_t += dt
	if _throat:   # croaks every few seconds
		var ph := fposmod(_t, 4.5)
		var k := 1.0 + 0.9 * smoothstep(0.0, 0.25, ph) * (1.0 - smoothstep(0.45, 0.8, ph))
		_throat.scale = Vector3(k, k * 0.85, k)
	if _egg:   # every so often something inside pushes
		var ph := fposmod(_t, 7.0)
		var shake := sin(ph * 38.0) * 0.06 * (1.0 - smoothstep(0.0, 1.2, ph))
		_egg.rotation = Vector3(shake, 0.0, shake * 0.6)
		if _egg_light:
			_egg_light.light_energy = 1.6 + 1.4 * (1.0 - smoothstep(0.0, 1.5, ph)) + 0.3 * sin(_t * 2.0)
	if _duck:   # paddles round the pool
		var a := _t * 0.25
		_duck.position = _duck_c + Vector3(cos(a), 0.0, sin(a)) * 1.6 + Vector3.UP * 0.03 * sin(_t * 2.1)
		_duck.rotation.y = -a


# --- Helpers ---------------------------------------------------------------------

## A spot about `off` metres beside road `rd` near distance s (either side): flat,
## dry, clear of roads and buildings. [ground point, direction to the road] or [].
func _beside(rd: WorldGen.Road, s: float, off: float, max_slope := 0.2, seen_from_road := false) -> Array:
	for ds: float in [0.0, 30.0, -30.0, 60.0, -60.0, 100.0, -100.0, 150.0, -150.0, 220.0, -220.0]:
		var ss := fposmod(s + ds, rd.length) if rd.closed else clampf(s + ds, 20.0, rd.length - 20.0)
		var fr := lm._frame(rd, ss)
		for side: float in [1.0, -1.0]:
			var p := lm._ground((fr[0] as Vector3) + (fr[2] as Vector3) * side * off)
			if 1.0 - gen.normal_at(p.x, p.z).y > max_slope or p.y < WorldGen.WATER_LEVEL + 1.0:
				continue
			if gen.road_distance(p.x, p.z) < off * 0.6 or gen.near_site(p.x, p.z, 10.0) or gen.lake_distance(p.x, p.z) < 1.05 or gen.river_near(p.x, p.z, 3.0):
				continue
			if seen_from_road and not _in_sight((fr[0] as Vector3) + Vector3.UP * 1.7, p + Vector3.UP * 3.0):
				continue
			var to_road := Vector3((fr[0] as Vector3).x - p.x, 0.0, (fr[0] as Vector3).z - p.z).normalized()
			return [p, to_road, fr[0]]
	return []


## True when no terrain lies across the line from a to b.
func _in_sight(a: Vector3, b: Vector3) -> bool:
	for k in range(1, 16):
		var q := a.lerp(b, k / 16.0)
		if gen.height_at(q.x, q.z) > q.y - 0.3:
			return false
	return true


## Capsule from a to b.
func _limb(b: Landmarks.Batch, a: Vector3, c: Vector3, r: float, mat: Material, xf: Transform3D) -> void:
	var cap := CapsuleMesh.new()
	cap.radius = r
	cap.height = a.distance_to(c) + 2.0 * r
	cap.radial_segments = 12
	cap.rings = 4
	var up := (c - a).normalized()
	b.add(cap, xf * Transform3D(Basis(Quaternion(Vector3.UP, up)), (a + c) * 0.5), mat)


# --- Fire and ice ----------------------------------------------------------------

## Trolls turn to stone in the sunlight. This one sat down by the highland road to
## watch the sunset and did not notice the sun never sets here.
func _troll() -> void:
	var ri := gen.road_index("highland")
	if ri < 0:
		return
	var rd := gen.roads[ri]
	var spot := _beside(rd, rd.length * 0.45, 48.0, 0.35, true)
	if spot.is_empty():
		return
	var p: Vector3 = spot[0]
	var face: Vector3 = spot[1]
	lm.secret_pos["troll"] = p
	var xf := Transform3D(Landmarks._facing(face).scaled(Vector3.ONE * 1.7), p - Vector3.UP * 0.5)
	var stone := lm._mat(Color(0.52, 0.5, 0.46), 0.95)
	var stone2 := lm._mat(Color(0.43, 0.41, 0.38), 0.95)
	var lichen := lm._mat(Color(0.58, 0.62, 0.36), 1.0)
	var ochre := lm._mat(Color(0.78, 0.58, 0.22), 1.0)
	var dark := lm._mat(Color(0.04, 0.04, 0.04), 0.9)
	var b := Landmarks.Batch.new()
	var ball := func(r: float, at: Vector3, sc: Vector3, mat: Material) -> void:
		b.add(Landmarks._ball(r, -1.0, 14), xf * Transform3D(Basis.from_scale(sc), at), mat)
	# Sitting: a big lumpy belly, hunched shoulders, head pushed forward.
	ball.call(2.2, Vector3(0, 2.0, 0), Vector3(1.0, 1.05, 0.85), stone)
	ball.call(1.5, Vector3(0, 3.6, -0.3), Vector3(1.35, 0.8, 1.0), stone2)
	ball.call(1.05, Vector3(0, 4.6, 0.55), Vector3(1.0, 0.95, 0.95), stone)
	ball.call(0.42, Vector3(0, 4.45, 1.6), Vector3(0.85, 0.9, 1.7), stone2)    # the nose
	ball.call(0.5, Vector3(0, 5.05, 1.05), Vector3(1.6, 0.45, 0.7), stone2)    # brow
	for sd: float in [-1.0, 1.0]:
		ball.call(0.34, Vector3(sd * 1.05, 4.75, 0.45), Vector3(0.5, 1.0, 0.8), stone2)   # ears
		ball.call(0.08, Vector3(sd * 0.36, 4.82, 1.42), Vector3(1.6, 0.6, 1.0), dark)     # squinting eyes
		ball.call(0.95, Vector3(sd * 1.15, 1.25, 1.35), Vector3(1.0, 0.9, 1.2), stone)   # knees
		ball.call(0.75, Vector3(sd * 1.25, 0.35, 2.4), Vector3(0.9, 0.55, 1.4), stone2)  # feet
		ball.call(0.45, Vector3(sd * 0.7, 5.5, 0.45), Vector3(1.0, 0.6, 1.0), lichen)     # mossy tufts on the head
	ball.call(0.55, Vector3(0.0, 5.62, 0.35), Vector3(1.0, 0.5, 1.0), lichen)
	ball.call(0.9, Vector3(-1.0, 3.9, -0.6), Vector3(1.0, 0.4, 1.0), lichen)
	ball.call(0.7, Vector3(1.1, 2.4, 1.2), Vector3(1.0, 0.5, 1.0), ochre)
	b.add(Landmarks._box(Vector3(0.7, 0.08, 0.1)), xf * Transform3D(Basis(Vector3(0, 0, 1), 0.12), Vector3(0, 4.05, 1.3)), dark)   # mouth
	# Left hand on the knee; right hand up against the sun.
	_limb(b, Vector3(-1.6, 3.5, -0.2), Vector3(-1.5, 1.9, 1.3), 0.45, stone, xf)
	ball.call(0.5, Vector3(-1.45, 1.8, 1.6), Vector3(1.0, 0.7, 1.1), stone2)
	_limb(b, Vector3(1.6, 3.6, -0.1), Vector3(1.4, 4.6, 1.5), 0.42, stone, xf)
	_limb(b, Vector3(1.4, 4.6, 1.5), Vector3(0.35, 5.25, 1.5), 0.36, stone, xf)
	ball.call(0.45, Vector3(0.1, 5.3, 1.55), Vector3(1.4, 0.45, 1.0), stone2)
	b.build(lm, "Troll", 2500.0)
	for mi in b.built:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var road: Vector3 = spot[2]
	var cam := road.lerp(p, 0.3) + face.cross(Vector3.UP) * 6.0
	cam.y = gen.height_at(cam.x, cam.z) + 2.5
	lm._view("troll", cam, p + Vector3.UP * 5.0)


## A spa day: three sheep up to their necks in the hot pool nearest the ring road,
## one with a towel on its head, and a rubber duck doing its rounds.
func _hot_tub() -> void:
	var ring := gen.roads[0]
	var best: Dictionary = {}
	var bd := INF
	for q: Dictionary in gen.features.get("pools", []):
		var d := ring.curve.get_closest_point(q.pos).distance_to(q.pos)
		if d < bd:
			bd = d
			best = q
	if best.is_empty():
		return
	var c: Vector3 = best.pos
	var level: float = best.get("level", c.y + 0.6)
	var r: float = best.radius
	lm.secret_pos["hot_tub"] = Vector3(c.x, level, c.z)
	var towel := lm._mat(Color(0.95, 0.55, 0.65), 0.95)
	for k in 3:
		var a := k * TAU / 3.0 + 0.5
		var dist := minf(r * 0.5, 3.2)
		var at := Vector3(c.x, level, c.z) + Vector3(cos(a), 0.0, sin(a)) * dist
		while dist > 0.8 and gen.height_at(at.x, at.z) > level - 0.6:   # deep enough to sit in
			dist -= 0.4
			at = Vector3(c.x, level, c.z) + Vector3(cos(a), 0.0, sin(a)) * dist
		var holder := Node3D.new()
		holder.name = "SpaSheep%d" % k
		lm.add_child(holder)
		var sheep := Figure.make("sheep")
		holder.add_child(sheep)
		sheep.anim.play("Idle")
		sheep.anim.seek(k * 0.7, true)
		var tall := float(Figure.info("sheep").height)
		var face := Vector3(c.x - at.x, 0.0, c.z - at.z).normalized()
		holder.transform = Transform3D(Landmarks._facing(face), at - Vector3.UP * (tall * 0.46))
		if k == 0:   # towel turban
			var t := MeshInstance3D.new()
			t.mesh = Landmarks._cyl(0.17, 0.2, 0.16, 12)
			t.material_override = towel
			t.position = Vector3(0, tall * 0.97, 0.40)
			holder.add_child(t)
			var t2 := MeshInstance3D.new()
			t2.mesh = Landmarks._ball(0.12)
			t2.material_override = towel
			t2.position = t.position + Vector3(0, 0.12, -0.02)
			holder.add_child(t2)
	# The duck.
	_duck = Node3D.new()
	_duck.name = "RubberDuck"
	lm.add_child(_duck)
	_duck_c = Vector3(c.x, level, c.z)
	var yellow := lm._mat(Color(1.0, 0.82, 0.1), 0.35)
	lm._part(_duck, Landmarks._ball(0.16, 0.2), yellow, Vector3(0, 0.06, 0))
	lm._part(_duck, Landmarks._ball(0.1), yellow, Vector3(0, 0.2, 0.1))
	lm._part(_duck, Landmarks._box(Vector3(0.07, 0.03, 0.08)), lm._mat(Color(1.0, 0.45, 0.05), 0.4), Vector3(0, 0.19, 0.2))
	var out := ring.curve.get_closest_point(c) - c
	out.y = 0.0
	var cam := Vector3(c.x, level, c.z) + out.normalized() * (minf(r * 0.8, 7.0) + 3.0)
	cam.y = maxf(level + 2.0, gen.height_at(cam.x, cam.z) + 1.6)
	lm._view("hot_tub", cam, Vector3(c.x, level + 0.3, c.z))


## The hidden folk live in a mossy lava rock by the ring road: tiny doors, lit windows.
func _elf_doors() -> void:
	var ring := gen.roads[0]
	var spot: Array = []
	var s := 100.0
	while s < ring.length and spot.is_empty():
		var c := ring.sample(s)
		var t := ring.sample(s + 3.0) - ring.sample(s - 3.0)
		var right := Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)
		for side: float in [1.0, -1.0]:
			var p := lm._ground(c + right * side * 14.0)
			if gen.ground_at(p.x, p.z).r > 0.5 and gen.normal_at(p.x, p.z).y > 0.9 and gen.road_distance(p.x, p.z) > 10.0:
				spot = [p, -right * side, c]
				break
		s += 25.0
	if spot.is_empty():
		spot = _beside(ring, ring.length * 0.15, 14.0)
	if spot.is_empty():
		return
	var p: Vector3 = spot[0]
	var face: Vector3 = spot[1]
	lm.secret_pos["elf_doors"] = p
	var basis := Landmarks._facing(face)
	var side := face.cross(Vector3.UP)
	var moss := lm._mat(Color(0.46, 0.52, 0.3), 1.0)
	var rock := lm._mat(Color(0.33, 0.31, 0.29), 0.95)
	var white := lm._mat(Color(0.95, 0.94, 0.9), 0.6)
	var gold := lm._mat(Color(0.95, 0.75, 0.25), 0.3, 0.8)
	var window := lm._glow(Color(1.0, 0.72, 0.35), 1.1)
	var b := Landmarks.Batch.new()
	var doors := [[Vector3(0.0, 0.0, 0.0), 1.7, Color(0.78, 0.12, 0.1)], [side * 3.1 - face * 0.8, 1.3, Color(0.16, 0.32, 0.68)],
		[-side * 2.9 - face * 0.5, 1.15, Color(0.92, 0.72, 0.16)]]
	for d: Array in doors:
		var cp: Vector3 = p + (d[0] as Vector3)
		var r: float = d[1]
		var g := lm._ground(cp)
		var centre := g + Vector3.UP * r * 0.3
		b.add(Landmarks._ball(r, r * 1.6, 16), Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(1.0, 1.0, 0.85)), centre), rock)
		# Cushions of moss on top and down the back, the front left bare.
		for k in 5:
			var a := rng.randf() * TAU
			var off := Vector3(cos(a), 0.0, sin(a)) * r * rng.randf_range(0.1, 0.55) - face * r * 0.2
			b.add(Landmarks._ball(r * rng.randf_range(0.32, 0.5), r * 0.45, 12), Transform3D(Basis(), centre + off + Vector3.UP * r * 0.62), moss)
		# Door on the side facing the road, a window beside it, a tiny step.
		var front := g + face * r * 0.93 + Vector3.UP * 0.42
		b.add(Landmarks._box(Vector3(0.48, 0.78, 0.06)), Transform3D(basis, front), lm._mat(d[2], 0.6))
		b.add(Landmarks._box(Vector3(0.56, 0.06, 0.08)), Transform3D(basis, front + Vector3.UP * 0.42), white)
		b.add(Landmarks._ball(0.035), Transform3D(basis, front + side * 0.15 + face * 0.04), gold)
		b.add(Landmarks._box(Vector3(0.6, 0.08, 0.3)), Transform3D(basis, g + face * (r * 0.93 + 0.12) + Vector3.UP * 0.02), white)
		var wpos := g + face * r * 0.8 + side * 0.62 + Vector3.UP * 0.72
		b.add(Landmarks._box(Vector3(0.24, 0.24, 0.05)), Transform3D(basis, wpos), window)
		b.add(Landmarks._box(Vector3(0.3, 0.04, 0.07)), Transform3D(basis, wpos - Vector3.UP * 0.15), white)
	b.build(lm, "ElfDoors", 400.0)
	lm._view("elf_doors", p + face * 6.0 + side * 2.0 + Vector3.UP * 1.4, p + Vector3.UP * 0.6)


## Somebody set up a camping chair at the lava front: marshmallow on a long stick,
## cool box, sunshade. Barbecue, extra hot.
func _lava_bbq() -> void:
	var flows: Array = gen.features.get("lava", [])
	var best := Vector3.INF
	var best_dir := Vector3.ZERO
	var bd := INF
	for flow: PackedVector3Array in flows:
		var e := flow[flow.size() - 1]
		var back := flow[maxi(flow.size() - 6, 0)]
		var fwd := Vector3(e.x - back.x, 0.0, e.z - back.z).normalized()
		for rd in gen.roads:
			var q := rd.curve.get_closest_point(e)
			var d := Vector2(q.x - e.x, q.z - e.z).length()
			if d < bd:
				bd = d
				best = e
				best_dir = fwd
	if best == Vector3.INF:
		return
	var seat := lm._ground(best + best_dir * 14.0)
	var face := -best_dir   # looking at the lava
	lm.secret_pos["lava_bbq"] = seat
	var basis := Landmarks._facing(face)
	var xf := Transform3D(basis, seat)
	var canvas := lm._mat(Color(0.15, 0.4, 0.25), 0.9)
	var metal := lm._mat(Color(0.6, 0.6, 0.62), 0.4, 0.7)
	var blue := lm._mat(Color(0.12, 0.35, 0.75), 0.5)
	var white := lm._mat(Color(0.95, 0.95, 0.93), 0.6)
	var wood := lm._mat(Color(0.45, 0.32, 0.18), 0.9)
	var orange := lm._mat(Color(0.95, 0.45, 0.1), 0.8)
	var b := Landmarks.Batch.new()
	# Chair.
	b.add(Landmarks._box(Vector3(0.55, 0.05, 0.5)), xf * Transform3D(Basis(), Vector3(0, 0.45, 0)), canvas)
	b.add(Landmarks._box(Vector3(0.55, 0.6, 0.05)), xf * Transform3D(Basis(Vector3.RIGHT, -0.25), Vector3(0, 0.78, -0.27)), canvas)
	for sx: float in [-0.27, 0.27]:
		for sz: float in [-0.22, 0.22]:
			b.add(Landmarks._cyl(0.015, 0.015, 0.46), xf * Transform3D(Basis(Vector3.RIGHT, sz * 0.8), Vector3(sx, 0.22, sz)), metal)
		b.add(Landmarks._box(Vector3(0.05, 0.04, 0.45)), xf * Transform3D(Basis(), Vector3(sx, 0.64, 0)), metal)
	# Cool box with a white lid.
	b.add(Landmarks._box(Vector3(0.6, 0.38, 0.4)), xf * Transform3D(Basis(), Vector3(0.75, 0.19, 0.05)), blue)
	b.add(Landmarks._box(Vector3(0.62, 0.07, 0.42)), xf * Transform3D(Basis(), Vector3(0.75, 0.41, 0.05)), white)
	# The stick, propped on the armrest, out over the lava, with the marshmallow.
	var hand := Vector3(0.3, 0.68, 0.2)
	var tip := Vector3(0.1, 1.6, 4.3)
	var mid := (hand + tip) * 0.5
	var dir := (tip - hand).normalized()
	b.add(Landmarks._cyl(0.015, 0.02, hand.distance_to(tip)), xf * Transform3D(Basis(Quaternion(Vector3.UP, dir)), mid), wood)
	b.add(Landmarks._cyl(0.05, 0.05, 0.08, 10), xf * Transform3D(Basis(Quaternion(Vector3.UP, dir)), tip - dir * 0.06), white)
	# Sunshade (the sun never sets).
	b.add(Landmarks._cyl(0.02, 0.02, 2.1), xf * Transform3D(Basis(), Vector3(-0.55, 1.05, -0.2)), metal)
	b.add(Landmarks._cyl(0.02, 1.0, 0.35, 12), xf * Transform3D(Basis(), Vector3(-0.55, 2.0, -0.2)), orange)
	b.build(lm, "LavaBBQ", 500.0)
	lm._view("lava_bbq", seat - face * 5.0 + basis.x * 2.5 + Vector3.UP * 2.2, seat + face * 3.0 + Vector3.UP * 0.6)


## An old twin-engine plane that came down on the black sand long ago: the
## fuselage without wings or tail, bare aluminium, lying a little askew.
func _plane() -> void:
	var ci := gen.road_index("coast")
	if ci < 0:
		return
	var rd := gen.roads[ci]
	var spot := Vector3.INF
	var face := Vector3.FORWARD
	var s := 0.0
	while s < rd.length and spot == Vector3.INF:
		var fr := lm._frame(rd, s)
		var c: Vector3 = fr[0]
		s += 25.0
		if c.x < -760.0 or c.x > -300.0:
			continue
		# On the black sand, a little above the waves.
		for up: float in [34.0, 28.0, 42.0, 22.0, 50.0]:
			var p := lm._ground(Vector3(c.x, 0.0, VolcanoMap.coast_z(gen, c.x) - up))
			if p.y < 0.5 or p.y > 2.2 or 1.0 - gen.normal_at(p.x, p.z).y > 0.06:
				continue
			var rdist := gen.roads[ci].curve.get_closest_point(p).distance_to(p)
			if rdist < 40.0 or rdist > 160.0 or gen.near_site(p.x, p.z, 20.0) or gen.lake_distance(p.x, p.z) < 1.1 or gen.river_near(p.x, p.z, 12.0):
				continue
			if not _in_sight(c + Vector3.UP * 1.7, p + Vector3.UP * 2.0):
				continue
			spot = p
			face = Vector3(0.6, 0.0, -0.8).normalized()   # nose up the beach, a bit askew
			break
	if spot == Vector3.INF:
		return
	lm.secret_pos["plane"] = spot
	var basis := Landmarks._facing(face) * Basis(Vector3.BACK, 0.09) * Basis(Vector3.RIGHT, -0.03)
	var xf := Transform3D(basis, spot + Vector3.UP * 0.95)
	var alu: Array[Material] = [lm._mat(Color(0.6, 0.61, 0.6), 0.55, 0.55), lm._mat(Color(0.52, 0.53, 0.52), 0.6, 0.5),
		lm._mat(Color(0.66, 0.66, 0.64), 0.5, 0.6)]
	var dark := lm._mat(Color(0.04, 0.04, 0.045), 0.7)
	var glass := lm._mat(Color(0.05, 0.06, 0.07), 0.2)
	var b := Landmarks.Batch.new()
	var along := Basis(Vector3.RIGHT, PI * 0.5)   # cylinders along local z
	var r := 1.25
	# Fuselage in panels of slightly different weathering; tapering towards the break.
	var z := -6.5
	var k := 0
	while z < 6.0:
		var r1 := r if z < 3.0 else r * (1.0 - (z - 3.0) * 0.05)
		var r0 := r if z < 3.0 else r * (1.0 - (z - 3.0 + 1.5) * 0.05)
		b.add(Landmarks._cyl(r1, r0, 1.52, 18), xf * Transform3D(along, Vector3(0.0, 0.0, -z - 0.75)), alu[k % 3])
		z += 1.5
		k += 1
	# Nose (forward is -z here: _facing puts +z towards `face`, so flip).
	var nose := SphereMesh.new()
	nose.radius = r
	nose.height = r * 2.0
	nose.radial_segments = 18
	nose.rings = 8
	b.add(nose, xf * Transform3D(Basis.from_scale(Vector3(1.0, 1.0, 1.7)), Vector3(0.0, 0.0, 6.5)), alu[0])
	for sx: float in [-0.45, 0.45]:
		b.add(Landmarks._box(Vector3(0.55, 0.32, 0.04)), xf * Transform3D(Basis(Vector3.UP, sx * 1.2) * Basis(Vector3.RIGHT, -0.55), Vector3(sx, 0.75, 7.55)), glass)
	# Cabin windows along both sides.
	for side: float in [-1.0, 1.0]:
		for w in 6:
			b.add(Landmarks._box(Vector3(0.04, 0.34, 0.42)), xf * Transform3D(Basis(), Vector3(side * r * 0.985, 0.35, 3.2 - w * 1.15)), glass)
		# The door, ajar on one side.
	b.add(Landmarks._box(Vector3(0.05, 1.6, 0.85)), xf * Transform3D(Basis(Vector3.UP, 0.5), Vector3(-r - 0.25, -0.1, -4.2)), alu[1])
	b.add(Landmarks._box(Vector3(0.02, 1.5, 0.75)), xf * Transform3D(Basis(), Vector3(-r * 0.99, -0.1, -4.6)), dark)
	# Open end where the tail broke off: dark inside, ragged skin.
	b.add(Landmarks._cyl(r * 0.92, r * 0.92, 0.04, 18), xf * Transform3D(along, Vector3(0.0, 0.0, -6.53)), dark)
	for a in 9:
		var ang := a * TAU / 9.0 + 0.3
		var pos := Vector3(cos(ang) * r, sin(ang) * r, -6.6 - rng.randf() * 0.35)
		b.add(Landmarks._box(Vector3(0.5, 0.04, rng.randf_range(0.3, 0.8))), xf * Transform3D(Basis(Vector3.BACK, ang + PI * 0.5) * Basis(Vector3.RIGHT, rng.randf_range(-0.4, 0.4)), pos), alu[a % 3])
	# Stubs of the wings, torn off a metre or two out.
	for side: float in [-1.0, 1.0]:
		var root := Vector3(side * (r + 1.0), -0.75, 1.0)
		b.add(Landmarks._box(Vector3(2.2, 0.32, 3.0)), xf * Transform3D(Basis(Vector3.BACK, side * 0.08), root), alu[2])
		b.add(Landmarks._box(Vector3(0.05, 0.3, 2.6)), xf * Transform3D(Basis(), root + Vector3(side * 1.12, 0.0, 0.0)), dark)
	# A dented engine cowling half buried a few metres away.
	var cowl := xf * Transform3D(Basis(Vector3.UP, 1.1) * along * Basis(Vector3.FORWARD, 0.3), Vector3(5.5, -0.9, 5.0))
	b.add(Landmarks._cyl(0.75, 0.6, 1.8, 14), cowl, alu[1])
	b.build(lm, "PlaneWreck", 2500.0)
	lm._view("plane", spot - face * 22.0 + basis.x * 14.0 + Vector3.UP * 3.0, spot + Vector3.UP * 1.0)


## The hot dog stand on the harbour front: red with a white hatch and awning, a
## big hot dog on the roof and a gull hoping for leftovers.
func _hot_dog() -> void:
	var town: Dictionary = gen.features.get("town", {})
	var hb: Dictionary = town.get("harbour", {})
	var ri := gen.road_index("harbour")
	if hb.is_empty() or ri < 0:
		return
	var quay: PackedVector3Array = hb.quay
	if quay.size() < 6:
		return
	var q := quay[3]
	var rp := gen.roads[ri].curve.get_closest_point(Vector3(q.x, 0.0, q.z - 15.0))
	var to_road := Vector3(rp.x - q.x, 0.0, rp.z - q.z).normalized()
	var spot := Vector3(rp.x, 0.0, rp.z) - to_road * 9.6
	spot.y = maxf(gen.height_at(spot.x, spot.z), q.y + 0.18)
	lm.secret_pos["hot_dog"] = spot
	var basis := Landmarks._facing(to_road)
	var xf := Transform3D(basis, spot)
	var red := lm._mat(Color(0.75, 0.1, 0.08), 0.6)
	var white := lm._mat(Color(0.95, 0.95, 0.93), 0.6)
	var dark := lm._mat(Color(0.08, 0.07, 0.06), 0.6)
	var bun := lm._mat(Color(0.86, 0.62, 0.32), 0.8)
	var sausage := lm._mat(Color(0.62, 0.22, 0.12), 0.5)
	var mustard := lm._mat(Color(0.95, 0.75, 0.1), 0.5)
	var steel := lm._mat(Color(0.7, 0.7, 0.72), 0.35, 0.7)
	var grey := lm._mat(Color(0.55, 0.57, 0.6), 0.8)
	var b := Landmarks.Batch.new()
	b.add(Landmarks._box(Vector3(3.4, 2.5, 2.4)), xf * Transform3D(Basis(), Vector3(0.0, 1.25, 0.0)), red)
	b.add(Landmarks._box(Vector3(3.4, 0.14, 2.42)), xf * Transform3D(Basis(), Vector3(0.0, 0.9, 0.0)), white)   # stripe
	b.add(Landmarks._box(Vector3(3.8, 0.18, 2.8)), xf * Transform3D(Basis(), Vector3(0.0, 2.58, 0.0)), white)   # roof
	b.add(Landmarks._box(Vector3(2.0, 0.95, 0.04)), xf * Transform3D(Basis(), Vector3(0.0, 1.55, 1.21)), dark)   # hatch
	b.add(Landmarks._box(Vector3(2.2, 0.06, 0.4)), xf * Transform3D(Basis(), Vector3(0.0, 1.06, 1.38)), steel)   # counter
	b.add(Landmarks._box(Vector3(2.4, 0.05, 0.9)), xf * Transform3D(Basis(Vector3.RIGHT, 0.35), Vector3(0.0, 2.2, 1.6)), white)   # awning
	for k in 6:
		b.add(Landmarks._box(Vector3(0.4, 0.12, 0.02)), xf * Transform3D(Basis(), Vector3(-1.0 + k * 0.4, 2.0, 2.02)), red if k % 2 == 0 else white)
	# The hot dog on the roof, about two metres long.
	var along := Basis(Vector3.FORWARD, PI * 0.5)   # capsules along local x
	for sz: float in [-0.2, 0.2]:
		var cap := CapsuleMesh.new()
		cap.radius = 0.3
		cap.height = 2.0
		b.add(cap, xf * Transform3D(along, Vector3(0.0, 2.98, sz)), bun)
	var sau := CapsuleMesh.new()
	sau.radius = 0.24
	sau.height = 2.5
	b.add(sau, xf * Transform3D(along, Vector3(0.0, 3.18, 0.0)), sausage)
	for k in 7:
		b.add(Landmarks._box(Vector3(0.28, 0.05, 0.07)), xf * Transform3D(Basis(Vector3.UP, 0.7 if k % 2 == 0 else -0.7), Vector3(-0.75 + k * 0.25, 3.43, 0.0)), mustard)
	# Standing tables.
	for tx: float in [-2.6, 2.8]:
		var tp := Vector3(tx, 0.0, 2.6)
		b.add(Landmarks._cyl(0.05, 0.05, 1.05), xf * Transform3D(Basis(), tp + Vector3.UP * 0.52), steel)
		b.add(Landmarks._cyl(0.35, 0.35, 0.04, 14), xf * Transform3D(Basis(), tp + Vector3.UP * 1.06), steel)
	# The gull on the roof edge, eyeing the sausage.
	var gull := xf * Transform3D(Basis(Vector3.UP, 2.4), Vector3(1.45, 2.67, -0.6))
	var body := CapsuleMesh.new()
	body.radius = 0.09
	body.height = 0.42
	b.add(body, gull * Transform3D(Basis(Vector3.RIGHT, PI * 0.5 - 0.35), Vector3(0.0, 0.16, 0.0)), white)
	b.add(Landmarks._ball(0.075), gull * Transform3D(Basis(), Vector3(0.0, 0.3, 0.17)), white)
	b.add(Landmarks._box(Vector3(0.03, 0.03, 0.09)), gull * Transform3D(Basis(), Vector3(0.0, 0.29, 0.27)), mustard)
	for sx: float in [-1.0, 1.0]:
		b.add(Landmarks._box(Vector3(0.03, 0.1, 0.36)), gull * Transform3D(Basis(Vector3.RIGHT, -0.35), Vector3(sx * 0.09, 0.19, -0.04)), grey)
		b.add(Landmarks._cyl(0.01, 0.01, 0.12, 4), gull * Transform3D(Basis(), Vector3(sx * 0.04, 0.03, 0.0)), mustard)
	b.build(lm, "HotDogStand", 900.0)
	lm._view("hot_dog", spot + to_road * 11.0 + basis.x * 5.0 + Vector3.UP * 2.0, spot + Vector3.UP * 1.8)


# --- Enchanted realm ------------------------------------------------------------------

## A big frog with a golden crown on a rock at the lake shore, croaking at riders.
func _frog_king() -> void:
	var best := Vector3.INF
	var bd := INF
	for k in 72:
		var a := TAU * k / 72.0
		var p := Vector3(gen.lake_cx + cos(a) * gen.lake_rx * 0.99, 0.0, gen.lake_cz + sin(a) * gen.lake_rz * 0.99)
		var d := INF   # (road_distance is INF outside the carved corridors)
		for rd in gen.roads:
			d = minf(d, rd.curve.get_closest_point(p).distance_to(p))
		if d > 16.0 and d < bd:
			bd = d
			best = p
	if best == Vector3.INF:
		return
	var rd := gen.roads[0].curve.get_closest_point(best)
	var face := Vector3(rd.x - best.x, 0.0, rd.z - best.z).normalized()
	var rock_c := Vector3(best.x, WorldGen.WATER_LEVEL, best.z)
	lm.secret_pos["frog_king"] = rock_c
	var b := Landmarks.Batch.new()
	b.add(Landmarks._ball(2.0, 1.6, 14), Transform3D(Basis.from_scale(Vector3(1.0, 1.0, 0.8)), rock_c + Vector3.UP * 0.2), lm._mat(Color(0.48, 0.47, 0.5), 0.9))
	b.build(lm, "FrogRock", 600.0)
	var frog := Node3D.new()
	frog.name = "FrogKing"
	lm.add_child(frog)
	frog.transform = Transform3D(Landmarks._facing(face).scaled(Vector3.ONE * 1.5), rock_c + Vector3.UP * 0.95)
	var green := lm._mat(Color(0.28, 0.58, 0.18), 0.5)
	var belly := lm._mat(Color(0.88, 0.86, 0.5), 0.6)
	var white := lm._mat(Color(0.97, 0.97, 0.95), 0.3)
	var black := lm._mat(Color(0.02, 0.02, 0.02), 0.2)
	var gold := lm._mat(Color(1.0, 0.78, 0.2), 0.25, 0.9)
	var ruby := lm._mat(Color(0.85, 0.05, 0.12), 0.15, 0.3)
	lm._part(frog, Landmarks._ball(0.6, 0.85), green, Vector3(0, 0.38, -0.05), Basis.from_scale(Vector3(1.15, 1.0, 1.25)))
	lm._part(frog, Landmarks._ball(0.42, 0.55), green, Vector3(0, 0.72, 0.35), Basis.from_scale(Vector3(1.35, 1.0, 1.0)))
	lm._part(frog, Landmarks._ball(0.36, 0.5), belly, Vector3(0, 0.3, 0.3))
	for sd: float in [-1.0, 1.0]:
		lm._part(frog, Landmarks._ball(0.14), white, Vector3(sd * 0.27, 0.95, 0.42))
		lm._part(frog, Landmarks._ball(0.075), black, Vector3(sd * 0.29, 0.97, 0.54))
		lm._part(frog, Landmarks._ball(0.3, 0.3), green, Vector3(sd * 0.55, 0.12, -0.25), Basis.from_scale(Vector3(0.9, 1.0, 1.6)))   # thighs
		lm._part(frog, Landmarks._ball(0.13, 0.12), green, Vector3(sd * 0.4, 0.06, 0.55), Basis.from_scale(Vector3(1.0, 1.0, 1.5)))  # hands
	lm._part(frog, Landmarks._box(Vector3(0.56, 0.025, 0.05)), black, Vector3(0, 0.62, 0.72))   # grin
	_throat = Node3D.new()
	frog.add_child(_throat)
	_throat.position = Vector3(0, 0.52, 0.55)
	lm._part(_throat, Landmarks._ball(0.2), belly, Vector3.ZERO)
	# The crown, a little askew.
	var crown := Node3D.new()
	frog.add_child(crown)
	crown.transform = Transform3D(Basis(Vector3(0, 0, 1), 0.18), Vector3(0.05, 1.08, 0.3))
	lm._part(crown, Landmarks._cyl(0.2, 0.18, 0.12, 14), gold, Vector3(0, 0.06, 0))
	for k in 5:
		var a := TAU * k / 5.0
		lm._part(crown, Landmarks._cyl(0.0, 0.05, 0.14, 6), gold, Vector3(cos(a) * 0.17, 0.19, sin(a) * 0.17))
	lm._part(crown, Landmarks._ball(0.04), ruby, Vector3(0, 0.08, 0.19))
	lm._view("frog_king", rock_c + face * 10.0 + face.cross(Vector3.UP) * 3.0 + Vector3.UP * 2.4, rock_c + Vector3.UP * 1.6)


## A sword in a stone in the glade. Still stuck. A shaft of light, of course.
func _sword_stone() -> void:
	var ri := gen.road_index("glade")
	if ri < 0:
		ri = 0
	var rd := gen.roads[ri]
	var spot := _beside(rd, rd.length * 0.5, 11.0)
	if spot.is_empty():
		return
	var p: Vector3 = spot[0]
	var face: Vector3 = spot[1]
	lm.secret_pos["sword_stone"] = p
	var basis := Landmarks._facing(face)
	var b := Landmarks.Batch.new()
	var stone := lm._mat(Color(0.56, 0.55, 0.58), 0.9)
	var moss := lm._mat(Color(0.32, 0.5, 0.22), 1.0)
	b.add(Landmarks._ball(1.1, 1.5, 14), Transform3D(basis * Basis.from_scale(Vector3(1.35, 1.0, 1.0)), p + Vector3.UP * 0.45), stone)
	b.add(Landmarks._ball(1.12, 0.7, 14), Transform3D(basis * Basis.from_scale(Vector3(1.37, 1.0, 1.02)), p + Vector3.UP * 0.25), moss)
	var steel := lm._mat(Color(0.86, 0.87, 0.9), 0.15, 0.95)
	var gold := lm._mat(Color(1.0, 0.78, 0.25), 0.25, 0.9)
	var leather := lm._mat(Color(0.3, 0.16, 0.08), 0.8)
	var tilt := basis * Basis(Vector3.RIGHT, 0.1) * Basis(Vector3(0, 0, 1), -0.06)
	var top := p + Vector3.UP * 1.18
	b.add(Landmarks._box(Vector3(0.09, 1.2, 0.02)), Transform3D(tilt, top + tilt.y * 0.35), steel)
	b.add(Landmarks._box(Vector3(0.52, 0.06, 0.07)), Transform3D(tilt, top + tilt.y * 0.98), gold)
	b.add(Landmarks._cyl(0.03, 0.03, 0.3), Transform3D(tilt, top + tilt.y * 1.16), leather)
	b.add(Landmarks._ball(0.055), Transform3D(tilt, top + tilt.y * 1.34), gold)
	b.build(lm, "SwordStone", 450.0)
	# The shaft of light from above.
	var beam := MeshInstance3D.new()
	beam.mesh = Landmarks._cyl(0.7, 1.3, 16.0, 16)
	var m := StandardMaterial3D.new()
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var fade := Gradient.new()
	fade.set_color(0, Color(1, 1, 1, 0.0))
	fade.set_color(1, Color(1, 1, 1, 0.0))
	fade.add_point(0.35, Color(1, 1, 1, 1.0))
	fade.add_point(0.85, Color(1, 1, 1, 0.6))
	var ft := GradientTexture2D.new()
	ft.gradient = fade
	ft.fill_from = Vector2(0.0, 0.0)
	ft.fill_to = Vector2(0.0, 1.0)
	ft.width = 4
	ft.height = 64
	m.albedo_texture = ft
	m.albedo_color = Color(1.0, 0.93, 0.72, 0.07)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	beam.material_override = m
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.visibility_range_end = 450.0
	beam.position = p + Vector3.UP * 8.0
	lm.add_child(beam)
	var road: Vector3 = spot[2]
	lm._view("sword_stone", road - face * 2.0 + face.cross(Vector3.UP) * 5.0 + Vector3.UP * 1.7, p + Vector3.UP * 1.3)


## A gingerbread cottage at the edge of a wood: iced eaves, gumdrops, lollipops.
func _gingerbread() -> void:
	var ri := gen.road_index("star")
	if ri < 0:
		ri = 0
	var rd := gen.roads[ri]
	var spot: Array = []
	for frac: float in [0.2, 0.35, 0.5, 0.65, 0.12]:
		var sp := _beside(rd, rd.length * frac, 24.0, 0.15)
		if not sp.is_empty() and gen.tree_density((sp[0] as Vector3).x, (sp[0] as Vector3).z) > 0.15:
			spot = sp
			break
	if spot.is_empty():
		spot = _beside(rd, rd.length * 0.3, 24.0, 0.15)
	if spot.is_empty():
		return
	var p: Vector3 = spot[0]
	var face: Vector3 = spot[1]
	lm.secret_pos["gingerbread"] = p
	var basis := Landmarks._facing(face)
	var xf := Transform3D(basis, p)
	var ginger := lm._mat(Color(0.62, 0.36, 0.15), 0.85)
	var dark := lm._mat(Color(0.42, 0.22, 0.09), 0.85)
	var icing := lm._mat(Color(0.98, 0.97, 0.95), 0.5)
	var candy := [lm._mat(Color(0.9, 0.12, 0.2), 0.3), lm._mat(Color(0.2, 0.75, 0.3), 0.3), lm._mat(Color(0.98, 0.85, 0.15), 0.3),
		lm._mat(Color(0.95, 0.5, 0.8), 0.3), lm._mat(Color(0.25, 0.55, 0.95), 0.3)]
	var b := Landmarks.Batch.new()
	b.add(Landmarks._box(Vector3(4.2, 2.5, 3.4)), xf * Transform3D(Basis(), Vector3(0, 1.2, 0)), ginger)
	# Roof: two slabs, iced along the eaves and the ridge.
	for sd: float in [-1.0, 1.0]:
		var rb := Basis(Vector3(0, 0, 1), sd * 0.62)
		b.add(Landmarks._box(Vector3(2.75, 0.22, 4.0)), xf * Transform3D(rb, Vector3(sd * 1.1, 3.25, 0)), dark)
		b.add(Landmarks._box(Vector3(0.18, 0.2, 4.1)), xf * Transform3D(rb, Vector3(sd * 2.15, 2.55, 0)), icing)
		for k in 6:
			b.add(Landmarks._ball(0.16), xf * Transform3D(Basis(), Vector3(sd * (0.5 + 0.28 * (k % 3)), 3.7 - 0.3 * (k % 3), -1.4 + 0.56 * k)), candy[k % candy.size()])
	b.add(Landmarks._box(Vector3(0.25, 0.25, 4.1)), xf * Transform3D(Basis(), Vector3(0, 3.98, 0)), icing)
	b.add(Landmarks._box(Vector3(0.55, 1.0, 0.55)), xf * Transform3D(Basis(), Vector3(1.0, 4.0, -0.8)), ginger)   # chimney
	b.add(Landmarks._box(Vector3(0.65, 0.16, 0.65)), xf * Transform3D(Basis(), Vector3(1.0, 4.55, -0.8)), icing)
	# Door and windows on the road side, iced frames.
	b.add(Landmarks._box(Vector3(0.9, 1.6, 0.1)), xf * Transform3D(Basis(), Vector3(0, 0.8, 1.72)), dark)
	b.add(Landmarks._box(Vector3(1.05, 0.12, 0.14)), xf * Transform3D(Basis(), Vector3(0, 1.66, 1.74)), icing)
	b.add(Landmarks._ball(0.09), xf * Transform3D(Basis(), Vector3(0.3, 0.8, 1.8)), candy[0])
	var glow := lm._glow(Color(1.0, 0.7, 0.35), 1.8)
	for sx: float in [-1.4, 1.4]:
		b.add(Landmarks._box(Vector3(0.7, 0.6, 0.08)), xf * Transform3D(Basis(), Vector3(sx, 1.45, 1.71)), glow)
		b.add(Landmarks._box(Vector3(0.84, 0.1, 0.12)), xf * Transform3D(Basis(), Vector3(sx, 1.8, 1.74)), icing)
		b.add(Landmarks._box(Vector3(0.84, 0.1, 0.12)), xf * Transform3D(Basis(), Vector3(sx, 1.1, 1.74)), icing)
	# Lollipops along the path, gumdrops in the grass.
	for k in 4:
		var at := Vector3(-1.2 + (k % 2) * 2.4, 0.0, 3.0 + 1.6 * (k / 2))
		b.add(Landmarks._cyl(0.03, 0.03, 1.1), xf * Transform3D(Basis(), at + Vector3.UP * 0.55), icing)
		b.add(Landmarks._cyl(0.32, 0.32, 0.07, 16), xf * Transform3D(Basis(Vector3.RIGHT, PI / 2.0), at + Vector3.UP * 1.25), candy[k % candy.size()])
		b.add(Landmarks._cyl(0.18, 0.18, 0.08, 16), xf * Transform3D(Basis(Vector3.RIGHT, PI / 2.0), at + Vector3.UP * 1.25), icing)
	for k in 9:
		var a := rng.randf() * TAU
		var at := Vector3(cos(a), 0.0, sin(a)) * rng.randf_range(2.6, 4.0)
		b.add(Landmarks._ball(0.2, 0.3), xf * Transform3D(Basis(), at + Vector3.UP * 0.1), candy[k % candy.size()])
	b.build(lm, "Gingerbread", 600.0)
	var road: Vector3 = spot[2]
	lm._view("gingerbread", road + face.cross(Vector3.UP) * 6.0 + Vector3.UP * 2.0, p + Vector3.UP * 1.6)


## A dragon's egg in a nest of branches on a ledge above the castle road. Cracked,
## glowing from inside, and now and then it wobbles.
func _dragon_egg() -> void:
	var ri := gen.road_index("castle")
	if ri < 0:
		return
	var rd := gen.roads[ri]
	var spot := _beside(rd, rd.length * 0.55, 20.0, 0.45)
	if spot.is_empty():
		return
	var p: Vector3 = spot[0]
	var face: Vector3 = spot[1]
	lm.secret_pos["dragon_egg"] = p
	var wood := lm._mat(Color(0.36, 0.25, 0.14), 0.95)
	var b := Landmarks.Batch.new()
	for ring in 2:
		for k in 14:
			var a := TAU * (k + ring * 0.5) / 14.0
			var at := p + Vector3(cos(a), 0.0, sin(a)) * (1.35 - ring * 0.2) + Vector3.UP * (0.2 + ring * 0.25)
			var tan := Vector3(-sin(a), rng.randf_range(-0.15, 0.15), cos(a)).normalized()
			b.add(Landmarks._cyl(0.07, 0.09, 1.3), Transform3D(Basis(Quaternion(Vector3.UP, tan)), at), wood)
	b.build(lm, "Nest", 900.0)
	_egg = Node3D.new()
	_egg.name = "DragonEgg"
	lm.add_child(_egg)
	_egg.position = p + Vector3.UP * 0.35
	var shell := lm._mat(Color(0.18, 0.38, 0.34), 0.35, 0.2)
	var spots := lm._mat(Color(0.45, 0.7, 0.55), 0.4)
	var glow := lm._glow(Color(1.0, 0.5, 0.15), 4.0)
	lm._part(_egg, Landmarks._ball(0.95, 2.5, 20), shell, Vector3.UP * 1.2)
	for k in 14:
		var a := rng.randf() * TAU
		var y := rng.randf_range(0.5, 2.0)
		var rr := 0.95 * sqrt(maxf(0.0, 1.0 - pow((y - 1.2) / 1.25, 2.0)))
		lm._part(_egg, Landmarks._ball(rng.randf_range(0.07, 0.14), 0.04), spots, Vector3(cos(a) * rr, y, sin(a) * rr), Basis(Quaternion(Vector3.UP, Vector3(cos(a), 0.0, sin(a)))))
	# Zig-zag crack on the road side.
	var pts := [Vector3(-0.1, 1.95, 0.0), Vector3(0.15, 1.7, 0.0), Vector3(-0.12, 1.45, 0.0), Vector3(0.18, 1.2, 0.0), Vector3(0.0, 0.95, 0.0)]
	for k in pts.size() - 1:
		var a2: Vector3 = pts[k]
		var c2: Vector3 = pts[k + 1]
		var mid := (a2 + c2) * 0.5
		var rr := 0.95 * sqrt(maxf(0.0, 1.0 - pow((mid.y - 1.2) / 1.25, 2.0)))
		var out := Landmarks._facing(face)
		var pos := out * Vector3(mid.x, mid.y, rr * 0.98)
		lm._part(_egg, Landmarks._box(Vector3(0.045, a2.distance_to(c2) + 0.03, 0.03)), glow, pos, out * Basis(Vector3(0, 0, 1), atan2(c2.x - a2.x, a2.y - c2.y)))
	_egg_light = OmniLight3D.new()
	_egg_light.light_color = Color(1.0, 0.55, 0.2)
	_egg_light.omni_range = 7.0
	_egg_light.shadow_enabled = false
	_egg_light.position = Vector3.UP * 1.3 + face * 1.3
	_egg.add_child(_egg_light)
	var road: Vector3 = spot[2]
	lm._view("dragon_egg", road - face * 3.0 + face.cross(Vector3.UP) * 6.0 + Vector3.UP * 3.0, p + Vector3.UP * 1.3)
