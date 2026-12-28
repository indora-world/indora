# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name BoatAvatar
extends Node3D
## A boat on the water with its crew: the hull (assets/boats, from
## tools/blender_boats.py), seated figures posed by hand every frame, their
## paddles, life jacket collars and a bow light. The origin is on the waterline
## in the middle of the hull, the bow points to -z.

const KAYAK := "kayak"
const CANOE := "canoe"
const RAFT := "raft"
const FLOAT := "float"       # someone lazing in an inflatable duck
const SCULL := "scull"       # a racing single scull: the rower faces the stern and slides

## draft: how deep the keel lies (m). seats: where the hips are, above the keel.
const SPECS := {
	KAYAK: {draft = 0.08, seats = [Vector3(0.0, 0.13, 0.12)]},
	CANOE: {draft = 0.025, seats = [Vector3(0.0, 0.22, 1.0)]},
	RAFT: {draft = 0.13, seats = [Vector3(0.68, 0.53, -0.85), Vector3(-0.68, 0.53, -0.85),
		Vector3(0.68, 0.52, 0.5), Vector3(-0.68, 0.52, 0.5), Vector3(0.0, 0.66, 1.75)]},
	FLOAT: {draft = 0.0, seats = [Vector3(0.0, 0.12, 0.1)]},
	SCULL: {draft = 0.09, seats = [Vector3(0.0, 0.23, 0.0)]},
}
## Half length and half beam at the waterline, for the foam round the hull.
const WATERLINE := {KAYAK: Vector2(1.7, 0.2), CANOE: Vector2(2.1, 0.36), RAFT: Vector2(2.0, 0.85), SCULL: Vector2(3.1, 0.11)}
const WAKE_STRENGTH := {KAYAK: 0.6, CANOE: 0.7, RAFT: 1.0, SCULL: 0.5}
const PEOPLE := ["walker_man", "walker_woman", "rider_woman", "walker_senior"]
const JACKETS := [Color(0.85, 0.16, 0.1), Color(0.08, 0.32, 0.7), Color(0.1, 0.55, 0.32), Color(0.93, 0.72, 0.08),
	Color(0.48, 0.16, 0.55), Color(0.06, 0.55, 0.6)]
const COLLAR := Color(1.0, 0.42, 0.02)
const COLLAR_ALT := Color(1.0, 0.88, 0.05)     # on an orange or red jacket the collar is yellow

## The scull. Positions in metres, up from the keel and z to the stern.
const OARLOCK := Vector3(0.80, 0.335, 0.35)    # the middle of one gate (the other is mirrored)
const OAR_IN := 0.88                            # handle to oarlock along the shaft
const OAR_OUT := 2.02                           # oarlock to the tip of the blade
const ANKLE := Vector3(0.11, 0.20, 0.52)        # one foot on the stretcher
const DRIVE := 0.4                              # of a stroke goes on the drive
const RIDER_SCALE := 0.86                       # a rower next to the slim shell looks smaller than a walker
const COLLAR_SIZE := 1.3                        # the life collar over the rower's puffer vest
const LEFT_LIFT := 0.025                        # the left gate is higher: the handles pass over each other
const MAX_ANGLE := 1.15                         # radians the oar may swing from square, to either end
const HELMETS := [Color(0.96, 0.95, 0.92), Color(0.9, 0.15, 0.1), Color(0.1, 0.35, 0.8), Color(0.98, 0.78, 0.05)]

var kind := KAYAK
var phase := 0.0             # of the paddle stroke, radians
var speed := 0.0             # m/s over the ground, read off how the boat moves
var current := 0.0           # m/s the water itself runs, downstream (the way the bow points)
var wake: BoatWake           # foam, puddles and droplets
var _rock: Node3D            # rolls and heaves on the water, holding everything
var _crew: Array[Dictionary] = []
var _light: SpotLight3D
var _lamp: MeshInstance3D
var _t := 0.0
var _seed := 0.0
var _draft := 0.11
var _last_at := Vector2.ZERO
var _seen := false

static var _meshes := {}


