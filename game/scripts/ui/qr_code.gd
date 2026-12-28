# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name QrCode
extends Control
## Zero-dependency pure-GDScript QR code encoder and Control renderer.
## Supports ISO/IEC 18004 Byte mode, Error Correction Level M, Versions 1..6
## (up to 106 UTF-8 bytes — plenty for LAN pairing URLs with bootstrap tokens).

const QUIET_ZONE := 4
## Version table for EC Level M: [version, total_data_cw, ec_per_block, block_count, align_centers].
const VERSION_M := [
	[1, 16, 10, 1, []],
	[2, 28, 16, 1, [6, 18]],
	[3, 44, 26, 1, [6, 22]],
	[4, 64, 18, 2, [6, 26]],
	[5, 86, 24, 2, [6, 30]],
	[6, 108, 16, 4, [6, 34]],
]

var _size := 0
var _modules := PackedByteArray()
var _payload := ""


func _init() -> void:
	custom_minimum_size = Vector2(220, 220)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Encodes `text` as a QR code (Byte mode, EC-M, versions 1..6) and schedules redraw.
## Returns false if `text` is empty or exceeds Version 6-M byte capacity (106 bytes).
func set_payload(text: String) -> bool:
	_payload = text
	var raw := text.to_utf8_buffer()
	if raw.is_empty():
		_size = 0
		_modules = PackedByteArray()
		queue_redraw()
		return false
	var ver_info: Array = _pick_version(raw.size())
	if ver_info.is_empty():
		_size = 0
		_modules = PackedByteArray()
		queue_redraw()
		return false
	var version: int = ver_info[0]
	var data_cw: int = ver_info[1]
	var ec_cw: int = ver_info[2]
	var blocks: int = ver_info[3]
	var aligns: Array = ver_info[4]

	var codewords := _build_codewords(raw, data_cw, ec_cw, blocks)
	var dim := version * 4 + 17
	var func_mask := PackedByteArray()
	func_mask.resize(dim * dim)
	var base := PackedByteArray()
	base.resize(dim * dim)
	_draw_function_patterns(base, func_mask, dim, aligns)
	_place_data_bits(base, func_mask, dim, codewords)

	var best_mask := 0
	var best_penalty := 1 << 30
	var best_grid := PackedByteArray()
	for m in 8:
		var cand := base.duplicate()
		_apply_mask(cand, func_mask, dim, m)
		_draw_format_bits(cand, dim, m)
		var pen := _penalty_score(cand, dim)
		if pen < best_penalty:
			best_penalty = pen
			best_mask = m
			best_grid = cand
	_size = dim
	_modules = best_grid
	# Keep quiet unused warning away while documenting chosen mask.
	if best_mask < 0:
		return false
	queue_redraw()
	return true


## Side length of the encoded QR matrix in modules (0 when unset/invalid).
func matrix_size() -> int:
	return _size


## Returns true if the module at (x, y) is dark.
func module_at(x: int, y: int) -> bool:
	if _size <= 0 or x < 0 or y < 0 or x >= _size or y >= _size:
		return false
	return _modules[y * _size + x] != 0


func _draw() -> void:
	if _size <= 0:
		draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.08))
		return
	var total := _size + QUIET_ZONE * 2
	var side := minf(size.x, size.y)
	var cell := floorf(side / float(total))
	if cell < 1.0:
		cell = side / float(total)
	var draw_side := cell * float(total)
	var origin := Vector2(floorf((size.x - draw_side) * 0.5), floorf((size.y - draw_side) * 0.5))
	draw_rect(Rect2(origin, Vector2(draw_side, draw_side)), Color.WHITE)
	var ink := Color(0.05, 0.06, 0.09)
	for y in _size:
		for x in _size:
			if _modules[y * _size + x] != 0:
				var p := origin + Vector2(float(x + QUIET_ZONE) * cell, float(y + QUIET_ZONE) * cell)
				draw_rect(Rect2(p, Vector2(cell, cell)), ink)


static func _pick_version(byte_len: int) -> Array:
	# Byte mode header in Versions 1..9 is 4 bits mode + 8 bits count = 12 bits (+4 terminator = 2 bytes).
	for entry: Array in VERSION_M:
		var max_bytes: int = int(entry[1]) - 2
		if byte_len <= max_bytes:
			return entry
	return []


