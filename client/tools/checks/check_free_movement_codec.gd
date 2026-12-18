## Checks the client network side of free movement (#360, #363): binary snapshot version 8 and version 9 with
## the freeMove header bit, rejection of out-of-range/off-lane positions and reserved bits, backward compatibility
## with version 7 and plain version 9, match_start.movement validation, JSON snapshot free-movement player fields,
## input message building with optional move2/tick, and Connection's REQUEST_FREE_MOVEMENT query gate.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_free_movement_codec.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const SnapshotCodec = preload("res://network/snapshot_codec.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")
const ConnectionScript = preload("res://network/connection.gd")

## Reference frames from server/src/snapshot-codec.js (100x8 map, 3 players, tick 2, ackSeq 1, delta [3,'c'],
## healCooldown (1,2,300), curse slow 500ms on slot 0) so our byte-by-byte builder matches the server encoder.
const SERVER_V7_HEX := "07020000000100000000000000030006000300030100000000020263000700000001000000010000000300000063000000000000e8030000000000000000ff000000010002002c0101000002f40101"
const SERVER_V8_HEX := "0802000000010000000000000003002805d0020701000077000a02d05c9006000001000000010000000300000063000000000000e8030000000000000000ff000000010002002c0101000002f40101"
const SERVER_V9_GRID_HEX := "0902000000010000000000000001020700060003000302630007000000010000000100030063000000000000e8030000000000000000ff000000010002002c0101000002f40101"
const SERVER_V9_FREE_HEX := "09020000000100000000000000050207002805d0020702d05c90060000010000000100030063000000000000e8030000000000000000ff000000010002002c0101000002f40101"

const MAP_SIZE := Vector2i(100, 8)

var _checks := 0
var _failures := 0


class SampleConnection:
	extends "res://network/connection.gd"

	var sent: Array[Dictionary] = []

	func send(message: Dictionary) -> bool:
		sent.append(message)
		return true


