// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley, specular_disabled;

// A square wheat field with a crop circle pressed into it. Standing wheat in
// rows; the flattened parts are paler and swirl around the centre.

#include "res://shaders/horizon.gdshaderinc"

uniform vec2 centre = vec2(0.0);
uniform float half_size = 28.0;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

varying float v_sun;
varying vec2 v_p;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_p = wp.xz - centre;
}

float disc(vec2 p, vec2 c, float r) {
	return 1.0 - smoothstep(r - 0.25, r + 0.25, length(p - c));
}

float ring(float r, float a, float b) {
	return smoothstep(a - 0.25, a + 0.25, r) * (1.0 - smoothstep(b - 0.25, b + 0.25, r));
}

void fragment() {
	vec2 p = v_p;
	float r = length(p);
	float ang = atan(p.y, p.x);
	// The pattern: a big swirl, two rings, a path and three satellite circles.
	float flat_ = disc(p, vec2(0.0), 5.5);
	flat_ = max(flat_, ring(r, 9.0, 10.6));
	flat_ = max(flat_, ring(r, 15.2, 16.4));
	flat_ = max(flat_, step(abs(p.x), 0.8) * step(5.0, p.y) * step(p.y, 16.0));
	for (int k = 0; k < 3; k++) {
		float a = 1.5708 + float(k) * 2.0944;
		vec2 c = vec2(cos(a), sin(a)) * 21.5;
		flat_ = max(flat_, disc(p, c, 2.6));
		flat_ = max(flat_, ring(length(p - c), 3.6, 4.2));
	}
	float n = texture(noise_tex, p * 0.05).r;
	float fine = texture(noise_tex, p * 0.9).r;
	// Standing wheat: golden rows with darker gaps between them.
	float rows = 0.5 + 0.5 * sin(p.x * 5.2 + n * 2.0);
	vec3 wheat = mix(vec3(0.55, 0.44, 0.17), vec3(0.78, 0.63, 0.3), rows * 0.6 + fine * 0.4);
	wheat *= 0.85 + 0.3 * n;
	// Flattened: pale straw laid in a swirl.
	float swirl = 0.5 + 0.5 * sin(ang * 14.0 + r * 1.3 + fine * 1.5);
	vec3 laid = mix(vec3(0.82, 0.74, 0.5), vec3(0.93, 0.86, 0.62), swirl);
	// Soft shade along the edges of the standing wheat.
	float edge = smoothstep(0.0, 0.5, flat_) * (1.0 - smoothstep(0.5, 1.0, flat_));
	ALBEDO = mix(wheat, laid, flat_) * (1.0 - 0.25 * edge);
	// Ragged field border fades into the meadow.
	float border = max(abs(p.x), abs(p.y));
	ALPHA = 1.0 - smoothstep(half_size - 2.5 + fine * 2.0, half_size + fine * 2.0, border);
	ALPHA_SCISSOR_THRESHOLD = 0.5;
	ROUGHNESS = 1.0;
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_sun = hz_sun(wp, 0.03) * cloud_shadow(wp, TIME);
	AO = mix(0.5, 1.0, hz_sky_vis(wp));
	AO_LIGHT_AFFECT = 0.0;
}

void light() {
	float vis = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= v_sun;
	}
	DIFFUSE_LIGHT += clamp(dot(NORMAL, LIGHT), 0.0, 1.0) * vis * LIGHT_COLOR / PI;
}
