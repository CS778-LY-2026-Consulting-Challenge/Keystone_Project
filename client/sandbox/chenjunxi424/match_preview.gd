extends Node

const MAP_SIZE := Vector2i(25, 15)
const LARGE_MAP_SIZE := Vector2i(100, 100)
const LARGE_PLAYER_COUNT := 40
const LOCAL_PLAYER_ID := 12
const LOCAL_SQUAD_ID := 1
const ENEMY_SQUAD_ID := 2
const SQUAD_SIZE := 3
const FPS_UPDATE_INTERVAL := 0.25
const ROUTE: Array[Vector2i] = [
	Vector2i(9, 7), Vector2i(10, 7), Vector2i(11, 7), Vector2i(12, 7),
	Vector2i(13, 7), Vector2i(14, 7), Vector2i(15, 7), Vector2i(15, 8),
	Vector2i(15, 9), Vector2i(14, 9), Vector2i(13, 9), Vector2i(12, 9),
	Vector2i(11, 9), Vector2i(10, 9), Vector2i(9, 9), Vector2i(9, 8),
]
const FACING := {
	Vector2i.UP: "up",
	Vector2i.DOWN: "down",
	Vector2i.LEFT: "left",
	Vector2i.RIGHT: "right",
}

var _large_map := false
var _run_id := 0
var _tick := 0
var _fps_elapsed := 0.0
var _fps_label: Label

@onready var _match: MatchView = $Match


func _ready() -> void:
	_create_fps_overlay()
	_set_large_map(OS.get_cmdline_user_args().has("--large-map"))


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_L:
		_set_large_map(not _large_map)


func _process(delta: float) -> void:
	_fps_elapsed += delta
	if _fps_elapsed >= FPS_UPDATE_INTERVAL:
		_fps_elapsed = 0.0
		_update_fps_label()


func _on_timer_timeout() -> void:
	_tick += 1
	_show_snapshot()


func _create_fps_overlay() -> void:
	var overlay := CanvasLayer.new()
	overlay.layer = 10
	add_child(overlay)

	_fps_label = Label.new()
	_fps_label.position = Vector2(16, 12)
	_fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_label.add_theme_font_size_override("font_size", 20)
	_fps_label.add_theme_color_override("font_color", Color("e8f2ff"))
	_fps_label.add_theme_color_override("font_outline_color", Color("122129"))
	_fps_label.add_theme_constant_override("outline_size", 5)
	overlay.add_child(_fps_label)


func _set_large_map(enabled: bool) -> void:
	_large_map = enabled
	_run_id += 1
	_tick = 0
	_fps_elapsed = 0.0
	set_process(_large_map)
	_fps_label.visible = _large_map
	if _large_map:
		_start_large_match()
		_update_fps_label()
	else:
		_start_small_match()
	_show_snapshot()


func _update_fps_label() -> void:
	_fps_label.text = "Large map (%dx%d, %d players) | %d fps  [L: toggle]" % [
		LARGE_MAP_SIZE.x,
		LARGE_MAP_SIZE.y,
		LARGE_PLAYER_COUNT,
		Engine.get_frames_per_second(),
	]


func _current_match_id() -> String:
	return "preview-%d" % _run_id


func _start_small_match() -> void:
	var tiles := ""
	for y in range(MAP_SIZE.y):
		for x in range(MAP_SIZE.x):
			if x == 0 or y == 0 or x == MAP_SIZE.x - 1 or y == MAP_SIZE.y - 1:
				tiles += "#"
			elif x % 2 == 0 and y % 2 == 0:
				tiles += "#"
			elif y != 7 and y != 9 and (x * 3 + y * 5) % 7 == 0:
				tiles += "+"
			else:
				tiles += "."

	var roster: Array[Dictionary] = [
		{"playerId": LOCAL_PLAYER_ID, "squadId": LOCAL_SQUAD_ID, "displayName": "You"},
		{"playerId": 13, "squadId": LOCAL_SQUAD_ID, "displayName": "Teammate"},
		{"playerId": 14, "squadId": ENEMY_SQUAD_ID, "displayName": "Enemy"},
		{"playerId": 15, "squadId": LOCAL_SQUAD_ID, "displayName": "Teammate 2"},
		{"playerId": 16, "squadId": ENEMY_SQUAD_ID, "displayName": "Enemy 2"},
		{"playerId": 17, "squadId": ENEMY_SQUAD_ID + 1, "displayName": "Enemy 3"},
		{"playerId": 30, "squadId": ENEMY_SQUAD_ID + 1, "displayName": "Enemy 4"},
		{"playerId": 31, "squadId": ENEMY_SQUAD_ID + 1, "displayName": "Enemy 5"},
	]
	for i in range(12):
		roster.append({
			"playerId": 18 + i,
			"squadId": ENEMY_SQUAD_ID + 2 + floori(i / float(SQUAD_SIZE)),
			"displayName": "Crowd %d" % (i + 1),
		})
	_match.start_match({
		"matchId": _current_match_id(),
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": tiles},
		"roster": roster,
	}, LOCAL_PLAYER_ID)


