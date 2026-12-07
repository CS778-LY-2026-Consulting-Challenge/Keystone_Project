## Colours, fonts, button styles and small pixel-art icons for the start screen. Everything is drawn in
## code, so the screen needs no image files apart from the island and the characters it already has.

const PixelBox = preload("res://screens/start/pixel_box.gd")
const PlayerScript = preload("res://match/player/player.gd")

const INK := Color("1b1826")
const TEXT := Color("f6f2e6")
const MUTED := Color("bab4cf")
const DISABLED_TEXT := Color("7a7494")
const YELLOW := Color("ffd84a")
const YELLOW_LIGHT := Color("fff0a3")
const YELLOW_EDGE := Color("c9781e")
const ORANGE := Color("e46d3a")
const RED := Color("f0426b")
const PANEL := Color("2b2644")
const PANEL_LIGHT := Color("3a3459")
const PANEL_EDGE := Color("17142a")
const FIELD := Color(0.106, 0.094, 0.149, 0.55)


## Pixel icons, drawn with draw_bitmap(). Each letter is a colour from ICON_COLORS. draw_bitmap() adds
## the ink outline, so the pictures list only what is inside it.
const ICONS: Dictionary[String, Array] = {
	"dice": [
		"wwwwwww",
		"wkwwwkw",
		"wwwwwww",
		"wwwkwww",
		"wwwwwww",
		"wkwwwkw",
		"wwwwwww",
	],
	"pencil": [
		"......pp",
		".....ypp",
		"....yyy.",
		"...yyy..",
		"..yyy...",
		".tyy....",
		"ttt.....",
		"kt......",
	],
	"close": [
		"ww...ww",
		"www.www",
		".wwwww.",
		"..www..",
		".wwwww.",
		"www.www",
		"ww...ww",
	],
	"left": [
		"...w",
		"..ww",
		".www",
		"wwww",
		".www",
		"..ww",
		"...w",
	],
	"right": [
		"w...",
		"ww..",
		"www.",
		"wwww",
		"www.",
		"ww..",
		"w...",
	],
	"grid": [
		"ww.ww.ww",
		"ww.ww.ww",
		"........",
		"ww.ww.ww",
		"ww.ww.ww",
		"........",
		"ww.ww.ww",
		"ww.ww.ww",
	],
	"alert": [
		"..yy..",
		"..yy..",
		"..yy..",
		"..yy..",
		"......",
		"..yy..",
	],
	"keyboard": [
		"wwwwwwwwwwwwwwwwwww",
		"wkkkwkkkwkkkwkkkwkw",
		"wwwwwwwwwwwwwwwwwww",
		"wkkwkkkwkkkwkkkwkkw",
		"wwwwwwwwwwwwwwwwwww",
		"wkkkwkkkkkkkkkwkkkw",
		"wwwwwwwwwwwwwwwwwww",
	],
}
const ICON_COLORS: Dictionary[String, Color] = {
	"w": Color("f6f2e6"),
	"k": Color("1b1826"),
	"y": Color("ffd84a"),
	"p": Color("f28aa6"),
	"t": Color("e8b878"),
}

static var _fonts: Dictionary[String, FontVariation] = {}
static var _character_names: Array[String] = []


## The game's font, made bolder. `spacing` adds pixels between letters.
static func font(weight := 0.6, spacing := 0) -> FontVariation:
	var key := "%s/%s" % [weight, spacing]
	if not _fonts.has(key):
		var variation := FontVariation.new()
		variation.base_font = ThemeDB.fallback_font
		variation.variation_embolden = weight
		variation.spacing_glyph = spacing
		_fonts[key] = variation
	return _fonts[key]


static func make_theme() -> Theme:
	var theme := Theme.new()
	theme.default_font = font(0.4)
	theme.default_font_size = 28
	theme.set_color("font_color", "Label", TEXT)
	theme.set_color("font_outline_color", "Label", INK)
	var tooltip := box(PANEL, PANEL_EDGE, 0, 3, 4)
	tooltip.set_content_margin_all(12)
	theme.set_stylebox("panel", "TooltipPanel", tooltip)
	theme.set_color("font_color", "TooltipLabel", TEXT)
	theme.set_font_size("font_size", "TooltipLabel", 22)
	return theme


static func box(face: Color, side: Color, depth: int, outline_width := 3, notch := 6) -> PixelBox:
	var style := PixelBox.new()
	style.fill = face
	style.edge = side
	style.outline = INK
	style.depth = depth
	style.outline_width = outline_width
	style.notch = notch
	return style


