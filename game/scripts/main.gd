# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends Node3D
## Indora: the world, the ride and the menus.
##
## A normal start shows the home screen (first start: the rider setup). No world
## exists then: the map is built behind a loading screen when a ride starts, and
## kept for the next ride on it. Any command-line argument switches to test mode:
## simulator only, nothing saved, straight into a ride (or the menu given with
## --menu=home|firstrun|setup|options|customise|workouts|plans|progress|settings|profile|help|pause|results).
##   godot --path game -- --shot=C:/out.png --hour=19.5 --dist=1200 --cam=chase

const GAME_CAMS := ["chase", "close", "head", "cinematic"]
const DEBUG_CAMS := ["low", "wide", "side", "vista", "top", "shore", "herd", "flock", "road", "bike", "front", "rear", "hand", "handtop", "handin", "bars"]
const LOCKED_CAMS := ["bike", "front", "rear", "hand", "handtop", "handin", "bars", "head"]
const CINE_SHOTS := ["side", "roadside", "far_front", "vista", "heli", "low", "wide"]
const TOD_HOURS := [19.4, 7.5, 13.0, 16.5, 22.5, -1.0, -2.0]
const PARTNER_KIT := Color(0.12, 0.35, 0.85, 1.0)

## Menus that need no world (--menu=...).
const MAP_FREE_MENUS := ["home", "health", "firstrun", "setup", "options", "customise", "workouts", "plans", "progress", "settings", "profile", "help", "licenses", "devices", "gate", "join", "group", "preparing"]

enum State { HOME, RIDE }

var world := WorldGen.new()
var physics := RidePhysics.new()
var trainer: TrainerService
var sky: SkyRig
var weather: Weather
var hud: RideHud
var menu: MenuLayer
var touch: TouchControls       # the ride's buttons, on a phone only
var rider: RiderAvatar
var camera: Camera3D
var wildlife: Wildlife
var sound: SoundRig
var profile := RiderProfile.new()
var history := RideHistory.new()
var stats := RideStats.new()
var wplayer := WorkoutPlayer.new()
var routes: Array[Route] = []
var route: Route
var partner: PacePartner
var traffic: Traffic
var vehicles: VehicleTraffic
var dog_walkers: DogWalkers
var ghost: GhostRider
var online: OnlineRide            # riding with others (docs/PROTOCOL.md)
var online_api: OnlineApi
var system_media: SystemMedia     # built-in OS media controls (MPRIS / Windows SMTC / macOS)
var audio_out: AudioOutputControl # OS audio output device discovery & switching
var ha_api: HaApi                 # Home Assistant REST API (automations view/control)
var coach_ai: CoachAi             # optional local/cloud AI coach client
var coach: RideCoach              # in-ride coach & dramatic commentator
var ha_mqtt: HaMqtt               # Home Assistant MQTT auto-discovery telemetry stream
var meeting_ctrl: MeetingControl  # Microsoft Teams Local API / teams-for-linux D-Bus
var meeting_cal: MeetingCalendar  # Home Assistant calendar or ICS upcoming meetings
var companion_server: CompanionServer  # page for a phone on the same network (HTTP + WebSocket)
var _route_version := 0
var _meet_reminded := {}
var _meet_prev_active := false
var _meet_check_t := 0.0
var _route_index := 0             # route's index in routes (the protocol sends it)
var _online_t := 0.0
var state := State.RIDE
var ride_options := {route = "lake", laps = 0, tod = 0, partner = 0.0, ghost = true, bike = RidePhysics.BIKE_ROAD, vehicles = "light"}
var test_mode := false
## --sim: the normal game, but the simulator instead of the trainer, ridden with
## the keyboard (↑/↓ power, Shift for 50 W steps, Space to coast). For trying
## things out without riding: rides, FIT files, ghosts and the profile are not
## saved. Online rides work as usual.
var sim_mode := false
var recorder: RefCounted = null
var journal := RideJournal.new()   # the ride on disk, for after a crash
var _test_files := false           # --ridesdir: FIT files also from a test run
var _water_seed := 0               # the way taken on open water
var screenshots: RideScreenshots = RideScreenshots.new()
var rides_dir := OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("Indora").path_join("Rides")

var distance := 0.0
var ride_time := 0.0
var climbed := 0.0
var cam_name := "chase"
var laps: Array[float] = []      # lap times of this ride on the current route

var _wo_result := {}
var _erg_paused := false
var _panel_timer := 0.0
var _wo_done_age := 0.0
var _wo_prev_index := -1
var _wo_prev_remaining := 0.0
var _coach_override := ""
var _coach_was_passing := false
var _coach_step_t := 0.0
var _coach_step_ctx := {}
var _last_y := 0.0
var _cam_pos := Vector3.ZERO
var _cam_look := Vector3.ZERO
var _cam_heading := Vector3.FORWARD
var _cam_cut := false
var _prev_distance := 0.0
var _start_distance := 0.0
var _seq := 0
var _seq_step := 1
var _sample_timer := 0.0
var _paused := false
var _pause_erg := false
var _power_sum := 0.0
var _power_n := 0
var _rec_start_unix := 0.0
var _rec_clock := 0.0
var _shot_path := ""
var _shot_frames := 0
var _shot_at := 90                # frame the screenshot is taken at (--shotframe)
var _lane := 1.6
var _drift_t := 0.0     # the rider wanders a little within the lane
var _curv := 0.0        # road curvature at the rider, 1/m, + = right turn
var _debug_cam := -1
var _cine_i := 0
var _cine_t := 0.0
var _cine_anchor := Vector3.ZERO
# Laps, segments, records
var _lap_index := 0
var _lap_start := 0.0
var _lap_valid := true
var _prev_lap_pos := 0.0
var _seg_active := {}
var _seg_start := 0.0
var _seg_times := {}
var _route_laps := {}                # route id -> lap times of the routes left during the ride
var _ghost_rec := PackedFloat32Array()
var _ghost_laps := {}                # route id -> best lap recorded in this ride
var _ghost_best := 0.0
var _ghost_beaten := false
var _partner_time := 0.0
## The partner may take a turn before the player does or after them, or miss it.
enum PartnerOn { ROUTE, NEXT_ROUTE, LAST_ROUTE, ANOTHER }
var _partner_on := PartnerOn.ROUTE
var _turn_shift := 0.0               # what distances on the last route become on the next one
var _partner_turn_at := Vector3.INF  # where they turn round too, or are about to
var _partner_near := 0.0             # on another route than the player's: where that comes closest
var _partner_brakes := false          # to turn round
var _record_check := 2.0
var _announced := {}
var _unlocked: Array = []         # achievements of this ride so far: the secrets
var _drafting := 0.0
var _draft_source := ""          # "", "partner", "real", "npc", "vehicle"
var _draft_label := ""           # online rider name or i18n key for vehicle/rider
var _draft_boosted := false      # true when sustained real-rider follow boost is active
var _follow_real_t := 0.0        # 0..1 ramps up while riding in a real online rider's wake
var landmarks: Landmarks
var world_root: Node3D          # everything WorldBuilder made (rebuilt when the style changes)
var world_style := WorldStyle.VALLEY
var given_args := PackedStringArray()   # more arguments, from tests that run the game
var built_map := ""             # the map standing in world_root, ready to ride, "" = none yet
var home := HomeScene.new()
enum Wake { NOTHING, SCENERY, RIDE }
var _awake := Wake.RIDE
var _build: MapBuild            # the next map, in the making
var _dropped: Array[MapBuild] = []      # not wanted any more, still winding up
var _ride_steps: Array[Dictionary] = [] # what the standing map lacks for a ride
var _home_begun := false
var _home_frames := 0
var _warm_up := 4
var _veiled: Array[Node3D] = []         # parts of a new map that are not shown yet
var _hold_still := false        # --hometour: pictures of the home scene
var _loading: LoadingScreen
var _preparing: LoadingScreen           # in front of everything while shaders are made
var _menu_sound: AudioStreamPlayer
var _look_id := ""
var _look_d := 30.0
var _look_side := 0.7
var _look_h := 2.0
## The "photo" camera: where it stands and looks, [forward, right, up] metres from the rider.
var photo_at := Vector3(-8.0, -2.6, 2.6)
var photo_look := Vector3(30.0, 1.5, 1.6)
var photo_fov := 55.0
## Rides start standing: the bike, clock, partner and workout wait for the
## first pedal stroke (START_WATTS from the trainer).
const START_WATTS := 15.0
var lock_start := true
## A rider joining a group starts this far behind its host, metres.
const FAR_FROM_LEADER := 100.0     # m along the route: from here on "Ride with ..." is worth it
const JOIN_BEHIND := 6.0
var finish: FinishLine
var veloretro: Veloretro
var ride_effects: RideEffects
var water_routes: Array[Route] = []    # boats; apart from `routes`, which the server knows
var boat: BoatRide                   # the player's boat on a water route
var navigator := RideNavigator.new() # dynamic junction choices & smooth U-turns
var turn_arrows: TurnArrows          # 3D semi-transparent directional arrows at junctions
var _desired_speed := 0.0       # the speed the player's power gives with nobody in front
var _partner_user := VehicleTraffic.RoadUser.new()   # the pace partner as the other riders see them
var _rear_slip := 0.0           # rear-tyre yaw slip angle during fast turns / U-turns
var _nav_state := {}            # active maneuver frame from RideNavigator
var _debug_uturn_t := -1.0      # --uturn=<sec> debug trigger
var _debug_turn_idx := -1       # --turn=<idx> debug trigger
var _debug_retro_frame := -1    # --retroframe=<N> debug trigger (mid-ride toggle only)
var _lane_v := 0.0              # sideways speed of the change of line
var _turn := 0.0                # the bike pointing into it
var _swerve := 0.0
var _joining := false           # asking the server about a group
var _joined_group := false      # joined by code: catch up once at the start
var group_lead := GroupLead.new()
var _hold_waiting := 0.0        # seconds the server still hears "waiting" after a jump
var _waiting := false
var _ride_simulated := false     # the rider switched the simulator on during this ride: not saved
var _ride_rower := false         # a rowing machine drove this ride (exported as rowing in FIT)


func _ready() -> void:
	var t0 := Time.get_ticks_msec()
	print(AppVersion.log_line())
	# A phone has no command line. A debug build reads one from a file that only
	# `adb shell run-as` can write (docs/ANDROID.md).
	if OS.has_feature("android") and OS.is_debug_build() and FileAccess.file_exists("user://args.txt"):
		given_args.append_array(FileAccess.get_file_as_string("user://args.txt").strip_edges().split(" ", false))
	var args := _parse_args()
	test_mode = not args.is_empty()
	if test_mode:
		Settings.transient = true      # also for tests that pass given_args instead of a command line
	_fixed_scale = args.has("scale") or args.has("shot")
	Mobile.setup(get_tree(), str(args.get("mobile", "")))
	sim_mode = OS.get_cmdline_user_args().has("--sim")
	lock_start = not test_mode or args.has("lock")
	if args.has("lang"):
		TranslationServer.set_locale(str(args["lang"]))
	if args.has("server"):   # tests: an online server address for this run (never saved)
		Settings.online_server = str(args["server"])
		Settings.give_online_consent()
	elif test_mode:
		Settings.online_server = ""      # test runs stay off every server
	# Tests stay in the valley unless they ask for another map.
	var style := WorldStyle.valid(str(args.get("style", WorldStyle.VALLEY if test_mode else Settings.world_style)))
	_erosion = int(args.get("erosion", -1))
	var menu_only := not test_mode or str(args.get("menu", "")) in MAP_FREE_MENUS
	if not menu_only:
		_load_map(style)
	sky = SkyRig.new()
	sky.hour = float(args.get("hour", 19.4))
	add_child(sky)
	rider = RiderAvatar.new()
	rider.event_started.connect(_on_rider_event)
	var init_bike := RidePhysics.valid_bike(str(args.get("bike", RidePhysics.BIKE_ROAD if test_mode else Settings.bike_type)))
	rider.bike_type = init_bike
	ride_options.bike = init_bike
	physics.set_bike(init_bike)
	add_child(rider)
	turn_arrows = TurnArrows.new()
	turn_arrows.name = "TurnArrows"
	add_child(turn_arrows)
	if args.has("uturn"):
		_debug_uturn_t = float(args["uturn"])
	if args.has("turn"):
		_debug_turn_idx = int(args["turn"])
	if args.has("retroframe"):
		_debug_retro_frame = int(args["retroframe"])
	profile.transient = test_mode or sim_mode
	history.transient = test_mode or sim_mode
	journal.enabled = not (test_mode or sim_mode) or args.has("journal")
	journal.path = str(args.get("journal", RideJournal.PATH))
	if args.has("ridesdir"):
		rides_dir = str(args["ridesdir"])
		_test_files = true
	profile.load_profile()
	if not menu_only:
		_dress_world()
		_print_world(t0)
	if args.has("check"):
		_check_road(args)
		return
	if args.has("shot"):
		get_tree().create_timer(40.0).timeout.connect(get_tree().quit)
		get_window().mode = Window.MODE_WINDOWED
		var sz := str(args.get("size", "1920x1080")).split("x")
		get_window().size = Vector2i(int(sz[0]), int(sz[1]))

	if args.has("clouds"):
		sky.cloud_coverage = float(args["clouds"])
	if args.get("fog", "1") == "0":   # debug: look at the bare lighting
		sky.env.fog_enabled = false
		sky.env.volumetric_fog_enabled = false

	camera = Camera3D.new()
	camera.fov = 62.0
	camera.near = 0.1
	camera.far = 9000.0
	add_child(camera)
	home.visible = false
	add_child(home)
	camera.make_current()
	weather = Weather.new()
	weather.name = "Weather"
	weather.sky = sky
	weather.camera = camera
	add_child(weather)
	if args.has("weather"):   # debug: dry, haze, rain or after_rain, and it stays
		weather.force(str(args["weather"]))

	trainer = TrainerService.new()
	# Any test/screenshot argument keeps Bluetooth off: tests must never drive the real trainer.
	trainer.force_simulator = test_mode or sim_mode
	trainer.keyboard = sim_mode
	trainer.memory = Settings
	trainer.sim_power = float(args.get("power", 150.0))
	trainer.sim_hr = float(args.get("hr", 0.0))
	trainer.sim_max = float(args.get("simmax", 1e9))
	trainer.set_resistance_model(physics.crr, physics.wind_resistance_coefficient())
	trainer.virtual_shifting = Settings.virtual_shifting
	var init_gcfg := Settings.get_bike_gearing(init_bike)
	if args.has("vgear_preset"):
		init_gcfg.preset = VirtualGearing.valid_preset(str(args["vgear_preset"]))
		init_gcfg.gear = VirtualGearing.default_gear(init_gcfg)
		init_gcfg = Settings.set_bike_gearing(init_bike, init_gcfg)
	trainer.gearing_config = init_gcfg
	trainer.virtual_gear = VirtualGearing.clamp_gear(int(init_gcfg.gear), init_gcfg)
	trainer.swap_shifters = Settings.swap_shifters
	trainer.set_fan_config(Settings.fan_config)
	if args.has("vshift"):
		trainer.virtual_shifting = str(args["vshift"]) != "0"
	if args.has("gear"):
		trainer.virtual_gear = VirtualGearing.clamp_gear(int(args["gear"]), init_gcfg)
	add_child(trainer)
	get_tree().on_request_permissions_result.connect(func(_permission: String, _granted: bool) -> void: trainer.rescan())
	if args.has("nosim"):        # debug: look at the menus and the ride without a trainer (off: Bluetooth is off, denied: not allowed)
		trainer.bluetooth_ok = str(args["nosim"]) not in ["off", "denied"]
		trainer.bluetooth_allowed = str(args["nosim"]) != "denied"
		trainer.set_simulator(false)
		trainer.simulated = false
	if args.has("demodevices"):  # debug: a filled Devices page without Bluetooth
		trainer.demo_devices()
	_make_hud()
	veloretro = Veloretro.new()
	veloretro.name = "Veloretro"
	add_child(veloretro)
	_coach_override = CoachLines.valid(str(args.get("coach", ""))) if args.has("coach") else ""
	coach_ai = CoachAi.new()
	coach_ai.name = "CoachAi"
	coach_ai.transient = test_mode or sim_mode
	coach_ai.base_url = Settings.coach_ai_url
	coach_ai.model = Settings.coach_ai_model
	coach_ai.no_token_cap = Settings.coach_ai_no_token_cap
	coach_ai.match_builtin_style = Settings.coach_ai_match_style
	coach_ai.custom_prompt = Settings.coach_ai_custom_prompt
	coach_ai.custom_headers = Settings.coach_ai_headers
	add_child(coach_ai)
	coach = RideCoach.new()
	coach.name = "RideCoach"
	coach.ai = coach_ai
	coach.sync_from_settings(_coach_override)
	coach.line_spoken.connect(func(payload: Dictionary) -> void:
		if hud != null:
			hud.show_coach_line(payload))
	add_child(coach)
	trainer.shifter_status_changed.connect(_on_shifter_status)
	trainer.gear_changed.connect(_on_gear_changed)
	trainer.shifter_action.connect(_on_shifter_action)
	trainer.fan_changed.connect(_on_fan_changed)
	menu = MenuLayer.new()
	menu.game = self
	add_child(menu)
	if Mobile.active:
		touch = TouchControls.new(self)
		add_child(touch)
		if str(args.get("keys", "0")) == "1":
			touch.pin_keys()
	menu.emptied.connect(_on_menu_emptied)

	if args.has("history"):           # tests: a prepared history file
		history.path = str(args["history"])
	if not test_mode or args.has("history"):
		history.load_history()
	if args.has("ftp"):
		profile.ftp = int(args["ftp"])
	if args.has("maxhr"):
		profile.max_hr = int(args["maxhr"])
	if args.has("kit"):
		profile.kit = clampi(int(args["kit"]), 0, RiderProfile.KIT_COLORS.size() - 1)
		profile.jersey_color = RiderProfile.kit_color(profile.kit)
	if args.has("rider"):
		profile.figure = 1 if args["rider"] == "female" else 0
	if args.has("weight"):
		profile.weight = float(args["weight"])
	apply_profile()
	if args.has("look"):
		_look_id = str(args["look"])
		_look_d = float(args.get("lookd", 30.0))
		_look_side = float(args.get("lookside", 0.7))
		_look_h = float(args.get("lookh", 2.0))
	# Debug: a free camera (--cam=photo), "forward,right,up" metres from the rider.
	for key: String in ["photoat", "photolook"]:
		var v := str(args.get(key, "")).split_floats(",", false)
		if v.size() == 3:
			set("photo_at" if key == "photoat" else "photo_look", Vector3(v[0], v[1], v[2]))
	photo_fov = float(args.get("fov", photo_fov))
	if args.has("quality"):
		Settings.quality = int(args["quality"])
		Settings.render_scale = float(Quality.preset(Settings.quality).scale)
	if args.has("scale"):
		Settings.render_scale = float(args["scale"])
	apply_quality()
	for feature: String in str(args.get("off", "")).split(",", false):   # debug: cost of single features
		match feature:
			"vfog": sky.env.volumetric_fog_enabled = false
			"fog": sky.env.fog_enabled = false
			"ssao": sky.env.ssao_enabled = false
			"shadows": sky.sun.shadow_enabled = false
			"treeshadows": _shadows_off("Trees")
			"rockshadows": _shadows_off("Rocks")
			"undershadows": _shadows_off("Undergrowth")
			"trailshadows": _shadows_off("Trails")
			"terrainshadows": _shadows_off("Terrain")
			"clouds": sky.sky_mat.set_shader_parameter("cloud_steps", 4)
			"grass": world_root.get_node("GrassField").visible = false
			"trees": world_root.get_node("Trees").visible = false
			"rocks": world_root.get_node("Rocks").visible = false
			"fsr": get_viewport().scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
			"glow": sky.env.glow_enabled = false
			"ssr": sky.env.ssr_enabled = false
			"ssil": sky.env.ssil_enabled = false
			"grade": sky.env.adjustment_color_correction = null
			"undergrowth": world_root.get_node("Undergrowth").visible = false
			"herbs": world_root.get_node("Herbs").visible = false
			"treeshadows", "rockshadows", "undershadows", "trailshadows":
				var part: String = {treeshadows = "Trees", rockshadows = "Rocks", undershadows = "Undergrowth", trailshadows = "Trails"}[feature]
				for c in world_root.get_node(part).get_children():
					var gi := c as GeometryInstance3D
					if gi and gi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
						gi.visible = false
					elif gi:
						gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			"cloth": RiderAvatar.cloth_on = false
			"probe": world_root.find_child("LakeReflection", true, false).visible = false
	if not test_mode:
		Settings.apply_display()
	trainer.difficulty = Settings.difficulty
	wplayer.finished.connect(_on_workout_finished)
	_setup_online()
	if not Mobile.active:       # music and meetings are for the phone in the ride, which a phone does not bring out
		_setup_music()
	_setup_home_assistant()
	if not Mobile.active:
		_setup_meetings()
	_setup_companion(args)
	if args.has("shot"):
		_shot_path = str(args["shot"])
		_shot_at = int(args.get("shotframe", 90))
		_seq = int(args.get("seq", 0))
		_seq_step = int(args.get("seqstep", 1))
	rider.set_tablet_visible(Settings.screenshare_tablet or str(args.get("tablet", "0")) == "1")
	if menu_only:
		_start_in_menu(style, args)
		return

	landmarks.update(float(args.get("egg_t", 0.0)), Vector3.INF, 0.0)
	ride_options.world = world_style
	ride_options.route = str(args.get("route", ride_options.route))
	ride_options.partner = float(args.get("partner", 0.0))
	ride_options.ghost = args.has("ghost")
	ride_options.laps = int(args.get("laps", 0))
	ride_options.boat = RidePhysics.valid_boat(str(args.get("boat", Settings.boat_type)))
	route = _find_route(ride_options.route)
	_notify_route_changed()
	physics.set_bike(str(ride_options.get("bike", RidePhysics.BIKE_ROAD)), route.surface_at(float(args.get("dist", 0.0))))
	trainer.set_resistance_model(physics.crr, physics.wind_resistance_coefficient())
	_reset_ride_data()
	distance = float(args.get("dist", 0.0))
	_prev_distance = distance
	_start_distance = distance
	_lap_index = route.lap_index(distance)
	_lap_valid = route.lap_pos(distance) < 1.0
	_prev_lap_pos = route.lap_pos(distance)
	cam_name = str(args.get("cam", "chase"))
	physics.speed = 0.0
	_last_y = route.height(distance)
	var init_vehicles := VehicleTraffic.valid_level(str(args.get("vehicles", Settings.vehicle_traffic if args.has("menu") else "off")))
	ride_options.vehicles = init_vehicles
	_board()
	if not route.is_water():
		_make_road_users(int(args.get("traffic", Quality.preset(Settings.quality).riders)), init_vehicles)
	if args.has("spawn_vehicle") and vehicles:
		for spec: String in str(args["spawn_vehicle"]).split(",", false):
			var parts := spec.split(":")
			var vk := parts[0]
			var voff := float(parts[1]) if parts.size() > 1 else -18.0
			var vdir := float(parts[2]) if parts.size() > 2 else 1.0
			vehicles.spawn_debug(vk, voff, vdir)
	if args.has("walkers") and dog_walkers:
		dog_walkers.setup(route, distance)
	elif dog_walkers:
		dog_walkers.put_player(route, distance)
	if args.has("spawn_walker") and dog_walkers:
		for spec: String in str(args["spawn_walker"]).split(",", false):
			var parts := spec.split(":")
			var pers := parts[0]
			var woff := float(parts[1]) if parts.size() > 1 else 14.0
			var wdir := float(parts[2]) if parts.size() > 2 else -1.0
			dog_walkers.spawn_debug(pers, woff, wdir)
	if hud.ride_phone != null:      # a phone has no in-ride phone: these flags are for a PC
		if args.has("phone_demo"):
			hud.ride_phone.enable_demo_mode(str(args.get("phone", "0")) == "1")
		elif str(args.get("phone", "0")) == "1":
			hud.ride_phone.open_phone()
			rider.debug_event("phone", 1.0)
		if args.has("phone_demo") and str(args.get("phone", "0")) == "1":
			rider.debug_event("phone", 1.0)
		if str(args.get("phone_app", "")).to_lower() in ["ha", "home", "homeassistant"]:
			hud.ride_phone.select_app(1)
		elif str(args.get("phone_app", "")).to_lower() in ["meet", "teams", "meetings"]:
			hud.ride_phone.select_app(2)
		if args.has("phone_tab"):
			var pt := str(args["phone_tab"]).to_lower()
			var tab_map := {"now": RidePhone.TAB_NOW, "devices": RidePhone.TAB_DEVICES}
			var tab_idx := int(tab_map[pt]) if tab_map.has(pt) else int(pt)
			hud.ride_phone.select_music_tab(tab_idx)
		if args.has("meet_demo"):
			var md := str(args["meet_demo"]).to_lower()
			hud.ride_phone.enable_demo_mode(str(args.get("phone", "0")) == "1")
			meeting_ctrl.set_demo_meeting(md in ["call", "in_call", "1", "true"], true, false, false)
			if str(args.get("phone", "0")) == "1":
				rider.debug_event("phone", 1.0)
	if str(args.get("screenshare_demo", "0")) == "1":
		hud.screenshare_view.start_demo(960, 540)
	if args.has("screenshare_size"):
		hud.screenshare_view.set_size_index(int(args["screenshare_size"]))
	if args.has("shot"):
		if not args.has("power"):
			trainer.sim_power = 0.0
		physics.speed = float(args.get("speed", 0.0))
		hud.visible = args.get("hud", "1") == "1"
	state = State.RIDE
	_setup_companions(ride_options)
	_place_finish()
	if ride_effects != null:
		ride_effects.reset()      # before --simulate rides ahead: a lap crossed on the way needs the line
	_setup_training(args)
	if args.has("online"):   # ride online against a (local) server: --online=URL [--group=new|CODE]
		Settings.online_server = str(args["online"])
		Settings.give_online_consent()
		var g := str(args.get("group", ""))
		_route_index = maxi(0, routes.find(route))
		_start_online({online = "join" if g not in ["", "new"] else ("new" if g == "new" else "public"), group = g})
	_show_online_status()
	_waiting = lock_start   # only with --lock: test runs roll straight away
	hud.set_waiting(_waiting)
	if args.has("event"):   # debug: rider body language ("drink", "situp", "stretch", "stand")
		rider.debug_event(str(args["event"]), float(args.get("evt", 0.0)))
	if args.has("coach_line"):
		if not coach.is_active():
			coach.sync_from_settings(CoachLines.COMMENTATOR)
		var cctx := _coach_context()
		if float(cctx.get("power_w", 0.0)) <= 0.0 and trainer.sim_power > 0.0:
			cctx["power_w"] = trainer.sim_power
		coach.trigger(str(args["coach_line"]), cctx, true)
	if args.has("menu"):
		_open_test_menu.call_deferred(str(args["menu"]), args)
	_snap_camera()
	if args.has("fittest"):
		set_process(false)
		set_physics_process(false)
		var steps := int(float(args["fittest"]) * 60.0)
		for i in steps:
			_physics_process(1.0 / 60.0)
		print("fittest: ", ride_line(), " samples=", recorder.sample_count())
		recorder.set_map(world_style)
		recorder.set_sport("rowing" if _ride_rower else "cycling")
		recorder.set_utc_offset(int(Time.get_time_zone_from_system().get("bias", 0)) * 60)
		print("fittest save: '", recorder.save_fit(str(args.get("out", ""))), "'")
		get_tree().quit()
		return
	if args.has("perf"):
		# Ride for N seconds at 1920x1080 and report frame times (simulator only).
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(1920, 1080)
		physics.speed = 9.0
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
		_perf_run(float(args["perf"]))
	if args.has("tour"):   # a list of pictures in one run (tools/photo_tour.gd)
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(1920, 1080)
		load("res://tools/photo_tour.gd").run(self, str(args["tour"]), str(args.get("tourdir", "user://tour")))
	if args.has("audiorec"):
		_record_audio(str(args["audiorec"]), float(args.get("audiot", 20.0)), args)
	if args.has("camtest"):
		_camera_test(float(args["camtest"]))
		set_process(false)
		set_physics_process(false)
		get_tree().quit()


