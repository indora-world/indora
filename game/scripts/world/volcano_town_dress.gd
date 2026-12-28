# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name VolcanoTownDress
extends Node3D
## The fishing town under the fissure (see VolcanoTown), built in code: houses
## and streets, the harbour with breakwaters, lights, trawlers and fish-drying
## racks, the earthen lava walls, the erupting cones with lava fountains and a
## gas plume, the lava river steaming into the sea, the power plant with its
## wells and pipelines, the spa lagoon, the cracks through the town (barriers,
## steel plates on the road) and the old road running into the lava.

const HOUSE := preload("res://shaders/house.gdshader")
const ACTOR := preload("res://shaders/actor.gdshader")
const ROAD := preload("res://shaders/road.gdshader")
const LAVA := preload("res://shaders/lava.gdshader")
const TEX := "res://assets/textures/"
const LAVA_LIGHT := Color(1.0, 0.42, 0.12)

var gen: WorldGen
var builder: WorldBuilder
var dress: VolcanoDress
var t: Dictionary
var views := {}
var rng := RandomNumberGenerator.new()
var _mats := {}
var _t := 0.0
var _boats: Array = []          # [node, base transform, phase]
var _lights: Array[OmniLight3D] = []
var _house_mat: ShaderMaterial
var _vc: ShaderMaterial         # vertex colours


func setup(world: WorldGen, b: WorldBuilder, d: VolcanoDress) -> void:
	gen = world
	builder = b
	dress = d
	t = gen.features.get("town", {})
	if t.is_empty():
		return
	rng.seed = 5150
	_house_mat = ShaderMaterial.new()
	_house_mat.shader = HOUSE
	_vc = _mat(Color.WHITE, 0.6).duplicate()
	_vc.set_shader_parameter("use_instance_color", true)
	_houses()
	_streets()
	_lamps()
	_walls()
	_fissure()
	_sea_entry()
	_lava_steam()
	_harbour()
	_trawlers()
	_fish_racks()
	_plant()
	_pipes()
	_spa()
	_cracks()
	_old_road()
	_sounds()
	var c := Vector3(VolcanoTown.TOWN.x + 60.0, 0.0, VolcanoTown.TOWN.y - 60.0)
	views["town_top"] = [c + Vector3(0.0, 520.0, 260.0), c]


func _process(delta: float) -> void:
	_t += delta
	for bt: Array in _boats:
		var node := bt[0] as Node3D
		var base: Transform3D = bt[1]
		var ph: float = bt[2]
		var roll := 0.02 * sin(_t * 0.7 + ph)
		var pitch := 0.012 * sin(_t * 0.53 + ph * 2.0)
		node.transform = Transform3D(base.basis * Basis.from_euler(Vector3(pitch, 0.0, roll)), base.origin + Vector3.UP * 0.12 * sin(_t * 0.6 + ph))
	for k in _lights.size():
		_lights[k].light_energy = 7.0 * (0.8 + 0.2 * sin(_t * 9.0 + k) * sin(_t * 3.7 + k * 2.0))


# --- Helpers -----------------------------------------------------------------------------

func _mat(col: Color, rough := 0.8, metal := 0.0) -> ShaderMaterial:
	var key := "%s/%.2f/%.2f" % [col.to_html(), rough, metal]
	if not _mats.has(key):
		var m := ShaderMaterial.new()
		m.shader = ACTOR
		m.set_shader_parameter("albedo", Color(col.r, col.g, col.b))
		m.set_shader_parameter("roughness", rough)
		m.set_shader_parameter("metallic", metal)
		_mats[key] = m
	return _mats[key]


