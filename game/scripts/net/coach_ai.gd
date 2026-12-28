# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name CoachAi
extends Node
## Optional OpenAI-compatible AI coach client (works with local servers such as
## Ollama / llama.cpp / LM Studio as well as cloud endpoints with the rider's
## own API key).
##
## The API key is stored locally in user://coach.cfg (skipped when transient is
## true) and never written to settings.cfg, logs, error messages or telemetry.

signal status_changed

const PATH := "user://coach.cfg"
const LIVE_TIMEOUT := 6.0
const REVIEW_TIMEOUT := 10.0
const TEST_TIMEOUT := 8.0
const MAX_LINE_CHARS := 180
const MAX_REVIEW_CHARS := 340
const MAX_SUGGESTION_CHARS := 180

var base_url := "":
	set(v):
		var next := v.strip_edges()
		var prev_origin := url_origin(base_url)
		var next_origin := url_origin(next)
		base_url = next
		if next_origin != prev_origin:
			_api_key = str(_keys_by_origin.get(next_origin, "")) if next_origin != "" else ""
			connected = false
			last_error = ""
var model := ""
var api_key := "":
	get:
		return _api_key
	set(v):
		_api_key = v.strip_edges()
		var origin := url_origin(base_url)
		if origin != "":
			if _api_key != "":
				_keys_by_origin[origin] = _api_key
			else:
				_keys_by_origin.erase(origin)
var transient := false
var connected := false
var last_error := ""

var _api_key := ""
var _keys_by_origin: Dictionary = {}


func _ready() -> void:
	if not transient:
		_load_secrets()


func is_configured() -> bool:
	return check_url(base_url) == "" and model.strip_edges() != ""


static func check_url(url: String) -> String:
	var u := url.strip_edges()
	if u == "":
		return "COACH_ERR_NO_URL"
	if u.begins_with("https://") or u.begins_with("http://"):
		var rest := u.get_slice("://", 1)
		if rest != "" and not rest.begins_with("/"):
			return ""
	return "COACH_ERR_BAD_URL"


## Normalizes a local or cloud OpenAI-compatible base URL into the chat
## completions endpoint (`.../v1/chat/completions`).
static func endpoint_url(raw_url: String) -> String:
	var u := raw_url.strip_edges().trim_suffix("/")
	if u.ends_with("/chat/completions"):
		return u
	if u.ends_with("/v1"):
		return u + "/chat/completions"
	return u + "/v1/chat/completions"


## Returns the normalized `scheme://host[:port]` origin for `raw_url`, or `""`
## if invalid. Keys are scoped to this origin so changing host or downgrading
## `https://` to `http://` never forwards a key to another server.
static func url_origin(raw_url: String) -> String:
	var u := raw_url.strip_edges()
	var idx := u.find("://")
	if idx < 0:
		return ""
	var scheme := u.substr(0, idx).to_lower()
	if scheme != "http" and scheme != "https":
		return ""
	var rest := u.substr(idx + 3)
	var slash := rest.find("/")
	var authority := (rest.substr(0, slash) if slash >= 0 else rest).to_lower()
	if authority == "":
		return ""
	return scheme + "://" + authority


func save_secrets() -> void:
	if transient:
		return
	var cfg := ConfigFile.new()
	for origin: String in _keys_by_origin:
		var k := str(_keys_by_origin[origin]).strip_edges()
		if origin != "" and k != "":
			cfg.set_value("keys", origin, k)
	cfg.save(PATH)


func _load_secrets() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	_keys_by_origin.clear()
	if cfg.has_section("keys"):
		for origin: String in cfg.get_section_keys("keys"):
			var k := str(cfg.get_value("keys", origin, "")).strip_edges()
			if k != "":
				_keys_by_origin[origin] = k
	var cur_origin := url_origin(base_url)
	if cur_origin != "":
		if _keys_by_origin.has(cur_origin):
			_api_key = str(_keys_by_origin[cur_origin])
		else:
			# One-time migration from legacy single-key storage to the current origin only.
			var legacy := str(cfg.get_value("ai", "api_key", "")).strip_edges()
			if legacy != "":
				_api_key = legacy
				_keys_by_origin[cur_origin] = legacy


