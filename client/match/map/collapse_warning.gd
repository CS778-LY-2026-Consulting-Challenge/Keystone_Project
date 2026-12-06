class_name CollapseWarningView
extends Node2D
## Flashes tiles in the next arena collapse band during the 5-second warning (#108).
##
## Instantiated by map.gd (without editing map.tscn). Draws varied 16x16 pixel-art fractures
## in the shared #1B1826 ink so both the island map and plain tiles stay readable, paired with
## a high-contrast per-tile flash and safe-zone contour border. On the island map, the warning
## band and border follow the island's organic coastline using exact integer squared Euclidean
## distance matching server/src/combat.js.

const ArtStyle = preload("res://match/art_style.gd")

const BYTE_FLOOR := 46 # '.'
const BYTE_SOLID := 35 # '#'
const BYTE_BREAKABLE := 43 # '+'
const BYTE_HOLE := 126 # '~'

## Exact integer scale matching server/src/combat.js ISLAND_INSET_SCALE:
## land tile collapses when distSq * 10000 <= (inset * ISLAND_INSET_SCALE)^2.
const ISLAND_INSET_SCALE := 87
## Default coastline insets on the 100 × 100 island (shared/protocol-v0.md).
## Snapshots may still request any valid band.
const ISLAND_WAVE_STEP := 5
const ISLAND_LAST_INSET := 45

const WARNING_DURATION_SEC := 5.0
const DEEP_CRACK_PROGRESS := 0.45
const WALL_CRACK_PROGRESS := 0.25
const TREMOR_START_PROGRESS := 0.55
const URGENT_PROGRESS := 0.6

## Flash frequency in Hz: steady warning early, faster urgent flashes in the final two seconds.
const FLASH_FREQ_START_HZ := 1.8
const FLASH_FREQ_URGENT_HZ := 3.2
const FLASH_FREQ_END_HZ := 5.0

## High-contrast palette that remains readable over grass, desert, ice and volcano terrain.
const FLASH_COLOR_EARLY := Color("ff5a24")
const FLASH_COLOR_URGENT := Color("ff241a")
const FLASH_HIGHLIGHT_EARLY := Color("ffe680")
const FLASH_HIGHLIGHT_URGENT := Color("fff4c2")
const SAFE_BORDER_EARLY := Color("ffd84a")
const SAFE_BORDER_URGENT := Color("ff3b30")
const WALL_CRACK_COLOR := ArtStyle.MARKER_OUTLINE_COLOR

## Four 16x16 pixel-art fracture patterns ('1' = early hairline crack, '2' = deeper branch),
## pre-baked across all 4 flip orientations (16 total columns) so every draw call uses a strictly
## positive Rect2 inside the tile with zero bleed onto neighboring tiles.
const CRACK_VARIANTS := 4
const CRACK_ORIENTATIONS := 4
const CRACK_COLUMNS := CRACK_VARIANTS * CRACK_ORIENTATIONS
const CRACK_PATTERNS: Array = [
	[
		"................",
		"..2.............",
		"...2............",
		"....1...........",
		"....11..........",
		".....11..2......",
		"......1.2.......",
		"......12........",
		".......11.......",
		".....22.1.......",
		"....2...11......",
		".........1......",
		"..........12....",
		"...........22...",
		"............2...",
		"................",
	],
	[
		"................",
		"...........2....",
		"..........2.....",
		".........1......",
		"........11......",
		".......1........",
		".....211........",
		"....2..1........",
		"...2...11.......",
		"..2.....1.......",
		"........11......",
		"......22.1......",
		".....2...2......",
		"..........2.....",
		"...........2....",
		"................",
	],
	[
		"................",
		"................",
		".......2........",
		".......2........",
		"......2.........",
		"..2..1..........",
		"...1111.........",
		"......111.......",
		"........1111....",
		".....2....1.2...",
		"....2......22...",
		"....2...........",
		"...2............",
		"................",
		"................",
		"................",
	],
	[
		"................",
		"................",
		"....2...........",
		".....2....2.....",
		"......1..2......",
		"......1.1.......",
		".......11.......",
		"....111112......",
		"...2...1..22....",
		"..2....1....2...",
		".......1........",
		"......2.2.......",
		".....2...2......",
		"..........2.....",
		"................",
		"................",
	],
]

