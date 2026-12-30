# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RideCoach
extends Node
## In-ride coach and dramatic commentator orchestrator.
##
## Watches ride moments (start, climb, interval, record, overtaking, drinking,
## secret, easing off, steady) and emits concise spoken lines without ever
## repeating a written line in the same ride. Uses optional CoachAi when
## enabled and within the per-ride request budget, falling back silently to
## written lines on any error or timeout so riding never hitches.

signal line_spoken(payload: Dictionary)
signal review_ready(review: Dictionary)

const MIN_GAP_SEC := 45.0
const PRIORITY_GAP_SEC := 16.0
const STEADY_INTERVAL_SEC := 210.0
const START_DELAY_SEC := 6.0
const CLIMB_GRADE_PCT := 5.5
const CLIMB_HOLD_SEC := 5.0
const EASE_HIGH_RATIO := 0.72
const EASE_HIGH_HOLD_SEC := 15.0
const EASE_LOW_RATIO := 0.35
const EASE_LOW_HOLD_SEC := 6.0

const MOMENT_COOLDOWNS := {
	"start": 99999.0,
	"climb": 180.0,
	"interval": 55.0,
	"record": 20.0,
	"overtaking": 120.0,
	"drinking": 180.0,
	"secret": 15.0,
	"easing_off": 240.0,
	"steady": 180.0,
}
const PRIORITY_MOMENTS := ["start", "record", "secret"]

var character := CoachLines.OFF
var ai: CoachAi
var ai_enabled := false
var ai_max_requests := 12
var privacy_prefs := {
	share_name = false,
	share_weight = false,
	share_hr = false,
	share_history = false,
}
var lang_override := ""
var last_review: Dictionary = {}

var _rng := RandomNumberGenerator.new()
var _used_ids: Dictionary = {}
var _moment_last: Dictionary = {}
var _ride_clock := 0.0
var _moving_clock := 0.0
var _last_spoke := -999.0
var _started := false
var _climb_hold := 0.0
var _high_effort_hold := 0.0
var _was_hard := false
var _low_effort_hold := 0.0
var _ai_requests_used := 0
var _in_flight := false
var _generation := 0


func _init() -> void:
	_rng.randomize()


func sync_from_settings(override_char := "") -> void:
	character = CoachLines.valid(override_char if override_char != "" else Settings.coach_character)
	ai_enabled = Settings.coach_ai_enabled
	ai_max_requests = clampi(Settings.coach_ai_max_requests, 1, 100)
	privacy_prefs = {
		share_name = Settings.coach_share_name,
		share_weight = Settings.coach_share_weight,
		share_hr = Settings.coach_share_hr,
		share_history = Settings.coach_share_history,
	}
	if ai != null:
		ai.base_url = Settings.coach_ai_url
		ai.model = Settings.coach_ai_model
		ai.no_token_cap = Settings.coach_ai_no_token_cap
		ai.match_builtin_style = Settings.coach_ai_match_style
		ai.custom_prompt = Settings.coach_ai_custom_prompt
		ai.custom_headers = Settings.coach_ai_headers


func is_active() -> bool:
	return CoachLines.is_active(character)


func ai_requests_used() -> int:
	return _ai_requests_used


func reset_ride() -> void:
	_generation += 1
	_used_ids.clear()
	_moment_last.clear()
	_ride_clock = 0.0
	_moving_clock = 0.0
	_last_spoke = -999.0
	_started = false
	_climb_hold = 0.0
	_high_effort_hold = 0.0
	_was_hard = false
	_low_effort_hold = 0.0
	_ai_requests_used = 0
	_in_flight = false
	last_review = {}


## Advances timers and detects automatic moments (start, climb, easing off,
## and periodic steady commentary) while staying quiet in between.
## When `ctx_builder` is provided, the full context is built lazily only when a
## moment is off cooldown and about to speak.
func step(dt: float, ctx: Dictionary, ctx_builder: Callable = Callable()) -> void:
	if not is_active():
		return
	_ride_clock += dt
	var power := float(ctx.get("power_w", 0.0))
	var speed := float(ctx.get("speed_mps", 0.0))
	var ftp := maxf(float(ctx.get("ftp_w", 200.0)), 60.0)
	var grade := float(ctx.get("grade_pct", 0.0))
	var moving := speed > 0.5 or power > 15.0

	if moving:
		_moving_clock += dt
	if not _started and _moving_clock >= START_DELAY_SEC:
		_started = true
		_trigger_from_step("start", ctx, ctx_builder)
		return

	# Sustained climb detection.
	if moving and grade >= CLIMB_GRADE_PCT:
		_climb_hold += dt
		if _climb_hold >= CLIMB_HOLD_SEC:
			_climb_hold = 0.0
			_trigger_from_step("climb", ctx, ctx_builder)
			return
	else:
		_climb_hold = maxf(0.0, _climb_hold - dt * 2.0)

	# Easing off after a hard effort (sympathetic / light-hearted, never pushing).
	if power >= ftp * EASE_HIGH_RATIO:
		_high_effort_hold += dt
		_low_effort_hold = 0.0
		if _high_effort_hold >= EASE_HIGH_HOLD_SEC:
			_was_hard = true
	elif _was_hard and power <= ftp * EASE_LOW_RATIO:
		_low_effort_hold += dt
		if _low_effort_hold >= EASE_LOW_HOLD_SEC:
			_was_hard = false
			_high_effort_hold = 0.0
			_low_effort_hold = 0.0
			_trigger_from_step("easing_off", ctx, ctx_builder)
			return
	else:
		_high_effort_hold = maxf(0.0, _high_effort_hold - dt * 0.5)
		_low_effort_hold = 0.0

	# Quiet in between: periodic check-in every ~3.5 minutes when moving.
	if _started and moving and _ride_clock - _last_spoke >= STEADY_INTERVAL_SEC:
		_trigger_from_step("steady", ctx, ctx_builder)


