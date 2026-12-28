# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name VirtualGearing
extends RefCounted
## Configurable sequential virtual drivetrain for single-cog trainers and
## handlebar shifters. Supports multiple real-world cassette/chainring presets
## plus custom ratio ranges and step counts, with per-bike defaults (road,
## hardtail MTB, and extensible for future bike types). Provides exact ratios
## for native virtual shifting, a smooth logarithmic grade-offset fallback for
## FTMS/Wahoo trainers, and a mapping onto the 3D bike's visual drivetrain.

const MIN_GEAR := 1
const MAX_GEAR := 24
const DEFAULT_GEAR := 12

const PRESET_ALL_ROUND := "all_round_24"
const PRESET_ROAD_COMPACT := "road_compact"
const PRESET_ROAD_PRO := "road_pro"
const PRESET_ROAD_CLIMBING := "road_climbing"
const PRESET_MTB_1X12 := "mtb_1x12"
const PRESET_MTB_WIDE_24 := "mtb_wide_24"
const PRESET_GRAVEL_1X := "gravel_1x"
const PRESET_CUSTOM := "custom"

const PRESET_IDS: Array[String] = [
	PRESET_ALL_ROUND,
	PRESET_ROAD_COMPACT,
	PRESET_ROAD_PRO,
	PRESET_ROAD_CLIMBING,
	PRESET_MTB_1X12,
	PRESET_MTB_WIDE_24,
	PRESET_GRAVEL_1X,
	PRESET_CUSTOM,
]

const CUSTOM_MIN_STEPS := 8
const CUSTOM_MAX_STEPS := 30
const CUSTOM_MIN_RATIO_LO := 0.50
const CUSTOM_MIN_RATIO_HI := 2.00
const CUSTOM_MAX_RATIO_LO := 2.50
const CUSTOM_MAX_RATIO_HI := 6.00
const CUSTOM_MIN_SPAN := 0.50

## Standard 24-speed virtual gear ratios (gear 1 = index 0 .. gear 24 = index 23).
const RATIOS: Array[float] = [
	0.75, 0.87, 0.99, 1.11, 1.23, 1.38,
	1.53, 1.68, 1.86, 2.04, 2.22, 2.40,
	2.61, 2.82, 3.03, 3.24, 3.49, 3.74,
	3.99, 4.24, 4.54, 4.84, 5.14, 5.49,
]

## Canonical reference ratio (classic gear 12 = 2.40) for FTMS/Wahoo fallback
## grade offsets and simulator cadence scaling. Keeping this fixed across presets
## ensures climbing/MTB gearing genuinely feels lighter on hills and pro road
## gearing genuinely feels heavier on flat sprints.
const FALLBACK_REF_RATIO := 2.40
## Grade offset scaling (% per natural-log unit of ratio) for software fallback.
## Neutral (0 %) at ratio 2.40: classic 24-speed spans ~ -10.5 % to +7.4 %.
const FALLBACK_GRADE_SCALE := 9.0

## Default preset per bike type (extensible for future bikes in RidePhysics.BIKES).
const DEFAULT_PRESET_BY_BIKE := {
	RidePhysics.BIKE_ROAD: PRESET_ALL_ROUND,
	RidePhysics.BIKE_HARDTAIL: PRESET_MTB_1X12,
}

