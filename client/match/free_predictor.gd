extends RefCounted
## Predicts your own player in a free movement match (#363), so a key press moves you on the next frame, and corrects
## the prediction from each snapshot without a jump. Grid matches use local_predictor.gd instead.
##
## - Each input is filed under the server tick it should be used in, sent as the input's `tick`: the tick after
##   ServerClock's estimate plus the lead. A change of keys while you are moving is filed one tick later, so the tick
##   being drawn ends where it was heading instead of being pulled back. So is a key pressed while standing in the
##   second half of a tick, so its first tick of movement is not squeezed into the rest of this one.
## - Each snapshot gives the server's position at its tick and the last input it used (ackSeq). The predictor keeps that
##   state, drops the inputs the server has used and replays the rest tick by tick with free_movement_sim.gd, the
##   server's own rules, on the client's map and bombs, up to the present tick.
## - You are drawn between the replayed positions of the ticks before and after the present, by the fraction of a tick
##   that has passed, so you move the same distance every frame at any frame rate. A key pressed while you stand still
##   is drawn as if pressed PRESS_HEAD_START ticks earlier, so the very next frame already shows you moving.
## - When a snapshot changes where the replay puts you, the difference becomes an offset that fades within about
##   100 ms, so you are pulled there smoothly. A difference of more than SNAP_UNITS, a knockout, a switch to or from
##   ghost mode or a resume puts you there at once.
## - Space shows your bomb at once, on the tile the replay puts you on at the press's tick. The first snapshot that has
##   used the press confirms it, or removes it if the server has no bomb there.

const FreeMovementSim = preload("res://match/free_movement_sim.gd")
const MovementSim = preload("res://match/movement_sim.gd")
const ServerClock = preload("res://match/server_clock.gd")

const UNITS_PER_TILE := 240
## The furthest the prediction runs past the last snapshot (2 s at 20 Hz), for when snapshots stop coming.
const MAX_PREDICT_TICKS := 40
## Lead used until inputs have been measured, in ticks.
const DEFAULT_LEAD := 0.5
const MAX_LEAD := 10.0
## Extra lead, in ticks, so an input that the network holds up a little still reaches the server in time.
const LEAD_MARGIN := 0.25
## Inputs whose use is remembered to measure the lead.
const LEAD_SAMPLES := 12
## Baseline sample matching DEFAULT_LEAD; two seeds stop a single early latency spike from pinning the lead.
const DEFAULT_LEAD_SAMPLE := DEFAULT_LEAD + 0.5 - LEAD_MARGIN
## Consecutive on-time filed inputs before nudging an elevated lead downward during active play.
const ON_TIME_DECAY_COUNT := 4
const LEAD_DECAY_STEP := 0.5
## How fast the lead in use follows a new measurement, in ticks per second.
const LEAD_SLEW := 1.0
## An input the server has not used this many ticks after it was first due is taken as lost.
const LOST_INPUT_TICKS := 40
## A key pressed while standing is drawn as if pressed this many ticks earlier (about a frame at 60 fps).
const PRESS_HEAD_START := 0.35
## A key pressed while standing later than this into a tick is filed a tick later.
const LATE_PRESS := 0.5
## A correction fades with this time constant, in ms...
const CORRECTION_TIME_MS := 40.0
## ...at up to this speed, in units per ms (10 tiles a second).
const MAX_CORRECTION_SPEED := 2.4
## A correction longer than this, in units (2 tiles), puts you there at once.
const SNAP_UNITS := 2 * UNITS_PER_TILE
const SLIDE_TICKS := 2

var _clock: ServerClock
var _tick_rate_hz := MovementSim.DEFAULT_TICK_RATE_HZ
var _move_interval := float(MovementSim.DEFAULT_TICK_RATE_HZ) / MovementSim.DEFAULT_MOVEMENT_SPEED
var _max_units_per_tick := 144
var _terrain_at: Callable = Callable()
## step_player()'s world and options. The world reads bombs through _bomb_at() at _replay_tick.
var _world := {}
var _options := {"budget": 0, "colliderRadius": 90, "nudgeReach": 90, "move2Fallback": true}
var _can_control := true

