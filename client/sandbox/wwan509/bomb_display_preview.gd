extends Node
## Local smoke-test preview for BombView, ExplosionView, and MatchView bomb/explosion snapshots (#105).

const MAP_WIDTH := 17
const MAP_HEIGHT := 11
const LOCAL_PLAYER_ID := 12
const SQUAD_ID := 4
const TICK_MS := 50.0
const CYCLE_TICKS := 140 # 7.0 seconds at 20 Hz
const DEFAULT_FUSE_MS := 2000.0
const EXPLOSION_DURATION_MS := 650.0

## Layout with floor ("."), solid walls ("#"), and breakable walls ("+") to verify blast blocking.
const MAP_ROWS: Array[String] = [
	"#################",
	"#.......+.......#",
	"#.#.#.#.#.#.#.#.#",
	"#...+.......+...#",
	"#.#.#.#.#.#.#.#.#",
	"#..+.........+..#",
	"#.#.#.#.#.#.#.#.#",
	"#.......+.......#",
	"#.#.#.#.#.#.#.#.#",
	"#...............#",
	"#################",
]

const CUSTOM_ID_START := 1000

var _run_id := 1
var _match_id := "bomb-preview-1"
var _tick := 0
var _paused := false
var _next_custom_id := CUSTOM_ID_START
var _custom_bombs: Array[Dictionary] = []
var _custom_explosions: Array[Dictionary] = []
var _status_label: Label

@onready var _match: MatchView = $Match
@onready var _timer: Timer = $SnapshotTimer


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_match.process_mode = Node.PROCESS_MODE_PAUSABLE
	_timer.process_mode = Node.PROCESS_MODE_PAUSABLE
	_create_overlay()
	_start_preview_match()
	_push_snapshot()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_B, KEY_SPACE:
			_drop_custom_bomb(Vector2i(8, 5), DEFAULT_FUSE_MS, 2)
		KEY_P:
			_paused = not _paused
			get_tree().paused = _paused
			_update_status_label()
		KEY_R:
			_restart_cycle()


func _on_timer_timeout() -> void:
	_tick += 1
	_step_custom_entities()
	_push_snapshot()


func _start_preview_match() -> void:
	var tiles := "".join(MAP_ROWS)
	_match.start_match({
		"matchId": _match_id,
		"tick": 0,
		"map": {"width": MAP_WIDTH, "height": MAP_HEIGHT, "tiles": tiles},
		"roster": [
			{"playerId": LOCAL_PLAYER_ID, "squadId": SQUAD_ID, "displayName": "You"},
			{"playerId": 13, "squadId": SQUAD_ID, "displayName": "Squadmate"},
			{"playerId": 14, "squadId": 9, "displayName": "Opponent"},
		],
	}, LOCAL_PLAYER_ID)


func _restart_cycle() -> void:
	_run_id += 1
	_tick = 0
	_paused = false
	get_tree().paused = false
	_custom_bombs.clear()
	_custom_explosions.clear()
	_match_id = "bomb-preview-%d" % _run_id
	_start_preview_match()
	_push_snapshot()


func _drop_custom_bomb(cell: Vector2i, fuse_ms: float, blast_range: int) -> void:
	_next_custom_id += 1
	_custom_bombs.append({
		"bombId": _next_custom_id,
		"x": cell.x,
		"y": cell.y,
		"fuseRemainingMs": fuse_ms,
		"fuseDurationMs": fuse_ms,
		"blastRange": blast_range,
	})
	_tick += 1
	_push_snapshot()


func _step_custom_entities() -> void:
	var next_bombs: Array[Dictionary] = []
	for bomb in _custom_bombs:
		var remaining := float(bomb.fuseRemainingMs) - TICK_MS
		if remaining > 0.0:
			bomb.fuseRemainingMs = remaining
			next_bombs.append(bomb)
		else:
			_next_custom_id += 1
			_custom_explosions.append({
				"explosionId": _next_custom_id,
				"x": bomb.x,
				"y": bomb.y,
				"blastRange": bomb.blastRange,
				"remainingMs": EXPLOSION_DURATION_MS,
				"durationMs": EXPLOSION_DURATION_MS,
			})
	_custom_bombs = next_bombs

	var next_explosions: Array[Dictionary] = []
	for explosion in _custom_explosions:
		var remaining := float(explosion.remainingMs) - TICK_MS
		if remaining > 0.0:
			explosion.remainingMs = remaining
			next_explosions.append(explosion)
	_custom_explosions = next_explosions


