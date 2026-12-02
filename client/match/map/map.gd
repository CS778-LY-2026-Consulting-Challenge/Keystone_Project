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

var _size := Vector2i.ZERO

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
			var atlas: Vector2i = ATLAS_BY_CHAR[tiles[y * width + x]]
			if atlas == FLOOR and (x + y) % 2 == 1:
				atlas = FLOOR_ALT
			_tiles.set_cell(Vector2i(x, y), SOURCE_ID, atlas)

	_size = Vector2i(width, height)
	queue_redraw()
	return true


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
