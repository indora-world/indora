# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RidePhysics
extends RefCounted
## Longitudinal cycling model: speed from rider power, grade, rolling and air resistance.
##   P·η = v·( m·g·(Crr·cosθ + sinθ) + ½·ρ·CdA·v² ) + m_eff·a·v

const G := 9.81
const RHO := 1.225
const DRIVETRAIN_EFF := 0.976
const MAX_DRIVE_FORCE := 900.0     # N, traction limit at very low speed
# Above this speed a rider sits up and the air takes hold much harder, so even
# the steepest descent ends near 80 km/h; pedalling still gains a little.
const SIT_UP_SPEED := 18.0         # m/s (65 km/h): flat riding never gets here
const SIT_UP_DRAG := 4.0           # N per (m/s)² above it

const BIKE_ROAD := "road"
const BIKE_HARDTAIL := "hardtail"
const BIKES: Array[String] = [BIKE_ROAD, BIKE_HARDTAIL]

const BOAT_SCULL := "scull"      # a racing single scull: what a rowing machine is
const BOAT_KAYAK := "kayak"
const BOAT_CANOE := "canoe"
const BOATS: Array[String] = [BOAT_SCULL, BOAT_KAYAK, BOAT_CANOE]
## Hull mass (kg) and drag k in F = k v² (a rowing machine reckons with 2.8):
## the long narrow kayak with two blades glides, the wide canoe pushes more water.
const BOAT_SPECS := {
	BOAT_SCULL: {mass = 14.0, drag = 2.4},
	BOAT_KAYAK: {mass = 16.0, drag = 3.0},
	BOAT_CANOE: {mass = 32.0, drag = 4.6},
}
const PADDLE_EFF := 0.95
const TURBULENCE_DRAG := 1.0     # white water doubles the drag
const HULL_ADDED := 12.0     # kg of water a hull drags along

const SURFACE_ROAD := "road"
const SURFACE_TRAIL := "trail"

## Bike parameters: mass (kg), aero CdA (m^2), rolling resistance on paved roads vs dirt trails.
const BIKE_SPECS := {
	BIKE_ROAD: {mass = 9.0, cda = 0.32, crr_road = 0.004, crr_trail = 0.024},
	BIKE_HARDTAIL: {mass = 12.0, cda = 0.42, crr_road = 0.0085, crr_trail = 0.011},
}

var bike_type := BIKE_ROAD
var surface := SURFACE_ROAD
var rider_mass := 75.0
var bike_mass := 9.0
var crr := 0.004
var cda := 0.32
var draft_factor := 1.0            # 1 = no draft, 0.7 = 30 % less drag
var speed := 0.0                   # m/s, on water: through the water
var boat := ""                     # "" = on a bike, else one of BOATS
var turbulence := 0.0              # 0 calm .. 1 white water: the hull is held back


static func valid_bike(kind: String) -> String:
	return kind if BIKE_SPECS.has(kind) else BIKE_ROAD


static func valid_boat(kind: String) -> String:
	return kind if BOAT_SPECS.has(kind) else BOAT_SCULL


## Gets into a boat; set_bike() gets back on the road.
func set_boat(kind: String) -> void:
	boat = valid_boat(kind)
	bike_mass = float(BOAT_SPECS[boat].mass)
	crr = float(BIKE_SPECS[BIKE_ROAD].crr_road)      # what a bike trainer is told: a flat road
	cda = float(BIKE_SPECS[BIKE_ROAD].cda)
	surface = SURFACE_ROAD


func set_bike(kind: String, surf := surface) -> void:
	boat = ""
	bike_type = valid_bike(kind)
	surface = SURFACE_TRAIL if surf == SURFACE_TRAIL else SURFACE_ROAD
	var sp: Dictionary = BIKE_SPECS[bike_type]
	bike_mass = float(sp.mass)
	cda = float(sp.cda)
	crr = float(sp.crr_trail if surface == SURFACE_TRAIL else sp.crr_road)


func set_surface(surf: String) -> void:
	var next := SURFACE_TRAIL if surf == SURFACE_TRAIL else SURFACE_ROAD
	if boat != "" or next == surface:
		return
	set_bike(bike_type, next)


func total_mass() -> float:
	return rider_mass + bike_mass


## Wind resistance coefficient (kg/m) for the trainer's simulation mode.
func wind_resistance_coefficient() -> float:
	return 0.5 * RHO * cda


func step(power: float, grade_percent: float, dt: float) -> float:
	if boat != "":
		return _step_boat(power, dt)
	var m := total_mass()
	var theta := atan(grade_percent / 100.0)
	var f_grav := m * G * sin(theta)
	var f_roll := m * G * crr * cos(theta) if speed > 0.05 else 0.0
	var f_aero := air_drag(speed)
	var f_drive := minf(power * DRIVETRAIN_EFF / maxf(speed, 0.6), MAX_DRIVE_FORCE) if power > 0.0 else 0.0
	var m_eff := m + 1.4                # wheel rotational inertia
	var accel := (f_drive - f_grav - f_roll - f_aero) / m_eff
	speed = maxf(0.0, speed + accel * dt)
	return speed


## A hull in the water: the paddle drives, drag grows with the square of the speed.
func _step_boat(power: float, dt: float) -> float:
	var drive := minf(power * PADDLE_EFF / maxf(speed, 0.8), 350.0) if power > 0.0 else 0.0
	var drag := float(BOAT_SPECS[boat].drag) * (1.0 + TURBULENCE_DRAG * turbulence) * speed * speed
	speed = maxf(0.0, speed + (drive - drag) / (total_mass() + HULL_ADDED) * dt)
	return speed


## Force of the air at a speed, N.
func air_drag(v: float) -> float:
	var over := maxf(v - SIT_UP_SPEED, 0.0)
	return 0.5 * RHO * cda * draft_factor * v * v + SIT_UP_DRAG * over * over


## Brakes (at up to `decel` m/s²) down to a speed limit, e.g. for a bend ahead.
func limit_speed(v_max: float, dt: float, decel := 4.0) -> void:
	if speed > v_max:
		speed = maxf(v_max, speed - decel * dt)


## Steady-state power needed to hold a speed (used by bots and tests).
func power_for_speed(v: float, grade_percent: float) -> float:
	var m := total_mass()
	var theta := atan(grade_percent / 100.0)
	var f := m * G * (crr * cos(theta) + sin(theta)) + air_drag(v)
	return maxf(0.0, f * v / DRIVETRAIN_EFF)


## The speed a power settles at on a gradient, m/s: the opposite of power_for_speed().
func steady_speed(power: float, grade_percent: float) -> float:
	var slow := 0.0
	var fast := 30.0
	for i in 16:
		var v := (slow + fast) * 0.5
		if power_for_speed(v, grade_percent) > power:
			fast = v
		else:
			slow = v
	return slow
