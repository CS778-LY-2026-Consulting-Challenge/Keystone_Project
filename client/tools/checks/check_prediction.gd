## Checks how players move on screen. Your own player is predicted from your keys and corrected by snapshots
## (local_predictor.gd). Everyone else is drawn a little behind the server from buffered snapshots
## (remote_interpolator.gd). Both use one estimate of the server's tick (server_clock.gd), and grid_follower.gd keeps
## every drawn player on the tile grid while they catch up. Holding one direction must move you the same distance every
## frame, with no short frame at each tile. The last checks play simulated matches against a model of the server's
## movement rules, over a network with and without Wi-Fi jitter, and count the glitches a player would see: jumps,
## players drawn off the grid, steps backwards and stops between tiles.
## Free movement (#363): your player is predicted by free_predictor.gd with free_movement_sim.gd, the server's rules in
## units of 1/240 tile. The free checks press keys at every phase of a tick, walk at 60 and 144 frames a second, correct
## a prediction the server disagrees with, place bombs before the server confirms them, and play simulated matches
## against a model of the server's input queue.
## Run from the repo root:
##   godot --headless --path client --script res://tools/checks/check_prediction.gd
## It prints each failed check and exits with code 1 if there are any. Add -- --verbose to print the simulated
## matches' numbers.
extends SceneTree

const MovementSim = preload("res://match/movement_sim.gd")
const ServerClock = preload("res://match/server_clock.gd")
const GridFollower = preload("res://match/grid_follower.gd")
const LocalPredictor = preload("res://match/local_predictor.gd")
const FreePredictor = preload("res://match/free_predictor.gd")
const FreeMovementSim = preload("res://match/free_movement_sim.gd")
const INPUT_HANDLER_PATH := "res://match/input_handler.gd"
const RemoteInterpolator = preload("res://match/remote_interpolator.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")
## Loaded when the checks start, not preloaded: match.gd uses the Connection autoload, which does not exist yet
## while Godot compiles this script.
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(16, 12)
## match_start.movement with the defaults from shared/protocol-v0.md.
const FREE_MOVEMENT := {"mode": "free", "unitsPerTile": 240, "maxUnitsPerTick": 144, "colliderRadius": 90,
	"nudgeReach": 90, "move2Fallback": true, "hurtRadius": 12}

var _checks := 0
var _failures := 0
var _verbose := false


