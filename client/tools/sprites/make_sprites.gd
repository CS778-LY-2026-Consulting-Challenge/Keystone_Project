## Builds every sprite in assets/ (#118, #119) from the Ninja Adventure art in ninja/.
## Each sprite is 16 px art, uses only the shared palette (see palette()), and is scaled up 6 times
## with no smoothing so it fits the 96 px TileSet. The 16 px versions are written next to this script.
## Run from the repo root:
##   godot --headless --script client/tools/sprites/make_sprites.gd
## Then check the result with check_sprites.gd.
extends SceneTree

## Our one colour on top of the Ninja Adventure palette: the outline agreed in #117 (ArtStyle.MARKER_OUTLINE_COLOR).
const OUTLINE := Color("1b1826")
## Alternate floor shade for the checker pattern, taken from the palette. It keeps the floor's hue.
const FLOOR_ALT := Color("ffbc75")
## Crack colours, taken from the palette.
const CRACK_LIGHT := Color("d3865f")
const CRACK_DEEP := Color("965340")
## The TileSet uses 96 px tiles, so 16 px art is scaled up 6 times with no smoothing.
const SCALE := 6
const TILE := 16
## Ninja Adventure character sheets have the facings as columns in the order down, up, left, right.
## The game wants down, left, right, up (player.gd FACING_FRAMES), so these are the source columns in that order.
const CHARACTER_COLUMNS: Array[int] = [0, 2, 3, 1]
## The first rows of a Ninja Adventure character sheet are its walk cycle. Row 0 is also the standing pose.
const WALK_FRAMES := 4
## Characters used for the players. Players keep their sprite colours; the ring shows the side (#117).
## The other players are a white and grey skeleton, so no body matches a ring colour (yellow, blue or red) or the grey-green walls.
const LOCAL_CHARACTER := "NinjaGreen"
const REMOTE_CHARACTER := "Skeleton"

var _here := ""
var _palette: Array[Color] = []


func _init() -> void:
	_here = ProjectSettings.globalize_path(get_script().resource_path).get_base_dir()
	_palette = palette(_here)
	var assets := _here.path_join("../../assets").simplify_path()

	var floor := _tile("Floor", 1, 1)
	var floor_alt := _recolour(floor, FLOOR_ALT)
	var solid_wall := _border(_tile("Relief", 2, 3))
	var breakable_wall := _over(floor, _darkest_to_outline(_tile("Element", 0, 0)))
	_save(_strip([floor, floor_alt, solid_wall, breakable_wall]), "map_tiles.png", assets.path_join("map"))

	var crack := _over(floor, _recolour(_tile("FloorDetail", 5, 0), CRACK_LIGHT))
	var deep_crack := _over(_over(floor, _recolour(_tile("FloorDetail", 5, 0), CRACK_DEEP)), _recolour(_tile("FloorDetail", 6, 0), CRACK_DEEP))
	# A hole on its own: the left end and the right end of a one-tile-high hole, joined in the middle.
	var hole := _tile("Hole", 0, 3)
	hole.blit_rect(_tile("Hole", 3, 3), Rect2i(TILE / 2, 0, TILE / 2, TILE), Vector2i(TILE / 2, 0))
	_save(_strip([crack, deep_crack, _over(floor, hole)]), "collapse_stages.png", assets.path_join("map"))

	_save(_character(LOCAL_CHARACTER), "player_local.png", assets.path_join("player"))
	_save(_character(REMOTE_CHARACTER), "player_remote.png", assets.path_join("player"))
	quit()


## The shared palette: every colour in ninja/Palette.png, plus OUTLINE.
static func palette(tools_dir: String) -> Array[Color]:
	var img := Image.load_from_file(tools_dir.path_join("ninja/Palette.png"))
	img.convert(Image.FORMAT_RGBA8)
	var colours: Array[Color] = [OUTLINE]
	for y in img.get_height():
		for x in img.get_width():
			var p := img.get_pixel(x, y)
			if p.a > 0 and not colours.has(Color(p, 1.0)):
				colours.append(Color(p, 1.0))
	return colours


