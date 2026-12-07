extends Button
## A raised pixel-art button (see StartArt.style_button) that can show a pixel icon in place of text.

const StartArt = preload("res://screens/start/start_art.gd")
const PixelBox = preload("res://screens/start/pixel_box.gd")

var icon_name := ""
var icon_pixel := 5.0


static func make(title: String, kind: String, font_size: int, padding := Vector2(28, 14), depth := 8) -> Button:
	var button: Button = load("res://screens/start/action_button.gd").new()
	button.text = title
	StartArt.style_button(button, kind, font_size, padding, depth)
	return button


## A square button with only an icon on it.
static func make_icon(icon: String, tooltip: String, side := 64.0, pixel := 5.0) -> Button:
	var button: Button = make("", "secondary", 20, Vector2.ZERO, 6)
	button.icon_name = icon
	button.icon_pixel = pixel
	button.tooltip_text = tooltip
	button.custom_minimum_size = Vector2(side, side + 6.0)
	return button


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
	if icon_name.is_empty():
		return
	var face := Rect2(Vector2(0, _sunk()), Vector2(size.x, size.y - _depth()))
	var icon_size := StartArt.icon_size(icon_name, icon_pixel)
	var tint := StartArt.DISABLED_TEXT if disabled else Color(0, 0, 0, 0)
	StartArt.draw_icon(self, icon_name, (face.get_center() - icon_size / 2.0).round(), icon_pixel, tint)
