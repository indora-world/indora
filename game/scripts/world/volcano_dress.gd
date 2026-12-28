# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name VolcanoDress
extends Node3D
## Fire and ice on top of WorldBuilder's dressing: lava rivers that glow and light
## their banks, the lava lake and plume of the crater, geysers that erupt on their
## own clocks, hot pools and steam vents, waterfalls over the escarpment with
## plunge pools and mist, basalt columns and sea stacks, and the sounds of all of
## it (surf, lava, steam, falls). Everything is built here in code from the
## features VolcanoMap left in WorldGen.features.

const LAVA := preload("res://shaders/lava.gdshader")
const FALLS := preload("res://shaders/waterfall.gdshader")
const WATER := preload("res://shaders/water.gdshader")
const TEX := "res://assets/textures/"
const LAVA_LIGHT := Color(1.0, 0.42, 0.12)

var gen: WorldGen
var builder: WorldBuilder
var sky: SkyRig
var views := {}             # debug cameras: id -> [camera position, target]
var rng := RandomNumberGenerator.new()
var _t := 0.0
var _geysers: Array[Dictionary] = []
var _steams: Array[GPUParticles3D] = []
var _base_amount := {}
var _lava_lights: Array[OmniLight3D] = []
var _surf: AudioStreamPlayer3D
var _puff: Texture2D
var _water_noise: Array[Texture2D] = []


func setup(world: WorldGen, b: WorldBuilder) -> void:
	gen = world
	builder = b
	rng.seed = 3131
	_puff = _make_puff()
	_water_noise = [b._make_noise(0.03, true, 256), b._make_noise(0.06, true, 256)]
	_lava_rivers()
	_crater()
	_geyser_setup()
	_hot_pools()
	_vents()
	_waterfalls()
	_basalt()
	_ice()
	_bridge()
	_cairns()
	_ambience()
	if gen.features.has("town"):
		var town := VolcanoTownDress.new()
		town.name = "Town"
		add_child(town)
		town.setup(gen, builder, self)
		for k: String in town.views:
			views[k] = town.views[k]
	var erupt := false
	for a in OS.get_cmdline_user_args():
		erupt = erupt or a.begins_with("--erupt")
	if erupt and not _geysers.is_empty():
		# Debug: the big geyser goes off a second after the start.
		var d: Dictionary = _geysers[0].data
		_t = float(d.period) - float(d.offset) - 1.0


## Particle counts follow the graphics quality (0 low .. 3 ultra).
func set_quality(q: int) -> void:
	var k: float = [0.4, 0.7, 1.0, 1.3][clampi(q, 0, 3)]
	for p in _steams:
		p.amount = maxi(2, int(float(_base_amount[p]) * k))


func _process(delta: float) -> void:
	_t += delta
	for g in _geysers:
		var d: Dictionary = g.data
		var period: float = d.period
		var ph := fposmod(_t + float(d.offset), period)
		var dur := 3.0 + 5.0 * float(d.size)
		var on := ph < dur
		if on != bool(g.on):
			g.on = on
			(g.jet as GPUParticles3D).emitting = on
			(g.burst as GPUParticles3D).emitting = on
			if on and g.sound:
				(g.sound as AudioStreamPlayer3D).play()
		# The pool heaves in the seconds before it goes, and drains after.
		var heave := smoothstep(period - 5.0, period, ph) * (0.25 + 0.2 * sin(_t * 7.0))
		var drain := -0.5 * smoothstep(0.0, dur, ph) * (1.0 - smoothstep(dur, dur + 20.0, ph))
		(g.water as Node3D).position.y = float(d.level) + heave + drain
	var flick := 0.9 + 0.1 * sin(_t * 2.3) * sin(_t * 0.7)
	for l in _lava_lights:
		l.light_energy = 3.2 * flick
	var cam := get_viewport().get_camera_3d()
	if _surf and cam:
		var cx := clampf(cam.global_position.x, -1900.0, 1900.0)
		_surf.global_position = Vector3(cx, 1.0, VolcanoMap.coast_z(gen, cx) + 6.0)


# --- Helpers -----------------------------------------------------------------------------

## Soft round puff for steam and spray.
func _make_puff() -> Texture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1))
	g.set_color(1, Color(1, 1, 1, 0))
	g.add_point(0.45, Color(1, 1, 1, 0.55))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.fill = GradientTexture2D.FILL_RADIAL
	t.fill_from = Vector2(0.5, 0.5)
	t.fill_to = Vector2(0.5, 0.0)
	t.width = 64
	t.height = 64
	return t


