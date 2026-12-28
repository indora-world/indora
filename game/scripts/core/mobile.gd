# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Mobile
extends RefCounted
## What differs on a phone, in one place. The screens are the PC's: the menus are
## drawn larger (fewer units fit the height, and they scroll), every control is
## made big enough for a finger, lists scroll by dragging, and the ride display
## is scaled so that it keeps its layout. `--mobile` shows the same on a PC.

const UNITS_PER_MM := 9.2    # body text of 19 units is then about 2 mm
const TOUCH := 84.0          # least height of a control: 9 mm
const HUD_HEIGHT := 820.0    # least units the ride display is laid out in (1080 on a PC),
const HUD_WIDTH := 1660.0    # and the width its top bar and map need side by side
const MENU_WIDTH := 1260.0    # the narrowest the menus' rows and cards fit side by side
const BASE := Vector2(1920, 1080)

static var active := false
static var height := 1080.0  # units the menus are laid out in
static var touch := TOUCH    # TOUCH in the units they ended up with (see menu_height)


## `preview`: the value of --mobile ("" without it, "1" or a height in units).
static func setup(tree: SceneTree, preview: String) -> void:
	active = OS.has_feature("mobile") or preview != ""
	if not active:
		return
	if float(preview) > 1.0:
		height = float(preview)
	else:
		height = _screen_height() if OS.has_feature("mobile") else 620.0
	tree.quit_on_go_back = false
	if not tree.root.has_node("KeyboardPan"):
		var pan := KeyboardPan.new()
		pan.name = "KeyboardPan"
		tree.root.add_child.call_deferred(pan)
	var window := tree.root
	var fit := func() -> void:
		# The canvas is BASE, stretched to fill: its height before our factor.
		var size := Vector2(window.size)
		var units := size.y / minf(size.x / BASE.x, size.y / BASE.y)
		var cut := _cutouts(size)
		var across := menu_height(Vector2(size.x - cut.x - cut.y, size.y))
		touch = touch_size(across)
		window.content_scale_factor = units / across
	fit.call()
	window.size_changed.connect(fit)
	tree.node_added.connect(func(node: Node) -> void:
		if node is Control:
			_fit_control.call_deferred(node))


## Units of height the menus are laid out in on a screen of `usable` pixels: as
## set for its size, more on a squarer phone, which would else be too narrow.
static func menu_height(usable: Vector2) -> float:
	return maxf(height, MENU_WIDTH * usable.y / maxf(1.0, usable.x))


## TOUCH where the menus are laid out in `units`: more of them on a screen of a
## size make each one smaller, so a finger needs more.
static func touch_size(units: float) -> float:
	return TOUCH * units / height


## Pixels a camera cut-out or rounded corners take at the left and right.
static func _cutouts(pixels: Vector2) -> Vector2:
	var safe := Rect2(DisplayServer.get_display_safe_area())
	if not OS.has_feature("mobile") or safe.size.x <= 0.0:
		return Vector2.ZERO
	return Vector2(clampf(safe.position.x, 0.0, pixels.x * 0.1), clampf(pixels.x - safe.end.x, 0.0, pixels.x * 0.1))


static func _screen_height() -> float:
	var screen := DisplayServer.screen_get_size()
	var mm := mini(screen.x, screen.y) / float(maxi(DisplayServer.screen_get_dpi(), 96)) * 25.4
	return clampf(mm * UNITS_PER_MM, 600.0, 1080.0)


## The text for `key`, or its touch wording (`key` + "_TOUCH") on a phone.
static func text_key(key: String) -> String:
	return key + "_TOUCH" if active else key


## Android's file picker; `done` gets the chosen file's path (a content URI).
static func pick_file(done: Callable) -> void:
	DisplayServer.file_dialog_show("", "", "", false, DisplayServer.FILE_DIALOG_MODE_OPEN_FILE,
		PackedStringArray(["*.* ; All files ; */*"]), func(ok: bool, paths: PackedStringArray, _filter: int) -> void:
			if ok and not paths.is_empty():
				done.call(paths[0]))


## How high the on-screen keyboard stands, in the units of the layer `node` is in
## (0 when none is shown).
static func keyboard_units(node: CanvasItem) -> float:
	var pixels := float(DisplayServer.virtual_keyboard_get_height())
	if pixels <= 0.0:
		return 0.0
	var k := 1.0
	var n: Node = node
	while n != null:
		if n.has_meta("ui_scale"):
			k = float(n.get_meta("ui_scale"))
			break
		n = n.get_parent()
	return pixels * node.get_viewport().get_visible_rect().size.y / float(DisplayServer.window_get_size().y) / k


## Whether the phone's owner lets the app use Bluetooth. Up to Android 11 a scan
## needs the location permission instead.
static func may_use_bluetooth() -> bool:
	if OS.get_name() != "Android":
		return true
	var granted := OS.get_granted_permissions()
	return granted.has("android.permission.ACCESS_FINE_LOCATION") or \
		(granted.has("android.permission.BLUETOOTH_SCAN") and granted.has("android.permission.BLUETOOTH_CONNECT"))


## Android asks at most twice. After that only its settings can allow it.
static func asks_for_bluetooth(asked_before: bool) -> bool:
	return not asked_before or not Engine.has_singleton("Indora") or bool(Engine.get_singleton("Indora").asksForBluetoothAgain())


static func open_app_settings() -> void:
	if Engine.has_singleton("Indora"):
		Engine.get_singleton("Indora").openAppSettings()


