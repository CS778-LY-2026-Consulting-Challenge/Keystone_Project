class_name LobbyScreen
extends Control
## The room before a match: the invite code and link, a card for each squad with its seats, the player
## count and countdown, and Leave room and Start Match. The gear opens the same Settings window as the start
## screen, with the volume. It is laid out in lobby.tscn over the living island, in the shared menu style.
## The squad cards come from squad_card.tscn, one per squad in lobby_state.

signal leave_requested
signal start_requested
signal switch_requested(squad_id: int)

const SQUAD_CARD := preload("res://screens/lobby/squad_card.tscn")
const CodeBoxes = preload("res://screens/ui/code_boxes.gd")
const SettingsPanel = preload("res://screens/start/settings_panel.gd")
const START_ERROR_TEXT := "Could not start the match. Try again."
const SWITCH_ERROR_TEXT := "That squad just filled up. Pick another one."

var _countdown_end_msec := -1
var _can_start := false
var _start_pending := false
var _clipboard_callback: JavaScriptObject
var _copy_attempt := 0
var _copy_target := ""
var _invite_code := ""
var _invite_url := ""
var _own_card: SquadCard

@onready var _invite_code_view: CodeBoxes = %InviteCode
@onready var _copy_button: Button = %Copy
@onready var _invite_link_row: Control = %InviteLinkRow
@onready var _invite_link_edit: LineEdit = %InviteLink
@onready var _copy_link_button: Button = %CopyLink
@onready var _seats_label: Label = %SeatCount
@onready var _countdown_label: Label = %CountdownValue
@onready var _squad_grid: GridContainer = %SquadGrid
@onready var _scroll: ScrollContainer = $Margin/Layout/Squads
@onready var _my_squad: Button = %MySquad
@onready var _status_label: Label = %Status
@onready var _leave_button: Button = %Leave
@onready var _start_button: Button = %StartMatch
@onready var _settings_button: Button = %Settings
@onready var _settings_panel: SettingsPanel = %SettingsWindow
## Everything but the Settings window. Its controls give up focus while the window is open.
@onready var _page: Control = $Margin


func _ready() -> void:
	visibility_changed.connect(_on_visibility_changed)
	_on_visibility_changed()
	_copy_button.pressed.connect(_copy_text.bind("code"))
	_copy_link_button.pressed.connect(_copy_text.bind("link"))
	_leave_button.pressed.connect(leave_requested.emit)
	_my_squad.pressed.connect(_scroll_to_squad)
	_start_button.pressed.connect(_request_start)
	_settings_button.pressed.connect(_open_settings)
	_settings_panel.closed.connect(_on_settings_closed)
	if OS.has_feature("web"):
		_clipboard_callback = JavaScriptBridge.create_callback(_on_web_copy_finished)
	set_process(false)


## While the lobby is hidden, as during a match, nothing in it runs, the island included, and Settings is shut.
func _on_visibility_changed() -> void:
	process_mode = PROCESS_MODE_INHERIT if visible else PROCESS_MODE_DISABLED
	if not visible:
		_settings_panel.dismiss()
		_page.focus_behavior_recursive = FOCUS_BEHAVIOR_INHERITED


func open(invite_code: String, invite_url: String = "") -> void:
	_reset_state()
	_invite_code = invite_code
	_invite_url = invite_url
	_invite_code_view.code = invite_code
	_invite_link_edit.text = invite_url
	_invite_link_row.visible = not invite_url.is_empty()
	_copy_button.disabled = invite_code.is_empty()
	_copy_link_button.disabled = invite_url.is_empty()
	_status_label.text = ""
	show()
	_focus(_copy_button)


func close() -> void:
	_reset_state()
	hide()


func show_reconnecting() -> void:
	_reset_state()
	_copy_button.disabled = true
	_copy_link_button.disabled = true
	_status_label.text = "Connection lost. Reconnecting…"
	_focus(_leave_button)


