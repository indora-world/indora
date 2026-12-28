# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name ColorGrade
extends RefCounted
## Film look as a colour cube, applied with the tone mapping: one texture read per
## pixel, so every preset has it. Greens turn from lime to olive, shadows lean to
## blue and highlights to the warm side, skin and jerseys stay as they are.

const N := 33

static var _cache := {}


static func cube(style: String) -> ImageTexture3D:
	if not _cache.has(style):
		_cache[style] = _build(0.75 if style == WorldStyle.FANTASY else 1.0)
	return _cache[style]


static func _build(amount: float) -> ImageTexture3D:
	var slices: Array[Image] = []
	for b in N:
		var data := PackedByteArray()
		data.resize(N * N * 3)
		var k := 0
		for g in N:
			for r in N:
				var c := grade(Color(r / (N - 1.0), g / (N - 1.0), b / (N - 1.0)), amount)
				data[k] = roundi(clampf(c.r, 0.0, 1.0) * 255.0)
				data[k + 1] = roundi(clampf(c.g, 0.0, 1.0) * 255.0)
				data[k + 2] = roundi(clampf(c.b, 0.0, 1.0) * 255.0)
				k += 3
		slices.append(Image.create_from_data(N, N, false, Image.FORMAT_RGB8, data))
	var t := ImageTexture3D.new()
	t.create(Image.FORMAT_RGB8, N, N, N, false, slices)
	return t


## One display colour (sRGB), graded.
static func grade(c: Color, amount: float) -> Color:
	var y := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
	# Vegetation: hues between yellow-green and green, strongest at full green.
	var veg := smoothstep(0.17, 0.24, c.h) * (1.0 - smoothstep(0.36, 0.45, c.h)) * smoothstep(0.1, 0.45, c.s) * amount
	var o := Color.from_hsv(lerpf(c.h, lerpf(c.h, 0.2, 0.3), veg), c.s * (1.0 - 0.3 * veg), c.v * (1.0 - 0.05 * veg))
	# Split toning, neutral at both ends so black and white stay clean.
	var sh := (1.0 - smoothstep(0.0, 0.5, y)) * smoothstep(0.0, 0.08, y) * 0.022 * amount
	var hi := smoothstep(0.45, 0.8, y) * (1.0 - smoothstep(0.85, 1.0, y)) * 0.02 * amount
	return Color(o.r - sh * 0.6 + hi, o.g + hi * 0.35, o.b + sh - hi * 0.8)
