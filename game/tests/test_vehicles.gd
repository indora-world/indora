# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for motorized traffic: procedural engine/horn synthesis,
## 3D VehicleModel builds & lights/flashing, map/surface spawn isolation,
## aggressive SUV flash/honk overtaking, and calm/fast/trail personalities.
##   godot --headless --path game -s res://tests/test_vehicles.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_synth_streams()
	_test_sign_meshes()
	_test_vehicle_models()
	_test_density_and_maps()
	_test_surface_isolation()
	_test_suv_aggressive_behavior()
	_test_other_personalities()
	_test_zero_vehicle_collisions()
	_test_room_for_riders()
	_test_meets_two_abreast()
	_test_rider_behind_a_braking_car()
	_test_passing()
	_test_traffic_signs_and_speed_limits()
	_test_dog_walkers()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _test_synth_streams() -> void:
	for kind: String in VehicleTraffic.SPECS:
		var e := VehicleTraffic.engine_stream(kind) as AudioStreamOggVorbis
		check("engine loop of %s" % kind, e != null and e.loop and e.get_length() > 3.0)
	var horn := Synth.get_stream("horn_suv")
	var hpeak := _peak_pcm16(horn.data)
	check("synth horn_suv valid one-shot",
		horn.data.size() > 8000 and horn.loop_mode == AudioStreamWAV.LOOP_DISABLED and hpeak > 0.3,
		"bytes=%d peak=%.2f" % [horn.data.size(), hpeak])
	for bname: String in ["dog_yap", "dog_woof"]:
		var bw := Synth.get_stream(bname)
		var bpeak := _peak_pcm16(bw.data)
		check("synth %s valid one-shot" % bname,
			bw.data.size() > 8000 and bw.loop_mode == AudioStreamWAV.LOOP_DISABLED and bpeak > 0.25,
			"bytes=%d peak=%.2f" % [bw.data.size(), bpeak])


## Triangle plates must survive being merged with round ones of the same material.
func _test_sign_meshes() -> void:
	var b := Landmarks.Batch.new()
	var mat := StandardMaterial3D.new()
	b.add(Landmarks._cyl(0.3, 0.3, 0.02, 12), Transform3D(Basis(), Vector3(5, 0, 0)), mat)
	b.add(Landmarks._tri_mesh(0.45, 0.02), Transform3D(), mat)
	var holder := Node3D.new()
	var box := b.build(holder, "signs").mesh.get_aabb()
	check("signs: triangle plate is in the merged mesh", box.position.x < -0.3 and box.end.x > 5.2, str(box))
	holder.free()


func _peak_pcm16(data: PackedByteArray) -> float:
	var best := 0.0
	var i := 0
	var step := maxi(2, (data.size() / 4000) * 2)
	while i + 1 < data.size():
		best = maxf(best, absf(float(data.decode_s16(i))) / 32767.0)
		i += step
	return best


func _test_vehicle_models() -> void:
	for k: String in VehicleModel.KINDS:
		var m := VehicleModel.new()
		m.setup(k, Color(-1, 0, 0), 3)
		get_root().add_child(m)
		var meshes := _count_meshes(m)
		check("model %s builds cleanly" % k,
			meshes >= 3 and m.wheel_count() == (2 if m.is_motorcycle() else 4) and m.wheelbase_front() > 0.5 and m.wheelbase_rear() > 0.5,
			"meshes=%d wheels=%d wb=%.2f" % [meshes, m.wheel_count(), m.wheelbase_front() + m.wheelbase_rear()])
		m.update(22.0, 0.12, 0.25, false, 0.0, 0.05)
		var base_tail_e := m.tail_energy()
		m.update(18.0, 0.05, 0.1, true, 0.0, 0.05)
		check("model %s brake lights brighten" % k, m.tail_energy() > base_tail_e + 3.0,
			"base=%.2f brake=%.2f" % [base_tail_e, m.tail_energy()])
		if k == VehicleModel.KIND_SUV:
			m.set_lights(VehicleModel.LIGHTS_OFF)
			var day_head_e := m.head_energy()
			m.update(22.0, 0.0, 0.0, false, 1.0, 0.05)
			check("model suv high-beam flash activates beam & emission",
				m.head_energy() > day_head_e + 15.0 and m._head_spot != null and m._head_spot.visible,
				"day=%.1f flash=%.1f" % [day_head_e, m.head_energy()])
		m.queue_free()


