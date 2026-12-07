extends Node
## Local smoke-test preview for client ghosts (#112).
## Press F6 in Godot to test knockout -> Become a ghost (80% speed, semi-transparent blue),
## Space to place a ghost bomb with server-configured cooldown, Spectate / Return as a ghost,
## and the final-stage fade-out into spectating without needing a server.

const MAP_WIDTH := 15
const MAP_HEIGHT := 11
const TICK_MS := 50
const LIVING_STEP_TICKS := 4 # 5 tiles/s at 20 Hz
const GHOST_STEP_TICKS := 5  # 4 tiles/s (80% speed)
const FUSE_MS := 2500
const EXPLOSION_MS := 650
const FINAL_STAGE_AT_MS := 45000
const MATCH_DURATION_MS := 60000
const COOLDOWN_OPTIONS_MS: Array[int] = [10000, 12000, 15000]

const LOCAL_ID := 1
const MATE_ID := 2
const RIVAL_ID := 3

const ROWS: Array[String] = [
	"###############",
	"#...++...++...#",
	"#.#.#..#..#.#.#",
	"#..+.......+..#",
	"#.#..++#++..#.#",
	"#.............#",
	"#.#..++#++..#.#",
	"#..+.......+..#",
	"#.#.#..#..#.#.#",
	"#...++...++...#",
	"###############",
]

const MATE_LOOP: Array[Vector2i] = [
	Vector2i(11, 5), Vector2i(12, 5), Vector2i(13, 5),
	Vector2i(13, 4), Vector2i(13, 3), Vector2i(12, 3), Vector2i(11, 3), Vector2i(11, 4),
]
const RIVAL_LOOP: Array[Vector2i] = [
	Vector2i(7, 1), Vector2i(8, 1), Vector2i(8, 2), Vector2i(8, 3),
	Vector2i(7, 3), Vector2i(6, 3), Vector2i(6, 2), Vector2i(6, 1),
]

var _run_id := 0
var _match_id := ""
var _cooldown_option_index := 1 # Starts at 12 s to prove cooldown comes from match_start, not hardcoded 10 s.
var _cooldown_ms := COOLDOWN_OPTIONS_MS[1]
var _tick := 0
var _elapsed_ms := 0
var _tiles: PackedStringArray = PackedStringArray()
var _players: Dictionary = {}
var _ghost_mode := ""
var _was_ghost := false
var _last_bomb_ms := -1
var _held_move := "none"
var _pending_bomb := false
var _next_move_tick := 0
var _bombs: Array[Dictionary] = []
var _explosions: Array[Dictionary] = []
var _next_bomb_id := 1
var _status_label: Label

@onready var _match: MatchView = $Match
@onready var _timer: Timer = $SnapshotTimer


func _ready() -> void:
	_create_overlay()
	_match._input_handler.input_sent.connect(_on_input_sent)
	_match._results.knockout_choice_requested.connect(_on_knockout_choice)
	_restart()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.keycode:
		KEY_K:
			_knock_out_local()
		KEY_F:
			_jump_to_final_stage()
		KEY_C:
			_cooldown_option_index = (_cooldown_option_index + 1) % COOLDOWN_OPTIONS_MS.size()
			_cooldown_ms = COOLDOWN_OPTIONS_MS[_cooldown_option_index]
			_restart()
		KEY_R:
			_restart()


func _restart() -> void:
	_run_id += 1
	_match_id = "ghost-preview-%d" % _run_id
	_tick = 0
	_elapsed_ms = 0
	_ghost_mode = ""
	_was_ghost = false
	_last_bomb_ms = -1
	_held_move = "none"
	_pending_bomb = false
	_next_move_tick = 0
	_bombs.clear()
	_explosions.clear()
	_next_bomb_id = 1
	_tiles = PackedStringArray(ROWS)

	_players = {
		LOCAL_ID: {"playerId": LOCAL_ID, "squadId": 1, "x": 2, "y": 5, "facing": "right", "hp": 3, "invulnerableUntilMs": 0},
		MATE_ID: {"playerId": MATE_ID, "squadId": 1, "x": MATE_LOOP[0].x, "y": MATE_LOOP[0].y, "facing": "right", "hp": 3, "invulnerableUntilMs": 0},
		RIVAL_ID: {"playerId": RIVAL_ID, "squadId": 2, "x": RIVAL_LOOP[0].x, "y": RIVAL_LOOP[0].y, "facing": "right", "hp": 3, "invulnerableUntilMs": 0},
	}

	_match.start_match({
		"matchId": _match_id,
		"tick": 0,
		"map": {"width": MAP_WIDTH, "height": MAP_HEIGHT, "tiles": "".join(_tiles)},
		"roster": [
			{"playerId": LOCAL_ID, "squadId": 1, "displayName": "You", "character": "knight"},
			{"playerId": MATE_ID, "squadId": 1, "displayName": "Squadmate", "character": "ninja_blue"},
			{"playerId": RIVAL_ID, "squadId": 2, "displayName": "Rival", "character": "ninja_red"},
		],
		"matchDurationMs": MATCH_DURATION_MS,
		"finalStageAtMs": FINAL_STAGE_AT_MS,
		"ghostControls": true,
		"ghostsEnabled": true,
		"ghostBombCooldownMs": _cooldown_ms,
	}, LOCAL_ID)
	_push_snapshot([])
	_update_overlay()


