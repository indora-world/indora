// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
#include "res://shaders/horizon.gdshaderinc"

// Celebratory incandescent sparks, cold-spark fountain jets, and aerial firework bursts.
// Uses additive HDR glow tuned for both bright daylight and dark night skies.

uniform bool streak_mode = true;
uniform float day_intensity = 3.6;
uniform float night_intensity = 2.6;
uniform float twinkle = 0.35;

varying float v_seed;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

void vertex() {
	v_seed = hash11(float(INSTANCE_ID) * 1.618 + 3.17);
	if (!streak_mode) {
		// Camera-facing billboard for starbursts, crackle glitters and muzzle flashes.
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
	float day_k = smoothstep(-0.08, 0.2, hz_sun_elev);
	float power = mix(night_intensity, day_intensity, day_k);
	float wink = 1.0 - twinkle * (0.5 + 0.5 * sin(TIME * (18.0 + v_seed * 16.0) + v_seed * 40.0));
	float a = 0.0;
	float core = 0.0;

	if (streak_mode) {
		// Tapered luminous spark streak: hot head at UV.y = 0, trailing glow towards UV.y = 1.
		float x = abs(UV.x * 2.0 - 1.0);
		float y = UV.y;
		float head = exp(-((x * x) * 14.0 + (y - 0.18) * (y - 0.18) * 26.0));
		float tail_w = mix(0.28, 0.06, y);
		float tail = exp(-(x * x) / max(tail_w * tail_w, 0.002)) * smoothstep(1.0, 0.1, y) * smoothstep(0.0, 0.12, y);
		a = head * 1.35 + tail * 0.72;
		core = head;
	} else {
		// Soft radial starburst with crisp 4-point sparkle spikes.
		vec2 q = UV * 2.0 - 1.0;
		float r2 = dot(q, q);
		float halo = exp(-r2 * 5.2) * 0.58 + exp(-r2 * 38.0) * 1.25;
		float spikes = exp(-abs(q.x) * 16.0 - abs(q.y) * 3.2) + exp(-abs(q.y) * 16.0 - abs(q.x) * 3.2);
		a = halo + spikes * 0.35 * exp(-r2 * 2.4);
		core = exp(-r2 * 32.0);
	}

	vec3 lin_col = pow(max(COLOR.rgb, vec3(0.0)), vec3(2.2));
	vec3 tint = mix(lin_col, vec3(1.0, 0.96, 0.84), clamp(core * 0.55, 0.0, 1.0));
	ALBEDO = tint * a * power * wink * COLOR.a;
}
