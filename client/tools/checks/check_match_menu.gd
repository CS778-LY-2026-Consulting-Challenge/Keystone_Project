## Checks the in-match Esc menu (#241): opening, keyboard navigation, leave confirmation, input suspension and match-end cleanup.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_match_menu.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const MATCH_SCENE_PATH := "res://match/match.tscn"
const MAP_SIZE := Vector2i(10, 10)

var _checks := 0
var _failures := 0


func _initialize() -> void:
	root.get_node("SoundEffects").set_muted(true)
	await _check_open_resume_and_confirm_leave()
	await _check_knockout_spectate_and_finish()
	if _failures == 0:
		print("All %d match menu checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_open_resume_and_confirm_leave() -> void:
	var view := await _start_match(1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Rival"},
	])
	var menu: CanvasLayer = view._match_menu
	var input_handler: Node = view._input_handler
	var leave_count := [0]
	menu.leave_requested.connect(func() -> void: leave_count[0] += 1)

	await process_frame
	_check(not menu.visible and not menu.is_open(), "initial: match menu starts closed")
	_check(input_handler._in_match, "initial: input handler active after match start")

	# Simulate a held direction so we verify opening the menu clears it immediately.
	input_handler._held_keys[KEY_W] = "up"
	input_handler._heartbeat.start()

	# Esc opens the menu, suspends match input and focuses Resume.
	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	_check(menu.visible and menu.is_open() and not menu.is_confirming_leave(), "esc: opens match menu")
	_check(menu._menu_page.visible and not menu._confirm_page.visible, "esc: shows menu page, hides confirm page")
	_check(not input_handler._in_match and input_handler._held_keys.is_empty() and input_handler._heartbeat.is_stopped(),
		"esc: suspends input handler and clears held keys")
	_check(menu._resume_button.has_focus(), "esc: focuses Resume by default")

	# In-flight Space key must not accidentally click the focused button.
	root.push_input(_key_event(KEY_SPACE, true))
	root.push_input(_key_event(KEY_SPACE, false))
	await process_frame
	_check(menu.is_open() and not menu.is_confirming_leave() and leave_count[0] == 0,
		"open menu: Space does not trigger focused button")

	# Enter on Resume closes the menu and re-enables match input.
	root.push_input(_key_event(KEY_ENTER, true))
	root.push_input(_key_event(KEY_ENTER, false))
	await process_frame
	await process_frame
	_check(not menu.is_open() and input_handler._in_match, "enter on resume: closes menu and resumes input")

	# Esc again opens and closes cleanly.
	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	_check(menu.is_open() and menu._resume_button.has_focus(), "reopen: opens and focuses Resume")
	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	await process_frame
	_check(not menu.visible and not menu.is_open(), "second esc: closes match menu")
	_check(input_handler._in_match, "second esc: resumes input handler while alive")

	# Resume button click closes the menu and resumes input.
	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	menu._resume_button.pressed.emit()
	await process_frame
	await process_frame
	_check(not menu.is_open() and input_handler._in_match, "resume button: closes menu and resumes input")

	# Movement keys (S / W / Down / Up) + Enter navigate the menu and enter Leave confirmation.
	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	root.push_input(_key_event(KEY_S, true))
	await process_frame
	_check(menu._leave_button.has_focus(), "menu nav: S moves focus to Leave match")
	root.push_input(_key_event(KEY_UP, true))
	await process_frame
	_check(menu._resume_button.has_focus(), "menu nav: Up arrow moves focus back to Resume")
	root.push_input(_key_event(KEY_DOWN, true))
	await process_frame
	_check(menu._leave_button.has_focus(), "menu nav: Down arrow moves focus to Leave match")

	# The volume sits above Resume: Down from Leave match wraps round to it, left and right turn it, and Enter there
	# presses nothing. None of these keys reach the match.
	var sound := root.get_node("SoundEffects")
	var slider: HSlider = menu._volume.slider
	sound.set_volume(0.5)
	root.push_input(_key_event(KEY_DOWN, true))
	await process_frame
	_check(slider.has_focus(), "menu nav: Down from Leave match wraps round to the volume")
	root.push_input(_key_event(KEY_A, true))
	await process_frame
	_check(is_equal_approx(sound.get_volume(), 0.45) and not sound.is_muted(),
		"menu volume: A turns the volume down, and unmutes")
	root.push_input(_key_event(KEY_RIGHT, true))
	root.push_input(_key_event(KEY_RIGHT, true))
	await process_frame
	_check(is_equal_approx(sound.get_volume(), 0.55), "menu volume: Right turns the volume up")
	root.push_input(_key_event(KEY_ENTER, true))
	root.push_input(_key_event(KEY_ENTER, false))
	await process_frame
	_check(menu.is_open() and not menu.is_confirming_leave() and slider.has_focus() and leave_count[0] == 0,
		"menu volume: Enter on the volume presses nothing")
	_check(not input_handler._in_match and input_handler._held_keys.is_empty(), "menu volume: the keys stay in the menu")
	sound.set_muted(true)
	root.push_input(_key_event(KEY_S, true))
	await process_frame
	_check(menu._resume_button.has_focus(), "menu nav: S from the volume reaches Resume")
	root.push_input(_key_event(KEY_S, true))
	await process_frame
	_check(menu._leave_button.has_focus(), "menu nav: S from Resume reaches Leave match")
	root.push_input(_key_event(KEY_ENTER, true))
	root.push_input(_key_event(KEY_ENTER, false))
	await process_frame
	_check(menu.is_open() and menu.is_confirming_leave(), "enter on leave: enters confirmation step")
	_check(not menu._menu_page.visible and menu._confirm_page.visible, "enter on leave: swaps to confirmation page")
	_check(menu._confirm_body.text == "You will not be able to rejoin this match.",
		"confirm: warns player cannot rejoin")
	_check(menu._cancel_button.has_focus(), "confirm: focuses Cancel as safe default")
	_check(leave_count[0] == 0, "confirm: has not left before confirming")

	# Space on confirmation step does not trigger Cancel or Leave.
	root.push_input(_key_event(KEY_SPACE, true))
	root.push_input(_key_event(KEY_SPACE, false))
	await process_frame
	_check(menu.is_confirming_leave() and leave_count[0] == 0, "confirm: Space does not trigger buttons")

	# Enter on default Cancel returns to the main menu without leaving.
	root.push_input(_key_event(KEY_ENTER, true))
	root.push_input(_key_event(KEY_ENTER, false))
	await process_frame
	_check(menu.is_open() and not menu.is_confirming_leave() and menu._resume_button.has_focus() and leave_count[0] == 0,
		"confirm enter on cancel: returns to menu without leaving")

	# Esc on confirmation also returns to the main menu without leaving.
	menu._leave_button.pressed.emit()
	await process_frame
	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	_check(menu.is_open() and not menu.is_confirming_leave() and menu._menu_page.visible and leave_count[0] == 0,
		"confirm esc: returns to menu without leaving")

	# Movement keys (D / A / Right / Left) + Enter confirm leaving the match and call Connection.leave().
	var connection := root.get_node("Connection")
	connection.status = connection.Status.ONLINE
	connection.stop_reason = connection.StopReason.NONE
	menu._leave_button.pressed.emit()
	await process_frame
	root.push_input(_key_event(KEY_D, true))
	await process_frame
	_check(menu._confirm_leave_button.has_focus(), "confirm nav: D moves focus to Leave match")
	root.push_input(_key_event(KEY_LEFT, true))
	await process_frame
	_check(menu._cancel_button.has_focus(), "confirm nav: Left arrow moves focus back to Cancel")
	root.push_input(_key_event(KEY_RIGHT, true))
	await process_frame
	_check(menu._confirm_leave_button.has_focus(), "confirm nav: Right arrow moves focus to Leave match")
	root.push_input(_key_event(KEY_ENTER, true))
	root.push_input(_key_event(KEY_ENTER, false))
	await process_frame
	await process_frame
	_check(leave_count[0] == 1, "confirm leave via Enter: emits leave_requested")
	_check(connection.status == connection.Status.OFFLINE and connection.stop_reason == connection.StopReason.LEFT,
		"confirm leave: MatchView calls Connection.leave() with StopReason.LEFT")
	_check(not menu.visible and not menu.is_open(), "confirm leave: hides menu")
	_check(not input_handler._in_match and not input_handler._pending_start,
		"confirm leave: does not re-enable input handler")

	view.free()


