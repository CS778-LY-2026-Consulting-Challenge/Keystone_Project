@tool
extends Control
## An invite code in chunky boxes, one character in each, in the same boxes the Join Room card shows a code
## being typed in. Empty boxes stand for characters still to come.

const UiArt = preload("res://screens/ui/ui_art.gd")

const DEPTH := 4

@export var code := "":
	set(value):
		code = value
		queue_redraw()
@export var length := 6:
	set(value):
		length = value
		_resize()
## The size of one box, its raised side included.
@export var box := Vector2(48, 58):
	set(value):
		box = value
		_resize()
@export var gap := 8.0:
	set(value):
		gap = value
		_resize()
@export var font_size := 34:
	set(value):
		font_size = value
		queue_redraw()


func _init() -> void:
	_resize()


func _ready() -> void:
	UiArt.follow_palette(self)


func _resize() -> void:
	custom_minimum_size = Vector2(box.x * length + gap * (length - 1), box.y)
	queue_redraw()


func _draw() -> void:
	var font := UiArt.font(0.9)
	var ascent := font.get_ascent(font_size)
	var descent := font.get_descent(font_size)
	for i in length:
		var rect := Rect2(Vector2(i * (box.x + gap), 0), box)
		var filled := i < code.length()
		draw_style_box(UiArt.box("panel_light" if filled else "hole", "panel_dark", DEPTH, 3, 4), rect)
		if not filled:
			continue
		var letter := code[i]
		var width := font.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var baseline := Vector2(rect.position.x + (box.x - width) / 2.0,
			roundf((box.y - DEPTH) / 2.0 + (ascent - descent) / 2.0))
		draw_string_outline(font, baseline, letter, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 6, UiArt.palette.ink)
		draw_string(font, baseline, letter, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, UiArt.palette.yellow)
