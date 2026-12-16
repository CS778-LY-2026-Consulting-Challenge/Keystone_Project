class_name CollapseWarningView
extends Node2D
## Flashes tiles in the next arena collapse band during the 5-second warning (#108).
##
## Instantiated by map.gd (without editing map.tscn). Draws varied 16x16 pixel-art fractures
## in the shared #1B1826 ink so both the island map and plain tiles stay readable, paired with
## a pulsing tint and chipped edges on the falling side of the boundary. On the island map, the warning
## band and border follow the island's organic coastline using exact integer squared Euclidean
## distance matching server/src/combat.js.

const ArtStyle = preload("res://match/art_style.gd")

const BYTE_FLOOR := 46 # '.'
const BYTE_SOLID := 35 # '#'
const BYTE_BREAKABLE := 43 # '+'
const BYTE_HOLE := 126 # '~'

enum EscapeStatus { SAFE, CLEAR, BLOCKED_CRATE, TRAPPED }
const ESCAPE_BFS_MAX_VISITED := 640
const AUDIO_SCAN_MAX_RADIUS := 12

## Exact integer scale matching server/src/combat.js ISLAND_INSET_SCALE:
## land tile collapses when distSq * 10000 <= (inset * ISLAND_INSET_SCALE)^2.
const ISLAND_INSET_SCALE := 87
## Default coastline insets on the 100 × 100 island (shared/protocol-v0.md).
## Snapshots may still request any valid band.
const ISLAND_WAVE_STEP := 5
const ISLAND_LAST_INSET := 45

const WARNING_DURATION_SEC := 5.0
## The warning redraws at most this often while it animates (#446). The flash is capped at 2 Hz and arrows hop at 10 Hz,
## so 30 Hz looks the same as redrawing every frame, at a half to a fifth of the cost on 60 to 144 Hz screens.
const REDRAW_INTERVAL_SEC := 1.0 / 30.0
const WALL_CRACK_PROGRESS := 0.22
const PHASE2_FRACTURE_PROGRESS := 0.4
const URGENT_PROGRESS := 0.6
const PHASE3_SUBSIDE_PROGRESS := 0.8

## Flash frequency in Hz: capped at 2.0 Hz (Xbox XAG 118 comfort) while urgency shifts to cracks,
## subsidence, personal countdown and staged audio instead of whole-map rapid flashing.
const FLASH_FREQ_START_HZ := 1.2
const FLASH_FREQ_URGENT_HZ := 1.7
const FLASH_FREQ_END_HZ := 2.0

## Keep collapse distinct from orange blast previews, even between pulses (#437).
const FLASH_COLOR_EARLY := Color("cb1041")
const FLASH_COLOR_URGENT := Color("eb0841")
const SAFE_BORDER_EARLY := Color("7ee0a1")
const SAFE_BORDER_URGENT := Color("c4ffed")
const WALL_CRACK_COLOR := ArtStyle.MARKER_OUTLINE_COLOR
const ABYSS_GAP_COLOR := Color("111822")
const CLIFF_LIP_COLOR := Color("8c4a36")

# Four shared edge bits select the connected branches. Two variations keep the
# junctions irregular. Each row grows the same fracture instead of replacing it.
const CRACK_COLUMNS := 32
const CRACK_STAGES := 6
const CRACK_PATHS := [
	[Vector2i(0, 0), Vector2i(-1, -1), Vector2i(-1, -2), Vector2i(-2, -3),
		Vector2i(-1, -4), Vector2i(0, -4), Vector2i(1, -5), Vector2i(0, -6), Vector2i(0, -7)],
	[Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, -1), Vector2i(2, -2),
		Vector2i(1, -3), Vector2i(1, -4), Vector2i(0, -5), Vector2i(-1, -6), Vector2i(0, -7)],
]
var _crack_texture: Texture2D

# One 16 px sign and four rotations each of the arrow and chipped edge, using the HUD palette.
const PALETTE = preload("res://screens/ui/ui_palette.tres")
const DIRECTIONS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const WARNING_SIGN := [
	"......####......",
	".....#HHHH#.....",
	".....#HYYY#.....",
	"....#HYYYYY#....",
	"....#HY##YY#....",
	"...#HYY##YYY#...",
	"...#HYY##YYY#...",
	"..#HYYY##YYYY#..",
	"..#HYYYYYYYYY#..",
	".#HYYYY##YYYYY#.",
	".#YYYYY##YYYYY#.",
	".#YYYYYYYYYYYY#.",
	".#DDDDDDDDDDDD#.",
	"..############..",
]
# A broken seam rather than a continuous outline. Rotations stay inside the unsafe cell.
const CHIPPED_EDGE := [
	"###..#######..##",
	"..##..L###...##.",
	"...L....#....L..",
	"........L.......",
]
const EXIT_ARROW := [
	".......##.......",
	"......#HH#......",
	".....#HWWY#.....",
	"....#HWYYYY#....",
	"...#HWYYYYYY#...",
	"..#HYYYYYYYYD#..",
	"..#DDDHYYYDDD#..",
	"...###HYYD###...",
	".....#HYYD#.....",
	".....#HYYD#.....",
	".....#DDDD#.....",
	"......####......",
]
# Hold, hop two pixels toward safety, then settle back on the tile.
const ARROW_STEPS := [0, 0, 0, 1, 2, 2, 1, 0]
var _markers: Texture2D

var _map_size := Vector2i.ZERO
var _tile_size := Vector2(96.0, 96.0)
var _origin := Vector2.ZERO
var _tile_bytes := PackedByteArray()
## Empty on rectangular maps; holds exact integer squared distance from exterior ocean on the island map.
var _island_dist_sq := PackedInt32Array()
## Static '#' wall mask from the initial island layout used to prune disconnected pockets per wave.
var _island_solid := PackedByteArray()
var _safe_masks: Dictionary[int, PackedByteArray] = {}
var _island_bands: Dictionary[Vector2i, IslandBand] = {}
var _prepare_inset := 0
var _symmetric_final := false
var _web_warning_warmed := false
## Pruned safe-land masks for currentInset and nextInset when island coastline collapse is active.
var _current_safe_mask := PackedByteArray()
var _next_safe_mask := PackedByteArray()

var _active := false
var _current_inset := 0
var _next_inset := 0
var _current_threshold_sq := 0
var _next_threshold_sq := 0
var _band_outer_dist := 0.0
var _band_inner_dist := 1.0
var _start_elapsed_ms := -1
var _has_server_clock := false
var _target_progress := 0.0
var _progress := 0.0
var _anim_time := 0.0
var _flash_phase := 0.0
var _island_band: IslandBand
## Seconds of animation since the last redraw, and the tiles that redraw covered (#446).
var _since_redraw := 0.0
var _drawn_bounds := Rect2i()

## Per-tile tables for the board, built once in set_board() so _draw() and map.gd look values up instead of hashing
## and taking square roots for every visible tile on every frame (#446). The crack variants and tile hashes depend only
## on the tile's coordinates, so every board of the same size shares them.
var _crack_variant := PackedByteArray()
var _tile_hash_table := PackedFloat32Array()
## sqrt(_island_dist_sq): distance in tiles from the ocean. Empty on rectangular maps.
var _island_dist := PackedFloat64Array()
static var _shared_tables_size := Vector2i.ZERO
static var _shared_crack_variant := PackedByteArray()
static var _shared_tile_hash := PackedFloat32Array()
static var _shared_dist_source := PackedInt32Array()
static var _shared_dist := PackedFloat64Array()


class IslandBand:
	var minimap_band: ImageTexture
	var minimap_border: ImageTexture
	## For each tile in the band, one bit per side (as in _safe_sides()) that faces land still standing after the wave.
	var safe_sides := PackedByteArray()