func _glow(col: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col * 0.3
	m.emission_enabled = true
	m.emission = col
	m.emission_energy_multiplier = energy
	return m


static func _box(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


static func _cyl(r_top: float, r_bot: float, h: float, seg := 10) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = r_top
	c.bottom_radius = r_bot
	c.height = h
	c.radial_segments = seg
	c.rings = 1
	return c


## Triangle a, b, c facing `n` (Godot draws clockwise-from-the-front faces).
static func _tri(st: SurfaceTool, v: Array, n: Vector3) -> void:
	var order := [0, 1, 2] if ((v[1][0] as Vector3) - (v[0][0] as Vector3)).cross((v[2][0] as Vector3) - (v[0][0] as Vector3)).dot(n) < 0.0 else [0, 2, 1]
	for i: int in order:
		st.set_normal(n)
		st.set_color(v[i][3])
		st.set_uv(v[i][1])
		st.set_uv2(v[i][2])
		st.add_vertex(v[i][0])


## Quad of corners (local) through xf facing n (local), uv per corner.
static func _quad(st: SurfaceTool, xf: Transform3D, p: Array, n: Vector3, uv: Array, col: Color, uv2: Vector2) -> void:
	var nw := (xf.basis * n).normalized()
	var w: Array = []
	for k in 4:
		w.append([xf * (p[k] as Vector3), uv[k], uv2, col])
	_tri(st, [w[0], w[1], w[2]], nw)
	_tri(st, [w[0], w[2], w[3]], nw)


func _ground(p: Vector3) -> Vector3:
	return Vector3(p.x, gen.height_at(p.x, p.z), p.z)


func _road_mat(width: float, paint := true) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = ROAD
	m.set_shader_parameter("noise_tex", builder.noise_tex)
	m.set_shader_parameter("width_m", width)
	m.set_shader_parameter("asphalt_col", load(TEX + "asphalt/Color.jpg"))
	m.set_shader_parameter("asphalt_nrm", load(TEX + "asphalt/NormalGL.jpg"))
	m.set_shader_parameter("asphalt_rough", load(TEX + "asphalt/Roughness.jpg"))
	m.set_shader_parameter("gravel_col", load(TEX + "gravel/Color.jpg"))
	m.set_shader_parameter("gravel_nrm", load(TEX + "gravel/NormalGL.jpg"))
	if not paint:
		m.set_shader_parameter("paint", Color(0.3, 0.3, 0.3))
	return m


## A road-like ribbon along pts (y: surface), `half` metres to each side,
## with skirts; UV as the road shader expects (x across 0..1, y metres along).
func _ribbon(pts: PackedVector3Array, half: float, mat: Material, node_name: String) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cols := [-half - 1.2, -half, -half * 0.5, 0.0, half * 0.5, half, half + 1.2]
	var drops := [-0.45, 0.0, 0.03, 0.05, 0.03, 0.0, -0.45]
	var along := 0.0
	var n := pts.size()
	var row := cols.size()
	for k in n:
		var a := pts[maxi(k - 1, 0)]
		var b := pts[mini(k + 1, n - 1)]
		var f := Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()
		var right := f.cross(Vector3.UP)
		if k > 0:
			along += pts[k].distance_to(pts[k - 1])
		for c in row:
			var lat: float = cols[c]
			st.set_uv(Vector2((lat + half) / (half * 2.0), along))
			st.set_normal(Vector3.UP)
			st.add_vertex(pts[k] + right * lat + Vector3.UP * (0.02 + float(drops[c])))
		if k > 0:
			var b0 := (k - 1) * row
			var c0 := k * row
			for q in row - 1:
				for idx: int in [b0 + q, c0 + q, b0 + q + 1, b0 + q + 1, c0 + q, c0 + q + 1]:
					st.add_index(idx)
	st.generate_normals()
	st.generate_tangents()
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 1600.0
	add_child(mi)
	return mi


# --- Houses ---------------------------------------------------------------------------------

func _houses() -> void:
	var tools := {}
	for h: Dictionary in t.get("houses", []):
		var pos: Vector3 = h.pos
		var key := Vector2i(floori(pos.x / 200.0), floori(pos.z / 200.0))
		if not tools.has(key):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			tools[key] = st
		var tilt: Vector2 = h.tilt
		var xf := Transform3D(Basis(Vector3.UP, float(h.yaw)) * Basis.from_euler(Vector3(tilt.x, 0.0, tilt.y)), pos)
		var opts := {w = h.w, d = h.d, storeys = h.storeys, roof = h.roof, pitch = h.pitch, wall = h.wall, roof_col = h.roof_col,
			iron = h.iron, industrial = h.factory, height = 8.8 if bool(h.factory) else -1.0}
		_house(tools[key], xf, opts)
		if not views.has("town") and not bool(h.factory):
			var face := Vector3(sin(float(h.yaw)), 0.0, cos(float(h.yaw)))
			views["town"] = [pos + face * 26.0 + face.cross(Vector3.UP) * 14.0 + Vector3.UP * 4.0, pos + Vector3.UP * 2.5]
	for key: Vector2i in tools:
		var mi := MeshInstance3D.new()
		mi.name = "Houses_%d_%d" % [key.x, key.y]
		mi.mesh = (tools[key] as SurfaceTool).commit()
		mi.material_override = _house_mat
		mi.visibility_range_end = 3200.0
		add_child(mi)


## A house (or hall) at xf: footprint w x d, walls up to its eaves, gable or flat
## roof. Its +Z side is the front (door). Parts and storeys go to the house shader.
func _house(st: SurfaceTool, xf: Transform3D, o: Dictionary) -> void:
	var w: float = o.w
	var d: float = o.d
	var storeys: int = o.storeys
	var industrial: bool = o.get("industrial", false)
	var hh: float = o.get("height", -1.0)
	var top := hh if hh > 0.0 else 0.4 + storeys * 2.8 + (0.15 if storeys > 1 else 0.0)
	var seed := rng.randf()
	var wall_c: Color = o.wall
	wall_c.a = (0.5 if bool(o.iron) else 0.0) + seed * 0.49
	var roof_c: Color = o.roof_col
	roof_c.a = seed * 0.49
	var x0 := -w * 0.5
	var x1 := w * 0.5
	var z0 := -d * 0.5
	var z1 := d * 0.5
	var yb := -1.2
	var s10 := float(storeys) * 10.0
	var front := (5.0 if industrial else 2.0) + s10
	var side := (4.0 if industrial else 1.0) + s10
	_quad(st, xf, [Vector3(x0, yb, z1), Vector3(x1, yb, z1), Vector3(x1, top, z1), Vector3(x0, top, z1)], Vector3.BACK,
		[Vector2(x0, yb), Vector2(x1, yb), Vector2(x1, top), Vector2(x0, top)], wall_c, Vector2(front, w))
	_quad(st, xf, [Vector3(x1, yb, z0), Vector3(x0, yb, z0), Vector3(x0, top, z0), Vector3(x1, top, z0)], Vector3.FORWARD,
		[Vector2(-x1, yb), Vector2(-x0, yb), Vector2(-x0, top), Vector2(-x1, top)], wall_c, Vector2(side, w))
	_quad(st, xf, [Vector3(x0, yb, z0), Vector3(x0, yb, z1), Vector3(x0, top, z1), Vector3(x0, top, z0)], Vector3.LEFT,
		[Vector2(z0, yb), Vector2(z1, yb), Vector2(z1, top), Vector2(z0, top)], wall_c, Vector2(side, d))
	_quad(st, xf, [Vector3(x1, yb, z1), Vector3(x1, yb, z0), Vector3(x1, top, z0), Vector3(x1, top, z1)], Vector3.RIGHT,
		[Vector2(-z1, yb), Vector2(-z0, yb), Vector2(-z0, top), Vector2(-z1, top)], wall_c, Vector2(side, d))
	var roof: int = o.roof
	if roof == 2:
		# Flat roof with a low parapet.
		var e := 0.15
		_quad(st, xf, [Vector3(x0 - e, top + 0.4, z0 - e), Vector3(x1 + e, top + 0.4, z0 - e), Vector3(x1 + e, top + 0.4, z1 + e), Vector3(x0 - e, top + 0.4, z1 + e)],
			Vector3.UP, [Vector2(x0, z0), Vector2(x1, z0), Vector2(x1, z1), Vector2(x0, z1)], roof_c, Vector2(0.0, w))
		for k in 4:
			var c := [Vector3(x0 - e, 0, z0 - e), Vector3(x1 + e, 0, z0 - e), Vector3(x1 + e, 0, z1 + e), Vector3(x0 - e, 0, z1 + e)]
			var a: Vector3 = c[k]
			var b: Vector3 = c[(k + 1) % 4]
			var n := (b - a).cross(Vector3.UP).normalized() * -1.0
			_quad(st, xf, [a + Vector3.UP * (top - 0.2), b + Vector3.UP * (top - 0.2), b + Vector3.UP * (top + 0.4), a + Vector3.UP * (top + 0.4)], n,
				[Vector2(0, 0), Vector2(a.distance_to(b), 0), Vector2(a.distance_to(b), 0.6), Vector2(0, 0.6)], wall_c * Color(0.85, 0.85, 0.85, 1.0), Vector2(1.0, 99.0))
		return
	var pitch: float = o.pitch if roof == 0 else 0.13
	var ov := 0.45
	var ox := 0.35
	var tn := tan(pitch)
	var ey := top - ov * tn
	var ry := top + z1 * tn
	for sgn: float in [1.0, -1.0]:
		var ze := sgn * (z1 + ov)
		var p := [Vector3(x0 - ox, ey, ze), Vector3(x1 + ox, ey, ze), Vector3(x1 + ox, ry, 0.0), Vector3(x0 - ox, ry, 0.0)]
		var n := Vector3(0.0, 1.0, sgn * tn).normalized()
		var slope := (z1 + ov) / cos(pitch)
		var uv := [Vector2(x0 - ox, 0.0), Vector2(x1 + ox, 0.0), Vector2(x1 + ox, slope), Vector2(x0 - ox, slope)]
		_quad(st, xf, p, n, uv, roof_c, Vector2(0.0, w))
		_quad(st, xf, p, -n, uv, roof_c, Vector2(3.0, w))
		# Gable end.
		var gx := x0 if sgn < 0.0 else x1
		var gn := Vector3.LEFT if sgn < 0.0 else Vector3.RIGHT
		var gu := 1.0 if sgn < 0.0 else -1.0
		_tri(st, [[xf * Vector3(gx, top, z0), Vector2(z0 * gu, top), Vector2(side, d), wall_c], [xf * Vector3(gx, top, z1), Vector2(z1 * gu, top), Vector2(side, d), wall_c],
			[xf * Vector3(gx, ry, 0.0), Vector2(0.0, ry), Vector2(side, d), wall_c]], (xf.basis * gn).normalized())


# --- Streets and lamps --------------------------------------------------------------------

func _streets() -> void:
	var mat := _road_mat(8.0, false)
	var i := 0
	for st: PackedVector3Array in t.get("streets", []):
		_ribbon(st, 4.0, mat, "Street_%d" % i)
		i += 1


## Tall street lamps along the main road through the town and the side streets.
func _lamps() -> void:
	var ri := gen.road_index("harbour")
	if ri < 0:
		return
	var rd := gen.roads[ri]
	var b := Landmarks.Batch.new(250.0)
	var grey := _mat(Color(0.55, 0.56, 0.57), 0.5, 0.5)
	var lamp := _mat(Color(0.95, 0.93, 0.85), 0.3)
	var s := float(t.s_gate) + 20.0
	var side := 1.0
	while s < float(t.s_end):
		var c := rd.sample(s)
		var tg := rd.sample(s + 2.0) - rd.sample(s - 2.0)
		var right := Vector3(tg.x, 0.0, tg.z).normalized().cross(Vector3.UP)
		var p := _ground(c + right * side * 6.2)
		if absf(p.y - c.y) < 1.2:
			b.add(_cyl(0.07, 0.11, 8.0, 8), Transform3D(Basis(), p + Vector3.UP * 4.0), grey)
			var arm := -right * side
			b.add(_box(Vector3(0.08, 0.08, 1.6)), Transform3D(Landmarks._facing(arm), p + Vector3.UP * 7.9 + arm * 0.75), grey)
			b.add(_box(Vector3(0.32, 0.14, 0.6)), Transform3D(Landmarks._facing(arm), p + Vector3.UP * 7.85 + arm * 1.55), lamp)
		s += 36.0
		side = -side
	for st: PackedVector3Array in t.get("streets", []):
		for k in range(6, st.size() - 2, 10):
			var f := (st[k + 1] - st[k - 1])
			var right := Vector3(f.x, 0.0, f.z).normalized().cross(Vector3.UP)
			var p := _ground(st[k] + right * 5.0)
			b.add(_cyl(0.06, 0.09, 6.5, 8), Transform3D(Basis(), p + Vector3.UP * 3.25), grey)
			b.add(_box(Vector3(0.3, 0.14, 0.55)), Transform3D(Landmarks._facing(-right), p + Vector3.UP * 6.45 - right * 0.4), lamp)
	b.build(self, "Lamps", 900.0)


# --- Lava walls ------------------------------------------------------------------------------

## Earthen walls of dark gravel: a trapezoid ~7.5 m high, tapering to the ground
## at both ends.
func _walls() -> void:
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(TEX + "scree/Color.jpg")
	m.normal_enabled = true
	m.normal_texture = load(TEX + "scree/NormalGL.jpg")
	m.normal_scale = 1.4
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE * 0.22
	m.vertex_color_use_as_albedo = true
	m.albedo_color = Color(0.5, 0.45, 0.41)    # brownish grey fill, dug from the lava field
	m.roughness = 1.0
	m.metallic_specular = 0.1   # loose rubble: no sheen against the sun
	# Section: tipped slopes with a slumped foot and a rounded, uneven crest.
	var sect: Array[Vector2] = [Vector2(-13.5, -1.6)]
	for q in range(-11, 12):
		var l := absf(float(q))
		sect.append(Vector2(q, 7.5 * pow(clampf((11.0 - l) / 8.6, 0.0, 1.0), 1.15)))
	sect.append(Vector2(13.5, -1.6))
	var noise := FastNoiseLite.new()
	noise.seed = 77
	noise.frequency = 0.09
	noise.fractal_octaves = 4
	var wi := 0
	for piece: Array in t.get("walls", []):
		var pts: Array[Vector2] = []
		for p: Vector2 in piece:
			if pts.is_empty() or pts[pts.size() - 1].distance_to(p) > 1.5:
				pts.append(p)
		if pts.size() < 3:
			continue
		# Taper stations beyond both ends.
		var stations: Array = []   # [point, dir, scale]
		var n := pts.size()
		for k in n:
			var dir := (pts[mini(k + 1, n - 1)] - pts[maxi(k - 1, 0)]).normalized()
			stations.append([pts[k], dir, 1.0])
		var d0 := (pts[1] - pts[0]).normalized()
		var d1 := (pts[n - 1] - pts[n - 2]).normalized()
		for k in range(1, 5):
			stations.push_front([pts[0] - d0 * k * 4.0, d0, 1.0 - k * 0.24])
			stations.append([pts[n - 1] + d1 * k * 4.0, d1, 1.0 - k * 0.24])
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var along := 0.0
		var prev := Vector2.INF
		var rows := 0
		for sv: Array in stations:
			var c: Vector2 = sv[0]
			var dir: Vector2 = sv[1]
			var sc: float = sv[2]
			var right := Vector2(-dir.y, dir.x)
			if prev != Vector2.INF:
				along += prev.distance_to(c)
			prev = c
			var base := gen.height_at(c.x, c.y)
			var u := 0.0
			for q in sect.size():
				var sp: Vector2 = sect[q]
				var lat := sp.x * (0.55 + 0.45 * sc)
				var p := c + right * lat
				var y := gen.height_at(p.x, p.y) + sp.y
				st.set_color(Color(0.75, 0.78, 0.6))   # every vertex needs one
				if sp.y > 0.0:
					# Lumps of tipped rubble, and gullies washed down the slopes.
					var slope := sin(PI * clampf(sp.y / 7.5, 0.0, 1.0))
					var gully := absf(noise.get_noise_2d(along * 2.2, signf(sp.x) * 60.0 + sp.x * 0.35))
					var lump := noise.get_noise_2d(p.x, p.y)
					y = lerpf(gen.height_at(p.x, p.y), base, clampf(sp.y / 3.0, 0.0, 1.0)) + sc * maxf(0.0, sp.y + lump * minf(1.6, sp.y) - slope * (1.1 - 3.0 * gully))
					var v := 0.85 + 0.55 * noise.get_noise_2d(p.x * 0.6 + 300.0, p.y * 0.6) + 0.25 * lump
					st.set_color(Color(v * 1.04, v, v * 0.95).lerp(Color(0.62, 0.72, 0.36), 0.55 * smoothstep(2.2, 0.3, sp.y + lump * 2.0)))   # moss creeps up from the foot
				if q > 0:
					u += Vector2(sect[q].x - sect[q - 1].x, sect[q].y - sect[q - 1].y).length()
				st.set_uv(Vector2(u / 3.0, along / 3.0))
				st.add_vertex(Vector3(p.x, y, p.y))
			rows += 1
			if rows > 1:
				var b0 := (rows - 2) * sect.size()
				var c0 := (rows - 1) * sect.size()
				for q in sect.size() - 1:
					for idx: int in [b0 + q, c0 + q, b0 + q + 1, b0 + q + 1, c0 + q, c0 + q + 1]:
						st.add_index(idx)
		st.generate_normals()
		st.generate_tangents()
		var mi := MeshInstance3D.new()
		mi.name = "LavaWall_%d" % wi
		mi.mesh = st.commit()
		mi.material_override = m
		mi.visibility_range_end = 3500.0
		add_child(mi)
		wi += 1
	var ri := gen.road_index("harbour")
	if ri >= 0:
		var rd := gen.roads[ri]
		var sg: float = t.s_gate
		var c := rd.sample(sg - 70.0)
		views["wall"] = [c + Vector3.UP * 3.0, rd.sample(sg + 10.0) + Vector3.UP * 3.0]


# --- The eruption ---------------------------------------------------------------------------

func _lava_mat(glow: float, crust: float, speed: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = LAVA
	m.set_shader_parameter("noise_tex", builder.noise_tex)
	m.set_shader_parameter("glow", glow)
	m.set_shader_parameter("crust_base", crust)
	m.set_shader_parameter("speed", speed)
	return m


## Lava fountains from the active cones (glowing spatter that cools as it falls),
## a molten pond in each crater, their light, and the blue-grey gas plume.
func _fissure() -> void:
	var pond := _lava_mat(4.0, -0.05, 0.35)
	var fiss_dir := (VolcanoTown.FISS_B - VolcanoTown.FISS_A).normalized()
	for c: Dictionary in t.get("cones", []):
		var pos: Vector3 = c.pos
		if not bool(c.active):
			dress._puffs(pos + Vector3.UP * 1.0, 5, 8.0, 1.5, Vector2(3.0, 12.0), 3.0, Color(0.86, 0.84, 0.82, 0.25), 2500.0)
			continue
		var main: bool = c.main
		var r := float(c.crater) * 0.85
		var mi := dress._pool(pos + Vector3.UP * 0.7, r, pond)
		mi.visibility_range_end = 4000.0
		var height := 55.0 if main else 32.0
		_fountain(pos + Vector3.UP * 0.8, height, r * 0.3, 700 if main else 380, 2.6)
		_fountain(pos + Vector3.UP * 0.8, height * 0.5, r * 0.5, 260 if main else 140, 4.0)
		_fountain(pos + Vector3.UP * 0.5, 4.0, r * 0.55, 80, 7.0)   # the boiling, glowing throat
		var l := OmniLight3D.new()
		l.light_color = LAVA_LIGHT
		l.light_energy = 7.0
		l.omni_range = 150.0 if main else 100.0
		l.omni_attenuation = 1.1
		l.shadow_enabled = false
		l.distance_fade_enabled = true
		l.distance_fade_begin = 2200.0
		l.distance_fade_length = 300.0
		l.position = pos + Vector3.UP * (height * 0.4)
		add_child(l)
		_lights.append(l)
		var plume := dress._puffs(pos + Vector3.UP * (height * 0.6), 34 if main else 18, 34.0, 3.2, Vector2(14.0, 70.0), 6.0,
			Color(0.66, 0.68, 0.72, 0.4), 7000.0, Vector3(0.45, 0.0, 0.2))
		var ppm := plume.process_material as ParticleProcessMaterial
		ppm.damping_min = 0.02
		ppm.damping_max = 0.05
		plume.visibility_aabb = AABB(Vector3(-200.0, -20.0, -150.0), Vector3(600.0, 300.0, 350.0))
		(ppm.color_ramp as GradientTexture1D).gradient.add_point(0.05, Color(1.0, 0.5, 0.25, 0.4))
		if main:
			var side := Vector3(-fiss_dir.y, 0.0, fiss_dir.x)
			views["fissure"] = [pos + side * 260.0 + Vector3(-fiss_dir.x, 0.0, -fiss_dir.y) * 120.0 + Vector3.UP * 40.0, pos + Vector3.UP * 20.0]
			views["fountain"] = [pos + side * 110.0 + Vector3.UP * 14.0, pos + Vector3.UP * 22.0]


var _fountain_mat: StandardMaterial3D


func _fountain(at: Vector3, height: float, radius: float, amount: int, size: float) -> GPUParticles3D:
	if _fountain_mat == null:
		var m := StandardMaterial3D.new()
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.billboard_keep_scale = true
		m.vertex_color_use_as_albedo = true
		m.albedo_texture = dress._puff
		m.no_depth_test = false
		m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_fountain_mat = m
	var p := GPUParticles3D.new()
	var v0 := sqrt(2.0 * 9.8 * height)
	p.amount = amount
	p.lifetime = 2.0 * v0 / 9.8 * 0.95
	p.preprocess = p.lifetime
	p.randomness = 0.3
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_range_end = 6000.0
	p.visibility_aabb = AABB(Vector3(-height, -10.0, -height), Vector3(height * 2.0, height + 30.0, height * 2.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = maxf(radius, 0.5)
	pm.direction = Vector3.UP
	pm.spread = 8.0 if size < 3.0 else (20.0 if size < 5.0 else 60.0)
	pm.initial_velocity_min = v0 * 0.55
	pm.initial_velocity_max = v0
	pm.gravity = Vector3(0.0, -9.8, 0.0)
	pm.scale_min = 0.6 * size
	pm.scale_max = 1.4 * size
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 1.0))
	curve.add_point(Vector2(1.0, 0.6))
	var ct := CurveTexture.new()
	ct.curve = curve
	pm.scale_curve = ct
	var g := Gradient.new()
	g.set_color(0, Color(5.0, 3.4, 1.4, 1.0))
	g.set_color(1, Color(0.4, 0.06, 0.02, 0.0))
	g.add_point(0.35, Color(4.0, 1.5, 0.35, 1.0))
	g.add_point(0.75, Color(1.6, 0.35, 0.06, 0.8))
	var gt := GradientTexture1D.new()
	gt.gradient = g
	gt.use_hdr = true
	pm.color_ramp = gt
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	q.material = _fountain_mat
	p.draw_pass_1 = q
	p.position = at
	add_child(p)
	dress._steams.append(p)
	dress._base_amount[p] = amount
	return p


## Where the river reaches the shore: a last tongue of lava down the beach into
## the surf and a white column of steam.
func _sea_entry() -> void:
	var ri: int = gen.features.get("town_river", -1)
	if ri < 0:
		return
	var flow: PackedVector3Array = gen.features.lava[ri]
	if flow.size() < 4:
		return
	var end := flow[flow.size() - 1]
	var dir := (end - flow[flow.size() - 5])
	dir = Vector3(dir.x, 0.0, dir.z).normalized()
	var pts := PackedVector3Array()
	for k in 11:
		var p := end + dir * (k * 4.0)
		pts.append(Vector3(p.x, maxf(gen.height_at(p.x, p.z), -0.3) + 0.35, p.z))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var prev: Array = []
	var along := 0.0
	for k in pts.size():
		var f := float(k) / (pts.size() - 1)
		var right := dir.cross(Vector3.UP)
		var hw := lerpf(9.0, 13.0, f)
		if k > 0:
			along += 4.0
		var row: Array = []
		for c in 7:
			var u := float(c) / 6.0 * 2.0 - 1.0
			row.append([pts[k] + right * u * hw, Vector2(u * hw, along), Vector2(1.0 - absf(u), 0.6 + 0.4 * f), Color.WHITE])
		if not prev.is_empty():
			for c in 6:
				_tri(st, [prev[c], prev[c + 1], row[c]], Vector3.UP)
				_tri(st, [prev[c + 1], row[c + 1], row[c]], Vector3.UP)
		prev = row
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _lava_mat(4.0, 0.1, 0.6)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	var sea := end + dir * 58.0
	sea.y = 0.0
	var steam := dress._puffs(sea + Vector3.UP * 1.0, 60, 22.0, 4.5, Vector2(6.0, 40.0), 26.0, Color(0.97, 0.97, 0.97, 0.26), 6000.0, Vector3(1.4, 0.0, 0.7))
	steam.visibility_aabb = AABB(Vector3(-150.0, -10.0, -150.0), Vector3(450.0, 200.0, 350.0))
	var pm := steam.process_material as ParticleProcessMaterial
	pm.spread = 35.0
	# Low, fast puffs where the lava touches the water.
	dress._puffs(end + dir * 40.0 + Vector3.UP * 0.5, 24, 7.0, 2.2, Vector2(3.0, 14.0), 14.0, Color(0.98, 0.98, 0.98, 0.3), 3000.0, Vector3(1.0, 0.0, 0.5))
	var l := OmniLight3D.new()
	l.light_color = LAVA_LIGHT
	l.light_energy = 5.0
	l.omni_range = 70.0
	l.shadow_enabled = false
	l.position = end + dir * 30.0 + Vector3.UP * 8.0
	add_child(l)
	views["entry"] = [end + dir.cross(Vector3.UP) * 140.0 - dir * 40.0 + Vector3.UP * 25.0, end + dir * 40.0 + Vector3.UP * 6.0]


## Steam drifting off the fresh lava; thin wisps on the older flow by the road.
func _lava_steam() -> void:
	var placed := 0
	for k in 400:
		if placed >= 22:
			break
		var p := Vector2(rng.randf_range(850.0, 1550.0), rng.randf_range(580.0, 920.0))
		var f := VolcanoTown.field(gen, p.x, p.y)
		if f.x < 0.6 or gen.road_distance(p.x, p.y) < 14.0:
			continue
		var hot := f.y > 0.9
		if not hot and rng.randf() < 0.5:
			continue
		var y := gen.height_at(p.x, p.y)
		dress._puffs(Vector3(p.x, y + 0.5, p.y), 6 if hot else 4, 9.0, 1.6, Vector2(3.0, 14.0) if hot else Vector2(2.0, 8.0), 4.0,
			Color(0.9, 0.88, 0.86, 0.3 if hot else 0.16), 2500.0)
		placed += 1


# --- Harbour -----------------------------------------------------------------------------------

func _harbour() -> void:
	var hb: Dictionary = t.get("harbour", {})
	if hb.is_empty():
		return
	var concrete := _mat(Color(0.6, 0.6, 0.57), 0.85)
	var black := _mat(Color(0.08, 0.08, 0.08), 0.6)
	var b := Landmarks.Batch.new()
	var quay: PackedVector3Array = hb.quay
	for k in quay.size() - 1:
		var a := quay[k]
		var c := quay[k + 1]
		var top := maxf(a.y, c.y) + 0.15
		var mid := (a + c) * 0.5
		var len := Vector2(c.x - a.x, c.z - a.z).length() + 0.2
		var f := Vector3(c.x - a.x, 0.0, c.z - a.z).normalized()
		var basis := Basis(f, Vector3.UP, f.cross(Vector3.UP))
		b.add(_box(Vector3(len, top + 4.8, 1.4)), Transform3D(basis, Vector3(mid.x, (top - 4.8) * 0.5, mid.z + 0.5)), concrete)
		# Apron from the road to the edge.
		var ri := gen.road_index("harbour")
		var rz := mid.z - 15.0
		if ri >= 0:
			rz = gen.roads[ri].curve.get_closest_point(Vector3(mid.x, 0.0, mid.z - 15.0)).z
		var depth := mid.z - (rz + 5.2)
		if depth > 0.5:
			b.add(_box(Vector3(len, 0.3, depth)), Transform3D(basis, Vector3(mid.x, top - 0.12, rz + 5.2 + depth * 0.5)), concrete)
		if k % 3 == 1:
			b.add(_cyl(0.16, 0.2, 0.55), Transform3D(Basis(), Vector3(mid.x, top + 0.27, mid.z + 0.4)), black)
	b.build(self, "Quay", 2000.0)
	# Breakwaters: dark rock piled along each arm.
	var meshes: Array[Mesh] = []
	for n: String in ["boulder_01", "rock_07", "rock_09"]:
		var m := builder.rock_mesh(n)
		if m:
			meshes.append(m)
	if not meshes.is_empty():
		var items: Array = []
		for mi in meshes.size():
			items.append([])
		for arm: PackedVector3Array in hb.arms:
			for k in range(0, arm.size(), 1):
				var c := arm[k]
				var f := (arm[mini(k + 1, arm.size() - 1)] - arm[maxi(k - 1, 0)])
				var right := Vector3(f.x, 0.0, f.z).normalized().cross(Vector3.UP)
				for lat: float in [-4.5, -1.5, 1.5, 4.5]:
					var size := rng.randf_range(1.8, 3.2)
					var p := c + right * (lat + rng.randf_range(-0.8, 0.8))
					var y := 2.4 - 0.55 * absf(lat) - size * 0.3
					var basis := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf_range(-0.4, 0.4))
					var tint := Color.from_hsv(0.06, 0.08, rng.randf_range(0.28, 0.42))
					(items[rng.randi() % meshes.size()] as Array).append([Transform3D(basis.scaled(Vector3.ONE * size), Vector3(p.x, y, p.z)), tint])
		for mi in meshes.size():
			if not (items[mi] as Array).is_empty():
				builder._add_multimesh(self, meshes[mi], items[mi], 2500.0, true)
	# Harbour lights: red on the west head, green on the east.
	var lights: Array = hb.lights
	for k in 2:
		var at: Vector3 = lights[k]
		var col := Color(0.75, 0.1, 0.08) if k == 0 else Color(0.1, 0.55, 0.25)
		var lb := Landmarks.Batch.new()
		lb.add(_cyl(0.9, 1.1, 4.5, 12), Transform3D(Basis(), at + Vector3.UP * 2.25), _mat(col, 0.6))
		lb.add(_cyl(0.92, 0.92, 0.6, 12), Transform3D(Basis(), at + Vector3.UP * 3.2), _mat(Color(0.92, 0.92, 0.9), 0.6))
		lb.add(_cyl(0.45, 0.45, 0.7, 10), Transform3D(Basis(), at + Vector3.UP * 4.85), _glow(col * 2.0, 3.0))
		lb.add(_cyl(0.6, 0.05, 0.4, 10), Transform3D(Basis(), at + Vector3.UP * 5.4), _mat(Color(0.15, 0.15, 0.15), 0.5))
		lb.build(self, "HarbourLight", 3000.0)
	var q0 := quay[0]
	var q1 := quay[quay.size() - 1]
	var mid := (q0 + q1) * 0.5
	views["harbour"] = [mid + Vector3(-60.0, 12.0, -40.0), mid + Vector3(0.0, 0.0, 70.0)]


## Trawlers moored along the quay, one at the breakwater head.
func _trawlers() -> void:
	var hb: Dictionary = t.get("harbour", {})
	if hb.is_empty():
		return
	var quay: PackedVector3Array = hb.quay
	var hulls := [Color(0.12, 0.2, 0.38), Color(0.62, 0.12, 0.1), Color(0.08, 0.08, 0.09), Color(0.15, 0.32, 0.25), Color(0.12, 0.2, 0.38)]
	var x := quay[0].x + 14.0
	var k := 0
	while x < quay[quay.size() - 1].x - 14.0 and k < 4:
		var length := rng.randf_range(22.0, 32.0)
		var qi := clampi(roundi((x + length * 0.5 - quay[0].x) / 4.0), 0, quay.size() - 1)
		var qz := quay[qi].z
		var beam := length * 0.22
		var at := Vector3(x + length * 0.5, 0.0, qz + 1.4 + beam * 0.5 + 0.6)
		var boat := _trawler(length, hulls[k % hulls.size()])
		var xf := Transform3D(Basis(Vector3.UP, PI * 0.5 if k % 2 == 0 else -PI * 0.5), at)
		boat.transform = xf
		_boats.append([boat, xf, rng.randf() * TAU])
		x += length + rng.randf_range(6.0, 12.0)
		k += 1
	if not _boats.is_empty():
		var b0: Vector3 = (_boats[0][1] as Transform3D).origin
		views["boats"] = [b0 + Vector3(-25.0, 7.0, 38.0), b0 + Vector3(12.0, 2.5, 0.0)]
	# One coming in past the east head.
	var arms: Array = hb.arms
	var head: Vector3 = (arms[1] as PackedVector3Array)[(arms[1] as PackedVector3Array).size() - 1]
	var boat := _trawler(28.0, hulls[4])
	var xf := Transform3D(Basis(Vector3.UP, PI * 0.85), Vector3(head.x + 40.0, 0.0, head.z + 70.0))
	boat.transform = xf
	_boats.append([boat, xf, 1.3])


## A stern trawler, about `length` long: hull lofted from sections (antifouling
## red below the waterline, the hull colour, a white band), deck, wheelhouse
## forward, mast and the stern gantry.
func _trawler(length: float, hull: Color) -> Node3D:
	var beam := length * 0.11      # half beam
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var stations := 14
	var rows: Array = []     # per station: [[point, colour], ...] from the deck edge down to the keel
	for i in stations + 1:
		var u := float(i) / stations           # 0 stern .. 1 bow
		var z := (u - 0.5) * length
		var half := beam * sqrt(clampf(1.0 - pow(maxf(0.0, (u - 0.5) / 0.5), 2.2), 0.0, 1.0)) * (0.86 + 0.14 * smoothstep(0.0, 0.15, u))
		var deck := 2.3 + 1.4 * pow(u, 2.5)
		var keel := -2.0 * smoothstep(0.0, 0.18, u) * (1.0 - smoothstep(0.8, 1.0, u)) - 0.4
		var rowp: Array = []
		for yv: float in [deck, deck - 0.55, 0.9, 0.0, keel * 0.55, keel]:
			var yn := clampf((yv - keel) / maxf(deck - keel, 0.1), 0.0, 1.0)
			var x := half * (0.12 + 0.88 * sqrt(yn))
			var col := hull
			if yv > deck - 0.6:
				col = Color(0.92, 0.92, 0.9)
			elif yv <= 0.0:
				col = Color(0.55, 0.13, 0.08)
			rowp.append([Vector3(x, yv, z), col])
		rows.append(rowp)
	for i in stations:
		var r0: Array = rows[i]
		var r1: Array = rows[i + 1]
		for j in r0.size() - 1:
			for sgn: float in [1.0, -1.0]:
				var a: Vector3 = r0[j][0] * Vector3(sgn, 1, 1)
				var b: Vector3 = r0[j + 1][0] * Vector3(sgn, 1, 1)
				var c: Vector3 = r1[j + 1][0] * Vector3(sgn, 1, 1)
				var d: Vector3 = r1[j][0] * Vector3(sgn, 1, 1)
				var n := Vector3(sgn, 0.0, 0.0)
				var ca: Color = r0[j][1]
				var cb: Color = r0[j + 1][1]
				_tri(st, [[a, Vector2.ZERO, Vector2.ZERO, ca], [b, Vector2.ZERO, Vector2.ZERO, cb], [c, Vector2.ZERO, Vector2.ZERO, cb]], n)
				_tri(st, [[a, Vector2.ZERO, Vector2.ZERO, ca], [c, Vector2.ZERO, Vector2.ZERO, cb], [d, Vector2.ZERO, Vector2.ZERO, ca]], n)
		# Deck.
		var e0: Vector3 = r0[0][0]
		var e1: Vector3 = r1[0][0]
		var deck_c := Color(0.32, 0.36, 0.34)
		_tri(st, [[e0, Vector2.ZERO, Vector2.ZERO, deck_c], [e0 * Vector3(-1, 1, 1), Vector2.ZERO, Vector2.ZERO, deck_c], [e1, Vector2.ZERO, Vector2.ZERO, deck_c]], Vector3.UP)
		_tri(st, [[e0 * Vector3(-1, 1, 1), Vector2.ZERO, Vector2.ZERO, deck_c], [e1 * Vector3(-1, 1, 1), Vector2.ZERO, Vector2.ZERO, deck_c], [e1, Vector2.ZERO, Vector2.ZERO, deck_c]], Vector3.UP)
	# Transom.
	var r0: Array = rows[0]
	for j in r0.size() - 1:
		var a: Vector3 = r0[j][0]
		var b: Vector3 = r0[j + 1][0]
		var c: Color = r0[j][1]
		_tri(st, [[a, Vector2.ZERO, Vector2.ZERO, c], [b, Vector2.ZERO, Vector2.ZERO, c], [b * Vector3(-1, 1, 1), Vector2.ZERO, Vector2.ZERO, c]], Vector3.FORWARD)
		_tri(st, [[a, Vector2.ZERO, Vector2.ZERO, c], [b * Vector3(-1, 1, 1), Vector2.ZERO, Vector2.ZERO, c], [a * Vector3(-1, 1, 1), Vector2.ZERO, Vector2.ZERO, c]], Vector3.FORWARD)
	st.generate_normals()
	var bt := Landmarks.Batch.new()
	bt.add(st.commit(), Transform3D.IDENTITY, _vc)
	var white := _mat(Color(0.93, 0.93, 0.91), 0.55)
	var dark := _mat(Color(0.06, 0.08, 0.1), 0.15)
	var orange := _mat(Color(0.95, 0.5, 0.1), 0.6)
	var zw := length * 0.2
	var dy := 2.3 + 1.4 * pow(0.7, 2.5)
	bt.add(_box(Vector3(beam * 1.5, 2.6, length * 0.2)), Transform3D(Basis(), Vector3(0.0, dy + 1.3, zw)), white)
	bt.add(_box(Vector3(beam * 1.3, 2.0, length * 0.13)), Transform3D(Basis(), Vector3(0.0, dy + 3.6, zw + 0.3)), white)
	bt.add(_box(Vector3(beam * 1.32, 0.7, length * 0.135)), Transform3D(Basis(), Vector3(0.0, dy + 3.9, zw + 0.32)), dark)
	bt.add(_cyl(0.12, 0.16, 7.0, 8), Transform3D(Basis(), Vector3(0.0, dy + 7.5, zw - 0.6)), white)
	bt.add(_box(Vector3(1.6, 0.1, 0.25)), Transform3D(Basis(), Vector3(0.0, dy + 9.5, zw - 0.6)), dark)
	bt.add(_cyl(0.18, 0.18, 6.5, 8), Transform3D(Basis(Vector3.FORWARD, 0.0), Vector3(beam * 0.75, 2.3 + 3.25, -length * 0.42)), orange)
	bt.add(_cyl(0.18, 0.18, 6.5, 8), Transform3D(Basis(), Vector3(-beam * 0.75, 2.3 + 3.25, -length * 0.42)), orange)
	bt.add(_box(Vector3(beam * 1.6, 0.4, 0.4)), Transform3D(Basis(), Vector3(0.0, 2.3 + 6.5, -length * 0.42)), orange)
	bt.add(_cyl(0.6, 0.6, 1.4, 10), Transform3D(Basis(Vector3.FORWARD, PI * 0.5), Vector3(0.0, 2.3 + 0.9, -length * 0.3)), _mat(Color(0.2, 0.45, 0.3), 0.7))
	var node := bt.build(self, "Trawler", 2500.0)
	return node


## Wooden A-frame racks hung with drying fish, on the open ground west of the harbour.
func _fish_racks() -> void:
	var ri := gen.road_index("harbour")
	if ri < 0:
		return
	var rd := gen.roads[ri]
	var wood := _mat(Color(0.36, 0.28, 0.2), 0.95)
	var fish := _mat(Color(0.5, 0.44, 0.36), 0.9)
	var b := Landmarks.Batch.new(200.0)
	var placed := 0
	var s := float(t.s_end) - 40.0
	while s < rd.length - 200.0 and placed < 4:
		var c := rd.sample(s)
		var tg := rd.sample(s + 3.0) - rd.sample(s - 3.0)
		var f := Vector3(tg.x, 0.0, tg.z).normalized()
		var right := f.cross(Vector3.UP)
		var sea := 1.0 if right.z > 0.0 else -1.0
		var p := _ground(c + right * sea * rng.randf_range(26.0, 34.0))
		var ok := p.y > 2.6 and gen.road_distance(p.x, p.z) > 20.0
		for e: float in [-12.0, 12.0]:
			var q := _ground(p + f * e)
			ok = ok and absf(q.y - p.y) < 0.8 and q.y > 2.4
		if ok:
			_rack(b, p, f, 24.0, wood, fish)
			if not views.has("racks"):
				views["racks"] = [p - right * sea * 16.0 + f * 18.0 + Vector3.UP * 2.0, p + Vector3.UP * 1.6]
			placed += 1
			s += rng.randf_range(30.0, 45.0)
		else:
			s += 10.0
	b.build(self, "FishRacks", 700.0)


func _rack(b: Landmarks.Batch, at: Vector3, f: Vector3, length: float, wood: Material, fish: Material) -> void:
	var right := f.cross(Vector3.UP)
	var basis := Basis(right, Vector3.UP, -f)
	var n := int(length / 2.5)
	var lean := atan2(1.1, 2.7)
	for i in n + 1:
		var c := at + f * (i * 2.5 - length * 0.5)
		c.y = gen.height_at(c.x, c.z)
		for sd: float in [-1.0, 1.0]:
			var pole := Basis(f, -sd * lean)
			b.add(_box(Vector3(0.1, 2.95, 0.1)), Transform3D(pole, c + right * sd * 0.55 + Vector3.UP * 1.35), wood)
	for hgt: float in [1.25, 1.85, 2.45]:
		var off := 1.1 * (1.0 - hgt / 2.7)
		for sd: float in [-1.0, 1.0]:
			var mid := at + right * sd * off + Vector3.UP * (gen.height_at(at.x, at.z) - at.y + hgt)
			b.add(_box(Vector3(0.07, 0.07, length)), Transform3D(basis, mid), wood)
			var k := -length * 0.5 + 0.3
			while k < length * 0.5 - 0.3:
				var fp := mid + f * k + right * sd * 0.05 - Vector3.UP * 0.32
				b.add(_box(Vector3(0.05, 0.55, 0.15)), Transform3D(basis * Basis(Vector3.FORWARD, rng.randf_range(-0.12, 0.12)), fp), fish)
				k += rng.randf_range(0.28, 0.42)


# --- Power plant, wells and pipelines ----------------------------------------------------------

func _plant() -> void:
	var pl: Dictionary = t.get("plant", {})
	if pl.is_empty():
		return
	var pos: Vector3 = pl.pos
	var basis := Basis(Vector3.UP, float(pl.yaw))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var halls := [[Vector3(0.0, 0.0, 0.0), 46.0, 22.0, 12.0, Color(0.62, 0.68, 0.64)], [Vector3(-34.0, 0.0, 8.0), 26.0, 16.0, 9.0, Color(0.82, 0.84, 0.84)],
		[Vector3(30.0, 0.0, 14.0), 16.0, 12.0, 6.5, Color(0.82, 0.84, 0.84)], [Vector3(6.0, 0.0, -26.0), 20.0, 10.0, 5.5, Color(0.62, 0.68, 0.64)]]
	for hl: Array in halls:
		var xf := Transform3D(basis, pos + basis * (hl[0] as Vector3))
		_house(st, xf, {w = hl[1], d = hl[2], storeys = 3, roof = 2, wall = hl[4], roof_col = Color(0.25, 0.27, 0.28), iron = true, industrial = true, height = hl[3]})
	var mi := MeshInstance3D.new()
	mi.name = "PowerPlant"
	mi.mesh = st.commit()
	mi.material_override = _house_mat
	mi.visibility_range_end = 4000.0
	add_child(mi)
	# Cooling towers and stacks, each with its plume.
	var b := Landmarks.Batch.new()
	var grey := _mat(Color(0.7, 0.72, 0.72), 0.7)
	for k in 3:
		var at := pos + basis * Vector3(-22.0 + k * 13.0, 0.0, -42.0)
		at.y = gen.height_at(at.x, at.z)
		b.add(_cyl(5.0, 5.8, 9.0, 16), Transform3D(Basis(), at + Vector3.UP * 4.5), grey)
		dress._puffs(at + Vector3.UP * 9.5, 16, 22.0, 3.0, Vector2(9.0, 42.0), 3.0, Color(0.97, 0.97, 0.97, 0.45), 7000.0, Vector3(0.6, 0.0, 0.3))
	for k in 2:
		var at := pos + basis * Vector3(18.0 + k * 7.0, 0.0, -14.0)
		at.y = gen.height_at(at.x, at.z)
		b.add(_cyl(0.8, 1.0, 24.0, 12), Transform3D(Basis(), at + Vector3.UP * 12.0), _mat(Color(0.88, 0.88, 0.86), 0.5))
		b.add(_cyl(0.85, 0.85, 1.6, 12), Transform3D(Basis(), at + Vector3.UP * 22.5), _mat(Color(0.72, 0.15, 0.1), 0.6))
		dress._puffs(at + Vector3.UP * 24.5, 10, 16.0, 2.6, Vector2(4.0, 26.0), 1.0, Color(0.97, 0.97, 0.97, 0.4), 6000.0, Vector3(0.6, 0.0, 0.3))
	# Wells: small silver domes with a steaming vent pipe.
	var metal := _mat(Color(0.74, 0.76, 0.77), 0.35, 0.6)
	for w: Vector3 in t.get("wells", []):
		b.add(_cyl(2.6, 2.8, 2.6, 16), Transform3D(Basis(), w + Vector3.UP * 1.2), metal)
		var dome := SphereMesh.new()
		dome.radius = 2.6
		dome.height = 2.6
		dome.is_hemisphere = true
		dome.radial_segments = 16
		dome.rings = 5
		b.add(dome, Transform3D(Basis(), w + Vector3.UP * 2.5), metal)
		b.add(_cyl(0.25, 0.25, 6.0, 8), Transform3D(Basis(), w + Vector3(3.6, 3.0, 0.0)), metal)
		dress._puffs(w + Vector3(3.6, 6.2, 0.0), 8, 12.0, 2.4, Vector2(2.0, 14.0), 0.4, Color(0.97, 0.97, 0.97, 0.4), 3000.0)
	b.build(self, "PlantParts", 4000.0)
	views["plant"] = [pos + basis * Vector3(-90.0, 0.0, 120.0) + Vector3.UP * 25.0, pos + Vector3.UP * 8.0]


## The pipelines: aluminium-clad pipes on concrete blocks; they dip into the
## ground at their ends (under the road, under the lava, at the town).
func _pipes() -> void:
	var metal := _mat(Color(0.78, 0.8, 0.81), 0.32, 0.65)
	var concrete := _mat(Color(0.58, 0.58, 0.56), 0.9)
	var b := Landmarks.Batch.new(250.0)
	var r := 0.42
	for line: PackedVector3Array in t.get("pipes", []):
		if line.size() < 2:
			continue
		var pts := line.duplicate()
		var n := pts.size()
		# Ends into the ground.
		for e: int in [0, n - 1]:
			pts[e].y = gen.height_at(pts[e].x, pts[e].z) - 0.6
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var seg := 8
		for k in n:
			var a := pts[maxi(k - 1, 0)]
			var c := pts[mini(k + 1, n - 1)]
			var f := (c - a).normalized()
			var side := f.cross(Vector3.UP).normalized()
			var up := side.cross(f).normalized()
			for i in seg + 1:
				var ang := TAU * i / seg
				var nrm := side * cos(ang) + up * sin(ang)
				st.set_normal(nrm)
				st.set_uv(Vector2(float(i) / seg, k * 2.0))
				st.add_vertex(pts[k] + nrm * r)
			if k > 0:
				var b0 := (k - 1) * (seg + 1)
				var c0 := k * (seg + 1)
				for i in seg:
					for idx: int in [b0 + i, b0 + i + 1, c0 + i, b0 + i + 1, c0 + i + 1, c0 + i]:
						st.add_index(idx)
		b.add(st.commit(), Transform3D.IDENTITY, metal, pts[n / 2])
		for k in range(2, n - 2, 4):
			var p := pts[k]
			var g := gen.height_at(p.x, p.z)
			var hgt := p.y - r - g + 0.2
			if hgt > 0.15:
				b.add(_box(Vector3(0.5, hgt, 0.5)), Transform3D(Basis(), Vector3(p.x, g + hgt * 0.5 - 0.1, p.z)), concrete)
	b.build(self, "Pipes", 2500.0)
	var pl: Array = t.get("pipes", [])
	if pl.size() > 0:
		var line: PackedVector3Array = pl[pl.size() - 3] if pl.size() >= 3 else pl[0]
		var p := line[line.size() / 2]
		views["pipes"] = [p + Vector3(30.0, 6.0, -25.0), p]


# --- Spa lagoon ---------------------------------------------------------------------------------

func _spa() -> void:
	var spa: Dictionary = t.get("spa", {})
	if spa.is_empty():
		return
	var level: float = spa.level
	var discs: Array = spa.discs
	var lo := Vector2(INF, INF)
	var hi := -lo
	for dc: Array in discs:
		var c: Vector2 = dc[0]
		var r: float = dc[1]
		lo = Vector2(minf(lo.x, c.x - r), minf(lo.y, c.y - r))
		hi = Vector2(maxf(hi.x, c.x + r), maxf(hi.y, c.y + r))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var step := 2.0
	var y := lo.y - 4.0
	while y < hi.y + 4.0:
		var x := lo.x - 4.0
		while x < hi.x + 4.0:
			var under := false
			for q: Vector2 in [Vector2(x, y), Vector2(x + step, y), Vector2(x, y + step), Vector2(x + step, y + step)]:
				under = under or gen.height_at(q.x, q.y) < level + 0.25
			if under:
				for v: Vector2 in [Vector2(x, y), Vector2(x + step, y), Vector2(x + step, y + step), Vector2(x, y), Vector2(x + step, y + step), Vector2(x, y + step)]:
					st.set_normal(Vector3.UP)
					st.set_uv(v)
					st.add_vertex(Vector3(v.x, level, v.y))
			x += step
		y += step
	var mi := MeshInstance3D.new()
	mi.name = "SpaLagoon"
	mi.mesh = st.commit()
	mi.material_override = dress._water_mat(Color(0.74, 0.93, 0.95), Color(0.4, 0.78, 0.86), 1.6)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 2500.0
	add_child(mi)
	for dc: Array in discs:
		var c: Vector2 = dc[0]
		dress._puffs(Vector3(c.x, level + 0.3, c.y), 6, 10.0, 0.8, Vector2(4.0, 13.0), float(dc[1]) * 0.6, Color(0.97, 0.97, 0.96, 0.26), 2500.0)
	# The bathhouse: long and low, black timber, big windows; a boardwalk across.
	var sp: Vector3 = spa.pos
	var ri := gen.road_index("harbour")
	var away := Vector2(1.0, 0.0)
	if ri >= 0:
		var rp := gen.roads[ri].curve.get_closest_point(sp)
		away = Vector2(sp.x - rp.x, sp.z - rp.z).normalized()
	var bp := Vector2(sp.x, sp.z) + away * 64.0
	var by := gen.height_at(bp.x, bp.y)
	var hs := SurfaceTool.new()
	hs.begin(Mesh.PRIMITIVE_TRIANGLES)
	_house(hs, Transform3D(Basis(Vector3.UP, atan2(-away.x, -away.y)), Vector3(bp.x, by, bp.y)),
		{w = 38.0, d = 12.0, storeys = 1, roof = 2, wall = Color(0.11, 0.11, 0.12), roof_col = Color(0.1, 0.1, 0.1), iron = false, height = 4.6})
	var bm := MeshInstance3D.new()
	bm.name = "Bathhouse"
	bm.mesh = hs.commit()
	bm.material_override = _house_mat
	bm.visibility_range_end = 3000.0
	add_child(bm)
	var wood := _mat(Color(0.45, 0.33, 0.22), 0.9)
	var wb := Landmarks.Batch.new()
	var a := Vector2(sp.x, sp.z) - away.orthogonal() * 34.0
	var e := Vector2(sp.x, sp.z) + away.orthogonal() * 34.0
	var f := (e - a).normalized()
	var wbasis := Basis(Vector3(f.x, 0, f.y).cross(Vector3.UP), Vector3.UP, Vector3(f.x, 0, f.y) * -1.0)
	wb.add(_box(Vector3(2.2, 0.15, a.distance_to(e))), Transform3D(wbasis, Vector3((a.x + e.x) * 0.5, level + 0.45, (a.y + e.y) * 0.5)), wood)
	for k in int(a.distance_to(e) / 4.0) + 1:
		var q := a + f * k * 4.0
		for sd: float in [-1.0, 1.0]:
			var pq := q + f.orthogonal() * sd * 1.0
			wb.add(_box(Vector3(0.15, 1.6, 0.15)), Transform3D(Basis(), Vector3(pq.x, level - 0.3, pq.y)), wood)
	wb.build(self, "Boardwalk", 1500.0)
	views["spa"] = [sp + Vector3(-away.x * 70.0, 10.0, -away.y * 70.0) + Vector3(away.y, 0.0, -away.x) * 40.0, Vector3(sp.x, level, sp.z)]


# --- Cracks, barriers, the old road ----------------------------------------------------------------

func _cracks() -> void:
	var streets: Array = t.get("streets", [])
	var void_c := Color(0.02, 0.018, 0.016)
	var edge_c := Color(0.2, 0.15, 0.11)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var red := _mat(Color(0.78, 0.1, 0.08), 0.6)
	var white := _mat(Color(0.93, 0.93, 0.9), 0.6)
	var b := Landmarks.Batch.new(200.0)
	for line: PackedVector3Array in t.get("cracks", []):
		var prev: Array = []
		var last_barrier := -99
		for k in line.size():
			var q := line[k]
			var on_road := gen.road_distance(q.x, q.z) < 5.6
			if on_road:
				prev = []
				continue
			var y := gen.height_at(q.x, q.z) + 0.05
			var near_street := false
			for sl: PackedVector3Array in streets:
				for sp in sl:
					if absf(sp.x - q.x) < 4.6 and absf(sp.z - q.z) < 4.6:
						y = maxf(y, sp.y + 0.08)
						near_street = true
			var a := line[maxi(k - 1, 0)]
			var c := line[mini(k + 1, line.size() - 1)]
			var f := Vector3(c.x - a.x, 0.0, c.z - a.z).normalized()
			var right := f.cross(Vector3.UP)
			var w := q.y
			var row := [Vector3(q.x, y, q.z) - right * (w * 0.5 + 0.45), Vector3(q.x, y + 0.01, q.z) - right * w * 0.5,
				Vector3(q.x, y + 0.01, q.z) + right * w * 0.5, Vector3(q.x, y, q.z) + right * (w * 0.5 + 0.45)]
			if not prev.is_empty():
				for i in 3:
					var col := void_c if i == 1 else edge_c
					_tri(st, [[prev[i], Vector2.ZERO, Vector2.ZERO, col], [prev[i + 1], Vector2.ZERO, Vector2.ZERO, col], [row[i], Vector2.ZERO, Vector2.ZERO, col]], Vector3.UP)
					_tri(st, [[prev[i + 1], Vector2.ZERO, Vector2.ZERO, col], [row[i + 1], Vector2.ZERO, Vector2.ZERO, col], [row[i], Vector2.ZERO, Vector2.ZERO, col]], Vector3.UP)
			prev = row
			# Striped barriers where the crack cuts a street.
			if near_street and k - last_barrier > 6:
				last_barrier = k
				for sd: float in [-1.0, 1.0]:
					var bp := Vector3(q.x, y, q.z) + right * sd * (w * 0.5 + 1.4)
					_barrier(b, bp, f, red, white)
				if not views.has("cracks"):
					views["cracks"] = [Vector3(q.x, y, q.z) + right * 10.0 + f * 9.0 + Vector3.UP * 11.0, Vector3(q.x, y, q.z)]
	var mi := MeshInstance3D.new()
	mi.name = "Cracks"
	mi.mesh = st.commit()
	mi.material_override = _vc
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 900.0
	add_child(mi)
	# Cones at the steel plates on the road.
	var ri := gen.road_index("harbour")
	if ri >= 0:
		var rd := gen.roads[ri]
		var orange := _mat(Color(0.95, 0.38, 0.08), 0.6)
		for s: float in t.get("plates", []):
			for ds: float in [-2.6, 2.6]:
				var c := rd.sample(s + ds)
				var tg := rd.sample(s + ds + 1.0) - rd.sample(s + ds - 1.0)
				var right := Vector3(tg.x, 0.0, tg.z).normalized().cross(Vector3.UP)
				for sd: float in [-1.0, 1.0]:
					var p := c + right * sd * 4.1 + Vector3.UP * 0.05
					b.add(_cyl(0.04, 0.17, 0.62, 10), Transform3D(Basis(), p + Vector3.UP * 0.31), orange)
					b.add(_cyl(0.11, 0.135, 0.1, 10), Transform3D(Basis(), p + Vector3.UP * 0.36), white)
					b.add(_box(Vector3(0.36, 0.04, 0.36)), Transform3D(Basis(), p + Vector3.UP * 0.02), _mat(Color(0.1, 0.1, 0.1), 0.8))
			if not views.has("plate"):
				var c := rd.sample(s - 18.0)
				views["plate"] = [c + Vector3.UP * 1.8, rd.sample(s + 4.0) + Vector3.UP * 0.3]
	b.build(self, "Barriers", 700.0)


## A red-and-white striped barrier board on two legs, across `f`.
func _barrier(b: Landmarks.Batch, at: Vector3, f: Vector3, red: Material, white: Material) -> void:
	var right := f.cross(Vector3.UP)
	var basis := Basis(right, Vector3.UP, -f)
	for sd: float in [-1.0, 1.0]:
		b.add(_box(Vector3(0.06, 1.0, 0.06)), Transform3D(Basis(), at + right * sd * 1.3 + Vector3.UP * 0.5), white)
	for i in 6:
		var x := -1.375 + i * 0.55
		b.add(_box(Vector3(0.55, 0.25, 0.04)), Transform3D(basis, at + right * (x + 0.275) + Vector3.UP * 0.92), red if i % 2 == 0 else white)


## The old asphalt into the lava, closed with a barrier.
func _old_road() -> void:
	var mat := _road_mat(9.2)
	var red := _mat(Color(0.78, 0.1, 0.08), 0.6)
	var white := _mat(Color(0.93, 0.93, 0.9), 0.6)
	var b := Landmarks.Batch.new()
	var i := 0
	for pts: PackedVector3Array in t.get("stubs", []):
		var lifted := PackedVector3Array()
		for p in pts:
			lifted.append(p + Vector3.UP * 0.03)
		_ribbon(lifted, 4.6, mat, "OldRoad_%d" % i)
		# Barrier where it leaves today's road (the far end is under the lava).
		var k := 8 if i == 0 else pts.size() - 9
		var f := (pts[k + 1] - pts[k - 1])
		f = Vector3(f.x, 0.0, f.z).normalized()
		var right := f.cross(Vector3.UP)
		for sd: float in [-1.0, 1.0]:
			_barrier(b, pts[k] + right * sd * 1.6 + Vector3.UP * 0.05, f, red, white)
		if i == 0:
			var far := pts[pts.size() - 6]
			views["lobe"] = [pts[maxi(k - 6, 0)] + Vector3.UP * 2.2 - right * 3.0, far + Vector3.UP * 1.5]
		i += 1
	b.build(self, "OldRoadBarriers", 800.0)


func _sounds() -> void:
	for c: Dictionary in t.get("cones", []):
		if bool(c.active):
			dress._loop3d(Synth.get_stream("lava"), c.pos + Vector3.UP * 5.0, 70.0, 1100.0, 6.0 if bool(c.main) else 2.0)
	var pl: Dictionary = t.get("plant", {})
	if not pl.is_empty():
		dress._loop3d(Synth.get_stream("steam"), (pl.pos as Vector3) + Vector3.UP * 6.0, 45.0, 650.0, 2.0)
	var hb: Dictionary = t.get("harbour", {})
	if not hb.is_empty():
		var q: PackedVector3Array = hb.quay
		dress._loop3d(load("res://assets/audio/amb_lake.ogg"), q[q.size() / 2] + Vector3(0.0, 1.0, 20.0), 25.0, 260.0, -2.0)
	var ri: int = gen.features.get("town_river", -1)
	if ri >= 0:
		var flow: PackedVector3Array = gen.features.lava[ri]
		dress._loop3d(Synth.get_stream("steam"), flow[flow.size() - 1] + Vector3.UP * 3.0, 50.0, 700.0, 4.0)