## The name of a file from Android's picker, which hands out an address
## (content://…/msf%3A42) rather than a path.
static func file_name(path: String) -> String:
	if path.begins_with("content://") and Engine.has_singleton("Indora"):
		var found := str(Engine.get_singleton("Indora").displayName(path))
		if found != "":
			return found
	return path.uri_decode().get_file()


## Saves a copy of the app's file `source` where the player chooses.
static func save_copy(source: String, done: Callable) -> void:
	DisplayServer.file_dialog_show("", "", source.get_file(), false, DisplayServer.FILE_DIALOG_MODE_SAVE_FILE,
		PackedStringArray(["*.fit ; FIT ; application/octet-stream"]), func(ok: bool, paths: PackedStringArray, _filter: int) -> void:
			if not ok or paths.is_empty():
				return
			var out := FileAccess.open(paths[0], FileAccess.WRITE)
			if out != null:
				out.store_buffer(FileAccess.get_file_as_bytes(source))
				out.close()
			done.call(out != null))


## Small print under `root` grows by `factor`, to at least `least` units. A tight
## panel may ask for smaller touch targets than TOUCH.
static func grow_text(root: Node, factor: float, least: int, targets := 0.0) -> void:
	if active:
		root.set_meta("text_grow", Vector3(factor, least, targets))


## A layer that draws its controls smaller than the menus (the ride display).
## `root` then fills the screen's safe area in the layer's own units.
static func scale_layer(layer: CanvasLayer, root: Control) -> void:
	var window := layer.get_tree().root
	var size := Vector2(window.size)
	var k := height / maxf(HUD_HEIGHT, HUD_WIDTH * size.y / size.x)     # tablets are narrower
	layer.set_meta("ui_scale", k)
	layer.transform = Transform2D().scaled(Vector2(k, k))
	root.set_anchors_preset(Control.PRESET_TOP_LEFT)
	fill_safe_area(root, k)


## Keeps `root` inside the screen's safe area (camera cut-outs, rounded corners).
static func fill_safe_area(root: Control, layer_scale := 1.0) -> void:
	if not active:
		return
	var update := func() -> void:
		if not is_instance_valid(root) or not root.is_inside_tree():
			return
		var view := root.get_viewport().get_visible_rect().size
		var pixels := Vector2(DisplayServer.window_get_size())
		if pixels.x <= 0.0 or view.x <= 0.0:       # no window (a headless run)
			return
		var cut := _cutouts(pixels) * view.x / pixels.x
		root.set_anchors_preset(Control.PRESET_TOP_LEFT)
		root.position = Vector2(cut.x, 0) / layer_scale
		root.size = Vector2(view.x - cut.x - cut.y, view.y) / layer_scale
	if root.is_inside_tree():
		update.call()      # screens built this frame already size themselves by it
	update.call_deferred()
	var window: Window = (Engine.get_main_loop() as SceneTree).root
	window.size_changed.connect(update, CONNECT_DEFERRED)
	root.tree_exiting.connect(func() -> void: window.size_changed.disconnect(update), CONNECT_ONE_SHOT)


## The keyboard comes with a tap on a text field, not with a swipe that happens
## to start on one.
static func _type_on_tap(field: LineEdit) -> void:
	field.virtual_keyboard_enabled = false
	var tap := TouchTap.new()
	field.gui_input.connect(func(event: InputEvent) -> void:
		if tap.read(event):
			field.virtual_keyboard_enabled = false      # so that unedit() asks for no hiding,
			field.unedit()                              # which Android may answer after the showing
			field.virtual_keyboard_enabled = true
			field.edit())
	field.focus_exited.connect(func() -> void: field.virtual_keyboard_enabled = false)


static func _fit_control(node: Node) -> void:
	var c := node as Control
	if not is_instance_valid(c) or not c.is_inside_tree():
		return
	var scale := 1.0
	var scrolls := false
	var grow := Vector3.ZERO
	var up: Node = c.get_parent()
	while up != null:
		if grow == Vector3.ZERO and up.has_meta("text_grow"):
			grow = up.get_meta("text_grow")
		if up is ScrollContainer:
			scrolls = true
		elif up is CanvasLayer:
			scale = float(up.get_meta("ui_scale", 1.0))
			break
		up = up.get_parent()
	if grow != Vector3.ZERO and c.has_theme_font_size_override("font_size") and not c.has_meta("grown"):
		c.set_meta("grown", true)
		var own := c.get_theme_font_size("font_size")
		c.add_theme_font_size_override("font_size", maxi(int(grow.y), roundi(own * grow.x)))
	if c is ScrollContainer:
		(c as ScrollContainer).scroll_deadzone = 24
	if c is BaseButton or c is Slider or c is LineEdit:
		var least := (grow.z if grow.z > 0.0 else touch) / scale
		var size := c.custom_minimum_size
		size.y = maxf(size.y, least)
		if c is Button and (c as Button).text.length() <= 2:     # a symbol, no words
			size.x = maxf(size.x, least)
		c.custom_minimum_size = size
	if c is LineEdit:
		_type_on_tap(c)
	if c is HSlider:
		c.add_child(TouchSliderPad.new())
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	elif scrolls and c.mouse_filter == Control.MOUSE_FILTER_STOP and not c is TouchSliderPad:
		# A drag that starts on a card or a button reaches the list, which scrolls.
		c.mouse_filter = Control.MOUSE_FILTER_PASS
	if c is SpinBox:      # a swipe over its arrows would drag the number: it is typed
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var none := PlaceholderTexture2D.new()      # no arrows that would do nothing
		none.size = Vector2.ZERO
		for icon: String in ["updown", "up", "up_hover", "up_pressed", "up_disabled", "down", "down_hover", "down_pressed", "down_disabled"]:
			c.add_theme_icon_override(icon, none)
