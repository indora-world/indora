// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode unshaded, cull_disabled;
#include "res://shaders/horizon.gdshaderinc"

// 3D tumbling metallic/paper confetti and spiralling serpentine streamers.
// Tumbling, curling and aerodynamic flutter run in the vertex shader so
// CPUParticles3D pieces spin freely on all three axes and catch the light.

uniform bool ribbon_mode = false;
uniform float foil_chance : hint_range(0.0, 1.0) = 0.38;
uniform float glint_strength = 3.2;
uniform float wind_flutter = 0.22;

varying vec3 v_world_norm;
varying vec3 v_world_pos;
varying float v_seed;
varying float v_foil;
varying float v_alpha;
varying vec3 v_base_col;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

mat3 rot_axis(vec3 axis, float angle) {
	float s = sin(angle);
	float c = cos(angle);
	float oc = 1.0 - c;
	return mat3(
		vec3(oc * axis.x * axis.x + c, oc * axis.x * axis.y - axis.z * s, oc * axis.z * axis.x + axis.y * s),
		vec3(oc * axis.x * axis.y + axis.z * s, oc * axis.y * axis.y + c, oc * axis.y * axis.z - axis.x * s),
		vec3(oc * axis.z * axis.x - axis.y * s, oc * axis.y * axis.z + axis.x * s, oc * axis.z * axis.z + c)
	);
}

void vertex() {
	float id = float(INSTANCE_ID);
	float h0 = hash11(id * 1.37 + 0.19);
	float h1 = hash11(id * 2.71 + 7.31);
	float h2 = hash11(id * 4.13 + 19.7);
	float h3 = hash11(id * 6.07 + 41.2);
	v_seed = h0;
	v_alpha = COLOR.a;
	// CPUParticles3D passes vertex COLOR in sRGB; convert to linear for rich, non-washed-out hues.
	v_base_col = pow(max(COLOR.rgb, vec3(0.0)), vec3(2.2));
	v_foil = ribbon_mode ? 0.75 : step(1.0 - foil_chance, h3);

	vec3 local_p = VERTEX;
	vec3 local_n = vec3(0.0, 0.0, 1.0);
	float t = TIME;

	if (ribbon_mode) {
		// Spiralling serpentine ribbon with traveling corkscrew wave.
		float u = UV.y;
		float wave_ph = u * 11.5 - t * (5.5 + h1 * 4.0) + h0 * 6.28318;
		float curl_r = (0.045 + 0.045 * h2) * (0.35 + 0.65 * sin(u * 3.14159));
		float twist = u * (5.0 + h3 * 5.0) + t * (4.0 + h1 * 3.5) + h0 * 6.28318;
		float ct = cos(twist);
		float st = sin(twist);
		vec3 twisted = vec3(local_p.x * ct, local_p.y, local_p.x * st);
		twisted.x += sin(wave_ph) * curl_r;
		twisted.z += cos(wave_ph) * curl_r;
		local_p = twisted;
		local_n = normalize(vec3(-st, 0.18 * cos(wave_ph), ct));
	} else {
		// Slight aerodynamic bend/cup across each confetti piece.
		float bend = sin(UV.y * 3.14159) * 0.018 * (0.5 + 0.5 * sin(t * 7.0 + h1 * 6.28318));
		local_p.z += bend;
		local_n = normalize(vec3(0.0, -cos(UV.y * 3.14159) * 0.25, 1.0));
	}

	// True 3D tumbling on two independent axes.
	vec3 ax1 = normalize(vec3(h0 - 0.5, h1 - 0.5, h2 - 0.5) + vec3(0.01, 0.02, 0.03));
	vec3 ax2 = normalize(vec3(h2 - 0.5, h3 - 0.5, h0 - 0.5) + vec3(0.03, -0.01, 0.02));
	float spin1 = (ribbon_mode ? 2.4 : 5.8) * (0.55 + h1 * 1.15) * (h2 > 0.5 ? 1.0 : -1.0);
	float spin2 = (ribbon_mode ? 1.6 : 3.9) * (0.5 + h3 * 1.1);
	mat3 rot = rot_axis(ax1, t * spin1 + h0 * 6.28318) * rot_axis(ax2, t * spin2 + h2 * 6.28318);
	float scale_var = ribbon_mode ? (0.8 + 0.45 * h3) : (0.75 + 0.7 * h2);
	local_p = rot * (local_p * scale_var);
	local_n = normalize(rot * local_n);

	// Gentle lateral flutter as pieces drift down.
	float fl = wind_flutter * (0.4 + 0.6 * h1);
	vec3 flutter = vec3(
		sin(t * (2.6 + h2 * 2.2) + h0 * 6.28318) * fl,
		sin(t * (3.4 + h3 * 1.8) + h1 * 6.28318) * fl * 0.25,
		cos(t * (2.3 + h0 * 2.4) + h2 * 6.28318) * fl
	);

	// Place tumbled local geometry at particle world origin (ignoring CPUParticles3D
	// single-axis rotation so 3D tumble stays clean while keeping native TAA/depth).
	float sc = length(MODEL_MATRIX[0].xyz);
	vec3 center = MODEL_MATRIX[3].xyz + flutter;
	vec3 wp = center + local_p * sc;
	v_world_pos = wp;
	v_world_norm = local_n;
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
		vec4(1.0, 0.0, 0.0, 0.0),
		vec4(0.0, 1.0, 0.0, 0.0),
		vec4(0.0, 0.0, 1.0, 0.0),
		vec4(center, 1.0)
	);
	VERTEX = local_p * sc;
}