## A cloud of drifting puffs: steam, spray, the plume. Sizes in metres (start, end).
func _puffs(pos: Vector3, amount: int, life: float, rise: float, size: Vector2, radius: float, col: Color,
		view := 900.0, gravity := Vector3(0.5, 0.0, 0.25)) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.preprocess = life
	p.randomness = 0.5
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_range_end = view
	var top := rise * life + size.y + 20.0
	p.visibility_aabb = AABB(Vector3(-radius - size.y - 40.0, -10.0, -radius - size.y - 40.0), Vector3((radius + size.y + 40.0) * 2.0, top, (radius + size.y + 40.0) * 2.0))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = maxf(radius, 0.1)
	pm.direction = Vector3.UP
	pm.spread = 14.0
	pm.initial_velocity_min = rise * 0.7
	pm.initial_velocity_max = rise * 1.3
	pm.gravity = gravity
	pm.damping_min = rise * 0.04
	pm.damping_max = rise * 0.1
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	pm.angular_velocity_min = -8.0
	pm.angular_velocity_max = 8.0
	pm.scale_min = size.y * 0.8
	pm.scale_max = size.y * 1.2
	var c := Curve.new()
	c.add_point(Vector2(0.0, size.x / size.y))
	c.add_point(Vector2(1.0, 1.0))
	var ct := CurveTexture.new()
	ct.curve = c
	pm.scale_curve = ct
	var ramp := Gradient.new()
	ramp.set_color(0, Color(col.r, col.g, col.b, 0.0))
	ramp.set_color(1, Color(col.r, col.g, col.b, 0.0))
	ramp.add_point(0.12, col)
	ramp.add_point(0.5, Color(col.r, col.g, col.b, col.a * 0.6))
	var rt := GradientTexture1D.new()
	rt.gradient = ramp
	pm.color_ramp = rt
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2.ONE
	q.material = _puff_mat()
	p.draw_pass_1 = q
	p.position = pos
	add_child(p)
	_steams.append(p)
	_base_amount[p] = amount
	return p


var _puff_material: StandardMaterial3D


func _puff_mat() -> StandardMaterial3D:
	if _puff_material == null:
		var m := StandardMaterial3D.new()
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.billboard_keep_scale = true   # without it Godot draws every puff at the quad's 1 m
		m.vertex_color_use_as_albedo = true
		m.albedo_texture = _puff
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.proximity_fade_enabled = true
		m.proximity_fade_distance = 2.5
		_puff_material = m
	return _puff_material


## Flat disc of water (hot pool, plunge pool), centred on the origin.
func _disc(r: float, seg := 28) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in seg:
		var a0 := TAU * i / seg
		var a1 := TAU * (i + 1) / seg
		for v: Vector3 in [Vector3.ZERO, Vector3(cos(a0), 0.0, sin(a0)) * r, Vector3(cos(a1), 0.0, sin(a1)) * r]:
			st.set_normal(Vector3.UP)
			st.set_uv(Vector2(v.x, v.z))
			st.add_vertex(v)
	return st.commit()


