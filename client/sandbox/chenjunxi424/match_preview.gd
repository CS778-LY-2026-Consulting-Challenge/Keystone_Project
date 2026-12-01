extends Node

const MAP_SIZE := Vector2i(25, 15)
const LOCAL_PLAYER_ID := 12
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

var _tick := 0

@onready var _match: MatchView = $Match


func _ready() -> void:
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
		"matchId": "preview",
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": tiles},
		"roster": [
			{"playerId": LOCAL_PLAYER_ID, "displayName": "You"},
			{"playerId": 13, "displayName": "Player 2"},
			{"playerId": 14, "displayName": "Player 3"},
		],
	}, LOCAL_PLAYER_ID)
	_show_snapshot()


func _on_timer_timeout() -> void:
	_tick += 1
	_show_snapshot()


func _show_snapshot() -> void:
	_match.apply_snapshot({
		"matchId": "preview",
		"tick": _tick,
		"players": [
			_player_on_route(LOCAL_PLAYER_ID, _tick),
			_player_on_route(13, _tick + floori(ROUTE.size() / 2.0)),
			{"playerId": 14, "x": 13, "y": 6, "facing": "down"},
		],
	})


func _player_on_route(player_id: int, step: int) -> Dictionary:
	var tile := ROUTE[step % ROUTE.size()]
	var previous_tile := ROUTE[posmod(step - 1, ROUTE.size())]
	return {"playerId": player_id, "x": tile.x, "y": tile.y, "facing": FACING[tile - previous_tile]}
