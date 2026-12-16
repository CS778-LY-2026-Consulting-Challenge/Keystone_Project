## Checks knockout notices, spectating, squad results and ranked snapshot decoding (#109).
## Run from the repo root:
##   godot --headless --path client --script res://tools/checks/check_results.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const ProtocolV0 = preload("res://network/protocol_v0.gd")
const PlayerCard = preload("res://screens/results/spectator_player_card.gd")
const SnapshotCodec = preload("res://network/snapshot_codec.gd")
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(10, 10)

var _checks := 0
var _failures := 0


func _initialize() -> void:
	await _check_knockout_causes_and_spectate()
	await _check_survivor_spectate_and_optional_rank()
	await _check_time_limit_placements()
	await _check_long_standings_wrap_and_space_safety()
	await _check_ghost_actions()
	await _check_disabled_ghosts_keep_knockout_reason()
	await _check_ghost_cutoff_countdown()
	await _check_final_warning_with_ghost_menu_open()
	await _check_final_warning_without_becoming_a_ghost()
	await _check_play_again_connection_reuse()
	await _check_duplicate_name_spectator_tracking()
	await _check_distant_survivor_after_aoi_result()
	_check_protocol_v0_results()
	_check_ghost_protocol()
	_check_binary_codec()
	if _failures == 0:
		print("All %d results checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_knockout_causes_and_spectate() -> void:
	var view := await _start_match(1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me", "character": "samurai"},
		{"playerId": 2, "squadId": 1, "displayName": "Mate1"},
		{"playerId": 3, "squadId": 1, "displayName": "Mate2"},
		{"playerId": 4, "squadId": 2, "displayName": "Rival1"},
		{"playerId": 5, "squadId": 3, "displayName": "Rival2", "character": "egg_boy"},
	])
	var results: CanvasLayer = view._results
	var focus = view._spectator_focus
	var minimap = view._map_overlay
	var screen: Control = results._screen
	var dock: Control = results.get_node("%Dock")
	var knockout_dock: Control = results.get_node("KnockoutDock")
	var result_title: Label = results._screen.get_node("%ResultTitle")
	var rank: Label = results._screen.get_node("%Rank")
	var your_squad: Label = results._screen.get_node("%YourSquad")
	var summary: Label = results._screen.get_node("%Summary")
	var result_cause: Label = results._screen.get_node("%ResultCause")
	var standings_panel: PanelContainer = results._screen.get_node("%StandingsPanel")
	var standings_list: VBoxContainer = results._screen.get_node("%Standings")
	var result_play_again: Button = results._screen.get_node("%ResultPlayAgain")
	var result_spectate: Button = results._screen.get_node("%ResultSpectate")
	var player_card: Control = results._spectator_card
	var player_name: Label = player_card.get_node("%PlayerName")
	var view_mode: Label = player_card.get_node("%ViewMode")
	var prev_target: Button = player_card.get_node("%Previous")
	var next_target: Button = player_card.get_node("%Next")
	var cause: Label = results.get_node("%Cause")
	var player_picker: Control = results._spectator_picker
	var players_toggle: Button = player_picker.get_node("%PlayersToggle")
	var player_list: ItemList = player_picker.get_node("%SpectatorPlayers")
	var search: LineEdit = player_picker.get_node("%Search")
	var play_again: Button = results.get_node("%PlayAgain")
	var spectate: Button = results.get_node("%Spectate")
	var leave_match: Button = knockout_dock.get_node("%LeaveMatch")

	_apply(view, 1, [
		_player(1, 1, 1, 1, 3),
		_player(2, 1, 2, 2, 3),
		_player(3, 1, 3, 3, 3),
		_player(4, 2, 2, 2, 3),
		_player(5, 3, 7, 7, 3),
	])
	_check(not results.visible and not players_toggle.is_visible_in_tree(), "active match: spectator picker hidden")
	_check(not focus.visible and minimap._spectator_tile == minimap.NO_SPECTATOR_TILE,
		"spectator marker: hidden throughout living play")

	# Knocked out by another player's bomb: the bottom dock shows the knockout actions.
	_apply(view, 2, [
		_player(1, 1, 1, 1, 0, {"cause": "bomb", "tick": 2, "bombId": 1, "ownerPlayerId": 4, "ownerSquadId": 2}),
		_player(2, 1, 2, 2, 3),
		_player(3, 1, 3, 3, 3),
		_player(4, 2, 2, 2, 3),
		_player(5, 3, 7, 7, 3),
	])
	_check(results.visible and knockout_dock.visible and not dock.visible and not screen.visible,
		"knockout: only the knockout dock is shown")
	_check(knockout_dock.get_node("%Title").text == "Knocked out", "knockout: title")
	var knockout_cause: Label = knockout_dock.get_node("%Cause")
	_check(knockout_cause.is_visible_in_tree() and knockout_cause.text == "Rival1 knocked you out with a bomb.",
		"knockout: bomb attacker cause")
	var knockout_spectate: Button = knockout_dock.get_node("%Spectate")
	_check(knockout_dock.get_node("%PlayAgain").is_visible_in_tree() and knockout_spectate.is_visible_in_tree(),
		"knockout: Play again and Spectate visible")
	_check(leave_match.is_visible_in_tree() and leave_match.text == "Leave match", "knockout: Leave match visible")
	var leave_requests: Array[int] = []
	results.leave_requested.connect(func() -> void: leave_requests.append(1))
	leave_match.pressed.emit()
	_check(leave_requests.size() == 1, "knockout: Leave match emits one leave request")
	view._match_menu.close()

	# Start with the squad and allow cycling to rivals while squadmates still live.
	knockout_spectate.pressed.emit()
	view._process(0.016)
	_check(dock.visible and not knockout_dock.visible, "spectate: replaces the knockout dock")
	_check(view._camera_player_id == 2, "spectate: starts on first living squadmate")
	_check(focus.visible and focus.global_position == view._player_views[2].global_position
		and minimap._spectator_tile == Vector2i(2, 2), "spectator marker: brackets and minimap focus the default target")
	focus._process(12.0)
	view._process(0.016)
	_check(focus.visible and not focus.is_processing() and focus.global_position == view._player_views[2].global_position
		and minimap._spectator_tile == Vector2i(2, 2), "spectator marker: the settled frame and diamond stay on the target")
	_check(player_name.text == "Mate1", "spectate: shows first squadmate name")
	_check(view_mode.text.ends_with("1 / 4"), "spectate: counter includes every survivor")
	_check(not cause.visible, "spectate: the player card identifies the initial squadmate without a second message")
	_check(prev_target.visible and next_target.visible, "spectate: shows switch buttons when multiple players live")
	await process_frame
	await process_frame
	var viewport := dock.get_viewport_rect()
	var card: Control = dock.get_node("Card")
	var closed_rect := card.get_global_rect()
	_check(closed_rect.position.x >= viewport.position.x and closed_rect.end.x < viewport.get_center().x,
		"spectate: the collapsed dock stays left of the centre of the map")
	_check(closed_rect.end.y <= viewport.end.y and closed_rect.position.y >= viewport.get_center().y,
		"spectate: the collapsed dock stays in the lower half")
	_check(play_again.visible and spectate.visible, "spectate: Play again and Spectate stay visible")
	_check(players_toggle.is_visible_in_tree() and not player_list.visible, "spectate: player list starts collapsed")
	players_toggle.button_pressed = true
	_check(player_list.is_visible_in_tree() and player_list.item_count == 4, "spectate: expandable list includes all survivors")
	await process_frame
	await process_frame
	var expanded_rect := card.get_global_rect()
	_check(expanded_rect.end.x < viewport.get_center().x and expanded_rect.end.y <= viewport.end.y,
		"spectate: opening the player list keeps the whole dock away from the centre")
	_check(player_list.get_item_text(0) == "Mate1" and player_list.get_item_text(2) == "Rival1 — eliminated you",
		"spectate: list uses player names and labels the bomb attacker")
	_check(player_list.get_item_custom_fg_color(0) == results.LOCAL_SQUAD_COLOR
		and player_list.get_item_custom_fg_color(2) == results.KNOCKOUT_ATTACKER_COLOR
		and player_list.get_item_custom_fg_color(3) == results.OTHER_PLAYER_COLOR,
		"spectate: squadmate, attacker and other rivals have distinct colors")
	_check(search.has_focus(), "spectator picker: opening focuses the name search")
	search.text = "  rIvAl2  "
	search.text_changed.emit(search.text)
	_check(player_list.item_count == 1 and player_list.get_item_metadata(0) == 5,
		"spectator picker: ignores case and surrounding spaces and keeps the real player ID")
	_check(player_list.custom_minimum_size.y < 100.0, "spectator picker: a single result shrinks the list")
	_check((player_list.get_item_icon(0) as AtlasTexture).atlas.resource_path.ends_with("/egg_boy.png"),
		"spectator picker: the filtered row keeps the player's chosen portrait")
	view._input(_key_event(KEY_D))
	view._input(_key_event(KEY_LEFT))
	view._process(0.016)
	_check(view._camera_player_id == 2 and player_list.get_selected_items().is_empty(),
		"spectator picker: typing and cursor movement leave the camera on the current player")
	search.text_submitted.emit(search.text)
	view._process(0.016)
	_check(view._camera_player_id == 5 and player_list.is_selected(0),
		"spectator picker: Enter follows and selects the single match")
	search.grab_focus()
	search.text = "Nobody"
	search.text_changed.emit(search.text)
	_check(player_picker.get_node("%NoMatches").visible and not player_list.visible and view._camera_player_id == 5,
		"spectator picker: an empty result keeps the current target")
	view._input(_key_event(KEY_ESCAPE))
	_check(not players_toggle.button_pressed and not search.visible and search.text.is_empty()
		and players_toggle.has_focus() and not view._match_menu.is_open(),
		"spectator picker: Escape closes the search before the match menu")
	players_toggle.button_pressed = true
	_check(player_list.item_count == 4 and player_list.is_selected(3),
		"spectator picker: reopening restores the full list and the current player")
	player_list.item_selected.emit(2)
	view._process(0.016)
	_check(view._camera_player_id == 4 and player_list.is_selected(2), "spectate: picking the attacker jumps directly to them")
	_check(view._player_views[4].visible and not view._player_views[2].visible and focus.visible,
		"spectator marker: selecting an overlapping rival displays that rival on top with fresh brackets")
	_check(cause.text == "View switched.", "spectate: selecting from the list confirms the new target")
	player_list.item_selected.emit(0)
	view._process(0.016)
	_check(view._camera_player_id == 2, "spectate: picking a squadmate jumps back")
	_check(view._player_views[2].visible and not view._player_views[4].visible,
		"spectator marker: priority follows the selected player on the shared tile")

	next_target.pressed.emit()
	view._process(0.016)
	_check(view._camera_player_id == 3 and player_name.text == "Mate2" and view_mode.text.ends_with("2 / 4"),
		"spectate: cycles to second squadmate")
	next_target.pressed.emit()
	view._process(0.016)
	_check(view._camera_player_id == 4 and player_name.text == "Rival1" and view_mode.text.ends_with("3 / 4"),
		"spectate: cycles to a rival with squadmates alive")
	next_target.pressed.emit()
	next_target.pressed.emit()
	view._process(0.016)
	_check(view._camera_player_id == 2 and player_name.text == "Mate1", "spectate: wraps across all survivors")

	# When the watched player is knocked out, prefer the remaining squadmate.
	_apply(view, 3, [
		_player(1, 1, 1, 1, 0, {"cause": "bomb", "tick": 2, "bombId": 1, "ownerPlayerId": 4, "ownerSquadId": 2}),
		_player(2, 1, 2, 2, 0, {"cause": "collapse", "tick": 3}),
		_player(3, 1, 3, 3, 3),
		_player(4, 2, 8, 8, 3),
		_player(5, 3, 7, 7, 3),
	])
	view._process(0.016)
	_check(view._camera_player_id == 3 and player_name.text == "Mate2", "spectate: switches to last living squadmate")
	_check(minimap._spectator_tile == Vector2i(3, 3), "spectator marker: automatic fallback updates the minimap")
	_check(cause.text == "Target out. View switched.",
		"spectate: an automatic switch explains why the old target was replaced")
	_check(view_mode.text.ends_with("1 / 3") and prev_target.visible and next_target.visible,
		"spectate: switch buttons stay available with one squadmate and two rivals")
	_check(player_list.item_count == 3 and player_list.get_item_metadata(0) == 3 and player_list.is_selected(0),
		"spectate: eliminated targets disappear and the fallback is selected")

	# Once all squadmates are eliminated, only the other survivors remain.
	_apply(view, 4, [
		_player(1, 1, 1, 1, 0, {"cause": "bomb", "tick": 2, "bombId": 1, "ownerPlayerId": 4, "ownerSquadId": 2}),
		_player(2, 1, 2, 2, 0, {"cause": "collapse", "tick": 3}),
		_player(3, 1, 3, 3, 0, {"cause": "collapse", "tick": 4}),
		_player(4, 2, 8, 8, 3),
		_player(5, 3, 7, 7, 3),
	])
	view._process(0.016)
	_check(view._camera_player_id == 4 and player_name.text == "Rival1", "spectate: falls back to living rivals after squad wipe")
	_check(view_mode.text.ends_with("1 / 2") and prev_target.visible and next_target.visible,
		"spectate: enables switching across remaining survivors")
	next_target.pressed.emit()
	view._process(0.016)
	_check(view._camera_player_id == 5 and player_name.text == "Rival2" and view_mode.text.ends_with("2 / 2"),
		"spectate: cycles to next remaining survivor")
	prev_target.pressed.emit()
	view._process(0.016)
	_check(view._camera_player_id == 4 and player_name.text == "Rival1",
		"spectate: cycles back to previous remaining survivor")
	# Keyboard move_right / move_left (A / D / Left / Right) also cycles targets while spectating.
	view._input(_key_event(KEY_D))
	view._process(0.016)
	_check(view._camera_player_id == 5 and player_name.text == "Rival2", "spectate: D cycles next")
	_check(cause.text == "View switched.", "spectate: cycling by keyboard confirms the change")
	view._input(_key_event(KEY_A))
	view._process(0.016)
	_check(view._camera_player_id == 4 and player_name.text == "Rival1", "spectate: A cycles prev")
	view._input(_key_event(KEY_RIGHT))
	view._process(0.016)
	_check(view._camera_player_id == 5 and player_name.text == "Rival2", "spectate: Right arrow cycles next")
	view._input(_key_event(KEY_LEFT))
	view._process(0.016)
	_check(view._camera_player_id == 4 and player_name.text == "Rival1", "spectate: Left arrow cycles prev")
	results._transition_timer.start(0.04)
	await results._transition_timer.timeout
	await process_frame
	_check(player_name.text == "Rival1" and view_mode.text.ends_with("1 / 2") and not cause.visible,
		"spectate: the notice expires while the target and survivor count stay visible")

	# Match finishes: switches to dedicated full-screen results screen with rank, squads, member names and cause.
	_apply(view, 5, [
		_player(1, 1, 1, 1, 0, {"cause": "bomb", "tick": 2, "bombId": 1, "ownerPlayerId": 4, "ownerSquadId": 2}),
		_player(2, 1, 2, 2, 0, {"cause": "collapse", "tick": 3}),
		_player(3, 1, 3, 3, 0, {"cause": "collapse", "tick": 4}),
		_player(4, 2, 8, 8, 3),
		_player(5, 3, 7, 7, 0, {"cause": "collapse", "tick": 5}),
	], {"winnerSquadId": 2, "reason": "last_squad"}, 3, [
		{"squadId": 2, "rank": 1},
		{"squadId": 3, "rank": 2},
		{"squadId": 1, "rank": 3},
	])
	_check(not spectate.button_pressed, "results: resets Spectate toggle")
	_check(screen.visible and not dock.visible, "results: shows dedicated full-screen results page")
	_check(screen.get_node("Island").can_process(), "results: the island animates while the results are open")
	_check(result_title.text == "Another squad wins", "results: heading")
	_check(screen.get_node("%PlayerSkin").character == "samurai",
		"results: displays the local player's selected skin after watching an opponent")
	_check(rank.visible and rank.text == "Squad rank #3", "results: displays squad rank")
	_check(your_squad.visible and your_squad.text == "Your squad: Me, Mate1, Mate2", "results: displays your squad members")
	_check(summary.visible and summary.text == "Last squad standing.", "results: displays match end reason")
	_check(result_cause.visible and result_cause.text == "Rival1 knocked you out with a bomb.", "results: keeps knockout cause")
	_check(standings_panel.visible and standings_list.get_child_count() == 3, "results: displays all ranked squads")
	var winner: PanelContainer = standings_list.get_child(0)
	var local_row: PanelContainer = standings_list.get_child(2)
	_check(winner.get_node("%Place").text == "#1" and winner.get_node("%SquadName").text == "Squad 1"
		and winner.get_node("%Members").text == "Rival1", "results: row 1 shows winning squad and member")
	_check(local_row.get_node("%Place").text == "#3" and local_row.get_node("%SquadName").text == "Your squad"
		and local_row.get_node("%Members").text == "Me, Mate1, Mate2", "results: row 3 shows your squad and members")
	var local_portraits: HBoxContainer = local_row.get_node("%RosterPortraits")
	var self_portrait: PanelContainer = local_portraits.get_child(0)
	var old_roster_portrait: PanelContainer = local_portraits.get_child(1)
	_check(local_portraits.get_child_count() == 3 and self_portrait.tooltip_text == "Me"
		and self_portrait.theme_type_variation == &"OwnMemberPortrait"
		and self_portrait.get_node("Portrait").texture == PlayerCard.portrait_for("samurai"),
		"standings: highlights your portrait and uses the local squad member's skin")
	_check(old_roster_portrait.tooltip_text == "Mate1" and old_roster_portrait.theme_type_variation == &"MemberPortrait"
		and old_roster_portrait.get_node("Portrait").texture == PlayerCard.portrait_for(""),
		"standings: a roster from an older server uses the default portrait")
	_check(local_row.theme_type_variation == &"LocalStandingRow" and winner.theme_type_variation == &"WinnerStandingRow"
		and winner.get_node("%Winner").visible and not local_row.get_node("%Winner").visible,
		"results: the actual winner and the local squad have distinct treatments")
	_check(result_play_again.visible and result_spectate.visible, "results: Play again and Spectate visible")

	# Clicking Spectate from the results screen temporarily inspects the board, and toggling off returns to results.
	result_spectate.pressed.emit()
	view._process(0.016)
	_check(dock.visible and not screen.visible and spectate.button_pressed, "results -> spectate: switches to bottom dock")
	_check(not screen.get_node("Island").can_process(), "results: spectating pauses the results scenery")
	_check(player_name.text == "Rival1", "results -> spectate: watches surviving player")
	spectate.button_pressed = false
	_check(screen.visible and not dock.visible, "spectate -> results: returns to dedicated results screen")
	view._process(0.016)
	_check(not focus.visible and minimap._spectator_tile == minimap.NO_SPECTATOR_TILE,
		"spectator marker: closing the view clears both indicators")

	# Collapse and self-bomb causes.
	_check(view._describe_knockout({"cause": "collapse"}) == "The ground collapsed beneath you.", "cause: collapse text")
	_check(view._describe_knockout({"cause": "bomb", "ownerPlayerId": 1}) == "You knocked yourself out with a bomb.", "cause: self bomb text")
	_check(view._describe_knockout({}) == "You ran out of hearts.", "cause: fallback text")
	view.free()


