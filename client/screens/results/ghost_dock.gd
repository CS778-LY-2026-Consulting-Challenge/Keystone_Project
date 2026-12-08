extends MarginContainer
## Active ghosts keep their bomb status in view without the larger knockout panel.

signal play_again_requested
signal spectate_requested
signal leave_requested

@onready var _bomb_status: Label = %BombStatus
@onready var _cooldown: ProgressBar = %Cooldown
@onready var _notice: PanelContainer = %Notice
@onready var _notice_text: Label = %NoticeText


func _ready() -> void:
	%PlayAgain.pressed.connect(func() -> void: play_again_requested.emit())
	%Spectate.pressed.connect(func() -> void: spectate_requested.emit())
	%LeaveMatch.pressed.connect(func() -> void: leave_requested.emit())


func set_cooldown(remaining_ms: int, cooldown_ms: int) -> void:
	var remaining := maxi(0, remaining_ms)
	# Retain the match's duration when only the remaining time has changed.
	if cooldown_ms > 0:
		_cooldown.max_value = cooldown_ms
	elif remaining > _cooldown.max_value:
		_cooldown.max_value = remaining
	_cooldown.value = _cooldown.max_value - remaining
	var seconds := ceili(remaining / 1000.0)
	_bomb_status.text = "Bomb ready" if seconds == 0 else "Bomb in %d s" % seconds


func set_transition_notice(text: String) -> void:
	_notice_text.text = text
	_notice.visible = not text.is_empty()