static func _build_codewords(raw: PackedByteArray, data_cw: int, ec_cw: int, blocks: int) -> PackedByteArray:
	var bits: Array[int] = []
	# Mode indicator: Byte mode = 0100.
	_push_bits(bits, 0b0100, 4)
	_push_bits(bits, raw.size(), 8)
	for b in raw:
		_push_bits(bits, int(b), 8)
	var cap_bits := data_cw * 8
	var term := mini(4, cap_bits - bits.size())
	_push_bits(bits, 0, term)
	while bits.size() % 8 != 0:
		bits.append(0)
	var data := PackedByteArray()
	for i in range(0, bits.size(), 8):
		var v := 0
		for k in 8:
			v = (v << 1) | bits[i + k]
		data.append(v)
	var pad_toggle := false
	while data.size() < data_cw:
		data.append(0x11 if pad_toggle else 0xEC)
		pad_toggle = not pad_toggle

	# Split into equal-sized blocks (true for all V1..V6 EC-M) and compute RS EC.
	var blk_size := data_cw / blocks
	var gen := _rs_generator(ec_cw)
	var data_blocks: Array[PackedByteArray] = []
	var ec_blocks: Array[PackedByteArray] = []
	for b in blocks:
		var slice := data.slice(b * blk_size, (b + 1) * blk_size)
		data_blocks.append(slice)
		ec_blocks.append(_rs_remainder(slice, gen))

	var out := PackedByteArray()
	for i in blk_size:
		for b in blocks:
			out.append(data_blocks[b][i])
	for i in ec_cw:
		for b in blocks:
			out.append(ec_blocks[b][i])
	return out


static func _push_bits(bits: Array[int], val: int, count: int) -> void:
	for i in range(count - 1, -1, -1):
		bits.append((val >> i) & 1)


static func _gf_mul(a: int, b: int) -> int:
	var res := 0
	var aa := a
	var bb := b
	while bb > 0:
		if (bb & 1) != 0:
			res ^= aa
		aa <<= 1
		if (aa & 0x100) != 0:
			aa ^= 0x11D
		bb >>= 1
	return res


static func _rs_generator(degree: int) -> PackedByteArray:
	var poly := PackedByteArray([1])
	var root := 1
	for _i in degree:
		var nxt := PackedByteArray()
		nxt.resize(poly.size() + 1)
		for j in poly.size():
			nxt[j] ^= poly[j]
			nxt[j + 1] ^= _gf_mul(poly[j], root)
		poly = nxt
		root = _gf_mul(root, 2)
	return poly


static func _rs_remainder(data: PackedByteArray, gen: PackedByteArray) -> PackedByteArray:
	var deg := gen.size() - 1
	var rem := PackedByteArray()
	rem.resize(deg)
	for b in data:
		var factor := int(b) ^ int(rem[0])
		for j in deg - 1:
			rem[j] = rem[j + 1]
		rem[deg - 1] = 0
		if factor != 0:
			for j in deg:
				rem[j] ^= _gf_mul(int(gen[j + 1]), factor)
	return rem


static func _set_func(grid: PackedByteArray, fmask: PackedByteArray, dim: int, x: int, y: int, dark: bool) -> void:
	if x < 0 or y < 0 or x >= dim or y >= dim:
		return
	var idx := y * dim + x
	fmask[idx] = 1
	grid[idx] = 1 if dark else 0


static func _draw_function_patterns(grid: PackedByteArray, fmask: PackedByteArray, dim: int, aligns: Array) -> void:
	# Timing patterns.
	for i in dim:
		_set_func(grid, fmask, dim, 6, i, i % 2 == 0)
		_set_func(grid, fmask, dim, i, 6, i % 2 == 0)
	# Three 7x7 finder patterns + 1-module white separators.
	var finders := [Vector2i(3, 3), Vector2i(dim - 4, 3), Vector2i(3, dim - 4)]
	for c: Vector2i in finders:
		for dy in range(-4, 5):
			for dx in range(-4, 5):
				var dist := maxi(absi(dx), absi(dy))
				var dark := dist != 2 and dist != 4
				_set_func(grid, fmask, dim, c.x + dx, c.y + dy, dark)
	# Alignment patterns (skip corners overlapping finder patterns).
	for cy_v: Variant in aligns:
		var cy := int(cy_v)
		for cx_v: Variant in aligns:
			var cx := int(cx_v)
			if (cx == 6 and cy == 6) or (cx == 6 and cy == dim - 7) or (cx == dim - 7 and cy == 6):
				continue
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var dist := maxi(absi(dx), absi(dy))
					_set_func(grid, fmask, dim, cx + dx, cy + dy, dist != 1)
	# Reserve format info modules + dark module (skip timing patterns at index 6).
	for i in 9:
		if i == 6:
			continue
		_set_func(grid, fmask, dim, 8, i, false)
		_set_func(grid, fmask, dim, i, 8, false)
	for i in 8:
		_set_func(grid, fmask, dim, dim - 1 - i, 8, false)
		_set_func(grid, fmask, dim, 8, dim - 1 - i, false)
	_set_func(grid, fmask, dim, 8, dim - 8, true)


