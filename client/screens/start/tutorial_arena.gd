@tool
class_name TutorialArena
extends Control
## Playable 11×7 pixel-art mini-arena for the first-time tutorial (#432).
## Runs entirely locally with the real match sprites so new players practice moving, placing bombs,
## kicking bombs, picking up power-ups (including Remote Detonator + E), escaping the shrinking zone,
## and playing as a ghost before entering a live room.
## Marked @tool so tutorial_panel.tscn shows Chapter 1 standing still in the Godot editor.

signal step_completed(step_index: int)
signal status_changed(message: String)

const MapView = preload("res://match/map/map.gd")
const CollapseWarning = preload("res://match/map/collapse_warning.gd")
const ExplosionArt = preload("res://match/bomb/explosion.gd")
const ArtStyle = preload("res://match/art_style.gd")
const UiArt = preload("res://screens/ui/ui_art.gd")
const BOMB_TEX := preload("res://assets/bomb/bomb.png")
const FALLBACK_PLAYER_TEX := preload("res://assets/player/player_local.png")
const RIVAL_TEX := preload("res://assets/player/player_remote.png")

const COLS := 11
const ROWS := 7
const CELL := 68.0
const FRAME := 96.0
const STEP_COUNT := 6

const LIVING_SPEED := 5.6
const GHOST_SPEED := 4.48
const SLIDE_SPEED := 10.5
const BOMB_FUSE_SEC := 2.0
const KICK_PRACTICE_FUSE_SEC := 8.0
const KICKED_FUSE_SEC := 1.1
const BLAST_DURATION_SEC := 0.55
const COLLAPSE_WARNING_SEC := CollapseWarning.WARNING_DURATION_SEC
const COLLAPSE_AFTER_SAFE_SEC := 0.75
const GHOST_COOLDOWN_SEC := 3.5

const STEP_MOVE := 0
const STEP_BOMB := 1
const STEP_KICK := 2
const STEP_REMOTE := 3
const STEP_COLLAPSE := 4
const STEP_GHOST := 5

@export_range(0, 5) var step_index := 0:
	set(value):
		step_index = clampi(value, 0, STEP_COUNT - 1)
		_setup_step(step_index)
		queue_redraw()

var _character_tex: Texture2D = FALLBACK_PLAYER_TEX
var _tiles: PackedStringArray = PackedStringArray()
var _power_ups: Dictionary[Vector2i, String] = {}
var _bombs: Array[Dictionary] = []
var _explosions: Array[Dictionary] = []
var _floating_words: Array[Dictionary] = []

var _player_pos := Vector2(2.0, 3.0)
var _player_facing := "right"
var _player_walk_time := 0.0
var _player_moving := false
var _player_blink_time := 0.0
var _is_ghost := false
var _ghost_cooldown := 0.0
var _has_kick := false
var _has_remote := false
var _bomb_range := 2
var _max_bombs := 1
var _overlapped_bombs: Dictionary[int, bool] = {}
var _next_bomb_id := 1

var _beacon_tile := Vector2i(-1, -1)
var _rival_alive := false
var _rival_tile := Vector2i(-1, -1)
var _rival_ko_timer := 0.0
var _kicked_a_bomb := false
var _remote_detonated := false
var _crate_broken := false

var _warning_tiles: Dictionary[Vector2i, bool] = {}
var _warning_timer := 0.0
var _collapse_done := false
var _safe_zone_reached := false

var _completed := false
var _anim_time := 0.0
var _held_dirs: Array[String] = []
var _crack_textures_early: Array[ImageTexture] = []
var _crack_textures_deep: Array[ImageTexture] = []


func _init() -> void:
	custom_minimum_size = Vector2(COLS * CELL, ROWS * CELL)
	mouse_filter = MOUSE_FILTER_IGNORE
	_setup_step(0)


func _ready() -> void:
	_setup_step(step_index)
	set_process(not Engine.is_editor_hint() and is_visible_in_tree())
	if not Engine.is_editor_hint():
		visibility_changed.connect(_on_visibility_changed)


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		_held_dirs.clear()
	set_process(not Engine.is_editor_hint() and is_visible_in_tree())


func set_character(character: String) -> void:
	if character.is_empty():
		_character_tex = FALLBACK_PLAYER_TEX
	else:
		var path := "res://assets/player/characters/%s.png" % character
		var loaded := load(path) as Texture2D if ResourceLoader.exists(path) else null
		_character_tex = loaded if loaded != null else FALLBACK_PLAYER_TEX
	queue_redraw()


func start_step(index: int) -> void:
	step_index = index
	_held_dirs.clear()
	set_process(not Engine.is_editor_hint() and is_visible_in_tree())


func is_step_completed() -> bool:
	return _completed


func clear_input() -> void:
	_held_dirs.clear()


## Handles keyboard movement, bomb placement and remote detonation while the tutorial is active.
func handle_key_event(event: InputEvent) -> bool:
	var key := event as InputEventKey
	if key == null or key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return false
	var dir := _direction_for_key(key)
	if not dir.is_empty():
		if key.pressed:
			if not _held_dirs.has(dir):
				_held_dirs.append(dir)
		else:
			_held_dirs.erase(dir)
		return true
	if not key.pressed or key.echo:
		return false
	if key.is_action("place_bomb") or key.physical_keycode == KEY_SPACE or key.keycode == KEY_SPACE:
		try_place_bomb()
		return true
	if key.physical_keycode == KEY_E or key.keycode == KEY_E:
		try_detonate_remote()
		return true
	return false


