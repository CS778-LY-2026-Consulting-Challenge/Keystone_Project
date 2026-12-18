@tool
extends Node2D

const ArtStyle = preload("res://match/art_style.gd")
const SELF_ARROW_SCENE := preload("res://match/player/self_arrow.tscn")
const SkillEffectScript = preload("res://match/player/skill_effect.gd")
const POWER_UPS_TEX := preload("res://assets/power_ups/power_ups.png")
## Mischief Skull frame index in assets/power_ups/power_ups.png (#322).
const SKULL_ICON_INDEX := 11
const CURSE_DEFAULT_DURATION_MS := 8000
const CURSE_ICON_SIZE := 9.0
const CURSE_BAR_WIDTH := 10.0
const CURSE_BAR_HEIGHT := 2.0
const CURSE_BOB_AMPLITUDE := 1.0
const CURSE_BOB_SPEED := 5.5
const CURSE_ACCENT_COLORS := {
	"reverse": Color("a5608b"),
	"slow": Color("79b8ce"),
	"no_bomb": Color("e0394c"),
	"auto_bomb": Color("ff9554"),
}
## Facings a snapshot can send. Every character's SpriteFrames has idle_<facing> and walk_<facing>
## for each of them. How many frames each one has, and how fast it plays, is up to that SpriteFrames.
const FACINGS: Array[String] = ["down", "left", "right", "up"]

## The walk keeps playing this many seconds after a slide ends, so a player who keeps walking does not flash
## the standing pose between steps.
const WALK_HOLD := 0.1

## Marker shapes in pixels of 16 px art. They scale with the tile size, so they fit any TileSet.
const RING_CENTER_Y := 6.0
const RING_RADIUS := 8.0
const RING_OUTLINE_WIDTH := 1.0
const RING_COLOR_WIDTH := 2.5
const RING_SQUASH := 0.375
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
## Ghosts walk at 80% speed (MovementSim.GHOST_MOVEMENT_FACTOR), so their walk animation plays at 80% too.
const GHOST_SPEED_SCALE := 0.8
## Gentle upward hover for active ghosts, in pixels of 16 px art.
const GHOST_BOB_AMPLITUDE := 1.25
const GHOST_BOB_SPEED := 3.0

## Warnings already logged, so a bad facing or a missing animation logs once instead of on every snapshot.
static var _warned: Dictionary[String, bool] = {}
## Shared by every knocked-out player. Made on first use.
static var _grey_material: ShaderMaterial
## Whether warm_up_shaders() has drawn the grey material once (#446).
static var _shaders_warmed := false
## character name -> SpriteFrames, shared by every player with that character. Made on first use.
static var _character_frames: Dictionary[String, SpriteFrames] = {}

var _side: int = ArtStyle.Side.OTHER_SQUAD
var _has_side := false
## How many TileSet pixels one pixel of 16 px art covers: 1 for 16 px tiles, 6 for the 96 px placeholders.
var _art_scale := 1.0
var _head_arrow: Node2D
var _head_arrow_enabled := true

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
## True while show_motion() is moving the player.
var _moving := false
var _knocked_out := false
var _ghost := false
var _ghost_gone := false
var _in_cover := false
var _hidden_in_cover := false
var _ghost_bob_time := 0.0
var _ghost_fade: Tween
## Seconds of invulnerability left, so of blinking. Each snapshot sets it again.
var _invulnerable_left := 0.0
## Seconds since the blink started, so the blink keeps its rhythm when a snapshot updates _invulnerable_left.
var _blink_time := 0.0
## Active Mischief Skull curse visual indicator (#322), built in code so player.tscn stays untouched.
var _curse_indicator: Node2D
var _curse_type := ""
var _curse_remaining_ms := 0
var _curse_duration_ms := CURSE_DEFAULT_DURATION_MS
var _curse_time := 0.0
## What this player's class skill is doing (#430), drawn in code so player.tscn stays untouched.
var _skill_effect: SkillEffectScript
## Extra lift, in art pixels, for a Mushy riding on someone's head (#430).
var _skill_lift := 0.0
## The skill state from the latest snapshot ("" when none).
var _skill_state := ""
## Mushy on a head draws this far above the host, in art pixels.
const RIDE_LIFT := 9.0

