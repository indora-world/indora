# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for Phase 2 Screenshare viewer & 3D handlebar tablet:
##   - Rust ScreenShare test-pattern pipeline & Image upload into ImageTexture
##   - ScreenShareView size cycling (S / M / L / Focus), dimmer, corner & phone-avoidance
##   - Placeholder resilience when capture is absent
##   - RiderAvatar optional 3D handlebar tablet prop visibility & texture binding
##   godot --headless --path game -s res://tests/test_screenshare.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	await _test_screenshare_view_and_native()
	_test_missing_capture_resilience()
	_test_handlebar_tablet_prop()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _test_screenshare_view_and_native() -> void:
	var view := ScreenShareView.new()
	get_root().add_child(view)

	check("native ScreenShare GDExtension class is registered", view.has_capture_class())

	var textures: Array[Texture2D] = []
	view.texture_changed.connect(func(t: Texture2D) -> void: textures.append(t))

	view.start_demo(640, 360)
	check("demo test pattern produces valid 640x360 ImageTexture immediately",
		view.active and view._has_frame and view.current_texture() != null
		and view.current_texture().get_width() == 640 and view.current_texture().get_height() == 360
		and textures.size() == 1)

	# Size cycling: M (1) -> L (2) -> Focus (3) -> S (0).
	check("starts at Medium size with dimmer off", view.size_idx == 1 and not view._dimmer.visible)
	view.cycle_size()
	check("cycle_size advances to Large", view.size_idx == 2 and not view._dimmer.visible)
	view.cycle_size()
	check("cycle_size enters Focus mode with backdrop dimmer",
		view.size_idx == 3 and view._dimmer.visible and view._frame.size.x >= 1500.0)
	view.cycle_size()
	check("cycle_size wraps to Small and hides dimmer",
		view.size_idx == 0 and not view._dimmer.visible and view._frame.size.x <= 510.0)

	# Corner placement & automatic shift away from open phone on right edge.
	view.set_corner("bottom_right")
	var x_closed := view._frame.position.x
	view.set_phone_open(true)
	var x_open := view._frame.position.x
	check("bottom_right PiP shifts left when smartphone opens",
		x_open < x_closed - 300.0, "closed=%.0f open=%.0f" % [x_closed, x_open])

	view.set_phone_open(false)
	var gap := view.get_viewport_rect().size - view._frame.position - view._frame.size
	var old_size := get_root().size
	get_root().size = Vector2i(2560, 1080)
	await process_frame
	var wide := view.get_viewport_rect().size - view._frame.position - view._frame.size
	check("the picture stays in its corner when the window changes its shape", wide.is_equal_approx(gap), "%s, before %s" % [wide, gap])
	get_root().size = old_size

	view._last_status = "streaming"
	view._update_header()
	var live := view._dot_lbl.get_theme_color("font_color")
	view._last_status = "waiting: closed"
	view._update_header()
	check("the green dot goes out when the shared window is closed", live == ScreenShareView.GOOD_GREEN
		and view._dot_lbl.get_theme_color("font_color") != live)

	# Meeting mute badge in header.
	view.set_meeting_state({in_meeting = true, muted = true})
	check("screenshare header shows live mute badge during meeting", view._mute_lbl.visible)

	view.stop_capture()
	check("stop_capture hides overlay cleanly", not view.active and not view._frame.visible)
	view.queue_free()


func _test_missing_capture_resilience() -> void:
	var view := ScreenShareView.new()
	get_root().add_child(view)
	# Simulate build without native ScreenShare class.
	view.capture = null
	view.toggle_visible()
	check("gracefully shows placeholder when native ScreenShare is absent",
		view.active and view._placeholder.visible and not view._tex_rect.visible)
	view.stop_capture()
	view.queue_free()


func _test_handlebar_tablet_prop() -> void:
	var av := RiderAvatar.new()
	get_root().add_child(av)
	check("3D handlebar tablet starts hidden by default",
		av._tablet_node != null and not av._tablet_node.visible)
	av.set_tablet_visible(true)
	var img := Image.create(64, 36, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.2, 0.4, 0.9))
	var tex := ImageTexture.create_from_image(img)
	av.set_tablet_texture(tex)
	av.animate(9.0, 86.0, 1.0 / 60.0, 180.0, 0.0, 0.0, 0.0)
	check("3D handlebar tablet shows and binds emissive texture",
		av._tablet_node.visible and av._tablet_screen_mat.albedo_texture == tex
		and av._tablet_screen_mat.emission_enabled)
	av.set_tablet_visible(false)
	check("3D handlebar tablet hides cleanly", not av._tablet_node.visible)
	av.queue_free()
