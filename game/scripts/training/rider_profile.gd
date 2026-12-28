# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RiderProfile
extends RefCounted
## Rider settings kept between sessions (user://profile.cfg): name, weight,
## FTP, figure and the rider/bike customisation (colours, patterns, SVG overlays, skin).

const PATH := "user://profile.cfg"
const KITS := ["KIT_GRAPHITE", "KIT_AMBER", "KIT_BLUE", "KIT_RED", "KIT_GREEN", "KIT_WHITE"]
## Jersey colours (sRGB); alpha 0 keeps the original graphite kit (legacy kits).
const KIT_COLORS := [Color(0, 0, 0, 0), Color(0.95, 0.55, 0.12, 1), Color(0.12, 0.35, 0.85, 1),
	Color(0.8, 0.1, 0.12, 1), Color(0.1, 0.55, 0.25, 1), Color(0.85, 0.85, 0.83, 1)]
## Who rides (names for RiderAvatar.person).
const FIGURES := ["FIGURE_MALE", "FIGURE_FEMALE"]
const PERSONS: Array[String] = ["", "rider_woman"]

## Colours offered for the rider's kit and the bike. `name` is the i18n key.
const COLORS := [
	{name = "KIT_GRAPHITE", color = Color(0.30, 0.31, 0.34, 1)},
	{name = "KIT_AMBER", color = Color(0.95, 0.55, 0.12, 1)},
	{name = "KIT_BLUE", color = Color(0.12, 0.35, 0.85, 1)},
	{name = "KIT_RED", color = Color(0.80, 0.10, 0.12, 1)},
	{name = "KIT_GREEN", color = Color(0.10, 0.55, 0.25, 1)},
	{name = "KIT_WHITE", color = Color(0.90, 0.90, 0.88, 1)},
	{name = "COL_BLACK", color = Color(0.075, 0.08, 0.095, 1)},
	{name = "COL_NAVY", color = Color(0.06, 0.12, 0.30, 1)},
	{name = "COL_SKY", color = Color(0.33, 0.68, 0.92, 1)},
	{name = "COL_TEAL", color = Color(0.08, 0.55, 0.55, 1)},
	{name = "COL_LIME", color = Color(0.62, 0.82, 0.18, 1)},
	{name = "COL_YELLOW", color = Color(0.96, 0.82, 0.18, 1)},
	{name = "COL_ORANGE", color = Color(0.96, 0.34, 0.08, 1)},
	{name = "COL_CORAL", color = Color(0.96, 0.45, 0.42, 1)},
	{name = "COL_PINK", color = Color(0.94, 0.35, 0.62, 1)},
	{name = "COL_MAGENTA", color = Color(0.72, 0.18, 0.70, 1)},
	{name = "COL_VIOLET", color = Color(0.45, 0.30, 0.86, 1)},
	{name = "COL_BROWN", color = Color(0.42, 0.27, 0.17, 1)},
	{name = "COL_SAND", color = Color(0.76, 0.66, 0.48, 1)},
	{name = "COL_COBALT", color = Color(0.05, 0.22, 0.50, 1)},
	{name = "COL_TAN", color = Color(0.60, 0.44, 0.27, 1)},
]
## Premade patterns, in the order the shader numbers them (actor.gdshader).
const PATTERNS: Array[String] = ["none", "hoops", "stripes", "diagonal", "checker", "dots", "chevron", "camo", "fade", "contours", "facets"]
const PATTERN_KEYS := {
	none = "PATTERN_NONE", hoops = "PATTERN_HOOPS", stripes = "PATTERN_STRIPES", diagonal = "PATTERN_DIAGONAL",
	checker = "PATTERN_CHECKER", dots = "PATTERN_DOTS", chevron = "PATTERN_CHEVRON", camo = "PATTERN_CAMO",
	fade = "PATTERN_FADE", contours = "PATTERN_CONTOURS", facets = "PATTERN_FACETS",
}
## Normal skin tones first, then a few fun ones.
const SKIN_TONES := [
	{name = "SKIN_PORCELAIN", color = Color(0.94, 0.83, 0.75, 1)},
	{name = "SKIN_FAIR", color = Color(0.89, 0.72, 0.61, 1)},
	{name = "SKIN_HONEY", color = Color(0.83, 0.62, 0.48, 1)},
	{name = "SKIN_OLIVE", color = Color(0.76, 0.59, 0.43, 1)},
	{name = "SKIN_BRONZE", color = Color(0.70, 0.50, 0.34, 1)},
	{name = "SKIN_UMBER", color = Color(0.56, 0.36, 0.24, 1)},
	{name = "SKIN_DEEP", color = Color(0.42, 0.26, 0.17, 1)},
	{name = "SKIN_EBONY", color = Color(0.28, 0.17, 0.12, 1)},
	{name = "SKIN_FRANKENSTEIN", color = Color(0.40, 0.58, 0.32, 1)},
	{name = "SKIN_SMURF", color = Color(0.22, 0.57, 0.90, 1)},
	{name = "SKIN_ALIEN", color = Color(0.62, 0.38, 0.82, 1)},
	{name = "SKIN_PUMPKIN", color = Color(0.92, 0.45, 0.12, 1)},
]
const SKIN_DEFAULT := 2       # honey

