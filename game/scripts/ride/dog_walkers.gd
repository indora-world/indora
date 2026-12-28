# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name DogWalkers
extends Node3D
## Hikers walking their dogs along dirt MTB trails.
## Each dog has one of two personalities:
##   - "calm"  : well-behaved medium/large dog trotting peacefully at heel on the
##               trail verge, gently wagging its tail and watching riders pass.
##   - "yappy" : peppy small terrier that bounces excitedly, strains toward the
##               end of its leash (safely clear of the cyclist), and lets out
##               lively 3D positional yaps when a rider passes.
## Models and clips: see Figure. People look at a rider who comes close.

const LEASH := preload("res://shaders/leash.gdshader")

const PERS_CALM := "calm"
const PERS_YAPPY := "yappy"

const WINDOW := 420.0
const SHOW := 190.0
const AUDIO_RANGE := 120.0
const ASIDE := 0.6               # metres of one step aside
const DOG_SIDE := 0.36           # the dog walks this much nearer to the riders
const DOG_ROOM := 0.75           # metres a rider's line keeps from the dog's
const TURN_BACK := 14.0          # metres before the end of a trail where they turn round
const APART := 42.0              # metres along the trail between two pairs, to begin with

const JACKET_COLS: Array[Color] = [
	Color(0.24, 0.36, 0.22), Color(0.56, 0.16, 0.18), Color(0.76, 0.56, 0.16),
	Color(0.18, 0.28, 0.44), Color(0.16, 0.42, 0.40), Color(0.44, 0.26, 0.16),
]
## Coats: tint, and how much of the colour is taken out first.
const CALM_COATS := [[Color(1.0, 1.0, 1.0), 0.0], [Color(0.42, 0.30, 0.25), 0.0], [Color(0.13, 0.13, 0.15), 0.6], [Color(1.1, 1.05, 1.0), 0.45]]
const YAPPY_COATS := [[Color(1.0, 1.0, 1.0), 0.0], [Color(0.95, 0.86, 0.74), 0.0], [Color(0.74, 0.74, 0.76), 0.8]]
const PEOPLE: Array[String] = ["walker_woman", "walker_man", "walker_senior"]
const BONE := "mixamorig_"


class Pair:
	var root: Node3D
	var walker: Figure
	var dog: Figure
	var leash: MeshInstance3D
	var leash_mat: ShaderMaterial
	var tail: Array[String] = []      # bones from the root to the tip
	var pace := 1.3                   # smoothed walking speed, for the clips
	var glance := 0.0                 # 0..1 how much they look at the rider
	var bark_player: AudioStreamPlayer3D
	var personality := PERS_CALM
	var route: Route          # the player's, or the one they stayed on when the player turned off
	var d := 0.0
	var prev_d := 0.0
	var dir := -1.0           # +1 with route, -1 oncoming
	var yaw := PI             # the way they face: 0 with the route, PI against it
	var speed := 1.35
	var aside := 0.0         # stepped onto the verge: 1 for a motorbike, up to 2 for riders side by side
	var route_lane := -1.04   # walker stays neatly on the left dirt verge (rider is at about +0.3)
	var stride := 0.0
	var dog_lunge := 0.0      # 0..1 excitement strain toward the trail
	var dog_hop := 0.0
	var bark_cd := 0.0
	var bark_bursts := 0
	var bark_count := 0
	var pinned := false
	var seed_val := 1


var route: Route
var audio_mix := 1.0
var vehicles: VehicleTraffic        # motorbikes to step aside for, if any
var traffic: Traffic                # riders to step aside for, if any
var pairs: Array[Pair] = []
var _rng := RandomNumberGenerator.new()
var _player_d := 0.0
var _here := Vector3.ZERO           # where the player is
var _next_seed := 1
var _tick := 0


func setup(r: Route, player_d: float) -> void:
	_rng.seed = 61803
	_next_seed = 1
	put_player(r, player_d)
	_rebuild_pool()


