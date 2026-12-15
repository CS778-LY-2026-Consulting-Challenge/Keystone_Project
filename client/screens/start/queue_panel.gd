extends PanelContainer
## The card that shows live matchmaking queue progress next to Find Match: queued players out of
## room capacity, remaining wait time (rounded up to whole seconds) and a Cancel button.
## matchmaking_start.tscn keeps it hidden until the player presses Find Match (#373).

signal cancel_pressed

const StatusIcon = preload("res://screens/start/status_icon.gd")

@onready var state_label: Label = %StateLabel
@onready var players_value: Label = %PlayersValue
@onready var wait_value: Label = %WaitValue
@onready var hint_label: Label = %Hint
@onready var cancel_button: Button = %Cancel
@onready var _spinner: StatusIcon = %Spinner

var _tween: Tween
## True while the closing animation runs, so opening again in the middle of it stays open.
var _closing := false


func _ready() -> void:
	cancel_button.pressed.connect(_on_cancel_pressed)
	# Keep keyboard focus trapped on Cancel while queueing so W A S D / arrows cannot jump to NameField.
	var stay := NodePath(".")
	cancel_button.focus_neighbor_top = stay
	cancel_button.focus_neighbor_bottom = stay
	cancel_button.focus_neighbor_left = stay
	cancel_button.focus_neighbor_right = stay


func open_connecting() -> void:
	_spinner.busy = true
	state_label.text = "Connecting to matchmaking…"
	players_value.text = "--"
	wait_value.text = "--"
	cancel_button.text = "Cancel"
	cancel_button.disabled = false
	_open()


func apply_queue_status(status: Dictionary) -> void:
	var queued := maxi(1, int(status.get("queuedCount", 1)))
	var target := maxi(queued, int(status.get("targetCount", 99)))
	var remaining_ms := maxi(0, int(status.get("remainingMs", 0)))
	var remaining_sec := ceili(float(remaining_ms) / 1000.0)
	_spinner.busy = true
	players_value.text = "%d / %d" % [queued, target]
	wait_value.text = "%ds" % remaining_sec
	state_label.text = "Match starting soon…" if remaining_sec <= 0 else "Searching for players…"
	if not visible or _closing:
		cancel_button.text = "Cancel"
		cancel_button.disabled = false
		_open()


func show_cancelling() -> void:
	_spinner.busy = true
	state_label.text = "Cancelling…"
	cancel_button.text = "Cancelling…"
	cancel_button.disabled = true
	if cancel_button.has_focus():
		cancel_button.release_focus()


func is_open() -> bool:
	return visible and not _closing


func focus_default() -> void:
	if not cancel_button.disabled:
		cancel_button.grab_focus()


func close() -> void:
	if not visible or _closing:
		return
	_closing = true
	_spinner.busy = false
	_pop(false)


## Hides the card at once, without the closing animation, as when entering the lobby.
func dismiss() -> void:
	if _tween != null:
		_tween.kill()
	_closing = false
	_spinner.busy = false
	modulate.a = 1.0
	scale = Vector2.ONE
	hide()


func _open() -> void:
	var opening := not visible or _closing
	_closing = false
	show()
	focus_default()
	if opening:
		_pop(true)


func _on_cancel_pressed() -> void:
	if cancel_button.disabled:
		return
	cancel_pressed.emit()


func _pop(opening: bool) -> void:
	if _tween != null:
		_tween.kill()
	pivot_offset = Vector2(0, size.y / 2.0)
	_tween = create_tween().set_parallel().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if opening:
		modulate.a = 0.0
		scale = Vector2.ONE * 0.9
		_tween.tween_property(self, "modulate:a", 1.0, 0.18)
		_tween.tween_property(self, "scale", Vector2.ONE, 0.28)
	else:
		_tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		_tween.tween_property(self, "modulate:a", 0.0, 0.14)
		_tween.tween_property(self, "scale", Vector2.ONE * 0.94, 0.14)
		_tween.chain().tween_callback(func() -> void:
			_closing = false
			hide())
