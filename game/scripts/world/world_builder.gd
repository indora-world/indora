# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name WorldBuilder
extends RefCounted
## Turns a WorldGen into scene nodes: terrain chunks, road, lake, trees, grass.

const CHUNKS := 16
const WATER_LAYER := 1 << 10   # render layer the lake's reflection probe applies to
const TERRAIN_SHADER := preload("res://shaders/terrain.gdshader")
const ROAD_SHADER := preload("res://shaders/road.gdshader")
const WATER_SHADER := preload("res://shaders/water.gdshader")
const FOLIAGE_SHADER := preload("res://shaders/foliage.gdshader")
const PATH_SHADER := preload("res://shaders/path.gdshader")
const TEX := "res://assets/textures/"

var gen: WorldGen
## WorldStyle id: the same land and roads, dressed as an alpine valley or an enchanted realm.
var style := WorldStyle.VALLEY
var fantasy := false
var volcano := false
## Near-LOD tree meshes per kind (the fantasy realm reuses them on its floating islands).
var broad_meshes: Array = []
var conifer_meshes: Array = []
var terrain_mat: ShaderMaterial
var rng := RandomNumberGenerator.new()
var noise_tex: NoiseTexture2D
var detail_normal_tex: NoiseTexture2D


func _init(world: WorldGen) -> void:
	gen = world
	rng.seed = 1234
	noise_tex = _make_noise(0.02, false, 512)
	detail_normal_tex = _make_noise(0.05, true, 512)


func _make_noise(freq: float, as_normal: bool, size: int) -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.frequency = freq
	n.fractal_octaves = 4
	var t := NoiseTexture2D.new()
	t.noise = n
	t.width = size
	t.height = size
	t.seamless = true
	t.as_normal_map = as_normal
	t.bump_strength = 6.0
	t.generate_mipmaps = true
	return t


var height_tex: ImageTexture
## What the shaders share about this map (heights, horizon, trails). A map is made
## while another one may be on screen: share() hands them over when it is shown.
var shared := {}


## Where crowns stand over the ground, CANOPY_RES squared (of the world built last).
static var canopy := PackedByteArray()
var _scatter := {}      # where rocks and trees go, worked out on another thread
var _scatter_task := -1


func _share(key: String, value: Variant) -> void:
	shared[key] = value


func share() -> void:
	for key: String in shared:
		RenderingServer.global_shader_parameter_set(key, shared[key])


## The work in order: {text (what to say), ms (rough cost), run, scenery (false:
## only a ride needs it)}. The scenery is made on another thread (MapBuild).
func steps(parent: Node3D) -> Array[Dictionary]:
	fantasy = style == WorldStyle.FANTASY
	volcano = style == WorldStyle.VOLCANO
	var rocks: Array[Mesh] = []
	var out: Array[Dictionary] = [
		{text = "LOAD_BUILDINGS", ms = 700, run = _build_buildings.bind(parent)},
		{text = "LOAD_ROCKS", ms = 250, run = _load_rocks.bind(rocks)},
		{text = "LOAD_MOUNTAINS", ms = 130, run = _build_horizon},
		{text = "LOAD_MOUNTAINS", ms = 40, run = _build_height_texture},
		{text = "LOAD_MOUNTAINS", ms = 80, run = _build_terrain.bind(parent)},
		{text = "LOAD_ROADS", ms = 350, run = _build_road.bind(parent)},
		{text = "LOAD_WATER", ms = 60, run = _build_water.bind(parent)},
		{text = "LOAD_TRAILS", ms = 1000, run = func() -> void: TrailBuilder.new(self).build(parent), scenery = false},
		{text = "LOAD_GRASS", ms = 240, run = _build_grass_field.bind(parent)},
		{text = "LOAD_ROCKS", ms = 400, run = _plant_rocks.bind(parent, rocks)},
		{text = "LOAD_TREES", ms = 300, run = _plant_trees.bind(parent)},
		{text = "LOAD_WATER_WORLD", ms = 250, run = _build_water_world.bind(parent, rocks)},
	]
	if fantasy:
		out.append({text = "LOAD_REALM", ms = 480, run = func() -> void:
			var realm := FantasyRealm.new()
			realm.name = "FantasyRealm"
			parent.add_child(realm)
			realm.setup(gen, self)})
	elif volcano:
		out.append({text = "LOAD_VOLCANO", ms = 1340, run = func() -> void:
			var dress := VolcanoDress.new()
			dress.name = "VolcanoDress"
			parent.add_child(dress)
			dress.setup(gen, self)})
	return out


func _load_rocks(meshes: Array[Mesh]) -> void:
	for n: String in ROCKS:
		var m := rock_mesh(n)
		if m:
			meshes.append(m)
	# The builder's random numbers go to rocks and trees in this order, whatever
	# happens meanwhile.
	var kinds := meshes.size()
	_scatter_task = WorkerThreadPool.add_task(func() -> void:
		_scatter_rocks(kinds)
		_scatter_trees()
		_scatter_undergrowth()
		_scatter_herbs())


## The one step that leaves work running behind it (see _load_rocks). Also for a
## build that is given up: the program must not quit while it runs.
func wait_for_scatter() -> void:
	if _scatter_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_scatter_task)
		_scatter_task = -1


## Render-grid heights as an R32F texture, shared by the water (depth) and the
## grass field (placement) through the gt_height global.
func _build_height_texture() -> void:
	var img := Image.create_from_data(WorldGen.FRES, WorldGen.FRES, false, Image.FORMAT_RF, gen.fine_heights.to_byte_array())
	height_tex = ImageTexture.create_from_image(img)
	_share("gt_height", height_tex)
	_share("gt_params", Vector4(WorldGen.SIZE, WorldGen.FRES, 0.0, 0.0))
	# Ground mask of the volcano map (horizon grid); a black pixel elsewhere.
	var gimg: Image
	if gen.ground.is_empty():
		gimg = Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	else:
		gimg = Image.create_from_data(WorldGen.RES, WorldGen.RES, false, Image.FORMAT_RGBA8, gen.ground)
	_share("gt_ground", ImageTexture.create_from_image(gimg))
	# Gravel banks of the river (Waterway.mask); black without one.
	var bank: Image
	if gen.river == null:
		bank = Image.create_empty(1, 1, false, Image.FORMAT_R8)
	else:
		bank = Image.create_from_data(WorldGen.FRES, WorldGen.FRES, false, Image.FORMAT_R8, gen.river.mask)
	_share("gt_river", ImageTexture.create_from_image(bank))


# --- Horizon maps ----------------------------------------------------------------
# Native bake of the terrain horizon in 16 directions: shaders use it for sun shadows
# from mountains at any distance and for sky occlusion (see horizon.gdshaderinc).

func _build_horizon() -> void:
	var res := WorldGen.RES
	var n := res * res
	var bytes: PackedByteArray = TerrainBake.horizon(gen.heights, res, WorldGen.STEP, 3500.0)
	for k in 4:
		var img := Image.create_from_data(res, res, false, Image.FORMAT_RGBA8, bytes.slice(k * n * 4, (k + 1) * n * 4))
		_share("hz_tex%d" % k, ImageTexture.create_from_image(img))
	var sky := Image.create_from_data(res, res, false, Image.FORMAT_L8, bytes.slice(4 * n * 4, 4 * n * 4 + n))
	_share("hz_sky", ImageTexture.create_from_image(sky))
	var a := (res - 1.0) / (res * WorldGen.SIZE)
	var b := WorldGen.HALF * a + 0.5 / res
	_share("hz_map", Vector4(a, a, b, b))
	_share("hz_max", deg_to_rad(TerrainBake.max_horizon_deg()))


# --- Terrain -----------------------------------------------------------------

## The slopes of a square height grid as a picture with mipmaps, for the distance: a
## far pixel gets the mean slope of all it covers, not that of one triangle, which
## would be another one every frame. World normal = (r, b, -g), each 0..1 for -1..1.
static func land_normals(heights: PackedFloat32Array, res: int, step: float) -> Image:
	var img := Image.create_from_data(res, res, false, Image.FORMAT_RF, heights.to_byte_array())
	img.bump_map_to_normal_map(1.0 / step)
	# It takes the opposite side for the neighbour of the last column and row.
	img.blit_rect(img, Rect2i(res - 2, 0, 1, res), Vector2i(res - 1, 0))
	img.blit_rect(img, Rect2i(0, res - 2, res, 1), Vector2i(0, res - 1))
	img.generate_mipmaps()
	return img


func _build_terrain(parent: Node3D) -> void:
	var mat := ShaderMaterial.new()
	mat.shader = TERRAIN_SHADER
	mat.set_shader_parameter("noise_tex", noise_tex)
	mat.set_shader_parameter("land_nrm", ImageTexture.create_from_image(land_normals(gen.fine_heights, WorldGen.FRES, WorldGen.FSTEP)))
	for layer in [["litter", "forest_litter"], ["lush", "grass_lush"], ["dry", "grass_dry"], ["floor", "forest_floor"], ["rock", _cliff_set().dir], ["scree", "scree"], ["sand", "sand_shore"], ["snow", "snow"]]:
		mat.set_shader_parameter(layer[0] + "_col", load(TEX + layer[1] + "/Color.jpg"))
		mat.set_shader_parameter(layer[0] + "_nrm", load(TEX + layer[1] + "/NormalGL.jpg"))
	terrain_mat = mat
	var rock := _cliff_set()
	mat.set_shader_parameter("rock_hgt", load(TEX + rock.dir + "/Height.png"))
	mat.set_shader_parameter("rock_tile", rock.tile)
	mat.set_shader_parameter("rock_tile_big", rock.tile_big)
	mat.set_shader_parameter("rock_mean", rock.mean)
	mat.set_shader_parameter("rock_base", rock.base)
	mat.set_shader_parameter("rock_hue", rock.hue)
	if fantasy:
		mat.set_shader_parameter("fantasy", 1.0)
		mat.set_shader_parameter("lush_tint", Color(0.94, 1.0, 0.74))
		mat.set_shader_parameter("dry_tint", Color(1.05, 0.98, 0.9))
		mat.set_shader_parameter("floor_tint", Color(0.72, 0.98, 0.8))
		mat.set_shader_parameter("sand_tint", Color(1.18, 1.12, 1.02))
		mat.set_shader_parameter("snow_tint", Color(1.0, 0.97, 1.02))
		mat.set_shader_parameter("vein_glow", 1.6)
	elif volcano:
		mat.set_shader_parameter("volcano", 1.0)
		mat.set_shader_parameter("lush_tint", Color(0.95, 1.0, 0.7))
		mat.set_shader_parameter("dry_tint", Color(1.08, 1.0, 0.72))
		mat.set_shader_parameter("floor_tint", Color(0.8, 0.7, 0.5))
		mat.set_shader_parameter("sand_tint", Color(0.17, 0.16, 0.155))
		mat.set_shader_parameter("snow_tint", Color(1.0, 0.98, 0.97))
	var root := Node3D.new()
	root.name = "Terrain"
	parent.add_child(root)
	var cells := (WorldGen.FRES - 1) / CHUNKS
	for cj in CHUNKS:
		for ci in CHUNKS:
			var mi := MeshInstance3D.new()
			mi.mesh = _terrain_chunk_fine(ci * cells, cj * cells, cells)
			mi.material_override = mat
			root.add_child(mi)


## The map's cliff scan (Poly Haven, CC0, tools/make_rock_textures.py): metres per
## repeat as blocks and as crags, how far they stand out, the scan's mean linear
## colour and the colour it is brought to.
func _cliff_set() -> Dictionary:
	if fantasy:
		return {dir = "cliff_fantasy", tile = 8.5, tile_big = 38.0, amp = 1.1, amp_big = 5.0, outcrops = 0.5, mean = Vector3(0.282, 0.181, 0.095), base = Vector3(0.27, 0.235, 0.26), hue = 0.35}
	if volcano:
		return {dir = "cliff_volcano", tile = 9.0, tile_big = 40.0, amp = 1.0, amp_big = 5.0, outcrops = 0.55, mean = Vector3(0.253, 0.141, 0.09), base = Vector3(0.1, 0.09, 0.083), hue = 0.35}
	return {dir = "cliff_valley", tile = 8.0, tile_big = 35.0, amp = 1.1, amp_big = 4.5, outcrops = 0.5, mean = Vector3(0.261, 0.18, 0.111), base = Vector3(0.27, 0.26, 0.24), hue = 0.4}


## Rock faces around the roads: displaced meshes over the steep terrain, with LODs
## (see native/src/cliffs.rs). Only looks; the land itself is untouched.
## Call it last: it keeps clear of everything that stands on the ground (gen.props).
func build_cliffs(parent: Node3D) -> void:
	var t0 := Time.get_ticks_msec()
	var rock := _cliff_set()
	var img: Image = (load(TEX + rock.dir + "/Height.png") as Texture2D).get_image()
	if img.is_compressed():
		img.decompress()
	img.clear_mipmaps()
	img.convert(Image.FORMAT_L8)
	var keep := PackedVector3Array()
	for s in gen.sites:
		keep.append(Vector3(s.pos.x, s.pos.z, s.radius + 4.0))
	for c: Array in gen.features.get("clear", []):
		keep.append(Vector3(c[0].x, c[0].y, c[1]))
	for p in gen.props:
		keep.append(Vector3(p.x, p.z, 3.5))
	for flow: PackedVector3Array in gen.features.get("lava", []):
		for p in flow:
			keep.append(Vector3(p.x, p.z, 14.0))
	for f: Dictionary in gen.features.get("falls", []):
		for k in 7:
			var q: Vector3 = (f.top as Vector3).lerp(f.bottom, k / 6.0)
			keep.append(Vector3(q.x, q.z, float(f.width) + 6.0))
	var tris := 0
	var parts: Array = TerrainBake.cliffs(gen.fine_heights, WorldGen.FRES, WorldGen.FSTEP, gen._road_dist, img.get_data(), keep, rock)
	var grass := parent.get_node_or_null("GrassField") as GrassField
	if grass:
		grass.clear_rock(parts[0])
	var chunks := parts.slice(1)
	var meshes: Array[ImporterMesh] = []
	meshes.resize(chunks.size())
	# The levels of detail take the time: one chunk per worker thread.
	var simplify := func(i: int) -> void:
		var a: Array = chunks[i]
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = a[0]
		arrays[Mesh.ARRAY_NORMAL] = a[1]
		arrays[Mesh.ARRAY_TEX_UV] = a[2]
		arrays[Mesh.ARRAY_TEX_UV2] = a[3]
		arrays[Mesh.ARRAY_TANGENT] = a[4]
		arrays[Mesh.ARRAY_INDEX] = a[5]
		var imp := ImporterMesh.new()
		imp.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
		imp.generate_lods(60.0, 60.0, [])
		meshes[i] = imp
	if not chunks.is_empty():
		WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(simplify, chunks.size(), -1, true))
	for i in chunks.size():
		tris += (chunks[i][5] as PackedInt32Array).size() / 3
		var mi := MeshInstance3D.new()
		mi.mesh = meshes[i].get_mesh()
		mi.material_override = terrain_mat
		mi.set_instance_shader_parameter("cliff", 1.0)
		parent.add_child(mi)
	print("cliffs: %.2f M triangles in %d ms" % [tris / 1e6, Time.get_ticks_msec() - t0])


