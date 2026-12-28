// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley;

// Plain PBR for actors (rider, bike, later props) that also respects the baked
// terrain horizon and the cloud shadows, so they darken when riding into shade.

#include "res://shaders/horizon.gdshaderinc"
#include "res://shaders/garments.gdshaderinc"

uniform vec3 albedo : source_color = vec3(0.8);
uniform float roughness = 0.6;
uniform float metallic = 0.0;
// Optional maps (imported glTF models); scalars above multiply them.
uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform sampler2D normal_tex : hint_roughness_normal, filter_linear_mipmap_anisotropic;
uniform bool use_normal = false;
uniform sampler2D roughness_tex : hint_default_white, filter_linear_mipmap_anisotropic;
uniform vec4 roughness_channel = vec4(0.0, 1.0, 0.0, 0.0);
uniform sampler2D metallic_tex : hint_default_white, filter_linear_mipmap_anisotropic;
uniform vec4 metallic_channel = vec4(0.0, 0.0, 1.0, 0.0);
// Props (rocks): per-instance tint, pull towards grey, moss/lichen on top faces.
uniform bool use_instance_color = false;
// Jacket colour of walkers (figure.gd): re-tints the neutral grey cloth and keeps its
// detail. a = strength (0 = as painted). The area comes from a baked mask; without
// one, low-saturation mid-grey is used. On riders the same colour dyes the jersey.
uniform vec4 kit_tint : source_color = vec4(0.0);
uniform float kit_ref_lum = 0.0735;
uniform sampler2D kit_mask : hint_default_black, filter_linear_mipmap;
uniform bool use_kit_mask = false;

// Riders: the clothes are drawn from their cut (garments.gdshaderinc), not from the
// painted texture. The coordinates come with the model, tools/make_rider_masks.py.
uniform bool dressed = false;
uniform vec4 garment_armhole = vec4(0.158, 1.262, 0.166, 1.42);   // |x|, y of the armpit and of the shoulder
uniform vec4 garment_torso = vec4(0.17, 0.98, 1.35, -0.05);       // half width, height of the hem and of the shoulders, z of the ridge
uniform vec4 garment_limb_at[2];     // arm and leg on the left: shoulder or hip joint, cuff or band along the axis
uniform vec4 garment_limb_axis[2];   // its axis, upwards, and its radius
uniform vec4 garment_ends = vec4(0.36, 0.37, 0.19, 0.53);         // cuff to glove, leg band to sock, centre to side, hem to shoulder
uniform float jersey_pattern = 0.0;
uniform vec4 jersey_pattern_col : source_color = vec4(0.9, 0.9, 0.88, 1.0);
uniform sampler2D jersey_overlay_tex : source_color, hint_default_transparent, repeat_enable, filter_linear_mipmap_anisotropic;
uniform bool use_jersey_overlay = false;
uniform bool jersey_overlay_tiles = false;     // the print runs on over the sleeves
uniform vec4 shorts_tint : source_color = vec4(0.075, 0.08, 0.095, 1.0);
uniform float shorts_pattern = 0.0;
uniform vec4 shorts_pattern_col : source_color = vec4(0.9, 0.9, 0.88, 1.0);
uniform sampler2D shorts_overlay_tex : source_color, hint_default_transparent, repeat_enable, filter_linear_mipmap_anisotropic;
uniform bool use_shorts_overlay = false;

// Skin: arms, legs and neck are one even tone; on the face a mask keeps lips and beard.
uniform vec4 skin_tint : source_color = vec4(0.0);
uniform float skin_ref_lum = 0.2366;
uniform sampler2D skin_mask : hint_default_black, filter_linear_mipmap;
uniform bool use_skin_mask = false;

// Helmet: the shell mask is per vertex (CUSTOM0.z, tools/make_rider_masks.py).
uniform vec4 helmet_tint : source_color = vec4(0.88, 0.88, 0.87, 1.0);
uniform float helmet_ref_lum = 0.72;
uniform bool use_helmet_mask = false;
uniform float helmet_pattern = 0.0;
uniform vec4 helmet_pattern_col : source_color = vec4(0.12, 0.13, 0.15, 1.0);
uniform sampler2D helmet_overlay_tex : source_color, hint_default_transparent, repeat_enable, filter_linear_mipmap_anisotropic;
uniform bool use_helmet_overlay = false;
uniform vec3 helmet_geo = vec3(1.524, 1.782, 0.0);          // y of rim and top, z of the middle

