@tool
extends Theme
## The theme of every menu screen (ui_theme.tres): fonts, text colours, and the PixelBox styles of the
## buttons, cards and fields, as types such as PrimaryButton, MenuItem or NameCard that a node picks with
## Theme Type Variation.
##
## Its colours come from the palette (ui_palette.tres). Each PixelBox names its colours, and `colors` names
## the palette colour of each text colour, such as "Label/font_color": "text", or "yellow 0.35" for one
## that is partly see-through. So change colours in the palette, not in the theme: a text colour listed in
## `colors` goes back to its palette colour whenever the palette changes.

const PALETTE := preload("res://screens/ui/ui_palette.tres")

## "Type/colour item" to "palette colour", or to "palette colour" and an alpha after a space.
@export var colors: Dictionary[String, String] = {}:
	set(value):
		colors = value
		_recolor()


func _init() -> void:
	PALETTE.changed.connect(_recolor)


func _recolor() -> void:
	set_block_signals(true)
	for key in colors:
		var item := key.split("/")
		var value := colors[key].split(" ")
		var alpha := float(value[1]) if value.size() > 1 else 1.0
		set_color(item[1], item[0], PALETTE.pick(value[0], alpha))
	set_block_signals(false)
	emit_changed()
