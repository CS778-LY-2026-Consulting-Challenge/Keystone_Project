## Checks client ghost behaviour (#112): semi-transparent rendering and hover, 80% movement speed,
## Space ghost bomb placement, server-driven cooldown bar and text from match_start, dock action
## guards, minimap dots, and final-stage fade-out into spectating.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_ghosts.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const ArtStyle = preload("res://match/art_style.gd")
const Island = preload("res://match/map/island.gd")
const MovementSim = preload("res://match/movement_sim.gd")
const PlayerView = preload("res://match/player/player.gd")
const ResultsView = preload("res://screens/results/results.gd")
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(12, 10)

var _checks := 0
var _failures := 0


func _initialize() -> void:
	root.get_node("SoundEffects").set_muted(true)
	await _check_ghost_visuals_and_speed()
	await _check_cooldown_from_match_start_and_space_bomb()
	await _check_final_stage_fadeout_and_spectate()
	await _check_faded_ghost_overhangs_and_minimap()
	await _check_solo_ghost_minimap_clears_on_fade()
	if _failures == 0:
		print("All %d ghost checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_ghost_visuals_and_speed() -> void:
	var view := await _start_match("ghost-speed", 1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 1, "displayName": "Mate"},
		{"playerId": 3, "squadId": 2, "displayName": "Rival"},
	], {"ghostControls": true, "ghostsEnabled": true, "ghostBombCooldownMs": 12000, "finalStageAtMs": 30000})

	# Measure the living walk first: hold right and time the sprite.
	view.clock_override_ms = 50.0
	_check(view.apply_snapshot({
		"matchId": "ghost-speed", "tick": 1, "elapsedMs": 50, "tileChanges": [],
		"players": [_player(1, 1, 1, 2, 3), _player(2, 1, 5, 5, 3), _player(3, 2, 9, 8, 3)],
	}), "visuals: initial living snapshot applies")
	var me: PlayerView = view._player_views[1]
	var living_speed := _walk_speed(view, me, 1)
	_check(absf(living_speed - 5.0) < 0.25, "living: walks at 5 tiles a second (got %.2f)" % living_speed)
	view._on_move_input_changed("none", 2)
	var living_body_y: float = me.get_node("Body").position.y
	_check(is_equal_approx(me.get_node("Body").speed_scale, 1.0), "living: walk animation at 100% speed")

	# Enter ghost mode: translucent blue tint, no grey shader, no name label, 80% animation & walk speed, gentle hover.
	view.clock_override_ms += 2.0
	_check(view.apply_snapshot({
		"matchId": "ghost-speed", "tick": 21, "ackSeq": 2, "elapsedMs": 1050, "tileChanges": [],
		"players": [
			_player(1, 1, 3, 2, 0, {"cause": "bomb", "tick": 21, "bombId": 1, "ownerPlayerId": 3, "ownerSquadId": 2}),
			_player(2, 1, 5, 5, 3),
			_player(3, 2, 9, 8, 3),
		],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true}},
	}), "visuals: ghost activation snapshot applies")
	_check(me.is_ghost() and not me.is_ghost_gone(), "ghost: active ghost flags set")
	_check(me.modulate.is_equal_approx(Color(ArtStyle.GHOST_TINT.r, ArtStyle.GHOST_TINT.g, ArtStyle.GHOST_TINT.b, ArtStyle.GHOST_OPACITY)),
		"ghost: semi-transparent light blue ArtStyle tint")
	_check(me.get_node("Body").material == null, "ghost: keeps character colours instead of grey shader")
	_check(not me.get_node("NameLabel").visible, "ghost: hides name label")
	_check(is_equal_approx(me.get_node("Body").speed_scale, 0.8), "ghost: walk animation plays at 80% speed")
	_check(is_equal_approx(PlayerView.GHOST_SPEED_SCALE, MovementSim.GHOST_MOVEMENT_FACTOR),
		"ghost: walk animation speed matches the ghost movement factor")
	_check(me.is_processing(), "ghost: active hover processes while standing")
	me._process(0.5)
	_check(me.get_node("Body").position.y < living_body_y, "ghost: floats gently upward while active")

	_check(me.position == view.get_node("Map").tile_center(Vector2i(3, 2)), "ghost: lands on the server's tile")
	view.queue_free()
	await process_frame

	# The ghost walks at 80% of living speed. Timed in a new match, as the living walk was, so nothing left from that
	# walk changes how this one is predicted.
	view = await _start_match("ghost-walk", 1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Rival"},
	], {"ghostControls": true, "ghostsEnabled": true, "ghostBombCooldownMs": 12000, "finalStageAtMs": 30000})
	view.clock_override_ms = 50.0
	_check(view.apply_snapshot({
		"matchId": "ghost-walk", "tick": 1, "elapsedMs": 50, "tileChanges": [],
		"players": [_player(1, 1, 1, 2, 0, {"cause": "collapse", "tick": 1}), _player(2, 2, 9, 8, 3)],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true}},
	}), "ghost walk: snapshot applies")
	me = view._player_views[1]
	var ghost_speed := _walk_speed(view, me, 1)
	_check(absf(ghost_speed - 4.0) < 0.25 and absf(ghost_speed / living_speed - 0.8) < 0.03,
		"ghost: walks at 80%% of living speed (%.2f against %.2f tiles a second)" % [ghost_speed, living_speed])

	view.queue_free()
	await process_frame


