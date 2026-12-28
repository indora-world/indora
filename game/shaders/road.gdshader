// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley;

#include "res://shaders/horizon.gdshaderinc"

// A lived-in country road. UV.x: 0..1 across the ribbon (gravel shoulders at
// both sides, verge beyond), UV.y: metres along the road. Everything is placed
// procedurally in road space (metres), so it is stable and costs no textures:
//   - resurfaced sections of different age (dark and crisp .. bleached and cracked)
//   - polished wheel tracks, oil drips in the lane centre, skid marks
//   - open and sealed longitudinal / transverse cracks, alligator cracking zones
//   - repair patches with sealed seams, a few potholes and damp spots near the edges
//   - chipped, worn paint; crumbling asphalt edge with grit, leaves and drain grates
// Small height features bend the normal (cracks are grooves, seals and paint stand proud).

uniform sampler2D asphalt_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_rough : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gravel_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D gravel_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform sampler2D grass_col : source_color, filter_linear_mipmap, repeat_enable;
uniform float overgrown = 0.0;   // 1: the meadow creeps in over the shoulders (open country)
uniform vec3 paint : source_color = vec3(0.88, 0.88, 0.84);
uniform float width_m = 9.2;
uniform float asphalt_tile = 3.0;
// Junction mouths on this road: (s centre, side +1 right / -1 left, half length, on).
uniform vec4 junctions[16];
// A stretch rebuilt as a gravel road (s from x to y; y <= x: none), and up to
// four steel plates bridging cracks (their s; negative: none).
uniform vec4 gravel_span = vec4(-1.0);
uniform vec4 plates = vec4(-1.0);
uniform vec3 asphalt_tint : source_color = vec3(0.62, 0.62, 0.64);

const float EDGE = 3.5;        // asphalt half width
const float SECTION = 170.0;   // resurfacing section length

varying float v_sun;

uint pcg(uint v) {
	uint s = v * 747796405u + 2891336453u;
	uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
	return (w >> 22u) ^ w;
}

float hash(vec2 p, float salt) {
	ivec2 i = ivec2(floor(p));
	uint h = pcg(uint(i.x) + pcg(uint(i.y) + uint(salt) * 7919u));
	return float(h) * (1.0 / 4294967296.0);
}

// Smooth tiling noise; features ~0.1 texture units, so tn(p * 0.1 / L) has size L.
float tn(vec2 p) {
	return texture(noise_tex, p).r;
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i, 1.0), hash(i + vec2(1, 0), 1.0), f.x), mix(hash(i + vec2(0, 1), 1.0), hash(i + vec2(1, 1), 1.0), f.x), f.y);
}

// Anti-aliased thin line of half width w at distance d; returns coverage.
float aline(float d, float w) {
	float aa = max(fwidth(d), 1e-4);
	return (1.0 - smoothstep(w, w + aa, d)) * min(1.0, w * 2.0 / aa);
}

float box_sdf(vec2 p, vec2 b) {
	vec2 d = abs(p) - b;
	return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

// Distance (cell units) to the nearest Voronoi edge, approximate.
float voro_edge(vec2 p) {
	vec2 g = floor(p);
	vec2 f = fract(p);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 o = vec2(float(i), float(j));
			vec2 r = o + vec2(hash(g + o, 5.0), hash(g + o, 9.0)) * 0.8 + 0.1 - f;
			float d = dot(r, r);
			if (d < d1) {
				d2 = d1;
				d1 = d;
			} else if (d < d2) {
				d2 = d;
			}
		}
	}
	return (sqrt(d2) - sqrt(d1)) * 0.5;
}