## The normal start, and the tests of menus that need no world.
func _start_in_menu(style: String, args: Dictionary) -> void:
	var info := RouteCatalog.find(str(args.get("route", Settings.ride_route)))
	if info == null or info.map != style:
		info = _known_route(style)
	ride_options.merge({route = info.id, world = style, vehicles = Settings.vehicle_traffic, laps = Settings.ride_laps,
		tod = Settings.ride_tod, partner = Settings.ride_partner, ghost = Settings.ride_ghost}, true)
	_notify_route_changed()
	if args.has("menu"):
		_open_test_menu(str(args["menu"]), args)
	else:
		_enter_home(not profile.exists)
	_offer_recovery()
	if not args.has("menu") and not test_mode:     # tests start without the notice
		menu.open(HealthNoticeScreen.new())        # over the recovery, so it comes first
	if args.has("hometour"):
		_hold_still = true
		load("res://tools/photo_tour.gd").run_home(self, str(args["hometour"]), str(args.get("tourdir", "user://tour")))
	if args.has("stalls"):
		var log_node: Node = load("res://tools/stall_log.gd").new()
		log_node.main = self
		log_node.steps = str(args.stalls).split(",")
		add_child(log_node)
	if (not test_mode or args.has("stalls")) and not Settings.shaders_ready.has(Quality.shader_set(Settings.quality)):
		_warm_up = 0
		_prepare_graphics()
	if args.has("go"):       # tests: the way into the ride, with the loading screen, after N seconds
		await get_tree().create_timer(float(args["go"])).timeout
		start_ride(ride_options)


## The route last ridden on a map, or its first one.
func _known_route(style: String) -> RouteInfo:
	var r := RouteCatalog.find(str(Settings.map_routes.get(style, "")))
	return r if r and r.map == style else RouteCatalog.bases(style)[0]


## A route of the standing map by its id, on the road or on the water.
func _find_route(route_id: String) -> Route:
	for r in water_routes:
		if r.id == route_id:
			return r
	return Route.find(routes, route_id)


func _water_world() -> WaterWorld:
	return world_root.get_node_or_null("WaterWorld") as WaterWorld if world_root else null


func _grade(d: float) -> float:
	return 0.0 if route.is_water() else route.grade(d)


## Metres a second past the land: on a river the current adds to the paddling.
func _ground_speed() -> float:
	return physics.speed + ((route as WaterRoute).current_at(distance) if route.is_water() else 0.0)


## Rider or boat, as the route asks. Called once the world and route stand.
func _board() -> void:
	_unboard()
	var water := route.is_water()
	if water:
		physics.set_boat(str(ride_options.get("boat", Settings.boat_type)))
		boat = BoatRide.new()
		add_child(boat)
		boat.setup(physics.boat, RiderProfile.PERSONS[profile.figure], profile.jersey_color)
		rider.visible = false
		_lane = 0.0
		_lane_v = 0.0
		_turn = 0.0
		_swerve = 0.0
		for n: Node in [traffic, vehicles, dog_walkers]:      # nobody drives on the lake
			if n:
				n.queue_free()
		traffic = null
		vehicles = null
		dog_walkers = null
	if hud.ride_phone != null:
		hud.ride_phone.waterproof = water
	var scene := _water_world()
	if scene:
		scene.player = boat.avatar if boat else null
		scene.set_shore_riders(water)


func _unboard() -> void:
	if boat:
		boat.queue_free()
		boat = null
		_lane = 1.6
	if rider:
		rider.visible = true
	if hud and hud.ride_phone:
		hud.ride_phone.waterproof = false
	var scene := _water_world()
	if scene:
		scene.player = null
		scene.set_shore_riders(false)


## The route the next ride will take (menus).
func chosen_route() -> RouteInfo:
	var r := RouteCatalog.find(str(ride_options.get("route", "")))
	return r if r else _known_route(Settings.world_style)


func _print_world(t0: int) -> void:
	var max_up := 0.0
	var max_down := 0.0
	var s := 0.0
	while s < world.road_length:
		var g := world.grade_at(s)
		max_up = maxf(max_up, g)
		max_down = minf(max_down, g)
		s += 10.0
	print("World built in %d ms, road %.2f km, grades %.1f%% / %.1f%%" % [Time.get_ticks_msec() - t0, world.road_length / 1000.0, max_up, max_down])
	for site in world.sites:
		print("site %s at (%.0f, %.0f, %.0f), road s=%.0f" % [site.kind, site.pos.x, site.pos.y, site.pos.z, world.road_curve.get_closest_offset(site.pos)])
	for r in routes:
		for sg in r.segments:
			print("route %s segment %s %.0f-%.0f m, %.1f %%" % [r.id, sg.kind, sg.a, sg.b, sg.grade])


func _parse_args() -> Dictionary:
	var out := {}
	for a in OS.get_cmdline_user_args() + given_args:
		if a.begins_with("--") and a.contains("="):
			var kv := a.substr(2).split("=", true, 1)
			out[kv[0]] = kv[1]
	return out


func _check_road(args: Dictionary) -> void:
	var rp := world.road_points
	var worst := 0.0
	var worst_k := 0
	for k in rp.size():
		var a := rp[k]
		var b := rp[(k + 1) % rp.size()]
		var g := (b.y - a.y) / maxf(Vector2(b.x - a.x, b.z - a.z).length(), 0.01) * 100.0
		if absf(g) > absf(worst):
			worst = g
			worst_k = k
	print("point grade max %.1f%% at %d %s -> %s" % [worst, worst_k, rp[worst_k], rp[(worst_k + 1) % rp.size()]])
	if args.has("dump"):
		var fa := FileAccess.open(args["dump"], FileAccess.WRITE)
		fa.store_buffer(world.heights.to_byte_array())
		fa.close()
	set_process(false)
	set_physics_process(false)
	get_tree().quit()


# --- Maps ------------------------------------------------------------------------

var _erosion := -1


## Generates the land, roads and routes of a map at once (tests).
func _load_map(style: String) -> void:
	var t0 := Time.get_ticks_msec()
	_build = MapBuild.new(style, _erosion)
	_build.make_land()
	world = _build.gen
	routes = _build.routes
	water_routes = WaterRoute.all_of(world)
	navigator.build(world, routes)
	print("Map %s generated in %d ms, %d roads, %d routes" % [style, Time.get_ticks_msec() - t0, world.roads.size(), routes.size()])


## Dresses that map: terrain, trees, buildings, animals, landmarks and ambience.
func _dress_world() -> void:
	var t0 := Time.get_ticks_msec()
	_build.make_scenery()
	_stand(_build)
	for s: Dictionary in _ride_steps:
		(s.run as Callable).call()
	print("World dressed as %s in %d ms" % [world_style, Time.get_ticks_msec() - t0])


## The land and the scenery of a map, made on another thread: the ones already
## in the making, or new ones.
func _order_map(style: String) -> MapBuild:
	if _build and _build.style != style:
		_build.cancel()
		_dropped.append(_build)
		_build = null
	if _build == null:
		_build = MapBuild.new(style, _erosion)
		_build.start()
	return _build


## The map whose scenery is standing, "" = none yet. (built_map: ready to ride.)
func _standing() -> String:
	return world_style if world_root else ""


## Puts a finished map in the place of the old one.
func _stand(b: MapBuild) -> void:
	_clear_world()
	_build = null
	world = b.gen
	routes = b.routes
	water_routes = WaterRoute.all_of(world)
	navigator.build(world, routes)
	world_style = b.style
	world_root = b.root
	b.builder.share()
	sky.set_style(world_style)
	for n: String in ["FantasyRealm", "VolcanoDress"]:
		if world_root.has_node(n):
			world_root.get_node(n).set("sky", sky)
	add_child(world_root)
	move_child(world_root, 0)
	_ride_steps = b.rest + _steps_for_ride(b.builder)
	apply_quality()


func _clear_world() -> void:
	_veiled.clear()
	built_map = ""
	for n: Node in [world_root, wildlife, landmarks, sound]:
		if n:
			n.free()
	world_root = null
	wildlife = null
	landmarks = null
	sound = null
	_ride_steps = []


## What a ride needs beyond the scenery (see WorldBuilder.steps).
func _steps_for_ride(builder: WorldBuilder) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	out.append({text = "LOAD_ANIMALS", ms = 130, run = func() -> void:
		wildlife = Wildlife.new()
		wildlife.style = world_style
		add_child(wildlife)
		wildlife.setup(world, rider)})
	out.append({text = "LOAD_LANDMARKS", ms = 600, run = func() -> void:
		landmarks = Landmarks.new()
		landmarks.name = "Landmarks"
		landmarks.style = world_style
		add_child(landmarks)
		landmarks.setup(world, profile.rider_name)})
	out.append({text = "LOAD_CLIFFS", ms = 1000, run = func() -> void: builder.build_cliffs(world_root)})
	out.append({text = "LOAD_SOUNDS", ms = 60, run = func() -> void:
		sound = SoundRig.new()
		sound.style = world_style
		add_child(sound)
		sound.setup(world, rider, wildlife, sky)
		built_map = world_style
		_ride_steps = []})
	return out


## Builds a map behind the loading screen: land and scenery on another thread
## (unless the home screen has them already), the rest in pieces between frames.
func _build_world(style: String) -> void:
	var t0 := Time.get_ticks_msec()
	var done := 0.0
	if _standing() != style:
		var b := _order_map(style)
		while not b.is_done():
			b.help(8.0)
			done = 0.68 * b.progress()
			_loading.step(b.doing, done)
			await get_tree().process_frame
		_stand(b)
	var total := 0.0
	for s: Dictionary in _ride_steps:
		total += float(s.ms)
	var each := (0.96 - done) / total
	for s: Dictionary in _ride_steps:
		_loading.step(s.text, done)
		await get_tree().process_frame
		(s.run as Callable).call()
		done += float(s.ms) * each
	landmarks.update(0.0, Vector3.INF, 0.0)
	apply_quality()
	print("Map %s built in %d ms" % [style, Time.get_ticks_msec() - t0])


func is_loading() -> bool:
	return _loading != null or _preparing != null or _joining


## Other riders, motor traffic and dog walkers of the current route.
func _make_road_users(riders: int, level: String) -> void:
	traffic = Traffic.new()
	traffic.name = "Traffic"
	add_child(traffic)
	traffic.setup(route, riders, distance)
	vehicles = VehicleTraffic.new()
	vehicles.name = "VehicleTraffic"
	add_child(vehicles)
	vehicles.setup(route, level, distance)
	dog_walkers = DogWalkers.new()
	dog_walkers.name = "DogWalkers"
	add_child(dog_walkers)


## How much of the world is drawn, moves and sounds: nothing behind most menus,
## the scenery behind the home screen, everything on a ride.
func _wake(what: Wake) -> void:
	_awake = what
	if what != Wake.SCENERY:
		while not _unveil():
			pass
	get_viewport().disable_3d = what == Wake.NOTHING
	for n: Node in [sky, rider, world_root, wildlife, landmarks]:
		if n:
			n.process_mode = Node.PROCESS_MODE_INHERIT if what != Wake.NOTHING else Node.PROCESS_MODE_DISABLED
	for n: Node in [sound, traffic, vehicles, dog_walkers, turn_arrows, ride_effects]:
		if n:
			n.process_mode = Node.PROCESS_MODE_INHERIT if what == Wake.RIDE else Node.PROCESS_MODE_DISABLED
			if n is Node3D:
				(n as Node3D).visible = what == Wake.RIDE
	home.visible = what == Wake.SCENERY
	if what == Wake.SCENERY:
		home.camera.make_current()
	elif what == Wake.RIDE:
		camera.make_current()


const FIRST_LOOK := 14       # frames drawn behind the still picture before it clears up


## Shows a new map piece by piece, behind the still picture: the graphics card
## needs a moment for everything it draws for the first time, and all at once
## the menu would freeze for over a second. True when everything is shown.
func _unveil() -> bool:
	if _veiled.is_empty():
		return true
	(_veiled.pop_front() as Node3D).visible = true
	return false


## Behind the home screen the chosen map comes alive: its scenery is made in the
## background, then the still picture fades into it (see HomeScene).
func _home_frame(delta: float) -> void:
	_dropped = _dropped.filter(func(b: MapBuild) -> bool: return not b.dispose())
	if is_loading():
		return
	if _warm_up > 0:         # the first 3D pictures ever take a second: best right at the start
		_warm_up -= 1
		_wake(Wake.SCENERY if _warm_up > 0 else Wake.NOTHING)
		return
	if _build:
		_build.help(4.0)
		if _build.is_done():
			_stand(_build)
			_home_begun = false
			for n: Node in world_root.get_children():
				if n is Node3D and (n as Node3D).visible:
					(n as Node3D).visible = false
					_veiled.append(n)
	var map := chosen_route().map
	var at_home := menu.backdrop.is_sharp()
	if at_home and _standing() != map:
		_order_map(map)
	var live := at_home and _standing() == map
	if live and not _home_begun:
		home.begin(map, world, routes, rider)
		sky.auto_advance = false
		sky.hour = home.hour
		_home_begun = true
		_home_frames = 0
	if live and _awake == Wake.NOTHING:
		_wake(Wake.SCENERY)
		_home_frames = mini(_home_frames, FIRST_LOOK - 4)
	if live and _unveil():
		_home_frames += 1
	menu.backdrop.set_live(live and _home_frames > FIRST_LOOK)
	if menu.backdrop.live > 0.0:
		if not _hold_still:
			home.advance(delta)
	elif not live and _awake != Wake.NOTHING:
		_wake(Wake.NOTHING)


func _exit_tree() -> void:
	if companion_server != null:
		companion_server.stop()
	if _build:
		_dropped.append(_build)
	for b in _dropped:
		b.dispose(true)


## Another graphics preset. Between Low and the others every shader changes.
func set_quality(q: int) -> void:
	var other := Quality.is_lean(q) != Quality.is_lean(Settings.quality)
	Settings.quality = q
	Settings.render_scale = float(Quality.preset(q).scale)
	if other:
		await _prepare_graphics(apply_quality)
	else:
		apply_quality()


## Draws the first pictures with new shaders behind a loading screen. Making them
## holds up the whole game (from Low to Medium 10 s were measured), and only once:
## later they come from Godot's cache.
func _prepare_graphics(change := Callable()) -> void:
	var needs := Quality.shader_set(Settings.quality)
	_preparing = LoadingScreen.new(chosen_route(), true, not Settings.shaders_ready.has(needs))
	add_child(_preparing)
	for i in 3:              # it has to be on the screen before everything stops
		await get_tree().process_frame
	if change.is_valid():
		change.call()
	var was := _awake
	if was == Wake.NOTHING:  # behind the menus nothing is drawn, and the wait would come later
		_wake(Wake.SCENERY)
	while not _unveil():
		pass
	await _first_pictures(4)
	if was == Wake.NOTHING:
		_wake(was)
	Settings.add_shaders_ready(needs)
	_preparing.finish()
	_preparing = null


## Waits for `least` pictures and until nothing new was drawn for a few of them.
func _first_pictures(least: int) -> void:
	var made := -1
	var quiet := 0
	for i in 60:
		await get_tree().process_frame
		var now := Quality.pipelines_made()
		quiet = quiet + 1 if now == made else 0
		made = now
		if i + 1 >= least and quiet >= 3:
			return


## Birds, very quietly, behind the menus.
func _play_menu_sound(on: bool) -> void:
	if _menu_sound == null:
		_menu_sound = AudioStreamPlayer.new()
		_menu_sound.bus = "Ambience"
		_menu_sound.volume_db = -40.0
		var ogg := (load("res://assets/audio/amb_birds_morning.ogg") as AudioStreamOggVorbis).duplicate() as AudioStreamOggVorbis
		ogg.loop = true
		_menu_sound.stream = ogg
		add_child(_menu_sound)
	if on and not _menu_sound.playing:
		_menu_sound.play()
	var tw := create_tween()
	tw.tween_property(_menu_sound, "volume_db", -13.0 if on else -60.0, 1.5)
	if not on:
		tw.tween_callback(_menu_sound.stop)


# --- App flow ---------------------------------------------------------------------

func _enter_home(first_run: bool) -> void:
	state = State.HOME
	_show_online_status()
	_paused = false
	hud.visible = false
	if veloretro != null:
		veloretro.deactivate(true)
	_home_begun = false
	_wake(Wake.NOTHING)
	_play_menu_sound(true)
	if first_run:
		var p := ProfileScreen.new()
		p.first_run = true
		menu.reset(p)
	else:
		menu.reset(HomeScreen.new())


func _open_test_menu(which: String, args: Dictionary) -> void:
	var tab := int(args.get("tab", 0))
	if which in ["pause", "change_route"]:
		open_pause()
		if which == "change_route":
			(menu.top() as PauseScreen).change_route()
		if str(args.get("companion_modal", "0")) == "1":
			menu.open(CompanionPairModal.new())
		return
	if which == "results":
		var res := finish_ride(true)
		if coach != null and coach.is_active():
			res["coach_review"] = coach.finish_review(coach_summary_context(res))
		var r := ResultsScreen.new()
		r.result = res
		menu.reset(r)
		return
	_enter_home(which == "firstrun")
	if which == "health":
		menu.open(HealthNoticeScreen.new())
	elif which == "consent":
		Settings.online_consent = {}
		with_online_consent(func() -> void: pass, func() -> void: pass)
	elif which in ["setup", "options"]:
		menu.go("ride")
		if which == "options":
			var sheet := RideOptionsScreen.new()
			if Mobile.active:      # on a PC the page itself has these rows
				sheet.setup = menu.top() as RideSetupScreen
			menu.open(sheet)
	elif which in ["workouts", "plans"]:
		menu.go("workouts")
		(menu.top() as WorkoutScreen).show_tab(1 if which == "plans" else 0)
	elif which in ["progress", "settings"]:
		var page: MenuScreen = ProgressScreen.new() if which == "progress" else SettingsScreen.new()
		page.set("start_tab", tab)
		menu.open(page)
	elif which == "profile":
		menu.go("profile")
	elif which == "customise":
		_enter_home(false)
		var custom := RiderCustomiseScreen.new()
		custom.start_tab = tab
		menu.open(custom)
	elif which == "devices":
		menu.go("devices")
	elif which == "join":          # join a group by its code: --server=URL --group=CODE
		ride_options.merge({online = "join", group = str(args.get("group", ""))}, true)
		start_ride(ride_options)
	elif which in ["group", "group_route"]:         # riding together, the choice of its route: --server=URL
		menu.go("together")
		if which == "group_route":
			(menu.top() as GroupRideScreen).choose_route()
	elif which == "gate":          # a ride started without a trainer
		menu.go("ride")
		start_ride(ride_options)
	elif which == "preparing":        # the page while shaders are made, for pictures
		_preparing = LoadingScreen.new(chosen_route(), true, true)
		add_child(_preparing)
	elif which == "help":
		menu.open(HelpScreen.new())
	elif which == "licenses":
		menu.open(LicensesScreen.new())


