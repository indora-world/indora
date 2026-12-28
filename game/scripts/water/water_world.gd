# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name WaterWorld
extends Node3D
## Everything on the water of a map: the whitewater river with its bridges,
## boulders and gates, the buoys and finish arch on the lake, other crews in
## their boats, ducks and other silliness. Part of the world, so road riders see
## it too. The still things are built with the map (setup, on its thread), the
## moving ones when it is shown.

const RIVER_SHADER := preload("res://shaders/river.gdshader")
const FALL_SHADER := preload("res://shaders/waterfall.gdshader")
const BUOY_SHADER := preload("res://shaders/buoy.gdshader")
const MASONRY_SHADER := preload("res://shaders/masonry.gdshader")
const STONE_GRAIN := preload("res://assets/textures/rock_alpine/Color.jpg")
const TOYS := "res://assets/water/"
const ANIMATE_WITHIN := 150.0     # crews further from the camera only float
const SHORE_REACH := 220.0        # a cyclist on the bank turns round this far from where they start
const SHORE_LANE := 2.0           # metres right of the centre line, so half the width of that turn
const SHORE_TURN := 2.5           # m/s in the turn

var gen: WorldGen
var builder: WorldBuilder
var night := false:
	set(value):
		night = value
		if _river_mat:
			_river_mat.set_shader_parameter("day", 0.0 if value else 1.0)
var _river_mat: ShaderMaterial
var _mist: CPUParticles3D
var player: Node3D             # the player's boat, when on the water

var _rocks: Array[Dictionary] = []   # boulders in the river: {d, lat, size}
var _rock_cells := {}             # Vector2i -> boulders there: {at, r}
var _crews: Array[Dictionary] = []   # other boats: {node, route, d, pace, lane, home, rate}
var _floaters: Array[Dictionary] = []  # what a boat steers round: {node, r}
var _ducks: Array[Dictionary] = []
var _drifters: Array[Dictionary] = []  # toys that bob and turn: {node, at, turn, spin, phase}
var _shore: Array[Dictionary] = []     # cyclists on the bank, for boat rides
var _sounds: Array[AudioStreamPlayer3D] = []
var _rng := RandomNumberGenerator.new()
var _t := 0.0
var _finish := Vector3.INF
var _finish_dir := Vector3.FORWARD


func setup(world: WorldGen, wb: WorldBuilder, rock_meshes: Array[Mesh]) -> void:
	gen = world
	builder = wb
	_rng.seed = 5150
	if gen.river != null:
		_place_rocks(rock_meshes)
		_river_mesh()
		_source_fall()
		_bridges()
		_gates()
		_start_camp()
		_finish_arch()
	_buoys()


func _ready() -> void:
	if gen == null:
		return
	_boats()
	_ducks_and_toys()
	_river_sounds()


# --- The river ----------------------------------------------------------------------

## Boulders between the lines the boats take, and a rough edge along both banks.
func _place_rocks(meshes: Array[Mesh]) -> void:
	if meshes.is_empty():
		return
	var river := gen.river
	var items: Array = []
	for m in meshes:
		items.append([])
	var end := (river.mouth - 4) * Waterway.STEP
	var d := 6.0
	while d < end:
		var wild := river.wild_at(d)
		for side: float in [-1.0, 1.0]:      # the banks
			for n in 2:
				if _rng.randf() < 0.7:
					_rock(meshes, items, d + _rng.randf_range(-2.5, 2.5), side * (river.half + _rng.randf_range(-0.2, 1.8 + n * 1.6)), _rng.randf_range(0.7, 2.4) / (1.0 + n), false)
		if wild > 0.3 and _rng.randf() < 0.35 + wild * 0.6:
			var away := -signf(river.weave(d + 3.0))
			if away == 0.0:
				away = 1.0 if _rng.randf() < 0.5 else -1.0
			var lat := away * river.half * _rng.randf_range(0.3, 0.78)
			_rock(meshes, items, d, lat, _rng.randf_range(1.7, 3.4), true)
		d += 5.0
	for k in meshes.size():
		builder._add_multimesh(self, meshes[k], items[k], 1400.0, true)


func _rock(meshes: Array[Mesh], items: Array, d: float, lat: float, size: float, foams: bool) -> void:
	var river := gen.river
	var x := clampf(d / Waterway.STEP, 0.0, river.points.size() - 1.001)
	var i := int(x)
	var k := _rng.randi() % (mini(3, meshes.size()) if foams else meshes.size())    # round boulders in the stream
	var bb := meshes[k].get_aabb()
	var radius := size * maxf(bb.size.x, bb.size.z) * 0.5
	if foams:      # the line the boats take stays open, a raft's width and more
		var line := river.weave(d)
		var side := 1.0 if lat >= line else -1.0
		var clear := radius + 2.2
		for off: float in [-3.0, 0.0, 3.0]:
			if side * (lat - river.weave(d + off)) < clear:
				lat = river.weave(d + off) + side * clear
		if absf(lat) > river.half - 0.6:
			return
	var c := river.points[i].lerp(river.points[i + 1], x - i) + river.right_at(i) * lat
	var basis := Basis(Vector3.UP, _rng.randf() * TAU) * Basis(Vector3.RIGHT, _rng.randf_range(-0.3, 0.3))
	var low := maxf(c.y, gen.height_at(c.x, c.z)) if not foams else c.y
	var tall := size * _rng.randf_range(0.8, 1.25)
	c.y = low - tall * (bb.position.y + bb.size.y * 0.28)
	var shade := _rng.randf_range(0.5, 0.82)      # wet stone
	(items[k] as Array).append([Transform3D(basis * Basis.from_scale(Vector3(size, tall, size)), c), Color(shade, shade, shade)])
	if foams:
		_rocks.append({d = d, lat = lat, size = size})
		var cell := Vector2i(floori(c.x / 30.0), floori(c.z / 30.0))
		if not _rock_cells.has(cell):
			_rock_cells[cell] = []
		(_rock_cells[cell] as Array).append({at = c, r = radius})


## Cell walls in a noise: the lace that foam makes on moving water.
func _foam_lace() -> NoiseTexture2D:
	var t := builder._make_noise(0.04, false, 512)
	var n := t.noise as FastNoiseLite
	n.noise_type = FastNoiseLite.TYPE_CELLULAR
	n.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	n.fractal_octaves = 2
	t.invert = true
	return t


