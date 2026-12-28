# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for Phase 1 Microsoft Teams integration:
##   - TeamsLocal protocol builders & tolerant parsers (flat v2.0.0 + JSON-RPC)
##   - Full in-process mock Teams WebSocket server pairing / token / state / action loop
##   - TeamsDbus Linux command builders & state parsers
##   - MeetingCalendar ICS unfolding, RRULE/EXDATE expansion, join-link extraction, HA calendar
##   - Time zones and summer time, moved and cancelled meetings, all-day entries, the next meeting
##   - PhoneMeetApp UI permissions, 2-press Leave confirmation, and typing guard
##   godot --headless --path game -s res://tests/test_meetings.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_teams_local_protocol()
	await _test_mock_teams_websocket_roundtrip()
	_test_teams_dbus_helpers()
	_test_calendar_and_ics()
	_test_calendar_zones()
	_test_calendar_series()
	_test_calendar_entries()
	_test_next_meeting()
	await _test_calendar_switched_off()
	await _test_calendar_answer()
	_test_join_url_formatting()
	_test_phone_meet_ui()
	_test_phone_meet_clock()
	for p: Node in get_root().get_node("Sfx").get_children():
		p.call("stop")
	await create_timer(0.2).timeout
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _test_teams_local_protocol() -> void:
	var act := TeamsLocal.build_action("toggle-mute", {}, 7)
	check("build_action formats Teams v2.0.0 toggle-mute payload",
		str(act.apiVersion) == "2.0.0" and str(act.action) == "toggle-mute"
		and str(act.service) == "toggle-mute" and int(act.requestId) == 7)

	var react := TeamsLocal.build_action("send-reaction", {"type": "applause"}, 9)
	check("build_action embeds reaction parameters",
		str(react.action) == "send-reaction" and str((react.parameters as Dictionary).type) == "applause")

	# Flat Teams v2.0.0 format + tokenRefresh.
	var flat_json := JSON.stringify({
		"tokenRefresh": "paired-secret-xyz",
		"meetingUpdate": {
			"meetingState": {
				"isInMeeting": true, "isMuted": true, "isCameraOn": false,
				"isHandRaised": true, "isSharing": false, "isRecordingOn": true,
			},
			"meetingPermissions": {
				"canToggleMute": true, "canToggleVideo": true, "canToggleHand": true,
				"canLeave": true, "canReact": false, "canToggleBlur": true,
			},
		},
	})
	var m1 := TeamsLocal.parse_message(flat_json)
	check("parse_message decodes flat v2.0.0 state, permissions & tokenRefresh",
		bool(m1.has_state) and str(m1.token) == "paired-secret-xyz"
		and bool((m1.state as Dictionary).in_meeting) and bool((m1.state as Dictionary).muted)
		and bool((m1.state as Dictionary).hand_raised) and bool((m1.state as Dictionary).recording)
		and not bool((m1.permissions as Dictionary).can_react))

	# JSON-RPC 2.0 variant.
	var rpc_json := JSON.stringify({
		"jsonrpc": "2.0",
		"method": "meetingUpdate",
		"params": {
			"meetingState": {"isMeetingActive": true, "isMuted": false, "isVideoOn": true},
			"meetingPermissions": {"canToggleMute": true, "canToggleVideo": true, "canLeave": true, "canRaiseHand": false},
		},
	})
	var m2 := TeamsLocal.parse_message(rpc_json)
	check("parse_message decodes JSON-RPC meetingUpdate variant",
		bool(m2.has_state) and bool((m2.state as Dictionary).in_meeting)
		and not bool((m2.state as Dictionary).muted) and bool((m2.state as Dictionary).video_on)
		and not bool((m2.permissions as Dictionary).can_toggle_hand))


