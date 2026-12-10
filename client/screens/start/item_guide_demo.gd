@tool
extends Control
## Loop one selected item example with the same sprites as the match. This is a visual preview.
## The editor shows the first frame of `item_code`.

const MapView = preload("res://match/map/map.gd")
const ExplosionArt = preload("res://match/bomb/explosion.gd")
const BOMB := preload("res://assets/bomb/bomb.png")
const PLAYER := preload("res://assets/player/player_local.png")
const HEARTS := preload("res://assets/sprites/bonihe/heart.png")

const PERIOD := 3.2
const CELL := 58.0
## The imported atlases upscale each 16-pixel sprite to a 96-pixel frame.
const FRAME := 96.0
const TRACK := Color("33304c")
const ACCENT := Color("abe8ca")

@export var item_code := "":
	set(value):
		item_code = value
		queue_redraw()
var _elapsed := 0.0


func _init() -> void:
	custom_minimum_size = Vector2(510.0, 320.0)


func _ready() -> void:
	if not Engine.is_editor_hint():
		visibility_changed.connect(_update_animation)
	_update_animation()


func play(code: String) -> void:
	item_code = code
	_elapsed = 0.0
	_update_animation()
	queue_redraw()


func _update_animation() -> void:
	set_process(not Engine.is_editor_hint() and is_visible_in_tree() and not item_code.is_empty())


func _process(delta: float) -> void:
	_elapsed = fmod(_elapsed + delta, PERIOD)
	queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	match item_code:
		"b": _bomb_capacity(center)
		"r": _range_example(center)
		"s": _speed_example(center)
		"k": _kick_example(center)
		"p": _shield_example(center)
		"h": _heal_example(center)
		"d": _remote_example(center)
		"x": _pierce_example(center)
		"t": _throw_glove_example(center)
		"w": _bomb_pass_example(center)
		"f": _fast_fuse_example(center)
		"c": _mischief_skull_example(center)


func _bomb_capacity(center: Vector2) -> void:
	var first := center + Vector2(-58, 0)
	var extra := center + Vector2(58, 0)
	for slot: Vector2 in [first, extra]:
		var box := Rect2(slot - Vector2(41, 41), Vector2(82, 82))
		draw_rect(box, TRACK)
		draw_rect(box, Color("675f81"), false, 3.0)
	_sprite(BOMB, first, Vector2i.ZERO, 70.0)
	if _elapsed < 0.85:
		_pickup("b", extra + Vector2(0, 83 - 38 * (_elapsed / 0.85)))
	else:
		_sprite(BOMB, extra, Vector2i.ZERO, 70.0)
		_symbol("+1", extra + Vector2(0, -74), ACCENT)


func _range_example(center: Vector2) -> void:
	var upgraded := _elapsed >= 1.6
	var reach := 2 if upgraded else 1
	var cycle := fmod(_elapsed, 1.6)
	var cells: Array[Vector2i] = [Vector2i.ZERO]
	for direction: Vector2i in ExplosionArt.NEIGHBOUR_BITS:
		for distance in range(1, reach + 1):
			cells.append(direction * distance)
	for cell: Vector2i in cells:
		var rim := cell.length_squared() == 4
		var tile := Rect2(center + Vector2(cell) * CELL - Vector2.ONE * (CELL * 0.5), Vector2.ONE * CELL)
		draw_rect(tile.grow(-2), TRACK)
		if rim:
			draw_rect(tile.grow(-4), ACCENT, false, 2.0)
	if upgraded:
		_symbol("+1", center + Vector2(-125, -110), ACCENT)
	if cycle < 0.55:
		_sprite(BOMB, center, Vector2i.ZERO)
	elif cycle < 1.25:
		_blast(center, cells, (cycle - 0.55) / 0.70)


func _speed_example(center: Vector2) -> void:
	var walk_time := maxf(_elapsed - 0.2, 0.0)
	var upper := center + Vector2(0, -60)
	var lower := center + Vector2(0, 60)
	for lane: Vector2 in [upper, lower]:
		_floor_row(lane, 7)
		draw_line(lane + Vector2(3 * CELL, -22), lane + Vector2(3 * CELL, 22), ACCENT, 4.0)
	var base_x := lerpf(-3.0, 3.0, clampf(walk_time / 2.55, 0.0, 1.0))
	var fast_x := lerpf(-3.0, 3.0, clampf(walk_time / 1.55, 0.0, 1.0))
	_player(upper + Vector2(base_x * CELL, 0), walk_time < 2.55, Color(1, 1, 1, 0.5))
	_player(lower + Vector2(fast_x * CELL, 0), walk_time < 1.55)
	_pickup("s", lower + Vector2(-3.0 * CELL, 52), 44.0)


