@tool
class_name BombView
extends Node2D
## Simple, readable display of a planted bomb, its fuse countdown, and its blast preview (#105).
##
## Layering via child z_index (relative to the Bombs layer placed below Players):
## - The Bomb node itself draws the blast fill (z_index = 0), below players and below all bomb bodies/countdowns.
## - BlastPreview (z_index = 0): the blast outlines, over the fill.
## - Body (z_index = 4): above all players (other=0, squad=1, self=2) so newly planted bombs stay visible.
## - CountdownOverlay (z_index = 5): above players and bomb bodies, positioned in the upper part of the tile
##   so it stays clear of the player's squad ring (+3..+9) and name label (+9.5..+14) as well as the self arrow above the player.
##
## Each layer redraws only when what it shows changes (#429): the fill when the blast cells do, the outlines when the
## bomb turns urgent, the body when its spark frame flips, and the badge when the bar loses a pixel or changes colour.
## The pulsing fill is self_modulate and the heartbeat is Body's scale, so neither needs a redraw. Outlines are four
## filled strips, not draw_rect(..., false), which draws a polyline: WebGL creates and deletes a buffer for each
## polyline every time the layer redraws.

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
## Points around the shared shadow disc, as many as draw_circle() uses.
const SHADOW_SEGMENTS := 64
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
## What each layer showed when it last drew, so _refresh_layers() redraws only the ones that change (#429).
var _fill_dirty := true
var _drawn_outline_urgent := -1
var _drawn_frame := -1
var _drawn_shadow := false
var _drawn_badge_tier := -1
var _drawn_bar_step := -1

## A disc of radius 1 for the airborne bomb's shadow, built once for all bombs. draw_circle() makes a new polygon,
## and so a new WebGL buffer, on every redraw.
static var _shadow_disc: ArrayMesh

@onready var _blast_preview: Node2D = $BlastPreview
@onready var _body: Node2D = $Body
@onready var _countdown_overlay: Node2D = $CountdownOverlay
@onready var _fuse_label: Label = $CountdownOverlay/FuseLabel


func _ready() -> void:
	_blast_preview.draw.connect(_draw_blast_outlines)
	_body.draw.connect(_draw_bomb_body)
	_countdown_overlay.draw.connect(_draw_countdown_badge)

	set_process(_configured)
	if _configured:
		_fuse_label.visible = true
		_update_label_layout()
		_update_label_text(true)
		_queue_redraw_layers()
		_refresh_layers()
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
		_refresh_layers()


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
	var cells := _dedupe_cells(blast_cells)
	if cells != _blast_cells:
		_blast_cells = cells
		_fill_dirty = true
		_drawn_outline_urgent = -1

	if is_node_ready():
		_update_label_text(false)
		_refresh_layers()


func set_fuse_remaining_ms(remaining_ms: float) -> void:
	if not _configured:
		return
	_fuse_remaining_ms = _sanitize_non_negative(remaining_ms)
	if _fuse_remaining_ms > _fuse_duration_ms:
		_fuse_duration_ms = _fuse_remaining_ms
	if is_node_ready():
		_update_label_text(false)
		_refresh_layers()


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
	_refresh_layers()


## Redraws every layer, such as after configure().
func _queue_redraw_layers() -> void:
	_fill_dirty = true
	_drawn_outline_urgent = -1
	_drawn_frame = -1
	_drawn_badge_tier = -1
	queue_redraw()
	_blast_preview.queue_redraw()
	_body.queue_redraw()
	_countdown_overlay.queue_redraw()