## `people`: how many of the seats are taken (all by default). `player`: the
## first one is the rider, whose person and colour can be set, with a real light.
static func make(kind_id: String, rng: RandomNumberGenerator = null, player := false) -> BoatAvatar:
	var b := BoatAvatar.new()
	b._setup(kind_id, rng if rng else RandomNumberGenerator.new(), player)
	return b


func _setup(kind_id: String, rng: RandomNumberGenerator, player: bool) -> void:
	kind = kind_id
	var spec: Dictionary = SPECS[kind]
	_draft = spec.draft
	_seed = rng.randf() * TAU
	phase = rng.randf() * TAU
	_rock = Node3D.new()
	add_child(_rock)
	if kind != FLOAT:
		var hull := (load("res://assets/boats/%s.glb" % kind) as PackedScene).instantiate() as Node3D
		hull.position.y = -_draft
		ActorMaterial.convert_tree(hull)
		_rock.add_child(hull)
	if kind != FLOAT:
		wake = BoatWake.new()
		wake.setup(WATERLINE[kind], WAKE_STRENGTH[kind])
		add_child(wake)
	var crew_jacket: Color = JACKETS[rng.randi() % JACKETS.size()]
	for k in (spec.seats as Array).size():
		var seat: Vector3 = (spec.seats[k] as Vector3) - Vector3.UP * _draft
		var person: String = PEOPLE[rng.randi() % (PEOPLE.size() if kind == RAFT else 3)]
		var c := {seat = seat, side = signf(seat.x) if kind == RAFT else (1.0 if kind == CANOE else 0.0),
			guide = kind == RAFT and k == 4, offset = 0.0 if kind == RAFT else rng.randf() * 0.2,
			player = player and k == 0, wet = [false, false]}
		_rock.add_child(_seat_crew(c, person, crew_jacket if kind == RAFT else JACKETS[rng.randi() % JACKETS.size()], rng))
		_crew.append(c)
	_lamp = MeshInstance3D.new()
	_lamp.mesh = _ball(0.035)
	var glow := StandardMaterial3D.new()
	glow.albedo_color = Color(1.0, 0.95, 0.8)
	glow.emission_enabled = true
	glow.emission = Color(1.0, 0.9, 0.7)
	glow.emission_energy_multiplier = 5.0
	_lamp.material_override = glow
	var bow: float = {KAYAK: 1.45, CANOE: 2.0, RAFT: 2.05, FLOAT: 0.6, SCULL: 3.3}[kind]
	_lamp.position = Vector3(0.0, {KAYAK: 0.34, CANOE: 0.48, RAFT: 0.66, FLOAT: 0.5, SCULL: 0.27}[kind] - _draft, -bow)
	_lamp.visible = false
	_rock.add_child(_lamp)
	if player:
		_light = SpotLight3D.new()
		_light.light_color = Color(1.0, 0.93, 0.8)
		_light.light_energy = 7.0
		_light.spot_range = 42.0
		_light.spot_angle = 30.0
		_light.position = _lamp.position + Vector3(0, 0.06, -0.08)
		_light.rotation.x = -0.14
		_light.visible = false
		_rock.add_child(_light)
	animate(0.0, 0.0, 0.0, false)


