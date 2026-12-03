extends Node2D

const ArtStyle = preload("res://match/art_style.gd")
## Frame order in the player sprite sheets. Keep this order when replacing them.
const FACING_FRAMES := {
	"down": 0,
	"left": 1,
	"right": 2,
	"up": 3,
}

## The sheets have one row per walk frame (#119). Row 0 is the standing pose.
## Frames per second of the walk cycle.
const WALK_FPS := 8.0
## Snapshots move a player one whole tile at a time. The walk cycle keeps playing this many seconds
## after the last tile change, so a player who keeps walking animates without stopping between tiles.
const WALK_HOLD := 0.5

## Marker shapes in pixels of 16 px art. They scale with the tile size, so they fit any TileSet.
const RING_CENTER_Y := 6.0
const RING_RADIUS := 8.0
const RING_OUTLINE_WIDTH := 1.0
const RING_COLOR_WIDTH := 2.5
const RING_SQUASH := 0.375
const ARROW_HALF_WIDTH := 4.0
const ARROW_HEIGHT := 5.0
const ARROW_GAP := 1.5
## The body is lifted so the feet stand in the ring instead of hiding it.
const BODY_LIFT := 3.0
## Top of the name label, below the ring.
const NAME_LABEL_TOP := 9.5

## Keep name labels above overlap badges (z_index 10) so a badge never cuts the name from the tile above.
const NAME_LABEL_Z_INDEX := 20

## Unknown facings already warned about, so a bad value logs once instead of on every snapshot.
static var _warned_facings: Dictionary[String, bool] = {}

var _side: int = ArtStyle.Side.OTHER_SQUAD
var _has_side := false
## How many TileSet pixels one pixel of 16 px art covers: 1 for 16 px tiles, 6 for the 96 px placeholders.
var _art_scale := 1.0

@export var local_texture: Texture2D
@export var remote_texture: Texture2D

var _facing_column := 0
var _walk_rows := 1
var _walk_time := 0.0
var _walk_left := 0.0
var _placed := false
var _last_position := Vector2.ZERO

@onready var _body: Sprite2D = $Body
@onready var _name_label: Label = $NameLabel


func configure(display_name: String, is_local: bool) -> void:
	_body.texture = local_texture if is_local else remote_texture
	# Square frames: 4 facings across, so the sheet is as many rows tall as it has walk frames.
	var frame_size := _body.texture.get_width() / FACING_FRAMES.size()
	_walk_rows = maxi(1, _body.texture.get_height() / frame_size)
	_body.vframes = _walk_rows
	_name_label.text = display_name
	_name_label.z_index = NAME_LABEL_Z_INDEX


## Shows which side this player is on (#117). tile_size is the TileSet tile height in pixels and
## camera_zoom the match camera's zoom, so the name keeps the same size on screen at any zoom.
func set_side(side: int, tile_size: float, camera_zoom: float) -> void:
	_side = side
	_has_side = true
	_art_scale = tile_size / float(ArtStyle.TILE_SIZE)
	_body.position.y = -BODY_LIFT * _art_scale
	var label_scale := 1.0 / camera_zoom
	_name_label.scale = Vector2.ONE * label_scale
	_name_label.position = Vector2(-_name_label.size.x * label_scale / 2.0, NAME_LABEL_TOP * _art_scale)
	_name_label.add_theme_color_override("font_color", ArtStyle.side_name_color(_side))
	match _side:
		ArtStyle.Side.SELF:
			z_index = 2
		ArtStyle.Side.SQUAD:
			z_index = 1
		_:
			z_index = 0
	queue_redraw()


func get_side() -> int:
	return _side


func set_facing(facing: String) -> void:
	if not FACING_FRAMES.has(facing):
		if not _warned_facings.has(facing):
			_warned_facings[facing] = true
			push_warning("Player.set_facing() ignored unknown facing '%s'." % facing)
		return

	_facing_column = FACING_FRAMES[facing]
	_update_frame()


func _ready() -> void:
	# Walking is started by a change of position, so idle players need no _process.
	set_notify_local_transform(true)
	set_process(false)


func _notification(what: int) -> void:
	if what != NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		return
	# match.gd sets the position on every snapshot, so only a new tile counts as a step.
	if _placed and position == _last_position:
		return
	var is_step := _placed
	_placed = true
	_last_position = position
	# The first placement is the spawn, not a step.
	if not is_step:
		return
	_walk_left = WALK_HOLD
	set_process(true)


func _process(delta: float) -> void:
	_walk_left -= delta
	if _walk_left <= 0.0:
		_walk_time = 0.0
		set_process(false)
	else:
		_walk_time += delta
	_update_frame()


func _update_frame() -> void:
	var row := int(_walk_time * WALK_FPS) % _walk_rows if _walk_left > 0.0 else 0
	_body.frame = row * FACING_FRAMES.size() + _facing_column


func _draw() -> void:
	# Drawn before the Body child, so the ring sits under the sprite.
	if not _has_side:
		return
	var color := ArtStyle.side_color(_side)
	var s := _art_scale
	draw_set_transform(Vector2(0.0, RING_CENTER_Y * s), 0.0, Vector2(1.0, RING_SQUASH))
	draw_circle(Vector2.ZERO, RING_RADIUS * s, ArtStyle.MARKER_OUTLINE_COLOR)
	draw_circle(Vector2.ZERO, (RING_RADIUS - RING_OUTLINE_WIDTH) * s, color)
	draw_circle(Vector2.ZERO, (RING_RADIUS - RING_OUTLINE_WIDTH - RING_COLOR_WIDTH) * s, ArtStyle.MARKER_OUTLINE_COLOR)
	draw_set_transform(Vector2.ZERO)

	if _side == ArtStyle.Side.SELF:
		var body_top := _body.position.y - _body_height() / 2.0
		var tip := Vector2(0.0, body_top - ARROW_GAP * s)
		var arrow := PackedVector2Array([
			tip + Vector2(-ARROW_HALF_WIDTH, -ARROW_HEIGHT) * s,
			tip + Vector2(ARROW_HALF_WIDTH, -ARROW_HEIGHT) * s,
			tip,
		])
		draw_colored_polygon(arrow, color)
		arrow.append(arrow[0])
		draw_polyline(arrow, ArtStyle.MARKER_OUTLINE_COLOR, RING_OUTLINE_WIDTH * s)


func _body_height() -> float:
	if _body.texture == null:
		return 0.0
	return float(_body.texture.get_height()) / _body.vframes * _body.scale.y