func _test_mock_teams_websocket_roundtrip() -> void:
	var srv := TCPServer.new()
	var port := 0
	for p in range(18910, 18940):
		if srv.listen(p, "127.0.0.1") == OK:
			port = p
			break
	if port == 0:
		check("mock Teams server binds loopback port", false, "no free port")
		return

	var client := TeamsLocal.new()
	client.transient = true
	client.host = "127.0.0.1"
	client.port = port
	client.enabled = true
	get_root().add_child(client)
	client.connect_client()

	var peer: WebSocketPeer = null
	var received_actions: Array[String] = []
	var sent_initial := false
	var sent_unmute := false

	for _tick in 90:
		if peer == null and srv.is_connection_available():
			var tcp := srv.take_connection()
			peer = WebSocketPeer.new()
			peer.accept_stream(tcp)
		if peer != null:
			peer.poll()
			if peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
				if not sent_initial:
					sent_initial = true
					peer.send_text(JSON.stringify({
						"tokenRefresh": "mock-token-2026",
						"meetingUpdate": {
							"meetingState": {"isInMeeting": true, "isMuted": true, "isVideoOn": false},
							"meetingPermissions": {"canToggleMute": true, "canToggleVideo": true, "canLeave": true, "canReact": true},
						},
					}))
				while peer.get_available_packet_count() > 0:
					var raw := peer.get_packet().get_string_from_utf8()
					var parsed: Variant = JSON.parse_string(raw)
					if parsed is Dictionary:
						var act := str((parsed as Dictionary).get("action", ""))
						received_actions.append(act)
						if act == "toggle-mute" and not sent_unmute:
							sent_unmute = true
							peer.send_text(JSON.stringify({
								"meetingUpdate": {
									"meetingState": {"isInMeeting": true, "isMuted": false, "isVideoOn": false},
									"meetingPermissions": {"canToggleMute": true, "canToggleVideo": true, "canLeave": true, "canReact": true},
								},
							}))
		if client.connected and client.token == "mock-token-2026" and received_actions.has("query-state") and not received_actions.has("toggle-mute"):
			client.toggle_mute()
		if sent_unmute and not bool(client.state.get("muted", true)):
			break
		await process_frame

	check("mock Teams WebSocket completes pairing token, query-state & toggle-mute roundtrip",
		client.connected and client.token == "mock-token-2026"
		and bool(client.state.get("in_meeting", false))
		and not bool(client.state.get("muted", true))
		and received_actions.has("query-state") and received_actions.has("toggle-mute"),
		"connected=%s tok=%s actions=%s" % [str(client.connected), client.token, str(received_actions)])

	client.disconnect_client()
	client.queue_free()
	if peer != null:
		peer.close()
	srv.stop()


func _test_teams_dbus_helpers() -> void:
	var args := TeamsDbus.build_call_args("ToggleMute")
	check("TeamsDbus builds gdbus session call arguments",
		args.size() == 8 and args[0] == "call" and args[1] == "--session"
		and args[7].ends_with(".ToggleMute"))

	var bus := TeamsDbus.detect_bus_name("(['org.freedesktop.DBus', 'com.github.IsmaelMartinez.teams_for_linux'],)")
	check("TeamsDbus detects teams-for-linux bus name", bus == "com.github.IsmaelMartinez.teams_for_linux")

	var st1 := TeamsDbus.parse_state_output("('{\"isInCall\":true,\"isMuted\":true,\"isVideoOn\":false,\"isHandRaised\":true}',)")
	check("TeamsDbus parses JSON state tuple",
		bool(st1.get("in_meeting", false)) and bool(st1.get("muted", false))
		and not bool(st1.get("video_on", true)) and bool(st1.get("hand_raised", false)))

	var st2 := TeamsDbus.parse_state_output("({'isInCall': <true>, 'isMuted': <false>, 'isSharing': <true>},)")
	check("TeamsDbus parses GVariant dict output",
		bool(st2.get("in_meeting", false)) and not bool(st2.get("muted", true)) and bool(st2.get("sharing", false)))