@onready var _body: AnimatedSprite2D = $Body
@onready var _name_label: Label = $NameLabel


func configure(display_name: String, is_local: bool) -> void:
	is_me = is_local
	_name_label.text = display_name
	_name_label.z_index = NAME_LABEL_Z_INDEX


## Draws this player as the named character from the roster (#236). An empty or unknown name, for example
## from an older server or a character this build doesn't have, keeps the default me or others sprites.
func set_character(character: String) -> void:
	_character = frames_for(character) if not character.is_empty() else null
	_apply_frames()


## Shows which side this player is on (#117). tile_size is the TileSet tile height in pixels and
## camera_zoom the match camera's zoom, so the name keeps the same size on screen at any zoom.
func set_side(side: int, tile_size: float, camera_zoom: float) -> void:
	_side = side
	_has_side = true
	_art_scale = tile_size / float(ArtStyle.TILE_SIZE)
	# You and your squadmates get an arrow over the head, in the side's colour: yellow for you, blue for them.
	if side in [ArtStyle.Side.SELF, ArtStyle.Side.SQUAD] and _head_arrow == null:
		_head_arrow = SELF_ARROW_SCENE.instantiate() as Node2D
		add_child(_head_arrow, false, INTERNAL_MODE_BACK)
	if _head_arrow != null:
		(_head_arrow.get_node("Fill") as Polygon2D).color = ArtStyle.side_color(side)
		_head_arrow.scale = Vector2.ONE * _art_scale
		_update_head_arrow_visibility()
	_update_body_position()
	var label_scale := 1.0 / camera_zoom
	_name_label.scale = Vector2.ONE * label_scale
	_name_label.position = Vector2(-_name_label.size.x * label_scale / 2.0, NAME_LABEL_TOP * _art_scale)
	_name_label.add_theme_color_override("font_color", ArtStyle.side_name_color(_side))
	_update_z_index()
	queue_redraw()


func get_side() -> int:
	return _side


## The round ends even for players who are still alive in the final snapshot.
func set_head_arrow_enabled(enabled: bool) -> void:
	_head_arrow_enabled = enabled
	_update_head_arrow_visibility()


func _update_head_arrow_visibility() -> void:
	if _head_arrow != null:
		_head_arrow.visible = _head_arrow_enabled and _side in [ArtStyle.Side.SELF, ArtStyle.Side.SQUAD] \
				and not _ghost_gone and (not _knocked_out or _ghost)


## Apply the grey knockout appearance at ArtStyle.KNOCKED_OUT_OPACITY under the living players.
## MatchView decides when to show the marker. It has no ring, arrow or name: a name would show through a living player,
## and your arrow over a squadmate standing on you would point at them.
func set_knocked_out(knocked_out: bool) -> void:
	if knocked_out == _knocked_out:
		return
	_knocked_out = knocked_out
	if knocked_out:
		_in_cover = false
		_hidden_in_cover = false
		set_curse("", 0)
	if not _ghost and not _ghost_gone:
		_body.material = _grey() if knocked_out else null
		_apply_living_or_ko_modulate()
	_name_label.visible = not knocked_out
	if knocked_out:
		set_invulnerable(0.0)
		# match.gd stands a knocked-out player on their tile at once (place_at()), instead of walking there grey.
		_moving = false
		_walk_left = 0.0
		_show_state()
	_update_z_index()
	_update_head_arrow_visibility()
	queue_redraw()


func is_knocked_out() -> bool:
	return _knocked_out


func is_ghost() -> bool:
	return _ghost


func is_ghost_gone() -> bool:
	return _ghost_gone


## Shows a subtle translucent stealth tint while a living player stands in cover (#289).
func set_in_cover(in_cover: bool) -> void:
	var active := in_cover and not _knocked_out and not _ghost and not _ghost_gone
	if active == _in_cover:
		return
	_in_cover = active
	if not _ghost and not _ghost_gone:
		_apply_living_or_ko_modulate()


