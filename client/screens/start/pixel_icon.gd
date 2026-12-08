@tool
extends Control
## One of StartArt.ICONS on its own, as big as it draws.

const StartArt = preload("res://screens/start/start_art.gd")

@export var icon_name := "":
	set(value):
		icon_name = value
		_resize()
## Screen pixels per pixel of the icon.
@export var pixel := 4.0:
	set(value):
		pixel = value
		_resize()
## Replaces the icon's white. Leave it see-through to keep the white.
@export var tint := Color(0, 0, 0, 0):
	set(value):
		tint = value
		queue_redraw()


func _resize() -> void:
	if StartArt.ICONS.has(icon_name):
		custom_minimum_size = StartArt.icon_size(icon_name, pixel)
	queue_redraw()


func _draw() -> void:
	if StartArt.ICONS.has(icon_name):
		StartArt.draw_icon(self, icon_name, Vector2.ZERO, pixel, tint)
