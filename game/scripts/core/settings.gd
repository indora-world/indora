# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends Node
## Player settings kept between sessions (user://settings.cfg). Autoload "Settings".
## Owns the audio buses (one per volume slider) and applies display options.

signal changed

const PATH := "user://settings.cfg"
const BUSES := ["Ride", "Ambience", "UI", "Cues"]
## The whole mix, quieter than the recordings (dB). The sliders work on top of it.
const TRIM_DB := {"Ride": -4.0, "Ambience": -4.0, "UI": -5.0, "Cues": -3.0}
const QUALITY_NAMES := ["QUALITY_LOW", "QUALITY_MEDIUM", "QUALITY_HIGH", "QUALITY_ULTRA"]
const FPS_CAPS := [0, 60, 120]
const LANGUAGES := ["en", "de", "fr", "it", "es"]
const LANGUAGE_NAMES := ["English", "Deutsch", "Français", "Italiano", "Español"]
const MUSIC_DUCK_MODES := ["off", "6db", "12db", "18db", "mute"]
const MUSIC_DUCK_DB := {"off": 0.0, "6db": 6.0, "12db": 12.0, "18db": 18.0, "mute": 0.0}

var transient := false            # tests: never write the file

# Audio, 0..1 per bus
var volume := {"Master": 1.0, "Ride": 0.5, "Ambience": 0.5, "UI": 0.5, "Cues": 0.5}
var music_duck_mode := "mute"     # "off" | "6db" | "12db" | "18db" | "mute"
var music_keep_ride := true       # keep bike & wind audible while music plays
var music_keep_cues := true       # keep training cues audible while music plays
# Graphics
var quality := 2                  # 0 low .. 3 ultra; until chosen: Quality.suggest()
var render_scale := 1.0           # 3D resolution; below 1 uses FSR upscaling
var fullscreen := true
var vsync := true
var max_fps := 0                  # 0 = unlimited, or 60 / 120
var show_fps := false
var weather := 0                  # 0 dry, 1 changeable (Weather.Mode)
var shaders_ready := PackedStringArray()     # made on this computer already (Quality.shader_set)
# Ride
var units := "metric"             # "metric" or "imperial"
var language := ""                # "" = follow the system
var camera := "chase"
var difficulty := 1.0             # trainer difficulty in slope mode
var virtual_shifting := false     # virtual gears (auto-enabled when a shifter connects)
var virtual_gear := 12            # legacy/active virtual gear (mirrored per bike in virtual_gearing)
var virtual_gearing := {}         # bike_type -> {preset, min_ratio, max_ratio, steps, gear}
var swap_shifters := false        # invert +/- shift buttons
var fan_config: Dictionary = FanControl.default_config()  # Wahoo Headwind mode, curve & increments
var show_ride_kj := true
var show_power_analogies := true
var hud_essentials := false     # the ride display without the totals (a phone never has them)
var hud_scale := 1.0
var rider_physique := true      # adapt rider avatar build to profile weight and FTP
var world_style := "valley"     # WorldStyle id of the last ride
var bike_type := RidePhysics.BIKE_ROAD   # "road" or "hardtail"
var boat_type := RidePhysics.BOAT_SCULL  # "scull", "kayak" or "canoe", for water routes
var vehicle_traffic := "light"  # "off" | "light" | "medium" | "busy"
# The last ride, offered again on the home screen
var ride_route := "lake"
var ride_laps := 0
var ride_tod := 0
var ride_partner := 0.0
var ride_ghost := true
var map_routes := {}            # WorldStyle id -> route last ridden there
# Online
# The public server, preset so that others can be seen without setting anything
# up. Riding online is still a choice made for each ride.
const DEFAULT_SERVER := "https://indora.world/server"
var online_server := DEFAULT_SERVER  # server address; "" = online rides off
var online_chat := true           # show the chat of a shared ride
# The rider's consent to riding online (OnlineConsentScreen): {version, server, on}.
# It counts for that server and that text; a changed text needs a new version.
const CONSENT_VERSION := 1
var online_consent := {}
# Bluetooth devices that have been connected, to take the same ones again
var known_devices := {}           # address -> {kind, name}
var bluetooth_asked := false      # Android has asked the phone's owner for it before
# Music
var system_media := true          # built-in OS media controls (MPRIS / Windows SMTC / macOS)
# Home Assistant & MQTT
var ha_url := ""                  # Home Assistant base URL (e.g. http://homeassistant.local:8123)
var ha_mqtt_enabled := false      # publish HA MQTT auto-discovery & live ride telemetry
var ha_mqtt_host := ""            # MQTT broker hostname or IP
var ha_mqtt_port := 1883          # MQTT broker TCP port
var ha_mqtt_user := ""            # optional MQTT username (password stored in home_assistant.cfg)
var ha_mqtt_prefix := "indora"          # telemetry base topic (<prefix>/state, <prefix>/status)
var ha_mqtt_discovery := "homeassistant"     # Home Assistant MQTT discovery prefix
# Meetings (Microsoft Teams) & Screenshare PiP
var meet_client := "auto"         # "auto", "teams_local", "teams_dbus", "browser"
var meet_cal_source := "none"     # "none", "ha", "ics"
var meet_ha_calendar := ""        # Home Assistant calendar.<id> entity
var meet_ics_url := ""            # Outlook / CalDAV published ICS URL
var meet_lookahead_h := 12        # hours ahead to fetch meetings
var meet_remind_min := 2          # banner reminder N minutes before next meeting (0 = off)
var meet_duck_db := 12.0          # dB reduction on Ride & Ambience audio while in a meeting
var screenshare_auto := false     # auto-show screenshare PiP when entering a meeting
var screenshare_fps := 15         # target capture FPS (5..30)
var screenshare_max_w := 1280     # max downscaled capture width (640..1920)
var screenshare_corner := "top_left"         # "top_left", "bottom_right", "bottom_left", "top_right"
var screenshare_opacity := 0.96   # PiP opacity (0.5..1.0)
var screenshare_tablet := false   # optional 3D handlebar tablet prop
var audio_duck_db := 0.0          # transient runtime ducking (never persisted)
var music_playing := false        # transient runtime music playback state (never persisted)
# Companion page for a phone on the same network
var companion_enabled := false
var companion_port := 7380
# Coach & dramatic commentator (off by default; API key stays in user://coach.cfg)
var coach_character := "off"      # "off" | "friendly" | "encouraging" | "insulting" | "commentator"
var coach_ai_enabled := false     # optional local or cloud OpenAI-compatible AI server
var coach_ai_url := ""            # e.g. http://localhost:11434/v1
var coach_ai_model := ""          # model id on the chosen server
var coach_ai_max_requests := 12   # per-ride cap on AI requests
var coach_ai_no_token_cap := false  # omit max_tokens for thinking models
var coach_ai_match_style := false   # feed built-in coach lines as style examples
var coach_ai_custom_prompt := ""    # optional extra style prompt for the AI coach
var coach_ai_headers := ""          # optional extra HTTP headers (Name: value; ...)
var coach_share_name := false     # opt-in: send rider name to AI
var coach_share_weight := false   # opt-in: send rider weight to AI
var coach_share_hr := false       # opt-in: send heart rate to AI
var coach_share_history := false  # opt-in: send older rides & records summary to AI