func _count_meshes(node: Node) -> int:
	var n := 1 if node is MeshInstance3D else 0
	for c in node.get_children():
		n += _count_meshes(c)
	return n


func _test_density_and_maps() -> void:
	check("density valley counts",
		VehicleTraffic.count_for("off", WorldStyle.VALLEY) == 0
		and VehicleTraffic.count_for("light", WorldStyle.VALLEY) == 1
		and VehicleTraffic.count_for("medium", WorldStyle.VALLEY) == 3
		and VehicleTraffic.count_for("busy", WorldStyle.VALLEY) == 10)
	check("density volcano busy", VehicleTraffic.count_for("busy", WorldStyle.VOLCANO) == 10)
	check("density fantasy always zero",
		VehicleTraffic.count_for("light", WorldStyle.FANTASY) == 0
		and VehicleTraffic.count_for("busy", WorldStyle.FANTASY) == 0)
	check("valid_level fallback", VehicleTraffic.valid_level("invalid") == "light")

	var fw := WorldGen.new(7, WorldStyle.FANTASY)
	fw.generate()
	var fr := Route.all(fw)[0]
	var fvt := VehicleTraffic.new()
	get_root().add_child(fvt)
	fvt.setup(fr, "busy", 0.0)
	check("fantasy map spawns zero vehicles", fvt.vehicles.is_empty(), "count=%d" % fvt.vehicles.size())
	fvt.queue_free()


func _test_surface_isolation() -> void:
	var w := WorldGen.new(7, WorldStyle.VALLEY)
	w.generate()
	var routes := Route.all(w)
	var lake := Route.find(routes, "lake")
	var vt := VehicleTraffic.new()
	get_root().add_child(vt)
	vt.setup(lake, "busy", 200.0)
	var any_dirt_on_road := false
	for v in vt.vehicles:
		if v.kind == VehicleModel.KIND_DIRTBIKE:
			any_dirt_on_road = true
	check("paved valley road spawns 10 road vehicles (no dirtbikes)",
		vt.vehicles.size() == 10 and not any_dirt_on_road,
		"count=%d" % vt.vehicles.size())

	var forest := Route.find(routes, "forest_loop")
	# Find a deep trail distance on forest_loop.
	var trail_d := 0.0
	for i in 200:
		var cand := float(i) * 20.0
		if forest.surface_at(cand) == RidePhysics.SURFACE_TRAIL and forest.surface_at(cand + 120.0) == RidePhysics.SURFACE_TRAIL:
			trail_d = cand + 40.0
			break
	vt.reset(forest, "busy", trail_d)
	var dirt_count := 0
	var mismatch := false
	for step_i in 120:
		vt.step(1.0 / 60.0, trail_d + float(step_i) * 0.1, 6.0, 1.6)
		for v in vt.vehicles:
			var surf := forest.surface_at(v.d)
			if v.kind == VehicleModel.KIND_DIRTBIKE:
				dirt_count += 1
				if surf != RidePhysics.SURFACE_TRAIL:
					mismatch = true
			elif surf != RidePhysics.SURFACE_ROAD:
				mismatch = true
	check("mixed MTB route keeps dirtbikes on trail & cars on road",
		dirt_count > 0 and not mismatch,
		"dirt_ticks=%d mismatch=%s" % [dirt_count, str(mismatch)])
	vt.queue_free()


