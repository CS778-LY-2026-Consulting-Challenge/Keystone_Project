extends RefCounted
## The server's movement rules, for predicting your own player (local_predictor.gd) and timing everyone's slides.
## Mirrors server/src/game.js (ticksPerStep and movePlayer) tick for tick. Grid movement lives only here, so a later
## change to free movement replaces this file and keeps the prediction around it.

const DEFAULT_TICK_RATE_HZ := 20
const DEFAULT_MOVEMENT_SPEED := 5.0
const GHOST_MOVEMENT_FACTOR := 0.8


static func direction_vector(move: String) -> Vector2i:
	match move:
		"up":
			return Vector2i.UP
		"down":
			return Vector2i.DOWN
		"left":
			return Vector2i.LEFT
		"right":
			return Vector2i.RIGHT
	return Vector2i.ZERO


## Ticks a step takes, as server/src/game.js ticksPerStep(): Math.max(1, Math.round(moveInterval * 3 / (3 + speed))).
## move_interval is the server's tick rate divided by match_start.movementSpeed.
static func ticks_per_step(move_interval: float, speed: int = 0) -> int:
	return maxi(1, roundi(maxf(move_interval, 1.0) * 3.0 / float(3 + maxi(0, speed))))


## Ticks between steps while a direction is held, as a fraction for ghosts, who move at GHOST_MOVEMENT_FACTOR.
static func step_interval_ticks(move_interval: float, speed: int = 0, is_ghost: bool = false) -> float:
	var interval := float(ticks_per_step(move_interval, speed))
	return interval / GHOST_MOVEMENT_FACTOR if is_ghost else interval


## Runs one server tick of movement on state {tile: Vector2i, facing: String, next_move_tick: float, speed: int,
## is_ghost: bool}, as movePlayer() in server/src/game.js. can_enter(tile) says whether a tile is open floor.
## Returns true if the player stepped onto a new tile.
static func simulate_tick(state: Dictionary, move: String, tick: int, move_interval: float, can_enter: Callable) -> bool:
	var tick_f := float(tick)
	var next_move_tick := float(state.get("next_move_tick", 1.0))
	var delta := direction_vector(move)
	if delta == Vector2i.ZERO:
		# Idle ticks expire old cooldowns without shortening a future one.
		state["next_move_tick"] = maxf(next_move_tick, tick_f + 1.0)
		return false
	state["facing"] = move
	if tick_f < next_move_tick:
		return false
	var interval := float(ticks_per_step(move_interval, int(state.get("speed", 0))))
	if state.get("is_ghost", false):
		# Keep the fractional part when a held direction reaches its next step.
		var step_at := next_move_tick if tick_f - next_move_tick < 1.0 else tick_f
		state["next_move_tick"] = step_at + interval / GHOST_MOVEMENT_FACTOR
	else:
		state["next_move_tick"] = tick_f + interval
	var target: Vector2i = state.get("tile", Vector2i.ZERO) + delta
	if can_enter.is_valid() and can_enter.call(target):
		state["tile"] = target
		return true
	return false