func _test_calendar_and_ics() -> void:
	var u1 := MeetingCalendar.extract_join_url("Join here: <https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc/0?context=%7b%7d> thanks!")
	check("extract_join_url extracts Teams meetup-join link cleanly",
		u1 == "https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc/0?context=%7b%7d", u1)

	var u2 := MeetingCalendar.extract_join_url("Quick call https://teams.live.com/meet/9321234567890.")
	check("extract_join_url extracts teams.live.com/meet link without trailing period",
		u2 == "https://teams.live.com/meet/9321234567890", u2)

	# RFC 5545 folded ICS with WEEKLY BYDAY RRULE + EXDATE + X-MICROSOFT-SKYPETEAMSMEETINGURL.
	var ics := "BEGIN:VCALENDAR\r\n" \
		+ "BEGIN:VEVENT\r\n" \
		+ "UID:standup-1\r\n" \
		+ "SUMMARY:Daily Stand-up\r\n" \
		+ "DTSTART:20261207T090000Z\r\n" \
		+ "DTEND:20261207T093000Z\r\n" \
		+ "RRULE:FREQ=WEEKLY;BYDAY=MO,WE,FR\r\n" \
		+ "EXDATE:20261209T090000Z\r\n" \
		+ "X-MICROSOFT-SKYPETEAMSMEETINGURL:https://teams.microsoft.com/l/meetup-\r\n" \
		+ " join/folded-id\r\n" \
		+ "END:VEVENT\r\n" \
		+ "END:VCALENDAR\r\n"
	var w_start := int(Time.get_unix_time_from_datetime_string("2026-12-07T00:00:00"))
	var w_end := int(Time.get_unix_time_from_datetime_string("2026-12-12T00:00:00"))
	var parsed := MeetingCalendar.parse_ics(ics, w_start, w_end)
	# Mon Dec 7 (included), Wed Dec 9 (excluded by EXDATE), Fri Dec 11 (included) => 2 occurrences.
	check("parse_ics unfolds lines, expands WEEKLY BYDAY & honors EXDATE",
		parsed.size() == 2 and str(parsed[0].title) == "Daily Stand-up"
		and str(parsed[0].join_url) == "https://teams.microsoft.com/l/meetup-join/folded-id",
		"count=%d url=%s" % [parsed.size(), str(parsed[0].join_url) if not parsed.is_empty() else ""])

	var now_u := int(Time.get_unix_time_from_datetime_string("2026-12-12T10:00:00"))
	var ha_raw := [
		{
			"summary": "Past Sync",
			"start": {"dateTime": "2026-12-12T08:00:00Z"},
			"end": {"dateTime": "2026-12-12T08:30:00Z"},
			"description": "",
		},
		{
			"summary": "Sprint Demo",
			"start": {"dateTime": "2026-12-12T10:15:00Z"},
			"end": {"dateTime": "2026-12-12T11:00:00Z"},
			"description": "Join at https://teams.microsoft.com/meet/sprint99",
		},
	]
	var ha_items := MeetingCalendar.normalize_ha_events(ha_raw, now_u)
	var nxt := MeetingCalendar.next_meeting(ha_items, now_u)
	check("normalize_ha_events drops past events & next_meeting selects upcoming",
		ha_items.size() == 1 and str(nxt.get("title", "")) == "Sprint Demo"
		and str(nxt.get("join_url", "")) == "https://teams.microsoft.com/meet/sprint99")


const BERLIN := "BEGIN:VTIMEZONE\nTZID:%s\n" \
	+ "BEGIN:STANDARD\nDTSTART:16010101T030000\nTZOFFSETFROM:+0200\nTZOFFSETTO:+0100\nRRULE:FREQ=YEARLY;INTERVAL=1;BYDAY=-1SU;BYMONTH=10\nEND:STANDARD\n" \
	+ "BEGIN:DAYLIGHT\nDTSTART:16010101T020000\nTZOFFSETFROM:+0100\nTZOFFSETTO:+0200\nRRULE:FREQ=YEARLY;INTERVAL=1;BYDAY=-1SU;BYMONTH=3\nEND:DAYLIGHT\nEND:VTIMEZONE\n"
