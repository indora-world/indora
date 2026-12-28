# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for Home Assistant integration: MQTT 3.1.1 wire encoding,
## Home Assistant MQTT auto-discovery payloads & telemetry formatting, HA REST
## URL validation & automation normalization, and the multi-app phone UI.
##   godot --headless --path game -s res://tests/test_home_assistant.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_mqtt_wire_packets()
	_test_ha_mqtt_discovery_and_state()
	_test_ha_api_helpers()
	_test_phone_ha_app()
	await _test_broker()
	await _test_goodbye()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _test_mqtt_wire_packets() -> void:
	# Remaining length encoding per MQTT 3.1.1 §2.2.3.
	var r0 := MqttClient.encode_remaining_length(0)
	check("remaining length 0 encodes to [0x00]", r0.size() == 1 and r0[0] == 0x00)
	var r127 := MqttClient.encode_remaining_length(127)
	check("remaining length 127 encodes to [0x7F]", r127.size() == 1 and r127[0] == 0x7F)
	var r128 := MqttClient.encode_remaining_length(128)
	check("remaining length 128 encodes to [0x80, 0x01]", r128.size() == 2 and r128[0] == 0x80 and r128[1] == 0x01)
	var r16384 := MqttClient.encode_remaining_length(16384)
	check("remaining length 16384 encodes to 3 bytes", r16384.size() == 3 and r16384[0] == 0x80 and r16384[1] == 0x80 and r16384[2] == 0x01)

	# CONNECT packet with LWT (retain), username & password.
	var conn := MqttClient.build_connect_packet("indora_test", "ha_user", "secret_pw", 30, "indora/status", "offline", true)
	# Fixed header: 0x10 + remaining length. Variable header starts at index 2 (since len < 128):
	# [0x00, 0x04, 'M', 'Q', 'T', 'T', 0x04, flags, keep_alive_hi, keep_alive_lo]
	var expected_flags := 0x02 | 0x04 | 0x20 | 0x80 | 0x40  # clean | will | will_retain | user | pass
	check("CONNECT header & MQTT 3.1.1 protocol/flags",
		conn.size() > 12 and conn[0] == 0x10
		and conn[2] == 0x00 and conn[3] == 0x04
		and conn.slice(4, 8).get_string_from_utf8() == "MQTT"
		and conn[8] == 0x04 and conn[9] == expected_flags
		and conn[10] == 0x00 and conn[11] == 30,
		"flags=0x%02x" % (conn[9] if conn.size() > 9 else 0))

	# PUBLISH packet QoS 0: retain=true => 0x31, retain=false => 0x30.
	var pub_ret := MqttClient.build_publish_packet("indora/status", "online".to_utf8_buffer(), true)
	check("PUBLISH retained sets header 0x31 & embeds topic+payload",
		pub_ret[0] == 0x31
		and pub_ret.slice(4, 4 + "indora/status".length()).get_string_from_utf8() == "indora/status"
		and pub_ret.slice(4 + "indora/status".length()).get_string_from_utf8() == "online")
	var pub_live := MqttClient.build_publish_packet("indora/state", '{"power":210}'.to_utf8_buffer(), false)
	check("PUBLISH non-retained sets header 0x30", pub_live[0] == 0x30)

	# PINGREQ & DISCONNECT fixed 2-byte frames.
	var ping := MqttClient.build_pingreq_packet()
	var disc := MqttClient.build_disconnect_packet()
	check("PINGREQ is [0xC0, 0x00]", ping.size() == 2 and ping[0] == 0xC0 and ping[1] == 0x00)
	check("DISCONNECT is [0xE0, 0x00]", disc.size() == 2 and disc[0] == 0xE0 and disc[1] == 0x00)

	# SUBSCRIBE packet (QoS 0) & incoming PUBLISH parser.
	var sub := MqttClient.build_subscribe_packet(7, "indora/command/virtual_gear")
	check("SUBSCRIBE sets header 0x82, packet_id=7, topic, QoS 0",
		sub.size() > 6 and sub[0] == 0x82 and sub[2] == 0x00 and sub[3] == 0x07 and sub[sub.size() - 1] == 0x00)
	var in_pub := MqttClient.build_publish_packet("indora/command/virtual_gear", "14".to_utf8_buffer(), false)
	var parsed := MqttClient.parse_incoming_packet(in_pub)
	check("incoming PUBLISH parser decodes topic & payload",
		int(parsed.get("type", 0)) == 3
		and str(parsed.get("topic", "")) == "indora/command/virtual_gear"
		and str(parsed.get("payload", "")) == "14"
		and int(parsed.get("consumed", 0)) == in_pub.size(),
		str(parsed))
	var truncated := MqttClient.parse_incoming_packet(in_pub.slice(0, in_pub.size() - 1))
	check("incoming parser returns empty dict on incomplete frame", truncated.is_empty())
	var suback := MqttClient.parse_incoming_packet(PackedByteArray([0x90, 0x03, 0x00, 0x07, 0x00]))
	check("incoming parser consumes SUBACK (type 9)",
		int(suback.get("type", 0)) == 9 and int(suback.get("consumed", 0)) == 5)

	# CONNACK parser.
	var ok_ack := MqttClient.parse_connack(PackedByteArray([0x20, 0x02, 0x00, 0x00]))
	var bad_ack := MqttClient.parse_connack(PackedByteArray([0x20, 0x02, 0x00, 0x04]))
	var short_ack := MqttClient.parse_connack(PackedByteArray([0x20, 0x02]))
	check("CONNACK parser accepts 0, rejects 4, returns -1 when incomplete",
		ok_ack == 0 and bad_ack == 4 and short_ack == -1)


