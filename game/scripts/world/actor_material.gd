# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name ActorMaterial
## Converts imported glTF materials (StandardMaterial3D) to actor.gdshader, which
## adds the baked terrain horizon and cloud shadows to standard PBR shading.

const SHADER := preload("res://shaders/actor.gdshader")


static func from_standard(src: Material) -> Material:
	var std := src as BaseMaterial3D
	if std == null:
		return src
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("albedo", Color(std.albedo_color.r, std.albedo_color.g, std.albedo_color.b))
	m.set_shader_parameter("roughness", std.roughness)
	m.set_shader_parameter("metallic", std.metallic)
	if std.albedo_texture:
		m.set_shader_parameter("albedo_tex", std.albedo_texture)
	if std.normal_enabled and std.normal_texture:
		m.set_shader_parameter("normal_tex", std.normal_texture)
		m.set_shader_parameter("use_normal", true)
	if std.roughness_texture:
		m.set_shader_parameter("roughness_tex", std.roughness_texture)
		m.set_shader_parameter("roughness_channel", _channel(std.roughness_texture_channel))
	if std.metallic_texture:
		m.set_shader_parameter("metallic_tex", std.metallic_texture)
		m.set_shader_parameter("metallic_channel", _channel(std.metallic_texture_channel))
	return m


## Non-metal and rough for every converted material under `root` (for models
## exported with shiny settings, like the sheep's wool).
static func matte(root: Node, roughness := 0.95) -> void:
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		for si in mi.mesh.get_surface_count():
			var m := mi.get_surface_override_material(si) as ShaderMaterial
			if m != null:
				m.set_shader_parameter("metallic", 0.0)
				m.set_shader_parameter("roughness", roughness)


## Swap every surface material under `root`.
static func convert_tree(root: Node) -> void:
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		for si in mi.mesh.get_surface_count():
			mi.set_surface_override_material(si, from_standard(mi.mesh.surface_get_material(si)))


static func _channel(ch: int) -> Vector4:
	var v := Vector4.ZERO
	v[clampi(ch, 0, 3)] = 1.0
	return v