var rider_name := ""
var ftp := 200
var weight := 75.0
var max_hr := 0                  # 0 = unknown
var threshold_hr := 0            # 0 = unknown
var hr_basis := HrZones.From.MAXIMUM
var hr_manual := PackedInt32Array()   # limits set by hand, empty until then
var kit := 1                     # legacy jersey preset index, kept for online
var figure := 0                  # index into FIGURES
# Kit customisation.
var jersey_color := Color(0.95, 0.55, 0.12, 1)
var jersey_accent := Color(0.90, 0.90, 0.88, 1)
var shorts_color := Color(0.075, 0.08, 0.095, 1)
var shorts_accent := Color(0.90, 0.90, 0.88, 1)
var bidon_color := Color(0.92, 0.93, 0.92, 1)
var bidon_accent := Color(0.95, 0.55, 0.12, 1)
var helmet_color := Color(0.88, 0.88, 0.87, 1)
var helmet_accent := Color(0.12, 0.13, 0.15, 1)
var skin := SKIN_DEFAULT
var jersey_pattern := "none"
var shorts_pattern := "none"
var bidon_pattern := "none"
var helmet_pattern := "none"
var jersey_overlay := ""         # "" | "preset:<id>" | absolute path of a .svg
var shorts_overlay := ""
var bidon_overlay := ""
var helmet_overlay := ""
# Bike customisation.
var bike_frame := Color(0.05, 0.22, 0.50, 1)
var bike_accent := Color(0.95, 0.55, 0.12, 1)
var bike_trim := Color(0.075, 0.08, 0.095, 1)
var bike_tyre := Color(0.60, 0.44, 0.27, 1)
var bike_pattern := "none"
var bike_overlay := ""
var exists := false              # false until the first-run setup was saved
var transient := false           # tests: never write the profile


