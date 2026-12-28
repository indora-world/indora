// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode cull_back, diffuse_burley;

#include "res://shaders/horizon.gdshaderinc"
#include "res://shaders/gfx.gdshaderinc"

// Alpine lake, drawn opaque so screen-space reflections (mountains, sky, shore)
// work on it; the reflection probe fills in what is off screen. Water depth comes
// from the terrain height map (gt_height) instead of the depth buffer: turquoise
// over the shallow shelf, dark green-blue in the deep, foam along the waterline.
// Sun glints respect the terrain horizon and cloud shadows.

global uniform sampler2D gt_height;
global uniform vec4 gt_params;   // x: world size, y: texels per side
global uniform float screen_mirror;   // 1 with screen space reflections (Quality.apply)

uniform vec3 shallow_col : source_color = vec3(0.32, 0.64, 0.6);
uniform vec3 deep_col : source_color = vec3(0.05, 0.27, 0.36);
uniform vec3 foam_col : source_color = vec3(0.90, 0.93, 0.92);
uniform float absorption = 0.28;   // per metre of depth
uniform float reflect_k = 1.0;     // < 1: less sky in it (small hot pools keep their colour)
uniform float magic = 0.0;         // enchanted realm: glowing shallows and drifting sparkles
uniform vec3 magic_col : source_color = vec3(0.4, 1.0, 0.85);
uniform sampler2D normal_a : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_b : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;

varying vec3 w_pos;
varying float v_sun;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv = w_pos.xz;
	float dist = length(VERTEX);
	vec3 na = texture(normal_a, uv * 0.021 + TIME * vec2(0.007, 0.004)).rgb;
	vec3 nb = texture(normal_b, uv * 0.067 - TIME * vec2(0.006, 0.011)).rgb;
	vec3 nc = texture(normal_a, uv * 0.0042 + TIME * vec2(-0.0015, 0.001)).rgb;   // swell
	// Wind comes in gusts: the swell map, taken very large, says where the surface is
	// ruffled and where it lies calm and mirrors the mountains.
	float gust = smoothstep(0.34, 0.66, nc.r + 0.12 * (nb.r - 0.5));
	vec3 nmap = normalize(mix(mix(na, nb, 0.45), nc, 0.35));
#ifndef GFX_LEAN
	// Close to the camera: fine ripples, which also give the sun its small glints.
	float near_k = 1.0 - smoothstep(6.0, 38.0, dist);
	if (near_k > 0.0) {
		vec3 nd = texture(normal_b, uv * 0.2 + vec2(TIME * 0.04, -TIME * 0.026)).rgb;
		vec3 ne = texture(normal_a, uv * 0.34 - vec2(TIME * 0.028, TIME * 0.045)).rgb;
		vec3 fine = normalize(mix(nd, ne, 0.5));
		nmap = vec3(nmap.xy + (fine.xy - 0.5) * near_k * (0.12 + 0.28 * gust), nmap.z);
	}
#endif
#ifndef GFX_LEAN
	// Rain: rings spread from every drop, near the camera.
	if (rain > 0.01) {
		nmap.xy += rain_rings(uv, TIME) * (1.0 - smoothstep(25.0, 80.0, dist));
	}
#endif
	// Calmer in the distance: crisper reflections of the mountains.
	NORMAL_MAP = mix(nmap, vec3(0.5, 0.5, 1.0), smoothstep(60.0, 900.0, dist) * 0.65);
	NORMAL_MAP_DEPTH = mix(0.22, 0.62, gust);

	vec2 tuv = (w_pos.xz + gt_params.x * 0.5) / gt_params.x;
	float bed = textureLod(gt_height, tuv, 0.0).r;
	if (tuv.x < 0.0 || tuv.y < 0.0 || tuv.x > 1.0 || tuv.y > 1.0) {
		bed = -80.0;   // open sea beyond the map
	}
	float depth = max(w_pos.y - bed, 0.0);
	// Looking down into shallow water shows more of the bed than at grazing angles.
	float view_k = mix(2.5, 1.0, clamp(abs((INV_VIEW_MATRIX * vec4(normalize(VERTEX), 0.0)).y) * 2.0, 0.0, 1.0));
	float t = 1.0 - exp(-depth * absorption * view_k);
	// Little waves run up the shore and back: the foam line moves with them, and a
	// thinner line a little way out marks where the last one broke.
	float lap = 0.5 + 0.5 * sin(TIME * 0.8 + nb.g * 7.0 + w_pos.x * 0.05);
	// Far away both lines are thinner than a pixel: as wide as a pixel and paler
	// instead, or they break up into dots that come and go.
	float px = fwidth(w_pos.y - bed);
	float line_a = 0.1 + 0.26 * lap;
	float line_b = 0.05 + 0.06 * lap;
	float foam = (1.0 - smoothstep(0.0, max(line_a, px), depth)) * min(line_a / max(px, 0.001), 1.0) * smoothstep(0.42, 0.6, nb.r);
	foam = max(foam, (1.0 - smoothstep(0.0, max(line_b, px), depth)) * min(line_b / max(px, 0.001), 1.0) * 0.8);
	foam = max(foam, (1.0 - smoothstep(0.0, 0.05, abs(depth - 0.4 - 0.3 * lap))) * 0.4 * smoothstep(0.5, 0.65, na.r)
		* (1.0 - smoothstep(60.0, 250.0, dist)));
	// The bright net the sun throws on the bed through the ripples.
	float caustic = 0.0;
