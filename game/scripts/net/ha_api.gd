# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name HaApi
extends Node
## Home Assistant REST API client for listing automations and toggling or
## triggering them from the in-ride smartphone.
##
## Credentials (Home Assistant Long-Lived Access Token + optional MQTT broker
## password) are stored locally in user://home_assistant.cfg (skipped when
## transient == true).

signal status_changed
signal automations_updated(items: Array)

const PATH := "user://home_assistant.cfg"
const TIMEOUT := 10.0

var base_url := ""
var token := ""
var mqtt_password := ""
var transient := false
var connected := false
var last_error := ""
var automations: Array[Dictionary] = []


func _ready() -> void:
	if not transient:
		_load_secrets()


func is_configured() -> bool:
	return check_url(base_url) == "" and token.strip_edges().length() >= 10


static func check_url(url: String) -> String:
	var u := url.strip_edges()
	if u == "":
		return "HA_ERR_NO_URL"
	if u.begins_with("https://") or u.begins_with("http://"):
		var rest := u.get_slice("://", 1)
		if rest != "" and not rest.begins_with("/"):
			return ""
	return "HA_ERR_BAD_URL"


func save_secrets() -> void:
	if transient:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("ha", "token", token.strip_edges())
	cfg.set_value("mqtt", "password", mqtt_password)
	cfg.save(PATH)


func _load_secrets() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	token = str(cfg.get_value("ha", "token", ""))
	mqtt_password = str(cfg.get_value("mqtt", "password", ""))


func clear_credentials() -> void:
	token = ""
	connected = false
	last_error = ""
	automations.clear()
	save_secrets()
	status_changed.emit()


## Verifies connectivity & token via GET /api/, then fetches automations.
func test_connection() -> Dictionary:
	var r := await _call(HTTPClient.METHOD_GET, "/api/")
	if not bool(r.ok):
		connected = false
		last_error = str(r.error)
		status_changed.emit()
		return r
	connected = true
	last_error = ""
	var ra := await fetch_automations()
	status_changed.emit()
	return ra


func fetch_automations() -> Dictionary:
	var r := await _call(HTTPClient.METHOD_GET, "/api/states")
	if not bool(r.ok):
		connected = false
		last_error = str(r.error)
		status_changed.emit()
		return r
	connected = true
	last_error = ""
	automations = normalize_automations(r.body)
	automations_updated.emit(automations)
	status_changed.emit()
	return {ok = true, items = automations, error = ""}


func set_automation_enabled(entity_id: String, enabled: bool) -> Dictionary:
	var svc := "turn_on" if enabled else "turn_off"
	var r := await _call(HTTPClient.METHOD_POST, "/api/services/automation/" + svc, {"entity_id": entity_id})
	if bool(r.ok):
		for a: Dictionary in automations:
			if str(a.entity_id) == entity_id:
				a.state = "on" if enabled else "off"
				break
		automations_updated.emit(automations)
	return r


func toggle_automation(entity_id: String) -> Dictionary:
	var r := await _call(HTTPClient.METHOD_POST, "/api/services/automation/toggle", {"entity_id": entity_id})
	if bool(r.ok):
		for a: Dictionary in automations:
			if str(a.entity_id) == entity_id:
				a.state = "off" if str(a.state) == "on" else "on"
				break
		automations_updated.emit(automations)
	return r


func trigger_automation(entity_id: String) -> Dictionary:
	return await _call(HTTPClient.METHOD_POST, "/api/services/automation/trigger", {
		"entity_id": entity_id,
		"skip_condition": false,
	})


## Filters a Home Assistant /api/states JSON array down to `automation.*`
## entities and sorts them alphabetically by friendly name.
static func normalize_automations(raw: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not (raw is Array):
		return out
	for it: Variant in (raw as Array):
		if not (it is Dictionary):
			continue
		var d: Dictionary = it
		var eid := str(d.get("entity_id", ""))
		if not eid.begins_with("automation."):
			continue
		var attrs: Dictionary = d.get("attributes", {}) if d.get("attributes") is Dictionary else {}
		var fname := str(attrs.get("friendly_name", "")).strip_edges()
		if fname == "":
			fname = eid.trim_prefix("automation.").replace("_", " ").capitalize()
		var lt_val: Variant = attrs.get("last_triggered")
		var last_tr := str(lt_val) if lt_val != null else ""
		if last_tr == "null" or last_tr == "<null>":
			last_tr = ""
		out.append({
			entity_id = eid,
			name = fname,
			state = str(d.get("state", "off")).to_lower(),
			last_triggered = last_tr,
			mode = str(attrs.get("mode", "single")),
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.name).to_lower() < str(b.name).to_lower())
	return out


func _call(method: HTTPClient.Method, path: String, body: Variant = null) -> Dictionary:
	var why := check_url(base_url)
	if why != "":
		return {ok = false, code = 0, body = null, error = tr(why)}
	var tok := token.strip_edges()
	if tok.length() < 10:
		return {ok = false, code = 401, body = null, error = tr("HA_ERR_NO_TOKEN")}
	var headers := PackedStringArray([
		"Authorization: Bearer " + tok,
		"Accept: application/json",
	])
	var payload := ""
	if body != null:
		headers.append("Content-Type: application/json")
		payload = JSON.stringify(body)
	var req := HTTPRequest.new()
	req.timeout = TIMEOUT
	add_child(req)
	var url := base_url.strip_edges().trim_suffix("/") + path
	var err := req.request(url, headers, method, payload)
	if err != OK:
		req.queue_free()
		return {ok = false, code = 0, body = null, error = tr("HA_ERR_NETWORK")}
	var res: Array = await req.request_completed
	req.queue_free()
	if int(res[0]) != HTTPRequest.RESULT_SUCCESS:
		return {ok = false, code = 0, body = null, error = tr("HA_ERR_NETWORK")}
	var code := int(res[1])
	var text := (res[3] as PackedByteArray).get_string_from_utf8()
	var parsed: Variant = JSON.parse_string(text) if (text.strip_edges().begins_with("{") or text.strip_edges().begins_with("[")) else null
	if code >= 200 and code < 300:
		return {ok = true, code = code, body = parsed, error = ""}
	if code == 401 or code == 403:
		return {ok = false, code = code, body = parsed, error = tr("HA_ERR_AUTH")}
	return {ok = false, code = code, body = parsed, error = "Home Assistant HTTP %d" % code}
