@tool
class_name MatchView
extends Node2D

const MapView = preload("res://match/map/map.gd")
const PlayerView = preload("res://match/player/player.gd")
const BombView = preload("res://match/bomb/bomb.gd")
const ExplosionView = preload("res://match/bomb/explosion.gd")
const InputHandler = preload("res://match/input_handler.gd")
const MovementSim = preload("res://match/movement_sim.gd")
const ServerClock = preload("res://match/server_clock.gd")
const LocalPredictor = preload("res://match/local_predictor.gd")
const FreePredictor = preload("res://match/free_predictor.gd")
const RemoteInterpolator = preload("res://match/remote_interpolator.gd")
const GridFollower = preload("res://match/grid_follower.gd")
const ArtStyle = preload("res://match/art_style.gd")
const OverlapBadges = preload("res://match/overlap_badges.gd")
const MapOverlay = preload("res://match/map/map_overlay.gd")
const CollapseWarningView = preload("res://match/map/collapse_warning.gd")
const CollapsePlayerCue = preload("res://match/map/collapse_player_cue.gd")
const SpectatorFocus = preload("res://match/spectator_focus.gd")
const SquadMarkers = preload("res://match/squad_markers/squad_markers.gd")
const SquadMarker = preload("res://match/squad_markers/squad_marker.gd")
const HudView = preload("res://match/hud/hud.gd")
const HealEffect = preload("res://match/player/heal_effect.gd")
const ParasiteBlindScript = preload("res://match/player/parasite_blind.gd")
const KnockoutEffect = preload("res://match/knockout/knockout_effect.gd")
const PowerUpDropEffect = preload("res://match/knockout/power_up_drop_effect.gd")
const MatchMenu = preload("res://match/match_menu.gd")
const MATCH_MENU_SCENE := preload("res://match/match_menu.tscn")
const UI_THEME := preload("res://screens/ui/ui_theme.tres")
const ResultsView = preload("res://screens/results/results.gd")
const PLAYER_SCENE := preload("res://match/player/player.tscn")
## A knocked-out player drops power-ups on tiles up to this many steps away (#270, server DROP_RADIUS).
const DROP_RADIUS := 2
## Your knockouts punch the camera in by this much for this long (#238).
const CAMERA_PUNCH_ZOOM := 1.08
const CAMERA_PUNCH_TIME := 0.3
const BOMB_SCENE := preload("res://match/bomb/bomb.tscn")
## The fuse a predicted bomb shows until the server confirms it (shared/bomb-rules.md): 2 s, or 1.2 s with Fast Fuse.
const PREDICTED_FUSE_MS := 2000.0
const PREDICTED_FAST_FUSE_MS := 1200.0
const EXPLOSION_SCENE := preload("res://match/bomb/explosion.tscn")
const HUD_SCENE := preload("res://match/hud/hud.tscn")
const RESULTS_SCENE := preload("res://screens/results/results.tscn")

## Your player can walk this far from the middle of the screen before the camera follows: a share of half the
## screen on each side (Camera2D drag margins). 0 keeps your player in the middle.
const CAMERA_DRAG_MARGIN := 0.2
## The camera stops this many tiles past the edge of the board, so the frame around it stays in view.
const CAMERA_EDGE_TILES := 0.5
## Play bomb and explosion sounds for events on screen or within this many tiles past the viewport edge.
const AUDIO_MARGIN_TILES := 2.0
## Living opponents on intact cover ("g") stay hidden unless a friendly spotter is within this Manhattan distance (#289).
const COVER_REVEAL_DISTANCE := 2
## Players shown in the Godot editor only, standing on the map's EDITOR_PREVIEW in map.gd, so match.tscn shows
## what a match looks like. Change them freely: the game always places players from snapshots.
const EDITOR_PREVIEW_PLAYERS: Array[Dictionary] = [
	{"name": "You", "side": ArtStyle.Side.SELF, "tile": Vector2i(7, 6), "facing": "right"},
	{"name": "Squadmate", "side": ArtStyle.Side.SQUAD, "tile": Vector2i(5, 7), "facing": "up"},
	{"name": "Rival", "side": ArtStyle.Side.OTHER_SQUAD, "tile": Vector2i(11, 4), "facing": "left"},
	{"name": "Rival", "side": ArtStyle.Side.OTHER_SQUAD, "tile": Vector2i(12, 8), "facing": "down"},
	{"name": "Rival", "side": ArtStyle.Side.OTHER_SQUAD, "tile": Vector2i(4, 9), "facing": "down", "knocked_out": true},
]
## A bomb and an explosion shown in the editor only, like EDITOR_PREVIEW_PLAYERS. Each blast reaches range tiles and
## stops at the preview map's walls, as the server's does. The bomb's countdown stays at fuse_ms of fuse_duration_ms
## (2000 ms in shared/protocol-v0.md).
const EDITOR_PREVIEW_BOMBS: Array[Dictionary] = [
	{"tile": Vector2i(10, 6), "range": 2, "fuse_ms": 1500.0, "fuse_duration_ms": 2000.0},
]
const EDITOR_PREVIEW_EXPLOSIONS: Array[Dictionary] = [
	{"tile": Vector2i(3, 2), "range": 2},
]
var _match_id := ""
var _local_player_id := 0
## Your power-ups in the latest snapshot (#145), so the HUD is only rebuilt when they change.
var _local_power_ups: Dictionary = {}
## Your active Mischief Skull curse in the latest snapshot (#322): {type, remainingMs}, or {}.
var _local_curse: Dictionary = {}
var _local_curse_elapsed_ms := -1
## Your hearts in the latest snapshot, to notice a hit or a heal. -1 before the first snapshot.
var _local_hp := -1
var _local_server_tile := Vector2i(-1, -1)
var _shake_tween: Tween
var _punch_tween: Tween
var _last_snapshot_tick := -1
var _active_remote_ids: Array[int] = []
var _squadmate_ids: Array[int] = []
var _alive_count := 0
var _mate_tiles: Array[Vector2i] = []
var _ghost_mate_tiles: Array[Vector2i] = []
var _overlaps_dirty := false
var _markers_dirty := false
var _last_overlap_rect := Rect2()
var _last_cue_ref_tile := Vector2i(-1, -1)
var _last_cue_warning_inset := -1
var _escape_hazard_version := 0
var _display_names: Dictionary[int, String] = {}
## playerId -> squadId from the roster. 0 means the roster gave no squad.
var _squad_ids: Dictionary[int, int] = {}
## playerId -> character name from the roster (#236). Players missing here keep the default sprites.
var _characters: Dictionary[int, String] = {}
## Players riding on your head (#430), so the notice shows once per ride.
var _riders_on_me: Dictionary[int, bool] = {}
## Each riding Mushy and the player it rides (#430): the rider is drawn where its host is drawn, every frame.
var _rides: Dictionary[int, int] = {}
## How far you can see while a rival's Mushy rides you, from match_start.parasiteViewTiles; 0 leaves your view alone.
var _parasite_view_tiles := 0
## The darkness that shows it, on your own player once a rival first rides you.
var _parasite_blind: ParasiteBlindScript
var _player_views: Dictionary[int, PlayerView] = {}
var _bomb_views: Dictionary[int, BombView] = {}
var _bomb_cells: Dictionary[Vector2i, bool] = {}
var _bomb_hazard_cells: Dictionary[Vector2i, bool] = {}
var _explosion_views: Dictionary[int, ExplosionView] = {}
var _explosion_hazard_cells: Dictionary[Vector2i, bool] = {}
var _bombs: Node2D
var _explosions: Node2D
var _input_handler: InputHandler
## Set by hold_input() while the screen transition takes the keys.
var _transition_holds_input := false
## When the start countdown ends (match_start.startCountdownMs), in _now_ms() time, or -1 when none is running. The keys
## wait for it too.
var _start_countdown_ends_ms := -1.0
## Where players are drawn (#97): your own player is predicted from your keys, everyone else is drawn from buffered
## snapshots, both timed by one estimate of the server's tick, and a GridFollower per player walks the drawn sprite
## there along the tile grid.
var _clock := ServerClock.new()
var _local_predictor := LocalPredictor.new()
var _remote_interpolator := RemoteInterpolator.new()
var _followers: Dictionary[int, GridFollower] = {}
## Free movement (#363): set when match_start has movement. Your player is then predicted by FreePredictor and drawn
## at its position in units, and your bombs show at once as predicted bomb views until a snapshot confirms them.
var _free_movement := false
var _free_predictor := FreePredictor.new()
## seq of the bomb press -> its bomb, shown before the server confirms it.
var _predicted_bomb_views: Dictionary[int, BombView] = {}
## Checks set this to drive the match's clock by hand, in milliseconds. Below 0, the real clock is used.
var clock_override_ms := -1.0
var _overlap_badges: OverlapBadges
var _hud: HudView
var _map_overlay: MapOverlay
var _squad_markers: SquadMarkers
var _camera_player_id := 0
var _spectator_target_id := 0
var _spectator_focus: SpectatorFocus
var _spectator_candidates: Array[int] = []
var _knockout_attacker_id := 0
## Players knocked out in the snapshot being applied, for the power-ups they drop (#270): "tile", "view" and
## "sound" (true when you or your bomb knocked them out).
var _fallen: Array[Dictionary] = []
## Someone was sliding or blinking last frame, so overlaps still need updating this frame.
var _was_animating := false
var _last_warning_inset := 0
var _collapse_player_cue: CollapsePlayerCue
var _was_in_collapse_danger := false
var _last_warning_distance_tiles := 0
var _collapse_crack_stage_played := 0
var _collapse_last_tick_second := 4
var _escape_route_cache_key := ""
var _escape_route_cache: Dictionary = {}
const COLLAPSE_CRACK_THRESHOLDS := [0.24, 0.5, 0.74]
var _match_status: Label
var _results: ResultsView
var _match_menu: MatchMenu
var _knockout_cause := ""
var _match_finished := false
var _combat_stats: Dictionary = {}
## The HUD follows the camera while spectating. Keep local totals separate for results and feedback.
var _hud_players: Dictionary[int, Dictionary] = {}
var _aoi_alive_ids: Variant = null
var _spectator_pool_dirty := true
var _spectator_stats: Variant
var _hud_subject_id := -1
var _shown_hp := -1
var _shown_power_ups: Dictionary = {}
var _shown_curse_key := ""
var _shown_stats: Dictionary = {}
var _ghost_states: Dictionary = {}
var _local_ghost_mode := ""
var _ghost_bomb_cooldown_ms := 0
var _final_stage_at_ms := -1
var _final_warning_started := false
var _ghost_ends_at_ms := -1
var _ghost_uses_final_warning := false
var _ghost_cutoff_reached := false
var _can_return_as_ghost := false
var _showing_ghost_end_notice := false
var _last_zone_warn_open_ms := -1
var _last_zone_opened_ms := -1

@onready var _map: MapView = $Map
@onready var _players: Node2D = $Players
@onready var _camera: Camera2D = $Camera2D


func _ready() -> void:
	if Engine.is_editor_hint():
		# In the editor, only show the preview: no camera, input or per-frame work.
		set_process(false)
		_show_editor_preview()
		return
	# Run after the players, so the camera and overlaps follow where they are this frame, not the last one.
	process_priority = 1
	_camera.make_current()
	_camera.drag_horizontal_enabled = true
	_camera.drag_vertical_enabled = true
	for side: Side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		_camera.set_drag_margin(side, CAMERA_DRAG_MARGIN)
	# Add bomb and explosion layers from code so match.tscn stays untouched by #105.
	_bombs = Node2D.new()
	_bombs.name = "Bombs"
	add_child(_bombs)
	move_child(_bombs, _players.get_index())

	_explosions = Node2D.new()
	_explosions.name = "Explosions"
	_explosions.z_index = ArtStyle.EXPLOSIONS_Z_INDEX
	add_child(_explosions)
	move_child(_explosions, _players.get_index() + 1)

	_input_handler = InputHandler.new()
	add_child(_input_handler)
	_input_handler.move_input_changed.connect(_on_move_input_changed)
	_input_handler.free_input_sent.connect(_on_free_input_sent)
	_input_handler.skill_sent.connect(func() -> void: _hud.flash_skill())
	Connection.match_input_suspended.connect(_local_predictor.suspend_input)
	Connection.match_input_suspended.connect(_free_predictor.suspend_input)
	_overlap_badges = OverlapBadges.new()
	add_child(_overlap_badges)
	# The HUD has its own scene (#106), added here so match.tscn stays as it is.
	_hud = HUD_SCENE.instantiate() as HudView
	add_child(_hud)
	_map_overlay = MapOverlay.new()
	add_child(_map_overlay)
	_squad_markers = SquadMarkers.new()
	_squad_markers.name = "SquadMarkers"
	add_child(_squad_markers)
	_spectator_focus = SpectatorFocus.new()
	_spectator_focus.name = "SpectatorFocus"
	_spectator_focus.z_index = _overlap_badges.z_index + 1
	add_child(_spectator_focus)
	_collapse_player_cue = CollapsePlayerCue.new()
	_collapse_player_cue.name = "CollapsePlayerCue"
	_collapse_player_cue.z_index = ArtStyle.EXPLOSIONS_Z_INDEX + 4
	add_child(_collapse_player_cue)
	_map.tiles_changed.connect(_on_map_tiles_changed)

	var hud := CanvasLayer.new()
	hud.layer = 11
	add_child(hud)
	var top_center := CenterContainer.new()
	hud.add_child(top_center)
	top_center.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	# Sits below the HUD timer (20..87) and the area name (100..150), and above the final stage notice (200..330).
	top_center.offset_top = 156
	top_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_match_status = Label.new()
	_match_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# The menu style's MatchStatus text, as in the HUD (#106).
	_match_status.theme = UI_THEME
	_match_status.theme_type_variation = &"MatchStatus"
	top_center.add_child(_match_status)
	_results = RESULTS_SCENE.instantiate() as ResultsView
	add_child(_results)
	_results.play_again_requested.connect(_on_play_again_requested)
	_results.leave_requested.connect(_on_results_leave_requested)
	_results.knockout_choice_requested.connect(_request_knockout_choice)
	_results.spectate_prev_requested.connect(_cycle_spectator.bind(-1))
	_results.spectate_next_requested.connect(_cycle_spectator.bind(1))
	_results.spectate_player_requested.connect(_select_spectator_target)
	_results.ghost_notice_visibility_changed.connect(_map_overlay.set_area_notice_suppressed)
	_match_menu = MATCH_MENU_SCENE.instantiate()
	add_child(_match_menu)
	_match_menu.opened.connect(_on_match_menu_opened)
	_match_menu.closed.connect(_on_match_menu_closed)
	_match_menu.leave_requested.connect(_on_leave_match_requested)


