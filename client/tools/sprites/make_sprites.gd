## Builds every sprite in assets/ (#118, #119, #121) from the Ninja Adventure art in ninja/.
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
## The game wants down, left, right, up (the order match/player/*_frames.tres read them in), so these are the source columns in that order.
const CHARACTER_COLUMNS: Array[int] = [0, 2, 3, 1]
## The first rows of a Ninja Adventure character sheet are its walk cycle. Row 0 is also the standing pose.
const WALK_FRAMES := 4
## Characters used for the players. Players keep their sprite colours; the ring shows the side (#117).
const LOCAL_CHARACTER := "NinjaGreen"
const REMOTE_CHARACTER := "NinjaBlue"
## Where the 12x13 bomb sits in its tile, and where its fuse ends.
const BOMB_AT := Vector2i(2, 3)
const BOMB_FUSE_TIP := Vector2i(12, 3)
## Frames of ninja/Spark.png on the fuse: small, then big. Their middle pixel is SPARK_CENTRE.
const BOMB_SPARKS: Array[int] = [0, 2]
const SPARK_CENTRE := Vector2i(4, 4)
## Spark blues to fire colours, and the bomb's greens to reds for its last second. All are in the palette.
const SPARK_COLOURS := {"79b8ce": "ff9554", "abc2bc": "ffe18d"}
const BOMB_URGENT := {"141b1b": "1b1826", "5f7160": "d14b34", "4e484a": "8f3e56", "abc2bc": "ffe18d"}
## Frames of ninja/Explosion.png (40 px each) for the stages of a blast.
const EXPLOSION_FRAMES: Array[int] = [2, 3, 4, 5]
const BLAST_EDGE := Color("e46d3a")
## How many pixels the edge of a blast tile moves in, for each pixel along it.
const BLAST_WAVE: Array[int] = [1, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 1, 1, 0, 0, 1]

## The other map looks (#121). Each gets its own folder in assets/map/ with the same files as the default map,
## so match/map/map.gd can swap one for another. Tiles are [sheet, column, row] from a Ninja Adventure tileset.
## floor_colours, if any, recolour both floor tiles from dark to light. plain is for a floor tile of one colour, which takes the last one. cracks are the light and deep crack colours.
const THEMES := {
	"graveyard": {"floor": ["Floor", 13, 17], "alt": ["Floor", 12, 19], "solid": ["Element", 4, 2], "breakable": ["Element", 0, 0], "floor_colours": ["3b3643", "4a5270"], "cracks": ["b3957f", "1b1826"]},
	"swamp": {"floor": ["Floor", 13, 17], "alt": ["Floor", 11, 19], "solid": ["Nature", 15, 9], "breakable": ["Nature", 4, 9], "floor_colours": ["345a52", "5f7160"], "cracks": ["b3957f", "1b1826"]},
	"snow": {"floor": ["Floor", 0, 25], "alt": ["Floor", 1, 19], "solid": ["Nature", 7, 12], "breakable": ["Nature", 1, 16], "floor_colours": ["8d977f", "abc2bc"], "plain": true, "cracks": ["548789", "4a5270"]},
	"desert": {"floor": ["Floor", 1, 1], "alt": ["Floor", 0, 4], "solid": ["Nature", 15, 9], "breakable": ["Desert", 6, 11], "cracks": ["d3865f", "965340"]},
	"village": {"floor": ["Floor", 11, 12], "alt": ["Floor", 12, 12], "solid": ["VillageAbandoned", 3, 5], "breakable": ["VillageAbandoned", 6, 8], "cracks": ["56864c", "965340"]},
	"iceberg": {"floor": ["Floor", 0, 25], "alt": ["Floor", 1, 19], "solid": ["Nature", 4, 12], "breakable": ["Nature", 1, 16], "floor_colours": ["79b8ce", "b8dce5"], "plain": true, "cracks": ["548789", "4a5270"]},
	"volcano": {"floor": ["Floor", 13, 17], "alt": ["Floor", 12, 19], "solid": ["Nature", 18, 9], "breakable": ["Element", 0, 0], "floor_colours": VOLCANO_FLOOR, "solid_colours": ["1b1826", "543c52", "8f3e56", "965340", "d3865f", "ef914f"], "cracks": ["e46d3a", "ffad5d"]},
}
const VOLCANO_FLOOR := ["3b3643", "4e484a"]
## The mushroom swamp is 32 px art by Sevarihk (CC BY 4.0, credit needed) in dead_swamp/, shrunk to 16 px.
const MUSHROOM_FLOOR := Rect2i(32, 64, 32, 32)
const MUSHROOM_SOLID := Rect2i(201, 109, 35, 45)
const MUSHROOM_BREAKABLE := Rect2i(129, 2, 57, 55)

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

	_save(_collapse(floor), "collapse_stages.png", assets.path_join("map"))

	for theme: String in THEMES:
		_make_theme(THEMES[theme], assets.path_join("map").path_join(theme), theme)
	_make_mushroom_swamp(assets.path_join("map/mushroom_swamp"), "mushroom_swamp")
	_save(_terrain(), "terrain_tiles.png", assets.path_join("map"))

	_save(_bomb(), "bomb.png", assets.path_join("bomb"))
	_save(_explosion(), "explosion.png", assets.path_join("bomb"))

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