func _check_survivor_spectate_and_optional_rank() -> void:
	var view := await _start_match(1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Rival"},
	])
	var results: CanvasLayer = view._results
	var screen: Control = results._screen
	var result_title: Label = results._screen.get_node("%ResultTitle")
	var rank: Label = results._screen.get_node("%Rank")
	var result_cause: Label = results._screen.get_node("%ResultCause")
	var title: Label = results.get_node("%Title")
	var spectate: Button = results.get_node("%Spectate")

	# Local player wins as the sole survivor on an older server that omits squadRank.
	_apply(view, 1, [
		_player(1, 1, 4, 4, 3),
		_player(2, 2, 8, 8, 0, {"cause": "collapse", "tick": 1}),
	], {"winnerSquadId": 1, "reason": "last_squad"})
	view._process(0.016)
	_check(screen.visible and result_title.text == "Your squad wins", "winner: full-screen results heading")
	_check(not rank.visible, "older server without squadRank: hides rank label")
	_check(not result_cause.visible, "survivor: hides knockout cause label")

	# Toggling Spectate as the sole survivor does not show "Watching <self>".
	spectate.button_pressed = true
	view._process(0.016)
	_check(title.text == "Spectating", "sole survivor spectate: generic title instead of Watching self")
	_check(results.get_node("%Cause").text == "No living players to watch.",
		"sole survivor spectate: tells the player why there is no target")
	view.free()


