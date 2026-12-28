// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled, depth_draw_never, skip_vertex_transform;

// Rain streaks: thin cards stretched along the drops' velocity relative to the
// camera, so that they lean into the ride like the streaks of a long exposure.

global uniform float rain;
uniform vec3 rel_vel = vec3(0.0, -9.0, 0.0);   // world space: the drops' fall minus the camera's own motion
uniform vec4 tint : source_color = vec4(0.8, 0.86, 0.94, 0.3);
uniform float streak_s = 0.06;                 // seconds of travel that one streak draws
uniform float width_m = 0.012;

varying float v_alpha;

void vertex() {
	vec3 centre = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float dist = length(centre);
	vec3 dir = normalize((VIEW_MATRIX * vec4(rel_vel, 0.0)).xyz);
	vec3 across = cross(dir, centre / max(dist, 0.001));
	vec3 side = across / max(length(across), 0.0001);
	// Never thinner than about a pixel: finer streaks would flicker. Thicker ones fade
	// by the same factor so that they do not look like rods.
	float w = max(width_m, dist * 0.0016);
	float len = length(rel_vel) * streak_s;
	VERTEX = centre + side * VERTEX.x * w + dir * VERTEX.y * len;
	v_alpha = rain * (width_m / w) * smoothstep(0.7, 2.5, dist) * (1.0 - smoothstep(18.0, 30.0, dist));
}

void fragment() {
	float across_k = 1.0 - abs(UV.x * 2.0 - 1.0);   // soft at the sides
	float along_k = sin(UV.y * 3.14159);            // and at both ends
	ALBEDO = tint.rgb;
	ALPHA = tint.a * v_alpha * across_k * along_k;
}