func set_move_direction(dir: String) -> void:
	_held_dirs.clear()
	if dir in ["up", "down", "left", "right"]:
		_held_dirs.append(dir)


func try_place_bomb() -> bool:
	if step_index == STEP_MOVE or step_index == STEP_COLLAPSE:
		return false
	if _is_ghost and _ghost_cooldown > 0.0:
		_emit_status("Ghost bomb recharging (%.1fs)…" % _ghost_cooldown)
		return false
	var cell := _player_tile()
	if _tile_at(cell) != "." or _bomb_at(cell) != null:
		return false
	var owned := 0
	for bomb: Dictionary in _bombs:
		if bomb.owned:
			owned += 1
	if owned >= _max_bombs:
		return false
	var bomb_id := _next_bomb_id
	_next_bomb_id += 1
	var remote_armed := _has_remote and step_index == STEP_REMOTE
	var fuse := 12.0 if remote_armed else BOMB_FUSE_SEC
	_bombs.append({
		"id": bomb_id,
		"pos": Vector2(cell),
		"cell": cell,
		"fuse": fuse,
		"duration": fuse,
		"range": 1 if _is_ghost else _bomb_range,
		"owned": true,
		"remote_armed": remote_armed,
		"slide_dir": Vector2i.ZERO,
	})
	_overlapped_bombs[bomb_id] = true
	if _is_ghost:
		_ghost_cooldown = GHOST_COOLDOWN_SEC
	_play_sfx(&"play_bomb_place")
	if remote_armed:
		_emit_status("Bomb armed! Step clear and press E to detonate!")
	elif step_index == STEP_BOMB:
		_emit_status("Step clear of the red blast cross!")
	elif step_index == STEP_KICK and _has_kick:
		_emit_status("Walk off the bomb, then walk back into it to kick it!")
	elif step_index == STEP_GHOST:
		_emit_status("Ghost bomb dropped! Kick it or wait for the blast!")
	queue_redraw()
	return true


func try_detonate_remote() -> bool:
	if not _has_remote:
		return false
	var to_detonate: Array[Dictionary] = []
	for bomb: Dictionary in _bombs:
		if bomb.owned:
			to_detonate.append(bomb)
	if to_detonate.is_empty():
		_emit_status("Drop a bomb with Space first, then press E!")
		return false
	_remote_detonated = true
	for bomb: Dictionary in to_detonate:
		_detonate_bomb(bomb)
	queue_redraw()
	return true


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	step_simulation(delta)


## Advances the mini-arena by `delta` seconds. Also called directly by automated checks.
func step_simulation(delta: float) -> void:
	_anim_time += delta
	if _player_blink_time > 0.0:
		_player_blink_time = maxf(0.0, _player_blink_time - delta)
	if _ghost_cooldown > 0.0:
		_ghost_cooldown = maxf(0.0, _ghost_cooldown - delta)
	if _rival_ko_timer > 0.0:
		_rival_ko_timer = maxf(0.0, _rival_ko_timer - delta)

	_update_movement(delta)
	_update_power_up_pickup()
	_update_bombs(delta)
	_update_explosions(delta)
	_update_collapse(delta)
	_update_floating_words(delta)
	_check_objective()
	queue_redraw()