const NEW_YORK := "BEGIN:VTIMEZONE\nTZID:America/New_York\n" \
	+ "BEGIN:DAYLIGHT\nTZOFFSETFROM:-0500\nTZOFFSETTO:-0400\nDTSTART:20070311T020000\nRRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=2SU\nEND:DAYLIGHT\n" \
	+ "BEGIN:STANDARD\nTZOFFSETFROM:-0400\nTZOFFSETTO:-0500\nDTSTART:20071104T020000\nRRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=1SU\nEND:STANDARD\nEND:VTIMEZONE\n"


func _unix(iso: String) -> int:
	return int(Time.get_unix_time_from_datetime_string(iso))


## The meetings of a calendar with these lines between two days, on a computer in Berlin in
## summer: "07-15 08:00+30 Title" with the start in UTC and the minutes it takes.
func _read(lines: String, from: String, to: String) -> String:
	var ics := "BEGIN:VCALENDAR\n" + lines.replace("[", "BEGIN:VEVENT\n").replace("]", "\nEND:VEVENT\n") + "END:VCALENDAR\n"
	var items := MeetingCalendar.parse_ics(ics, _unix(from + "T00:00:00"), _unix(to + "T00:00:00"), 7200)
	return ", ".join(items.map(func(m: Dictionary) -> String:
		return "%s+%d %s" % [Time.get_datetime_string_from_unix_time(m.start_unix, true).substr(5, 11), (int(m.end_unix) - int(m.start_unix)) / 60, m.title]))


func _same(name: String, got: String, want: String) -> void:
	check("calendar: " + name, got == want, "" if got == want else "got '%s', not '%s'" % [got, want])


func _test_calendar_zones() -> void:
	var tz := "W. Europe Standard Time"
	var at_ten := "[SUMMARY:A\nDTSTART;TZID=%s:%sT100000\nDTEND;TZID=%s:%sT103000]"
	_same("ten o'clock in Berlin, summer", _read(BERLIN % tz + at_ten % [tz, "20260715", tz, "20260715"], "2026-07-15", "2026-07-16"), "07-15 08:00+30 A")
	_same("ten o'clock in Berlin, winter", _read(BERLIN % tz + at_ten % [tz, "20260115", tz, "20260115"], "2026-01-15", "2026-01-16"), "01-15 09:00+30 A")
	# America changes its clocks two weeks earlier.
	_same("ten o'clock in New York, March", _read(NEW_YORK + at_ten % ["America/New_York", "20260316", "America/New_York", "20260316"], "2026-03-16", "2026-03-17"), "03-16 14:00+30 A")
	var quoted := "(UTC+01:00) Amsterdam, Berlin"
	_same("a zone whose name has a colon", _read(BERLIN % quoted + at_ten % ['"%s"' % quoted, "20260715", '"%s"' % quoted, "20260715"], "2026-07-15", "2026-07-16"), "07-15 08:00+30 A")
	_same("a series stays at ten when the clocks change", _read(BERLIN % tz + "[SUMMARY:A\nDTSTART;TZID=%s:20260107T100000\nDURATION:PT30M\nRRULE:FREQ=WEEKLY]" % tz, "2026-03-25", "2026-04-02"),
		"03-25 09:00+30 A, 04-01 08:00+30 A")
	_same("no zone: the clock of the computer", _read("[SUMMARY:A\nDTSTART:20260715T100000\nDTEND:20260715T103000]", "2026-07-15", "2026-07-16"), "07-15 08:00+30 A")
	_same("a whole day starts at midnight here", _read("[SUMMARY:A\nDTSTART;VALUE=DATE:20260715\nDTEND;VALUE=DATE:20260716]", "2026-07-15", "2026-07-16"), "07-14 22:00+1440 A")

	var ha := MeetingCalendar.normalize_ha_events([{summary = "A", uid = "a", start = {dateTime = "2026-07-15T10:00:00+02:00"}, end = {dateTime = "2026-07-15T10:30:00+02:00"}}], _unix("2026-07-15T00:00:00"), 7200)
	check("meetings show the hour of the computer's clock", ha[0].start_hm == "10:00" and ha[0].end_hm == "10:30", "%s to %s" % [ha[0].start_hm, ha[0].end_hm])
	var now := Time.get_datetime_dict_from_system()
	var shown := MeetingCalendar.fmt_hm(int(Time.get_unix_time_from_system()))
	check("a meeting that starts now shows what the clock shows", shown == "%02d:%02d" % [now.hour, now.minute], shown)
	var noon := _unix("2026-07-15T12:00:00")
	check("an automation shows when it ran on that clock", RidePhone._format_ha_time("2026-07-15T08:00:12.345678+00:00", noon, 7200) == "10:00")
	check("and the day if it was not today", RidePhone._format_ha_time("2026-07-13T22:30:00+00:00", noon, 7200) == "14.07. 00:30")
	check("and nothing if it never ran", RidePhone._format_ha_time("", noon, 7200) == "")


