// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

shader_type sky;

#include "res://shaders/gfx.gdshaderinc"
#ifdef GFX_LEAN
// Clouds at a quarter of the resolution. Time and eye come from SkyRig instead of
// TIME and POSITION: with those the engine renders the whole reflection cube map
// anew in every frame.
render_mode use_quarter_res_pass;
global uniform vec4 sky_eye;   // xyz: camera, w: seconds
#define AT_CLOUD_PASS AT_QUARTER_RES_PASS
#define CLOUD_COLOR QUARTER_RES_COLOR
#define SKY_TIME sky_eye.w
#define SKY_EYE sky_eye.xyz
#else
render_mode use_half_res_pass;
#define AT_CLOUD_PASS AT_HALF_RES_PASS
#define CLOUD_COLOR HALF_RES_COLOR
#define SKY_TIME TIME
#define SKY_EYE POSITION
#endif

// Physical-style atmosphere (Preetham/Rayleigh-Mie approximation, as in Godot's
// PhysicalSkyMaterial) plus ray-marched volumetric cumulus clouds.
// Clouds are rendered in the half-resolution pass and composited in the full pass,
// so the sun disk stays sharp. The radiance cubemap uses a cheaper march.

// --- atmosphere ---
uniform float rayleigh = 2.2;
uniform vec3 rayleigh_color : source_color = vec3(0.26, 0.41, 0.58);
uniform float mie = 0.005;
uniform float mie_eccentricity = 0.85;
uniform vec3 mie_color : source_color = vec3(0.85, 0.75, 0.62);
uniform float turbidity = 5.5;
uniform float sun_disk_scale = 1.4;
uniform vec3 ground_color : source_color = vec3(0.22, 0.24, 0.2);
uniform float exposure = 1.0;

// --- clouds ---
uniform sampler3D cloud_shape : filter_linear_mipmap, repeat_enable;
uniform sampler3D cloud_detail : filter_linear_mipmap, repeat_enable;
uniform sampler2D weather_tex : filter_linear_mipmap, repeat_enable;
uniform float coverage : hint_range(0.0, 1.0) = 0.45;
uniform float cloud_bottom = 1700.0;    // metres (world y)
uniform float cloud_top = 3600.0;
uniform float cloud_density = 0.03;     // extinction per metre at density 1
// TIME starts again after time_rollover_secs (project.godot). The way the wind goes until
// then is a whole number of every tile below, or all clouds would jump at that moment.
uniform vec2 wind = vec2(9.0, 3.0);     // m/s
uniform float shape_scale = 7200.0;     // metres per shape-noise tile
uniform float detail_scale = 800.0;
uniform float weather_scale = 36000.0;
uniform float sun_strength = 9.0;
uniform float ambient_strength = 0.9;
uniform float far_fade = 30000.0;       // clouds dissolve into the haze with distance
uniform int cloud_steps = 80;           // quality preset
uniform int cloud_light_steps = 5;
uniform float pixel_angle = 0.0024;     // radians per half-res pixel (70 deg fov, 540 rows)
// --- enchanted realm: a ringed planet and a small moon, stars, aurora ---
uniform float fantasy = 0.0;
uniform vec3 planet_dir = vec3(0.42, 0.3, -0.86);
uniform float planet_size = 0.1;        // angular radius (rad)
uniform vec3 planet_axis = vec3(0.25, 0.95, 0.18);
uniform vec3 moon_dir = vec3(0.62, 0.42, -0.66);
uniform float moon_size = 0.022;
uniform float stars = 0.0;              // 0 by day .. 1 at night (set by SkyRig)
uniform float moonlight = 0.0;          // 1 = LIGHT0 is the moon
uniform float aurora = 0.0;
uniform float daylight = 1.0;           // how bright the sky is behind the planet
const float SHAPE_RES = 128.0;          // voxels per noise tile
const float DETAIL_RES = 64.0;

const vec3 UP = vec3(0.0, 1.0, 0.0);
const float RAYLEIGH_ZENITH = 8.4e3;
const float MIE_ZENITH = 1.25e3;

