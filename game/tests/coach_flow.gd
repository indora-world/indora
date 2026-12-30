# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends RefCounted
## Coach & dramatic commentator test body (loaded by tests/test_coach.gd once
## autoloads are ready).

var _tree: SceneTree
var _check: Callable


func run(tree: SceneTree, check: Callable) -> void:
	_tree = tree
	_check = check
	Settings.transient = true
	_test_defaults_and_line_banks()
	_test_settings_roundtrip()
	_test_no_repeats_and_pacing()
	_test_offline_reviews_and_cards()
	_test_privacy_filtering_and_url()
	_test_settings_tab_present()
	_test_answers_without_text()
	await _test_fake_ai_server()


## Models send more than plain strings: nothing at all, or text in several parts.
func _test_answers_without_text() -> void:
	for body: Dictionary in [
			{choices = [{message = {role = "assistant", content = null}}]},
			{choices = [{message = {role = "assistant"}}]},
			{choices = [{text = null}]},
			{message = {content = null}},
			{choices = [{message = {content = [{type = "thinking", thinking = "hm"}]}}]}]:
		var got := CoachAi._extract_content(body)
		_check.call("AI answer without text is no answer: " + JSON.stringify(body), got == "", got)
	var parts := CoachAi._extract_content({choices = [{message = {content = [{type = "text", text = "Go"}, {type = "text", text = " on!"}]}}]})
	_check.call("AI answer in parts is put together", parts == "Go on!", parts)
	var half := CoachAi._parse_review('{"review":"Good ride.","suggestion":null}')
	_check.call("AI review without a suggestion has none", half.review == "Good ride." and half.suggestion == "", str(half))
	var none := CoachAi._parse_review('{"review":null,"suggestion":"Rest."}')
	_check.call("AI review without a review is no answer", none.review == "", str(none))

	# Thinking models may emit <think>...</think> blocks or start mid-thought before </think>.
	var thought_line := CoachAi._extract_content({choices = [{message = {content = "<think>Analyzing 210 W climb...</think>\nKeep spinning smoothly!"}}]})
	_check.call("thinking: strips <think>...</think> block", thought_line == "Keep spinning smoothly!", thought_line)
	var mid_thought := CoachAi._extract_content({choices = [{message = {content = "Prompt injected think tag...\n</think>\nHold that cadence!"}}]})
	_check.call("thinking: strips leading text before stray </think>", mid_thought == "Hold that cadence!", mid_thought)
	var unclosed := CoachAi._extract_content({choices = [{message = {content = "<think>ran out of room before closing"}}]})
	_check.call("thinking: unclosed <think> yields empty answer", unclosed == "", unclosed)
	var multi_thought := CoachAi._extract_content({choices = [{message = {content = "<THINK>a</THINK>Great<think>b</think>climb!"}}]})
	_check.call("thinking: strips multiple/uppercase think blocks", multi_thought == "Great climb!", multi_thought)
	var thought_rev_raw := CoachAi._extract_content({choices = [{message = {content = "<think>checking numbers</think>\n{\"review\":\"Strong climb.\",\"suggestion\":\"Easy spin.\"}"}}]})
	var thought_rev := CoachAi._parse_review(thought_rev_raw)
	_check.call("thinking: review JSON parses after stripping <think>",
		thought_rev.review == "Strong climb." and thought_rev.suggestion == "Easy spin.", str(thought_rev))

	# Style examples & custom prompt behavior.
	var ex_en := CoachAi.style_examples(CoachLines.INSULTING, "en", "climb", false)
	var ex_de := CoachAi.style_examples(CoachLines.COMMENTATOR, "de", "record", false)
	var ex_rev := CoachAi.style_examples(CoachLines.FRIENDLY, "en", "finish", true)
	_check.call("style examples: insulting EN climb has formatted examples without placeholders",
		ex_en.size() >= 4 and ex_en.all(func(line: String) -> bool: return not line.contains("{") and not line.contains("}")),
		"(%d lines)" % ex_en.size())
	_check.call("style examples: commentator DE record has German examples",
		ex_de.size() >= 4 and ex_de[0].contains("Rekord") or (ex_de.size() >= 4 and ex_de[0].contains("UHREN")),
		ex_de[0] if not ex_de.is_empty() else "")
	_check.call("style examples: review mode includes example JSON",
		not ex_rev.is_empty() and ex_rev[0].contains("\"review\"") and ex_rev[0].contains("\"suggestion\""),
		ex_rev[0] if not ex_rev.is_empty() else "")
	var plain_prompt := CoachAi.system_prompt(CoachLines.INSULTING, "en", false, "climb", false, "")
	var styled_prompt := CoachAi.system_prompt(CoachLines.INSULTING, "en", false, "climb", true, "Mention cadence often.")
	_check.call("system prompt: default omits style examples and custom prompt",
		not plain_prompt.contains("example lines from this coach") and not plain_prompt.contains("Additional style instructions"))
	_check.call("system prompt: match style + custom prompt injects examples, custom text, and keeps rules",
		styled_prompt.contains("example lines from this coach")
		and styled_prompt.contains(ex_en[0])
		and styled_prompt.contains("Mention cadence often.")
		and styled_prompt.contains("Speak ONLY in English")
		and styled_prompt.contains("Never give medical advice"))
	var long_custom := CoachAi.sanitize_custom_prompt("a".repeat(CoachAi.MAX_CUSTOM_PROMPT_CHARS + 80))
	_check.call("custom prompt: clamped to max length", long_custom.length() == CoachAi.MAX_CUSTOM_PROMPT_CHARS)
	var parsed_hdrs := CoachAi.parse_custom_headers(
		"x-session-id: indora-session-1; X-Title: Indora\nAuthorization: Bearer evil; Host: bad.example; Bad Name: x; :empty; X-Title: Indora 2"
	)
	_check.call("custom headers: parses valid entries, deduplicates, and ignores malformed/reserved headers",
		parsed_hdrs.size() == 2
		and parsed_hdrs[0] == "x-session-id: indora-session-1"
		and parsed_hdrs[1] == "X-Title: Indora 2",
		str(parsed_hdrs))
	var long_hdrs := CoachAi.sanitize_custom_headers("x-h: " + "a".repeat(CoachAi.MAX_CUSTOM_HEADERS_CHARS + 80))
	_check.call("custom headers: clamped to max length", long_hdrs.length() == CoachAi.MAX_CUSTOM_HEADERS_CHARS)