## Sets the animated values that need no redraw, then redraws only the layers whose look has changed since they
## last drew. Runs every frame, so it must stay cheap.
func _refresh_layers() -> void:
	if not _configured:
		return
	var is_urgent := _is_urgent()
	var pulse := _pulse_value(is_urgent)
	var fill_alpha := lerpf(0.24, 0.42, pulse) if is_urgent else COLOR_BLAST_FILL.a
	# Color keeps 32-bit floats, so compare loosely or this would set it again every frame.
	if not is_equal_approx(self_modulate.a, fill_alpha):
		self_modulate = Color(1.0, 1.0, 1.0, fill_alpha)
	var body_scale := Vector2.ONE * (_heartbeat_scale() * _air_scale)
	if not _body.scale.is_equal_approx(body_scale):
		_body.scale = body_scale

	if _fill_dirty:
		queue_redraw()
	if _drawn_outline_urgent != int(is_urgent):
		_blast_preview.queue_redraw()
	if _drawn_frame != _body_frame(is_urgent, pulse) or _drawn_shadow or _has_shadow():
		_body.queue_redraw()
	if _drawn_badge_tier != _urgency_tier() or _drawn_bar_step != _bar_step():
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


## 0 normal, 1 warning, 2 urgent: the colour of the fuse bar and label.
func _urgency_tier() -> int:
	if _fuse_remaining_ms <= URGENT_THRESHOLD_MS:
		return 2
	if _fuse_remaining_ms <= WARNING_THRESHOLD_MS:
		return 1
	return 0


## Which frame of bomb.png shows: calm or red, with the small or the big spark.
func _body_frame(is_urgent: bool, pulse: float) -> int:
	return (SPARK_FRAMES if is_urgent else 0) + (1 if pulse > 0.5 else 0)


func _has_shadow() -> bool:
	return _air_lift > 0.5


func _bar_full_width() -> float:
	return maxf((BADGE_WIDTH - 1.2) * _art_scale, 1.0)


## How much of the fuse bar shows, in steps of one screen pixel at the camera zoom, so the badge redraws only when
## the bar visibly shrinks. Rounds up, so a fuse still burning always shows at least one step.
func _bar_step() -> int:
	return ceili(_fuse_ratio() * _bar_steps())


func _bar_steps() -> int:
	return maxi(ceili(_bar_full_width() * _camera_zoom), 1)


## The blast fill, drawn by the Bomb node under BlastPreview's outlines. Its alpha is self_modulate: the urgent
## pulse changes it without a redraw. The tiles never overlap, so this looks the same as giving each tile the alpha.
func _draw() -> void:
	_fill_dirty = false
	if not _configured:
		return
	var fill := COLOR_BLAST_FILL
	fill.a = 1.0
	for tile_rect in _blast_tile_rects():
		draw_rect(tile_rect, fill)


func _draw_blast_outlines() -> void:
	if not _configured:
		_drawn_outline_urgent = -1
		return
	var is_urgent := _is_urgent()
	_drawn_outline_urgent = int(is_urgent)
	var border := COLOR_BLAST_BORDER_URGENT if is_urgent else COLOR_BLAST_BORDER
	for tile_rect in _blast_tile_rects():
		_draw_outline(_blast_preview, tile_rect, border, BLAST_BORDER_WIDTH * _art_scale)


func _blast_tile_rects() -> Array[Rect2]:
	var half_tile := Vector2.ONE * (_tile_size * 0.5)
	var inset := BLAST_INSET * _art_scale
	var inner_size := Vector2.ONE * maxf(_tile_size - inset * 2.0, 1.0)
	var rects: Array[Rect2] = []
	for blast_cell in _blast_cells:
		var offset := Vector2(blast_cell - _cell) * _tile_size
		rects.append(Rect2(offset - half_tile + Vector2.ONE * inset, inner_size))
	return rects


## Body's scale is the heartbeat and the lob's swell (see _refresh_layers()), so it draws at one tile.
func _draw_bomb_body() -> void:
	_drawn_shadow = false
	if not _configured:
		_drawn_frame = -1
		return

	var body_scale := maxf(_body.scale.x, 0.001)
	if _has_shadow():
		# Soft ground shadow directly below the airborne bomb to convey lob height (#319). Drawn at the ground, so
		# without Body's scale.
		_drawn_shadow = true
		var shadow_radius := _tile_size * lerpf(0.28, 0.18, clampf(_air_lift / maxf(_tile_size, 1.0), 0.0, 1.0))
		_body.draw_set_transform(
			Vector2(0.0, _air_lift + _tile_size * 0.24) / body_scale, 0.0, Vector2.ONE * (shadow_radius / body_scale)
		)
		_body.draw_mesh(_get_shadow_disc(), null, Transform2D.IDENTITY, COLOR_SHADOW)
		_body.draw_set_transform(Vector2.ZERO)

	var is_urgent := _is_urgent()
	_drawn_frame = _body_frame(is_urgent, _pulse_value(is_urgent))
	var frame_size := Vector2(BOMB_TEXTURE.get_width() / float(BODY_FRAMES), BOMB_TEXTURE.get_height())
	_body.draw_texture_rect_region(
		BOMB_TEXTURE,
		Rect2(Vector2.ONE * (-_tile_size * 0.5), Vector2.ONE * _tile_size),
		Rect2(Vector2(_drawn_frame * frame_size.x, 0.0), frame_size)
	)