// Bidon: the bottle mesh is a lathe with UVs (u around, v bottom to top), so the
// same pattern and SVG overlay system works there with UV projection.
uniform bool bidon_material = false;
uniform float bidon_pattern = 0.0;
uniform vec4 bidon_pattern_col : source_color = vec4(0.95, 0.55, 0.12, 1.0);
uniform sampler2D bidon_overlay_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform bool use_bidon_overlay = false;

// Bicycle frame paint: premade pattern and an SVG decal projected onto the
// frame side from its local coordinates (z along the bike, y up).
uniform bool bike_paint = false;
uniform float bike_pattern = 0.0;
uniform vec4 bike_pattern_col : source_color = vec4(0.95, 0.55, 0.12, 1.0);
uniform sampler2D bike_overlay_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic;
uniform bool use_bike_overlay = false;

// Rider muscles and joint corrections. Rest positions come from the models'
// extra UV channels (TEXCOORD_1/2, written by tools/make_rider_masks.py); the
// values are small normal offsets in metres, driven by RiderAvatar.
uniform float muscle_amount = 0.0;
uniform vec4 muscle_geo = vec4(0.89, 0.525, 0.137, 1.44);  // hip_y, knee_y, ankle_y, neck_y
uniform vec4 body_build = vec4(0.0);                       // softness, limb_fullness, leg_power, broadness
uniform vec4 leg_muscle_a = vec4(0.0);                     // rest +x: quad, hamstring, calf, knee bend
uniform vec4 leg_muscle_b = vec4(0.0);                     // rest -x
uniform vec4 hip_muscle = vec4(0.0);                       // +x/-x hip flex, +x/-x glute
uniform vec4 torso_muscle = vec4(0.5, 0.0, 0.0, 0.6);      // breath 0..1, effort, pedal sway, lean

uniform float desaturate = 0.0;
uniform float moss = 0.0;
uniform vec3 moss_col : source_color = vec3(0.26, 0.31, 0.12);
// Folds of a jersey in the headwind, simulated beforehand (tools/bake_jersey.py):
// a loop of 16 frames. cloth_tex: 4 x 4 tiles, RG = normal in tangent space.
// cloth_lift: distance off the body, 128 points a row, frames below each other; the
// model says which point each vertex is (CUSTOM0.w), an import may reorder them.
uniform sampler2D cloth_tex : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform sampler2D cloth_lift : hint_default_black, filter_nearest, repeat_disable;
uniform float cloth_amount = 0.0;   // 0 = off
uniform float cloth_frame = 0.0;    // 0..16, the fraction blends two frames
const float CLOTH_REACH = 0.016;    // REACH in the bake

varying float v_sun;
varying vec3 v_local_pos;
varying vec3 v_rest_pos;
varying float v_helmet;
varying vec4 v_torso;     // garment coordinates: torso u, v and arm u, v
varying vec4 v_leg;       // leg u, v, distance from the side seam, below the collar

#ifndef GFX_LEAN
// People: warm light wrapping round skin, a sweat sheen that rises with effort, fine
// weave and a soft sheen at grazing angles on fabric. Bikes: lacquer on the frame and
// splashed mud low down on a mountain bike. All off on Low.
uniform float person = 0.0;      // 1 on riders (set by RiderAvatar)
uniform float sweat = 0.0;       // 0..1: how much the rider has worked
uniform float clearcoat = 0.0;   // sharp sun highlight of lacquer, 0..1
uniform float dirt = 0.0;        // 0..1: mud on the lower part of the model
varying float v_skin;
varying float v_fabric;
varying vec3 v_loc;
#endif

vec2 cloth_uv(vec2 uv, float frame) {
	float f = mod(floor(frame), 16.0);
	// Half a texel inside, so that no frame bleeds into its neighbour.
	return (clamp(fract(uv), 0.002, 0.998) + vec2(mod(f, 4.0), floor(f / 4.0))) * 0.25;
}

// > 0 on the sleeve and arm. The same formula as in tools/rider_garments.py.
float garment_arm(vec3 p) {
	vec4 a = garment_armhole;
	float t = (p.y - a.y) / (a.w - a.y);
	float bow = 0.012 * clamp(4.0 * t * (1.0 - t), 0.0, 1.0);
	return abs(p.x) - (mix(a.x, a.z, clamp(t, 0.0, 1.0)) - bow + 0.45 * max(a.y - p.y, 0.0));
}