func _setup_step(index: int) -> void:
	_tiles.clear()
	_power_ups.clear()
	_bombs.clear()
	_explosions.clear()
	_floating_words.clear()
	_warning_tiles.clear()
	_overlapped_bombs.clear()
	_player_facing = "right"
	_player_walk_time = 0.0
	_player_moving = false
	_player_blink_time = 0.0
	_is_ghost = false
	_ghost_cooldown = 0.0
	_has_kick = false
	_has_remote = false
	_bomb_range = 2
	_max_bombs = 1
	_beacon_tile = Vector2i(-1, -1)
	_rival_alive = false
	_rival_tile = Vector2i(-1, -1)
	_rival_ko_timer = 0.0
	_kicked_a_bomb = false
	_remote_detonated = false
	_crate_broken = false
	_warning_timer = 0.0
	_collapse_done = false
	_safe_zone_reached = false
	_completed = false

	match index:
		STEP_MOVE:
			_load_rows([
				"###########",
				"#....#....#",
				"#....#....#",
				"#.........#",
				"#....#....#",
				"#....#....#",
				"###########",
			])
			_player_pos = Vector2(2.0, 3.0)
			_beacon_tile = Vector2i(8, 3)
			_emit_status("Use W A S D or Arrow keys to reach the golden beacon.")
		STEP_BOMB:
			_load_rows([
				"###########",
				"#.........#",
				"#...#.#...#",
				"#....++...#",
				"#...#.#...#",
				"#.........#",
				"###########",
			])
			_player_pos = Vector2(2.0, 3.0)
			_bomb_range = 2
			_emit_status("Walk beside a crate and press Space to drop a bomb.")
		STEP_KICK:
			_load_rows([
				"###########",
				"#.........#",
				"#....#####",
				"#.........#",
				"#....#####",
				"#.........#",
				"###########",
			])
			_player_pos = Vector2(1.0, 3.0)
			_power_ups[Vector2i(3, 3)] = "k"
			_rival_alive = true
			_rival_tile = Vector2i(9, 3)
			var practice_id := _next_bomb_id
			_next_bomb_id += 1
			_bombs.append({
				"id": practice_id,
				"pos": Vector2(5.0, 3.0),
				"cell": Vector2i(5, 3),
				"fuse": KICK_PRACTICE_FUSE_SEC,
				"duration": KICK_PRACTICE_FUSE_SEC,
				"range": 2,
				"owned": false,
				"remote_armed": false,
				"slide_dir": Vector2i.ZERO,
			})
			_emit_status("Grab the Kick boots, then walk right into the bomb!")
		STEP_REMOTE:
			_load_rows([
				"###########",
				"#.........#",
				"#.........#",
				"#......+..#",
				"#......+..#",
				"#.........#",
				"###########",
			])
			_player_pos = Vector2(2.0, 3.0)
			_power_ups[Vector2i(4, 3)] = "d"
			_power_ups[Vector2i(4, 2)] = "r"
			_rival_alive = true
			_rival_tile = Vector2i(8, 3)
			_max_bombs = 2
			_emit_status("Pick up the glowing Remote Detonator ahead.")
		STEP_COLLAPSE:
			_load_rows([
				"...........",
				"...........",
				"...........",
				"...........",
				"...........",
				"...........",
				"...........",
			])
			_player_pos = Vector2(1.0, 3.0)
			_warning_timer = COLLAPSE_WARNING_SEC
			for y in ROWS:
				for x in COLS:
					if x <= 2 or x >= COLS - 3 or y == 0 or y == ROWS - 1:
						_warning_tiles[Vector2i(x, y)] = true
			_emit_status("Run into the safe green Compass Arena in the centre!")
			_play_sfx(&"play_warning")
		STEP_GHOST:
			_load_rows([
				"###########",
				"#.........#",
				"#...#.#...#",
				"#.....+...#",
				"#...#.#...#",
				"#.........#",
				"###########",
			])
			_player_pos = Vector2(2.0, 3.0)
			_is_ghost = true
			_has_kick = true
			_bomb_range = 1
			_rival_alive = true
			_rival_tile = Vector2i(8, 3)
			_emit_status("You're a Ghost! Drop a bomb with Space near the rival (or kick it).")


func _load_rows(rows: Array[String]) -> void:
	_tiles = PackedStringArray()
	for row: String in rows:
		var padded := row
		while padded.length() < COLS:
			padded += "#"
		_tiles.append(padded.substr(0, COLS))


func _tile_at(cell: Vector2i) -> String:
	if cell.x < 0 or cell.y < 0 or cell.x >= COLS or cell.y >= ROWS:
		return "#"
	return _tiles[cell.y][cell.x]


func _set_tile(cell: Vector2i, ch: String) -> void:
	if cell.x < 0 or cell.y < 0 or cell.x >= COLS or cell.y >= ROWS:
		return
	var row := _tiles[cell.y]
	_tiles[cell.y] = row.substr(0, cell.x) + ch + row.substr(cell.x + 1)


func _player_tile() -> Vector2i:
	return Vector2i(int(floor(_player_pos.x + 0.5)), int(floor(_player_pos.y + 0.5)))


func _bomb_at(cell: Vector2i) -> Variant:
	for bomb: Dictionary in _bombs:
		if bomb.cell == cell:
			return bomb
	return null


func _update_movement(delta: float) -> void:
	_player_moving = false
	if _held_dirs.is_empty():
		return
	var dir_name: String = _held_dirs[_held_dirs.size() - 1]
	_player_facing = dir_name
	var dir_vec := _dir_vector(dir_name)
	var speed := GHOST_SPEED if _is_ghost else LIVING_SPEED
	var step := speed * delta

	# Align slightly on the perpendicular axis so turning corners feels effortless like in a real match.
	var next_pos := _player_pos
	if dir_vec.x != 0:
		var target_y := roundf(_player_pos.y)
		var dy := target_y - _player_pos.y
		if absf(dy) > 0.001 and absf(dy) <= 0.45:
			next_pos.y += signf(dy) * minf(absf(dy), step)
		next_pos.x += float(dir_vec.x) * step
	else:
		var target_x := roundf(_player_pos.x)
		var dx := target_x - _player_pos.x
		if absf(dx) > 0.001 and absf(dx) <= 0.45:
			next_pos.x += signf(dx) * minf(absf(dx), step)
		next_pos.y += float(dir_vec.y) * step

	var cur_cell := _player_tile()
	var ahead_cell := cur_cell + dir_vec
	var ahead_bomb: Variant = _bomb_at(ahead_cell)
	if ahead_bomb != null and not _overlapped_bombs.has(ahead_bomb.id):
		if _has_kick and ahead_bomb.slide_dir == Vector2i.ZERO:
			var dist_to_edge := absf(_player_pos.x - float(cur_cell.x)) if dir_vec.x != 0 else absf(_player_pos.y - float(cur_cell.y))
			if dist_to_edge <= 0.35:
				_kick_bomb(ahead_bomb, dir_vec)
				return

	if _can_occupy(next_pos):
		_player_pos = next_pos
		_player_moving = true
		_player_walk_time += delta
	else:
		# Clamp cleanly against the blocking tile boundary.
		if dir_vec.x > 0:
			_player_pos.x = minf(_player_pos.x, float(cur_cell.x))
		elif dir_vec.x < 0:
			_player_pos.x = maxf(_player_pos.x, float(cur_cell.x))
		elif dir_vec.y > 0:
			_player_pos.y = minf(_player_pos.y, float(cur_cell.y))
		elif dir_vec.y < 0:
			_player_pos.y = maxf(_player_pos.y, float(cur_cell.y))

	# Update bomb overlap tracking: once separated from a bomb, it becomes solid (and kickable).
	var still_overlapping: Dictionary[int, bool] = {}
	for bomb: Dictionary in _bombs:
		if _overlapped_bombs.has(bomb.id):
			if absf(_player_pos.x - bomb.pos.x) < 0.95 and absf(_player_pos.y - bomb.pos.y) < 0.95:
				still_overlapping[bomb.id] = true
	_overlapped_bombs = still_overlapping


