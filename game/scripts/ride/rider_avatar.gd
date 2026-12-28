# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RiderAvatar
extends Node3D

signal event_started(event_name: String)
## Rider + bike. The bike is the procedural BikeModel; the rider is the rigged
## Meshy character (Mixamo skeleton), posed procedurally every frame from a small
## ride model:
##  - drivetrain: picks the gear that fits cadence and speed (one cog at a time,
##    with hysteresis), freewheels when the rider stops pedalling and settles the
##    cranks level, wheels roll at road speed
##  - balance: leans into corners (tan lean = v^2 * curvature / g) through a
##    damped roll response, kinematic steering with small corrections, road buzz
##  - posture: hoods / drops / tops, aero tuck on fast descents, out-of-the-saddle
##    bouts on climbs and in sprints with the bike rocking under the rider,
##    sliding forward on the saddle when climbing hard
##  - body language: breathing rate and depth follow the effort and stay high for
##    a while after it, shoulders rock and the head drops when it hurts, head bob
##    with the pedal stroke; relaxed riders look around, drink, sit up or stand to
##    stretch.
## Faces -Z, origin on the ground under the bottom bracket. Falls back to a
## primitive rider if the model is missing.

const RIDER_MODEL := "res://assets/rider/rider.glb"
const NECK_IN := 0.034                    # how far the head sinks towards the shoulders (m)
const PEDAL_H := -0.013                   # pedal spindle to the sole, less the thickness of the sole below the rest pose (m)
const THIGH := 0.46
const SHIN := 0.46
const ACTOR_SHADER := preload("res://shaders/actor.gdshader")
const G := 9.81

@export var jersey := Color(0.93, 0.45, 0.12)
@export var shorts := Color(0.08, 0.08, 0.1)
@export var frame_col := Color(0.05, 0.22, 0.5)
@export var bike_type := RidePhysics.BIKE_ROAD

var crank_angle := 0.0
var ftp := 220.0
var virtual_gear := 0                 # 0 = automatic visual gears; >= 1 = virtual shifting
var virtual_gear_ratio := 0.0         # > 0 = ratio for visual drivetrain mapping
var bike: BikeModel

var _body: Node3D                     # rolls with the bike in corners
var _wheel_spin := 0.0
var _hip := Vector3(0, 1.0, 0.21)     # seated hip-joint centre
var _hip_stand := Vector3.ZERO
var _saddle_y := 0.94
var _leg_len := 0.92
var _hip_half := 0.09
var _foot_rest := 0.45      # how far ankle -> ball of the foot points down with the shoe level (radians)
var _sole := 0.05           # ball joint above the pedal spindle, with the shoe level (m)
var _legs := {}                       # primitive fallback: side -> [thigh, shin, foot]
var _skin := Color(0.86, 0.67, 0.54)

# Skinned rider
var _sk: Skeleton3D
var _rest: Array[Transform3D] = []    # global rest poses, skeleton space
var _par := PackedInt32Array()
var _b := {}                          # short bone name -> index
var _to_sk := Transform3D.IDENTITY    # body space -> skeleton space
var _from_sk := Transform3D.IDENTITY
var _aim_child := {}                  # bone -> child bone whose joint it points at
var _leans := {}                      # posture -> torso lean
static var _fits := {}                # person and kind of bike -> _leans

# Pose inputs (body space), refreshed every frame
var _p_hip := Vector3.ZERO
var _p_lean := 0.8
var _p_roll := 0.0                    # torso roll, + = right shoulder down
var _p_twist := 0.0
var _p_pelvis_roll := 0.0
var _p_breath := 0.0
var _p_shrug := 0.0
var _p_head_pitch := 0.3              # head top forward of vertical (radians)
var _p_head_yaw := 0.0                # + = looking left
var _p_head_roll := 0.0
var _p_wrist: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]          # left, right
var _p_hand_dir: Array[Vector3] = [Vector3.FORWARD, Vector3.FORWARD]
var _p_hand_roll: Array[float] = [0.0, 0.0]   # palm turned inwards (radians)
var _p_grip: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]   # finger wrap, index wrap, thumb flex (1 = round the bar)
var _p_oppose: Array[float] = [0.0, 0.0]   # thumb swing across the palm (- = towards the fingers)
var _p_bar: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]      # bar point the fist closes round
var _p_on_bar: Array[float] = [1.0, 1.0]
var _grip_fix: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]   # learned wrist offset that centres the fist on the bar   # finger wrap, index wrap, thumb wrap (1 = round the bar)
var _p_elbow_pole: Array[Vector3] = [Vector3(-0.6, -0.5, 0.45), Vector3(0.6, -0.5, 0.45)]
var _head_pos := Vector3(0, 1.45, -0.25)
var _head_fwd := Vector3.FORWARD

# Ride state
var _t := 0.0
var _rng := RandomNumberGenerator.new()
var _effort := 0.0        # power / FTP, ~3 s smoothing
var _drive := 0.0         # breathing drive: up in ~15 s, down in ~40 s
var _strain := 0.0        # sustained effort above threshold, 0..1
var _breath_ph := 0.0
var _coast := 0.0         # 1 while freewheeling
var _knee_bend_l := 0.0
var _knee_bend_r := 0.0
var _hip_flex_l := 0.0
var _hip_flex_r := 0.0
var _muscle_geo := Vector4(0.89, 0.525, 0.137, 1.44)
var _muscle_bulk := 1.0
var _body_build := Vector4.ZERO
var _body_weight := 70.0
var _body_ftp := 315.0
var _has_body := false


## Who rides: "" = the standard rider, else the name of a Figure ("rider_woman").
## Set before the avatar enters the tree.
var person := ""
var _figure: Figure
var _model: Node3D


const CLOTH := preload("res://assets/rider/rider_cloth.png")
const LIFT := preload("res://assets/rider/rider_lift.png")
const CLOTH_FPS := 20.0      # of the baked folds, at the speed they were baked for
const CLOTH_SPEED := 9.5     # m/s
const SKIN_MASK := preload("res://assets/rider/rider_skin_mask.png")
const WOMAN_SKIN_MASK := preload("res://assets/actors/rider_woman_skin_mask.png")
## What tools/make_rider_masks.py measured on the two models: the cut of the clothes
## (see the uniforms of the same names in actor.gdshader), brightness and tone of the
## painted skin, brightness of the painted helmet and where its shell lies.
const FIT := {
	man = {
		armhole = Vector4(0.158, 1.262, 0.166, 1.420), ends = Vector4(0.3579, 0.3737, 0.200, 0.599),
		torso = Vector4(0.1721, 0.9926, 1.3520, -0.0484),
		arm = Vector4(0.1905, 1.3848, -0.0656, -0.1793), arm_axis = Vector4(-0.3661, 0.9296, -0.0420, 0.0559),
		leg = Vector4(0.0731, 0.8954, -0.0075, -0.2785), leg_axis = Vector4(-0.1085, 0.9931, -0.0447, 0.0852),
		skin_lum = 0.2366, skin = Color(0.688, 0.449, 0.334, 1), helmet_lum = 0.7244, helmet = Vector3(1.637, 1.780, -0.004),
	},
	woman = {
		armhole = Vector4(0.133, 1.205, 0.139, 1.345), ends = Vector4(0.2746, 0.3597, 0.166, 0.510),
		torso = Vector4(0.1439, 0.9593, 1.2950, -0.0339),
		arm = Vector4(0.1583, 1.3142, -0.0438, -0.1518), arm_axis = Vector4(-0.4675, 0.8839, 0.0112, 0.0415),
		leg = Vector4(0.0907, 0.8687, -0.0110, -0.2571), leg_axis = Vector4(-0.0322, 0.9990, 0.0322, 0.0736),
		skin_lum = 0.2707, skin = Color(0.689, 0.506, 0.401, 1), helmet_lum = 0.7193, helmet = Vector3(1.524, 1.682, -0.004),
	},
}
const DEFAULT_JERSEY := Color(0.30, 0.31, 0.33, 1)
const DEFAULT_SHORTS := Color(0.075, 0.08, 0.095, 1)
const DEFAULT_ACCENT := Color(0.90, 0.90, 0.88, 1)
# The muscle offsets read stronger on the male build; keep his flex subtle.
const MUSCLE_BULK := {man = 0.65, woman = 1.0}
const DEFAULT_BIDON := Color(0.92, 0.93, 0.92, 1)
const DEFAULT_BIDON_ACCENT := Color(0.95, 0.55, 0.12, 1)

static var cloth_on := true   # off only to compare (--off=cloth)
static var _cloth_count := 0

var _cloth: Array[ShaderMaterial] = []
var _cloth_frame := 0.0
var _sweat := 0.0            # 0..1, slowly: skin shines after a hard effort
var _sweat_set := -1.0
var _curv := 0.0             # road curvature now (+ = right)
var _glance := 0.0           # head turned into the bend
var _shift := 0.0            # weight shifted on the saddle, -1..1


var _kit := Color(0, 0, 0, 0)
var _style := {}                      # style dictionary from RiderStyle.look()
var _rider_mats: Array[ShaderMaterial] = []
var _prim_jersey: ShaderMaterial
var _prim_shorts: ShaderMaterial
var _prim_skin: ShaderMaterial


func set_kit(col: Color) -> void:
	_kit = col
	_style["jersey"] = col
	_apply_look()


## Full kit look from RiderStyle.look(profile): colours, pattern numbers, SVG
## overlay textures and skin tone. Missing keys mean "leave the original texture".
func set_look(style: Dictionary) -> void:
	_style = style.duplicate()
	if _style.has("jersey"):
		_kit = _style.jersey
	_apply_look()


