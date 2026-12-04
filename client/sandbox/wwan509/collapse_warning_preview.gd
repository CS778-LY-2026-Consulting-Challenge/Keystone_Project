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

const ISLAND_WAVES: Array[Vector2i] = [
	Vector2i(0, 5),
	Vector2i(5, 10),
	Vector2i(10, 15),
]

var _run_id := 1
var _match_id := "collapse-preview-1"
var _use_island := true
var _tick := 0
var _elapsed_ms := 0
var _wave_index := 0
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
	_restart_cycle()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_M:
			if not _island_tiles.is_empty():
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
	_elapsed_ms = 0
	_wave_index = 0
	_paused = false
	get_tree().paused = false
	_match_id = "collapse-preview-%d" % _run_id

	var map_dict: Dictionary
	if _use_island:
		_map_size = Island.size()
		_tiles = _island_tiles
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
	var total_duration_ms := waves.size() * WAVE_PERIOD_MS + 3000
	var match_start := {
		"matchId": _match_id,
		"tick": 0,
		"matchDurationMs": total_duration_ms,
		"finalStageAtMs": (waves.size() - 1) * WAVE_PERIOD_MS + CALM_DURATION_MS,
		"map": map_dict,
		"roster": [
			{"playerId": LOCAL_PLAYER_ID, "squadId": SQUAD_ID, "displayName": "You"},
			{"playerId": 13, "squadId": SQUAD_ID, "displayName": "Squadmate"},
			{"playerId": 14, "squadId": 9, "displayName": "Opponent"},
		],
	}
	if _use_island:
		match_start["collapseShape"] = "coastline"
	_match.start_match(match_start, LOCAL_PLAYER_ID)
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
		if _elapsed_ms >= collapse_at:
			tile_changes = _collapse_band(band.x, band.y)
			_wave_index += 1
		elif _elapsed_ms >= warning_start:
			warning = {"currentInset": band.x, "nextInset": band.y}
	elif _elapsed_ms >= waves.size() * WAVE_PERIOD_MS + 3000:
		_restart_cycle()
		return

	# Position the local player near the collapsing edge so both the warning band and safe zone are in view.
	var anchor := _focus_tile()
	var mate := Vector2i(clampi(anchor.x + 2, 1, _map_size.x - 2), anchor.y)
	var rival := Vector2i(clampi(anchor.x - 1, 1, _map_size.x - 2), clampi(anchor.y + 1, 1, _map_size.y - 2))

	_match.apply_snapshot({
		"matchId": _match_id,
		"tick": _tick,
		"elapsedMs": _elapsed_ms,
		"collapseWarning": warning,
		"tileChanges": tile_changes,
		"players": [
			{"playerId": LOCAL_PLAYER_ID, "squadId": SQUAD_ID, "x": anchor.x, "y": anchor.y, "facing": "right", "hp": 3, "invulnerableUntilMs": 0},
			{"playerId": 13, "squadId": SQUAD_ID, "x": mate.x, "y": mate.y, "facing": "left", "hp": 3, "invulnerableUntilMs": 0},
			{"playerId": 14, "squadId": 9, "x": rival.x, "y": rival.y, "facing": "down", "hp": 3, "invulnerableUntilMs": 0},
		],
		"bombs": [],
		"explosions": [],
	})
	_update_status_label()


func _focus_tile() -> Vector2i:
	if not _use_island:
		return Vector2i(PLAIN_SIZE.x / 2, PLAIN_SIZE.y / 2)
	var waves := _current_waves()
	var safe_inset := waves[mini(_wave_index, waves.size() - 1)].y
	# Place the camera along the south-west Bamboo Forest coastline so the organic curve is clearly in view.
	var offset := int(round(safe_inset * 0.87)) + 6
	return Vector2i(clampi(18 + offset, 20, 48), clampi(82 - offset, 52, 82))


func _collapse_band(current_inset: int, next_inset: int) -> Array[Dictionary]:
	var changes: Array[Dictionary] = []
	if _use_island and not _island_dist_sq.is_empty():
		var cur_safe := CollapseWarningView.build_island_safe_mask(_map_size, _island_solid, _island_dist_sq, current_inset)
		var nxt_safe := CollapseWarningView.build_island_safe_mask(_map_size, _island_solid, _island_dist_sq, next_inset)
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
	return ISLAND_WAVES if _use_island else PLAIN_WAVES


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
	var state := "PAUSED" if _paused else "RUNNING"
	var map_label := "Island" if _use_island else "Plain"
	var waves := _current_waves()
	var wave_text := "Done" if _wave_index >= waves.size() else "Wave %d/%d" % [_wave_index + 1, waves.size()]
	_status_label.text = (
		"Collapse Warning Preview (#108) [%s | %s | %s]  |  [M] map  [W] jump to flash  [P] pause  [R] restart"
		% [state, map_label, wave_text]
	)