func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and not key.ctrl_pressed and not key.alt_pressed and not key.meta_pressed:
		if key.keycode == KEY_ESCAPE or key.physical_keycode == KEY_ESCAPE:
			if _results != null and _results.is_spectating() and _match_menu != null \
					and not _match_menu.is_open() and _results.close_spectator_picker():
				get_viewport().set_input_as_handled()
				return
			if not _match_id.is_empty() and not _match_finished and _match_menu != null:
				_match_menu.handle_escape()
				get_viewport().set_input_as_handled()
				return
	if _match_menu != null and _match_menu.is_open():
		if key != null and _match_menu.handle_key_input(key):
			get_viewport().set_input_as_handled()
		return
	if _results == null or not _results.is_spectating() or _results.spectator_search_has_focus():
		return
	if key == null or not key.pressed or key.echo or key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return
	if key.is_action("move_left"):
		_cycle_spectator(-1)
		get_viewport().set_input_as_handled()
	elif key.is_action("move_right"):
		_cycle_spectator(1)
		get_viewport().set_input_as_handled()


func _on_match_menu_opened() -> void:
	_input_handler.suspend()


func _on_match_menu_closed() -> void:
	if _can_control_player():
		_input_handler.start(_local_ghost_mode != "ghost")


func _can_control_player() -> bool:
	return not _match_finished and (_knockout_cause.is_empty() or _local_ghost_mode == "ghost")


func _on_results_leave_requested() -> void:
	if _match_finished:
		_on_leave_match_requested()
	else:
		_match_menu.open_leave_confirmation()


func _on_play_again_requested() -> void:
	_input_handler.stop()
	Connection.play_again()


func _on_leave_match_requested() -> void:
	_input_handler.stop()
	Connection.leave()


func _process(delta: float) -> void:
	if _start_countdown_ends_ms >= 0.0:
		_update_start_countdown()
	var moved := false
	if not _match_id.is_empty():
		moved = _move_players(delta)

	# Keep overlaps on the players while anyone slides, and the overlap markers of hidden players blinking with
	# them. Update once more on the frame the last slide or blink ends.
	var animating := moved
	if not moved:
		for id: int in _player_views:
			var candidate := _player_views[id]
			if candidate.is_sliding() or candidate.is_blinking():
				animating = true
				break
	_overlaps_dirty = _overlaps_dirty or animating or _was_animating
	_was_animating = animating

	# Follow the current target as they slide. The drag margins decide when the view moves.
	var target_id := _local_player_id
	var watching := _results.is_spectating()
	if watching:
		target_id = _update_spectator_camera_target()
	elif _spectator_target_id != 0 or _hud_subject_id == 0:
		_spectator_target_id = 0
		_clear_spectator_focus()
		_refresh_player_hud()
		_overlaps_dirty = true
	var player: PlayerView = _player_views.get(target_id)
	if player != null:
		if watching:
			_spectator_focus.global_position = player.global_position
			_map_overlay.set_spectator_tile(_map.tile_at_position(_map.to_local(player.global_position)))
		_camera.global_position = player.global_position
		if _camera_player_id != target_id:
			_camera.align()
			_camera_player_id = target_id
		# The camera would scroll only after every _process(). Scroll now, so the squad markers use this frame's view.
		_camera.force_update_scroll()
	if _overlaps_dirty or _last_overlap_rect != visible_world_rect():
		_update_overlaps()
	_update_collapse_personal_cue()
	_update_squad_markers()


## Keeps the current view while its target is alive. Explain when the
## previous target drops out of the surviving-player list.
func _update_spectator_camera_target() -> int:
	if _spectator_candidates.is_empty():
		if _spectator_target_id != 0:
			_clear_spectator_focus()
		_spectator_target_id = 0
		_results.set_spectator_target("")
		if _hud_subject_id != 0:
			_refresh_player_hud()
		return 0

	var index := _spectator_candidates.find(_spectator_target_id)
	if index >= 0:
		_update_watched_player(index)
		return _spectator_target_id

	var previous_id := _spectator_target_id
	_update_watched_player(0)
	if previous_id > 0:
		_results.show_target_lost_notice()
	return _spectator_target_id


## All living players are available. Put squadmates first so the default view stays with your squad.
func _spectator_pool() -> Array[int]:
	var squadmates: Array[int] = []
	var others: Array[int] = []
	for player_id: int in (_aoi_alive_ids if _aoi_alive_ids != null else _player_views):
		if player_id == _local_player_id or (_aoi_alive_ids == null and _player_views[player_id].is_knocked_out()):
			continue
		if _side_of(player_id) == ArtStyle.Side.SQUAD:
			squadmates.append(player_id)
		else:
			others.append(player_id)
	squadmates.sort()
	others.sort()
	squadmates.append_array(others)
	return squadmates


func _update_spectator_candidates() -> void:
	var candidates := _spectator_pool()
	if candidates == _spectator_candidates:
		return
	_spectator_candidates = candidates
	var rows: Array[Dictionary] = []
	for player_id: int in candidates:
		rows.append({
			"player_id": player_id,
			"display_name": _display_names.get(player_id, ""),
			"character": _characters.get(player_id, ""),
			"squadmate": _side_of(player_id) == ArtStyle.Side.SQUAD,
			"eliminated_you": player_id == _knockout_attacker_id,
		})
	_results.set_spectator_players(rows)


func _cycle_spectator(step: int) -> void:
	if _results == null or not _results.is_spectating():
		return
	var candidates := _spectator_candidates
	if candidates.size() <= 1:
		return
	var current_index := candidates.find(_spectator_target_id)
	if current_index < 0:
		current_index = 0
	var next_index := posmod(current_index + step, candidates.size())
	_select_spectator_target(candidates[next_index])


func _select_spectator_target(player_id: int) -> void:
	if not _results.is_spectating():
		return
	var index := _spectator_candidates.find(player_id)
	if index < 0 or player_id == _spectator_target_id:
		return
	_update_watched_player(index)
	_results.show_transition_notice("View switched.")


func _update_watched_player(index: int) -> void:
	var previous_target := _spectator_target_id
	_spectator_target_id = _spectator_candidates[index]
	var display_name: String = _display_names.get(_spectator_target_id, "")
	_results.set_spectator_target(display_name, index, _spectator_candidates.size(), _spectator_target_id)
	if _hud_subject_id != _spectator_target_id:
		_refresh_player_hud()
	if _spectator_target_id != previous_target:
		_overlaps_dirty = true
	if _spectator_target_id != previous_target or not _spectator_focus.visible:
		if _aoi_alive_ids != null:
			Connection.watch_player(_spectator_target_id)
		if not _player_views.has(_spectator_target_id):
			return
		var player: PlayerView = _player_views[_spectator_target_id]
		_spectator_focus.highlight(player.global_position, float(_map.tile_size().y))


func _clear_spectator_focus() -> void:
	_spectator_focus.clear()
	_map_overlay.set_spectator_tile()


func _request_knockout_choice(choice: String) -> void:
	Connection.send(_knockout_choice_message(choice))


func _knockout_choice_message(choice: String) -> Dictionary:
	var message := {"type": "knockout_choice", "choice": choice}
	# The camera selects a target locally. The server finds the landing and confirms the mode.
	if choice == "ghost" and _can_return_as_ghost and _spectator_candidates.has(_spectator_target_id):
		message["targetPlayerId"] = _spectator_target_id
	return message


## Shows the EDITOR_PREVIEW_* players, bombs and explosions on nodes with no owner. Godot saves only nodes the scene
## owns, so they show in the editor but never end up in match.tscn or a scene that instances it. Sizes use the match
## camera's zoom, so rings, names and countdowns look as they do in the game.
func _show_editor_preview() -> void:
	var tile_size := float(_map.tile_size().y)
	var zoom := _camera_zoom()
	_add_editor_backdrop(zoom)

	for entry: Dictionary in EDITOR_PREVIEW_PLAYERS:
		var player := PLAYER_SCENE.instantiate() as PlayerView
		_players.add_child(player, false, INTERNAL_MODE_BACK)
		player.configure(entry.name, entry.side == ArtStyle.Side.SELF)
		player.set_side(entry.side, tile_size, zoom)
		player.set_facing(entry.facing)
		player.place_at(_map.tile_center(entry.tile))
		player.set_knocked_out(entry.get("knocked_out", false))

	# In a match, bombs sit just before Players and explosions after it (see _ready()). Bombs added at the front of
	# Players draw in the same order: blast area under the players, bomb and countdown above them.
	for entry: Dictionary in EDITOR_PREVIEW_BOMBS:
		var bomb := BOMB_SCENE.instantiate() as BombView
		_players.add_child(bomb, false, INTERNAL_MODE_FRONT)
		bomb.position = _map.tile_center(entry.tile)
		var blast_cells := _map.compute_blast_cells(entry.tile, entry.range)
		bomb.configure(entry.tile, entry.fuse_ms, entry.fuse_duration_ms, blast_cells, tile_size, zoom)
		# Keep the countdown still instead of running down to zero.
		bomb.set_process(false)

	for entry: Dictionary in EDITOR_PREVIEW_EXPLOSIONS:
		var explosion := EXPLOSION_SCENE.instantiate() as ExplosionView
		explosion.z_index = ArtStyle.EXPLOSIONS_Z_INDEX
		add_child(explosion, false, INTERNAL_MODE_BACK)
		explosion.position = _map.tile_center(entry.tile)
		explosion.configure(entry.tile, _map.compute_blast_cells(entry.tile, entry.range), tile_size)


## In the editor, Background/Fill covers the window size from the scene's origin only, so it sticks out beside the
## map. Behind the preview, fill the screen a match shows for this map in the same colour: the camera centres a map
## that fits on screen, as the preview map does. It also covers all of Fill, so no strip is left over.
func _add_editor_backdrop(zoom: float) -> void:
	var window := Vector2(
		float(ProjectSettings.get_setting("display/window/size/viewport_width")),
		float(ProjectSettings.get_setting("display/window/size/viewport_height"))
	)
	var view := window / zoom
	var screen := Rect2(_map.position + _map.center() - view / 2.0, view).merge(Rect2(Vector2.ZERO, window))
	var backdrop := ColorRect.new()
	backdrop.color = ($Background/Fill as ColorRect).color
	backdrop.position = screen.position
	backdrop.size = screen.size
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop, false, INTERNAL_MODE_FRONT)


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
	var use_coastline := str(match_start.get("collapseShape", "rectangle")) == "coastline"
	if not _map.set_layout(layout, use_coastline, match_start.get("symmetricFinal", false)):
		return
	_map.set_zone_schedule(match_start.get("zones"))
	_map.set_heal_cooldown_ms(_optional_ms(match_start, "healCooldownMs", 1))
	_last_zone_warn_open_ms = -1
	_last_zone_opened_ms = -1

	_match_id = match_id
	_local_player_id = local_player_id
	_last_snapshot_tick = -1
	_aoi_alive_ids = null
	_camera_player_id = 0
	_spectator_target_id = 0
	_spectator_candidates.clear()
	_knockout_attacker_id = 0
	for player: PlayerView in _player_views.values():
		_players.remove_child(player)
		player.queue_free()
	_player_views.clear()
	_clear_bombs()
	_clear_explosions()
	_display_names = display_names
	_squad_ids = _read_squads(match_start.get("roster"))
	_active_remote_ids.clear()
	_squadmate_ids.clear()
	for id: int in _squad_ids:
		if _side_of(id) == ArtStyle.Side.SQUAD:
			_squadmate_ids.append(id)
	_last_cue_warning_inset = -1
	_characters = _read_characters(match_start.get("roster"))

	# A knockout's camera punch and shake, and its burst, from a match before do not carry over.
	for tween: Tween in [_punch_tween, _shake_tween]:
		if tween != null:
			tween.kill()
	_camera.offset = Vector2.ZERO
	for child in get_children():
		if child.get_script() == KnockoutEffect or child.get_script() == PowerUpDropEffect:
			remove_child(child)
			child.queue_free()
	_camera.zoom = Vector2.ONE * _camera_zoom()
	_camera.make_current()
	_set_camera_limits()
	_camera.global_position = _map.to_global(_map.center())
	_camera.align()
	_overlap_badges.configure(float(_map.tile_size().y), _camera_zoom())
	_overlap_badges.set_badges([])
	_local_power_ups = {}
	_local_curse = {}
	_local_curse_elapsed_ms = -1
	_local_hp = -1
	_local_server_tile = Vector2i(-1, -1)
	_bomb_cells.clear()
	var tick_rate_hz := Connection.get_tick_rate_hz()
	var raw_speed: Variant = match_start.get("movementSpeed", MovementSim.DEFAULT_MOVEMENT_SPEED)
	var movement_speed := float(raw_speed) if _is_positive_number(raw_speed) else MovementSim.DEFAULT_MOVEMENT_SPEED
	_clock.reset(tick_rate_hz)
	_local_predictor.reset(tick_rate_hz, movement_speed, _clock, _terrain_at)
	_remote_interpolator.reset(tick_rate_hz, movement_speed, _clock, _terrain_at, _remote_can_enter)
	_followers.clear()
	# Free movement (#363): match_start.movement, validated by ProtocolV0. Without it the grid rules apply.
	var movement: Variant = match_start.get("movement")
	_free_movement = movement is Dictionary and movement.get("mode") == "free"
	if _free_movement:
		_free_predictor.reset(tick_rate_hz, movement_speed, movement, _clock, _blocker_at, _terrain_at, _map.map_size())
	_remote_interpolator.set_free_movement(_free_movement)
	_input_handler.set_free_movement(_free_movement, _file_free_input)
	_combat_stats = {}
	_hud_players.clear()
	_spectator_pool_dirty = true
	_spectator_stats = null
	_hud_subject_id = -1
	_shown_hp = -1
	_shown_power_ups = {}
	_shown_curse_key = ""
	_shown_stats = {}
	_final_stage_at_ms = _optional_ms(match_start, "finalStageAtMs", 0)
	_hud.start(_optional_ms(match_start, "matchDurationMs", 1), _final_stage_at_ms)
	_riders_on_me.clear()
	_rides.clear()
	var view_tiles: Variant = match_start.get("parasiteViewTiles")
	_parasite_view_tiles = int(view_tiles) if (view_tiles is int or view_tiles is float) and view_tiles == int(view_tiles) \
			and view_tiles >= 1 else 0
	if is_instance_valid(_parasite_blind):
		_parasite_blind.queue_free()
	_parasite_blind = null
	_hud.set_player_class(_characters.get(_local_player_id, ""))
	_hud.set_player_count(_display_names.size(), _display_names.size())
	# The server holds tick 0 for startCountdownMs (shared/protocol-v0.md): 3, 2, 1, GO!, and the keys wait for GO.
	var start_countdown_ms := _optional_ms(match_start, "startCountdownMs", 1)
	_start_countdown_ends_ms = _now_ms() + start_countdown_ms if start_countdown_ms > 0 else -1.0
	if _start_countdown_ends_ms >= 0.0:
		_input_handler.hold()
		_update_start_countdown()
	else:
		_release_input_if_free()
	_last_warning_inset = 0
	_was_in_collapse_danger = false
	_last_warning_distance_tiles = 0
	_collapse_crack_stage_played = 0
	_collapse_last_tick_second = 4
	_escape_route_cache_key = ""
	_escape_route_cache = {}
	_collapse_player_cue.configure(float(_map.tile_size().y))
	_collapse_player_cue.clear()
	_match_status.text = ""
	_knockout_cause = ""
	_match_finished = false
	_ghost_states = {}
	_local_ghost_mode = ""
	_ghost_bomb_cooldown_ms = maxi(0, _optional_ms(match_start, "ghostBombCooldownMs", HudView.ProtocolV0.MIN_GHOST_BOMB_COOLDOWN_MS))
	var ghosts_enabled: bool = match_start.get("ghostControls") == true and match_start.get("ghostsEnabled") == true
	_ghost_uses_final_warning = not match_start.has("ghostPlayEndsAtMs")
	_ghost_ends_at_ms = -1
	if ghosts_enabled:
		_ghost_ends_at_ms = _final_stage_at_ms if _ghost_uses_final_warning else _optional_ms(match_start, "ghostPlayEndsAtMs", 0)
	_final_warning_started = false
	_ghost_cutoff_reached = false
	_can_return_as_ghost = false
	_showing_ghost_end_notice = false
	_results.reset()
	_match_menu.close()
	_map_overlay.start(_map)
	_squad_markers.clear()
	_spectator_focus.clear()
	_input_handler.start()
	_play_sfx(&"play_music")