## Crack, deep crack and hole on a floor tile.
func _collapse(floor: Image, light := CRACK_LIGHT, deep := CRACK_DEEP) -> Image:
	var crack := _over(floor, _recolour(_tile("FloorDetail", 5, 0), light))
	var deep_crack := _over(_over(floor, _recolour(_tile("FloorDetail", 5, 0), deep)), _recolour(_tile("FloorDetail", 6, 0), deep))
	return _strip([crack, deep_crack, _over(floor, _hole())])


## A hole on its own: the left end and the right end of a one-tile-high hole, joined in the middle.
func _hole() -> Image:
	var hole := _tile("Hole", 0, 3)
	hole.blit_rect(_tile("Hole", 3, 3), Rect2i(TILE / 2, 0, TILE / 2, TILE), Vector2i(TILE / 2, 0))
	return hole


## map_tiles.png and collapse_stages.png for one theme, in the same layout as the default map's.
func _make_theme(theme: Dictionary, dir: String, name: String) -> void:
	var floor := _tile_at(theme.floor)
	var alt := _tile_at(theme.alt)
	if theme.has("floor_colours"):
		floor = _ramp(floor, theme.floor_colours, theme.get("plain", false))
		alt = _ramp(alt, theme.floor_colours, true)
	var solid := _tile_at(theme.solid)
	if theme.has("solid_colours"):
		solid = _ramp(solid, theme.solid_colours)
	_save_theme(dir, name, [floor, alt, _over(floor, _darkest_to_outline(solid)), _over(floor, _darkest_to_outline(_tile_at(theme.breakable)))], theme.cracks)


func _save_theme(dir: String, name: String, tiles: Array[Image], cracks: Array) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	DirAccess.make_dir_recursive_absolute(_here.path_join(name))
	_save(_strip(tiles), name.path_join("map_tiles.png"), dir.get_base_dir())
	_save(_collapse(tiles[0], Color(cracks[0]), Color(cracks[1])), name.path_join("collapse_stages.png"), dir.get_base_dir())


## The mushroom swamp: a brown mushroom is the solid wall, a blue one the breakable wall.
func _make_mushroom_swamp(dir: String, name: String) -> void:
	var floor := _to_palette(_shrink("Dirt", MUSHROOM_FLOOR, Vector2i(TILE, TILE)))
	var alt := _to_palette(_shrink("Dirt", MUSHROOM_FLOOR, Vector2i(TILE, TILE)))
	alt.flip_x()
	var solid := _over(floor, _outlined(_shrink("Shrooms", MUSHROOM_SOLID, Vector2i(14, 14))))
	var breakable := _over(floor, _outlined(_shrink("Shrooms", MUSHROOM_BREAKABLE, Vector2i(14, 14))))
	_save_theme(dir, name, [floor, alt, solid, breakable], ["b3957f", "1b1826"])