## Styles a button as a raised pixel-art block. `kind` is "primary" (yellow) or "secondary" (dark).
## Focus looks the same as hover.
static func style_button(button: Button, kind: String, font_size: int, padding := Vector2(28, 14), depth := 8) -> void:
	var face := PANEL
	var face_hover := PANEL_LIGHT
	var side := PANEL_EDGE
	var text := TEXT
	match kind:
		"primary":
			face = YELLOW
			face_hover = YELLOW_LIGHT
			side = YELLOW_EDGE
			text = INK
	var sunk := depth - 2
	var states := {
		"normal": _button_box(face, side, depth, 0, padding),
		"hover": _button_box(face_hover, side, depth, 0, padding),
		"pressed": _button_box(face_hover, side, depth, sunk, padding),
		"disabled": _button_box(Color("29253b"), Color("15121f"), depth, 0, padding),
	}
	(states.disabled as PixelBox).stripes = Color(1, 1, 1, 0.035)
	(states.normal as PixelBox).shine = Color(1, 1, 1, 0.22 if kind == "primary" else 0.06)
	(states.hover as PixelBox).shine = Color(1, 1, 1, 0.3 if kind == "primary" else 0.1)
	for state: String in states:
		button.add_theme_stylebox_override(state, states[state])
	button.set_meta(&"pixel_boxes", states.values())
	button.add_theme_stylebox_override("hover_pressed", states.pressed)
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		button.add_theme_color_override(state, text)
	button.add_theme_color_override("font_disabled_color", DISABLED_TEXT)
	button.add_theme_font_override("font", font(0.7, 1))
	button.add_theme_font_size_override("font_size", font_size)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	# Keyboard focus shows the hover face, so the mouse and the keys pick buttons the same way.
	button.focus_entered.connect(func() -> void: button.add_theme_stylebox_override("normal", states.hover))
	button.focus_exited.connect(func() -> void: button.add_theme_stylebox_override("normal", states.normal))


static func _button_box(face: Color, side: Color, depth: int, sunk: int, padding: Vector2) -> PixelBox:
	var style := box(face, side, depth)
	style.sunk = sunk
	style.content_margin_left = padding.x
	style.content_margin_right = padding.x
	style.content_margin_top = padding.y + sunk
	style.content_margin_bottom = padding.y + depth - sunk
	return style


## A card behind a group of controls.
static func panel_box(margin := 28.0, alpha := 0.94) -> PixelBox:
	var style := box(Color(PANEL, alpha), Color(PANEL_EDGE, alpha), 8)
	style.shine = Color(1, 1, 1, 0.05)
	style.content_margin_left = margin
	style.content_margin_right = margin
	style.content_margin_top = margin
	style.content_margin_bottom = margin + 8
	return style


## Draws one of ICONS with its top-left corner at `origin`, `pixel` screen pixels per cell, with a
## one-cell ink outline around it. `tint` replaces the white cells.
static func draw_icon(canvas: CanvasItem, icon: String, origin: Vector2, pixel: float, tint := Color(0, 0, 0, 0)) -> void:
	var rows: Array = ICONS[icon]
	var colors := ICON_COLORS.duplicate()
	if tint.a > 0.0:
		colors["w"] = tint
	draw_bitmap(canvas, rows, colors, origin + Vector2.ONE * pixel, pixel, INK)


## The size draw_icon() covers, outline included.
static func icon_size(icon: String, pixel: float) -> Vector2:
	var rows: Array = ICONS[icon]
	return Vector2(String(rows[0]).length() + 2, rows.size() + 2) * pixel


static func draw_bitmap(canvas: CanvasItem, rows: Array, colors: Dictionary, origin: Vector2, pixel: float, outline: Color) -> void:
	var filled := {}
	for y in rows.size():
		var row: String = rows[y]
		for x in row.length():
			if row[x] != ".":
				filled[Vector2i(x, y)] = row[x]
	if outline.a > 0.0:
		for cell: Vector2i in filled:
			for offset: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				if not filled.has(cell + offset):
					canvas.draw_rect(Rect2(origin + Vector2(cell + offset) * pixel, Vector2.ONE * pixel), outline)
	for cell: Vector2i in filled:
		canvas.draw_rect(Rect2(origin + Vector2(cell) * pixel, Vector2.ONE * pixel), colors.get(filled[cell], TEXT))


## Every character the build has a sheet for, by name.
static func character_names() -> Array[String]:
	if _character_names.is_empty():
		for file in ResourceLoader.list_directory(PlayerScript.CHARACTERS_DIR):
			if file.ends_with(".png"):
				_character_names.append(file.get_basename())
		_character_names.sort()
	return _character_names


## "ninja_blue_2" -> "Ninja Blue 2".
static func character_title(character: String) -> String:
	return character.capitalize()


static func random_character(rng: RandomNumberGenerator) -> String:
	var names := character_names()
	return names[rng.randi_range(0, names.size() - 1)] if not names.is_empty() else ""


## idle_<facing> and walk_<facing> for a character sheet, the same SpriteFrames a match uses (#236).
static func character_frames(character: String) -> SpriteFrames:
	return PlayerScript.frames_for(character) if not character.is_empty() else null