func is_in_cover() -> bool:
	return _in_cover


## Marks a living rival hidden from the viewer in cover (#289). match.gd hides them from display, badges and overhangs.
func set_hidden_in_cover(hidden: bool) -> void:
	_hidden_in_cover = hidden and not _knocked_out and not _ghost and not _ghost_gone


func is_hidden_in_cover() -> bool:
	return _hidden_in_cover


func _apply_living_or_ko_modulate() -> void:
	if _knocked_out:
		modulate = Color(1.0, 1.0, 1.0, ArtStyle.KNOCKED_OUT_OPACITY)
	elif _in_cover:
		modulate = Color(ArtStyle.COVER_TINT.r, ArtStyle.COVER_TINT.g, ArtStyle.COVER_TINT.b, ArtStyle.COVER_OPACITY)
	else:
		modulate = Color(1.0, 1.0, 1.0, 1.0)


## Active ghosts hover. Choosing to spectate fades them out. The final warning or result hides them immediately.
func set_ghost_state(active: bool, gone: bool, hide_immediately := false) -> void:
	if active == _ghost and gone == _ghost_gone and not (gone and hide_immediately and visible):
		return
	var fade := _ghost and gone and not hide_immediately
	_ghost = active
	_ghost_gone = gone
	if _ghost_fade != null:
		_ghost_fade.kill()
		_ghost_fade = null
	if not gone:
		show()
	if active:
		set_curse("", 0)
		_body.material = null
		_body.speed_scale = GHOST_SPEED_SCALE
		_ghost_bob_time = 0.0
		modulate = ArtStyle.GHOST_TINT
		modulate.a = ArtStyle.GHOST_OPACITY
		_update_body_position()
		set_process(true)
	elif gone:
		_body.speed_scale = 1.0
		_moving = false
		_walk_left = 0.0
		_show_state()
		_update_body_position()
		if fade:
			_ghost_fade = create_tween()
			_ghost_fade.tween_property(self, "modulate:a", 0.0, GHOST_FADE_SEC)
		else:
			modulate.a = 0.0
			if hide_immediately:
				hide()
	else:
		_body.speed_scale = 1.0
		_update_body_position()
		_body.material = _grey() if _knocked_out else null
		_apply_living_or_ko_modulate()
	_update_z_index()
	_update_head_arrow_visibility()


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


## Shows what this player's class skill is doing (#430): skill is the snapshot's skill field, or {}. landing is
## where a flying Nugget's head lands, in tiles from the player's tile.
func set_skill(skill: Dictionary, landing := Vector2.ZERO) -> void:
	var playing := not _knocked_out and not _ghost and not _ghost_gone
	var state := str(skill.get("state", "")) if playing else ""
	var shield := bool(skill.get("shield", false)) and playing
	_skill_state = state
	var lift := RIDE_LIFT if state == "riding" else 0.0
	if lift != _skill_lift:
		_skill_lift = lift
		_update_body_position()
		_update_z_index()
	if _skill_effect == null:
		if state.is_empty() and not shield:
			return
		_skill_effect = SkillEffectScript.new()
		_skill_effect.name = "SkillEffect"
		_skill_effect.z_index = 3
		add_child(_skill_effect, false, INTERNAL_MODE_BACK)
	_skill_effect.art_scale = _art_scale
	_skill_effect.show_skill(state, shield, int(skill.get("held", 0)), landing * ArtStyle.TILE_SIZE * _art_scale,
		int(skill.get("stateMs", 0)))


func get_skill_state() -> String:
	return _skill_state


func has_skill_effect_visible() -> bool:
	return _skill_effect != null and _skill_effect.visible


