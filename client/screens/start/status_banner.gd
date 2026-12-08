extends PanelContainer
## A strip that says what is going on: "Connecting…" with a spinner and a Cancel button, or why the
## last try did not work. start.tscn keeps it hidden until there is something to say.

signal cancel_pressed

const StartArt = preload("res://screens/start/start_art.gd")
const StatusIcon = preload("res://screens/start/status_icon.gd")

@onready var label: Label = %Message
@onready var cancel_button: Button = %Cancel
@onready var _icon: StatusIcon = %Icon


func _ready() -> void:
	cancel_button.pressed.connect(cancel_pressed.emit)


func show_busy(message: String) -> void:
	_icon.busy = true
	label.text = message
	label.add_theme_color_override("font_color", StartArt.TEXT)
	cancel_button.show()
	_appear()


func show_error(message: String) -> void:
	_icon.busy = false
	label.text = message
	label.add_theme_color_override("font_color", Color("ffb3c4"))
	cancel_button.hide()
	_appear()


func clear() -> void:
	_icon.busy = false
	hide()


func _appear() -> void:
	var was_hidden := not visible
	show()
	if was_hidden:
		modulate.a = 0.0
		create_tween().tween_property(self, "modulate:a", 1.0, 0.2)