func _can_occupy(pos: Vector2) -> bool:
	var half := 0.42
	var corners: Array[Vector2] = [
		pos + Vector2(-half, -half),
		pos + Vector2(half, -half),
		pos + Vector2(-half, half),
		pos + Vector2(half, half),
	]
	for pt: Vector2 in corners:
		var cell := Vector2i(int(floor(pt.x + 0.5)), int(floor(pt.y + 0.5)))
		var tile := _tile_at(cell)
		if tile != ".":
			return false
		var bomb: Variant = _bomb_at(cell)
		if bomb != null and not _overlapped_bombs.has(bomb.id):
			return false
	return true


func _kick_bomb(bomb: Dictionary, dir: Vector2i) -> void:
	var next_cell: Vector2i = bomb.cell + dir
	if _tile_at(next_cell) != "." or _bomb_at(next_cell) != null or (_rival_alive and next_cell == _rival_tile):
		return
	bomb.slide_dir = dir
	if bomb.fuse > KICKED_FUSE_SEC and not bomb.remote_armed:
		bomb.fuse = KICKED_FUSE_SEC
		bomb.duration = KICKED_FUSE_SEC
	_kicked_a_bomb = true
	_pop_word("KICK!", bomb.pos, UiArt.palette.yellow)
	_play_sfx(&"play_bomb_place")
	if step_index == STEP_KICK:
		_emit_status("Nice kick! Watch it slide into the rival!")


func _update_power_up_pickup() -> void:
	if _is_ghost:
		return
	var cell := _player_tile()
	if not _power_ups.has(cell):
		return
	var code: String = _power_ups[cell]
	_power_ups.erase(cell)
	_play_sfx(&"play_power_up")
	match code:
		"b":
			_max_bombs += 1
			_pop_word("+1 Bomb", _player_pos, UiArt.palette.yellow)
		"r":
			_bomb_range += 1
			_pop_word("+1 Range", _player_pos, UiArt.palette.yellow)
		"k":
			_has_kick = true
			_pop_word("Kick: walk into a bomb", _player_pos, UiArt.palette.yellow)
			_emit_status("Kick unlocked! Walk right into the bomb ahead!")
		"d":
			_has_remote = true
			_pop_word("Remote: press E", _player_pos, UiArt.palette.yellow)
			_emit_status("Remote Detonator! Drop a bomb (Space), step back, then press E!")


func _update_bombs(delta: float) -> void:
	var detonating: Array[Dictionary] = []
	for bomb: Dictionary in _bombs:
		if bomb.slide_dir != Vector2i.ZERO:
			var step := SLIDE_SPEED * delta
			var dir := Vector2(bomb.slide_dir)
			var next_pos: Vector2 = bomb.pos + dir * step
			var ahead_cell := Vector2i(
				int(floor(next_pos.x + 0.5 + 0.45 * dir.x)),
				int(floor(next_pos.y + 0.5 + 0.45 * dir.y))
			)
			var blocked := _tile_at(ahead_cell) != "." or (_rival_alive and ahead_cell == _rival_tile)
			if not blocked:
				for other: Dictionary in _bombs:
					if other.id != bomb.id and other.cell == ahead_cell:
						blocked = true
						break
			if blocked:
				bomb.cell = Vector2i(roundi(bomb.pos.x), roundi(bomb.pos.y))
				bomb.pos = Vector2(bomb.cell)
				bomb.slide_dir = Vector2i.ZERO
				if step_index == STEP_KICK and _rival_alive and (bomb.cell - _rival_tile).length_squared() <= 2:
					bomb.fuse = minf(bomb.fuse, 0.35)
			else:
				bomb.pos = next_pos
				bomb.cell = Vector2i(roundi(bomb.pos.x), roundi(bomb.pos.y))
		if not bomb.remote_armed:
			bomb.fuse -= delta
			if bomb.fuse <= 0.0:
				detonating.append(bomb)
		elif step_index == STEP_REMOTE:
			# Keep remote training bombs ticking very gently visually without expiring before the player presses E.
			bomb.fuse = maxf(bomb.fuse - delta * 0.1, 1.5)
	for bomb: Dictionary in detonating:
		if _bombs.has(bomb):
			_detonate_bomb(bomb)


