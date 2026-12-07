@tool
extends Node2D

const ArtStyle = preload("res://match/art_style.gd")
## Facings a snapshot can send. Every character's SpriteFrames has idle_<facing> and walk_<facing>
## for each of them. How many frames each one has, and how fast it plays, is up to that SpriteFrames.
const FACINGS: Array[String] = ["down", "left", "right", "up"]

## Snapshots move a player one whole tile at a time. On screen the player slides to the new tile over this
## many seconds: the time the server takes per tile at its default MOVEMENT_SPEED of 5 tiles a second.
const STEP_TIME := 0.2
## A move longer than this many tiles, or not in a straight line, jumps instead of sliding, so a spawn or a
## gap in snapshots never slides through walls.
const MAX_SLIDE_TILES := 2.0
## The walk keeps playing this many seconds after a slide ends, so a player who keeps walking does not flash
## the standing pose while the next snapshot is on its way.
const WALK_HOLD := 0.1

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

## Turns a knocked-out player's sprite grey. COLOR is already the texture colour times modulate.
const GREY_SHADER := """
shader_type canvas_item;

void fragment() {
	COLOR.rgb = vec3(dot(COLOR.rgb, vec3(0.299, 0.587, 0.114)));
}
"""

## Player characters (#236): client/assets/player/characters/<name>.png, built by make_sprites.gd.
## Each sheet has one column per facing in FACINGS order and one row per walk frame; row 0 is the standing pose.
const CHARACTERS_DIR := "res://assets/player/characters/"
const CHARACTER_WALK_FRAMES := 4
## Frames per second of a character's walk, as in me_frames.tres and others_frames.tres.
const CHARACTER_FPS := 8.0
const GHOST_FADE_SEC := 0.35
const GHOST_SPEED_SCALE := 0.8
const GHOST_STEP_TIME := STEP_TIME / GHOST_SPEED_SCALE
## Gentle upward hover for active ghosts, in pixels of 16 px art.
const GHOST_BOB_AMPLITUDE := 1.25
const GHOST_BOB_SPEED := 3.0

## Warnings already logged, so a bad facing or a missing animation logs once instead of on every snapshot.
static var _warned: Dictionary[String, bool] = {}
## Shared by every knocked-out player. Made on first use.
static var _grey_material: ShaderMaterial
## character name -> SpriteFrames, shared by every player with that character. Made on first use.
static var _character_frames: Dictionary[String, SpriteFrames] = {}

var _side: int = ArtStyle.Side.OTHER_SQUAD
var _has_side := false
## How many TileSet pixels one pixel of 16 px art covers: 1 for 16 px tiles, 6 for the 96 px placeholders.
var _art_scale := 1.0
## TileSet tile height in pixels, from set_side().
var _tile_size := float(ArtStyle.TILE_SIZE)

## Your animations.
@export var me: SpriteFrames:
	set(value):
		me = value
		_apply_frames()
## The animations every other player shares.
@export var others: SpriteFrames:
	set(value):
		others = value
		_apply_frames()
## The roster's character for this player (#236), or null to use me or others.
var _character: SpriteFrames

## On: this player is you and uses me. Off: someone else, using others.
## configure() sets it in a match. In the editor, untick it to watch the others' walk instead of yours.
@export var is_me := true:
	set(value):
		is_me = value
		_apply_frames()

## Facing from the latest snapshot. Shown while the player stands still.
var _facing := "down"
## Direction of the current or last slide. Shown while walking, so a player never slides one way facing
## another, for example when a key is tapped during the server's move cooldown.
var _walk_facing := "down"
var _walk_left := 0.0
var _placed := false
## Tile centres still to slide to, oldest first. The last one is where the latest snapshot put the player.
var _path: Array[Vector2] = []
## Pixels per second, set by move_to() so the whole _path takes STEP_TIME.
var _slide_speed := 0.0
## True while show_motion() is moving the player.
var _moving := false
var _knocked_out := false
var _ghost := false
var _ghost_gone := false
var _ghost_bob_time := 0.0
var _ghost_fade: Tween
## Seconds of invulnerability left, so of blinking. Each snapshot sets it again.
var _invulnerable_left := 0.0
## Seconds since the blink started, so the blink keeps its rhythm when a snapshot updates _invulnerable_left.
var _blink_time := 0.0

@onready var _body: AnimatedSprite2D = $Body
@onready var _name_label: Label = $NameLabel


