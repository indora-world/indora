# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name HaMqtt
extends Node
## Home Assistant MQTT Auto-Discovery telemetry publisher for Indora.
##
## Publishes retained HA MQTT discovery configs on connect under
## `<discovery_prefix>/{sensor,binary_sensor}/<node_id>/<key>/config` so every
## ride metric appears automatically as a single "Indora" device in Home
## Assistant, then streams a JSON snapshot to `<topic_prefix>/state` at 1 Hz
## while riding (plus immediate updates on ride start / pause / stop).

signal status_changed
signal gear_command(cmd: String)
signal fan_speed_command(cmd: String)
signal fan_mode_command(cmd: String)

const PUBLISH_INTERVAL := 1.0

var enabled := false
var host := ""
var port := 1883
var username := ""
var password := ""
var topic_prefix := "indora"
var discovery_prefix := "homeassistant"
var device_id := "indora"

var client: MqttClient
var last_state := {}
var _pub_t := 0.0
var _last_riding := false
var _last_paused := false
var _last_in_meeting := false
var _last_mic_muted := false
var _last_virtual_gear := -1
var _last_fan_speed := -1
var _last_fan_mode := ""
var _last_fan_connected := false


func _ready() -> void:
	client = MqttClient.new()
	client.name = "MqttClient"
	add_child(client)
	client.connected.connect(_on_connected)
	client.disconnected.connect(_on_disconnected)
	client.message_received.connect(_on_message)


func is_streaming() -> bool:
	return enabled and client != null and client.is_broker_connected()


func status_text() -> String:
	if not enabled:
		return tr("HA_MQTT_OFF")
	if host.strip_edges() == "":
		return tr("HA_MQTT_NO_HOST")
	if client != null and client.is_broker_connected():
		return tr("HA_MQTT_CONNECTED") % state_topic()
	if client != null and client.last_error != "":
		return client.last_error
	return tr("HA_MQTT_CONNECTING") % [host, port]


func state_topic() -> String:
	return _clean_prefix(topic_prefix, "indora") + "/state"


func availability_topic() -> String:
	return _clean_prefix(topic_prefix, "indora") + "/status"


func gear_command_topic() -> String:
	return _clean_prefix(topic_prefix, "indora") + "/command/virtual_gear"


func fan_speed_command_topic() -> String:
	return _clean_prefix(topic_prefix, "indora") + "/command/fan_speed"


func fan_mode_command_topic() -> String:
	return _clean_prefix(topic_prefix, "indora") + "/command/fan_mode"


func apply_config() -> void:
	if client == null:
		return
	var pref := _clean_prefix(topic_prefix, "indora")
	client.host = host.strip_edges()
	client.port = clampi(port, 1, 65535)
	client.username = username.strip_edges()
	client.password = password
	client.client_id = "indora_%06x" % (absi(device_id.hash()) & 0xFFFFFF)
	client.will_topic = pref + "/status"
	client.will_payload = "offline"
	client.will_retain = true
	client.auto_reconnect = enabled
	if enabled and client.host != "":
		client.connect_broker()
	else:
		client.disconnect_broker(true)      # says "offline", see will_topic
	status_changed.emit()


func stop() -> void:
	enabled = false
	if client != null:
		client.auto_reconnect = false
		client.disconnect_broker(true)
	status_changed.emit()


## Updates live ride metrics; publishes to `<prefix>/state` at 1 Hz (or
## immediately whenever riding/paused state changes or `force == true`).
func update_telemetry(delta: float, metrics: Dictionary, force := false) -> void:
	last_state = format_state(metrics)
	if not is_streaming():
		return
	var riding := str(last_state.get("riding", "OFF")) == "ON"
	var paused := str(last_state.get("paused", "OFF")) == "ON"
	var in_meet := str(last_state.get("in_meeting", "OFF")) == "ON"
	var muted := str(last_state.get("mic_muted", "OFF")) == "ON"
	var vgear := int(last_state.get("virtual_gear", 0))
	var fspd := int(last_state.get("fan_speed", 0))
	var fmode := str(last_state.get("fan_mode", ""))
	var fconn := str(last_state.get("fan_connected", "OFF")) == "ON"
	var state_flipped := riding != _last_riding or paused != _last_paused or in_meet != _last_in_meeting or muted != _last_mic_muted or vgear != _last_virtual_gear or fspd != _last_fan_speed or fmode != _last_fan_mode or fconn != _last_fan_connected
	_pub_t += delta
	if force or state_flipped or _pub_t >= PUBLISH_INTERVAL:
		_pub_t = 0.0
		_last_riding = riding
		_last_paused = paused
		_last_in_meeting = in_meet
		_last_mic_muted = muted
		_last_virtual_gear = vgear
		_last_fan_speed = fspd
		_last_fan_mode = fmode
		_last_fan_connected = fconn
		client.publish(state_topic(), JSON.stringify(last_state), false)


