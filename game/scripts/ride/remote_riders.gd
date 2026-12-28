# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RemoteRiders
extends Node3D
## The other riders of an online ride. Their states arrive in snapshots a few
## times a second; each is drawn INTERP_MS in the past, between two snapshots,
## so movement is smooth whatever the network does (short gaps are bridged
## from the last known speed). Avatars exist only for riders within SHOW
## metres, and are animated every frame only within ANIM_FULL.
##
## Drafting uses the positions as drawn: sit on a wheel you see and you get
## its shelter (PacePartner.draft_factor of the gap).

const INTERP_MS := 250.0
const EXTRAPOLATE_MS := 700.0
const SHOW := 240.0
const ANIM_FULL := 70.0
const LIGHT_BEAM_RANGE := 85.0   # metres within which remote riders may cast a headlight beam at night
const MAX_REMOTE_BEAMS := 4
const KEEP := 10                # snapshots kept per rider
const WHEEL_WIDTH := 1.15       # sideways offset (m) that still counts as on the wheel
const UNVERIFIED_TINT := Color(1.0, 0.72, 0.45)
## Each rider's colour on the map, the height profile and the list.
const DOT_COLORS := [Color(0.25, 0.85, 1.0), Color(1.0, 0.36, 0.78), Color(0.55, 0.95, 0.3), Color(0.72, 0.55, 1.0), Color(1.0, 0.33, 0.3), Color(0.2, 0.95, 0.75)]
const LABEL_FULL := 35.0            # name tags fade out from here...
const LABEL_GONE := 110.0           # ...to here


class Remote:
	var id := 0
	var rider_name := ""
	var kit := 0
	var figure := 0
	var samples: Array[Dictionary] = []   # {ms, route, d, lane, speed, power, cadence, flags}
	var avatar: RiderAvatar
	var label: Label3D
	var route := -1
	var d := 0.0
	var lane := 1.6
	var turn := 0.0                 # pointing into a change of line
	var seen_lane := INF            # lane drawn in the last frame
	var speed := 0.0
	var power := 0.0
	var cadence := 0.0
	var flags := 0
	var pos := Vector3.ZERO
	var fwd := Vector3.FORWARD
	var active := false             # has a state for this frame
	var near := false               # within SHOW of the local rider


var routes: Array[Route] = []
var riders := {}                    # id -> Remote
var draw_avatars := true            # off in headless tests
var _frame := 0


func clear() -> void:
	for r: Remote in riders.values():
		_free_avatar(r)
	riders.clear()


## Name and looks of a rider (from the welcome or a roster).
func set_info(id: int, rider_name: String, kit: int, figure := 0) -> void:
	var r: Remote = riders.get(id)
	if r == null:
		r = Remote.new()
		r.id = id
		riders[id] = r
	r.rider_name = rider_name
	r.kit = kit
	if r.figure != figure:
		r.figure = figure
		if r.avatar:
			r.avatar.set_person(RiderProfile.PERSONS[clampi(figure, 0, RiderProfile.PERSONS.size() - 1)])
	if r.label:
		r.label.text = rider_name


func remove(id: int) -> void:
	var r: Remote = riders.get(id)
	if r:
		_free_avatar(r)
		riders.erase(id)


## A snapshot: entries as decoded by RealtimeClient.
func push(server_ms: int, entries: Array) -> void:
	for e: Dictionary in entries:
		var r: Remote = riders.get(int(e.id))
		if r == null:
			continue                  # not in the roster (yet)
		var s := e.duplicate()
		s.ms = float(server_ms)
		if not r.samples.is_empty() and r.samples[-1].ms >= s.ms:
			continue
		r.samples.append(s)
		if r.samples.size() > KEEP:
			r.samples.pop_front()


func count() -> int:
	return riders.size()


