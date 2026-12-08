@tool
extends Control
## The living island behind the menu screens: the match map drifts slowly past while bombers wander its
## paths, drop bombs and set them off, and pixel clouds float over it all. Nothing here talks to the
## server, and the bombs hurt no one. The editor shows it standing still.

const UiArt = preload("res://screens/ui/ui_art.gd")
const Island = preload("res://match/map/island.gd")
const BOMB_TEXTURE := preload("res://assets/bomb/bomb.png")
const EXPLOSION_TEXTURE := preload("res://assets/bomb/explosion.png")

const TILE := 16.0
## Screen pixels per pixel of the island picture.
const ZOOM := 3.0
const WANDERERS := 30
## Wanderers start within this many tiles of the middle of the island, where the camera drifts.
const SPAWN_RADIUS := 26
const STEP_TIME := 0.3
const FUSE_TIME := 2.4
const BLAST_RANGE := 2
const BLAST_TIME := 0.55
const BLAST_FADE := 0.25
const ART_SCALE := TILE / 96.0
const DIRECTIONS: Array[Vector2i] = [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
## How far the camera drifts from the middle of the island, in tiles.
const DRIFT := Vector2(17, 11)
const DRIFT_SPEED := Vector2(0.028, 0.041)
const CLOUD_ROWS: Array[String] = [
	"......wwww..........",
	"....wwwwwwww..ww....",
	"..wwwwwwwwwwwwwwww..",
	".wwwwwwwwwwwwwwwwwww",
	"wwwwwwwwwwwwwwwwwwww",
	".sssssssssssssssss..",
]

static var _runs: Array[Vector3i] = []

## Where the middle of the island sits on screen, as a fraction of the screen size.
@export var focus := Vector2(0.5, 0.5):
	set(value):
		focus = value
		if _world != null:
			_place_camera()

var _rng := RandomNumberGenerator.new()
var _time := 0.0
var _world: Node2D
var _bombs_layer: Node2D
var _actors: Node2D
var _blasts: Node2D
## Drawn over the world, so the clouds float above it.
var _sky: Node2D
var _wanderers: Array[Dictionary] = []
## tile -> {sprite, fuse}
var _bombs: Dictionary[Vector2i, Dictionary] = {}
var _clouds: Array[Dictionary] = []


func _ready() -> void:
	_rng.randomize()
	_time = _rng.randf_range(0.0, 200.0)

	_world = Node2D.new()
	_world.name = "World"
	_world.scale = Vector2.ONE * ZOOM
	# A little darker and cooler than in a match, so the screen's text stands out.
	_world.modulate = Color(0.8, 0.8, 0.84)
	add_child(_world)
	var ground := Sprite2D.new()
	ground.texture = Island.GROUND
	ground.centered = false
	_world.add_child(ground)
	_bombs_layer = Node2D.new()
	_world.add_child(_bombs_layer)
	_actors = Node2D.new()
	_actors.y_sort_enabled = true
	_world.add_child(_actors)
	_blasts = Node2D.new()
	_world.add_child(_blasts)
	var overhang := Sprite2D.new()
	overhang.texture = Island.OVERHANG
	overhang.centered = false
	_world.add_child(overhang)
	_sky = Node2D.new()
	_sky.name = "Sky"
	_sky.draw.connect(_draw_sky)
	UiArt.follow_palette(_sky)
	add_child(_sky)

	for i in WANDERERS:
		_spawn_wanderer()
	for i in 4:
		_clouds.append({
			"x": _rng.randf_range(0.0, 1.0),
			"y": _rng.randf_range(0.05, 0.9),
			"speed": _rng.randf_range(10.0, 18.0),
			"scale": _rng.randf_range(5.0, 8.0),
		})
	_place_camera()
	resized.connect(_place_camera)
	set_process(not Engine.is_editor_hint())


func _process(delta: float) -> void:
	_time += delta
	_place_camera()
	for wanderer in _wanderers:
		_update_wanderer(wanderer, delta)
	_update_bombs(delta)
	_update_blasts(delta)
	# Before the first layout, or in a minimised window, the screen has no width to move across.
	if size.x > 0.0:
		for cloud in _clouds:
			cloud.x -= cloud.speed * delta / size.x
			if cloud.x < -0.3:
				cloud.x = 1.1
				cloud.y = _rng.randf_range(0.05, 0.9)
	_sky.queue_redraw()


func _place_camera() -> void:
	var middle := Vector2(Island.size()) * TILE / 2.0
	var drift := Vector2(sin(_time * DRIFT_SPEED.x), sin(_time * DRIFT_SPEED.y + 1.3)) * DRIFT * TILE
	_world.position = (size * focus - (middle + drift) * ZOOM).round()
	_sky.queue_redraw()


func _draw_sky() -> void:
	# Each cloud's shadow falls further down and to the right on the island.
	for cloud in _clouds:
		var pixel: float = cloud.scale
		var at := Vector2(cloud.x, cloud.y) * size
		_draw_cloud(at + Vector2(pixel * 10.0, pixel * 16.0), pixel, Color(UiArt.palette.ink, 0.16), Color(UiArt.palette.ink, 0.16))
	for cloud in _clouds:
		var pixel: float = cloud.scale
		_draw_cloud(Vector2(cloud.x, cloud.y) * size, pixel, Color(1, 1, 1, 0.82), Color("c9d6f2", 0.82))


func _draw_cloud(at: Vector2, pixel: float, color: Color, shade: Color) -> void:
	for run in _cloud_runs():
		var rect := Rect2((at + Vector2(run.y, run.x) * pixel).round(), Vector2(run.z, 1) * pixel)
		_sky.draw_rect(rect, shade if CLOUD_ROWS[run.x][run.y] == "s" else color)


## The cloud's cells as runs of one kind side by side in a row: x is the row, y the first column and z
## how many. One rectangle each, rather than one per cell.
static func _cloud_runs() -> Array[Vector3i]:
	if not _runs.is_empty():
		return _runs
	for y in CLOUD_ROWS.size():
		var row := CLOUD_ROWS[y]
		var x := 0
		while x < row.length():
			if row[x] == ".":
				x += 1
				continue
			var first := x
			while x < row.length() and row[x] == row[first]:
				x += 1
			_runs.append(Vector3i(y, first, x - first))
	return _runs


static func _open(tile: Vector2i) -> bool:
	var map_size := Island.size()
	return tile.x >= 0 and tile.y >= 0 and tile.x < map_size.x and tile.y < map_size.y and Island.drawn_tile(tile) == "."


func _walkable(tile: Vector2i, standing_on: Vector2i) -> bool:
	return _open(tile) and (tile == standing_on or not _bombs.has(tile))


func _spawn_wanderer() -> void:
	var middle := Island.size() / 2
	var tile := middle
	for attempt in 200:
		tile = middle + Vector2i(_rng.randi_range(-SPAWN_RADIUS, SPAWN_RADIUS), _rng.randi_range(-SPAWN_RADIUS, SPAWN_RADIUS))
		if _open(tile):
			break
	if not _open(tile):
		return
	var sprite := AnimatedSprite2D.new()
	sprite.sprite_frames = UiArt.character_frames(UiArt.random_character(_rng))
	if sprite.sprite_frames == null:
		return
	sprite.scale = Vector2.ONE * ART_SCALE
	sprite.offset = Vector2(0, -12)
	sprite.position = _tile_center(tile)
	if Engine.is_editor_hint():
		sprite.animation = &"idle_down"
	else:
		sprite.play("idle_down")
	_actors.add_child(sprite)
	_wanderers.append({
		"sprite": sprite, "tile": tile, "from": tile, "direction": Vector2i.DOWN, "step": 1.0,
		"rest": _rng.randf_range(0.0, 2.0), "bomb_in": _rng.randf_range(2.0, 14.0), "flee": 0,
	})


static func _tile_center(tile: Vector2i) -> Vector2:
	return (Vector2(tile) + Vector2(0.5, 0.5)) * TILE


func _update_wanderer(wanderer: Dictionary, delta: float) -> void:
	var sprite: AnimatedSprite2D = wanderer.sprite
	if wanderer.step < 1.0:
		wanderer.step = minf(wanderer.step + delta / STEP_TIME, 1.0)
		sprite.position = _tile_center(wanderer.from).lerp(_tile_center(wanderer.tile), wanderer.step)
		return
	wanderer.bomb_in -= delta
	if wanderer.rest > 0.0:
		wanderer.rest -= delta
		sprite.play("idle_" + _facing(wanderer.direction))
		return
	var tile: Vector2i = wanderer.tile
	if wanderer.bomb_in <= 0.0 and not _bombs.has(tile):
		_place_bomb(tile)
		wanderer.bomb_in = _rng.randf_range(8.0, 18.0)
		wanderer.flee = 4
	var options: Array[Vector2i] = []
	for direction in DIRECTIONS:
		if _walkable(tile + direction, tile):
			options.append(direction)
	if options.is_empty():
		wanderer.rest = 0.5
		return
	var direction: Vector2i = wanderer.direction
	var keep_going := options.has(direction) and _rng.randf() < 0.72
	if not keep_going:
		var turns := options.filter(func(d: Vector2i) -> bool: return d != -direction)
		direction = turns[_rng.randi_range(0, turns.size() - 1)] if not turns.is_empty() else options[0]
	if wanderer.flee > 0:
		wanderer.flee -= 1
	elif _rng.randf() < 0.06:
		wanderer.rest = _rng.randf_range(0.6, 2.2)
		return
	wanderer.direction = direction
	wanderer.from = tile
	wanderer.tile = tile + direction
	wanderer.step = 0.0
	sprite.play("walk_" + _facing(direction))


static func _facing(direction: Vector2i) -> String:
	match direction:
		Vector2i.UP:
			return "up"
		Vector2i.LEFT:
			return "left"
		Vector2i.RIGHT:
			return "right"
	return "down"


func _place_bomb(tile: Vector2i) -> void:
	var sprite := Sprite2D.new()
	sprite.texture = BOMB_TEXTURE
	sprite.region_enabled = true
	sprite.region_rect = Rect2(0, 0, 96, 96)
	sprite.scale = Vector2.ONE * ART_SCALE
	sprite.position = _tile_center(tile)
	_bombs_layer.add_child(sprite)
	_bombs[tile] = {"sprite": sprite, "fuse": FUSE_TIME}


func _update_bombs(delta: float) -> void:
	var due: Array[Vector2i] = []
	for tile: Vector2i in _bombs:
		var bomb := _bombs[tile]
		bomb.fuse -= delta
		var sprite: Sprite2D = bomb.sprite
		var last_second: bool = bomb.fuse < 1.0
		var frame := (2 if last_second else 0) + int(_time * (10.0 if last_second else 5.0)) % 2
		sprite.region_rect = Rect2(frame * 96, 0, 96, 96)
		var beat := fmod(bomb.fuse, 1.0)
		sprite.scale = Vector2.ONE * ART_SCALE * (1.0 + 0.08 * beat * beat)
		if bomb.fuse <= 0.0:
			due.append(tile)
	for tile in due:
		_explode(tile)


func _explode(tile: Vector2i) -> void:
	if not _bombs.has(tile):
		return
	(_bombs[tile].sprite as Node).queue_free()
	_bombs.erase(tile)
	var cells: Array[Vector2i] = [tile]
	for direction in DIRECTIONS:
		for reach in range(1, BLAST_RANGE + 1):
			var cell := tile + direction * reach
			if not _open(cell):
				break
			cells.append(cell)
			if _bombs.has(cell):
				# A blast that reaches another bomb sets it off a moment later.
				_bombs[cell].fuse = minf(_bombs[cell].fuse, 0.08)
				break
	for cell in cells:
		var mask := 0
		for bit in DIRECTIONS.size():
			if cells.has(cell + DIRECTIONS[bit]):
				mask |= 1 << bit
		var sprite := Sprite2D.new()
		sprite.texture = EXPLOSION_TEXTURE
		sprite.region_enabled = true
		sprite.region_rect = Rect2(mask * 96, 0, 96, 96)
		sprite.scale = Vector2.ONE * ART_SCALE
		sprite.position = _tile_center(cell)
		sprite.set_meta("age", 0.0)
		sprite.set_meta("mask", mask)
		_blasts.add_child(sprite)


func _update_blasts(delta: float) -> void:
	for sprite: Sprite2D in _blasts.get_children():
		var age: float = sprite.get_meta("age") + delta
		sprite.set_meta("age", age)
		var row := mini(int(age / BLAST_TIME * 4.0), 3)
		sprite.region_rect = Rect2(int(sprite.get_meta("mask")) * 96, row * 96, 96, 96)
		if age > BLAST_TIME:
			sprite.modulate.a = 1.0 - (age - BLAST_TIME) / BLAST_FADE
		if age > BLAST_TIME + BLAST_FADE:
			sprite.queue_free()
