class_name ParasiteBlind
extends Node2D
## Darkness around you while a rival's Mushy rides your head (#430), when the match blocks the view
## (match_start.parasiteViewTiles). match.gd adds it to your own player, so it follows you; it is drawn in code
## over the map and every player, and the HUD stays on top. You see your own tile and view_tiles more around it.

const DARK := Color(0.02, 0.01, 0.05, 0.985)
## How far the darkness reaches past the light, in pixels: more than any zoom shows.
const REACH := 20000.0
const SEGMENTS := 96
const FADE_SEC := 0.25

var _radius := 0.0
var _fade := 0.0
var _blind := false
var _tween: Tween


func _ready() -> void:
	z_as_relative = false
	z_index = RenderingServer.CANVAS_ITEM_Z_MAX
	visible = false
	modulate.a = 0.0


## view_tiles is how far you can see from your own tile, tile_px a tile's width in pixels.
func set_view(view_tiles: int, tile_px: float) -> void:
	_radius = (float(view_tiles) + 0.5) * tile_px
	_fade = tile_px * 0.75
	queue_redraw()


func set_blind(blind: bool) -> void:
	if blind == _blind:
		return
	_blind = blind
	if _tween != null:
		_tween.kill()
	visible = true
	_tween = create_tween()
	_tween.tween_property(self, "modulate:a", 1.0 if blind else 0.0, FADE_SEC)
	if not blind:
		_tween.tween_callback(hide)


func is_blind() -> bool:
	return _blind


## The radius of the light around you, in pixels, for the checks.
func light_radius() -> float:
	return _radius


func _draw() -> void:
	var clear := Color(DARK, 0.0)
	var edge := _radius + _fade
	for i in SEGMENTS:
		var a := TAU * float(i) / SEGMENTS
		var b := TAU * float(i + 1) / SEGMENTS
		var da := Vector2.from_angle(a)
		var db := Vector2.from_angle(b)
		# A soft edge from the light to full darkness, then the darkness itself.
		draw_polygon([da * _radius, db * _radius, db * edge, da * edge], [clear, clear, DARK, DARK])
		draw_colored_polygon([da * edge, db * edge, db * (edge + REACH), da * (edge + REACH)], DARK)
