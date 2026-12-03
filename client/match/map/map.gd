@tool
extends Node2D

## Tile coordinates in the atlas of map_tiles.tres. Keep this order when replacing map_tiles.png.
const SOURCE_ID := 0
const FLOOR := Vector2i(0, 0)
const FLOOR_ALT := Vector2i(1, 0)
const SOLID_WALL := Vector2i(2, 0)
const BREAKABLE_WALL := Vector2i(3, 0)
const ATLAS_BY_CHAR := {".": FLOOR, "#": SOLID_WALL, "+": BREAKABLE_WALL}
## Other looks for the map: the same tiles in other art (#121). Any other name shows the default map.
const THEMES: Dictionary[String, Texture2D] = {
	"graveyard": preload("res://assets/map/graveyard/map_tiles.png"),
	"swamp": preload("res://assets/map/swamp/map_tiles.png"),
	"mushroom_swamp": preload("res://assets/map/mushroom_swamp/map_tiles.png"),
	"snow": preload("res://assets/map/snow/map_tiles.png"),
	"desert": preload("res://assets/map/desert/map_tiles.png"),
	"village": preload("res://assets/map/village/map_tiles.png"),
	"iceberg": preload("res://assets/map/iceberg/map_tiles.png"),
	"volcano": preload("res://assets/map/volcano/map_tiles.png"),
}
const DEFAULT_TILES := preload("res://assets/map/map_tiles.png")
const FRAME_WIDTH := 5.0
const FRAME_COLOR := Color("38555b")

const BLAST_DIRECTIONS: Array[Vector2i] = [
	Vector2i.UP,
	Vector2i.DOWN,
	Vector2i.LEFT,
	Vector2i.RIGHT,
]

## The map shown in the Godot editor only, so map.tscn and match.tscn have something to look at.
## A copy of the server's test arena in server/src/game.js. Change it freely: the game always shows
## the map from match_start, and these rows are never saved into a scene.
const EDITOR_PREVIEW: Array[String] = [
	"################",
	"#..............#",
	"#..............#",
	"#..............#",
	"#..............#",
	"#..............#",
	"#.......+......#",
	"#..............#",
	"#..............#",
	"#..............#",
	"#..............#",
	"################",
]

var _size := Vector2i.ZERO
var _tile_chars := ""

@onready var _tiles: TileMapLayer = $Tiles


func _ready() -> void:
	if Engine.is_editor_hint():
		_show_editor_preview()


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

	_fill(_tiles, Vector2i(width, height), tiles)
	return true


## Paints a checked map onto layer and keeps its size and tiles for the lookups below.
func _fill(layer: TileMapLayer, size: Vector2i, tiles: String) -> void:
	layer.clear()
	for y in range(size.y):
		for x in range(size.x):
			_set_cell(layer, Vector2i(x, y), tiles[y * size.x + x])

	_size = size
	_tile_chars = tiles
	queue_redraw()


## Paints EDITOR_PREVIEW on an extra layer with no owner. Godot saves only nodes the scene owns, so the
## preview never ends up in map.tscn or in a scene that instances it, and Tiles stays empty until set_layout().
func _show_editor_preview() -> void:
	var preview := TileMapLayer.new()
	preview.tile_set = _tiles.tile_set
	preview.position = _tiles.position
	add_child(preview, false, INTERNAL_MODE_FRONT)
	var size := Vector2i(EDITOR_PREVIEW[0].length(), EDITOR_PREVIEW.size())
	_fill(preview, size, "".join(PackedStringArray(EDITOR_PREVIEW)))


## Changes the look of the map, not its rules. An unknown or empty name shows the default map.
func set_theme(theme: String) -> void:
	# Change a copy, so map_tiles.tres and other maps keep their own look.
	var tile_set := _tiles.tile_set.duplicate(true) as TileSet
	(tile_set.get_source(SOURCE_ID) as TileSetAtlasSource).texture = THEMES.get(theme, DEFAULT_TILES)
	_tiles.tile_set = tile_set


func map_size() -> Vector2i:
	return _size


func is_in_bounds(tile: Vector2i) -> bool:
	return tile.x >= 0 and tile.y >= 0 and tile.x < _size.x and tile.y < _size.y


## Returns the tile character (".", "#", or "+") at tile, or "" if out of bounds.
func tile_at(tile: Vector2i) -> String:
	if not is_in_bounds(tile):
		return ""
	return _tile_chars[tile.y * _size.x + tile.x]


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


func apply_tile_changes(changes: Variant) -> void:
	if _size.x <= 0 or _size.y <= 0:
		return
	if changes is Dictionary:
		@warning_ignore("integer_division")
		for index: Variant in changes:
			if not (index is int) or index < 0 or index >= _tile_chars.length():
				continue
			var value: Variant = changes[index]
			if not (value is String) or not ATLAS_BY_CHAR.has(value):
				continue
			_tile_chars[index] = value
			_set_cell(_tiles, Vector2i(index % _size.x, index / _size.x), value)
	elif changes is Array:
		for entry: Variant in changes:
			if not (entry is Dictionary):
				continue
			var raw_x: Variant = entry.get("x")
			var raw_y: Variant = entry.get("y")
			var value: Variant = entry.get("tile")
			if (
				not _is_non_negative_int(raw_x)
				or not _is_non_negative_int(raw_y)
				or raw_x >= _size.x
				or raw_y >= _size.y
				or not (value is String)
				or not ATLAS_BY_CHAR.has(value)
			):
				continue
			var tile := Vector2i(int(raw_x), int(raw_y))
			_tile_chars[tile.y * _size.x + tile.x] = value
			_set_cell(_tiles, tile, value)


func apply_full_tiles(tiles: String) -> bool:
	return set_layout({"width": _size.x, "height": _size.y, "tiles": tiles})


## Paints one tile character onto layer: Tiles in a match, or the editor preview's layer.
func _set_cell(layer: TileMapLayer, tile: Vector2i, value: String) -> void:
	var atlas: Vector2i = ATLAS_BY_CHAR[value]
	if atlas == FLOOR and (tile.x + tile.y) % 2 == 1:
		atlas = FLOOR_ALT
	layer.set_cell(tile, SOURCE_ID, atlas)


func tile_center(tile: Vector2i) -> Vector2:
	return _tiles.position + _tiles.map_to_local(tile)


## Size of one tile in the TileSet, in pixels.
func tile_size() -> Vector2i:
	return _tiles.tile_set.tile_size


## The board in this node's coordinates, from the top-left corner of tile (0, 0).
func board_rect() -> Rect2:
	return Rect2(_tiles.position, Vector2(_size * _tiles.tile_set.tile_size))


func center() -> Vector2:
	return _tiles.position + Vector2(_size * _tiles.tile_set.tile_size) / 2.0


func _draw() -> void:
	# Only the frame around the board. Drawn under the Tiles child.
	if _size == Vector2i.ZERO:
		return
	var board := board_rect()
	draw_rect(board.grow(FRAME_WIDTH / 2.0), FRAME_COLOR, false, FRAME_WIDTH)


func _is_positive_int(value: Variant) -> bool:
	if value is int:
		return value >= 1
	if value is float:
		return is_finite(value) and value >= 1.0 and value == floor(value)
	return false


func _is_non_negative_int(value: Variant) -> bool:
	if value is int:
		return value >= 0
	if value is float:
		return is_finite(value) and value >= 0.0 and value == floor(value)
	return false
