## Checks power-ups (#145): version 5 snapshots, power-up tiles on the map and your power-ups in the HUD.
## Run from the repo root:
##   godot --headless --path client --script res://tools/checks/check_power_ups.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const SnapshotCodec = preload("res://network/snapshot_codec.gd")
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(10, 10)

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_check_codec()
	await _check_match_view()
	if _failures == 0:
		print("All %d power-up checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_codec() -> void:
	var roster: Array[Dictionary] = [{"playerId": 1, "squadId": 10}, {"playerId": 2, "squadId": 20}]
	var decoded := SnapshotCodec.decode(_frame(5, "k", [[0, 2, 3, 1, 3]]), roster, MAP_SIZE)
	_check(not decoded.is_empty(), "v5: decodes a frame with a power-up tile and power-ups")
	if decoded.is_empty():
		return
	_check(decoded.tileChanges == {5: "k"}, "v5: reads the power-up tile change")
	var me: Dictionary = decoded.players[0]
	_check(me.get("powerUps") == {"bombs": 2, "range": 3, "speed": 1, "kick": true, "shield": true, "remote": false, "pierce": false},
		"v5: reads the player's power-ups")

	var plain := SnapshotCodec.decode(_frame(5, ".", []), roster, MAP_SIZE)
	_check(not plain.is_empty() and not plain.players[0].has("powerUps"), "v5: a player with the starting power-ups has no powerUps")
	_check(SnapshotCodec.decode(_frame(4, "k", []), roster, MAP_SIZE).is_empty(), "v4: rejects a power-up tile")
	_check(SnapshotCodec.decode(_frame(5, "z", []), roster, MAP_SIZE).is_empty(), "v5: rejects an unknown tile")
	_check(SnapshotCodec.decode(_frame(5, ".", [[1, 1, 1, 0, 0]]), roster, MAP_SIZE).is_empty(),
		"v5: rejects power-ups for a player not in the frame")
	_check(SnapshotCodec.decode(_frame(5, ".", [[0, 1, 1, 0, 16]]), roster, MAP_SIZE).is_empty(), "v5: rejects unknown flags")
	var rare := SnapshotCodec.decode(_frame(5, "x", [[0, 1, 2, 0, 12]]), roster, MAP_SIZE)
	_check(not rare.is_empty() and rare.tileChanges == {5: "x"} and rare.players[0].powerUps.remote and rare.players[0].powerUps.pierce,
		"v5: reads the rare pierce tile and the remote and pierce flags")
	_check(SnapshotCodec.decode(_frame(5, ".", [[0, 1, 1, 0, 0], [0, 2, 1, 0, 0]]), roster, MAP_SIZE).is_empty(),
		"v5: rejects a player listed twice")


func _check_match_view() -> void:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	var tiles := "..+b......" + ".".repeat(MAP_SIZE.x * (MAP_SIZE.y - 1))
	view.start_match({
		"matchId": "check", "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": tiles},
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "Me"}],
	}, 1)
	var map: Node2D = view.get_node("Map")
	_check(map.tile_at(Vector2i(3, 0)) == "b", "map: keeps a power-up tile from match_start")
	_check(map.power_ups() == {Vector2i(3, 0): "b"}, "map: shows an icon on the power-up tile")
	_check(map.compute_blast_cells(Vector2i(4, 0), 2).has(Vector2i(2, 0)), "map: a blast goes over a power-up")

	var hud: CanvasLayer = view.get("_hud")
	var row: Control = hud.get_node("PowerUps")
	_check(not row.visible, "HUD: no power-up row before the first pick-up")
	var me := {"playerId": 1, "squadId": 1, "x": 0, "y": 0, "facing": "down", "hp": 3, "invulnerableUntilMs": 0}
	var tile_changes: Array = [{"x": 2, "y": 0, "tile": "s"}, {"x": 3, "y": 0, "tile": "."}]
	me["powerUps"] = {"bombs": 2, "range": 1, "speed": 0, "kick": true, "shield": false}
	_check(view.apply_snapshot(_snapshot(1, [me], tile_changes)), "snapshot with power-ups applied")
	_check(map.power_ups() == {Vector2i(2, 0): "s"}, "map: a broken wall shows its power-up and a picked-up one goes")
	await process_frame
	_check(row.visible and row.get_child_count() == 3, "HUD: shows bombs, range and kick")

	me.erase("powerUps")
	_check(view.apply_snapshot(_snapshot(2, [me], [{"x": 2, "y": 0, "tile": "~"}])), "snapshot without power-ups applied")
	_check(map.power_ups().is_empty(), "map: a collapsed tile loses its power-up")
	await process_frame
	_check(not row.visible, "HUD: hides the row when you have the starting power-ups again")

	me["powerUps"] = {"bombs": 1, "range": 2, "speed": 0, "kick": false, "shield": true, "remote": false, "pierce": false}
	_check(view.apply_snapshot(_snapshot(3, [me], [])), "snapshot with a new shield applied")
	_check(_words(view).has("Shield"), "feedback: a word pops up for a power-up you just picked up")
	me["hp"] = 2
	me.erase("powerUps")
	_check(view.apply_snapshot(_snapshot(4, [me], [])), "snapshot with a hit applied")
	_check(_words(view).has("Shield broke"), "feedback: a word pops up when your shield breaks")
	var shake: Tween = view.get("_shake_tween")
	_check(shake != null and shake.is_running(), "feedback: the camera shakes when you are hit")
	view.queue_free()
	await process_frame


## The texts of the words popping up over the player.
func _words(view: Node) -> Array[String]:
	var texts: Array[String] = []
	for child in view.get_children():
		if child is Label:
			texts.append(child.text)
	return texts


func _snapshot(tick: int, players: Array, tile_changes: Array) -> Dictionary:
	return {
		"matchId": "check", "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50,
		"players": players, "bombs": [], "explosions": [], "tileChanges": tile_changes,
	}


## A binary frame with slot 0 at (1, 1), one tile change at index 5 and the given power-up entries
## [slot, bombs, range, speed, flags]. Versions 4 and 5 only.
func _frame(version: int, tile: String, power_ups: Array) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(14 + 6 + 9 + 5 + 6 + 11 + 2)
	bytes[0] = version
	bytes.encode_u32(1, 10)
	bytes[13] = 1
	bytes[14] = 0
	bytes.encode_u16(15, 1)
	bytes.encode_u16(17, 1)
	bytes[19] = 1
	bytes[20] = 0
	bytes.encode_u32(21, 10)
	bytes.encode_u32(25, 1)
	bytes.encode_u32(29, 5)
	bytes[33] = tile.unicode_at(0)
	# Combat counts (34 to 39) and match state (40 to 50) are 0, but for no winner. Squad rank 0, no standings.
	bytes[50] = 255
	if version >= 5:
		for entry: Array in power_ups:
			for value: int in entry:
				bytes.append(value)
		bytes.append(power_ups.size())
	return bytes


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: ", what)