## Built-in preset definitions. Presets with `teeth` compute exact strictly-
## increasing mechanical ratios from real [chainring, cog] pairs; sequential
## presets specify explicit `ratios` or geometric `min_ratio`/`max_ratio`/`steps`.
const PRESETS := {
	PRESET_ALL_ROUND: {
		name_key = "VGEAR_ALL_ROUND_24",
		ratios = RATIOS,
		default_gear = 12,
	},
	PRESET_ROAD_COMPACT: {
		name_key = "VGEAR_ROAD_COMPACT",
		# 50/34 chainrings × 11–30 cassette (15 sequential non-overlapping steps).
		teeth = [
			[34, 30], [34, 27], [34, 24], [34, 21], [34, 19], [34, 17], [34, 15],
			[50, 21], [50, 19], [50, 17], [50, 15], [50, 14], [50, 13], [50, 12], [50, 11],
		],
		default_gear = 8,
	},
	PRESET_ROAD_PRO: {
		name_key = "VGEAR_ROAD_PRO",
		# 53/39 chainrings × 11–28 cassette (15 sequential non-overlapping steps).
		teeth = [
			[39, 28], [39, 25], [39, 23], [39, 21], [39, 19], [39, 17], [39, 15],
			[53, 19], [53, 17], [53, 16], [53, 15], [53, 14], [53, 13], [53, 12], [53, 11],
		],
		default_gear = 6,
	},
	PRESET_ROAD_CLIMBING: {
		name_key = "VGEAR_ROAD_CLIMBING",
		# 48/31 sub-compact × 11–36 cassette (16 sequential non-overlapping steps).
		teeth = [
			[31, 36], [31, 32], [31, 28], [31, 24], [31, 21], [31, 19], [31, 17], [31, 15],
			[48, 21], [48, 19], [48, 17], [48, 15], [48, 14], [48, 13], [48, 12], [48, 11],
		],
		default_gear = 9,
	},
	PRESET_MTB_1X12: {
		name_key = "VGEAR_MTB_1X12",
		# 32T × 10–52 12-speed mountain bike cassette.
		teeth = [
			[32, 52], [32, 42], [32, 36], [32, 32], [32, 28], [32, 24],
			[32, 21], [32, 18], [32, 16], [32, 14], [32, 12], [32, 10],
		],
		default_gear = 7,
	},
	PRESET_MTB_WIDE_24: {
		name_key = "VGEAR_MTB_WIDE_24",
		min_ratio = 0.62,
		max_ratio = 3.40,
		steps = 24,
		default_gear = 14,
	},
	PRESET_GRAVEL_1X: {
		name_key = "VGEAR_GRAVEL_1X",
		# 42T × 10–44 13-speed gravel cassette.
		teeth = [
			[42, 44], [42, 38], [42, 33], [42, 28], [42, 24], [42, 21], [42, 19],
			[42, 17], [42, 15], [42, 13], [42, 12], [42, 11], [42, 10],
		],
		default_gear = 7,
	},
	PRESET_CUSTOM: {
		name_key = "VGEAR_CUSTOM",
		min_ratio = 0.75,
		max_ratio = 5.49,
		steps = 24,
		default_gear = 12,
	},
}

## Non-cross-chained 2x11 visual gears sorted by ascending mechanical ratio:
## Vector2i(front_ring_index, rear_cog_index) into BikeModel.CHAINRINGS / COGS.
const _VISUAL_STEPS: Array[Vector2i] = [
	Vector2i(1, 10), # 34/30 = 1.13
	Vector2i(1, 9),  # 34/27 = 1.26
	Vector2i(1, 8),  # 34/24 = 1.42
	Vector2i(1, 7),  # 34/21 = 1.62
	Vector2i(1, 6),  # 34/19 = 1.79
	Vector2i(1, 5),  # 34/17 = 2.00
	Vector2i(1, 4),  # 34/15 = 2.27
	Vector2i(0, 7),  # 50/21 = 2.38
	Vector2i(0, 6),  # 50/19 = 2.63
	Vector2i(0, 5),  # 50/17 = 2.94
	Vector2i(0, 4),  # 50/15 = 3.33
	Vector2i(0, 3),  # 50/14 = 3.57
	Vector2i(0, 2),  # 50/13 = 3.85
	Vector2i(0, 1),  # 50/12 = 4.17
	Vector2i(0, 0),  # 50/11 = 4.55
]


static func valid_preset(preset_id: String) -> String:
	return preset_id if PRESETS.has(preset_id) else PRESET_ALL_ROUND


static func preset_name_key(preset_id: String) -> String:
	return str((PRESETS[valid_preset(preset_id)] as Dictionary).name_key)


static func default_preset_for_bike(bike_type: String) -> String:
	return str(DEFAULT_PRESET_BY_BIKE.get(bike_type, PRESET_ALL_ROUND))


## Default per-bike virtual gearing config dictionary.
static func default_config_for_bike(bike_type := RidePhysics.BIKE_ROAD) -> Dictionary:
	var pid := default_preset_for_bike(bike_type)
	var base := {preset = pid, min_ratio = 0.75, max_ratio = 5.49, steps = 24, gear = DEFAULT_GEAR}
	var rs := ratios_for(base)
	base.min_ratio = snappedf(rs[0], 0.01)
	base.max_ratio = snappedf(rs[rs.size() - 1], 0.01)
	base.steps = rs.size()
	base.gear = default_gear(base)
	return sanitize_config(base, bike_type)