func is_riding() -> bool:
	return state == State.RIDE


func go_home() -> void:
	journal.close()      # a ride left on purpose is not recovered
	online.stop()
	if ride_options.get("group_once", false):      # "Start" is a ride on your own again
		ride_options.erase("online")
		ride_options.erase("group_once")
	if hud and hud.ride_phone:
		hud.ride_phone.close_phone()
	if hud and hud.screenshare_view:
		hud.screenshare_view.stop_capture()
	if veloretro != null:
		veloretro.deactivate(true)
	if rider:
		rider.set_phone_open(false)
	if ride_effects != null:
		ride_effects.reset()
	trainer.set_erg(false)
	_remove_companions()
	_reset_ride_data()
	_unboard()
	_enter_home(false)


func quit_game() -> void:
	if state == State.RIDE:
		_write_journal()
	online.stop()
	if ha_mqtt != null:
		ha_mqtt.stop()
	if companion_server != null:
		companion_server.stop()
	Settings.save_settings()
	get_tree().quit()


## Starts a ride from the menus (optionally with a workout). Builds the map of
## the route first when another one, or none, is standing.
func start_ride(opts: Dictionary, workout: Workout = null, ftp := 0) -> void:
	if is_loading():
		return
	if not opts.has("resume") and _offer_recovery():     # a new ride would overwrite the old one
		return
	if not trainer.ready_to_ride():      # no trainer: connect one, or choose the simulator
		var devices := DevicesScreen.new()
		devices.ride = {opts = opts, workout = workout, ftp = ftp}
		menu.open(devices)
		return
	if _goes_online(opts) and not Settings.online_consented():
		# The group page is about riding together, so there "alone" is no answer.
		with_online_consent(start_ride.bind(opts, workout, ftp), Callable() if opts.get("group_once", false) else func() -> void:
			opts.online = "off"
			start_ride(opts, workout, ftp))
		return
	var before := ride_options
	ride_options = opts
	var info := chosen_route()
	online.stop()
	# Joining a group: take its map, then its route and place on the road.
	var join := str(opts.get("online", "off")) == "join" and Settings.online_server.strip_edges() != "" and not info.is_water()
	if join:
		_joining = true
		online_api.base_url = Settings.online_server
		var group: Dictionary = await online.group_map(str(opts.get("group", "")), info.map, profile)
		_joining = false
		if group.error != "":
			ride_options = before      # "Back": the next ride is not this group again
			opts.online = "off"
			_tell_join_failed(group.error, start_ride.bind(opts, workout, ftp))
			return
		if group.map != info.map and WorldStyle.valid(group.map) == group.map:
			info = RideSetupScreen.road_on(group.map)      # groups ride the roads
	opts.route = info.id
	opts.world = info.map
	_remember(opts, info)
	if built_map != info.map or join:
		_loading = LoadingScreen.new(info)
		add_child(_loading)
		await get_tree().process_frame
		await get_tree().process_frame
		menu.reset()
		_wake(Wake.NOTHING)
		await _build_world(info.map)
	var start := 0.0
	if opts.has("resume"):
		start = float(opts.resume.state.get("distance", 0.0))
	if join:
		online.start(info.map, routes, str(opts.get("group", "")), profile)
		var host := await _find_host()
		if not host.is_empty():
			var theirs := routes[host.route]
			opts.route = theirs.id
			start = fposmod(float(host.d) - JOIN_BEHIND, theirs.length)
	_begin_ride(opts, workout, ftp, start)
	if _loading:
		_loading.step("LOAD_READY", 1.0)      # the first pictures are drawn behind it
		await _first_pictures(12)
		_loading.finish()
		_loading = null


func _remember(opts: Dictionary, info: RouteInfo) -> void:
	Settings.world_style = info.map
	Settings.ride_route = info.id
	Settings.map_routes[info.map] = info.base_id()
	Settings.ride_laps = int(opts.get("laps", 0))
	Settings.ride_tod = int(opts.get("tod", 0))
	Settings.ride_partner = float(opts.get("partner", 0.0))
	Settings.ride_ghost = bool(opts.get("ghost", true))
	Settings.bike_type = RidePhysics.valid_bike(str(opts.get("bike", Settings.bike_type)))
	Settings.boat_type = RidePhysics.valid_boat(str(opts.get("boat", Settings.boat_type)))
	Settings.vehicle_traffic = VehicleTraffic.valid_level(str(opts.get("vehicles", Settings.vehicle_traffic)))
	Settings.save_settings()


func _begin_ride(opts: Dictionary, workout: Workout, ftp: int, start := 0.0) -> void:
	var resume: Dictionary = opts.get("resume", {})
	opts.erase("resume")     # opts stays as ride_options
	_water_seed = int(resume.header.get("water_seed", 0)) if resume else randi()
	var open := WaterRoute.map_of_water(str(opts.route)) != "" and str(opts.route).ends_with("_open")
	if open and (resume or not test_mode):      # open water: a new way every time
		for i in water_routes.size():
			if water_routes[i].id == str(opts.route):
				water_routes[i] = WaterRoute.make_water(world, water_routes[i].id, WaterRoute.OPEN, _water_seed)
	route = _find_route(str(resume.state.get("route", opts.route)) if resume else str(opts.route))
	_notify_route_changed()
	set_bike_type(str(opts.get("bike", Settings.bike_type)))
	_remove_companions()
	_reset_ride_data()
	physics.speed = 0.0
	opts.vehicles = Settings.vehicle_traffic
	_board()
	if traffic == null and not route.is_water():
		_make_road_users(int(Quality.preset(Settings.quality).riders), Settings.vehicle_traffic)
	_place_at(start)
	_place_finish()
	if veloretro != null:
		veloretro.deactivate(true)
	if ride_effects != null:
		ride_effects.reset()
	_apply_tod(int(opts.get("tod", 0)))
	trainer.difficulty = Settings.difficulty
	trainer.set_erg(false)
	_route_index = maxi(0, routes.find(route))
	if route.is_water():       # no partner, ghost or group out here (yet)
		online.stop()
	else:
		_setup_companions(opts)
		_start_online(opts)
	state = State.RIDE
	_show_online_status()
	_wake(Wake.RIDE)
	_play_menu_sound(false)
	_paused = false
	menu.reset()
	hud.visible = true
	hud.show_hint()
	set_camera(Settings.camera if Settings.camera in GAME_CAMS else "chase")
	var laps_text := tr("RIDE_ENDLESS") if int(opts.get("laps", 0)) == 0 else tr("RIDE_LAPS") % int(opts.laps)
	hud.show_banner(tr(route.name_key), 4.0, laps_text)
	_waiting = lock_start
	hud.set_waiting(_waiting)
	if not _waiting:
		Sfx.cue("go")
	if workout:
		_start_workout(workout, ftp if ftp > 0 else profile.ftp)
	if resume:
		_restore_ride(resume)
	else:
		journal.begin(_journal_header(opts))


## The finish line and arch of the route being ridden.
func _place_finish() -> void:
	if finish == null:
		finish = FinishLine.new()
		finish.name = "FinishLine"
		add_child(finish)
	finish.set_quality(Settings.quality)
	finish.setup(route)
	finish.visible = not route.is_water()      # the water has its own arch
	if ride_effects == null:
		ride_effects = RideEffects.new()
		ride_effects.name = "RideEffects"
		add_child(ride_effects)
	ride_effects.set_quality(Settings.quality)


## Puts the rider (and the traffic around them) `d` metres along the route.
func _place_at(d: float) -> void:
	distance = d
	_prev_distance = d
	_start_distance = d
	_last_y = route.height(d)
	_lap_index = route.lap_index(d)
	_prev_lap_pos = route.lap_pos(d) - AT_START
	_lap_valid = route.lap_pos(d) < 1.0      # a lap joined halfway does not count
	navigator.reset()
	_partner_on = PartnerOn.ROUTE
	if partner:
		partner.nav.reset()
	if rider.bike:
		navigator.wheels = Vector2(rider.bike.wheelbase_rear(), rider.bike.wheelbase_front())
	_nav_state = {}
	_rear_slip = 0.0
	if traffic:
		traffic.reset(route, d)
		vehicles.reset(route, Settings.vehicle_traffic, d)
		dog_walkers.reset(route, d)


## Waits a few seconds for the group's host to show up: its state, or {} when
## nobody is there or the connection takes too long.
func _find_host() -> Dictionary:
	var until := Time.get_ticks_msec() + 6000
	var alone := 0
	while Time.get_ticks_msec() < until:
		await get_tree().process_frame
		if online.status == OnlineRide.Status.FAILED:
			break
		if online.status != OnlineRide.Status.ONLINE:
			continue
		var host := online.host_state()
		if not host.is_empty() and host.route >= 0 and host.route < routes.size():
			return host
		alone += 1
		if online.others() == 0 and alone > 60:
			break
	return {}


## At the first pedal stroke: the host has moved on since the ride was joined.
func _catch_up_with_group() -> void:
	if not _joined_group:
		return
	_joined_group = false
	var host := online.host_state()
	if host.is_empty() or host.route != _route_index:
		return
	var gap := fposmod(float(host.d) - distance + route.length * 0.5, route.length) - route.length * 0.5
	if absf(gap) > 30.0:
		_place_at(fposmod(float(host.d) - JOIN_BEHIND, route.length))
		if partner:
			partner.distance = distance + 6.0
		_hold_waiting = 1.0     # told as "waiting", or the server takes the jump for cheating


func _tell_join_failed(key: String, alone: Callable) -> void:
	var c := ConfirmScreen.new()
	c.title = tr("ONLINE_JOIN_FAILED")
	c.text = tr(key)
	c.yes = tr("ONLINE_RIDE_ALONE")
	c.no = tr("UI_BACK")
	c.action = func() -> void:
		menu.back()
		alone.call()
	menu.open(c)


func start_workout_now(w: Workout, ftp: int) -> void:
	menu.reset()
	resume_ride()
	_start_workout(w, ftp)


func stop_workout() -> void:
	wplayer.stop()
	_pause_erg = false
	trainer.set_erg(false)
	_wo_done_age = INF      # no "done" for a workout that was given up
	hud.workout_panel.visible = false


func open_pause() -> void:
	if hud and hud.ride_phone and hud.ride_phone.is_open():
		hud.ride_phone.close_phone()
	_pause()
	menu.open(PauseScreen.new())


func _pause() -> void:
	if _paused:
		return
	_write_journal()
	_paused = true
	_pause_erg = trainer.mode == TrainerService.Mode.ERG
	if _pause_erg:
		trainer.set_erg(false)


func resume_ride() -> void:
	if not _paused:
		return
	_paused = false
	if _pause_erg:
		trainer.set_erg(true)
	_pause_erg = false


func _on_menu_emptied() -> void:
	if state == State.RIDE:
		resume_ride()


## A ride display that knows what it is otherwise only told when it changes.
func _make_hud() -> void:
	hud = RideHud.new()
	hud.game = self
	add_child(hud)
	hud.workout_panel.player = wplayer
	trainer.status_changed.connect(hud.set_status)
	hud.set_status(trainer.status)
	hud.set_shifter_status(trainer.shifter_status())
	hud.set_fan_status(trainer.fan_percent(), trainer.fan_mode(), trainer.is_connected_fan())
	hud.set_waiting(_waiting)
	if hud.ride_phone != null:
		hud.ride_phone.waterproof = boat != null


func reload_menus() -> void:
	# Rebuild everything that holds translated text.
	var old := hud
	if old.ride_phone != null:
		old.ride_phone.close_phone()      # the rider puts it away
	trainer.retranslate()
	_make_hud()
	if veloretro != null:
		veloretro.retranslate()
		move_child(veloretro, hud.get_index() + 1)
	hud.visible = old.visible
	move_child(menu, -1)
	menu.retranslate()
	_connect_online_hud()
	_connect_phone()
	_show_meeting()
	if old.screenshare_view != null:
		hud.screenshare_view.take_over(old.screenshare_view, Settings.screenshare_max_w, Settings.screenshare_fps)
	old.queue_free()
	if state == State.HOME:
		if not profile.exists:
			var p := ProfileScreen.new()
			p.first_run = true
			menu.reset(p)
		else:
			menu.reset(HomeScreen.new())
			menu.open(SettingsScreen.new())
	else:
		menu.reset(PauseScreen.new())
		menu.open(SettingsScreen.new())


var _auto_res: AutoResolution
var _fixed_scale := false   # --scale or --shot


## Debug (--off=...): everything under a world node stops casting shadows, to
## measure what that group's shadows cost.
func _shadows_off(node_name: String) -> void:
	var root := world_root.get_node_or_null(node_name)
	if root == null:
		return
	root.set_process(false)   # TreeShadows would switch them back on
	for c in root.find_children("*", "GeometryInstance3D", true, false):
		var g := c as GeometryInstance3D
		if g.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			g.visible = false   # "off" would draw it
		else:
			g.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func apply_quality() -> void:
	Quality.apply(Settings.quality, Settings.render_scale, get_viewport(), sky, self)
	if weather:
		weather.set_mode(Settings.weather, Settings.quality)
	if _auto_res == null:
		_auto_res = AutoResolution.new()
		add_child(_auto_res)
	# A given --scale stays as it is: pictures and measurements must be repeatable.
	_auto_res.reset(Settings.render_scale, Quality.is_lean(Settings.quality) and not _fixed_scale)
	if rider:
		rider.set_light_shadows(Settings.quality >= 1)
	if veloretro != null:
		veloretro.on_quality_applied()


func apply_profile() -> void:
	physics.rider_mass = profile.weight
	rider.ftp = profile.ftp
	apply_kit()
	if Settings.rider_physique:
		rider.set_body(profile.weight, float(profile.ftp))
	else:
		rider.clear_body()
	_validate_active_plan()


## Clears an active plan if the rider's current figure is no longer eligible for it.
func _validate_active_plan() -> void:
	if history == null or history.active_plan.is_empty():
		return
	var aid := str(history.active_plan.get("id", ""))
	for p: Dictionary in Workout.plans("en"):
		if str(p.id) == aid:
			if not Workout.allowed_for_figure(p.figures, profile.figure):
				history.set_plan("")
			return


func apply_kit() -> void:
	rider.set_person(RiderProfile.PERSONS[clampi(profile.figure, 0, RiderProfile.PERSONS.size() - 1)])
	rider.set_look(RiderStyle.look(profile))


## Switches the player's bike ("road" or "hardtail"), updating model, physics and smart trainer.
func set_bike_type(kind: String) -> void:
	var valid := RidePhysics.valid_bike(kind)
	Settings.bike_type = valid
	ride_options.bike = valid
	var surf := route.surface_at(distance) if route != null else RidePhysics.SURFACE_ROAD
	physics.set_bike(valid, surf)
	if rider != null:
		rider.set_bike_type(valid)
		apply_kit()
	if trainer != null:
		trainer.set_resistance_model(physics.crr, physics.wind_resistance_coefficient() * physics.draft_factor)
		trainer.set_gearing_config(Settings.get_bike_gearing(valid), false)


## Applies the stored virtual gearing for `bike_id` if it is currently active.
func apply_bike_gearing(bike_id: String, preserve_ratio := true) -> void:
	var active_bike := RidePhysics.valid_bike(str(ride_options.get("bike", Settings.bike_type)))
	if bike_id != active_bike or trainer == null:
		return
	var cfg := Settings.get_bike_gearing(bike_id)
	trainer.set_gearing_config(cfg, preserve_ratio)
	Settings.set_bike_gear(bike_id, trainer.virtual_gear)


func workout_library() -> Array[Workout]:
	return Workout.library(TranslationServer.get_locale().substr(0, 2), profile.ftp, profile.figure)


## {title, detail, workout} of the next workout in the active plan, or {}.
func next_planned_workout() -> Dictionary:
	if history.active_plan.is_empty():
		return {}
	var lang := TranslationServer.get_locale().substr(0, 2)
	for p: Dictionary in Workout.plans(lang, profile.figure):
		if p.id != str(history.active_plan.get("id", "")):
			continue
		var nx := history.plan_next(p)
		if nx.is_empty():
			return {title = tr("PLAN_COMPLETE") % p.name, detail = tr("PLAN_PICK_NEW"), workout = null}
		for w in workout_library():
			if w.id == nx[2]:
				var dur := tr("WO_OPEN_END") if w.is_ramp_test else Ui.fmt_duration(w.total_duration())
				return {title = w.name, detail = "%s · %s · %s" % [p.name, tr("PLAN_WEEK") % (int(nx[0]) + 1), dur], workout = w}
	return {}


func start_planned(next: Dictionary) -> void:
	if next.get("workout") == null:
		menu.go("workouts")
		(menu.top() as WorkoutScreen).show_tab(1)
		return
	var setup := RideSetupScreen.new()
	setup.workout = next.workout
	setup.workout_ftp = profile.ftp
	menu.open(setup)


func _apply_tod(i: int) -> void:
	sky.auto_advance = false
	var h: float = TOD_HOURS[clampi(i, 0, TOD_HOURS.size() - 1)]
	if h == -1.0:    # live clock
		var t := Time.get_time_dict_from_system()
		sky.hour = clampf(float(t.hour) + float(t.minute) / 60.0, 5.6, 21.2)
		sky.minutes_per_second = 1.0 / 60.0
		sky.auto_advance = true
	elif h == -2.0:  # time-lapse: a whole day in about eight minutes
		sky.hour = 6.0
		sky.minutes_per_second = 2.0
		sky.auto_advance = true
	else:
		sky.hour = h


func _reset_ride_data() -> void:
	stats = RideStats.new()
	wplayer.clear()
	if hud:
		hud.reset_ride()
	if ClassDB.class_exists("RideRecorder"):
		recorder = ClassDB.instantiate("RideRecorder")
	screenshots.clear()
	if coach != null:
		coach.sync_from_settings(_coach_override)
		coach.reset_ride()
	_coach_was_passing = false
	_coach_step_t = 0.0
	_coach_step_ctx = {}
	ride_time = 0.0
	climbed = 0.0
	_ride_simulated = false
	_ride_rower = false
	laps = []
	_route_laps = {}
	_lap_index = 0
	_lap_start = 0.0
	_lap_valid = true
	_prev_lap_pos = 0.0
	_seg_active = {}
	_seg_times = {}
	_ghost_rec = PackedFloat32Array([0.0])
	_ghost_laps = {}
	_ghost_beaten = false
	_partner_time = 0.0
	_announced = {}
	_unlocked = []
	_record_check = 2.0
	_power_sum = 0.0
	_power_n = 0
	_rec_start_unix = 0.0
	_rec_clock = 0.0
	_sample_timer = 0.0
	_wo_result = {}
	_wo_prev_index = -1
	if hud:
		hud.workout_panel.visible = false


func _setup_companions(opts: Dictionary) -> void:
	var w := float(opts.get("partner", 0.0))
	var partner_bike := RidePhysics.BIKE_HARDTAIL if route.is_mtb() else RidePhysics.BIKE_ROAD
	if w > 0.0:
		partner = PacePartner.new()
		add_child(partner)
		partner.setup(w, PARTNER_KIT, distance + 6.0, partner_bike, navigator.for_another())
		partner.route = route
	_call_ghost()


## Brings the ghost of the current route: its best lap so far, if there is one.
func _call_ghost() -> void:
	var t: PackedFloat32Array = _ghost_laps[route.id] if _ghost_laps.has(route.id) else GhostRider.load_for(route.id)
	_ghost_best = t[t.size() - 1] if t.size() > 10 else 0.0
	if _ghost_best <= 0.0 or not bool(ride_options.get("ghost", false)):
		if ghost:
			ghost.queue_free()
			ghost = null
	elif ghost:
		ghost.times = t
		ghost.lap_time = _ghost_best
	else:
		ghost = GhostRider.new()
		add_child(ghost)
		ghost.setup(t, physics.bike_type)


# --- Online rides -------------------------------------------------------------------

func _setup_online() -> void:
	online_api = OnlineApi.new()
	online_api.name = "OnlineApi"
	online_api.transient = test_mode
	online_api.base_url = Settings.online_server
	add_child(online_api)
	online = OnlineRide.new()
	online.name = "Online"
	online.api = online_api
	online.remotes = RemoteRiders.new()
	online.remotes.name = "OnlineRiders"
	add_child(online.remotes)
	add_child(online)
	online.chat_received.connect(func(n: String, t: String, own: bool) -> void:
		if Settings.online_chat:
			hud.online_panel.add_line(n, t, own))
	online.message.connect(func(key: String) -> void: hud.online_panel.add_line("", tr(key)))
	online.status_changed.connect(_show_online_status)
	_connect_online_hud()


func _connect_online_hud() -> void:
	hud.online_panel.chat_sent.connect(func(text: String) -> void: online.send_chat(text))
	_show_online_status()


# --- In-ride phone ------------------------------------------------------------------

func _setup_music() -> void:
	system_media = SystemMedia.new()
	system_media.name = "SystemMedia"
	system_media.enabled = Settings.system_media and (not test_mode or Array(OS.get_cmdline_user_args()).any(func(a: String) -> bool: return a.begins_with("--menu=")))
	add_child(system_media)
	system_media.playback_updated.connect(_on_music_playback_changed)
	audio_out = AudioOutputControl.new()
	audio_out.name = "AudioOutputControl"
	audio_out.enabled = not test_mode or Array(OS.get_cmdline_user_args()).any(func(a: String) -> bool: return a.begins_with("--menu="))
	add_child(audio_out)
	_sync_music_audio_duck()
	_connect_phone()


func _on_music_playback_changed(_st: Dictionary) -> void:
	_sync_music_audio_duck()


func _sync_music_audio_duck() -> void:
	Settings.set_music_playing(system_media != null and system_media.is_available() and bool(system_media.playback.get("is_playing", false)))


func _connect_phone() -> void:
	if hud == null or hud.ride_phone == null or system_media == null:
		return
	hud.ride_phone.bind_media(system_media)
	if audio_out != null:
		hud.ride_phone.bind_audio_output(audio_out)
	if ha_api != null or ha_mqtt != null:
		hud.ride_phone.bind_home_assistant(ha_api, ha_mqtt)
	if meeting_ctrl != null or meeting_cal != null:
		hud.ride_phone.bind_meetings(meeting_ctrl, meeting_cal)
	if not hud.ride_phone.opened_changed.is_connected(_on_phone_opened):
		hud.ride_phone.opened_changed.connect(_on_phone_opened)
	if not hud.ride_phone.open_settings_requested.is_connected(_open_phone_settings):
		hud.ride_phone.open_settings_requested.connect(_open_phone_settings)
	if not hud.ride_phone.toggle_screenshare_requested.is_connected(_toggle_screenshare):
		hud.ride_phone.toggle_screenshare_requested.connect(_toggle_screenshare)
	if hud.screenshare_view != null:
		hud.screenshare_view.set_corner(Settings.screenshare_corner)
		hud.screenshare_view.set_pip_opacity(Settings.screenshare_opacity)
		if not hud.screenshare_view.texture_changed.is_connected(_on_screenshare_texture):
			hud.screenshare_view.texture_changed.connect(_on_screenshare_texture)