class WarningShaderWarmup extends Node2D:
	var band: IslandBand
	var cracks: Texture2D

	func _draw() -> void:
		# Exercise the warning's textured, filled and outlined canvas draws offscreen.
		var area := Rect2(8, 8, 48, 48)
		draw_texture_rect(band.minimap_band, area, false, Color(1.0, 0.15, 0.08, 0.75))
		draw_texture_rect(band.minimap_border, area, false, Color(1.0, 0.24, 0.18, 0.9))
		draw_texture_rect_region(cracks, Rect2(50, 8, 16, 16), Rect2(0, 0, 16, 16), Color(1, 1, 1, 0.75))
		draw_rect(Rect2(45, 40, 24, 15), Color(1.0, 0.16, 0.08, 0.5))
		draw_rect(Rect2(46, 41, 22, 13), Color(1.0, 0.87, 0.5, 0.3), false, 2.0)
		RenderingServer.frame_post_draw.connect(get_parent().queue_free, CONNECT_ONE_SHOT | CONNECT_DEFERRED)


func _ready() -> void:
	_markers = _build_markers()
	hide()
	set_process(false)
	_ensure_crack_texture()


func _process(delta: float) -> void:
	# Prepare one inset per frame during the opening of the match.
	if _has_pending_island_band():
		if _prepare_inset == 0:
			_safe_mask(0)
		else:
			var band := _get_island_band(_prepare_inset - ISLAND_WAVE_STEP, _prepare_inset)
			if _prepare_inset == ISLAND_WAVE_STEP and not _web_warning_warmed and OS.has_feature("web"):
				_warm_warning_shader.call_deferred(band)
		_prepare_inset += ISLAND_WAVE_STEP
	if _active:
		step_animation(delta)
	elif not _has_pending_island_band():
		set_process(false)


func _has_pending_island_band() -> bool:
	return is_island_shaped() and _is_valid_band(0, maxi(_prepare_inset, ISLAND_WAVE_STEP)) and _prepare_inset <= ISLAND_LAST_INSET


func _warm_warning_shader(band: IslandBand) -> void:
	if not is_inside_tree() or _web_warning_warmed or _island_bands.get(Vector2i(0, ISLAND_WAVE_STEP)) != band:
		return
	_web_warning_warmed = true
	# Give WebGL one real draw before the first warning can request its shader.
	var viewport := SubViewport.new()
	viewport.size = Vector2i(96, 96)
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	var canvas := WarningShaderWarmup.new()
	canvas.band = band
	canvas.cracks = _ensure_crack_texture()
	viewport.add_child(canvas)
	tree_exiting.connect(viewport.queue_free, CONNECT_ONE_SHOT)
	get_tree().root.add_child(viewport)


## Advances the flash phase and warning progress by delta seconds. Callable directly by tests.
func step_animation(delta: float) -> void:
	if not _active or delta < 0.0:
		return
	_anim_time += delta
	if _has_server_clock:
		_progress = move_toward(_progress, _target_progress, delta / WARNING_DURATION_SEC * 4.0)
	else:
		_progress = clampf(_anim_time / WARNING_DURATION_SEC, 0.0, 1.0)
	var freq := _flash_frequency_hz(_progress)
	_flash_phase = fposmod(_flash_phase + delta * freq * TAU, TAU)
	# The state above advances every frame; the picture follows at REDRAW_INTERVAL_SEC, or at once when the camera has
	# moved past the tiles the last redraw covered.
	_since_redraw += delta
	if _since_redraw >= REDRAW_INTERVAL_SEC or not _drawn_bounds.encloses(_visible_tile_bounds(0)):
		_since_redraw = fmod(_since_redraw, REDRAW_INTERVAL_SEC)
		queue_redraw()


## Updates the board geometry and tile data used when culling and drawing warning tiles.
## Pass non-empty island_dist_sq and island_solid arrays to follow the island's coastline shape instead of a square.
func set_board(
		map_size: Vector2i,
		tile_size: Vector2i,
		origin: Vector2,
		tile_bytes: PackedByteArray,
		island_dist_sq: PackedInt32Array = PackedInt32Array(),
		island_solid: PackedByteArray = PackedByteArray(),
		symmetric_final: bool = false
) -> void:
	var next_tile_size := Vector2(maxf(float(tile_size.x), 1.0), maxf(float(tile_size.y), 1.0))
	var total := map_size.x * map_size.y
	if island_dist_sq.size() != total or island_solid.size() != total:
		island_dist_sq = PackedInt32Array()
		island_solid = PackedByteArray()
	var board_changed := (
		map_size != _map_size or next_tile_size != _tile_size or origin != _origin
		or island_dist_sq != _island_dist_sq or island_solid != _island_solid or symmetric_final != _symmetric_final
	)
	_tile_bytes = tile_bytes
	if not board_changed:
		if _active:
			queue_redraw()
		return
	_map_size = map_size
	_tile_size = next_tile_size
	_origin = origin
	_island_dist_sq = island_dist_sq
	_island_solid = island_solid
	_symmetric_final = symmetric_final
	_build_tile_tables()
	_safe_masks.clear()
	_island_bands.clear()
	_prepare_inset = 0
	if _active:
		if not _is_valid_band(_current_inset, _next_inset):
			clear_warning()
		else:
			_update_warning_geometry()
			queue_redraw()
	set_process(_active or _has_pending_island_band())


## Replaces only the tile byte buffer (e.g. after tile changes or a full-map resync) without resetting the flash.
## An active warning shows the change on its next throttled redraw.
func set_tile_bytes(tile_bytes: PackedByteArray) -> void:
	_tile_bytes = tile_bytes


## Activates, updates, or clears the collapse warning from a snapshot's collapseWarning field.
## Pass elapsed_ms < 0 if the snapshot omits elapsedMs; local frame delta then drives progress.
func set_warning(warning: Variant, elapsed_ms: int = -1) -> void:
	if not (warning is Dictionary) or _map_size == Vector2i.ZERO:
		clear_warning()
		return
	var raw_current: Variant = warning.get("currentInset")
	var raw_next: Variant = warning.get("nextInset")
	if not _is_non_negative_int(raw_current) or not _is_non_negative_int(raw_next):
		clear_warning()
		return
	var current_inset := int(raw_current)
	var next_inset := int(raw_next)
	if not _is_valid_band(current_inset, next_inset):
		clear_warning()
		return

	var is_new := (
		not _active
		or current_inset != _current_inset
		or next_inset != _next_inset
	)
	_active = true
	_current_inset = current_inset
	_next_inset = next_inset
	if is_new:
		_update_warning_geometry()
		_start_elapsed_ms = elapsed_ms
		_has_server_clock = false
		_target_progress = 0.0
		_progress = 0.0
		_anim_time = 0.0
		# Start on the bright half of the flash so the warning reads immediately on frame 0.
		_flash_phase = PI * 0.5
		_since_redraw = 0.0
		queue_redraw()
	elif elapsed_ms >= 0:
		if _start_elapsed_ms < 0:
			_start_elapsed_ms = elapsed_ms
		elif elapsed_ms > _start_elapsed_ms:
			_has_server_clock = true
			_target_progress = clampf(
				float(elapsed_ms - _start_elapsed_ms) / (WARNING_DURATION_SEC * 1000.0),
				0.0,
				1.0
			)

	if not visible:
		show()
		queue_redraw()
	set_process(true)


