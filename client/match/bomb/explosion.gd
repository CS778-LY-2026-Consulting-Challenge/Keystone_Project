@tool
class_name ExplosionView
extends Node2D
## Simple, readable display of an active bomb explosion across its blast tiles (#105).

const ArtStyle = preload("res://match/art_style.gd")

const EXPLOSION_TEXTURE := preload("res://assets/bomb/explosion.png")

## Columns of explosion.png: one per mask of the neighbours that are also in the blast (#121).
const MASK_COLUMNS := 16
const NEIGHBOUR_BITS: Dictionary[Vector2i, int] = {
	Vector2i.UP: 1,
	Vector2i.RIGHT: 2,
	Vector2i.DOWN: 4,
	Vector2i.LEFT: 8,
}
## Rows of explosion.png, from white-hot to embers. A blast with no known duration stays on STILL_STAGE.
const STAGES := 4
const STILL_STAGE := 1

var _origin_cell := Vector2i.ZERO
var _blast_cells: Array[Vector2i] = []
var _cell_lookup: Dictionary[Vector2i, bool] = {}
var _tile_size := float(ArtStyle.TILE_SIZE)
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

	var row := _stage()
	var tint := Color(1.0, 1.0, 1.0, _opacity())
	var frame_size := EXPLOSION_TEXTURE.get_size() / Vector2(MASK_COLUMNS, STAGES)
	var half_tile := Vector2.ONE * (_tile_size * 0.5)
	for cell in _blast_cells:
		var mask := 0
		for direction: Vector2i in NEIGHBOUR_BITS:
			if _cell_lookup.has(cell + direction):
				mask |= NEIGHBOUR_BITS[direction]
		var offset := Vector2(cell - _origin_cell) * _tile_size
		draw_texture_rect_region(
			EXPLOSION_TEXTURE,
			Rect2(offset - half_tile, Vector2.ONE * _tile_size),
			Rect2(Vector2(mask, row) * frame_size, frame_size),
			tint
		)


func _stage() -> int:
	if _duration_ms <= 0.0 or _remaining_ms < 0.0:
		return STILL_STAGE
	var elapsed := 1.0 - clampf(_remaining_ms / _duration_ms, 0.0, 1.0)
	return mini(int(elapsed * STAGES), STAGES - 1)


func _set_cells(cells: Array[Vector2i]) -> void:
	_blast_cells.clear()
	_cell_lookup.clear()
	for cell in cells:
		if not _cell_lookup.has(cell):
			_cell_lookup[cell] = true
			_blast_cells.append(cell)


func _should_animate() -> bool:
	return _configured and _duration_ms > 0.0 and _remaining_ms > 0.0


## Fades the blast out, so players standing in it show again before it ends.
func _opacity() -> float:
	if _duration_ms <= 0.0 or _remaining_ms < 0.0:
		return 1.0
	return clampf(_remaining_ms / _duration_ms * 1.6, 0.25, 1.0)
