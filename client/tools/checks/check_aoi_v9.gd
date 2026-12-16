## Checks binary snapshot version 9 (#366): decoding frames made by the server's encoder, the rules for what the client
## keeps between frames (SnapshotCodec.keep_aoi_entities), ghost_state deltas, and the spectate_target messages.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_aoi_v9.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const SnapshotCodec = preload("res://network/snapshot_codec.gd")

## Frames from server/src/snapshot-codec.js and what shared/snapshot-reader.js decodes them to. DELTA is the round trip
## frame of server/test/binary-snapshots.test.js on a 100x100 map, FULL a full 6x5 map at the end of a match, and WIDE a
## delta on a 300x300 map, which has more than 65,535 cells.
const DELTA_HEX := "091400000007000000000000000103df00020200020002050500020002080800020002001200000002000f277e01007201000400000003000300f401b0044301000200000005000500fa008a02040000ff00fe000002020002025e0105000000130000000400000002f88f0400000000000000ff0000020203004a0104000400d00701000202840301"
const DELTA_EXPECTED := '{"type":"snapshot","tick":20,"ackSeq":7,"players":[{"playerId":12,"squadId":3,"x":2,"y":2,"facing":"left","hp":2,"invulnerableUntilMs":1350,"powerUps":{"bombs":2,"range":3,"speed":0,"kick":false,"shield":true,"remote":false,"pierce":true,"bombPass":false,"throwGlove":false,"fastFuse":true},"curse":{"type":"slow","remainingMs":900}},{"playerId":15,"squadId":3,"x":5,"y":2,"facing":"left","hp":0,"invulnerableUntilMs":0,"knockout":{"cause":"bomb","tick":19,"bombId":4,"ownerPlayerId":12,"ownerSquadId":3}},{"playerId":18,"squadId":3,"x":8,"y":2,"facing":"left","hp":0,"invulnerableUntilMs":0}],"bombs":[{"bombId":4,"x":3,"y":3,"fuseRemainingMs":500,"fuseDurationMs":1200,"blastRange":3,"pierce":true}],"explosions":[{"explosionId":2,"x":5,"y":5,"remainingMs":250,"durationMs":650,"cells":[{"x":5,"y":5},{"x":4,"y":5},{"x":3,"y":5},{"x":5,"y":7}]}],"mapBaseTick":18,"aoi":true,"fullEntityState":true,"aliveIds":[10,11,12,13,14,16,17],"aliveCount":7,"tileChanges":{"1":"r","9999":"~"},"remainingMs":299000,"finalStage":false,"healCooldowns":[{"x":4,"y":4,"remainingMs":2000}]}'
const FULL_HEX := "09280000000c0000000000000002030300010001000001040003000302050004000101280000001e00232e2b7e626372736b706864787477662e2e2e2e2e2e2e2e2e2e2e2e2e2e00000000020001010000020000001e00000000000000ff000000000000000001010102010100020200000000"
const FULL_EXPECTED := '{"type":"snapshot","tick":40,"ackSeq":12,"players":[{"playerId":1,"squadId":1,"x":1,"y":1,"facing":"up","hp":3,"invulnerableUntilMs":0},{"playerId":2,"squadId":2,"x":4,"y":3,"facing":"right","hp":1,"invulnerableUntilMs":0},{"playerId":3,"squadId":2,"x":5,"y":4,"facing":"down","hp":0,"invulnerableUntilMs":0,"knockout":{"cause":"collapse","tick":30}}],"bombs":[],"explosions":[],"mapBaseTick":40,"aoi":true,"fullEntityState":false,"aliveIds":[1,2],"aliveCount":2,"fullTiles":"#.+~bcrskphdxtwf..............","remainingMs":0,"finalStage":true,"result":{"winnerSquadId":2,"reason":"last_squad"},"squadRank":2,"standings":[{"squadId":2,"rank":1},{"squadId":1,"rank":2}],"healCooldowns":[]}'
const WIDE_HEX := "090a0000000100000000000000000101002b012b01010009000000010000008f5f01002e000000000000e8030000000000000000ff000000000000"
const WIDE_EXPECTED := '{"type":"snapshot","tick":10,"ackSeq":1,"players":[{"playerId":7,"squadId":1,"x":299,"y":299,"facing":"down","hp":3,"invulnerableUntilMs":0}],"bombs":[],"explosions":[],"mapBaseTick":9,"aoi":true,"fullEntityState":false,"aliveIds":[7],"aliveCount":1,"tileChanges":{"89999":"."},"remainingMs":1000,"finalStage":false,"healCooldowns":[]}'