func _check_knockout_spectate_and_finish() -> void:
	var view := await _start_match(1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Rival1"},
		{"playerId": 3, "squadId": 3, "displayName": "Rival2"},
	])
	var menu: CanvasLayer = view._match_menu
	var input_handler: Node = view._input_handler
	var spectate: Button = view._results.get_node("%Spectate")
	await process_frame

	# Knockout arriving while the menu is open must keep input stopped after closing the menu.
	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	_check(menu.is_open(), "mid-menu knockout: menu opens while alive")
	_apply(view, 1, [
		_player(1, 1, 1, 1, 0, {"cause": "collapse", "tick": 1}),
		_player(2, 2, 7, 7, 3),
		_player(3, 3, 8, 8, 3),
	])
	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	await process_frame
	_check(not menu.is_open() and not input_handler._in_match and not input_handler._pending_start,
		"mid-menu knockout: closing menu does not resume match input")

	spectate.button_pressed = true
	view._process(0.016)
	_check(view._camera_player_id == 2, "spectate: starts watching Rival1")

	# Esc works while spectating, blocks A/D spectator cycling, and closing keeps input stopped.
	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	_check(menu.is_open(), "spectate: Esc opens match menu")
	view._input(_key_event(KEY_D, true))
	view._process(0.016)
	_check(view._camera_player_id == 2, "spectate: D does not cycle target while menu is open")

	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	await process_frame
	_check(not menu.is_open(), "spectate: second Esc closes menu")
	_check(not input_handler._in_match and not input_handler._pending_start,
		"spectate: closing menu after knockout does not resume match input")
	view._input(_key_event(KEY_D, true))
	view._process(0.016)
	_check(view._camera_player_id == 3, "spectate: D cycles target again after closing menu")

	# Opening menu then finishing match auto-closes menu; Esc afterwards stays disabled.
	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	_check(menu.is_open(), "before finish: menu open")
	_apply(view, 2, [
		_player(1, 1, 1, 1, 0, {"cause": "collapse", "tick": 1}),
		_player(2, 2, 7, 7, 3),
		_player(3, 3, 8, 8, 0, {"cause": "collapse", "tick": 2}),
	], {"winnerSquadId": 2, "reason": "last_squad"}, 2, [
		{"squadId": 2, "rank": 1},
		{"squadId": 3, "rank": 2},
		{"squadId": 1, "rank": 3},
	])
	_check(not menu.visible and not menu.is_open(), "match finished: auto-closes open menu")

	root.push_input(_key_event(KEY_ESCAPE, true))
	await process_frame
	_check(not menu.visible and not menu.is_open(), "match finished: Esc no longer opens menu")

	view.free()


