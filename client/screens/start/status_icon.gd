@tool
extends Control
## The status strip's icon: eight blocks going round while connecting, or a "!" after a try that did
## not work. The editor shows the blocks standing still.

const UiArt = preload("res://screens/ui/ui_art.gd")

@export var busy := true:
	set(value):
		busy = value
		queue_redraw()

var _time := 0.0


func _ready() -> void:
	UiArt.follow_palette(self)
	set_process(not Engine.is_editor_hint())


func _process(delta: float) -> void:
	_time += delta
	if busy and is_visible_in_tree():
		queue_redraw()


func _draw() -> void:
	if not busy:
		UiArt.draw_icon(self, "alert", Vector2(8, 4), 4.0)
		return
	# Eight blocks around a ring; the lit one goes round.
	var lit := int(_time * 10.0) % 8
	for i in 8:
		var at := Vector2(20, 20) + Vector2.from_angle(i * TAU / 8.0 - PI / 2.0) * 14.0
		var age := posmod(lit - i, 8)
		var color := UiArt.palette.yellow if age == 0 else Color(UiArt.palette.yellow, 0.75 - age * 0.09)
		draw_rect(Rect2((at - Vector2(4, 4)).round(), Vector2(8, 8)), color)
