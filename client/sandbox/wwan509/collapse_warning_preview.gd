extends Node
## Local smoke-test preview for the 5-second collapse warning flash (#108).
## Press F6 in Godot to watch waves flash for 5 seconds and then collapse on both the plain arena and the island map.

const Island = preload("res://match/map/island.gd")
const CollapseWarningView = preload("res://match/map/collapse_warning.gd")

const PLAIN_SIZE := Vector2i(20, 16)
const LOCAL_PLAYER_ID := 12
const SQUAD_ID := 4
const TICK_MS := 50
const WARNING_DURATION_MS := 5000
const CALM_DURATION_MS := 2500
const WAVE_PERIOD_MS := CALM_DURATION_MS + WARNING_DURATION_MS

const PLAIN_WAVES: Array[Vector2i] = [
	Vector2i(0, 2),
	Vector2i(2, 4),
	Vector2i(4, 6),
]

const ALL_WAVES: Array[Vector2i] = [
	Vector2i(0, 5), Vector2i(5, 10), Vector2i(10, 15),
	Vector2i(15, 20), Vector2i(20, 25), Vector2i(25, 30),
	Vector2i(30, 35), Vector2i(35, 40), Vector2i(40, 45),
]
var _end_hold_ms := 3000
var _overview := false
var _from_span := 100.0
var _to_span := 100.0
const FINAL_WAVE: Array[Vector2i] = [Vector2i(40, 45)]
var _final_preview := false
var _run_id := 1
var _match_id := "collapse-preview-1"
var _use_island := true
var _tick := 0
var _elapsed_ms := 0
var _wave_index := 0
var _focused_wave := -1
var _crossing := Vector2i.ZERO
var _mate := Vector2i.ZERO
var _rival := Vector2i.ZERO
var _falling: Array[Dictionary] = []
var _paused := false
var _map_size := PLAIN_SIZE
var _tiles := ""
var _island_tiles := ""
var _island_terrain := ""
var _island_dist_sq := PackedInt32Array()
var _island_solid := PackedByteArray()
var _status_label: Label

@onready var _match: MatchView = $Match
@onready var _timer: Timer = $SnapshotTimer


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_match.process_mode = Node.PROCESS_MODE_PAUSABLE
	_timer.process_mode = Node.PROCESS_MODE_PAUSABLE
	_load_island_files()
	if _island_tiles.is_empty():
		_use_island = false
	_create_overlay()
	_final_preview = _use_island and "--final-preview" in OS.get_cmdline_user_args()
	_overview = _use_island and not _final_preview and "--all-waves" in OS.get_cmdline_user_args()
	_restart_cycle()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_O:
			if not _island_tiles.is_empty():
				_use_island = true
				_final_preview = false
				_overview = not _overview
				_restart_cycle()
		KEY_F:
			if not _island_tiles.is_empty():
				_use_island = true
				_overview = false
				_final_preview = not _final_preview
				_restart_cycle()
		KEY_M:
			if not _island_tiles.is_empty():
				_final_preview = false
				_overview = false
				_use_island = not _use_island
				_restart_cycle()
		KEY_W:
			_jump_to_warning()
		KEY_P:
			_paused = not _paused
			get_tree().paused = _paused
			_update_status_label()
		KEY_R:
			_restart_cycle()


func _on_timer_timeout() -> void:
	_tick += 1
	_elapsed_ms += TICK_MS
	_push_snapshot()


func _restart_cycle() -> void:
	_run_id += 1
	_tick = 0
	_elapsed_ms = 0 if _overview else CALM_DURATION_MS
	_from_span = 100.0
	_to_span = 100.0
	_focused_wave = -1
	_wave_index = 0
	_paused = false
	get_tree().paused = false
	_match_id = "collapse-preview-%d" % _run_id

	var map_dict: Dictionary
	if _use_island:
		_map_size = Island.size()
		_tiles = _island_tiles
		if _final_preview:
			var bytes := _tiles.to_ascii_buffer()
			for change in _collapse_band(0, 40):
				bytes[change.y * _map_size.x + change.x] = 126 # '~'
			_tiles = bytes.get_string_from_ascii()
		map_dict = {
			"width": _map_size.x,
			"height": _map_size.y,
			"tiles": _tiles,
			"name": Island.NAME,
			"terrain": _island_terrain,
		}
	else:
		_map_size = PLAIN_SIZE
		_tiles = _build_plain_tiles()
		map_dict = {
			"width": _map_size.x,
			"height": _map_size.y,
			"tiles": _tiles,
		}

	var waves := _current_waves()
	_end_hold_ms = 8000 if _overview else 3000
	var total_duration_ms := waves.size() * WAVE_PERIOD_MS + _end_hold_ms
	var match_start := {
		"matchId": _match_id,
		"tick": 0,
		"matchDurationMs": total_duration_ms,
		"map": map_dict,
		"roster": [
			{"playerId": LOCAL_PLAYER_ID, "squadId": SQUAD_ID, "displayName": "You"},
			{"playerId": 13, "squadId": SQUAD_ID, "displayName": "Squadmate"},
			{"playerId": 14, "squadId": 9, "displayName": "Opponent"},
		],
	}
	if _use_island:
		match_start["collapseShape"] = "coastline"
		match_start["symmetricFinal"] = true
	_match.start_match(match_start, LOCAL_PLAYER_ID)
	_match._hud.visible = not _overview
	_match._map_overlay.visible = not _overview
	_match._match_status.visible = not _overview
	_status_label.add_theme_font_size_override("font_size", 30 if _overview else 20)
	if _overview or _final_preview:
		_crossing = Vector2i(50, 50)
		_mate = Vector2i(53, 49)
		_rival = Vector2i(46, 49)
	# Frame the crossing closely without changing the camera in a real match.
	var camera: Camera2D = _match.get_node("Camera2D")
	camera.drag_horizontal_enabled = false
	camera.drag_vertical_enabled = false
	camera.zoom *= 0.68 if _final_preview else 1.5
	camera.limit_enabled = false
	_push_snapshot()