func _push_snapshot() -> void:
	var cycle_tick := _tick % CYCLE_TICKS
	var elapsed_ms := float(cycle_tick) * TICK_MS

	var bombs: Array[Dictionary] = []
	var explosions: Array[Dictionary] = []

	# Left bomb (4, 5), range 3, 3.0 s fuse -> explodes at 3.0 s.
	# Demonstrates solid walls ("#") blocking vertically and breakable wall ("+") stopping the blast at (3, 5).
	_append_scripted_bomb(bombs, explosions, 1, Vector2i(4, 5), 3, 0.0, 3000.0, elapsed_ms)

	# Center-right bomb (11, 5), range 3, 3.5 s fuse -> explodes at 4.0 s.
	_append_scripted_bomb(bombs, explosions, 2, Vector2i(11, 5), 3, 500.0, 3500.0, elapsed_ms)

	# Upper chain bomb (11, 3), range 2, planted with 4.5 s fuse -> detonated early by bomb 2 at 4.0 s!
	var chain_trigger_ms := 4000.0
	if elapsed_ms >= 1000.0 and elapsed_ms < chain_trigger_ms:
		bombs.append({
			"bombId": 3,
			"x": 11,
			"y": 3,
			"fuseRemainingMs": 4500.0 - (elapsed_ms - 1000.0),
			"fuseDurationMs": 4500.0,
			"blastRange": 2,
		})
	elif elapsed_ms >= chain_trigger_ms and elapsed_ms < chain_trigger_ms + EXPLOSION_DURATION_MS:
		explosions.append({
			"explosionId": 103,
			"x": 11,
			"y": 3,
			"blastRange": 2,
			"remainingMs": EXPLOSION_DURATION_MS - (elapsed_ms - chain_trigger_ms),
			"durationMs": EXPLOSION_DURATION_MS,
		})

	bombs.append_array(_custom_bombs)
	explosions.append_array(_custom_explosions)

	_match.apply_snapshot({
		"matchId": _match_id,
		"tick": _tick,
		"elapsedMs": int(_tick * TICK_MS),
		"players": [
			{"playerId": LOCAL_PLAYER_ID, "squadId": SQUAD_ID, "x": 8, "y": 5, "facing": "down"},
			{"playerId": 13, "squadId": SQUAD_ID, "x": 7, "y": 7, "facing": "right"},
			{"playerId": 14, "squadId": 9, "x": 13, "y": 7, "facing": "left"},
		],
		"bombs": bombs,
		"explosions": explosions,
	})
	_update_status_label()


func _append_scripted_bomb(
		bombs: Array[Dictionary],
		explosions: Array[Dictionary],
		bomb_id: int,
		cell: Vector2i,
		blast_range: int,
		start_ms: float,
		fuse_ms: float,
		elapsed_ms: float
) -> void:
	var detonate_ms := start_ms + fuse_ms
	if elapsed_ms >= start_ms and elapsed_ms < detonate_ms:
		bombs.append({
			"bombId": bomb_id,
			"x": cell.x,
			"y": cell.y,
			"fuseRemainingMs": detonate_ms - elapsed_ms,
			"fuseDurationMs": fuse_ms,
			"blastRange": blast_range,
		})
	elif elapsed_ms >= detonate_ms and elapsed_ms < detonate_ms + EXPLOSION_DURATION_MS:
		explosions.append({
			"explosionId": 100 + bomb_id,
			"x": cell.x,
			"y": cell.y,
			"blastRange": blast_range,
			"remainingMs": EXPLOSION_DURATION_MS - (elapsed_ms - detonate_ms),
			"durationMs": EXPLOSION_DURATION_MS,
		})


func _create_overlay() -> void:
	var overlay := CanvasLayer.new()
	overlay.layer = 10
	add_child(overlay)

	_status_label = Label.new()
	_status_label.position = Vector2(20, 16)
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_label.add_theme_font_size_override("font_size", 20)
	_status_label.add_theme_color_override("font_color", Color("e8f2ff"))
	_status_label.add_theme_color_override("font_outline_color", Color("122129"))
	_status_label.add_theme_constant_override("outline_size", 5)
	overlay.add_child(_status_label)


func _update_status_label() -> void:
	var state := "PAUSED" if _paused else "RUNNING"
	_status_label.text = (
		"Bomb & Explosion Preview (#105) [%s]  |  [B / Space] drop bomb  [P] pause  [R] restart"
		% state
	)
