extends Node
## Shows the match map in every theme (#121). Press T for the next theme.

const MapView = preload("res://match/map/map.gd")
const TERRAIN := preload("res://assets/map/terrain_tiles.png")
const MAP_ROWS: Array[String] = [
	"#################",
	"#..+..+....+...+#",
	"#.#..#..++...#..#",
	"#.++.#..+..+.+..#",
	"#......+...##...#",
	"#.+##......+..+.#",
	"#..+..+.#..#..+.#",
	"#+..#...#.++....#",
	"#################",
]

var _theme := -1

@onready var _match: MatchView = $Match


func _ready() -> void:
	# Ground art with no rules yet. It sits beside the map, because no tile character uses it.
	var terrain := Sprite2D.new()
	terrain.texture = TERRAIN
	terrain.position = Vector2(8.5, 10.0) * 96.0
	_match.add_child(terrain)
	next_theme()


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_pressed() and not event.is_echo() and (event as InputEventKey).keycode == KEY_T:
		next_theme()


func next_theme() -> void:
	var names: Array = [""] + MapView.THEMES.keys()
	_theme = (_theme + 1) % names.size()
	var match_id := "theme-%d-%d" % [_theme, Time.get_ticks_msec()]
	_match.start_match({
		"matchId": match_id,
		"tick": 0,
		"map": {"width": 17, "height": 9, "tiles": "".join(PackedStringArray(MAP_ROWS)), "theme": names[_theme]},
		"roster": [
			{"playerId": 1, "squadId": 1, "displayName": "You"},
			{"playerId": 2, "squadId": 1, "displayName": "Squadmate"},
			{"playerId": 3, "squadId": 2, "displayName": "Opponent"},
		],
	}, 1)
	_match.apply_snapshot({
		"matchId": match_id,
		"tick": 1,
		"players": [
			{"playerId": 1, "squadId": 1, "x": 5, "y": 4, "facing": "down"},
			{"playerId": 2, "squadId": 1, "x": 9, "y": 6, "facing": "left"},
			{"playerId": 3, "squadId": 2, "x": 14, "y": 4, "facing": "down"},
		],
		"bombs": [{"bombId": 1, "x": 4, "y": 1, "fuseRemainingMs": 60000, "fuseDurationMs": 60000, "blastRange": 1}],
		"explosions": [{"explosionId": 1, "x": 10, "y": 5, "blastRange": 1}],
	})
	DisplayServer.window_set_title("Map theme: %s (press T)" % (names[_theme] if names[_theme] else "default"))
