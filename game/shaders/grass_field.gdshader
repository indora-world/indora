// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode cull_disabled, specular_disabled;

#include "res://shaders/horizon.gdshaderinc"
#include "res://shaders/landuse.gdshaderinc"

// Camera-following grass / flower field. Every MultiMesh instance sits on a fixed
// grid that the node snaps along with the camera; the vertex shader jitters it by
// a hash of its world cell (stable while riding), drops it on the terrain height
// map and decides from the same rules as the terrain shader whether grass grows
// there (no rock, sand, snow, road or buildings). Shading as foliage_card.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D height_tex : filter_linear, repeat_disable;   // R32F, world-aligned
uniform sampler2D mask_tex : filter_linear, repeat_disable;     // 1 = grass may grow
global uniform sampler2D gt_trail : filter_linear, repeat_disable;   // distance to a trail, 4 m = 1
uniform float world_size = 4096.0;
uniform float height_res = 2049.0;

uniform vec3 tint : source_color = vec3(1.0);
uniform float alpha_cut = 0.4;
uniform float translucency = 0.55;   // blades glow against a low sun
uniform float normal_strength = 0.5;
uniform float sway = 0.08;
uniform float spread = 1.0;   // wider tufts close the gaps without more of them

uniform float spacing = 0.5;
uniform float density = 1.0;
uniform vec2 scale_range = vec2(0.7, 1.3);
uniform vec2 fade_out = vec2(18.0, 26.0);   // shrink to nothing between these distances
uniform vec2 fade_in = vec2(0.0, 0.0);      // and grow in between these (outer rings)
uniform float patch_freq = 0.0;             // > 0: only in noise patches (flowers)
uniform vec2 patch_band = vec2(0.6, 0.75);
uniform vec2 patch_offset = vec2(0.0);
uniform bool is_flower = false;
// Enchanted realm: each flower layer carpets its own kind of meadow parcel.
uniform float fantasy = 0.0;
uniform int bloom_kind = -1;
// Fire and ice: golden grass, none on lava, clay or scree; the purple layer becomes
// lupine meadows (as terrain.gdshader).
uniform float volcano = 0.0;
global uniform sampler2D gt_ground;

varying vec3 v_tint;
varying float v_sun;
#ifdef GFX_LEAN
varying float v_sky;
#endif

vec3 hash3(vec2 p) {
	return lu_hash3(p);
}

float grass_cover(vec2 p, float h, vec3 n) {
	float n_big = textureLod(noise_tex, p * 0.0015, 0.0).r;
	float n_mid = textureLod(noise_tex, p * 0.012, 0.0).r;
	float n_fine = textureLod(noise_tex, p * 0.11, 0.0).r;
	float slope = 1.0 - n.y;
	float w_rock = smoothstep(0.12, 0.2, slope + (n_mid - 0.5) * 0.1);
	w_rock = max(w_rock, smoothstep(320.0, 410.0, h + n_big * 70.0));
	float w_sand = 1.0 - smoothstep(0.6, 2.6, h + (n_fine - 0.5) * 1.2);
	float w_floor = clamp(smoothstep(0.58, 0.78, n_mid) * 0.85 + smoothstep(170.0, 320.0, h + n_mid * 60.0) * 0.55, 0.0, 1.0);
	w_floor *= 1.0 - 0.85 * lu_weight(h, slope);   // as terrain.gdshader
	float cover = (1.0 - w_rock) * (1.0 - w_sand) * (1.0 - 0.8 * w_floor);
	if (volcano > 0.0) {
		vec4 gm = textureLod(gt_ground, p * hz_map.xy + hz_map.zw, 0.0);
		w_sand = 1.0 - smoothstep(1.4, 4.8, h + (n_fine - 0.5) * 1.6);
		w_rock = max(w_rock, gm.a * smoothstep(0.05, 0.14, slope + (n_mid - 0.5) * 0.08));
		cover = (1.0 - w_rock) * (1.0 - w_sand) * (1.0 - smoothstep(0.12, 0.4, gm.g))
			* (1.0 - smoothstep(0.3, 0.65, gm.b)) * (1.0 - 0.8 * smoothstep(0.25, 0.6, gm.r));
	}
	return cover;
}

// Fire and ice: wild lupine patches on the low flat land (as terrain.gdshader).
float lupine_at(vec2 p, float h, float slope) {
	vec4 gm = textureLod(gt_ground, p * hz_map.xy + hz_map.zw, 0.0);
	return smoothstep(0.6, 0.7, textureLod(noise_tex, p * 0.0045 + vec2(0.31, 0.67), 0.0).r)
		* (1.0 - smoothstep(0.06, 0.12, slope)) * smoothstep(4.0, 8.0, h) * (1.0 - smoothstep(110.0, 160.0, h))
		* (1.0 - gm.r) * (1.0 - gm.g) * (1.0 - gm.b);
}

