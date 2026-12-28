// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley, cull_disabled;

// Roller chain on a ribbon mesh. UV.x counts pitches along the loop, UV.y runs
// across a side plate (0..1); top/bottom faces carry 0.5 and show the rollers.
// `offset` (in pitches) scrolls the links with the cranks.

uniform float offset = 0.0;

void fragment() {
	float u = UV.x - offset;
	float f = fract(u);
	bool outer = fract(u * 0.5) < 0.5;
	float v = abs(UV.y - 0.5) * 2.0;
	// Figure-eight plates: narrower between the pins.
	float waist = 1.0 - 0.34 * sin(3.14159 * f);
	float aa = fwidth(v) + 1e-4;
	float plate = 1.0 - smoothstep(waist - aa, waist + aa, v);
	vec3 col = outer ? vec3(0.58, 0.58, 0.6) : vec3(0.3, 0.3, 0.32);
	float fp = min(f, 1.0 - f);
	float pin = 1.0 - smoothstep(0.1, 0.15, length(vec2(fp, (UV.y - 0.5) * 0.8)));
	col = mix(col, vec3(0.82), pin * float(outer));
	// Grime and lube towards the edges.
	col *= 0.75 + 0.25 * (1.0 - v);
	ALBEDO = mix(vec3(0.03), col, plate);
	METALLIC = 0.85 * plate;
	ROUGHNESS = mix(0.8, 0.32, plate);
}
