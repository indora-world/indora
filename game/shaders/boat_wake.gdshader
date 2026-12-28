// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type spatial;
render_mode blend_mix, unshaded, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;

// What a boat does to the water (BoatWake): foam and a soft shadow round the hull,
// the wave at the bow with its two ridges running out behind it, and the churned
// trail the hull leaves. One flat quad round the boat, drawn over the water.
// The pattern stands still in the water: it streams aft as `travel` grows.

uniform float speed = 0.0;        // 0 .. 1.3, the boat's pace over 4 m/s
uniform float travel = 0.0;       // metres the boat has run, wrapped
uniform float day = 1.0;
uniform vec2 hull = vec2(3.2, 0.14);     // half length and half beam at the waterline
uniform vec2 extent = vec2(6.0, 30.0);   // the quad: half width, length aft of the middle
uniform float rough = 0.0;        // white water: the ridges are lost in it
uniform float strength = 1.0;     // a scull hardly leaves a wake, a raft does
uniform sampler2D noise_tex : filter_linear_mipmap, repeat_enable;

varying vec2 lp;                  // metres from the middle of the boat, +y to the stern

void vertex() {
	lp = VERTEX.xz;
}

void fragment() {
	vec2 p = lp;
	float s = speed;
	float zb = p.y + hull.x;             // metres aft of the stem
	float behind = p.y - hull.x;         // metres aft of the stern

	// The hull at the waterline: a thin collar of foam and the shade it casts.
	float e = length(vec2(p.x / (hull.y + 0.08), p.y / (hull.x + 0.2)));
	float lap = texture(noise_tex, vec2(p.x * 1.4, p.y * 0.5 - travel * 0.3)).r;
	float rim = smoothstep(1.5, 1.1, e) * smoothstep(0.9, 1.1, e);
	float rim_foam = rim * (0.15 + 0.85 * s) * smoothstep(0.3, 0.95, lap) * 0.8;
	float shade = smoothstep(2.2, 1.0, e) * 0.12;

	// The bow wave: foam at the stem and two ridges (19.5 degrees to the boat's line).
	float bow = exp(-pow(p.x / (0.25 + hull.y), 2.0)) * exp(-pow((zb + 0.05) / 0.45, 2.0));
	float run = max(zb, 0.0);
	float off = abs(p.x) - run * 0.354 - hull.y * 0.6;
	float ridge = exp(-pow(off / (0.07 + 0.03 * run), 2.0)) * smoothstep(-0.5, 0.5, zb) * exp(-run * 0.17);
	float streak = texture(noise_tex, vec2(abs(p.x) * 0.9, (p.y - travel) * 0.5)).r;
	float broken = smoothstep(0.3, 0.95, streak + ridge * 0.25);
	float vee = ridge * broken * s * strength * 0.6 * (1.0 - rough * 0.8);

	// The trail: turbulent, widening, thinning out.
	float half_w = 0.16 + hull.y + behind * 0.055;
	float band = smoothstep(half_w, half_w * 0.3, abs(p.x)) * smoothstep(-0.3, 0.9, behind) * exp(-max(behind, 0.0) * 0.15);
	float lace = texture(noise_tex, vec2(p.x * 1.1, (p.y - travel) * 0.42) + 0.3).r;
	float fine = texture(noise_tex, vec2(p.x * 2.4 + 0.5, (p.y - travel) * 0.85)).r;
	float trail = band * smoothstep(0.35, 1.0, lace * 0.65 + fine * 0.45) * (0.3 + 0.7 * s) * strength * 0.6 * (1.0 - rough * 0.6);
	// Water that has been churned lies flat for a while: a faint dark slick under the foam.
	float slick = band * 0.07 * (0.4 + s) * strength;

	float foam = clamp(rim_foam + vee * 0.8 + bow * s * 0.7 * (0.4 + 0.6 * strength) + trail * 0.7, 0.0, 1.0);
	// The quad fades out at its edges.
	float edge = smoothstep(extent.x, extent.x * 0.6, abs(p.x)) * smoothstep(extent.y, extent.y * 0.7, p.y + 0.0)
		* smoothstep(-hull.x - 3.8, -hull.x - 2.6, p.y);
	float dark = clamp(shade + slick, 0.0, 1.0);
	float a = clamp(foam + dark * (1.0 - foam), 0.0, 1.0) * edge;
	vec3 white = vec3(0.92, 0.96, 0.97) * mix(0.16, 1.0, day);
	vec3 low = vec3(0.02, 0.05, 0.06) * mix(0.3, 1.0, day);
	ALBEDO = mix(low, white, foam / max(foam + dark * (1.0 - foam), 0.001));
	ALPHA = a;
}
