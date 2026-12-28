// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode blend_mix, unshaded, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// A puddle on the water (BoatWake): where a blade pulled or a drop fell. A ring
// that grows and fades round a patch of churned foam. `age` and `power` are set
// per puddle; the quad is 1 m wide at scale 1.

instance uniform float age = 99.0;       // seconds since it was made
instance uniform float power = 1.0;
instance uniform float seed = 0.0;
uniform float life = 2.6;
uniform float day = 1.0;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

void fragment() {
	float k = clamp(age / life, 0.0, 1.0);
	vec2 p = (UV - 0.5) * 2.0;
	float r = length(p);
	float grow = 1.0 - pow(1.0 - k, 2.2);
	float ring_r = mix(0.12, 0.92, grow);
	float w = mix(0.09, 0.16, k);
	float ring = exp(-pow((r - ring_r) / w, 2.0)) * (1.0 - k);
	// The churned middle: foam that breaks up as it ages.
	float n = texture(noise_tex, UV * 0.8 + vec2(seed, seed * 0.37)).r;
	float core = smoothstep(ring_r, ring_r * 0.15, r) * smoothstep(0.34, 0.62, n + 0.3 * (1.0 - k)) * pow(1.0 - k, 1.5);
	float a = clamp(ring * 0.3 + core * 0.55, 0.0, 1.0) * smoothstep(1.0, 0.7, r) * smoothstep(0.0, 0.08, k) * power;
	ALBEDO = vec3(0.9, 0.95, 0.97) * mix(0.16, 1.0, day);
	ALPHA = a;
}