func _jump_to_warning() -> void:
	var waves := _current_waves()
	if _wave_index >= waves.size():
		_restart_cycle()
		return
	var warning_start := _wave_index * WAVE_PERIOD_MS + CALM_DURATION_MS
	if _elapsed_ms < warning_start:
		_elapsed_ms = warning_start
		_tick += 1
		_push_snapshot()


func _push_snapshot() -> void:
	var waves := _current_waves()
	var tile_changes: Array[Dictionary] = []
	var warning: Variant = null

	if _wave_index < waves.size():
		var wave_start := _wave_index * WAVE_PERIOD_MS
		var warning_start := wave_start + CALM_DURATION_MS
		var collapse_at := wave_start + WAVE_PERIOD_MS
		var band := waves[_wave_index]
		# Hold the previous crossing while the floor drops and the debris settles.
		if _focused_wave != _wave_index and _elapsed_ms >= warning_start - 500:
			_focused_wave = _wave_index
			_falling = _collapse_band(band.x, band.y)
			if not _final_preview and not _overview:
				_crossing = _find_crossing()
		if _elapsed_ms >= collapse_at:
			tile_changes = _falling
			if _overview:
				_frame_remaining_land(band.y)
			_wave_index += 1
		elif _elapsed_ms >= warning_start:
			warning = {"currentInset": band.x, "nextInset": band.y}
	elif _elapsed_ms >= waves.size() * WAVE_PERIOD_MS + _end_hold_ms:
		_restart_cycle()
		return

	# Stand on the last dangerous tile through !, 3, 2, 1 and subsidence, then step across before it falls.
	var retreat_at := (_focused_wave + 1) * WAVE_PERIOD_MS - 650
	if _overview:
		var since_drop := _elapsed_ms - _wave_index * WAVE_PERIOD_MS
		var span := lerpf(_from_span, _to_span, smoothstep(850.0, 2200.0, float(since_drop)))
		var camera: Camera2D = _match.get_node("Camera2D")
		var map: Node2D = _match.get_node("Map")
		camera.zoom = Vector2.ONE * get_viewport().get_visible_rect().size.y / ((span + 5.0) * map.tile_size().y)
	var anchor := _crossing if _overview or _final_preview or _elapsed_ms < retreat_at else _crossing + Vector2i.UP

	_match.apply_snapshot({
		"matchId": _match_id,
		"tick": _tick,
		"elapsedMs": _elapsed_ms,
		"collapseWarning": warning,
		"tileChanges": tile_changes,
		"players": [
			{"playerId": LOCAL_PLAYER_ID, "squadId": SQUAD_ID, "x": anchor.x, "y": anchor.y, "facing": "right", "hp": 3, "invulnerableUntilMs": 0},
			{"playerId": 13, "squadId": SQUAD_ID, "x": _mate.x, "y": _mate.y, "facing": "left", "hp": 3, "invulnerableUntilMs": 0},
			{"playerId": 14, "squadId": 9, "x": _rival.x, "y": _rival.y, "facing": "down", "hp": 3, "invulnerableUntilMs": 0},
		],
		"bombs": [],
		"explosions": [],
	})
	_update_status_label()


# Keep the entire coast in view, zooming only between collapse animations.
func _frame_remaining_land(inset: int) -> void:
	var safe := CollapseWarningView.build_island_safe_mask(_map_size, _island_solid, _island_dist_sq, inset, true)
	_from_span = _to_span
	_to_span = 0.0
	for y in range(_map_size.y):
		for x in range(_map_size.x):
			if safe[y * _map_size.x + x]:
				_to_span = maxf(_to_span, 2.0 * maxf(absf(x - 50.0), absf(y - 50.0)))


