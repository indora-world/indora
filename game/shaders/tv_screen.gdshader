// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode unshaded;

// An old TV out in the mountains: test-card colour bars that now and then
// dissolve into snow.

uniform float glow = 1.4;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	vec2 uv = UV;
	vec3 bars[7] = vec3[](vec3(0.75), vec3(0.75, 0.75, 0.0), vec3(0.0, 0.75, 0.75), vec3(0.0, 0.75, 0.0),
			vec3(0.75, 0.0, 0.75), vec3(0.75, 0.0, 0.0), vec3(0.0, 0.0, 0.75));
	vec3 c = bars[clamp(int(uv.x * 7.0), 0, 6)];
	if (uv.y > 0.72) {
		c = uv.y > 0.86 ? vec3(0.06) : vec3(0.9) * step(0.5, fract(uv.x * 6.0));
	}
	float t = TIME;
	float snow_on = step(0.82, fract(t * 0.07));
	float snow = hash(floor(uv * vec2(160.0, 120.0)) + floor(t * 24.0));
	c = mix(c, vec3(snow), snow_on);
	// Rolling scanline and curved-glass vignette.
	c *= 0.9 + 0.1 * sin(uv.y * 300.0 + t * 8.0);
	vec2 d = uv - 0.5;
	c *= 1.0 - dot(d, d) * 1.3;
	ALBEDO = c * glow;
}
