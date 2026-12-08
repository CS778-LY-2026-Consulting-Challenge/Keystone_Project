extends "res://screens/start/modal_window.gd"
## The settings window, over the start screen and the lobby. Sound holds the volume control, the same one as
## in the match menu, and Controls is a placeholder until key bindings can be changed. Its tabs and pages are
## laid out in settings_panel.tscn, and each tab shows the page beside it. It opens on Sound.

const VolumeControl = preload("res://screens/ui/volume_control.gd")

@onready var close_button: Button = %Close
@onready var sound_tab: Button = %SoundTab
@onready var controls_tab: Button = %ControlsTab
@onready var volume_control: VolumeControl = %VolumeControl
@onready var _pages: Dictionary[Button, Control] = {sound_tab: %SoundPage, controls_tab: %ControlsPage}


func _ready() -> void:
	super()
	close_button.pressed.connect(close)
	for tab: Button in _pages:
		tab.toggled.connect(func(on: bool) -> void:
			if on:
				_show_page(tab))


func open() -> void:
	sound_tab.button_pressed = true
	_pop_in()
	close_button.grab_focus()


func _show_page(tab: Button) -> void:
	for other: Button in _pages:
		_pages[other].visible = other == tab