func _river_mesh() -> void:
	var river := gen.river
	var across := 9
	var step := 1.0
	var n := river.points.size()
	var total := (n - 1) * Waterway.STEP
	var count := int(total / step) + 1
	var foam := PackedFloat32Array()
	foam.resize(count * across)
	var width := river.half + 0.9
	for r: Dictionary in _rocks:
		for i in range(maxi(0, int((float(r.d) - 1.5) / step)), mini(count, int((float(r.d) + 9.0) / step))):
			var down := i * step - float(r.d)
			for j in across:
				var lat := (-1.0 + 2.0 * j / (across - 1)) * width
				var spread := 0.9 + float(r.size) * 0.55 + maxf(down, 0.0) * 0.18
				var f := (1.0 - maxf(down, 0.0) / 9.0) * (1.0 - smoothstep(spread * 0.5, spread, absf(lat - float(r.lat))))
				foam[i * across + j] = maxf(foam[i * across + j], f)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in count:
		var d := minf(i * step, total)
		var x := d / Waterway.STEP
		var k := mini(int(x), n - 2)
		var t := x - k
		var c := river.points[k].lerp(river.points[k + 1], t)
		var right := river.right_at(k).lerp(river.right_at(k + 1), t).normalized()
		var wild := lerpf(river.wild[k], river.wild[k + 1], t)
		var alpha := smoothstep(0.0, 9.0, (n - 1) - x)
		for j in across:
			var u := -1.0 + 2.0 * j / (across - 1)
			var p := c + right * u * width
			p.y = maxf(c.y, 0.03) + 0.01
			st.set_color(Color(wild, alpha, foam[i * across + j]))
			st.set_uv(Vector2(u, d))
			st.set_normal(Vector3.UP)
			st.add_vertex(p)
	for i in count - 1:
		for j in across - 1:
			var a := i * across + j
			for v: int in [a, a + 1, a + across, a + 1, a + across + 1, a + across]:
				st.add_index(v)
	st.generate_tangents()
	var mat := ShaderMaterial.new()
	mat.shader = RIVER_SHADER
	mat.set_shader_parameter("normal_a", builder._make_noise(0.03, true, 512))
	mat.set_shader_parameter("normal_b", builder._make_noise(0.06, true, 512))
	mat.set_shader_parameter("noise_tex", builder.noise_tex)
	mat.set_shader_parameter("foam_tex", _foam_lace())
	_river_mat = mat
	if gen.map == WorldStyle.FANTASY:
		mat.set_shader_parameter("shallow_col", Color(0.16, 0.55, 0.55))
		mat.set_shader_parameter("deep_col", Color(0.04, 0.09, 0.2))
		mat.set_shader_parameter("magic", 1.0)
	elif gen.map == WorldStyle.VOLCANO:    # glacier melt: milky turquoise
		mat.set_shader_parameter("shallow_col", Color(0.42, 0.66, 0.68))
		mat.set_shader_parameter("deep_col", Color(0.1, 0.33, 0.4))
	var mi := MeshInstance3D.new()
	mi.name = "River"
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


## A fall tumbling down the slope into the top of the river.
func _source_fall() -> void:
	var river := gen.river
	var top := river.points[0]
	var up := (river.points[0] - river.points[3])
	up = Vector3(up.x, 0.0, up.z).normalized()
	var right := up.cross(Vector3.UP)
	var line := PackedVector3Array([top + Vector3.UP * 0.05])
	for i in range(1, 36):
		var p := top + up * i * 1.0
		p.y = maxf(line[i - 1].y, gen.height_at(p.x, p.z) + 0.35)
		line.append(p)
		if p.y > top.y + 13.0:
			break
	while line.size() > 2 and line[line.size() - 1].y - line[line.size() - 2].y < 0.05 and line[line.size() - 1].y < top.y + 2.0:
		line.remove_at(line.size() - 1)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := line.size()
	for i in n:
		var k := 1.0 - float(i) / (n - 1)      # 1 at the river, 0 at the lip
		for j in 2:
			st.set_uv(Vector2(j, 1.0 - float(i) / (n - 1)))
			st.set_normal(Vector3.UP)
			st.add_vertex(line[n - 1 - i] + right * (j - 0.5) * river.half * lerpf(0.8, 1.6, 1.0 - k))
	for i in n - 1:
		var a := i * 2
		for v: int in [a, a + 1, a + 2, a + 1, a + 3, a + 2]:
			st.add_index(v)
	var mat := ShaderMaterial.new()
	mat.shader = FALL_SHADER
	mat.set_shader_parameter("noise_tex", builder.noise_tex)
	mat.set_shader_parameter("speed", 0.75)
	mat.set_shader_parameter("length_m", float(n) * 2.0)
	mat.set_shader_parameter("fade_from", 1.6)
	var mi := MeshInstance3D.new()
	mi.name = "SourceFall"
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_mist = _fall_mist(top + Vector3(0.0, 0.5, 0.0) + up * 1.5, river.half * 1.3)
	_mist.visible = not BoatWake.lean


## Spray hanging over where the fall lands: soft grey-white puffs that rise and thin out.
func _fall_mist(at: Vector3, width: float) -> CPUParticles3D:
	var glow := Gradient.new()
	glow.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0)])
	glow.offsets = PackedFloat32Array([0.0, 1.0])
	var blob := GradientTexture2D.new()
	blob.gradient = glow
	blob.fill = GradientTexture2D.FILL_RADIAL
	blob.fill_from = Vector2(0.5, 0.5)
	blob.fill_to = Vector2(1.0, 0.5)
	blob.width = 64
	blob.height = 64
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.vertex_color_use_as_albedo = true
	m.albedo_texture = blob
	m.disable_fog = false
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	quad.material = m
	var p := CPUParticles3D.new()
	p.name = "FallMist"
	p.mesh = quad
	Emitters.set_amount(p, 26)
	p.lifetime = 4.5
	p.position = at
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = Vector3(width, 0.2, 2.2)
	p.direction = Vector3.UP
	p.spread = 25.0
	p.initial_velocity_min = 0.4
	p.initial_velocity_max = 1.1
	p.gravity = Vector3(0.0, 0.05, 0.0)
	p.scale_amount_min = 4.0
	p.scale_amount_max = 8.0
	var fade := Gradient.new()
	fade.colors = PackedColorArray([Color(0.93, 0.97, 1.0, 0.0), Color(0.93, 0.97, 1.0, 0.16), Color(0.93, 0.97, 1.0, 0.0)])
	fade.offsets = PackedFloat32Array([0.0, 0.3, 1.0])
	p.color_ramp = fade
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.preprocess = 4.5
	add_child(p)
	return p