func load_profile(cfg_path := PATH) -> void:
	var cfg := SafeFile.read_config(cfg_path)
	if cfg != null:
		exists = true
		rider_name = str(cfg.get_value("rider", "name", rider_name))
		ftp = int(cfg.get_value("rider", "ftp", ftp))
		weight = float(cfg.get_value("rider", "weight", weight))
		max_hr = int(cfg.get_value("rider", "max_hr", max_hr))
		threshold_hr = int(cfg.get_value("rider", "threshold_hr", threshold_hr))
		hr_manual = HrZones.cleaned(cfg.get_value("rider", "hr_zones", hr_manual))
		hr_basis = clampi(int(cfg.get_value("rider", "hr_basis", hr_basis)), 0, HrZones.From.size() - 1) as HrZones.From
		# Without `kit_rev`, 0 was only the default: that rider gets the standard jersey.
		var chosen := int(cfg.get_value("rider", "kit", kit))
		kit = kit if chosen == 0 and not cfg.has_section_key("rider", "kit_rev") else chosen
		kit = clampi(kit, 0, KITS.size() - 1)
		figure = clampi(int(cfg.get_value("rider", "figure", figure)), 0, FIGURES.size() - 1)

		jersey_color = _color(cfg.get_value("style", "jersey", kit_color(kit)), Color(0.95, 0.55, 0.12, 1))
		jersey_accent = _color(cfg.get_value("style", "jersey_accent", jersey_accent), Color(0.90, 0.90, 0.88, 1))
		shorts_color = _color(cfg.get_value("style", "shorts", shorts_color), Color(0.075, 0.08, 0.095, 1))
		shorts_accent = _color(cfg.get_value("style", "shorts_accent", shorts_accent), Color(0.90, 0.90, 0.88, 1))
		bidon_color = _color(cfg.get_value("style", "bidon", bidon_color), Color(0.92, 0.93, 0.92, 1))
		bidon_accent = _color(cfg.get_value("style", "bidon_accent", bidon_accent), Color(0.95, 0.55, 0.12, 1))
		helmet_color = _color(cfg.get_value("style", "helmet", helmet_color), Color(0.88, 0.88, 0.87, 1))
		helmet_accent = _color(cfg.get_value("style", "helmet_accent", helmet_accent), Color(0.12, 0.13, 0.15, 1))
		skin = clampi(int(cfg.get_value("style", "skin", skin)), 0, SKIN_TONES.size() - 1)
		jersey_pattern = _pattern(str(cfg.get_value("style", "jersey_pattern", jersey_pattern)))
		shorts_pattern = _pattern(str(cfg.get_value("style", "shorts_pattern", shorts_pattern)))
		bidon_pattern = _pattern(str(cfg.get_value("style", "bidon_pattern", bidon_pattern)))
		helmet_pattern = _pattern(str(cfg.get_value("style", "helmet_pattern", helmet_pattern)))
		jersey_overlay = str(cfg.get_value("style", "jersey_overlay", jersey_overlay))
		shorts_overlay = str(cfg.get_value("style", "shorts_overlay", shorts_overlay))
		bidon_overlay = str(cfg.get_value("style", "bidon_overlay", bidon_overlay))
		helmet_overlay = str(cfg.get_value("style", "helmet_overlay", helmet_overlay))
		bike_frame = _color(cfg.get_value("style", "bike_frame", bike_frame), Color(0.05, 0.22, 0.50, 1))
		bike_accent = _color(cfg.get_value("style", "bike_accent", bike_accent), Color(0.95, 0.55, 0.12, 1))
		bike_trim = _color(cfg.get_value("style", "bike_trim", bike_trim), Color(0.075, 0.08, 0.095, 1))
		bike_tyre = _color(cfg.get_value("style", "bike_tyre", bike_tyre), Color(0.60, 0.44, 0.27, 1))
		bike_pattern = _pattern(str(cfg.get_value("style", "bike_pattern", bike_pattern)))
		bike_overlay = str(cfg.get_value("style", "bike_overlay", bike_overlay))


func save_profile(cfg_path := PATH) -> void:
	exists = true
	if transient and cfg_path == PATH:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("rider", "name", rider_name)
	cfg.set_value("rider", "ftp", ftp)
	cfg.set_value("rider", "weight", weight)
	cfg.set_value("rider", "max_hr", max_hr)
	cfg.set_value("rider", "threshold_hr", threshold_hr)
	cfg.set_value("rider", "hr_basis", int(hr_basis))
	cfg.set_value("rider", "hr_zones", hr_manual)
	cfg.set_value("rider", "kit", kit)
	cfg.set_value("rider", "kit_rev", 1)
	cfg.set_value("rider", "figure", figure)
	cfg.set_value("style", "jersey", jersey_color)
	cfg.set_value("style", "jersey_accent", jersey_accent)
	cfg.set_value("style", "shorts", shorts_color)
	cfg.set_value("style", "shorts_accent", shorts_accent)
	cfg.set_value("style", "bidon", bidon_color)
	cfg.set_value("style", "bidon_accent", bidon_accent)
	cfg.set_value("style", "helmet", helmet_color)
	cfg.set_value("style", "helmet_accent", helmet_accent)
	cfg.set_value("style", "skin", skin)
	cfg.set_value("style", "jersey_pattern", jersey_pattern)
	cfg.set_value("style", "shorts_pattern", shorts_pattern)
	cfg.set_value("style", "bidon_pattern", bidon_pattern)
	cfg.set_value("style", "helmet_pattern", helmet_pattern)
	cfg.set_value("style", "jersey_overlay", jersey_overlay)
	cfg.set_value("style", "shorts_overlay", shorts_overlay)
	cfg.set_value("style", "bidon_overlay", bidon_overlay)
	cfg.set_value("style", "helmet_overlay", helmet_overlay)
	cfg.set_value("style", "bike_frame", bike_frame)
	cfg.set_value("style", "bike_accent", bike_accent)
	cfg.set_value("style", "bike_trim", bike_trim)
	cfg.set_value("style", "bike_tyre", bike_tyre)
	cfg.set_value("style", "bike_pattern", bike_pattern)
	cfg.set_value("style", "bike_overlay", bike_overlay)
	SafeFile.store(cfg_path, cfg.encode_to_text())


