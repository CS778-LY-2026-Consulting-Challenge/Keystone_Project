extends "res://screens/start/modal_window.gd"
## The settings window over the start screen. It has one tab so far, Controls, which is a placeholder
## until key bindings can be changed. More tabs go in TABS.

const ActionButton = preload("res://screens/start/action_button.gd")

const TABS: Array[String] = ["Controls"]
const CARD_SIZE := Vector2(1040, 620)

var close_button: Button


func _init() -> void:
	super(36.0, 0.92)
	card.custom_minimum_size = CARD_SIZE

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 24)
	card.add_child(column)
	var header := HBoxContainer.new()
	column.add_child(header)
	var title := Label.new()
	title.text = "Settings"
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	title.add_theme_font_override("font", StartArt.font(1.0, 2))
	title.add_theme_font_size_override("font_size", 52)
	header.add_child(title)
	close_button = ActionButton.make_icon("close", "Close (Esc)", 56.0, 4.0)
	close_button.name = "Close"
	header.add_child(close_button)

	var body := HBoxContainer.new()
	body.size_flags_vertical = SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 28)
	column.add_child(body)
	var tabs := VBoxContainer.new()
	tabs.custom_minimum_size = Vector2(240, 0)
	tabs.add_theme_constant_override("separation", 10)
	body.add_child(tabs)
	for tab in TABS:
		var button := ActionButton.make(tab, "primary" if tab == TABS[0] else "secondary", 26, Vector2(22, 10), 6)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.focus_mode = FOCUS_NONE
		tabs.add_child(button)
	body.add_child(_controls_page())


func _ready() -> void:
	super()
	close_button.pressed.connect(close)


## Key bindings will go here. For now it says so.
func _controls_page() -> Control:
	var page := PanelContainer.new()
	page.size_flags_horizontal = SIZE_EXPAND_FILL
	var inset := StartArt.box(Color("1d1930"), Color("1d1930"), 0, 3, 6)
	inset.outline = StartArt.PANEL_EDGE
	page.add_theme_stylebox_override("panel", inset)
	var middle := CenterContainer.new()
	page.add_child(middle)
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", 14)
	middle.add_child(column)
	var keyboard := Control.new()
	keyboard.custom_minimum_size = StartArt.icon_size("keyboard", 10.0)
	keyboard.size_flags_horizontal = SIZE_SHRINK_CENTER
	keyboard.modulate = Color(1, 1, 1, 0.55)
	keyboard.draw.connect(func() -> void: StartArt.draw_icon(keyboard, "keyboard", Vector2.ZERO, 10.0, StartArt.MUTED))
	column.add_child(keyboard)
	var heading := Label.new()
	heading.text = "Key bindings"
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.add_theme_font_override("font", StartArt.font(0.9, 1))
	heading.add_theme_font_size_override("font_size", 34)
	column.add_child(heading)
	var note := Label.new()
	note.text = "Coming soon. You will be able to change your keys here."
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	note.add_theme_color_override("font_color", StartArt.MUTED)
	note.add_theme_font_size_override("font_size", 22)
	column.add_child(note)
	return page


func open() -> void:
	_pop_in()
	close_button.grab_focus()