## The server's state at _auth_tick: px, py, facing, speed, ghost, knocked_out, bomb_pass, kick, curse_type,
## curse_until_tick, bombs (how many you can have out).
var _auth_tick := -1
var _auth := {}
## The keys the server holds: those of the last input it used.
var _acked_move := "none"
var _acked_move2 := "none"
var _last_ack := 0
var _last_seq := 0
## Inputs sent but not used yet, oldest first: {seq, move, move2, bomb (a press that should place a bomb), tick (when
## it should be used, moved on while it is late), filed (the tick sent with it, or -1), due (the tick first due),
## sent (clock tick when sent, NAN before the first snapshot)}.
var _pending: Array[Dictionary] = []

## The bombs in the last snapshot: cell -> {id, sliding, until (the last tick it blocks)}.
var _bombs: Dictionary[Vector2i, Dictionary] = {}
## bombId -> {cell, moved (the tick it last moved)}, to tell sliding bombs from resting ones.
var _bomb_tracks: Dictionary[int, Dictionary] = {}
## Your bombs the server confirmed and still has.
var _own_bomb_ids: Dictionary[int, bool] = {}
## seq -> bombId of predicted bombs that a snapshot confirmed since take_confirmed_bombs().
var _confirmed: Dictionary[int, int] = {}

## The last replay: your state at each tick from _auth_tick on, and the bombs it placed (seq -> {cell, tick}).
var _states: Array[Dictionary] = []
var _predicted: Dictionary[int, Dictionary] = {}
var _replayed_until := -1
var _replay_dirty := true
## Replay owns the cell map. Copy a snapshot bomb before changing its slide state.
var _replay_tick := 0
var _replay_bombs: Dictionary[Vector2i, Dictionary] = {}
var _slides: Array[Dictionary] = []
var _snapshot_players: Array = []
var _local_id := -1

var _lead_samples: Array[float] = []
var _on_time_streak := 0
var _lead := DEFAULT_LEAD
var _lead_shown := DEFAULT_LEAD
var _lead_at_ms := -1.0
var _present := 0.0
## A key pressed while standing: the tick it is filed under and the tick it is drawn from.
var _head_tick := -1
var _head_from := 0.0
## The correction still to fade, in units, and when it last faded.
var _offset := Vector2.ZERO
var _offset_at_ms := -1.0
## Set when the server stops using this connection's inputs: the next snapshot puts you where it says.
var _snap_next := false


## movement is match_start.movement. blocker_at(x, y) gives "edge", "wall", "hole" or "" for a tile, ignoring
## bombs. terrain_at(tile: Vector2i) gives the ground that sets your speed ("i", "m", "q", or "." for plain).
func reset(
		tick_rate_hz: int, movement_speed: float, movement: Dictionary, clock: ServerClock,
		blocker_at: Callable, terrain_at: Callable = Callable(), map_size := Vector2i.ZERO
) -> void:
	_clock = clock
	_tick_rate_hz = maxi(1, tick_rate_hz)
	var speed := movement_speed if is_finite(movement_speed) and movement_speed > 0.0 else MovementSim.DEFAULT_MOVEMENT_SPEED
	_move_interval = float(_tick_rate_hz) / speed
	_max_units_per_tick = int(movement.get("maxUnitsPerTick", 144))
	_options = {
		"budget": 0,
		"colliderRadius": int(movement.get("colliderRadius", FreeMovementSim.DEFAULT_COLLIDER_RADIUS)),
		"nudgeReach": int(movement.get("nudgeReach", FreeMovementSim.DEFAULT_NUDGE_REACH)),
		"move2Fallback": bool(movement.get("move2Fallback", true)),
	}
	_terrain_at = terrain_at
	_world = {"width": map_size.x, "height": map_size.y, "blocker_at": blocker_at, "bomb_at": _bomb_at}
	_can_control = true
	_auth_tick = -1
	_auth = {}
	_acked_move = "none"
	_acked_move2 = "none"
	_last_ack = 0
	_last_seq = 0
	_pending.clear()
	_bombs.clear()
	_replay_bombs.clear()
	_slides.clear()
	_snapshot_players = []
	_bomb_tracks.clear()
	_own_bomb_ids.clear()
	_confirmed.clear()
	_states.clear()
	_predicted.clear()
	_replayed_until = -1
	_replay_dirty = true
	_lead_samples = [DEFAULT_LEAD_SAMPLE, DEFAULT_LEAD_SAMPLE]
	_on_time_streak = 0
	_lead = DEFAULT_LEAD
	_lead_shown = DEFAULT_LEAD
	_lead_at_ms = -1.0
	_present = 0.0
	_head_tick = -1
	_offset = Vector2.ZERO
	_offset_at_ms = -1.0
	_snap_next = false


