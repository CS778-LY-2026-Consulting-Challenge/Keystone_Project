extends Node
## Switches between the start, lobby and match screens. Each switch runs the screen transition
## (main/transition/): begin() freezes the old screen under a cover, the screens change at once, and
## finish() reveals the new one when it is ready, so the game never waits for the animation.

const MATCH_SCENE := preload("res://match/match.tscn")
const START_SCENE := preload("res://screens/start/matchmaking_start.tscn")
const TUTORIAL_SCENE := preload("res://screens/start/tutorial_panel.tscn")
const LOBBY_SCENE := preload("res://screens/lobby/pinned_lobby.tscn")
const Profile = preload("res://screens/start/profile.gd")
const ReconnectingNotice := preload("res://main/reconnecting_notice.gd")
const RECONNECTING_SCENE := preload("res://main/reconnecting_notice.tscn")
const TRANSITION_SCENE := preload("res://main/transition/screen_transition.tscn")
const ScreenTransition := preload("res://main/transition/screen_transition.gd")
## What the loading card says while the game waits for each screen.
const JOINING_TEXT := "Joining room"
const PLAYTEST_JOINING_TEXT := "Joining playtest"
const MATCH_LOADING_TEXT := "Loading the match"

var _home: StartScreen
var _tutorial: TutorialPanel
var _lobby: LobbyScreen
var _match_view: MatchView
var _active_match_id := ""
var _pending_match_start: Dictionary = {}
## Shown over the match while the connection is stalled or the view is catching up.
var _reconnecting: ReconnectingNotice
var _transition: ScreenTransition
## The player's character, which runs on the loading card.
var _character := ""
var _finding_match_request := false
## Deferred startup entry while the first-time tutorial runs (#432).
## Playtest links (?room=playtest) join the lobby immediately and open the tutorial over the lobby while waiting.
var _pending_playtest_tutorial := false
var _pending_invite_code := ""


func _ready() -> void:
	_home = START_SCENE.instantiate()
	add_child(_home)
	_home.create_requested.connect(func(display_name: String, character: String) -> void:
		_finding_match_request = false
		_character = character
		Connection.create_room(display_name, character))
	_home.join_requested.connect(func(code: String, display_name: String, character: String) -> void:
		_finding_match_request = false
		_character = character
		Connection.join_room(code, display_name, character))
	_home.find_match_requested.connect(func(display_name: String, character: String) -> void:
		_finding_match_request = true
		_character = character
		Connection.find_match(display_name, character))
	_home.playtest_requested.connect(func(display_name: String, character: String) -> void:
		_finding_match_request = false
		_character = character
		Connection.join_playtest(display_name, character))
	_home.cancel_requested.connect(Connection.leave)
	_home.cancel_matchmaking_requested.connect(Connection.cancel_matchmaking)
	_home.tutorial_requested.connect(_open_tutorial)

	_lobby = LOBBY_SCENE.instantiate()
	_lobby.hide()
	add_child(_lobby)
	_lobby.leave_requested.connect(Connection.leave)
	_lobby.start_requested.connect(_on_start_requested)
	_lobby.switch_requested.connect(func(squad_id: int) -> void:
		Connection.send({"type": "switch_squad", "squadId": squad_id}))

	# Added after _lobby so the tutorial can display over either the start screen or the playtest lobby.
	_tutorial = TUTORIAL_SCENE.instantiate() as TutorialPanel
	_tutorial.hide()
	add_child(_tutorial)
	_tutorial.finished.connect(_on_tutorial_finished)

	_reconnecting = RECONNECTING_SCENE.instantiate()
	add_child(_reconnecting)

	_transition = TRANSITION_SCENE.instantiate()
	add_child(_transition)
	_transition.cancel_requested.connect(Connection.leave)
	_transition.input_released.connect(_on_transition_input_released)

	Connection.message_received.connect(_on_message_received)
	Connection.snapshots_received.connect(_on_snapshots_received)
	Connection.status_changed.connect(_on_status_changed)
	Connection.queue_status_changed.connect(_on_queue_status_changed)
	Connection.room_joined.connect(_on_room_joined)
	Connection.match_stalled_changed.connect(_update_connection_notice)
	Connection.match_resyncing_changed.connect(_update_connection_notice)
	SoundEffects.play_lobby_music()
	var is_playtest := Connection.room_from_page() == Connection.PLAYTEST_ROOM
	var invite_code := "" if is_playtest else Connection.invite_code_from_page()
	start_entry(is_playtest, invite_code)
	_open_first_screen()


## Runs the initial start-screen routing for normal, playtest (?room=playtest) and invite (?invite=CODE) links (#432).
## Normal and invite first-time visits open the tutorial before creating/joining a room; playtest links join the
## playtest lobby immediately so players claim their seat, then open the tutorial over the lobby while waiting.
func start_entry(is_playtest: bool, invite_code: String) -> void:
	if is_playtest:
		_home.open_playtest()
		_pending_playtest_tutorial = not Profile.is_tutorial_seen()
		_apply_startup_route(true, "")
	elif not Profile.is_tutorial_seen():
		_pending_invite_code = invite_code
		_open_tutorial()
	else:
		_apply_startup_route(false, invite_code)


