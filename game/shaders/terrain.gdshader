// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

#include "res://shaders/horizon.gdshaderinc"
#include "res://shaders/landuse.gdshaderinc"

// Terrain splatting with CC0 PBR sets (ambientCG, Poly Haven): lush / dry grass,
// forest floor, cliff rock and scree (triplanar), shore sand, snow. Weights from
// slope, altitude and noise; anti-tiling by blending two rotated samples, and a
// large-scale sample in the distance. The rock faces near the roads (a displaced
// mesh over the terrain, TerrainBake.cliffs) use the same material.

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
// The land's slopes with mipmaps (WorldBuilder.land_normals), for the distance.
uniform sampler2D land_nrm : hint_default_black, filter_linear_mipmap_anisotropic, repeat_disable;

uniform sampler2D lush_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D lush_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dry_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D dry_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D floor_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D floor_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rock_hgt : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D scree_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D scree_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sand_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sand_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D snow_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

uniform float grass_tile = 3.5;     // metres per texture repeat
uniform float floor_tile = 3.0;
// Under the trees: fallen leaves and needles, moss round them.
uniform sampler2D litter_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D litter_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
// One scan at three scales: blocks, crags and whole mountain sides.
uniform float rock_tile = 8.0;
uniform float rock_tile_big = 35.0;
uniform float rock_tile_huge = 160.0;
uniform float scree_tile = 3.2;
uniform vec3 rock_mean = vec3(0.261, 0.18, 0.111);   // mean linear colour of the scan
uniform vec3 scree_mean = vec3(0.187, 0.16, 0.126);
uniform vec3 rock_base = vec3(0.27, 0.26, 0.24);     // linear colour it is brought to
uniform float rock_hue = 0.5;                        // how much of the scan's own colour stays
// 1 on the rock faces: UV / UV2.x hold the point the texture belongs to.
instance uniform float cliff = 0.0;
uniform float sand_tile = 3.0;
uniform float snow_tile = 6.0;
uniform vec3 lush_tint : source_color = vec3(1.0, 0.94, 0.84);   // the mean hue of the blades on it
uniform float sward_end = 70.0;   // how far the grass field reaches (GrassField)
uniform vec3 dry_tint : source_color = vec3(1.05, 1.0, 0.82);
// Enchanted realm (fantasy > 0): heather instead of dry grass, flower carpets
// instead of farm fields, mossy forest floor, glowing veins in the rock.
uniform float fantasy = 0.0;
uniform vec3 floor_tint : source_color = vec3(1.0);
uniform vec3 sand_tint : source_color = vec3(1.0);
uniform vec3 snow_tint : source_color = vec3(1.0);
uniform vec3 heather_col : source_color = vec3(0.6, 0.38, 0.62);
uniform vec3 vein_col : source_color = vec3(0.35, 1.0, 0.92);
uniform float vein_glow = 0.0;
// Fire and ice (volcano > 0): black sand, moss on old lava, black fresh lava with
// glowing cracks, ochre geothermal clay, banded rhyolite, golden grass, lupines.
// The ground mask (gt_ground, on the horizon grid): r old lava, g fresh lava,
// b geothermal, a rhyolite.
uniform float volcano = 0.0;
global uniform vec4 gt_params;   // x: world size, y: texels per side
global uniform sampler2D gt_ground;
global uniform sampler2D gt_river : filter_linear, repeat_disable;   // banks of the river
uniform vec3 lupine_col : source_color = vec3(0.42, 0.36, 0.95);
uniform vec3 lava_col : source_color = vec3(1.0, 0.32, 0.06);

varying vec3 w_pos;
varying vec3 w_nrm;
varying vec3 r_pos;      // where the rock texture is sampled
varying float v_sun;     // fragment -> light: terrain horizon shadow
#ifdef GFX_LEAN
varying float v_sky;
#endif

