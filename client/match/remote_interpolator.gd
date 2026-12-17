extends RefCounted
## Draws everyone except you a little behind the server, from buffered snapshots, so uneven arrival over Wi-Fi does
## not make them stop and lurch.
##
## Each step the server makes at tick K becomes a slide from the old tile to the new one between K and K plus the
## step's length in ticks. Players are drawn at the render tick: ServerClock's estimate minus a buffer a little longer
## than the recent jitter, so the snapshot with a step has nearly always arrived before the slide is due. Turns on
## the spot wait for the render tick too. Spawns, knockouts, ghost mode changes and jumps of more than one tile are
## not buffered: push_snapshot() returns them so match.gd puts the player there at once.
##
## In a free movement match (set_free_movement(), #363) players have positions between tiles: each snapshot's px and
## py become a sample, and players are drawn between the samples on either side of the render tick. Walking smoothly
## through late snapshots is #364.

const GridFollower = preload("res://match/grid_follower.gd")
const MovementSim = preload("res://match/movement_sim.gd")
const ServerClock = preload("res://match/server_clock.gd")

## Buffer limits, in ticks. The buffer is the measured jitter plus BUFFER_MARGIN.
const MIN_BUFFER := 0.6
const MAX_BUFFER := 4.0
const BUFFER_MARGIN := 0.3
## How fast the buffer in use follows a new measurement, in ticks per second. Slow enough that the render tick never
## runs backwards.
const BUFFER_SLEW := 2.0
## Slides and turns kept after they end, in ticks.
const HISTORY_TICKS := 8.0
## Limit how far a player may need to walk back if a late snapshot reveals a stop.
const MAX_EXTRAPOLATE_TILES := 0.5
## Position units per tile in a free movement match (match_start.movement.unitsPerTile).
const FREE_UNITS_PER_TILE := 240

var _clock: ServerClock
var _tick_rate_hz := MovementSim.DEFAULT_TICK_RATE_HZ
var _move_interval := float(MovementSim.DEFAULT_TICK_RATE_HZ) / MovementSim.DEFAULT_MOVEMENT_SPEED
var _terrain_at: Callable = Callable()
var _can_enter: Callable = Callable()
var _buffer := 1.0
var _buffer_target := 1.0
var _buffer_at_ms := -1.0
var _render_tick := 0.0
var _free := false

## player_id -> {tile: Vector2i (latest), position: Vector2 (latest, in tiles), samples: Array[{tick, position}] (free
## movement only), knocked_out, is_ghost, speed: int, slow_until_tick: int, step_ticks: float,
## last_step_dir, last_step_end, last_seen_tick, bomb_pass, slides: Array[{start, end, from: Vector2i, to: Vector2i}],
## turns: Array[{tick, facing}], facing (shown)}
var _players: Dictionary[int, Dictionary] = {}


func reset(
	tick_rate_hz: int, movement_speed: float, clock: ServerClock,
	terrain_at: Callable = Callable(), can_enter: Callable = Callable()
) -> void:
	_clock = clock
	_tick_rate_hz = maxi(1, tick_rate_hz)
	var speed := movement_speed if is_finite(movement_speed) and movement_speed > 0.0 else MovementSim.DEFAULT_MOVEMENT_SPEED
	_move_interval = float(_tick_rate_hz) / speed
	_terrain_at = terrain_at
	_can_enter = can_enter
	_buffer = 1.0
	_buffer_target = 1.0
	_buffer_at_ms = -1.0
	_render_tick = 0.0
	_free = false
	_players.clear()


## Free movement (#363): players are drawn at their px and py. Call after reset().
func set_free_movement(enabled: bool) -> void:
	_free = enabled


func get_buffer_ticks() -> float:
	return _buffer


func remove_player(player_id: int) -> void:
	_players.erase(player_id)