func _test_ha_mqtt_discovery_and_state() -> void:
	var cfgs := HaMqtt.discovery_configs("indora", "homeassistant", "indora")
	var sensor_n := 0
	var bin_n := 0
	var num_n := 0
	var sel_n := 0
	var gear_ctrl_disabled := false
	var gear_ctrl_cmd := ""
	var fan_speed_disabled := false
	var fan_speed_cmd := ""
	var fan_mode_disabled := false
	var fan_mode_cmd := ""
	var fan_conn_disabled := false
	var all_valid := true
	var seen_keys := {}
	for entry: Dictionary in cfgs:
		var topic := str(entry.topic)
		var p: Dictionary = entry.payload
		if topic.begins_with("homeassistant/sensor/indora/") and topic.ends_with("/config"):
			sensor_n += 1
		elif topic == "homeassistant/binary_sensor/indora/fan_connected/config":
			bin_n += 1
			fan_conn_disabled = p.has("enabled_by_default") and not bool(p.get("enabled_by_default"))
		elif topic.begins_with("homeassistant/binary_sensor/indora/") and topic.ends_with("/config"):
			bin_n += 1
		elif topic == "homeassistant/number/indora/virtual_gear_control/config":
			num_n += 1
			gear_ctrl_disabled = p.has("enabled_by_default") and not bool(p.get("enabled_by_default"))
			gear_ctrl_cmd = str(p.get("command_topic", ""))
		elif topic == "homeassistant/number/indora/fan_speed_control/config":
			num_n += 1
			fan_speed_disabled = p.has("enabled_by_default") and not bool(p.get("enabled_by_default"))
			fan_speed_cmd = str(p.get("command_topic", ""))
		elif topic == "homeassistant/select/indora/fan_mode_control/config":
			sel_n += 1
			fan_mode_disabled = p.has("enabled_by_default") and not bool(p.get("enabled_by_default"))
			fan_mode_cmd = str(p.get("command_topic", ""))
		else:
			all_valid = false
		if not p.has("unique_id") or not p.has("state_topic") or not p.has("availability_topic") or not p.has("value_template") or not p.has("device"):
			all_valid = false
		if str(p.get("state_topic", "")) != "indora/state" or str(p.get("availability_topic", "")) != "indora/status":
			all_valid = false
		var dev: Dictionary = p.get("device", {})
		if not (dev.get("identifiers") is Array) or (dev.get("identifiers") as Array) != ["indora"]:
			all_valid = false
		seen_keys[str(p.get("unique_id", ""))] = true

	check("HA auto-discovery generates 15 sensors + 6 binary_sensors + 2 numbers + 1 select (24 total, fan entities disabled by default)",
		sensor_n == 15 and bin_n == 6 and num_n == 2 and sel_n == 1 and cfgs.size() == 24 and seen_keys.size() == 24
		and all_valid and gear_ctrl_disabled and gear_ctrl_cmd == "indora/command/virtual_gear"
		and fan_speed_disabled and fan_speed_cmd == "indora/command/fan_speed"
		and fan_mode_disabled and fan_mode_cmd == "indora/command/fan_mode"
		and fan_conn_disabled,
		"sensors=%d bins=%d nums=%d sels=%d fan_disabled=%s/%s/%s valid=%s" % [sensor_n, bin_n, num_n, sel_n, str(fan_speed_disabled), str(fan_mode_disabled), str(fan_conn_disabled), str(all_valid)])

	# Fan command parsing (speed %, relative up/down, off, and mode selection).
	check("parse_fan_speed_command handles numeric, clamping, off, up/down, and invalid",
		str(HaMqtt.parse_fan_speed_command("65").get("action", "")) == "set" and int(HaMqtt.parse_fan_speed_command("65").get("percent", -1)) == 65
		and int(HaMqtt.parse_fan_speed_command("140").get("percent", -1)) == 100
		and int(HaMqtt.parse_fan_speed_command("off").get("percent", -1)) == 0
		and str(HaMqtt.parse_fan_speed_command("up").get("action", "")) == "up"
		and str(HaMqtt.parse_fan_speed_command("+").get("action", "")) == "up"
		and str(HaMqtt.parse_fan_speed_command("down").get("action", "")) == "down"
		and str(HaMqtt.parse_fan_speed_command("-").get("action", "")) == "down"
		and HaMqtt.parse_fan_speed_command("bogus").is_empty())
	check("parse_fan_mode_command handles fixed/speed/heart_rate/cycle and invalid",
		str(HaMqtt.parse_fan_mode_command("fixed").get("mode", "")) == FanControl.MODE_FIXED
		and str(HaMqtt.parse_fan_mode_command("manual").get("mode", "")) == FanControl.MODE_FIXED
		and str(HaMqtt.parse_fan_mode_command("speed").get("mode", "")) == FanControl.MODE_SPEED
		and str(HaMqtt.parse_fan_mode_command("heart_rate").get("mode", "")) == FanControl.MODE_HR
		and str(HaMqtt.parse_fan_mode_command("hr").get("mode", "")) == FanControl.MODE_HR
		and str(HaMqtt.parse_fan_mode_command("cycle").get("action", "")) == "cycle"
		and HaMqtt.parse_fan_mode_command("bogus").is_empty())

	# Gear command parsing (absolute number and relative up/down).
	check("parse_gear_command handles numeric, float, up/down, and invalid",
		str(HaMqtt.parse_gear_command("14").get("action", "")) == "set" and int(HaMqtt.parse_gear_command("14").get("gear", 0)) == 14
		and int(HaMqtt.parse_gear_command("18.0").get("gear", 0)) == 18
		and str(HaMqtt.parse_gear_command("up").get("action", "")) == "up"
		and str(HaMqtt.parse_gear_command("+").get("action", "")) == "up"
		and str(HaMqtt.parse_gear_command("down").get("action", "")) == "down"
		and str(HaMqtt.parse_gear_command("-").get("action", "")) == "down"
		and HaMqtt.parse_gear_command("bogus").is_empty())

	# Custom prefix sanitization.
	var custom := HaMqtt.discovery_configs("/bikes/gh/", "/ha_disc/", "gh1")
	check("discovery configs sanitize leading/trailing slashes",
		str(custom[0].topic).begins_with("ha_disc/sensor/gh1/")
		and str((custom[0].payload as Dictionary).state_topic) == "bikes/gh/state")

	# Telemetry formatting & power zone calculation.
	var st := HaMqtt.format_state({
		power = 240.4,
		ftp = 250,
		cadence = 91.6,
		hr = 158.2,
		speed_ms = 10.0,       # 36.0 km/h
		grade = 4.26,
		distance_m = 12345.0,  # 12.35 km
		climbed = 312.4,
		time = 1842.7,
		virtual_gear = 14,
		fan_speed = 60,
		fan_mode = FanControl.MODE_HR,
		fan_connected = true,
		route = "Lake loop",
		world = "Alpine valley",
		workout = "Sweet Spot",
		workout_target = 225,
		riding = true,
		paused = false,
		in_meeting = true,
		mic_muted = true,
		camera_on = false,
	})
	check("format_state converts speed/distance, computes Z4 & ON/OFF flags",
		int(st.power) == 240 and int(st.power_zone) == 4 and int(st.cadence) == 92
		and int(st.heart_rate) == 158 and is_equal_approx(float(st.speed), 36.0)
		and is_equal_approx(float(st.distance), 12.35) and int(st.climbed) == 312
		and str(st.riding) == "ON" and str(st.paused) == "OFF"
		and str(st.in_meeting) == "ON" and str(st.mic_muted) == "ON" and str(st.camera_on) == "OFF"
		and int(st.fan_speed) == 60 and str(st.fan_mode) == FanControl.MODE_HR and str(st.fan_connected) == "ON"
		and int(st.workout_target_power) == 225,
		str(st))

	var idle := HaMqtt.format_state({power = 200.0, ftp = 250, riding = false, paused = true})
	check("idle state reports power_zone=0, riding=OFF, paused=ON",
		int(idle.power_zone) == 0 and str(idle.riding) == "OFF" and str(idle.paused) == "ON")