func _setup_home_assistant() -> void:
	ha_api = HaApi.new()
	ha_api.name = "HaApi"
	ha_api.transient = test_mode or sim_mode
	ha_api.base_url = Settings.ha_url
	add_child(ha_api)
	ha_mqtt = HaMqtt.new()
	ha_mqtt.name = "HaMqtt"
	add_child(ha_mqtt)
	ha_mqtt.gear_command.connect(_on_ha_gear_command)
	ha_mqtt.fan_speed_command.connect(_on_ha_fan_speed_command)
	ha_mqtt.fan_mode_command.connect(_on_ha_fan_mode_command)
	apply_ha_mqtt()
	if hud != null and hud.ride_phone != null:
		hud.ride_phone.bind_home_assistant(ha_api, ha_mqtt)


func apply_ha_mqtt() -> void:
	if ha_mqtt == null:
		return
	ha_mqtt.enabled = Settings.ha_mqtt_enabled and not test_mode
	ha_mqtt.host = Settings.ha_mqtt_host
	ha_mqtt.port = Settings.ha_mqtt_port
	ha_mqtt.username = Settings.ha_mqtt_user
	ha_mqtt.password = ha_api.mqtt_password if ha_api != null else ""
	ha_mqtt.topic_prefix = Settings.ha_mqtt_prefix
	ha_mqtt.discovery_prefix = Settings.ha_mqtt_discovery
	ha_mqtt.apply_config()


func _setup_meetings() -> void:
	meeting_ctrl = MeetingControl.new()
	meeting_ctrl.name = "MeetingControl"
	meeting_ctrl.transient = test_mode or sim_mode
	add_child(meeting_ctrl)
	meeting_ctrl.state_changed.connect(_on_meeting_state_changed)
	meeting_cal = MeetingCalendar.new()
	meeting_cal.name = "MeetingCalendar"
	add_child(meeting_cal)
	apply_meetings()
	if hud != null and hud.ride_phone != null:
		hud.ride_phone.bind_meetings(meeting_ctrl, meeting_cal)


func apply_meetings() -> void:
	if meeting_ctrl != null:
		meeting_ctrl.configure(Settings.meet_client, not test_mode)
	if meeting_cal != null:
		meeting_cal.configure(
			Settings.meet_cal_source if not test_mode else MeetingCalendar.SOURCE_NONE,
			Settings.meet_ha_calendar, Settings.meet_ics_url, Settings.meet_lookahead_h, ha_api)


func _show_meeting() -> void:
	if meeting_ctrl == null or hud == null:
		return
	hud.set_meeting_state(meeting_ctrl.state)
	if hud.screenshare_view != null:
		hud.screenshare_view.set_meeting_state(meeting_ctrl.state)


func _on_meeting_state_changed() -> void:
	if meeting_ctrl == null:
		return
	var in_call := bool(meeting_ctrl.state.get("in_meeting", false))
	_show_meeting()
	Settings.set_audio_duck(Settings.meet_duck_db if in_call else 0.0)
	if in_call and not _meet_prev_active and state == State.RIDE and hud != null and hud.screenshare_view != null:
		var found := hud.screenshare_view.find_teams_source()
		if Settings.screenshare_auto and not found.is_empty():
			hud.screenshare_view.start_source(str(found.id), str(found.title), Settings.screenshare_max_w, Settings.screenshare_fps)
		elif not found.is_empty():
			hud.show_banner(tr("MEET_BANNER_JOINED"), 4.0, tr("MEET_BANNER_SS_HINT"))
	_meet_prev_active = in_call


func _on_screenshare_texture(tex: Texture2D) -> void:
	if rider != null:
		rider.set_tablet_texture(tex)


## The shared screen lies over the ride, so there is none in the menus.
func _toggle_screenshare() -> bool:
	if state != State.RIDE or hud == null or hud.screenshare_view == null:
		return false
	hud.visible = true
	hud.screenshare_view.toggle_visible(Settings.screenshare_max_w, Settings.screenshare_fps)
	return true


func _on_phone_opened(open: bool) -> void:
	if rider != null:
		rider.set_phone_open(open)
	if hud != null and hud.screenshare_view != null:
		hud.screenshare_view.set_phone_open(open)


func _open_phone_settings(tab_index := 5) -> void:
	_pause()
	var st := SettingsScreen.new()
	st.start_tab = tab_index
	menu.open(st)


# --- Companion --------------------------------------------------------------------

func _setup_companion(args: Dictionary) -> void:
	companion_server = CompanionServer.new()
	companion_server.name = "CompanionServer"
	companion_server.snapshot_provider = func() -> Dictionary: return CompanionSnapshot.build(self, _route_version)
	companion_server.route_provider = companion_route_payload
	companion_server.command_handler = dispatch_companion_command
	add_child(companion_server)

	if not test_mode:
		apply_companion()
	else:
		if args.has("companion"):
			var raw_c := str(args["companion"]).strip_edges()
			if raw_c != "0" and raw_c != "false":
				var cport := int(raw_c) if raw_c.is_valid_int() and int(raw_c) >= 1024 else Settings.companion_port
				Settings.companion_enabled = true
				companion_server.start_loopback(cport)


func apply_companion() -> void:
	if companion_server == null:
		return
	if Settings.companion_enabled:
		if not companion_server.is_listening() or companion_server.port() != Settings.companion_port:
			companion_server.start(Settings.companion_port)
	else:
		if companion_server.is_listening():
			companion_server.stop()


func _active_route_info() -> RouteInfo:
	if route != null:
		return route
	return chosen_route()


func companion_route_payload() -> Dictionary:
	return CompanionSnapshot.route_json(_active_route_info(), _route_version)


func _notify_route_changed() -> void:
	_route_version += 1
	var r := _active_route_info()
	if companion_server != null and r != null:
		companion_server.notify_route_changed(_route_version, r.id)


## The ride goes on, whatever page of the menu is open. Once it is saved
## (the results) there is nothing to go on with.
func _leave_pause() -> bool:
	if menu.top() is ResultsScreen:
		return false
	menu.leave()
	resume_ride()
	return true


## Remote command handler used by the phone companion.
func dispatch_companion_command(cmd: String, args: Dictionary = {}) -> bool:
	match cmd:
		"shift_up":
			if state == State.RIDE and trainer != null and trainer.virtual_shifting and trainer.mode == TrainerService.Mode.SIM:
				trainer.shift_up()
				return true
			return false
		"shift_down":
			if state == State.RIDE and trainer != null and trainer.virtual_shifting and trainer.mode == TrainerService.Mode.SIM:
				trainer.shift_down()
				return true
			return false
		"fan_mode":
			if trainer == null:
				return false
			var req_mode := str(args.get("mode", "")).strip_edges().to_lower()
			if req_mode == "" or req_mode == "cycle":
				trainer.cycle_fan_mode()
			else:
				trainer.set_fan_mode(req_mode)
			Settings.fan_config = trainer.fan.config.duplicate()
			Settings.save_settings()
			return true
		"fan_set":
			if trainer == null:
				return false
			trainer.set_fan_power(int(args.get("percent", trainer.fan_percent())))
			Settings.fan_config = trainer.fan.config.duplicate()
			Settings.save_settings()
			return true
		"fan_up":
			if trainer == null:
				return false
			trainer.step_fan_power(1)
			Settings.fan_config = trainer.fan.config.duplicate()
			Settings.save_settings()
			return true
		"fan_down":
			if trainer == null:
				return false
			trainer.step_fan_power(-1)
			Settings.fan_config = trainer.fan.config.duplicate()
			Settings.save_settings()
			return true
		"camera_cycle":
			if state == State.RIDE:
				_cycle_camera()
				return true
			return false
		"toggle_pause":
			if state != State.RIDE:
				return false
			if _paused:
				return _leave_pause()
			open_pause()
			return true
		"workout_skip":
			if state == State.RIDE and wplayer != null and wplayer.running:
				wplayer.skip()
				return true
			return false
		"workout_pause":
			if state == State.RIDE and not _paused:
				open_pause()
				return true
			return false
		"workout_resume":
			return state == State.RIDE and _paused and _leave_pause()
		"workout_bias_up":
			if wplayer != null and wplayer.running:
				wplayer.bias = clampf(wplayer.bias + 0.05, 0.5, 1.5)
				return true
			return false
		"workout_bias_down":
			if wplayer != null and wplayer.running:
				wplayer.bias = clampf(wplayer.bias - 0.05, 0.5, 1.5)
				return true
			return false
		"media_toggle", "media_next", "media_prev", "media_volume":
			return _dispatch_media_command(cmd, args)
		"ha_toggle", "ha_trigger":
			return _dispatch_ha_command(cmd, args)
		"meet_toggle_mute":
			if meeting_ctrl != null:
				meeting_ctrl.toggle_mute()
				return true
			return false
		"screenshare_toggle":
			return _toggle_screenshare()
		"uturn":
			return _request_uturn()
		"switch_turn":
			return _request_turn_switch(1)
		"chat_send":
			if online == null or online.status != OnlineRide.Status.ONLINE:
				return false
			var text := str(args.get("text", "")).strip_edges().substr(0, RealtimeClient.CHAT_MAX)
			if text == "":
				return false
			online.send_chat(text)
			return true
	return false


func _dispatch_media_command(cmd: String, args: Dictionary) -> bool:
	if system_media != null and system_media.is_available():
		match cmd:
			"media_toggle":
				system_media.toggle_play()
				return true
			"media_next":
				system_media.next_track()
				return true
			"media_prev":
				system_media.previous_track()
				return true
			"media_volume":
				system_media.set_volume(clampi(int(args.get("volume", 50)), 0, 100))
				return true
	return false


func _dispatch_ha_command(cmd: String, args: Dictionary) -> bool:
	if ha_api == null or not ha_api.is_configured():
		return false
	var eid := str(args.get("entity_id", "")).strip_edges()
	if not eid.begins_with("automation."):
		return false
	if cmd == "ha_toggle":
		ha_api.toggle_automation(eid)
		return true
	if cmd == "ha_trigger":
		ha_api.trigger_automation(eid)
		return true
	return false


## A ride with these options meets others (there are none on the water).
func _goes_online(opts: Dictionary) -> bool:
	var r := RouteCatalog.find(str(opts.get("route", "")))
	return str(opts.get("online", "off")) != "off" and Settings.online_server.strip_edges() != "" and not (r != null and r.is_water())


## Runs `then` if the rider agreed to riding online on this server, else asks
## first. alone: what "Ride alone" does there; without it the page only goes back.
func with_online_consent(then: Callable, alone := Callable()) -> void:
	if Settings.online_consented():
		then.call()
		return
	var c := OnlineConsentScreen.new()
	c.agreed = then
	c.alone = alone
	menu.open(c)


## Takes the consent back: the shared ride ends here, the ride itself goes on.
func withdraw_online_consent() -> void:
	Settings.online_consent = {}
	Settings.save_settings()
	online.stop()
	_show_online_status()


## From the pause menu: the running ride becomes a group ride with a code to share.
func invite_friends() -> void:
	_start_online({online = "new"})


## From the pause menu: switch a running solo/private ride into the public room.
func join_public() -> void:
	_start_online({online = "public"})


## opts.online: "off" | "public" | "new" (start a group ride) | "join" (opts.group = its code).
func _start_online(opts: Dictionary) -> void:
	group_lead.reset()
	var mode := str(opts.get("online", "off"))
	if mode == "off" or Settings.online_server.strip_edges() == "" or not Settings.online_consented():
		online.stop()
		return
	online_api.base_url = Settings.online_server
	var group := "" if mode == "public" else ("new" if mode == "new" else str(opts.get("group", "")))
	if mode == "join":
		_joined_group = true
		if online.is_active():
			return          # connected while the ride was set up
	online.start(world_style, routes, group, profile)


## From the pause menu: only the shared part ends, the ride goes on.
func leave_online() -> void:
	online.stop()
	_joined_group = false
	ride_options.online = "off"
	group_lead.reset()
	hud.offer.close()
	_show_online_status()
	hud.show_banner(tr("ONLINE_LEFT"), 3.0)


## Who leads the group, in a few words; "" outside a group and while alone in it.
func lead_text() -> String:
	var l := online.leader()
	if l.is_empty() or online.rider_count() < 2:
		return ""
	if l.you:
		return tr("GROUP_YOU_LEAD")
	if l.route < 0 or l.route >= routes.size() or l.route == _route_index:
		return tr("GROUP_LEADS") % l.name
	return tr("GROUP_LEADS_ON") % [l.name, tr(routes[l.route].name_key)]


## The group's leader when they are on another route or far away on this one, as
## OnlineRide.host_state(); {} when there is nobody to go to.
func leader_elsewhere() -> Dictionary:
	var l := online.leader()
	if l.is_empty() or l.you or l.route < 0 or route == null or route.is_water():
		return {}
	var at := online.host_state()
	if at.is_empty() or at.route < 0 or at.route >= routes.size():
		return {}
	var gap := wrapf(float(at.d) - distance, -0.5 * route.length, 0.5 * route.length)
	return at if at.route != _route_index or absf(gap) > FAR_FROM_LEADER else {}


## Goes to where the group's leader rides, whatever route that is.
func ride_along() -> void:
	var at := leader_elsewhere()
	if state != State.RIDE or at.is_empty():
		return
	hud.offer.close()
	var to := routes[at.route]
	_move_to(to, fposmod(float(at.d) - JOIN_BEHIND, to.length))
	_follow_real_t = 1.0     # following a real rider starts with their slipstream boost ready
	hud.show_banner(tr(to.name_key), 3.0, tr("GROUP_WITH") % at.name)


## From the pause menu: goes on with this ride on another route of this world,
## from its beginning.
func change_route(info: RouteInfo) -> void:
	var to := Route.find(routes, info.id)
	if state != State.RIDE or to == null or route.is_water():
		return
	_remember(ride_options, info)
	ride_options.route = info.id
	hud.offer.close()
	_move_to(to, 0.0)
	var l := online.leader()
	var sub := ""
	if not l.is_empty() and online.rider_count() > 1:
		sub = tr("GROUP_ASKED") if l.you else lead_text()
	hud.show_banner(tr(to.name_key), 4.0, sub)


## Puts the rider `d` metres along a route of this world. What was ridden so far
## counts on, only the lap does not.
func _move_to(to: Route, d: float) -> void:
	if recorder != null and recorder.has_method("mark_break"):
		recorder.mark_break()
	journal.mark_break()
	navigator.reset()
	_lap_valid = false
	_switch_route({route = to, d = d, index = routes.find(to)})
	if traffic:
		traffic.reset(route, d)
		vehicles.reset(route, Settings.vehicle_traffic, d)
		dog_walkers.reset(route, d)
	if partner:
		partner.nav.reset()
		partner.turn_onto(route, distance + 6.0, false)
		_partner_on = PartnerOn.ROUTE
	_rear_slip = 0.0
	_drafting = 0.0
	_draft_source = ""
	_draft_label = ""
	_draft_boosted = false
	_follow_real_t = 0.0
	_joined_group = false
	_hold_waiting = 1.0     # told as "waiting", or the server takes the jump for cheating
	_snap_camera()
	hud.blink()


## Says what is new about the group's leader (called twice a second).
func _watch_leader(dt: float) -> void:
	if not online.in_group():
		group_lead.reset()
		return
	var l := online.leader()
	match group_lead.update(l, _route_index, dt):
		GroupLead.News.YOU_LEAD:
			hud.offer.close()
			hud.show_banner(tr("GROUP_NOW_YOU_LEAD"), 5.0, tr("GROUP_NOW_YOU_LEAD_SUB"))
		GroupLead.News.OTHER_LEADS:
			hud.offer.close()
			hud.show_banner(tr("GROUP_NOW_LEADS") % l.name, 4.0)
		GroupLead.News.NEW_ROUTE:
			if l.route < routes.size():
				Sfx.cue("tick")
				hud.offer.ask(tr("GROUP_OFFER") % [l.name, tr(routes[l.route].name_key)])
		GroupLead.News.TOGETHER:
			hud.offer.close()


func _show_online_status() -> void:
	if hud == null or hud.online_card == null:
		return
	var active := online.is_active()
	hud.set_private(not active and state == State.RIDE and (route == null or not route.is_water()))
	hud.online_card.visible = active
	if active:
		var on := online.status == OnlineRide.Status.ONLINE
		hud.online_card.show_state(tr("ONLINE_CARD_PUBLIC" if online.group_code == "" else "ONLINE_CARD_GROUP"),
			online.rider_count() if on else 0, online.group_code, online.note(), not on, lead_text())


func _send_online(delta: float) -> void:
	if not online.is_active():
		return
	_hold_waiting = maxf(0.0, _hold_waiting - delta)
	var waiting := _waiting or _hold_waiting > 0.0
	var flags := (RealtimeClient.FLAG_PAUSED if _paused else 0) | (RealtimeClient.FLAG_WAITING if waiting else 0)
	# Also while standing: the speed the ride goes on with. From 0 the server would
	# take going on for a jump in speed no rider can do, and mark them for it.
	online.send(delta, _route_index, fposmod(distance, route.length), _lane, physics.speed,
		0.0 if _paused else trainer.power, 0.0 if _paused else trainer.pedal_cadence, flags)


func _remove_companions() -> void:
	if partner:
		partner.queue_free()
		partner = null
	if ghost:
		ghost.queue_free()
		ghost = null
	physics.draft_factor = 1.0
	_drafting = 0.0
	_draft_source = ""
	_draft_label = ""
	_draft_boosted = false
	_follow_real_t = 0.0


func ride_line() -> String:
	var avg := roundi(_power_sum / _power_n) if _power_n > 0 else 0
	var d: Array = Settings.distance_text(distance - _start_distance)
	return "%s · %s %s · %s · Ø %d W" % [tr(route.name_key), d[0], d[1], Ui.fmt_duration(ride_time), avg]


func open_summary() -> void:
	_pause()
	var can_save: bool = stats.seconds() >= 10
	var details: RideSummaryView = null
	if stats.seconds() >= 10:
		details = RideSummaryView.new()
		details.stats = stats
		details.ftp = wplayer.ftp if wplayer.workout else profile.ftp
		details.hr_limits = profile.hr_limits()
		details.workout = wplayer.workout
		details.extra = {distance = distance - _start_distance, climbed = climbed}
		if wplayer.workout:
			details.extra["workout"] = wplayer.workout.name
			details.extra["compliance"] = wplayer.compliance()
		var ramp := _wo_result if _wo_result.has("ftp") else wplayer.ramp_result()
		if ramp.has("ftp") and not _ride_simulated:
			details.extra["new_ftp"] = ramp.ftp
			details.extra["best60"] = ramp.best60
	var s := SummaryScreen.new()
	s.details = details
	s.can_save = can_save
	if coach != null and coach.is_active() and stats.seconds() >= 10:
		# Show an immediate offline review on the summary dialog; only spend an
		# AI request once the rider actually saves the ride.
		s.coach_review = coach.finish_review(coach_summary_context(), false)
	menu.open(s)


## The rider switched the simulator on during this ride: it is not saved.
func is_simulator_ride() -> bool:
	return _ride_simulated


## Ends the ride. Saving adds it to the history (records, achievements) and
## writes the FIT file; returns {earned, ramp, fit_path, fit_error}.
func finish_ride(save: bool) -> Dictionary:
	if veloretro != null:
		veloretro.deactivate(true)
	var path := _fit_path(Time.get_unix_time_from_system(), route.name_key)
	var out := {}
	if save and wplayer.running and wplayer.workout.is_ramp_test:
		wplayer.stop()      # the end of the ride is the end of the test
	if save and stats.seconds() >= 10 and not _ride_simulated:
		var ftp := wplayer.ftp if wplayer.workout else profile.ftp
		var info := {route = route.id, distance = distance - _start_distance, climbed = climbed,
			laps = [] if route.water == WaterRoute.OPEN else Array(laps), segments = _seg_times.duplicate(), partner_s = _partner_time, ghost_beaten = _ghost_beaten}
		var other_laps := {}
		for id: String in _route_laps:
			if id != route.id and not (_route_laps[id] as Array).is_empty():
				other_laps[id] = Array(_route_laps[id])
		info.other_laps = other_laps
		if wplayer.workout:
			info.workout = wplayer.workout.name
			info.workout_id = wplayer.workout.id
			info.compliance = wplayer.compliance()
			info.ramp = wplayer.workout.is_ramp_test and _wo_result.has("ftp")
		out.earned = history.add_ride(RideHistory.make_entry(stats, ftp, info), _unlocked)
		journal.mark_saved()
		if not test_mode and not sim_mode:      # only a ride that is kept changes the ghosts
			for id: String in _ghost_laps:
				GhostRider.save_for(id, _ghost_laps[id])
		_write_fit(recorder, path, world_style, _ride_rower, out)
		path = out.get("fit_path", path)
	if not test_mode:
		# Without a file of the ride, the pictures the rider took are kept all the same.
		var by_hand: bool = not out.has("fit_path") or out.fit_error != ""
		out.screenshots = screenshots.save_alongside(path, by_hand)
		if by_hand and out.screenshots.is_empty() and OS.has_feature("android"):
			out.screenshots = screenshots.save_alongside(_own_folder(path), by_hand)
	if save:
		_end_journal(out)
	if not save:
		go_home()
	elif out.has("earned") and _wo_result.has("ftp"):
		out.ramp = _wo_result
	return out


func _own_folder(path: String) -> String:
	return OS.get_user_data_dir().path_join("rides").path_join(path.get_file())


## Where the FIT file of a ride goes, named after the time and the route.
func _fit_path(unix_time: float, route_key: String) -> String:
	var bias := int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var stamp := Time.get_datetime_string_from_unix_time(int(unix_time) + bias, true).replace(":", "-").replace(" ", "_")
	return rides_dir.path_join("%s_%s.fit" % [stamp, tr(route_key).replace(" ", "_")])


## Writes a ride's FIT file; adds fit_path and fit_error to `out`.
func _write_fit(rec: RefCounted, path: String, map: String, rower: bool, out: Dictionary) -> void:
	if rec == null or rec.sample_count() < 10 or ((test_mode or sim_mode) and not _test_files):
		return
	rec.set_map(map)
	rec.set_sport("rowing" if rower else "cycling")
	rec.set_utc_offset(int(Time.get_time_zone_from_system().get("bias", 0)) * 60)
	out.fit_error = str(rec.save_fit(path))
	if out.fit_error != "" and OS.has_feature("android"):
		# Android 10 and older keep apps out of Documents: the app's own folder then.
		path = _own_folder(path)
		out.fit_error = str(rec.save_fit(path))
	out.fit_path = path


# --- Recovery after a crash (RideJournal) --------------------------------------------

func _journal_header(opts: Dictionary) -> Dictionary:
	var kept := {}
	for k: String in ["laps", "tod", "partner", "ghost", "bike", "boat", "online"]:
		if opts.has(k):
			kept[k] = opts[k]
	return {route = route.id, world = world_style, water_seed = _water_seed, opts = kept}