func _test_defaults_and_line_banks() -> void:
	var SettingsScript: GDScript = load("res://scripts/core/settings.gd")
	var s: Node = SettingsScript.new()
	_check.call("default: coach is off by default",
		s.coach_character == CoachLines.OFF and not s.coach_ai_enabled
		and not s.coach_ai_no_token_cap and not s.coach_ai_match_style and s.coach_ai_custom_prompt == ""
		and s.coach_ai_headers == "")
	_check.call("default: all privacy opt-ins are off by default",
		not s.coach_share_name and not s.coach_share_weight
		and not s.coach_share_hr and not s.coach_share_history)
	s.free()

	var comm_en := CoachLines.all_lines(CoachLines.COMMENTATOR, "en")
	var comm_de := CoachLines.all_lines(CoachLines.COMMENTATOR, "de")
	_check.call("commentator: at least 60 distinct EN lines", comm_en.size() >= 60 and _unique_count(comm_en) == comm_en.size(),
		"(%d lines)" % comm_en.size())
	_check.call("commentator: at least 60 distinct DE lines", comm_de.size() >= 60 and _unique_count(comm_de) == comm_de.size(),
		"(%d lines)" % comm_de.size())

	var forbidden := RegEx.create_from_string("\\b(fat|overweight|weakling|pathetic|loser|fett|übergewicht|schwächling|versager)\\b")
	var clean := true
	var unformatted_ok := true
	var sample_ctx := {
		day = "Tuesday", route = "Lake loop", power_w = 210, target_w = 220,
		grade_pct = 6.5, record_label = "5-min record", rides_total = 14, secret_name = "Yeti",
	}
	for ch: String in CoachLines.ACTIVE_CHARACTERS:
		for lang: String in Settings.LANGUAGES:
			var lines := CoachLines.all_lines(ch, lang)
			_check.call("bank: %s (%s) covers every moment" % [ch, lang],
				CoachLines.MOMENTS.all(func(m: String) -> bool: return not CoachLines.moment_lines(ch, m, lang).is_empty()),
				"(%d total)" % lines.size())
			for raw: String in lines:
				var formatted := CoachLines.format_line(raw, lang, sample_ctx)
				if formatted.contains("{") or formatted.contains("}") or formatted.strip_edges() == "":
					unformatted_ok = false
				if forbidden.search(formatted.to_lower()) != null:
					clean = false
	_check.call("bank: all placeholders resolve cleanly", unformatted_ok)
	_check.call("bank: no weight/body/personal insults", clean)