## Ride controls: keyboard and gamepad ([kind, code]: k key, j button, a axis).
const ACTIONS := {
	"indora_pause": [["k", KEY_ESCAPE], ["j", JOY_BUTTON_START]],
	"indora_camera": [["k", KEY_C], ["j", JOY_BUTTON_Y]],
	"indora_debug_camera": [["k", KEY_F9]],
	"indora_workouts": [["k", KEY_W], ["j", JOY_BUTTON_BACK]],
	"indora_erg": [["k", KEY_E], ["j", JOY_BUTTON_X]],
	"indora_skip": [["k", KEY_N], ["j", JOY_BUTTON_RIGHT_SHOULDER]],
	"indora_bias_up": [["k", KEY_PAGEUP], ["j", JOY_BUTTON_DPAD_RIGHT]],
	"indora_bias_down": [["k", KEY_PAGEDOWN], ["j", JOY_BUTTON_DPAD_LEFT]],
	"indora_power_up": [["k", KEY_UP], ["j", JOY_BUTTON_DPAD_UP]],
	"indora_power_down": [["k", KEY_DOWN], ["j", JOY_BUTTON_DPAD_DOWN]],
	"indora_coast": [["k", KEY_SPACE]],
	"indora_harder": [["k", KEY_PLUS], ["k", KEY_KP_ADD], ["k", KEY_EQUAL], ["a", JOY_AXIS_TRIGGER_RIGHT]],
	"indora_easier": [["k", KEY_MINUS], ["k", KEY_KP_SUBTRACT], ["a", JOY_AXIS_TRIGGER_LEFT]],
	"indora_gear_up": [["k", KEY_PERIOD], ["k", KEY_RIGHT], ["j", JOY_BUTTON_A]],
	"indora_gear_down": [["k", KEY_COMMA], ["k", KEY_LEFT], ["j", JOY_BUTTON_B]],
	"indora_virtual_shift": [["k", KEY_V]],
	"indora_fan_mode": [["k", KEY_F]],
	"indora_fan_down": [["k", KEY_F7]],
	"indora_fan_up": [["k", KEY_F8]],
	"indora_time_back": [["k", KEY_BRACKETLEFT]],
	"indora_time_fwd": [["k", KEY_BRACKETRIGHT]],
	"indora_time_auto": [["k", KEY_T]],
	"indora_hud": [["k", KEY_H], ["j", JOY_BUTTON_LEFT_SHOULDER]],
	"indora_rescan": [["k", KEY_R]],
	"indora_help": [["k", KEY_F1]],
	"indora_chat": [["k", KEY_ENTER], ["k", KEY_KP_ENTER]],
	"indora_phone": [["k", KEY_P]],
	"indora_meet_mute": [["k", KEY_M]],
	"indora_screenshare": [["k", KEY_S]],
	"indora_screenshare_size": [["k", KEY_X]],
	"indora_screenshot": [["k", KEY_F12]],
	"indora_uturn": [["k", KEY_U], ["j", JOY_BUTTON_LEFT_STICK]],
	"indora_turn_switch": [["k", KEY_TAB], ["k", KEY_D], ["j", JOY_BUTTON_RIGHT_STICK]],
	"indora_follow": [["k", KEY_G]],
	"indora_veloretro": [["k", KEY_9], ["k", KEY_KP_9]],
}
## The engine moves the selection with the D-pad and the stick, but has no button to press it.
const MENU_BUTTONS := {"ui_accept": JOY_BUTTON_A, "ui_cancel": JOY_BUTTON_B}
const ANY_GAMEPAD := -1           # not only the first one that is plugged in
var _pushed := {}                 # sticks and triggers on their way out: device and axis -> side