func _detonate_bomb(bomb: Dictionary) -> void:
	_bombs.erase(bomb)
	_overlapped_bombs.erase(bomb.id)
	var cells := _compute_blast_cells(bomb.cell, int(bomb.range))
	_explosions.append({"cells": cells, "age": 0.0, "duration": BLAST_DURATION_SEC})
	_play_sfx(&"play_bomb_explode")
	var chain: Array[Dictionary] = []
	for cell: Vector2i in cells:
		if _tile_at(cell) == "+":
			_set_tile(cell, ".")
			_crate_broken = true
			if step_index == STEP_BOMB and _power_ups.is_empty():
				_power_ups[cell] = "b"
		if _rival_alive and cell == _rival_tile:
			_rival_alive = false
			_rival_ko_timer = 1.2
			_pop_word("KO!", Vector2(_rival_tile), UiArt.palette.yellow)
			_play_sfx(&"play_knockout")
		if not _is_ghost and cell == _player_tile():
			_player_blink_time = 1.0
			_pop_word("Watch the blast!", _player_pos, UiArt.palette.pink)
		for other: Dictionary in _bombs:
			if other.cell == cell and not chain.has(other):
				chain.append(other)
	for other: Dictionary in chain:
		if _bombs.has(other):
			_detonate_bomb(other)

	# Keep Kick practice bomb available if it somehow detonated without being kicked.
	if step_index == STEP_KICK and _rival_alive and _bombs.is_empty() and not _completed:
		var id := _next_bomb_id
		_next_bomb_id += 1
		_bombs.append({
			"id": id,
			"pos": Vector2(5.0, 3.0),
			"cell": Vector2i(5, 3),
			"fuse": KICK_PRACTICE_FUSE_SEC,
			"duration": KICK_PRACTICE_FUSE_SEC,
			"range": 2,
			"owned": false,
			"remote_armed": false,
			"slide_dir": Vector2i.ZERO,
		})