## Removes the journal of a saved ride, unless its FIT file is still to be written.
func _end_journal(out: Dictionary) -> void:
	if str(out.get("fit_error", "")) != "":
		journal.keep()
	else:
		journal.close()


func _write_journal() -> void:
	if not journal.writing:
		return
	if _ride_simulated:      # not saved anyway
		journal.close()
		return
	# The route is part of the state: turns, U-turns and the pause menu change it, and the
	# other direction is a route of its own. In the middle of a turn it is still the old one.
	journal.write(stats, _ghost_rec, _ghost_laps, {
		date = Time.get_unix_time_from_system(), route = route.id, chosen = str(ride_options.get("route", route.id)),
		route_laps = _route_laps, unlocked = _unlocked, rower = _ride_rower, distance = distance, start_distance = _start_distance,
		ride_time = ride_time, climbed = climbed, laps = laps, lap_start = _lap_start, lap_valid = _lap_valid,
		segment = str(_seg_active.get("id", "")), segment_start = _seg_start, segment_times = _seg_times,
		partner_s = _partner_time, ghost_beaten = _ghost_beaten, announced = _announced,
		power_sum = _power_sum, power_n = _power_n, rec_start = _rec_start_unix, work_j = stats.work_joules(),
		workout = wplayer.snapshot() if wplayer.workout else {},
		workout_result = _wo_result})


## Shows what a crash left behind. False when there is nothing.
func _offer_recovery() -> bool:
	var ride := journal.pending()
	if ride.is_empty():
		return false
	if not menu.top() is RecoveryScreen:
		var s := RecoveryScreen.new()
		s.ride = ride
		menu.open(s)
	return true


## Rides on where an interrupted ride stopped.
func continue_recovered(ride: Dictionary) -> void:
	var header: Dictionary = ride.header
	var opts: Dictionary = (header.get("opts", {}) as Dictionary).duplicate()
	opts.route = str(ride.state.get("chosen", header.route))
	opts.world = str(header.get("world", ""))
	if str(opts.get("online", "")) != "public":      # the group rides on without them
		opts.online = "off"
	opts.resume = ride
	var saved: Dictionary = ride.state.get("workout", {})
	start_ride(opts, _saved_workout(saved), int(saved.get("ftp", 0)))


## The workout of a WorkoutPlayer.snapshot(), in the length it was ridden in.
func _saved_workout(saved: Dictionary) -> Workout:
	for w in workout_library():
		if w.id == str(saved.get("id", "")):
			return w.resized(int(saved.get("minutes", 0)))
	return null


## Puts the state of an interrupted ride into the one just begun.
func _restore_ride(ride: Dictionary) -> void:
	var st: Dictionary = ride.state
	stats = RideJournal.stats_of(ride)
	_start_distance = float(st.get("start_distance", distance))
	ride_time = float(st.get("ride_time", 0.0))
	climbed = float(st.get("climbed", 0.0))
	laps = _times(st.get("laps", []))
	_route_laps = {}
	var others: Dictionary = st.get("route_laps", {})
	for id: String in others:
		_route_laps[id] = _times(others[id])
	if _route_laps.has(route.id):
		_route_laps[route.id] = laps
	_lap_start = float(st.get("lap_start", 0.0))
	_lap_valid = bool(st.get("lap_valid", false))
	_seg_times = st.get("segment_times", {})
	_seg_start = float(st.get("segment_start", 0.0))
	for sg: Dictionary in route.segments:
		if str(sg.id) == str(st.get("segment", "")):
			_seg_active = sg
	if not (ride.ghost as Array).is_empty():
		_ghost_rec = PackedFloat32Array(ride.ghost)
	_ghost_laps = RideJournal.ghost_laps_of(ride)
	if not route.is_water():
		_call_ghost()
	_ghost_beaten = bool(st.get("ghost_beaten", false))
	_partner_time = float(st.get("partner_s", 0.0))
	_unlocked = st.get("unlocked", [])
	var announced: Dictionary = st.get("announced", {})
	for k: String in announced:
		_announced[int(k)] = announced[k]
	_power_sum = float(st.get("power_sum", 0.0))
	_power_n = int(st.get("power_n", 0))
	_ride_rower = bool(st.get("rower", false))
	_wo_result = st.get("workout_result", {})
	var saved: Dictionary = st.get("workout", {})
	if wplayer.workout and wplayer.workout.id == str(saved.get("id", "")):
		wplayer.restore(saved)
		if wplayer.done:
			trainer.set_erg(false)
			_wo_done_age = INF
		elif wplayer.target_watts() > 0:
			trainer.set_erg_target(wplayer.target_watts())
	journal.begin(ride.header, ride)
	# The clock runs on from the first start: the break is a pause in the FIT file.
	_rec_start_unix = float(st.get("rec_start", 0.0))
	if _rec_start_unix > 0.0:
		_rec_clock = maxf(0.0, Time.get_unix_time_from_system() - _rec_start_unix)
	recorder = RideJournal.recorder_of(ride)
	if recorder:
		recorder.mark_break()
	journal.mark_break()


static func _times(list: Array) -> Array[float]:
	var out: Array[float] = []
	out.assign(list)
	return out


## Saves an interrupted ride as it is, without riding on; like finish_ride(true).
func save_recovered(ride: Dictionary) -> Dictionary:
	var out := {}
	var st: Dictionary = ride.state
	var id := str(st.get("route", ride.header.route))
	var date := float(st.get("date", Time.get_unix_time_from_system()))
	journal.begin(ride.header, ride)      # ours now, and without a cut-off last line
	if not ride.saved:
		var saved: Dictionary = st.get("workout", {})
		var info := {date = date, route = id, distance = float(st.get("distance", 0.0)) - float(st.get("start_distance", 0.0)),
			climbed = float(st.get("climbed", 0.0)), segments = st.get("segment_times", {}),
			laps = [] if WaterRoute.is_water_id(id) and id.ends_with("_open") else st.get("laps", []),
			partner_s = float(st.get("partner_s", 0.0)), ghost_beaten = bool(st.get("ghost_beaten", false))}
		info.other_laps = {}
		var others: Dictionary = st.get("route_laps", {})
		for other: String in others:
			if other != id and not (others[other] as Array).is_empty():
				info.other_laps[other] = others[other]
		var workout := _saved_workout(saved)
		if workout:
			var player := WorkoutPlayer.new()
			player.start(workout, int(saved.ftp))
			player.restore(saved)
			var result: Dictionary = st.get("workout_result", {})
			if player.running and player.ramp_result().has("ftp"):      # the end of the ride is the end of the test
				result = player.ramp_result()
				profile.ftp = int(result.ftp)
				profile.save_profile()
				apply_profile()
			info.workout = workout.name
			info.workout_id = workout.id
			info.compliance = player.compliance()
			info.ramp = workout.is_ramp_test and result.has("ftp")
			if result.has("ftp"):
				out.ramp = result
		var ftp := int(saved.get("ftp", profile.ftp))
		out.earned = history.add_ride(RideHistory.make_entry(RideJournal.stats_of(ride), ftp, info), st.get("unlocked", []))
		journal.mark_saved()
		if not test_mode and not sim_mode:
			var best := RideJournal.ghost_laps_of(ride)
			for lap: String in best:
				GhostRider.save_for(lap, best[lap])
	_write_fit(RideJournal.recorder_of(ride), _fit_path(date, Route.name_key_of(id)), str(ride.header.get("world", "")),
		bool(st.get("rower", false)), out)
	_end_journal(out)
	return out


# --- Input ------------------------------------------------------------------------

const CURSOR_IDLE_SECONDS := 2.0
var _cursor_idle := CURSOR_IDLE_SECONDS


func _input(event: InputEvent) -> void:
	if (event is InputEventMouseMotion and (event as InputEventMouseMotion).relative.length_squared() > 0.0) \
			or event is InputEventMouseButton:
		_cursor_idle = 0.0
		if Input.mouse_mode == Input.MOUSE_MODE_HIDDEN:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _update_cursor(delta: float) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var win := get_window()
	var is_fs := Settings.fullscreen or (win != null and (win.mode == Window.MODE_FULLSCREEN or win.mode == Window.MODE_EXCLUSIVE_FULLSCREEN))
	if not is_fs:
		_cursor_idle = 0.0
		if Input.mouse_mode == Input.MOUSE_MODE_HIDDEN:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return
	_cursor_idle += delta
	if _cursor_idle >= CURSOR_IDLE_SECONDS and Input.mouse_mode != Input.MOUSE_MODE_HIDDEN:
		Input.mouse_mode = Input.MOUSE_MODE_HIDDEN


func _unhandled_input(event: InputEvent) -> void:
	if menu.is_open() or state != State.RIDE:
		return
	if hud != null and hud.ride_phone != null and hud.ride_phone.is_typing():
		return
	if not (event is InputEventKey or event is InputEventJoypadButton or event is InputEventJoypadMotion or event is InputEventAction):
		return
	if event.is_action_pressed("indora_pause"):
		get_viewport().set_input_as_handled()
		if hud != null and hud.ride_phone != null and hud.ride_phone.is_open():
			hud.ride_phone.close_phone()
		else:
			open_pause()
	elif event.is_action_pressed("indora_help"):
		_pause()
		menu.open(HelpScreen.new())
	elif event.is_action_pressed("indora_workouts"):
		_pause()
		menu.open(WorkoutScreen.new())
	elif event.is_action_pressed("indora_camera"):
		_cycle_camera()
	elif event.is_action_pressed("indora_debug_camera"):
		_debug_cam = (_debug_cam + 1) % DEBUG_CAMS.size()
		set_camera(DEBUG_CAMS[_debug_cam])
	elif event.is_action_pressed("indora_power_up", true):      # held: repeats
		var step := 50 if Input.is_key_pressed(KEY_SHIFT) else 10
		trainer.sim_power = minf(TrainerService.SIM_MAX_POWER, trainer.sim_power + step)
		trainer.sim_coast = false
		if trainer.mode == TrainerService.Mode.ERG:
			trainer.set_erg_target(trainer.erg_target + step)
	elif event.is_action_pressed("indora_power_down", true):
		var step := 50 if Input.is_key_pressed(KEY_SHIFT) else 10
		trainer.sim_power = maxf(0.0, trainer.sim_power - step)
		if trainer.mode == TrainerService.Mode.ERG:
			trainer.set_erg_target(trainer.erg_target - step)
	elif event.is_action_pressed("indora_coast") and trainer.simulated:
		trainer.sim_coast = not trainer.sim_coast
	elif event.is_action_pressed("indora_erg"):
		trainer.toggle_erg()
	elif event.is_action_pressed("indora_skip"):
		wplayer.skip()
	elif event.is_action_pressed("indora_bias_up"):
		wplayer.bias = minf(1.5, wplayer.bias + 0.05)
	elif event.is_action_pressed("indora_bias_down"):
		wplayer.bias = maxf(0.5, wplayer.bias - 0.05)
	elif event.is_action_pressed("indora_rescan"):
		trainer.rescan()
	elif event.is_action_pressed("indora_time_back"):
		sky.hour -= 0.25
	elif event.is_action_pressed("indora_time_fwd"):
		sky.hour += 0.25
	elif event.is_action_pressed("indora_time_auto"):
		sky.auto_advance = not sky.auto_advance
	elif event.is_action_pressed("indora_harder"):
		trainer.difficulty = minf(1.0, trainer.difficulty + 0.1)
		Settings.difficulty = trainer.difficulty
		hud.show_banner(trainer.mode_text(), 1.5)
	elif event.is_action_pressed("indora_easier"):
		trainer.difficulty = maxf(0.0, trainer.difficulty - 0.1)
		Settings.difficulty = trainer.difficulty
		hud.show_banner(trainer.mode_text(), 1.5)
	elif event.is_action_pressed("indora_gear_up"):
		if trainer.virtual_shifting and trainer.mode == TrainerService.Mode.SIM:
			trainer.shift_up()
	elif event.is_action_pressed("indora_gear_down"):
		if trainer.virtual_shifting and trainer.mode == TrainerService.Mode.SIM:
			trainer.shift_down()
	elif event.is_action_pressed("indora_virtual_shift"):
		var on := not trainer.virtual_shifting
		trainer.set_virtual_shifting(on)
		Settings.virtual_shifting = on
		Settings.save_settings()
		hud.show_banner((tr("VSHIFT_ON") % [trainer.virtual_gear, trainer.gear_count()]) if on else tr("VSHIFT_OFF"), 1.8)
	elif event.is_action_pressed("indora_fan_mode"):
		var next_mode := trainer.cycle_fan_mode()
		Settings.fan_config = trainer.fan.config.duplicate()
		Settings.save_settings()
		hud.show_banner(tr("FAN_BANNER_MODE") % tr(FanControl.mode_name_key(next_mode)), 1.5)
	elif event.is_action_pressed("indora_fan_up", true):
		var pct := trainer.step_fan_power(1)
		Settings.fan_config = trainer.fan.config.duplicate()
		Settings.save_settings()
		hud.show_banner(tr("FAN_BANNER_POWER") % pct, 1.5)
	elif event.is_action_pressed("indora_fan_down", true):
		var pct := trainer.step_fan_power(-1)
		Settings.fan_config = trainer.fan.config.duplicate()
		Settings.save_settings()
		hud.show_banner(tr("FAN_BANNER_POWER") % pct, 1.5)
	elif event.is_action_pressed("indora_hud"):
		hud.visible = not hud.visible
	elif event.is_action_pressed("indora_chat") and Settings.online_chat and online.status == OnlineRide.Status.ONLINE:
		get_viewport().set_input_as_handled()
		hud.visible = true
		hud.online_panel.open_chat()
	elif event.is_action_pressed("indora_phone") and hud.ride_phone != null:
		get_viewport().set_input_as_handled()
		hud.visible = true
		hud.ride_phone.toggle_phone()
	elif event.is_action_pressed("indora_meet_mute"):
		get_viewport().set_input_as_handled()
		if meeting_ctrl != null and bool(meeting_ctrl.state.get("in_meeting", false)):
			meeting_ctrl.toggle_mute()
	elif event.is_action_pressed("indora_screenshare"):
		get_viewport().set_input_as_handled()
		_toggle_screenshare()
	elif event.is_action_pressed("indora_screenshare_size"):
		get_viewport().set_input_as_handled()
		if hud != null and hud.screenshare_view != null and hud.screenshare_view.active:
			hud.screenshare_view.cycle_size()
	elif event.is_action_pressed("indora_screenshot"):
		get_viewport().set_input_as_handled()
		if screenshots.capture_manual(stats.seconds(), _capture_viewport_image):
			hud.show_banner(tr("SCREENSHOT_TAKEN"), 1.5)
	elif event.is_action_pressed("indora_uturn"):
		get_viewport().set_input_as_handled()
		_request_uturn()
	elif event.is_action_pressed("indora_turn_switch"):
		get_viewport().set_input_as_handled()
		_request_turn_switch(1)
	elif event.is_action_pressed("indora_follow"):
		get_viewport().set_input_as_handled()
		if hud.offer.visible:      # later the pause menu does it, so that no stray key moves the rider
			ride_along()
	elif event.is_action_pressed("indora_veloretro"):
		get_viewport().set_input_as_handled()
		toggle_veloretro()


## Toggles véloretro CRT mode during an active ride; never available in menus or at start.
func toggle_veloretro() -> bool:
	if state != State.RIDE or menu.is_open() or veloretro == null:
		return false
	return veloretro.toggle()


func _cycle_camera() -> void:
	var i := GAME_CAMS.find(cam_name)
	set_camera(GAME_CAMS[(i + 1) % GAME_CAMS.size()])
	Settings.camera = cam_name
	Settings.save_settings()
	hud.show_banner(tr("CAM_" + cam_name.to_upper()), 1.5)


func _on_shifter_status(text: String) -> void:
	Settings.virtual_shifting = trainer.virtual_shifting
	if hud != null:
		hud.set_shifter_status(text)


func _on_fan_changed(percent: int, mode: String, connected: bool) -> void:
	if hud != null:
		hud.set_fan_status(percent, mode, connected)


func _on_gear_changed(gear: int, _ratio: float) -> void:
	Settings.set_bike_gear(physics.bike_type, gear)
	Settings.virtual_shifting = trainer.virtual_shifting
	if hud != null:
		hud.set_gear(gear, true, trainer.gear_count(), trainer.virtual_gear_detail())
	if sound != null and state == State.RIDE and not _paused:
		sound.play_shift()


## Android: the back button does what Esc does, and a ride pauses when the app
## leaves the screen.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and state == State.RIDE:
		_write_journal()
	if not Mobile.active or menu == null:
		return
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:
		if menu.is_open():
			_emit_ui_action("ui_cancel")
		elif touch != null and touch.close_sheet():
			pass
		elif state == State.RIDE:
			_emit_ui_action("indora_pause")
	elif what == NOTIFICATION_APPLICATION_PAUSED:
		if state == State.RIDE and not menu.is_open():
			open_pause()
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		if not trainer.bluetooth_allowed:      # perhaps back from the settings that allow it
			trainer.rescan()


func _on_shifter_action(action: String) -> void:
	if menu.is_open():
		var ui_map := {
			"nav_up": "ui_up", "nav_down": "ui_down",
			"nav_left": "ui_left", "nav_right": "ui_right",
			"confirm": "ui_accept", "back": "ui_cancel",
		}
		if ui_map.has(action):
			_emit_ui_action(str(ui_map[action]))
		return
	if state != State.RIDE:
		return
	match action:
		"camera":
			_cycle_camera()
		"menu", "back":
			open_pause()
		"nav_left":
			_request_turn_switch(-1)
		"nav_right":
			_request_turn_switch(1)
		"nav_down":
			_request_uturn()


const UTURN_WAIT := 8.0      # seconds a U-turn waits at most for others to go past


func _request_uturn() -> bool:
	if state != State.RIDE or _paused or _waiting or route == null or navigator.is_maneuvering():
		return false
	if route.is_water():
		hud.show_banner(tr("NAV_NO_UTURN_WATER"), 1.6)
		return false
	if route.surface_at(distance) == RidePhysics.SURFACE_TRAIL:
		hud.show_banner(tr("NAV_NO_UTURN_TRAIL"), 1.6)
		return false
	Sfx.cue("tick")
	hud.show_banner(tr("NAV_UTURN"), 1.6)
	navigator.uturn_due = UTURN_WAIT
	_try_uturn()
	return true


## Turns round once those who are too close to stop have gone past.
func _try_uturn() -> void:
	var turn := navigator.crossing(distance, physics.speed)
	if navigator.uturn_due <= 0.0 or traffic.can_turn(turn, traffic.player) and vehicles.can_turn(turn):
		navigator.start_uturn(route, distance, _lane * route.lane_scale(distance), physics.speed)


func _can_choose_turn() -> bool:
	return state == State.RIDE and not _paused and not _waiting and route != null and not route.is_water()


func _request_turn_switch(step := 1) -> bool:
	if _can_choose_turn() and navigator.switch_direction(step):
		Sfx.cue("tick")
		return true
	return false


## A direction tapped or clicked in the ride display.
func choose_turn(option: int) -> void:
	if _can_choose_turn() and navigator.choose(option):
		Sfx.cue("tick")


## Seamlessly switches the active Route after a U-turn or junction branch while
## preserving total ridden distance, stats, FIT recording and nearby traffic.
func _switch_route(handoff: Dictionary) -> void:
	if handoff.is_empty():
		return
	var new_route: Route = handoff.route
	var new_d: float = float(handoff.d)
	var ridden := distance - _start_distance
	var shift := new_d - distance - navigator.turn_length()
	var lap_goes_on := _lap_valid and _same_way_so_far(route, new_route, route.lap_pos(distance), new_d)
	_route_laps[route.id] = laps
	var none: Array[float] = []
	laps = _route_laps.get(new_route.id, none)
	route = new_route
	_route_index = int(handoff.index)
	distance = new_d
	_prev_distance = new_d
	_start_distance = new_d - ridden
	_lane = float(handoff.get("lane", 1.6))
	_lane_v = 0.0
	_turn = 0.0
	_swerve = 0.0
	_lap_index = route.lap_index(distance)
	_prev_lap_pos = route.lap_pos(distance) - AT_START
	if not lap_goes_on:
		_start_lap(route.lap_pos(distance) < 1.0)      # from the start line it is a whole lap
	_seg_active = {}
	_last_y = route.height(distance)
	_nav_state = {}
	_place_finish()
	if ride_effects != null:
		ride_effects.reset()
	_notify_route_changed()
	_call_ghost()
	if partner:
		if _partner_on == PartnerOn.ROUTE and partner.nav.turn_route() == route:
			_partner_on = PartnerOn.LAST_ROUTE      # still to come
			_turn_shift = shift
		else:
			_partner_on = PartnerOn.ROUTE if partner.route == route else PartnerOn.ANOTHER
		_partner_near = route.closest(partner.avatar.global_position, distance, 60.0)
	if traffic:
		traffic.remap_route(route, distance)
	if vehicles:
		vehicles.remap_route(route, distance)
	if dog_walkers:
		dog_walkers.remap_route(route, distance)
	if physics.bike_type == RidePhysics.BIKE_ROAD and route.surface_at(distance) == RidePhysics.SURFACE_TRAIL:
		hud.show_banner("⚠  " + tr("NAV_TRAIL_BIKE_WARN"), 2.8)


## Whether both routes led along the same roads from the start line to here, so
## that a lap begun on the first one can be finished on the second.
func _same_way_so_far(old: Route, new: Route, old_d: float, new_d: float) -> bool:
	if absf(new_d - old_d) > 2.0 * RideNavigator.COMMIT_DIST + 20.0:
		return false
	var d := 0.0
	while d <= old_d:
		var a := old.road_at(d)
		var b := new.road_at(d)
		if a.is_empty() or b.is_empty() or a.road != b.road or a.sign != b.sign:
			return false
		var apart := absf(float(a.s) - float(b.s))
		if minf(apart, absf(world.roads[a.road].length - apart)) > 20.0:
			return false
		d += 25.0
	return true


## The pace partner takes the player's turn at the junction ahead as well, before them or
## after them. Past it already, they ride on.
func _tell_partner() -> void:
	if partner == null:
		return
	if _partner_on == PartnerOn.ROUTE and not partner.nav.is_maneuvering() and not partner.is_turning():
		partner.nav.take_turn_of(navigator, _partner_gap())
	elif _partner_on == PartnerOn.NEXT_ROUTE and navigator.turn_route() != partner.route:
		_partner_on = PartnerOn.ANOTHER      # the player goes another way after all


## Whether the player and the partner take the same turn at a junction and at least one of
## them has begun it: they ride one behind the other there.
func _turn_together() -> bool:
	if partner == null or _partner_on == PartnerOn.ANOTHER or navigator.mode == RideNavigator.Mode.UTURN:
		return false
	return _partner_on != PartnerOn.ROUTE or partner.nav.turn_route() != null \
			and partner.nav.turn_route() == navigator.turn_route() and (navigator.is_maneuvering() or partner.nav.is_maneuvering())


