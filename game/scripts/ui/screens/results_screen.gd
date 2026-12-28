# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name ResultsScreen
extends MenuScreen
## After saving: experience and level, new records, achievements, the FIT file.

var result := {}      # {earned: {...}, ramp: {best60, ftp}, fit_path, fit_error}
var _home: Button


func build() -> void:
	frost(0.5)
	var box := dialog(940, 0.0)
	var earned: Dictionary = result.get("earned", {})
	var hist: RideHistory = game.history
	var head := Ui.hbox(28)
	head.add_child(HomeScreen.level_ring(hist, 120.0))
	var names := Ui.vbox(4)
	names.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	names.add_child(Ui.title(tr("RES_TITLE"), 40))
	names.add_child(Ui.label("+%d %s" % [int(earned.get("xp", 0)), tr("RES_XP")], 22, Ui.ACCENT))
	if int(earned.get("level_after", 0)) > int(earned.get("level_before", 0)):
		names.add_child(Ui.label(tr("RES_LEVEL_UP") % int(earned.level_after), 22, Ui.GOOD))
		Sfx.cue("record")
	head.add_child(names)
	box.add_child(head)
	box.add_child(Ui.hsep())
	var recs: Array = earned.get("records", [])
	if not recs.is_empty():
		box.add_child(Ui.caption(tr("RES_RECORDS")))
		for r: Array in recs:
			box.add_child(_line("star", record_text(str(r[0]), float(r[1]), float(r[2]))))
	var achs: Array = earned.get("achievements", [])
	if not achs.is_empty():
		box.add_child(Ui.caption(tr("RES_ACHIEVEMENTS")))
		for id: String in achs:
			box.add_child(_line("trophy", "%s – %s" % [tr("ACH_" + id.to_upper()), tr("ACH_" + id.to_upper() + "_D")]))
	if result.has("ramp"):
		box.add_child(_line("bolt", tr("SUM_RAMP") % [int(result.ramp.best60), int(result.ramp.ftp)]))
	elif recs.is_empty() and achs.is_empty():
		box.add_child(Ui.label(tr("RES_NOTHING_NEW"), 18, Ui.MUTED))
	var rev: Dictionary = result.get("coach_review", {})
	if rev.is_empty() and game != null and game.get("coach") != null:
		rev = (game.get("coach") as RideCoach).last_review
	if not rev.is_empty():
		var rev_card := CoachCard.make_review_card(rev)
		box.add_child(rev_card)
		var c: RideCoach = game.get("coach") if game != null else null
		if c != null:
			var on_review := func(updated: Dictionary) -> void:
				if is_instance_valid(rev_card):
					CoachCard.update_review_card(rev_card, updated)
			c.review_ready.connect(on_review)
			rev_card.tree_exiting.connect(func() -> void:
				if is_instance_valid(c) and c.review_ready.is_connected(on_review):
					c.review_ready.disconnect(on_review))
	box.add_child(Ui.hsep())
	var fit_path := str(result.get("fit_path", ""))
	var fit_err := str(result.get("fit_error", ""))
	if fit_err != "":
		box.add_child(Ui.label(tr("END_SAVE_FAILED") % fit_err, 16, Ui.BAD))
	elif fit_path != "":
		var saved := tr(Mobile.text_key("END_SAVED"))
		if Mobile.active and not fit_path.begins_with(OS.get_user_data_dir()):
			saved = tr("END_SAVED_DOCUMENTS")
		box.add_child(Ui.wrapped(saved % fit_path if saved.contains("%s") else saved, 16))
		var shots: PackedStringArray = result.get("screenshots", PackedStringArray())
		if not shots.is_empty():
			box.add_child(Ui.wrapped(tr("END_SCREENSHOTS") % shots.size(), 15, Ui.MUTED))
	var row := Ui.hbox(16)
	_home = Ui.button(tr("RES_HOME"), 300, 20, true, "home")
	_home.pressed.connect(func() -> void: game.go_home())
	row.add_child(_home)
	if fit_path != "" and fit_err == "":
		var f := Ui.button(tr(Mobile.text_key("END_OPEN_FOLDER")), 260, 20, false, "folder")
		if Mobile.active:
			f.pressed.connect(func() -> void:
				Mobile.save_copy(fit_path, func(ok: bool) -> void:
					if is_instance_valid(f):
						f.text = tr("END_COPIED") if ok else tr("END_SAVE_COPY_FAILED")))
		else:
			f.pressed.connect(func() -> void: OS.shell_open(fit_path.get_base_dir()))
		row.add_child(f)
	box.add_child(row)
	if not recs.is_empty() or not achs.is_empty():
		Sfx.cue("done")


func first_focus() -> Control:
	return _home


func can_go_back() -> bool:
	return false


func _line(symbol: String, text: String) -> HBoxContainer:
	var row := Ui.hbox(14)
	row.add_child(Ui.icon(symbol, 24, Ui.ACCENT))
	row.add_child(Ui.wrapped(text, 19, Ui.TEXT))
	return row


static func record_text(key: String, old: float, new: float) -> String:
	if key.begins_with("p"):
		var d := int(key.substr(1))
		return TranslationServer.translate("RES_POWER_RECORD") % [Charts.dur_label(d), roundi(new), roundi(old)]
	if key.begins_with("lap:"):
		return TranslationServer.translate("RES_LAP_RECORD") % [TranslationServer.translate(Route.name_key_of(key.substr(4))), Ui.fmt_duration(new), Ui.fmt_duration(old)]
	if key.begins_with("seg:"):
		var seg_name := key.substr(4)
		var r := RouteCatalog.find(seg_name.get_slice(":", 0))
		if r:
			for s: Dictionary in r.segments:
				if s.id == key.substr(4):
					seg_name = TranslationServer.translate(s.name_key) + " (" + TranslationServer.translate(r.name_key) + ")"
		return TranslationServer.translate("RES_SEG_RECORD") % [seg_name, Ui.fmt_duration(new), Ui.fmt_duration(old)]
	return key