func _setup_input() -> void:
	for action: String in ACTIONS:
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action, 0.5)
		for d: Array in ACTIONS[action]:
			var ev: InputEvent
			match d[0]:
				"k":
					var k := InputEventKey.new()
					k.keycode = d[1]
					ev = k
				"j":
					ev = _gamepad_button(d[1])
				"a":
					var a := InputEventJoypadMotion.new()
					a.device = ANY_GAMEPAD
					a.axis = d[1]
					a.axis_value = 1.0
					ev = a
			InputMap.action_add_event(action, ev)
	for action: String in MENU_BUTTONS:
		InputMap.action_add_event(action, _gamepad_button(MENU_BUTTONS[action]))


func _gamepad_button(button: JoyButton) -> InputEventJoypadButton:
	var b := InputEventJoypadButton.new()
	b.device = ANY_GAMEPAD
	b.button_index = button
	return b


## A stick or a trigger sends one event after the other on its way, and each of them past
## the middle reads as pressed. Only the first goes on: one push, one step.
func _input(event: InputEvent) -> void:
	var m := event as InputEventJoypadMotion
	if m == null:
		return
	var id := Vector2i(m.device, m.axis)
	var before: int = _pushed.get(id, 0)
	var side := int(signf(m.axis_value)) if absf(m.axis_value) >= (0.5 if before == 0 else 0.35) else 0
	_pushed[id] = side
	if side != 0 and side == before:
		get_viewport().set_input_as_handled()


func _ready() -> void:
	# Test runs never write settings; --sim (the normal game with the simulator) does.
	transient = Array(OS.get_cmdline_user_args()).any(func(a: String) -> bool: return a != "--sim")
	_setup_input()
	load_settings()
	_ensure_buses()
	apply_audio()
	apply_language()


## Remembers a connected device; one per kind, except controllers (up to two).
func remember_device(address: String, kind: String, device_name: String) -> void:
	var entry := {kind = kind, name = device_name}
	if known_devices.get(address) == entry:
		return
	if kind != "shifter":
		forget_kind(kind)
	known_devices[address] = entry
	save_settings()


func forget_device(address: String) -> void:
	if known_devices.erase(address):
		save_settings()


func forget_kind(kind: String) -> void:
	for address: String in known_devices.keys():
		if str(known_devices[address].get("kind", "")) == kind:
			known_devices.erase(address)


## The remembered device of a kind, or "".
func known_address(kind: String) -> String:
	for address: String in known_devices:
		if str(known_devices[address].get("kind", "")) == kind:
			return address
	return ""


