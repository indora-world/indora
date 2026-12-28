# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideOptionsScreen
extends MenuScreen
## More about the next ride, in a sheet over the ride page: company on the road,
## riding online, and how the trainer behaves.

const PARTNERS := [0.0, 2.0, 2.5, 3.0, 3.5, 4.0]
const ONLINE := ["off", "public"]      # groups are opened and joined on the page "Together"
const W := 320.0

var setup: RideSetupScreen     # on a phone it opens from the page of the route, and takes the rows of its panel


func _init() -> void:
	overlay = true


func build() -> void:
	var o: Dictionary = game.ride_options
	var v := dialog(860)
	header(tr("SETUP_RIDE_SETTINGS" if setup != null else "SETUP_MORE"), v)
	if setup != null:
		_ride_rows(v, o)
		if setup.is_afloat():      # company, riding online and the trainer's way are for the road
			_done(v)
			return
		v.add_child(Ui.hsep())

	v.add_child(Ui.caption(tr("SETUP_COMPANY")))
	v.add_child(Ui.option_row(tr("RIDE_PARTNER"), PARTNERS.map(func(w: float) -> String: return tr("RIDE_PARTNER_OFF") if w == 0.0 else tr("RIDE_PARTNER_WKG") % w),
		maxi(0, PARTNERS.find(float(o.get("partner", 0.0)))), func(i: int) -> void: o.partner = PARTNERS[i], tr("RIDE_PARTNER_HINT"), W))
	v.add_child(Ui.toggle_row(tr("RIDE_GHOST"), bool(o.get("ghost", true)), func(on: bool) -> void: o.ghost = on))
	if str(o.get("world", "")) == WorldStyle.FANTASY:
		var row := Ui.option_row(tr("RIDE_VEHICLES"), [tr("TRAFFIC_FANTASY_OFF")], 0, func(_i: int) -> void: pass, "", W)
		(row.get_child(1) as Stepper).disabled = true
		v.add_child(row)
	else:
		var lv := VehicleTraffic.valid_level(str(o.get("vehicles", Settings.vehicle_traffic)))
		v.add_child(Ui.option_row(tr("RIDE_VEHICLES"), VehicleTraffic.LEVELS.map(func(l: String) -> String: return tr("TRAFFIC_" + l.to_upper())),
			maxi(0, VehicleTraffic.LEVELS.find(lv)), func(i: int) -> void:
				o.vehicles = VehicleTraffic.LEVELS[i]
				Settings.vehicle_traffic = o.vehicles, "", W))
	v.add_child(Ui.hsep())
	v.add_child(Ui.caption(tr("RIDE_ONLINE")))
	_online_rows(v, o)
	v.add_child(Ui.hsep())
	v.add_child(Ui.caption(tr("HOME_TRAINER")))
	v.add_child(Ui.slider_row(tr("RIDE_DIFFICULTY"), Settings.difficulty * 100.0, 0.0, 100.0, 5.0,
		func(x: float) -> String: return "%d %%" % roundi(x),
		func(x: float) -> void: Settings.difficulty = x / 100.0, tr("RIDE_DIFFICULTY_NOTE"), W))
	v.add_child(Ui.toggle_row(tr("SET_VIRTUAL_SHIFT"), Settings.virtual_shifting, func(on: bool) -> void:
		Settings.virtual_shifting = on
		game.trainer.set_virtual_shifting(on)))
	var active_bike := RidePhysics.valid_bike(str(o.get("bike", Settings.bike_type)))
	var gcfg := Settings.get_bike_gearing(active_bike)
	var preset_names := VirtualGearing.PRESET_IDS.map(func(pid: String) -> String: return tr(VirtualGearing.preset_name_key(pid)))
	var fmt_hint := func(c: Dictionary) -> String:
		var m := VirtualGearing.summary_metrics(c)
		return tr("SET_VSHIFT_SHORT") % [tr("BIKE_" + active_bike.to_upper()), int(m.count), float(m.min_ratio), float(m.max_ratio)]
	var vgear_hint: Array = [null]
	var vgear_row := Ui.option_row(tr("SET_VSHIFT_PRESET"), preset_names, maxi(0, VirtualGearing.PRESET_IDS.find(str(gcfg.preset))), func(i: int) -> void:
		var cur := Settings.get_bike_gearing(active_bike)
		cur.preset = VirtualGearing.PRESET_IDS[i]
		if str(cur.preset) != VirtualGearing.PRESET_CUSTOM:
			cur.gear = VirtualGearing.default_gear(cur)
		var clean := Settings.set_bike_gearing(active_bike, cur)
		game.apply_bike_gearing(active_bike, true)
		if vgear_hint[0] != null:
			(vgear_hint[0] as Label).text = fmt_hint.call(clean), fmt_hint.call(gcfg), W)
	vgear_hint[0] = (vgear_row.get_child(0) as Control).get_child(1)
	v.add_child(vgear_row)
	_done(v)


