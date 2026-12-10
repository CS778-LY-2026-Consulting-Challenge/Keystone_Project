@tool
extends Node2D
## Points at one squadmate who is off screen. SquadMarkers puts it on the edge of the screen: a pulsing blue arrow
## while the squadmate is alive, a ghost while they play as a ghost, and a dim ghost where they fell while they are
## knocked out. Each look is centred on the marker's point, and the ghost's pointer goes round it, so SquadMarkers can
## keep markers apart by their points alone. Pick State and Direction in the Inspector to see each look in the editor.

enum State { ALIVE, GHOST, FALLEN }

## One pulse of the arrow takes this long, in seconds, and grows it by this share at its largest.
const PULSE_PERIOD := 1.0
const PULSE_GROWTH := 0.18
## The ghost's pointer is this far from the marker's point, just outside its ring.
const POINTER_DISTANCE := 48.0
## No part of the marker reaches further than this from its point, in any look or direction, the arrow at its largest
## pulse included. SquadMarkers spaces markers by it, and check_squad_markers.gd measures the scene against it.
const REACH := 62.0
## A squadmate who fell without becoming a ghost.
const FALLEN_MODULATE := Color(0.8, 0.8, 0.8, 0.7)
## How long the marker takes to fade out when its squadmate leaves for good.
const FADE_TIME := 0.3

@export var state := State.ALIVE:
	set(value):
		state = value
		_show_state()
## Which way the squadmate is from the marker's point.
@export var direction := Vector2.DOWN:
	set(value):
		if not value.is_zero_approx():
			direction = value.normalized()
			_show_direction()

var _pulse_time := 0.0
var _fade: Tween

@onready var _arrow: Node2D = $Arrow
@onready var _arrow_scale: Vector2 = _arrow.scale
@onready var _ghost: Node2D = $Ghost
@onready var _pointer: Node2D = $Ghost/Pointer


func _ready() -> void:
	_show_state()
	_show_direction()
	set_process(not Engine.is_editor_hint())


func _process(delta: float) -> void:
	if not visible or state != State.ALIVE:
		return
	_pulse_time = fmod(_pulse_time + delta, PULSE_PERIOD)
	var swell := 0.5 - 0.5 * cos(TAU * _pulse_time / PULSE_PERIOD)
	_arrow.scale = _arrow_scale * (1.0 + PULSE_GROWTH * swell)


## Shows the marker at `at`, on screen, pointing in `towards`, with a State. Stops a fade.
func point(at: Vector2, towards: Vector2, new_state: int) -> void:
	if _fade != null:
		_fade.kill()
		_fade = null
		modulate.a = 1.0
	position = at
	direction = towards
	if new_state != state:
		state = new_state as State
	visible = true


## Hides the marker at once, as when its squadmate walks onto the screen.
func clear() -> void:
	if _fade != null:
		_fade.kill()
		_fade = null
	modulate.a = 1.0
	visible = false


## Fades the marker out, as when its squadmate stops being a ghost or their grey marker goes.
func fade_out() -> void:
	if not visible or _fade != null:
		return
	_fade = create_tween()
	_fade.tween_property(self, "modulate:a", 0.0, FADE_TIME)
	_fade.tween_callback(clear)


func is_fading() -> bool:
	return _fade != null


func _show_state() -> void:
	if not is_node_ready():
		return
	_arrow.visible = state == State.ALIVE
	_arrow.scale = _arrow_scale
	_pulse_time = 0.0
	_ghost.visible = state != State.ALIVE
	_ghost.modulate = FALLEN_MODULATE if state == State.FALLEN else Color.WHITE


func _show_direction() -> void:
	if not is_node_ready():
		return
	# The arrows are drawn pointing down.
	var angle := direction.angle() - PI / 2.0
	_arrow.rotation = angle
	_pointer.position = direction * POINTER_DISTANCE
	_pointer.rotation = angle
