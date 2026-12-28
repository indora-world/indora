# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Landmarks
extends Node3D
## Roadside details (signposts, km stones, guardrails, telegraph poles, a jetty
## with boats, a balloon and a paraglider) and the valley's secrets, things to
## spot while riding. update() animates them and reports secrets just found.

const ACTOR := preload("res://shaders/actor.gdshader")
const CROP := preload("res://shaders/crop_field.gdshader")
const TV := preload("res://shaders/tv_screen.gdshader")
## How near the rider has to come to a secret to count as having seen it.
const SPOT_RANGE := {"lake_monster": 420.0, "ufo": 330.0, "yeti": 360.0, "gnomes": 60.0, "sofa": 40.0, "radar": 14.0, "graffiti": 9.0,
	"troll": 200.0, "hot_tub": 100.0, "elf_doors": 45.0, "lava_bbq": 90.0, "plane": 220.0, "hot_dog": 60.0,
	"frog_king": 90.0, "sword_stone": 45.0, "gingerbread": 80.0, "dragon_egg": 130.0}
const SIGN_NAMES := {"shore": "SIGN_SHORE", "climb": "SIGN_SUMMIT", "rim": "SIGN_RIM", "pass": "SIGN_COL", "lake": "SIGN_LAKE",
	"ring": "SIGN_RING", "coast": "SIGN_COAST", "crater": "SIGN_CRATER", "highland": "SIGN_HIGHLAND", "harbour": "SIGN_HARBOUR",
	"realm": "SIGN_REALM", "glade": "SIGN_GLADE", "castle": "SIGN_CASTLE", "star": "SIGN_STAR",
	"summit_east": "SIGN_SUMMIT", "pass_west": "SIGN_COL", "balcony": "SIGN_BALCONY",
	"castle_east": "SIGN_CASTLE", "star_east": "SIGN_STAR", "moon": "SIGN_MOON",
	"crater_west": "SIGN_CRATER", "highland_east": "SIGN_HIGHLAND",
	"forest_trail": "SIGN_FOREST_TRAIL", "ridge_trail": "SIGN_RIDGE_TRAIL",
	"whisper_trail": "SIGN_WHISPER_TRAIL", "crag_trail": "SIGN_CRAG_TRAIL",
	"lava_trail": "SIGN_LAVA_TRAIL", "cinder_trail": "SIGN_CINDER_TRAIL",
	"meadow_west": "SIGN_NORTH_MEADOW", "meadow": "SIGN_NORTH_MEADOW", "woods_lane": "SIGN_WOODS_LANE", "south_lane": "SIGN_SOUTH_LANE",
	"west_lane": "SIGN_WEST_LANE", "east_meadow": "SIGN_EAST_MEADOW", "north_meadow": "SIGN_NORTH_MEADOW", "moor": "SIGN_MOOR",
	"lagoon": "SIGN_LAGOON", "slope": "SIGN_SLOPE", "moss": "SIGN_MOSS", "dunes": "SIGN_DUNES",
	"headland": "SIGN_HEADLAND", "beach": "SIGN_BEACH", "plain": "SIGN_PLAIN"}
## Secrets per map (graffiti and the radar are on every map's climbs).
const MAP_SECRETS := {"valley": ["lake_monster", "ufo", "yeti", "gnomes", "sofa", "graffiti", "radar"],
	"volcano": ["troll", "hot_tub", "elf_doors", "lava_bbq", "plane", "hot_dog", "graffiti", "radar"],
	"fantasy": ["frog_king", "sword_stone", "gingerbread", "dragon_egg", "graffiti", "radar"]}
## Climbing roads per map (km stones, graffiti, the radar on the descent).
const CLIMB_IDS := {"valley": ["climb", "pass"], "volcano": ["crater", "highland"], "fantasy": ["castle", "star"]}
## The other roads with steep edges: guardrails like on the climbs.
const DESCENT_IDS := {"valley": ["summit_east", "pass_west", "balcony", "meadow_west", "meadow", "woods_lane", "west_lane"],
	"volcano": ["crater_west", "highland_east", "slope", "moss", "headland"], "fantasy": ["castle_east", "star_east", "moon", "north_meadow", "moor"]}

var gen: WorldGen
## WorldStyle id. The enchanted realm keeps the secrets but has wooden signs and
## no guardrails, telegraph wires or paraglider.
var style := WorldStyle.VALLEY
var _t := 0.0
var _rng := RandomNumberGenerator.new()
var _mats := {}
var _noise: NoiseTexture2D
## Secrets: id -> world position the rider has to come near (see update()).
var secret_pos := {}
## Debug views (--cam=secret --look=<id>): id -> [camera position, target].
var views := {}
## Speeds on the radar sign in mph.
var imperial := false
var traffic_sign_count := 0
var speed_sign_count := 0
var _found := {}

var _monster: Node3D
var _monster_hump: Array[Node3D] = []
var _monster_head: Node3D
var _monster_c := Vector3.ZERO
var _monster_up := 0.0
var _ufo: Node3D
var _ufo_base := Vector3.ZERO
var _ufo_lights: Array[MeshInstance3D] = []
var _ufo_glow: Array[StandardMaterial3D] = []
var _cow: Node3D
var _yeti_arm: Node3D
var _gnome_head: Node3D
var _gnome_yaw := 0.0
var _radar: Node3D
var _radar_digits: Label3D
var _radar_text: Label3D
var _boats: Array = []       # [node, base transform, phase]
var _balloon: Node3D
var _flame: MeshInstance3D
var _glider: Node3D
var _glider_c := Vector3.ZERO
var _graffiti: Array[Vector3] = []
var _extra: MapSecrets


## Indices of the map's two climbing roads.
func _climbs(with_descents := false) -> Array[int]:
	var out: Array[int] = []
	var ids: Array = CLIMB_IDS.get(gen.map, [])
	if with_descents:
		ids = ids + (DESCENT_IDS.get(gen.map, []) as Array)
	for id: String in ids:
		var ri := gen.road_index(id)
		if ri >= 0:
			out.append(ri)
	return out


## Merges static parts into one mesh per material: few draw calls. With a cell
## size, parts far apart go into separate meshes (one per grid cell), so that
## culling and visibility ranges work per neighbourhood.
class Batch:
	var cell := 0.0
	var groups := {}   # Vector2i -> {material: Parts}
	var built: Array[MeshInstance3D] = []

	static var _shapes := {}              # what shape() made
	static var _lock := Mutex.new()

	## Everything of one material in one cell. Boxes, cylinders and the like are
	## gathered here as plain arrays: SurfaceTool would fetch each from the renderer,
	## and a thread waits a whole frame for that (see MapBuild).
	class Parts:
		var verts := PackedVector3Array()
		var norms := PackedVector3Array()
		var uvs := PackedVector2Array()
		var idx := PackedInt32Array()
		var others: Array = []     # [mesh, transform]

		func commit(to: ArrayMesh) -> void:
			var st := SurfaceTool.new()
			if verts.is_empty():
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
			else:
				var arrays := []
				arrays.resize(Mesh.ARRAY_MAX)
				arrays[Mesh.ARRAY_VERTEX] = verts
				arrays[Mesh.ARRAY_NORMAL] = norms
				arrays[Mesh.ARRAY_TEX_UV] = uvs
				arrays[Mesh.ARRAY_INDEX] = idx
				st.create_from_arrays(arrays)
				st.generate_tangents()
			for o: Array in others:
				st.append_from(_indexed(o[0]), 0, o[1])
			st.commit(to)

		## SurfaceTool silently drops a mesh without indices when the others have them.
		static func _indexed(m: Mesh) -> Mesh:
			if not m is ArrayMesh or (m as ArrayMesh).surface_get_format(0) & Mesh.ARRAY_FORMAT_INDEX:
				return m
			var st := SurfaceTool.new()
			st.create_from(m, 0)
			st.index()
			return st.commit()

	func _init(cell_size := 0.0) -> void:
		cell = cell_size

	## `at` picks the cell (default: the part's origin).
	func add(mesh: Mesh, xf: Transform3D, mat: Material, at := Vector3.INF) -> void:
		var p := xf.origin if at == Vector3.INF else at
		var key := Vector2i.ZERO if cell <= 0.0 else Vector2i(floori(p.x / cell), floori(p.z / cell))
		if not groups.has(key):
			groups[key] = {}
		var tools: Dictionary = groups[key]
		if not tools.has(mat):
			tools[mat] = Parts.new()
		var parts: Parts = tools[mat]
		if not mesh is PrimitiveMesh:
			parts.others.append([mesh, xf])
			return
		var a := _shape(mesh)
		var first := parts.verts.size()
		var sized := xf.scaled_local((mesh as BoxMesh).size) if mesh is BoxMesh else xf
		parts.verts.append_array(sized * (a[Mesh.ARRAY_VERTEX] as PackedVector3Array))
		parts.norms.append_array(Transform3D(xf.basis, Vector3.ZERO) * (a[Mesh.ARRAY_NORMAL] as PackedVector3Array))
		parts.uvs.append_array(a[Mesh.ARRAY_TEX_UV])
		for i: int in a[Mesh.ARRAY_INDEX]:
			parts.idx.append(first + i)

	## The arrays of a shape, made once for all of the same measures (boxes: 1 m).
	static func _shape(mesh: PrimitiveMesh) -> Array:
		var key := mesh.get_class()
		if not mesh is BoxMesh:
			for p: Dictionary in mesh.get_property_list():
				if int(p.usage) & PROPERTY_USAGE_STORAGE and int(p.type) in [TYPE_FLOAT, TYPE_INT, TYPE_BOOL, TYPE_VECTOR2, TYPE_VECTOR3]:
					key += " %s" % mesh.get(p.name)
		_lock.lock()
		if not _shapes.has(key):
			_shapes[key] = BoxMesh.new().get_mesh_arrays() if mesh is BoxMesh else mesh.get_mesh_arrays()
		var a: Array = _shapes[key]
		_lock.unlock()
		return a

	func build(parent: Node3D, node_name: String, view_range := 0.0) -> MeshInstance3D:
		for key: Vector2i in groups:
			var tools: Dictionary = groups[key]
			var am := ArrayMesh.new()
			for mat: Material in tools:
				(tools[mat] as Parts).commit(am)
				am.surface_set_material(am.get_surface_count() - 1, mat)
			var mi := MeshInstance3D.new()
			mi.name = node_name if groups.size() == 1 else "%s_%d_%d" % [node_name, key.x, key.y]
			mi.mesh = am
			if view_range > 0.0:
				mi.visibility_range_end = view_range
				mi.visibility_range_end_margin = 40.0
				mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			parent.add_child(mi)
			built.append(mi)
		return built[0] if not built.is_empty() else null


