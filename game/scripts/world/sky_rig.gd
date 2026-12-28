# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name SkyRig
extends Node3D
## Sun, physical sky, fog and post-processing with a time-of-day control.

@export_range(0.0, 24.0) var hour := 19.4:
	set(v):
		hour = fposmod(v, 24.0)
		if is_inside_tree():
			_apply()
@export var auto_advance := false
@export var minutes_per_second := 2.0

var sun: DirectionalLight3D
var env: Environment
var sky_mat: ShaderMaterial
var fantasy := false   # WorldStyle.FANTASY: pastel sky, a ringed planet, stars and aurora at dusk
var volcano := false   # WorldStyle.VOLCANO: midnight sun, low and golden all day, never setting
var sun_elevation := 0.0   # current sun elevation in degrees (updated in _apply)
## From Weather: cloud over the whole sky (softer sun, less colour), and haze (thicker fog).
var overcast := 0.0:
	set(v):
		overcast = clampf(v, 0.0, 1.0)
		_weather_changed()
var haze := 0.0:
	set(v):
		haze = clampf(v, 0.0, 1.0)
		_weather_changed()
## Distance fog before haze and morning mist; Quality sets it.
var fog_base := 0.00012:
	set(v):
		fog_base = v
		_weather_changed()

const SKY_SHADER := preload("res://shaders/sky_clouds.gdshader")
const CLOUD_SHAPE := preload("res://assets/sky/cloud_shape.png")
const CLOUD_DETAIL := preload("res://assets/sky/cloud_detail.png")
## Mean ground colour of the valley, the enchanted realm and the volcanic coast, and
## how much of the sun on it comes back up (shaders: ground_bounce).
const GROUND_VALLEY := Color(0.09, 0.115, 0.045)   # linear
const GROUND_FANTASY := Color(0.1, 0.13, 0.06)
const GROUND_VOLCANO := Color(0.05, 0.045, 0.042)
const BOUNCE := 1.0

## 0 = clear sky, ~0.45 = fair-weather cumulus, 0.8 = mostly cloudy.
@export_range(0.0, 1.0) var cloud_coverage := 0.45:
	set(v):
		cloud_coverage = v
		if sky_mat:
			sky_mat.set_shader_parameter("coverage", _coverage())
			_set_cloud_globals()


func _ready() -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 600.0
	sun.directional_shadow_split_1 = 0.04
	sun.directional_shadow_split_2 = 0.15
	sun.directional_shadow_split_3 = 0.45
	sun.shadow_blur = 1.2
	_soften_shadows()
	sun.light_volumetric_fog_energy = 1.1
	add_child(sun)

	sky_mat = ShaderMaterial.new()
	sky_mat.shader = SKY_SHADER
	sky_mat.set_shader_parameter("cloud_shape", CLOUD_SHAPE)
	sky_mat.set_shader_parameter("cloud_detail", CLOUD_DETAIL)
	sky_mat.set_shader_parameter("weather_tex", _weather_texture())
	sky_mat.set_shader_parameter("coverage", _coverage())
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.process_mode = Sky.PROCESS_MODE_REALTIME
	sky.radiance_size = Sky.RADIANCE_SIZE_256

	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.0
	env.ssao_enabled = Quality.forward_plus()
	env.ssao_radius = 0.8   # small: grass at the road's edge, wheels, the foot of walls
	env.ssao_intensity = 2.0
	env.ssil_enabled = Quality.forward_plus()
	env.ssr_enabled = Quality.forward_plus()     # mainly for the lake (only glossy surfaces use it)
	env.ssr_max_steps = 48
	env.ssr_fade_in = 0.15
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.6
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.2
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.00012
	env.fog_sky_affect = 0.25
	env.fog_aerial_perspective = 0.92
	env.fog_sun_scatter = 0.08
	env.fog_height = 60.0
	env.fog_height_density = 0.0008
	env.volumetric_fog_enabled = Quality.forward_plus()
	env.volumetric_fog_density = 0.004
	env.volumetric_fog_length = 180.0
	env.volumetric_fog_anisotropy = 0.4
	env.volumetric_fog_ambient_inject = 0.25
	env.volumetric_fog_sky_affect = 0.0
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.12
	env.adjustment_contrast = 1.06
	env.adjustment_color_correction = ColorGrade.cube(WorldStyle.VALLEY)
	_set_cloud_globals()
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	_apply()