## Procedural 16x16 pixel-art crack atlas: 16 pre-oriented variants (columns: 4 patterns x 4 flips) x 2 stages (rows: hairline, deep).
var _crack_texture: Texture2D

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
var _web_warning_warmed := false
## Pruned safe-land masks for currentInset and nextInset when island coastline collapse is active.
var _current_safe_mask := PackedByteArray()
var _next_safe_mask := PackedByteArray()

var _active := false
var _current_inset := 0
var _next_inset := 0
var _current_threshold_sq := 0
var _next_threshold_sq := 0
var _start_elapsed_ms := -1
var _has_server_clock := false
var _target_progress := 0.0
var _progress := 0.0
var _anim_time := 0.0
var _flash_phase := 0.0
var _inner_rect := Rect2()
var _island_band: IslandBand


class IslandBand:
	## Packed pairs of endpoints (start, end) forming the safe-zone contour.
	var contour := PackedVector2Array()
	var minimap_band: ImageTexture
	var minimap_border: ImageTexture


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
		var edges := PackedVector2Array([Vector2(8, 64), Vector2(37, 64), Vector2(37, 64), Vector2(49, 77)])
		draw_multiline(edges, Color(0.1, 0.09, 0.15, 0.9), 4.0)
		draw_multiline(edges, Color(1.0, 0.24, 0.18, 0.85), 2.0)
		RenderingServer.frame_post_draw.connect(get_parent().queue_free, CONNECT_ONE_SHOT | CONNECT_DEFERRED)


func _ready() -> void:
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
	queue_redraw()