func load_settings(cfg_path := PATH) -> void:
	var cfg := SafeFile.read_config(cfg_path)
	var found := cfg != null
	if not found:
		cfg = ConfigFile.new()
	if not cfg.has_section_key("graphics", "quality"):
		quality = Quality.suggest()
		render_scale = float(Quality.preset(quality).scale)
	if not found:
		return
	for k: String in volume:
		volume[k] = float(cfg.get_value("audio", k, volume[k]))
	music_duck_mode = valid_music_duck_mode(str(cfg.get_value("audio", "music_duck_mode", music_duck_mode)))
	music_keep_ride = bool(cfg.get_value("audio", "music_keep_ride", music_keep_ride))
	music_keep_cues = bool(cfg.get_value("audio", "music_keep_cues", music_keep_cues))
	quality = int(cfg.get_value("graphics", "quality", quality))
	render_scale = float(cfg.get_value("graphics", "render_scale", render_scale))
	if Quality.fixed():       # a phone has no choice of its own: the lean preset suits it
		quality = Quality.suggest()
		render_scale = float(Quality.preset(quality).scale)
	fullscreen = bool(cfg.get_value("graphics", "fullscreen", fullscreen))
	vsync = bool(cfg.get_value("graphics", "vsync", vsync))
	max_fps = int(cfg.get_value("graphics", "max_fps", max_fps))
	weather = clampi(int(cfg.get_value("graphics", "weather", weather)), 0, 1)
	shaders_ready = PackedStringArray(Array(cfg.get_value("graphics", "shaders_ready", [])))
	if max_fps not in FPS_CAPS:
		max_fps = 0
	show_fps = bool(cfg.get_value("graphics", "show_fps", show_fps))
	units = str(cfg.get_value("ride", "units", units))
	language = str(cfg.get_value("ride", "language", language))
	camera = str(cfg.get_value("ride", "camera", camera))
	difficulty = float(cfg.get_value("ride", "difficulty", difficulty))
	virtual_shifting = bool(cfg.get_value("ride", "virtual_shifting", virtual_shifting))
	var has_legacy_gear := cfg.has_section_key("ride", "virtual_gear")
	virtual_gear = clampi(int(cfg.get_value("ride", "virtual_gear", virtual_gear)), 1, VirtualGearing.CUSTOM_MAX_STEPS)
	swap_shifters = bool(cfg.get_value("ride", "swap_shifters", swap_shifters))
	show_ride_kj = bool(cfg.get_value("ride", "show_ride_kj", show_ride_kj))
	show_power_analogies = bool(cfg.get_value("ride", "show_power_analogies", show_power_analogies))
	hud_essentials = bool(cfg.get_value("ride", "hud_essentials", hud_essentials))
	virtual_gearing.clear()
	for sec: String in cfg.get_sections():
		if not sec.begins_with("virtual_gearing."):
			continue
		var bid := sec.substr("virtual_gearing.".length()).strip_edges()
		if bid == "":
			continue
		var raw := {
			preset = str(cfg.get_value(sec, "preset", VirtualGearing.default_preset_for_bike(bid))),
			min_ratio = float(cfg.get_value(sec, "min_ratio", 0.75)),
			max_ratio = float(cfg.get_value(sec, "max_ratio", 5.49)),
			steps = int(cfg.get_value(sec, "steps", VirtualGearing.MAX_GEAR)),
			gear = int(cfg.get_value(sec, "gear", VirtualGearing.DEFAULT_GEAR)),
		}
		virtual_gearing[bid] = VirtualGearing.sanitize_config(raw, bid)
	if has_legacy_gear and not virtual_gearing.has(RidePhysics.BIKE_ROAD):
		var road_cfg := VirtualGearing.default_config_for_bike(RidePhysics.BIKE_ROAD)
		road_cfg.gear = VirtualGearing.clamp_gear(virtual_gear, road_cfg)
		virtual_gearing[RidePhysics.BIKE_ROAD] = road_cfg
	hud_scale = float(cfg.get_value("ride", "hud_scale", hud_scale))
	rider_physique = bool(cfg.get_value("ride", "rider_physique", rider_physique))
	world_style = WorldStyle.valid(str(cfg.get_value("ride", "world", world_style)))
	bike_type = RidePhysics.valid_bike(str(cfg.get_value("ride", "bike", bike_type)))
	boat_type = RidePhysics.valid_boat(str(cfg.get_value("ride", "boat", boat_type)))
	vehicle_traffic = VehicleTraffic.valid_level(str(cfg.get_value("ride", "vehicle_traffic", vehicle_traffic)))
	ride_route = str(cfg.get_value("last_ride", "route", ride_route))
	ride_laps = int(cfg.get_value("last_ride", "laps", ride_laps))
	ride_tod = int(cfg.get_value("last_ride", "time_of_day", ride_tod))
	ride_partner = float(cfg.get_value("last_ride", "partner", ride_partner))
	ride_ghost = bool(cfg.get_value("last_ride", "ghost", ride_ghost))
	for m: String in WorldStyle.IDS:
		if cfg.has_section_key("last_ride", "route_" + m):
			map_routes[m] = str(cfg.get_value("last_ride", "route_" + m))
	online_server = str(cfg.get_value("online", "server", online_server))
	online_chat = bool(cfg.get_value("online", "chat", online_chat))
	var consent: Variant = cfg.get_value("online", "consent", {})
	online_consent = consent if consent is Dictionary else {}
	var devs: Variant = cfg.get_value("devices", "known", {})
	known_devices = devs if devs is Dictionary else {}
	bluetooth_asked = bool(cfg.get_value("devices", "bluetooth_asked", bluetooth_asked))
	var fan_def := FanControl.default_config()
	var fan_raw := {}
	for fk: String in fan_def:
		fan_raw[fk] = cfg.get_value("fan", fk, fan_def[fk])
	fan_config = FanControl.sanitize_config(fan_raw)
	system_media = bool(cfg.get_value("music", "system_media", system_media))
	ha_url = str(cfg.get_value("home_assistant", "url", ha_url))
	ha_mqtt_enabled = bool(cfg.get_value("home_assistant", "mqtt_enabled", ha_mqtt_enabled))
	ha_mqtt_host = str(cfg.get_value("home_assistant", "mqtt_host", ha_mqtt_host))
	ha_mqtt_port = clampi(int(cfg.get_value("home_assistant", "mqtt_port", ha_mqtt_port)), 1, 65535)
	ha_mqtt_user = str(cfg.get_value("home_assistant", "mqtt_user", ha_mqtt_user))
	ha_mqtt_prefix = str(cfg.get_value("home_assistant", "mqtt_prefix", ha_mqtt_prefix))
	ha_mqtt_discovery = str(cfg.get_value("home_assistant", "mqtt_discovery", ha_mqtt_discovery))
	meet_client = str(cfg.get_value("meetings", "client", meet_client))
	meet_cal_source = str(cfg.get_value("meetings", "cal_source", meet_cal_source))
	meet_ha_calendar = str(cfg.get_value("meetings", "ha_calendar", meet_ha_calendar))
	meet_ics_url = str(cfg.get_value("meetings", "ics_url", meet_ics_url))
	meet_lookahead_h = clampi(int(cfg.get_value("meetings", "lookahead_h", meet_lookahead_h)), 1, 72)
	meet_remind_min = clampi(int(cfg.get_value("meetings", "remind_min", meet_remind_min)), 0, 30)
	meet_duck_db = clampf(float(cfg.get_value("meetings", "duck_db", meet_duck_db)), 0.0, 24.0)
	screenshare_auto = bool(cfg.get_value("screenshare", "auto", screenshare_auto))
	screenshare_fps = clampi(int(cfg.get_value("screenshare", "fps", screenshare_fps)), 5, 30)
	screenshare_max_w = clampi(int(cfg.get_value("screenshare", "max_w", screenshare_max_w)), 640, 1920)
	screenshare_corner = str(cfg.get_value("screenshare", "corner", screenshare_corner))
	screenshare_opacity = clampf(float(cfg.get_value("screenshare", "opacity", screenshare_opacity)), 0.5, 1.0)
	screenshare_tablet = bool(cfg.get_value("screenshare", "tablet", screenshare_tablet))
	companion_enabled = bool(cfg.get_value("companion", "enabled", companion_enabled))
	companion_port = clampi(int(cfg.get_value("companion", "port", companion_port)), 1024, 65535)
	coach_character = CoachLines.valid(str(cfg.get_value("coach", "character", coach_character)))
	coach_ai_enabled = bool(cfg.get_value("coach", "ai_enabled", coach_ai_enabled))
	coach_ai_url = str(cfg.get_value("coach", "ai_url", coach_ai_url))
	coach_ai_model = str(cfg.get_value("coach", "ai_model", coach_ai_model))
	coach_ai_max_requests = clampi(int(cfg.get_value("coach", "ai_max_requests", coach_ai_max_requests)), 1, 60)
	coach_ai_no_token_cap = bool(cfg.get_value("coach", "ai_uncapped", coach_ai_no_token_cap))
	coach_ai_match_style = bool(cfg.get_value("coach", "ai_match_style", coach_ai_match_style))
	coach_ai_custom_prompt = CoachAi.sanitize_custom_prompt(str(cfg.get_value("coach", "ai_custom_prompt", coach_ai_custom_prompt)))
	coach_ai_headers = CoachAi.sanitize_custom_headers(str(cfg.get_value("coach", "ai_headers", coach_ai_headers)))
	coach_share_name = bool(cfg.get_value("coach", "share_name", coach_share_name))
	coach_share_weight = bool(cfg.get_value("coach", "share_weight", coach_share_weight))
	coach_share_hr = bool(cfg.get_value("coach", "share_hr", coach_share_hr))
	coach_share_history = bool(cfg.get_value("coach", "share_history", coach_share_history))