func _initialize() -> void:
	_check_tile_of()
	_check_v8_decoding()
	_check_v9_free_decoding()
	_check_v7_and_plain_v9_compat()
	_check_binary_rejections()
	_check_keep_aoi_free_fields()
	_check_protocol_match_start_movement()
	_check_protocol_json_snapshot_free_fields()
	_check_input_message_building()
	_check_connection_free_movement()
	if _failures == 0:
		print("All %d free movement codec checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_tile_of() -> void:
	_check(SnapshotCodec.tile_of(0) == 0, "tile_of: 0 -> 0")
	_check(SnapshotCodec.tile_of(119) == 0, "tile_of: 119 -> 0")
	_check(SnapshotCodec.tile_of(120) == 1, "tile_of: 120 -> 1 (halfway rounds to +x/+y)")
	_check(SnapshotCodec.tile_of(1319) == 5, "tile_of: 1319 -> 5")
	_check(SnapshotCodec.tile_of(1320) == 6, "tile_of: 1320 -> 6")
	_check(SnapshotCodec.tile_of(23760) == 99, "tile_of: 23760 (99*240) -> 99")
	_check(SnapshotCodec.tile_of(65280) == 272, "tile_of: 65280 (272*240) -> 272")
	_check(SnapshotCodec.tile_of(-120) == 0, "tile_of: -120 -> 0")
	_check(SnapshotCodec.tile_of(-121) == -1, "tile_of: -121 -> -1")


func _check_v8_decoding() -> void:
	var roster := _roster([[10, 1], [11, 1], [12, 1]])
	var built := _build_v7_or_v8_delta(8, [
		{"slot": 0, "x": 1320, "y": 720, "flags": 3 | 4}, # right, moving
		{"slot": 1, "x": 0, "y": 119, "flags": 2 | 8}, # left, pushing
		{"slot": 2, "x": 23760, "y": 1680, "flags": 0}, # up, still
	])
	_check(built == SERVER_V8_HEX.hex_decode(), "v8: byte-by-byte frame matches server snapshot-codec.js")
	var decoded := SnapshotCodec.decode(built, roster, MAP_SIZE)
	_check(not decoded.is_empty(), "v8: decodes valid delta frame")
	_check(decoded.get("tick") == 2 and decoded.get("ackSeq") == 1, "v8: header tick and ackSeq")
	_check(not decoded.has("aoi"), "v8: does not set aoi")
	_check(decoded.players.size() == 3, "v8: decodes all 3 players")
	var p0: Dictionary = decoded.players[0]
	_check(p0.playerId == 10 and p0.squadId == 1 and p0.px == 1320 and p0.py == 720
		and p0.x == 6 and p0.y == 3 and p0.facing == "right" and p0.moving == true and p0.pushing == false
		and p0.hp == 3 and p0.invulnerableUntilMs == 0 and p0.get("curse") == {"type": "slow", "remainingMs": 500},
		"v8: player 0 fields, centre tile rounding, moving flag and curse")
	var p1: Dictionary = decoded.players[1]
	_check(p1.playerId == 11 and p1.px == 0 and p1.py == 119 and p1.x == 0 and p1.y == 0
		and p1.facing == "left" and p1.moving == false and p1.pushing == true,
		"v8: player 1 boundary position (0, 119) and pushing flag")
	var p2: Dictionary = decoded.players[2]
	_check(p2.playerId == 12 and p2.px == 23760 and p2.py == 1680 and p2.x == 99 and p2.y == 7
		and p2.facing == "up" and p2.moving == false and p2.pushing == false,
		"v8: player 2 max corner ((w-1)*240, (h-1)*240)")
	_check(decoded.tileChanges == {3: "c"}, "v8: map delta preserved")
	_check(decoded.healCooldowns == [{"x": 1, "y": 2, "remainingMs": 300}], "v8: heal cooldowns preserved")
	_check(decoded.remainingMs == 1000 and decoded.finalStage == false, "v8: match state preserved")

	# Full-map v8 frame with facing down (1) and both moving/pushing bits off/on check + power-ups + knockout.
	var full_v8 := _build_v8_full_with_result()
	var full_decoded := SnapshotCodec.decode(full_v8, _roster([[1, 1], [2, 2]]), Vector2i(3, 2))
	_check(not full_decoded.is_empty(), "v8 full: decodes full map with result, standings, powerUps and knockout")
	_check(full_decoded.get("fullTiles") == ".#+~bc", "v8 full: fullTiles decoded")
	_check(full_decoded.players[0].px == 240 and full_decoded.players[0].py == 120
		and full_decoded.players[0].x == 1 and full_decoded.players[0].y == 1
		and full_decoded.players[0].facing == "down" and full_decoded.players[0].moving == true
		and full_decoded.players[0].get("powerUps", {}).get("bombPass") == true,
		"v8 full: living player px/py/x/y/facing/moving and powerUps")
	_check(full_decoded.players[1].px == 480 and full_decoded.players[1].py == 240
		and full_decoded.players[1].x == 2 and full_decoded.players[1].y == 1
		and full_decoded.players[1].hp == 0 and full_decoded.players[1].get("knockout") == {"cause": "collapse", "tick": 5},
		"v8 full: knocked-out player retains px/py and knockout record")
	_check(full_decoded.get("result") == {"winnerSquadId": 1, "reason": "last_squad"}
		and full_decoded.get("squadRank") == 1, "v8 full: result and squadRank")


func _check_v9_free_decoding() -> void:
	var roster := _roster([[10, 1], [11, 1], [12, 1]])
	var built := _build_v9_delta(0x01 | 0x04, 0x07, [
		{"slot": 0, "x": 1320, "y": 720, "flags": 3 | 4},
		{"slot": 2, "x": 23760, "y": 1680, "flags": 0},
	])
	_check(built == SERVER_V9_FREE_HEX.hex_decode(), "v9-free: byte-by-byte frame matches server snapshot-codec.js")
	var decoded := SnapshotCodec.decode(built, roster, MAP_SIZE)
	_check(not decoded.is_empty(), "v9-free: decodes valid frame with freeMove bit (0x04)")
	_check(decoded.get("aoi") == true and decoded.get("fullEntityState") == true, "v9-free: aoi and fullEntityState")
	_check(decoded.aliveIds == [10, 11, 12] and decoded.aliveCount == 3, "v9-free: alive mask decoded")
	_check(decoded.players.size() == 2, "v9-free: carries 2 players")
	_check(decoded.players[0].px == 1320 and decoded.players[0].py == 720
		and decoded.players[0].x == 6 and decoded.players[0].y == 3
		and decoded.players[0].facing == "right" and decoded.players[0].moving == true
		and decoded.players[0].pushing == false and decoded.players[0].get("curse") == {"type": "slow", "remainingMs": 500},
		"v9-free: player 0 free-movement fields and curse")
	_check(decoded.players[1].px == 23760 and decoded.players[1].py == 1680
		and decoded.players[1].x == 99 and decoded.players[1].y == 7
		and decoded.players[1].facing == "up" and decoded.players[1].moving == false
		and decoded.players[1].pushing == false,
		"v9-free: player 2 free-movement fields")

	# v9-free with hasResult (0x02) + freeMove (0x04) + fullEntityState (0x01) = 0x07.
	var v9_result := _build_v9_free_result()
	var res_decoded := SnapshotCodec.decode(v9_result, _roster([[1, 1], [2, 2]]), Vector2i(3, 2))
	_check(not res_decoded.is_empty() and res_decoded.get("aoi") == true
		and res_decoded.get("result") == {"winnerSquadId": 1, "reason": "last_squad"}
		and res_decoded.players[0].px == 120 and res_decoded.players[0].py == 240
		and res_decoded.players[0].x == 1 and res_decoded.players[0].y == 1
		and res_decoded.players[1].hp == 0 and res_decoded.players[1].px == 480 and res_decoded.players[1].py == 0,
		"v9-free: combined fullEntityState|hasResult|freeMove (0x07) decodes cleanly")


func _check_v7_and_plain_v9_compat() -> void:
	var roster := _roster([[10, 1], [11, 1], [12, 1]])
	var v7_built := _build_v7_or_v8_delta(7, [
		{"slot": 0, "x": 6, "y": 3, "flags": 3},
		{"slot": 1, "x": 0, "y": 0, "flags": 2},
		{"slot": 2, "x": 99, "y": 7, "flags": 0},
	])
	_check(v7_built == SERVER_V7_HEX.hex_decode(), "v7: byte-by-byte frame matches server snapshot-codec.js")
	var v7 := SnapshotCodec.decode(v7_built, roster, MAP_SIZE)
	_check(not v7.is_empty() and v7.players.size() == 3, "v7: still decodes")
	_check(v7.players[0].x == 6 and v7.players[0].y == 3 and v7.players[0].facing == "right"
		and not v7.players[0].has("px") and not v7.players[0].has("py")
		and not v7.players[0].has("moving") and not v7.players[0].has("pushing"),
		"v7: grid player has tile coords and no free-movement keys")

	var v9_built := _build_v9_delta(0x01, 0x07, [
		{"slot": 0, "x": 6, "y": 3, "flags": 3},
		{"slot": 2, "x": 99, "y": 7, "flags": 0},
	])
	_check(v9_built == SERVER_V9_GRID_HEX.hex_decode(), "v9-grid: byte-by-byte frame matches server snapshot-codec.js")
	var v9 := SnapshotCodec.decode(v9_built, roster, MAP_SIZE)
	_check(not v9.is_empty() and v9.get("aoi") == true and v9.players.size() == 2, "v9-grid: still decodes")
	_check(v9.players[0].x == 6 and v9.players[0].y == 3 and v9.players[0].facing == "right"
		and not v9.players[0].has("px") and not v9.players[0].has("py")
		and not v9.players[0].has("moving") and not v9.players[0].has("pushing"),
		"v9-grid: plain v9 player has no free-movement keys")

	# Plain v9 and v7 still reject facing >= 4 (moving/pushing bits not allowed without freeMove).
	var bad_v7 := v7_built.duplicate()
	bad_v7[14 + 5] = 4
	_check(SnapshotCodec.decode(bad_v7, roster, MAP_SIZE).is_empty(), "v7: rejects player flags >= 4")
	var bad_v9 := v9_built.duplicate()
	bad_v9[16 + 5] = 4
	_check(SnapshotCodec.decode(bad_v9, roster, MAP_SIZE).is_empty(), "v9-grid: rejects player flags >= 4 without freeMove bit")


func _check_binary_rejections() -> void:
	var roster := _roster([[10, 1], [11, 1], [12, 1]])
	for version: int in [8, 9]:
		var base := SERVER_V8_HEX.hex_decode() if version == 8 else SERVER_V9_FREE_HEX.hex_decode()
		var player_start := 14 if version == 8 else 16
		var label := "v%d-free" % version

		var bad_px := base.duplicate()
		bad_px.encode_u16(player_start + 1, (MAP_SIZE.x - 1) * 240 + 1)
		_check(SnapshotCodec.decode(bad_px, roster, MAP_SIZE).is_empty(), "%s: rejects px > (width - 1) * 240" % label)

		var bad_py := base.duplicate()
		bad_py.encode_u16(player_start + 3, (MAP_SIZE.y - 1) * 240 + 1)
		_check(SnapshotCodec.decode(bad_py, roster, MAP_SIZE).is_empty(), "%s: rejects py > (height - 1) * 240" % label)

		var off_lane := base.duplicate()
		off_lane.encode_u16(player_start + 3, 840) # px=1320, py=840 (four-tile intersection)
		var decoded_off := SnapshotCodec.decode(off_lane, roster, MAP_SIZE)
		_check(not decoded_off.is_empty() and decoded_off.players[0].px == 1320 and decoded_off.players[0].py == 840,
			"%s: accepts off-lane four-tile intersection" % label)

		for bit: int in [0x10, 0x20, 0x40, 0x80]:
			var bad_pflags := base.duplicate()
			bad_pflags[player_start + 5] = bad_pflags[player_start + 5] | bit
			_check(SnapshotCodec.decode(bad_pflags, roster, MAP_SIZE).is_empty(),
				"%s: rejects reserved player flag bit 0x%02x" % [label, bit])

		var bad_slot := base.duplicate()
		bad_slot[player_start] = 3
		_check(SnapshotCodec.decode(bad_slot, roster, MAP_SIZE).is_empty(), "%s: rejects out-of-range rosterIndex" % label)

		var dup_slot := base.duplicate()
		dup_slot[player_start + 6] = 0
		_check(SnapshotCodec.decode(dup_slot, roster, MAP_SIZE).is_empty(), "%s: rejects duplicate rosterIndex" % label)

		_check(SnapshotCodec.decode(base.slice(0, base.size() - 1), roster, MAP_SIZE).is_empty(),
			"%s: rejects truncated frame" % label)

		if version == 9:
			for hbit: int in [0x08, 0x10, 0x20, 0x40, 0x80]:
				var bad_hflags := base.duplicate()
				bad_hflags[13] = bad_hflags[13] | hbit
				_check(SnapshotCodec.decode(bad_hflags, roster, MAP_SIZE).is_empty(),
					"v9-free: rejects reserved header flag bit 0x%02x" % hbit)

	var bad_ver := SERVER_V8_HEX.hex_decode()
	bad_ver[0] = 10
	_check(SnapshotCodec.decode(bad_ver, roster, MAP_SIZE).is_empty(), "codec: rejects unknown version 10")


func _check_keep_aoi_free_fields() -> void:
	var kept := {}
	var me := {
		"playerId": 10, "squadId": 1, "x": 6, "y": 3, "px": 1320, "py": 720,
		"facing": "right", "moving": true, "pushing": false, "hp": 3, "invulnerableUntilMs": 0,
	}
	var mate := {
		"playerId": 11, "squadId": 1, "x": 2, "y": 4, "px": 480, "py": 900,
		"facing": "down", "moving": true, "pushing": false, "hp": 3, "invulnerableUntilMs": 0,
	}
	var p_first: Array[Dictionary] = [me, mate]
	var e_empty: Array[Dictionary] = []
	var alive: Array[int] = [10, 11]
	var first := {
		"tick": 2, "elapsedMs": 100, "aoi": true, "fullEntityState": true,
		"players": p_first, "aliveIds": alive, "aliveCount": 2, "explosions": e_empty, "bombs": [],
	}
	SnapshotCodec.keep_aoi_entities(kept, first, 1, {})
	var p_second: Array[Dictionary] = [me.duplicate()]
	var second := {
		"tick": 3, "elapsedMs": 150, "aoi": true, "fullEntityState": false,
		"players": p_second, "aliveIds": alive, "aliveCount": 2, "explosions": e_empty.duplicate(), "bombs": [],
	}
	SnapshotCodec.keep_aoi_entities(kept, second, 1, {})
	var retained: Array = second.players.filter(func(p: Dictionary) -> bool: return p.playerId == 11)
	_check(retained.size() == 1 and retained[0].get("px") == 480 and retained[0].get("py") == 900
		and retained[0].get("moving") == true and retained[0].get("pushing") == false,
		"keep_aoi_entities: retains px, py, moving and pushing on kept squadmates")


func _check_protocol_match_start_movement() -> void:
	# Grid mode: no movement field.
	var grid_start := _base_match_start()
	_check(ProtocolV0.decode_fields(grid_start, Vector2i.ZERO) and not grid_start.has("movement"),
		"protocol: match_start without movement is valid (grid mode)")

	# Full free movement object as parsed from JSON (floats).
	var free_start := _round_trip(_base_match_start().merged({
		"movement": {
			"mode": "free",
			"unitsPerTile": 240,
			"maxUnitsPerTick": 144,
			"colliderRadius": 90,
			"nudgeReach": 90,
			"move2Fallback": true,
			"hurtRadius": 48,
		}
	}))
	_check(ProtocolV0.decode_fields(free_start, Vector2i.ZERO), "protocol: valid match_start.movement accepted")
	var mv: Dictionary = free_start.get("movement", {})
	_check(mv.get("mode") == "free"
		and mv.get("unitsPerTile") is int and mv.unitsPerTile == 240
		and mv.get("maxUnitsPerTick") is int and mv.maxUnitsPerTick == 144
		and mv.get("colliderRadius") is int and mv.colliderRadius == 90
		and mv.get("nudgeReach") is int and mv.nudgeReach == 90
		and mv.get("move2Fallback") is bool and mv.move2Fallback == true
		and mv.get("hurtRadius") is int and mv.hurtRadius == 48,
		"protocol: match_start.movement converts numbers to int and exposes every field")

	# Boundary values at both ends of each range.
	var min_bounds := _round_trip(_base_match_start().merged({
		"movement": {
			"mode": "free", "unitsPerTile": 240, "maxUnitsPerTick": 1,
			"colliderRadius": 1, "nudgeReach": 0, "move2Fallback": false, "hurtRadius": 0,
		}
	}))
	_check(ProtocolV0.decode_fields(min_bounds, Vector2i.ZERO)
		and min_bounds.movement.maxUnitsPerTick == 1 and min_bounds.movement.colliderRadius == 1
		and min_bounds.movement.nudgeReach == 0
		and min_bounds.movement.move2Fallback == false and min_bounds.movement.hurtRadius == 0,
		"protocol: match_start.movement accepts lower range bounds")

	var max_bounds := _round_trip(_base_match_start().merged({
		"movement": {
			"mode": "free", "unitsPerTile": 240, "maxUnitsPerTick": 239,
			"colliderRadius": 120, "nudgeReach": 120, "move2Fallback": true, "hurtRadius": 120,
		}
	}))
	_check(ProtocolV0.decode_fields(max_bounds, Vector2i.ZERO)
		and max_bounds.movement.maxUnitsPerTick == 239 and max_bounds.movement.colliderRadius == 120
		and max_bounds.movement.nudgeReach == 120
		and max_bounds.movement.hurtRadius == 120,
		"protocol: match_start.movement accepts upper range bounds")

	# Default values filled when optional fields are omitted.
	var defaults_only := _round_trip(_base_match_start().merged({
		"movement": {"mode": "free", "unitsPerTile": 240}
	}))
	_check(ProtocolV0.decode_fields(defaults_only, Vector2i.ZERO)
		and defaults_only.movement.maxUnitsPerTick == 144
		and defaults_only.movement.colliderRadius == 90
		and defaults_only.movement.nudgeReach == 90
		and defaults_only.movement.move2Fallback == true
		and defaults_only.movement.hurtRadius == 12,
		"protocol: match_start.movement applies spec defaults when optional settings are omitted")

	# Invalid movement objects.
	var invalid_movements: Array = [
		"free",
		null,
		{},
		{"mode": "grid", "unitsPerTile": 240},
		{"mode": "free"},
		{"mode": "free", "unitsPerTile": 120},
		{"mode": "free", "unitsPerTile": 240.5},
		{"mode": "free", "unitsPerTile": "240"},
		{"mode": "free", "unitsPerTile": 240, "maxUnitsPerTick": 0},
		{"mode": "free", "unitsPerTile": 240, "maxUnitsPerTick": 240},
		{"mode": "free", "unitsPerTile": 240, "maxUnitsPerTick": 10.5},
		{"mode": "free", "unitsPerTile": 240, "maxUnitsPerTick": null},
		{"mode": "free", "unitsPerTile": 240, "colliderRadius": 0},
		{"mode": "free", "unitsPerTile": 240, "colliderRadius": 121},
		{"mode": "free", "unitsPerTile": 240, "nudgeReach": -1},
		{"mode": "free", "unitsPerTile": 240, "nudgeReach": 121},
		{"mode": "free", "unitsPerTile": 240, "nudgeReach": null},
		{"mode": "free", "unitsPerTile": 240, "move2Fallback": 1},
		{"mode": "free", "unitsPerTile": 240, "move2Fallback": "true"},
		{"mode": "free", "unitsPerTile": 240, "move2Fallback": null},
		{"mode": "free", "unitsPerTile": 240, "hurtRadius": -1},
		{"mode": "free", "unitsPerTile": 240, "hurtRadius": 121},
		{"mode": "free", "unitsPerTile": 240, "hurtRadius": null},
	]
	for bad: Variant in invalid_movements:
		var msg := _round_trip(_base_match_start().merged({"movement": bad}))
		_check(not ProtocolV0.decode_fields(msg, Vector2i.ZERO),
			"protocol: rejects invalid match_start.movement %s" % [bad])


func _check_protocol_json_snapshot_free_fields() -> void:
	var size := Vector2i(10, 8)
	var grid_snap := _round_trip(_base_json_snapshot([{
		"playerId": 1, "squadId": 1, "x": 2, "y": 3, "facing": "down", "hp": 3, "invulnerableUntilMs": 0,
	}]))
	_check(ProtocolV0.decode_fields(grid_snap, size) and not grid_snap.players[0].has("px"),
		"protocol json snapshot: grid player without free fields still decodes")

	var free_snap := _round_trip(_base_json_snapshot([{
		"playerId": 1, "squadId": 1, "x": 2, "y": 3, "facing": "right", "hp": 3, "invulnerableUntilMs": 0,
		"px": 540, "py": 780, "moving": true, "pushing": false,
	}]))
	_check(ProtocolV0.decode_fields(free_snap, size), "protocol json snapshot: free 2D off-lane player decodes")
	var fp: Dictionary = free_snap.players[0]
	_check(fp.px is int and fp.px == 540 and fp.py is int and fp.py == 780
		and fp.moving == true and fp.pushing == false,
		"protocol json snapshot: converts px/py to int and preserves moving/pushing")

	var invalid_players: Array[Dictionary] = [
		{"playerId": 1, "squadId": 1, "x": 2, "y": 3, "facing": "right", "px": 480}, # missing py
		{"playerId": 1, "squadId": 1, "x": 2, "y": 3, "facing": "right", "py": 720}, # missing px
		{"playerId": 1, "squadId": 1, "x": 2, "y": 3, "facing": "right", "px": -1, "py": 720},
		{"playerId": 1, "squadId": 1, "x": 2, "y": 3, "facing": "right", "px": 9 * 240 + 1, "py": 0},
		{"playerId": 1, "squadId": 1, "x": 2, "y": 3, "facing": "right", "px": 0, "py": 7 * 240 + 1},
		{"playerId": 1, "squadId": 1, "x": 2, "y": 3, "facing": "right", "px": 480.5, "py": 720},
		{"playerId": 1, "squadId": 1, "x": 2, "y": 3, "facing": "right", "px": 480, "py": 720, "moving": 1},
		{"playerId": 1, "squadId": 1, "x": 2, "y": 3, "facing": "right", "px": 480, "py": 720, "pushing": "no"},
	]
	for bad_player: Dictionary in invalid_players:
		var bad_snap := _round_trip(_base_json_snapshot([bad_player]))
		_check(not ProtocolV0.decode_fields(bad_snap, size),
			"protocol json snapshot: rejects invalid free player %s" % [bad_player])


func _check_input_message_building() -> void:
	var grid_msg := ProtocolV0.build_input(1, "up", false)
	_check(grid_msg == {"type": "input", "seq": 1, "move": "up", "placeBomb": false}
		and not grid_msg.has("detonate") and not grid_msg.has("throwBomb")
		and not grid_msg.has("move2") and not grid_msg.has("tick"),
		"input builder: grid-mode message omits optional fields")
	_check(JSON.stringify(grid_msg) == JSON.stringify({"type": "input", "seq": 1, "move": "up", "placeBomb": false}),
		"input builder: grid-mode JSON is byte-identical to today")

	var none_move2 := ProtocolV0.build_input(2, "left", true, false, false, "none", -1)
	_check(not none_move2.has("move2") and not none_move2.has("tick")
		and none_move2.move == "left" and none_move2.placeBomb == true,
		"input builder: omits move2 when 'none' and tick when -1")

	var free_msg := ProtocolV0.build_input(3, "right", false, true, true, "up", 42)
	_check(free_msg == {
		"type": "input", "seq": 3, "move": "right", "placeBomb": false,
		"detonate": true, "throwBomb": true, "move2": "up", "tick": 42,
	}, "input builder: includes move2, tick, detonate and throwBomb when set")

	var tick_zero := ProtocolV0.build_input(4, "none", false, false, false, "", 0)
	_check(tick_zero.get("tick") == 0 and not tick_zero.has("move2"),
		"input builder: includes tick 0 while omitting empty move2")


func _check_connection_free_movement() -> void:
	_check(ConnectionScript.REQUEST_FREE_MOVEMENT == true,
		"connection: REQUEST_FREE_MOVEMENT defaults to true")
	var default_url := ConnectionScript._build_socket_url("ws://127.0.0.1:3000/ws")
	_check(default_url.contains("snapshot=binary-v2") and default_url.contains("&aoi=1&skills=1&freeMove=1"),
		"connection: default socket URL includes freeMove=1 when REQUEST_FREE_MOVEMENT is true")
	var disabled_url := ConnectionScript._build_socket_url("ws://127.0.0.1:3000/ws", false)
	_check(not disabled_url.contains("freeMove=1") and disabled_url.contains("aoi=1"),
		"connection: socket URL omits freeMove=1 when disabled")
	var custom_url := ConnectionScript._build_socket_url("ws://127.0.0.1:3000/ws?snapshot=binary-v2&curses=1", true)
	_check(not custom_url.contains("freeMove=1"),
		"connection: leaves custom snapshot= query untouched")

	var connection := SampleConnection.new()
	var delivered: Array[Dictionary] = []
	connection.message_received.connect(func(message: Dictionary) -> void: delivered.append(message))
	connection.player_id = 10
	var start_json := JSON.stringify({
		"v": 0, "type": "match_start", "matchId": "free-match", "tick": 0, "resumeToken": "tok",
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y},
		"roster": [
			{"playerId": 10, "squadId": 1, "displayName": "A"},
			{"playerId": 11, "squadId": 1, "displayName": "B"},
			{"playerId": 12, "squadId": 1, "displayName": "C"},
		],
		"movement": {
			"mode": "free", "unitsPerTile": 240, "maxUnitsPerTick": 144,
			"nudgeReach": 120, "move2Fallback": true, "hurtRadius": 48,
		},
	})
	connection._handle_text(start_json)
	_check(delivered.size() == 1 and delivered[0].type == "match_start"
		and delivered[0].get("movement", {}).get("mode") == "free"
		and delivered[0].movement.maxUnitsPerTick is int and delivered[0].movement.maxUnitsPerTick == 144,
		"connection: delivers match_start with validated movement dictionary intact")

	connection._last_applied_tick = 1
	connection._handle_binary(SERVER_V8_HEX.hex_decode())
	_check(delivered.size() == 2 and delivered[1].players[0].px == 1320 and delivered[1].players[0].x == 6
		and delivered[1].players[0].moving == true,
		"connection: decodes and delivers binary v8 snapshot")

	connection._handle_binary(SERVER_V9_FREE_HEX.hex_decode())
	_check(delivered.size() == 3 and delivered[2].get("aoi") == true
		and delivered[2].players[0].px == 1320 and delivered[2].players[0].py == 720,
		"connection: decodes and delivers binary v9-free snapshot")

	# Offline send_input returns false without advancing _input_seq.
	_check(not connection.send_input("right", false, false, false, "up", 5) and connection.get_input_seq() == 0,
		"connection: send_input accepts move2/tick and returns false when socket is closed")
	connection.free()