## Hides the warning overlay and stops per-frame animation work.
func clear_warning() -> void:
	if not _active and not visible:
		return
	_active = false
	_current_inset = 0
	_next_inset = 0
	_current_threshold_sq = 0
	_next_threshold_sq = 0
	_start_elapsed_ms = -1
	_has_server_clock = false
	_target_progress = 0.0
	_progress = 0.0
	_anim_time = 0.0
	_flash_phase = 0.0
	_since_redraw = 0.0
	_drawn_bounds = Rect2i()
	_island_band = null
	# Detach from the cached masks. Clearing them in place erases the next wave's starting land.
	_current_safe_mask = PackedByteArray()
	_next_safe_mask = PackedByteArray()
	hide()
	set_process(_has_pending_island_band())


func is_warning_active() -> bool:
	return _active


func is_island_shaped() -> bool:
	return not _island_dist_sq.is_empty()


func get_island_dist_sq() -> PackedInt32Array:
	return _island_dist_sq


func get_current_threshold_sq() -> int:
	return _current_threshold_sq


func get_next_threshold_sq() -> int:
	return _next_threshold_sq


func get_current_safe_mask() -> PackedByteArray:
	return _current_safe_mask


func get_next_safe_mask() -> PackedByteArray:
	return _next_safe_mask


func get_island_band() -> IslandBand:
	return _island_band


func get_current_inset() -> int:
	return _current_inset


func get_next_inset() -> int:
	return _next_inset


func get_progress() -> float:
	return _progress


## Returns the shaped flash intensity in [0.0, 1.0] for the current animation frame.
func get_flash_strength() -> float:
	if not _active:
		return 0.0
	var raw := 0.5 + 0.5 * sin(_flash_phase)
	return smoothstep(0.22, 0.78, raw)


func is_flash_on() -> bool:
	return get_flash_strength() >= 0.5


## Returns true if tile is inside the active warning band and has not already collapsed into a hole.
func is_tile_warning(tile: Vector2i) -> bool:
	if not _active:
		return false
	if tile.x < 0 or tile.y < 0 or tile.x >= _map_size.x or tile.y >= _map_size.y:
		return false
	var idx := tile.y * _map_size.x + tile.x
	if idx < 0 or idx >= _tile_bytes.size() or _tile_bytes[idx] == BYTE_HOLE:
		return false
	return _is_index_in_band(tile.x, tile.y, idx)


## Returns true if tile will remain safe after the active warning wave collapses.
func is_tile_safe_after_wave(tile: Vector2i) -> bool:
	if not _active or tile.x < 0 or tile.y < 0 or tile.x >= _map_size.x or tile.y >= _map_size.y:
		return false
	var idx := tile.y * _map_size.x + tile.x
	if is_island_shaped():
		return idx < _next_safe_mask.size() and _next_safe_mask[idx] == 1
	return (
		tile.x >= _next_inset
		and tile.y >= _next_inset
		and tile.x < _map_size.x - _next_inset
		and tile.y < _map_size.y - _next_inset
	)


## Returns remaining seconds in [0.0, WARNING_DURATION_SEC] for the active warning wave.
func get_remaining_seconds() -> float:
	if not _active:
		return 0.0
	return maxf(0.0, (1.0 - _progress) * WARNING_DURATION_SEC)


## Returns the nearest Chebyshev distance in tiles from tile to any active warning tile
## (0 when tile itself is in danger, or AUDIO_SCAN_MAX_RADIUS + 1 when farther away).
func distance_to_warning_band(tile: Vector2i, max_radius: int = AUDIO_SCAN_MAX_RADIUS) -> int:
	if not _active or _map_size == Vector2i.ZERO:
		return max_radius + 1
	if is_tile_warning(tile):
		return 0
	# Walk each ring's edges by index, clipped to the board, instead of testing every cell through is_tile_warning().
	var w := _map_size.x
	var h := _map_size.y
	for r in range(1, max_radius + 1):
		var x0 := tile.x - r
		var x1 := tile.x + r
		var y0 := tile.y - r
		var y1 := tile.y + r
		if x0 < 0 and y0 < 0 and x1 >= w and y1 >= h:
			break
		var cx0 := maxi(x0, 0)
		var cx1 := mini(x1, w - 1)
		if y0 >= 0 and y0 < h and _row_has_warning(y0, cx0, cx1):
			return r
		if y1 >= 0 and y1 < h and _row_has_warning(y1, cx0, cx1):
			return r
		var cy0 := maxi(y0 + 1, 0)
		var cy1 := mini(y1 - 1, h - 1)
		if x0 >= 0 and x0 < w and _column_has_warning(x0, cy0, cy1):
			return r
		if x1 >= 0 and x1 < w and _column_has_warning(x1, cy0, cy1):
			return r
	return max_radius + 1


func _row_has_warning(y: int, x0: int, x1: int) -> bool:
	var row := y * _map_size.x
	if _has_island_masks():
		return _island_span_has_warning(row + x0, row + x1, 1)
	for x in range(x0, x1 + 1):
		if _is_warning_index(x, y, row + x):
			return true
	return false


func _column_has_warning(x: int, y0: int, y1: int) -> bool:
	if _has_island_masks():
		return _island_span_has_warning(y0 * _map_size.x + x, y1 * _map_size.x + x, _map_size.x)
	for y in range(y0, y1 + 1):
		if _is_warning_index(x, y, y * _map_size.x + x):
			return true
	return false


func _has_island_masks() -> bool:
	var total := _map_size.x * _map_size.y
	return (
		is_island_shaped() and _tile_bytes.size() == total
		and _current_safe_mask.size() == total and _next_safe_mask.size() == total
	)


# Whether any tile index from first to last, stepping by step, is a warning tile on the island.
func _island_span_has_warning(first: int, last: int, step: int) -> bool:
	var current := _current_safe_mask
	var next := _next_safe_mask
	var bytes := _tile_bytes
	for idx in range(first, last + 1, step):
		if current[idx] == 1 and next[idx] == 0 and bytes[idx] != BYTE_HOLE:
			return true
	return false


# is_tile_warning() for a tile already known to be on the board.
func _is_warning_index(x: int, y: int, idx: int) -> bool:
	if idx >= _tile_bytes.size() or _tile_bytes[idx] == BYTE_HOLE:
		return false
	return _is_index_in_band(x, y, idx)


## Finds the best escape direction from start_tile to the nearest safe walkable tile.
## Pass 1 avoids solid walls, crates and active bomb/explosion hazard_cells.
## Pass 2 relaxes hazard_cells if a bomb temporarily crosses every open corridor.
## Pass 3 checks if blasting through a breakable crate ('+') opens a path to safety.
func find_escape_route(start_tile: Vector2i, hazard_cells: Dictionary = {}) -> Dictionary:
	if not _active or not is_tile_warning(start_tile):
		return {
			"status": EscapeStatus.SAFE,
			"direction": Vector2i.ZERO,
			"steps": 0,
			"target": start_tile,
			"avoids_hazard": true,
		}
	if not hazard_cells.is_empty():
		var safe_route := _bfs_escape(start_tile, hazard_cells, false)
		if not safe_route.is_empty():
			return safe_route
	var open_route := _bfs_escape(start_tile, {}, false)
	if not open_route.is_empty():
		open_route["avoids_hazard"] = hazard_cells.is_empty()
		return open_route
	var crate_route := _bfs_escape(start_tile, {}, true)
	if not crate_route.is_empty():
		crate_route["status"] = EscapeStatus.BLOCKED_CRATE
		crate_route["avoids_hazard"] = false
		return crate_route
	return {
		"status": EscapeStatus.TRAPPED,
		"direction": Vector2i.ZERO,
		"steps": -1,
		"target": Vector2i(-1, -1),
		"avoids_hazard": false,
	}


func _is_walkable_byte(tile_byte: int) -> bool:
	return tile_byte != 0 and tile_byte != BYTE_SOLID and tile_byte != BYTE_BREAKABLE and tile_byte != BYTE_HOLE


