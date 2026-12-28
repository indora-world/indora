# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name TrainerService
extends Node
## Wraps the native TrainerLink (Bluetooth): finds and connects the trainer,
## shifters and sensors. The keyboard simulator runs only when it is switched on
## by hand; without a trainer nothing moves.
## Sends smoothed grade (slope mode) and target power (ERG mode). Virtual gears
## work by adding an offset for the selected gear to that grade.

signal status_changed(text: String)
signal shifter_status_changed(text: String)
signal gear_changed(gear: int, ratio: float)
signal shifter_action(action: String)
signal fan_changed(percent: int, mode: String, connected: bool)
signal devices_changed

const SCAN_SECONDS := 8.0
const KINDS := ["trainer", "heart_rate", "cadence", "shifter", "fan"]
const MAX_TRIES := 3              # failed attempts before it waits for the rider
const LOOK_SECONDS := 60.0        # a missing sensor is looked for closely this long, then now and then
const SHIFTER_RETRY_COOLDOWN := 15.0 # seconds before a failed shifter is tried again automatically
## Steepest descent sent to the trainer, per cent: below it there is nothing left
## to pedal against.
const DOWNHILL_FLOOR := -1.0
## Power from which the rider pedals, whatever the cadence says.
const PEDAL_WATTS := 15.0
## With such a power a cadence is not believed below the first value (rpm), and fully
## from the second on.
const CADENCE_DOUBT := Vector2(20.0, 40.0)
## How fast the legs take up another cadence, rpm per second.
const PEDAL_RAMP := 60.0

enum Mode { SIM, ERG }

var power := 0.0
var cadence := 0.0                  # as measured: shown and recorded
var pedal_cadence := 0.0            # how fast the rider's legs turn, see pedal()
var _usual_cadence := 80.0          # what this rider likes to turn
var stroke_rate := 0.0       # strokes a minute, from a rowing machine (else 0)
var is_rower := false        # true while connected to a rowing machine (FTMS Rower Data)
var heart_rate := 0
var simulated := false            # the simulator delivers power
var sim_manual := false             # ... switched on by hand (not a test run)
var sim_power := 150.0
var sim_hr := 0.0                  # test runs (--hr): heart rate the simulator settles at, 0 = no strap
var _sim_beat := 95.0
var sim_max := 1e9
var sim_coast := false              # simulator: stop pedalling (Space) until power changes
var keyboard := false               # --sim: the status line lists the keys
const SIM_MAX_POWER := 1500.0
var _sim_noise := 0.0
var mode := Mode.SIM
var erg_target := 200
var difficulty := 1.0              # share of the real uphill grade the trainer applies
var virtual_shifting := false      # sequential virtual drivetrain (auto-enabled by BLE shifters)
var gearing_config: Dictionary = VirtualGearing.default_config_for_bike(RidePhysics.BIKE_ROAD)
var virtual_gear := VirtualGearing.DEFAULT_GEAR
var swap_shifters := false         # invert +/- shift buttons
var shifter_names: Dictionary = {} # BLE address -> advertised name
var status := ""
var force_simulator := false        # tests: never touch Bluetooth
var erg_hold := true                # simulator: follow the ERG target (off = sim_power, e.g. free-ride steps)

var memory: Node = null             # remembers connected devices (the Settings), if given
var devices: Dictionary = {}        # address -> {address, name, kind, state, rssi, battery, error, tries, scan, since}
var scanning := false
var bluetooth_ok := true            # an adapter that can scan
var bluetooth_allowed := true       # a phone's owner has to allow it first
var may_use_bluetooth: Callable = Mobile.may_use_bluetooth
var watching := false               # the devices screen is open: keep looking

var _link: Node = null
var fan := FanControl.new()
var _fan_connected := false
var _fan_last_pct := -1
var _fan_last_mode := ""
var _ignored: Dictionary = {}       # disconnected by hand: not again until asked
var _candidates: Dictionary = {}    # kind -> address, if the remembered one stays away
var _scan_no := 0
var _scan_age := 0.0
var _rescan_in := 0.0
var _missing_for := 0.0             # since the start, or since a sensor or the fan was lost
var _gone: Dictionary = {}          # kinds of sensors lost during this session
var _searched := false              # a scan has finished: "not found", not "searching"
var _lost := false
var _hr_from := ""                  # the connected heart-rate strap
var _cad_from := ""                 # the connected cadence sensor
var _hr_age := 0.0
var _cad_age := 0.0
var _grade_filtered := 0.0
var _last_sent_grade := 999.0
var _send_timer := 0.0
var _since_data := 0.0
var _crr := 0.004
var _cw := 0.51