func online_consented() -> bool:
	return int(online_consent.get("version", 0)) == CONSENT_VERSION and str(online_consent.get("server", "")) == online_server.strip_edges()


func give_online_consent() -> void:
	online_consent = {version = CONSENT_VERSION, server = online_server.strip_edges(), on = Time.get_date_string_from_system()}


func add_shaders_ready(needs: String) -> void:
	if not shaders_ready.has(needs):
		shaders_ready.append(needs)
		shaders_ready = shaders_ready.slice(-4)      # those of older versions are of no use
		save_settings()


func save_settings(cfg_path := PATH) -> void:
	changed.emit()
	if transient and cfg_path == PATH:
		return
	var cfg := ConfigFile.new()
	for k: String in volume:
		cfg.set_value("audio", k, volume[k])
	cfg.set_value("audio", "music_duck_mode", valid_music_duck_mode(music_duck_mode))
	cfg.set_value("audio", "music_keep_ride", music_keep_ride)
	cfg.set_value("audio", "music_keep_cues", music_keep_cues)
	cfg.set_value("graphics", "quality", quality)
	cfg.set_value("graphics", "render_scale", render_scale)
	cfg.set_value("graphics", "fullscreen", fullscreen)
	cfg.set_value("graphics", "vsync", vsync)
	cfg.set_value("graphics", "max_fps", max_fps)
	cfg.set_value("graphics", "show_fps", show_fps)
	cfg.set_value("graphics", "weather", weather)
	cfg.set_value("graphics", "shaders_ready", shaders_ready)
	cfg.set_value("ride", "units", units)
	cfg.set_value("ride", "language", language)
	cfg.set_value("ride", "camera", camera)
	cfg.set_value("ride", "difficulty", difficulty)
	cfg.set_value("ride", "virtual_shifting", virtual_shifting)
	cfg.set_value("ride", "virtual_gear", virtual_gear)
	cfg.set_value("ride", "swap_shifters", swap_shifters)
	cfg.set_value("ride", "show_ride_kj", show_ride_kj)
	cfg.set_value("ride", "show_power_analogies", show_power_analogies)
	cfg.set_value("ride", "hud_essentials", hud_essentials)
	for bid: String in virtual_gearing:
		var gcfg: Dictionary = VirtualGearing.sanitize_config(virtual_gearing[bid], bid)
		var sec := "virtual_gearing." + bid
		cfg.set_value(sec, "preset", str(gcfg.preset))
		cfg.set_value(sec, "min_ratio", float(gcfg.min_ratio))
		cfg.set_value(sec, "max_ratio", float(gcfg.max_ratio))
		cfg.set_value(sec, "steps", int(gcfg.steps))
		cfg.set_value(sec, "gear", int(gcfg.gear))
	cfg.set_value("ride", "hud_scale", hud_scale)
	cfg.set_value("ride", "rider_physique", rider_physique)
	cfg.set_value("ride", "world", world_style)
	cfg.set_value("ride", "bike", bike_type)
	cfg.set_value("ride", "boat", boat_type)
	cfg.set_value("ride", "vehicle_traffic", vehicle_traffic)
	cfg.set_value("last_ride", "route", ride_route)
	cfg.set_value("last_ride", "laps", ride_laps)
	cfg.set_value("last_ride", "time_of_day", ride_tod)
	cfg.set_value("last_ride", "partner", ride_partner)
	cfg.set_value("last_ride", "ghost", ride_ghost)
	for m: String in map_routes:
		cfg.set_value("last_ride", "route_" + m, map_routes[m])
	cfg.set_value("online", "server", online_server)
	cfg.set_value("online", "chat", online_chat)
	cfg.set_value("online", "consent", online_consent)
	cfg.set_value("devices", "known", known_devices)
	cfg.set_value("devices", "bluetooth_asked", bluetooth_asked)
	var fcfg := FanControl.sanitize_config(fan_config)
	for fk: String in fcfg:
		cfg.set_value("fan", fk, fcfg[fk])
	cfg.set_value("music", "system_media", system_media)
	cfg.set_value("home_assistant", "url", ha_url)
	cfg.set_value("home_assistant", "mqtt_enabled", ha_mqtt_enabled)
	cfg.set_value("home_assistant", "mqtt_host", ha_mqtt_host)
	cfg.set_value("home_assistant", "mqtt_port", ha_mqtt_port)
	cfg.set_value("home_assistant", "mqtt_user", ha_mqtt_user)
	cfg.set_value("home_assistant", "mqtt_prefix", ha_mqtt_prefix)
	cfg.set_value("home_assistant", "mqtt_discovery", ha_mqtt_discovery)
	cfg.set_value("meetings", "client", meet_client)
	cfg.set_value("meetings", "cal_source", meet_cal_source)
	cfg.set_value("meetings", "ha_calendar", meet_ha_calendar)
	cfg.set_value("meetings", "ics_url", meet_ics_url)
	cfg.set_value("meetings", "lookahead_h", meet_lookahead_h)
	cfg.set_value("meetings", "remind_min", meet_remind_min)
	cfg.set_value("meetings", "duck_db", meet_duck_db)
	cfg.set_value("screenshare", "auto", screenshare_auto)
	cfg.set_value("screenshare", "fps", screenshare_fps)
	cfg.set_value("screenshare", "max_w", screenshare_max_w)
	cfg.set_value("screenshare", "corner", screenshare_corner)
	cfg.set_value("screenshare", "opacity", screenshare_opacity)
	cfg.set_value("screenshare", "tablet", screenshare_tablet)
	cfg.set_value("companion", "enabled", companion_enabled)
	cfg.set_value("companion", "port", clampi(companion_port, 1024, 65535))
	cfg.set_value("coach", "character", CoachLines.valid(coach_character))
	cfg.set_value("coach", "ai_enabled", coach_ai_enabled)
	cfg.set_value("coach", "ai_url", coach_ai_url.strip_edges())
	cfg.set_value("coach", "ai_model", coach_ai_model.strip_edges())
	cfg.set_value("coach", "ai_max_requests", clampi(coach_ai_max_requests, 1, 60))
	cfg.set_value("coach", "ai_uncapped", coach_ai_no_token_cap)
	cfg.set_value("coach", "ai_match_style", coach_ai_match_style)
	cfg.set_value("coach", "ai_custom_prompt", CoachAi.sanitize_custom_prompt(coach_ai_custom_prompt))
	cfg.set_value("coach", "ai_headers", CoachAi.sanitize_custom_headers(coach_ai_headers))
	cfg.set_value("coach", "share_name", coach_share_name)
	cfg.set_value("coach", "share_weight", coach_share_weight)
	cfg.set_value("coach", "share_hr", coach_share_hr)
	cfg.set_value("coach", "share_history", coach_share_history)
	SafeFile.store(cfg_path, cfg.encode_to_text())