float hg(float c, float g) {
	return 0.0795774715 * (1.0 - g * g) / pow(1.0 + g * g - 2.0 * g * c, 1.5);
}

vec3 atmosphere(vec3 dir, vec3 sun_dir, float sun_energy_in, vec3 sun_col, float sun_size, bool disk) {
	float zenith_angle = clamp(dot(UP, sun_dir), -1.0, 1.0);
	float sun_energy = max(0.0, 1.0 - exp(-((PI * 0.5) - acos(zenith_angle)))) * sun_energy_in;
	float sun_fade = 1.0 - clamp(1.0 - exp(sun_dir.y), 0.0, 1.0);
	float rayleigh_coef = rayleigh - (1.0 - sun_fade);
	vec3 beta_r = rayleigh_coef * rayleigh_color * 0.0001;
	vec3 beta_m = turbidity * mie * mie_color * 0.000434;
	float zenith = acos(max(0.0, dot(UP, dir)));
	float optical_mass = 1.0 / (cos(zenith) + 0.15 * pow(93.885 - degrees(zenith), -1.253));
	vec3 extinction = exp(-(beta_r * RAYLEIGH_ZENITH * optical_mass + beta_m * MIE_ZENITH * optical_mass));
	float cos_theta = dot(dir, sun_dir);
	float phase_r = (3.0 / (16.0 * PI)) * (1.0 + pow(cos_theta * 0.5 + 0.5, 2.0));
	vec3 beta_r_theta = beta_r * phase_r;
	vec3 beta_m_theta = beta_m * hg(cos_theta, mie_eccentricity);
	vec3 ratio = (beta_r_theta + beta_m_theta) / (beta_r + beta_m);
	vec3 lin = pow(sun_energy * ratio * (1.0 - extinction), vec3(1.5));
	lin *= mix(vec3(1.0), pow(sun_energy * ratio * extinction, vec3(0.5)), clamp(pow(1.0 - zenith_angle, 5.0), 0.0, 1.0));
	lin *= mix(ground_color, vec3(1.0), smoothstep(-0.1, 0.1, dot(UP, dir)));
	vec3 col = lin;
	if (disk) {
		float c1 = cos(sun_size * sun_disk_scale);
		float c2 = cos(sun_size * sun_disk_scale * 0.5);
		col += sun_energy * extinction * smoothstep(c1, c2, cos_theta) * sun_col;
	}
	col = pow(max(col, vec3(0.0)), vec3(1.0 / (1.2 + 1.2 * sun_fade)));
	return col * exposure;
}

float remap(float v, float lo, float hi, float nlo, float nhi) {
	return nlo + (v - lo) / max(hi - lo, 1e-4) * (nhi - nlo);
}

// Cloud density at world position p (0..1). `cheap` skips the detail erosion.
// `foot` is the size (m) of the volume one sample stands for: the noise is read at
// the matching mip level, explicitly, because texture derivatives are undefined
// inside the march loop (that gave 2x2-pixel speckle at the cloud edges).
float cloud_at(vec3 p, bool cheap, float t, float foot) {
	float h = (p.y - cloud_bottom) / (cloud_top - cloud_bottom);
	if (h < 0.0 || h > 1.0) {
		return 0.0;
	}
	vec3 q = p + vec3(wind.x, 0.0, wind.y) * t;
	float weather = textureLod(weather_tex, q.xz / weather_scale, max(log2(foot / (weather_scale / 512.0)), 0.0)).r;
	// Cumulus profile: flat-ish base, rounded tops; denser weather -> taller clouds.
	float tall = mix(0.45, 1.0, weather);
	float profile = smoothstep(0.0, 0.08, h) * (1.0 - smoothstep(tall * 0.55, tall, h));
	vec4 s = textureLod(cloud_shape, q / shape_scale, max(log2(foot / (shape_scale / SHAPE_RES)), 0.0));
	float fbm = s.g * 0.625 + s.b * 0.25 + s.a * 0.125;
	float base = remap(s.r, fbm - 1.0, 1.0, 0.0, 1.0);
	float cov = clamp(coverage * mix(0.55, 1.35, weather), 0.0, 1.0);
	float d = remap(base * profile, 1.0 - cov, 1.0, 0.0, 1.0);
	d = clamp(d, 0.0, 1.0) * cov;
	if (d <= 0.0 || cheap) {
		return d;
	}
	vec3 dq = q / detail_scale + vec3(0.0, -t * 0.01, 0.0);
	float lod_d = log2(foot / (detail_scale / DETAIL_RES));
	vec3 n = textureLod(cloud_detail, dq, max(lod_d, 0.0)).rgb;
	float detail = n.r * 0.625 + n.g * 0.25 + n.b * 0.125;
	detail = mix(detail, 1.0 - detail, clamp(h * 4.0, 0.0, 1.0)); // wispy bottoms, billowy tops
	// Blurred (far) detail averages to mid grey: erode less so far clouds keep their mass.
	float erode = 0.4 * (1.0 - smoothstep(2.0, 5.0, lod_d) * 0.5);
	// Thin wisps and leftovers of the erosion would float beside the clouds as specks:
	// fade whatever has no solid cloud around it.
	float core = smoothstep(0.04, 0.3, d);
	d = clamp(remap(d, detail * erode, 1.0, 0.0, 1.0), 0.0, 1.0);
	return d * smoothstep(0.0, 0.06, d) * core;
}

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