func _ready() -> void:
	if ClassDB.class_exists("TrainerLink") and not force_simulator:
		_link = ClassDB.instantiate("TrainerLink")
		_link.name = "TrainerLink"
		add_child(_link)
		_link.device_found.connect(_on_device_found)
		_link.scan_finished.connect(_on_scan_finished)
		_link.trainer_connected.connect(_on_connected)
		_link.trainer_disconnected.connect(_on_disconnected)
		_link.shifter_connected.connect(_on_shifter_connected)
		_link.shifter_disconnected.connect(_on_shifter_disconnected)
		_link.shifter_button.connect(_on_shifter_button)
		_link.sensor_connected.connect(_on_sensor_connected)
		_link.sensor_disconnected.connect(_on_sensor_disconnected)
		_link.sensor_heart_rate.connect(_on_sensor_hr)
		_link.sensor_cadence.connect(_on_sensor_cadence)
		if _link.has_signal("fan_connected"):
			_link.fan_connected.connect(_on_fan_connected)
			_link.fan_disconnected.connect(_on_fan_disconnected)
			_link.fan_state_updated.connect(_on_fan_state)
		_link.connect_failed.connect(_on_connect_failed)
		_link.adapter_missing.connect(_on_adapter_missing)
		_link.power_updated.connect(_on_power)
		_link.heart_rate_updated.connect(_on_hr)
		if _link.has_signal("rowing_updated"):
			_link.rowing_updated.connect(_on_rowing)
		_link.error.connect(func(msg: String) -> void: push_warning("Trainer: " + msg))
		rescan()
	else:
		simulated = force_simulator       # only a test or --sim run starts with it
		bluetooth_ok = force_simulator
		_refresh_status()


func has_bluetooth() -> bool:
	return _link != null


## Something delivers power: a trainer, or the simulator switched on by hand.
func ready_to_ride() -> bool:
	return simulated or is_connected_trainer()


## The rider's own switch for the keyboard simulator; a trainer takes priority.
func set_simulator(on: bool) -> void:
	if on == simulated or (on and is_connected_trainer()):
		return
	simulated = on
	sim_manual = on
	sim_coast = false
	power = 0.0
	cadence = 0.0
	if on:
		is_rower = false
	_refresh_status()
	devices_changed.emit()


## Looks for devices now (again).
func rescan() -> void:
	if _link == null:
		return
	var was_allowed := bluetooth_allowed
	bluetooth_allowed = may_use_bluetooth.call()
	if not bluetooth_allowed:
		_on_adapter_missing("")
		return
	if not was_allowed:
		bluetooth_ok = true
	_scan_no += 1
	_scan_age = 0.0
	scanning = true
	_link.scan(SCAN_SECONDS)
	_refresh_status()
	devices_changed.emit()


## A search is on that can find something. Without an adapter each one fails at once.
func is_searching() -> bool:
	return scanning and bluetooth_ok


func connect_to(address: String) -> void:
	var d: Dictionary = devices.get(address, {})
	if d.is_empty() or d.state == "connected" or d.state == "connecting":
		return
	_ignored.erase(address)
	d.tries = 0
	if d.kind != "shifter":       # one of each kind: the old one goes
		var old := device_of(d.kind)
		if not old.is_empty() and old.address != address:
			disconnect_from(old.address)
	_connect(d)