func setup(world: WorldGen, rider_name := "") -> void:
	gen = world
	_rng.seed = 2718
	_noise = NoiseTexture2D.new()
	_noise.seamless = true
	_noise.width = 256
	_noise.height = 256
	var fn := FastNoiseLite.new()
	fn.frequency = 0.03
	_noise.noise = fn
	if gen.roads.is_empty():
		return
	var roadside := Batch.new(250.0)
	var wires := Batch.new(250.0)
	var fantasy := style == WorldStyle.FANTASY
	var valley := gen.map == "valley"
	_signposts(roadside)
	_km_stones(roadside)
	if not fantasy:
		_traffic_signs(roadside)
		_guardrails(roadside)
		_poles(roadside, wires)
	if gen.map == "volcano":
		_marker_posts(roadside)
	if not fantasy:
		var yards := Batch.new(250.0)
		_yard_props(yards)
		yards.build(self, "Yards", 170.0)
		for mi in yards.built:   # small things: a hard cut, no dither pass
			mi.visibility_range_end_margin = 0.0
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	roadside.build(self, "Roadside", 650.0)
	wires.build(self, "Wires", 380.0)
	for mi in wires.built:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if gen.pass_top != Vector3.INF:
		_view("hut", gen.pass_top + Vector3(45.0, 30.0, 45.0), gen.pass_top)
	_balloon_and_glider()
	_glider.visible = not fantasy
	if valley:
		_jetty_and_boats()
		_lake_monster()
		_ufo_field()
		_yeti()
		_gnome_army()
		_sofa()
	else:
		_extra = MapSecrets.new(self)
		_extra.build()
	_graffiti_paint(rider_name)
	_radar_sign()


# --- Helpers ---------------------------------------------------------------------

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


static func _cyl(r_top: float, r_bot: float, h: float, seg := 8) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = r_top
	c.bottom_radius = r_bot
	c.height = h
	c.radial_segments = seg
	c.rings = 1
	return c


static func _ball(r: float, h := -1.0, seg := 12) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0 if h < 0.0 else h
	s.radial_segments = seg
	s.rings = maxi(4, seg / 2)
	return s


## A MeshInstance3D child of `parent` (moving parts and one-offs).
func _part(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3, basis := Basis()) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.transform = Transform3D(basis, pos)
	parent.add_child(mi)
	return mi


## Basis whose +Z points along `face` (horizontal), +Y up.
static func _facing(face: Vector3) -> Basis:
	var z := Vector3(face.x, 0.0, face.z).normalized()
	return Basis(Vector3.UP.cross(z), Vector3.UP, z)


static var _bold: FontVariation


## Bold sign lettering (own copy: Ui pulls in the autoloads).
static func _font() -> FontVariation:
	if _bold == null:
		_bold = FontVariation.new()
		_bold.base_font = ThemeDB.fallback_font
		_bold.variation_embolden = 0.7
	return _bold


func _label(text: String, size: int, col: Color, pixel: float) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = _font()
	l.font_size = size
	l.outline_size = 0
	l.modulate = col
	l.pixel_size = pixel
	l.double_sided = false
	l.shaded = true
	l.alpha_cut = Label3D.ALPHA_CUT_DISCARD
	l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	l.visibility_range_end = 90.0   # sign lettering is unreadable further out
	return l


## [centre, flat forward, right] of a road at distance s.
func _frame(rd: WorldGen.Road, s: float) -> Array:
	var c := rd.sample(s)
	var a := rd.sample(s - 3.0)
	var b := rd.sample(s + 3.0)
	var f := Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()
	return [c, f, f.cross(Vector3.UP)]


func _view(id: String, cam: Vector3, target: Vector3) -> void:
	if not views.has(id):
		views[id] = [cam, target]


func _ground(p: Vector3) -> Vector3:
	var g := Vector3(p.x, gen.height_at(p.x, p.z), p.z)
	gen.props.append(g)
	return g


# --- Roadside details ------------------------------------------------------------

## Yellow hiking-style signposts where side roads branch off.
func _signposts(b: Batch) -> void:
	var fantasy := style == WorldStyle.FANTASY
	var yellow := _mat(Color(0.5, 0.33, 0.18), 0.85) if fantasy else _mat(Color(0.95, 0.76, 0.12), 0.6)
	var steel := _mat(Color(0.32, 0.22, 0.13), 0.9) if fantasy else _mat(Color(0.55, 0.56, 0.58), 0.5, 0.6)
	for rd in gen.roads:
		if not SIGN_NAMES.has(rd.id):
			continue
		for j: Dictionary in rd.joins:
			var main: WorldGen.Road = gen.roads[int(j.road)]
			if not SIGN_NAMES.has(main.id):
				continue
			var fr := _frame(main, float(j.s))
			var c: Vector3 = fr[0]
			var f: Vector3 = fr[1]
			var right: Vector3 = fr[2]
			var n := rd.points.size()
			var k0 := 0 if int(j.end) == 0 else n - 1
			var k1 := mini(k0 + 10, n - 1) if int(j.end) == 0 else maxi(k0 - 10, 0)
			var into := rd.points[k1] - rd.points[k0]
			into = Vector3(into.x, 0.0, into.z).normalized()
			var side := -signf(into.dot(right)) if absf(into.dot(right)) > 0.15 else 1.0
			var post := _ground(c + right * side * 7.2)
			b.add(_cyl(0.05, 0.05, 2.9), Transform3D(Basis(), post + Vector3.UP * 1.3), steel)
			var to_end := rd.length
			_board(b, yellow, post + Vector3.UP * 2.5, into, "%s  %.1f km" % [tr(SIGN_NAMES[rd.id]), to_end / 1000.0])
			_board(b, yellow, post + Vector3.UP * 2.2, f, tr(SIGN_NAMES[main.id]))
			_board(b, yellow, post + Vector3.UP * 1.9, -f, tr(SIGN_NAMES[main.id]))
			_view("sign", c - f * 12.0 - right * side * 2.0 + Vector3.UP * 2.2, post + Vector3.UP * 2.0)


## Realistic European road traffic signs (speed limits at village/climb/open-road
## transitions, sharp-bend warnings, steep-grade warnings, cyclists ahead, and
## shared-trail signs at MTB trailheads). Omitted on Enchanted Realm.
func _traffic_signs(b: Batch) -> void:
	traffic_sign_count = 0
	speed_sign_count = 0
	var steel := _mat(Color(0.56, 0.58, 0.60), 0.45, 0.72)
	var white := _mat(Color(0.95, 0.95, 0.94), 0.55)
	var red := _mat(Color(0.78, 0.08, 0.08), 0.52)
	var black := _mat(Color(0.07, 0.07, 0.08), 0.6)
	var blue := _mat(Color(0.08, 0.34, 0.68), 0.52)
	var placed: Array[Vector3] = []

	for rd in gen.roads:
		if rd.surface == RidePhysics.SURFACE_TRAIL:
			# Shared-trail (MTB + dog walkers) sign near each trailhead.
			for s_off: float in [24.0, rd.length - 24.0]:
				if s_off <= 8.0 or s_off >= rd.length - 8.0:
					continue
				var dir_s := 1.0 if s_off < rd.length * 0.5 else -1.0
				var fr := _frame(rd, s_off)
				var c: Vector3 = fr[0]
				var f: Vector3 = (fr[1] as Vector3) * dir_s
				var r: Vector3 = (fr[2] as Vector3) * dir_s
				var pos := _try_sign_spot(c + r * (rd.half_width + 1.05), rd, placed, 28.0)
				if pos == Vector3.INF:
					continue
				_add_shared_trail_sign(b, pos, -f, steel, blue, white)
				placed.append(pos)
				traffic_sign_count += 1
			continue

		# Paved road: place speed limit signs at zone changes & key stretches (both directions).
		for dir_s: float in [1.0, -1.0]:
			var prev_lim := -1
			var last_speed_s := -999.0
			var last_warn_s := -999.0
			var step := 20.0
			var dist := 60.0
			while dist < rd.length - 60.0:
				var s := dist if dir_s > 0.0 else rd.length - dist
				var lim := Route.road_speed_limit_kmh(gen, rd, s)
				var fr := _frame(rd, s)
				var c: Vector3 = fr[0]
				var f: Vector3 = (fr[1] as Vector3) * dir_s
				var r: Vector3 = (fr[2] as Vector3) * dir_s
				# Speed limit sign whenever zone changes (and once early on long main loops).
				var want_speed := lim > 0 and ((prev_lim > 0 and lim != prev_lim and dist - last_speed_s >= 150.0)
					or (last_speed_s < 0.0 and rd.length > 1400.0 and dist >= 100.0))
				if want_speed:
					var pos := _try_sign_spot(c + r * (rd.half_width + 1.35), rd, placed, 42.0)
					if pos != Vector3.INF:
						_add_speed_sign(b, pos, -f, lim, steel, red, white)
						placed.append(pos)
						last_speed_s = dist
						speed_sign_count += 1
						traffic_sign_count += 1
						prev_lim = lim
				elif prev_lim < 0 and lim > 0:
					prev_lim = lim

				# Warning signs (sharp bend, steep grade, cyclists sharing road).
				if dist - last_warn_s >= 260.0:
					var ahead_s := clampf(s + 50.0 * dir_s, 12.0, rd.length - 12.0)
					var turn := _road_turn(rd, ahead_s, dir_s)
					var g_ahead := _road_grade(rd, ahead_s, dir_s)
					if absf(turn) > 0.24:
						var pos := _try_sign_spot(c + r * (rd.half_width + 1.35), rd, placed, 42.0)
						if pos != Vector3.INF:
							_add_curve_sign(b, pos, -f, turn > 0.0, steel, red, white, black)
							placed.append(pos)
							last_warn_s = dist
							traffic_sign_count += 1
					elif absf(g_ahead) >= 7.0 and dist - last_warn_s >= 380.0:
						var pos := _try_sign_spot(c + r * (rd.half_width + 1.35), rd, placed, 42.0)
						if pos != Vector3.INF:
							_add_grade_sign(b, pos, -f, roundi(absf(g_ahead)), steel, red, white, black)
							placed.append(pos)
							last_warn_s = dist
							traffic_sign_count += 1
					elif rd.id in ["lake", "ring", "shore", "coast"] and int(dist) % 680 < 20:
						var pos := _try_sign_spot(c + r * (rd.half_width + 1.35), rd, placed, 42.0)
						if pos != Vector3.INF:
							_add_cyclist_sign(b, pos, -f, steel, red, white, black)
							placed.append(pos)
							last_warn_s = dist
							traffic_sign_count += 1
				dist += step


func _try_sign_spot(cand: Vector3, own_rd: WorldGen.Road, placed: Array[Vector3], min_sep: float) -> Vector3:
	if gen.lake_distance(cand.x, cand.z) < 1.03:
		return Vector3.INF
	for p: Vector3 in placed:
		if Vector2(cand.x - p.x, cand.z - p.z).length() < min_sep:
			return Vector3.INF
	for other in gen.roads:
		if other == own_rd:
			continue
		var cl := other.curve.get_closest_point(cand)
		if Vector2(cand.x - cl.x, cand.z - cl.z).length() < other.half_width + 2.2:
			return Vector3.INF
	return _ground(cand)


