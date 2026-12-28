// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode cull_disabled;
#include "res://shaders/horizon.gdshaderinc"

// Wind-fluttering race pennants and the breakaway finish tape.
// UV.x = 0 is anchored to the pole; UV.x = 1 is the free/center tip.

uniform vec3 base_color : source_color = vec3(0.95, 0.65, 0.12);
uniform vec3 stripe_color : source_color = vec3(0.98, 0.97, 0.94);
uniform float wind_speed = 6.5;
uniform float wind_amp = 0.09;
uniform float phase_offset = 0.0;
uniform bool is_tape = false;
uniform float snap_progress : hint_range(0.0, 1.0) = 0.0;
uniform float tape_side = 1.0;   // -1 left half, +1 right half (for breakaway)
uniform float fade_alpha : hint_range(0.0, 1.0) = 1.0;

void vertex() {
	float free_k = UV.x;
	float t = TIME * wind_speed + phase_offset;
	float ripple = sin(free_k * 7.5 - t) * wind_amp * free_k * free_k;
	float ripple2 = sin(free_k * 13.0 - t * 1.6 + 1.1) * wind_amp * 0.35 * free_k;

	if (is_tape) {
		// Taut ribbon before snap; parts outward and whips forward in the rider's wake.
		float s = snap_progress;
		float whip = smoothstep(0.0, 0.45, s);
		float trail = smoothstep(0.0, 1.0, s);
		float flutter = sin(free_k * 10.0 - TIME * 16.0 + tape_side * 1.5) * (0.025 + 0.22 * whip) * free_k;
		VERTEX.z -= (1.55 * whip + 0.75 * trail) * free_k * free_k + flutter * 0.3;
		VERTEX.y += (0.22 * sin(whip * 3.14159) - 0.52 * trail * trail) * free_k + flutter * 0.45;
		VERTEX.x += tape_side * (1.15 * whip + 0.45 * trail) * free_k * free_k;
	} else {
		VERTEX.z += ripple + ripple2;
		VERTEX.y += cos(free_k * 5.0 - t * 0.8) * wind_amp * 0.25 * free_k;
	}
}

void fragment() {
	if (fade_alpha <= 0.01) {
		discard;
	}
	vec3 col = base_color;
	if (is_tape) {
		// Satin finish tape with subtle gold/white diagonal racing chevrons.
		float diag = fract(UV.x * 12.0 + UV.y * 0.8);
		float stripe = smoothstep(0.45, 0.48, diag) * (1.0 - smoothstep(0.55, 0.58, diag));
		float border = smoothstep(0.14, 0.18, UV.y) * smoothstep(0.14, 0.18, 1.0 - UV.y);
		col = mix(stripe_color, base_color, border * (1.0 - stripe * 0.6));
		ROUGHNESS = 0.35;
	} else {
		// Racing pennant with clean double accent stripe.
		float band = smoothstep(0.28, 0.31, UV.x) * (1.0 - smoothstep(0.42, 0.45, UV.x));
		col = mix(base_color, stripe_color, band * 0.85);
		ROUGHNESS = 0.62;
	}
	ALBEDO = col;
	// Subtle evening sheen so the finish tape and pennants remain legible at dusk/night.
	float night_k = 1.0 - smoothstep(-0.04, 0.14, hz_sun_elev);
	EMISSION = col * (is_tape ? 0.22 + 0.35 * night_k : 0.06 + 0.12 * night_k);
	ALPHA = fade_alpha;
}