## The Low preset leaves out the mist and the droplets.
func set_lean(lean: bool) -> void:
	if _mist:
		_mist.visible = not lean


static func _mat(col: Color, rough := 0.8, metal := 0.0) -> Material:
	return ActorMaterial.from_standard(BoatAvatar._mat(col, rough, metal))


func _masonry(col: Color, block: Vector2) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = MASONRY_SHADER
	m.set_shader_parameter("stone_col", col)
	m.set_shader_parameter("block", block)
	m.set_shader_parameter("grain", STONE_GRAIN)
	return m


## Where a road or trail crosses: a deck under it, parapets, abutments and an arch.
func _bridges() -> void:
	var river := gen.river
	var basalt := gen.map == WorldStyle.VOLCANO
	var stone := _masonry(Color(0.3, 0.29, 0.29) if basalt else Color(0.5, 0.45, 0.37), Vector2(0.52, 0.24))
	var cap := _masonry(Color(0.46, 0.45, 0.43) if basalt else Color(0.66, 0.62, 0.54), Vector2(0.9, 0.3))
	var wood := _mat(Color(0.36, 0.25, 0.16), 0.9)
	for c: Dictionary in river.crossings:
		var rd := gen.roads[int(c.road)]
		var trail := rd.surface == RidePhysics.SURFACE_TRAIL
		var s: float = c.s
		var from := s
		var to := s
		while s - from < 45.0 and river.near(rd.sample(from).x, rd.sample(from).z, 2.0):
			from -= 1.0
		while to - s < 45.0 and river.near(rd.sample(to).x, rd.sample(to).z, 2.0):
			to += 1.0
		from -= 2.5
		to += 2.5
		var b := Landmarks.Batch.new()
		var half := rd.half_width + 0.55
		var n := maxi(2, int(ceil((to - from) / 1.6)))
		var piece := (to - from) / n
		for i in n:
			var a := from + piece * i
			var p := rd.sample(a + piece * 0.5)
			var f := rd.sample(a + piece) - rd.sample(a)
			var flat := Vector3(f.x, 0.0, f.z).normalized()
			var basis := Basis.looking_at(f.normalized(), Vector3.UP)
			var right := flat.cross(Vector3.UP)
			b.add(Landmarks._box(Vector3(half * 2.0 + 0.5, 0.45, piece + 0.15)), Transform3D(basis, p + Vector3.DOWN * 0.36), wood if trail else stone)
			var t := float(i + 0.5) / n
			var sag := 2.0 * pow(2.0 * t - 1.0, 2.0) + 0.45      # the arch below the deck
			if not trail:
				b.add(Landmarks._box(Vector3(half * 2.0, 0.34, piece + 0.5)), Transform3D(basis, p + Vector3.DOWN * (0.58 + sag)), stone)
			for side: float in [-1.0, 1.0]:
				var edge := p + right * side * half
				if trail:
					b.add(Landmarks._cyl(0.07, 0.07, 1.0), Transform3D(Basis(), edge + Vector3.UP * 0.4), wood)
					b.add(Landmarks._box(Vector3(0.08, 0.1, piece + 0.1)), Transform3D(basis, edge + Vector3.UP * 0.86), wood)
				else:
					b.add(Landmarks._box(Vector3(0.32, 0.72, piece + 0.1)), Transform3D(basis, edge + Vector3.UP * 0.18), stone)
					b.add(Landmarks._box(Vector3(0.44, 0.12, piece + 0.12)), Transform3D(basis, edge + Vector3.UP * 0.6), cap)
					# Spandrel between deck and arch.
					b.add(Landmarks._box(Vector3(0.28, sag, piece + 0.3)), Transform3D(basis, edge - right * side * 0.2 + Vector3.DOWN * (0.45 + sag * 0.5)), stone)
		for at: float in [from, to]:        # abutments down into the ground
			var p := rd.sample(at)
			var f := rd.sample(at + 1.0) - rd.sample(at - 1.0)
			var basis := Basis.looking_at(Vector3(f.x, 0.0, f.z).normalized(), Vector3.UP)
			b.add(Landmarks._box(Vector3(half * 2.0 + 0.9, 5.5, 2.6)), Transform3D(basis, p + Vector3.DOWN * 3.25), stone)
		b.build(self, "Bridge", 1600.0)


## Slalom gates hung over the wild water.
func _gates() -> void:
	var river := gen.river
	var b := Landmarks.Batch.new()
	var wire := _mat(Color(0.12, 0.12, 0.13), 0.5, 0.6)
	var post := _mat(Color(0.34, 0.24, 0.15), 0.9)
	var white := _mat(Color(0.93, 0.93, 0.9), 0.5)
	var green := _mat(Color(0.05, 0.55, 0.25), 0.5)
	var red := _mat(Color(0.85, 0.1, 0.08), 0.5)
	var end := (river.mouth - 12) * Waterway.STEP
	var at := [0.2, 0.4, 0.58, 0.76]
	for k in at.size():
		var d: float = float(at[k]) * end
		if river.crossings.any(func(c: Dictionary) -> bool: return absf(int(c.i) * Waterway.STEP - d) < 16.0):
			d += 22.0
		var i := int(d / Waterway.STEP)
		var c := river.points[i]
		var right := river.right_at(i)
		var across := Basis(right, Vector3.UP, right.cross(Vector3.UP))
		var span := river.half + 1.4
		var high := c.y + 4.6
		for side: float in [-1.0, 1.0]:
			var p := c + right * side * span
			var foot := minf(gen.height_at(p.x, p.z), high - 3.0)
			b.add(Landmarks._cyl(0.09, 0.12, high + 0.2 - foot), Transform3D(Basis(), Vector3(p.x, (high + 0.2 + foot) * 0.5, p.z)), post)
		b.add(Landmarks._box(Vector3(span * 2.0, 0.009, 0.009)), Transform3D(across, c + Vector3.UP * 4.5), wire)
		var colour := red if k % 2 == 1 else green
		for side: float in [-1.0, 1.0]:
			var p := c + right * (river.weave(d) + side * 1.7)
			b.add(Landmarks._box(Vector3(0.012, 2.0, 0.012)), Transform3D(Basis(), p + Vector3.UP * 3.5), wire)
			for q in 8:
				b.add(Landmarks._cyl(0.06, 0.06, 0.18), Transform3D(Basis(), p + Vector3.UP * (2.45 - q * 0.18)), colour if q % 2 == 0 else white)
	b.build(self, "Gates", 700.0)