func _check_time_limit_placements() -> void:
	var roster: Array[Dictionary] = [
		{"playerId": 1, "squadId": 1, "displayName": "Zoe"},
		{"playerId": 2, "squadId": 2, "displayName": "Charlie", "character": "samurai"},
		{"playerId": 3, "squadId": 3, "displayName": "carl"},
		{"playerId": 4, "squadId": 4, "displayName": "Aardvark"},
		{"playerId": 5, "squadId": 2, "displayName": "Bob", "character": "egg_boy"},
	]
	var players := [
		_player(1, 1, 4, 4, 1), _player(2, 2, 8, 8, 3), _player(3, 3, 6, 6, 3),
		_player(4, 4, 2, 2, 0, {"cause": "collapse", "tick": 1}), _player(5, 2, 7, 7, 3),
	]
	var server_standings := [
		{"squadId": 2, "rank": 1}, {"squadId": 1, "rank": 1}, {"squadId": 3, "rank": 1},
		{"squadId": 4, "rank": 4},
	]
	var expected := {
		1: ["Zoe", "Bob, Charlie", "carl", "Aardvark"],
		2: ["Charlie, Bob", "carl", "Zoe", "Aardvark"],
		3: ["carl", "Bob, Charlie", "Zoe", "Aardvark"],
		4: ["Bob, Charlie", "carl", "Zoe", "Aardvark"],
	}
	for local_id: int in expected:
		var view := await _start_match(local_id, roster)
		var own_rank := 4 if local_id == 4 else 1
		_apply(view, 1, players, {"winnerSquadId": null, "reason": "time_limit"}, own_rank, server_standings)
		var screen: Control = view._results._screen
		var title: Label = screen.get_node("%ResultTitle")
		var expected_title := "First place" if own_rank == 1 else "Squad rank #4"
		var expected_style := &"WinTitle" if own_rank == 1 else &"DrawTitle"
		_check(title.text == expected_title and title.theme_type_variation == expected_style
			and screen.get_node("%Summary").text == "Time limit reached.",
			"time limit: the heading shows the viewer's placement")
		_check(not screen.get_node("%Rank").visible, "time limit: the heading is the only rank beside the outcome")
		var displayed_members: Array[String] = []
		var standings: VBoxContainer = screen.get_node("%Standings")
		for index in standings.get_child_count():
			var row := standings.get_child(index)
			var place := row.get_node("%Place") as Label
			displayed_members.append(row.get_node("%Members").text)
			_check(place.text == "#%d" % (index + 1) and not row.get_node("%Winner").visible,
				"time limit: display numbers run in order without naming a winner")
		_check(displayed_members == expected[local_id],
			"time limit: local leader first, other leaders alphabetical, eliminated squads still below")
		var bob_and_charlie := "Charlie, Bob" if local_id == 2 else "Bob, Charlie"
		var squad_row := standings.get_child(displayed_members.find(bob_and_charlie))
		var first_portrait: PanelContainer = squad_row.get_node("%RosterPortraits").get_child(0)
		var first_name := "Charlie" if local_id == 2 else "Bob"
		var first_character := "samurai" if local_id == 2 else "egg_boy"
		_check(first_portrait.tooltip_text == first_name
			and first_portrait.get_node("Portrait").texture == PlayerCard.portrait_for(first_character),
			"time limit: a reordered squad's portrait and name still refer to the same player")
		view.free()
	_check(server_standings[0].rank == 1 and server_standings[2].rank == 1,
		"time limit: display order does not mutate the authoritative standings")


func _check_long_standings_wrap_and_space_safety() -> void:
	var view := await _start_match(1, [
		{"playerId": 1, "squadId": 1, "displayName": "A".repeat(24)},
		{"playerId": 2, "squadId": 1, "displayName": "B".repeat(24)},
		{"playerId": 3, "squadId": 1, "displayName": "C".repeat(24)},
		{"playerId": 4, "squadId": 2, "displayName": "Charlie Martin"},
		{"playerId": 5, "squadId": 2, "displayName": "Morgan Ngata"},
		{"playerId": 6, "squadId": 2, "displayName": "Taylor Patel"},
	])
	var results: CanvasLayer = view._results
	var play_again_fired := [false]
	results.play_again_requested.connect(func() -> void: play_again_fired[0] = true)

	_apply(view, 1, [
		_player(1, 1, 4, 4, 3),
		_player(2, 1, 4, 5, 3),
		_player(3, 1, 5, 4, 3),
		_player(4, 2, 8, 8, 0, {"cause": "collapse", "tick": 1}),
		_player(5, 2, 8, 9, 0, {"cause": "collapse", "tick": 1}),
		_player(6, 2, 9, 8, 0, {"cause": "collapse", "tick": 1}),
	], {"winnerSquadId": 1, "reason": "last_squad"}, 1, [
		{"squadId": 1, "rank": 1},
		{"squadId": 2, "rank": 2},
	])
	await process_frame
	await process_frame

	# Space (place_bomb / ui_accept) right after match end must not auto-trigger Play again.
	_check(root.gui_get_focus_owner() == null, "results: releases focus so Space does not dismiss screen")
	root.push_input(_key_event(KEY_SPACE, true))
	root.push_input(_key_event(KEY_SPACE, false))
	await process_frame
	_check(not play_again_fired[0], "results: Space press+release does not trigger Play again")

	# Long 24-character names and standard bot names wrap cleanly inside the scroll container without horizontal clipping.
	var scroll: ScrollContainer = results._screen.get_node("%StandingsScroll")
	var standings_list: VBoxContainer = results._screen.get_node("%Standings")
	var long_row: PanelContainer = standings_list.get_child(0)
	var bot_row: PanelContainer = standings_list.get_child(1)
	var names: Label = long_row.get_node("%Members")
	_check(names.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART, "standings: rows wrap long names")
	_check(names.get_line_count() > 1 and long_row.size.x <= scroll.size.x + 1.0,
		"standings: 3x24-char row wraps inside scroll width without clipping")
	_check(bot_row.size.x <= scroll.size.x + 1.0, "standings: standard 3-bot row fits inside scroll width")
	var sheet: Control = results._screen.get_node("%Sheet")
	var details: Control = results._screen.get_node("%Details")
	var title: Control = results._screen.get_node("%ResultTitle")
	var skin: Control = results._screen.get_node("%PlayerSkin")
	var metrics: Control = results._screen.get_node("%Metrics")
	_check(root.get_visible_rect().encloses(sheet.get_global_rect()), "results: results sheet stays within the viewport")
	_check(title.get_global_rect().end.y <= details.get_global_rect().position.y,
		"results: the outcome sits above the standings")
	_check(details.get_global_rect().end.x <= skin.get_global_rect().position.x
		and details.get_global_rect().end.x <= metrics.get_global_rect().position.x,
		"results: the character and personal stats sit to the right of the standings")
	var many_squads: Array[Dictionary] = []
	for index in 24:
		many_squads.append({
			"rank": index + 1,
			"is_local": index == 23,
			"members": [
				{"display_name": "Avery", "character": "knight", "is_self": index == 23},
				{"display_name": "Jules", "character": "villager", "is_self": false},
				{"display_name": "Morgan", "character": "", "is_self": false},
			],
		})
	results._screen.set_result("Another squad wins", 24, "", "Last squad standing.", [], many_squads, {}, {})
	await process_frame
	await process_frame
	var find_my_squad: Button = results._screen.get_node("%MySquad")
	_check(find_my_squad.is_visible_in_tree() and scroll.scroll_vertical == 0,
		"standings: a long list starts on the leading squads")
	find_my_squad.pressed.emit()
	await process_frame
	await process_frame
	var own_row: Control = standings_list.get_child(23)
	_check(scroll.scroll_vertical > 0 and scroll.get_global_rect().encloses(own_row.get_global_rect()),
		"standings: Find my squad brings the local row into view")
	view.free()


