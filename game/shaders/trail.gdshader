// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx, blend_mix, depth_draw_never;

#include "res://shaders/horizon.gdshaderinc"

// Mountain-bike singletrack on a strip that lies on the land and fades into it.
// UV = metres off the centre line, metres along. Two scanned grounds (trodden
// earth, loose stones; ambient occlusion in the colour, with height maps) meet by
// height, so stones stand out of the earth; tyre marks in the middle, litter and
// crumbs of earth along the edges. COLOR: r = in the woods, g = stony, b = fade at
// the trailheads.

uniform sampler2D dirt_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dirt_hgt : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_hgt : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D litter_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D litter_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

uniform vec3 dirt_tint : source_color = vec3(0.9, 0.82, 0.74);
uniform vec3 rock_tint : source_color = vec3(0.8, 0.78, 0.76);
uniform vec3 litter_tint : source_color = vec3(0.8, 0.74, 0.66);
uniform float damp = 1.0;          // how much of the trail stays wet in the hollows
uniform vec3 glow_col : source_color = vec3(0.35, 0.95, 0.85);
uniform float glow_amt = 0.0;      // enchanted realm: specks of light in the moss beside it

const float DIRT_M = 2.6;          // metres per repeat
const float ROCK_M = 2.3;
const float RELIEF = 0.045;         // metres between the lowest and the highest point of the scans

varying float v_sun;
varying vec3 w_pos;

float tn(vec2 p) {
	return texture(noise_tex, p).r;
}

#ifdef GFX_LEAN
varying float v_sky;
#endif

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
#ifdef GFX_LEAN
	v_sun = hz_sun(w_pos, 0.018) * cloud_shadow(w_pos, TIME);
	v_sky = hz_sky_vis(w_pos);
#endif
}