func configure(display_name: String, is_local: bool) -> void:
	is_me = is_local
	_name_label.text = display_name
	_name_label.z_index = NAME_LABEL_Z_INDEX


## Draws this player as the named character from the roster (#236). An empty or unknown name, for example
## from an older server or a character this build doesn't have, keeps the default me or others sprites.
func set_character(character: String) -> void:
	_character = _frames_for(character) if not character.is_empty() else null
	_apply_frames()


## Shows which side this player is on (#117). tile_size is the TileSet tile height in pixels and
## camera_zoom the match camera's zoom, so the name keeps the same size on screen at any zoom.
func set_side(side: int, tile_size: float, camera_zoom: float) -> void:
	_side = side
	_has_side = true
	_tile_size = tile_size
	_art_scale = tile_size / float(ArtStyle.TILE_SIZE)
	_update_body_position()
	var label_scale := 1.0 / camera_zoom
	_name_label.scale = Vector2.ONE * label_scale
	_name_label.position = Vector2(-_name_label.size.x * label_scale / 2.0, NAME_LABEL_TOP * _art_scale)
	_name_label.add_theme_color_override("font_color", ArtStyle.side_name_color(_side))
	_update_z_index()
	queue_redraw()


func get_side() -> int:
	return _side


## A knocked-out player stays on their tile in grey at ArtStyle.KNOCKED_OUT_OPACITY, under the living players.
## They have no ring, arrow or name: a name would show through the name of a living player on the same tile,
## and your arrow over a squadmate standing on you would point at them.
func set_knocked_out(knocked_out: bool) -> void:
	if knocked_out == _knocked_out:
		return
	_knocked_out = knocked_out
	if not _ghost and not _ghost_gone:
		_body.material = _grey() if knocked_out else null
		modulate.a = ArtStyle.KNOCKED_OUT_OPACITY if knocked_out else 1.0
	_name_label.visible = not knocked_out
	if knocked_out:
		set_invulnerable(0.0)
		# The server moves players before it resolves blasts, so the snapshot that knocks someone out can also
		# step them onto a new tile. Stand them there at once instead of walking there grey.
		if not _path.is_empty():
			position = _path.back()
			_path.clear()
		_moving = false
		_walk_left = 0.0
		_show_state()
	_update_z_index()
	queue_redraw()


func is_knocked_out() -> bool:
	return _knocked_out


func is_ghost() -> bool:
	return _ghost


func is_ghost_gone() -> bool:
	return _ghost_gone


## Ghosts keep their character with a blue tint, hover gently at 80% speed, fade while spectating, and reappear if they return.
func set_ghost_state(active: bool, gone: bool) -> void:
	if active == _ghost and gone == _ghost_gone:
		return
	var fade := _ghost and gone
	_ghost = active
	_ghost_gone = gone
	if _ghost_fade != null:
		_ghost_fade.kill()
		_ghost_fade = null
	if active:
		_body.material = null
		_body.speed_scale = GHOST_SPEED_SCALE
		_ghost_bob_time = 0.0
		modulate = ArtStyle.GHOST_TINT
		modulate.a = ArtStyle.GHOST_OPACITY
		_placed = false # Land at the server's tile immediately on the next position update.
		_update_body_position()
		set_process(true)
	elif fade or gone:
		_body.speed_scale = 1.0
		_path.clear()
		_moving = false
		_walk_left = 0.0
		_show_state()
		_update_body_position()
		if fade:
			_ghost_fade = create_tween()
			_ghost_fade.tween_property(self, "modulate:a", 0.0, GHOST_FADE_SEC)
		else:
			modulate.a = 0.0
	else:
		_body.speed_scale = 1.0
		_update_body_position()
		_body.material = _grey() if _knocked_out else null
		modulate = Color(1.0, 1.0, 1.0, ArtStyle.KNOCKED_OUT_OPACITY if _knocked_out else 1.0)
	_update_z_index()


## Blinks for the given seconds, the invulnerability left after losing a heart. 0 or less stops the blink.
## A knocked-out player never blinks.
func set_invulnerable(seconds: float) -> void:
	var left := 0.0 if _knocked_out else maxf(seconds, 0.0)
	if left > 0.0 and _invulnerable_left <= 0.0:
		_blink_time = 0.0
	_invulnerable_left = left
	if left > 0.0:
		set_process(true)
	_show_blink()


func is_blinking() -> bool:
	return _invulnerable_left > 0.0