## Off while you cannot move: knocked out and not a ghost, or the match is over. You are then drawn where the server
## has you.
func set_can_control(enabled: bool) -> void:
	if enabled != _can_control:
		_can_control = enabled
		_replay_dirty = true


func get_lead_ticks() -> float:
	return _lead


func get_pending_count() -> int:
	return _pending.size()


## The correction still being faded out, in units.
func get_offset() -> Vector2:
	return _offset


## The server will not use the inputs sent so far and has stopped holding a direction: the connection closed, the tab
## was hidden, or the match resumed on a new connection (Connection.match_input_suspended).
func suspend_input() -> void:
	_pending.clear()
	_acked_move = "none"
	_acked_move2 = "none"
	_head_tick = -1
	_snap_next = true
	_replay_dirty = true


## The tick to send with an input of move and move2 at now_ms, or -1 to leave it out (before the first snapshot).
## A change of keys while you are drawn moving waits for the tick being drawn to end. One while standing goes in the
## next tick, or in the one after when the present is late in its tick, so the first step is not squeezed.
func file_tick(move: String, move2: String, now_ms: float) -> int:
	if _auth_tick < 0:
		return -1
	var present := _present_tick(now_ms)
	var tick := maxi(floori(present) + 1, _auth_tick + 1)
	var last: Dictionary = _pending.back() if not _pending.is_empty() else {"move": _acked_move, "move2": _acked_move2}
	if move != str(last.move) or move2 != str(last.move2):
		if _head_active(present):
			tick = maxi(tick + 1, _head_tick + 1)
		elif _moving_at(present) or present - floorf(present) > LATE_PRESS:
			tick += 1
	if not _pending.is_empty():
		tick = maxi(tick, int(_pending.back().tick))
	return tick


## Records an input sent to the server with sequence number seq and the tick sent with it (-1 when none was sent, as
## for the heartbeat: the server then uses it on its next tick). seq 0 means it was not sent and is ignored.
func on_input(move: String, move2: String, place_bomb: bool, seq: int, tick: int, now_ms: float) -> void:
	if seq <= 0:
		return
	if seq <= _last_seq:
		# A new connection numbers its inputs from 1 again. The old connection's inputs will never be used, and the
		# server forgot the keys it held when it closed.
		_pending.clear()
		_last_ack = 0
		_acked_move = "none"
		_acked_move2 = "none"
	_last_seq = seq
	var bomb := place_bomb and _can_place_bomb()
	_replay_dirty = true
	if _auth_tick < 0:
		# Sent before the first snapshot, as the held keys are when a match starts: used from the first tick on.
		_pending.append({"seq": seq, "move": move, "move2": move2, "bomb": bomb, "tick": 0, "filed": -1,
			"due": -1, "sent": NAN})
		return
	var present := _present_tick(now_ms)
	var at := tick if tick >= 0 else maxi(floori(present) + 1, _auth_tick + 1)
	var last: Dictionary = _pending.back() if not _pending.is_empty() else {"move": _acked_move, "move2": _acked_move2}
	if not _pending.is_empty():
		at = maxi(at, int(last.tick))
	if (move != str(last.move) or move2 != str(last.move2)) and not _head_active(present) and not _moving_at(present):
		# From standing: the step of the tick it is filed under starts on this frame, a little ahead.
		_head_tick = at
		_head_from = present - PRESS_HEAD_START
	_pending.append({"seq": seq, "move": move, "move2": move2, "bomb": bomb, "tick": at, "filed": tick,
		"due": at, "sent": _clock.smooth_tick(now_ms)})
	if _pending.size() > 64:
		_pending.remove_at(0)
	_replay_dirty = true