## Where a run starts: an inflatable arch over the first metres, bunting a little
## further down, and boats pulled up on the banks.
func _start_camp() -> void:
	var river := gen.river
	var at := WaterRoute.START_AT + 10.0
	var k := clampf(at / Waterway.STEP, 0.0, river.points.size() - 1.001)
	var i := int(k)
	var c := river.points[i].lerp(river.points[i + 1], k - i)
	var right := river.right_at(i)
	var along := right.cross(Vector3.UP)       # downstream (the other way round when mirrored)
	var green := _mat(Color(0.06, 0.62, 0.3), 0.35)
	var white := _mat(Color(0.95, 0.94, 0.9), 0.35)
	var b := Landmarks.Batch.new()
	var r := river.half + 0.9
	var n := 22
	for q in n:
		var a0 := PI * q / n
		var a1 := PI * (q + 1) / n
		var p0 := c + right * cos(a0) * r + Vector3.UP * (0.6 + sin(a0) * r * 0.7)
		var p1 := c + right * cos(a1) * r + Vector3.UP * (0.6 + sin(a1) * r * 0.7)
		var seg := p1 - p0
		b.add(Landmarks._cyl(0.46, 0.46, seg.length() + 0.12, 12), Transform3D(Basis(Quaternion(Vector3.UP, seg.normalized())), (p0 + p1) * 0.5), green if q % 2 == 0 else white)
	for side: float in [-1.0, 1.0]:
		b.add(Landmarks._cyl(0.85, 0.95, 1.6, 14), Transform3D(Basis(), c + right * side * r + Vector3.UP * 0.3), green)
	var across := Basis(right, Vector3.UP, along)
	b.add(Landmarks._box(Vector3(r * 1.25, 0.95, 0.05)), Transform3D(across, c + Vector3.UP * (0.6 + r * 0.7 - 1.15)), green)
	b.build(self, "StartArch", 900.0)
	for face: float in [0.0, PI]:       # the word on both sides of the banner
		var word := Label3D.new()
		word.text = "START"
		word.font_size = 160
		word.pixel_size = 0.0048
		word.outline_size = 0
		word.modulate = Color(0.97, 0.97, 0.94)
		word.shaded = false
		word.double_sided = false
		word.position = c + Vector3.UP * (0.6 + r * 0.7 - 1.15) + along * 0.04 * cos(face)
		word.basis = across * Basis(Vector3.UP, face)
		add_child(word)
	_bunting(WaterRoute.START_AT + 34.0)
	_bunting(WaterRoute.START_AT + 62.0)
	# Boats waiting on the banks.
	var specs := [[BoatAvatar.KAYAK, 1.0, 2.0], [BoatAvatar.KAYAK, 1.0, 5.0], [BoatAvatar.CANOE, 1.0, 9.0],
		[BoatAvatar.RAFT, -1.0, 4.0], [BoatAvatar.KAYAK, -1.0, 9.0]]
	for spec: Array in specs:
		_beached(str(spec[0]), float(spec[1]), WaterRoute.START_AT + float(spec[2]))


## A line of pennants over the river between two posts.
func _bunting(d: float) -> void:
	var river := gen.river
	var k := clampf(d / Waterway.STEP, 0.0, river.points.size() - 1.001)
	var i := int(k)
	var c := river.points[i].lerp(river.points[i + 1], k - i)
	var right := river.right_at(i)
	var along := right.cross(Vector3.UP)
	var across := Basis(right, Vector3.UP, along)
	var span := river.half + 1.0
	var post := _mat(Color(0.34, 0.24, 0.15), 0.9)
	var cord := _mat(Color(0.12, 0.12, 0.13), 0.6)
	var cols := [_mat(Color(0.86, 0.1, 0.07), 0.6), _mat(Color(0.98, 0.78, 0.06), 0.6), _mat(Color(0.1, 0.45, 0.85), 0.6),
		_mat(Color(0.95, 0.94, 0.9), 0.6), _mat(Color(0.06, 0.62, 0.3), 0.6)]
	var b := Landmarks.Batch.new()
	var high := 4.6
	for side: float in [-1.0, 1.0]:
		var p := c + right * side * span
		var foot := minf(gen.height_at(p.x, p.z), c.y)
		b.add(Landmarks._cyl(0.08, 0.11, high + 0.3 + (c.y - foot), 8), Transform3D(Basis(), Vector3(p.x, (foot + c.y + high + 0.3) * 0.5 + 0.0, p.z)), post)
	var flags := 26
	var last := Vector3.INF
	for q in flags + 1:
		var t := float(q) / flags
		var p := c + right * (t * 2.0 - 1.0) * span + Vector3.UP * (high - 1.0 * (1.0 - pow(2.0 * t - 1.0, 2.0)))
		if last != Vector3.INF:
			var seg := p - last
			b.add(Landmarks._cyl(0.012, 0.012, seg.length(), 4), Transform3D(Basis(Quaternion(Vector3.UP, seg.normalized())), (p + last) * 0.5), cord)
		last = p
		if q < flags:
			var mid := c + right * ((t + 0.5 / flags) * 2.0 - 1.0) * span
			mid.y = c.y + high - 1.0 * (1.0 - pow(2.0 * (t + 0.5 / flags) - 1.0, 2.0)) - 0.24
			b.add(Landmarks._box(Vector3(0.3, 0.3, 0.012)), Transform3D(across * Basis(Vector3.BACK, PI / 4.0), mid), cols[q % cols.size()])
	b.build(self, "Bunting", 600.0)


