# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name SystemMedia
extends Node
## Cross-platform OS-native media session controller running on a background
## worker thread so polling never blocks the ride frame loop.
##
## Works out of the box with zero API keys or accounts across local players
## (Spotify desktop, browsers/YouTube Music, Apple Music, VLC, Rhythmbox, etc.):
##   - Linux   : MPRIS2 over session D-Bus (uses `playerctl` if present, else `gdbus`)
##   - Windows : WinRT GlobalSystemMediaTransportControls (SMTC) via PowerShell
##   - macOS   : AppleScript (`osascript`) for Spotify & Music.app

signal playback_updated(state: Dictionary)

const POLL_MS := 2500

## PowerShell writes its answers in the code page of old DOS programs, and the game reads
## them in the one of Windows. Only plain ASCII gets through, so this turns `$r` into JSON
## with every other letter as \uXXXX.
const PS_JSON := "[regex]::Replace('' + ($r | ConvertTo-Json -Compress),'[^\\x20-\\x7e]',{param($m) '\\u{0:x4}' -f [int][char]$m.Value})"

var enabled := true
var playback := {}           # normalized playback state (see parse_* below); volume -1: not told
var players: Array[Dictionary] = []
var selected_player := ""    # optional user-chosen bus/player id

var _backend := ""           # "playerctl", "gdbus", "win_smtc", "macos", ""
var _thread: Thread
var _mtx := Mutex.new()
var _stop := false
var _cmd_queue: Array[Array] = []   # [[cmd, arg], ...]
var _dirty := false
var _shared_state := {}
var _shared_players: Array = []
var _poll_now := false
var _last_poll_ms := 0
var _covers := {}            # cover address -> ImageTexture


func _ready() -> void:
	_backend = _detect_backend()
	if enabled and _backend != "":
		_start_worker()


func _exit_tree() -> void:
	_stop_worker()


func backend_name() -> String:
	match _backend:
		"playerctl", "gdbus": return "MPRIS"
		"win_smtc": return "Windows Media"
		"macos": return "macOS Media"
		_: return ""


func is_available() -> bool:
	return enabled and _backend != ""


func set_enabled(on: bool) -> void:
	if enabled == on:
		return
	enabled = on
	if enabled and _backend != "":
		_start_worker()
	else:
		_stop_worker()
		playback = {source = "system", active = false, is_playing = false}
		players = []
		playback_updated.emit(playback)


func request_refresh() -> void:
	if not is_available():
		return
	_mtx.lock()
	_poll_now = true
	_mtx.unlock()


func select_player(player_id: String) -> void:
	_mtx.lock()
	selected_player = player_id
	_poll_now = true
	_mtx.unlock()


func toggle_play() -> void:
	_enqueue("play_pause", "")


func next_track() -> void:
	_enqueue("next", "")


func previous_track() -> void:
	_enqueue("previous", "")


func set_volume(percent: int) -> void:
	_enqueue("volume", str(clampi(percent, 0, 100)))


## Loads local `file://` artwork into an ImageTexture (used for local MPRIS covers).
static func load_local_image(url: String) -> ImageTexture:
	if not url.begins_with("file://"):
		return null
	var path := url.trim_prefix("file://").uri_decode()
	if not FileAccess.file_exists(path):
		return null
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	return ImageTexture.create_from_image(img)


## The cover of the current track: a local file, or the web address the player reports.
func load_cover(url: String) -> ImageTexture:
	if url.begins_with("file://"):
		return load_local_image(url)
	if not url.begins_with("https://"):
		return null
	if _covers.has(url):
		return _covers[url]
	var req := HTTPRequest.new()
	req.timeout = 10.0
	req.body_size_limit = 8 * 1024 * 1024
	add_child(req)
	if req.request(url) != OK:
		req.queue_free()
		return null
	var res: Array = await req.request_completed
	req.queue_free()
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS or int(res[1]) != 200:
		return null
	var bytes: PackedByteArray = res[3]
	var img := Image.new()
	if img.load_jpg_from_buffer(bytes) != OK and img.load_png_from_buffer(bytes) != OK and img.load_webp_from_buffer(bytes) != OK:
		return null
	if _covers.size() > 32:
		_covers.clear()
	_covers[url] = ImageTexture.create_from_image(img)
	return _covers[url]