## Takes your player and the bombs from a snapshot. me has px, py, facing, speed (power-up level), ghost,
## knocked_out, bomb_pass, kick, bombs (how many you can have out), curse_type and curse_remaining_ms. Returns true
## when the drawn player should be put where the prediction has them at once: the first snapshot, a knockout, a switch
## to or from ghost mode, a resume, or a correction of more than SNAP_UNITS.
func on_snapshot(
		tick: int, ack_seq: int, me: Dictionary, bombs: Array, now_ms: float,
		players: Array = [], local_id := -1
) -> bool:
	if tick < _auth_tick:
		return false
	var ghost := bool(me.get("ghost", false))
	var knocked_out := bool(me.get("knocked_out", false))
	var place := _auth_tick < 0 or _snap_next
	var before := Vector2.ZERO
	if not place:
		before = _drawn(now_ms).position
		place = ghost != bool(_auth.ghost) or knocked_out != bool(_auth.knocked_out)
	var mode_changed := _auth_tick >= 0 and place and not _snap_next
	if ack_seq < _last_ack:
		# A new connection: the server holds no keys for it until it gets an input.
		_pending.clear()
		_acked_move = "none"
		_acked_move2 = "none"
	_last_ack = ack_seq
	_use_inputs(tick, ack_seq)
	if mode_changed:
		# A knockout or a switch to or from ghost mode: the server uses the inputs it has, puts you on a tile and drops
		# the keys you held (setGhostMode() in server/src/game.js).
		_acked_move = "none"
		_acked_move2 = "none"
	_confirm_bombs(ack_seq, bombs)
	_read_bombs(tick, bombs)
	_snapshot_players = players
	_local_id = local_id

	var curse_type := str(me.get("curse_type", ""))
	var curse_ms := int(me.get("curse_remaining_ms", 0))
	if knocked_out or ghost or curse_ms <= 0:
		curse_type = ""
	var first := _auth_tick < 0
	_auth = {
		"px": int(me.px), "py": int(me.py), "facing": str(me.get("facing", "down")),
		"speed": int(me.get("speed", 0)), "ghost": ghost, "knocked_out": knocked_out,
		"bomb_pass": bool(me.get("bomb_pass", false)) and not knocked_out and not ghost,
		"kick": bool(me.get("kick", false)), "bombs": maxi(1, int(me.get("bombs", 1))),
		"curse_type": curse_type,
		"curse_until_tick": tick + ceili(float(curse_ms) * float(_tick_rate_hz) / 1000.0) if not curse_type.is_empty() else -1,
	}
	_auth_tick = tick
	# Inputs the server should have used by now but has not are late: they will be used next tick at the earliest.
	var kept: Array[Dictionary] = []
	for input in _pending:
		if first:
			input.due = tick + 1
		if tick - int(input.due) > LOST_INPUT_TICKS:
			continue
		input.tick = maxi(int(input.tick), tick + 1)
		kept.append(input)
	_pending = kept
	if _head_tick <= tick:
		_head_tick = -1
	_replay_dirty = true
	_snap_next = false
	if place:
		_offset = Vector2.ZERO
		_head_tick = -1
		return true
	var had_offset := _offset != Vector2.ZERO
	_offset += before - _drawn(now_ms).position
	if _offset.length() > SNAP_UNITS:
		_offset = Vector2.ZERO
		return true
	if not had_offset and _offset != Vector2.ZERO:
		_offset_at_ms = now_ms
	return false


## Where to draw you at now_ms: {position: Vector2 in units, facing: String, moving: bool (the prediction moves you
## in this tick), pushing: bool}.
func update(now_ms: float) -> Dictionary:
	if _auth_tick < 0:
		return {"position": Vector2.ZERO, "facing": "down", "moving": false, "pushing": false}
	var drawn := _drawn(now_ms)
	if _offset != Vector2.ZERO and _offset_at_ms >= 0.0 and now_ms > _offset_at_ms:
		var passed := now_ms - _offset_at_ms
		var length := _offset.length()
		var cut := minf(length * (1.0 - exp(-passed / CORRECTION_TIME_MS)), MAX_CORRECTION_SPEED * passed)
		_offset = Vector2.ZERO if length - cut < 0.5 else _offset * ((length - cut) / length)
	_offset_at_ms = maxf(_offset_at_ms, now_ms)
	drawn.position += _offset
	return drawn