## Updates the board geometry and tile data used when culling and drawing warning tiles.
## Pass non-empty island_dist_sq and island_solid arrays to follow the island's coastline shape instead of a square.
func set_board(
		map_size: Vector2i,
		tile_size: Vector2i,
		origin: Vector2,
		tile_bytes: PackedByteArray,
		island_dist_sq: PackedInt32Array = PackedInt32Array(),
		island_solid: PackedByteArray = PackedByteArray()
) -> void:
	var next_tile_size := Vector2(maxf(float(tile_size.x), 1.0), maxf(float(tile_size.y), 1.0))
	var total := map_size.x * map_size.y
	if island_dist_sq.size() != total or island_solid.size() != total:
		island_dist_sq = PackedInt32Array()
		island_solid = PackedByteArray()
	var board_changed := (
		map_size != _map_size or next_tile_size != _tile_size or origin != _origin
		or island_dist_sq != _island_dist_sq or island_solid != _island_solid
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
func set_tile_bytes(tile_bytes: PackedByteArray) -> void:
	_tile_bytes = tile_bytes
	if _active:
		queue_redraw()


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

	show()
	set_process(true)
	queue_redraw()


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
	_inner_rect = Rect2()
	_island_band = null
	_current_safe_mask.clear()
	_next_safe_mask.clear()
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


func get_contour_segment_count() -> int:
	if _island_band == null:
		return 0
	@warning_ignore("integer_division")
	return _island_band.contour.size() / 2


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

	var bounds := _visible_tile_bounds(1)
	var x_start := bounds.position.x
	var x_end := bounds.end.x
	var y_start := bounds.position.y
	var y_end := bounds.end.y
	var island_shaped := is_island_shaped()
	if not island_shaped:
		x_start = maxi(x_start, _current_inset)
		x_end = mini(x_end, _map_size.x - _current_inset)
		y_start = maxi(y_start, _current_inset)
		y_end = mini(y_end, _map_size.y - _current_inset)
	if x_start >= x_end or y_start >= y_end:
		_draw_safe_border(progress, flash, art_scale)
		return

	var crack_tex := _ensure_crack_texture()
	var cell_px := float(ArtStyle.TILE_SIZE)
	var stage_row := 0.0 if progress < DEEP_CRACK_PROGRESS else cell_px
	var crack_alpha := clampf(_anim_time / 0.30, 0.40, 0.92)
	var crack_mod := Color(1.0, 1.0, 1.0, crack_alpha)

	var tremor_amp := 0.0
	if progress >= TREMOR_START_PROGRESS:
		var t_shake := (progress - TREMOR_START_PROGRESS) / (1.0 - TREMOR_START_PROGRESS)
		tremor_amp = lerpf(0.15, 0.45, t_shake * t_shake) * art_scale

	# Pass 1: varied 16x16 pixel-art cracks on floor and wall tiles in one GPU batch.
	var show_wall_cracks := progress >= WALL_CRACK_PROGRESS
	for y in range(y_start, y_end):
		var row_offset := y * _map_size.x
		var base_y := _origin.y + y * ts.y
		for x in range(x_start, x_end):
			var idx := row_offset + x
			var b := _tile_bytes[idx]
			if b == BYTE_HOLE or not _is_index_in_band(x, y, idx):
				continue
			if b != BYTE_FLOOR and not show_wall_cracks:
				continue
			var px := _origin.x + x * ts.x
			var py := base_y
			if tremor_amp > 0.0:
				var h := _tile_hash(x, y)
				px += sin(_anim_time * 48.0 + h * TAU) * tremor_amp
				py += cos(_anim_time * 54.0 + h * TAU * 1.7) * tremor_amp * 0.7
			var col := crack_variant_for(x, y)
			var src := Rect2(float(col) * cell_px, stage_row, cell_px, cell_px)
			draw_texture_rect_region(crack_tex, Rect2(px, py, ts.x, ts.y), src, crack_mod)

	# Pass 2: per-tile danger flash tint and subtle corner/edge highlight in one untextured batch.
	var fill := FLASH_COLOR_EARLY.lerp(FLASH_COLOR_URGENT, progress)
	fill.a = lerpf(0.06, 0.14, progress) + flash * lerpf(0.30, 0.36, progress)

	var show_highlight := flash > 0.45
	var highlight := FLASH_HIGHLIGHT_EARLY.lerp(FLASH_HIGHLIGHT_URGENT, progress)
	highlight.a = clampf((flash - 0.45) / 0.55, 0.0, 1.0) * lerpf(0.32, 0.58, progress)
	var tile_inset := 0.5 * art_scale
	var tile_inner_w := maxf(ts.x - tile_inset * 2.0, 1.0)
	var tile_inner_h := maxf(ts.y - tile_inset * 2.0, 1.0)
	var highlight_w := maxf(0.45 * art_scale, 1.0)

	for y in range(y_start, y_end):
		var row_offset := y * _map_size.x
		var py := _origin.y + y * ts.y
		for x in range(x_start, x_end):
			var idx := row_offset + x
			var b := _tile_bytes[idx]
			if b == BYTE_HOLE or not _is_index_in_band(x, y, idx):
				continue
			var px := _origin.x + x * ts.x
			draw_rect(Rect2(px, py, ts.x, ts.y), fill, true)
			if show_highlight:
				draw_rect(
					Rect2(px + tile_inset, py + tile_inset, tile_inner_w, tile_inner_h),
					highlight,
					false,
					highlight_w
				)

	# Pass 3: high-contrast safe-zone perimeter border along nextInset.
	_draw_safe_border(progress, flash, art_scale)


func _draw_safe_border(progress: float, flash: float, art_scale: float) -> void:
	var outer_w := maxf(1.6 * art_scale, 2.0)
	var inner_w := maxf(0.95 * art_scale, 1.0)
	var casing := Color(WALL_CRACK_COLOR, 0.72 + 0.22 * flash)
	var border := SAFE_BORDER_EARLY.lerp(SAFE_BORDER_URGENT, progress)
	border.a = 0.62 + 0.38 * flash
	if is_island_shaped():
		if _island_band == null or _island_band.contour.is_empty():
			return
		draw_multiline(_island_band.contour, casing, outer_w)
		draw_multiline(_island_band.contour, border, inner_w)
		return
	if _inner_rect.size.x <= 0.0 or _inner_rect.size.y <= 0.0:
		return
	draw_rect(_inner_rect, casing, false, outer_w)
	draw_rect(_inner_rect, border, false, inner_w)


func _update_warning_geometry() -> void:
	var cur := _current_inset * ISLAND_INSET_SCALE
	var nxt := _next_inset * ISLAND_INSET_SCALE
	_current_threshold_sq = cur * cur
	_next_threshold_sq = nxt * nxt
	if is_island_shaped():
		_inner_rect = Rect2()
		_island_band = _get_island_band(_current_inset, _next_inset)
		_current_safe_mask = _safe_mask(_current_inset)
		_next_safe_mask = _safe_mask(_next_inset)
		return
	_island_band = null
	_current_safe_mask.clear()
	_next_safe_mask.clear()
	var board := Rect2(_origin, Vector2(_map_size) * _tile_size)
	var inset_px := Vector2(_next_inset * _tile_size.x, _next_inset * _tile_size.y)
	_inner_rect = Rect2(board.position + inset_px, board.size - inset_px * 2.0)


func _safe_mask(inset: int) -> PackedByteArray:
	if not _safe_masks.has(inset):
		_safe_masks[inset] = build_island_safe_mask(_map_size, _island_solid, _island_dist_sq, inset)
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
	var ts := _tile_size
	# White luminance plus alpha for the tinted minimap overlays.
	var band_pixels := PackedByteArray()
	var border_pixels := PackedByteArray()
	band_pixels.resize(w * h * 2)
	border_pixels.resize(w * h * 2)
	for y in range(h):
		var row := y * w
		var py := _origin.y + y * ts.y
		for x in range(w):
			var idx := row + x
			if next_mask[idx] == 0:
				if current_mask[idx] != 0:
					band_pixels[idx * 2] = 255
					band_pixels[idx * 2 + 1] = 255
				continue
			var top := y == 0 or next_mask[idx - w] == 0
			var bottom := y + 1 == h or next_mask[idx + w] == 0
			var left := x == 0 or next_mask[idx - 1] == 0
			var right := x + 1 == w or next_mask[idx + 1] == 0
			if not (top or bottom or left or right):
				continue
			border_pixels[idx * 2] = 255
			border_pixels[idx * 2 + 1] = 255
			var px := _origin.x + x * ts.x
			if top:
				band.contour.append(Vector2(px, py))
				band.contour.append(Vector2(px + ts.x, py))
			if bottom:
				band.contour.append(Vector2(px, py + ts.y))
				band.contour.append(Vector2(px + ts.x, py + ts.y))
			if left:
				band.contour.append(Vector2(px, py))
				band.contour.append(Vector2(px, py + ts.y))
			if right:
				band.contour.append(Vector2(px + ts.x, py))
				band.contour.append(Vector2(px + ts.x, py + ts.y))
	band.minimap_band = ImageTexture.create_from_image(Image.create_from_data(w, h, false, Image.FORMAT_LA8, band_pixels))
	band.minimap_border = ImageTexture.create_from_image(Image.create_from_data(w, h, false, Image.FORMAT_LA8, border_pixels))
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


static func crack_variant_for(x: int, y: int) -> int:
	var pattern := posmod((x * 37) ^ (y * 17), CRACK_VARIANTS)
	var orient := (((x * 13 + y * 29) & 1) | (((x * 31 + y * 7) & 2)))
	return pattern * CRACK_ORIENTATIONS + orient


static func build_crack_texture() -> Texture2D:
	var cell := ArtStyle.TILE_SIZE
	var img := Image.create(cell * CRACK_COLUMNS, cell * 2, false, Image.FORMAT_RGBA8)
	var ink_early := Color(WALL_CRACK_COLOR, 0.78)
	var ink_deep := Color(WALL_CRACK_COLOR, 0.94)
	var bevel := Color(1.0, 0.98, 0.92, 0.26)
	for variant in range(CRACK_VARIANTS):
		var rows: Array = CRACK_PATTERNS[variant]
		for orient in range(CRACK_ORIENTATIONS):
			var flip_h := (orient & 1) != 0
			var flip_v := (orient & 2) != 0
			var ox := (variant * CRACK_ORIENTATIONS + orient) * cell
			for stage in range(2):
				var oy := stage * cell
				var ink := ink_early if stage == 0 else ink_deep
				# Subtle 1 px chipped bevel on the bottom-right so fissures stay legible on dark biomes too.
				for y in range(cell):
					var sy := cell - 1 - y if flip_v else y
					var row: String = rows[sy]
					for x in range(cell):
						var sx := cell - 1 - x if flip_h else x
						var ch := row[sx]
						if ch == "1" or (stage == 1 and ch == "2"):
							if x + 1 < cell and y + 1 < cell:
								img.set_pixel(ox + x + 1, oy + y + 1, bevel)
				for y in range(cell):
					var sy := cell - 1 - y if flip_v else y
					var row: String = rows[sy]
					for x in range(cell):
						var sx := cell - 1 - x if flip_h else x
						var ch := row[sx]
						if ch == "1" or (stage == 1 and ch == "2"):
							img.set_pixel(ox + x, oy + y, ink)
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
		inset: int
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
