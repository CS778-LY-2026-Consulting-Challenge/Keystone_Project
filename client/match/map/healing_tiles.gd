extends Node2D
## Healing tiles (#144): the "h" tiles of match_start.map.terrain. Stepping onto a ready one gives back a heart,
## then it rests for match_start.healCooldownMs. Each one is a little spring in a ring of stones with a heart in
## the water. A ready spring is full, its heart is red and bobs, and the water glints. After it heals someone the
## water is drained and the heart turns grey; the water rises back until it is ready again.
## Drawn in code in colours of the Ninja Adventure palette, so it needs no image file.
## Map adds this node over its tiles, so map.tscn stays as it is.
##
## Each look a spring can have (water level, ready or resting, where the heart bobs and the glints drift) is painted
## once into a 16 by 16 texture, so a spring draws as one textured rect rather than about 180 rects. The node redraws
## only when a spring's look changes, a few times a second, not every frame (#429).

const ArtStyle = preload("res://match/art_style.gd")

const STONE_LIGHT := Color("b3957f")
const STONE_DARK := Color("8e7c73")
const STONE_SPECK := Color("695953")
const WATER_LIGHT := Color("79b8ce")
const WATER_DEEP := Color("548789")
const DRAINED := Color("4e484a")
const GLINT := Color("b8dce5")
const GLINT_BRIGHT := Color("8feff1")
const HEART := Color("e0394c")
const HEART_SHINE := Color("ffffff")
const HEART_RESTING := Color("695953")
const HEART_RESTING_SHINE := Color("8e7c73")
## The heart in art pixels: H shine, h heart. Drawn with a 1 px outline.
const HEART_ROWS: Array[String] = [
	".hh.hh.",
	"hHHhhhh",
	"hHhhhhh",
	".hhhhh.",
	"..hhh..",
	"...h...",
]
const HEART_AT := Vector2i(4, 5)
## Water rows: the surface is at WATER_BOTTOM when the spring has just healed and WATER_TOP when it is ready.
const WATER_TOP := 4
const WATER_BOTTOM := 13
## How fast a ready heart bobs and the water glints, in cycles per second.
const BOB_HZ := 1.0
const GLINT_HZ := 0.7
const DEFAULT_COOLDOWN_MS := 20000

enum Part { NONE, OUTLINE, STONE, WATER }

## Set by Map: the tile cells and how to place them.
var cells: Array[Vector2i] = []
var cell_origin := Callable()  # func(cell: Vector2i) -> Vector2, top-left corner of the cell
var cell_size := Vector2.ONE * ArtStyle.TILE_SIZE
var is_open := Callable()  # func(cell: Vector2i) -> bool, false once the tile has collapsed
var cooldown_ms := DEFAULT_COOLDOWN_MS

## Cell -> Time.get_ticks_msec() when it is ready again.
var _ready_at: Dictionary[Vector2i, int] = {}
var _time := 0.0
## The spring's shape, worked out once: a Part for each of the 16 by 16 art pixels, and the stone colours.
var _parts: Array[int] = []
var _stone: Array[Color] = []
var _heart_outline: Array[Vector2i] = []
## A texture for each look, from _look(), painted the first time a spring needs it.
var _looks: Dictionary[int, ImageTexture] = {}
## Where each open spring draws, and the look it drew with. Collapsed springs are left out.
var _open_cells: Array[Vector2i] = []
var _open_origins := PackedVector2Array()
var _drawn_looks := PackedInt32Array()


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_build_shape()
	set_process(false)


## Takes match_start.healCooldownMs, or the server's default when it sends none.
func set_cooldown_ms(value: int) -> void:
	cooldown_ms = value if value > 0 else DEFAULT_COOLDOWN_MS


func set_cells(value: Array[Vector2i]) -> void:
	cells = value
	_ready_at.clear()
	_open_cells.clear()
	_update_open_cells()
	set_process(not cells.is_empty())
	queue_redraw()


## The snapshot's healCooldowns: [{x, y, remainingMs}] for each resting tile. The others are ready.
func show_cooldowns(cooldowns: Variant) -> void:
	_ready_at.clear()
	if not cooldowns is Array:
		return
	var now := Time.get_ticks_msec()
	for entry: Variant in cooldowns:
		if entry is Dictionary:
			_ready_at[Vector2i(int(entry.x), int(entry.y))] = now + int(entry.remainingMs)
	# Map applies the snapshot's tile changes before this, so this is when a spring can have collapsed.
	_update_open_cells()
	_refresh()


## 0 when the tile just healed someone, 1 when it is ready.
func charge(cell: Vector2i) -> float:
	var ready_at: int = _ready_at.get(cell, 0)
	var left := ready_at - Time.get_ticks_msec()
	return 1.0 if left <= 0 else clampf(1.0 - float(left) / cooldown_ms, 0.0, 1.0)


func _process(delta: float) -> void:
	_time += delta
	_refresh()


## Redraws only when a spring would look different from how it was last drawn.
func _refresh() -> void:
	if _drawn_looks.size() != _open_cells.size():
		queue_redraw()
		return
	var bob := _bob()
	var drift := _drift()
	for i in _open_cells.size():
		if _look(_open_cells[i], bob, drift) != _drawn_looks[i]:
			queue_redraw()
			return