## Call before start_match() while the screen transition covers the match. The match runs as usual,
## but it reads the movement keys only at release_input(), when the transition lets the keys through, and not before
## the start countdown ends.
func hold_input() -> void:
	_transition_holds_input = true
	_input_handler.hold()


func release_input() -> void:
	_transition_holds_input = false
	_release_input_if_free()


func _release_input_if_free() -> void:
	if not _transition_holds_input and _start_countdown_ends_ms < 0.0:
		_input_handler.release()


## Shows the seconds left of the start countdown with a beep for each, and ends it when none are.
func _update_start_countdown() -> void:
	var left := _start_countdown_ends_ms - _now_ms()
	if left <= 0.0:
		_end_start_countdown()
	elif _hud.set_start_countdown(ceili(left / 1000.0)):
		_play_sfx(&"play_countdown_beep")


## GO!: the keys move your player from now on.
func _end_start_countdown() -> void:
	if _start_countdown_ends_ms < 0.0:
		return
	_start_countdown_ends_ms = -1.0
	_hud.show_start_go()
	_play_sfx(&"play_countdown_go")
	_release_input_if_free()


## A match that ends during the start countdown: no GO!, no sound, and the keys stay held.
func _cancel_start_countdown() -> void:
	_start_countdown_ends_ms = -1.0
	_hud.hide_start_countdown()


## True from match_start until the start countdown ends.
func is_start_counting_down() -> bool:
	return _start_countdown_ends_ms >= 0.0


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	if Connection.match_input_suspended.is_connected(_local_predictor.suspend_input):
		Connection.match_input_suspended.disconnect(_local_predictor.suspend_input)
	if Connection.match_input_suspended.is_connected(_free_predictor.suspend_input):
		Connection.match_input_suspended.disconnect(_free_predictor.suspend_input)
	_play_sfx(&"stop_match_music")


## Direct callers inspect the scene immediately. Network batches finish visibility after the camera moves.
func apply_snapshot(snapshot: Dictionary, full_map_loaded: bool = false) -> bool:
	var applied := apply_snapshots([snapshot], full_map_loaded)
	if applied.applied:
		_update_overlaps()
		_update_collapse_personal_cue()
	return applied.applied


class SnapshotBatch:
	var placed := {}
	var local_placed := false
	var audible_bomb := false
	var audible_explosion := false
	var collapsed := 0
	var has_changes := false
	var advanced := false
	var full_map := false
	var earlier_drops: Array[Vector2i] = []
	var credited_knockouts: Dictionary = {}
	# Only needed if a match opens with a burst before any player nodes exist.
	var initially_alive: Dictionary[int, bool] = {}
	var opening_feedback: Array[Dictionary] = []


## Keep every movement sample and local transition, but build the visible scene only at the end of the drain.
func apply_snapshots(batch: Array[Dictionary], first_full_loaded: bool = false) -> Dictionary:
	if batch.is_empty() or _match_id.is_empty() or not is_node_ready() or not is_inside_tree():
		return {"applied": false}
	var pending := SnapshotBatch.new()
	var now := _now_ms()
	if batch.size() == 1:
		var single := batch[0]
		if single.get("matchId") != _match_id or int(single.tick) < _last_snapshot_tick:
			return {"applied": false}
		return _consume_snapshot(single, pending, now, true, true, first_full_loaded)

	var latest_full := -1
	var valid: Array[int] = []
	var tick := _last_snapshot_tick
	for i in batch.size():
		var snapshot := batch[i]
		if snapshot.get("matchId") != _match_id or int(snapshot.tick) < tick:
			continue
		tick = int(snapshot.tick)
		valid.append(i)
		if snapshot.has("fullTiles"):
			latest_full = i
		if snapshot.get("result") is Dictionary:
			break
	for i in valid:
		var last: bool = i == valid.back()
		var result := _consume_snapshot(batch[i], pending, now, last, i >= latest_full, i == 0 and first_full_loaded)
		if last or result.has("error"):
			return result
	return {"applied": false}


func _consume_snapshot(snapshot: Dictionary, pending: SnapshotBatch, now: float, last: bool,
		apply_map: bool, loaded: bool) -> Dictionary:
	var tick := int(snapshot.tick)
	var changes: Variant = snapshot.get("tileChanges")
	var has_changes: bool = (changes is Dictionary or changes is Array) and not changes.is_empty()
	pending.has_changes = pending.has_changes or has_changes
	if apply_map and snapshot.has("fullTiles"):
		pending.full_map = true
		if not loaded and not _map.apply_full_tiles(snapshot.fullTiles):
			return {"applied": false, "error": true}
		_markers_dirty = true
	elif tick > _last_snapshot_tick and has_changes:
		if apply_map:
			pending.collapsed += _map.apply_tile_changes(changes)
		else:
			_collect_superseded_events(changes, pending)
	# Apply totals before _apply_entities can open results for the final tick.
	# These belong to the local seat regardless of which player the camera follows.
	_combat_stats = snapshot.get("combatStats", {})
	var next_alive_ids: Variant = snapshot.get("aliveIds")
	if next_alive_ids != _aoi_alive_ids:
		_aoi_alive_ids = next_alive_ids
		_spectator_pool_dirty = true
	_spectator_stats = snapshot.get("spectatorStats")
	var elapsed_ms := int(snapshot.elapsedMs) if snapshot.has("elapsedMs") else -1
	var final_warning: bool = _final_warning_started or snapshot.get("finalStage") == true \
		or (_final_stage_at_ms >= 0 and elapsed_ms >= _final_stage_at_ms)
	var ghost_cutoff := _ghost_cutoff_reached or (_ghost_ends_at_ms >= 0 and elapsed_ms >= _ghost_ends_at_ms) \
		or (_ghost_uses_final_warning and final_warning)
	var has_result: bool = snapshot.get("result") is Dictionary
	var ghost_play_ended := ghost_cutoff or _match_finished or has_result
	var ghost_states: Dictionary = snapshot.get("ghostStates", _ghost_states if ghost_play_ended else {})
	if ghost_play_ended:
		ghost_states = _ghost_states_after_cutoff(ghost_states)
	var new_result := has_result and not _match_finished
	var duplicate := tick == _last_snapshot_tick and ghost_states == _ghost_states and final_warning == _final_warning_started \
			and ghost_cutoff == _ghost_cutoff_reached and not new_result
	if duplicate and not pending.advanced:
		if not last:
			return {}
		_refresh_player_hud()
		if not pending.full_map:
			return {"applied": false}
		_map.show_collapse_warning(snapshot.get("collapseWarning"), elapsed_ms)
		_map.show_zone_barriers(elapsed_ms)
		_update_zone_unlock_cues(elapsed_ms)
		_overlaps_dirty = true
		_update_map_overlay(snapshot)
		return _snapshot_summary(snapshot, pending)

	_markers_dirty = _markers_dirty or pending.collapsed > 0 or final_warning != _final_warning_started or new_result
	_last_snapshot_tick = tick
	_final_warning_started = final_warning
	_ghost_cutoff_reached = ghost_cutoff
	_ghost_states = ghost_states
	if not duplicate:
		if not last and not pending.advanced and _player_views.is_empty():
			for state: Dictionary in snapshot.players:
				if int(state.get("hp", 3)) > 0 and not state.has("knockout"):
					pending.initially_alive[int(state.playerId)] = true
		if tick > 0 or _start_countdown_ends_ms < 0.0:
			_clock.observe(tick, now)
		var placed := _remote_interpolator.push_snapshot(tick, snapshot.players, _local_player_id, _ghost_states)
		if pending.placed.is_empty():
			pending.placed = placed
		else:
			pending.placed.merge(placed, true)
		pending.advanced = true
	if not last:
		if not duplicate:
			for state: Dictionary in snapshot.players:
				if int(state.playerId) == _local_player_id:
					pending.local_placed = _predict_local(state, snapshot, now) or pending.local_placed
					if _player_views.has(_local_player_id):
						_apply_local_feedback(state, elapsed_ms)
					else:
						pending.opening_feedback.append({"state": state, "elapsed": elapsed_ms})
				elif state.has("knockout"):
					var knockout: Dictionary = state.knockout
					if int(knockout.get("tick", -1)) == tick and int(knockout.get("ownerPlayerId", 0)) == _local_player_id:
						pending.credited_knockouts[int(state.playerId)] = true
			_collect_batch_sounds(snapshot, pending)
		return {}

	var warning: Variant = snapshot.get("collapseWarning")
	_map.show_collapse_warning(warning, elapsed_ms)
	_map.show_zone_barriers(elapsed_ms)
	_map.show_heal_cooldowns(snapshot.get("healCooldowns", []))
	_map.show_volcanic_vents(elapsed_ms)
	_apply_entities(snapshot, ghost_play_ended, pending, now)
	_show_power_up_drops(pending.earlier_drops)
	var final_stage_started := _update_hud(snapshot)
	# Switch on the snapshot's finalStage, not the 3-second notice, so a player who joins or returns late still
	# gets the final-stage track. play_final_stage_music() does nothing once that track is playing.
	if (final_stage_started or snapshot.get("finalStage", false)) and not _match_finished:
		_play_sfx(&"play_final_stage_music")
	_update_warning_cues(warning, final_stage_started, pending.collapsed)
	_update_zone_unlock_cues(elapsed_ms)
	_overlaps_dirty = true
	_update_map_overlay(snapshot)
	return _snapshot_summary(snapshot, pending)


func _snapshot_summary(snapshot: Dictionary, pending: SnapshotBatch) -> Dictionary:
	return {"applied": true, "tick": int(snapshot.tick), "full_map": pending.full_map,
		"has_tile_changes": pending.has_changes, "has_map_base_tick": snapshot.has("mapBaseTick")}


## A later full map replaces the terrain, but it cannot tell us which changes were drops or a wave.
func _collect_superseded_events(changes: Variant, pending: SnapshotBatch) -> void:
	var width := _map.map_size().x
	for entry: Variant in changes:
		var tile: Vector2i
		var value: String
		if changes is Dictionary:
			@warning_ignore("integer_division")
			tile = Vector2i(entry % width, entry / width)
			value = changes[entry]
		else:
			tile = Vector2i(int(entry.x), int(entry.y))
			value = entry.tile
		if value == "~" and _map.tile_at(tile) != "~":
			pending.collapsed += 1
		elif not value.is_empty() and MapView.is_power_up_byte(value.unicode_at(0)) and _map.tile_at(tile) == ".":
			pending.earlier_drops.append(tile)


func _collect_batch_sounds(snapshot: Dictionary, pending: SnapshotBatch) -> void:
	var audible := _audible_rect()
	if not pending.audible_bomb:
		for bomb: Dictionary in snapshot.get("bombs", []):
			var bomb_cell := Vector2i(int(bomb.x), int(bomb.y))
			if not _bomb_views.has(int(bomb.bombId)) and not _is_predicted_bomb_cell(bomb_cell) \
					and audible.has_point(_map.to_global(_map.tile_center(bomb_cell))):
				pending.audible_bomb = true
				break
	if not pending.audible_explosion:
		for blast: Dictionary in snapshot.get("explosions", []):
			if not _explosion_views.has(int(blast.explosionId)) and _any_cell_in_rect(_resolve_explosion_cells(blast), audible):
				pending.audible_explosion = true
				break