func _test_suv_aggressive_behavior() -> void:
	var w := WorldGen.new(7, WorldStyle.VALLEY)
	w.generate()
	var lake := Route.find(Route.all(w), "lake")
	var vt := VehicleTraffic.new()
	get_root().add_child(vt)
	var pd := 400.0
	var pv := 8.5
	vt.setup(lake, "off", pd)
	var suv := vt.spawn_debug(VehicleModel.KIND_SUV, -36.0, 1.0)
	suv.impatient = true
	var max_flash := 0.0
	var min_pass_lane := 10.0
	var passed := false
	for i in 60 * 10:
		var dt := 1.0 / 60.0
		pd += pv * dt
		vt.step(dt, pd, pv, 1.6)
		vt.place(dt, 1.0, false)
		max_flash = maxf(max_flash, suv.flash_level)
		if absf(suv.d - pd) < 3.0:
			min_pass_lane = minf(min_pass_lane, suv.lane)
		if suv.d > pd + 15.0:
			passed = true
			break
	check("suv flashes high beams behind player", max_flash > 0.6, "max_flash=%.2f" % max_flash)
	check("suv honks dual-tone horn behind player", suv.honk_count >= 1, "honks=%d" % suv.honk_count)
	check("suv passes cleanly without colliding", passed and min_pass_lane < 0.0,
		"passed=%s pass_lane=%.2f m" % [str(passed), min_pass_lane])
	vt.queue_free()
	_test_temper(lake)


## Most drivers stay quiet: about one car in ten honks and flashes.
func _test_temper(lake: Route) -> void:
	for kind: String in [VehicleModel.KIND_SUV, VehicleModel.KIND_HATCH]:
		for impatient: bool in [false, true]:
			var vt := VehicleTraffic.new()
			get_root().add_child(vt)
			var pd := 400.0
			vt.setup(lake, "off", pd)
			var v := vt.spawn_debug(kind, -36.0, 1.0)
			v.impatient = impatient
			var max_flash := 0.0
			for i in 60 * 10:
				var dt := 1.0 / 60.0
				pd += 8.5 * dt
				vt.step(dt, pd, 8.5, 1.6)
				max_flash = maxf(max_flash, v.flash_level)
			if impatient:
				check("an impatient %s honks and flashes" % kind, v.honk_count >= 1 and max_flash > 0.6,
					"honks=%d flash=%.2f" % [v.honk_count, max_flash])
			else:
				check("a calm %s passes without a sound" % kind, v.honk_count == 0 and max_flash < 0.01 and v.d > pd,
					"honks=%d flash=%.2f" % [v.honk_count, max_flash])
			vt.queue_free()

	var vt := VehicleTraffic.new()
	get_root().add_child(vt)
	vt.setup(lake, "busy", 400.0)
	var v: VehicleTraffic.Vehicle = vt.vehicles[0]
	var loud := 0
	for i in 1000:
		vt._spawn(v, false)
		loud += 1 if v.impatient else 0
	check("about one car in ten is impatient", loud >= 70 and loud <= 130, "%d of 1000" % loud)
	vt.queue_free()


func _test_other_personalities() -> void:
	var w := WorldGen.new(7, WorldStyle.VALLEY)
	w.generate()
	var routes := Route.all(w)
	var lake := Route.find(routes, "lake")
	var forest := Route.find(routes, "forest_loop")

	var road_kinds := [VehicleModel.KIND_CITY, VehicleModel.KIND_HATCH, VehicleModel.KIND_SUV, VehicleModel.KIND_SPORTS, VehicleModel.KIND_SPORTBIKE]
	var cruises := {}
	for k: String in road_kinds:
		var vt := VehicleTraffic.new()
		get_root().add_child(vt)
		var pd := 400.0
		var pv := 8.0
		vt.setup(lake, "off", pd)
		var v := vt.spawn_debug(k, -32.0, 1.0)
		cruises[k] = v.cruise_speed
		var max_flash := 0.0
		var passed := false
		for i in 60 * 12:
			var dt := 1.0 / 60.0
			pd += pv * dt
			vt.step(dt, pd, pv, 1.6)
			max_flash = maxf(max_flash, v.flash_level)
			if v.d > pd + 12.0:
				passed = true
				break
		if k != VehicleModel.KIND_SUV:
			check("%s ignores player (no honk, no flash) and passes" % k,
				passed and v.honk_count == 0 and max_flash < 0.01,
				"passed=%s honks=%d flash=%.2f" % [str(passed), v.honk_count, max_flash])
		vt.queue_free()

	check("speed ordering hatch < suv < sports < sportbike",
		cruises[VehicleModel.KIND_HATCH] < cruises[VehicleModel.KIND_SUV]
		and cruises[VehicleModel.KIND_SUV] < cruises[VehicleModel.KIND_SPORTS]
		and cruises[VehicleModel.KIND_SPORTS] < cruises[VehicleModel.KIND_SPORTBIKE],
		"hatch=%.1f suv=%.1f sports=%.1f sportbike=%.1f" % [
			cruises[VehicleModel.KIND_HATCH], cruises[VehicleModel.KIND_SUV],
			cruises[VehicleModel.KIND_SPORTS], cruises[VehicleModel.KIND_SPORTBIKE]])

	# Dirtbike on trail passes cleanly without honking/flashing.
	var dvt := VehicleTraffic.new()
	get_root().add_child(dvt)
	var td := 80.0
	dvt.setup(forest, "off", td)
	var db := dvt.spawn_debug(VehicleModel.KIND_DIRTBIKE, -22.0, 1.0)
	var db_passed := false
	for i in 60 * 10:
		var dt := 1.0 / 60.0
		td += 5.5 * dt
		dvt.step(dt, td, 5.5, 1.6)
		if db.d > td + 10.0:
			db_passed = true
			break
	check("dirtbike passes cleanly on trail (no honk, no flash)",
		db_passed and db.honk_count == 0 and db.flash_level < 0.01,
		"passed=%s honks=%d" % [str(db_passed), db.honk_count])
	dvt.queue_free()


