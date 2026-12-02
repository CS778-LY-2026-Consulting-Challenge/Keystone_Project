class_name MatchView
extends Node2D

const MapView = preload("res://match/map/map.gd")
const PlayerView = preload("res://match/player/player.gd")
const BombView = preload("res://match/bomb/bomb.gd")
const ExplosionView = preload("res://match/bomb/explosion.gd")
const InputHandler = preload("res://match/input_handler.gd")
const ArtStyle = preload("res://match/art_style.gd")
const PLAYER_SCENE := preload("res://match/player/player.tscn")
const BOMB_SCENE := preload("res://match/bomb/bomb.tscn")
const EXPLOSION_SCENE := preload("res://match/bomb/explosion.tscn")

var _match_id := ""
var _local_player_id := 0
var _last_snapshot_tick := -1
var _display_names: Dictionary[int, String] = {}
## playerId -> squadId from the roster. 0 means the roster gave no squad.
var _squad_ids: Dictionary[int, int] = {}
var _player_views: Dictionary[int, PlayerView] = {}
var _bomb_views: Dictionary[int, BombView] = {}
var _explosion_views: Dictionary[int, ExplosionView] = {}
var _bombs: Node2D
var _explosions: Node2D
var _input_handler: InputHandler

@onready var _map: MapView = $Map
@onready var _players: Node2D = $Players
@onready var _camera: Camera2D = $Camera2D


func _ready() -> void:
	_camera.make_current()
	# Add bomb and explosion layers from code so match.tscn stays untouched by #105.
	_bombs = Node2D.new()
	_bombs.name = "Bombs"
	add_child(_bombs)
	move_child(_bombs, _players.get_index())

	_explosions = Node2D.new()
	_explosions.name = "Explosions"
	add_child(_explosions)
	move_child(_explosions, _players.get_index() + 1)

	_input_handler = InputHandler.new()
	add_child(_input_handler)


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
	_clear_bombs()
	_clear_explosions()
	_display_names = display_names
	_squad_ids = _read_squads(match_start.get("roster"))

	_camera.zoom = Vector2.ONE * _camera_zoom()
	_camera.make_current()
	_camera.global_position = _map.to_global(_map.center())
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
	for state: Dictionary in snapshot.players:
		var player_id := int(state.playerId)
		present_players[player_id] = true
		var player: PlayerView = _player_views.get(player_id)
		if player == null:
			player = PLAYER_SCENE.instantiate() as PlayerView
			_players.add_child(player)
			player.configure(_display_names.get(player_id, ""), player_id == _local_player_id)
			player.set_side(_side_of(player_id), float(_map.tile_size().y), _camera.zoom.y)
			_player_views[player_id] = player

		player.position = _map.tile_center(Vector2i(int(state.x), int(state.y)))
		player.set_facing(state.facing)
		if player_id == _local_player_id:
			_camera.global_position = player.global_position

	for player_id: int in _player_views.keys():
		if not present_players.has(player_id):
			var player := _player_views[player_id]
			_players.remove_child(player)
			player.queue_free()
			_player_views.erase(player_id)

	if snapshot.has("bombs"):
		apply_bombs(snapshot.get("bombs"))
	if snapshot.has("explosions"):
		apply_explosions(snapshot.get("explosions"))


## Replaces the visible bombs for the active match (#105).
## Each entry expects {bombId, x, y, fuseRemainingMs} plus optional fuseDurationMs and blastCells or blastRange.
func apply_bombs(bombs: Variant) -> void:
	if not is_inside_tree() or not is_node_ready() or _match_id.is_empty():
		return
	if not (bombs is Array):
		push_warning("MatchView.apply_bombs() ignored non-array bombs value.")
		return

	var tile_size := float(_map.tile_size().y)
	var camera_zoom := _camera.zoom.y
	var present_bombs: Dictionary[int, bool] = {}

	for entry: Variant in bombs:
		if not (entry is Dictionary):
			continue
		var raw_id: Variant = entry.get("bombId")
		var raw_x: Variant = entry.get("x")
		var raw_y: Variant = entry.get("y")
		var raw_fuse: Variant = entry.get("fuseRemainingMs")
		if (
			not _is_positive_int(raw_id)
			or not _is_non_negative_int(raw_x)
			or not _is_non_negative_int(raw_y)
			or not _is_non_negative_number(raw_fuse)
		):
			continue

		var cell := Vector2i(int(raw_x), int(raw_y))
		if not _map.is_in_bounds(cell):
			continue

		var bomb_id := int(raw_id)
		var fuse_remaining_ms := float(raw_fuse)
		var raw_duration: Variant = entry.get("fuseDurationMs")
		var fuse_duration_ms := float(raw_duration) if _is_positive_number(raw_duration) else -1.0
		var blast_cells := _resolve_bomb_blast_cells(entry, cell)

		present_bombs[bomb_id] = true
		var bomb: BombView = _bomb_views.get(bomb_id)
		if bomb == null:
			bomb = BOMB_SCENE.instantiate() as BombView
			_bombs.add_child(bomb)
			bomb.position = _map.tile_center(cell)
			var initial_duration := fuse_duration_ms if fuse_duration_ms > 0.0 else fuse_remaining_ms
			bomb.configure(cell, fuse_remaining_ms, initial_duration, blast_cells, tile_size, camera_zoom)
			_bomb_views[bomb_id] = bomb
		elif bomb.get_cell() != cell:
			bomb.position = _map.tile_center(cell)
			var next_duration := fuse_duration_ms if fuse_duration_ms > 0.0 else fuse_remaining_ms
			bomb.configure(cell, fuse_remaining_ms, next_duration, blast_cells, tile_size, camera_zoom)
		else:
			bomb.update_state(fuse_remaining_ms, blast_cells, fuse_duration_ms)

	for bomb_id: int in _bomb_views.keys():
		if not present_bombs.has(bomb_id):
			var bomb := _bomb_views[bomb_id]
			_bombs.remove_child(bomb)
			bomb.queue_free()
			_bomb_views.erase(bomb_id)