func clear_key() -> void:
	var origin := url_origin(base_url)
	if origin != "":
		_keys_by_origin.erase(origin)
	_api_key = ""
	connected = false
	last_error = ""
	save_secrets()
	status_changed.emit()


## Builds the strictly privacy-filtered ride context sent to the AI server.
## Always includes only ride & workout numbers. Name, weight, heart rate and
## older rides are included ONLY when individually opted in via `prefs`.
## Chat, other riders, calendar/meetings, location and keys are NEVER included.
static func build_ride_facts(moment: String, ctx: Dictionary, prefs: Dictionary) -> Dictionary:
	var facts := {
		moment = moment,
		route = str(ctx.get("route", "")),
		elapsed_min = snappedf(float(ctx.get("seconds", 0.0)) / 60.0, 0.1),
		distance_km = snappedf(float(ctx.get("distance_m", 0.0)) / 1000.0, 0.1),
		speed_kph = snappedf(float(ctx.get("speed_mps", 0.0)) * 3.6, 0.1),
		power_w = roundi(float(ctx.get("power_w", 0.0))),
		avg_power_w = roundi(float(ctx.get("avg_power_w", 0.0))),
		ftp_w = roundi(float(ctx.get("ftp_w", 200.0))),
		cadence_rpm = roundi(float(ctx.get("cadence_rpm", 0.0))),
		grade_pct = snappedf(float(ctx.get("grade_pct", 0.0)), 0.1),
		climbed_m = roundi(float(ctx.get("climbed_m", 0.0))),
	}
	if ctx.has("day") and str(ctx.day) != "":
		facts["weekday"] = str(ctx.day)
	if ctx.has("record_label") and str(ctx.record_label) != "":
		facts["record"] = str(ctx.record_label)
	if ctx.has("secret_name") and str(ctx.secret_name) != "":
		facts["secret"] = str(ctx.secret_name)
	if ctx.has("new_records") and int(ctx.new_records) > 0:
		facts["new_records"] = int(ctx.new_records)
	if ctx.has("workout") and ctx.workout is Dictionary and not (ctx.workout as Dictionary).is_empty():
		var w: Dictionary = ctx.workout
		facts["workout"] = {
			name = str(w.get("name", "")),
			target_w = roundi(float(w.get("target_w", 0.0))),
			remaining_s = roundi(float(w.get("remaining_s", 0.0))),
			compliance_pct = roundi(float(w.get("compliance_pct", 0.0))),
		}
	# Opt-in fields only:
	if bool(prefs.get("share_name", false)):
		var nm := str(ctx.get("rider_name", "")).strip_edges()
		if nm != "":
			facts["rider_name"] = nm
	if bool(prefs.get("share_weight", false)) and float(ctx.get("weight_kg", 0.0)) > 0.0:
		facts["weight_kg"] = snappedf(float(ctx.get("weight_kg", 0.0)), 0.1)
	if bool(prefs.get("share_hr", false)):
		if int(ctx.get("heart_rate_bpm", 0)) > 0:
			facts["heart_rate_bpm"] = int(ctx.get("heart_rate_bpm", 0))
		if int(ctx.get("avg_hr_bpm", 0)) > 0:
			facts["avg_heart_rate_bpm"] = int(ctx.get("avg_hr_bpm", 0))
	if bool(prefs.get("share_history", false)) and ctx.get("history") is Dictionary and not (ctx.history as Dictionary).is_empty():
		var h: Dictionary = ctx.history
		facts["history"] = {
			rides_total = int(h.get("rides_total", 0)),
			week_minutes = roundi(float(h.get("week_minutes", 0.0))),
			best_5m_w = roundi(float(h.get("best_5m_w", 0.0))),
			best_20m_w = roundi(float(h.get("best_20m_w", 0.0))),
		}
	return facts


