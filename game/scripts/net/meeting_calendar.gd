# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name MeetingCalendar
extends Node
## Fetches upcoming meetings from a Home Assistant calendar entity (primary)
## or an Outlook/CalDAV ICS URL (fallback), extracting Microsoft Teams join links.

signal meetings_updated(items: Array)
signal status_changed        # status_text() says something else

const SOURCE_NONE := "none"
const SOURCE_HA := "ha"
const SOURCE_ICS := "ics"
const POLL_INTERVAL := 300.0
const TIMEOUT := 12.0

var source := SOURCE_NONE
var ha_entity_id := ""
var ics_url := ""
var lookahead_hours := 12
var ha_api: HaApi

var meetings: Array[Dictionary] = []
var last_error := ""
var _poll_t := 0.0
var _busy := false
var _changes := 0       # how often another calendar was chosen
var _answered := false  # the chosen one could be read


func _process(delta: float) -> void:
	if _busy or {SOURCE_HA: ha_entity_id, SOURCE_ICS: ics_url}.get(source, "") == "":
		return
	_poll_t -= delta
	if _poll_t <= 0.0:
		refresh()


func configure(src: String, entity_id: String, url: String, hours: int, api_node: HaApi) -> void:
	var before := [source, ha_entity_id, ics_url]
	source = src if src in [SOURCE_NONE, SOURCE_HA, SOURCE_ICS] else SOURCE_NONE
	ha_entity_id = entity_id.strip_edges()
	ics_url = url.strip_edges()
	lookahead_hours = clampi(hours, 1, 72)
	ha_api = api_node
	_poll_t = 1.0
	if before != [source, ha_entity_id, ics_url]:
		_changes += 1
		_answered = false
		last_error = ""
		meetings = []
		meetings_updated.emit(meetings)
		status_changed.emit()


func fetch_ha_calendar_entities() -> Dictionary:
	if ha_api == null or not ha_api.is_configured():
		return {ok = false, items = [], error = tr("HA_ERR_NO_URL")}
	var r := await ha_api._call(HTTPClient.METHOD_GET, "/api/calendars")
	if not bool(r.ok):
		return {ok = false, items = [], error = str(r.error)}
	var out: Array[Dictionary] = []
	if r.body is Array:
		for it: Variant in (r.body as Array):
			if it is Dictionary:
				var d: Dictionary = it
				var eid := str(d.get("entity_id", ""))
				if eid != "":
					out.append({entity_id = eid, name = str(d.get("name", eid))})
	return {ok = true, items = out, error = ""}


## Reads the calendar now. While it is being read already, that goes on.
func refresh() -> Dictionary:
	if _busy:
		return {ok = true, items = meetings, error = ""}
	_poll_t = POLL_INTERVAL
	var now_u := int(Time.get_unix_time_from_system())
	var end_u := now_u + lookahead_hours * 3600
	var asked := _changes
	var found: Array[Dictionary] = []
	var error := ""
	_busy = true
	status_changed.emit()
	if source == SOURCE_HA:
		error = await _read_ha(now_u, end_u, found)
	elif source == SOURCE_ICS:
		error = await _read_ics(now_u, end_u, found)
	_busy = false
	if asked == _changes:     # otherwise it is another calendar by now
		last_error = error
		if error == "":
			_answered = source != SOURCE_NONE
			meetings = found
			meetings_updated.emit(meetings)
	else:
		error = ""
	status_changed.emit()
	return {ok = error == "", items = meetings, error = error}


func is_reading() -> bool:
	return _busy


## For the settings: how much there is in the calendar, or why it can't be read.
func status_text() -> String:
	if _busy:
		return tr("MEET_CAL_READING")
	if last_error != "":
		return last_error
	return tr("MEET_CAL_FOUND") % [lookahead_hours, meetings.size()] if _answered else ""


## Fills `found`. Returns "", or what went wrong.
func _read_ha(now_u: int, end_u: int, found: Array[Dictionary]) -> String:
	if ha_api == null or ha_entity_id == "":
		return tr("MEET_CAL_NOT_CONFIGURED")
	var s_iso := _unix_to_iso_utc(now_u - 1800)
	var e_iso := _unix_to_iso_utc(end_u)
	var path := "/api/calendars/%s?start=%s&end=%s" % [ha_entity_id.uri_encode(), s_iso.uri_encode(), e_iso.uri_encode()]
	var r := await ha_api._call(HTTPClient.METHOD_GET, path)
	if not bool(r.ok):
		return str(r.error)
	found.assign(normalize_ha_events(r.body, now_u))
	return ""