func _on_input_sent(move: String, place_bomb: bool, _detonate: bool) -> void:
	_held_move = move
	if place_bomb:
		_pending_bomb = true


func _on_knockout_choice(choice: String) -> void:
	if _elapsed_ms >= FINAL_STAGE_AT_MS:
		return
	if choice == "ghost":
		_ghost_mode = "ghost"
		_was_ghost = true
		_held_move = "none"
		_pending_bomb = false
		_next_move_tick = _tick
	elif choice == "spectate":
		_ghost_mode = "spectating"
		_held_move = "none"
		_pending_bomb = false
	_update_overlay()


func _knock_out_local() -> void:
	var local: Dictionary = _players[LOCAL_ID]
	if int(local.hp) == 0:
		return
	local.hp = 0
	local["knockout"] = {"cause": "bomb", "tick": _tick, "bombId": 99, "ownerPlayerId": RIVAL_ID, "ownerSquadId": 2}
	_ghost_mode = "choosing" if _elapsed_ms < FINAL_STAGE_AT_MS else "spectating"
	_held_move = "none"
	_pending_bomb = false
	_update_overlay()


func _jump_to_final_stage() -> void:
	if int(_players[LOCAL_ID].hp) > 0:
		_knock_out_local()
		_ghost_mode = "ghost"
		_was_ghost = true
		_push_snapshot([])
	_elapsed_ms = FINAL_STAGE_AT_MS
	_tick = maxi(_tick + 1, floori(float(_elapsed_ms) / TICK_MS))
	_ghost_mode = "spectating"
	_held_move = "none"
	_pending_bomb = false
	_push_snapshot([])
	_update_overlay()


func _on_timer_timeout() -> void:
	_tick += 1
	_elapsed_ms += TICK_MS
	if _elapsed_ms >= FINAL_STAGE_AT_MS and _ghost_mode in ["choosing", "ghost"]:
		_ghost_mode = "spectating"
		_held_move = "none"
		_pending_bomb = false

	_step_npcs()
	_step_local()
	var tile_changes := _step_bombs_and_explosions()
	_push_snapshot(tile_changes)
	_update_overlay()


func _step_npcs() -> void:
	if _tick % 8 != 0:
		return
	var step := _tick / 8
	_move_npc(MATE_ID, MATE_LOOP[step % MATE_LOOP.size()])
	_move_npc(RIVAL_ID, RIVAL_LOOP[step % RIVAL_LOOP.size()])


func _move_npc(id: int, target: Vector2i) -> void:
	var p: Dictionary = _players[id]
	var dx := target.x - int(p.x)
	var dy := target.y - int(p.y)
	if dx > 0:
		p.facing = "right"
	elif dx < 0:
		p.facing = "left"
	elif dy > 0:
		p.facing = "down"
	elif dy < 0:
		p.facing = "up"
	p.x = target.x
	p.y = target.y


func _step_local() -> void:
	var local: Dictionary = _players[LOCAL_ID]
	var alive := int(local.hp) > 0
	var is_ghost := _ghost_mode == "ghost"
	if not alive and not is_ghost:
		_pending_bomb = false
		return

	if _held_move != "none":
		local.facing = _held_move
		if _tick >= _next_move_tick:
			var delta := _dir_vec(_held_move)
			var nx := int(local.x) + delta.x
			var ny := int(local.y) + delta.y
			if _is_open_floor(nx, ny):
				local.x = nx
				local.y = ny
			_next_move_tick = _tick + (GHOST_STEP_TICKS if is_ghost else LIVING_STEP_TICKS)

	if _pending_bomb:
		_pending_bomb = false
		var can_place := true
		if is_ghost and _last_bomb_ms >= 0 and _elapsed_ms - _last_bomb_ms < _cooldown_ms:
			can_place = false
		for b: Dictionary in _bombs:
			if int(b.x) == int(local.x) and int(b.y) == int(local.y):
				can_place = false
				break
		if can_place:
			var origin := Vector2i(int(local.x), int(local.y))
			_bombs.append({
				"bombId": _next_bomb_id,
				"x": origin.x,
				"y": origin.y,
				"fuseRemainingMs": FUSE_MS,
				"fuseDurationMs": FUSE_MS,
				"blastCells": _cells_to_dicts(_match._map.compute_blast_cells(origin, 2)),
			})
			_next_bomb_id += 1
			if is_ghost:
				_last_bomb_ms = _elapsed_ms


