extends Node2D

const TILE_SIZE := 96.0
const FLOOR_LIGHT := Color("243d44")
const FLOOR_DARK := Color("20363d")

var _size := Vector2i.ZERO
var _tiles := ""


func set_layout(layout: Dictionary) -> void:
	var width := int(layout.get("width", 0))
	var height := int(layout.get("height", 0))
	var tiles: Variant = layout.get("tiles", null)
	if (
		width <= 0 or height <= 0
		or not (tiles is String)
		or tiles.length() != width * height
		or tiles.count(".") + tiles.count("#") + tiles.count("+") != tiles.length()
	):
		push_error("Map.set_layout() requires positive dimensions and one tile character (., #, or +) per cell.")
		_size = Vector2i.ZERO
		_tiles = ""
		queue_redraw()
		return

	_size = Vector2i(width, height)
	_tiles = tiles
	queue_redraw()


func tile_center(tile: Vector2i) -> Vector2:
	return (Vector2(tile) + Vector2(0.5, 0.5)) * TILE_SIZE


func center() -> Vector2:
	return Vector2(_size) * (TILE_SIZE / 2.0)


func _draw() -> void:
	if _tiles.is_empty():
		return

	var board := Rect2(Vector2.ZERO, Vector2(_size) * TILE_SIZE)
	draw_rect(board.grow(5.0), Color("38555b"))
	draw_rect(board, Color("15282e"))
	for y in range(_size.y):
		for x in range(_size.x):
			var origin := Vector2(x, y) * TILE_SIZE
			var tile := Rect2(origin + Vector2.ONE, Vector2.ONE * (TILE_SIZE - 2.0))
			var floor_color := FLOOR_LIGHT if (x + y) % 2 == 0 else FLOOR_DARK
			draw_rect(tile, floor_color)
			match _tiles[y * _size.x + x]:
				"#":
					_draw_wall(origin, Color("486872"), Color("647e86"))
				"+":
					_draw_wall(origin, Color("925b37"), Color("c38b55"))
					draw_line(origin + Vector2(18, 67), origin + Vector2(78, 19), Color("c38b55"), 6.0)


func _draw_wall(origin: Vector2, face: Color, edge: Color) -> void:
	draw_rect(Rect2(origin + Vector2(5, 10), Vector2(86, 83)), Color("142329"))
	draw_rect(Rect2(origin + Vector2(5, 4), Vector2(86, 79)), face)
	draw_rect(Rect2(origin + Vector2(12, 11), Vector2(72, 65)), edge, false, 2.0)
