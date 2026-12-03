## Checks knockout notices, spectating, squad results and ranked snapshot decoding (#109).
## Run from the repo root:
##   godot --headless --path client --script res://tools/checks/check_results.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const ProtocolV0 = preload("res://network/protocol_v0.gd")
const SnapshotCodec = preload("res://network/snapshot_codec.gd")
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(10, 10)

var _checks := 0
var _failures := 0


func _initialize() -> void:
	await _check_knockout_causes_and_spectate()
	await _check_survivor_spectate_and_optional_rank()
	_check_protocol_v0_results()
	_check_binary_v3_codec()
	if _failures == 0:
		print("All %d results checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_knockout_causes_and_spectate() -> void:
	var view := await _start_match(1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 1, "displayName": "Mate"},
		{"playerId": 3, "squadId": 2, "displayName": "Rival"},
	])
	var results: CanvasLayer = view._results
	var title: Label = results.get_node("%Title")
	var rank: Label = results.get_node("%Rank")
	var cause: Label = results.get_node("%Cause")
	var play_again: Button = results.get_node("%PlayAgain")
	var spectate: Button = results.get_node("%Spectate")

	_apply(view, 1, [
		_player(1, 1, 1, 1, 3),
		_player(2, 1, 2, 2, 3),
		_player(3, 2, 8, 8, 3),
	])
	_check(not results.visible, "active match: results card hidden")

	# Knocked out by another player's bomb: cause names the attacker and both actions are visible.
	_apply(view, 2, [
		_player(1, 1, 1, 1, 0, {"cause": "bomb", "tick": 2, "bombId": 1, "ownerPlayerId": 3, "ownerSquadId": 2}),
		_player(2, 1, 2, 2, 3),
		_player(3, 2, 8, 8, 3),
	])
	_check(results.visible, "knockout: card shown")
	_check(title.text == "Knocked out", "knockout: title")
	_check(not rank.visible, "knockout: rank hidden before match ends")
	_check(cause.visible and cause.text == "You were hit by a bomb placed by Rival.", "knockout: bomb attacker cause")
	_check(play_again.visible and spectate.visible, "knockout: Play again and Spectate visible")

	# Spectating prioritizes a living squadmate, then switches to a living rival once the squadmate falls.
	spectate.button_pressed = true
	view._process(0.016)
	_check(view._camera_player_id == 2, "spectate: prefers living squadmate")
	_check(title.text == "Watching Mate", "spectate: shows squadmate name")
	_check(not rank.visible and not cause.visible, "spectate: hides rank and cause")
	_check(play_again.visible and spectate.visible, "spectate: Play again and Spectate stay visible")

	_apply(view, 3, [
		_player(1, 1, 1, 1, 0, {"cause": "bomb", "tick": 2, "bombId": 1, "ownerPlayerId": 3, "ownerSquadId": 2}),
		_player(2, 1, 2, 2, 0, {"cause": "collapse", "tick": 3}),
		_player(3, 2, 8, 8, 3),
	])
	view._process(0.016)
	_check(view._camera_player_id == 3, "spectate: falls back to living rival")
	_check(title.text == "Watching Rival", "spectate: updates target name to rival")

	# Match finishes: shows squad result, squad rank, knockout cause and untoggles Spectate.
	_apply(view, 4, [
		_player(1, 1, 1, 1, 0, {"cause": "bomb", "tick": 2, "bombId": 1, "ownerPlayerId": 3, "ownerSquadId": 2}),
		_player(2, 1, 2, 2, 0, {"cause": "collapse", "tick": 3}),
		_player(3, 2, 8, 8, 3),
	], {"winnerSquadId": 2, "reason": "last_squad"}, 2)
	_check(not spectate.button_pressed, "results: resets Spectate toggle")
	_check(title.text == "Another squad wins", "results: heading")
	_check(rank.visible and rank.text == "Squad rank #2", "results: displays squad rank")
	_check(cause.visible and cause.text == "You were hit by a bomb placed by Rival.", "results: keeps knockout cause")
	_check(play_again.visible and spectate.visible, "results: Play again and Spectate visible")

	# Collapse and self-bomb causes.
	_check(view._describe_knockout({"cause": "collapse"}) == "The ground collapsed beneath you.", "cause: collapse text")
	_check(view._describe_knockout({"cause": "bomb", "ownerPlayerId": 1}) == "You were hit by your own bomb.", "cause: self bomb text")
	_check(view._describe_knockout({}) == "You ran out of hearts.", "cause: fallback text")
	view.free()


