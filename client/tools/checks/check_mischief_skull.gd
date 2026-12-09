## Checks Mischief Skull cursed pickup (#322): binary v7 codec, JSON protocol validation, skull tile rendering and
## blast/collapse removal, player visual skull indicator, HUD curse badge & pickup/pass/expiry pop-ups, and
## movement prediction/interpolation for reverse and slow curses.
## Run from the repo root:
##   godot --headless --path client --script res://tools/checks/check_mischief_skull.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const SnapshotCodec = preload("res://network/snapshot_codec.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")
const MovementSim = preload("res://match/movement_sim.gd")
const ServerClock = preload("res://match/server_clock.gd")
const LocalPredictor = preload("res://match/local_predictor.gd")
const RemoteInterpolator = preload("res://match/remote_interpolator.gd")
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(10, 10)

var _checks := 0
var _failures := 0


func _initialize() -> void:
	root.get_node("SoundEffects").set_muted(true)
	_check_binary_v7_codec()
	_check_json_protocol()
	_check_movement_prediction_and_interpolation()
	await _check_match_view_visuals_and_hud()
	if _failures == 0:
		print("All %d Mischief Skull checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_binary_v7_codec() -> void:
	var roster: Array[Dictionary] = [{"playerId": 1, "squadId": 10}, {"playerId": 2, "squadId": 20}]
	# v7 delta with skull tile 'c' and two cursed players.
	var decoded := SnapshotCodec.decode(_v7_frame("c", [[0, 1, 7500], [1, 4, 3000]], true), roster, MAP_SIZE)
	_check(not decoded.is_empty(), "v7: decodes skull tile and multiple active curses")
	if not decoded.is_empty():
		_check(decoded.tileChanges == {5: "c"}, "v7: reads skull tile change")
		_check(decoded.players[0].get("curse") == {"type": "reverse", "remainingMs": 7500}, "v7: reads reverse curse")
		_check(decoded.players[1].get("curse") == {"type": "auto_bomb", "remainingMs": 3000}, "v7: reads auto_bomb curse")

	# All 4 curse IDs decode cleanly.
	var expected := {1: "reverse", 2: "slow", 3: "no_bomb", 4: "auto_bomb"}
	for id: int in expected:
		var single := SnapshotCodec.decode(_v7_frame(".", [[0, id, 8000]], false), roster, MAP_SIZE)
		_check(not single.is_empty() and single.players[0].get("curse") == {"type": expected[id], "remainingMs": 8000},
			"v7: decodes curse id %d (%s)" % [id, expected[id]])

	# Empty curse list leaves players without "curse".
	var none := SnapshotCodec.decode(_v7_frame(".", [], false), roster, MAP_SIZE)
	_check(not none.is_empty() and not none.players[0].has("curse"), "v7: uncursed player has no curse field")

	# Full map with 'c' in v7 succeeds; v6 rejects 'c'.
	var full_v7 := SnapshotCodec.decode(_v7_full_map_frame(7, "c" + ".".repeat(MAP_SIZE.x * MAP_SIZE.y - 1)), roster, MAP_SIZE)
	_check(not full_v7.is_empty() and full_v7.fullTiles.begins_with("c"), "v7: full map accepts skull tile c")
	var full_v6 := SnapshotCodec.decode(_v7_full_map_frame(6, "c" + ".".repeat(MAP_SIZE.x * MAP_SIZE.y - 1)), roster, MAP_SIZE)
	_check(full_v6.is_empty(), "v6: full map rejects skull tile c")
	var delta_v6 := SnapshotCodec.decode(_v6_delta_frame("c"), roster, MAP_SIZE)
	_check(delta_v6.is_empty(), "v6: delta rejects skull tile c")

	# Malformed v7 curse entries are rejected.
	_check(SnapshotCodec.decode(_v7_frame(".", [[0, 0, 1000]], false), roster, MAP_SIZE).is_empty(), "v7: rejects curse id 0")
	_check(SnapshotCodec.decode(_v7_frame(".", [[0, 5, 1000]], false), roster, MAP_SIZE).is_empty(), "v7: rejects curse id 5")
	_check(SnapshotCodec.decode(_v7_frame(".", [[0, 1, 0]], false), roster, MAP_SIZE).is_empty(), "v7: rejects remainingMs 0")
	_check(SnapshotCodec.decode(_v7_frame(".", [[1, 1, 1000]], false), roster, MAP_SIZE).is_empty(), "v7: rejects absent player slot")
	_check(SnapshotCodec.decode(_v7_frame(".", [[0, 1, 1000], [0, 2, 1000]], false), roster, MAP_SIZE).is_empty(),
		"v7: rejects duplicate player slot in curses")


func _check_json_protocol() -> void:
	var make_snap := func(tile: Variant, curse: Variant) -> Dictionary:
		var me := {"playerId": 1, "squadId": 1, "x": 1, "y": 1, "facing": "down"}
		if curse != null:
			me["curse"] = curse
		return {
			"type": "snapshot", "matchId": "m", "tick": 2, "ackSeq": 0, "elapsedMs": 100,
			"players": [me], "tileChanges": [{"x": 2, "y": 1, "tile": tile}],
		}
	_check(ProtocolV0.decode_fields(make_snap.call("c", null), MAP_SIZE), "JSON: accepts skull tile c")
	for curse_type: String in ProtocolV0.CURSE_TYPES:
		var msg: Dictionary = make_snap.call(".", {"type": curse_type, "remainingMs": 8000.0})
		_check(ProtocolV0.decode_fields(msg, MAP_SIZE) and msg.players[0].curse.remainingMs is int,
			"JSON: accepts curse %s and converts remainingMs to int" % curse_type)
	for bad_curse: Variant in [
		"reverse",
		{"type": "unknown", "remainingMs": 1000},
		{"type": "reverse", "remainingMs": 0},
		{"type": "slow", "remainingMs": -50},
		{"type": "no_bomb", "remainingMs": 100.5},
		{"remainingMs": 1000},
	]:
		_check(not ProtocolV0.decode_fields(make_snap.call(".", bad_curse), MAP_SIZE),
			"JSON: rejects malformed curse %s" % [bad_curse])


func _check_movement_prediction_and_interpolation() -> void:
	_check(MovementSim.reverse_move("up") == "down" and MovementSim.reverse_move("down") == "up"
		and MovementSim.reverse_move("left") == "right" and MovementSim.reverse_move("right") == "left"
		and MovementSim.reverse_move("none") == "none", "sim: reverse_move inverts all 4 directions")

	# Slow adds +2 ticks on plain floor, speed upgrades, ice, mud, and quicksand.
	_check(MovementSim.ticks_per_step(4.0, 0, ".", true) == 6, "sim: slow plain speed 0 takes 6 ticks")
	_check(MovementSim.ticks_per_step(4.0, 1, ".", true) == 5, "sim: slow plain speed 1 takes 5 ticks")
	_check(MovementSim.ticks_per_step(4.0, 2, ".", true) == 4, "sim: slow plain speed 2 takes 4 ticks")
	_check(MovementSim.ticks_per_step(4.0, 0, "i", true) == 5, "sim: slow on ice takes 5 ticks")
	_check(MovementSim.ticks_per_step(4.0, 0, "m", true) == 7, "sim: slow on mud takes 7 ticks")
	_check(MovementSim.ticks_per_step(4.0, 0, "q", true) == 8, "sim: slow on quicksand takes 8 ticks")

	var open_map := func(tile: Vector2i) -> bool:
		return tile.x >= 0 and tile.y >= 0 and tile.x < 20 and tile.y < 20

	# LocalPredictor with "reverse" curse: holding right predicts stepping left without snapping back.
	var clock := ServerClock.new()
	clock.reset(20)
	for t in range(0, 11):
		clock.observe(t, t * 50.0 + 2.0)
	var pred := LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 0, Vector2i(10, 5), "down", 0, false, false, 502.0, "reverse", 1000)
	pred.on_input("right", 1, 510.0)
	var out: Dictionary = pred.update(510.0, open_map)
	_check(out.tile == Vector2i(9, 5) and out.facing == "left",
		"predictor: reverse curse predicts left step when pressing right (got %s facing %s)" % [out.tile, out.facing])

	var server := {"tile": Vector2i(10, 5), "facing": "down", "next_move_tick": 11.0, "speed": 0, "is_ghost": false,
		"curse_type": "reverse", "curse_until_tick": 30}
	var reverse_glitches := 0
	var last_x := 10.0
	for t in range(11, 28):
		MovementSim.simulate_tick(server, "right", t, 4.0, open_map)
		var rem := maxi(0, (30 - t) * 50)
		clock.observe(t, t * 50.0 + 2.0)
		pred.on_snapshot(t, 1, server.tile, server.facing, 0, false, false, t * 50.0 + 2.0, "reverse" if rem > 0 else "", rem)
		for frame in 3:
			var now := t * 50.0 + 2.0 + frame * (50.0 / 3.0)
			out = pred.update(now, open_map)
			if out.position.x > last_x + 0.0001:
				reverse_glitches += 1
			last_x = out.position.x
	_check(server.tile.x == 5 and reverse_glitches == 0,
		"predictor: reverse walk matches server cleanly with zero snaps (tile %s, glitches %d)" % [server.tile, reverse_glitches])

	# LocalPredictor with "slow" curse: matches 6-tick server cadence and resumes 4-tick cadence on expiry.
	clock.reset(20)
	for t in range(0, 11):
		clock.observe(t, t * 50.0 + 2.0)
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 0, Vector2i(2, 5), "down", 0, false, false, 502.0, "slow", 1000)
	pred.on_input("right", 1, 510.0)
	var slow_server := {"tile": Vector2i(2, 5), "facing": "down", "next_move_tick": 11.0, "speed": 0, "is_ghost": false,
		"curse_type": "slow", "curse_until_tick": 30}
	var slow_backwards := 0
	var slow_last_x := 2.0
	for t in range(11, 38):
		MovementSim.simulate_tick(slow_server, "right", t, 4.0, open_map)
		var rem := maxi(0, (30 - t) * 50)
		clock.observe(t, t * 50.0 + 2.0)
		pred.on_snapshot(t, 1, slow_server.tile, slow_server.facing, 0, false, false, t * 50.0 + 2.0, "slow" if rem > 0 else "", rem)
		for frame in 3:
			var now := t * 50.0 + 2.0 + frame * (50.0 / 3.0)
			out = pred.update(now, open_map)
			if out.position.x < slow_last_x - 0.0001:
				slow_backwards += 1
			slow_last_x = out.position.x
	_check(slow_backwards == 0 and slow_server.tile.x == 7,
		"predictor: slow walk matches 6-tick then 4-tick server cadence without snapping back (tile %s, backwards %d)"
			% [slow_server.tile, slow_backwards])

	# RemoteInterpolator uses 6-tick pace (20/6 tiles/s) for a remote player cursed with "slow".
	clock.reset(20)
	var interp := RemoteInterpolator.new()
	interp.reset(20, 5.0, clock)
	clock.observe(0, 2.0)
	var remote_slow := func(x: int) -> Dictionary:
		return {"playerId": 2, "squadId": 2, "x": x, "y": 2, "facing": "right", "hp": 3,
			"curse": {"type": "slow", "remainingMs": 5000}}
	interp.push_snapshot(0, [remote_slow.call(2)], 1, {})
	for t in range(1, 25):
		clock.observe(t, t * 50.0 + 2.0)
		@warning_ignore("integer_division")
		interp.push_snapshot(t, [remote_slow.call(2 + t / 6)], 1, {})
	var sample: Dictionary = interp.sample(2, 20 * 50.0 + 2.0)
	_check(is_equal_approx(sample.speed, 20.0 / 6.0),
		"interpolator: slow curse walks at 3.33 tiles a second (got %.2f)" % sample.speed)

	# RemoteInterpolator Slow expiry: a step taken on the exact tick Slow expires uses the normal 4-tick slide.
	clock.reset(20)
	interp.reset(20, 5.0, clock)
	for t in range(0, 21):
		clock.observe(t, t * 50.0 + 2.0)
	interp.push_snapshot(0, [{"playerId": 2, "squadId": 2, "x": 2, "y": 2, "facing": "right", "hp": 3,
		"curse": {"type": "slow", "remainingMs": 1050}}], 1, {})
	# Tick 20: 50 ms left (expires at tick 21). Stepping at tick 20 is still slowed (6 ticks).
	interp.push_snapshot(20, [{"playerId": 2, "squadId": 2, "x": 3, "y": 2, "facing": "right", "hp": 3,
		"curse": {"type": "slow", "remainingMs": 50}}], 1, {})
	var slow_slides: Array = interp.get("_players")[2].slides
	_check(slow_slides.size() == 1 and is_equal_approx(float(slow_slides[0].duration), 6.0),
		"interpolator: step before Slow expiry keeps 6-tick duration (got %s)" % [slow_slides])
	# Now test a fresh player who stays still until tick 21 (the exact tick Slow expires) and steps on tick 21.
	clock.reset(20)
	interp.reset(20, 5.0, clock)
	for t in range(0, 22):
		clock.observe(t, t * 50.0 + 2.0)
	interp.push_snapshot(20, [{"playerId": 2, "squadId": 2, "x": 4, "y": 2, "facing": "right", "hp": 3,
		"curse": {"type": "slow", "remainingMs": 50}}], 1, {})
	interp.push_snapshot(21, [{"playerId": 2, "squadId": 2, "x": 5, "y": 2, "facing": "right", "hp": 3}], 1, {})
	var expiry_slides: Array = interp.get("_players")[2].slides
	_check(expiry_slides.size() == 1 and is_equal_approx(float(expiry_slides[0].duration), 4.0)
		and is_equal_approx(float(expiry_slides[0].end), 25.0),
		"interpolator: step on exact Slow expiry tick uses normal 4-tick slide (got %s)" % [expiry_slides])
	var expiry_sample: Dictionary = interp.sample(2, 24 * 50.0 + 2.0)
	_check(is_equal_approx(expiry_sample.speed, 5.0),
		"interpolator: expired Slow step walks at 5.0 tiles a second (got %.2f)" % expiry_sample.speed)