func _apply_look() -> void:
	if _body == null:
		return
	var fit: Dictionary = FIT.woman if person != "" else FIT.man
	_apply_muscle_look()
	_apply_helmet_look(fit)
	var has_skin := _style.has("skin")
	var jersey_col: Color = _style.get("jersey", _kit)
	if jersey_col.a <= 0.0:
		jersey_col = DEFAULT_JERSEY
	var jersey_tex := _style.get("jersey_overlay_tex", null) as Texture2D
	var shorts_col: Color = _style.get("shorts", DEFAULT_SHORTS)
	var shorts_tex := _style.get("shorts_overlay_tex", null) as Texture2D
	for sm in _rider_mats:
		if not is_instance_valid(sm):
			continue
		sm.set_shader_parameter("dressed", true)
		sm.set_shader_parameter("garment_armhole", fit.armhole)
		sm.set_shader_parameter("garment_ends", fit.ends)
		sm.set_shader_parameter("garment_torso", fit.torso)
		sm.set_shader_parameter("garment_limb_at", [fit.arm, fit.leg])
		sm.set_shader_parameter("garment_limb_axis", [fit.arm_axis, fit.leg_axis])
		sm.set_shader_parameter("kit_tint", jersey_col)
		sm.set_shader_parameter("jersey_pattern", float(_style.get("jersey_pattern", 0.0)))
		sm.set_shader_parameter("jersey_pattern_col", _style.get("jersey_accent", DEFAULT_ACCENT))
		sm.set_shader_parameter("use_jersey_overlay", jersey_tex != null)
		if jersey_tex != null:
			sm.set_shader_parameter("jersey_overlay_tex", jersey_tex)
			sm.set_shader_parameter("jersey_overlay_tiles", RiderStyle.runs_on(jersey_tex))
		sm.set_shader_parameter("shorts_tint", shorts_col)
		sm.set_shader_parameter("shorts_pattern", float(_style.get("shorts_pattern", 0.0)))
		sm.set_shader_parameter("shorts_pattern_col", _style.get("shorts_accent", DEFAULT_ACCENT))
		sm.set_shader_parameter("use_shorts_overlay", shorts_tex != null)
		if shorts_tex != null:
			sm.set_shader_parameter("shorts_overlay_tex", shorts_tex)
		# Without a chosen tone the arms and legs take the one of the painted face.
		sm.set_shader_parameter("skin_tint", _style.get("skin", fit.skin))
		sm.set_shader_parameter("skin_ref_lum", float(fit.skin_lum))
		sm.set_shader_parameter("skin_mask", WOMAN_SKIN_MASK if person != "" else SKIN_MASK)
		sm.set_shader_parameter("use_skin_mask", has_skin)
	if _model == null:
		# Primitive fallback rider: the masks have no UVs, so only base colours.
		jersey = jersey_col
		shorts = shorts_col
		if has_skin:
			_skin = _style.get("skin", _skin)
		for pair in [[_prim_jersey, jersey], [_prim_shorts, shorts], [_prim_skin, _skin]]:
			if pair[0] != null:
				(pair[0] as ShaderMaterial).set_shader_parameter("albedo", pair[1])
	if bike != null:
		_apply_bike_look()


## Applies the helmet shell colour, pattern and print to the rider mask
## material. Missing style values keep the original white shell on
## traffic/NPC riders.
func _apply_helmet_look(fit: Dictionary) -> void:
	var has_helmet := _style.has("helmet")
	var col: Color = _style.get("helmet", Color(0.88, 0.88, 0.87, 1))
	var accent: Color = _style.get("helmet_accent", Color(0.12, 0.13, 0.15, 1))
	var pattern := float(_style.get("helmet_pattern", 0.0)) if has_helmet else 0.0
	var tex := (_style.get("helmet_overlay_tex", null) as Texture2D) if has_helmet else null
	for sm in _rider_mats:
		if not is_instance_valid(sm):
			continue
		sm.set_shader_parameter("use_helmet_mask", has_helmet)
		sm.set_shader_parameter("helmet_tint", col)
		sm.set_shader_parameter("helmet_ref_lum", float(fit.helmet_lum))
		sm.set_shader_parameter("helmet_pattern", pattern)
		sm.set_shader_parameter("helmet_pattern_col", accent)
		sm.set_shader_parameter("use_helmet_overlay", tex != null)
		if tex != null:
			sm.set_shader_parameter("helmet_overlay_tex", tex)
		sm.set_shader_parameter("helmet_geo", fit.helmet)


func _apply_bike_look() -> void:
	if bike == null:
		return
	if _style.has("bike_frame"):
		bike.set_bike_look({
			bike_frame = _style.get("bike_frame", bike.frame_col),
			bike_accent = _style.get("bike_accent", bike.accent_col),
			bike_trim = _style.get("bike_trim", bike.trim_col),
			bike_tyre = _style.get("bike_tyre", bike.tyre_col),
			bike_pattern = float(_style.get("bike_pattern", 0.0)),
			bike_overlay_tex = _style.get("bike_overlay_tex", null),
		})
	var accent: Color = _style.get("bidon_accent", DEFAULT_BIDON_ACCENT)
	var overlay := _style.get("bidon_overlay_tex", null) as Texture2D
	bike.set_bidon_look({
		bidon = _style.get("bidon", DEFAULT_BIDON),
		bidon_accent = accent,
		bidon_pattern = float(_style.get("bidon_pattern", 0.0)),
		bidon_overlay_tex = overlay,
	})


## Finds the material that wears the jersey and hands it the baked folds.
func _find_cloth(model: Node3D) -> void:
	_cloth.clear()
	_cloth_count += 1
	_cloth_frame = fmod(_cloth_count * 6.2, 16.0)   # side by side they do not flutter in step
	if _figure != null:
		var folds := Figure.FOLDER + person + "_cloth.png"
		if ResourceLoader.exists(folds):
			_figure.material.set_shader_parameter("person", 1.0)
			_figure.material.set_shader_parameter("cloth_tex", load(folds))
			_figure.material.set_shader_parameter("cloth_lift", load(folds.replace("_cloth", "_lift")))
			_cloth.append(_figure.material)
		return
	for mi: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		for si in mi.get_surface_override_material_count():
			var sm := mi.get_surface_override_material(si) as ShaderMaterial
			var tex := sm.get_shader_parameter("albedo_tex") as Texture2D if sm else null
			if tex and tex.resource_path.get_file().begins_with("rider_Image_0"):
				sm.set_shader_parameter("person", 1.0)
				sm.set_shader_parameter("cloth_tex", CLOTH)
				sm.set_shader_parameter("cloth_lift", LIFT)
				_cloth.append(sm)


## The jersey flutters with the headwind; standing still it just hangs in its folds.
func _update_cloth(speed: float, dt: float) -> void:
	var wind := clampf(speed / CLOTH_SPEED, 0.0, 1.6)
	_cloth_frame = fposmod(_cloth_frame + CLOTH_FPS * wind * dt, 16.0)
	var sweat_want := smoothstep(0.75, 1.3, _drive)
	_sweat = lerpf(_sweat, sweat_want, 1.0 - exp(-dt / (30.0 if sweat_want > _sweat else 90.0)))
	if absf(_sweat - _sweat_set) > 0.005:
		_sweat_set = _sweat
		for m in _cloth:
			m.set_shader_parameter("sweat", _sweat)
	for m in _cloth:
		m.set_shader_parameter("cloth_frame", _cloth_frame)
		m.set_shader_parameter("cloth_amount", lerpf(0.45, 1.0, minf(wind, 1.0)) if cloth_on else 0.0)


## Adapts the rider's build smoothly from weight (kg) and FTP (W).
## The base models represent top fitness; values saturate gently so extreme
## inputs stay natural and respectful.
func set_body(weight_kg: float, ftp_w: float) -> void:
	_body_weight = clampf(weight_kg, 35.0, 150.0)
	_body_ftp = clampf(ftp_w, 80.0, 500.0)
	_has_body = true
	_apply_body_build()


## Resets the rider back to the unmodified base athletic model.
func clear_body() -> void:
	_has_body = false
	_apply_body_build()


## Returns the current physique morph vector (softness, limb_fullness, leg_power, broadness).
func body_build() -> Vector4:
	return _body_build


## Computes bounded, semi-realistic physique morph weights from weight (kg) and FTP (W).
## Base meshes correspond to top cycling fitness (~4.5 W/kg male, ~4.0 W/kg female).
static func body_build_for(weight_kg: float, ftp_w: float, is_female: bool) -> Vector4:
	var w := clampf(weight_kg, 35.0, 150.0)
	var f := clampf(ftp_w, 80.0, 500.0)
	var ref_w := 58.0 if is_female else 70.0
	var span_w := 24.0 if is_female else 28.0
	var low_wkg := 1.6 if is_female else 1.8
	var top_wkg := 4.0 if is_female else 4.5
	var ref_ftp := 215.0 if is_female else 290.0

	var wkg := f / w
	var fit := smoothstep(low_wkg, top_wkg, wkg)
	var unfit := 1.0 - fit
	# Soft saturation via tanh keeps even extreme profile sliders dignified and natural.
	var mass_k := tanh((w - ref_w) / span_w)
	var heavy := maxf(mass_k, 0.0)
	var light := maxf(-mass_k, 0.0)

	var softness := clampf(heavy * (0.28 + 0.72 * unfit) + unfit * 0.24 * (1.0 - light) - light * fit * 0.28, -0.25, 1.0)
	var limb_fullness := clampf(heavy * 0.92 + unfit * 0.14 * (1.0 - light) - light * 0.34, -0.30, 1.0)
	var abs_power := smoothstep(ref_ftp * 0.55, ref_ftp * 1.45, f)
	var leg_power := clampf((abs_power - 0.35) * 1.15 * (0.45 + 0.55 * fit) - unfit * 0.22, -0.25, 1.0)
	var broadness := clampf(heavy * 0.68 + maxf(leg_power, 0.0) * 0.24 - light * 0.28, -0.25, 0.85)
	return Vector4(softness, limb_fullness, leg_power, broadness)


func _apply_body_build() -> void:
	_body_build = body_build_for(_body_weight, _body_ftp, person != "") if _has_body else Vector4.ZERO
	var base_bulk := float(MUSCLE_BULK.woman if person != "" else MUSCLE_BULK.man)
	var tone_scale := lerpf(0.60, 1.18, clampf(0.5 + 0.5 * _body_build.z, 0.0, 1.0)) if _has_body else 1.0
	_muscle_bulk = base_bulk * tone_scale
	for sm in _rider_mats:
		if not is_instance_valid(sm):
			continue
		sm.set_shader_parameter("body_build", _body_build)
		sm.set_shader_parameter("muscle_amount", _muscle_bulk)


## Initialises the muscle uniforms; rest joint heights (rest pose space) are
## resolved from the skeleton so both riders share the masks in actor.gdshader.
func _apply_muscle_look() -> void:
	if _rider_mats.is_empty():
		return
	if _b.has("LeftUpLeg") and _b.has("RightUpLeg") and _b.has("LeftLeg") and _b.has("RightLeg") and _b.has("LeftFoot") and _b.has("RightFoot"):
		var hip_y: float = (_rest_pos("LeftUpLeg").y + _rest_pos("RightUpLeg").y) * 0.5
		var knee_y: float = (_rest_pos("LeftLeg").y + _rest_pos("RightLeg").y) * 0.5
		var ankle_y: float = (_rest_pos("LeftFoot").y + _rest_pos("RightFoot").y) * 0.5
		var neck_y: float = _rest_pos("Neck").y if _b.has("Neck") else hip_y + 0.52
		_muscle_geo = Vector4(hip_y, knee_y, ankle_y, neck_y)
	_apply_body_build()
	for sm in _rider_mats:
		if not is_instance_valid(sm):
			continue
		sm.set_shader_parameter("muscle_amount", _muscle_bulk)
		sm.set_shader_parameter("muscle_geo", _muscle_geo)
		sm.set_shader_parameter("body_build", _body_build)
		sm.set_shader_parameter("leg_muscle_a", Vector4.ZERO)
		sm.set_shader_parameter("leg_muscle_b", Vector4.ZERO)
		sm.set_shader_parameter("hip_muscle", Vector4.ZERO)
		sm.set_shader_parameter("torso_muscle", Vector4(0.5, 0.0, 0.0, 0.6))


