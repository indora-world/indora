// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Molten lava: dark crust plates drift down the flow over glowing orange melt,
// faster and hotter mid-stream and near the vent, crustier towards the banks and
// the front. UV: metres across (0 at the centre line) and along the flow;
// UV2.x: 0 at the banks .. 1 mid-stream, UV2.y: 0 at the vent .. 1 at the front.

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float speed = 1.1;           // metres per second mid-stream
uniform vec3 hot : source_color = vec3(1.0, 0.62, 0.16);
uniform vec3 warm : source_color = vec3(0.92, 0.2, 0.03);
uniform float glow = 5.0;
uniform float crust_base = 0.0;      // extra crust everywhere (the crater lake)

varying vec2 v_mid;

const float DRIFT = 0.65;   // the pattern as a whole, as a part of `speed`
const float RENEW = 24.0;   // seconds

// The crust (x: plates, y: fine structure, around 0) of a lane that is `lead` m/s faster
// than the whole. Lanes that drift apart for good would pull the plates out into
// stripes, so they do it for RENEW seconds and start again, at a new place in the noise.
vec2 crust_at(vec2 uv, float lead, float turn) {
	vec2 p = vec2(uv.x + mod(floor(turn), 10.0) * 7.3, uv.y - lead * (fract(turn) - 0.5) * RENEW);
	return vec2(texture(noise_tex, p * 0.05).r, texture(noise_tex, p * 0.19 + vec2(0.3, 0.1)).r) - 0.5;
}

void vertex() {
	v_mid = UV2;
}

void fragment() {
	float centre = clamp(v_mid.x, 0.0, 1.0);
	float v = speed * (0.3 + 0.7 * sqrt(centre));
	vec2 p = vec2(UV.x, UV.y - TIME * speed * DRIFT);
	// Two of them, half a turn apart: each starts again while only the other is seen.
	float turn = TIME / RENEW;
	float w = 1.0 - abs(2.0 * fract(turn) - 1.0);
	vec2 n = crust_at(p, v - speed * DRIFT, turn) * w + crust_at(p, v - speed * DRIFT, turn + 0.5) * (1.0 - w);
	n = 0.5 + n / length(vec2(w, 1.0 - w));   // as strong as one alone
	float plates = n.x;
	float fine = n.y;
	float shape = plates * 0.7 + fine * 0.3;   // ~0.5 on average
	float cv = shape + v_mid.y * 0.08 + (1.0 - centre) * 0.4 + crust_base;
	float crust = smoothstep(0.54, 0.6, cv);
	float heat = 1.0 - crust;
	// Glowing seams along the plate edges even where crust has formed.
	float seam = 1.0 - smoothstep(0.0, 0.025, abs(cv - 0.62));
	vec3 molten = mix(warm, hot, smoothstep(0.3, 0.8, fine) * (1.0 - 0.5 * v_mid.y));
	float flicker = 0.88 + 0.12 * sin(TIME * 1.7 + UV.y * 0.21 + fine * 6.0);
	ALBEDO = mix(molten * 0.25, vec3(0.045, 0.038, 0.034), crust);
	ROUGHNESS = mix(0.35, 0.92, crust);
	SPECULAR = 0.3;
	EMISSION = molten * glow * flicker * (heat + seam * 0.5 * crust);
}
