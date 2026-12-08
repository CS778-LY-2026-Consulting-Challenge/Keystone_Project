extends Node2D
## Volcanic vent tiles (#290): the "v" tiles of match_start.map.terrain (16 tiles in the island's Volcano biome).
## Vents follow a deterministic cycle from elapsedMs matching server/src/game.js:
## 8 s calm -> 2 s warning (glowing amber/orange cracks and rising sparks) -> 2 s erupting (fiery lava plume).
## Drawn in code in palette colours, so no image file or map.tscn edit is needed.

const ArtStyle = preload("res://match/art_style.gd")

const VENT_CALM_MS := 8000
const VENT_WARNING_MS := 2000
const VENT_ERUPT_MS := 2000
const VENT_CYCLE_MS := VENT_CALM_MS + VENT_WARNING_MS + VENT_ERUPT_MS

const ROCK_DARK := Color("4e484a")
const ROCK_MID := Color("695953")
const FISSURE_CALM := Color("2b2129")
const EMBER_DIM := Color("a83232")
const WARNING_ORANGE := Color("f07c2e")
const WARNING_GOLD := Color("ffd84a")
const ERUPT_OUTER := Color("e0394c")
const ERUPT_MID := Color("f07c2e")
const ERUPT_CORE := Color("ffd84a")
const ERUPT_HOT := Color("ffffff")

## Set by Map: the vent cells and how to place them.
var cells: Array[Vector2i] = []
var cell_origin := Callable()  # func(cell: Vector2i) -> Vector2, top-left corner of the cell
var cell_size := Vector2.ONE * ArtStyle.TILE_SIZE
var is_open := Callable()  # func(cell: Vector2i) -> bool, false once the tile has collapsed

var _elapsed_ms := 0
var _time := 0.0
var _phase := "calm"


static func phase_at(elapsed_ms: int) -> String:
	if elapsed_ms < 0:
		return "calm"
	var offset := posmod(elapsed_ms, VENT_CYCLE_MS)
	if offset < VENT_CALM_MS:
		return "calm"
	if offset < VENT_CALM_MS + VENT_WARNING_MS:
		return "warning"
	return "erupting"


static func phase_progress(elapsed_ms: int) -> float:
	if elapsed_ms < 0:
		return 0.0
	var offset := posmod(elapsed_ms, VENT_CYCLE_MS)
	if offset < VENT_CALM_MS:
		return float(offset) / float(VENT_CALM_MS)
	if offset < VENT_CALM_MS + VENT_WARNING_MS:
		return float(offset - VENT_CALM_MS) / float(VENT_WARNING_MS)
	return float(offset - VENT_CALM_MS - VENT_WARNING_MS) / float(VENT_ERUPT_MS)


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	set_process(false)


func set_cells(value: Array[Vector2i]) -> void:
	cells = value
	_elapsed_ms = 0
	_phase = "calm"
	set_process(not cells.is_empty())
	queue_redraw()


func show_elapsed(elapsed_ms: int) -> void:
	if elapsed_ms < 0:
		return
	_elapsed_ms = elapsed_ms
	_phase = phase_at(elapsed_ms)
	queue_redraw()


func current_phase() -> String:
	return _phase


func _process(delta: float) -> void:
	_time += delta
	if _phase != "calm":
		queue_redraw()


func _draw() -> void:
	if not cell_origin.is_valid() or cells.is_empty():
		return
	var size := ArtStyle.TILE_SIZE
	var pixel := cell_size / float(size)
	var progress := phase_progress(_elapsed_ms)
	var pulse := 0.5 + 0.5 * sin(_time * (14.0 if _phase == "erupting" else 8.0 + progress * 12.0))
	for cell in cells:
		if is_open.is_valid() and not is_open.call(cell):
			continue
		var origin: Vector2 = cell_origin.call(cell)
		_draw_vent_base(origin, pixel)
		if _phase == "warning":
			_draw_warning(origin, pixel, progress, pulse)
		elif _phase == "erupting":
			_draw_eruption(origin, pixel, pulse)


