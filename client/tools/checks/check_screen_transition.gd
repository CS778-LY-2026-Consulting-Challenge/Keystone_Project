## Checks the screen transition (main/transition/) and how main.gd runs it between screens. It needs no
## server: it sets Connection's status by hand and never opens a socket.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_screen_transition.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const TRANSITION_SCENE_PATH := "res://main/transition/screen_transition.tscn"
## Loaded when the checks start, not preloaded: main.gd uses the Connection autoload, which does not exist yet
## while Godot compiles this script.
const MAIN_SCENE_PATH := "res://main/main.tscn"
## Short enough for quick checks, long enough to see each state.
const FAST_SECONDS := 0.05
## Long enough to press keys during a reveal.
const SLOW_SECONDS := 0.5
const WAIT_SECONDS := 3.0
const MAP_TILES := "........................."


## Counts the key presses that reach the screens, that is, that nothing handled before them.
class KeyProbe extends Node:
	var presses := 0

	func _unhandled_input(event: InputEvent) -> void:
		if event is InputEventKey and event.pressed:
			presses += 1


var _checks := 0
var _failures := 0
var _probe := KeyProbe.new()


func _initialize() -> void:
	root.add_child(_probe)
	await _check_transition()
	await _check_main()
	await _check_opening_taken_over()
	if _failures == 0:
		print("All %d screen transition checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_transition() -> void:
	var transition: CanvasLayer = (load(TRANSITION_SCENE_PATH) as PackedScene).instantiate()
	var states: Dictionary = transition.State
	transition.cover_seconds = FAST_SECONDS
	transition.reveal_seconds = FAST_SECONDS
	transition.loading_delay = 0.2
	root.add_child(transition)
	await process_frame
	var cover: ColorRect = transition.get_node("Cover")
	var loading: Control = transition.get_node("Loading")
	var cancel_row: Control = transition.get_node("Loading/Center/Card/Rows/Actions")
	_check(transition.state == states.COVERED and cover.visible and cover.mouse_filter == Control.MOUSE_FILTER_STOP,
		"opens covered, and the cover takes the clicks")

	var releases := [0]
	transition.input_released.connect(func() -> void: releases[0] += 1)
	transition.reveal_seconds = SLOW_SECONDS
	transition.warm_up()
	transition.finish()
	_check(transition.state == states.COVERED, "finish() during the warm-up waits for it")
	await transition.warmed_up
	_check(transition.state == states.REVEALING and not loading.visible and cover.mouse_filter == Control.MOUSE_FILTER_STOP,
		"then reveals, and the cover still takes the clicks")
	await _press_key(KEY_SPACE)
	_check(transition.state == states.REVEALING and _probe.presses == 0 and releases[0] == 0,
		"revealing: keys do not reach the screen yet")
	_check(await _wait_until(func() -> bool: return transition.state == states.IDLE), "the reveal ends")
	_check(not cover.visible and releases[0] == 1, "idle: the cover is hidden, and input_released says so")
	transition.reveal_seconds = FAST_SECONDS
	await _press_key(KEY_SPACE)
	_check(_probe.presses == 1, "idle: keys reach the screen")

	transition.finish()
	_check(transition.state == states.IDLE, "finish() while idle does nothing")

	transition.begin("Joining room")
	_check(transition.state == states.COVERING and cover.visible, "begin() covers")
	transition.finish()
	_check(transition.state == states.COVERING, "finish() while covering waits for the cover")
	_check(await _wait_until(func() -> bool: return transition.state == states.IDLE),
		"finish() while covering reveals once covered")

	transition.begin("First")
	transition.finish()
	transition.begin("Second")
	await create_timer(FAST_SECONDS * 4).timeout
	_check(transition.state == states.COVERED, "a later begin() cancels an earlier finish()")
	await _press_key(KEY_SPACE)
	await _press_key(KEY_ENTER)
	_check(_probe.presses == 1, "covered: keys do not reach the screen underneath")

	_check(await _wait_until(func() -> bool: return loading.visible), "a long hold shows the loading screen")
	var message: Label = transition.get_node("Loading/Center/Card/Rows/Top/Message")
	var tip: Label = transition.get_node("Loading/Center/Card/Rows/Tip/TipText")
	_check(message.text.begins_with("Second") and not tip.text.is_empty(), "the loading card says what it waits for, with a tip")
	_check(not cancel_row.visible, "no Cancel unless the wait can be cancelled")

	var cancels := [0]
	transition.cancel_requested.connect(func() -> void: cancels[0] += 1)
	await _press_cancel()
	_check(cancels[0] == 0, "Esc does nothing during a wait that cannot be cancelled")
	transition.begin("Joining room", "", true)
	_check(cancel_row.visible, "a cancellable wait shows Cancel")
	await _press_cancel()
	await _press_cancel()
	_check(cancels[0] == 1, "Esc cancels a cancellable wait, once")

	transition.finish()
	_check(transition.state == states.REVEALING and not loading.visible, "the reveal takes the loading screen down")
	transition.begin("Back again")
	_check(transition.state == states.COVERED and cover.visible and cover.mouse_filter == Control.MOUSE_FILTER_STOP,
		"begin() during a reveal covers at once")
	transition.finish()
	_check(await _wait_until(func() -> bool: return transition.state == states.IDLE), "and reveals again")
	transition.free()


func _check_main() -> void:
	var connection: Node = root.get_node("Connection")
	connection.set_process(false)
	var statuses: Dictionary = connection.Status
	var reasons: Dictionary = connection.StopReason
	var main: Node = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(main)
	await process_frame
	var transition: CanvasLayer = main._transition
	var states: Dictionary = transition.State
	var idle := func() -> bool: return transition.state == states.IDLE
	transition.cover_seconds = FAST_SECONDS
	transition.reveal_seconds = FAST_SECONDS
	_check(transition.state == states.COVERED and main._home.visible, "main: the game opens covered over the start screen")
	_check(await _wait_until(idle), "main: the start screen is revealed after the warm-up")

	connection._set_status(statuses.CONNECTING)
	_check(transition.state == states.COVERING and transition._cancellable, "main: connecting covers, with Cancel")
	transition.cancel_requested.emit()
	_check(connection.status == statuses.OFFLINE and main._home.visible, "main: Cancel leaves and shows the start screen")
	_check(await _wait_until(idle), "main: then reveals it")

	connection._set_status(statuses.CONNECTING)
	_check(await _wait_until(func() -> bool: return transition._loading.visible), "main: a slow join shows the loading screen")
	connection.error_code = "ROOM_NOT_FOUND"
	connection._stop(reasons.JOIN_FAILED)
	_check(main._home.visible and not transition._cancellable, "main: a failed join shows the start screen, with nothing to cancel")
	_check(await _wait_until(idle), "main: and reveals it")

	connection._set_status(statuses.CONNECTING)
	connection._set_status(statuses.ONLINE)
	connection.room_joined.emit()
	_check(main._lobby.visible and not main._home.visible, "main: joining swaps to the lobby straight away")
	_check(await _wait_until(idle), "main: and reveals the lobby")
	connection.room_joined.emit()
	_check(transition.state == states.IDLE and main._lobby.visible, "main: rejoining the room in the lobby runs no transition")

	var start := {
		"type": "match_start", "matchId": "pending", "tick": 1,
		"map": {"width": 5, "height": 5},
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "Player"}],
	}
	connection.player_id = 1
	connection._on_match_start(start)
	main._on_message_received(start)
	await create_timer(FAST_SECONDS * 4).timeout
	_check(transition.state == states.COVERED and main._match_view == null,
		"main: a match start without the map holds the cover")
	main._on_message_received({
		"type": "snapshot", "matchId": "pending", "tick": 1, "mapBaseTick": 1, "ackSeq": 0,
		"players": [{"playerId": 1, "squadId": 1, "x": 2, "y": 2, "facing": "down"}],
		"fullTiles": MAP_TILES,
	})
	_check(main._match_view != null and not main._lobby.visible, "main: the full map opens the match")
	_check(main.get_child(main.get_child_count() - 1) == transition,
		"main: the transition stays the last child, so it hears keys before the match view")
	_check(await _wait_until(idle), "main: and reveals it")

	connection.room_joined.emit()
	_check(main._match_view == null and main._lobby.visible, "main: play again swaps to the new lobby straight away")
	_check(await _wait_until(idle), "main: and reveals it")

	main._show_match({
		"matchId": "with-map", "tick": 0,
		"map": {"width": 5, "height": 5, "tiles": MAP_TILES},
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "Player"}],
	})
	_check(transition.state == states.COVERING, "main: a match start with the map covers")
	await _press_key(KEY_ESCAPE)
	_check(not main._match_view._match_menu.is_open(), "main: Esc during the cover does not open the match menu")
	_check(await _wait_until(idle), "main: and reveals the match")

	# Hold D as the match loads and let go under the cover, then hold Left through the reveal.
	transition.reveal_seconds = SLOW_SECONDS
	await _set_key(KEY_D, true)
	main._show_match({
		"matchId": "held-keys", "tick": 0,
		"map": {"width": 5, "height": 5, "tiles": MAP_TILES},
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "Player"}],
	})
	var input_handler: Node = main._match_view._input_handler
	await process_frame
	_check(not input_handler._in_match, "main: the match does not read the keys under the cover")
	await _set_key(KEY_D, false)
	_check(await _wait_until(func() -> bool: return transition.state == states.REVEALING), "main: the reveal starts")
	await _set_key(KEY_LEFT, true)
	await _press_key(KEY_ESCAPE)
	_check(transition.state == states.REVEALING and not main._match_view._match_menu.is_open(),
		"main: Esc during the reveal does not open the match menu")
	_check(await _wait_until(idle) and input_handler._in_match, "main: the match reads the keys once the reveal ends")
	_check(input_handler._current_move() == "left",
		"main: a key let go under the cover does not stay held, and one held through it counts")
	await _set_key(KEY_LEFT, false)
	_check(input_handler._current_move() == "none", "main: then letting go stops the player")
	transition.reveal_seconds = FAST_SECONDS

	# Play again on a closed socket: leave, then create a new room straight away.
	connection._stop(reasons.LEFT)
	connection._set_status(statuses.CONNECTING)
	await create_timer(FAST_SECONDS * 4).timeout
	_check(transition.state == states.COVERED and transition._cancellable,
		"main: play again on a closed socket holds the cover while it connects")
	connection._set_status(statuses.ONLINE)
	connection.room_joined.emit()
	_check(main._lobby.visible and await _wait_until(idle), "main: then reveals the new lobby")

	connection._stop(reasons.LEFT)
	_check(main._home.visible and not main._lobby.visible, "main: leaving the lobby swaps to the start screen straight away")
	_check(await _wait_until(idle), "main: and reveals it")
	main.free()
	await process_frame