func apply_state(message: Dictionary, local_player_id: int) -> void:
	var squads: Array = message.get("squads", [])
	if squads.is_empty():
		# Older servers send only the player's own squad.
		squads = [{"squadId": message.get("squadId", 0), "members": message.get("squadMembers", [])}]
	var members: Array = []
	for squad: Dictionary in squads:
		members.append_array(squad.get("members", []))
	var everyone_ready := not members.is_empty()
	for member: Dictionary in members:
		everyone_ready = everyone_ready and member.get("ready") == true
	var countdown_ms: Variant = message.get("countdownMs")
	_show_squads(squads, int(message.get("squadId", 0)), int(message.get("hostPlayerId", 0)), local_player_id,
		countdown_ms != 0)
	_seats_label.text = "%d / %d" % [int(message.get("seatCount", 0)), int(message.get("maxSeats", 0))]

	var is_host := int(message.get("hostPlayerId", 0)) == local_player_id
	_start_button.visible = is_host
	_can_start = is_host and everyone_ready and countdown_ms != 0
	_start_button.disabled = _start_pending or not _can_start

	var is_number := countdown_ms is int or countdown_ms is float
	if is_number and countdown_ms >= 0 and countdown_ms <= 9007199254740991:
		if _status_label.text in [START_ERROR_TEXT, SWITCH_ERROR_TEXT] or countdown_ms == 0:
			_status_label.text = ""
		_countdown_end_msec = Time.get_ticks_msec() + int(countdown_ms)
		_update_countdown()
	else:
		_clear_countdown()


func handle_switch_rejected() -> void:
	_status_label.text = SWITCH_ERROR_TEXT


func handle_start_rejected() -> void:
	if not _start_pending:
		return
	_start_pending = false
	_start_button.disabled = not _can_start
	_status_label.text = START_ERROR_TEXT


func _open_settings() -> void:
	_page.focus_behavior_recursive = FOCUS_BEHAVIOR_DISABLED
	_settings_panel.open()


func _on_settings_closed() -> void:
	_page.focus_behavior_recursive = FOCUS_BEHAVIOR_INHERITED
	_focus(_settings_button)


## Leaves the focus with the Settings window while it is open.
func _focus(button: Button) -> void:
	if is_visible_in_tree() and not _settings_panel.is_open():
		button.grab_focus()


func _show_squads(squads: Array, own_squad_id: int, host_id: int, local_id: int, can_join: bool) -> void:
	# The board keeps three columns (set in lobby.tscn): nine squads fit on screen, and a bigger room scrolls down.
	while _squad_grid.get_child_count() > squads.size():
		var extra := _squad_grid.get_child(_squad_grid.get_child_count() - 1)
		_squad_grid.remove_child(extra)
		extra.queue_free()
	while _squad_grid.get_child_count() < squads.size():
		var card: SquadCard = SQUAD_CARD.instantiate()
		card.join_pressed.connect(_request_switch)
		_squad_grid.add_child(card)
	var previous_card := _own_card
	_own_card = null
	for index: int in squads.size():
		var card: SquadCard = _squad_grid.get_child(index)
		card.show_squad(index + 1, squads[index], own_squad_id, host_id, local_id, can_join)
		if card.squad_id == own_squad_id:
			_own_card = card
	_my_squad.disabled = _own_card == null
	if _own_card != null and _own_card != previous_card:
		# Wait for the new cards to be laid out. Routine lobby updates keep the user's scroll position.
		await get_tree().process_frame
		_scroll_to_squad()


func _scroll_to_squad() -> void:
	if _own_card != null:
		_scroll.ensure_control_visible(_own_card)


func _request_switch(squad_id: int) -> void:
	if _status_label.text == SWITCH_ERROR_TEXT:
		_status_label.text = ""
	switch_requested.emit(squad_id)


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
	_countdown_label.theme_type_variation = &"StatValueLive"
	_countdown_label.text = "%d s" % ceili(remaining_msec / 1000.0) if remaining_msec > 0 else "Starting…"
	set_process(remaining_msec > 0)


func _reset_state() -> void:
	_copy_attempt += 1
	_can_start = false
	_start_pending = false
	_show_squads([], 0, 0, 0, false)
	_seats_label.text = "—"
	_start_button.disabled = true
	_start_button.hide()
	_clear_countdown()


func _clear_countdown() -> void:
	_countdown_end_msec = -1
	_countdown_label.theme_type_variation = &"StatValue"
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
