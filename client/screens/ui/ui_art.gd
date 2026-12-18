@tool
## Fonts, small pixel-art icons and drawing helpers for the menu screens, for the parts they draw in code.
## Colours come from `palette` (ui_palette.tres), the same one the theme (ui_theme.tres) uses. The
## screens need no image files apart from the island and the characters the game already has.

const PixelBox = preload("res://screens/ui/pixel_box.gd")
const UiPalette = preload("res://screens/ui/ui_palette.gd")
const PlayerScript = preload("res://match/player/player.gd")


## Pixel icons, drawn with draw_bitmap(). Each letter is a colour: w text, k ink, y yellow and o orange
## from the palette, and the rest from ICON_COLORS. draw_bitmap() adds the ink outline, so the pictures
## list only what is inside it.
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
	"check": [
		"......w",
		".....ww",
		"w...ww.",
		"ww.ww..",
		".www...",
		"..w....",
	],
	"dots": [
		"w.w.w",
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
	# The sound button: loud, quiet and muted.
	"speaker": [
		"....w.....",
		"...ww...w.",
		"wwwww.w..w",
		"wwwww..w.w",
		"wwwww..w.w",
		"wwwww.w..w",
		"...ww...w.",
		"....w.....",
	],
	"speaker_low": [
		"....w.....",
		"...ww.....",
		"wwwww.w...",
		"wwwww..w..",
		"wwwww..w..",
		"wwwww.w...",
		"...ww.....",
		"....w.....",
	],
	"speaker_off": [
		"....w.....",
		"...ww.....",
		"wwwww.o..o",
		"wwwww..oo.",
		"wwwww..oo.",
		"wwwww.o..o",
		"...ww.....",
		"....w.....",
	],
	"gear": [
		"....www....",
		".ww.www.ww.",
		".wwwwwwwww.",
		"..wwwwwww..",
		"wwwwkkkwwww",
		"wwwwkkkwwww",
		"wwwwkkkwwww",
		"..wwwwwww..",
		".wwwwwwwww.",
		".ww.www.ww.",
		"....www....",
	],
}
## The icon colours that are part of a picture rather than the palette: the pencil's eraser and wood.
const ICON_COLORS: Dictionary[String, Color] = {
	"p": Color("f28aa6"),
	"t": Color("e8b878"),
}

## The colours of every menu screen. Read them here, as in palette.yellow, rather than copying them.
static var palette: UiPalette = preload("res://screens/ui/ui_palette.tres")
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


## A PixelBox to draw from code. `face` and `side` are palette colour names.
static func box(face: String, side: String, depth: int, outline_width := 3, notch := 6) -> PixelBox:
	var style := PixelBox.new()
	style.fill = face
	style.edge = side
	style.outline = "ink"
	style.depth = depth
	style.outline_width = outline_width
	style.notch = notch
	return style


## Draws one of ICONS with its top-left corner at `origin`, `pixel` screen pixels per cell, with a
## one-cell ink outline around it. `tint` replaces the white cells.
static func draw_icon(canvas: CanvasItem, icon: String, origin: Vector2, pixel: float, tint := Color(0, 0, 0, 0)) -> void:
	var rows: Array = ICONS[icon]
	var colors: Dictionary = ICON_COLORS.duplicate()
	colors["w"] = tint if tint.a > 0.0 else palette.text
	colors["k"] = palette.ink
	colors["y"] = palette.yellow
	colors["o"] = palette.orange
	draw_bitmap(canvas, rows, colors, origin + Vector2.ONE * pixel, pixel, palette.ink)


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
		canvas.draw_rect(Rect2(origin + Vector2(cell) * pixel, Vector2.ONE * pixel), colors.get(filled[cell], palette.text))


## A filled ellipse made of `pixel`-high rows, as the rings under the characters are drawn.
static func draw_pixel_ellipse(canvas: CanvasItem, center: Vector2, radius_x: float, radius_y: float, pixel: float, color: Color) -> void:
	var rows := int(radius_y / pixel)
	for row in range(-rows, rows):
		var y := (row + 0.5) * pixel
		var half := snappedf(radius_x * sqrt(maxf(0.0, 1.0 - y * y / (radius_y * radius_y))), pixel)
		if half > 0.0:
			canvas.draw_rect(Rect2((center + Vector2(-half, row * pixel)).round(), Vector2(half * 2.0, pixel)), color)


## Redraws `canvas` when a palette colour changes, so a control drawn in code follows the palette in the
## editor as the theme does. Call it from the control's _ready().
static func follow_palette(canvas: CanvasItem) -> void:
	if Engine.is_editor_hint() and not palette.changed.is_connected(canvas.queue_redraw):
		palette.changed.connect(canvas.queue_redraw)


## Every character the build has a sheet for, by name.
static func character_names() -> Array[String]:
	if _character_names.is_empty():
		for file in ResourceLoader.list_directory(PlayerScript.CHARACTERS_DIR):
			if file.ends_with(".png"):
				_character_names.append(file.get_basename())
		_character_names.sort()
	return _character_names


## The five classes (#377, #378), the characters with a skill (#430), in the order they show on the start screen,
## before the other characters. Each has a sheet in assets/player/characters/ like any character, and the server
## accepts them along with the others (server/src/characters.json, written by tools/sprites/make_sprites.gd).
const CLASS_NAMES: Array[String] = ["hothead", "nugget", "pot", "mushy", "magnet"]
## Each class's skill, shown with its name (#430).
const CLASS_SKILLS := {
	"hothead": "Self-destruct", "nugget": "Head throw", "pot": "Lid down", "mushy": "Parasite", "magnet": "Catch",
}


## The classes the build has a sheet for.
static func class_names() -> Array[String]:
	return CLASS_NAMES.filter(func(player_class: String) -> bool: return character_names().has(player_class))


## Everything a player can pick on the start screen: the classes first, then the other characters (#378).
static func picker_names() -> Array[String]:
	var names := class_names()
	for character in character_names():
		if not names.has(character):
			names.append(character)
	return names


## "hothead" -> "Hothead: Self-destruct"; a character with no skill keeps its plain title.
static func class_title(player_class: String) -> String:
	var title := character_title(player_class)
	return "%s: %s" % [title, CLASS_SKILLS[player_class]] if CLASS_SKILLS.has(player_class) else title


## "ninja_blue_2" -> "Ninja Blue 2".
static func character_title(character: String) -> String:
	return character.capitalize()


static func random_character(rng: RandomNumberGenerator) -> String:
	var names := character_names()
	return names[rng.randi_range(0, names.size() - 1)] if not names.is_empty() else ""


## idle_<facing> and walk_<facing> for a character sheet, the same SpriteFrames a match uses (#236).
static func character_frames(character: String) -> SpriteFrames:
	return PlayerScript.frames_for(character) if not character.is_empty() else null
