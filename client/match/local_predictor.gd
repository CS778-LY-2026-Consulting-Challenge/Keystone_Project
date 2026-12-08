extends RefCounted
## Predicts your own player's movement, so a key press moves you on the next frame, and corrects the prediction from
## each snapshot.
##
## - Each input you send is filed under the server tick it should reach the server in time for: the tick after
##   ServerClock's estimate plus the lead, the round trip measured from when the server used earlier inputs.
## - Each snapshot gives the server's state at its tick and the last input it used (ackSeq). The predictor keeps that
##   state, works out the server's movement cooldown from when it last stepped or bumped into something, and drops
##   the inputs the server has used.
## - update() replays the inputs the server has not used yet on top of that state with movement_sim.gd, the
##   server's own rules, up to the present tick. The result is where you are now and when each step started, so
##   steps slide from tile to tile in time with the server. When a snapshot shows something the client could not know,
##   such as a bomb placed in your way, the replay starts from the server's state and the prediction changes with it.
##   grid_follower.gd then walks the drawn player there.

const MovementSim = preload("res://match/movement_sim.gd")
const ServerClock = preload("res://match/server_clock.gd")

## The furthest the prediction runs past the last snapshot (2 s at 20 Hz), for when snapshots stop coming.
const MAX_PREDICT_TICKS := 40
## Lead used until inputs have been measured, in ticks.
const DEFAULT_LEAD := 0.5
const MAX_LEAD := 10.0
## Inputs whose use is remembered to measure the lead.
const LEAD_SAMPLES := 12
## How fast the lead in use follows a new measurement, in ticks per second.
const LEAD_SLEW := 1.0
## An input the server has not used this many ticks after it was first due is taken as lost.
const LOST_INPUT_TICKS := 40
## A step the server makes up to this many ticks from where it was predicted is the same step, so it keeps sliding.
const SAME_STEP_TICKS := 2

var _clock: ServerClock
var _tick_rate_hz := MovementSim.DEFAULT_TICK_RATE_HZ
var _move_interval := float(MovementSim.DEFAULT_TICK_RATE_HZ) / MovementSim.DEFAULT_MOVEMENT_SPEED
var _can_control := true

## The server's state at _auth_tick, with the cooldown it is in.
var _auth_tick := -1
var _auth := {}
var _knocked_out := false
## The server's last step: {tick, from, to, duration}, drawn sliding until it ends.
var _auth_step := {}
## The direction the server is holding: the move of the last input it used.
var _acked_move := "none"
var _last_ack := 0
var _last_seq := 0
## Inputs sent but not used yet, oldest first: {seq, move, tick (when it should be used, moved on while it is late),
## due (the tick it was first due, -1 until the first snapshot), sent (clock tick when sent)}.
var _pending: Array[Dictionary] = []

var _lead_samples: Array[float] = []
var _lead := DEFAULT_LEAD
var _lead_shown := DEFAULT_LEAD
var _lead_at_ms := -1.0
var _present := 0.0
## The last tick replayed: the present tick, or the tick of a new direction pressed just now.
var _until := 0

## From the last update(): the predicted steps after _auth_tick, the tile you are on and your facing.
var _steps: Array[Dictionary] = []
var _tile := Vector2i.ZERO
var _facing := "down"
## The slide drawn for each recent step, so it keeps sliding when a snapshot moves its tick a little:
## Vector4i(from, to) -> {tick, start, end}.
var _slides: Dictionary[Vector4i, Dictionary] = {}


func reset(tick_rate_hz: int, movement_speed: float, clock: ServerClock) -> void:
	_clock = clock
	_tick_rate_hz = maxi(1, tick_rate_hz)
	var speed := movement_speed if is_finite(movement_speed) and movement_speed > 0.0 else MovementSim.DEFAULT_MOVEMENT_SPEED
	_move_interval = float(_tick_rate_hz) / speed
	_can_control = true
	_auth_tick = -1
	_auth = {}
	_knocked_out = false
	_auth_step = {}
	_acked_move = "none"
	_last_ack = 0
	_last_seq = 0
	_pending.clear()
	_lead_samples.clear()
	_lead = DEFAULT_LEAD
	_lead_shown = DEFAULT_LEAD
	_lead_at_ms = -1.0
	_present = 0.0
	_until = 0
	_steps.clear()
	_tile = Vector2i.ZERO
	_facing = "down"
	_slides.clear()


## Off while you cannot move: knocked out and not a ghost, or the match is over. You are then drawn where the
## server has you.
func set_can_control(enabled: bool) -> void:
	_can_control = enabled


func get_predicted_tile() -> Vector2i:
	return _tile


func get_lead_ticks() -> float:
	return _lead


