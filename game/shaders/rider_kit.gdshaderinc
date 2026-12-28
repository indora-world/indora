// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

		// The clothes of a rider: part of fragment() in actor.gdshader. All lengths in
		// metres along the cloth, see garments.gdshaderinc and tools/rider_garments.py.
		float worn = step(-4.0, v_torso.y);                  // helmet, glasses and hair are not dressed
		float mid_u = v_torso.x;                             // from the centre line
		float hem = v_torso.y;                               // up from the hem of the jersey
		float arm_u = v_torso.z;                             // from the outside of the arm
		float cuff = v_torso.w;                              // up from the end of the sleeve
		float side = v_leg.x;                                // from the side of body and leg
		float band = v_leg.y;                                // up from the end of the shorts
		float below = v_leg.w;                               // down from the edge of the collar
		float left = v_rest_pos.x < 0.0 ? -1.0 : 1.0;
		float ahead = v_leg.z < 0.0 ? -1.0 : 1.0;            // front or back of the body
		float armhole = garment_arm(v_rest_pos);
		float on_arm = g_edge(armhole, px);
		float off_arm = 1.0 - on_arm;

		float in_neck = worn * (1.0 - g_edge(below, px)) * off_arm;
		float jersey = worn * g_edge(below, px) * mix(g_edge(hem, px), g_edge(cuff, px), on_arm);
		float shorts = worn * off_arm * (1.0 - g_edge(hem, px)) * g_edge(band, px);
		float foot = worn * off_arm * (1.0 - g_edge(band + garment_ends.y, px));
		float hand = worn * on_arm * (1.0 - g_edge(cuff + garment_ends.x, px));
		bare = max(worn - in_neck - jersey - shorts - foot - hand, 0.0);

		// Skin. Head and fingers are painted, a mask says where they are skin.
		float painted = clamp(1.0 - worn + in_neck + hand, 0.0, 1.0);
		if (use_skin_mask) {
			ALBEDO = mix(ALBEDO, skin_tint.rgb * garment_detail(lum, skin_ref_lum), texture(skin_mask, UV).r * painted);
		}
		// The paint next to the borders is stained by the cloth beside it.
		float clear = min(min(abs(cuff), abs(cuff + garment_ends.x)) + 9.0 * off_arm,
				min(abs(band), abs(band + garment_ends.y)) + 9.0 * on_arm);
		float tone = mix(1.0, clamp(lum / skin_ref_lum, 0.8, 1.2), 0.55 * smoothstep(0.012, 0.04, clear));
		float cold = 1.0 - smoothstep(0.10, 0.22, (raw.r - raw.b) / max(raw.r, 0.02));
		float collar_skin = in_neck * max(smoothstep(-0.014, -0.005, below), cold * smoothstep(-0.050, -0.030, below));
		ALBEDO = mix(ALBEDO, skin_tint.rgb * tone, max(bare, collar_skin));
		bare = max(bare, collar_skin);

		vec3 jersey_base = kit_tint.rgb;
		vec3 jersey_ink = jersey_pattern_col.rgb;
		float stitch = 0.0;
		float seam = 0.0;
		float shut = 0.0;        // shadow in slits and under edges
		if (jersey > 0.0) {
			// Seen from in front, from behind and from the side a print reads left to right.
			vec2 p;
			float t;
			if (armhole > 0.0) {
				p = garment_tube(v_rest_pos, 0) * vec2(-left, 1.0);
				t = clamp(cuff / 0.20, 0.0, 1.0);
			} else {
				float face = v_rest_pos.y > garment_armhole.y + 0.05 ? (v_rest_pos.z > garment_torso.w ? 1.0 : -1.0) : ahead;
				p = garment_body(v_rest_pos) * vec2(left * face, 1.0);
				t = clamp(hem / garment_ends.w, 0.0, 1.0);
			}
			vec3 c = garment_print(jersey_pattern, p, t, px, jersey_base, jersey_ink);
			if (use_jersey_overlay) {
				// In the middle of back and chest. Bent over the bike the chest is all one sees in
				// front, so a single picture is smaller there. What runs on goes round the sleeves.
				bool chest = armhole <= 0.0 && ahead > 0.0;
				float size = chest && !jersey_overlay_tiles ? 0.27 : 0.42;
				float middle = armhole > 0.0 ? 0.105 : garment_ends.w * (chest ? 0.575 : 0.42);
				vec4 ov = garment_overlay(jersey_overlay_tex, p + vec2(0.5 * size, 0.5 * size - middle), size, jersey_overlay_tiles);
				c = mix(c, ov.rgb, ov.a * (jersey_overlay_tiles ? 1.0 : off_arm));
			}
			// Panel under the arm, narrowing towards the armpit.
			float to_pit = clamp(v_rest_pos.y / garment_armhole.y, 0.0, 1.0);
			float panel_w = mix(0.052, 0.022, clamp((to_pit - 0.79) / 0.21, 0.0, 1.0));
			float panel_d = panel_w - side - 9.0 * step(garment_armhole.y + 0.03, v_rest_pos.y);
			float panel = off_arm * g_edge(panel_d, px);
			vec3 shade = mix(jersey_base, vec3(dot(jersey_base, vec3(0.3, 0.55, 0.15))), 0.15) * 0.52;
			c = mix(c, shade, panel);
			// Cuffs, collar and hem.
			float cuff_band = on_arm * g_edge(0.024 - cuff, px);
			c = mix(c, jersey_ink, cuff_band);
			float collar_band = off_arm * g_edge(0.030 - below, px);
			c = mix(c, jersey_base * 0.86, collar_band);
			c = mix(c, jersey_ink, off_arm * g_edge(0.005 - below, px));
			float hem_band = off_arm * g_edge(0.018 - hem, px);
			c = mix(c, jersey_base * 0.80, hem_band);
			// Zip down the front.
			float zip = ahead > 0.0 ? off_arm : 0.0;
			float tape = zip * g_edge(0.0055 - mid_u, px);
			c = mix(c, jersey_base * 0.62, tape);
			float teeth = zip * g_line(mid_u, 0.0016, px);
			c = mix(c, vec3(0.045), teeth * (0.55 + 0.45 * g_bands(hem, 0.003, 0.0016, px)));
			// Three pockets on the back.
			float back = ahead < 0.0 ? off_arm : 0.0;
			float pocket_w = garment_ends.z - 0.052;
			float pocket_top = 0.158 + 0.010 * smoothstep(0.03, pocket_w, mid_u);
			float in_pocket = back * g_edge(-panel_d, px) * step(hem, pocket_top + 0.03);
			float lip = pocket_top - hem;
			shut = max(shut, in_pocket * step(lip, 0.0) * exp(lip / 0.007) * 0.62);
			c = mix(c, jersey_base * 0.86, in_pocket * g_edge(lip, px) * g_edge(0.012 - lip, px));
			float divide = abs(mid_u - pocket_w * 0.36);
			seam = max(seam, in_pocket * g_edge(lip, px) * g_line(divide, 0.0011, px));
			// Seams of sleeve, panel, cuff, collar and hem.
			float d_arm = abs(armhole);
			float d_panel = off_arm > 0.5 && v_rest_pos.y < garment_armhole.y + 0.02 ? abs(panel_d) : 1.0;
			float d_edge = on_arm > 0.5 ? abs(cuff - 0.024) : min(abs(below - 0.030), abs(hem - 0.018));
			float d = min(min(d_arm, d_panel), d_edge);
			seam = max(seam, g_line(d, 0.0010, px));
			float along = armhole > 0.0 && d_edge < d_arm ? arm_u : (d_edge < min(d_arm, d_panel) ? mid_u : hem);
			stitch = max(stitch, g_stitch(d - 0.0032, along, px));
			stitch = max(stitch, in_pocket * g_stitch(lip - 0.010, mid_u, px));
#ifndef GFX_LEAN
			// Knitted mesh: tiny holes, only where they are larger than a pixel.
			float fine = 1.0 - smoothstep(0.0004, 0.0010, px);
			if (fine > 0.0) {
				vec2 k = p / vec2(0.0030, 0.0026);
				k.x += 0.5 * mod(floor(k.y), 2.0);
				float hole = 1.0 - smoothstep(0.16, 0.34, length(fract(k) - 0.5));
				hole *= fine * (1.0 - max(max(cuff_band, collar_band), hem_band)) * (1.0 - tape);
				c *= 1.0 - 0.22 * hole;
			}
			relief += 0.0009 * (tape * 0.6 + teeth);
			relief += 0.0011 * in_pocket * g_edge(lip, max(px, 0.001));
#endif
			ALBEDO = mix(ALBEDO, c, jersey);
		}
		if (shorts > 0.0) {
			vec2 p = garment_tube(v_rest_pos, 1) * vec2(-left, 1.0);
			vec3 base = shorts_tint.rgb;
			// Prints stay on the leg, below a seam: over hip and seat they would only stretch.
			float leg_top = 0.170 + 0.040 * cos(p.x / garment_limb_axis[1].w) - p.y;
			bool printed = shorts_pattern > 0.5 || use_shorts_overlay;
			vec3 c = garment_print(shorts_pattern, p, clamp(p.y / 0.20, 0.0, 1.0), px, base, shorts_pattern_col.rgb);
			if (use_shorts_overlay) {
				vec4 ov = garment_overlay(shorts_overlay_tex, p + vec2(0.13, 0.13 - 0.115), 0.26, true);
				c = mix(c, ov.rgb, ov.a);
			}
			c = mix(base, c, g_edge(leg_top, px));
			// Grippers: a smooth band with a line in the second colour.
			float grip = g_edge(0.045 - band, px);
			c = mix(c, base * 0.78 + 0.004, grip);
			c = mix(c, shorts_pattern_col.rgb, g_line(band - 0.0385, 0.0022, px));
			// Flat seams: front and back of the side panel and down the middle.
			float d = min(printed && leg_top > 0.0 ? 1.0 : abs(side - 0.052), min(abs(v_rest_pos.x), abs(band - 0.045)));
			d = min(d, printed ? abs(leg_top) : 1.0);
			seam = max(seam, shorts * g_line(d, 0.0009, px) * (1.0 - grip));
			stitch = max(stitch, shorts * g_stitch(d - 0.0028, band, px) * (1.0 - grip));
			shut = max(shut, shorts * 0.60 * exp(min(hem, 0.0) / 0.009));   // under the jersey
			ALBEDO = mix(ALBEDO, c, shorts);
		}
		if (foot > 0.0) {
			// The upper part of the sock; the rest and the shoe are painted.
			float down = -(band + garment_ends.y);
			float knit = foot * (1.0 - smoothstep(0.040, 0.062, down));
			vec3 c = vec3(0.80, 0.80, 0.785);
			c = mix(c, jersey_base, g_edge(0.020 - abs(down - 0.024), px));
			c = mix(c, vec3(0.80, 0.80, 0.785), g_line(down - 0.024, 0.0022, px));
			float rib = 1.0 - smoothstep(0.0006, 0.0016, px);
			c *= 1.0 - 0.16 * rib * (0.5 + 0.5 * cos(side * GARMENT_TAU / 0.0034));
			ALBEDO = mix(ALBEDO, c, knit);
			relief += knit * rib * 0.00025 * cos(side * GARMENT_TAU / 0.0034);
			cloth = max(cloth, knit);
		}
		// Cloth lies on the skin: a soft shadow along every border.
		float lies = on_arm > 0.5 ? min(abs(cuff), abs(cuff + garment_ends.x)) : min(min(abs(band), abs(band + garment_ends.y)), abs(below));
		shut = max(shut, bare * 0.42 * exp(-lies / 0.006));

		ALBEDO *= (1.0 - 0.34 * seam * max(jersey, shorts)) * (1.0 - shut);
		// Thread shows on dark cloth as light, on light cloth as dark.
		float cloth_lum = dot(ALBEDO, vec3(0.3, 0.55, 0.15));
		ALBEDO = mix(ALBEDO, cloth_lum > 0.06 ? ALBEDO * 0.72 : ALBEDO + 0.022, stitch * max(jersey, shorts));
		relief -= 0.0008 * seam;
		lycra = shorts;
		cloth = max(cloth, max(jersey, shorts));