func _enqueue(cmd: String, arg: String) -> void:
	if not is_available():
		return
	_mtx.lock()
	_cmd_queue.append([cmd, arg])
	_poll_now = true
	_mtx.unlock()


func _process(_delta: float) -> void:
	if not _dirty:
		return
	_mtx.lock()
	var st := _shared_state.duplicate(true)
	var pls: Array[Dictionary] = []
	for p: Dictionary in _shared_players:
		pls.append(p.duplicate())
	_dirty = false
	_mtx.unlock()
	playback = st
	players = pls
	playback_updated.emit(playback)


func _start_worker() -> void:
	if _thread != null:
		return
	_stop = false
	_poll_now = true
	_thread = Thread.new()
	_thread.start(_worker_loop)


func _stop_worker() -> void:
	if _thread == null:
		return
	_mtx.lock()
	_stop = true
	_mtx.unlock()
	_thread.wait_to_finish()
	_thread = null


func _worker_loop() -> void:
	while true:
		_mtx.lock()
		var should_stop := _stop
		var cmds := _cmd_queue.duplicate()
		_cmd_queue.clear()
		var want_poll := _poll_now
		_poll_now = false
		var sel := selected_player
		var target := command_player(_shared_players, sel)
		_mtx.unlock()
		if should_stop:
			return
		var did_cmd := false
		for c: Array in cmds:
			_run_command(str(c[0]), str(c[1]), target)
			did_cmd = true
		var now_ms := Time.get_ticks_msec()
		if did_cmd or want_poll or now_ms - _last_poll_ms >= POLL_MS:
			if did_cmd:
				OS.delay_msec(120)
			_last_poll_ms = Time.get_ticks_msec()
			var polled := _poll_os(sel)
			var st_dict: Dictionary = polled[0] if polled.size() > 0 and polled[0] is Dictionary else {}
			var pl_arr: Array = polled[1] if polled.size() > 1 and polled[1] is Array else []
			_mtx.lock()
			_shared_state = st_dict
			_shared_players = pl_arr
			_dirty = true
			_mtx.unlock()
		OS.delay_msec(80)


static func _detect_backend() -> String:
	var os_name := OS.get_name()
	if os_name == "Linux" or os_name == "FreeBSD":
		if _has_bin("playerctl"):
			return "playerctl"
		if _has_bin("gdbus"):
			return "gdbus"
	elif os_name == "Windows":
		return "win_smtc"
	elif os_name == "macOS":
		return "macos"
	return ""


static func _has_bin(bin: String) -> bool:
	var out: Array = []
	return OS.execute("which", [bin], out, false) == 0


func _poll_os(sel: String) -> Array:
	match _backend:
		"playerctl": return _poll_playerctl(sel)
		"gdbus": return _poll_gdbus(sel)
		"win_smtc": return _poll_win_smtc()
		"macos": return _poll_macos()
	return [{source = "system", active = false, is_playing = false}, []]


## Who a button is for: the chosen player while it is there, otherwise the one that is shown.
static func command_player(polled: Array, sel: String) -> String:
	var shown := ""
	for p: Dictionary in polled:
		if str(p.id) == sel:
			return sel
		if bool(p.is_active):
			shown = str(p.id)
	return shown


func _run_command(cmd: String, arg: String, player: String) -> void:
	match _backend:
		"playerctl": _cmd_playerctl(cmd, arg, player)
		"gdbus": _cmd_gdbus(cmd, arg, player)
		"win_smtc": _cmd_win_smtc(cmd)
		"macos": _cmd_macos(cmd, arg, player)


# --- Linux MPRIS2 (playerctl & gdbus) -------------------------------------------

