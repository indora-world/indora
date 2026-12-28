# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for the version on the About page and in the log:
##   godot --headless --path game -s res://tests/test_version.gd
## Prints PASS/FAIL lines and exits with code 1 on any failure.

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	check("version: the repository has none, it comes from the release tag", AppVersion.number().is_empty(), AppVersion.number())
	_expect("", "Development build", "Entwicklungsversion", "Indora development build")
	_expect("1.2.3", "Version 1.2.3", "Version 1.2.3", "Indora 1.2.3")
	_expect("1.2.3-rc.1", "Version 1.2.3-rc.1", "Version 1.2.3-rc.1", "Indora 1.2.3-rc.1")
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _expect(version: String, en: String, de: String, line: String) -> void:
	ProjectSettings.set_setting(AppVersion.SETTING, version)
	var what := "with " + version if version != "" else "without a version"
	TranslationServer.set_locale("en")
	check("version: English, " + what, AppVersion.label() == en, AppVersion.label())
	TranslationServer.set_locale("de")
	check("version: German, " + what, AppVersion.label() == de, AppVersion.label())
	check("version: log, " + what, AppVersion.log_line() == line, AppVersion.log_line())