void vertex() {
#ifndef GFX_LEAN
	v_loc = VERTEX;
#endif
	// Local position for static bike frame patterns and decals; riders have their rest
	// position and the garment coordinates in the model (tools/make_rider_masks.py).
	v_local_pos = VERTEX;
	v_rest_pos = vec3(UV2.x, UV2.y, CUSTOM0.x);
	v_helmet = CUSTOM0.z;
	if (dressed) {
		v_torso = CUSTOM1;
		v_leg = vec4(CUSTOM2.xyz, CUSTOM0.y);
	}
	if (cloth_amount > 0.0) {
		int rows = textureSize(cloth_lift, 0).y / 16;
		int id = dressed ? int(CUSTOM0.w + 0.5) : VERTEX_ID;
		ivec2 at = ivec2(id % 128, id / 128);
		int f = int(cloth_frame);
		float a = texelFetch(cloth_lift, at + ivec2(0, (f % 16) * rows), 0).r;
		float b = texelFetch(cloth_lift, at + ivec2(0, ((f + 1) % 16) * rows), 0).r;
		float off = (mix(a, b, fract(cloth_frame)) * 255.0 - 128.0) / 127.0;
		// Outwards only (a little give inwards): there is no body under the shell.
		VERTEX += NORMAL * clamp(off, -0.2, 1.0) * CLOTH_REACH * cloth_amount / length(MODEL_MATRIX[0].xyz);
	}
	if (muscle_amount > 0.0) {
		// Rest pose XYZ from the model's extra UV channels. They are per vertex
		// (and averaged over split seam vertices), unlike the atlas.
		vec3 rp = vec3(UV2.x, UV2.y, CUSTOM0.x);
		float hip_y = muscle_geo.x;
		float knee_y = muscle_geo.y;
		float ankle_y = muscle_geo.z;
		float thigh_len = max(hip_y - knee_y, 0.1);
		float shin_len = max(knee_y - ankle_y, 0.1);
		float side = smoothstep(-0.025, 0.025, rp.x);
		vec4 leg = mix(leg_muscle_b, leg_muscle_a, side);
		float hip_flex = clamp(mix(hip_muscle.y, hip_muscle.x, side), 0.0, 1.2);
		float glute = mix(hip_muscle.w, hip_muscle.z, side);
		float ax = abs(rp.x);
		float front = smoothstep(-0.035, 0.025, rp.z);
		float back = 1.0 - front;
		float leg_x = 1.0 - smoothstep(0.20, 0.27, ax);
		float above_sock = smoothstep(0.10, 0.17, rp.y - ankle_y);
		float limb = leg_x * above_sock;
		float thigh_t = clamp((rp.y - knee_y) / thigh_len, 0.0, 1.0);
		float shin_t = clamp((rp.y - ankle_y) / shin_len, 0.0, 1.0);
		float thigh = smoothstep(0.02, 0.20, thigh_t) * (1.0 - smoothstep(0.72, 0.98, thigh_t));
		float shin = smoothstep(0.08, 0.30, shin_t) * (1.0 - smoothstep(0.84, 1.02, shin_t));
		float quad = limb * thigh * front;
		float ham = limb * thigh * back;
		float calf = limb * shin * back;
		float tib = limb * shin * front;
		// Knee: LBS loses volume round a bent joint; a fuller ring and patella
		// keep the shin and thigh flowing into each other instead of pinching.
		float kd = (rp.y - knee_y) / 0.070;
		float knee_vol = limb * exp(-kd * kd);
		float pd = (rp.y - knee_y) / 0.050;
		float patella = limb * front * exp(-pd * pd);
		// Glutes and hip crease, under the shorts.
		float gd = (rp.y - (hip_y - 0.01)) / 0.115;
		float glute_mask = limb * back * exp(-gd * gd);
		float hd = (rp.y - (hip_y + 0.02)) / 0.10;
		float hip_ring = exp(-hd * hd) * smoothstep(0.02, 0.10, ax) * (1.0 - smoothstep(0.20, 0.27, ax));
		// Waist and lower back: breathing, bracing and the forward lean.
		float waist = (1.0 - smoothstep(0.16, 0.24, ax))
				* smoothstep(hip_y - 0.03, hip_y + 0.08, rp.y)
				* (1.0 - smoothstep(hip_y + 0.22, hip_y + 0.36, rp.y));
		float breath = (torso_muscle.x - 0.5) * 2.0;
		float effort = clamp(torso_muscle.y, 0.0, 1.3);
		float sway = torso_muscle.z;
		float lean = clamp(torso_muscle.w, 0.0, 1.4);
		float d = leg.x * (quad * 0.0075 + tib * 0.0018)
				+ leg.y * (ham * 0.0050 + calf * 0.0105)
				+ leg.w * (knee_vol * (0.0135 + 0.0072 * front) + patella * 0.0072)
				+ glute * glute_mask * 0.0080
				+ hip_flex * hip_ring * 0.0064
				+ waist * (breath * (0.0022 + 0.0022 * front) + effort * 0.0022
						+ lean * 0.0035 + sway * rp.x * 0.009);
		VERTEX += NORMAL * d * muscle_amount;
	}
	if (dot(body_build, body_build) > 1e-5) {
		// Weight & FTP physique adaptation in rest-pose space: keeps head, helmet,
		// wrists/gloves, ankles/shoes and inner saddle contact untouched.
		vec3 rp = vec3(UV2.x, UV2.y, CUSTOM0.x);
		float hip_y = muscle_geo.x;
		float knee_y = muscle_geo.y;
		float ankle_y = muscle_geo.z;
		float neck_y = max(muscle_geo.w, hip_y + 0.35);
		float torso_h = max(neck_y - hip_y, 0.35);
		float ax = abs(rp.x);
		float front = smoothstep(-0.04, 0.04, rp.z);
		float back = 1.0 - front;
		float below_neck = (1.0 - smoothstep(neck_y - 0.045, neck_y + 0.005, rp.y)) * (1.0 - smoothstep(0.1, 0.4, CUSTOM0.z));
		float arm_sdf = garment_arm(rp);
		float is_torso = (1.0 - smoothstep(-0.025, 0.025, arm_sdf)) * below_neck;
		float is_arm = smoothstep(-0.01, 0.03, arm_sdf) * below_neck;

		// Torso: smooth midsection fullness (belly/waist) and upper-body broadness.
		float ty = (rp.y - hip_y) / torso_h;
		float belly_y = smoothstep(-0.08, 0.22, ty) * (1.0 - smoothstep(0.50, 0.86, ty));
		float chest_y = smoothstep(0.28, 0.62, ty) * (1.0 - smoothstep(0.86, 1.02, ty));
		float side_k = smoothstep(0.05, 0.16, ax);
		float d_torso = body_build.x * is_torso * belly_y * (0.017 + 0.022 * front)
				+ body_build.w * is_torso * chest_y * (0.016 + 0.008 * side_k);

		// Hips, glutes, thighs and calves (clear of saddle crotch and shoes).
		float not_crotch = clamp(smoothstep(0.028, 0.078, ax) + smoothstep(hip_y + 0.03, hip_y + 0.10, rp.y), 0.0, 1.0);
		float leg_x = (1.0 - smoothstep(0.20, 0.27, ax)) * (1.0 - smoothstep(hip_y + 0.06, hip_y + 0.15, rp.y));
		float above_sock = smoothstep(0.09, 0.18, rp.y - ankle_y);
		float leg_m = leg_x * above_sock * not_crotch;
		float thigh_t = clamp((rp.y - knee_y) / max(hip_y - knee_y, 0.1), 0.0, 1.0);
		float shin_t = clamp((rp.y - ankle_y) / max(knee_y - ankle_y, 0.1), 0.0, 1.0);
		float thigh_m = leg_m * smoothstep(0.02, 0.24, thigh_t);
		float hip_m = leg_x * not_crotch * smoothstep(hip_y - 0.12, hip_y + 0.02, rp.y) * (1.0 - smoothstep(hip_y + 0.05, hip_y + 0.16, rp.y));
		float calf_m = leg_m * smoothstep(0.12, 0.35, shin_t) * (1.0 - smoothstep(0.78, 0.98, shin_t));
		float d_legs = body_build.y * (thigh_m * 0.018 + hip_m * (0.017 + 0.006 * back) + calf_m * 0.009)
				+ body_build.z * (thigh_m * (0.012 * front + 0.007 * back) + hip_m * back * 0.009 + calf_m * (0.009 * back + 0.003 * front));

		// Upper arms: tapers cleanly to zero above the wrists so gloves/grips stay untouched.
		float above_wrist = smoothstep(hip_y + 0.14, hip_y + 0.30, rp.y);
		float d_arms = is_arm * above_wrist * (body_build.y * 0.012 + body_build.w * 0.006);

		VERTEX += NORMAL * (d_torso + d_legs + d_arms);
	}
}