## Sky and grading for a world style (see WorldStyle).
func set_style(style: String) -> void:
	fantasy = style == WorldStyle.FANTASY
	volcano = style == WorldStyle.VOLCANO
	if sky_mat == null:
		return
	sky_mat.set_shader_parameter("fantasy", 1.0 if fantasy else 0.0)
	sky_mat.set_shader_parameter("planet_dir", Vector3(0.3, 0.4, -0.87).normalized())
	sky_mat.set_shader_parameter("moon_dir", Vector3(-0.5, 0.42, 0.76).normalized())
	sky_mat.set_shader_parameter("rayleigh_color", Color(0.29, 0.4, 0.62) if fantasy else (Color(0.28, 0.41, 0.6) if volcano else Color(0.2, 0.39, 0.66)))
	sky_mat.set_shader_parameter("mie_color", Color(0.95, 0.68, 0.7) if fantasy else (Color(1.0, 0.8, 0.62) if volcano else Color(0.85, 0.75, 0.62)))
	env.adjustment_color_correction = ColorGrade.cube(style)
	env.glow_intensity = 0.7 if volcano else 0.55
	env.glow_bloom = 0.02
	env.glow_hdr_threshold = 1.5   # lamps, lava and the sun, not a sunlit jersey
	_apply()


## Sun elevation in degrees for the current hour and world style.
func elevation_deg() -> float:
	if volcano:
		var ph := (hour - 1.0) / 24.0 * TAU
		return lerpf(3.5, 31.0, 0.5 - 0.5 * cos(ph))
	if hour < 6.0 or hour > 21.0:
		# On below the horizon at the same pace, so dusk and dawn have no jump.
		return maxf(-8.0, -12.0 * (hour - 21.0 if hour > 21.0 else (6.0 - hour if hour > 3.0 else 9.0)))
	var day_t := (hour - 6.0) / 15.0
	return sin(day_t * PI) * 58.0


## Towards the moon of a clear night: it crosses the sky while the sun is down.
func moon_dir() -> Vector3:
	if fantasy:
		return Vector3(-0.5, 0.42, 0.76).normalized()
	var t := fposmod(hour - 21.0, 24.0) / 9.0   # 0 at dusk .. 1 at dawn
	var az := lerpf(deg_to_rad(120.0), deg_to_rad(250.0), clampf(t, 0.0, 1.0))
	var el := deg_to_rad(24.0 + 22.0 * sin(clampf(t, 0.0, 1.0) * PI))
	return Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el))


## True once the sun reaches the horizon / night (always false under volcano's midnight sun).
func is_night() -> bool:
	return elevation_deg() <= 2.0


## Lean sky for integrated GPUs (Low): a small reflection cube map that is made anew
## every few seconds, not in every frame (see sky_clouds.gdshader). Shadows get hard
## edges: soft ones are drawn as random dots that only a temporal pass blends together.
var lean := false:
	set(v):
		lean = v
		_soften_shadows()
		if env == null:
			return
		if v:
			env.sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
			env.sky.radiance_size = Sky.RADIANCE_SIZE_64
		else:
			env.sky.radiance_size = Sky.RADIANCE_SIZE_256
			env.sky.process_mode = Sky.PROCESS_MODE_REALTIME


func _soften_shadows() -> void:
	if sun:
		sun.light_angular_distance = 0.0 if lean else lerpf(0.6, 2.4, overcast)


const REFRESH_S := 5.0
var _rollover: float = ProjectSettings.get_setting("rendering/limits/time/time_rollover_secs")   # as the shaders' TIME
var _refresh := 0.0


