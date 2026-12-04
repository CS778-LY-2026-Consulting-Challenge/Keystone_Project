extends CanvasLayer

signal play_again_requested

var _heading := ""
var _rank := 0
var _cause := ""
var _watching := ""

@onready var _title: Label = %Title
@onready var _rank_label: Label = %Rank
@onready var _cause_label: Label = %Cause
@onready var _spectate: Button = %Spectate


func _ready() -> void:
	%PlayAgain.pressed.connect(func() -> void: play_again_requested.emit())
	_spectate.toggled.connect(func(_enabled: bool) -> void: _refresh())


func reset() -> void:
	hide()
	_spectate.set_pressed_no_signal(false)
	_watching = ""


func show_knockout(cause: String) -> void:
	_heading = "Knocked out"
	_rank = 0
	_cause = cause
	_refresh()
	show()


func show_result(heading: String, rank: int, cause: String) -> void:
	_heading = heading
	_rank = rank
	_cause = cause
	_watching = ""
	_spectate.set_pressed_no_signal(false)
	_refresh()
	show()


func is_spectating() -> bool:
	return visible and _spectate.button_pressed


func set_spectator_target(display_name: String) -> void:
	if display_name != _watching:
		_watching = display_name
		_refresh()


func _refresh() -> void:
	var spectating := is_spectating()
	_title.text = _heading
	if spectating:
		_title.text = "Spectating" if _watching.is_empty() else "Watching %s" % _watching
	_rank_label.text = "Squad rank #%d" % _rank
	_rank_label.visible = not spectating and _rank > 0
	_cause_label.text = _cause
	_cause_label.visible = not spectating and not _cause.is_empty()
