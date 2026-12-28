// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

// The riders' clothes: cut, sewn and printed here from coordinates along the cloth
// that tools/rider_garments.py measured on the models. Everything is in metres and
// drawn from distances, so hems, seams and patterns are sharp at every distance and
// keep their size over chest, shoulder and hip. Bikes, bottles and helmets take
// their patterns from garment_print() too.

const float GARMENT_TAU = 6.28318530718;

// Share of a pixel (px metres wide) covered by a line of half width `half_w` at x = 0.
float g_line(float x, float half_w, float px) {
	return clamp((half_w - abs(x)) / px + 0.5, 0.0, 1.0) * clamp(2.0 * half_w / px, 0.0, 1.0);
}

// 1 where x > 0, with a soft pixel at the edge.
float g_edge(float x, float px) {
	return clamp(x / px + 0.5, 0.0, 1.0);
}

// Bands of width `width` every `period`; far away they become their average.
float g_bands(float x, float period, float width, float px) {
	float d = (abs(fract(x / period) - 0.5)) * period;
	float near = clamp((width * 0.5 - d) / px + 0.5, 0.0, 1.0);
	return mix(near, width / period, smoothstep(0.35, 1.0, px / period));
}

float g_hash(vec2 p) {
	vec3 q = fract(vec3(p.xyx) * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}

float g_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = p - i;
	f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	return mix(mix(g_hash(i), g_hash(i + vec2(1.0, 0.0)), f.x),
			mix(g_hash(i + vec2(0.0, 1.0)), g_hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float g_clouds(vec2 p) {
	return 0.62 * g_noise(p) + 0.28 * g_noise(p * 2.03 + 17.0) + 0.10 * g_noise(p * 4.1 + 5.0);
}

// The premade patterns, numbered as in RiderProfile.PATTERNS. p: metres along the
// cloth (x across, y up), t: 0 at the lower hem .. 1 at the top, px: size of a pixel.
vec3 garment_print(float kind, vec2 p, float t, float px, vec3 base, vec3 ink) {
	if (kind < 0.5) {
		return base;
	}
	if (kind < 1.5) {          // hoops
		return mix(base, ink, g_bands(p.y, 0.092, 0.042, px));
	} else if (kind < 2.5) {   // stripes
		return mix(base, ink, g_bands(p.x, 0.050, 0.017, px));
	} else if (kind < 3.5) {   // diagonal
		float d = (p.x + p.y) * 0.7071;
		float a = g_bands(d, 0.120, 0.046, px);
		a = max(a, g_bands(d + 0.041, 0.120, 0.009, px));
		return mix(base, ink, a);
	} else if (kind < 4.5) {   // checker
		vec2 c = p / 0.042;
		vec2 f = abs(fract(c * 0.5) - 0.5) * 2.0 - 0.5;    // -0.5..0.5, zero on the lines
		vec2 s = clamp(f * 0.042 / px, -0.5, 0.5);
		float a = 0.5 - 2.0 * s.x * s.y;
		return mix(base, ink, mix(a, 0.5, smoothstep(0.35, 1.0, px / 0.042)));
	} else if (kind < 5.5) {   // dots, in the gaps of the row below
		vec2 c = p / vec2(0.056, 0.0485);
		float row = floor(c.y);
		c.x += 0.5 * mod(row, 2.0);
		float d = length((fract(c) - 0.5) * vec2(0.056, 0.0485));
		float a = clamp((0.0165 - d) / px + 0.5, 0.0, 1.0);
		return mix(base, ink, mix(a, 0.315, smoothstep(0.35, 1.0, px / 0.05)));
	} else if (kind < 6.5) {   // chevron
		float d = (p.y + abs(p.x) * 0.62) * 0.85;
		float a = g_bands(d, 0.116, 0.044, px);
		a = max(a, g_bands(d + 0.039, 0.116, 0.009, px));
		return mix(base, ink, a);
	} else if (kind < 7.5) {   // camo: four tones between the two colours
		vec2 q = p * vec2(9.0, 13.0);
		float soft = px * 6.0 + 0.001;
		float n1 = g_clouds(q + 3.1);
		float n2 = g_clouds(q * 1.12 + vec2(41.0, 7.7));
		float n3 = g_clouds(q * 1.3 + vec2(11.0, 63.0));
		vec3 c = base;
		c = mix(c, ink, smoothstep(0.52 - soft, 0.52 + soft, n1));
		c = mix(c, mix(base, ink, 0.45) * 0.86, smoothstep(0.56 - soft, 0.56 + soft, n2));
		return mix(c, min(base, ink) * 0.45, smoothstep(0.635 - soft, 0.635 + soft, n3));
	} else if (kind < 8.5) {   // fade: a halftone screen, dense at the lower hem
		float grow = clamp(1.12 - t * 1.25, 0.0, 1.0);
		vec2 c = mat2(vec2(0.7071, 0.7071), vec2(-0.7071, 0.7071)) * p / 0.0135;
		vec2 f = fract(c) - 0.5;
		float r = sqrt(grow) * 0.76;
		float a = clamp((r - length(f)) * 0.0135 / px + 0.5, 0.0, 1.0);
		float mean = clamp(grow * 1.35, 0.0, 1.0);
		return mix(base, ink, mix(a, mean, smoothstep(0.25, 0.7, px / 0.0135)));
	} else if (kind < 9.5) {   // contours: the lines of a hiking map
		float n = g_clouds(p * 6.5 + 9.0) * 13.0;
		float slope = max(length(vec2(dFdx(n), dFdy(n))), 1e-4);
		float d = abs(fract(n) - 0.5) / slope;              // pixels from the line
		float bold = step(mod(floor(n), 4.0), 0.5);
		float w = (0.0011 + 0.0011 * bold) / px;            // half width in pixels
		float a = clamp(w - d + 0.5, 0.0, 1.0) * clamp(w * 2.0, 0.0, 1.0);
		return mix(base, ink, mix(a, 0.14, smoothstep(0.004, 0.012, px)));
	}
	// Facets: triangles in shades from one colour to the other.
	vec2 q = p / 0.062;
	q.x += q.y * 0.5;
	vec2 cell = floor(q);
	vec2 f = q - cell;
	float up = step(1.0, f.x + f.y);
	float h = g_hash(cell * 1.7 + up * 23.0);
	float mixed = clamp(smoothstep(0.0, 1.0, 1.05 - t * 1.1) * 0.75 + (h - 0.5) * 0.85, 0.0, 1.0);
	mixed = mix(mixed, clamp(1.05 - t * 1.1, 0.0, 1.0), smoothstep(0.02, 0.06, px));
	return mix(base, ink, mixed) * (0.92 + 0.16 * g_hash(cell + up * 7.0 + 3.0));
}

// Sewn thread: short stitches along s, on a line at x = 0.
float g_stitch(float x, float s, float px) {
	float on = g_bands(s, 0.0044, 0.0028, px);
	return g_line(x, 0.0007, px) * on;
}

// Tilts a normal by a height field in metres (after Mikkelsen, needs no tangents).
vec3 g_bump(vec3 n, vec3 pos, float h) {
	vec3 dx = dFdx(pos);
	vec3 dy = dFdy(pos);
	vec3 r1 = cross(dy, n);
	vec3 r2 = cross(n, dx);
	float det = dot(dx, r1);
	vec3 g = sign(det) * (dFdx(h) * r1 + dFdy(h) * r2);
	float len = length(g) / max(abs(det), 1e-12);
	g *= min(1.0, 0.9 / max(len, 1e-6));      // never steeper than 42 degrees
	return normalize(abs(det) * n - g);
}
