// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley;

// Coursed stonework laid out in world space (the bridges over the rivers): no
// UVs needed, the blocks follow each face.

#include "res://shaders/horizon.gdshaderinc"

uniform vec3 stone_col : source_color = vec3(0.46, 0.42, 0.36);
uniform vec3 mortar_col : source_color = vec3(0.3, 0.28, 0.25);
uniform vec2 block = vec2(0.52, 0.24);     // metres long and high
uniform sampler2D grain : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

varying vec3 v_pos;
varying vec3 v_nrm;
varying float v_sun;

void vertex() {
	v_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_nrm = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	vec3 n = normalize(v_nrm);
	bool top = abs(n.y) > 0.7;
	vec3 along = top ? vec3(1.0, 0.0, 0.0) : normalize(vec3(-n.z, 0.0, n.x));
	vec3 up = top ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
	vec2 uv = vec2(dot(v_pos, along), dot(v_pos, up));
	vec2 size = top ? vec2(block.x * 1.3, block.x * 0.8) : block;
	float row = floor(uv.y / size.y);
	float x = uv.x / size.x + hash(vec2(row, 3.0));
	vec2 id = vec2(floor(x), row);
	vec2 f = vec2(fract(x), fract(uv.y / size.y));
	vec3 rock = texture(grain, uv * 0.85 + hash(id) * 7.0).rgb;
	float lum = dot(rock, vec3(0.3, 0.55, 0.15)) / 0.17;     // 1 = the texture's mean
	// Metres to the nearest joint, ragged like dressed stone.
	vec2 edge = min(f, 1.0 - f) * size;
	float e = min(edge.x, edge.y) + (lum - 1.0) * 0.006;
	float face = smoothstep(0.006, 0.018, e);
	float tone = hash(id + 0.5);
	vec3 stone = stone_col * (0.72 + 0.5 * tone) * mix(vec3(1.0), vec3(1.08, 1.0, 0.88), hash(id + 9.0)) * clamp(lum, 0.6, 1.45);
	ALBEDO = mix(mortar_col * clamp(lum, 0.7, 1.25), stone, face);
	// Damp and mossy low in the joints and here and there on top.
	float moss = smoothstep(0.13, 0.07, texture(grain, uv * 0.11).g) * (top ? 0.6 : 0.4);
	ALBEDO = mix(ALBEDO, vec3(0.11, 0.15, 0.04) * (0.5 + lum * 0.5), moss);
	// Each block stands a little proud: tilt the normal towards its edges.
	vec2 bevel = vec2(1.0 - smoothstep(0.0, 0.05, edge.x), 1.0 - smoothstep(0.0, 0.05, edge.y)) * sign(f - 0.5);
	vec3 bent = normalize(n + (along * bevel.x + up * bevel.y) * 0.55 + (rock - 0.17) * 0.35);
	NORMAL = normalize((VIEW_MATRIX * vec4(FRONT_FACING ? bent : -bent, 0.0)).xyz);
	ROUGHNESS = 0.92;
	v_sun = hz_sun(v_pos, 0.018) * cloud_shadow(v_pos, TIME);
	AO = mix(0.5, 1.0, hz_sky_vis(v_pos)) * mix(0.7, 1.0, face);
	AO_LIGHT_AFFECT = 0.3;
}

void light() {
	float vis = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= v_sun;
	}
	vec2 b = sun_brdf(NORMAL, LIGHT, VIEW, ROUGHNESS);
	DIFFUSE_LIGHT += b.x * vis * LIGHT_COLOR;
	SPECULAR_LIGHT += b.y * vis * LIGHT_COLOR * 0.4;
}