func _test_zero_vehicle_collisions() -> void:
	var w := WorldGen.new(7, WorldStyle.VALLEY)
	w.generate()
	var lake := Route.find(Route.all(w), "lake")

	# 1. Sustained busy traffic (10 vehicles) for 35 simulated seconds.
	var vt := VehicleTraffic.new()
	get_root().add_child(vt)
	var pd := 250.0
	vt.setup(lake, "busy", pd)
	var collisions := 0
	for i in 60 * 35:
		var dt := 1.0 / 60.0
		pd += 9.0 * dt
		vt.step(dt, pd, 9.0, 1.6)
		for a_i in vt.vehicles.size():
			for b_i in range(a_i + 1, vt.vehicles.size()):
				if VehicleTraffic.pair_collides(vt.vehicles[a_i], vt.vehicles[b_i]):
					collisions += 1
	check("busy traffic (10 vehicles, 35 s) has zero vehicle collisions", collisions == 0, "collisions=%d" % collisions)
	vt.queue_free()

	# 2. Stress test: fast sports car passing cyclist right as oncoming hatchback approaches + fast sportbike behind sports car.
	var svt := VehicleTraffic.new()
	get_root().add_child(svt)
	var pd2 := 600.0
	svt.setup(lake, "off", pd2)
	svt.spawn_debug(VehicleModel.KIND_SPORTS, -14.0, 1.0)
	svt.spawn_debug(VehicleModel.KIND_SPORTBIKE, -22.0, 1.0)
	svt.spawn_debug(VehicleModel.KIND_HATCH, 48.0, -1.0)
	var stress_col := 0
	for i in 60 * 10:
		var dt := 1.0 / 60.0
		pd2 += 8.5 * dt
		svt.step(dt, pd2, 8.5, 1.6)
		for a_i in svt.vehicles.size():
			for b_i in range(a_i + 1, svt.vehicles.size()):
				if VehicleTraffic.pair_collides(svt.vehicles[a_i], svt.vehicles[b_i]):
					stress_col += 1
	check("overtaking + oncoming stress test has zero collisions", stress_col == 0, "collisions=%d" % stress_col)
	svt.queue_free()