func _check_protocol_v0_results() -> void:
	var base := {
		"v": 0, "type": "snapshot", "matchId": "check", "tick": 10, "ackSeq": 0, "elapsedMs": 500,
		"players": [
			{"playerId": 1, "squadId": 1, "x": 1, "y": 1, "facing": "down", "hp": 2, "invulnerableUntilMs": 0},
			{"playerId": 2, "squadId": 2, "x": 2, "y": 2, "facing": "up", "hp": 3, "invulnerableUntilMs": 0},
		],
		"bombs": [], "explosions": [], "tileChanges": [],
	}

	var time_winner := _round_trip(base.merged({
		"result": {"winnerSquadId": 2, "reason": "time_limit"},
		"squadRank": 2,
		"standings": [{"squadId": 2, "rank": 1}, {"squadId": 1, "rank": 2}],
	}))
	_check(ProtocolV0.decode_fields(time_winner, MAP_SIZE) and time_winner.squadRank == 2 and time_winner.standings.size() == 2,
		"ProtocolV0: accepts time_limit winner, squadRank and standings")

	var all_elim_winner := _round_trip(base.merged({"result": {"winnerSquadId": 1, "reason": "all_eliminated"}, "squadRank": 1}))
	_check(ProtocolV0.decode_fields(all_elim_winner, MAP_SIZE), "ProtocolV0: accepts all_eliminated winner")

	var rank_while_active := _round_trip(base.merged({"squadRank": 1}))
	_check(not ProtocolV0.decode_fields(rank_while_active, MAP_SIZE), "ProtocolV0: rejects squadRank without result")

	var rank_too_high := _round_trip(base.merged({"result": {"winnerSquadId": null, "reason": "time_limit"}, "squadRank": 3}))
	_check(not ProtocolV0.decode_fields(rank_too_high, MAP_SIZE), "ProtocolV0: rejects squadRank above player count")

	var last_squad_draw := _round_trip(base.merged({"result": {"winnerSquadId": null, "reason": "last_squad"}, "squadRank": 1}))
	_check(not ProtocolV0.decode_fields(last_squad_draw, MAP_SIZE), "ProtocolV0: rejects last_squad with null winner")

	var standings_while_active := _round_trip(base.merged({"standings": [{"squadId": 1, "rank": 1}]}))
	_check(not ProtocolV0.decode_fields(standings_while_active, MAP_SIZE), "ProtocolV0: rejects standings without result")

	var empty_standings := _round_trip(base.merged({"result": {"winnerSquadId": 1, "reason": "last_squad"}, "standings": []}))
	_check(not ProtocolV0.decode_fields(empty_standings, MAP_SIZE), "ProtocolV0: rejects empty standings array")

	var duplicate_standings := _round_trip(base.merged({
		"result": {"winnerSquadId": 1, "reason": "last_squad"},
		"standings": [{"squadId": 1, "rank": 1}, {"squadId": 1, "rank": 2}],
	}))
	_check(not ProtocolV0.decode_fields(duplicate_standings, MAP_SIZE), "ProtocolV0: rejects duplicate squadId in standings")

	var zero_rank_standings := _round_trip(base.merged({
		"result": {"winnerSquadId": 1, "reason": "last_squad"},
		"standings": [{"squadId": 1, "rank": 0}],
	}))
	_check(not ProtocolV0.decode_fields(zero_rank_standings, MAP_SIZE), "ProtocolV0: rejects rank 0 in standings")

	var high_rank_standings := _round_trip(base.merged({
		"result": {"winnerSquadId": 1, "reason": "last_squad"},
		"standings": [{"squadId": 1, "rank": 3}],
	}))
	_check(not ProtocolV0.decode_fields(high_rank_standings, MAP_SIZE), "ProtocolV0: rejects rank above player count in standings")


func _check_ghost_protocol() -> void:
	var start := {
		"v": 0, "type": "match_start", "matchId": "check", "tick": 0,
		"map": {"width": 1, "height": 1, "tiles": "."},
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "Me"}],
	}
	_check(ProtocolV0.decode_fields(_round_trip(start), MAP_SIZE), "ghost protocol: accepts legacy match_start")
	var settings := {"ghostControls": true, "ghostsEnabled": false, "ghostBombCooldownMs": 5000}
	_check(ProtocolV0.decode_fields(_round_trip(start.merged(settings)), MAP_SIZE),
		"ghost protocol: accepts boolean settings and the minimum cooldown")
	_check(ProtocolV0.decode_fields(_round_trip(start.merged({"ghostBombCooldownMs": 10000})), MAP_SIZE),
		"ghost protocol: accepts the previous ten-second default")
	for invalid: Dictionary in [
		{"ghostControls": 1}, {"ghostsEnabled": "false"}, {"ghostBombCooldownMs": 4999},
		{"ghostBombCooldownMs": 5000.5}, {"ghostBombCooldownMs": "5000"},
	]:
		_check(not ProtocolV0.decode_fields(_round_trip(start.merged(invalid)), MAP_SIZE),
			"ghost protocol: rejects invalid match_start settings %s" % str(invalid))

	var deadline := _round_trip(start.merged({"matchDurationMs": 300000, "ghostPlayEndsAtMs": 240000}))
	_check(ProtocolV0.decode_fields(deadline, MAP_SIZE) and deadline.ghostPlayEndsAtMs is int,
		"ghost protocol: reads a separate deadline from match_start")
	for invalid_deadline: Variant in [-1, 0.5, "240000", 300000]:
		_check(not ProtocolV0.decode_fields(_round_trip(start.merged({
			"matchDurationMs": 300000, "ghostPlayEndsAtMs": invalid_deadline,
		})), MAP_SIZE), "ghost protocol: rejects malformed or out-of-match deadlines")

	var message := {"v": 0, "type": "ghost_state", "matchId": "check", "tick": 1}
	var ghost := {"playerId": 1, "mode": "ghost", "wasGhost": true, "disconnected": true, "lastBombAtMs": 0}
	_check(ProtocolV0.decode_fields(_round_trip(message.merged({"players": [ghost]})), MAP_SIZE),
		"ghost protocol: accepts flags and a zero placement timestamp")
	for invalid: Dictionary in [
		{"wasGhost": false}, {"wasGhost": 1}, {"wasGhost": "true"}, {"wasGhost": null},
		{"disconnected": false}, {"disconnected": 1}, {"disconnected": "true"}, {"disconnected": null},
		{"mode": "alive"}, {"mode": 1}, {"lastBombAtMs": -1},
	]:
		var invalid_player := ghost.merged(invalid, true)
		_check(not ProtocolV0.decode_fields(_round_trip(message.merged({"players": [invalid_player]})), MAP_SIZE),
			"ghost protocol: rejects invalid ghost_state entry %s" % str(invalid))
	_check(not ProtocolV0.decode_fields(_round_trip(message.merged({"players": [ghost, ghost]})), MAP_SIZE),
		"ghost protocol: rejects duplicate player IDs")