## A boat lying on the gravel beside the river, bow downstream.
func _beached(kind: String, side: float, d: float) -> void:
	var river := gen.river
	var k := clampf(d / Waterway.STEP, 0.0, river.points.size() - 1.001)
	var i := int(k)
	var c := river.points[i].lerp(river.points[i + 1], k - i)
	var right := river.right_at(i)
	var along := right.cross(Vector3.UP)
	var long: float = {BoatAvatar.KAYAK: 3.7, BoatAvatar.CANOE: 4.2, BoatAvatar.RAFT: 4.6}[kind]
	var lat := river.half + (3.0 if kind == BoatAvatar.RAFT else 2.2) + _rng.randf() * 0.6
	var at := c + right * side * lat
	var bow := at - along * long * 0.5
	var stern := at + along * long * 0.5
	var y_bow := gen.height_at(bow.x, bow.z)
	var y_stern := gen.height_at(stern.x, stern.z)
	var dir := Vector3(stern.x - bow.x, y_stern - y_bow, stern.z - bow.z).normalized()      # towards the stern
	var hull := (load("res://assets/boats/%s.glb" % kind) as PackedScene).instantiate() as Node3D
	ActorMaterial.convert_tree(hull)
	var holder := Node3D.new()
	holder.add_child(hull)
	add_child(holder)
	var yaw := Basis(Vector3.UP, _rng.randf_range(-0.12, 0.12))
	holder.global_transform = Transform3D(yaw * Basis.looking_at(-dir, Vector3.UP), Vector3(at.x, (y_bow + y_stern) * 0.5 + 0.08, at.z))
	if kind == BoatAvatar.CANOE:      # turned over, as it is left
		hull.rotation.z = PI
		hull.position.y = 0.5


## The inflatable arch on the lake where a river run ends.
func _finish_arch() -> void:
	var course := WaterRoute.lake_course(gen)
	var loop: PackedVector3Array = course.loop
	var at := int(course.line)
	_finish = loop[at]
	_finish_dir = loop[(at + 6) % loop.size()] - loop[(at + loop.size() - 6) % loop.size()]
	_finish_dir = Vector3(_finish_dir.x, 0.0, _finish_dir.z).normalized()
	var right := _finish_dir.cross(Vector3.UP)
	var red := _mat(Color(0.86, 0.1, 0.07), 0.35)
	var white := _mat(Color(0.95, 0.94, 0.9), 0.35)
	var b := Landmarks.Batch.new()
	var r := 6.5
	var n := 22
	for i in n:
		var a0 := PI * i / n
		var a1 := PI * (i + 1) / n
		var p0 := _finish + right * cos(a0) * r + Vector3.UP * sin(a0) * r * 0.8
		var p1 := _finish + right * cos(a1) * r + Vector3.UP * sin(a1) * r * 0.8
		var along := p1 - p0
		var basis := Basis(Quaternion(Vector3.UP, along.normalized()))
		b.add(Landmarks._cyl(0.46, 0.46, along.length() + 0.12, 12), Transform3D(basis, (p0 + p1) * 0.5), red if i % 2 == 0 else white)
	for side: float in [-1.0, 1.0]:
		b.add(Landmarks._cyl(0.85, 0.95, 0.5, 14), Transform3D(Basis(), _finish + right * side * r + Vector3.UP * 0.1), red)
	var across := Basis(right, Vector3.UP, right.cross(Vector3.UP))
	for q in 16:        # a chequered banner under the arch
		for row in 2:
			b.add(Landmarks._box(Vector3(0.4, 0.34, 0.04)), Transform3D(across, _finish + right * (q - 7.5) * 0.4 + Vector3.UP * (r * 0.8 - 1.1 - row * 0.34)),
				white if (q + row) % 2 == 0 else _mat(Color(0.06, 0.06, 0.07), 0.6))
	b.build(self, "FinishArch", 1800.0)


func _buoys() -> void:
	var sides: Array = [[], []]
	var lines: Array = [[WaterRoute.buoy_line(gen), 30.0, 8.0]]
	if gen.river != null:       # the lane from the river mouth to the finish
		var line: PackedVector3Array = WaterRoute.lake_course(gen).lead
		var lane := PackedVector3Array()
		var start := (gen.river.mouth * Waterway.STEP + 16.0 - WaterRoute.START_AT) / 2.0
		for i in range(int(start), line.size() - 2):
			lane.append(line[i])
		if lane.size() > 8:
			lines.append([lane, 18.0, 6.5])
	for spec: Array in lines:
		var pts: PackedVector3Array = spec[0]
		var gap: float = spec[1]
		var gone := gap * 0.5
		for i in range(1, pts.size()):
			var step := pts[i] - pts[i - 1]
			gone += step.length()
			if gone < gap:
				continue
			gone = 0.0
			var right := Vector3(step.x, 0.0, step.z).normalized().cross(Vector3.UP)
			for k in 2:
				var p := pts[i] + right * float(spec[2]) * (1.0 if k == 0 else -1.0)
				if gen.lake_distance(p.x, p.z) < 0.97:
					(sides[k] as Array).append(Transform3D(Basis(), Vector3(p.x, WorldGen.WATER_LEVEL, p.z)))
	var mesh := _buoy_mesh()
	for k in 2:
		var items: Array = sides[k]
		if items.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = mesh
		mm.instance_count = items.size()
		for i in items.size():
			mm.set_instance_transform(i, items[i])
		var mat := ShaderMaterial.new()
		mat.shader = BUOY_SHADER
		mat.set_shader_parameter("col", Color(1.0, 0.26, 0.03) if k == 0 else Color(1.0, 0.8, 0.05))
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Buoys"
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.visibility_range_end = 1600.0
		add_child(mmi)


static func _buoy_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var body := SphereMesh.new()
	body.radius = 0.48
	body.height = 0.85
	body.radial_segments = 14
	body.rings = 7
	var neck := CylinderMesh.new()
	neck.top_radius = 0.09
	neck.bottom_radius = 0.22
	neck.height = 0.6
	neck.radial_segments = 10
	neck.rings = 1
	st.append_from(body, 0, Transform3D(Basis(), Vector3(0, 0.2, 0)))
	st.append_from(neck, 0, Transform3D(Basis(), Vector3(0, 0.86, 0)))
	return st.commit()