## Prefer the ghost deadline or an earlier result to a cached mode when the
## matching ghost state update is missing.
func _ghost_states_after_cutoff(states: Dictionary) -> Dictionary:
	var resolved := states.duplicate()
	for player_id: int in states:
		var state: Dictionary = states[player_id]
		match state.get("mode"):
			"ghost":
				resolved[player_id] = state.merged({"mode": "spectating", "wasGhost": true}, true)
			"choosing":
				resolved[player_id] = state.merged({"mode": "spectating"}, true)
	return resolved


func _predict_local(state: Dictionary, snapshot: Dictionary, now: float) -> bool:
	_local_server_tile = Vector2i(int(state.x), int(state.y))
	var hp := int(state.get("hp", HudView.ProtocolV0.MAX_HEARTS))
	var power_ups: Dictionary = state.powerUps if state.get("powerUps") is Dictionary else {}
	var curse: Dictionary = state.curse if state.get("curse") is Dictionary else {}
	var ghost: Dictionary = _ghost_states.get(_local_player_id, {})
	if _free_movement:
		var bombs: Variant = snapshot.get("bombs", [])
		return _free_predictor.on_snapshot(int(snapshot.tick), int(snapshot.get("ackSeq", 0)), {
			"px": int(state.get("px", int(state.x) * FreePredictor.UNITS_PER_TILE)),
			"py": int(state.get("py", int(state.y) * FreePredictor.UNITS_PER_TILE)),
			"facing": str(state.facing), "speed": int(power_ups.get("speed", 0)), "ghost": ghost.get("mode") == "ghost",
			"knocked_out": hp == 0 or state.has("knockout"), "bomb_pass": bool(power_ups.get("bombPass", false)),
			"kick": bool(power_ups.get("kick", false)), "bombs": int(power_ups.get("bombs", 1)),
			"curse_type": str(curse.get("type", "")), "curse_remaining_ms": int(curse.get("remainingMs", 0)),
		}, bombs if bombs is Array else [], now, snapshot.players, _local_player_id)
	return _local_predictor.on_snapshot(int(snapshot.tick), int(snapshot.get("ackSeq", 0)),
			_local_server_tile, str(state.facing), int(power_ups.get("speed", 0)), ghost.get("mode") == "ghost",
			hp == 0 or state.has("knockout"), now, str(curse.get("type", "")), int(curse.get("remainingMs", 0)))


func _apply_local_feedback(state: Dictionary, elapsed_ms: int) -> void:
	var hp := int(state.get("hp", HudView.ProtocolV0.MAX_HEARTS))
	var power_ups: Dictionary = state.powerUps if state.get("powerUps") is Dictionary else {}
	var curse: Dictionary = state.curse if state.get("curse") is Dictionary else {}
	var tick_ms := ceili(1000.0 / float(maxi(1, Connection.get_tick_rate_hz())))
	_react_to_local_changes(hp, power_ups, curse, elapsed_ms, tick_ms)
	_local_hp = hp
	_local_power_ups = power_ups
	_local_curse = curse
	_local_curse_elapsed_ms = elapsed_ms


func _update_hud(snapshot: Dictionary) -> bool:
	_refresh_player_hud()
	_hud.set_player_count(int(snapshot.get("aliveCount", _alive_count)), _display_names.size())
	_hud.set_controls_visible(_can_control_player())
	if snapshot.has("elapsedMs"):
		return _hud.set_elapsed(int(snapshot.elapsedMs))
	return false


## Spectators use the player card. The regular HUD shows only match-wide fields
## until they return to their own view.
func _refresh_player_hud() -> void:
	var watching := _results.is_spectating()
	var subject := _local_player_id
	var hp := _local_hp
	var power_ups := _local_power_ups
	var curse := _local_curse
	var totals := _combat_stats
	if watching:
		subject = 0
		hp = -1
		power_ups = {}
		curse = {}
		totals = {}
		if _spectator_candidates.has(_spectator_target_id) and _hud_players.has(_spectator_target_id):
			var player := _hud_players[_spectator_target_id]
			subject = _spectator_target_id
			var watched_hp := int(player.get("hp", HudView.ProtocolV0.MAX_HEARTS))
			var watched_items: Dictionary = player.get("powerUps", {"bombs": 1, "range": 1})
			var watched_totals: Dictionary = {}
			if _spectator_stats is Dictionary:
				watched_totals = _spectator_stats.get(subject, {"kills": 0, "damage": 0})
			_results.set_spectator_profile(_characters.get(subject, ""), _side_of(subject) == ArtStyle.Side.SQUAD,
				subject == _knockout_attacker_id, watched_hp, watched_items, watched_totals)

	if not watching and _local_ghost_mode == "ghost" and not power_ups.get("kick", false):
		power_ups = power_ups.merged({"kick": true})

	var changed_subject := subject != _hud_subject_id
	if changed_subject and watching:
		_hud.clear_combat_feedback()
	if changed_subject or hp != _shown_hp:
		_hud.set_hearts(hp, not changed_subject)
		_shown_hp = hp
	var curse_key := ""
	if not curse.is_empty():
		var ctype := str(curse.get("type", ""))
		var csec := ceili(float(int(curse.get("remainingMs", 0))) / 1000.0)
		if not ctype.is_empty() and csec > 0:
			curse_key = "%s:%d" % [ctype, csec]
	if changed_subject or power_ups != _shown_power_ups or curse_key != _shown_curse_key:
		_hud.set_power_ups(power_ups, curse)
		_shown_power_ups = power_ups
		_shown_curse_key = curse_key
	if changed_subject or totals != _shown_stats:
		_hud.set_combat_stats(totals, not watching and not changed_subject)
		_shown_stats = totals
	_hud_subject_id = subject


## Pop-up words keep this far from the screen edge, in screen pixels, and have an outline this thick.
const POP_WORD_MARGIN := 16.0
const POP_WORD_OUTLINE := 10.0
## What pops up over your head when you pick up these power-ups. The action ones say how to use them (#246, #318, #319, #320).
const POWER_UP_WORDS := {
	"kick": "Kick: walk into a bomb",
	"shield": "Shield",
	"remote": "Remote: press E",
	"pierce": "Pierce: blasts go through crates",
	"throwGlove": "Throw Glove: press F",
	"bombPass": "Bomb Pass: walk through bombs",
	"fastFuse": "Fast Fuse: 1.2s bombs",
}
## What pops up over your head when a Mischief Skull curse hits you (#322).
const CURSE_WORDS := {
	"reverse": "Cursed: Reversed controls!",
	"slow": "Cursed: Slowed!",
	"no_bomb": "Cursed: No bombs!",
	"auto_bomb": "Cursed: Auto-bomb!",
}
const POP_WORD_DEFAULT_COLOR := Color("ffe18d")
const POP_WORD_CURSE_COLOR := Color("ef9597")


## Your bomb knocked out player_id (#238): a burst and "KO!" where they fell, a banner in the HUD, and a punch of
## the camera.
func _celebrate_knockout(player_id: int, view: PlayerView) -> void:
	KnockoutEffect.play(self, _players.position + view.position, float(_map.tile_size().y))
	_hud.celebrate_knockout(_display_names.get(player_id, "a player"))
	_punch_camera()


## The camera zooms in a little and back, and shakes.
func _punch_camera() -> void:
	if _punch_tween != null:
		_punch_tween.kill()
	var zoom := Vector2.ONE * _camera_zoom()
	_camera.zoom = zoom * CAMERA_PUNCH_ZOOM
	_punch_tween = _camera.create_tween()
	_punch_tween.tween_property(_camera, "zoom", zoom, CAMERA_PUNCH_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_shake_camera(14.0)


## Power-ups that knocked-out players dropped in this snapshot spill out of them (#270). Each drop goes with the
## nearest player knocked out in the same snapshot within DROP_RADIUS steps. A drop with nobody to come from, such as
## one from a player out of view, just lands where it is.
func _show_power_up_drops(earlier_drops: Array[Vector2i]) -> void:
	var dropped := _map.take_dropped_power_ups()
	for tile in earlier_drops:
		if _map.power_up_icon(tile) != null and not dropped.has(tile):
			dropped.append(tile)
	if dropped.is_empty():
		return
	var groups: Dictionary[int, Array] = {}
	for tile in dropped:
		var from := -1
		var nearest := DROP_RADIUS + 1
		for i in _fallen.size():
			var fallen_tile: Vector2i = _fallen[i].tile
			var steps := absi(tile.x - fallen_tile.x) + absi(tile.y - fallen_tile.y)
			if steps < nearest:
				nearest = steps
				from = i
		if not groups.has(from):
			groups[from] = []
		groups[from].append(tile)
	var tile_height := float(_map.tile_size().y)
	var sound := false
	var bounds := visible_world_rect().grow(tile_height * 4.0)
	for from: int in groups:
		var tiles: Array = groups[from]
		var drops: Array[Dictionary] = []
		var on_screen := false
		if from >= 0:
			sound = sound or _fallen[from].sound
			on_screen = bounds.has_point(_fallen[from].view.position)
		for tile: Vector2i in tiles:
			var icon := _map.power_up_icon(tile)
			if icon != null:
				var destination := to_local(_map.to_global(_map.tile_center(tile)))
				on_screen = on_screen or bounds.has_point(destination)
				drops.append({"to": destination, "map_icon": icon})
		if drops.is_empty() or not on_screen:
			continue
		if from < 0:
			# Nothing to fly from: each one pops up on its own tile.
			for drop in drops:
				if bounds.has_point(drop.to):
					PowerUpDropEffect.play(self, drop.to, [drop], tile_height)
			continue
		var view: Node2D = _fallen[from].view
		PowerUpDropEffect.play(self, to_local(view.global_position), drops, tile_height)
	if sound:
		_play_sfx(&"play_power_up")


## `bomb_hits` (#238): a notice for each player you are credited with hurting without knocking them out. Knockouts
## come from the snapshot that follows, which celebrates them with _celebrate_knockout().
func apply_bomb_hits(message: Dictionary) -> void:
	if message.get("matchId") != _match_id or _match_finished or _results.is_spectating():
		return
	for hit: Dictionary in message.hits:
		var player_id := int(hit.playerId)
		if int(hit.hp) > 0 and player_id != _local_player_id:
			_hud.show_feedback("You hit %s" % _display_names.get(player_id, "a player"))


## Shows a player's class skill on their view (#430), and tells you when a Mushy climbs onto your head.
func _show_skill(player_id: int, player: PlayerView, state: Dictionary) -> void:
	var skill: Dictionary = state.skill if state.get("skill") is Dictionary else {}
	var landing := Vector2.ZERO
	if skill.get("state") == "flying":
		landing = Vector2(int(skill.get("x", state.x)) - int(state.x), int(skill.get("y", state.y)) - int(state.y))
	var was := player.get_skill_state()
	player.set_skill(skill, landing)
	_play_skill_sound(player_id, player, was, player.get_skill_state())
	var on_me: bool = skill.get("state") == "riding" and int(skill.get("hostPlayerId", 0)) == _local_player_id \
			and player_id != _local_player_id
	if on_me and not _riders_on_me.has(player_id) and not _results.is_spectating():
		var name: String = _display_names.get(player_id, "A Mushy")
		_hud.show_feedback(("%s shields you" if player_id in _squadmate_ids else "%s is riding on your head") % name)
	if on_me:
		_riders_on_me[player_id] = true
	else:
		_riders_on_me.erase(player_id)
	if skill.get("state") == "riding":
		_rides[player_id] = int(skill.get("hostPlayerId", 0))
	else:
		_rides.erase(player_id)
	if player_id == _local_player_id:
		_hud.set_skill(skill)
		_input_handler.set_frozen(skill.get("state") in ["hidden", "riding", "flying"])


## How much quieter a skill sounds when someone else uses it, in dB (#430).
const OTHER_SKILL_ATTENUATION_DB := 6.0


## Plays a skill's sound when it starts (#430): yours always, anyone else's only if they are on screen.
func _play_skill_sound(player_id: int, player: PlayerView, was: String, now: String) -> void:
	if now.is_empty() or now == was or _match_finished:
		return
	var mine := player_id == _local_player_id
	if not mine and not visible_world_rect().has_point(player.position):
		return
	_play_sfx(&"play_skill", [now, 0.0 if mine else OTHER_SKILL_ATTENUATION_DB])


## Darkens all but the tiles around you while a rival's Mushy rides your head, if the match blocks the view (#430).
func _update_parasite_blind() -> void:
	var blind := false
	for rider_id: int in _riders_on_me.keys():
		if not _hud_players.has(rider_id):
			_riders_on_me.erase(rider_id)
		elif rider_id not in _squadmate_ids:
			blind = true
	blind = blind and _parasite_view_tiles > 0 and not _results.is_spectating()
	if not is_instance_valid(_parasite_blind):
		var me: PlayerView = _player_views.get(_local_player_id)
		if not blind or me == null:
			return
		_parasite_blind = ParasiteBlindScript.new()
		_parasite_blind.name = "ParasiteBlind"
		me.add_child(_parasite_blind, false, INTERNAL_MODE_BACK)
		_parasite_blind.set_view(_parasite_view_tiles, float(_map.tile_size().x))
	_parasite_blind.set_blind(blind)


## Whether your view is darkened by a rival's Mushy, for the checks.
func is_parasite_blind() -> bool:
	return is_instance_valid(_parasite_blind) and _parasite_blind.is_blind()


## What a rival's class skill did to you, for skill_hit (#430). The hit itself already shows: hearts, sound, shake.
const SKILL_HIT_WORDS := {
	"self_destruct": "%s blew up on you",
	"lid_down": "%s's lid bounced it",
}


## `skill_hit` (#430): a notice naming the rival and the skill that hit you.
func apply_skill_hit(message: Dictionary) -> void:
	if message.get("matchId") != _match_id or _match_finished or _results.is_spectating():
		return
	for hit: Dictionary in message.hits:
		var words: String = SKILL_HIT_WORDS.get(str(hit.skill), "%s's skill hit")
		_hud.show_feedback(words % _display_names.get(int(hit.attackerPlayerId), "A player"))


## Feedback for what just happened to you (#145, #322): a word over your head and a sound for each power-up or curse,
## and a hit sound and a shake of the camera when you are hit, cursed, or your shield breaks.
func _react_to_local_changes(
		hp: int, power_ups: Dictionary, curse: Dictionary = {}, elapsed_ms: int = -1, tick_ms: int = 50
) -> void:
	if _local_hp < 0:
		return
	var before := _local_power_ups
	var words: Array[Dictionary] = []
	if int(power_ups.get("bombs", 1)) > int(before.get("bombs", 1)):
		words.append({"text": "+1 Bomb", "color": POP_WORD_DEFAULT_COLOR})
	if int(power_ups.get("range", 1)) > int(before.get("range", 1)):
		words.append({"text": "+1 Range", "color": POP_WORD_DEFAULT_COLOR})
	if int(power_ups.get("speed", 0)) > int(before.get("speed", 0)):
		words.append({"text": "Speed up", "color": POP_WORD_DEFAULT_COLOR})
	for key: String in ["kick", "shield", "remote", "pierce", "throwGlove", "bombPass", "fastFuse"]:
		if power_ups.get(key, false) and not before.get(key, false):
			words.append({"text": POWER_UP_WORDS[key], "color": POP_WORD_DEFAULT_COLOR})
			if key == "remote" and _hud != null:
				_hud.show_remote_pickup_hint()
	if not words.is_empty():
		_play_sfx(&"play_power_up")
	if hp > _local_hp:
		words.append({"text": "+1 Heart", "color": POP_WORD_DEFAULT_COLOR})
		_play_heal_effect()
		_play_sfx(&"play_heal")
	# A knockout drops an intact shield on the floor (#270): only a living player can have one broken.
	var shield_broke: bool = hp > 0 and before.get("shield", false) and not power_ups.get("shield", false)
	if shield_broke:
		words.append({"text": "Shield broke", "color": POP_WORD_DEFAULT_COLOR})
	var prev_curse_type := str(_local_curse.get("type", ""))
	var prev_curse_ms := int(_local_curse.get("remainingMs", 0))
	var next_curse_type := str(curse.get("type", "")) if hp > 0 else ""
	var next_curse_ms := int(curse.get("remainingMs", 0)) if hp > 0 else 0
	var cursed_now := not next_curse_type.is_empty() and next_curse_ms > 0 and (
		next_curse_type != prev_curse_type or next_curse_ms > prev_curse_ms
	)
	if cursed_now:
		words.append({"text": CURSE_WORDS.get(next_curse_type, "Cursed!"), "color": POP_WORD_CURSE_COLOR})
	elif hp > 0 and not prev_curse_type.is_empty() and next_curse_type.is_empty():
		var clear_word := "Curse cleared"
		if elapsed_ms >= 0 and _local_curse_elapsed_ms >= 0:
			var delta_ms := elapsed_ms - _local_curse_elapsed_ms
			if delta_ms >= 0 and delta_ms < prev_curse_ms:
				clear_word = "Curse passed!"
			elif prev_curse_ms <= tick_ms and delta_ms >= prev_curse_ms:
				clear_word = "Curse lifted"
		words.append({"text": clear_word, "color": POP_WORD_DEFAULT_COLOR})
	if hp < _local_hp or shield_broke:
		_play_sfx(&"play_hit")
		_shake_camera(18.0 if hp < _local_hp else 9.0)
	elif cursed_now:
		_play_sfx(&"play_hit")
		_shake_camera(7.0)
	for i in words.size():
		_pop_word(words[i].text, i, words[i].color)


## A green burst on your player when you get a heart back, from a healing tile (#144) or a heal power-up (#145):
## a ring spreading out under your feet and plus signs rising over your body.
func _play_heal_effect() -> void:
	var me: PlayerView = _player_views.get(_local_player_id)
	if me == null:
		return
	var tile := float(_map.tile_size().y)
	HealEffect.play(me, tile, true)  # the ring
	HealEffect.play(me, tile, false)


## A word that rises from your player and fades out.
func _pop_word(text: String, index: int, color: Color = POP_WORD_DEFAULT_COLOR) -> void:
	var me: PlayerView = _player_views.get(_local_player_id)
	if me == null:
		return
	var label := Label.new()
	label.text = text
	label.z_index = 7
	label.add_theme_font_size_override("font_size", 40)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color("1b1826"))
	label.add_theme_constant_override("outline_size", int(POP_WORD_OUTLINE))
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# A child of MatchView, not of Players, so the order of the players there stays as it is. Added before it is
	# measured: outside the tree the label does not know its font yet.
	add_child(label)
	# As wide as the text and its outline, centred over your player but kept inside the screen, so a long word
	# such as the pierce one is not cut off when you stand by the edge of the map (#246).
	var width := label.get_minimum_size().x + POP_WORD_OUTLINE * 2.0
	label.size = Vector2(width, 56)
	var tile := float(_map.tile_size().y)
	var above := _players.position + me.position
	var view := visible_world_rect()
	var x := fit_in_span(above.x - width / 2.0, width, view.position.x + POP_WORD_MARGIN / _camera.zoom.x,
			view.end.x - POP_WORD_MARGIN / _camera.zoom.x)
	label.position = Vector2(x, above.y - tile * 1.1 - 48 * index)
	var tween := label.create_tween().set_parallel()
	tween.tween_property(label, "position:y", label.position.y - tile * 0.8, 1.0).set_ease(Tween.EASE_OUT)
	tween.tween_property(label, "modulate:a", 0.0, 0.4).set_delay(0.6)
	tween.chain().tween_callback(label.queue_free)


