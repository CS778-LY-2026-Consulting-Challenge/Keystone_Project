extends Node2D
## The burst on a player your bomb knocks out (#238): gold rays shooting out, a ring spreading on the ground, sparks
## that fly and fall, and a "KO!" that slams down over the player and floats away. Drawn in code in palette golds,
## pixel by pixel in 16 px art pixels like heal_effect.gd, so it needs no image file.
## MatchView adds it with play() at the player's place, not as a child of the player, so it stays put when the
## player's sprite turns grey. It frees itself when done.

const ArtStyle = preload("res://match/art_style.gd")

const DURATION := 1.4
const RAY_LIGHT := Color("fff3b0")
const RAY := Color("ffd166")
const RING_LIGHT := Color("ffd166")
const RING_DARK := Color("e46d3a")
const SPARKS: Array[Color] = [Color("ffffff"), Color("ffd166"), Color("e46d3a")]
const EDGE := Color("1b1826")
## Rays: how many, and how far they reach in art pixels over RAY_TIME seconds.
const RAY_COUNT := 8
const RAY_FROM := 5.0
const RAY_TO := 20.0
const RAY_TIME := 0.45
## The ring on the ground, in art pixels from the player's centre, like heal_effect.gd's.
const RING_CENTER_Y := 6.0
const RING_SQUASH := 0.45
const RING_FROM := 6.0
const RING_TO := 24.0
const RING_TIME := 0.6
## Sparks: how many, their speed in art pixels a second, and how fast they fall.
const SPARK_COUNT := 14
const SPARK_SPEED := Vector2(28.0, 46.0)
const SPARK_GRAVITY := 70.0
const SPARK_LIFE := 0.8
## The "KO!" label: slams from STAMP_FROM times its size in STAMP_TIME, waits STAMP_HOLD, then rises STAMP_RISE
## tiles and fades for the rest of DURATION.
const STAMP_TEXT := "KO!"
const STAMP_FONT_SIZE := 64
const STAMP_FROM := 2.6
const STAMP_TIME := 0.14
const STAMP_HOLD := 0.55
const STAMP_RISE := 0.6

## Screen pixels per art pixel: the tile height over 16.
var art_scale := 1.0
var _time := 0.0
## Each spark: start velocity in art pixels a second, and its colour index.
var _sparks: Array[Vector3] = []
var _stamp: Label
## The stamp's slam, hold, rise and fade. The checks step it.
var _stamp_tween: Tween


## Shows the burst at position (in parent's coordinates) for a player tile_height pixels tall. seed_value only varies
## the sparks, so a check can make it the same every time.
static func play(parent: Node, at: Vector2, tile_height: float, seed_value := 0) -> Node2D:
	var effect: Node2D = (load("res://match/knockout/knockout_effect.gd") as GDScript).new()
	effect.name = "KnockoutEffect"
	effect.position = at
	effect.art_scale = tile_height / ArtStyle.TILE_SIZE
	# Over the players and their names, under the HUD.
	effect.z_index = 8
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value if seed_value != 0 else randi()
	for i in SPARK_COUNT:
		var angle := TAU * (i + rng.randf_range(-0.3, 0.3)) / SPARK_COUNT
		var speed := rng.randf_range(SPARK_SPEED.x, SPARK_SPEED.y)
		effect._sparks.append(Vector3(cos(angle) * speed, sin(angle) * speed - 18.0, rng.randi() % SPARKS.size()))
	parent.add_child(effect)
	return effect


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_stamp = Label.new()
	_stamp.name = "Stamp"
	_stamp.text = STAMP_TEXT
	_stamp.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stamp.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_stamp.add_theme_font_size_override("font_size", STAMP_FONT_SIZE)
	_stamp.add_theme_color_override("font_color", RAY)
	_stamp.add_theme_color_override("font_outline_color", EDGE)
	_stamp.add_theme_constant_override("outline_size", 14)
	add_child(_stamp)
	_stamp.size = _stamp.get_minimum_size()
	_stamp.pivot_offset = _stamp.size / 2.0
	# Centred a little above the player's head.
	_stamp.position = Vector2(-_stamp.size.x / 2.0, -_stamp.size.y / 2.0 - ArtStyle.TILE_SIZE * art_scale * 0.9)
	_stamp.scale = Vector2.ONE * STAMP_FROM
	_stamp.rotation = deg_to_rad(-10.0)
	_stamp_tween = _stamp.create_tween()
	var tween := _stamp_tween
	tween.tween_property(_stamp, "scale", Vector2.ONE, STAMP_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tween.tween_interval(STAMP_HOLD)
	# After the hold, the rise with the fade alongside it.
	tween.tween_property(_stamp, "position:y", _stamp.position.y - ArtStyle.TILE_SIZE * art_scale * STAMP_RISE,
			DURATION - STAMP_TIME - STAMP_HOLD)
	tween.parallel().tween_property(_stamp, "modulate:a", 0.0, DURATION - STAMP_TIME - STAMP_HOLD)


func _process(delta: float) -> void:
	_time += delta
	if _time >= DURATION:
		queue_free()
		return
	queue_redraw()


func _draw() -> void:
	_draw_ring()
	_draw_rays()
	_draw_sparks()


## Eight rays that shoot out from the body and thin to a dotted tail as they fade.
func _draw_rays() -> void:
	var t := _time / RAY_TIME
	if t >= 1.0:
		return
	var reach := lerpf(RAY_FROM, RAY_TO, 1.0 - pow(1.0 - t, 3.0))
	var tail := lerpf(RAY_FROM, RAY_TO * 0.7, t * t)
	for i in RAY_COUNT:
		var angle := TAU * i / RAY_COUNT + PI / RAY_COUNT
		var direction := Vector2(cos(angle), sin(angle))
		var at := tail
		while at <= reach:
			var color := RAY_LIGHT if at > reach - 3.0 else RAY
			if t < 0.6 or int(at) % 2 == 0:
				_pixel((direction * at).round(), color)
			at += 1.0


## A squashed ring on the ground that spreads out and fades, light on the far side and dark on the near side.
func _draw_ring() -> void:
	var t := _time / RING_TIME
	if t >= 1.0:
		return
	var radius := lerpf(RING_FROM, RING_TO, 1.0 - pow(1.0 - t, 2.0))
	var alpha := 1.0 - t * t
	var seen := {}
	var steps := int(radius * 8)
	for i in steps:
		var angle := TAU * i / steps
		var at := Vector2(roundf(cos(angle) * radius), roundf(RING_CENTER_Y + sin(angle) * radius * RING_SQUASH))
		if seen.has(at):
			continue
		seen[at] = true
		_pixel(at, Color(RING_LIGHT if sin(angle) < 0.0 else RING_DARK, alpha))
		_pixel(at + Vector2(0, 1), Color(RING_DARK, alpha))


## Sparks that fly out, fall and blink before they go.
func _draw_sparks() -> void:
	var life := _time / SPARK_LIFE
	if life >= 1.0:
		return
	for spark in _sparks:
		if life > 0.7 and int(_time * 24.0 + spark.z) % 2 == 0:
			continue
		var at := Vector2(spark.x, spark.y) * _time + Vector2(0, SPARK_GRAVITY * _time * _time / 2.0)
		var color: Color = SPARKS[int(spark.z)]
		_pixel(at.round(), color)
		if life < 0.4:
			_pixel(at.round() + Vector2(1, 0), color)


func _pixel(at: Vector2, color: Color) -> void:
	draw_rect(Rect2((at - Vector2(0.5, 0.5)) * art_scale, Vector2.ONE * art_scale), color)