func _read_ics(now_u: int, end_u: int, found: Array[Dictionary]) -> String:
	if not (ics_url.begins_with("https://") or ics_url.begins_with("http://")):
		return tr("MEET_ERR_BAD_ICS")
	var req := HTTPRequest.new()
	req.timeout = TIMEOUT
	add_child(req)
	var res: Array = []
	if req.request(ics_url, PackedStringArray(["Accept: text/calendar, */*"]), HTTPClient.METHOD_GET) == OK:
		res = await req.request_completed
	req.queue_free()
	if res.is_empty() or int(res[0]) != HTTPRequest.RESULT_SUCCESS or int(res[1]) < 200 or int(res[1]) >= 300:
		return tr("MEET_ERR_NETWORK")
	# Not in the main thread: a calendar with some thousand entries takes a tenth of a second.
	var body: PackedByteArray = res[3]
	var local := local_offset()
	var is_calendar := [false]      # Outlook has a second link next to it, to a web page
	var task := WorkerThreadPool.add_task(func() -> void:
		var text := body.get_string_from_utf8()
		is_calendar[0] = "BEGIN:VCALENDAR" in text
		found.assign(parse_ics(text, now_u - 1800, end_u, local)))
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	return "" if is_calendar[0] else tr("MEET_ERR_BAD_ICS")


# --- Pure Calendar & ICS Helpers (unit-tested) ---------------------------------
#
# Meetings have UTC unix seconds. "Clock" seconds are counted the same way, but are what a
# clock in the time zone of the meeting shows. A series repeats in clock seconds, so that a
# meeting at ten stays at ten in summer.

const DAY := 86400
const WEEKDAYS: Array[String] = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
const NEVER := -(1 << 62)

static func _unix_to_iso_utc(u: int) -> String:
	return Time.get_datetime_string_from_unix_time(u, false) + "Z"


## How far the clock of this computer is ahead of UTC now, in seconds.
static func local_offset() -> int:
	return int(Time.get_time_zone_from_system().get("bias", 0)) * 60


## Hours and minutes on a clock that is `offset` seconds ahead of UTC.
static func fmt_hm(u: int, offset := local_offset()) -> String:
	var dt := Time.get_datetime_dict_from_unix_time(u + offset)
	return "%02d:%02d" % [int(dt.hour), int(dt.minute)]


## Extracts a Microsoft Teams join link from arbitrary meeting text/location/description.
static func extract_join_url(text: String) -> String:
	if text == "":
		return ""
	var cleaned := text.replace("\\n", "\n").replace("\\,", ",").replace("\\;", ";")
	var re := RegEx.new()
	re.compile("https://(?:teams\\.microsoft\\.com/(?:l/meetup-join|meet)/|teams\\.live\\.com/meet/)[^\\s<>\"'\\)\\]]+")
	var m := re.search(cleaned)
	if m == null:
		return ""
	return m.get_string(0).trim_suffix(".").trim_suffix(",")


static func normalize_ha_events(raw: Variant, now_unix: int, local := local_offset()) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not (raw is Array):
		return out
	for it: Variant in (raw as Array):
		if not (it is Dictionary):
			continue
		var d: Dictionary = it
		var st_d: Dictionary = d.get("start", {}) if d.get("start") is Dictionary else {}
		var en_d: Dictionary = d.get("end", {}) if d.get("end") is Dictionary else {}
		var all_day := st_d.has("date") and not st_d.has("dateTime")
		var s_str := str(st_d.get("dateTime", st_d.get("date", "")))
		var e_str := str(en_d.get("dateTime", en_d.get("date", "")))
		var s_u := parse_iso_unix(s_str, local)
		var e_u := parse_iso_unix(e_str, local)
		if s_u <= 0:
			continue
		if e_u <= s_u:
			e_u = s_u + (86400 if all_day else 1800)
		if e_u < now_unix - 60:
			continue
		var desc := str(d.get("description", ""))
		var loc := str(d.get("location", ""))
		var jurl := extract_join_url(loc)
		if jurl == "":
			jurl = extract_join_url(desc)
		out.append({
			id = "%s_%d" % [str(d.get("uid", d.get("summary", ""))), s_u],
			title = str(d.get("summary", "Meeting")),
			start_unix = s_u,
			end_unix = e_u,
			start_hm = fmt_hm(s_u, local),
			end_hm = fmt_hm(e_u, local),
			join_url = jurl,
			location = loc,
			all_day = all_day,
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.start_unix) < int(b.start_unix))
	return out