func _check_survivor_spectate_and_optional_rank() -> void:
	var view := await _start_match(1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Rival"},
	])
	var results: CanvasLayer = view._results
	var title: Label = results.get_node("%Title")
	var rank: Label = results.get_node("%Rank")
	var cause: Label = results.get_node("%Cause")
	var spectate: Button = results.get_node("%Spectate")

	# Local player wins as the sole survivor on an older server that omits squadRank.
	_apply(view, 1, [
		_player(1, 1, 4, 4, 3),
		_player(2, 2, 8, 8, 0, {"cause": "collapse", "tick": 1}),
	], {"winnerSquadId": 1, "reason": "last_squad"})
	view._process(0.016)
	_check(title.text == "Your squad wins", "winner: heading")
	_check(not rank.visible, "older server without squadRank: hides rank label")
	_check(not cause.visible, "survivor: hides knockout cause label")

	# Toggling Spectate as the sole survivor does not show "Watching <self>".
	spectate.button_pressed = true
	view._process(0.016)
	_check(title.text == "Spectating", "sole survivor spectate: generic title instead of Watching self")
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

	var time_winner := _round_trip(base.merged({"result": {"winnerSquadId": 2, "reason": "time_limit"}, "squadRank": 2}))
	_check(ProtocolV0.decode_fields(time_winner, MAP_SIZE) and time_winner.squadRank == 2, "ProtocolV0: accepts time_limit winner and squadRank")

	var all_elim_winner := _round_trip(base.merged({"result": {"winnerSquadId": 1, "reason": "all_eliminated"}, "squadRank": 1}))
	_check(ProtocolV0.decode_fields(all_elim_winner, MAP_SIZE), "ProtocolV0: accepts all_eliminated winner")

	var rank_while_active := _round_trip(base.merged({"squadRank": 1}))
	_check(not ProtocolV0.decode_fields(rank_while_active, MAP_SIZE), "ProtocolV0: rejects squadRank without result")

	var rank_too_high := _round_trip(base.merged({"result": {"winnerSquadId": null, "reason": "time_limit"}, "squadRank": 3}))
	_check(not ProtocolV0.decode_fields(rank_too_high, MAP_SIZE), "ProtocolV0: rejects squadRank above player count")

	var last_squad_draw := _round_trip(base.merged({"result": {"winnerSquadId": null, "reason": "last_squad"}, "squadRank": 1}))
	_check(not ProtocolV0.decode_fields(last_squad_draw, MAP_SIZE), "ProtocolV0: rejects last_squad with null winner")


func _check_binary_v3_codec() -> void:
	var roster: Array[Dictionary] = [
		{"playerId": 1, "squadId": 10},
		{"playerId": 2, "squadId": 20},
	]
	var active_v3 := SnapshotCodec.decode(_binary_frame(3, 0, 255, 0), roster, MAP_SIZE)
	_check(not active_v3.is_empty() and not active_v3.has("squadRank") and not active_v3.has("result"),
		"SnapshotCodec v3: decodes active frame with rank 0")

	var bad_active_v3 := SnapshotCodec.decode(_binary_frame(3, 0, 255, 1), roster, MAP_SIZE)
	_check(bad_active_v3.is_empty(), "SnapshotCodec v3: rejects non-zero rank while active")

	var finished_v3 := SnapshotCodec.decode(_binary_frame(3, 3, 1, 2), roster, MAP_SIZE)
	_check(not finished_v3.is_empty() and finished_v3.squadRank == 2 and finished_v3.result.winnerSquadId == 20
		and finished_v3.result.reason == "time_limit", "SnapshotCodec v3: decodes time_limit winner and squadRank")

	var zero_rank_v3 := SnapshotCodec.decode(_binary_frame(3, 3, 1, 0), roster, MAP_SIZE)
	_check(zero_rank_v3.is_empty(), "SnapshotCodec v3: rejects zero rank on finished frame")

	var high_rank_v3 := SnapshotCodec.decode(_binary_frame(3, 3, 1, 3), roster, MAP_SIZE)
	_check(high_rank_v3.is_empty(), "SnapshotCodec v3: rejects rank above roster size")

	var v2_draw := SnapshotCodec.decode(_binary_frame(2, 3, 255), roster, MAP_SIZE)
	_check(not v2_draw.is_empty() and v2_draw.result.winnerSquadId == null and not v2_draw.has("squadRank"),
		"SnapshotCodec v2: decodes time_limit draw")

	var v2_time_winner := SnapshotCodec.decode(_binary_frame(2, 3, 1), roster, MAP_SIZE)
	_check(v2_time_winner.is_empty(), "SnapshotCodec v2: rejects non-last_squad winner")


func _binary_frame(version: int, reason: int, winner_slot: int, rank: int = 0) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(14 + 9 + 6 + 11 + (1 if version == 3 else 0))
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
	if version == 3:
		bytes[40] = rank
	return bytes


func _start_match(you_id: int, roster: Array[Dictionary]) -> Node2D:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.start_match({
		"matchId": "check", "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)},
		"roster": roster,
	}, you_id)
	return view


func _apply(view: Node2D, tick: int, players: Array, result: Variant = null, squad_rank: int = 0) -> void:
	var snapshot := {
		"matchId": "check", "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50,
		"players": players, "bombs": [], "explosions": [], "tileChanges": [],
	}
	if result != null:
		snapshot["result"] = result
	if squad_rank > 0:
		snapshot["squadRank"] = squad_rank
	_check(view.apply_snapshot(snapshot), "snapshot %d applied" % tick)


func _player(id: int, squad_id: int, x: int, y: int, hp: int, knockout: Dictionary = {}) -> Dictionary:
	var player := {
		"playerId": id, "squadId": squad_id, "x": x, "y": y,
		"facing": "down", "hp": hp, "invulnerableUntilMs": 0,
	}
	if not knockout.is_empty():
		player["knockout"] = knockout
	return player


func _round_trip(data: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(data))


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: " + what)
