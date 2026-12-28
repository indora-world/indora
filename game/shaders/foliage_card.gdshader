// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode cull_disabled, specular_disabled;

#include "res://shaders/horizon.gdshaderinc"

// Alpha-tested foliage cards (trees and grass). Normals are baked "crown" normals
// (pointing out of the canopy) for soft, volumetric lighting; the card normal map
// adds leaf detail. Instance colour (MultiMesh) tints, wind sways by height.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 tint : source_color = vec3(1.0);
uniform float alpha_cut = 0.45;
uniform float translucency = 0.55;
// Light scattered through the outer leaves into the shaded inside of a crown
// (leaves pass on and reflect much of the sun): the share of direct sun that
// still reaches leaves the shadow map says are shaded. 0 for grass.
uniform float canopy_scatter = 0.3;
uniform float normal_strength = 0.5;
uniform float sway = 0.015;          // metres of sway per metre of height (trees)
uniform float flutter = 0.04;        // card-tip flutter (metres)
uniform float model_height = 15.0;
uniform bool grass = false;
// Atlas cards: how far along its bough a point is comes from UV2.x, not from UV.x.
uniform bool along_uv2 = false;
// Broadleaf crowns: a wider spread of greens from tree to tree, a few turning yellow.
uniform float leaf_variation = 0.0;
// Low plants: they stand in the shade below the crowns (the trees make it).
uniform bool under_canopy = false;
// Herbs: each plant shrinks away towards this distance from the camera (0: never).
uniform float far_fade = 0.0;
global uniform vec4 tree_shadow;   // xyz: camera, w: reach of the card shadows
uniform float mip_alpha_boost = 0.18;
uniform float specular_amount = 0.3;   // low for grass: up-facing normals glare against a low sun   // 0 for grass: thin blades would turn into solid cards

// Enchanted realm: recolour the leaf atlas (blossom pink, gold, silver, violet).
uniform float hue_shift = 0.0;     // turns of the colour wheel
uniform float sat_mul = 1.0;
uniform float val_mul = 1.0;
uniform float glow_amount = 0.0;   // faint self-light (magic trees at dusk)
// Gradient map: leaf brightness picks a colour between grad_lo and grad_hi
// (clean colours where a hue shift of dark green leaves turns muddy).
uniform float grad_on = 0.0;
uniform vec3 grad_lo : source_color = vec3(0.2);
uniform vec3 grad_hi : source_color = vec3(1.0);
uniform vec2 lum_range = vec2(0.06, 0.28);

varying vec3 v_tint;
varying float v_sun;
#ifdef GFX_LEAN
varying float v_sky;
#endif

vec3 rgb2hsv(vec3 c) {
	vec4 K = vec4(0.0, -1.0 / 3.0, 2.0 / 3.0, -1.0);
	vec4 p = mix(vec4(c.bg, K.wz), vec4(c.gb, K.xy), step(c.b, c.g));
	vec4 q = mix(vec4(p.xyw, c.r), vec4(c.r, p.yzx), step(p.x, c.r));
	float d = q.x - min(q.w, q.y);
	return vec3(abs(q.z + (q.w - q.y) / (6.0 * d + 1e-10)), d / (q.x + 1e-10), q.x);
}