## Subtle breathing/core movement and pedalling muscle tone, sent each frame to
## the rider's vertex shader. The masks are in the rest pose, so the flex stays
## on the anatomy while the skeleton moves.
func _update_muscles(_dt: float) -> void:
	if _rider_mats.is_empty():
		return
	var effort := clampf(_effort, 0.0, 1.35)
	var tone := lerpf(0.22, 1.0, clampf(effort / 1.15, 0.0, 1.0)) * (1.0 - 0.78 * _coast)
	# Smooth round pedal stroke: one leg pushes while the other recovers.
	var s_r := 0.5 + 0.5 * sin(crank_angle)
	var s_l := 1.0 - s_r
	var push_l := s_l * s_l * (3.0 - 2.0 * s_l)
	var push_r := s_r * s_r * (3.0 - 2.0 * s_r)
	var knee_l := smoothstep(0.55, 2.05, _knee_bend_l)
	var knee_r := smoothstep(0.55, 2.05, _knee_bend_r)
	var quad_l := tone * (0.24 + 0.76 * push_l)
	var quad_r := tone * (0.24 + 0.76 * push_r)
	var ham_l := tone * (0.16 + 0.64 * (1.0 - push_l))
	var ham_r := tone * (0.16 + 0.64 * (1.0 - push_r))
	var calf_l := tone * (0.22 + 0.34 * push_l + 0.34 * knee_l)
	var calf_r := tone * (0.22 + 0.34 * push_r + 0.34 * knee_r)
	var glute_l := tone * (0.28 + 0.72 * push_l)
	var glute_r := tone * (0.28 + 0.72 * push_r)
	var flex_l := smoothstep(0.35, 1.0, _hip_flex_l)
	var flex_r := smoothstep(0.35, 1.0, _hip_flex_r)
	var breath := 0.5 + 0.5 * clampf(_p_breath, -1.0, 1.0)
	var sway := sin(crank_angle) * (1.0 - _coast) * (0.35 + 0.65 * smoothstep(0.6, 1.2, effort))
	var torso := Vector4(breath, effort, sway, clampf(_p_lean, 0.0, 1.2))
	var hip_m := Vector4(flex_l, flex_r, glute_l, glute_r)
	for sm in _rider_mats:
		if not is_instance_valid(sm):
			continue
		sm.set_shader_parameter("muscle_amount", _muscle_bulk)
		sm.set_shader_parameter("muscle_geo", _muscle_geo)
		sm.set_shader_parameter("leg_muscle_a", Vector4(quad_l, ham_l, calf_l, knee_l))
		sm.set_shader_parameter("leg_muscle_b", Vector4(quad_r, ham_r, calf_r, knee_r))
		sm.set_shader_parameter("hip_muscle", hip_m)
		sm.set_shader_parameter("torso_muscle", torso)


## 1 while freewheeling (smoothed), for the drivetrain sounds.
func coasting() -> float:
	return _coast


var _light_mode := BikeModel.LIGHTS_OFF
var _light_shadows := true
var _roughness := 0.0
var _fork_compress := 0.0

## Enables/disables the bike's night lights (BikeModel.LIGHTS_OFF .. LIGHTS_FULL).
func set_lights(mode: int) -> void:
	_light_mode = mode
	if bike:
		bike.set_lights(mode)


## Controls whether the bike's headlight casts shadows (player bike, quality preset).
func set_light_shadows(enabled: bool) -> void:
	_light_shadows = enabled
	if bike:
		bike.set_light_shadows(enabled)


var _stand := 0.0         # 0 seated .. 1 out of the saddle
var _stand_timer := 0.0
var _climb_clock := 8.0
var _tuck := 0.0
var _grip_w := Vector3(1, 0, 0)   # weights: hoods, drops, tops
var _fore := 0.0
var _roll := 0.0
var _roll_v := 0.0
var _rear_slip := 0.0
var _rear_slip_v := 0.0
var _rock := 0.0
var _steer := 0.0
var _look := 0.0
var _look_target := 0.0
var _look_timer := 6.0
var _event := ""          # "", "drink", "situp", "stretch"
var _event_t := 0.0
var _event_clock := 60.0
var phone_open := false
var _phone_blend := 0.0
var _phone_node: Node3D
var _tablet_node: Node3D
var _tablet_screen_mat: StandardMaterial3D
var _tablet_visible := false
var _shift_cool := 0.0
var _shift_tap: Array[float] = [0.0, 0.0]
var _gear_init := false
var _prev_virtual_gear := 0
const THUMB_FLEX := Vector3(0.35, 0.55, 0.45)
const THUMB_UNDER := Vector2(1.45, -0.30)   # thumb flex scale and opposition on flat / drops / tops
var _fingers := {}        # finger bone -> [curl axis (skeleton rest space), hand index, digit, joint]
var _grip_squeeze := 1.0


func _ready() -> void:
	_rng.seed = 4242
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	_model = _load_rider()
	_build_bike(_model != null)
	if _model:
		_body.add_child(_model)
		_recompute_posture_fit()
	else:
		_build_primitive_rider()
		_update_legs()
	_phone_node = _build_phone_prop()
	_body.add_child(_phone_node)
	_tablet_node = _build_tablet_prop()
	_body.add_child(_tablet_node)
	_event_clock = _rng.randf_range(45.0, 100.0)
	ContactShadow.add_to(self, Vector2(1.0, 2.5), 0.55, 1.0)
	_apply_look()


func _build_bike(has_model: bool) -> void:
	if bike:
		bike.free()
	bike = BikeModel.new()
	bike.bike_type = RidePhysics.valid_bike(bike_type)
	bike.frame_col = frame_col
	bike.configure_geometry()
	if has_model:
		_fit_bike_to_rider()
	bike.setup(_saddle_y)
	_apply_bike_look()
	bike.set_light_shadows(_light_shadows)
	bike.set_lights(_light_mode)
	_body.add_child(bike)
	_gear_init = false
	_prev_virtual_gear = 0
	_grip_fix = [Vector3.ZERO, Vector3.ZERO]


func _recompute_posture_fit() -> void:
	_hip_stand = Vector3(0, _hip.y + 0.05, bike.bb.z + 0.085)
	var fit := "%s %s" % [person, bike.bike_type]
	if not _fits.has(fit):       # takes ten milliseconds
		var now := [crank_angle, _coast]
		crank_angle = 0.0
		_coast = 0.0
		_fits[fit] = {
			hoods = _solve_lean_for(_hip, Vector3(1, 0, 0), 0.84, 0.0),
			drops = _solve_lean_for(_hip, Vector3(0, 1, 0), 0.85, 0.0),
			tops = _solve_lean_for(_hip, Vector3(0, 0, 1), 0.93, 0.0),
			tuck = _solve_lean_for(_hip + Vector3(0, 0, 0.02), Vector3(0, 1, 0), 0.78 if bike.is_mtb() else 0.7, 0.0),
			stand = _solve_lean_for(_hip_stand, Vector3(1, 0, 0), 0.74, 1.0),
		}
		crank_angle = now[0]
		_coast = now[1]
	_leans = _fits[fit]
	_set_grips(_grip_w)
	_p_hip = _hip
	_p_lean = _leans.hoods
	_pose(0.0)


## Puts another rider on the bike (see `person`), also while riding.
func set_person(who: String) -> void:
	if person == who:
		return
	person = who
	if _body == null:
		return
	if _model != null:
		_body.remove_child(_model)
		_model.queue_free()
	_figure = null
	_sk = null
	_b.clear()
	_aim_child.clear()
	_fingers.clear()
	_model = _load_rider()
	_build_bike(_model != null)
	if _model != null:
		_body.add_child(_model)
		_recompute_posture_fit()
	_apply_look()


## Switches between road bike and hardtail MTB, refitting rider posture live.
func set_bike_type(kind: String) -> void:
	var next := RidePhysics.valid_bike(kind)
	if bike_type == next and bike != null:
		return
	bike_type = next
	if _body == null:
		return
	_build_bike(_sk != null)
	if _sk != null:
		_recompute_posture_fit()
	else:
		_update_legs()


## speed m/s, cadence rpm, power W, grade (rise/run), curvature 1/m (+ = right turn),
## roughness 0..1 (dirt trail), rear_slip_target rad (+ = rear slides right during a left turn),
## lean_bounds (min_lean, max_lean) rad to keep leaned handlebars/shoulders clear of nearby road users.
func animate(speed: float, cadence: float, dt: float, power := -1.0, grade := 0.0, curvature := 0.0, roughness := 0.0, rear_slip_target := 0.0, lean_bounds := Vector2(-1.0, 1.0)) -> void:
	if power < 0.0:
		power = cadence * 2.2
	_roughness = clampf(roughness, 0.0, 1.0)
	_curv = curvature
	var e_now := power / maxf(ftp, 50.0)
	if _t == 0.0:   # warm start: no slow fade-in of the effort cues
		_effort = e_now
		_drive = clampf(e_now, 0.0, 1.6)
		_strain = smoothstep(0.95, 1.25, e_now)
		_sweat = smoothstep(0.75, 1.3, _drive)
	_t += dt
	_effort = lerpf(_effort, e_now, 1.0 - exp(-dt / 3.0))
	_drive = lerpf(_drive, clampf(e_now, 0.0, 1.6), 1.0 - exp(-dt / (15.0 if e_now > _drive else 40.0)))
	_strain = lerpf(_strain, smoothstep(0.95, 1.25, _effort), 1.0 - exp(-dt / (8.0 if _effort > 1.0 else 20.0)))
	_update_cranks(cadence, dt)
	_wheel_spin = fposmod(_wheel_spin + speed / bike.r_tyre() * dt, TAU)
	_update_gears(speed, cadence, dt)
	_update_posture(speed, cadence, power, grade, dt)
	_update_dynamics(speed, curvature, cadence, dt, rear_slip_target, lean_bounds)
	_update_cloth(speed, dt)
	bike.update(crank_angle, _wheel_spin, _steer, [-_foot_pitch(-1.0, crank_angle), -_foot_pitch(1.0, crank_angle)], dt, _fork_compress)
	_update_tablet_transform()
	if _sk:
		_set_pose_inputs(dt)
		_pose(crank_angle)
	else:
		_update_legs()
	_update_muscles(dt)


## Current rear-tyre yaw slip angle (radians) for tests and telemetry.
func rear_slip_angle() -> float:
	return _rear_slip


## Triggers a victory celebration gesture when crossing the finish line.
func celebrate(big: bool) -> void:
	if phone_open or _phone_blend > 0.05:
		return
	_event = "celebrate" if big else "fistpump"
	_event_t = 0.0
	if bike != null:
		bike.bottle.transform = bike.bottle_home


## Current corner roll angle (radians, + = leaning into a right turn).
func lean_angle() -> float:
	return _roll