## Works out which springs are still there, and redraws if that changed.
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
	_drawn_looks.clear()
	queue_redraw()


## 1 while a ready heart is up, 0 while it is down.
func _bob() -> int:
	return 1 if fmod(_time * BOB_HZ, 1.0) < 0.5 else 0


## How far the glints have drifted left and right.
func _drift() -> int:
	return roundi(sin(fmod(_time * GLINT_HZ, 1.0) * TAU) * 1.5)


## A number for everything that changes how a spring looks: the water level, ready or not, and, only where they
## show, the bob and the glints.
func _look(cell: Vector2i, bob: int, drift: int) -> int:
	var level := charge(cell)
	var ready := level >= 1.0
	var surface := roundi(lerpf(WATER_BOTTOM, WATER_TOP, level))
	if not ready:
		bob = 0
	if surface >= WATER_BOTTOM:
		drift = 0
	return surface | ((drift + 4) << 5) | (int(ready) << 9) | (bob << 10)


## An ellipse a little wider than tall: outline, then a ring of stones, then water.
func _build_shape() -> void:
	var size := ArtStyle.TILE_SIZE
	_parts.resize(size * size)
	_stone.resize(size * size)
	var centre := Vector2(7.5, 8.0)
	for y in size:
		for x in size:
			var d := Vector2((x - centre.x) / 7.2, (y - centre.y) / 6.0).length()
			var i := y * size + x
			_parts[i] = Part.NONE if d > 1.0 else Part.OUTLINE if d > 0.86 else Part.STONE if d > 0.66 else Part.WATER
			_stone[i] = STONE_SPECK if (x * 7 + y * 3) % 5 == 0 else STONE_LIGHT if y < 8 else STONE_DARK
	_heart_outline.clear()
	for y in HEART_ROWS.size():
		for x in HEART_ROWS[y].length():
			if HEART_ROWS[y][x] == ".":
				continue
			for step: Vector2i in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN, Vector2i.UP]:
				var near := Vector2i(x, y) + step
				if not _in_heart(near) and not _heart_outline.has(near):
					_heart_outline.append(near)


func _in_heart(at: Vector2i) -> bool:
	return at.y >= 0 and at.y < HEART_ROWS.size() and at.x >= 0 and at.x < HEART_ROWS[at.y].length() \
		and HEART_ROWS[at.y][at.x] != "."


func _draw() -> void:
	_drawn_looks.clear()
	if _parts.is_empty() or _open_origins.size() != _open_cells.size():
		return
	var bob := _bob()
	var drift := _drift()
	for i in _open_cells.size():
		var look := _look(_open_cells[i], bob, drift)
		_drawn_looks.append(look)
		draw_texture_rect(_texture_for(look), Rect2(_open_origins[i], cell_size), false)


func _texture_for(look: int) -> ImageTexture:
	var texture: ImageTexture = _looks.get(look)
	if texture == null:
		texture = ImageTexture.create_from_image(_paint(look))
		_looks[look] = texture
	return texture


## Paints one look of the spring, pixel by pixel, in the order the springs were once drawn rect by rect.
func _paint(look: int) -> Image:
	var surface := look & 31
	var drift := ((look >> 5) & 15) - 4
	var ready := ((look >> 9) & 1) == 1
	var bob := (look >> 10) & 1
	var size := ArtStyle.TILE_SIZE
	var image := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var i := y * size + x
			match _parts[i]:
				Part.OUTLINE:
					_dot(image, Vector2i(x, y), ArtStyle.MARKER_OUTLINE_COLOR)
				Part.STONE:
					_dot(image, Vector2i(x, y), _stone[i])
				Part.WATER:
					_dot(image, Vector2i(x, y), DRAINED if y < surface else WATER_LIGHT if y <= 10 else WATER_DEEP)
	# Glints on the surface, drifting left and right; brighter when the spring is ready.
	if surface < WATER_BOTTOM:
		_dot(image, Vector2i(5 + drift, surface + 1), GLINT_BRIGHT if ready else GLINT)
		_dot(image, Vector2i(10 - drift, surface + 2), GLINT)
	var heart_at := HEART_AT + Vector2i(0, -bob)
	for at in _heart_outline:
		_dot(image, heart_at + at, ArtStyle.MARKER_OUTLINE_COLOR)
	for y in HEART_ROWS.size():
		for x in HEART_ROWS[y].length():
			match HEART_ROWS[y][x]:
				"H":
					_dot(image, heart_at + Vector2i(x, y), HEART_SHINE if ready else HEART_RESTING_SHINE)
				"h":
					_dot(image, heart_at + Vector2i(x, y), HEART if ready else HEART_RESTING)
	return image


## Lays color over one art pixel, as draw_rect() would.
func _dot(image: Image, at: Vector2i, color: Color) -> void:
	if at.x >= 0 and at.y >= 0 and at.x < image.get_width() and at.y < image.get_height():
		image.set_pixelv(at, image.get_pixelv(at).blend(color))
