extends Node2D
## Green burst on your player when you get a heart back (#144): a ring that spreads out under your feet and
## little plus signs that rise and blink out. Drawn in code in Ninja Adventure palette greens, pixel by pixel in
## 16 px art pixels, so it needs no image file.
## MatchView adds two of these to your PlayerView with play(): one for the ring, which starts outside your side
## ring so it never covers the body, and one above it for the plus signs. As children of the player they follow it
## while it walks. Each frees itself when done.

const ArtStyle = preload("res://match/art_style.gd")

const DURATION := 0.9
const RING_LIGHT := Color("adbc3a")
const RING_DARK := Color("74a334")
const PLUS_CORE := Color("ffffff")
const PLUS_ARM := Color("adbc3a")
const PLUS_ARM_SHADE := Color("74a334")
const PLUS_EDGE := Color("1b1826")
const SPARK := Color("adbc3a")
## Ring under the feet, in art pixels from the player's centre, like the side ring in player.gd.
const RING_CENTER_Y := 6.0
const RING_SQUASH := 0.4
const RING_FROM := 7.0
const RING_TO := 14.0
## Plus signs: how many, where they start and how far they rise, in art pixels.
const PLUS_COUNT := 4
const PLUS_SPREAD := 8.0
const PLUS_RISE := 14.0
const PLUS_LIFE := 0.65

## True for the ring, false for the plus signs.
var ring := false
## Screen pixels per art pixel: the tile height over 16.
var art_scale := 1.0
var _time := 0.0
## Each plus sign: x, starting y and the delay before it appears.
var _pluses: Array[Vector3] = []


## Shows the ring (is_ring = true) or the plus signs on player for one burst. seed_value only varies where the
## plus signs start, so a check can make it the same every time.
static func play(player: Node2D, tile_height: float, is_ring: bool, seed_value := 0) -> Node2D:
	var effect: Node2D = (load("res://match/player/heal_effect.gd") as GDScript).new()
	effect.name = "HealRing" if is_ring else "HealPluses"
	effect.ring = is_ring
	effect.art_scale = tile_height / ArtStyle.TILE_SIZE
	effect.show_behind_parent = false
	effect.z_index = 0 if is_ring else 1
	if not is_ring:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_value if seed_value != 0 else randi()
		for i in PLUS_COUNT:
			# Spread across the body evenly, then jitter, so they never bunch up.
			var x := lerpf(-PLUS_SPREAD, PLUS_SPREAD, (i + 0.5) / PLUS_COUNT) + rng.randf_range(-1.5, 1.5)
			effect._pluses.append(Vector3(roundf(x), rng.randf_range(-2.0, 4.0), rng.randf_range(0.0, DURATION - PLUS_LIFE)))
	player.add_child(effect)
	return effect


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST


func _process(delta: float) -> void:
	_time += delta
	if _time >= DURATION:
		queue_free()
		return
	queue_redraw()


func _draw() -> void:
	if ring:
		_draw_ring()
	else:
		_draw_pluses()


## A squashed ring of single pixels that grows and fades, light on the far side and dark on the near side.
func _draw_ring() -> void:
	var t := _time / DURATION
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
		var color := RING_LIGHT if sin(angle) < 0.0 else RING_DARK
		_pixel(at, Color(color, alpha))
		# Two pixels thick, so it reads at the normal camera zoom.
		_pixel(at + Vector2(0, 1), Color(RING_DARK, alpha))


## Plus signs that rise from around the body, ease out and blink before they go.
func _draw_pluses() -> void:
	for plus in _pluses:
		var life := (_time - plus.z) / PLUS_LIFE
		if life < 0.0 or life > 1.0:
			continue
		if life > 0.7 and int(life * 20) % 2 == 0:
			continue
		var y := roundf(plus.y - PLUS_RISE * (1.0 - pow(1.0 - life, 2.0)))
		var at := Vector2(plus.x, y)
		# A plus with arms two pixels long: dark edge, light green arms shaded on the lower side, white middle.
		for step: Vector2 in [Vector2(0, -3), Vector2(0, 3), Vector2(-3, 0), Vector2(3, 0), Vector2(-1, -2), Vector2(1, -2),
				Vector2(-1, 2), Vector2(1, 2), Vector2(-2, -1), Vector2(2, -1), Vector2(-2, 1), Vector2(2, 1),
				Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
			_pixel(at + step, PLUS_EDGE)
		for step: Vector2 in [Vector2(0, -2), Vector2(0, -1), Vector2(-2, 0), Vector2(-1, 0)]:
			_pixel(at + step, PLUS_ARM)
		for step: Vector2 in [Vector2(0, 1), Vector2(0, 2), Vector2(1, 0), Vector2(2, 0)]:
			_pixel(at + step, PLUS_ARM_SHADE)
		_pixel(at, PLUS_CORE)
		# A spark left behind where the plus started.
		if life < 0.4:
			_pixel(Vector2(plus.x + (2 if int(plus.x) % 2 == 0 else -2), plus.y + 1), SPARK)


func _pixel(at: Vector2, color: Color) -> void:
	draw_rect(Rect2((at - Vector2(0.5, 0.5)) * art_scale, Vector2.ONE * art_scale), color)