func _terrain_chunk_fine(i0: int, j0: int, cells: int) -> ArrayMesh:
	var a: Array = TerrainBake.chunk_arrays(gen.fine_heights, WorldGen.FRES, WorldGen.FSTEP, WorldGen.HALF, i0, j0, cells)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = a[0]
	arrays[Mesh.ARRAY_NORMAL] = a[1]
	arrays[Mesh.ARRAY_TEX_UV] = a[2]
	arrays[Mesh.ARRAY_TANGENT] = a[3]
	arrays[Mesh.ARRAY_INDEX] = a[4]
	# Coarser levels for the distance, keyed by the error they make in metres: the
	# renderer takes one as soon as that is below its pixel threshold.
	var l: Array = TerrainBake.chunk_lods(gen.fine_heights, WorldGen.FRES, i0, j0, cells, 4)
	var lods := {}
	for k in range(0, l.size(), 2):
		lods[float(l[k])] = l[k + 1]
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], lods)
	return mesh


## Gameplay-grid chunk (GDScript); kept for reference/debugging.
func _terrain_chunk(i0: int, j0: int, cells: int) -> ArrayMesh:
	var n := cells + 1
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	var tans := PackedFloat32Array()
	verts.resize(n * n)
	norms.resize(n * n)
	uvs.resize(n * n)
	tans.resize(n * n * 4)
	var res := WorldGen.RES
	var h := gen.heights
	for j in n:
		for i in n:
			var gi := i0 + i
			var gj := j0 + j
			var x := -WorldGen.HALF + gi * WorldGen.STEP
			var z := -WorldGen.HALF + gj * WorldGen.STEP
			var y := h[gj * res + gi]
			var hl := h[gj * res + maxi(gi - 1, 0)]
			var hr := h[gj * res + mini(gi + 1, res - 1)]
			var hd := h[maxi(gj - 1, 0) * res + gi]
			var hu := h[mini(gj + 1, res - 1) * res + gi]
			var k := j * n + i
			verts[k] = Vector3(x, y, z)
			var nrm := Vector3(hl - hr, 2.0 * WorldGen.STEP, hd - hu).normalized()
			norms[k] = nrm
			uvs[k] = Vector2(x, z)
			var tg := (Vector3.RIGHT - nrm * nrm.x).normalized()
			tans[k * 4] = tg.x
			tans[k * 4 + 1] = tg.y
			tans[k * 4 + 2] = tg.z
			tans[k * 4 + 3] = 1.0
	var idx := PackedInt32Array()
	idx.resize(cells * cells * 6)
	var p := 0
	for j in cells:
		for i in cells:
			var a := j * n + i
			var b := a + 1
			var c := a + n
			var d := c + 1
			idx[p] = a; idx[p + 1] = b; idx[p + 2] = c
			idx[p + 3] = b; idx[p + 4] = d; idx[p + 5] = c
			p += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TANGENT] = tans
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# --- Road --------------------------------------------------------------------

func _build_road(parent: Node3D) -> void:
	var mat := ShaderMaterial.new()
	mat.set_shader_parameter("noise_tex", noise_tex)
	mat.set_shader_parameter("width_m", WorldGen.ROAD_HALF_W * 2.0)
	if fantasy:
		# A pale flagstone path with mossy joints and rune stones.
		mat.shader = PATH_SHADER
		mat.set_shader_parameter("stone_col", load(TEX + "rock_alpine/Color.jpg"))
		mat.set_shader_parameter("stone_nrm", load(TEX + "rock_alpine/NormalGL.jpg"))
		mat.set_shader_parameter("moss_col", load(TEX + "grass_lush/Color.jpg"))
	else:
		mat.shader = ROAD_SHADER
		mat.set_shader_parameter("asphalt_col", load(TEX + "asphalt/Color.jpg"))
		mat.set_shader_parameter("asphalt_nrm", load(TEX + "asphalt/NormalGL.jpg"))
		mat.set_shader_parameter("asphalt_rough", load(TEX + "asphalt/Roughness.jpg"))
		mat.set_shader_parameter("gravel_col", load(TEX + "gravel/Color.jpg"))
		mat.set_shader_parameter("gravel_nrm", load(TEX + "gravel/NormalGL.jpg"))
		mat.set_shader_parameter("grass_col", load(TEX + "grass_lush/Color.jpg"))
		mat.set_shader_parameter("overgrown", 1.0)
	for r in gen.roads.size():
		if gen.roads[r].surface == RidePhysics.SURFACE_TRAIL:
			continue   # TrailBuilder
		var m := mat
		# Gaps in the edge line where side roads join this one.
		var gaps: Array[Vector4] = []
		for other in gen.roads:
			for j: Dictionary in other.joins:
				if int(j.road) != r or gaps.size() >= 16 or other.surface == RidePhysics.SURFACE_TRAIL:
					continue
				var rd := gen.roads[r]
				var at := rd.sample(float(j.s))
				var t := (rd.sample(float(j.s) + 2.0) - rd.sample(float(j.s) - 2.0))
				var right := Vector3(t.x, 0.0, t.z).normalized().cross(Vector3.UP)
				var k := 1 if int(j.end) == 0 else other.points.size() - 2
				var away := other.points[k] - at
				gaps.append(Vector4(float(j.s), signf(away.dot(right)), WorldGen.ROAD_HALF_W + 2.5, 1.0))
		if not gaps.is_empty():
			m = mat.duplicate()
			while gaps.size() < 16:
				gaps.append(Vector4.ZERO)
			m.set_shader_parameter("junctions", gaps)
		# The road through the fishing town: gravel over the new lava, plates over the cracks.
		var town: Dictionary = gen.features.get("town", {})
		if gen.roads[r].id == "harbour" and not town.is_empty() and not fantasy:
			if m == mat:
				m = mat.duplicate()
			var gv: Vector2 = town.get("gravel", Vector2(-1.0, -1.0))
			m.set_shader_parameter("gravel_span", Vector4(gv.x, gv.y, 0.0, 0.0))
			var pl := Vector4(-1.0, -1.0, -1.0, -1.0)
			var plates: Array = town.get("plates", [])
			for k in mini(plates.size(), 4):
				pl[k] = float(plates[k])
			m.set_shader_parameter("plates", pl)
		var mi := MeshInstance3D.new()
		mi.name = "Road" if r == 0 else "Road_" + gen.roads[r].id
		mi.mesh = _road_mesh(r)
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF   # lies on the ground
		parent.add_child(mi)


## Road or dirt trail surface mesh: crowned/troughed cross-section with skirts;
## branches start at the edge of the road they join.
func _road_mesh(r: int) -> ArrayMesh:
	var rd := gen.roads[r]
	var pts := rd.points
	var closed := rd.closed
	var m := pts.size()
	var trim0 := 0.0
	var trim1 := INF
	for j: Dictionary in rd.joins:
		var j_hw := gen.roads[int(j.road)].half_width if int(j.road) < gen.roads.size() else WorldGen.ROAD_HALF_W
		if int(j.end) == 0:
			trim0 = j_hw - 0.4
		else:
			trim1 = rd.length - (j_hw - 0.4)
	var half_w := rd.half_width
	var scale_w := half_w / WorldGen.ROAD_HALF_W
	# Cross-section columns (metres from the centre); the surface follows
	# WorldGen.road_surface so crown/trough, swells and edges match what the bike rides.
	var base_cols := [-4.6, -4.25, -3.75, -3.3, -2.6, -1.75, -0.9, 0.0, 0.9, 1.75, 2.6, 3.3, 3.75, 4.25, 4.6]
	var cols: Array[float] = []
	for c_val: float in base_cols:
		cols.append(c_val * scale_w)
	var skirt_w := 1.6 * scale_w
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var dist := 0.0
	var row := cols.size() + 2
	var rows := 0
	for k in (m + 1 if closed else m):
		var p := pts[k % m]
		var nxt := pts[(k + 1) % m] if closed or k < m - 1 else p + (p - pts[k - 1])
		var prv := pts[(k - 1 + m) % m] if closed or k > 0 else p - (pts[1] - p)
		var tangent := (nxt - prv)
		tangent.y = 0.0
		tangent = tangent.normalized()
		var right := tangent.cross(Vector3.UP).normalized()
		if k > 0:
			dist += pts[k % m].distance_to(pts[k - 1])
		var along := dist
		if dist < trim0:   # first row exactly at the other road's edge
			if dist + p.distance_to(nxt) <= trim0:
				continue
			p = p + (nxt - p).normalized() * (trim0 - dist)
			along = trim0
		elif dist > trim1:   # and the last one
			if dist - p.distance_to(prv) >= trim1:
				continue
			p = p - (p - prv).normalized() * (dist - trim1)
			along = trim1
		var s_key := along if (k < m or not closed) else 0.0   # the closing row repeats the first one exactly
		var sk := skirt_w / (half_w * 2.0)   # skirt UVs continue outside 0..1 (no texture smear)
		var l_edge := p - right * half_w + Vector3.UP * gen.road_surface(s_key, -half_w, r)
		var r_edge := p + right * half_w + Vector3.UP * gen.road_surface(s_key, half_w, r)
		st.set_uv(Vector2(-sk, along))
		st.add_vertex(l_edge + Vector3.DOWN * 0.6 - right * skirt_w)
		for lat: float in cols:
			st.set_uv(Vector2((lat + half_w) / (half_w * 2.0), along))
			st.add_vertex(p + right * lat + Vector3.UP * gen.road_surface(s_key, lat, r))
		st.set_uv(Vector2(1.0 + sk, along))
		st.add_vertex(r_edge + Vector3.DOWN * 0.6 + right * skirt_w)
		rows += 1
		if rows > 1:
			var b := (rows - 2) * row
			var c := (rows - 1) * row
			for q in row - 1:
				st.add_index(b + q)
				st.add_index(c + q)
				st.add_index(b + q + 1)
				st.add_index(b + q + 1)
				st.add_index(c + q)
				st.add_index(c + q + 1)
	st.generate_normals()
	st.generate_tangents()
	return st.commit()


# --- Lake --------------------------------------------------------------------

func _build_water(parent: Node3D) -> void:
	var plane := PlaneMesh.new()
	plane.size = gen.water_rect.size
	if gen.water_rect.size.x > WorldGen.SIZE:   # the sea: more vertices for the swell's shading in the distance
		plane.subdivide_width = 8
		plane.subdivide_depth = 8
	var mat := ShaderMaterial.new()
	mat.shader = WATER_SHADER
	mat.set_shader_parameter("normal_a", _make_noise(0.03, true, 512))
	mat.set_shader_parameter("normal_b", _make_noise(0.06, true, 512))
	if fantasy:
		mat.set_shader_parameter("shallow_col", Color(0.15, 0.52, 0.5))
		mat.set_shader_parameter("deep_col", Color(0.012, 0.07, 0.11))
		mat.set_shader_parameter("magic", 1.0)
	var mi := MeshInstance3D.new()
	mi.name = "Lake"
	mi.mesh = plane
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(gen.water_rect.get_center().x, WorldGen.WATER_LEVEL, gen.water_rect.get_center().y)
	parent.add_child(mi)
	var probe := ReflectionProbe.new()
	probe.name = "LakeReflection"
	probe.size = Vector3(4000.0, 900.0, 4000.0)
	probe.position = Vector3(gen.lake_cx, 12.0, gen.lake_cz)
	probe.max_distance = 4000.0
	probe.box_projection = false
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.intensity = 1.0
	# For the water only. The box covers the whole map, and inside it a probe would
	# replace the sky's fill light and reflections on everything with what it saw
	# once, at the start, from the lake.
	probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
	probe.reflection_mask = WATER_LAYER
	mi.layers = 1 | WATER_LAYER
	parent.add_child(probe)


## The river, the buoys and everything that floats (WaterWorld).
func _build_water_world(parent: Node3D, rocks: Array[Mesh]) -> void:
	var water := WaterWorld.new()
	water.name = "WaterWorld"
	parent.add_child(water)
	water.setup(gen, self, rocks)


# --- Trees -------------------------------------------------------------------

func _foliage_material(base: Color, tip: Color, height: float, sway: float, grass := false) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = FOLIAGE_SHADER
	mat.set_shader_parameter("base_col", base)
	mat.set_shader_parameter("tip_col", tip)
	mat.set_shader_parameter("height", height)
	mat.set_shader_parameter("sway", sway)
	mat.set_shader_parameter("is_grass", grass)
	mat.set_shader_parameter("noise_tex", noise_tex)
	return mat


func _bark_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.25, 0.19, 0.14)
	m.roughness = 0.95
	return m


## Far LOD (beyond the card trees, out to 3 km): a few hundred thousand of these
## can be in view, so they are kept to a handful of triangles each.
func _conifer_mesh() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_cone(st, Vector3(0, 0, 0), 0.3, 3.2, 4)
	st.generate_normals()
	st.commit(mesh)
	mesh.surface_set_material(0, _bark_material())
	st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Slimmer and lighter than a solid cone first suggests: the near boughs thin out to their tips.
	for t: Array in [[2.0, 2.4, 5.6], [1.4, 5.6, 4.6], [0.8, 8.4, 3.8]]:
		_cone(st, Vector3(0, float(t[1]), 0), float(t[0]), float(t[2]), 7)
	st.generate_normals()
	st.commit(mesh)
	mesh.surface_set_material(1, _foliage_material(Color(0.105, 0.245, 0.125), Color(0.235, 0.43, 0.195), 12.0, 0.012))
	return mesh


## Indices a SurfaceTool holds so far.
func _index_count(st: SurfaceTool) -> int:
	var a := st.commit_to_arrays()
	return (a[Mesh.ARRAY_INDEX] as PackedInt32Array).size() if a[Mesh.ARRAY_INDEX] != null else (a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()


## Open cone (no base): `seg` side triangles.
func _cone(st: SurfaceTool, base: Vector3, radius: float, height: float, seg: int) -> void:
	var tip := base + Vector3.UP * height
	for k in seg:
		var a0 := TAU * k / seg
		var a1 := TAU * (k + 1) / seg
		st.add_vertex(base + Vector3(cos(a0), 0, sin(a0)) * radius)
		st.add_vertex(tip)
		st.add_vertex(base + Vector3(cos(a1), 0, sin(a1)) * radius)


func _broadleaf_mesh() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_cone(st, Vector3(0, 0, 0), 0.28, 4.6, 4)
	st.generate_normals()
	st.commit(mesh)
	mesh.surface_set_material(0, _bark_material())
	st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var blobs := [Vector4(0, 5.9, 0, 2.6), Vector4(1.1, 4.5, 0.6, 2.1), Vector4(-1.0, 4.3, -0.8, 2.1)]
	var ends := [0]
	# Full, coarser, and one ball for all three.
	for lod: Array in [[blobs, 7, 4], [blobs, 5, 2], [[Vector4(0.05, 5.4, -0.05, 3.1)], 6, 2]]:
		for b: Vector4 in lod[0]:
			var s := SphereMesh.new()
			s.radius = b.w
			s.height = b.w * 2.1
			s.radial_segments = lod[1]
			s.rings = lod[2]
			st.append_from(s, 0, Transform3D(Basis(), Vector3(b.x, b.y, b.z)))
		ends.append(_index_count(st))
	st.generate_normals()
	st.index()
	var arrays := st.commit_to_arrays()
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	arrays[Mesh.ARRAY_INDEX] = idx.slice(0, ends[1])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {0.5: idx.slice(ends[1], ends[2]), 4.0: idx.slice(ends[2], ends[3])})
	mesh.surface_set_material(1, _foliage_material(Color(0.12, 0.24, 0.08), Color(0.36, 0.48, 0.16), 9.0, 0.02))
	return mesh