func _check_binary_codec() -> void:
	var roster: Array[Dictionary] = [
		{"playerId": 1, "squadId": 10},
		{"playerId": 2, "squadId": 20},
	]
	var active_v3 := SnapshotCodec.decode(_binary_frame(3, 0, 255, 0), roster, MAP_SIZE)
	_check(not active_v3.is_empty() and not active_v3.has("squadRank") and not active_v3.has("standings") and not active_v3.has("result"),
		"SnapshotCodec v3: decodes active frame with rank 0")

	var bad_active_v3 := SnapshotCodec.decode(_binary_frame(3, 0, 255, 1), roster, MAP_SIZE)
	_check(bad_active_v3.is_empty(), "SnapshotCodec v3: rejects non-zero rank while active")

	var finished_v3 := SnapshotCodec.decode(_binary_frame(3, 3, 1, 2), roster, MAP_SIZE)
	_check(not finished_v3.is_empty() and finished_v3.squadRank == 2 and finished_v3.result.winnerSquadId == 20
		and not finished_v3.has("standings"), "SnapshotCodec v3: decodes time_limit winner and squadRank without standings")

	var active_v4 := SnapshotCodec.decode(_binary_frame(4, 0, 255, 0), roster, MAP_SIZE)
	_check(not active_v4.is_empty() and not active_v4.has("squadRank") and not active_v4.has("standings") and not active_v4.has("result"),
		"SnapshotCodec v4: decodes active frame with rank 0 and no standings")

	var bad_active_standings_v4 := SnapshotCodec.decode(_binary_frame(4, 0, 255, 0, [[0, 1]]), roster, MAP_SIZE)
	_check(bad_active_standings_v4.is_empty(), "SnapshotCodec v4: rejects non-zero standingCount while active")

	var finished_v4 := SnapshotCodec.decode(_binary_frame(4, 3, 1, 2, [[1, 1], [0, 2]]), roster, MAP_SIZE)
	_check(not finished_v4.is_empty() and finished_v4.squadRank == 2 and finished_v4.result.winnerSquadId == 20
		and finished_v4.result.reason == "time_limit" and finished_v4.standings.size() == 2
		and finished_v4.standings[0].squadId == 20 and finished_v4.standings[1].squadId == 10,
		"SnapshotCodec v4: decodes time_limit winner, squadRank and standings")

	var zero_rank_v4 := SnapshotCodec.decode(_binary_frame(4, 3, 1, 0, [[1, 1], [0, 2]]), roster, MAP_SIZE)
	_check(zero_rank_v4.is_empty(), "SnapshotCodec v4: rejects zero rank on finished frame")

	var high_rank_v4 := SnapshotCodec.decode(_binary_frame(4, 3, 1, 3, [[1, 1], [0, 2]]), roster, MAP_SIZE)
	_check(high_rank_v4.is_empty(), "SnapshotCodec v4: rejects rank above roster size")

	var missing_standings_v4 := SnapshotCodec.decode(_binary_frame(4, 3, 1, 2, []), roster, MAP_SIZE)
	_check(missing_standings_v4.is_empty(), "SnapshotCodec v4: rejects finished frame without standings")

	var duplicate_squad_v4 := SnapshotCodec.decode(_binary_frame(4, 3, 1, 2, [[1, 1], [1, 2]]), roster, MAP_SIZE)
	_check(duplicate_squad_v4.is_empty(), "SnapshotCodec v4: rejects duplicate squadId in standings")

	var bad_slot_v4 := SnapshotCodec.decode(_binary_frame(4, 3, 1, 2, [[2, 1], [0, 2]]), roster, MAP_SIZE)
	_check(bad_slot_v4.is_empty(), "SnapshotCodec v4: rejects out-of-range memberSlot in standings")

	var zero_entry_rank_v4 := SnapshotCodec.decode(_binary_frame(4, 3, 1, 2, [[1, 0], [0, 2]]), roster, MAP_SIZE)
	_check(zero_entry_rank_v4.is_empty(), "SnapshotCodec v4: rejects zero entryRank in standings")

	var high_entry_rank_v4 := SnapshotCodec.decode(_binary_frame(4, 3, 1, 2, [[1, 3], [0, 2]]), roster, MAP_SIZE)
	_check(high_entry_rank_v4.is_empty(), "SnapshotCodec v4: rejects entryRank above roster size")

	var v2_draw := SnapshotCodec.decode(_binary_frame(2, 3, 255), roster, MAP_SIZE)
	_check(not v2_draw.is_empty() and v2_draw.result.winnerSquadId == null and not v2_draw.has("squadRank"),
		"SnapshotCodec v2: decodes time_limit draw")

	var v2_time_winner := SnapshotCodec.decode(_binary_frame(2, 3, 1), roster, MAP_SIZE)
	_check(v2_time_winner.is_empty(), "SnapshotCodec v2: rejects non-last_squad winner")


func _binary_frame(version: int, reason: int, winner_slot: int, rank: int = 0, standings: Array = []) -> PackedByteArray:
	var bytes := PackedByteArray()
	var tail_bytes := 2 + standings.size() * 2 if version == 4 else (1 if version == 3 else 0)
	bytes.resize(14 + 9 + 6 + 11 + tail_bytes)
	bytes[0] = version
	bytes.encode_u32(1, 10)
	bytes.encode_u64(5, 0)
	bytes[13] = 0 # player_count
	# Empty delta map at offset 14: mode=0, baseTick=10, tileCount=0.
	bytes[14] = 0
	bytes.encode_u32(15, 10)
	bytes.encode_u32(19, 0)
	# Combat counts at offset 23..28 are all 0.
	# Match state at offset 29.
	bytes.encode_u32(29, 0)
	bytes.encode_u16(33, 0)
	bytes.encode_u16(35, 0)
	bytes[37] = 0
	bytes[38] = reason
	bytes[39] = winner_slot
	if version >= 3:
		bytes[40] = rank
	if version == 4:
		for i in range(standings.size()):
			bytes[41 + i * 2] = standings[i][0]
			bytes[42 + i * 2] = standings[i][1]
		bytes[bytes.size() - 1] = standings.size()
	return bytes


