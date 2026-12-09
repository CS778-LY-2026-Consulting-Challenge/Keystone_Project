@tool
class_name BombView
extends Node2D
## Simple, readable display of a planted bomb, its fuse countdown, and its blast preview (#105).
##
## Layering via child z_index (relative to the Bombs layer placed below Players):
## - BlastPreview (z_index = 0): below players and below all bomb bodies/countdowns.
## - Body (z_index = 4): above all players (other=0, squad=1, self=2) so newly planted bombs stay visible.
## - CountdownOverlay (z_index = 5): above players and bomb bodies, positioned in the upper part of the tile
##   so it stays clear of the player's squad ring (+3..+9) and name label (+9.5..+14) as well as the self arrow above the player.

const ArtStyle = preload("res://match/art_style.gd")
const BOMB_TEXTURE := preload("res://assets/bomb/bomb.png")

## Shapes are authored in 16 px art units and scaled by _art_scale so they match any TileSet size (#117).
const BLAST_INSET := 0.75
const BLAST_BORDER_WIDTH := 0.75
## Frames of bomb.png: calm with a small and a big spark, then the same two in red for the last second (#121).
const BODY_FRAMES := 4
const SPARK_FRAMES := 2
## The body swells and shrinks like a slow heartbeat. Only the look: the bomb's tile and blast stay the same.
const HEARTBEAT_SECONDS := 1.0
const HEARTBEAT_MIN_SCALE := 0.92
const HEARTBEAT_MAX_SCALE := 1.14
## Smooth glide for kicked bombs (1 tile) and lob arc for thrown bombs (2+ tiles, #319).
const SLIDE_ANIM_SECONDS := 0.10
const THROW_ANIM_BASE_SECONDS := 0.16
const THROW_ANIM_PER_TILE_SECONDS := 0.03
const THROW_ANIM_MAX_SECONDS := 0.34
const THROW_ARC_BASE_TILES := 0.55
const THROW_ARC_PER_TILE := 0.15
const THROW_ARC_MAX_TILES := 1.35
const THROW_AIR_SCALE_BOOST := 0.18
const COLOR_SHADOW := Color(0.06, 0.05, 0.10, 0.38)
const BADGE_WIDTH := 13.6
const BADGE_HEIGHT := 4.8
const BADGE_TOP := -8.2
const BADGE_BAR_HEIGHT := 0.9
const BADGE_BORDER_WIDTH := 0.45
const LABEL_SIZE := Vector2(54.0, 16.0)
const LABEL_AREA_HEIGHT := 3.9

const URGENT_THRESHOLD_MS := 1000.0
const WARNING_THRESHOLD_MS := 1500.0

const COLOR_BLAST_FILL := Color(1.0, 0.24, 0.12, 0.24)
const COLOR_BLAST_BORDER := Color(1.0, 0.56, 0.22, 0.85)
const COLOR_BLAST_BORDER_URGENT := Color(1.0, 0.82, 0.32, 0.95)
const COLOR_BADGE_BG := Color(0.08, 0.07, 0.12, 0.92)
const COLOR_BADGE_BORDER := Color(0.85, 0.82, 0.92, 0.75)
const COLOR_BADGE_BORDER_URGENT := Color("ff6b57")
const COLOR_BAR_TRACK := Color(0.2, 0.19, 0.28, 0.95)
const COLOR_BAR_NORMAL := Color("ffd84a")
const COLOR_BAR_WARNING := Color("ff8c38")
const COLOR_BAR_URGENT := Color("ff3b30")
const COLOR_TEXT_NORMAL := Color("f7f8ff")
const COLOR_TEXT_WARNING := Color("ffd84a")
const COLOR_TEXT_URGENT := Color("ff7a6b")

var _cell := Vector2i.ZERO
var _tile_size := float(ArtStyle.TILE_SIZE)
var _art_scale := 1.0
var _camera_zoom := 1.0
var _fuse_remaining_ms := 0.0
var _fuse_duration_ms := 1.0
var _blast_cells: Array[Vector2i] = []
var _configured := false
var _pulse_time := 0.0
var _last_label_text := ""
var _last_urgency_tier := -1
var _move_start_offset := Vector2.ZERO
var _move_elapsed := 0.0
var _move_duration := 0.0
var _move_arc_height := 0.0
var _visual_offset := Vector2.ZERO
var _air_lift := 0.0
var _air_scale := 1.0