func _check_cooldown_from_match_start_and_space_bomb() -> void:
	# Match 1: server configures a 12-second cooldown (not hard-coded 10s).
	var view := await _start_match("ghost-cd-12", 1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Rival"},
	], {"ghostControls": true, "ghostsEnabled": true, "ghostBombCooldownMs": 12000, "finalStageAtMs": 60000})
	var results: ResultsView = view._results
	var cause: Label = results.get_node("%Cause")
	var content: Node = cause.get_parent()
	var hint: Label = content.get_node("GhostHint")
	var bar: ProgressBar = content.get_node("GhostCooldownBar")
	var play_again: Button = results.get_node("%PlayAgain")

	# Choosing state shows ghost explanation and hides cooldown bar and Play again.
	_check(view.apply_snapshot({
		"matchId": "ghost-cd-12", "tick": 1, "elapsedMs": 1000, "tileChanges": [],
		"players": [_player(1, 1, 2, 2, 0, {"cause": "collapse", "tick": 1}), _player(2, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "choosing"}},
	}), "cooldown: choosing snapshot applies")
	_check(hint.is_visible_in_tree() and hint.text == ResultsView.GHOST_HINT_CHOOSING, "choosing: explains ghost abilities")
	_check(not bar.visible and not play_again.visible, "choosing: hides cooldown bar and Play again")

	# Becoming a ghost starts ready immediately (no prior bomb).
	_check(view.apply_snapshot({
		"matchId": "ghost-cd-12", "tick": 2, "elapsedMs": 1050, "tileChanges": [],
		"players": [_player(1, 1, 2, 2, 0, {"cause": "collapse", "tick": 1}), _player(2, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true}},
	}), "cooldown: active ghost snapshot applies")
	await process_frame
	_check(cause.text == "Bomb ready — Space", "ghost ready: shows Space bomb prompt")
	_check(hint.is_visible_in_tree() and hint.text == ResultsView.GHOST_HINT_ACTIVE, "ghost ready: shows ghost capability hint")
	_check(bar.is_visible_in_tree() and is_equal_approx(bar.max_value, 12000.0) and is_equal_approx(bar.value, 12000.0),
		"ghost ready: cooldown bar is full at 12000 ms")

	# Pressing Space sends place_bomb=true through InputHandler.
	var bomb_presses := [0]
	view._input_handler.input_sent.connect(func(_move: String, place_bomb: bool, _detonate: bool) -> void:
		if place_bomb:
			bomb_presses[0] += 1
	)
	root.push_input(_key_event(KEY_SPACE, true))
	root.push_input(_key_event(KEY_SPACE, false))
	_check(bomb_presses[0] == 1, "ghost: Space places a ghost bomb")

	# Bomb placed at 2000 ms: cooldown starts at 12 s, bar resets to 0.
	_check(view.apply_snapshot({
		"matchId": "ghost-cd-12", "tick": 40, "elapsedMs": 2000, "tileChanges": [],
		"players": [_player(1, 1, 2, 2, 0, {"cause": "collapse", "tick": 1}), _player(2, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true, "lastBombAtMs": 2000}},
	}), "cooldown: bomb placement snapshot applies")
	_check(cause.text == "Bomb ready in 12 s", "cooldown 12s: displays full 12 s from match_start")
	_check(is_equal_approx(bar.max_value, 12000.0) and is_equal_approx(bar.value, 0.0),
		"cooldown 12s: progress bar starts at 0")

	# Mid-cooldown at 8500 ms (6500 ms elapsed -> 5500 ms left -> rounds up to 6 s).
	_check(view.apply_snapshot({
		"matchId": "ghost-cd-12", "tick": 170, "elapsedMs": 8500, "tileChanges": [],
		"players": [_player(1, 1, 2, 2, 0, {"cause": "collapse", "tick": 1}), _player(2, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true, "lastBombAtMs": 2000}},
	}), "cooldown: mid-cooldown snapshot applies")
	_check(cause.text == "Bomb ready in 6 s", "cooldown 12s: rounds 5.5 s remaining up to 6 s")
	_check(is_equal_approx(bar.value, 6500.0), "cooldown 12s: progress bar tracks exact elapsed milliseconds")

	# Cooldown complete at 14000 ms (12000 ms elapsed).
	_check(view.apply_snapshot({
		"matchId": "ghost-cd-12", "tick": 280, "elapsedMs": 14000, "tileChanges": [],
		"players": [_player(1, 1, 2, 2, 0, {"cause": "collapse", "tick": 1}), _player(2, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true, "lastBombAtMs": 2000}},
	}), "cooldown: ready snapshot applies")
	_check(cause.text == "Bomb ready — Space" and is_equal_approx(bar.value, 12000.0),
		"cooldown 12s: returns to ready after 12 seconds")

	# Guard: snapshot omitting elapsedMs must not inflate cooldown above ghostBombCooldownMs.
	_check(view.apply_snapshot({
		"matchId": "ghost-cd-12", "tick": 281, "tileChanges": [],
		"players": [_player(1, 1, 2, 2, 0, {"cause": "collapse", "tick": 1}), _player(2, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true, "lastBombAtMs": 2000}},
	}), "cooldown: snapshot without elapsedMs applies safely")
	_check(cause.text == "Bomb ready — Space", "cooldown guard: missing elapsedMs does not produce inflated countdown")

	# Match 2: server configures an 18-second cooldown — client updates dynamically without hardcoding.
	view.start_match({
		"matchId": "ghost-cd-18", "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)},
		"roster": [
			{"playerId": 1, "squadId": 1, "displayName": "Me"},
			{"playerId": 2, "squadId": 2, "displayName": "Rival"},
		],
		"ghostControls": true, "ghostsEnabled": true, "ghostBombCooldownMs": 18000, "finalStageAtMs": 60000,
	}, 1)
	_check(view.apply_snapshot({
		"matchId": "ghost-cd-18", "tick": 20, "elapsedMs": 1000, "tileChanges": [],
		"players": [_player(1, 1, 2, 2, 0, {"cause": "collapse", "tick": 1}), _player(2, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true, "lastBombAtMs": 1000}},
	}), "cooldown 18s: bomb placement snapshot applies")
	_check(cause.text == "Bomb ready in 18 s" and is_equal_approx(bar.max_value, 18000.0),
		"cooldown 18s: reads 18000 ms from match_start")

	view.queue_free()
	await process_frame