func _check_ghost_actions() -> void:
	var rival_name := "W".repeat(24)
	var view := await _start_match(1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 1, "displayName": "Mate", "character": "vampire"},
		{"playerId": 3, "squadId": 2, "displayName": rival_name, "character": "egg_boy"},
	], {"ghostControls": true, "ghostsEnabled": true, "ghostBombCooldownMs": 15000, "finalStageAtMs": 1000})
	var results: CanvasLayer = view._results
	var player_card: Control = results._spectator_card
	var portrait: TextureRect = player_card.get_node("%Portrait")
	var player_name: Label = player_card.get_node("%PlayerName")
	var spectate: Button = results.get_node("%Spectate")
	var play_again: Button = results.get_node("%PlayAgain")
	var ghost_dock: Control = results.get_node("GhostDock")
	var ghost_play_again: Button = ghost_dock.get_node("%PlayAgain")
	var ghost_spectate: Button = ghost_dock.get_node("%Spectate")
	var ghost_leave: Button = ghost_dock.get_node("%LeaveMatch")
	var ghost_bomb_status: Label = ghost_dock.get_node("%BombStatus")
	var knockout_dock: Control = results.get_node("KnockoutDock")
	var become_ghost: Button = knockout_dock.get_node("%BecomeGhost")
	var knockout_spectate: Button = knockout_dock.get_node("%Spectate")
	var knockout_leave: Button = knockout_dock.get_node("%LeaveMatch")
	var leave_match: Button = spectate.get_parent().get_node("LeaveMatch")
	var player_list: ItemList = results._spectator_picker.get_node("%SpectatorPlayers")
	var players_toggle: Button = results._spectator_picker.get_node("%PlayersToggle")
	var return_button: Button = results._spectator_picker.get_node("%ReturnGhost")
	var actions: Array[String] = []
	results.knockout_choice_requested.connect(func(choice: String) -> void: actions.append(choice))
	var hud = view._hud
	var rival := _player(3, 2, 3, 1, 2)
	rival["powerUps"] = {"bombs": 4, "range": 4, "speed": 2, "kick": true, "shield": true, "remote": true, "pierce": true}
	var local := _player(1, 1, 1, 1, 0, {"cause": "collapse", "tick": 1})
	var snapshot := {
		"matchId": "check", "tick": 1, "elapsedMs": 50, "tileChanges": [],
		"players": [local, _player(2, 1, 2, 2, 1), rival],
		"combatStats": {"kills": 1, "damage": 2},
		"ghostStates": {1: {"mode": "choosing"}},
	}
	_check(view.apply_snapshot(snapshot), "ghost: choosing snapshot applies")
	_check(become_ghost.is_visible_in_tree() and knockout_spectate.is_visible_in_tree()
		and knockout_leave.is_visible_in_tree() and knockout_dock.get_node("%PlayAgain").is_visible_in_tree(),
		"ghost: all four choices are visible")
	_check(not view._knockout_choice_message("ghost").has("targetPlayerId"),
		"ghost: the initial choice has no possession target")
	knockout_spectate.pressed.emit()
	_check(actions == ["spectate"] and not results.is_spectating(),
		"choosing: Spectate waits for server confirmation")
	actions.clear()
	become_ghost.pressed.emit()
	_check(actions == ["ghost"] and not view._input_handler._in_match, "ghost: request waits for server confirmation")

	# A reconnect can change ghost mode without advancing the snapshot tick.
	snapshot["fullTiles"] = ".".repeat(MAP_SIZE.x * MAP_SIZE.y)
	snapshot["ghostStates"] = {1: {"mode": "ghost", "wasGhost": true, "lastBombAtMs": 50}}
	_check(view.apply_snapshot(snapshot), "ghost: same-tick resync applies the new mode")
	await process_frame
	_check(view._input_handler._in_match and view._input_handler._held_keys.is_empty(), "ghost: input starts without stale keys")
	_check(view._player_views[1].modulate.a < 1.0 and view._player_views[1].modulate.b == 1.0, "ghost: blue and translucent")
	_check(not knockout_dock.visible and ghost_spectate.is_visible_in_tree() and ghost_leave.is_visible_in_tree()
		and ghost_play_again.is_visible_in_tree() and not spectate.is_visible_in_tree(),
		"ghost: spectate and leave remain available after becoming a ghost")
	_check(ghost_bomb_status.text == "Bomb in 15 s", "ghost: uses the server's cooldown")
	var bomb_requests := [0]
	var leave_requests := [0]
	var play_again_requests := [0]
	view._input_handler.input_sent.connect(func(_move: String, bomb: bool, _detonate: bool, _throw_bomb: bool) -> void:
		if bomb:
			bomb_requests[0] += 1
	)
	results.leave_requested.connect(func() -> void: leave_requests[0] += 1)
	results.play_again_requested.connect(func() -> void: play_again_requests[0] += 1)
	_check(ghost_leave.focus_mode == Control.FOCUS_NONE and ghost_spectate.focus_mode == Control.FOCUS_NONE
		and ghost_play_again.focus_mode == Control.FOCUS_NONE, "ghost: dock buttons cannot steal gameplay key presses")
	root.push_input(_key_event(KEY_SPACE, true))
	root.push_input(_key_event(KEY_SPACE, false))
	_check(bomb_requests[0] == 1, "ghost: Space still requests a bomb with the dock visible")
	_check(leave_requests[0] == 0 and play_again_requests[0] == 0 and actions == ["ghost"] and not view._match_menu.is_open(),
		"ghost: Space cannot activate Leave match, Spectate or Play again")

	ghost_leave.pressed.emit()
	_check(view._match_menu.is_confirming_leave() and view._match_menu._cancel_button.has_focus(),
		"ghost: clicking Leave match opens confirmation with Cancel focused")
	_check(not view._input_handler._in_match, "ghost: leave confirmation suspends gameplay")
	view._match_menu._cancel_button.pressed.emit()
	view._match_menu._resume_button.pressed.emit()
	await process_frame
	_check(view._input_handler._in_match and not view._match_menu.is_open(),
		"ghost: cancelling the leave lets the ghost keep playing")
	ghost_spectate.pressed.emit()
	_check(actions == ["ghost", "spectate"] and not results.is_spectating(), "ghost: spectate waits for server confirmation")

	snapshot["tick"] = 2
	snapshot["spectatorStats"] = {2: {"kills": 4, "damage": 5}}
	snapshot["elapsedMs"] = 100
	snapshot["ghostStates"] = {1: {"mode": "spectating", "wasGhost": true}}
	_check(view.apply_snapshot(snapshot), "ghost: spectate snapshot applies")
	_check(results.is_spectating() and not view._input_handler._in_match and not ghost_dock.visible,
		"ghost: spectating stops controls and hides the active ghost bar")
	_check(return_button.is_visible_in_tree() and not become_ghost.is_visible_in_tree(), "ghost: Return is offered while spectating")
	view._process(0.016)
	_check(not results.get_node("%Cause").visible and return_button.tooltip_text.contains("before ghost play ends"),
		"ghost: the return deadline is available on the button without a standing explanation")
	_check(view._camera_player_id == 2, "ghost: returnable spectator starts on a living squadmate")
	_check(player_card.get_node("%Hearts").tooltip_text == "1 / 3 hearts" and player_card.get_node("%Kills").text == "4",
		"spectator HUD: shows the default target's health and kills")
	_check((portrait.texture as AtlasTexture).atlas.resource_path.ends_with("/vampire.png"),
		"spectator card: the first portrait matches the teammate's chosen character")
	players_toggle.button_pressed = true
	player_list.item_selected.emit(1)
	_check(player_card.get_node("%Hearts").tooltip_text == "2 / 3 hearts" and player_card.get_node("%Kills").text == "0",
		"spectator HUD: selecting a rival switches immediately and a missing row means zero kills")
	view._process(0.016)
	_check(view._camera_player_id == 3 and return_button.visible and player_list.visible,
		"ghost: picking a rival from the list leaves Return available")
	_check(player_card.get_node("%ViewMode").text.begins_with("Possessing") and player_name.text == rival_name
		and not return_button.tooltip_text.is_empty(),
		"ghost: the panel identifies the possession target and explains the landing")
	await process_frame
	await process_frame
	_check((portrait.texture as AtlasTexture).atlas.resource_path.ends_with("/egg_boy.png"),
		"spectator card: selecting a rival immediately replaces the portrait")
	_check(player_name.tooltip_text == rival_name and player_name.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS,
		"spectator card: long names stay available on hover")
	var items: Control = player_card.get_node("%Items")
	_check(items.get_children().all(func(item: Control) -> bool: return item.is_visible_in_tree()),
		"spectator card: all seven item slots fit in the full loadout state")
	_check(player_card.get_global_rect().encloses(items.get_global_rect()),
		"spectator card: items remain inside the card at maximum inventory")
	var return_rect := return_button.get_global_rect()
	var players_rect := players_toggle.get_global_rect()
	_check(is_equal_approx(return_rect.position.y, players_rect.position.y) and return_rect.end.x < players_rect.position.x,
		"ghost: Return and Show players stay on the same row")
	var compact_card: Control = results.get_node("%Dock").get_node("Card")
	_check(compact_card.get_global_rect().size.x < 500.0 and leave_match.visible and play_again.visible,
		"ghost: the expanded dock stays compact with Return, Play again and Leave available")

	snapshot["tick"] = 3
	snapshot["elapsedMs"] = 150
	snapshot["players"][1] = _player(2, 1, 2, 2, 0)
	_check(view.apply_snapshot(snapshot), "ghost: last squadmate knockout applies")
	view._process(0.016)
	_check(view._camera_player_id == 3 and player_card.get_node("%ViewMode").text.ends_with("1 / 1"),
		"ghost: spectator keeps watching a living rival after the squad is eliminated")
	var possession: Dictionary = view._knockout_choice_message("ghost")
	_check(possession == {"type": "knockout_choice", "choice": "ghost", "targetPlayerId": 3},
		"ghost: Return includes the selected rival's player ID")
	_check(not view._knockout_choice_message("spectate").has("targetPlayerId"),
		"ghost: Spectate does not send a landing target")
	return_button.pressed.emit()
	_check(actions == ["ghost", "spectate", "ghost"], "ghost: Return sends the ghost choice")

	snapshot["tick"] = 4
	snapshot["elapsedMs"] = 200
	snapshot["ghostStates"] = {1: {"mode": "ghost", "wasGhost": true, "lastBombAtMs": 50}}
	local.x = 2
	_check(view.apply_snapshot(snapshot), "ghost: returning applies")
	_check(view._player_views[1].position == view._map.tile_center(Vector2i(2, 1))
		and not view._player_views[1].is_sliding(), "ghost: the sprite lands immediately at the server's adjacent tile")
	await create_timer(0.45).timeout
	_check(view._input_handler._in_match and view._player_views[1].modulate.a > 0.0,
		"ghost: returning before a fade ends restores input and the visible sprite")
	_check(not player_list.visible and not players_toggle.button_pressed, "ghost: returning collapses the spectator list")
	_check(hud._hearts.hearts == 0 and hud._combat_stats._kills_value.text == "1" and view._shown_power_ups.get("kick", false) and not player_card.visible,
		"spectator HUD: returning restores your own stats and grants the ghost kick hint")
	_check(not view._spectator_focus.visible and view._map_overlay._spectator_tile == view._map_overlay.NO_SPECTATOR_TILE,
		"spectator marker: returning to ghost clears the watched-player indicators")
	_check(ghost_bomb_status.text == "Bomb in 15 s", "ghost: returning preserves the cooldown")
	var notice: Label = ghost_dock.get_node("%NoticeText")
	_check(notice.is_visible_in_tree() and notice.text == "Ghost controls restored.",
		"ghost: returning confirms that ghost controls are ready")
	view._input(_key_event(KEY_ESCAPE))
	_check(view._match_menu.is_open() and not view._input_handler._in_match, "ghost: Esc opens the menu and suspends controls")
	view._input(_key_event(KEY_ESCAPE))
	await process_frame
	_check(not view._match_menu.is_open() and view._input_handler._in_match, "ghost: closing the menu restores controls")

	snapshot["tick"] = 5
	snapshot["elapsedMs"] = 250
	snapshot["explosions"] = [{"explosionId": 1, "x": 2, "y": 1, "cells": [{"x": 2, "y": 1}]}]
	_check(view.apply_snapshot(snapshot) and view._explosion_views.has(1), "ghost: an explosion covers the local tile")
	var ghost: Node2D = view._player_views[1]
	_check(ghost.z_index > view._explosions.z_index and ghost.modulate.a > 0.0 and view._input_handler._in_match,
		"ghost: local sprite stays visible above the blast and controls remain active")
	snapshot.erase("explosions")

	snapshot["tick"] = 19
	snapshot["elapsedMs"] = 950
	snapshot["ghostStates"] = {1: {"mode": "spectating", "wasGhost": true}}
	_check(view.apply_snapshot(snapshot) and return_button.visible, "ghost: can still return one tick before the final warning")
	snapshot["tick"] = 20
	snapshot["elapsedMs"] = 1000
	_check(view.apply_snapshot(snapshot) and not return_button.visible, "ghost: final warning removes Return without a mode change")
	view._process(0.016)
	_check(view._camera_player_id == 3, "ghost: the final warning does not change the spectator's target")
	await create_timer(0.45).timeout
	_check(is_zero_approx(view._player_views[1].modulate.a), "ghost: previous position fades out")
	view.queue_free()
	await process_frame


func _check_disabled_ghosts_keep_knockout_reason() -> void:
	var view := await _start_match(1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Rival"},
	], {"ghostControls": true, "ghostsEnabled": false, "finalStageAtMs": 1000})
	view._input(_key_event(KEY_ESCAPE))
	view._match_menu._leave_button.grab_focus()
	_check(view.apply_snapshot({
		"matchId": "check", "tick": 1, "elapsedMs": 50, "tileChanges": [],
		"players": [
			_player(1, 1, 1, 1, 0, {"cause": "collapse", "tick": 1}),
			_player(2, 2, 2, 1, 3),
		],
		"ghostStates": {1: {"mode": "spectating", "disconnected": true}},
	}), "ghost disabled: disconnect knockout snapshot applies")
	_check(root.gui_get_focus_owner() == view._match_menu._leave_button,
		"ghost disabled: a knockout preserves the selected Esc menu button")
	view._input(_key_event(KEY_ESCAPE))
	view._process(0.016)
	_check(view._results.is_spectating() and view._results._spectator_card.get_node("%PlayerName").text == "Rival",
		"ghost disabled: the camera follows the survivor immediately")
	var cause: Label = view._results.get_node("%Cause")
	_check(cause.visible and cause.text.begins_with("Your connection dropped."),
		"ghost disabled: the disconnect reason stays visible while spectating")
	view.queue_free()
	await process_frame


