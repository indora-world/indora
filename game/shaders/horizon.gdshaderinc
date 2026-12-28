// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

// Terrain horizon maps (baked by TerrainBake.horizon): sun shadows from distant
// mountains at any range, and sky visibility (large-scale ambient occlusion).
// hz_tex0..3: horizon angle / MAX_HORIZON for 16 azimuths (4 per RGBA texture).
// hz_w0..3: per-direction weights for the current sun azimuth (set by SkyRig).

#include "res://shaders/gfx.gdshaderinc"

global uniform sampler2D hz_tex0;
global uniform sampler2D hz_tex1;
global uniform sampler2D hz_tex2;
global uniform sampler2D hz_tex3;
global uniform sampler2D hz_sky;
global uniform vec4 hz_w0;
global uniform vec4 hz_w1;
global uniform vec4 hz_w2;
global uniform vec4 hz_w3;
global uniform vec4 hz_map;        // uv = world.xz * hz_map.xy + hz_map.zw
global uniform float hz_sun_elev;  // sun elevation, radians
global uniform float hz_max;       // radians represented by 1.0

vec2 hz_uv(vec3 wp) {
	return clamp(wp.xz * hz_map.xy + hz_map.zw, vec2(0.0), vec2(1.0));
}

// 1 = sun visible over the terrain horizon, 0 = behind a mountain. `soft` in radians.
float hz_sun(vec3 wp, float soft) {
	vec2 uv = hz_uv(wp);
	float h = dot(texture(hz_tex0, uv), hz_w0) + dot(texture(hz_tex1, uv), hz_w1)
			+ dot(texture(hz_tex2, uv), hz_w2) + dot(texture(hz_tex3, uv), hz_w3);
	return smoothstep(h * hz_max - soft, h * hz_max + soft, hz_sun_elev);
}

float hz_sky_vis(vec3 wp) {
	return texture(hz_sky, hz_uv(wp)).r;
}

// --- Weather (the Weather node) ---
global uniform float wetness;   // 0 dry .. 1 soaked
global uniform float rain;      // 0 .. 1: how hard it falls now

// Wet ground is darker and glossier. `take`: how much of it this surface soaks up.
vec3 wet_albedo(vec3 c, float take) {
	return c * (1.0 - 0.35 * wetness * take);
}

float wet_rough(float r, float take, float glossy) {
	return mix(r, min(r, glossy), wetness * take);
}

// Rings of falling drops on standing water: how they tilt the surface (xy). Two
// layers of cells, one ring in each, born, spreading and fading again and again.
vec2 rain_rings(vec2 p, float t) {
	vec2 tilt = vec2(0.0);
	for (int k = 0; k < 2; k++) {
		vec2 q = p * (k == 0 ? 2.3 : 3.7) + float(k) * 7.3;
		vec2 cell = floor(q);
		vec3 h = fract(sin(vec3(dot(cell, vec2(127.1, 311.7)), dot(cell, vec2(269.5, 183.3)), dot(cell, vec2(419.2, 371.9)))) * 43758.5453);
		float age = fract(t * 0.9 + h.z);
		vec2 d = fract(q) - 0.5 - (h.xy - 0.5) * 0.3;
		float r = length(d);
		float w = (r - age * 0.34) * 34.0;
		float ring = sin(w) * exp(-w * w * 0.04) * (1.0 - age) * (1.0 - age);
		tilt += d / max(r, 0.001) * ring;
	}
	return tilt * 0.14 * rain;
}

// --- Light from the ground, and the shade below trees ---
global uniform vec3 gt_bounce;      // sunlight the ground throws back (SkyRig), 0 by moonlight
global uniform sampler2D gt_canopy : filter_linear, repeat_disable;   // where crowns stand over the ground
global uniform float floor_detail;  // 1 on High and Ultra

// Surfaces that face down or sideways are lit by the ground too: add this to
// EMISSION times ALBEDO. `up`: how far the normal points up, `sun`: its visibility.
vec3 ground_bounce(float up, float sun) {
#ifdef GFX_LEAN
	return vec3(0.0);
#else
	return gt_bounce * (0.5 - 0.5 * up) * sun;
#endif
}

// Below crowns the sky is covered: less fill light, and what comes through the
// leaves is greenish. rgb multiplies ALBEDO, a the ambient occlusion.
vec4 under_trees(vec3 wp) {
#ifndef GFX_LEAN
	if (floor_detail > 0.5) {
		float crowns = textureLod(gt_canopy, wp.xz / 4096.0 + 0.5, 0.0).r;
		return mix(vec4(1.0), vec4(0.95, 1.0, 0.9, 0.78), crowns);
	}
#endif
	return vec4(1.0);
}

// --- Cloud shadows (same density model as sky_clouds.gdshader, single 2D slice) ---
global uniform sampler2D cl_weather;
global uniform sampler3D cl_shape;
global uniform vec4 cl_params;    // xy: wind m/s, z: coverage, w: shadow strength (0 = off)
global uniform vec4 cl_scales;    // x: weather scale, y: shape scale, z: shadow altitude
global uniform vec3 hz_sun_dir;   // towards the sun, world space

float cloud_shadow(vec3 wp, float t) {
	if (cl_params.w <= 0.0 || hz_sun_dir.y < 0.02) {
		return 1.0;
	}
	vec3 p = wp + hz_sun_dir * ((cl_scales.z - wp.y) / max(hz_sun_dir.y, 0.08));
	vec3 q = p + vec3(cl_params.x, 0.0, cl_params.y) * t;
	float weather = texture(cl_weather, q.xz / cl_scales.x).r;
	vec4 s = texture(cl_shape, q / cl_scales.y);
	float fbm = s.g * 0.625 + s.b * 0.25 + s.a * 0.125;
	float base = clamp((s.r - (fbm - 1.0)) / max(2.0 - fbm, 1e-4), 0.0, 1.0);
	float cov = clamp(cl_params.z * mix(0.55, 1.35, weather), 0.0, 1.0);
	float d = clamp((base - (1.0 - cov)) / max(cov, 1e-4), 0.0, 1.0) * cov;
	return 1.0 - smoothstep(0.0, 0.12, d) * cl_params.w;
}

// Lambert diffuse and GGX specular factors (multiply by LIGHT_COLOR and visibility).
vec2 sun_brdf(vec3 n, vec3 l, vec3 v, float rough) {
	float ndl = clamp(dot(n, l), 0.0, 1.0);
	vec3 hv = normalize(v + l);
	float ndh = clamp(dot(n, hv), 0.0, 1.0);
	float ndv = clamp(dot(n, v), 1e-3, 1.0);
	float a = rough * rough;
	float a2 = a * a;
	float dd = ndh * ndh * (a2 - 1.0) + 1.0;
	float d = a2 / (PI * dd * dd);
	float k = a * 0.5;
	float g = 1.0 / ((ndl * (1.0 - k) + k) * (ndv * (1.0 - k) + k));
	float f = 0.03 + 0.97 * pow(1.0 - clamp(dot(v, hv), 0.0, 1.0), 5.0);
	// Capped: a glint on smooth water or paint can pass what the picture can hold
	// (65504). That is infinity, and glow and TAA make a bright block of it. Glow
	// ends far below the cap, so nothing looks different.
	return vec2(ndl / PI, min(d * g * 0.25 * f * ndl, 32.0));
}