func _on_connected() -> void:
	# Publish retained availability + all HA MQTT auto-discovery configs.
	client.publish(availability_topic(), "online", true)
	var configs := discovery_configs(topic_prefix, discovery_prefix, device_id)
	for entry: Dictionary in configs:
		client.publish(str(entry.topic), JSON.stringify(entry.payload), true)
	client.subscribe(gear_command_topic())
	client.subscribe(fan_speed_command_topic())
	client.subscribe(fan_mode_command_topic())
	if not last_state.is_empty():
		client.publish(state_topic(), JSON.stringify(last_state), false)
	status_changed.emit()


func _on_message(topic: String, payload: String) -> void:
	var clean := payload.strip_edges()
	if clean == "":
		return
	if topic == gear_command_topic():
		gear_command.emit(clean)
	elif topic == fan_speed_command_topic():
		fan_speed_command.emit(clean)
	elif topic == fan_mode_command_topic():
		fan_mode_command.emit(clean)


func _on_disconnected(_reason: String) -> void:
	status_changed.emit()


# --- Pure HA Discovery & State Helpers (unit-tested) ----------------------------

static func _clean_prefix(s: String, fallback: String) -> String:
	var c := s.strip_edges().trim_prefix("/").trim_suffix("/")
	return c if c != "" else fallback


static func power_zone_for(watts: float, ftp: float) -> int:
	if watts < 1.0 or ftp < 1.0:
		return 0
	var pct := watts / ftp
	if pct < 0.55: return 1
	if pct < 0.75: return 2
	if pct < 0.90: return 3
	if pct < 1.05: return 4
	if pct < 1.20: return 5
	if pct < 1.50: return 6
	return 7


static func format_state(m: Dictionary) -> Dictionary:
	var power := roundi(float(m.get("power", 0.0)))
	var ftp := maxi(50, roundi(float(m.get("ftp", 200.0))))
	var speed_kmh := snappedf(float(m.get("speed_ms", 0.0)) * 3.6, 0.1)
	var dist_km := snappedf(float(m.get("distance_m", 0.0)) / 1000.0, 0.01)
	var riding := bool(m.get("riding", false))
	var paused := bool(m.get("paused", false))
	return {
		power = power,
		power_zone = power_zone_for(float(power), float(ftp)) if riding else 0,
		cadence = roundi(float(m.get("cadence", 0.0))),
		heart_rate = roundi(float(m.get("hr", 0.0))),
		speed = speed_kmh,
		grade = snappedf(float(m.get("grade", 0.0)), 0.1),
		distance = dist_km,
		climbed = roundi(float(m.get("climbed", 0.0))),
		ride_time = roundi(float(m.get("time", 0.0))),
		ftp = ftp,
		virtual_gear = int(m.get("virtual_gear", 0)),
		fan_speed = clampi(int(m.get("fan_speed", 0)), 0, 100),
		fan_mode = FanControl.valid_mode(str(m.get("fan_mode", FanControl.MODE_SPEED))),
		fan_connected = "ON" if bool(m.get("fan_connected", false)) else "OFF",
		route = str(m.get("route", "")),
		world = str(m.get("world", "")),
		workout = str(m.get("workout", "Free ride")),
		workout_target_power = roundi(float(m.get("workout_target", 0.0))),
		riding = "ON" if riding else "OFF",
		paused = "ON" if paused else "OFF",
		in_meeting = "ON" if bool(m.get("in_meeting", false)) else "OFF",
		mic_muted = "ON" if bool(m.get("mic_muted", false)) else "OFF",
		camera_on = "ON" if bool(m.get("camera_on", false)) else "OFF",
	}


