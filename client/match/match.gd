class_name MatchView
extends Node2D

const MapView = preload("res://match/map/map.gd")
const PlayerView = preload("res://match/player/player.gd")
const InputHandler = preload("res://match/input_handler.gd")
const ArtStyle = preload("res://match/art_style.gd")
const OverlapBadges = preload("res://match/overlap_badges.gd")
const PLAYER_SCENE := preload("res://match/player/player.tscn")

var _match_id := ""
var _local_player_id := 0
var _last_snapshot_tick := -1
var _display_names: Dictionary[int, String] = {}
## playerId -> squadId from the roster. 0 means the roster gave no squad.
var _squad_ids: Dictionary[int, int] = {}
var _player_views: Dictionary[int, PlayerView] = {}
var _input_handler: InputHandler
var _overlap_badges: OverlapBadges

@onready var _map: MapView = $Map
@onready var _players: Node2D = $Players
@onready var _camera: Camera2D = $Camera2D


func _ready() -> void:
	_camera.make_current()
	_input_handler = InputHandler.new()
	add_child(_input_handler)
	_overlap_badges = OverlapBadges.new()
	add_child(_overlap_badges)


## Call after adding the scene to the tree, with the validated match_start and joined.playerId.
## Nothing changes unless the whole match_start is usable.
func start_match(match_start: Dictionary, local_player_id: int) -> void:
	if not is_inside_tree() or not is_node_ready():
		push_error("MatchView.start_match() must be called while the node is ready in the scene tree.")
		return

	var match_id: Variant = match_start.get("matchId")
	if not (match_id is String) or match_id.is_empty():
		push_error("MatchView.start_match() requires a non-empty string matchId.")
		return

	if match_id == _match_id:
		return

	var display_names := _read_roster(match_start.get("roster"))
	if display_names.is_empty():
		push_error("MatchView.start_match() requires a roster of {playerId, displayName} entries.")
		return

	var layout: Variant = match_start.get("map")
	if not (layout is Dictionary):
		push_error("MatchView.start_match() requires a map dictionary.")
		return
	if not _map.set_layout(layout):
		return

	_match_id = match_id
	_local_player_id = local_player_id
	_last_snapshot_tick = -1
	for player: PlayerView in _player_views.values():
		_players.remove_child(player)
		player.queue_free()
	_player_views.clear()
	_display_names = display_names
	_squad_ids = _read_squads(match_start.get("roster"))

	_camera.zoom = Vector2.ONE * _camera_zoom()
	_camera.make_current()
	_camera.global_position = _map.to_global(_map.center())
	_overlap_badges.configure(float(_map.tile_size().y), _camera.zoom.y)
	_overlap_badges.set_badges([])
	_input_handler.start()


