// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// Directional optical glare for bike lights: faces the camera, fades out behind
// the housing, and grows subtly with distance so distant cyclists stay visible
// down dark roads without washing out the housing up close.

uniform vec3 light_col : source_color = vec3(1.0);
uniform float intensity = 2.0;
uniform float dir_sign = 1.0;        // +1 = local +Z (rear light), -1 = local -Z (front light)
uniform float side_spread = 0.0;     // how far past 90 deg the glare remains visible
uniform float dist_grow = 0.014;     // extra quad diameter (m) per metre of distance
uniform float max_scale = 2.0;

varying float v_vis;

void vertex() {
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec3 ldir = normalize(MODEL_MATRIX[2].xyz) * dir_sign;
	vec3 to_cam = CAMERA_POSITION_WORLD - origin;
	float dist = length(to_cam);
	vec3 view_dir = to_cam / max(dist, 1e-4);
	float ndv = dot(ldir, view_dir);
	v_vis = smoothstep(-side_spread, 0.35, ndv);
	float base_sc = length(MODEL_MATRIX[0].xyz);
	float sc = min(base_sc + dist * dist_grow, max_scale);
	// Pull a few cm towards the camera so the billboard never clips into its own housing.
	vec3 pos = origin + view_dir * min(dist * 0.04, 0.035);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * sc, INV_VIEW_MATRIX[1] * sc, INV_VIEW_MATRIX[2] * sc, vec4(pos, 1.0));
}

void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float r2 = dot(q, q);
	float halo = exp(-r2 * 5.5) * 0.45 + exp(-r2 * 38.0) * 0.85;
	ALBEDO = light_col * halo * intensity * v_vis;
}