func _build_v7_or_v8_delta(version: int, players: Array) -> PackedByteArray:
	var out := PackedByteArray()
	_push_u8(out, version)
	_push_u32(out, 2) # tick
	_push_u64(out, 1) # ackSeq
	_push_u8(out, players.size())
	for p: Dictionary in players:
		_push_u8(out, p.slot)
		_push_u16(out, p.x)
		_push_u16(out, p.y)
		_push_u8(out, p.flags)
	# Map header: delta mode=0, baseTick=1, tileCount=1
	_push_u8(out, 0)
	_push_u32(out, 1)
	_push_u32(out, 1)
	# Delta entry: index=3, tile='c' (99)
	_push_u32(out, 3)
	_push_u8(out, 99)
	# Combat: 0 bombs, 0 explosions, 0 player states
	_push_u16(out, 0)
	_push_u16(out, 0)
	_push_u16(out, 0)
	# Match state: remainingMs=1000, currentInset=0, nextInset=0, finalStage=0, reason=0, winner=255
	_push_u32(out, 1000)
	_push_u16(out, 0)
	_push_u16(out, 0)
	_push_u8(out, 0)
	_push_u8(out, 0)
	_push_u8(out, 255)
	# Rank=0, standings count=0, powerUps count=0
	_push_u8(out, 0)
	_push_u8(out, 0)
	_push_u8(out, 0)
	# Heal cooldowns: (1, 2, 300), count=1
	_push_u16(out, 1)
	_push_u16(out, 2)
	_push_u16(out, 300)
	_push_u16(out, 1)
	# Curses: slot 0, slow (2), 500ms, count=1
	_push_u8(out, 0)
	_push_u8(out, 2)
	_push_u16(out, 500)
	_push_u8(out, 1)
	return out