## Per-bike virtual gearing config (lazily initialized with bike-appropriate defaults).
func get_bike_gearing(bike_id: String) -> Dictionary:
	var bid := bike_id if bike_id != "" else RidePhysics.BIKE_ROAD
	if not virtual_gearing.has(bid):
		virtual_gearing[bid] = VirtualGearing.default_config_for_bike(bid)
	return (virtual_gearing[bid] as Dictionary).duplicate()


## Stores a sanitized virtual gearing configuration for a specific bike type.
func set_bike_gearing(bike_id: String, gcfg: Dictionary) -> Dictionary:
	var bid := bike_id if bike_id != "" else RidePhysics.BIKE_ROAD
	var clean := VirtualGearing.sanitize_config(gcfg, bid)
	virtual_gearing[bid] = clean
	if bid == bike_type:
		virtual_gear = int(clean.gear)
	return clean.duplicate()


## Persists only the current gear for a specific bike type.
func set_bike_gear(bike_id: String, gear: int) -> void:
	var bid := bike_id if bike_id != "" else RidePhysics.BIKE_ROAD
	var cur := get_bike_gearing(bid)
	cur.gear = VirtualGearing.clamp_gear(gear, cur)
	virtual_gearing[bid] = cur
	if bid == bike_type:
		virtual_gear = int(cur.gear)


