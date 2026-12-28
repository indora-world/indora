# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Writes the engine's own third-party credits as JSON, for tools/third_party_notices.py:
##   godot --headless --path game -s ../tools/engine_licenses.gd -- <output file>
## `Engine` knows every component the engine bundles, with copyright lines and licence.

func _init() -> void:
	var out := ""
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		out = args[0]
	var data := {
		version = Engine.get_version_info().string,
		licence = Engine.get_license_text(),
		components = Engine.get_copyright_info(),
		licences = Engine.get_license_info(),
	}
	var text := JSON.stringify(data, "  ", true)
	if out == "":
		print(text)
	else:
		var f := FileAccess.open(out, FileAccess.WRITE)
		f.store_string(text)
		f.close()
	quit()