## The figure of one seat with its paddle, collar and helmet; fills in `c`.
func _seat_crew(c: Dictionary, person: String, jacket: Color, rng: RandomNumberGenerator) -> Node3D:
	var holder := Node3D.new()
	var f := Figure.make(person, kind != SCULL)       # a rower looks at the stern
	f.anim.free()      # posed here, not by clips
	var grown := RIDER_SCALE if kind == SCULL else 1.0
	f.scale = Vector3.ONE * grown
	f.dye(jacket)
	for mi in f.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).extra_cull_margin = 1.0
	holder.add_child(f)
	var hips := f.rig.find_bone("mixamorig_Hips")
	var hip_at: Vector3 = (f.rig.get_parent() as Node3D).transform * f.rig.get_bone_global_rest(hips).origin
	f.position = (c.seat as Vector3) - Vector3(0.0, hip_at.y * grown, 0.0)
	c.figure = f
	c.collar = MeshInstance3D.new()
	(c.collar as MeshInstance3D).mesh = _collar_mesh()
	holder.add_child(c.collar)
	(c.collar as MeshInstance3D).material_override = _mat(_collar_colour(jacket), 0.45)
	if person.begins_with("walker") and kind != SCULL:
		var helmet := MeshInstance3D.new()
		helmet.mesh = _helmet_mesh(HELMETS[rng.randi() % HELMETS.size()])
		holder.add_child(helmet)
		c.helmet = helmet
	if kind == SCULL:
		c.oars = [_oar(jacket), _oar(jacket)]          # blades in the colours of the kit
		for oar: Node3D in c.oars:
			holder.add_child(oar)
		c.pad = MeshInstance3D.new()
		var pad := BoxMesh.new()
		pad.size = Vector3(0.30, 0.035, 0.27)
		(c.pad as MeshInstance3D).mesh = pad
		(c.pad as MeshInstance3D).material_override = _mat(Color(0.05, 0.05, 0.06), 0.6)
		holder.add_child(c.pad)
	elif kind != FLOAT:
		c.paddle = _paddle(kind == KAYAK, Color(0.08, 0.09, 0.1), JACKETS[rng.randi() % JACKETS.size()] if kind != RAFT else Color(0.95, 0.75, 0.05))
		holder.add_child(c.paddle)
	return holder


## The player's own figure and colour.
func set_rider(person: String, jacket: Color) -> void:
	if _crew.is_empty():
		return
	var c := _crew[0]
	c.erase("leg")
	c.erase("arm")
	var who := person if person != "" else "walker_man"
	var holder := (c.figure as Figure).get_parent()
	holder.get_parent().remove_child(holder)
	holder.queue_free()
	c.erase("helmet")
	_rock.add_child(_seat_crew(c, who, jacket, RandomNumberGenerator.new()))
	animate(0.0, 0.0, 0.0, false)


func head_position() -> Vector3:
	if _crew.is_empty():
		return global_position + Vector3.UP
	return (_crew[0].figure as Figure).bone_point("mixamorig_Head") + Vector3.UP * 0.1


## `rate`: paddle cycles a minute (0 = resting). `wild` 0..1: white water.
## `posed` false: only rock the boat (far from the camera).
func animate(dt: float, rate: float, wild: float, night: bool, posed := true) -> void:
	_t += dt
	phase = fposmod(phase + TAU * rate / 60.0 * dt, TAU)
	var t := _t + _seed
	var w := wild * (0.5 if kind == RAFT else 1.0)
	_rock.position.y = 0.012 * sin(t * 1.3) + 0.06 * w * sin(t * 6.1) * sin(t * 2.3)
	_rock.rotation = Vector3(0.012 * sin(t * 2.1) + 0.085 * w * sin(t * 4.1 + 1.0), 0.05 * w * sin(t * 2.7),
		0.018 * sin(t * 1.7) + 0.11 * w * sin(t * 5.3))
	if kind == SCULL and rate > 0.5:      # the bow dips and lifts and the hull surges with the stroke
		_rock.rotation.x += 0.014 * sin(phase + 0.6)
		_rock.position.z += 0.05 * sin(phase + 1.2)
	_lamp.visible = night
	if _light:
		_light.visible = night
	if dt > 0.0 and is_inside_tree():
		var at := Vector2(global_position.x, global_position.z)
		if _seen:
			var v := at.distance_to(_last_at) / dt
			if v < 14.0:        # a jump (back to the source) is no speed
				speed = lerpf(speed, v, 1.0 - exp(-dt * 4.0))
		_last_at = at
		_seen = true
	if wake:
		wake.visible = posed
	if not posed or not is_inside_tree():
		return
	if wake:
		wake.update(dt, speed, wild, night, current)
	for c in _crew:
		_pose(c, phase + float(c.offset), rate > 0.5)


