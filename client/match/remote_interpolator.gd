extends RefCounted
## Draws everyone except you a little behind the server, from buffered snapshots, so uneven arrival over Wi-Fi does
## not make them stop and lurch.
##
## Each step the server makes at tick K becomes a slide from the old tile to the new one between K and K plus the
## step's length in ticks. Players are drawn at the render tick: ServerClock's estimate minus a buffer a little longer
## than the recent jitter, so the snapshot with a step has nearly always arrived before the slide is due. Turns on
## the spot wait for the render tick too. Spawns, knockouts, ghost mode changes and jumps of more than one tile are
## not buffered: push_snapshot() returns them so match.gd puts the player there at once.

const MovementSim = preload("res://match/movement_sim.gd")
const ServerClock = preload("res://match/server_clock.gd")
const GridFollower = preload("res://match/grid_follower.gd")

## Buffer limits, in ticks. The buffer is the measured jitter plus BUFFER_MARGIN.
const MIN_BUFFER := 0.6
const MAX_BUFFER := 4.0
const BUFFER_MARGIN := 0.3
## How fast the buffer in use follows a new measurement, in ticks per second. Slow enough that the render tick never
## runs backwards.
const BUFFER_SLEW := 2.0
## Slides and turns kept after they end, in ticks.
const HISTORY_TICKS := 8.0

var _clock: ServerClock
var _tick_rate_hz := MovementSim.DEFAULT_TICK_RATE_HZ
var _move_interval := float(MovementSim.DEFAULT_TICK_RATE_HZ) / MovementSim.DEFAULT_MOVEMENT_SPEED
var _buffer := 1.0
var _buffer_target := 1.0
var _buffer_at_ms := -1.0
var _render_tick := 0.0

## player_id -> {tile: Vector2i (latest), knocked_out, is_ghost, step_ticks: float,
## slides: Array[{start, end, from: Vector2i, to: Vector2i}], turns: Array[{tick, facing}], facing (shown)}
var _players: Dictionary[int, Dictionary] = {}


func reset(tick_rate_hz: int, movement_speed: float, clock: ServerClock) -> void:
	_clock = clock
	_tick_rate_hz = maxi(1, tick_rate_hz)
	var speed := movement_speed if is_finite(movement_speed) and movement_speed > 0.0 else MovementSim.DEFAULT_MOVEMENT_SPEED
	_move_interval = float(_tick_rate_hz) / speed
	_buffer = 1.0
	_buffer_target = 1.0
	_buffer_at_ms = -1.0
	_render_tick = 0.0
	_players.clear()


func get_buffer_ticks() -> float:
	return _buffer


func remove_player(player_id: int) -> void:
	_players.erase(player_id)