## Part of a dead_swamp/ sheet, averaged down to size and centred in a tile. Drops its soft shadow.
func _shrink(file_name: String, part: Rect2i, size: Vector2i) -> Image:
	var img := Image.load_from_file(_here.path_join("dead_swamp/%s.png" % file_name))
	img.convert(Image.FORMAT_RGBA8)
	var out := Image.create(TILE, TILE, false, Image.FORMAT_RGBA8)
	for y in size.y:
		for x in size.x:
			var sum := Vector3.ZERO
			var solid := 0
			var all := 0
			for sy in range(part.position.y + y * part.size.y / size.y, part.position.y + (y + 1) * part.size.y / size.y):
				for sx in range(part.position.x + x * part.size.x / size.x, part.position.x + (x + 1) * part.size.x / size.x):
					var p := img.get_pixel(sx, sy)
					all += 1
					if p.a > 0.9:
						sum += Vector3(p.r, p.g, p.b)
						solid += 1
			if solid * 2 >= all and solid > 0:
				sum /= solid
				out.set_pixelv(Vector2i(x, y) + (Vector2i(TILE, TILE) - size) / 2, Color(sum.x, sum.y, sum.z))
	return out


## Adds a 1 px OUTLINE around the shape.
func _outlined(img: Image) -> Image:
	var out: Image = img.duplicate()
	for y in TILE:
		for x in TILE:
			if img.get_pixel(x, y).a > 0:
				continue
			for d: Vector2i in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
				var n := Vector2i(x, y) + d
				if Rect2i(0, 0, TILE, TILE).has_point(n) and img.get_pixelv(n).a > 0:
					out.set_pixel(x, y, OUTLINE)
	return out


func _tile_at(at: Array) -> Image:
	return _tile(at[0], at[1], at[2])


## Ground that could do something, for the server to give rules to later: mud, ice, thin ice, lava,
## vent, burning vent. Each fills its tile.
func _terrain() -> Image:
	var waves := _tile("Water", 11, 2)
	var ice := _tile("Water", 24, 2)
	var thin := _over(ice, _recolour(_tile("FloorDetail", 5, 0), Color("4a5270")))
	var rock := _ramp(_tile("Floor", 13, 17), VOLCANO_FLOOR)
	var vent := _over(rock, _hole())
	var burning := vent.duplicate()
	burning.blend_rect(_source("Fire"), Rect2i(48, 0, 12, 12), Vector2i(2, 1))
	return _strip([_ramp(waves, ["543c52", "695953", "816855"]), ice, thin, _ramp(waves, ["d14b34", "e46d3a", "ffad5d"]), vent, burning])


## Recolours an image: its darkest colour becomes the first of colours, the next one the second, and so on.
## With from_light, the lightest colour becomes the last of colours instead, so a floor's background keeps its shade.
func _ramp(img: Image, colours: Array, from_light := false) -> Image:
	var found: Array[Color] = []
	for y in img.get_height():
		for x in img.get_width():
			var p := img.get_pixel(x, y)
			if p.a > 0 and not found.has(p):
				found.append(p)
	found.sort_custom(func(a: Color, b: Color) -> bool: return a.get_luminance() < b.get_luminance())
	var swap := {}
	for i in found.size():
		var at := maxi(colours.size() - found.size() + i, 0) if from_light else mini(i, colours.size() - 1)
		swap[found[i].to_html(false)] = colours[at]
	return _swap(img, swap)


