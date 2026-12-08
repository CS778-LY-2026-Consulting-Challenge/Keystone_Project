@tool
extends HSlider
## A slider in the menu style, as the volume slider. Its look comes from a theme type in ui_theme.tres,
## VolumeSlider: `slider` is the track, `grabber_area` the filled part, and `knob` and `knob_highlight` the
## raised knob this script draws. Godot's own grabber is a clear picture there, which only sets the knob's
## size. The knob lights up under the mouse and with the keyboard focus.
## A and D move it the way the left and right arrow keys do, as W A S D move between buttons on the menu screens.

const UiArt = preload("res://screens/ui/ui_art.gd")

var _hovered := false


func _ready() -> void:
	UiArt.follow_palette(self)
	if Engine.is_editor_hint():
		return
	mouse_entered.connect(_set_hovered.bind(true))
	mouse_exited.connect(_set_hovered.bind(false))
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)


func _gui_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return
	var direction := 0
	if key.is_action("move_left"):
		direction = -1
	elif key.is_action("move_right"):
		direction = 1
	if direction != 0 and editable:
		value += direction * step
		accept_event()


func _set_hovered(hovered: bool) -> void:
	_hovered = hovered
	queue_redraw()


func _draw() -> void:
	var knob_size := get_theme_icon("grabber").get_size()
	var lit := editable and (_hovered or has_focus())
	var knob := get_theme_stylebox("knob_highlight" if lit else "knob")
	# Where Godot puts its grabber, as Slider draws it.
	var x := get_as_ratio() * (size.x - knob_size.x)
	knob.draw(get_canvas_item(), Rect2(Vector2(x, (size.y - knob_size.y) / 2.0).round(), knob_size))
