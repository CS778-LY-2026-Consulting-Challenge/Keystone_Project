extends PanelContainer
## The card that asks for an invite code. It pops up next to Join Room, or by itself when the game is
## opened from an invite link with the code already filled in. start.tscn keeps it hidden until then.

signal join_pressed(code: String)
signal closed

const CodeInput = preload("res://screens/start/code_input.gd")

@onready var code_input: CodeInput = %CodeInput
@onready var join_button: Button = %Join
@onready var close_button: Button = %Close

@onready var _error: Label = %Error
var _tween: Tween
## True while the closing animation runs, so opening again in the middle of it stays open.
var _closing := false


func _ready() -> void:
	join_button.pressed.connect(_submit)
	code_input.submitted.connect(func(_code: String) -> void: _submit())
	close_button.pressed.connect(close)
	# The keys stay inside the card: up and down go between the code and Join, and nothing leads out.
	# Out of the card, D could reach the name field and select the name for the next W to type over.
	var code_edit := code_input.edit
	var stay := NodePath(".")
	code_edit.focus_neighbor_top = stay
	code_edit.focus_neighbor_left = stay
	code_edit.focus_neighbor_right = stay
	code_edit.focus_neighbor_bottom = code_edit.get_path_to(join_button)
	join_button.focus_neighbor_top = join_button.get_path_to(code_edit)
	join_button.focus_neighbor_left = stay
	join_button.focus_neighbor_right = stay
	join_button.focus_neighbor_bottom = stay


func open(code := "") -> void:
	if not code.is_empty():
		code_input.set_code(code)
	_error.text = ""
	var opening := not visible or _closing
	_closing = false
	show()
	focus_default()
	if opening:
		_pop(true)


## The Join button once the code is complete, the code boxes before that.
func focus_default() -> void:
	if code_input.code().length() == CodeInput.LENGTH and not join_button.disabled:
		join_button.grab_focus()
	else:
		code_input.edit.grab_focus()


func close() -> void:
	if not visible or _closing:
		return
	_closing = true
	_error.text = ""
	_pop(false)
	closed.emit()


## Hides the card at once, without the closing animation or `closed`, as when the screen goes away.
func dismiss() -> void:
	if _tween != null:
		_tween.kill()
	_closing = false
	_error.text = ""
	modulate.a = 1.0
	scale = Vector2.ONE
	hide()


func show_error(message: String) -> void:
	_error.text = message
	code_input.shake()


func set_busy(busy: bool) -> void:
	join_button.disabled = busy
	code_input.edit.editable = not busy


func _submit() -> void:
	var code := code_input.code()
	if code.length() != CodeInput.LENGTH:
		show_error("Enter all six characters of the invite code.")
		code_input.edit.grab_focus()
		return
	_error.text = ""
	join_pressed.emit(code)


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
