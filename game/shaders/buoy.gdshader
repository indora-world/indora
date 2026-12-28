// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;

// Course buoys (WaterWorld): bob and lean on the water.

uniform vec3 col : source_color = vec3(1.0, 0.35, 0.05);

void vertex() {
	float ph = float(INSTANCE_ID) * 1.7;
	float lean = sin(TIME * 1.3 + ph) * 0.09;
	VERTEX.x += VERTEX.y * lean;
	VERTEX.z += VERTEX.y * sin(TIME * 1.1 + ph * 2.0) * 0.07;
	VERTEX.y += sin(TIME * 1.8 + ph) * 0.05;
}

void fragment() {
	ALBEDO = col;
	ROUGHNESS = 0.3;
	EMISSION = col * 0.12;
}
