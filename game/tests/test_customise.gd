# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Rider customisation checks: profile migration/persistence, premade and
## runtime SVG overlays, shader parameters on both riders and the menu flow:
##   godot --headless --path game -s res://tests/test_customise.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_test_profile()
	_test_overlays()
	_run.call_deferred()


func _run() -> void:
	await _test_avatar()
	# Loaded at run time: the screen scripts need the autoloads.
	await (load("res://tests/customise_flow.gd") as GDScript).new().run(self, check)
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _test_profile() -> void:
	var temp := "user://test_customise_profile.cfg"
	var old := "user://test_customise_old.cfg"
	# A profile from before the customiser has only `kit` and `figure`.
	var cfg := ConfigFile.new()
	cfg.set_value("rider", "kit", 3)
	cfg.set_value("rider", "kit_rev", 1)
	cfg.set_value("rider", "figure", 1)
	cfg.save(old)
	var p := RiderProfile.new()
	p.load_profile(old)
	check("profile: old kit migrates to jersey colour", p.kit == 3 and p.jersey_color.is_equal_approx(RiderProfile.kit_color(3)), str(p.jersey_color))
	check("profile: old flat defaults", p.shorts_pattern == "none" and p.skin == RiderProfile.SKIN_DEFAULT and p.jersey_overlay == ""
		and p.helmet_pattern == "none" and p.helmet_overlay == "" and p.bike_pattern == "none" and p.bike_overlay == "")

	# Full custom values round-trip.
	p.jersey_color = Color(0.2, 0.4, 0.8, 1)
	p.jersey_accent = Color(0.9, 0.1, 0.2, 1)
	p.shorts_color = Color(0.1, 0.6, 0.3, 1)
	p.shorts_accent = Color(0.8, 0.8, 0.1, 1)
	p.bidon_color = Color(0.9, 0.3, 0.7, 1)
	p.bidon_accent = Color(0.1, 0.9, 0.8, 1)
	p.helmet_color = Color(0.25, 0.45, 0.65, 1)
	p.helmet_accent = Color(0.95, 0.85, 0.2, 1)
	p.skin = 8
	p.jersey_pattern = "hoops"
	p.shorts_pattern = "checker"
	p.bidon_pattern = "camo"
	p.helmet_pattern = "dots"
	p.jersey_overlay = "preset:band"
	p.shorts_overlay = "/tmp/example.svg"
	p.bidon_overlay = "preset:bolt"
	p.helmet_overlay = "preset:stars"
	p.bike_frame = Color(0.05, 0.22, 0.5, 1)
	p.bike_accent = Color(0.2, 0.9, 0.8, 1)
	p.bike_trim = Color(0.9, 0.1, 0.1, 1)
	p.bike_tyre = Color(0.7, 0.7, 0.7, 1)
	p.bike_pattern = "stripes"
	p.bike_overlay = "preset:waves"
	p.save_profile(temp)
	var q := RiderProfile.new()
	q.load_profile(temp)
	check("profile: colour values saved", q.jersey_color.is_equal_approx(p.jersey_color) and q.shorts_color.is_equal_approx(p.shorts_color)
		and q.bidon_accent.is_equal_approx(p.bidon_accent) and q.shorts_accent.is_equal_approx(p.shorts_accent)
		and q.helmet_color.is_equal_approx(p.helmet_color) and q.helmet_accent.is_equal_approx(p.helmet_accent))
	check("profile: patterns saved", q.jersey_pattern == "hoops" and q.shorts_pattern == "checker" and q.bidon_pattern == "camo" and q.helmet_pattern == "dots")
	check("profile: overlays saved", q.jersey_overlay == "preset:band" and q.shorts_overlay == "/tmp/example.svg"
		and q.bidon_overlay == "preset:bolt" and q.helmet_overlay == "preset:stars")
	check("profile: skin saved", q.skin == 8)
	check("profile: bike colours saved", q.bike_frame.is_equal_approx(p.bike_frame) and q.bike_accent.is_equal_approx(p.bike_accent)
		and q.bike_trim.is_equal_approx(p.bike_trim) and q.bike_tyre.is_equal_approx(p.bike_tyre))
	check("profile: bike pattern and overlay saved", q.bike_pattern == "stripes" and q.bike_overlay == "preset:waves")

	# Bad values from a hand-edited file fall back safely.
	var bad := "user://test_customise_bad.cfg"
	cfg = ConfigFile.new()
	cfg.set_value("rider", "kit", 99)
	cfg.set_value("style", "skin", 999)
	cfg.set_value("style", "jersey_pattern", "unicorns")
	cfg.save(bad)
	var b := RiderProfile.new()
	b.load_profile(bad)
	check("profile: unknown pattern and skin clamp", b.jersey_pattern == "none" and b.skin == RiderProfile.SKIN_TONES.size() - 1, "%s %d" % [b.jersey_pattern, b.skin])
	b.reset_style()
	check("profile: reset restores defaults", b.jersey_color.is_equal_approx(RiderProfile.kit_color(1)) and b.shorts_color.is_equal_approx(Color(0.075, 0.08, 0.095, 1))
		and b.skin == RiderProfile.SKIN_DEFAULT and b.helmet_color.is_equal_approx(Color(0.88, 0.88, 0.87, 1)) and b.helmet_pattern == "none")
	check("profile: reset restores bike defaults", b.bike_frame.is_equal_approx(Color(0.05, 0.22, 0.5, 1)) and b.bike_pattern == "none" and b.bike_overlay == "")
	check("profile: nearest legacy kit", RiderProfile.nearest_kit(RiderProfile.kit_color(2)) == 2 and RiderProfile.nearest_kit(Color(0.95, 0.55, 0.12)) == 1)
	check("profile: funky skin tones exist", RiderProfile.skin_key(8) == "SKIN_FRANKENSTEIN" and RiderProfile.skin_key(9) == "SKIN_SMURF")
	for path in [temp, old, bad]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _test_overlays() -> void:
	var roundtrip := "user://test_custom_overlay.svg"
	var f := FileAccess.open(roundtrip, FileAccess.WRITE)
	f.store_string('<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64"><circle cx="32" cy="32" r="28" fill="#ff0000"/></svg>')
	f.close()
	for o: Dictionary in RiderStyle.OVERLAYS:
		var tex := RiderStyle.resolve_overlay_texture(RiderStyle.preset_spec(str(o.id)))
		check("svg: premade overlay %s rasterises" % o.id, tex != null and tex.get_width() == RiderStyle.OVERLAY_SIZE, str(tex))
	check("svg: custom file loads at runtime", RiderStyle.load_custom_svg(roundtrip) != null)
	check("svg: missing custom file is ignored", RiderStyle.load_custom_svg("user://does_not_exist_overlay.svg") == null)
	check("svg: non-svg text is rejected", RiderStyle.svg_texture("not an svg") == null)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(roundtrip))

	var p := RiderProfile.new()
	p.transient = true
	p.jersey_pattern = "hoops"
	p.shorts_pattern = "checker"
	p.bidon_pattern = "dots"
	p.helmet_pattern = "stripes"
	p.jersey_overlay = "preset:band"
	p.shorts_overlay = "preset:stars"
	p.bidon_overlay = "preset:wave_missing"
	p.helmet_overlay = "preset:stars"
	p.bike_pattern = "diagonal"
	p.bike_overlay = "preset:waves"
	p.skin = 9
	var look := RiderStyle.look(p)
	check("style: patterns map to shader numbers", int(look.jersey_pattern) == 1 and int(look.shorts_pattern) == 4 and int(look.bidon_pattern) == 5
		and int(look.helmet_pattern) == 2, "%d %d %d %d" % [look.jersey_pattern, look.shorts_pattern, look.bidon_pattern, look.helmet_pattern])
	for id: String in RiderProfile.PATTERNS:
		var key := str(RiderProfile.PATTERN_KEYS.get(id, ""))
		check("style: pattern %s has a name" % id, not key.is_empty() and tr(key) != key, key)
	check("style: overlay textures resolved", look.jersey_overlay_tex != null and look.shorts_overlay_tex != null and look.bidon_overlay_tex == null
		and look.helmet_overlay_tex != null)
	check("style: skin colour from palette", (look.skin as Color).is_equal_approx(RiderProfile.skin_color(9)))
	check("style: helmet colour from profile", (look.helmet as Color).is_equal_approx(p.helmet_color) and (look.helmet_accent as Color).is_equal_approx(p.helmet_accent))
	check("style: bike pattern and overlay resolved", int(look.bike_pattern) == 3 and look.bike_overlay_tex != null)
	var kit := RiderStyle.from_kit(2)
	check("style: jersey-only kit look", kit.has("jersey") and not kit.has("shorts") and not kit.has("skin") and not kit.has("helmet"))