func _bfs_escape(start_tile: Vector2i, hazard_cells: Dictionary, allow_crates: bool) -> Dictionary:
	var w := _map_size.x
	var h := _map_size.y
	if w <= 0 or h <= 0 or _tile_bytes.size() != w * h:
		return {}
	var start_idx := start_tile.y * w + start_tile.x
	var visited: Dictionary[int, bool] = {start_idx: true}
	# Queue entries: [tile_x, tile_y, first_dir_index, steps].
	# When allow_crates is true, open floor steps expand before crate-breaking steps (0-1 style).
	var open_q: Array[Vector4i] = []
	var crate_q: Array[Vector4i] = []
	for dir_i in range(DIRECTIONS.size()):
		var next: Vector2i = start_tile + DIRECTIONS[dir_i]
		if next.x < 0 or next.y < 0 or next.x >= w or next.y >= h:
			continue
		var nidx := next.y * w + next.x
		var b := _tile_bytes[nidx]
		if b == BYTE_SOLID or b == BYTE_HOLE:
			continue
		var is_crate := b == BYTE_BREAKABLE
		if is_crate and not allow_crates:
			continue
		if not is_crate and not _is_walkable_byte(b):
			continue
		if not hazard_cells.is_empty() and hazard_cells.has(next):
			continue
		visited[nidx] = true
		var node := Vector4i(next.x, next.y, dir_i, 1)
		if is_crate:
			crate_q.append(node)
		else:
			open_q.append(node)

	var open_head := 0
	var crate_head := 0
	var expanded := 0
	while (open_head < open_q.size() or crate_head < crate_q.size()) and expanded < ESCAPE_BFS_MAX_VISITED:
		var cur: Vector4i
		if open_head < open_q.size():
			cur = open_q[open_head]
			open_head += 1
		else:
			cur = crate_q[crate_head]
			crate_head += 1
		expanded += 1
		var tile := Vector2i(cur.x, cur.y)
		if is_tile_safe_after_wave(tile):
			return {
				"status": EscapeStatus.CLEAR,
				"direction": DIRECTIONS[cur.z],
				"steps": cur.w,
				"target": tile,
				"avoids_hazard": true,
			}
		for dir_i in range(DIRECTIONS.size()):
			var next: Vector2i = tile + DIRECTIONS[dir_i]
			if next.x < 0 or next.y < 0 or next.x >= w or next.y >= h:
				continue
			var nidx := next.y * w + next.x
			if visited.has(nidx):
				continue
			var b := _tile_bytes[nidx]
			if b == BYTE_SOLID or b == BYTE_HOLE:
				continue
			var is_crate := b == BYTE_BREAKABLE
			if is_crate and not allow_crates:
				continue
			if not is_crate and not _is_walkable_byte(b):
				continue
			if not hazard_cells.is_empty() and hazard_cells.has(next):
				continue
			visited[nidx] = true
			var node := Vector4i(next.x, next.y, cur.z, cur.w + 1)
			if is_crate:
				crate_q.append(node)
			else:
				open_q.append(node)
	return {}


func get_crack_texture() -> Texture2D:
	return _ensure_crack_texture()


func _is_index_in_band(x: int, y: int, idx: int) -> bool:
	if is_island_shaped():
		return (
			idx < _current_safe_mask.size()
			and idx < _next_safe_mask.size()
			and _current_safe_mask[idx] == 1
			and _next_safe_mask[idx] == 0
		)
	if x < _current_inset or y < _current_inset or x >= _map_size.x - _current_inset or y >= _map_size.y - _current_inset:
		return false
	return not (x >= _next_inset and y >= _next_inset and x < _map_size.x - _next_inset and y < _map_size.y - _next_inset)