func _initialize() -> void:
	_verbose = OS.get_cmdline_user_args().has("--verbose")
	_check_protocol_movement_speed()
	_check_movement_sim()
	_check_server_clock()
	_check_grid_follower()
	_check_local_predictor()
	_check_remote_interpolator()
	_check_late_snapshots()
	_check_snapshot_gaps()
	await _check_match_view()
	_check_even_walk()
	_check_simulated_matches()
	_check_free_predictor()
	_check_free_correction()
	_check_free_bombs()
	_check_free_input_handler()
	await _check_free_match_view()
	_check_free_even_walk()
	_check_free_simulated_matches()
	if _failures == 0:
		print("All %d prediction and interpolation checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_protocol_movement_speed() -> void:
	var base := func(extra := {}) -> Dictionary:
		var msg := {
			"v": 0, "type": "match_start", "matchId": "m1", "tick": 0,
			"map": {"width": 4, "height": 4, "tiles": ".".repeat(16)},
			"roster": [{"playerId": 1, "squadId": 1, "displayName": "A"}],
		}
		msg.merge(extra, true)
		return msg

	_check(ProtocolV0.decode_fields(base.call(), Vector2i(4, 4)), "protocol: match_start without movementSpeed still valid")
	_check(ProtocolV0.decode_fields(base.call({"movementSpeed": 5}), Vector2i(4, 4)), "protocol: match_start accepts movementSpeed 5")
	_check(ProtocolV0.decode_fields(base.call({"movementSpeed": 7.5}), Vector2i(4, 4)), "protocol: match_start accepts positive float movementSpeed")
	_check(not ProtocolV0.decode_fields(base.call({"movementSpeed": 0}), Vector2i(4, 4)), "protocol: match_start rejects movementSpeed 0")
	_check(not ProtocolV0.decode_fields(base.call({"movementSpeed": -2}), Vector2i(4, 4)), "protocol: match_start rejects negative movementSpeed")
	_check(not ProtocolV0.decode_fields(base.call({"movementSpeed": "fast"}), Vector2i(4, 4)), "protocol: match_start rejects string movementSpeed")


func _check_movement_sim() -> void:
	# Match server/src/game.js ticksPerStep() for default moveInterval = 4 (20 Hz / 5 tiles/s).
	_check(MovementSim.ticks_per_step(4.0, 0) == 4, "sim: speed 0 takes 4 ticks per step")
	_check(MovementSim.ticks_per_step(4.0, 1) == 3, "sim: speed 1 takes 3 ticks per step")
	_check(MovementSim.ticks_per_step(4.0, 2) == 2, "sim: speed 2 takes 2 ticks per step")
	_check(MovementSim.ticks_per_step(2.0, 0) == 2, "sim: custom speed (10 tiles/s) takes 2 ticks per step")
	_check(is_equal_approx(MovementSim.step_interval_ticks(4.0, 0, true), 5.0), "sim: a ghost step takes 5 ticks")
	# Ice terrain ("i") shortens steps to round(base * 2 / 3), minimum 1.
	_check(MovementSim.ticks_per_step(4.0, 0, "i") == 3, "sim: ice speed 0 takes 3 ticks per step")
	_check(MovementSim.ticks_per_step(4.0, 1, "i") == 2, "sim: ice speed 1 takes 2 ticks per step")
	_check(MovementSim.ticks_per_step(4.0, 2, "i") == 1, "sim: ice speed 2 takes 1 tick per step")
	_check(MovementSim.ticks_per_step(2.0, 0, "i") == 1, "sim: ice at 10 tiles/s takes 1 tick per step")
	_check(MovementSim.ticks_per_step(1.0, 2, "i") == 1, "sim: ice clamps at 1 tick minimum")
	_check(is_equal_approx(MovementSim.step_interval_ticks(4.0, 0, true, "i"), 3.75), "sim: a ghost step on ice takes 3.75 ticks")
	# Mud ("m") and quicksand ("q") increase step intervals (at least +1 / +2 ticks).
	_check(MovementSim.ticks_per_step(4.0, 0, "m") == 5, "sim: mud speed 0 takes 5 ticks per step")
	_check(MovementSim.ticks_per_step(4.0, 1, "m") == 4, "sim: mud speed 1 takes 4 ticks per step")
	_check(MovementSim.ticks_per_step(4.0, 2, "m") == 3, "sim: mud speed 2 takes 3 ticks per step")
	_check(MovementSim.ticks_per_step(2.0, 0, "m") == 3, "sim: mud at 10 tiles/s takes 3 ticks per step")
	_check(MovementSim.ticks_per_step(10.0, 0, "m") == 13, "sim: mud at 2 tiles/s takes 13 ticks per step")
	_check(is_equal_approx(MovementSim.step_interval_ticks(4.0, 0, true, "m"), 6.25), "sim: a ghost step on mud takes 6.25 ticks")
	_check(MovementSim.ticks_per_step(4.0, 0, "q") == 6, "sim: quicksand speed 0 takes 6 ticks per step")
	_check(MovementSim.ticks_per_step(4.0, 1, "q") == 5, "sim: quicksand speed 1 takes 5 ticks per step")
	_check(MovementSim.ticks_per_step(4.0, 2, "q") == 4, "sim: quicksand speed 2 takes 4 ticks per step")
	_check(MovementSim.ticks_per_step(2.0, 0, "q") == 4, "sim: quicksand at 10 tiles/s takes 4 ticks per step")
	_check(MovementSim.ticks_per_step(10.0, 0, "q") == 15, "sim: quicksand at 2 tiles/s takes 15 ticks per step")
	_check(is_equal_approx(MovementSim.step_interval_ticks(4.0, 0, true, "q"), 7.5), "sim: a ghost step on quicksand takes 7.5 ticks")

	# Normal movement respects cooldown and facing, and blocked steps still consume cooldown.
	var blocked_tiles := {Vector2i(4, 2): true}
	var can_enter := func(tile: Vector2i) -> bool:
		return tile.x >= 0 and tile.y >= 0 and tile.x < 10 and tile.y < 10 and not blocked_tiles.has(tile)
	var state := {"tile": Vector2i(2, 2), "facing": "down", "next_move_tick": 1.0, "speed": 0, "is_ghost": false}
	_check(MovementSim.simulate_tick(state, "right", 1, 4.0, can_enter), "sim: tick 1 steps right")
	_check(state.tile == Vector2i(3, 2) and state.facing == "right" and is_equal_approx(state.next_move_tick, 5.0),
		"sim: stepped to (3,2) with cooldown until tick 5")
	_check(not MovementSim.simulate_tick(state, "right", 2, 4.0, can_enter), "sim: tick 2 blocked by cooldown")
	_check(state.tile == Vector2i(3, 2), "sim: tile unchanged on cooldown")
	_check(not MovementSim.simulate_tick(state, "right", 5, 4.0, can_enter), "sim: tick 5 blocked by wall/bomb")
	_check(state.tile == Vector2i(3, 2) and is_equal_approx(state.next_move_tick, 9.0),
		"sim: wall bump consumes cooldown until tick 9")
	_check(not MovementSim.simulate_tick(state, "down", 6, 4.0, can_enter), "sim: tick 6 still cooling down after bump")
	_check(state.facing == "down", "sim: facing updates even while cooling down")
	_check(MovementSim.simulate_tick(state, "down", 9, 4.0, can_enter), "sim: tick 9 steps down")
	_check(state.tile == Vector2i(3, 3), "sim: stepped to (3,3)")

	var idle_state := {"tile": Vector2i(2, 2), "facing": "down", "next_move_tick": 1.0, "speed": 0, "is_ghost": false}
	MovementSim.simulate_tick(idle_state, "none", 10, 4.0, can_enter)
	_check(is_equal_approx(idle_state.next_move_tick, 11.0), "sim: idle advances next_move_tick to tick + 1")

	# Ghost movement keeps fractional accumulation (interval / 0.8 = 3 / 0.8 = 3.75 ticks at speed 1).
	var ghost_state := {"tile": Vector2i(1, 1), "facing": "down", "next_move_tick": 1.0, "speed": 1, "is_ghost": true}
	var ghost_step_ticks: Array[int] = []
	for tick in range(1, 16):
		if MovementSim.simulate_tick(ghost_state, "right", tick, 4.0, can_enter):
			ghost_step_ticks.append(tick)
	_check(ghost_step_ticks == [1, 5, 9, 13], "sim: ghost fractional accumulation matches server (ticks 1, 5, 9, 13)")

	# Ice terrain speeds up simulate_tick only when stepping away from an ice tile.
	var ice_terrain := func(tile: Vector2i) -> String:
		return "i" if tile.y == 3 and tile.x >= 3 and tile.x <= 4 else "."
	var ice_state := {"tile": Vector2i(2, 3), "facing": "down", "next_move_tick": 1.0, "speed": 0, "is_ghost": false}
	var ice_steps: Array[int] = []
	for tick in range(1, 16):
		if MovementSim.simulate_tick(ice_state, "right", tick, 4.0, can_enter, ice_terrain):
			ice_steps.append(tick)
	_check(ice_steps == [1, 5, 8, 11, 15], "sim: stepping across ice uses 3-tick interval only from ice tiles (got %s)" % [ice_steps])

	# Mud and quicksand slow simulate_tick only when stepping away from those tiles.
	var slow_terrain := func(tile: Vector2i) -> String:
		if tile.y == 3 and tile.x == 3:
			return "m"
		if tile.y == 3 and tile.x == 4:
			return "q"
		return "."
	var slow_state := {"tile": Vector2i(2, 3), "facing": "down", "next_move_tick": 1.0, "speed": 0, "is_ghost": false}
	var slow_steps: Array[int] = []
	for tick in range(1, 21):
		if MovementSim.simulate_tick(slow_state, "right", tick, 4.0, can_enter, slow_terrain):
			slow_steps.append(tick)
	_check(slow_steps == [1, 5, 10, 16, 20], "sim: stepping across mud and quicksand uses 5- and 6-tick intervals (got %s)" % [slow_steps])


# --- ServerClock -----------------------------------------------------------------------------------------------

func _check_server_clock() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7

	# Snapshots every 50 ms, read up to one 60 fps frame late: the clock follows the earliest arrivals.
	var clock := ServerClock.new()
	clock.reset(20)
	var worst := 0.0
	for tick in range(0, 120):
		var sent := 1000.0 + tick * 50.0
		clock.observe(tick, sent + 3.0 + rng.randf_range(0.0, 16.7))
		if tick > 30:
			worst = maxf(worst, absf(clock.tick_at(sent + 3.0 + 20.0) - (tick + 0.4)))
	_check(worst < 0.15, "clock: steady snapshots, error under 0.15 ticks (got %.3f)" % worst)

	# The server's timer runs slow (51.4 ms a tick): the clock measures the pace instead of drifting.
	clock.reset(20)
	worst = 0.0
	for tick in range(0, 300):
		var sent := tick * 51.4
		clock.observe(tick, sent + 2.0 + rng.randf_range(0.0, 16.7))
		if tick > 120:
			worst = maxf(worst, absf(clock.tick_at(sent + 2.0 + 25.7) - (tick + 0.5)))
	_check(absf(clock.period_ms() - 51.4) < 0.5, "clock: measures a 51.4 ms tick (got %.2f)" % clock.period_ms())
	_check(worst < 0.2, "clock: slow server timer, error under 0.2 ticks (got %.3f)" % worst)

	# Wi-Fi jitter: up to 80 ms extra delay, in order. Late snapshots do not pull the clock back.
	clock.reset(20)
	worst = 0.0
	var last_arrival := 0.0
	for tick in range(0, 200):
		var sent := tick * 50.0
		last_arrival = maxf(last_arrival, sent + 10.0 + rng.randf_range(0.0, 80.0))
		clock.observe(tick, last_arrival)
		if tick > 40:
			worst = maxf(worst, absf(clock.tick_at(sent + 10.0) - tick))
	# In-order delivery holds snapshots up behind late ones, so even the earliest arrive about 20 ms after the
	# fastest possible: the clock may lag that by up to 0.8 ticks, as long as it is steady.
	_check(worst < 0.8, "clock: jitter, error under 0.8 ticks (got %.3f)" % worst)
	_check(clock.jitter_ticks() > 0.8 and clock.jitter_ticks() < 2.0,
		"clock: jitter of up to 80 ms measures 0.8 to 2 ticks (got %.2f)" % clock.jitter_ticks())

	# The server pauses for 300 ms and then carries on from there: the clock catches up within a second.
	clock.reset(20)
	for tick in range(0, 60):
		clock.observe(tick, tick * 50.0 + 2.0)
	for tick in range(60, 100):
		clock.observe(tick, tick * 50.0 + 300.0 + 2.0)
	_check(absf(clock.tick_at(99 * 50.0 + 302.0) - 99.0) < 0.3, "clock: catches up after a server pause")

	# A preview that sends one snapshot per 200 ms step instead of 20 Hz.
	clock.reset(20)
	for tick in range(0, 12):
		clock.observe(tick, tick * 200.0)
	_check(absf(clock.period_ms() - 200.0) < 20.0, "clock: follows a slow preview pace (got %.1f ms)" % clock.period_ms())
	_check(absf(clock.tick_at(11 * 200.0 + 100.0) - 11.5) < 0.1, "clock: extrapolates at the preview pace")

	# The first snapshots arrive in one burst, as after a frame freeze at the start of a match: the pace stays nominal
	# instead of dropping to 0 ms a tick, which would make every tick estimate infinite.
	for burst_ms: float in [0.0, 2.0]:
		clock.reset(20)
		for tick in range(0, 4):
			clock.observe(tick, 1000.0 + burst_ms * tick / 3.0)
		_check(is_equal_approx(clock.period_ms(), 50.0),
			"clock: a %.0f ms burst of the first snapshots keeps the nominal pace (got %.2f ms)" % [burst_ms, clock.period_ms()])
		_check(is_finite(clock.tick_at(1030.0)) and is_finite(clock.smooth_tick(1030.0)) and absf(clock.tick_at(1030.0) - 3.6) < 0.1,
			"clock: after a %.0f ms burst, tick estimates stay finite (got %.2f)" % [burst_ms, clock.tick_at(1030.0)])
	for tick in range(4, 30):
		clock.observe(tick, 1000.0 + (tick - 3) * 50.0)
	_check(absf(clock.tick_at(1000.0 + 26.0 * 50.0) - 29.0) < 0.1, "clock: after a burst, follows the snapshots that come next")

	# Repeats and older ticks are ignored.
	clock.reset(20)
	clock.observe(5, 250.0)
	clock.observe(5, 400.0)
	clock.observe(4, 410.0)
	_check(clock.latest_tick() == 5 and absf(clock.tick_at(250.0) - 5.0) < 0.001, "clock: ignores repeated and older ticks")

	# smooth_tick never goes backwards and stays close to the raw estimate.
	clock.reset(20)
	last_arrival = 0.0
	var previous := -INF
	var backwards := 0
	var gap := 0.0
	var next_arrival_tick := 0
	var now := 0.0
	while now < 6000.0:
		while next_arrival_tick * 50.0 + 10.0 <= now:
			last_arrival = maxf(last_arrival, next_arrival_tick * 50.0 + 10.0 + rng.randf_range(0.0, 60.0))
			if last_arrival <= now:
				clock.observe(next_arrival_tick, last_arrival)
				next_arrival_tick += 1
			else:
				break
		if clock.has_samples():
			var smooth := clock.smooth_tick(now)
			if smooth < previous - 0.0001:
				backwards += 1
			previous = smooth
			if now > 2000.0:
				gap = maxf(gap, absf(smooth - clock.tick_at(now)))
		now += 16.7
	_check(backwards == 0, "clock: smooth tick never goes backwards (%d times)" % backwards)
	_check(gap < 0.5, "clock: smooth tick stays within half a tick of the raw estimate (got %.2f)" % gap)

	# Asked about a much earlier moment, smooth_tick gives the last value instead of jumping back to it.
	var latest := clock.smooth_tick(now)
	var earlier := clock.smooth_tick(now - 1000.0)
	_check(earlier == latest and clock.smooth_tick(now) == latest,
		"clock: an earlier time returns the last smooth tick (%.2f, then %.2f)" % [latest, earlier])

	# The 300 ms server pause, drawn at 60 fps. When the snapshots from before the pause leave OFFSET_WINDOW, the raw
	# estimate drops back about 6 ticks. smooth_tick slows down instead of jumping back, so what is drawn from it
	# keeps moving, and it is back on the raw estimate within a few seconds.
	clock.reset(20)
	var paused_arrival := func(t: int) -> float:
		return t * 50.0 + 2.0 + (300.0 if t >= 60 else 0.0)
	next_arrival_tick = 0
	previous = -INF
	backwards = 0
	var slowest := INF
	var behind_raw := 0.0
	var settled_at := -1.0
	now = 0.0
	while now < 8000.0:
		while paused_arrival.call(next_arrival_tick) <= now:
			clock.observe(next_arrival_tick, paused_arrival.call(next_arrival_tick))
			next_arrival_tick += 1
		if clock.has_samples():
			var smooth := clock.smooth_tick(now)
			if previous > -INF:
				backwards += 1 if smooth < previous else 0
				slowest = minf(slowest, (smooth - previous) / (1000.0 / 60.0 / clock.period_ms()))
			previous = smooth
			behind_raw = maxf(behind_raw, clock.tick_at(now) - smooth)
			if now > 4000.0 and settled_at < 0.0 and absf(smooth - clock.tick_at(now)) < 0.3:
				settled_at = now
		now += 1000.0 / 60.0
	_check(backwards == 0 and slowest > 0.7,
		"clock: through a server pause, smooth tick never stops or goes back (%d times back, slowest %.2f of real time)"
			% [backwards, slowest])
	_check(settled_at > 0.0 and settled_at < 6500.0,
		"clock: back on the raw estimate within 2.5 s of the pause being noticed (at %.0f ms)" % settled_at)
	_check(behind_raw < ServerClock.SNAP_TICKS + 0.5, "clock: never falls far behind the raw estimate (%.2f)" % behind_raw)


# --- GridFollower ----------------------------------------------------------------------------------------------

func _check_grid_follower() -> void:
	var follower := GridFollower.new()
	follower.follow(Vector2(3, 3), 5.0, 0.016)
	_check(follower.position == Vector2(3, 3), "follower: the first target places it")

	# A target walking at the expected speed is followed exactly.
	var lag := 0.0
	var target := Vector2(3, 3)
	for i in 30:
		target.x += 5.0 / 60.0
		follower.follow(target, 5.0, 1.0 / 60.0)
		lag = maxf(lag, follower.position.distance_to(target))
	_check(lag < 0.0001, "follower: keeps up with a walking target (lag %.4f)" % lag)

	# A target that jumps 0.4 tiles ahead is caught quickly, without overshooting.
	follower.place(Vector2(3, 3))
	target = Vector2(3.4, 3)
	var frames := 0
	var overshoot := false
	while follower.position.distance_to(target) > 0.0001 and frames < 60:
		follower.follow(target, 5.0, 1.0 / 60.0)
		overshoot = overshoot or follower.position.x > target.x + 0.0001
		frames += 1
	_check(frames <= 3 and not overshoot, "follower: catches a 0.4 tile jump in %d frames without overshooting" % frames)

	# A correction round a corner stays on the grid: through the centre of (6, 5), never across the corner.
	follower.place(Vector2(5.7, 5))
	var off_grid := 0
	var passed_centre := false
	for i in 20:
		follower.follow(Vector2(6, 5.3), 5.0, 1.0 / 60.0)
		if not NetSim.on_grid(follower.position):
			off_grid += 1
		passed_centre = passed_centre or follower.position.distance_to(Vector2(6, 5)) < 0.0001 \
			or (is_equal_approx(follower.position.x, 6.0) and follower.position.y > 5.0)
	_check(off_grid == 0 and passed_centre and follower.position.is_equal_approx(Vector2(6, 5.3)),
		"follower: turns a corner through the tile centre")

	# Steps back along the line when the target is behind.
	follower.place(Vector2(7.3, 2))
	for i in 10:
		follower.follow(Vector2(7, 2), 5.0, 1.0 / 60.0)
	_check(follower.position.is_equal_approx(Vector2(7, 2)), "follower: steps back to a target behind it")

	# Far away: jump there.
	follower.place(Vector2(2, 2))
	follower.follow(Vector2(8, 2), 5.0, 1.0 / 60.0)
	_check(follower.position == Vector2(8, 2), "follower: jumps to a target more than SNAP_TILES away")


# --- LocalPredictor --------------------------------------------------------------------------------------------

## A clock that has seen snapshots up to `tick`, each arriving 2 ms after the server sent it 50 ms apart.
func _fed_clock(up_to_tick: int) -> ServerClock:
	var clock := ServerClock.new()
	clock.reset(20)
	for tick in range(0, up_to_tick + 1):
		clock.observe(tick, tick * 50.0 + 2.0)
	return clock


func _check_local_predictor() -> void:
	var open_map := func(tile: Vector2i) -> bool:
		return tile.x >= 0 and tile.y >= 0 and tile.x < 20 and tile.y < 20

	# A key press moves you at once, before any snapshot confirms it.
	var clock := _fed_clock(10)
	var pred := LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	_check(pred.on_snapshot(10, 0, Vector2i(5, 5), "down", 0, false, false, 502.0), "predictor: first snapshot places you")
	var out: Dictionary = pred.update(502.0, open_map)
	_check(out.tile == Vector2i(5, 5) and out.position == Vector2(5, 5), "predictor: standing on the first snapshot's tile")
	pred.on_input("right", 1, 510.0)
	out = pred.update(510.0, open_map)
	_check(out.tile == Vector2i(6, 5) and out.facing == "right", "predictor: a key press predicts the step at once")
	var x0: float = out.position.x
	out = pred.update(527.0, open_map)
	_check(out.position.x > x0 and out.position.x < 6.0 and is_equal_approx(out.position.y, 5.0),
		"predictor: the step starts sliding on the next frame (x %.3f)" % out.position.x)

	# A snapshot from before the server saw the key keeps the prediction, and the slide keeps going.
	clock.observe(11, 552.0)
	var x1: float = out.position.x
	pred.on_snapshot(11, 0, Vector2i(5, 5), "down", 0, false, false, 552.0)
	out = pred.update(552.0, open_map)
	_check(out.tile == Vector2i(6, 5) and out.position.x >= x1, "predictor: an older snapshot does not pull you back")

	# Holding the key: the server confirms each step. The drawn position only moves forward and stays at most one
	# step ahead of the server.
	var server := {"tile": Vector2i(5, 5), "facing": "down", "next_move_tick": 11.0, "speed": 0, "is_ghost": false}
	var backwards := 0
	var ahead := 0
	var last_x: float = out.position.x
	var now := 552.0
	for tick in range(12, 60):
		MovementSim.simulate_tick(server, "right", tick, 4.0, open_map)
		for frame in 3:
			now += 50.0 / 3.0
			if frame == 0:
				clock.observe(tick, tick * 50.0 + 2.0)
				pred.on_snapshot(tick, 1, server.tile, server.facing, 0, false, false, now)
			out = pred.update(now, open_map)
			if out.position.x < last_x - 0.0001:
				backwards += 1
			last_x = out.position.x
			ahead = maxi(ahead, out.tile.x - server.tile.x)
	_check(backwards == 0, "predictor: holding a key never draws you backwards (%d times)" % backwards)
	_check(ahead <= 1, "predictor: at most one step ahead of the server (got %d)" % ahead)

	# A wall: the key turns you but you stay put.
	var wall_at_6_5 := func(tile: Vector2i) -> bool:
		return open_map.call(tile) and tile != Vector2i(6, 5)
	clock = _fed_clock(10)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 0, Vector2i(5, 5), "down", 0, false, false, 502.0)
	pred.on_input("right", 1, 510.0)
	out = pred.update(530.0, wall_at_6_5)
	_check(out.tile == Vector2i(5, 5) and out.facing == "right" and out.position == Vector2(5, 5),
		"predictor: walking into a wall turns you without moving")

	# Something the client did not know about blocks the step (a bomb placed by someone else): back to the server's tile.
	clock = _fed_clock(10)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 0, Vector2i(5, 5), "down", 0, false, false, 502.0)
	pred.on_input("right", 1, 510.0)
	_check(pred.update(510.0, open_map).tile == Vector2i(6, 5), "predictor: predicts the step before the bomb is known")
	for tick in range(11, 14):
		clock.observe(tick, tick * 50.0 + 2.0)
		pred.on_snapshot(tick, 1, Vector2i(5, 5), "right", 0, false, false, tick * 50.0 + 2.0)
	_check(pred.update(652.0, wall_at_6_5).tile == Vector2i(5, 5), "predictor: corrected back once the server blocked it")

	# Knocked out: placed on the server's tile at once, and keys no longer move you.
	clock = _fed_clock(10)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 0, Vector2i(5, 5), "down", 0, false, false, 502.0)
	pred.on_input("right", 1, 510.0)
	clock.observe(11, 552.0)
	_check(pred.on_snapshot(11, 0, Vector2i(4, 5), "left", 0, false, true, 552.0), "predictor: a knockout places you at once")
	_check(pred.update(560.0, open_map).tile == Vector2i(4, 5), "predictor: knocked out, the server's tile wins")
	pred.on_input("up", 2, 570.0)
	_check(pred.update(600.0, open_map).tile == Vector2i(4, 5), "predictor: knocked out, keys do not move you")
	pred.on_input("none", 3, 600.0)

	# Becoming a ghost lands you on the server's tile at once.
	clock.observe(12, 602.0)
	_check(pred.on_snapshot(12, 3, Vector2i(9, 9), "down", 0, true, true, 602.0), "predictor: ghost mode places you at once")
	pred.on_input("left", 4, 610.0)
	_check(pred.update(612.0, open_map).tile == Vector2i(8, 9), "predictor: a ghost is predicted like a player")

	# A reconnect starts input numbers again from 1: inputs from the old connection are dropped.
	clock = _fed_clock(10)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 40, Vector2i(5, 5), "down", 0, false, false, 502.0)
	pred.on_input("right", 41, 505.0)
	pred.on_input("none", 1, 510.0)
	_check(pred.get_pending_count() == 1, "predictor: a reconnect drops the old connection's inputs")

	# The server forgets the direction held on a closed connection. You held up, the connection dropped, and 400 ms
	# later the new one sends left before its first snapshot: you are not walked up in between.
	clock = _fed_clock(10)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 0, Vector2i(5, 5), "down", 0, false, false, 502.0)
	pred.on_input("up", 40, 505.0)
	clock.observe(11, 552.0)
	pred.on_snapshot(11, 40, Vector2i(5, 4), "up", 0, false, false, 552.0)
	pred.on_input("left", 1, 952.0)
	out = pred.update(952.0, open_map)
	_check(out.tile == Vector2i(4, 4), "predictor: a reconnect forgets the direction the old connection held (at %s)" % out.tile)

	# The lead is measured from when inputs are used: here the server uses each one 1.3 ticks after it is sent.
	clock = _fed_clock(10)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 0, Vector2i(5, 5), "down", 0, false, false, 502.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	now = 510.0
	var tick := 10
	var queued: Array[Dictionary] = []
	for seq in range(1, 25):
		now += rng.randf_range(60.0, 140.0)
		while (tick + 1) * 50.0 + 2.0 <= now:
			tick += 1
			clock.observe(tick, tick * 50.0 + 2.0)
			var ack := 0
			for q in queued:
				if q.at <= tick:
					ack = q.seq
			pred.on_snapshot(tick, ack, Vector2i(5, 5), "down", 0, false, false, tick * 50.0 + 2.0)
		pred.on_input("none", seq, now)
		queued.append({"seq": seq, "at": ceili(clock.tick_at(now) + 1.3)})
	_check(absf(pred.get_lead_ticks() - 1.3) < 0.35, "predictor: measures a 1.3 tick lead (got %.2f)" % pred.get_lead_ticks())

	# After a 300 ms pause on the server, a key press still slides on the next frames. Were the clock to jump back
	# when it noticed the pause, the present tick would wait for it and the step would hold still for about 18 frames.
	clock = ServerClock.new()
	clock.reset(20)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	var arrival_of := func(t: int) -> float:
		return t * 50.0 + 2.0 + (300.0 if t >= 60 else 0.0)
	var next_tick := 0
	var pressed := false
	var frames_still := -1
	now = 0.0
	while now < 4600.0:
		while arrival_of.call(next_tick) <= now:
			clock.observe(next_tick, arrival_of.call(next_tick))
			pred.on_snapshot(next_tick, 0, Vector2i(5, 5), "down", 0, false, false, arrival_of.call(next_tick))
			next_tick += 1
		if not pressed and next_tick > 60 + ServerClock.OFFSET_WINDOW:
			# The clock has just let go of the snapshots from before the pause.
			pred.on_input("right", 1, now)
			pressed = true
			frames_still = 0
		out = pred.update(now, open_map)
		if pressed and frames_still >= 0:
			if out.position.x > 5.0:
				frames_still = -1 - frames_still
			else:
				frames_still += 1
		now += 1000.0 / 60.0
	var waited := -1 - frames_still if frames_still < 0 else frames_still
	_check(frames_still < 0 and waited <= 1,
		"predictor: after a server pause, a key press slides at once (%d frames standing)" % waited)

	# An input the server never uses is dropped LOST_INPUT_TICKS after it was first due, even with a snapshot every
	# tick moving it on.
	clock = _fed_clock(10)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 0, Vector2i(5, 5), "down", 0, false, false, 502.0)
	pred.on_input("right", 1, 510.0)
	var kept_until := -1
	for t in range(11, 11 + LocalPredictor.LOST_INPUT_TICKS + 5):
		clock.observe(t, t * 50.0 + 2.0)
		pred.on_snapshot(t, 0, Vector2i(5, 5), "down", 0, false, false, t * 50.0 + 2.0)
		if pred.get_pending_count() == 1:
			kept_until = t
	_check(pred.get_pending_count() == 0 and kept_until >= 11 + LocalPredictor.LOST_INPUT_TICKS - 1,
		"predictor: an input never used is dropped %d ticks after it was due (kept until tick %d)"
			% [LocalPredictor.LOST_INPUT_TICKS, kept_until])

	# A key held when you join a match already under way is sent before the first snapshot. It is due from that
	# snapshot, not from tick 0, so it is not taken as lost on the next one.
	clock = _fed_clock(51)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_input("right", 1, 2550.0)
	pred.on_snapshot(51, 0, Vector2i(5, 5), "down", 0, false, false, 2552.0)
	clock.observe(52, 2602.0)
	pred.on_snapshot(52, 0, Vector2i(5, 5), "right", 0, false, false, 2602.0)
	_check(pred.get_pending_count() == 1, "predictor: an input sent before the first snapshot is kept")

	# The connection drops while you hold a key: the server stops you, so the prediction stops too.
	clock = _fed_clock(10)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 0, Vector2i(5, 5), "down", 0, false, false, 502.0)
	pred.on_input("right", 1, 505.0)
	clock.observe(11, 552.0)
	pred.on_snapshot(11, 1, Vector2i(6, 5), "right", 0, false, false, 552.0)
	pred.suspend_input()
	pred.on_input("none", 0, 560.0)
	_check(pred.update(1552.0, open_map).tile == Vector2i(6, 5), "predictor: a dropped connection stops a held walk")

	# Becoming a ghost while holding a key: the server drops the direction held, so the ghost stands until your next
	# input reaches it.
	clock = _fed_clock(10)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 0, Vector2i(5, 5), "down", 0, false, false, 502.0)
	clock.observe(11, 552.0)
	pred.on_snapshot(11, 0, Vector2i(5, 5), "down", 0, false, true, 552.0)
	pred.on_input("right", 1, 560.0)
	clock.observe(12, 602.0)
	pred.on_snapshot(12, 1, Vector2i(5, 5), "right", 0, false, true, 602.0)
	clock.observe(13, 652.0)
	pred.on_snapshot(13, 1, Vector2i(9, 9), "down", 0, true, true, 652.0)
	_check(pred.update(1200.0, open_map).tile == Vector2i(9, 9),
		"predictor: a new ghost does not walk on with the key held before")

	# The same when the ghost comes in a repeat of the last tick, with the inputs it used.
	clock = _fed_clock(10)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock)
	pred.on_snapshot(10, 0, Vector2i(5, 5), "down", 0, false, false, 502.0)
	clock.observe(11, 552.0)
	pred.on_snapshot(11, 0, Vector2i(5, 5), "down", 0, false, true, 552.0)
	pred.on_input("right", 1, 560.0)
	_check(pred.on_snapshot(11, 1, Vector2i(9, 9), "down", 0, true, true, 570.0), "predictor: a ghost in a repeated tick lands at once")
	clock.observe(12, 602.0)
	pred.on_snapshot(12, 1, Vector2i(9, 9), "down", 0, true, true, 602.0)
	_check(pred.update(1200.0, open_map).tile == Vector2i(9, 9),
		"predictor: a ghost from a repeated tick does not walk on with the key held before")

	# Ice terrain: local prediction matches the server's 3-tick ice steps without stepping backwards.
	var ice_row := func(tile: Vector2i) -> String:
		return "i" if tile.y == 5 else "."
	clock = _fed_clock(10)
	pred = LocalPredictor.new()
	pred.reset(20, 5.0, clock, ice_row)
	pred.on_snapshot(10, 0, Vector2i(2, 5), "down", 0, false, false, 502.0)
	pred.on_input("right", 1, 510.0)
	var ice_server := {"tile": Vector2i(2, 5), "facing": "down", "next_move_tick": 11.0, "speed": 0, "is_ghost": false}
	var ice_backwards := 0
	var ice_last_x := 2.0
	now = 552.0
	for t in range(11, 35):
		MovementSim.simulate_tick(ice_server, "right", t, 4.0, open_map, ice_row)
		clock.observe(t, t * 50.0 + 2.0)
		pred.on_snapshot(t, 1, ice_server.tile, ice_server.facing, 0, false, false, t * 50.0 + 2.0)
		for frame in 3:
			now = t * 50.0 + 2.0 + frame * (50.0 / 3.0)
			out = pred.update(now, open_map)
			if out.position.x < ice_last_x - 0.0001:
				ice_backwards += 1
			ice_last_x = out.position.x
	_check(ice_server.tile.x == 10 and ice_backwards == 0,
		"predictor: walking on ice matches server 3-tick pace with no backwards steps (tile %s, backwards %d)"
			% [ice_server.tile, ice_backwards])

	# Mud and quicksand terrain: local prediction matches the server's 5- and 6-tick steps without stepping backwards.
	for slow_case: Dictionary in [{"terrain": "m", "expected_x": 7, "label": "mud"}, {"terrain": "q", "expected_x": 6, "label": "quicksand"}]:
		var row_terrain := func(tile: Vector2i) -> String:
			return slow_case.terrain if tile.y == 5 else "."
		clock = _fed_clock(10)
		pred = LocalPredictor.new()
		pred.reset(20, 5.0, clock, row_terrain)
		pred.on_snapshot(10, 0, Vector2i(2, 5), "down", 0, false, false, 502.0)
		pred.on_input("right", 1, 510.0)
		var slow_server := {"tile": Vector2i(2, 5), "facing": "down", "next_move_tick": 11.0, "speed": 0, "is_ghost": false}
		var slow_backwards := 0
		var slow_last_x := 2.0
		for t in range(11, 35):
			MovementSim.simulate_tick(slow_server, "right", t, 4.0, open_map, row_terrain)
			clock.observe(t, t * 50.0 + 2.0)
			pred.on_snapshot(t, 1, slow_server.tile, slow_server.facing, 0, false, false, t * 50.0 + 2.0)
			for frame in 3:
				now = t * 50.0 + 2.0 + frame * (50.0 / 3.0)
				out = pred.update(now, open_map)
				if out.position.x < slow_last_x - 0.0001:
					slow_backwards += 1
				slow_last_x = out.position.x
		_check(slow_server.tile.x == int(slow_case.expected_x) and slow_backwards == 0,
			"predictor: walking on %s matches server pace with no backwards steps (tile %s, backwards %d)"
				% [slow_case.label, slow_server.tile, slow_backwards])