# --- Card trees (near LOD) ------------------------------------------------------
# Trunks are tapered tubes with CC0 bark; crowns are alpha-tested cards baked by
# tools/make_cards.py from ambientCG leaf atlases. The primitive trees above stay as
# the far LOD.

const FOLIAGE_DIR := "res://assets/foliage/"
const CARD_SHADER := preload("res://shaders/foliage_card.gdshader")
const SOLID_SHRINK := 0.85


func _card_material(card: String, model_height: float, sway: float, grass := false) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = CARD_SHADER
	mat.set_shader_parameter("albedo_tex", load(FOLIAGE_DIR + card + "_color.png"))
	mat.set_shader_parameter("normal_tex", load(FOLIAGE_DIR + card + "_normal.png"))
	mat.set_shader_parameter("noise_tex", noise_tex)
	mat.set_shader_parameter("model_height", model_height)
	mat.set_shader_parameter("sway", sway)
	mat.set_shader_parameter("grass", grass)
	if grass:
		mat.set_shader_parameter("alpha_cut", 0.4)
		mat.set_shader_parameter("translucency", 0.3)
		mat.set_shader_parameter("mip_alpha_boost", 0.0)
		mat.set_shader_parameter("specular_amount", 0.0)
		mat.set_shader_parameter("canopy_scatter", 0.0)
	return mat