func get_pending_count() -> int:
	return _pending.size()


## The server will not use the inputs sent so far and has stopped holding a direction: the connection closed, or the
## match resumed on a new one (Connection.match_input_suspended).
func suspend_input() -> void:
	_pending.clear()
	_acked_move = "none"


## Records an input sent to the server with sequence number seq. seq 0 means it was not sent, so the server will not
## use it, and it is ignored.
func on_input(move: String, seq: int, now_ms: float) -> void:
	if seq <= 0:
		return
	if seq <= _last_seq:
		# A new connection numbers its inputs from 1 again. The old connection's inputs will never be used, and the
		# server forgot the direction it held when it closed.
		_pending.clear()
		_last_ack = 0
		_acked_move = "none"
	_last_seq = seq
	var previous_move: String = _pending.back().move if not _pending.is_empty() else _acked_move
	if _auth_tick < 0:
		# Sent before the first snapshot, as the held keys are when a match starts: used from the first tick on.
		_pending.append({"seq": seq, "move": move, "tick": 0, "due": -1, "sent": NAN})
		return
	var tick := floori(_present_tick(now_ms)) + 1
	tick = maxi(tick, _auth_tick + 1)
	if not _pending.is_empty():
		tick = maxi(tick, int(_pending.back().tick))
	_pending.append({"seq": seq, "move": move, "tick": tick, "due": tick, "sent": _clock.smooth_tick(now_ms)})
	if _pending.size() > 64:
		_pending.remove_at(0)
	if move != previous_move:
		# A new direction shows at once, before the clock reaches the tick it is filed under.
		_until = maxi(_until, tick)


## Takes the server's view of your player from a snapshot. Returns true when the drawn player should be put on the
## server's tile at once: the first snapshot, a knockout, a switch to or from ghost mode, or a jump of more than a
## step.
func on_snapshot(
		tick: int,
		ack_seq: int,
		tile: Vector2i,
		facing: String,
		speed: int,
		is_ghost: bool,
		knocked_out: bool,
		now_ms: float,
		motion := -1
) -> bool:
	if _auth_tick < 0:
		_auth_tick = tick
		_auth = {"tile": tile, "facing": facing, "next_move_tick": float(tick + 1), "speed": speed, "is_ghost": is_ghost}
		if motion >= 0:
			_auth["motion"] = motion
		_knocked_out = knocked_out
		_last_ack = ack_seq
		_tile = tile
		_facing = facing
		_until = tick
		_use_inputs(tick, ack_seq)
		for input in _pending:
			input.due = tick + 1
		return true
	if tick < _auth_tick:
		return false
	var mode_changed := is_ghost != bool(_auth.is_ghost) or knocked_out != _knocked_out
	if motion >= 0:
		# The full segment arrives with every position, so replays need no inferred cooldown.
		if ack_seq < _last_ack:
			suspend_input()
		_last_ack = ack_seq
		_use_inputs(tick, ack_seq)
		var displacement: Vector2i = tile - Vector2i(_auth.tile)
		_auth = {"tile": tile, "facing": facing, "speed": speed, "is_ghost": is_ghost, "motion": motion}
		_auth_tick = tick
		_knocked_out = knocked_out
		if mode_changed:
			_acked_move = "none"
		return mode_changed or absi(displacement.x) + absi(displacement.y) > 1
	if tick == _auth_tick:
		# The same tick again, for example with new ghost states: take its state without running the tick twice.
		_auth.tile = tile
		_auth.facing = facing
		_auth.is_ghost = is_ghost
		_knocked_out = knocked_out
		if mode_changed:
			# The server used the inputs it had when the mode changed, as in a new tick.
			if ack_seq > _last_ack:
				_last_ack = ack_seq
				_use_inputs(tick, ack_seq)
			_restart(tick, tile)
		return mode_changed

	if ack_seq < _last_ack:
		# A new connection: the server holds no direction for it until it gets an input.
		_pending.clear()
		_acked_move = "none"
	_last_ack = ack_seq
	_use_inputs(tick, ack_seq)

	var previous: Vector2i = _auth.tile
	var place := false
	if mode_changed:
		_restart(tick, tile)
		place = true
	elif not (knocked_out and not is_ghost):
		# Run the server's tick with the direction it held, knowing where it ended up, to follow its cooldown.
		var landed := func(target: Vector2i) -> bool:
			return target == tile
		MovementSim.simulate_tick(_auth, _acked_move, tick, _move_interval, landed)
		var offset := tile - previous
		if _auth.tile != tile:
			# The server stepped when this model of its cooldown did not expect it, or jumped: start again from here.
			_auth.tile = tile
			_auth.next_move_tick = float(tick) + MovementSim.step_interval_ticks(_move_interval, int(_auth.speed), is_ghost)
			place = absi(offset.x) + absi(offset.y) > 1
		if tile != previous and absi(offset.x) + absi(offset.y) == 1:
			_auth_step = {"tick": tick, "from": previous, "to": tile,
				"duration": MovementSim.step_interval_ticks(_move_interval, int(_auth.speed), is_ghost)}
			# The server only steps the way it holds. If that is not the direction this side thinks it holds, an
			# input went missing here: follow the server. Only from the snapshot right after the last one, as a step
			# in a missed tick says nothing about the direction held now.
			if tick == _auth_tick + 1:
				for direction in ["up", "down", "left", "right"]:
					if MovementSim.direction_vector(direction) == offset:
						_acked_move = direction
	else:
		place = tile != previous
		_auth.tile = tile
	_auth.facing = facing
	_auth.speed = speed
	_auth.is_ghost = is_ghost
	_auth_tick = tick
	_knocked_out = knocked_out
	if place:
		_auth_step = {}

	# Inputs the server should have used by now but has not are late: they will be used next tick at the earliest.
	# A new direction already drawn stays drawn.
	var kept: Array[Dictionary] = []
	var move := _acked_move
	_until = maxi(_until, tick)
	for input in _pending:
		if tick - int(input.due) > LOST_INPUT_TICKS:
			continue
		input.tick = maxi(int(input.tick), tick + 1)
		if str(input.move) != move:
			_until = maxi(_until, int(input.tick))
			move = str(input.move)
		kept.append(input)
	_pending = kept
	for key: Vector4i in _slides.keys():
		if int(_slides[key].tick) < tick - 20:
			_slides.erase(key)
	return place


