# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

class_name RiderStyle
## Turns a RiderProfile's kit into what the rider and bike shaders understand,
## and rasterises SVG overlays at runtime with Godot's own SVG loader (no
## external tools, works the same in exported builds).

const PRESET_PREFIX := "preset:"
const OVERLAY_SIZE := 512
const MAX_SVG_BYTES := 4 * 1024 * 1024
## The premade SVG overlays offered in the customiser, in menu order.
const OVERLAYS := [
	{id = "band", key = "OVERLAY_BAND"},
	{id = "stars", key = "OVERLAY_STARS"},
	{id = "checker", key = "OVERLAY_CHECKER"},
	{id = "bolt", key = "OVERLAY_BOLT"},
	{id = "waves", key = "OVERLAY_WAVES"},
]
const OVERLAY_SVG := {
	band = """<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
<rect y="186" width="512" height="140" fill="#14161c"/>
<rect y="196" width="512" height="66" fill="#f4f1e8"/>
<rect y="272" width="512" height="24" fill="#ff8a1f"/>
<rect y="306" width="512" height="10" fill="#f4f1e8"/>
</svg>""",
	stars = """<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
<path fill="#ffc21f" stroke="#14161c" stroke-width="5" stroke-linejoin="round" d="M7 250L15 285L49 291L19 309L23 344L-3 321L-35 336L-21 304L-45 278L-10 281ZM519 250L527 285L561 291L531 309L535 344L509 321L477 336L491 304L467 278L502 281ZM160 281L181 316L221 311L194 341L212 378L174 362L145 390L148 349L113 330L152 321ZM345 246L354 280L389 286L359 305L365 339L338 317L307 333L319 300L294 276L330 278ZM265 159L268 186L294 193L270 204L270 231L252 211L227 220L240 197L224 176L250 181ZM81 154L93 177L118 174L101 193L111 216L88 205L69 222L72 197L51 184L75 179ZM420 149L434 171L461 167L444 188L456 211L431 202L413 221L414 194L390 182L416 175Z"/>
<path fill="#f7f3e8" stroke="#14161c" stroke-width="4" stroke-linejoin="round" d="M90 392L95 405L109 406L98 415L102 428L90 420L78 428L82 415L71 406L85 405ZM260 418L263 434L278 437L264 444L266 460L254 449L240 455L247 441L237 430L252 432ZM427 388L434 401L448 399L438 409L444 422L431 416L421 426L422 412L410 405L424 402ZM172 88L176 102L190 104L178 111L180 125L169 116L157 123L162 110L152 100L166 101ZM338 78L344 89L356 89L347 98L352 109L341 104L331 112L333 99L322 92L335 90ZM0 84L4 95L15 95L6 102L9 113L0 107L-9 113L-6 102L-15 95L-4 95ZM512 84L516 95L527 95L518 102L521 113L512 107L503 113L506 102L497 95L508 95ZM256 35L259 42L266 43L260 47L262 55L256 51L250 55L252 47L246 43L253 42ZM86 30L88 37L96 37L90 41L92 48L86 44L80 48L82 41L76 37L84 37ZM430 23L431 31L439 32L432 36L433 44L427 39L420 42L423 35L418 29L426 30ZM170 220L173 228L181 228L175 234L177 242L170 237L163 242L165 234L159 228L167 228ZM345 389L348 396L355 397L349 401L351 409L345 405L339 409L341 401L335 397L342 396ZM20 458L23 466L31 466L25 472L27 480L20 475L13 480L15 472L9 466L17 466Z"/>
</svg>""",
	checker = """<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
<path fill="#f4f1e8" d="M45 45h6v6h-6zM109 45h6v6h-6zM173 45h6v6h-6zM237 45h6v6h-6zM301 45h6v6h-6zM365 45h6v6h-6zM429 45h6v6h-6zM493 45h6v6h-6zM10 74h11v11h-11zM74 74h11v11h-11zM138 74h11v11h-11zM202 74h11v11h-11zM266 74h11v11h-11zM330 74h11v11h-11zM394 74h11v11h-11zM458 74h11v11h-11zM40 104h17v17h-17zM104 104h17v17h-17zM168 104h17v17h-17zM232 104h17v17h-17zM296 104h17v17h-17zM360 104h17v17h-17zM424 104h17v17h-17zM488 104h17v17h-17zM5 133h22v22h-22zM69 133h22v22h-22zM133 133h22v22h-22zM197 133h22v22h-22zM261 133h22v22h-22zM325 133h22v22h-22zM389 133h22v22h-22zM453 133h22v22h-22zM35 163h27v27h-27zM99 163h27v27h-27zM163 163h27v27h-27zM227 163h27v27h-27zM291 163h27v27h-27zM355 163h27v27h-27zM419 163h27v27h-27zM483 163h27v27h-27zM0 192h32v32h-32zM64 192h32v32h-32zM128 192h32v32h-32zM192 192h32v32h-32zM256 192h32v32h-32zM320 192h32v32h-32zM384 192h32v32h-32zM448 192h32v32h-32zM32 224h32v32h-32zM96 224h32v32h-32zM160 224h32v32h-32zM224 224h32v32h-32zM288 224h32v32h-32zM352 224h32v32h-32zM416 224h32v32h-32zM480 224h32v32h-32zM0 256h32v32h-32zM64 256h32v32h-32zM128 256h32v32h-32zM192 256h32v32h-32zM256 256h32v32h-32zM320 256h32v32h-32zM384 256h32v32h-32zM448 256h32v32h-32zM32 288h32v32h-32zM96 288h32v32h-32zM160 288h32v32h-32zM224 288h32v32h-32zM288 288h32v32h-32zM352 288h32v32h-32zM416 288h32v32h-32zM480 288h32v32h-32zM3 323h27v27h-27zM67 323h27v27h-27zM131 323h27v27h-27zM195 323h27v27h-27zM259 323h27v27h-27zM323 323h27v27h-27zM387 323h27v27h-27zM451 323h27v27h-27zM37 357h22v22h-22zM101 357h22v22h-22zM165 357h22v22h-22zM229 357h22v22h-22zM293 357h22v22h-22zM357 357h22v22h-22zM421 357h22v22h-22zM485 357h22v22h-22zM8 392h17v17h-17zM72 392h17v17h-17zM136 392h17v17h-17zM200 392h17v17h-17zM264 392h17v17h-17zM328 392h17v17h-17zM392 392h17v17h-17zM456 392h17v17h-17zM42 426h11v11h-11zM106 426h11v11h-11zM170 426h11v11h-11zM234 426h11v11h-11zM298 426h11v11h-11zM362 426h11v11h-11zM426 426h11v11h-11zM490 426h11v11h-11zM13 461h6v6h-6zM77 461h6v6h-6zM141 461h6v6h-6zM205 461h6v6h-6zM269 461h6v6h-6zM333 461h6v6h-6zM397 461h6v6h-6zM461 461h6v6h-6z"/>
<path fill="#14161c" d="M13 45h6v6h-6zM77 45h6v6h-6zM141 45h6v6h-6zM205 45h6v6h-6zM269 45h6v6h-6zM333 45h6v6h-6zM397 45h6v6h-6zM461 45h6v6h-6zM42 74h11v11h-11zM106 74h11v11h-11zM170 74h11v11h-11zM234 74h11v11h-11zM298 74h11v11h-11zM362 74h11v11h-11zM426 74h11v11h-11zM490 74h11v11h-11zM8 104h17v17h-17zM72 104h17v17h-17zM136 104h17v17h-17zM200 104h17v17h-17zM264 104h17v17h-17zM328 104h17v17h-17zM392 104h17v17h-17zM456 104h17v17h-17zM37 133h22v22h-22zM101 133h22v22h-22zM165 133h22v22h-22zM229 133h22v22h-22zM293 133h22v22h-22zM357 133h22v22h-22zM421 133h22v22h-22zM485 133h22v22h-22zM3 163h27v27h-27zM67 163h27v27h-27zM131 163h27v27h-27zM195 163h27v27h-27zM259 163h27v27h-27zM323 163h27v27h-27zM387 163h27v27h-27zM451 163h27v27h-27zM32 192h32v32h-32zM96 192h32v32h-32zM160 192h32v32h-32zM224 192h32v32h-32zM288 192h32v32h-32zM352 192h32v32h-32zM416 192h32v32h-32zM480 192h32v32h-32zM0 224h32v32h-32zM64 224h32v32h-32zM128 224h32v32h-32zM192 224h32v32h-32zM256 224h32v32h-32zM320 224h32v32h-32zM384 224h32v32h-32zM448 224h32v32h-32zM32 256h32v32h-32zM96 256h32v32h-32zM160 256h32v32h-32zM224 256h32v32h-32zM288 256h32v32h-32zM352 256h32v32h-32zM416 256h32v32h-32zM480 256h32v32h-32zM0 288h32v32h-32zM64 288h32v32h-32zM128 288h32v32h-32zM192 288h32v32h-32zM256 288h32v32h-32zM320 288h32v32h-32zM384 288h32v32h-32zM448 288h32v32h-32zM35 323h27v27h-27zM99 323h27v27h-27zM163 323h27v27h-27zM227 323h27v27h-27zM291 323h27v27h-27zM355 323h27v27h-27zM419 323h27v27h-27zM483 323h27v27h-27zM5 357h22v22h-22zM69 357h22v22h-22zM133 357h22v22h-22zM197 357h22v22h-22zM261 357h22v22h-22zM325 357h22v22h-22zM389 357h22v22h-22zM453 357h22v22h-22zM40 392h17v17h-17zM104 392h17v17h-17zM168 392h17v17h-17zM232 392h17v17h-17zM296 392h17v17h-17zM360 392h17v17h-17zM424 392h17v17h-17zM488 392h17v17h-17zM10 426h11v11h-11zM74 426h11v11h-11zM138 426h11v11h-11zM202 426h11v11h-11zM266 426h11v11h-11zM330 426h11v11h-11zM394 426h11v11h-11zM458 426h11v11h-11zM45 461h6v6h-6zM109 461h6v6h-6zM173 461h6v6h-6zM237 461h6v6h-6zM301 461h6v6h-6zM365 461h6v6h-6zM429 461h6v6h-6zM493 461h6v6h-6z"/>
</svg>""",
	bolt = """<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
<defs><linearGradient id="g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffe45c"/><stop offset="1" stop-color="#ff8a1f"/></linearGradient></defs>
<path d="M318 20L112 286L236 286L178 492L404 210L276 210Z" fill="#14161c" stroke="#14161c" stroke-width="26" stroke-linejoin="round"/>
<path d="M318 20L112 286L236 286L178 492L404 210L276 210Z" fill="url(#g)"/>
</svg>""",
	waves = """<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 512 512">
<path fill="#f4f1e8" d="M0 150C47 116 81 116 128 150C175 184 209 184 256 150C303 116 337 116 384 150C431 184 465 184 512 150L512 166C465 202 431 202 384 166C337 130 303 130 256 166C209 202 175 202 128 166C81 130 47 130 0 166Z"/>
<path fill="#5fd0d8" d="M0 166C47 130 81 130 128 166C175 202 209 202 256 166C303 130 337 130 384 166C431 202 465 202 512 166L512 224C465 254 431 254 384 224C337 194 303 194 256 224C209 254 175 254 128 224C81 194 47 194 0 224Z"/>
<path fill="#1c93ae" d="M0 224C47 194 81 194 128 224C175 254 209 254 256 224C303 194 337 194 384 224C431 254 465 254 512 224L512 290C465 314 431 314 384 290C337 266 303 266 256 290C209 314 175 314 128 290C81 266 47 266 0 290Z"/>
<path fill="#0d5170" d="M0 290C47 266 81 266 128 290C175 314 209 314 256 290C303 266 337 266 384 290C431 314 465 314 512 290L512 330C465 348 431 348 384 330C337 312 303 312 256 330C209 348 175 348 128 330C81 312 47 312 0 330Z"/>
<path fill="#f4f1e8" d="M0 346C47 328 81 328 128 346C175 364 209 364 256 346C303 328 337 328 384 346C431 364 465 364 512 346L512 356C465 372 431 372 384 356C337 340 303 340 256 356C209 372 175 372 128 356C81 340 47 340 0 356Z"/>
</svg>""",
}