func reset(r: Route, player_d: float) -> void:
	put_player(r, player_d)
	_clear_all()
	_rebuild_pool()


## Where the player rides; the others are placed around them.
func put_player(r: Route, d: float) -> void:
	route = r
	_player_d = d
	_here = r.place(d)


## Seamless route switch: walkers on a trail that `new_route` goes along too are on it from
## now on. The others in sight walk on where they are.
func remap_route(new_route: Route, new_player_d: float) -> void:
	put_player(new_route, new_player_d)
	for p: Pair in pairs.duplicate():
		if not p.pinned and not _join(p) and _away(p) > SHOW:
			_use_again(p)
	if _has_trail():
		_rebuild_pool(false)


## Puts a pair on the player's route, if it goes along their trail the same way round
## (they keep to its left).
func _join(p: Pair) -> bool:
	var spot := p.route.spot_on(route, p.d, 1.0, _player_d)
	if spot.is_empty() or float(spot.dir) < 0.0 or absf(float(spot.d) - _player_d) > WINDOW \
			or route.surface_at(spot.d) != RidePhysics.SURFACE_TRAIL:
		return false
	p.route = route
	p.prev_d += float(spot.d) - p.d
	p.d = spot.d
	return true


## Metres from the player as the crow flies: the trail behind the next bend may be close by.
func _away(p: Pair) -> float:
	return p.route.place(p.d).distance_to(_here)


func _has_trail() -> bool:
	return route.trail_fraction >= 0.02


func _on_trail(p: Pair) -> bool:
	return p.route.surface_at(p.d) == RidePhysics.SURFACE_TRAIL


## Somebody out of sight starts afresh further on, or goes home where there is no trail.
func _use_again(p: Pair) -> void:
	if _has_trail():
		_spawn(p, false)
	else:
		p.root.queue_free()
		pairs.erase(p)


## Spawns a deterministic dog walker + dog pair at `player_d + offset_m` for tests & screenshots.
func spawn_debug(personality: String, offset_m: float, dir := -1.0) -> Pair:
	var pers := PERS_YAPPY if personality == PERS_YAPPY else PERS_CALM
	var p := _make_pair(pers, _next_seed)
	_next_seed += 1
	p.pinned = true
	p.route = route
	p.dir = 1.0 if dir >= 0.0 else -1.0
	p.yaw = 0.0 if p.dir > 0.0 else PI
	p.d = _player_d + offset_m
	p.prev_d = p.d
	p.speed = 1.35
	p.route_lane = -0.96
	pairs.append(p)
	return p


func _clear_all() -> void:
	for p in pairs:
		if p.root:
			p.root.queue_free()
	pairs.clear()


func _rebuild_pool(initial := true) -> void:
	if not _has_trail():
		_clear_all()
		return
	var target := 4
	while pairs.size() > target:
		var p: Pair = pairs.pop_back()
		if p.root:
			p.root.queue_free()
	while pairs.size() < target:
		# Alternate calmly between well-behaved and yappy dogs so riders meet both.
		var pers := PERS_YAPPY if (pairs.size() % 2 == 1) else PERS_CALM
		var p := _make_pair(pers, _next_seed)
		_next_seed += 1
		pairs.append(p)
		_spawn(p, initial)


## Whether a pair can start at a place on the route: away from the others and, unless it is
## the `initial` placing, out of sight.
func _is_free(p: Pair, at: float, initial: bool) -> bool:
	return route.surface_at(at) == RidePhysics.SURFACE_TRAIL \
		and (initial or route.place(at).distance_to(_here) > SHOW + 10.0) \
		and not pairs.any(func(o: Pair) -> bool: return o != p and o.route == route and absf(o.d - at) < APART)