func _check_final_stage_fadeout_and_spectate() -> void:
	var view := await _start_match("ghost-final", 1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 1, "displayName": "Mate"},
		{"playerId": 3, "squadId": 2, "displayName": "Rival"},
	], {"ghostControls": true, "ghostsEnabled": true, "ghostBombCooldownMs": 12000, "finalStageAtMs": 5000})
	var results: ResultsView = view._results
	var cause: Label = results.get_node("%Cause")
	var content: Node = cause.get_parent()
	var hint: Label = content.get_node("GhostHint")
	var bar: ProgressBar = content.get_node("GhostCooldownBar")
	var play_again: Button = results.get_node("%PlayAgain")
	var become_ghost: Button = results.get_node("%Spectate").get_parent().get_node("BecomeGhost")

	# Ghost is actively walking before final stage.
	view.clock_override_ms = 4900.0
	_check(view.apply_snapshot({
		"matchId": "ghost-final", "tick": 10, "elapsedMs": 4900, "tileChanges": [],
		"players": [_player(1, 1, 2, 2, 0, {"cause": "collapse", "tick": 1}), _player(2, 1, 5, 5, 3), _player(3, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true}},
	}), "final stage: active ghost before cutoff applies")
	view.clock_override_ms = 4950.0
	_check(view.apply_snapshot({
		"matchId": "ghost-final", "tick": 11, "elapsedMs": 4950, "tileChanges": [],
		"players": [_player(1, 1, 3, 2, 0, {"cause": "collapse", "tick": 1}), _player(2, 1, 5, 5, 3), _player(3, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true}},
	}), "final stage: active ghost mid-step applies")
	view._process(0.016)
	view.clock_override_ms = 4966.0
	view._process(0.016)
	var me: PlayerView = view._player_views[1]
	_check(me.is_sliding(), "final stage: ghost is sliding before cutoff")

	# Switch to spectating before final stage: Play again must stay hidden on the active possession dock.
	view.clock_override_ms = 4980.0
	_check(view.apply_snapshot({
		"matchId": "ghost-final", "tick": 12, "elapsedMs": 4980, "tileChanges": [],
		"players": [_player(1, 1, 3, 2, 0, {"cause": "collapse", "tick": 1}), _player(2, 1, 5, 5, 3), _player(3, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "spectating", "wasGhost": true}},
	}), "pre-final spectate: snapshot applies")
	_check(results.is_spectating() and become_ghost.visible and not play_again.visible,
		"pre-final spectate: Return shown and Play again hidden on active dock")

	# Return to ghost briefly, then trigger final stage.
	view.clock_override_ms = 4990.0
	_check(view.apply_snapshot({
		"matchId": "ghost-final", "tick": 13, "elapsedMs": 4990, "tileChanges": [],
		"players": [_player(1, 1, 4, 5, 0, {"cause": "collapse", "tick": 1}), _player(2, 1, 5, 5, 3), _player(3, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true}},
	}), "pre-final return: ghost active again")
	view.clock_override_ms = 5000.0
	_check(view.apply_snapshot({
		"matchId": "ghost-final", "tick": 100, "elapsedMs": 5000, "finalStage": true, "tileChanges": [],
		"players": [_player(1, 1, 4, 5, 0, {"cause": "collapse", "tick": 1}), _player(2, 1, 5, 5, 3), _player(3, 2, 8, 8, 3)],
		"ghostStates": {1: {"mode": "spectating", "wasGhost": true}},
	}), "final stage: cutoff snapshot applies")
	view.clock_override_ms = 5016.0
	view._process(0.016)
	view.clock_override_ms = -1.0
	_check(not me.is_ghost() and me.is_ghost_gone(), "final stage: ghost marked gone")
	_check(not me.is_sliding() and is_equal_approx(me.get_node("Body").speed_scale, 1.0),
		"final stage: ghost stops walking and resets animation speed")
	_check(results.is_spectating() and view._camera_player_id == 2,
		"final stage: view switches to spectating a living squadmate")
	_check(not become_ghost.visible and not play_again.visible and not bar.visible and not hint.visible,
		"final stage: hides Return, Play again, cooldown bar and ghost hint")
	_check(cause.text.begins_with(ResultsView.GHOST_PLAY_ENDED_NOTICE),
		"final stage: tells player ghosts faded out")
	await create_timer(PlayerView.GHOST_FADE_SEC + 0.1).timeout
	_check(is_zero_approx(me.modulate.a), "final stage: ghost sprite fades out completely")

	# When match finishes, Play again becomes available again on the results screen / post-match dock.
	_check(view.apply_snapshot({
		"matchId": "ghost-final", "tick": 101, "elapsedMs": 5050, "finalStage": true, "tileChanges": [],
		"players": [_player(1, 1, 4, 5, 0, {"cause": "collapse", "tick": 1}), _player(2, 1, 5, 5, 3), _player(3, 2, 8, 8, 0, {"cause": "collapse", "tick": 101})],
		"ghostStates": {1: {"mode": "spectating", "wasGhost": true}},
		"result": {"winnerSquadId": 1, "reason": "last_squad"},
		"squadRank": 1,
	}), "match end: result snapshot applies")
	_check(results.get_node("%Screen").visible and results.get_node("%ResultPlayAgain").visible,
		"match end: full results screen shows Play again")

	view.queue_free()
	await process_frame