func _poll_playerctl(sel: String) -> Array:
	var list_out: Array = []
	if OS.execute("playerctl", ["-l"], list_out, false) != 0 or list_out.is_empty():
		return [{source = "system", active = false, is_playing = false}, []]
	var names: Array[String] = []
	for ln: String in str(list_out[0]).split("\n", false):
		var s := ln.strip_edges()
		if s != "":
			names.append(s)
	if names.is_empty():
		return [{source = "system", active = false, is_playing = false}, []]
	var chosen := names[0]
	if sel != "" and sel in names:
		chosen = sel
	else:
		# Prefer an actively playing player.
		for n: String in names:
			var so: Array = []
			if OS.execute("playerctl", ["-p", n, "status"], so, false) == 0 and not so.is_empty():
				if str(so[0]).strip_edges() == "Playing":
					chosen = n
					break
	var fmt := "{{status}}\t{{xesam:title}}\t{{xesam:artist}}\t{{xesam:album}}\t{{mpris:length}}\t{{position}}\t{{volume}}\t{{mpris:artUrl}}"
	var out: Array = []
	var pls: Array[Dictionary] = []
	for n: String in names:
		pls.append({id = n, name = _pretty_player(n), type = "System", is_active = n == chosen, volume = -1, source = "system"})
	if OS.execute("playerctl", ["-p", chosen, "metadata", "--format", fmt], out, false) != 0 or out.is_empty():
		return [{source = "system", active = false, is_playing = false}, pls]
	var st := parse_playerctl_line(str(out[0]), chosen)
	pls[names.find(chosen)].volume = int(st.get("volume", -1))
	return [st, pls]


func _cmd_playerctl(cmd: String, arg: String, player: String) -> void:
	var args: Array[String] = []
	if player != "":
		args.append("-p")
		args.append(player)
	match cmd:
		"play_pause": args.append("play-pause")
		"next": args.append("next")
		"previous": args.append("previous")
		"volume":
			args.append("volume")
			args.append("%.2f" % (clampf(float(arg) / 100.0, 0.0, 1.0)))
		_: return
	var out: Array = []
	OS.execute("playerctl", args, out, false)


func _poll_gdbus(sel: String) -> Array:
	var out: Array = []
	if OS.execute("gdbus", ["call", "--session", "--timeout", "2", "--dest", "org.freedesktop.DBus",
			"--object-path", "/org/freedesktop/DBus", "--method", "org.freedesktop.DBus.ListNames"], out, false) != 0 or out.is_empty():
		return [{source = "system", active = false, is_playing = false}, []]
	var buses := parse_mpris_names(str(out[0]))
	if buses.is_empty():
		return [{source = "system", active = false, is_playing = false}, []]
	if not (sel in buses):      # closed meanwhile
		sel = ""
	var chosen := buses[0]
	var chosen_st := {}
	var pls: Array[Dictionary] = []
	for bus: String in buses:
		var po: Array = []
		var st := {}
		if OS.execute("gdbus", ["call", "--session", "--timeout", "2", "--dest", bus,
				"--object-path", "/org/mpris/MediaPlayer2",
				"--method", "org.freedesktop.DBus.Properties.GetAll",
				"org.mpris.MediaPlayer2.Player"], po, false) == 0 and not po.is_empty():
			st = parse_gdbus_props(str(po[0]), bus)
		if sel != "" and bus == sel:
			chosen = bus
			chosen_st = st
		elif sel == "" and bool(st.get("is_playing", false)) and not bool(chosen_st.get("is_playing", false)):
			chosen = bus
			chosen_st = st
		elif chosen_st.is_empty():
			chosen = bus
			chosen_st = st
		pls.append({
			id = bus,
			name = _pretty_player(bus),
			type = "System",
			is_active = false,
			volume = int(st.get("volume", -1)),
			source = "system",
		})
	for p: Dictionary in pls:
		p.is_active = str(p.id) == chosen
	if chosen_st.is_empty():
		chosen_st = {source = "system", active = false, is_playing = false}
	return [chosen_st, pls]