func _find_crossing() -> Vector2i:
	# Find an open south-facing shore with room for both observers on safe ground.
	var map: Node2D = _match.get_node("Map")
	var falling := {}
	for change in _falling:
		falling[Vector2i(change.x, change.y)] = true
	var best := Vector2i.ZERO
	var best_score := -INF
	for tile: Vector2i in falling:
		var safe := tile + Vector2i.UP
		if not map.is_floor_tile(tile) or not map.is_floor_tile(safe) or falling.has(safe):
			continue
		var score := -absf(tile.x - _map_size.x * 0.5)
		if score <= best_score:
			continue
		var observers: Array[Vector2i] = []
		for dx in [-2, 2, -3, 3, -1, 1]:
			var neighbor := safe + Vector2i(dx, 0)
			if map.is_floor_tile(neighbor) and not falling.has(neighbor):
				observers.append(neighbor)
		if observers.size() >= 2:
			best = tile
			best_score = score
			_rival = observers[0]
			_mate = observers[1]
	return best


func _collapse_band(current_inset: int, next_inset: int) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	if _use_island and not _island_dist_sq.is_empty():
		var cur_safe := CollapseWarningView.build_island_safe_mask(_map_size, _island_solid, _island_dist_sq, current_inset)
		var nxt_safe := CollapseWarningView.build_island_safe_mask(_map_size, _island_solid, _island_dist_sq, next_inset, true)
		for y in range(_map_size.y):
			var row_offset := y * _map_size.x
			for x in range(_map_size.x):
				var idx := row_offset + x
				if cur_safe[idx] == 1 and nxt_safe[idx] == 0:
					changes.append({"x": x, "y": y, "tile": "~"})
		return changes
	for y in range(current_inset, _map_size.y - current_inset):
		var in_inner_y := y >= next_inset and y < _map_size.y - next_inset
		for x in range(current_inset, _map_size.x - current_inset):
			if in_inner_y and x >= next_inset and x < _map_size.x - next_inset:
				continue
			changes.append({"x": x, "y": y, "tile": "~"})
	return changes


func _current_waves() -> Array[Vector2i]:
	if _overview:
		return ALL_WAVES
	if _final_preview:
		return FINAL_WAVE
	return ALL_WAVES.slice(0, 3) if _use_island else PLAIN_WAVES


func _build_plain_tiles() -> String:
	var rows: PackedStringArray = []
	for y in range(PLAIN_SIZE.y):
		var row := ""
		for x in range(PLAIN_SIZE.x):
			if x == 0 or y == 0 or x == PLAIN_SIZE.x - 1 or y == PLAIN_SIZE.y - 1:
				row += "#"
			elif (x % 4 == 2) and (y % 4 == 2):
				row += "#"
			elif (x % 4 == 1) and (y % 4 == 3):
				row += "+"
			else:
				row += "."
		rows.append(row)
	return "".join(rows)


func _load_island_files() -> void:
	var base := ProjectSettings.globalize_path("res://").path_join("../server/src/maps/").simplify_path()
	if FileAccess.file_exists(base.path_join("island.txt")):
		_island_tiles = FileAccess.get_file_as_string(base.path_join("island.txt")).replace("\r", "").replace("\n", "")
		_island_dist_sq = CollapseWarningView.build_island_dist_sq(Island.Rows.ROWS)
		_island_solid = CollapseWarningView.build_solid_mask(Island.Rows.ROWS)
	if FileAccess.file_exists(base.path_join("island_terrain.txt")):
		_island_terrain = FileAccess.get_file_as_string(base.path_join("island_terrain.txt")).replace("\r", "").replace("\n", "")


func _create_overlay() -> void:
	var overlay := CanvasLayer.new()
	overlay.layer = 12
	add_child(overlay)

	_status_label = Label.new()
	_status_label.position = Vector2(20, 84)
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_label.add_theme_font_size_override("font_size", 20)
	_status_label.add_theme_color_override("font_color", Color("e8f2ff"))
	_status_label.add_theme_color_override("font_outline_color", Color("122129"))
	_status_label.add_theme_constant_override("outline_size", 5)
	overlay.add_child(_status_label)


func _update_status_label() -> void:
	if _overview:
		var wave := mini(_wave_index + 1, ALL_WAVES.size())
		var remaining := wave * WAVE_PERIOD_MS - _elapsed_ms
		var phase := "Warning in %.1fs" % ((remaining - WARNING_DURATION_MS) / 1000.0)
		if _wave_index == ALL_WAVES.size():
			phase = "Final arena"
		elif remaining <= WARNING_DURATION_MS:
			phase = "Collapse in %.1fs" % (remaining / 1000.0)
		elif _wave_index > 0 and remaining > WAVE_PERIOD_MS - 850:
			wave -= 1
			phase = "Collapsing"
		_status_label.text = "ISLAND   /   %d of 9\n%s\n\n[P] %s\n[R] Replay\n[O] Close-up\n[F] Final arena" % [
			wave, phase, "Resume" if _paused else "Pause"]
		return
	var state := "PAUSED" if _paused else "RUNNING"
	var map_label := "Island" if _use_island else "Plain"
	var waves := _current_waves()
	var wave_text := "Wave 9/9" if _final_preview else "Wave %d/%d" % [_focused_wave + 1, waves.size()]
	_status_label.text = (
		"Collapse Warning Preview (#108) [%s | %s | %s]  |  [O] all waves  [F] final  [M] map  [W] skip wait  [P] pause  [R] restart"
		% [state, map_label, wave_text]
	)