func _road_turn(rd: WorldGen.Road, s: float, dir_s: float) -> float:
	var a := rd.sample(s - 10.0 * dir_s)
	var b := rd.sample(s)
	var c := rd.sample(s + 10.0 * dir_s)
	var f1 := Vector2(b.x - a.x, b.z - a.z).normalized()
	var f2 := Vector2(c.x - b.x, c.z - b.z).normalized()
	return f1.cross(f2)


func _road_grade(rd: WorldGen.Road, s: float, dir_s: float) -> float:
	var a := rd.sample(s - 12.0 * dir_s)
	var b := rd.sample(s + 12.0 * dir_s)
	var run := Vector2(b.x - a.x, b.z - a.z).length()
	return 0.0 if run < 0.01 else (b.y - a.y) / run * 100.0


static func _tri_mesh(r: float, thick: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts: Array[Vector2] = [
		Vector2(0.0, r),
		Vector2(r * 0.866, -r * 0.5),
		Vector2(-r * 0.866, -r * 0.5),
	]
	var hz := thick * 0.5
	# Front (+Z) & back (-Z) faces (Godot front faces are clockwise viewed from outside).
	st.set_normal(Vector3(0, 0, 1))
	st.add_vertex(Vector3(pts[0].x, pts[0].y, hz))
	st.add_vertex(Vector3(pts[1].x, pts[1].y, hz))
	st.add_vertex(Vector3(pts[2].x, pts[2].y, hz))
	st.set_normal(Vector3(0, 0, -1))
	st.add_vertex(Vector3(pts[0].x, pts[0].y, -hz))
	st.add_vertex(Vector3(pts[2].x, pts[2].y, -hz))
	st.add_vertex(Vector3(pts[1].x, pts[1].y, -hz))
	# Rim edges.
	for i in 3:
		var a := pts[i]
		var bb := pts[(i + 1) % 3]
		var edge := Vector3(bb.x - a.x, bb.y - a.y, 0.0)
		var nrm := Vector3(edge.y, -edge.x, 0.0).normalized()
		st.set_normal(nrm)
		st.add_vertex(Vector3(a.x, a.y, hz))
		st.add_vertex(Vector3(a.x, a.y, -hz))
		st.add_vertex(Vector3(bb.x, bb.y, -hz))
		st.add_vertex(Vector3(a.x, a.y, hz))
		st.add_vertex(Vector3(bb.x, bb.y, -hz))
		st.add_vertex(Vector3(bb.x, bb.y, hz))
	return st.commit()


func _add_speed_sign(b: Batch, pos: Vector3, face: Vector3, kmh: int, steel: Material, red: Material, white: Material) -> void:
	var basis := _facing(face)
	var plate_c := pos + Vector3.UP * 2.18
	b.add(_cyl(0.036, 0.036, 2.25, 8), Transform3D(Basis(), pos - basis.z * 0.045 + Vector3.UP * 1.1), steel)
	var disc_b := basis * Basis(Vector3.RIGHT, PI * 0.5)
	b.add(_cyl(0.37, 0.37, 0.025, 20), Transform3D(disc_b, plate_c), steel)
	b.add(_cyl(0.365, 0.365, 0.014, 20), Transform3D(disc_b, plate_c + basis.z * 0.012), red)
	b.add(_cyl(0.28, 0.28, 0.016, 20), Transform3D(disc_b, plate_c + basis.z * 0.017), white)
	var l := _label(str(kmh), 96, Color(0.06, 0.06, 0.07), 0.0034)
	l.visibility_range_end = 140.0
	l.transform = Transform3D(basis, plate_c + basis.z * 0.032)
	add_child(l)


func _add_warning_base(b: Batch, pos: Vector3, face: Vector3, steel: Material, red: Material, white: Material) -> Array:
	var basis := _facing(face)
	var plate_c := pos + Vector3.UP * 2.16
	b.add(_cyl(0.036, 0.036, 2.2, 8), Transform3D(Basis(), pos - basis.z * 0.048 + Vector3.UP * 1.08), steel)
	# Bare metal behind, red only towards the traffic.
	b.add(_tri_mesh(0.455, 0.02), Transform3D(basis, plate_c - basis.z * 0.006), steel)
	b.add(_tri_mesh(0.45, 0.02), Transform3D(basis, plate_c + basis.z * 0.004), red)
	b.add(_tri_mesh(0.34, 0.018), Transform3D(basis, plate_c + basis.z * 0.012), white)
	return [basis, plate_c]


func _add_curve_sign(b: Batch, pos: Vector3, face: Vector3, right_bend: bool, steel: Material, red: Material, white: Material, black: Material) -> void:
	var res := _add_warning_base(b, pos, face, steel, red, white)
	var basis: Basis = res[0]
	var c: Vector3 = res[1]
	var s := 1.0 if right_bend else -1.0
	var fz := basis.z * 0.025
	# Crisp black bend pictogram inside the warning triangle.
	b.add(_box(Vector3(0.055, 0.16, 0.012)), Transform3D(basis, c + basis.y * -0.09 + basis.x * (-0.05 * s) + fz), black)
	b.add(_box(Vector3(0.055, 0.16, 0.012)), Transform3D(basis * Basis(Vector3.BACK, 0.65 * s), c + basis.y * 0.02 + basis.x * (0.01 * s) + fz), black)
	b.add(_box(Vector3(0.11, 0.055, 0.012)), Transform3D(basis * Basis(Vector3.BACK, -0.35 * s), c + basis.y * 0.10 + basis.x * (0.08 * s) + fz), black)


func _add_grade_sign(b: Batch, pos: Vector3, face: Vector3, pct: int, steel: Material, red: Material, white: Material, black: Material) -> void:
	var res := _add_warning_base(b, pos, face, steel, red, white)
	var basis: Basis = res[0]
	var c: Vector3 = res[1]
	# Black diagonal slope bar + percentage label.
	b.add(_box(Vector3(0.32, 0.06, 0.012)), Transform3D(basis * Basis(Vector3.BACK, 0.28), c + basis.y * -0.09 + basis.z * 0.025), black)
	var l := _label("%d%%" % clampi(pct, 6, 16), 54, Color(0.06, 0.06, 0.07), 0.0032)
	l.visibility_range_end = 130.0
	l.transform = Transform3D(basis, c + basis.y * 0.06 + basis.z * 0.032)
	add_child(l)


func _add_cyclist_sign(b: Batch, pos: Vector3, face: Vector3, steel: Material, red: Material, white: Material, black: Material) -> void:
	var res := _add_warning_base(b, pos, face, steel, red, white)
	var basis: Basis = res[0]
	var c: Vector3 = res[1]
	var fz := basis.z * 0.025
	var wb := basis * Basis(Vector3.RIGHT, PI * 0.5)
	# Minimal crisp bicycle icon (two wheels + diamond frame + bars).
	b.add(_cyl(0.065, 0.065, 0.012, 12), Transform3D(wb, c + basis.x * -0.10 + basis.y * -0.09 + fz), black)
	b.add(_cyl(0.065, 0.065, 0.012, 12), Transform3D(wb, c + basis.x * 0.10 + basis.y * -0.09 + fz), black)
	b.add(_cyl(0.042, 0.042, 0.015, 12), Transform3D(wb, c + basis.x * -0.10 + basis.y * -0.09 + fz), white)
	b.add(_cyl(0.042, 0.042, 0.015, 12), Transform3D(wb, c + basis.x * 0.10 + basis.y * -0.09 + fz), white)
	b.add(_box(Vector3(0.14, 0.022, 0.012)), Transform3D(basis, c + basis.y * 0.02 + fz), black)
	b.add(_box(Vector3(0.022, 0.13, 0.012)), Transform3D(basis * Basis(Vector3.BACK, 0.35), c + basis.x * -0.04 + basis.y * -0.03 + fz), black)
	b.add(_box(Vector3(0.022, 0.14, 0.012)), Transform3D(basis * Basis(Vector3.BACK, -0.30), c + basis.x * 0.07 + basis.y * -0.02 + fz), black)


func _add_shared_trail_sign(b: Batch, pos: Vector3, face: Vector3, steel: Material, blue: Material, white: Material) -> void:
	var basis := _facing(face)
	var plate_c := pos + Vector3.UP * 1.95
	b.add(_cyl(0.032, 0.032, 2.0, 8), Transform3D(Basis(), pos - basis.z * 0.041 + Vector3.UP * 0.98), steel)
	var disc_b := basis * Basis(Vector3.RIGHT, PI * 0.5)
	b.add(_cyl(0.30, 0.30, 0.024, 20), Transform3D(disc_b, plate_c), steel)
	b.add(_cyl(0.29, 0.29, 0.016, 20), Transform3D(disc_b, plate_c + basis.z * 0.012), blue)
	# White horizontal divider + walker & dog-friendly trail cue.
	b.add(_box(Vector3(0.46, 0.026, 0.012)), Transform3D(basis, plate_c + basis.z * 0.024), white)
	var l := _label("MTB\n& DOGS", 38, Color(0.96, 0.97, 0.98), 0.0029)
	l.visibility_range_end = 90.0
	l.transform = Transform3D(basis, plate_c + basis.z * 0.030)
	add_child(l)


func _board(b: Batch, mat: Material, at: Vector3, dir: Vector3, text: String) -> void:
	var d := Vector3(dir.x, 0.0, dir.z).normalized()
	var basis := Basis(d, Vector3.UP, d.cross(Vector3.UP))
	b.add(_box(Vector3(1.3, 0.24, 0.035)), Transform3D(basis, at + d * 0.72), mat)
	b.add(_box(Vector3(0.17, 0.17, 0.035)), Transform3D(basis * Basis(Vector3(0, 0, 1), PI / 4.0), at + d * 1.37), mat)
	for back: bool in [false, true]:
		var ink := Color(0.98, 0.9, 0.7) if style == WorldStyle.FANTASY else Color(0.07, 0.06, 0.04)
		var l := _label(text, 28, ink, 0.0034)
		var flip := Basis(Vector3.UP, PI) if back else Basis()
		l.transform = Transform3D(basis * flip, at + d * 0.68 + basis.z * (-0.02 if back else 0.02))
		add_child(l)


## Kilometre stones on the climbs: km to the top and the next km's gradient.
func _km_stones(b: Batch) -> void:
	var white := _mat(Color(0.92, 0.92, 0.9), 0.7)
	var cap := _mat(Color(0.85, 0.16, 0.12), 0.6)
	for ri: int in _climbs():
		var rd := gen.roads[ri]
		var title := tr(SIGN_NAMES[rd.id])
		var k := 1
		while k * 1000.0 < rd.length - 150.0:
			var s := rd.length - k * 1000.0
			var fr := _frame(rd, s)
			var c: Vector3 = fr[0]
			var f: Vector3 = fr[1]
			var s1 := minf(s + 1000.0, rd.length)
			var grade := (rd.sample(s1).y - c.y) / (s1 - s) * 100.0
			var pos := _ground(c + (fr[2] as Vector3) * 5.8)
			var basis := _facing(-f)   # towards the riders coming up
			b.add(_box(Vector3(0.62, 1.15, 0.2)), Transform3D(basis, pos + Vector3.UP * 0.5), white)
			b.add(_box(Vector3(0.64, 0.22, 0.22)), Transform3D(basis, pos + Vector3.UP * 1.15), cap)
			_view("km", c - f * 5.0 + Vector3.UP * 1.6, pos + Vector3.UP * 0.6)
			var l := _label(title, 20, Color(0.08, 0.08, 0.08), 0.004)
			l.width = 140.0
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.transform = Transform3D(basis, pos + Vector3.UP * 0.88 + basis.z * 0.105)
			add_child(l)
			var big := _label("%d km\n%.0f %%" % [k, grade], 44, Color(0.08, 0.08, 0.08), 0.0042)
			big.transform = Transform3D(basis, pos + Vector3.UP * 0.5 + basis.z * 0.105)
			add_child(big)
			k += 1


## Guardrails where the road edge drops away (hairpins and the valley side).
func _guardrails(b: Batch) -> void:
	var steel := _mat(Color(0.62, 0.64, 0.66), 0.35, 0.7)
	for ri: int in _climbs(true):
		var rd := gen.roads[ri]
		for side: float in [-1.0, 1.0]:
			var pts: Array[Vector3] = []
			var outs: Array[Vector3] = []
			var flags: Array[bool] = []
			var s := 20.0
			while s < rd.length - 30.0:
				var fr := _frame(rd, s)
				var c: Vector3 = fr[0]
				var out: Vector3 = (fr[2] as Vector3) * side
				var probe := c + out * 8.5
				var p := c + out * 5.1
				var drop := c.y - gen.height_at(probe.x, probe.z) > 1.6
				if drop:   # not across another road
					for other in gen.roads:
						if other != rd and other.curve.get_closest_point(p).distance_to(p) < 9.0:
							drop = false
							break
				flags.append(drop)
				pts.append(Vector3(p.x, c.y, p.z))
				outs.append(out)
				s += 2.0
			# Close short gaps, drop short runs.
			for i in flags.size():
				if not flags[i]:
					var a := i - 1
					var e := i + 1
					while e < flags.size() and not flags[e] and e - i < 4:
						e += 1
					if a >= 0 and e < flags.size() and flags[a] and flags[e]:
						flags[i] = true
			var i := 0
			while i < flags.size():
				if not flags[i]:
					i += 1
					continue
				var e := i
				while e < flags.size() and flags[e]:
					e += 1
				if e - i >= 6:
					_rail(b, steel, pts.slice(i, e), outs.slice(i, e))
					var mid: Vector3 = pts[(i + e) / 2]
					_view("rail", mid - (outs[(i + e) / 2] as Vector3) * 9.0 + Vector3.UP * 2.0 - (pts[e - 1] - pts[i]).normalized() * 14.0, mid)
				i = e


## One guardrail run: posts every 4 m and the steel band, split into pieces of
## about 60 m so each lands in its own grid cell.
func _rail(b: Batch, steel: Material, pts: Array, outs: Array) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var piece_start: Vector3 = pts[0]
	for i in pts.size():
		var p: Vector3 = pts[i]
		if i % 2 == 0:
			b.add(_box(Vector3(0.09, 0.95, 0.12)), Transform3D(_facing(outs[i]), p + Vector3.UP * 0.33), steel)
		if i == pts.size() - 1:
			break
		var q: Vector3 = pts[i + 1]
		var out: Vector3 = outs[i]
		var a := p + Vector3.UP * 0.48
		var bb := q + Vector3.UP * 0.48
		var c := q + Vector3.UP * 0.82
		var d := p + Vector3.UP * 0.82
		var front := (bb - a).cross(d - a).dot(out) > 0.0
		for k in 2:   # both faces, each with its own normal
			var tri := [a, bb, c, a, c, d] if (k == 0) != front else [a, c, bb, a, d, c]
			for v in tri:
				st.set_normal(out if k == 0 else -out)
				st.add_vertex(v)
		if i % 30 == 29 or i == pts.size() - 2:
			st.index()   # merged with the (indexed) posts
			b.add(st.commit(), Transform3D.IDENTITY, steel, piece_start)
			st = SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			piece_start = q


## Telegraph poles along the rim road, on the valley side, with sagging wires.
func _poles(b: Batch, wb: Batch) -> void:
	var wood := _mat(Color(0.32, 0.24, 0.17), 0.95)
	var rd := gen.roads[4 if gen.map == "valley" else 0]
	var tops: Array = []
	var s := 40.0
	while s < rd.length - 40.0:
		var fr := _frame(rd, s)
		var c: Vector3 = fr[0]
		var r: Vector3 = fr[2]
		var side := 1.0 if r.dot(-Vector3(c.x, 0.0, c.z).normalized()) > 0.0 else -1.0
		var p := _ground(c + r * side * 8.5)
		if absf(p.y - c.y) < 2.5 and gen.lake_distance(p.x, p.z) > 1.05:
			b.add(_cyl(0.09, 0.13, 8.8), Transform3D(Basis(), p + Vector3.UP * 4.1), wood)
			b.add(_box(Vector3(1.9, 0.11, 0.11)), Transform3D(Basis(r, Vector3.UP, r.cross(Vector3.UP)), p + Vector3.UP * 7.9), wood)
			tops.append([p + Vector3.UP * 7.97, r])
			_view("poles", c - r * side * 3.0 - (fr[1] as Vector3) * 25.0 + Vector3.UP * 1.8, p + Vector3.UP * 5.0 + (fr[1] as Vector3) * 40.0)
		else:
			tops.append(null)
		s += 48.0
	var black := _mat(Color(0.06, 0.06, 0.06), 0.6)
	for i in tops.size() - 1:
		if tops[i] == null or tops[i + 1] == null:
			continue
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for off: float in [-0.8, 0.8]:
			var a: Vector3 = tops[i][0] + (tops[i][1] as Vector3) * off
			var e: Vector3 = tops[i + 1][0] + (tops[i + 1][1] as Vector3) * off
			var prev := a
			for k in range(1, 9):
				var t := k / 8.0
				var q := a.lerp(e, t) - Vector3.UP * 2.2 * t * (1.0 - t)
				_wire(st, prev, q, 0.025)
				prev = q
		st.index()
		wb.add(st.commit(), Transform3D.IDENTITY, black, tops[i][0])


## Yellow marker posts with black tops along both sides of the roads, every
## 50 m: they show the road's edge when snow covers it.
func _marker_posts(b: Batch) -> void:
	var yellow := _mat(Color(0.95, 0.74, 0.08), 0.55)
	var black := _mat(Color(0.05, 0.05, 0.05), 0.6)
	var refl := _mat(Color(1.0, 0.95, 0.85), 0.2, 0.4)
	var post := _box(Vector3(0.11, 0.85, 0.11))
	var cap := _box(Vector3(0.115, 0.28, 0.115))
	var dot := _box(Vector3(0.06, 0.12, 0.02))
	var br: Dictionary = gen.features.get("bridge", {})
	for r in gen.roads.size():
		var rd := gen.roads[r]
		if rd.surface == RidePhysics.SURFACE_TRAIL:
			continue
		var avoid: Array[float] = []
		for other in gen.roads:
			for j: Dictionary in other.joins:
				if int(j.road) == r:
					avoid.append(float(j.s))
		if not rd.closed:
			avoid.append(0.0)
			avoid.append(rd.length)
		var s := 25.0
		while s < rd.length - 10.0:
			var skip := false
			for a in avoid:
				skip = skip or absf(s - a) < 22.0
			if not br.is_empty() and int(br.road) == r and absf(s - float(br.s)) < float(br.half) + 6.0:
				skip = true
			if not skip:
				var fr := _frame(rd, s)
				var c: Vector3 = fr[0]
				var f: Vector3 = fr[1]
				var rt: Vector3 = fr[2]
				for side: float in [-1.0, 1.0]:
					var p := _ground(c + rt * side * 6.1)
					if absf(p.y - c.y) > 1.3 or gen.near_site(p.x, p.z, 4.0) or p.y < 0.4:
						continue
					var basis := Landmarks._facing(f)
					b.add(post, Transform3D(basis, p + Vector3.UP * 0.37), yellow)
					b.add(cap, Transform3D(basis, p + Vector3.UP * 0.92), black)
					b.add(dot, Transform3D(basis, p + Vector3.UP * 0.96 - f * 0.06), refl)
					if not views.has("markers") and r == 0 and s > 900.0:
						_view("markers", c - f * 30.0 + rt * side * 2.0 + Vector3.UP * 1.6, c + f * 40.0 + Vector3.UP * 0.6)
			s += 50.0


# --- Yards -----------------------------------------------------------------------

## Woodpiles, benches, bins, hay bales, barrels and crates beside the farms, the
## chapel and the town's houses. Each goes into its building's own frame, with its
## own random stream (the shared ones decide trees and rocks and must not shift),
## and never onto a road or a street.
func _yard_props(b: Batch) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4471
	var spots: Array = []   # [frame, half footprint, kind, width]
	if gen.map == "valley":
		var halves := {chapel = Vector2(4.2, 6.0), farmhouse = Vector2(8.5, 7.3), barn = Vector2(7.5, 5.7)}
		for s: Dictionary in gen.sites:
			if halves.has(s.kind):
				var fr := Transform3D(Basis(Vector3.UP, float(s.yaw)), s.pos)
				spots.append([fr, halves[s.kind], s.kind, 0.0])
				if s.kind == "farmhouse" or s.kind == "barn":
					_view("yard_" + String(s.kind), fr * Vector3(7.0, 1.8, 17.0), fr * Vector3(1.0, 0.9, 5.0))
	elif gen.map == "volcano":
		for h: Dictionary in gen.features.get("town", {}).get("houses", []):
			if not bool(h.factory):
				spots.append([Transform3D(Basis(Vector3.UP, float(h.yaw)), h.pos), Vector2(float(h.w), float(h.d)) * 0.5, "house", float(h.w)])
	var mats := {
		wood = [_mat(Color(0.3, 0.21, 0.14), 0.92), _mat(Color(0.38, 0.3, 0.2), 0.92), _mat(Color(0.23, 0.16, 0.1), 0.92)],
		plank = _mat(Color(0.5, 0.42, 0.33), 0.85),
		bins = [_mat(Color(0.05, 0.12, 0.07), 0.6), _mat(Color(0.1, 0.1, 0.11), 0.6), _mat(Color(0.07, 0.1, 0.17), 0.6)],
		lid = _mat(Color(0.07, 0.08, 0.08), 0.5),
		straw = _mat(Color(0.45, 0.39, 0.2), 0.97),
		rust = _mat(Color(0.3, 0.13, 0.08), 0.75, 0.2),
		hoop = _mat(Color(0.22, 0.22, 0.23), 0.6, 0.5),
	}
	for sp: Array in spots:
		var fr: Transform3D = sp[0]
		var pad := 0.5 if sp[2] == "house" else 1.2   # clear of the walls and the roof's overhang
		var hx: float = (sp[1] as Vector2).x + pad
		var hz: float = (sp[1] as Vector2).y + pad
		match String(sp[2]):
			"farmhouse":
				_yard_item(b, spots, fr, Vector3(hx - 0.2, 0.0, -2.5), PI * 0.5, "woodpile", mats, rng)
				_yard_item(b, spots, fr, Vector3(-4.0, 0.0, hz - 0.6), 0.0, "bench", mats, rng)
				_yard_item(b, spots, fr, Vector3(hx - 0.6, 0.0, hz - 1.0), rng.randf_range(-0.3, 0.3), "bin", mats, rng)
			"barn":
				_yard_item(b, spots, fr, Vector3(hx + 0.9, 0.0, -1.2), PI * 0.5, "bales", mats, rng)
				_yard_item(b, spots, fr, Vector3(-hx + 0.5, 0.0, hz - 0.3), 0.0, "barrel", mats, rng)
				_yard_item(b, spots, fr, Vector3(hx - 1.8, 0.0, hz - 0.2), rng.randf_range(-0.3, 0.3), "crates", mats, rng)
			"chapel":
				for side: float in [-1.0, 1.0]:
					_yard_item(b, spots, fr, Vector3(side * 2.6, 0.0, hz - 0.2), 0.0, "bench", mats, rng)
			"house":
				var w: float = sp[3]
				var side := 1.0 if rng.randf() < 0.5 else -1.0
				if rng.randf() < 0.4:
					_yard_item(b, spots, fr, Vector3(side * (hx + 0.1), 0.0, rng.randf_range(-1.5, 1.0)), PI * 0.5 * side, "woodpile", mats, rng)
				if rng.randf() < 0.55:
					_yard_item(b, spots, fr, Vector3(-side * (hx + 0.1), 0.0, hz - 0.9), rng.randf_range(-0.4, 0.4), "bin", mats, rng)
				if rng.randf() < 0.25:
					_yard_item(b, spots, fr, Vector3(side * w * 0.3, 0.0, hz + 1.6), 0.0, "bench", mats, rng)


## One prop at `local` in the frame `fr`, turned by `turn`, if the ground there is
## level and free: not on a road, a street or inside another building.
func _yard_item(b: Batch, spots: Array, fr: Transform3D, local: Vector3, turn: float, kind: String, mats: Dictionary, rng: RandomNumberGenerator) -> void:
	var at := fr * local
	var y := gen.height_at(at.x, at.z)
	if absf(y - fr.origin.y) > 0.9 or y < 0.4:
		return
	for k in 5:
		var q := at + (Vector3.ZERO if k == 0 else Vector3(1.0 if k % 2 == 1 else -1.0, 0.0, 1.0 if k > 2 else -1.0) * 1.5)
		if gen.near_road(q.x, q.z) or _near_street(q, 3.4):
			return
	if _in_building(spots, at):
		return
	var p := _ground(at)
	var xf := Transform3D(Basis(Vector3.UP, fr.basis.get_euler().y + turn), p)
	var flat := Basis(Vector3.FORWARD, PI * 0.5)   # a cylinder's axis, from up to along x
	match kind:
		"woodpile":
			# Logs lie along the local z, stacked in a gently tapering heap.
			var log_m := _cyl(0.08, 0.08, 0.95, 6)
			var rows := [9, 8, 7]
			for r in rows.size():
				var n: int = rows[r]
				for i in n:
					var x := (i - (n - 1) * 0.5) * 0.165
					b.add(log_m, xf * Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(x, 0.08 + r * 0.14, 0.0)), (mats.wood as Array)[(i + r * 2 + int(at.x)) % 3])
			for sx: float in [-1.0, 1.0]:
				b.add(_box(Vector3(0.07, 0.6, 0.07)), xf * Transform3D(Basis(), Vector3(sx * 0.82, 0.3, 0.0)), mats.plank)
		"bench":
			b.add(_box(Vector3(1.5, 0.05, 0.38)), xf * Transform3D(Basis(), Vector3(0.0, 0.46, 0.0)), mats.plank)
			b.add(_box(Vector3(1.5, 0.3, 0.04)), xf * Transform3D(Basis(Vector3.RIGHT, -0.12), Vector3(0.0, 0.74, -0.19)), mats.plank)
			for sx: float in [-1.0, 1.0]:
				b.add(_box(Vector3(0.06, 0.46, 0.34)), xf * Transform3D(Basis(), Vector3(sx * 0.62, 0.23, 0.0)), mats.hoop)
		"bin":
			var col: Material = (mats.bins as Array)[rng.randi() % 3]
			b.add(_box(Vector3(0.5, 0.95, 0.58)), xf * Transform3D(Basis(), Vector3(0.0, 0.475, 0.0)), col)
			b.add(_box(Vector3(0.54, 0.05, 0.62)), xf * Transform3D(Basis(), Vector3(0.0, 0.97, 0.0)), mats.lid)
		"bales":
			# Two round bales side by side and one on top.
			var bale := _cyl(0.7, 0.7, 1.2, 10)
			for sz: float in [-0.75, 0.75]:
				b.add(bale, xf * Transform3D(flat, Vector3(0.0, 0.7, sz)), mats.straw)
			b.add(bale, xf * Transform3D(flat, Vector3(0.0, 1.95, 0.0)), mats.straw)
		"barrel":
			b.add(_cyl(0.28, 0.28, 0.85, 10), xf * Transform3D(Basis(), Vector3(0.0, 0.425, 0.0)), mats.rust)
			for hy: float in [0.2, 0.65]:
				b.add(_cyl(0.292, 0.292, 0.04, 10), xf * Transform3D(Basis(), Vector3(0.0, hy, 0.0)), mats.hoop)
		"crates":
			b.add(_box(Vector3(0.62, 0.4, 0.46)), xf * Transform3D(Basis(), Vector3(0.0, 0.2, 0.0)), (mats.wood as Array)[1])
			b.add(_box(Vector3(0.55, 0.38, 0.42)), xf * Transform3D(Basis(Vector3.UP, 0.4), Vector3(0.05, 0.59, 0.0)), (mats.wood as Array)[0])


