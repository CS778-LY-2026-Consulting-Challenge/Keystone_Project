extends HBoxContainer
## The sound button and the volume slider, laid out in volume_control.tscn. The Settings window and the match
## menu show it. It shows and changes SoundEffects, which keeps the volume and mute in user://audio.cfg, so every
## copy shows the same setting. The button mutes and unmutes, as M does on every screen, and dragging the slider
## up from muted unmutes, as a phone does.

const ActionButton = preload("res://screens/ui/action_button.gd")
const SoundEffectsScript = preload("res://audio/sound_effects.gd")

@onready var mute_button: ActionButton = %Mute
@onready var slider: HSlider = %Slider
@onready var _value_label: Label = %Value
## The SoundEffects autoload, found at run time: the checks load this script before the autoloads have names.
@onready var _sound: SoundEffectsScript = get_node("/root/SoundEffects")


func _ready() -> void:
	slider.set_value_no_signal(_sound.get_volume())
	slider.value_changed.connect(_on_slider_changed)
	mute_button.pressed.connect(_sound.toggle_mute)
	_sound.muted_changed.connect(_refresh.unbind(1))
	_sound.volume_changed.connect(_on_volume_changed)
	_refresh()


func _on_slider_changed(value: float) -> void:
	_sound.set_volume(value)
	if value > 0.0 and _sound.is_muted():
		_sound.set_muted(false)
	_refresh()


## Another copy, or a script, changed the volume.
func _on_volume_changed(volume: float) -> void:
	slider.set_value_no_signal(volume)
	_refresh()


func _refresh() -> void:
	var muted := _sound.is_muted()
	if muted or slider.value <= 0.0:
		mute_button.icon_name = "speaker_off"
	else:
		mute_button.icon_name = "speaker" if slider.value > 0.5 else "speaker_low"
	mute_button.tooltip_text = "Unmute (M)" if muted else "Mute (M)"
	slider.modulate.a = 0.5 if muted else 1.0
	_value_label.text = "Muted" if muted else "%d%%" % roundi(slider.value * 100.0)