func _bark_tex_material(name: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(FOLIAGE_DIR + name + "_color.jpg")
	m.normal_enabled = true
	m.normal_texture = load(FOLIAGE_DIR + name + "_normal.jpg")
	m.roughness = 0.92
	m.albedo_color = Color(0.85, 0.82, 0.8)
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


## Tapered tube from a to b. UV u wraps twice around, v runs 1 unit per 1.5 m.
func _tube(st: SurfaceTool, a: Vector3, b: Vector3, r0: float, r1: float, segs: int) -> void:
	var axis := (b - a).normalized()
	var side := axis.cross(Vector3.FORWARD if absf(axis.z) < 0.9 else Vector3.RIGHT).normalized()
	var other := axis.cross(side)
	var length := a.distance_to(b)
	for s in segs:
		var t0 := TAU * s / segs
		var t1 := TAU * (s + 1) / segs
		var n0 := side * cos(t0) + other * sin(t0)
		var n1 := side * cos(t1) + other * sin(t1)
		var u0 := 2.0 * s / segs
		var u1 := 2.0 * (s + 1) / segs
		var quad := [[a + n0 * r0, n0, Vector2(u0, 0.0)], [a + n1 * r0, n1, Vector2(u1, 0.0)],
				[b + n1 * r1, n1, Vector2(u1, -length / 1.5)], [b + n0 * r1, n0, Vector2(u0, -length / 1.5)]]
		for i in [0, 2, 1, 0, 3, 2]:
			st.set_normal(quad[i][1])
			st.set_uv(quad[i][2])
			st.add_vertex(quad[i][0])


## Card with corners a(uv 0,0) b(1,0) c(1,1) d(0,1); normals from `centre` (crown normals).
## Vertex colour: shade0 at u = 0, shade1 at u = 1. `rect`: the part of the texture it
## shows; `along`: how far along its bough u = 0 and u = 1 are (UV2.x).
func _card(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, centre: Vector3, up_bias: float, shade0 := 1.0, shade1 := 1.0, rect := Rect2(0, 0, 1, 1), along := Vector2(0, 1)) -> void:
	var corners := [[a, Vector2(0, 0)], [b, Vector2(1, 0)], [c, Vector2(1, 1)], [d, Vector2(0, 1)]]
	for i in [0, 1, 2, 0, 2, 3]:
		var p: Vector3 = corners[i][0]
		var n := p - centre
		n.y *= 0.6
		n = (n.normalized() + Vector3.UP * up_bias).normalized()
		var shade := shade0 if i == 0 or i == 3 else shade1
		st.set_color(Color(shade, shade, shade))
		st.set_normal(n)
		var uv: Vector2 = corners[i][1]
		var u := lerpf(along.x, along.y, uv.x)
		st.set_uv(rect.position + rect.size * Vector2(u, uv.y))
		st.set_uv2(Vector2(u, 0.0))
		st.add_vertex(p)


## A cell of the bough atlas (tools/make_cards.py, BOUGHS: two per row), without the
## empty margin round it.
func _bough_rect(cell: int) -> Rect2:
	@warning_ignore("integer_division")
	var at := Vector2((cell % 2) * 1024 + 8, (cell / 2) * 512 + 8)
	return Rect2(at / 2048.0, Vector2(1008, 496) / 2048.0)


## A bough card from its base `o` to its tip, sagging by `sag` metres in the middle
## (two quads) when that is not zero.
func _bough(st: SurfaceTool, o: Vector3, tip: Vector3, wing: Vector3, centre: Vector3, shade0: float, shade1: float, cell: int, sag := 0.0) -> void:
	var rect := _bough_rect(cell)
	if sag == 0.0:
		_card(st, o + wing, tip + wing, tip - wing, o - wing, centre, 0.35, shade0, shade1, rect)
		return
	var at := 0.55
	var mid := o.lerp(tip, at) - Vector3(0, sag, 0)
	var shade := lerpf(shade0, shade1, at)
	_card(st, o + wing, mid + wing, mid - wing, o - wing, centre, 0.35, shade0, shade, rect, Vector2(0, at))
	_card(st, mid + wing, tip + wing, tip - wing, mid - wing, centre, 0.35, shade, shade1, rect, Vector2(at, 1))


func _commit(st: SurfaceTool, mesh: ArrayMesh, mat: Material) -> void:
	st.generate_tangents()
	st.commit(mesh)
	mesh.surface_set_material(mesh.get_surface_count() - 1, mat)


## Conifer shapes for the near card trees. h height; r0/r1 branch reach at the
## bottom/top of the crown and pw its profile; bare: clear trunk below the crown;
## droop: branch angle range in degrees (+ hangs down); step: whorl spacing;
## wd: card width per length; pine: a high, rounded, clumpy crown.
# Cells of the bough atlas, in the order of tools/make_cards.py.
const BOUGH_FULL := 0      # and 1
const BOUGH_SPARSE := 2
const BOUGH_YOUNG := 3
const BOUGH_PINE := 4      # and 5
const BOUGH_DEAD := 6
const BOUGH_TOP := 7

const CONIFERS := [
	{seed = 11, h = 13.0, r0 = 2.9, r1 = 0.55, pw = 0.8, bare = 1.5, droop = Vector2(6, 24), step = Vector2(0.42, 0.58), wd = 0.34, pine = false, tint = Color(1, 1, 1)},             # spruce
	{seed = 12, h = 17.0, r0 = 2.3, r1 = 0.42, pw = 0.95, bare = 2.4, droop = Vector2(24, 44), step = Vector2(0.36, 0.5), wd = 0.31, pine = false, tint = Color(0.84, 0.93, 0.92)},  # mountain spruce, hanging branches
	{seed = 13, h = 11.0, r0 = 3.2, r1 = 0.6, pw = 1.0, bare = 0.7, droop = Vector2(-4, 10), step = Vector2(0.34, 0.46), wd = 0.36, pine = false, tint = Color(0.9, 1.0, 0.92)},      # fir: broad, dense, level
	{seed = 14, h = 15.0, r0 = 2.7, r1 = 0.9, pw = 1.0, bare = 7.0, droop = Vector2(-30, -6), step = Vector2(0.45, 0.7), wd = 0.4, pine = true, tint = Color(1.04, 1.05, 0.86)},     # pine
	{seed = 15, h = 6.5, r0 = 1.9, r1 = 0.32, pw = 0.85, bare = 0.25, droop = Vector2(4, 18), step = Vector2(0.3, 0.4), wd = 0.33, pine = false, tint = Color(1.08, 1.1, 1.0)},     # young spruce
]
## Broadleaf shapes: crown centre height and radii, trunk top and radius, card count and size.
const BROADLEAVES := [
	{seed = 23, cy = 5.7, rad = Vector3(3.3, 3.8, 3.3), top = 8.0, trunk_r = 0.25, n = 260, size = Vector2(1.25, 1.8), bark = Color(0.5, 0.48, 0.46), tint = Color(0.78, 0.84, 0.72)},   # beech
	{seed = 24, cy = 7.3, rad = Vector3(2.9, 4.8, 2.9), top = 10.4, trunk_r = 0.27, n = 280, size = Vector2(1.2, 1.75), bark = Color(0.46, 0.43, 0.4), tint = Color(0.7, 0.8, 0.66)},   # tall beech
	{seed = 25, cy = 6.7, rad = Vector3(1.9, 4.2, 1.9), top = 9.8, trunk_r = 0.13, n = 200, size = Vector2(0.85, 1.25), bark = Color(0.8, 0.79, 0.76), tint = Color(0.92, 1.0, 0.7)},     # birch
	{seed = 24, cy = 8.2, rad = Vector3(2.7, 3.2, 2.7), top = 9.2, trunk_r = 0.27, n = 200, size = Vector2(1.2, 1.75), bark = Color(0.46, 0.43, 0.4), tint = Color(0.74, 0.82, 0.68)},   # beech with a clear trunk, beside trails
	{seed = 29, cy = 4.4, rad = Vector3(1.7, 2.5, 1.7), top = 6.2, trunk_r = 0.11, n = 150, size = Vector2(0.8, 1.15), bark = Color(0.56, 0.53, 0.49), tint = Color(0.98, 1.02, 0.86), rowan = true},   # rowan
]
## Herbs from the scans (tools/blender_forest.py --herbs); the scans are small plants.
const HERBS := ["nettle", "periwinkle", "dandelion", "weed"]
const HERB_SCALE := [6.0, 2.4, 3.0, 3.0]
## Wider than the other scatter cells: every MultiMesh takes a buffer of its own,
## and a thousand small ones cost 80 MB of graphics memory.
const HERB_CELL := 128.0
const HERB_NETTLE := 0
const HERB_PERIWINKLE := 1
const HERB_DANDELION := 2
const HERB_WEED := 3
const BRANCH_MARGIN := 40.0   # a 64 m cell is drawn or not as a whole, from its middle
const CANOPY_RES := 2048
const CLEAR_TRUNK := 3    # BROADLEAVES
const BIRCH := 2          # BROADLEAVES
const ROWAN := 4          # BROADLEAVES: placed by _grows_rowan, not by the scatter
const ROWAN_FAR := Vector3(0.75, 0.8, 0.75)   # its far-LOD blob against a birch's
# Cells of the leaf atlas (tools/make_cards.py, LEAVES).
const LEAF_DENSE := 0
const LEAF_LOOSE := 1
const LEAF_TIP := 2
const LEAF_SIDE := 3
const LEAF_ROWAN := 4
const LEAF_SHRUB := 7     # to 6
const CLEAR_TRUNK_FANTASY := 5
## Enchanted realm broadleaves: a valley shape (index into BROADLEAVES) with its
## leaves recoloured (leaf atlas hue 0.235 = beech green). core: inner crown;
## far: colour of the far-LOD blob (instance colour on a neutral material).
## Leaves: lo/hi = gradient map ends (sRGB); null lo keeps the green atlas (sat boost only).
const FANTASY_BROAD := [
	{shape = 0, sat = 1.25, lo = null, hi = null, glow = 0.0, core = Color(0.17, 0.28, 0.1), far = Color(0.36, 0.62, 0.24)},    # green beech, lusher
	{shape = 0, sat = 1.0, lo = Color(0.6, 0.32, 0.44), hi = Color(1.0, 0.82, 0.9), glow = 0.0, core = Color(0.54, 0.4, 0.44), far = Color(1.0, 0.66, 0.8)},     # blossom
	{shape = 1, sat = 1.0, lo = Color(0.55, 0.32, 0.06), hi = Color(1.0, 0.84, 0.36), glow = 0.0, core = Color(0.5, 0.37, 0.15), far = Color(1.0, 0.74, 0.26)},    # gold
	{shape = 0, sat = 1.0, lo = Color(0.32, 0.2, 0.52), hi = Color(0.78, 0.64, 1.0), glow = 0.0, core = Color(0.37, 0.3, 0.5), far = Color(0.62, 0.5, 0.95)},     # violet
	{shape = 2, sat = 1.0, lo = Color(0.24, 0.42, 0.38), hi = Color(0.78, 0.96, 0.88), glow = 0.0, core = Color(0.3, 0.42, 0.39), far = Color(0.62, 0.9, 0.82)},   # silver-mint birch
	{shape = 3, sat = 1.25, lo = null, hi = null, glow = 0.0, core = Color(0.17, 0.28, 0.1), far = Color(0.36, 0.62, 0.24)},    # green, clear trunk
]
const FANTASY_CONIFER := {sat = 1.0, lo = Color(0.06, 0.2, 0.2), hi = Color(0.23, 0.44, 0.4), core = Color(0.07, 0.18, 0.16), base = Color(0.04, 0.13, 0.12), tip = Color(0.12, 0.27, 0.24)}


## Recolours a card tree for the enchanted realm (leaves: last surface; conifers also have an inner crown, surface 1).
func _recolour_tree(mesh: ArrayMesh, k: Dictionary, conifer: bool) -> void:
	var leaves := mesh.surface_get_material(mesh.get_surface_count() - 1) as ShaderMaterial
	leaves.set_shader_parameter("sat_mul", float(k.sat))
	leaves.set_shader_parameter("glow_amount", float(k.get("glow", 0.0)))
	if k.lo != null:
		leaves.set_shader_parameter("grad_on", 1.0)
		leaves.set_shader_parameter("grad_lo", k.lo)
		leaves.set_shader_parameter("grad_hi", k.hi)
		leaves.set_shader_parameter("lum_range", Vector2(0.03, 0.16) if conifer else Vector2(0.06, 0.28))
	if not conifer:
		return
	var inner := mesh.surface_get_material(1) as ShaderMaterial
	inner.set_shader_parameter("base_col", k.core)
	inner.set_shader_parameter("tip_col", (k.core as Color) * 1.6)


## `variant` gives the same shape of tree with other branches.
func _conifer_mesh_kind(k: Dictionary, variant := 0) -> ArrayMesh:
	var r := RandomNumberGenerator.new()
	r.seed = int(k.seed) + 100 * variant
	var h: float = k.h
	var r0: float = k.r0
	var r1: float = k.r1
	var bare: float = k.bare
	var pine: bool = k.pine
	var tint: Color = k.tint
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tube(st, Vector3(0, -0.4, 0), Vector3(0, h - 0.6, 0), 0.32 * h / 13.0 + 0.04, 0.04, 8)
	var bark := _bark_tex_material("bark_spruce")
	# Mostly hidden under the branches: dark, so distant trees don't turn into pale poles.
	bark.albedo_color = Color(0.56, 0.48, 0.42) if pine else Color(0.5, 0.46, 0.43)
	_commit(st, mesh, bark)
	# An inner crown keeps the silhouette full where the cards thin out with distance.
	# It shows through every gap between the cards, so it has the colour of shaded
	# needles, not black (black cores made the trees look hollow). Up close it is only
	# a thin column: there the branches carry the shape.
	st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var half := 0
	for width: float in [0.12, 0.5]:
		var seg := 8 if width < 0.3 else 6   # a level of detail must have fewer triangles
		# Near, it only fills the upper crown: below, the trunk shows between the boughs.
		var foot := bare + (h - bare) * (0.3 if width < 0.3 else 0.0)
		if pine:
			_spindle(st, Vector3(0, foot + 0.4, 0), Vector3(0, bare + (h - bare) * 0.42, 0), Vector3(0, h - 0.6, 0), r0 * width * 1.1, seg)
		else:
			_spindle(st, Vector3(0, foot + 0.2, 0), Vector3(0, foot + 0.5, 0), Vector3(0, h - 0.7, 0), r0 * width, seg)
		if half == 0:
			half = _vertex_count(st)
	st.generate_normals()
	var core := st.commit_to_arrays()
	var total := (core[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	core[Mesh.ARRAY_INDEX] = PackedInt32Array(range(half))
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, core, [], {0.075: PackedInt32Array(range(half, total))})
	mesh.surface_set_material(1, _foliage_material(Color(0.14, 0.23, 0.11) * tint, Color(0.2, 0.33, 0.15) * tint, h, 0.006))
	st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var droop_r: Vector2 = k.droop
	var step_r: Vector2 = k.step
	var wd: float = k.wd
	var verts_near := 0
	# One or two places where a few boughs are missing, as wind and shade leave them.
	var gaps: Array[Vector2] = []   # (azimuth, height share of the crown)
	for i in r.randi_range(1, 2):
		gaps.append(Vector2(r.randf() * TAU, r.randf_range(0.15, 0.7)))
	for far: bool in [false, true]:
		if far:
			verts_near = _vertex_count(st)
		var y := bare
		var crown_end := h - (1.2 if pine else 0.45)
		while y < crown_end:
			var t := (y - bare) / (crown_end - bare)
			var reach: float
			if pine:
				reach = r0 * (0.5 + 0.5 * sin(PI * clampf(0.25 + t * 0.85, 0.0, 1.0))) * (1.0 - 0.55 * t * t * t) + r1 * t
			else:
				reach = lerpf(r0, minf(r1, 0.2), pow(t, float(k.pw)))   # to a point: no bare pole at the top
			var n := (7 if t < 0.5 else 6) if wd > 0.34 else (6 if t < 0.5 else 5)
			if not far:
				n += 1
				reach *= r.randf_range(0.84, 1.12)   # some whorls stand out, some stay back
			var phase := r.randf() * TAU
			for c in n:
				if pine and r.randf() < 0.3:
					continue   # clumpy pine crown
				var ang := phase + c * TAU / n + r.randf_range(-0.3, 0.3)
				if not far and r.randf() < 0.08:
					continue
				if gaps.any(func(g: Vector2) -> bool: return absf(angle_difference(ang, g.x)) < 0.55 and absf(t - g.y) < 0.09):
					continue
				var out := Vector3(cos(ang), 0.0, sin(ang))
				var droop := deg_to_rad(r.randf_range(droop_r.x, droop_r.y) + (0.0 if pine else 12.0 * (1.0 - t)))
				var dir := (out * cos(droop) - Vector3.UP * sin(droop)).normalized()
				var side := out.cross(Vector3.UP).normalized().rotated(dir, r.randf_range(-0.7, 0.7))
				var length := reach * (r.randf_range(0.82, 1.14) if far else r.randf_range(0.75, 1.25))
				var half_w := length * wd
				var o := Vector3(0, y, 0) - dir * 0.15
				var inner := 1.0 if far else 0.55   # needles near the trunk see little light
				var centre := Vector3(0, y + 0.8, 0)
				# Long boughs below, young ones towards the top.
				var cell := BOUGH_FULL + r.randi() % 2
				if pine:
					cell = BOUGH_PINE + r.randi() % 2
				elif t > 0.72 or length < 0.8:
					cell = BOUGH_YOUNG
				elif r.randf() < 0.12:
					cell = BOUGH_SPARSE
				# The long lower boughs bend; higher up nobody sees it.
				var sag := length * (0.04 if pine else 0.08) if not far and t < 0.55 else 0.0
				_bough(st, o, o + dir * length, side * half_w, centre, inner, 1.0 if far else 1.12, cell, sag)
				# A crossed card through the same branch: flat branches seen from eye height
				# are edge-on and vanish to lines; this one shows the hanging needles. Shifted
				# down a little, as the twigs of a spruce hang below the branch.
				var down := dir.cross(side).normalized()
				if down.y > 0.0:
					down = -down
				var hw := half_w * 0.8
				var o2 := o + down * hw * 0.25
				_bough(st, o2, o2 + dir * length * 0.92, -down * hw, centre, inner, 1.0 if far else 0.9, cell)
			y += r.randf_range(step_r.x, step_r.y) * (1.0 if far else 0.8)
		# leader: two crossed upright cards
		for c in 2:
			var side := Vector3(cos(c * PI * 0.5), 0, sin(c * PI * 0.5)) * (0.7 if pine else 0.3)
			var o := Vector3(0, h - (1.9 if pine else 1.2), 0)
			var top := Vector3(0, h + 0.15, 0)
			_bough(st, o, top, side, Vector3(0, h - 1.5, 0), 0.45, 0.45, BOUGH_PINE + 1 if pine else BOUGH_TOP)
		# Dead twigs on the bare trunk of the older firs and spruces.
		if not far and int(k.seed) <= 13:
			for i in 5:
				var ang := r.randf() * TAU
				var out := Vector3(cos(ang), -r.randf_range(0.1, 0.5), sin(ang)).normalized()
				var o := Vector3(0, r.randf_range(0.35, bare + 0.6), 0)
				var length := r0 * r.randf_range(0.25, 0.45)
				var wing := out.cross(Vector3.UP).normalized().rotated(out, r.randf_range(-1.2, 1.2)) * length * 0.3
				_bough(st, o, o + out * length, wing, o + Vector3.UP, 0.8, 0.8, BOUGH_DEAD)
	var leaves := _card_material("bough_card", h, 0.006)
	leaves.set_shader_parameter("along_uv2", true)
	leaves.set_shader_parameter("tint", tint * 1.5)
	leaves.set_shader_parameter("mip_alpha_boost", 0.45)   # needles are thin
	_commit_lod(st, mesh, leaves, verts_near, verts_near, _vertex_count(st))
	return mesh


## Open upright prism from y0 to y1, facing outwards (the winding of _spindle).
func _sleeve(st: SurfaceTool, y0: float, y1: float, radius: float, seg: int) -> void:
	for k in seg:
		var a0 := TAU * k / seg
		var a1 := TAU * (k + 1) / seg
		var p0 := Vector3(cos(a0), 0, sin(a0)) * radius
		var p1 := Vector3(cos(a1), 0, sin(a1)) * radius
		var lo := Vector3(0, y0, 0)
		var hi := Vector3(0, y1, 0)
		for v: Vector3 in [p0 + lo, p0 + hi, p1 + hi, p0 + lo, p1 + hi, p1 + lo]:
			st.add_vertex(v)


## Closed double cone: tip `a` below, widest ring at `m`, tip `b` on top.
func _spindle(st: SurfaceTool, a: Vector3, m: Vector3, b: Vector3, radius: float, seg: int) -> void:
	for k in seg:
		var a0 := TAU * k / seg
		var a1 := TAU * (k + 1) / seg
		var p0 := m + Vector3(cos(a0), 0, sin(a0)) * radius
		var p1 := m + Vector3(cos(a1), 0, sin(a1)) * radius
		st.add_vertex(p0)
		st.add_vertex(b)
		st.add_vertex(p1)
		st.add_vertex(p1)
		st.add_vertex(a)
		st.add_vertex(p0)


## Round limb along `pts`, radius r0 to r1, with smooth normals between the pieces.
## With `foot` the first point is the foot of a trunk, that wide.
## `shaded`: the height above which the limb is darkened, for a material that takes
## its albedo from the vertex colour.
func _limb(st: SurfaceTool, pts: Array[Vector3], r0: float, r1: float, segs: int, foot := 0.0, shaded := INF) -> void:
	var first := 1 if foot > 0.0 else 0
	var rings := []
	var v := 0.0
	for i in pts.size():
		var axis := (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
		var side := axis.cross(Vector3.FORWARD if absf(axis.z) < 0.9 else Vector3.RIGHT).normalized()
		var other := axis.cross(side)
		var rad := lerpf(r0, r1, float(i - first) / (pts.size() - 1 - first)) if i >= first else foot
		if i > 0:
			v -= pts[i].distance_to(pts[i - 1]) / 1.5
		var ring := []
		for s in segs + 1:
			var n := side * cos(TAU * s / segs) + other * sin(TAU * s / segs)
			ring.append([pts[i] + n * rad, n, Vector2(2.0 * s / segs, v)])
		rings.append(ring)
	for i in pts.size() - 1:
		for s in segs:
			for c: Array in [rings[i][s], rings[i + 1][s + 1], rings[i][s + 1], rings[i][s], rings[i + 1][s], rings[i + 1][s + 1]]:
				if shaded < INF:
					var light := lerpf(1.0, 0.55, smoothstep(shaded, shaded + 1.6, (c[0] as Vector3).y))
					st.set_color(Color(light, light, light))
				st.set_normal(c[1])
				st.set_uv(c[2])
				st.add_vertex(c[0])


## Adds the surface with a second level of detail: vertices before `near` draw the
## tree up close, those from `far` on draw it from about 120 m (they may overlap).
func _commit_lod(st: SurfaceTool, mesh: ArrayMesh, mat: Material, near: int, far: int, far_end: int) -> void:
	st.generate_tangents()
	var arrays := st.commit_to_arrays()
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(range(near))
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {0.075: PackedInt32Array(range(far, far_end))})
	mesh.surface_set_material(mesh.get_surface_count() - 1, mat)


## The shadow of a tree further out (see TreeShadows): a few solid shapes well inside
## the crown (a spindle for a conifer, blobs for a broadleaf) and the trunk, as a
## list of triangles. `k` is the tree's shape.
func _solid_shadow(k: Dictionary, conifer: bool) -> PackedVector3Array:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	if conifer:
		var bare: float = k.bare
		var h: float = k.h
		var widest := bare + (h - bare) * (0.45 if k.pine else 0.2)
		_spindle(st, Vector3(0, bare, 0), Vector3(0, widest, 0), Vector3(0, h - 0.5, 0), float(k.r0) * SOLID_SHRINK, 7)
		_spindle(st, Vector3(0, -0.4, 0), Vector3(0, 0.5, 0), Vector3(0, bare + 1.0, 0), 0.3 * h / 13.0, 4)
	else:
		var radii: Vector3 = k.rad
		var crown := Vector3(0, float(k.cy), 0)
		# [centre within the crown, size], both as shares of the crown's radii. Low
		# enough to keep the trunk in the shade, as the leaves did.
		for blob: Array in [[Vector3(0, -0.2, 0), 1.05], [Vector3(0.6, -0.4, 0.1), 0.6], [Vector3(-0.45, 0.2, 0.55), 0.6], [Vector3(-0.2, -0.3, -0.65), 0.6]]:
			var c := crown + (blob[0] as Vector3) * radii * SOLID_SHRINK
			var reach := radii * float(blob[1]) * SOLID_SHRINK
			_spindle(st, c - Vector3(0, reach.y, 0), c, c + Vector3(0, reach.y, 0), reach.x, 7)
		# A sleeve round the trunk: inside it the trunk stays as dim as it was under
		# the leaves.
		_sleeve(st, -0.4, float(k.cy), float(k.trunk_r) * 1.7, 6)
	return st.commit_to_arrays()[Mesh.ARRAY_VERTEX]


## A trunk that forks into limbs, each ending in its own cloud of leaf sprays.
func _broadleaf_mesh_kind(k: Dictionary) -> ArrayMesh:
	var r := RandomNumberGenerator.new()
	r.seed = int(k.seed)
	var cy: float = k.cy
	var top: float = k.top
	var radii: Vector3 = k.rad
	var trunk_r: float = k.trunk_r
	var tint: Color = k.tint
	var crown := Vector3(0, cy, 0)
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk: Array[Vector3] = []
	var bend := Vector3(r.randf_range(-1, 1), 0, r.randf_range(-1, 1)) * 0.22
	for i in 7:
		var t := i / 6.0
		trunk.append(Vector3(0, lerpf(0.5, top, t), 0) + bend * sin(t * PI * 1.4))
	var whole: Array[Vector3] = [Vector3(0, -0.4, 0)]
	whole.append_array(trunk)
	_limb(st, whole, trunk_r, 0.04, 9, trunk_r * 1.7, cy - radii.y * 0.6)
	var lobes := []   # [centre, radius]
	var limbs := 12
	var verts_far := 0
	# No ball: the crown reaches further to one side than to the other, and has two or
	# three real gaps with the sky behind them.
	var lean := Vector2(r.randf(), r.randf()) * TAU
	var lopsided := func(p: Vector3) -> Vector3:
		var off := p - crown
		var az := atan2(off.z, off.x)
		var s := 1.0 + 0.14 * sin(az + lean.x) + 0.08 * sin(2.0 * az + lean.y)
		return crown + Vector3(off.x * s, off.y, off.z * s)
	var gaps: Array[Vector3] = []
	var n_gaps := 2 + (int(k.seed) & 1)
	var turn := r.randf() * TAU
	for i in n_gaps:
		var a := turn + TAU * i / n_gaps + r.randf_range(-0.5, 0.5)
		gaps.append(Vector3(cos(a), r.randf_range(-0.25, 0.5), sin(a)).normalized())
	var shaded := cy - radii.y * 0.6   # limbs above this height stand in the crown's shade
	for pass_ in 2:   # main limbs first: the far level keeps only those
		for c in limbs:
			var rr := RandomNumberGenerator.new()
			rr.seed = int(k.seed) * 100 + c
			var f := (c + 0.5) / limbs
			var ang := c * 2.4 + rr.randf_range(-0.3, 0.3)
			var elev := lerpf(-0.95, 1.2, f) + rr.randf_range(-0.12, 0.12)
			var d := Vector3(cos(ang) * cos(elev), sin(elev), sin(ang) * cos(elev))
			var end: Vector3 = lopsided.call(crown + d * radii * rr.randf_range(0.6, 0.78))
			var ti := clampf(inverse_lerp(0.5, top, cy + radii.y * lerpf(-1.0, 0.45, f)), 0.1, 0.95) * 6.0
			var from := trunk[int(ti)].lerp(trunk[mini(int(ti) + 1, 6)], ti - int(ti))
			var mid := from.lerp(end, 0.5) + Vector3.UP * from.distance_to(end) * 0.1 + Vector3(rr.randf_range(-1, 1), 0, rr.randf_range(-1, 1)) * 0.15
			if pass_ == 0:
				_limb(st, [from, mid, end], trunk_r * lerpf(0.36, 0.2, f), 0.025, 5, 0.0, shaded)
				lobes.append([end, radii.x * rr.randf_range(0.3, 0.5)])
				continue
			for side: float in [-1.0, 1.0]:
				var d2 := d.rotated(Vector3.UP, side * rr.randf_range(0.45, 0.75))
				d2.y += rr.randf_range(-0.25, 0.3)
				var end2: Vector3 = lopsided.call(crown + d2.normalized() * radii * rr.randf_range(0.55, 0.85))
				_limb(st, [mid, mid.lerp(end2, 0.55) + Vector3.UP * 0.12, end2], trunk_r * 0.16, 0.015, 4, 0.0, shaded)
				lobes.append([end2, radii.x * rr.randf_range(0.22, 0.42)])
		if pass_ == 0:
			verts_far = _vertex_count(st)
	lobes.append([crown + Vector3.UP * radii.y * 0.72, radii.x * 0.36])
	var bark := _bark_tex_material("bark_beech")
	bark.albedo_color = k.bark
	bark.vertex_color_use_as_albedo = true
	_commit_lod(st, mesh, bark, _vertex_count(st), 0, verts_far)
	st = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var size_r: Vector2 = k.size
	var rowan: bool = k.get("rowan", false)
	var n_near := int(k.n)
	var n_far := int(n_near * 0.36)
	var n_stray := int(n_near * 0.05)   # single twigs reaching beyond the outline
	var verts_near := 0
	for c in n_near + n_far:
		if c == n_near:
			verts_near = _vertex_count(st)
		var stray := c < n_stray
		var reach := r.randf_range(0.3, 0.6)
		var lobe: Array = []
		var d := Vector3.ZERO
		var p := Vector3.ZERO
		var q := Vector3.ZERO
		for attempt in 6:   # not into a gap, and thin underneath
			lobe = lobes[(c + attempt * 7) % lobes.size()]
			var lobe_out := ((lobe[0] as Vector3) - crown).normalized()
			d = Vector3(r.randfn(), r.randfn(), r.randfn()).normalized()
			d = (d + lobe_out * 0.45 + Vector3.UP * 0.1).normalized()
			p = lobe[0] + d * float(lobe[1]) * r.randf_range(0.45, 1.0) * Vector3(1.0, 0.8, 1.0)
			if stray:   # from the far side of its cloud, so it does not hang in the air
				d = (lobe_out + Vector3(r.randfn(), r.randfn(), r.randfn()) * 0.3).normalized()
				p = lobe[0] + d * float(lobe[1]) * Vector3(1.0, 0.8, 1.0)
			p.y = maxf(p.y, cy - radii.y * r.randf_range(0.58, 0.72))
			q = (p - crown) / radii
			var open := q.length() > 0.35 and gaps.any(func(g: Vector3) -> bool: return q.normalized().dot(g) > 0.89)
			if not open and (q.y > -0.35 or r.randf() > 0.3):
				break
		var out := (d * 0.7 + ((lobe[0] as Vector3) - crown).normalized() * 0.4 + Vector3.UP * 0.25 + Vector3(r.randfn(), r.randfn(), r.randfn()) * 0.18).normalized()
		var w := out.cross(Vector3(r.randfn(), r.randfn(), r.randfn())).normalized()
		# Small sprays at the rim give a fine outline, large ones inside fill the crown.
		var rim := smoothstep(0.45, 0.95, q.length())
		var size := lerpf(size_r.y * 1.12, size_r.x * 0.9, rim) * r.randf_range(0.88, 1.12) * (1.0 if c < n_near else 1.55)
		var cell := 0
		if rowan:
			cell = LEAF_ROWAN + r.randi() % 3
		elif stray:
			cell = LEAF_TIP
			size *= 0.75
			out = d
			p = lobe[0] + d * (float(lobe[1]) * 0.9 + reach - size * 0.5)
		elif q.length() < 0.6:
			cell = LEAF_DENSE if r.randf() < 0.6 else LEAF_SIDE
		elif q.y < -0.2:
			cell = LEAF_SIDE if r.randf() < 0.5 else LEAF_LOOSE
		else:
			cell = [LEAF_DENSE, LEAF_LOOSE, LEAF_TIP, LEAF_TIP][r.randi() % 4]
		var base := p - out * size * 0.5
		var hw := w * size * 0.5
		# Darker towards the inside and the underside of the crown.
		var shade := lerpf(0.38, 1.0, smoothstep(0.3, 0.95, q.length())) * lerpf(0.72, 1.0, smoothstep(-0.9, 0.3, q.y))
		_card(st, base + out * size - hw, base + out * size + hw, base + hw, base - hw, (lobe[0] as Vector3).lerp(crown, 0.45) - Vector3(0, 0.4, 0), 0.2, shade, shade, _leaf_rect(cell))
	var leaves := _card_material("leaf_atlas", top + radii.y * 0.5, 0.01)
	leaves.set_shader_parameter("along_uv2", true)
	leaves.set_shader_parameter("tint", tint)
	leaves.set_shader_parameter("mip_alpha_boost", 0.3)
	leaves.set_shader_parameter("translucency", 0.7)
	if not fantasy:
		leaves.set_shader_parameter("leaf_variation", 1.0)
	_commit_lod(st, mesh, leaves, verts_near, verts_near, _vertex_count(st))
	return mesh


## A cell of the leaf atlas (tools/make_cards.py, LEAVES: three per row), without the
## empty margin round it.
func _leaf_rect(cell: int) -> Rect2:
	return Rect2((Vector2(cell % 3, cell / 3) * 682.0 + Vector2(8, 8)) / 2048.0, Vector2(666, 666) / 2048.0)


func _vertex_count(st: SurfaceTool) -> int:
	return (st.commit_to_arrays()[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()


func _grass_card_mesh(card: String) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 3:
		var ang := k * PI / 3.0 + 0.2
		var hw := Vector3(cos(ang), 0, sin(ang)) * 0.6
		var h := Vector3(0, 0.6, 0)
		var dn := Vector3(0, -0.05, 0)
		_card(st, h - hw, h + hw, hw + dn, -hw + dn, Vector3(0, -10, 0), 0.0)
	_commit(st, mesh, _card_material(card, 0.55, 0.08, true))
	return mesh


func _scatter_trees() -> void:
	gen.tree_counts = PackedInt32Array()   # rebuilt with every style
	var grid := 32                         # 32x32 culling cells of 128 m
	var cell_size := WorldGen.SIZE / grid
	var conifer_cells := []
	var broad_cells := []
	for k in grid * grid:
		conifer_cells.append({})   # kind -> [[near transform, tint, far transform], ...]
		broad_cells.append({})
	var spacing := 9.0
	var count := int(WorldGen.SIZE / spacing)
	var crowns := PackedVector3Array()   # x, z, crown radius: for the forest floor
	for j in count:
		for i in count:
			var x := -WorldGen.HALF + (i + rng.randf()) * spacing
			var z := -WorldGen.HALF + (j + rng.randf()) * spacing
			var f := gen.forest_noise(x, z)
			# The trails wind between the trees: the forest reaches further out there.
			var trail_d := gen.trail_distance(x, z)
			if f < lerpf(-0.08, 0.12, smoothstep(6.0, 12.0, trail_d)) and rng.randf() > 0.015:
				continue
			if volcano and (f < 0.42 or rng.randf() < 0.55):
				continue   # fire and ice: only a few birch thickets
			var y := gen.height_at(x, z)
			if y < 1.5 or y > 400.0 or gen.near_site(x, z) or trail_d < 1.9 or gen.river_near(x, z, 2.0):
				continue
			if gen.near_road(x, z) and not gen.near_trail_only(x, z):
				continue
			var nrm := gen.normal_at(x, z)
			if nrm.y < 0.8:
				continue
			var ldist := gen.lake_distance(x, z)
			if ldist < 1.06:
				continue
			if volcano:
				var gc := gen.ground_at(x, z)
				if y < 6.0 or y > 170.0 or gc.r > 0.35 or gc.g > 0.05 or gc.b > 0.25 or gc.a > 0.3:
					continue
			# Keep the lake in view from the road: only scattered trees on the shore side.
			if ldist < 1.3 and rng.randf() > 0.12:
				continue
			var conifer_chance := clampf(smoothstep(40.0, 220.0, y) + 0.25, 0.0, 0.95)
			if fantasy:   # more colourful broadleaf forest, conifers higher up
				conifer_chance = clampf(smoothstep(90.0, 300.0, y) + 0.08, 0.0, 0.9)
			elif volcano:   # downy birch, now and then a planted spruce
				conifer_chance = 0.12
			var is_conifer := rng.randf() < conifer_chance and trail_d > 4.8   # their boughs reach the ground
			var scale := rng.randf_range(0.75, 1.35) * (1.0 - 0.35 * smoothstep(300.0, 400.0, y))
			if volcano:
				scale *= rng.randf_range(0.42, 0.7)   # wind-stunted
			var kind := 0
			var tint: Color
			if is_conifer:
				# Young trees along the forest edge, pines lower down, tall spruces higher up.
				var u := rng.randf()
				var p_young := 0.08 + 0.25 * (1.0 - smoothstep(0.12, 0.22, f))
				var p_pine := 0.04 + 0.16 * (1.0 - smoothstep(120.0, 260.0, y))
				var p_tall := 0.12 + 0.3 * smoothstep(80.0, 300.0, y)
				var p_fir := 0.2
				if u < p_young:
					kind = 4
				elif u < p_young + p_pine:
					kind = 3
				elif u < p_young + p_pine + p_tall:
					kind = 1
				elif u < p_young + p_pine + p_tall + p_fir:
					kind = 2
				tint = Color.from_hsv(rng.randf_range(0.24, 0.4), rng.randf_range(0.0, 0.3), rng.randf_range(0.72, 1.12))
			elif fantasy:
				# Groves of one colour (forest noise picks it), silver-mint by the lake.
				var grove := gen._forest.get_noise_2d(x * 3.1 + 500.0, z * 3.1)
				var u3 := rng.randf()
				if ldist < 1.6 and u3 < 0.45:
					kind = 4
				elif u3 < 0.3:
					kind = 0
				else:
					kind = 1 if grove > 0.15 else (2 if grove < -0.2 else (3 if rng.randf() < 0.35 else 1))
				tint = Color.from_hsv(rng.randf_range(0.0, 1.0), rng.randf_range(0.0, 0.08), rng.randf_range(0.85, 1.12))
			elif volcano:
				kind = 2 if rng.randf() < 0.85 else 0
				tint = Color.from_hsv(rng.randf_range(0.12, 0.2), rng.randf_range(0.05, 0.35), rng.randf_range(0.9, 1.2))
			else:
				# Birches like the lake shore.
				var u2 := rng.randf()
				var p_birch := 0.12 + 0.25 * (1.0 - smoothstep(1.3, 2.2, ldist))
				kind = 2 if u2 < p_birch else (1 if u2 < p_birch + 0.32 else 0)
				tint = Color.from_hsv(rng.randf_range(0.17, 0.3), rng.randf_range(0.0, 0.3), rng.randf_range(0.8, 1.15))
			if not is_conifer and trail_d < 5.0:   # room for rider and camera below the crown
				kind = CLEAR_TRUNK_FANTASY if fantasy else CLEAR_TRUNK
			# Each tree its own proportions and a slight lean.
			var sw := rng.randf_range(0.85, 1.15)
			var sh := rng.randf_range(0.88, 1.18)
			if fantasy and not is_conifer and rng.randf() < 0.025 and gen.road_distance(x, z) < 90.0:
				scale *= rng.randf_range(2.0, 2.8)   # an ancient giant by the road
			var lean_axis := Vector3(rng.randf_range(-1, 1), 0, rng.randf_range(-1, 1)).normalized()
			var basis := Basis(lean_axis, deg_to_rad(rng.randf_range(0.0, 2.5))) * Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(scale * sw, scale * sh, scale * sw))
			var xf := Transform3D(basis, Vector3(x, y - 0.3, z))
			# Far LOD: the shared cone or blob, sized to this kind.
			var fs: Vector2
			if is_conifer:
				var ck: Dictionary = CONIFERS[kind]
				fs = Vector2(float(ck.r0) / 2.9 * (0.8 if ck.pine else 1.0), float(ck.h) / 13.0)
			else:
				var bk: Dictionary = BROADLEAVES[int(FANTASY_BROAD[kind].shape) if fantasy else kind]
				fs = Vector2((bk.rad as Vector3).x / 3.3, (float(bk.cy) + (bk.rad as Vector3).y) / 9.0)
			var xf_far := Transform3D(basis * Basis.from_scale(Vector3(fs.x, fs.y, fs.x)), xf.origin)
			var far_tint := tint
			if fantasy and not is_conifer:
				far_tint = tint * (FANTASY_BROAD[kind].far as Color)
			gen.add_tree(x, z)
			var crown: float = CONIFERS[kind].r0 if is_conifer else (BROADLEAVES[int(FANTASY_BROAD[kind].shape) if fantasy else kind].rad as Vector3).x
			crowns.append(Vector3(x, z, crown * scale * sw))
			var ci := clampi(int((x + WorldGen.HALF) / cell_size), 0, grid - 1)
			var cj := clampi(int((z + WorldGen.HALF) / cell_size), 0, grid - 1)
			var cell: Dictionary = (conifer_cells if is_conifer else broad_cells)[cj * grid + ci]
			if not cell.has(kind):
				cell[kind] = []
			cell[kind].append([xf, tint, xf_far, far_tint])
	_scatter.conifers = conifer_cells
	_scatter.broad = broad_cells
	_scatter.canopy = _canopy_mask(crowns)


## R8 map, 2 m cells: 255 under a tree's crown, fading out past its rim. The
## terrain lays litter and moss there, the grass thins and herbs of the wood grow.
func _canopy_mask(crowns: PackedVector3Array) -> PackedByteArray:
	var cell := WorldGen.SIZE / CANOPY_RES
	var bytes := PackedByteArray()
	bytes.resize(CANOPY_RES * CANOPY_RES)
	for c in crowns:
		var reach := c.z * 2.1   # where crowns come close, the floor closes up between them
		var i0 := maxi(0, int((c.x - reach + WorldGen.HALF) / cell))
		var i1 := mini(CANOPY_RES - 1, int((c.x + reach + WorldGen.HALF) / cell))
		for j in range(maxi(0, int((c.y - reach + WorldGen.HALF) / cell)), mini(CANOPY_RES - 1, int((c.y + reach + WorldGen.HALF) / cell)) + 1):
			var dz := -WorldGen.HALF + (j + 0.5) * cell - c.y
			for i in range(i0, i1 + 1):
				var dx := -WorldGen.HALF + (i + 0.5) * cell - c.x
				var v := int(255.0 * smoothstep(reach, c.z * 0.8, sqrt(dx * dx + dz * dz)))
				if v > bytes[j * CANOPY_RES + i]:
					bytes[j * CANOPY_RES + i] = v
	return bytes


## 0..1: how much crown stands over this spot (after the world is built).
static func canopy_at(x: float, z: float) -> float:
	if canopy.is_empty():
		return 0.0
	var cell := WorldGen.SIZE / CANOPY_RES
	var i := clampi(int((x + WorldGen.HALF) / cell), 0, CANOPY_RES - 1)
	var j := clampi(int((z + WorldGen.HALF) / cell), 0, CANOPY_RES - 1)
	return canopy[j * CANOPY_RES + i] / 255.0


func _canopy_at(x: float, z: float) -> float:
	var cell := WorldGen.SIZE / CANOPY_RES
	var i := clampi(int((x + WorldGen.HALF) / cell), 0, CANOPY_RES - 1)
	var j := clampi(int((z + WorldGen.HALF) / cell), 0, CANOPY_RES - 1)
	return (_scatter.canopy as PackedByteArray)[j * CANOPY_RES + i] / 255.0


func _plant_trees(parent: Node3D) -> void:
	wait_for_scatter()
	var conifer_cells: Array = _scatter.conifers
	var broad_cells: Array = _scatter.broad
	var conifer := _conifer_mesh()
	var broad := _broadleaf_mesh()
	# Two variants of every conifer, told apart cell by cell: giving a cell both would
	# double its instance buffers.
	var conifer_kinds := []
	var conifer_others := []
	for k: Dictionary in CONIFERS:
		for variant in 2:
			var cm := _conifer_mesh_kind(k, variant)
			if fantasy:
				var fc: Dictionary = FANTASY_CONIFER
				_recolour_tree(cm, fc, true)
			(conifer_others if variant else conifer_kinds).append(cm)
	var broad_kinds := []
	if fantasy:
		for k: Dictionary in FANTASY_BROAD:
			var bm := _broadleaf_mesh_kind(BROADLEAVES[int(k.shape)])
			_recolour_tree(bm, k, false)
			broad_kinds.append(bm)
		# Far LOD: colour comes from the instances (one blob mesh for every kind).
		var far_mat := broad.surface_get_material(1) as ShaderMaterial
		far_mat.set_shader_parameter("base_col", Color(0.18, 0.18, 0.18))
		far_mat.set_shader_parameter("tip_col", Color(0.42, 0.42, 0.42))
		var cfar := conifer.surface_get_material(1) as ShaderMaterial
		cfar.set_shader_parameter("base_col", FANTASY_CONIFER.base)
		cfar.set_shader_parameter("tip_col", FANTASY_CONIFER.tip)
	else:
		for k: Dictionary in BROADLEAVES:
			broad_kinds.append(_broadleaf_mesh_kind(k))
	broad_meshes = broad_kinds
	conifer_meshes = conifer_kinds
	var conifer_solids := []
	for k: Dictionary in CONIFERS:
		conifer_solids.append(_solid_shadow(k, true))
	var broad_solids := []
	for i in broad_kinds.size():
		var shape := int(FANTASY_BROAD[i].shape) if fantasy else i
		broad_solids.append(_solid_shadow(BROADLEAVES[shape], false))
	var root := TreeShadows.new()
	root.name = "Trees"
	parent.add_child(root)
	for c in conifer_cells.size():
		var trees: Array[MultiMeshInstance3D] = []
		var solids := []
		for pair: Array in [[conifer_cells[c], conifer_kinds, conifer_solids, conifer], [broad_cells[c], broad_kinds, broad_solids, broad]]:
			var cell: Dictionary = pair[0]
			var far_items := []
			for kind: int in cell:
				var mesh: Mesh = pair[1][kind]
				var solid: PackedVector3Array = pair[2][kind]
				var far_scale := Vector3.ONE
				if pair[3] == conifer and hash(Vector2i(c, kind)) & 1:
					mesh = conifer_others[kind]
				elif pair[3] == broad and not fantasy and _grows_rowan(c, kind, cell[kind]):
					mesh = broad_kinds[ROWAN]
					solid = broad_solids[ROWAN]
					far_scale = ROWAN_FAR
				trees.append(_add_multimesh(root, mesh, cell[kind], NEAR_TREES, true, 0.0, TreeShadows.HAS_STAND_IN))
				solids.append([solid, cell[kind]])
				for it: Array in cell[kind]:
					far_items.append([(it[2] as Transform3D).scaled_local(far_scale), it[3]])
			# Far trees start beyond the shadow distance of every preset: no shadows.
			_add_multimesh(root, pair[3], far_items, 3000.0, false, NEAR_TREES)
		root.add_cell(trees, solids)
	_plant_undergrowth(parent)


## Rowans take no places of their own: they stand where birches stood, or beeches at
## the edge of the wood, a cell's worth at a time (a second MultiMesh per cell for
## single trees would double the instance buffers).
func _grows_rowan(c: int, kind: int, items: Array) -> bool:
	var roll := hash(Vector2i(c, 100 + kind)) % 100
	if kind == BIRCH:
		return roll < 15
	if kind != 0 or roll >= 8:
		return false
	var forest := 0.0
	for it: Array in items:
		var at := (it[0] as Transform3D).origin
		forest += gen.forest_noise(at.x, at.z)
	return forest / items.size() < 0.2


# --- Undergrowth --------------------------------------------------------------
# Shrubs, saplings and young spruces along the forest edges, between the trunks and
# in loose groups on the meadows: without them a wood ends in a row of bare trunks.

## r spread and h height in metres, n leaf sprays, size their length, up: how
## steeply the stems rise.
## stems: upright branches from the ground (their lean from, to, in degrees, and length);
## n sprays of the atlas cells in `lobes` clumps above `foot` (share of the height).
const SHRUBS := [
	{seed = 31, r = 1.25, h = 2.0, n = 34, size = Vector2(0.75, 1.15), up = 1.0, tint = Color(0.86, 0.94, 0.7),     # hazel
		stems = 7, lean = Vector2(8, 34), stem = 1.75, lobes = 5, foot = 0.38, cells = [LEAF_DENSE, LEAF_LOOSE, LEAF_SIDE]},
	{seed = 32, r = 1.15, h = 0.95, n = 14, size = Vector2(0.5, 0.75), up = 0.5, tint = Color(0.72, 0.82, 0.62),    # bramble: low and wide
		stems = 16, lean = Vector2(30, 68), stem = 1.15, lobes = 4, foot = 0.3, cells = [LEAF_SHRUB]},
	{seed = 33, r = 0.75, h = 3.4, n = 34, size = Vector2(0.65, 0.95), up = 2.0, tint = Color(1.0, 1.04, 0.74),     # sapling
		stems = 4, lean = Vector2(3, 14), stem = 2.9, lobes = 6, foot = 0.34, cells = [LEAF_ROWAN, LEAF_ROWAN + 1, LEAF_ROWAN + 2]},
]
const UNDERGROWTH_RANGE := 260.0


func _shrub_mesh(k: Dictionary) -> ArrayMesh:
	var r := RandomNumberGenerator.new()
	r.seed = int(k.seed)
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var spread: float = k.r
	var height: float = k.h
	var size_r: Vector2 = k.size
	var cells: Array = k.cells
	# Clumps of sprays at uneven places: a ragged outline, with sky between them.
	var lobes := []
	for i in int(k.lobes):
		var a := i * 2.4 + r.randf_range(-0.6, 0.6)
		var out := sqrt((i + 0.3) / float(k.lobes))
		var at := Vector3(cos(a) * out * spread * 0.75, height * lerpf(float(k.foot) + 0.1, 0.9, 1.0 - out * r.randf_range(0.5, 1.0)), sin(a) * out * spread * 0.75)
		lobes.append([at, spread * r.randf_range(0.32, 0.62)])
	var near := 0
	for far in 2:
		if far == 1:
			near = _vertex_count(st)
		# The branches from the ground: they show the stems at the open foot.
		var stems := int(k.stems) if far == 0 else int(k.stems) / 2
		for i in stems:
			var a := i * TAU / stems + r.randf_range(-0.5, 0.5)
			var lean := deg_to_rad(r.randf_range((k.lean as Vector2).x, (k.lean as Vector2).y))
			var out := Vector3(cos(a) * sin(lean), cos(lean), sin(a) * sin(lean))
			var w := out.cross(Vector3(r.randfn(), r.randfn() * 0.3, r.randfn())).normalized()
			var size := float(k.stem) * r.randf_range(0.75, 1.1)
			var base := Vector3(cos(a), 0.0, sin(a)) * spread * r.randf_range(0.05, 0.3) - Vector3(0, 0.06, 0)
			var hw := w * size * (0.5 if far == 0 else 0.62)
			_card(st, base + out * size - hw, base + out * size + hw, base + hw, base - hw, Vector3(0, -0.3, 0), 0.4, 0.95, 0.55, _leaf_rect(LEAF_SHRUB))
		var n := int(k.n) if far == 0 else int(int(k.n) * 0.4)
		for c in n:
			var lobe: Array = lobes[c % lobes.size()]
			var d := Vector3(r.randfn(), r.randfn() * 0.8, r.randfn()).normalized()
			var p: Vector3 = (lobe[0] as Vector3) + d * float(lobe[1]) * r.randf_range(0.45, 1.05)
			p.y = maxf(p.y, height * float(k.foot))
			var out := (d + Vector3.UP * float(k.up) * r.randf_range(0.4, 1.0)).normalized()
			var w := out.cross(Vector3(r.randfn(), r.randfn() * 0.4, r.randfn())).normalized()
			var size := r.randf_range(size_r.x, size_r.y) * (1.0 if far == 0 else 1.55)
			var base := p - out * size * 0.55
			base.y = maxf(base.y, height * float(k.foot) * 0.6)
			var hw := w * size * 0.5
			var shade := lerpf(0.5, 1.0, clampf(p.y / height * 0.8 + Vector2(p.x, p.z).length() / spread * 0.3, 0.0, 1.0))
			_card(st, base + out * size - hw, base + out * size + hw, base + hw, base - hw, Vector3(0, -0.3, 0), 0.4, shade, shade, _leaf_rect(int(cells[r.randi() % cells.size()])))
	var leaves := _card_material("leaf_atlas", height * 1.6, 0.012)
	leaves.set_shader_parameter("along_uv2", true)
	leaves.set_shader_parameter("tint", k.tint)
	leaves.set_shader_parameter("mip_alpha_boost", 0.3)
	leaves.set_shader_parameter("flutter", 0.02)
	leaves.set_shader_parameter("under_canopy", true)
	_commit_lod(st, mesh, leaves, near, near, _vertex_count(st))
	return mesh


## Near the roads and trails only, from its own random numbers: the trees and rocks
## stand where they always stood.
func _scatter_undergrowth() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 9917
	var cell := 64.0
	var cells := {}       # Vector3i(cell x, cell z, kind) -> [[transform, tint], ...]
	var taken := {}       # one plant in 1.8 m
	for rd in gen.roads:
		var trail := rd.surface == RidePhysics.SURFACE_TRAIL
		for k in range(0, rd.points.size() - (0 if rd.closed else 1), 2):
			var p := rd.points[k]
			var ahead := rd.points[(k + 1) % rd.points.size()] - p
			ahead.y = 0.0
			ahead = ahead.normalized()
			var right := ahead.cross(Vector3.UP)
			for c in 11:
				var side := -1.0 if r.randf() < 0.5 else 1.0
				var lateral := (3.2 if trail else 8.5) + pow(r.randf(), 1.5) * 85.0
				var q := p + right * side * lateral + ahead * r.randf_range(-4.5, 4.5)
				var roll := r.randf()
				var pick := r.randf()
				var f := gen.forest_noise(q.x, q.z)
				var edge := smoothstep(-0.16, 0.06, f) * (1.0 - smoothstep(0.16, 0.34, f))
				var clump := smoothstep(0.1, 0.4, gen._forest.get_noise_2d(q.x * 4.3 + 900.0, q.z * 4.3))
				var chance := maxf(edge * 0.8, smoothstep(0.12, 0.3, f) * 0.4) + clump * 0.16
				if volcano:
					chance *= 0.25
				elif fantasy:
					chance *= 0.6
				if roll > chance:
					continue
				var key := Vector2i(roundi(q.x / 1.8), roundi(q.z / 1.8))
				if taken.has(key) or absf(q.x) > WorldGen.HALF - 4.0 or absf(q.z) > WorldGen.HALF - 4.0:
					continue
				q.y = gen.height_at(q.x, q.z)
				if q.y < 1.2 or q.y > 380.0 or gen.road_distance(q.x, q.z) < 7.5 or gen.trail_distance(q.x, q.z) < 2.8:
					continue
				if gen.near_site(q.x, q.z, 2.0) or gen.river_near(q.x, q.z, 1.5) or gen.lake_distance(q.x, q.z) < 1.04 or gen.normal_at(q.x, q.z).y < 0.78:
					continue
				if volcano:
					var gc := gen.ground_at(q.x, q.z)
					if gc.r > 0.35 or gc.g > 0.05 or gc.b > 0.2 or gc.a > 0.3:
						continue
				taken[key] = true
				var high := smoothstep(60.0, 240.0, q.y)
				var kind := 0
				if pick < (0.12 + 0.4 * high) * (0.3 if fantasy else 1.0):
					kind = 3      # young spruce
				elif pick < 0.45 + 0.3 * high:
					kind = 1
				elif pick > 0.82:
					kind = 2
				var s := r.randf_range(0.65, 1.25)
				if kind == 3:
					s *= 0.34
				var basis := Basis(Vector3.UP, r.randf() * TAU).scaled(Vector3(s * r.randf_range(0.85, 1.2), s, s * r.randf_range(0.85, 1.2)))
				var tint := Color.from_hsv(r.randf_range(0.15, 0.3), r.randf_range(0.0, 0.3), r.randf_range(0.8, 1.15))
				var ck := Vector3i(floori(q.x / cell), floori(q.z / cell), kind)
				if not cells.has(ck):
					cells[ck] = []
				cells[ck].append([Transform3D(basis, q - Vector3(0, 0.06, 0)), tint])
	_scatter.undergrowth = cells


## Herbs beside the paths and branches lying in the wood, from their own random
## numbers. Nettles stand in groups at the wood's edge and by buildings, dandelions
## in the meadows beside roads, periwinkle and other weeds under the trees.
func _scatter_herbs() -> void:
	var r := RandomNumberGenerator.new()
	r.seed = 9918
	var cells := {}   # Vector3i(cell x, cell z, kind) -> [[transform, tint], ...]
	var taken := {}   # one group in 3 m
	for rd in gen.roads:
		var trail := rd.surface == RidePhysics.SURFACE_TRAIL
		var inner := 1.7 if trail else 5.0
		for k in range(0, rd.points.size() - 1, 2):
			var p := rd.points[k]
			var ahead := (rd.points[k + 1] - p) * Vector3(1, 0, 1)
			var right := ahead.normalized().cross(Vector3.UP)
			for c in 4:
				var side := -1.0 if r.randf() < 0.5 else 1.0
				var lateral := inner + r.randf() * (5.0 if c < 2 else 30.0)   # half of them by the verge, where they are seen
				var q := p + right * side * lateral + ahead * r.randf_range(-1.5, 1.5)
				var roll := r.randf()
				if absf(q.x) > WorldGen.HALF - 8.0 or absf(q.z) > WorldGen.HALF - 8.0:
					continue
				var key := Vector2i(roundi(q.x / 3.0), roundi(q.z / 3.0))
				if taken.has(key):
					continue
				var shade := _canopy_at(q.x, q.z)
				var f := gen.forest_noise(q.x, q.z)
				var kind := -1
				var chance := 0.0
				if shade > 0.55:
					kind = HERB_PERIWINKLE if r.randf() < 0.45 else HERB_WEED
					chance = 0.55
				elif f > -0.16 and f < 0.2:
					kind = HERB_NETTLE   # the wood's edge
					chance = 0.11
				elif c < 2 and lateral < 12.0 and f < -0.02:
					kind = HERB_DANDELION
					chance = 0.7 * smoothstep(0.0, 0.3, gen._forest.get_noise_2d(q.x * 3.7 - 700.0, q.z * 3.7)) + 0.12
				if volcano:
					chance *= 0.2 if kind == HERB_DANDELION else 0.0
				if kind < 0 or roll > chance:
					continue
				taken[key] = true
				_herb_group(cells, r, q, kind, inner - 0.3)
	# By the houses, where nobody mows.
	for s in gen.sites:
		if volcano or float(s.radius) > 14.0:
			continue
		for c in 3:
			var a := r.randf() * TAU
			var q: Vector3 = s.pos + Vector3(cos(a), 0.0, sin(a)) * (float(s.radius) + r.randf_range(0.3, 2.0))
			if r.randf() < 0.45:
				_herb_group(cells, r, q, HERB_NETTLE, 5.0)
	_scatter.herbs = cells

	# A few fallen branches under the trees.
	r.seed = 9919
	var branches := {}   # Vector3i(cell x, cell z, part) -> items
	for rd in gen.roads:
		for k in range(0, rd.points.size() - 1, 9):
			var p := rd.points[k]
			var right := (rd.points[k + 1] - p).normalized().cross(Vector3.UP)
			var q := p + right * (-1.0 if r.randf() < 0.5 else 1.0) * r.randf_range(6.0, 30.0)
			var roll := r.randf()
			var part := r.randi() % 3
			var size := r.randf_range(0.6, 1.2)
			var yaw := r.randf() * TAU
			if roll > 0.4 or absf(q.x) > WorldGen.HALF - 8.0 or absf(q.z) > WorldGen.HALF - 8.0 or _canopy_at(q.x, q.z) < 0.7:
				continue
			if gen.road_distance(q.x, q.z) < 5.5 or gen.trail_distance(q.x, q.z) < 2.2 or gen.near_site(q.x, q.z, 2.0) or gen.river_near(q.x, q.z, 2.0):
				continue
			q.y = gen.height_at(q.x, q.z)
			var up := gen.normal_at(q.x, q.z)
			if q.y < 1.5 or up.y < 0.8 or gen.lake_distance(q.x, q.z) < 1.05:
				continue
			var at := Transform3D(Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, yaw).scaled(Vector3.ONE * size), q + Vector3(0, 0.05, 0))
			var ck := Vector3i(floori(q.x / 64.0), floori(q.z / 64.0), part)
			if not branches.has(ck):
				branches[ck] = []
			branches[ck].append([at, Color.WHITE])
	_scatter.branches = branches


## A few plants of one kind round `at`; the whole cell uses one of the three scans
## of a kind, to keep the number of MultiMeshes down.
func _herb_group(cells: Dictionary, r: RandomNumberGenerator, at: Vector3, kind: int, inner: float) -> void:
	var count := r.randi_range(8, 13) if kind == HERB_NETTLE else r.randi_range(3, 7)   # nettles stand thick
	var spread := 0.9 if kind == HERB_DANDELION else (0.45 if kind == HERB_NETTLE else 0.6)
	for n in count:
		var q := at + Vector3(r.randfn() * spread, 0.0, r.randfn() * spread)
		var size: float = HERB_SCALE[kind] * r.randf_range(0.7, 1.25)
		var yaw := r.randf() * TAU
		var tint := Color.from_hsv(r.randf_range(0.14, 0.3), r.randf_range(0.0, 0.18), r.randf_range(1.1, 1.4))   # the scans are dim
		if gen.road_distance(q.x, q.z) < maxf(inner, 4.8) or gen.trail_distance(q.x, q.z) < 1.2 or gen.near_site(q.x, q.z, 0.2) or gen.river_near(q.x, q.z, 1.0):
			continue
		q.y = gen.height_at(q.x, q.z)
		if q.y < 1.2 or q.y > 380.0 or gen.lake_distance(q.x, q.z) < 1.04 or gen.normal_at(q.x, q.z).y < 0.75:
			continue
		var ck := Vector3i(floori(at.x / HERB_CELL), floori(at.z / HERB_CELL), kind)
		if not cells.has(ck):
			cells[ck] = []
		cells[ck].append([Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * size), q - Vector3(0, 0.02, 0)), tint])