## Builds all Home Assistant MQTT Auto-Discovery topic/payload pairs for the
## Indora device.
static func discovery_configs(t_prefix := "indora", d_prefix := "homeassistant", dev_id := "indora") -> Array[Dictionary]:
	var tp := _clean_prefix(t_prefix, "indora")
	var dp := _clean_prefix(d_prefix, "homeassistant")
	var node_id := _clean_prefix(dev_id, "indora")
	var st_topic := tp + "/state"
	var av_topic := tp + "/status"
	var device := {
		"identifiers": [node_id],
		"name": "Indora",
		"manufacturer": "Indora",
		"model": "Indoor Cycling Simulator",
	}
	var sensors := [
		{key = "power", name = "Power", unit = "W", dc = "power", sc = "measurement", icon = "mdi:flash"},
		{key = "power_zone", name = "Power Zone", unit = "", dc = "", sc = "measurement", icon = "mdi:speedometer"},
		{key = "cadence", name = "Cadence", unit = "rpm", dc = "", sc = "measurement", icon = "mdi:rotate-right"},
		{key = "heart_rate", name = "Heart Rate", unit = "bpm", dc = "", sc = "measurement", icon = "mdi:heart-pulse"},
		{key = "speed", name = "Speed", unit = "km/h", dc = "speed", sc = "measurement", icon = "mdi:bike-fast"},
		{key = "grade", name = "Grade", unit = "%", dc = "", sc = "measurement", icon = "mdi:elevation-rise"},
		{key = "distance", name = "Distance", unit = "km", dc = "distance", sc = "total_increasing", icon = "mdi:map-marker-distance"},
		{key = "climbed", name = "Elevation Climbed", unit = "m", dc = "distance", sc = "total_increasing", icon = "mdi:image-filter-hdr"},
		{key = "ride_time", name = "Ride Time", unit = "s", dc = "duration", sc = "total_increasing", icon = "mdi:timer-outline"},
		{key = "ftp", name = "FTP", unit = "W", dc = "power", sc = "measurement", icon = "mdi:lightning-bolt"},
		{key = "virtual_gear", name = "Virtual Gear", unit = "", dc = "", sc = "measurement", icon = "mdi:cog"},
		{key = "route", name = "Route", unit = "", dc = "", sc = "", icon = "mdi:road-variant"},
		{key = "world", name = "World", unit = "", dc = "", sc = "", icon = "mdi:earth"},
		{key = "workout", name = "Workout", unit = "", dc = "", sc = "", icon = "mdi:dumbbell"},
		{key = "workout_target_power", name = "Workout Target Power", unit = "W", dc = "power", sc = "measurement", icon = "mdi:target"},
	]
	var out: Array[Dictionary] = []
	for s: Dictionary in sensors:
		var k: String = s.key
		var p := {
			"name": s.name,
			"unique_id": "%s_%s" % [node_id, k],
			"state_topic": st_topic,
			"value_template": "{{ value_json.%s }}" % k,
			"availability_topic": av_topic,
			"payload_available": "online",
			"payload_not_available": "offline",
			"icon": s.icon,
			"device": device,
		}
		if str(s.unit) != "":
			p["unit_of_measurement"] = s.unit
		if str(s.dc) != "":
			p["device_class"] = s.dc
		if str(s.sc) != "":
			p["state_class"] = s.sc
		out.append({topic = "%s/sensor/%s/%s/config" % [dp, node_id, k], payload = p})

	var bins := [
		{key = "riding", name = "Riding", dc = "running", icon = "mdi:bike"},
		{key = "paused", name = "Paused", dc = "", icon = "mdi:pause-circle-outline"},
		{key = "in_meeting", name = "In Meeting", dc = "occupancy", icon = "mdi:phone-in-talk"},
		{key = "mic_muted", name = "Mic Muted", dc = "", icon = "mdi:microphone-off"},
		{key = "camera_on", name = "Camera On", dc = "", icon = "mdi:video"},
	]
	for b: Dictionary in bins:
		var k: String = b.key
		var p := {
			"name": b.name,
			"unique_id": "%s_%s" % [node_id, k],
			"state_topic": st_topic,
			"value_template": "{{ value_json.%s }}" % k,
			"payload_on": "ON",
			"payload_off": "OFF",
			"availability_topic": av_topic,
			"payload_available": "online",
			"payload_not_available": "offline",
			"icon": b.icon,
			"device": device,
		}
		if str(b.dc) != "":
			p["device_class"] = b.dc
		out.append({topic = "%s/binary_sensor/%s/%s/config" % [dp, node_id, k], payload = p})

	# Virtual gear control (number entity, disabled by default in HA).
	out.append({
		topic = "%s/number/%s/virtual_gear_control/config" % [dp, node_id],
		payload = {
			"name": "Virtual Gear Control",
			"unique_id": "%s_virtual_gear_control" % node_id,
			"state_topic": st_topic,
			"command_topic": tp + "/command/virtual_gear",
			"value_template": "{{ value_json.virtual_gear }}",
			"min": 1,
			"max": 24,
			"step": 1,
			"mode": "box",
			"enabled_by_default": false,
			"availability_topic": av_topic,
			"payload_available": "online",
			"payload_not_available": "offline",
			"icon": "mdi:cog-transfer",
			"device": device,
		},
	})

	# Wahoo Headwind fan controls & connectivity (all disabled by default in HA).
	out.append({
		topic = "%s/number/%s/fan_speed_control/config" % [dp, node_id],
		payload = {
			"name": "Fan Speed Control",
			"unique_id": "%s_fan_speed_control" % node_id,
			"state_topic": st_topic,
			"command_topic": tp + "/command/fan_speed",
			"value_template": "{{ value_json.fan_speed }}",
			"min": 0,
			"max": 100,
			"step": 1,
			"unit_of_measurement": "%",
			"mode": "slider",
			"enabled_by_default": false,
			"availability_topic": av_topic,
			"payload_available": "online",
			"payload_not_available": "offline",
			"icon": "mdi:fan",
			"device": device,
		},
	})
	out.append({
		topic = "%s/select/%s/fan_mode_control/config" % [dp, node_id],
		payload = {
			"name": "Fan Mode Control",
			"unique_id": "%s_fan_mode_control" % node_id,
			"state_topic": st_topic,
			"command_topic": tp + "/command/fan_mode",
			"value_template": "{{ value_json.fan_mode }}",
			"options": [FanControl.MODE_FIXED, FanControl.MODE_SPEED, FanControl.MODE_HR],
			"enabled_by_default": false,
			"availability_topic": av_topic,
			"payload_available": "online",
			"payload_not_available": "offline",
			"icon": "mdi:fan-auto",
			"device": device,
		},
	})
	out.append({
		topic = "%s/binary_sensor/%s/fan_connected/config" % [dp, node_id],
		payload = {
			"name": "Fan Connected",
			"unique_id": "%s_fan_connected" % node_id,
			"state_topic": st_topic,
			"value_template": "{{ value_json.fan_connected }}",
			"payload_on": "ON",
			"payload_off": "OFF",
			"device_class": "connectivity",
			"enabled_by_default": false,
			"availability_topic": av_topic,
			"payload_available": "online",
			"payload_not_available": "offline",
			"icon": "mdi:fan",
			"device": device,
		},
	})
	return out


