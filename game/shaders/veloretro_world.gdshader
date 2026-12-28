// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type canvas_item;

// véloretro pass 1 (behind HUD): converts the 3D world into a late-90s 240p
// console/arcade framebuffer with crisp unfiltered edges, punchy 90s colour,
// subtle composite chroma warmth, and 4x4 Bayer ordered 15-bit dithering.
// Uses explicit LOD 0 sampling so there are zero mipmap-derivative seams.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float amount : hint_range(0.0, 1.0) = 1.0;

float bayer4(ivec2 p) {
	int idx = (p.y & 3) * 4 + (p.x & 3);
	const float m[16] = float[16](
		 0.0,  8.0,  2.0, 10.0,
		12.0,  4.0, 14.0,  6.0,
		 3.0, 11.0,  1.0,  9.0,
		15.0,  7.0, 13.0,  5.0
	);
	return (m[idx] + 0.5) / 16.0 - 0.5;
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec3 orig = textureLod(screen_tex, uv, 0.0).rgb;
	vec3 out_col = orig;
	if (amount > 0.001) {
		// Snap 3D view to a classic 240p virtual pixel grid matching window aspect.
		vec2 vp_size = 1.0 / max(SCREEN_PIXEL_SIZE, vec2(1e-5));
		float aspect = vp_size.x / max(vp_size.y, 1.0);
		vec2 res = vec2(max(round(240.0 * aspect), 160.0), 240.0);
		vec2 cell = floor(uv * res);
		vec2 q_uv = clamp((cell + 0.5) / res, vec2(0.001), vec2(0.999));

		vec2 dx = vec2(1.0 / res.x, 0.0);
		vec2 dy = vec2(0.0, 1.0 / res.y);
		vec3 c = textureLod(screen_tex, q_uv, 0.0).rgb;
		vec3 c_l = textureLod(screen_tex, clamp(q_uv - dx, vec2(0.001), vec2(0.999)), 0.0).rgb;
		vec3 c_r = textureLod(screen_tex, clamp(q_uv + dx, vec2(0.001), vec2(0.999)), 0.0).rgb;
		vec3 c_u = textureLod(screen_tex, clamp(q_uv - dy, vec2(0.001), vec2(0.999)), 0.0).rgb;
		vec3 c_d = textureLod(screen_tex, clamp(q_uv + dy, vec2(0.001), vec2(0.999)), 0.0).rgb;

		// Crisp late-90s unfiltered edge punch + gentle S-Video horizontal chroma bleed.
		vec3 blur = (c_l + c_r + c_u + c_d) * 0.25;
		c = clamp(c + (c - blur) * 0.30, 0.0, 1.0);
		c.r = mix(c.r, c_r.r, 0.12);
		c.b = mix(c.b, c_l.b, 0.12);

		// Classic late-90s arcade saturation and contrast with warm phosphor shadow lift.
		float luma = dot(c, vec3(0.299, 0.587, 0.114));
		c = mix(vec3(luma), c, 1.18);
		c = clamp((c - 0.5) * 1.08 + 0.5, 0.0, 1.0);
		c = clamp(c * vec3(1.01, 1.00, 1.03) + vec3(0.010, 0.011, 0.015), 0.0, 1.0);

		// 4x4 Bayer ordered dithering into 15-bit RGB555 colour (32 steps per channel).
		const float LEVELS = 31.0;
		float dither = bayer4(ivec2(cell));
		c = floor(clamp(c + dither * (0.90 / LEVELS), 0.0, 1.0) * LEVELS + 0.5) / LEVELS;
		out_col = mix(orig, c, amount);
	}
	COLOR = vec4(out_col, 1.0);
}