func _plant_herbs(parent: Node3D) -> void:
	var meshes: Array = []   # per kind, three scans
	var total := 0
	for kind in HERBS.size():
		var mat := _card_material("herb_" + HERBS[kind], 0.2, 0.05)
		mat.set_shader_parameter("flutter", 0.002)
		mat.set_shader_parameter("alpha_cut", 0.35)
		mat.set_shader_parameter("mip_alpha_boost", 0.3)
		mat.set_shader_parameter("canopy_scatter", 0.15)
		mat.set_shader_parameter("translucency", 0.8)
		mat.set_shader_parameter("under_canopy", true)
		var scans: Array[Mesh] = []
		for variant in 3:
			scans.append(_herb_mesh("res://assets/forest/herb_%s_%d.glb" % [HERBS[kind], variant], mat))
		meshes.append(scans)
	var root := Node3D.new()
	root.name = "Herbs"
	parent.add_child(root)
	var cells: Dictionary = _scatter.herbs
	for key: Vector3i in cells:
		var mesh: Mesh = meshes[key.z][absi(hash(key)) % 3]
		if mesh == null:
			continue
		total += cells[key].size()
		_add_multimesh(root, mesh, cells[key], 200.0, false).set_meta("herb", true)
	var parts: Array[Mesh] = []
	for part in 3:
		parts.append(TrailBuilder.scan_mesh("dry_branches_medium_01", part))
	var branches: Dictionary = _scatter.branches
	for key: Vector3i in branches:
		if parts[key.z] != null:
			_add_multimesh(root, parts[key.z], branches[key], 45.0 + BRANCH_MARGIN, false)
	print("herbs: ", total, " in ", cells.size(), " cells, branches in ", branches.size())