## System instructions enforcing character, language, safety, and brevity.
static func system_prompt(character: String, lang: String, for_review := false) -> String:
	var lang_name := "German" if lang == "de" else "English"
	var persona := ""
	match CoachLines.valid(character):
		CoachLines.FRIENDLY:
			persona = "You are a warm, friendly indoor cycling companion."
		CoachLines.ENCOURAGING:
			persona = "You are a focused, encouraging cycling coach."
		CoachLines.INSULTING:
			persona = "You are a sharp, deadpan sarcastic cycling coach. Tease playfully about the ride, watts, cadence, gears, or hills — NEVER about the rider's body, weight, or personal weakness."
		CoachLines.COMMENTATOR:
			persona = "You are an overly dramatic sports broadcast commentator treating a lonely indoor ride like a grand world championship final. Never mention real-world places or races."
		_:
			persona = "You are an indoor cycling coach."
	var rules := (
		" Speak ONLY in %s. Use ONLY the numbers provided in the JSON; never invent metrics. "
		+ "Never give medical advice. Never push the rider harder when moment is 'easing_off' or when they ease off or stop. "
		+ "You cannot control the trainer or change FTP, plans, or workouts."
	) % lang_name
	if for_review:
		return persona + rules + " Reply with compact JSON only: {\"review\": \"<2 short sentences summarizing the ride>\", \"suggestion\": \"<1 concrete next-ride idea>\"}."
	return persona + rules + " Reply with ONE punchy line (1-2 short sentences, max 140 characters), plain text only, no markdown, no surrounding quotes."


## Tests connectivity and model response with a tiny request.
func test_connection(character := CoachLines.ENCOURAGING, lang := "") -> Dictionary:
	var l := CoachLines.lang_code(lang)
	var facts := {moment = "start", route = "Indora", elapsed_min = 0.0, power_w = 150, ftp_w = 200}
	var body := {
		model = model.strip_edges(),
		messages = [
			{role = "system", content = system_prompt(character, l, false)},
			{role = "user", content = "Say one short test greeting for this ride JSON: " + JSON.stringify(facts)},
		],
		max_tokens = 60,
		temperature = 0.7,
	}
	var r := await _post(body, TEST_TIMEOUT)
	if not bool(r.ok):
		connected = false
		last_error = str(r.error)
		status_changed.emit()
		return r
	var text := _clean_line(_extract_content(r.body), MAX_LINE_CHARS)
	if text == "":
		connected = false
		last_error = tr("COACH_ERR_BAD_REPLY")
		status_changed.emit()
		return {ok = false, reply = "", error = last_error}
	connected = true
	last_error = ""
	status_changed.emit()
	return {ok = true, reply = text, error = ""}


## Requests one short live ride line from the configured AI server.
func request_line(character: String, moment: String, facts: Dictionary, lang := "") -> Dictionary:
	var l := CoachLines.lang_code(lang)
	var body := {
		model = model.strip_edges(),
		messages = [
			{role = "system", content = system_prompt(character, l, false)},
			{role = "user", content = JSON.stringify(facts)},
		],
		max_tokens = 80,
		temperature = 0.85,
	}
	var r := await _post(body, LIVE_TIMEOUT)
	if not bool(r.ok):
		return {ok = false, text = "", error = str(r.error)}
	var text := _clean_line(_extract_content(r.body), MAX_LINE_CHARS)
	if text == "":
		return {ok = false, text = "", error = tr("COACH_ERR_BAD_REPLY")}
	return {ok = true, text = text, error = ""}


## Requests a short post-ride review and next-ride suggestion.
func request_review(character: String, facts: Dictionary, lang := "") -> Dictionary:
	var l := CoachLines.lang_code(lang)
	var body := {
		model = model.strip_edges(),
		messages = [
			{role = "system", content = system_prompt(character, l, true)},
			{role = "user", content = JSON.stringify(facts)},
		],
		max_tokens = 180,
		temperature = 0.7,
	}
	var r := await _post(body, REVIEW_TIMEOUT)
	if not bool(r.ok):
		return {ok = false, review = "", suggestion = "", error = str(r.error)}
	var raw := _extract_content(r.body).strip_edges()
	var parsed := _parse_review(raw)
	if str(parsed.get("review", "")) == "":
		return {ok = false, review = "", suggestion = "", error = tr("COACH_ERR_BAD_REPLY")}
	return {
		ok = true,
		review = _clean_line(str(parsed.review), MAX_REVIEW_CHARS),
		suggestion = _clean_line(str(parsed.get("suggestion", "")), MAX_SUGGESTION_CHARS),
		error = "",
	}


