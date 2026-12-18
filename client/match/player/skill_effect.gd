class_name SkillEffect
extends Node2D
## What a player's class skill is doing (#430), drawn in code over the player so player.tscn stays as it is:
## - armed (Hothead): a red ring that pulses faster as the blast nears;
## - hidden (Pot): the pot sprite over the player, its lid rattling now and then;
## - flying (Nugget): Nugget's own head flying along its arc, and a marker where it lands;
## - holding (Magnet): the caught bombs, drawn with the bomb sprite, floating over the head;
## - shield (a squadmate Mushy rides you): a bubble.
## Riding (Mushy) needs no drawing: player.gd lifts the rider onto the host's head.
## Sizes are in art pixels (16 to a tile) times art_scale, like the rest of player.gd.

const ArtStyle = preload("res://match/art_style.gd")

const ARMED_COLOR := Color("f0426b")
## Made by tools/sprites/make_sprites.gd: the pot (lid down, lid rattling), the bomb sheet (its first two frames are
## the calm bomb with a small and a big spark) and Nugget's walk sheet (the head is the top 12 rows of its front).
const POT_TEXTURE: Texture2D = preload("res://assets/player/pot_lid.png")
const BOMB_TEXTURE: Texture2D = preload("res://assets/bomb/bomb.png")
const NUGGET_TEXTURE: Texture2D = preload("res://assets/player/characters/nugget.png")
const NUGGET_HEAD_ROWS := 12
## How long the pot's lid rests, then rattles, in seconds.
const POT_REST := 0.8
const POT_RATTLE := 0.2
## A held bomb's size, in art pixels.
const HELD_BOMB_SIZE := 12.0
const SHIELD_COLOR := Color(0.55, 0.95, 0.85, 0.35)
const SHIELD_EDGE := Color(0.7, 1.0, 0.92, 0.9)
const LANDING_COLOR := Color("ffd84a")

var art_scale := 1.0
var _state := ""
var _shield := false
var _held := 0
## Where the head lands, from the player's tile centre, in pixels.
var _landing := Vector2.ZERO
## How long the state has left when set, and how long it has been on screen since.
var _state_ms := 0.0
var _state_total_ms := 1.0
var _time := 0.0


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	set_process(false)


## state is "" or one of the skill states; landing is in pixels from the player's tile centre.
func show_skill(state: String, shield: bool, held: int, landing: Vector2, state_ms: int) -> void:
	if state != _state:
		_time = 0.0
		_state_total_ms = maxf(float(state_ms), 1.0)
	_state = state
	_shield = shield
	_held = held
	_landing = landing
	_state_ms = float(state_ms)
	visible = is_active()
	set_process(visible)
	queue_redraw()


func is_active() -> bool:
	return _shield or _state in ["armed", "hidden", "flying", "holding"]


func get_state() -> String:
	return _state


func _process(delta: float) -> void:
	_time += delta
	_state_ms = maxf(0.0, _state_ms - delta * 1000.0)
	queue_redraw()


func _draw() -> void:
	var s := art_scale
	var tile := ArtStyle.TILE_SIZE * s
	if _shield:
		var r := tile * 0.62 + sin(_time * 4.0) * s * 0.5
		draw_circle(Vector2(0, -tile * 0.35), r, SHIELD_COLOR)
		draw_arc(Vector2(0, -tile * 0.35), r, 0.0, TAU, 32, SHIELD_EDGE, 1.0 * s)
	match _state:
		"armed":
			# Faster as the blast nears: the time left over the delay it started with.
			var left := clampf(_state_ms / _state_total_ms, 0.0, 1.0)
			var pulse := 0.5 + 0.5 * sin(_time * lerpf(28.0, 10.0, left))
			var r := tile * (0.45 + 0.25 * pulse)
			draw_circle(Vector2.ZERO, r, Color(ARMED_COLOR, 0.25 + 0.25 * pulse))
			draw_arc(Vector2.ZERO, r, 0.0, TAU, 32, ARMED_COLOR, 1.5 * s)
		"hidden":
			_draw_pot(tile, s)
		"flying":
			var t := 1.0 - clampf(_state_ms / _state_total_ms, 0.0, 1.0)
			var head := _landing * t + Vector2(0, -tile * (0.6 + sin(t * PI) * 1.2))
			draw_arc(_landing, tile * 0.35, 0.0, TAU, 24, LANDING_COLOR, 1.0 * s)
			# The head spins a little as it flies.
			draw_set_transform(head, sin(t * TAU) * 0.35)
			var px := float(NUGGET_TEXTURE.get_width()) / 4.0 / ArtStyle.TILE_SIZE
			draw_texture_rect_region(NUGGET_TEXTURE, Rect2(-tile * 0.5, -NUGGET_HEAD_ROWS * s * 0.5, tile, NUGGET_HEAD_ROWS * s),
				Rect2(0, 0, ArtStyle.TILE_SIZE * px, NUGGET_HEAD_ROWS * px))
			draw_set_transform(Vector2.ZERO)
		"holding":
			var count := maxi(_held, 1)
			var size := HELD_BOMB_SIZE * s
			var frame := BOMB_TEXTURE.get_height()
			for i in count:
				var x := (float(i) - (count - 1) * 0.5) * size * 0.8
				var bob := sin(_time * 6.0 + i) * s
				var at := Vector2(x, -tile * 1.4 + bob)
				var spark := int(_time * 6.0 + i) % 2
				draw_texture_rect_region(BOMB_TEXTURE, Rect2(at - Vector2(size, size) * 0.5, Vector2(size, size)),
					Rect2(spark * frame, 0, frame, frame))


## The pot over the player, the size of the player's body and where it stands, its lid rattling now and then.
func _draw_pot(tile: float, s: float) -> void:
	var frame := POT_TEXTURE.get_height()
	var rattling := fmod(_time, POT_REST + POT_RATTLE) >= POT_REST
	var shake := (s if int(_time * 30.0) % 2 == 0 else -s) if rattling else 0.0
	draw_texture_rect_region(POT_TEXTURE, Rect2(-tile * 0.5 + shake, -tile * 0.7, tile, tile),
		Rect2(frame if rattling else 0, 0, frame, frame))
