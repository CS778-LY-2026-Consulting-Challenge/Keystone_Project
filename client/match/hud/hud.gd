extends CanvasLayer
## The match HUD (#106): your hearts, the match timer and the notice when the final stage starts.
## MatchView adds it from match.gd, calls start() with match_start and feeds it from each snapshot.
## It is a CanvasLayer, so it stays put on screen while the match camera moves.

const Hearts = preload("res://match/hud/hearts.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")

## The final stage notice shows for this many seconds after the final stage starts.
const FINAL_STAGE_NOTICE_TIME := 3.0
## The notice grows in from NOTICE_POP_SCALE over NOTICE_POP_TIME, and fades out over its last NOTICE_FADE_TIME.
const NOTICE_POP_SCALE := 1.4
const NOTICE_POP_TIME := 0.25
const NOTICE_FADE_TIME := 0.5
const TIMER_COLOR := Color("f4f1e8")
## The timer turns this colour once the final stage starts. The notice uses it too.
const FINAL_STAGE_COLOR := Color("ff6b57")

## match_start.matchDurationMs and match_start.finalStageAtMs, or -1 when match_start had none.
var _match_duration_ms := -1
var _final_stage_at_ms := -1
var _in_final_stage := false
var _notice_tween: Tween

@onready var _hearts: Hearts = $Hearts
@onready var _timer: Label = $Timer
@onready var _final_stage: Label = $FinalStage


## Resets the HUD for a new match. Pass -1 for a time match_start does not give: without matchDurationMs the timer
## counts up from 0:00, and without finalStageAtMs no notice shows.
func start(match_duration_ms: int, final_stage_at_ms: int) -> void:
	_match_duration_ms = match_duration_ms
	_final_stage_at_ms = final_stage_at_ms
	_in_final_stage = false
	if _notice_tween != null:
		_notice_tween.kill()
	_final_stage.hide()
	_timer.add_theme_color_override("font_color", TIMER_COLOR)
	_timer.text = _format_time(0)
	_hearts.hearts = ProtocolV0.MAX_HEARTS


## Your hearts from the latest snapshot. Losing one makes it flash.
func set_hearts(hearts: int) -> void:
	_hearts.hearts = hearts


## The snapshot's elapsedMs: the timer shows the time left, or the time since the start when match_start gave no
## matchDurationMs. Returns true only when this update starts showing the final-stage notice.
func set_elapsed(elapsed_ms: int) -> bool:
	_timer.text = _format_time(elapsed_ms)
	if _final_stage_at_ms < 0 or _in_final_stage or elapsed_ms < _final_stage_at_ms:
		return false
	_in_final_stage = true
	_timer.add_theme_color_override("font_color", FINAL_STAGE_COLOR)
	# A client that comes in late, for example after a resume, shows only what is left of the notice.
	var notice_left := FINAL_STAGE_NOTICE_TIME - (elapsed_ms - _final_stage_at_ms) / 1000.0
	if notice_left <= 0.0:
		return false
	_show_final_stage_notice(notice_left)
	return true


func _format_time(elapsed_ms: int) -> String:
	var seconds: int
	if _match_duration_ms > 0:
		# Round the time left up, as the lobby countdown does, so 0:00 shows only when time is up.
		seconds = ceili(maxi(_match_duration_ms - elapsed_ms, 0) / 1000.0)
	else:
		seconds = floori(elapsed_ms / 1000.0)
	return "%d:%02d" % [floori(seconds / 60.0), seconds % 60]


func _show_final_stage_notice(duration: float) -> void:
	if _notice_tween != null:
		_notice_tween.kill()
	_final_stage.pivot_offset = _final_stage.size / 2.0
	_final_stage.scale = Vector2.ONE * NOTICE_POP_SCALE
	_final_stage.modulate.a = 1.0
	_final_stage.show()
	_notice_tween = create_tween()
	_notice_tween.tween_property(_final_stage, "scale", Vector2.ONE, minf(NOTICE_POP_TIME, duration)) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_notice_tween.tween_interval(maxf(duration - NOTICE_POP_TIME - NOTICE_FADE_TIME, 0.0))
	_notice_tween.tween_property(_final_stage, "modulate:a", 0.0, minf(NOTICE_FADE_TIME, duration))
	_notice_tween.tween_callback(_final_stage.hide)