## Normalizes any saved/edited config dict into valid bounds.
static func sanitize_config(raw: Dictionary, bike_type := RidePhysics.BIKE_ROAD) -> Dictionary:
	var fallback_preset := default_preset_for_bike(bike_type)
	var pid := str(raw.get("preset", fallback_preset))
	if not PRESETS.has(pid):
		pid = fallback_preset
	var steps := clampi(int(raw.get("steps", MAX_GEAR)), CUSTOM_MIN_STEPS, CUSTOM_MAX_STEPS)
	var min_r := clampf(float(raw.get("min_ratio", 0.75)), CUSTOM_MIN_RATIO_LO, CUSTOM_MIN_RATIO_HI)
	var max_r := clampf(float(raw.get("max_ratio", 5.49)), maxf(CUSTOM_MAX_RATIO_LO, min_r + CUSTOM_MIN_SPAN), CUSTOM_MAX_RATIO_HI)
	var out := {
		preset = pid,
		min_ratio = snappedf(min_r, 0.05) if pid == PRESET_CUSTOM else snappedf(min_r, 0.01),
		max_ratio = snappedf(max_r, 0.05) if pid == PRESET_CUSTOM else snappedf(max_r, 0.01),
		steps = steps,
		gear = DEFAULT_GEAR,
	}
	var n := gear_count(out)
	var def_g := default_gear(out)
	out.gear = clampi(int(raw.get("gear", def_g)), MIN_GEAR, n)
	return out


## Builds a strictly increasing ratio list for a config (empty = classic 24-speed).
static func ratios_for(cfg: Dictionary = {}) -> Array[float]:
	if cfg.is_empty():
		return RATIOS.duplicate()
	var pid := valid_preset(str(cfg.get("preset", PRESET_ALL_ROUND)))
	var p: Dictionary = PRESETS[pid]
	if pid == PRESET_CUSTOM:
		var steps := clampi(int(cfg.get("steps", MAX_GEAR)), CUSTOM_MIN_STEPS, CUSTOM_MAX_STEPS)
		var lo := clampf(float(cfg.get("min_ratio", 0.75)), CUSTOM_MIN_RATIO_LO, CUSTOM_MIN_RATIO_HI)
		var hi := clampf(float(cfg.get("max_ratio", 5.49)), maxf(CUSTOM_MAX_RATIO_LO, lo + CUSTOM_MIN_SPAN), CUSTOM_MAX_RATIO_HI)
		return _geometric_ratios(lo, hi, steps)
	if p.has("ratios"):
		var out: Array[float] = []
		for v: Variant in p.ratios:
			out.append(float(v))
		return out
	if p.has("teeth"):
		var out: Array[float] = []
		for pair: Array in p.teeth:
			out.append(float(pair[0]) / float(pair[1]))
		return out
	return _geometric_ratios(float(p.min_ratio), float(p.max_ratio), int(p.steps))


static func _geometric_ratios(lo: float, hi: float, steps: int) -> Array[float]:
	var n := maxi(steps, 2)
	var out: Array[float] = []
	var span := hi / maxf(lo, 0.01)
	for i in n:
		var u := float(i) / float(n - 1)
		out.append(lo * pow(span, u))
	return out


static func gear_count(cfg: Dictionary = {}) -> int:
	if cfg.is_empty():
		return MAX_GEAR
	var pid := valid_preset(str(cfg.get("preset", PRESET_ALL_ROUND)))
	if pid == PRESET_CUSTOM:
		return clampi(int(cfg.get("steps", MAX_GEAR)), CUSTOM_MIN_STEPS, CUSTOM_MAX_STEPS)
	var p: Dictionary = PRESETS[pid]
	if p.has("ratios"):
		return (p.ratios as Array).size()
	if p.has("teeth"):
		return (p.teeth as Array).size()
	return int(p.steps)


static func clamp_gear(gear: int, cfg: Dictionary = {}) -> int:
	return clampi(gear, MIN_GEAR, gear_count(cfg))