func _draw() -> void:
	if not _active or _map_size == Vector2i.ZERO or _tile_bytes.size() != _map_size.x * _map_size.y:
		return

	var progress := _progress
	var flash := get_flash_strength()
	var ts := _tile_size
	var art_scale := ts.y / float(ArtStyle.TILE_SIZE)
	var w := _map_size.x
	var total := w * _map_size.y

	var bounds := _visible_tile_bounds(1)
	_drawn_bounds = bounds
	var x_start := bounds.position.x
	var x_end := bounds.end.x
	var y_start := bounds.position.y
	var y_end := bounds.end.y
	var island_shaped := is_island_shaped()
	var current_mask := _current_safe_mask
	var next_mask := _next_safe_mask
	if island_shaped:
		if current_mask.size() != total or next_mask.size() != total:
			return
	else:
		x_start = maxi(x_start, _current_inset)
		x_end = mini(x_end, _map_size.x - _current_inset)
		y_start = maxi(y_start, _current_inset)
		y_end = mini(y_end, _map_size.y - _current_inset)
	if x_start >= x_end or y_start >= y_end:
		return
	_ensure_tile_tables()
	var band_sides := PackedByteArray()
	if island_shaped and _island_band != null and _island_band.safe_sides.size() == total:
		band_sides = _island_band.safe_sides

	var crack_tex := _ensure_crack_texture()
	var cell_px := float(ArtStyle.TILE_SIZE)
	# Underlay the warning symbols with a calm, continuous danger tint (capped at 2 Hz pulse)
	# plus gradual darkening across the three collapse phases so urgency reads without harsh strobing.
	var fill := FLASH_COLOR_EARLY.lerp(FLASH_COLOR_URGENT, progress)
	fill.a = lerpf(0.36, 0.56, progress) + flash * 0.08
	var darken_alpha := lerpf(0.06, 0.24, smoothstep(0.0, 0.85, progress))
	var darken := Color(PALETTE.hole.r, PALETTE.hole.g, PALETTE.hole.b, darken_alpha)
	var combined_tint := darken.blend(fill)
	var phase2 := smoothstep(PHASE2_FRACTURE_PROGRESS, 0.75, progress)
	var phase3 := progress >= PHASE3_SUBSIDE_PROGRESS
	var show_wall_cracks := progress >= WALL_CRACK_PROGRESS

	# Collect visible warning tiles once, then draw in separate single-state passes to preserve 2D GPU batching:
	# 1) untextured tint + shear edges, 2) crack_tex fractures, 3) _markers edges/arrows/signs, 4) untextured pebbles/dust.
	var vis_x := PackedInt32Array()
	var vis_y := PackedInt32Array()
	var vis_idx := PackedInt32Array()
	var vis_walkable := PackedByteArray()
	var vis_stage := PackedInt32Array()
	var vis_shift := PackedVector2Array()
	var vis_hash := PackedFloat32Array()
	var vis_drop := PackedFloat32Array()

	# Pass 1: untextured danger tint, merged into one rectangle per horizontal run of warning tiles.
	for y in range(y_start, y_end):
		var row_offset := y * w
		var py := _origin.y + y * ts.y
		var run_start := -1
		for x in range(x_start, x_end + 1):
			var in_band := false
			var idx := row_offset + x
			if x < x_end and _tile_bytes[idx] != BYTE_HOLE:
				if island_shaped:
					in_band = current_mask[idx] == 1 and next_mask[idx] == 0
				else:
					in_band = _is_index_in_band(x, y, idx)
			if not in_band:
				if run_start >= 0:
					draw_rect(Rect2(_origin.x + run_start * ts.x, py, (x - run_start) * ts.x, ts.y), combined_tint, true)
					run_start = -1
				continue
			if run_start < 0:
				run_start = x
			var b := _tile_bytes[idx]
			var inward := _band_inward_ratio(x, y, idx)
			var th := _tile_hash_table[idx]
			var slab_shift := Vector2.ZERO
			var drop_px := 0.0
			if phase3:
				var subside := clampf((progress - PHASE3_SUBSIDE_PROGRESS - inward * 0.1) / 0.12, 0.0, 1.0)
				if subside > 0.0:
					slab_shift.y += art_scale * floorf(subside * 3.0)
					# Expose a rocky cliff drop only along real shear edges (below safe ground or where outer slabs sink faster).
					var above_in_band := y > 0 and _tile_bytes[idx - w] != BYTE_HOLE and _is_index_in_band(x, y - 1, idx - w)
					var shear := subside
					if above_in_band:
						var above_inward := _band_inward_ratio(x, y - 1, idx - w)
						var above_subside := clampf((progress - PHASE3_SUBSIDE_PROGRESS - above_inward * 0.1) / 0.12, 0.0, 1.0)
						shear = maxf(0.0, subside - above_subside)
					if shear >= 0.25 or (not above_in_band and y > 0 and is_tile_safe_after_wave(Vector2i(x, y - 1))):
						drop_px = art_scale * clampf(ceilf(shear * 3.0), 1.0, 3.0)
			elif phase2 > 0.0 and th > 0.45:
				# Subtle tectonic height step between fracturing tiles.
				var settle := 1.0 if sin(_anim_time * 6.0 + th * TAU) > 0.25 else 0.0
				slab_shift.y += art_scale * settle * (1.0 if th > 0.7 else -0.5)
			var walkable := _is_walkable_byte(b)
			var stage := _crack_stage_from_hash(progress, th, inward) if (walkable or show_wall_cracks) else -1
			vis_x.append(x)
			vis_y.append(y)
			vis_idx.append(idx)
			vis_walkable.append(1 if walkable else 0)
			vis_stage.append(stage)
			vis_shift.append(slab_shift)
			vis_hash.append(th)
			vis_drop.append(drop_px)

	var vis_count := vis_x.size()
	if vis_count == 0:
		return

	# Phase 3 shear-edge drops, over the tint and still in the untextured batch.
	if phase3:
		for i in range(vis_count):
			var drop_px := vis_drop[i]
			if drop_px <= 0.0:
				continue
			var px := _origin.x + vis_x[i] * ts.x
			var py := _origin.y + vis_y[i] * ts.y
			draw_rect(Rect2(px, py, ts.x, drop_px), ABYSS_GAP_COLOR, true)
			draw_rect(Rect2(px, py + drop_px, ts.x, art_scale), Color(CLIFF_LIP_COLOR, 0.78), true)

	# Pass 2: fracture atlas (single texture batch).
	for i in range(vis_count):
		var stage := vis_stage[i]
		if stage < 0:
			continue
		var pos := _origin + Vector2(vis_x[i], vis_y[i]) * ts + vis_shift[i]
		var col := _crack_variant[vis_idx[i]]
		var src := Rect2(col * cell_px, stage * cell_px, cell_px, cell_px)
		draw_texture_rect_region(crack_tex, Rect2(pos, ts), src)

	# Pass 3: chipped boundaries, exit arrows, and warning signs (single texture batch).
	var arrow_step := art_scale * float(ARROW_STEPS[int(_anim_time * 10.0) % ARROW_STEPS.size()])
	var sign_lift := Vector2.UP * art_scale * roundf(0.5 + 0.5 * sin(_anim_time * 5.0))
	for i in range(vis_count):
		var x := vis_x[i]
		var y := vis_y[i]
		var pos := _origin + Vector2(x, y) * ts
		var tile := Vector2i(x, y)
		var sides := band_sides[vis_idx[i]] if not band_sides.is_empty() else _safe_sides(tile)
		if sides:
			for dir_i in range(DIRECTIONS.size()):
				if sides & (1 << dir_i):
					var edge := Rect2((5 + dir_i) * cell_px, 0, cell_px, cell_px)
					draw_texture_rect_region(_markers, Rect2(pos, ts), edge, Color(1, 1, 1, 0.72))
		if vis_walkable[i] == 1:
			var direction := _exit_direction(tile, sides) if sides else -1
			if direction >= 0:
				var offset := Vector2(DIRECTIONS[direction]) * arrow_step
				var arrow := Rect2((direction + 1) * cell_px, 0, cell_px, cell_px)
				draw_texture_rect_region(_markers, Rect2(pos + offset, ts), arrow, Color(1, 1, 1, 0.88))
				continue
			if not sides and (x + 3 * y) % 16 == 0:
				draw_texture_rect_region(_markers, Rect2(pos + sign_lift, ts), Rect2(0, 0, cell_px, cell_px), Color(1, 1, 1, 0.85))

	# Pass 4: untextured localized pebbles and dust wisps (single untextured batch).
	for i in range(vis_count):
		var stage := vis_stage[i]
		if stage < 1:
			continue
		var x := vis_x[i]
		var y := vis_y[i]
		var pos := _origin + Vector2(x, y) * ts + vis_shift[i]
		var th := vis_hash[i]
		if ((x * 7 + y * 13) & 3) == 0:
			_draw_warning_pebble(pos, ts, art_scale, th, progress)
		if phase2 > 0.0 and stage >= 3 and ((x * 5 + y * 11) % 5) == 0:
			_draw_warning_dust(pos, ts, art_scale, th, phase2)


# Each bit represents one side of a warning tile, clockwise from the top.
func _safe_sides(tile: Vector2i) -> int:
	if _island_band != null and _active and tile.x >= 0 and tile.y >= 0 and tile.x < _map_size.x and tile.y < _map_size.y:
		var idx := tile.y * _map_size.x + tile.x
		if idx < _island_band.safe_sides.size() and _is_index_in_band(tile.x, tile.y, idx):
			return _island_band.safe_sides[idx]
	var sides := 0
	for i in range(DIRECTIONS.size()):
		if is_tile_safe_after_wave(tile + DIRECTIONS[i]):
			sides |= 1 << i
	return sides


# Mark only crossings between open walkable floor tiles (including uncovered power-ups). A safe wall is not an exit.
func _exit_direction(tile: Vector2i, sides: int) -> int:
	for i in range(DIRECTIONS.size()):
		if not (sides & (1 << i)):
			continue
		var next: Vector2i = tile + DIRECTIONS[i]
		if not _is_walkable_byte(_tile_bytes[next.y * _map_size.x + next.x]):
			continue
		# Space arrows along long shores, but keep a marker at isolated crossings.
		var along: Vector2i = DIRECTIONS[(i + 1) % 4]
		var lane := tile.x if along.x != 0 else tile.y
		if lane % 2 == 1 and (
			_has_crossing(tile + along, i) or _has_crossing(tile - along, i)
		):
			continue
		return i
	return -1


func _has_crossing(tile: Vector2i, direction: int) -> bool:
	var next: Vector2i = tile + DIRECTIONS[direction]
	return is_tile_warning(tile) and is_tile_safe_after_wave(next) \
		and _is_walkable_byte(_tile_bytes[tile.y * _map_size.x + tile.x]) \
		and _is_walkable_byte(_tile_bytes[next.y * _map_size.x + next.x])


static func _build_markers() -> ImageTexture:
	var cell := ArtStyle.TILE_SIZE
	var atlas := Image.create(cell * 9, cell, false, Image.FORMAT_RGBA8)
	var colors := {"#": PALETTE.ink, "H": PALETTE.yellow_light, "Y": PALETTE.yellow,
		"D": PALETTE.yellow_dark, "W": PALETTE.text, "L": PALETTE.yellow_light}
	for pattern in [WARNING_SIGN, EXIT_ARROW, CHIPPED_EDGE]:
		var icon := Image.create(cell, cell, false, Image.FORMAT_RGBA8)
		var top := 0 if pattern == CHIPPED_EDGE else (cell - int(pattern.size())) >> 1
		for y in range(pattern.size()):
			for x in range(cell):
				var pixel: String = pattern[y][x]
				if pixel != ".":
					icon.set_pixel(x, y + top, colors[pixel])
		if pattern == WARNING_SIGN:
			atlas.blit_rect(icon, Rect2i(0, 0, cell, cell), Vector2i.ZERO)
		else:
			var first := 1 if pattern == EXIT_ARROW else 5
			for i in range(4):
				atlas.blit_rect(icon, Rect2i(0, 0, cell, cell), Vector2i((i + first) * cell, 0))
				icon.rotate_90(CLOCKWISE)
	return ImageTexture.create_from_image(atlas)