## Disconnects and forgets: it is not taken again until asked for.
func disconnect_from(address: String) -> void:
	var d: Dictionary = devices.get(address, {})
	if d.is_empty():
		return
	_ignored[address] = true
	if memory:
		memory.forget_device(address)
	d.state = "found"
	d.battery = -1
	if _link != null:
		match str(d.kind):
			"trainer":
				_link.disconnect_device()
			"shifter":               # the radio layer drops all OpenBikeControl links together
				for a: String in shifter_names.keys():
					_ignored[a] = true
					if memory:
						memory.forget_device(a)
					if devices.has(a):
						devices[a].state = "found"
				shifter_names.clear()
				_link.disconnect_shifters()
				shifter_status_changed.emit("")
			"fan":
				_fan_connected = false
				fan.on_disconnected()
				if _link.has_method("disconnect_fan"):
					_link.disconnect_fan()
				_emit_fan_changed(true)
			_:
				_link.disconnect_sensor(address)
	if address == _hr_from:
		_hr_from = ""
		heart_rate = 0
	if address == _cad_from:
		_cad_from = ""
		cadence = 0.0
	_refresh_status()
	devices_changed.emit()


## The connected (else connecting or failed) device of a kind, or {}.
func device_of(kind: String) -> Dictionary:
	var best := {}
	var rank := {connected = 3, connecting = 2, failed = 1}
	for d: Dictionary in devices.values():
		if d.kind == kind and int(rank.get(d.state, 0)) > int(rank.get(best.get("state", ""), 0)):
			best = d
	return best


## Every device in sight: connected ones first, then by kind and signal.
func device_list() -> Array:
	var out := devices.values()
	var rank := {connected = 0, connecting = 1, failed = 2, found = 3}
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if rank[a.state] != rank[b.state]:
			return rank[a.state] < rank[b.state]
		if a.kind != b.kind:
			return KINDS.find(a.kind) < KINDS.find(b.kind)
		return a.rssi > b.rssi)
	return out


func _process(delta: float) -> void:
	if _link == null:
		return
	_missing_for += delta
	_hr_age += delta
	_cad_age += delta
	if _hr_age > 6.0:        # a strap that stops sending shows nothing, not the last beat
		heart_rate = 0
	if _cad_from != "" and _cad_age > 4.0:
		cadence = 0.0
	for d: Dictionary in devices.values():
		if d.state == "connecting":
			d.since += delta
			if d.since > 45.0:          # the radio layer itself retries for half a minute
				_on_connect_failed(d.address, "timeout")
		elif d.state == "failed" and d.kind == "shifter" and int(d.tries) >= MAX_TRIES:
			d.since += delta
			if d.since >= SHIFTER_RETRY_COOLDOWN:
				d.tries = 0
				d.since = 0.0
	if scanning:
		_scan_age += delta
		if _scan_age > SCAN_SECONDS + 6.0:     # the scan never reported back
			scanning = false
			_rescan_in = 4.0
	else:
		_rescan_in -= delta
		if _rescan_in <= 0.0 and _wants_scan():
			rescan()


## Keep looking while the trainer or a remembered shifter is missing, while the
## devices screen is open, after a sensor or the fan was lost, or briefly at startup
## for optional sensors (e.g. a heart-rate strap put on late); otherwise leave the
## radio quiet to avoid 2.4 GHz scan contention with low-power peripherals.
func _wants_scan() -> bool:
	if watching or not is_connected_trainer() or _missing_remembered_shifter() or not _gone.is_empty():
		return true
	if _missing_for < LOOK_SECONDS:
		for address: String in (memory.known_devices if memory else {}):
			if not _ignored.has(address) and devices.get(address, {}).get("state", "") != "connected":
				return true
	return false


## True when a remembered shifter is not connected and has not been ignored.
func _missing_remembered_shifter() -> bool:
	if memory == null:
		return false
	for address: String in memory.known_devices:
		if str(memory.known_devices[address].get("kind", "")) == "shifter" \
				and not _ignored.has(address) \
				and devices.get(address, {}).get("state", "") != "connected":
			return true
	return false


func _kind_of(device_name: String, services: PackedStringArray) -> String:
	var lname := device_name.to_lower()
	if services.has("fan") or lname.contains("headwind"):
		return "fan"
	if services.has("shifter"):
		return "shifter"
	if lname.contains("kickr") or lname.contains("zwift hub") or lname.contains("victory") or services.has("ftms") or services.has("power"):
		return "trainer"
	if services.has("heart_rate"):
		return "heart_rate"
	if services.has("cadence"):
		return "cadence"
	return ""