// Returns (in-scattered light, transmittance).
vec4 march_clouds(vec3 ro, vec3 rd, vec3 sun_dir, vec3 sun_light, vec3 ambient, int steps, int light_steps, float jitter, float t) {
	if (rd.y < 0.003) {
		return vec4(0.0, 0.0, 0.0, 1.0);
	}
	float t0 = max((cloud_bottom - ro.y) / rd.y, 0.0);
	float t1 = (cloud_top - ro.y) / rd.y;
	if (t0 > far_fade * 3.0) {
		return vec4(0.0, 0.0, 0.0, 1.0);
	}
	t1 = min(t1, t0 + 5000.0);
	float dt = (t1 - t0) / float(steps);
	float mu = dot(rd, sun_dir);
	float phase = mix(hg(mu, 0.7), hg(mu, -0.2), 0.35) + 0.08;
	float T = 1.0;
	vec3 L = vec3(0.0);
	float light_step = (cloud_top - cloud_bottom) * 0.35 / float(light_steps) / max(sun_dir.y, 0.25);
	for (int i = 0; i < steps; i++) {
		float tt = t0 + (float(i) + jitter) * dt;
		vec3 p = ro + rd * tt;
		// Footprint: the pixel's width at this distance, or the step length if longer.
#ifdef GFX_LEAN
		float foot = max(tt * pixel_angle * 2.0, dt * 0.45);
#else
		float foot = max(tt * pixel_angle, dt * 0.12);
#endif
		float d = cloud_at(p, false, t, foot);
		if (d > 0.002) {
			float od = 0.0;
			for (int j = 0; j < light_steps; j++) {
				od += cloud_at(p + sun_dir * light_step * (float(j) + 0.5), true, t, max(foot, light_step * 0.5)) * light_step;
			}
			float tau = od * cloud_density;
			float beer = exp(-tau) + 0.35 * exp(-tau * 0.25);      // multiple-scattering approx.
			float powder = 1.0 - exp(-tau * 2.0 - d * 0.5);
			float hfrac = clamp((p.y - cloud_bottom) / (cloud_top - cloud_bottom), 0.0, 1.0);
			vec3 sun_part = sun_light * beer * mix(0.6, 1.0, powder) * phase * sun_strength;
			vec3 amb_part = ambient * mix(0.2, 1.0, hfrac * hfrac) * ambient_strength;
			float sigma = d * cloud_density;
			float ts = exp(-sigma * dt);
			L += T * (sun_part + amb_part) * (1.0 - ts);
			T *= ts;
			if (T < 0.02) {
				break;
			}
		}
	}
	float fade = exp(-t0 / far_fade) * smoothstep(0.003, 0.05, rd.y);
	return vec4(L * fade, mix(1.0, T, fade));
}

