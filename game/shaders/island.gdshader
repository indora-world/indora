// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley;

// Floating islands: triplanar lilac-grey rock with glowing veins, a grassy top
// (vertex colour r = top surface), moss on the upper rim.

uniform sampler2D rock_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D grass_col : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;
uniform vec3 vein_col : source_color = vec3(0.35, 1.0, 0.92);
uniform float vein_glow = 0.6;

varying vec3 l_pos;
varying vec3 l_nrm;
varying float v_top;

void vertex() {
	l_pos = VERTEX;
	l_nrm = NORMAL;
	v_top = COLOR.r;
}

void fragment() {
	vec3 bw = pow(abs(l_nrm), vec3(4.0));
	bw /= bw.x + bw.y + bw.z;
	vec3 rk = texture(rock_col, l_pos.zy / 8.0).rgb * bw.x + texture(rock_col, l_pos.xz / 8.0).rgb * bw.y + texture(rock_col, l_pos.xy / 8.0).rgb * bw.z;
	rk = mix(vec3(dot(rk, vec3(0.3, 0.55, 0.15))), rk, 0.5) * vec3(1.02, 0.95, 1.1);
	rk *= 0.85 + 0.3 * texture(noise_tex, l_pos.xz * 0.02 + l_pos.y * 0.01).r;
	vec3 gr = texture(grass_col, l_pos.xz / 3.5).rgb * vec3(0.82, 1.12, 0.8);
	float moss = smoothstep(-6.0, -1.0, l_pos.y) * (1.0 - v_top) * 0.6;
	vec3 c = mix(rk, rk * vec3(0.55, 0.8, 0.45), moss);
	c = mix(c, gr, v_top);
	// Veins in the underside rock.
	float vn = texture(noise_tex, l_pos.xz * 0.012 + vec2(l_pos.y * 0.017)).r;
	float vaa = fwidth(vn) * 1.2;
	float vein = (1.0 - smoothstep(0.003, 0.003 + vaa, abs(vn - 0.5))) * min(1.0, 0.006 / max(vaa, 1e-4));
	vein *= (1.0 - v_top) * smoothstep(-4.0, -14.0, l_pos.y) * smoothstep(0.55, 0.7, texture(noise_tex, l_pos.xz * 0.004 + l_pos.y * 0.006 + 0.3).r);
	// Strata: horizontal bands in the rock.
	c *= 0.88 + 0.12 * sin(l_pos.y * 0.9 + texture(noise_tex, l_pos.xz * 0.01).r * 6.0);
	ALBEDO = c;
	EMISSION = vein_col * vein * vein_glow;
	ROUGHNESS = 0.92;
	SPECULAR = 0.25;
}