## The pace partner turns round with the player, after slowing down and once nobody is in
## the way. And should the road of one who has missed a turn become the player's again, they
## are back.
func _turn_partner() -> void:
	if partner == null or partner.nav.is_maneuvering() or _partner_on != (PartnerOn.ROUTE if navigator.is_maneuvering() else PartnerOn.ANOTHER):
		return
	var to := {route = route, d = distance}
	var spot := {}
	if navigator.is_maneuvering():
		partner.nav.reset()
		to = navigator.turn_target()
		spot = partner.route.spot_on(to.route, partner.distance, 1.0, to.d)
		var gap := partner.distance - distance
		if spot.is_empty() or absf(float(spot.d) - float(to.d)) > absf(gap) + 40.0:
			spot = {d = float(to.d) - gap, dir = -1.0}      # the routes have parted there: as far along the new one
	elif _partner_user.route == route:
		spot = {d = _partner_user.d, dir = _partner_user.dir}
	if spot.is_empty() or partner.avatar.global_position.distance_to(to.route.place(spot.d)) > PacePartner.TURN_FAR - 2.0:
		_partner_on = PartnerOn.ANOTHER
		return
	if float(spot.dir) < 0.0 and not _can_partner_turn_round():
		return
	_partner_on = PartnerOn.NEXT_ROUTE if navigator.is_maneuvering() else PartnerOn.ROUTE
	_partner_near = partner.distance
	partner.turn_onto(to.route, spot.d)


## Slows the partner down for a U-turn and tells whether they have the road to themselves.
func _can_partner_turn_round() -> bool:
	var me := _partner_user
	var players := Rect2()
	if navigator.is_maneuvering():
		# Not right in front of a player who still goes straight on.
		var at := _on_course(physics.speed)
		if at.z > 0.5 * physics.speed and at.y > 0.5 and me.d > at.x and me.d < at.x + 5.0:
			return false
		players = navigator.crossing(distance, physics.speed)
	_partner_brakes = true
	_partner_turn_at = route.place(me.d)
	# On their way back they wait for the player to be through.
	if partner.physics.speed > PacePartner.TURN_SPEED + 0.1 \
			or players.has_area() and me.d > players.position.x - PacePartner.TURN_ROOM and me.d < players.end.x + 4.0:
		return false
	var turn := _partner_crossing()
	return traffic.can_turn(turn, me) and vehicles.can_turn(turn)


## The part of the road the partner takes up for a U-turn, like RideNavigator.crossing(): all
## of it, as they still swing over when they are on the way back already.
func _partner_crossing() -> Rect2:
	if partner == null or _partner_turn_at == Vector3.INF:
		return Rect2()
	var at := route.beside(_partner_turn_at, partner.distance if partner.route == route else _partner_near).x
	return Rect2(at - PacePartner.TURN_ROOM, RideNavigator.OTHER_SIDE.x, 2.0 * PacePartner.TURN_ROOM, -2.0 * RideNavigator.OTHER_SIDE.x)


## A partner who missed the turn comes after the player, once nobody sees them.
func _bring_partner_back() -> void:
	if _partner_on != PartnerOn.ANOTHER:
		return
	var at := partner.avatar.global_position
	if navigator.is_maneuvering() or camera.is_position_in_frustum(at) and at.distance_to(camera.global_position) < 150.0:
		return
	var gap := clampf(-_partner_gap(), 12.0, 40.0)
	while gap < 120.0 and (not traffic.is_free(distance - gap) or vehicles.anyone_near(distance - gap, 14.0)):
		gap += 6.0
	partner.turn_onto(route, distance - gap, false)
	_partner_on = PartnerOn.ROUTE


## Metres from the player to the pace partner, ahead positive.
func _partner_gap() -> float:
	var me := distance + navigator.ridden()
	var they := partner.distance + partner.nav.ridden()
	match _partner_on:
		PartnerOn.NEXT_ROUTE:
			return they - (float(navigator.turn_target().d) if navigator.is_maneuvering() else me + _turn_shift)
		PartnerOn.LAST_ROUTE:
			return they + _turn_shift - me
		PartnerOn.ANOTHER:
			return -partner.avatar.global_position.distance_to(rider.global_position)
	return they - me


func _emit_ui_action(action_name: String) -> void:
	var press := InputEventAction.new()
	press.action = action_name
	press.pressed = true
	Input.parse_input_event(press)
	var release := InputEventAction.new()
	release.action = action_name
	release.pressed = false
	Input.parse_input_event(release)


# --- Simulation ---------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	var t_us := Time.get_ticks_usec()
	_physics_frame(delta)
	_script_us += Time.get_ticks_usec() - t_us


func _physics_frame(delta: float) -> void:
	if state == State.HOME:
		trainer.update(0.0, delta)     # flat and easy
		trainer.update_fan(0.0, false, false, delta)
		return
	_send_online(delta)
	if _paused:
		trainer.update(0.0, delta)
		trainer.update_fan(0.0, false, true, delta)
		_prev_distance = distance
		return
	if _waiting:
		# Standing at the start until the first pedal stroke.
		trainer.update(_grade(distance), delta)
		trainer.update_fan(0.0, false, false, delta)
		physics.speed = 0.0
		_prev_distance = distance
		_step_traffic(delta, 0.0)
		if trainer.power >= START_WATTS:
			_waiting = false
			hud.set_waiting(false)
			_catch_up_with_group()
			Sfx.cue("go")
		return
	var water := route.is_water()
	var grade := _grade(distance)
	physics.set_surface(route.surface_at(distance))
	if water:
		physics.turbulence = (route as WaterRoute).wild_at(distance)
	trainer.update(grade, delta)
	_update_workout(delta)
	_update_draft(delta)
	physics.step(trainer.power, grade, delta)
	trainer.update_fan(_ground_speed(), true, false, delta)
	_desired_speed = lerpf(_desired_speed, _free_speed(grade), 1.0 - exp(-delta))
	if _debug_uturn_t >= 0.0 and ride_time >= _debug_uturn_t:
		_debug_uturn_t = -1.0
		_request_uturn()
	if navigator.is_maneuvering():
		_nav_state = navigator.step_maneuver(physics.speed, delta)
		physics.limit_speed(float(_nav_state.get("speed_cap", INF)), delta, 4.5)
		var move_v := maxf(physics.speed, 2.8 if navigator.mode == RideNavigator.Mode.UTURN else 1.2)
		_start_distance -= move_v * delta
		_prev_distance = distance
		_rear_slip = float(_nav_state.get("rear_slip", 0.0))
		if physics.speed > 0.3 or trainer.power > 0.0:
			_count_ride(delta)
		if physics.speed > 0.1 or move_v > 0.1:
			ride_time += delta
		var nav_pos: Vector3 = _nav_state.get("pos", Vector3.ZERO) as Vector3
		var y_nav := nav_pos.y
		if y_nav > _last_y and not water:
			climbed += y_nav - _last_y
		_last_y = y_nav
		var at := _on_course(physics.speed)
		if at.z > 0.5 * physics.speed:      # still going along behind others
			physics.limit_speed(_speed_behind(at.x, at.y), delta, 5.0)
		if _partner_on == PartnerOn.NEXT_ROUTE or _turn_together():
			physics.limit_speed(Traffic.follow_speed(_partner_gap(), partner.physics.speed), delta, 5.0)
		_step_traffic(delta, physics.speed)
		if navigator.mode == RideNavigator.Mode.UTURN:
			_turn_partner()
		if bool(_nav_state.get("done", false)):
			_switch_route(navigator.pop_handoff())
		_step_companions(delta)
		_record(delta, nav_pos)
		return
	# Hairpins and turns at a junction: the rider brakes for them (and on the trainer it simply eases off).
	physics.limit_speed(minf(route.corner_speed(distance, physics.speed), navigator.approach_speed()), delta)
	# The same behind a slower vehicle, or a rider there is no room to pass.
	if not water:
		physics.limit_speed(_speed_behind(distance, _lane), delta, 5.0)
	if _turn_together():
		physics.limit_speed(Traffic.follow_speed(_partner_gap(), partner.physics.speed), delta, 5.0)
	if physics.speed > 0.3 or trainer.power > 0.0:
		_count_ride(delta)
	_prev_distance = distance
	distance += _ground_speed() * delta        # unwrapped; road lookups wrap
	if physics.speed > 0.1:
		ride_time += delta
	var pos := route.position(distance)
	var y := pos.y
	if y > _last_y and not water:       # a river run starts again at the top
		climbed += y - _last_y
	_last_y = y
	if not water:
		navigator.update_approach(route, distance, _lane * route.lane_scale(distance), physics.speed, delta)
		if _debug_turn_idx >= 0 and navigator.has_choice():
			navigator.selected_idx = clampi(_debug_turn_idx, 0, navigator.active_options.size() - 1)
			_debug_turn_idx = -1
		_tell_partner()
		var lat_a := physics.speed * physics.speed * absf(_curv)
		var slip_k := smoothstep(8.5, 14.5, physics.speed) * smoothstep(3.8, 7.5, lat_a)
		_rear_slip = -signf(_curv) * 0.14 * slip_k
		if navigator.uturn_due > 0.0 and not navigator.is_maneuvering():
			navigator.uturn_due -= delta
			_try_uturn()
	else:
		_rear_slip = 0.0
	_step_traffic(delta, physics.speed)
	_step_companions(delta)
	_track_progress(delta)
	_step_coach(delta)
	_record(delta, pos)


## Highest speed behind the vehicles and riders in front of somebody at `d` in `lane`.
func _speed_behind(d: float, lane: float) -> float:
	return minf(vehicles.speed_behind(d, 1.0, lane * route.lane_scale(d), physics.speed), traffic.speed_behind(d, lane))


## The speed the player's power settles at here with nobody in front to brake for or to
## draft, no faster than the bends allow.
func _free_speed(grade: float) -> float:
	if route.is_water():
		return physics.speed
	var draft := physics.draft_factor
	physics.draft_factor = 1.0
	var v := physics.steady_speed(trainer.power, grade)
	physics.draft_factor = draft
	return minf(v, route.corner_speed(distance, v))


func _step_companions(delta: float) -> void:
	if partner:
		var least := partner.physics.speed - 5.0 * delta
		if _partner_on == PartnerOn.ANOTHER:
			_turn_partner()
			_bring_partner_back()
		var from := partner.route
		var turned := partner.distance + partner.nav.turn_length()
		partner.step(partner.route, delta)
		if partner.route != from:      # they are through the junction
			if _partner_on == PartnerOn.ROUTE:
				_turn_shift = partner.distance - turned
				_partner_on = PartnerOn.NEXT_ROUTE
			elif partner.route == route:
				_partner_on = PartnerOn.ROUTE
		if _partner_brakes:
			_partner_brakes = false
			partner.physics.limit_speed(PacePartner.TURN_SPEED, delta, PacePartner.TURN_BRAKE)
		_show_partner()
		partner.physics.limit_speed(traffic.speed_behind_all(_partner_user), delta, 5.0)
		if _turn_together():
			var gap := -_partner_gap()
			if gap > -0.3:      # side by side as well: one of the two has to
				partner.physics.limit_speed(Traffic.follow_speed(maxf(gap, 0.3), physics.speed), delta, 5.0)
		elif _partner_on == PartnerOn.NEXT_ROUTE:
			# Behind a player in a wide arc, who is not as far yet as the turn says, or further.
			var to := navigator.turn_target()
			var along: float = to.route.beside(rider.global_position, to.d).x
			for lead: float in [to.d, along]:
				partner.physics.limit_speed(Traffic.follow_speed(lead - partner.distance, physics.speed), delta, 5.0)
		partner.physics.speed = maxf(partner.physics.speed, least)      # two reasons to brake don't add up
		if absf(_partner_gap()) < 25.0:
			_partner_time += delta
	if ghost:
		ghost.update(ride_time - _lap_start, delta)


## Whether the partner is within `reach` metres and has to make the room beside the player:
## always, unless the player is passing them.
func _partner_makes_room(reach: float) -> bool:
	return partner != null and absf(_partner_gap()) < reach and not (traffic.player.out and _lane < partner.lane)


## Where the player is on the course, also while turning off it: metres along it, lane, and
## the speed along it.
func _on_course(speed: float) -> Vector3:
	if not navigator.is_maneuvering() or _nav_state.is_empty():
		return Vector3(distance, _lane, speed)
	var at := route.beside(_nav_state.pos, distance)
	var fwd: Vector3 = route.road_frame(at.x)[1]
	return Vector3(at.x, at.y / route.lane_scale(at.x), speed * (_nav_state.flat as Vector3).dot(fwd))


## Everyone else on the road. They all know of each other: motor vehicles keep
## clear of riders and walkers, riders of each other and of the vehicles.
func _step_traffic(delta: float, speed: float) -> void:
	if traffic == null:
		return
	var riders: Array[VehicleTraffic.RoadUser] = []
	if partner:
		_partner_user.want = partner.physics.steady_speed(partner.power, partner.route.grade(partner.distance))
		_show_partner()
		riders.append(_partner_user)
	if online.is_active():
		riders.append_array(online.remotes.road_users(_route_index, distance, route.length))
	traffic.vehicles = vehicles
	traffic.others = riders
	traffic.walkers = dog_walkers.road_users()
	dog_walkers.vehicles = vehicles
	dog_walkers.traffic = traffic
	var at := _on_course(speed)
	var turns: Array[Rect2] = [navigator.crossing(distance, speed), _partner_crossing()]
	if partner and _partner_on == PartnerOn.ROUTE:
		turns.append(partner.nav.crossing(partner.distance, partner.physics.speed))
	if partner and not partner.is_turning():
		_partner_turn_at = Vector3.INF      # said anew as long as they are about to
	traffic.crossings = turns
	vehicles.crossings = turns
	# Whoever is on the way to the verge has the others behind them, until they are off the road.
	var off := navigator.is_maneuvering() and absf(at.y * route.lane_scale(at.x)) >= 4.0
	traffic.player.turning = 0.0 if off else navigator.turns_to(speed)
	if partner:                             # they turn together, or one after the other
		var u := _partner_user
		u.mate = traffic.player if _turn_together() else null
		u.turning = partner.nav.turns_to(partner.physics.speed)
		if partner.is_on_way() and (absf(u.lane * route.lane_scale(u.d)) >= 4.0 if _partner_on == PartnerOn.ROUTE else u.route == route):
			u.turning = 0.0
		elif u.turning == 0.0 and absf(_partner_gap()) < PacePartner.TURN_FAR:
			u.turning = traffic.player.turning
	vehicles.turning = traffic.player.turning
	traffic.step(delta, at.x, at.z, at.y)
	dog_walkers.step(delta, at.x, at.z)
	vehicles.step(delta, at.x, at.z, at.y, traffic.road_users())


## The partner as the others see them: on the player's route wherever that goes along the
## road they are on, whichever way round.
func _show_partner() -> void:
	var u := _partner_user
	u.route = partner.route
	u.d = partner.distance + partner.nav.ridden()
	u.dir = 1.0
	u.lane = partner.lane
	u.speed = partner.physics.speed
	u.on_way = Callable()
	if partner.is_on_way():
		var near := distance + navigator.ridden() + _partner_gap() if _partner_on != PartnerOn.ANOTHER else _partner_near
		var spot := route.beside(partner.way.pos, near)
		_partner_near = spot.x
		var along := (partner.way.flat as Vector3).dot(route.road_frame(spot.x)[1])
		if _partner_on != PartnerOn.ROUTE and (along < 0.97 or absf(spot.y) > 4.0):
			u.on_way = partner.nav.way_ahead      # still to come onto the player's road, from another one
			return
		u.route = route      # like the player, see _on_course
		u.d = spot.x
		u.lane = spot.y / route.lane_scale(spot.x)
		u.speed *= maxf(along, 0.0)
		return
	if partner.route == route:
		return
	var fr := partner.route.road_frame(partner.distance)
	var aside := (fr[2] as Vector3) * (partner.lane * partner.route.lane_scale(partner.distance))
	var at := route.joins((fr[0] as Vector3) + aside, fr[1], int(partner.route.road_at(partner.distance).road), _partner_near)
	_partner_near = at.near
	if at.has("d"):
		u.route = route
		u.d = at.d
		u.dir = at.dir
		u.lane = float(at.lane) * u.dir / route.lane_scale(u.d)


func _update_draft(delta := 0.0) -> void:
	if route == null or route.is_water():
		_drafting = 0.0
		_draft_source = ""
		_draft_label = ""
		_draft_boosted = false
		_follow_real_t = 0.0
		physics.draft_factor = 1.0
		trainer.set_resistance_model(physics.crr, physics.wind_resistance_coefficient())
		return
	var f := 1.0
	var src := ""
	var lbl := ""
	var boosted := false
	if partner:
		var fp := PacePartner.draft_factor(_partner_gap())
		if fp < f:
			f = fp
			src = "partner"
	if traffic:
		var fn := PacePartner.draft_factor(traffic.draft_gap(distance, _lane))
		if fn < f:
			f = fn
			src = "npc"
			lbl = "HUD_DRAFT_RIDER"
	if vehicles:
		var vi := vehicles.draft_info(distance, _lane * route.lane_scale(distance), route)
		var fv := float(vi.factor)
		if fv < f:
			f = fv
			src = "vehicle"
			lbl = _vehicle_draft_key(str(vi.kind))
	var on_real := false
	if online.is_active():
		var ri := online.remotes.draft_info(rider.global_position, _road_frame(distance)[1], 10.5)
		var rgap := float(ri.gap)
		if rgap < INF:
			on_real = true
			_follow_real_t = move_toward(_follow_real_t, 1.0, delta / 2.5)
			var fr := RemoteRiders.follow_draft_factor(rgap, _follow_real_t)
			if fr < f:
				f = fr
				src = "real"
				lbl = str(ri.name)
				boosted = _follow_real_t > 0.25
	if not on_real:
		_follow_real_t = move_toward(_follow_real_t, 0.0, delta / 2.5)
	var smooth_f := lerpf(physics.draft_factor, f, 1.0 - exp(-delta * 4.5)) if delta > 0.0 else f
	if absf(smooth_f - f) < 0.002:
		smooth_f = f
	_drafting = 1.0 - smooth_f
	if src != "":
		_draft_source = src
		_draft_label = lbl
		_draft_boosted = boosted
	elif _drafting <= 0.01:
		_draft_source = ""
		_draft_label = ""
		_draft_boosted = false
	physics.draft_factor = smooth_f
	trainer.set_resistance_model(physics.crr, physics.wind_resistance_coefficient() * smooth_f)


static func _vehicle_draft_key(kind: String) -> String:
	match kind:
		VehicleModel.KIND_SUV:
			return "HUD_DRAFT_SUV"
		VehicleModel.KIND_SPORTBIKE, VehicleModel.KIND_DIRTBIKE:
			return "HUD_DRAFT_MOTO"
		_:
			return "HUD_DRAFT_CAR"


const AT_START := 0.05        # metres: a section also counts for a rider put down right on its start


## A new lap from here on; it only counts when it starts at the line.
func _start_lap(valid: bool) -> void:
	_lap_start = ride_time
	_lap_valid = valid
	_ghost_rec = PackedFloat32Array([0.0])


## Laps, segments, the ghost recording and live power records.
func _track_progress(delta: float) -> void:
	var lp := route.lap_pos(distance)
	var li := route.lap_index(distance)
	if li == _lap_index and _lap_valid:
		while _ghost_rec.size() * GhostRider.STEP <= lp:
			_ghost_rec.append(ride_time - _lap_start)
	if li > _lap_index:
		if _lap_valid:
			_finish_lap(ride_time - _lap_start)
			var target := int(ride_options.get("laps", 0))
			var big := target > 0 and laps.size() == target
			finish.cheer(big, rider.global_position, -rider.global_basis.z, physics.speed)
			if not route.is_water():
				rider.celebrate(big)
		_lap_index = li
		_start_lap(true)
		_seg_active = {}
		_prev_lap_pos = -AT_START
	if finish != null and not route.is_water():
		var rem := route.length - lp
		finish.set_tape_ready(_lap_valid and lp > 1.0 and rem > 0.0 and rem <= FinishLine.TAPE_APPROACH)
	# Segments (they never cross the start line).
	if _seg_active.is_empty():
		for sg: Dictionary in route.segments:
			if _prev_lap_pos < float(sg.a) and lp >= float(sg.a) and lp < float(sg.b):
				_seg_active = sg
				_seg_start = ride_time
				hud.show_banner(tr(sg.name_key), 2.5, tr("SEG_GO"))
				Sfx.cue("go", -4.0)
				if str(sg.get("kind", "")) == "climb":
					_trigger_coach("climb")
	elif lp >= float(_seg_active.b) or lp < _prev_lap_pos:
		if lp >= float(_seg_active.b):
			_finish_segment(_seg_active, ride_time - _seg_start)
		_seg_active = {}
	_prev_lap_pos = lp
	# Live power records (once per duration and ride).
	_record_check -= delta
	if _record_check <= 0.0:
		_record_check = 2.0
		for d: int in [5, 60, 300, 1200]:
			if stats.seconds() >= d and not _announced.has(d):
				var b := roundi(stats.best_avg(d))      # whole watts, like the records
				if history.beats("p%d" % d, b):
					_announced[d] = b
					hud.show_banner(tr("LIVE_POWER_RECORD") % Charts.dur_label(d), 5.0, "%d W" % b)
					Sfx.cue("record")
					_trigger_coach("record", {record_label = tr("LIVE_POWER_RECORD") % Charts.dur_label(d)})


func _finish_lap(t: float) -> void:
	laps.append(t)
	_ghost_rec.append(t)
	var key := "lap:" + route.id
	# Open water goes somewhere else every time: only this ride's laps compare.
	var best := 0.0 if route.water == WaterRoute.OPEN else history.best(key)
	for l in laps.slice(0, laps.size() - 1):
		best = l if best <= 0.0 else minf(best, l)
	var title := tr("LAP_DONE") % laps.size()
	if best > 0.0 and t < best:
		hud.show_banner(tr("LAP_RECORD"), 5.0, tr("LAP_TIME_VS") % [Ui.fmt_duration(t), Ui.fmt_duration(best)])
		Sfx.cue("record")
		_trigger_coach("record", {record_label = tr("LAP_RECORD")})
	else:
		var sub := Ui.fmt_duration(t) if best <= 0.0 else tr("LAP_TIME_VS") % [Ui.fmt_duration(t), Ui.fmt_duration(best)]
		hud.show_banner(title, 4.0, sub)
		Sfx.cue("lap")
	# A faster lap becomes the ghost (for the next lap and the next ride).
	if not route.is_water() and (_ghost_best <= 0.0 or t < _ghost_best):
		if ghost and t < ghost.lap_time:
			_ghost_beaten = true
		_ghost_best = t
		_ghost_laps[route.id] = _ghost_rec
		_call_ghost()
	var target := int(ride_options.get("laps", 0))
	if target > 0 and laps.size() == target:
		hud.show_banner(tr("ROUTE_DONE"), 6.0, tr(Mobile.text_key("ROUTE_DONE_SUB")))
		Sfx.cue("done")


