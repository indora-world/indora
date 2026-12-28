# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Synth
extends RefCounted
## Procedural sounds, generated once at start-up as seamless loops or one-shots:
## wind, tyre roll, chain, freewheel ticking, gear shifts, UI blips and cues.
## The ride rig only changes volume, pitch and the wind filter at run time.

const RATE_LO := 22050     # noise beds (little high-frequency content)
const RATE_HI := 44100     # clicks and tones

static var _cache := {}


static func get_stream(name: String) -> AudioStreamWAV:
	if not _cache.has(name):
		_cache[name] = make(name)
	return _cache[name]


static func make(name: String) -> AudioStreamWAV:
	match name:
		"wind": return _wind()
		"rain": return _rain()
		"tyre": return _tyre()
		"tyre_dirt": return _tyre_dirt()
		"chain": return _chain()
		"freewheel": return _freewheel()
		"shift": return _shift()
		# UI: soft, low, rounded "wooden" taps rather than beeps.
		"click": return _tap(560.0, 0.05, 0.16)
		"hover": return _tap(760.0, 0.03, 0.05)
		"confirm": return _arpeggio([523.0, 784.0], 0.075, 0.17, 0.012, 0.0)
		"back": return _tap(392.0, 0.09, 0.12)
		"tick": return _tone([880.0, 1760.0], 0.12, 0.004, 0.1, 0.45)
		"go": return _tone([1320.0, 2640.0], 0.42, 0.004, 0.38, 0.5)
		"done": return _arpeggio([660.0, 830.0, 990.0, 1320.0], 0.12, 0.42)
		"lap": return _arpeggio([990.0, 1320.0, 1650.0], 0.09, 0.38)
		"record": return _arpeggio([784.0, 988.0, 1175.0, 1568.0, 1976.0], 0.1, 0.42)
		"chime": return _chime(1046.5, 2.8, 0.5)
		# Fire and ice.
		"geyser": return _geyser()
		"lava": return _lava()
		"surf": return _surf()
		"steam": return _steam()
		# On the water.
		"rapids": return _rapids()
		"paddle": return _paddle()
		# Motorized traffic.
		"horn_suv": return _horn_suv()
		# Trail dog walkers.
		"dog_yap": return _dog_yap()
		"dog_woof": return _dog_woof()
		# véloretro CRT toggle cues.
		"retro_on": return _retro_on()
		"retro_off": return _retro_off()
	push_error("Synth: unknown sound " + name)
	return AudioStreamWAV.new()


## White water: hiss and rumble with a slow, uneven swell; loops.
static func _rapids() -> AudioStreamWAV:
	var rate := 22050
	var frames := rate * 6
	var xf := rate / 2
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var buf := _pink(frames + xf, rng)
	var low := 0.0
	for i in buf.size():
		var w := rng.randf_range(-1.0, 1.0)
		low = lerpf(low, w, 0.035)
		var t := float(i) / rate
		var swell := 0.75 + 0.15 * sin(t * 2.3) + 0.1 * sin(t * 5.9 + 1.0)
		buf[i] = (buf[i] * 0.5 + w * 0.22 + low * 2.2) * swell
	return _wav(_norm(_seamless(buf, frames, xf), 0.5), rate, false, true)


## A blade going in: a short, soft splash.
static func _paddle() -> AudioStreamWAV:
	var rate := 22050
	var frames := int(rate * 0.55)
	var rng := RandomNumberGenerator.new()
	rng.seed = 8
	var buf := PackedFloat32Array()
	buf.resize(frames)
	var low := 0.0
	for i in frames:
		var t := float(i) / rate
		var k := lerpf(0.55, 0.06, t / 0.55)
		low = lerpf(low, rng.randf_range(-1.0, 1.0), k)
		var drops := 1.0 if rng.randf() > 0.985 and t > 0.12 else 0.0
		buf[i] = (low * (1.0 + drops * 3.0)) * smoothstep(0.0, 0.035, t) * exp(-t * 6.5)
	return _wav(_norm(buf, 0.45), rate, false, false)


# --- Building blocks ---------------------------------------------------------

static func _wav(samples: PackedFloat32Array, rate: int, stereo: bool, loop: bool) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in samples.size():
		bytes.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = rate
	w.stereo = stereo
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		# The last frame the mixer reads, not the count: one more is past the buffer,
		# which crashes Android.
		w.loop_end = samples.size() / (2 if stereo else 1) - 1
	return w