func _test_calendar_series() -> void:
	var weekly := "[UID:s\nSUMMARY:S\nDTSTART:20260701T100000Z\nDTEND:20260701T103000Z\nRRULE:FREQ=WEEKLY%s]"
	_same("a moved meeting is only at its new time", _read(weekly % "" + "[UID:s\nRECURRENCE-ID:20260715T100000Z\nSUMMARY:Moved\nDTSTART:20260715T150000Z\nDTEND:20260715T153000Z]", "2026-07-14", "2026-07-23"),
		"07-15 15:00+30 Moved, 07-22 10:00+30 S")
	_same("one of a series is cancelled", _read("[UID:s\nRECURRENCE-ID:20260715T100000Z\nSTATUS:CANCELLED\nSUMMARY:S\nDTSTART:20260715T100000Z]" + weekly % "", "2026-07-14", "2026-07-23"), "07-22 10:00+30 S")
	_same("a day left out", _read(weekly % "\nEXDATE;VALUE=DATE:20260715", "2026-07-14", "2026-07-23"), "07-22 10:00+30 S")
	_same("a series up to and including a day", _read(weekly % ";UNTIL=20260715", "2026-07-14", "2026-07-30"), "07-15 10:00+30 S")
	_same("a series of three", _read(weekly % ";COUNT=3", "2026-07-01", "2026-08-30"), "07-01 10:00+30 S, 07-08 10:00+30 S, 07-15 10:00+30 S")
	var rule := "[SUMMARY:S\nDTSTART:%s\nDURATION:PT1H\nRRULE:%s]"
	_same("every working day", _read(rule % ["20260701T100000Z", "FREQ=DAILY;BYDAY=MO,TU,WE,TH,FR"], "2026-07-17", "2026-07-22"), "07-17 10:00+60 S, 07-20 10:00+60 S, 07-21 10:00+60 S")
	_same("every second Tuesday of a month", _read(rule % ["20250114T100000Z", "FREQ=MONTHLY;BYDAY=2TU"], "2026-07-01", "2026-09-01"), "07-14 10:00+60 S, 08-11 10:00+60 S")
	_same("the last working day of a month", _read(rule % ["20250131T100000Z", "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1"], "2026-05-01", "2026-07-01"), "05-29 10:00+60 S, 06-30 10:00+60 S")
	_same("the 31st, where there is one", _read(rule % ["20260131T100000Z", "FREQ=MONTHLY"], "2026-02-01", "2026-05-31"), "03-31 10:00+60 S")
	_same("a birthday", _read("[SUMMARY:B\nDTSTART;VALUE=DATE:19800716\nRRULE:FREQ=YEARLY]", "2026-07-15", "2026-07-17"), "07-15 22:00+1440 B")


