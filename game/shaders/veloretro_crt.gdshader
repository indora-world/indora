// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type canvas_item;

// véloretro pass 2 (over HUD, under menus): curved late-90s CRT glass tube
// with rounded dark bezel, 240p luminance-reactive scanlines, subtle vertical
// RGB aperture grille, edge phosphor convergence, warm halation bloom, and
// CRT power-on / degauss animations.

uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float power_t : hint_range(0.0, 1.0) = 1.0;
uniform float degauss : hint_range(0.0, 1.0) = 0.0;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// Signed distance to a rounded rectangle centered at origin with half-size b and radius r.
float sd_round_rect(vec2 p, vec2 b, float r) {
	vec2 q = abs(p) - b + vec2(r);
	return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

void fragment() {
	vec2 p = SCREEN_UV * 2.0 - 1.0;

	// Slight inward inset so corner HUD cards stay completely inside the curved CRT bezel.
	vec2 ps = p * 1.032;
	float r2 = dot(ps, ps);
	vec2 warped = ps * (1.0 + 0.052 * r2);

	// Brief magnetic degauss wobble right after turning the tube on.
	if (degauss > 0.001) {
		warped.x += sin(warped.y * 15.0 - TIME * 36.0) * 0.020 * degauss;
		warped.y += cos(warped.x * 11.0 + TIME * 28.0) * 0.007 * degauss;
	}

	// CRT power-on / power-off vertical beam expansion & collapse.
	float open_y = smoothstep(0.18, 0.95, power_t);
	float open_x = smoothstep(0.02, 0.36, power_t);
	vec2 beam_p = warped;
	beam_p.y /= max(open_y, 0.012);
	beam_p.x /= max(open_x, 0.025);
	vec2 cuv = beam_p * 0.5 + 0.5;

	// Rounded CRT glass opening & dark monitor bezel.
	float d_bezel = sd_round_rect(warped, vec2(0.992, 0.992), 0.068);
	float glass_mask = 1.0 - smoothstep(-0.006, 0.008, d_bezel);

	// Subtle dark charcoal TV bezel with faint inner plastic rim reflection.
	float rim = exp(-abs(d_bezel - 0.006) * 90.0) * (0.65 + 0.35 * clamp(-warped.y - warped.x * 0.4, -1.0, 1.0));
	vec3 bezel_col = vec3(0.024, 0.026, 0.031) + vec3(0.045, 0.050, 0.058) * rim;

	// Sample the curved CRT screen with subtle edge RGB convergence error.
	vec2 safe_uv = clamp(cuv, vec2(0.001), vec2(0.999));
	float edge = smoothstep(0.18, 1.18, length(warped));
	float ca = 0.0005 + 0.0015 * edge + 0.0048 * degauss;

	float r_ch = textureLod(screen_tex, clamp(safe_uv + vec2(ca, 0.0), vec2(0.001), vec2(0.999)), 0.0).r;
	float g_ch = textureLod(screen_tex, safe_uv, 0.0).g;
	float b_ch = textureLod(screen_tex, clamp(safe_uv - vec2(ca, 0.0), vec2(0.001), vec2(0.999)), 0.0).b;
	vec3 col = vec3(r_ch, g_ch, b_ch);

	// Soft phosphor halation / bloom around bright highlights and HUD numerals.
	vec2 px = SCREEN_PIXEL_SIZE;
	vec3 halo = (
		textureLod(screen_tex, clamp(safe_uv + vec2(px.x * 2.4, 0.0), vec2(0.001), vec2(0.999)), 0.0).rgb +
		textureLod(screen_tex, clamp(safe_uv - vec2(px.x * 2.4, 0.0), vec2(0.001), vec2(0.999)), 0.0).rgb +
		textureLod(screen_tex, clamp(safe_uv + vec2(0.0, px.y * 1.8), vec2(0.001), vec2(0.999)), 0.0).rgb +
		textureLod(screen_tex, clamp(safe_uv - vec2(0.0, px.y * 1.8), vec2(0.001), vec2(0.999)), 0.0).rgb
	) * 0.25;
	float halo_luma = dot(halo, vec3(0.299, 0.587, 0.114));
	col += halo * smoothstep(0.45, 1.0, halo_luma) * 0.24;

	// 240p luminance-reactive horizontal scanlines (bright phosphors swell slightly).
	float luma = dot(col, vec3(0.299, 0.587, 0.114));
	float scan_wave = 0.5 + 0.5 * sin(safe_uv.y * 240.0 * 6.2831853 - 1.5707963);
	float scan_depth = mix(0.29, 0.12, clamp(luma, 0.0, 1.0));
	col *= (1.0 - scan_depth * (1.0 - scan_wave)) * 1.13;

	// Fine vertical RGB phosphor aperture grille (subtle so text stays crisp).
	float triad = mod(floor(FRAGCOORD.x), 3.0);
	vec3 grille = triad < 0.5 ? vec3(1.10, 0.94, 0.94) : (triad < 1.5 ? vec3(0.94, 1.10, 0.94) : vec3(0.94, 0.94, 1.10));
	col *= mix(vec3(1.0), grille, 0.16);

	// Faint 60 Hz rolling sync hum bar + delicate analog signal grain.
	float hum = smoothstep(0.90, 1.0, sin(safe_uv.y * 6.2831853 - TIME * 1.35));
	col *= 1.0 + 0.028 * hum;
	float grain = (hash12(floor(FRAGCOORD.xy * 0.5) + floor(TIME * 30.0) * 17.3) - 0.5) * 0.022;
	col += vec3(grain);

	// Magnetic degauss rainbow shimmer right after switching on.
	if (degauss > 0.001) {
		float ring = sin(length(warped) * 18.0 - TIME * 22.0);
		vec3 tint = 0.5 + 0.5 * cos(vec3(0.0, 2.094, 4.188) + ring * 2.4 + warped.x * 4.0);
		col = mix(col, col * (0.65 + 0.70 * tint), degauss * 0.42);
	}

	// Curved-glass corner vignette & faint overhead glass reflection glint.
	float vig = 1.0 - 0.24 * pow(clamp(length(warped * vec2(0.84, 0.90)), 0.0, 1.5), 2.6);
	col *= clamp(vig, 0.45, 1.0);
	float sheen = exp(-dot(warped - vec2(-0.48, -0.58), warped - vec2(-0.48, -0.58)) * 2.8);
	col += vec3(0.022, 0.026, 0.032) * sheen;

	// Power-on/off electron beam flash when collapsing or expanding.
	float in_beam = step(0.0, cuv.x) * step(cuv.x, 1.0) * step(0.0, cuv.y) * step(cuv.y, 1.0);
	col *= in_beam;
	if (power_t < 0.99) {
		float line_glow = exp(-abs(warped.y) * mix(90.0, 14.0, open_y)) * exp(-abs(warped.x) * mix(10.0, 0.2, open_x));
		float flash = (1.0 - open_y) * smoothstep(0.0, 0.14, power_t);
		col += vec3(0.85, 0.94, 1.0) * line_glow * flash * 2.2;
	}

	vec3 final_col = mix(bezel_col, clamp(col, 0.0, 1.0), glass_mask);
	COLOR = vec4(final_col, 1.0);
}
