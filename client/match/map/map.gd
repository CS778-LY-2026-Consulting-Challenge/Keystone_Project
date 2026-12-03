@tool
extends Node2D

## Tile coordinates in the atlas of map_tiles.tres. Keep this order when replacing map_tiles.png.
const SOURCE_ID := 0
const FLOOR := Vector2i(0, 0)
const FLOOR_ALT := Vector2i(1, 0)
const SOLID_WALL := Vector2i(2, 0)
const BREAKABLE_WALL := Vector2i(3, 0)
const ATLAS_BY_CHAR := {".": FLOOR, "#": SOLID_WALL, "+": BREAKABLE_WALL}
const Island = preload("res://match/map/island.gd")
const MINIMAP_COLORS := {".": Color("ffcb8d"), "#": Color("5f7160"), "+": Color("e46d3a")}
## Above players (0 to 2) and below bombs (4), so nobody can hide a bomb behind a tree.
const OVERHANG_Z_INDEX := 3
## How solid an object looks while a player is behind it, and how long it takes to change. Otherwise it is opaque.
const OVERHANG_ALPHA := 0.5
const OVERHANG_FADE_SECONDS := 0.12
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

## Sent when tiles change during a match, with the changed tiles, or with none after a full map.
signal tiles_changed(tiles: Array[Vector2i])

var _size := Vector2i.ZERO
var _tile_chars := ""
## The optional match_start.map.name and terrain (#121). "" if the server sends none.
var _name := ""
var _terrain := ""
## The picture under the tiles of a map that has one, or null. It already shows the walls in Island.ROWS.
var _picture: Sprite2D
var _default_tile_set: TileSet
## The upper part of the object over each tile, and those with a player behind them.
var _overhangs: Dictionary[Vector2i, Sprite2D] = {}
var _faded: Dictionary[Sprite2D, bool] = {}
var _fade_tweens: Dictionary[Sprite2D, Tween] = {}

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

	var map_name: Variant = layout.get("name")
	var terrain: Variant = layout.get("terrain")
	_name = map_name if map_name is String else ""
	_terrain = terrain if terrain is String and terrain.length() == tiles.length() else ""
	_show_picture(_name == Island.NAME and Vector2i(width, height) == Island.size())
	_fill(_tiles, Vector2i(width, height), tiles)
	return true


## Puts the island's picture under the tiles, or takes it away.
func _show_picture(shown: bool) -> void:
	if shown == (_picture != null):
		return
	if not shown:
		_picture.queue_free()
		_picture = null
		_overhangs.clear()
		_faded.clear()
		_fade_tweens.clear()
		_tiles.tile_set = _default_tile_set
		return
	_picture = Sprite2D.new()
	_picture.texture = Island.GROUND
	_picture.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_picture.centered = false
	_picture.position = _tiles.position
	_picture.scale = Vector2(Island.size() * tile_size()) / Island.GROUND.get_size()
	add_child(_picture)
	move_child(_picture, 0)
	_add_overhangs()
	# Change a copy, so map_tiles.tres and other maps keep their own look.
	_default_tile_set = _tiles.tile_set
	var tile_set := _default_tile_set.duplicate(true) as TileSet
	(tile_set.get_source(SOURCE_ID) as TileSetAtlasSource).texture = Island.TILES
	_tiles.tile_set = tile_set


## One sprite for the upper part of each standing object, so each can fade on its own.
func _add_overhangs() -> void:
	var tile := Island.OVERHANG.get_size() / Vector2(Island.size())
	for rect: Rect2i in Island.Rows.OVERHANGS:
		var sprite := Sprite2D.new()
		sprite.texture = Island.OVERHANG
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		sprite.region_enabled = true
		sprite.region_rect = Rect2(Vector2(rect.position) * tile, Vector2(rect.size) * tile)
		sprite.centered = false
		sprite.position = sprite.region_rect.position
		sprite.z_index = OVERHANG_Z_INDEX
		_picture.add_child(sprite)
		for y in range(rect.position.y, rect.end.y):
			for x in range(rect.position.x, rect.end.x):
				_overhangs[Vector2i(x, y)] = sprite


