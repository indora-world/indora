// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// Soft glowing points: will-o'-wisps (MultiMesh, they drift around their spot)
// and fireflies (GPU particles, they blink). Camera-facing quads.

uniform float intensity = 2.5;
uniform float drift = 0.0;      // wisps: metres of drift around the instance origin
uniform bool blink = false;
uniform float day_dim = 1.0;

varying float v_blink;

void vertex() {
	float id = float(INSTANCE_ID) * 1.618;
	vec3 off = vec3(sin(TIME * 0.37 + id) * 0.9, sin(TIME * 0.61 + id * 1.7) * 0.5, cos(TIME * 0.29 + id * 2.3) * 0.9) * drift;
	float sc = length(MODEL_MATRIX[0].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0] * sc, INV_VIEW_MATRIX[1] * sc, INV_VIEW_MATRIX[2] * sc, MODEL_MATRIX[3] + vec4(off, 0.0));
	v_blink = blink ? smoothstep(0.2, 0.9, sin(TIME * (1.3 + fract(id) * 1.5) + id * 5.0)) : 1.0;
}

void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float r2 = dot(q, q);
	float a = exp(-r2 * 5.0) * 0.55 + exp(-r2 * 55.0);
	ALBEDO = COLOR.rgb * a * intensity * v_blink * COLOR.a * day_dim;
}