func _post(body: Dictionary, timeout_s: float) -> Dictionary:
	var why := check_url(base_url)
	if why != "":
		return {ok = false, code = 0, body = null, error = tr(why)}
	if model.strip_edges() == "":
		return {ok = false, code = 0, body = null, error = tr("COACH_ERR_NO_MODEL")}
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
	])
	var key := api_key.strip_edges()
	if key != "":
		headers.append("Authorization: Bearer " + key)
	var req := HTTPRequest.new()
	req.timeout = timeout_s
	req.max_redirects = 0
	add_child(req)
	var url := endpoint_url(base_url)
	var err := req.request(url, headers, HTTPClient.METHOD_POST, JSON.stringify(body))
	if err != OK:
		req.queue_free()
		return {ok = false, code = 0, body = null, error = tr("COACH_ERR_NETWORK")}
	var res: Array = await req.request_completed
	req.queue_free()
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS:
		return {ok = false, code = 0, body = null, error = tr("COACH_ERR_NETWORK")}
	var code := int(res[1])
	var text := (res[3] as PackedByteArray).get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(text) if text.strip_edges().begins_with("{") else null
	if code >= 200 and code < 300 and parsed is Dictionary:
		return {ok = true, code = code, body = parsed, error = ""}
	if code == 401 or code == 403:
		return {ok = false, code = code, body = null, error = tr("COACH_ERR_AUTH")}
	return {ok = false, code = code, body = null, error = "HTTP %d" % code}


## The text of an answer: a string, or the parts it comes in. Anything else, like the
## null of a model that ran out of tokens, is no text.
static func _text_of(v: Variant) -> String:
	if v is String:
		return v
	var out := ""
	if v is Array:
		for part: Variant in v:
			out += _text_of((part as Dictionary).get("text") if part is Dictionary else part)
	return out


static func _extract_content(body: Variant) -> String:
	if not (body is Dictionary):
		return ""
	var d: Dictionary = body
	var choices: Variant = d.get("choices")
	if choices is Array and not (choices as Array).is_empty():
		var first: Variant = (choices as Array)[0]
		if first is Dictionary:
			var msg: Variant = (first as Dictionary).get("message")
			if msg is Dictionary:
				return _text_of((msg as Dictionary).get("content"))
			if (first as Dictionary).has("text"):
				return _text_of((first as Dictionary).get("text"))
	if d.has("message") and d.message is Dictionary:
		return _text_of((d.message as Dictionary).get("content"))
	return ""


static func _parse_review(raw: String) -> Dictionary:
	var s := raw.strip_edges()
	# Strip optional ```json ... ``` code fences.
	if s.begins_with("```"):
		var nl := s.find("\n")
		if nl >= 0:
			s = s.substr(nl + 1)
		if s.ends_with("```"):
			s = s.substr(0, s.length() - 3)
		s = s.strip_edges()
	var lbrace := s.find("{")
	var rbrace := s.rfind("}")
	if lbrace >= 0 and rbrace > lbrace:
		var candidate: Variant = JSON.parse_string(s.substr(lbrace, rbrace - lbrace + 1))
		if candidate is Dictionary and (candidate as Dictionary).has("review"):
			return {
				review = _text_of((candidate as Dictionary).get("review")).strip_edges(),
				suggestion = _text_of((candidate as Dictionary).get("suggestion")),
			}
	return {review = s, suggestion = ""}


static func _clean_line(raw: String, max_chars: int) -> String:
	var s := raw.replace("\r", " ").replace("\n", " ").strip_edges()
	while s.contains("  "):
		s = s.replace("  ", " ")
	# Strip matching surrounding quotes.
	if s.length() >= 2 and ((s.begins_with("\"") and s.ends_with("\"")) or (s.begins_with("'") and s.ends_with("'"))):
		s = s.substr(1, s.length() - 2).strip_edges()
	if s.length() > max_chars:
		s = s.substr(0, max_chars - 1).strip_edges() + "…"
	return s