# --- RemoteInterpolator ----------------------------------------------------------------------------------------

func _remote(x: int, y: int, facing := "right", hp := 3, speed := 0) -> Dictionary:
	var d := {"playerId": 2, "squadId": 2, "x": x, "y": y, "facing": facing, "hp": hp}
	if speed > 0:
		d["powerUps"] = {"speed": speed}
	return d


func _check_remote_interpolator() -> void:
	var clock := ServerClock.new()
	clock.reset(20)
	var interp := RemoteInterpolator.new()
	interp.reset(20, 5.0, clock)

	clock.observe(0, 2.0)
	var placed: Dictionary = interp.push_snapshot(0, [{"playerId": 1, "x": 1, "y": 1, "facing": "down", "hp": 3}, _remote(2, 2)], 1, {})
	_check(placed.has(2) and placed[2].tile == Vector2i(2, 2), "interpolator: the first snapshot places a player at once")
	_check(not placed.has(1), "interpolator: leaves your own player alone")

	# Walking right one tile every 4 ticks, snapshots arriving with up to 60 ms of jitter: drawn moving evenly.
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var x := 2
	var arrivals: Array[Dictionary] = []
	var last_arrival := 0.0
	for tick in range(1, 60):
		if tick % 4 == 0 and x < 14:
			x += 1
		last_arrival = maxf(last_arrival, tick * 50.0 + 2.0 + rng.randf_range(0.0, 60.0))
		arrivals.append({"tick": tick, "at": last_arrival, "x": x})
	var now := 2.0
	var positions: Array[float] = []
	var i := 0
	while now < 3200.0:
		now += 1000.0 / 60.0
		while i < arrivals.size() and arrivals[i].at <= now:
			clock.observe(arrivals[i].tick, arrivals[i].at)
			interp.push_snapshot(arrivals[i].tick, [_remote(arrivals[i].x, 2)], 1, {})
			i += 1
		positions.append(interp.sample(2, now).position.x)
	var backwards := 0
	var stops := 0
	var moving_frames := 0
	var started := false
	for j in range(1, positions.size()):
		var step := positions[j] - positions[j - 1]
		if step < -0.0001:
			backwards += 1
		if step > 0.0001:
			started = true
			moving_frames += 1
		elif started and positions[j] < 13.999:
			stops += 1
	_check(backwards == 0, "interpolator: never draws a step backwards (%d)" % backwards)
	_check(stops == 0, "interpolator: no stops between steps despite jitter (%d frames)" % stops)
	_check(is_equal_approx(positions.back(), 14.0), "interpolator: ends on the last tile")
	var speed := 12.0 / (moving_frames / 60.0)
	_check(absf(speed - 5.0) < 0.6, "interpolator: walks at 5 tiles a second (got %.2f)" % speed)
	_check(interp.get_buffer_ticks() > 0.8 and interp.get_buffer_ticks() < 2.5,
		"interpolator: buffers about the measured jitter (got %.2f ticks)" % interp.get_buffer_ticks())

	# A speed power-up: steps every 2 ticks slide in 2 ticks.
	clock.reset(20)
	interp.reset(20, 5.0, clock)
	clock.observe(0, 2.0)
	interp.push_snapshot(0, [_remote(2, 2, "right", 3, 2)], 1, {})
	for tick in range(1, 30):
		clock.observe(tick, tick * 50.0 + 2.0)
		interp.push_snapshot(tick, [_remote(2 + tick / 2, 2, "right", 3, 2)], 1, {})
	var sample: Dictionary = interp.sample(2, 20 * 50.0 + 2.0)
	_check(is_equal_approx(sample.speed, 10.0), "interpolator: speed 2 walks 10 tiles a second (got %.1f)" % sample.speed)

	# Ice terrain: steps every 3 ticks slide at 20 / 3 tiles a second.
	var ice_only := func(_tile: Vector2i) -> String:
		return "i"
	clock.reset(20)
	interp.reset(20, 5.0, clock, ice_only)
	clock.observe(0, 2.0)
	interp.push_snapshot(0, [_remote(2, 2, "right", 3, 0)], 1, {})
	for tick in range(1, 25):
		clock.observe(tick, tick * 50.0 + 2.0)
		@warning_ignore("integer_division")
		interp.push_snapshot(tick, [_remote(2 + tick / 3, 2, "right", 3, 0)], 1, {})
	var ice_sample: Dictionary = interp.sample(2, 20 * 50.0 + 2.0)
	_check(is_equal_approx(ice_sample.speed, 20.0 / 3.0),
		"interpolator: ice walks at 6.67 tiles a second (got %.2f)" % ice_sample.speed)

	# Mud terrain: steps every 5 ticks slide at 20 / 5 = 4.0 tiles a second.
	var mud_only := func(_tile: Vector2i) -> String:
		return "m"
	clock.reset(20)
	interp.reset(20, 5.0, clock, mud_only)
	clock.observe(0, 2.0)
	interp.push_snapshot(0, [_remote(2, 2, "right", 3, 0)], 1, {})
	for tick in range(1, 25):
		clock.observe(tick, tick * 50.0 + 2.0)
		@warning_ignore("integer_division")
		interp.push_snapshot(tick, [_remote(2 + tick / 5, 2, "right", 3, 0)], 1, {})
	var mud_sample: Dictionary = interp.sample(2, 20 * 50.0 + 2.0)
	_check(is_equal_approx(mud_sample.speed, 4.0),
		"interpolator: mud walks at 4.0 tiles a second (got %.2f)" % mud_sample.speed)

	# Quicksand terrain: steps every 6 ticks slide at 20 / 6 = 3.33 tiles a second.
	var qs_only := func(_tile: Vector2i) -> String:
		return "q"
	clock.reset(20)
	interp.reset(20, 5.0, clock, qs_only)
	clock.observe(0, 2.0)
	interp.push_snapshot(0, [_remote(2, 2, "right", 3, 0)], 1, {})
	for tick in range(1, 25):
		clock.observe(tick, tick * 50.0 + 2.0)
		@warning_ignore("integer_division")
		interp.push_snapshot(tick, [_remote(2 + tick / 6, 2, "right", 3, 0)], 1, {})
	var qs_sample: Dictionary = interp.sample(2, 20 * 50.0 + 2.0)
	_check(is_equal_approx(qs_sample.speed, 20.0 / 6.0),
		"interpolator: quicksand walks at 3.33 tiles a second (got %.2f)" % qs_sample.speed)

	# A knockout and a jump of more than one tile place the player at once.
	clock.observe(30, 30 * 50.0 + 2.0)
	placed = interp.push_snapshot(30, [_remote(17, 2, "right", 0)], 1, {})
	_check(placed.has(2) and placed[2].tile == Vector2i(17, 2), "interpolator: a knockout places the player at once")
	clock.reset(20)
	interp.reset(20, 5.0, clock)
	clock.observe(0, 2.0)
	interp.push_snapshot(0, [_remote(2, 2)], 1, {})
	clock.observe(1, 52.0)
	placed = interp.push_snapshot(1, [_remote(6, 7)], 1, {})
	_check(placed.has(2) and placed[2].tile == Vector2i(6, 7), "interpolator: a jump places the player at once")

	# Turning on the spot shows once the buffered time reaches it.
	clock.observe(2, 102.0)
	interp.push_snapshot(2, [_remote(6, 7, "up")], 1, {})
	_check(interp.sample(2, 102.0).facing == "right", "interpolator: a turn waits for the buffer")
	_check(interp.sample(2, 400.0).facing == "up", "interpolator: then shows")

	# Players missing from a snapshot are dropped.
	clock.observe(3, 152.0)
	interp.push_snapshot(3, [], 1, {})
	_check(interp.sample(2, 160.0).is_empty(), "interpolator: drops players that left")