## True in the dim half of each blink. A player hidden on a shared tile blinks on their overlap marker instead.
func is_dimmed() -> bool:
	return _invulnerable_left > 0.0 and fmod(_blink_time, ArtStyle.BLINK_PERIOD) < ArtStyle.BLINK_PERIOD / 2.0


## Facing from the latest snapshot.
func get_facing() -> String:
	return _facing


## True while the player is on the way to a tile.
func is_sliding() -> bool:
	return _moving or not _path.is_empty()


## Moves the player to target, the centre of the tile in the latest snapshot. The first call places the player.
## After that, a step to a nearby tile slides there over STEP_TIME and plays the walk.
func move_to(target: Vector2) -> void:
	var last: Vector2 = _path.back() if not _path.is_empty() else position
	if _placed and target == last:
		return
	var offset := target - last
	var straight := is_zero_approx(offset.x) or is_zero_approx(offset.y)
	var slide := _placed and straight and offset.length() <= MAX_SLIDE_TILES * _tile_size
	_placed = true
	if not slide:
		_path.clear()
		position = target
		_walk_left = 0.0
		_show_state()
		return
	if _path.is_empty():
		_walk_facing = _facing_toward(target - position)
	_path.append(target)
	# One tile normally takes STEP_TIME. If the last slide has not ended, go faster, so the player
	# always reaches the latest tile STEP_TIME after its snapshot and never falls further behind.
	var length := position.distance_to(_path[0])
	for i in range(1, _path.size()):
		length += _path[i - 1].distance_to(_path[i])
	_slide_speed = length / (GHOST_STEP_TIME if _ghost else STEP_TIME)
	_walk_left = WALK_HOLD
	set_process(true)
	_show_state()


## Draws the player at `at`, for match.gd, which works out every frame where each player should be (#97). While
## moving, the walk plays towards walk_facing and keeps going for WALK_HOLD seconds after the player stops.
func show_motion(at: Vector2, walk_facing: String, moving: bool) -> void:
	_placed = true
	_path.clear()
	position = at
	_moving = moving
	if moving:
		_walk_facing = walk_facing
		_walk_left = WALK_HOLD
		set_process(true)
	_show_state()


## Puts the player on `at` at once, standing: a spawn, a knockout or a ghost landing.
func place_at(at: Vector2) -> void:
	_placed = true
	_path.clear()
	position = at
	_moving = false
	_walk_left = 0.0
	_show_state()


func set_facing(facing: String) -> void:
	if not FACINGS.has(facing):
		_warn_once("Player.set_facing() ignored unknown facing '%s'." % facing)
		return

	_facing = facing
	_show_state()


func _ready() -> void:
	_apply_frames()
	# Only sliding and the walk after it need _process, so players standing still cost nothing per frame.
	set_process(false)


## Gives Body the animations that is_me picks.
func _apply_frames() -> void:
	# Exported values are set before the Body child is ready; _ready() applies them then.
	if not is_node_ready():
		return
	if _character != null:
		_body.sprite_frames = _character
	else:
		_body.sprite_frames = me if is_me else others
	if Engine.is_editor_hint():
		# Editor preview: Body plays the animation set on it in player.tscn (walk_down) or the one you pick.
		# A new SpriteFrames stops Body, so play again, and ticking Is Me shows both characters moving.
		if _body.sprite_frames != null and _body.sprite_frames.has_animation(_body.animation):
			_body.play()
		return
	_show_state()
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_EDITOR_PRE_SAVE:
		# Save Body on its first frame, so the preview playing in the editor does not change player.tscn.
		_body.set_frame_and_progress(0, 0.0)


func _process(delta: float) -> void:
	if _ghost:
		_ghost_bob_time += delta
		_update_body_position()
	if _invulnerable_left > 0.0:
		_invulnerable_left = maxf(_invulnerable_left - delta, 0.0)
		_blink_time += delta
		_show_blink()
	if not _path.is_empty():
		_slide(delta)
		_walk_left = WALK_HOLD
		return
	if _walk_left > 0.0:
		_walk_left -= delta
		if _walk_left <= 0.0:
			_show_state()
	if _walk_left <= 0.0 and _invulnerable_left <= 0.0 and not _ghost:
		set_process(false)


func _update_body_position() -> void:
	if _body == null:
		return
	var lift := BODY_LIFT
	if _ghost:
		lift += (sin(_ghost_bob_time * GHOST_BOB_SPEED) * 0.5 + 0.5) * GHOST_BOB_AMPLITUDE
	_body.position.y = -lift * _art_scale


