// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

// Land use on the valley floor: elongated Voronoi parcels (field strips) with a
// kind each - mown, pasture, hay, tall flower meadow. Shared by terrain.gdshader
// (ground colour, mowing stripes, field edges) and grass_field.gdshader (grass
// height, flower density) so both always agree. Integer hashes only (AMD-safe).

const float LU_SIZE = 70.0;   // parcel scale in metres (strips are ~2x longer)

vec3 lu_hash3(vec2 p) {
	uvec3 v = uvec3(ivec3(int(p.x), int(p.y), int(p.x) ^ int(p.y))) * uvec3(1664525u, 22695477u, 134775813u) + uvec3(1013904223u, 1u, 2531011u);
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	v ^= v >> 16u;
	v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
	return vec3(v & uvec3(0xFFFFFFu)) / 16777216.0 + 0.5 / 16777216.0;
}

// x: parcel id hash (0..1), y: distance to the parcel edge (m), z: strip angle (rad)
vec3 lu_parcel(vec2 p) {
	// Strips run roughly along the valley: rotate by a slowly varying angle, squash.
	float ang = 0.6 * sin(p.x * 0.0011) + 0.5 * cos(p.y * 0.0013);
	vec2 q = vec2(cos(ang) * p.x + sin(ang) * p.y, -sin(ang) * p.x + cos(ang) * p.y);
	q *= vec2(0.5, 1.0) / LU_SIZE;
	vec2 g = floor(q);
	vec2 f = q - g;
	float d1 = 8.0;
	float d2 = 8.0;
	float id = 0.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 o = vec2(float(i), float(j));
			vec3 h = lu_hash3(g + o + 3000.0);
			vec2 r = o + 0.15 + h.xy * 0.7 - f;
			float d = dot(r, r);
			if (d < d1) {
				d2 = d1;
				d1 = d;
				id = h.z;
			} else if (d < d2) {
				d2 = d;
			}
		}
	}
	float edge = (sqrt(d2) - sqrt(d1)) * 0.5 * LU_SIZE;
	return vec3(id, edge, ang);
}

// A meadow is never one green: lush hollows and pale, strawy patches from metres to
// hundreds of metres wide. Both shaders colour by this, so blades match the ground.
// n_*: the shared noise at 0.0015, 0.012 and 0.05 per metre.
vec3 meadow_tone(float n_big, float n_mid, float n_small) {
	float t = n_big * 0.3 + n_mid * 0.4 + n_small * 0.3;
	return mix(vec3(0.74, 0.86, 0.84), vec3(1.26, 1.1, 1.0), smoothstep(0.36, 0.64, t));
}

// The scanned grass is greener than any that grew in the sun.
vec3 meadow_natural(vec3 c) {
	return max(mix(vec3(dot(c, vec3(0.3, 0.59, 0.11))), c, 0.74), vec3(0.0));
}

// How much the valley-floor land use applies (flat, low, not shore).
float lu_weight(float h, float slope) {
	return (1.0 - smoothstep(0.05, 0.12, slope)) * smoothstep(2.5, 5.0, h) * (1.0 - smoothstep(90.0, 160.0, h));
}

// kind: 0 mown, 1 pasture, 2 hay (drier), 3 tall flower meadow
int lu_kind(float id) {
	return id < 0.3 ? 0 : (id < 0.6 ? 1 : (id < 0.75 ? 2 : 3));
}

// Enchanted realm: bloom colour of each parcel kind (kind 0 stays green).
vec3 lu_fantasy_col(int kind) {
	return kind == 1 ? vec3(0.6, 0.5, 0.95) : (kind == 2 ? vec3(1.15, 0.86, 0.32) : (kind == 3 ? vec3(1.05, 0.55, 0.74) : vec3(0.7, 1.0, 0.6)));
}