func _in_building(spots: Array, p: Vector3) -> bool:
	for sp: Array in spots:
		var fr: Transform3D = sp[0]
		var half: Vector2 = sp[1]
		var l := fr.affine_inverse() * p
		if absf(l.x) < half.x + 0.3 and absf(l.z) < half.y + 0.3:
			return true
	return false


## Within `margin` metres (plan view) of one of the town's side streets.
func _near_street(p: Vector3, margin: float) -> bool:
	var q := Vector2(p.x, p.z)
	for st: PackedVector3Array in gen.features.get("town", {}).get("streets", []):
		for i in st.size() - 1:
			var c := Geometry2D.get_closest_point_to_segment(q, Vector2(st[i].x, st[i].z), Vector2(st[i + 1].x, st[i + 1].z))
			if c.distance_to(q) < margin:
				return true
	return false


## Two crossed thin ribbons from a to b.
func _wire(st: SurfaceTool, a: Vector3, b: Vector3, w: float) -> void:
	var d := (b - a).normalized()
	var s1 := d.cross(Vector3.UP).normalized() * w
	var s2 := Vector3.UP * w
	for sv: Vector3 in [s1, s2]:
		for v in [a - sv, b - sv, b + sv, a - sv, b + sv, a + sv, a - sv, b + sv, b - sv, a - sv, a + sv, b + sv]:
			st.set_normal(Vector3.UP)
			st.add_vertex(v)