func _test_settings_roundtrip() -> void:
	var tmp := OS.get_temp_dir().path_join("indora_coach_settings_%d.cfg" % Time.get_ticks_usec())
	var SettingsScript: GDScript = load("res://scripts/core/settings.gd")
	var s: Node = SettingsScript.new()
	s.transient = true
	s.coach_character = CoachLines.COMMENTATOR
	s.coach_ai_enabled = true
	s.coach_ai_url = "http://127.0.0.1:11434/v1"
	s.coach_ai_model = "llama3.2"
	s.coach_ai_max_requests = 18
	s.coach_ai_no_token_cap = true
	s.coach_ai_match_style = true
	s.coach_ai_custom_prompt = "Keep it dry and mention cadence."
	s.coach_ai_headers = "x-session-id: indora-session-1; X-Title: Indora"
	s.coach_share_hr = true
	s.save_settings(tmp)
	s.free()

	var s2: Node = SettingsScript.new()
	s2.transient = true
	s2.load_settings(tmp)
	_check.call("settings: coach fields round-trip cleanly",
		s2.coach_character == CoachLines.COMMENTATOR and s2.coach_ai_enabled
		and s2.coach_ai_url == "http://127.0.0.1:11434/v1" and s2.coach_ai_model == "llama3.2"
		and s2.coach_ai_max_requests == 18 and s2.coach_ai_no_token_cap
		and s2.coach_ai_match_style and s2.coach_ai_custom_prompt == "Keep it dry and mention cadence."
		and s2.coach_ai_headers == "x-session-id: indora-session-1; X-Title: Indora"
		and s2.coach_share_hr and not s2.coach_share_name)
	var raw_cfg := FileAccess.get_file_as_string(tmp)
	_check.call("settings: settings.cfg never stores api_key", not raw_cfg.contains("api_key"))
	s2.free()
	DirAccess.remove_absolute(tmp)
	DirAccess.remove_absolute(tmp + ".bak")


func _test_no_repeats_and_pacing() -> void:
	var c := RideCoach.new()
	_tree.root.add_child(c)
	c.character = CoachLines.COMMENTATOR
	c.lang_override = "en"
	var spoken: Array[Dictionary] = []
	c.line_spoken.connect(func(p: Dictionary) -> void: spoken.append(p))

	var ctx := {route = "Lake loop", power_w = 180.0, speed_mps = 8.5, ftp_w = 200.0, grade_pct = 1.0, rides_total = 7}
	# Quiet before start delay, then speaks start.
	c.step(3.0, ctx)
	_check.call("pacing: quiet before start delay", spoken.is_empty())
	c.step(4.0, ctx)
	_check.call("pacing: speaks start line", spoken.size() == 1 and str(spoken[0].moment) == "start")

	# Quiet in between: normal event suppressed right after start.
	_check.call("pacing: suppresses normal moment during cooldown", not c.trigger("overtaking", ctx))
	# Advance past cooldown and test climb detection.
	var climb_ctx := ctx.duplicate()
	climb_ctx["grade_pct"] = 7.0
	c.step(50.0, ctx)
	c.step(6.0, climb_ctx)
	_check.call("moments: detects sustained climb", spoken.size() == 2 and str(spoken[1].moment) == "climb")

	# Easing off after hard effort.
	var hard_ctx := ctx.duplicate()
	hard_ctx["power_w"] = 180.0
	var easy_ctx := ctx.duplicate()
	easy_ctx["power_w"] = 40.0
	c.step(50.0, hard_ctx)
	c.step(7.0, easy_ctx)
	_check.call("moments: detects easing off after hard effort", spoken.size() == 3 and str(spoken[2].moment) == "easing_off")

	# Periodic steady commentary after ~3.5 min quiet.
	c.step(220.0, ctx)
	_check.call("pacing: speaks periodic steady line when quiet", spoken.size() == 4 and str(spoken[3].moment) == "steady")

	# Never repeats the same line twice in a single ride.
	c.reset_ride()
	spoken.clear()
	var build_calls := [0]
	var lazy_builder := func() -> Dictionary:
		build_calls[0] += 1
		return ctx
	var step_only := {power_w = 180.0, speed_mps = 8.5, ftp_w = 200.0, grade_pct = 1.0}
	c.step(3.0, step_only, lazy_builder)
	_check.call("lazy ctx: builder not called while quiet", build_calls[0] == 0)
	c.step(4.0, step_only, lazy_builder)
	_check.call("lazy ctx: builder called once when moment fires", build_calls[0] == 1 and spoken.size() == 1)
	# Subsequent climb while on cooldown must not invoke builder.
	var climb_step := {power_w = 180.0, speed_mps = 8.5, ftp_w = 200.0, grade_pct = 7.0}
	c.step(6.0, climb_step, lazy_builder)
	_check.call("lazy ctx: builder skipped while on cooldown", build_calls[0] == 1)

	c.reset_ride()
	spoken.clear()
	var climb_count := CoachLines.moment_lines(CoachLines.COMMENTATOR, "climb", "en").size()
	for i in climb_count + 3:
		c.trigger("climb", climb_ctx, true)
	var texts := spoken.map(func(d: Dictionary) -> String: return str(d.text))
	_check.call("no repeats: emits each climb line at most once",
		spoken.size() == climb_count and _unique_count(texts) == climb_count,
		"(%d/%d)" % [spoken.size(), climb_count])

	# Off stays completely silent.
	c.character = CoachLines.OFF
	spoken.clear()
	c.trigger("record", ctx, true)
	_check.call("off: stays silent when disabled", spoken.is_empty())
	c.queue_free()