static var _overlays := {}       # overlay spec -> Texture2D (or null if broken)


## Everything the rider/bike shaders need for a profile.
static func look(p: RiderProfile) -> Dictionary:
	return {
		jersey = p.jersey_color,
		jersey_accent = p.jersey_accent,
		jersey_pattern = RiderProfile.pattern_index(p.jersey_pattern),
		jersey_overlay_tex = resolve_overlay_texture(p.jersey_overlay),
		shorts = p.shorts_color,
		shorts_accent = p.shorts_accent,
		shorts_pattern = RiderProfile.pattern_index(p.shorts_pattern),
		shorts_overlay_tex = resolve_overlay_texture(p.shorts_overlay),
		bidon = p.bidon_color,
		bidon_accent = p.bidon_accent,
		bidon_pattern = RiderProfile.pattern_index(p.bidon_pattern),
		bidon_overlay_tex = resolve_overlay_texture(p.bidon_overlay),
		helmet = p.helmet_color,
		helmet_accent = p.helmet_accent,
		helmet_pattern = RiderProfile.pattern_index(p.helmet_pattern),
		helmet_overlay_tex = resolve_overlay_texture(p.helmet_overlay),
		bike_frame = p.bike_frame,
		bike_accent = p.bike_accent,
		bike_trim = p.bike_trim,
		bike_tyre = p.bike_tyre,
		bike_pattern = RiderProfile.pattern_index(p.bike_pattern),
		bike_overlay_tex = resolve_overlay_texture(p.bike_overlay),
		skin = RiderProfile.skin_color(p.skin),
	}