## Makes the objects with a player behind them see-through, and the others opaque. spots are the players'
## positions in this node's coordinates.
func fade_overhangs(spots: Array[Vector2]) -> void:
	if _overhangs.is_empty():
		return
	var behind: Dictionary[Sprite2D, bool] = {}
	for spot in spots:
		var sprite: Sprite2D = _overhangs.get(_tiles.local_to_map(spot - _tiles.position))
		if sprite != null:
			behind[sprite] = true
	for sprite: Sprite2D in behind:
		if not _faded.has(sprite):
			_fade(sprite, OVERHANG_ALPHA)
	for sprite: Sprite2D in _faded:
		if not behind.has(sprite):
			_fade(sprite, 1.0)
	_faded = behind


## Fades the sprite alone: the ground picture shows the same art under it, below the players.
## A new fade stops the one still running on the same sprite.
func _fade(sprite: Sprite2D, alpha: float) -> void:
	var running: Tween = _fade_tweens.get(sprite)
	if running != null:
		running.kill()
	var tween := sprite.create_tween()
	tween.tween_property(sprite, "modulate:a", alpha, OVERHANG_FADE_SECONDS)
	_fade_tweens[sprite] = tween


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


func map_size() -> Vector2i:
	return _size


func is_in_bounds(tile: Vector2i) -> bool:
	return tile.x >= 0 and tile.y >= 0 and tile.x < _size.x and tile.y < _size.y


## Returns the tile character (".", "#", or "+") at tile, or "" if out of bounds.
func tile_at(tile: Vector2i) -> String:
	if not is_in_bounds(tile):
		return ""
	return _tile_chars[tile.y * _size.x + tile.x]


## Returns the special ground at tile, as in Protocol v0's map.terrain ("i", "m", "q", "v" or "g"), or "." for plain
## ground. It has no effect on the rules yet.
func terrain_at(tile: Vector2i) -> String:
	if _terrain.is_empty() or not is_in_bounds(tile):
		return "."
	return _terrain[tile.y * _size.x + tile.x]


## The name of the part of the map tile is in, or "" if this map has no named parts.
func area_name(tile: Vector2i) -> String:
	return Island.area_name(tile) if _picture != null and is_in_bounds(tile) else ""


## A small picture of the map: the island's own, or one pixel per tile. It shows the map as it is now.
func minimap() -> Image:
	if _picture != null:
		var image := Island.GROUND.get_image()
		image.resize(_size.x * 2, _size.y * 2, Image.INTERPOLATE_BILINEAR)
		return image
	var pixels := Image.create(_size.x, _size.y, false, Image.FORMAT_RGBA8)
	for y in _size.y:
		for x in _size.x:
			pixels.set_pixel(x, y, minimap_color(Vector2i(x, y)))
	return pixels


## True if minimap() has one pixel per tile, so it changes when the tiles do. The island's picture has no crates.
func minimap_shows_tiles() -> bool:
	return _picture == null


## The colour of tile in a minimap of tiles.
func minimap_color(tile: Vector2i) -> Color:
	return MINIMAP_COLORS[_tile_chars[tile.y * _size.x + tile.x]]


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
	var changed: Array[Vector2i] = []
	if changes is Dictionary:
		@warning_ignore("integer_division")
		for index: Variant in changes:
			if not (index is int) or index < 0 or index >= _tile_chars.length():
				continue
			var value: Variant = changes[index]
			if not (value is String) or not ATLAS_BY_CHAR.has(value):
				continue
			_tile_chars[index] = value
			changed.append(Vector2i(index % _size.x, index / _size.x))
			_set_cell(_tiles, changed.back(), value)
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
			changed.append(tile)
			_set_cell(_tiles, tile, value)
	if not changed.is_empty():
		tiles_changed.emit(changed)


func apply_full_tiles(tiles: String) -> bool:
	if not set_layout({"width": _size.x, "height": _size.y, "tiles": tiles, "name": _name, "terrain": _terrain}):
		return false
	tiles_changed.emit([] as Array[Vector2i])
	return true


## Paints one tile character onto layer: Tiles in a match, or the editor preview's layer.
func _set_cell(layer: TileMapLayer, tile: Vector2i, value: String) -> void:
	if _picture != null and value == Island.drawn_tile(tile):
		layer.erase_cell(tile)
		return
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
	if _size == Vector2i.ZERO or _picture != null:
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