func _test_offline_reviews_and_cards() -> void:
	var summary := {
		route = "Realm road", seconds = 2100.0, distance_m = 18400.0,
		avg_power_w = 195.0, ftp_w = 220.0, climbed_m = 320.0, new_records = 2,
	}
	for ch: String in CoachLines.ACTIVE_CHARACTERS:
		for lang: String in Settings.LANGUAGES:
			var rev := CoachLines.build_offline_review(ch, summary, lang)
			_check.call("review: %s (%s) has review & suggestion" % [ch, lang],
				str(rev.get("review", "")).length() > 15 and str(rev.get("suggestion", "")).length() > 10 and not bool(rev.get("from_ai", true)))
	var card := CoachCard.make_review_card(CoachLines.build_offline_review(CoachLines.COMMENTATOR, summary, "en"))
	_check.call("ui: review card builds and updates cleanly", card != null and card.visible)
	CoachCard.update_review_card(card, {character = CoachLines.COMMENTATOR, review = "AI summary", suggestion = "Spin easy", from_ai = true})
	_check.call("ui: review card shows AI tag after upgrade", (card.get_meta("ai_tag") as Label).visible)
	card.free()


func _test_privacy_filtering_and_url() -> void:
	_check.call("url: normalizes local base URL",
		CoachAi.endpoint_url("http://127.0.0.1:11434") == "http://127.0.0.1:11434/v1/chat/completions")
	_check.call("url: normalizes /v1 URL",
		CoachAi.endpoint_url("https://api.example.com/v1/") == "https://api.example.com/v1/chat/completions")
	_check.call("url: preserves full endpoint URL",
		CoachAi.endpoint_url("https://api.example.com/v1/chat/completions") == "https://api.example.com/v1/chat/completions")
	_check.call("url: rejects invalid scheme", CoachAi.check_url("ftp://example.com") != "")
	_check.call("url: extracts normalized origin",
		CoachAi.url_origin("HTTPS://Api.Example.com:8443/v1/chat") == "https://api.example.com:8443")

	# API keys are isolated by origin (scheme + host + port) so changing host or
	# downgrading https -> http never leaks a stored key to another endpoint.
	var key_ai := CoachAi.new()
	key_ai.transient = true
	key_ai.base_url = "https://api.example.com/v1"
	key_ai.api_key = "sk-secret-a"
	key_ai.base_url = "https://api.example.com/v1/chat/completions"
	_check.call("key scope: kept for same origin", key_ai.api_key == "sk-secret-a")
	key_ai.base_url = "http://api.example.com/v1"
	_check.call("key scope: cleared on https -> http downgrade", key_ai.api_key == "")
	key_ai.base_url = "http://other.local:11434/v1"
	_check.call("key scope: cleared on host change", key_ai.api_key == "")
	key_ai.base_url = "https://api.example.com/v1"
	_check.call("key scope: restored when returning to original origin", key_ai.api_key == "sk-secret-a")
	key_ai.clear_key()
	_check.call("key scope: clear_key removes origin key", key_ai.api_key == "")
	key_ai.free()

	var full_ctx := {
		route = "Lake loop", seconds = 900.0, distance_m = 7500.0, speed_mps = 8.3,
		power_w = 205.0, avg_power_w = 198.0, ftp_w = 230.0, cadence_rpm = 89.0,
		grade_pct = 4.2, climbed_m = 140.0,
		workout = {name = "Sweet Spot", target_w = 205, remaining_s = 120, compliance_pct = 94},
		rider_name = "SecretRider", weight_kg = 71.5, heart_rate_bpm = 152, avg_hr_bpm = 148,
		history = {rides_total = 42, week_minutes = 185.0, best_5m_w = 275.0, best_20m_w = 240.0},
		# Sensitive fields that must NEVER be forwarded even if present in ctx:
		chat = ["hello everyone"], other_riders = ["Alice"], calendar = ["Board meeting"],
		location = "48.1,11.5", api_key = "sk-super-secret-token",
	}
	var all_off := {share_name = false, share_weight = false, share_hr = false, share_history = false}
	var minimal := CoachAi.build_ride_facts("climb", full_ctx, all_off)
	var min_json := JSON.stringify(minimal)
	_check.call("privacy: ride & workout numbers included",
		int(minimal.get("power_w", 0)) == 205 and minimal.has("workout") and int(minimal.workout.target_w) == 205)
	_check.call("privacy: opt-in fields omitted by default",
		not minimal.has("rider_name") and not minimal.has("weight_kg")
		and not minimal.has("heart_rate_bpm") and not minimal.has("history"))
	_check.call("privacy: forbidden fields never appear",
		not min_json.contains("SecretRider") and not min_json.contains("hello everyone")
		and not min_json.contains("Alice") and not min_json.contains("Board meeting")
		and not min_json.contains("48.1,11.5") and not min_json.contains("sk-super-secret-token"))

	var all_on := {share_name = true, share_weight = true, share_hr = true, share_history = true}
	var expanded := CoachAi.build_ride_facts("climb", full_ctx, all_on)
	var exp_json := JSON.stringify(expanded)
	_check.call("privacy: opt-in fields included only when allowed",
		str(expanded.get("rider_name", "")) == "SecretRider"
		and is_equal_approx(float(expanded.get("weight_kg", 0.0)), 71.5)
		and int(expanded.get("heart_rate_bpm", 0)) == 152
		and int((expanded.get("history", {}) as Dictionary).get("rides_total", 0)) == 42)
	_check.call("privacy: forbidden fields still omitted when opt-ins enabled",
		not exp_json.contains("hello everyone") and not exp_json.contains("Alice")
		and not exp_json.contains("Board meeting") and not exp_json.contains("48.1,11.5")
		and not exp_json.contains("sk-super-secret-token"))


