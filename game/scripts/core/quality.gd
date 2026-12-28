# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Quality
extends RefCounted
## Graphics presets (Low .. Ultra) applied live to the renderer, the sky, the
## trees and the grass. Render scale below 1 renders 3D smaller and upscales
## with FSR 2; full resolution uses TAA. Low is lean: everything that redraws the
## scene or costs a lot per pixel is off, for GPUs on the processor.

const PRESETS := [
	# Low: integrated GPUs and older cards. Hard shadows (see SkyRig.lean) from a map twice
	# as fine cost about as much as soft ones did.
	{lean = true, shadow_atlas = 4096, shadow_dist = 110.0, splits = 2, soft = RenderingServer.SHADOW_QUALITY_HARD, ssao = false, ssil = false, ssr = false,
		vfog = false, vfog_size = 64, vfog_depth = 48, cloud = [24, 1], grass = 0.45, trees = 180.0, full_shadows = INF, lod = 4.0, scale = 0.67, riders = 3},
	# Medium: GTX 1660 class
	{shadow_atlas = 4096, shadow_dist = 380.0, splits = 2, soft = 2, ssao = false, ssil = false, ssr = false,
		vfog = true, vfog_size = 64, vfog_depth = 64, cloud = [48, 3], grass = 0.7, trees = 440.0, full_shadows = 25.0, lod = 2.0, scale = 0.77, riders = 5},
	# High: RTX 3060 class
	{shadow_atlas = 8192, shadow_dist = 450.0, splits = 4, soft = 3, ssao = true, ssil = true, ssr = true,
		vfog = true, vfog_size = 128, vfog_depth = 96, cloud = [80, 5], grass = 1.0, trees = 540.0, full_shadows = 40.0, lod = 1.6, scale = 1.0, riders = 8},
	# Ultra
	{shadow_atlas = 8192, shadow_dist = 800.0, splits = 4, soft = 4, ssao = true, ssil = true, ssr = true,
		vfog = true, vfog_size = 160, vfog_depth = 128, cloud = [112, 6], grass = 1.3, trees = 900.0, full_shadows = 40.0, lod = 0.6, scale = 1.0, riders = 10},
]


static func preset(q: int) -> Dictionary:
	return PRESETS[clampi(q, 0, PRESETS.size() - 1)]


static var _gfx: ShaderInclude = load("res://shaders/gfx.gdshaderinc")
static var _normal_gfx := ""


## Compiles the world's shaders in their lean form, or back (see gfx.gdshaderinc).
static func set_lean(on: bool) -> void:
	if _normal_gfx.is_empty():
		_normal_gfx = _gfx.code
	var code := "#define GFX_LEAN\n" if on else _normal_gfx
	if _gfx.code != code:
		_gfx.code = code


static func is_lean(q: int) -> bool:
	return bool(preset(q).get("lean", false))


## Names the shaders a preset needs on this computer: Low has a set of its own.
## A new version of the game, another graphics card or driver kind needs new ones.
static func shader_set(q: int) -> String:
	return "|".join(PackedStringArray([AppVersion.number(), Engine.get_version_info().string,
		RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_name(), "lean" if is_lean(q) else "full"]))


## How many times the graphics card was given something new to draw so far. While
## this number grows, pictures can take long.
static func pipelines_made() -> int:
	var n := 0
	for info: RenderingServer.RenderingInfo in [RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS,
			RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE,
			RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW]:
		n += RenderingServer.get_rendering_info(info)
	return n


## True where the player does not choose: a phone always runs the lean preset,
## whose resolution adapts to the graphics chip by itself.
static func fixed() -> bool:
	return OS.has_feature("mobile")


## The preset to start with on this machine, before the player chose one.
static func suggest() -> int:
	if DisplayServer.get_name() == "headless":
		return 2
	if OS.has_feature("mobile"):      # a phone pays for every effect in heat and battery
		return 0
	return for_adapter(RenderingServer.get_video_adapter_name(), RenderingServer.get_video_adapter_type())