func _pose(c: Dictionary, ph: float, paddling: bool) -> void:
	var f: Figure = c.figure
	var rig := f.rig
	rig.reset_bone_poses()
	if kind == SCULL:
		_pose_scull(c, ph, paddling)
		return
	var seat: Vector3 = c.seat
	var side: float = c.side
	var here := _rock.global_transform
	var yaw := 0.0
	var lean := 0.14
	var blades: Array[Vector3] = []              # where the blades are (boat space)
	var hands := [Vector3.ZERO, Vector3.ZERO]      # right, left
	if kind == FLOAT:
		lean = -0.5
		hands = [seat + Vector3(0.48, 0.14, -0.1), seat + Vector3(-0.48, 0.14, -0.1)]
	elif c.guide:
		var tip := seat + Vector3(0.45, -0.6, 1.05)
		var grip := seat + Vector3(-0.05, 0.42, -0.2)
		hands = [grip.lerp(tip, 0.42), grip]
		_place_paddle(c.paddle, tip, grip)
		yaw = -0.25
	elif kind == KAYAK:
		var ph2 := ph if paddling else 0.0
		var psi := 0.6 * cos(ph2) if paddling else 0.0
		var th := 0.6 * sin(ph2) if paddling else 0.0
		var mid := seat + Vector3(0.05 * sin(ph2), 0.40 if paddling else 0.30, -0.40)
		var d := Vector3(cos(psi) * cos(th), -sin(th), -sin(psi) * cos(th))
		hands = [mid + d * 0.33, mid - d * 0.33]
		blades = [mid + d * 0.88, mid - d * 0.88]
		var paddle: Node3D = c.paddle
		paddle.transform = Transform3D(_along(d, Vector3.FORWARD), mid)
		yaw = psi * 0.45
	else:
		var s := side
		var u := fposmod(ph / TAU, 1.0) if paddling else 0.72
		var z := lerpf(-0.8, 0.1, u / 0.55) if u < 0.55 else lerpf(0.1, -0.8, (u - 0.55) / 0.45)
		var lift := 0.0 if u < 0.55 else sin((u - 0.55) / 0.45 * PI)
		var tip := Vector3(seat.x + s * (0.55 if kind == RAFT else 0.62), -0.22 + 0.5 * lift, seat.z + z)
		var grip := Vector3(seat.x + s * 0.06, seat.y + 0.72 - 0.08 * lift, seat.z + z * 0.4 - 0.26)
		var dir := (grip - tip).normalized()
		grip = tip + dir * 1.35
		var low := tip + dir * 0.6
		hands = [low, grip] if s > 0.0 else [grip, low]
		blades = [tip + dir * 0.2]
		_place_paddle(c.paddle, tip, grip)
		yaw = s * (0.3 - 0.45 * clampf((z + 0.8) / 0.9, 0.0, 1.0))
		lean = 0.3 - 0.25 * clampf((z + 0.8) / 0.9, 0.0, 1.0)
	_blades(c, blades)
	f.twist("mixamorig_Spine", Vector3.RIGHT, lean * 0.6)
	f.twist("mixamorig_Spine1", Vector3.UP, yaw * 0.6)
	f.twist("mixamorig_Spine2", Vector3.UP, yaw * 0.4)
	f.twist("mixamorig_Spine2", Vector3.RIGHT, lean * 0.4)
	f.twist("mixamorig_Neck", Vector3.UP, -yaw * 0.8)
	f.twist("mixamorig_Neck", Vector3.RIGHT, -lean * 0.6)
	for i in 2:
		var s := 1.0 if i == 0 else -1.0
		var half := "Right" if i == 0 else "Left"
		var knee := Vector3(s * 0.15, 0.1, -0.40)
		var foot := Vector3(s * 0.10, -0.03, -0.82)
		if kind == CANOE:
			knee = Vector3(s * 0.17, -0.03, -0.42)
			foot = knee + Vector3(0.0, -0.22, -0.2)
		elif kind == RAFT:
			knee = Vector3(s * 0.14 - side * 0.2, 0.02, -0.34)
			foot = knee + Vector3(-side * 0.06, -0.36, -0.1)
		elif kind == FLOAT:
			knee = Vector3(s * 0.15, 0.16, -0.36)
			foot = knee + Vector3(0.0, -0.2, -0.34)
		f.aim("mixamorig_%sUpLeg" % half, "mixamorig_%sLeg" % half, here * (seat + knee))
		f.aim("mixamorig_%sLeg" % half, "mixamorig_%sFoot" % half, here * (seat + foot))
		_reach(f, half, here * (hands[i] as Vector3), here.basis * Vector3(s * 0.7, -0.7, 0.25))
	# Collar and helmet follow the neck and head.
	var turned := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -lean)
	var neck := here.affine_inverse() * f.bone_point("mixamorig_Neck")
	(c.collar as MeshInstance3D).transform = Transform3D(turned, neck + turned * Vector3(0.0, -0.02, 0.0))
	if c.has("helmet"):
		var head := here.affine_inverse() * f.bone_point("mixamorig_Head")
		var up := Basis(Vector3.UP, yaw * 0.2)
		(c.helmet as MeshInstance3D).transform = Transform3D(up, head + Vector3(0.0, 0.14, -0.015))


