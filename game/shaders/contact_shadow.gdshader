// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
// Black laid over the ground, not a multiply blend: the mobile renderer scales
// what a shader writes, which darkens a multiplied quad as a whole.
render_mode unshaded, blend_mix, depth_draw_never, shadows_disabled, fog_disabled, cull_disabled;

// Soft ground darkening under riders and vehicles (see ContactShadow).

uniform vec2 size = vec2(1.0, 2.0);
uniform float strength = 0.6;
uniform float wheels = 0.0;   // > 0: two tyres this far apart touch the ground

void vertex() {
	// A little towards the camera, so the crown of the road never cuts through it.
	vec4 v = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	v.xyz *= 0.985;
	POSITION = PROJECTION_MATRIX * v;
}

void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float body = 1.0 - smoothstep(0.15, 1.0, length(q));
	float k = body * body * strength;
	if (wheels > 0.0) {
		vec2 m = q * size * 0.5;
		m.y = abs(m.y) - wheels * 0.5;
		float tyre = 1.0 - smoothstep(0.0, 1.0, length(m / vec2(0.07, 0.24)));
		k = max(k * 0.75, tyre * 0.75);
	}
	ALBEDO = vec3(0.0);
	ALPHA = k;
}
