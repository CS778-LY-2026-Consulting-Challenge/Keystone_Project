extends Node2D

const BOARD_SIZE := Vector2i(8, 6)
const TILE_SIZE := 88
const BOARD_ORIGIN := Vector2(608, 300)
const OBSTACLES: Array[Vector2i] = [Vector2i(3, 2), Vector2i(3, 3), Vector2i(5, 1)]
const STEPS := {
	"move_up": Vector2i.UP, "move_down": Vector2i.DOWN,
	"move_left": Vector2i.LEFT, "move_right": Vector2i.RIGHT,
}

var _cell := Vector2i(1, 2)


func _unhandled_input(event: InputEvent) -> void:
	for action: String in STEPS:
		if not event.is_action_pressed(action):
			continue
		var direction: Vector2i = STEPS[action]
		var next := _cell + direction
		if Rect2i(Vector2i.ZERO, BOARD_SIZE).has_point(next) and next not in OBSTACLES:
			_cell = next
			queue_redraw()
		get_viewport().set_input_as_handled()
		return


func _draw() -> void:
	draw_rect(get_viewport_rect(), Color("101a1e"))
	var font := ThemeDB.fallback_font
	draw_string(font, BOARD_ORIGIN + Vector2(0, -70), "Grid movement practice", HORIZONTAL_ALIGNMENT_LEFT, -1, 46, Color("eff8f7"))
	draw_string(font, BOARD_ORIGIN + Vector2(0, -25), "WASD or arrows to move around the blocks", HORIZONTAL_ALIGNMENT_LEFT, -1, 27, Color("adc5c6"))
	for y in range(BOARD_SIZE.y):
		for x in range(BOARD_SIZE.x):
			var tile := Vector2i(x, y)
			var color := Color("385158") if tile in OBSTACLES else Color("1a2b30")
			var rect := Rect2(BOARD_ORIGIN + Vector2(tile * TILE_SIZE), Vector2.ONE * (TILE_SIZE - 2))
			draw_rect(rect, color)
	var center := BOARD_ORIGIN + Vector2(_cell * TILE_SIZE) + Vector2.ONE * (TILE_SIZE / 2.0 - 1.0)
	draw_circle(center, 24.0, Color("80e0b8"))