## A fast rider passing a slow one on a free road: no braking, no cutting in; and
## the player steers round people online, but stays on a wheel of their pace.
## A motorbike on a trail meets a rider who is just passing another one: it takes the side
## that is free, instead of dodging the one into the path of the other.
func _test_meets_two_abreast() -> void:
	const DT := 1.0 / 60.0
	var w := WorldGen.new(7, WorldStyle.VALLEY)
	w.generate()
	var r := Route.find(Route.all(w), "forest_loop")
	var at := 0.0
	while r.surface_at(at) != RidePhysics.SURFACE_TRAIL or r.surface_at(at + 220.0) != RidePhysics.SURFACE_TRAIL:
		at += 20.0
	var vt := VehicleTraffic.new()
	get_root().add_child(vt)
	vt.setup(r, "off", at)
	var bike := vt.spawn_debug("dirtbike", 160.0, -1.0)
	var slowest := INF
	var passing := VehicleTraffic.RoadUser.make(at + 40.0, 2.4, 1.0, Traffic.PASS_LANE_TRAIL * 0.18)
	var passed := VehicleTraffic.RoadUser.make(at + 43.0, 2.0, 1.0, 0.4)
	var through := 0
	for i in 60 * 25:
		for u: VehicleTraffic.RoadUser in [passing, passed]:
			u.d += u.speed * DT
		vt.step(DT, at, 0.0, 1.6, [passing, passed])
		slowest = minf(slowest, bike.speed)
		through += int(VehicleTraffic.hits(bike, passing) or VehicleTraffic.hits(bike, passed))
	check("two abreast: a motorbike coming towards them keeps clear of both", through == 0 and slowest > 3.0,
		"touching for %.2f s, slowest %.1f m/s" % [through * DT, slowest])
	var both: Array[Vector2] = [Vector2(-1.2, 0.4), Vector2(-0.37, 1.23)]
	check("two abreast: the free line is the one beside both", is_equal_approx(VehicleTraffic._free_line(0.44, both, 1.26), 1.23) and VehicleTraffic._free_line(0.44, both, 1.1) == INF)
	vt.queue_free()


## A car brakes hard for somebody: the rider behind it brakes in time.
func _test_rider_behind_a_braking_car() -> void:
	const DT := 1.0 / 60.0
	var w := WorldGen.new(7, WorldStyle.VALLEY)
	w.generate()
	var r := Route.find(Route.all(w), "lake")
	var pushed := 0      # times the car had to be moved out of the rider's way
	for speed: float in [6.0, 9.0, 12.0]:
		for gap: float in [4.0, 10.0, 16.0]:
			var vt := VehicleTraffic.new()
			var tr := Traffic.new()
			get_root().add_child(vt)
			get_root().add_child(tr)
			vt.setup(r, "off", 1000.0)
			tr.setup(r, 1, 1000.0)
			tr.vehicles = vt
			var car := vt.spawn_debug("city", 60.0)
			car.speed = speed
			car.cruise_speed = 0.0
			var x := tr.npcs[0]
			x.dir = 1.0
			x.d = car.d - gap - 1.71 - 0.95
			x.physics.speed = speed
			x.keep = 1.4
			x.lane = 1.4
			for i in int(6.0 / DT):
				tr.step(DT, 1000.0, 0.0, 1.6)
				vt.step(DT, 1000.0, 0.0, 1.6, tr.road_users())
			pushed += vt.rescues
			vt.free()
			tr.free()
	check("a rider behind a car that brakes hard does not run into it", pushed == 0, "%d times" % pushed)


