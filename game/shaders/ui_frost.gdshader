// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

// Frosted glass over the paused ride: the picture behind, blurred and inked.
shader_type canvas_item;

uniform sampler2D screen : hint_screen_texture, filter_linear_mipmap, repeat_disable;
uniform vec4 ink : source_color = vec4(0.04, 0.047, 0.075, 0.6);
uniform float blur = 3.5;

void fragment() {
	vec2 e = exp2(blur) * SCREEN_PIXEL_SIZE;
	vec3 c = textureLod(screen, SCREEN_UV, blur).rgb * 0.2;
	for (int i = 0; i < 8; i++) {
		float a = float(i) * 0.7854;
		c += textureLod(screen, SCREEN_UV + vec2(cos(a), sin(a)) * e, blur).rgb * 0.1;
	}
	COLOR = vec4(mix(c, ink.rgb, ink.a), COLOR.a);
}
