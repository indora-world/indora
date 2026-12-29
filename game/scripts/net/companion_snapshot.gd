# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name CompanionSnapshot
extends RefCounted
## Shared read-only ride telemetry snapshot and route geometry formatter
## consumed by the phone companion. Never exposes credentials, tokens or URLs.


## Builds a canonical, transport-agnostic snapshot Dictionary from the live game node.
static func build(game: Node, route_version := 1) -> Dictionary:
	var riding: bool = game != null and game.has_method("is_riding") and bool(game.call("is_riding"))
	var paused: bool = riding and bool(game.get("_paused"))
	var waiting: bool = riding and bool(game.get("_waiting"))
	var lang := TranslationServer.get_locale().substr(0, 2).to_lower()
	if not ["en", "de", "fr", "it", "es"].has(lang):
		lang = "en"
	var units := "metric"
	if Engine.get_main_loop() is SceneTree:
		var sn := (Engine.get_main_loop() as SceneTree).root.get_node_or_null("Settings")
		if sn != null:
			units = str(sn.get("units"))

	var trainer: TrainerService = game.get("trainer") if game != null else null
	var physics: RidePhysics = game.get("physics") if game != null else null
	var profile: RiderProfile = game.get("profile") if game != null else null
	var wplayer: WorkoutPlayer = game.get("wplayer") if game != null else null
	var route_obj: RouteInfo = game.get("route") if game != null else null
	if route_obj == null and game != null and game.has_method("chosen_route"):
		route_obj = game.call("chosen_route") as RouteInfo

	var ftp := 200
	if wplayer != null and wplayer.workout != null:
		ftp = maxi(1, wplayer.ftp)
	elif profile != null:
		ftp = maxi(1, profile.ftp)

	var active := riding and not paused and not waiting
	var power_w := trainer.power if (trainer != null and active) else 0.0
	var cadence_rpm := trainer.cadence if (trainer != null and active) else 0.0
	var hr_bpm := trainer.heart_rate if (trainer != null and riding) else 0
	var speed_mps := physics.speed if (physics != null and active) else 0.0
	var dist_total := float(game.get("distance")) if (game != null and riding) else 0.0
	var start_dist := float(game.get("_start_distance")) if (game != null and riding) else 0.0
	var elapsed_s := float(game.get("ride_time")) if (game != null and riding) else 0.0
	var climbed_m := float(game.get("climbed")) if (game != null and riding) else 0.0
	var grade_pct := 0.0
	var lap_dist_m := 0.0
	var lap_index := 0
	var rider_x := 0.0
	var rider_z := 0.0
	if riding and route_obj is Route:
		var r: Route = route_obj as Route
		grade_pct = r.grade(dist_total)
		lap_dist_m = r.lap_pos(dist_total)
		lap_index = r.lap_index(dist_total)
		var rp := r.position(dist_total)
		rider_x = rp.x
		rider_z = rp.z

	var zone := RideStats.zone_of(power_w, ftp)
	var virtual_shifting := trainer != null and trainer.virtual_shifting
	var gear := trainer.virtual_gear if virtual_shifting else 0
	var gear_count := trainer.gear_count() if virtual_shifting else 0
	var gear_detail := trainer.virtual_gear_detail() if virtual_shifting else ""
	var fan := {
		connected = trainer != null and trainer.is_connected_fan(),
		mode = trainer.fan_mode() if trainer != null else FanControl.MODE_SPEED,
		percent = trainer.fan_percent() if trainer != null else 0,
	}

	var route_id: String = route_obj.id if route_obj != null else ""
	var route_name: String = str(TranslationServer.translate(route_obj.name_key)) if route_obj != null else ""
	var route_length_m: float = route_obj.length if route_obj != null else 0.0

	var wo_running := wplayer != null and wplayer.running and wplayer.workout != null
	var wo_name := ""
	var wo_target_w := 0
	var wo_remaining_s := 0.0
	var wo_bias := 1.0
	var wo_free := false
	var wo_released := false
	if wo_running:
		wo_name = wplayer.workout.name
		wo_target_w = wplayer.target_watts()
		var wst := wplayer.state()
		wo_remaining_s = maxf(0.0, float(wst.get("remaining", 0.0)))
		wo_bias = wplayer.bias
		wo_free = bool(wst.get("free", false))
		wo_released = wplayer.released

	var markers := _collect_markers(game, route_obj, riding)
	var media := _collect_media(game)
	var ha := _collect_ha(game)
	var meeting := _collect_meeting(game)
	var online := _collect_online(game)

	return {
		riding = riding,
		paused = paused,
		waiting = waiting,
		lang = lang,
		units = units,
		power_w = roundi(power_w),
		ftp = ftp,
		zone = zone,
		cadence_rpm = roundi(cadence_rpm),
		hr_bpm = hr_bpm,
		speed_mps = snappedf(speed_mps, 0.01),
		grade_pct = snappedf(grade_pct, 0.1),
		elapsed_s = snappedf(elapsed_s, 0.1),
		distance_m = snappedf(maxf(0.0, dist_total - start_dist), 0.1),
		climbed_m = snappedf(climbed_m, 0.1),
		lap_dist_m = snappedf(lap_dist_m, 0.1),
		lap_index = lap_index,
		rider_x = snappedf(rider_x, 0.1),
		rider_z = snappedf(rider_z, 0.1),
		virtual_shifting = virtual_shifting,
		gear = gear,
		gear_count = gear_count,
		gear_detail = gear_detail,
		fan = fan,
		route_id = route_id,
		route_name = route_name,
		route_length_m = snappedf(route_length_m, 0.1),
		route_version = route_version,
		wo_running = wo_running,
		wo_name = wo_name,
		wo_target_w = wo_target_w,
		wo_remaining_s = snappedf(wo_remaining_s, 0.1),
		wo_bias = snappedf(wo_bias, 0.01),
		wo_free = wo_free,
		wo_released = wo_released,
		markers = markers,
		media = media,
		ha = ha,
		meeting = meeting,
		online = online,
	}