@onready var _blast_preview: Node2D = $BlastPreview
@onready var _body: Node2D = $Body
@onready var _countdown_overlay: Node2D = $CountdownOverlay
@onready var _fuse_label: Label = $CountdownOverlay/FuseLabel


func _ready() -> void:
	_blast_preview.draw.connect(_draw_blast_preview)
	_body.draw.connect(_draw_bomb_body)
	_countdown_overlay.draw.connect(_draw_countdown_badge)

	set_process(_configured)
	if _configured:
		_fuse_label.visible = true
		_update_label_layout()
		_update_label_text(true)
		_queue_redraw_layers()
	elif not Engine.is_editor_hint():
		# In the editor, leave FuseLabel as bomb.tscn has it, so opening that scene and saving it changes nothing.
		_fuse_label.visible = false


## Configures the bomb's grid cell, fuse timers (ms), blast preview cells, and scaling parameters.
func configure(
		cell: Vector2i,
		fuse_remaining_ms: float,
		fuse_duration_ms: float,
		blast_cells: Array[Vector2i],
		tile_size: float,
		camera_zoom: float = 1.0
) -> void:
	if not is_finite(tile_size) or tile_size <= 0.0 or not is_finite(camera_zoom) or camera_zoom <= 0.0:
		_configured = false
		set_process(false)
		if is_node_ready():
			_fuse_label.visible = false
			_queue_redraw_layers()
		push_error("BombView.configure() requires positive finite tile_size and camera_zoom.")
		return

	_cell = cell
	_tile_size = tile_size
	_art_scale = tile_size / float(ArtStyle.TILE_SIZE)
	_camera_zoom = camera_zoom
	_fuse_remaining_ms = _sanitize_non_negative(fuse_remaining_ms)
	var sanitized_duration := _sanitize_non_negative(fuse_duration_ms)
	_fuse_duration_ms = maxf(sanitized_duration, maxf(_fuse_remaining_ms, 1.0))
	_blast_cells = _dedupe_cells(blast_cells)
	_configured = true
	_reset_move_animation()
	set_process(true)

	if is_node_ready():
		_fuse_label.visible = true
		_update_label_layout()
		_update_label_text(true)
		_queue_redraw_layers()


## Updates the bomb's authoritative remaining fuse and blast preview cells from a newer snapshot.
func update_state(
		fuse_remaining_ms: float,
		blast_cells: Array[Vector2i],
		fuse_duration_ms: float = -1.0
) -> void:
	if not _configured:
		return

	_fuse_remaining_ms = _sanitize_non_negative(fuse_remaining_ms)
	if is_finite(fuse_duration_ms) and fuse_duration_ms > 0.0:
		_fuse_duration_ms = maxf(fuse_duration_ms, _fuse_remaining_ms)
	elif _fuse_remaining_ms > _fuse_duration_ms:
		_fuse_duration_ms = _fuse_remaining_ms
	_blast_cells = _dedupe_cells(blast_cells)

	if is_node_ready():
		_update_label_text(false)
		_queue_redraw_layers()


func set_fuse_remaining_ms(remaining_ms: float) -> void:
	if not _configured:
		return
	_fuse_remaining_ms = _sanitize_non_negative(remaining_ms)
	if _fuse_remaining_ms > _fuse_duration_ms:
		_fuse_duration_ms = _fuse_remaining_ms
	if is_node_ready():
		_update_label_text(false)
		_queue_redraw_layers()


func get_cell() -> Vector2i:
	return _cell


func get_fuse_remaining_ms() -> float:
	return _fuse_remaining_ms


func get_fuse_duration_ms() -> float:
	return _fuse_duration_ms


func get_blast_cells() -> Array[Vector2i]:
	return _blast_cells.duplicate()


## Animates the bomb body and fuse overlay moving cleanly from a previous position offset to the current cell (#319).
## Multi-tile moves (throws) follow a parabolic arc; single-tile moves (kicks or short edge throws) glide smoothly.
func animate_move(from_offset: Vector2, tile_steps: int) -> void:
	if not _configured or from_offset.length_squared() < 0.01 or tile_steps <= 0:
		_reset_move_animation()
		return
	_move_start_offset = from_offset
	_move_elapsed = 0.0
	if tile_steps >= 2:
		_move_duration = clampf(
			THROW_ANIM_BASE_SECONDS + float(tile_steps) * THROW_ANIM_PER_TILE_SECONDS,
			0.20,
			THROW_ANIM_MAX_SECONDS
		)
		_move_arc_height = _tile_size * minf(
			THROW_ARC_BASE_TILES + float(tile_steps) * THROW_ARC_PER_TILE,
			THROW_ARC_MAX_TILES
		)
	else:
		_move_duration = SLIDE_ANIM_SECONDS
		_move_arc_height = 0.0
	_apply_move_offset(0.0)


