extends Node

const MAP_SIZE := Vector2i(25, 15)
const LARGE_MAP_SIZE := Vector2i(100, 100)
const LARGE_PLAYER_COUNT := 40
const LOCAL_PLAYER_ID := 12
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

	_match.start_match({
		"matchId": _current_match_id(),
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": tiles},
		"roster": [
			{"playerId": LOCAL_PLAYER_ID, "displayName": "You"},
			{"playerId": 13, "displayName": "Player 2"},
			{"playerId": 14, "displayName": "Player 3"},
		],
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
		roster.append({"playerId": player_id, "displayName": "You" if i == 0 else "Player %d" % (i + 1)})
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
			_player_on_route(LOCAL_PLAYER_ID, _tick),
			_player_on_route(13, _tick + floori(ROUTE.size() / 2.0)),
			{"playerId": 14, "x": 13, "y": 6, "facing": "down"},
		]
	_match.apply_snapshot({"matchId": _current_match_id(), "tick": _tick, "players": players})


func _player_on_route(player_id: int, step: int) -> Dictionary:
	var tile := ROUTE[step % ROUTE.size()]
	var previous_tile := ROUTE[posmod(step - 1, ROUTE.size())]
	return {"playerId": player_id, "x": tile.x, "y": tile.y, "facing": FACING[tile - previous_tile]}


## Walks back and forth along row 1, 5, 9, ... with players spread out along it.
func _player_on_lane(player_id: int, index: int) -> Dictionary:
	var lanes := floori((LARGE_MAP_SIZE.y - 2) / 4.0)
	var lane_y := 1 + (index % lanes) * 4
	var span := LARGE_MAP_SIZE.x - 3
	var step := _tick + index * 7
	var offset := posmod(step, span * 2)
	var moving_right := offset < span
	var x := 1 + (offset if moving_right else span * 2 - offset)
	return {"playerId": player_id, "x": x, "y": lane_y, "facing": "right" if moving_right else "left"}