func _step_bombs_and_explosions() -> Array[Dictionary]:
	var tile_changes: Array[Dictionary] = []
	var next_explosions: Array[Dictionary] = []
	for exp: Dictionary in _explosions:
		exp.remainingMs = int(exp.remainingMs) - TICK_MS
		if int(exp.remainingMs) > 0:
			next_explosions.append(exp)
	_explosions = next_explosions

	var next_bombs: Array[Dictionary] = []
	for bomb: Dictionary in _bombs:
		bomb.fuseRemainingMs = int(bomb.fuseRemainingMs) - TICK_MS
		if int(bomb.fuseRemainingMs) <= 0:
			var cells := _match._map.compute_blast_cells(Vector2i(int(bomb.x), int(bomb.y)), 2)
			for cell: Vector2i in cells:
				if _tile_at(cell.x, cell.y) == "+":
					_set_tile(cell.x, cell.y, ".")
					tile_changes.append({"x": cell.x, "y": cell.y, "tile": "."})
			_explosions.append({
				"explosionId": bomb.bombId,
				"x": bomb.x,
				"y": bomb.y,
				"remainingMs": EXPLOSION_MS,
				"durationMs": EXPLOSION_MS,
				"cells": _cells_to_dicts(cells),
			})
		else:
			bomb.blastCells = _cells_to_dicts(_match._map.compute_blast_cells(Vector2i(int(bomb.x), int(bomb.y)), 2))
			next_bombs.append(bomb)
	_bombs = next_bombs
	return tile_changes


func _push_snapshot(tile_changes: Array[Dictionary]) -> void:
	var ghost_states: Dictionary = {}
	if not _ghost_mode.is_empty():
		var entry := {"playerId": LOCAL_ID, "mode": _ghost_mode}
		if _was_ghost:
			entry["wasGhost"] = true
		if _last_bomb_ms >= 0:
			entry["lastBombAtMs"] = _last_bomb_ms
		ghost_states[LOCAL_ID] = entry

	_match.apply_snapshot({
		"matchId": _match_id,
		"tick": _tick,
		"ackSeq": _tick,
		"elapsedMs": _elapsed_ms,
		"finalStage": _elapsed_ms >= FINAL_STAGE_AT_MS,
		"players": [_players[LOCAL_ID].duplicate(true), _players[MATE_ID].duplicate(true), _players[RIVAL_ID].duplicate(true)],
		"bombs": _bombs.duplicate(true),
		"explosions": _explosions.duplicate(true),
		"tileChanges": tile_changes,
		"ghostStates": ghost_states,
	})


func _create_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 14
	add_child(layer)
	_status_label = Label.new()
	_status_label.position = Vector2(32, 148)
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_label.add_theme_font_size_override("font_size", 22)
	_status_label.add_theme_color_override("font_color", Color("e5eff5"))
	_status_label.add_theme_color_override("font_outline_color", Color("1b1826"))
	_status_label.add_theme_constant_override("outline_size", 6)
	layer.add_child(_status_label)


func _update_overlay() -> void:
	var state := "alive" if _ghost_mode.is_empty() else _ghost_mode
	_status_label.text = "Ghost preview (#112) · State: %s · Cooldown: %d s\nK: knock out · Space: bomb · F: final stage · C: cycle cooldown · R: restart" % [
		state,
		int(_cooldown_ms / 1000.0),
	]


func _tile_at(x: int, y: int) -> String:
	if x < 0 or y < 0 or x >= MAP_WIDTH or y >= MAP_HEIGHT:
		return "#"
	return _tiles[y].substr(x, 1)


func _set_tile(x: int, y: int, ch: String) -> void:
	var row := _tiles[y]
	_tiles[y] = row.substr(0, x) + ch + row.substr(x + 1)


func _is_open_floor(x: int, y: int) -> bool:
	if _tile_at(x, y) != ".":
		return false
	for bomb: Dictionary in _bombs:
		if int(bomb.x) == x and int(bomb.y) == y:
			return false
	return true


static func _dir_vec(move: String) -> Vector2i:
	match move:
		"up": return Vector2i(0, -1)
		"down": return Vector2i(0, 1)
		"left": return Vector2i(-1, 0)
		"right": return Vector2i(1, 0)
	return Vector2i.ZERO


static func _cells_to_dicts(cells: Array[Vector2i]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for cell: Vector2i in cells:
		out.append({"x": cell.x, "y": cell.y})
	return out
