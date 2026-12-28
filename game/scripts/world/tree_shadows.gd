# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name TreeShadows
extends Node3D
## The card trees, and who casts their shadows. Near the camera a tree does that
## itself, cut from its leaf cards. Further out the cards cost far more than their
## dappled shade shows, so there it casts with a solid stand-in. The two shaders
## (foliage_card, tree_shadow) swap them tree by tree from one shared distance;
## this node publishes it and stops whole cells from casting their cards.
##
## The stand-ins are one mesh per cell, built when a preset first asks for them:
## Low keeps the cards everywhere, and on an integrated GPU extra memory alone
## costs frame time (a second MultiMesh per cell and kind cost 4 ms).

const STAND_IN_SHADER := preload("res://shaders/tree_shadow.gdshader")
## Instance alpha of a tree that has a stand-in (the card shader looks for it).
const HAS_STAND_IN := 0.5
## Metres the camera moves before the cells are looked at again.
const STEP := 4.0
const EVERYWHERE := 1.0e9

## {trees: its nodes, parts: [[solid shape, items], ...], box, solid, cards}
var _cells: Array[Dictionary] = []
var _reach := EVERYWHERE
var _seen_from := Vector3.INF
var _material: ShaderMaterial


## `trees`: a cell's tree nodes, one per kind. `parts`: for each of them
## [triangles of its solid shape, its [transform, ...] items].
func add_cell(trees: Array[MultiMeshInstance3D], parts: Array) -> void:
	if trees.is_empty():
		return
	var box := trees[0].multimesh.get_aabb()
	for t in trees:
		box = box.merge(t.multimesh.get_aabb())
	_cells.append({"trees": trees, "parts": parts, "box": box, "solid": null, "cards": true})


## Trees within `reach` metres of the camera cast with their cards (INF: all of
## them), those beyond with a stand-in, up to where the trees are drawn.
func configure(reach: float, view_range: float) -> void:
	_reach = minf(reach, EVERYWHERE)
	_seen_from = Vector3.INF
	for cell in _cells:
		if _reach < EVERYWHERE and cell.solid == null:
			cell.solid = _build_solid(cell)
		var solid := cell.solid as MeshInstance3D
		if solid:
			solid.visible = _reach < EVERYWHERE
			solid.visibility_range_end = view_range
		_cast(cell, true)
	set_process(true)
	_process(0.0)


func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var eye := cam.global_position
	RenderingServer.global_shader_parameter_set("tree_shadow", Vector4(eye.x, eye.y, eye.z, _reach))
	if _reach == EVERYWHERE or eye.distance_squared_to(_seen_from) < STEP * STEP:
		return
	_seen_from = eye
	for cell in _cells:
		# STEP more than the shaders use: the camera moves on until the next look.
		var cards := _flat_distance(cell.box, eye) < _reach + STEP
		if cards != cell.cards:
			_cast(cell, cards)


func _cast(cell: Dictionary, cards: bool) -> void:
	cell.cards = cards
	for t: MultiMeshInstance3D in cell.trees:
		t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cards else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _build_solid(cell: Dictionary) -> MeshInstance3D:
	var verts := PackedVector3Array()
	var stands := PackedVector2Array()
	for part: Array in cell.parts:
		var shape: PackedVector3Array = part[0]
		var stand := PackedVector2Array()
		stand.resize(shape.size())
		for item: Array in part[1]:
			var xf: Transform3D = item[0]
			verts.append_array(xf * shape)
			stand.fill(Vector2(xf.origin.x, xf.origin.z))
			stands.append_array(stand)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = stands
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = STAND_IN_SHADER
	mesh.surface_set_material(0, _material)
	var solid := MeshInstance3D.new()
	solid.mesh = mesh
	solid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	add_child(solid)
	return solid


## Metres over the ground from `p` to the cell, 0 inside it. Height is left out:
## on a mountainside a cell is very tall.
static func _flat_distance(box: AABB, p: Vector3) -> float:
	var dx := maxf(maxf(box.position.x - p.x, p.x - box.end.x), 0.0)
	var dz := maxf(maxf(box.position.z - p.z, p.z - box.end.z), 0.0)
	return sqrt(dx * dx + dz * dz)