## A jersey-only look, for the traffic, pace partners and old callers.
static func from_kit(kit: int) -> Dictionary:
	return {jersey = RiderProfile.kit_color(kit)}


## "<builtin id>" -> the `preset:<id>` string stored in the profile.
static func preset_spec(id: String) -> String:
	return PRESET_PREFIX + id


static func preset_id(spec: String) -> String:
	return spec.trim_prefix(PRESET_PREFIX) if spec.begins_with(PRESET_PREFIX) else ""


## The texture of a profile's overlay setting. Presets are Godot SVG text
## rasterised once; custom files are read from disk as SVG and rasterised too.
static func resolve_overlay_texture(spec: String) -> Texture2D:
	if spec == "":
		return null
	if _overlays.has(spec):
		return _overlays[spec] as Texture2D
	var tex: Texture2D = null
	if spec.begins_with(PRESET_PREFIX):
		var id := preset_id(spec)
		if OVERLAY_SVG.has(id):
			tex = svg_texture(str(OVERLAY_SVG[id]))
	else:
		tex = load_custom_svg(spec)
	_overlays[spec] = tex
	return tex


## Loads (or re-loads) a custom SVG overlay from an absolute path. Returns null
## when the file is missing, too large, or Godot's SVG loader rejects it.
static func load_custom_svg(path: String) -> Texture2D:
	if path == "" or not FileAccess.file_exists(path):
		return null
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null or f.get_length() > MAX_SVG_BYTES:
		return null
	return svg_texture(f.get_as_text())