# --- Other crews --------------------------------------------------------------------

func _boats() -> void:
	var buoys := WaterRoute.make_water(gen, "crew_lake", WaterRoute.BUOYS)
	var plan := [["kayak", 0.12, 2.4, 3.2], ["scull", 0.3, 3.5, -1.5], ["canoe", 0.45, 1.8, -3.0], ["kayak", 0.62, 2.9, -2.0], ["scull", 0.74, 3.3, 2.0], ["canoe", 0.86, 2.1, 2.5]]
	for spec: Array in plan:
		_add_crew(spec[0], buoys, buoys.length * float(spec[1]), spec[2], spec[3])
	if gen.river != null:
		var down := WaterRoute.make_water(gen, "crew_river", WaterRoute.RIVER, 1, 0)
		# Spaced along the run, so that someone is under way wherever a road looks on.
		var spread := [["raft", 0.12, 1.5, 0.0], ["kayak", 0.27, 2.2, -1.0], ["raft", 0.45, 1.3, 0.8], ["canoe", 0.6, 1.8, -0.8], ["raft", 0.74, 1.4, -0.4], ["kayak", 0.88, 2.0, 1.0]]
		for spec: Array in spread:
			_add_crew(spec[0], down, down.river_end * float(spec[1]), spec[2], spec[3])


func _add_crew(kind: String, route: WaterRoute, d: float, pace: float, home: float) -> void:
	var node := BoatAvatar.make(kind, _rng)
	add_child(node)
	var c := {node = node, route = route, d = d, pace = pace, lane = home, home = home, rate = {"raft": 24.0, "canoe": 27.0, "scull": 25.0}.get(kind, 34.0)}
	_crews.append(c)
	_floaters.append({node = node, r = {"raft": 2.2, "scull": 2.2}.get(kind, 1.6)})
	_move_crew(c, 0.0, null)


func _move_crew(c: Dictionary, delta: float, cam: Camera3D) -> void:
	var route: WaterRoute = c.route
	var node: BoatAvatar = c.node
	c.d = float(c.d) + (float(c.pace) + route.current_at(c.d)) * delta
	if not route.is_loop and float(c.d) > route.length - 2.0:     # carried back to the top, unseen
		var top := route.position(2.0)
		if cam == null or (cam.global_position.distance_to(node.global_position) > 90.0 and cam.global_position.distance_to(top) > 90.0):
			c.d = 2.0
		else:
			c.d = route.length - 2.0
	var fr := route.road_frame(c.d)
	var river := not route.is_loop and float(c.d) < route.river_end
	var most := (gen.river.half - 2.2) if river else 9.0
	var shift := give_way(node.global_position, fr[1], node)
	var want := clampf(float(c.lane) + shift if shift != 0.0 else float(c.home), -most, most)
	c.lane = move_toward(float(c.lane), want, delta * 1.4)
	var here: Vector3 = (fr[0] as Vector3) + (fr[2] as Vector3) * float(c.lane)
	node.global_transform = Transform3D(Basis.looking_at(fr[3], Vector3.UP), here)
	var near := cam != null and cam.global_position.distance_to(here) < ANIMATE_WITHIN
	node.current = route.current_at(c.d)
	node.animate(delta, c.rate, route.wild_at(c.d), night, near)


## Sideways metres a boat at `pos` heading `ahead` should move to pass what floats
## in front of it (+ = to the right); 0 when the way is clear.
func give_way(pos: Vector3, ahead: Vector3, me: Node3D) -> float:
	var right := ahead.cross(Vector3.UP)
	var shift := 0.0
	var worst := 0.0
	var all: Array = _floaters.duplicate()
	if player:
		all.append({node = player, r = 1.7})
	var cell := Vector2i(floori(pos.x / 30.0), floori(pos.z / 30.0))
	for a in range(-1, 2):
		for b in range(-1, 2):
			all.append_array(_rock_cells.get(cell + Vector2i(a, b), []))
	for f: Dictionary in all:
		var at: Vector3
		if f.has("node"):
			var node: Node3D = f.node
			if node == me or not node.visible:
				continue
			at = node.global_position
		else:
			at = f.at
		var rel := at - pos
		var along := rel.dot(ahead)
		var side := rel.dot(right)
		var need: float = float(f.r) + (1.3 if f.has("node") else 0.7)
		if along < -2.0 or along > 24.0 or absf(side) > need or absf(rel.y) > 3.0:
			continue
		var urgency := (need - absf(side)) * (1.0 - clampf(along / 30.0, 0.0, 1.0))
		if urgency > worst:
			worst = urgency
			shift = side - (need if side > 0.0 else -need)
	return shift


# --- Ducks and other silliness --------------------------------------------------------

func _toy(name_: String) -> Node3D:
	var node := (load(TOYS + name_ + ".glb") as PackedScene).instantiate() as Node3D
	ActorMaterial.convert_tree(node)
	return node