## A wooden jetty at the shore nearest the lake road, rowing boats, a fisherman.
func _jetty_and_boats() -> void:
	var lake := gen.roads[0]
	var best := 0
	var best_d := INF
	for k in lake.points.size():
		var p := lake.points[k]
		var ld := gen.lake_distance(p.x, p.z)
		if ld < best_d and p.z > WorldGen.LAKE_CZ:
			best_d = ld
			best = k
	var rp := lake.points[best]
	var cen := Vector3(0.0, 0.0, WorldGen.LAKE_CZ)
	var shore := cen + (Vector3(rp.x, 0.0, rp.z) - cen) / maxf(best_d, 0.01)
	var into := (cen - shore).normalized()
	var right := into.cross(Vector3.UP)
	var basis := _facing(into)
	var wl := WorldGen.WATER_LEVEL
	var wood := _mat(Color(0.42, 0.31, 0.21), 0.9)
	var dark := _mat(Color(0.2, 0.15, 0.1), 0.95)
	var b := Batch.new()
	b.add(_box(Vector3(2.2, 0.14, 30.0)), Transform3D(basis, shore + into * 11.0 + Vector3.UP * (wl + 0.55)), wood)
	for k in 11:
		for sd: float in [-1.0, 1.0]:
			b.add(_cyl(0.11, 0.11, 2.6), Transform3D(Basis(), shore + into * (-2.0 + k * 3.0) + right * sd * 1.0 + Vector3.UP * (wl - 0.6)), dark)
	b.add(_box(Vector3(1.5, 0.1, 0.4)), Transform3D(basis, shore + into * 24.5 + Vector3.UP * (wl + 1.05)), wood)   # bench
	b.add(_box(Vector3(0.12, 0.5, 0.35)), Transform3D(basis, shore + into * 24.5 + right * 0.65 + Vector3.UP * (wl + 0.8)), wood)
	b.add(_box(Vector3(0.12, 0.5, 0.35)), Transform3D(basis, shore + into * 24.5 - right * 0.65 + Vector3.UP * (wl + 0.8)), wood)
	b.build(self, "Jetty", 900.0)
	_view("jetty", shore - into * 6.0 + right * 14.0 + Vector3.UP * 5.0, shore + into * 14.0)
	var red := _mat(Color(0.62, 0.14, 0.1), 0.7)
	var white := _mat(Color(0.88, 0.88, 0.85), 0.7)
	var green := _mat(Color(0.12, 0.35, 0.25), 0.7)
	for spec: Array in [[shore + into * 9.0 + right * 2.4, red, false], [shore + into * 16.0 - right * 2.5, green, false],
			[shore + into * 170.0 + right * 45.0, white, true]]:
		var boat := _boat(spec[1], wood, spec[2])
		var xf := Transform3D(basis * Basis(Vector3.UP, _rng.randf_range(-0.3, 0.3)), (spec[0] as Vector3) + Vector3.UP * (wl + 0.12))
		boat.transform = xf
		_boats.append([boat, xf, _rng.randf() * TAU])


