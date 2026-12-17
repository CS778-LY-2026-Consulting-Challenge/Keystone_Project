extends RefCounted
## Client port of server/src/geometry.js and server/src/free-movement.js for 2D free movement (#360, #363).
## Every calculation uses integers only so prediction matches the server bit for bit.

const MovementSim = preload("res://match/movement_sim.gd")

const UNITS_PER_TILE := 240
const HALF_TILE := 120
const DEFAULT_MAX_UNITS_PER_TICK := 144
const DEFAULT_COLLIDER_RADIUS := 90
const DEFAULT_NUDGE_REACH := 90
const DEFAULT_HURT_RADIUS := 12
const OBSTACLE_RANK := {"wall": 4, "edge": 3, "hole": 2, "sliding": 1, "bomb": 1}


static func _floor_div(n: int, d: int) -> int:
	var q := n / d
	var r := n % d
	return q - 1 if r != 0 and ((r < 0) != (d < 0)) else q


static func _ceil_div(n: int, d: int) -> int:
	return -_floor_div(-n, d)


## Exact halfway points round toward +x or +y: 1319 is tile 5 and 1320 is tile 6.
static func tile_of(units: int) -> int:
	return _floor_div(units + HALF_TILE, UNITS_PER_TILE)


static func tile_centre(tile: int) -> int:
	return tile * UNITS_PER_TILE


static func center_tile(px: int, py: int) -> Vector2i:
	return Vector2i(tile_of(px), tile_of(py))


static func overlaps(px: int, py: int, tx: int, ty: int, collider_radius := DEFAULT_COLLIDER_RADIUS) -> bool:
	var reach := HALF_TILE + collider_radius
	return absi(px - tx * UNITS_PER_TILE) < reach and absi(py - ty * UNITS_PER_TILE) < reach


static func collider_tiles(px: int, py: int, collider_radius := DEFAULT_COLLIDER_RADIUS) -> Array[Vector2i]:
	return _tiles_in_box(px, py, collider_radius)


static func hits_tile(px: int, py: int, cx: int, cy: int, hurt_radius := DEFAULT_HURT_RADIUS) -> bool:
	if hurt_radius == 0:
		return tile_of(px) == cx and tile_of(py) == cy
	var reach := HALF_TILE + hurt_radius
	return absi(px - cx * UNITS_PER_TILE) < reach and absi(py - cy * UNITS_PER_TILE) < reach


static func hurt_tiles(px: int, py: int, hurt_radius := DEFAULT_HURT_RADIUS) -> Array[Vector2i]:
	if hurt_radius == 0:
		return [center_tile(px, py)]
	return _tiles_in_box(px, py, hurt_radius)


static func _span_bounds(coord: int, extra: int) -> Vector2i:
	var reach := HALF_TILE + extra
	var first := _floor_div(coord - reach, UNITS_PER_TILE) + 1
	var last := _ceil_div(coord + reach, UNITS_PER_TILE) - 1
	return Vector2i(first, last)


static func _tiles_in_box(px: int, py: int, extra: int) -> Array[Vector2i]:
	var xs := _span_bounds(px, extra)
	var ys := _span_bounds(py, extra)
	var tiles: Array[Vector2i] = []
	for y in range(ys.x, ys.y + 1):
		for x in range(xs.x, xs.y + 1):
			tiles.append(Vector2i(x, y))
	return tiles


static func units_per_tick(
		ticks_per_step: int, ghost := false, max_units_per_tick := DEFAULT_MAX_UNITS_PER_TICK
) -> int:
	var raw := (UNITS_PER_TILE * 4) / (5 * ticks_per_step) if ghost else UNITS_PER_TILE / ticks_per_step
	return clampi(raw, 1, max_units_per_tick)


static func _is_horizontal(dir: String) -> bool:
	return dir == "left" or dir == "right"