func _update_lean(delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	var eye := cam.global_position if cam else Vector3.ZERO
	RenderingServer.global_shader_parameter_set("sky_eye", Vector4(eye.x, eye.y, eye.z, fmod(Time.get_ticks_msec() * 0.001, _rollover)))
	_refresh -= delta
	if _refresh <= 0.0:
		_refresh = REFRESH_S
		sky_mat.set_shader_parameter("coverage", _coverage())   # any change renews the cube map


func _process(delta: float) -> void:
	if lean:
		_update_lean(delta)
	if auto_advance:
		hour = hour + delta * minutes_per_second / 60.0


## The sky's cloud cover: the set value, covered over by rain cloud.
func _coverage() -> float:
	return lerpf(cloud_coverage, 0.92, overcast)


func _weather_changed() -> void:
	if env == null or sky_mat == null:
		return
	sky_mat.set_shader_parameter("coverage", _coverage())
	_set_cloud_globals()
	_apply()


func _apply() -> void:
	# Sun path: rises in the east (+X) at 6:00, sets in the west at 21:00 (summer).
	var day_t := (hour - 6.0) / 15.0
	var e := elevation_deg()
	var elevation := deg_to_rad(e)
	var azimuth := lerpf(deg_to_rad(80.0), deg_to_rad(285.0), clampf(day_t, 0.0, 1.0))
	if volcano:
		# Midnight sun: it circles the sky, lowest (just above the sea) at one in the
		# morning, highest over the mountains at one in the afternoon.
		azimuth = (hour - 1.0) / 24.0 * TAU
	var dir := Vector3(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation))
	# Once the sun is down, the one shadow-casting light is the moon.
	var night := 1.0 - smoothstep(-8.0, -3.0, e)
	if night > 0.0:
		dir = moon_dir()
		elevation = asin(dir.y)
	sun.look_at_from_position(Vector3.ZERO, -dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.FORWARD)
	_set_horizon_sun(dir, elevation)
	RenderingServer.global_shader_parameter_set("hz_sun_dir", dir)
	sun_elevation = e
	var low := 1.0 - smoothstep(2.0, 25.0, e)
	sky_mat.set_shader_parameter("moonlight", night)
	sky_mat.set_shader_parameter("stars", 1.0 - smoothstep(-6.0, 1.0, e))
	var warm := Color(1.0, 0.5, 0.36) if fantasy else Color(1.0, 0.56, 0.28)
	var noon := Color(1.0, 0.95, 0.92) if fantasy else (Color(1.0, 0.94, 0.86) if volcano else Color(1.0, 0.96, 0.9))
	sun.light_color = noon.lerp(warm, low)
	# Sun against sky fill about as outdoors: shaded sides clearly darker, so the
	# land has form (a strong fill made everything look evenly lit).
	sun.light_energy = lerpf(3.0, 3.6, low) * smoothstep(-3.0, 2.0, e)
	if night > 0.0:
		sun.light_color = Color(0.62, 0.76, 1.0)
		sun.light_energy = 0.42 * night
	# Under rain cloud the light is diffuse: the sun weakens and its shadows soften.
	sun.light_energy *= 1.0 - 0.62 * overcast
	sun.shadow_opacity = 1.0 - 0.55 * overcast
	_soften_shadows()
	sky_mat.set_shader_parameter("sun_disk_scale", lerpf(1.4, 0.02, smoothstep(0.3, 0.8, overcast)))   # no disc through cloud
	sky_mat.set_shader_parameter("mie", lerpf(0.005, 0.0016, overcast))   # and little glow round the sun
	sky_mat.set_shader_parameter("mie_eccentricity", lerpf(0.85, 0.6, overcast))
	var ground := GROUND_VOLCANO if volcano else (GROUND_FANTASY if fantasy else GROUND_VALLEY)
	var back := sun.light_color.srgb_to_linear() * ground * sun.light_energy * clampf(sin(elevation), 0.0, 1.0) * BOUNCE * (1.0 - night)
	RenderingServer.global_shader_parameter_set("gt_bounce", Vector3(back.r, back.g, back.b))
	# Aerial perspective takes the haze colour from the sky in each view direction
	# (warm towards the sun, blue away from it); this is only the small remainder.
	env.fog_light_color = Color(0.55, 0.64, 0.78).lerp(Color(0.6, 0.6, 0.68), low)
	env.volumetric_fog_albedo = Color(1, 1, 1).lerp(Color(1.0, 0.8, 0.6), low)
	# Volumetric fog only for depth and sun shafts near the rider: everything past
	# its range takes the far value, so it stays thin and distance is left to the
	# aerial perspective of the height fog.
	env.volumetric_fog_density = lerpf(0.00006, 0.00028, low)
	# Fill light: part from the sky (direction and colour), part a blue skylight of
	# its own, because the energy only applies to the colour, never to the sky part.
	env.ambient_light_sky_contribution = 0.5
	env.ambient_light_color = Color(0.8, 0.85, 0.92).lerp(Color(0.7, 0.7, 0.84), low)
	env.ambient_light_energy = lerpf(0.78, 0.82, low)
	env.background_energy_multiplier = lerpf(1.3, 1.2, low)
	env.tonemap_exposure = lerpf(1.32, 1.3, low)
	# Contrast pivots around mid grey: crisp by day, softer in the low sun so the
	# shaded land doesn't sink to black.
	env.tonemap_agx_contrast = lerpf(1.48, 1.32, low)
	env.adjustment_saturation = lerpf(1.08, 1.18, low)
	if night > 0.0:
		# Eyes see little colour by moonlight, and that towards blue.
		env.adjustment_saturation = lerpf(env.adjustment_saturation, 0.82, night)
		env.ambient_light_color = env.ambient_light_color.lerp(Color(0.42, 0.56, 0.95), night)
		env.ambient_light_energy = lerpf(env.ambient_light_energy, 0.7, night)
		env.fog_light_color = env.fog_light_color.lerp(Color(0.05, 0.07, 0.13), night)
		env.volumetric_fog_albedo = env.volumetric_fog_albedo.lerp(Color(0.7, 0.8, 1.0), night)
	if volcano:   # warm haze in the low sun
		env.fog_light_color = Color(0.62, 0.63, 0.68).lerp(Color(0.7, 0.63, 0.6), low)
		env.volumetric_fog_albedo = Color(1.0, 0.92, 0.82).lerp(Color(1.0, 0.78, 0.6), low)
		env.adjustment_saturation = lerpf(1.1, 1.2, low)
	if fantasy:
		env.fog_light_color = Color(0.62, 0.62, 0.86).lerp(Color(0.74, 0.6, 0.78), low)
		env.volumetric_fog_albedo = Color(0.95, 0.92, 1.0).lerp(Color(1.0, 0.75, 0.78), low)
		env.adjustment_saturation = lerpf(1.06, 1.1, low)
		env.tonemap_exposure = lerpf(1.1, 1.3, night)   # bright blossom and grass: less than elsewhere
		# Night things show when the sun is low: stars, aurora; the planet glows brighter.
		sky_mat.set_shader_parameter("stars", 1.0 - smoothstep(-6.0, 4.0, e))
		sky_mat.set_shader_parameter("aurora", 1.0 - smoothstep(-4.0, 9.0, e))
		sky_mat.set_shader_parameter("daylight", smoothstep(-4.0, 20.0, e))
	# Weather: cloud and haze take colour out and thicken the fog; in the valley a mist
	# lies on the morning (5 to 9 o'clock) and burns off.
	var mist := 0.0 if fantasy or volcano else smoothstep(4.5, 5.5, hour) * (1.0 - smoothstep(8.0, 9.6, hour))
	env.adjustment_saturation *= 1.0 - 0.24 * overcast - 0.12 * haze
	env.fog_density = fog_base + 0.0005 * haze + 0.00012 * mist
	env.fog_sky_affect = 0.25 + 0.5 * haze + 0.2 * mist   # the sky whitens too
	env.fog_height_density = 0.0008 + 0.0018 * mist
	env.volumetric_fog_density *= 1.0 + 2.0 * haze + 1.0 * mist
	env.fog_light_color = env.fog_light_color.lerp(Color(0.66, 0.69, 0.74), clampf(0.6 * overcast + 0.4 * haze, 0.0, 1.0) * (1.0 - night))