## Walk to (5, 2) at tick 12 and hold back tick 16. The first sample uses a one-tick buffer.
func _walking_remote(can_enter: Callable = Callable(), last_state := {}) -> RemoteInterpolator:
	var clock := ServerClock.new()
	clock.reset(20)
	var interp := RemoteInterpolator.new()
	interp.reset(20, 5.0, clock, Callable(), can_enter)
	for tick in range(16):
		clock.observe(tick, tick * 50.0)
		var state := last_state if tick == 15 and not last_state.is_empty() else _remote(2 + tick / 4, 2)
		interp.push_snapshot(tick, [state], 1, {})
	return interp


func _check_late_snapshots() -> void:
	var centre := Vector2(5, 2)
	var interp := _walking_remote()
	_check(interp.sample(2, 900.0).position == Vector2(5.25, 2), "late: walks another quarter tile in one tick")
	_check(interp.sample(2, 950.0).position == Vector2(5.5, 2), "late: reaches half a tile")
	_check(interp.sample(2, 2000.0).position == Vector2(5.5, 2), "late: stays capped after slide history expires")
	_check(interp.sample(2, 2050.0).position == Vector2(5.5, 2), "late: holds position with empty history")

	var blocked := func(tile: Vector2i) -> bool:
		return tile != Vector2i(6, 2)
	interp = _walking_remote(blocked)
	_check(interp.sample(2, 950.0).position == centre, "late: stops before a wall, crate or collapsed tile")
	var bomb := func(tile: Vector2i, bomb_pass: bool) -> bool:
		return tile != Vector2i(6, 2) or bomb_pass
	interp = _walking_remote(bomb)
	_check(interp.sample(2, 950.0).position == centre, "late: stops before a bomb")
	var powered := _remote(5, 2)
	powered.powerUps = {"bombPass": true}
	interp = _walking_remote(bomb, powered)
	_check(interp.sample(2, 950.0).position == Vector2(5.5, 2), "late: Bomb Pass allows walking over a bomb")
	interp = _walking_remote(Callable(), _remote(5, 2, "up"))
	_check(interp.sample(2, 950.0).position == centre, "late: a turn during cooldown cancels walking")

	interp = _walking_remote()
	interp.push_snapshot(16, [_remote(5, 2, "right", 0)], 1, {})
	_check(interp.sample(2, 1200.0).position == centre, "late: knockout cancels walking")
	interp = _walking_remote()
	interp.push_snapshot(16, [_remote(5, 2)], 1, {2: {"mode": "ghost"}})
	_check(interp.sample(2, 1200.0).position == centre, "late: becoming a ghost cancels walking")
	var ghost_clock := ServerClock.new()
	ghost_clock.reset(20)
	interp.reset(20, 5.0, ghost_clock)
	for tick in range(15):
		ghost_clock.observe(tick, tick * 50.0)
		interp.push_snapshot(tick, [_remote(3 + tick / 5, 2, "right", 0)], 1, {2: {"mode": "ghost"}})
	_check(interp.sample(2, 950.0).position == centre, "late: a moving ghost stops at its last confirmed tile")
	interp = _walking_remote()
	interp.push_snapshot(16, [_remote(8, 2)], 1, {})
	_check(interp.sample(2, 1200.0).position == Vector2(8, 2), "late: a jump cancels walking")

	interp = _walking_remote()
	var before: Vector2 = interp.sample(2, 925.0).position
	interp.push_snapshot(16, [_remote(6, 2)], 1, {})
	_check(before == Vector2(5.375, 2) and interp.sample(2, 925.0).position == before,
		"late: the real step replaces the prediction without a jump")
	_check(interp.sample(2, 1000.0).position.x > 5.5, "late: the real step continues past half a tile")

	interp = _walking_remote()
	var follower := GridFollower.new()
	follower.place(interp.sample(2, 950.0).position)
	interp.push_snapshot(16, [_remote(5, 2)], 1, {})
	var stopped := interp.sample(2, 950.0)
	_check(stopped.position == centre, "late: a confirmed stop cancels the prediction")
	follower.follow(stopped.position, stopped.speed, 1.0 / 60.0)
	_check(follower.position.x > 5.0 and follower.position.x < 5.5, "late: walks back without snapping")
	for frame in range(2):
		follower.follow(stopped.position, stopped.speed, 1.0 / 60.0)
	_check(follower.position == centre, "late: returns to the centre within three frames")


func _check_snapshot_gaps() -> void:
	for gap_ms in [200, 400]:
		var before := _replay_gap(gap_ms, false)
		var after := _replay_gap(gap_ms, true)
		_check(after.still < before.still, "late: less time standing still with %d ms gaps" % gap_ms)
		_check(after.correction < before.correction, "late: smaller corrections with %d ms gaps" % gap_ms)
		if _verbose:
			print("%d ms gap every 5 s | standstill (s/min) %.3f -> %.3f | max correction (tiles) %.3f -> %.3f" % [
				gap_ms, before.still, after.still, before.correction, after.correction])


## Replay a minute at 60 fps after one second of warmup. Delay each burst starting at a step boundary.
## Blocking only speculative steps reproduces the old behaviour with the same clock, slides and follower.
func _replay_gap(gap_ms: int, extrapolate: bool) -> Dictionary:
	var clock := ServerClock.new()
	clock.reset(20)
	var interp := RemoteInterpolator.new()
	interp.reset(20, 5.0, clock, Callable(), func(_tile: Vector2i) -> bool: return extrapolate)
	var follower := GridFollower.new()
	var still_frames := 0
	var max_correction := 0.0
	var next_tick := 0
	for frame in range(61 * 60):
		var now := frame * 1000.0 / 60.0
		var tick := frame / 3
		var burst := tick >= 100 and tick % 100 < gap_ms / 50 - 1
		var releasing := not burst and next_tick < tick
		var predicted: Vector2 = interp.sample(2, now).position if releasing else Vector2.ZERO
		while not burst and next_tick <= tick:
			clock.observe(next_tick, now)
			interp.push_snapshot(next_tick, [_remote(2 + next_tick / 4, 2)], 1, {})
			next_tick += 1
		var target := interp.sample(2, now)
		if releasing:
			# Compare targets at the same instant, excluding ordinary movement during the frame.
			max_correction = maxf(max_correction, predicted.distance_to(target.position))
		var previous := follower.position
		follower.follow(target.position, target.speed, 1.0 / 60.0)
		if frame >= 60 and follower.position == previous:
			still_frames += 1
	return {"still": still_frames / 60.0, "correction": max_correction}


# --- MatchView -------------------------------------------------------------------------------------------------

## A match on an open MAP_SIZE map with you (player 1) and a rival (player 2), its clock driven by hand from 0 ms.
## movement is match_start.movement: empty for a grid match.
func _start_prediction_view(movement := {}) -> Node2D:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.clock_override_ms = 0.0
	var match_start := {
		"matchId": "pred-check", "tick": 0, "movementSpeed": 5,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)},
		"roster": [
			{"playerId": 1, "squadId": 1, "displayName": "Me"},
			{"playerId": 2, "squadId": 2, "displayName": "Rival"},
		],
	}
	if not movement.is_empty():
		match_start["movement"] = movement.duplicate()
	view.start_match(match_start, 1)
	await process_frame
	await process_frame
	return view


func _prediction_snapshot(tick: int, ack: int, me: Vector2i, rival: Vector2i, rival_hp := 3) -> Dictionary:
	return {
		"matchId": "pred-check", "tick": tick, "ackSeq": ack, "elapsedMs": tick * 50,
		"players": [
			{"playerId": 1, "squadId": 1, "x": me.x, "y": me.y, "facing": "down", "hp": 3},
			{"playerId": 2, "squadId": 2, "x": rival.x, "y": rival.y, "facing": "left", "hp": rival_hp},
		],
		"bombs": [], "explosions": [], "tileChanges": [],
	}


## Runs the view's frames at 60 fps for ms milliseconds of its clock. view comes last for Callable.bind().
func _run_frames(ms: float, view: Node2D) -> void:
	var end: float = view.clock_override_ms + ms
	while view.clock_override_ms < end:
		view.clock_override_ms += 1000.0 / 60.0
		view._process(1.0 / 60.0)


func _check_match_view() -> void:
	var view := await _start_prediction_view()
	var map: Node = view.get_node("Map")
	var snapshot := _prediction_snapshot
	var run := _run_frames.bind(view)

	view.clock_override_ms = 2.0
	_check(view.apply_snapshot(snapshot.call(0, 0, Vector2i(4, 4), Vector2i(10, 4))), "match: first snapshot applied")
	var me: Node2D = view._player_views[1]
	var rival: Node2D = view._player_views[2]
	_check(me.position == map.tile_center(Vector2i(4, 4)) and rival.position == map.tile_center(Vector2i(10, 4)),
		"match: players start on their tiles")

	# A sent key moves you on the next frame, with no snapshot yet.
	view.clock_override_ms = 20.0
	view._on_move_input_changed("right", 1)
	run.call(17.0)
	_check(me.position.x > map.tile_center(Vector2i(4, 4)).x and me.is_sliding(), "match: a key moves you at once")
	var x_before: float = me.position.x
	view.clock_override_ms = 52.0
	view.apply_snapshot(snapshot.call(1, 0, Vector2i(4, 4), Vector2i(10, 4)))
	run.call(17.0)
	_check(me.position.x >= x_before, "match: an older snapshot does not pull you back")
	view._on_move_input_changed("none", 2)

	# The server steps you at tick 2 and then uses the release. The rival's step slides after the buffer.
	for tick in range(2, 8):
		view.clock_override_ms = tick * 50.0 + 2.0
		var ack := 1 if tick == 2 else 2
		view.apply_snapshot(snapshot.call(tick, ack, Vector2i(5, 4), Vector2i(9, 4) if tick >= 4 else Vector2i(10, 4)))
		run.call(48.0)
	run.call(400.0)
	# Tick 8 is the first chance to step again. Until it arrives the rival keeps walking half a tile.
	var halfway: Vector2 = map.tile_center(Vector2i(9, 4)).lerp(map.tile_center(Vector2i(8, 4)), 0.5)
	_check(rival.position.is_equal_approx(halfway), "match: the rival walks half a tile during the gap")
	view.apply_snapshot(snapshot.call(8, 2, Vector2i(5, 4), Vector2i(9, 4)))
	run.call(100.0)
	_check(rival.position == map.tile_center(Vector2i(9, 4)) and not rival.is_sliding(), "match: the rival slid to their new tile")
	_check(me.position == map.tile_center(Vector2i(5, 4)), "match: you end on the server's tile")

	# A knockout puts the rival on their tile at once.
	view.clock_override_ms += 50.0
	view.apply_snapshot(snapshot.call(9, 2, Vector2i(5, 4), Vector2i(8, 4), 0))
	_check(rival.position == map.tile_center(Vector2i(8, 4)) and not rival.is_sliding(), "match: a knockout places the rival at once")
	view.free()

	# A correction too far to walk: you walk right while snapshots stall, and the next one shows a bomb kept you on
	# your tile. The follower jumps back, and the sprite goes with it instead of staying where it was drawn.
	view = await _start_prediction_view()
	map = view.get_node("Map")
	run = _run_frames.bind(view)
	for tick in range(0, 20):
		view.clock_override_ms = tick * 50.0 + 2.0
		view.apply_snapshot(snapshot.call(tick, 0, Vector2i(3, 4), Vector2i(12, 8)))
		run.call(48.0)
	me = view._player_views[1]
	view._on_move_input_changed("right", 1)
	run.call(800.0)
	view._on_move_input_changed("none", 2)
	run.call(400.0)
	_check(me.position.x >= map.tile_center(Vector2i(7, 4)).x and not me.is_sliding(),
		"match: walked on ahead while snapshots stalled (x %.0f)" % me.position.x)
	view.clock_override_ms += 2.0
	var blocked: Dictionary = snapshot.call(20, 2, Vector2i(3, 4), Vector2i(12, 8))
	blocked.bombs = [{"bombId": 1, "x": 4, "y": 4, "fuseRemainingMs": 2000, "fuseDurationMs": 2500,
		"blastCells": [{"x": 4, "y": 4}]}]
	view.apply_snapshot(blocked)
	run.call(17.0)
	_check(me.position == map.tile_center(Vector2i(3, 4)),
		"match: a correction too far to walk puts you back on the server's tile (x %.0f, not %.0f)"
			% [me.position.x, map.tile_center(Vector2i(3, 4)).x])
	view.free()


# --- Even walking ----------------------------------------------------------------------------------------------

## Holds right along an open row, drawn at 60 and 144 frames a second, with snapshots from a server ticking every
## 51.4 ms over localhost. Every frame should move about as far as a steady walk does. A step that starts sliding only
## on the first frame after its tick leaves you standing on each tile centre for part of a frame, five times a second.
func _check_even_walk() -> void:
	var open_row := func(tile: Vector2i) -> bool:
		return tile.y == 0 and tile.x >= 0 and tile.x < 200
	for fps: int in [60, 144]:
		var clock := ServerClock.new()
		clock.reset(20)
		var pred := LocalPredictor.new()
		pred.reset(20, 5.0, clock)
		var follower := GridFollower.new()
		var server := {"tile": Vector2i.ZERO, "facing": "right", "next_move_tick": 1.0, "speed": 0, "is_ghost": false}
		var inbox: Array[Dictionary] = [{"at": 1.0, "tick": 0, "ack": 0, "tile": Vector2i.ZERO}]
		var period := 51.4
		var frame_ms := 1000.0 / fps
		var steady := frame_ms / (4.0 * period)
		var tick := 0
		var tick_at := period
		var frame_at := 7.0
		var last_x := 0.0
		var frames := 0
		var slow := 0
		# Pressed before the first snapshot. It reaches the server 1 ms later, in time for tick 1.
		pred.on_input("right", 1, 0.0)
		while frame_at < 7000.0:
			if tick_at <= frame_at:
				tick += 1
				MovementSim.simulate_tick(server, "right", tick, 4.0, open_row)
				inbox.append({"at": tick_at + 1.0, "tick": tick, "ack": 1, "tile": server.tile})
				tick_at += period
				continue
			while not inbox.is_empty() and float(inbox[0].at) <= frame_at:
				var snapshot: Dictionary = inbox.pop_front()
				clock.observe(snapshot.tick, frame_at)
				if pred.on_snapshot(snapshot.tick, snapshot.ack, snapshot.tile, "right", 0, false, false, frame_at):
					follower.place(Vector2(snapshot.tile))
			if clock.has_samples():
				var out: Dictionary = pred.update(frame_at, open_row)
				follower.follow(out.position, out.speed, frame_ms / 1000.0)
				# From 2 s on, once the clock has measured the server's pace.
				if frame_at >= 2000.0:
					frames += 1
					if follower.position.x - last_x < steady * 0.7:
						slow += 1
				last_x = follower.position.x
			frame_at += frame_ms
		_check(last_x > 25.0, "even walk at %d fps: keeps walking (%.1f tiles in 7 s)" % [fps, last_x])
		_check(frames > 0 and slow == 0,
			"even walk at %d fps: no frame moves less than 70%% of a steady walk (%d of %d did)" % [fps, slow, frames])