func _finish_segment(sg: Dictionary, t: float) -> void:
	var id := str(sg.id)
	_seg_times[id] = minf(float(_seg_times.get(id, INF)), t)
	var best := history.best("seg:" + id)
	if best > 0.0 and t < best:
		hud.show_banner(tr("SEG_RECORD") % tr(sg.name_key), 5.0, tr("LAP_TIME_VS") % [Ui.fmt_duration(t), Ui.fmt_duration(best)])
		Sfx.cue("record")
		_trigger_coach("record", {record_label = tr("SEG_RECORD") % tr(sg.name_key)})
	else:
		var sub := Ui.fmt_duration(t) if best <= 0.0 else tr("LAP_TIME_VS") % [Ui.fmt_duration(t), Ui.fmt_duration(best)]
		hud.show_banner(tr("SEG_DONE") % tr(sg.name_key), 4.0, sub)
		Sfx.cue("lap")


# --- HUD data -------------------------------------------------------------------------

## The head of the route card: route, how far on it, lap, its time and the best one.
func route_head() -> Dictionary:
	var here: Array = Settings.distance_text(route.lap_pos(distance), 2)
	var total: Array = Settings.distance_text(route.length, 2)
	var target := int(ride_options.get("laps", 0))
	var lap_no := laps.size() + 1
	var best := history.best("lap:" + route.id)
	for l in laps:
		best = l if best <= 0.0 else minf(best, l)
	return {
		name = tr(route.name_key), at = "%s / %s %s" % [here[0], total[0], total[1]],
		lap = (tr("HUD_LAP_OF") % [lap_no, target]) if target > 0 else (tr("HUD_RUN" if route.is_water() and not route.is_loop else "HUD_LAP") % lap_no),
		time = Ui.fmt_duration(ride_time - _lap_start) if _lap_valid else "–",
		best = tr("HUD_BEST_LAP") % Ui.fmt_duration(best) if best > 0.0 else "",
	}


## What is going on besides the numbers, a row each: the segment, the pace
## partner, the ghost. {what, value, color, live (the value takes the colour)}
func event_rows() -> Array:
	var out := []
	var lp := route.lap_pos(distance)
	if not _seg_active.is_empty():
		var left: Array = Settings.distance_text(float(_seg_active.b) - lp, 2)
		var col := Ui.CLIMB if _seg_active.kind == "climb" else Ui.SPRINT
		out.append({what = tr(_seg_active.name_key), value = "%s  ·  %s %s" % [Ui.fmt_duration(ride_time - _seg_start), left[0], left[1]], color = col, live = true})
		var sb := history.best("seg:" + str(_seg_active.id))
		if sb > 0.0:
			out.append({what = tr("HUD_SEG_BEST"), value = Ui.fmt_duration(sb), color = Color(col, 0.4), live = false})
	else:
		for sg: Dictionary in route.segments:
			if float(sg.a) > lp:
				var to: Array = Settings.distance_text(float(sg.a) - lp, 1)
				out.append({what = tr(sg.name_key), value = tr("HUD_IN") % [to[0], to[1]], color = Ui.CLIMB if sg.kind == "climb" else Ui.SPRINT, live = false})
				break
	if partner:
		var gap := _partner_gap()
		var partner_draft := _draft_source == "partner" and _drafting > 0.05 and physics.speed > 2.0
		var how := tr("HUD_DRAFTING") % roundi(_drafting * 100.0) if partner_draft else tr("HUD_PARTNER_AHEAD" if gap > 0.0 else "HUD_PARTNER_BEHIND") % roundi(absf(gap))
		out.append({what = "%s  %.1f W/kg" % [tr("HUD_PARTNER"), partner.wkg], value = how, color = Ui.PARTNER, live = true})
	if _drafting > 0.05 and _draft_source != "partner" and physics.speed > 2.0:
		var pct := roundi(_drafting * 100.0)
		var tag := _draft_label if _draft_source == "real" else (tr(_draft_label) if _draft_label != "" else "")
		var what := "%s · %s" % [tr("HUD_SLIPSTREAM"), tag] if tag != "" else tr("HUD_SLIPSTREAM")
		var val := (tr("HUD_DRAFT_BOOST") % pct) if _draft_boosted else ("−%d %%" % pct)
		out.append({what = what, value = val, color = Ui.ACCENT if _draft_boosted else Ui.SPRINT, live = true})
	if ghost and _lap_valid:
		var dt := ride_time - _lap_start - ghost.time_at(lp)
		out.append({what = tr("HUD_GHOST"), value = ("−" if dt < 0.0 else "+") + Ui.fmt_duration(absf(dt)), color = Ui.GOOD if dt < 0.0 else Ui.CLIMB, live = true})
	return out


## [world position, colour, radius] for the route map.
func map_markers() -> Array:
	var out := []
	if ghost and _lap_valid:
		out.append([route.position(ghost.lap_d), Color(Ui.GHOST, 0.8), 4.0])
	if partner:
		out.append([partner.avatar.global_position, Ui.PARTNER, 5.0])
	if online.is_active():
		out.append_array(online.remotes.map_markers())
	out.append([route.position(distance), Ui.ACCENT, 6.0])
	return out


## [lap distance, colour] for the height profile.
func profile_markers() -> Array:
	var out := []
	if ghost and _lap_valid:
		out.append([ghost.lap_d, Color(Ui.GHOST, 0.8)])
	if partner:
		out.append([route.lap_pos(distance + _partner_gap()), Ui.PARTNER])
	if online.is_active():
		out.append_array(online.remotes.profile_markers(_route_index))
	return out


## Everyone online around the player, front to back, the player among them:
## {name, gap (m, ahead positive), power, color, route (when another), paused, you}.
func rider_list() -> Array:
	var out := []
	if not online.is_active():
		return out
	var here := route.lap_pos(distance)
	var lead := online.leader()
	for r: RemoteRiders.Remote in online.remotes.riders.values():
		if not r.active or r.route < 0 or r.route >= routes.size():
			continue
		var e := {name = r.rider_name, gap = 0.0, power = r.power, color = RemoteRiders.dot_color(r.id), route = "",
			paused = r.flags & RealtimeClient.FLAG_PAUSED != 0, you = false, leads = r.id == int(lead.get("id", -1))}
		if r.route == _route_index:
			e.gap = fposmod(r.d - here + route.length * 0.5, route.length) - route.length * 0.5
		else:
			e.route = tr(routes[r.route].name_key)
		out.append(e)
	if out.is_empty():
		return out
	out.append({name = tr("HUD_YOU"), gap = 0.0, power = trainer.power, color = Ui.ACCENT, route = "", paused = false, you = true, leads = lead.get("you", false)})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if (a.route == "") != (b.route == ""):
			return a.route == ""
		return a.gap > b.gap)
	return out


# --- Frame update ---------------------------------------------------------------------

var _script_us := 0   # script time of _process + _physics_process, for --perf


func _process(delta: float) -> void:
	var t_us := Time.get_ticks_usec()
	_process_frame(delta)
	_script_us += Time.get_ticks_usec() - t_us


func _process_frame(delta: float) -> void:
	_update_cursor(delta)
	if veloretro != null:
		veloretro.set_menu_open(menu.is_open())
	if state == State.HOME:
		_update_ha_mqtt(delta, false)
		_home_frame(delta)
		_take_shot()
		return
	# Paused: the whole scene holds still (no pedalling in place).
	var frozen := state == State.RIDE and _paused
	var dt := 0.0 if frozen else delta
	# Interpolate between physics ticks so motion is smooth at any frame rate.
	var frac := 1.0 if frozen else Engine.get_physics_interpolation_fraction()
	var s := lerpf(_prev_distance, distance, frac)
	_drift_t += dt * clampf(physics.speed / 4.0, 0.0, 1.0)
	var ls := route.lane_scale(s)
	var lane := (_lane + 0.14 * sin(_drift_t * 0.05) + 0.07 * sin(_drift_t * 0.13 + 1.0)) * ls
	var turn := _turn
	var afloat := boat != null
	var maneuvering := _is_turning()
	var fr: Array
	if maneuvering:
		var m_pos: Vector3 = _nav_state.pos
		var m_fwd: Vector3 = _nav_state.fwd
		var m_flat: Vector3 = _nav_state.flat
		var m_right: Vector3 = _nav_state.right
		rider.global_transform = Transform3D(Basis.looking_at(m_fwd, Vector3.UP), m_pos)
		fr = [m_pos, m_flat, m_right, m_fwd, float(_nav_state.curvature)]
		_curv = float(_nav_state.curvature)
	else:
		if afloat:
			var steered := boat.steer(dt, route as WaterRoute, s, physics.speed, route.road_frame(s)[1], _water_world())
			lane = steered[0]
			turn = steered[1]
		fr = _place_avatar(rider, s, lane, turn)
		_curv = fr[4] + _swerve
	var cadence := trainer.pedal(physics.speed, dt)
	rider.ftp = float(wplayer.ftp if wplayer.workout else profile.ftp)
	rider.virtual_gear = trainer.virtual_gear if trainer.virtual_shifting else 0
	rider.virtual_gear_ratio = trainer.virtual_gear_ratio() if trainer.virtual_shifting else 0.0
	var night := sky.is_night()
	var scene := _water_world()
	if scene and scene.night != night:
		scene.night = night      # crews' lamps, riders on the bank, no daylight on the foam
	var surf := route.surface_at(s)
	var rough := 1.0 if surf == RidePhysics.SURFACE_TRAIL else 0.0
	var mix := 0.0 if frozen else 1.0
	if afloat:
		rider.set_lights(BikeModel.LIGHTS_OFF)
		boat.follow(rider.global_transform, dt, trainer, (route as WaterRoute).wild_at(s), night, (route as WaterRoute).current_at(s))
		if boat.fade(route as WaterRoute, s, _start_distance):
			_snap_camera()
	else:
		rider.set_lights(BikeModel.LIGHTS_FULL if night else BikeModel.LIGHTS_OFF)
		var my_w := 0.36 if rider.bike and rider.bike.is_mtb() else 0.30
		var l_bounds := traffic.lean_bounds(traffic.player, my_w, _curv) if traffic and not maneuvering else Vector2(-1.0, 1.0)
		rider.animate(physics.speed, cadence, dt, trainer.power, route.grade(s) / 100.0, _curv, rough, _rear_slip, l_bounds)
		_place_companions(dt, frac, night)
	if ride_effects != null:
		ride_effects.set_frozen(frozen)
		if not frozen:
			var wb_r := rider.bike.wheelbase_rear() if rider.bike else 0.408
			var wb_f := rider.bike.wheelbase_front() if rider.bike else 0.581
			var is_volcano := world_style == "volcano"
			var v_heat := RideEffects.sample_volcano_heat(world, rider.global_position) if is_volcano else 0.0
			var show_screen := (menu == null or not menu.is_open()) and cam_name in ["chase", "close", "head", "cinematic"]
			ride_effects.update_effects(dt, rider.global_position, -rider.global_basis.z, physics.speed, trainer.power, rider.ftp,
				weather.wetness() if weather != null else 0.0, surf == RidePhysics.SURFACE_TRAIL, is_volcano, v_heat, _rear_slip,
				wb_r, wb_f, afloat, show_screen)
	if turn_arrows:
		turn_arrows.update_from(navigator, world, physics.bike_type == RidePhysics.BIKE_ROAD, dt)
	if hud:
		hud.set_turn_choice(navigator, physics.bike_type == RidePhysics.BIKE_ROAD)
	if traffic and not afloat:
		traffic.place(dt, frac, night)
		vehicles.audio_mix = mix
		vehicles.place(dt, frac, night)
		dog_walkers.audio_mix = mix
		dog_walkers.place(dt, frac)
	if online.is_active():
		online.update_riders(dt, rider.global_position, night)
		_online_t -= delta
		if _online_t <= 0.0:
			_online_t = 0.5
			_watch_leader(0.5)
			_show_online_status()
	# Move out to pass a slower rider or stalled vehicle ahead (with hysteresis to prevent wobbling).
	if not afloat and not maneuvering and traffic:
		var target_lane := traffic.steer_player(dt, distance, physics.speed, _lane, _desired_speed, _partner_makes_room(3.0))
		var lane_rate := minf(0.8 / maxf(ls, 0.28), 2.2)
		var moved := Traffic.ease_lane(_lane, _lane_v, target_lane, lane_rate, dt)
		_lane = moved.x
		_lane_v = moved.y
		if dt > 0.0:      # the bike points into the move and leans with it
			var was := _turn
			_turn = lerpf(_turn, clampf(_lane_v * ls / maxf(physics.speed, 3.0), -0.25, 0.25), 1.0 - exp(-dt * 8.0))
			_swerve = clampf((_turn - was) / dt / maxf(physics.speed, 3.0), -0.08, 0.08)
	var cam_rate := 3.8 if maneuvering else 2.5
	_cam_heading = _cam_heading.lerp(fr[1], 1.0 - exp(-delta * cam_rate)).normalized()
	_update_camera(delta)
	landmarks.imperial = Settings.units == "imperial"
	for id: String in landmarks.update(dt, rider.global_position, physics.speed, state == State.RIDE and not frozen and not _waiting):
		_secret_found(id)
	sound.ride_mix = 0.0 if afloat else mix      # no tyres or chain on the water
	sound.update(delta, physics.speed, cadence, camera.global_position, surf)
	var metrics := {
		"power": trainer.power, "avg": stats.average(), "cadence": trainer.cadence, "hr": trainer.heart_rate,
		"speed": _ground_speed(), "grade": _grade(distance), "distance": distance - _start_distance,
		"climbed": climbed, "time": ride_time, "dt": delta, "ftp": wplayer.ftp if wplayer.workout else profile.ftp,
		"target": trainer.erg_target if trainer.mode == TrainerService.Mode.ERG else 0,
		"kj": stats.work_kj(), "hr_zone": HrZones.zone_of(trainer.heart_rate, profile.hr_limits()),
	}
	if afloat:
		metrics.stroke_rate = boat.rate
		metrics.pace500 = 500.0 / _ground_speed() if _ground_speed() > 0.3 else 0.0
	hud.set_metrics(metrics)
	hud.set_mode(tr("MODE_WATER") if route.is_water() and trainer.mode != TrainerService.Mode.ERG else trainer.mode_name())
	hud.set_trainer_light(trainer.ready_to_ride(), trainer.simulated)
	hud.set_missing(state == State.RIDE and not trainer.ready_to_ride())
	hud.set_gear_visible(not afloat and trainer.virtual_shifting and trainer.mode == TrainerService.Mode.SIM, trainer.virtual_gear, trainer.gear_count(), trainer.virtual_gear_detail())
	_panel_timer -= delta
	if wplayer.done:
		_wo_done_age += delta
	if wplayer.workout and _panel_timer <= 0.0:
		_panel_timer = 0.1
		hud.workout_panel.visible = not (wplayer.done and _wo_done_age > 20.0)
		hud.workout_panel.refresh(trainer.cadence)
	_update_ha_mqtt(delta, not frozen and not _waiting)
	_check_meeting_reminder(delta)
	_take_shot()


func _check_meeting_reminder(delta: float) -> void:
	if meeting_cal == null or Settings.meet_remind_min <= 0 or state != State.RIDE:
		return
	_meet_check_t -= delta
	if _meet_check_t > 0.0:
		return
	_meet_check_t = 15.0
	var now_u := int(Time.get_unix_time_from_system())
	var nxt := MeetingCalendar.starting_soon(meeting_cal.meetings, now_u, Settings.meet_remind_min * 60, _meet_reminded)
	if nxt.is_empty():
		return
	_meet_reminded[nxt.id] = true
	var mins := maxi(1, roundi((int(nxt.start_unix) - now_u) / 60.0))
	hud.show_banner(tr("MEET_REMIND_TITLE") % [str(nxt.get("title", "Meeting")), mins], 5.0, tr("MEET_REMIND_SUB"))
	Sfx.cue("tick")


func _on_ha_gear_command(cmd: String) -> void:
	if trainer == null:
		return
	var parsed := HaMqtt.parse_gear_command(cmd)
	if parsed.is_empty():
		return
	if not trainer.virtual_shifting:
		trainer.set_virtual_shifting(true)
	match str(parsed.action):
		"up":
			trainer.shift_up()
		"down":
			trainer.shift_down()
		"set":
			trainer.set_virtual_gear(int(parsed.gear))
	_update_ha_mqtt(0.0, state == State.RIDE and not _paused and not _waiting, true)


func _on_ha_fan_speed_command(cmd: String) -> void:
	if trainer == null:
		return
	var parsed := HaMqtt.parse_fan_speed_command(cmd)
	if parsed.is_empty():
		return
	match str(parsed.action):
		"up":
			trainer.step_fan_power(1)
		"down":
			trainer.step_fan_power(-1)
		"set":
			trainer.set_fan_power(int(parsed.percent))
	Settings.fan_config = trainer.fan.config.duplicate()
	Settings.save_settings()
	_update_ha_mqtt(0.0, state == State.RIDE and not _paused and not _waiting, true)


func _on_ha_fan_mode_command(cmd: String) -> void:
	if trainer == null:
		return
	var parsed := HaMqtt.parse_fan_mode_command(cmd)
	if parsed.is_empty():
		return
	match str(parsed.action):
		"cycle":
			trainer.cycle_fan_mode()
		"set":
			trainer.set_fan_mode(str(parsed.mode))
	Settings.fan_config = trainer.fan.config.duplicate()
	Settings.save_settings()
	_update_ha_mqtt(0.0, state == State.RIDE and not _paused and not _waiting, true)


func _update_ha_mqtt(delta: float, active_ride: bool, force := false) -> void:
	if ha_mqtt == null:
		return
	var in_ride := state == State.RIDE
	var wo_name := wplayer.workout.name if (wplayer.workout != null and wplayer.running) else tr("HA_FREE_RIDE")
	var wo_target := wplayer.target_watts() if (wplayer.workout != null and wplayer.running) else 0
	var mst: Dictionary = meeting_ctrl.state if meeting_ctrl != null else {}
	ha_mqtt.update_telemetry(delta, {
		power = trainer.power if active_ride else 0.0,
		ftp = wplayer.ftp if wplayer.workout else profile.ftp,
		cadence = trainer.cadence if active_ride else 0.0,
		hr = trainer.heart_rate if in_ride else 0.0,
		speed_ms = physics.speed if active_ride else 0.0,
		grade = route.grade(distance) if (in_ride and route != null) else 0.0,
		distance_m = (distance - _start_distance) if in_ride else 0.0,
		climbed = climbed if in_ride else 0.0,
		time = ride_time if in_ride else 0.0,
		virtual_gear = trainer.virtual_gear if (in_ride and trainer.virtual_shifting) else 0,
		fan_speed = trainer.fan_percent() if trainer.is_connected_fan() else 0,
		fan_mode = trainer.fan_mode(),
		fan_connected = trainer.is_connected_fan(),
		route = tr(route.name_key) if route != null else "",
		world = tr(WorldStyle.name_key(world_style)),
		workout = wo_name,
		workout_target = wo_target,
		riding = active_ride,
		paused = in_ride and _paused,
		in_meeting = bool(mst.get("in_meeting", false)),
		mic_muted = bool(mst.get("muted", false)),
		camera_on = bool(mst.get("video_on", false)),
	}, force)


## --shot: saves the picture of frame --shotframe (and --seq more) and quits.
func _take_shot() -> void:
	if _shot_path != "":
		_shot_frames += 1
		if _debug_retro_frame > 0 and _shot_frames == _debug_retro_frame and state == State.RIDE:
			toggle_veloretro()
		var n := floori(float(_shot_frames - _shot_at) / _seq_step)
		if _seq > 0 and n > 0 and (_shot_frames - _shot_at) % _seq_step == 0:
			get_viewport().get_texture().get_image().save_png(_shot_path.replace(".png", "_%02d.png" % n))
			if n == _seq:
				get_tree().quit()
		elif _seq == 0 and _shot_frames == _shot_at:
			var img := get_viewport().get_texture().get_image()
			img.save_png(_shot_path)
			print("Saved screenshot ", _shot_path)
			get_tree().quit()


## A hidden thing spotted for the first time ever: tell the rider, count it.
func _secret_found(id: String) -> void:
	if history.secrets.has(id):
		return
	var unlocked := history.find_secret(id)
	_unlocked.append_array(unlocked)
	var sub := tr("SECRET_COUNT") % [history.secrets.size(), RideHistory.SECRETS.size()]
	if not unlocked.is_empty():
		sub += "  ·  %s: %s" % [tr("RES_ACHIEVEMENTS"), ", ".join(unlocked.map(func(a: String) -> String: return tr("ACH_" + a.to_upper())))]
	hud.show_banner(tr("SECRET_FOUND") % tr("SECRET_" + id.to_upper()), 5.0, sub)
	Sfx.cue("record")
	_trigger_coach("secret", {secret_name = tr("SECRET_" + id.to_upper())})


func _place_companions(delta: float, frac: float, night := false) -> void:
	if partner:
		var gap := _partner_gap()
		# Side by side while overlapping, on the wheel otherwise.
		_show_partner()
		var pls := partner.route.lane_scale(partner.distance)
		var target := traffic.steer(_partner_user, Traffic.pass_lane(pls, 0.72), delta, _partner_makes_room(2.6))
		var side := Traffic.ease_lane(partner.lane, partner.lat, target, 0.8 / pls, delta)
		if not partner.is_on_way():
			partner.lane = side.x
			partner.lat = side.y
		var ps := lerpf(partner.prev_distance, partner.distance, frac)
		var r := partner.place(ps, delta, partner.lane * partner.route.lane_scale(ps), clampf(partner.lat * pls / maxf(partner.physics.speed, 3.0), -0.25, 0.25))
		if not night:
			partner.avatar.set_lights(BikeModel.LIGHTS_OFF)
		else:
			var pdist := partner.avatar.global_position.distance_to(rider.global_position)
			partner.avatar.set_lights(BikeModel.LIGHTS_REMOTE if pdist < 85.0 else BikeModel.LIGHTS_EMISSIVE)
		var p_rough := 1.0 if partner.route.surface_at(ps) == RidePhysics.SURFACE_TRAIL else 0.0
		var p_w := 0.36 if partner.avatar.bike and partner.avatar.bike.is_mtb() else 0.30
		var p_bounds := traffic.lean_bounds(_partner_user, p_w, r[4]) if traffic and _partner_user else Vector2(-1.0, 1.0)
		partner.avatar.animate(partner.physics.speed, 88.0 if partner.power > 60.0 and partner.physics.speed > 0.3 else 0.0, delta, partner.power, partner.route.grade(ps) / 100.0, r[4], p_rough, 0.0, p_bounds)
	if ghost:
		ghost.visible = _lap_valid and state == State.RIDE
		if ghost.visible:
			var gd := route.lap_index(distance) * route.length + ghost.lap_d
			var r2 := _place_avatar(ghost.avatar, gd, 1.05 * route.lane_scale(gd))
			var g_rough := 1.0 if route.surface_at(gd) == RidePhysics.SURFACE_TRAIL else 0.0
			ghost.avatar.animate(ghost.speed, 88.0 if ghost.speed > 1.0 else 0.0, delta, -1.0, route.grade(gd) / 100.0, r2[4], g_rough)


## Road frame and avatar placement on the current route (see Route).
func _road_frame(s: float) -> Array:
	return route.road_frame(s)


## On the way round or into another road: the rider is where _nav_state says, not on the route.
func _is_turning() -> bool:
	return boat == null and navigator.is_maneuvering() and not _nav_state.is_empty()


func _place_avatar(av: Node3D, s: float, lane: float, turn := 0.0) -> Array:
	return route.place_avatar(av, s, lane, turn)


