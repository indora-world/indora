// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode cull_disabled, diffuse_burley;

// Birds: dark silhouettes, wings flap in the vertex shader. Size (span in m)
// comes from the instance scale, phase and rate from a hash of INSTANCE_ID.

varying float v_shade;

void vertex() {
	float size = length(MODEL_MATRIX[0].xyz);
	uint h = uint(INSTANCE_ID) * 2654435761u;
	h ^= h >> 13u;
	float phase = float(h & 1023u) / 1023.0 * 6.2832;
	float rate = (0.8 + 0.45 * float((h >> 10u) & 255u) / 255.0) * (size < 0.5 ? 13.0 : 6.0);
	// Glide now and then: flap amplitude drops for a few seconds.
	float glide = smoothstep(0.55, 0.8, sin(TIME * 0.35 + phase * 3.0));
	float flap = sin(TIME * rate + phase) * (1.0 - glide * 0.85);
	float span = abs(VERTEX.x);
	VERTEX.y += flap * span * 0.9 + span * 0.12;
	v_shade = 0.6 + 0.4 * span;
}

void fragment() {
	ALBEDO = vec3(0.045, 0.04, 0.038) * v_shade;
	ROUGHNESS = 0.8;
}