## The part of the map on screen, in MatchView's coordinates.
func visible_world_rect() -> Rect2:
	var size := get_viewport().get_visible_rect().size / _camera.zoom
	return Rect2(to_local(_camera.get_screen_center_position()) - size / 2.0, size)


## Where a thing width wide that wants to start at x starts, so it fits between left and right. Starts at left when
## it is wider than that.
static func fit_in_span(x: float, width: float, left: float, right: float) -> float:
	return maxf(left, minf(x, right - width))


func _shake_camera(strength: float) -> void:
	if _shake_tween != null:
		_shake_tween.kill()
	_shake_tween = _camera.create_tween()
	for i in 6:
		var offset := Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)) * strength * (1.0 - i / 6.0)
		_shake_tween.tween_property(_camera, "offset", offset, 0.04)
	_shake_tween.tween_property(_camera, "offset", Vector2.ZERO, 0.05)


## Points at your squadmates who are off screen: alive, playing as a ghost, or knocked out where their grey marker
## still lies. While you watch someone else, they are still your own squad's. Nothing once the match is over.
func _update_squad_markers() -> void:
	var mates: Array[Dictionary] = []
	var screen := get_viewport().get_visible_rect()
	var needs_panels := false
	if not _match_id.is_empty() and not _match_finished:
		var canvas := get_viewport().get_canvas_transform()
		for player_id in _squadmate_ids:
			if not _player_views.has(player_id):
				continue
			var player := _player_views[player_id]
			var state := SquadMarker.State.ALIVE
			if player.is_ghost_gone():
				continue
			if player.is_ghost():
				state = SquadMarker.State.GHOST
			elif player.is_knocked_out():
				# _update_overlaps() hides the grey marker on a collapsed tile, at the final warning and at the result.
				if not player.visible:
					continue
				state = SquadMarker.State.FALLEN
			var at := canvas * player.global_position
			mates.append({"id": player_id, "state": state, "at": at})
			var marker := _squad_markers.marker_for(player_id)
			var shown := marker != null and marker.visible and not marker.is_fading()
			var margin := -SquadMarkers.HIDE_INSIDE if shown else SquadMarkers.SHOW_OUTSIDE
			needs_panels = needs_panels or not screen.grow(margin).has_point(at)
	var panels: Array[Rect2] = []
	if needs_panels:
		panels = _screen_panel_rects()
	_squad_markers.update_markers(mates, screen, panels)


## Where the HUD, the minimap and the knockout and spectator panels are on screen, for the squad markers.
func _screen_panel_rects() -> Array[Rect2]:
	var panels: Array[Control] = []
	panels.append_array(_hud.screen_panels())
	panels.append_array(_map_overlay.screen_panels())
	panels.append_array(_results.screen_panels())
	var rects: Array[Rect2] = []
	for panel: Control in panels:
		if panel.is_visible_in_tree() and panel.size.x > 0.0 and panel.size.y > 0.0:
			rects.append(panel.get_global_rect())
	return rects


## Shows you and your squadmates who are still in (including active ghosts) on the minimap (#121, #112).
func _update_map_overlay(snapshot: Dictionary) -> void:
	var me := Vector2i(-1, -1)
	var view: PlayerView = _player_views.get(_local_player_id)
	var self_is_ghost := view != null and view.is_ghost()
	if view != null and not view.is_ghost_gone():
		if self_is_ghost or not view.is_knocked_out() or (
				not _final_warning_started and not _match_finished and not _map.is_collapsed_at(view.position)):
			me = _local_server_tile
	var self_color := ArtStyle.GHOST_TINT if self_is_ghost else ArtStyle.SELF_COLOR
	_map_overlay.show_players(me, _mate_tiles, self_color, _ghost_mate_tiles)
	_map_overlay.show_collapse_warning(snapshot.get("collapseWarning"))


## A time in ms that match_start may leave out, or -1 when it is missing or not a whole number of at least minimum.
func _optional_ms(match_start: Dictionary, key: String, minimum: int) -> int:
	var value: Variant = match_start.get(key)
	if _is_non_negative_int(value) and value >= minimum:
		return int(value)
	return -1


func _apply_entities(snapshot: Dictionary, ghost_play_ended: bool, pending: SnapshotBatch, now: float) -> void:
	_fallen.clear()
	_refresh_bomb_cells(snapshot.get("bombs", []))
	var local_state: Dictionary = {}
	_hud_players.clear()
	var tick := int(snapshot.tick)
	_alive_count = 0
	_mate_tiles.clear()
	_ghost_mate_tiles.clear()
	_active_remote_ids.clear()
	for state: Dictionary in snapshot.players:
		var player_id := int(state.playerId)
		if _hud_players.has(player_id):
			continue
		_hud_players[player_id] = state
		var player: PlayerView = _player_views.get(player_id)
		# A player seen for the first time may already be knocked out (after a reconnect): no knockout sound.
		var is_new := player == null
		if is_new:
			_spectator_pool_dirty = true
			player = PLAYER_SCENE.instantiate() as PlayerView
			_players.add_child(player)
			player.configure(_display_names.get(player_id, ""), player_id == _local_player_id)
			player.set_character(_characters.get(player_id, ""))
			player.set_side(_side_of(player_id), float(_map.tile_size().y), _camera_zoom())
			_player_views[player_id] = player

		var ghost_state: Dictionary = _ghost_states.get(player_id, {})
		var is_ghost: bool = ghost_state.get("mode") == "ghost"
		player.set_ghost_state(is_ghost, not is_ghost and ghost_state.get("wasGhost") == true, ghost_play_ended)
		var tile := Vector2i(int(state.x), int(state.y))
		var facing := str(state.facing)
		# Servers without combat send no hp: 3 hearts, never invulnerable (shared/protocol-v0.md).
		var knocked_out := int(state.get("hp", 3)) == 0 or state.has("knockout")
		if not knocked_out:
			_alive_count += 1
		if player_id == _local_player_id:
			if knocked_out:
				local_state = state
			if _predict_local(state, snapshot, now) or pending.local_placed or is_new:
				if _free_movement:
					_place_local_free(player)
				else:
					_place(player_id, player, tile, facing)
			for feedback in pending.opening_feedback:
				_apply_local_feedback(feedback.state, feedback.elapsed)
			_apply_local_feedback(state, int(snapshot.get("elapsedMs", -1)))
		else:
			if player_id in _squadmate_ids:
				if not knocked_out:
					_mate_tiles.append(tile)
				elif is_ghost:
					_ghost_mate_tiles.append(tile)
			if pending.placed.has(player_id):
				# A spawn or jump earlier in the drain can have buffered steps after it.
				var placement: Dictionary = pending.placed[player_id]
				_place_at(player_id, player, placement.get("position", Vector2(placement.tile)), placement.facing)
			elif is_new:
				var latest: Variant = _remote_interpolator.latest_position(player_id)
				_place_at(player_id, player, latest if latest != null else Vector2(tile), facing)
			if not knocked_out or is_ghost:
				if player.is_sliding() or player.get_facing() != facing \
						or _remote_interpolator.needs_sampling(player_id, _followers[player_id].position):
					_active_remote_ids.append(player_id)

		if knocked_out and player.is_knocked_out():
			continue
		var curse: Variant = state.get("curse", {})
		var curse_type := str(curse.get("type", "")) if curse is Dictionary else ""
		var curse_remaining_ms := int(curse.get("remainingMs", 0)) if curse is Dictionary else 0
		if knocked_out != player.is_knocked_out():
			var fell: bool = knocked_out and (not is_new or pending.initially_alive.has(player_id)
				or pending.credited_knockouts.has(player_id)
				or (_aoi_alive_ids != null and snapshot.get("fullEntityState") == false
					and int(state.get("knockout", {}).get("tick", -1)) == tick))
			var by_you: bool = fell and player_id != _local_player_id \
					and int(state.get("knockout", {}).get("ownerPlayerId", 0)) == _local_player_id
			# Before the celebration: set_knocked_out snaps the player onto their tile, so the burst is where they
			# fell, not where they were still sliding from.
			player.set_knocked_out(knocked_out)
			_spectator_pool_dirty = true
			_markers_dirty = true
			if fell:
				_fallen.append({"tile": tile, "view": player, "sound": by_you or player_id == _local_player_id})
			if by_you and not _results.is_spectating():
				_play_sfx(&"play_knockout")
				_celebrate_knockout(player_id, player)
			# The knocked-out go first among the players, so living players on the same z_index draw over them.
			_players.move_child(player, 0 if knocked_out else -1)
		player.set_curse(curse_type, curse_remaining_ms)
		_show_skill(player_id, player, state)
		var invulnerable_ms := 0.0
		if snapshot.has("elapsedMs"):
			invulnerable_ms = float(state.get("invulnerableUntilMs", 0)) - float(snapshot.elapsedMs)
		player.set_invulnerable(invulnerable_ms / 1000.0)

	if _hud_players.size() != _player_views.size():
		_spectator_pool_dirty = true
		for player_id: int in _player_views.keys():
			if not _hud_players.has(player_id):
				var player := _player_views[player_id]
				_players.remove_child(player)
				player.queue_free()
				_player_views.erase(player_id)
				_followers.erase(player_id)
				_rides.erase(player_id)
				_remote_interpolator.remove_player(player_id)

	_update_parasite_blind()
	if _free_movement:
		_adopt_confirmed_bombs()
	apply_bombs(snapshot.get("bombs", []), pending.audible_bomb)
	if _free_movement:
		_sync_predicted_bombs()
	apply_explosions(snapshot.get("explosions", []), pending.audible_explosion)
	_update_match_status(snapshot, local_state)
	# The server's first tick after the countdown ends it here, if it comes before the countdown runs out here. Last, so
	# the keys it lets through start from this tick's clock and player, and a match that ended during the countdown has
	# already cancelled it.
	if tick > 0:
		_end_start_countdown()
	if _results.visible and _spectator_pool_dirty:
		_spectator_pool_dirty = false
		_update_spectator_candidates()