func _update_warning_geometry() -> void:
	var cur := _current_inset * ISLAND_INSET_SCALE
	var nxt := _next_inset * ISLAND_INSET_SCALE
	_current_threshold_sq = cur * cur
	_next_threshold_sq = nxt * nxt
	if is_island_shaped():
		_band_outer_dist = float(cur) / 100.0
		_band_inner_dist = maxf(_band_outer_dist + 1.0, float(nxt) / 100.0)
		_island_band = _get_island_band(_current_inset, _next_inset)
		_current_safe_mask = _safe_mask(_current_inset)
		_next_safe_mask = _safe_mask(_next_inset)
		return
	_band_outer_dist = float(_current_inset)
	_band_inner_dist = maxf(_band_outer_dist + 1.0, float(_next_inset - 1))
	_island_band = null
	# Detach from the cached masks. Clearing them in place erases the next wave's starting land.
	_current_safe_mask = PackedByteArray()
	_next_safe_mask = PackedByteArray()


## Normalized inward position of a warning tile: 0.0 at the outer coast/edge, 1.0 next to safe ground.
func _band_inward_ratio(x: int, y: int, idx: int) -> float:
	var dist := 0.0
	if is_island_shaped():
		dist = _island_dist[idx] if idx < _island_dist.size() else sqrt(float(_island_dist_sq[idx]))
	else:
		dist = float(mini(mini(x, _map_size.x - 1 - x), mini(y, _map_size.y - 1 - y)))
	return clampf((dist - _band_outer_dist) / maxf(1.0, _band_inner_dist - _band_outer_dist), 0.0, 1.0)


func _draw_warning_pebble(pos: Vector2, ts: Vector2, art_scale: float, th: float, progress: float) -> void:
	var cycle := fposmod(_anim_time * (1.35 + th * 0.7) + th * 3.7, 1.0)
	if cycle > 0.42:
		return
	var u := cycle / 0.42
	var hop := 4.0 * u * (1.0 - u)
	var px := pos.x + (ts.x * (0.25 + th * 0.5) + (th - 0.5) * art_scale * 4.0 * u)
	var py := pos.y + ts.y * (0.35 + fposmod(th * 5.3, 0.45)) - hop * art_scale * (2.0 + progress * 2.5)
	var at := Vector2(px, py).snapped(Vector2.ONE * art_scale)
	var pebble_size := art_scale * (2.0 if progress >= PHASE2_FRACTURE_PROGRESS else 1.0)
	var alpha := (1.0 - u * 0.5) * (0.55 + progress * 0.35)
	draw_rect(Rect2(at, Vector2(pebble_size, pebble_size)), Color(PALETTE.ink, alpha), true)
	draw_rect(Rect2(at, Vector2(art_scale, art_scale)), Color(PALETTE.key_dark, alpha), true)


func _draw_warning_dust(pos: Vector2, ts: Vector2, art_scale: float, th: float, phase2: float) -> void:
	var cycle := fposmod(_anim_time * (0.85 + th * 0.45) + th * 5.1, 1.0)
	var at := (pos + Vector2(
		ts.x * (0.3 + th * 0.4) + (th - 0.5) * art_scale * 3.0 * cycle,
		ts.y * (0.65 - 0.42 * cycle)
	)).snapped(Vector2.ONE * art_scale)
	var radius := art_scale * (1.0 if cycle < 0.5 else 2.0)
	var alpha := phase2 * 0.42 * sin(cycle * PI)
	if alpha <= 0.02:
		return
	draw_rect(Rect2(at - Vector2(radius, art_scale * 0.5), Vector2(radius * 2.0, art_scale)), Color(PALETTE.key, alpha), true)


func _safe_mask(inset: int) -> PackedByteArray:
	if not _safe_masks.has(inset):
		_safe_masks[inset] = build_island_safe_mask(_map_size, _island_solid, _island_dist_sq, inset, _symmetric_final)
	return _safe_masks[inset]


func _get_island_band(current: int, next: int) -> IslandBand:
	var key := Vector2i(current, next)
	if _island_bands.has(key):
		return _island_bands[key]
	var current_mask := _safe_mask(current)
	var next_mask := _safe_mask(next)
	var band := IslandBand.new()
	var w := _map_size.x
	var h := _map_size.y
	# White luminance plus alpha for the tinted minimap overlays.
	var band_pixels := PackedByteArray()
	var border_pixels := PackedByteArray()
	band_pixels.resize(w * h * 2)
	border_pixels.resize(w * h * 2)
	var safe_sides := PackedByteArray()
	safe_sides.resize(w * h)
	for y in range(h):
		var row := y * w
		for x in range(w):
			var idx := row + x
			if next_mask[idx] == 0:
				if current_mask[idx] != 0:
					band_pixels[idx * 2] = 255
					band_pixels[idx * 2 + 1] = 255
					# Sides in DIRECTIONS order: up, right, down, left.
					safe_sides[idx] = (
						(1 if y > 0 and next_mask[idx - w] == 1 else 0)
						| (2 if x + 1 < w and next_mask[idx + 1] == 1 else 0)
						| (4 if y + 1 < h and next_mask[idx + w] == 1 else 0)
						| (8 if x > 0 and next_mask[idx - 1] == 1 else 0)
					)
				continue
			var top := y == 0 or next_mask[idx - w] == 0
			var bottom := y + 1 == h or next_mask[idx + w] == 0
			var left := x == 0 or next_mask[idx - 1] == 0
			var right := x + 1 == w or next_mask[idx + 1] == 0
			if not (top or bottom or left or right):
				continue
			border_pixels[idx * 2] = 255
			border_pixels[idx * 2 + 1] = 255
	band.minimap_band = ImageTexture.create_from_image(Image.create_from_data(w, h, false, Image.FORMAT_LA8, band_pixels))
	band.minimap_border = ImageTexture.create_from_image(Image.create_from_data(w, h, false, Image.FORMAT_LA8, border_pixels))
	band.safe_sides = safe_sides
	_island_bands[key] = band
	return band


func _is_valid_band(current_inset: int, next_inset: int) -> bool:
	return (
		current_inset >= 0
		and next_inset > current_inset
		and next_inset * 2 < mini(_map_size.x, _map_size.y)
	)


func _visible_tile_bounds(pad: int = 1) -> Rect2i:
	var viewport := get_viewport()
	if viewport == null:
		return Rect2i(Vector2i.ZERO, _map_size)
	var inv := get_global_transform_with_canvas().affine_inverse()
	var vp_size := viewport.get_visible_rect().size
	var top_left := inv * Vector2.ZERO
	var bottom_right := inv * vp_size
	var x0 := clampi(floori((top_left.x - _origin.x) / _tile_size.x) - pad, 0, _map_size.x)
	var y0 := clampi(floori((top_left.y - _origin.y) / _tile_size.y) - pad, 0, _map_size.y)
	var x1 := clampi(ceili((bottom_right.x - _origin.x) / _tile_size.x) + pad, 0, _map_size.x)
	var y1 := clampi(ceili((bottom_right.y - _origin.y) / _tile_size.y) + pad, 0, _map_size.y)
	return Rect2i(x0, y0, maxi(0, x1 - x0), maxi(0, y1 - y0))