## Target corner lean angle (radians, + = right turn) for a given speed, curvature
## and bike kind. Slow turns stay close to pure physical balance; faster corners
## ramp smoothly into a deeper carve, especially on the hardtail MTB where trail
## speed is lower and riders actively lay the bike over through bends.
static func corner_lean_target(speed: float, curvature: float, is_mtb: bool) -> float:
	var fast_k := smoothstep(3.5, 9.0, speed) if is_mtb else smoothstep(5.0, 12.5, speed)
	var gain := lerpf(1.0, 2.15 if is_mtb else 1.55, fast_k)
	var max_lean := 0.72 if is_mtb else 0.64
	return clampf(atan(speed * speed * curvature * gain / G), -max_lean, max_lean)


## Debug: start a body-language event ("drink", "situp", "stretch", "stand", "celebrate", "fistpump") at time t.
func debug_event(event_name: String, t: float) -> void:
	if event_name == "stand":
		_stand_timer = 60.0
		_stand = 1.0
		return
	if event_name == "phone":
		set_phone_open(true)
		_phone_blend = clampf(t, 0.0, 1.0)
		return
	_event = event_name
	_event_t = t
	if event_name == "stretch":
		_stand = 1.0


## Brings out or stows the cyclist's glowing smartphone in their right hand.
func set_phone_open(open: bool) -> void:
	phone_open = open
	if open and _event != "":
		_event = ""
		if bike != null:
			bike.bottle.transform = bike.bottle_home


## Shows or hides the optional 3D handlebar-mounted screenshare tablet.
func set_tablet_visible(on: bool) -> void:
	_tablet_visible = on
	if _tablet_node != null:
		_tablet_node.visible = on
		if on:
			_update_tablet_transform()


## Updates the live screenshare texture displayed on the 3D handlebar tablet.
func set_tablet_texture(tex: Texture2D) -> void:
	if _tablet_screen_mat == null:
		return
	_tablet_screen_mat.albedo_texture = tex
	_tablet_screen_mat.emission_texture = tex
	_tablet_screen_mat.emission_enabled = tex != null


func _build_tablet_prop() -> Node3D:
	var root := Node3D.new()
	root.name = "HandlebarTablet"
	root.visible = _tablet_visible
	# Aluminium out-front stem arm.
	var arm_mesh := BoxMesh.new()
	arm_mesh.size = Vector3(0.028, 0.012, 0.085)
	var arm := MeshInstance3D.new()
	arm.mesh = arm_mesh
	var arm_mat := StandardMaterial3D.new()
	arm_mat.albedo_color = Color(0.12, 0.13, 0.15)
	arm_mat.metallic = 0.65
	arm_mat.roughness = 0.35
	arm.material_override = arm_mat
	arm.position = Vector3(0.0, -0.055, 0.04)
	root.add_child(arm)
	# Sleek 10-inch landscape tablet chassis (23 x 14.5 cm).
	var chassis := MeshInstance3D.new()
	var cm := BoxMesh.new()
	cm.size = Vector3(0.23, 0.145, 0.010)
	chassis.mesh = cm
	var cmat := StandardMaterial3D.new()
	cmat.albedo_color = Color(0.07, 0.075, 0.09)
	cmat.metallic = 0.4
	cmat.roughness = 0.3
	chassis.material_override = cmat
	root.add_child(chassis)
	# Emissive unshaded display plane facing back (+Z) toward the rider.
	var scr := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(0.214, 0.128)
	scr.mesh = qm
	_tablet_screen_mat = StandardMaterial3D.new()
	_tablet_screen_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_tablet_screen_mat.albedo_color = Color(1.0, 1.0, 1.0)
	_tablet_screen_mat.emission = Color(0.85, 0.88, 0.95)
	_tablet_screen_mat.emission_energy_multiplier = 0.9
	scr.material_override = _tablet_screen_mat
	scr.position = Vector3(0.0, 0.0, 0.0056)
	root.add_child(scr)
	return root


func _update_tablet_transform() -> void:
	if _tablet_node == null or not _tablet_visible or bike == null or bike._steer == null:
		return
	var local_pos := bike.bar_centre + Vector3(0.0, 0.085, -0.095)
	var world_local: Vector3 = bike.transform * (bike._steer.transform * local_pos)
	var steer_basis: Basis = bike.transform.basis * bike._steer.transform.basis
	# Tilt 50 deg upward so the +Z display faces up & back toward the rider's eyes.
	_tablet_node.transform = Transform3D(steer_basis * Basis(Vector3.RIGHT, -0.88), world_local)


# --- Ride model ------------------------------------------------------------------

func _update_cranks(cadence: float, dt: float) -> void:
	_coast = move_toward(_coast, 1.0 if cadence < 8.0 else 0.0, dt * 2.0)
	if cadence >= 8.0:
		crank_angle = fposmod(crank_angle + cadence / 60.0 * TAU * dt, TAU)
	else:
		# Freewheeling: settle with the cranks level on straights, or drop the outside
		# pedal in deeper corners (0 = right crank up / left down, PI = left up / right down).
		var target := roundf((crank_angle - PI / 2.0) / PI) * PI + PI / 2.0
		var rate := 1.5
		if absf(_roll) > 0.16:
			target = 0.0 if _roll > 0.0 else PI
			rate = 3.0
		var delta_a := angle_difference(crank_angle, target)
		crank_angle = fposmod(crank_angle + clampf(delta_a, -rate * dt, rate * dt), TAU)


## Picks the chainring/cog whose cadence at this speed is closest to the rider's,
## shifting one cog at a time (rings with a compensating rear shift). When
## virtual shifting is active (`virtual_gear > 0`), mirrors the chosen virtual gear.
func _update_gears(speed: float, cadence: float, dt: float) -> void:
	if virtual_gear > 0:
		var target := VirtualGearing.visual_drivetrain_for_ratio(virtual_gear_ratio, bike.bike_type) if virtual_gear_ratio > 0.0 else VirtualGearing.visual_drivetrain(virtual_gear, bike.bike_type)
		if _prev_virtual_gear != virtual_gear:
			var front_changed := target.x != bike.gear_front
			bike.gear_front = target.x
			bike.gear_rear = target.y
			if _prev_virtual_gear > 0:
				_shift_tap[0 if front_changed else 1] = 0.3
			_prev_virtual_gear = virtual_gear
			_gear_init = true
		return
	_prev_virtual_gear = 0
	_shift_cool -= dt
	if cadence < 25.0 or speed < 1.0:
		return
	var wheel_rpm := speed / (TAU * bike.r_tyre()) * 60.0
	var rings := bike.chainrings()
	var cg := bike.cogs()
	var cur := Vector2i(bike.gear_front, bike.gear_rear)
	var best := cur
	var best_cost := INF
	var cur_cost := INF
	for f in rings.size():
		for r in cg.size():
			var cost := absf(wheel_rpm / bike.gear_ratio(f, r) - cadence)
			if rings.size() > 1 and ((f == 0 and r >= 9) or (f == 1 and r <= 1)):
				cost += 8.0   # cross-chaining (2x only)
			if f != cur.x:
				cost += 10.0
			if Vector2i(f, r) == cur:
				cur_cost = cost
			if cost < best_cost:
				best_cost = cost
				best = Vector2i(f, r)
	if not _gear_init:
		_gear_init = true
		bike.gear_front = best.x
		bike.gear_rear = best.y
		return
	# Like a real rider: put up with a cadence a few rpm off before shifting.
	if best == cur or _shift_cool > 0.0 or cur_cost < 9.0 or best_cost > cur_cost - 5.0:
		return
	if best.x != cur.x:
		bike.gear_front = best.x
		bike.gear_rear = best.y
		_shift_cool = 1.5
		_shift_tap[0] = 0.3
	else:
		bike.gear_rear += signi(best.y - cur.y)
		_shift_cool = 1.2
		_shift_tap[1] = 0.3


func _update_posture(speed: float, cadence: float, power: float, grade: float, dt: float) -> void:
	var e := _effort
	_phone_blend = move_toward(_phone_blend, 1.0 if phone_open else 0.0, dt * 2.4)
	var using_phone := phone_open or _phone_blend > 0.02
	# Aero tuck on fast descents while (nearly) coasting.
	var tuck_want := not using_phone and ((speed > 13.0 and grade < -0.02 and power < 0.35 * ftp) or (speed > 15.5 and power < 0.5 * ftp))
	_tuck = move_toward(_tuck, 1.0 if tuck_want and _event == "" else 0.0, dt * 1.2)
	# Out of the saddle: sprints, and bouts on climbs that come more often when steep.
	_stand_timer -= dt
	_climb_clock -= dt
	var sprint := power > 1.45 * ftp and cadence > 55.0
	if cadence < 30.0 or _tuck > 0.1 or using_phone or _event == "drink" or _event == "situp" or _event == "celebrate" or _event == "fistpump":
		_stand_timer = minf(_stand_timer, 0.0)
	elif sprint:
		_stand_timer = maxf(_stand_timer, 0.8)
	elif grade > 0.05 and e > 0.75 and _climb_clock <= 0.0:
		_stand_timer = _rng.randf_range(6.0, 15.0) * (0.6 + 0.8 * smoothstep(0.05, 0.12, grade))
		_climb_clock = _stand_timer + _rng.randf_range(20.0, 60.0) * (1.4 - smoothstep(0.06, 0.14, grade))
	var stand_want := _stand_timer > 0.0 or (_event == "stretch" and _event_t < 3.5)
	_stand = move_toward(_stand, 1.0 if stand_want else 0.0, dt * 2.2)
	# Grip.
	var want := Vector3(1, 0, 0)
	if _tuck > 0.0 or (sprint and speed > 10.0) or (speed > 11.5 and e > 1.0 and _stand < 0.5):
		want = Vector3(0, 1, 0)
	elif _stand < 0.5 and ((grade > 0.045 and e < 0.95) or _event == "situp"):
		want = Vector3(0, 0, 1)
	_grip_w = _grip_w.move_toward(want, dt * 2.5)
	# Slide forward on the saddle when climbing hard, back in the tuck.
	var fore_want := -0.028 * smoothstep(0.03, 0.09, grade) * smoothstep(0.8, 1.1, e) + 0.02 * _tuck
	_fore = lerpf(_fore, fore_want, 1.0 - exp(-dt * 2.0))
	_update_events(speed, grade, dt)
	# Looking around when relaxed.
	_look_timer -= dt
	if _look_timer <= 0.0:
		if _look_target != 0.0 or e > 0.8 or _stand > 0.3 or _tuck > 0.3 or _event != "":
			_look_target = 0.0
			_look_timer = _rng.randf_range(5.0, 14.0)
		else:
			_look_target = _rng.randf_range(0.35, 0.75) * (1.0 if _rng.randf() < 0.5 else -1.0)
			_look_timer = _rng.randf_range(1.2, 3.0)
	_look = lerpf(_look, _look_target, 1.0 - exp(-dt * 3.0))