## Your bombs on screen that the server has not confirmed yet: seq -> {cell: Vector2i, tick}. From the last
## update(), on_input() or on_snapshot().
func predicted_bombs() -> Dictionary[int, Dictionary]:
	return _predicted


## seq -> bombId of the predicted bombs that snapshots confirmed since the last call: the real bomb takes the
## predicted one's place on screen.
func take_confirmed_bombs() -> Dictionary[int, int]:
	var confirmed := _confirmed
	_confirmed = {}
	return confirmed


## Whether a key pressed while standing is being drawn from the press up to the tick it is filed under.
func _head_active(present: float) -> bool:
	return _head_tick >= 0 and present < float(_head_tick)


## Whether the replay moves you between floor(present) and the next tick.
func _moving_at(present: float) -> bool:
	_replay_to(present)
	var lo := floori(present) - _auth_tick
	var a := _states[clampi(lo, 0, _states.size() - 1)]
	var b := _states[clampi(lo + 1, 0, _states.size() - 1)]
	return int(a.px) != int(b.px) or int(a.py) != int(b.py)


## Where the prediction has you at now_ms, without the correction.
func _drawn(now_ms: float) -> Dictionary:
	var present := _present_tick(now_ms)
	_replay_to(present)
	var lo := floori(present)
	var t := present - float(lo)
	if _head_active(present) and present > _head_from:
		# A key pressed while standing: the first tick of movement is drawn from the press to the tick it is filed
		# under, which may be the one after next, where you stand until then.
		var head := (present - _head_from) / (float(_head_tick) - _head_from)
		lo = _head_tick - 1
		t = head if floori(present) + 1 < _head_tick else maxf(t, head)
	var a := _states[clampi(lo - _auth_tick, 0, _states.size() - 1)]
	var b := _states[clampi(lo + 1 - _auth_tick, 0, _states.size() - 1)]
	t = clampf(t, 0.0, 1.0)
	return {
		"position": Vector2(float(a.px), float(a.py)).lerp(Vector2(float(b.px), float(b.py)), t),
		"facing": str(b.facing),
		"moving": int(a.px) != int(b.px) or int(a.py) != int(b.py),
		"pushing": bool(b.pushing),
	}


## Replays the inputs the server has not used yet from _auth_tick to the tick after present, and to the last input's
## tick. Kept until something changes or present passes a tick, so most frames reuse it.
func _replay_to(present: float) -> void:
	var until := maxi(floori(present) + 1, int(_pending.back().tick) if not _pending.is_empty() else 0)
	until = mini(until, _auth_tick + MAX_PREDICT_TICKS)
	if not _replay_dirty and until == _replayed_until:
		return
	_replay_dirty = false
	_replayed_until = until
	_states.clear()
	_predicted = {}
	_replay_bombs = _bombs.duplicate()
	_slides.clear()
	_states.append({"px": int(_auth.px), "py": int(_auth.py), "facing": str(_auth.facing), "pushing": false})
	if not _can_control or (bool(_auth.knocked_out) and not bool(_auth.ghost)):
		return
	var ghost := bool(_auth.ghost)
	var player := {
		"px": int(_auth.px), "py": int(_auth.py), "facing": str(_auth.facing), "alive": not bool(_auth.knocked_out),
		"ghost": ghost, "bombPass": bool(_auth.bomb_pass), "kick": bool(_auth.kick), "reverseCurse": false,
	}
	var move := _acked_move
	var move2 := _acked_move2
	var next_input := 0
	for tick in range(_auth_tick + 1, until + 1):
		var bomb_seq := 0
		while next_input < _pending.size() and int(_pending[next_input].tick) <= tick:
			var input := _pending[next_input]
			move = str(input.move)
			move2 = str(input.move2)
			if bool(input.bomb) and bomb_seq == 0:
				bomb_seq = int(input.seq)
			next_input += 1
		_replay_tick = tick
		player.reverseCurse = _curse_active("reverse", tick)
		var centre := FreeMovementSim.center_tile(int(player.px), int(player.py))
		var terrain := str(_terrain_at.call(centre)) if _terrain_at.is_valid() else "."
		var step_ticks := MovementSim.ticks_per_step(
			_move_interval, 0 if ghost else int(_auth.speed), terrain, _curse_active("slow", tick) and not ghost
		)
		_options.budget = FreeMovementSim.units_per_tick(step_ticks, ghost, _max_units_per_tick)
		var result := FreeMovementSim.step_player(player, move, move2, _world, _options)
		player.px = int(result.px)
		player.py = int(result.py)
		player.facing = str(result.facing)
		if result.kick != null:
			var source := Vector2i(result.kick.x, result.kick.y)
			var bomb := _replay_bombs[source].duplicate()
			bomb.sliding = true
			_replay_bombs[source] = bomb
			_slides.append({"cell": source, "dir": MovementSim.direction_vector(result.kick.dir),
				"due": tick + SLIDE_TICKS, "id": bomb.id})
			_slides.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.id < b.id)
		# The server moves players first, then slides bombs, then handles placements.
		if not _slides.is_empty():
			_slide_bombs(player)
		_states.append({"px": player.px, "py": player.py, "facing": player.facing, "pushing": bool(result.pushing)})
		if bomb_seq > 0:
			# The server places the bomb on your centre tile after moving, unless a bomb is there already.
			var cell := FreeMovementSim.center_tile(int(player.px), int(player.py))
			if _bomb_at(cell.x, cell.y) == null:
				_replay_bombs[cell] = {"sliding": false, "until": _auth_tick + MAX_PREDICT_TICKS,
					"id": 0x100000000 + bomb_seq}
				_predicted[bomb_seq] = {"cell": cell, "tick": tick}