func _build_v9_delta(header_flags: int, alive_mask_byte: int, players: Array) -> PackedByteArray:
	var out := PackedByteArray()
	_push_u8(out, 9)
	_push_u32(out, 2) # tick
	_push_u64(out, 1) # ackSeq
	_push_u8(out, header_flags)
	_push_u8(out, players.size())
	_push_u8(out, alive_mask_byte)
	for p: Dictionary in players:
		_push_u8(out, p.slot)
		_push_u16(out, p.x)
		_push_u16(out, p.y)
		_push_u8(out, p.flags)
	# Small map header (7 bytes): delta mode=0, baseTick=1, tileCount=1 (u16)
	_push_u8(out, 0)
	_push_u32(out, 1)
	_push_u16(out, 1)
	# Small map delta entry (3 bytes): index=3 (u16), tile='c'
	_push_u16(out, 3)
	_push_u8(out, 99)
	# Combat: 0 bombs, 0 explosions, 0 player states
	_push_u16(out, 0)
	_push_u16(out, 0)
	_push_u16(out, 0)
	# Match state + rank + standings + powerUps
	_push_u32(out, 1000)
	_push_u16(out, 0)
	_push_u16(out, 0)
	_push_u8(out, 0)
	_push_u8(out, 0)
	_push_u8(out, 255)
	_push_u8(out, 0)
	_push_u8(out, 0)
	_push_u8(out, 0)
	# Heal cooldowns: (1, 2, 300), count=1
	_push_u16(out, 1)
	_push_u16(out, 2)
	_push_u16(out, 300)
	_push_u16(out, 1)
	# Curses: slot 0, slow (2), 500ms, count=1
	_push_u8(out, 0)
	_push_u8(out, 2)
	_push_u16(out, 500)
	_push_u8(out, 1)
	return out


