@tool
class_name ExplosionView
extends Node2D
## Simple, readable display of an active bomb explosion across its blast tiles (#105).

const ArtStyle = preload("res://match/art_style.gd")

const OUTER_INSET := 0.5
const MID_INSET := 2.0
const CORE_INSET := 4.2
const BORDER_WIDTH := 0.85

const COLOR_OUTER := Color(1.0, 0.34, 0.06, 0.86)
const COLOR_MID := Color(1.0, 0.62, 0.14, 0.92)
const COLOR_CORE := Color(1.0, 0.94, 0.58, 0.96)
const COLOR_BORDER := Color(1.0, 0.86, 0.34, 0.95)

var _origin_cell := Vector2i.ZERO
var _blast_cells: Array[Vector2i] = []
var _cell_lookup: Dictionary[Vector2i, bool] = {}
var _tile_size := float(ArtStyle.TILE_SIZE)
var _art_scale := 1.0
var _remaining_ms := -1.0
var _duration_ms := -1.0
var _configured := false


func _ready() -> void:
	set_process(_should_animate())


## Configures the explosion's origin cell (matching its node position), covered blast cells,
## tile size in world pixels, and optional remaining/total duration in milliseconds.
func configure(
		origin_cell: Vector2i,
		blast_cells: Array[Vector2i],
		tile_size: float,
		remaining_ms: float = -1.0,
		duration_ms: float = -1.0
) -> void:
	if not is_finite(tile_size) or tile_size <= 0.0:
		_configured = false
		set_process(false)
		queue_redraw()
		push_error("ExplosionView.configure() requires a positive finite tile_size.")
		return

	_tile_size = tile_size
	_art_scale = tile_size / float(ArtStyle.TILE_SIZE)
	_configured = true
	update_state(origin_cell, blast_cells, remaining_ms, duration_ms)


func update_state(
		origin_cell: Vector2i,
		blast_cells: Array[Vector2i],
		remaining_ms: float = -1.0,
		duration_ms: float = -1.0
) -> void:
	if not _configured:
		return

	_origin_cell = origin_cell
	_set_cells(blast_cells)
	if is_finite(remaining_ms) and remaining_ms >= 0.0:
		_remaining_ms = remaining_ms
	else:
		_remaining_ms = -1.0
	if is_finite(duration_ms) and duration_ms > 0.0:
		_duration_ms = maxf(duration_ms, _remaining_ms)
	elif _remaining_ms > 0.0 and _duration_ms <= 0.0:
		_duration_ms = _remaining_ms
	elif _remaining_ms < 0.0:
		_duration_ms = -1.0

	set_process(_should_animate())
	queue_redraw()


func get_origin_cell() -> Vector2i:
	return _origin_cell


func get_blast_cells() -> Array[Vector2i]:
	return _blast_cells.duplicate()


func _process(delta: float) -> void:
	if not _should_animate():
		set_process(false)
		return
	_remaining_ms = maxf(_remaining_ms - delta * 1000.0, 0.0)
	queue_redraw()
	if _remaining_ms <= 0.0:
		set_process(false)


func _draw() -> void:
	if not _configured or _blast_cells.is_empty():
		return

	var s := _art_scale
	var intensity := _intensity()
	var outer_color := _scaled_alpha(COLOR_OUTER, intensity)
	var mid_color := _scaled_alpha(COLOR_MID, intensity)
	var core_color := _scaled_alpha(COLOR_CORE, intensity)
	var border_color := _scaled_alpha(COLOR_BORDER, intensity)

	var half_tile := Vector2.ONE * (_tile_size * 0.5)
	var outer_inset := OUTER_INSET * s
	var mid_inset := MID_INSET * s
	var core_inset := CORE_INSET * s
	var outer_size := Vector2.ONE * maxf(_tile_size - outer_inset * 2.0, 1.0)
	var mid_size := Vector2.ONE * maxf(_tile_size - mid_inset * 2.0, 1.0)
	var core_size := Vector2.ONE * maxf(_tile_size - core_inset * 2.0, 1.0)

	# Pass 1: outer blast fill and bright rim for every hit tile.
	for cell in _blast_cells:
		var offset := Vector2(cell - _origin_cell) * _tile_size
		var outer_rect := Rect2(offset - half_tile + Vector2.ONE * outer_inset, outer_size)
		draw_rect(outer_rect, outer_color, true)
		draw_rect(outer_rect, border_color, false, BORDER_WIDTH * s)

	# Pass 2: inner mid-flame for every hit tile.
	for cell in _blast_cells:
		var offset := Vector2(cell - _origin_cell) * _tile_size
		var mid_rect := Rect2(offset - half_tile + Vector2.ONE * mid_inset, mid_size)
		draw_rect(mid_rect, mid_color, true)

	# Pass 3: connected hot core drawn after all mid-flames so down/right bridges stay unobstructed.
	for cell in _blast_cells:
		var offset := Vector2(cell - _origin_cell) * _tile_size
		var core_rect := Rect2(offset - half_tile + Vector2.ONE * core_inset, core_size)
		draw_rect(core_rect, core_color, true)

		if _cell_lookup.has(cell + Vector2i.RIGHT):
			var bridge_h := Rect2(
				Vector2(offset.x + core_size.x * 0.5, offset.y - core_size.y * 0.5),
				Vector2(_tile_size - core_size.x, core_size.y)
			)
			draw_rect(bridge_h, core_color, true)

		if _cell_lookup.has(cell + Vector2i.DOWN):
			var bridge_v := Rect2(
				Vector2(offset.x - core_size.x * 0.5, offset.y + core_size.y * 0.5),
				Vector2(core_size.x, _tile_size - core_size.y)
			)
			draw_rect(bridge_v, core_color, true)


func _set_cells(cells: Array[Vector2i]) -> void:
	_blast_cells.clear()
	_cell_lookup.clear()
	for cell in cells:
		if not _cell_lookup.has(cell):
			_cell_lookup[cell] = true
			_blast_cells.append(cell)


func _should_animate() -> bool:
	return _configured and _duration_ms > 0.0 and _remaining_ms > 0.0


func _intensity() -> float:
	if _duration_ms <= 0.0 or _remaining_ms < 0.0:
		return 1.0
	var ratio := clampf(_remaining_ms / _duration_ms, 0.0, 1.0)
	return clampf(ratio * 1.6, 0.25, 1.0)


func _scaled_alpha(color: Color, factor: float) -> Color:
	return Color(color.r, color.g, color.b, color.a * factor)