func _boat(hull_mat: Material, wood: Material, fisher: bool) -> Node3D:
	var b := Batch.new()
	var hull := SphereMesh.new()
	hull.radius = 1.0
	hull.height = 1.0
	hull.is_hemisphere = true
	hull.radial_segments = 16
	hull.rings = 6
	b.add(hull, Transform3D(Basis(Vector3(0, 0, 1), PI).scaled(Vector3(0.75, 0.42, 1.9)), Vector3.ZERO), hull_mat)
	b.add(_box(Vector3(1.25, 0.04, 3.3)), Transform3D(Basis(), Vector3.UP * -0.1), wood)
	b.add(_box(Vector3(1.3, 0.06, 0.28)), Transform3D(Basis(), Vector3(0, 0.05, 0.2)), wood)
	b.add(_box(Vector3(0.05, 0.05, 2.2)), Transform3D(Basis(Vector3.UP, 0.5), Vector3(0.55, 0.1, 0.1)), wood)
	b.add(_box(Vector3(0.05, 0.05, 2.2)), Transform3D(Basis(Vector3.UP, -0.5), Vector3(-0.55, 0.1, 0.1)), wood)
	if fisher:
		b.add(CapsuleMesh.new(), Transform3D(Basis().scaled(Vector3(0.55, 0.45, 0.55)), Vector3(0, 0.45, 0.2)), _mat(Color(0.95, 0.72, 0.1), 0.6))
		b.add(_ball(0.16), Transform3D(Basis(), Vector3(0, 1.08, 0.2)), _mat(Color(0.86, 0.66, 0.52), 0.7))
		b.add(_cyl(0.13, 0.26, 0.14), Transform3D(Basis(), Vector3(0, 1.22, 0.2)), _mat(Color(0.2, 0.3, 0.2), 0.9))
		b.add(_cyl(0.015, 0.02, 2.8), Transform3D(Basis(Vector3.RIGHT, 1.0), Vector3(0.2, 1.3, -1.1)), _mat(Color(0.15, 0.12, 0.1), 0.6))
		b.add(_cyl(0.004, 0.004, 2.4), Transform3D(Basis(), Vector3(0.2, 1.0, -2.28)), _mat(Color(0.9, 0.9, 0.9), 0.5))
	var node := b.build(self, "Boat", 1500.0)
	return node


## A hot-air balloon drifting round the valley, a paraglider circling the col.
func _balloon_and_glider() -> void:
	var img := Image.create(12, 1, false, Image.FORMAT_RGBA8)
	var cols := [Color(0.78, 0.16, 0.1), Color(0.96, 0.78, 0.2), Color(0.95, 0.94, 0.9)]
	if style == WorldStyle.FANTASY:
		cols = [Color(0.62, 0.42, 0.86), Color(0.98, 0.8, 0.36), Color(0.98, 0.62, 0.72)]
	for x in 12:
		img.set_pixel(x, 0, cols[x % 3])
	var stripes := StandardMaterial3D.new()
	stripes.albedo_texture = ImageTexture.create_from_image(img)
	stripes.roughness = 0.8
	_balloon = Node3D.new()
	_balloon.name = "Balloon"
	add_child(_balloon)
	_part(_balloon, _ball(8.0, 19.0, 24), ActorMaterial.from_standard(stripes), Vector3.ZERO)
	_part(_balloon, _cyl(2.2, 1.0, 3.0, 16), ActorMaterial.from_standard(stripes), Vector3(0, -10.5, 0))
	_part(_balloon, _box(Vector3(1.5, 1.1, 1.5)), _mat(Color(0.45, 0.32, 0.18), 0.95), Vector3(0, -14.5, 0))
	for k in 4:
		var a := k * TAU / 4.0 + PI / 4.0
		_part(_balloon, _cyl(0.02, 0.02, 3.2), _mat(Color(0.2, 0.2, 0.2)), Vector3(cos(a) * 0.85, -12.6, sin(a) * 0.85))
	_flame = _part(_balloon, _cyl(0.0, 0.35, 1.4), _glow(Color(1.0, 0.6, 0.2), 6.0), Vector3(0, -12.3, 0))
	_flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_glider = Node3D.new()
	_glider.name = "Paraglider"
	add_child(_glider)
	var orange := _mat(Color(0.95, 0.42, 0.08), 0.6)
	var white := _mat(Color(0.95, 0.95, 0.92), 0.6)
	for i in 9:
		var a := lerpf(-0.95, 0.95, i / 8.0)
		_part(_glider, _box(Vector3(1.35, 0.22, 2.4)), orange if i % 2 == 0 else white, Vector3(sin(a) * 5.4, cos(a) * 5.4 + 1.6, 0), Basis(Vector3(0, 0, 1), -a))
	_part(_glider, _box(Vector3(0.5, 1.1, 0.4)), _mat(Color(0.15, 0.2, 0.45), 0.7), Vector3(0, 0.0, 0))
	_part(_glider, _ball(0.2), _mat(Color(0.9, 0.9, 0.9), 0.4), Vector3(0, 0.75, 0))
	for sd: float in [-1.0, 1.0]:
		var top := Vector3(sd * 3.6, 5.0, 0)
		var bot := Vector3(sd * 0.2, 0.6, 0)
		var mid := (top + bot) * 0.5
		_part(_glider, _cyl(0.01, 0.01, top.distance_to(bot), 4), _mat(Color(0.2, 0.2, 0.2)), mid, Basis(Vector3(0, 0, 1), -atan2(top.x - bot.x, top.y - bot.y)))
	_glider_c = (gen.pass_top if gen.pass_top != Vector3.INF else Vector3(0, 300, -1200)) + Vector3(0, 210, 0)


# --- Secrets ---------------------------------------------------------------------

## Something lives in the lake. It comes up for air now and then, near the jetty.
func _lake_monster() -> void:
	var cen := Vector3(0.0, WorldGen.WATER_LEVEL, WorldGen.LAKE_CZ)
	var anchor: Vector3 = _boats[0][1].origin if not _boats.is_empty() else cen + Vector3(0, 0, 300)
	var into := (cen - Vector3(anchor.x, cen.y, anchor.z)).normalized()
	_monster_c = Vector3(anchor.x, WorldGen.WATER_LEVEL, anchor.z) + into * 120.0
	secret_pos["lake_monster"] = _monster_c
	_monster = Node3D.new()
	_monster.name = "LakeMonster"
	add_child(_monster)
	var skin := _mat(Color(0.16, 0.4, 0.32), 0.3)
	var belly := _mat(Color(0.55, 0.7, 0.45), 0.5)
	for i in 3:
		var hump := Node3D.new()
		_monster.add_child(hump)
		hump.position = Vector3(0, 0, -1.0 + i * 2.3)
		_part(hump, _ball(1.05 - i * 0.17, (1.05 - i * 0.17) * 2.4, 16), skin, Vector3.ZERO)
		_part(hump, _cyl(0.0, 0.18, 0.4), belly, Vector3(0, 1.05 - i * 0.12, 0))   # back spikes
		_monster_hump.append(hump)
	_part(_monster, _cyl(0.0, 0.45, 2.2, 10), skin, Vector3(0, -0.1, 6.4), Basis(Vector3.RIGHT, PI / 2.0))   # tail
	var neck := [[Vector3(0, 0.6, -2.6), 0.5], [Vector3(0, 1.4, -3.1), 0.44], [Vector3(0, 2.2, -3.4), 0.4]]
	for n: Array in neck:
		_part(_monster, _ball(n[1]), skin, n[0])
	_monster_head = Node3D.new()
	_monster.add_child(_monster_head)
	_monster_head.position = Vector3(0, 2.9, -3.6)
	_part(_monster_head, _ball(0.55, 0.9, 16), skin, Vector3(0, 0, -0.25), Basis().scaled(Vector3(1.0, 1.0, 1.5)))
	var eye_white := _mat(Color(0.97, 0.97, 0.95), 0.2)
	var pupil := _mat(Color(0.02, 0.02, 0.02), 0.2)
	for sd: float in [-1.0, 1.0]:   # big googly eyes
		_part(_monster_head, _ball(0.24), eye_white, Vector3(sd * 0.3, 0.38, -0.2))
		_part(_monster_head, _ball(0.11), pupil, Vector3(sd * 0.32, 0.42, -0.41))
		_part(_monster_head, _cyl(0.0, 0.08, 0.3), belly, Vector3(sd * 0.22, 0.6, 0.15))   # little horns
	_part(_monster_head, _box(Vector3(0.5, 0.05, 0.05)), _mat(Color(0.5, 0.1, 0.12), 0.5), Vector3(0, -0.12, -0.92))   # grin
	_monster.visible = false


## A round wheat field with a crop circle; above it, visitors helping themselves to a cow.
func _ufo_field() -> void:
	var site: Dictionary = {}
	for st: Dictionary in gen.sites:
		if st.kind == "crop":
			site = st
	if site.is_empty():
		return
	var p: Vector3 = site.pos
	secret_pos["ufo"] = p
	# Field: a terrain-hugging grid with the crop-circle shader.
	var half := 28.0
	var step := 2.0
	var n := int(half * 2.0 / step)
	var st2 := SurfaceTool.new()
	st2.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in n:
		for i in n:
			var quad := []
			for c: Vector2 in [Vector2(i, j), Vector2(i + 1, j), Vector2(i + 1, j + 1), Vector2(i, j + 1)]:
				var x := p.x - half + c.x * step
				var z := p.z - half + c.y * step
				quad.append(Vector3(x, gen.height_at(x, z) + 0.06, z))
			for v in [quad[0], quad[1], quad[2], quad[0], quad[2], quad[3]]:   # clockwise from above
				st2.set_normal(Vector3.UP)
				st2.add_vertex(v)
	var field := MeshInstance3D.new()
	field.name = "CropField"
	field.mesh = st2.commit()
	var fm := ShaderMaterial.new()
	fm.shader = CROP
	fm.set_shader_parameter("centre", Vector2(p.x, p.z))
	fm.set_shader_parameter("half_size", half)
	fm.set_shader_parameter("noise_tex", _noise)
	field.material_override = fm
	field.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	field.visibility_range_end = 1600.0
	add_child(field)
	# The saucer.
	_ufo_base = p + Vector3(0, 26.0, 0)
	_ufo = Node3D.new()
	_ufo.name = "Ufo"
	add_child(_ufo)
	_ufo.position = _ufo_base
	_part(_ufo, _ball(5.5, 1.9, 32), _mat(Color(0.72, 0.74, 0.78), 0.25, 0.85), Vector3.ZERO)
	_part(_ufo, _ball(2.4, 1.2, 24), _mat(Color(0.35, 0.37, 0.4), 0.4, 0.8), Vector3(0, -0.6, 0))
	var dome := _glow(Color(0.45, 0.95, 0.85), 0.8)
	dome.albedo_color = Color(0.3, 0.6, 0.55)
	dome.metallic = 0.3
	dome.roughness = 0.1
	_part(_ufo, _ball(2.1, 2.6, 24), dome, Vector3(0, 0.75, 0))
	for k in 2:
		_ufo_glow.append(_glow(Color(1.0, 0.85, 0.3) if k == 0 else Color(0.4, 1.0, 0.5), 4.0))
	for k in 12:
		var a := k * TAU / 12.0
		_ufo_lights.append(_part(_ufo, _ball(0.24, -1.0, 8), _ufo_glow[k % 2], Vector3(cos(a) * 4.9, -0.15, sin(a) * 4.9)))
	var beam := StandardMaterial3D.new()
	beam.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beam.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	beam.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	beam.cull_mode = BaseMaterial3D.CULL_DISABLED
	beam.albedo_color = Color(0.5, 1.0, 0.6, 0.09)
	var bm := _part(_ufo, _cyl(1.8, 7.5, 25.5, 24), beam, Vector3(0, -13.3, 0))
	bm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The cow, gently floating up, legs still walking.
	var cow := Figure.make("cow")
	cow.anim.play("Walk")
	_cow = cow
	add_child(_cow)
	_cow.position = p + Vector3(0, 5.0, 0)