## Parses ISO-8601 date or datetime (`YYYY-MM-DD`, `YYYY-MM-DDTHH:MM:SSZ`, or
## `YYYY-MM-DDTHH:MM:SS+02:00`) into UTC unix seconds. A day starts at midnight on a clock
## that is `local` seconds ahead of UTC.
static func parse_iso_unix(iso: String, local := 0) -> int:
	var s := iso.strip_edges()
	if s.length() < 10:
		return 0
	if s.length() == 10:
		return int(Time.get_unix_time_from_datetime_string(s + "T00:00:00")) - local
	var tz_off := 0
	var core := s
	if core.ends_with("Z"):
		core = core.left(core.length() - 1)
	else:
		var t_pos := core.find("T")
		if t_pos > 0:
			var tail := core.substr(t_pos)
			var sign_i := tail.rfind("+")
			if sign_i < 0:
				sign_i = tail.rfind("-")
			if sign_i > 0:
				var tz := tail.substr(sign_i)
				core = core.left(t_pos + sign_i)
				var sgn := 1 if tz.begins_with("+") else -1
				var digits := tz.substr(1).replace(":", "")
				if digits.length() >= 4:
					tz_off = sgn * (int(digits.substr(0, 2)) * 3600 + int(digits.substr(2, 2)) * 60)
	if core.contains("."):
		core = core.get_slice(".", 0)
	var base := int(Time.get_unix_time_from_datetime_string(core))
	return base - tz_off if base > 0 else 0


## RFC 5545 line unfolding: lines starting with a single space or tab continue
## the previous line.
static func unfold_ics(raw: String) -> PackedStringArray:
	return raw.replace("\r\n", "\n").replace("\r", "\n").replace("\n ", "").replace("\n\t", "").split("\n", false)


## Parses RFC 5545 VEVENT blocks into meetings overlapping [window_start, window_end]: time
## zones, all-day dates, DURATION, RRULE by day, week, month and year, EXDATE, and single
## meetings of a series that were moved or cancelled. Times without a zone are taken as the
## clock of this computer, `local` seconds ahead of UTC.
static func parse_ics(raw: String, window_start: int, window_end: int, local := local_offset()) -> Array[Dictionary]:
	var utc := [{start = NEVER, from = 0, to = 0, rule = {}, dates = []}]
	var zones := {"": [{start = NEVER, from = local, to = local, rule = {}, dates = []}], "UTC": utc, "Etc/UTC": utc, "GMT": utc}
	var events: Array[Dictionary] = []
	var replaced := {}      # UID -> times of its series that have an event of their own
	var blocks: Array[String] = [""]
	var zone := []
	var zone_name := ""
	var ev := {}
	for line: String in unfold_ics(raw):
		var colon := _value_colon(line)
		if colon < 0:
			continue
		var head := line.left(colon)
		var key := head.get_slice(";", 0).to_upper()
		var val := line.substr(colon + 1)
		if key == "BEGIN":
			blocks.append(val.strip_edges().to_upper())
			match blocks[-1]:
				"VTIMEZONE": zone = []
				"STANDARD", "DAYLIGHT": zone.append({start = NEVER, from = 0, to = 0, rule = {}, dates = []})
				"VEVENT": ev = {uid = "", summary = "", location = "", desc = "", teams_url = "", status = "", rrule = "", length = 0, start = ["", ""], end = ["", ""], left_out = []}
		elif key == "END":
			match blocks[-1]:
				"VTIMEZONE": zones[zone_name] = zone
				"VEVENT": events.append(ev)
			if blocks.size() > 1:
				blocks.pop_back()
		elif blocks[-1] == "VEVENT":      # and not the lines of an alarm inside it
			match key:
				"UID": ev.uid = val
				"SUMMARY": ev.summary = _unescape_ics(val)
				"LOCATION": ev.location = _unescape_ics(val)
				"DESCRIPTION": ev.desc = _unescape_ics(val)
				"X-MICROSOFT-SKYPETEAMSMEETINGURL": ev.teams_url = val.strip_edges()
				"STATUS": ev.status = val.strip_edges().to_upper()
				"DTSTART": ev.start = [val.strip_edges(), _zone_name(head)]
				"DTEND": ev.end = [val.strip_edges(), _zone_name(head)]
				"DURATION": ev.length = _seconds(val)
				"RRULE": ev.rrule = val
				"EXDATE":
					for part: String in val.split(",", false):
						ev.left_out.append([part.strip_edges(), _zone_name(head)])
				"RECURRENCE-ID": ev.instead_of = [val.strip_edges(), _zone_name(head)]
		elif blocks[-1] == "STANDARD" or blocks[-1] == "DAYLIGHT":
			match key:
				"DTSTART": zone[-1].start = _clock(val)
				"TZOFFSETFROM": zone[-1].from = _offset(val)
				"TZOFFSETTO": zone[-1].to = _offset(val)
				"RRULE": zone[-1].rule = _rule(val)
				"RDATE":
					for part: String in val.split(",", false):
						zone[-1].dates.append(_clock(part))
		elif blocks[-1] == "VTIMEZONE" and key == "TZID":
			zone_name = val.strip_edges()
	for e: Dictionary in events:
		if e.has("instead_of"):
			replaced.get_or_add(e.uid, []).append(e.instead_of)
	var out: Array[Dictionary] = []
	for e: Dictionary in events:
		if e.status != "CANCELLED":
			if e.rrule != "":
				e.left_out.append_array(replaced.get(e.uid, []))
			_expand_ics_event(e, zones, window_start, window_end, local, out)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.start_unix) < int(b.start_unix))
	return out


