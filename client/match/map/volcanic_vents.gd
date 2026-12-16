extends Node2D
## Volcanic vent tiles (#290): the "v" tiles of match_start.map.terrain (16 tiles in the island's Volcano biome).
## Vents follow a deterministic cycle from elapsedMs matching server/src/game.js:
## 8 s calm -> 2 s warning (glowing amber/orange cracks and rising sparks) -> 2 s erupting (fiery lava plume).
## Drawn in code in palette colours, so no image file or map.tscn edit is needed.
##
## Three layers, so each part redraws only when it changes (#429). This node draws the craters, which redraw only
## when a vent collapses. WarningBorder draws the warning border; its glow is self_modulate, so it redraws only when
## the colour flips between orange and gold. Heat draws the magma, sparks and eruption, and redraws only when a spark
## moves or the eruption flashes. While the vents are calm, nothing runs or redraws.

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
## Where each vent that has not collapsed draws.
var _open_cells: Array[Vector2i] = []
var _open_origins := PackedVector2Array()
var _border: Node2D
var _heat: Node2D
## What the layers showed when they last drew: the border's colour and the heat layer's look, or -1.
var _drawn_border_gold := -1
var _drawn_heat := -1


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
	_border = Node2D.new()
	_border.name = "WarningBorder"
	_border.draw.connect(_draw_border)
	add_child(_border)
	_heat = Node2D.new()
	_heat.name = "Heat"
	_heat.draw.connect(_draw_heat)
	add_child(_heat)
	set_process(false)
	_show_phase()


func set_cells(value: Array[Vector2i]) -> void:
	cells = value
	_elapsed_ms = 0
	_phase = "calm"
	_open_cells.clear()
	_update_open_cells()
	queue_redraw()
	_show_phase()


func show_elapsed(elapsed_ms: int) -> void:
	if elapsed_ms < 0:
		return
	_elapsed_ms = elapsed_ms
	# Map applies the snapshot's tile changes before this, so this is when a vent can have collapsed.
	_update_open_cells()
	var phase := phase_at(elapsed_ms)
	if phase != _phase:
		_phase = phase
		_show_phase()
	elif _phase != "calm":
		_refresh()


func current_phase() -> String:
	return _phase


func _process(delta: float) -> void:
	_time += delta
	_refresh()


## Shows the layers the phase needs, and runs _process() only while the vents are not calm.
func _show_phase() -> void:
	if _border == null:
		return
	var active := _phase != "calm" and not _open_cells.is_empty()
	set_process(active)
	_border.visible = active and _phase == "warning"
	_heat.visible = active
	_drawn_border_gold = -1
	_drawn_heat = -1
	if active:
		_refresh()


## Sets the border's glow, which needs no redraw, and redraws a layer only when its look changes.
func _refresh() -> void:
	if _border == null or _open_cells.is_empty():
		return
	var pulse := _pulse()
	if _phase == "warning":
		var progress := phase_progress(_elapsed_ms)
		var glow_alpha := lerpf(0.35, 0.85, clampf(progress * 0.6 + pulse * 0.4, 0.0, 1.0))
		# Color keeps 32-bit floats, so compare loosely or this would set it again every frame.
		if not is_equal_approx(_border.self_modulate.a, glow_alpha):
			_border.self_modulate = Color(1.0, 1.0, 1.0, glow_alpha)
		if _drawn_border_gold != int(pulse > 0.65):
			_border.queue_redraw()
	if _drawn_heat != _heat_look(pulse):
		_heat.queue_redraw()


func _pulse() -> float:
	var progress := phase_progress(_elapsed_ms)
	return 0.5 + 0.5 * sin(_time * (14.0 if _phase == "erupting" else 8.0 + progress * 12.0))


## A number for how the heat layer looks: the warning's spark step, or whether the eruption flashes.
func _heat_look(pulse: float) -> int:
	if _phase == "warning":
		return roundi(fmod(_time * 8.0, 4.0))
	if _phase == "erupting":
		return 10 + int(pulse > 0.5)
	return -1


## Works out which vents are still there, and redraws every layer if that changed.
func _update_open_cells() -> void:
	var open: Array[Vector2i] = []
	for cell in cells:
		if not is_open.is_valid() or is_open.call(cell):
			open.append(cell)
	if open == _open_cells and _open_origins.size() == open.size():
		return
	_open_cells = open
	_open_origins.clear()
	if cell_origin.is_valid():
		for cell in open:
			_open_origins.append(cell_origin.call(cell))
	queue_redraw()
	_show_phase()


