## Checks the lobby's squad board: lobby_state.squads validation, one card per squad, Join buttons and switch_squad
## requests, the characters on the seats, room-wide readiness for Start Match, the Settings window behind the gear,
## and the fallback for servers that send no squads.
## It needs no server: it feeds lobby_state messages to the lobby screen by hand.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_lobby.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const ProtocolV0 = preload("res://network/protocol_v0.gd")
const ConnectionScript = preload("res://network/connection.gd")
const LOBBY_SCENE := preload("res://screens/lobby/pinned_lobby.tscn")

const CompactSquad = preload("res://screens/lobby/compact_squad.gd")

const HOST := 11
const ME := 21
const SQUAD_IDS: Array[int] = [101, 102, 103, 104, 105, 106, 107, 108, 109]

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_check_protocol()
	await _check_board()
	await _check_playtest()
	await _check_layout()
	await _check_touch_callout()
	await _check_settings()
	if _failures == 0:
		print("All %d lobby checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_protocol() -> void:
	var valid := _state(_five_players(), SQUAD_IDS[1])
	_check(ProtocolV0.decode_fields(valid, Vector2i.ZERO), "protocol: lobby_state with squads is valid")
	_check(valid.squads[0].squadId is int and valid.squads[0].members[0].playerId is int,
		"protocol: squad and player IDs become integers")
	var without := _state(_five_players(), SQUAD_IDS[1])
	without.erase("squads")
	_check(ProtocolV0.decode_fields(without, Vector2i.ZERO), "protocol: lobby_state without squads is still valid")
	var playtest_joined := {"type": "joined", "requestId": 1, "roomId": "room", "inviteCode": "PT1234",
		"inviteUrl": "https://example.test/?room=playtest", "playerId": ME, "squadId": SQUAD_IDS[0],
		"tickRateHz": 20, "playtest": true}
	_check(ProtocolV0.decode_fields(playtest_joined, Vector2i.ZERO), "protocol: joined with playtest flag is valid")
	var playtest_state := _state(_five_players(), SQUAD_IDS[1])
	playtest_state.hostPlayerId = null
	playtest_state.playtest = true
	_check(ProtocolV0.decode_fields(playtest_state, Vector2i.ZERO), "protocol: playtest lobby_state with null host is valid")
	_check(ConnectionScript.parse_room_from_query("?room=playtest") == "playtest"
		and ConnectionScript.parse_room_from_query("?foo=1&room=PLAYTEST") == "playtest"
		and ConnectionScript.parse_room_from_query("?room=other").is_empty()
		and ConnectionScript.parse_room_from_query("?invite=ABC123").is_empty(),
		"protocol: parse_room_from_query recognizes only ?room=playtest")
	var bad_cases := {
		"squads is not an array": {"squads": {}},
		"squadId 0": {"squads": [{"squadId": 0, "members": []}]},
		"members missing": {"squads": [{"squadId": 5}]},
		"member without ready": {"squads": [{"squadId": 5, "members": [{"playerId": 1, "displayName": "A"}]}]},
		"hostPlayerId 0": {"hostPlayerId": 0},
		"playtest is not a bool": {"playtest": "yes"},
	}
	for label: String in bad_cases:
		var bad := _state(_five_players(), SQUAD_IDS[1])
		bad.merge(bad_cases[label], true)
		_check(not ProtocolV0.decode_fields(bad, Vector2i.ZERO), "protocol: rejects %s" % label)


func _check_board() -> void:
	var lobby: LobbyScreen = LOBBY_SCENE.instantiate()
	root.add_child(lobby)
	await process_frame
	lobby.open("ABC123", "https://example.test/?invite=ABC123")
	var requests: Array[int] = []
	lobby.switch_requested.connect(func(squad_id: int) -> void: requests.append(squad_id))
	var grid: GridContainer = lobby.get_node("%SquadGrid")
	var start: Button = lobby.get_node("%StartMatch")
	var status: Label = lobby.get_node("%Status")

	# I am a guest in squad 2. Squad 1 is full, squads 2 and 3 have free seats, the rest are empty.
	lobby.apply_state(_state(_five_players(), SQUAD_IDS[1]), ME)
	var own: SquadCard = lobby.get_node("%OwnCard")
	_check(grid.get_child_count() == SQUAD_IDS.size() - 1 and grid.columns == 2, "board: two columns of other squads")
	var cards: Array[CompactSquad] = []
	for card: CompactSquad in grid.get_children():
		cards.append(card)
	_check(own._tag.text == "YOUR SQUAD" and own._title.text == "Squad 2", "board: own squad is marked")
	_check(not own._join.visible, "board: no Join on own squad")
	_check(not cards[0]._join.visible, "board: no Join on a full squad")
	_check(cards[1]._join.visible and not cards[1]._join.disabled, "board: Join on an empty squad")
	_check(cards[1]._title.text == "Squad 3", "board: skipping the pinned squad preserves numbering")
	_check(own._seats[0].you.visible and own._seats[0].name_label.text == "Me", "board: you are marked")
	_check(cards[1]._seats[1].name_label.text == "Open seat" and cards[1]._seats[1].avatar.open,
		"board: free seats say so")
	_check(cards[0]._seats[1].avatar.character == "ninja_blue" and cards[0]._seats[1].name_label.text == "Gabi",
		"board: other squads show each character and name")
	_check(cards[0]._seats[0].avatar.character.is_empty(), "board: a player without a character shows an empty ring")
	_check(own.theme_type_variation == &"OwnSquadCard" and own._seats[0].avatar.ring == "yellow",
		"board: your squad and your ring are yellow")
	_check(not start.visible, "board: a guest has no Start Match")
	var readiness: Label = lobby.get_node("%Readiness")
	_check(readiness.text == "5 / 5 ready   ·   Host: Host", "board: a guest sees the remote host")

	cards[1]._join.pressed.emit()
	_check(requests == [SQUAD_IDS[2]], "board: Join asks to switch to that squad")
	lobby.handle_switch_rejected()
	_check(status.text == LobbyScreen.SWITCH_ERROR_TEXT, "board: a full squad shows a message")
	lobby.apply_state(_state(_five_players(), SQUAD_IDS[1], 10_000), ME)
	_check(status.text.is_empty(), "board: a countdown clears the switch message")
	lobby.apply_state(_state(_five_players(), SQUAD_IDS[1], 0), ME)
	_check(cards[1]._join.disabled and cards[5]._join.disabled, "board: Join is disabled while the match starts")

	# A new lobby state moves the name and YOU badge together, even when the old seat is reused.
	var switched := _five_players()
	switched[2].members.append(switched[1].members.pop_front())
	lobby.apply_state(_state(switched, SQUAD_IDS[2]), ME)
	_check(own._seats[0].name_label.text == "Me" and own._seats[0].you.visible,
		"board: your name follows you to the new squad")
	_check(cards[1]._join.visible and cards[1]._seats[0].name_label.text == "Wanwan" and not cards[1]._seats[0].you.visible,
		"board: the previous seat shows its new occupant")
	_check(cards[1]._seats[1].name_label.tooltip_text.is_empty(), "board: a free seat clears the previous name")

	# The host can start only when everyone in the room is ready, not just their own squad.
	lobby.apply_state(_state(_five_players(), SQUAD_IDS[0]), HOST)
	_check(start.visible and not start.disabled, "host: Start Match enabled when the room is ready")
	var waiting := _five_players()
	waiting[1].members[1].ready = false
	lobby.apply_state(_state(waiting, SQUAD_IDS[0]), HOST)
	_check(start.disabled, "host: Start Match waits for a player in another squad")

	_check(readiness.text == "4 / 5 ready   ·   Waiting for Wanwan (Squad 2)",
		"host: identifies an unready member outside the pinned squad")
	var loading_seat = cards[0]._seats[1]
	_check(loading_seat.avatar.ring == "orange", "board: marks the loading player")
	lobby.apply_state(_state(_five_players(), SQUAD_IDS[0]), HOST)
	_check(readiness.text == "5 / 5 ready" and loading_seat.avatar.ring == "panel_light" and
		loading_seat.name_label.tooltip_text == "Wanwan", "board: clears the marker when ready")

	# The pinned card stays outside the grid as its size changes.
	var twelve := _five_players()
	for extra in 3:
		twelve.append({"squadId": 200 + extra, "members": []})
	lobby.apply_state(_state(twelve, SQUAD_IDS[1]), ME)
	_check(grid.get_child_count() == 11 and grid.columns == 2, "board: eleven rows for twelve squads")

	# Older servers send only the player's own squad.
	var old := _state(_five_players(), SQUAD_IDS[1])
	old.erase("squads")
	lobby.apply_state(old, ME)
	_check(grid.get_child_count() == 0 and not lobby.get_node("%Others").visible, "older server: the board shows the own squad only")
	_check(own._seats[0].name_label.text == "Me", "older server: own squad members are shown")
	lobby.free()


func _check_playtest() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	root.add_child(viewport)
	var lobby: LobbyScreen = LOBBY_SCENE.instantiate()
	viewport.add_child(lobby)
	await process_frame
	lobby.open("PT1234", "https://example.test/dev/?room=playtest", true)
	var title: Label = lobby.get_node("Margin/Layout/Header/Heading/Title")
	var code_column: Control = lobby.get_node("%Invite/InviteContent/CodeColumn")
	var link_label: Label = lobby.get_node("%InviteLinkRow/LinkLabel")
	var link_edit: LineEdit = lobby.get_node("%InviteLink")
	var countdown: Label = lobby.get_node("%CountdownValue")
	var start: Button = lobby.get_node("%StartMatch")
	var own: SquadCard = lobby.get_node("%OwnCard")
	var readiness: Label = lobby.get_node("%Readiness")
	var grid: GridContainer = lobby.get_node("%SquadGrid")

	var state := _state(_five_players(), SQUAD_IDS[0])
	state.hostPlayerId = null
	state.playtest = true
	lobby.apply_state(state, HOST)
	for i in 3:
		await process_frame
	_check(title.text == LobbyScreen.PLAYTEST_TITLE, "playtest: title says Playtest lobby")
	_check(not code_column.visible, "playtest: invite code column is hidden")
	_check(link_label.text == LobbyScreen.PLAYTEST_LINK_LABEL and link_edit.text == "https://example.test/dev/?room=playtest",
		"playtest: shows playtest link")
	_check(not start.visible and start.disabled, "playtest: Start Match is hidden for all players")
	_check(countdown.text == LobbyScreen.PLAYTEST_WAITING_TEXT, "playtest: footer says waiting for the organisers")
	_check(readiness.text == "5 / 5 ready", "playtest: readiness bar shows no host")
	var any_host := false
	for seat in own._seats:
		any_host = any_host or seat.host.visible
	for card: CompactSquad in grid.get_children():
		for seat in card._seats:
			any_host = any_host or seat.host.visible
	_check(not any_host, "playtest: nobody in the playtest lobby has a HOST badge")
	_check((grid.get_child(1) as CompactSquad)._join.visible and not (grid.get_child(1) as CompactSquad)._join.disabled,
		"playtest: players can still switch squads")
	var footer_rect: Rect2 = lobby.get_node("Margin/Layout/Footer").get_global_rect()
	_check(Rect2(0, 0, 1920, 1080).encloses(footer_rect), "playtest: footer fits inside 1920x1080")
	lobby.show_reconnecting()
	_check(title.text == LobbyScreen.PLAYTEST_TITLE and not code_column.visible
		and countdown.text == LobbyScreen.PLAYTEST_WAITING_TEXT,
		"playtest: reconnecting preserves playtest lobby appearance")

	# Closing and reopening as a regular room restores normal room UI.
	lobby.close()
	lobby.open("ABC123", "https://example.test/dev/?invite=ABC123")
	lobby.apply_state(_state(_five_players(), SQUAD_IDS[0]), HOST)
	_check(title.text == LobbyScreen.ROOM_TITLE and code_column.visible and link_label.text == LobbyScreen.INVITE_LINK_LABEL
		and start.visible and countdown.text == LobbyScreen.WAITING_TEXT,
		"playtest: normal room restores title, invite code, Start Match and Waiting")
	viewport.free()


## Check long names, the pinned squad and the scrolling list at the design resolution.
func _check_layout() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	root.add_child(viewport)
	var lobby: LobbyScreen = LOBBY_SCENE.instantiate()
	viewport.add_child(lobby)
	await process_frame
	lobby.open("ABC123", "https://example.test/?invite=ABC123")
	var squads := _five_players()
	squads[1].members[0] = _member(ME, "W".repeat(24), "knight")
	var state := _state(squads, SQUAD_IDS[1])
	state.hostPlayerId = ME
	lobby.apply_state(state, ME)
	for i in 3:
		await process_frame
	var scroll: ScrollContainer = lobby.get_node("Margin/Layout/Squads")
	_check(scroll.get_v_scroll_bar().visible, "layout: only the list of other squads scrolls")
	var card: SquadCard = lobby.get_node("%OwnCard")
	var widths: Array = card._seats.map(func(seat: Control) -> float: return seat.size.x)
	_check(card._seats[0].host.visible and card._seats[0].you.visible, "layout: the host who is you shows both badges")
	_check(widths.max() - widths.min() <= 1.0, "layout: the seats on a card stay the same width (%s)" % [widths])
	var gear: Rect2 = lobby.get_node("%Settings").get_global_rect()
	var invite: Rect2 = lobby.get_node("%Invite").get_global_rect()
	_check(Rect2(0, 0, 1920, 1080).encloses(gear) and invite.end.x <= gear.position.x,
		"layout: the settings gear is on screen, beside the invite card")

	var full_squads := []
	for index in 33:
		var members := []
		for seat in 3:
			var player_id := index * 3 + seat + 1
			members.append(_member(player_id, "W".repeat(22) + ("%02d" % player_id), "knight"))
		full_squads.append({"squadId": 101 + index, "members": members})
	var full := _state(full_squads, 133)
	_check(ProtocolV0.decode_fields(full, Vector2i.ZERO), "protocol: accepts all 99 seats")
	lobby.apply_state(full, 99)
	for frame in 3:
		await process_frame
	var grid: GridContainer = lobby.get_node("%SquadGrid")
	_check(grid.get_child_count() == 32 and grid.columns == 2, "layout: 32 other squads in two columns")
	_check(lobby.get_node("%SeatCount").text == "99 / 99", "layout: full seat count")
	for index in full_squads.size():
		var squad_card = card if index == 32 else grid.get_child(index)
		for seat_index in 3:
			var label: Label = squad_card._seats[seat_index].name_label
			var expected: String = full_squads[index].members[seat_index].displayName
			_check(label.visible and label.text == expected and label.tooltip_text == expected,
				"board: squad %d seat %d shows its own full display name" % [index + 1, seat_index + 1])
	_check(card._seats[2].you.visible and card._title.text == "Squad 33",
		"layout: the last player sees their squad at the top")
	_check(scroll.get_global_rect().encloses(grid.get_child(5).get_global_rect()),
		"layout: three complete rows fit above the footer")
	var pinned := card.get_global_rect()
	scroll.scroll_vertical = 1000
	await process_frame
	var position := scroll.scroll_vertical
	lobby.apply_state(full, 99)
	await process_frame
	_check(position > 0 and scroll.scroll_vertical == position, "layout: lobby updates preserve manual scrolling")
	_check(card.get_global_rect() == pinned and pinned.end.y <= scroll.global_position.y, "layout: own squad stays pinned")
	viewport.free()


## Touch tap and long-press reveal truncated lobby names and the readiness summary in full (#449).
func _check_touch_callout() -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	root.add_child(viewport)
	var lobby: LobbyScreen = LOBBY_SCENE.instantiate()
	viewport.add_child(lobby)
	await process_frame
	lobby.open("ABC123", "https://example.test/?invite=ABC123")

	var squads := _five_players()
	squads[0].members[0] = _member(HOST, "WWWWWWWWWWWWWWWWWWWWWWWW", "knight")
	squads[0].members[1] = _member(12, "WWWWWWWWWWWWWWWWWWWW (2)", "ninja_blue")
	squads[0].members[1].ready = false
	lobby.apply_state(_state(squads, SQUAD_IDS[1]), ME)
	for i in 3:
		await process_frame

	var callout: PanelContainer = lobby.get_node("NameCallout")
	var callout_label: Label = callout.get_node("Text")
	var grid: GridContainer = lobby.get_node("%SquadGrid")
	var scroll: ScrollContainer = lobby.get_node("Margin/Layout/Squads")
	var squad1: CompactSquad = grid.get_child(0)
	var squad3: CompactSquad = grid.get_child(1)
	var seat2_rect: Rect2 = squad1._seats[1].name_label.get_global_rect()
	var seat2_pos := seat2_rect.get_center()

	_check(not callout.visible, "touch callout: hidden initially")

	# Touch tap followed immediately by emulated mouse button must show once and not double-toggle.
	_push_touch(viewport, seat2_pos, true)
	_push_mouse_button(viewport, seat2_pos, true)
	_push_touch(viewport, seat2_pos, false)
	_push_mouse_button(viewport, seat2_pos, false)
	await process_frame
	_check(callout.visible and callout_label.text == "WWWWWWWWWWWWWWWWWWWW (2) (Still loading)",
		"touch callout: tap shows full truncated duplicate name and loading status")
	var bounds := Rect2(0, 0, 1920, 1080)
	var callout_rect := callout.get_global_rect()
	_check(bounds.encloses(callout_rect) and callout_rect.end.y <= squad1._seats[1].get_global_rect().position.y,
		"touch callout: stays inside viewport above the tapped seat")

	# Live lobby_state update clears '(Still loading)' while keeping the callout visible.
	var ready_squads := _five_players()
	ready_squads[0].members[0] = _member(HOST, "WWWWWWWWWWWWWWWWWWWWWWWW", "knight")
	ready_squads[0].members[1] = _member(12, "WWWWWWWWWWWWWWWWWWWW (2)", "ninja_blue")
	lobby.apply_state(_state(ready_squads, SQUAD_IDS[1]), ME)
	await process_frame
	_check(callout.visible and callout_label.text == "WWWWWWWWWWWWWWWWWWWW (2)",
		"touch callout: live state update refreshes callout text")

	# Tapping the same seat again toggles the callout off.
	_push_touch(viewport, seat2_pos, true)
	_push_touch(viewport, seat2_pos, false)
	await process_frame
	_check(not callout.visible, "touch callout: second tap on same seat toggles off")

	# Touch drag (scroll gesture) must NOT trigger the callout.
	_push_touch(viewport, seat2_pos, true)
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = seat2_pos + Vector2(0, -40)
	viewport.push_input(drag)
	_push_touch(viewport, seat2_pos + Vector2(0, -40), false)
	await process_frame
	_check(not callout.visible, "touch callout: touch drag does not trigger callout")

	# Touch tap on an open seat must NOT open a callout.
	var open_pos: Vector2 = squad3._seats[0].get_global_rect().get_center()
	_push_touch(viewport, open_pos, true)
	_push_touch(viewport, open_pos, false)
	await process_frame
	_check(not callout.visible, "touch callout: tapping an open seat keeps callout hidden")

	# Long-press opens the callout while still held and stays open on release.
	var seat1_pos: Vector2 = squad1._seats[0].get_global_rect().get_center()
	_push_touch(viewport, seat1_pos, true)
	await create_timer(0.55).timeout
	_check(callout.visible and callout_label.text == "WWWWWWWWWWWWWWWWWWWWWWWW",
		"touch callout: long-press reveals full name while held")
	_push_touch(viewport, seat1_pos, false)
	await process_frame
	_check(callout.visible, "touch callout: remains visible after releasing long-press")

	# Scrolling dismisses an open callout.
	scroll.scroll_vertical = 80
	await process_frame
	_check(not callout.visible, "touch callout: scrolling dismisses open callout")

	# Tapping the readiness summary reveals the full summary string inside viewport bounds.
	var readiness: Label = lobby.get_node("%Readiness")
	var readiness_pos := readiness.get_global_rect().get_center()
	_push_touch(viewport, readiness_pos, true)
	_push_touch(viewport, readiness_pos, false)
	await process_frame
	_check(callout.visible and callout_label.text == readiness.tooltip_text and bounds.encloses(callout.get_global_rect()),
		"touch callout: tapping readiness summary shows full summary inside screen")

	# Opening Settings dismisses the callout.
	lobby.get_node("%Settings").pressed.emit()
	await process_frame
	_check(not callout.visible, "touch callout: opening Settings dismisses callout")
	lobby.get_node("%SettingsWindow").dismiss()

	# Closing the lobby mid-touch resets touch tracking so future taps still work after reopening.
	_push_touch(viewport, seat2_pos, true)
	lobby.close()
	lobby.open("ABC123", "https://example.test/?invite=ABC123")
	lobby.apply_state(_state(ready_squads, SQUAD_IDS[1]), ME)
	for i in 2:
		await process_frame
	_push_touch(viewport, seat2_pos, true)
	_push_touch(viewport, seat2_pos, false)
	await process_frame
	_check(callout.visible and callout_label.text == "WWWWWWWWWWWWWWWWWWWW (2)",
		"touch callout: closing mid-touch resets active touch state on reopen")
	viewport.free()


func _push_touch(viewport: Viewport, pos: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.index = 0
	event.position = pos
	event.pressed = pressed
	viewport.push_input(event)


func _push_mouse_button(viewport: Viewport, pos: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = pos
	event.pressed = pressed
	viewport.push_input(event)


## The gear opens the same Settings window as the start screen, on Sound, and the lobby keeps the focus off its own
## buttons until the window shuts.
func _check_settings() -> void:
	var lobby: LobbyScreen = LOBBY_SCENE.instantiate()
	root.add_child(lobby)
	await process_frame
	lobby.open("ABC123", "")
	var gear: Button = lobby.get_node("%Settings")
	var settings: Control = lobby.get_node("%SettingsWindow")
	var leave: Button = lobby.get_node("%Leave")
	gear.pressed.emit()
	_check(settings.is_open() and settings.sound_tab.button_pressed and settings.volume_control.is_visible_in_tree(),
		"settings: the gear opens Settings on Sound, with the volume")
	_check(settings.close_button.has_focus() and leave.get_focus_mode_with_override() == Control.FOCUS_NONE,
		"settings: the lobby cannot take the keyboard focus behind Settings")
	lobby.show_reconnecting()
	_check(settings.close_button.has_focus(), "settings: a reconnect leaves the focus in Settings")
	_press(KEY_ESCAPE)
	await create_timer(0.3).timeout
	_check(not settings.visible and gear.has_focus() and leave.get_focus_mode_with_override() != Control.FOCUS_NONE,
		"settings: Esc shuts Settings and the gear takes the focus back")
	gear.pressed.emit()
	lobby.close()
	_check(not settings.visible and leave.get_focus_mode_with_override() != Control.FOCUS_NONE,
		"settings: leaving the lobby shuts Settings")
	lobby.free()


## Squads 1 and 2 hold the five players: the host's squad is full and mine has two. The other seven are empty.
func _five_players() -> Array:
	var squads := []
	for squad_id: int in SQUAD_IDS:
		squads.append({"squadId": squad_id, "members": []})
	squads[0].members = [_member(HOST, "Host"), _member(12, "Gabi", "ninja_blue"), _member(13, "Junxi")]
	squads[1].members = [_member(ME, "Me"), _member(22, "Wanwan")]
	return squads


func _member(player_id: int, display_name: String, character := "") -> Dictionary:
	var member := {"playerId": player_id, "displayName": display_name, "ready": true}
	if not character.is_empty():
		member.character = character
	return member


func _state(squads: Array, own_squad_id: int, countdown_ms: Variant = null) -> Dictionary:
	var own: Array = []
	var seats := 0
	for squad: Dictionary in squads:
		seats += squad.members.size()
		if squad.squadId == own_squad_id:
			own = squad.members
	return {"type": "lobby_state", "roomId": "room", "phase": "lobby", "seatCount": seats, "maxSeats": squads.size() * 3,
		"countdownMs": countdown_ms, "hostPlayerId": HOST, "squadId": own_squad_id, "squadMembers": own,
		"squads": squads}


func _press(keycode: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = keycode
		event.physical_keycode = keycode
		event.pressed = pressed
		root.push_input(event)


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: %s" % label)