func _tile(sheet: String, col: int, row: int) -> Image:
	var img := Image.load_from_file(_here.path_join("ninja/Tileset%s.png" % sheet))
	img.convert(Image.FORMAT_RGBA8)
	return img.get_region(Rect2i(col * TILE, row * TILE, TILE, TILE))


## The walk cycle of a Ninja Adventure character: one row per walk frame, one column per facing
## in the game's order. Row 0 is the standing pose. player.gd reads the sheet as 4 columns by WALK_FRAMES rows.
func _character(character: String) -> Image:
	var sheet := Image.load_from_file(_here.path_join("ninja/%s.png" % character))
	sheet.convert(Image.FORMAT_RGBA8)
	var out := Image.create(TILE * CHARACTER_COLUMNS.size(), TILE * WALK_FRAMES, false, Image.FORMAT_RGBA8)
	for row in WALK_FRAMES:
		for i in CHARACTER_COLUMNS.size():
			out.blit_rect(sheet, Rect2i(CHARACTER_COLUMNS[i] * TILE, row * TILE, TILE, TILE), Vector2i(i * TILE, row * TILE))
	return out


func _over(base: Image, top: Image) -> Image:
	var out: Image = base.duplicate()
	out.blend_rect(top, Rect2i(0, 0, TILE, TILE), Vector2i.ZERO)
	return out


func _recolour(img: Image, to: Color) -> Image:
	var out: Image = img.duplicate()
	for y in TILE:
		for x in TILE:
			var p := out.get_pixel(x, y)
			if p.a > 0:
				out.set_pixel(x, y, Color(to, p.a))
	return out


func _border(img: Image) -> Image:
	var out: Image = img.duplicate()
	for i in TILE:
		out.set_pixel(i, 0, OUTLINE)
		out.set_pixel(i, TILE - 1, OUTLINE)
		out.set_pixel(0, i, OUTLINE)
		out.set_pixel(TILE - 1, i, OUTLINE)
	return out


func _darkest_to_outline(img: Image) -> Image:
	var out: Image = img.duplicate()
	for y in TILE:
		for x in TILE:
			var p := out.get_pixel(x, y)
			if p.a > 0 and p.get_luminance() < 0.2:
				out.set_pixel(x, y, Color(OUTLINE, p.a))
	return out


## Moves every pixel to the nearest palette colour and makes it fully opaque or fully clear,
## so the few source colours that are not in Palette.png also fit the palette.
func _to_palette(img: Image) -> Image:
	var out: Image = img.duplicate()
	for y in out.get_height():
		for x in out.get_width():
			var p := out.get_pixel(x, y)
			if p.a < 0.5:
				out.set_pixel(x, y, Color(0, 0, 0, 0))
			else:
				out.set_pixel(x, y, _nearest(p))
	return out


func _nearest(c: Color) -> Color:
	var best := _palette[0]
	var best_distance := INF
	for p in _palette:
		var d := Vector3(c.r - p.r, c.g - p.g, c.b - p.b).length_squared()
		if d < best_distance:
			best_distance = d
			best = p
	return best


func _strip(tiles: Array[Image]) -> Image:
	var img := Image.create(TILE * tiles.size(), TILE, false, Image.FORMAT_RGBA8)
	for i in tiles.size():
		img.blit_rect(tiles[i], Rect2i(0, 0, TILE, TILE), Vector2i(i * TILE, 0))
	return img


func _save(img: Image, file_name: String, assets_dir: String) -> void:
	var small := _to_palette(img)
	small.save_png(_here.path_join(file_name))
	var big: Image = small.duplicate()
	big.resize(small.get_width() * SCALE, small.get_height() * SCALE, Image.INTERPOLATE_NEAREST)
	big.save_png(assets_dir.path_join(file_name))
	print("saved ", file_name)