func _memorise(address: String, kind: String, device_name: String) -> void:
	if memory:
		memory.remember_device(address, kind, device_name)


func _label_of(d: Dictionary) -> String:
	return str(d.get("name", "")) if str(d.get("name", "")) != "" else str(d.get("address", ""))


func _entry(address: String, kind: String) -> Dictionary:
	if not devices.has(address):
		devices[address] = {address = address, name = "", kind = kind, state = "found", rssi = -100, battery = -1, error = "", tries = 0, scan = _scan_no, since = 0.0}
	return devices[address]


func _on_device_found(address: String, device_name: String, services: PackedStringArray, rssi: int) -> void:
	var kind := _kind_of(device_name, services)
	if kind == "":
		return
	bluetooth_ok = true
	var d := _entry(address, kind)
	if d.state == "found" or d.state == "failed":
		d.kind = kind
	if device_name != "":
		d.name = device_name
	d.rssi = rssi
	d.scan = _scan_no
	if d.state == "found" or d.state == "failed":
		_auto_connect(d)
	devices_changed.emit()


## Connects what a rider expects to connect by itself: the remembered device of
## each kind, else the first one seen.
func _auto_connect(d: Dictionary) -> void:
	if _ignored.has(d.address) or int(d.tries) >= MAX_TRIES:
		return
	if d.kind == "shifter":
		var busy := devices.values().filter(func(o: Dictionary) -> bool:
			return o.kind == "shifter" and (o.state == "connected" or o.state == "connecting"))
		if busy.size() < 2:
			_connect(d)
		return
	var other := device_of(d.kind)
	if other.get("state", "") == "connected" or other.get("state", "") == "connecting":
		return
	var preferred := str(memory.known_address(d.kind)) if memory else ""
	if preferred == "" or preferred == d.address:
		_connect(d)
	else:
		_candidates[d.kind] = d.address


func _connect(d: Dictionary) -> void:
	d.state = "connecting"
	d.error = ""
	d.since = 0.0
	_lost = false
	if _link != null:
		match str(d.kind):
			"trainer":
				_link.connect_device(d.address)
			"shifter":
				_link.connect_shifter(d.address)
			"fan":
				if _link.has_method("connect_fan"):
					_link.connect_fan(d.address)
			_:
				_link.connect_sensor(d.address, d.kind)
	_refresh_status()
	devices_changed.emit()


func _on_scan_finished() -> void:
	scanning = false
	bluetooth_ok = true
	_searched = true
	if not is_connected_trainer() or watching:
		_rescan_in = 4.0
	elif _missing_remembered_shifter():
		_rescan_in = 6.0
	else:
		_rescan_in = 20.0 if _missing_for < LOOK_SECONDS else 60.0
	for address: String in devices.keys():      # gone since the last search
		var d: Dictionary = devices[address]
		if d.scan < _scan_no and (d.state == "found" or d.state == "failed"):
			devices.erase(address)
	for kind: String in _candidates:            # the remembered one did not show up
		var d: Dictionary = devices.get(_candidates[kind], {})
		var other := device_of(kind)
		if not d.is_empty() and d.state == "found" and other.get("state", "") not in ["connected", "connecting"]:
			_connect(d)
	_candidates.clear()
	_refresh_status()
	devices_changed.emit()


func _on_adapter_missing(_message: String) -> void:
	scanning = false
	bluetooth_ok = false
	_rescan_in = 8.0
	_refresh_status()
	devices_changed.emit()


func _on_connect_failed(address: String, message: String) -> void:
	var d: Dictionary = devices.get(address, {})
	if d.is_empty() or d.state != "connecting":
		return
	d.state = "failed"
	d.error = message
	d.tries += 1
	d.since = 0.0
	_rescan_in = minf(_rescan_in, 4.0)
	_refresh_status()
	devices_changed.emit()


func _on_connected(address: String, device_name: String, control: String) -> void:
	var d := _entry(address, "trainer")
	d.kind = "trainer"
	d.state = "connected"
	d.tries = 0
	if device_name != "":
		d.name = device_name
	d.proto = control.to_upper()
	_memorise(address, "trainer", d.name)
	set_simulator(false)
	is_rower = false
	_lost = false
	_since_data = 0.0
	_last_sent_grade = 999.0
	_refresh_status()
	devices_changed.emit()
	if mode == Mode.ERG:
		_link.set_target_power(erg_target)


