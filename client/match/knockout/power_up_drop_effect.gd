extends Node2D
## Power-ups spilling out of a knocked-out player (#270). A gold ring bursts where they fell, "LOOT xN" pops up under
## their feet, clear of the name and of the "KO!" over their head, and each dropped power-up's icon arcs from the body to its tile with a shadow under it, one after another.
## It lands with a bounce and a sparkle. The map's own icon on that tile stays hidden until then, so the item seems to
## fly there. Drawn in code in palette golds, in 16 px art pixels like knockout_effect.gd, so it needs no image file.
## MatchView adds it with play() at the fallen player's place. It frees itself when done.

const ArtStyle = preload("res://match/art_style.gd")

const RING_LIGHT := Color("ffd166")
const RING_DARK := Color("e46d3a")
const SPARKLE := Color("fff3b0")
const SHADOW := Color(0.106, 0.094, 0.149, 0.35)
const EDGE := Color("1b1826")
## Each icon takes FLIGHT_TIME seconds to reach its tile, starting STAGGER seconds after the one before, and rises
## ARC_TILES tiles at the top of its arc. It then bounces for BOUNCE_TIME seconds.
const FLIGHT_TIME := 0.5
const STAGGER := 0.08
const ARC_TILES := 1.4
const BOUNCE_TIME := 0.18
## Icons start this small and reach full size as they land.
const START_SCALE := 0.45
## The burst ring at the body, in art pixels, like knockout_effect.gd's.
const RING_CENTER_Y := 6.0
const RING_SQUASH := 0.45
const RING_FROM := 4.0
const RING_TO := 20.0
const RING_TIME := 0.5
## The sparkle where an icon lands: a four-point star that grows and fades.
const SPARKLE_TIME := 0.35
const SPARKLE_REACH := 9.0
## The label: starts LABEL_BELOW tiles under the player's centre, sinks LABEL_SINK tiles over LABEL_TIME seconds and
## fades in its last third.
const LABEL_FONT_SIZE := 40
const LABEL_TIME := 1.4
const LABEL_BELOW := 0.95
const LABEL_SINK := 0.25

## Screen pixels per art pixel: the tile height over 16.
var art_scale := 1.0
var _time := 0.0
var _duration := 0.0
## One entry per icon: "to" (Vector2, from the effect's position), "start" (seconds), "icon" (the flying Sprite2D),
## "map_icon" (the map's Sprite2D, hidden until the landing), "scale" (the icon's full scale) and "landed" (bool).
var _flights: Array[Dictionary] = []
var _label: Label


## Shows the spill at `at` (in parent's coordinates) for tiles tile_height pixels tall. Each drop is a Dictionary
## with "to" (the tile centre in parent's coordinates) and "map_icon" (the map's Sprite2D for that tile, whose
## texture and scale the flying icon copies).
static func play(parent: Node, at: Vector2, drops: Array[Dictionary], tile_height: float) -> Node2D:
	var effect: Node2D = (load("res://match/knockout/power_up_drop_effect.gd") as GDScript).new()
	effect.name = "PowerUpDropEffect"
	effect.position = at
	effect.art_scale = tile_height / ArtStyle.TILE_SIZE
	# Over the players and their names like the knockout burst, under the HUD.
	effect.z_index = 8
	for i in drops.size():
		var map_icon: Sprite2D = drops[i].map_icon
		var icon := Sprite2D.new()
		icon.texture = map_icon.texture
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		icon.visible = false
		effect.add_child(icon)
		map_icon.visible = false
		effect._flights.append({"to": Vector2(drops[i].to) - at, "start": i * STAGGER, "icon": icon,
				"map_icon": map_icon, "scale": map_icon.scale, "landed": false})
	effect._duration = maxf(LABEL_TIME, (drops.size() - 1) * STAGGER + FLIGHT_TIME + maxf(BOUNCE_TIME, SPARKLE_TIME))
	parent.add_child(effect)
	return effect


## How many icons are still in the air. The checks use it.
func flying() -> int:
	return _flights.filter(func(flight: Dictionary) -> bool: return not flight.landed).size()


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_label = Label.new()
	_label.name = "Label"
	_label.text = "LOOT x%d" % _flights.size()
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", LABEL_FONT_SIZE)
	_label.add_theme_color_override("font_color", RING_LIGHT)
	_label.add_theme_color_override("font_outline_color", EDGE)
	_label.add_theme_constant_override("outline_size", 10)
	add_child(_label)
	_label.size = _label.get_minimum_size()
	_label.pivot_offset = _label.size / 2.0
	_place_label()
	_step(0.0)