static func _flash_frequency_hz(progress: float) -> float:
	if progress < URGENT_PROGRESS:
		return lerpf(FLASH_FREQ_START_HZ, FLASH_FREQ_URGENT_HZ, progress / URGENT_PROGRESS)
	return lerpf(FLASH_FREQ_URGENT_HZ, FLASH_FREQ_END_HZ, (progress - URGENT_PROGRESS) / (1.0 - URGENT_PROGRESS))


func _ensure_crack_texture() -> Texture2D:
	if _crack_texture != null:
		return _crack_texture
	_crack_texture = build_crack_texture()
	return _crack_texture


static func crack_stage_for(progress: float, x: int, y: int, inward_ratio: float = 0.5) -> int:
	return _crack_stage_from_hash(progress, _tile_hash(x, y), inward_ratio)


static func _crack_stage_from_hash(progress: float, tile_hash: float, inward_ratio: float) -> int:
	# Outer tiles begin fracturing earlier so cracks creep inward from the coast, while all tiles finish before the drop.
	var delay := inward_ratio * 0.18 + tile_hash * 0.16 - 0.06
	return clampi(floori((progress - delay) * 8.0), -1, CRACK_STAGES - 1)


static func crack_variant_for(x: int, y: int) -> int:
	# Each shared side has a single owner, so adjacent tiles agree on where to split.
	var here := hash(Vector2i(x, y)) >> 12
	var right := hash(Vector2i(x + 1, y)) >> 12
	var below := hash(Vector2i(x, y + 1)) >> 12
	return (here & 1) | (right & 2) | ((below & 1) << 2) | ((here & 2) << 2) | (here & 16)


## crack_variant_for() for every tile of a board, row by row. Hashes each corner once instead of three times.
static func build_crack_variants(map_size: Vector2i) -> PackedByteArray:
	var w := map_size.x
	var h := map_size.y
	var variants := PackedByteArray()
	if w <= 0 or h <= 0:
		return variants
	variants.resize(w * h)
	# One extra column and row: each tile also reads its right and lower neighbour.
	var stride := w + 1
	var hashes := PackedInt32Array()
	hashes.resize(stride * (h + 1))
	for y in range(h + 1):
		for x in range(stride):
			hashes[y * stride + x] = hash(Vector2i(x, y)) >> 12
	for y in range(h):
		for x in range(w):
			var here := hashes[y * stride + x]
			var right := hashes[y * stride + x + 1]
			var below := hashes[(y + 1) * stride + x]
			variants[y * w + x] = (here & 1) | (right & 2) | ((below & 1) << 2) | ((here & 2) << 2) | (here & 16)
	return variants


## _tile_hash() for every tile of a board, row by row.
static func build_tile_hashes(map_size: Vector2i) -> PackedFloat32Array:
	var hashes := PackedFloat32Array()
	if map_size.x <= 0 or map_size.y <= 0:
		return hashes
	hashes.resize(map_size.x * map_size.y)
	for y in range(map_size.y):
		var row := y * map_size.x
		for x in range(map_size.x):
			hashes[row + x] = _tile_hash(x, y)
	return hashes


## The crack variant of each tile (crack_variant_for()), by tile index, for the current board.
func get_crack_variants() -> PackedByteArray:
	_ensure_tile_tables()
	return _crack_variant


## The distance in tiles from the ocean of each island tile, by tile index, or an empty array on a rectangular board.
func get_island_dist() -> PackedFloat64Array:
	_ensure_tile_tables()
	return _island_dist


func _build_tile_tables() -> void:
	if _map_size != _shared_tables_size:
		_shared_tables_size = _map_size
		_shared_crack_variant = build_crack_variants(_map_size)
		_shared_tile_hash = build_tile_hashes(_map_size)
	_crack_variant = _shared_crack_variant
	_tile_hash_table = _shared_tile_hash
	if _island_dist_sq.is_empty():
		_island_dist = PackedFloat64Array()
		return
	if _island_dist_sq != _shared_dist_source:
		var dist := PackedFloat64Array()
		dist.resize(_island_dist_sq.size())
		for i in range(_island_dist_sq.size()):
			dist[i] = sqrt(float(_island_dist_sq[i]))
		_shared_dist_source = _island_dist_sq
		_shared_dist = dist
	_island_dist = _shared_dist


func _ensure_tile_tables() -> void:
	var total := _map_size.x * _map_size.y
	if _crack_variant.size() != total or _tile_hash_table.size() != total \
			or _island_dist.size() != (0 if _island_dist_sq.is_empty() else _island_dist_sq.size()):
		_build_tile_tables()


static func build_crack_texture() -> Texture2D:
	var cell := ArtStyle.TILE_SIZE
	var img := Image.create(cell * CRACK_COLUMNS, cell * CRACK_STAGES, false, Image.FORMAT_RGBA8)
	for col in range(CRACK_COLUMNS):
		for stage in range(CRACK_STAGES):
			var origin := Vector2i(col * cell, stage * cell)
			var pixels: Array[Vector2i] = []
			for side in range(4):
				if not (col & (1 << side)):
					continue
				var path: Array = CRACK_PATHS[((col >> 4) + side) % 2]
				for step in range(mini(3 + stage * 2, path.size())):
					var point: Vector2i = Vector2i(7, 7) + path[step]
					for turn in range(side):
						point = Vector2i(cell - 1 - point.y, point.x)
					# Opposite sides meet at pixel 7 on both sides of a shared edge.
					if step == path.size() - 1:
						if side == 2:
							point.x = 7
						elif side == 3:
							point.y = 7
					pixels.append(point)
					# Open the seam from the junction outwards in the last two frames.
					if stage >= 4 and step < (stage - 3) * 3:
						pixels.append(point + Vector2i.RIGHT)
			for point in pixels:
				if point.y + 1 < cell and (point.x + point.y + col) % 3 != 0:
					img.set_pixelv(origin + point + Vector2i.DOWN, Color(PALETTE.yellow_light, 0.35 + stage * 0.08))
			for point in pixels:
				var seam_color := PALETTE.hole if stage >= 4 and point.x > 1 and point.x < cell - 2 and point.y > 1 and point.y < cell - 2 else WALL_CRACK_COLOR
				img.set_pixelv(origin + point, Color(seam_color, minf(1.0, 0.52 + stage * 0.13)))
	return ImageTexture.create_from_image(img)


## Builds a 0/1 mask of static '#' walls from row strings.
static func build_solid_mask(rows: Array[String]) -> PackedByteArray:
	if rows.is_empty() or rows[0].is_empty():
		return PackedByteArray()
	var h := rows.size()
	var w := rows[0].length()
	var solid := PackedByteArray()
	solid.resize(w * h)
	for y in range(h):
		var row := rows[y]
		var offset := y * w
		for x in range(w):
			if row.unicode_at(x) == BYTE_SOLID:
				solid[offset + x] = 1
	return solid