## The yeti of the north col, on a lookout above the hut. It waves.
func _yeti() -> void:
	var top := gen.pass_top
	if top == Vector3.INF:
		return
	var best := Vector3.INF
	var best_h := -INF
	for r: float in [140.0, 180.0, 220.0, 260.0]:
		for k in 32:
			var a := k * TAU / 32.0
			var p := _ground(top + Vector3(cos(a), 0, sin(a)) * r)
			var rise := p.y - top.y
			if rise < 30.0 or rise > 170.0 or gen.normal_at(p.x, p.z).y < 0.55 or gen.road_distance(p.x, p.z) < 40.0:
				continue
			if p.y > best_h:
				best_h = p.y
				best = p
	if best == Vector3.INF:
		return
	secret_pos["yeti"] = best
	var y := Node3D.new()
	y.name = "Yeti"
	add_child(y)
	y.transform = Transform3D(_facing(top - best).scaled(Vector3.ONE * 1.3), best - Vector3.UP * 0.1)
	var fur := _mat(Color(0.9, 0.92, 0.95), 1.0)
	var face := _mat(Color(0.5, 0.56, 0.68), 0.8)
	var black := _mat(Color(0.03, 0.03, 0.04), 0.3)
	var cap := CapsuleMesh.new()
	cap.radius = 0.75
	cap.height = 2.5
	_part(y, cap, fur, Vector3(0, 1.75, 0))
	_part(y, _ball(0.55), fur, Vector3(0, 3.1, 0.05))
	_part(y, _ball(0.36, 0.5), face, Vector3(0, 3.05, 0.36))
	for sd: float in [-1.0, 1.0]:
		_part(y, _ball(0.07), black, Vector3(sd * 0.13, 3.15, 0.66))
		var leg := CapsuleMesh.new()
		leg.radius = 0.32
		leg.height = 1.2
		_part(y, leg, fur, Vector3(sd * 0.38, 0.55, 0))
		_part(y, _ball(0.32, 0.3), face, Vector3(sd * 0.4, 0.05, 0.18))   # feet
	var arm := CapsuleMesh.new()
	arm.radius = 0.25
	arm.height = 1.6
	_part(y, arm, fur, Vector3(-0.95, 2.05, 0), Basis(Vector3(0, 0, 1), -0.25))
	_yeti_arm = Node3D.new()
	y.add_child(_yeti_arm)
	_yeti_arm.position = Vector3(0.85, 2.7, 0)
	_part(_yeti_arm, arm, fur, Vector3(0, -0.7, 0))


## Two dozen garden gnomes lined up by a farm on the lake road. One of them watches you.
func _gnome_army() -> void:
	var house := Vector3.INF
	var best := INF
	for st: Dictionary in gen.sites:
		if st.kind == "farmhouse":
			var q: Vector3 = st.pos
			var d := gen.roads[0].curve.get_closest_point(q).distance_to(q)
			if d < best:
				best = d
				house = q
	if house == Vector3.INF:
		return
	var rp := gen.roads[0].curve.get_closest_point(house)
	var toward := Vector3(rp.x - house.x, 0.0, rp.z - house.z).normalized()
	var side := toward.cross(Vector3.UP)
	var centre := Vector3(rp.x, 0.0, rp.z) - toward * 13.0
	secret_pos["gnomes"] = _ground(centre)
	var blue := _mat(Color(0.15, 0.28, 0.65), 0.6)
	var red := _mat(Color(0.8, 0.1, 0.08), 0.5)
	var skin := _mat(Color(0.95, 0.74, 0.6), 0.6)
	var beard := _mat(Color(0.96, 0.96, 0.94), 0.9)
	var belt := _mat(Color(0.25, 0.15, 0.08), 0.7)
	var b := Batch.new()
	for row in 4:
		for col in 6:
			var p := _ground(centre + side * (col - 2.5) * 1.4 - toward * row * 1.4)
			var basis := _facing(toward).rotated(Vector3.UP, _rng.randf_range(-0.15, 0.15)).scaled(Vector3.ONE * _rng.randf_range(0.9, 1.12))
			if row == 0 and col == 2:
				# The one that follows you with its eyes.
				_gnome_body(b, basis, p, blue, belt)
				var holder := Node3D.new()
				add_child(holder)
				holder.transform = Transform3D(basis, p)
				_gnome_head = Node3D.new()   # pivot: turns the whole head
				holder.add_child(_gnome_head)
				_gnome_face(null, _gnome_head, Basis(), Vector3.ZERO, red, skin, beard)
				continue
			_gnome_body(b, basis, p, blue, belt)
			_gnome_face(b, null, basis, p, red, skin, beard)
	b.build(self, "Gnomes", 500.0)


func _gnome_body(b: Batch, basis: Basis, p: Vector3, blue: Material, belt: Material) -> void:
	b.add(_cyl(0.12, 0.2, 0.42), Transform3D(basis, p + basis * Vector3(0, 0.21, 0)), blue)
	b.add(_cyl(0.125, 0.135, 0.05), Transform3D(basis, p + basis * Vector3(0, 0.3, 0)), belt)


## Head parts, either merged into a batch (b) or as nodes under `node`.
func _gnome_face(b: Batch, node: Node3D, basis: Basis, p: Vector3, red: Material, skin: Material, beard: Material) -> void:
	var parts := [[_ball(0.1), skin, Vector3(0, 0.5, 0), Basis()],
		[_ball(0.035), _mat(Color(0.95, 0.55, 0.5), 0.5), Vector3(0, 0.49, 0.095), Basis()],
		[_cyl(0.11, 0.0, 0.24), beard, Vector3(0, 0.36, 0.06), Basis()],
		[_cyl(0.0, 0.12, 0.34), red, Vector3(0, 0.7, -0.02), Basis(Vector3.RIGHT, -0.18)]]
	for pt: Array in parts:
		if b != null:
			b.add(pt[0], Transform3D(basis * (pt[3] as Basis), p + basis * (pt[2] as Vector3)), pt[1])
		else:
			_part(node, pt[0], pt[1], pt[2], pt[3])


## Best seat in the Alps: a sofa at the summit viewpoint, and a TV in front of the view.
func _sofa() -> void:
	var s := gen.summit
	if s == Vector3.INF:
		return
	var out := Vector3(-s.x, 0.0, WorldGen.LAKE_CZ - s.z).normalized()
	var spot := Vector3.INF
	var face := out
	for off: float in [0.0, 0.35, -0.35, 0.7, -0.7, 1.05, -1.05, 1.4, -1.4]:
		for r: float in [WorldGen.RING_R + 10.0, WorldGen.RING_R + 14.0, WorldGen.RING_R + 18.0]:
			var d := out.rotated(Vector3.UP, off)
			var p := _ground(s + d * r)
			var hs: Array[float] = []
			for k in 6:
				var a := k * TAU / 6.0
				hs.append(gen.height_at(p.x + cos(a) * 2.5, p.z + sin(a) * 2.5))
			if hs.max() - hs.min() < 1.6 and gen.road_distance(p.x, p.z) > 9.0:
				spot = p
				face = d
				break
		if spot != Vector3.INF:
			break
	if spot == Vector3.INF:
		return
	secret_pos["sofa"] = spot
	var basis := _facing(face)
	var at := spot - Vector3.UP * 0.05
	var b := Batch.new()
	var sofa := _mat(Color(0.55, 0.13, 0.1), 0.85)
	var cushion := _mat(Color(0.68, 0.2, 0.15), 0.9)
	var wood := _mat(Color(0.35, 0.22, 0.12), 0.7)
	var grey := _mat(Color(0.14, 0.14, 0.15), 0.5)
	for pt: Array in [[Vector3(2.0, 0.42, 0.85), Vector3(0, 0.25, 0), sofa], [Vector3(2.0, 0.7, 0.22), Vector3(0, 0.62, -0.4), sofa],
			[Vector3(0.22, 0.58, 0.85), Vector3(1.0, 0.42, 0), sofa], [Vector3(0.22, 0.58, 0.85), Vector3(-1.0, 0.42, 0), sofa],
			[Vector3(0.6, 0.12, 0.7), Vector3(-0.63, 0.52, 0.05), cushion], [Vector3(0.6, 0.12, 0.7), Vector3(0.0, 0.52, 0.05), cushion],
			[Vector3(0.6, 0.12, 0.7), Vector3(0.63, 0.52, 0.05), cushion],
			[Vector3(2.8, 0.02, 2.2), Vector3(0, 0.02, 1.6), _mat(Color(0.75, 0.55, 0.18), 1.0)],
			[Vector3(1.1, 0.55, 0.5), Vector3(0, 0.28, 3.2), wood], [Vector3(0.95, 0.74, 0.72), Vector3(0, 0.93, 3.25), grey],
			[Vector3(0.45, 0.45, 0.45), Vector3(1.55, 0.22, 0.1), wood]]:
		b.add(_box(pt[0]), Transform3D(basis, at + basis * (pt[1] as Vector3)), pt[2])
	b.add(_cyl(0.05, 0.045, 0.1), Transform3D(basis, at + basis * Vector3(1.5, 0.5, 0.1)), _mat(Color(0.9, 0.9, 0.88), 0.3))   # mug
	for sd: float in [-1.0, 1.0]:   # rabbit ears
		b.add(_cyl(0.008, 0.008, 0.6), Transform3D(basis * Basis(Vector3(0, 0, 1), sd * 0.5), at + basis * Vector3(sd * 0.15, 1.5, 3.25)), grey)
	b.build(self, "Sofa", 600.0)
	var screen := QuadMesh.new()
	screen.size = Vector2(0.74, 0.54)
	var sm := ShaderMaterial.new()
	sm.shader = TV
	_part(self, screen, sm, at + basis * Vector3(0, 0.95, 3.25 - 0.365), basis * Basis(Vector3.UP, PI))


