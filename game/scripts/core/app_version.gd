# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name AppVersion
## Which version of the game this is. The release workflow writes it from the tag
## into the project settings (packaging/stamp_version.py); any other build has none.

const SETTING := "application/config/version"


static func number() -> String:
	return str(ProjectSettings.get_setting(SETTING, "")).strip_edges()


## For the About page.
static func label() -> String:
	var n := number()
	if n.is_empty():
		return TranslationServer.translate("ABOUT_DEV_BUILD")
	return TranslationServer.translate("ABOUT_VERSION") % n


## For the log. The release's smoke tests look for the text of a build without a version.
static func log_line() -> String:
	var n := number()
	return "Indora " + ("development build" if n.is_empty() else n)