## Whether a print runs on past its picture: it touches both the left and the right
## edge, like a band or an all-over print. A single badge or logo does not.
static func runs_on(tex: Texture2D) -> bool:
	if tex.has_meta("runs_on"):
		return tex.get_meta("runs_on")
	var img := tex.get_image()
	var hits := [0, 0]
	for y in range(0, img.get_height(), 4):
		hits[0] += int(img.get_pixel(0, y).a > 0.5)
		hits[1] += int(img.get_pixel(img.get_width() - 1, y).a > 0.5)
	var on: bool = hits[0] > 1 and hits[1] > 1
	tex.set_meta("runs_on", on)
	return on


## Clears the cache for a path, e.g. after the player picked it again.
static func refresh_overlay(spec: String) -> Texture2D:
	_overlays.erase(spec)
	return resolve_overlay_texture(spec)


## Rasterises SVG markup with Godot's built-in SVG loader (ThorVG), sized to
## OVERLAY_SIZE pixels on its longest side with mipmaps for garment sampling.
static func svg_texture(svg: String, size := OVERLAY_SIZE) -> Texture2D:
	if svg.strip_edges() == "" or not svg.contains("<svg"):
		return null
	var probe := Image.new()
	if probe.load_svg_from_string(svg, 1.0) != OK:
		return null
	var span := maxi(probe.get_width(), probe.get_height())
	if span <= 0:
		return null
	var scale := clampf(float(size) / float(span), 0.01, 16.0)
	var img := Image.new()
	if img.load_svg_from_string(svg, scale) != OK:
		return null
	if img.get_width() > size * 2 or img.get_height() > size * 2:
		img.resize(size, size, Image.INTERPOLATE_LANCZOS)
	if not img.has_mipmaps():
		img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func clear_cache() -> void:
	_overlays.clear()