func _test_calendar_entries() -> void:
	_same("a cancelled meeting", _read("[SUMMARY:A\nSTATUS:CANCELLED\nDTSTART:20260715T100000Z]", "2026-07-15", "2026-07-16"), "")
	_same("a length instead of an end", _read("[SUMMARY:A\nDTSTART:20260715T100000Z\nDURATION:P0DT1H30M0S]", "2026-07-15", "2026-07-16"), "07-15 10:00+90 A")
	var ics := "BEGIN:VEVENT\nSUMMARY:A\nDTSTART:20260715T100000Z\nDESCRIPTION:Join https://teams.microsoft.com/l/meetup-join/abc\n" \
		+ "BEGIN:VALARM\nDESCRIPTION:This is an event reminder\nTRIGGER:-PT10M\nEND:VALARM\nEND:VEVENT\n"
	var items := MeetingCalendar.parse_ics(ics, _unix("2026-07-15T00:00:00"), _unix("2026-07-16T00:00:00"))
	check("an alarm in a meeting does not replace its link", items[0].join_url == "https://teams.microsoft.com/l/meetup-join/abc", str(items[0].join_url))


func _test_next_meeting() -> void:
	var now := _unix("2026-07-15T09:00:00")
	var entry := func(id: String, from: int, to: int, all_day := false) -> Dictionary:
		return {id = id, title = id, start_unix = now + from * 60, end_unix = now + to * 60, all_day = all_day}
	var day: Array[Dictionary] = [entry.call("holiday", -540, 900, true), entry.call("long", -60, 60), entry.call("short", -10, 5), entry.call("review", 20, 50), entry.call("talk", 20, 50)]
	var at := func(minute: int) -> String: return str(MeetingCalendar.next_meeting(day, now + minute * 60).get("id", "none"))
	var shown := " ".join([at.call(-100), at.call(-30), at.call(0), at.call(6), at.call(12), at.call(40), at.call(70), at.call(1000)])
	check("the next meeting: running ones, those about to start, whole days last", shown == "long long short long review talk holiday none", shown)
	var told := {}
	var announced: Array[String] = []
	for k in 4 * 60:      # every 15 seconds, two minutes ahead
		var m := MeetingCalendar.starting_soon(day, now - 1800 + k * 15, 120, told)
		if not m.is_empty():
			told[m.id] = true
			announced.append("%s %d" % [m.id, (int(m.start_unix) - (now - 1800 + k * 15)) / 15])
	check("each meeting is announced once, also while another one runs", ", ".join(announced) == "short 8, review 8, talk 7", ", ".join(announced))
	var daily: Array = []
	for d in [15, 16]:
		daily.append({summary = "Stand-up", uid = "same", start = {dateTime = "2026-07-%dT10:00:00Z" % d}, end = {dateTime = "2026-07-%dT10:15:00Z" % d}})
	var two := MeetingCalendar.normalize_ha_events(daily, now)
	check("two meetings of a series are two", two.size() == 2 and two[0].id != two[1].id)


