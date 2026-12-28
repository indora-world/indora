// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode diffuse_burley;

// Motor vehicles (models from tools/blender_vehicles.py): the colour map holds
// everything except the paint, the mask says how much paint a texel carries and
// where the lamps are. Any paint colour fits, with clean edges around glass,
// rubber and trim. Lit like the other actors (terrain horizon, cloud shadows).

#include "res://shaders/horizon.gdshaderinc"

uniform sampler2D color_tex : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D mask_tex : hint_default_black, filter_linear_mipmap_anisotropic; // r paint (0.5 = full), g head, b tail
uniform sampler2D orm_tex : hint_default_white, filter_linear_mipmap_anisotropic;  // g roughness, b metal
uniform sampler2D normal_tex : hint_roughness_normal, filter_linear_mipmap_anisotropic;
uniform vec3 paint : source_color = vec3(0.6);
uniform float paint_roughness = 0.24;
uniform float paint_metallic = 0.25;
uniform float wet = 0.0;
// Lamp brightness, set by VehicleModel.
uniform vec3 head_col : source_color = vec3(1.0, 0.96, 0.88);
uniform vec3 tail_col : source_color = vec3(1.0, 0.06, 0.03);
uniform float head_energy = 0.0;
uniform float tail_energy = 0.0;

varying float v_sun;
varying float v_coat;

void fragment() {
	vec4 mask = texture(mask_tex, UV);
	vec3 base = texture(color_tex, UV).rgb;
	float share = mask.r * 2.0;
	float cover = clamp(share, 0.0, 1.0);
	ALBEDO = base + paint * share;
	vec3 orm = texture(orm_tex, UV).rgb;
	ROUGHNESS = mix(orm.g, paint_roughness, cover);
	METALLIC = mix(orm.b, paint_metallic, cover);
	NORMAL_MAP = texture(normal_tex, UV).rgb;
	// Lacquer: the sky mirrors on top of the colour, more at flat angles.
	v_coat = cover;
	CLEARCOAT = cover;
	CLEARCOAT_ROUGHNESS = 0.06;
	float lum = dot(base, vec3(0.3, 0.55, 0.15));
	// The threshold drops what texture compression leaks from the paint mask.
	float head = smoothstep(0.2, 0.7, mask.g);
	float tail = smoothstep(0.2, 0.7, mask.b);
	EMISSION = head_col * head * head_energy * (0.08 + lum * lum * 1.6) + tail_col * tail * tail_energy * (0.35 + base.r * 0.8);
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_sun = hz_sun(wp, 0.018) * cloud_shadow(wp, TIME);
	AO = mix(0.5, 1.0, hz_sky_vis(wp));
	AO_LIGHT_AFFECT = 0.0;
}

void light() {
	float vis = ATTENUATION;
	if (LIGHT_IS_DIRECTIONAL) {
		vis *= v_sun;
	}
	vec2 b = sun_brdf(NORMAL, LIGHT, VIEW, ROUGHNESS);
	DIFFUSE_LIGHT += b.x * vis * LIGHT_COLOR * (1.0 - METALLIC);
	SPECULAR_LIGHT += b.y * vis * LIGHT_COLOR * mix(1.0, 8.0, METALLIC) * mix(vec3(1.0), ALBEDO, METALLIC);
	// The sun's small sharp glint in the lacquer.
	vec2 c = sun_brdf(NORMAL, LIGHT, VIEW, 0.12);
	SPECULAR_LIGHT += c.y * vis * LIGHT_COLOR * v_coat * 0.6;
}