func _compute_blast_cells(origin: Vector2i, reach: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = [origin]
	for dir: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
		for dist in range(1, reach + 1):
			var cell := origin + dir * dist
			var tile := _tile_at(cell)
			if tile == "#" or tile == "~":
				break
			cells.append(cell)
			if tile == "+":
				break
	return cells


func _update_explosions(delta: float) -> void:
	for i in range(_explosions.size() - 1, -1, -1):
		_explosions[i].age += delta
		if _explosions[i].age >= _explosions[i].duration:
			_explosions.remove_at(i)


func _update_collapse(delta: float) -> void:
	if step_index != STEP_COLLAPSE or _collapse_done:
		return
	var in_safe := not _warning_tiles.has(_player_tile())
	if in_safe and not _safe_zone_reached:
		_safe_zone_reached = true
		_warning_timer = minf(_warning_timer, COLLAPSE_AFTER_SAFE_SEC)
		_emit_status("Safe in Compass Arena! Watch the outer coast crumble…")
	_warning_timer -= delta
	if _warning_timer <= 0.0:
		if not _warning_tiles.has(_player_tile()):
			_collapse_done = true
			for cell: Vector2i in _warning_tiles:
				_set_tile(cell, "~")
			_warning_tiles.clear()
			_pop_word("Safe!", _player_pos, UiArt.palette.green)
		else:
			# Friendly reset so players learn without frustration.
			_player_blink_time = 0.9
			_player_pos = Vector2(1.0, 3.0)
			_warning_timer = COLLAPSE_WARNING_SEC
			_pop_word("Leave flashing tiles!", _player_pos, UiArt.palette.pink)
			_emit_status("Don't stay on flashing tiles — run into the green centre!")


func _update_floating_words(delta: float) -> void:
	for i in range(_floating_words.size() - 1, -1, -1):
		_floating_words[i].age += delta
		if _floating_words[i].age >= 1.5:
			_floating_words.remove_at(i)


func _check_objective() -> void:
	if _completed:
		return
	var done := false
	match step_index:
		STEP_MOVE:
			done = _player_tile() == _beacon_tile
		STEP_BOMB:
			done = _crate_broken
		STEP_KICK:
			done = _kicked_a_bomb and not _rival_alive
		STEP_REMOTE:
			done = _has_remote and _remote_detonated
		STEP_COLLAPSE:
			done = _collapse_done
		STEP_GHOST:
			done = not _rival_alive
	if done:
		_completed = true
		_play_sfx(&"play_countdown_go")
		_emit_status("Step complete!")
		step_completed.emit(step_index)


func _pop_word(text: String, tile_pos: Vector2, color: Color) -> void:
	_floating_words.append({"text": text, "pos": tile_pos, "color": color, "age": 0.0})


func _emit_status(text: String) -> void:
	if not Engine.is_editor_hint():
		status_changed.emit(text)


func _play_sfx(method_name: StringName) -> void:
	if Engine.is_editor_hint() or not is_inside_tree():
		return
	var sfx := get_node_or_null("/root/SoundEffects")
	if sfx != null and sfx.has_method(method_name):
		sfx.call(method_name)


func _draw() -> void:
	var origin := (size - Vector2(COLS * CELL, ROWS * CELL)) * 0.5
	draw_rect(Rect2(origin - Vector2(4, 4), Vector2(COLS * CELL + 8, ROWS * CELL + 8)), UiArt.palette.ink)

	# 1. Floor, walls, crates and ocean holes.
	for y in ROWS:
		for x in COLS:
			var cell := Vector2i(x, y)
			var rect := _cell_rect(origin, cell)
			var ch := _tile_at(cell)
			if ch == "~":
				draw_rect(rect, Color("101a3c"))
				draw_rect(rect.grow(-8), Color("192852"))
				continue
			var floor_frame := MapView.FLOOR if (x + y) % 2 == 0 else MapView.FLOOR_ALT
			_draw_atlas(MapView.MAP_TILES_TEX, rect, floor_frame)
			if ch == "#":
				_draw_atlas(MapView.MAP_TILES_TEX, rect, MapView.SOLID_WALL)
			elif ch == "+":
				_draw_atlas(MapView.MAP_TILES_TEX, rect, MapView.BREAKABLE_WALL)

	# 2. Safe zone highlight & collapse warning flashes + fractures on Chapter 5 (matching CollapseWarningView).
	if step_index == STEP_COLLAPSE:
		var safe_rect := Rect2(origin + Vector2(3.0 * CELL, 1.0 * CELL), Vector2(5.0 * CELL, 5.0 * CELL))
		draw_rect(safe_rect, Color(0.22, 0.72, 0.42, 0.44))
		draw_rect(safe_rect.grow(2.0), UiArt.palette.ink, false, 6.0)
		draw_rect(safe_rect, UiArt.palette.green, false, 4.0)
		_draw_pill(safe_rect.position + Vector2(safe_rect.size.x * 0.5, 24.0), "SAFE · COMPASS ARENA", UiArt.palette.green, UiArt.palette.ink)
		if not _warning_tiles.is_empty():
			_ensure_crack_textures()
			var progress := clampf(1.0 - _warning_timer / COLLAPSE_WARNING_SEC, 0.0, 1.0)
			var urgent := progress >= CollapseWarning.URGENT_PROGRESS
			var freq := lerpf(CollapseWarning.FLASH_FREQ_START_HZ, CollapseWarning.FLASH_FREQ_END_HZ, progress)
			var pulse := 0.5 + 0.5 * sin(_anim_time * freq * TAU)
			var flash_color := CollapseWarning.FLASH_COLOR_URGENT if urgent else CollapseWarning.FLASH_COLOR_EARLY
			var highlight := CollapseWarning.FLASH_HIGHLIGHT_URGENT if urgent else CollapseWarning.FLASH_HIGHLIGHT_EARLY
			var flash_alpha := lerpf(0.22, 0.56 if urgent else 0.44, pulse)
			var deep := progress >= CollapseWarning.DEEP_CRACK_PROGRESS
			var cracks: Array[ImageTexture] = _crack_textures_deep if deep else _crack_textures_early
			var tremor := 1.6 * sin(_anim_time * 38.0) if progress >= CollapseWarning.TREMOR_START_PROGRESS else 0.0
			for cell: Vector2i in _warning_tiles:
				var jitter := Vector2(tremor if (cell.x + cell.y) % 2 == 0 else -tremor, 0.0)
				var rect := _cell_rect(origin, cell)
				rect.position += jitter
				draw_rect(rect, Color(flash_color, flash_alpha))
				draw_rect(rect.grow(-4.0), Color(highlight, flash_alpha * 0.45), false, 2.0)
				var variant := (cell.x * 7 + cell.y * 13) % cracks.size()
				draw_texture_rect(cracks[variant], rect, false, Color(1.0, 1.0, 1.0, 0.92 if deep else 0.78))
			var border_color := CollapseWarning.SAFE_BORDER_URGENT if urgent else CollapseWarning.SAFE_BORDER_EARLY
			var border_alpha := lerpf(0.55, 1.0, pulse)
			draw_rect(safe_rect.grow(5.0), Color(border_color, border_alpha), false, 4.0)

	# 3. Beacon on Chapter 1.
	if _beacon_tile.x >= 0:
		var rect := _cell_rect(origin, _beacon_tile)
		var ring_r := CELL * (0.34 + 0.06 * sin(_anim_time * 5.0))
		draw_circle(rect.get_center(), ring_r + 3.0, UiArt.palette.ink)
		draw_circle(rect.get_center(), ring_r, Color(UiArt.palette.yellow, 0.85))
		draw_circle(rect.get_center(), ring_r * 0.45, UiArt.palette.yellow_light)
		_draw_centered_label("GOAL", rect.get_center() + Vector2(0.0, -CELL * 0.58), 18, UiArt.palette.yellow)

	# 4. Power-ups on floor (with contrast pad + pulse for rare).
	for cell: Vector2i in _power_ups:
		var code: String = _power_ups[cell]
		var idx := MapView.POWER_UP_TILES.find(code)
		if idx < 0:
			continue
		var center := _cell_center(origin, Vector2(cell))
		var is_rare := MapView.RARE_POWER_UPS.contains(code)
		var scale := 1.0 + (0.09 * sin(_anim_time * 5.5) if is_rare else 0.0)
		draw_circle(center + Vector2(0, 3), CELL * 0.42, Color(UiArt.palette.ink, 0.55))
		draw_circle(center + Vector2(0, 3), CELL * 0.37, Color(UiArt.palette.yellow if is_rare else UiArt.palette.text, 0.38))
		var icon_size := CELL * 0.88 * scale
		_draw_atlas(MapView.POWER_UPS_TEX, Rect2(center - Vector2.ONE * (icon_size * 0.5), Vector2.ONE * icon_size), Vector2i(idx, 0))

	# 5. Bomb blast previews (drawn underneath players and bombs).
	for bomb: Dictionary in _bombs:
		var cells := _compute_blast_cells(bomb.cell, int(bomb.range))
		var fill_color := Color(UiArt.palette.yellow, 0.28) if bomb.remote_armed else Color(UiArt.palette.red, 0.28)
		var edge_color := UiArt.palette.yellow if bomb.remote_armed else UiArt.palette.red
		for cell: Vector2i in cells:
			var rect := _cell_rect(origin, cell).grow(-4)
			draw_rect(rect, fill_color)
			draw_rect(rect, Color(edge_color, 0.72), false, 2.0)

	# 6. Rival dummy (when alive) or brief KO fade.
	if _rival_alive:
		var r_center := _cell_center(origin, Vector2(_rival_tile))
		_draw_feet_ring(r_center + Vector2(0, CELL * 0.30), ArtStyle.OTHER_SQUAD_COLOR)
		_draw_atlas(RIVAL_TEX, Rect2(r_center - Vector2.ONE * (CELL * 0.46), Vector2.ONE * (CELL * 0.92)), Vector2i(1, 0))
		_draw_centered_label("RIVAL", r_center + Vector2(0.0, -CELL * 0.56), 16, UiArt.palette.pink)
	elif _rival_ko_timer > 0.0:
		var r_center := _cell_center(origin, Vector2(_rival_tile))
		_draw_atlas(RIVAL_TEX, Rect2(r_center - Vector2.ONE * (CELL * 0.44), Vector2.ONE * (CELL * 0.88)), Vector2i(0, 0), Color(0.55, 0.55, 0.55, 0.55))

	# 7. Player sprite (living or translucent hovering Ghost).
	var p_center := _cell_center(origin, _player_pos)
	var bob := sin(_anim_time * 4.5) * 5.0 if _is_ghost else 0.0
	if not _is_ghost:
		_draw_feet_ring(p_center + Vector2(0, CELL * 0.30), ArtStyle.SELF_COLOR)
	var col: int = int({"down": 0, "left": 1, "right": 2, "up": 3}.get(_player_facing, 2))
	var row := int(floor(_player_walk_time * 8.0)) % 4 if _player_moving else 0
	var tint := Color(0.55, 0.82, 1.0, 0.72) if _is_ghost else Color.WHITE
	if _player_blink_time > 0.0 and int(floor(_player_blink_time * 12.0)) % 2 == 0:
		tint.a *= 0.35
	_draw_atlas(_character_tex, Rect2(p_center + Vector2(0, bob) - Vector2.ONE * (CELL * 0.48), Vector2.ONE * (CELL * 0.96)), Vector2i(col, row), tint)
	# Gold arrow above player head.
	var arrow_y := p_center.y + bob - CELL * 0.62 + sin(_anim_time * 6.0) * 2.5
	var tri := PackedVector2Array([
		Vector2(p_center.x, arrow_y + 10.0),
		Vector2(p_center.x - 9.0, arrow_y - 4.0),
		Vector2(p_center.x + 9.0, arrow_y - 4.0),
	])
	draw_colored_polygon(tri, UiArt.palette.yellow)
	draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[0]]), UiArt.palette.ink, 2.5)

	# 8. Bombs with countdown / [E] remote badge.
	for bomb: Dictionary in _bombs:
		var b_center := _cell_center(origin, bomb.pos as Vector2)
		var is_remote_armed := bool(bomb.remote_armed)
		var fuse_val := float(bomb.fuse)
		var urgent := not is_remote_armed and fuse_val <= 1.0
		var frame_x := (2 if urgent else 0) + (int(floor(_anim_time * 6.0)) % 2)
		var pulse := 1.0 + 0.07 * sin(_anim_time * (10.0 if urgent else 5.0))
		var b_size := CELL * 0.90 * pulse
		_draw_atlas(BOMB_TEX, Rect2(b_center - Vector2.ONE * (b_size * 0.5), Vector2.ONE * b_size), Vector2i(frame_x, 0))
		if is_remote_armed:
			_draw_pill(b_center + Vector2(0, -CELL * 0.56), "PRESS E", UiArt.palette.yellow, UiArt.palette.ink)
		elif bool(bomb.owned) or (bomb.slide_dir as Vector2i) != Vector2i.ZERO or fuse_val <= 2.2:
			_draw_centered_label("%.1fs" % maxf(fuse_val, 0.0), b_center + Vector2(0, -CELL * 0.52), 16, UiArt.palette.pink if urgent else UiArt.palette.text)

	# 9. Active explosions.
	for exp: Dictionary in _explosions:
		var stage := mini(int(floor((float(exp.age) / float(exp.duration)) * ExplosionArt.STAGES)), ExplosionArt.STAGES - 1)
		var cells: Array[Vector2i] = exp.cells
		for cell: Vector2i in cells:
			var mask := 0
			for dir: Vector2i in ExplosionArt.NEIGHBOUR_BITS:
				if cells.has(cell + dir):
					mask |= ExplosionArt.NEIGHBOUR_BITS[dir]
			_draw_atlas(ExplosionArt.EXPLOSION_TEXTURE, _cell_rect(origin, cell), Vector2i(mask, stage))

	# 10. Context HUD overlays inside the mini-arena (Remote key banner, Collapse countdown, Ghost bomb cooldown).
	if step_index == STEP_REMOTE and _has_remote and not _completed:
		_draw_pill(Vector2(origin.x + COLS * CELL * 0.5, origin.y + 28.0),
			"REMOTE READY  ·  PRESS [E] TO DETONATE", UiArt.palette.yellow, UiArt.palette.ink)
	elif step_index == STEP_COLLAPSE and not _collapse_done:
		_draw_pill(Vector2(origin.x + COLS * CELL * 0.5, origin.y + 28.0),
			"COAST COLLAPSING IN %.1fs" % maxf(_warning_timer, 0.0), UiArt.palette.red, UiArt.palette.text)
	elif step_index == STEP_GHOST:
		var ghost_label := "GHOST BOMB READY (SPACE)" if _ghost_cooldown <= 0.0 else "GHOST COOLDOWN: %.1fs" % _ghost_cooldown
		var bg := UiArt.palette.mint if _ghost_cooldown <= 0.0 else UiArt.palette.panel_light
		var fg := UiArt.palette.ink if _ghost_cooldown <= 0.0 else UiArt.palette.text
		_draw_pill(Vector2(origin.x + COLS * CELL * 0.5, origin.y + 28.0), ghost_label, bg, fg)

	# 11. Floating feedback words.
	for word: Dictionary in _floating_words:
		var progress := clampf(float(word.age) / 1.5, 0.0, 1.0)
		var pos := _cell_center(origin, word.pos as Vector2) + Vector2(0.0, -CELL * 0.7 - progress * 34.0)
		var color := Color(word.color as Color, 1.0 - maxf(0.0, (progress - 0.6) / 0.4))
		_draw_centered_label(str(word.text), pos, 22, color)