## Takes the other players from a snapshot. Returns player_id -> {tile, facing, position (in tiles)} for each player
## to put on their tile, or at their position, at once. ghost_states is the snapshot's ghostStates.
func push_snapshot(tick: int, players: Array, local_player_id: int, ghost_states: Dictionary) -> Dictionary:
	var placed := {}
	var present: Dictionary[int, bool] = {}
	_buffer_target = clampf(_clock.jitter_ticks() + BUFFER_MARGIN, MIN_BUFFER, MAX_BUFFER)
	for raw_state: Variant in players:
		if not (raw_state is Dictionary):
			continue
		var state: Dictionary = raw_state
		var player_id := int(state.playerId)
		if player_id == local_player_id or present.has(player_id):
			continue
		present[player_id] = true
		var tile := Vector2i(int(state.x), int(state.y))
		var facing := str(state.facing)
		var knocked_out := int(state.get("hp", 3)) == 0 or state.has("knockout")
		var ghost_state: Variant = ghost_states.get(player_id, {})
		var is_ghost := ghost_state is Dictionary and str(ghost_state.get("mode", "")) == "ghost"
		var power_ups: Variant = state.get("powerUps", {})
		var speed := int(power_ups.get("speed", 0)) if power_ups is Dictionary else 0
		var bomb_pass := not knocked_out and not is_ghost and power_ups is Dictionary and bool(power_ups.get("bombPass", false))
		var curse: Variant = state.get("curse", {})
		var curse_type := str(curse.get("type", "")) if curse is Dictionary else ""
		var curse_remaining_ms := int(curse.get("remainingMs", 0)) if curse is Dictionary else 0
		var cursed_slow := curse_type == "slow" and curse_remaining_ms > 0 and not knocked_out and not is_ghost
		var slow_until_tick := tick + ceili(float(curse_remaining_ms) * float(_tick_rate_hz) / 1000.0) if cursed_slow else -1
		var step_ticks := MovementSim.step_interval_ticks(_move_interval, speed, is_ghost, _terrain_of(tile), cursed_slow)

		var position := Vector2(tile)
		if _free and state.has("px") and state.has("py"):
			position = Vector2(float(state.px), float(state.py)) / float(FREE_UNITS_PER_TILE)

		var known: Variant = _players.get(player_id)
		var offset := Vector2i.ZERO if known == null else tile - Vector2i(known.tile)
		var jumped := absi(offset.x) + absi(offset.y) > 1
		if _free and known != null:
			# Faster than one tile a tick is a jump: a ghost landing, or a long gap.
			var moved: Vector2 = position - Vector2(known.position)
			jumped = absf(moved.x) + absf(moved.y) > float(maxi(1, tick - int(known.last_seen_tick)))
		if known == null or bool(known.knocked_out) != knocked_out or bool(known.is_ghost) != is_ghost \
				or (knocked_out and not is_ghost) or jumped:
			if known == null or position != Vector2(known.position) or bool(known.knocked_out) != knocked_out \
					or bool(known.is_ghost) != is_ghost:
				placed[player_id] = {"tile": tile, "facing": facing, "position": position}
			_players[player_id] = {"tile": tile, "position": position, "knocked_out": knocked_out, "is_ghost": is_ghost,
				"speed": speed, "slow_until_tick": slow_until_tick, "step_ticks": step_ticks, "slides": [], "turns": [],
				"samples": [{"tick": float(tick), "position": position}], "facing": facing,
				"last_step_dir": Vector2i.ZERO, "last_step_end": -1.0, "last_seen_tick": tick, "bomb_pass": bomb_pass}
			continue

		var player: Dictionary = known
		player.last_seen_tick = tick
		player.bomb_pass = bomb_pass
		if _free:
			var samples: Array = player.samples
			if not samples.is_empty() and is_equal_approx(float(samples.back().tick), float(tick)):
				samples[-1].position = position
			else:
				samples.append({"tick": float(tick), "position": position})
			# Players standing still are not sampled every frame: drop what the render tick has passed here too.
			while samples.size() > 1 and (float(samples[1].tick) <= _render_tick or samples.size() > 64):
				samples.pop_front()
			player.tile = tile
			player.position = position
		elif tile != Vector2i(player.tile):
			var slides: Array = player.slides
			if not slides.is_empty() and float(slides.back().end) > float(tick):
				# The server stepped again sooner than the last slide assumed: finish that one by now.
				slides.back().end = maxf(float(tick), float(slides.back().start))
			# The step length in force when the server stepped: the speed and terrain before this snapshot,
			# applying the Slow curse only while its expiry tick is strictly after the step tick (#322).
			var was_slow := int(player.slow_until_tick) > tick
			var slide_ticks := MovementSim.step_interval_ticks(
				_move_interval, int(player.speed), is_ghost, _terrain_of(Vector2i(player.tile)), was_slow
			)
			slides.append({"start": float(tick), "end": float(tick) + slide_ticks,
				"duration": slide_ticks, "from": Vector2i(player.tile), "to": tile})
			player.tile = tile
			player.position = position
			player.last_step_dir = offset
			player.last_step_end = float(tick) + slide_ticks
		elif player.last_step_dir != Vector2i.ZERO:
			# Repeated tiles are normal during cooldown. A turn or a missed step confirms a stop.
			if float(tick) >= float(player.last_step_end) or MovementSim.direction_vector(facing) != player.last_step_dir:
				player.last_step_dir = Vector2i.ZERO
		var turns: Array = player.turns
		var last_facing: String = turns.back().facing if not turns.is_empty() else str(player.facing)
		if facing != last_facing:
			turns.append({"tick": float(tick), "facing": facing})
		player.speed = speed
		player.slow_until_tick = slow_until_tick
		player.step_ticks = step_ticks
	for player_id: int in _players.keys():
		if not present.has(player_id):
			_players.erase(player_id)
	return placed


