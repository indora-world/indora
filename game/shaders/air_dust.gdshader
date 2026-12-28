// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode unshaded, fog_disabled, blend_add, cull_disabled, depth_draw_never;
#include "res://shaders/horizon.gdshaderinc"

// Dust and pollen drifting in the light: a speck shows only when it is seen towards the
// sun, and winks as it turns.

uniform vec3 glow_col : source_color = vec3(1.0, 0.86, 0.62);
uniform float strength = 1.0;   // 0 at night and in the rain

varying float v_glow;

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	vec3 centre = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float dist = length(centre);
	vec3 look = normalize((INV_VIEW_MATRIX * vec4(centre, 0.0)).xyz);
	float towards = pow(max(dot(look, hz_sun_dir), 0.0), 4.0);
	float wink = 0.55 + 0.45 * sin(TIME * 1.7 + float(INSTANCE_ID) * 12.9898);
	v_glow = strength * towards * wink * smoothstep(0.8, 3.0, dist) * (1.0 - smoothstep(9.0, 15.0, dist));
}

void fragment() {
	float d = length(UV - 0.5) * 2.0;
	ALBEDO = glow_col * v_glow * 5.0 * (1.0 - smoothstep(0.2, 1.0, d));
}
