# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name GrassField
extends Node3D
## Dense grass and flowers around the camera (see grass_field.gdshader). Each
## layer is one MultiMesh on a fixed grid that snaps to the camera in steps of its
## spacing; placement, coverage and fading happen on the GPU.

const SHADER := preload("res://shaders/grass_field.gdshader")

## Quality: 1.0 = full density; lower values thin out and shorten the field.
@export var quality := 1.0
## Enchanted realm: flower carpets on the meadow parcels, lusher grass.
var fantasy := false
## Fire and ice: golden grass, lupine meadows, nothing on lava and clay.
var volcano := false

var _layers: Array[MultiMeshInstance3D] = []
var _spacing: Array[float] = []


var _args := []
var _mask_tex: ImageTexture


## No grass where the rock faces stand out of the ground (weights from the bake).
func clear_rock(weight: PackedFloat32Array) -> void:
	var mask: Image = _args[1]
	var img := Image.create_from_data(mask.get_width(), mask.get_height(), false, Image.FORMAT_R8, TerrainBake.clear_rock(mask.get_data(), weight))
	_args[1] = img
	_mask_tex.update(img)


## Rebuilds all layers at a new quality (graphics settings).
func rebuild(q: float) -> void:
	if _args.is_empty():
		return
	quality = q
	for l in _layers:
		l.queue_free()
	_layers.clear()
	_spacing.clear()
	setup.callv(_args)


## `htex`: render-grid heights (R32F); `mask`: R8 image, 1 where grass may grow.
func setup(htex: Texture2D, mask: Image, noise_tex: Texture2D, card_mesh: Callable) -> void:
	_args = [htex, mask, noise_tex, card_mesh]
	var mtex := ImageTexture.create_from_image(mask)
	_mask_tex = mtex
	var q := clampf(quality, 0.3, 1.5)
	# name, card, spacing, radius, fade_out, fade_in, density, scale, extra
	var specs := [
		["grass_near", "grass_card", (0.42 if q >= 1.0 else 0.5) / sqrt(q), 26.0, Vector2(17, 25), Vector2.ZERO, 1.0, Vector2(0.7, 1.25), {}],
		["grass_mid", "grass_card", 1.0 / sqrt(q), 75.0 * q, Vector2(48, 72) * q, Vector2(17, 25), 1.0, Vector2(1.0, 1.6), {}],
		["meadow", "meadow_card", 1.8, 60.0, Vector2(40, 58), Vector2.ZERO, 0.4, Vector2(0.8, 1.3), {}],
		["flowers_white", "flowers_white", 1.3, 48.0, Vector2(32, 46), Vector2.ZERO, 0.9, Vector2(0.8, 1.2), {patch_freq = 0.02, patch_band = Vector2(0.55, 0.7), patch_offset = Vector2(0.1, 0.3)}],
		["flowers_yellow", "flowers_yellow", 1.3, 48.0, Vector2(32, 46), Vector2.ZERO, 0.9, Vector2(0.8, 1.2), {patch_freq = 0.017, patch_band = Vector2(0.58, 0.72), patch_offset = Vector2(0.6, 0.2)}],
		["flowers_purple", "flowers_purple", 1.4, 48.0, Vector2(32, 46), Vector2.ZERO, 0.8, Vector2(0.8, 1.2), {patch_freq = 0.023, patch_band = Vector2(0.6, 0.74), patch_offset = Vector2(0.35, 0.8)}],
	]
	for s in specs:
		if volcano and str(s[1]) == "flowers_purple":
			s[1] = "flowers_lupine"
		var mat := ShaderMaterial.new()
		mat.shader = SHADER
		mat.set_shader_parameter("albedo_tex", load("res://assets/foliage/%s_color.png" % s[1]))
		mat.set_shader_parameter("normal_tex", load("res://assets/foliage/%s_normal.png" % s[1]))
		mat.set_shader_parameter("noise_tex", noise_tex)
		mat.set_shader_parameter("height_tex", htex)
		mat.set_shader_parameter("mask_tex", mtex)
		mat.set_shader_parameter("world_size", WorldGen.SIZE)
		mat.set_shader_parameter("height_res", float(WorldGen.FRES))
		mat.set_shader_parameter("spacing", s[2])
		mat.set_shader_parameter("fade_out", s[4])
		mat.set_shader_parameter("fade_in", s[5])
		mat.set_shader_parameter("density", s[6])
		mat.set_shader_parameter("scale_range", s[7])
		mat.set_shader_parameter("spread", 1.3 if str(s[1]) == "grass_card" and q >= 0.5 else 1.0)
		mat.set_shader_parameter("tint", Color(0.98, 0.95, 0.98) if str(s[1]).begins_with("grass") else Color(1, 1, 1))
		mat.set_shader_parameter("is_flower", str(s[1]).begins_with("flowers"))
		for k in s[8]:
			mat.set_shader_parameter(k, s[8][k])
		if volcano:
			mat.set_shader_parameter("volcano", 1.0)
			if str(s[1]) == "flowers_lupine":
				mat.set_shader_parameter("bloom_kind", 3)
				mat.set_shader_parameter("scale_range", Vector2(0.95, 1.35))
		if fantasy:
			mat.set_shader_parameter("fantasy", 1.0)
			match str(s[1]):
				"grass_card":
					mat.set_shader_parameter("tint", Color(1.0, 1.04, 0.88))
				"flowers_purple":
					mat.set_shader_parameter("bloom_kind", 1)
					mat.set_shader_parameter("patch_band", Vector2(0.5, 0.64))
				"flowers_yellow":
					mat.set_shader_parameter("bloom_kind", 2)
					mat.set_shader_parameter("patch_band", Vector2(0.5, 0.64))
				"flowers_white":   # rose meadows
					mat.set_shader_parameter("bloom_kind", 3)
					mat.set_shader_parameter("tint", Color(1.25, 0.72, 0.9))
					mat.set_shader_parameter("patch_band", Vector2(0.48, 0.62))
		var mesh: ArrayMesh = card_mesh.call()
		if quality < 0.5:
			mesh = _two_cards(mesh)
		mesh.surface_set_material(0, mat)
		_add_layer(s[0], mesh, s[2], s[3])