func _slide_bombs(player: Dictionary) -> void:
	for slide in _slides.duplicate():
		if _replay_tick < slide.due:
			continue
		var source: Vector2i = slide.cell
		var target: Vector2i = source + slide.dir
		var bomb: Variant = _bomb_at(source.x, source.y)
		if bomb == null or bomb.id != slide.id:
			_slides.erase(slide)
			continue
		if _world.blocker_at.call(target.x, target.y) != "" or _bomb_at(target.x, target.y) != null \
				or _occupied(source, player) or _occupied(target, player):
			bomb.sliding = false
			_slides.erase(slide)
			continue
		_replay_bombs.erase(source)
		_replay_bombs[target] = bomb
		slide.cell = target
		slide.due += SLIDE_TICKS


## Remote players stay at their last known positions until the next snapshot.
func _occupied(cell: Vector2i, player: Dictionary) -> bool:
	if player.alive and FreeMovementSim.overlaps(player.px, player.py, cell.x, cell.y, _options.colliderRadius):
		return true
	for other: Dictionary in _snapshot_players:
		if other.playerId == _local_id or other.get("hp", 3) <= 0 or other.has("knockout"):
			continue
		var px := int(other.get("px", other.x * UNITS_PER_TILE))
		var py := int(other.get("py", other.y * UNITS_PER_TILE))
		if FreeMovementSim.overlaps(px, py, cell.x, cell.y, _options.colliderRadius):
			return true
	return false


func _bomb_at(x: int, y: int) -> Variant:
	var bomb: Variant = _replay_bombs.get(Vector2i(x, y))
	return bomb if bomb != null and _replay_tick <= int(bomb.until) else null


func _curse_active(curse_type: String, tick: int) -> bool:
	if str(_auth.get("curse_type", "")) != curse_type:
		return false
	var until := int(_auth.get("curse_until_tick", -1))
	return until < 0 or tick < until


## Whether a bomb press now should show a bomb: you are alive, not cursed with no_bomb, and have a bomb left, counting
## the ones the server confirmed and those shown and not confirmed yet. Ghost bombs wait for the server.
func _can_place_bomb() -> bool:
	if _auth_tick < 0 or bool(_auth.knocked_out) or bool(_auth.ghost) or not _can_control:
		return false
	if _curse_active("no_bomb", _auth_tick + 1):
		return false
	var out := _own_bomb_ids.size()
	for input in _pending:
		if bool(input.bomb):
			out += 1
	return out < int(_auth.bombs)