func _ensure_buses() -> void:
	for b: String in BUSES:
		if AudioServer.get_bus_index(b) < 0:
			AudioServer.add_bus()
			var i := AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, b)
			AudioServer.set_bus_send(i, "Master")
	# Ride sounds: no sub-bass (that is the real trainer's job).
	var ri := AudioServer.get_bus_index("Ride")
	if AudioServer.get_bus_effect_count(ri) == 0:
		var hp := AudioEffectHighPassFilter.new()
		hp.cutoff_hz = 75.0
		AudioServer.add_bus_effect(ri, hp)
	# Wind gets its own low-pass (opened up with speed by the sound rig).
	if AudioServer.get_bus_index("Wind") < 0:
		AudioServer.add_bus()
		var w := AudioServer.bus_count - 1
		AudioServer.set_bus_name(w, "Wind")
		AudioServer.set_bus_send(w, "Ride")
		var lp := AudioEffectLowPassFilter.new()
		lp.cutoff_hz = 600.0
		lp.resonance = 0.4
		AudioServer.add_bus_effect(w, lp)
	# A gentle limiter on the master keeps sums of loops and cues clean.
	var m := AudioServer.get_bus_index("Master")
	if AudioServer.get_bus_effect_count(m) == 0:
		var lim := AudioEffectHardLimiter.new()
		lim.ceiling_db = -0.5
		AudioServer.add_bus_effect(m, lim)