func _water_mat(shallow: Color, deep: Color, absorption: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = WATER
	m.set_shader_parameter("normal_a", _water_noise[0])
	m.set_shader_parameter("normal_b", _water_noise[1])
	m.set_shader_parameter("shallow_col", shallow)
	m.set_shader_parameter("deep_col", deep)
	m.set_shader_parameter("absorption", absorption)
	m.set_shader_parameter("reflect_k", 0.45)
	return m


func _pool(at: Vector3, r: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _disc(r)
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = at
	mi.visibility_range_end = 1500.0
	add_child(mi)
	return mi


## Triangle whose front face looks towards `up` (Godot: clockwise from the front).
static func _tri(st: SurfaceTool, v: Array, up: Vector3) -> void:
	var a: Vector3 = v[0][0]
	var b: Vector3 = v[1][0]
	var c: Vector3 = v[2][0]
	var order := [0, 1, 2] if (b - a).cross(c - a).dot(up) < 0.0 else [0, 2, 1]
	for i: int in order:
		st.set_uv(v[i][1])
		st.set_uv2(v[i][2])
		st.add_vertex(v[i][0])


## Debug camera spot `dist` from the target with a clear line of sight.
func _vantage(target: Vector3, dist: float, up: float) -> Array:
	var best := Vector3.ZERO
	var best_clear := -INF
	for k in 24:
		var a := TAU * k / 24.0
		var cam := target + Vector3(cos(a) * dist, 0.0, sin(a) * dist)
		cam.y = maxf(target.y + up, gen.height_at(cam.x, cam.z) + 3.0)
		var clear := INF
		for s in range(1, 10):
			var q := cam.lerp(target, s / 10.0)
			clear = minf(clear, q.y - gen.height_at(q.x, q.z))
		if clear > best_clear:
			best_clear = clear
			best = cam
	return [best, target]


func _loop3d(stream: AudioStream, pos: Vector3, unit: float, reach: float, db := 0.0) -> AudioStreamPlayer3D:
	var p := AudioStreamPlayer3D.new()
	p.stream = stream
	p.bus = "Ambience"
	p.unit_size = unit
	p.max_distance = reach
	p.volume_db = db
	p.attenuation_filter_cutoff_hz = 3000.0
	p.position = pos
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true
	# The map is made outside the scene: it sounds once it stands there.
	p.ready.connect(p.play.bind(rng.randf() * 4.0))
	add_child(p)
	return p


# --- Lava ----------------------------------------------------------------------------------

## Ribbons of molten lava along the carved channels, with lights along the banks.
func _lava_rivers() -> void:
	var mat := ShaderMaterial.new()
	mat.shader = LAVA
	mat.set_shader_parameter("noise_tex", builder.noise_tex)
	var root := Node3D.new()
	root.name = "Lava"
	add_child(root)
	for flow: PackedVector3Array in gen.features.get("lava", []):
		var n := flow.size()
		if n < 4:
			continue
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var along := 0.0
		var prev: Array = []
		var cols := 6
		for k in n:
			var f := float(k) / (n - 1)
			var a := flow[maxi(k - 1, 0)]
			var b := flow[mini(k + 1, n - 1)]
			var tan := Vector3(b.x - a.x, 0.0, b.z - a.z).normalized()
			var right := tan.cross(Vector3.UP)
			if k > 0:
				along += Vector2(flow[k].x - flow[k - 1].x, flow[k].z - flow[k - 1].z).length()
			# Half the channel's width (it widens as it slows); the front tapers round.
			var hw := lerpf(5.0, 11.0, f) * 0.8 * sqrt(1.0 - smoothstep(0.9, 1.0, f) * 0.85)
			var y := flow[k].y + 0.75
			var row: Array = []
			for c in cols + 1:
				var u := float(c) / cols * 2.0 - 1.0
				row.append([Vector3(flow[k].x, y, flow[k].z) + right * u * hw, Vector2(u * hw, along), Vector2(1.0 - absf(u), f)])
			if not prev.is_empty():
				for c in cols:
					_tri(st, [prev[c], prev[c + 1], row[c]], Vector3.UP)
					_tri(st, [prev[c + 1], row[c + 1], row[c]], Vector3.UP)
			prev = row
		st.generate_normals()
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		# Lights along the flow: the banks and any steam glow orange.
		var s := 0.0
		for k in range(1, n):
			s += flow[k].distance_to(flow[k - 1])
			if s < 110.0 and k < n - 1:
				continue
			s = 0.0
			var l := OmniLight3D.new()
			l.light_color = LAVA_LIGHT
			l.light_energy = 3.2
			l.omni_range = 55.0
			l.omni_attenuation = 1.2
			l.shadow_enabled = false
			l.distance_fade_enabled = true
			l.distance_fade_begin = 700.0
			l.distance_fade_length = 150.0
			l.position = flow[k] + Vector3.UP * 7.0
			root.add_child(l)
			_lava_lights.append(l)
		# A little steam where the front meets the grass.
		_puffs(flow[n - 1] + Vector3.UP * 1.0, 10, 9.0, 1.4, Vector2(4.0, 16.0), 8.0, Color(0.85, 0.8, 0.76, 0.3), 1600.0)
		_loop3d(Synth.get_stream("lava"), flow[n / 2], 35.0, 450.0, -2.0)
		if not views.has("lava"):
			var mid := flow[int(n * 0.7)]
			views["lava"] = _vantage(mid + Vector3.UP * 2.0, 45.0, 14.0)


## The crater: a crusted lava lake, its glow and the plume above the volcano.
func _crater() -> void:
	var c2: Vector2 = VolcanoMap.VOLC
	var floor_y := gen.height_at(c2.x, c2.y)
	# Lake radius: out to where the crater floor rises 3 m.
	var r := 10.0
	while r < 110.0:
		var hi := -INF
		for k in 12:
			var a := TAU * k / 12.0
			hi = maxf(hi, gen.height_at(c2.x + cos(a) * r, c2.y + sin(a) * r))
		if hi > floor_y + 3.0:
			break
		r += 4.0
	var mat := ShaderMaterial.new()
	mat.shader = LAVA
	mat.set_shader_parameter("noise_tex", builder.noise_tex)
	mat.set_shader_parameter("speed", 0.18)
	mat.set_shader_parameter("crust_base", -0.03)
	mat.set_shader_parameter("glow", 3.0)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var seg := 40
	var rings := 4
	for ri in rings:
		for i in seg:
			var pts: Array = []
			for q: Vector2 in [Vector2(ri, i), Vector2(ri + 1, i), Vector2(ri + 1, i + 1), Vector2(ri, i + 1)]:
				var rr := (r + 6.0) * q.x / rings
				var a := TAU * q.y / seg
				var v := Vector3(cos(a) * rr, 0.0, sin(a) * rr)
				pts.append([v, Vector2(v.x, v.z), Vector2(1.0 - q.x / rings * 0.35, 0.2)])   # molten in the middle, crusty at the banks
			_tri(st, [pts[0], pts[1], pts[2]], Vector3.UP)
			_tri(st, [pts[0], pts[2], pts[3]], Vector3.UP)
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.name = "LavaLake"
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(c2.x, floor_y + 1.5, c2.y)
	add_child(mi)
	var l := OmniLight3D.new()
	l.light_color = LAVA_LIGHT
	l.light_energy = 6.0
	l.omni_range = 160.0
	l.shadow_enabled = false
	l.position = mi.position + Vector3.UP * 25.0
	add_child(l)
	_lava_lights.append(l)
	# The plume: glowing orange at the bottom, grey-white as it rises and drifts.
	var col := Color(0.92, 0.9, 0.88, 0.42)
	var plume := _puffs(mi.position + Vector3.UP * 12.0, 40, 40.0, 5.5, Vector2(22.0, 95.0), r * 0.3, col, 9000.0, Vector3(0.35, 0.0, 0.15))
	# Keeps rising for its whole life (about 220 m) and leans about 300 m downwind.
	var ppm := plume.process_material as ParticleProcessMaterial
	ppm.damping_min = 0.02
	ppm.damping_max = 0.06
	plume.visibility_aabb = AABB(Vector3(-200.0, -10.0, -150.0), Vector3(650.0, 420.0, 400.0))
	var ramp := (ppm.color_ramp as GradientTexture1D).gradient
	ramp.add_point(0.04, Color(1.0, 0.55, 0.3, 0.35))
	views["crater"] = [mi.position + Vector3(-r * 1.6, 120.0, r * 2.4), mi.position]
	views["plume"] = [mi.position + Vector3(-r * 5.0, 40.0, r * 8.0), mi.position + Vector3.UP * 110.0]


# --- Geothermal -----------------------------------------------------------------------------

func _geyser_setup() -> void:
	var water := _water_mat(Color(0.45, 0.85, 0.9), Color(0.04, 0.32, 0.48), 0.55)
	for d: Dictionary in gen.features.get("geysers", []):
		var size: float = d.size
		var pos: Vector3 = d.pos
		var r := 2.5 + 3.0 * size
		var level: float = d.get("level", pos.y + 0.6)
		var w := _pool(Vector3(pos.x, level, pos.z), r * 1.05, water)   # (the rim was sampled at r * 1.05)
		var at := Vector3(pos.x, level, pos.z)
		# Idle steam.
		_puffs(at, int(8 + 10 * size), 7.0, 1.6, Vector2(2.0, 9.0) * (0.6 + 0.4 * size), r * 0.5, Color(0.96, 0.94, 0.9, 0.35))
		# The column: water thrown up ~35 m for the big one, falling back as spray.
		var height := 34.0 * size
		var jet := GPUParticles3D.new()
		jet.amount = int(140 + 260 * size)
		jet.lifetime = 2.0 * sqrt(2.0 * height / 9.8) * 0.9
		jet.emitting = false
		jet.local_coords = false
		jet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		jet.visibility_aabb = AABB(Vector3(-30, -5, -30), Vector3(60, height + 30.0, 60))
		jet.visibility_range_end = 2500.0
		var pm := ParticleProcessMaterial.new()
		pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		pm.emission_sphere_radius = 1.2 * size + 0.4
		pm.direction = Vector3.UP
		pm.spread = 6.0
		var v0 := sqrt(2.0 * 9.8 * height)
		pm.initial_velocity_min = v0 * 0.75
		pm.initial_velocity_max = v0 * 1.02
		pm.gravity = Vector3(0.8, -9.8, 0.3)
		pm.damping_min = 0.5
		pm.damping_max = 1.5
		pm.scale_min = 1.4 * size + 0.6
		pm.scale_max = 2.6 * size + 1.0
		var c := Curve.new()
		c.add_point(Vector2(0.0, 0.35))
		c.add_point(Vector2(1.0, 1.0))
		var ct := CurveTexture.new()
		ct.curve = c
		pm.scale_curve = ct
		var ramp := Gradient.new()
		ramp.set_color(0, Color(1, 1, 1, 0.95))
		ramp.set_color(1, Color(0.95, 0.96, 0.97, 0.0))
		ramp.add_point(0.6, Color(0.97, 0.98, 1.0, 0.55))
		var rt := GradientTexture1D.new()
		rt.gradient = ramp
		pm.color_ramp = rt
		pm.angle_min = -180.0
		pm.angle_max = 180.0
		jet.process_material = pm
		var q := QuadMesh.new()
		q.size = Vector2.ONE
		q.material = _puff_mat()
		jet.draw_pass_1 = q
		jet.position = at
		add_child(jet)
		_steams.append(jet)
		_base_amount[jet] = jet.amount
		# Steam billowing round the column while it goes up.
		var burst := _puffs(at + Vector3.UP * height * 0.35, int(24 + 30 * size), 11.0, 3.0, Vector2(8.0, 28.0) * (0.5 + 0.5 * size), height * 0.3, Color(0.97, 0.96, 0.94, 0.5), 2500.0)
		burst.emitting = false
		burst.preprocess = 0.0
		var snd := AudioStreamPlayer3D.new()
		snd.stream = Synth.get_stream("geyser")
		snd.bus = "Ambience"
		snd.unit_size = 25.0 + 30.0 * size
		snd.max_distance = 1400.0
		snd.attenuation_filter_cutoff_hz = 4000.0
		snd.position = at
		add_child(snd)
		_geysers.append({data = d, jet = jet, burst = burst, water = w, sound = snd, on = false})
		if not views.has("geyser"):
			views["geyser"] = _vantage(at + Vector3.UP * 12.0, 70.0, 6.0)


func _hot_pools() -> void:
	var milky := _water_mat(Color(0.6, 0.88, 0.9), Color(0.3, 0.68, 0.78), 0.9)
	var clear := _water_mat(Color(0.3, 0.8, 0.86), Color(0.02, 0.28, 0.46), 0.5)
	for q: Dictionary in gen.features.get("pools", []):
		var pos: Vector3 = q.pos
		var r: float = q.radius
		var level: float = q.get("level", pos.y + 0.8)
		_pool(Vector3(pos.x, level, pos.z), r * 1.05, milky if bool(q.milky) else clear)
		_puffs(Vector3(pos.x, level, pos.z), 7, 8.0, 0.9, Vector2(3.0, 11.0), r * 0.6, Color(0.96, 0.95, 0.92, 0.28))
		if not views.has("pool"):
			views["pool"] = _vantage(Vector3(pos.x, level + 1.0, pos.z), r * 3.0 + 10.0, 5.0)


func _vents() -> void:
	for v: Vector3 in gen.features.get("vents", []):
		_puffs(v + Vector3.UP * 0.3, 6, 6.0, 2.2, Vector2(1.2, 7.0), 0.8, Color(0.97, 0.96, 0.93, 0.3))


# --- Waterfalls ------------------------------------------------------------------------------

## Falls over the escarpment: a ribbon from the lip into the plunge pool (sliding
## down the face where it is not sheer), the pool, mist and the roar.
func _waterfalls() -> void:
	var fall_mat := ShaderMaterial.new()
	fall_mat.shader = FALLS
	fall_mat.set_shader_parameter("noise_tex", builder.noise_tex)
	fall_mat.set_shader_parameter("fade_from", 0.93)
	fall_mat.set_shader_parameter("speed", 0.55)
	var pool_mat := _water_mat(Color(0.3, 0.62, 0.58), Color(0.02, 0.12, 0.14), 0.35)
	for f: Dictionary in gen.features.get("falls", []):
		var top: Vector3 = f.top
		var pool: Vector3 = f.pool
		var width: float = f.width
		var out := Vector3(pool.x - top.x, 0.0, pool.z - top.z).normalized()
		var side := out.cross(Vector3.UP)
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var rows := 32
		var prev: Array = []
		var drop := top.y - pool.y
		for k in rows + 1:
			var t := float(k) / rows
			var c := top.lerp(pool, t)
			c.y = maxf(top.y - drop * t * t, gen.height_at(c.x, c.z) + 0.5)
			var w := width * (1.0 + 0.7 * t)
			var row := [[c - side * w * 0.5, Vector2(0.0, t), Vector2.ZERO], [c + side * w * 0.5, Vector2(1.0, t), Vector2.ZERO]]
			if not prev.is_empty():
				_tri(st, [prev[0], prev[1], row[0]], -out)
				_tri(st, [prev[1], row[1], row[0]], -out)
			prev = row
		st.generate_normals()
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		mi.material_override = fall_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
		var pr: float = f.pool_r
		_pool(pool, pr * 1.1, pool_mat)
		_puffs(pool + Vector3.UP * 0.5, 22, 4.5, 1.6, Vector2(3.0, 13.0), pr * 0.4, Color(0.98, 0.98, 0.98, 0.3), 1200.0)
		_loop3d(load("res://assets/audio/amb_stream.ogg"), pool + Vector3.UP * 2.0, 30.0, 700.0, 2.0)
		if not views.has("falls"):
			views["falls"] = [pool + out * 70.0 + side * 18.0 + Vector3.UP * 8.0, top.lerp(pool, 0.5)]


# --- Basalt ------------------------------------------------------------------------------------

## Clusters of hexagonal basalt columns by the falls, and the sea stacks off the headland.
func _basalt() -> void:
	var prism := CylinderMesh.new()
	prism.top_radius = 1.0
	prism.bottom_radius = 1.0
	prism.height = 1.0
	prism.radial_segments = 6
	prism.rings = 1
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(TEX + "rock_alpine/Color.jpg")
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE * 0.12
	m.albedo_color = Color(0.26, 0.29, 0.35)   # cools the brownish rock texture to basalt grey
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.85
	prism.material = m
	var items: Array = []
	var hex := func(c: Vector3, rad: float, cell: float, h_at: Callable) -> void:
		var n := int(ceil(rad / cell)) + 1
		for j in range(-n, n + 1):
			for i in range(-n, n + 1):
				var o := Vector2(i * cell * 1.5, (j + (0.5 if i % 2 != 0 else 0.0)) * cell * sqrt(3.0))
				if o.length() > rad:
					continue
				var p := Vector2(c.x + o.x, c.z + o.y)
				var h: float = h_at.call(o.length() / rad)
				if h <= 0.5:
					continue
				var base := gen.height_at(p.x, p.y) - 2.0
				var top := maxf(base + 2.5, c.y + h)
				var xf := Transform3D(Basis.from_scale(Vector3(cell * 0.98, top - base, cell * 0.98)), Vector3(p.x, (base + top) * 0.5, p.y))
				var tone := rng.randf_range(0.75, 1.1)
				items.append([xf, Color(tone, tone * 0.97, tone * 0.95)])
	for c: Vector3 in gen.features.get("columns", []):
		hex.call(c, rng.randf_range(4.0, 7.0), 1.05, func(d: float) -> float: return rng.randf_range(2.0, 9.0) * (1.0 - d * 0.5))
	for s: Dictionary in gen.features.get("stacks", []):
		var pos: Vector3 = s.pos
		var top := WorldGen.WATER_LEVEL + float(s.height) * 0.75
		var c := Vector3(pos.x, 0.0, pos.z)
		hex.call(c, float(s.radius), 1.6, func(d: float) -> float: return (top - c.y) * (1.0 - 0.5 * d * d) * rng.randf_range(0.82, 1.0))
		if not views.has("stacks"):
			views["stacks"] = [Vector3(pos.x - 140.0, 18.0, pos.z - 120.0), Vector3(pos.x, top * 0.6, pos.z)]
	if items.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = prism
	mm.instance_count = items.size()
	for k in items.size():
		mm.set_instance_transform(k, items[k][0])
		mm.set_instance_color(k, items[k][1])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Basalt"
	mmi.multimesh = mm
	add_child(mmi)
	if gen.features.has("columns") and not (gen.features.columns as Array).is_empty():
		var c0: Vector3 = gen.features.columns[0]
		views["columns"] = _vantage(c0 + Vector3.UP * 4.0, 30.0, 3.0)


# --- Ice, the outlet bridge, cairns -----------------------------------------------------------

const ICE := preload("res://shaders/ice.gdshader")


## A faceted lump of ice about 1 m across (flat shaded), flattened or tall.
func _ice_mesh(seed_value: int, tall: float) -> ArrayMesh:
	var r := RandomNumberGenerator.new()
	r.seed = seed_value
	var sphere := SphereMesh.new()
	sphere.radius = 0.5
	sphere.height = 1.0
	sphere.radial_segments = 9
	sphere.rings = 5
	var arrays := sphere.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	# Push vertices in and out (same position, same offset: seams stay shut), cut a
	# few planes for the sheared-off faces.
	var planes: Array = []
	for k in 4:
		var n := Vector3(r.randf_range(-1.0, 1.0), r.randf_range(-0.2, 1.0), r.randf_range(-1.0, 1.0)).normalized()
		planes.append([n, r.randf_range(0.25, 0.42)])
	var off := {}
	for i in verts.size():
		var v := verts[i]
		var key := Vector3i(roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0))
		if not off.has(key):
			off[key] = r.randf_range(0.8, 1.2)
		v *= float(off[key])
		for pl: Array in planes:
			var n: Vector3 = pl[0]
			var d := v.dot(n) - float(pl[1])
			if d > 0.0:
				v -= n * d
		v.y = v.y * tall if v.y > 0.0 else v.y * 0.9
		verts[i] = v
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_color(Color.WHITE)
	st.set_smooth_group(-1)
	for i in idx:
		st.add_vertex(verts[i])
	st.generate_normals()   # no index: every face flat
	return st.commit()


## Icebergs drifting in the lagoon (and a few out to sea), ice chunks on the beach.
func _ice() -> void:
	var ice: Dictionary = gen.features.get("ice", {})
	if ice.is_empty():
		return
	var mat := ShaderMaterial.new()
	mat.shader = ICE
	mat.set_shader_parameter("noise_tex", builder.noise_tex)
	var meshes: Array[ArrayMesh] = [_ice_mesh(11, 0.9), _ice_mesh(23, 1.5), _ice_mesh(37, 0.6), _ice_mesh(41, 1.2)]
	for m in meshes:
		m.surface_set_material(0, mat)
	var groups: Array = [[], [], [], []]
	for b: Array in ice.bergs:
		var p: Vector3 = b[0]
		var size: float = b[1]
		var k := rng.randi() % 4
		var basis := Basis(Vector3.UP, float(b[2])) * Basis(Vector3.RIGHT, rng.randf_range(-0.12, 0.12))
		var sc := Vector3(size * rng.randf_range(1.0, 1.6), size * rng.randf_range(0.8, 1.1), size) * 2.2
		var white := rng.randf_range(0.0, 0.9) if size > 2.0 else rng.randf_range(0.0, 0.4)
		(groups[k] as Array).append([Transform3D(basis.scaled(sc), Vector3(p.x, WorldGen.WATER_LEVEL - sc.y * 0.12, p.z)), Color(white, 0, 0)])
	for c: Array in ice.chunks:
		var p: Vector3 = c[0]
		var size: float = c[1]
		var k := rng.randi() % 4
		var basis := Basis(Vector3.UP, float(c[2])) * Basis(Vector3(1, 0, 1).normalized(), rng.randf_range(-0.5, 0.5))
		(groups[k] as Array).append([Transform3D(basis.scaled(Vector3(size * 1.2, size * 0.8, size)), p + Vector3.UP * size * 0.18), Color(rng.randf_range(0.0, 0.25), 0, 0)])
	for k in 4:
		builder._add_multimesh(self, meshes[k], groups[k], 2400.0, true)
	var big: Vector3 = (ice.bergs[0] as Array)[0]
	views["ice"] = _vantage(big + Vector3.UP * 3.0, 55.0, 6.0)
	if not (ice.chunks as Array).is_empty():
		var c0: Vector3 = (ice.chunks[0] as Array)[0]
		views["beach_ice"] = [c0 + Vector3(-9.0, 1.6, -6.0), c0 + Vector3(0.0, 0.3, 0.0)]


## The narrow bridge where the coast road crosses the lagoon's outlet: steel
## girders, low railings on concrete posts, and the single-lane warning signs.
func _bridge() -> void:
	var br: Dictionary = gen.features.get("bridge", {})
	if br.is_empty():
		return
	var rd := gen.roads[int(br.road)]
	var s0: float = br.s
	var half: float = br.half
	var b := Landmarks.Batch.new()
	var steel := _act_mat(Color(0.32, 0.34, 0.36), 0.5, 0.6)
	var concrete := _act_mat(Color(0.62, 0.62, 0.6), 0.9)
	var rail := _act_mat(Color(0.82, 0.83, 0.84), 0.4, 0.7)
	var s := s0 - half
	while s < s0 + half:
		var c := rd.sample(s)
		var f := rd.sample(s + 1.0) - rd.sample(s - 1.0)
		f = Vector3(f.x, 0.0, f.z).normalized()
		var right := f.cross(Vector3.UP)
		var basis := Basis(right, Vector3.UP, -f)
		b.add(Landmarks._box(Vector3(9.6, 0.45, 2.05)), Transform3D(basis, c + Vector3.DOWN * 0.27), concrete)
		for sd: float in [-1.0, 1.0]:
			b.add(Landmarks._box(Vector3(0.35, 1.1, 2.05)), Transform3D(basis, c + right * sd * 3.6 + Vector3.DOWN * 1.0), steel)
			b.add(Landmarks._box(Vector3(0.08, 0.08, 2.05)), Transform3D(basis, c + right * sd * 4.6 + Vector3.UP * 0.95), rail)
			b.add(Landmarks._box(Vector3(0.08, 0.08, 2.05)), Transform3D(basis, c + right * sd * 4.6 + Vector3.UP * 0.55), rail)
			if fposmod(s - s0, 4.0) < 2.0:
				b.add(Landmarks._box(Vector3(0.14, 1.0, 0.14)), Transform3D(basis, c + right * sd * 4.6 + Vector3.UP * 0.5), rail)
		s += 2.0
	# Abutments and piers.
	for e: float in [-half, 0.0, half]:
		var c := rd.sample(s0 + e)
		var f := rd.sample(s0 + e + 1.0) - rd.sample(s0 + e - 1.0)
		f = Vector3(f.x, 0.0, f.z).normalized()
		var basis := Basis(f.cross(Vector3.UP), Vector3.UP, -f)
		var g := minf(gen.height_at(c.x, c.z), WorldGen.WATER_LEVEL - 1.0)
		var hgt := c.y - 1.5 - g + 1.0
		b.add(Landmarks._box(Vector3(10.0 if e != 0.0 else 6.0, hgt, 1.4 if e == 0.0 else 3.0)), Transform3D(basis, Vector3(c.x, g - 1.0 + hgt * 0.5, c.z)), concrete)
	# Warning signs before each end: red-bordered triangle with two arrows (one lane).
	var white := _act_mat(Color(0.95, 0.95, 0.93), 0.6)
	var red := _act_mat(Color(0.8, 0.08, 0.06), 0.6)
	var black := _act_mat(Color(0.05, 0.05, 0.05), 0.6)
	var grey := _act_mat(Color(0.6, 0.6, 0.62), 0.4, 0.6)
	for e: float in [-1.0, 1.0]:
		var ss := s0 + e * (half + 40.0)
		var c := rd.sample(ss)
		var f := rd.sample(ss + 1.0) - rd.sample(ss - 1.0)
		var travel := Vector3(f.x, 0.0, f.z).normalized() * -e   # riders heading for the bridge
		f = -travel                                              # the sign faces them
		var at := c + travel.cross(Vector3.UP) * 5.6             # on their right
		at.y = gen.height_at(at.x, at.z)
		var face := Landmarks._facing(f)
		b.add(Landmarks._cyl(0.04, 0.04, 2.6), Transform3D(Basis(), at + Vector3.UP * 1.3), grey)
		var ctr := at + Vector3.UP * 2.35 + f * 0.04
		b.add(_prism(1.16, 0.03), Transform3D(face, ctr - f * 0.006), grey)      # bare metal behind
		b.add(_prism(1.15, 0.03), Transform3D(face, ctr), red)
		b.add(_prism(0.86, 0.03), Transform3D(face, ctr + f * 0.012), white)
		# The arrows: a narrowing road, drawn as two converging bars.
		for sd: float in [-1.0, 1.0]:
			var bar := face * Basis(Vector3.BACK, sd * 0.32)
			b.add(Landmarks._box(Vector3(0.07, 0.42, 0.01)), Transform3D(bar, ctr + f * 0.03 + face.x * sd * 0.1 + Vector3.DOWN * 0.08), black)
		# And the one-lane bridge sign below: a square board with two arrows.
		var sq := at + Vector3.UP * 1.55 + f * 0.04
		b.add(Landmarks._box(Vector3(0.6, 0.6, 0.025)), Transform3D(face, sq), white)
		b.add(Landmarks._box(Vector3(0.62, 0.62, 0.02)), Transform3D(face, sq - f * 0.006), red)
		b.add(Landmarks._box(Vector3(0.63, 0.63, 0.02)), Transform3D(face, sq - f * 0.012), grey)
		b.add(Landmarks._box(Vector3(0.06, 0.38, 0.01)), Transform3D(face, sq + f * 0.016 + face.x * 0.11), black)
		b.add(Landmarks._box(Vector3(0.06, 0.38, 0.01)), Transform3D(face, sq + f * 0.016 - face.x * 0.11), red)
	b.build(self, "OutletBridge", 1800.0)
	var c := rd.sample(s0)
	views["bridge"] = [c + Vector3(26.0, 3.0, -34.0), c + Vector3(0.0, -0.5, 0.0)]
	var sg := rd.sample(s0 - half - 52.0)
	views["bridge_sign"] = [sg + Vector3.UP * 1.7, rd.sample(s0 - half - 40.0) + Vector3.UP * 1.8]


## A flat equilateral triangle (point up) of side `size`, `depth` thick, in XY.
static func _prism(size: float, depth: float) -> ArrayMesh:
	var h := size * sqrt(3.0) * 0.5
	var pts := [Vector3(-size * 0.5, -h / 3.0, 0.0), Vector3(size * 0.5, -h / 3.0, 0.0), Vector3(0.0, h * 2.0 / 3.0, 0.0)]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for z: float in [depth * 0.5, -depth * 0.5]:
		var n := Vector3.BACK if z > 0.0 else Vector3.FORWARD
		var order := [0, 2, 1] if z > 0.0 else [0, 1, 2]
		for i: int in order:
			st.set_normal(n)
			st.add_vertex(pts[i] + Vector3(0, 0, z))
	return st.commit()


var _act_mats := {}


func _act_mat(col: Color, rough := 0.8, metal := 0.0) -> ShaderMaterial:
	var key := "%s/%.2f/%.2f" % [col.to_html(), rough, metal]
	if not _act_mats.has(key):
		var m := ShaderMaterial.new()
		m.shader = preload("res://shaders/actor.gdshader")
		m.set_shader_parameter("albedo", Color(col.r, col.g, col.b))
		m.set_shader_parameter("roughness", rough)
		m.set_shader_parameter("metallic", metal)
		_act_mats[key] = m
	return _act_mats[key]


## Cairns of stacked flat stones along the highland road, one every few hundred metres.
func _cairns() -> void:
	var hi := gen.road_index("highland")
	if hi < 0:
		return
	var rd := gen.roads[hi]
	var stone := _act_mat(Color(0.56, 0.55, 0.52), 0.95)
	var moss := _act_mat(Color(0.5, 0.54, 0.36), 0.95)
	var b := Landmarks.Batch.new(300.0)
	var s := 140.0
	var side := 1.0
	var first := true
	while s < rd.length - 60.0:
		var c := rd.sample(s)
		var f := rd.sample(s + 2.0) - rd.sample(s - 2.0)
		var right := Vector3(f.x, 0.0, f.z).normalized().cross(Vector3.UP)
		var p := c + right * side * rng.randf_range(9.0, 13.0)
		p.y = gen.height_at(p.x, p.z)
		if gen.normal_at(p.x, p.z).y > 0.85:
			var hgt := rng.randf_range(1.3, 2.0)
			var y := p.y - 0.15
			var r := 0.75
			var k := 0
			while y < p.y + hgt:
				var th := rng.randf_range(0.14, 0.24)
				var basis := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf_range(-0.08, 0.08))
				var off := Vector3(rng.randf_range(-0.06, 0.06), 0.0, rng.randf_range(-0.06, 0.06))
				var cyl := Landmarks._cyl(r * rng.randf_range(0.85, 1.0), r, th, 7)
				b.add(cyl, Transform3D(basis.scaled(Vector3(1.0, 1.0, rng.randf_range(0.65, 0.9))), Vector3(p.x, y + th * 0.5, p.z) + off), moss if k == 0 else stone)
				y += th * 0.9
				r = maxf(0.18, r * rng.randf_range(0.84, 0.93))
				k += 1
			if first:
				first = false
				views["cairn"] = [c - right * side * 4.0 + Vector3.UP * 2.0, p + Vector3.UP * 1.0]
		s += rng.randf_range(220.0, 320.0)
		side = -side
	b.build(self, "Cairns", 900.0)


# --- Sound -------------------------------------------------------------------------------------

func _ambience() -> void:
	_surf = _loop3d(Synth.get_stream("surf"), Vector3(0.0, 1.0, 1250.0), 45.0, 650.0, 0.0)
	var geo: Vector3 = gen.features.get("geo_centre", Vector3.INF)
	if geo != Vector3.INF:
		_loop3d(Synth.get_stream("steam"), geo + Vector3.UP * 2.0, 40.0, 450.0, -4.0)