func _check_opening_taken_over() -> void:
	var connection: Node = root.get_node("Connection")
	var statuses: Dictionary = connection.Status
	var main: Node = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(main)
	await process_frame
	var transition: CanvasLayer = main._transition
	var states: Dictionary = transition.State
	transition.cover_seconds = FAST_SECONDS
	transition.reveal_seconds = FAST_SECONDS
	_check(transition._warming_up, "opening: still warming up")
	connection._set_status(statuses.CONNECTING)
	await transition.warmed_up
	await create_timer(FAST_SECONDS * 4).timeout
	_check(transition.state == states.COVERED and transition._cancellable,
		"opening: connecting during the warm-up keeps the cover and its Cancel")
	connection._stop(connection.StopReason.LEFT)
	_check(await _wait_until(func() -> bool: return transition.state == states.IDLE) and main._home.visible,
		"opening: leaving then reveals the start screen")
	main.free()
	await process_frame


## Presses and releases a key, and waits until the game has handled both.
func _press_key(keycode: Key) -> void:
	await _set_key(keycode, true)
	await _set_key(keycode, false)


## Presses or lets go of a key, and waits until the game has handled it.
func _set_key(keycode: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = pressed
	Input.parse_input_event(event)
	await process_frame


## Presses and releases Esc as the ui_cancel action, and waits until the game has handled both.
func _press_cancel() -> void:
	for pressed in [true, false]:
		var event := InputEventAction.new()
		event.action = &"ui_cancel"
		event.pressed = pressed
		Input.parse_input_event(event)
		await process_frame


func _wait_until(condition: Callable) -> bool:
	var deadline := Time.get_ticks_msec() + int(WAIT_SECONDS * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if condition.call():
			return true
		await process_frame
	return condition.call()


func _check(passed: bool, description: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: %s" % description)