func _build_v8_full_with_result() -> PackedByteArray:
	var out := PackedByteArray()
	_push_u8(out, 8)
	_push_u32(out, 10) # tick
	_push_u64(out, 3) # ackSeq
	_push_u8(out, 2) # playerCount
	# Player 0: px=240, py=120 -> tile (1, 1), facing down (1) | moving (4) = 5
	_push_u8(out, 0)
	_push_u16(out, 240)
	_push_u16(out, 120)
	_push_u8(out, 1 | 4)
	# Player 1: px=480, py=240 -> tile (2, 1), facing up (0)
	_push_u8(out, 1)
	_push_u16(out, 480)
	_push_u16(out, 240)
	_push_u8(out, 0)
	# Full map 3x2: ".#+~bc"
	_push_u8(out, 1)
	_push_u32(out, 10)
	_push_u32(out, 6)
	out.append_array(".#+~bc".to_ascii_buffer())
	# Combat: 0 bombs, 0 explosions, 1 knocked-out player (slot 1, collapse at tick 5)
	_push_u16(out, 0)
	_push_u16(out, 0)
	_push_u16(out, 1)
	_push_u8(out, 1)
	_push_u8(out, 0)
	_push_u64(out, 0)
	_push_u32(out, 5)
	_push_u32(out, 0)
	_push_u8(out, 255)
	# Match state: remainingMs=0, insets=0, finalStage=1, reason=1 (last_squad), winnerSlot=0
	_push_u32(out, 0)
	_push_u16(out, 0)
	_push_u16(out, 0)
	_push_u8(out, 1)
	_push_u8(out, 1)
	_push_u8(out, 0)
	# Rank=1, standings: [(slot 0, rank 1), (slot 1, rank 2)], count=2
	_push_u8(out, 1)
	_push_u8(out, 0)
	_push_u8(out, 1)
	_push_u8(out, 1)
	_push_u8(out, 2)
	_push_u8(out, 2)
	# Power-ups: slot 0 has bombPass (0x10), count=1
	_push_u8(out, 0)
	_push_u8(out, 1)
	_push_u8(out, 1)
	_push_u8(out, 0)
	_push_u8(out, 0x10)
	_push_u8(out, 1)
	# Heal count=0, curse count=0
	_push_u16(out, 0)
	_push_u8(out, 0)
	return out


