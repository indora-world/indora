// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;

// A dog leash between two points: a unit tube (along y, 0..1) bent into a curve
// that hangs through by `sag` metres. Points are in the node's own space.

uniform vec3 from_p;
uniform vec3 to_p;
uniform float sag = 0.1;
uniform vec3 col : source_color = vec3(0.3, 0.1, 0.08);

void vertex() {
	float t = VERTEX.y;
	vec3 p = mix(from_p, to_p, t);
	p.y -= sag * 4.0 * t * (1.0 - t);
	vec3 along = normalize(to_p - from_p - vec3(0.0, sag * 4.0 * (1.0 - 2.0 * t), 0.0));
	vec3 side = normalize(cross(along, abs(along.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0)));
	vec3 up = cross(side, along);
	NORMAL = normalize(side * NORMAL.x + up * NORMAL.z);
	VERTEX = p + side * VERTEX.x + up * VERTEX.z;
}

void fragment() {
	ALBEDO = col;
	ROUGHNESS = 0.7;
}
