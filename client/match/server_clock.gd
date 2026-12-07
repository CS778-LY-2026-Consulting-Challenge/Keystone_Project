extends RefCounted
## Works out which server tick the client is seeing at any moment, from the times snapshots arrive.
##
## The server sends one snapshot per tick, but each reaches the client late by a varying amount: the network, and the
## frame the client reads it in. The earliest arrivals show the server's real pace, so the clock follows them:
## offset is the smallest (arrival - tick * period) among the last OFFSET_WINDOW snapshots. The period is measured
## too, from the earliest arrivals PERIOD_WINDOW snapshots apart, because the server's timer runs a little slower than
## its nominal tick rate (about 51 ms instead of 50 ms per tick).
##
## tick_at() is the raw estimate. smooth_tick() follows it without going backwards, and without jumps except forward
## when it falls far behind, for drawing.
## LocalPredictor and RemoteInterpolator share one clock.

## Snapshots kept to measure the period (4 s at 20 Hz).
const PERIOD_WINDOW := 80
## Snapshots the offset is taken from (0.6 s at 20 Hz), so a pause on the server is forgotten quickly.
const OFFSET_WINDOW := 12
## Snapshots the jitter is taken from (2 s at 20 Hz).
const JITTER_WINDOW := 40
## Below this many ticks of history the nominal period is used, unless the pace is clearly different.
const MIN_PERIOD_TICKS := 20
## smooth_tick() closes a gap with the raw estimate at up to this share of the time that passes...
const MAX_SLEW := 0.25
## ...and jumps forward when it is more than this many ticks behind. When it is ahead, as after a pause on the server,
## it only slows down, so it never goes backwards.
const SNAP_TICKS := 3.0

var _nominal_ms := 50.0
var _period_ms := 50.0
var _offset_ms := 0.0
var _ticks := PackedInt64Array()
var _arrivals := PackedFloat64Array()
var _smooth := 0.0
var _smooth_at_ms := -1.0


func reset(tick_rate_hz: int = 20) -> void:
	_nominal_ms = 1000.0 / float(maxi(1, tick_rate_hz))
	_period_ms = _nominal_ms
	_offset_ms = 0.0
	_ticks = PackedInt64Array()
	_arrivals = PackedFloat64Array()
	_smooth = 0.0
	_smooth_at_ms = -1.0


func has_samples() -> bool:
	return not _ticks.is_empty()


## The newest tick seen, or -1 before the first snapshot.
func latest_tick() -> int:
	return _ticks[_ticks.size() - 1] if not _ticks.is_empty() else -1


## Measured milliseconds per server tick.
func period_ms() -> float:
	return _period_ms


## Records that the snapshot for tick arrived at now_ms. Repeated and older ticks are ignored.
func observe(tick: int, now_ms: float) -> void:
	if not _ticks.is_empty() and tick <= _ticks[_ticks.size() - 1]:
		return
	_ticks.append(tick)
	_arrivals.append(now_ms)
	if _ticks.size() > PERIOD_WINDOW:
		_ticks.remove_at(0)
		_arrivals.remove_at(0)
	_update_period()
	_update_offset()


## The server tick the client is seeing at now_ms, as a fraction: 41.5 is halfway from tick 41 to tick 42.
func tick_at(now_ms: float) -> float:
	if _ticks.is_empty():
		return 0.0
	return (now_ms - _offset_ms) / _period_ms


## Like tick_at(), but never goes backwards and closes gaps gradually, so what is drawn from it moves evenly. Only a
## gap of more than SNAP_TICKS behind the raw estimate is closed at once. Ahead of it, it runs slower, at no less than
## (1 - MAX_SLEW) times real time: LocalPredictor and RemoteInterpolator never go backwards either, so a jump back
## would freeze them until the clock caught up again. Calls with the same or an earlier now_ms return the same value.
func smooth_tick(now_ms: float) -> float:
	if _ticks.is_empty():
		return 0.0
	if _smooth_at_ms >= 0.0 and now_ms <= _smooth_at_ms:
		return _smooth
	var raw := tick_at(now_ms)
	var passed := (now_ms - _smooth_at_ms) / _period_ms
	if _smooth_at_ms < 0.0 or raw - (_smooth + passed) > SNAP_TICKS:
		_smooth = raw
		_smooth_at_ms = now_ms
		return _smooth
	var gap := raw - (_smooth + passed)
	var adjust := clampf(gap * minf(1.0, passed * 0.5), -passed * MAX_SLEW, passed * MAX_SLEW)
	_smooth += passed + adjust
	_smooth_at_ms = now_ms
	return _smooth


## How late recent snapshots arrived after the earliest ones, in ticks: the largest delay in the last JITTER_WINDOW.
func jitter_ticks() -> float:
	var worst := 0.0
	var n := _ticks.size()
	for i in range(maxi(0, n - JITTER_WINDOW), n):
		worst = maxf(worst, (_arrivals[i] - _offset_ms) / _period_ms - float(_ticks[i]))
	return worst


func _update_period() -> void:
	var n := _ticks.size()
	if n < 2:
		_period_ms = _nominal_ms
		return
	var span := float(_ticks[n - 1] - _ticks[0])
	if span < MIN_PERIOD_TICKS:
		# Too little history to measure small drift. Use the nominal rate unless snapshots clearly come slower, as in
		# a preview that sends one snapshot per step. Never faster: snapshots read in one burst, as after a frame
		# freeze, arrive almost at once, and a period near 0 would make every tick estimate huge.
		var average := (_arrivals[n - 1] - _arrivals[0]) / span
		_period_ms = clampf(average, _nominal_ms, _nominal_ms * 5.0) if n >= 4 and average > _nominal_ms * 1.5 else _nominal_ms
		return
	# The earliest arrival in the older half and in the newer half: the line through them has the server's pace.
	var half := n / 2
	var older := _earliest(0, half)
	var newer := _earliest(half, n)
	var ticks_apart := float(_ticks[newer] - _ticks[older])
	if ticks_apart >= MIN_PERIOD_TICKS / 2.0:
		var measured := (_arrivals[newer] - _arrivals[older]) / ticks_apart
		_period_ms = clampf(measured, _nominal_ms * 0.2, _nominal_ms * 5.0)


## Index of the snapshot in [from, to) that arrived earliest relative to the current period.
func _earliest(from: int, to: int) -> int:
	var best := from
	var best_offset := INF
	for i in range(from, to):
		var offset := _arrivals[i] - float(_ticks[i]) * _period_ms
		if offset < best_offset:
			best_offset = offset
			best = i
	return best


func _update_offset() -> void:
	var n := _ticks.size()
	var best := INF
	for i in range(maxi(0, n - OFFSET_WINDOW), n):
		best = minf(best, _arrivals[i] - float(_ticks[i]) * _period_ms)
	_offset_ms = best