void vertex() {
	vec3 base = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec2 cell = floor(base.xz / spacing + 0.5);
	vec3 hs = hash3(cell);
	vec2 p = base.xz + (hs.xy - 0.5) * spacing;
	float d = distance(p, CAMERA_POSITION_WORLD.xz);
	float fade = 1.0 - smoothstep(fade_out.x, fade_out.y, d);
	if (fade_in.y > 0.0) {
		fade *= smoothstep(fade_in.x, fade_in.y, d);
	}
	vec2 uv = (p + world_size * 0.5) / world_size;
	float h = textureLod(height_tex, uv, 0.0).r;
	float du = 1.0 / (height_res - 1.0);
	float cell_m = world_size * du;
	float hx = textureLod(height_tex, uv + vec2(du, 0.0), 0.0).r - textureLod(height_tex, uv - vec2(du, 0.0), 0.0).r;
	float hz = textureLod(height_tex, uv + vec2(0.0, du), 0.0).r - textureLod(height_tex, uv - vec2(0.0, du), 0.0).r;
	vec3 n = normalize(vec3(-hx, 2.0 * cell_m, -hz));
	float cover = grass_cover(p, h, n) * textureLod(mask_tex, uv, 0.0).r;
	// Beside a trail: none on the line, short and sparse where it gets stepped on.
	float td = textureLod(gt_trail, uv, 0.0).r * 4.0 + (textureLod(noise_tex, p * 0.21, 0.0).r - 0.5) * 0.7;
	cover *= smoothstep(0.62, 1.25, td);
	float wood = 0.0;   // little light in the wood: fewer and shorter blades
#ifndef GFX_LEAN
	wood = floor_detail * textureLod(gt_canopy, uv, 0.0).r;
	cover *= 1.0 - 0.5 * wood;
#endif
	float trod = mix(0.45, 1.0, smoothstep(0.7, 2.2, td));
	float lup = 0.0;
	if (volcano > 0.0 && bloom_kind == 3) {
		lup = lupine_at(p, h, 1.0 - n.y);   // lupines: their own patches, not the flower noise
	} else if (patch_freq > 0.0) {
		float pn = textureLod(noise_tex, p * patch_freq + patch_offset, 0.0).r;
		cover *= smoothstep(patch_band.x, patch_band.y, pn);
	}
	// Land use: mown fields are short with few flowers, tall meadows lush and colourful.
	float lu_scale = 1.0;
	float lu_dens = 1.0;
	vec3 lu_tint = vec3(1.0);
	float luw = lu_weight(h, 1.0 - n.y);
	if (luw > 0.01) {
		vec3 lu = lu_parcel(p);
		int kind = lu_kind(lu.x);
		float edge = smoothstep(0.5, 2.0, lu.y);
		if (kind == 0) { lu_scale = 0.55; lu_dens = is_flower ? 0.1 : 1.0; lu_tint = vec3(1.08, 1.12, 0.9); }
		else if (kind == 2) { lu_scale = 0.75; lu_dens = is_flower ? 0.4 : 1.0; lu_tint = vec3(1.1, 1.05, 0.84); }
		else if (kind == 3) { lu_scale = 1.25; lu_dens = is_flower ? 2.2 : 1.0; }
		if (volcano > 0.0 && bloom_kind == 3) {
			lu_dens = kind == 3 ? 6.0 : 0.0;   // lupine fields
			lu_scale = 1.4;
		}
		if (fantasy > 0.0) {
			// No mowing in the realm: knee-high meadows, each parcel one carpet of colour.
			lu_scale = kind == 0 ? 0.9 : 1.15;
			lu_tint = kind == 0 ? vec3(0.95, 1.08, 0.92) : vec3(1.0);
			lu_dens = is_flower ? (kind == bloom_kind ? 5.0 : 0.15) : (kind == 0 ? 1.0 : 0.75);
		}
		// Uncut seams along field edges.
		lu_scale = mix(1.15, lu_scale, edge);
		lu_scale = mix(1.0, lu_scale, luw);
		lu_dens = mix(1.0, lu_dens, luw);
		lu_tint = mix(vec3(1.0), lu_tint, luw);
	}
	if (volcano > 0.0 && bloom_kind == 3) {
		lu_dens = max(lu_dens * luw, lup * 6.0);
		lu_scale = mix(1.0, 1.25, max(lup, luw));
	}
	float keep = (min(cover * density * lu_dens, 1.0) > hs.z && cover > 0.01) ? 1.0 : 0.0;
	float s = mix(scale_range.x, scale_range.y, fract(hs.x * 7.31 + hs.y * 3.7)) * fade * keep * (0.55 + 0.45 * cover) * lu_scale * trod * (1.0 - 0.3 * wood);

	// Wind (tips only; cards have v = 0 at the top).
	float gust = textureLod(noise_tex, p * 0.004 + TIME * 0.02, 0.0).r;
	float phase = p.x * 0.13 + p.y * 0.11;
	float bend = (sin(TIME * 0.9 + phase) * 0.6 + sin(TIME * 1.7 + phase * 1.3) * 0.25) * (0.5 + gust);
	float tip = UV.y < 0.5 ? 1.0 : 0.0;
	float a = hs.y * TAU + hs.z * 3.0;
	vec3 v = VERTEX;
	v.xz = vec2(cos(a) * v.x - sin(a) * v.z, sin(a) * v.x + cos(a) * v.z);
	v *= s;
	v.xz *= spread;
	v.x += bend * sway * tip * s;
	v.z += bend * sway * 0.6 * tip * s;
	v.y += clamp(dot(v.xz, vec2(hx, hz)) / (2.0 * cell_m), -0.6, 0.6);   // its foot follows the slope
	// Instances and node only translate, so model space offsets are world offsets.
	VERTEX = v + vec3(p.x - base.x, h - base.y - 0.04, p.y - base.z);
	NORMAL = vec3(0.0, 1.0, 0.0);
#ifdef GFX_LEAN
	vec3 cp = vec3(p.x, h + 0.5, p.y);
	v_sun = hz_sun(cp, 0.03) * cloud_shadow(cp, TIME);
	v_sky = hz_sky_vis(cp);
#endif

	float dry = smoothstep(0.35, 0.75, textureLod(noise_tex, p * 0.0015, 0.0).r);
	v_tint = lu_tint * (is_flower ? vec3(1.0) : tint) * mix(vec3(0.88, 1.0, 0.9), vec3(1.02, 1.0, 0.8), dry) * (0.9 + 0.3 * hs.z);
	if (fantasy < 0.5 && !is_flower) {
		v_tint *= mix(vec3(1.0), meadow_tone(textureLod(noise_tex, p * 0.0015, 0.0).r, textureLod(noise_tex, p * 0.012, 0.0).r,
				textureLod(noise_tex, p * 0.05, 0.0).r), 1.0 - 0.5 * volcano);
	}
	if (volcano > 0.0 && !is_flower) {
		v_tint *= mix(vec3(0.95, 0.96, 0.86), vec3(1.12, 0.98, 0.74), dry);   // golden grass in the low sun
	}
}