void fragment() {
	float xm = (UV.x - 0.5) * width_m;   // metres from the centre line, + = right
	float s = UV.y;
	float ax = abs(xm);
	float side = xm >= 0.0 ? 1.0 : 0.0;
	float dist = length(VERTEX);
	float near = 1.0 - smoothstep(30.0, 110.0, dist);

	// --- Section age ---------------------------------------------------------
	float sec = floor(s / SECTION);
	float age = hash(vec2(sec, 3.0), 11.0);
	age = age < 0.22 ? 0.08 : 0.4 + 0.6 * age;
	float sec_t = s - sec * SECTION;
	float cracky = smoothstep(0.35, 0.95, age);

	vec2 uv_m = vec2(xm, s);
	vec3 tar = texture(asphalt_col, uv_m / asphalt_tile).rgb * asphalt_tint;
	vec3 tar_n = texture(asphalt_nrm, uv_m / asphalt_tile).rgb;
	// The scanned set is glossy (mean 0.52): dry, dusty asphalt is nearer 0.75,
	// otherwise the whole road looks wet against a low sun.
	float tar_r = 0.75 + (texture(asphalt_rough, uv_m / asphalt_tile).r - 0.52) * 0.9;
	tar *= mix(0.6, 1.32, age);
	tar = mix(tar, tar * vec3(1.05, 1.0, 0.93), age * 0.7);           // oxidised, a bit brown
	tar *= 0.8 + 0.4 * tn(vec2(xm * 0.012, s * 0.004));                 // large mottling
	tar *= 0.95 + 0.1 * tn(vec2(xm * 0.08 + 0.3, s * 0.05));

	// --- Wheel tracks, oil, skid marks ----------------------------------------
	float lane_c = (side * 2.0 - 1.0) * 1.75;
	float dl = abs(xm - lane_c);
	float track = exp(-pow((dl - 0.85) / 0.3, 2.0));
	float oil = exp(-pow(dl / 0.28, 2.0)) * smoothstep(0.35, 0.75, tn(vec2(xm * 0.03, s * 0.02 + 0.5)));
	tar *= 1.0 + 0.14 * track * age - 0.2 * oil;
	// Bleeding: dark glossy binder spots in the wheel tracks.
	float bleed = smoothstep(0.66, 0.76, tn(uv_m * vec2(0.05, 0.03) + 0.2)) * track;
	tar *= 1.0 - 0.35 * bleed;
	float rough_add = -0.1 * track * age - 0.1 * oil - 0.2 * bleed;

	float skid_cell = floor(s / 75.0);
	if (hash(vec2(skid_cell, side), 31.0) < 0.22) {
		float s0 = skid_cell * 75.0 + hash(vec2(skid_cell, side), 32.0) * 50.0;
		float len = 5.0 + hash(vec2(skid_cell, side), 33.0) * 12.0;
		float t = (s - s0) / len;
		if (t > 0.0 && t < 1.0) {
			float sk = aline(abs(dl - 0.78 - 0.08 * sin(t * 2.0)), 0.07) * smoothstep(0.0, 0.15, t) * (1.0 - t * 0.7);
			tar *= 1.0 - 0.45 * sk * (0.6 + 0.4 * tn(vec2(xm * 0.5, s * 0.3)));
			rough_add -= 0.2 * sk;
		}
	}

	// --- Cracks -----------------------------------------------------------------
	float crack = 0.0;
	float seal = 0.0;
	float ravel = 0.0;   // loosened, lighter aggregate along open cracks
	float jag = (tn(vec2(xm * 0.35, s * 0.35)) - 0.5) * 0.04;
	// Longitudinal: centre joint and outer wheel tracks, in segments.
	float wc = (tn(vec2(0.37, s * 0.006)) - 0.5) * 0.3;
	float segc = step(0.52 - 0.3 * cracky, tn(vec2(0.13, s * 0.0025)));
	float dc = abs(xm - wc + jag);
	if (hash(vec2(sec, 1.0), 40.0) < 0.65) {
		seal = max(seal, aline(dc, 0.03 + 0.01 * tn(vec2(1.0, s * 0.1))) * segc);
	} else {
		crack = max(crack, aline(dc, 0.006) * segc * cracky);
	}
	float wo = (side * 2.0 - 1.0) * (2.7 + (tn(vec2(0.77 + side, s * 0.007)) - 0.5) * 0.4);
	float sego = step(0.56 - 0.3 * cracky, tn(vec2(0.43 + side, s * 0.003)));
	crack = max(crack, aline(abs(xm - wo + jag), 0.007) * sego * cracky);
	ravel = max(ravel, aline(abs(xm - wo + jag), 0.045) * sego * cracky);

	// Transverse cracks every few metres, partly across the road, some sealed.
	float tc = floor(s / 9.0);
	if (hash(vec2(tc, 0.0), 41.0) < 0.35 + 0.55 * cracky) {
		float sc = tc * 9.0 + 1.0 + hash(vec2(tc, 0.0), 42.0) * 7.0;
		float wig = (tn(vec2(xm * 0.06, tc * 0.37)) - 0.5) * 0.7 + jag;
		float x0 = -EDGE + hash(vec2(tc, 1.0), 43.0) * 4.0;
		float x1 = x0 + 1.5 + hash(vec2(tc, 1.0), 44.0) * 6.0;
		float span = smoothstep(x0, x0 + 0.3, xm) * (1.0 - smoothstep(x1 - 0.3, x1, xm));
		float d = abs(s - sc - wig);
		if (hash(vec2(tc, 2.0), 45.0) < 0.45) {
			seal = max(seal, aline(d, 0.035) * span);
		} else {
			crack = max(crack, aline(d, 0.007 + 0.004 * cracky) * span);
			ravel = max(ravel, aline(d, 0.05) * span);
		}
	}
	// Transverse construction joint at section ends (always sealed).
	seal = max(seal, aline(min(sec_t, SECTION - sec_t), 0.035) * step(ax, EDGE));

	// Alligator cracking zones in old wheel tracks and near the edges.
	float zone = smoothstep(0.66, 0.74, tn(vec2(xm * 0.02 + 0.6, s * 0.006))) * cracky * max(track, smoothstep(2.6, 3.3, ax));
	if (zone > 0.01 && near > 0.0) {
		float e = voro_edge(uv_m * vec2(3.2, 2.6) + jag * 3.0);
		crack = max(crack, aline(e, 0.025) * zone);
		tar *= 1.0 - 0.06 * zone;
	}

	// --- Patches -------------------------------------------------------------
	float rpatch = 0.0;
	float patch_seam = 0.0;
	float paint_keep = 1.0;
	float pc = floor(s / 17.0);
	vec2 pid = vec2(pc, side);
	if (hash(pid, 51.0) < 0.1 + 0.6 * cracky) {
		float plen = 1.5 + hash(pid, 52.0) * 7.0;
		float ps = pc * 17.0 + 1.0 + hash(pid, 53.0) * (15.0 - plen);
		float pw = 0.8 + hash(pid, 54.0) * 2.4;
		float px = 0.2 + hash(pid, 55.0) * (EDGE - pw - 0.1);
		vec2 centre = vec2((side * 2.0 - 1.0) * (px + pw * 0.5), ps + plen * 0.5);
		vec2 q = uv_m - centre;
		float pwob = (tn(uv_m * 0.06) - 0.5) * 0.06;
		float sd = box_sdf(q, vec2(pw * 0.5, plen * 0.5)) + pwob;
		rpatch = 1.0 - smoothstep(-0.005, 0.005, sd);
		patch_seam = aline(abs(sd), 0.022);
		if (hash(pid, 56.0) < 0.6) {
			paint_keep = 1.0 - rpatch;     // the line was not repainted over the rpatch
		}
		float pshade = hash(pid, 57.0) < 0.7 ? 0.68 : 1.12;
		tar = mix(tar, tar * pshade * (0.95 + 0.1 * tn(uv_m * 0.3)), rpatch);
		crack *= 1.0 - rpatch;
		rough_add += rpatch * (pshade < 1.0 ? -0.05 : 0.04);
	}

	// --- Potholes (near the edges only) --------------------------------------
	float hole = 0.0;
	float hc = floor(s / 64.0);
	vec2 hid = vec2(hc, side);
	if (hash(hid, 61.0) < 0.3) {
		vec2 hcen = vec2((side * 2.0 - 1.0) * (2.75 + hash(hid, 62.0) * 0.6), hc * 64.0 + 4.0 + hash(hid, 63.0) * 56.0);
		float hr = 0.14 + hash(hid, 64.0) * 0.22;
		vec2 q = uv_m - hcen;
		float a = atan(q.y, q.x);
		float rr = hr * (0.8 + 0.35 * tn(vec2(a * 0.08 + hc, hr)));
		hole = 1.0 - smoothstep(rr - 0.03, rr, length(q * vec2(1.0, 0.8)));
	}

	// --- Edge: crumbling asphalt, grit, leaves --------------------------------
	float edge_pos = EDGE + 0.04 + (tn(vec2(0.5 + side, s * 0.02)) - 0.5) * 0.22 + (tn(vec2(1.5 + side, s * 0.25)) - 0.5) * 0.08;
	// Junction mouths: the asphalt flares out over the shoulder into the side road.
	float mouth = 0.0;
	for (int i = 0; i < 16; i++) {
		vec4 jn = junctions[i];
		if (jn.w > 0.5 && sign(xm) == jn.y) {
			float ds = abs(s - jn.x);
			mouth = max(mouth, 1.0 - smoothstep(EDGE - 0.2, EDGE + 2.6, ds));
		}
	}
	edge_pos += mouth * 3.0;
	float chunk = smoothstep(0.58, 0.78, vnoise(uv_m * vec2(3.0, 2.2))) * 0.13 * smoothstep(edge_pos - 0.4, edge_pos - 0.2, ax);
	float in_road = 1.0 - smoothstep(edge_pos - chunk - 0.015, edge_pos - chunk + 0.015, ax);

	vec3 grv = texture(gravel_col, uv_m / 1.5).rgb;
	vec3 grv_n = texture(gravel_nrm, uv_m / 1.5).rgb;
	float grit = smoothstep(edge_pos - 0.7, edge_pos, ax) * (0.4 + 0.6 * tn(uv_m * vec2(0.4, 0.1)));
	tar = mix(tar, tar * vec3(0.95, 0.88, 0.76) * 1.08, grit * 0.55);

	vec3 c = mix(grv, tar, in_road);
	vec3 nm = mix(grv_n, tar_n, in_road);
	float rough = mix(0.95, tar_r + rough_add, in_road);

	// Crack and seal colours.
	c = mix(c, c * vec3(1.12, 1.1, 1.05), ravel * (1.0 - rpatch) * in_road * 0.6);
	c = mix(c, c * 0.3, crack * in_road);
	c = mix(c, vec3(0.025, 0.025, 0.028), seal * 0.85 * in_road);
	rough = mix(rough, 0.32, seal * in_road);
	c = mix(c, vec3(0.03), patch_seam * 0.7 * in_road);
	rough = mix(rough, 0.4, patch_seam * in_road);

	// Pothole: dark broken bed with grit; some hold water.
	vec3 hole_c = grv * 0.45;
	c = mix(c, hole_c, hole);
	rough = mix(rough, 0.9, hole);

	// --- Paint ---------------------------------------------------------------
	float wob = (tn(vec2(0.9, s * 0.01)) - 0.5) * 0.05;
	float edge_line = aline(abs(ax - 3.3 - wob), 0.06);
	for (int i = 0; i < 16; i++) {
		vec4 jn = junctions[i];
		if (jn.w > 0.5 && sign(xm) == jn.y) {
			// The edge line stops where a side road joins.
			edge_line *= smoothstep(jn.z - 0.3, jn.z, abs(s - jn.x));
		}
	}
	float ph = fract((s + 1.3) / 9.0);
	float dash_end = 0.333 + (hash(vec2(floor((s + 1.3) / 9.0), 0.0), 81.0) - 0.5) * 0.012;
	float dash = smoothstep(0.0, 0.004, ph) * (1.0 - smoothstep(dash_end - 0.004, dash_end, ph));
	float centre_l = aline(abs(xm - wob * 0.4), 0.06) * dash;
	float lines = max(edge_line, centre_l) * paint_keep * (1.0 - hole);
	// Worn off grain by grain: thin and speckled where wheels cross, not cut out in blobs.
	float wear_th = mix(0.08, 0.46, age) + track * 0.2;
	float grain = vnoise(uv_m * 24.0) * 0.2 + vnoise(uv_m * vec2(75.0, 60.0)) * 0.35 * near + 0.175 * (1.0 - near);
	float chips = 1.0 - smoothstep(wear_th - 0.09, wear_th + 0.09, grain + tn(uv_m * vec2(0.5, 0.08)) * 0.45);
	float paint_w = lines * (1.0 - chips * mix(0.5, 1.0, near)) * in_road;
	vec3 paint_c = paint * mix(1.0, 0.82, age) * (0.92 + 0.08 * tn(uv_m * 0.2));
	c = mix(c, paint_c, paint_w * mix(0.75, 0.97, 1.0 - age));

	// --- Leaves and debris near the edges ------------------------------------
	vec2 lc = floor(uv_m / 0.14);
	float lh = hash(lc, 91.0);
	float leaf_zone = smoothstep(2.6, 3.4, ax) * (0.3 + 0.7 * tn(uv_m * vec2(0.3, 0.02)));
	if (lh < 0.025 * leaf_zone && near > 0.0) {
		vec2 f = fract(uv_m / 0.14) - 0.5 - (vec2(hash(lc, 92.0), hash(lc, 93.0)) - 0.5) * 0.4;
		float ang = hash(lc, 94.0) * 6.283;
		vec2 r = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang))) * f;
		float leaf = 1.0 - smoothstep(0.85, 1.0, length(r * vec2(3.2, 5.5)));
		vec3 lcol = mix(vec3(0.36, 0.22, 0.08), vec3(0.62, 0.45, 0.12), hash(lc, 95.0));
		c = mix(c, lcol, leaf * near);
		rough = mix(rough, 0.75, leaf * near);
	}

