// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "res://shaders/horizon.gdshaderinc"

// High-speed aerodynamic slipstream wind streaks and glowing volcanic embers.

uniform bool ember_mode = false;
uniform float intensity = 1.0;
uniform float sprint_warmth : hint_range(0.0, 1.0) = 0.0;

varying float v_seed;
varying float v_alpha;
varying float v_cam_fade;
varying vec3 v_lin_col;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

void vertex() {
	v_seed = hash11(float(INSTANCE_ID) * 2.17 + 1.31);
	v_alpha = COLOR.a;
	v_lin_col = pow(max(COLOR.rgb, vec3(0.0)), vec3(2.2));
	vec3 view_center = (VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0)).xyz;
	float cam_dist = length(view_center);
	// Fade softly near the camera lens so streaks and embers never loom large in front of the view.
	v_cam_fade = ember_mode ? smoothstep(1.8, 4.0, cam_dist) : smoothstep(2.6, 5.6, cam_dist);
	if (ember_mode) {
		float sc = length(MODEL_MATRIX[0].xyz);
		MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
			INV_VIEW_MATRIX[0] * sc,
			INV_VIEW_MATRIX[1] * sc,
			INV_VIEW_MATRIX[2] * sc,
			MODEL_MATRIX[3]
		);
	}
}

void fragment() {
	if (intensity <= 0.005 || v_alpha <= 0.005 || v_cam_fade <= 0.005) {
		discard;
	}
	float day_k = smoothstep(-0.08, 0.2, hz_sun_elev);

	if (ember_mode) {
		vec2 q = UV * 2.0 - 1.0;
		float r2 = dot(q, q);
		float core = exp(-r2 * 24.0);
		float halo = exp(-r2 * 5.5) * 0.48;
		float wink = 0.55 + 0.45 * sin(TIME * (5.5 + v_seed * 8.0) + v_seed * 31.0);
		float power = mix(2.5, 3.4, day_k) * intensity * wink;
		vec3 col = mix(v_lin_col, vec3(1.0, 0.92, 0.65), clamp(core * 0.60, 0.0, 1.0));
		ALBEDO = col * (core * 1.35 + halo) * power * v_alpha * v_cam_fade;
	} else {
		// Sleek gossamer aerodynamic wind streamline tapering softly at both ends.
		float x = abs(UV.x * 2.0 - 1.0);
		float y = UV.y;
		float across = exp(-x * x * 16.0);
		float along = smoothstep(0.0, 0.25, y) * smoothstep(1.0, 0.14, y);
		float a = across * along;
		vec3 cool_air = vec3(0.76, 0.89, 1.0);
		vec3 warm_sprint = vec3(1.0, 0.86, 0.56);
		vec3 tint = mix(cool_air, warm_sprint, sprint_warmth * 0.45);
		float power = mix(0.22, 0.46, day_k) * intensity;
		ALBEDO = tint * a * power * v_alpha * v_cam_fade;
	}
}