static func valid_music_duck_mode(mode: String) -> String:
	return mode if mode in MUSIC_DUCK_MODES else "mute"


func effective_bus_attenuation(bus: String) -> Dictionary:
	var meet_db := audio_duck_db if bus in ["Ride", "Ambience"] else 0.0
	var music_affects := false
	if music_playing and music_duck_mode != "off":
		if bus == "Ambience":
			music_affects = true
		elif bus == "Ride":
			music_affects = not music_keep_ride
		elif bus == "Cues":
			music_affects = not music_keep_cues
	var music_mute := music_affects and music_duck_mode == "mute"
	var music_db := float(MUSIC_DUCK_DB.get(music_duck_mode, 0.0)) if (music_affects and not music_mute) else 0.0
	return {duck_db = maxf(meet_db, music_db), muted = music_mute}


func apply_audio() -> void:
	for k: String in volume:
		var i := AudioServer.get_bus_index(k)
		if i >= 0:
			var v: float = volume[k]
			var att := effective_bus_attenuation(k)
			var duck := float(att.duck_db)
			var mute := v <= 0.001 or bool(att.muted)
			AudioServer.set_bus_volume_db(i, linear_to_db(maxf(v, 0.0001)) + float(TRIM_DB.get(k, 0.0)) - duck)
			AudioServer.set_bus_mute(i, mute)


func set_audio_duck(db: float) -> void:
	var clamped := clampf(db, 0.0, 30.0)
	if is_equal_approx(audio_duck_db, clamped):
		return
	audio_duck_db = clamped
	apply_audio()


func set_music_playing(playing: bool) -> void:
	if music_playing == playing:
		return
	music_playing = playing
	apply_audio()


func apply_language() -> void:
	if language != "":
		TranslationServer.set_locale(language)


## Returns the 2-letter supported language code for `locale` (or the active locale), falling back to "en".
static func supported_lang(locale := "") -> String:
	var code := (locale if locale != "" else TranslationServer.get_locale()).substr(0, 2).to_lower()
	return code if LANGUAGES.has(code) else "en"


func apply_display() -> void:
	if transient:
		return
	var win := get_window()
	if fullscreen:
		win.mode = Window.MODE_EXCLUSIVE_FULLSCREEN
	elif win.mode != Window.MODE_WINDOWED:
		win.mode = Window.MODE_WINDOWED
		_keep_on_screen(win)
	if not fullscreen and Input.mouse_mode == Input.MOUSE_MODE_HIDDEN:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = max_fps


## A window that leaves fullscreen can be as large as the whole screen, its title bar
## above the top edge where nobody can grab it.
func _keep_on_screen(win: Window) -> void:
	var id := win.get_window_id()
	var outer := Rect2i(DisplayServer.window_get_position_with_decorations(id), DisplayServer.window_get_size_with_decorations(id))
	var usable := DisplayServer.screen_get_usable_rect(win.current_screen)
	if not usable.has_area() or usable.encloses(outer):
		return
	var fit := fit_rect(outer, usable)
	var title := win.position - outer.position   # from the frame's corner to the picture's
	win.size -= outer.size - fit.size
	win.position = fit.position + title


## `outer` (a window with its frame) made small enough for `usable` (the screen without
## the taskbar) and moved inside it, no further than needed.
static func fit_rect(outer: Rect2i, usable: Rect2i) -> Rect2i:
	var size := outer.size.min(usable.size)
	return Rect2i(outer.position.clamp(usable.position, usable.end - size), size)


## Speed in the player's units.
func speed_text(mps: float) -> Array:
	if units == "imperial":
		return ["%.1f" % (mps * 2.23694), "mph"]
	return ["%.1f" % (mps * 3.6), "km/h"]


func distance_text(m: float, decimals := 2) -> Array:
	if units == "imperial":
		return [("%." + str(decimals) + "f") % (m / 1609.344), "mi"]
	return [("%." + str(decimals) + "f") % (m / 1000.0), "km"]


func height_text(m: float) -> Array:
	if units == "imperial":
		return ["%d" % roundi(m * 3.28084), "ft"]
	return ["%d" % roundi(m), "m"]


func weight_text(kg: float) -> Array:
	if units == "imperial":
		return ["%.1f" % (kg * 2.20462), "lb"]
	return ["%.1f" % kg, "kg"]