func _on_disconnected() -> void:
	# Stop, then look for the trainer again; never switch to the simulator.
	stroke_rate = 0.0
	is_rower = false
	for d: Dictionary in devices.values():
		if d.kind == "trainer" and d.state == "connected":
			d.state = "found"
			_lost = not _ignored.has(d.address)
	power = 0.0
	if _cad_from == "":
		cadence = 0.0
	_refresh_status()
	devices_changed.emit()
	if _lost:
		rescan()


func _on_sensor_connected(address: String, device_name: String, kind: String, battery: int) -> void:
	var d := _entry(address, kind)
	d.kind = kind
	d.state = "connected"
	d.tries = 0
	d.battery = battery
	_gone.erase(kind)
	if device_name != "":
		d.name = device_name
	_memorise(address, kind, d.name)
	if kind == "heart_rate":
		_hr_from = address
		_hr_age = 0.0
	elif kind == "cadence":
		_cad_from = address
		_cad_age = 0.0
	devices_changed.emit()


## A sensor or the fan went away by itself: found again by the next searches.
func _on_lost(address: String) -> void:
	if not devices.has(address) or devices[address].state != "connected":
		return
	_gone[devices[address].kind] = true
	_missing_for = 0.0
	devices.erase(address)
	_rescan_in = minf(_rescan_in, 2.0)


func _on_sensor_disconnected(address: String) -> void:
	_on_lost(address)
	if address == _hr_from:
		_hr_from = ""
		heart_rate = 0
	if address == _cad_from:
		_cad_from = ""
		cadence = 0.0
	devices_changed.emit()


func _on_sensor_hr(bpm: int) -> void:
	heart_rate = bpm
	_hr_age = 0.0


func _on_sensor_cadence(rpm: float) -> void:
	cadence = rpm
	_cad_age = 0.0


func _on_shifter_connected(address: String, device_name: String) -> void:
	var d := _entry(address, "shifter")
	d.kind = "shifter"
	d.state = "connected"
	d.tries = 0
	if device_name != "":
		d.name = device_name
	_memorise(address, "shifter", d.name)
	shifter_names[address] = device_name if device_name != "" else address
	if not virtual_shifting:
		set_virtual_shifting(true)
	shifter_status_changed.emit(shifter_status())
	devices_changed.emit()


func _on_shifter_disconnected(address: String) -> void:
	if devices.has(address) and devices[address].state == "connected":
		devices.erase(address)
		_rescan_in = minf(_rescan_in, 2.0)
	shifter_names.erase(address)
	shifter_status_changed.emit(shifter_status())
	devices_changed.emit()


func _on_fan_connected(address: String, device_name: String) -> void:
	var d := _entry(address, "fan")
	d.kind = "fan"
	d.state = "connected"
	d.tries = 0
	if device_name != "":
		d.name = device_name
	_memorise(address, "fan", d.name)
	_gone.erase("fan")
	_fan_connected = true
	fan.on_connected()
	_emit_fan_changed(true)
	devices_changed.emit()


func _on_fan_disconnected(address: String) -> void:
	_on_lost(address)
	_fan_connected = false
	fan.on_disconnected()
	_emit_fan_changed(true)
	devices_changed.emit()


func _on_fan_state(percent: int, hw_mode: int) -> void:
	if fan.on_hardware_state(percent, hw_mode):
		_emit_fan_changed(true)


func is_connected_fan() -> bool:
	return _fan_connected


func fan_percent() -> int:
	return fan.display_pct()


func fan_mode() -> String:
	return fan.mode()


func set_fan_config(cfg: Dictionary) -> Dictionary:
	var clean := fan.set_config(cfg)
	if str(clean.mode) == FanControl.MODE_FIXED:
		_send_fan_speed_now(int(clean.fixed_pct))
	_emit_fan_changed(true)
	return clean