func _process(delta: float) -> void:
	_step(delta)


func _exit_tree() -> void:
	# Freed early, for example by a new match: never leave a map icon hidden.
	for flight in _flights:
		_land(flight)


## Moves the animation on by delta seconds. The checks call it to step through the spill.
func _step(delta: float) -> void:
	_time += delta
	for flight in _flights:
		_fly(flight)
	_place_label()
	if _time >= _duration:
		queue_free()
		return
	queue_redraw()


func _fly(flight: Dictionary) -> void:
	var icon: Sprite2D = flight.icon
	var t: float = (_time - flight.start) / FLIGHT_TIME
	if t < 0.0:
		return
	var full: Vector2 = flight.scale
	if t < 1.0:
		icon.visible = true
		var ground: Vector2 = Vector2(flight.to) * (1.0 - pow(1.0 - t, 2.0))
		icon.position = ground + Vector2(0, -ARC_TILES * ArtStyle.TILE_SIZE * art_scale * 4.0 * t * (1.0 - t))
		icon.scale = full * lerpf(START_SCALE, 1.0, t)
		icon.rotation = (1.0 - t) * TAU * 0.5
		return
	icon.rotation = 0.0
	icon.position = flight.to
	var bounce := (t - 1.0) * FLIGHT_TIME / BOUNCE_TIME
	if bounce < 1.0:
		# Squash on the landing, then spring back.
		var squash := sin(bounce * PI) * 0.25
		icon.scale = full * Vector2(1.0 + squash, 1.0 - squash)
		icon.visible = true
	elif not flight.landed:
		_land(flight)


## Hands the tile back to the map's icon. A player may already have picked it up, which frees that icon.
func _land(flight: Dictionary) -> void:
	if flight.landed:
		return
	flight.landed = true
	var icon: Sprite2D = flight.icon
	if is_instance_valid(icon):
		icon.visible = false
	var map_icon: Variant = flight.map_icon
	if is_instance_valid(map_icon):
		(map_icon as Sprite2D).visible = true


func _place_label() -> void:
	if _label == null:
		return
	var t := clampf(_time / LABEL_TIME, 0.0, 1.0)
	var tile := ArtStyle.TILE_SIZE * art_scale
	_label.position = Vector2(-_label.size.x / 2.0, -_label.size.y / 2.0 + tile * (LABEL_BELOW + LABEL_SINK * t))
	_label.scale = Vector2.ONE * (1.0 + 0.4 * maxf(0.0, 1.0 - t * 6.0))
	_label.modulate.a = clampf((1.0 - t) * 3.0, 0.0, 1.0)


func _draw() -> void:
	_draw_ring()
	for flight in _flights:
		_draw_shadow(flight)
		_draw_sparkle(flight)


## A squashed gold ring on the ground at the body that spreads out and fades.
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


## The shadow under a flying icon, on the ground below it, smaller while the icon is high.
func _draw_shadow(flight: Dictionary) -> void:
	var t: float = (_time - flight.start) / FLIGHT_TIME
	if t < 0.0 or t >= 1.0:
		return
	var ground: Vector2 = Vector2(flight.to) * (1.0 - pow(1.0 - t, 2.0)) / art_scale
	var half := roundf(lerpf(2.0, 5.0, 1.0 - 4.0 * t * (1.0 - t)))
	var y := roundf(ground.y + RING_CENTER_Y)
	for dx in range(-half, half + 1):
		_pixel(Vector2(roundf(ground.x) + dx, y), SHADOW)


## A four-point star where an icon landed, growing and fading.
func _draw_sparkle(flight: Dictionary) -> void:
	var t: float = (_time - flight.start - FLIGHT_TIME) / SPARKLE_TIME
	if t < 0.0 or t >= 1.0:
		return
	var center: Vector2 = (Vector2(flight.to) / art_scale).round()
	var reach := roundf(lerpf(3.0, SPARKLE_REACH, t))
	var color := Color(SPARKLE if t < 0.5 else RING_LIGHT, 1.0 - t)
	for direction: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		for step in range(int(reach) - 2, int(reach) + 1):
			_pixel(center + direction * step, color)
	_pixel(center, color)


func _pixel(at: Vector2, color: Color) -> void:
	draw_rect(Rect2((at - Vector2(0.5, 0.5)) * art_scale, Vector2.ONE * art_scale), color)