func _spawn(p: Pair, initial: bool) -> void:
	p.route = route
	var found := false
	var cand_d := _player_d + 120.0
	var cand_dir := -1.0
	for attempt in 20:
		cand_dir = -1.0 if _rng.randf() < 0.65 else 1.0
		var off := _rng.randf_range(55.0, WINDOW * 0.9) * (1.0 if _rng.randf() < 0.65 else -1.0) if initial \
			else _rng.randf_range(SHOW + 35.0, WINDOW)
		cand_d = _player_d + off
		if route.surface_at(cand_d + 25.0 * cand_dir) == RidePhysics.SURFACE_TRAIL and _is_free(p, cand_d, initial):
			found = true
			break
	if not found:
		# Fall back to scanning the route for any trail stretch.
		var step := maxf(route.length / 40.0, 20.0)
		for k in 40:
			var td := _player_d + (60.0 if initial else SHOW + 35.0) + float(k) * step
			if _is_free(p, td, initial):
				cand_d = td
				break
	p.d = cand_d
	p.prev_d = cand_d
	p.dir = cand_dir
	p.yaw = 0.0 if cand_dir > 0.0 else PI
	p.speed = _rng.randf_range(1.15, 1.50)
	p.route_lane = -_rng.randf_range(0.92, 1.12)
	p.stride = _rng.randf() * TAU
	p.dog_lunge = 0.0
	p.dog_hop = 0.0
	p.bark_cd = 0.0
	p.bark_bursts = 0
	p.root.visible = false


func step(dt: float, player_d: float, _player_v: float) -> void:
	if route == null or pairs.is_empty():
		return
	put_player(route, player_d)
	_tick += 1
	for i in range(pairs.size() - 1, -1, -1):
		var p := pairs[i]
		var dist := _away(p)
		var lost := not _on_trail(p)      # there was no place for them close enough
		if not p.pinned:
			if (_tick + i * 7) % 30 == 0:
				if lost or dist > SHOW + 10.0 and (p.route != route or absf(p.d - player_d) > WINDOW + 25.0):
					_use_again(p)
					continue
				if p.route != route:
					_join(p)
			if lost:
				continue
		if not lost and p.route.surface_at(p.d + TURN_BACK * p.dir) != RidePhysics.SURFACE_TRAIL:
			p.dir = -p.dir
		p.yaw = move_toward(p.yaw, 0.0 if p.dir > 0.0 else PI, dt * 1.7)
		p.bark_cd = maxf(0.0, p.bark_cd - dt)
		var near_rider := dist < 24.0
		var walk_speed := p.speed
		if near_rider and p.personality == PERS_YAPPY:
			# Owner slows slightly to hold the excited little dog back on the leash.
			walk_speed = p.speed * 0.45
			p.dog_lunge = move_toward(p.dog_lunge, 1.0, dt * 3.4)
			p.dog_hop += dt * 15.0
			if dist < 20.0 and p.bark_cd <= 0.0 and p.bark_bursts < 4:
				_trigger_bark(p)
		else:
			p.dog_lunge = move_toward(p.dog_lunge, 0.0, dt * 2.2)
			if p.personality == PERS_CALM and dist < 9.0 and dist > 2.0 and p.bark_cd <= 0.0 and p.bark_bursts == 0:
				# Well-behaved dog occasionally gives one quiet friendly woof (30% chance).
				if (p.seed_val % 3) == 0:
					_trigger_bark(p)
				else:
					p.bark_bursts = 1
			if dist > 38.0:
				p.bark_bursts = 0
		var coming := vehicles != null and vehicles.anyone_near(p.d, 32.0, p.route)
		var space := maxf(1.0 if coming else 0.0, maxf(_space_for_riders(p), _space_for_walkers(p, i)))
		p.aside = move_toward(p.aside, space, dt * 1.1)
		if coming:
			walk_speed *= 0.35
		p.prev_d = p.d
		p.d += walk_speed * dt * cos(p.yaw)
		p.stride = fposmod(p.stride + walk_speed * dt * 3.2, TAU)