## Each input sent to the server. The next frame draws its effect, as _process() runs after input events.
func _on_move_input_changed(move: String, seq: int) -> void:
	if not _match_id.is_empty() and not _free_movement:
		_local_predictor.on_input(move, seq, _now_ms())


## Each input sent in a free movement match (#363), with the tick sent with it.
func _on_free_input_sent(move: String, move2: String, place_bomb: bool, seq: int, tick: int) -> void:
	if not _match_id.is_empty() and _free_movement:
		_free_predictor.on_input(move, move2, place_bomb, seq, tick, _now_ms())


## The tick to send with an input of move and move2, for InputHandler (#363).
func _file_free_input(move: String, move2: String) -> int:
	return _free_predictor.file_tick(move, move2, _now_ms()) if _free_movement else -1


## Draws you where the prediction has you now, and everyone else where the snapshot buffer has them (#97).
## Returns true if anyone moved.
func _move_players(delta: float) -> bool:
	var now := _now_ms()
	var moved := false
	var me: PlayerView = _player_views.get(_local_player_id)
	if me != null and _free_movement:
		_free_predictor.set_can_control(_can_control_player())
		moved = _move_local_free(me, _free_predictor.update(now))
		_sync_predicted_bombs()
	elif me != null:
		_local_predictor.set_can_control(_can_control_player())
		moved = _move_player(_local_player_id, me, _local_predictor.update(now, _can_enter_tile), delta)
	for index in range(_active_remote_ids.size() - 1, -1, -1):
		var player_id := _active_remote_ids[index]
		var where := _remote_interpolator.sample(player_id, now)
		if where.is_empty():
			continue
		if _free_movement:
			if _move_remote_free(player_id, _player_views[player_id], where, delta):
				moved = true
			elif not _remote_interpolator.needs_sampling(player_id, _followers[player_id].position):
				_active_remote_ids.remove_at(index)
		elif _move_player(player_id, _player_views[player_id], where, delta):
			moved = true
	if _stick_riders():
		moved = true
	return moved


## Draws each riding Mushy on its host (#430). The two come in separate snapshot records and are interpolated (or
## predicted) apart, so the rider would trail its host. Returns true if a rider moved.
func _stick_riders() -> bool:
	var moved := false
	for rider_id: int in _rides:
		var rider: PlayerView = _player_views.get(rider_id)
		var host: PlayerView = _player_views.get(_rides[rider_id])
		if rider == null or host == null:
			continue
		if rider.position != host.position:
			rider.place_at(host.position)
			moved = true
		if rider.get_facing() != host.get_facing():
			rider.set_facing(host.get_facing())
	return moved


## Moves a remote player directly in 2D toward where.position (in tiles) without snapping to tile lanes (#363).
func _move_remote_free(player_id: int, player: PlayerView, where: Dictionary, delta: float) -> bool:
	var follower: GridFollower = _followers.get(player_id)
	if follower == null:
		follower = GridFollower.new()
		_followers[player_id] = follower
	var target: Vector2 = where.position
	var facing := str(where.facing)
	if facing != player.get_facing():
		player.set_facing(facing)
	if not follower.placed:
		follower.place(target)
		player.place_at(_tile_point(target))
		return false
	var offset := target - follower.position
	var distance := offset.length()
	if distance <= GridFollower.EPSILON:
		follower.position = target
		if player.is_sliding():
			player.show_motion(_tile_point(target), facing, false)
		return false
	if distance > GridFollower.SNAP_TILES:
		follower.place(target)
		player.place_at(_tile_point(target))
		return true
	var step := maxf(float(where.speed), 1.0) * GridFollower.CATCH_UP * maxf(delta, 0.0)
	var direction := offset / distance
	follower.position = target if step >= distance else follower.position + direction * step
	player.show_motion(_tile_point(follower.position), _facing_of(direction), true)
	return true


## Walks one player's sprite towards where = {position (in tiles), facing, speed (tiles a second)}.
func _move_player(player_id: int, player: PlayerView, where: Dictionary, delta: float) -> bool:
	var follower: GridFollower = _followers.get(player_id)
	if follower == null:
		follower = GridFollower.new()
		_followers[player_id] = follower
	var direction := follower.follow(where.position, float(where.speed), delta)
	var facing := str(where.facing)
	if facing != player.get_facing():
		player.set_facing(facing)
	var moving := direction != Vector2.ZERO
	var at := _tile_point(follower.position)
	if moving or player.is_sliding():
		player.show_motion(at, _facing_of(direction), moving)
	elif not player.position.is_equal_approx(at):
		# The follower jumped instead of walking, as it does to a target more than GridFollower.SNAP_TILES away:
		# put the sprite there too, or it would stay where it was drawn until the player next moved.
		player.place_at(at)
		return true
	return moving


## Draws you where the free movement prediction has you (#363): where = {position (in units), facing, moving, pushing}.
## Wall-push visual/audio polish (lean, dust, bump) is left to its dedicated follow-up issue. Returns true if you moved.
func _move_local_free(player: PlayerView, where: Dictionary) -> bool:
	var facing := str(where.facing)
	if facing != player.get_facing():
		player.set_facing(facing)
	var at := _units_point(where.position)
	var moving := not player.position.is_equal_approx(at)
	if moving or player.is_sliding():
		player.show_motion(at, facing, moving)
	return moving


## Puts you where the free movement prediction has you at once (#363): a spawn, a knockout, a ghost landing, a resume
## or a correction too long to draw.
func _place_local_free(player: PlayerView) -> void:
	var where := _free_predictor.update(_now_ms())
	player.set_facing(str(where.facing))
	player.place_at(_units_point(where.position))


## Puts a player on a tile at once: a spawn, a knockout, a ghost landing or a jump.
func _place(player_id: int, player: PlayerView, tile: Vector2i, facing: String) -> void:
	_place_at(player_id, player, Vector2(tile), facing)


## Puts a player at a point in tiles at once, as _place() does. With free movement the point can be between tiles.
func _place_at(player_id: int, player: PlayerView, position: Vector2, facing: String) -> void:
	var follower: GridFollower = _followers.get(player_id)
	if follower == null:
		follower = GridFollower.new()
		_followers[player_id] = follower
	follower.place(position)
	player.set_facing(facing)
	player.place_at(_tile_point(position))


## A point in tiles, where tile (x, y) is Vector2(x, y), in this node's pixels.
func _tile_point(point: Vector2) -> Vector2:
	var tile := Vector2i(floori(point.x + 0.0005), floori(point.y + 0.0005))
	var part := point - Vector2(tile)
	var centre := _map.tile_center(tile)
	if absf(part.x) < 0.0005 and absf(part.y) < 0.0005:
		return centre
	return centre + (_map.tile_center(tile + Vector2i.ONE) - centre) * part


## A position in free movement units (240 a tile, tile (x, y) centred on (x * 240, y * 240)) in this node's pixels.
func _units_point(units: Vector2) -> Vector2:
	return _tile_point(units / float(FreePredictor.UNITS_PER_TILE))


static func _facing_of(direction: Vector2) -> String:
	if absf(direction.x) > absf(direction.y):
		return "right" if direction.x > 0.0 else "left"
	return "down" if direction.y > 0.0 else "up"


func _now_ms() -> float:
	return clock_override_ms if clock_override_ms >= 0.0 else Time.get_ticks_usec() / 1000.0


func _local_can_pass_bombs() -> bool:
	return _local_hp > 0 and bool(_local_power_ups.get("bombPass", false))


func _remote_can_enter(tile: Vector2i, bomb_pass: bool) -> bool:
	return _map.is_floor_tile(tile) and (bomb_pass or not _bomb_cells.has(tile))


func _can_enter_tile(tile: Vector2i) -> bool:
	return _map.is_floor_tile(tile) and (_local_can_pass_bombs() or not _bomb_cells.has(tile))


## What blocks a tile for free movement, ignoring bombs (free_movement_sim.gd): "edge" outside the map, "hole" for a
## collapsed tile, "wall" for solid and breakable walls, "" for floor and power-ups.
func _blocker_at(x: int, y: int) -> String:
	var tile := Vector2i(x, y)
	if not _map.is_in_bounds(tile):
		return "edge"
	if _map.is_floor_tile(tile):
		return ""
	return "hole" if _map.tile_at(tile) == "~" else "wall"


func _terrain_at(tile: Vector2i) -> String:
	if _map.tile_at(tile) == "~":
		return "."
	return _map.terrain_at(tile)


func _refresh_bomb_cells(bombs: Variant) -> void:
	_bomb_cells.clear()
	if not (bombs is Array):
		return
	for entry: Variant in bombs:
		if not (entry is Dictionary):
			continue
		var raw_x: Variant = entry.get("x")
		var raw_y: Variant = entry.get("y")
		if _is_non_negative_int(raw_x) and _is_non_negative_int(raw_y):
			var cell := Vector2i(int(raw_x), int(raw_y))
			if _map.is_in_bounds(cell):
				_bomb_cells[cell] = true


func _update_match_status(snapshot: Dictionary, local_state: Dictionary) -> void:
	var ghost_state: Dictionary = _ghost_states.get(_local_player_id, {})
	if not local_state.is_empty() and _knockout_cause.is_empty():
		var knockout: Dictionary = local_state.get("knockout", {})
		var attacker_id := int(knockout.get("ownerPlayerId", 0))
		if knockout.get("cause") == "bomb" and attacker_id > 0 and attacker_id != _local_player_id:
			_knockout_attacker_id = attacker_id
		_knockout_cause = "Your connection dropped." if ghost_state.get("disconnected") == true else _describe_knockout(knockout, local_state)
		_input_handler.stop()
		_results.show_knockout(_knockout_cause)

	if _match_finished:
		return
	var result: Variant = snapshot.get("result")
	if result is Dictionary:
		_local_ghost_mode = str(ghost_state.get("mode", ""))
		_show_match_result(snapshot, result, ghost_state.get("wasGhost") == true)
		return
	_apply_local_ghost_state(ghost_state, int(snapshot.get("elapsedMs", -1)))


func _apply_local_ghost_state(ghost_state: Dictionary, elapsed_ms: int) -> void:
	var mode := str(ghost_state.get("mode", ""))
	var was_ghost: bool = ghost_state.get("wasGhost") == true
	var mode_changed := mode != _local_ghost_mode
	# At the deadline, the spectator keeps their target and loses Return.
	var can_return := mode == "spectating" and elapsed_ms >= 0 and _ghost_ends_at_ms >= 0 and not _ghost_cutoff_reached
	# A player can lose the ghost option without ever becoming a ghost. Keep
	# the reason on later spectator snapshots after the buttons are gone.
	var had_ghost_option := was_ghost or _local_ghost_mode == "choosing" or _can_return_as_ghost
	var ghost_play_ended := mode == "spectating" and _ghost_cutoff_reached and (
		had_ghost_option or _showing_ghost_end_notice
	)
	if mode_changed or can_return != _can_return_as_ghost or ghost_play_ended != _showing_ghost_end_notice:
		_results.set_ghost_mode(mode, can_return, ghost_play_ended)
	_can_return_as_ghost = can_return
	_showing_ghost_end_notice = ghost_play_ended
	var remaining_ghost_ms := -1
	if elapsed_ms >= 0 and _ghost_ends_at_ms >= 0 and not _ghost_cutoff_reached:
		remaining_ghost_ms = _ghost_ends_at_ms - elapsed_ms
	_results.update_ghost_cutoff(remaining_ghost_ms)

	if mode_changed:
		_local_ghost_mode = mode
		if mode != "spectating":
			_clear_spectator_focus()
		if mode == "ghost" and not _match_menu.is_open():
			# Possession and reconnect restore control only after server confirmation.
			# Require fresh input so held movement can't carry into the ghost.
			_input_handler.start(false)
		else:
			_input_handler.stop()
	if mode == "ghost":
		var last_bomb_ms := int(ghost_state.get("lastBombAtMs", -1))
		var remaining_ms := 0
		if last_bomb_ms >= 0 and elapsed_ms >= 0:
			remaining_ms = maxi(0, _ghost_bomb_cooldown_ms - maxi(0, elapsed_ms - last_bomb_ms))
		_results.set_ghost_cooldown(remaining_ms, _ghost_bomb_cooldown_ms)


func _show_match_result(snapshot: Dictionary, result: Dictionary, was_ghost: bool) -> void:
	var reason := str(result.get("reason", ""))
	var rank := int(snapshot.get("squadRank", 0))
	var heading := "Draw"
	var outcome := "draw"
	var winner: Variant = result.get("winnerSquadId")
	var winning_squad := int(winner) if winner != null else 0
	var local_squad: int = _squad_ids.get(_local_player_id, 0)
	if winner != null:
		var local_won := winning_squad == local_squad
		heading = "Your squad wins" if local_won else "Another squad wins"
		outcome = "win" if local_won else "loss"
	elif reason == "time_limit":
		outcome = "placement"
		heading = "Match complete"
		if rank == 1:
			heading = "First place"
		elif rank > 1:
			heading = "Squad rank #%d" % rank

	# Mark the match finished before closing the menu so its close handler
	# cannot restart movement or ghost controls.
	_match_finished = true
	for player: PlayerView in _player_views.values():
		player.set_head_arrow_enabled(false)
	_clear_spectator_focus()
	_can_return_as_ghost = false
	_showing_ghost_end_notice = false
	_markers_dirty = true
	_overlaps_dirty = true
	_cancel_start_countdown()
	_input_handler.stop()
	_match_menu.close()
	_play_sfx(&"stop_music")
	_collapse_player_cue.clear()
	_was_in_collapse_danger = false
	_match_status.text = ""
	var members_by_squad := _result_squad_members()
	var local_members: Array = members_by_squad.get(local_squad, [])
	var standings_rows := _build_standings_rows(snapshot.get("standings", []), members_by_squad, local_squad, winning_squad)
	if outcome == "placement":
		standings_rows = _order_shared_leaders(standings_rows)
	var cause := _knockout_cause
	if was_ghost and not cause.is_empty():
		cause = "Before becoming a ghost\n" + cause
	_results.show_result(
		heading,
		rank,
		cause,
		_describe_result_reason(reason),
		local_members,
		standings_rows,
		_combat_stats,
		{
			"dealt": _combat_report_rows(_combat_stats.get("targets", [])),
			"taken": _combat_report_rows(_combat_stats.get("sources", [])),
		},
		_characters.get(_local_player_id, ""),
		outcome
	)