## Takes the other players from a snapshot. Returns player_id -> {tile, facing} for each player to put on their tile
## at once. ghost_states is the snapshot's ghostStates.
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
		var step_ticks := MovementSim.step_interval_ticks(_move_interval, speed, is_ghost)

		var known: Variant = _players.get(player_id)
		var offset := Vector2i.ZERO if known == null else tile - Vector2i(known.tile)
		if state.has("motion"):
			var point := {"tick": tick, "position": MovementSim.motion_position(tile, state.motion), "facing": facing}
			var reset_path: bool = known == null or not known.has("points") \
				or bool(known.knocked_out) != knocked_out or bool(known.is_ghost) != is_ghost \
				or absi(offset.x) + absi(offset.y) > 1
			if reset_path:
				_players[player_id] = {"tile": tile, "knocked_out": knocked_out, "is_ghost": is_ghost,
					"step_ticks": step_ticks, "points": [point]}
				placed[player_id] = {"tile": tile, "facing": facing}
			else:
				var points: Array = known.points
				if int(points.back().tick) == tick:
					points[points.size() - 1] = point
				else:
					points.append(point)
				while points.size() > 2 and int(points[1].tick) < tick - HISTORY_TICKS:
					points.pop_front()
				known.tile = tile
				known.step_ticks = step_ticks
			continue
		if known == null or known.has("points") or bool(known.knocked_out) != knocked_out or bool(known.is_ghost) != is_ghost \
				or (knocked_out and not is_ghost) or absi(offset.x) + absi(offset.y) > 1:
			if known == null or known.has("points") or tile != Vector2i(known.tile) or bool(known.knocked_out) != knocked_out \
					or bool(known.is_ghost) != is_ghost:
				placed[player_id] = {"tile": tile, "facing": facing}
			_players[player_id] = {"tile": tile, "knocked_out": knocked_out, "is_ghost": is_ghost,
				"step_ticks": step_ticks, "slides": [], "turns": [], "facing": facing}
			continue

		var player: Dictionary = known
		if tile != Vector2i(player.tile):
			var slides: Array = player.slides
			if not slides.is_empty() and float(slides.back().end) > float(tick):
				# The server stepped again sooner than the last slide assumed: finish that one by now.
				slides.back().end = maxf(float(tick), float(slides.back().start))
			# The step length in force when the server stepped: the speed before this snapshot.
			slides.append({"start": float(tick), "end": float(tick) + float(player.step_ticks),
				"from": Vector2i(player.tile), "to": tile})
			player.tile = tile
		var turns: Array = player.turns
		var last_facing: String = turns.back().facing if not turns.is_empty() else str(player.facing)
		if facing != last_facing:
			turns.append({"tick": float(tick), "facing": facing})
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
	if player.has("points"):
		return _sample_motion(player, render)
	var slides: Array = player.slides
	var position := Vector2(player.tile)
	if not slides.is_empty():
		position = Vector2(slides[0].from)
		for slide: Dictionary in slides:
			if render < float(slide.start):
				break
			var length := float(slide.end) - float(slide.start)
			var t := 1.0 if length <= 0.0 else clampf((render - float(slide.start)) / length, 0.0, 1.0)
			position = Vector2(slide.from).lerp(Vector2(slide.to), t)
		while slides.size() > 1 and float(slides[0].end) < render - HISTORY_TICKS:
			slides.pop_front()
		if slides.size() == 1 and float(slides[0].end) < render - HISTORY_TICKS:
			slides.clear()
	var turns: Array = player.turns
	while not turns.is_empty() and float(turns[0].tick) <= render:
		player.facing = turns.pop_front().facing
	return {"position": position, "facing": str(player.facing), "speed": float(_tick_rate_hz) / float(player.step_ticks)}


func _sample_motion(player: Dictionary, render: float) -> Dictionary:
	var points: Array = player.points
	while points.size() > 1 and float(points[1].tick) <= render:
		points.pop_front()
	var previous: Dictionary = points[0]
	var position: Vector2 = previous.position
	var facing: String = previous.facing
	if points.size() > 1:
		var next: Dictionary = points[1]
		var fraction := clampf((render - float(previous.tick)) / (float(next.tick) - float(previous.tick)), 0.0, 1.0)
		var path := GridFollower.grid_path(position, next.position)
		var distance := 0.0
		var last := position
		for stop in path:
			distance += last.distance_to(stop)
			last = stop
		var budget := distance * fraction
		for stop in path:
			var leg := position.distance_to(stop)
			position = position.move_toward(stop, budget)
			if budget <= leg:
				break
			budget -= leg
	return {"position": position, "facing": facing, "speed": float(_tick_rate_hz) / float(player.step_ticks),
		"continuous": true}


## The tick players are drawn at: the clock minus the buffer, which follows the measured jitter slowly.
func _render_tick_at(now_ms: float) -> float:
	if now_ms > _buffer_at_ms:
		if _buffer_at_ms >= 0.0:
			_buffer = move_toward(_buffer, _buffer_target, (now_ms - _buffer_at_ms) / 1000.0 * BUFFER_SLEW)
		_buffer_at_ms = now_ms
		_render_tick = maxf(_render_tick, _clock.smooth_tick(now_ms) - _buffer)
	return _render_tick