void fragment() {
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	vec4 a = texture(albedo_tex, UV);
	ALBEDO = (fantasy < 0.5 && !is_flower ? meadow_natural(a.rgb) : a.rgb) * v_tint;
	if (is_flower) {   // the tint colours the petals, not the green around them
		ALBEDO *= mix(vec3(1.0), tint, smoothstep(0.5, 0.8, a.b / max(a.g, 0.01)));
	}
	// The foot frays out into the ground instead of ending in a straight cut.
	float foot = 1.0 - UV.y;
	float jag = 0.5 + 0.5 * sin(UV.x * 61.0) * sin(UV.x * 23.0 + 1.7);
	ALPHA = a.a * smoothstep(jag * 0.2, jag * 0.2 + 0.07, foot);
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
#ifndef GFX_LEAN
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
#endif
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
#ifndef GFX_LEAN
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_sun = hz_sun(wp, 0.03) * cloud_shadow(wp, TIME);
	float v_sky = hz_sky_vis(wp);
#endif
	// Darker near the ground: cheap self-occlusion inside the sward.
	float depth = smoothstep(0.0, 0.75, foot);
	ALBEDO *= mix(0.62, 1.08, depth);   // as dark at the foot as the ground it stands on
	ALBEDO *= 1.0 - 0.16 * wetness;
	AO = mix(0.45, 1.0, v_sky) * mix(0.6, 1.0, depth);
	AO_LIGHT_AFFECT = 0.2;
#ifndef GFX_LEAN
	vec4 shade = under_trees(wp);
	ALBEDO *= shade.rgb;
	AO *= shade.a;
#endif
}

void light() {
	float vis = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= v_sun;
	}
	float ndl = dot(NORMAL, LIGHT);
	float wrap = clamp((ndl + 0.35) / 1.35, 0.0, 1.0);
	// Light through the blades: a wide lobe towards the sun, tinted by the leaf
	// itself (transmitted light is more saturated than reflected).
	float through = pow(clamp(dot(-VIEW, LIGHT), 0.0, 1.0), 2.5) + clamp(-ndl, 0.0, 1.0) * 0.35;
	vec3 trans_col = mix(vec3(1.0), clamp(ALBEDO * 2.6, vec3(0.0), vec3(1.6)), 0.6);
	DIFFUSE_LIGHT += (wrap + through * translucency * trans_col) * vis * LIGHT_COLOR / PI;
}
