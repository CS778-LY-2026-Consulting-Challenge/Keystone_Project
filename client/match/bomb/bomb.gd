@tool
class_name BombView
extends Node2D
## Simple, readable display of a planted bomb, its fuse countdown, and its blast preview (#105).
##
## Layering via child z_index (relative to the Bombs layer placed below Players):
## - BlastPreview (z_index = 0): below players and below all bomb bodies/countdowns.
## - Body (z_index = 4): above all players (other=0, squad=1, self=2) so newly planted bombs stay visible.
## - CountdownOverlay (z_index = 5): above players and bomb bodies, positioned in the upper part of the tile
##   so it stays clear of the player's squad ring (+3..+9) and name label (+9.5..+14) as well as the self arrow (-15.5..-10.5).

const ArtStyle = preload("res://match/art_style.gd")

## Shapes are authored in 16 px art units and scaled by _art_scale so they match any TileSet size (#117).
const BLAST_INSET := 0.75
const BLAST_BORDER_WIDTH := 0.75
const BODY_CENTER_Y := 0.0
const BODY_OUTLINE_RADIUS := 3.5
const BODY_RADIUS := 2.8
const HIGHLIGHT_OFFSET := Vector2(-1.0, -1.0)
const HIGHLIGHT_RADIUS := 0.85
const SHADOW_CENTER := Vector2(0.0, 2.9)
const SHADOW_RADIUS := 3.1
const SHADOW_SQUASH := 0.35
const CAP_SIZE := Vector2(2.2, 1.0)
const CAP_TOP_Y := -3.6
const WICK_START := Vector2(1.0, -3.1)
const WICK_MID := Vector2(3.0, -3.2)
const WICK_END := Vector2(4.4, -2.1)
const WICK_WIDTH := 0.7
const SPARK_RADIUS := 1.0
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
const COLOR_SHADOW := Color(0.06, 0.05, 0.1, 0.45)
const COLOR_BODY := Color("262a38")
const COLOR_BODY_URGENT := Color("47242b")
const COLOR_HIGHLIGHT := Color("6e7894")
const COLOR_CAP := Color("555c70")
const COLOR_WICK := Color("d9b372")
const COLOR_SPARK_OUTER := Color("ff9e2c")
const COLOR_SPARK_INNER := Color("fff6c4")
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


func get_blast_cells() -> Array[Vector2i]:
	return _blast_cells.duplicate()


func _process(delta: float) -> void:
	if not _configured:
		set_process(false)
		return

	_pulse_time += delta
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

	var s := _art_scale
	var is_urgent := _is_urgent()
	var pulse := _pulse_value(is_urgent)
	var fuse_ratio := _fuse_ratio()

	_body.draw_set_transform(SHADOW_CENTER * s, 0.0, Vector2(1.0, SHADOW_SQUASH))
	_body.draw_circle(Vector2.ZERO, SHADOW_RADIUS * s, COLOR_SHADOW)
	_body.draw_set_transform(Vector2.ZERO)

	var body_center := Vector2(0.0, BODY_CENTER_Y * s)
	var body_color := COLOR_BODY.lerp(COLOR_BODY_URGENT, pulse) if is_urgent else COLOR_BODY
	_body.draw_circle(body_center, BODY_OUTLINE_RADIUS * s, ArtStyle.MARKER_OUTLINE_COLOR)
	_body.draw_circle(body_center, BODY_RADIUS * s, body_color)
	_body.draw_circle(body_center + HIGHLIGHT_OFFSET * s, HIGHLIGHT_RADIUS * s, COLOR_HIGHLIGHT)

	var cap_rect := Rect2(
		Vector2(-CAP_SIZE.x * 0.5, CAP_TOP_Y) * s,
		CAP_SIZE * s
	)
	_body.draw_rect(cap_rect.grow(0.4 * s), ArtStyle.MARKER_OUTLINE_COLOR, true)
	_body.draw_rect(cap_rect, COLOR_CAP, true)

	# Burn the wick down slightly as the fuse approaches zero.
	var wick_tip := WICK_START.lerp(WICK_MID, clampf(fuse_ratio * 2.0, 0.15, 1.0))
	if fuse_ratio > 0.5:
		wick_tip = WICK_MID.lerp(WICK_END, (fuse_ratio - 0.5) * 2.0)
	var wick_points := PackedVector2Array([WICK_START * s])
	if fuse_ratio > 0.5:
		wick_points.append(WICK_MID * s)
	wick_points.append(wick_tip * s)
	_body.draw_polyline(wick_points, ArtStyle.MARKER_OUTLINE_COLOR, (WICK_WIDTH + 0.6) * s)
	_body.draw_polyline(wick_points, COLOR_WICK, WICK_WIDTH * s)

	var spark_scale := lerpf(0.8, 1.25, pulse)
	var spark_pos := wick_tip * s
	_body.draw_circle(spark_pos, SPARK_RADIUS * spark_scale * s, COLOR_SPARK_OUTER)
	_body.draw_circle(spark_pos, SPARK_RADIUS * 0.5 * spark_scale * s, COLOR_SPARK_INNER)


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
