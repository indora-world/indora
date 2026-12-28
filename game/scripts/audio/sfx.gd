# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends Node
## UI sounds and training cues, usable from any screen. Autoload "Sfx".
##   Sfx.play("click")   Sfx.cue("tick")   Sfx.wire(button)

const UI_SOUNDS := ["click", "hover", "confirm", "back"]
const POOL := 6

var _players: Array[AudioStreamPlayer] = []
var _next := 0
var _last_hover := 0


func _ready() -> void:
	for i in POOL:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)


func play(sound: String, volume_db := 0.0, pitch := 1.0) -> void:
	_start(sound, "UI" if sound in UI_SOUNDS else "Cues", volume_db, pitch)


## Training and ride cues (countdown ticks, go, lap, record, done) on the Cues bus.
func cue(sound: String, volume_db := 0.0) -> void:
	_start(sound, "Cues", volume_db, 1.0)


func _start(sound: String, bus: String, volume_db: float, pitch: float) -> void:
	var p := _players[_next]
	_next = (_next + 1) % POOL
	p.stream = Synth.get_stream(sound)
	p.bus = bus
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()


## Hover and press sounds for a button (and anything else with those signals).
func wire(c: Control) -> void:
	if c is BaseButton:
		(c as BaseButton).pressed.connect(func() -> void: play("click"))
	c.mouse_entered.connect(_hover)
	c.focus_entered.connect(_hover)


func _hover() -> void:
	var now := Time.get_ticks_msec()
	if now - _last_hover > 60:
		_last_hover = now
		play("hover", -4.0)