void fragment() {
	float xm = UV.x;
	float s = UV.y;
	float dist = length(VERTEX);
	float near = 1.0 - smoothstep(12.0, 55.0, dist);

	// Relief of the ground seen from the saddle: march the view ray into the height maps.
	vec3 vts = normalize(vec3(dot(VIEW, TANGENT), dot(VIEW, BINORMAL), dot(VIEW, NORMAL)));
	vec2 uv_m = vec2(xm, s);
	float stony = COLOR.g;
	float mixn = tn(uv_m * vec2(0.11, 0.05) + 0.2);
	float rocky = smoothstep(0.62, 0.3, mixn + 0.35 - stony * 0.75);
#ifdef GFX_LEAN
	if (false) {
#else
	if (dist < 16.0) {
#endif
		// UV.x grows to the right and UV.y along the trail; TANGENT / BINORMAL follow them.
		vec2 stepv = vts.xy / max(vts.z, 0.25) * RELIEF / 10.0;
		float depth = 0.0;
		float fadep = 1.0 - smoothstep(9.0, 16.0, dist);
		vec2 q = uv_m;
		float prev = 0.0;
		for (int i = 0; i < 10; i++) {
			float hm = mix(textureLod(dirt_hgt, q / DIRT_M, 1.0).r, textureLod(rock_hgt, q / ROCK_M, 1.0).r, rocky);
			float below = (1.0 - hm) * fadep;
			if (depth >= below) {
				break;
			}
			prev = below - depth;
			depth += 0.1;
			q -= vec2(stepv.x, stepv.y) * fadep;
		}
		uv_m = q;
	}

	// The line people ride wanders a little within the strip and changes its width.
	float wander = (tn(vec2(0.17, s * 0.011)) - 0.5) * 0.36 + (tn(vec2(0.63, s * 0.043)) - 0.5) * 0.14;
	float tx = uv_m.x - wander;
	float atx = abs(tx);
	float wide = 0.4 + (tn(vec2(0.37, s * 0.008)) - 0.5) * 0.45;

	// The edge: earth and litter thin out between the plants, the low spots first.
	float ragged = (tn(vec2(0.4 + sign(xm) * 0.2, s * 0.037)) - 0.5) * 0.55 + (tn(vec2(xm, s) * vec2(0.31, 0.27)) - 0.5) * 0.9;
	float reach = wide + mix(0.16, 0.6, COLOR.r) + stony * 0.12 + ragged * 0.5;
#ifdef GFX_LEAN
	if (atx > reach + 0.48 || COLOR.b < 0.01) {
		discard;   // nothing to see here: the strip is twice as wide as most of the trail
	}
#endif

	vec2 du = uv_m / DIRT_M;
	vec2 ru = uv_m / ROCK_M;
#ifdef GFX_LEAN
	vec3 dirt = texture(dirt_col, du).rgb * dirt_tint;
#else
	vec3 dirt = mix(texture(dirt_col, du).rgb, texture(dirt_col, du * 0.37 + 0.3).rgb, 0.35) * dirt_tint;
#endif
	vec3 rock = texture(rock_col, ru).rgb * rock_tint;
	float hd = texture(dirt_hgt, du).r;
	float hr = texture(rock_hgt, ru).r;
	vec3 nd = texture(dirt_nrm, du).rgb;
	vec3 nr = texture(rock_nrm, ru).rgb;

	// Stones gather beside the line and where the ground is stony.
	float stones = clamp(rocky + smoothstep(0.25, 0.8, atx) * 0.35 * (0.4 + stony), 0.0, 1.0);
	float blend = smoothstep(-0.12, 0.12, (hr + stones * 1.25) - (hd * 0.6 + 0.85));
	vec3 c = mix(dirt, rock, blend);
	vec3 nm = mix(nd, nr, blend);
	float h = mix(hd, hr, blend);
	float rough = mix(0.93, 0.82, blend);

	// Trodden and rolled smooth in the middle, loose and lighter beside it.
	float rut = exp(-pow(atx / 0.3, 2.0));
	c *= mix(1.12, 0.84, rut);
	nm = mix(nm, vec3(0.5, 0.5, 1.0), rut * 0.35 * (1.0 - blend));
	c *= 0.82 + 0.36 * tn(uv_m * vec2(0.05, 0.016) + 0.6);

	// Damp hollows: dark, a little shiny, water in the deepest pores.
	float wet = smoothstep(0.6, 0.78, tn(vec2(0.81, s * 0.0062)) * 0.75 + tn(uv_m * vec2(0.09, 0.03)) * 0.35) * damp * (1.0 - 0.7 * stony) * (1.0 - smoothstep(0.5, 1.1, atx));
	float pool = wet * smoothstep(0.5, 0.3, h + (1.0 - rut) * 0.25);
	c *= mix(1.0, 0.5, wet);
	rough = mix(rough, 0.5, wet);
	rough = mix(rough, 0.12, pool * 0.8);
	nm = mix(nm, vec3(0.5, 0.5, 1.0), pool * 0.85);

	// Tyre marks: two wandering lines of knob prints, clearest in damp earth.
	float prints = 0.0;
	if (dist < 22.0) {
		for (int i = 0; i < 2; i++) {
			float off = (tn(vec2(0.23 + float(i) * 0.41, s * 0.021)) - 0.5) * 0.4;
			float d = abs(tx - off) / 0.029;
			float knob = smoothstep(0.35, 0.6, abs(fract(s * 21.0 + floor((tx - off) * 52.0) * 0.5) - 0.5) * 2.0);
			prints = max(prints, (1.0 - smoothstep(0.75, 1.05, d)) * mix(0.35, 1.0, knob) * smoothstep(0.42, 0.6, tn(vec2(0.7 + float(i) * 0.3, s * 0.03))));
		}
		prints *= (1.0 - blend) * (1.0 - smoothstep(10.0, 22.0, dist)) * (0.45 + 0.55 * wet);
		c *= 1.0 - 0.22 * prints;
	}

	// Leaves and needles blown to the sides, in the woods almost up to the line.
	vec2 lu = vec2(xm, s) / 2.4;
	vec3 litter = texture(litter_col, lu).rgb * litter_tint;
	litter = mix(vec3(dot(litter, vec3(0.3, 0.59, 0.11))), litter, 0.6) * 0.88;   // last year's leaves: brown, not golden
	float ln = tn(uv_m * vec2(0.23, 0.19) + 0.1);
	float lit = smoothstep(wide * 0.75, wide + 0.45, atx + (ln - 0.5) * 0.7) * mix(0.25, 1.0, COLOR.r) * (1.0 - blend * 0.75);
	c = mix(c, litter, lit);
#ifdef GFX_LEAN
	nm = mix(nm, vec3(0.5, 0.5, 1.0), lit);
#else
	nm = mix(nm, texture(litter_nrm, lu).rgb, lit);
#endif
	rough = mix(rough, 0.95, lit);

	float a = 1.0 - smoothstep(reach - 0.16, reach + 0.3, atx - (h - 0.5) * 0.35);
	a *= 1.0 - smoothstep(2.1, 2.7, abs(xm));
	a *= smoothstep(0.0, 1.0, COLOR.b * 1.6 - 0.3 + (ln - 0.5) * 0.6);

	if (glow_amt > 0.01) {
		float band = smoothstep(reach - 0.55, reach - 0.15, atx) * (1.0 - smoothstep(reach, reach + 0.3, atx));
		float flecks = smoothstep(0.78, 0.88, tn(uv_m * 0.6 + 0.3)) * band;
		EMISSION = glow_col * flecks * glow_amt * (0.7 + 0.3 * sin(TIME * 1.4 + s * 0.25)) * (0.35 + 0.65 * near);
	}

	// As the land around it (terrain.gdshader).
	float n_big = texture(noise_tex, w_pos.xz * 0.0015).r;
	c *= 0.86 + 0.28 * n_big;
#ifdef GFX_LEAN
	float sky = v_sky;
#else
	float sky = hz_sky_vis(w_pos);
#endif
	c *= mix(0.78, 1.0, sky);
	vec4 shade = under_trees(w_pos);
	c *= shade.rgb;
	AO = mix(0.35, 1.0, sky * sky) * shade.a;
	AO_LIGHT_AFFECT = 0.0;

	c = wet_albedo(c, 0.85);
	rough = wet_rough(rough, 0.85, 0.35);
	ALBEDO = c;
	ALPHA = a;
	ROUGHNESS = mix(rough, max(rough, 0.85), smoothstep(15.0, 80.0, dist));
	SPECULAR = mix(0.3, 0.5, wet);
	NORMAL_MAP = nm;
	NORMAL_MAP_DEPTH = mix(1.15, 0.5, smoothstep(20.0, 120.0, dist));

#ifndef GFX_LEAN
	v_sun = hz_sun(w_pos, 0.018) * cloud_shadow(w_pos, TIME);
#endif
}

void light() {
	float vis = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= v_sun;
	}
	vec2 b = sun_brdf(NORMAL, LIGHT, VIEW, ROUGHNESS);
	DIFFUSE_LIGHT += b.x * vis * LIGHT_COLOR;
	SPECULAR_LIGHT += b.y * vis * LIGHT_COLOR;
}