func _check_match_view_visuals_and_hud() -> void:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	var tiles := "..c......." + ".".repeat(MAP_SIZE.x * (MAP_SIZE.y - 1))
	view.start_match({
		"matchId": "skull", "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": tiles},
		"roster": [
			{"playerId": 1, "squadId": 1, "displayName": "Me"},
			{"playerId": 2, "squadId": 2, "displayName": "Rival"},
		],
	}, 1)
	var map: Node2D = view.get_node("Map")
	_check(map.tile_at(Vector2i(2, 0)) == "c", "map: keeps skull tile c")
	_check(map.power_ups() == {Vector2i(2, 0): "c"}, "map: renders skull icon on floor")
	var icon: Sprite2D = map.power_up_icon(Vector2i(2, 0))
	_check(icon != null and icon.has_meta("pulse"), "map: skull icon pulses to catch attention")
	_check(map.compute_blast_cells(Vector2i(3, 0), 2).has(Vector2i(1, 0)), "map: blast passes over skull tile")

	var me := {"playerId": 1, "squadId": 1, "x": 1, "y": 1, "facing": "down", "hp": 3, "invulnerableUntilMs": 0}
	var rival := {"playerId": 2, "squadId": 2, "x": 5, "y": 5, "facing": "down", "hp": 3, "invulnerableUntilMs": 0}
	_check(view.apply_snapshot(_snapshot(1, [me, rival], [])), "initial snapshot applied")
	var me_view: Node2D = view.get("_player_views")[1]
	var rival_view: Node2D = view.get("_player_views")[2]
	var arrow_normal_y: float = me_view.get("_self_arrow").position.y
	_check(not me_view.has_curse_indicator_visible(), "player: no skull indicator before curse")

	# Pick up skull -> cursed with reverse; skull burned/removed from tile (2, 0).
	me["curse"] = {"type": "reverse", "remainingMs": 8000}
	_check(view.apply_snapshot(_snapshot(2, [me, rival], [{"x": 2, "y": 0, "tile": "."}])), "cursed snapshot applied")
	_check(map.power_ups().is_empty(), "map: skull removed when picked up or burned")
	_check(me_view.is_cursed() and me_view.get_curse_type() == "reverse" and me_view.has_curse_indicator_visible(),
		"player: shows skull indicator above cursed local player")
	_check(me_view.get("_self_arrow").position.y < arrow_normal_y, "player: lifts self arrow above skull indicator")
	_check(_words(view).has("Cursed: Reversed controls!"), "feedback: pops curse word when cursed")

	var hud: CanvasLayer = view.get("_hud")
	var row: Control = hud.get_node("PowerUps")
	_check(row.visible and row.get_node_or_null("CurseBadge") != null, "HUD: shows curse badge even with starting power-ups")

	# Pass curse to rival -> local player sees "Curse passed!", rival shows skull indicator.
	me.erase("curse")
	rival["curse"] = {"type": "reverse", "remainingMs": 7500}
	_check(view.apply_snapshot(_snapshot(3, [me, rival], [])), "transfer snapshot applied")
	_check(not me_view.is_cursed() and not me_view.has_curse_indicator_visible(), "player: local indicator clears after transfer")
	_check(rival_view.is_cursed() and rival_view.has_curse_indicator_visible(), "player: rival shows skull indicator after transfer")
	_check(_words(view).has("Curse passed!"), "feedback: pops 'Curse passed!' on contact transfer")
	_check(not row.visible, "HUD: hides row once curse clears and no power-ups held")

	# Rival knocked out -> indicator clears immediately.
	rival.erase("curse")
	rival["hp"] = 0
	rival["knockout"] = {"cause": "bomb", "tick": 4, "bombId": 1, "ownerPlayerId": 1, "ownerSquadId": 1}
	_check(view.apply_snapshot(_snapshot(4, [me, rival], [])), "knockout snapshot applied")
	_check(not rival_view.is_cursed() and not rival_view.has_curse_indicator_visible(), "player: knockout clears skull indicator")

	# Local curse expires naturally -> pops "Curse lifted".
	me["curse"] = {"type": "slow", "remainingMs": 50}
	_check(view.apply_snapshot(_snapshot(5, [me, rival], [])), "near-expiry slow snapshot applied")
	me.erase("curse")
	_check(view.apply_snapshot(_snapshot(6, [me, rival], [])), "expired snapshot applied")
	_check(_words(view).has("Curse lifted"), "feedback: pops 'Curse lifted' on timer expiry")

	# Clear existing floating word labels so subsequent assertions check fresh pop-ups only.
	for child in view.get_children():
		if child is Label:
			child.free()

	# Transfer right before expiry (remainingMs <= 200 but delta_ms < remainingMs) -> still pops "Curse passed!".
	me["curse"] = {"type": "reverse", "remainingMs": 100}
	_check(view.apply_snapshot(_snapshot(7, [me, rival], [])), "late-transfer setup snapshot applied")
	me.erase("curse")
	_check(view.apply_snapshot(_snapshot(8, [me, rival], [])), "late-transfer snapshot applied")
	_check(_words(view).has("Curse passed!") and not _words(view).has("Curse lifted"),
		"feedback: pops 'Curse passed!' when cleared before deadline even under 200 ms remaining")

	for child in view.get_children():
		if child is Label:
			child.free()

	# Snapshot gap spanning past expiry (delta_ms >= remainingMs while remainingMs > one tick) -> ambiguous, pops "Curse cleared".
	me["curse"] = {"type": "no_bomb", "remainingMs": 500}
	_check(view.apply_snapshot(_snapshot(10, [me, rival], [])), "gap-setup snapshot applied")
	me.erase("curse")
	_check(view.apply_snapshot(_snapshot(22, [me, rival], [])), "post-gap snapshot applied")
	_check(_words(view).has("Curse cleared") and not _words(view).has("Curse passed!") and not _words(view).has("Curse lifted"),
		"feedback: pops generic 'Curse cleared' when a snapshot gap makes transfer vs expiry ambiguous")

	view.queue_free()
	await process_frame