## The heart-rate zones of this rider (see HrZones); empty if they are unknown.
func hr_limits() -> PackedInt32Array:
	match hr_basis:
		HrZones.From.THRESHOLD:
			return HrZones.from_reference(threshold_hr, HrZones.OF_THRESHOLD)
		HrZones.From.MANUAL:
			return hr_manual
	return HrZones.from_reference(max_hr, HrZones.OF_MAXIMUM)


## Zones by hand start from the ones in use, or from a typical maximum.
func use_hr_basis(basis: HrZones.From) -> void:
	if basis == HrZones.From.MANUAL and hr_manual.is_empty():
		var now := hr_limits()
		hr_manual = HrZones.cleaned(now if not now.is_empty() else HrZones.from_reference(185, HrZones.OF_MAXIMUM))
	hr_basis = basis


## Back to the default kit colours, patterns and overlays.
func reset_style() -> void:
	kit = 1
	jersey_color = Color(0.95, 0.55, 0.12, 1)
	jersey_accent = Color(0.90, 0.90, 0.88, 1)
	shorts_color = Color(0.075, 0.08, 0.095, 1)
	shorts_accent = Color(0.90, 0.90, 0.88, 1)
	bidon_color = Color(0.92, 0.93, 0.92, 1)
	bidon_accent = Color(0.95, 0.55, 0.12, 1)
	helmet_color = Color(0.88, 0.88, 0.87, 1)
	helmet_accent = Color(0.12, 0.13, 0.15, 1)
	skin = SKIN_DEFAULT
	jersey_pattern = "none"
	shorts_pattern = "none"
	bidon_pattern = "none"
	helmet_pattern = "none"
	jersey_overlay = ""
	shorts_overlay = ""
	bidon_overlay = ""
	helmet_overlay = ""
	bike_frame = Color(0.05, 0.22, 0.50, 1)
	bike_accent = Color(0.95, 0.55, 0.12, 1)
	bike_trim = Color(0.075, 0.08, 0.095, 1)
	bike_tyre = Color(0.60, 0.44, 0.27, 1)
	bike_pattern = "none"
	bike_overlay = ""


## Colour of a legacy jersey preset; index 0 was the original graphite texture.
static func kit_color(i: int) -> Color:
	if i >= 0 and i < KIT_COLORS.size():
		var c: Color = KIT_COLORS[i]
		if c.a > 0.0:
			return Color(c.r, c.g, c.b, 1.0)
	return COLORS[0].color


## Nearest legacy jersey preset for the online profile (0 is reserved for "default").
static func nearest_kit(col: Color) -> int:
	var best := 1
	var best_d := INF
	for i in range(1, KIT_COLORS.size()):
		var c := kit_color(i)
		var d := pow(c.r - col.r, 2.0) + pow(c.g - col.g, 2.0) + pow(c.b - col.b, 2.0)
		if d < best_d:
			best_d = d
			best = i
	return best


static func skin_color(i: int) -> Color:
	return SKIN_TONES[clampi(i, 0, SKIN_TONES.size() - 1)].color


static func skin_key(i: int) -> String:
	return str(SKIN_TONES[clampi(i, 0, SKIN_TONES.size() - 1)].name)


static func pattern_index(id: String) -> int:
	return maxi(0, PATTERNS.find(_pattern(id)))


static func _pattern(id: String) -> String:
	return id if PATTERNS.has(id) else "none"


static func _color(v: Variant, fallback: Color) -> Color:
	if v is Color:
		var c := v as Color
		return Color(c.r, c.g, c.b, 1.0)
	return fallback


func wkg() -> float:
	return float(ftp) / maxf(weight, 1.0)