static func for_adapter(adapter: String, type: int) -> int:
	var n := adapter.to_lower()
	if n.begins_with("apple"):
		return 1
	if type in [RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU, RenderingDevice.DEVICE_TYPE_VIRTUAL_GPU, RenderingDevice.DEVICE_TYPE_CPU]:
		return 0
	# Some drivers call the GPU on the processor a card of its own.
	var on_chip := RegEx.create_from_string("intel.*(hd|uhd|iris|xe|arc\\(tm\\)) graphics|^(amd )?radeon(\\(tm\\))?( rx)?( vega( \\d+)?| \\d{3}m)? graphics|^(amd )?radeon(\\(tm\\))? \\d{3}m|adreno|mali")
	if on_chip.search(n):
		return 0
	var older := RegEx.create_from_string("geforce (mx ?\\d|gtx? ?\\d{3}m?\\b|gtx (10|16)\\d\\d)|radeon(\\(tm\\))? (rx )?[45]\\d\\d\\b|radeon(\\(tm\\))? r[579]|quadro")
	return 1 if older.search(n) else 2


## Screen space effects, volumetric fog and temporal anti-aliasing exist in the
## Forward+ renderer alone; phones use the mobile one.
static func forward_plus() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus"


## At a reduced scale the engine reads sharper mipmaps than the pixels can show (by
## log2 of the scale) and leaves it to temporal anti-aliasing to calm them. Without it
## far rock sparkles: this takes it back. Call it after every change of the scale.
static func calm_textures(vp: Viewport) -> void:
	vp.texture_mipmap_bias = -log(vp.scaling_3d_scale) / log(2.0)


static func apply(q: int, render_scale: float, vp: Viewport, sky: SkyRig, world_root: Node) -> void:
	var p := preset(q)
	var lean := is_lean(q)
	var full := forward_plus()
	set_lean(lean)
	BoatWake.lean = lean
	# Resolution.
	vp.texture_mipmap_bias = 0.0
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_SMAA if lean or not full else Viewport.SCREEN_SPACE_AA_DISABLED
	if lean or not full:
		# No temporal upscaling: its motion vectors need the whole scene drawn once more.
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if render_scale < 0.99 and full else Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = minf(render_scale, 1.0)
		vp.use_taa = false
		calm_textures(vp)
	elif render_scale < 0.99:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
		vp.scaling_3d_scale = render_scale
		vp.fsr_sharpness = 0.9   # sharper, and paving and foliage crawl as you ride
		vp.use_taa = false
	else:
		# FSR 2 at full resolution looks crisper in a still, but fine detail flickers
		# over three times as much as with TAA (tools/gfx_bench.py flicker).
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.scaling_3d_scale = 1.0
		vp.use_taa = true
	vp.mesh_lod_threshold = float(p.lod)
	RenderingServer.environment_glow_set_use_bicubic_upscale(not lean)
	# Shadows.
	RenderingServer.directional_shadow_atlas_set_size(int(p.shadow_atlas) if full else 2048, true)   # phones: less memory
	RenderingServer.directional_soft_shadow_filter_set_quality(int(p.soft))
	if sky:
		if sky.lean != lean:
			sky.lean = lean
		sky.sun.directional_shadow_max_distance = float(p.shadow_dist)
		# At least 15 m: nearer, the seam would cut through the rider's own shadow.
		sky.sun.directional_shadow_split_1 = maxf(0.04, 15.0 / float(p.shadow_dist))
		sky.sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if int(p.splits) == 2 else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		var env := sky.env
		env.ssao_enabled = bool(p.ssao) and full
		env.ssil_enabled = bool(p.ssil) and full
		env.ssr_enabled = bool(p.ssr) and full
		env.volumetric_fog_enabled = bool(p.vfog) and full
		# Without volumetric fog, a little more height fog keeps the depth.
		sky.fog_base = 0.00009 if p.vfog and full else 0.00012
		sky.sky_mat.set_shader_parameter("cloud_steps", int(p.cloud[0]))
		sky.sky_mat.set_shader_parameter("cloud_light_steps", int(p.cloud[1]))
	RenderingServer.environment_set_volumetric_fog_volume_size(int(p.vfog_size), int(p.vfog_depth))
	var ssao_q := RenderingServer.ENV_SSAO_QUALITY_VERY_LOW if q <= 1 else (RenderingServer.ENV_SSAO_QUALITY_MEDIUM if q == 2 else RenderingServer.ENV_SSAO_QUALITY_HIGH)
	RenderingServer.environment_set_ssao_quality(ssao_q, true, 0.5, 2, 50.0, 300.0)
	# Litter and moss under the trees, and thinner grass there: High and Ultra.
	RenderingServer.global_shader_parameter_set("floor_detail", 1.0 if q >= 2 else 0.0)
	RenderingServer.global_shader_parameter_set("screen_mirror", 1.0 if bool(p.ssr) and full else 0.0)
	if world_root:
		var realm := world_root.get_node_or_null("World/FantasyRealm") as FantasyRealm
		# The blossoming trees of the fantasy world lose their look as simple ones, and
		# there are few of them.
		_apply_trees(world_root.get_node_or_null("World/Trees"), float(p.trees) * (1.3 if lean and realm else 1.0), float(p.full_shadows), lean)
		_apply_undergrowth(world_root.get_node_or_null("World/Undergrowth"), q)
		_apply_herbs(world_root.get_node_or_null("World/Herbs"), q)
		if realm:
			realm.set_quality(q)
		var water := world_root.get_node_or_null("WaterWorld") as WaterWorld
		if water:
			water.set_lean(lean)
		var dress := world_root.get_node_or_null("World/VolcanoDress") as VolcanoDress
		if dress:
			dress.set_quality(q)
		_apply_trails(world_root.get_node_or_null("World/Trails"), lean)
		var traffic := world_root.get_node_or_null("Traffic") as Traffic
		if traffic:
			traffic.set_count(int(p.riders))
		var finish_line := world_root.get_node_or_null("FinishLine")
		if finish_line and finish_line.has_method("set_quality"):
			finish_line.call("set_quality", q)
		var ride_fx := world_root.get_node_or_null("RideEffects")
		if ride_fx and ride_fx.has_method("set_quality"):
			ride_fx.call("set_quality", q)
		var grass := world_root.get_node_or_null("World/GrassField") as GrassField
		if grass and not is_equal_approx(grass.quality, float(p.grass)):
			grass.rebuild(float(p.grass))


