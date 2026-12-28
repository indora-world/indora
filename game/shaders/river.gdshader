// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_always, diffuse_burley;

// The whitewater river (WaterWorld): a ribbon along the course. UV.x across
// (-1 .. 1), UV.y metres down from the source; COLOR.r = how wild, COLOR.g =
// fade out into the lake, COLOR.b = foam below a boulder.

uniform vec3 shallow_col : source_color = vec3(0.10, 0.42, 0.40);
uniform vec3 deep_col : source_color = vec3(0.01, 0.12, 0.16);
uniform vec3 foam_col : source_color = vec3(0.93, 0.96, 0.96);
uniform float magic = 0.0;
uniform float day = 1.0;       // foam catches the daylight from all sides
uniform sampler2D normal_a : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_b : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D foam_tex : filter_linear_mipmap_anisotropic, repeat_enable;

void vertex() {
	float wild = COLOR.r;
	float wave = sin(UV.y * 1.9 - TIME * 4.2 + UV.x * 2.0) * 0.6 + sin(UV.y * 0.83 - TIME * 2.6 - UV.x * 3.5) * 0.4;
	// Standing waves stay where they are and only shiver: humps over the stones.
	float stand = sin(UV.y * 1.25 + abs(UV.x) * 3.2) * (0.8 + 0.2 * sin(TIME * 6.0 + UV.y));
	VERTEX.y += (wave * 0.11 + stand * 0.13 * smoothstep(0.6, 1.0, wild)) * wild * (1.0 - abs(UV.x) * 0.7);
}

void fragment() {
	float wild = COLOR.r;
	float across = UV.x * 8.0;   // metres, near enough
	vec2 a = vec2(across * 0.09, (UV.y - TIME * 1.6) * 0.075);
	vec2 b = vec2(across * 0.23, (UV.y - TIME * 2.4) * 0.19);
	NORMAL_MAP = mix(texture(normal_a, a).rgb, texture(normal_b, b).rgb, 0.5);
	NORMAL_MAP_DEPTH = 0.2 + 0.55 * wild;
	// Where the foam gathers: long streaks in the current, more where it runs
	// wild and behind rocks.
	float n = texture(noise_tex, vec2(across * 0.09, (UV.y - TIME * 2.0) * 0.028)).r;
	float m = texture(noise_tex, vec2(across * 0.27 + 0.4, (UV.y - TIME * 2.7) * 0.05)).r;
	float froth = n * 0.6 + m * 0.6;
	float need = 0.82 - 0.25 * wild * wild - 0.3 * COLOR.b;
	float thick = smoothstep(need - 0.1, need + 0.2, froth);
	// Lapping at the stones along the banks, and boiling below the boulders.
	thick = max(thick, smoothstep(0.74, 0.9, abs(UV.x)) * smoothstep(0.5, 0.66, m) * 0.6);
	thick = max(thick, COLOR.b * smoothstep(0.3, 0.6, m));
	// Standing waves: broken white crests in V shaped trains where it drops.
	float crest = pow(max(sin(UV.y * 1.25 + abs(UV.x) * 3.2 + m * 2.5), 0.0), 4.0);
	thick = max(thick, crest * smoothstep(0.55, 0.95, wild) * smoothstep(0.36, 0.56, n) * (1.0 - abs(UV.x) * 0.6));
	// What it looks like: a lace of bubbles, torn at the edges, white at the heart.
	float cells = texture(foam_tex, vec2(across * 0.19 + m * 0.3, (UV.y - TIME * 2.1) * 0.11)).r;
	float fine = texture(foam_tex, vec2(across * 0.51 + 0.3, (UV.y - TIME * 1.8) * 0.34 + n * 0.5)).r;
	// The texture is bright on the cell walls and grey inside: stretch that out.
	float detail = smoothstep(0.55, 0.97, cells) * 0.6 + smoothstep(0.55, 0.97, fine) * 0.4;
	float foam = clamp((detail - (1.0 - thick)) * 1.7 + thick * thick * 0.4, 0.0, 1.0);
	vec3 white = mix(vec3(0.62, 0.74, 0.8), foam_col, smoothstep(0.2, 0.9, detail * 0.6 + thick * 0.4));
	vec3 body = mix(deep_col, shallow_col, clamp(smoothstep(0.2, 0.95, abs(UV.x)) * 0.7 + smoothstep(0.4, 0.65, n) * 0.5, 0.0, 1.0));
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	float refl = clamp(0.02 + fres * 0.55, 0.0, 0.36) * (1.0 - foam);
	ALBEDO = mix(mix(body, vec3(0.62, 0.76, 0.86), refl * 0.6), white, foam);
	// The light that comes back up through the water, so it stays green in shade.
	EMISSION = body * 0.09 * (1.0 - foam) + white * foam * (0.1 + 0.3 * detail) * day + vec3(0.3, 0.9, 0.8) * magic * (0.05 + 0.3 * foam);
	NORMAL_MAP_DEPTH *= 1.0 - foam * 0.35;
	ROUGHNESS = mix(0.16, 0.75, foam);
	SPECULAR = 0.3;
	float edge = 1.0 - smoothstep(0.84, 1.0, abs(UV.x));
	ALPHA = clamp(0.9 + foam * 0.1, 0.0, 1.0) * edge * COLOR.g;
}