## How far a pair has to step aside for riders who come close to the dog (see Pair.aside).
func _space_for_riders(p: Pair) -> float:
	if traffic == null:
		return 0.0
	var space := 0.0
	for u in traffic.riders():
		var gap := (p.d - u.d) * u.dir
		if u.route != p.route or gap < -2.5 or gap > 4.0 + (u.speed + p.speed) * 3.0:
			continue
		var line := u.lane * u.route.lane_scale(u.d) * u.dir
		space = maxf(space, (p.route_lane + DOG_SIDE - (line - DOG_ROOM)) / ASIDE)
	return clampf(space, 0.0, 2.0)


## How far the `i`th pair steps aside for one of those before it that comes the other way or
## is overtaken: everyone walks on the same side of the trail.
func _space_for_walkers(p: Pair, i: int) -> float:
	for o: Pair in pairs.slice(0, i):
		var closing := (p.speed * p.dir - o.speed * o.dir) * signf(o.d - p.d)
		if o.route == p.route and absf(o.d - p.d) < 3.0 + maxf(closing, 0.0) * 3.0:
			return 2.0
	return 0.0


func _lane(p: Pair) -> float:
	return p.route_lane - ASIDE * (smoothstep(0.0, 1.0, p.aside) + smoothstep(1.0, 2.0, p.aside))


## Where the dog is on its leash when its owner is at `s`: along the route and metres right
## of its middle. The small one strains towards the trail, as far as it is let.
func dog_place(p: Pair, s: float) -> Vector2:
	var calm := p.personality == PERS_CALM
	var ahead := (0.62 if calm else 0.92) + p.dog_lunge * 0.25
	var side := DOG_SIDE if calm else DOG_SIDE - 0.04 + p.dog_lunge * 0.28 * (1.0 - minf(p.aside, 1.0))
	return Vector2(s + ahead * cos(p.yaw), _lane(p) - ahead * sin(p.yaw) + side)


## Walker and dog together, as seen by the motor traffic.
func road_users() -> Array[VehicleTraffic.RoadUser]:
	var out: Array[VehicleTraffic.RoadUser] = []
	for p in pairs:
		if not _on_trail(p):
			continue
		var u := VehicleTraffic.RoadUser.make(p.d, p.speed, p.dir, (_lane(p) + 0.2) * p.dir, p.route)
		u.half_len = 1.3
		u.half_w = 0.45
		u.walker = true
		out.append(u)
	return out


func _trigger_bark(p: Pair) -> void:
	p.bark_count += 1
	p.bark_bursts += 1
	p.bark_cd = _rng.randf_range(0.85, 1.35) if p.personality == PERS_YAPPY else 8.0
	if p.bark_player != null and audio_mix > 0.001 and _away(p) < AUDIO_RANGE:
		p.bark_player.pitch_scale = _rng.randf_range(0.94, 1.16) if p.personality == PERS_YAPPY else _rng.randf_range(0.92, 1.06)
		var gain := 0.5 if p.personality == PERS_YAPPY else 0.35
		p.bark_player.volume_db = linear_to_db(maxf(gain * audio_mix, 0.0001))
		p.bark_player.play()