var _checks := 0
var _failures := 0


class SampleConnection:
	extends "res://network/connection.gd"

	var sent: Array[Dictionary] = []

	func send(message: Dictionary) -> bool:
		sent.append(message)
		return true


func _initialize() -> void:
	_check_golden_frames()
	_check_malformed_frames()
	_check_kept_entities()
	_check_missing_recipient()
	_check_connection()
	if _failures == 0:
		print("All %d version 9 checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_golden_frames() -> void:
	var delta_roster := _roster([[10, 1], [11, 2], [12, 3], [13, 1], [14, 2], [15, 3], [16, 1], [17, 2], [18, 3]])
	var delta := SnapshotCodec.decode(DELTA_HEX.hex_decode(), delta_roster, Vector2i(100, 100))
	_check(_same(delta, DELTA_EXPECTED), "golden: a delta frame decodes as the JavaScript reader does")
	_check(not delta.is_empty() and delta.players[2].hp == 0 and not delta.players[2].has("knockout"),
		"golden: a knocked-out player whose record the client has comes without it, with zero hearts from the mask")
	_check(delta.get("aliveMask") == PackedByteArray([0xdf, 0]), "alive mask preserves roster bits")
	var full := SnapshotCodec.decode(FULL_HEX.hex_decode(), _roster([[1, 1], [2, 2], [3, 2]]), Vector2i(6, 5))
	_check(_same(full, FULL_EXPECTED), "golden: a full map with every tile kind, a result and standings")
	var wide := SnapshotCodec.decode(WIDE_HEX.hex_decode(), _roster([[7, 1]]), Vector2i(300, 300))
	_check(_same(wide, WIDE_EXPECTED), "golden: maps over 65,535 cells use u32 counts and indexes")
	_check(not delta.is_empty() and delta.bombs[0].pierce == true and delta.bombs[0].blastRange == 3
		and not delta.bombs[0].has("blastCells"), "golden: bombs carry the blast range and pierce instead of cells")
	# Version 9 invulnerability is the time left: the deadline follows the tick rate.
	var slow := SnapshotCodec.decode(DELTA_HEX.hex_decode(), delta_roster, Vector2i(100, 100), 10)
	_check(not slow.is_empty() and slow.players[0].invulnerableUntilMs == 2000 + 350,
		"golden: invulnerableUntilMs is the tick's elapsedMs plus the time left")


func _check_malformed_frames() -> void:
	var roster := _roster([[10, 1], [11, 2], [12, 3], [13, 1], [14, 2], [15, 3], [16, 1], [17, 2], [18, 3]])
	var frame := DELTA_HEX.hex_decode()
	var broken := func(at: int, value: int) -> Dictionary:
		var copy := frame.duplicate()
		copy[at] = value
		return SnapshotCodec.decode(copy, roster, Vector2i(100, 100))
	_check(broken.call(13, 3).is_empty(), "malformed: result flag without result")
	_check(broken.call(16, 2).is_empty(), "malformed: an alive bit past the roster")
	_check(broken.call(15, 0xff ^ 0x04).is_empty(), "malformed: a living player's combat state but not in the mask")
	_check(broken.call(15, 0xff).is_empty(), "malformed: a knockout record for a player the mask lists alive")
	_check(broken.call(15 + 2 + 18 + 7 + 6 + 2 + 12, 0x80 | 3).is_empty(), "malformed: a reserved bomb bit")
	_check(SnapshotCodec.decode(frame.slice(0, frame.size() - 1), roster, Vector2i(100, 100)).is_empty(),
		"malformed: a truncated frame")
	_check(SnapshotCodec.decode(frame, roster, Vector2i(300, 300)).is_empty(),
		"malformed: a small-map frame read as a large map")


func _check_kept_entities() -> void:
	var kept := {}
	var squad := 1
	var me := _player(1, squad, 10, 10, 3)
	var mate := _player(2, squad, 40, 40, 3)
	var rival := _player(3, 2, 12, 10, 3)
	var fallen := _player(4, 2, 11, 11, 0)
	fallen["knockout"] = {"cause": "collapse", "tick": 1}
	var ghost := _player(5, 2, 13, 13, 0)
	ghost["knockout"] = {"cause": "collapse", "tick": 1}
	mate["curse"] = {"type": "slow", "remainingMs": 120}
	var first := _frame(1, true, [me, mate, rival, fallen, ghost], [1, 2, 3], [_explosion(9, 650)])
	SnapshotCodec.keep_aoi_entities(kept, first, squad, {5: {"playerId": 5, "mode": "ghost"}})
	_check(_ids(first.players) == [1, 2, 3, 4, 5], "kept: a full frame keeps everything it has")

	var bare_ghost := ghost.duplicate()
	bare_ghost.erase("knockout")
	var ghost_frame := _frame(2, false, [me.duplicate(), bare_ghost], [1, 2, 3], [])
	SnapshotCodec.keep_aoi_entities(kept, ghost_frame, squad, {5: {"playerId": 5, "mode": "ghost"}})
	_check(ghost_frame.players[1].get("knockout") == ghost.knockout, "kept: a knockout record is filled in from what was kept")

	var second := _frame(2, false, [me.duplicate()], [1, 2, 3], [])
	SnapshotCodec.keep_aoi_entities(kept, second, squad, {5: {"playerId": 5, "mode": "ghost"}})
	_check(_ids(second.knockedOutPlayers) == [4], "kept: the fallen list includes cached markers")
	_check(_ids(second.players) == [1, 2, 4], "kept: a squadmate and a knocked-out player stay, a rival and a rival ghost go")
	var kept_mate: Dictionary = second.players.filter(func(p: Dictionary) -> bool: return p.playerId == 2)[0]
	_check(kept_mate.curse.remainingMs == 70, "kept: a kept curse counts down")
	_check(second.explosions.size() == 1 and second.explosions[0].remainingMs == 600,
		"kept: an explosion stays, counting down, when frames leave it out")

	var third := _frame(4, false, [me.duplicate()], [1, 3], [])
	SnapshotCodec.keep_aoi_entities(kept, third, squad, {})
	_check(_ids(third.players) == [1, 4], "kept: a squadmate the mask no longer lists is dropped until a frame has them")
	_check(not third.players.any(func(p: Dictionary) -> bool: return p.has("curse")), "kept: an expired curse is dropped")

	var ended := _frame(14, false, [me.duplicate()], [1], [])
	SnapshotCodec.keep_aoi_entities(kept, ended, squad, {})
	_check(ended.explosions.is_empty(), "kept: an explosion ends when its time runs out")

	var reset := _frame(15, true, [me.duplicate()], [1], [])
	SnapshotCodec.keep_aoi_entities(kept, reset, squad, {})
	_check(_ids(reset.players) == [1], "kept: fullEntityState drops what was kept")

	var legacy := {"tick": 16, "elapsedMs": 800, "players": [rival.duplicate()], "explosions": []}
	SnapshotCodec.keep_aoi_entities(kept, legacy, squad, {})
	_check(_ids(legacy.players) == [3], "kept: other versions are left alone")


func _check_missing_recipient() -> void:
	var connection := SampleConnection.new()
	var delivered: Array[Dictionary] = []
	connection.message_received.connect(func(message: Dictionary) -> void: delivered.append(message))
	connection.player_id = 7
	var roster := _roster([[7, 1], [8, 1]])
	connection._on_match_start({"matchId": "wide", "map": {"width": 300, "height": 300},
		"resumeToken": "token", "roster": roster})
	connection._last_applied_tick = 9
	var frame := WIDE_HEX.hex_decode()
	connection._handle_binary(frame)
	_check(delivered.size() == 1 and connection._aoi_kept.players.has(7), "recipient: seed the cache")
	var kept := connection._aoi_kept.duplicate(true)
	connection._last_message_msec = -1
	frame.encode_u32(1, 11)
	# Remove the six-byte player record after the header and one-byte alive mask.
	var empty := frame.slice(0, 16) + frame.slice(22)
	empty[14] = 0
	_check(SnapshotCodec.decode(empty, roster, Vector2i(300, 300)).is_empty(), "recipient: reject zero records")
	frame[15] = 3
	frame[16] = 1
	_check(not SnapshotCodec.decode(frame, roster, Vector2i(300, 300)).is_empty(),
		"recipient: another player's record alone is structurally valid")
	for packet in [empty, frame]:
		connection._handle_binary(packet)
		_check(delivered.size() == 1 and connection._last_message_msec == -1 and connection.sent.is_empty()
			and connection._aoi_kept == kept, "recipient: drop invalid frame without changing connection state")
	connection.free()


func _check_connection() -> void:
	var connection := SampleConnection.new()
	var delivered: Array[Dictionary] = []
	connection.message_received.connect(func(message: Dictionary) -> void: delivered.append(message))
	connection.player_id = 2
	var start := {"matchId": "aoi", "map": {"width": 6, "height": 5}, "resumeToken": "token",
		"roster": [{"playerId": 1, "squadId": 1}, {"playerId": 2, "squadId": 2}, {"playerId": 3, "squadId": 2}]}
	connection._on_match_start(start)
	connection._ghost_controls = true
	_check(connection._match_squad_id == 2, "connection: the local squad comes from the roster")
	connection._handle_binary(FULL_HEX.hex_decode())
	_check(delivered.size() == 1 and delivered[0].get("aoi") == true and delivered[0].elapsedMs == 2000
		and _ids(delivered[0].players) == [1, 2, 3], "connection: delivers a version 9 snapshot with its kept entities")

	connection._handle_text('{"v":0,"type":"ghost_state","matchId":"aoi","tick":40,"players":[{"playerId":3,"mode":"choosing"}]}')
	connection._handle_text('{"v":0,"type":"ghost_state","matchId":"aoi","tick":41,"delta":true,' +
		'"players":[{"playerId":1,"mode":"ghost","wasGhost":true}]}')
	_check(connection._ghost_states.keys() == [3, 1] and connection._ghost_states[1].mode == "ghost"
		and connection._ghost_states[3].mode == "choosing", "connection: a ghost_state delta changes only its players")
	var before := connection._ghost_states
	connection._handle_text('{"v":0,"type":"ghost_state","matchId":"aoi","tick":42,"delta":true,' +
		'"players":[{"playerId":3,"mode":"spectating"}]}')
	_check(before[3].mode == "choosing" and connection._ghost_states[3].mode == "spectating",
		"connection: a delta leaves the ghost states that earlier snapshots refer to alone")
	connection._handle_text('{"v":0,"type":"ghost_state","matchId":"aoi","tick":43,"players":[]}')
	_check(connection._ghost_states.is_empty(), "connection: a full ghost_state replaces every entry")
	connection._handle_text('{"v":0,"type":"ghost_state","matchId":"aoi","tick":44,"delta":"yes","players":[]}')
	_check(connection._ghost_state_tick == 43, "connection: a delta that is not a boolean is malformed")

	connection.watch_player(3)
	connection.watch_player(3)
	_check(connection.sent == [{"type": "spectate_target", "targetPlayerId": 3}], "connection: watch_player sends changes only")
	connection._resume_deadline_msec = Time.get_ticks_msec() + 1000
	connection._on_match_start(start)
	_check(connection.sent.size() == 2 and connection.sent[1] == {"type": "spectate_target", "targetPlayerId": 3},
		"connection: a resume sends the watched player again")
	connection._on_match_start(start.merged({"matchId": "next"}, true))
	connection.watch_player(3)
	_check(connection.sent.size() == 3, "connection: a new match forgets the watched player")
	connection.free()


func _roster(entries: Array) -> Array[Dictionary]:
	var roster: Array[Dictionary] = []
	for entry: Array in entries:
		roster.append({"playerId": entry[0], "squadId": entry[1]})
	return roster


func _player(player_id: int, squad_id: int, x: int, y: int, hp: int) -> Dictionary:
	return {"playerId": player_id, "squadId": squad_id, "x": x, "y": y, "facing": "down", "hp": hp, "invulnerableUntilMs": 0}


func _explosion(explosion_id: int, remaining_ms: int) -> Dictionary:
	return {"explosionId": explosion_id, "x": 10, "y": 10, "remainingMs": remaining_ms, "durationMs": 650,
		"cells": [{"x": 10, "y": 10}]}


func _frame(tick: int, full: bool, players: Array, alive_ids: Array, explosions: Array) -> Dictionary:
	var typed_players: Array[Dictionary] = []
	typed_players.assign(players)
	var typed_explosions: Array[Dictionary] = []
	typed_explosions.assign(explosions)
	var typed_alive: Array[int] = []
	typed_alive.assign(alive_ids)
	return {"tick": tick, "elapsedMs": tick * 50, "aoi": true, "fullEntityState": full, "players": typed_players,
		"aliveIds": typed_alive, "aliveCount": typed_alive.size(), "explosions": typed_explosions, "bombs": []}


func _ids(players: Array) -> Array:
	var ids := players.map(func(player: Dictionary) -> int: return int(player.playerId))
	ids.sort()
	return ids


## Compares a decoded snapshot with the JavaScript reader's JSON: both go through JSON, so numbers compare as numbers.
func _same(decoded: Dictionary, expected: String) -> bool:
	var copy := decoded.duplicate()
	copy.erase("aliveMask")
	return not decoded.is_empty() and JSON.parse_string(JSON.stringify(copy)) == JSON.parse_string(expected)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAILED: %s" % what)