func _ensure_crack_textures() -> void:
	if not _crack_textures_early.is_empty():
		return
	for pattern: Array in CollapseWarning.CRACK_PATTERNS:
		for deep: bool in [false, true]:
			var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
			for y in 16:
				var row_str: String = pattern[y]
				for x in 16:
					var ch := row_str[x]
					if ch == "1" or (deep and ch == "2"):
						img.set_pixel(x, y, CollapseWarning.WALL_CRACK_COLOR)
			var tex := ImageTexture.create_from_image(img)
			if deep:
				_crack_textures_deep.append(tex)
			else:
				_crack_textures_early.append(tex)


func _cell_rect(origin: Vector2, cell: Vector2i) -> Rect2:
	return Rect2(origin + Vector2(cell) * CELL, Vector2(CELL, CELL))


func _cell_center(origin: Vector2, tile_pos: Vector2) -> Vector2:
	return origin + (tile_pos + Vector2(0.5, 0.5)) * CELL


func _draw_feet_ring(center: Vector2, color: Color) -> void:
	var rx := CELL * 0.36
	var ry := CELL * 0.16
	var points := PackedVector2Array()
	for i in 25:
		var angle := float(i) / 24.0 * TAU
		points.append(center + Vector2(cos(angle) * rx, sin(angle) * ry))
	draw_polyline(points, UiArt.palette.ink, 6.0)
	draw_polyline(points, color, 3.0)


