extends RefCounted
## The server's movement rules, for predicting your own player (local_predictor.gd) and timing everyone's slides.
## Mirrors server/src/game.js (ticksPerStep and movePlayer) tick for tick. Grid movement lives only here, so a later
## change to free movement replaces this file and keeps the prediction around it.

const DEFAULT_TICK_RATE_HZ := 20
const DEFAULT_MOVEMENT_SPEED := 5.0
const GHOST_MOVEMENT_FACTOR := 0.8
const MOVE_UNITS := 600
const HALF_TILE := 300
const MOTION_DIRECTIONS := ["up", "down", "left", "right"]
const MOTION_AXES := [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]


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


## The occupied tile is always integral. Motion encodes progress from the original centre
## and the direction of the segment, even if the player is currently reversing along it.
static func motion_position(tile: Vector2i, motion: int) -> Vector2:
	@warning_ignore("integer_division")
	var progress := motion / 4
	var fraction := float(progress) / MOVE_UNITS
	var offset := fraction - 1.0 if progress >= HALF_TILE else fraction
	return Vector2(tile) + Vector2(MOTION_AXES[motion % 4]) * offset


static func valid_motion(motion: int, tile: Vector2i, map_size: Vector2i) -> bool:
	if motion == 0:
		return true
	if motion < 4 or motion >= MOVE_UNITS * 4:
		return false
	var delta: Vector2i = MOTION_AXES[motion % 4]
	var neighbour := tile - delta if motion >= HALF_TILE * 4 else tile + delta
	return Rect2i(Vector2i.ZERO, map_size).has_point(neighbour)


## Advance the same centre-to-centre segment as server/src/smooth-movement.js.
## A partial tick is used only to draw between predicted ticks.
static func advance_motion(state: Dictionary, move: String, move_interval: float, can_enter: Callable, fraction := 1.0) -> void:
	var desired := MOTION_DIRECTIONS.find(move)
	if desired < 0:
		state.motion = 0
		return
	var interval := step_interval_ticks(move_interval, int(state.speed), bool(state.is_ghost))
	var units := roundi(roundf(MOVE_UNITS / interval) * fraction)
	while units > 0:
		var motion := int(state.motion)
		@warning_ignore("integer_division")
		var progress := motion / 4
		var direction := motion % 4 if progress > 0 else desired
		var delta: Vector2i = MOTION_AXES[direction]
		var forward := progress == 0 or desired != (direction ^ 1)
		var origin: Vector2i = state.tile - delta if progress >= HALF_TILE else state.tile
		var target := origin + delta if forward else origin
		state.facing = MOTION_DIRECTIONS[direction if forward else (direction ^ 1)]
		if target != state.tile and (not can_enter.is_valid() or not can_enter.call(target)):
			state.motion = 0
			break
		var step := mini(units, MOVE_UNITS - progress if forward else progress)
		var next := progress + (step if forward else -step)
		var passed_half := next > HALF_TILE or (next == HALF_TILE and forward)
		state.tile = origin + delta if passed_half else origin
		var segment_direction := (direction ^ 1) if next == HALF_TILE and not forward else direction
		state.motion = 0 if next == 0 or next == MOVE_UNITS else next * 4 + segment_direction
		units -= step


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
