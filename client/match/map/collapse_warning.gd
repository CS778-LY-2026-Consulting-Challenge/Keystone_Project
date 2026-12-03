class_name CollapseWarningView
extends Node2D
## Flashes tiles in the next arena collapse band during the 5-second warning (#108).
##
## Instantiated by map.gd (without editing map.tscn). Draws transparent-keyed cracks from
## assets/map/collapse_stages.png so both the island map and plain tiles stay readable,
## paired with a high-contrast per-tile flash and safe-zone border.

const ArtStyle = preload("res://match/art_style.gd")
const COLLAPSE_STAGES_TEX := preload("res://assets/map/collapse_stages.png")

const BYTE_FLOOR := 46 # '.'
const BYTE_SOLID := 35 # '#'
const BYTE_BREAKABLE := 43 # '+'
const BYTE_HOLE := 126 # '~'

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

## Copy of collapse_stages.png with the uniform floor background keyed to transparent,
## so cracks overlay cleanly on the island map without painting tan boxes over terrain.
var _crack_texture: Texture2D

var _map_size := Vector2i.ZERO
var _tile_size := Vector2(96.0, 96.0)
var _origin := Vector2.ZERO
var _tile_bytes := PackedByteArray()

var _active := false
var _current_inset := 0
var _next_inset := 0
var _start_elapsed_ms := -1
var _has_server_clock := false
var _target_progress := 0.0
var _progress := 0.0
var _anim_time := 0.0
var _flash_phase := 0.0
var _inner_rect := Rect2()


func _ready() -> void:
	hide()
	set_process(false)
	_ensure_crack_texture()


func _process(delta: float) -> void:
	if not _active:
		set_process(false)
		return
	step_animation(delta)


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
func set_board(map_size: Vector2i, tile_size: Vector2i, origin: Vector2, tile_bytes: PackedByteArray) -> void:
	_map_size = map_size
	_tile_size = Vector2(maxf(float(tile_size.x), 1.0), maxf(float(tile_size.y), 1.0))
	_origin = origin
	_tile_bytes = tile_bytes
	if _active:
		if not _is_valid_band(_current_inset, _next_inset):
			clear_warning()
		else:
			_update_inner_rect()
			queue_redraw()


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
	_update_inner_rect()

	if is_new:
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
	_start_elapsed_ms = -1
	_has_server_clock = false
	_target_progress = 0.0
	_progress = 0.0
	_anim_time = 0.0
	_flash_phase = 0.0
	_inner_rect = Rect2()
	hide()
	set_process(false)


func is_warning_active() -> bool:
	return _active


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
	if tile.x < _current_inset or tile.y < _current_inset:
		return false
	if tile.x >= _map_size.x - _current_inset or tile.y >= _map_size.y - _current_inset:
		return false
	if (
		tile.x >= _next_inset
		and tile.y >= _next_inset
		and tile.x < _map_size.x - _next_inset
		and tile.y < _map_size.y - _next_inset
	):
		return false
	var idx := tile.y * _map_size.x + tile.x
	if idx < 0 or idx >= _tile_bytes.size():
		return false
	return _tile_bytes[idx] != BYTE_HOLE


func get_crack_texture() -> Texture2D:
	return _ensure_crack_texture()