## A scanned herb, lit as one soft plant rather than leaf by leaf (as the ferns).
func _herb_mesh(path: String, mat: Material) -> Mesh:
	if not ResourceLoader.exists(path):
		return null
	var inst := (load(path) as PackedScene).instantiate()
	var mi := inst.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var arrays := mi.mesh.surface_get_arrays(0)
	var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for k in norms.size():
		var nrm := norms[k] if norms[k].y >= 0.0 else -norms[k]
		norms[k] = (nrm * 0.5 + Vector3(verts[k].x, 0.05, verts[k].z).normalized() * 0.4 + Vector3.UP * 0.6).normalized()
	arrays[Mesh.ARRAY_NORMAL] = norms
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, mat)
	inst.free()
	return mesh


func _plant_undergrowth(parent: Node3D) -> void:
	var meshes: Array[ArrayMesh] = []
	for k: Dictionary in SHRUBS:
		meshes.append(_shrub_mesh(k))
	meshes.append(conifer_meshes[4])
	var root := Node3D.new()
	root.name = "Undergrowth"
	parent.add_child(root)
	for key: Vector3i in _scatter.undergrowth:
		_add_multimesh(root, meshes[key.z], _scatter.undergrowth[key], UNDERGROWTH_RANGE)
	_plant_herbs(parent)


