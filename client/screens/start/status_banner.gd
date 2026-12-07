extends PanelContainer
## A strip that says what is going on: "Connecting…" with a spinner and a Cancel button, or why the
## last try did not work.

signal cancel_pressed

const StartArt = preload("res://screens/start/start_art.gd")
const ActionButton = preload("res://screens/start/action_button.gd")

var label: Label
var cancel_button: Button

var _icon: Control
var _busy := false
var _time := 0.0


func _init() -> void:
	add_theme_stylebox_override("panel", StartArt.panel_box(16))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	add_child(row)
	_icon = Control.new()
	_icon.custom_minimum_size = Vector2(40, 40)
	_icon.size_flags_vertical = SIZE_SHRINK_CENTER
	_icon.draw.connect(_draw_icon)
	row.add_child(_icon)
	label = Label.new()
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 24)
	row.add_child(label)
	cancel_button = ActionButton.make("Cancel", "secondary", 22, Vector2(18, 8), 6)
	cancel_button.name = "Cancel"
	cancel_button.size_flags_vertical = SIZE_SHRINK_CENTER
	row.add_child(cancel_button)


func _ready() -> void:
	hide()
	cancel_button.pressed.connect(cancel_pressed.emit)


func show_busy(message: String) -> void:
	_busy = true
	label.text = message
	label.add_theme_color_override("font_color", StartArt.TEXT)
	cancel_button.show()
	_appear()


func show_error(message: String) -> void:
	_busy = false
	label.text = message
	label.add_theme_color_override("font_color", Color("ffb3c4"))
	cancel_button.hide()
	_appear()


func clear() -> void:
	_busy = false
	hide()


func _appear() -> void:
	var was_hidden := not visible
	show()
	_icon.queue_redraw()
	if was_hidden:
		modulate.a = 0.0
		create_tween().tween_property(self, "modulate:a", 1.0, 0.2)


func _process(delta: float) -> void:
	_time += delta
	if _busy and visible:
		_icon.queue_redraw()


func _draw_icon() -> void:
	if not _busy:
		StartArt.draw_icon(_icon, "alert", Vector2(8, 4), 4.0)
		return
	# Eight blocks around a ring; the lit one goes round.
	var lit := int(_time * 10.0) % 8
	for i in 8:
		var at := Vector2(20, 20) + Vector2.from_angle(i * TAU / 8.0 - PI / 2.0) * 14.0
		var age := posmod(lit - i, 8)
		var color := StartArt.YELLOW if age == 0 else Color(StartArt.YELLOW, 0.75 - age * 0.09)
		_icon.draw_rect(Rect2((at - Vector2(4, 4)).round(), Vector2(8, 8)), color)