## Formats a RouteInfo into the JSON payload served on GET /api/route.
static func route_json(route: RouteInfo, version: int) -> Dictionary:
	if route == null:
		return {
			version = version,
			id = "",
			name = "",
			length_m = 0.0,
			climb_m = 0.0,
			plan = [],
			profile = [],
			profile_step_m = RouteInfo.PROFILE_STEP,
			segments = [],
		}
	var plan_arr: Array = []
	var gp := route.ground_plan()
	for i in gp.size():
		var pt := gp[i]
		plan_arr.append([snappedf(pt.x, 0.1), snappedf(pt.y, 0.1)])
	var prof_arr: Array = []
	for i in route.profile.size():
		prof_arr.append(snappedf(route.profile[i], 0.1))
	var seg_arr: Array = []
	for sg: Dictionary in route.segments:
		seg_arr.append({
			id = str(sg.get("id", "")),
			kind = str(sg.get("kind", "")),
			name = str(TranslationServer.translate(str(sg.get("name_key", "")))),
			a = snappedf(float(sg.get("a", 0.0)), 0.1),
			b = snappedf(float(sg.get("b", 0.0)), 0.1),
			grade = snappedf(float(sg.get("grade", 0.0)), 0.1),
		})
	return {
		version = version,
		id = route.id,
		name = str(TranslationServer.translate(route.name_key)),
		length_m = snappedf(route.length, 0.1),
		climb_m = snappedf(route.climb, 0.1),
		plan = plan_arr,
		profile = prof_arr,
		profile_step_m = RouteInfo.PROFILE_STEP,
		segments = seg_arr,
	}


static func _collect_markers(game: Node, route_obj: RouteInfo, riding: bool) -> Array:
	var out: Array = []
	if not riding or game == null or not (route_obj is Route):
		return out
	var r: Route = route_obj as Route
	var ghost: GhostRider = game.get("ghost")
	var lap_valid := bool(game.get("_lap_valid"))
	if ghost != null and lap_valid:
		var gp := r.position(ghost.lap_d)
		out.append({kind = "ghost", x = snappedf(gp.x, 0.1), z = snappedf(gp.z, 0.1), lap_d = snappedf(ghost.lap_d, 0.1)})
	var partner: PacePartner = game.get("partner")
	if partner != null:
		var on := partner.route      # may turn off before or after the player
		var pp := on.position(partner.distance)
		out.append({kind = "partner", x = snappedf(pp.x, 0.1), z = snappedf(pp.z, 0.1), lap_d = snappedf(on.lap_pos(partner.distance), 0.1)})
	var online: OnlineRide = game.get("online")
	if online != null and online.is_active() and online.remotes != null:
		for rem: RemoteRiders.Remote in online.remotes.riders.values():
			if rem.active:
				out.append({kind = "online", x = snappedf(rem.pos.x, 0.1), z = snappedf(rem.pos.z, 0.1), lap_d = snappedf(rem.d, 0.1)})
	return out


static func _collect_media(game: Node) -> Dictionary:
	var out := {available = false, active = false, playing = false, title = "", artist = ""}
	if game == null:
		return out
	var sys: SystemMedia = game.get("system_media")
	var pb: Dictionary = {}
	if sys != null and sys.is_available():
		out.available = true
		if bool(sys.playback.get("active", false)):
			pb = sys.playback
	if not pb.is_empty():
		out.active = bool(pb.get("active", false))
		out.playing = bool(pb.get("is_playing", false))
		if int(pb.get("volume", -1)) >= 0:
			out.volume = mini(int(pb.volume), 100)
		var trk: Variant = pb.get("track", {})
		if trk is Dictionary:
			out.title = str((trk as Dictionary).get("name", ""))
			out.artist = str((trk as Dictionary).get("artist", ""))
	return out


static func _collect_ha(game: Node) -> Dictionary:
	var out := {configured = false, connected = false, automations = []}
	if game == null:
		return out
	var ha: HaApi = game.get("ha_api")
	if ha == null:
		return out
	out.configured = ha.is_configured()
	out.connected = ha.connected
	var list: Array = []
	for a: Dictionary in ha.automations:
		list.append({
			id = str(a.get("entity_id", "")),
			name = str(a.get("name", "")),
			state = str(a.get("state", "off")),
		})
	out.automations = list
	return out


static func _collect_meeting(game: Node) -> Dictionary:
	var out := {connected = false, in_meeting = false, muted = false, video_on = false, screenshare_active = false}
	if game == null:
		return out
	var mc: MeetingControl = game.get("meeting_ctrl")
	if mc != null:
		out.connected = mc.is_connected_client()
		out.in_meeting = bool(mc.state.get("in_meeting", false))
		out.muted = bool(mc.state.get("muted", false))
		out.video_on = bool(mc.state.get("video_on", false))
	var hud: Node = game.get("hud")
	if hud != null:
		var ss: Variant = hud.get("screenshare_view")
		if ss != null and ss is Object:
			out.screenshare_active = bool((ss as Object).get("active"))
	return out


static func _collect_online(game: Node) -> Dictionary:
	var out := {active = false, rider_count = 0}
	if game == null:
		return out
	var online: OnlineRide = game.get("online")
	if online != null and online.status == OnlineRide.Status.ONLINE:
		out.active = true
		out.rider_count = online.rider_count()
	return out