func _update_events(speed: float, grade: float, dt: float) -> void:
	if phone_open or _phone_blend > 0.02:
		return
	if _event != "":
		_event_t += dt
		var dur: float = {"drink": 7.0, "situp": 5.0, "stretch": 4.5, "celebrate": 3.8, "fistpump": 2.4}.get(_event, 0.0)
		if _event_t >= dur:
			_event = ""
			bike.bottle.transform = bike.bottle_home
		return
	_event_clock -= dt
	if _event_clock > 0.0:
		return
	var calm := _effort < 0.85 and _stand < 0.1 and _tuck < 0.1 and speed > 3.0 and absf(grade) < 0.05
	if not calm:
		_event_clock = 5.0
		return
	var r := _rng.randf()
	_event = "drink" if r < 0.5 else ("situp" if r < 0.8 else "stretch")
	_event_t = 0.0
	_event_clock = _rng.randf_range(150.0, 320.0)
	event_started.emit(_event)


func _update_dynamics(speed: float, curvature: float, cadence: float, dt: float, rear_slip_target := 0.0, lean_bounds := Vector2(-1.0, 1.0)) -> void:
	# Steady-turn lean, reached through a responsive critically damped roll response.
	var mtb := bike.is_mtb()
	var lean_want := clampf(corner_lean_target(speed, curvature, mtb), lean_bounds.x, lean_bounds.y)
	var w := 6.8 if mtb else 6.0
	_roll_v += (w * w * (lean_want - _roll) - 2.0 * w * _roll_v) * dt
	_roll += _roll_v * dt
	# High-speed rear-tyre slip/drift: critically damped yaw around the front tyre contact patch.
	var slip_want := clampf(rear_slip_target, -0.26, 0.26)
	var ws := 8.5
	_rear_slip_v += (ws * ws * (slip_want - _rear_slip) - 2.0 * ws * _rear_slip_v) * dt
	_rear_slip += _rear_slip_v * dt
	if absf(_rear_slip) < 0.0002 and absf(_rear_slip_v) < 0.0005 and absf(slip_want) < 0.0002:
		_rear_slip = 0.0
		_rear_slip_v = 0.0
	# Out of the saddle the bike rocks away from the pushing pedal.
	var pedal_k := clampf(cadence / 70.0, 0.0, 1.1)
	_rock = -_stand * pedal_k * (0.016 + 0.018 * smoothstep(1.1, 1.7, _effort)) * sin(crank_angle)
	# Steering: kinematic angle for the curve, subtle counter-steer into rear slip, balance corrections.
	var wb := bike.wheelbase_rear() + bike.wheelbase_front()
	var wobble := (0.035 * (1.0 - smoothstep(1.5, 5.0, speed)) + 0.004) * sin(_t * 3.7) * sin(_t * 1.3 + 0.5)
	_steer = atan(wb * curvature) - 0.45 * _rear_slip + wobble + _stand * 0.015 * pedal_k * sin(crank_angle)
	# Road / trail buzz through the tyres; MTB suspension absorbs high-frequency chatter on dirt.
	var bump_wave := 0.55 * sin(_t * 23.0) + 0.45 * sin(_t * 41.0 + 1.3)
	var buzz_scale := 1.0 + _roughness * (1.8 if bike.is_mtb() else 3.6)
	var buzz := 0.00022 * buzz_scale * speed * (0.6 * sin(_t * 97.0) + 0.4 * sin(_t * 151.0 + 1.0))
	if bike.is_mtb():
		var spd_k := clampf(speed / 9.0, 0.0, 1.0)
		_fork_compress = (0.004 + 0.016 * _roughness) * spd_k * (0.5 + 0.5 * bump_wave) + 0.006 * _stand * (0.5 + 0.5 * sin(2.0 * crank_angle))
	else:
		_fork_compress = 0.0
	var pivot := Vector3(0.0, 0.0, -bike.wheelbase_front())
	var slip_basis := Basis(Vector3.UP, _rear_slip)
	var slip_offset := pivot - slip_basis * pivot
	_body.transform = Transform3D(slip_basis * Basis(Vector3.FORWARD, _roll), Vector3(slip_offset.x, buzz, slip_offset.z))
	bike.transform = Transform3D(Basis(Vector3.FORWARD, _rock), Vector3.ZERO)


# --- Pose inputs -----------------------------------------------------------------

func _set_grips(weights: Vector3) -> void:
	for k in 2:
		var side := -1.0 if k == 0 else 1.0
		var wsum := 0.0
		var wr := Vector3.ZERO
		var dr := Vector3.ZERO
		var br := Vector3.ZERO
		for g in 3:
			var wk: float = weights[g]
			if wk <= 0.001:
				continue
			var gr := bike.grip(g, side)
			wr += (bike.transform * (gr[0] as Vector3)) * wk
			dr += (bike.transform.basis * (gr[1] as Vector3)) * wk
			br += (bike.transform * (gr[2] as Vector3)) * wk
			wsum += wk
		_p_wrist[k] = wr / maxf(wsum, 1e-4) + _grip_fix[k]
		_p_bar[k] = br / maxf(wsum, 1e-4)
		_p_on_bar[k] = 1.0
		_p_hand_dir[k] = dr.normalized()
		var w := weights / maxf(wsum, 1e-4)
		if bike.is_mtb():
			# Flat MTB bar: palm down over the rubber grip, thumb hooked underneath.
			# Male rest hand is supinated ~40° relative to female, so pronate it flat onto the grip.
			_p_hand_roll[k] = 0.25 if _fingers.is_empty() else (0.14 if person != "" else -0.62)
			_p_grip[k] = Vector3(0.84, 0.74, THUMB_UNDER.x)
			_p_oppose[k] = THUMB_UNDER.y
		else:
			if _fingers.is_empty():
				# No finger bones: the hand drapes over the grip with the palm turned in.
				_p_hand_roll[k] = 1.0 * w.x + 1.2 * w.y + 0.25 * w.z
			else:
				_p_hand_roll[k] = 0.45 * w.x + 0.6 * w.y + 0.1 * w.z
			# Fingers round the bar; on the hoods the index rests on the brake lever.
			# The thumb runs along the inside of the hood, but hooks under the bar on the drops and tops.
			_p_grip[k] = Vector3(0.86, 0.68, 0.55) * w.x + Vector3(0.88, 0.88, THUMB_UNDER.x) * w.y + Vector3(0.86, 0.86, THUMB_UNDER.x) * w.z
			_p_oppose[k] = -0.165 * w.x + THUMB_UNDER.y * (w.y + w.z)


func _set_pose_inputs(dt: float) -> void:
	var e := _effort
	var drive := clampf(_drive / 1.15, 0.0, 1.0)
	# Breathing: 12 to 48 breaths a minute, deeper and with the shoulders when hard.
	_breath_ph = fposmod(_breath_ph + lerpf(12.0, 48.0, drive) / 60.0 * TAU * dt, TAU)
	_p_breath = sin(_breath_ph) * (0.3 + 0.7 * drive)
	_p_shrug = maxf(sin(_breath_ph), 0.0) * 0.07 * drive * drive
	var st := smoothstep(0.0, 1.0, _stand)
	var hard := smoothstep(0.9, 1.4, e)
	var crank := crank_angle
	var pk := 1.0 - _coast
	_set_grips(_grip_w)
	# Grip: looser when freewheeling, tighter when straining or out of the saddle.
	var squeeze := lerpf(1.0, 0.82, _coast) + 0.1 * _strain + 0.05 * st
	_grip_squeeze = lerpf(_grip_squeeze, squeeze, 1.0 - exp(-dt * 3.0))
	for k in 2:
		_p_grip[k] *= Vector3(_grip_squeeze, _grip_squeeze, 1.0)
	var mtb := bike.is_mtb()
	var corner_n := clampf(_roll / 0.52, -1.0, 1.0)
	var corner_k := smoothstep(0.10, 0.52, absf(_roll))
	var act_k := (1.0 - _phone_blend) * (1.0 if _event == "" else 0.0)
	var lean: float = _leans.hoods * _grip_w.x + _leans.drops * _grip_w.y + _leans.tops * _grip_w.z
	lean = lerpf(lean, _leans.tuck, _tuck)
	lean = lerpf(lean, _leans.stand, st)
	# Crouch lower over the bars in fast corners (stronger on the more upright MTB).
	var corner_crouch := (0.14 if mtb else 0.06) * corner_k * (1.0 - _tuck) * (1.0 - st) * act_k
	_p_lean = lean + 0.05 * _strain * (1.0 - st) + corner_crouch
	# Now and then the weight shifts on the saddle: a slow, uneven swing from one side to the other.
	_shift = sin(_t * 0.41) * sin(_t * 0.113 + 1.7) * pk * (1.0 - st)
	var corner_hip := Vector3(
		corner_n * (0.028 if mtb else 0.022) * (1.0 - st * 0.5),
		(-0.018 if mtb else -0.006) * corner_k * (1.0 - st),
		(0.010 if mtb else 0.0) * corner_k * (1.0 - st)
	) * act_k
	var hip := _hip + Vector3((1.0 - st) * hard * 0.012 * sin(crank) * pk + 0.006 * _shift, 0, _fore) + corner_hip
	var sprint := smoothstep(1.1, 1.7, e)
	var hip_st := _hip_stand + Vector3((0.004 + 0.004 * sprint) * sin(crank) * pk + corner_hip.x, -0.02 * cos(2.0 * crank) * pk, 0.0)
	_p_hip = _limit_hip(hip.lerp(hip_st, st))
	_p_pelvis_roll = ((1.0 - st) * hard * 0.05 + st * (0.03 + 0.02 * sprint)) * sin(crank) * pk + 0.02 * _shift + corner_n * (0.07 if mtb else 0.06) * act_k
	# Seated and straining the shoulders work; standing they go along with the bars,
	# or the arms would seem to wave from side to side. In corners the inside shoulder drops into the apex.
	_p_roll = (1.0 - st) * hard * 0.045 * sin(crank + 0.4) * pk + _rock * 1.1 + corner_n * (0.09 if mtb else 0.07) * (1.0 - st * 0.5) * act_k
	_p_twist = st * (0.015 + 0.01 * sprint) * sin(crank) * pk
	var bob := (0.012 + 0.035 * _strain + 0.03 * st) * sin(2.0 * crank) * pk
	_p_head_pitch = 0.3 + 0.5 * _strain * (1.0 - _tuck) - 0.22 * _tuck + bob + 0.03 * sin(_t * 0.37)
	# The eyes go into a bend before the bike leans, and the head stays closer to level with the horizon.
	_glance = lerpf(_glance, clampf(_curv * 55.0 + _roll * 0.35, -0.58, 0.58) * (1.0 - _tuck), 1.0 - exp(-dt * 5.0))
	_p_head_yaw = _look + 0.03 * sin(_t * 0.23) - _glance
	_p_head_roll = 0.02 * sin(_t * 0.31) + st * 0.02 * sin(crank) * pk - _roll * 0.52
	for k in 2:
		var side := -1.0 if k == 0 else 1.0
		var base_pole := Vector3(side * (0.9 + 0.08 * corner_k), -0.35 - 0.14 * corner_k, 0.35) if mtb else Vector3(side * 0.6, -0.5, 0.45)
		var tuck_pole := Vector3(side * 0.75, -0.55, 0.25) if mtb else Vector3(side * 0.2, -0.9, 0.2)
		_p_elbow_pole[k] = base_pole.lerp(tuck_pole, _tuck)
		_shift_tap[k] = maxf(_shift_tap[k] - dt, 0.0)
		if _shift_tap[k] > 0.0:
			_p_wrist[k] += Vector3(-side * 0.012, -0.008, -0.004) * sin(_shift_tap[k] / 0.3 * PI)
	if _phone_blend > 0.005:
		_phone_pose()
	elif _phone_node != null:
		_phone_node.visible = false
	match _event:
		"drink":
			_drink_pose()
		"situp":
			# Sit up on the tops, roll the shoulders, stretch the neck side to side.
			var k := _plateau(_event_t, 0.2, 4.8, 0.8)
			_p_lean -= 0.07 * k   # more would take the hands off the tops
			_p_shrug += 0.12 * _plateau(_event_t, 0.6, 2.0, 0.5)
			_p_head_roll += 0.28 * sin(maxf(_event_t - 1.8, 0.0) * TAU / 2.6) * _plateau(_event_t, 1.8, 4.4, 0.4)
		"stretch":
			# Out of the saddle, hips back and down, back arched.
			var k := _plateau(_event_t, 0.3, 3.8, 0.6)
			_p_hip = _limit_hip(_p_hip + Vector3(0, -0.06, 0.08) * k)
			_p_lean += 0.12 * k
			_p_head_pitch -= 0.15 * k
		"celebrate":
			_celebrate_pose(true)
		"fistpump":
			_celebrate_pose(false)