func _test_passing() -> void:
	const DT := 1.0 / 60.0
	var w := WorldGen.new(7, WorldStyle.VALLEY)
	w.generate()
	var r := Route.find(Route.all(w), "lake")
	var tr := Traffic.new()
	get_root().add_child(tr)
	# The same ride gives the same riders, however fast the computer is.
	var ends := []
	for run in 2:
		var again := Traffic.new()
		get_root().add_child(again)
		again.setup(r, 3, 100.0)
		for i in 60:
			again.step(DT, 100.0, 0.0, 1.6)
		ends.append(again.npcs.map(func(x: Traffic.Npc) -> float: return x.d))
		again.queue_free()
		OS.delay_msec(300)
	check("riders: two equal runs end the same", ends[0] == ends[1], str(ends))
	tr.setup(r, 1, 100.0)
	var fast: Traffic.Npc = tr.npcs[0]
	fast.dir = 1.0
	fast.keep = 1.8
	fast.lane = 1.8
	fast.wkg = 3.4
	fast.d = 370.0
	fast.physics.speed = 9.0
	var slow := VehicleTraffic.RoadUser.make(400.0, 4.0, 1.0, 1.8)
	tr.others = [slow]
	var braked := 0.0
	var pulled_in := INF
	var was_out := false
	var turned := 0.0
	for i in 60 * 30:
		slow.d += slow.speed * DT
		tr.step(DT, 100.0, 0.0, 1.6)
		var gap := slow.d - fast.d
		if gap > 0.0 and gap < 12.0:
			braked = maxf(braked, slow.speed - fast.physics.speed)
		was_out = was_out or fast.lane < 1.0
		turned = maxf(turned, absf(fast.turn))
		if was_out and fast.lane > 1.4 and pulled_in == INF:
			pulled_in = -gap
	check("passing: never slower than the one passed while there is room", braked < 0.1, "%.2f m/s slower" % braked)
	check("passing: moves out, gets past and pulls in well ahead", was_out and fast.d > slow.d and pulled_in > 4.0, "pulled in %.1f m ahead" % pulled_in)
	check("passing: the bike steers into the move", turned > 0.04, "%.3f" % turned)
	tr.set_count(0)
	tr.others = [VehicleTraffic.RoadUser.make(108.0, 6.0, 1.0, 1.6)]
	tr.steer_player(0.02, 100.0, 8.0, 1.6, 8.0)
	check("passing: the player steers round a slower rider online", tr.player.out)
	tr.others = [VehicleTraffic.RoadUser.make(103.0, 7.8, 1.0, 1.6)]
	tr.player.out = false
	check("passing: and stays on a wheel at about their pace", not tr.has_to_pass(tr.player))
	tr.queue_free()


## Busy traffic, other riders and walkers share a road and a trail for three minutes:
## nobody drives through anybody, and nobody gets stuck.
func _test_room_for_riders() -> void:
	const DT := 1.0 / 60.0
	for spec: Array in [["volcano", "ring", 12], ["valley", "forest_loop", 8]]:
		var w := WorldGen.new(7, spec[0])
		w.generate()
		var r := Route.find(Route.all(w), spec[1])
		var vt := VehicleTraffic.new()
		var tr := Traffic.new()
		var dw := DogWalkers.new()
		for n: Node in [vt, tr, dw]:
			get_root().add_child(n)
		var pd := 300.0
		tr.setup(r, spec[2], pd)
		vt.setup(r, "busy", pd)
		dw.setup(r, pd)
		tr.vehicles = vt
		dw.vehicles = vt
		dw.traffic = tr
		var me := RidePhysics.new()
		me.speed = 8.0
		var lane := 1.6
		var through := 0
		var standing := 0
		for i in 60 * 180:
			me.step(230.0, r.grade(pd), DT)
			me.limit_speed(r.corner_speed(pd, me.speed), DT)
			me.limit_speed(minf(vt.speed_behind(pd, 1.0, lane * r.lane_scale(pd)), tr.speed_behind(pd, lane)), DT, 5.0)
			pd += me.speed * DT
			var free := minf(me.steady_speed(230.0, r.grade(pd)), r.corner_speed(pd, me.speed))
			lane = move_toward(lane, tr.steer_player(DT, pd, me.speed, lane, free), DT * 0.7 / r.lane_scale(pd))
			tr.walkers = dw.road_users()
			tr.step(DT, pd, me.speed, lane)
			dw.step(DT, pd, me.speed)
			var all := tr.road_users()
			vt.step(DT, pd, me.speed, lane, all)
			all.append(VehicleTraffic.RoadUser.make(pd, me.speed, 1.0, lane * r.lane_scale(pd)))
			for v in vt.vehicles:
				if v.speed < 0.5:
					standing += 1
				for u in all:
					if VehicleTraffic.hits(v, u):
						through += 1
		check("%s: vehicles do not drive through riders and walkers" % spec[1], through <= 30, "overlapping for %.2f s" % (through * DT))
		check("%s: traffic keeps moving" % spec[1], standing * DT < 60.0 and pd > 1000.0, "standing %.0f s, rode %.0f m" % [standing * DT, pd - 300.0])
		for n: Node in [vt, tr, dw]:
			n.queue_free()