vec2 rot2(vec2 p, float a) {
	float c = cos(a);
	float s = sin(a);
	return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// Anti-tiling sample: blend the texture with a rotated, offset copy.
vec4 at(sampler2D t, vec2 uv, float m) {
#ifdef GFX_LEAN
	return texture(t, uv);
#endif
	vec4 a = texture(t, uv);
	vec4 b = texture(t, rot2(uv, 1.13) * 0.87 + vec2(0.37, 0.71));
	return mix(a, b, m);
}

vec3 tri_weights(vec3 n) {
	vec3 b = pow(abs(n), vec3(4.0));
	return b / (b.x + b.y + b.z);
}

// Triplanar colour sample (no stretching on steep slopes).
vec3 tri(sampler2D t, vec3 wp, float tile, vec3 bw) {
	return texture(t, wp.zy / tile).rgb * bw.x + texture(t, wp.xz / tile).rgb * bw.y + texture(t, wp.xy / tile).rgb * bw.z;
}

// Rock: sharper triplanar that prefers the side projections, with the image
// upright on the faces (ledges and cracks run as scanned). Weights and mapping
// must match native/src/cliffs.rs.
vec3 rock_weights(vec3 n) {
	vec3 b = pow(abs(n) * vec3(1.0, 0.6, 1.0), vec3(6.0));
	return b / (b.x + b.y + b.z);
}

vec3 rock_tri(sampler2D t, vec3 wp, float tile, vec3 bw) {
	wp /= tile;
	return texture(t, vec2(wp.z, -wp.y)).rgb * bw.x + texture(t, wp.xz).rgb * bw.y + texture(t, vec2(wp.x, -wp.y)).rgb * bw.z;
}

// Same for normal maps: world-space "whiteout" blend onto the surface normal n.
vec3 rock_tri_nrm(sampler2D t, vec3 wp, float tile, vec3 n, vec3 bw, float strength) {
	wp /= tile;
	vec3 tx = texture(t, vec2(wp.z, -wp.y)).rgb * 2.0 - 1.0;
	vec3 ty = texture(t, wp.xz).rgb * 2.0 - 1.0;
	vec3 tz = texture(t, vec2(wp.x, -wp.y)).rgb * 2.0 - 1.0;
	vec3 nx = vec3(n.x, n.y + tx.y * strength, n.z + tx.x * strength);
	vec3 ny = vec3(n.x + ty.x * strength, n.y, n.z - ty.y * strength);
	vec3 nz = vec3(n.x + tz.x * strength, n.y + tz.y * strength, n.z);
	return normalize(nx * bw.x + ny * bw.y + nz * bw.z);
}

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	r_pos = cliff > 0.5 ? vec3(UV.x, UV2.x, UV.y) : w_pos;
#ifdef GFX_LEAN
	v_sun = hz_sun(w_pos, 0.018) * cloud_shadow(w_pos, TIME);
	v_sky = hz_sky_vis(w_pos);
#endif
}