## The blades that are in the water: puddles and droplets for the player's boat.
func _blades(c: Dictionary, blades: Array[Vector3]) -> void:
	if wake == null or not c.player:
		return
	var here := _rock.global_transform
	for i in blades.size():
		var wet := blades[i].y < 0.02
		var was: bool = c.wet[i]
		c.wet[i] = wet
		if wet:
			wake.pull(i, here * blades[i], not was)
		elif was:
			wake.lift(here * blades[i])


## Two-bone arm: the elbow goes towards `pole`, the hand to `target` (world).
func _reach(f: Figure, half: String, target: Vector3, pole: Vector3) -> void:
	_limb(f, "mixamorig_%sArm" % half, "mixamorig_%sForeArm" % half, "mixamorig_%sHand" % half, target, pole)


## Two bones, `root` -> `mid` -> `tip`: the joint goes towards `pole`, the end to
## `target` (world).
func _limb(f: Figure, root: String, mid: String, tip: String, target: Vector3, pole: Vector3) -> void:
	var shoulder := f.bone_point(root)
	var a := shoulder.distance_to(f.bone_point(mid))
	var b := f.bone_point(mid).distance_to(f.bone_point(tip))
	var to := target - shoulder
	var d := clampf(to.length(), absf(a - b) + 0.001, a + b - 0.001)
	var u := to.normalized()
	var x := (a * a - b * b + d * d) / (2.0 * d)
	var side := (pole - u * pole.dot(u)).normalized()
	var elbow := shoulder + u * x + side * sqrt(maxf(a * a - x * x, 0.0))
	f.aim(root, mid, elbow)
	f.aim(mid, tip, shoulder + u * d)


## Where the rower is in a stroke u 0..1 (the catch at 0): how far the seat has
## slid (0 = towards the stretcher), the lean, how far the arms are stretched
## (1 = straight), the blade's height over the water and how far it is turned
## flat. The oar goes where the hands are.
static func _stroke(u: float, paddling: bool) -> Dictionary:
	if not paddling:
		return {slide = 0.45, lean = 0.12, arms = 0.8, tip = -0.012, feather = 1.0}
	if u < DRIVE:
		var x := u / DRIVE
		return {slide = smoothstep(0.0, 0.8, x), lean = lerpf(0.6, -0.35, smoothstep(0.25, 1.0, x)),
			arms = lerpf(0.97, 0.62, smoothstep(0.5, 1.0, x)), tip = -0.05, feather = 0.0}
	var v := (u - DRIVE) / (1.0 - DRIVE)
	return {slide = 1.0 - smoothstep(0.35, 1.0, v), lean = lerpf(-0.35, 0.6, smoothstep(0.0, 0.6, v)),
		arms = lerpf(0.62, 0.97, smoothstep(0.0, 0.45, v)),
		tip = -0.05 + 0.17 * smoothstep(0.0, 0.2, v) * (1.0 - smoothstep(0.8, 1.0, v)),
		feather = smoothstep(0.0, 0.14, v) * (1.0 - smoothstep(0.78, 0.96, v))}