## Apply a validated full snapshot from the current match.
func apply_snapshot(snapshot: Dictionary) -> void:
	if not is_inside_tree() or not is_node_ready():
		push_error("MatchView.apply_snapshot() must be called while the node is ready in the scene tree.")
		return

	var match_id: Variant = snapshot.get("matchId")
	if _match_id.is_empty() or not (match_id is String) or match_id != _match_id:
		return

	var tick := int(snapshot.tick)
	if tick <= _last_snapshot_tick:
		return

	_last_snapshot_tick = tick
	var present_players: Dictionary[int, bool] = {}
	var players_by_tile: Dictionary[Vector2i, Array] = {}
	var facings: Dictionary[int, String] = {}
	for state: Dictionary in snapshot.players:
		var player_id := int(state.playerId)
		if present_players.has(player_id):
			continue
		present_players[player_id] = true
		var player: PlayerView = _player_views.get(player_id)
		if player == null:
			player = PLAYER_SCENE.instantiate() as PlayerView
			_players.add_child(player)
			player.configure(_display_names.get(player_id, ""), player_id == _local_player_id)
			player.set_side(_side_of(player_id), float(_map.tile_size().y), _camera.zoom.y)
			_player_views[player_id] = player

		var facing: String = str(state.facing)
		player.set_facing(facing)
		facings[player_id] = facing
		var tile := Vector2i(int(state.x), int(state.y))
		var occupant_ids: Array = players_by_tile.get(tile, [])
		occupant_ids.append(player_id)
		players_by_tile[tile] = occupant_ids

	var badges: Array[Dictionary] = []
	for tile: Vector2i in players_by_tile.keys():
		var occupant_ids: Array = players_by_tile[tile]
		var tile_center := _map.tile_center(tile)
		var count := occupant_ids.size()
		if count > 1:
			occupant_ids.sort_custom(_compare_tile_players)

		var self_count := 0
		var squad_count := 0
		var other_count := 0
		var orbiters: Array[Dictionary] = []

		for slot in range(count):
			var player_id: int = occupant_ids[slot]
			var player := _player_views[player_id]
			player.position = tile_center
			player.visible = slot == 0
			if player_id == _local_player_id:
				_camera.global_position = _players.to_global(tile_center)
			var side := player.get_side()
			match side:
				ArtStyle.Side.SELF:
					self_count += 1
				ArtStyle.Side.SQUAD:
					squad_count += 1
				_:
					other_count += 1
			if slot > 0 and orbiters.size() < OverlapBadges.ORBIT_SLOTS.size():
				orbiters.append({
					"side": side,
					"facing": facings.get(player_id, "down"),
				})

		if count > 1:
			badges.append({
				"position": tile_center,
				"self": self_count,
				"squad": squad_count,
				"other": other_count,
				"orbiters": orbiters,
			})

	_overlap_badges.set_badges(badges)

	for player_id: int in _player_views.keys():
		if not present_players.has(player_id):
			var player := _player_views[player_id]
			_players.remove_child(player)
			player.queue_free()
			_player_views.erase(player_id)


func _compare_tile_players(a: int, b: int) -> bool:
	var priority_a := _side_priority(_player_views[a].get_side())
	var priority_b := _side_priority(_player_views[b].get_side())
	if priority_a != priority_b:
		return priority_a < priority_b
	return a < b


func _side_priority(side: int) -> int:
	match side:
		ArtStyle.Side.SELF:
			return 0
		ArtStyle.Side.SQUAD:
			return 1
		_:
			return 2


## Returns playerId -> displayName, or an empty dictionary if the roster is unusable.
func _read_roster(roster: Variant) -> Dictionary[int, String]:
	var display_names: Dictionary[int, String] = {}
	if not (roster is Array):
		return display_names

	for member: Variant in roster:
		if (
			not (member is Dictionary)
			or not _is_positive_int(member.get("playerId"))
			or not (member.get("displayName") is String)
		):
			display_names.clear()
			return display_names
		display_names[int(member.playerId)] = member.displayName
	return display_names


## Returns playerId -> squadId. A member without a valid squadId gets 0, so its ring shows as another squad.
## The roster is already checked by _read_roster().
func _read_squads(roster: Variant) -> Dictionary[int, int]:
	var squad_ids: Dictionary[int, int] = {}
	for member: Dictionary in roster:
		var squad_id: Variant = member.get("squadId")
		squad_ids[int(member.playerId)] = int(squad_id) if _is_positive_int(squad_id) else 0
	return squad_ids


## Zoom that shows one tile at ArtStyle.SCREEN_TILE_SIZE, whatever size the current TileSet uses (#117).
func _camera_zoom() -> float:
	return float(ArtStyle.SCREEN_TILE_SIZE) / float(_map.tile_size().y)


func _side_of(player_id: int) -> int:
	if player_id == _local_player_id:
		return ArtStyle.Side.SELF
	var local_squad: int = _squad_ids.get(_local_player_id, 0)
	if local_squad != 0 and _squad_ids.get(player_id, 0) == local_squad:
		return ArtStyle.Side.SQUAD
	return ArtStyle.Side.OTHER_SQUAD


func _is_positive_int(value: Variant) -> bool:
	if value is int:
		return value >= 1
	if value is float:
		return is_finite(value) and value >= 1.0 and value == floor(value)
	return false
