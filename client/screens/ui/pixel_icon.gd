@tool
extends Control
## One of UiArt.ICONS on its own, as big as it draws.

const UiArt = preload("res://screens/ui/ui_art.gd")

@export var icon_name := "":
	set(value):
		icon_name = value
		_resize()
## Screen pixels per pixel of the icon.
@export var pixel := 4.0:
	set(value):
		pixel = value
		_resize()
## The palette colour that replaces the icon's white. Empty keeps the white.
@export var tint := "":
	set(value):
		tint = value
		queue_redraw()


func _ready() -> void:
	UiArt.follow_palette(self)


func _validate_property(property: Dictionary) -> void:
	if property.name == "tint":
		property.hint = PROPERTY_HINT_ENUM_SUGGESTION
		property.hint_string = ",".join(UiArt.palette.names())


func _resize() -> void:
	if UiArt.ICONS.has(icon_name):
		custom_minimum_size = UiArt.icon_size(icon_name, pixel)
	queue_redraw()


func _draw() -> void:
	if UiArt.ICONS.has(icon_name):
		UiArt.draw_icon(self, icon_name, Vector2.ZERO, pixel, UiArt.palette.pick(tint) if not tint.is_empty() else Color(0, 0, 0, 0))