func is_moving() -> bool:
	return _move_duration > 0.0


func get_visual_offset() -> Vector2:
	return _visual_offset


func _reset_move_animation() -> void:
	_move_start_offset = Vector2.ZERO
	_move_elapsed = 0.0
	_move_duration = 0.0
	_move_arc_height = 0.0
	_visual_offset = Vector2.ZERO
	_air_lift = 0.0
	_air_scale = 1.0
	if is_node_ready():
		_body.position = Vector2.ZERO
		_countdown_overlay.position = Vector2.ZERO


func _apply_move_offset(progress: float) -> void:
	var t := clampf(progress, 0.0, 1.0)
	var ground := _move_start_offset.lerp(Vector2.ZERO, t)
	var arc := sin(PI * t) if _move_arc_height > 0.0 else 0.0
	_air_lift = _move_arc_height * arc
	_air_scale = 1.0 + THROW_AIR_SCALE_BOOST * arc
	_visual_offset = ground + Vector2(0.0, -_air_lift)
	if is_node_ready():
		_body.position = _visual_offset
		_countdown_overlay.position = _visual_offset


func _process(delta: float) -> void:
	if not _configured:
		set_process(false)
		return

	_pulse_time += delta
	if _move_duration > 0.0:
		_move_elapsed += delta
		if _move_elapsed >= _move_duration:
			_reset_move_animation()
		else:
			_apply_move_offset(_move_elapsed / _move_duration)
	if _fuse_remaining_ms > 0.0:
		_fuse_remaining_ms = maxf(_fuse_remaining_ms - delta * 1000.0, 0.0)
		_update_label_text(false)
	_queue_redraw_layers()


func _queue_redraw_layers() -> void:
	_blast_preview.queue_redraw()
	_body.queue_redraw()
	_countdown_overlay.queue_redraw()


func _is_urgent() -> bool:
	return _fuse_remaining_ms <= URGENT_THRESHOLD_MS


func _pulse_value(is_urgent: bool) -> float:
	return 0.5 + 0.5 * sin(_pulse_time * (18.0 if is_urgent else 8.0))


## Swells in about a third of the beat and shrinks more slowly.
func _heartbeat_scale() -> float:
	var beat := fposmod(_pulse_time / HEARTBEAT_SECONDS, 1.0)
	return lerpf(HEARTBEAT_MIN_SCALE, HEARTBEAT_MAX_SCALE, pow(sin(PI * pow(beat, 0.6)), 2.0))


func _fuse_ratio() -> float:
	return clampf(_fuse_remaining_ms / _fuse_duration_ms, 0.0, 1.0)


func _draw_blast_preview() -> void:
	if not _configured:
		return

	var s := _art_scale
	var is_urgent := _is_urgent()
	var pulse := _pulse_value(is_urgent)
	var fill := COLOR_BLAST_FILL
	if is_urgent:
		fill.a = lerpf(0.24, 0.42, pulse)
	var border := COLOR_BLAST_BORDER_URGENT if is_urgent else COLOR_BLAST_BORDER
	var half_tile := Vector2.ONE * (_tile_size * 0.5)
	var inset := BLAST_INSET * s
	var inner_size := Vector2.ONE * maxf(_tile_size - inset * 2.0, 1.0)

	for blast_cell in _blast_cells:
		var offset := Vector2(blast_cell - _cell) * _tile_size
		var tile_rect := Rect2(offset - half_tile + Vector2.ONE * inset, inner_size)
		_blast_preview.draw_rect(tile_rect, fill, true)
		_blast_preview.draw_rect(tile_rect, border, false, BLAST_BORDER_WIDTH * s)