## Exact integer squared Euclidean distance from exterior ocean ('#' connected to map borders).
## Matches server/src/combat.js buildIslandDistSq() bit-for-bit using pure integer arithmetic.
static func build_island_dist_sq(rows: Array[String]) -> PackedInt32Array:
	if rows.is_empty() or rows[0].is_empty():
		return PackedInt32Array()
	var h := rows.size()
	var w := rows[0].length()
	var total := w * h
	var solid := build_solid_mask(rows)

	var ocean := PackedByteArray()
	ocean.resize(total)
	var queue := PackedInt32Array()
	for x in range(w):
		if solid[x] == 1:
			ocean[x] = 1
			queue.append(x)
		var bottom := (h - 1) * w + x
		if solid[bottom] == 1 and ocean[bottom] == 0:
			ocean[bottom] = 1
			queue.append(bottom)
	for y in range(1, h - 1):
		var left := y * w
		if solid[left] == 1 and ocean[left] == 0:
			ocean[left] = 1
			queue.append(left)
		var right := left + w - 1
		if solid[right] == 1 and ocean[right] == 0:
			ocean[right] = 1
			queue.append(right)
	if queue.is_empty():
		return PackedInt32Array()

	var head := 0
	while head < queue.size():
		var idx := queue[head]
		head += 1
		var x := idx % w
		@warning_ignore("integer_division")
		var y := idx / w
		if x > 0 and ocean[idx - 1] == 0 and solid[idx - 1] == 1:
			ocean[idx - 1] = 1
			queue.append(idx - 1)
		if x + 1 < w and ocean[idx + 1] == 0 and solid[idx + 1] == 1:
			ocean[idx + 1] = 1
			queue.append(idx + 1)
		if y > 0 and ocean[idx - w] == 0 and solid[idx - w] == 1:
			ocean[idx - w] = 1
			queue.append(idx - w)
		if y + 1 < h and ocean[idx + w] == 0 and solid[idx + w] == 1:
			ocean[idx + w] = 1
			queue.append(idx + w)

	var inf := w + h
	var g := PackedInt32Array()
	g.resize(total)
	for x in range(w):
		g[x] = 0 if ocean[x] == 1 else inf
		for y in range(1, h):
			var idx := y * w + x
			g[idx] = 0 if ocean[idx] == 1 else g[idx - w] + 1
		for y in range(h - 2, -1, -1):
			var idx := y * w + x
			var below := g[idx + w] + 1
			if below < g[idx]:
				g[idx] = below

	var dist_sq := PackedInt32Array()
	dist_sq.resize(total)
	var s := PackedInt32Array()
	s.resize(w)
	var t := PackedInt32Array()
	t.resize(w)
	for y in range(h):
		var row_offset := y * w
		var k := 0
		s[0] = 0
		t[0] = 0
		for u in range(1, w):
			var gu := g[row_offset + u]
			while k >= 0:
				var i := s[k]
				var gi := g[row_offset + i]
				var tk := t[k]
				if (tk - i) * (tk - i) + gi * gi > (tk - u) * (tk - u) + gu * gu:
					k -= 1
				else:
					break
			if k < 0:
				k = 0
				s[0] = u
				t[0] = 0
			else:
				var i := s[k]
				var gi := g[row_offset + i]
				var num := u * u - i * i + gu * gu - gi * gi
				var den := 2 * (u - i)
				@warning_ignore("integer_division")
				var q := num / den
				if num < 0 and num % den != 0:
					q -= 1
				var wsep := 1 + q
				if wsep < w:
					k += 1
					s[k] = u
					t[k] = wsep
		for u in range(w - 1, -1, -1):
			var i := s[k]
			var gi := g[row_offset + i]
			dist_sq[row_offset + u] = (u - i) * (u - i) + gi * gi
			if u == t[k]:
				k -= 1
	return dist_sq


## Returns a 0/1 mask of island land tiles that remain safe after a wave at `inset`.
## Prunes any walkable/breakable pockets (and detached solid walls) cut off from the center (50, 50).
## Matches server/src/combat.js buildIslandSafeMask() bit-for-bit.
static func build_island_safe_mask(
		map_size: Vector2i,
		solid: PackedByteArray,
		dist_sq: PackedInt32Array,
		inset: int,
		symmetric_final: bool = false
) -> PackedByteArray:
	var w := map_size.x
	var h := map_size.y
	var total := w * h
	var safe := PackedByteArray()
	if total <= 0 or solid.size() != total or dist_sq.size() != total:
		return safe
	safe.resize(total)
	var thr := inset * ISLAND_INSET_SCALE
	var thr_sq := thr * thr
	var prov_safe := PackedByteArray()
	prov_safe.resize(total)
	if symmetric_final and inset == ISLAND_LAST_INSET and map_size == Vector2i(100, 100):
		# Wave 9 clips fifteen cells from each corner of the central 16 by 16.
		for y in range(42, 58):
			var cut := maxi(0, maxi(47 - y, y - 52))
			for x in range(42 + cut, 58 - cut):
				prov_safe[y * w + x] = 1
	else:
		for i in range(total):
			if dist_sq[i] > 0 and dist_sq[i] * 10000 > thr_sq:
				prov_safe[i] = 1

	var queue := PackedInt32Array()
	@warning_ignore("integer_division")
	var center := (h / 2) * w + (w / 2)
	if prov_safe[center] == 1 and solid[center] == 0:
		safe[center] = 1
		queue.append(center)
	var head := 0
	while head < queue.size():
		var idx := queue[head]
		head += 1
		var x := idx % w
		@warning_ignore("integer_division")
		var y := idx / w
		if x > 0 and safe[idx - 1] == 0 and prov_safe[idx - 1] == 1 and solid[idx - 1] == 0:
			safe[idx - 1] = 1
			queue.append(idx - 1)
		if x + 1 < w and safe[idx + 1] == 0 and prov_safe[idx + 1] == 1 and solid[idx + 1] == 0:
			safe[idx + 1] = 1
			queue.append(idx + 1)
		if y > 0 and safe[idx - w] == 0 and prov_safe[idx - w] == 1 and solid[idx - w] == 0:
			safe[idx - w] = 1
			queue.append(idx - w)
		if y + 1 < h and safe[idx + w] == 0 and prov_safe[idx + w] == 1 and solid[idx + w] == 0:
			safe[idx + w] = 1
			queue.append(idx + w)

	var wall_queue := PackedInt32Array()
	for i in range(total):
		if prov_safe[i] == 0 or solid[i] == 0:
			continue
		var x := i % w
		@warning_ignore("integer_division")
		var y := i / w
		var touches_walkable := (
			(x > 0 and safe[i - 1] == 1 and solid[i - 1] == 0)
			or (x + 1 < w and safe[i + 1] == 1 and solid[i + 1] == 0)
			or (y > 0 and safe[i - w] == 1 and solid[i - w] == 0)
			or (y + 1 < h and safe[i + w] == 1 and solid[i + w] == 0)
		)
		if touches_walkable:
			safe[i] = 1
			wall_queue.append(i)
	head = 0
	while head < wall_queue.size():
		var idx := wall_queue[head]
		head += 1
		var x := idx % w
		@warning_ignore("integer_division")
		var y := idx / w
		if x > 0 and safe[idx - 1] == 0 and prov_safe[idx - 1] == 1 and solid[idx - 1] == 1:
			safe[idx - 1] = 1
			wall_queue.append(idx - 1)
		if x + 1 < w and safe[idx + 1] == 0 and prov_safe[idx + 1] == 1 and solid[idx + 1] == 1:
			safe[idx + 1] = 1
			wall_queue.append(idx + 1)
		if y > 0 and safe[idx - w] == 0 and prov_safe[idx - w] == 1 and solid[idx - w] == 1:
			safe[idx - w] = 1
			wall_queue.append(idx - w)
		if y + 1 < h and safe[idx + w] == 0 and prov_safe[idx + w] == 1 and solid[idx + w] == 1:
			safe[idx + w] = 1
			wall_queue.append(idx + w)
	return safe


static func _tile_hash(x: int, y: int) -> float:
	var n := ((x * 73856093) ^ (y * 19349663)) & 0x7fffffff
	return float(n % 1024) / 1024.0


static func _is_non_negative_int(value: Variant) -> bool:
	if value is int:
		return value >= 0
	if value is float:
		return is_finite(value) and value >= 0.0 and value == floor(value)
	return false
