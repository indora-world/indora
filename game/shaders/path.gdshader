// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley;

#include "res://shaders/horizon.gdshaderinc"

// Enchanted realm road: a pale flagstone path. Same UV layout as road.gdshader
// (UV.x 0..1 across the ribbon with skirts outside, UV.y metres along), so it
// drops onto the same mesh. Irregular stones from a Voronoi pattern, each with
// its own tint and wear, moss in the joints, a soft mossy verge, and small
// glowing rune stones along the edges.

uniform sampler2D stone_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D stone_nrm : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D moss_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform float width_m = 9.2;
uniform vec4 junctions[16];
uniform vec3 stone_a : source_color = vec3(0.84, 0.77, 0.64);
uniform vec3 stone_b : source_color = vec3(0.7, 0.68, 0.7);
uniform vec3 moss_tint : source_color = vec3(0.7, 0.92, 0.55);
uniform vec3 glow_col : source_color = vec3(0.45, 1.0, 0.9);
uniform float glow = 2.2;

const float EDGE = 3.95;     // paved half width
const float STONE = 0.42;    // typical stone size (m)
const float SHOULDER = 0.11; // the rounded edge of a stone (m)
const float CUSHION = 0.46;  // what cushion() averages to over a stone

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

float tn(vec2 p) {
	return texture(noise_tex, p).r;
}

float aline(float d, float w) {
	float aa = max(fwidth(d), 1e-4);
	return (1.0 - smoothstep(w, w + aa, d)) * min(1.0, w * 2.0 / aa);
}

// How high a stone stands at distance d from its edge, 0..1; w: half the joint's width.
float cushion(float d, float w) {
	return smoothstep(w, w + SHOULDER, abs(d));
}

// xy: gradient of the distance to the nearest stone edge, z: that distance (cells), w: stone id (0..1)
vec4 voro(vec2 p) {
	vec2 g = floor(p);
	vec2 f = fract(p);
	float d1 = 8.0;
	float d2 = 8.0;
	vec2 r1 = vec2(1.0);
	vec2 r2 = vec2(1.0);
	float id = 0.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 o = vec2(float(i), float(j));
			vec2 r = o + vec2(hash(g + o, 5.0), hash(g + o, 9.0)) * 0.76 + 0.12 - f;
			float d = dot(r, r);
			if (d < d1) {
				d2 = d1;
				r2 = r1;
				d1 = d;
				r1 = r;
				id = hash(g + o, 13.0);
			} else if (d < d2) {
				d2 = d;
				r2 = r;
			}
		}
	}
	float l1 = max(sqrt(d1), 1e-4);
	float l2 = max(sqrt(d2), 1e-4);
	return vec4((r1 / l1 - r2 / l2) * 0.5, (l2 - l1) * 0.5, id);
}

