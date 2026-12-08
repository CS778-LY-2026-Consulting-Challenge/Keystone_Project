extends Control
## A window over a menu screen: a dark backdrop that closes it when clicked, and a card in the middle
## that pops in. Settings and the character list are scenes with this layout: Backdrop, and Center/Card
## with their contents. start.tscn, and lobby.tscn for Settings, keep them hidden until they open.
##
## While it fades out it takes no clicks, focus or keys, and is_open() is already false, so a second
## click, a second Esc or a click on a cell during the fade does nothing.

signal closed

const FADE_IN := 0.16
const POP_IN := 0.26
const FADE_OUT := 0.12

## How big the card starts as it pops in.
@export var pop_from := 0.92

@onready var card: PanelContainer = %Card

var _tween: Tween
var _closing := false


func _ready() -> void:
	$Backdrop.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			close())


## Shown and not on its way out.
func is_open() -> bool:
	return visible and not _closing


func close() -> void:
	if not is_open():
		return
	_closing = true
	_set_inert(true)
	if _tween != null:
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(self, "modulate:a", 0.0, FADE_OUT)
	_tween.tween_callback(func() -> void:
		_closing = false
		_set_inert(false)
		hide())
	closed.emit()


## Hides the window at once, without the closing animation or `closed`, as when the screen goes away.
func dismiss() -> void:
	if _tween != null:
		_tween.kill()
	_closing = false
	_set_inert(false)
	modulate.a = 1.0
	hide()


## Shows the window with its pop-in. The window that extends this calls it from its own open().
func _pop_in() -> void:
	if _tween != null:
		_tween.kill()
	_closing = false
	_set_inert(false)
	show()
	modulate.a = 0.0
	card.pivot_offset = card.size / 2.0
	card.scale = Vector2.ONE * pop_from
	_tween = create_tween().set_parallel().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "modulate:a", 1.0, FADE_IN)
	_tween.tween_property(card, "scale", Vector2.ONE, POP_IN)


func _set_inert(inert: bool) -> void:
	mouse_behavior_recursive = MOUSE_BEHAVIOR_DISABLED if inert else MOUSE_BEHAVIOR_INHERITED
	focus_behavior_recursive = FOCUS_BEHAVIOR_DISABLED if inert else FOCUS_BEHAVIOR_INHERITED


func _unhandled_input(event: InputEvent) -> void:
	if is_open() and is_visible_in_tree() and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()