## The direction along the oar from the handle to the blade, for an oar turned by
## `angle` about the oarlock (0 = square to the boat, + = blade to the stern) with
## the blade tip `wet` metres above the water.
static func _oar_dir(pivot: Vector3, side: float, angle: float, wet: float) -> Vector3:
	var sin_b := clampf((pivot.y - wet) / OAR_OUT, -0.4, 0.4)
	var cos_b := sqrt(1.0 - sin_b * sin_b)
	return Vector3(side * cos(angle) * cos_b, -sin_b, sin(angle) * cos_b)


## The angle at which the grip lies `reach` metres from `shoulder` (all boat space):
## the hands are where the body puts them, the oar follows. The grip is nearer to
## the shoulder the further the blade is swung to the stern.
static func _oar_angle(pivot: Vector3, side: float, wet: float, shoulder: Vector3, reach: float) -> float:
	var lo := -MAX_ANGLE
	var hi := MAX_ANGLE
	for i in 14:
		var mid := (lo + hi) * 0.5
		var grip := pivot - _oar_dir(pivot, side, mid, wet) * (OAR_IN - 0.13)
		if grip.distance_to(shoulder) > reach:
			lo = mid
		else:
			hi = mid
	return (lo + hi) * 0.5


## The rower: sits facing the stern, the legs push the seat along the slide, the
## back swings, the arms draw the handles in while the blades sweep to the stern.
func _pose_scull(c: Dictionary, ph: float, paddling: bool) -> void:
	var f: Figure = c.figure
	if not c.has("leg"):
		c.leg = f.bone_point("mixamorig_LeftUpLeg").distance_to(f.bone_point("mixamorig_LeftLeg")) \
			+ f.bone_point("mixamorig_LeftLeg").distance_to(f.bone_point("mixamorig_LeftFoot"))
	var st := _stroke(fposmod(ph / TAU, 1.0), paddling)
	var here := _rock.global_transform
	if not c.has("arm"):
		c.arm = f.bone_point("mixamorig_RightArm").distance_to(f.bone_point("mixamorig_RightForeArm")) \
			+ f.bone_point("mixamorig_RightForeArm").distance_to(f.bone_point("mixamorig_RightHand"))
	var leg: float = c.leg
	var z_seat := ANKLE.z - lerpf(0.30 * leg, 0.97 * leg, st.slide)
	var hip_y: float = (c.seat as Vector3).y
	f.position.z = z_seat
	(c.pad as MeshInstance3D).position = Vector3(0.0, hip_y - 0.09, z_seat)
	var lean: float = st.lean
	f.twist("mixamorig_Spine", Vector3.RIGHT, lean * 0.6)
	f.twist("mixamorig_Spine2", Vector3.RIGHT, lean * 0.4)
	f.twist("mixamorig_Neck", Vector3.RIGHT, -lean * 0.7)
	var wet: float = st.tip
	var reach: float = float(c.arm) * float(st.arms)
	var roll: float = float(st.feather) * PI / 2.0
	var blades: Array[Vector3] = []
	for i in 2:
		var half := "Right" if i == 0 else "Left"
		var side := -1.0 if i == 0 else 1.0           # facing the stern: the right hand is to port
		var ankle := Vector3(side * ANKLE.x, ANKLE.y - _draft, ANKLE.z)
		_limb(f, "mixamorig_%sUpLeg" % half, "mixamorig_%sLeg" % half, "mixamorig_%sFoot" % half, here * ankle,
			here.basis * Vector3(side * 0.3, 1.0, 0.45))
		var pivot := Vector3(side * OARLOCK.x, OARLOCK.y - _draft + (LEFT_LIFT if i == 1 else 0.0), OARLOCK.z)
		var shoulder := here.affine_inverse() * f.bone_point("mixamorig_%sArm" % half)
		var d := _oar_dir(pivot, side, _oar_angle(pivot, side, wet, shoulder, reach), wet)       # handle -> blade
		var end := pivot - d * OAR_IN
		(c.oars[i] as Node3D).transform = Transform3D(_along(d, Vector3(0.0, sin(roll), cos(roll))), end)
		blades.append(end + d * (OAR_IN + OAR_OUT - 0.22))
		# The hand lies on the handle, palm down, the wrist set back from it (the hands have no fingers to close).
		var grip := end + d * 0.13
		var back := (shoulder - grip)
		back.y = 0.0
		var wrist := grip + back.normalized() * 0.05 + Vector3(0.0, 0.04, 0.0)
		_reach(f, half, here * wrist, here.basis * Vector3(side * 0.7, -0.35, -0.6))
		f.roll("mixamorig_%sHand" % half, "mixamorig_%sHandMiddle4" % half, Vector3.DOWN, Vector3.DOWN)
	_blades(c, blades)
	# The life collar sits on the chest and leans with it (its open side faces the stern).
	var turned := Basis(Vector3.RIGHT, lean * 0.55) * Basis(Vector3.UP, PI)
	var neck := here.affine_inverse() * f.bone_point("mixamorig_Neck")
	(c.collar as MeshInstance3D).transform = Transform3D(turned.scaled(Vector3.ONE * RIDER_SCALE * COLLAR_SIZE),
		neck + turned * Vector3(0.0, -0.005, -0.035))