vec3 hsv2rgb(vec3 c) {
	vec3 p = abs(fract(c.xxx + vec3(1.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0);
	return c.z * mix(vec3(1.0), clamp(p - 1.0, 0.0, 1.0), c.y);
}

void vertex() {
	v_tint = COLOR.rgb * tint;
	float along = along_uv2 ? UV2.x : UV.x;
	vec3 wp = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	if (!grass) {
		// Inside and underneath, a crown is darker than at its top and rim; and no two
		// trees have quite the same green.
		float up = clamp(VERTEX.y / model_height, 0.0, 1.0);
		v_tint *= mix(0.66, 1.1, smoothstep(0.1, 0.85, up)) * mix(0.72, 1.06, along);
		float kind = fract(sin(dot(floor(wp.xz), vec2(12.9898, 78.233))) * 43758.5453);
		v_tint *= mix(vec3(0.86, 0.94, 1.05), vec3(1.12, 1.0, 0.86), 0.5 + (kind - 0.5) * (1.0 + 0.3 * leaf_variation));
		if (leaf_variation > 0.0 && fract(kind * 37.31) < 0.03) {
			v_tint *= vec3(1.4, 1.12, 0.55);
		}
	}
	float t = TIME;
	float gust = texture(noise_tex, wp.xz * 0.004 + t * 0.02).r;
	float h = clamp(VERTEX.y / model_height, 0.0, 1.5);
	float phase = wp.x * 0.13 + wp.z * 0.11;
	float bend = (sin(t * 0.9 + phase) * 0.6 + sin(t * 1.7 + phase * 1.3) * 0.25) * (0.5 + gust);
	if (grass) {
		float tip = UV.y < 0.5 ? 1.0 : 0.0;   // cards: v = 0 at the top
		VERTEX.x += bend * sway * tip;
		VERTEX.z += bend * sway * 0.6 * tip;
		NORMAL = vec3(0.0, 1.0, 0.0);
	} else {
		VERTEX.xz += vec2(bend, bend * 0.6) * sway * h * h * model_height;
		float f = sin(t * 3.1 + VERTEX.x * 2.0 + VERTEX.z * 1.7 + phase) * flutter;
		VERTEX.y += f * along;
	}
	if (far_fade > 0.0) {
		VERTEX *= 1.0 - smoothstep(far_fade * 0.75, far_fade, distance(wp.xz, CAMERA_POSITION_WORLD.xz));
	}
	// A tree with a solid stand-in (TreeShadows: instance alpha below one) casts
	// with its cards only near the camera.
	if (IN_SHADOW_PASS && COLOR.a < 0.75 && distance(wp.xz, tree_shadow.xz) >= tree_shadow.w) {
		VERTEX = vec3(0.0);
	}
#ifdef GFX_LEAN
	// The same for the whole tree: the middle of its crown.
	vec3 cp = wp + vec3(0.0, model_height * 0.6, 0.0);
	v_sun = hz_sun(cp, 0.03) * cloud_shadow(cp, t);
	v_sky = hz_sky_vis(cp);
#endif
}

void fragment() {
	// Godot flips NORMAL on back faces of double-sided meshes; crown normals must not flip.
	if (!FRONT_FACING) {
		NORMAL = -NORMAL;
	}
	vec4 a = texture(albedo_tex, UV);
	// Keep coverage at a distance: mipmaps average alpha down, so boost it with the mip level.
	float lod = textureQueryLod(albedo_tex, UV).y;
	float alpha = a.a * (1.0 + max(lod - 1.0, 0.0) * mip_alpha_boost);
	vec3 leaf = a.rgb;
	if (hue_shift != 0.0 || sat_mul != 1.0 || val_mul != 1.0) {
		vec3 hsv = rgb2hsv(leaf);
		leaf = hsv2rgb(vec3(fract(hsv.x + hue_shift), clamp(hsv.y * sat_mul, 0.0, 1.0), hsv.z * val_mul));
	}
	if (grad_on > 0.0) {
		float l = dot(a.rgb, vec3(0.3, 0.59, 0.11));
		float t = clamp((l - lum_range.x) / (lum_range.y - lum_range.x), 0.0, 1.0);
		leaf = mix(leaf, mix(grad_lo, grad_hi, t * t * (3.0 - 2.0 * t)), grad_on);
	}
	ALBEDO = leaf * v_tint * (1.0 - 0.14 * wetness);   // wet leaves are darker
	EMISSION = ALBEDO * glow_amount;
	ALPHA = alpha;
	ALPHA_SCISSOR_THRESHOLD = alpha_cut;
#ifndef GFX_LEAN
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	NORMAL_MAP_DEPTH = normal_strength;
#endif
	ROUGHNESS = grass ? 1.0 : 0.8;
	SPECULAR = specular_amount;
#ifdef GFX_LEAN
	AO = mix(0.35, 1.0, v_sky);
#else
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_sun = hz_sun(wp, 0.03) * cloud_shadow(wp, TIME);
	AO = mix(0.35, 1.0, hz_sky_vis(wp));
	if (under_canopy) {
		vec4 shade = under_trees(wp);
		ALBEDO *= shade.rgb;
		AO *= shade.a;
	}
	EMISSION += ALBEDO * ground_bounce(dot(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz), v_sun);
#endif
	AO_LIGHT_AFFECT = 0.0;
}

void light() {
	float sm = ATTENUATION;   // shadow map (and falloff for point lights)
	float far_vis = LIGHT_IS_DIRECTIONAL ? v_sun : 1.0;   // terrain horizon and clouds
	float ndl = dot(NORMAL, LIGHT);
	float wrap = clamp((ndl + 0.35) / 1.35, 0.0, 1.0);
	float through = pow(clamp(dot(-VIEW, LIGHT), 0.0, 1.0), 4.0) + clamp(-ndl, 0.0, 1.0) * 0.35;
	float inner = LIGHT_IS_DIRECTIONAL ? canopy_scatter * (1.0 - sm) * (0.45 + 0.55 * wrap) : 0.0;
	// Light that came through a leaf has its colour twice.
	vec3 trans_col = mix(vec3(1.0), clamp(ALBEDO * 3.0, vec3(0.0), vec3(1.5)), 0.6);
	DIFFUSE_LIGHT += ((wrap + through * translucency * trans_col) * sm + inner) * far_vis * LIGHT_COLOR / PI;
}