func _draw_atlas(tex: Texture2D, target: Rect2, frame: Vector2i, tint := Color.WHITE) -> void:
	draw_texture_rect_region(tex, target, Rect2(Vector2(frame) * FRAME, Vector2(FRAME, FRAME)), tint)


func _draw_centered_label(text: String, center: Vector2, font_size: int, color: Color) -> void:
	var font := get_theme_default_font()
	var width := maxf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x + 16.0, 80.0)
	var baseline := Vector2(center.x - width * 0.5, center.y + font.get_ascent(font_size) * 0.35)
	draw_string_outline(font, baseline, text, HORIZONTAL_ALIGNMENT_CENTER, width, font_size, 5, Color(UiArt.palette.ink, color.a))
	draw_string(font, baseline, text, HORIZONTAL_ALIGNMENT_CENTER, width, font_size, color)


func _draw_pill(center: Vector2, text: String, fill: Color, text_color: Color) -> void:
	var font := get_theme_default_font()
	var font_size := 18
	var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	var rect := Rect2(center - Vector2(text_size.x * 0.5 + 16.0, 17.0), Vector2(text_size.x + 32.0, 34.0))
	draw_rect(rect.grow(3.0), UiArt.palette.ink)
	draw_rect(rect, fill)
	var baseline := Vector2(rect.position.x, center.y + font.get_ascent(font_size) * 0.35)
	draw_string(font, baseline, text, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, font_size, text_color)


static func _direction_for_key(key: InputEventKey) -> String:
	if key.is_action("move_up") or key.physical_keycode == KEY_W or key.physical_keycode == KEY_UP:
		return "up"
	if key.is_action("move_down") or key.physical_keycode == KEY_S or key.physical_keycode == KEY_DOWN:
		return "down"
	if key.is_action("move_left") or key.physical_keycode == KEY_A or key.physical_keycode == KEY_LEFT:
		return "left"
	if key.is_action("move_right") or key.physical_keycode == KEY_D or key.physical_keycode == KEY_RIGHT:
		return "right"
	return ""


static func _dir_vector(dir_name: String) -> Vector2i:
	match dir_name:
		"up": return Vector2i.UP
		"down": return Vector2i.DOWN
		"left": return Vector2i.LEFT
		"right": return Vector2i.RIGHT
	return Vector2i.ZERO
