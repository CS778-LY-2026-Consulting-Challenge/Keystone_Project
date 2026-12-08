extends PanelContainer
## A short, local warning below the match timer. MatchView supplies the time from snapshots.

const WARNING_WINDOW_MS := 10_000

@onready var _message: Label = %Message
@onready var _finished_timer: Timer = %FinishedTimer


func _ready() -> void:
	_finished_timer.timeout.connect(hide)


func update_countdown(remaining_ms: int) -> void:
	# The confirmation has its own display time. Later snapshots cannot erase it.
	if not _finished_timer.is_stopped():
		return
	if remaining_ms <= 0 or remaining_ms > WARNING_WINDOW_MS:
		hide()
		return
	var message := "Ghost play ends in %ds" % ceili(remaining_ms / 1000.0)
	if _message.text != message:
		_message.text = message
	theme_type_variation = &"GhostCutoffWarning"
	show()


func show_finished() -> void:
	_message.text = "Ghost play ended · Now spectating"
	theme_type_variation = &"GhostCutoffFinished"
	_finished_timer.start()
	show()


func clear() -> void:
	_finished_timer.stop()
	hide()