func _draw_vent_base(origin: Vector2, pixel: Vector2) -> void:
	# Compact volcanic crater rim in the middle of the tile.
	draw_rect(Rect2(origin + Vector2(3, 5) * pixel, Vector2(10, 7) * pixel), ArtStyle.MARKER_OUTLINE_COLOR)
	draw_rect(Rect2(origin + Vector2(4, 6) * pixel, Vector2(8, 5) * pixel), ROCK_DARK)
	draw_rect(Rect2(origin + Vector2(5, 6) * pixel, Vector2(6, 2) * pixel), ROCK_MID)
	draw_rect(Rect2(origin + Vector2(5, 7) * pixel, Vector2(6, 3) * pixel), FISSURE_CALM)
	draw_rect(Rect2(origin + Vector2(7, 8) * pixel, Vector2(2, 1) * pixel), EMBER_DIM)


func _draw_warning(origin: Vector2, pixel: Vector2, progress: float, pulse: float) -> void:
	var glow_alpha := lerpf(0.35, 0.85, clampf(progress * 0.6 + pulse * 0.4, 0.0, 1.0))
	var border_color := WARNING_GOLD if pulse > 0.65 else WARNING_ORANGE
	border_color.a = glow_alpha
	# Warning border around the tile perimeter so danger is readable at a glance.
	draw_rect(Rect2(origin + Vector2(1, 1) * pixel, Vector2(14, 1) * pixel), border_color)
	draw_rect(Rect2(origin + Vector2(1, 14) * pixel, Vector2(14, 1) * pixel), border_color)
	draw_rect(Rect2(origin + Vector2(1, 2) * pixel, Vector2(1, 12) * pixel), border_color)
	draw_rect(Rect2(origin + Vector2(14, 2) * pixel, Vector2(1, 12) * pixel), border_color)
	# Glowing magma inside the crater and rising spark pixels.
	draw_rect(Rect2(origin + Vector2(5, 7) * pixel, Vector2(6, 3) * pixel), WARNING_ORANGE)
	draw_rect(Rect2(origin + Vector2(6, 8) * pixel, Vector2(4, 1) * pixel), WARNING_GOLD)
	var rise := roundi(fmod(_time * 8.0, 4.0))
	draw_rect(Rect2(origin + Vector2(6, 5 - rise) * pixel, pixel), WARNING_GOLD)
	draw_rect(Rect2(origin + Vector2(10, 6 - (rise + 2) % 4) * pixel, pixel), WARNING_ORANGE)


func _draw_eruption(origin: Vector2, pixel: Vector2, pulse: float) -> void:
	var flash := ERUPT_HOT if pulse > 0.5 else ERUPT_CORE
	# Fiery tile fill + bright lava plume.
	var glow := ERUPT_OUTER
	glow.a = 0.55
	draw_rect(Rect2(origin + Vector2(1, 1) * pixel, Vector2(14, 14) * pixel), glow)
	draw_rect(Rect2(origin + Vector2(2, 2) * pixel, Vector2(12, 12) * pixel), ERUPT_OUTER)
	draw_rect(Rect2(origin + Vector2(3, 3) * pixel, Vector2(10, 10) * pixel), ERUPT_MID)
	draw_rect(Rect2(origin + Vector2(5, 4) * pixel, Vector2(6, 8) * pixel), ERUPT_CORE)
	draw_rect(Rect2(origin + Vector2(6, 5) * pixel, Vector2(4, 5) * pixel), flash)
	var jitter := 1 if pulse > 0.5 else 0
	draw_rect(Rect2(origin + Vector2(4 + jitter, 2) * pixel, pixel), ERUPT_HOT)
	draw_rect(Rect2(origin + Vector2(11 - jitter, 3) * pixel, pixel), ERUPT_CORE)