// 5-pointed star SDF centered at origin, radius r.
float sd_star5(vec2 p, float r, float rf) {
	const vec2 k1 = vec2(0.809016994375, -0.587785252292);
	const vec2 k2 = vec2(-k1.x, k1.y);
	p.x = abs(p.x);
	p -= 2.0 * max(dot(k1, p), 0.0) * k1;
	p -= 2.0 * max(dot(k2, p), 0.0) * k2;
	p.x = abs(p.x);
	p.y -= r;
	vec2 ba = rf * vec2(-k1.y, k1.x) - vec2(0.0, 1.0);
	float h = clamp(dot(p, ba) / dot(ba, ba), 0.0, r);
	return length(p - ba * h) * sign(p.y * ba.x - p.x * ba.y);
}

void fragment() {
	if (v_alpha <= 0.01) {
		discard;
	}
	vec2 q = UV * 2.0 - 1.0;
	float edge = 1.0;

	if (ribbon_mode) {
		// Taper ribbon ends slightly into forked/pointed tips.
		float tip = smoothstep(1.0, 0.88, abs(q.y));
		float ribbon_w = mix(0.65, 1.0, tip);
		if (abs(q.x) > ribbon_w) {
			discard;
		}
		edge = smoothstep(ribbon_w, ribbon_w - 0.14, abs(q.x));
	} else {
		if (v_seed < 0.44) {
			// Crisp confetti rectangle / strip.
			vec2 d = abs(q) - vec2(0.72, 0.92);
			if (max(d.x, d.y) > 0.0) {
				discard;
			}
		} else if (v_seed < 0.66) {
			// Diamond / lozenge.
			if (abs(q.x) * 1.15 + abs(q.y) * 0.95 > 0.95) {
				discard;
			}
		} else if (v_seed < 0.84) {
			// Circular foil disc.
			if (dot(q, q) > 0.82) {
				discard;
			}
		} else {
			// 5-pointed celebratory star (always metallic foil).
			if (sd_star5(q, 0.82, 0.44) > 0.0) {
				discard;
			}
		}
	}

	// Double-sided world normal and view direction.
	vec3 N = normalize(v_world_norm);
	if (!FRONT_FACING) {
		N = -N;
	}
	vec3 cam_pos = INV_VIEW_MATRIX[3].xyz;
	vec3 V = normalize(cam_pos - v_world_pos);

	// Daylight vs twilight/night lighting balance from global sun state.
	float day_k = smoothstep(-0.06, 0.18, hz_sun_elev);
	vec3 sun_dir = normalize(mix(vec3(0.2, 0.92, 0.3), hz_sun_dir, day_k));
	float ndl = abs(dot(N, sun_dir));
	float sky_wrap = 0.55 + 0.45 * abs(N.y);

	// Base colour: boost metallic gold/silver saturation slightly.
	float is_foil = (v_seed >= 0.84) ? 1.0 : v_foil;
	vec3 base = v_base_col;

	// Diffuse + translucent sunlit glow; at night, warm celebration floodlight keeps colours festive.
	vec3 day_light = mix(vec3(0.42, 0.48, 0.58) * sky_wrap, vec3(1.12, 1.07, 0.98), 0.32 + 0.68 * ndl);
	vec3 night_light = vec3(0.62, 0.54, 0.44) * (0.65 + 0.55 * sky_wrap);
	vec3 lit = base * mix(night_light, day_light, day_k);

	// Sharp metallic foil specular glints from sun and overhead celebration light.
	vec3 H_sun = normalize(sun_dir + V);
	float spec_sun = pow(abs(dot(N, H_sun)), ribbon_mode ? 22.0 : 34.0);
	vec3 H_up = normalize(normalize(vec3(-sun_dir.x, 0.9, -sun_dir.z)) + V);
	float spec_up = pow(abs(dot(N, H_up)), 26.0);

	// Extra specular twinkle as pieces flip through grazing angles.
	float fres = pow(1.0 - abs(dot(N, V)), 3.2);
	vec3 glint_col = mix(vec3(1.0, 0.92, 0.72), base * 1.5 + vec3(0.18), 0.55);
	float glint_e = (spec_sun * 1.15 + spec_up * 0.55 + fres * 0.22) * is_foil * glint_strength;
	// At night, foil glints pop brighter against the dark sky.
	glint_e *= mix(1.45, 0.88, day_k);

	// Soft satin sheen on non-foil pieces so they stay rich without washing out.
	float paper_sheen = (spec_sun * 0.16 + fres * 0.08) * (1.0 - is_foil);

	vec3 col = lit + glint_col * glint_e + vec3(1.0, 0.97, 0.92) * paper_sheen;
	// Subtle edge highlight on satin ribbons.
	if (ribbon_mode) {
		col *= 0.88 + 0.22 * edge;
	}
	ALBEDO = col;
	ALPHA = v_alpha;
}