func _draw_countdown_badge() -> void:
	if not _configured:
		_drawn_badge_tier = -1
		return

	var s := _art_scale
	var tier := _urgency_tier()
	_drawn_badge_tier = tier
	_drawn_bar_step = _bar_step()

	var badge_rect := Rect2(
		Vector2(-BADGE_WIDTH * 0.5, BADGE_TOP) * s,
		Vector2(BADGE_WIDTH, BADGE_HEIGHT) * s
	)
	_countdown_overlay.draw_rect(badge_rect, COLOR_BADGE_BG, true)
	_draw_outline(
		_countdown_overlay,
		badge_rect,
		COLOR_BADGE_BORDER_URGENT if tier == 2 else COLOR_BADGE_BORDER,
		BADGE_BORDER_WIDTH * s
	)

	var bar_margin := 0.6 * s
	var bar_full_width := _bar_full_width()
	var bar_y := badge_rect.end.y - BADGE_BAR_HEIGHT * s - 0.25 * s
	var track_rect := Rect2(
		Vector2(badge_rect.position.x + bar_margin, bar_y),
		Vector2(bar_full_width, BADGE_BAR_HEIGHT * s)
	)
	_countdown_overlay.draw_rect(track_rect, COLOR_BAR_TRACK, true)

	if _drawn_bar_step > 0:
		var bar_color := COLOR_BAR_NORMAL
		if tier == 2:
			bar_color = COLOR_BAR_URGENT
		elif tier == 1:
			bar_color = COLOR_BAR_WARNING
		var fill_rect := Rect2(
			track_rect.position,
			Vector2(bar_full_width * _drawn_bar_step / float(_bar_steps()), track_rect.size.y)
		)
		_countdown_overlay.draw_rect(fill_rect, bar_color, true)


## Draws rect's outline like draw_rect(rect, color, false, width), centred on its edges, as four filled strips that
## do not overlap, so a see-through colour stays even at the corners. Filled rects need no WebGL buffer.
static func _draw_outline(item: CanvasItem, rect: Rect2, color: Color, width: float) -> void:
	var half := width * 0.5
	if width >= rect.size.x or width >= rect.size.y:
		item.draw_rect(rect.grow(half), color)
		return
	var outer := rect.grow(half)
	var side_top := rect.position.y + half
	var side_height := rect.size.y - width
	item.draw_rect(Rect2(outer.position, Vector2(outer.size.x, width)), color)
	item.draw_rect(Rect2(outer.position.x, rect.end.y - half, outer.size.x, width), color)
	item.draw_rect(Rect2(outer.position.x, side_top, width, side_height), color)
	item.draw_rect(Rect2(rect.end.x - half, side_top, width, side_height), color)


static func _get_shadow_disc() -> ArrayMesh:
	if _shadow_disc != null:
		return _shadow_disc
	var points := PackedVector2Array([Vector2.ZERO])
	var indices := PackedInt32Array()
	for i in SHADOW_SEGMENTS:
		points.append(Vector2.from_angle(TAU * i / SHADOW_SEGMENTS))
		indices.append_array([0, i + 1, (i + 1) % SHADOW_SEGMENTS + 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = indices
	_shadow_disc = ArrayMesh.new()
	_shadow_disc.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _shadow_disc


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
	var tier := _urgency_tier()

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