func _test_ha_api_helpers() -> void:
	check("check_url accepts LAN http & https URLs",
		HaApi.check_url("http://homeassistant.local:8123") == ""
		and HaApi.check_url("https://ha.example.org") == "")
	check("check_url rejects empty and scheme-less URLs",
		HaApi.check_url("") == "HA_ERR_NO_URL"
		and HaApi.check_url("homeassistant.local:8123") == "HA_ERR_BAD_URL")

	var raw_states := [
		{"entity_id": "light.pain_cave", "state": "on", "attributes": {"friendly_name": "Pain Cave Light"}},
		{"entity_id": "automation.z_fan", "state": "on", "attributes": {"friendly_name": "Trainer Fan", "last_triggered": "2026-12-12T18:10:00+00:00"}},
		{"entity_id": "automation.cool_down_lights", "state": "off", "attributes": {"last_triggered": null}},
		{"entity_id": "sensor.power", "state": "210", "attributes": {}},
	]
	var autos := HaApi.normalize_automations(raw_states)
	check("normalize_automations filters only automation.* and sorts by name",
		autos.size() == 2
		and str(autos[0].entity_id) == "automation.cool_down_lights"
		and str(autos[0].name) == "Cool Down Lights"
		and str(autos[0].state) == "off"
		and str(autos[0].last_triggered) == ""
		and str(autos[1].entity_id) == "automation.z_fan"
		and str(autos[1].name) == "Trainer Fan"
		and str(autos[1].state) == "on",
		str(autos))