## Replays the inputs the server has not used yet up to now_ms. Returns {position: Vector2 in tiles, where to draw
## you, tile: Vector2i, the tile you are on or stepping onto, facing: String, speed: float, your walking speed in
## tiles a second}. can_enter(tile) says whether a tile is open: floor, with no bomb.
func update(now_ms: float, can_enter: Callable) -> Dictionary:
	if _auth_tick < 0:
		return {"position": Vector2.ZERO, "tile": Vector2i.ZERO, "facing": "down", "speed": 0.0}
	var present := _present_tick(now_ms)
	var state := _auth.duplicate()
	if state.has("motion"):
		return _update_motion(state, present, can_enter)
	_steps.clear()
	if _can_control and not (_knocked_out and not bool(_auth.is_ghost)):
		# Up to the present tick, or further if a new direction was pressed: once drawn, a step stays drawn.
		_until = maxi(_until, floori(present))
		var until := mini(_until, _auth_tick + MAX_PREDICT_TICKS)
		var move := _acked_move
		var next_input := 0
		for tick in range(_auth_tick + 1, until + 1):
			while next_input < _pending.size() and int(_pending[next_input].tick) <= tick:
				move = str(_pending[next_input].move)
				next_input += 1
			var from: Vector2i = state.tile
			if MovementSim.simulate_tick(state, move, tick, _move_interval, can_enter):
				_steps.append({"tick": tick, "from": from, "to": state.tile,
					"duration": MovementSim.step_interval_ticks(_move_interval, int(state.speed), bool(state.is_ghost))})
	_tile = state.tile
	_facing = state.facing
	var step_ticks := MovementSim.step_interval_ticks(_move_interval, int(_auth.speed), bool(_auth.is_ghost))
	return {
		"position": _position_at(present),
		"tile": _tile,
		"facing": _facing,
		"speed": float(_tick_rate_hz) / step_ticks,
	}


func _update_motion(state: Dictionary, present: float, can_enter: Callable) -> Dictionary:
	var interval := MovementSim.step_interval_ticks(_move_interval, state.speed, state.is_ghost)
	var move := "none"
	if _can_control and not (_knocked_out and not state.is_ghost):
		var until := mini(floori(present), _auth_tick + MAX_PREDICT_TICKS)
		move = _acked_move
		var input := 0
		while not _pending.is_empty() and _auth_tick - int(_pending[0].due) > LOST_INPUT_TICKS:
			_pending.pop_front()
		for tick in range(_auth_tick + 1, until + 2):
			while input < _pending.size() and int(_pending[input].tick) <= tick:
				move = str(_pending[input].move)
				input += 1
			var fraction := 1.0 if tick <= until else clampf(present - until, 0.0, 1.0)
			if tick <= _auth_tick + MAX_PREDICT_TICKS:
				MovementSim.advance_motion(state, move, _move_interval, can_enter, fraction)
	_tile = state.tile
	_facing = state.facing
	return {"position": MovementSim.motion_position(_tile, state.motion), "tile": _tile,
		"facing": _facing, "speed": float(_tick_rate_hz) / interval, "continuous": true, "settled": move == "none"}