## Victory finish salute: both arms raised skyward on route completion, or a
## single-arm fist pump on an intermediate lap.
func _celebrate_pose(both_arms: bool) -> void:
	var t := _event_t
	var dur := 3.8 if both_arms else 2.4
	var k := _plateau(t, 0.0, dur, 0.55)
	if k <= 0.001:
		return
	var pump := sin(maxf(t - 0.35, 0.0) * 6.5) * 0.045 * _plateau(t, 0.35, dur - 0.45, 0.35)
	_p_lean = lerpf(_p_lean, 0.14 if both_arms else maxf(_p_lean - 0.18, 0.24), k)
	_p_shrug += (0.16 if both_arms else 0.10) * k
	_p_head_pitch -= (0.24 if both_arms else 0.14) * k
	for idx in range(0 if both_arms else 1, 2):
		var side := -1.0 if idx == 0 else 1.0
		_p_on_bar[idx] = 1.0 - k
		var target := _head_pos + Vector3(side * 0.40, 0.24 + pump, -0.08)
		_p_wrist[idx] = _p_wrist[idx].lerp(target, k)
		_p_hand_dir[idx] = _p_hand_dir[idx].slerp(Vector3(side * 0.35, 0.92, -0.14).normalized(), k)
		_p_hand_roll[idx] = lerpf(_p_hand_roll[idx], -0.45, k)
		_p_grip[idx] = _p_grip[idx].lerp(Vector3(1.0, 1.0, 0.85), k)
		_p_oppose[idx] = lerpf(_p_oppose[idx], -0.35, k)
		_p_elbow_pole[idx] = _p_elbow_pole[idx].lerp(Vector3(side * 0.88, -0.42, 0.22), k)


## Drinking: reach down to the bottle, bring it up, tip it, put it back.
func _drink_pose() -> void:
	var t := _event_t
	var home := bike.transform * bike.bottle_home
	var head_up := (_head_fwd.cross(Vector3.RIGHT) * -1.0).normalized()
	var mouth := _head_pos + _head_fwd * 0.122 + head_up * 0.055
	var axis := Vector3(0, -0.5, 1.0).normalized()   # cap towards the mouth, bottom up
	var tip := 0.35 * _plateau(t, 2.4, 4.4, 0.6)
	var tipped := Basis(Vector3.RIGHT, tip) * axis
	var drink := Transform3D(BikeModel._basis_y(tipped), mouth - tipped * 0.11)
	var xf := home
	if t >= 1.2 and t < 2.3:
		xf = home.interpolate_with(drink, _ease((t - 1.2) / 1.1))
	elif t >= 2.3 and t < 4.4:
		xf = drink
	elif t >= 4.4 and t < 5.6:
		xf = drink.interpolate_with(home, _ease((t - 4.4) / 1.2))
	bike.bottle.transform = bike.transform.affine_inverse() * xf
	var grab := _plateau(t, 0.0, 7.0, 1.3)
	_p_on_bar[1] = 1.0 - grab
	var hold := xf.origin + Vector3(0.055, -0.01, 0.045)
	_p_wrist[1] = _p_wrist[1].lerp(hold, grab)
	_p_hand_dir[1] = _p_hand_dir[1].slerp((xf.origin - hold + Vector3(0, 0, -0.03)).normalized(), grab)
	# Open the hand on the way to the bottle, then wrap it (wider than the bar).
	var open := clampf(_plateau(t, 0.2, 1.2, 0.4) + _plateau(t, 5.5, 6.6, 0.4), 0.0, 1.0)
	var around := Vector3(0.62, 0.62, 1.2).lerp(Vector3(0.12, 0.12, 0.2), open)
	_p_grip[1] = _p_grip[1].lerp(around, grab)
	_p_oppose[1] = lerpf(_p_oppose[1], -0.5 * (1.0 - open), grab)
	var reach := _plateau(t, 0.0, 1.9, 0.7) + _plateau(t, 4.2, 6.2, 0.7)
	_p_lean += 0.24 * reach
	_p_roll += 0.22 * reach
	_p_head_pitch += 0.25 * reach - 0.6 * _plateau(t, 1.9, 4.7, 0.6)
	_p_elbow_pole[1] = _p_elbow_pole[1].lerp(Vector3(0.7, -0.6, 0.2), grab)


## Pulling out the smartphone from the jersey pocket and glancing at it
## while keeping the left hand steady on the handlebar.
func _phone_pose() -> void:
	var b := _ease(_phone_blend)
	var pocket := Transform3D(Basis(Vector3.UP, 0.4), _p_hip + Vector3(0.14, 0.14, 0.12))
	var view_pos := _head_pos + Vector3(0.12, -0.25, -0.34)
	# Screen (+Z of phone) faces back & slightly up toward the rider's eyes.
	var view_basis := Basis(Vector3.UP, -0.28) * Basis(Vector3.RIGHT, -0.68)
	var view_xf := Transform3D(view_basis, view_pos)
	var xf := pocket.interpolate_with(view_xf, b)
	if _phone_node != null:
		_phone_node.visible = _phone_blend > 0.06
		_phone_node.transform = xf
	_p_on_bar[1] = 1.0 - b
	var hold := xf.origin + xf.basis * Vector3(0.032, -0.055, -0.015)
	_p_wrist[1] = _p_wrist[1].lerp(hold, b)
	_p_hand_dir[1] = _p_hand_dir[1].slerp((xf.origin - hold + xf.basis.y * 0.04).normalized(), b)
	_p_grip[1] = _p_grip[1].lerp(Vector3(0.42, 0.36, 0.52), b)
	_p_oppose[1] = lerpf(_p_oppose[1], -0.32, b)
	_p_lean -= 0.10 * b
	_p_head_pitch += 0.34 * b
	_p_head_yaw -= 0.18 * b
	_p_elbow_pole[1] = _p_elbow_pole[1].lerp(Vector3(0.55, -0.75, 0.25), b)


func _build_phone_prop() -> Node3D:
	var root := Node3D.new()
	root.name = "Smartphone"
	root.visible = false
	var chassis_m := ShaderMaterial.new()
	chassis_m.shader = ACTOR_SHADER
	chassis_m.set_shader_parameter("albedo", Color(0.08, 0.085, 0.095))
	chassis_m.set_shader_parameter("roughness", 0.24)
	chassis_m.set_shader_parameter("metallic", 0.72)
	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.078, 0.158, 0.010)
	body.mesh = bm
	body.material_override = chassis_m
	root.add_child(body)
	# Rear camera island (visible from chase camera behind the rider!).
	var cam := MeshInstance3D.new()
	var cm := BoxMesh.new()
	cm.size = Vector3(0.028, 0.036, 0.004)
	cam.mesh = cm
	cam.material_override = chassis_m
	cam.position = Vector3(-0.018, 0.052, -0.006)
	root.add_child(cam)
	# Glowing music-player screen (+Z face).
	var scr_m := StandardMaterial3D.new()
	scr_m.albedo_color = Color(0.08, 0.08, 0.10)
	scr_m.roughness = 0.08
	scr_m.emission_enabled = true
	scr_m.emission = Color(0.32, 0.28, 0.22)
	scr_m.emission_energy_multiplier = 1.4
	var scr := MeshInstance3D.new()
	var sm := BoxMesh.new()
	sm.size = Vector3(0.070, 0.146, 0.002)
	scr.mesh = sm
	scr.material_override = scr_m
	scr.position = Vector3(0.0, 0.0, 0.0055)
	scr.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(scr)
	# Accent album tile on screen for crisp close-up detail.
	var tile_m := StandardMaterial3D.new()
	tile_m.albedo_color = Color(0.95, 0.72, 0.28)
	tile_m.emission_enabled = true
	tile_m.emission = Color(0.95, 0.74, 0.32)
	tile_m.emission_energy_multiplier = 1.9
	var tile := MeshInstance3D.new()
	var tm := BoxMesh.new()
	tm.size = Vector3(0.050, 0.050, 0.001)
	tile.mesh = tm
	tile.material_override = tile_m
	tile.position = Vector3(0.0, 0.022, 0.0068)
	tile.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(tile)
	return root


static func _ease(x: float) -> float:
	x = clampf(x, 0.0, 1.0)
	return x * x * (3.0 - 2.0 * x)


## 0 outside [a, b], 1 inside, with smooth ramps of the given length.
static func _plateau(t: float, a: float, b: float, ramp: float) -> float:
	return smoothstep(a, a + ramp, t) * (1.0 - smoothstep(b - ramp, b, t))


## Lowers the hips where needed so both feet can reach their pedals.
func _limit_hip(hip: Vector3) -> Vector3:
	var reach := _leg_len * 0.985
	for side: float in [-1.0, 1.0]:
		var a := _ankle_target(side, crank_angle)
		var hj := hip + Vector3(_hip_half * side, 0, 0)
		var dxz := Vector2(hj.x - a.x, hj.z - a.z).length()
		hip.y = minf(hip.y, a.y + sqrt(maxf(reach * reach - dxz * dxz, 0.0)))
	return hip