const NEAR_TREES := 650.0


func _add_multimesh(root: Node3D, mesh: Mesh, items: Array, view_range: float, shadows := true, view_begin := 0.0, alpha := 1.0) -> MultiMeshInstance3D:
	if items.is_empty():
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = items.size()
	for n in items.size():
		mm.set_instance_transform(n, items[n][0])
		var colour: Color = items[n][1]
		if alpha < 1.0:
			colour.a = alpha   # marks a tree with a shadow stand-in
		mm.set_instance_color(n, colour)
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.visibility_range_begin = view_begin
	mmi.visibility_range_begin_margin = 60.0 if view_begin > 0.0 else 0.0
	mmi.visibility_range_end = view_range
	mmi.visibility_range_end_margin = 60.0
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mmi)
	return mmi


# --- Grass -------------------------------------------------------------------

func _grass_clump_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	var r := RandomNumberGenerator.new()
	r.seed = 7
	for b in 14:
		var base := Vector3(r.randf_range(-0.35, 0.35), 0.0, r.randf_range(-0.35, 0.35))
		var h := r.randf_range(0.35, 0.75)
		var w := r.randf_range(0.035, 0.06)
		var dir := Basis(Vector3.UP, r.randf() * TAU)
		var lean := Vector3(r.randf_range(-0.15, 0.15), 0.0, r.randf_range(-0.15, 0.15))
		var start := verts.size()
		for s in 4:
			var t := s / 3.0
			var ww := w * (1.0 - t * 0.85)
			var off := lean * t * t * h
			verts.append(base + dir * Vector3(-ww, t * h, 0.0) + off)
			verts.append(base + dir * Vector3(ww, t * h, 0.0) + off)
			uvs.append(Vector2(0.0, t))
			uvs.append(Vector2(1.0, t))
		for s in 3:
			var a := start + s * 2
			idx.append_array([a, a + 2, a + 1, a + 1, a + 2, a + 3])
	var norms := PackedVector3Array()
	norms.resize(verts.size())
	norms.fill(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, _foliage_material(Color(0.16, 0.26, 0.07), Color(0.55, 0.62, 0.24), 0.75, 0.22, true))
	return mesh


func _build_grass(parent: Node3D) -> void:
	var mesh := _grass_card_mesh("grass_card")
	var meadow := _grass_card_mesh("meadow_card")
	var meadow_batch: Array = []
	var root := Node3D.new()
	root.name = "Grass"
	parent.add_child(root)
	var batch: Array = []
	var walk: Array = []   # [point, next point] every 8 m on every road
	for rd in gen.roads:
		for k in range(0, rd.points.size() - (0 if rd.closed else 1), 2):
			walk.append([rd.points[k], rd.points[(k + 1) % rd.points.size()]])
	for wk: Array in walk:
		var p: Vector3 = wk[0]
		var nxt: Vector3 = wk[1]
		var tangent := (nxt - p)
		tangent.y = 0.0
		tangent = tangent.normalized()
		var right := tangent.cross(Vector3.UP)
		for c in 46:
			var side := -1.0 if rng.randf() < 0.5 else 1.0
			var lateral := pow(rng.randf(), 1.6) * 38.0 + 5.2
			var pos := p + right * side * lateral + tangent * rng.randf_range(-4.0, 4.0)
			pos.y = gen.height_at(pos.x, pos.z)
			if pos.y < WorldGen.WATER_LEVEL + 0.25:
				continue
			if gen.normal_at(pos.x, pos.z).y < 0.82 or gen.near_site(pos.x, pos.z, -1.0) or gen.road_distance(pos.x, pos.z) < 5.2 or gen.river_near(pos.x, pos.z, 1.5):
				continue
			var s := rng.randf_range(0.7, 1.4)
			var xf := Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s * rng.randf_range(0.8, 1.3), s)), pos)
			var col := Color.from_hsv(rng.randf_range(0.14, 0.24), rng.randf_range(0.0, 0.25), rng.randf_range(0.85, 1.1), 1.0)
			(meadow_batch if rng.randf() < 0.22 else batch).append([xf, col])
		if batch.size() > 1500:
			_add_multimesh(root, mesh, batch, 420.0, false)
			batch = []
		if meadow_batch.size() > 600:
			_add_multimesh(root, meadow, meadow_batch, 420.0, false)
			meadow_batch = []
	_add_multimesh(root, mesh, batch, 420.0, false)
	_add_multimesh(root, meadow, meadow_batch, 420.0, false)

# --- Buildings (Meshy hero assets) ----------------------------------------------

const BUILDING_DIR := "res://assets/buildings/"
## Target footprint: longest horizontal side in metres.
const BUILDING_SIZE := {chapel = 12.0, farmhouse = 17.0, barn = 15.0, hut = 11.0, church = 13.0, turf = 14.0, lighthouse = 6.5}
## Kinds that reuse another kind's model.
const BUILDING_MODEL := {hut = "farmhouse"}
## Enchanted realm: site kind -> model (the summit chapel becomes the castle).
const FANTASY_MODEL := {chapel = "fantasy_shrine", summit = "fantasy_castle", farmhouse = "fantasy_cottage",
	barn = "fantasy_tower", hut = "fantasy_cottage"}
const FANTASY_SIZE := {fantasy_shrine = 13.0, fantasy_castle = 31.0, fantasy_cottage = 15.0, fantasy_tower = 8.5}
## Fire and ice: site kind -> model.
const VOLCANO_MODEL := {church = "volcano_church", farmhouse = "volcano_farmhouse", barn = "volcano_barn",
	turf = "volcano_turf", lighthouse = "volcano_lighthouse", hut = "volcano_turf"}
const VOLCANO_SIZE := {volcano_church = 14.0, volcano_farmhouse = 15.0, volcano_barn = 19.0, volcano_turf = 15.0, volcano_lighthouse = 6.5}


func _build_buildings(parent: Node3D) -> void:
	var root := Node3D.new()
	root.name = "Buildings"
	parent.add_child(root)
	var cache := {}
	for s in gen.sites:
		var kind: String = s.kind
		if not BUILDING_SIZE.has(kind):
			continue   # e.g. the crop field: no building
		if fantasy:
			kind = "summit" if kind == "chapel" and (s.pos as Vector3).is_equal_approx(gen.summit) else kind
			kind = FANTASY_MODEL.get(kind, kind)
		elif volcano:
			kind = VOLCANO_MODEL.get(kind, kind)
		if not cache.has(kind):
			var path: String = BUILDING_DIR + str(BUILDING_MODEL.get(kind, kind)) + ".glb"
			var size: float = FANTASY_SIZE.get(kind, VOLCANO_SIZE.get(kind, BUILDING_SIZE.get(kind, 12.0)))
			cache[kind] = _prepare_building(load(path), size) if ResourceLoader.exists(path) else null
		var proto: Node3D = cache[kind]
		if proto == null:
			continue
		var b: Node3D = proto.duplicate()
		b.name = kind.capitalize()
		root.add_child(b)
		b.transform = Transform3D(Basis(Vector3.UP, s.yaw + rng.randf_range(-0.08, 0.08)), s.pos)
	for proto in cache.values():
		if proto:
			(proto as Node).free()


