# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideHistory
extends RefCounted
## Everything the game remembers about past rides (user://history.json):
## the ride list, personal records (power curve, longest ride, lap and segment
## times), fitness / fatigue / form from the daily training load, weekly totals,
## achievements and experience levels.

const PATH := "user://history.json"
## Power-curve durations in seconds.
const CURVE := [5, 15, 30, 60, 180, 300, 600, 1200, 1800, 3600]
const FITNESS_DAYS := 42.0
const FATIGUE_DAYS := 7.0
const ACHIEVEMENT_XP := 100

## id: [title key, description key, test(history, ride) -> bool]
const ACHIEVEMENTS := [
	"first_ride", "first_workout", "ramp_test", "ride_1h", "ride_2h", "kj_1000",
	"dist_100", "dist_500", "dist_1000", "climb_1000", "climb_8849", "first_lap",
	"laps_10", "segment_pr", "partner", "ghost", "week_goal", "streak_3", "level_5", "level_10",
	"secret_first", "secret_all",
]
## Things hidden in the valley (see Landmarks), found by riding past them.
const SECRETS := ["lake_monster", "ufo", "yeti", "gnomes", "sofa", "graffiti", "radar",
	"troll", "hot_tub", "elf_doors", "lava_bbq", "plane", "hot_dog", "frog_king", "sword_stone", "gingerbread", "dragon_egg"]

var rides: Array = []            # newest last
var records := {}                # "p5": {value, date}, "lap:<route>": {value, date}, "seg:<id>": ...
var achievements := {}           # id -> unix time unlocked
var secrets := {}                # secret id -> unix time found
var weekly_goal_min := 180
var active_plan := {}            # {id, start (unix)}
var path := PATH
var transient := false


func load_history() -> void:
	var data := SafeFile.read_json(path, "rides")
	if data.is_empty():
		return
	rides = (data.rides as Array).filter(func(r: Variant) -> bool: return r is Dictionary)
	records = _part(data, "records")
	achievements = _part(data, "achievements")
	secrets = _part(data, "secrets")
	active_plan = _part(data, "active_plan")
	weekly_goal_min = int(data.get("weekly_goal_min", weekly_goal_min))


static func _part(data: Dictionary, key: String) -> Dictionary:
	var part: Variant = data.get(key)
	return part if part is Dictionary else {}


func save_history() -> void:
	if transient:
		return
	SafeFile.store(path, JSON.stringify({rides = rides, records = records, achievements = achievements, secrets = secrets, weekly_goal_min = weekly_goal_min, active_plan = active_plan}, "\t"))


## Builds a ride entry from the stats of a finished ride.
static func make_entry(stats: RideStats, ftp: int, info: Dictionary) -> Dictionary:
	var s := stats.summary(ftp)
	var best := {}
	for d: int in CURVE:
		if stats.seconds() >= d:
			best[str(d)] = roundi(stats.best_avg(d))
	var e := {
		date = info.get("date", Time.get_unix_time_from_system()),
		route = info.get("route", "lake"),
		seconds = s.seconds,
		distance = info.get("distance", 0.0),
		climbed = info.get("climbed", 0.0),
		avg = s.avg, max = s.max, wp = s.np, load = s.tss, kj = s.kj,
		avg_hr = s.avg_hr, ftp = ftp, best = best,
		workout = info.get("workout", ""),
		workout_id = info.get("workout_id", ""),
		ramp = info.get("ramp", false),
		compliance = info.get("compliance", 0.0),
		laps = info.get("laps", []),          # lap times in seconds
		other_laps = info.get("other_laps", {}),  # route id -> lap times on routes left during the ride
		segments = info.get("segments", {}),  # id -> best time in this ride
		partner_s = info.get("partner_s", 0.0),
		ghost_beaten = info.get("ghost_beaten", false),
	}
	return e


## Adds a finished ride; returns what it earned:
## {records: [[key, old, new]], achievements: [id], xp, level_before, level_after}
## `on_the_way`: achievements unlocked while riding (see find_secret).
func add_ride(e: Dictionary, on_the_way: Array = []) -> Dictionary:
	var xp_before := xp() - ACHIEVEMENT_XP * on_the_way.size()
	var level_before := level_for(xp_before)
	var earned := {records = [], achievements = on_the_way.duplicate(), xp = 0, level_before = level_before, level_after = level_before}
	for d: String in e.best:
		_record("p" + d, float(e.best[d]), e.date, earned, true)
	_record("longest", float(e.seconds), e.date, earned, true)
	_record("distance", float(e.distance), e.date, earned, true)
	_record("climb", float(e.climbed), e.date, earned, true)
	var laps: Array = e.laps
	for t in laps:
		_record("lap:" + str(e.route), float(t), e.date, earned, false)
	var others: Dictionary = e.get("other_laps", {})
	for id: String in others:
		for t in others[id]:
			_record("lap:" + id, float(t), e.date, earned, false)
	var segs: Dictionary = e.segments
	for id: String in segs:
		_record("seg:" + id, float(segs[id]), e.date, earned, false)
	rides.append(e)
	for id: String in ACHIEVEMENTS:
		if not achievements.has(id) and _test(id, e):
			achievements[id] = e.date
			earned.achievements.append(id)
	# Levels can unlock achievements too.
	for id: String in ["level_5", "level_10"]:
		if not achievements.has(id) and _test(id, e):
			achievements[id] = e.date
			if not earned.achievements.has(id):
				earned.achievements.append(id)
	earned.xp = xp() - xp_before
	earned.level_after = level()
	save_history()
	return earned


