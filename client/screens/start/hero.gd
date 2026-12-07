extends Control
## Your character, big, standing on your yellow ring with the arrow over its head, as you look in a
## match. Now and then it looks around or jogs on the spot, and it hops when it changes. Clicking it
## emits `clicked`, which opens the character list.

signal clicked

const StartArt = preload("res://screens/start/start_art.gd")

const ARROW_ROWS: Array[String] = ["yyyyyyy", ".yyyyy.", "..yyy..", "...y..."]
const MOODS: Array[String] = ["look", "look", "jog", "hop"]
const HOP_TIME := 0.45

## Screen pixels per pixel of the 96 px character sheet. 2.5 makes each 16 px art pixel 15 screen pixels.
var art_scale := 2.5
var character := ""

var _sprite: AnimatedSprite2D
var _overlay: Control
var _rng := RandomNumberGenerator.new()
var _time := 0.0
var _next_mood := 3.0
var _mood_left := 0.0
var _hop := 0.0


func _init(scale_factor := 2.5) -> void:
	art_scale = scale_factor
	_rng.randomize()
	custom_minimum_size = Vector2(96.0, 120.0) * art_scale
	mouse_default_cursor_shape = CURSOR_POINTING_HAND
	tooltip_text = "Choose a character"
	_sprite = AnimatedSprite2D.new()
	_sprite.scale = Vector2.ONE * art_scale
	add_child(_sprite)
	_overlay = Control.new()
	_overlay.mouse_filter = MOUSE_FILTER_IGNORE
	_overlay.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_overlay.draw.connect(_draw_overlay)
	add_child(_overlay)


func _ready() -> void:
	resized.connect(_place_sprite)
	_place_sprite()


func set_character(name_of_character: String) -> void:
	var frames := StartArt.character_frames(name_of_character)
	if frames == null:
		return
	var changed := not character.is_empty() and name_of_character != character
	character = name_of_character
	_sprite.sprite_frames = frames
	_sprite.play("idle_down")
	_mood_left = 0.0
	if changed:
		hop()


func hop() -> void:
	_hop = 0.0001


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		clicked.emit()
		accept_event()


func _feet() -> Vector2:
	return Vector2(size.x / 2.0, size.y - 20.0 * art_scale)


func _lift() -> float:
	return sin(clampf(_hop / HOP_TIME, 0.0, 1.0) * PI) if _hop > 0.0 else 0.0


func _place_sprite() -> void:
	_sprite.position = (_feet() - Vector2(0, 40.0 * art_scale + _lift() * 22.0 * art_scale)).round()


func _process(delta: float) -> void:
	_time += delta
	if _hop > 0.0:
		_hop += delta
		if _hop > HOP_TIME:
			_hop = 0.0
	_mood_left -= delta
	if _mood_left <= 0.0 and _sprite.animation != &"idle_down":
		_sprite.play("idle_down")
	_next_mood -= delta
	if _next_mood <= 0.0:
		_next_mood = _rng.randf_range(2.5, 5.0)
		_start_mood(MOODS[_rng.randi_range(0, MOODS.size() - 1)])
	_place_sprite()
	queue_redraw()
	_overlay.queue_redraw()


func _start_mood(mood: String) -> void:
	match mood:
		"look":
			# Mostly sideways: a back view hides the character's face.
			_sprite.play(["idle_left", "idle_right", "idle_left", "idle_right", "idle_up"][_rng.randi_range(0, 4)])
			_mood_left = _rng.randf_range(0.8, 1.4)
		"jog":
			_sprite.play("walk_down")
			_mood_left = 1.2
		"hop":
			hop()


## The shadow and the ring, under the character.
func _draw() -> void:
	var feet := _feet()
	var pixel := 6.0 * art_scale / 3.0
	var squash := 1.0 - _lift() * 0.35
	_pixel_ellipse(feet + Vector2(0, 6), 62.0 * art_scale * squash, 20.0 * art_scale * squash, pixel, Color(StartArt.INK, 0.35))
	_pixel_ellipse(feet, 50.0 * art_scale, 18.0 * art_scale, pixel, StartArt.INK)
	_pixel_ellipse(feet, 46.0 * art_scale, 15.0 * art_scale, pixel, StartArt.YELLOW)
	_pixel_ellipse(feet, 39.0 * art_scale, 11.5 * art_scale, pixel, StartArt.INK)


func _pixel_ellipse(center: Vector2, radius_x: float, radius_y: float, pixel: float, color: Color) -> void:
	var rows := int(radius_y / pixel)
	for row in range(-rows, rows):
		var y := (row + 0.5) * pixel
		var half := snappedf(radius_x * sqrt(maxf(0.0, 1.0 - y * y / (radius_y * radius_y))), pixel)
		if half > 0.0:
			draw_rect(Rect2((center + Vector2(-half, row * pixel)).round(), Vector2(half * 2.0, pixel)), color)


## The arrow over the character's head.
func _draw_overlay() -> void:
	var top := _sprite.position.y - 40.0 * art_scale
	var pixel := 4.0 * art_scale / 3.0
	var bob := roundf(sin(_time * 4.0) * 3.0 * art_scale / 3.0)
	var arrow_width := ARROW_ROWS[0].length() * pixel
	var arrow_at := Vector2(size.x / 2.0 - arrow_width / 2.0, top - ARROW_ROWS.size() * pixel - 10.0 + bob)
	StartArt.draw_bitmap(_overlay, ARROW_ROWS, {"y": StartArt.YELLOW}, arrow_at.round(), pixel, StartArt.INK)