float garment_detail(float lum, float ref_lum) {
	return clamp(lum / max(ref_lum, 0.0001), 0.25, 1.9);
}

// Where a print lies on a sleeve (0) or a leg (1): round the tube from its outside,
// positive in front, and up from its end.
vec2 garment_tube(vec3 p, int limb) {
	vec3 d = vec3(abs(p.x), p.yz) - garment_limb_at[limb].xyz;
	vec3 up = garment_limb_axis[limb].xyz;
	vec3 out_x = normalize(vec3(1.0, 0.0, 0.0) - up * up.x);
	return vec2(atan(dot(d, cross(out_x, up)), dot(d, out_x)) * garment_limb_axis[limb].w,
			dot(d, up) - garment_limb_at[limb].w);
}

// On the body: from the middle to the side, and up from the hem over the shoulder.
vec2 garment_body(vec3 p) {
	float w = garment_torso.x;
	float over = p.y - garment_torso.z;
	float up = min(p.y, garment_torso.z) - garment_torso.y;
	if (over > 0.0) {
		up += 0.7 * w * atan(over, abs(p.z - garment_torso.w));
	}
	return vec2(w * asin(min(abs(p.x) / w, 0.99)), up);
}

// An SVG print, `size` metres wide and high, its lower left corner at the origin.
vec4 garment_overlay(sampler2D tex, vec2 p, float size, bool tiles) {
	vec2 uv = vec2(p.x / size, 1.0 - p.y / size);
	vec4 c = texture(tex, uv);
	vec2 in_x = step(vec2(0.0), uv) * step(uv, vec2(1.0));
	return tiles ? c : c * in_x.x * in_x.y;
}

