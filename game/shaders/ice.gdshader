// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley;

#include "res://shaders/horizon.gdshaderinc"

// Glacier ice: icebergs in the lagoon and the chunks stranded on the black beach.
// COLOR.r: how white (old, snowy, crushed) the piece is; 0 is clear blue ice.
// Dark bands of volcanic ash run through it, tilted; light glows through thin parts.

uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

varying float v_sun;
varying vec3 w_pos;
varying vec3 l_pos;
varying float white;

void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	l_pos = VERTEX;
	white = COLOR.r;
}

void fragment() {
	float n1 = texture(noise_tex, w_pos.xz * 0.05 + w_pos.y * 0.03).r;
	float n2 = texture(noise_tex, w_pos.xz * 0.21 + vec2(0.3, 0.7)).r;
	vec3 nw = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz;
	float up = clamp(nw.y, 0.0, 1.0);
	vec3 deep = vec3(0.18, 0.48, 0.66);
	vec3 clear = vec3(0.5, 0.78, 0.9);
	vec3 snow = vec3(0.9, 0.94, 0.96);
	float w = clamp(white + 0.45 * up * up + 0.25 * (n1 - 0.5), 0.0, 1.0);
	vec3 c = mix(mix(deep, clear, n2), snow, smoothstep(0.35, 0.85, w));
	// Ash layers: thin, wavy, tilted with the berg.
	float band = l_pos.y * 2.4 + l_pos.x * 0.35 + n1 * 1.8;
	float ash = smoothstep(0.82, 0.97, sin(band * 3.1416) * 0.5 + 0.5) * smoothstep(0.3, 0.6, n2 + 0.2);
	c = mix(c, vec3(0.08, 0.08, 0.09), ash * 0.85);
	// Wet and glassy near the waterline.
	float wet = 1.0 - smoothstep(0.0, 0.5, w_pos.y);
	float rough = mix(0.12, 0.55, w) * (1.0 - 0.6 * wet);
	ALBEDO = c * (1.0 - 0.15 * wet);
	ROUGHNESS = rough;
	SPECULAR = 0.6;
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	// Light through the clear ice.
	EMISSION = vec3(0.1, 0.32, 0.45) * (1.0 - w) * (0.35 + 0.65 * fres) * 0.6;
	v_sun = hz_sun(w_pos, 0.018) * cloud_shadow(w_pos, TIME);
	AO = mix(0.6, 1.0, hz_sky_vis(w_pos));
	AO_LIGHT_AFFECT = 0.0;
}

void light() {
	float vis = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= v_sun;
	}
	vec2 b = sun_brdf(NORMAL, LIGHT, VIEW, ROUGHNESS);
	// Wrapped light: ice is never fully dark on its shaded side.
	float wrap = clamp((dot(NORMAL, LIGHT) + 0.5) / 1.5, 0.0, 1.0) * 0.25;
	DIFFUSE_LIGHT += (b.x + wrap / 3.1416) * vis * LIGHT_COLOR;
	SPECULAR_LIGHT += b.y * vis * LIGHT_COLOR;
}