static func _place_paddle(paddle: Node3D, tip: Vector3, grip: Vector3) -> void:
	paddle.transform = Transform3D(_along((grip - tip).normalized(), Vector3.FORWARD), tip)


## A basis whose y lies along `dir` and whose z faces `hint` as well as it can.
static func _along(dir: Vector3, hint: Vector3) -> Basis:
	var y := dir.normalized()
	var z := (hint - y * hint.dot(y)).normalized()
	return Basis(y.cross(z), y, z)


# --- Shapes ----------------------------------------------------------------------

static func _mat(col: Color, rough := 0.5, metal := 0.0) -> StandardMaterial3D:
	var key := "m%s%.2f" % [col.to_html(), rough]
	if not _meshes.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = col
		m.roughness = rough
		m.metallic = metal
		_meshes[key] = m
	return _meshes[key]


static func _ball(r: float) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0
	s.radial_segments = 12
	s.rings = 6
	return s


## Kayak: origin in the middle, a blade at each end. Else: origin at the tip of
## the one blade, a T grip at the other end.
static func _paddle(double_blade: bool, shaft_col: Color, blade_col: Color) -> Node3D:
	var root := Node3D.new()
	var long := 2.16 if double_blade else 1.38
	var rod := CylinderMesh.new()
	rod.top_radius = 0.016
	rod.bottom_radius = 0.016
	rod.height = long - 0.4
	rod.radial_segments = 6
	rod.rings = 1
	var shaft := MeshInstance3D.new()
	shaft.mesh = rod
	shaft.material_override = _mat(shaft_col, 0.35)
	shaft.position.y = 0.0 if double_blade else long * 0.5 + 0.1
	root.add_child(shaft)
	for end: float in ([-1.0, 1.0] if double_blade else [0.0]):
		var blade := MeshInstance3D.new()
		blade.mesh = _ball(0.5)
		blade.material_override = _mat(blade_col, 0.3)
		blade.scale = Vector3(0.19, 0.46, 0.028)
		blade.position.y = end * (long * 0.5 - 0.2) if double_blade else 0.22
		root.add_child(blade)
	if not double_blade:
		var bar := CylinderMesh.new()
		bar.top_radius = 0.018
		bar.bottom_radius = 0.018
		bar.height = 0.12
		var grip := MeshInstance3D.new()
		grip.mesh = bar
		grip.material_override = _mat(shaft_col, 0.35)
		grip.rotation.z = PI / 2.0
		grip.position.y = long
		root.add_child(grip)
	return root