func _done(v: Control) -> void:
	v.add_child(Ui.gap(2))
	var done := Ui.button(tr("UI_DONE"), 0, 20, true, "check")
	done.pressed.connect(close)
	footer(v).add_child(done)       # on a phone below the part that scrolls


## The bike or boat, the direction, laps and time of day, and the rider: what the
## panel of the route has room for beside it on a computer.
func _ride_rows(v: Control, o: Dictionary) -> void:
	v.add_child(Ui.caption(tr("SETUP_RIDE")))
	if setup.is_afloat():
		v.add_child(Ui.option_row(tr("RIDE_BOAT"), RidePhysics.BOATS.map(func(id: String) -> String: return tr("BOAT_" + id.to_upper())),
			maxi(0, RidePhysics.BOATS.find(str(o.boat))), func(i: int) -> void: o.boat = RidePhysics.BOATS[i], "", W))
	else:
		var note := Ui.wrapped("", 15)
		note.add_theme_color_override("font_color", Ui.ACCENT)
		var show_note := func() -> void:
			note.text = RideSetupScreen.bike_note(str(o.bike), setup._route)
			note.visible = note.text != ""
		v.add_child(Ui.option_row(tr("RIDE_BIKE"), RidePhysics.BIKES.map(func(id: String) -> String: return tr("BIKE_" + id.to_upper())),
			maxi(0, RidePhysics.BIKES.find(str(o.bike))), func(i: int) -> void:
				o.bike = RidePhysics.BIKES[i]
				show_note.call(), "", W))
		v.add_child(note)
		show_note.call()
		v.add_child(Ui.option_row(tr("RIDE_DIRECTION"), [tr("RIDE_DIR_FWD"), tr("RIDE_DIR_REV")], 1 if setup.is_reverse() else 0,
			func(i: int) -> void:
				setup.set_reverse(i == 1)
				show_note.call(), "", W))
	v.add_child(setup.laps_row(W, Ui.ROW_LABEL))
	v.add_child(setup.tod_row(W, Ui.ROW_LABEL))
	var rider := Ui.button(tr("RIDER_CUSTOMISE"), 0, 18, false, "user")
	rider.alignment = HORIZONTAL_ALIGNMENT_LEFT
	rider.pressed.connect(func() -> void: menu.open(RiderCustomiseScreen.new()))
	v.add_child(rider)


func on_back() -> void:
	Settings.save_settings()


## Ride alone or in the public ride.
func _online_rows(v: Control, o: Dictionary) -> void:
	if Settings.online_server.strip_edges() == "":
		o.online = "off"
		v.add_child(Ui.wrapped(tr("RIDE_ONLINE_NO_SERVER"), 16))
		return
	var mode := str(o.get("online", "off"))
	v.add_child(Ui.option_row(tr("SETUP_ONLINE_MODE"), ONLINE.map(func(m: String) -> String: return tr("RIDE_ONLINE_" + m.to_upper())),
		maxi(0, ONLINE.find(mode)), func(i: int) -> void:
			o.online = ONLINE[i], tr("SETUP_ONLINE_HINT"), W))
	v.add_child(OnlineStatusRow.new(game.online_api, Settings.online_server, str(o.get("world", "")), 16, 600))
