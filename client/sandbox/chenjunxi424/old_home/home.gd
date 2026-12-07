extends Control
## The old home form (#100), kept for reference. The game no longer uses it: the start screen in
## screens/start/ took its place. It has no class_name, so nothing in the game can pick it up by mistake.

signal create_requested(display_name: String)
signal join_requested(invite_code: String, display_name: String)
signal cancel_requested

var _invite_pattern := RegEx.create_from_string("^[A-Za-z0-9]{6}\\z")

@onready var _name_edit: LineEdit = %DisplayName
@onready var _code_edit: LineEdit = %InviteCode
@onready var _create_button: Button = %CreateSquad
@onready var _join_button: Button = %JoinSquad
@onready var _status_label: Label = %Status
@onready var _cancel_button: Button = %Cancel


func _ready() -> void:
	var page_code := Connection.invite_code_from_page()
	if not page_code.is_empty():
		_code_edit.text = page_code
	_create_button.pressed.connect(_create_squad)
	_join_button.pressed.connect(_join_squad)
	_code_edit.text_submitted.connect(func(_code: String) -> void: _join_squad())
	_cancel_button.pressed.connect(cancel_requested.emit)
	_name_edit.grab_focus()


func set_connection_status(connecting: bool, message: String) -> void:
	_name_edit.editable = not connecting
	_code_edit.editable = not connecting
	_create_button.disabled = connecting
	_join_button.disabled = connecting
	_cancel_button.visible = connecting
	_status_label.text = message


func show_with_status(message: String) -> void:
	var returning_from_lobby := not visible
	set_connection_status(false, message)
	show()
	if returning_from_lobby:
		_name_edit.grab_focus()


func _create_squad() -> void:
	var display_name := _validate_name()
	if not display_name.is_empty():
		create_requested.emit(display_name)


func _join_squad() -> void:
	var display_name := _validate_name()
	if display_name.is_empty():
		return
	var code := _code_edit.text.strip_edges()
	if _invite_pattern.search(code) == null:
		_status_label.text = "Enter a six-character invite code."
		_code_edit.grab_focus()
		return
	join_requested.emit(code.to_upper(), display_name)


func _validate_name() -> String:
	var display_name := _name_edit.text.strip_edges()
	if display_name.is_empty() or display_name.length() > 24:
		_status_label.text = "Enter a display name with 1 to 24 characters."
		_name_edit.grab_focus()
		return ""
	return display_name