#ifndef GFX_LEAN
	// --- Weeds: green in the cracks near the edge, and small tufts at the asphalt's rim,
	// more on old surfaces. Only close up, or the speckle would crawl. -------------------
	vec2 weed_cell = floor(uv_m / 0.24);
	vec2 weed_f = (fract(uv_m / 0.24) - 0.5 - (vec2(hash(weed_cell, 97.0), hash(weed_cell, 98.0)) - 0.5) * 0.35) * vec2(1.0, 1.5);
	float weed_rim = smoothstep(edge_pos - 0.6, edge_pos - 0.12, ax) * in_road;
	float weed_tuft = (1.0 - smoothstep(0.12, 0.34, length(weed_f))) * step(hash(weed_cell, 99.0), 0.12 + 0.4 * age) * weed_rim * near;
	float weed_crack = crack * smoothstep(0.1, 0.5, age) * smoothstep(edge_pos - 1.6, edge_pos - 0.5, ax) * in_road * near;
	vec3 weed_col = vec3(0.15, 0.21, 0.06) * (0.7 + 0.7 * tn(uv_m * 2.3));
	c = mix(c, weed_col, max(weed_tuft * 0.85, weed_crack * 0.6));
	rough = mix(rough, 0.92, max(weed_tuft, weed_crack));