# --- Skinned rider ---------------------------------------------------------------

func _load_rider() -> Node3D:
	_rider_mats.clear()
	if not ResourceLoader.exists(RIDER_MODEL):
		return null
	var inst: Node3D
	if person == "":
		inst = (load(RIDER_MODEL) as PackedScene).instantiate()
	else:
		_figure = Figure.make(person)
		_figure.anim.free()      # posed here, not by clips
		inst = _figure
	var found := inst.find_children("*", "Skeleton3D", true, false)
	if found.is_empty():
		inst.free()
		return null
	_sk = found[0]
	if _figure == null:
		ActorMaterial.convert_tree(inst)
		for mi in inst.find_children("*", "MeshInstance3D", true, false):
			var m := mi as MeshInstance3D
			for si in m.get_surface_override_material_count():
				var sm := m.get_surface_override_material(si) as ShaderMaterial
				if sm != null and sm.shader == ActorMaterial.SHADER and not _rider_mats.has(sm):
					_rider_mats.append(sm)
	else:
		_rider_mats.append(_figure.material)
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).extra_cull_margin = 1.0   # posed far from the rest AABB
	inst.rotation.y = PI   # glTF characters face +Z, the avatar faces -Z
	var xf := Transform3D.IDENTITY
	var n: Node = _sk
	while n != null and n != inst:
		xf = (n as Node3D).transform * xf
		n = n.get_parent()
	_from_sk = Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO) * xf
	_to_sk = _from_sk.affine_inverse()
	var count := _sk.get_bone_count()
	_rest.resize(count)
	_par.resize(count)
	for i in count:
		_rest[i] = _sk.get_bone_global_rest(i)
		_par[i] = _sk.get_bone_parent(i)
		_b[_sk.get_bone_name(i).trim_prefix("mixamorig_").trim_prefix("mixamorig:")] = i
	for need in ["Hips", "Spine", "Spine1", "Spine2", "Neck", "Head", "LeftArm", "LeftForeArm", "LeftHand", "RightArm", "RightForeArm", "RightHand", "LeftUpLeg", "LeftLeg", "LeftFoot", "LeftToeBase", "RightUpLeg", "RightLeg", "RightFoot", "RightToeBase"]:
		if not _b.has(need):
			push_warning("Rider model lacks bone %s; using the primitive rider" % need)
			_sk = null
			_rider_mats.clear()
			inst.free()
			return null
	var chain := {Spine = "Spine1", Spine1 = "Spine2", Spine2 = "Neck", Neck = "Head", Head = "HeadTop_End",
			LeftArm = "LeftForeArm", LeftForeArm = "LeftHand", LeftHand = "LeftHandMiddle4",
			RightArm = "RightForeArm", RightForeArm = "RightHand", RightHand = "RightHandMiddle4",
			LeftUpLeg = "LeftLeg", LeftLeg = "LeftFoot", LeftFoot = "LeftToeBase", LeftToeBase = "LeftToe_End",
			RightUpLeg = "RightLeg", RightLeg = "RightFoot", RightFoot = "RightToeBase", RightToeBase = "RightToe_End"}
	for side_name in ["Left", "Right"]:
		if not _b.has(side_name + "HandMiddle4") and _b.has(side_name + "HandMiddle1"):
			chain[side_name + "Hand"] = side_name + "HandMiddle1"
	for k in chain:
		if _b.has(chain[k]):
			_aim_child[_b[k]] = _b[chain[k]]
	_find_fingers()
	_find_cloth(inst)
	var foot := _rest_pos("RightToeBase") - _rest_pos("RightFoot")
	_foot_rest = atan2(-foot.y, Vector2(foot.x, foot.z).length())
	_sole = _rest_pos("RightToeBase").y + PEDAL_H
	return inst


## Finger curl axes from the rest pose: the A-pose hands hang with the palms
## towards the thighs, so the palm normal points at the body's centre line and
## each digit curls about (its direction x palm normal).
func _find_fingers() -> void:
	_fingers.clear()
	for k in 2:
		var side_name := "Left" if k == 0 else "Right"
		var ok := true
		for b in ["Hand", "HandIndex1", "HandMiddle1", "HandMiddle2", "HandPinky1"]:
			ok = ok and _b.has(side_name + b)
		if not ok:
			continue
		var wrist := _rest_pos(side_name + "Hand")
		var across := (_rest_pos(side_name + "HandPinky1") - _rest_pos(side_name + "HandIndex1")).normalized()
		var along := (_rest_pos(side_name + "HandMiddle2") - _rest_pos(side_name + "HandMiddle1")).normalized()
		var palm := along.cross(across).normalized()
		if palm.x * wrist.x > 0.0:
			palm = -palm
		for digit in ["Thumb", "Index", "Middle", "Ring", "Pinky"]:
			for j in [1, 2, 3]:
				var bn := "%sHand%s%d" % [side_name, digit, j]
				var nxt := "%sHand%s%d" % [side_name, digit, j + 1]
				if not _b.has(bn):
					continue
				var d := along
				if _b.has(nxt):
					d = (_rest_pos(nxt) - _rest_pos(bn)).normalized()
				var axis := d.cross(palm)
				if axis.length() < 1e-3:
					axis = across
				# The thumb also swings across the palm (opposition) about the palm normal.
				var oppose := palm if palm.cross(d).dot(across) > 0.0 else -palm
				_fingers[_b[bn]] = [_to_sk.basis * axis.normalized(), k, digit, j, _to_sk.basis * oppose]


## World position of a hand (0 left, 1 right), for debug cameras.
func hand_position(k: int) -> Vector3:
	if _sk == null:
		return global_position
	return _sk.global_transform * _sk.get_bone_global_pose(_b["LeftHand" if k == 0 else "RightHand"]).origin


## Eye point (between the eyes) for the first-person camera.
func head_position() -> Vector3:
	if _sk == null:
		return global_position + Vector3.UP * 1.6
	var head := _sk.global_transform * _sk.get_bone_global_pose(_b["Head"])
	var key := "headfront" if _b.has("headfront") else "HeadTop_End"
	if _b.has(key):
		var top := _sk.global_transform * _sk.get_bone_global_pose(_b[key])
		return head.origin.lerp(top.origin, 0.45)
	return head.origin + Vector3.UP * 0.08


## Moves the wrist targets until each closed hand is centred on its bar point.
func _centre_fists(g: Array[Transform3D]) -> void:
	if _fingers.is_empty():
		return
	for k in 2:
		if _p_on_bar[k] < 0.95:
			continue
		var side_name := "Left" if k == 0 else "Right"
		var c := Vector3.ZERO
		for bn in ["Middle1", "Middle2", "Middle3", "Middle4", "Index2", "Index3", "Ring2", "Ring3"]:
			c += _from_sk * g[_b[side_name + "Hand" + bn]].origin
		c /= 8.0
		_grip_fix[k] = (_grip_fix[k] + (_p_bar[k] - c) * 0.25).limit_length(0.1)


func _rest_pos(bone: String) -> Vector3:
	return _from_sk * _rest[_b[bone]].origin


func _len(a: String, b: String) -> float:
	return _rest[_b[a]].origin.distance_to(_rest[_b[b]].origin)


## Saddle height from the rider's leg length (95% extension at the bottom).
func _fit_bike_to_rider() -> void:
	_leg_len = _len("RightUpLeg", "RightLeg") + _len("RightLeg", "RightFoot")
	_hip_half = _rest[_b["LeftUpLeg"]].origin.distance_to(_rest[_b["RightUpLeg"]].origin) * 0.5
	var coasting := _coast
	_coast = 0.0                          # the saddle is set for pedalling, whatever they do now
	var ankle := _ankle_target(1.0, PI)   # right foot at the bottom of the stroke
	_coast = coasting
	var hip_z := bike.bb.z + 0.21
	var dz := hip_z - ankle.z
	var dy := sqrt(maxf(pow(_leg_len * 0.95, 2.0) - dz * dz, 0.01))
	_hip = Vector3(0, ankle.y + dy, hip_z)
	_saddle_y = _hip.y - 0.1


## Pitch of the shoe (toes down, radians): nearly level in the push, the heel
## comes up on the way back and over the top, so the ankle never folds. Flatter
## when freewheeling.
func _foot_pitch(side: float, phase: float) -> float:
	var top := phase + (0.0 if side > 0.0 else PI)   # this pedal's angle past the top of the stroke
	return (0.36 + 0.26 * cos(top - deg_to_rad(290.0))) * (1.0 - 0.45 * _coast)


## Direction from the ankle to the ball of the foot.
func _foot_dir(side: float, phase: float) -> Vector3:
	var p := _foot_pitch(side, phase) + _foot_rest
	return Vector3(0, -sin(p), -cos(p))


func _ankle_target(side: float, phase: float) -> Vector3:
	var foot := 0.13
	if _b.has("RightFoot"):
		foot = _len("RightFoot", "RightToeBase")
	# Ball of the foot over the pedal spindle; ankle back along the foot.
	var up := Basis(Vector3.RIGHT, -_foot_pitch(side, phase)) * Vector3(0, _sole, 0)
	return bike.transform * bike.pedal_pos(side, phase) + up - _foot_dir(side, phase) * foot


## Torso lean that leaves the arms at `reach` of their length for a grip mix.
func _solve_lean_for(hip: Vector3, grips: Vector3, reach: float, stand: float) -> float:
	var arm := _len("RightArm", "RightForeArm") + _len("RightForeArm", "RightHand")
	var keep_stand := _stand
	_stand = stand
	_set_grips(grips)
	_p_hip = _limit_hip(hip)
	var best := 0.8
	var err := INF
	for i in 31:
		_p_lean = 0.2 + i * 0.04
		var g := _pose(crank_angle, true)
		var s := _from_sk * g[_b["RightArm"]].origin
		var e := absf(s.distance_to(_p_wrist[1]) - arm * reach)
		if e < err:
			err = e
			best = _p_lean
	_stand = keep_stand
	return best


## Two-bone IK: joint position between root `a` and end `c` bending towards `pole`.
static func _ik_joint(a: Vector3, c: Vector3, l1: float, l2: float, pole: Vector3) -> Vector3:
	var to := c - a
	var d := clampf(to.length(), absf(l1 - l2) + 0.01, l1 + l2 - 0.001)
	var dir := to.normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var perp := (pole - dir * pole.dot(dir)).normalized()
	return a + dir * cos_a * l1 + perp * sqrt(1.0 - cos_a * cos_a) * l1


