extends CanvasLayer
## A temporary screen for creating or joining a room, so the walking skeleton
## can be tested before #100 adds the real home and lobby screens. Delete this
## file, and its use in main.gd, when #100 is merged.

var _name_edit: LineEdit
var _code_edit: LineEdit
var _status_label: Label
var _lobby_label: Label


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
	column.add_child(_code_edit)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 16)
	column.add_child(buttons)
	_add_button(buttons, "Create room", func() -> void: Connection.create_room(_name_edit.text))
	_add_button(buttons, "Join room", func() -> void: Connection.join_room(_code_edit.text, _name_edit.text))
	_add_button(buttons, "Leave", Connection.leave)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_status_label)

	_lobby_label = Label.new()
	_lobby_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_lobby_label)

	var server_label := Label.new()
	server_label.text = "Server: " + Connection.server_url
	server_label.add_theme_font_size_override("font_size", 20)
	server_label.modulate = Color(1, 1, 1, 0.6)
	column.add_child(server_label)

	Connection.status_changed.connect(_on_status_changed)
	Connection.message_received.connect(_on_message_received)
	_on_status_changed(Connection.status)


func _add_button(parent: Control, text: String, on_pressed: Callable) -> void:
	var button := Button.new()
	button.text = text
	button.pressed.connect(on_pressed)
	parent.add_child(button)


func _on_status_changed(status: Connection.Status) -> void:
	match status:
		Connection.Status.CONNECTING:
			_status_label.text = "Connecting..."
		Connection.Status.ONLINE:
			_status_label.text = "In room %s. Share this code with your friends." % Connection.invite_code
		Connection.Status.RECONNECTING:
			_status_label.text = "Connection lost. Reconnecting..."
		Connection.Status.OFFLINE:
			_status_label.text = _stop_message()
			_lobby_label.text = ""


func _on_message_received(message: Dictionary) -> void:
	if message.get("type") != "lobby_state":
		return
	var names: PackedStringArray = []
	for member: Dictionary in message.get("squadMembers", []):
		names.append(str(member.get("displayName", "")))
	_lobby_label.text = "Seats %d/%d: %s" % [
		int(message.get("seatCount", 0)), int(message.get("maxSeats", 0)), ", ".join(names),
	]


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