func _add_layer(layer_name: String, mesh: Mesh, spacing: float, radius: float) -> void:
	# In tiles, so that those beside and behind the camera are not drawn.
	var n := int(ceil(radius / spacing))
	var tile := radius / 2.5
	var tiles := {}
	for j in range(-n, n + 1):
		for i in range(-n, n + 1):
			var o := Vector3(i * spacing, 0.0, j * spacing)
			if o.length() <= radius + spacing:
				var key := Vector2i(roundi(o.x / tile), roundi(o.z / tile))
				if not tiles.has(key):
					tiles[key] = [] as Array[Transform3D]
				tiles[key].append(Transform3D(Basis.IDENTITY, o))
	for key: Vector2i in tiles:
		_add_tile(layer_name, mesh, tiles[key], Vector3(key.x, 0.0, key.y) * tile, tile * 0.5 + spacing + 2.0)
		_spacing.append(spacing)


## The first two of the three crossed cards: a third less to draw.
static func _two_cards(mesh: ArrayMesh) -> ArrayMesh:
	var a := mesh.surface_get_arrays(0)
	if a[Mesh.ARRAY_INDEX] != null:
		var idx: PackedInt32Array = a[Mesh.ARRAY_INDEX]
		a[Mesh.ARRAY_INDEX] = idx.slice(0, idx.size() / 3 * 2)
	else:
		a[Mesh.ARRAY_INDEX] = PackedInt32Array(range((a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3 * 2))
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return out


func _add_tile(layer_name: String, mesh: Mesh, xforms: Array[Transform3D], middle: Vector3, half: float) -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for k in xforms.size():
		mm.set_instance_transform(k, xforms[k])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = layer_name
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# The node moves with the camera; vertices end up on the terrain far below/above 0.
	mmi.custom_aabb = AABB(middle + Vector3(-half, -200.0, -half), Vector3(half * 2.0, 1200.0, half * 2.0))
	add_child(mmi)
	_layers.append(mmi)


func _process(_dt: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var c := cam.global_position
	for k in _layers.size():
		var s := _spacing[k]
		_layers[k].global_position = Vector3(roundf(c.x / s) * s, 0.0, roundf(c.z / s) * s)