func _kick_example(center: Vector2) -> void:
	_floor_row(center, 7)
	var step := clampf(_elapsed / 0.75, 0.0, 1.0)
	var slide := clampf((_elapsed - 0.75) / 0.96, 0.0, 1.0)
	_player(center + Vector2(lerpf(-3.0, -2.0, step) * CELL, 0), step < 1.0)
	_sprite(BOMB, center + Vector2(lerpf(-1.0, 2.0, slide) * CELL, 0), Vector2i.ZERO)
	_sprite(PLAYER, center + Vector2(3.0 * CELL, 0), Vector2i(1, 0), CELL, Color("ffc0ad"))


func _shield_example(center: Vector2) -> void:
	_floor_row(center, 5)
	_sprite(HEARTS, center + Vector2(0, -85), Vector2i.ZERO, 58.0)
	_player(center)
	if _elapsed < 1.4:
		draw_arc(center, 37, 0, TAU, 24, ACCENT, 4.0)
		_pickup("p", center + Vector2(0, 83), 48.0)
		_sprite(BOMB, center - Vector2(CELL * 2, 0), Vector2i.ZERO)
	elif _elapsed < 2.1:
		_blast(center, [Vector2i(-2, 0), Vector2i.LEFT, Vector2i.ZERO], (_elapsed - 1.4) / 0.7)


func _heal_example(center: Vector2) -> void:
	var restored := _elapsed >= 1.35
	for index in range(3):
		var empty := index == 2 and not restored
		_sprite(HEARTS, center + Vector2((index - 1) * 71, -74), Vector2i(1 if empty else 0, 0), 64.0)
	_player(center + Vector2(0, 15))
	if not restored:
		_pickup("h", center + Vector2(0, lerpf(95, 20, _elapsed / 1.35)))
	else:
		_symbol("+1", center + Vector2(155, -72), ACCENT)


func _remote_example(center: Vector2) -> void:
	_floor_row(center, 7)
	_key("E", center + Vector2(0, -79), _elapsed >= 1.04 and _elapsed < 1.18)
	for x in [-2, 2]:
		var origin := center + Vector2(x * CELL, 0)
		if _elapsed < 1.18:
			_sprite(BOMB, origin, Vector2i.ZERO)
		elif _elapsed < 1.88:
			_blast(origin, [Vector2i.LEFT, Vector2i.ZERO, Vector2i.RIGHT], (_elapsed - 1.18) / 0.70)


func _pierce_example(center: Vector2) -> void:
	_floor_row(center, 7)
	var crates := [Vector2i(-1, 0), Vector2i(1, 0)]
	var wall := Vector2i(3, 0)
	_sprite(MapView.MAP_TILES_TEX, center + Vector2(wall) * CELL, MapView.SOLID_WALL)
	if _elapsed < 1.25:
		_sprite(BOMB, center - Vector2(2 * CELL, 0), Vector2i.ZERO)
		for at: Vector2i in crates:
			_sprite(MapView.MAP_TILES_TEX, center + Vector2(at) * CELL, MapView.BREAKABLE_WALL)
	elif _elapsed < 2.05:
		_blast(center, [Vector2i(-2, 0), Vector2i.LEFT, Vector2i.ZERO, Vector2i.RIGHT, Vector2i(2, 0)], (_elapsed - 1.25) / 0.8)


func _throw_glove_example(center: Vector2) -> void:
	_floor_row(center, 7)
	_sprite(MapView.MAP_TILES_TEX, center, MapView.SOLID_WALL)
	_player(center + Vector2(-2.0 * CELL, 0))
	_key("F", center + Vector2(-2.0 * CELL, -80), _elapsed >= 0.80 and _elapsed < 1.0)
	if _elapsed < 2.0:
		var flight := clampf((_elapsed - 0.80) / 0.65, 0.0, 1.0)
		var bomb := center + Vector2(lerpf(-CELL, 2.0 * CELL, flight), -56.0 * sin(flight * PI))
		_sprite(BOMB, bomb, Vector2i.ZERO)
	elif _elapsed < 2.7:
		_blast(center + Vector2(2.0 * CELL, 0), [Vector2i.LEFT, Vector2i.ZERO, Vector2i.RIGHT], (_elapsed - 2.0) / 0.7)


