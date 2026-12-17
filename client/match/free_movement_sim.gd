extends RefCounted
## Free movement prediction and tile geometry from shared/protocol-v0.md (#360).
## Positions and distances are integer units throughout a replay.

const MovementSim = preload("res://match/movement_sim.gd")
const UNITS_PER_TILE := 240
const HALF_TILE := 120
const DEFAULT_HURT_RADIUS := 48


static func _floor_div(value: int, divisor: int) -> int:
	# Remove the positive remainder before GDScript truncates towards zero.
	@warning_ignore("integer_division")
	return (value - posmod(value, divisor)) / divisor


static func tile_of(units: int) -> int:
	return _floor_div(units + HALF_TILE, UNITS_PER_TILE)


static func tile_centre(tile: int) -> int:
	return tile * UNITS_PER_TILE


static func center_tile(px: int, py: int) -> Vector2i:
	return Vector2i(tile_of(px), tile_of(py))


static func overlaps(px: int, py: int, tx: int, ty: int) -> bool:
	return absi(px - tile_centre(tx)) < UNITS_PER_TILE and absi(py - tile_centre(ty)) < UNITS_PER_TILE


static func collider_tiles(px: int, py: int) -> Array[Vector2i]:
	return hurt_tiles(px, py, HALF_TILE)


static func hits_tile(px: int, py: int, cx: int, cy: int, hurt_radius: int = DEFAULT_HURT_RADIUS) -> bool:
	if hurt_radius == 0:
		return center_tile(px, py) == Vector2i(cx, cy)
	var reach := HALF_TILE + hurt_radius
	return absi(px - tile_centre(cx)) < reach and absi(py - tile_centre(cy)) < reach


static func hurt_tiles(px: int, py: int, hurt_radius: int = DEFAULT_HURT_RADIUS) -> Array[Vector2i]:
	if hurt_radius == 0:
		return [center_tile(px, py)]
	# Both ends are exclusive. Keep row order, including tiles outside the map.
	var reach := HALF_TILE + hurt_radius
	var first_x := _floor_div(px - reach, UNITS_PER_TILE) + 1
	var last_x := _floor_div(px + reach - 1, UNITS_PER_TILE)
	var first_y := _floor_div(py - reach, UNITS_PER_TILE) + 1
	var last_y := _floor_div(py + reach - 1, UNITS_PER_TILE)
	var tiles: Array[Vector2i] = []
	for y in range(first_y, last_y + 1):
		for x in range(first_x, last_x + 1):
			tiles.append(Vector2i(x, y))
	return tiles


static func units_per_tick(ticks_per_step: int, ghost: bool = false, max_units_per_tick: int = 144) -> int:
	var numerator := UNITS_PER_TILE * (4 if ghost else 1)
	var denominator := ticks_per_step * (5 if ghost else 1)
	return clampi(_floor_div(numerator, denominator), 1, max_units_per_tick)


## The caller supplies the terrain-adjusted budget and applies any returned kick.
## Only the new result dictionary changes, so the same snapshot can be replayed.
static func step_player(
		player: Dictionary, move: String, move2: String, world: Dictionary, options: Dictionary
) -> Dictionary:
	var result := {
		"px": int(player.px), "py": int(player.py), "facing": player.facing,
		"moving": false, "pushing": false, "kick": null,
	}
	if move == "none":
		return result
	if player.get("reverseCurse", false) and not player.get("ghost", false):
		move = MovementSim.reverse_move(move)
		move2 = MovementSim.reverse_move(move2)
	result.facing = move
	var direction := MovementSim.direction_vector(move)
	var can_kick: bool = (player.get("kick", false) or player.get("ghost", false)) \
			and not (player.get("alive", false) and player.get("bombPass", false))
	var blocker := _try_move(player, direction, world, options, result, can_kick)
	if result.moving or result.kick != null:
		return result
	if options.get("move2Fallback", true) and move2 != "none":
		var fallback := MovementSim.direction_vector(move2)
		if absi(direction.x) != absi(fallback.x):
			_try_move(player, fallback, world, options, result, false)
			if result.moving:
				result.facing = move2
	result.pushing = not result.moving and blocker in ["wall", "edge"]
	return result


static func _blocker(player: Dictionary, tile: Vector2i, world: Dictionary) -> String:
	var terrain: String = world.blocker_at.call(tile.x, tile.y)
	if terrain != "":
		return terrain
	if player.get("alive", false) and player.get("bombPass", false):
		return ""
	if overlaps(player.px, player.py, tile.x, tile.y):
		return ""
	var bomb: Variant = world.bomb_at.call(tile.x, tile.y)
	if bomb == null:
		return ""
	return "sliding" if bomb.sliding else "bomb"


static func _lane_open(player: Dictionary, tile: Vector2i, direction: Vector2i, world: Dictionary) -> bool:
	# The tile beside the player may just have collapsed.
	return _blocker(player, tile, world) == "" and _blocker(player, tile + direction, world) == ""


static func _try_move(
		player: Dictionary, direction: Vector2i, world: Dictionary, options: Dictionary,
		result: Dictionary, can_kick: bool
) -> String:
	var position := Vector2i(player.px, player.py)
	var axis := 0 if direction.x != 0 else 1
	var across := 1 - axis
	var budget := int(options.budget)
	var lane := center_tile(position.x, position.y)
	var offset := position[across] - tile_centre(lane[across])
	if offset != 0:
		if not _lane_open(player, lane, direction, world):
			var other := lane
			other[across] += signi(offset)
			if UNITS_PER_TILE - absi(offset) > int(options.get("nudgeReach", HALF_TILE)) \
					or not _lane_open(player, other, direction, world):
				return _blocker(player, lane + direction, world)
			lane = other
		var nudge := clampi(tile_centre(lane[across]) - position[across], -budget, budget)
		position[across] += nudge
		budget -= absi(nudge)

	# Measure along the direction of travel so left and up use the same sweep.
	var forward := direction[axis]
	var start := position[axis] * forward
	var target := start + budget
	var boundary := _floor_div(start, UNITS_PER_TILE)
	while target > tile_centre(boundary):
		var tile := lane
		tile[axis] = (boundary + 1) * forward
		var blocker := _blocker(player, tile, world)
		if blocker != "":
			target = maxi(start, tile_centre(boundary))
			if target == start and offset == 0:
				if can_kick and blocker == "bomb":
					result.kick = {"x": tile.x, "y": tile.y, "dir": result.facing}
				return blocker
			break
		boundary += 1
	position[axis] = target * forward
	result.px = position.x
	result.py = position.y
	result.moving = true
	return ""