func _check_faded_ghost_overhangs_and_minimap() -> void:
	var tiles := _server_file("island.txt")
	var terrain := _server_file("island_terrain.txt")
	var size := Island.size()
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.start_match({
		"matchId": "ghost-island", "tick": 0,
		"map": {"width": size.x, "height": size.y, "tiles": tiles, "name": Island.NAME, "terrain": terrain},
		"roster": [
			{"playerId": 1, "squadId": 1, "displayName": "Me"},
			{"playerId": 2, "squadId": 1, "displayName": "Mate"},
			{"playerId": 3, "squadId": 1, "displayName": "GhostMate"},
			{"playerId": 4, "squadId": 2, "displayName": "Rival"},
		],
		"ghostControls": true, "ghostsEnabled": true, "ghostBombCooldownMs": 10000, "finalStageAtMs": 5000,
	}, 1)

	var behind: Vector2i = Island.Rows.OVERHANGS[0].position
	var overhang: Sprite2D = view.get_node("Map")._overhangs[behind]

	# Active local ghost behind an overhang fades it; minimap shows self & ghost squadmate in GHOST_TINT.
	_check(view.apply_snapshot({
		"matchId": "ghost-island", "tick": 1, "elapsedMs": 100, "tileChanges": [],
		"players": [
			_player(1, 1, behind.x, behind.y, 0, {"cause": "collapse", "tick": 1}),
			_player(2, 1, 50, 50, 3),
			_player(3, 1, 51, 50, 0, {"cause": "collapse", "tick": 1}),
			_player(4, 2, 52, 50, 3),
		],
		"ghostStates": {
			1: {"mode": "ghost", "wasGhost": true},
			3: {"mode": "ghost", "wasGhost": true},
		},
	}), "island ghost: active ghost snapshot applies")
	await create_timer(0.3).timeout
	_check(is_equal_approx(overhang.modulate.a, view.get_node("Map").OVERHANG_ALPHA),
		"island ghost: active ghost behind overhang fades it")

	var dots: Array = view._map_overlay._dots
	_check(dots.size() == 3, "minimap: shows ghost squadmate, living squadmate and active local ghost")
	_check(dots[0].color == ArtStyle.GHOST_TINT and dots[1].color == ArtStyle.SQUAD_COLOR and dots[2].color == ArtStyle.GHOST_TINT,
		"minimap: uses GHOST_TINT for active ghosts and SQUAD_COLOR for living squadmates")

	# After final stage fades ghosts out, invisible ghost stops fading the overhang and leaves the minimap.
	_check(view.apply_snapshot({
		"matchId": "ghost-island", "tick": 100, "elapsedMs": 5000, "finalStage": true, "tileChanges": [],
		"players": [
			_player(1, 1, behind.x, behind.y, 0, {"cause": "collapse", "tick": 1}),
			_player(2, 1, 50, 50, 3),
			_player(3, 1, 51, 50, 0, {"cause": "collapse", "tick": 1}),
			_player(4, 2, 52, 50, 3),
		],
		"ghostStates": {
			1: {"mode": "spectating", "wasGhost": true},
			3: {"mode": "spectating", "wasGhost": true},
		},
	}), "island ghost: final stage fade snapshot applies")
	await create_timer(0.35).timeout
	_check(is_equal_approx(overhang.modulate.a, 1.0),
		"island ghost: faded-out ghost does not keep overhang transparent")
	_check(view._map_overlay._dots.size() == 1 and view._map_overlay._dots[0].color == ArtStyle.SQUAD_COLOR,
		"minimap: removes faded-out ghosts while keeping living squadmates")

	view.queue_free()
	await process_frame