## Places and animates everyone for server time `server_now` (ms). `near` is the
## local rider's position: avatars are only drawn around it.
func update(dt: float, server_now: float, near: Vector3, night := false) -> void:
	_frame += 1
	var t := server_now - INTERP_MS
	var beam_candidates: Array = []
	for r: Remote in riders.values():
		r.active = _sample(r, t) and r.route >= 0 and r.route < routes.size()
		r.near = false
		if not r.active:
			_hide(r)
			continue
		var route := routes[r.route]
		var fr0 := route.road_frame(r.d)
		r.fwd = fr0[1]
		var lane := r.lane * route.lane_scale(r.d)
		r.pos = (fr0[0] as Vector3) + (fr0[2] as Vector3) * lane
		if Vector2(r.pos.x - near.x, r.pos.z - near.z).length() > SHOW:
			_hide(r)
			continue
		r.near = true
		if not draw_avatars:
			continue
		if r.avatar == null:
			_make_avatar(r)
		r.avatar.visible = true
		r.label.visible = true
		if dt > 0.0:
			var side := 0.0 if r.seen_lane == INF else clampf((lane - r.seen_lane) / maxf(r.speed, 3.0) / dt, -0.25, 0.25)
			r.turn = lerpf(r.turn, side, 1.0 - exp(-dt * 8.0))
			r.seen_lane = lane
		var fr := route.place_avatar(r.avatar, r.d, lane, r.turn)
		r.pos = r.avatar.global_position
		r.label.position = r.pos + Vector3.UP * 1.95
		var unverified := r.flags & RealtimeClient.FLAG_UNVERIFIED != 0
		var tint := UNVERIFIED_TINT if unverified else Color.WHITE
		var dist := r.pos.distance_to(near)
		if not night:
			r.avatar.set_lights(BikeModel.LIGHTS_OFF)
		elif dist < LIGHT_BEAM_RANGE:
			beam_candidates.append([dist, r])
		else:
			r.avatar.set_lights(BikeModel.LIGHTS_EMISSIVE)
		tint.a = clampf(1.0 - (dist - LABEL_FULL) / (LABEL_GONE - LABEL_FULL), 0.0, 1.0)
		r.label.modulate = tint
		r.label.outline_modulate.a = 0.6 * tint.a
		r.label.visible = tint.a > 0.01
		# Far ones are animated every other frame (with twice the step).
		var full := dist < ANIM_FULL
		if full or (_frame + r.id) % 2 == 0:
			var cad := r.cadence if r.speed > 0.3 else 0.0
			r.avatar.animate(r.speed, cad, dt if full else dt * 2.0, r.power, route.grade(r.d) / 100.0, fr[4])
	if draw_avatars and night and not beam_candidates.is_empty():
		beam_candidates.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
		for i in beam_candidates.size():
			var rr: Remote = beam_candidates[i][1]
			rr.avatar.set_lights(BikeModel.LIGHTS_REMOTE if i < MAX_REMOTE_BEAMS else BikeModel.LIGHTS_EMISSIVE)
	if draw_avatars:
		_declutter(near)


## Name tags of riders in a line end up on top of each other: on screen, a tag
## that overlaps a nearer rider's tag is hidden.
func _declutter(near: Vector3) -> void:
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	if cam == null:
		return
	var scale := get_viewport().get_visible_rect().size.y / 1080.0
	var list := riders.values().filter(func(r: Remote) -> bool: return r.label != null and r.label.visible)
	list.sort_custom(func(a: Remote, b: Remote) -> bool: return a.pos.distance_squared_to(near) < b.pos.distance_squared_to(near))
	var taken: Array[Rect2] = []
	for r: Remote in list:
		if cam.is_position_behind(r.label.position):
			r.label.visible = false
			continue
		var w := (13.0 * r.rider_name.length() + 14.0) * scale
		var at := cam.unproject_position(r.label.position)
		var rect := Rect2(at - Vector2(w * 0.5, 16.0 * scale), Vector2(w, 32.0 * scale))
		if taken.any(func(o: Rect2) -> bool: return o.intersects(rect)):
			r.label.visible = false
		else:
			taken.append(rect)


## Drag factor behind a real online rider at `gap` metres, with a sustained
## follow boost (`follow_t` in 0..1) that strengthens shelter up to −40 % and
## extends the catch-up wake out to 10.5 m while staying within server validation.
static func follow_draft_factor(gap: float, follow_t: float) -> float:
	var k := clampf(follow_t, 0.0, 1.0)
	var max_gap := lerpf(8.0, 10.5, k)
	if gap < 0.4 or gap > max_gap:
		return 1.0
	var min_f := lerpf(0.67, 0.60, k)
	return lerpf(min_f, 1.0, smoothstep(2.0, max_gap, gap))


## Best real-rider slipstream for the local rider at `pos` heading `fwd` (flat):
## `{factor, gap, name}` (`gap = INF` if nobody is in range up to `max_gap`).
func draft_info(pos: Vector3, fwd: Vector3, max_gap := 10.5) -> Dictionary:
	var best_f := 1.0
	var best_gap := INF
	var best_name := ""
	for r: Remote in riders.values():
		if not r.near or r.speed < 1.0:
			continue
		var rel := r.pos - pos
		rel.y = 0.0
		var along := rel.dot(fwd)
		if along < 0.4 or along > max_gap or r.fwd.dot(fwd) < 0.7:
			continue
		if (rel - fwd * along).length() > WHEEL_WIDTH:
			continue
		var f := PacePartner.draft_factor(along)
		if along < best_gap:
			best_f = f
			best_gap = along
			best_name = r.rider_name
	return {factor = best_f, gap = best_gap, name = best_name}