# --- Simulated matches -----------------------------------------------------------------------------------------

func _check_simulated_matches() -> void:
	var lan := NetSim.new()
	lan.label = "localhost"
	lan.run()
	_report(lan)
	_check(lan.local.teleports == 0 and lan.local.off_grid == 0, "localhost, you: no jumps, always on the grid")
	_check(lan.local.stops == 0, "localhost, you: no stops between tiles while walking (%d)" % lan.local.stops)
	_check(lan.local.reversals <= 1, "localhost, you: at most one step back in %d key changes (%d)" % [lan.key_changes, lan.local.reversals])
	_check(lan.press_latency_ms <= 17.0, "localhost, you: a key press shows on the next frame (%.0f ms)" % lan.press_latency_ms)
	_check(lan.local_end_matches, "localhost, you: end on the server's tile")
	_check(lan.remote.teleports == 0 and lan.remote.off_grid == 0 and lan.remote.reversals == 0,
		"localhost, others: no jumps, steps back or leaving the grid")
	_check(lan.remote.stops == 0, "localhost, others: no stops between tiles (%d)" % lan.remote.stops)
	_check(lan.remote_path_matches, "localhost, others: walk the server's path tile by tile")

	var wifi := NetSim.new()
	wifi.label = "Wi-Fi"
	wifi.seed = 5
	wifi.up_base_ms = 15.0
	wifi.up_jitter_ms = 50.0
	wifi.down_base_ms = 15.0
	wifi.down_jitter_ms = 50.0
	wifi.run()
	_report(wifi)
	_check(wifi.local.teleports == 0 and wifi.local.off_grid == 0, "Wi-Fi, you: no jumps, always on the grid")
	_check(wifi.local.reversals * 10 <= wifi.key_changes,
		"Wi-Fi, you: steps back after at most 1 in 10 key changes (%d in %d)" % [wifi.local.reversals, wifi.key_changes])
	_check(wifi.local.stops * 20 <= wifi.local.moving_frames / 12,
		"Wi-Fi, you: rarely stop between tiles (%d)" % wifi.local.stops)
	_check(wifi.press_latency_ms <= 17.0, "Wi-Fi, you: a key press shows on the next frame (%.0f ms)" % wifi.press_latency_ms)
	_check(wifi.local_end_matches, "Wi-Fi, you: end on the server's tile")
	_check(wifi.remote.teleports == 0 and wifi.remote.off_grid == 0 and wifi.remote.reversals == 0,
		"Wi-Fi, others: no jumps, steps back or leaving the grid")
	_check(wifi.remote.stops <= 2, "Wi-Fi, others: almost no stops between tiles (%d)" % wifi.remote.stops)
	_check(wifi.remote_path_matches, "Wi-Fi, others: walk the server's path tile by tile")


func _report(sim: NetSim) -> void:
	if _verbose:
		print("%s: you %s, %d key changes, press latency %.0f ms, lead %.2f ticks; others %s, buffer %.2f ticks" % [
			sim.label, sim.local, sim.key_changes, sim.press_latency_ms, sim.predictor.get_lead_ticks(), sim.remote,
			sim.interp.get_buffer_ticks()])
		for event in sim.local.events:
			print("  you: ", event)
		for event in sim.remote.events:
			print("  others: ", event)


## Glitch counts for one drawn player, frame by frame.
class Glitches:
	extends RefCounted
	var teleports := 0
	var off_grid := 0
	var reversals := 0
	var stops := 0
	var moving_frames := 0
	## The first few glitches, for --verbose.
	var events: Array[String] = []

	func note(what: String) -> void:
		if events.size() < 12:
			events.append(what)

	func _to_string() -> String:
		return "{moving %d frames, jumps %d, off grid %d, steps back %d, stops %d}" % [
			moving_frames, teleports, off_grid, reversals, stops]


## A small match against a model of the server: your player follows random keys (long walks, turns, taps and pauses),
## a bot walks a loop, and messages cross a network with optional delay and jitter, in order. The client side is
## wired like match.gd: one ServerClock, a LocalPredictor and a RemoteInterpolator, and a GridFollower per player.
class NetSim:
	extends RefCounted

	const ME := 1
	const BOT := 2
	const SIZE := Vector2i(24, 24)
	const LEGS: Array[Array] = [["right", 6], ["down", 4], ["left", 6], ["up", 4]]
	const DIRS: Array[String] = ["up", "down", "left", "right"]

	var label := ""
	var seed := 1
	var duration_ms := 30000.0
	var frame_ms := 1000.0 / 60.0
	var server_period_ms := 51.4
	var up_base_ms := 1.0
	var up_jitter_ms := 0.0
	var down_base_ms := 1.0
	var down_jitter_ms := 0.0

	var clock := ServerClock.new()
	var predictor := LocalPredictor.new()
	var interp := RemoteInterpolator.new()
	var local := Glitches.new()
	var remote := Glitches.new()
	var key_changes := 0
	var press_latency_ms := 0.0
	var local_end_matches := false
	var remote_path_matches := false

	var _rng := RandomNumberGenerator.new()
	var _walls: Dictionary[Vector2i, bool] = {}
	var _can_enter: Callable
	# Server
	var _tick := 0
	var _me := {}
	var _me_move := "none"
	var _me_ack := 0
	var _me_pending: Dictionary = {}
	var _bot := {}
	var _bot_leg := 0
	var _bot_leg_steps := 0
	var _bot_path: Array[Vector2i] = []
	var _to_server: Array[Dictionary] = []
	var _to_client: Array[Dictionary] = []
	var _last_up := 0.0
	var _last_down := 0.0
	# Client
	var _seq := 0
	var _held := ""
	var _wanted := ""
	var _next_action_at := 0.0
	var _tap_release_at := -1.0
	var _heartbeat_at := 0.0
	var _me_follower := GridFollower.new()
	var _bot_follower := GridFollower.new()
	var _local_frames: Array[Dictionary] = []
	var _remote_frames: Array[Vector2] = []
	var _drawn_bot_path: Array[Vector2i] = []
	var _press_waits: Array[float] = []
	var _pending_press: Dictionary = {}
	var _last_moved_at := 0.0

	func run() -> void:
		_rng.seed = seed
		for i in SIZE.x:
			for edge: Vector2i in [Vector2i(i, 0), Vector2i(i, SIZE.y - 1), Vector2i(0, i), Vector2i(SIZE.x - 1, i)]:
				_walls[edge] = true
		for wall: Vector2i in [Vector2i(6, 6), Vector2i(7, 6), Vector2i(10, 15), Vector2i(4, 18), Vector2i(9, 10),
				Vector2i(12, 12), Vector2i(3, 9)]:
			_walls[wall] = true
		_can_enter = func(tile: Vector2i) -> bool:
			return tile.x >= 0 and tile.y >= 0 and tile.x < SIZE.x and tile.y < SIZE.y and not _walls.has(tile)
		clock.reset(20)
		predictor.reset(20, 5.0, clock)
		interp.reset(20, 5.0, clock)
		_me = {"tile": Vector2i(6, 12), "facing": "down", "next_move_tick": 1.0, "speed": 0, "is_ghost": false}
		_bot = {"tile": Vector2i(14, 3), "facing": "down", "next_move_tick": 1.0, "speed": 0, "is_ghost": false}
		_bot_path.append(_bot.tile)
		_send_snapshot(0.0)
		var frame_at := 0.0
		var tick_at := server_period_ms
		var end := duration_ms + 1500.0
		while frame_at < end:
			if tick_at <= frame_at:
				_server_tick(tick_at)
				tick_at += server_period_ms + _rng.randf_range(0.0, 1.5)
			else:
				_client_frame(frame_at, frame_ms, frame_at < duration_ms)
				frame_at += frame_ms
		_measure()

	func _send_up(message: Dictionary, now: float) -> void:
		_last_up = maxf(_last_up, now + up_base_ms + _rng.randf_range(0.0, up_jitter_ms))
		message["at"] = _last_up
		_to_server.append(message)

	func _send_snapshot(now: float) -> void:
		_last_down = maxf(_last_down, now + down_base_ms + _rng.randf_range(0.0, down_jitter_ms))
		_to_client.append({"at": _last_down, "tick": _tick, "ack": _me_ack,
			"me": _me.tile, "me_facing": _me.facing, "bot": _bot.tile, "bot_facing": _bot.facing})

	func _server_tick(now: float) -> void:
		_tick += 1
		while not _to_server.is_empty() and _to_server[0].at <= now:
			var input: Dictionary = _to_server.pop_front()
			_me_pending = {"move": input.move, "seq": input.seq}
		if not _me_pending.is_empty():
			_me_move = _me_pending.move
			_me_ack = _me_pending.seq
			_me_pending = {}
		MovementSim.simulate_tick(_me, _me_move, _tick, 4.0, _can_enter)
		var leg: Array = LEGS[_bot_leg]
		if MovementSim.simulate_tick(_bot, leg[0], _tick, 4.0, _can_enter):
			_bot_path.append(_bot.tile)
			_bot_leg_steps += 1
			if _bot_leg_steps == leg[1]:
				_bot_leg = (_bot_leg + 1) % LEGS.size()
				_bot_leg_steps = 0
		_send_snapshot(now)

	func _client_frame(now: float, delta: float, playing: bool) -> void:
		# Keys first, as Godot handles input events before _process.
		if playing:
			_choose_keys(now)
		else:
			_wanted = ""
		if _wanted != _held:
			if _held.is_empty() and not _wanted.is_empty() and now - _last_moved_at >= 250.0 \
					and _can_enter.call(Vector2i(_me_follower.position.round()) + MovementSim.direction_vector(_wanted)):
				_pending_press = {"at": now, "dir": _wanted}
			_held = _wanted
			key_changes += 1
			_send_input(now)
		elif not _held.is_empty() and now >= _heartbeat_at:
			_send_input(now)
		# Snapshots read this frame, as Connection does before MatchView._process.
		while not _to_client.is_empty() and _to_client[0].at <= now:
			var s: Dictionary = _to_client.pop_front()
			clock.observe(s.tick, now)
			var placed := interp.push_snapshot(s.tick, [
				{"playerId": ME, "x": s.me.x, "y": s.me.y, "facing": s.me_facing, "hp": 3},
				{"playerId": BOT, "x": s.bot.x, "y": s.bot.y, "facing": s.bot_facing, "hp": 3},
			], ME, {})
			if placed.has(BOT):
				_bot_follower.place(Vector2(placed[BOT].tile))
			if predictor.on_snapshot(s.tick, s.ack, s.me, s.me_facing, 0, false, false, now):
				_me_follower.place(Vector2(s.me))
		if not clock.has_samples():
			return
		var mine := predictor.update(now, _can_enter)
		_me_follower.follow(mine.position, mine.speed, delta / 1000.0)
		var theirs := interp.sample(BOT, now)
		if not theirs.is_empty():
			_bot_follower.follow(theirs.position, theirs.speed, delta / 1000.0)
		if not _local_frames.is_empty() and _local_frames.back().p != _me_follower.position:
			_last_moved_at = now
		_local_frames.append({"t": now, "p": _me_follower.position, "held": _held})
		_remote_frames.append(_bot_follower.position)
		if not _pending_press.is_empty():
			var frames := _local_frames.size()
			if frames >= 2 and _local_frames[frames - 1].p != _local_frames[frames - 2].p:
				var moved: Vector2 = _local_frames[frames - 1].p - _local_frames[frames - 2].p
				if moved.normalized().is_equal_approx(Vector2(MovementSim.direction_vector(_pending_press.dir))):
					_press_waits.append(now - _pending_press.at)
				_pending_press = {}
			elif now - _pending_press.at > 300.0:
				_pending_press = {}

	func _send_input(now: float) -> void:
		_seq += 1
		_send_up({"seq": _seq, "move": _held if not _held.is_empty() else "none"}, now)
		predictor.on_input(_held if not _held.is_empty() else "none", _seq, now)
		_heartbeat_at = now + 1000.0

	## Long walks, turns without letting go, taps and pauses, in random order, towards open ground.
	func _choose_keys(now: float) -> void:
		if _tap_release_at >= 0.0 and now >= _tap_release_at:
			_wanted = ""
			_tap_release_at = -1.0
		if now < _next_action_at:
			return
		var roll := _rng.randf()
		var dir := _open_direction(_wanted)
		if roll < 0.45:
			_wanted = dir
			_next_action_at = now + _rng.randf_range(400.0, 1600.0)
		elif roll < 0.75:
			_wanted = dir
			_next_action_at = now + _rng.randf_range(150.0, 700.0)
		elif roll < 0.9:
			_wanted = dir
			_tap_release_at = now + _rng.randf_range(30.0, 120.0)
			_next_action_at = _tap_release_at + _rng.randf_range(50.0, 300.0)
		else:
			_wanted = ""
			_next_action_at = now + _rng.randf_range(200.0, 600.0)

	func _open_direction(avoid: String) -> String:
		var best := "right"
		var best_score := -1.0
		for dir in DIRS:
			if dir == avoid:
				continue
			var run := 0
			var tile: Vector2i = _me.tile + MovementSim.direction_vector(dir)
			while run < 8 and _can_enter.call(tile):
				run += 1
				tile += MovementSim.direction_vector(dir)
			var score := run + _rng.randf_range(0.0, 3.0)
			if score > best_score:
				best_score = score
				best = dir
		return best

	func _measure() -> void:
		var held_at := func(index: int) -> String:
			return _local_frames[index].held
		var points: Array[Vector2] = []
		for f in _local_frames:
			points.append(f.p)
		_count(points, local, held_at)
		_count(_remote_frames, remote, Callable())
		local_end_matches = _local_frames.back().p == Vector2(_me.tile)
		press_latency_ms = 0.0
		for wait in _press_waits:
			press_latency_ms = maxf(press_latency_ms, wait)
		# The tiles the drawn bot was nearest to, in order: a step drawn and taken back would show as A, B, A.
		var last := Vector2i(-1, -1)
		for p in _remote_frames:
			if Vector2i(p.round()) != last:
				last = Vector2i(p.round())
				_drawn_bot_path.append(last)
		var server_path := _bot_path.slice(0, _drawn_bot_path.size())
		remote_path_matches = _drawn_bot_path.size() > 20 and _drawn_bot_path == server_path

	static func on_grid(p: Vector2) -> bool:
		return absf(p.x - roundf(p.x)) < 0.0005 or absf(p.y - roundf(p.y)) < 0.0005

	func _count(points: Array[Vector2], out: Glitches, held_at: Callable) -> void:
		var last_dir := Vector2.ZERO
		var last_move_frame := -1000
		var still_run := 0
		for i in range(1, points.size()):
			var step := points[i] - points[i - 1]
			if not on_grid(points[i]):
				out.off_grid += 1
			if step.length() < 0.00001:
				still_run += 1
				continue
			out.moving_frames += 1
			if absf(step.x) + absf(step.y) > 0.45:
				out.teleports += 1
				out.note("jump at frame %d: %s -> %s" % [i, points[i - 1], points[i]])
			var dir := step.normalized()
			if i - last_move_frame <= 15 and dir.dot(last_dir) < -0.5:
				var held: String = held_at.call(i) if held_at.is_valid() else ""
				var reversed_to := _dir_name(dir)
				if held != reversed_to:
					out.reversals += 1
					out.note("step back at frame %d: %s -> %s, held %s" % [i, points[i - 1], points[i], held])
			if still_run > 0 and still_run <= 6 and dir.is_equal_approx(last_dir):
				var same_key: bool = not held_at.is_valid() or held_at.call(i) == held_at.call(i - still_run - 1)
				if same_key:
					out.stops += 1
					out.note("stop of %d frames before frame %d at %s" % [still_run, i, points[i - 1]])
			still_run = 0
			last_dir = dir
			last_move_frame = i

	static func _dir_name(dir: Vector2) -> String:
		if absf(dir.x) > absf(dir.y):
			return "right" if dir.x > 0.0 else "left"
		return "down" if dir.y > 0.0 else "up"