## Feeds the terrain horizon maps: which of the 16 baked directions the sun is in.
func _set_horizon_sun(dir: Vector3, elevation: float) -> void:
	var phi := fposmod(atan2(dir.z, dir.x), TAU)
	var f := phi / TAU * 16.0
	var i0 := floori(f) % 16
	var t := f - floorf(f)
	var w := PackedFloat32Array()
	w.resize(16)
	w[i0] += 1.0 - t
	w[(i0 + 1) % 16] += t
	for k in 4:
		RenderingServer.global_shader_parameter_set("hz_w%d" % k, Vector4(w[4 * k], w[4 * k + 1], w[4 * k + 2], w[4 * k + 3]))
	RenderingServer.global_shader_parameter_set("hz_sun_elev", elevation)

func _weather_texture() -> NoiseTexture2D:
	var n := FastNoiseLite.new()
	n.seed = 31
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.frequency = 0.008
	n.fractal_octaves = 3
	var t := NoiseTexture2D.new()
	t.noise = n
	t.width = 512
	t.height = 512
	t.seamless = true
	t.generate_mipmaps = true
	return t


## Cloud shadows on terrain, trees and road use the same noise as the sky.
func _set_cloud_globals() -> void:
	var wind := Vector2(9.0, 3.0)   # matches the sky shader's default "wind"
	RenderingServer.global_shader_parameter_set("cl_weather", sky_mat.get_shader_parameter("weather_tex"))
	RenderingServer.global_shader_parameter_set("cl_shape", CLOUD_SHAPE)
	RenderingServer.global_shader_parameter_set("cl_params", Vector4(wind.x, wind.y, _coverage(), 0.75 if _coverage() > 0.02 else 0.0))
	RenderingServer.global_shader_parameter_set("cl_scales", Vector4(36000.0, 7200.0, 2300.0, 0.0))