float hash13(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

// Planet (with rings) and moon in the sky; rgb premultiplied by alpha.
vec4 heavens(vec3 dir, vec3 sun_dir) {
	vec4 outc = vec4(0.0);
	vec3 pd = normalize(planet_dir);
	float cd = dot(dir, pd);
	if (cd > 0.9) {
		vec3 right = normalize(cross(pd, vec3(0.0, 1.0, 0.0)));
		vec3 up = cross(right, pd);
		vec2 q = vec2(dot(dir, right), dot(dir, up)) / planet_size;
		float r2 = dot(q, q);
		vec3 axis = normalize(planet_axis);
		// Ring plane (orthographic): depth towards the viewer where the ray meets it.
		float rz = (q.x * dot(right, axis) + q.y * dot(up, axis)) / max(abs(dot(pd, axis)), 0.05) * sign(dot(pd, axis));
		vec3 rp = q.x * right + q.y * up - rz * pd;
		float rr = length(rp);
		float ring_band = smoothstep(1.38, 1.42, rr) * (1.0 - smoothstep(2.25, 2.32, rr));
		ring_band *= 0.55 + 0.45 * sin(rr * 38.0) * sin(rr * 11.0 + 1.0);
		ring_band *= 1.0 - 0.8 * (smoothstep(1.78, 1.8, rr) - smoothstep(1.86, 1.88, rr));   // the gap
		float ring_lit = 0.35 + 0.65 * clamp(dot(sun_dir, axis) * sign(dot(-pd, axis)) * 0.5 + 0.6, 0.0, 1.0);
		vec3 ring_col = mix(vec3(0.92, 0.84, 0.74), vec3(0.78, 0.7, 0.86), smoothstep(1.6, 2.2, rr)) * ring_lit;
		float aa = fwidth(r2) + 1e-4;
		float disc = 1.0 - smoothstep(1.0 - aa, 1.0 + aa, r2);
		vec4 ring = vec4(ring_col * ring_band * 0.75, ring_band * 0.75);
		vec4 body = vec4(0.0);
		if (disc > 0.0) {
			float z = sqrt(max(1.0 - r2, 0.0));
			vec3 n = normalize(q.x * right + q.y * up - z * pd);
			float lat = dot(n, axis);
			float band = sin(lat * 16.0 + sin(lat * 5.0 + dot(n, right) * 2.0) * 1.2) * 0.5 + 0.5;
			vec3 c = mix(vec3(0.96, 0.84, 0.7), vec3(0.88, 0.58, 0.46), band);
			c = mix(c, vec3(0.72, 0.62, 0.9), smoothstep(0.55, 0.9, abs(lat)));
			float lit = clamp(dot(n, sun_dir) * 0.9 + 0.12, 0.0, 1.0);
			float rim = pow(1.0 - z, 3.0);
			c = c * (lit * 1.25 + 0.05) + vec3(0.6, 0.7, 1.0) * rim * 0.35 * lit;
			body = vec4(c, disc);
		}
		// Ring in front of the planet if it is nearer to the viewer than the disc.
		float front = step(0.0, rz);
		outc = vec4(body.rgb * body.a * (1.0 - ring.a * front) + ring.rgb * (1.0 - body.a * (1.0 - front)), clamp(body.a + ring.a * (1.0 - body.a * (1.0 - front)), 0.0, 1.0));
	}
	vec3 md = normalize(moon_dir);
	float cm = dot(dir, md);
	if (cm > 0.99) {
		vec3 right = normalize(cross(md, vec3(0.0, 1.0, 0.0)));
		vec3 up = cross(right, md);
		vec2 q = vec2(dot(dir, right), dot(dir, up)) / moon_size;
		float r2 = dot(q, q);
		float disc = 1.0 - smoothstep(0.96, 1.04, r2);
		if (disc > 0.0) {
			float z = sqrt(max(1.0 - r2, 0.0));
			vec3 n = normalize(q.x * right + q.y * up - z * md);
			float crater = hash13(floor(n * 9.0 + 3.0)) * 0.25 + hash13(floor(n * 23.0)) * 0.12;
			vec3 c = vec3(0.86, 0.9, 0.96) * (1.0 - crater) * (clamp(dot(n, sun_dir) * 0.95 + 0.08, 0.0, 1.0) * 1.3 + 0.04);
			outc = vec4(outc.rgb * (1.0 - disc) + c * disc, max(outc.a, disc));
		}
	}
	return outc;
}

// One layer of hashed stars: `cells` per radian, `keep` = share of cells with a star.
vec3 star_layer(vec3 dir, float cells, float keep, float size, float gain, float salt) {
	vec3 d = dir * cells;
	vec3 cell = floor(d);
	float h = hash13(cell + salt);
	if (h < 1.0 - keep) {
		return vec3(0.0);
	}
	float k = (h - (1.0 - keep)) / keep;             // 0..1: brightness rank within the layer
	vec3 jit = vec3(hash13(cell + 3.1), hash13(cell + 5.7), hash13(cell + 9.3)) * 0.5 + 0.25;
	vec3 f = fract(d) - jit;
	float star = exp(-dot(f, f) / (size * size));
	float tw = 0.75 + 0.25 * sin(SKY_TIME * (1.5 + k * 7.0) + h * 80.0);
	vec3 tint = mix(vec3(1.0, 0.82, 0.68), vec3(0.72, 0.84, 1.0), hash13(cell + 7.0));
	return tint * star * tw * (0.25 + k * k * 1.6) * gain;
}

vec3 night_sky(vec3 dir) {
	vec3 col = vec3(0.0);
	if (stars > 0.0 && dir.y > 0.0) {
		float horizon = smoothstep(0.0, 0.12, dir.y);
		// A band of the galaxy across the sky: denser faint stars and a soft glow.
		vec3 band_n = normalize(vec3(0.35, 0.55, 0.76));
		float band = exp(-pow(dot(dir, band_n) / 0.2, 2.0));
		float dust = textureLod(cloud_detail, dir * 1.7 + 0.3, 0.0).r;
		vec3 glow = mix(vec3(0.32, 0.3, 0.5), vec3(0.55, 0.42, 0.6), dust) * band * smoothstep(0.35, 0.75, dust) * 0.09;
		vec3 st = star_layer(dir, 260.0, 0.035, 0.12, 2.2, 0.0);
		st += star_layer(dir, 480.0, 0.04 + 0.16 * band, 0.18, 0.7, 11.0);
		col += (st + glow) * stars * horizon;
	}
	if (aurora > 0.0 && dir.y > 0.0) {
		float az = atan(dir.x, dir.z);
		float v = dir.y;
		float curtain = textureLod(cloud_detail, vec3(az * 0.6, 0.3, SKY_TIME * 0.004), 0.0).r;
		curtain = smoothstep(0.4, 0.75, curtain);
		float streak = 0.55 + 0.45 * textureLod(cloud_detail, vec3(az * 7.0, v * 0.3, SKY_TIME * 0.01), 0.0).g;
		float base = 0.2 + 0.1 * textureLod(cloud_detail, vec3(az * 1.3, 0.7, SKY_TIME * 0.003), 0.0).b;
		float prof = smoothstep(base, base + 0.05, v) * (1.0 - smoothstep(base + 0.08, base + 0.45, v));
		vec3 ac = mix(vec3(0.15, 1.0, 0.6), vec3(0.85, 0.3, 1.0), smoothstep(base + 0.05, base + 0.38, v));
		col += ac * curtain * streak * prof * aurora * 1.4;
	}
	return col;
}

// The moon as LIGHT0: a disc with dark seas, and the glow of the air around it.
vec3 moon(vec3 dir, vec3 to_moon) {
	float c = dot(dir, to_moon);
	vec3 col = vec3(0.5, 0.62, 0.9) * (0.10 * exp((c - 1.0) * 60.0) + 0.16 * exp((c - 1.0) * 900.0));
	if (c > 0.999) {
		vec3 right = normalize(cross(to_moon, UP));
		vec2 q = vec2(dot(dir, right), dot(dir, cross(right, to_moon))) / 0.017;
		float r = length(q);
		float disc = 1.0 - smoothstep(0.93, 1.0, r);
		float seas = textureLod(cloud_detail, vec3(q * 0.16 + 0.4, 0.2), 0.0).r * 0.7 + textureLod(cloud_detail, vec3(q * 0.5, 0.6), 0.0).g * 0.3;
		col = mix(col, vec3(1.0, 0.96, 0.88) * mix(0.75, 2.1, smoothstep(0.3, 0.62, seas)) * (1.0 - 0.25 * r * r), disc);
	}
	return col;
}

void sky() {
	vec3 sun_dir = LIGHT0_ENABLED ? normalize(LIGHT0_DIRECTION) : vec3(0.0, -1.0, 0.0);
	float energy = LIGHT0_ENABLED ? LIGHT0_ENERGY : 0.0;
	vec3 sun_col = LIGHT0_ENABLED ? LIGHT0_COLOR : vec3(0.0);
	float sun_size = LIGHT0_ENABLED ? LIGHT0_SIZE : 0.01;
	if (AT_CLOUD_PASS || AT_CUBEMAP_PASS) {
		// Light reaching the clouds: the sun reddened by the air, plus the sky dome.
		vec3 sun_light = sun_col * energy * clamp(sun_dir.y * 6.0 + 0.3, 0.0, 1.0);
		vec3 ambient = atmosphere(normalize(vec3(0.0, 1.0, 0.0)), sun_dir, energy, sun_col, sun_size, false) * 0.6
				+ atmosphere(normalize(vec3(sun_dir.x, 0.15, sun_dir.z)), sun_dir, energy, sun_col, sun_size, false) * 0.4;
		vec3 ro = SKY_EYE;
		vec4 cl;
		if (AT_CUBEMAP_PASS) {
			cl = march_clouds(ro, EYEDIR, sun_dir, sun_light, ambient, 14, 2, 0.5, SKY_TIME);
			vec3 sky_col = atmosphere(EYEDIR, sun_dir, energy, sun_col, sun_size, false);
			COLOR = sky_col * cl.a + cl.rgb;
		} else {
			// Interleaved gradient noise: an even dither the eye (and TAA) smooths out.
			vec2 px = floor(FRAGCOORD.xy);   // the half-res target's own pixels
			// Offset per frame (golden ratio) so TAA averages the dither away.
#ifdef GFX_LEAN
			float jitter = 0.5;   // nothing smooths a dither away here: softer noise instead (foot)
#else
			float jitter = fract(52.9829189 * fract(dot(px, vec2(0.06711056, 0.00583715))) + fract(TIME * 60.0) * 0.618034);
#endif
			cl = march_clouds(ro, EYEDIR, sun_dir, sun_light, ambient, cloud_steps, cloud_light_steps, jitter, SKY_TIME);
			COLOR = cl.rgb;
			ALPHA = cl.a;
		}
	} else {
		vec4 cl = CLOUD_COLOR;
		vec3 sky_col = atmosphere(EYEDIR, sun_dir, energy, sun_col, sun_size, moonlight <= 0.0);
		if (stars > 0.0 && fantasy <= 0.0) {
			sky_col += night_sky(EYEDIR) + moon(EYEDIR, sun_dir) * moonlight;
		}
		if (fantasy > 0.0) {
			// Behind the clouds: stars and aurora, then the planet and moon (veiled by
			// the bright day sky, like the moon by day).
			sky_col += night_sky(EYEDIR);
			vec4 h = heavens(EYEDIR, sun_dir);
			float veil = mix(0.35, 0.0, 1.0 - daylight);
			sky_col = sky_col * (1.0 - h.a * (1.0 - veil)) + h.rgb * mix(1.6, 0.9, 1.0 - daylight) * (1.0 - veil) * exposure;
		}
		// Moonlit air and clouds are blue, not the grey-green of a faint day sky.
		COLOR = (sky_col * cl.a + cl.rgb) * mix(vec3(1.0), vec3(0.62, 0.78, 1.2), moonlight);
	}
}
