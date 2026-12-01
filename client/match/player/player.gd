extends Node2D

const LOCAL_NAME_COLOR := Color("a5f5cf")
const REMOTE_NAME_COLOR := Color(0.91, 0.95, 1, 1)
const FACING_DIRECTIONS := {
	"up": Vector2.UP,
	"down": Vector2.DOWN,
	"left": Vector2.LEFT,
	"right": Vector2.RIGHT,
}

var _is_local := false
var _direction := Vector2.DOWN

@onready var _name_label: Label = $NameLabel


func configure(display_name: String, is_local: bool) -> void:
	_is_local = is_local
	_name_label.text = display_name
	z_index = 1 if is_local else 0
	_name_label.add_theme_color_override("font_color", LOCAL_NAME_COLOR if is_local else REMOTE_NAME_COLOR)
	queue_redraw()


func set_facing(facing: String) -> void:
	if not FACING_DIRECTIONS.has(facing):
		push_warning("Player.set_facing() ignored unknown facing '%s'." % facing)
		return

	var direction: Vector2 = FACING_DIRECTIONS[facing]
	if _direction != direction:
		_direction = direction
		queue_redraw()


func _draw() -> void:
	var body_color := Color("64e3ab") if _is_local else Color("8bb8ef")
	var outline := Color("13242c")
	draw_circle(Vector2(0, 4), 27.0, outline, true, -1.0, true)
	if _is_local:
		draw_arc(Vector2.ZERO, 30.0, 0.0, TAU, 40, body_color, 2.0, true)
	draw_circle(Vector2.ZERO, 24.0, body_color, true, -1.0, true)
	var side := _direction.orthogonal()
	var arrow := PackedVector2Array([
		_direction * 13.0,
		-_direction * 7.0 + side * 8.0,
		-_direction * 7.0 - side * 8.0,
	])
	draw_colored_polygon(arrow, outline)