func _place_rider(s: float) -> Array:
	var ls := route.lane_scale(s)
	var lane := (_lane + 0.14 * sin(_drift_t * 0.05) + 0.07 * sin(_drift_t * 0.13 + 1.0)) * ls
	var fr := _place_avatar(rider, s, boat.lane if boat else lane)
	if boat:
		boat.avatar.global_transform = rider.global_transform
	_curv = fr[4]
	return fr


func _road_point(s: float, lane: float) -> Vector3:
	return route.road_point(s, lane)


# --- Cameras ----------------------------------------------------------------------------

func set_camera(cam: String) -> void:
	cam_name = cam
	_cine_t = 0.0
	_cine_anchor = Vector3.ZERO
	if camera and route:
		_snap_camera()


## Debug cameras: in front of something that moves (or behind it, --lookd < 0).
func _look_at_mover(node: Node3D, at: Vector3, away: float, high: float) -> Array:
	var ahead := -node.global_basis.z.normalized()
	var off := ahead * signf(_look_d) + ahead.cross(Vector3.UP) * _look_side
	var metres := away if is_equal_approx(_look_d, 30.0) else absf(_look_d)
	return [at + off.normalized() * metres + Vector3.UP * high, at + Vector3.UP * 0.7]


## On a river the water behind the boat is higher than the boat: keep the
## camera out of it.
func _above_water(target: Array) -> Array:
	if route.is_water():
		var at: Vector3 = target[0]
		var behind := route.position(distance - 7.0).y
		at.y = maxf(at.y, behind + 1.5)
		target[0] = at
	return target


func _camera_target(fwd: Vector3, right: Vector3) -> Array:
	var p := rider.global_position
	var view := cam_name
	if view == "cinematic":
		view = CINE_SHOTS[_cine_i % CINE_SHOTS.size()]
	match view:
		"close":
			return [p - fwd * 3.3 + right * 0.25 + Vector3.UP * 1.3, p + fwd * 8.0 + Vector3.UP * 0.95]
		"head":    # first person, eyes on the road ahead
			var h := boat.head_position() if boat else rider.head_position()
			return [h + fwd * 0.16 + Vector3.UP * 0.05, h + fwd * 22.0 - Vector3.UP * 1.1]
		"roadside":   # a fixed camera at the verge the rider passes
			if _cine_anchor == Vector3.ZERO:
				var ahead := route.position(distance + 55.0)
				var fr := _road_frame(distance + 55.0)
				_cine_anchor = ahead - (fr[2] as Vector3) * 5.5 + Vector3.UP * (route.surface(distance + 55.0, -5.5) + 1.5)
			return [_cine_anchor, p + Vector3.UP * 0.9]
		"far_front":
			return [p + fwd * 7.5 + right * 1.6 + Vector3.UP * 1.4, p + Vector3.UP * 1.0]
		"heli":
			return [p - fwd * 26.0 + right * 14.0 + Vector3.UP * 15.0, p + fwd * 12.0]
		"low":
			return [p - fwd * 3.2 + right * 0.9 + Vector3.UP * 0.7, p + fwd * 6.0 + Vector3.UP * 0.9]
		"wide":
			return [p - fwd * 14.0 - right * 6.0 + Vector3.UP * 5.5, p + fwd * 30.0 + Vector3.UP * 1.0]
		"side":
			return [p + right * 5.5 + fwd * 1.0 + Vector3.UP * 1.3, p + Vector3.UP * 0.9]
		"shore":   # debug: from the beach nearest the rider across the lake
			var d := Vector3(p.x - world.lake_cx, 0.0, p.z - world.lake_cz)
			var s := Vector3(d.x / world.lake_rx, 0.0, d.z / world.lake_rz).length()
			var at := Vector3(world.lake_cx + d.x / s * 0.97, 4.0, world.lake_cz + d.z / s * 0.97)
			return [at, Vector3(world.lake_cx, 1.0, world.lake_cz) + fwd * 200.0]
		"herd":   # debug: nearest animal (--look=<kind>), seen from the rider's side
			var best: Vector3 = p
			var bd := INF
			if wildlife:
				for a in wildlife.animals:
					if _look_id != "" and a.kind != _look_id:
						continue
					var dd := a.node.position.distance_to(p)
					if dd < bd:
						bd = dd
						best = a.node.position
			var dir := Vector3(best.x - p.x, 0.0, best.z - p.z).normalized()
			var off := (dir.cross(Vector3.UP) * 0.33 - dir).normalized() * (9.5 if is_equal_approx(_look_d, 30.0) else _look_d)
			return [best + off + Vector3.UP * (1.2 + off.length() * 0.1), best + Vector3.UP * 0.8]
		"walkers":   # debug: the nearest dog walker from the front (--lookd: metres away)
			var q: DogWalkers.Pair
			for c in dog_walkers.pairs:
				if c.root.visible and (q == null or absf(c.d - distance) < absf(q.d - distance)):
					q = c
			if q != null:
				return _look_at_mover(q.walker, q.walker.global_position.lerp(q.dog.global_position, 0.5), 3.2, 1.25)
			return [p - fwd * 5.0 + Vector3.UP * 2.0, p]
		"vehicle":   # debug: the first vehicle in sight (--lookd: metres away, < 0 from behind; --lookside: which side)
			for c in vehicles.vehicles + vehicles.leaving:
				if c.model and c.model.visible:
					return _look_at_mover(c.model, c.model.global_position, 6.0, 1.5)
			return [p - fwd * 5.0 + Vector3.UP * 2.0, p]
		"flock":   # debug: behind and below the first bird of the given flock
			var b: Vector3 = wildlife.bird_position(int(OS.get_environment("INDORA_FLOCK")) if OS.get_environment("INDORA_FLOCK") != "" else 0)
			return [b + Vector3(25.0, -6.0, 25.0), b]
		"bike":   # debug close-ups of bike and rider
			return [p + right * 2.1 + fwd * 0.15 + Vector3.UP * 0.95, p + Vector3.UP * 0.75 - fwd * 0.05]
		"front":
			return [p + fwd * 2.4 + right * 1.3 + Vector3.UP * 1.15, p + Vector3.UP * 0.9]
		"rear":
			return [p - fwd * 1.6 + right * 1.0 + Vector3.UP * 0.75, p + Vector3.UP * 0.55 - fwd * 0.2]
		"bars":   # debug: both hands on the bar from above and in front
			var hc: Vector3 = (rider.hand_position(0) + rider.hand_position(1)) * 0.5
			return [hc + fwd * 0.3 + Vector3.UP * 0.32, hc + fwd * 0.04 - Vector3.UP * 0.05]
		"hand", "handtop", "handin":   # debug: the rider's right hand on the bar from outside / above / inside
			var h2: Vector3 = rider.hand_position(1) + fwd * 0.05 + Vector3.UP * -0.05
			match view:
				"hand":
					return [h2 + right * 0.26 + fwd * 0.05 + Vector3.UP * 0.04, h2]
				"handin":
					return [h2 - right * 0.2 + fwd * 0.12 + Vector3.UP * 0.02, h2]
			return [h2 + fwd * 0.1 + Vector3.UP * 0.22, h2]
		"road":   # debug: looking down at the surface ahead
			return [p + fwd * 1.5 + right * 1.2 + Vector3.UP * 3.2, p + fwd * 9.0 - right * 0.8]
		"photo":   # menu pictures (tools/photo_tour.gd)
			return [p + fwd * photo_at.x + right * photo_at.y + Vector3.UP * photo_at.z, p + fwd * photo_look.x + right * photo_look.y + Vector3.UP * photo_look.z]
		"top":   # debug overview of the valley
			return [Vector3(0.0, 2600.0, 900.0), Vector3(0.0, 0.0, -150.0)]
		"secret":   # debug: look at a landmark (--look=<id> --lookd=<metres>) from the road side
			if landmarks.views.has(_look_id):
				return landmarks.views[_look_id]
			var dress := world_root.get_node_or_null("FantasyRealm")
			if dress == null:
				dress = world_root.get_node_or_null("VolcanoDress")
			if dress and (dress.get("views") as Dictionary).has(_look_id):
				var v: Array = ((dress.get("views") as Dictionary)[_look_id] as Array).duplicate()
				var cp: Vector3 = v[0]
				cp.y = maxf(cp.y, world.height_at(cp.x, cp.z) + 2.5)
				v[0] = cp
				return v
			if _look_id == "balloon" or _look_id == "glider":
				var n: Node3D = landmarks._balloon if _look_id == "balloon" else landmarks._glider
				return [n.global_position + Vector3(_look_d, -_look_d * 0.2, _look_d * 0.5), n.global_position]
			var q: Vector3 = landmarks.secret_pos.get(_look_id, p)
			var rd := world.road_curve.get_closest_point(q)
			var away := Vector3(q.x - rd.x, 0.0, q.z - rd.z).normalized()
			return [q - away * _look_d + Vector3.UP * (_look_d * 0.3 + 1.5), q + Vector3.UP * _look_h]
		"vista":   # from the outer verge across the rider towards the lake
			var to_lake := (Vector3(world.lake_cx, p.y, world.lake_cz) - p).normalized()
			return [p - to_lake * 9.0 - fwd * 4.0 + Vector3.UP * 2.4, p + to_lake * 80.0 + fwd * 20.0]
	return [p - fwd * 5.5 + Vector3.UP * 2.1, p + fwd * 10.0 + Vector3.UP * 1.0]


func _update_camera(delta: float) -> void:
	if cam_name == "cinematic":
		_cine_t += delta
		var shot: String = CINE_SHOTS[_cine_i % CINE_SHOTS.size()]
		var passed := shot == "roadside" and _cine_anchor != Vector3.ZERO and (_cine_anchor - rider.global_position).dot(_cam_heading) < -14.0
		if _cine_t > (14.0 if shot == "roadside" else 9.0) or passed:
			_cine_i += 1
			_cine_t = 0.0
			_cine_anchor = Vector3.ZERO
			_cam_cut = true
	var tgt := _above_water(_camera_target(_cam_heading, _cam_heading.cross(Vector3.UP)))
	var k := 1.0 - exp(-delta * 8.0)
	if cam_name in LOCKED_CAMS or _cam_cut:
		k = 1.0   # close-ups stay locked to the bike; cuts jump
	_cam_cut = false
	_cam_pos = _cam_pos.lerp(tgt[0], k)
	_cam_look = _cam_look.lerp(tgt[1], k)
	if cam_name != "head":
		var ground := world.height_at(_cam_pos.x, _cam_pos.z) + 0.5
		if _cam_pos.y < ground:
			_cam_pos.y = lerpf(_cam_pos.y, ground, 1.0 - exp(-delta * 10.0))
	camera.global_position = _cam_pos
	camera.look_at(_cam_look, Vector3.UP)
	var fov := 74.0 if cam_name == "head" else (photo_fov if cam_name == "photo" else 62.0)
	if ride_effects != null and cam_name in ["chase", "close", "head"]:
		fov += ride_effects.fov_boost
	camera.fov = lerpf(camera.fov, fov, 1.0 - exp(-delta * 6.0))


## Rides the whole loop at a fixed speed (60 fps) and reports the worst
## frame-to-frame camera turns and road heading changes.
func _camera_test(speed: float) -> void:
	var dt := 1.0 / 60.0
	var s := 0.0
	_snap_camera()
	_update_camera(dt)
	var prev_dir := -camera.global_transform.basis.z
	var prev_pos := camera.global_position
	var prev_head: Vector3 = _road_frame(0.0)[1]
	var turns: Array = []
	var heads: Array = []
	var moves: Array = []
	while s < route.length + 50.0:
		s += speed * dt
		distance = s
		var fr := _place_rider(s)
		_cam_heading = _cam_heading.lerp(fr[1], 1.0 - exp(-dt * 2.5)).normalized()
		_update_camera(dt)
		var dir := -camera.global_transform.basis.z
		turns.append([rad_to_deg(prev_dir.angle_to(dir)) / dt, s])
		heads.append([rad_to_deg(prev_head.angle_to(fr[1])) / dt, s])
		moves.append([camera.global_position.distance_to(prev_pos) / dt, s])
		prev_dir = dir
		prev_pos = camera.global_position
		prev_head = fr[1]
	for list in [turns, heads, moves]:
		list.sort_custom(func(a, b): return a[0] > b[0])
	print("camtest %.0f m/s, loop %.0f m" % [speed, route.length])
	print("  tightest road radius %.0f m" % (speed / deg_to_rad(heads[0][0])))
	for k in 5:
		print("  cam turn %6.1f deg/s @%5.0f | road turn %6.1f deg/s @%5.0f | cam speed %5.1f m/s @%5.0f" % [turns[k][0], turns[k][1], heads[k][0], heads[k][1], moves[k][0], moves[k][1]])


func _snap_camera() -> void:
	var fr: Array = [_nav_state.pos, _nav_state.flat, _nav_state.right] if _is_turning() else _place_rider(distance)
	_cam_heading = fr[1]
	var tgt := _above_water(_camera_target(fr[1], fr[2]))
	_cam_pos = tgt[0]
	_cam_look = tgt[1]

# --- Training ------------------------------------------------------------------

func _setup_training(args: Dictionary) -> void:
	if args.has("workout"):
		for w in workout_library():
			if w.id == str(args["workout"]):
				_start_workout(w, profile.ftp)
		if args.has("wt"):
			wplayer.t = float(args["wt"])
	if args.has("simulate"):
		# Ride N seconds instantly (simulator), e.g. to check the summary.
		var dt := 0.1
		for i in int(float(args["simulate"]) / dt):
			_physics_process(dt)
	if args.has("end"):
		open_summary.call_deferred()
	if args.has("picker"):
		(func() -> void:
			_pause()
			menu.open(WorkoutScreen.new())).call_deferred()


## `ftp` counts for this workout only; the profile keeps its own.
func _start_workout(w: Workout, ftp: int) -> void:
	_wo_result = {}
	_wo_done_age = 0.0
	_wo_prev_index = -1
	wplayer.start(w, ftp)
	var tw := wplayer.target_watts()
	if tw > 0:
		trainer.set_erg_target(tw)
	trainer.set_erg(true)
	_erg_paused = false
	hud.show_banner(tr("WO_STARTED") % w.name)


## Keep the trainer on the workout target; free-ride steps hand control back.
## Three ticks count down to every change of target, a tone marks the change.
func _update_workout(delta: float) -> void:
	if not wplayer.running:
		return
	wplayer.update(delta, trainer.power, trainer.cadence)
	if not wplayer.running:
		return
	var st := wplayer.state()
	if int(st.index) != _wo_prev_index:
		if _wo_prev_index >= 0:
			Sfx.cue("go")
			_trigger_coach("interval")
		_wo_prev_index = int(st.index)
	elif float((st.step as Dictionary).get("duration", 0.0)) >= 20.0:
		for k in [3.0, 2.0, 1.0]:
			if _wo_prev_remaining > k and float(st.remaining) <= k:
				Sfx.cue("tick")
	_wo_prev_remaining = float(st.remaining)
	if st.free:
		if trainer.mode == TrainerService.Mode.ERG:
			trainer.set_erg(false)
			_erg_paused = true
		return
	var tw := wplayer.target_watts()
	if tw > 0 and (_erg_paused or trainer.mode == TrainerService.Mode.ERG):
		trainer.set_erg_target(tw)
	if _erg_paused:
		trainer.set_erg(true)
		_erg_paused = false


func _on_workout_finished(result: Dictionary) -> void:
	_wo_result = result
	trainer.set_erg(false)
	Sfx.cue("done")
	if result.has("ftp") and not _ride_simulated:
		var old := profile.ftp
		profile.ftp = int(result.ftp)
		profile.save_profile()
		apply_profile()
		hud.show_banner(tr("WO_NEW_FTP") % [profile.ftp, old], 8.0)
	else:
		hud.show_banner(tr("WO_FINISHED") % roundi(float(result.compliance) * 100.0), 6.0)

# --- Coach & Commentator -----------------------------------------------------

func _on_rider_event(event_name: String) -> void:
	if event_name == "drink" and state == State.RIDE and not _paused:
		_trigger_coach("drinking")


func _trigger_coach(moment: String, extra: Dictionary = {}) -> void:
	if coach == null or not coach.is_active() or not coach.can_trigger(moment):
		return
	coach.trigger(moment, _coach_context(extra))


func _step_coach(delta: float) -> void:
	if coach == null or not coach.is_active():
		return
	_coach_step_t -= delta
	if _coach_step_ctx.is_empty() or _coach_step_t <= 0.0:
		_coach_step_t = 1.0
		var ftp := wplayer.ftp if wplayer.workout else profile.ftp
		_coach_step_ctx = {
			power_w = trainer.power,
			speed_mps = physics.speed,
			ftp_w = float(ftp),
			grade_pct = _grade(distance) if route != null else 0.0,
		}
	coach.step(delta, _coach_step_ctx, _coach_context)
	if not route.is_water() and traffic != null:
		var passing := traffic.player.out
		if passing and not _coach_was_passing and physics.speed > 3.0:
			_trigger_coach("overtaking")
		_coach_was_passing = passing


func _coach_context(extra: Dictionary = {}) -> Dictionary:
	var ftp := wplayer.ftp if wplayer.workout else profile.ftp
	var s := stats.summary(ftp) if stats.seconds() > 0 else {avg = 0, avg_hr = 0}
	var ctx := {
		route = tr(route.name_key) if route != null else "Indora",
		seconds = float(stats.seconds()),
		distance_m = maxf(0.0, distance - _start_distance),
		speed_mps = physics.speed,
		power_w = trainer.power,
		avg_power_w = float(s.get("avg", trainer.power)),
		ftp_w = float(ftp),
		cadence_rpm = trainer.cadence,
		grade_pct = _grade(distance) if route != null else 0.0,
		climbed_m = climbed,
		rider_name = profile.rider_name,
		weight_kg = profile.weight,
		heart_rate_bpm = trainer.heart_rate,
		avg_hr_bpm = int(s.get("avg_hr", 0)),
		rides_total = history.rides.size() + 1,
		history = {
			rides_total = history.rides.size(),
			week_minutes = history.week_minutes(0),
			best_5m_w = history.best("p300"),
			best_20m_w = history.best("p1200"),
		},
	}
	if wplayer.running and wplayer.workout != null:
		var wst := wplayer.state()
		ctx["target_w"] = float(wplayer.target_watts())
		ctx["workout"] = {
			name = wplayer.workout.name,
			target_w = wplayer.target_watts(),
			remaining_s = float(wst.get("remaining", 0.0)),
			compliance_pct = roundi(wplayer.compliance() * 100.0),
		}
	for k: String in extra:
		ctx[k] = extra[k]
	return ctx


func coach_summary_context(res: Dictionary = {}) -> Dictionary:
	var earned: Dictionary = res.get("earned", {})
	var recs: Array = earned.get("records", [])
	var ctx := _coach_context({new_records = maxi(recs.size(), _announced.size())})
	return ctx


# --- Recording ---------------------------------------------------------------

func _count_ride(delta: float) -> void:
	stats.add(delta, trainer.power, trainer.heart_rate, trainer.cadence, wplayer.target_watts() if wplayer.running else 0)
	_ride_simulated = _ride_simulated or trainer.sim_manual and trainer.simulated


func _record(delta: float, pos: Vector3) -> void:
	if journal.due(delta):
		_write_journal()
	if recorder == null:
		return
	if _rec_start_unix == 0.0:
		_rec_start_unix = Time.get_unix_time_from_system()
	_rec_clock += delta
	var moving := physics.speed > 0.3 or trainer.power > 0.0
	if not moving:
		return
	_sample_timer += delta
	if _sample_timer < 1.0:
		return
	_sample_timer -= 1.0
	_power_sum += trainer.power
	_power_n += 1
	_ride_rower = _ride_rower or trainer.is_rower
	var sample := [_rec_start_unix + _rec_clock, distance - _start_distance, physics.speed,
		pos.y, roundi(trainer.power), trainer.cadence, trainer.heart_rate, pos.x, pos.z]
	recorder.callv("add_sample", sample)
	journal.add_sample(sample)
	if not test_mode and state == State.RIDE and not menu.is_open():
		screenshots.maybe_capture_auto(stats.seconds(), trainer.power, _capture_viewport_image)


func _capture_viewport_image() -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	var tex := get_viewport().get_texture()
	return tex.get_image() if tex != null else null


## Debug: ride and record the final mix to a WAV (levels and spectrum checks).
## --coastat=t stops pedalling at t seconds; --mute=Bus,Bus silences buses.
func _record_audio(path: String, seconds: float, args: Dictionary) -> void:
	get_window().mode = Window.MODE_WINDOWED
	var rec := AudioEffectRecord.new()
	AudioServer.add_bus_effect(AudioServer.get_bus_index("Master"), rec)
	if not args.has("speed"):
		physics.speed = 9.0
	for b: String in str(args.get("mute", "")).split(",", false):
		if AudioServer.get_bus_index(b) >= 0:
			AudioServer.set_bus_mute(AudioServer.get_bus_index(b), true)
	rec.set_recording_active(true)
	var t := 0.0
	var coast_at := float(args.get("coastat", 1e9))
	var full := trainer.sim_power
	while t < seconds:
		await get_tree().process_frame
		t += get_process_delta_time()
		trainer.sim_power = 0.0 if t > coast_at else full
	rec.set_recording_active(false)
	rec.get_recording().save_to_wav(path)
	print("Saved audio ", path)
	get_tree().quit()


func _perf_run(seconds: float) -> void:
	var vp := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	await get_tree().create_timer(3.0).timeout   # warm-up: shaders, radiance
	var frames: PackedFloat32Array = []
	var gpu := 0.0
	var cpu := 0.0
	var t_end := Time.get_ticks_msec() + int(seconds * 1000.0)
	var last := Time.get_ticks_usec()
	var render_cpu := 0.0
	_script_us = 0
	while Time.get_ticks_msec() < t_end:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		frames.append((now - last) / 1000.0)
		last = now
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		cpu += Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		render_cpu += RenderingServer.viewport_get_measured_render_time_cpu(vp)
	print("PERF memory: textures %d MB, geometry %d MB, other %d MB" % [RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED) >> 20,
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED) >> 20, OS.get_static_memory_usage() >> 20])
	var sorted := frames.duplicate()
	sorted.sort()
	var total := 0.0
	for f in frames:
		total += f
	var avg := total / frames.size()
	print("perf: %d frames, avg %.2f ms (%.0f fps), p95 %.2f ms, max %.2f ms, gpu render %.2f ms, process %.2f ms, quality %d scale %.2f, %s" % [frames.size(), avg, 1000.0 / avg,
			sorted[int(sorted.size() * 0.95)], sorted[sorted.size() - 1], gpu / frames.size(), cpu / frames.size(), Settings.quality, get_viewport().scaling_3d_scale, RenderingServer.get_video_adapter_name()])
	var shown := 0
	var npcs: Array = traffic.npcs if traffic else []      # a water route has no traffic
	for x in npcs:
		shown += 1 if x.avatar.visible else 0
	print("perf: script %.2f ms, render cpu %.2f ms per frame; riders %d (%d in view); %.2f M triangles, %d draw calls, %d objects" % [_script_us / 1000.0 / frames.size(), render_cpu / frames.size(), npcs.size(), shown,
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1e6, Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)])
	get_tree().quit()
