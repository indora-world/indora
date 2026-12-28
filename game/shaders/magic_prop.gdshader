// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Enchanted realm props built in code: crystals (glassy, glowing from inside,
// brighter at the rim and the tips) and glowing mushrooms / lotus flowers.
// Albedo from vertex colour x MultiMesh instance colour; UV2.x: how much a
// vertex glows. Each instance pulses on its own phase.

uniform float glow = 1.0;
uniform bool crystal = false;
uniform float day_dim = 1.0;   // glow multiplier, lower by day (set by FantasyRealm)

varying vec3 v_col;
varying float v_em;
varying float v_phase;

void vertex() {
	v_col = COLOR.rgb;
	v_em = UV2.x;
	v_phase = fract(float(INSTANCE_ID) * 0.618034 + UV2.y);
}

void fragment() {
	float pulse = 0.82 + 0.18 * sin(TIME * 1.2 + v_phase * 6.2832);
	if (crystal) {
		float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.2);
		ALBEDO = v_col * 0.22;
		ROUGHNESS = 0.08;
		METALLIC = 0.15;
		SPECULAR = 0.9;
		EMISSION = v_col * glow * day_dim * (0.18 + 0.8 * fres + 0.9 * v_em) * pulse;
	} else {
		ALBEDO = v_col;
		ROUGHNESS = 0.55;
		SPECULAR = 0.3;
		EMISSION = v_col * glow * day_dim * v_em * pulse;
	}
}
