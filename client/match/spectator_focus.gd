@tool
extends Node2D
## A persistent frame and pointer identify the survivor selected by the spectator camera.

const ArtStyle = preload("res://match/art_style.gd")
const SETTLE_TIME := 0.22
const CORNER_SIGNS := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]

var _tile_height := 1.0
var _elapsed := 0.0


func _ready() -> void:
	clear()


func highlight(at: Vector2, tile_height: float) -> void:
	global_position = at
	_tile_height = tile_height
	_elapsed = 0.0
	show()
	set_process(true)
	queue_redraw()


func clear() -> void:
	hide()
	set_process(false)


func _process(delta: float) -> void:
	_elapsed = minf(_elapsed + delta, SETTLE_TIME)
	if _elapsed >= SETTLE_TIME:
		set_process(false)
	queue_redraw()


func _draw() -> void:
	if Engine.is_editor_hint() or not visible:
		return
	var settle := smoothstep(0.0, SETTLE_TIME, _elapsed)
	# Frame the sprite and its feet above the nameplate.
	var center := Vector2.UP * (_tile_height * 0.09)
	var extent := Vector2(0.73, 0.65).lerp(Vector2(0.60, 0.53), settle) * _tile_height
	var length := _tile_height * 0.24
	var stroke := _tile_height * 0.065
	var tint := ArtStyle.SPECTATOR_FOCUS_COLOR
	var outline := ArtStyle.MARKER_OUTLINE_COLOR
	# The thin sides stay visible after the initial animation. The heavier
	# corners and pointer remain readable against bright tiles and blasts.
	var frame := Rect2(center - extent, extent * 2.0)
	draw_rect(frame, outline, false, stroke * 1.15, true)
	draw_rect(frame, Color(tint, 0.8), false, stroke * 0.5, true)
	for direction: Vector2 in CORNER_SIGNS:
		var corner := center + extent * direction
		var line := PackedVector2Array([
			corner - Vector2(direction.x * length, 0),
			corner,
			corner - Vector2(0, direction.y * length),
		])
		draw_polyline(line, outline, stroke * 2.0, true)
		draw_polyline(line, tint, stroke, true)

	var pointer_top := center + Vector2.UP * (extent.y + _tile_height * 0.28)
	var half_width := _tile_height * 0.18
	var pointer := PackedVector2Array([
		pointer_top + Vector2.LEFT * half_width,
		pointer_top + Vector2.RIGHT * half_width,
		pointer_top + Vector2.DOWN * (_tile_height * 0.24),
	])
	draw_colored_polygon(pointer, tint)
	pointer.append(pointer[0])
	draw_polyline(pointer, outline, stroke, true)
