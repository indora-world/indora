// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley;

#include "res://shaders/horizon.gdshaderinc"

// Town houses, the fish factory and the power plant, all from procedural boxes.
// COLOR: the wall or roof colour; a: 0.5 + for corrugated iron cladding, the rest
// a per-building seed (a = iron * 0.5 + seed * 0.49).
// UV: metres (x along the wall from its middle, y up from the ground).
// UV2.x: part + 10 x storeys. Parts: 0 roof, 1 wall, 2 front wall (with the
// door), 3 roof underside, 4 industrial wall (high window band), 5 industrial
// front (roller doors). UV2.y: the wall's length.
// Windows, frames, doors and the cladding's ribs are all drawn here.

uniform float warm_windows = 0.12;   // share of windows with a warm light behind the curtain

varying float v_sun;
varying vec3 w_pos;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float box(vec2 p, vec2 b) {
	vec2 d = abs(p) - b;
	return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float part = mod(UV2.x + 0.01, 10.0);
	float storeys = floor((UV2.x + 0.01) / 10.0);
	float len = UV2.y;
	vec2 m = UV;
	vec3 c = COLOR.rgb;
	float iron = step(0.5, COLOR.a);
	float seed = clamp((COLOR.a - 0.5 * iron) / 0.49, 0.0, 1.0);
	float rough = 0.8;
	float h = 0.0;             // relief for the normal, metres
	vec3 emit = vec3(0.0);
	float aa = max(fwidth(m.x), 1e-4);
	float ribs_on = 1.0 - smoothstep(0.012, 0.035, aa);
	float grain_on = 1.0 - smoothstep(0.004, 0.012, aa);   // a grain cell is 2 cm: only where pixels are smaller

	if (part < 0.5 || (part > 2.5 && part < 3.5)) {
		// Roof: corrugated sheets running down the slope, seams every ~0.9 m, a bit weathered.
		float rib = sin(m.x * 6.2832 / 0.15);
		h += 0.012 * rib * ribs_on;
		c *= 0.93 + 0.07 * rib * ribs_on;
		c *= 0.9 + 0.15 * vnoise(m * vec2(0.6, 0.25) + seed * 17.0);
		c = mix(c, c * vec3(0.8, 0.7, 0.6), smoothstep(0.65, 0.9, vnoise(m * 0.4 + 3.0)) * 0.35);   // rust and soot
		rough = 0.55;
		if (part > 2.5) {
			c *= 0.45;   // underside of the eaves: in shade
		}
	} else {
		bool industrial = part > 3.5;
		if (iron > 0.5) {
			// Corrugated iron: vertical ribs every 7.6 cm.
			float rib = sin(m.x * 6.2832 / 0.076);
			h += 0.008 * rib * ribs_on;
			c *= 0.95 + 0.05 * rib * ribs_on;
			rough = 0.6;
		} else {
			// Render: damp patches, faint stains and streaks below the eaves, a fine grain,
			// darker towards the corners where dust and rain gather.
			c *= 0.9 + 0.14 * vnoise(m * vec2(0.5, 0.35) + seed * 13.0);
			c = mix(c, c * vec3(0.86, 0.89, 0.84), 0.5 * smoothstep(0.55, 0.85, vnoise(m * vec2(1.6, 0.9) + seed * 7.0)));
			c *= 0.94 + 0.08 * vnoise(m * vec2(0.8, 0.3) + seed * 9.0);
			c *= 1.0 - 0.06 * smoothstep(0.6, 0.9, vnoise(vec2(m.x * 2.0, m.y * 0.15) + seed * 5.0));
			c *= 1.0 - 0.12 * (1.0 - smoothstep(0.0, 0.5, len * 0.5 - abs(m.x)));
			float grain = hash(floor(m * 45.0));
			c *= 1.0 + (grain - 0.5) * 0.07 * grain_on;
			h += 0.0012 * (grain - 0.5) * grain_on;
		}
		// Plinth.
		float plinth = 1.0 - step(0.42, m.y);
		c = mix(c, vec3(0.46, 0.45, 0.43) * (0.78 + 0.3 * vnoise(m * 3.0)), plinth);
		// Splashed earth and algae on the wall above it, higher in places.
		float splash = step(0.42, m.y) * (1.0 - smoothstep(0.42, 1.0 + 0.7 * vnoise(vec2(m.x * 1.7, 3.0) + seed * 5.0), m.y));
		c = mix(c, c * vec3(0.55, 0.5, 0.43), splash * 0.6 * (0.5 + 0.5 * vnoise(m * vec2(7.0, 9.0))));
		c = mix(c, vec3(0.2, 0.28, 0.12), splash * smoothstep(0.65, 0.92, vnoise(m * vec2(2.5, 4.0) + seed * 3.0)) * 0.3);
		// Tangent frame from the wall's own metres, to look into the rooms (below).
		vec3 dp1 = dFdx(VERTEX);
		vec3 dp2 = dFdy(VERTEX);
		vec2 du1 = dFdx(UV);
		vec2 du2 = dFdy(UV);
		vec3 dp2p = cross(dp2, NORMAL);
		vec3 dp1p = cross(NORMAL, dp1);
		vec3 tx = dp2p * du1.x + dp1p * du2.x;
		vec3 ty = dp2p * du1.y + dp1p * du2.y;
		float tinv = inversesqrt(max(max(dot(tx, tx), dot(ty, ty)), 1e-12));
		tx *= tinv;
		ty *= tinv;

		vec2 win_half = vec2(0.6, 0.6);
		float fl = floor((m.y - 0.4) / 2.8);
		float yy = (m.y - 0.4) - fl * 2.8 - 1.45;        // from the window's middle
		float bay = 3.0;
		float cell = floor(m.x / bay + 0.5);
		float xx = m.x - cell * bay;
		float in_wall = step(abs(cell * bay), len * 0.5 - 1.1);
		float has = in_wall * step(fl, storeys - 1.0) * step(0.0, fl) * step(0.18, hash(vec2(cell + seed * 31.0, fl + part * 7.0)));
		if (industrial) {
			// High band of small windows.
			win_half = vec2(0.5, 0.35);
			bay = 2.4;
			cell = floor(m.x / bay + 0.5);
			xx = m.x - cell * bay;
			yy = m.y - 6.0;
			has = step(abs(cell * bay), len * 0.5 - 0.9);
		}
		// The door (front walls): off-centre, sometimes a coloured one.
		if (part > 1.5 && part < 2.5) {
			vec2 dq = vec2(m.x + len * 0.22, m.y - 1.45);
			float door = 1.0 - step(0.0, box(dq, vec2(0.5, 1.05)));
			float dframe = (1.0 - step(0.0, box(dq, vec2(0.58, 1.12)))) - door;
			vec3 dc = seed < 0.5 ? vec3(0.22, 0.15, 0.1) : (seed < 0.75 ? vec3(0.55, 0.12, 0.1) : vec3(0.15, 0.25, 0.4));
			c = mix(c, vec3(0.92), dframe);
			c = mix(c, dc, door);
			rough = mix(rough, 0.5, door);
			has *= step(1.0, abs(m.x + len * 0.22) - 0.6);   // no window over the door
		}
		if (part > 4.5) {
			// Roller doors on the industrial front.
			float rx = abs(abs(m.x) - len * 0.24);
			float roll = (1.0 - step(2.1, rx)) * (1.0 - step(4.6, m.y)) * step(0.42, m.y);
			c = mix(c, vec3(0.72, 0.73, 0.72) * (0.9 + 0.1 * sin(m.y * 6.2832 / 0.12)), roll);
			has *= 1.0 - roll;
		}
		vec2 wq = vec2(xx, yy);
		float d_out = box(wq, win_half + 0.07);
		float d_in = box(wq, win_half);
		float wseed = hash(vec2(cell * 3.1 + seed * 50.0, fl * 1.7 + part));
		// Cross bars: a middle post in every window, a transom in some.
		float bars = step(abs(wq.x), 0.022) + step(0.4, hash(vec2(cell + 5.0, fl + seed * 3.0))) * step(abs(wq.y - 0.18), 0.02);
		float frame = (1.0 - step(0.0, d_out)) * step(0.0, d_in) * has;
		float glass = (1.0 - step(0.0, d_in)) * has * (1.0 - clamp(bars, 0.0, 1.0));
		frame = max(frame, (1.0 - step(0.0, d_in)) * has * clamp(bars, 0.0, 1.0));
		float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
		vec3 gl = mix(vec3(0.05, 0.065, 0.08), vec3(0.5, 0.55, 0.6), 0.25 + 0.6 * fres);
#ifndef GFX_LEAN
		// A room behind the glass, seen at its true angle: back wall, side walls, floor
		// and ceiling of a box 2.9 m wide. Only close up and only where the floor detail
		// is on (High and Ultra); beyond that the plain dark glass reads the same.
		if (glass > 0.5 && floor_detail > 0.5 && length(VERTEX) < 60.0) {
			vec3 e = vec3(dot(VIEW, tx), dot(VIEW, ty), dot(VIEW, NORMAL));
			if (e.z > 0.05) {
				vec3 r = -e;
				float depth = 2.4 + 1.4 * hash(vec2(cell + 11.0, fl + seed * 5.0));
				float t_back = -depth / r.z;
				float t_side = (r.x > 0.0 ? 1.45 - xx : -1.45 - xx) / r.x;
				float t_vert = (r.y > 0.0 ? 1.75 - yy : -1.05 - yy) / r.y;
				float t = min(t_back, min(t_side, t_vert));
				vec3 hit = vec3(xx, yy, 0.0) + r * t;
				float rs = hash(vec2(cell * 1.3 + 2.0, fl * 2.9 + seed * 9.0));
				vec3 wallc = mix(vec3(0.62, 0.58, 0.5), vec3(0.45, 0.5, 0.56), rs);
				vec3 room;
				if (t == t_back) {
					room = wallc * (0.8 + 0.2 * vnoise(hit.xy * 3.0));
					// something hanging on it, and a lamp shade in some rooms
					room *= 1.0 - 0.5 * (1.0 - step(0.0, box(hit.xy - vec2(0.5 - rs, 0.35), vec2(0.35, 0.28)))) * step(0.5, rs);
				} else if (t == t_vert) {
					room = r.y > 0.0 ? vec3(0.8, 0.79, 0.76) : vec3(0.34, 0.24, 0.15) * (0.7 + 0.3 * step(0.5, fract(hit.x * 7.0 + hit.z * 0.5)));
				} else {
					room = wallc * 0.65;
				}
				// Daylight reaches the room from this window only: dark further in.
				float lit = exp(-0.28 * -hit.z) * (0.3 + 0.4 * hash(vec2(cell * 5.0, fl + seed * 2.0)));
				gl = mix(room * lit, vec3(0.5, 0.55, 0.6), 0.15 + 0.5 * fres);
			}
		}
#endif
		// Reveal: the glass sits back in the wall, so the top and the sides are shaded.
		vec2 wn = wq / win_half;
		gl *= 1.0 - 0.45 * smoothstep(0.55, 1.0, wn.y) - 0.3 * smoothstep(0.7, 1.0, abs(wn.x));
		// Sill with a shadow under it, a rain stain running down from it, and a flower box
		// on some: dark wood, green spilling over, a few red, pink and white blooms.
		float below = -(wq.y + win_half.y + 0.07);   // metres under the frame
		float sill = has * step(abs(wq.x), win_half.x + 0.17) * step(0.0, below) * (1.0 - step(0.07, below));
		c = mix(c, vec3(0.86, 0.85, 0.82), sill);
		float under = has * step(abs(wq.x), win_half.x + 0.17) * step(0.07, below) * (1.0 - step(0.13, below));
		c *= 1.0 - 0.3 * under;
		float stain_w = 1.0 - smoothstep(win_half.x - 0.25, win_half.x + 0.02 + 0.12 * vnoise(vec2(below * 5.0, wseed * 7.0)), abs(wq.x));
		float stain = has * stain_w * smoothstep(0.1, 0.25, below) * exp(-below * 1.3) * (0.4 + 0.6 * vnoise(vec2(wq.x * 11.0 + wseed * 9.0, below * 2.0)));
		c *= 1.0 - 0.12 * stain * (1.0 - sill);
		// Curtains in some, a lamp behind a few.
		float curtain = step(0.55, wseed) * smoothstep(0.1, 0.3, abs(xx) / win_half.x) * 0.6;
		gl = mix(gl, vec3(0.75, 0.68, 0.55) * 0.5, curtain);
		if (wseed < warm_windows && !industrial) {
			emit += vec3(1.0, 0.62, 0.3) * 0.55 * glass;
		}
		c = mix(c, vec3(0.92, 0.92, 0.9), frame);
		c = mix(c, gl, glass);
		rough = mix(rough, 0.06, glass);
		h -= 0.05 * glass;
		// A flower box in front of the lower glass on some windows: dark wood, green
		// spilling over the top, a few red, pink or white blooms.
		if (!industrial && has > 0.5 && wseed > 0.62 && wseed < 0.9) {
			float box_w = step(abs(wq.x), win_half.x + 0.1);
			float body = box_w * step(-0.78, wq.y) * (1.0 - step(-0.56, wq.y));
			vec2 bq = wq * 24.0;
			float bloom_h = hash(floor(bq) + wseed * 17.0);
			float round_k = 1.0 - smoothstep(0.28, 0.42, length(fract(bq) - 0.5));
			float top = -0.46 + 0.07 * vnoise(vec2(wq.x * 14.0, wseed * 9.0));
			float foliage = box_w * step(-0.56, wq.y) * (1.0 - step(top, wq.y));
			vec3 bloom = wseed < 0.72 ? vec3(0.78, 0.1, 0.1) : (wseed < 0.82 ? vec3(0.9, 0.45, 0.62) : vec3(0.92, 0.92, 0.88));
			c = mix(c, vec3(0.3, 0.2, 0.12) * (0.8 + 0.2 * vnoise(vec2(wq.x * 30.0, wq.y * 4.0))), body);
			c = mix(c, vec3(0.14, 0.26, 0.08) * (0.7 + 0.6 * bloom_h), foliage);
			c = mix(c, bloom, foliage * step(0.74, bloom_h) * round_k * 0.9);
			rough = mix(rough, 0.9, max(body, foliage));
			h += 0.02 * foliage * bloom_h;
		}
	}
	c = wet_albedo(c, 0.6);
	rough = wet_rough(rough, 0.6, 0.35);
	ALBEDO = c;
	ROUGHNESS = rough;
	EMISSION = emit;
	vec3 dpdx = dFdx(VERTEX);
	vec3 dpdy = dFdy(VERTEX);
	vec3 r1 = cross(dpdy, NORMAL);
	vec3 r2 = cross(NORMAL, dpdx);
	float det = dot(dpdx, r1);
	vec3 grad = sign(det) * (dFdx(h) * r1 + dFdy(h) * r2);
	NORMAL = normalize(abs(det) * NORMAL - grad);
	v_sun = hz_sun(w_pos, 0.018) * cloud_shadow(w_pos, TIME);
	EMISSION += ALBEDO * ground_bounce(dot(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz), v_sun);
	AO = mix(0.5, 1.0, hz_sky_vis(w_pos));
	AO_LIGHT_AFFECT = 0.0;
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