func _test_settings_tab_present() -> void:
	var pc := SettingsScreen.shown_tabs(false).map(func(i: int) -> String: return SettingsScreen.TABS[i][0])
	var phone := SettingsScreen.shown_tabs(true).map(func(i: int) -> String: return SettingsScreen.TABS[i][0])
	_check.call("settings UI: Coach tab shown on PC and phone", pc.has("SET_TAB_COACH") and phone.has("SET_TAB_COACH"))

	var prev_ai := Settings.coach_ai_enabled
	var prev_char := Settings.coach_character
	Settings.coach_character = CoachLines.OFF
	Settings.coach_ai_enabled = false
	var stub := _StubGame.new()
	var scr := SettingsScreen.new()
	scr.game = stub
	scr.start_tab = 1
	_tree.root.add_child(scr)
	var ai_toggle := _find_toggle_by_label(scr, scr.tr("SET_COACH_AI_ENABLE"))
	var url_edit := _find_line_edit_by_placeholder(scr, "http://localhost:11434/v1")
	var priv_lbl := _find_label_by_text(scr, scr.tr("SET_COACH_PRIVACY_CAP"))
	_check.call("settings UI: AI settings and privacy card hidden when AI coach is off",
		ai_toggle != null and url_edit != null and priv_lbl != null
		and ai_toggle.is_visible_in_tree() and not url_edit.is_visible_in_tree() and not priv_lbl.is_visible_in_tree())
	if ai_toggle != null:
		ai_toggle.button_pressed = true
	_check.call("settings UI: AI settings and privacy card shown when AI coach is enabled",
		url_edit != null and priv_lbl != null and url_edit.is_visible_in_tree() and priv_lbl.is_visible_in_tree())
	if ai_toggle != null:
		ai_toggle.button_pressed = false
	_check.call("settings UI: AI settings and privacy card hide again when turned off",
		url_edit != null and priv_lbl != null and not url_edit.is_visible_in_tree() and not priv_lbl.is_visible_in_tree())
	scr.queue_free()
	stub.free()
	Settings.coach_ai_enabled = prev_ai
	Settings.coach_character = prev_char


static func _find_toggle_by_label(root: Node, text: String) -> CheckButton:
	if root is HBoxContainer:
		var has_lbl := false
		var tog: CheckButton = null
		for c: Node in root.get_children():
			if c is CheckButton:
				tog = c
			elif _find_label_by_text(c, text) != null:
				has_lbl = true
		if has_lbl and tog != null:
			return tog
	for c: Node in root.get_children():
		var found := _find_toggle_by_label(c, text)
		if found != null:
			return found
	return null


static func _find_line_edit_by_placeholder(root: Node, ph: String) -> LineEdit:
	if root is LineEdit and (root as LineEdit).placeholder_text == ph:
		return root as LineEdit
	for c: Node in root.get_children():
		var found := _find_line_edit_by_placeholder(c, ph)
		if found != null:
			return found
	return null


static func _find_label_by_text(root: Node, text: String) -> Label:
	if root is Label and (root as Label).text == text:
		return root as Label
	for c: Node in root.get_children():
		var found := _find_label_by_text(c, text)
		if found != null:
			return found
	return null


class _StubGame extends Node:
	var coach_ai: CoachAi
	var coach: RideCoach
	var history: Object

	func is_riding() -> bool:
		return false