## The craters. They change only when a vent collapses.
func _draw() -> void:
	var pixel := cell_size / float(ArtStyle.TILE_SIZE)
	for origin in _open_origins:
		_draw_vent_base(origin, pixel)


## The warning border, opaque: WarningBorder's self_modulate makes it glow. Its rects never overlap, so this looks
## the same as drawing each one with the glow's alpha.
func _draw_border() -> void:
	var pulse := _pulse()
	_drawn_border_gold = int(pulse > 0.65)
	var pixel := cell_size / float(ArtStyle.TILE_SIZE)
	for origin in _open_origins:
		_draw_warning_border(origin, pixel, WARNING_GOLD if _drawn_border_gold == 1 else WARNING_ORANGE)


func _draw_heat() -> void:
	var pulse := _pulse()
	_drawn_heat = _heat_look(pulse)
	var pixel := cell_size / float(ArtStyle.TILE_SIZE)
	for origin in _open_origins:
		if _phase == "warning":
			_draw_warning(origin, pixel)
		elif _phase == "erupting":
			_draw_eruption(origin, pixel, pulse)


func _draw_vent_base(origin: Vector2, pixel: Vector2) -> void:
	# Compact volcanic crater rim in the middle of the tile.
	draw_rect(Rect2(origin + Vector2(3, 5) * pixel, Vector2(10, 7) * pixel), ArtStyle.MARKER_OUTLINE_COLOR)
	draw_rect(Rect2(origin + Vector2(4, 6) * pixel, Vector2(8, 5) * pixel), ROCK_DARK)
	draw_rect(Rect2(origin + Vector2(5, 6) * pixel, Vector2(6, 2) * pixel), ROCK_MID)
	draw_rect(Rect2(origin + Vector2(5, 7) * pixel, Vector2(6, 3) * pixel), FISSURE_CALM)
	draw_rect(Rect2(origin + Vector2(7, 8) * pixel, Vector2(2, 1) * pixel), EMBER_DIM)


## Warning border around the tile perimeter so danger is readable at a glance.
func _draw_warning_border(origin: Vector2, pixel: Vector2, color: Color) -> void:
	_border.draw_rect(Rect2(origin + Vector2(1, 1) * pixel, Vector2(14, 1) * pixel), color)
	_border.draw_rect(Rect2(origin + Vector2(1, 14) * pixel, Vector2(14, 1) * pixel), color)
	_border.draw_rect(Rect2(origin + Vector2(1, 2) * pixel, Vector2(1, 12) * pixel), color)
	_border.draw_rect(Rect2(origin + Vector2(14, 2) * pixel, Vector2(1, 12) * pixel), color)


## Glowing magma inside the crater and rising spark pixels.
func _draw_warning(origin: Vector2, pixel: Vector2) -> void:
	_heat.draw_rect(Rect2(origin + Vector2(5, 7) * pixel, Vector2(6, 3) * pixel), WARNING_ORANGE)
	_heat.draw_rect(Rect2(origin + Vector2(6, 8) * pixel, Vector2(4, 1) * pixel), WARNING_GOLD)
	var rise := _drawn_heat
	_heat.draw_rect(Rect2(origin + Vector2(6, 5 - rise) * pixel, pixel), WARNING_GOLD)
	_heat.draw_rect(Rect2(origin + Vector2(10, 6 - (rise + 2) % 4) * pixel, pixel), WARNING_ORANGE)


func _draw_eruption(origin: Vector2, pixel: Vector2, pulse: float) -> void:
	var flash := ERUPT_HOT if pulse > 0.5 else ERUPT_CORE
	# Fiery tile fill + bright lava plume.
	var glow := ERUPT_OUTER
	glow.a = 0.55
	_heat.draw_rect(Rect2(origin + Vector2(1, 1) * pixel, Vector2(14, 14) * pixel), glow)
	_heat.draw_rect(Rect2(origin + Vector2(2, 2) * pixel, Vector2(12, 12) * pixel), ERUPT_OUTER)
	_heat.draw_rect(Rect2(origin + Vector2(3, 3) * pixel, Vector2(10, 10) * pixel), ERUPT_MID)
	_heat.draw_rect(Rect2(origin + Vector2(5, 4) * pixel, Vector2(6, 8) * pixel), ERUPT_CORE)
	_heat.draw_rect(Rect2(origin + Vector2(6, 5) * pixel, Vector2(4, 5) * pixel), flash)
	var jitter := 1 if pulse > 0.5 else 0
	_heat.draw_rect(Rect2(origin + Vector2(4 + jitter, 2) * pixel, pixel), ERUPT_HOT)
	_heat.draw_rect(Rect2(origin + Vector2(11 - jitter, 3) * pixel, pixel), ERUPT_CORE)