## Shows or clears the Mischief Skull curse indicator above a living player (#322).
func set_curse(curse_type: String, remaining_ms: int, duration_ms: int = CURSE_DEFAULT_DURATION_MS) -> void:
	var active := not curse_type.is_empty() and remaining_ms > 0 and not _knocked_out and not _ghost and not _ghost_gone
	if not active:
		if _curse_type.is_empty() and _curse_remaining_ms == 0:
			return
		_curse_type = ""
		_curse_remaining_ms = 0
		_curse_duration_ms = CURSE_DEFAULT_DURATION_MS
		if _curse_indicator != null:
			_curse_indicator.hide()
		_update_head_arrow_position()
		return
	if curse_type != _curse_type or remaining_ms > _curse_remaining_ms:
		_curse_time = 0.0
		_curse_duration_ms = maxi(remaining_ms, duration_ms)
	else:
		_curse_duration_ms = maxi(_curse_duration_ms, remaining_ms)
	_curse_type = curse_type
	_curse_remaining_ms = remaining_ms
	if _curse_indicator == null:
		_curse_indicator = Node2D.new()
		_curse_indicator.name = "CurseIndicator"
		_curse_indicator.z_index = 11
		_curse_indicator.z_as_relative = false
		_curse_indicator.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		_curse_indicator.draw.connect(_draw_curse_indicator)
		add_child(_curse_indicator, false, INTERNAL_MODE_BACK)
	_curse_indicator.show()
	_update_head_arrow_position()
	_curse_indicator.queue_redraw()
	set_process(true)


func is_cursed() -> bool:
	return not _curse_type.is_empty() and _curse_remaining_ms > 0


func get_curse_type() -> String:
	return _curse_type


func get_curse_remaining_ms() -> int:
	return _curse_remaining_ms


func has_curse_indicator_visible() -> bool:
	return _curse_indicator != null and _curse_indicator.visible


## Facing from the latest snapshot.
func get_facing() -> String:
	return _facing


## True while the player is on the way to a tile.
func is_sliding() -> bool:
	return _moving


## Draws the player at `at`, for match.gd, which works out every frame where each player should be (#97). While
## moving, the walk plays towards walk_facing and keeps going for WALK_HOLD seconds after the player stops.
func show_motion(at: Vector2, walk_facing: String, moving: bool) -> void:
	position = at
	_moving = moving
	if moving:
		_walk_facing = walk_facing
		_walk_left = WALK_HOLD
		set_process(true)
	_show_state()


## Puts the player on `at` at once, standing: a spawn, a knockout or a ghost landing.
func place_at(at: Vector2) -> void:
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
	if not Engine.is_editor_hint():
		# The first player of a match arrives with the first snapshot, during the start countdown.
		warm_up_shaders(self)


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
	_update_head_arrow_position()
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_EDITOR_PRE_SAVE:
		# Save Body on its first frame, so the preview playing in the editor does not change player.tscn.
		_body.set_frame_and_progress(0, 0.0)


func _process(delta: float) -> void:
	if _ghost:
		_ghost_bob_time += delta
		_update_body_position()
	if is_cursed():
		_curse_time += delta
		if _curse_indicator != null:
			_curse_indicator.queue_redraw()
	if _invulnerable_left > 0.0:
		_invulnerable_left = maxf(_invulnerable_left - delta, 0.0)
		_blink_time += delta
		_show_blink()
	if _walk_left > 0.0:
		_walk_left -= delta
		if _walk_left <= 0.0:
			_show_state()
	if _walk_left <= 0.0 and _invulnerable_left <= 0.0 and not _ghost and not is_cursed():
		set_process(false)


func _update_body_position() -> void:
	if _body == null:
		return
	var lift := BODY_LIFT + _skill_lift
	if _ghost:
		lift += (sin(_ghost_bob_time * GHOST_BOB_SPEED) * 0.5 + 0.5) * GHOST_BOB_AMPLITUDE
	_body.position.y = -lift * _art_scale
	_update_head_arrow_position()


func _update_head_arrow_position() -> void:
	var top := _body.position.y - _body_height() / 2.0 - ARROW_GAP * _art_scale
	if _curse_indicator != null:
		_curse_indicator.position = Vector2(0.0, top)
	if _head_arrow != null:
		var extra := (CURSE_ICON_SIZE + CURSE_BAR_HEIGHT + 3.0) * _art_scale if is_cursed() else 0.0
		_head_arrow.position.y = top - extra


