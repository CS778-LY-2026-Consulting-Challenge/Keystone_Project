extends CanvasLayer
## In-match menu opened with Esc during an active match.
## Lets the player resume or leave the current match after confirming they cannot rejoin.
## MatchView adds it from match.gd so match.tscn stays untouched.

signal opened
signal closed
signal leave_requested

enum Step {
	CLOSED,
	MENU,
	CONFIRM_LEAVE,
}

## Above the HUD (10), match status (11) and knockout/results layer (12); below ReconnectingNotice (20).
const LAYER := 15
const THEME := preload("res://screens/squad_theme.tres")
const BACKDROP_COLOR := Color(0.051, 0.09, 0.106, 0.65)
const CARD_WIDTH := 560.0
const DANGER_COLOR := Color("c44137")
const DANGER_HOVER_COLOR := Color("df5448")
const DANGER_TEXT_COLOR := Color(0.98, 0.96, 0.96, 1.0)
const FOCUS_BORDER_COLOR := Color(0.96, 1.0, 0.98, 1.0)

var _step := Step.CLOSED
var _menu_page: VBoxContainer
var _confirm_page: VBoxContainer
var _resume_button: Button
var _leave_button: Button
var _cancel_button: Button
var _confirm_leave_button: Button
var _confirm_body: Label


func _ready() -> void:
	name = "MatchMenu"
	layer = LAYER
	visible = false

	var overlay := Control.new()
	overlay.name = "Overlay"
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.theme = THEME
	add_child(overlay)

	var backdrop := ColorRect.new()
	backdrop.name = "Backdrop"
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	backdrop.color = BACKDROP_COLOR
	overlay.add_child(backdrop)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(center)

	var card := PanelContainer.new()
	card.name = "Card"
	card.custom_minimum_size = Vector2(CARD_WIDTH, 0.0)
	center.add_child(card)

	var pages := VBoxContainer.new()
	pages.name = "Pages"
	card.add_child(pages)

	_menu_page = VBoxContainer.new()
	_menu_page.name = "MenuPage"
	_menu_page.add_theme_constant_override("separation", 16)
	_menu_page.hide()
	pages.add_child(_menu_page)

	var menu_title := Label.new()
	menu_title.name = "MenuTitle"
	menu_title.text = "Match menu"
	menu_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	menu_title.add_theme_font_size_override("font_size", 44)
	_menu_page.add_child(menu_title)

	var menu_note := Label.new()
	menu_note.name = "MenuNote"
	menu_note.text = "The match continues while this menu is open."
	menu_note.theme_type_variation = &"Muted"
	menu_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	menu_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_menu_page.add_child(menu_note)

	_resume_button = Button.new()
	_resume_button.name = "ResumeButton"
	_resume_button.text = "Resume"
	_resume_button.theme_type_variation = &"PrimaryButton"
	_apply_focus_style(_resume_button)
	_resume_button.pressed.connect(close)
	_menu_page.add_child(_resume_button)

	_leave_button = Button.new()
	_leave_button.name = "LeaveButton"
	_leave_button.text = "Leave match"
	_apply_focus_style(_leave_button)
	_leave_button.pressed.connect(_show_confirm)
	_menu_page.add_child(_leave_button)

	_confirm_page = VBoxContainer.new()
	_confirm_page.name = "ConfirmPage"
	_confirm_page.add_theme_constant_override("separation", 16)
	_confirm_page.hide()
	pages.add_child(_confirm_page)

	var confirm_title := Label.new()
	confirm_title.name = "ConfirmTitle"
	confirm_title.text = "Leave match?"
	confirm_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	confirm_title.add_theme_font_size_override("font_size", 44)
	_confirm_page.add_child(confirm_title)

	_confirm_body = Label.new()
	_confirm_body.name = "ConfirmBody"
	_confirm_body.text = "You will not be able to rejoin this match."
	_confirm_body.theme_type_variation = &"Muted"
	_confirm_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_confirm_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirm_page.add_child(_confirm_body)

	var confirm_actions := HBoxContainer.new()
	confirm_actions.name = "ConfirmActions"
	confirm_actions.add_theme_constant_override("separation", 12)
	_confirm_page.add_child(confirm_actions)

	_cancel_button = Button.new()
	_cancel_button.name = "CancelButton"
	_cancel_button.text = "Cancel"
	_cancel_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_focus_style(_cancel_button)
	_cancel_button.pressed.connect(_show_menu)
	confirm_actions.add_child(_cancel_button)

	_confirm_leave_button = Button.new()
	_confirm_leave_button.name = "ConfirmLeaveButton"
	_confirm_leave_button.text = "Leave match"
	_confirm_leave_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_apply_danger_button_style(_confirm_leave_button)
	_apply_focus_style(_confirm_leave_button)
	_confirm_leave_button.pressed.connect(_confirm_leave)
	confirm_actions.add_child(_confirm_leave_button)


