// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type canvas_item;

// Screen-space sprint speed-rush (peripheral radial motion softness + subtle
// anaerobic focus rim).
// Uses explicit LOD 0 sampling to guarantee zero mipmap-derivative seams.
// Rendered on a layer behind the HUD; disabled on Low quality or when idle.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float speed_rush : hint_range(0.0, 1.0) = 0.0;
uniform float effort_rush : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 centered = uv - vec2(0.5, 0.50);
	float dist = length(centered * vec2(1.12, 1.0));

	// 1. Smooth peripheral radial speed-rush blur (zero blur in center, zero branch seam).
	float edge_k = smoothstep(0.48, 0.95, dist);
	vec3 col = textureLod(screen_tex, uv, 0.0).rgb;
	float rush = max(speed_rush, effort_rush * 0.78);
	if (rush > 0.005) {
		vec2 dir = normalize(centered + vec2(1e-5)) * (edge_k * rush * 0.0055);
		vec3 acc = col * 0.34;
		acc += textureLod(screen_tex, clamp(uv - dir * 0.35, vec2(0.001), vec2(0.999)), 0.0).rgb * 0.26;
		acc += textureLod(screen_tex, clamp(uv - dir * 0.75, vec2(0.001), vec2(0.999)), 0.0).rgb * 0.22;
		acc += textureLod(screen_tex, clamp(uv - dir * 1.25, vec2(0.001), vec2(0.999)), 0.0).rgb * 0.18;
		col = mix(col, acc, smoothstep(0.0, 0.30, edge_k));

		// Subtle radial air-slipstream sheen along the outer peripheral frame.
		float ang = atan(centered.y, centered.x);
		float rays = pow(0.5 + 0.5 * sin(ang * 36.0 + sin(ang * 13.0) * 1.5), 8.0);
		float pulse = 0.65 + 0.35 * sin(TIME * 14.0 + ang * 7.0);
		float outer_k = smoothstep(0.58, 0.96, dist);
		vec3 streak_tint = mix(vec3(0.84, 0.93, 1.0), vec3(1.0, 0.84, 0.48), effort_rush);
		col += streak_tint * rays * pulse * outer_k * rush * 0.045;
	}

	// 2. Subtle warm anaerobic focus rim during high-effort sprints (>130% FTP).
	if (effort_rush > 0.005) {
		float vig = smoothstep(0.56, 0.98, dist) * effort_rush;
		float beat = 0.88 + 0.12 * sin(TIME * 7.5);
		col = mix(col, col * vec3(1.02, 0.96, 0.91) + vec3(0.024, 0.008, 0.002), vig * 0.16 * beat);
	}

	COLOR = vec4(col, 1.0);
}