func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		printerr("FAIL: %s" % label)


# --- Free movement (#363) --------------------------------------------------------------------------------------

## blocker_at() for an open 20 x 20 map with walls: tile -> true. Outside the map is the edge.
static func _free_blocker(walls: Dictionary) -> Callable:
	return func(x: int, y: int) -> String:
		if x < 0 or y < 0 or x >= 20 or y >= 20:
			return "edge"
		return "wall" if walls.has(Vector2i(x, y)) else ""


static func _free_me(px: int, py: int, extra := {}) -> Dictionary:
	var me := {"px": px, "py": py, "facing": "down", "speed": 0, "ghost": false, "knocked_out": false,
		"bomb_pass": false, "kick": false, "bombs": 1}
	me.merge(extra, true)
	return me


## A predictor on an open 20 x 20 map, standing at (px, py) after its first snapshot at tick, with a clock fed one
## snapshot per tick 2 ms after each 50 ms. The present is then (now - 2) / 50 plus the default lead of half a tick.
func _free_predictor_at(tick: int, px: int, py: int, walls := {}) -> FreePredictor:
	var pred := FreePredictor.new()
	pred.reset(20, 5.0, FREE_MOVEMENT, _fed_clock(tick), _free_blocker(walls), Callable(), Vector2i(20, 20))
	pred.on_snapshot(tick, 0, _free_me(px, py), [], tick * 50.0 + 2.0)
	return pred


func _check_free_predictor() -> void:
	# A key pressed while standing moves you on the same frame, whatever the phase of the tick, by no more than half a
	# tick of walking: a press late in a tick is filed a tick later, so its first step is not squeezed into one frame.
	for phase: float in [0.02, 0.3, 0.5, 0.6, 0.95]:
		var pred := _free_predictor_at(10, 1200, 1200)
		var now := 2.0 + (10.5 + phase) * 50.0
		var tick := pred.file_tick("right", "none", now)
		pred.on_input("right", "none", false, 1, tick, now)
		var out := pred.update(now)
		var expected := 12 if phase <= FreePredictor.LATE_PRESS else 13
		_check(tick == expected, "free: a press at tick 11 + %.2f is filed under tick %d (got %d)" % [phase, expected, tick])
		var moved: float = out.position.x - 1200.0
		_check(moved >= 12.0 and moved <= 30.5 and out.position.y == 1200.0 and out.facing == "right",
			"free: a press at phase %.2f moves you on the same frame, at most half a tick (%.1f units)" % [phase, moved])
		var next := pred.update(now + 1000.0 / 60.0)
		_check(next.position.x > out.position.x, "free: and further on the next frame (phase %.2f)" % phase)

	# A change of keys while moving is filed a tick later, so the tick being drawn ends where it was heading.
	var pred := _free_predictor_at(10, 1200, 1200)
	var now := 2.0 + 10.8 * 50.0
	pred.on_input("right", "none", false, 1, pred.file_tick("right", "none", now), now)
	now += 50.0
	var before := pred.update(now)
	var tick := pred.file_tick("none", "none", now)
	pred.on_input("none", "none", false, 2, tick, now)
	var after := pred.update(now)
	# The present is tick 12.3: the tick being drawn is 13, so the release is filed under 14.
	_check(tick == 14, "free: a release while moving is filed a tick later (got %d)" % tick)
	_check(after.position.is_equal_approx(before.position), "free: a release does not pull you back (%s -> %s)" % [
		before.position, after.position])
	var settled := pred.update(now + 200.0)
	_check(settled.position == Vector2(1320, 1200), "free: you stop where the last tick took you (%s)" % settled.position)
	_check(pred.file_tick("none", "none", now + 200.0) >= 13, "free: ticks never go backwards")

	# Holding right and up flush against a wall (px = 1230): move2 slides you along it, as the server does.
	pred = _free_predictor_at(10, 1230, 1200, {Vector2i(6, 5): true})
	now = 2.0 + 10.6 * 50.0
	pred.on_input("right", "up", false, 1, pred.file_tick("right", "up", now), now)
	var slid := pred.update(now)
	_check(slid.position.x == 1230.0 and slid.position.y < 1200.0 and slid.facing == "up",
		"free: a blocked move falls back to move2 (%s, %s)" % [slid.position, slid.facing])


## The server disagrees: a wall the client learns about only from a snapshot stops you. You are pulled back smoothly,
## never further in a frame than the correction speed allows, and end where the server has you.
func _check_free_correction() -> void:
	var walls := {}
	var clock := _fed_clock(10)
	var pred := FreePredictor.new()
	pred.reset(20, 5.0, FREE_MOVEMENT, clock, _free_blocker(walls), Callable(), Vector2i(20, 20))
	pred.on_snapshot(10, 0, _free_me(1230, 1200), [], 502.0)
	var now := 510.0
	pred.on_input("right", "none", false, 1, pred.file_tick("right", "none", now), now)
	var last: Vector2 = pred.update(now).position
	var frame := 1000.0 / 60.0
	var max_step := 0.0
	var backwards_steps := 0
	var furthest: float = last.x
	var tick := 10
	while now < 1200.0:
		now += frame
		while (tick + 1) * 50.0 + 2.0 <= now:
			tick += 1
			clock.observe(tick, tick * 50.0 + 2.0)
			if tick == 12:
				walls[Vector2i(6, 5)] = true
			# The server had the wall all along: you stand flush against it at 1230, pushing.
			pred.on_snapshot(tick, 1, _free_me(1230, 1200, {"facing": "right"}), [], now)
		var drawn: Vector2 = pred.update(now).position
		max_step = maxf(max_step, drawn.distance_to(last))
		if drawn.x < last.x - 0.001:
			backwards_steps += 1
		furthest = maxf(furthest, drawn.x)
		last = drawn
	var limit := FreePredictor.MAX_CORRECTION_SPEED * frame + 60.0 * frame / 50.0
	_check(furthest > 1230.0, "free correction: you walked ahead before the server's answer (%.0f)" % furthest)
	_check(max_step <= limit, "free correction: no frame moves more than %.0f units (max %.1f)" % [limit, max_step])
	_check(backwards_steps >= 2, "free correction: pulled back over several frames, not at once (%d)" % backwards_steps)
	_check(last == Vector2(1230, 1200) and pred.get_offset() == Vector2.ZERO,
		"free correction: you end where the server has you (%s)" % last)

	# Further than SNAP_UNITS: put there at once.
	pred = _free_predictor_at(10, 1200, 1200)
	_check(pred.on_snapshot(11, 0, _free_me(1200 + 3 * 240, 1200), [], 560.0) and pred.get_offset() == Vector2.ZERO,
		"free correction: a jump of 3 tiles puts you there at once")
	_check(pred.update(560.0).position == Vector2(1920, 1200), "free correction: drawn at the new position")
	# Becoming a ghost puts you on the server's tile at once.
	pred = _free_predictor_at(10, 1200, 1200)
	_check(pred.on_snapshot(11, 0, _free_me(1440, 1200, {"ghost": true}), [], 560.0),
		"free correction: a ghost landing puts you there at once")
	# After a resume, the next snapshot puts you where it says.
	pred = _free_predictor_at(10, 1200, 1200)
	pred.suspend_input()
	_check(pred.on_snapshot(11, 0, _free_me(1260, 1200), [], 560.0), "free correction: a resume puts you there at once")


