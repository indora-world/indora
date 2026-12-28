# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name WorldStyle
extends RefCounted
## The maps: each has its own land, roads and routes (WorldGen.map) and its
## own look.
##   valley  - alpine lake valley (stylized realism)
##   fantasy - an enchanted realm: blossom forests, glowing crystals and
##             mushrooms, floating islands, a castle on its crag, a dragon.
##   volcano - fire and ice: a volcanic northern coast with black beaches,
##             lava, geysers and waterfalls under a midnight sun.

const VALLEY := "valley"
const FANTASY := "fantasy"
const VOLCANO := "volcano"
const IDS: Array[String] = [VALLEY, FANTASY, VOLCANO]


static func valid(id: String) -> String:
	return id if id in IDS else VALLEY


static func name_key(id: String) -> String:
	return "WORLD_" + valid(id).to_upper()