func _start_match(you_id: int, roster: Array[Dictionary]) -> Node2D:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.start_match({
		"matchId": "menu-check", "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)},
		"roster": roster,
	}, you_id)
	return view


func _apply(view: Node2D, tick: int, players: Array, result: Variant = null, squad_rank: int = 0, standings: Array = []) -> void:
	var snapshot := {
		"matchId": "menu-check", "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50,
		"players": players, "bombs": [], "explosions": [], "tileChanges": [],
	}
	if result != null:
		snapshot["result"] = result
	if squad_rank > 0:
		snapshot["squadRank"] = squad_rank
	if not standings.is_empty():
		snapshot["standings"] = standings
	_check(view.apply_snapshot(snapshot), "snapshot %d applied" % tick)


func _player(id: int, squad_id: int, x: int, y: int, hp: int, knockout: Dictionary = {}) -> Dictionary:
	var player := {
		"playerId": id, "squadId": squad_id, "x": x, "y": y,
		"facing": "down", "hp": hp, "invulnerableUntilMs": 0,
	}
	if not knockout.is_empty():
		player["knockout"] = knockout
	return player


func _key_event(keycode: Key, pressed: bool = true) -> InputEventKey:
	var event := InputEventKey.new()
	event.keycode = keycode
	event.physical_keycode = keycode
	event.pressed = pressed
	return event


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: " + what)
