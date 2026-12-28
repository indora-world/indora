# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

extends SceneTree
## Headless checks for music and the in-ride phone: the parsers of the system media
## controls and audio outputs, lowering the game's sound while music plays, the rider's
## phone pose, and the phone itself (RidePhone).
##   godot --headless --path game -s res://tests/test_music.gd

var failures := 0


func check(name: String, ok: bool, detail := "") -> void:
	print("%s  %s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	_test_system_media_parsers()
	_test_audio_output_parsers()
	_test_powershell_letters()
	_test_music_audio_ducking()
	_test_rider_phone_pose()
	await _test_phone_ui()
	await _test_phone_pages()
	await _test_phone_demo_end()
	print("%d failure(s)" % failures)
	quit(1 if failures > 0 else 0)


func _test_system_media_parsers() -> void:
	var list_out := "(['org.freedesktop.DBus', 'org.mpris.MediaPlayer2.spotify', 'org.mpris.MediaPlayer2.firefox.instance_1_23'],)"
	var buses := SystemMedia.parse_mpris_names(list_out)
	check("MPRIS bus discovery finds spotify & firefox",
		buses.size() == 2 and buses[0] == "org.mpris.MediaPlayer2.spotify"
		and buses[1] == "org.mpris.MediaPlayer2.firefox.instance_1_23",
		str(buses))

	var props_out := "({'PlaybackStatus': <'Playing'>, 'Volume': <0.78>, 'Position': <int64 64000000>, 'Metadata': <{'xesam:title': <'Don\\'t Stop Me Now'>, 'xesam:artist': <['Queen']>, 'xesam:album': <'Jazz'>, 'mpris:length': <uint64 209000000>, 'mpris:artUrl': <'https://i.scdn.co/image/abc'>}>},)"
	var st := SystemMedia.parse_gdbus_props(props_out, "org.mpris.MediaPlayer2.spotify")
	check("gdbus MPRIS parser extracts playback & escaped title",
		bool(st.active) and bool(st.is_playing) and int(st.volume) == 78
		and int(st.progress_ms) == 64000 and str(st.device_name) == "Spotify"
		and str((st.track as Dictionary).name) == "Don't Stop Me Now"
		and str((st.track as Dictionary).artist) == "Queen"
		and int((st.track as Dictionary).duration_ms) == 209000)

	var pctl := SystemMedia.parse_playerctl_line("Paused\tGravel Road\tRider Band\tAlps\t180000000\t45000000\t0.65\tfile:///tmp/art.png", "vlc")
	check("playerctl parser handles paused track & file art",
		bool(pctl.active) and not bool(pctl.is_playing) and int(pctl.volume) == 65
		and str((pctl.track as Dictionary).name) == "Gravel Road"
		and str((pctl.track as Dictionary).image) == "file:///tmp/art.png")
	pctl = SystemMedia.parse_playerctl_line("Playing\tMorning Show\t\t\t\t\t\t\n", "radio")
	check("playerctl parser takes a title alone, as a radio station has it",
		bool(pctl.active) and str(pctl.get("track", {}).get("name", "")) == "Morning Show" and int(pctl.get("volume", 0)) == -1, str(pctl))

	# As GLib prints it: double quotes around an apostrophe, codes for what cannot be printed.
	var quoted := SystemMedia.parse_gdbus_props(r"""({'PlaybackStatus': <'Playing'>, 'Volume': <1.25>, 'Metadata': <{'xesam:title': <"Don't \"stop\"\u200b me">, 'xesam:artist': <["Guns N' Roses", 'Queen']>, 'xesam:album': <'Back\\new\nline \U0001f3b5'>}>},)""", "vlc")
	var texts := "%s|%s|%s" % [quoted.track.name, quoted.track.artist, quoted.track.album]
	check("gdbus parser reads apostrophes and escaped letters", bool(quoted.active)
		and texts == "Don't \"stop\"\u200b me|Guns N' Roses|Back\\new line \U01f3b5", texts)
	check("a volume above 100 % is 100 %, and one that is not told is not invented", int(quoted.volume) == 100
		and int(SystemMedia.parse_gdbus_props("({'PlaybackStatus': <'Playing'>, 'Metadata': <{'xesam:title': <'A'>}>},)", "vlc").volume) == -1)

	var polled := [{id = "music", is_active = true}, {id = "vlc", is_active = false}]
	var targets := [SystemMedia.command_player(polled, "vlc"), SystemMedia.command_player(polled, ""),
		SystemMedia.command_player(polled, "closed"), SystemMedia.command_player([], "closed")]
	check("the buttons are for the chosen player, or for the one that is shown", targets == ["vlc", "music", "music", ""], str(targets))

	var smtc := SystemMedia.parse_smtc_json('{"app":"Spotify.exe","status":"Playing","title":"Climb","artist":"Cadence","album":"Peaks","pos_ms":30000,"dur_ms":200000}')
	check("Windows SMTC JSON parser extracts active track",
		bool(smtc.active) and bool(smtc.is_playing) and str(smtc.device_name) == "Spotify"
		and str((smtc.track as Dictionary).name) == "Climb" and int(smtc.progress_ms) == 30000 and int(smtc.volume) == -1)


func _test_audio_output_parsers() -> void:
	var pactl_out := """Sink #0
	State: RUNNING
	Name: alsa_output.pci-0000_00_1f.3.analog-stereo
	Description: Built-in Audio Analog Stereo
Sink #1
	State: IDLE
	Name: bluez_output.AA_BB_CC_DD_EE_FF.1
	Description: WH-1000XM5
Sink #2
	State: SUSPENDED
	Name: alsa_output.pci-0000_01_00.1.hdmi-stereo
	Description: Monitor HDMI Audio"""
	var pactl_devs := AudioOutputControl.parse_pactl_sinks(pactl_out, "bluez_output.AA_BB_CC_DD_EE_FF.1\n")
	check("pactl parser extracts 3 sinks with kinds & active default",
		pactl_devs.size() == 3
		and str(pactl_devs[0].kind) == "Speaker" and not bool(pactl_devs[0].is_active)
		and str(pactl_devs[1].name) == "WH-1000XM5" and str(pactl_devs[1].kind) == "Bluetooth" and bool(pactl_devs[1].is_active)
		and str(pactl_devs[2].kind) == "HDMI" and str(pactl_devs[2].scope) == "system",
		str(pactl_devs))

	var inputs_out := "42\t51\t10\tPipeWire\tfloat32le 2ch 48000Hz\n99\t51\t12\tPulseAudio\tfloat32le 2ch 44100Hz\n"
	var inp_ids := AudioOutputControl.parse_pactl_sink_inputs(inputs_out)
	check("pactl sink-inputs parser extracts active stream IDs", inp_ids == ["42", "99"], str(inp_ids))

	var wpctl_out := """PipeWire 'pipewire-0' [1.0.0]
Audio
 ├─ Devices:
 │      42. Built-in Audio                      [alsa]
 ├─ Sinks:
 │  *   47. Built-in Audio Analog Stereo        [vol: 0.74]
 │      53. WH-1000XM5                          [vol: 0.60]
 ├─ Sources:
 │  *   48. Built-in Mic                        [vol: 1.00]
Video
 ├─ Sinks:
 │      99. Virtual Camera"""
	var wpctl_devs := AudioOutputControl.parse_wpctl_sinks(wpctl_out)
	check("wpctl parser extracts Audio Sinks only with active marker",
		wpctl_devs.size() == 2
		and str(wpctl_devs[0].id) == "47" and str(wpctl_devs[0].name) == "Built-in Audio Analog Stereo" and bool(wpctl_devs[0].is_active)
		and str(wpctl_devs[1].id) == "53" and str(wpctl_devs[1].kind) == "Bluetooth" and not bool(wpctl_devs[1].is_active),
		str(wpctl_devs))

	var mac_devs := AudioOutputControl.parse_switch_audio_list("MacBook Pro Speakers\nAirPods Pro\nLG HDR 4K\n", "AirPods Pro\n")
	check("SwitchAudioSource parser marks active output & kinds",
		mac_devs.size() == 3
		and str(mac_devs[0].kind) == "Speaker" and not bool(mac_devs[0].is_active)
		and str(mac_devs[1].kind) == "Bluetooth" and bool(mac_devs[1].is_active),
		str(mac_devs))

	var win_single := AudioOutputControl.parse_win_audiodevice_json('{"ID":"{0.0.0.00000000}.{111}","Name":"Speakers (Realtek Audio)","Default":true}')
	var win_arr := AudioOutputControl.parse_win_audiodevice_json('[{"ID":"{1}","Name":"Studio Headphones","Default":false},{"ID":"{2}","Name":"Sony WH-1000XM4","Default":true}]')
	check("Windows AudioDeviceCmdlets JSON parses single object and array",
		win_single.size() == 1 and bool(win_single[0].is_active) and str(win_single[0].kind) == "Speaker"
		and win_arr.size() == 2 and str(win_arr[0].kind) == "Headphones" and str(win_arr[1].kind) == "Bluetooth" and bool(win_arr[1].is_active))

	var g_devs := AudioOutputControl.normalize_godot_devices(PackedStringArray(["Default", "Speakers (USB Audio)"]), "Default")
	check("Godot AudioServer fallback marks active device with game scope",
		g_devs.size() == 2 and bool(g_devs[0].is_active) and str(g_devs[0].scope) == "game"
		and str(g_devs[1].kind) == "USB" and not bool(g_devs[1].is_active))

	var aoc := AudioOutputControl.new()
	get_root().add_child(aoc)
	check("AudioOutputControl disables itself in headless mode", not aoc.is_available())
	aoc.queue_free()


## PowerShell answers in the code page of old DOS programs, so only plain ASCII gets through.
func _test_powershell_letters() -> void:
	if OS.get_name() != "Windows":
		return
	var out: Array = []
	OS.execute("powershell", ["-NoProfile", "-NonInteractive", "-Command",
		"function Get-AudioDevice {[pscustomobject]@{Type='Playback';ID='a';Name='Kopfh'+[char]0xf6+'rer '+[char]0xd83c+[char]0xdfb5;Default=$true}}; " + AudioOutputControl.PS_LIST], out)
	var devs := AudioOutputControl.parse_win_audiodevice_json(str(out[0]))
	check("Windows: the name of an output keeps its letters", devs.size() == 1 and str(devs[0].name) == "Kopfhörer \U01f3b5", str(devs))
	OS.execute("powershell", ["-NoProfile", "-NonInteractive", "-Command", "function Get-AudioDevice {}; " + AudioOutputControl.PS_LIST], out)
	check("Windows: no outputs, no list", str(out[1]).strip_edges() == "", str(out[1]))
	OS.execute("powershell", ["-NoProfile", "-NonInteractive", "-Command",
		"$s=@{SourceAppUserModelId='Player.exe'}; $pb=@{PlaybackStatus='Playing'}; $p=@{Title='F'+[char]0xfc+'r Elise';Artist='A';AlbumTitle='B'}; "
		+ "$tl=@{Position=[timespan]::FromSeconds(83);EndTime=[timespan]::FromSeconds(215)}; "
		+ SystemMedia._PS_POLL.substr(SystemMedia._PS_POLL.find("$r=@{"))], out)
	var st := SystemMedia.parse_smtc_json(str(out[2]))
	check("Windows: and so does the title of a song", bool(st.active) and str(st.track.name) == "Für Elise"
		and int(st.progress_ms) == 83000 and int(st.track.duration_ms) == 215000, str(st))


func _test_music_audio_ducking() -> void:
	var SettingsScript: GDScript = load("res://scripts/core/settings.gd")
	var s: Node = SettingsScript.new()
	s.transient = true
	s._ensure_buses()
	s.apply_audio()
	check("music ducking defaults to mute Ambience while keeping Ride & Cues",
		s.music_duck_mode == "mute" and s.music_keep_ride and s.music_keep_cues
		and SettingsScript.valid_music_duck_mode("invalid") == "mute")

	var amb_i := AudioServer.get_bus_index("Ambience")
	var ride_i := AudioServer.get_bus_index("Ride")
	var cues_i := AudioServer.get_bus_index("Cues")
	var ui_i := AudioServer.get_bus_index("UI")
	var base_amb_db := AudioServer.get_bus_volume_db(amb_i)
	var base_ride_db := AudioServer.get_bus_volume_db(ride_i)
	var base_cues_db := AudioServer.get_bus_volume_db(cues_i)
	var base_vol: Dictionary = s.volume.duplicate()

	s.set_music_playing(true)
	check("music mute mode mutes Ambience, keeps Ride/Cues/UI, and leaves Settings.volume untouched",
		AudioServer.is_bus_mute(amb_i)
		and not AudioServer.is_bus_mute(ride_i)
		and not AudioServer.is_bus_mute(cues_i)
		and not AudioServer.is_bus_mute(ui_i)
		and s.volume == base_vol)

	s.music_keep_ride = false
	s.music_keep_cues = false
	s.apply_audio()
	check("disabling keep toggles mutes Ride & Cues while UI stays unmuted",
		AudioServer.is_bus_mute(ride_i) and AudioServer.is_bus_mute(cues_i) and not AudioServer.is_bus_mute(ui_i))

	s.music_keep_ride = true
	s.music_keep_cues = true
	s.music_duck_mode = "12db"
	s.apply_audio()
	check("12db mode lowers Ambience by 12 dB without muting",
		not AudioServer.is_bus_mute(amb_i)
		and is_equal_approx(AudioServer.get_bus_volume_db(amb_i), base_amb_db - 12.0)
		and is_equal_approx(AudioServer.get_bus_volume_db(ride_i), base_ride_db)
		and is_equal_approx(AudioServer.get_bus_volume_db(cues_i), base_cues_db))

	s.music_duck_mode = "off"
	s.apply_audio()
	check("off mode leaves all buses at baseline while music plays",
		not AudioServer.is_bus_mute(amb_i) and is_equal_approx(AudioServer.get_bus_volume_db(amb_i), base_amb_db))

	# Concurrent meeting ducking + music ducking composition
	s.music_duck_mode = "mute"
	s.set_audio_duck(12.0)
	check("concurrent meeting + music mute keeps Ambience muted and Ride ducked by meeting",
		AudioServer.is_bus_mute(amb_i)
		and not AudioServer.is_bus_mute(ride_i)
		and is_equal_approx(AudioServer.get_bus_volume_db(ride_i), base_ride_db - 12.0))

	s.set_music_playing(false)
	check("pausing music during meeting restores Ambience unmute while keeping meeting 12 dB duck",
		not AudioServer.is_bus_mute(amb_i)
		and is_equal_approx(AudioServer.get_bus_volume_db(amb_i), base_amb_db - 12.0)
		and is_equal_approx(AudioServer.get_bus_volume_db(ride_i), base_ride_db - 12.0))

	s.music_duck_mode = "6db"
	s.set_music_playing(true)
	check("meeting 12 dB dominates music 6 dB on Ambience",
		is_equal_approx(AudioServer.get_bus_volume_db(amb_i), base_amb_db - 12.0))

	s.music_duck_mode = "18db"
	s.apply_audio()
	check("music 18 dB dominates meeting 12 dB on Ambience while Ride stays at 12 dB",
		is_equal_approx(AudioServer.get_bus_volume_db(amb_i), base_amb_db - 18.0)
		and is_equal_approx(AudioServer.get_bus_volume_db(ride_i), base_ride_db - 12.0))

	s.music_duck_mode = "6db"
	s.set_audio_duck(0.0)
	check("ending meeting while music plays preserves music 6 dB duck on Ambience",
		is_equal_approx(AudioServer.get_bus_volume_db(amb_i), base_amb_db - 6.0)
		and is_equal_approx(AudioServer.get_bus_volume_db(ride_i), base_ride_db))

	s.set_music_playing(false)
	check("ending both meeting and music restores exact baseline audio",
		not AudioServer.is_bus_mute(amb_i)
		and is_equal_approx(AudioServer.get_bus_volume_db(amb_i), base_amb_db)
		and is_equal_approx(AudioServer.get_bus_volume_db(ride_i), base_ride_db)
		and is_equal_approx(AudioServer.get_bus_volume_db(cues_i), base_cues_db))

	var tmp := OS.get_cache_dir().path_join("indora_test_music_audio.cfg")
	s.music_duck_mode = "18db"
	s.music_keep_ride = false
	s.music_keep_cues = true
	s.set_music_playing(true)
	s.set_audio_duck(9.0)
	s.save_settings(tmp)
	var s2: Node = SettingsScript.new()
	s2.transient = true
	s2.load_settings(tmp)
	check("music ducking settings persist round-trip without persisting transient state",
		s2.music_duck_mode == "18db" and not s2.music_keep_ride and s2.music_keep_cues
		and not s2.music_playing and is_equal_approx(s2.audio_duck_db, 0.0))
	DirAccess.remove_absolute(tmp)
	s.set_music_playing(false)
	s.set_audio_duck(0.0)
	s2.free()
	s.free()


func _test_rider_phone_pose() -> void:
	var av := RiderAvatar.new()
	get_root().add_child(av)
	for i in 30:
		av.animate(9.0, 86.0, 1.0 / 60.0, 180.0, 0.0, 0.0, 0.0)
	check("rider starts with phone stowed and both hands on bars",
		not av.phone_open and not av._phone_node.visible and av._p_on_bar[0] > 0.95 and av._p_on_bar[1] > 0.95)

	av.set_phone_open(true)
	for i in 60:
		av.animate(9.0, 86.0, 1.0 / 60.0, 180.0, 0.0, 0.0, 0.0)
	check("rider pulls out glowing 3D phone in right hand while left stays on bar",
		av.phone_open and av._phone_node.visible and av._phone_blend > 0.98
		and av._p_on_bar[1] < 0.05 and av._p_on_bar[0] > 0.95,
		"blend=%.2f on_bar=[%.2f, %.2f]" % [av._phone_blend, av._p_on_bar[0], av._p_on_bar[1]])

	av.set_phone_open(false)
	for i in 60:
		av.animate(9.0, 86.0, 1.0 / 60.0, 180.0, 0.0, 0.0, 0.0)
	check("rider stows phone and returns right hand to bar",
		not av.phone_open and not av._phone_node.visible and av._phone_blend < 0.02 and av._p_on_bar[1] > 0.95)
	av.queue_free()


func _test_phone_ui() -> void:
	var sys := SystemMedia.new()
	sys.enabled = false
	get_root().add_child(sys)
	var phone := RidePhone.new()
	get_root().add_child(phone)
	phone.bind_media(sys)
	check("phone without a player shows nothing playing", phone._now_title != null and phone._now_title.text == phone.tr("MUSIC_NOTHING_PLAYING"))

	sys.enabled = true
	sys._backend = "gdbus"
	sys.playback = {
		active = true, is_playing = true, progress_ms = 20000,
		device_id = "org.mpris.MediaPlayer2.vlc", device_name = "Vlc", device_type = "System", volume = 70,
		track = {id = "", uri = "", name = "Local Track", artist = "Local Artist", album = "FLAC", duration_ms = 180000, image = ""},
	}
	phone._on_system_playback(sys.playback)
	check("phone shows the track of the system's player",
		str((phone._playback.track as Dictionary).name) == "Local Track" and phone._now_title.text == "Local Track"
		and phone._now_art != null and phone._now_art.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_CENTERED)
	var game := MediaGame.new()
	game.system_media = sys
	check("the volume slider shows the volume of the player", phone._now_vol_row.visible and phone._now_vol.value == 70.0
		and CompanionSnapshot._collect_media(game).get("volume") == 70)
	var cover := OS.get_cache_dir().path_join("indora_test_cover.png")
	Image.create(8, 8, false, Image.FORMAT_RGB8).save_png(cover)
	sys.playback.track.image = "file://" + cover
	sys.playback.volume = -1
	phone._on_system_playback(sys.playback)
	await process_frame
	check("the cover of the song is shown", phone._now_art.visible and not phone._now_art_fallback.visible)
	check("no volume slider for a player that does not tell its volume, nor on the companion page",
		not phone._now_vol_row.visible and not CompanionSnapshot._collect_media(game).has("volume"))
	game.free()
	phone.open_phone()
	phone._on_system_playback(sys.playback)
	phone.close_phone()
	check("the song is on the pill again right after closing the phone", phone._pill.visible)
	var played := sys.playback
	sys.playback = {source = "system", active = false, is_playing = false}
	phone._on_system_playback(sys.playback)
	check("the cover goes with the music", not phone._now_art.visible and phone._now_art_fallback.visible)
	sys.playback = played
	phone._on_system_playback(sys.playback)
	DirAccess.remove_absolute(cover)
	check("covers: only local files and https addresses are read",
		await sys.load_cover("") == null and await sys.load_cover("http://127.0.0.1/a.png") == null and await sys.load_cover("file:///none.png") == null)

	var events: Array[bool] = []
	phone.opened_changed.connect(func(v: bool) -> void: events.append(v))
	check("phone starts closed", not phone.is_open())
	phone.open_phone()
	check("phone opens and emits opened_changed(true)", phone.is_open() and events == [true])
	check("music has two pages", phone._tab_btns.size() == 2)

	phone.enable_demo_mode(false)
	var active_outs := phone._audio_outputs.filter(func(d: Dictionary) -> bool: return bool(d.get("is_active", false))).size()
	check("demo mode has tracks and audio outputs", phone._demo_tracks.size() >= 3 and phone._audio_outputs.size() >= 3 and active_outs == 1)
	phone.select_music_tab(RidePhone.TAB_DEVICES)
	check("the devices page keeps the player bar", phone._mini_bar.visible)
	phone._select_audio_output(phone._audio_outputs[1])
	check("selecting demo audio output updates active output device",
		not bool(phone._audio_outputs[0].is_active) and bool(phone._audio_outputs[1].is_active))
	phone.select_music_tab(RidePhone.TAB_NOW)
	var first_track := str((phone._playback.track as Dictionary).name)
	phone._on_next()
	var second_track := str((phone._playback.track as Dictionary).name)
	check("next track advances active song", second_track != "" and second_track != first_track,
		"%s -> %s" % [first_track, second_track])
	phone._on_prev()
	check("previous track goes back", str((phone._playback.track as Dictionary).name) == first_track)
	phone._on_toggle_play()
	check("toggle play pauses playback", not bool(phone._playback.is_playing))
	phone.close_phone()
	check("phone closes cleanly", not phone.is_open() and events == [true, false])
	phone.queue_free()
	sys.queue_free()


class MediaGame extends Node:
	var system_media: SystemMedia


class SlowHomeAssistant extends HaApi:
	func is_configured() -> bool:
		return true

	func fetch_automations() -> Dictionary:
		await get_tree().create_timer(0.05).timeout
		connected = true
		automations.assign([{entity_id = "automation.fan", name = "Fan", state = "on", last_triggered = "", mode = "single"}])
		automations_updated.emit(automations)
		return {ok = true, items = automations, error = ""}


## What somebody types or has scrolled to stays while the page gets new data.
func _test_phone_pages() -> void:
	var ha := SlowHomeAssistant.new()
	ha.transient = true
	get_root().add_child(ha)
	var ctrl := MeetingControl.new()
	ctrl.enabled = false
	get_root().add_child(ctrl)
	var cal := MeetingCalendar.new()
	get_root().add_child(cal)
	var phone := RidePhone.new()
	get_root().add_child(phone)
	phone.bind_home_assistant(ha, null)
	phone.bind_meetings(ctrl, cal)
	phone.open_phone()

	phone.select_app(1)
	phone._ha_search_edit.grab_focus()
	phone._ha_search_edit.text = "fa"
	phone._ha_search_edit.text_changed.emit("fa")
	await create_timer(0.15).timeout
	check("the search goes on when the automations arrive", phone.is_typing() and phone._ha_search_edit.text == "fa"
		and phone._ha_list_box.get_child_count() == 1 and phone._acct_lbl.text.begins_with("●"), phone._acct_lbl.text)

	phone.select_app(2)
	phone._meet_view._paste_edit.grab_focus()
	phone._meet_view._paste_edit.text = "https://teams"
	phone._meet_view._paste_edit.caret_column = 5
	phone._on_meet_changed()
	phone._on_meet_cal_updated([])
	check("typing a meeting link goes on when the meetings change", phone.is_typing()
		and phone._meet_view._paste_edit.text == "https://teams" and phone._meet_view._paste_edit.caret_column == 5)
	ctrl.set_demo_meeting(true)
	check("the page follows into a meeting", phone._meet_view._leave_btn != null and phone._acct_lbl.text.begins_with("●"))
	phone._meet_view._on_leave_pressed()
	phone._on_meet_changed()
	var armed: Color = phone._meet_view._leave_btn.get_theme_stylebox("normal").bg_color
	phone._meet_view._process(60.0)
	check("the button to leave calms down again", phone._meet_view._leave_btn.get_theme_stylebox("normal").bg_color != armed
		and phone._meet_view._leave_btn.text.ends_with(phone.tr("MEET_BTN_LEAVE")))
	ctrl.end_demo()
	check("and out of it", phone._meet_view._leave_btn == null and phone._meet_view._paste_edit.text == "")

	var sys := SystemMedia.new()
	sys.enabled = false
	get_root().add_child(sys)
	phone.bind_media(sys)
	phone.select_app(0)
	phone.select_music_tab(RidePhone.TAB_DEVICES)
	var outputs: Array[Dictionary] = []
	for i in 12:
		outputs.append({id = str(i), name = "Output %d" % i, kind = "Speaker", scope = "system", is_active = i == 0})
	phone._on_audio_outputs_updated(outputs)
	await process_frame
	await process_frame
	var scroll: ScrollContainer = phone._dev_list_box.get_parent()
	scroll.scroll_vertical = 150
	var last := phone._dev_list_box.get_child(-2)
	phone._on_system_playback({})
	check("reading the player again leaves the list of devices alone", is_instance_valid(last) and last.is_inside_tree())
	sys.players = [{id = "vlc", name = "Vlc", type = "System", is_active = true, volume = -1, source = "system"}] as Array[Dictionary]
	phone._on_system_playback({})
	outputs[1].is_active = true
	phone._on_audio_outputs_updated(outputs)
	await process_frame
	await process_frame
	var names: Array = phone._dev_list_box.find_children("*", "Button", true, false).map(func(b: Button) -> String: return b.text)
	check("a new player comes into the list, which stays where it was", scroll.is_inside_tree() and scroll.scroll_vertical == 150
		and names.any(func(n: String) -> bool: return n.contains("Vlc") and not n.contains("%")), str(scroll.scroll_vertical))

	for i in 60:
		phone._process(1.0 / 60.0)
	var old_size := get_root().size
	get_root().size = Vector2i(2560, 1080)
	await process_frame
	var room := phone.get_viewport_rect().size - phone._phone.position - phone._phone.size
	check("the phone stays in the corner when the window changes its shape", room.is_equal_approx(Vector2(28, 28)), str(room))
	get_root().size = old_size
	for n: Node in [phone, ctrl, cal, ha, sys]:
		n.queue_free()
	await process_frame


func _test_phone_demo_end() -> void:
	var sys := SystemMedia.new()
	sys.enabled = false
	var ctrl := MeetingControl.new()
	ctrl.enabled = false
	var ha := SlowHomeAssistant.new()
	ha.transient = true
	var cal := MeetingCalendar.new()
	var phone := RidePhone.new()
	for n: Node in [sys, ctrl, ha, cal, phone]:
		get_root().add_child(n)
	phone.bind_media(sys)
	phone.bind_meetings(ctrl, cal)
	phone.bind_home_assistant(ha, null)
	phone.open_phone()
	phone.enable_demo_mode()
	ctrl.set_demo_meeting(true)
	sys.enabled = true
	sys._backend = "gdbus"
	sys.playback = {active = true, is_playing = true, device_name = "Vlc", volume = 70, track = {name = "My song", artist = "Me", duration_ms = 1000}}
	phone.close_phone()
	check("the demo is over when the phone is put away", phone._now_title.text == "My song" and phone._pill_label.text.begins_with("My song")
		and phone._audio_outputs.is_empty() and phone._ha_automations.is_empty()
		and not ctrl.demo and not bool(ctrl.state.get("in_meeting", false)))
	phone.open_phone()
	phone.select_app(2)
	check("then the phone shows the rider's own meetings", not phone._meet_view.demo and phone._meet_view._leave_btn == null)
	for n: Node in [phone, ctrl, cal, ha, sys]:
		n.queue_free()
	await process_frame