func _bomb_pass_example(center: Vector2) -> void:
	_floor_row(center, 7)
	if _elapsed < 2.0:
		_sprite(BOMB, center, Vector2i.ZERO)
	elif _elapsed < 2.7:
		_blast(center, [Vector2i.LEFT, Vector2i.ZERO, Vector2i.RIGHT], (_elapsed - 2.0) / 0.7)
	var walk := clampf((_elapsed - 0.30) / 1.6, 0.0, 1.0)
	_player(center + Vector2(lerpf(-3.0, 3.0, walk) * CELL, 0), walk > 0.0 and walk < 1.0)
	_pickup("w", center + Vector2(0, 76), 48.0)


func _fast_fuse_example(center: Vector2) -> void:
	_fuse_lane(center + Vector2(0, -67), "2.0 s", 2.0)
	_fuse_lane(center + Vector2(0, 67), "1.2 s", 1.2)
	_pickup("f", center + Vector2(-2.5 * CELL, 67), 48.0)


func _fuse_lane(origin: Vector2, label: String, fuse: float) -> void:
	_floor_row(origin, 7)
	_symbol(label, origin + Vector2(2.5 * CELL, -47), ACCENT)
	if _elapsed < fuse:
		_sprite(BOMB, origin, Vector2i.ZERO)
		var track := Rect2(origin + Vector2(-32, -38), Vector2(64, 5))
		draw_rect(track, TRACK)
		track.size.x *= 1.0 - _elapsed / fuse
		draw_rect(track, ACCENT)
	elif _elapsed < fuse + 0.7:
		_blast(origin, [Vector2i.LEFT, Vector2i.ZERO, Vector2i.RIGHT], (_elapsed - fuse) / 0.7)


func _mischief_skull_example(center: Vector2) -> void:
	_floor_row(center, 7)
	var approach := clampf((_elapsed - 0.5) / 1.3, 0.0, 1.0)
	var source := center + Vector2(lerpf(-2.0, 0.0, approach) * CELL, 0)
	var receiver := center + Vector2(CELL, 0)
	_player(source, approach > 0.0 and approach < 1.0)
	_sprite(PLAYER, receiver, Vector2i(1, 0))
	var cursed := source if approach < 1.0 else receiver
	_pickup("c", cursed + Vector2(0, -52), 44.0)


func _key(text: String, at: Vector2, pressed: bool) -> void:
	var key := Rect2(at + Vector2(-27, -24 + (4 if pressed else 0)), Vector2(54, 48))
	draw_rect(key, ACCENT if pressed else Color("f4e9c8"))
	_symbol(text, key.get_center(), Color("1b1826"))


func _blast(center: Vector2, cells: Array[Vector2i], progress: float) -> void:
	var stage := mini(floori(progress * ExplosionArt.STAGES), ExplosionArt.STAGES - 1)
	for cell: Vector2i in cells:
		var mask := 0
		for direction: Vector2i in ExplosionArt.NEIGHBOUR_BITS:
			if cells.has(cell + direction):
				mask |= ExplosionArt.NEIGHBOUR_BITS[direction]
		_sprite(ExplosionArt.EXPLOSION_TEXTURE, center + Vector2(cell) * CELL, Vector2i(mask, stage))


func _floor_row(center: Vector2, count: int) -> void:
	for index in range(count):
		var offset := (float(index) - (count - 1) * 0.5) * CELL
		var frame := MapView.FLOOR if index % 2 == 0 else MapView.FLOOR_ALT
		_sprite(MapView.MAP_TILES_TEX, center + Vector2(offset, 0), frame)


func _player(at: Vector2, walking := false, tint := Color.WHITE) -> void:
	var step := floori(_elapsed * 8) % 4 if walking else 0
	_sprite(PLAYER, at, Vector2i(2, step), CELL, tint)


func _pickup(code: String, at: Vector2, side := CELL) -> void:
	_sprite(MapView.POWER_UPS_TEX, at, Vector2i(MapView.POWER_UP_TILES.find(code), 0), side)


func _sprite(texture: Texture2D, at: Vector2, cell: Vector2i, side := CELL, tint := Color.WHITE) -> void:
	var target := Rect2(at - Vector2.ONE * (side * 0.5), Vector2.ONE * side)
	var frame := Rect2(Vector2(cell) * FRAME, Vector2.ONE * FRAME)
	draw_texture_rect_region(texture, target, frame, tint)


func _symbol(text: String, at: Vector2, tint: Color) -> void:
	const FONT_SIZE := 26
	var font := get_theme_default_font()
	draw_string(font, at + Vector2(-40, font.get_ascent(FONT_SIZE) * 0.4),
		text, HORIZONTAL_ALIGNMENT_CENTER, 80, FONT_SIZE, tint)