## Computes global bone poses (skeleton space) and applies them unless `dry`.
func _pose(phase: float, dry := false) -> Array[Transform3D]:
	var n := _rest.size()
	var g: Array[Transform3D] = []
	g.resize(n)
	var lean := _p_lean
	var tilt := func(angle: float, roll: float) -> Vector3:
		return Basis(Vector3.FORWARD, roll) * Vector3(0, cos(angle), -sin(angle))
	var targets := {}   # bone -> desired joint position of its aim child (body space)
	var dirs := {}      # bone -> desired direction (body space)
	var twists := {}    # bone -> twist about its aimed direction (+ = turn left)
	# The pelvis tips about two thirds of the way, the spine rounds the rest. (A
	# pinched belly comes from the skin weights: tools/fit_riders.py.)
	dirs[_b["Spine"]] = tilt.call(lean * 0.84, _p_roll * 0.3)
	dirs[_b["Spine1"]] = tilt.call(lean * 0.98 - 0.015 * _p_breath, _p_roll * 0.65)
	dirs[_b["Spine2"]] = tilt.call(lean * 1.04 - 0.04 * _p_breath, _p_roll)
	dirs[_b["Neck"]] = tilt.call(lean * 0.45 + 0.3 * (_p_head_pitch - 0.3), lerpf(_p_roll, _p_head_roll, 0.5))
	dirs[_b["Head"]] = tilt.call(_p_head_pitch, _p_head_roll)
	twists[_b["Spine2"]] = _p_twist
	twists[_b["Neck"]] = _p_head_yaw * 0.4
	twists[_b["Head"]] = _p_head_yaw * 0.6
	for i in n:
		var p := _par[i]
		var basis: Basis
		var origin: Vector3
		var delta := Basis.IDENTITY
		if p < 0:
			# Pelvis: tilt forward, hip joints centred on the hip target.
			var pitch := Basis(Vector3.FORWARD, _p_pelvis_roll) * Basis(Vector3.RIGHT, -lean * 0.62)
			delta = _to_sk.basis * pitch * _from_sk.basis
			var mid := (_rest[_b["LeftUpLeg"]].origin + _rest[_b["RightUpLeg"]].origin) * 0.5
			basis = delta * _rest[i].basis
			origin = (_to_sk * _p_hip) - delta * (mid - _rest[i].origin)
		else:
			delta = g[p].basis * _rest[p].basis.inverse()
			basis = delta * _rest[i].basis
			origin = g[p] * (_rest[p].affine_inverse() * _rest[i].origin)
		var bname := _sk.get_bone_name(i).trim_prefix("mixamorig_").trim_prefix("mixamorig:")
		if bname == "Head":
			# Craning forward shows more neck than standing upright: the head sits lower.
			origin -= (origin - g[p].origin).normalized() * NECK_IN
		var side := 1.0 if (_from_sk * origin).x > 0.0 else -1.0
		if bname.ends_with("Shoulder") and _p_shrug != 0.0:
			basis = (_to_sk.basis * Basis(Vector3.FORWARD, -side * _p_shrug) * _from_sk.basis) * basis
		# IK roots compute the chain targets from their actual (posed) position.
		if bname.ends_with("UpLeg"):
			var hip_a := _from_sk * origin
			var ankle := _ankle_target(side, phase)
			var thigh_len := _len(bname, bname.replace("UpLeg", "Leg"))
			var shin_len := _len(bname.replace("UpLeg", "Leg"), bname.replace("UpLeg", "Foot"))
			var inside_k := smoothstep(0.16, 0.58, side * _roll)
			var knee := _ik_joint(hip_a, ankle, thigh_len, shin_len, Vector3(side * (0.12 + 0.26 * inside_k), 0.15, -1.0))
			if not dry:
				var reach := clampf(hip_a.distance_to(ankle), absf(thigh_len - shin_len) + 0.01, thigh_len + shin_len - 0.001)
				var knee_angle := acos(clampf((thigh_len * thigh_len + shin_len * shin_len - reach * reach) / (2.0 * thigh_len * shin_len), -1.0, 1.0))
				var thigh_dir := (knee - hip_a).normalized()
				if bname.begins_with("Left"):
					_knee_bend_l = PI - knee_angle
					_hip_flex_l = clampf(-thigh_dir.z, 0.0, 1.0)
				else:
					_knee_bend_r = PI - knee_angle
					_hip_flex_r = clampf(-thigh_dir.z, 0.0, 1.0)
			targets[i] = knee
			targets[_b[bname.replace("UpLeg", "Leg")]] = ankle
			dirs[_b[bname.replace("UpLeg", "Foot")]] = _foot_dir(side, phase)
		elif bname.ends_with("Arm") and not bname.ends_with("ForeArm"):
			var k := 1 if side > 0.0 else 0
			var sh := _from_sk * origin
			var wrist := _p_wrist[k]
			var elbow := _ik_joint(sh, wrist, _len(bname, bname.replace("Arm", "ForeArm")), _len(bname.replace("Arm", "ForeArm"), bname.replace("Arm", "Hand")), _p_elbow_pole[k])
			targets[i] = elbow
			targets[_b[bname.replace("Arm", "ForeArm")]] = wrist
			dirs[_b[bname.replace("Arm", "Hand")]] = _p_hand_dir[k]
			twists[_b[bname.replace("Arm", "Hand")]] = side * _p_hand_roll[k]
		if _aim_child.has(i) and (targets.has(i) or dirs.has(i)):
			var c: int = _aim_child[i]
			var cur := delta * (_rest[c].origin - _rest[i].origin)
			var want: Vector3
			if targets.has(i):
				want = _to_sk * (targets[i] as Vector3) - origin
			else:
				want = _to_sk.basis * (dirs[i] as Vector3)
			if cur.length() > 1e-5 and want.length() > 1e-5:
				basis = Basis(Quaternion(cur.normalized(), want.normalized())) * basis
				if twists.has(i):
					basis = Basis(want.normalized(), twists[i]) * basis
		if _fingers.has(i):
			var fi: Array = _fingers[i]
			basis = Basis((delta * (fi[0] as Vector3)).normalized(), _finger_curl(fi)) * basis
			if fi[2] == "Thumb" and fi[3] == 1:
				basis = Basis((delta * (fi[4] as Vector3)).normalized(), _p_oppose[fi[1]]) * basis
		g[i] = Transform3D(basis.orthonormalized(), origin)
	if not dry:
		_centre_fists(g)
		var h: int = _b["Head"]
		_head_pos = _from_sk * g[h].origin
		var head_delta := _from_sk.basis * (g[h].basis * _rest[h].basis.inverse()) * _to_sk.basis
		_head_fwd = (head_delta * Vector3.FORWARD).normalized()
		for i in n:
			var local := g[i] if _par[i] < 0 else g[_par[i]].affine_inverse() * g[i]
			_sk.set_bone_pose_position(i, local.origin)
			_sk.set_bone_pose_rotation(i, local.basis.get_rotation_quaternion())
	return g


## Joint angle (radians) for one finger bone from its hand's grip state.
func _finger_curl(info: Array) -> float:
	var grip: Vector3 = _p_grip[info[1]]
	var digit: String = info[2]
	var j: int = info[3]
	if digit == "Thumb":
		return ([THUMB_FLEX.x, THUMB_FLEX.y, THUMB_FLEX.z][j - 1] as float) * grip.z * (0.78 if person != "" else 1.0) + 0.05
	var wrap: float = grip.y if digit == "Index" else grip.x
	var extra: float = {"Index": 0.0, "Middle": 0.0, "Ring": 0.04, "Pinky": 0.05}[digit]
	# A relaxed hand keeps a slight curl; a full wrap is about 85/100/50 degrees.
	# Her slender hand closes less: the finger tips would come out at the back of the glove.
	return 0.12 + (([1.35, 1.6, 0.85][j - 1] as float) + extra) * wrap * (0.80 if person != "" else 1.0)


# --- Primitive fallback rider ----------------------------------------------------

func _build_primitive_rider() -> void:
	var dark := _mat(Color(0.05, 0.05, 0.06), 0.6)
	_prim_jersey = _mat(jersey, 0.7)
	_prim_shorts = _mat(shorts, 0.6)
	_prim_skin = _mat(_skin, 0.6)
	var jersey_mat := _prim_jersey
	var shorts_mat := _prim_shorts
	var skin := _prim_skin
	var shoulder := Vector3(0, 1.38, -0.18)
	_tube(_hip, shoulder, 0.17, jersey_mat)
	var head := SphereMesh.new()
	head.radius = 0.11
	head.height = 0.23
	_add_mesh(head, skin, Basis(), shoulder + Vector3(0, 0.17, -0.13))
	for side in [-1.0, 1.0]:
		var sh := shoulder + Vector3(0.18 * side, 0, 0)
		var hand := Vector3(0.2 * side, 0.92, -0.42)
		var elbow := sh.lerp(hand, 0.5) + Vector3(0.04 * side, -0.06, 0.04)
		_tube(sh, elbow, 0.045, jersey_mat)
		_tube(elbow, hand, 0.035, skin)
		var thigh := _tube(Vector3.ZERO, Vector3.UP, 0.075, shorts_mat)
		var shin := _tube(Vector3.ZERO, Vector3.UP, 0.05, skin)
		var sm := BoxMesh.new()
		sm.size = Vector3(0.09, 0.07, 0.25)
		var shoe := _add_mesh(sm, dark, Basis(), Vector3.ZERO)
		_legs[side] = [thigh, shin, shoe]


func _update_legs() -> void:
	for side in _legs:
		var pedal := bike.pedal_pos(side, crank_angle)
		var hip := _hip + Vector3(0.09 * side, 0, 0)
		var knee := _ik_joint(hip, pedal, THIGH, SHIN, Vector3(0, 0, -1))
		var parts: Array = _legs[side]
		_place(parts[0], hip, knee, 0.075)
		_place(parts[1], knee, pedal, 0.05)
		(parts[2] as Node3D).position = pedal + Vector3(0, 0.03, -0.03)


# --- Helpers ---------------------------------------------------------------------

func _mat(c: Color, rough: float, metal := 0.0) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = ACTOR_SHADER
	m.set_shader_parameter("albedo", c)
	m.set_shader_parameter("roughness", rough)
	m.set_shader_parameter("metallic", metal)
	return m


func _add_mesh(mesh: Mesh, mat: Material, basis: Basis, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.transform = Transform3D(basis, pos)
	_body.add_child(mi)
	return mi


func _tube(a: Vector3, b: Vector3, radius: float, mat: Material) -> MeshInstance3D:
	var c := CylinderMesh.new()
	c.top_radius = 1.0
	c.bottom_radius = 1.0
	c.height = 1.0
	c.radial_segments = 10
	c.rings = 1
	var mi := _add_mesh(c, mat, Basis(), Vector3.ZERO)
	_place(mi, a, b, radius)
	return mi


func _place(mi: Node3D, a: Vector3, b: Vector3, radius: float) -> void:
	var y := b - a
	var length := maxf(y.length(), 0.001)
	y /= length
	var x := y.cross(Vector3.FORWARD)
	if x.length() < 0.01:
		x = y.cross(Vector3.RIGHT)
	x = x.normalized()
	var z := x.cross(y).normalized()
	mi.transform = Transform3D(Basis(x * radius, y * length, z * radius), (a + b) * 0.5)