func _ducks_and_toys() -> void:
	# Duck families along the shore, and by the river mouth where the bread is.
	var homes: Array[Vector2] = []
	for a: float in [0.35, 1.9, 3.3, 4.6, 5.5]:
		homes.append(WaterRoute.on_lake(gen, a, 0.88))
	if gen.river != null:
		var m := gen.river.points[gen.river.mouth]
		homes.append(Vector2(m.x, m.z).lerp(Vector2(gen.lake_cx, gen.lake_cz), 0.12))
	for k in homes.size():
		var home := Vector3(homes[k].x, 0.0, homes[k].y)
		var mother := _toy("mallard")
		add_child(mother)
		var young: Array = []
		for i in (4 if k % 2 == 0 else 1):
			var d := _toy("duckling" if k % 2 == 0 else "mallard")
			add_child(d)
			young.append(d)
		var family := {home = home, mother = mother, young = young, at = home, phase = _rng.randf() * TAU, trail = [], flee = Vector3.ZERO}
		_ducks.append(family)
		_floaters.append({node = mother, r = 1.6})
		_move_ducks(family, 0.0)
		for i in young.size():
			(young[i] as Node3D).position = mother.position + Vector3(0.5 * (i + 1), 0, 0)
	# A giant rubber duck keeps watch.
	var big := _toy("rubber_duck")
	add_child(big)
	_drift(big, WaterRoute.on_lake(gen, 4.0, 0.42), -0.25, 0.015)
	_floaters.append({node = big, r = 3.2})
	# Someone lazing in an inflatable duck.
	var lazy := Node3D.new()
	add_child(lazy)
	var ring := _toy("duck_float")
	ring.position.y = -0.13
	lazy.add_child(ring)
	var idler := BoatAvatar.make(BoatAvatar.FLOAT, _rng)
	idler.position.y = 0.02
	lazy.add_child(idler)
	_drift(lazy, WaterRoute.on_lake(gen, 1.15, 0.8), 0.0, 0.06)
	_floaters.append({node = lazy, r = 1.4})
	# A dog that has taken a paddle board, and a sheep on a raft of logs.
	var board := Node3D.new()
	add_child(board)
	var deck := CapsuleMesh.new()
	deck.radius = 0.42
	deck.height = 3.0
	var sup := MeshInstance3D.new()
	sup.mesh = deck
	sup.material_override = _mat(Color(0.1, 0.62, 0.66), 0.35)
	sup.transform = Transform3D(Basis(Vector3.RIGHT, PI / 2.0).scaled(Vector3(1.0, 0.13, 1.0)), Vector3(0, 0.03, 0))
	board.add_child(sup)
	var dog := Figure.make("dog_calm", true)
	dog.position.y = 0.08
	board.add_child(dog)
	_drift(board, WaterRoute.on_lake(gen, 2.55, 0.8), 0.6, -0.05)
	_floaters.append({node = board, r = 1.8})
	var logs := _log_raft()
	add_child(logs)
	var sheep := Figure.make("sheep", true)
	sheep.position.y = 0.19
	logs.add_child(sheep)
	_drift(logs, WaterRoute.on_lake(gen, 5.0, 0.84), 1.9, 0.04)
	_floaters.append({node = logs, r = 2.0})


## Six lashed logs: bark round them, the year rings at the cut ends.
func _log_raft() -> Node3D:
	var raft := Node3D.new()
	var bark := StandardMaterial3D.new()
	bark.albedo_texture = load("res://assets/foliage/bark_spruce_color.jpg")
	bark.normal_enabled = true
	bark.normal_texture = load("res://assets/foliage/bark_spruce_normal.jpg")
	bark.uv1_scale = Vector3(1.0, 5.0, 1.0)
	bark.albedo_color = Color(0.85, 0.74, 0.62)
	bark.roughness = 0.95
	var along := Basis(Vector3.RIGHT, PI / 2.0)
	for i in 6:
		var long := 2.5 + 0.2 * (i % 3)
		var x := (i - 2.5) * 0.34
		var trunk := CylinderMesh.new()
		trunk.top_radius = 0.165
		trunk.bottom_radius = 0.175
		trunk.height = long
		trunk.cap_top = false
		trunk.cap_bottom = false
		var log_ := MeshInstance3D.new()
		log_.mesh = trunk
		log_.material_override = bark
		log_.transform = Transform3D(along, Vector3(x, 0.02, 0))
		raft.add_child(log_)
		for side: float in [-1.0, 1.0]:
			var ring := 0
			for r: float in [0.168, 0.12, 0.085, 0.045]:
				var disc := CylinderMesh.new()
				disc.top_radius = r
				disc.bottom_radius = r
				disc.height = 0.01
				var end := MeshInstance3D.new()
				end.mesh = disc
				end.material_override = _mat(Color(0.66, 0.5, 0.31) if ring % 2 == 0 else Color(0.5, 0.36, 0.21), 0.9)
				end.transform = Transform3D(along, Vector3(x, 0.02, side * (long * 0.5 + 0.003 * ring)))
				raft.add_child(end)
				ring += 1
	var hemp := _mat(Color(0.66, 0.57, 0.36), 1.0)
	for z: float in [-0.85, 0.85]:
		for i in 6:      # the rope goes over each log
			var turn := TorusMesh.new()
			turn.inner_radius = 0.158
			turn.outer_radius = 0.2
			var rope := MeshInstance3D.new()
			rope.mesh = turn
			rope.material_override = hemp
			rope.transform = Transform3D(along, Vector3((i - 2.5) * 0.34, 0.02, z))
			raft.add_child(rope)
	return raft


func _drift(node: Node3D, at: Vector2, turn: float, spin: float) -> void:
	node.position = Vector3(at.x, 0.0, at.y)
	node.rotation.y = turn
	_drifters.append({node = node, turn = turn, spin = spin, phase = _rng.randf() * TAU})


## The mother paddles a lazy circle, the others follow in her wake; a boat close
## by sends them all aside.
func _move_ducks(f: Dictionary, delta: float) -> void:
	var mother: Node3D = f.mother
	var home: Vector3 = f.home
	var flee: Vector3 = f.flee
	var boats := _crews.map(func(c: Dictionary) -> Node3D: return c.node)
	if player:
		boats.append(player)
	for boat: Node3D in boats:
		var away := mother.position - boat.global_position
		if away.length() < 7.0 and absf(away.y) < 2.0:
			flee += Vector3(away.x, 0.0, away.z).normalized() * delta * 2.4
	f.flee = flee.move_toward(Vector3.ZERO, delta * 0.35).limit_length(7.0)
	var a := _t * 0.09 + float(f.phase)
	var at: Vector3 = home + Vector3(cos(a) * 4.5, 0.0, sin(a * 1.3) * 3.2) + (f.flee as Vector3)
	var heading := at - mother.position
	mother.position = Vector3(at.x, -0.11 + 0.008 * sin(_t * 2.4 + a), at.z)
	if heading.length_squared() > 1e-6:
		mother.rotation.y = lerp_angle(mother.rotation.y, atan2(-heading.x, -heading.z), 1.0 - exp(-delta * 4.0))
	var lead := mother.position
	var i := 0
	for duck: Node3D in f.young:
		var to := lead - duck.position
		var keep := 0.42 if duck.name.to_lower().contains("duckling") else 0.8
		if to.length() > keep:
			duck.position += to.normalized() * (to.length() - keep) * minf(1.0, delta * 3.0)
		duck.position.y = -0.055 + 0.008 * sin(_t * 3.1 + i) if f.young.size() > 1 else -0.11 + 0.008 * sin(_t * 2.6 + 1.0)
		if to.length_squared() > 1e-6:
			duck.rotation.y = atan2(-to.x, -to.z)
		lead = duck.position
		i += 1


