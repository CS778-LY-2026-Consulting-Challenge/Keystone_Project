## Checks volcanic vent tiles (#290) without a server: deterministic calm/warning/erupting phase timing,
## instantiation inside MapView without touching map.tscn, collapse disabling vents, and vent knockout text.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_volcanic_vents.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const VolcanicVents = preload("res://match/map/volcanic_vents.gd")
const MATCH_SCENE_PATH := "res://match/match.tscn"
const MAP_SIZE := Vector2i(12, 10)

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_check_cycle_timing()
	await _check_match_integration()
	if _failures == 0:
		print("All %d volcanic vent checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_cycle_timing() -> void:
	_check(VolcanicVents.VENT_CALM_MS == 8000, "vent calm is 8000 ms")
	_check(VolcanicVents.VENT_WARNING_MS == 2000, "vent warning is 2000 ms")
	_check(VolcanicVents.VENT_ERUPT_MS == 2000, "vent erupt is 2000 ms")
	_check(VolcanicVents.VENT_CYCLE_MS == 12000, "vent cycle is 12000 ms")
	_check(VolcanicVents.phase_at(-100) == "calm", "negative elapsedMs is calm")
	_check(VolcanicVents.phase_at(0) == "calm", "0 ms is calm")
	_check(VolcanicVents.phase_at(7950) == "calm", "7950 ms is calm")
	_check(VolcanicVents.phase_at(8000) == "warning", "8000 ms is warning")
	_check(VolcanicVents.phase_at(9950) == "warning", "9950 ms is warning")
	_check(VolcanicVents.phase_at(10000) == "erupting", "10000 ms is erupting")
	_check(VolcanicVents.phase_at(11950) == "erupting", "11950 ms is erupting")
	_check(VolcanicVents.phase_at(12000) == "calm", "12000 ms wraps back to calm")
	_check(VolcanicVents.phase_at(22500) == "erupting", "second cycle 22500 ms is erupting")
	_check(is_equal_approx(VolcanicVents.phase_progress(9000), 0.5), "9000 ms is halfway through warning")
	_check(is_equal_approx(VolcanicVents.phase_progress(11000), 0.5), "11000 ms is halfway through eruption")


func _check_match_integration() -> void:
	var terrain_rows := PackedStringArray()
	for y in range(MAP_SIZE.y):
		var row := ""
		for x in range(MAP_SIZE.x):
			row += "v" if (y == 4 and x in [4, 5]) else "."
		terrain_rows.append(row)

	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.start_match({
		"matchId": "vent-check",
		"tick": 0,
		"map": {
			"width": MAP_SIZE.x,
			"height": MAP_SIZE.y,
			"tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y),
			"terrain": "".join(terrain_rows),
		},
		"roster": [
			{"playerId": 1, "squadId": 1, "displayName": "P1"},
			{"playerId": 2, "squadId": 2, "displayName": "P2"},
		],
	}, 1)

	var map_view: Node2D = view._map
	var vents: VolcanicVents = map_view._volcanic_vents
	_check(vents != null, "map instantiates VolcanicVents child")
	_check(vents.cells == [Vector2i(4, 4), Vector2i(5, 4)], "vent cells parsed from map.terrain")
	_check(map_view.vent_phase() == "calm", "starts in calm phase")
	_check(vents.is_open.call(Vector2i(4, 4)) and vents.is_open.call(Vector2i(5, 4)), "intact vents are open")

	# Warning snapshot (8500 ms).
	_check(view.apply_snapshot({
		"matchId": "vent-check", "tick": 170, "ackSeq": 0, "elapsedMs": 8500,
		"players": [
			{"playerId": 1, "squadId": 1, "x": 4, "y": 4, "facing": "down", "hp": 3, "invulnerableUntilMs": 0},
			{"playerId": 2, "squadId": 2, "x": 8, "y": 4, "facing": "down", "hp": 3, "invulnerableUntilMs": 0},
		],
		"bombs": [], "explosions": [], "tileChanges": [],
	}), "warning snapshot applied")
	_check(map_view.vent_phase() == "warning", "phase switches to warning at 8500 ms")

	# Erupting snapshot (10500 ms) knocking out P1 on intact vent (4, 4) while (5, 4) collapses.
	_check(view.apply_snapshot({
		"matchId": "vent-check", "tick": 210, "ackSeq": 0, "elapsedMs": 10500,
		"players": [
			{"playerId": 1, "squadId": 1, "x": 4, "y": 4, "facing": "down", "hp": 0, "invulnerableUntilMs": 0,
				"knockout": {"cause": "collapse", "tick": 210}},
			{"playerId": 2, "squadId": 2, "x": 8, "y": 4, "facing": "down", "hp": 3, "invulnerableUntilMs": 0},
		],
		"bombs": [], "explosions": [], "tileChanges": [{"x": 5, "y": 4, "tile": "~"}],
	}), "erupting snapshot applied")
	_check(map_view.vent_phase() == "erupting", "phase switches to erupting at 10500 ms")
	_check(vents.is_open.call(Vector2i(4, 4)), "intact vent (4,4) stays open")
	_check(not vents.is_open.call(Vector2i(5, 4)), "collapsed vent (5,4) stops drawing")
	_check(view._knockout_cause == "You were caught in a volcanic vent eruption.",
		"intact vent knockout shows volcanic vent description (got '%s')" % view._knockout_cause)

	# Calm again at 12050 ms.
	_check(view.apply_snapshot({
		"matchId": "vent-check", "tick": 241, "ackSeq": 0, "elapsedMs": 12050,
		"players": [
			{"playerId": 1, "squadId": 1, "x": 4, "y": 4, "facing": "down", "hp": 0, "invulnerableUntilMs": 0,
				"knockout": {"cause": "collapse", "tick": 210}},
			{"playerId": 2, "squadId": 2, "x": 8, "y": 4, "facing": "down", "hp": 3, "invulnerableUntilMs": 0},
		],
		"bombs": [], "explosions": [], "tileChanges": [],
	}), "post-eruption calm snapshot applied")
	_check(map_view.vent_phase() == "calm", "phase returns to calm at 12050 ms")

	# Starting a match without terrain clears vent cells.
	view.start_match({
		"matchId": "plain-check",
		"tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)},
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "P1"}],
	}, 1)
	_check(vents.cells.is_empty(), "plain map has no vent cells")
	view.free()


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: " + what)