func _cmd_gdbus(cmd: String, arg: String, player: String) -> void:
	var bus := player
	if bus == "":
		var out: Array = []
		if OS.execute("gdbus", ["call", "--session", "--dest", "org.freedesktop.DBus",
				"--object-path", "/org/freedesktop/DBus", "--method", "org.freedesktop.DBus.ListNames"], out, false) != 0 or out.is_empty():
			return
		var buses := parse_mpris_names(str(out[0]))
		if buses.is_empty():
			return
		bus = buses[0]
	var out2: Array = []
	match cmd:
		"play_pause":
			OS.execute("gdbus", ["call", "--session", "--dest", bus, "--object-path", "/org/mpris/MediaPlayer2",
				"--method", "org.mpris.MediaPlayer2.Player.PlayPause"], out2, false)
		"next":
			OS.execute("gdbus", ["call", "--session", "--dest", bus, "--object-path", "/org/mpris/MediaPlayer2",
				"--method", "org.mpris.MediaPlayer2.Player.Next"], out2, false)
		"previous":
			OS.execute("gdbus", ["call", "--session", "--dest", bus, "--object-path", "/org/mpris/MediaPlayer2",
				"--method", "org.mpris.MediaPlayer2.Player.Previous"], out2, false)
		"volume":
			var v := clampf(float(arg) / 100.0, 0.0, 1.0)
			OS.execute("gdbus", ["call", "--session", "--dest", bus, "--object-path", "/org/mpris/MediaPlayer2",
				"--method", "org.freedesktop.DBus.Properties.Set", "org.mpris.MediaPlayer2.Player",
				"Volume", "<double %.3f>" % v], out2, false)


# --- Windows WinRT SMTC (PowerShell) --------------------------------------------

const _PS_POLL := "Add-Type -AssemblyName System.Runtime.WindowsRuntime; " \
	+ "$null=[Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager,Windows.Media.Control,ContentType=WindowsRuntime]; " \
	+ "$asTask=[System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {$_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'} | Select-Object -First 1; " \
	+ "function Await($op,$t){$m=$asTask.MakeGenericMethod($t);$tk=$m.Invoke($null,@($op));$tk.Wait(-1)|Out-Null;$tk.Result}; " \
	+ "$mgr=Await ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]); " \
	+ "$s=$mgr.GetCurrentSession(); if(-not $s){'{}';exit}; " \
	+ "$p=Await ($s.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties]); " \
	+ "$pb=$s.GetPlaybackInfo(); $tl=$s.GetTimelineProperties(); " \
	+ "$r=@{app=$s.SourceAppUserModelId;status=[string]$pb.PlaybackStatus;title=$p.Title;artist=$p.Artist;album=$p.AlbumTitle;pos_ms=[int]$tl.Position.TotalMilliseconds;dur_ms=[int]$tl.EndTime.TotalMilliseconds}; " \
	+ PS_JSON


func _poll_win_smtc() -> Array:
	var out: Array = []
	if OS.execute("powershell", ["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", _PS_POLL], out, false) != 0 or out.is_empty():
		return [{source = "system", active = false, is_playing = false}, []]
	var st := parse_smtc_json(str(out[0]))
	var pls: Array[Dictionary] = []
	if bool(st.get("active", false)):
		pls.append({id = str(st.device_id), name = str(st.device_name), type = "System", is_active = true, volume = -1, source = "system"})
	return [st, pls]