static func _expand_ics_event(ev: Dictionary, zones: Dictionary, win_start: int, win_end: int, local: int, out: Array[Dictionary]) -> void:
	var first := _clock(ev.start[0])
	if first == NEVER:
		return
	var all_day := str(ev.start[0]).length() == 8
	var dur: int = ev.length
	var end := _clock(ev.end[0])
	if end != NEVER:
		dur = end - first
	var rule := _rule(ev.rrule)
	# A day more on both sides: clocks differ from UTC.
	var starts := _series(first, rule, win_start - maxi(dur, 0) - 2 * DAY, win_end + DAY)
	if starts.is_empty():
		return
	var zone := _zone_of(ev.start, zones)
	if end != NEVER:
		dur = _to_utc(ev.end, zones) - _to_utc(ev.start, zones)
	if dur <= 0:
		dur = DAY if all_day else 1800
	var jurl := str(ev.teams_url)
	if jurl == "":
		jurl = extract_join_url(ev.location)
	if jurl == "":
		jurl = extract_join_url(ev.desc)
	var until := [str(rule.get("UNTIL", "")), ev.start[1]]
	var last := _to_utc(until, zones) if until[0] != "" else NEVER
	if last != NEVER and str(until[0]).length() == 8:
		last += DAY - 1       # a day: up to its end
	for clock: int in starts:
		var st := clock - _zone_offset(zone, clock)
		if st + dur < win_start or st > win_end or (last != NEVER and st > last) or _is_left_out(ev.left_out, zones, clock, st):
			continue
		out.append({
			id = "%s_%d" % [ev.uid if ev.uid != "" else ev.summary, st],
			title = ev.summary if ev.summary != "" else "Meeting",
			start_unix = st,
			end_unix = st + dur,
			start_hm = fmt_hm(st, local),
			end_hm = fmt_hm(st + dur, local),
			join_url = jurl,
			location = ev.location,
			all_day = all_day,
		})


## Whether one of the `stamps` names this meeting of a series, or its day.
static func _is_left_out(stamps: Array, zones: Dictionary, clock: int, start: int) -> bool:
	for stamp: Array in stamps:
		if str(stamp[0]).length() == 8:
			if posmod(clock, DAY) == clock - _clock(stamp[0]):
				return true
		elif absi(_to_utc(stamp, zones) - start) < 60:
			return true
	return false


## The colon before the value of a line. One in quotes belongs to a parameter, such as
## TZID="(UTC+01:00) Berlin".
static func _value_colon(line: String) -> int:
	var colon := line.find(":")
	var quote := line.find("\"")
	while quote >= 0 and quote < colon:
		var close := line.find("\"", quote + 1)
		if close > colon:
			colon = line.find(":", close)
		quote = line.find("\"", close + 1) if close >= 0 else -1
	return colon