func _draw_curse_indicator() -> void:
	if _curse_indicator == null or not is_cursed():
		return
	var s := _art_scale
	var accent: Color = CURSE_ACCENT_COLORS.get(_curse_type, Color("a5608b"))
	var ratio := clampf(float(_curse_remaining_ms) / float(maxi(1, _curse_duration_ms)), 0.0, 1.0)
	var bar_w := CURSE_BAR_WIDTH * s
	var bar_h := CURSE_BAR_HEIGHT * s
	var bar_rect := Rect2(-bar_w * 0.5, -bar_h, bar_w, bar_h)
	_curse_indicator.draw_rect(bar_rect.grow(0.75 * s), ArtStyle.MARKER_OUTLINE_COLOR)
	_curse_indicator.draw_rect(bar_rect, Color("33304c"))
	if ratio > 0.0:
		_curse_indicator.draw_rect(Rect2(bar_rect.position, Vector2(bar_w * ratio, bar_h)), accent)
	var icon_size := CURSE_ICON_SIZE * s
	var bob := sin(_curse_time * CURSE_BOB_SPEED) * CURSE_BOB_AMPLITUDE * s
	var icon_pos := Vector2(-icon_size * 0.5, -bar_h - 1.5 * s - icon_size + bob)
	var frame_px := float(POWER_UPS_TEX.get_height())
	var src := Rect2(float(SKULL_ICON_INDEX) * frame_px, 0.0, frame_px, frame_px)
	var alpha := 0.55 + 0.45 * absf(sin(_curse_time * 12.0)) if _curse_remaining_ms <= 2000 else 1.0
	_curse_indicator.draw_texture_rect_region(
		POWER_UPS_TEX, Rect2(icon_pos, Vector2(icon_size, icon_size)), src, Color(1.0, 1.0, 1.0, alpha)
	)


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
	# A rider draws on top of the head it rides (#430).
	if _skill_lift > 0.0:
		z_index += 3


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


## SpriteFrames for a character sheet, with idle_<facing> and walk_<facing> laid out as in me_frames.tres.
## Shared by every player with that character, and by the start screen (#236).
## Returns null, with one warning, when the build has no sheet for the name.
static func frames_for(character: String) -> SpriteFrames:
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


## Makes the knocked-out grey material and, in the web build, draws it once in a tiny viewport nobody sees (#446).
## A browser compiles a shader the first time something draws with it, and that freezes the page for up to 0.1 s: this
## moves the freeze from the first knockout to match start. Only the first call does anything. host is any node in
## the scene tree.
static func warm_up_shaders(host: Node) -> void:
	_grey()
	if _shaders_warmed or host == null or not host.is_inside_tree() or not OS.has_feature("web"):
		return
	_shaders_warmed = true
	var viewport := SubViewport.new()
	viewport.name = "PlayerShaderWarmup"
	viewport.size = Vector2i(8, 8)
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	var canvas := GreyShaderWarmup.new()
	canvas.material = _grey()
	viewport.add_child(canvas)
	host.get_tree().root.add_child.call_deferred(viewport)


## Draws a textured and a plain rect with its material (the grey one) once, as a sprite draws, then frees its viewport
## after that frame is drawn.
class GreyShaderWarmup extends Node2D:
	func _draw() -> void:
		var image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
		image.fill(Color.WHITE)
		draw_texture_rect_region(ImageTexture.create_from_image(image), Rect2(0, 0, 4, 4), Rect2(0, 0, 2, 2))
		draw_rect(Rect2(4, 4, 4, 4), Color.WHITE)
		var free_viewport := get_parent().queue_free
		if not RenderingServer.frame_post_draw.is_connected(free_viewport):
			RenderingServer.frame_post_draw.connect(free_viewport, CONNECT_ONE_SHOT | CONNECT_DEFERRED)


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


func _body_height() -> float:
	var frames := _body.sprite_frames
	if frames == null or not frames.has_animation(_body.animation) or frames.get_frame_count(_body.animation) == 0:
		return 0.0
	return float(frames.get_frame_texture(_body.animation, 0).get_height()) * _body.scale.y