func _record(key: String, value: float, date: float, earned: Dictionary, higher_better: bool) -> void:
	if value <= 0.0:
		return
	var old: Variant = records.get(key)
	var better: bool = old == null or (value > float(old.value) if higher_better else value < float(old.value))
	if better:
		# The first ride sets the marks quietly; later improvements are announced,
		# once per key (a ride with several faster laps reports the best one
		# against the mark it started with).
		if old != null and not key in ["distance", "climb", "longest"]:
			var listed := false
			for rec: Array in earned.records:
				if rec[0] == key:
					rec[2] = value
					listed = true
			if not listed and float(old.date) != date:
				earned.records.append([key, float(old.value), value])
		records[key] = {value = value, date = date}


## Live check during a ride: is this a new best for the key?
func beats(key: String, value: float, higher_better := true) -> bool:
	var old: Variant = records.get(key)
	if old == null:
		return false
	return value > float(old.value) if higher_better else value < float(old.value)


func best(key: String) -> float:
	var r: Variant = records.get(key)
	return float(r.value) if r != null else 0.0


func _test(id: String, e: Dictionary) -> bool:
	match id:
		"first_ride": return e.seconds >= 300
		"first_workout": return str(e.workout) != "" and float(e.compliance) >= 0.5
		"ramp_test": return bool(e.ramp)
		"ride_1h": return e.seconds >= 3600
		"ride_2h": return e.seconds >= 7200
		"kj_1000": return e.kj >= 1000
		"dist_100": return total("distance") >= 100000.0
		"dist_500": return total("distance") >= 500000.0
		"dist_1000": return total("distance") >= 1000000.0
		"climb_1000": return total("climbed") >= 1000.0
		"climb_8849": return total("climbed") >= 8849.0
		"first_lap": return _laps_of(e) > 0
		"laps_10": return total_laps() >= 10
		"segment_pr": return not (e.segments as Dictionary).is_empty() and rides.size() > 1 and _any_segment_record(e)
		"partner": return float(e.partner_s) >= 600.0
		"ghost": return bool(e.ghost_beaten)
		"week_goal": return week_minutes(0) >= weekly_goal_min
		"streak_3": return streak_weeks() >= 3
		"level_5": return level() >= 5
		"level_10": return level() >= 10
		"secret_first": return secrets.size() >= 1
		"secret_all": return secrets.size() >= SECRETS.size()
	return false


## Marks a secret found (once); returns the achievements it unlocked.
func find_secret(id: String) -> Array:
	var out := []
	if secrets.has(id):
		return out
	var now := Time.get_unix_time_from_system()
	secrets[id] = now
	for a: String in ["secret_first", "secret_all"]:
		if not achievements.has(a) and _test(a, {}):
			achievements[a] = now
			out.append(a)
	save_history()
	return out


func _any_segment_record(e: Dictionary) -> bool:
	for id: String in e.segments:
		var r: Variant = records.get("seg:" + id)
		if r != null and float(r.date) == float(e.date):
			# Only counts once there was an earlier time on this segment.
			var n := 0
			for ride: Dictionary in rides:
				if (ride.get("segments", {}) as Dictionary).has(id):
					n += 1
			if n >= 2:
				return true
	return false


func total(key: String) -> float:
	var s := 0.0
	for r: Dictionary in rides:
		s += float(r.get(key, 0.0))
	return s


func total_laps() -> int:
	var n := 0
	for r: Dictionary in rides:
		n += _laps_of(r)
	return n


static func _laps_of(ride: Dictionary) -> int:
	var n := (ride.get("laps", []) as Array).size()
	for l: Array in (ride.get("other_laps", {}) as Dictionary).values():
		n += l.size()
	return n


# --- Plans ----------------------------------------------------------------------

func set_plan(plan_id: String) -> void:
	active_plan = {} if plan_id == "" else {id = plan_id, start = Time.get_unix_time_from_system()}
	save_history()


## Which plan workouts are done ("week:index" -> true): rides since the plan
## started are matched to the plan's workouts in order.
func plan_done(plan: Dictionary) -> Dictionary:
	var out := {}
	if str(active_plan.get("id", "")) != str(plan.id):
		return out
	var start := float(active_plan.get("start", 0.0))
	var used := {}
	var weeks: Array = plan.weeks
	for wi in weeks.size():
		for k in (weeks[wi] as Array).size():
			var wid := str(weeks[wi][k])
			for ri in rides.size():
				var r: Dictionary = rides[ri]
				if used.has(ri) or float(r.date) < start or str(r.get("workout_id", "")) != wid:
					continue
				if float(r.get("compliance", 0.0)) >= 0.5 or bool(r.get("ramp", false)):
					used[ri] = true
					out["%d:%d" % [wi, k]] = true
					break
	return out