## Scale to size, put the floor at y=0 (base slightly sunk) and centre it;
## swap the imported materials for the horizon/cloud-shadow aware shader.
func _prepare_building(scene: PackedScene, size: float) -> Node3D:
	var inst := scene.instantiate() as Node3D
	var box := AABB()
	var first := true
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		var xf := _rel_xf(inst, m)
		var bb := xf * m.get_aabb()
		box = bb if first else box.merge(bb)
		first = false
	ActorMaterial.convert_tree(inst)
	var k := size / maxf(box.size.x, box.size.z)
	var holder := Node3D.new()
	holder.add_child(inst)
	inst.scale = Vector3.ONE * k
	var c := box.get_center() * k
	inst.position = Vector3(-c.x, -box.position.y * k - 0.35, -c.z)
	return holder


func _rel_xf(root: Node3D, n: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = n
	while cur != root and cur is Node3D:
		xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf

# --- Rocks (Poly Haven scans, CC0, decimated by tools/blender_rocks.py) ----------

const ROCK_DIR := "res://assets/rocks/"
const ROCKS := ["namaqualand_boulder_02", "namaqualand_boulder_03", "namaqualand_boulder_04", "rock_moss_set_01_0",
	"rock_moss_set_01_1", "rock_moss_set_01_2", "rock_moss_set_01_3", "rock_moss_set_01_4", "rock_moss_set_01_5",
	"rock_moss_set_02_1", "rock_moss_set_02_3", "rock_moss_set_02_4", "rock_moss_set_02_5", "rock_moss_set_02_6"]


## Rock mesh with the actor material, normalised so its longest side is 1 m.
func rock_mesh(name: String) -> Mesh:
	var path := ROCK_DIR + name + ".glb"
	if not ResourceLoader.exists(path):
		return null
	var inst := (load(path) as PackedScene).instantiate()
	var mi := inst.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var src := mi.mesh
	var bb := src.get_aabb()
	var k := 1.0 / maxf(bb.size.x, maxf(bb.size.y, bb.size.z))
	# Through an ImporterMesh to get LODs back: tens of thousands of rocks are in
	# view from the climb, and distant ones need only a fraction of the triangles.
	var imp := ImporterMesh.new()
	for s in src.get_surface_count():
		var arrays := src.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for v in verts.size():
			verts[v] = verts[v] * k
		arrays[Mesh.ARRAY_VERTEX] = verts
		var m := mi.get_active_material(s)
		var am := ActorMaterial.from_standard(m) if m else null
		if am is ShaderMaterial:
			am.set_shader_parameter("use_instance_color", true)
			am.set_shader_parameter("desaturate", 0.75)
			# The blocks broke off the cliffs: bring each scan to the stone of this map.
			var img: Image = (m as BaseMaterial3D).albedo_texture.get_image()
			if img.is_compressed():
				img.decompress()
			img.resize(1, 1, Image.INTERPOLATE_TRILINEAR)
			var mean := img.get_pixel(0, 0).srgb_to_linear().get_luminance()
			var stone: Vector3 = _cliff_set().base / mean
			am.set_shader_parameter("albedo", Color(stone.x, stone.y, stone.z).linear_to_srgb())
			am.set_shader_parameter("moss", 0.0 if name.begins_with("rock_moss") else 0.55)
		imp.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, am)
	imp.generate_lods(25.0, 60.0, [])
	inst.free()
	return imp.get_mesh()


func _scatter_rocks(kinds: int) -> void:
	if kinds == 0:
		return
	var scatter := FastNoiseLite.new()
	scatter.seed = 31
	scatter.frequency = 0.004
	var grid := 32   # 128 m cells: mesh LOD is chosen per cell
	var cell_size := WorldGen.SIZE / grid
	# [cell][mesh] -> items; small and large rocks get different view ranges.
	var small := {}
	var large := {}
	var spacing := 7.0
	var count := int(WorldGen.SIZE / spacing)
	var lava := 0.16 if volcano else 0.0     # most the lava fields can add to a chance
	var placed := 0
	for j in count:
		for i in count:
			var x := -WorldGen.HALF + (i + rng.randf()) * spacing
			var z := -WorldGen.HALF + (j + rng.randf()) * spacing
			var y := gen.height_at(x, z)
			if y < 1.0 or y > 700.0:
				continue
			# The roll first: most points miss every chance and need no further look.
			var roll := rng.randf()
			if roll > 0.54 + lava:
				continue
			var nrm := gen.normal_at(x, z)
			var slope := 1.0 - nrm.y
			var cluster := scatter.get_noise_2d(x, z) * 0.5 + 0.5
			# Most rocks on steep, rocky ground and scree; a few in clusters in the meadows.
			var p := 0.004 + 0.16 * smoothstep(0.08, 0.3, slope) + 0.05 * smoothstep(250.0, 450.0, y)
			p += 0.12 * smoothstep(0.7, 0.88, cluster) * (1.0 - smoothstep(0.15, 0.3, slope))
			if roll > p + 0.2001 + lava:
				continue
			# Talus: scree fans at the foot of steep faces.
			var steep_near := 0.0
			for o: Vector2 in [Vector2(18, 0), Vector2(-18, 0), Vector2(0, 18), Vector2(0, -18)]:
				steep_near = maxf(steep_near, 1.0 - gen.normal_at(x + o.x, z + o.y).y)
			var talus := smoothstep(0.22, 0.4, steep_near) * (1.0 - smoothstep(0.25, 0.4, slope))
			p += 0.2 * talus
			var gc := gen.ground_at(x, z) if volcano else Color(0, 0, 0, 0)
			p += 0.05 * gc.r + 0.1 * gc.g   # lava boulders
			if roll > p:
				continue
			var min_r := 5.0 if gen.near_trail_only(x, z) else 9.0
			# The steep faces are rock themselves (build_cliffs): blocks lie at their foot.
			if slope > 0.24 or gen.road_distance(x, z) < min_r or gen.near_site(x, z, 10.0) or gen.lake_distance(x, z) < 1.03 or gen.river_near(x, z, 1.0):
				continue
			var size := rng.randf_range(0.6, 1.5) * (1.0 + 2.0 * pow(rng.randf(), 3.0))
			size *= 1.0 + 1.2 * maxf(talus, smoothstep(0.12, 0.24, slope))   # big blocks under the cliffs
			var up := Vector3.UP.lerp(nrm, 0.85).normalized()
			var basis := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, rng.randf() * TAU)
			basis = basis.scaled(Vector3(size, size * rng.randf_range(0.7, 1.1), size))
			var xf := Transform3D(basis, Vector3(x, y - size * (0.2 + 0.7 * slope), z))   # the scans are open underneath
			var tint := Color.from_hsv(rng.randf_range(0.05, 0.12), rng.randf_range(0.0, 0.12), rng.randf_range(0.8, 1.05))
			if fantasy:   # pale, faintly lilac stone
				tint = Color.from_hsv(rng.randf_range(0.72, 0.92), rng.randf_range(0.03, 0.12), rng.randf_range(0.95, 1.2))
			elif volcano:   # dark basalt; orange and pink on the rhyolite
				tint = Color.from_hsv(rng.randf_range(0.03, 0.08), rng.randf_range(0.02, 0.1), rng.randf_range(0.9, 1.15))
				if gc.a > 0.4:
					tint = Color.from_hsv(rng.randf_range(0.03, 0.1), rng.randf_range(0.25, 0.5), rng.randf_range(1.7, 2.3))
			var mi := rng.randi() % kinds
			var ci := clampi(int((x + WorldGen.HALF) / cell_size), 0, grid - 1)
			var cj := clampi(int((z + WorldGen.HALF) / cell_size), 0, grid - 1)
			var key := (cj * grid + ci) * 64 + mi
			var bucket: Dictionary = large if size > 2.2 else small
			if not bucket.has(key):
				bucket[key] = []
			bucket[key].append([xf, tint])
			placed += 1
	_scatter.small = small
	_scatter.large = large
	print("rocks: ", placed)


func _plant_rocks(parent: Node3D, meshes: Array[Mesh]) -> void:
	# Waited for here, not sooner: the grass is built while the scatter still runs.
	wait_for_scatter()
	canopy = _scatter.canopy
	_share("gt_canopy", ImageTexture.create_from_image(Image.create_from_data(CANOPY_RES, CANOPY_RES, false, Image.FORMAT_R8, _scatter.canopy)))
	if meshes.is_empty():
		return
	var small: Dictionary = _scatter.small
	var large: Dictionary = _scatter.large
	var root := Node3D.new()
	root.name = "Rocks"
	parent.add_child(root)
	for key: int in small:
		_add_multimesh(root, meshes[key % 64], small[key], 500.0, false)
	for key: int in large:
		_add_multimesh(root, meshes[key % 64], large[key], 1500.0, true)


# --- Grass field (GPU, follows the camera) ---------------------------------------

const MASK_RES := 2048


func _build_grass_field(parent: Node3D) -> void:
	var field := GrassField.new()
	field.name = "GrassField"
	field.fantasy = fantasy
	field.volcano = volcano
	parent.add_child(field)
	_share("gt_trail", ImageTexture.create_from_image(_trail_mask()))
	field.setup(height_tex, _grass_mask(), noise_tex, func() -> Mesh: return _grass_card_mesh("grass_card"))


## R8 map, 1 m cells: distance to the centre line of the nearest trail, 4 m = 1.
func _trail_mask() -> Image:
	var res := int(WorldGen.SIZE)
	var bytes := PackedByteArray()
	bytes.resize(res * res)
	bytes.fill(255)
	for rd in gen.roads:
		if rd.surface != RidePhysics.SURFACE_TRAIL:
			continue
		for k in rd.points.size() - 1:
			var a := Vector2(rd.points[k].x, rd.points[k].z)
			var b := Vector2(rd.points[k + 1].x, rd.points[k + 1].z)
			var ab := b - a
			var l2 := maxf(ab.length_squared(), 1e-6)
			for j in range(maxi(0, int(minf(a.y, b.y) + WorldGen.HALF - 4.0)), mini(res, int(maxf(a.y, b.y) + WorldGen.HALF + 5.0))):
				for i in range(maxi(0, int(minf(a.x, b.x) + WorldGen.HALF - 4.0)), mini(res, int(maxf(a.x, b.x) + WorldGen.HALF + 5.0))):
					var p := Vector2(i + 0.5 - WorldGen.HALF, j + 0.5 - WorldGen.HALF)
					var d := int(p.distance_to(a + ab * clampf((p - a).dot(ab) / l2, 0.0, 1.0)) * 63.75)
					if d < bytes[j * res + i]:
						bytes[j * res + i] = d
	return Image.create_from_data(res, res, false, Image.FORMAT_R8, bytes)


## R8 mask, 2 m cells: 0 on the roads (+ shoulder) and building pads, 1 elsewhere.
func _grass_mask() -> Image:
	var cell := WorldGen.SIZE / MASK_RES
	# Clearance beyond the gravel shoulder of each road (trails: _trail_mask).
	var margin := PackedFloat32Array()
	margin.resize(MASK_RES * MASK_RES)
	margin.fill(99.0)
	var pts := gen.road_points
	var segs: Array = []   # [a, b, clear_inner]
	for rd in gen.roads:
		if rd.surface == RidePhysics.SURFACE_TRAIL:
			continue
		var n := rd.points.size()
		for k in (n if rd.closed else n - 1):
			segs.append([Vector2(rd.points[k].x, rd.points[k].z), Vector2(rd.points[(k + 1) % n].x, rd.points[(k + 1) % n].z), 4.4])
	# The fishing town's streets, the old road and the quay (volcano map).
	var town: Dictionary = gen.features.get("town", {})
	var lines: Array = town.get("streets", []) + town.get("stubs", []) + town.get("cracks", [])
	if town.has("harbour"):
		lines.append(town.harbour.quay)
	for line: PackedVector3Array in lines:
		for k in line.size() - 1:
			segs.append([Vector2(line[k].x, line[k].z), Vector2(line[k + 1].x, line[k + 1].z), 5.5])
	if gen.river != null:       # nothing grows in the riverbed
		var river := gen.river
		for k in river.mouth:
			segs.append([Vector2(river.points[k].x, river.points[k].z), Vector2(river.points[k + 1].x, river.points[k + 1].z), river.half + 0.5])
	for sg: Array in segs:
		var a: Vector2 = sg[0]
		var b: Vector2 = sg[1]
		var inner: float = sg[2]
		var reach := inner + 2.6
		var i0 := maxi(0, int((minf(a.x, b.x) - reach + WorldGen.HALF) / cell))
		var i1 := mini(MASK_RES - 1, int((maxf(a.x, b.x) + reach + WorldGen.HALF) / cell) + 1)
		var j0 := maxi(0, int((minf(a.y, b.y) - reach + WorldGen.HALF) / cell))
		var j1 := mini(MASK_RES - 1, int((maxf(a.y, b.y) + reach + WorldGen.HALF) / cell) + 1)
		var ab := b - a
		var l2 := maxf(ab.length_squared(), 1e-6)
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				var p := Vector2(-WorldGen.HALF + (i + 0.5) * cell, -WorldGen.HALF + (j + 0.5) * cell)
				var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
				var m := p.distance_to(a + ab * t) - inner
				var idx := j * MASK_RES + i
				if m < margin[idx]:
					margin[idx] = m
	var bytes := PackedByteArray()
	bytes.resize(MASK_RES * MASK_RES)
	for idx in margin.size():
		# Grass right up to the gravel shoulder (4.6 m); the mask has 2 m texels, so
		# the edge thins out over a metre or two like a real verge.
		bytes[idx] = int(255.0 * smoothstep(0.0, 1.5, margin[idx]))
	for s in gen.sites:
		var q: Vector3 = s.pos
		var r: float = s.radius + 2.0
		var i0 := maxi(0, int((q.x - r - 6.0 + WorldGen.HALF) / cell))
		var i1 := mini(MASK_RES - 1, int((q.x + r + 6.0 + WorldGen.HALF) / cell) + 1)
		var j0 := maxi(0, int((q.z - r - 6.0 + WorldGen.HALF) / cell))
		var j1 := mini(MASK_RES - 1, int((q.z + r + 6.0 + WorldGen.HALF) / cell) + 1)
		for j in range(j0, j1 + 1):
			for i in range(i0, i1 + 1):
				var p := Vector2(-WorldGen.HALF + (i + 0.5) * cell, -WorldGen.HALF + (j + 0.5) * cell)
				var m := smoothstep(r, r + 6.0, p.distance_to(Vector2(q.x, q.z)))
				var idx := j * MASK_RES + i
				bytes[idx] = mini(bytes[idx], int(255.0 * m))
	if OS.get_cmdline_user_args().has("--maskdebug"):
		for k: int in [250, 400, 650]:
			var rp := pts[k]
			var tg := (pts[k + 1] - rp).normalized()
			var right := tg.cross(Vector3.UP).normalized()
			var line := "road %d:" % k
			for off: float in [-9, -7, -5, -3, 0, 3, 5, 7, 9]:
				var q := rp + right * off
				var i := int((q.x + WorldGen.HALF) / cell)
				var j := int((q.z + WorldGen.HALF) / cell)
				line += " %d:%d" % [off, bytes[j * MASK_RES + i]]
			print(line)
	return Image.create_from_data(MASK_RES, MASK_RES, false, Image.FORMAT_R8, bytes)