func _trigger_from_step(moment: String, step_ctx: Dictionary, ctx_builder: Callable) -> void:
	if not can_trigger(moment):
		return
	var full: Dictionary = ctx_builder.call() if ctx_builder.is_valid() else step_ctx
	trigger(moment, full)


## Returns true when `moment` is off cooldown and allowed to speak right now.
func can_trigger(moment: String) -> bool:
	var gap := PRIORITY_GAP_SEC if moment in PRIORITY_MOMENTS else MIN_GAP_SEC
	if _ride_clock - _last_spoke < gap:
		return false
	var mc := float(MOMENT_COOLDOWNS.get(moment, MIN_GAP_SEC))
	var prev := float(_moment_last.get(moment, -99999.0))
	return _ride_clock - prev >= mc


## Triggers a coach/commentator line for `moment` if active and off cooldown.
## Returns true when a line was emitted or an AI request was started.
func trigger(moment: String, ctx: Dictionary, force := false) -> bool:
	if not is_active():
		return false
	if not force and not can_trigger(moment):
		return false
	var lang := CoachLines.lang_code(lang_override)
	var full_ctx := ctx.duplicate()
	if not full_ctx.has("day"):
		full_ctx["day"] = CoachLines.weekday_name(lang)
	_last_spoke = _ride_clock
	_moment_last[moment] = _ride_clock

	# Reserve at least 1 request for the post-ride review when budget > 1.
	var live_limit := maxi(0, ai_max_requests - 1) if ai_max_requests > 1 else ai_max_requests
	if ai_enabled and ai != null and ai.is_configured() and not _in_flight and _ai_requests_used < live_limit:
		_in_flight = true
		_ai_requests_used += 1
		var gen := _generation
		var ch := character
		_request_ai_line(gen, ch, moment, full_ctx, lang)
		return true

	return _speak_written(character, moment, full_ctx, lang)


## Produces an immediate offline post-ride review and next-ride suggestion,
## and asynchronously requests an AI review when `request_ai` is true, AI is
## enabled, and budget remains.
func finish_review(summary_ctx: Dictionary, request_ai := true) -> Dictionary:
	if not is_active():
		last_review = {}
		return {}
	var lang := CoachLines.lang_code(lang_override)
	var full_ctx := summary_ctx.duplicate()
	if not full_ctx.has("day"):
		full_ctx["day"] = CoachLines.weekday_name(lang)
	var offline := CoachLines.build_offline_review(character, full_ctx, lang)
	last_review = offline
	if request_ai and ai_enabled and ai != null and ai.is_configured() and _ai_requests_used < ai_max_requests:
		_ai_requests_used += 1
		var gen := _generation
		var ch := character
		_request_ai_review(gen, ch, full_ctx, lang)
	return offline


func _speak_written(ch: String, moment: String, ctx: Dictionary, lang: String) -> bool:
	var picked := CoachLines.pick_line(ch, moment, lang, _used_ids, ctx, _rng)
	if picked.is_empty():
		return false
	_used_ids[str(picked.id)] = true
	line_spoken.emit({
		character = ch,
		moment = moment,
		text = str(picked.text),
		from_ai = false,
	})
	return true


func _request_ai_line(gen: int, ch: String, moment: String, ctx: Dictionary, lang: String) -> void:
	var facts := CoachAi.build_ride_facts(moment, ctx, privacy_prefs)
	var r := await ai.request_line(ch, moment, facts, lang)
	_in_flight = false
	if gen != _generation or not is_active():
		return
	if bool(r.get("ok", false)) and str(r.get("text", "")) != "":
		line_spoken.emit({
			character = ch,
			moment = moment,
			text = str(r.text),
			from_ai = true,
		})
	else:
		# Silent fallback: riding never waits or shows an error mid-ride.
		_speak_written(ch, moment, ctx, lang)


func _request_ai_review(gen: int, ch: String, ctx: Dictionary, lang: String) -> void:
	var facts := CoachAi.build_ride_facts("finish", ctx, privacy_prefs)
	var r := await ai.request_review(ch, facts, lang)
	if gen != _generation or not is_active():
		return
	if bool(r.get("ok", false)) and str(r.get("review", "")) != "":
		var out := {
			character = ch,
			review = str(r.review),
			suggestion = str(r.get("suggestion", "")),
			from_ai = true,
		}
		last_review = out
		review_ready.emit(out)
