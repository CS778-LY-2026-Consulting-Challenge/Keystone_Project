## Builds the map tiles (#118) from the Ninja Adventure tilesets in ninja/.
## Writes the 16 px versions next to this script and the versions scaled up 6 times to assets/map/.
## Run from the repo root:
##   godot --headless --script client/tools/map_tiles/make_tiles.gd
extends SceneTree

const OUTLINE := Color("1b1826")
const CRACK_LIGHT := Color("c4844a")
const CRACK_DEEP := Color("7a4530")
## The TileSet uses 96 px tiles, so 16 px art is scaled up 6 times with no smoothing.
const SCALE := 6
const TILE := 16

var _here := ""


func _init() -> void:
	_here = ProjectSettings.globalize_path(get_script().resource_path).get_base_dir()
	var assets := _here.path_join("../../assets/map").simplify_path()

	var floor := _tile("Floor", 1, 1)
	var floor_alt := _shade(floor, 0.94)
	var solid_wall := _border(_tile("Relief", 2, 3))
	var breakable_wall := _over(floor, _darkest_to_outline(_tile("Element", 0, 0)))
	_save(_strip([floor, floor_alt, solid_wall, breakable_wall]), "map_tiles.png", assets)

	var crack := _over(floor, _recolour(_tile("FloorDetail", 5, 0), CRACK_LIGHT))
	var deep_crack := _over(_over(floor, _recolour(_tile("FloorDetail", 5, 0), CRACK_DEEP)), _recolour(_tile("FloorDetail", 6, 0), CRACK_DEEP))
	# A hole on its own: the left end and the right end of a one-tile-high hole, joined in the middle.
	var hole := _tile("Hole", 0, 3)
	hole.blit_rect(_tile("Hole", 3, 3), Rect2i(TILE / 2, 0, TILE / 2, TILE), Vector2i(TILE / 2, 0))
	_save(_strip([crack, deep_crack, _over(floor, hole)]), "collapse_stages.png", assets)
	quit()


func _tile(sheet: String, col: int, row: int) -> Image:
	var img := Image.load_from_file(_here.path_join("ninja/Tileset%s.png" % sheet))
	img.convert(Image.FORMAT_RGBA8)
	return img.get_region(Rect2i(col * TILE, row * TILE, TILE, TILE))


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


func _shade(img: Image, factor: float) -> Image:
	var out: Image = img.duplicate()
	for y in TILE:
		for x in TILE:
			var p := out.get_pixel(x, y)
			out.set_pixel(x, y, Color(p.r * factor, p.g * factor, p.b * factor, p.a))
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


func _strip(tiles: Array[Image]) -> Image:
	var img := Image.create(TILE * tiles.size(), TILE, false, Image.FORMAT_RGBA8)
	for i in tiles.size():
		img.blit_rect(tiles[i], Rect2i(0, 0, TILE, TILE), Vector2i(i * TILE, 0))
	return img


func _save(img: Image, file_name: String, assets: String) -> void:
	img.save_png(_here.path_join(file_name))
	var big: Image = img.duplicate()
	big.resize(img.get_width() * SCALE, img.get_height() * SCALE, Image.INTERPOLATE_NEAREST)
	big.save_png(assets.path_join(file_name))
	print("saved ", file_name)
