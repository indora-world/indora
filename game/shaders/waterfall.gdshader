// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_never, shadows_disabled, diffuse_burley;

// Waterfall ribbon from a floating island: streaks scroll down, the fall
// frays and fades into spray long before it reaches the ground.
// UV.x across (0..1), UV.y down the fall (0 at the lip .. 1 at the end).

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float speed = 0.35;
uniform float length_m = 150.0;
uniform float fade_from = 0.3;   // where along the fall it starts to fray (1 = reaches the bottom)

void fragment() {
	float x = UV.x;
	float y = UV.y;
	vec2 suv = vec2(x * 2.0, y * length_m * 0.02 - TIME * speed);
	float streak = texture(noise_tex, suv * vec2(1.0, 0.25)).r;
	float fine = texture(noise_tex, suv * vec2(4.0, 1.0) + 0.3).r;
	float body = smoothstep(0.25, 0.7, streak * 0.7 + fine * 0.5);
	float edge = smoothstep(0.0, 0.18, x) * smoothstep(1.0, 0.82, x);
	float fade = 1.0 - smoothstep(fade_from, 1.0, y);
	float a = (0.35 + 0.65 * body) * edge * fade;
	a *= mix(1.0, 0.55, smoothstep(fade_from * 0.66, fade_from * 2.6, y));   // thinner as it becomes spray
	ALBEDO = mix(vec3(0.75, 0.9, 0.95), vec3(1.0), body);
	EMISSION = vec3(0.25, 0.55, 0.55) * body * 0.25;
	ROUGHNESS = 0.2;
	ALPHA = clamp(a, 0.0, 0.92);
}