func _build_v9_free_result() -> PackedByteArray:
	var out := PackedByteArray()
	_push_u8(out, 9)
	_push_u32(out, 10)
	_push_u64(out, 4)
	_push_u8(out, 0x01 | 0x02 | 0x04) # fullEntityState | hasResult | freeMove
	_push_u8(out, 2)
	_push_u8(out, 0x01) # slot 0 alive, slot 1 knocked out
	# Player 0: px=120, py=240 -> (1, 1), facing right (3) | moving (4)
	_push_u8(out, 0)
	_push_u16(out, 120)
	_push_u16(out, 240)
	_push_u8(out, 3 | 4)
	# Player 1: px=480, py=0 -> (2, 0), facing down (1)
	_push_u8(out, 1)
	_push_u16(out, 480)
	_push_u16(out, 0)
	_push_u8(out, 1)
	# Full map 3x2
	_push_u8(out, 1)
	_push_u32(out, 10)
	_push_u16(out, 6)
	out.append_array("......".to_ascii_buffer())
	# Combat: 0 bombs, 0 explosions, 1 knockout record (slot 1, collapse at tick 8)
	_push_u16(out, 0)
	_push_u16(out, 0)
	_push_u16(out, 1)
	_push_u8(out, 1)
	_push_u8(out, 0)
	_push_u16(out, 0)
	_push_u32(out, 8)
	_push_u32(out, 0)
	_push_u8(out, 255)
	# Match state: remainingMs=0, insets=0, finalStage=1, reason=1, winnerSlot=0
	_push_u32(out, 0)
	_push_u16(out, 0)
	_push_u16(out, 0)
	_push_u8(out, 1)
	_push_u8(out, 1)
	_push_u8(out, 0)
	# Rank=1, standings count=2
	_push_u8(out, 1)
	_push_u8(out, 0)
	_push_u8(out, 1)
	_push_u8(out, 1)
	_push_u8(out, 2)
	_push_u8(out, 2)
	# Power-ups count=0, heal count=0, curse count=0
	_push_u8(out, 0)
	_push_u16(out, 0)
	_push_u8(out, 0)
	return out