func is_open() -> bool:
	return _step != Step.CLOSED


func is_confirming_leave() -> bool:
	return _step == Step.CONFIRM_LEAVE


func open() -> void:
	if _step != Step.CLOSED:
		_show_menu()
		return
	_step = Step.MENU
	_menu_page.show()
	_confirm_page.hide()
	show()
	_focus_button(_resume_button)
	opened.emit()


func open_leave_confirmation() -> void:
	open()
	_show_confirm()


func close() -> void:
	if _step == Step.CLOSED:
		hide()
		return
	_step = Step.CLOSED
	_menu_page.hide()
	_confirm_page.hide()
	hide()
	_release_focus()
	closed.emit()


func handle_escape() -> void:
	match _step:
		Step.CLOSED:
			open()
		Step.MENU:
			close()
		Step.CONFIRM_LEAVE:
			_show_menu()


## Handles keyboard navigation while the menu is open:
## - Movement keys (W/A/S/D and arrow keys) switch between buttons on the current page.
## - Enter / Numpad Enter activates the focused button.
## - Space (place_bomb) is swallowed so an in-flight bomb press cannot trigger a button.
## Returns true when the event was handled.
func handle_key_input(key: InputEventKey) -> bool:
	if _step == Step.CLOSED:
		return false
	if key.keycode == KEY_SPACE or key.physical_keycode == KEY_SPACE:
		return true
	if key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER or key.physical_keycode == KEY_ENTER or key.physical_keycode == KEY_KP_ENTER:
		if key.pressed and not key.echo and not key.ctrl_pressed and not key.alt_pressed and not key.meta_pressed:
			_activate_focused()
		return true
	if not key.pressed or key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return false

	var move_vertical := key.is_action("move_up") or key.is_action("move_down") or key.is_action("ui_up") or key.is_action("ui_down")
	var move_horizontal := key.is_action("move_left") or key.is_action("move_right") or key.is_action("ui_left") or key.is_action("ui_right")
	if not move_vertical and not move_horizontal:
		return false
	if key.echo:
		return true

	match _step:
		Step.MENU:
			if move_vertical:
				var next := _leave_button if _resume_button.has_focus() else _resume_button
				_focus_button(next)
		Step.CONFIRM_LEAVE:
			var next := _confirm_leave_button if _cancel_button.has_focus() else _cancel_button
			_focus_button(next)
	return true


func _show_menu() -> void:
	if _step == Step.CLOSED:
		open()
		return
	_step = Step.MENU
	_confirm_page.hide()
	_menu_page.show()
	_focus_button(_resume_button)


func _show_confirm() -> void:
	if _step == Step.CLOSED:
		return
	_step = Step.CONFIRM_LEAVE
	_menu_page.hide()
	_confirm_page.show()
	# Focus Cancel as the safe default so an accidental Enter cannot immediately leave.
	_focus_button(_cancel_button)


func _activate_focused() -> void:
	var buttons: Array[Button]
	if _step == Step.MENU:
		buttons = [_resume_button, _leave_button]
	else:
		buttons = [_cancel_button, _confirm_leave_button]
	for button: Button in buttons:
		if button.has_focus():
			button.pressed.emit()
			return
	buttons[0].grab_focus()


func _focus_button(button: Button) -> void:
	if is_inside_tree() and button != null:
		button.grab_focus()


func _confirm_leave() -> void:
	if _step != Step.CONFIRM_LEAVE:
		return
	_step = Step.CLOSED
	_menu_page.hide()
	_confirm_page.hide()
	hide()
	_release_focus()
	leave_requested.emit()


func _release_focus() -> void:
	if get_viewport() != null:
		get_viewport().gui_release_focus()


func _apply_focus_style(button: Button) -> void:
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = FOCUS_BORDER_COLOR
	focus.set_border_width_all(3)
	focus.set_corner_radius_all(10)
	focus.set_expand_margin_all(3.0)
	button.add_theme_stylebox_override("focus", focus)


func _apply_danger_button_style(button: Button) -> void:
	var normal := _button_style(DANGER_COLOR)
	var hover := _button_style(DANGER_HOVER_COLOR)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", hover)
	button.add_theme_color_override("font_color", DANGER_TEXT_COLOR)
	button.add_theme_color_override("font_hover_color", DANGER_TEXT_COLOR)
	button.add_theme_color_override("font_pressed_color", DANGER_TEXT_COLOR)
	button.add_theme_color_override("font_focus_color", DANGER_TEXT_COLOR)


func _button_style(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.content_margin_left = 20.0
	style.content_margin_top = 11.0
	style.content_margin_right = 20.0
	style.content_margin_bottom = 11.0
	style.set_corner_radius_all(8)
	return style
