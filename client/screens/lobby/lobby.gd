class_name LobbyScreen
extends Control

signal leave_requested
signal start_requested

const START_ERROR_TEXT := "Could not start the match. Try again."

var _countdown_end_msec := -1
var _can_start := false
var _start_pending := false
var _clipboard_callback: JavaScriptObject
var _copy_attempt := 0
var _copy_target := ""
var _invite_code := ""
var _invite_url := ""

@onready var _invite_label: Label = %InviteCode
@onready var _copy_button: Button = %Copy
@onready var _invite_link_row: HBoxContainer = %InviteLinkRow
@onready var _invite_link_edit: LineEdit = %InviteLink
@onready var _copy_link_button: Button = %CopyLink
@onready var _seats_label: Label = %SeatCount
@onready var _countdown_label: Label = %CountdownValue
@onready var _members: ItemList = %Members
@onready var _status_label: Label = %Status
@onready var _leave_button: Button = %Leave
@onready var _start_button: Button = %StartMatch


func _ready() -> void:
	_copy_button.pressed.connect(_copy_text.bind("code"))
	_copy_link_button.pressed.connect(_copy_text.bind("link"))
	_leave_button.pressed.connect(leave_requested.emit)
	_start_button.pressed.connect(_request_start)
	if OS.has_feature("web"):
		_clipboard_callback = JavaScriptBridge.create_callback(_on_web_copy_finished)
	set_process(false)


func open(invite_code: String, invite_url: String = "") -> void:
	_reset_state()
	_invite_code = invite_code
	_invite_url = invite_url
	_invite_label.text = invite_code
	_invite_link_edit.text = invite_url
	_invite_link_row.visible = not invite_url.is_empty()
	_copy_button.disabled = invite_code.is_empty()
	_copy_link_button.disabled = invite_url.is_empty()
	_status_label.text = ""
	show()
	_copy_button.grab_focus()


func close() -> void:
	_reset_state()
	hide()


func show_reconnecting() -> void:
	_reset_state()
	_copy_button.disabled = true
	_copy_link_button.disabled = true
	_status_label.text = "Connection lost. Reconnecting…"
	_leave_button.grab_focus()


func apply_state(message: Dictionary, local_player_id: int) -> void:
	var members: Array = message.get("squadMembers", [])
	_members.clear()
	var everyone_ready := not members.is_empty()
	for member: Dictionary in members:
		var index := _members.add_item(str(member.get("displayName", "")))
		_members.set_item_selectable(index, false)
		everyone_ready = everyone_ready and member.get("ready") == true
	_seats_label.text = "%d / %d" % [int(message.get("seatCount", 0)), int(message.get("maxSeats", 0))]

	var countdown_ms: Variant = message.get("countdownMs")
	var is_host := int(message.get("hostPlayerId", 0)) == local_player_id
	_start_button.visible = is_host
	_can_start = is_host and everyone_ready and countdown_ms != 0
	_start_button.disabled = _start_pending or not _can_start

	var is_number := countdown_ms is int or countdown_ms is float
	if is_number and countdown_ms >= 0 and countdown_ms <= 9007199254740991:
		if _status_label.text == START_ERROR_TEXT or countdown_ms == 0:
			_status_label.text = ""
		_countdown_end_msec = Time.get_ticks_msec() + int(countdown_ms)
		_update_countdown()
	else:
		_clear_countdown()


func handle_start_rejected() -> void:
	if not _start_pending:
		return
	_start_pending = false
	_start_button.disabled = not _can_start
	_status_label.text = START_ERROR_TEXT


func _request_start() -> void:
	if not _can_start or _start_pending:
		return
	_start_pending = true
	_start_button.disabled = true
	_status_label.text = ""
	start_requested.emit()


func _process(_delta: float) -> void:
	_update_countdown()


func _update_countdown() -> void:
	var remaining_msec := maxi(0, _countdown_end_msec - Time.get_ticks_msec())
	_countdown_label.text = "%d s" % ceili(remaining_msec / 1000.0) if remaining_msec > 0 else "Starting…"
	set_process(remaining_msec > 0)


func _reset_state() -> void:
	_copy_attempt += 1
	_can_start = false
	_start_pending = false
	_members.clear()
	_seats_label.text = "—"
	_start_button.disabled = true
	_start_button.hide()
	_clear_countdown()


func _clear_countdown() -> void:
	_countdown_end_msec = -1
	_countdown_label.text = "Waiting"
	set_process(false)


func _copy_text(target: String) -> void:
	var value := _invite_url if target == "link" else _invite_code
	if value.is_empty():
		return
	_copy_attempt += 1
	_copy_target = target
	if OS.has_feature("web"):
		var clipboard := JavaScriptBridge.get_interface("KeystoneClipboard")
		if clipboard != null:
			clipboard.copy(value, _copy_attempt, _clipboard_callback)
		else:
			_show_copy_result(false)
	elif DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(value)
		_show_copy_result(DisplayServer.clipboard_get() == value)
	else:
		_show_copy_result(false)


func _on_web_copy_finished(args: Array) -> void:
	if int(args[0]) == _copy_attempt and visible:
		_show_copy_result(args[1] == true)


func _show_copy_result(copied: bool) -> void:
	var label := "Invite link" if _copy_target == "link" else "Invite code"
	if copied:
		_status_label.text = "%s copied." % label
	else:
		if _copy_target == "link" and _invite_link_row.visible:
			_invite_link_edit.grab_focus()
			_invite_link_edit.select_all()
		_status_label.text = "Automatic copy unavailable. Copy the %s manually." % label.to_lower()