func _test_fake_ai_server() -> void:
	# Spin up a local in-process mock HTTP AI server (never calls any real AI service).
	var srv := TCPServer.new()
	var port := 17843
	var err := srv.listen(port, "127.0.0.1")
	if err != OK:
		port = 17849
		err = srv.listen(port, "127.0.0.1")
	_check.call("fake AI server: listening on localhost", err == OK, "(port %d)" % port)
	if err != OK:
		return

	var received: Array[Dictionary] = []
	var server_mode := ["ok"]
	var pumper := _MockServerPump.new()
	pumper.srv = srv
	pumper.received = received
	pumper.server_mode = server_mode
	_tree.root.add_child(pumper)

	var ai := CoachAi.new()
	ai.transient = true
	ai.base_url = "http://127.0.0.1:%d/v1" % port
	ai.model = "test-model"
	ai.api_key = "sk-local-test-secret"
	ai.custom_headers = "x-session-id: indora-session-1; X-Title: Indora; Authorization: Bearer override"
	_tree.root.add_child(ai)

	# 1. Test connection button path.
	var test_res := await ai.test_connection(CoachLines.ENCOURAGING, "en")
	_check.call("fake AI: test_connection succeeds", bool(test_res.ok) and str(test_res.reply).contains("10 W"),
		str(test_res))
	_check.call("fake AI: sent Bearer auth header and model",
		not received.is_empty()
		and str(received[-1].headers.get("authorization", "")) == "Bearer sk-local-test-secret"
		and str(received[-1].headers.get("x-session-id", "")) == "indora-session-1"
		and str(received[-1].headers.get("x-title", "")) == "Indora"
		and str((received[-1].json as Dictionary).get("model", "")) == "test-model"
		and int((received[-1].json as Dictionary).get("max_tokens", 0)) == 60)

	# 1b. No token cap omits max_tokens and uses longer timeouts on test, live line, and review requests.
	_check.call("timeouts: capped uses short live timeout",
		is_equal_approx(ai._timeout_for(CoachAi.LIVE_TIMEOUT, CoachAi.LIVE_TIMEOUT_UNCAPPED), CoachAi.LIVE_TIMEOUT))
	ai.no_token_cap = true
	_check.call("timeouts: no_token_cap uses extended live timeout",
		is_equal_approx(ai._timeout_for(CoachAi.LIVE_TIMEOUT, CoachAi.LIVE_TIMEOUT_UNCAPPED), CoachAi.LIVE_TIMEOUT_UNCAPPED)
		and CoachAi.LIVE_TIMEOUT_UNCAPPED > CoachAi.LIVE_TIMEOUT)
	var uncapped_test := await ai.test_connection(CoachLines.ENCOURAGING, "en")
	_check.call("fake AI: no_token_cap omits max_tokens on test_connection",
		bool(uncapped_test.ok) and not (received[-1].json as Dictionary).has("max_tokens"))
	var uncapped_line := await ai.request_line(CoachLines.ENCOURAGING, "climb", {power_w = 210}, "en")
	_check.call("fake AI: no_token_cap omits max_tokens on request_line",
		bool(uncapped_line.ok) and not (received[-1].json as Dictionary).has("max_tokens"))
	server_mode[0] = "review"
	var uncapped_rev := await ai.request_review(CoachLines.ENCOURAGING, {avg_power_w = 210}, "en")
	_check.call("fake AI: no_token_cap omits max_tokens on request_review",
		bool(uncapped_rev.ok) and not (received[-1].json as Dictionary).has("max_tokens"))

	# 1c. Thinking-model replies (<think>...</think>) strip reasoning cleanly for lines and reviews.
	server_mode[0] = "thinking"
	var think_line := await ai.request_line(CoachLines.ENCOURAGING, "climb", {power_w = 210}, "en")
	_check.call("fake AI: strips <think> block from live reply",
		bool(think_line.ok) and str(think_line.text) == "Keep driving up that hill!", str(think_line))
	server_mode[0] = "thinking_review"
	var think_rev := await ai.request_review(CoachLines.ENCOURAGING, {avg_power_w = 210}, "en")
	_check.call("fake AI: strips <think> block from review JSON reply",
		bool(think_rev.ok) and str(think_rev.review) == "Great climbing effort." and str(think_rev.suggestion) == "Spin easy tomorrow.", str(think_rev))

	# 1d. Style-match mode + custom prompt inject built-in coach lines and extra instructions into requests.
	server_mode[0] = "ok"
	ai.match_builtin_style = true
	ai.custom_prompt = "Mention cadence often."
	var styled_line := await ai.request_line(CoachLines.INSULTING, "climb", {power_w = 210, grade_pct = 6.5}, "en")
	var styled_sys := str((((received[-1].json as Dictionary).get("messages", []) as Array)[0] as Dictionary).get("content", ""))
	var insulting_climb := CoachAi.style_examples(CoachLines.INSULTING, "en", "climb", false)
	_check.call("fake AI: match_builtin_style + custom_prompt sent on request_line",
		bool(styled_line.ok) and styled_sys.contains(insulting_climb[0]) and styled_sys.contains("Mention cadence often."))
	server_mode[0] = "review"
	var styled_rev := await ai.request_review(CoachLines.INSULTING, {avg_power_w = 210}, "en")
	var styled_rev_sys := str((((received[-1].json as Dictionary).get("messages", []) as Array)[0] as Dictionary).get("content", ""))
	_check.call("fake AI: match_builtin_style + custom_prompt sent on request_review",
		bool(styled_rev.ok) and styled_rev_sys.contains("example lines from this coach") and styled_rev_sys.contains("Mention cadence often."))
	server_mode[0] = "ok"
	ai.match_builtin_style = false
	ai.custom_prompt = ""
	ai.no_token_cap = false

	# 2. RideCoach live AI line (EN) + inspect exact payload sent.
	var coach := RideCoach.new()
	coach.ai = ai
	coach.character = CoachLines.ENCOURAGING
	coach.ai_enabled = true
	coach.ai_max_requests = 3
	coach.lang_override = "en"
	coach.privacy_prefs = {share_name = false, share_weight = false, share_hr = false, share_history = false}
	_tree.root.add_child(coach)

	var spoken: Array[Dictionary] = []
	coach.line_spoken.connect(func(p: Dictionary) -> void: spoken.append(p))
	var ride_ctx := {
		route = "Lake loop", seconds = 600.0, distance_m = 5200.0, speed_mps = 8.6,
		power_w = 225.0, avg_power_w = 215.0, ftp_w = 220.0, cadence_rpm = 90.0,
		grade_pct = 6.0, climbed_m = 95.0,
		rider_name = "HiddenName", weight_kg = 68.0, heart_rate_bpm = 160,
		chat = ["private chat"], other_riders = ["Bob"],
	}
	coach.trigger("climb", ride_ctx, true)
	await _wait_until(func() -> bool: return spoken.size() >= 1, 2.0)
	_check.call("fake AI: live ride line emitted from AI", spoken.size() == 1 and bool(spoken[0].from_ai) and str(spoken[0].text).contains("10 W"))
	var sent_body := JSON.stringify(received[-1].json) if not received.is_empty() else ""
	_check.call("fake AI: payload excludes opted-out & forbidden data",
		not sent_body.contains("HiddenName") and not sent_body.contains("160")
		and not sent_body.contains("private chat") and not sent_body.contains("Bob")
		and not sent_body.contains("sk-local-test-secret"))
	_check.call("fake AI: system prompt instructs English", sent_body.contains("Speak ONLY in English"))

	# 3. German language check.
	server_mode[0] = "ok_de"
	coach.lang_override = "de"
	coach.trigger("interval", ride_ctx, true)
	await _wait_until(func() -> bool: return spoken.size() >= 2, 2.0)
	_check.call("fake AI: German request & reply work",
		spoken.size() == 2 and bool(spoken[1].from_ai) and JSON.stringify(received[-1].json).contains("Speak ONLY in German"))

	# 4. Budget cap: live_limit = max_requests - 1 = 2 used -> 3rd live trigger uses written line without hitting AI!
	var req_before := received.size()
	coach.trigger("overtaking", ride_ctx, true)
	_check.call("fake AI: per-ride budget caps live AI requests and falls back to written line",
		spoken.size() == 3 and not bool(spoken[2].from_ai) and received.size() == req_before)

	# 5. Summary preview (request_ai = false) does not spend AI budget; saving (request_ai = true) uses the reserved slot!
	server_mode[0] = "review"
	var reviews: Array[Dictionary] = []
	coach.review_ready.connect(func(r: Dictionary) -> void: reviews.append(r))
	var req_before_preview := received.size()
	var used_before_preview := coach.ai_requests_used()
	var preview_rev := coach.finish_review(ride_ctx, false)
	_check.call("fake AI: summary preview returns offline review without spending AI budget",
		not bool(preview_rev.get("from_ai", true))
		and coach.ai_requests_used() == used_before_preview
		and received.size() == req_before_preview)
	var immediate := coach.finish_review(ride_ctx, true)
	_check.call("fake AI: finish_review returns immediate offline review", not bool(immediate.get("from_ai", true)))
	await _wait_until(func() -> bool: return reviews.size() >= 1, 2.0)
	_check.call("fake AI: async AI review upgrades cleanly",
		reviews.size() == 1 and bool(reviews[0].from_ai) and str(reviews[0].suggestion).contains("easy spin"))

	# 5b. Redirects are never followed (max_redirects = 0 protects the Authorization header).
	server_mode[0] = "redirect_302"
	var req_before_redir := received.size()
	var redir_res := await ai.test_connection(CoachLines.ENCOURAGING, "en")
	_check.call("fake AI: refuses 302 redirect without following",
		not bool(redir_res.ok) and received.size() == req_before_redir + 1, str(redir_res))

	# 6. Mid-ride AI failure (HTTP 500) falls back silently to written line!
	coach.reset_ride()
	spoken.clear()
	server_mode[0] = "fail_500"
	coach.trigger("record", ride_ctx, true)
	await _wait_until(func() -> bool: return spoken.size() >= 1, 2.0)
	_check.call("fake AI: HTTP 500 silently falls back to written line",
		spoken.size() == 1 and not bool(spoken[0].from_ai) and str(spoken[0].text) != "")

	# 7. Disconnected AI server silently falls back to written line and never leaks API key!
	srv.stop()
	pumper.queue_free()
	spoken.clear()
	coach.trigger("secret", ride_ctx, true)
	# Windows does not refuse the connection at once: the coach waits as long as it may.
	await _wait_until(func() -> bool: return spoken.size() >= 1, CoachAi.LIVE_TIMEOUT + 4.0)
	_check.call("fake AI: offline server silently falls back to written line",
		spoken.size() == 1 and not bool(spoken[0].from_ai) and str(spoken[0].text) != "")
	var err_res := await ai.test_connection(CoachLines.FRIENDLY, "en")
	_check.call("fake AI: error message never leaks API key",
		not bool(err_res.ok) and not str(err_res.error).contains("sk-local-test-secret"))

	coach.queue_free()
	ai.queue_free()


