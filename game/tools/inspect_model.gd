# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Debug: print the skeleton of a glTF model (bone, parent, rest position in model space).
func _init() -> void:
	var path := "res://assets/rider/rider.glb"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--model="):
			path = a.substr(8)
	var inst := (load(path) as PackedScene).instantiate()
	for n in inst.find_children("*", "", true, false):
		print("node ", n.get_path(), " ", n.get_class(), " ", n.transform.origin if n is Node3D else "", " ", (n as Node3D).basis.get_scale() if n is Node3D else "")
	for ap in inst.find_children("*", "AnimationPlayer", true, false):
		for an in (ap as AnimationPlayer).get_animation_list():
			print("anim ", an, " ", (ap as AnimationPlayer).get_animation(an).length)
	var sk := inst.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	if OS.get_cmdline_user_args().has("--nobones"): sk = null
	for b in (sk.get_bone_count() if sk else 0):
		var g := sk.get_bone_global_rest(b)
		print("bone %d %s parent=%d at (%.3f, %.3f, %.3f)" % [b, sk.get_bone_name(b), sk.get_bone_parent(b), g.origin.x, g.origin.y, g.origin.z])
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		print("mesh ", mi.name, " aabb ", (mi as MeshInstance3D).get_aabb(), " surfaces ", (mi as MeshInstance3D).mesh.get_surface_count())
	quit()
