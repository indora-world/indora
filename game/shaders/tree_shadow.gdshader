// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode unshaded;

// The solid stand-ins for the shadows of far trees (see TreeShadows), drawn into
// the shadow maps only. UV: where the tree a vertex belongs to stands. Near the
// camera that tree casts with its leaf cards instead (foliage_card.gdshader).

global uniform vec4 tree_shadow;   // xyz: camera, w: reach of the card shadows

void vertex() {
	if (distance(UV, tree_shadow.xz) < tree_shadow.w) {
		VERTEX = vec3(0.0);
	}
}