func set_fan_mode(next_mode: String) -> String:
	var m := fan.set_mode(next_mode)
	if m == FanControl.MODE_FIXED:
		_send_fan_speed_now(int(fan.config.fixed_pct))
	_emit_fan_changed(true)
	return m


func cycle_fan_mode() -> String:
	var m := fan.cycle_mode()
	if m == FanControl.MODE_FIXED:
		_send_fan_speed_now(int(fan.config.fixed_pct))
	_emit_fan_changed(true)
	return m


func set_fan_power(pct: int) -> int:
	var next := fan.set_direct_power(pct)
	_send_fan_speed_now(next)
	_emit_fan_changed(true)
	return next


func step_fan_power(dir: int) -> int:
	var next := fan.step_power(dir)
	_send_fan_speed_now(next)
	_emit_fan_changed(true)
	return next


func update_fan(speed_mps: float, active_ride: bool, paused: bool, dt: float) -> void:
	var send_pct := fan.update(speed_mps, heart_rate, active_ride, paused, dt)
	if send_pct >= 0 and _fan_connected and _link != null and _link.has_method("set_fan_speed"):
		_link.set_fan_speed(send_pct)
	_emit_fan_changed(false)


func _send_fan_speed_now(pct: int) -> void:
	if _fan_connected and _link != null and _link.has_method("set_fan_speed"):
		fan._last_sent = pct
		fan._dirty = false
		fan._send_timer = 0.0
		_link.set_fan_speed(pct)


func _emit_fan_changed(force: bool) -> void:
	var pct := fan.display_pct()
	var m := fan.mode()
	if force or pct != _fan_last_pct or m != _fan_last_mode:
		_fan_last_pct = pct
		_fan_last_mode = m
		fan_changed.emit(pct, m, _fan_connected)


func set_resistance_model(crr: float, cw: float) -> void:
	_crr = crr
	_cw = cw


func set_virtual_shifting(on: bool) -> void:
	if virtual_shifting == on:
		return
	virtual_shifting = on
	_last_sent_grade = 999.0
	_send_timer = 1.0
	if virtual_shifting and mode == Mode.SIM and is_connected_trainer():
		_send_sim_now()


func gear_count() -> int:
	return VirtualGearing.gear_count(gearing_config)


func virtual_gear_ratio() -> float:
	return VirtualGearing.ratio(virtual_gear, gearing_config)


func virtual_gear_detail() -> String:
	return VirtualGearing.gear_detail(virtual_gear, gearing_config)


## Applies a virtual gearing preset or custom configuration. When `preserve_ratio`
## is true, chooses the gear closest to the previous ratio instead of resetting.
func set_gearing_config(cfg: Dictionary, preserve_ratio := false) -> void:
	var old_ratio := virtual_gear_ratio()
	var clean := VirtualGearing.sanitize_config(cfg)
	gearing_config = clean
	var next_gear := VirtualGearing.nearest_gear_for_ratio(old_ratio, clean) if preserve_ratio else int(clean.gear)
	virtual_gear = VirtualGearing.clamp_gear(next_gear, clean)
	_last_sent_grade = 999.0
	if virtual_shifting and mode == Mode.SIM and is_connected_trainer():
		_send_sim_now()
	gear_changed.emit(virtual_gear, virtual_gear_ratio())


func shift_up() -> bool:
	return set_virtual_gear(virtual_gear + 1)


func shift_down() -> bool:
	return set_virtual_gear(virtual_gear - 1)


func set_virtual_gear(gear: int) -> bool:
	var next := VirtualGearing.clamp_gear(gear, gearing_config)
	if next == virtual_gear:
		return false
	virtual_gear = next
	if virtual_shifting and mode == Mode.SIM and is_connected_trainer():
		_send_sim_now()
	gear_changed.emit(virtual_gear, virtual_gear_ratio())
	return true


func has_shifter() -> bool:
	return not shifter_names.is_empty()


func shifter_status() -> String:
	if shifter_names.is_empty():
		return ""
	var unique: Array[String] = []
	for n: Variant in shifter_names.values():
		var s := str(n)
		if s != "" and not unique.has(s):
			unique.append(s)
	var joined := ", ".join(unique)
	var fmt := tr("SHIFTER_CONNECTED")
	return fmt % joined if fmt.contains("%s") else joined


