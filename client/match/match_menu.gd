extends CanvasLayer
## In-match menu opened with Esc during an active match (#241): the volume, Resume, and Leave match, which asks
## to confirm because the player cannot rejoin. It is laid out in match_menu.tscn in the shared menu style
## (screens/ui), and MatchView adds it from match.gd so match.tscn stays untouched. It sits above the HUD (10),
## the match status (11) and the knockout and results layer (12), and below ReconnectingNotice (20).

signal opened
signal closed
signal leave_requested

enum Step {
	CLOSED,
	MENU,
	CONFIRM_LEAVE,
}

const VolumeControl = preload("res://screens/ui/volume_control.gd")

var _step := Step.CLOSED

@onready var _menu_page: Control = %MenuPage
@onready var _confirm_page: Control = %ConfirmPage
@onready var _volume: VolumeControl = %VolumeControl
@onready var _resume_button: Button = %ResumeButton
@onready var _leave_button: Button = %LeaveButton
@onready var _cancel_button: Button = %CancelButton
@onready var _confirm_leave_button: Button = %ConfirmLeaveButton
@onready var _confirm_body: Label = %ConfirmBody


func _ready() -> void:
	# The scene shows the menu page, so the editor shows the menu. In a match it starts closed.
	visible = false
	_menu_page.hide()
	_confirm_page.hide()
	_resume_button.pressed.connect(close)
	_leave_button.pressed.connect(_show_confirm)
	_cancel_button.pressed.connect(_show_menu)
	_confirm_leave_button.pressed.connect(_confirm_leave)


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
	_focus(_resume_button)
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


## Handles keyboard navigation while the menu is open. match.gd sends every key here first, so the match's own
## keys never reach the menu's controls:
## - Movement keys (W/A/S/D and arrow keys) move between the volume slider, Resume and Leave match, or between
##   Cancel and Leave match when confirming. Left and right turn the volume down and up while the slider is chosen.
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

	var down := key.is_action("move_down") or key.is_action("ui_down")
	var up := key.is_action("move_up") or key.is_action("ui_up")
	var right := key.is_action("move_right") or key.is_action("ui_right")
	var left := key.is_action("move_left") or key.is_action("ui_left")
	if not (up or down or left or right):
		return false

	if _step == Step.MENU and (left or right):
		# Held keys keep turning the volume, as they do on the slider in Settings.
		var slider := _volume.slider
		if slider.has_focus():
			slider.value += slider.step * (1 if right else -1)
		return true
	if key.echo:
		return true
	match _step:
		Step.MENU:
			_move_focus([_volume.slider, _resume_button, _leave_button], 1 if down else -1)
		Step.CONFIRM_LEAVE:
			var next := _confirm_leave_button if _cancel_button.has_focus() else _cancel_button
			_focus(next)
	return true


func _show_menu() -> void:
	if _step == Step.CLOSED:
		open()
		return
	_step = Step.MENU
	_confirm_page.hide()
	_menu_page.show()
	_focus(_resume_button)


func _show_confirm() -> void:
	if _step == Step.CLOSED:
		return
	_step = Step.CONFIRM_LEAVE
	_menu_page.hide()
	_confirm_page.show()
	# Focus Cancel as the safe default so an accidental Enter cannot immediately leave.
	_focus(_cancel_button)


func _activate_focused() -> void:
	var buttons: Array[Button]
	if _step == Step.MENU:
		if _volume.slider.has_focus():
			return
		buttons = [_resume_button, _leave_button]
	else:
		buttons = [_cancel_button, _confirm_leave_button]
	for button: Button in buttons:
		if button.has_focus():
			button.pressed.emit()
			return
	buttons[0].grab_focus()


## Moves the focus one step along `order`, wrapping around. With nothing in it chosen, chooses Resume.
func _move_focus(order: Array[Control], step: int) -> void:
	for i in order.size():
		if order[i].has_focus():
			_focus(order[posmod(i + step, order.size())])
			return
	_focus(_resume_button)


func _focus(control: Control) -> void:
	if is_inside_tree() and control != null:
		control.grab_focus()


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
