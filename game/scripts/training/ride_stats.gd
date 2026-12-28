# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideStats
extends RefCounted
## 1 Hz ride samples and training numbers: average/max, weighted power (30 s
## rolling average, 4th-power mean), intensity (weighted power / FTP), training
## load (hours x intensity^2 x 100), work, best powers and time in seven power
## zones and five heart-rate zones.

## Upper bounds of zones 1..6 as FTP fractions; zone 7 is everything above.
const ZONES := [0.55, 0.75, 0.90, 1.05, 1.20, 1.50]
const ZONE_COLORS := [
	Color(0.62, 0.64, 0.68), Color(0.33, 0.62, 1.0), Color(0.36, 0.80, 0.47),
	Color(1.0, 0.82, 0.30), Color(1.0, 0.56, 0.24), Color(0.95, 0.32, 0.30), Color(0.72, 0.42, 0.95),
]

var power: PackedFloat32Array = []
var _total := 0.0        # sum of `power`, for the running average
var _work_joules := 0.0
var hr: PackedInt32Array = []
var cadence: PackedFloat32Array = []
var asked: PackedFloat32Array = []     # target of the workout in watts, 0 = none
var _acc := 0.0
var _p := 0.0
var _hr := 0.0
var _hr_t := 0.0         # how long of the running second had a heart rate
var _cad := 0.0
var _n := 0


static func zone_of(watts: float, ftp: int) -> int:
	var f := watts / maxf(float(ftp), 1.0)
	for i in ZONES.size():
		if f < ZONES[i]:
			return i
	return ZONES.size()


static func zone_color(watts: float, ftp: int) -> Color:
	return ZONE_COLORS[zone_of(watts, ftp)]


## Accumulate every frame; stores one averaged sample per second of riding.
## `target`: what a workout asks for at the moment.
func add(dt: float, watts: float, heart: int, rpm: float, target := 0) -> void:
	_work_joules += maxf(watts, 0.0) * maxf(dt, 0.0)
	_acc += dt
	_p += watts * dt
	if heart > 0:     # a strap that drops out must not drag the sample down
		_hr += heart * dt
		_hr_t += dt
	_cad += rpm * dt
	if _acc >= 0.9995:   # float sums of frame times land just under 1.0
		power.append(_p / _acc)
		_total += _p / _acc
		hr.append(roundi(_hr / _hr_t) if _hr_t > 0.0 else 0)
		cadence.append(_cad / _acc)
		asked.append(target)
		_acc = 0.0
		_p = 0.0
		_hr = 0.0
		_hr_t = 0.0
		_cad = 0.0


## Average power of the ride so far, as on the results screen.
func average() -> int:
	return roundi(_total / power.size()) if not power.is_empty() else 0


func seconds() -> int:
	return power.size()


## Exact work accumulated during the ride, before display rounding.
func work_joules() -> float:
	return _work_joules


## Work rounded to the nearest whole kilojoule for ride totals.
func work_kj() -> int:
	return roundi(_work_joules / 1000.0)


## `hr_limits`: the heart-rate zones (HrZones); without them `hr_zones` stays at 0.
func summary(ftp: int, hr_limits := PackedInt32Array()) -> Dictionary:
	var n := power.size()
	var out := {seconds = n, avg = 0, max = 0, np = 0, if_ = 0.0, tss = 0, kj = 0, avg_hr = 0, max_hr = 0, avg_cad = 0,
		best = {}, zones = PackedFloat32Array([0, 0, 0, 0, 0, 0, 0]),
		hr_zones = PackedFloat32Array([0, 0, 0, 0, 0])}
	out.kj = work_kj()
	if n == 0:
		return out
	var sum := 0.0
	var mx := 0.0
	var hr_sum := 0
	var hr_n := 0
	var hr_max := 0
	var cad_sum := 0.0
	var cad_n := 0
	var zones := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0])
	var hr_zones := PackedFloat32Array([0, 0, 0, 0, 0])
	for i in n:
		sum += power[i]
		mx = maxf(mx, power[i])
		if hr[i] > 0:
			hr_sum += hr[i]
			hr_n += 1
			hr_max = maxi(hr_max, hr[i])
			var hz := HrZones.zone_of(hr[i], hr_limits)
			if hz >= 0:
				hr_zones[hz] += 1.0
		if cadence[i] > 0.0:
			cad_sum += cadence[i]
			cad_n += 1
		zones[zone_of(power[i], ftp)] += 1.0
	# Normalised power.
	var np := 0.0
	if n >= 30:
		var roll := 0.0
		var acc4 := 0.0
		for i in n:
			roll += power[i]
			if i >= 30:
				roll -= power[i - 30]
			if i >= 29:
				acc4 += pow(roll / 30.0, 4.0)
		np = pow(acc4 / float(n - 29), 0.25)
	else:
		np = sum / n
	var if_ := np / maxf(float(ftp), 1.0)
	out.avg = roundi(sum / n)
	out.max = roundi(mx)
	out.np = roundi(np)
	out.if_ = if_
	out.tss = roundi(float(n) * np * if_ / (maxf(float(ftp), 1.0) * 3600.0) * 100.0)
	out.avg_hr = roundi(float(hr_sum) / hr_n) if hr_n > 0 else 0
	out.max_hr = hr_max
	out.avg_cad = roundi(cad_sum / cad_n) if cad_n > 0 else 0
	out.zones = zones
	out.hr_zones = hr_zones
	for w: int in [5, 60, 300, 1200]:
		if n >= w:
			out.best[w] = roundi(best_avg(w))
	return out


func best_avg(window: int) -> float:
	var s := 0.0
	var best := 0.0
	for i in power.size():
		s += power[i]
		if i >= window:
			s -= power[i - window]
		if i >= window - 1:
			best = maxf(best, s / window)
	return best


## Takes over the samples of an interrupted ride ([[watts, bpm, rpm, target]], see RideJournal).
func restore(samples: Array, joules: float) -> void:
	for s: Array in samples:
		power.append(s[0])
		_total += s[0]
		hr.append(int(s[1]))
		cadence.append(s[2])
		asked.append(s[3])
	_work_joules = joules