func toggle_erg() -> void:
	set_erg(mode == Mode.SIM)


func set_erg(on: bool) -> void:
	mode = Mode.ERG if on else Mode.SIM
	_last_sent_grade = 999.0
	if not is_connected_trainer():
		return
	if mode == Mode.ERG:
		_link.set_target_power(erg_target)


## Called in every frame of a workout: the trainer only hears about a change.
func set_erg_target(watts: int) -> void:
	var target := clampi(watts, 50, 1500)
	if target == erg_target:
		return
	erg_target = target
	if mode == Mode.ERG and is_connected_trainer():
		_link.set_target_power(erg_target)


func is_connected_trainer() -> bool:
	return _link != null and _link.connected


func mode_text() -> String:
	if mode == Mode.ERG:
		return tr("MODE_ERG") % erg_target
	return tr("MODE_SIM") % roundi(difficulty * 100.0)


## The mode for the ride display, which shows an ERG target beside the power: how
## much of the road's slope is felt only when it is not all of it.
func mode_name() -> String:
	if mode == Mode.ERG:
		return tr("MODE_ERG_NAME")
	return tr("MODE_SIM_NAME") if difficulty > 0.995 else mode_text()


## Call every physics frame with the current road grade (percent).
func update(grade_percent: float, dt: float) -> void:
	if simulated:
		# In ERG the trainer holds the target, so the simulator does too.
		var want := float(erg_target) if mode == Mode.ERG and erg_hold else sim_power
		if sim_hr > 0.0:
			_sim_beat = lerpf(_sim_beat, sim_hr, 1.0 - exp(-dt / 90.0))
			heart_rate = roundi(_sim_beat)
		if sim_coast:
			want = 0.0
		# Tests: a simulated rider who cannot hold more than sim_max (ramp test).
		var spent := want > sim_max
		want = minf(want, sim_max * (0.6 if spent else 1.0))
		_sim_noise = lerpf(_sim_noise, randf_range(-0.06, 0.06), 1.0 - exp(-dt * 2.0))
		power = move_toward(power, want, 400.0 * dt) * (1.0 + _sim_noise)
		var base_cad := 88.0
		if virtual_shifting and mode == Mode.SIM:
			base_cad = clampf(88.0 * pow(VirtualGearing.FALLBACK_REF_RATIO / virtual_gear_ratio(), 0.28), 58.0, 118.0)
		cadence = (40.0 if spent else base_cad) if power > 0.0 else 0.0
	else:
		_since_data += dt
		if _since_data > 3.0:
			power = 0.0
			stroke_rate = 0.0
			if _cad_from == "":
				cadence = 0.0
	var effective := grade_percent * difficulty if grade_percent > 0.0 else maxf(grade_percent * difficulty, DOWNHILL_FLOOR)
	_grade_filtered = lerpf(_grade_filtered, effective, 1.0 - exp(-dt / 1.5))
	_send_timer += dt
	if mode == Mode.SIM and is_connected_trainer() and _send_timer >= 1.0:
		var target := _sim_grade_to_send()
		if absf(target - _last_sent_grade) >= 0.1 or _send_timer >= 5.0:
			_send_sim_now()


## How fast the rider's legs turn, rpm; once per frame. A trainer sends its power at once,
## but needs a turn or two for the cadence, reads far too low after a stop, or never sends
## one: until there is a believable value the legs follow an estimate, slower while the
## bike (speed, m/s) gets going.
func pedal(speed: float, dt: float) -> float:
	var want := cadence
	if power >= PEDAL_WATTS and stroke_rate <= 0.0:     # a rowing machine counts strokes
		if cadence > 50.0:
			_usual_cadence = lerpf(_usual_cadence, minf(cadence, 110.0), 1.0 - exp(-dt / 20.0))
		var guess := _usual_cadence * lerpf(0.45, 1.0, smoothstep(0.0, 4.0, speed))
		want = lerpf(guess, cadence, smoothstep(CADENCE_DOUBT.x, CADENCE_DOUBT.y, cadence))
	pedal_cadence = move_toward(pedal_cadence, want, PEDAL_RAMP * dt) if want > 0.0 else 0.0
	return pedal_cadence