func _check_ghost_cutoff_countdown() -> void:
	var roster: Array[Dictionary] = [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Rival"},
	]
	var timing := {
		"ghostControls": true, "ghostsEnabled": true, "matchDurationMs": 300_000,
		"finalStageAtMs": 175_000, "ghostPlayEndsAtMs": 240_000,
	}
	var view := await _start_match(1, roster, timing)
	var notice: PanelContainer = view._results._ghost_cutoff_notice
	var message: Label = notice.get_node("%Message")
	var rival := _player(2, 2, 2, 1, 3)
	var snapshot := {
		"matchId": "check", "tick": 4_599, "elapsedMs": 229_950, "tileChanges": [],
		"players": [_player(1, 1, 1, 1, 0, {"cause": "collapse", "tick": 4_599}), rival],
		"ghostStates": {1: {"mode": "choosing"}},
	}
	_check(view.apply_snapshot(snapshot) and not notice.visible,
		"ghost countdown: players with the option wait until the ten-second window")
	snapshot.merge({"tick": 4_600, "elapsedMs": 230_000}, true)
	_check(view.apply_snapshot(snapshot) and notice.is_visible_in_tree() and message.text == "Ghost play ends in 10s",
		"ghost countdown: a player who is still choosing sees the warning at ten seconds")
	_check(view._map_overlay._area_notice_suppressed,
		"ghost countdown: the area name yields the slot beneath the main clock")

	snapshot.merge({
		"tick": 4_799, "elapsedMs": 239_950, "ghostStates": {1: {"mode": "ghost", "wasGhost": true}},
	}, true)
	_check(view.apply_snapshot(snapshot) and message.text == "Ghost play ends in 1s",
		"ghost countdown: the last fractional second rounds up")

	snapshot.merge({"tick": 4_800, "elapsedMs": 240_000}, true)
	_check(view.apply_snapshot(snapshot) and view._results.is_spectating()
		and message.text == "Ghost play ended · Now spectating",
		"ghost countdown: the deadline confirms spectating even if the ghost state is stale")
	snapshot.merge({"tick": 4_801, "elapsedMs": 240_050, "result": {"winnerSquadId": 2, "reason": "last_squad"}}, true)
	_check(view.apply_snapshot(snapshot) and not notice.visible and not view._map_overlay._area_notice_suppressed,
		"ghost countdown: the results dismiss the confirmation")
	view.free()


func _check_final_warning_with_ghost_menu_open() -> void:
	var view := await _start_match(1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Rival"},
	], {"ghostControls": true, "ghostsEnabled": true, "finalStageAtMs": 1000})
	var results: CanvasLayer = view._results
	var return_button: Button = results._spectator_picker.get_node("%ReturnGhost")
	var local := _player(1, 1, 1, 1, 0, {"cause": "collapse", "tick": 1})
	var snapshot := {
		"matchId": "check", "tick": 19, "elapsedMs": 950, "tileChanges": [],
		"players": [local, _player(2, 2, 2, 1, 3)],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true}},
	}
	_check(view.apply_snapshot(snapshot), "ghost cutoff: active ghost snapshot applies")
	await process_frame
	_check(view._input_handler._in_match, "ghost cutoff: active ghost can move before the warning")
	view._input(_key_event(KEY_ESCAPE))
	_check(view._match_menu.is_open(), "ghost cutoff: menu is open when the warning arrives")
	var resume_button: Button = view._match_menu._resume_button
	_check(root.gui_get_focus_owner() == resume_button, "ghost cutoff: the Resume button starts focused")

	snapshot.merge({
		"tick": 20, "elapsedMs": 1000, "finalStage": true,
		"ghostStates": {1: {"mode": "spectating", "wasGhost": true}},
	}, true)
	_check(view.apply_snapshot(snapshot), "ghost cutoff: warning snapshot applies")
	_check(root.gui_get_focus_owner() == resume_button, "ghost cutoff: the warning preserves Esc menu focus")
	view._input(_key_event(KEY_ENTER))
	await process_frame
	_check(not view._match_menu.is_open() and not view._input_handler._in_match,
		"ghost cutoff: closing the menu cannot restore ghost controls")
	_check(results.is_spectating() and not return_button.visible,
		"ghost cutoff: spectator view remains available without Return")
	var notice: PanelContainer = results._ghost_cutoff_notice
	_check(notice.is_visible_in_tree() and notice.get_node("%Message").text == "Ghost play ended · Now spectating",
		"ghost cutoff: the notice under the clock explains why ghost play ended")
	await create_timer(0.45).timeout
	_check(is_zero_approx(view._player_views[1].modulate.a), "ghost cutoff: the active ghost fades out")

	view._input(_key_event(KEY_ESCAPE))
	snapshot.merge({
		"tick": 21, "elapsedMs": 1050,
		"result": {"winnerSquadId": 2, "reason": "last_squad"},
	}, true)
	_check(view.apply_snapshot(snapshot), "ghost cutoff: result snapshot applies")
	await process_frame
	_check(results._screen.visible and not view._match_menu.is_open(),
		"ghost cutoff: the result closes the open menu")
	_check(not view._input_handler._in_match and not return_button.visible,
		"ghost cutoff: the result leaves controls and Return disabled")
	_check(results._screen.get_node("%ResultCause").text.begins_with("Before becoming a ghost\n"),
		"ghost cutoff: results label the original knockout as part of the living phase")
	view.queue_free()
	await process_frame


func _check_final_warning_without_becoming_a_ghost() -> void:
	var roster: Array[Dictionary] = [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Rival"},
	]
	var settings := {"ghostControls": true, "ghostsEnabled": true, "finalStageAtMs": 1000}
	var alive := _player(1, 1, 1, 1, 3)
	var eliminated := _player(1, 1, 1, 1, 0, {"cause": "collapse", "tick": 19})
	var rival := _player(2, 2, 2, 1, 3)

	for start_mode: String in ["choosing", "spectating"]:
		var view := await _start_match(1, roster, settings)
		var results: CanvasLayer = view._results
		var ghost_button: Button = results.find_child("BecomeGhost", true, false) if start_mode == "choosing" \
			else results._spectator_picker.get_node("%ReturnGhost")
		var notice: PanelContainer = results._ghost_cutoff_notice
		var message: Label = notice.get_node("%Message")
		var snapshot := {
			"matchId": "check", "tick": 19, "elapsedMs": 950, "tileChanges": [],
			"players": [eliminated, rival],
			"ghostStates": {1: {"mode": start_mode}},
		}
		_check(view.apply_snapshot(snapshot) and ghost_button.visible,
			"final warning: %s can choose ghost play before the cutoff" % start_mode)
		_check(notice.visible and message.text == "Ghost play ends in 1s",
			"final warning: %s sees the warning while ghost play is still an option" % start_mode)

		snapshot.merge({
			"tick": 20, "elapsedMs": 1000, "finalStage": true,
			"ghostStates": {1: {"mode": "spectating"}},
		}, true)
		_check(view.apply_snapshot(snapshot) and results.is_spectating() and not ghost_button.visible,
			"final warning: %s loses the option and can still watch" % start_mode)
		_check(notice.visible and message.text == "Ghost play ended · Now spectating",
			"final warning: %s gets the reason without wasGhost" % start_mode)

		snapshot.merge({"tick": 21, "elapsedMs": 1050}, true)
		_check(view.apply_snapshot(snapshot) and notice.visible and message.text == "Ghost play ended · Now spectating",
			"final warning: %s keeps the reason on later snapshots" % start_mode)
		var timer: Timer = notice.get_node("%FinishedTimer")
		timer.start(0.04)
		await timer.timeout
		await process_frame
		_check(not notice.visible and not view._map_overlay._area_notice_suppressed,
			"final warning: %s clears the temporary explanation and frees the area-name slot" % start_mode)
		snapshot.merge({"tick": 22, "elapsedMs": 1100}, true)
		_check(view.apply_snapshot(snapshot) and not notice.visible,
			"final warning: %s does not replay the confirmation after it expires" % start_mode)
		view.queue_free()
		await process_frame

	var late_view := await _start_match(1, roster, settings)
	_check(late_view.apply_snapshot({
		"matchId": "check", "tick": 20, "elapsedMs": 1000, "finalStage": true, "tileChanges": [],
		"players": [alive, rival],
	}), "late knockout: the player is still alive at the final warning")
	_check(late_view.apply_snapshot({
		"matchId": "check", "tick": 21, "elapsedMs": 1050, "finalStage": true, "tileChanges": [],
		"players": [_player(1, 1, 1, 1, 0, {"cause": "collapse", "tick": 21}), rival],
		"ghostStates": {1: {"mode": "spectating"}},
	}), "late knockout: goes straight to spectating")
	var late_cause: Label = late_view._results.get_node("%Cause")
	_check(late_cause.text.begins_with("The ground collapsed beneath you.") and not late_view._results._ghost_cutoff_notice.visible,
		"late knockout: explains the knockout because ghost play was never offered")
	late_view.queue_free()
	await process_frame