# --- Sound ----------------------------------------------------------------------------

func _river_sounds() -> void:
	if gen.river == null:
		return
	var end := gen.river.mouth * Waterway.STEP
	for k in 4:
		var p := AudioStreamPlayer3D.new()
		p.stream = Synth.get_stream("rapids")
		p.bus = "Ambience"
		p.unit_size = 14.0
		p.max_distance = 170.0
		p.volume_db = -4.0
		p.position = gen.river.line_at(end * (0.06 + 0.27 * k)) + Vector3.UP
		p.autoplay = true
		add_child(p)
		_sounds.append(p)


# --- Cyclists on the bank -------------------------------------------------------------

## For a boat ride: a few riders on the roads that run by the water, two at a place. They
## start in opposite directions and turn round at the same time, so they only ever meet
## between their starting points and nobody has to give way.
func set_shore_riders(on: bool) -> void:
	if not on:
		for r in _shore:
			(r.node as Node).queue_free()
		_shore.clear()
		return
	if not _shore.is_empty():
		return
	var spots := []       # [road, metres along it of the first and of the second rider]
	if gen.river != null:
		for c: Dictionary in gen.river.crossings:
			if gen.roads[int(c.road)].surface == RidePhysics.SURFACE_ROAD:
				spots.append([int(c.road), float(c.s) - 45.0, float(c.s) + 70.0])
	var ring := gen.roads[0]
	var mid := Vector2(gen.lake_cx, gen.lake_cz)
	var best := 0.0
	var bd := INF
	for k in ring.points.size():
		var p := ring.points[k]
		var d := Vector2(p.x, p.z).distance_to(mid)
		if d < bd:
			bd = d
			best = ring.s_of(k)
	spots.append([0, best - 60.0, best + 40.0])
	var kits := RiderProfile.KIT_COLORS
	for spot: Array in spots.slice(0, 3):
		var rd := gen.roads[int(spot[0])]
		var reach := SHORE_REACH if rd.closed else minf(SHORE_REACH, minf(float(spot[1]), rd.length - float(spot[2])) - 10.0)
		for other: Array in spots:      # and not into the stretch of the next two on this road
			if other[0] == spot[0] and other[1] != spot[1]:
				var gap := minf(fposmod(float(other[1]) - float(spot[2]), rd.length), fposmod(float(spot[1]) - float(other[2]), rd.length))
				reach = minf(reach, gap * 0.5 - 5.0)
		if reach < 50.0:
			continue
		var speed := 6.0 + _rng.randf() * 2.0
		for k in 2:
			var rider := RiderAvatar.new()
			rider.person = "rider_woman" if k == 0 else ""
			add_child(rider)
			rider.set_kit(kits[(_shore.size() * 3 + 1) % kits.size()])
			_shore.append({node = rider, road = int(spot[0]), from = float(spot[1 + k]), side = 1.0 - 2.0 * k, reach = reach, speed = speed, v = speed, at = 0.0, way = 1.0, turn = 0.0})


## Along the road to the end of their stretch, round and back.
## `at`: metres from where they started, `way`: 1 out, -1 back, `turn`: how far round (radians).
func _move_shore(r: Dictionary, delta: float, cam: Camera3D) -> void:
	var rd := gen.roads[int(r.road)]
	var rider: RiderAvatar = r.node
	var left := maxf(float(r.reach) - float(r.at) * float(r.way), 0.0)
	var slow := minf(float(r.speed), sqrt(SHORE_TURN * SHORE_TURN + 2.0 * left))    # braking with 1 m/s2
	var easy := slow < float(r.v) or left == 0.0
	r.v = move_toward(float(r.v), slow, delta * (4.0 if easy else 0.7))
	if left > 0.0:
		r.at = float(r.at) + float(r.way) * float(r.v) * delta
	else:
		r.turn = float(r.turn) + float(r.v) / SHORE_LANE * delta
		if float(r.turn) >= PI:
			r.turn = 0.0
			r.way = -float(r.way)
	var turn := float(r.turn)
	var dir := float(r.side) * float(r.way)
	var s := rd.wrap_s(float(r.from) + float(r.side) * float(r.at) + dir * sin(turn) * SHORE_LANE)
	var p := rd.sample(s)
	var f := (rd.sample(s + dir) - p).normalized()
	var lane := cos(turn) * SHORE_LANE
	p += Vector3(f.x, 0.0, f.z).normalized().cross(Vector3.UP) * lane + Vector3.UP * gen.road_surface(s, lane * dir, int(r.road))
	f = Vector3(f.x, f.y * cos(turn), f.z).rotated(Vector3.UP, turn)
	rider.global_transform = Transform3D(Basis.looking_at(f, Vector3.UP), p)
	rider.set_lights(BikeModel.LIGHTS_EMISSIVE if night else BikeModel.LIGHTS_OFF)
	if cam == null or cam.global_position.distance_to(p) < 200.0:
		rider.animate(float(r.v), 0.0 if easy else 80.0, delta, 0.0 if easy else 150.0, 0.0, -1.0 / SHORE_LANE if turn > 0.0 else 0.0)


func _process(delta: float) -> void:
	if gen == null:
		return
	_t += delta
	var cam := get_viewport().get_camera_3d()
	for c in _crews:
		_move_crew(c, delta, cam)
	for f in _ducks:
		_move_ducks(f, delta)
	for d in _drifters:
		var node: Node3D = d.node
		node.position.y = 0.035 * sin(_t * 1.1 + float(d.phase))
		node.rotation = Vector3(0.025 * sin(_t * 0.9 + float(d.phase)), node.rotation.y + float(d.spin) * delta, 0.03 * sin(_t * 1.4 + float(d.phase)))
		for c in node.get_children():
			if c is BoatAvatar:
				(c as BoatAvatar).animate(delta, 0.0, 0.0, false, cam != null and cam.global_position.distance_to(node.position) < 60.0)
	for r in _shore:
		_move_shore(r, delta, cam)
