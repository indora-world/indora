# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name Emitters
extends RefCounted
## Sparks, confetti and spray that wait for their moment (CPUParticles3D).

const STRIDE := 20      # floats for each particle: transform 12, colour 4, custom data 4


## Sets how many particles an emitter has. Use this in place of `p.amount = n`: that
## leaves the graphics memory for them as it was found, and the engine draws all of
## them until the emitter has run once (Godot 4.7, CPUParticles3D::set_amount). After
## a change of map the leftovers in there can cover the picture. Zeros draw nothing.
static func set_amount(p: CPUParticles3D, n: int) -> void:
	p.amount = n
	var none := PackedFloat32Array()
	none.resize(n * STRIDE)
	RenderingServer.multimesh_set_buffer(p.get_base(), none)