func _draw() -> void:
	if not _active or _map_size == Vector2i.ZERO or _tile_bytes.size() != _map_size.x * _map_size.y:
		return

	var progress := _progress
	var flash := get_flash_strength()
	var ts := _tile_size
	var art_scale := ts.y / float(ArtStyle.TILE_SIZE)

	var bounds := _visible_tile_bounds(1)
	var outer_min := _current_inset
	var outer_max_x := _map_size.x - _current_inset
	var outer_max_y := _map_size.y - _current_inset
	var inner_min := _next_inset
	var inner_max_x := _map_size.x - _next_inset
	var inner_max_y := _map_size.y - _next_inset

	var x_start := maxi(bounds.position.x, outer_min)
	var x_end := mini(bounds.end.x, outer_max_x)
	var y_start := maxi(bounds.position.y, outer_min)
	var y_end := mini(bounds.end.y, outer_max_y)
	if x_start >= x_end or y_start >= y_end:
		_draw_safe_border(progress, flash, art_scale)
		return

	var crack_tex := _ensure_crack_texture()
	var stage_w := float(crack_tex.get_width()) / 3.0
	var stage_h := float(crack_tex.get_height())
	var crack_src := Rect2(0.0 if progress < DEEP_CRACK_PROGRESS else stage_w, 0.0, stage_w, stage_h)
	var crack_alpha := clampf(_anim_time / 0.30, 0.35, 1.0)
	var crack_mod := Color(1.0, 1.0, 1.0, crack_alpha)

	var tremor_amp := 0.0
	if progress >= TREMOR_START_PROGRESS:
		var t_shake := (progress - TREMOR_START_PROGRESS) / (1.0 - TREMOR_START_PROGRESS)
		tremor_amp = lerpf(0.2, 0.75, t_shake * t_shake) * art_scale

	# Pass 1: transparent-keyed pixel-art cracks on floor tiles in one GPU batch.
	for y in range(y_start, y_end):
		var in_inner_y := y >= inner_min and y < inner_max_y
		var row_offset := y * _map_size.x
		var base_y := _origin.y + y * ts.y
		for x in range(x_start, x_end):
			if in_inner_y and x >= inner_min and x < inner_max_x:
				continue
			if _tile_bytes[row_offset + x] != BYTE_FLOOR:
				continue
			var px := _origin.x + x * ts.x
			var py := base_y
			if tremor_amp > 0.0:
				var h := _tile_hash(x, y)
				px += sin(_anim_time * 48.0 + h * TAU) * tremor_amp
				py += cos(_anim_time * 54.0 + h * TAU * 1.7) * tremor_amp * 0.7
			draw_texture_rect_region(crack_tex, Rect2(px, py, ts.x, ts.y), crack_src, crack_mod)

	# Pass 2: per-tile danger tint, high-contrast flash pulse and wall cracks in one untextured batch.
	var fill := FLASH_COLOR_EARLY.lerp(FLASH_COLOR_URGENT, progress)
	fill.a = lerpf(0.14, 0.24, progress) + flash * lerpf(0.32, 0.44, progress)

	var show_highlight := flash > 0.35
	var highlight := FLASH_HIGHLIGHT_EARLY.lerp(FLASH_HIGHLIGHT_URGENT, progress)
	highlight.a = clampf((flash - 0.35) / 0.65, 0.0, 1.0) * lerpf(0.65, 0.92, progress)
	var tile_inset := 0.75 * art_scale
	var tile_inner_w := maxf(ts.x - tile_inset * 2.0, 1.0)
	var tile_inner_h := maxf(ts.y - tile_inset * 2.0, 1.0)
	var highlight_w := maxf(0.75 * art_scale, 1.0)

	var draw_wall_cracks := progress >= WALL_CRACK_PROGRESS
	var deep_wall_cracks := progress >= TREMOR_START_PROGRESS
	var wall_line_w := (0.7 if not deep_wall_cracks else 1.0) * art_scale
	var wall_line_color := Color(WALL_CRACK_COLOR, crack_alpha * 0.85)

	for y in range(y_start, y_end):
		var in_inner_y := y >= inner_min and y < inner_max_y
		var row_offset := y * _map_size.x
		var py := _origin.y + y * ts.y
		for x in range(x_start, x_end):
			if in_inner_y and x >= inner_min and x < inner_max_x:
				continue
			var b := _tile_bytes[row_offset + x]
			if b == BYTE_HOLE:
				continue
			var px := _origin.x + x * ts.x
			if draw_wall_cracks and (b == BYTE_SOLID or b == BYTE_BREAKABLE):
				var mid := Vector2(px + ts.x * 0.54, py + ts.y * 0.50)
				draw_line(Vector2(px + ts.x * 0.22, py + ts.y * 0.25), mid, wall_line_color, wall_line_w)
				draw_line(mid, Vector2(px + ts.x * 0.38, py + ts.y * 0.78), wall_line_color, wall_line_w)
				if deep_wall_cracks:
					draw_line(mid, Vector2(px + ts.x * 0.80, py + ts.y * 0.66), wall_line_color, wall_line_w)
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
	if _inner_rect.size.x <= 0.0 or _inner_rect.size.y <= 0.0:
		return
	var outer_w := maxf(1.6 * art_scale, 2.0)
	var inner_w := maxf(0.95 * art_scale, 1.0)
	var casing := Color(WALL_CRACK_COLOR, 0.72 + 0.22 * flash)
	var border := SAFE_BORDER_EARLY.lerp(SAFE_BORDER_URGENT, progress)
	border.a = 0.62 + 0.38 * flash
	draw_rect(_inner_rect, casing, false, outer_w)
	draw_rect(_inner_rect, border, false, inner_w)


func _update_inner_rect() -> void:
	var board := Rect2(_origin, Vector2(_map_size) * _tile_size)
	var inset_px := Vector2(_next_inset * _tile_size.x, _next_inset * _tile_size.y)
	_inner_rect = Rect2(board.position + inset_px, board.size - inset_px * 2.0)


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


static func build_crack_texture() -> Texture2D:
	var source_image := COLLAPSE_STAGES_TEX.get_image()
	if source_image == null or source_image.is_empty():
		return COLLAPSE_STAGES_TEX
	var img := source_image.duplicate() as Image
	img.convert(Image.FORMAT_RGBA8)
	var bg := img.get_pixel(0, 0)
	var width := img.get_width()
	var height := img.get_height()
	@warning_ignore("integer_division")
	var cracks_end_x := (width * 2) / 3
	for y in range(height):
		for x in range(cracks_end_x):
			var c := img.get_pixel(x, y)
			if absf(c.r - bg.r) < 0.01 and absf(c.g - bg.g) < 0.01 and absf(c.b - bg.b) < 0.01:
				img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
	return ImageTexture.create_from_image(img)


static func _tile_hash(x: int, y: int) -> float:
	var n := ((x * 73856093) ^ (y * 19349663)) & 0x7fffffff
	return float(n % 1024) / 1024.0


static func _is_non_negative_int(value: Variant) -> bool:
	if value is int:
		return value >= 0
	if value is float:
		return is_finite(value) and value >= 0.0 and value == floor(value)
	return false