## Dims Body in the first half of each BLINK_PERIOD while invulnerable, so a hit shows at once.
func _show_blink() -> void:
	_body.modulate.a = ArtStyle.BLINK_OPACITY if is_dimmed() else 1.0


## Living players draw over the knocked-out, and your squad and you over everyone else.
func _update_z_index() -> void:
	if _ghost and is_me:
		z_index = ArtStyle.EXPLOSIONS_Z_INDEX + 1
		return
	if _knocked_out:
		z_index = 0
		return
	match _side:
		ArtStyle.Side.SELF:
			z_index = 2
		ArtStyle.Side.SQUAD:
			z_index = 1
		_:
			z_index = 0


## Slides along _path through each tile in turn, so a turn goes round the corner instead of across it.
func _slide(delta: float) -> void:
	var step := _slide_speed * delta
	while not _path.is_empty():
		var to_next := position.distance_to(_path[0])
		if step < to_next:
			position = position.move_toward(_path[0], step)
			return
		step -= to_next
		position = _path.pop_front()
		if not _path.is_empty():
			# Round a corner: face the next tile.
			_walk_facing = _facing_toward(_path[0] - position)
			_show_state()


## Plays walk_<facing> while the player is walking, and idle_<facing> when they stand still.
func _show_state() -> void:
	var walking := _walk_left > 0.0
	var animation := ("walk_" + _walk_facing) if walking else ("idle_" + _facing)
	var frames := _body.sprite_frames
	if frames == null or not frames.has_animation(animation):
		_warn_once("Player SpriteFrames has no animation '%s'." % animation)
		return
	if _body.animation == animation and _body.is_playing():
		return
	# Turning while walking keeps the step, so the walk does not restart at every turn.
	var keep_step := _body.is_playing() and _body.animation.begins_with("walk_") and animation.begins_with("walk_")
	var frame := _body.frame
	var progress := _body.frame_progress
	_body.play(animation)
	if keep_step and frame < frames.get_frame_count(animation):
		_body.set_frame_and_progress(frame, progress)


static func _facing_toward(offset: Vector2) -> String:
	if absf(offset.x) > absf(offset.y):
		return "right" if offset.x > 0.0 else "left"
	return "down" if offset.y > 0.0 else "up"


## SpriteFrames for a character sheet, with idle_<facing> and walk_<facing> laid out as in me_frames.tres.
## Returns null, with one warning, when the build has no sheet for the name.
static func _frames_for(character: String) -> SpriteFrames:
	if _character_frames.has(character):
		return _character_frames[character]
	var path := CHARACTERS_DIR + character + ".png"
	var frames: SpriteFrames = null
	if character.is_valid_filename() and ResourceLoader.exists(path):
		var sheet := load(path) as Texture2D
		frames = SpriteFrames.new()
		frames.remove_animation(&"default")
		var size := Vector2(sheet.get_width() / FACINGS.size(), sheet.get_height() / CHARACTER_WALK_FRAMES)
		for column in FACINGS.size():
			var idle := "idle_" + FACINGS[column]
			var walk := "walk_" + FACINGS[column]
			for animation in [idle, walk]:
				frames.add_animation(animation)
				frames.set_animation_speed(animation, CHARACTER_FPS)
				frames.set_animation_loop(animation, true)
			for row in CHARACTER_WALK_FRAMES:
				var frame := AtlasTexture.new()
				frame.atlas = sheet
				frame.region = Rect2(Vector2(column, row) * size, size)
				frame.filter_clip = true
				frames.add_frame(walk, frame)
				if row == 0:
					frames.add_frame(idle, frame)
	else:
		_warn_once("Player has no sprites for character '%s'; drawing the default ones." % character)
	_character_frames[character] = frames
	return frames


static func _grey() -> ShaderMaterial:
	if _grey_material == null:
		var shader := Shader.new()
		shader.code = GREY_SHADER
		_grey_material = ShaderMaterial.new()
		_grey_material.shader = shader
	return _grey_material


static func _warn_once(message: String) -> void:
	if _warned.has(message):
		return
	_warned[message] = true
	push_warning(message)


func _draw() -> void:
	# Drawn before the Body child, so the ring sits under the sprite.
	if not _has_side or _knocked_out:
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
	var frames := _body.sprite_frames
	if frames == null or not frames.has_animation(_body.animation) or frames.get_frame_count(_body.animation) == 0:
		return 0.0
	return float(frames.get_frame_texture(_body.animation, 0).get_height()) * _body.scale.y