void fragment() {
	vec3 raw = texture(albedo_tex, UV).rgb;
	ALBEDO = albedo * raw;
	float lum = dot(raw, vec3(0.3, 0.55, 0.15));
	float px = max(0.5 * (length(dFdx(v_rest_pos)) + length(dFdy(v_rest_pos))), 1e-5);   // metres of cloth in a pixel
	float cloth = 0.0;       // how much of this pixel is jersey or shorts
	float lycra = 0.0;       // the smoother of the two
	float bare = 0.0;        // skin
	float relief = 0.0;      // height of seams, zip and knit over the cloth, in metres
	if (dressed) {
#include "res://shaders/rider_kit.gdshaderinc"
	} else if (kit_tint.a > 0.0) {
		float mx = max(raw.r, max(raw.g, raw.b));
		float sat = (mx - min(raw.r, min(raw.g, raw.b))) / max(mx, 1e-4);
		float mask = (1.0 - smoothstep(0.14, 0.26, sat)) * smoothstep(0.03, 0.05, lum) * (1.0 - smoothstep(0.17, 0.24, lum));
		if (use_kit_mask) {
			// Keep accents (orange piping) that the mask's closing swallowed.
			mask = texture(kit_mask, UV).r * (1.0 - smoothstep(0.2, 0.35, sat));
		}
		ALBEDO = mix(ALBEDO, kit_tint.rgb * garment_detail(lum, kit_ref_lum), mask * kit_tint.a);
	}
	if (use_helmet_mask && helmet_tint.a > 0.0) {
		float detail = garment_detail(lum, helmet_ref_lum);
		// Seen from above, unrolled: x to the side, y to the front, both along the shell.
		vec3 q = v_rest_pos - vec3(0.0, helmet_geo.x, helmet_geo.z);
		float around = atan(q.x, q.z);
		float over = atan(length(q.xz), max(q.y, 1e-3) * 1.15) * 0.125;
		vec2 hp = vec2(sin(around), cos(around)) * over;
		vec3 shell = garment_print(helmet_pattern, hp * 1.7, clamp((v_rest_pos.y - helmet_geo.x) / (helmet_geo.y - helmet_geo.x), 0.0, 1.0),
				px * 1.7, helmet_tint.rgb, helmet_pattern_col.rgb);
		if (use_helmet_overlay) {
			// Four times round the head: front, sides and back.
			vec2 uv = vec2(around / GARMENT_TAU * 4.0 + 0.5, 1.0 - (v_rest_pos.y - helmet_geo.x) / 0.165);
			vec2 slope = vec2(4.0 / (GARMENT_TAU * 0.11), 1.0 / 0.165) * px;
			vec4 ov = textureGrad(helmet_overlay_tex, uv, vec2(slope.x, 0.0), vec2(0.0, slope.y));
			shell = mix(shell, ov.rgb, ov.a * step(uv.y, 1.0) * step(0.0, uv.y));
		}
		ALBEDO = mix(ALBEDO, shell * detail, clamp(v_helmet * helmet_tint.a, 0.0, 1.0));
	}
	if (bidon_material) {
		float bpx = max(0.5 * (length(dFdx(v_local_pos)) + length(dFdy(v_local_pos))), 1e-5);
		// Smaller prints than on cloth: 1 cm on the bottle is 1.7 cm on a jersey.
		vec2 bp = vec2(UV.x * 0.232, (1.0 - UV.y) * 0.20) * 1.7;
		ALBEDO = garment_print(bidon_pattern, bp, 1.0 - UV.y, bpx * 1.7, ALBEDO, bidon_pattern_col.rgb);
		if (use_bidon_overlay) {
			vec4 ov = texture(bidon_overlay_tex, vec2(UV.x, 1.0 - UV.y));
			ALBEDO = mix(ALBEDO, ov.rgb, ov.a);
		}
	}
	if (bike_paint) {
		float bpx = max(0.5 * (length(dFdx(v_local_pos)) + length(dFdy(v_local_pos))), 1e-5);
		ALBEDO = garment_print(bike_pattern, v_local_pos.zy * 1.3, clamp((v_local_pos.y - 0.25) / 0.65, 0.0, 1.0), bpx * 1.3, ALBEDO, bike_pattern_col.rgb);
		if (use_bike_overlay) {
			vec2 buv = vec2(clamp(v_local_pos.z + 0.50, 0.0, 1.0),
				1.0 - clamp((v_local_pos.y - 0.15) / 0.80, 0.0, 1.0));
			vec4 ov = texture(bike_overlay_tex, buv);
			ALBEDO = mix(ALBEDO, ov.rgb, ov.a);
		}
	}
	if (desaturate > 0.0) {
		float l = dot(ALBEDO, vec3(0.3, 0.55, 0.15));
		ALBEDO = mix(ALBEDO, vec3(l) * vec3(1.02, 1.0, 0.96), desaturate);
	}
	if (use_instance_color) {
		ALBEDO *= COLOR.rgb;
	}
	if (moss > 0.0) {
		float up = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y;
		float m = smoothstep(0.45, 0.85, up + (texture(albedo_tex, UV * 3.1).g - 0.4) * 0.5) * moss;
		ALBEDO = mix(ALBEDO, moss_col * (0.7 + 0.6 * texture(albedo_tex, UV * 2.3).r), m);
	}
	ROUGHNESS = roughness * dot(texture(roughness_tex, UV), roughness_channel);
	METALLIC = metallic * dot(texture(metallic_tex, UV), metallic_channel);
	if (cloth > 0.0) {
		// Knitted jersey is matt, stretched Lycra has a soft shine.
		ROUGHNESS = mix(ROUGHNESS, mix(0.80, 0.46, lycra), cloth);
		METALLIC *= 1.0 - cloth;
	}
#ifndef GFX_LEAN
	v_skin = 0.0;
	v_fabric = 0.0;
	if (person > 0.0) {
		// Head and fingers are painted: skin is warm (red over green over blue), not too
		// saturated and not dark.
		float mx = max(raw.r, max(raw.g, raw.b));
		float sat = (mx - min(raw.r, min(raw.g, raw.b))) / max(mx, 1e-4);
		float warm = smoothstep(0.02, 0.07, raw.r - raw.g) * smoothstep(0.015, 0.06, raw.g - raw.b);
		warm *= smoothstep(0.16, 0.26, sat) * (1.0 - smoothstep(0.55, 0.72, sat)) * smoothstep(0.1, 0.2, lum);
		v_skin = max(bare, warm * (1.0 - cloth));
		v_fabric = cloth * (1.0 - 0.5 * lycra);
		ROUGHNESS = mix(ROUGHNESS, 0.5 - 0.22 * sweat + (texture(albedo_tex, UV * 23.0).g - 0.4) * 0.12, v_skin);
	}
	if (dirt > 0.0) {
		float low = 1.0 - smoothstep(0.05, 0.7, v_loc.y);
		float n = sin(v_loc.x * 37.0 + sin(v_loc.z * 23.0) * 2.0) * sin(v_loc.z * 41.0 + v_loc.y * 19.0);
		float d = smoothstep(0.2, 0.55, dirt * low * (0.75 + 0.5 * n));   // splashes, thicker low down
		ALBEDO = mix(ALBEDO, vec3(0.3, 0.205, 0.125), d * 0.9);   // dried trail dust, lighter than the paint
		ROUGHNESS = mix(ROUGHNESS, 0.92, d);
		METALLIC *= 1.0 - d;
	}
#endif
	if (use_normal || cloth_amount > 0.0) {
		// Slopes add up; the normals themselves do not.
		vec2 slope = vec2(0.0);
		if (use_normal) {
			vec2 n = texture(normal_tex, UV).rg * 2.0 - 1.0;
			// The painted hems and seams are elsewhere than the sewn ones.
			slope = n / sqrt(max(1.0 - dot(n, n), 0.05)) * (1.0 - 0.6 * cloth - 0.5 * bare);
		}
		if (cloth_amount > 0.0) {
			vec2 dx = dFdx(UV) * 0.25;
			vec2 dy = dFdy(UV) * 0.25;
			vec2 n = mix(textureGrad(cloth_tex, cloth_uv(UV, cloth_frame), dx, dy).rg,
					textureGrad(cloth_tex, cloth_uv(UV, cloth_frame + 1.0), dx, dy).rg, fract(cloth_frame));
			n = (n * 255.0 - 128.0) / 127.0;
			slope += cloth_amount * n / sqrt(max(1.0 - dot(n, n), 0.05));
		}
		NORMAL_MAP = vec3(slope / sqrt(1.0 + dot(slope, slope)) * 0.5 + 0.5, 1.0);
	}
#ifndef GFX_LEAN
	if (dressed && px < 0.003) {
		NORMAL = mix(NORMAL, g_bump(NORMAL, VERTEX, relief), 1.0 - smoothstep(0.0015, 0.003, px));
	}
#endif
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_sun = hz_sun(wp, 0.018) * cloud_shadow(wp, TIME);
	vec4 shade = under_trees(wp);
	ALBEDO *= shade.rgb;
	AO = mix(0.5, 1.0, hz_sky_vis(wp)) * shade.a;
	AO_LIGHT_AFFECT = 0.0;
	EMISSION += ALBEDO * ground_bounce(dot(NORMAL, (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz), v_sun);
}

void light() {
	float vis = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= v_sun;
	}
	vec2 b = sun_brdf(NORMAL, LIGHT, VIEW, ROUGHNESS);
	DIFFUSE_LIGHT += b.x * vis * LIGHT_COLOR * (1.0 - METALLIC);
	SPECULAR_LIGHT += b.y * vis * LIGHT_COLOR * mix(1.0, 8.0, METALLIC) * mix(vec3(1.0), ALBEDO, METALLIC);
#ifndef GFX_LEAN
	float ndl = dot(NORMAL, LIGHT);
	if (v_skin > 0.0) {
		// Light that has gone through the skin comes out red round the terminator; a
		// sweaty skin has a brighter sheen.
		float wrapped = max((ndl + 0.5) / 1.5, 0.0);
		DIFFUSE_LIGHT += v_skin * max(wrapped - max(ndl, 0.0), 0.0) * vis * LIGHT_COLOR * vec3(1.0, 0.42, 0.26);
		SPECULAR_LIGHT += v_skin * sweat * b.y * vis * LIGHT_COLOR * 1.6;
	}
	if (v_fabric > 0.0) {
		float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
		// Knit hardly mirrors the sun, but its fibres catch a little light at the rim.
		SPECULAR_LIGHT -= v_fabric * 0.7 * b.y * vis * LIGHT_COLOR;
		SPECULAR_LIGHT += v_fabric * fres * 0.35 * (ALBEDO + 0.02) * vis * LIGHT_COLOR * max(ndl, 0.0);
	}
	if (clearcoat > 0.0) {
		SPECULAR_LIGHT += sun_brdf(NORMAL, LIGHT, VIEW, 0.07).y * clearcoat * 0.5 * vis * LIGHT_COLOR;
	}
#endif
}