static func _zone_name(head: String) -> String:
	for param: String in head.split(";").slice(1):
		if param.to_upper().begins_with("TZID="):
			return param.substr(5).replace("\"", "")
	return ""


## The parts of an RRULE by name.
static func _rule(rrule: String) -> Dictionary:
	var out := {}
	for part: String in rrule.to_upper().split(";", false):
		out[part.get_slice("=", 0).strip_edges()] = part.get_slice("=", 1).strip_edges()
	return out


## The starts of a series between `from` and `to`, all in clock seconds. `start` is the first
## one. Without a rule, or with one by the hour, that is the only one.
static func _series(start: int, rule: Dictionary, from: int, to: int) -> PackedInt64Array:
	var out := PackedInt64Array()
	var freq := str(rule.get("FREQ", ""))
	var length: int = {"DAILY": 1, "WEEKLY": 7, "MONTHLY": 1, "YEARLY": 12}.get(freq, 0)
	if length == 0:
		if start >= from and start <= to:
			out.append(start)
		return out
	var monthly := freq == "MONTHLY" or freq == "YEARLY"      # counts in months, the others in days
	var first := _day(start)
	var low := _day(from)
	var high := _day(to)
	var begin := first
	var by_day := str(rule.get("BYDAY", "")).replace("+", "").split(",", false)
	var by_date := str(rule.get("BYMONTHDAY", "")).replace("+", "").split(",", false)
	var by_month: Array = Array(str(rule.get("BYMONTH", "")).split(",", false)).map(func(m: String) -> int: return int(m))
	if monthly:
		low = _month(low)
		high = _month(high)
		begin = _month(first)
		if by_day.is_empty() and by_date.is_empty():
			by_date = PackedStringArray([str(first - _first_day(begin) + 1)])
		if freq == "YEARLY":
			if by_month.is_empty():
				by_month = [begin % 12 + 1]
			by_month.sort()
			begin -= begin % 12
	elif freq == "WEEKLY":
		if by_day.is_empty():
			by_day = PackedStringArray([_weekday(first)])
		begin -= posmod(first + 4 - maxi(0, WEEKDAYS.find(str(rule.get("WKST", "MO")))), 7)
	var step := length * maxi(1, int(rule.get("INTERVAL", "1")))
	var count := int(rule.get("COUNT", "0"))
	var at := begin
	if count == 0 and low > begin:        # nothing to count: right to the window
		at += (low - begin) / step * step
	var seen := 0
	while at <= high:
		var spans := [[at, at + length - 1]]      # first and last day
		if monthly:
			spans = []
			for month: int in (by_month.map(func(m: int) -> int: return at + m - 1) if freq == "YEARLY" else [at]):
				spans.append([_first_day(month), _first_day(month + 1) - 1])
		var days: Array[int] = []
		for span: Array in spans:
			for d in range(span[0], span[1] + 1):
				var nth: int = d - span[0] + 1            # 1 is the first day of the month,
				var back: int = d - span[1] - 1           # -1 the last
				if not by_date.is_empty() and str(nth) not in by_date and str(back) not in by_date:
					continue
				if not by_day.is_empty():
					var name := _weekday(d)
					if name not in by_day and "%d%s" % [(nth + 6) / 7, name] not in by_day and "%d%s" % [(back - 6) / 7, name] not in by_day:
						continue
				days.append(d)
		if rule.has("BYSETPOS"):
			var picked: Array[int] = []
			for pos: String in str(rule.BYSETPOS).split(",", false):
				var k := int(pos) - 1 if int(pos) > 0 else days.size() + int(pos)
				if k >= 0 and k < days.size():
					picked.append(days[k])
			days = picked
		for d: int in days:
			var t := start + (d - first) * DAY
			if d < first or (freq != "YEARLY" and not by_month.is_empty() and _month(d) % 12 + 1 not in by_month):
				continue
			seen += 1
			if t > to or (count > 0 and seen > count):
				return out
			if t >= from:
				out.append(t)
		at += step
	return out