## Crossfades the extra tail (xf frames) into the head, then drops it: a click-free loop.
static func _seamless(buf: PackedFloat32Array, frames: int, xf: int) -> PackedFloat32Array:
	var out := buf.slice(0, frames)
	for i in xf:
		var a := float(i) / float(xf)
		out[i] = buf[frames + i] * (1.0 - a) + buf[i] * a
	return out


static func _norm(buf: PackedFloat32Array, peak: float) -> PackedFloat32Array:
	var m := 0.0
	for v in buf:
		m = maxf(m, absf(v))
	if m > 0.0:
		var k := peak / m
		for i in buf.size():
			buf[i] *= k
	return buf


## Pink-ish noise (Paul Kellet's economy filter), one channel.
static func _pink(n: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	var b0 := 0.0
	var b1 := 0.0
	var b2 := 0.0
	for i in n:
		var w := rng.randf_range(-1.0, 1.0)
		b0 = 0.99765 * b0 + w * 0.0990460
		b1 = 0.96300 * b1 + w * 0.2965164
		b2 = 0.57000 * b2 + w * 1.0526913
		out[i] = (b0 + b1 + b2 + w * 0.1848) * 0.11
	return out


# --- Fire and ice ----------------------------------------------------------------

## A geyser erupting: a deep gulp, then the roar of the water column, dying down
## into hissing steam. One-shot, mono, about 9 s.
static func _geyser() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 404
	var n := RATE_LO * 9
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var lp2 := 0.0
	var hp := 0.0
	var brown := 0.0
	for i in n:
		var t := float(i) / RATE_LO
		var w := rng.randf_range(-1.0, 1.0)
		lp += (w - lp) * 0.35
		hp += (lp - hp) * 0.08
		var roar := lp - hp                           # ~300 Hz .. 2.5 kHz
		brown = clampf(brown + w * 0.04, -1.0, 1.0) * 0.996
		lp2 += (brown - lp2) * 0.05                   # deep rumble
		var gulp := sin(TAU * (55.0 - 25.0 * t) * t) * exp(-pow((t - 0.35) / 0.18, 2.0)) * 0.9
		var env := smoothstep(0.45, 0.8, t) * (1.0 - smoothstep(3.5, 8.8, t))
		var hiss := smoothstep(3.0, 4.5, t) * (1.0 - smoothstep(6.0, 9.0, t)) * 0.4
		out[i] = gulp + roar * (env * (0.9 + 0.1 * sin(t * 23.0)) + hiss) + lp2 * env * 1.6
	return _wav(_norm(out, 0.85), RATE_LO, false, false)


## Lava: a deep, slow rumble with the crackle and tinkle of cooling crust. Loop.
static func _lava() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 505
	var frames := RATE_LO * 6
	var xf := RATE_LO / 2
	var n := frames + xf
	var out := PackedFloat32Array()
	out.resize(n)
	var brown := 0.0
	var lp := 0.0
	var crack := 0.0
	var ring := 0.0
	var ph := 0.0
	for i in n:
		var t := float(i) / RATE_LO
		var w := rng.randf_range(-1.0, 1.0)
		brown = clampf(brown + w * 0.03, -1.0, 1.0) * 0.997
		lp += (brown - lp) * 0.03
		if rng.randf() < 6.0 / RATE_LO:   # a crack now and then
			crack = rng.randf_range(0.4, 1.0)
			ph = rng.randf_range(900.0, 2600.0)
		crack *= 0.9975
		ring += 1.0
		var c := crack * (w * 0.6 + sin(TAU * ph * ring / RATE_LO) * 0.4)
		out[i] = lp * (2.2 + 0.5 * sin(t * 1.3)) + c * 0.35
	return _wav(_norm(_seamless(out, frames, xf), 0.8), RATE_LO, false, true)


## Surf on a black beach: two waves rolling in and dragging back. Loop, 14 s.
static func _surf() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 606
	var frames := RATE_LO * 14
	var xf := RATE_LO / 2
	var n := frames + xf
	var p := _pink(n, rng)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var t := float(i) / RATE_LO
		var ph := fposmod(t, 7.0) / 7.0
		# Break: quick rise, long wash; backwash: a thinner hiss.
		var brk := smoothstep(0.0, 0.08, ph) * exp(-ph * 4.5)
		var back := smoothstep(0.35, 0.55, ph) * (1.0 - smoothstep(0.6, 1.0, ph)) * 0.35
		lp += (p[i] - lp) * (0.06 + 0.3 * brk)
		lp2 += (lp - lp2) * 0.02
		out[i] = (lp - lp2 * 0.6) * (0.15 + brk * 1.2) + (p[i] - lp) * back
	return _wav(_norm(_seamless(out, frames, xf), 0.75), RATE_LO, false, true)


## Steam from the vents and hot pools: a soft hiss with slow puffs. Loop.
static func _steam() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 707
	var frames := RATE_LO * 5
	var xf := RATE_LO / 2
	var n := frames + xf
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var hp := 0.0
	for i in n:
		var t := float(i) / RATE_LO
		var w := rng.randf_range(-1.0, 1.0)
		lp += (w - lp) * 0.55
		hp += (lp - hp) * 0.25
		out[i] = (lp - hp) * (0.6 + 0.4 * sin(t * TAU / 2.5) * sin(t * TAU / 1.7))
	return _wav(_norm(_seamless(out, frames, xf), 0.6), RATE_LO, false, true)


# --- Ride sounds ---------------------------------------------------------------

## Air rushing past the helmet: low-passed pink noise with slow swells, stereo.
static func _wind() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var frames := RATE_LO * 6
	var xf := RATE_LO / 2
	var chans := []
	for c in 2:
		var p := _pink(frames + xf, rng)
		var lp := 0.0
		var hp := 0.0
		var swell_ph := rng.randf() * TAU
		for i in p.size():
			lp += (p[i] - lp) * 0.18          # ~650 Hz low-pass
			hp += (lp - hp) * 0.04            # minus ~140 Hz: no sub-bass rumble
			var t := float(i) / RATE_LO
			p[i] = (lp - hp) * (0.8 + 0.2 * sin(t * TAU / 3.0 + swell_ph))
		chans.append(_seamless(p, frames, xf))
	var st := PackedFloat32Array()
	st.resize(frames * 2)
	for i in frames:
		st[i * 2] = chans[0][i]
		st[i * 2 + 1] = chans[1][i]
	return _wav(_norm(st, 0.8), RATE_LO, true, true)


## Rain on leaves and ground: a soft, even hiss with fine drops pattering through it; loops.
static func _rain() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 23
	var frames := RATE_LO * 8
	var xf := RATE_LO / 2
	var chans := []
	for c in 2:
		var p := PackedFloat32Array()
		p.resize(frames + xf)
		var lp := 0.0
		var hp := 0.0
		var drop := 0.0
		for i in p.size():
			var w := rng.randf_range(-1.0, 1.0)
			lp += (w - lp) * 0.55             # no harsh top
			hp += (lp - hp) * 0.06            # minus ~200 Hz: no rumble
			if rng.randf() < 0.004:
				drop = rng.randf_range(0.4, 1.0)
			drop *= 0.93                      # each drop dies away in about a millisecond
			p[i] = (lp - hp) * 0.5 + drop * rng.randf_range(-1.0, 1.0) * 0.5
		chans.append(_seamless(p, frames, xf))
	var st := PackedFloat32Array()
	st.resize(frames * 2)
	for i in frames:
		st[i * 2] = chans[0][i]
		st[i * 2 + 1] = chans[1][i]
	return _wav(_norm(st, 0.7), RATE_LO, true, true)


## Tyres on asphalt: a low rumble plus the hiss of the tread, with road grain.
static func _tyre() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 23
	var frames := RATE_LO * 4
	var xf := RATE_LO / 4
	var n := frames + xf
	var out := PackedFloat32Array()
	out.resize(n)
	var brown := 0.0
	var bp_lo := 0.0
	var bp_hi := 0.0
	var grain := 1.0
	var grain_target := 1.0
	for i in n:
		var w := rng.randf_range(-1.0, 1.0)
		brown = (brown + w * 0.05) * 0.97     # rumble, ~150 Hz corner
		bp_lo += (w - bp_lo) * 0.25          # ~ 1 kHz low-pass
		bp_hi += (bp_lo - bp_hi) * 0.05      # minus ~180 Hz: a band of tread hiss
		if i % 220 == 0:                     # road texture changes every 10 ms
			grain_target = rng.randf_range(0.7, 1.3)
		grain += (grain_target - grain) * 0.002
		out[i] = (brown * 0.5 + (bp_lo - bp_hi) * 1.0) * grain
	return _wav(_norm(_seamless(out, frames, xf), 0.8), RATE_LO, false, true)


## Tyres on dirt singletrack: softer earthy rumble + crisp gravel crunch and pebble ticks.
static func _tyre_dirt() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 29
	var frames := RATE_LO * 4
	var xf := RATE_LO / 4
	var n := frames + xf
	var out := PackedFloat32Array()
	out.resize(n)
	var brown := 0.0
	var bp_lo := 0.0
	var bp_hi := 0.0
	var grit := 1.0
	var grit_target := 1.0
	var click := 0.0
	for i in n:
		var w := rng.randf_range(-1.0, 1.0)
		brown = (brown + w * 0.06) * 0.965
		bp_lo += (w - bp_lo) * 0.42
		bp_hi += (bp_lo - bp_hi) * 0.10
		if i % 150 == 0:
			grit_target = rng.randf_range(0.55, 1.45)
		grit += (grit_target - grit) * 0.004
		if rng.randf() < 32.0 / RATE_LO:
			click = rng.randf_range(0.35, 0.95)
		click *= 0.992
		out[i] = (brown * 0.45 + (bp_lo - bp_hi) * 1.15) * grit + w * click * 0.55
	return _wav(_norm(_seamless(out, frames, xf), 0.82), RATE_LO, false, true)


## Chain over the chainring: a soft buzz at the link rate (100 Hz at pitch 1).
static func _chain() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 31
	var frames := RATE_LO        # one second, 100 whole periods: loops exactly
	var out := PackedFloat32Array()
	out.resize(frames)
	var period := RATE_LO / 100
	var lp := 0.0
	for i in frames:
		var ph := float(i % period) / float(period)
		var pulse := exp(-ph * 9.0) * rng.randf_range(0.6, 1.0)
		var w := rng.randf_range(-1.0, 1.0) * pulse
		lp += (w - lp) * 0.35
		out[i] = lp + sin(TAU * 100.0 * i / RATE_LO) * 0.05
	return _wav(_norm(out, 0.7), RATE_LO, false, true)


## Freewheel pawls: 100 metallic ticks per second at pitch 1.
static func _freewheel() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 47
	var frames := RATE_HI
	var out := PackedFloat32Array()
	out.resize(frames)
	var period := RATE_HI / 100
	for k in 100:
		var amp := rng.randf_range(0.65, 1.0)
		var f1 := 3100.0 * rng.randf_range(0.97, 1.03)
		for j in int(RATE_HI * 0.004):
			var t := float(j) / RATE_HI
			var env := exp(-t / 0.0006)
			var v := (sin(TAU * f1 * t) * 0.6 + sin(TAU * 5200.0 * t) * 0.3 + rng.randf_range(-0.3, 0.3)) * env * amp
			var idx := k * period + j
			if idx < frames:
				out[idx] += v
	return _wav(_norm(out, 0.75), RATE_HI, false, true)


## Rear derailleur shift: a double metallic clack and a small thunk.
static func _shift() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 53
	var n := int(RATE_HI * 0.16)
	var out := PackedFloat32Array()
	out.resize(n)
	for c: Array in [[0.0, 1.0, 2300.0], [0.038, 0.6, 1800.0]]:
		var start := int(float(c[0]) * RATE_HI)
		for j in int(RATE_HI * 0.03):
			var t := float(j) / RATE_HI
			var env := exp(-t / 0.004)
			var v := (sin(TAU * float(c[2]) * t) * 0.5 + sin(TAU * float(c[2]) * 1.63 * t) * 0.3 + rng.randf_range(-0.4, 0.4)) * env * float(c[1])
			v += sin(TAU * 140.0 * t) * exp(-t / 0.012) * 0.5 * float(c[1])
			if start + j < n:
				out[start + j] += v
	return _wav(_norm(out, 0.8), RATE_HI, false, false)


# --- UI and cues ----------------------------------------------------------------

## Wind-chime bar: inharmonic partials, the high ones dying away first.
static func _chime(freq: float, length: float, peak: float) -> AudioStreamWAV:
	var n := int(RATE_HI * length)
	var out := PackedFloat32Array()
	out.resize(n)
	var parts := [[1.0, 1.0, 1.1], [2.76, 0.42, 2.2], [5.4, 0.18, 3.8], [8.93, 0.07, 6.0]]
	for i in n:
		var t := float(i) / RATE_HI
		var v := 0.0
		for p: Array in parts:
			v += sin(TAU * freq * float(p[0]) * t) * float(p[1]) * exp(-t * float(p[2]))
		out[i] = v * minf(t / 0.002, 1.0) * clampf((length - t) / 0.25, 0.0, 1.0)
	return _wav(_norm(out, peak), RATE_HI, false, false)


## Soft sine tone(s) with attack and release; partials after the first are quieter.
static func _tone(freqs: Array, length: float, attack: float, release: float, peak: float) -> AudioStreamWAV:
	var n := int(RATE_HI * length)
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := float(i) / RATE_HI
		var env := minf(t / attack, 1.0) * clampf((length - t) / release, 0.0, 1.0)
		env *= exp(-t * 3.0)
		var v := 0.0
		for k in freqs.size():
			v += sin(TAU * float(freqs[k]) * t) * (1.0 if k == 0 else 0.25)
		out[i] = v * env
	return _wav(_norm(out, peak), RATE_HI, false, false)


## A muted tap: a sine with a quick pitch drop and a short, smooth decay.
static func _tap(freq: float, length: float, peak: float) -> AudioStreamWAV:
	var n := int(RATE_HI * length)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := 0.0
	for i in n:
		var t := float(i) / RATE_HI
		var f := freq * (1.0 + 0.25 * exp(-t / 0.006))
		ph += TAU * f / RATE_HI
		var env := minf(t / 0.003, 1.0) * exp(-t / (length * 0.28)) * clampf((length - t) / 0.01, 0.0, 1.0)
		out[i] = (sin(ph) + 0.12 * sin(ph * 2.0)) * env
	return _wav(_norm(out, peak), RATE_HI, false, false)


static func _arpeggio(freqs: Array, step: float, peak: float, attack := 0.004, harmonic := 0.2) -> AudioStreamWAV:
	var note := int(RATE_HI * step)
	var tail := int(RATE_HI * 0.25)
	var n := note * freqs.size() + tail
	var out := PackedFloat32Array()
	out.resize(n)
	for k in freqs.size():
		var f := float(freqs[k])
		var len_k := note + (tail if k == freqs.size() - 1 else note / 2)
		for j in len_k:
			var t := float(j) / RATE_HI
			var env := minf(t / attack, 1.0) * exp(-t * (9.0 if k < freqs.size() - 1 else 4.0))
			var idx := k * note + j
			if idx < n:
				out[idx] += (sin(TAU * f * t) + harmonic * sin(TAU * f * 2.0 * t)) * env
	return _wav(_norm(out, peak), RATE_HI, false, false)


## Dual-tone European SUV car horn (400 Hz + 500 Hz major third, crisp brassy blast).
static func _horn_suv() -> AudioStreamWAV:
	var length := 0.34
	var n := int(RATE_HI * length)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var hp := 0.0
	for i in n:
		var t := float(i) / RATE_HI
		var env := minf(t / 0.014, 1.0) * clampf((length - t) / 0.028, 0.0, 1.0)
		var v := 0.0
		for f_base: float in [400.0, 500.0]:
			var p := TAU * f_base * t
			# Brassy diaphragm horn harmonics.
			v += 0.55 * sin(p) + 0.38 * sin(2.0 * p + 0.2) + 0.28 * sin(3.0 * p + 0.5) \
				+ 0.18 * sin(4.0 * p + 0.9) + 0.10 * sin(5.0 * p + 1.2)
		v = tanh(v * 0.85) * env
		lp += (v - lp) * 0.36
		hp += (lp - hp) * 0.04
		out[i] = lp - hp
	return _wav(_norm(out, 0.92), RATE_HI, false, false)


## Lively double small-dog yap ("yap-yap!") for energetic trail dogs.
static func _dog_yap() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 901
	var length := 0.44
	var n := int(RATE_HI * length)
	var out := PackedFloat32Array()
	out.resize(n)
	var bp1 := 0.0
	var lp1 := 0.0
	var bp2 := 0.0
	var lp2 := 0.0
	var ph := 0.0
	# Two brisk yaps at t = 0.01..0.14 and t = 0.22..0.38.
	var bursts := [[0.01, 0.13, 620.0, 920.0], [0.22, 0.15, 670.0, 980.0]]
	for i in n:
		var t := float(i) / RATE_HI
		var sig := 0.0
		for b: Array in bursts:
			var bt: float = t - float(b[0])
			var dur: float = float(b[1])
			if bt < 0.0 or bt > dur:
				continue
			var u := bt / dur
			# Sharp pitch rise then crisp drop ("y-A-p!").
			var env := pow(sin(u * PI), 0.65) * exp(-u * 1.4)
			var f := lerpf(float(b[2]), float(b[3]), sin(minf(u * 1.6, 1.0) * PI * 0.5)) * (1.0 - 0.25 * u)
			ph += TAU * f / RATE_HI
			var glottal := 0.6 * sin(ph) + 0.45 * sin(2.0 * ph + 0.3) + 0.28 * sin(3.0 * ph) + 0.16 * sin(4.0 * ph)
			var rasp := rng.randf_range(-1.0, 1.0) * (0.28 + 0.45 * (1.0 - u))
			sig += tanh((glottal + rasp) * 1.4) * env
		# Nasal vocal-tract bandpass emphasis around ~1.1 kHz & ~2.2 kHz.
		lp1 += (sig - lp1) * 0.26
		bp1 += (lp1 - bp1) * 0.06
		lp2 += (sig - lp2) * 0.45
		bp2 += (lp2 - bp2) * 0.18
		out[i] = (lp1 - bp1) * 0.72 + (lp2 - bp2) * 0.45
	return _wav(_norm(out, 0.88), RATE_HI, false, false)


## Single warm, calm woof for well-behaved larger trail dogs.
static func _dog_woof() -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = 902
	var length := 0.24
	var n := int(RATE_HI * length)
	var out := PackedFloat32Array()
	out.resize(n)
	var lp := 0.0
	var hp := 0.0
	var ph := 0.0
	for i in n:
		var t := float(i) / RATE_HI
		var u := t / length
		var env := minf(u / 0.14, 1.0) * exp(-u * 3.2)
		var f := lerpf(295.0, 185.0, u)
		ph += TAU * f / RATE_HI
		var raw := (0.65 * sin(ph) + 0.38 * sin(2.0 * ph + 0.4) + 0.18 * sin(3.0 * ph)
			+ rng.randf_range(-1.0, 1.0) * 0.25) * env
		lp += (tanh(raw * 1.3) - lp) * 0.16
		hp += (lp - hp) * 0.018
		out[i] = lp - hp
	return _wav(_norm(out, 0.78), RATE_HI, false, false)


## Late-90s CRT degauss thump + bright 4-note square-wave arcade power-up arpeggio.
static func _retro_on() -> AudioStreamWAV:
	var length := 0.42
	var n := int(RATE_HI * length)
	var out := PackedFloat32Array()
	out.resize(n)
	var notes := [523.25, 659.25, 783.99, 1046.5]
	var step := 0.055
	var lp := 0.0
	for i in n:
		var t := float(i) / RATE_HI
		# Brief 60 Hz CRT degauss hum + soft tube static click.
		var degauss := sin(TAU * 60.0 * t + 0.4 * sin(TAU * 120.0 * t)) * exp(-t * 9.5) * 0.42
		var sig := degauss
		for k in notes.size():
			var nt := t - (0.04 + float(k) * step)
			if nt < 0.0:
				continue
			var env := minf(nt / 0.003, 1.0) * exp(-nt * (16.0 if k < notes.size() - 1 else 7.5))
			var ph := TAU * float(notes[k]) * nt
			# Warm band-limited square wave (odd harmonics 1, 3, 5).
			var sq := sin(ph) + 0.33 * sin(3.0 * ph) + 0.18 * sin(5.0 * ph)
			sig += sq * env * 0.32
		lp += (sig - lp) * 0.38
		out[i] = lp
	return _wav(_norm(out, 0.42), RATE_HI, false, false)


## Crisp descending CRT power-down sweep.
static func _retro_off() -> AudioStreamWAV:
	var length := 0.20
	var n := int(RATE_HI * length)
	var out := PackedFloat32Array()
	out.resize(n)
	var ph := 0.0
	for i in n:
		var t := float(i) / RATE_HI
		var u := t / length
		var f := lerpf(880.0, 140.0, u * u)
		ph += TAU * f / RATE_HI
		var env := minf(t / 0.004, 1.0) * exp(-u * 4.5)
		out[i] = (sin(ph) + 0.28 * sin(3.0 * ph)) * env
	return _wav(_norm(out, 0.36), RATE_HI, false, false)