## Shrubs: how far they are drawn, and shadows from High up (Medium and Low have
## the tree shadows and the grass below to hide that).
static func _apply_undergrowth(root: Node, q: int) -> void:
	if root == null:
		return
	for c in root.get_children():
		var m := c as MultiMeshInstance3D
		m.visibility_range_end = [85.0, 150.0, 220.0, 300.0][q]
		m.visibility_range_end_margin = 0.0 if q == 0 else 30.0
		m.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED if q == 0 else GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if q >= 2 else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Herbs: drawn up to a distance by quality (each plant shrinks away there), none on
## Low; the fallen branches on High and Ultra.
static func _apply_herbs(root: Node, q: int) -> void:
	if root == null:
		return
	var reach: float = [0.0, 25.0, 45.0, 60.0][q]
	for c in root.get_children():
		var m := c as MultiMeshInstance3D
		m.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED   # no transparent pass
		m.visibility_range_end_margin = 0.0
		if m.has_meta("herb"):
			m.visible = reach > 0.0
			m.visibility_range_end = reach + WorldBuilder.HERB_CELL * 0.71   # half a cell's diagonal
			(m.multimesh.mesh.surface_get_material(0) as ShaderMaterial).set_shader_parameter("far_fade", reach)
		else:
			m.visible = q >= 2


## Lean: the ferns, roots and stones along the trails only near the bike, and only
## the big pieces with shadows.
static func _apply_trails(root: Node, lean: bool) -> void:
	if root == null:
		return
	for c in root.get_children():
		var m := c as GeometryInstance3D
		if m == null:
			continue
		if not m.has_meta("full"):
			m.set_meta("full", [m.visibility_range_end, m.cast_shadow])
		var full: Array = m.get_meta("full")
		m.visibility_range_end = float(full[0]) * (0.5 if lean else 1.0)
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if lean and float(full[0]) < 100.0 else full[1]


## Trees: full models up to `near`, simple ones beyond (cross-fading at the seam,
## unless lean: fading trees are drawn as transparent ones). `full`: how far their
## leaf cards cast the shadows (see TreeShadows).
static func _apply_trees(root: Node, near: float, full: float, lean: bool) -> void:
	if root == null:
		return
	for c in root.get_children():
		var m := c as MultiMeshInstance3D
		if m == null:
			continue
		m.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED if lean else GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		if m.visibility_range_begin > 0.0:
			m.visibility_range_begin = near
		else:
			m.visibility_range_end = near
	var shadows := root as TreeShadows
	if shadows:
		shadows.configure(full, near)