static func _blocker(
		player: Dictionary, world: Dictionary, horizontal: bool, along: int, lane: int, collider_radius: int
) -> String:
	var x := along if horizontal else lane
	var y := lane if horizontal else along
	var obstacle: String = world.blocker_at.call(x, y)
	if obstacle != "":
		return obstacle
	if (player.get("alive", false) and player.get("bombPass", false)) \
			or overlaps(int(player.px), int(player.py), x, y, collider_radius):
		return ""
	var bomb: Variant = world.bomb_at.call(x, y)
	if bomb == null:
		return ""
	return "sliding" if bomb.get("sliding", false) else "bomb"


static func _primary_obstacle(by_lane: Dictionary) -> String:
	var best := ""
	var best_rank := 0
	for obs: String in by_lane.values():
		var rank := int(OBSTACLE_RANK.get(obs, 0))
		if best == "" or rank > best_rank:
			best = obs
			best_rank = rank
	return best


static func _sweep_axis(
		start: int, perp: int, horizontal: bool, sign_dir: int, budget: int, max_coord: int,
		player: Dictionary, world: Dictionary, collider_radius: int
) -> Dictionary:
	var start_span := _span_bounds(start, collider_radius)
	var perp_span := _span_bounds(perp, collider_radius)
	for a in range(start_span.x, start_span.y + 1):
		# A hole beside the safe tile must not block retreat to its centre.
		if a == tile_of(start) or sign_dir * (tile_centre(a) - start) <= 0:
			continue
		for l in range(perp_span.x, perp_span.y + 1):
			var x := a if horizontal else l
			var y := l if horizontal else a
			if str(world.blocker_at.call(x, y)) == "hole":
				return {"target": start, "blocked": {"along": a, "by_lane": {l: "hole"}}}

	var desired := clampi(start + sign_dir * budget, 0, max_coord)
	if desired == start:
		var edge_along := _floor_div(max_coord, UNITS_PER_TILE) + 1 if sign_dir > 0 else -1
		return {"target": start, "blocked": {"along": edge_along, "by_lane": {tile_of(perp): "edge"}}}

	var reach := HALF_TILE + collider_radius
	var first_along := _ceil_div(start + reach, UNITS_PER_TILE) if sign_dir > 0 \
			else _floor_div(start - reach, UNITS_PER_TILE)
	var last_along := _floor_div(desired + reach - 1, UNITS_PER_TILE) if sign_dir > 0 \
			else _ceil_div(desired - reach + 1, UNITS_PER_TILE)

	var along := first_along
	while (along <= last_along) if sign_dir > 0 else (along >= last_along):
		var by_lane := {}
		for lane in range(perp_span.x, perp_span.y + 1):
			var obs := _blocker(player, world, horizontal, along, lane, collider_radius)
			if obs != "":
				by_lane[lane] = obs
		if not by_lane.is_empty():
			var limit := tile_centre(along) - sign_dir * reach
			var target := maxi(start, limit) if sign_dir > 0 else mini(start, limit)
			return {"target": target, "blocked": {"along": along, "by_lane": by_lane}}
		along += sign_dir

	return {"target": desired, "blocked": null}