## Comfortable mid-range starting gear for a config.
static func default_gear(cfg: Dictionary = {}) -> int:
	if cfg.is_empty():
		return DEFAULT_GEAR
	var pid := valid_preset(str(cfg.get("preset", PRESET_ALL_ROUND)))
	if pid != PRESET_CUSTOM:
		var p: Dictionary = PRESETS[pid]
		return clampi(int(p.get("default_gear", DEFAULT_GEAR)), MIN_GEAR, gear_count(cfg))
	var rs := ratios_for(cfg)
	var target := clampf(FALLBACK_REF_RATIO, rs[0], rs[rs.size() - 1])
	# If custom range is heavily low or high, start near the geometric midpoint instead of an extreme.
	if target <= rs[0] * 1.15 or target >= rs[rs.size() - 1] * 0.85:
		target = sqrt(rs[0] * rs[rs.size() - 1])
	return nearest_gear_for_ratio(target, cfg)


## Virtual gear ratio for a 1-based gear.
static func ratio(gear: int, cfg: Dictionary = {}) -> float:
	var rs := ratios_for(cfg)
	return rs[clampi(gear, MIN_GEAR, rs.size()) - 1]


## Gear index in `cfg` whose ratio is closest to `target_ratio` (log-space).
static func nearest_gear_for_ratio(target_ratio: float, cfg: Dictionary = {}) -> int:
	var rs := ratios_for(cfg)
	var want := maxf(target_ratio, 0.01)
	var best_i := 0
	var best_err := INF
	for i in rs.size():
		var err := absf(log(rs[i] / want))
		if err < best_err:
			best_err = err
			best_i = i
	return best_i + 1


## Effective grade offset (%) for software virtual shifting on trainers without
## native virtual-shifting control.
static func grade_offset(gear: int, cfg: Dictionary = {}) -> float:
	var r := ratio(gear, cfg)
	return FALLBACK_GRADE_SCALE * log(r / FALLBACK_REF_RATIO)


## Compact HUD detail string for a gear: "32×21" for tooth presets, "2.40×" otherwise.
static func gear_detail(gear: int, cfg: Dictionary = {}) -> String:
	var pid := valid_preset(str(cfg.get("preset", PRESET_ALL_ROUND))) if not cfg.is_empty() else PRESET_ALL_ROUND
	var p: Dictionary = PRESETS[pid]
	if p.has("teeth"):
		var t: Array = p.teeth
		var pair: Array = t[clampi(gear, MIN_GEAR, t.size()) - 1]
		return "%d×%d" % [int(pair[0]), int(pair[1])]
	return "%.2f×" % ratio(gear, cfg)


## Summary metrics for settings UI: {count, min_ratio, max_ratio, range_pct, avg_step_pct}.
static func summary_metrics(cfg: Dictionary = {}) -> Dictionary:
	var rs := ratios_for(cfg)
	var lo := rs[0]
	var hi := rs[rs.size() - 1]
	var n := rs.size()
	var range_pct := (hi / maxf(lo, 0.01)) * 100.0
	var avg_step_pct := (pow(hi / maxf(lo, 0.01), 1.0 / maxf(float(n - 1), 1.0)) - 1.0) * 100.0
	return {
		count = n,
		min_ratio = lo,
		max_ratio = hi,
		range_pct = range_pct,
		avg_step_pct = avg_step_pct,
	}


## Closest visual BikeModel (front_ring, rear_cog) for a virtual gear ratio.
## Supports both the 2x11 road drivetrain and the 1x12 hardtail MTB drivetrain.
static func visual_drivetrain_for_ratio(target_ratio: float, bike_type := RidePhysics.BIKE_ROAD) -> Vector2i:
	var target := maxf(target_ratio, 0.01)
	if bike_type == RidePhysics.BIKE_HARDTAIL:
		var cogs := BikeModel.COGS_MTB
		var ring := float(BikeModel.CHAINRINGS_MTB[0])
		var best_idx := 0
		var best_err := INF
		for i in cogs.size():
			var mech := ring / float(cogs[i])
			var err := absf(log(mech / target))
			if err < best_err:
				best_err = err
				best_idx = i
		return Vector2i(0, best_idx)
	var best := _VISUAL_STEPS[0]
	var best_err := INF
	for step: Vector2i in _VISUAL_STEPS:
		var mech := float(BikeModel.CHAINRINGS[step.x]) / float(BikeModel.COGS[step.y])
		var err := absf(mech - target)
		if err < best_err:
			best_err = err
			best = step
	return best


## Closest visual BikeModel (front_ring, rear_cog) for a virtual gear.
static func visual_drivetrain(gear: int, bike_type := RidePhysics.BIKE_ROAD, cfg: Dictionary = {}) -> Vector2i:
	return visual_drivetrain_for_ratio(ratio(gear, cfg), bike_type)