func trainer_grade() -> float:
	return _grade_filtered


func _sim_grade_to_send() -> float:
	if virtual_shifting:
		var offset := VirtualGearing.grade_offset(virtual_gear, gearing_config)
		# A descent never feels lighter than the flat road in the same gear.
		return clampf(maxf(_grade_filtered + offset, minf(offset, DOWNHILL_FLOOR)), -12.0, 20.0)
	return _grade_filtered


func _send_sim_now() -> void:
	if not is_connected_trainer():
		return
	var target := _sim_grade_to_send()
	_link.set_simulation(target, 0.0, _crr, _cw)
	_last_sent_grade = target
	_send_timer = 0.0


## Debug (screenshots): devices as they might be found, no radio involved.
func demo_devices() -> void:
	bluetooth_ok = true
	for row: Array in [["A1", "Smart Trainer 5421", "trainer", "connected", -1], ["B2", "HR Strap 0917", "heart_rate", "connected", 83],
			["C3", "Cadence 22", "cadence", "failed", -1], ["F6", "HEADWIND 4102", "fan", "connected", -1],
			["D4", "Power meter L", "trainer", "found", -1], ["E5", "Watch", "heart_rate", "found", -1]]:
		var d := _entry(row[0], row[2])
		d.name = row[1]
		d.state = row[3]
		d.battery = row[4]
		d.proto = "FTMS"
	_fan_connected = true
	heart_rate = 132
	devices_changed.emit()


## The language has changed.
func retranslate() -> void:
	_refresh_status()


## The one line about the trainer that the ride display and the menus show.
func _refresh_status() -> void:
	var t := device_of("trainer")
	var state := str(t.get("state", ""))
	var text := ""
	if simulated:
		if keyboard or sim_manual:
			text = tr("TRAINER_SIM_NOSAVE") + "\n" + tr(Mobile.text_key("TRAINER_SIM_KEYS"))
		else:
			text = tr("TRAINER_SIM")
	elif state == "connected":
		text = tr("TRAINER_CONNECTED") % [_label_of(t), t.get("proto", "")]
	elif state == "connecting":
		text = tr("TRAINER_CONNECTING") % _label_of(t)
	elif not bluetooth_allowed:
		text = tr("TRAINER_NOT_ALLOWED")
	elif not bluetooth_ok:
		text = tr("TRAINER_NO_BT")
	elif _lost:
		text = tr("TRAINER_LOST")
	elif state == "failed":
		text = tr("TRAINER_FAILED") % _label_of(t)
	else:
		text = tr("TRAINER_NONE") if _searched else tr("TRAINER_SEARCHING")
	if text != status:
		_set_status(text)


func _set_status(text: String) -> void:
	status = text
	status_changed.emit(text)


func _on_shifter_button(action: String) -> void:
	if action.begins_with("gear_set:"):
		if not virtual_shifting:
			set_virtual_shifting(true)
		if mode == Mode.SIM:
			set_virtual_gear(int(action.trim_prefix("gear_set:")))
		return
	if action == "shift_up" or action == "shift_down":
		var up := (action == "shift_up") != swap_shifters
		if not virtual_shifting:
			set_virtual_shifting(true)
		if mode == Mode.SIM:
			if up:
				shift_up()
			else:
				shift_down()
		return
	shifter_action.emit(action)


## A rowing machine or ergometer. -1 = not in this reading. Its stroke rate
## stands in for the cadence, as rowing records it.
func _on_rowing(spm: float, _strokes: int, _pace_s: int, watts: int, _resistance: int) -> void:
	is_rower = true
	if spm >= 0.0:
		stroke_rate = spm
		if _cad_from == "":
			cadence = spm
	if watts >= 0:
		power = float(watts)
	_since_data = 0.0


func _on_power(watts: int, rpm: float) -> void:
	power = float(watts)
	if _cad_from == "":       # a cadence sensor knows better than the trainer's estimate
		cadence = rpm
	_since_data = 0.0


func _on_hr(bpm: int) -> void:
	if _hr_from == "":        # a strap of its own comes first
		heart_rate = bpm
		_hr_age = 0.0
