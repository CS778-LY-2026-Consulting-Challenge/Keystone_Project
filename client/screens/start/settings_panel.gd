extends "res://screens/start/modal_window.gd"
## The settings window over the start screen. It has one tab so far, Controls, which is a placeholder
## until key bindings can be changed. Its tabs and pages are laid out in settings_panel.tscn.

@onready var close_button: Button = %Close


func _ready() -> void:
	super()
	close_button.pressed.connect(close)


func open() -> void:
	_pop_in()
	close_button.grab_focus()