## Fans painted the climbs.
func _graffiti_paint(rider_name: String) -> void:
	var name := rider_name.strip_edges().to_upper()
	var cl := _climbs()
	if cl.size() < 2:
		return
	var texts := [[0, 0.3, ("ALLEZ " + name + "!") if name != "" else "ALLEZ ALLEZ!"], [0, 0.62, tr("GRAF_HOPP")],
		[1, 0.24, tr("GRAF_HAIRPINS") if gen.map == "valley" else tr("GRAF_HOPP")], [1, 0.52, tr("GRAF_WATT")], [1, 0.8, tr("GRAF_ALMOST")]]
	for g: Array in texts:
		var rd := gen.roads[cl[int(g[0])]]
		# The straightest bit of road near the wanted spot.
		var want := float(g[1]) * rd.length
		var best_s := want
		var best_turn := INF
		var s := want - 60.0
		while s <= want + 60.0:
			var turn := absf((_frame(rd, s - 8.0)[1] as Vector3).signed_angle_to(_frame(rd, s + 8.0)[1], Vector3.UP))
			if turn < best_turn:
				best_turn = turn
				best_s = s
			s += 4.0
		var fr := _frame(rd, best_s)
		var lines := str(g[2]).split("|")
		lines.reverse()   # the first line nearest the rider
		var longest := 0
		for ln in lines:
			longest = maxi(longest, ln.length())
		var l := _label("\n".join(lines), 120, Color(0.96, 0.96, 0.92, 0.88), minf(0.01, 6.6 / (maxf(longest, 1) * 0.62 * 120.0)))
		var right: Vector3 = fr[2]
		var fwd: Vector3 = fr[1]
		# Stretched along the road like real road paint, so it reads at a glance.
		var basis := Basis(right, fwd, right.cross(fwd)).rotated(Vector3.UP, _rng.randf_range(-0.06, 0.06)) * Basis.from_scale(Vector3(1.0, 2.6, 1.0))
		var c: Vector3 = fr[0]
		l.transform = Transform3D(basis, c + Vector3.UP * 0.2)
		l.visibility_range_end = 220.0
		add_child(l)
		_view("graffiti", c - fwd * 16.0 + Vector3.UP * 3.2, c + fwd * 4.0)
		_graffiti.append(c)
	if not _graffiti.is_empty():
		secret_pos["graffiti"] = _graffiti[0]


## A speed display on the descent from the summit. Too fast and it catches you.
func _radar_sign() -> void:
	var cl := _climbs()
	if cl.is_empty():
		return
	var rd := gen.roads[cl[0]]
	var fr := _frame(rd, rd.length * 0.42)
	var c: Vector3 = fr[0]
	var f: Vector3 = fr[1]
	var pos := _ground(c - (fr[2] as Vector3) * 5.9)
	secret_pos["radar"] = pos
	_view("radar", c + f * 16.0 + Vector3.UP * 1.8, pos + Vector3.UP * 2.3)
	var basis := _facing(f)   # towards riders coming down
	_radar = Node3D.new()
	_radar.name = "Radar"
	add_child(_radar)
	_radar.transform = Transform3D(basis, pos)
	var b := Batch.new()
	b.add(_cyl(0.06, 0.06, 2.7), Transform3D(Basis(), Vector3.UP * 1.3), _mat(Color(0.6, 0.6, 0.62), 0.4, 0.6))
	b.add(_box(Vector3(0.98, 0.72, 0.1)), Transform3D(Basis(), Vector3(0, 2.45, -0.02)), _mat(Color(0.95, 0.75, 0.1), 0.6))
	b.add(_box(Vector3(0.88, 0.62, 0.12)), Transform3D(Basis(), Vector3(0, 2.45, 0.0)), _mat(Color(0.03, 0.03, 0.03), 0.3))
	b.add(_box(Vector3(0.9, 0.2, 0.05)), Transform3D(Basis(), Vector3(0, 1.98, 0.0)), _mat(Color(0.95, 0.95, 0.93), 0.6))
	b.add(_box(Vector3(0.75, 0.03, 0.5)), Transform3D(Basis(Vector3.RIGHT, 0.6), Vector3(0, 2.98, -0.1)), _mat(Color(0.08, 0.1, 0.25), 0.2, 0.4))
	b.build(_radar, "RadarSign", 600.0)
	var title := _label(tr("RADAR_TITLE"), 30, Color(0.05, 0.05, 0.05), 0.0045)
	title.position = Vector3(0, 1.98, 0.03)
	_radar.add_child(title)
	_radar_digits = _label("", 64, Color(0.3, 1.0, 0.35), 0.0062)
	_radar_digits.visibility_range_end = 170.0
	_radar_digits.shaded = false
	_radar_digits.position = Vector3(0, 2.55, 0.065)
	_radar.add_child(_radar_digits)
	_radar_text = _label("", 26, Color(0.3, 1.0, 0.35), 0.0045)
	_radar_text.shaded = false
	_radar_text.position = Vector3(0, 2.25, 0.065)
	_radar.add_child(_radar_text)


# --- Per frame -------------------------------------------------------------------

## Animates everything; returns ids of secrets the rider at `player` has just
## found (each once per session).
func update(dt: float, player: Vector3, speed: float, detect := true) -> Array:
	_t += dt
	var found := []
	if gen == null or gen.roads.is_empty():
		return found
	if _extra:
		_extra.update(dt, player)
	for bt: Array in _boats:
		var xf: Transform3D = bt[1]
		var ph: float = bt[2]
		var node: Node3D = bt[0]
		node.transform = Transform3D(xf.basis * Basis(Vector3.FORWARD, 0.04 * sin(_t * 0.9 + ph)) * Basis(Vector3.RIGHT, 0.02 * sin(_t * 0.7 + ph)),
				xf.origin + Vector3.UP * 0.05 * sin(_t * 1.1 + ph))
	# Balloon: once round the valley in 25 minutes, burner now and then.
	var ba := _t * TAU / 1500.0 + 2.0
	_balloon.position = Vector3(gen.lake_cx + cos(ba) * 900.0, 330.0 + 15.0 * sin(_t * 0.05), gen.lake_cz + sin(ba) * 620.0)
	_flame.visible = fmod(_t, 9.0) < 1.2
	var ga := _t * TAU / 70.0
	_glider.transform = Transform3D(Basis(Vector3.UP, -ga) * Basis(Vector3.FORWARD, -0.3), _glider_c + Vector3(cos(ga) * 150.0, 8.0 * sin(_t * 0.2), sin(ga) * 150.0))
	if _monster:
		_update_monster()
	if _ufo:
		_ufo.position = _ufo_base + Vector3(0, 0.7 * sin(_t * 0.9), 0)
		_ufo.rotation.y = _t * 0.4
		var blink := int(_t * 2.0) % 2
		_ufo_glow[0].emission_energy_multiplier = 6.0 if blink == 0 else 0.6
		_ufo_glow[1].emission_energy_multiplier = 6.0 if blink == 1 else 0.6
		if _cow:
			var up := 0.5 + 0.5 * sin(_t * 0.3)
			_cow.position = Vector3(_ufo_base.x, _ufo_base.y - 26.0 + 2.5 + up * 12.0, _ufo_base.z)
			_cow.rotation = Vector3(0.35 * sin(_t * 0.5), _t * 0.35, 0.25 * sin(_t * 0.37))
	if _yeti_arm:
		var near := player.distance_to(secret_pos.get("yeti", Vector3.INF)) < 450.0
		var wave := -2.5 + 0.45 * sin(_t * 5.0) if near else -0.1
		_yeti_arm.rotation.z = lerpf(_yeti_arm.rotation.z, wave, 1.0 - exp(-dt * 3.0))
	if _gnome_head:
		var holder := _gnome_head.get_parent() as Node3D
		var to := player - holder.position
		var want := 0.0
		if to.length() < 120.0:
			var local := holder.transform.basis.inverse() * to
			want = clampf(atan2(local.x, local.z), -1.3, 1.3)
		_gnome_yaw = lerpf(_gnome_yaw, want, 1.0 - exp(-dt * 2.0))
		_gnome_head.rotation.y = _gnome_yaw
	_update_radar(player, speed)
	if not detect:
		return found
	# Found?
	var ok := {"lake_monster": _monster_up > 0.6, "radar": speed * 3.6 > 40.0}
	for id: String in SPOT_RANGE:
		if _found.has(id) or not secret_pos.has(id) or not ok.get(id, true):
			continue
		var near := player.distance_to(secret_pos[id]) < float(SPOT_RANGE[id])
		if id == "graffiti":   # any of the painted messages
			near = _graffiti.any(func(g: Vector3) -> bool: return player.distance_to(g) < float(SPOT_RANGE[id]))
		if near:
			_found[id] = true
			found.append(id)
	return found


func _update_monster() -> void:
	# Every 80 s: up for air for about 25 s, swimming a slow arc.
	var ph := fposmod(_t + 30.0, 80.0)
	_monster_up = smoothstep(40.0, 45.0, ph) * (1.0 - smoothstep(66.0, 71.0, ph))
	_monster.visible = _monster_up > 0.01
	if not _monster.visible:
		return
	var a := (ph - 40.0) / 31.0 * 1.4 + floorf((_t + 30.0) / 80.0) * 2.1
	var pos := _monster_c + Vector3(cos(a), 0.0, sin(a)) * 35.0
	var heading := Vector3(-sin(a), 0.0, cos(a))
	_monster.transform = Transform3D(_facing(-heading), pos + Vector3.UP * (lerpf(-5.0, -0.45, _monster_up) + 0.15 * sin(_t * 1.3)))
	for i in _monster_hump.size():
		_monster_hump[i].position.y = 0.18 * sin(_t * 1.6 + i * 1.1)
	_monster_head.rotation = Vector3(0.18 * sin(_t * 0.8), 0.35 * sin(_t * 0.45), 0.0)


func _update_radar(player: Vector3, speed: float) -> void:
	if _radar == null:
		return
	var d := player.distance_to(_radar.position)
	if d > 160.0:
		_radar_digits.text = ""
		_radar_text.text = ""
		return
	var v: float = speed * 3.6
	var shown := v / 1.609 if imperial else v
	var fast := v > 40.0
	var col := Color(1.0, 0.25, 0.2) if fast else Color(0.3, 1.0, 0.35)
	_radar_digits.text = "%d" % roundi(shown)
	_radar_digits.modulate = col
	_radar_text.text = tr("RADAR_SLOW") if fast else tr("RADAR_THANKS")
	_radar_text.modulate = col
