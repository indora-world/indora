# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name ContactShadow
extends RefCounted
## The dark ground under something that stands on it: the body hides part of the sky
## there. The sun's shadow map cannot show that (and shows nothing under clouds or on
## the night side of a mountain); without it riders and cars seem to float. A single
## blended quad, cheap enough for every preset.

const SHADER := preload("res://shaders/contact_shadow.gdshader")

static var _mesh: PlaneMesh
static var _materials := {}


## `size`: width and length of the footprint (m); `strength` 0..1. `wheels`: distance
## of the two tyre contact points along the length, 0 for a solid footprint.
static func add_to(parent: Node3D, size: Vector2, strength: float, wheels := 0.0, at := Vector3.ZERO) -> MeshInstance3D:
	if _mesh == null:
		_mesh = PlaneMesh.new()
		_mesh.size = Vector2.ONE
	var key := [size, strength, wheels]
	if not _materials.has(key):
		var m := ShaderMaterial.new()
		m.shader = SHADER
		m.set_shader_parameter("size", size)
		m.set_shader_parameter("strength", strength)
		m.set_shader_parameter("wheels", wheels)
		_materials[key] = m
	var mi := MeshInstance3D.new()
	mi.name = "ContactShadow"
	mi.mesh = _mesh
	mi.material_override = _materials[key]
	mi.scale = Vector3(size.x, 1.0, size.y)
	mi.position = at + Vector3(0.0, 0.02, 0.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 90.0
	parent.add_child(mi)
	return mi