func _open_tutorial(finish_override := "") -> void:
	if _tutorial == null:
		return
	var finish_label := finish_override
	if finish_label.is_empty():
		finish_label = "Continue to Room" if not _pending_invite_code.is_empty() else "Enter the Island"
	_home.set_tutorial_open(true)
	if _lobby != null:
		_lobby.set_tutorial_open(true)
	_tutorial.open(_home.current_character(), finish_label)
	if _transition != null:
		move_child(_transition, -1)


func _dismiss_tutorial() -> void:
	_pending_invite_code = ""
	if _tutorial != null and _tutorial.visible:
		_tutorial.dismiss()
	if _home != null:
		_home.set_tutorial_open(false)
	if _lobby != null:
		_lobby.set_tutorial_open(false)


func _on_tutorial_finished(_skipped: bool) -> void:
	Profile.mark_tutorial_seen(true)
	_home.set_tutorial_open(false)
	if _lobby != null:
		_lobby.set_tutorial_open(false)
	var invite_code := _pending_invite_code
	_pending_invite_code = ""
	if not invite_code.is_empty():
		_apply_startup_route(false, invite_code)


func _apply_startup_route(is_playtest: bool, invite_code: String) -> void:
	if is_playtest:
		_character = _home.current_character()
		Connection.join_playtest(_home.name_field.current_name(), _character)
	elif not invite_code.is_empty():
		_home.open_join(invite_code)


## The game opens covered. Compile the transition shaders while it is, tell the web page to take its
## loading screen down, then reveal the start screen.
func _open_first_screen() -> void:
	_transition.warm_up()
	await _transition.warmed_up
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.keystoneGameReady && window.keystoneGameReady();", true)
	_transition.finish_opening()


## The reveal has ended, so the match can read the movement keys now.
func _on_transition_input_released() -> void:
	if _match_view != null:
		_match_view.release_input()


func _update_connection_notice(_changed: bool) -> void:
	_reconnecting.show_status(Connection.match_stalled, Connection.match_resyncing)


func _on_message_received(message: Dictionary) -> void:
	match message.get("type"):
		"lobby_state":
			if _lobby.visible and Connection.status == Connection.Status.ONLINE:
				_lobby.apply_state(message, Connection.player_id)
		"error":
			if _lobby.visible and message.get("code") == "INVALID_ACTION":
				_lobby.handle_start_rejected()
			elif _lobby.visible and message.get("code") == "SQUAD_FULL" and not message.has("requestId"):
				_lobby.handle_switch_rejected()
		"match_start":
			if message.get("map", {}).has("tiles"):
				_show_match(message)
			elif message.matchId != _active_match_id:
				# The map comes with the first full snapshot: hold the cover until then.
				_transition.begin(MATCH_LOADING_TEXT, _character)
				_close_match()
				_pending_match_start = message
		"snapshot":
			_apply_snapshot(message)
		"bomb_hits":
			if _match_view != null:
				_match_view.apply_bomb_hits(message)
		"skill_hit":
			if _match_view != null:
				_match_view.apply_skill_hit(message)


func _on_queue_status_changed(queue_status: Dictionary) -> void:
	if _home.visible and Connection.status == Connection.Status.QUEUEING:
		_home.update_queue_status(queue_status)


func _on_status_changed(status: Connection.Status) -> void:
	match status:
		Connection.Status.CONNECTING:
			_dismiss_tutorial()
			_transition.begin(PLAYTEST_JOINING_TEXT if Connection.is_playtest else JOINING_TEXT, _character, true)
			_home.set_connection_status(true, "Connecting…")
		Connection.Status.QUEUEING:
			_dismiss_tutorial()
			_home.show_matchmaking_connecting()
		Connection.Status.RECONNECTING:
			_lobby.show_reconnecting()
		Connection.Status.OFFLINE:
			var from_home := (
				_home.visible
				and not _lobby.visible
				and _match_view == null
				and _transition.state == ScreenTransition.State.IDLE
			)
			if not from_home:
				_transition.begin()
			_close_match()
			_lobby.close()
			var message := _connection_message()
			_finding_match_request = false
			_home.show_with_status(message)
			SoundEffects.play_lobby_music()
			if _pending_playtest_tutorial and not Profile.is_tutorial_seen():
				_pending_playtest_tutorial = false
				_open_tutorial("Enter the Island")
			if not from_home:
				_transition.finish()