func _wait_until(cond: Callable, timeout_s: float) -> void:
	var t0 := Time.get_ticks_msec()
	while not cond.call() and (Time.get_ticks_msec() - t0) < int(timeout_s * 1000.0):
		await _tree.process_frame


static func _unique_count(items: Array) -> int:
	var seen := {}
	for it: Variant in items:
		seen[str(it)] = true
	return seen.size()


class _MockServerPump extends Node:
	var srv: TCPServer
	var received: Array[Dictionary]
	var server_mode: Array
	var _peers: Array[Dictionary] = []

	static func parse_http_request(raw: String) -> Dictionary:
		var sep := raw.find("\r\n\r\n")
		var head := raw.substr(0, sep) if sep >= 0 else raw
		var body := raw.substr(sep + 4) if sep >= 0 else ""
		var headers := {}
		var lines := head.split("\r\n")
		for i in range(1, lines.size()):
			var colon := lines[i].find(":")
			if colon > 0:
				headers[lines[i].substr(0, colon).strip_edges().to_lower()] = lines[i].substr(colon + 1).strip_edges()
		var parsed: Variant = JSON.parse_string(body) if body.strip_edges().begins_with("{") else {}
		return {headers = headers, body = body, json = parsed if parsed is Dictionary else {}}

	func _process(_delta: float) -> void:
		if srv == null or not srv.is_listening():
			return
		while srv.is_connection_available():
			var peer := srv.take_connection()
			if peer != null:
				_peers.append({peer = peer, buf = PackedByteArray(), content_len = -1, header_end = -1, sent = false})
		var keep: Array[Dictionary] = []
		for entry: Dictionary in _peers:
			var peer: StreamPeerTCP = entry.peer
			peer.poll()
			var st := peer.get_status()
			if st == StreamPeerTCP.STATUS_CONNECTING:
				keep.append(entry)
				continue
			if st != StreamPeerTCP.STATUS_CONNECTED:
				continue
			if bool(entry.sent):
				keep.append(entry)
				continue
			var avail := peer.get_available_bytes()
			if avail > 0:
				var chunk := peer.get_data(avail)
				if int(chunk[0]) == OK:
					var buf: PackedByteArray = entry.buf
					buf.append_array(chunk[1] as PackedByteArray)
					entry.buf = buf
			var text := (entry.buf as PackedByteArray).get_string_from_utf8()
			if int(entry.header_end) < 0:
				var he := text.find("\r\n\r\n")
				if he >= 0:
					entry.header_end = he
					for line: String in text.substr(0, he).split("\r\n"):
						if line.to_lower().begins_with("content-length:"):
							entry.content_len = int(line.get_slice(":", 1).strip_edges())
			var he2 := int(entry.header_end)
			var clen := int(entry.content_len)
			if he2 >= 0 and (clen <= 0 or (entry.buf as PackedByteArray).size() - (he2 + 4) >= clen):
				var req_info := parse_http_request(text)
				received.append(req_info)
				var mode: String = str(server_mode[0])
				var status := "200 OK"
				var body_str := ""
				if mode == "ok":
					body_str = JSON.stringify({choices = [{message = {content = "Two minutes left, and you are 10 W above your best!"}}]})
				elif mode == "ok_de":
					body_str = JSON.stringify({choices = [{message = {content = "Noch zwei Minuten und du liegst 10 W über deinem Bestwert!"}}]})
				elif mode == "review":
					body_str = JSON.stringify({choices = [{message = {content = "{\"review\": \"Strong 30-minute ride at 210 W.\", \"suggestion\": \"Try an easy spin tomorrow.\"}"}}]})
				elif mode == "thinking":
					body_str = JSON.stringify({choices = [{message = {content = "<think>The rider is holding 210 W on a climb.</think>\nKeep driving up that hill!"}}]})
				elif mode == "thinking_review":
					body_str = JSON.stringify({choices = [{message = {content = "<think>Summarizing ride stats.</think>\n{\"review\": \"Great climbing effort.\", \"suggestion\": \"Spin easy tomorrow.\"}"}}]})
				elif mode == "fail_500":
					status = "500 Internal Server Error"
					body_str = "{\"error\": \"boom\"}"
				elif mode == "redirect_302":
					var redir_resp := "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:%d/leaked\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" % srv.get_local_port()
					peer.put_data(redir_resp.to_utf8_buffer())
					entry.sent = true
					keep.append(entry)
					continue
				else:
					body_str = "not valid json"
				var resp := "HTTP/1.1 %s\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [
					status, body_str.to_utf8_buffer().size(), body_str]
				peer.put_data(resp.to_utf8_buffer())
				entry.sent = true
				keep.append(entry)
			else:
				keep.append(entry)
		_peers = keep