func _draw_bomb_body() -> void:
	if not _configured:
		return

	if _air_lift > 0.5:
		# Soft ground shadow directly below the airborne bomb to convey lob height (#319).
		var shadow_radius := _tile_size * lerpf(0.28, 0.18, clampf(_air_lift / maxf(_tile_size, 1.0), 0.0, 1.0))
		_body.draw_circle(Vector2(0.0, _air_lift + _tile_size * 0.24), shadow_radius, COLOR_SHADOW)

	var is_urgent := _is_urgent()
	var frame := SPARK_FRAMES if is_urgent else 0
	if _pulse_value(is_urgent) > 0.5:
		frame += 1
	var frame_size := Vector2(BOMB_TEXTURE.get_width() / float(BODY_FRAMES), BOMB_TEXTURE.get_height())
	var size := _tile_size * _heartbeat_scale() * _air_scale
	_body.draw_texture_rect_region(
		BOMB_TEXTURE,
		Rect2(Vector2.ONE * (-size * 0.5), Vector2.ONE * size),
		Rect2(Vector2(frame * frame_size.x, 0.0), frame_size)
	)


func _draw_countdown_badge() -> void:
	if not _configured:
		return

	var s := _art_scale
	var is_urgent := _is_urgent()
	var fuse_ratio := _fuse_ratio()

	var badge_rect := Rect2(
		Vector2(-BADGE_WIDTH * 0.5, BADGE_TOP) * s,
		Vector2(BADGE_WIDTH, BADGE_HEIGHT) * s
	)
	_countdown_overlay.draw_rect(badge_rect, COLOR_BADGE_BG, true)
	_countdown_overlay.draw_rect(
		badge_rect,
		COLOR_BADGE_BORDER_URGENT if is_urgent else COLOR_BADGE_BORDER,
		false,
		BADGE_BORDER_WIDTH * s
	)

	var bar_margin := 0.6 * s
	var bar_full_width := maxf(badge_rect.size.x - bar_margin * 2.0, 1.0)
	var bar_y := badge_rect.end.y - BADGE_BAR_HEIGHT * s - 0.25 * s
	var track_rect := Rect2(
		Vector2(badge_rect.position.x + bar_margin, bar_y),
		Vector2(bar_full_width, BADGE_BAR_HEIGHT * s)
	)
	_countdown_overlay.draw_rect(track_rect, COLOR_BAR_TRACK, true)

	if fuse_ratio > 0.0:
		var bar_color := COLOR_BAR_NORMAL
		if _fuse_remaining_ms <= URGENT_THRESHOLD_MS:
			bar_color = COLOR_BAR_URGENT
		elif _fuse_remaining_ms <= WARNING_THRESHOLD_MS:
			bar_color = COLOR_BAR_WARNING
		var fill_rect := Rect2(
			track_rect.position,
			Vector2(bar_full_width * fuse_ratio, track_rect.size.y)
		)
		_countdown_overlay.draw_rect(fill_rect, bar_color, true)


func _update_label_layout() -> void:
	var label_scale := 1.0 / _camera_zoom
	_fuse_label.size = LABEL_SIZE
	_fuse_label.scale = Vector2.ONE * label_scale
	_fuse_label.position = Vector2(
		-LABEL_SIZE.x * label_scale * 0.5,
		BADGE_TOP * _art_scale + (LABEL_AREA_HEIGHT * _art_scale - LABEL_SIZE.y * label_scale) * 0.5
	)


func _update_label_text(force: bool) -> void:
	var seconds := _fuse_remaining_ms / 1000.0
	var text := "%.1fs" % seconds
	var tier := 0
	if _fuse_remaining_ms <= URGENT_THRESHOLD_MS:
		tier = 2
	elif _fuse_remaining_ms <= WARNING_THRESHOLD_MS:
		tier = 1

	if force or text != _last_label_text:
		_last_label_text = text
		_fuse_label.text = text

	if force or tier != _last_urgency_tier:
		_last_urgency_tier = tier
		var text_color := COLOR_TEXT_NORMAL
		if tier == 2:
			text_color = COLOR_TEXT_URGENT
		elif tier == 1:
			text_color = COLOR_TEXT_WARNING
		_fuse_label.add_theme_color_override("font_color", text_color)


func _dedupe_cells(cells: Array[Vector2i]) -> Array[Vector2i]:
	var seen: Dictionary[Vector2i, bool] = {}
	var unique: Array[Vector2i] = []
	for cell in cells:
		if not seen.has(cell):
			seen[cell] = true
			unique.append(cell)
	return unique


func _sanitize_non_negative(value: float) -> float:
	if not is_finite(value) or value < 0.0:
		return 0.0
	return value