## Confirms or drops the predicted bombs of the inputs the server has used: confirmed when the snapshot has a bomb on
## the predicted tile.
func _confirm_bombs(ack_seq: int, bombs: Array) -> void:
	var cells := {}
	var present := {}
	for entry: Variant in bombs:
		if entry is Dictionary and entry.has("bombId") and entry.has("x") and entry.has("y"):
			cells[Vector2i(int(entry.x), int(entry.y))] = int(entry.bombId)
			present[int(entry.bombId)] = true
	for seq: int in _predicted.keys():
		if seq > ack_seq:
			continue
		var cell: Vector2i = _predicted[seq].cell
		if cells.has(cell):
			_confirmed[seq] = cells[cell]
			_own_bomb_ids[cells[cell]] = true
		_predicted.erase(seq)
	for bomb_id: int in _own_bomb_ids.keys():
		if not present.has(bomb_id):
			_own_bomb_ids.erase(bomb_id)


## Keeps the snapshot's bombs for the replay. A bomb that moved in the last two ticks is sliding: it blocks but
## cannot be kicked.
func _read_bombs(tick: int, bombs: Array) -> void:
	_bombs.clear()
	var tracks: Dictionary[int, Dictionary] = {}
	for entry: Variant in bombs:
		if not (entry is Dictionary and entry.has("bombId") and entry.has("x") and entry.has("y")):
			continue
		var bomb_id := int(entry.bombId)
		var cell := Vector2i(int(entry.x), int(entry.y))
		var known: Variant = _bomb_tracks.get(bomb_id)
		var moved := -100
		if known != null:
			moved = tick if Vector2i(known.cell) != cell else int(known.moved)
		tracks[bomb_id] = {"cell": cell, "moved": moved}
		var fuse_ms := maxf(0.0, float(entry.get("fuseRemainingMs", 0.0)))
		_bombs[cell] = {"id": bomb_id, "sliding": tick - moved <= SLIDE_TICKS,
			"until": tick + ceili(fuse_ms * float(_tick_rate_hz) / 1000.0)}
	_bomb_tracks = tracks


## The tick an input sent now would be used in, as a fraction: the clock plus the lead. It never goes backwards, nor
## before the last snapshot.
func _present_tick(now_ms: float) -> float:
	if _lead_at_ms >= 0.0 and now_ms > _lead_at_ms:
		_lead_shown = move_toward(_lead_shown, _lead, (now_ms - _lead_at_ms) / 1000.0 * LEAD_SLEW)
	_lead_at_ms = maxf(_lead_at_ms, now_ms)
	_present = maxf(_present, maxf(_clock.smooth_tick(now_ms) + _lead_shown, float(_auth_tick)))
	return _present


## Drops the inputs the server has used, up to ack_seq, and measures the lead from those it used as soon as it got
## them: inputs sent without a tick, and inputs that arrived after their tick. Consecutive on-time inputs gently decay
## an elevated lead so active play recovers after a transient spike without waiting for a heartbeat.
func _use_inputs(tick: int, ack_seq: int) -> void:
	while not _pending.is_empty() and int(_pending[0].seq) <= ack_seq:
		var used: Dictionary = _pending.pop_front()
		_acked_move = str(used.move)
		_acked_move2 = str(used.move2)
		var filed := int(used.filed)
		if is_nan(float(used.sent)):
			continue
		if filed < 0 or _auth_tick >= filed:
			_on_time_streak = 0
			_record_lead_sample(float(tick) - float(used.sent))
		elif _lead > DEFAULT_LEAD:
			_on_time_streak += 1
			if _on_time_streak >= ON_TIME_DECAY_COUNT:
				_on_time_streak = 0
				_record_lead_sample(maxf(DEFAULT_LEAD, _lead - LEAD_DECAY_STEP) + 0.5 - LEAD_MARGIN)


func _record_lead_sample(sample: float) -> void:
	_lead_samples.append(sample)
	if _lead_samples.size() > LEAD_SAMPLES:
		_lead_samples.remove_at(0)
	_update_lead()


## The server uses an input in the first tick after it arrives, so (tick used - clock tick when sent) is the lead plus
## a random part between 0 and 1 tick. The median minus half a tick estimates the lead, and ignores a few inputs held
## up by the network.
func _update_lead() -> void:
	var sorted: Array[float] = _lead_samples.duplicate()
	sorted.sort()
	var middle := sorted.size() / 2
	var median: float = sorted[middle] if sorted.size() % 2 == 1 else (sorted[middle - 1] + sorted[middle]) / 2.0
	_lead = clampf(median - 0.5 + LEAD_MARGIN, 0.0, MAX_LEAD)