## Replaces the visible explosions for the active match (#105).
## Each entry expects {explosionId} plus cells (or blastCells), or {x, y, blastRange}, and optional remainingMs/durationMs.
func apply_explosions(explosions: Variant) -> void:
	if not is_inside_tree() or not is_node_ready() or _match_id.is_empty():
		return
	if not (explosions is Array):
		push_warning("MatchView.apply_explosions() ignored non-array explosions value.")
		return

	var tile_size := float(_map.tile_size().y)
	var present_explosions: Dictionary[int, bool] = {}

	for entry: Variant in explosions:
		if not (entry is Dictionary):
			continue
		var raw_id: Variant = entry.get("explosionId")
		if not _is_positive_int(raw_id):
			continue

		var blast_cells := _resolve_explosion_cells(entry)
		if blast_cells.is_empty():
			continue

		var origin_cell := blast_cells[0]
		if _is_non_negative_int(entry.get("x")) and _is_non_negative_int(entry.get("y")):
			var candidate := Vector2i(int(entry.x), int(entry.y))
			if _map.is_in_bounds(candidate):
				origin_cell = candidate

		var raw_remaining: Variant = entry.get("remainingMs")
		var remaining_ms := float(raw_remaining) if _is_non_negative_number(raw_remaining) else -1.0
		var raw_duration: Variant = entry.get("durationMs")
		var duration_ms := float(raw_duration) if _is_positive_number(raw_duration) else -1.0

		var explosion_id := int(raw_id)
		present_explosions[explosion_id] = true
		var explosion: ExplosionView = _explosion_views.get(explosion_id)
		if explosion == null:
			explosion = EXPLOSION_SCENE.instantiate() as ExplosionView
			_explosions.add_child(explosion)
			explosion.position = _map.tile_center(origin_cell)
			explosion.configure(origin_cell, blast_cells, tile_size, remaining_ms, duration_ms)
			_explosion_views[explosion_id] = explosion
		else:
			explosion.position = _map.tile_center(origin_cell)
			explosion.update_state(origin_cell, blast_cells, remaining_ms, duration_ms)

	for explosion_id: int in _explosion_views.keys():
		if not present_explosions.has(explosion_id):
			var explosion := _explosion_views[explosion_id]
			_explosions.remove_child(explosion)
			explosion.queue_free()
			_explosion_views.erase(explosion_id)


func _clear_bombs() -> void:
	for bomb: BombView in _bomb_views.values():
		_bombs.remove_child(bomb)
		bomb.queue_free()
	_bomb_views.clear()


func _clear_explosions() -> void:
	for explosion: ExplosionView in _explosion_views.values():
		_explosions.remove_child(explosion)
		explosion.queue_free()
	_explosion_views.clear()


func _resolve_bomb_blast_cells(entry: Dictionary, cell: Vector2i) -> Array[Vector2i]:
	if entry.has("blastCells") and entry.get("blastCells") is Array:
		var parsed := _read_cells(entry.get("blastCells"))
		if not parsed.is_empty():
			return parsed
	if _is_non_negative_int(entry.get("blastRange")):
		return _map.compute_blast_cells(cell, int(entry.get("blastRange")))
	return [cell]


func _resolve_explosion_cells(entry: Dictionary) -> Array[Vector2i]:
	var raw_cells: Variant = entry.get("cells")
	if not (raw_cells is Array):
		raw_cells = entry.get("blastCells")
	if raw_cells is Array:
		return _read_cells(raw_cells)
	if _is_non_negative_int(entry.get("x")) and _is_non_negative_int(entry.get("y")):
		var origin := Vector2i(int(entry.x), int(entry.y))
		var blast_range := int(entry.get("blastRange")) if _is_non_negative_int(entry.get("blastRange")) else 0
		return _map.compute_blast_cells(origin, blast_range)
	return []


func _read_cells(raw_cells: Array) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for item: Variant in raw_cells:
		var cell: Vector2i
		if item is Vector2i:
			cell = item
		elif item is Dictionary and _is_non_negative_int(item.get("x")) and _is_non_negative_int(item.get("y")):
			cell = Vector2i(int(item.x), int(item.y))
		else:
			continue
		if _map.is_in_bounds(cell):
			cells.append(cell)
	return cells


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


func _is_non_negative_int(value: Variant) -> bool:
	if value is int:
		return value >= 0
	if value is float:
		return is_finite(value) and value >= 0.0 and value == floor(value)
	return false


func _is_non_negative_number(value: Variant) -> bool:
	if value is int:
		return value >= 0
	if value is float:
		return is_finite(value) and value >= 0.0
	return false


func _is_positive_number(value: Variant) -> bool:
	if value is int:
		return value > 0
	if value is float:
		return is_finite(value) and value > 0.0
	return false