func place(delta: float, frac: float) -> void:
	if route == null or pairs.is_empty():
		return
	for p in pairs:
		var s := lerpf(p.prev_d, p.d, frac)
		var far := p.route.place(s).distance_to(_here)
		var vis := far < SHOW and p.route.surface_at(s) == RidePhysics.SURFACE_TRAIL
		p.root.visible = vis
		if not vis:
			continue
		var fr := p.route.road_frame(s)
		# They turn round by way of the verge, not across the trail.
		var flat_fwd := (fr[1] as Vector3) * cos(p.yaw) - (fr[2] as Vector3) * sin(p.yaw)
		var w_pos := p.route.road_point(s, _lane(p))
		p.walker.global_transform = Transform3D(Basis.looking_at(flat_fwd, Vector3.UP).scaled(p.walker.scale), w_pos)
		var rider_p := route.road_point(_player_d, 1.6 * route.lane_scale(_player_d))
		var moving := absf(p.d - p.prev_d) * Engine.physics_ticks_per_second
		p.pace = lerpf(p.pace, moving, 1.0 - exp(-delta * 5.0))
		p.glance = move_toward(p.glance, 1.0 if far < 16.0 else 0.0, delta * 1.8)

		var at := dog_place(p, s)
		var d_ground := p.route.road_point(at.x, at.y)
		var hop_y := absf(sin(p.dog_hop)) * 0.14 * p.dog_lunge if p.personality == PERS_YAPPY else 0.0
		var dog_fwd := flat_fwd
		if p.dog_lunge > 0.15 or (far < 14.0 and p.personality == PERS_CALM):
			var to_r := Vector3(rider_p.x - d_ground.x, 0.0, rider_p.z - d_ground.z)
			if to_r.length_squared() > 0.04:
				var aim := to_r.normalized()
				var blend := p.dog_lunge * 0.85 if p.personality == PERS_YAPPY else 0.22
				dog_fwd = flat_fwd.lerp(aim, blend).normalized()
		# A bark throws the front of the small dog up.
		var bounce := Basis(Vector3.RIGHT, 0.16 * p.dog_lunge * maxf(0.0, sin(p.dog_hop))) if p.personality == PERS_YAPPY else Basis.IDENTITY
		p.dog.global_transform = Transform3D((Basis.looking_at(dog_fwd, Vector3.UP) * bounce).scaled(p.dog.scale), d_ground + Vector3.UP * hop_y)
		_pose_walker(p, delta, rider_p)
		_pose_dog(p, delta, rider_p)
		_hang_leash(p)


func _pose_walker(p: Pair, delta: float, rider_p: Vector3) -> void:
	var w := p.walker
	w.anim.advance(delta * clampf(p.pace / (w.clip_speed("Walk") * w.scale.x), 0.15, 1.6))
	# The right hand holds the leash, half stretched towards the dog.
	var xf := w.global_transform.orthonormalized()
	var shoulder := w.bone_point(BONE + "RightArm")
	var pull := p.dog_lunge
	w.aim(BONE + "RightArm", BONE + "RightForeArm", shoulder + xf.basis * Vector3(0.06, -0.30, -0.02 - 0.12 * pull), 0.9)
	var elbow := w.bone_point(BONE + "RightForeArm")
	w.aim(BONE + "RightForeArm", BONE + "RightHand", elbow + xf.basis * Vector3(0.03, -0.17 + 0.07 * pull, -0.22), 0.92)
	if pull > 0.01:      # leans back against the pull
		w.twist(BONE + "Spine", Vector3.RIGHT, -0.07 * pull)
	if p.glance > 0.01:
		var to := xf.affine_inverse() * rider_p
		w.twist(BONE + "Head", Vector3.UP, _turn_towards(to, 0.95) * p.glance)


func _pose_dog(p: Pair, delta: float, rider_p: Vector3) -> void:
	var g := p.dog
	var clip := "Walk"
	if p.personality == PERS_YAPPY:
		clip = "Idle" if p.dog_lunge > 0.5 else "Gallop"
	if g.anim.current_animation != clip:
		g.anim.play(clip, 0.25)
	g.anim.advance(delta * (1.4 if clip == "Idle" else clampf(p.pace / (g.clip_speed(clip) * g.scale.x), 0.2, 2.4)))
	var now := Time.get_ticks_msec() * 0.001
	var wag_rate := (22.0 if p.dog_lunge > 0.2 else 13.0) if p.personality == PERS_YAPPY else 7.0
	var wag_amp := 0.30 if p.personality == PERS_YAPPY else 0.17
	for i in mini(p.tail.size(), 4):
		g.twist(p.tail[i], Vector3.UP, sin(now * wag_rate + p.seed_val - i * 0.45) * wag_amp)
	var to := g.global_transform.orthonormalized().affine_inverse() * rider_p
	g.twist("head", Vector3.UP, _turn_towards(to, 0.8) * p.glance * 0.8)
	if p.personality == PERS_YAPPY and p.dog_lunge > 0.05:
		# Yapping: the head snaps up.
		g.twist("head", Vector3.RIGHT, -(0.10 + 0.32 * maxf(0.0, sin(p.dog_hop * 1.6))) * p.dog_lunge)