static func _place_data_bits(grid: PackedByteArray, fmask: PackedByteArray, dim: int, codewords: PackedByteArray) -> void:
	var bit_idx := 0
	var total_bits := codewords.size() * 8
	var upward := true
	var right := dim - 1
	while right >= 1:
		if right == 6:
			right -= 1
		for step in dim:
			var y := (dim - 1 - step) if upward else step
			for dx in 2:
				var x := right - dx
				var idx := y * dim + x
				if fmask[idx] != 0:
					continue
				var dark := false
				if bit_idx < total_bits:
					var cw := int(codewords[bit_idx >> 3])
					dark = ((cw >> (7 - (bit_idx & 7))) & 1) != 0
					bit_idx += 1
				grid[idx] = 1 if dark else 0
		upward = not upward
		right -= 2


static func _apply_mask(grid: PackedByteArray, fmask: PackedByteArray, dim: int, mask_id: int) -> void:
	for y in dim:
		for x in dim:
			var idx := y * dim + x
			if fmask[idx] != 0:
				continue
			var inv := false
			match mask_id:
				0: inv = (y + x) % 2 == 0
				1: inv = y % 2 == 0
				2: inv = x % 3 == 0
				3: inv = (y + x) % 3 == 0
				4: inv = ((y / 2) + (x / 3)) % 2 == 0
				5: inv = ((y * x) % 2) + ((y * x) % 3) == 0
				6: inv = (((y * x) % 2) + ((y * x) % 3)) % 2 == 0
				7: inv = (((y + x) % 2) + ((y * x) % 3)) % 2 == 0
			if inv:
				grid[idx] ^= 1


static func _draw_format_bits(grid: PackedByteArray, dim: int, mask_id: int) -> void:
	# EC Level M = 0b00, so 5-bit format data is simply mask_id.
	var data := mask_id & 0x7
	var rem := data
	for _i in 10:
		rem = (rem << 1) ^ ((rem >> 9) * 0x537)
	var bits := ((data << 10) | rem) ^ 0x5412
	# Copy 1 around top-left finder.
	for i in 6:
		grid[i * dim + 8] = (bits >> i) & 1
	grid[7 * dim + 8] = (bits >> 6) & 1
	grid[8 * dim + 8] = (bits >> 7) & 1
	grid[8 * dim + 7] = (bits >> 8) & 1
	for i in range(9, 15):
		grid[8 * dim + (14 - i)] = (bits >> i) & 1
	# Copy 2 near top-right and bottom-left finders.
	for i in 8:
		grid[8 * dim + (dim - 1 - i)] = (bits >> i) & 1
	for i in range(8, 15):
		grid[(dim - 15 + i) * dim + 8] = (bits >> i) & 1
	grid[(dim - 8) * dim + 8] = 1


static func _penalty_score(grid: PackedByteArray, dim: int) -> int:
	var penalty := 0
	# Rule 1: adjacent runs of >= 5 same-color modules (rows & cols).
	for y in dim:
		var run_col := grid[y * dim]
		var run_len := 1
		for x in range(1, dim):
			var c := grid[y * dim + x]
			if c == run_col:
				run_len += 1
				if run_len == 5:
					penalty += 3
				elif run_len > 5:
					penalty += 1
			else:
				run_col = c
				run_len = 1
	for x in dim:
		var run_col := grid[x]
		var run_len := 1
		for y in range(1, dim):
			var c := grid[y * dim + x]
			if c == run_col:
				run_len += 1
				if run_len == 5:
					penalty += 3
				elif run_len > 5:
					penalty += 1
			else:
				run_col = c
				run_len = 1
	# Rule 2: 2x2 blocks of same color.
	for y in dim - 1:
		for x in dim - 1:
			var c := grid[y * dim + x]
			if c == grid[y * dim + x + 1] and c == grid[(y + 1) * dim + x] and c == grid[(y + 1) * dim + x + 1]:
				penalty += 3
	# Rule 4: dark/light balance.
	var dark := 0
	for v in grid:
		if v != 0:
			dark += 1
	var total := dim * dim
	var k := int(absf(float(dark) * 20.0 / float(total) - 10.0))
	penalty += k * 10
	return penalty
