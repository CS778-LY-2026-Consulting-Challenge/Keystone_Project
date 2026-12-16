class_name LobbyScreen
extends Control
## The room before a match: the invite code and link, a card for each squad with its seats, the player
## count and countdown, and Leave room and Start Match. The gear opens the same Settings window as the start
## screen, with the volume. It is laid out in lobby.tscn over the living island, in the shared menu style.
## The pinned lobby listens for squad changes and presents the roster.

signal leave_requested
signal start_requested
signal switch_requested(squad_id: int)
signal squads_changed(squads: Array, own_squad_id: int, host_id: int, local_id: int, can_join: bool)

const CodeBoxes = preload("res://screens/ui/code_boxes.gd")
const SettingsPanel = preload("res://screens/start/settings_panel.gd")
const START_ERROR_TEXT := "Could not start the match. Try again."
const SWITCH_ERROR_TEXT := "That squad just filled up. Pick another one."
const ROOM_TITLE := "Room lobby"
const PLAYTEST_TITLE := "Playtest lobby"
const INVITE_LINK_LABEL := "INVITE LINK"
const PLAYTEST_LINK_LABEL := "PLAYTEST LINK"
const WAITING_TEXT := "Waiting"
const PLAYTEST_WAITING_TEXT := "Waiting for the organisers"

var _countdown_end_msec := -1
var _can_start := false
var _start_pending := false
var _playtest := false
var _tutorial_open := false
var _clipboard_callback: JavaScriptObject
var _copy_attempt := 0
var _copy_target := ""
var _invite_code := ""
var _invite_url := ""

@onready var _title_label: Label = $Margin/Layout/Header/Heading/Title
@onready var _invite_card: Control = %Invite
@onready var _code_column: Control = %Invite/InviteContent/CodeColumn
@onready var _invite_code_view: CodeBoxes = %InviteCode
@onready var _copy_button: Button = %Copy
@onready var _invite_link_row: Control = %InviteLinkRow
@onready var _link_label: Label = %InviteLinkRow/LinkLabel
@onready var _invite_link_edit: LineEdit = %InviteLink
@onready var _copy_link_button: Button = %CopyLink
@onready var _seats_label: Label = %SeatCount
@onready var _countdown_label: Label = %CountdownValue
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
		_tutorial_open = false
		_page.focus_behavior_recursive = FOCUS_BEHAVIOR_INHERITED


func open(invite_code: String, invite_url: String = "", playtest: bool = false) -> void:
	_reset_state()
	_invite_code = invite_code
	_invite_url = invite_url
	_set_playtest(playtest)
	_invite_code_view.code = invite_code
	_invite_link_edit.text = invite_url
	_invite_link_row.visible = not invite_url.is_empty()
	_invite_card.visible = not _playtest or _invite_link_row.visible
	_copy_button.disabled = invite_code.is_empty()
	_copy_link_button.disabled = invite_url.is_empty()
	_status_label.text = ""
	show()
	focus_default()


## Focuses the primary lobby action, matching open(), unless Settings or the tutorial overlay is open.
func focus_default() -> void:
	if _playtest:
		_focus(_copy_link_button if _invite_link_row.visible and not _copy_link_button.disabled else _leave_button)
	else:
		_focus(_copy_button)


## Keeps lobby controls out of keyboard focus while the tutorial overlay is open, and restores focus afterwards (#432).
func set_tutorial_open(open: bool) -> void:
	_tutorial_open = open
	if open:
		_page.focus_behavior_recursive = FOCUS_BEHAVIOR_DISABLED
		var focused := get_viewport().gui_get_focus_owner() if get_viewport() != null else null
		if focused != null and _page.is_ancestor_of(focused):
			focused.release_focus()
	else:
		if not _settings_panel.is_open():
			_page.focus_behavior_recursive = FOCUS_BEHAVIOR_INHERITED
		focus_default()


func close() -> void:
	_set_playtest(false)
	_reset_state()
	hide()


func show_reconnecting() -> void:
	_reset_state()
	_copy_button.disabled = true
	_copy_link_button.disabled = true
	_status_label.text = "Connection lost. Reconnecting…"
	_focus(_leave_button)


func apply_state(message: Dictionary, local_player_id: int) -> void:
	if message.has("playtest"):
		_set_playtest(message.get("playtest") == true)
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
	var raw_host: Variant = message.get("hostPlayerId")
	var host_id := int(raw_host) if raw_host is int or raw_host is float else 0
	squads_changed.emit(squads, int(message.get("squadId", 0)), host_id, local_player_id,
		countdown_ms != 0)
	_seats_label.text = "%d / %d" % [int(message.get("seatCount", 0)), int(message.get("maxSeats", 0))]

	var is_host := not _playtest and host_id > 0 and host_id == local_player_id
	_start_button.visible = is_host
	_can_start = is_host and everyone_ready and countdown_ms != 0
	_start_button.disabled = _start_pending or not _can_start

	var is_number := countdown_ms is int or countdown_ms is float
	if not _playtest and is_number and countdown_ms >= 0 and countdown_ms <= 9007199254740991:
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


## Leaves the focus with the Settings window or tutorial overlay while it is open.
func _focus(button: Button) -> void:
	if is_visible_in_tree() and not _settings_panel.is_open() and not _tutorial_open:
		button.grab_focus()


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
	squads_changed.emit([], 0, 0, 0, false)
	_seats_label.text = "—"
	_start_button.disabled = true
	_start_button.hide()
	_clear_countdown()


func _set_playtest(playtest: bool) -> void:
	_playtest = playtest
	_title_label.text = PLAYTEST_TITLE if _playtest else ROOM_TITLE
	_code_column.visible = not _playtest
	_link_label.text = PLAYTEST_LINK_LABEL if _playtest else INVITE_LINK_LABEL
	_invite_card.visible = not _playtest or not _invite_url.is_empty()
	if _countdown_end_msec < 0:
		_countdown_label.text = PLAYTEST_WAITING_TEXT if _playtest else WAITING_TEXT


func _clear_countdown() -> void:
	_countdown_end_msec = -1
	_countdown_label.theme_type_variation = &"StatValue"
	_countdown_label.text = PLAYTEST_WAITING_TEXT if _playtest else WAITING_TEXT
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
	var label := ("Playtest link" if _playtest else "Invite link") if _copy_target == "link" else "Invite code"
	if copied:
		_status_label.text = "%s copied." % label
	else:
		if _copy_target == "link" and _invite_link_row.visible:
			_invite_link_edit.grab_focus()
			_invite_link_edit.select_all()
		_status_label.text = "Automatic copy unavailable. Copy the %s manually." % label.to_lower()
