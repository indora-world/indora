# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Writes the riders as they sit on the bike, for tools/bake_jersey.py:
##   godot --headless --path game -s tools/dump_rider_pose.gd -- --out=<folder>
## One <name>.json each: skinned points in avatar space (facing -Z), UVs, triangles
## and which point of the model each one is (an import may reorder them).

const PEOPLE := {"rider": "", "rider_woman": "rider_woman"}


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var out := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.trim_prefix("--out=")
	for id: String in PEOPLE:
		var r := RiderAvatar.new()
		r.person = PEOPLE[id]
		root.add_child(r)
		await process_frame
		for i in 240:   # seated on the hoods at cruising speed, every spring settled
			r.animate(9.5, 88.0, 1.0 / 60.0, 190.0)
		await process_frame
		var sk: Skeleton3D = r.find_children("*", "Skeleton3D", true, false)[0]
		sk.force_update_all_bone_transforms()
		var data := {p = [], uv = [], f = [], id = []}
		for mi: MeshInstance3D in sk.get_parent().find_children("*", "MeshInstance3D", true, false):
			if mi.skin == null:
				continue
			# Skinned here: without a window there is no skinning on the GPU to read back.
			var xf := r.global_transform.affine_inverse() * sk.global_transform
			var bones: Array[Transform3D] = []
			for b in mi.skin.get_bind_count():
				var bone := mi.skin.get_bind_bone(b)
				if bone < 0:
					bone = sk.find_bone(mi.skin.get_bind_name(b))
				bones.append(xf * sk.get_bone_global_pose(bone) * mi.skin.get_bind_pose(b))
			for s in mi.mesh.get_surface_count():
				var arr := mi.mesh.surface_get_arrays(s)
				var points: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var ids: PackedInt32Array = arr[Mesh.ARRAY_BONES]
				var weights: PackedFloat32Array = arr[Mesh.ARRAY_WEIGHTS]
				var per := ids.size() / points.size()
				var base: int = data.p.size() / 3
				for i in points.size():
					var q := Vector3.ZERO
					for k in per:
						if weights[i * per + k] > 0.0:
							q += weights[i * per + k] * (bones[ids[i * per + k]] * points[i])
					data.p.append_array([q.x, q.y, q.z])
				var custom: PackedFloat32Array = arr[Mesh.ARRAY_CUSTOM0]
				for i in points.size():
					data.id.append(roundi(custom[i * 4 + 3]))
				for t: Vector2 in arr[Mesh.ARRAY_TEX_UV]:
					data.uv.append_array([t.x, t.y])
				for i: int in arr[Mesh.ARRAY_INDEX]:
					data.f.append(base + i)
		var file := FileAccess.open(out.path_join(id + ".json"), FileAccess.WRITE)
		file.store_string(JSON.stringify(data))
		print(id, ": ", data.p.size() / 3, " points, ", data.f.size() / 3, " triangles")
		r.queue_free()
	quit()