func _test_phone_ha_app() -> void:
	var ha := HaApi.new()
	ha.transient = true
	get_root().add_child(ha)
	var mqtt := HaMqtt.new()
	get_root().add_child(mqtt)
	var phone := RidePhone.new()
	get_root().add_child(phone)
	phone.bind_home_assistant(ha, mqtt)

	var req_tabs: Array[int] = []
	phone.open_settings_requested.connect(func(tab: int) -> void: req_tabs.append(tab))

	phone.open_phone()
	phone.select_app(1)
	check("phone switches to Home Assistant app & hides music tabs",
		phone._app == 1 and not phone._music_tabs_row.visible)

	phone.enable_demo_mode(false)
	check("demo mode populates 4 Home Assistant automations",
		phone._ha_automations.size() == 4)

	# Toggle an automation off and verify state updates.
	var first_eid := str(phone._ha_automations[0].entity_id)
	phone._on_ha_toggle(first_eid, false)
	check("toggling automation updates state to off",
		str(phone._ha_automations[0].state) == "off")

	# Trigger an automation and verify brief confirmation feedback activates.
	phone._on_ha_trigger(first_eid)
	check("triggering automation sets visual feedback timer",
		phone._ha_triggered_id == first_eid and phone._ha_feedback_t > 0.5)

	# Search filter narrows list cleanly.
	phone._ha_filter = "fan"
	var filtered := phone.filtered_ha_automations()
	check("filter narrows automations list by name",
		filtered.size() == 1 and str(filtered[0].entity_id) == "automation.trainer_fan_auto_hr")

	# Switching back to Music restores Music sub-tabs.
	phone.select_app(0)
	check("switching back to Music app restores music tabs",
		phone._app == 0 and phone._music_tabs_row.visible)

	phone.close_phone()
	phone.queue_free()
	mqtt.queue_free()
	ha.queue_free()


