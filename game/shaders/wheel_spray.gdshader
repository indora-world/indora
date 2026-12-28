// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
#include "res://shaders/horizon.gdshaderinc"

// Tyre spray aerosol mist, water rooster-tail droplets, dirt dust plumes,
// and kicked-up trail gravel flecks. Lit softly by the world sun and sky.

uniform bool streak_mode = false;
uniform float gloss : hint_range(0.0, 1.0) = 0.0;   // >0 for wet water droplets/spray
uniform float opacity = 1.0;

varying float v_seed;
varying vec3 v_world_pos;
varying vec3 v_lin_col;
varying float v_alpha;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

void vertex() {
	v_seed = hash11(float(INSTANCE_ID) * 1.93 + 0.41);
	v_lin_col = pow(max(COLOR.rgb, vec3(0.0)), vec3(2.2));
	v_alpha = COLOR.a;
	v_world_pos = MODEL_MATRIX[3].xyz;
	if (!streak_mode) {
		// Camera-facing billboard rotated by a stable per-particle angle for organic clouds.
		float sc = length(MODEL_MATRIX[0].xyz);
		float ang = v_seed * 6.28318 + TIME * (v_seed - 0.5) * 0.9;
		float ca = cos(ang);
		float sa = sin(ang);
		vec4 r0 = (INV_VIEW_MATRIX[0] * ca + INV_VIEW_MATRIX[1] * sa) * sc;
		vec4 r1 = (-INV_VIEW_MATRIX[0] * sa + INV_VIEW_MATRIX[1] * ca) * sc;
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(r0, r1, INV_VIEW_MATRIX[2] * sc, MODEL_MATRIX[3]);
	}
}

void fragment() {
	if (v_alpha <= 0.005 || opacity <= 0.005) {
		discard;
	}
	float mask = 0.0;
	if (streak_mode) {
		// Elongated water droplet streak or crisp gravel fleck.
		float x = abs(UV.x * 2.0 - 1.0);
		float y = UV.y;
		float body = smoothstep(1.0, 0.25, x) * sin(y * 3.14159);
		float head = exp(-((x * x) * 9.0 + (y - 0.28) * (y - 0.28) * 18.0));
		mask = mix(body * 0.85, max(body * 0.65, head), gloss);
	} else {
		// Wispy multi-lobe cloud puff so dust and mist look natural, never circular stamps.
		vec2 q = UV * 2.0 - 1.0;
		float r = length(q);
		float a = atan(q.y, q.x);
		float wisp = 0.84 + 0.12 * sin(a * 3.0 + v_seed * 12.0) + 0.08 * cos(a * 5.0 - v_seed * 19.0);
		float d = r / wisp;
		mask = smoothstep(1.0, 0.12, d);
		mask *= mask;
	}
	if (mask <= 0.005) {
		discard;
	}

	float day_k = smoothstep(-0.08, 0.2, hz_sun_elev);
	vec3 cam_pos = INV_VIEW_MATRIX[3].xyz;
	vec3 view_dir = normalize(v_world_pos - cam_pos);
	// Forward-scattering backlit glow when looking towards the sun through dust or water mist.
	float back_lit = pow(max(dot(view_dir, hz_sun_dir), 0.0), 3.0) * day_k;
	vec3 sun_tint = mix(vec3(1.0, 0.92, 0.78), vec3(0.90, 0.94, 0.98), gloss);
	vec3 ambient = mix(vec3(0.18, 0.22, 0.27), vec3(0.76, 0.79, 0.82), day_k);
	vec3 col = v_lin_col * ambient + sun_tint * back_lit * (0.26 + 0.20 * gloss);
	// Subtle specular glint on water droplets in daylight or headlamp scatter at night.
	col += vec3(0.86, 0.91, 0.96) * gloss * (0.10 * day_k + 0.08 * (1.0 - day_k)) * mask;

	ALBEDO = col;
	ALPHA = clamp(mask * v_alpha * opacity, 0.0, 1.0);
}
