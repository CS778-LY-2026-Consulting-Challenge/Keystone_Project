@tool
extends Control
## Your hearts in the HUD (#106). They are pixel art drawn in code, so they need no image file.

const ArtStyle = preload("res://match/art_style.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")

## One heart in art pixels: X fill, h highlight, s shade. A 1 px outline is added around it.
const HEART_ROWS: Array[String] = [
	".XXX.XXX.",
	"XhhXXXXXX",
	"XhXXXXXXX",
	"XXXXXXXXX",
	".XXXXXXs.",
	"..XXXXs..",
	"...XXs...",
	"....s....",
]
## Screen pixels per art pixel: the map's zoom, so a heart pixel is the same size as a tile pixel (#117).
const PIXEL_SIZE := ArtStyle.CAMERA_ZOOM
## Art pixels between two hearts.
const HEART_GAP := 2

const FULL_COLOR := Color("e43b44")
const HIGHLIGHT_COLOR := Color("ff9aa2")
const SHADE_COLOR := Color("a22633")
const EMPTY_COLOR := Color("3b3450")
const FLASH_COLOR := Color("fff6f0")
## A heart you lose flashes between FLASH_COLOR and empty, one step every LOSS_FLASH_STEP seconds,
## for LOSS_FLASH_TIME seconds. A heart you get back from a healing tile (#144) flashes between FLASH_COLOR and full.
const LOSS_FLASH_TIME := 0.6
const LOSS_FLASH_STEP := 0.1

const _ORTHOGONAL: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]

## Hearts left, from 0 to ProtocolV0.MAX_HEARTS.
@export_range(0, ProtocolV0.MAX_HEARTS) var hearts := ProtocolV0.MAX_HEARTS:
	set = set_hearts

## Hearts lost or gained most recently, from index _flash_from up to _flash_to (not included), flash until _flash_left is 0.
var _flash_from := 0
var _flash_to := 0
var _flash_left := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(_heart_size().x * ProtocolV0.MAX_HEARTS + HEART_GAP * (ProtocolV0.MAX_HEARTS - 1),
		_heart_size().y) * PIXEL_SIZE
	size = custom_minimum_size
	set_process(false)


func set_hearts(value: int) -> void:
	value = clampi(value, 0, ProtocolV0.MAX_HEARTS)
	if value != hearts and not Engine.is_editor_hint():
		_flash_from = mini(value, hearts)
		_flash_to = maxi(value, hearts)
		_flash_left = LOSS_FLASH_TIME
		set_process(true)
	hearts = value
	queue_redraw()


## Full hearts for a new match, with nothing flashing.
func reset() -> void:
	hearts = ProtocolV0.MAX_HEARTS  # Goes through set_hearts(), so stop the flash after it.
	_flash_left = 0.0
	set_process(false)


func _process(delta: float) -> void:
	_flash_left -= delta
	if _flash_left <= 0.0:
		_flash_left = 0.0
		set_process(false)
	queue_redraw()


func _draw() -> void:
	var step := (_heart_size().x + HEART_GAP) * PIXEL_SIZE
	for index in range(ProtocolV0.MAX_HEARTS):
		var origin := Vector2(index * step, 0.0)
		if _is_flash_on(index):
			_draw_heart(origin, FLASH_COLOR, FLASH_COLOR, FLASH_COLOR)
		elif index < hearts:
			_draw_heart(origin, FULL_COLOR, HIGHLIGHT_COLOR, SHADE_COLOR)
		else:
			_draw_heart(origin, EMPTY_COLOR, EMPTY_COLOR, EMPTY_COLOR)


func _is_flash_on(index: int) -> bool:
	if _flash_left <= 0.0 or index < _flash_from or index >= _flash_to:
		return false
	var steps_done := int((LOSS_FLASH_TIME - _flash_left) / LOSS_FLASH_STEP)
	return steps_done % 2 == 0


## Draws the outline first, one art pixel out from every filled pixel on each side, then the fill over it.
func _draw_heart(origin: Vector2, fill: Color, highlight: Color, shade: Color) -> void:
	var pixel := Vector2.ONE * PIXEL_SIZE
	for y in range(HEART_ROWS.size()):
		for x in range(HEART_ROWS[y].length()):
			if HEART_ROWS[y][x] == ".":
				continue
			for offset: Vector2i in _ORTHOGONAL:
				var cell := Vector2(x + 1 + offset.x, y + 1 + offset.y)
				draw_rect(Rect2(origin + cell * PIXEL_SIZE, pixel), ArtStyle.MARKER_OUTLINE_COLOR)
	for y in range(HEART_ROWS.size()):
		for x in range(HEART_ROWS[y].length()):
			var color: Color
			match HEART_ROWS[y][x]:
				"X":
					color = fill
				"h":
					color = highlight
				"s":
					color = shade
				_:
					continue
			draw_rect(Rect2(origin + Vector2(x + 1, y + 1) * PIXEL_SIZE, pixel), color)


## Size of one heart with its outline, in art pixels.
func _heart_size() -> Vector2i:
	return Vector2i(HEART_ROWS[0].length() + 2, HEART_ROWS.size() + 2)
