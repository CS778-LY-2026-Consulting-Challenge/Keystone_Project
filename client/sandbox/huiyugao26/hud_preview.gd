extends Node
## Local smoke test for the match HUD (#106): hearts, the match timer and the final stage notice.
## Plays a short match at 20 Hz in which you lose a heart every 5 seconds and the final stage starts at 0:10.

const MAP_WIDTH := 15
const MAP_HEIGHT := 9
const LOCAL_PLAYER_ID := 12
const SQUAD_ID := 4
const TICK_MS := 50
## A short match, so every part of the HUD shows within half a minute.
const MATCH_DURATION_MS := 30000
const FINAL_STAGE_AT_MS := 20000
## Your hearts drop at these elapsedMs values. The last one knocks you out.
const HIT_TIMES_MS: Array[int] = [5000, 10000, 15000]
const INVULNERABILITY_MS := 1000
## The preview starts again this long after the match time runs out.
const RESTART_AFTER_MS := 3000
## F jumps to this long before the final stage.
const FINAL_STAGE_LEAD_MS := 2000

var _run := 0
var _tick := 0
var _hp := 3
var _invulnerable_until_ms := 0
var _knockout_tick := -1
## Off: match_start has no timer fields, as from a server without #107, so the timer counts up.
var _send_timer_fields := true
var _status: Label

@onready var _match: MatchView = $Match


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_match.process_mode = Node.PROCESS_MODE_PAUSABLE
	$SnapshotTimer.process_mode = Node.PROCESS_MODE_PAUSABLE
	_add_status_label()
	_restart()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	match event.keycode:
		KEY_H:
			_lose_heart()
			_send_snapshot()
		KEY_F:
			_tick = maxi(_tick, floori(float(FINAL_STAGE_AT_MS - FINAL_STAGE_LEAD_MS) / TICK_MS))
			_send_snapshot()
		KEY_T:
			_send_timer_fields = not _send_timer_fields
			_restart()
		KEY_R:
			_restart()
		KEY_P:
			get_tree().paused = not get_tree().paused
	_update_status()


func _on_snapshot_timer_timeout() -> void:
	_tick += 1
	var elapsed_ms := _tick * TICK_MS
	if HIT_TIMES_MS.has(elapsed_ms):
		_lose_heart()
	if elapsed_ms >= MATCH_DURATION_MS + RESTART_AFTER_MS:
		_restart()
		return
	_send_snapshot()


func _restart() -> void:
	_run += 1
	_tick = 0
	_hp = 3
	_invulnerable_until_ms = 0
	_knockout_tick = -1
	get_tree().paused = false
	var match_start := {
		"matchId": "hud-preview-%d" % _run,
		"tick": 0,
		"map": {"width": MAP_WIDTH, "height": MAP_HEIGHT, "tiles": _map_tiles()},
		"roster": [
			{"playerId": LOCAL_PLAYER_ID, "squadId": SQUAD_ID, "displayName": "You"},
			{"playerId": 13, "squadId": SQUAD_ID, "displayName": "Squadmate"},
			{"playerId": 14, "squadId": 9, "displayName": "Rival"},
		],
	}
	if _send_timer_fields:
		match_start.matchDurationMs = MATCH_DURATION_MS
		match_start.finalStageAtMs = FINAL_STAGE_AT_MS
	_match.start_match(match_start, LOCAL_PLAYER_ID)
	_send_snapshot()
	_update_status()


func _lose_heart() -> void:
	if _hp == 0:
		return
	_hp -= 1
	if _hp == 0:
		_knockout_tick = _tick
	else:
		_invulnerable_until_ms = _tick * TICK_MS + INVULNERABILITY_MS


func _send_snapshot() -> void:
	var me := {
		"playerId": LOCAL_PLAYER_ID, "squadId": SQUAD_ID, "x": 5, "y": 4, "facing": "right",
		"hp": _hp, "invulnerableUntilMs": _invulnerable_until_ms,
	}
	if _knockout_tick >= 0:
		me.knockout = {"cause": "bomb", "tick": _knockout_tick, "bombId": 1, "ownerPlayerId": 14, "ownerSquadId": 9}
	_match.apply_snapshot({
		"matchId": "hud-preview-%d" % _run,
		"tick": _tick,
		"ackSeq": 0,
		"elapsedMs": _tick * TICK_MS,
		"players": [
			me,
			{"playerId": 13, "squadId": SQUAD_ID, "x": 4, "y": 6, "facing": "up", "hp": 3, "invulnerableUntilMs": 0},
			{"playerId": 14, "squadId": 9, "x": 10, "y": 3, "facing": "left", "hp": 3, "invulnerableUntilMs": 0},
		],
		"bombs": [],
		"explosions": [],
		"tileChanges": [],
	})


## A floor with a wall around it and a few walls inside.
func _map_tiles() -> String:
	var tiles := ""
	for y in range(MAP_HEIGHT):
		for x in range(MAP_WIDTH):
			if x == 0 or y == 0 or x == MAP_WIDTH - 1 or y == MAP_HEIGHT - 1 or (x % 4 == 0 and y % 4 == 0):
				tiles += "#"
			elif (x + y) % 7 == 0:
				tiles += "+"
			else:
				tiles += "."
	return tiles


func _add_status_label() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 20
	add_child(layer)
	_status = Label.new()
	_status.anchor_top = 1.0
	_status.anchor_bottom = 1.0
	_status.anchor_right = 1.0
	_status.offset_top = -64.0
	_status.offset_bottom = -24.0
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 24)
	_status.add_theme_constant_override("outline_size", 8)
	_status.add_theme_color_override("font_outline_color", Color("1b1826"))
	layer.add_child(_status)


func _update_status() -> void:
	_status.text = "H lose a heart   F jump to the final stage   T timer fields: %s   R restart   P pause%s" % [
		"on" if _send_timer_fields else "off (counts up)",
		"   (paused)" if get_tree().paused else "",
	]