## However the game ends, Home Assistant hears that it is gone.
func _test_goodbye() -> void:
	for way: String in ["freed", "stopped", "switched off"]:
		var srv := TCPServer.new()
		srv.listen(0, "127.0.0.1")
		var ha := HaMqtt.new()
		ha.enabled = true
		ha.host = "127.0.0.1"
		ha.port = srv.get_local_port()
		get_root().add_child(ha)
		ha.apply_config()
		var broker: StreamPeerTCP = null
		for _i in 500:
			if broker == null and srv.is_connection_available():
				broker = srv.take_connection()
				broker.put_data(PackedByteArray([0x20, 0x02, 0x00, 0x00]))
			if ha.client.is_broker_connected():
				break
			await create_timer(0.01).timeout
		var on := ha.client.is_broker_connected()
		match way:
			"freed":
				ha.free()
			"stopped":
				ha.stop()
			"switched off":
				ha.enabled = false
				ha.apply_config()
		var told := PackedByteArray()
		for _i in 200:
			if broker == null or told.size() >= 2 and told.slice(-2) == PackedByteArray([0xe0, 0x00]):
				break
			broker.poll()
			var n := broker.get_available_bytes()
			if n > 0:
				told.append_array(broker.get_data(n)[1])
			await create_timer(0.01).timeout
		var gone := MqttClient.build_publish_packet("indora/status", "offline".to_utf8_buffer(), true)
		var last := gone + MqttClient.build_disconnect_packet()
		check("mqtt: %s, it says offline once and then goodbye" % way,
			on and told.slice(-last.size()) == last and told.hex_encode().count(gone.hex_encode()) == 1,
			told.slice(-40).hex_encode())
		if is_instance_valid(ha):
			ha.free()


## Whatever a broker does, the game goes on.
func _test_broker() -> void:
	var srv := TCPServer.new()
	srv.listen(0, "127.0.0.1")
	var mqtt := MqttClient.new()
	mqtt.host = "localhost"         # ::1 comes first, where nobody listens
	mqtt.port = srv.get_local_port()
	get_root().add_child(mqtt)
	mqtt.set_process(false)
	mqtt.connect_broker()
	check("mqtt: the name of a broker is looked up beside the game", MqttClient.State.find_key(mqtt.state) == "RESOLVING", str(MqttClient.State.find_key(mqtt.state)))
	var broker: StreamPeerTCP = null
	for _i in 2000:
		mqtt._process(0.01)
		if broker == null and srv.is_connection_available():
			broker = srv.take_connection()
			broker.put_data(PackedByteArray([0x20, 0x02, 0x00, 0x00]))
		if mqtt.is_broker_connected() or mqtt.state == MqttClient.State.IDLE:
			break
		await create_timer(0.01).timeout
	check("mqtt: every address of a name is tried", mqtt.is_broker_connected(), mqtt.last_error)

	var values := JSON.stringify(HaMqtt.format_state({power = 200.0, riding = true, route = "Lake loop"}))
	var start := Time.get_ticks_msec()
	for _i in 3600:        # an hour of riding
		mqtt.publish("indora/state", values)
	var took := Time.get_ticks_msec() - start
	check("mqtt: a broker that stops reading does not hold the game up", took < 2000 and mqtt.is_broker_connected(), "%d ms" % took)
	mqtt._out._took_ms -= SendBuffer.GIVE_UP_MS
	mqtt._process(0.01)
	check("mqtt: it is given up, and tried again later", mqtt.state == MqttClient.State.IDLE and mqtt._retry_t > 0.0, mqtt.last_error)

	mqtt.host = "nobody-is-here.invalid"
	mqtt.connect_broker()
	for _i in 1000:
		mqtt._process(0.01)
		if mqtt.state == MqttClient.State.IDLE:
			break
		await create_timer(0.01).timeout
	check("mqtt: a name nobody has is an error", mqtt.state == MqttClient.State.IDLE and "nobody-is-here" in mqtt.last_error, mqtt.last_error)
	mqtt.free()