## Yaw towards a point in the figure's own space (-z = ahead), at most `most`.
static func _turn_towards(to: Vector3, most: float) -> float:
	return clampf(atan2(-to.x, -to.z), -most, most)


func _hang_leash(p: Pair) -> void:
	var hand := p.walker.bone_point(BONE + "RightHand").lerp(p.walker.bone_point(BONE + "RightHandMiddle4"), 0.55)
	var collar := p.dog.bone_point("neck1").lerp(p.dog.bone_point("head"), 0.3)
	var inv := p.leash.global_transform.affine_inverse()
	p.leash_mat.set_shader_parameter("from_p", inv * hand)
	p.leash_mat.set_shader_parameter("to_p", inv * collar)
	p.leash_mat.set_shader_parameter("sag", lerpf(0.16, 0.015, p.dog_lunge))
	p.leash.custom_aabb = AABB(inv * hand, Vector3.ZERO).expand(inv * collar).grow(0.3)


# --- Models ---------------------------------------------------------------------

func _make_pair(pers: String, seed_val: int) -> Pair:
	var p := Pair.new()
	p.personality = pers
	p.seed_val = seed_val
	p.root = Node3D.new()
	p.root.name = "DogWalker_%d" % seed_val
	p.root.visible = false
	add_child(p.root)

	var size := 0.97 + 0.02 * float(posmod(seed_val * 7, 4))
	p.walker = Figure.make(PEOPLE[posmod(seed_val, PEOPLE.size())], true)
	p.walker.scale = Vector3.ONE * size
	p.walker.dye(JACKET_COLS[posmod(seed_val * 5 + 1, JACKET_COLS.size())])
	p.dog = Figure.make("dog_yappy" if pers == PERS_YAPPY else "dog_calm", true)
	p.dog.scale = Vector3.ONE * (size * (1.06 if pers == PERS_YAPPY else 1.0))
	var coats: Array = YAPPY_COATS if pers == PERS_YAPPY else CALM_COATS
	var coat: Array = coats[posmod((seed_val - 1) / 2, coats.size())]
	p.dog.coat(coat[0], coat[1])
	for f: Figure in [p.walker, p.dog]:
		p.root.add_child(f)
		f.anim.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		f.anim.play("Walk")
		f.anim.advance(float(seed_val) * 0.37)
	for i in p.dog.rig.get_bone_count():
		if p.dog.rig.get_bone_name(i).begins_with("tail"):
			p.tail.append(p.dog.rig.get_bone_name(i))

	var tube := CylinderMesh.new()
	tube.top_radius = 0.007
	tube.bottom_radius = 0.007
	tube.height = 1.0
	tube.radial_segments = 6
	tube.rings = 14
	tube.cap_top = false
	tube.cap_bottom = false
	var st := SurfaceTool.new()      # the shader wants y from 0 to 1
	st.append_from(tube, 0, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.5, 0.0)))
	p.leash_mat = ShaderMaterial.new()
	p.leash_mat.shader = LEASH
	p.leash_mat.set_shader_parameter("col", Color(0.62, 0.10, 0.09) if pers == PERS_YAPPY else Color(0.10, 0.16, 0.30))
	p.leash = MeshInstance3D.new()
	p.leash.mesh = st.commit()
	p.leash.material_override = p.leash_mat
	p.leash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.root.add_child(p.leash)

	# 3D positional bark audio attached to the dog.
	p.bark_player = AudioStreamPlayer3D.new()
	p.bark_player.stream = Synth.get_stream("dog_yap" if pers == PERS_YAPPY else "dog_woof")
	p.bark_player.bus = &"Ride"
	p.bark_player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	p.bark_player.unit_size = 13.0 if pers == PERS_YAPPY else 10.0
	p.bark_player.max_distance = AUDIO_RANGE
	p.bark_player.max_db = 3.0
	p.dog.add_child(p.bark_player)
	return p