void fragment() {
	vec2 p = w_pos.xz;
	float n_big = texture(noise_tex, p * 0.0015).r;
	float n_mid = texture(noise_tex, p * 0.012).r;
	float n_fine = texture(noise_tex, p * 0.11).r;
	float m = smoothstep(0.3, 0.7, texture(noise_tex, p * 0.035).r);
	float h = w_pos.y;
	float dist = length(VERTEX);
	// Far away a pixel covers many triangles, and which one it hits changes with every
	// step: its normal, and with it rock, grass and snow, would flicker. The texture's
	// mipmaps hold the mean of what the pixel covers.
	vec2 land_uv = ((p / gt_params.x + 0.5) * (gt_params.y - 1.0) + 0.5) / gt_params.y;
	vec2 land_x = dFdx(land_uv);   // taken outside the branch: inside it they are undefined at its edge
	vec2 land_y = dFdy(land_uv);
	vec3 n_land = w_nrm;
	float slope = 1.0 - w_nrm.y;
	float far_n = cliff > 0.5 ? smoothstep(250.0, 600.0, dist) : smoothstep(90.0, 260.0, dist);
	if (far_n > 0.0) {
		vec3 t_nrm = textureGrad(land_nrm, land_uv, land_x, land_y).xyz * 2.0 - 1.0;
		vec3 mean_n = mix(w_nrm, vec3(t_nrm.x, t_nrm.z, -t_nrm.y), far_n);
		slope = 1.0 - mean_n.y;   // before it is normalised: the mean steepness, so rock stays rock
		n_land = normalize(mean_n);
	}
	vec3 n_geo = n_land;   // world normal, bent by the rock relief below
	float far_t = smoothstep(40.0, 350.0, dist);

	// --- weights ---
	float w_rock = smoothstep(0.16, 0.32, slope + (n_mid - 0.5) * 0.16);
	w_rock = max(w_rock, smoothstep(340.0, 430.0, h + n_big * 70.0));
	float w_snow = smoothstep(440.0, 500.0, h + n_mid * 45.0) * (1.0 - smoothstep(0.42, 0.65, slope));
	float w_sand = 1.0 - smoothstep(0.4, 2.4, h + (n_fine - 0.5) * 1.2);
	float w_floor = clamp(smoothstep(0.58, 0.78, n_mid) * 0.85 + smoothstep(170.0, 320.0, h + n_mid * 60.0) * 0.55, 0.0, 1.0);
	float dry = smoothstep(0.35, 0.75, n_big);
	vec4 gm = vec4(0.0);
	float lupine = 0.0;
	if (volcano > 0.0) {
		gm = texture(gt_ground, p * hz_map.xy + hz_map.zw);
		dry = smoothstep(0.22, 0.62, n_big);   // more golden grass
		w_sand = 1.0 - smoothstep(1.2, 4.5, h + (n_fine - 0.5) * 1.6);   // wide black beaches
		w_floor *= 0.45;
		w_snow *= 1.0 - 0.75 * gm.g;   // snow streaks between the cinder on the cone
		// Bare scree on the rhyolite mountains.
		w_rock = max(w_rock, gm.a * smoothstep(0.05, 0.14, slope + (n_mid - 0.5) * 0.08));
		// Wild lupine meadows on the low, flat land.
		lupine = smoothstep(0.6, 0.7, texture(noise_tex, p * 0.0045 + vec2(0.31, 0.67)).r)
			* (1.0 - smoothstep(0.06, 0.12, slope)) * smoothstep(4.0, 8.0, h) * (1.0 - smoothstep(110.0, 160.0, h))
			* (1.0 - gm.r) * (1.0 - gm.g) * (1.0 - gm.b);
	}

	// --- grass (near: anti-tiled detail; far: large-scale sample) ---
	vec2 guv = p / grass_tile;
	vec3 lush = at(lush_col, guv, m).rgb * lush_tint;
	vec3 dryc = at(dry_col, guv * 0.9, m).rgb * dry_tint;
#ifdef GFX_LEAN
	vec3 lush_far = lush;
	vec3 dry_far = dryc;
	if (far_t > 0.02) {
		lush_far = texture(lush_col, guv * 0.11).rgb * lush_tint;
		dry_far = texture(dry_col, guv * 0.1).rgb * dry_tint;
	}
#else
	vec3 lush_far = texture(lush_col, guv * 0.11).rgb * lush_tint;
	vec3 dry_far = texture(dry_col, guv * 0.1).rgb * dry_tint;
#endif
	if (fantasy > 0.0) {
		// Heather on the dry patches.
		dryc = mix(dryc, dot(dryc, vec3(0.3, 0.55, 0.15)) * heather_col * 2.3, fantasy * 0.75);
		dry_far = mix(dry_far, dot(dry_far, vec3(0.3, 0.55, 0.15)) * heather_col * 2.3, fantasy * 0.75);
	}
	vec3 grass = mix(mix(lush, dryc, dry), mix(lush_far, dry_far, dry), far_t * 0.7);
#ifdef GFX_LEAN
	vec3 grass_n = vec3(0.5, 0.5, 1.0);
#else
	vec3 grass_n = mix(at(lush_nrm, guv, m).rgb, at(dry_nrm, guv * 0.9, m).rgb, dry);
#endif
	vec3 bw = tri_weights(n_land);
	float steep = smoothstep(0.1, 0.28, slope);
#ifdef GFX_LEAN
	if (steep > 0.01 && w_rock < 0.95) {
#else
	if (steep > 0.01) {
#endif
		// Hillsides: triplanar so grass is not smeared down the slope.
		vec3 g_tri = mix(tri(lush_col, w_pos, grass_tile * 1.6, bw) * lush_tint, tri(dry_col, w_pos, grass_tile * 1.6, bw) * dry_tint, dry);
		grass = mix(grass, g_tri, steep);
		grass_n = mix(grass_n, vec3(0.5, 0.5, 1.0), steep * (bw.x + bw.z));
	}

	// Field parcels on the valley floor.
	float luw0 = lu_weight(h, slope);
	w_floor *= 1.0 - 0.85 * luw0;   // no bare forest-floor blotches in the fields
	float canopy = 0.0;
#ifndef GFX_LEAN
	if (floor_detail > 0.5) {
		// Pushed about by noise, or the floor would end in circles round the trunks.
		vec2 ragged = vec2(texture(noise_tex, p * 0.045).r, texture(noise_tex, p * 0.045 + vec2(0.37, 0.61)).r) - 0.5;
		canopy = texture(gt_canopy, (p + ragged * 4.0) / 4096.0 + 0.5).r;
		w_floor = max(w_floor, 0.85 * smoothstep(0.1, 0.75, canopy + (n_fine - 0.5) * 0.2));
	}
#endif
	float luw = luw0 * (1.0 - w_floor);
	if (luw > 0.01) {
		vec3 lu = lu_parcel(p);
		int kind = lu_kind(lu.x);
		// Each parcel has its own dryness instead of the blotchy noise.
		float kdry = kind == 0 ? 0.05 : (kind == 1 ? 0.3 : (kind == 2 ? 0.9 : 0.0));
		kdry *= 1.0 - 0.85 * fantasy;   // the realm's meadows stay lush (heather there reads as bare earth)
		vec3 tintk = kind == 0 ? vec3(1.14, 1.2, 0.92) : (kind == 1 ? vec3(0.96, 1.02, 0.92) : (kind == 2 ? vec3(1.08, 1.04, 0.84) : vec3(0.78, 0.88, 0.78)));
		vec3 base_k = mix(mix(lush, dryc, kdry), mix(lush_far, dry_far, kdry), far_t * 0.7);
		vec3 g2 = base_k * tintk * (0.94 + 0.12 * fract(lu.x * 13.7));
		if (volcano > 0.0 && kind == 3) {
			// Lupine fields between the hay.
			g2 = mix(base_k, base_k * lupine_col * 2.1, 0.55 * smoothstep(0.6, 2.2, lu.y));
		}
		if (fantasy > 0.0) {
			// Flower carpets: lavender, buttercup gold and rose meadows between the green.
			vec3 bloom = lu_fantasy_col(kind);
			g2 = mix(base_k * (0.96 + 0.1 * fract(lu.x * 13.7)), base_k * bloom * 1.25, kind == 0 ? 0.0 : 0.4 * fantasy);
			g2 *= mix(0.9, 1.0, smoothstep(0.6, 2.2, lu.y));
		} else if (kind == 0) {   // mowing stripes along the strip
			vec2 dir = vec2(cos(lu.z), sin(lu.z));
			g2 *= 1.0 + 0.07 * sin(dot(p, vec2(-dir.y, dir.x)) * 1.05);
		}
		// Field edge: a slightly darker, rougher seam.
		g2 *= mix(0.82, 1.0, smoothstep(0.6, 2.2, lu.y) + fantasy);
		grass = mix(grass, g2, luw);
	}

	if (fantasy < 0.5) {
		grass = meadow_natural(grass) * mix(vec3(1.0), meadow_tone(n_big, n_mid, texture(noise_tex, p * 0.05).r), 1.0 - 0.5 * volcano);
	}
	// Under the blades the ground is dark: hardly any light gets down there.
	float sward = (1.0 - w_rock) * (1.0 - w_sand) * (1.0 - 0.8 * w_floor) * (1.0 - smoothstep(sward_end * 0.55, sward_end, dist));
	grass *= mix(vec3(1.0), vec3(0.82, 0.8, 0.72), sward * (1.0 - 0.7 * fantasy));

	if (lupine > 0.01) {
		grass = mix(grass, grass * lupine_col * 2.1, lupine * 0.6);
	}
	vec3 c = grass;
	vec3 nm = grass_n;
	float rough = 0.95;
	vec3 glow = vec3(0.0);
	if (volcano > 0.0) {
		// Old lava field under thick moss: soft hummocks, grey-green to golden, dark gaps.
		float wm = smoothstep(0.25, 0.6, gm.r) * (1.0 - smoothstep(0.2, 0.4, slope));
		if (wm > 0.01) {
			vec2 muv = p / 2.6;
			float hum = texture(noise_tex, p * 0.09).r;
			vec3 moss = at(lush_col, muv, m).rgb * mix(vec3(0.5, 0.6, 0.34), vec3(0.78, 0.74, 0.4), smoothstep(0.3, 0.75, n_mid));
			moss = mix(moss, vec3(0.06, 0.055, 0.05), smoothstep(0.3, 0.18, hum) * 0.85);
			c = mix(c, moss, wm);
			nm = mix(nm, at(floor_nrm, muv, m).rgb, wm * 0.6);
		}
		// Geothermal ground: pale clay, ochre and rust, sulphur near the vents.
		float wg = smoothstep(0.3, 0.75, gm.b + (n_fine - 0.5) * 0.25);
		if (wg > 0.01) {
			float band = texture(noise_tex, p * 0.03 + vec2(0.7, 0.2)).r;
			vec3 clay = mix(vec3(0.82, 0.76, 0.6), vec3(0.8, 0.5, 0.22), smoothstep(0.35, 0.65, band));
			clay = mix(clay, vec3(0.6, 0.28, 0.14), smoothstep(0.66, 0.82, n_fine) * 0.45);
			clay = mix(clay, vec3(0.92, 0.82, 0.3), smoothstep(0.8, 1.0, gm.b) * smoothstep(0.45, 0.7, n_mid));
			vec3 tex = at(sand_col, p / 4.0, m).rgb;
			c = mix(c, clay * (0.6 + 0.8 * dot(tex, vec3(0.33))), wg);
			nm = mix(nm, at(sand_nrm, p / 4.0, m).rgb, wg);
			rough = mix(rough, 0.75, wg);
		}
	}

	if (w_floor > 0.01) {
		vec2 fuv = p / floor_tile;
		vec3 fc = mix(at(floor_col, fuv, m).rgb, texture(floor_col, fuv * 0.12).rgb, far_t * 0.7) * floor_tint;
		if (fantasy > 0.5) {
			// Moss instead of bare leaf litter.
			fc = mix(fc, at(lush_col, fuv * 1.3, m).rgb * vec3(0.5, 0.74, 0.42), 0.75);
		}
		vec3 fn = at(floor_nrm, fuv, m).rgb;
		// Only under trees: elsewhere it would cost the lower presets two more textures.
		float w_litter = smoothstep(0.25, 0.8, canopy + (n_fine - 0.5) * 0.45 + (n_mid - 0.5) * 0.35) * smoothstep(0.0, 0.15, canopy);
		if (w_litter > 0.01) {
			vec3 lc = at(litter_col, fuv, m).rgb * mix(floor_tint, vec3(1.0), 0.6);
			fc = mix(fc, lc, w_litter * (1.0 - 0.4 * far_t));
			fn = mix(fn, at(litter_nrm, fuv, m).rgb, w_litter);
		}
		fc *= mix(vec3(1.0), vec3(0.55, 0.62, 0.5), smoothstep(0.0, 0.1, canopy));   // damp and dim
		c = mix(c, fc, w_floor);
		nm = mix(nm, fn, w_floor);
	}
	if (w_sand > 0.01) {
		vec2 suv = p / sand_tile;
		c = mix(c, at(sand_col, suv, m).rgb * sand_tint, w_sand);
		nm = mix(nm, at(sand_nrm, suv, m).rgb, w_sand);
	}
	float wl = smoothstep(0.15, 0.5, gm.g);   // fresh lava and cinder
	vec3 rel = vec3(1.0);    // rock texture relative to its mean colour
	if (w_rock > 0.01 || wl > 0.01) {
		vec3 rw = rock_weights(n_land);
		// Each scale fades into the next larger one with distance, so faces show
		// structure from the gravel up to whole buttresses and never average out.
		float far_r = smoothstep(80.0, 550.0, dist);
		float crags = 1.0 - 0.75 * smoothstep(500.0, 1800.0, dist);   // only noise out there
		vec3 big = mix(vec3(1.0), rock_tri(rock_col, r_pos, rock_tile_big, rw) / rock_mean, crags);
		vec3 fine = vec3(1.0);
		vec3 huge = vec3(1.0);
		vec3 rn = n_land;
		float bend = cliff > 0.5 ? 0.45 : 0.9;   // the crags are real geometry on the rock faces
		if (far_r > 0.01) {
			// Whole mountainsides: one size further up, or the same buttress repeats
			// up the wall like a carpet.
			float vast = smoothstep(450.0, 1100.0, dist);
			if (vast < 0.99) {
				huge = rock_tri(rock_col, r_pos, rock_tile_huge, rw) / rock_mean;
				rn = rock_tri_nrm(rock_nrm, r_pos, rock_tile_huge, rn, rw, 0.8 * far_r * (1.0 - vast));
			}
			if (vast > 0.01) {
				vec3 v_pos = r_pos + vec3(131.0, 57.0, 211.0);
				huge = mix(huge, rock_tri(rock_col, v_pos, rock_tile_huge * 3.1, rw) / rock_mean, vast);
				rn = rock_tri_nrm(rock_nrm, v_pos, rock_tile_huge * 3.1, rn, rw, 1.1 * vast);
			}
		}
#ifndef GFX_LEAN
		rn = rock_tri_nrm(rock_nrm, r_pos, rock_tile_big, rn, rw, bend * crags);
#else
		if (far_r <= 0.01) {
			rn = rock_tri_nrm(rock_nrm, r_pos, rock_tile_big, rn, rw, bend * crags);
		}
#endif
		vec3 n_crag = rn;
		if (far_r < 0.99) {
			fine = rock_tri(rock_col, r_pos, rock_tile, rw) / rock_mean;
#ifndef GFX_LEAN
			rn = rock_tri_nrm(rock_nrm, r_pos, rock_tile, rn, rw, 0.95 * (1.0 - far_r));
#endif
		}
		rel = mix(fine * mix(vec3(1.0), big, 0.55), big * mix(vec3(1.0), huge, 0.6), far_r);
		rel = mix(vec3(dot(rel, vec3(0.3, 0.59, 0.11))), rel, rock_hue);
		// Deep joints between the crags see little sky.
#ifdef GFX_LEAN
		float crag_h = clamp(dot(big, vec3(0.33)) * 0.4, 0.0, 1.0);   // dark in the scan = deep
#else
		float crag_h = rock_tri(rock_hgt, r_pos, rock_tile_big, rw).r;
#endif
		rel *= mix(1.0, mix(0.62, 1.08, smoothstep(0.12, 0.55, crag_h)), crags);
		// Broken stone where it is too gentle for solid rock.
		float w_scree = (1.0 - smoothstep(0.2, 0.34, slope + (crag_h - 0.5) * 0.12)) * (1.0 - far_r);
		if (w_scree > 0.01) {
			vec3 sc = rock_tri(scree_col, w_pos, scree_tile, rw) / scree_mean;
			sc = vec3(dot(sc, vec3(0.3, 0.59, 0.11))) * mix(vec3(1.0), big, 0.35);
			rel = mix(rel, sc, w_scree);
#ifndef GFX_LEAN
			rn = normalize(mix(rn, rock_tri_nrm(scree_nrm, w_pos, scree_tile, n_land, rw, 0.9), w_scree));
#endif
		}
		vec3 rc = rock_base * rel;
		rc *= 0.9 + 0.14 * sin(h * 0.11 + n_mid * 5.0) * (0.5 + 0.5 * n_fine);   // faint strata
		if (volcano > 0.0) {
			// Basalt in layers with rusty interbeds; rhyolite: ochre, pink, sulphur
			// and grey-green bands.
			vec3 basalt = rc * (vec3(1.0) + smoothstep(0.8, 0.95, sin(h * 0.21 + n_mid * 3.0)) * vec3(0.55, 0.1, -0.08));
			float rb = sin(h * 0.045 + n_big * 9.0 + n_mid * 2.0);
			vec3 rhy = mix(vec3(0.4, 0.23, 0.13), vec3(0.38, 0.27, 0.22), smoothstep(-0.4, 0.4, rb));
			rhy = mix(rhy, vec3(0.42, 0.34, 0.18), smoothstep(0.55, 0.9, rb));
			rhy = mix(rhy, vec3(0.2, 0.235, 0.19), smoothstep(0.6, 0.8, n_mid) * 0.7 * crags);
			rc = mix(basalt, rhy * rel, smoothstep(0.2, 0.6, gm.a));
		}
		// Water and lichen stain steep faces in vertical bands (noise stretched
		// along the height on the side projections).
		float sw = bw.x + bw.z;
		float sx = texture(noise_tex, vec2(w_pos.z * 0.045, w_pos.y * 0.0045)).r;
		float sz = texture(noise_tex, vec2(w_pos.x * 0.045 + 0.5, w_pos.y * 0.0045)).r;
		float streak = (sx * bw.x + sz * bw.z) / max(sw, 1e-3);
		rc *= mix(1.0, 0.74 + 0.4 * smoothstep(0.3, 0.75, streak), smoothstep(0.25, 0.55, slope) * sw);
		// Plants hold on the ledges up to the tree line.
		float ledge = smoothstep(0.7, 0.88, n_crag.y + (n_fine - 0.5) * 0.25 * crags) * (1.0 - smoothstep(260.0, 360.0, h))
			* (1.0 - smoothstep(0.2, 0.6, gm.a) * 0.8) * (1.0 - wl);
		rc = mix(rc, grass * 0.9, ledge * 0.8);
		// Snow lies on them above it.
		w_snow = max(w_snow, smoothstep(370.0, 480.0, h + n_mid * 60.0) * smoothstep(0.66, 0.84, n_crag.y)
			* smoothstep(0.16, 0.3, slope) * (1.0 - 0.75 * gm.g) * 0.9);
		c = mix(c, rc, w_rock);
		// World-space relief, so the tangent-space map is flat on rock.
		n_geo = normalize(mix(n_geo, rn, max(w_rock, wl)));
		nm = mix(nm, vec3(0.5, 0.5, 1.0), max(w_rock, wl));
		rough = mix(rough, 0.86, w_rock);
		if (vein_glow > 0.0) {
			// A few thin glowing veins in bare cliffs: contour lines of a triplanar noise,
			// only in some patches of steep rock, faded with distance. Brighter at night.
			vec3 vp = w_pos * 0.009;
			float vn = texture(noise_tex, vp.zy).r * bw.x + texture(noise_tex, vp.xz + 0.37).r * bw.y + texture(noise_tex, vp.xy + 0.71).r * bw.z;
			float vd = abs(vn - 0.5);
			float vaa = fwidth(vn) * 1.2;
			float vein = (1.0 - smoothstep(0.0025, 0.0025 + vaa, vd)) * min(1.0, 0.005 / max(vaa, 1e-4));
			float vpatch = smoothstep(0.56, 0.68, texture(noise_tex, w_pos.xz * 0.0011 + 0.5).r);
			vein *= smoothstep(0.8, 0.97, w_rock) * smoothstep(0.32, 0.45, slope) * vpatch * (1.0 - smoothstep(250.0, 800.0, dist));
			c = mix(c, vein_col * 0.5, vein * 0.3);
			EMISSION = vein_col * vein * vein_glow;
		}
	}
	if (w_snow > 0.01) {
		vec2 nuv = p / snow_tile;
		c = mix(c, at(snow_col, nuv, m).rgb * snow_tint, w_snow);
		nm = mix(nm, at(snow_nrm, nuv, m).rgb, w_snow);
		rough = mix(rough, 0.55, w_snow);
	}

	if (volcano > 0.0) {
		// Fresh lava and cinder: black, glassy in places, glowing cracks near the flows.
		if (wl > 0.01) {
			vec3 black = vec3(0.068, 0.062, 0.06) * dot(rel, vec3(0.33)) * (0.75 + 0.5 * n_fine);
			black = mix(black, vec3(0.15, 0.062, 0.035) * dot(rel, vec3(0.33)), smoothstep(0.5, 0.75, n_mid) * 0.7);   // red-brown cinder
			c = mix(c, black, wl);
			rough = mix(rough, 0.7, wl);
			// Cracks: contour lines of a noise, only where the lava is hot (deep in the apron).
			float cn = texture(noise_tex, p * 0.05).r;
			float cd = abs(cn - 0.5);
			float caa = fwidth(cn) * 1.3;
			float crack = 1.0 - smoothstep(0.004, 0.004 + caa, cd);
			// Only in a few hot patches of the apron, not as a net over all of it.
			float hotp = smoothstep(0.66, 0.76, texture(noise_tex, p * 0.006 + vec2(0.2, 0.9)).r);
			crack *= smoothstep(0.85, 1.0, gm.g) * hotp * (1.0 - smoothstep(120.0, 500.0, dist)) * (1.0 - w_snow);
			glow += lava_col * crack * (1.4 + 0.8 * sin(TIME * 0.7 + p.x * 0.05));
			c = mix(c, lava_col * 0.35, crack * 0.6);
		}
		EMISSION = glow;
	}

	// The river's banks: washed gravel and pebbles, dark and wet at the water.
	float bank = texture(gt_river, p / 4096.0 + 0.5).r;
	if (bank > 0.01) {
		float peb = texture(noise_tex, p * 0.73).r;
		float grit = smoothstep(0.12, 0.5, bank + (n_fine - 0.5) * 0.7 + (peb - 0.5) * 0.3);
		vec3 gravel = at(sand_col, p / 1.6, m).rgb;
		gravel = mix(vec3(dot(gravel, vec3(0.333))), gravel, 0.5) * (0.62 + 0.3 * smoothstep(0.35, 0.65, peb));
		float soaked = smoothstep(0.7, 0.98, bank);
		c = mix(c, gravel * mix(1.0, 0.45, soaked), grit);
		rough = mix(rough, mix(0.85, 0.3, soaked), grit);
	}

	// Wet band along the waterline.
	float wet = 1.0 - smoothstep(0.05, 0.7, h);
	c *= mix(1.0, 0.55, wet);
	rough = mix(rough, 0.35, wet);

	// Macro variation so the landscape does not look uniform from afar.
	c *= 0.86 + 0.28 * n_big;
	c *= 0.94 + 0.12 * n_mid;

	// Large-scale lighting from the horizon maps: distant mountains shadow the sun,
	// gullies and valley floors see less sky.
#ifdef GFX_LEAN
	float sky = v_sky;
#else
	float sky = hz_sky_vis(w_pos);
	v_sun = hz_sun(w_pos, 0.018) * cloud_shadow(w_pos, TIME);
#endif
	c *= mix(0.78, 1.0, sky);
	AO = mix(0.35, 1.0, sky * sky);   // light bounced off the land reaches the deepest gully
	AO *= under_trees(w_pos).a;   // the floor's own colour is darkened above
	AO_LIGHT_AFFECT = 0.0;
	EMISSION += c * ground_bounce(n_geo.y, v_sun);

	NORMAL = normalize((VIEW_MATRIX * vec4(n_geo, 0.0)).xyz);
	c = wet_albedo(c, 0.7);
	rough = wet_rough(rough, 0.7, 0.35);
	ALBEDO = c;
	ROUGHNESS = rough;
	SPECULAR = 0.35;
	NORMAL_MAP = nm;
	NORMAL_MAP_DEPTH = mix(1.0, 0.3, far_t);
}

// Lambert + GGX; the sun is shadowed by the terrain horizon and by clouds.
void light() {
	float vis = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= v_sun;
	}
	vec2 b = sun_brdf(NORMAL, LIGHT, VIEW, ROUGHNESS);
	DIFFUSE_LIGHT += b.x * vis * LIGHT_COLOR;
	SPECULAR_LIGHT += b.y * vis * LIGHT_COLOR;
}