func _test_traffic_signs_and_speed_limits() -> void:
	var vw := WorldGen.new(7, WorldStyle.VALLEY)
	vw.generate()
	var vlm := Landmarks.new()
	vlm.style = WorldStyle.VALLEY
	get_root().add_child(vlm)
	vlm.setup(vw, "Rider")
	check("valley places speed limit and warning traffic signs",
		vlm.speed_sign_count >= 6 and vlm.traffic_sign_count >= 12,
		"speed=%d total=%d" % [vlm.speed_sign_count, vlm.traffic_sign_count])
	var lake := Route.find(Route.all(vw), "lake")
	var saw_50 := false
	var saw_80 := false
	for i in 200:
		var lim := lake.speed_limit_kmh(float(i) * 25.0)
		if lim == 50:
			saw_50 = true
		elif lim == 80:
			saw_80 = true
	check("valley lake road has realistic 50 & 80 km/h zones", saw_50 and saw_80)
	vlm.queue_free()

	var fw := WorldGen.new(7, WorldStyle.FANTASY)
	fw.generate()
	var flm := Landmarks.new()
	flm.style = WorldStyle.FANTASY
	get_root().add_child(flm)
	flm.setup(fw, "Rider")
	check("fantasy map stays free of modern traffic signs",
		flm.traffic_sign_count == 0 and flm.speed_sign_count == 0,
		"total=%d" % flm.traffic_sign_count)
	flm.queue_free()


func _test_dog_walkers() -> void:
	var w := WorldGen.new(7, WorldStyle.VALLEY)
	w.generate()
	var routes := Route.all(w)
	var lake := Route.find(routes, "lake")
	var forest := Route.find(routes, "forest_loop")

	var dw := DogWalkers.new()
	get_root().add_child(dw)
	dw.setup(lake, 100.0)
	check("paved road route spawns zero trail dog walkers", dw.pairs.is_empty(), "count=%d" % dw.pairs.size())

	dw.reset(forest, 100.0)
	var saw_calm := false
	var saw_yappy := false
	var all_on_trail := true
	for p in dw.pairs:
		if p.personality == DogWalkers.PERS_CALM:
			saw_calm = true
		elif p.personality == DogWalkers.PERS_YAPPY:
			saw_yappy = true
		if forest.surface_at(p.d) != RidePhysics.SURFACE_TRAIL:
			all_on_trail = false
	check("MTB trail spawns both well-behaved & yappy dog walkers on dirt trails",
		dw.pairs.size() >= 2 and saw_calm and saw_yappy and all_on_trail,
		"count=%d calm=%s yappy=%s trail=%s" % [dw.pairs.size(), str(saw_calm), str(saw_yappy), str(all_on_trail)])

	# Deterministic pass-by test: yappy dog lunges on leash & yaps; calm dog stays composed.
	var dw2 := DogWalkers.new()
	get_root().add_child(dw2)
	var pd := 80.0
	dw2.put_player(forest, pd)
	var yappy := dw2.spawn_debug(DogWalkers.PERS_YAPPY, 18.0, -1.0)
	var calm := dw2.spawn_debug(DogWalkers.PERS_CALM, 32.0, -1.0)
	var max_yappy_lunge := 0.0
	var max_calm_lunge := 0.0
	for i in 60 * 8:
		var dt := 1.0 / 60.0
		pd += 5.5 * dt
		dw2.step(dt, pd, 5.5)
		dw2.place(dt, 1.0)
		max_yappy_lunge = maxf(max_yappy_lunge, yappy.dog_lunge)
		max_calm_lunge = maxf(max_calm_lunge, calm.dog_lunge)
	check("yappy dog strains excitedly on leash and yaps when rider passes",
		max_yappy_lunge > 0.7 and yappy.bark_count >= 1,
		"lunge=%.2f barks=%d" % [max_yappy_lunge, yappy.bark_count])
	check("well-behaved dog stays calm at heel", max_calm_lunge < 0.05, "lunge=%.2f" % max_calm_lunge)
	dw.queue_free()
	dw2.queue_free()
