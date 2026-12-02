extends CanvasLayer
## Local smoke-test scene for SoundEffects (#143).
## Open sound_effects_preview.tscn in Godot and press F6 to test every sound,
## chain-explosion overlapping playback, and mute/stop behaviour.

const CHAIN_STEPS := 4
const CHAIN_INTERVAL_SEC := 0.12

var _status_label: Label
var _mute_button: Button
var _chain_timer: Timer
var _chain_remaining := 0
var _last_action := ""


func _ready() -> void:
	_chain_timer = Timer.new()
	_chain_timer.wait_time = CHAIN_INTERVAL_SEC
	_chain_timer.one_shot = false
	_chain_timer.timeout.connect(_on_chain_tick)
	add_child(_chain_timer)

	var bg := ColorRect.new()
	bg.color = Color(0.09, 0.1, 0.13)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.theme = Theme.new()
	center.theme.default_font_size = 28
	add_child(center)

	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(760, 0)
	column.add_theme_constant_override("separation", 16)
	center.add_child(column)

	var title := Label.new()
	title.text = "Sound Effects Preview (#143)"
	title.add_theme_font_size_override("font_size", 40)
	column.add_child(title)

	var hint := Label.new()
	hint.text = "Click a button or press 1 / 2 / 3 / 4 / M / S"
	hint.modulate = Color(0.75, 0.8, 0.9)
	column.add_child(hint)

	_add_button(column, "[1] Bomb place (bomb_place.ogg)", _trigger_bomb_place)
	_add_button(column, "[2] Bomb explode (bomb_explode.ogg)", _trigger_bomb_explode)
	_add_button(column, "[3] Danger warning (warning.ogg)", _trigger_warning)
	_add_button(column, "[4] Chain explosion (4x staggered)", _trigger_chain)

	var controls := HBoxContainer.new()
	controls.add_theme_constant_override("separation", 16)
	column.add_child(controls)
	_mute_button = _add_button(controls, "[M] Mute", _toggle_mute)
	_add_button(controls, "[S] Stop all", _stop_all)

	_status_label = Label.new()
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_status_label)

	SoundEffects.muted_changed.connect(_on_muted_changed)
	_update_mute_button()
	_set_status("Ready.")


func _process(_delta: float) -> void:
	_update_active_status()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.physical_keycode:
		KEY_1: _trigger_bomb_place()
		KEY_2: _trigger_bomb_explode()
		KEY_3: _trigger_warning()
		KEY_4: _trigger_chain()
		KEY_M: _toggle_mute()
		KEY_S: _stop_all()


func _add_button(parent: Control, text: String, on_pressed: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(on_pressed)
	parent.add_child(button)
	return button


func _trigger_bomb_place() -> void:
	var played := SoundEffects.play_bomb_place()
	_set_status("bomb_place -> %s" % ("played" if played else "skipped (muted or cooldown)"))


func _trigger_bomb_explode() -> void:
	var played := SoundEffects.play_bomb_explode()
	_set_status("bomb_explode -> %s" % ("played" if played else "skipped (muted or cooldown)"))


func _trigger_warning() -> void:
	var played := SoundEffects.play_warning()
	_set_status("warning -> %s" % ("played" if played else "skipped (muted or cooldown)"))


func _trigger_chain() -> void:
	_chain_remaining = CHAIN_STEPS
	_on_chain_tick()
	if _chain_remaining > 0:
		_chain_timer.start()


func _on_chain_tick() -> void:
	if _chain_remaining <= 0:
		_chain_timer.stop()
		return
	var played := SoundEffects.play_bomb_explode()
	_chain_remaining -= 1
	_set_status("chain explosion (%d left) -> %s" % [_chain_remaining, "played" if played else "skipped"])
	if _chain_remaining <= 0:
		_chain_timer.stop()


func _toggle_mute() -> void:
	SoundEffects.toggle_mute()


func _stop_all() -> void:
	_chain_remaining = 0
	_chain_timer.stop()
	SoundEffects.stop_all()
	_set_status("Stopped all sounds.")


func _on_muted_changed(_is_muted: bool) -> void:
	_update_mute_button()
	_set_status("Muted." if SoundEffects.is_muted() else "Unmuted.")


func _update_mute_button() -> void:
	_mute_button.text = "[M] Unmute" if SoundEffects.is_muted() else "[M] Mute"


func _set_status(action_text: String) -> void:
	_last_action = action_text
	_update_active_status()


func _update_active_status() -> void:
	if _status_label == null:
		return
	_status_label.text = "%s\nActive players: %d / %d | Muted: %s" % [
		_last_action,
		SoundEffects.active_player_count(),
		SoundEffects.POOL_SIZE,
		"yes" if SoundEffects.is_muted() else "no",
	]
