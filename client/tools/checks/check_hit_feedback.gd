## Checks the feedback for your bomb hits and knockouts (#238): bomb_hits messages, the notices under the timer, the
## knockout notice from snapshots, and the knockout count on the results screen.
## Run from the repo root:
##   godot --headless --path client --script res://tools/checks/check_hit_feedback.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const ProtocolV0 = preload("res://network/protocol_v0.gd")
const MATCH_SCENE_PATH := "res://match/match.tscn"
const MAP_SIZE := Vector2i(10, 10)
const ME := 1
const SQUADMATE := 2
const ENEMY := 3
const OTHER_ENEMY := 4

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_check_protocol()
	await _check_match_view()
	if _failures == 0:
		print("All %d hit feedback checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_protocol() -> void:
	var valid := {"v": 0, "type": "bomb_hits", "matchId": "m", "tick": 4, "hits": [{"playerId": 3, "hp": 2}, {"playerId": 4, "hp": 0}]}
	_check(ProtocolV0.decode_fields(valid, MAP_SIZE), "protocol: bomb_hits with two hits is valid")
	_check(ProtocolV0.decode_fields({"v": 0, "type": "bomb_hits", "matchId": "m", "tick": 4, "hits": []}, MAP_SIZE),
		"protocol: bomb_hits with no hits is valid")
	for broken: Dictionary in [
		{"matchId": "", "tick": 4, "hits": []},
		{"matchId": "m", "hits": []},
		{"matchId": "m", "tick": 4},
		{"matchId": "m", "tick": 4, "hits": [{"playerId": 0, "hp": 1}]},
		{"matchId": "m", "tick": 4, "hits": [{"playerId": 3}]},
		{"matchId": "m", "tick": 4, "hits": [{"playerId": 3, "hp": -1}]},
	]:
		var message := broken.merged({"v": 0, "type": "bomb_hits"})
		_check(not ProtocolV0.decode_fields(message, MAP_SIZE), "protocol: rejects bomb_hits %s" % JSON.stringify(broken))


func _check_match_view() -> void:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.start_match({
		"matchId": "check", "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)},
		"roster": [
			{"playerId": ME, "squadId": 1, "displayName": "Me"},
			{"playerId": SQUADMATE, "squadId": 1, "displayName": "Mate"},
			{"playerId": ENEMY, "squadId": 2, "displayName": "Rival"},
			{"playerId": OTHER_ENEMY, "squadId": 3, "displayName": "Bot 7"},
		],
	}, ME)
	var hud: CanvasLayer = view.get("_hud")
	var players := [_player(ME, 1, 3), _player(SQUADMATE, 1, 3), _player(ENEMY, 2, 3), _player(OTHER_ENEMY, 3, 3)]
	_check(view.apply_snapshot(_snapshot(1, players)), "first snapshot applied")
	_check(hud.feedback_texts().is_empty(), "notices: none at the start")

	view.apply_bomb_hits({"matchId": "check", "tick": 2, "hits": [{"playerId": ENEMY, "hp": 2}]})
	_check(hud.feedback_texts() == PackedStringArray(["You hit Rival"]), "notices: a hit says whom you hit")
	view.apply_bomb_hits({"matchId": "other", "tick": 2, "hits": [{"playerId": OTHER_ENEMY, "hp": 2}]})
	_check(hud.feedback_texts().size() == 1, "notices: bomb_hits from another match are ignored")
	view.apply_bomb_hits({"matchId": "check", "tick": 3, "hits": [{"playerId": OTHER_ENEMY, "hp": 0}]})
	_check(hud.feedback_texts().size() == 1, "notices: a knockout in bomb_hits waits for the snapshot")

	players[3] = _knocked_out(OTHER_ENEMY, 3, ME)
	players[2] = _knocked_out(ENEMY, 2, OTHER_ENEMY)
	_check(view.apply_snapshot(_snapshot(3, players)), "snapshot with two knockouts applied")
	_check(hud.feedback_texts() == PackedStringArray(["You hit Rival", "You knocked out Bot 7"]),
		"notices: your knockout shows, someone else's doesn't, and bots look like humans")

	view.apply_bomb_hits({"matchId": "check", "tick": 4, "hits": [{"playerId": ENEMY, "hp": 1}, {"playerId": SQUADMATE, "hp": 2}]})
	_check(hud.feedback_texts().size() == 3, "notices: several in a row stack (at most three)")
	_check(hud.feedback_texts()[0] == "You knocked out Bot 7", "notices: past three the oldest goes")
	await process_frame
	var feedback: Control = hud.get_node("Feedback")
	_check(feedback.get_global_rect().position.y >= 84.0, "notices: sit under the timer")

	players[0] = _knocked_out(ME, 1, ME)
	_check(view.call("count_knockouts_by", ME, players) == 1, "results: your own bomb on you doesn't count")
	var result := _snapshot(5, players)
	result["result"] = {"winnerSquadId": 1, "reason": "time_limit"}
	result["squadRank"] = 1
	_check(view.apply_snapshot(result), "result snapshot applied")
	var summary: Label = view.get("_results").get_node("%Summary")
	_check(summary.visible and summary.text.contains("You knocked out 1 player."),
		"results: show how many players you knocked out")
	var before: PackedStringArray = hud.feedback_texts()
	view.apply_bomb_hits({"matchId": "check", "tick": 6, "hits": [{"playerId": OTHER_ENEMY, "hp": 1}]})
	_check(hud.feedback_texts() == before, "notices: nothing new after the match ends")
	view.queue_free()
	await process_frame


func _player(id: int, squad: int, hp: int) -> Dictionary:
	return {"playerId": id, "squadId": squad, "x": id, "y": 1, "facing": "down", "hp": hp, "invulnerableUntilMs": 0}


func _knocked_out(id: int, squad: int, owner: int) -> Dictionary:
	var state := _player(id, squad, 0)
	state["knockout"] = {"cause": "bomb", "tick": 3, "bombId": 9, "ownerPlayerId": owner, "ownerSquadId": 1}
	return state


func _snapshot(tick: int, players: Array) -> Dictionary:
	return {"matchId": "check", "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50, "players": players.duplicate(true),
		"bombs": [], "explosions": [], "tileChanges": []}


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: ", what)