func _check_solo_ghost_minimap_clears_on_fade() -> void:
	var view := await _start_match("ghost-solo-minimap", 1, [
		{"playerId": 1, "squadId": 1, "displayName": "Me"},
		{"playerId": 2, "squadId": 2, "displayName": "Rival"},
	], {"ghostControls": true, "ghostsEnabled": true, "ghostBombCooldownMs": 10000, "finalStageAtMs": 5000})

	_check(view.apply_snapshot({
		"matchId": "ghost-solo-minimap", "tick": 1, "elapsedMs": 100, "tileChanges": [],
		"players": [
			_player(1, 1, 3, 3, 0, {"cause": "collapse", "tick": 1}),
			_player(2, 2, 8, 8, 3),
		],
		"ghostStates": {1: {"mode": "ghost", "wasGhost": true}},
	}), "solo minimap: active ghost snapshot applies")
	_check(view._map_overlay._dots.size() == 1 and view._map_overlay._dots[0].color == ArtStyle.GHOST_TINT,
		"solo minimap: active local ghost shows GHOST_TINT dot")

	_check(view.apply_snapshot({
		"matchId": "ghost-solo-minimap", "tick": 100, "elapsedMs": 5000, "finalStage": true, "tileChanges": [],
		"players": [
			_player(1, 1, 3, 3, 0, {"cause": "collapse", "tick": 1}),
			_player(2, 2, 8, 8, 3),
		],
		"ghostStates": {1: {"mode": "spectating", "wasGhost": true}},
	}), "solo minimap: final stage fade snapshot applies")
	_check(view._map_overlay._dots.is_empty(),
		"solo minimap: clears faded-out local ghost dot when no squadmates remain")

	view.queue_free()
	await process_frame


func _start_match(match_id: String, you_id: int, roster: Array[Dictionary], settings: Dictionary = {}) -> Node2D:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.start_match({
		"matchId": match_id, "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)},
		"roster": roster,
	}.merged(settings), you_id)
	return view


## Holds right, sent with input number seq, and runs the match for a second with no snapshots, so the prediction
## walks you on its own. Returns the sprite's speed in tiles a second over the last 0.8 s, once the walk is under way.
func _walk_speed(view: Node2D, me: PlayerView, seq: int) -> float:
	var map: Node = view.get_node("Map")
	var tile_width: float = map.tile_center(Vector2i(1, 0)).x - map.tile_center(Vector2i.ZERO).x
	view._on_move_input_changed("right", seq)
	var start_x := 0.0
	for frame in 60:
		view.clock_override_ms += 1000.0 / 60.0
		view._process(1.0 / 60.0)
		if frame == 11:
			start_x = me.position.x
	return (me.position.x - start_x) / tile_width / (48.0 / 60.0)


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


func _server_file(file: String) -> String:
	var path := ProjectSettings.globalize_path("res://").path_join("../server/src/maps/" + file).simplify_path()
	return FileAccess.get_file_as_string(path).replace("\r", "").replace("\n", "")


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: " + what)