func _words(view: Node) -> Array[String]:
	var texts: Array[String] = []
	for child in view.get_children():
		if child is Label:
			texts.append(child.text)
	return texts


func _snapshot(tick: int, players: Array, tile_changes: Array) -> Dictionary:
	return {
		"matchId": "skull", "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50,
		"players": players.map(func(p: Dictionary) -> Dictionary: return p.duplicate(true)),
		"bombs": [], "explosions": [], "tileChanges": tile_changes,
	}


func _v7_frame(tile: String, curses: Array, two_players: bool) -> PackedByteArray:
	var player_count := 2 if two_players else 1
	var bytes := PackedByteArray()
	bytes.resize(14 + player_count * 6 + 9 + 5 + 6 + 11 + 2 + 1 + 2)
	bytes[0] = 7
	bytes.encode_u32(1, 10)
	bytes[13] = player_count
	for i in player_count:
		var o := 14 + i * 6
		bytes[o] = i
		bytes.encode_u16(o + 1, 1 + i)
		bytes.encode_u16(o + 3, 1)
		bytes[o + 5] = 1
	var map_o := 14 + player_count * 6
	bytes[map_o] = 0
	bytes.encode_u32(map_o + 1, 10)
	bytes.encode_u32(map_o + 5, 1)
	bytes.encode_u32(map_o + 9, 5)
	bytes[map_o + 13] = tile.unicode_at(0)
	# Match state winner slot = 255 (no winner yet).
	var match_o := map_o + 14 + 6
	bytes[match_o + 10] = 255
	# rank = 0, standingsCount = 0, powerUpCount = 0, healCount = 0 (u16) already 0.
	for entry: Array in curses:
		bytes.append(int(entry[0]))
		bytes.append(int(entry[1]))
		var ms := int(entry[2])
		bytes.append(ms & 0xff)
		bytes.append((ms >> 8) & 0xff)
	bytes.append(curses.size())
	return bytes


func _v6_delta_frame(tile: String) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(14 + 6 + 9 + 5 + 6 + 11 + 2 + 1 + 2)
	bytes[0] = 6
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
	bytes[50] = 255
	return bytes


func _v7_full_map_frame(version: int, tiles: String) -> PackedByteArray:
	var ascii := tiles.to_ascii_buffer()
	var bytes := PackedByteArray()
	bytes.resize(14 + 6 + 9)
	bytes[0] = version
	bytes.encode_u32(1, 10)
	bytes[13] = 1
	bytes[14] = 0
	bytes.encode_u16(15, 1)
	bytes.encode_u16(17, 1)
	bytes[19] = 1
	bytes[20] = 1
	bytes.encode_u32(21, 10)
	bytes.encode_u32(25, ascii.size())
	bytes.append_array(ascii)
	var tail := PackedByteArray()
	tail.resize(6 + 11 + 2 + 1 + 2 + (1 if version >= 7 else 0))
	tail[16] = 255
	bytes.append_array(tail)
	return bytes


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: ", what)