## Parses an incoming HA MQTT fan speed command payload: numeric percentage
## ("0".."100", "45.0"), "off", or relative step ("up", "+", "down", "-").
static func parse_fan_speed_command(raw: String) -> Dictionary:
	var s := raw.strip_edges().to_lower()
	if s == "":
		return {}
	if s == "up" or s == "+" or s == "faster":
		return {action = "up"}
	if s == "down" or s == "-" or s == "slower":
		return {action = "down"}
	if s == "off":
		return {action = "set", percent = 0}
	if s.is_valid_int() or s.is_valid_float():
		return {action = "set", percent = clampi(roundi(float(s)), 0, 100)}
	return {}


## Parses an incoming HA MQTT fan mode command payload: "fixed"/"manual",
## "speed"/"virtual_speed", "heart_rate"/"hr", or "cycle"/"next".
static func parse_fan_mode_command(raw: String) -> Dictionary:
	var s := raw.strip_edges().to_lower()
	if s == "":
		return {}
	if s == "fixed" or s == "manual":
		return {action = "set", mode = FanControl.MODE_FIXED}
	if s == "speed" or s == "virtual_speed":
		return {action = "set", mode = FanControl.MODE_SPEED}
	if s == "heart_rate" or s == "hr" or s == "heartrate":
		return {action = "set", mode = FanControl.MODE_HR}
	if s == "cycle" or s == "next":
		return {action = "cycle"}
	return {}


## Parses an incoming HA MQTT gear command payload: numeric gear ("14", "14.0")
## or relative step ("up", "+", "shift_up", "down", "-", "shift_down").
static func parse_gear_command(raw: String) -> Dictionary:
	var s := raw.strip_edges().to_lower()
	if s == "":
		return {}
	if s == "up" or s == "+" or s == "shift_up":
		return {action = "up"}
	if s == "down" or s == "-" or s == "shift_down":
		return {action = "down"}
	if s.is_valid_int() or s.is_valid_float():
		return {action = "set", gear = roundi(float(s))}
	return {}