#endif

	// --- Drain grates (alternating sides, every 90 m) ------------------------
	float gc = floor(s / 90.0);
	float gside = mod(gc, 2.0) * 2.0 - 1.0;
	vec2 gq = uv_m - vec2(gside * 3.18, gc * 90.0 + 45.0);
	float grate = 1.0 - smoothstep(-0.005, 0.005, box_sdf(gq, vec2(0.17, 0.26)));
	float frame = grate * (1.0 - (1.0 - smoothstep(-0.005, 0.005, box_sdf(gq, vec2(0.14, 0.23)))));
	float bars = grate * (1.0 - frame) * step(0.45, fract(gq.y * 22.0));
	c = mix(c, vec3(0.05, 0.05, 0.05), grate);
	c = mix(c, vec3(0.16, 0.15, 0.14), max(frame, bars));
	rough = mix(rough, 0.45, grate);

	// --- Damp spots / puddles in low edge spots and some potholes -------------
	float damp = smoothstep(0.86, 0.93, tn(vec2(xm * 0.03 + 0.7, s * 0.008))) * smoothstep(2.6, 3.3, ax);
	damp = max(damp, hole * step(0.5, hash(hid, 65.0)));
	c *= mix(1.0, 0.5, damp);
	rough = mix(rough, 0.16, damp);

	// Verge beyond the gravel shoulder: darker, earthier, so it meets the grass softly.
	float verge = (smoothstep(0.0, -0.12, UV.x) + smoothstep(1.0, 1.12, UV.x)) * (1.0 - mouth);
	c = mix(c, grv * vec3(0.62, 0.58, 0.48), verge * 0.8);
	// The meadow creeps in over the gravel: soil first, then moss and grass, in tongues
	// and islands, so the shoulder has no ruled outer edge.
	float creep = ax - width_m * 0.5 + 0.35 + (tn(vec2(side + 0.3, s * 0.035)) - 0.5) * 1.5 + (tn(uv_m * 0.16) - 0.5) * 1.1;
	float open = (1.0 - mouth) * (1.0 - in_road) * overgrown;
	float soil = smoothstep(-0.45, 0.05, creep) * open;
	float moss = smoothstep(-0.12, 0.12, creep + (tn(uv_m * 0.9) - 0.5) * 0.5) * open;
	c = mix(c, grv * vec3(0.56, 0.48, 0.34), soil * 0.75);
	c = mix(c, texture(grass_col, uv_m / 2.3).rgb * vec3(0.74, 0.72, 0.5), moss * 0.9);
	rough = mix(rough, 1.0, soil);

	// --- Gravel section: the asphalt ends raggedly, dark lava grit beyond ------
	float gspan = 0.0;
	if (gravel_span.y > gravel_span.x) {
		float rag = (tn(vec2(xm * 0.25, 7.0)) - 0.5) * 3.0;
		gspan = smoothstep(gravel_span.x - 0.4, gravel_span.x + 0.4, s + rag) * (1.0 - smoothstep(gravel_span.y - 0.4, gravel_span.y + 0.4, s - rag));
		vec3 dirt = texture(gravel_col, uv_m / 2.2).rgb * vec3(0.5, 0.48, 0.47);
		dirt *= 0.85 + 0.3 * tn(uv_m * vec2(0.2, 0.05));
		dirt *= 1.0 + 0.16 * track;     // packed smooth in the wheel tracks
		dirt = mix(dirt, dirt * 0.7, smoothstep(3.6, 4.6, ax));   // loose ridges at the sides
		c = mix(c, dirt, gspan);
		rough = mix(rough, 0.96, gspan);
		paint_w *= 1.0 - gspan;
		damp *= 1.0 - gspan;
		nm = mix(nm, grv_n, gspan);
	}
	// --- Steel plates over the cracks -----------------------------------------
	float plate = 0.0;
	float plate_rim = 0.0;
	for (int i = 0; i < 4; i++) {
		float ps = plates[i];
		if (ps >= 0.0) {
			vec2 q = vec2(xm, s - ps);
			float sd = box_sdf(q, vec2(EDGE - 0.25, 1.25));
			plate = max(plate, 1.0 - smoothstep(-0.006, 0.006, sd));
			plate_rim = max(plate_rim, aline(abs(sd), 0.03));
		}
	}
	if (plate > 0.0) {
		// Diamond tread: little raised lozenges in a herringbone.
		vec2 dq = uv_m * 9.0;
		vec2 cell = floor(dq);
		vec2 f = fract(dq) - 0.5;
		float ang = mod(cell.x + cell.y, 2.0) < 1.0 ? 0.785 : -0.785;
		vec2 r = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang))) * f;
		float lz = 1.0 - smoothstep(0.8, 1.0, length(r * vec2(2.4, 7.0)));
		vec3 steel = vec3(0.3, 0.3, 0.31) * (0.85 + 0.3 * tn(uv_m * 0.7));
		steel = mix(steel, vec3(0.36, 0.2, 0.1), smoothstep(0.6, 0.85, tn(uv_m * 0.9 + 3.0)) * 0.6);   // rust
		steel *= 1.0 + 0.25 * lz;
		steel = mix(steel, vec3(0.05), plate_rim * 0.6);
		c = mix(c, steel, plate);
		rough = mix(rough, mix(0.5, 0.3, lz), plate);
		paint_w *= 1.0 - plate;
		nm = mix(nm, vec3(0.5, 0.5, 1.0), plate);
		METALLIC = 0.7 * plate;
	}

	// Rain: wet asphalt is darker and glossy; in the dips water stands and mirrors the sky.
	if (wetness > 0.001) {
		float take = mix(0.7, 1.0, in_road);
		c = wet_albedo(c, take);
		rough = wet_rough(rough, take, mix(0.35, 0.12, in_road));
#ifndef GFX_LEAN
		float flat_k = smoothstep(0.985, 0.997, (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y);
		float level = mix(0.26, 0.4, smoothstep(0.35, 1.0, wetness));
		float pud = (1.0 - smoothstep(level - 0.04, level, tn(uv_m * 0.13))) * flat_k * in_road * near;
		c *= 1.0 - 0.45 * pud;
		rough = mix(rough, 0.03, pud);
		nm = mix(nm, vec3(0.5, 0.5, 1.0), pud);
		nm.xy += rain_rings(uv_m, TIME) * pud;
#endif
	}
	ALBEDO = c;
	// Far away the fine relief is filtered out: what was grain and grit becomes
	// roughness (keeps the lanes from turning into a mirror at grazing angles).
	float far_r = smoothstep(15.0, 120.0, -VERTEX.z) * (1.0 - damp) * (1.0 - 0.6 * wetness * in_road);
	rough = mix(rough, max(rough, 0.78), far_r);
	ROUGHNESS = clamp(mix(rough, 0.6, paint_w), 0.03, 1.0);
	SPECULAR = 0.4;
	NORMAL_MAP = mix(mix(nm, vec3(0.5, 0.5, 1.0), max(paint_w * 0.7, damp)), vec3(0.5, 0.5, 1.0), max(grate, hole * 0.5));

	// Micro relief: grooves, proud seals and paint, sunken holes and patches.
	float h = (-0.006 * crack + 0.0018 * seal + 0.0012 * paint_w - 0.035 * hole + 0.0025 * patch_seam
		+ 0.002 * rpatch - 0.004 * grate - 0.012 * (1.0 - in_road)) * near * (1.0 - gspan)
		+ (0.012 * (tn(uv_m * 1.7) - 0.5) * gspan + 0.03 * plate - 0.02 * plate_rim) * near;
	vec3 dpdx = dFdx(VERTEX);
	vec3 dpdy = dFdy(VERTEX);
	vec3 r1 = cross(dpdy, NORMAL);
	vec3 r2 = cross(NORMAL, dpdx);
	float det = dot(dpdx, r1);
	vec3 grad = sign(det) * (dFdx(h) * r1 + dFdy(h) * r2);
	NORMAL = normalize(abs(det) * NORMAL - grad);

	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_sun = hz_sun(wp, 0.018) * cloud_shadow(wp, TIME);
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