func _start_large_match() -> void:
	# Players walk along every fourth row, so those rows have no breakable walls.
	var tiles := ""
	for y in range(LARGE_MAP_SIZE.y):
		for x in range(LARGE_MAP_SIZE.x):
			if x == 0 or y == 0 or x == LARGE_MAP_SIZE.x - 1 or y == LARGE_MAP_SIZE.y - 1:
				tiles += "#"
			elif x % 2 == 0 and y % 2 == 0:
				tiles += "#"
			elif y % 4 != 1 and (x * 3 + y * 5) % 7 < 3:
				tiles += "+"
			else:
				tiles += "."

	var roster: Array[Dictionary] = []
	for i in range(LARGE_PLAYER_COUNT):
		var player_id := LOCAL_PLAYER_ID + i
		var squad_id := LOCAL_SQUAD_ID + floori(i / float(SQUAD_SIZE))
		var display_name := "You" if i == 0 else ("Teammate %d" % (i + 1) if squad_id == LOCAL_SQUAD_ID else "Enemy %d" % (i + 1))
		roster.append({"playerId": player_id, "squadId": squad_id, "displayName": display_name})
	_match.start_match({
		"matchId": _current_match_id(),
		"map": {"width": LARGE_MAP_SIZE.x, "height": LARGE_MAP_SIZE.y, "tiles": tiles},
		"roster": roster,
	}, LOCAL_PLAYER_ID)


func _show_snapshot() -> void:
	var players: Array[Dictionary] = []
	if _large_map:
		for i in range(LARGE_PLAYER_COUNT):
			players.append(_player_on_lane(LOCAL_PLAYER_ID + i, i))
	else:
		players = [
			_player_on_route(LOCAL_PLAYER_ID, LOCAL_SQUAD_ID, _tick, 1),
			_player_on_route(13, LOCAL_SQUAD_ID, -_tick + floori(ROUTE.size() / 2.0), -1),
			{"playerId": 14, "squadId": ENEMY_SQUAD_ID, "x": 13, "y": 7, "facing": "down"},
			{"playerId": 30, "squadId": ENEMY_SQUAD_ID + 1, "x": 13, "y": 7, "facing": "left"},
			{"playerId": 31, "squadId": ENEMY_SQUAD_ID + 1, "x": 13, "y": 7, "facing": "right"},
			{"playerId": 15, "squadId": LOCAL_SQUAD_ID, "x": 13, "y": 6, "facing": "down"},
			{"playerId": 16, "squadId": ENEMY_SQUAD_ID, "x": 13, "y": 6, "facing": "left"},
			{"playerId": 17, "squadId": ENEMY_SQUAD_ID + 1, "x": 13, "y": 6, "facing": "right"},
		]
		var crowd_facings := ["down", "left", "right", "up"]
		for i in range(12):
			players.append({
				"playerId": 18 + i,
				"squadId": ENEMY_SQUAD_ID + 2 + floori(i / float(SQUAD_SIZE)),
				"x": 11,
				"y": 8,
				"facing": crowd_facings[i % crowd_facings.size()],
			})
	_match.apply_snapshot({"matchId": _current_match_id(), "tick": _tick, "players": players})


func _player_on_route(player_id: int, squad_id: int, step: int, direction: int) -> Dictionary:
	var tile := ROUTE[posmod(step, ROUTE.size())]
	var previous_tile := ROUTE[posmod(step - direction, ROUTE.size())]
	return {"playerId": player_id, "squadId": squad_id, "x": tile.x, "y": tile.y, "facing": FACING[tile - previous_tile]}


## Walks back and forth along row 1, 5, 9, ... with players spread out along it.
func _player_on_lane(player_id: int, index: int) -> Dictionary:
	var lanes := floori((LARGE_MAP_SIZE.y - 2) / 4.0)
	var lane_y := 1 + (index % lanes) * 4
	var span := LARGE_MAP_SIZE.x - 3
	var step := _tick + index * 7
	var offset := posmod(step, span * 2)
	var moving_right := offset < span
	var x := 1 + (offset if moving_right else span * 2 - offset)
	var squad_id := LOCAL_SQUAD_ID + floori(index / float(SQUAD_SIZE))
	return {"playerId": player_id, "squadId": squad_id, "x": x, "y": lane_y, "facing": "right" if moving_right else "left"}