func _check_free_bombs() -> void:
	# Space shows your bomb at once, on your centre tile at the tick the press is filed under.
	var pred := _free_predictor_at(10, 1200, 1200)
	var now := 2.0 + 10.6 * 50.0
	pred.on_input("none", "none", true, 1, pred.file_tick("none", "none", now), now)
	pred.update(now)
	var bombs := pred.predicted_bombs()
	_check(bombs.size() == 1 and bombs.has(1) and bombs[1].cell == Vector2i(5, 5),
		"free bombs: Space shows a bomb on your tile at once (%s)" % [bombs])
	# One bomb slot: a second press shows nothing until the first is confirmed.
	pred.on_input("none", "none", true, 2, pred.file_tick("none", "none", now + 20.0), now + 20.0)
	pred.update(now + 20.0)
	_check(pred.predicted_bombs().size() == 1, "free bombs: no second bomb without a free slot")
	# The snapshot that used the press has the bomb: confirmed, and the real bomb takes its place.
	var real := [{"bombId": 7, "x": 5, "y": 5, "fuseRemainingMs": 1950, "fuseDurationMs": 2000}]
	pred._clock.observe(11, 552.0)
	pred.on_snapshot(11, 2, _free_me(1200, 1200), real, 560.0)
	var confirmed := pred.take_confirmed_bombs()
	pred.update(560.0)
	_check(confirmed == {1: 7} and pred.predicted_bombs().is_empty(),
		"free bombs: the server's bomb confirms the predicted one (%s)" % [confirmed])
	_check(pred.take_confirmed_bombs().is_empty(), "free bombs: a confirmation is handed over once")

	# The server has no bomb there: removed.
	pred = _free_predictor_at(10, 1200, 1200)
	pred.on_input("none", "none", true, 1, pred.file_tick("none", "none", now), now)
	pred.update(now)
	pred._clock.observe(11, 552.0)
	pred.on_snapshot(11, 1, _free_me(1200, 1200), [], 560.0)
	pred.update(560.0)
	_check(pred.predicted_bombs().is_empty() and pred.take_confirmed_bombs().is_empty(),
		"free bombs: a bomb the server did not place is removed")
	# A tile that already has a bomb, or a knocked-out player, shows none.
	pred = _free_predictor_at(10, 1200, 1200)
	pred.on_snapshot(10, 0, _free_me(1200, 1200), [{"bombId": 3, "x": 5, "y": 5, "fuseRemainingMs": 900}], 503.0)
	pred.on_input("none", "none", true, 1, pred.file_tick("none", "none", now), now)
	pred.update(now)
	_check(pred.predicted_bombs().is_empty(), "free bombs: none on a tile that already has a bomb")

	# Walking right: the bomb goes on the tile the server will use, where your walk takes you at that tick.
	pred = _free_predictor_at(10, 1200, 1200)
	now = 2.0 + 10.5 * 50.0
	pred.on_input("right", "none", false, 1, pred.file_tick("right", "none", now), now)
	now += 100.0
	var tick := pred.file_tick("right", "none", now)
	pred.on_input("right", "none", true, 2, tick, now)
	pred.update(now)
	bombs = pred.predicted_bombs()
	var expected := FreeMovementSim.center_tile(1200 + 60 * (tick - 10), 1200)
	_check(bombs.has(2) and bombs[2].cell == expected and int(bombs[2].tick) == tick,
		"free bombs: the bomb goes on your centre tile at its tick (%s, expected %s)" % [bombs, expected])
	# Once you leave it, your own bomb blocks you flush at tileCentre + 210 (colliderRadius 90).
	pred.on_input("left", "none", false, 3, pred.file_tick("left", "none", now + 400.0), now + 400.0)
	var back := pred.update(now + 1200.0)
	_check(back.position.x == float(expected.x * 240 + 210),
		"free bombs: your predicted bomb blocks you once you have left it (x %.0f)" % back.position.x)

	# Remote interpolator in free mode: interpolates smoothly in 2D through off-lane positions (including a four-tile
	# intersection) without snapping to tile lanes or reversing.
	var rclock := _fed_clock(10)
	var interp := RemoteInterpolator.new()
	interp.reset(20, 5.0, rclock)
	interp.set_free_movement(true)
	var r0 := [{"playerId": 2, "x": 6, "y": 5, "px": 1320, "py": 1200, "facing": "down", "hp": 3}]
	interp.push_snapshot(10, r0, 1, {})
	rclock.observe(11, 552.0)
	var r1 := [{"playerId": 2, "x": 6, "y": 6, "px": 1320, "py": 1320, "facing": "down", "hp": 3}]
	interp.push_snapshot(11, r1, 1, {})
	# A duplicate snapshot on the same tick updates in place without inserting a zero-length interval.
	interp.push_snapshot(11, r1, 1, {})
	var reversed := false
	var saw_off_both := false
	var prev_y := 5.0
	for step in range(1, 13):
		var at_ms := 552.0 + float(step) * (1000.0 / 60.0)
		var sample := interp.sample(2, at_ms)
		var pos: Vector2 = sample.position
		if absf(pos.x - roundf(pos.x)) > 0.1 and absf(pos.y - roundf(pos.y)) > 0.1:
			saw_off_both = true
		if pos.y < prev_y - 0.0001:
			reversed = true
		prev_y = pos.y
	_check(saw_off_both, "free remote: interpolates cleanly through a four-tile intersection without lane snapping")
	_check(not reversed, "free remote: monotonic 2D interpolation never bounces backwards")

	# Lead adaptation: one isolated 300 ms hiccup does not inflate the lead; a sustained spike decays back down during
	# active play (filed inputs arriving on time, with no heartbeats).
	var lclock := _fed_clock(10)
	var lpred := FreePredictor.new()
	lpred.reset(20, 5.0, FREE_MOVEMENT, lclock, _free_blocker({}), Callable(), Vector2i(20, 20))
	lpred.on_snapshot(10, 0, _free_me(1200, 1200), [], 502.0)
	var seq := 1
	var sent_at := 510.0
	var f0 := lpred.file_tick("right", "none", sent_at)
	lpred.on_input("right", "none", false, seq, f0, sent_at)
	for t in range(11, 18):
		lclock.observe(t, t * 50.0 + 2.0)
		lpred.on_snapshot(t, seq if t >= 17 else 0, _free_me(1200, 1200), [], t * 50.0 + 2.0)
	_check(lpred.get_lead_ticks() <= FreePredictor.DEFAULT_LEAD + 0.01,
		"free lead: one isolated 300 ms hiccup does not pin the lead (got %.2f)" % lpred.get_lead_ticks())
	# Sustained spike: 4 late inputs raise the lead, then active on-time inputs decay it back toward DEFAULT_LEAD.
	var cur_tick := 17
	for _i in 4:
		seq += 1
		var t_ms := cur_tick * 50.0 + 10.0
		var ft := lpred.file_tick("right", "none", t_ms)
		lpred.on_input("right", "none", false, seq, ft, t_ms)
		for _j in 5:
			cur_tick += 1
			lclock.observe(cur_tick, cur_tick * 50.0 + 2.0)
			lpred.on_snapshot(cur_tick, seq if _j == 4 else seq - 1, _free_me(1200, 1200), [], cur_tick * 50.0 + 2.0)
	var spiked := lpred.get_lead_ticks()
	_check(spiked > 2.0, "free lead: sustained latency raises the lead (got %.2f)" % spiked)
	for i in 64:
		seq += 1
		var t_ms := cur_tick * 50.0 + 10.0
		var move := "left" if i % 2 == 0 else "right"
		var ft := lpred.file_tick(move, "none", t_ms)
		lpred.on_input(move, "none", false, seq, ft, t_ms)
		# Snapshot confirms the input on its filed tick (arrived on time, no heartbeats).
		while cur_tick < ft:
			cur_tick += 1
			lclock.observe(cur_tick, cur_tick * 50.0 + 2.0)
			lpred.on_snapshot(cur_tick, seq if cur_tick == ft else seq - 1, _free_me(1200, 1200), [], cur_tick * 50.0 + 2.0)
	_check(lpred.get_lead_ticks() < spiked - 1.0,
		"free lead: active on-time play decays lead back down without heartbeats (from %.2f to %.2f)" % [spiked, lpred.get_lead_ticks()])

	# Frame hitch guard: a long frame gap before a snapshot introduces a correction must not collapse the offset on
	# that same frame.
	var hclock := _fed_clock(10)
	var hpred := FreePredictor.new()
	hpred.reset(20, 5.0, FREE_MOVEMENT, hclock, _free_blocker({}), Callable(), Vector2i(20, 20))
	hpred.on_snapshot(10, 0, _free_me(1200, 1200), [], 502.0)
	hpred.update(502.0)
	hclock.observe(11, 652.0)
	var snapped := hpred.on_snapshot(11, 0, _free_me(1080, 1200), [], 652.0)
	var first_frame := hpred.update(652.0)
	_check(not snapped and first_frame.position.x > 1190.0,
		"free correction: a frame hitch before a snapshot does not cut the correction on frame 0 (x %.1f)" % first_frame.position.x)

	# Terrain speed (ice/mud/quicksand), curses (slow/reverse/no_bomb), ghost mode, and kick-then-place on same cell.
	var terrains := {Vector2i(5, 5): "i", Vector2i(6, 5): "m", Vector2i(7, 5): "q"}
	var tpred := FreePredictor.new()
	tpred.reset(20, 5.0, FREE_MOVEMENT, _fed_clock(10), _free_blocker({}),
		func(cell: Vector2i) -> String: return str(terrains.get(cell, ".")), Vector2i(20, 20))
	tpred.on_snapshot(10, 0, _free_me(1200, 1200), [], 502.0)
	tpred.on_input("right", "none", false, 1, 11, 502.0)
	_check(tpred.update(552.0).position.x > 1275.0, "free terrain: ice accelerates predicted movement")
	# Reverse curse flips predicted direction; no_bomb blocks predicted bomb placement.
	var rpred := _free_predictor_at(10, 1200, 1200)
	rpred.on_snapshot(11, 0, _free_me(1200, 1200, {"curse_type": "reverse", "curse_remaining_ms": 5000}), [], 552.0)
	rpred.on_input("right", "none", false, 1, 12, 552.0)
	_check(rpred.update(602.0).position.x < 1200.0, "free curses: reverse curse flips predicted direction")
	var npred := _free_predictor_at(10, 1200, 1200)
	npred.on_snapshot(11, 0, _free_me(1200, 1200, {"curse_type": "no_bomb", "curse_remaining_ms": 5000}), [], 552.0)
	npred.on_input("none", "none", true, 1, 12, 552.0)
	npred.update(602.0)
	_check(npred.predicted_bombs().is_empty(), "free curses: no_bomb suppresses predicted bomb placement")
	# Ghost mode ignores stale speed upgrades (4/5 base speed = 48 units/tick -> at tick 12.5, 1200 + 1.5*48 = 1272)
	# and suppresses predicted bombs.
	var gpred := _free_predictor_at(10, 1200, 1200)
	gpred.on_snapshot(11, 0, _free_me(1200, 1200, {"ghost": true, "knocked_out": true, "speed": 2}), [], 552.0)
	gpred.on_input("right", "none", true, 1, 12, 552.0)
	var gpos := gpred.update(602.0)
	_check(absf(gpos.position.x - 1272.0) < 2.0 and gpred.predicted_bombs().is_empty(),
		"free ghost: moves at 4/5 base speed ignoring speed upgrades and suppresses predicted bombs (x %.1f)" % gpos.position.x)
	# A kick on tick 11 still blocks movement on tick 13, even if the slide succeeds.
	var kicker := _free_me(1230, 1200, {"kick": true, "bombs": 2})
	var bomb := {"bombId": 1, "x": 6, "y": 5, "fuseRemainingMs": 2000}
	for obstacle in ["wall", "bomb", "player", "open"]:
		var kick_walls := {Vector2i(7, 5): true} if obstacle == "wall" else {}
		var kick_bombs := [bomb]
		if obstacle == "bomb":
			kick_bombs.append({"bombId": 2, "x": 7, "y": 5, "fuseRemainingMs": 2000})
		var kick_players := [{"playerId": 2, "x": 7, "y": 5, "hp": 3}] if obstacle == "player" else []
		var kick_pred := _free_predictor_at(10, 1230, 1200, kick_walls)
		kick_pred.on_snapshot(10, 0, kicker, kick_bombs, 502.0, kick_players, 1)
		kick_pred.on_input("right", "none", false, 1, 11, 502.0)
		for kick_tick in range(11, 17):
			var kick_x := 1230 + (maxi(0, kick_tick - 13) * 60 if obstacle == "open" else 0)
			var kick_pos := kick_pred.update(kick_tick * 50.0 - 23.0)
			_check(absf(kick_pos.position.x - kick_x) < 1.0, "free kick %s tick %d: x %.1f expected %d" %
				[obstacle, kick_tick, kick_pos.position.x, kick_x])

	# A second wall stops the bomb after one step. It still blocks its new cell.
	var stopped := _free_predictor_at(10, 1230, 1200, {Vector2i(8, 5): true})
	stopped.on_snapshot(10, 0, kicker, [bomb], 502.0)
	stopped.on_input("right", "none", false, 1, 11, 502.0)
	_check(stopped.update(927.0).position.x == 1470.0, "free kick: stopped slide blocks its destination")

	# Place on the vacated cell at tick 17, leave, then turn back and kick the new bomb at tick 25.
	var kpred := _free_predictor_at(10, 1230, 1200)
	kpred.on_snapshot(10, 0, kicker, [bomb], 502.0)
	kpred.on_input("right", "none", false, 1, 11, 502.0)
	kpred.on_input("right", "none", true, 2, 17, 802.0)
	kpred.on_input("left", "none", false, 3, 23, 1102.0)
	var kout := kpred.update(1227.0) # present = 25.0
	_check(kpred.predicted_bombs().has(2) and kpred.predicted_bombs()[2].cell == Vector2i(6, 5)
		and absf(kout.position.x - 1650.0) < 1.0,
		"free kick+place: a bomb placed where an old bomb was kicked still blocks once left (x %.1f)" % kout.position.x)


func _check_free_input_handler() -> void:
	var handler: Node = (load(INPUT_HANDLER_PATH) as GDScript).new()
	root.add_child(handler)
	var sent: Array[Dictionary] = []
	handler.free_input_sent.connect(func(move: String, move2: String, bomb: bool, seq: int, tick: int) -> void:
		sent.append({"move": move, "move2": move2, "bomb": bomb, "seq": seq, "tick": tick}))
	handler.set_free_movement(true, func(_move: String, _move2: String) -> int: return 42)
	var hold := func(keys: Array) -> void:
		handler._held_keys.clear()
		for pair: Array in keys:
			handler._held_keys[pair[0]] = pair[1]
	hold.call([[KEY_D, "right"], [KEY_W, "up"]])
	_check(handler._current_move() == "up" and handler._current_move2() == "right",
		"input: the newest key is move, the newest on the other axis move2")
	hold.call([[KEY_D, "right"], [KEY_A, "left"], [KEY_W, "up"]])
	_check(handler._current_move() == "up" and handler._current_move2() == "left",
		"input: move2 is the newest held key on the other axis")
	handler._held_keys.erase(KEY_W)
	_check(handler._current_move() == "left" and handler._current_move2() == "none",
		"input: releasing the newest key falls back to the one held before it")
	hold.call([[KEY_S, "down"]])
	handler._dispatch_input("down", true, false, false)
	handler._dispatch_input("down", false, false, false, true)
	_check(sent.size() == 2 and sent[0].tick == 42 and sent[0].move2 == "none" and sent[0].bomb,
		"input: free inputs carry the tick the prediction files them under")
	_check(sent.size() == 2 and sent[1].tick == -1, "input: the heartbeat goes without a tick")
	handler.set_free_movement(false)
	sent.clear()
	handler._dispatch_input("down", false, false, false)
	_check(sent.is_empty(), "input: grid matches send inputs as before")
	handler.free()


func _free_snapshot(tick: int, ack: int, me: Vector2i, rival: Vector2i, bombs := []) -> Dictionary:
	return {
		"matchId": "pred-check", "tick": tick, "ackSeq": ack, "elapsedMs": tick * 50,
		"players": [
			{"playerId": 1, "squadId": 1, "x": FreeMovementSim.tile_of(me.x), "y": FreeMovementSim.tile_of(me.y),
				"px": me.x, "py": me.y, "facing": "down", "hp": 3},
			{"playerId": 2, "squadId": 2, "x": FreeMovementSim.tile_of(rival.x), "y": FreeMovementSim.tile_of(rival.y),
				"px": rival.x, "py": rival.y, "facing": "left", "hp": 3},
		],
		"bombs": bombs, "explosions": [], "tileChanges": [],
	}


func _check_free_match_view() -> void:
	var view := await _start_prediction_view(FREE_MOVEMENT)
	var map: Node = view.get_node("Map")
	var run := _run_frames.bind(view)
	_check(view._free_movement, "free match: match_start.movement turns free movement on")
	view.clock_override_ms = 2.0
	_check(view.apply_snapshot(_free_snapshot(0, 0, Vector2i(960, 960), Vector2i(2520, 960))), "free match: first snapshot applied")
	var me: Node2D = view._player_views[1]
	var rival: Node2D = view._player_views[2]
	_check(me.position == map.tile_center(Vector2i(4, 4)), "free match: you start at your position")
	var rival_at: Vector2 = map.tile_center(Vector2i(10, 4)).lerp(map.tile_center(Vector2i(11, 4)), 0.5)
	_check(rival.position.is_equal_approx(rival_at), "free match: the rival is drawn between tiles at px (%s, expected %s)"
		% [rival.position, rival_at])

	# A key press moves you on the next frame.
	view.clock_override_ms = 20.0
	view._on_free_input_sent("right", "none", false, 1, view._file_free_input("right", "none"))
	run.call(17.0)
	var start_x: float = map.tile_center(Vector2i(4, 4)).x
	_check(me.position.x > start_x and me.is_sliding(), "free match: a key moves you on the next frame")
	view._on_free_input_sent("none", "none", false, 2, view._file_free_input("none", "none"))
	run.call(200.0)

	# Space: your bomb shows at once, and the server's bomb takes over the same view.
	var tick: int = view._file_free_input("none", "none")
	view._on_free_input_sent("none", "none", true, 3, tick)
	run.call(17.0)
	_check(view._predicted_bomb_views.size() == 1 and view._bomb_views.is_empty(), "free match: Space shows your bomb at once")
	var shown: Node2D = view._predicted_bomb_views.values()[0] if not view._predicted_bomb_views.is_empty() else null
	var cell: Vector2i = shown.get_cell() if shown != null else Vector2i(-1, -1)
	var me_px := int(roundf(view._free_predictor.update(view.clock_override_ms).position.x))
	view.clock_override_ms += 30.0
	view.apply_snapshot(_free_snapshot(tick, 3, Vector2i(me_px, 960), Vector2i(2520, 960),
		[{"bombId": 9, "x": cell.x, "y": cell.y, "fuseRemainingMs": 1950, "fuseDurationMs": 2000}]))
	_check(view._predicted_bomb_views.is_empty() and view._bomb_views.size() == 1 and view._bomb_views.get(9) == shown,
		"free match: the server's bomb takes over the predicted one, with no second bomb")
	# A bomb the server does not place disappears.
	view.clock_override_ms += 20.0
	tick = view._file_free_input("none", "none")
	view._on_free_input_sent("none", "none", true, 4, tick)
	run.call(17.0)
	_check(view._predicted_bomb_views.is_empty(), "free match: no predicted bomb without a free slot")
	view.clock_override_ms += 30.0
	view.apply_snapshot(_free_snapshot(tick + 1, 4, Vector2i(me_px, 960), Vector2i(2520, 960)))
	_check(view._predicted_bomb_views.is_empty() and view._bomb_views.is_empty(),
		"free match: the bomb is gone when the server's snapshot has none")
	view.free()

	# A long idle keeps the last stationary tick, then a short move drains and sleeps again.
	view = await _start_prediction_view(FREE_MOVEMENT)
	for idle_tick in range(6):
		view.clock_override_ms = idle_tick * 50.0 + 2.0
		view.apply_snapshot(_free_snapshot(idle_tick, 0, Vector2i(960, 960), Vector2i(2520, 960)))
		_check(view._active_remote_ids.is_empty(), "idle remote needs no frames at tick %d" % idle_tick)
	view.clock_override_ms = 302.0
	view.apply_snapshot(_free_snapshot(6, 0, Vector2i(960, 960), Vector2i(2580, 960)))
	_check(view._active_remote_ids == [2], "remote starts sampling on movement")
	var track: Dictionary = view._remote_interpolator._players[2]
	_check(track.samples[0].tick == 5.0, "remote starts moving from the latest idle tick")
	view.clock_override_ms = 352.0
	view.apply_snapshot(_free_snapshot(7, 0, Vector2i(960, 960), Vector2i(2580, 960)))
	_check(view._active_remote_ids == [2], "stop preserves buffered motion")
	_run_frames(150.0, view)
	_check(view._active_remote_ids.is_empty(), "remote stops sampling even before a new snapshot arrives")
	view.apply_snapshot(_free_snapshot(10, 0, Vector2i(960, 960), Vector2i(2580, 960)))
	_check(view._active_remote_ids.is_empty() and view._followers[2].position == Vector2(10.75, 4),
		"stopped remote settles before leaving the frame loop")
	view.free()

	# A grid match ignores free inputs and keeps the grid prediction.
	view = await _start_prediction_view()
	_check(not view._free_movement and view._file_free_input("right", "none") == -1,
		"free match: a match without movement stays on the grid")
	view.free()


