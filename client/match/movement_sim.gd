extends RefCounted
## The server's movement rules, for predicting your own player (local_predictor.gd) and timing everyone's slides.
## Mirrors server/src/game.js (ticksPerStep and movePlayer) tick for tick. Grid movement lives only here, so a later
## change to free movement replaces this file and keeps the prediction around it.

const DEFAULT_TICK_RATE_HZ := 20
const DEFAULT_MOVEMENT_SPEED := 5.0
const GHOST_MOVEMENT_FACTOR := 0.8
const ICE_STEP_FACTOR := 2.0 / 3.0
const MUD_STEP_FACTOR := 4.0 / 3.0
const QUICKSAND_STEP_FACTOR := 3.0 / 2.0
const CURSE_SLOW_EXTRA_TICKS := 2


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


static func reverse_move(move: String) -> String:
	match move:
		"up":
			return "down"
		"down":
			return "up"
		"left":
			return "right"
		"right":
			return "left"
	return move


static func is_curse_active(state: Dictionary, tick: int, curse_type: String) -> bool:
	if bool(state.get("is_ghost", false)) or str(state.get("curse_type", "")) != curse_type:
		return false
	var until := int(state.get("curse_until_tick", -1))
	return until < 0 or tick < until


## Ticks a step takes, as server/src/game.js ticksPerStep():
## base = max(1, round(moveInterval * 3 / (3 + speed))), on ice ("i") max(1, round(base * 2 / 3)),
## on mud ("m") max(base + 1, round(base * 4 / 3)), and on quicksand ("q") max(base + 2, round(base * 3 / 2)),
## plus CURSE_SLOW_EXTRA_TICKS while affected by the Mischief Skull "slow" curse (#322).
## move_interval is the server's tick rate divided by match_start.movementSpeed.
static func ticks_per_step(
		move_interval: float,
		speed: int = 0,
		terrain: String = ".",
		cursed_slow: bool = false
) -> int:
	var base := maxi(1, roundi(maxf(move_interval, 1.0) * 3.0 / float(3 + maxi(0, speed))))
	var interval := base
	if terrain == "i":
		interval = maxi(1, roundi(float(base) * ICE_STEP_FACTOR))
	elif terrain == "m":
		interval = maxi(base + 1, roundi(float(base) * MUD_STEP_FACTOR))
	elif terrain == "q":
		interval = maxi(base + 2, roundi(float(base) * QUICKSAND_STEP_FACTOR))
	return interval + CURSE_SLOW_EXTRA_TICKS if cursed_slow else interval


## Ticks between steps while a direction is held, as a fraction for ghosts, who move at GHOST_MOVEMENT_FACTOR.
static func step_interval_ticks(
		move_interval: float,
		speed: int = 0,
		is_ghost: bool = false,
		terrain: String = ".",
		cursed_slow: bool = false
) -> float:
	var interval := float(ticks_per_step(move_interval, speed, terrain, cursed_slow and not is_ghost))
	return interval / GHOST_MOVEMENT_FACTOR if is_ghost else interval


## Runs one server tick of movement on state {tile: Vector2i, facing: String, next_move_tick: float, speed: int,
## is_ghost: bool, optional curse_type: String, optional curse_until_tick: int}, as movePlayer() in server/src/game.js.
## can_enter(tile) says whether a tile is open floor; optional terrain_at(tile) gives the ground under a tile
## ("i", "m", "q" for intact movement terrain, "." otherwise). Returns true if the player stepped onto a new tile.
static func simulate_tick(
		state: Dictionary,
		move: String,
		tick: int,
		move_interval: float,
		can_enter: Callable,
		terrain_at: Callable = Callable()
) -> bool:
	var tick_f := float(tick)
	var next_move_tick := float(state.get("next_move_tick", 1.0))
	var effective_move := reverse_move(move) if is_curse_active(state, tick, "reverse") else move
	var delta := direction_vector(effective_move)
	if delta == Vector2i.ZERO:
		# Idle ticks expire old cooldowns without shortening a future one.
		state["next_move_tick"] = maxf(next_move_tick, tick_f + 1.0)
		return false
	state["facing"] = effective_move
	if tick_f < next_move_tick:
		return false
	var origin: Vector2i = state.get("tile", Vector2i.ZERO)
	var terrain := str(terrain_at.call(origin)) if terrain_at.is_valid() else "."
	var cursed_slow := is_curse_active(state, tick, "slow")
	var interval := float(ticks_per_step(move_interval, int(state.get("speed", 0)), terrain, cursed_slow))
	if state.get("is_ghost", false):
		# Keep the fractional part when a held direction reaches its next step.
		var step_at := next_move_tick if tick_f - next_move_tick < 1.0 else tick_f
		state["next_move_tick"] = step_at + interval / GHOST_MOVEMENT_FACTOR
	else:
		state["next_move_tick"] = tick_f + interval
	var target := origin + delta
	if can_enter.is_valid() and can_enter.call(target):
		state["tile"] = target
		return true
	return false
