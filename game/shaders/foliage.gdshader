// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode cull_disabled, specular_disabled;

#include "res://shaders/horizon.gdshaderinc"

// Tree canopy / grass. Instance colour (MultiMesh) tints, wind sways the top.
uniform vec3 base_col : source_color = vec3(0.20, 0.33, 0.12);
uniform vec3 tip_col : source_color = vec3(0.42, 0.52, 0.20);
uniform float height = 1.0;          // mesh height used for the gradient and sway
uniform float sway = 0.08;
uniform float wind_speed = 1.3;
uniform float backlight = 0.12;   // solid far-LOD crowns: light only leaks through the rim
uniform bool is_grass = false;
// Light scattered through the outer leaves into the shaded inside of a crown
// (leaves pass on and reflect much of the sun): the share of direct sun that
// still reaches leaves the shadow map says are shaded. 0 for grass.
uniform float canopy_scatter = 0.25;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

varying float v_h;
varying vec3 v_tint;
varying float v_flower;
varying float v_sun;
#ifdef GFX_LEAN
varying float v_sky;
#endif

void vertex() {
	v_h = clamp(VERTEX.y / height, 0.0, 1.0);
	v_tint = COLOR.rgb;
	v_flower = 1.0 - COLOR.a;
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float gust = texture(noise_tex, wp.xz * 0.01 + TIME * 0.03).r;
	float w = sin(TIME * wind_speed + wp.x * 0.15 + wp.z * 0.1) * (0.4 + gust);
	VERTEX.x += w * sway * v_h * v_h * height;
	VERTEX.z += w * sway * 0.6 * v_h * v_h * height;
#ifdef GFX_LEAN
	v_sun = hz_sun(wp, 0.03) * cloud_shadow(wp, TIME);
	v_sky = hz_sky_vis(wp);
#endif
	if (is_grass) {
		NORMAL = (inverse(MODEL_MATRIX) * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
	}
}

void fragment() {
	vec3 c = mix(base_col, tip_col, v_h) * v_tint;
	if (is_grass && v_flower > 0.5 && v_h > 0.8) {
		c = v_tint;
	}
	float n = texture(noise_tex, UV * 3.0).r;
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	if (!is_grass) {
		// Leaf clumps (~1 m) in world space, so solid crowns don't read as smooth blobs.
		float clump = texture(noise_tex, wp.xz * 0.11 + wp.y * 0.07).r * 0.6 + texture(noise_tex, wp.zy * 0.23 + 0.5).r * 0.4;
		n = mix(n, smoothstep(0.3, 0.7, clump), 0.8);
	}
	ALBEDO = c * (0.75 + 0.5 * n);
	ROUGHNESS = 0.9;
	SPECULAR = 0.25;
#ifdef GFX_LEAN
	AO = mix(0.55, 1.0, v_h) * mix(0.35, 1.0, v_sky);
#else
	v_sun = hz_sun(wp, 0.03) * cloud_shadow(wp, TIME);
	AO = mix(0.55, 1.0, v_h) * mix(0.35, 1.0, hz_sky_vis(wp));
#endif
	AO_LIGHT_AFFECT = 0.0;
}

void light() {
	float sm = ATTENUATION;
	float far_vis = LIGHT_IS_DIRECTIONAL ? v_sun : 1.0;
	float ndl = dot(NORMAL, LIGHT);
	float wrap = clamp((ndl + 0.35) / 1.35, 0.0, 1.0);
	float through = pow(clamp(dot(-VIEW, LIGHT), 0.0, 1.0), 8.0) * (1.0 - abs(ndl)) + clamp(-ndl, 0.0, 1.0) * 0.2;
	float inner = LIGHT_IS_DIRECTIONAL && !is_grass ? canopy_scatter * (1.0 - sm) * (0.45 + 0.55 * wrap) : 0.0;
	DIFFUSE_LIGHT += ((wrap + through * backlight) * sm + inner) * far_vis * LIGHT_COLOR / PI;
}