#ifndef GFX_LEAN
	vec2 cu = uv * 0.33;
	vec2 cu_x = dFdx(cu);   // taken outside the branch: inside it they are undefined at its edge
	vec2 cu_y = dFdy(cu);
	if (t < 0.8 && dist < 60.0) {
		float c1 = textureGrad(normal_b, cu + vec2(TIME * 0.03, TIME * 0.02), cu_x, cu_y).r;
		float c2 = textureGrad(normal_b, cu * 1.37 - vec2(TIME * 0.025, -TIME * 0.03), cu_x * 1.37, cu_y * 1.37).g;
		float net = pow(clamp(1.0 - abs(c1 - c2) * 4.0, 0.0, 1.0), 6.0);
		caustic = net * (1.0 - t) * (1.0 - smoothstep(0.4, 0.8, t)) * (1.0 - smoothstep(12.0, 60.0, dist)) * smoothstep(0.1, 0.5, depth)
			* smoothstep(0.02, 0.3, hz_sun_elev);
	}
#endif

	vec3 body = mix(shallow_col * 0.6, deep_col, t);
	// Light that went through the back of a ripple: brighter, greener faces.
	body += shallow_col * 0.05 * gust * smoothstep(0.5, 0.75, nb.r) * t;
	// Water reflects strongly at grazing angles; the engine's dielectric response is
	// too weak for a mirror-like lake, so blend towards a white "metal" by Fresnel.
	// Far away a pixel covers many ripples, and the eye sees mostly the faces turned
	// towards it: the mean angle never gets as flat as the surface itself.
	float tilt = mix(0.02, 0.15, smoothstep(30.0, 500.0, dist) * (0.4 + 0.6 * gust));
	float fres = pow(1.0 - clamp(max(dot(NORMAL, VIEW), tilt), 0.0, 1.0), 5.0);
	float refl = clamp(0.02 + fres * 0.9, 0.0, 0.66) * (1.0 - foam) * reflect_k;
	// The share of "metal" is chosen so that only the water's own colour scatters light:
	// a mirror tint left in the diffuse part turns the whole lake milky.
	vec3 scatter = mix(body, foam_col, foam * 0.8) * (1.0 - refl);
	vec3 mirror = vec3(0.88, 0.93, 0.96) * refl;
	ALBEDO = scatter + mirror;
	EMISSION = vec3(0.55, 0.78, 0.68) * caustic * 0.35;
	if (magic > 0.0) {
		// Light from below over the shallow shelf, and sparkles that drift and wink.
		float shelf = (1.0 - t) * (1.0 - smoothstep(60.0, 400.0, dist));
		vec2 sc = floor(uv * 0.9 + TIME * vec2(0.05, 0.03));
		float sh = fract(sin(dot(sc, vec2(12.9898, 78.233))) * 43758.5453);
		vec2 sf = fract(uv * 0.9 + TIME * vec2(0.05, 0.03)) - 0.5;
		float spark = step(0.965, sh) * (1.0 - smoothstep(0.02, 0.07, length(sf))) * (0.5 + 0.5 * sin(TIME * 3.0 + sh * 40.0));
		spark *= 1.0 - smoothstep(30.0, 160.0, dist);
		EMISSION += magic_col * (shelf * 0.22 + spark * 3.0) * magic;
	}
	// Far away a pixel covers many ripples and mirrors all they face. Mirroring just
	// one of them, another one every frame, makes the whole lake flicker. Screen space
	// reflections need most of it; without them a quarter has the same effect.
	float spread = smoothstep(40.0, 700.0, dist) * mix(0.05, 0.2, screen_mirror);
	ROUGHNESS = mix(0.02 + spread, 0.55, foam);
	METALLIC = dot(mirror, vec3(1.0)) / max(dot(ALBEDO, vec3(1.0)), 0.001);
	SPECULAR = 0.5;

	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_sun = hz_sun(wp, 0.01) * cloud_shadow(wp, TIME);
}

void light() {
	float vis = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= v_sun;
	}
	vec2 b = sun_brdf(NORMAL, LIGHT, VIEW, max(ROUGHNESS, 0.04));
	DIFFUSE_LIGHT += b.x * vis * LIGHT_COLOR;
	SPECULAR_LIGHT += b.y * vis * LIGHT_COLOR * 2.0;
}
