// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

// Menu pictures (Picture): fills any rectangle without stretching, with rounded
// corners, a crossfade between two pictures, a slow zoom, blur, and shades that
// keep text readable. With `live` the picture gives way to what is behind it,
// under the same shades.
shader_type canvas_item;

uniform sampler2D tex_a : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D tex_b : source_color, filter_linear_mipmap, repeat_disable;
uniform float blend = 0.0;
uniform vec2 size = vec2(100.0);
uniform float radius = 0.0;
uniform vec4 window_a = vec4(0.0, 0.0, 1.0, 1.0);   // part shown: offset, size (0..1)
uniform vec4 window_b = vec4(0.0, 0.0, 1.0, 1.0);
uniform float blur = 0.0;                            // mip level, for 1920 pixels across
uniform float bright = 1.0;
uniform float live = 0.0;
uniform float shade_bottom = 0.0;
uniform float shade_top = 0.0;
uniform float shade_left = 0.0;
uniform float shade_right = 0.0;
uniform vec3 ink : source_color = vec3(0.05, 0.055, 0.085);

vec3 fetch(sampler2D t, vec2 uv, vec4 win) {
	vec2 p = win.xy + uv * win.zw;
	if (blur <= 0.01) {
		return texture(t, p).rgb;
	}
	// Coarse mip levels are blocky: average two small rings. The picture needs mipmaps.
	vec2 px = vec2(textureSize(t, 0));
	float lod = max(blur + log2(px.x * win.z / 1920.0), 0.0);
	vec2 e = exp2(lod) / px;
	vec3 c = textureLod(t, p, lod).rgb * 0.12;
	for (int i = 0; i < 8; i++) {
		float a = float(i) * 0.7854;
		c += textureLod(t, p + vec2(cos(a), sin(a)) * e * 0.8, lod).rgb * 0.07;
		c += textureLod(t, p + vec2(cos(a + 0.39), sin(a + 0.39)) * e * 1.6, lod).rgb * 0.04;
	}
	return c;
}

void fragment() {
	vec3 c = mix(fetch(tex_a, UV, window_a), fetch(tex_b, UV, window_b), blend) * bright;
	float bottom = smoothstep(0.25, 1.0, UV.y);
	float top = 1.0 - smoothstep(0.0, 0.3, UV.y);
	// The shades at the sides are as wide as the text there, also on very wide screens.
	float w = min(1.0, 1.78 * size.y / size.x);
	float left = 1.0 - smoothstep(0.0, 0.62 * w, UV.x);
	float right = 1.0 - smoothstep(0.0, 0.5 * w, 1.0 - UV.x);
	float keep = (1.0 - shade_bottom * bottom * bottom) * (1.0 - shade_top * top) * (1.0 - shade_left * left) * (1.0 - shade_right * right);
	// live = 0: the picture, shaded. live = 1: only the shades, as ink laid over the scene.
	float cover = 1.0 - keep * live;
	c = (ink * (1.0 - keep) + c * keep * (1.0 - live)) / max(cover, 0.001);
	vec2 q = abs((UV - 0.5) * size) - size * 0.5 + radius;
	float d = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
	COLOR = vec4(c, COLOR.a * cover * (radius > 0.0 ? clamp(0.5 - d, 0.0, 1.0) : 1.0));
}