func _check_play_again_connection_reuse() -> void:
	var conn: Node = root.get_node("Connection")
	var main: Node = (load("res://main/main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	await process_frame

	var joined_signals := [0]
	var on_joined := func() -> void: joined_signals[0] += 1
	conn.room_joined.connect(on_joined)

	# Simulate being online in Match 1 with active input seq and resume token.
	conn.status = conn.Status.ONLINE
	conn.player_id = 1
	conn.squad_id = 1
	conn.invite_code = "OLD111"
	conn._in_room = true
	conn._in_match = true
	conn._joined_on_socket = true
	conn._match_id = "match-1"
	conn._input_seq = 9
	conn._resume_token = "00000000-0000-4000-8000-000000000001"
	conn._last_applied_tick = 42
	main._show_match({
		"matchId": "match-1", "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)},
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "Me"}],
	})
	_check(main._match_view != null and not main._lobby.visible, "play again: match view starts open")

	# Non-fatal INVALID_ACTION for a pending play_again clears pending state without dropping the match.
	conn._pending_request_id = 2
	conn._play_again_pending = true
	conn._handle_text(JSON.stringify({
		"v": 0, "type": "error", "code": "INVALID_ACTION", "message": "invalid action", "fatal": false, "requestId": 2,
	}))
	_check(not conn._play_again_pending and conn.status == conn.Status.ONLINE and conn._in_match and main._match_view != null,
		"play again: non-fatal INVALID_ACTION keeps the active match open")

	# Accepted play_again returns joined on the same ONLINE connection, resets match state & seq, and opens the new lobby.
	conn._pending_request_id = 3
	conn._play_again_pending = true
	conn._handle_text(JSON.stringify({
		"v": 0, "type": "joined", "requestId": 3, "roomId": "room-2", "inviteCode": "NEW222",
		"inviteUrl": "https://cs778.gaoharry.com/dev/?invite=NEW222", "playerId": 7, "squadId": 2, "tickRateHz": 20,
	}))
	_check(joined_signals[0] == 1 and conn.status == conn.Status.ONLINE,
		"play again: emits room_joined while staying ONLINE")
	_check(not conn._in_match and conn._input_seq == 0 and conn._resume_token.is_empty() and conn._last_applied_tick == -1,
		"play again: resets match state, resume token and input seq on joined")
	_check(conn.invite_code == "NEW222" and conn.player_id == 7 and conn.squad_id == 2,
		"play again: updates room identity from new joined")
	_check(main._match_view == null and main._lobby.visible and main._lobby.get_node("%InviteCode").code == "NEW222",
		"play again: Main closes MatchView and opens the new lobby straight away")

	conn.room_joined.disconnect(on_joined)
	conn.leave()
	main.queue_free()
	await process_frame


func _check_duplicate_name_spectator_tracking() -> void:
	var view := await _start_match(1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Alice", "character": "samurai"},
		{"playerId": 3, "squadId": 3, "displayName": "Alice", "character": "egg_boy"},
	])
	var results: CanvasLayer = view._results
	var player_card: Control = results._spectator_card
	var player_name: Label = player_card.get_node("%PlayerName")
	var player_picker: Control = results._spectator_picker
	var players_toggle: Button = player_picker.get_node("%PlayersToggle")
	var player_list: ItemList = player_picker.get_node("%SpectatorPlayers")

	_apply(view, 1, [
		_player(1, 1, 1, 1, 0, {"cause": "collapse", "tick": 1}),
		_player(2, 2, 3, 3, 3),
		_player(3, 3, 6, 6, 2),
	])
	results.get_node("KnockoutDock/%Spectate").pressed.emit()
	view._process(0.016)
	players_toggle.button_pressed = true
	_check(view._camera_player_id == 2 and results._watching_player_id == 2 and player_name.text == "Alice",
		"duplicate names: spectator tracks initial target by player_id")
	_check(player_list.item_count == 2 and player_list.is_selected(0) and player_list.get_item_metadata(0) == 2,
		"duplicate names: spectator picker selects first Alice by player_id")

	# Direct set_spectator_target with identical name/index/total still updates when player_id changes.
	results.set_spectator_target("Alice", 0, 2, 3)
	_check(results._watching_player_id == 3 and player_list.is_selected(1) and player_list.get_item_metadata(1) == 3,
		"duplicate names: set_spectator_target refreshes selection when player_id changes with identical name")

	# Switching via the picker selects the second Alice and updates camera/HUD subject.
	view._select_spectator_target(3)
	view._process(0.016)
	_check(view._camera_player_id == 3 and results._watching_player_id == 3 and view._hud_subject_id == 3,
		"duplicate names: selecting second identical-name player updates camera and HUD")

	view.queue_free()
	await process_frame


## Version 9 (#366): frames during the match carry only what is near the local player, and the result frame
## carries everyone. On the results screen the spectator view can switch to a survivor no earlier frame carried,
## with the camera, the highlight and the HUD on them. The frames go through keep_aoi_entities, as in Connection.
func _check_distant_survivor_after_aoi_result() -> void:
	var map_size := Vector2i(64, 40)
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.start_match({
		"matchId": "check", "tick": 0,
		"map": {"width": map_size.x, "height": map_size.y, "tiles": ".".repeat(map_size.x * map_size.y)},
		"roster": [
			{"playerId": 1, "squadId": 1, "displayName": "Me"},
			{"playerId": 2, "squadId": 2, "displayName": "Near"},
			{"playerId": 3, "squadId": 3, "displayName": "Far"},
			{"playerId": 4, "squadId": 3, "displayName": "Fallen"},
		],
	}, 1)
	var results: CanvasLayer = view._results
	var connection: Node = root.get_node("Connection")
	connection.watch_player(0)
	var kept := {}
	var alive_ids: Array[int] = [1, 2, 3]

	var in_match: Array[Dictionary] = [_player(1, 1, 4, 4, 3), _player(2, 2, 6, 4, 3)]
	var during := {
		"matchId": "check", "tick": 1, "ackSeq": 0, "elapsedMs": 50, "aoi": true, "fullEntityState": true,
		"aliveIds": alive_ids, "aliveCount": alive_ids.size(), "players": in_match, "bombs": [], "explosions": [],
		"tileChanges": {},
	}
	SnapshotCodec.keep_aoi_entities(kept, during, 1, {})
	_check(view.apply_snapshot(during), "v9 result: the in-match frame applies")
	_check(not view._player_views.has(3) and not view._player_views.has(4),
		"v9 result: during the match the distant survivor and the body next to them are outside the area")

	var everyone: Array[Dictionary] = [
		_player(1, 1, 4, 4, 3), _player(2, 2, 6, 4, 3), _player(3, 3, 58, 34, 2),
		_player(4, 3, 59, 34, 0, {"cause": "collapse", "tick": 1}),
	]
	var bomb := {"bombId": 7, "x": 57, "y": 34, "fuseRemainingMs": 1500, "fuseDurationMs": 3000, "blastRange": 1,
		"pierce": false}
	var final := {
		"matchId": "check", "tick": 2, "ackSeq": 0, "elapsedMs": 100, "aoi": true, "fullEntityState": true,
		"aliveIds": alive_ids, "aliveCount": alive_ids.size(), "players": everyone, "bombs": [bomb], "explosions": [],
		"tileChanges": {}, "result": {"winnerSquadId": null, "reason": "time_limit"},
	}
	SnapshotCodec.keep_aoi_entities(kept, final, 1, {})
	_check(view.apply_snapshot(final), "v9 result: the result frame applies")
	var views: Dictionary = view._player_views
	_check(views.has(3) and not views[3].is_knocked_out() and views.has(4) and views[4].is_knocked_out(),
		"v9 result: the result frame adds the distant survivor and the body next to them")
	_check(view._bomb_views.has(7), "v9 result: the result frame adds the bomb next to the distant survivor")

	results.get_node("%Spectate").button_pressed = true
	view._process(0.016)
	_check(view._spectator_candidates == [2, 3] and view._spectator_target_id == 2 and view._camera_player_id == 2,
		"v9 result: spectating starts on the first survivor and lists the distant one")
	view._select_spectator_target(3)
	view._process(0.016)
	var far: Node2D = views.get(3)
	var focus: Node2D = view._spectator_focus
	_check(view._spectator_target_id == 3 and results._watching_player_id == 3 and view._hud_subject_id == 3,
		"v9 result: switching to the distant survivor selects them")
	_check(far != null and view._camera_player_id == 3 and view._camera.global_position == far.global_position
		and far.global_position.distance_to(views[2].global_position) > 30 * view._map.tile_size().x,
		"v9 result: the camera moves to the distant survivor")
	_check(far != null and focus.visible and focus.global_position == far.global_position,
		"v9 result: the highlight moves to the distant survivor")
	_check(connection._watched_player_id == 3, "v9 result: the server is told which player the view follows")
	view.queue_free()
	await process_frame


func _start_match(you_id: int, roster: Array[Dictionary], settings: Dictionary = {}) -> Node2D:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.start_match({
		"matchId": "check", "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)},
		"roster": roster,
	}.merged(settings), you_id)
	return view


func _apply(view: Node2D, tick: int, players: Array, result: Variant = null, squad_rank: int = 0, standings: Array = []) -> void:
	var snapshot := {
		"matchId": "check", "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50,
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


func _round_trip(data: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(data))


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: " + what)