## Draft for the local rider at `pos` heading `fwd` (flat): 1.0 = none.
func draft_factor(pos: Vector3, fwd: Vector3) -> float:
	return float(draft_info(pos, fwd, 8.0).factor)


## Those on the same route, as seen by the motor traffic. `near_d` is the local
## rider's unwrapped distance.
func road_users(route_index: int, near_d: float, length: float) -> Array[VehicleTraffic.RoadUser]:
	var out: Array[VehicleTraffic.RoadUser] = []
	for r: Remote in riders.values():
		if r.active and r.route == route_index:
			var off := fposmod(r.d - near_d + length * 0.5, length) - length * 0.5
			var u := VehicleTraffic.RoadUser.make(near_d + off, r.speed, 1.0, r.lane)
			u.online = true
			out.append(u)
	return out


static func dot_color(id: int) -> Color:
	return DOT_COLORS[posmod(id, DOT_COLORS.size())]


## [world position, colour, radius, ringed] for the HUD map.
func map_markers() -> Array:
	var out := []
	for r: Remote in riders.values():
		if r.active:
			out.append([r.pos, dot_color(r.id), 5.0, true])
	return out


## [lap distance, colour] for the height profiles: those on the same route.
func profile_markers(route_index: int) -> Array:
	var out := []
	for r: Remote in riders.values():
		if r.active and r.route == route_index:
			out.append([r.d, dot_color(r.id)])
	return out


## Interpolated state at server time t; false if there is nothing to show.
func _sample(r: Remote, t: float) -> bool:
	var n := r.samples.size()
	if n == 0:
		return false
	var b: Dictionary = r.samples[n - 1]
	if t >= b.ms:
		# Past the newest snapshot: continue at its speed for a little while.
		var ahead := minf(t - b.ms, EXTRAPOLATE_MS) / 1000.0
		_take(r, b, b, 0.0)
		if not stands(r.flags):
			r.d = fposmod(r.d + r.speed * ahead, _length(r.route))
		return t - b.ms < 5000.0
	var i := n - 1
	while i > 0 and r.samples[i - 1].ms > t:
		i -= 1
	if i == 0:
		_take(r, r.samples[0], r.samples[0], 0.0)
		return true
	var a: Dictionary = r.samples[i - 1]
	b = r.samples[i]
	_take(r, a, b, clampf((t - a.ms) / maxf(b.ms - a.ms, 1.0), 0.0, 1.0))
	return true


func _take(r: Remote, a: Dictionary, b: Dictionary, k: float) -> void:
	r.flags = int(b.flags)
	r.cadence = float(b.cadence)
	r.power = float(b.power)
	if int(a.route) != int(b.route):
		a = b                       # changed route: no blending across
	r.route = int(b.route)
	var length := _length(r.route)
	# Shortest way round, so crossing the start / finish line does not rewind.
	var delta := fposmod(float(b.d) - float(a.d) + length * 0.5, length) - length * 0.5
	r.d = fposmod(float(a.d) + delta * k, length)
	r.lane = lerpf(float(a.lane), float(b.lane), k)
	r.speed = lerpf(float(a.speed), float(b.speed), k)
	if stands(r.flags):
		r.speed = 0.0


## Paused or waiting: the speed they send is the one they go on with.
static func stands(rider_flags: int) -> bool:
	return rider_flags & (RealtimeClient.FLAG_PAUSED | RealtimeClient.FLAG_WAITING) != 0


func _length(i: int) -> float:
	return routes[i].length if i >= 0 and i < routes.size() else 1.0


func _make_avatar(r: Remote) -> void:
	r.avatar = RiderAvatar.new()
	r.avatar.person = RiderProfile.PERSONS[clampi(r.figure, 0, RiderProfile.PERSONS.size() - 1)]
	add_child(r.avatar)
	var kits := RiderProfile.KIT_COLORS
	var col: Color = kits[clampi(r.kit, 0, kits.size() - 1)]
	# Kit 0 is the default look; give those riders a traffic colour so they differ.
	r.avatar.set_kit(col if r.kit > 0 else Traffic.KITS[r.id % Traffic.KITS.size()])
	r.label = Label3D.new()
	r.label.text = r.rider_name
	r.label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	# The same size on screen at any distance (fading with it instead).
	r.label.fixed_size = true
	r.label.font_size = 30
	r.label.pixel_size = 0.0011
	r.label.outline_size = 10
	r.label.outline_modulate = Color(0, 0, 0, 0.6)
	add_child(r.label)


func _hide(r: Remote) -> void:
	if r.avatar:
		r.avatar.set_lights(BikeModel.LIGHTS_OFF)
		r.avatar.visible = false
		r.label.visible = false


func _free_avatar(r: Remote) -> void:
	if r.avatar:
		r.avatar.queue_free()
		r.label.queue_free()
		r.avatar = null
		r.label = null
