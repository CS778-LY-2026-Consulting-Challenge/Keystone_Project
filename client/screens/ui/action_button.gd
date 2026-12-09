@tool
extends Button
## A raised pixel-art button that can show a pixel icon in place of text. Its look comes from a theme
## type in ui_theme.tres: PrimaryButton, SecondaryButton, TabButton, SmallButton, IconButton or
## CharacterCell.
## Keyboard focus shows the hover face, or the hover-pressed face on a pressed toggle such as the chosen
## Settings tab, so the mouse and the keys pick buttons the same way.

const UiArt = preload("res://screens/ui/ui_art.gd")
const PixelBox = preload("res://screens/ui/pixel_box.gd")

const STATES: Array[String] = ["normal", "hover", "pressed", "hover_pressed", "disabled"]

## One of UiArt.ICONS, drawn in the middle of the face. Empty for a button with text.
@export var icon_name := "":
	set(value):
		icon_name = value
		queue_redraw()
## Screen pixels per pixel of the icon.
@export var icon_pixel := 5.0:
	set(value):
		icon_pixel = value
		queue_redraw()
## A yellow outline, as on the character you have picked.
var marked := false:
	set(value):
		marked = value
		_restyle()


func _ready() -> void:
	UiArt.follow_palette(self)
	if Engine.is_editor_hint():
		return
	focus_entered.connect(_restyle)
	focus_exited.connect(_restyle)


## Uses the theme's faces, with the hover faces while it has the focus and a yellow outline if marked.
func _restyle() -> void:
	for state in STATES:
		remove_theme_stylebox_override(state)
	if not marked and not has_focus():
		return
	for state in STATES:
		var source := state
		if has_focus() and state == "normal":
			source = "hover"
		elif has_focus() and state == "pressed":
			source = "hover_pressed"
		var style := get_theme_stylebox(source)
		if marked and style is PixelBox:
			style = style.duplicate()
			(style as PixelBox).outline = "yellow"
		add_theme_stylebox_override(state, style)


func _sunk() -> float:
	var mode := get_draw_mode()
	if mode == DRAW_PRESSED or mode == DRAW_HOVER_PRESSED:
		var style := get_theme_stylebox("pressed")
		if style is PixelBox:
			return (style as PixelBox).sunk
	return 0.0


func _depth() -> float:
	var style := get_theme_stylebox("normal")
	return float((style as PixelBox).depth) if style is PixelBox else 0.0


func _draw() -> void:
	if icon_name.is_empty() or not UiArt.ICONS.has(icon_name):
		return
	var face := Rect2(Vector2(0, _sunk()), Vector2(size.x, size.y - _depth()))
	var icon_size := UiArt.icon_size(icon_name, icon_pixel)
	var tint := UiArt.palette.faded if disabled else Color(0, 0, 0, 0)
	UiArt.draw_icon(self, icon_name, (face.get_center() - icon_size / 2.0).round(), icon_pixel, tint)
