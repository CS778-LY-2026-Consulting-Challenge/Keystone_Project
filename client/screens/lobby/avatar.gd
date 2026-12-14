@tool
extends Control
## A player on their lobby seat: their character, small, standing on a ring that is yellow for you. An open
## seat shows only a dark spot where someone can stand. The editor shows `character` standing still.

const UiArt = preload("res://screens/ui/ui_art.gd")

## How far the feet are below the middle of a sheet frame, in sheet pixels.
const FEET := 40.0

## Keep art pixels whole at 48, 64 and 96 px on the compact, standard and pinned seats.
@export_enum("Compact:48", "Standard:64", "Large:96") var sprite_size := 64:
	set(value):
		sprite_size = value
		if is_node_ready():
			_place()

## The name of a sheet in assets/player/characters/. Empty shows the ring alone.
@export var character := "":
	set(value):
		character = value
		_show()
## The palette colour of the ring.
@export var ring := "panel_light":
	set(value):
		ring = value
		queue_redraw()
## An open seat: no one stands on it.
@export var open := false:
	set(value):
		open = value
		_show()

var _sprite := AnimatedSprite2D.new()


func _init() -> void:
	custom_minimum_size = Vector2(96, 78)
	add_child(_sprite)


func _ready() -> void:
	UiArt.follow_palette(self)
	resized.connect(_place)
	_place()


func _validate_property(property: Dictionary) -> void:
	if property.name == "ring":
		property.hint = PROPERTY_HINT_ENUM_SUGGESTION
		property.hint_string = ",".join(UiArt.palette.names())


func _feet() -> Vector2:
	return Vector2(roundf(size.x / 2.0), size.y - 14.0)


func _place() -> void:
	# A little above the middle of the ring, so the front of the ring shows under the feet.
	var sprite_scale := sprite_size / 96.0
	_sprite.scale = Vector2.ONE * sprite_scale
	_sprite.position = (_feet() - Vector2(0, FEET * sprite_scale + 4.0)).round()


func _show() -> void:
	var frames: SpriteFrames = null if open else UiArt.character_frames(character)
	_sprite.sprite_frames = frames
	_sprite.visible = frames != null
	if frames != null:
		if Engine.is_editor_hint():
			_sprite.animation = &"idle_down"
		else:
			_sprite.play("idle_down")
	queue_redraw()


func _draw() -> void:
	var feet := _feet()
	var palette := UiArt.palette
	if open:
		UiArt.draw_pixel_ellipse(self, feet, 36.0, 13.0, 2.0, palette.ink)
		UiArt.draw_pixel_ellipse(self, feet, 33.0, 11.0, 2.0, palette.hole)
		return
	UiArt.draw_pixel_ellipse(self, feet + Vector2(0, 4), 44.0, 15.0, 2.0, Color(palette.ink, 0.35))
	UiArt.draw_pixel_ellipse(self, feet, 36.0, 13.0, 2.0, palette.ink)
	UiArt.draw_pixel_ellipse(self, feet, 33.0, 11.0, 2.0, palette.pick(ring))
	UiArt.draw_pixel_ellipse(self, feet, 26.0, 7.0, 2.0, palette.ink)