func _combat_report_rows(entries: Array) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for entry: Dictionary in entries:
		var player_id := int(entry.playerId)
		rows.append({
			"player_id": player_id,
			"display_name": _display_names.get(player_id, "Player %d" % player_id),
			"character": _characters.get(player_id, ""),
			"damage": entry.damage,
			"killed": entry.killed,
		})
	return rows


func _update_warning_cues(warning: Variant, final_stage_started: bool, collapsed_tiles: int = 0) -> void:
	if _match_finished:
		return
	var warning_inset := int(warning.get("nextInset", 0)) if warning is Dictionary else 0
	var collapse_warning_started := warning_inset > 0 and warning_inset != _last_warning_inset
	if final_stage_started or collapse_warning_started:
		_play_sfx(&"play_warning")
	if collapse_warning_started:
		_collapse_crack_stage_played = 0
		_collapse_last_tick_second = 4
		_was_in_collapse_danger = false
		_escape_route_cache_key = ""
		_last_cue_ref_tile = _collapse_audio_reference_tile()
		_last_cue_warning_inset = warning_inset
		var dist := _distance_to_collapse_warning()
		_last_warning_distance_tiles = dist
		_play_sfx(&"play_collapse_rumble", [_collapse_attenuation_db(dist)])
	elif warning_inset == 0:
		_was_in_collapse_danger = false
		_collapse_crack_stage_played = 0
		_collapse_last_tick_second = 4
	if collapsed_tiles > 0:
		_play_sfx(&"play_collapse_fall", [_collapse_attenuation_db(_last_warning_distance_tiles)])
	_last_warning_inset = warning_inset


func _update_zone_unlock_cues(elapsed_ms: int) -> void:
	if _map_overlay != null:
		_map_overlay.show_zone_unlock_status(elapsed_ms)
	var barriers := _map.get_zone_barriers()
	if barriers == null or _match_finished or elapsed_ms < 0:
		return
	var warn := barriers.get_active_warning(elapsed_ms)
	if not warn.is_empty():
		var open_ms: int = warn.open_ms
		if open_ms != _last_zone_warn_open_ms:
			_last_zone_warn_open_ms = open_ms
			_play_sfx(&"play_warning")
	var opened := barriers.get_recent_unlock(elapsed_ms, 500)
	if not opened.is_empty():
		var open_ms: int = opened.open_ms
		if open_ms != _last_zone_opened_ms:
			_last_zone_opened_ms = open_ms
			_play_sfx(&"play_countdown_go")


func _update_collapse_personal_cue() -> void:
	if _collapse_player_cue == null:
		return
	if _match_finished or _match_id.is_empty() or not _map.is_collapse_warning_active():
		_collapse_player_cue.clear()
		_was_in_collapse_danger = false
		if _match_status != null:
			_match_status.text = ""
		return
	var warning_view := _map.get_collapse_warning_view()
	var watching := _results != null and _results.is_spectating()
	var me: PlayerView = _player_views.get(_local_player_id)
	var alive_local := me != null and not me.is_knocked_out() and not watching
	var ref_tile := _collapse_audio_reference_tile()
	if ref_tile != _last_cue_ref_tile or _last_cue_warning_inset != _last_warning_inset:
		_last_cue_ref_tile = ref_tile
		_last_cue_warning_inset = _last_warning_inset
		_last_warning_distance_tiles = warning_view.distance_to_warning_band(ref_tile)
	var dist := _last_warning_distance_tiles

	var in_danger := false
	var route: Dictionary = {}
	if alive_local:
		# Use the player sprite's live position consistently across both _process() and
		# apply_snapshot() so the cue, status banner and safe chime never flip-flop mid-slide.
		var cue_pos := me.global_position
		var local_tile := _map.tile_at_position(_map.to_local(cue_pos))
		if not _map.is_in_bounds(local_tile) and _map.is_in_bounds(_local_server_tile):
			local_tile = _local_server_tile
			cue_pos = _map.to_global(_map.tile_center(local_tile))
		in_danger = warning_view.is_tile_warning(local_tile)
		if in_danger:
			route = _cached_escape_route(local_tile, warning_view)
			_collapse_player_cue.update_cue(true, cue_pos, warning_view.get_remaining_seconds(), route)
			var status := int(route.get("status", CollapseWarningView.EscapeStatus.CLEAR))
			if status == CollapseWarningView.EscapeStatus.BLOCKED_CRATE:
				_match_status.text = "Your tile is collapsing! Blast a crate to escape!"
			elif status == CollapseWarningView.EscapeStatus.TRAPPED:
				_match_status.text = "Your tile is collapsing! No clear exit!"
			else:
				_match_status.text = "Your tile is collapsing! Move inward!"
		else:
			_collapse_player_cue.clear()
			_match_status.text = "Outer tiles collapsing"
			if _was_in_collapse_danger and warning_view.is_tile_safe_after_wave(local_tile):
				_play_sfx(&"play_collapse_safe")
		_was_in_collapse_danger = in_danger
	else:
		_collapse_player_cue.clear()
		_was_in_collapse_danger = false
		_match_status.text = "Outer tiles collapsing"

	# Staged crack snaps and final 3-2-1 pips during the 5-second warning.
	var progress := warning_view.get_progress()
	while _collapse_crack_stage_played < COLLAPSE_CRACK_THRESHOLDS.size() and progress >= COLLAPSE_CRACK_THRESHOLDS[_collapse_crack_stage_played]:
		if dist <= CollapseWarningView.AUDIO_SCAN_MAX_RADIUS:
			var pitch := 0.92 + float(_collapse_crack_stage_played) * 0.12
			_play_sfx(&"play_collapse_crack", [_collapse_attenuation_db(dist), pitch])
		_collapse_crack_stage_played += 1

	var remaining_sec := warning_view.get_remaining_seconds()
	if progress > 0.0 and remaining_sec > 0.0 and remaining_sec <= 3.0:
		var sec_bucket := clampi(ceili(remaining_sec), 1, 3)
		if sec_bucket < _collapse_last_tick_second:
			_collapse_last_tick_second = sec_bucket
			if in_danger:
				_play_sfx(&"play_collapse_tick", [sec_bucket, 0.0])
			elif dist <= 3:
				_play_sfx(&"play_collapse_tick", [sec_bucket, -8.0])


func _on_map_tiles_changed(_tiles: Array[Vector2i]) -> void:
	_escape_hazard_version += 1
	_last_cue_warning_inset = -1


func _cached_escape_route(local_tile: Vector2i, warning_view: CollapseWarningView) -> Dictionary:
	var key := "%d,%d:%d" % [local_tile.x, local_tile.y, _escape_hazard_version]
	if key == _escape_route_cache_key and not _escape_route_cache.is_empty():
		return _escape_route_cache
	var hazards: Dictionary = {}
	for cell: Vector2i in _bomb_hazard_cells:
		hazards[cell] = true
	for cell: Vector2i in _explosion_hazard_cells:
		hazards[cell] = true
	_escape_route_cache = warning_view.find_escape_route(local_tile, hazards)
	_escape_route_cache_key = key
	return _escape_route_cache


func _collapse_audio_reference_tile() -> Vector2i:
	var target_id := _spectator_target_id if (_results != null and _results.is_spectating() and _spectator_target_id > 0) else _local_player_id
	var player: PlayerView = _player_views.get(target_id)
	if player != null:
		return _map.tile_at_position(_map.to_local(player.global_position))
	return _map.tile_at_position(_map.to_local(_camera.global_position))


func _distance_to_collapse_warning() -> int:
	if not _map.is_collapse_warning_active():
		return CollapseWarningView.AUDIO_SCAN_MAX_RADIUS + 1
	return _map.get_collapse_warning_view().distance_to_warning_band(_collapse_audio_reference_tile())


static func _collapse_attenuation_db(tile_distance: int) -> float:
	if tile_distance <= 0:
		return 0.0
	if tile_distance <= 3:
		return -3.0
	if tile_distance <= 8:
		return -8.0
	if tile_distance <= CollapseWarningView.AUDIO_SCAN_MAX_RADIUS:
		return -14.0
	return -18.0


func _result_squad_members() -> Dictionary[int, Array]:
	var groups: Dictionary[int, Array] = {}
	for player_id: int in _display_names:
		var squad_id: int = _squad_ids.get(player_id, 0)
		if squad_id == 0:
			continue
		var is_self := player_id == _local_player_id
		var member := {
			"player_id": player_id,
			"display_name": _display_names[player_id],
			"character": _characters.get(player_id, ""),
			"is_self": is_self,
		}
		var members: Array = groups.get_or_add(squad_id, [])
		if is_self:
			members.push_front(member)
		else:
			members.append(member)
	return groups


func _build_standings_rows(
		raw_standings: Variant, members_by_squad: Dictionary[int, Array], local_squad: int, winning_squad: int
) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if not (raw_standings is Array):
		return rows
	for entry: Variant in raw_standings:
		if not (entry is Dictionary):
			continue
		var squad_id := int(entry.get("squadId", 0))
		var entry_rank := int(entry.get("rank", 0))
		if squad_id <= 0 or entry_rank <= 0:
			continue
		rows.append({
			"squad_id": squad_id,
			"rank": entry_rank,
			"is_local": squad_id == local_squad,
			"is_winner": squad_id == winning_squad,
			"members": members_by_squad.get(squad_id, []),
		})
	return rows


## A timed draw keeps the server's shared rank. Only the order and numbers
## shown within that group are personalized for this results screen.
func _order_shared_leaders(rows: Array[Dictionary]) -> Array[Dictionary]:
	var leaders: Array[Dictionary] = []
	var remaining: Array[Dictionary] = []
	for row: Dictionary in rows:
		if row.rank == 1:
			leaders.append(row)
		else:
			remaining.append(row)
	if leaders.size() < 2:
		return rows
	for row: Dictionary in leaders:
		var ordered: Array = row.members.duplicate()
		ordered.sort_custom(_compare_result_members)
		var names := PackedStringArray()
		for member: Dictionary in ordered:
			names.append(member.display_name)
		row["sort_name"] = "\n".join(names).to_lower()
		if not row.is_local:
			row["members"] = ordered
	leaders.sort_custom(_compare_shared_leaders)
	for index in leaders.size():
		leaders[index]["display_place"] = index + 1
	leaders.append_array(remaining)
	return leaders


## Names and skins are sorted as one record. A player ID breaks ties between identical names.
func _compare_result_members(left: Dictionary, right: Dictionary) -> bool:
	var order: int = left.display_name.nocasecmp_to(right.display_name)
	return order < 0 if order != 0 else left.player_id < right.player_id


func _compare_shared_leaders(left: Dictionary, right: Dictionary) -> bool:
	if left.is_local != right.is_local:
		return left.is_local
	if left.sort_name != right.sort_name:
		if str(left.sort_name).is_empty() or str(right.sort_name).is_empty():
			return not str(left.sort_name).is_empty()
		return left.sort_name < right.sort_name
	return left.squad_id < right.squad_id


func _describe_result_reason(reason: String) -> String:
	match reason:
		"last_squad":
			return "Last squad standing."
		"time_limit":
			return "Time limit reached."
		"all_eliminated":
			return "All squads eliminated."
	return ""


func _describe_knockout(knockout: Dictionary, local_state: Dictionary = {}) -> String:
	match knockout.get("cause"):
		"collapse":
			if local_state.has("x") and local_state.has("y"):
				var tile := Vector2i(int(local_state.x), int(local_state.y))
				if _terrain_at(tile) == "v":
					return "You were caught in a volcanic vent eruption."
			return "The ground collapsed beneath you."
		"bomb":
			var attacker_id := int(knockout.get("ownerPlayerId", 0))
			if attacker_id == _local_player_id:
				return "You knocked yourself out with a bomb."
			var display_name: String = _display_names.get(attacker_id, "")
			if not display_name.is_empty():
				return "%s knocked you out with a bomb." % display_name
			return "You were hit by a bomb."
	return "You ran out of hearts."


## Replaces the visible bombs for the active match (#105).
## Each entry expects {bombId, x, y, fuseRemainingMs} plus optional fuseDurationMs and blastCells or blastRange.
func apply_bombs(bombs: Variant, spawned_audible_bomb: bool = false) -> void:
	if not is_inside_tree() or not is_node_ready() or _match_id.is_empty():
		return
	if not (bombs is Array):
		push_warning("MatchView.apply_bombs() ignored non-array bombs value.")
		return

	var tile_size := float(_map.tile_size().y)
	# Not _camera.zoom, which a knockout's camera punch changes for a moment.
	var camera_zoom := _camera_zoom()
	var audible_rect := _audible_rect()
	var present_bombs: Dictionary[int, bool] = {}
	var next_bomb_hazards: Dictionary[Vector2i, bool] = {}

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
		for blast_cell in blast_cells:
			next_bomb_hazards[blast_cell] = true

		present_bombs[bomb_id] = true
		var bomb: BombView = _bomb_views.get(bomb_id)
		if bomb == null:
			bomb = BOMB_SCENE.instantiate() as BombView
			_bombs.add_child(bomb)
			bomb.position = _map.tile_center(cell)
			var initial_duration := fuse_duration_ms if fuse_duration_ms > 0.0 else fuse_remaining_ms
			bomb.configure(cell, fuse_remaining_ms, initial_duration, blast_cells, tile_size, camera_zoom)
			_bomb_views[bomb_id] = bomb
			if audible_rect.has_point(_map.to_global(bomb.position)):
				spawned_audible_bomb = true
		elif bomb.get_cell() != cell:
			var from_pos := bomb.position + bomb.get_visual_offset()
			var from_cell := bomb.get_cell()
			var next_pos := _map.tile_center(cell)
			bomb.position = next_pos
			var next_duration := fuse_duration_ms if fuse_duration_ms > 0.0 else fuse_remaining_ms
			bomb.configure(cell, fuse_remaining_ms, next_duration, blast_cells, tile_size, camera_zoom)
			var steps := absi(cell.x - from_cell.x) + absi(cell.y - from_cell.y)
			bomb.animate_move(from_pos - next_pos, steps)
		else:
			bomb.update_state(fuse_remaining_ms, blast_cells, fuse_duration_ms)

	for bomb_id: int in _bomb_views.keys():
		if not present_bombs.has(bomb_id):
			var bomb := _bomb_views[bomb_id]
			_bombs.remove_child(bomb)
			bomb.queue_free()
			_bomb_views.erase(bomb_id)

	if _bomb_hazard_cells != next_bomb_hazards:
		_escape_hazard_version += 1
		_bomb_hazard_cells = next_bomb_hazards
	if spawned_audible_bomb:
		_play_sfx(&"play_bomb_place")