## What the shader draws the clothes from, see tools/make_rider_masks.py.
func _check_garments(who: String, av: RiderAvatar) -> void:
	for mi: MeshInstance3D in av.find_children("*", "MeshInstance3D", true, false):
		if mi.skin == null or mi.get_active_material(0) != av._rider_mats[0]:
			continue
		var arr := mi.mesh.surface_get_arrays(0)
		var count := (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		var rest := arr[Mesh.ARRAY_CUSTOM0] as PackedFloat32Array
		var trunk := arr[Mesh.ARRAY_CUSTOM1] as PackedFloat32Array
		var legs := arr[Mesh.ARRAY_CUSTOM2] as PackedFloat32Array
		check("garments: %s has the coordinates of the clothes" % who, rest.size() == count * 4 and trunk.size() == count * 4 and legs.size() == count * 4)
		var numbers := {}
		var jersey := 0
		var shorts := 0
		for i in count:
			numbers[roundi(rest[i * 4 + 3])] = true
			jersey += int(trunk[i * 4 + 1] > 0.0 and trunk[i * 4 + 1] < 0.4)
			shorts += int(trunk[i * 4 + 1] < 0.0 and trunk[i * 4 + 1] > -0.4 and legs[i * 4 + 1] > 0.0)
		check("garments: %s has a jersey and shorts" % who, jersey > 500 and shorts > 500, "%d, %d" % [jersey, shorts])
		var lift := av._rider_mats[0].get_shader_parameter("cloth_lift") as Texture2D
		check("garments: %s has a place in the wind for every point" % who, numbers.size() == count and lift != null
			and lift.get_width() * (lift.get_height() / 16) >= int(numbers.keys().max()) + 1, "%d of %d" % [numbers.size(), count])


func _test_avatar() -> void:
	var p := RiderProfile.new()
	p.transient = true
	p.jersey_color = Color(0.72, 0.18, 0.70, 1)
	p.jersey_accent = Color(0.96, 0.82, 0.18, 1)
	p.shorts_color = Color(0.08, 0.35, 0.85, 1)
	p.shorts_accent = Color(0.9, 0.9, 0.88, 1)
	p.bidon_color = Color(0.96, 0.34, 0.08, 1)
	p.bidon_accent = Color(0.33, 0.68, 0.92, 1)
	p.helmet_color = Color(0.12, 0.45, 0.85, 1)
	p.helmet_accent = Color(0.95, 0.75, 0.12, 1)
	p.skin = 8
	p.jersey_pattern = "hoops"
	p.shorts_pattern = "checker"
	p.bidon_pattern = "stripes"
	p.helmet_pattern = "checker"
	p.jersey_overlay = "preset:band"
	p.shorts_overlay = "preset:stars"
	p.bidon_overlay = "preset:bolt"
	p.helmet_overlay = "preset:stars"
	p.bike_frame = Color(0.72, 0.18, 0.70, 1)
	p.bike_accent = Color(0.96, 0.82, 0.18, 1)
	p.bike_trim = Color(0.9, 0.1, 0.1, 1)
	p.bike_tyre = Color(0.33, 0.68, 0.92, 1)
	p.bike_pattern = "hoops"
	p.bike_overlay = "preset:stars"
	var av := RiderAvatar.new()
	root.add_child(av)
	await process_frame
	av.set_look(RiderStyle.look(p))
	await process_frame
	check("avatar: rider materials found", av._rider_mats.size() == 1, str(av._rider_mats.size()))
	var m: ShaderMaterial = av._rider_mats[0]
	check("avatar: dressed, in the cut of the man", m.get_shader_parameter("dressed") == true and m.get_shader_parameter("garment_ends") == RiderAvatar.FIT.man.ends
		and m.get_shader_parameter("garment_torso") == RiderAvatar.FIT.man.torso)
	check("avatar: jersey colours", (m.get_shader_parameter("kit_tint") as Color).is_equal_approx(p.jersey_color)
		and (m.get_shader_parameter("jersey_pattern_col") as Color).is_equal_approx(p.jersey_accent))
	check("avatar: shorts colours", (m.get_shader_parameter("shorts_tint") as Color).is_equal_approx(p.shorts_color)
		and (m.get_shader_parameter("shorts_pattern_col") as Color).is_equal_approx(p.shorts_accent))
	check("avatar: skin tint and mask", (m.get_shader_parameter("skin_tint") as Color).is_equal_approx(RiderProfile.skin_color(8)) and m.get_shader_parameter("use_skin_mask") == true)
	check("avatar: patterns on rider", is_equal_approx(float(m.get_shader_parameter("jersey_pattern")), 1.0) and is_equal_approx(float(m.get_shader_parameter("shorts_pattern")), 4.0)
		and is_equal_approx(float(m.get_shader_parameter("helmet_pattern")), 4.0))
	check("avatar: SVG overlays on jersey, shorts and helmet", m.get_shader_parameter("use_jersey_overlay") == true
		and m.get_shader_parameter("use_shorts_overlay") == true and m.get_shader_parameter("use_helmet_overlay") == true)
	check("avatar: helmet colour and mask", (m.get_shader_parameter("helmet_tint") as Color).is_equal_approx(p.helmet_color)
		and (m.get_shader_parameter("helmet_pattern_col") as Color).is_equal_approx(p.helmet_accent)
		and m.get_shader_parameter("use_helmet_mask") == true)
	_check_garments("man", av)
	av.crank_angle = PI * 0.5
	av.animate(8.0, 84.0, 1.0 / 60.0, 190.0)
	var leg_a0 := m.get_shader_parameter("leg_muscle_a") as Vector4
	var leg_b0 := m.get_shader_parameter("leg_muscle_b") as Vector4
	av.crank_angle = PI * 1.5
	av.animate(8.0, 84.0, 1.0 / 60.0, 190.0)
	var leg_a1 := m.get_shader_parameter("leg_muscle_a") as Vector4
	var leg_b1 := m.get_shader_parameter("leg_muscle_b") as Vector4
	check("avatar: pedalling muscles alternate", leg_a0.x < leg_b0.x and leg_a1.x > leg_b1.x and leg_a0.x < leg_a1.x,
		"%s / %s" % [leg_a0, leg_a1])
	check("avatar: knee, hip and torso muscle inputs", is_equal_approx(float(m.get_shader_parameter("muscle_amount")), float(RiderAvatar.MUSCLE_BULK.man))
		and m.get_shader_parameter("muscle_geo") is Vector4 and m.get_shader_parameter("hip_muscle") is Vector4
		and (m.get_shader_parameter("muscle_geo") as Vector4).y > (m.get_shader_parameter("muscle_geo") as Vector4).z)
	var bottle: ShaderMaterial = av.bike._mats.bottle
	var cap: ShaderMaterial = av.bike._mats.cap
	check("avatar: bidon colour, pattern and overlay", bottle.get_shader_parameter("bidon_material") == true
		and (bottle.get_shader_parameter("albedo") as Color).is_equal_approx(p.bidon_color)
		and is_equal_approx(float(bottle.get_shader_parameter("bidon_pattern")), 2.0)
		and bottle.get_shader_parameter("use_bidon_overlay") == true)
	check("avatar: bidon cap uses accent", (cap.get_shader_parameter("albedo") as Color).is_equal_approx(p.bidon_accent))
	var paint: ShaderMaterial = av.bike._mats.paint
	check("avatar: bike frame colour, pattern and overlay", (paint.get_shader_parameter("albedo") as Color).is_equal_approx(p.bike_frame)
		and paint.get_shader_parameter("bike_paint") == true
		and is_equal_approx(float(paint.get_shader_parameter("bike_pattern")), 1.0)
		and paint.get_shader_parameter("use_bike_overlay") == true)
	check("avatar: bike accents, trim and tyres", (av.bike._mats.accent.get_shader_parameter("albedo") as Color).is_equal_approx(p.bike_accent)
		and (av.bike._mats.tape.get_shader_parameter("albedo") as Color).is_equal_approx(p.bike_trim)
		and (av.bike._mats.saddle.get_shader_parameter("albedo") as Color).is_equal_approx(p.bike_trim)
		and (av.bike._mats.tan.get_shader_parameter("albedo") as Color).is_equal_approx(p.bike_tyre))
	av.set_bike_type(RidePhysics.BIKE_HARDTAIL)
	await process_frame
	check("avatar: kit look survives bike switch", (av.bike._mats.bottle.get_shader_parameter("albedo") as Color).is_equal_approx(p.bidon_color)
		and is_equal_approx(float(av.bike._mats.bottle.get_shader_parameter("bidon_pattern")), 2.0)
		and (av.bike._mats.paint.get_shader_parameter("albedo") as Color).is_equal_approx(p.bike_frame)
		and is_equal_approx(float(av.bike._mats.paint.get_shader_parameter("bike_pattern")), 1.0)
		and (m.get_shader_parameter("helmet_tint") as Color).is_equal_approx(p.helmet_color)
		and m.get_shader_parameter("use_helmet_overlay") == true)
	av.queue_free()
	await process_frame

	# Traffic/NPC path: jersey colour only, original shorts and skin.
	var npc := RiderAvatar.new()
	root.add_child(npc)
	await process_frame
	npc.set_kit(Color(0.8, 0.1, 0.1, 1))
	await process_frame
	var nm: ShaderMaterial = npc._rider_mats[0]
	check("avatar: set_kit dyes the jersey only", (nm.get_shader_parameter("kit_tint") as Color).is_equal_approx(Color(0.8, 0.1, 0.1, 1))
		and (nm.get_shader_parameter("shorts_tint") as Color).is_equal_approx(RiderAvatar.DEFAULT_SHORTS) and nm.get_shader_parameter("use_skin_mask") == false
		and nm.get_shader_parameter("use_helmet_mask") == false)
	npc.queue_free()
	await process_frame

	# Riders in traffic: every kit has a pattern that exists.
	for i in Traffic.KITS.size():
		var kit := Traffic.kit_look(i)
		check("traffic: kit %d" % i, RiderProfile.PATTERNS.has(Traffic.DESIGNS[i].pattern) and (kit.jersey as Color) == Traffic.KITS[i] and kit.has("helmet"))

	# The woman model gets her own mask and cut.
	var woman := RiderAvatar.new()
	woman.person = "rider_woman"
	root.add_child(woman)
	await process_frame
	woman.set_look(RiderStyle.look(p))
	await process_frame
	check("avatar: woman kit applied", woman._figure != null and woman._rider_mats.size() == 1
		and (woman._rider_mats[0].get_shader_parameter("shorts_tint") as Color).is_equal_approx(p.shorts_color)
		and woman._rider_mats[0].get_shader_parameter("use_skin_mask") == true
		and woman._rider_mats[0].get_shader_parameter("garment_ends") == RiderAvatar.FIT.woman.ends)
	_check_garments("woman", woman)
	woman.crank_angle = PI * 0.5
	woman.animate(8.0, 84.0, 1.0 / 60.0, 190.0)
	check("avatar: woman muscle deformation active", is_equal_approx(float(woman._rider_mats[0].get_shader_parameter("muscle_amount")), float(RiderAvatar.MUSCLE_BULK.woman))
		and (woman._rider_mats[0].get_shader_parameter("leg_muscle_a") as Vector4).z > 0.0)
	check("avatar: woman helmet look applied", (woman._rider_mats[0].get_shader_parameter("helmet_tint") as Color).is_equal_approx(p.helmet_color)
		and woman._rider_mats[0].get_shader_parameter("use_helmet_mask") == true)
	woman.queue_free()
	await process_frame