## Where you are drawn at the present tick: sliding along the step under way, or standing on its tile.
func _position_at(present: float) -> Vector2:
	var steps: Array[Dictionary] = []
	if not _auth_step.is_empty():
		steps.append(_auth_step)
	steps.append_array(_steps)
	if steps.is_empty():
		return Vector2(_auth.tile)
	var slides: Array[Dictionary] = []
	for step in steps:
		slides.append(_slide_of(step, present))
	var position := Vector2(steps[0].from)
	for i in steps.size():
		var slide := slides[i]
		if present < float(slide.start):
			break
		var end := float(steps[i].tick) + float(steps[i].duration)
		if i + 1 < steps.size():
			end = minf(end, float(slides[i + 1].start))
		end = maxf(end, float(slide.start))
		var old_end := float(slide.end)
		if old_end > float(slide.start) and present < old_end and not is_equal_approx(end, old_end) and end > present:
			# The step now ends at another time, as the server stepped a tick later than predicted: keep where it is
			# drawn and slide the rest of the way in the new time, instead of jumping back or forward.
			var done := (present - float(slide.start)) / (old_end - float(slide.start))
			slide.start = (present - done * end) / (1.0 - done)
		slide.end = end
		var t := 1.0 if end <= float(slide.start) else clampf((present - float(slide.start)) / (end - float(slide.start)), 0.0, 1.0)
		position = Vector2(steps[i].from).lerp(Vector2(steps[i].to), t)
	return position


## The slide drawn for a step, {tick, start, end}, kept from frame to frame. A step starts sliding when it is first
## drawn, so a key press slides at once, but no earlier than its tick minus one and no later than its tick. A held
## direction's next step is first drawn on the frame after its tick, so without the second limit the player would
## stand on each tile centre for part of a frame. A step the server makes up to SAME_STEP_TICKS from where it was
## predicted keeps its slide.
func _slide_of(step: Dictionary, present: float) -> Dictionary:
	var from: Vector2i = step.from
	var to: Vector2i = step.to
	var key := Vector4i(from.x, from.y, to.x, to.y)
	var tick := int(step.tick)
	var slide: Variant = _slides.get(key)
	if slide == null or absi(int(slide.tick) - tick) > SAME_STEP_TICKS:
		slide = {"tick": tick, "start": clampf(present, float(tick) - 1.0, float(tick)), "end": -1.0}
		_slides[key] = slide
	slide.tick = tick
	return slide


## The tick an input sent now would be used in, as a fraction: the clock plus the lead. It never goes backwards, nor
## before the last snapshot.
func _present_tick(now_ms: float) -> float:
	if _lead_at_ms >= 0.0 and now_ms > _lead_at_ms:
		_lead_shown = move_toward(_lead_shown, _lead, (now_ms - _lead_at_ms) / 1000.0 * LEAD_SLEW)
	_lead_at_ms = maxf(_lead_at_ms, now_ms)
	_present = maxf(_present, maxf(_clock.smooth_tick(now_ms) + _lead_shown, float(_auth_tick)))
	return _present


## Drops the inputs the server has used, up to ack_seq, and measures the lead from them.
func _use_inputs(tick: int, ack_seq: int) -> void:
	while not _pending.is_empty() and int(_pending[0].seq) <= ack_seq:
		var used: Dictionary = _pending.pop_front()
		_acked_move = str(used.move)
		if not is_nan(float(used.sent)):
			_lead_samples.append(float(tick) - float(used.sent))
			if _lead_samples.size() > LEAD_SAMPLES:
				_lead_samples.remove_at(0)
			_update_lead()


## The server uses an input in the first tick after it arrives, so (tick used - clock tick when sent) is the lead plus
## a random part between 0 and 1 tick. The median minus half a tick estimates the lead, and ignores a few inputs
## held up by the network.
func _update_lead() -> void:
	var sorted: Array[float] = _lead_samples.duplicate()
	sorted.sort()
	var middle := sorted.size() / 2
	var median: float = sorted[middle] if sorted.size() % 2 == 1 else (sorted[middle - 1] + sorted[middle]) / 2.0
	_lead = clampf(median - 0.5, 0.0, MAX_LEAD)


## A knockout or a switch to or from ghost mode: the server puts you on its tile, free to move from the next tick, and
## drops the direction you held (setGhostMode() in server/src/game.js), so you stand until your next input arrives.
func _restart(tick: int, tile: Vector2i) -> void:
	_auth.tile = tile
	_auth.next_move_tick = float(tick + 1)
	_auth_step = {}
	_acked_move = "none"
	_slides.clear()