static func _try_move(
		player: Dictionary, dir: String, world: Dictionary, options: Dictionary,
		result: Dictionary, can_kick: bool
) -> String:
	var horizontal := _is_horizontal(dir)
	var sign_dir := 1 if (dir == "right" or dir == "down") else -1
	var start := int(player.px) if horizontal else int(player.py)
	var perp := int(player.py) if horizontal else int(player.px)
	var max_coord := maxi(0, (int(world.width if horizontal else world.height) - 1) * UNITS_PER_TILE)
	var perp_max_coord := maxi(0, (int(world.height if horizontal else world.width) - 1) * UNITS_PER_TILE)
	var collider_radius := int(options.get("colliderRadius", DEFAULT_COLLIDER_RADIUS))
	var nudge_reach := int(options.get("nudgeReach", DEFAULT_NUDGE_REACH))
	var budget := int(options.budget)

	var sweep := _sweep_axis(start, perp, horizontal, sign_dir, budget, max_coord, player, world, collider_radius)
	var target := int(sweep.target)
	var blocked: Variant = sweep.blocked
	var moved := absi(target - start)
	var rem_budget := budget - moved

	if moved > 0 and (blocked == null or rem_budget == 0):
		result.px = target if horizontal else perp
		result.py = perp if horizontal else target
		result.facing = dir
		result.moving = true
		return ""

	if moved == 0 and can_kick and blocked != null:
		var center_lane := tile_of(perp)
		var by_lane: Dictionary = blocked.by_lane
		if str(by_lane.get(center_lane, "")) == "bomb":
			var along := int(blocked.along)
			result.kick = {
				"x": along if horizontal else center_lane,
				"y": center_lane if horizontal else along,
				"dir": dir,
			}
			return "bomb"

	if blocked != null and rem_budget > 0 and nudge_reach > 0:
		var by_lane: Dictionary = blocked.by_lane
		if by_lane.size() == 1:
			var blocked_lane: int = by_lane.keys()[0]
			var blocked_obs := str(by_lane[blocked_lane])
			if blocked_obs != "edge":
				var lane_center := tile_centre(blocked_lane)
				if perp != lane_center:
					var slide_sign := 1 if perp > lane_center else -1
					var open_lane := blocked_lane + slide_sign
					var clear_perp := lane_center + slide_sign * (HALF_TILE + collider_radius)
					var dist := absi(clear_perp - perp)
					if clear_perp >= 0 and clear_perp <= perp_max_coord and dist <= nudge_reach \
							and _blocker(player, world, horizontal, int(blocked.along), open_lane, collider_radius) == "":
						var side_sweep := _sweep_axis(
							perp, target, not horizontal, slide_sign, mini(rem_budget, dist), perp_max_coord,
							player, world, collider_radius,
						)
						var side_target := int(side_sweep.target)
						var slid := absi(side_target - perp)
						if slid > 0:
							var final_start := target
							var final_perp := side_target
							if final_perp == clear_perp and rem_budget > slid:
								var fwd2 := _sweep_axis(
									final_start, final_perp, horizontal, sign_dir, rem_budget - slid, max_coord,
									player, world, collider_radius,
								)
								final_start = int(fwd2.target)
							result.px = final_start if horizontal else final_perp
							result.py = final_perp if horizontal else final_start
							result.facing = dir
							result.moving = true
							return ""

	if moved > 0:
		result.px = target if horizontal else perp
		result.py = perp if horizontal else target
		result.facing = dir
		result.moving = true
		return ""

	return _primary_obstacle(blocked.by_lane) if blocked != null else ""


## The caller supplies the terrain-adjusted budget and applies any returned kick.
## Only the new result dictionary changes, so the same snapshot can be replayed.
static func step_player(
		player: Dictionary, move: String, move2: String, world: Dictionary, options: Dictionary
) -> Dictionary:
	var result := {
		"px": int(player.px), "py": int(player.py), "facing": player.facing,
		"moving": false, "pushing": false, "kick": null,
	}
	if player.get("reverseCurse", false) and not player.get("ghost", false):
		move = MovementSim.reverse_move(move)
		move2 = MovementSim.reverse_move(move2)
	if move == "none":
		return result
	result.facing = move
	var can_kick: bool = (player.get("kick", false) or player.get("ghost", false)) \
			and not (player.get("alive", false) and player.get("bombPass", false))
	var obstacle := _try_move(player, move, world, options, result, can_kick)
	if result.moving or result.kick != null:
		return result
	if options.get("move2Fallback", true) and move2 != "" and move2 != "none" \
			and _is_horizontal(move2) != _is_horizontal(move):
		_try_move(player, move2, world, options, result, false)
	result.pushing = not result.moving and obstacle in ["wall", "edge"]
	return result