void fragment() {
	float xm = (UV.x - 0.5) * width_m;
	float s = UV.y;
	float ax = abs(xm);
	float dist = length(VERTEX);
	float near = 1.0 - smoothstep(30.0, 110.0, dist);
	vec2 uv_m = vec2(xm, s);
	// World XZ keeps flagstones, grain and moss seamless across road T-junctions.
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 stone_p = wp.xz;

	// Junction mouths: the paving flares into the side road.
	float mouth = 0.0;
	for (int i = 0; i < 16; i++) {
		vec4 jn = junctions[i];
		if (jn.w > 0.5 && sign(xm) == jn.y) {
			mouth = max(mouth, 1.0 - smoothstep(EDGE - 0.2, EDGE + 2.6, abs(s - jn.x)));
		}
	}

	// --- Stones ----------------------------------------------------------------
	vec2 dx = dFdx(stone_p);
	vec2 dy = dFdy(stone_p);
	const vec2 SHAPE = vec2(1.0, 0.82);
	vec4 v = voro(stone_p / STONE * SHAPE);
	float id = v.w;
	float edge_d = v.z * STONE;                       // metres to the joint
	// Width of a pixel across that joint. Seen flat along the road it is small for the joints
	// that run towards the camera and large for those across, so each fades in its own time.
	float px = max(abs(dot(v.xy * SHAPE, dx)) + abs(dot(v.xy * SHAPE, dy)), 0.004);
	// Joints of varying width: tight where stones were fitted, open where they weren't.
	float joint_w = 0.011 + 0.024 * tn(stone_p * 0.6 + id * 3.0);
	// The part of the pixel the joint covers, and the stone's height averaged over the pixel.
	float half_w = joint_w + 0.002;
	float joint = clamp((min(edge_d + px * 0.5, half_w) - max(edge_d - px * 0.5, -half_w)) / px, 0.0, 1.0);
	float cushion_h = (cushion(edge_d - px * 0.33, joint_w) + cushion(edge_d, joint_w) + cushion(edge_d + px * 0.33, joint_w)) / 3.0;
	// Pixels that reach over whole stones show the average of the pattern, so the paving
	// has the same tone near and far.
	float foot = max(length(dx), length(dy));
	float jfar = max(smoothstep(0.1, 0.3, px), smoothstep(0.15, 0.5, foot));
	joint = mix(joint, 0.04 + 9.4 * joint_w, jfar);
	cushion_h = mix(cushion_h, CUSHION, jfar);

	// Each stone samples the grain at its own offset, so neighbours differ.
	vec2 guv = stone_p / 1.7 + vec2(id * 17.0, fract(id * 3.7) * 11.0);
	vec3 grain = textureGrad(stone_col, guv, dx / 1.7, dy / 1.7).rgb;   // the offset jumps from stone to stone
	float gl = dot(grain, vec3(0.3, 0.55, 0.15));
	vec3 base = mix(stone_a, stone_b, smoothstep(0.15, 0.85, fract(id * 3.13)));
	base *= 0.84 + 0.22 * fract(id * 7.31);
	base = mix(base, base * vec3(1.06, 0.97, 0.9), smoothstep(0.7, 0.95, fract(id * 11.7)));   // a few warm stones
	vec3 stone = base * (0.6 + 0.8 * gl);
	// Worn smooth in the middle of the path, a little lichen near the edges.
	float lichen = smoothstep(2.4, 3.8, ax) * smoothstep(0.55, 0.75, tn(stone_p * 0.09 + id));
	stone = mix(stone, stone * vec3(0.92, 1.02, 0.86), lichen * 0.6);
	// Rounded shoulders: worn stones fall away towards the joints, dirt sits there.
	stone *= mix(0.76, 1.0, cushion_h);

	vec3 moss = texture(moss_col, stone_p / 1.8).rgb * moss_tint;
	moss *= 0.75 + 0.5 * tn(stone_p * 0.2);

	// Path edge: stones stop irregularly, moss beyond.
	float edge_pos = EDGE + (tn(vec2(0.5 + sign(xm), s * 0.03)) - 0.5) * 0.35 + mouth * 3.0;
	float stone_edge = edge_pos + (id - 0.5) * 0.3;
	float in_path = 1.0 - smoothstep(stone_edge - 0.02, stone_edge + 0.02, ax);

	vec3 joint_col = mix(moss * 0.4, vec3(0.1, 0.09, 0.07), 0.45);
	vec3 c = mix(stone, joint_col, joint);
	c = mix(moss, c, in_path);
	vec3 nm = texture(stone_nrm, stone_p / 2.6).rgb;
	// stone_nrm is sampled in world XZ; rotate its XY into the road mesh's tangent space
	// so grain lighting stays consistent across bends and T-junctions. Its green points up
	// the picture, which is -Z here.
	vec2 n_xy = nm.xy * 2.0 - 1.0;
	vec3 n_view = VIEW_MATRIX[0].xyz * n_xy.x - VIEW_MATRIX[2].xyz * n_xy.y;
	nm = vec3(vec2(dot(n_view, TANGENT), dot(n_view, BINORMAL)) * 0.5 + 0.5, nm.z);
	nm = mix(vec3(0.5, 0.5, 1.0), nm, 0.6 * in_path);
	float rough = mix(0.95, mix(0.62, 0.92, joint), in_path);

	// --- Rune stones: small glowing glyphs at the edges every 18 m ------------------
	float rc = floor(s / 18.0);
	float rside = mod(rc, 2.0) * 2.0 - 1.0;
	vec2 rq = uv_m - vec2(rside * (EDGE - 0.45), rc * 18.0 + 9.0);
	float rr = length(rq);
	rq /= 1.4;   // rune stones ~0.55 m across
	rr = length(rq);
	float disc = 1.0 - smoothstep(0.2, 0.215, rr);
	float ring = aline(abs(rr - 0.14), 0.012);
	float ang = atan(rq.y, rq.x);
	float glyph = aline(abs(rq.x * 0.7 + sin(rq.y * 22.0 + rc) * 0.035), 0.012) * step(rr, 0.1);
	glyph = max(glyph, aline(abs(fract(ang / 6.2832 * 6.0 + hash(vec2(rc, 1.0), 3.0)) - 0.5) * rr, 0.01) * step(0.15, rr) * step(rr, 0.19));
	float rune = max(ring, glyph) * disc * (1.0 - mouth);
	c = mix(c, vec3(0.86, 0.85, 0.82), disc * 0.6 * (1.0 - mouth));
	float pulse = 0.75 + 0.25 * sin(TIME * 1.3 + rc * 1.7);
	// A soft halo on the stones around each rune, so they read at night.
	float halo = exp(-dot(rq, rq) * 9.0) * 0.12 * (1.0 - mouth) * (1.0 - joint);
	EMISSION = glow_col * (rune + halo) * glow * pulse * (0.35 + 0.65 * near);

	// Verge beyond the skirt: soft moss into the grass.
	float verge = smoothstep(0.0, -0.12, UV.x) + smoothstep(1.0, 1.12, UV.x);
	c = mix(c, moss * 0.8, verge * 0.8);

	c = wet_albedo(c, 0.8);
	rough = wet_rough(rough, 0.8, 0.35);
	ALBEDO = c;
	float far_r = smoothstep(15.0, 120.0, -VERTEX.z);
	ROUGHNESS = mix(rough, max(rough, 0.8), far_r);
	SPECULAR = 0.35;
	NORMAL_MAP = nm;

	// Relief: stones domed with rounded shoulders, joints sunk. It fades with the pixel's size
	// alone: px jumps within a stone, and a jump here would show as a dark dot.
	float h = (0.03 * sqrt(cushion_h) - 0.01 * (1.0 - in_path)) * near * (1.0 - smoothstep(0.1, 0.4, foot));
	AO = mix(1.0, mix(0.62, 1.0, cushion_h), in_path);
	vec3 dpdx = dFdx(VERTEX);
	vec3 dpdy = dFdy(VERTEX);
	vec3 r1 = cross(dpdy, NORMAL);
	vec3 r2 = cross(NORMAL, dpdx);
	float det = dot(dpdx, r1);
	vec3 grad = sign(det) * (dFdx(h) * r1 + dFdy(h) * r2);
	NORMAL = normalize(abs(det) * NORMAL - grad);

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
