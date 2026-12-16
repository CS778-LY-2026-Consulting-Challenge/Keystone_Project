@tool
class_name ExplosionView
extends Node2D
## Simple, readable display of an active bomb explosion across its blast tiles (#105).
##
## Each cell's neighbour mask and rectangles are worked out once when the cells change, not on every draw. The
## node redraws only when the blast moves to the next row of explosion.png; the fade is self_modulate, so it needs
## no redraw (#429).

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
var _tile_size := float(ArtStyle.TILE_SIZE)
var _remaining_ms := -1.0
var _duration_ms := -1.0
var _configured := false
## Worked out by _set_cells() and _build_geometry(): where each cell draws, and its column of explosion.png.
var _masks := PackedInt32Array()
var _cell_rects: Array[Rect2] = []
var _geometry_dirty := true
## The row of explosion.png the last _draw() used, or -1 before the first.
var _drawn_stage := -1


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

	if tile_size != _tile_size:
		_tile_size = tile_size
		_geometry_dirty = true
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

	if origin_cell != _origin_cell:
		_origin_cell = origin_cell
		_geometry_dirty = true
	if _set_cells(blast_cells):
		_geometry_dirty = true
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
	_refresh()


func get_origin_cell() -> Vector2i:
	return _origin_cell


func get_blast_cells() -> Array[Vector2i]:
	return _blast_cells.duplicate()


func _process(delta: float) -> void:
	if not _should_animate():
		set_process(false)
		return
	_remaining_ms = maxf(_remaining_ms - delta * 1000.0, 0.0)
	_refresh()
	if _remaining_ms <= 0.0:
		set_process(false)


## Fades with self_modulate, which costs no redraw, and redraws only when the cells or the row change. The tiles
## never overlap, so fading the whole node looks the same as tinting each tile.
func _refresh() -> void:
	var opacity := _opacity() if _configured else 1.0
	if not is_equal_approx(self_modulate.a, opacity):
		self_modulate = Color(1.0, 1.0, 1.0, opacity)
	if _geometry_dirty or _stage() != _drawn_stage:
		queue_redraw()


func _draw() -> void:
	if _geometry_dirty:
		_build_geometry()
	if not _configured or _blast_cells.is_empty():
		_drawn_stage = -1
		return

	_drawn_stage = _stage()
	var frame_size := EXPLOSION_TEXTURE.get_size() / Vector2(MASK_COLUMNS, STAGES)
	for i in _blast_cells.size():
		draw_texture_rect_region(
			EXPLOSION_TEXTURE,
			_cell_rects[i],
			Rect2(Vector2(_masks[i], _drawn_stage) * frame_size, frame_size)
		)


## Where each cell draws, relative to the origin cell. Runs only after the cells, origin or tile size change.
func _build_geometry() -> void:
	_geometry_dirty = false
	_cell_rects.clear()
	var half_tile := Vector2.ONE * (_tile_size * 0.5)
	for cell in _blast_cells:
		_cell_rects.append(Rect2(Vector2(cell - _origin_cell) * _tile_size - half_tile, Vector2.ONE * _tile_size))


func _stage() -> int:
	if _duration_ms <= 0.0 or _remaining_ms < 0.0:
		return STILL_STAGE
	var elapsed := 1.0 - clampf(_remaining_ms / _duration_ms, 0.0, 1.0)
	return mini(int(elapsed * STAGES), STAGES - 1)


## Takes the cells without repeats and works out each one's neighbour mask. Returns false when they are the same
## cells as before, which is what most snapshots send.
func _set_cells(cells: Array[Vector2i]) -> bool:
	var lookup: Dictionary[Vector2i, bool] = {}
	var unique: Array[Vector2i] = []
	for cell in cells:
		if not lookup.has(cell):
			lookup[cell] = true
			unique.append(cell)
	if unique == _blast_cells:
		return false
	_blast_cells = unique
	_masks.resize(unique.size())
	for i in unique.size():
		var mask := 0
		for direction: Vector2i in NEIGHBOUR_BITS:
			if lookup.has(unique[i] + direction):
				mask |= NEIGHBOUR_BITS[direction]
		_masks[i] = mask
	return true


func _should_animate() -> bool:
	return _configured and _duration_ms > 0.0 and _remaining_ms > 0.0


## Fades the blast out, so players standing in it show again before it ends.
func _opacity() -> float:
	if _duration_ms <= 0.0 or _remaining_ms < 0.0:
		return 1.0
	return clampf(_remaining_ms / _duration_ms * 1.6, 0.25, 1.0)