func _test_calendar_switched_off() -> void:
	var cal := MeetingCalendar.new()
	get_root().add_child(cal)
	cal.configure(MeetingCalendar.SOURCE_HA, "calendar.work", "", 12, null)
	cal.meetings = MeetingCalendar.normalize_ha_events([{summary = "A", start = {dateTime = "2026-07-15T10:00:00Z"}}], 0)
	cal.configure(MeetingCalendar.SOURCE_HA, "calendar.work", "", 12, null)
	check("the meetings stay when nothing was changed", cal.meetings.size() == 1)
	cal.configure(MeetingCalendar.SOURCE_NONE, "", "", 12, null)
	check("a calendar that is switched off takes its meetings along", cal.meetings.is_empty())

	# A calendar that answers after another one was chosen.
	var srv := TCPServer.new()
	var port := 18941
	while srv.listen(port, "127.0.0.1") != OK and port < 18970:
		port += 1
	var soon := Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system()) + 3600).replace("-", "").replace(":", "") + "Z"
	var ics := "BEGIN:VCALENDAR\nBEGIN:VEVENT\nSUMMARY:A\nDTSTART:%s\nEND:VEVENT\nEND:VCALENDAR\n" % soon
	var found: Array[int] = []
	for change in [false, true]:
		cal.configure(MeetingCalendar.SOURCE_ICS, "", "http://127.0.0.1:%d/a.ics" % port, 12, null)
		cal.refresh()
		var peer: StreamPeerTCP = null
		for k in 300:
			if peer == null and srv.is_connection_available():
				peer = srv.take_connection()
				if change:
					cal.configure(MeetingCalendar.SOURCE_NONE, "", "", 12, null)
				peer.put_data(("HTTP/1.1 200 OK\r\nContent-Type: text/calendar\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [ics.length(), ics]).to_utf8_buffer())
			if peer != null and not cal._busy:
				break
			await create_timer(0.01).timeout
		found.append(cal.meetings.size())
	check("a calendar is read, and not any more when it answers too late", found == [1, 0], str(found))
	srv.stop()
	cal.queue_free()


## The line in the settings tells what came of "Sync now".
func _test_calendar_answer() -> void:
	var srv := TCPServer.new()
	var port := 18971
	while srv.listen(port, "127.0.0.1") != OK and port < 18999:
		port += 1
	var soon := Time.get_datetime_string_from_unix_time(int(Time.get_unix_time_from_system()) + 3600).replace("-", "").replace(":", "") + "Z"
	var cal := MeetingCalendar.new()
	get_root().add_child(cal)
	cal.configure(MeetingCalendar.SOURCE_ICS, "", "", 12, null)
	var page: Object = (load("res://scripts/ui/screens/settings_screen.gd") as GDScript).new()
	var line: Label = page._calendar_status(cal)
	get_root().add_child(line)
	for i in 100:
		cal._process(0.1)
	check("Sync now: nothing is said before there is an address", not line.visible, line.text)
	for c: Array in [
			["a calendar", 200, "BEGIN:VCALENDAR\nBEGIN:VEVENT\nSUMMARY:A\nDTSTART:%s\nEND:VEVENT\nEND:VCALENDAR\n" % soon, "● " + tr("MEET_CAL_FOUND") % [12, 1]],
			["an empty calendar", 200, "BEGIN:VCALENDAR\nEND:VCALENDAR\n", "● " + tr("MEET_CAL_FOUND") % [12, 0]],
			["a web page", 200, "<html>My calendar</html>", "● " + tr("MEET_ERR_BAD_ICS")],
			["an address that doesn't exist", 404, "Not here", "● " + tr("MEET_ERR_NETWORK")]]:
		cal.configure(MeetingCalendar.SOURCE_ICS, "", "http://127.0.0.1:%d/%s" % [port, str(c[0]).uri_encode()], 12, null)
		var quiet := not line.visible      # nothing left from the calendar before
		cal.refresh()
		var reading := line.visible and tr("MEET_CAL_READING") in line.text
		var peer: StreamPeerTCP = null
		for k in 300:
			if peer == null and srv.is_connection_available():
				peer = srv.take_connection()
				peer.put_data(("HTTP/1.1 %d OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [c[1], c[2].length(), c[2]]).to_utf8_buffer())
			if peer != null and not cal.is_reading():
				break
			await create_timer(0.01).timeout
		check("Sync now: %s" % c[0], quiet and reading and line.visible and line.text == c[3], line.text)
	cal.configure(MeetingCalendar.SOURCE_ICS, "", "my calendar", 12, null)
	cal.refresh()
	check("Sync now: no address", line.text == "● " + tr("MEET_ERR_BAD_ICS"), line.text)
	var phone := PhoneMeetApp.new()
	phone.cal = cal
	get_root().add_child(phone)
	phone.rebuild()
	var said := phone.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	check("Meetings: the phone says why there are none", tr("MEET_ERR_BAD_ICS") in said and tr("MEET_NO_UPCOMING") not in said, str(said))
	phone.free()
	cal.configure(MeetingCalendar.SOURCE_HA, "calendar.work", "", 12, HaApi.new())
	cal.refresh()
	check("Sync now: Home Assistant is not set up", line.text == "● " + tr("HA_ERR_NO_URL"), line.text)
	srv.stop()
	line.free()
	cal.refresh()      # the page is closed
	page.free()
	cal.ha_api.free()
	cal.queue_free()


func _test_join_url_formatting() -> void:
	var raw := "https://teams.microsoft.com/l/meetup-join/abc123"
	check("format_join_url rewrites meetup-join to msteams: on Windows desktop",
		MeetingControl.format_join_url(raw, true, "Windows") == "msteams:/l/meetup-join/abc123")
	check("format_join_url preserves https on Linux or browser mode",
		MeetingControl.format_join_url(raw, true, "Linux") == raw
		and MeetingControl.format_join_url(raw, false, "Windows") == raw)


func _test_phone_meet_ui() -> void:
	var mc := MeetingControl.new()
	mc.transient = true
	get_root().add_child(mc)
	var cal := MeetingCalendar.new()
	get_root().add_child(cal)
	var phone := RidePhone.new()
	get_root().add_child(phone)
	phone.bind_meetings(mc, cal)
	phone.open_phone()
	phone.select_app(2)
	phone.enable_demo_mode(false)
	check("phone switches to Meet app & loads demo upcoming meetings",
		phone._app == 2 and phone._meet_view != null and phone._meet_view.demo_meetings.size() == 3)

	# Enter active demo meeting & verify permissions + 2-press Leave confirmation.
	mc.set_demo_meeting(true, true, false, false)
	mc.permissions.can_react = false
	phone._on_meet_changed()
	check("in-meeting view shows armed Leave button requiring two presses",
		phone._meet_view != null and phone._meet_view._leave_btn != null and not phone._meet_view._leave_armed)

	phone._meet_view._on_leave_pressed()
	check("first Leave press arms confirmation without leaving call",
		phone._meet_view._leave_armed and bool(mc.state.in_meeting))

	phone._meet_view._on_leave_pressed()
	check("second Leave press leaves the call",
		not bool(mc.state.in_meeting))

	phone.close_phone()
	phone.queue_free()
	cal.queue_free()
	mc.queue_free()


func _test_phone_meet_clock() -> void:
	var now := int(Time.get_unix_time_from_system())
	var cal := MeetingCalendar.new()
	cal.meetings = [
		{id = "day", title = "Holiday", start_unix = now - 30000, end_unix = now + 50000, start_hm = "00:00", end_hm = "00:00", all_day = true},
		{id = "a", title = "First", start_unix = now + 299, end_unix = now + 900, start_hm = "10:00", end_hm = "10:10"},
		{id = "b", title = "Second", start_unix = now + 1799, end_unix = now + 3600, start_hm = "10:25", end_hm = "10:55"}]
	var page := PhoneMeetApp.new()
	page.cal = cal
	page.set_process(false)
	get_root().add_child(page)
	page.rebuild()
	var texts := func() -> String:
		return " | ".join(page.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text))
	check("Meetings: the next one is on the card, whole days are in the list", page._next_id == "a" and tr("MEET_ALL_DAY") in texts.call() and "00:00" not in texts.call(), texts.call())
	var before := page._next_lbl.text
	cal.meetings[1].start_unix = now - 5
	page._follow_clock()
	check("Meetings: the countdown goes on", page._next_lbl.text != before and tr("MEET_NOW") in page._next_lbl.text, "%s, then %s" % [before, page._next_lbl.text])
	cal.meetings[1].end_unix = now - 1
	page._follow_clock()
	check("Meetings: the next one takes over", page._next_id == "b" and "First" not in texts.call(), texts.call())
	page.queue_free()
	cal.free()
