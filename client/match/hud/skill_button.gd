class_name SkillButton
extends PanelContainer
## Your class skill (#430): its name, the Q key, and whether it is ready, cooling down or busy. Laid out in
## skill_button.tscn using the shared menu style (ui_theme.tres) and added by hud.gd without editing hud.tscn.
## The cooldown counts down between snapshots from the last readyInMs the server sent.

const UiArt = preload("res://screens/ui/ui_art.gd")

## How long the button pops when Q is pressed.
const PRESS_TIME := 0.18
## The button is dimmed while the skill cools down.
const COOLING_ALPHA := 0.8
## What the status line says while a skill is busy. %d is the seconds left, %s the number of bombs held.
const STATE_TEXT := {
	"armed": "Going off!",
	"flying": "Flying…",
	"hidden": "In the pot %ds · Q to come out",
	"riding": "Riding %ds · Q to hop off",
	"holding": "Holding %s · Q to throw",
}

@onready var _portrait: TextureRect = %Portrait
@onready var _skill_name: Label = %SkillName
@onready var _status: Label = %Status
@onready var _cooldown: ProgressBar = %Cooldown
@onready var _key_cap: Label = %KeyCap

var _player_class := ""
## False while you can't play (knocked out, spectating): the button hides like the controls hint.
var _active := true
## Milliseconds left on the cooldown and its full length, counted down in _process.
var _ready_in_ms := 0.0
var _cooldown_ms := 1.0
var _state := ""
var _state_ms := 0.0
var _held := 0
var _tween: Tween


func _ready() -> void:
	if not Engine.is_editor_hint():
		hide()


## Shows the button for a class, or hides it for "" or a character that is not a class.
func set_player_class(player_class: String) -> void:
	_player_class = player_class if UiArt.CLASS_SKILLS.has(player_class) else ""
	visible = _active and not _player_class.is_empty()
	if _player_class.is_empty():
		return
	_skill_name.text = UiArt.CLASS_SKILLS[_player_class]
	var frames := UiArt.character_frames(_player_class)
	if frames != null and frames.has_animation(&"idle_down"):
		_portrait.texture = frames.get_frame_texture(&"idle_down", 0)
	_ready_in_ms = 0.0
	_state = ""
	_refresh()


func set_active(active: bool) -> void:
	_active = active
	visible = _active and not _player_class.is_empty()


## The skill as the latest snapshot has it: {readyInMs, state?, stateMs?, held?}, or {} when ready and idle.
func set_skill(skill: Dictionary) -> void:
	var ready_in := float(skill.get("readyInMs", 0))
	# A new cooldown starts: remember its length for the bar.
	if ready_in > _ready_in_ms + 100.0:
		_cooldown_ms = maxf(ready_in, 1.0)
	_ready_in_ms = ready_in
	_state = str(skill.get("state", ""))
	_state_ms = float(skill.get("stateMs", 0))
	_held = int(skill.get("held", 0))
	_refresh()


## A short pop when Q is pressed, so the press feels answered before the server's reply.
func flash() -> void:
	if not visible:
		return
	if _tween != null:
		_tween.kill()
	pivot_offset = size * 0.5
	scale = Vector2.ONE * 1.08
	_tween = create_tween()
	_tween.tween_property(self, "scale", Vector2.ONE, PRESS_TIME).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func is_ready() -> bool:
	return _ready_in_ms <= 0.0 and _state.is_empty()


func status_text() -> String:
	return _status.text if visible else ""


func _process(delta: float) -> void:
	if not visible or (_ready_in_ms <= 0.0 and _state_ms <= 0.0):
		return
	_ready_in_ms = maxf(0.0, _ready_in_ms - delta * 1000.0)
	_state_ms = maxf(0.0, _state_ms - delta * 1000.0)
	_refresh()


func _refresh() -> void:
	if _player_class.is_empty():
		return
	if not _state.is_empty():
		var text: String = STATE_TEXT.get(_state, "")
		if _state == "holding":
			text = text % str(_held)
		elif _state == "riding" and _state_ms <= 0.0:
			# A ride with no time limit lasts until your host is hurt (shared/skill-rules.md).
			text = "Riding · Q to hop off"
		elif text.contains("%d"):
			text = text % ceili(_state_ms / 1000.0)
		_status.text = text
	elif _ready_in_ms > 0.0:
		_status.text = "Ready in %.1fs" % (_ready_in_ms / 1000.0)
	else:
		_status.text = "Ready"
	_cooldown.value = 1.0 - clampf(_ready_in_ms / _cooldown_ms, 0.0, 1.0)
	# A busy skill takes Q again (to come out, hop off or throw), so the key stays lit.
	var usable := _ready_in_ms <= 0.0 or (not _state.is_empty() and _state not in ["armed", "flying"])
	modulate.a = 1.0 if usable else COOLING_ALPHA
	_key_cap.modulate.a = 1.0 if usable else 0.5