func _cmd_win_smtc(cmd: String) -> void:
	var method := ""
	match cmd:
		"play_pause": method = "TryTogglePlayPauseAsync"
		"next": method = "TrySkipNextAsync"
		"previous": method = "TrySkipPreviousAsync"
		_: return
	var script := "Add-Type -AssemblyName System.Runtime.WindowsRuntime; " \
		+ "$null=[Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager,Windows.Media.Control,ContentType=WindowsRuntime]; " \
		+ "$asTask=[System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {$_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'} | Select-Object -First 1; " \
		+ "function Await($op,$t){$m=$asTask.MakeGenericMethod($t);$tk=$m.Invoke($null,@($op));$tk.Wait(-1)|Out-Null;$tk.Result}; " \
		+ "$mgr=Await ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]); " \
		+ "$s=$mgr.GetCurrentSession(); if($s){$null=$s.%s()}" % method
	var out: Array = []
	OS.execute("powershell", ["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", script], out, false)


# --- macOS AppleScript (Spotify / Music.app) ------------------------------------

func _poll_macos() -> Array:
	for app: String in ["Spotify", "Music"]:
		var script := 'if application "%s" is running then\ntell application "%s"\nif player state is not stopped then\nreturn (player state as string) & tab & (name of current track) & tab & (artist of current track) & tab & (album of current track) & tab & ((duration of current track) as string) & tab & ((player position) as string) & tab & ((sound volume) as string)\nend if\nend tell\nend if' % [app, app]
		var out: Array = []
		if OS.execute("osascript", ["-e", script], out, false) == 0 and not out.is_empty():
			var line := str(out[0]).strip_edges()
			if line != "":
				var parts := line.split("\t")
				if parts.size() >= 7:
					var dur_raw := float(parts[4])
					var dur_ms := int(dur_raw) if app == "Spotify" else int(dur_raw * 1000.0)
					var st := {
						source = "system",
						active = true,
						is_playing = parts[0].to_lower() == "playing",
						progress_ms = int(float(parts[5]) * 1000.0),
						device_id = app.to_lower(),
						device_name = app,
						device_type = "System",
						volume = clampi(int(float(parts[6])), 0, 100),
						track = {
							id = "", uri = "", name = parts[1], artist = parts[2], album = parts[3],
							duration_ms = dur_ms, image = "",
						},
					}
					return [st, [{id = app.to_lower(), name = app, type = "System", is_active = true, volume = st.volume, source = "system"}]]
	return [{source = "system", active = false, is_playing = false}, []]


func _cmd_macos(cmd: String, arg: String, player: String) -> void:
	var app := "Music" if player == "music" else "Spotify"
	var body := ""
	match cmd:
		"play_pause": body = "playpause"
		"next": body = "next track"
		"previous": body = "previous track"
		"volume": body = "set sound volume to %d" % clampi(int(arg), 0, 100)
		_: return
	var out: Array = []
	OS.execute("osascript", ["-e", 'tell application "%s" to %s' % [app, body]], out, false)


# --- Pure Parsers (unit-tested in test_music.gd) ------------------------------

static func parse_mpris_names(gdbus_out: String) -> Array[String]:
	var out: Array[String] = []
	var rx := RegEx.new()
	rx.compile("'org\\.mpris\\.MediaPlayer2\\.([^']+)'")
	for m in rx.search_all(gdbus_out):
		var bus := "org.mpris.MediaPlayer2." + m.get_string(1)
		if not (bus in out):
			out.append(bus)
	return out


## A text as GLib prints it: in double quotes if there is an apostrophe in it.
const _GV_TEXT := "(?|'((?:\\\\.|[^'\\\\])*)'|\"((?:\\\\.|[^\"\\\\])*)\")"