## [week, index, workout id] of the next open plan workout, or [] when done.
func plan_next(plan: Dictionary) -> Array:
	var done := plan_done(plan)
	var weeks: Array = plan.weeks
	for wi in weeks.size():
		for k in (weeks[wi] as Array).size():
			if not done.has("%d:%d" % [wi, k]):
				return [wi, k, str(weeks[wi][k])]
	return []


# --- Levels --------------------------------------------------------------------

## Experience: 1 per kJ of work, a bonus per completed workout and per achievement.
func xp() -> int:
	var x := 0.0
	for r: Dictionary in rides:
		x += float(r.get("kj", 0))
		if str(r.get("workout", "")) != "" and float(r.get("compliance", 0.0)) >= 0.5:
			x += 150.0
	x += ACHIEVEMENT_XP * achievements.size()
	return int(x)


## Level n needs 300·n·(n+1)/2 experience in total (300, 900, 1800, ...).
static func level_for(x: int) -> int:
	var n := 1
	while x >= xp_for_level(n + 1):
		n += 1
	return n


static func xp_for_level(n: int) -> int:
	return 300 * (n - 1) * n / 2


func level() -> int:
	return level_for(xp())


## 0..1 progress towards the next level.
func level_progress() -> float:
	var x := xp()
	var n := level_for(x)
	var a := xp_for_level(n)
	var b := xp_for_level(n + 1)
	return float(x - a) / float(b - a)


# --- Weeks and trends ------------------------------------------------------------

## Monday 00:00 local time of the week `weeks_ago` weeks back.
static func week_start(now: float, weeks_ago: int) -> float:
	var tz: Dictionary = Time.get_time_zone_from_system()
	var local := now + float(tz.get("bias", 0)) * 60.0
	var day := floorf(local / 86400.0)
	var weekday := int(day + 3) % 7       # 1970-01-01 was a Thursday; 0 = Monday
	var monday := (day - weekday - 7 * weeks_ago) * 86400.0
	return monday - float(tz.get("bias", 0)) * 60.0


func week_totals(weeks_ago: int, now := -1.0) -> Dictionary:
	if now < 0.0:
		now = Time.get_unix_time_from_system()
	var a := week_start(now, weeks_ago)
	var b := a + 7 * 86400.0
	var out := {seconds = 0.0, distance = 0.0, climbed = 0.0, load = 0.0, rides = 0}
	for r: Dictionary in rides:
		var d := float(r.date)
		if d >= a and d < b:
			out.seconds += float(r.seconds)
			out.distance += float(r.distance)
			out.climbed += float(r.climbed)
			out.load += float(r.load)
			out.rides += 1
	return out


func week_minutes(weeks_ago: int) -> float:
	return float(week_totals(weeks_ago).seconds) / 60.0


## Consecutive weeks (ending with this one or last week) that reached the goal.
func streak_weeks() -> int:
	var n := 0
	var k := 0 if week_minutes(0) >= weekly_goal_min else 1
	while k < 520 and week_minutes(k) >= weekly_goal_min:
		n += 1
		k += 1
	return n


## Daily fitness (42-day average load), fatigue (7-day) and form (fitness - fatigue)
## for the last `days` days, oldest first: [[fitness, fatigue, form], ...]
func trend(days: int, now := -1.0) -> Array:
	if now < 0.0:
		now = Time.get_unix_time_from_system()
	var today := floorf(now / 86400.0)
	var first := today - days + 1
	var start := first
	for r: Dictionary in rides:
		start = minf(start, floorf(float(r.date) / 86400.0))
	var load_by_day := {}
	for r: Dictionary in rides:
		var d := int(floorf(float(r.date) / 86400.0))
		load_by_day[d] = float(load_by_day.get(d, 0.0)) + float(r.load)
	var fit := 0.0
	var fat := 0.0
	var out: Array = []
	var d := int(start)
	while d <= int(today):
		var l := float(load_by_day.get(d, 0.0))
		var form := fit - fat
		fit += (l - fit) / FITNESS_DAYS
		fat += (l - fat) / FATIGUE_DAYS
		if d >= int(first):
			out.append([fit, fat, form])
		d += 1
	return out


## Best average power per duration, all time or within the last `days`.
func power_curve(days := 0) -> Dictionary:
	var since := Time.get_unix_time_from_system() - days * 86400.0 if days > 0 else -1.0
	var out := {}
	for r: Dictionary in rides:
		if float(r.date) < since:
			continue
		var b: Dictionary = r.get("best", {})
		for k: String in b:
			out[k] = maxi(int(out.get(k, 0)), int(b[k]))
	return out
