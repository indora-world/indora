# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name SummaryScreen
extends MenuScreen
## End of a ride: the numbers, then save (history + FIT file), keep riding or
## discard. After saving it shows what the ride earned.

var details: RideSummaryView
var coach_review: Dictionary = {}
var can_save := true
var _box: VBoxContainer
var _review_card: PanelContainer
var _buttons: HBoxContainer
var _discard: Button
var _armed := false


func build() -> void:
	frost(0.5)
	_box = dialog(1240, 0.0)
	_box.add_child(Ui.caption(tr("END_TITLE")))
	_box.add_child(Ui.title(tr(game.route.name_key), 38))
	if details:
		_box.add_child(details)
	else:
		_box.add_child(Ui.wrapped(tr("END_NOTHING"), 20))
	if not coach_review.is_empty():
		_review_card = CoachCard.make_review_card(coach_review)
		_box.add_child(_review_card)
		var c: RideCoach = game.get("coach")
		if c != null:
			var on_review := func(rev: Dictionary) -> void:
				coach_review = rev
				if is_instance_valid(_review_card):
					CoachCard.update_review_card(_review_card, rev)
			c.review_ready.connect(on_review)
			_review_card.tree_exiting.connect(func() -> void:
				if is_instance_valid(c) and c.review_ready.is_connected(on_review):
					c.review_ready.disconnect(on_review))
	if game.is_simulator_ride():
		can_save = false
		_box.add_child(Ui.wrapped(tr("END_SIM_NOTE"), 18, Ui.ACCENT))
	_buttons = Ui.hbox(16)
	footer(_box).add_child(_buttons)
	var save := Ui.button(tr("END_SAVE"), 300, 20, true, "check")
	save.disabled = not can_save
	save.pressed.connect(_save)
	_buttons.add_child(save)
	var cont := Ui.button(tr("END_CONTINUE"), 260, 20, false, "play")
	cont.pressed.connect(func() -> void: menu.back())
	_buttons.add_child(cont)
	_buttons.add_child(Ui.spring())
	_discard = Ui.button(tr("END_DISCARD"), 280, 20)
	_discard.pressed.connect(func() -> void:
		if _armed or not can_save:
			game.finish_ride(false)
		else:
			_armed = true
			_discard.text = tr("END_DISCARD_SURE"))
	_buttons.add_child(_discard)


func first_focus() -> Control:
	return _buttons.get_child(0) if can_save else _buttons.get_child(1)


func _save() -> void:
	var res: Dictionary = game.finish_ride(true)
	var c: RideCoach = game.get("coach")
	if c != null and c.is_active() and not res.has("coach_review"):
		res["coach_review"] = c.finish_review(game.coach_summary_context(res), true)
	elif not coach_review.is_empty() and not res.has("coach_review"):
		res["coach_review"] = coach_review
	var r := ResultsScreen.new()
	r.result = res
	menu.reset(r)