## Where to draw a player at now_ms: {position: Vector2 in tiles, facing: String, speed: float, their walking speed in
## tiles a second}, or {} for a player not in the last snapshot.
func sample(player_id: int, now_ms: float) -> Dictionary:
	var player: Variant = _players.get(player_id)
	if player == null:
		return {}
	var render := _render_tick_at(now_ms)
	if _free:
		return _sample_free(player, render)
	var slides: Array = player.slides
	var position := Vector2(player.tile)
	var step_ticks := float(player.step_ticks)
	if not slides.is_empty():
		position = Vector2(slides[0].from)
		for slide: Dictionary in slides:
			if render < float(slide.start):
				break
			var length := float(slide.end) - float(slide.start)
			var t := 1.0 if length <= 0.0 else clampf((render - float(slide.start)) / length, 0.0, 1.0)
			position = Vector2(slide.from).lerp(Vector2(slide.to), t)
			if render <= float(slide.end):
				step_ticks = minf(step_ticks, float(slide.get("duration", step_ticks)))
		while slides.size() > 1 and float(slides[0].end) < render - HISTORY_TICKS:
			slides.pop_front()
		if slides.size() == 1 and float(slides[0].end) < render - HISTORY_TICKS:
			slides.clear()
	# Keep the prediction separate from slide history so an arriving step replaces it at the same render tick.
	var dir: Vector2i = player.last_step_dir
	if dir != Vector2i.ZERO and not bool(player.knocked_out) and not bool(player.is_ghost):
		var end_tick := float(player.last_step_end)
		if render > end_tick and int(player.last_seen_tick) < ceili(end_tick):
			var next_tile := Vector2i(player.tile) + dir
			if _may_enter(next_tile, player.bomb_pass):
				position += Vector2(dir) * clampf((render - end_tick) / maxf(step_ticks, 0.001), 0.0, MAX_EXTRAPOLATE_TILES)
	var turns: Array = player.turns
	while not turns.is_empty() and float(turns[0].tick) <= render:
		player.facing = turns.pop_front().facing
	return {"position": position, "facing": str(player.facing), "speed": float(_tick_rate_hz) / step_ticks}


## Free movement: between the samples on either side of the render tick, or at the last one until the next arrives.
func _sample_free(player: Dictionary, render: float) -> Dictionary:
	var samples: Array = player.samples
	while samples.size() > 1 and float(samples[1].tick) <= render:
		samples.pop_front()
	var position: Vector2 = player.position
	if not samples.is_empty():
		position = samples[0].position
		if samples.size() > 1 and render > float(samples[0].tick):
			var t := (render - float(samples[0].tick)) / (float(samples[1].tick) - float(samples[0].tick))
			position = _lerp_lane_path(Vector2(samples[0].position), Vector2(samples[1].position), clampf(t, 0.0, 1.0))
	var turns: Array = player.turns
	while not turns.is_empty() and float(turns[0].tick) <= render:
		player.facing = turns.pop_front().facing
	return {"position": position, "facing": str(player.facing), "speed": float(_tick_rate_hz) / float(player.step_ticks)}


## Interpolates along the tile-lane path from a to b by fraction t in [0, 1], so a remote player turning a corner
## between snapshots stays on tile lanes and never cuts across wall corners or reverses GridFollower.
static func _lerp_lane_path(a: Vector2, b: Vector2, t: float) -> Vector2:
	if t <= 0.0 or a.is_equal_approx(b):
		return a
	if t >= 1.0:
		return b
	var path := GridFollower.grid_path(a, b)
	var total := 0.0
	var prev := a
	for point in path:
		total += absf(point.x - prev.x) + absf(point.y - prev.y)
		prev = point
	if total <= 0.0001:
		return b
	var remaining := total * t
	prev = a
	for point in path:
		var seg := absf(point.x - prev.x) + absf(point.y - prev.y)
		if remaining <= seg or seg <= 0.0001:
			var seg_t := 0.0 if seg <= 0.0001 else remaining / seg
			return prev.lerp(point, seg_t)
		remaining -= seg
		prev = point
	return b


## The newest position the snapshots gave a player, in tiles, or null for a player not in the last snapshot.
func latest_position(player_id: int) -> Variant:
	var player: Variant = _players.get(player_id)
	return null if player == null else Vector2(player.position)


func _may_enter(tile: Vector2i, bomb_pass: bool) -> bool:
	if not _can_enter.is_valid():
		return true
	if _can_enter.get_argument_count() == 1:
		return bool(_can_enter.call(tile))
	return bool(_can_enter.call(tile, bomb_pass))


func _terrain_of(tile: Vector2i) -> String:
	return str(_terrain_at.call(tile)) if _terrain_at.is_valid() else "."


## The tick players are drawn at: the clock minus the buffer, which follows the measured jitter slowly.
func _render_tick_at(now_ms: float) -> float:
	if now_ms > _buffer_at_ms:
		if _buffer_at_ms >= 0.0:
			_buffer = move_toward(_buffer, _buffer_target, (now_ms - _buffer_at_ms) / 1000.0 * BUFFER_SLEW)
		_buffer_at_ms = now_ms
		_render_tick = maxf(_render_tick, _clock.smooth_tick(now_ms) - _buffer)
	return _render_tick
