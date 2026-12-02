extends CanvasLayer
## A temporary screen for creating or joining a room, so the walking skeleton
## can be tested before #100 adds the real home and lobby screens. Delete this
## file, and its use in main.gd, when #100 is merged.

var _name_edit: LineEdit
var _code_edit: LineEdit
var _start_button: Button
var _start_pending := false
var _can_start := false
var _copy_code_button: Button
var _clipboard_callback: JavaScriptObject
var _copy_attempt := 0
var _status_label: Label
var _lobby_label: Label
var _invite_link: LineEdit


func _ready() -> void:
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.theme = Theme.new()
	center.theme.default_font_size = 32
	add_child(center)

	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(720, 0)
	column.add_theme_constant_override("separation", 16)
	center.add_child(column)

	var title := Label.new()
	title.text = "Keystone: temporary join screen"
	column.add_child(title)

	_name_edit = LineEdit.new()
	_name_edit.placeholder_text = "Your name"
	_name_edit.max_length = 24
	column.add_child(_name_edit)

	_code_edit = LineEdit.new()
	_code_edit.placeholder_text = "Invite code (only to join)"
	_code_edit.max_length = 6
	_code_edit.text = Connection.invite_code_from_page()
	column.add_child(_code_edit)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 16)
	column.add_child(buttons)
	_add_button(buttons, "Create room", func() -> void: Connection.create_room(_name_edit.text))
	_add_button(buttons, "Join room", func() -> void: Connection.join_room(_code_edit.text, _name_edit.text))
	_add_button(buttons, "Leave", Connection.leave)
	_copy_code_button = _add_button(buttons, "Copy room code", _copy_room_code)
	if OS.has_feature("web"):
		_clipboard_callback = JavaScriptBridge.create_callback(_on_web_copy_finished)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_status_label)

	_lobby_label = Label.new()
	_lobby_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_lobby_label)

	_invite_link = LineEdit.new()
	_invite_link.editable = false
	_invite_link.select_all_on_focus = true
	_invite_link.tooltip_text = "Copy this link to invite friends"
	_invite_link.hide()
	column.add_child(_invite_link)
	_start_button = _add_button(column, "Start game", _start_game)

	var server_label := Label.new()
	server_label.text = "Server: " + Connection.server_url
	server_label.add_theme_font_size_override("font_size", 20)
	server_label.modulate = Color(1, 1, 1, 0.6)
	column.add_child(server_label)

	Connection.status_changed.connect(_on_status_changed)
	Connection.message_received.connect(_on_message_received)
	_on_status_changed(Connection.status)


func _add_button(parent: Control, text: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(on_pressed)
	parent.add_child(button)
	return button


func _start_game() -> void:
	if _can_start and not _start_pending and Connection.send({"type": "start_match"}):
		_start_pending = true
		_start_button.disabled = true


func _copy_room_code() -> void:
	_copy_attempt += 1
	if OS.has_feature("web"):
		var clipboard := JavaScriptBridge.get_interface("KeystoneClipboard")
		if clipboard != null:
			clipboard.copy(Connection.invite_code, _copy_attempt, _clipboard_callback)
		else:
			_show_copy_result(false)
	else:
		if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
			DisplayServer.clipboard_set(Connection.invite_code)
			_show_copy_result(DisplayServer.clipboard_get() == Connection.invite_code)
		else:
			_show_copy_result(false)


func _on_web_copy_finished(args: Array) -> void:
	if int(args[0]) == _copy_attempt and visible:
		_show_copy_result(args[1])


func _show_copy_result(copied: bool) -> void:
	if copied:
		_status_label.text = "Room code %s copied." % Connection.invite_code
	else:
		_code_edit.text = Connection.invite_code
		_code_edit.grab_focus()
		_code_edit.select_all()
		_status_label.text = "Automatic copy unavailable. Share the code %s manually." % Connection.invite_code


func _on_status_changed(status: Connection.Status) -> void:
	_start_pending = false
	_can_start = false
	_start_button.hide()
	_copy_attempt += 1
	_copy_code_button.visible = status == Connection.Status.ONLINE and not Connection.invite_code.is_empty()
	_invite_link.hide()
	_lobby_label.text = ""
	match status:
		Connection.Status.CONNECTING:
			_status_label.text = "Connecting..."
		Connection.Status.ONLINE:
			_status_label.text = "In room %s." % Connection.invite_code
			if Connection.invite_url.is_empty():
				_status_label.text += " Share this code with your friends."
			else:
				_invite_link.text = Connection.invite_url
				_invite_link.show()
		Connection.Status.RECONNECTING:
			_status_label.text = "Connection lost. Reconnecting..."
		Connection.Status.OFFLINE:
			_status_label.text = _stop_message()


func _on_message_received(message: Dictionary) -> void:
	if _start_pending and message.get("type") == "error" and message.get("code") == "INVALID_ACTION":
		_start_pending = false
		_start_button.disabled = not _can_start
	if message.get("type") != "lobby_state":
		return
	var members: Array = message.get("squadMembers", [])
	var names: PackedStringArray = []
	var everyone_ready := not members.is_empty()
	for member: Dictionary in members:
		names.append(str(member.get("displayName", "")))
		everyone_ready = everyone_ready and member.get("ready") == true
	_lobby_label.text = "Seats %d/%d: %s" % [
		int(message.get("seatCount", 0)), int(message.get("maxSeats", 0)), ", ".join(names),
	]
	var countdown: Variant = message.get("countdownMs")
	_start_button.visible = Connection.status == Connection.Status.ONLINE and int(message.get("hostPlayerId", 0)) == Connection.player_id
	_can_start = _start_button.visible and everyone_ready and countdown != 0
	_start_button.disabled = _start_pending or not _can_start
	if countdown is float or countdown is int:
		_lobby_label.text += "\nMatch starts in %d s" % ceili(float(countdown) / 1000.0)


func _stop_message() -> String:
	match Connection.stop_reason:
		Connection.StopReason.LEFT:
			return "You left the room."
		Connection.StopReason.JOIN_FAILED:
			return "Could not join (%s)." % Connection.error_code
		Connection.StopReason.REJOIN_FAILED:
			return "Lost the connection and could not get back into the room (%s)." % Connection.error_code
		Connection.StopReason.LOST_IN_MATCH:
			return "Lost the connection during the match."
		Connection.StopReason.REFUSED:
			return "The server closed the connection. Try again."
		Connection.StopReason.FATAL_ERROR:
			return "Server error (%s). Reload the page." % Connection.error_code
	return "Enter your name, then create a room or join one."