## The bomb sheet: 4 frames, calm with a small spark, calm with a big spark, then the same two with a red body.
func _bomb() -> Image:
	var source := _source("Bomb")
	var calm := Image.create(TILE, TILE, false, Image.FORMAT_RGBA8)
	calm.blit_rect(source, Rect2i(Vector2i.ZERO, source.get_size()), BOMB_AT)
	var urgent := _swap(calm, BOMB_URGENT)
	var frames: Array[Image] = []
	for body: Image in [calm, urgent]:
		for spark: int in BOMB_SPARKS:
			frames.append(_with_spark(body, spark))
	return _strip(frames)


func _with_spark(body: Image, frame: int) -> Image:
	var spark := _swap(_source("Spark").get_region(Rect2i(frame * 10, 0, 10, 8)), SPARK_COLOURS)
	var out: Image = body.duplicate()
	out.blend_rect(spark, Rect2i(0, 0, 10, 8), BOMB_FUSE_TIP - SPARK_CENTRE)
	return out


## The explosion sheet. Each row is one stage of the Ninja Adventure explosion, from white-hot to embers.
## Each column is one 4-bit mask of the neighbours that are also in the blast (1 up, 2 right, 4 down, 8 left),
## so the blast joins up inside and has a wavy outlined edge where it ends. Every tile fills its whole map tile,
## so players can read which tiles were hit.
func _explosion() -> Image:
	var source := _source("Explosion")
	var out := Image.create(TILE * 16, TILE * EXPLOSION_FRAMES.size(), false, Image.FORMAT_RGBA8)
	for row in EXPLOSION_FRAMES.size():
		for mask in 16:
			# Start each column at a different pixel, so neighbouring tiles don't repeat.
			var from := Vector2i(EXPLOSION_FRAMES[row] * 40 + 9 + mask % 5, 12 + mask % 4)
			var tile := source.get_region(Rect2i(from, Vector2i(TILE, TILE)))
			_shape_blast(tile, mask)
			out.blit_rect(tile, Rect2i(0, 0, TILE, TILE), Vector2i(mask * TILE, row * TILE))
	return out


## Cuts the wavy edge on the sides with no neighbour, and outlines it.
func _shape_blast(tile: Image, mask: int) -> void:
	var inside := func(x: int, y: int) -> bool:
		var up := y - BLAST_WAVE[x] if not mask & 1 else TILE
		var right := TILE - 1 - x - BLAST_WAVE[y] if not mask & 2 else TILE
		var down := TILE - 1 - y - BLAST_WAVE[x] if not mask & 4 else TILE
		var left := x - BLAST_WAVE[y] if not mask & 8 else TILE
		return mini(mini(up, down), mini(left, right)) >= 0 and mini(up, down) + mini(left, right) >= 3
	for y in TILE:
		for x in TILE:
			if not inside.call(x, y):
				tile.set_pixel(x, y, Color(0, 0, 0, 0))
				continue
			for d: Vector2i in [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]:
				var n := Vector2i(x, y) + d
				var in_tile := Rect2i(0, 0, TILE, TILE).has_point(n)
				var joined: bool = not in_tile and bool(mask & (1 << [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT].find(d)))
				if not joined and (not in_tile or not inside.call(n.x, n.y)):
					tile.set_pixel(x, y, BLAST_EDGE)
					break


func _source(file_name: String) -> Image:
	var img := Image.load_from_file(_here.path_join("ninja/%s.png" % file_name))
	img.convert(Image.FORMAT_RGBA8)
	return img


## Replaces exact colours. Keys and values are hex codes without the #.
func _swap(img: Image, colours: Dictionary) -> Image:
	var out: Image = img.duplicate()
	for y in out.get_height():
		for x in out.get_width():
			var p := out.get_pixel(x, y)
			if p.a > 0 and colours.has(p.to_html(false)):
				out.set_pixel(x, y, Color(colours[p.to_html(false)]))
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
