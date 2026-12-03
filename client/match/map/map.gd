extends Node2D

## Tile coordinates in the atlas of map_tiles.tres. Keep this order when replacing map_tiles.png.
const SOURCE_ID := 0
const FLOOR := Vector2i(0, 0)
const FLOOR_ALT := Vector2i(1, 0)
const SOLID_WALL := Vector2i(2, 0)
const BREAKABLE_WALL := Vector2i(3, 0)
const ATLAS_BY_CHAR := {".": FLOOR, "#": SOLID_WALL, "+": BREAKABLE_WALL}
const FRAME_WIDTH := 5.0
const FRAME_COLOR := Color("38555b")

const BLAST_DIRECTIONS: Array[Vector2i] = [
	Vector2i.UP,
	Vector2i.DOWN,
	Vector2i.LEFT,
	Vector2i.RIGHT,
]

var _size := Vector2i.ZERO
var _tile_codes := PackedByteArray()

@onready var _tiles: TileMapLayer = $Tiles


## Fills the board from a Protocol v0 map. Returns false and keeps the current board if the map is invalid.
func set_layout(layout: Dictionary) -> bool:
	var raw_width: Variant = layout.get("width")
	var raw_height: Variant = layout.get("height")
	var tiles: Variant = layout.get("tiles", null)
	if not _is_positive_int(raw_width) or not _is_positive_int(raw_height):
		push_error("Map.set_layout() requires positive integer dimensions and one tile character (., #, or +) per cell.")
		return false

	var width := int(raw_width)
	var height := int(raw_height)
	if (
		not (tiles is String)
		or tiles.length() != width * height
		or tiles.count(".") + tiles.count("#") + tiles.count("+") != tiles.length()
	):
		push_error("Map.set_layout() requires positive integer dimensions and one tile character (., #, or +) per cell.")
		return false

	_tiles.clear()
	for y in range(height):
		for x in range(width):
			_draw_tile(Vector2i(x, y), tiles[y * width + x])

	_size = Vector2i(width, height)
	_tile_codes = tiles.to_ascii_buffer()
	queue_redraw()
	return true


func map_size() -> Vector2i:
	return _size


func is_in_bounds(tile: Vector2i) -> bool:
	return tile.x >= 0 and tile.y >= 0 and tile.x < _size.x and tile.y < _size.y


## Returns the tile character (".", "#", or "+") at tile, or "" if out of bounds.
func tile_at(tile: Vector2i) -> String:
	if not is_in_bounds(tile):
		return ""
	return String.chr(_tile_codes[tile.y * _size.x + tile.x])


func remove_breakable_wall(tile: Vector2i) -> void:
	if tile_at(tile) != "+":
		return
	_tile_codes[tile.y * _size.x + tile.x] = ".".unicode_at(0)
	_draw_tile(tile, ".")


func _draw_tile(tile: Vector2i, tile_char: String) -> void:
	var atlas: Vector2i = ATLAS_BY_CHAR[tile_char]
	if atlas == FLOOR and (tile.x + tile.y) % 2 == 1:
		atlas = FLOOR_ALT
	_tiles.set_cell(tile, SOURCE_ID, atlas)


## Returns the cells reached by a cross-shaped blast from origin up to blast_range tiles in each direction.
## Solid walls ("#") block the blast; breakable walls ("+") are included and stop the blast behind them.
func compute_blast_cells(origin: Vector2i, blast_range: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if not is_in_bounds(origin) or tile_at(origin) == "#":
		return cells

	cells.append(origin)
	if blast_range <= 0:
		return cells

	for direction in BLAST_DIRECTIONS:
		for step in range(1, blast_range + 1):
			var cell := origin + direction * step
			var tile_char := tile_at(cell)
			if tile_char.is_empty() or tile_char == "#":
				break
			cells.append(cell)
			if tile_char == "+":
				break

	return cells


func tile_center(tile: Vector2i) -> Vector2:
	return _tiles.position + _tiles.map_to_local(tile)


## Size of one tile in the TileSet, in pixels.
func tile_size() -> Vector2i:
	return _tiles.tile_set.tile_size


func center() -> Vector2:
	return _tiles.position + Vector2(_size * _tiles.tile_set.tile_size) / 2.0


func _draw() -> void:
	# Only the frame around the board. Drawn under the Tiles child.
	if _size == Vector2i.ZERO:
		return
	var board := Rect2(_tiles.position, Vector2(_size * _tiles.tile_set.tile_size))
	draw_rect(board.grow(FRAME_WIDTH / 2.0), FRAME_COLOR, false, FRAME_WIDTH)


func _is_positive_int(value: Variant) -> bool:
	if value is int:
		return value >= 1
	if value is float:
		return is_finite(value) and value >= 1.0 and value == floor(value)
	return false
