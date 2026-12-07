## Checks healing tiles (#144) without a server: binary v6 and JSON snapshots carry the cooldowns, the map draws
## a spring on each "h" tile that rests while it cools down, and a heart you get back flashes and plays a green burst.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_healing.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const ProtocolV0 = preload("res://network/protocol_v0.gd")
const SnapshotCodec = preload("res://network/snapshot_codec.gd")
## Loaded when the checks start: match.gd uses the Connection autoload.
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(8, 6)
const HEAL := Vector2i(3, 2)
const YOU := 1

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	_check_binary()
	_check_json()
	await _check_map_and_hearts()
	if _failures == 0:
		print("All %d healing checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_binary() -> void:
	var roster: Array[Dictionary] = [{"playerId": YOU, "squadId": 1}]
	var snapshot := SnapshotCodec.decode(_frame(6, [[3, 2, 20000], [7, 5, 1]]), roster, MAP_SIZE)
	_check(not snapshot.is_empty(), "binary v6: decoded")
	_check(snapshot.get("healCooldowns") == [{"x": 3, "y": 2, "remainingMs": 20000}, {"x": 7, "y": 5, "remainingMs": 1}],
		"binary v6: cooldowns read")
	_check(snapshot.get("remainingMs") == 1000, "binary v6: the match state before them is still read")
	_check(SnapshotCodec.decode(_frame(6, []), roster, MAP_SIZE).get("healCooldowns") == [], "binary v6: none resting")
	for older in [4, 5]:
		var frame := SnapshotCodec.decode(_frame(older, []), roster, MAP_SIZE)
		_check(not frame.is_empty() and not frame.has("healCooldowns"), "binary v%d: still read, with no cooldowns" % older)
	_check(SnapshotCodec.decode(_frame(6, [[8, 0, 5]]), roster, MAP_SIZE).is_empty(), "binary v6: a tile off the map is refused")
	_check(SnapshotCodec.decode(_frame(6, [[1, 1, 0]]), roster, MAP_SIZE).is_empty(), "binary v6: a finished cooldown is refused")
	var short := _frame(6, [])
	short.encode_u16(short.size() - 2, 200)
	_check(SnapshotCodec.decode(short, roster, MAP_SIZE).is_empty(), "binary v6: a count past the frame is refused")


func _check_json() -> void:
	_check(ProtocolV0.decode_fields(_json_snapshot([{"x": 3, "y": 2, "remainingMs": 500}]), MAP_SIZE), "JSON: cooldowns valid")
	_check(ProtocolV0.decode_fields(_json_snapshot(null), MAP_SIZE), "JSON: no cooldowns from an older server")
	_check(not ProtocolV0.decode_fields(_json_snapshot([{"x": 8, "y": 2, "remainingMs": 500}]), MAP_SIZE), "JSON: off the map refused")
	_check(not ProtocolV0.decode_fields(_json_snapshot([{"x": 3, "y": 2, "remainingMs": 0}]), MAP_SIZE), "JSON: 0 ms refused")
	_check(not ProtocolV0.decode_fields(_json_snapshot("x"), MAP_SIZE), "JSON: not a list refused")
	var start := {"v": 0, "type": "match_start", "matchId": "json", "tick": 0, "healCooldownMs": 20000,
		"map": {"width": 3, "height": 1, "tiles": "...", "terrain": ".h."},
		"roster": [{"playerId": YOU, "squadId": 1, "displayName": "you"}]}
	_check(ProtocolV0.decode_fields(JSON.parse_string(JSON.stringify(start)), Vector2i.ZERO), "JSON match_start with healCooldownMs: valid")
	start.healCooldownMs = 0
	_check(not ProtocolV0.decode_fields(JSON.parse_string(JSON.stringify(start)), Vector2i.ZERO), "JSON match_start: healCooldownMs 0 refused")


func _check_map_and_hearts() -> void:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	var terrain := ".".repeat(MAP_SIZE.x * MAP_SIZE.y)
	terrain[HEAL.y * MAP_SIZE.x + HEAL.x] = "h"
	_start(view, "heal", terrain)
	var map: Node2D = view.get_node("Map")
	_check(map.terrain_at(HEAL) == "h", "the map reads the healing tile")
	_check(map._healing.cells == [HEAL], "a pad is drawn on it")
	_check(map.heal_charge(HEAL) == 1.0 and map.heal_charge(Vector2i(0, 0)) == 0.0, "it starts ready; other tiles have none")
	var hearts: Control = view._hud._hearts

	_apply(view, 1, 2, [])
	_check(hearts.hearts == 2, "hearts: one lost")
	var me: Node2D = view._player_views[YOU]
	_check(me.get_node_or_null("HealRing") == null, "effect: none when a heart is lost")
	_apply(view, 2, 3, [{"x": HEAL.x, "y": HEAL.y, "remainingMs": 10000}])
	_check(hearts.hearts == 3 and hearts.is_processing() and hearts._is_flash_on(2), "hearts: the one you get back flashes")
	_check(not hearts._is_flash_on(0) and not hearts._is_flash_on(1), "hearts: the others do not flash")
	var ring: Node2D = me.get_node_or_null("HealRing")
	var pluses: Node2D = me.get_node_or_null("HealPluses")
	_check(ring != null and pluses != null, "effect: a green burst plays on your player when you get a heart back")
	_check(ring != null and pluses != null and pluses.z_index > ring.z_index, "effect: the plus signs are drawn over the ring")
	_check(map.heal_charge(HEAL) < 0.01, "the tile rests after healing")
	_apply(view, 3, 3, [{"x": HEAL.x, "y": HEAL.y, "remainingMs": 5000}])
	_check(absf(map.heal_charge(HEAL) - 0.5) < 0.05, "the cooldown fills up with healCooldownMs from match_start")
	_apply(view, 4, 3, [])
	_check(map.heal_charge(HEAL) == 1.0, "ready again once it leaves the list")

	await create_timer(1.0).timeout
	_check(me.get_node_or_null("HealRing") == null and me.get_node_or_null("HealPluses") == null,
		"effect: gone once it has played")
	map.apply_tile_changes([{"x": HEAL.x, "y": HEAL.y, "tile": "~"}])
	_check(not map._healing.is_open.call(HEAL), "a collapsed healing tile is not drawn")
	_apply(view, 5, 1, [])
	_start(view, "next")
	_check(hearts.hearts == 3 and not hearts.is_processing(), "hearts: a new match fills them with nothing flashing")
	view.queue_free()


func _start(view: Node2D, match_id: String, terrain := "") -> void:
	var layout := {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)}
	if not terrain.is_empty():
		layout["terrain"] = terrain
	view.start_match({"matchId": match_id, "tick": 0, "healCooldownMs": 10000, "map": layout,
		"roster": [{"playerId": YOU, "squadId": 1, "displayName": "you"}]}, YOU)