## Replaces the visible explosions for the active match (#105).
## Each entry expects {explosionId} plus cells (or blastCells), or {x, y, blastRange}, and optional remainingMs/durationMs.
func apply_explosions(explosions: Variant, spawned_audible_explosion: bool = false) -> void:
	if not is_inside_tree() or not is_node_ready() or _match_id.is_empty():
		return
	if not (explosions is Array):
		push_warning("MatchView.apply_explosions() ignored non-array explosions value.")
		return

	var tile_size := float(_map.tile_size().y)
	var audible_rect := _audible_rect()
	var present_explosions: Dictionary[int, bool] = {}
	var next_explosion_hazards: Dictionary[Vector2i, bool] = {}

	for entry: Variant in explosions:
		if not (entry is Dictionary):
			continue
		var raw_id: Variant = entry.get("explosionId")
		if not _is_positive_int(raw_id):
			continue

		var blast_cells := _resolve_explosion_cells(entry)
		if blast_cells.is_empty():
			continue
		for blast_cell in blast_cells:
			next_explosion_hazards[blast_cell] = true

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
			if not spawned_audible_explosion and _any_cell_in_rect(blast_cells, audible_rect):
				spawned_audible_explosion = true
		else:
			explosion.position = _map.tile_center(origin_cell)
			explosion.update_state(origin_cell, blast_cells, remaining_ms, duration_ms)

	for explosion_id: int in _explosion_views.keys():
		if not present_explosions.has(explosion_id):
			var explosion := _explosion_views[explosion_id]
			_explosions.remove_child(explosion)
			explosion.queue_free()
			_explosion_views.erase(explosion_id)

	if _explosion_hazard_cells != next_explosion_hazards:
		_escape_hazard_version += 1
		_explosion_hazard_cells = next_explosion_hazards
	if spawned_audible_explosion:
		_play_sfx(&"play_bomb_explode")


func _clear_bombs() -> void:
	for bomb: BombView in _bomb_views.values():
		_bombs.remove_child(bomb)
		bomb.queue_free()
	_bomb_views.clear()
	_bomb_hazard_cells.clear()
	for bomb: BombView in _predicted_bomb_views.values():
		_bombs.remove_child(bomb)
		bomb.queue_free()
	_predicted_bomb_views.clear()


## Free movement (#363): a predicted bomb that a snapshot confirmed becomes that real bomb, so the same view stays on
## screen and apply_bombs() updates it instead of drawing a second one.
func _adopt_confirmed_bombs() -> void:
	var confirmed := _free_predictor.take_confirmed_bombs()
	for seq: int in confirmed:
		var view: BombView = _predicted_bomb_views.get(seq)
		if view == null:
			continue
		_predicted_bomb_views.erase(seq)
		var bomb_id := confirmed[seq]
		if _bomb_views.has(bomb_id):
			_bombs.remove_child(view)
			view.queue_free()
		else:
			_bomb_views[bomb_id] = view


## Free movement (#363): shows each bomb you pressed Space for and the server has not confirmed yet, on the tile the
## prediction says it will use, and removes those the prediction no longer has.
func _sync_predicted_bombs() -> void:
	var predicted := _free_predictor.predicted_bombs()
	if predicted.is_empty() and _predicted_bomb_views.is_empty():
		return
	for seq: int in _predicted_bomb_views.keys():
		if not predicted.has(seq):
			var stale := _predicted_bomb_views[seq]
			_bombs.remove_child(stale)
			stale.queue_free()
			_predicted_bomb_views.erase(seq)
	var tile_size := float(_map.tile_size().y)
	for seq: int in predicted:
		var cell: Vector2i = predicted[seq].cell
		var view: BombView = _predicted_bomb_views.get(seq)
		if view != null and view.get_cell() == cell:
			continue
		var fuse_ms := PREDICTED_FAST_FUSE_MS if bool(_local_power_ups.get("fastFuse", false)) else PREDICTED_FUSE_MS
		var fuse_duration_ms := fuse_ms
		var blast_cells := _map.compute_blast_cells(cell, int(_local_power_ups.get("range", 1)),
			bool(_local_power_ups.get("pierce", false)))
		if view == null:
			view = BOMB_SCENE.instantiate() as BombView
			_bombs.add_child(view)
			_predicted_bomb_views[seq] = view
			if _audible_rect().has_point(_map.to_global(_map.tile_center(cell))):
				_play_sfx(&"play_bomb_place")
		else:
			fuse_ms = view.get_fuse_remaining_ms()
			fuse_duration_ms = view.get_fuse_duration_ms()
		view.position = _map.tile_center(cell)
		view.configure(cell, fuse_ms, fuse_duration_ms, blast_cells, tile_size, _camera_zoom())


func _is_predicted_bomb_cell(cell: Vector2i) -> bool:
	for view: BombView in _predicted_bomb_views.values():
		if view.get_cell() == cell:
			return true
	return false


func _clear_explosions() -> void:
	for explosion: ExplosionView in _explosion_views.values():
		_explosions.remove_child(explosion)
		explosion.queue_free()
	_explosion_views.clear()
	_explosion_hazard_cells.clear()


func _audible_rect() -> Rect2:
	var zoom := _camera.zoom
	if zoom.x <= 0.0 or zoom.y <= 0.0:
		zoom = Vector2.ONE
	var view := get_viewport_rect().size / zoom
	var me: PlayerView = _player_views.get(_local_player_id)
	var center := _camera.get_screen_center_position() if _camera_player_id != 0 else (
		me.global_position if me != null else _camera.global_position
	)
	var margin := AUDIO_MARGIN_TILES * float(_map.tile_size().y)
	return Rect2(center - view / 2.0, view).grow(margin)


func _any_cell_in_rect(cells: Array[Vector2i], rect: Rect2) -> bool:
	for cell in cells:
		if rect.has_point(_map.to_global(_map.tile_center(cell))):
			return true
	return false


func _play_sfx(method_name: StringName, args: Array = []) -> void:
	if Engine.is_editor_hint():
		return
	var sfx := get_node_or_null("/root/SoundEffects")
	if sfx != null and sfx.has_method(method_name):
		if args.is_empty():
			sfx.call(method_name)
		else:
			sfx.callv(method_name, args)


func _resolve_bomb_blast_cells(entry: Dictionary, cell: Vector2i) -> Array[Vector2i]:
	if entry.has("blastCells") and entry.get("blastCells") is Array:
		var parsed := _read_cells(entry.get("blastCells"))
		if not parsed.is_empty():
			return parsed
	if _is_non_negative_int(entry.get("blastRange")):
		return _map.compute_blast_cells(cell, int(entry.get("blastRange")), entry.get("pierce") == true)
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


## Updates stealth tint and rival visibility for living players standing on intact cover ("g") tiles (#289).
## Friendly players (self and squad) stay visible with a stealth tint; rivals are hidden unless within
## COVER_REVEAL_DISTANCE Manhattan tiles of a living squadmate, an active squad ghost, or the spectated target.
func _update_cover_visibility(bounds: Rect2) -> Array[int]:
	var visible_ids: Array[int] = []
	var tiles_by_id: Dictionary[int, Vector2i] = {}
	var observer_tiles: Array[Vector2i] = []
	for player_id: int in _player_views:
		var player := _player_views[player_id]
		if bounds.has_point(player.position):
			visible_ids.append(player_id)
		else:
			if _markers_dirty and player.is_knocked_out() and not player.is_ghost_gone():
				player.set_hidden_in_cover(false)
				player.visible = player.is_ghost() or (not _final_warning_started and not _match_finished
						and not _map.is_collapsed_at(player.position))
			# A spotter just outside the viewport can still reveal someone at its edge.
			if player_id != _local_player_id and player_id != _spectator_target_id and player_id not in _squadmate_ids:
				continue
		var tile := _map.tile_at_position(player.position)
		tiles_by_id[player_id] = tile
		var side := _side_of(player_id)
		var is_friendly_spotter := side in [ArtStyle.Side.SELF, ArtStyle.Side.SQUAD] \
				and (not player.is_knocked_out() or player.is_ghost())
		var is_spectated_spotter := _results != null and _results.is_spectating() \
				and player_id == _spectator_target_id and not player.is_knocked_out()
		if is_friendly_spotter or is_spectated_spotter:
			observer_tiles.append(tile)

	for player_id in visible_ids:
		var player := _player_views[player_id]
		if player.is_knocked_out():
			player.set_in_cover(false)
			player.set_hidden_in_cover(false)
			continue
		var tile: Vector2i = tiles_by_id[player_id]
		if _terrain_at(tile) != "g":
			player.set_in_cover(false)
			player.set_hidden_in_cover(false)
			continue
		var side := _side_of(player_id)
		if side in [ArtStyle.Side.SELF, ArtStyle.Side.SQUAD]:
			player.set_in_cover(true)
			player.set_hidden_in_cover(false)
			continue
		if _match_finished:
			player.set_in_cover(false)
			player.set_hidden_in_cover(false)
			continue
		var revealed := false
		for obs: Vector2i in observer_tiles:
			if absi(tile.x - obs.x) + absi(tile.y - obs.y) <= COVER_REVEAL_DISTANCE:
				revealed = true
				break
		player.set_in_cover(false)
		player.set_hidden_in_cover(not revealed)
	return visible_ids


## Where players stand on the same spot, shows only the one with the highest priority and puts the overlap
## badge there (#180). Players are grouped by where they are on screen, not by their tile in the snapshot:
## a player sliding onto someone's tile stays visible until they get there, and players walking together
## keep their badge with them.
func _update_overlaps() -> void:
	_last_overlap_rect = visible_world_rect()
	var visible_ids := _update_cover_visibility(_last_overlap_rect.grow(float(_map.tile_size().y) * 2.0))
	_overlaps_dirty = false
	_markers_dirty = false
	var players_by_spot: Dictionary[Vector2, Array] = {}
	var spots: Array[Vector2] = []
	var clear_knockouts := _final_warning_started or _match_finished
	for player_id in visible_ids:
		var player := _player_views[player_id]
		if player.is_hidden_in_cover():
			player.visible = false
			continue
		# A riding Mushy always shows, on top of its host: it shares the host's spot but is not hidden by it (#430).
		if player.get_skill_state() == "riding" and not player.is_knocked_out():
			player.visible = true
			continue
		# PlayerView handles a former ghost's fade and visibility.
		if player.is_ghost_gone():
			continue
		var spot := player.position
		if player.is_knocked_out():
			# Keep a grey marker only on standing ground before the final warning or result.
			# Active ghosts still use their own visibility rules.
			player.visible = player.is_ghost() or (not clear_knockouts and not _map.is_collapsed_at(spot))
			if player.visible:
				spots.append(spot)
			continue
		spots.append(spot)
		var occupant_ids: Array = players_by_spot.get(spot, [])
		occupant_ids.append(player_id)
		players_by_spot[spot] = occupant_ids

	var badges: Array[Dictionary] = []
	for spot: Vector2 in players_by_spot.keys():
		var occupant_ids: Array = players_by_spot[spot]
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
			player.visible = slot == 0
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
					"facing": player.get_facing(),
					# A hidden player who was hit blinks on their marker instead (#104).
					"dimmed": player.is_dimmed(),
				})

		if count > 1:
			badges.append({
				"position": spot,
				"self": self_count,
				"squad": squad_count,
				"other": other_count,
				"orbiters": orbiters,
			})

	_overlap_badges.set_badges(badges)

	_map.fade_overhangs(spots)


func _compare_tile_players(a: int, b: int) -> bool:
	# If sprites overlap, the spectator's marker must point to the one on top.
	if (a == _spectator_target_id) != (b == _spectator_target_id) and _results != null and _results.is_spectating():
		return a == _spectator_target_id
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


## Returns playerId -> character name for members whose optional character is a non-empty string (#236).
## The roster is already checked by _read_roster(). PlayerView decides whether it knows the name.
func _read_characters(roster: Variant) -> Dictionary[int, String]:
	var characters: Dictionary[int, String] = {}
	for member: Dictionary in roster:
		var character: Variant = member.get("character")
		if character is String and not character.is_empty():
			characters[int(member.playerId)] = character
	return characters


## Stops the camera at the edges of the board. On an axis where the board is smaller than the screen,
## the camera stays on the middle of the board instead.
func _set_camera_limits() -> void:
	var board := _map.board_rect()
	var area := Rect2(_map.to_global(board.position), board.size).grow(CAMERA_EDGE_TILES * float(_map.tile_size().y))
	var view := get_viewport_rect().size / _camera.zoom
	if area.size.x < view.x:
		area = Rect2(area.get_center().x - view.x / 2.0, area.position.y, view.x, area.size.y)
	if area.size.y < view.y:
		area = Rect2(area.position.x, area.get_center().y - view.y / 2.0, area.size.x, view.y)
	_camera.limit_left = floori(area.position.x)
	_camera.limit_top = floori(area.position.y)
	_camera.limit_right = ceili(area.end.x)
	_camera.limit_bottom = ceili(area.end.y)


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