## How far a time zone is ahead of UTC, in seconds, when its clock shows `clock`: what its
## latest change says. A change has the clock time `start` when it came first, the offsets
## `from` before and `to` after it, and a yearly `rule` or `dates` for the ones after that.
static func _zone_offset(zone: Array, clock: int) -> int:
	var offset: int = zone[0].from if not zone.is_empty() else 0
	var latest := NEVER
	for c: Dictionary in zone:
		var until := _clock(str(c.rule.get("UNTIL", "")))
		var times: Array = [c.start] + c.dates
		if not c.rule.is_empty():
			times.append_array(_series(c.start, c.rule, clock - 370 * DAY, clock if until == NEVER else mini(clock, until + int(c.from))))
		for t: int in times:
			if t <= clock and t >= latest:
				latest = t
				offset = c.to
	return offset


## A stamp is [time, name of its zone]. Z at its end is UTC.
static func _zone_of(stamp: Array, zones: Dictionary) -> Array:
	return zones["UTC"] if str(stamp[0]).ends_with("Z") else zones.get(stamp[1], zones[""])


static func _to_utc(stamp: Array, zones: Dictionary) -> int:
	var clock := _clock(stamp[0])
	return NEVER if clock == NEVER else clock - _zone_offset(_zone_of(stamp, zones), clock)


## Clock seconds of 20260715T100000 or 20260715, NEVER if it is neither.
static func _clock(val: String) -> int:
	var s := val.strip_edges()
	if s.length() == 8:
		s += "T000000"
	if s.length() < 15 or s[8] != "T":
		return NEVER
	return int(Time.get_unix_time_from_datetime_string("%s-%s-%sT%s:%s:%s" % [s.left(4), s.substr(4, 2), s.substr(6, 2), s.substr(9, 2), s.substr(11, 2), s.substr(13, 2)]))


## Seconds of an offset such as +0200.
static func _offset(val: String) -> int:
	var s := val.strip_edges()
	return (-1 if s.begins_with("-") else 1) * (int(s.substr(1, 2)) * 3600 + int(s.substr(3, 2)) * 60)


## Seconds of a DURATION such as PT1H30M or P1D.
static func _seconds(val: String) -> int:
	var re := RegEx.new()
	re.compile("^\\+?P(?:(\\d+)W)?(?:(\\d+)D)?(?:T(?:(\\d+)H)?(?:(\\d+)M)?(?:(\\d+)S)?)?$")
	var m := re.search(val.strip_edges().to_upper())
	if m == null:
		return 0
	return (int(m.get_string(1)) * 7 + int(m.get_string(2))) * DAY + int(m.get_string(3)) * 3600 + int(m.get_string(4)) * 60 + int(m.get_string(5))


## Days are counted from 1970-01-01, months from the year 0.
static func _day(clock: int) -> int:
	return (clock - posmod(clock, DAY)) / DAY


static func _month(day: int) -> int:
	var dt := Time.get_datetime_dict_from_unix_time(day * DAY)
	return int(dt.year) * 12 + int(dt.month) - 1


static func _first_day(month: int) -> int:
	return _day(int(Time.get_unix_time_from_datetime_dict({year = month / 12, month = month % 12 + 1, day = 1, hour = 0, minute = 0, second = 0})))


static func _weekday(day: int) -> String:
	return WEEKDAYS[posmod(day + 4, 7)]


static func _unescape_ics(s: String) -> String:
	return s.replace("\\n", "\n").replace("\\N", "\n").replace("\\,", ",").replace("\\;", ";").replace("\\\\", "\\")


## The meeting to show first: one that starts within ten minutes, else the running one, else
## the next. An all-day entry only if there is nothing else.
static func next_meeting(items: Array[Dictionary], now_unix: int) -> Dictionary:
	var running := {}
	var whole_day := {}
	for m: Dictionary in items:
		if int(m.get("end_unix", 0)) <= now_unix:
			continue
		var left := int(m.get("start_unix", 0)) - now_unix
		if bool(m.get("all_day", false)):
			if whole_day.is_empty():
				whole_day = m
		elif left <= 0:
			running = m
		else:
			return m if running.is_empty() or left <= 600 else running
	return running if not running.is_empty() else whole_day


## The first meeting that starts within `secs` seconds and whose id is not in `known`, else {}.
static func starting_soon(items: Array[Dictionary], now_unix: int, secs: int, known: Dictionary) -> Dictionary:
	for m: Dictionary in items:
		var left := int(m.get("start_unix", 0)) - now_unix
		if left > 0 and left <= secs and not bool(m.get("all_day", false)) and not known.has(m.get("id", "")):
			return m
	return {}