func _push_u8(buf: PackedByteArray, value: int) -> void:
	buf.append(value & 0xff)


func _push_u16(buf: PackedByteArray, value: int) -> void:
	var at := buf.size()
	buf.resize(at + 2)
	buf.encode_u16(at, value)


func _push_u32(buf: PackedByteArray, value: int) -> void:
	var at := buf.size()
	buf.resize(at + 4)
	buf.encode_u32(at, value)


func _push_u64(buf: PackedByteArray, value: int) -> void:
	var at := buf.size()
	buf.resize(at + 8)
	buf.encode_u64(at, value)


func _roster(entries: Array) -> Array[Dictionary]:
	var roster: Array[Dictionary] = []
	for entry: Array in entries:
		roster.append({"playerId": entry[0], "squadId": entry[1]})
	return roster


func _base_match_start() -> Dictionary:
	return {
		"type": "match_start",
		"matchId": "m-free",
		"tick": 0,
		"map": {"width": 3, "height": 2, "tiles": "......"},
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "A"}],
	}


func _base_json_snapshot(players: Array) -> Dictionary:
	return {
		"type": "snapshot",
		"matchId": "m-free",
		"tick": 1,
		"ackSeq": 1,
		"elapsedMs": 50,
		"players": players,
	}


func _round_trip(value: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(value))


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAILED: %s" % what)