static func parse_gdbus_props(gdbus_out: String, bus: String) -> Dictionary:
	var status := _gv_str(gdbus_out, "'PlaybackStatus': <'([^']*)'>")
	var title := _gv_str(gdbus_out, "'xesam:title': <" + _GV_TEXT + ">")
	var artist := _gv_str(gdbus_out, "'xesam:artist': <\\[" + _GV_TEXT)
	var album := _gv_str(gdbus_out, "'xesam:album': <" + _GV_TEXT + ">")
	var art_url := _gv_str(gdbus_out, "'mpris:artUrl': <" + _GV_TEXT + ">")
	var len_us := int(_gv_str(gdbus_out, "'mpris:length': <(?:uint64 |int64 )?(\\d+)>"))
	var pos_us := int(_gv_str(gdbus_out, "'Position': <(?:int64 |uint64 )?(\\d+)>"))
	var vol_s := _gv_str(gdbus_out, "'Volume': <(\\d[\\d.e+-]*)>")
	var vol := clampi(roundi(float(vol_s) * 100.0), 0, 100) if vol_s != "" else -1
	var active := title != "" and status != "Stopped"
	return {
		source = "system",
		active = active,
		is_playing = status == "Playing",
		progress_ms = pos_us / 1000,
		device_id = bus,
		device_name = _pretty_player(bus),
		device_type = "System",
		volume = vol,
		track = {
			id = "",
			uri = "",
			name = _unescape_gv(title),
			artist = _unescape_gv(artist),
			album = _unescape_gv(album),
			duration_ms = len_us / 1000,
			image = _unescape_gv(art_url),
		} if active else {},
	}


static func parse_playerctl_line(line: String, player_name: String) -> Dictionary:
	var parts := line.trim_suffix("\n").split("\t")      # the last ones may be empty
	if parts.size() < 8:
		return {source = "system", active = false, is_playing = false}
	var status := parts[0].strip_edges()
	var title := parts[1].strip_edges()
	var active := title != "" and status != "Stopped"
	return {
		source = "system",
		active = active,
		is_playing = status == "Playing",
		progress_ms = int(float(parts[5]) / 1000.0),
		device_id = player_name,
		device_name = _pretty_player(player_name),
		device_type = "System",
		volume = clampi(roundi(float(parts[6]) * 100.0), 0, 100) if parts[6].is_valid_float() else -1,
		track = {
			id = "",
			uri = "",
			name = title,
			artist = parts[2].strip_edges(),
			album = parts[3].strip_edges(),
			duration_ms = int(float(parts[4]) / 1000.0),
			image = parts[7].strip_edges(),
		} if active else {},
	}


static func parse_smtc_json(raw: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(raw.strip_edges())
	if not (parsed is Dictionary) or (parsed as Dictionary).is_empty():
		return {source = "system", active = false, is_playing = false}
	var d: Dictionary = parsed
	var title := str(d.get("title", "")).strip_edges()
	if title == "":
		return {source = "system", active = false, is_playing = false}
	var app_raw := str(d.get("app", "System Media"))
	var app_name := _pretty_player(app_raw)
	return {
		source = "system",
		active = true,
		is_playing = str(d.get("status", "")).to_lower() == "playing",
		progress_ms = maxi(0, int(d.get("pos_ms", 0))),
		device_id = app_raw,
		device_name = app_name,
		device_type = "System",
		volume = -1,
		track = {
			id = "",
			uri = "",
			name = title,
			artist = str(d.get("artist", "")).strip_edges(),
			album = str(d.get("album", "")).strip_edges(),
			duration_ms = maxi(0, int(d.get("dur_ms", 0))),
			image = "",
		},
	}


static func _gv_str(text: String, pattern: String) -> String:
	var rx := RegEx.new()
	rx.compile(pattern)
	var m := rx.search(text)
	return m.get_string(1) if m != null else ""


static func _unescape_gv(s: String) -> String:
	var out := ""
	var i := 0
	while i < s.length():
		var c := s[i]
		i += 1
		if c == "\\" and i < s.length():
			c = s[i]
			i += 1
			match c:
				"n", "r", "t", "a", "b", "f", "v":
					c = " "
				"u", "U":      # a letter that GLib does not print
					var digits := 4 if c == "u" else 8
					c = String.chr(s.substr(i, digits).hex_to_int())
					i += digits
		out += c
	return out


static func _pretty_player(raw: String) -> String:
	var s := raw.trim_prefix("org.mpris.MediaPlayer2.")
	s = s.get_slice(".", 0).get_slice("!", 0).trim_suffix(".exe")
	if s == "":
		return "System Player"
	return s.substr(0, 1).to_upper() + s.substr(1)