## A scull's oar: origin at the end of the handle, the shaft along +y, the spoon
## blade at the far end (its flat side along local z).
static func _oar(blade_col: Color) -> Node3D:
	var root := Node3D.new()
	var parts := [[0.11, 0.021, 0.22, Color(0.08, 0.08, 0.09)], [1.35, 0.0145, 2.3, Color(0.05, 0.05, 0.06)],
		[OAR_IN + 0.02, 0.022, 0.16, Color(0.95, 0.95, 0.92)]]
	for p: Array in parts:
		var rod := CylinderMesh.new()
		rod.top_radius = float(p[1])
		rod.bottom_radius = float(p[1])
		rod.height = float(p[2])
		rod.radial_segments = 8
		rod.rings = 1
		var mi := MeshInstance3D.new()
		mi.mesh = rod
		mi.material_override = _mat(p[3], 0.4)
		mi.position.y = float(p[0])
		root.add_child(mi)
	var blade := MeshInstance3D.new()
	blade.mesh = _ball(0.5)
	blade.material_override = _mat(blade_col, 0.3)
	blade.scale = Vector3(0.18, 0.46, 0.014)
	blade.position.y = OAR_IN + OAR_OUT - 0.22
	root.add_child(blade)
	return root


## The slim self-inflating collar: a horseshoe round the neck, open to the front
## (-z), with two flat ends down the chest.
static func _collar_mesh() -> ArrayMesh:
	if _meshes.has("collar"):
		return _meshes.collar
	var path := PackedVector3Array()
	var thick := PackedFloat32Array()
	var round_r := 0.118
	for i in 7:      # left end, up the chest
		var k := i / 6.0
		path.append(Vector3(-0.078 - 0.012 * (1.0 - k), -0.24 + 0.23 * k, -0.19 + 0.07 * k))
		thick.append(lerpf(0.028, 0.042, k))
	for i in 17:     # round the back of the neck
		var a := -PI * 0.78 + PI * 1.56 * i / 16.0
		path.append(Vector3(sin(a) * round_r, 0.022 * absf(a) / PI - 0.005 if absf(a) > 1.8 else 0.02, cos(a) * round_r))
		thick.append(0.042)
	for i in 7:
		var k := 1.0 - i / 6.0
		path.append(Vector3(0.078 + 0.012 * (1.0 - k), -0.24 + 0.23 * k, -0.19 + 0.07 * k))
		thick.append(lerpf(0.028, 0.042, k))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := path.size()
	var seg := 8
	for i in n:
		var t := (path[mini(i + 1, n - 1)] - path[maxi(i - 1, 0)]).normalized()
		var u := t.cross(Vector3.UP if absf(t.y) < 0.9 else Vector3.RIGHT).normalized()
		var v := t.cross(u)
		for j in seg:
			var a := TAU * j / seg
			var out := u * cos(a) + v * sin(a)
			st.set_normal(out)
			st.add_vertex(path[i] + out * thick[i] * (0.35 if i == 0 or i == n - 1 else 1.0))
	for i in n - 1:
		for j in seg:
			var a := i * seg + j
			var b := i * seg + (j + 1) % seg
			for k: int in [a, b, a + seg, b, b + seg, a + seg]:
				st.add_index(k)
	var mesh := st.commit()
	mesh.surface_set_material(0, _mat(COLLAR, 0.45))
	_meshes.collar = mesh
	return mesh


## A collar that stands out from the jacket: orange, yellow on an orange or red one.
static func _collar_colour(jacket: Color) -> Color:
	var warm := (jacket.h < 0.1 or jacket.h > 0.95) and jacket.s > 0.4 and jacket.v > 0.4
	return COLLAR_ALT if warm else COLLAR


static func _helmet_mesh(col: Color) -> Mesh:
	var key := "helmet" + col.to_html()
	if not _meshes.has(key):
		var s := SphereMesh.new()
		s.radius = 0.122
		s.height = 0.13
		s.is_hemisphere = true
		s.radial_segments = 14
		s.rings = 5
		var st := SurfaceTool.new()
		st.create_from(s, 0)
		var mesh := st.commit()
		mesh.surface_set_material(0, _mat(col, 0.25))
		_meshes[key] = mesh
	return _meshes[key]
