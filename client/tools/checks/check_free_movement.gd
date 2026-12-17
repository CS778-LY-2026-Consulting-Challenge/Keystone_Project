## Checks every free movement tick and hurtbox case in shared/movement-vectors.json.
## Run from the repo root:
##   godot --headless --path client --script res://tools/checks/check_free_movement.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const FreeMovement = preload("res://match/free_movement_sim.gd")
const MovementSim = preload("res://match/movement_sim.gd")

var _map: Array
var _bombs := {}
var _checks := 0
var _failures := 0


func _initialize() -> void:
	var path := ProjectSettings.globalize_path("res://").path_join("../shared/movement-vectors.json")
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary:
		printerr("Cannot read movement vectors from ", path)
		quit(1)
		return
	for vector in data.movementVectors:
		_check_movement(vector, data.defaults)
	_check_hurtboxes(data.hurtboxVectors, data.defaults.hurtRadius)
	_check("negative midpoint", FreeMovement.tile_of(-120), 0)
	_check("below negative midpoint", FreeMovement.tile_of(-121), -1)
	_check("collider at centre", FreeMovement.collider_tiles(0, 0), [Vector2i.ZERO])
	_check("collider flush before next row", FreeMovement.collider_tiles(0, -30), [Vector2i.ZERO])
	_check("collider crossing into next row", FreeMovement.collider_tiles(0, -31), [Vector2i.UP, Vector2i.ZERO])
	_check("collider at four-tile intersection", FreeMovement.collider_tiles(120, 120),
		[Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)])
	_map = ["..."]
	_bombs = {Vector2i(2, 0): {"sliding": false}}
	var ghost_kick := FreeMovement.step_player(
		{"px": 270, "py": 0, "facing": "down", "alive": false, "ghost": true, "bombPass": true},
		"right", "none",
		{"width": 3, "height": 1, "blocker_at": _blocker_at, "bomb_at": _bomb_at},
		{"budget": 48, "colliderRadius": 90, "nudgeReach": 90, "move2Fallback": true},
	)
	_check("ghost with stale bombPass still kicks resting bomb", ghost_kick.kick, {"x": 2, "y": 0, "dir": "right"})
	if _failures == 0:
		print("All %d free movement and hurtbox checks passed." % _checks)
	else:
		printerr("%d of %d checks failed." % [_failures, _checks])
	quit(1 if _failures else 0)


func _check(label: String, actual: Variant, expected: Variant) -> void:
	_checks += 1
	if actual != expected:
		_failures += 1
		printerr("%s: expected %s, got %s" % [label, expected, actual])


func _blocker_at(x: int, y: int) -> String:
	if y < 0 or y >= _map.size() or x < 0 or x >= _map[y].length():
		return "edge"
	match _map[y][x]:
		"#", "+":
			return "wall"
		"~":
			return "hole"
	return ""


func _bomb_at(x: int, y: int) -> Variant:
	return _bombs.get(Vector2i(x, y))


func _cell(pair: Array) -> Vector2i:
	return Vector2i(pair[0], pair[1])


func _check_movement(vector: Dictionary, defaults: Dictionary) -> void:
	_map = vector.map.duplicate()
	_bombs.clear()
	for bomb in vector.get("bombs", []):
		_bombs[Vector2i(bomb.x, bomb.y)] = {"sliding": bomb.get("sliding", false)}
	var world := {
		"width": _map[0].length(), "height": _map.size(),
		"blocker_at": _blocker_at, "bomb_at": _bomb_at,
	}
	var config := defaults.merged(vector.get("config", {}), true)
	var interval: float = float(config.tickRateHz) / config.movementSpeed
	var player: Dictionary = vector.player.duplicate()
	for i in vector.ticks.size():
		var tick: Dictionary = vector.ticks[i]
		var label := "%s tick %d" % [vector.name, i + 1]
		for pair in tick.get("collapse", []):
			var cell := _cell(pair)
			_map[cell.y][cell.x] = "~"
			_bombs.erase(cell)
		if tick.has("placeBomb"):
			_bombs[_cell(tick.placeBomb)] = {"sliding": false}
		player.merge(tick.get("player", {}), true)
		player.px = int(player.px)
		player.py = int(player.py)
		player.ghost = player.isGhost
		player.alive = not player.ghost
		var tile := FreeMovement.center_tile(player.px, player.py)
		var terrain: String = vector.terrain[tile.y][tile.x] if vector.has("terrain") else "."
		var ticks := MovementSim.ticks_per_step(interval, player.speedLevel, terrain, player.slowCurse and player.alive)
		config.budget = FreeMovement.units_per_tick(ticks, player.ghost, config.maxUnitsPerTick)
		var before := player.duplicate()
		var result := FreeMovement.step_player(player, tick.move, tick.get("move2", "none"), world, config)
		_check(label + " input unchanged", player, before)
		player.px = result.px
		player.py = result.py
		player.facing = result.facing
		tile = FreeMovement.center_tile(result.px, result.py)
		result.x = tile.x
		result.y = tile.y
		result.kickedBomb = null
		if result.kick != null:
			result.kickedBomb = Vector2i(result.kick.x, result.kick.y)
			_check(label + " kick direction", result.kick.dir, result.facing)
			_bombs[result.kickedBomb] = {"sliding": true}
		var expected: Dictionary = tick.expect.duplicate()
		expected.kickedBomb = _cell(expected.kickedBomb) if expected.get("kickedBomb") != null else null
		for key in expected:
			_check(label + " " + key, result.get(key), expected[key])


func _check_hurtboxes(vectors: Dictionary, default_radius: int) -> void:
	for pair in vectors.tileOf:
		_check("tile_of(%d)" % pair[0], FreeMovement.tile_of(pair[0]), pair[1])
	for hit in vectors.hits:
		var radius := int(hit.get("hurtRadius", default_radius))
		_check(hit.name, FreeMovement.hits_tile(hit.px, hit.py, hit.cell[0], hit.cell[1], radius), hit.hit)
	for item in vectors.hurtCells:
		var radius := int(item.get("hurtRadius", default_radius))
		var label := "hurt_tiles(%d, %d, %d)" % [item.px, item.py, radius]
		_check(label, FreeMovement.hurt_tiles(item.px, item.py, radius), item.cells.map(_cell))