func _on_room_joined() -> void:
	var rejoining := _lobby.visible
	# Rejoining after a dropped connection keeps the lobby (and any open tutorial over it) intact.
	if not rejoining:
		_dismiss_tutorial()
	_finding_match_request = false
	if not rejoining:
		_transition.begin(PLAYTEST_JOINING_TEXT if Connection.is_playtest else JOINING_TEXT, _character)
	_close_match()
	_home.hide()
	_lobby.open(Connection.invite_code, Connection.invite_url, Connection.is_playtest)
	Connection.send({"type": "client_ready", "ready": true})
	SoundEffects.play_lobby_music()
	if _pending_playtest_tutorial and not Profile.is_tutorial_seen():
		_pending_playtest_tutorial = false
		_open_tutorial("Return to Lobby")
	_transition.finish()


func _on_start_requested() -> void:
	if not Connection.send({"type": "start_match"}):
		_lobby.handle_start_rejected()


func _apply_snapshot(snapshot: Dictionary) -> void:
	_on_snapshots_received([snapshot])


func _on_snapshots_received(batch: Array[Dictionary]) -> void:
	if batch.is_empty():
		return
	var loaded_index := -1
	if not _pending_match_start.is_empty():
		for i in batch.size():
			var snapshot := batch[i]
			if snapshot.has("fullTiles") and snapshot.matchId == _pending_match_start.matchId:
				var start := _pending_match_start.duplicate(true)
				start.map["tiles"] = snapshot.fullTiles
				_show_match(start)
				loaded_index = i
				break
		if loaded_index < 0:
			return
		if loaded_index > 0:
			batch = batch.slice(loaded_index)
			loaded_index = 0
	if _match_view == null:
		return
	var applied := _match_view.apply_snapshots(batch, loaded_index == 0)
	if applied.applied and applied.has_map_base_tick:
		Connection.snapshot_applied(applied.tick, applied.full_map, applied.has_tile_changes)


func _show_match(match_start: Dictionary) -> void:
	_pending_playtest_tutorial = false
	_dismiss_tutorial()
	_transition.begin(MATCH_LOADING_TEXT, _character)
	_close_match()
	_active_match_id = match_start.matchId
	_home.hide()
	_lobby.close()
	_match_view = MATCH_SCENE.instantiate()
	add_child(_match_view)
	# The last child hears input first: keep the transition there, so it holds the keys until its reveal
	# ends. The match would miss a key let go before then, so it reads the held keys only once the
	# transition lets them through.
	move_child(_transition, -1)
	_match_view.hold_input()
	_match_view.start_match(match_start, Connection.player_id)
	_transition.finish()


func _close_match() -> void:
	_active_match_id = ""
	_pending_match_start = {}
	if _match_view != null:
		var old := _match_view
		_match_view = null
		if old.get_parent() == self:
			remove_child(old)
		old.queue_free()


func _connection_message() -> String:
	if Connection.is_playtest:
		var message := _playtest_message()
		if not message.is_empty():
			return message
	match Connection.stop_reason:
		Connection.StopReason.JOIN_FAILED:
			match Connection.error_code:
				"INVALID_NAME":
					return "Choose a valid display name and try again."
				"ROOM_NOT_FOUND":
					return "Invite code not found. Check it and try again."
				"ROOM_FULL", "SQUAD_FULL":
					return "This room is full. Try another invite code."
				"MATCH_ALREADY_STARTED":
					return "The match is starting or in progress. Try another invite code."
				"INVALID_MESSAGE":
					if _finding_match_request:
						return "Matchmaking is not available on this server. Use Create Room or Join Room instead."
				"INVALID_ACTION":
					if _finding_match_request:
						return "Could not start matchmaking. Try again."
			return "Could not enter the lobby. Try again."
		Connection.StopReason.REJOIN_FAILED:
			return "Could not rejoin the room. Create a room or use a new invite code."
		Connection.StopReason.MATCHMAKING_LOST:
			return "Connection lost while finding a match. Try again."
		Connection.StopReason.LOST_IN_MATCH:
			return "Connection lost during the match."
		Connection.StopReason.REFUSED:
			return "The server closed the connection. Try again."
		Connection.StopReason.FATAL_ERROR:
			return "The server could not connect you. Reload the game and try again."
	return ""


## Why the playtest link (#417) did not get the player into its lobby, or "" for the usual message.
func _playtest_message() -> String:
	match Connection.stop_reason:
		Connection.StopReason.JOIN_FAILED:
			match Connection.error_code:
				"MATCH_ALREADY_STARTED":
					return "The playtest match has already started. Try again when it ends."
				"ROOM_FULL", "SQUAD_FULL":
					return "The playtest lobby is full."
				"INVALID_MESSAGE":
					return "This server does not have the playtest lobby."
		Connection.StopReason.REJOIN_FAILED:
			if Connection.error_code == "MATCH_ALREADY_STARTED":
				return "The playtest match started while you were reconnecting. Try again when it ends."
			if Connection.error_code in ["ROOM_FULL", "SQUAD_FULL"]:
				return "The playtest lobby is full."
			return "Could not get back into the playtest lobby. Press Join Playtest to try again."
	return ""