func _apply(view: Node2D, tick: int, hp: int, cooldowns: Array) -> void:
	var snapshot := {"matchId": "heal", "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50, "bombs": [], "explosions": [],
		"tileChanges": [], "healCooldowns": cooldowns, "players": [
			{"playerId": YOU, "squadId": 1, "x": 0, "y": 0, "facing": "down", "hp": hp, "invulnerableUntilMs": 0}]}
	_check(view.apply_snapshot(snapshot), "snapshot %d applied" % tick)


## A binary frame with no players, no map changes and no combat, playing, then no power-ups (v5) and the given heal
## entries (v6).
func _frame(version: int, heals: Array) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(14 + 9 + 6 + 11 + 1 + 1)
	bytes[0] = version
	bytes.encode_u32(1, 7)
	bytes.encode_u32(14 + 1, 7)  # map delta, base tick 7, no changes
	bytes.encode_u32(29, 1000)  # remainingMs
	bytes[39] = 255  # no winner
	if version >= 5:
		bytes.append(0)  # power-up count
	if version >= 6:
		var heal := PackedByteArray()
		heal.resize(heals.size() * 6 + 2)
		for i in heals.size():
			heal.encode_u16(i * 6, heals[i][0])
			heal.encode_u16(i * 6 + 2, heals[i][1])
			heal.encode_u16(i * 6 + 4, heals[i][2])
		heal.encode_u16(heal.size() - 2, heals.size())
		bytes.append_array(heal)
	return bytes


func _json_snapshot(cooldowns: Variant) -> Dictionary:
	var message := {"v": 0, "type": "snapshot", "matchId": "json", "tick": 1, "ackSeq": 0, "elapsedMs": 50, "players": []}
	if cooldowns != null:
		message["healCooldowns"] = cooldowns
	return JSON.parse_string(JSON.stringify(message))


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: " + what)