## Holds right along an open row, drawn at 60 and 144 frames a second, with snapshots from a server ticking every
## 51.4 ms. Free movement has no steps: every frame should move about as far as a steady walk does, tile edges included.
func _check_free_even_walk() -> void:
	for fps: int in [60, 144]:
		var sim := FreeNetSim.new()
		sim.label = "even walk %d fps" % fps
		sim.frame_ms = 1000.0 / fps
		sim.hold_right = true
		sim.duration_ms = 7000.0
		sim.run()
		if _verbose:
			print("%s: %s" % [sim.label, sim])
			for event in sim.events:
				print("  ", event)
		_check(sim.walked_tiles > 25.0, "free even walk at %d fps: keeps walking (%.1f tiles)" % [fps, sim.walked_tiles])
		_check(sim.steady_frames > 0 and sim.uneven_frames == 0,
			"free even walk at %d fps: every frame moves 70%% to 130%% of a steady walk (%d of %d did not)"
				% [fps, sim.uneven_frames, sim.steady_frames])
		_check(sim.corrections == 0, "free even walk at %d fps: the server never disagrees (%d)" % [fps, sim.corrections])


func _check_free_simulated_matches() -> void:
	var lan := FreeNetSim.new()
	lan.label = "free, localhost"
	lan.run()
	if _verbose:
		print("%s: %s" % [lan.label, lan])
		for event in lan.events:
			print("  ", event)
	_check(lan.jumps == 0, "free, localhost: no jumps (%d)" % lan.jumps)
	_check(lan.reversals == 0, "free, localhost: no steps back (%d)" % lan.reversals)
	_check(lan.stops == 0, "free, localhost: no stops while a key is held (%d)" % lan.stops)
	_check(lan.presses > 10 and lan.still_presses == 0,
		"free, localhost: every press from standing moves you on the same frame (%d of %d did not)"
			% [lan.still_presses, lan.presses])
	_check(lan.corrections * 20 <= lan.key_changes,
		"free, localhost: the server rarely disagrees (%d corrections in %d key changes)" % [lan.corrections, lan.key_changes])
	_check(lan.end_matches, "free, localhost: you end where the server has you")

	var wifi := FreeNetSim.new()
	wifi.label = "free, Wi-Fi"
	wifi.seed = 5
	wifi.up_base_ms = 15.0
	wifi.up_jitter_ms = 50.0
	wifi.down_base_ms = 15.0
	wifi.down_jitter_ms = 50.0
	wifi.run()
	if _verbose:
		print("%s: %s" % [wifi.label, wifi])
		for event in wifi.events:
			print("  ", event)
	_check(wifi.jumps == 0, "free, Wi-Fi: no jumps (%d)" % wifi.jumps)
	_check(wifi.max_frame_units <= wifi.frame_limit_units,
		"free, Wi-Fi: no frame moves more than %.0f units (max %.1f)" % [wifi.frame_limit_units, wifi.max_frame_units])
	_check(wifi.reversals * 10 <= wifi.key_changes,
		"free, Wi-Fi: steps back after at most 1 in 10 key changes (%d in %d)" % [wifi.reversals, wifi.key_changes])
	_check(wifi.presses > 5 and wifi.still_presses == 0,
		"free, Wi-Fi: every press from standing moves you on the same frame (%d of %d did not)"
			% [wifi.still_presses, wifi.presses])
	_check(wifi.end_matches, "free, Wi-Fi: you end where the server has you")


## A free movement match against a model of the server's input queue (shared/protocol-v0.md, Input timing): you press
## random keys, two at a time sometimes, on a walled map, and messages cross a network with optional delay and jitter, in
## order. The client side is wired like match.gd: one ServerClock and a FreePredictor. Counts what you would see:
## jumps, steps back, stops while a key is held, presses that do not move you at once, and snapshots that disagree.
class FreeNetSim:
	extends RefCounted

	const SIZE := Vector2i(24, 24)
	const DIRS: Array[String] = ["up", "down", "left", "right"]
	const OPTIONS := {"budget": 60, "colliderRadius": 90, "nudgeReach": 90, "move2Fallback": true}

	var label := ""
	var seed := 1
	var duration_ms := 30000.0
	var frame_ms := 1000.0 / 60.0
	var server_period_ms := 51.4
	var up_base_ms := 1.0
	var up_jitter_ms := 0.0
	var down_base_ms := 1.0
	var down_jitter_ms := 0.0
	## Hold right on a long open row for the whole run instead of random keys.
	var hold_right := false

	var clock := ServerClock.new()
	var predictor := FreePredictor.new()
	var key_changes := 0
	var jumps := 0
	var reversals := 0
	var stops := 0
	var presses := 0
	var still_presses := 0
	var corrections := 0
	var max_frame_units := 0.0
	var frame_limit_units := 0.0
	var steady_frames := 0
	var uneven_frames := 0
	var walked_tiles := 0.0
	var end_matches := false

	var _rng := RandomNumberGenerator.new()
	var _walls: Dictionary[Vector2i, bool] = {}
	var _size := SIZE
	var _world := {}
	# Server
	var _tick := 0
	var _me := {}
	var _move := "none"
	var _move2 := "none"
	var _ack := 0
	var _queue: Array[Dictionary] = []
	var _to_server: Array[Dictionary] = []
	var _to_client: Array[Dictionary] = []
	var _last_up := 0.0
	var _last_down := 0.0
	# Client
	var _seq := 0
	var _held := ["none", "none"]
	var _wanted := ["none", "none"]
	var _next_action_at := 0.0
	var _tap_release_at := -1.0
	var _heartbeat_at := 0.0
	var _drawn := Vector2.ZERO
	var _last_dir := Vector2.ZERO
	var _last_move_frame := -1000
	var _frame := 0
	var _still_run := 0
	var _still_since := 0.0
	var _key_frame := -1000
	## The first few glitches, for --verbose.
	var events: Array[String] = []

	func note(what: String) -> void:
		if events.size() < 12:
			events.append(what)

	func _to_string() -> String:
		return ("{key changes %d, jumps %d, steps back %d, stops %d, presses %d (still %d), corrections %d, " \
			+ "max frame %.1f units, lead %.2f ticks, uneven %d of %d}") % [key_changes, jumps, reversals, stops, presses,
			still_presses, corrections, max_frame_units, predictor.get_lead_ticks(), uneven_frames, steady_frames]

	func run() -> void:
		_rng.seed = seed
		if hold_right:
			_size = Vector2i(400, 3)
		for x in _size.x:
			_walls[Vector2i(x, 0)] = true
			_walls[Vector2i(x, _size.y - 1)] = true
		for y in _size.y:
			_walls[Vector2i(0, y)] = true
			_walls[Vector2i(_size.x - 1, y)] = true
		if not hold_right:
			for wall: Vector2i in [Vector2i(6, 6), Vector2i(7, 6), Vector2i(10, 15), Vector2i(4, 18), Vector2i(9, 10),
					Vector2i(12, 12), Vector2i(3, 9), Vector2i(15, 7), Vector2i(16, 7), Vector2i(18, 14)]:
				_walls[wall] = true
		var size := _size
		var walls := _walls
		var blocker := func(x: int, y: int) -> String:
			if x < 0 or y < 0 or x >= size.x or y >= size.y:
				return "edge"
			return "wall" if walls.has(Vector2i(x, y)) else ""
		_world = {"width": _size.x, "height": _size.y, "blocker_at": blocker, "bomb_at": func(_x: int, _y: int) -> Variant: return null}
		clock.reset(20)
		predictor.reset(20, 5.0, FREE_MOVEMENT_DEFAULTS, clock, blocker, Callable(), _size)
		var start := Vector2i(1, 1) if hold_right else Vector2i(6, 12)
		_me = {"px": start.x * 240, "py": start.y * 240, "facing": "down", "alive": true, "ghost": false,
			"bombPass": false, "kick": false, "reverseCurse": false}
		_drawn = Vector2(_me.px, _me.py)
		frame_limit_units = FreePredictor.MAX_CORRECTION_SPEED * frame_ms + 60.0 * frame_ms / server_period_ms * 1.5 + 60.0
		_send_snapshot(0.0)
		var frame_at := 0.0
		var tick_at := server_period_ms
		var end := duration_ms + 1500.0
		while frame_at < end:
			if tick_at <= frame_at:
				_server_tick(tick_at)
				tick_at += server_period_ms + _rng.randf_range(0.0, 1.5)
			else:
				_client_frame(frame_at, frame_at < duration_ms)
				frame_at += frame_ms
		end_matches = _drawn == Vector2(_me.px, _me.py)
		walked_tiles = (_drawn.x - float(start.x * 240)) / 240.0

	const FREE_MOVEMENT_DEFAULTS := {"mode": "free", "unitsPerTile": 240, "maxUnitsPerTick": 144, "colliderRadius": 90,
		"nudgeReach": 90, "move2Fallback": true, "hurtRadius": 12}

	func _send_up(message: Dictionary, now: float) -> void:
		_last_up = maxf(_last_up, now + up_base_ms + _rng.randf_range(0.0, up_jitter_ms))
		message["at"] = _last_up
		_to_server.append(message)

	func _send_snapshot(now: float) -> void:
		_last_down = maxf(_last_down, now + down_base_ms + _rng.randf_range(0.0, down_jitter_ms))
		_to_client.append({"at": _last_down, "tick": _tick, "ack": _ack, "px": _me.px, "py": _me.py, "facing": _me.facing})

	## Input timing from shared/protocol-v0.md: target tick N..N+10 (N without a tick), later queued inputs pulled
	## forward to it, and everything due folded at the start of each tick.
	func _server_tick(now: float) -> void:
		while not _to_server.is_empty() and _to_server[0].at <= now:
			var input: Dictionary = _to_server.pop_front()
			var next := _tick + 1
			var target := next if int(input.tick) < 0 else clampi(int(input.tick), next, next + 10)
			for queued in _queue:
				queued.target = mini(int(queued.target), target)
			input["target"] = target
			_queue.append(input)
		_tick += 1
		while not _queue.is_empty() and int(_queue[0].target) <= _tick:
			var used: Dictionary = _queue.pop_front()
			_move = used.move
			_move2 = used.move2
			_ack = used.seq
		var result := FreeMovementSim.step_player(_me, _move, _move2, _world, OPTIONS)
		_me.px = result.px
		_me.py = result.py
		_me.facing = result.facing
		_send_snapshot(now)

	func _client_frame(now: float, playing: bool) -> void:
		_frame += 1
		# Keys first, as Godot handles input events before _process.
		if not playing:
			_wanted = ["none", "none"]
		elif hold_right:
			_wanted = ["right", "none"]
		else:
			_choose_keys(now)
		var press_from_standing := false
		if _wanted != _held:
			press_from_standing = _held[0] == "none" and _wanted[0] != "none" and now - _still_since >= 250.0 \
				and _still_run > 0 and _opens(_wanted[0], _wanted[1])
			_held = _wanted.duplicate()
			key_changes += 1
			_key_frame = _frame
			_send_input(now, false)
		elif _held[0] != "none" and now >= _heartbeat_at:
			_send_input(now, true)
		# Snapshots read this frame, as Connection does before MatchView._process.
		while not _to_client.is_empty() and _to_client[0].at <= now:
			var s: Dictionary = _to_client.pop_front()
			clock.observe(s.tick, now)
			var offset := predictor.get_offset()
			predictor.on_snapshot(s.tick, s.ack, {"px": s.px, "py": s.py, "facing": s.facing}, [], now)
			# Less than a screen pixel (4 units) is the clock catching up with a snapshot, not a disagreement.
			if predictor.get_offset().distance_to(offset) > 4.0:
				corrections += 1
				note("correction at %.0f ms, tick %d: offset %s -> %s, keys %s" % [now, s.tick, offset,
					predictor.get_offset(), _held])
		if not clock.has_samples():
			return
		var drawn: Vector2 = predictor.update(now).position
		var step := drawn - _drawn
		var length := absf(step.x) + absf(step.y)
		max_frame_units = maxf(max_frame_units, length)
		if press_from_standing:
			presses += 1
			if length < 0.5:
				still_presses += 1
		if length > 0.45 * 240.0:
			jumps += 1
			note("jump at %.0f ms: %s -> %s" % [now, _drawn, drawn])
		if hold_right and now >= 2000.0 and now < duration_ms:
			steady_frames += 1
			var steady := 60.0 * frame_ms / server_period_ms
			if step.x < steady * 0.7 or step.x > steady * 1.3:
				uneven_frames += 1
		if length < 0.001:
			if _still_run == 0:
				_still_since = now
			_still_run += 1
		else:
			var dir := step.normalized()
			# Turning back is a step back unless you hold that way, or hold a key across it: corner nudging then moves
			# you to the nearest lane, which can be behind you.
			if _frame - _last_move_frame <= 15 and dir.dot(_last_dir) < -0.5 and not _held.has(_dir_name(dir)) \
					and not _holds_across(dir):
				reversals += 1
				note("step back at %.0f ms: %s -> %s, keys %s" % [now, _drawn, drawn, _held])
			# A pause between moves the same way with the same keys held throughout is a stutter.
			if _still_run > 0 and _still_run <= 6 and dir.is_equal_approx(_last_dir) \
					and _key_frame < _frame - _still_run - 1:
				stops += 1
				note("stop of %d frames at %.0f ms at %s" % [_still_run, now, _drawn])
			_still_run = 0
			_last_dir = dir
			_last_move_frame = _frame
		_drawn = drawn

	func _holds_across(dir: Vector2) -> bool:
		for key: String in _held:
			if key != "none" and absf(Vector2(MovementSim.direction_vector(key)).dot(dir)) < 0.5:
				return true
		return false

	## Whether holding move and move2 would move you from where the server last had you.
	func _opens(move: String, move2: String) -> bool:
		var result := FreeMovementSim.step_player(_me, move, move2, _world, OPTIONS)
		return int(result.px) != int(_me.px) or int(result.py) != int(_me.py)

	func _send_input(now: float, heartbeat: bool) -> void:
		_seq += 1
		var tick := -1 if heartbeat else predictor.file_tick(_held[0], _held[1], now)
		_send_up({"seq": _seq, "move": _held[0], "move2": _held[1], "tick": tick}, now)
		predictor.on_input(_held[0], _held[1], false, _seq, tick, now)
		_heartbeat_at = now + 1000.0

	## Long walks, turns, a second key on the other axis, taps and pauses, in random order.
	func _choose_keys(now: float) -> void:
		if _tap_release_at >= 0.0 and now >= _tap_release_at:
			_wanted = ["none", "none"]
			_tap_release_at = -1.0
		if now < _next_action_at:
			return
		var roll := _rng.randf()
		var dir: String = DIRS[_rng.randi_range(0, 3)]
		var other := "none"
		if _rng.randf() < 0.3:
			other = ["left", "right"][_rng.randi_range(0, 1)] if dir in ["up", "down"] else ["up", "down"][_rng.randi_range(0, 1)]
		if roll < 0.45:
			_wanted = [dir, other]
			_next_action_at = now + _rng.randf_range(400.0, 1600.0)
		elif roll < 0.75:
			_wanted = [dir, other]
			_next_action_at = now + _rng.randf_range(150.0, 700.0)
		elif roll < 0.9:
			_wanted = [dir, "none"]
			_tap_release_at = now + _rng.randf_range(30.0, 120.0)
			_next_action_at = _tap_release_at + _rng.randf_range(300.0, 600.0)
		else:
			_wanted = ["none", "none"]
			_next_action_at = now + _rng.randf_range(300.0, 600.0)

	static func _dir_name(dir: Vector2) -> String:
		if absf(dir.x) > absf(dir.y):
			return "right" if dir.x > 0.0 else "left"
		return "down" if dir.y > 0.0 else "up"
