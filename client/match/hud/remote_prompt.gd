class_name RemotePrompt
extends CenterContainer
## Prominent HUD callout shown when the local player picks up Remote Detonator (#432).
## Laid out in remote_prompt.tscn using the shared menu style (ui_theme.tres) and added by hud.gd
## without editing hud.tscn.

const SHOW_TIME := 4.5
const POP_TIME := 0.22
const FADE_TIME := 0.45

@onready var _panel: PanelContainer = %Panel
@onready var _prefix: Label = %Prefix
@onready var _key_cap: Label = %KeyCap
@onready var _suffix: Label = %Suffix

var _tween: Tween


func _ready() -> void:
	if not Engine.is_editor_hint():
		hide()


func show_prompt() -> void:
	if _tween != null:
		_tween.kill()
	show()
	modulate.a = 1.0
	_panel.pivot_offset = _panel.get_combined_minimum_size() * 0.5
	_panel.scale = Vector2.ONE * 1.15
	_tween = create_tween()
	_tween.tween_property(_panel, "scale", Vector2.ONE, POP_TIME) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_interval(SHOW_TIME - POP_TIME - FADE_TIME)
	_tween.tween_property(self, "modulate:a", 0.0, FADE_TIME)
	_tween.tween_callback(hide)


func hide_prompt() -> void:
	if _tween != null:
		_tween.kill()
	hide()


func prompt_text() -> String:
	if not visible:
		return ""
	return "%s %s %s" % [_prefix.text, _key_cap.text, _suffix.text]
