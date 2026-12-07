extends CanvasLayer
## The sound button and volume slider in the top-right corner of every screen. M mutes and unmutes.
##
## SoundEffects adds it from code, so no screen's scene is edited. It sits under the player count in a match.

const LAYER := 20 # Over the HUD (10) and the results (12).
const MARGIN := 32.0
const TOP := 88.0 # Under the HUD's player count, which ends at 76.
const BUTTON_SIZE := 48.0
const SLIDER_WIDTH := 160.0
const PANEL_PADDING := 8.0
const ROW_SEPARATION := 10.0
## How far the panel reaches in from the right edge of the screen. Screens with controls there keep clear of it.
const RESERVED_WIDTH := MARGIN + PANEL_PADDING * 2.0 + BUTTON_SIZE + ROW_SEPARATION + SLIDER_WIDTH
const PANEL_COLOR := Color(0.106, 0.094, 0.149, 0.6) # #1B1826 at 60%.
const ICON_COLOR := Color(1, 1, 1)
const MUTED_COLOR := Color(0.894, 0.427, 0.227) # #E46D3A.

var _sound_effects: Node
var _panel: PanelContainer
var _button: Button
var _slider: HSlider


func _init(sound_effects: Node) -> void:
	_sound_effects = sound_effects


func _ready() -> void:
	layer = LAYER
	name = "AudioControls"
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	var style := StyleBoxFlat.new()
	style.bg_color = PANEL_COLOR
	style.set_corner_radius_all(12)
	style.set_content_margin_all(PANEL_PADDING)
	_panel.add_theme_stylebox_override("panel", style)
	_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_panel.offset_right = -MARGIN
	_panel.offset_top = TOP
	add_child(_panel)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", int(ROW_SEPARATION))
	_panel.add_child(row)

	_button = Button.new()
	_button.name = "Mute"
	_button.flat = true
	_button.focus_mode = Control.FOCUS_NONE
	_button.custom_minimum_size = Vector2.ONE * BUTTON_SIZE
	_button.tooltip_text = "Mute (M)"
	_button.pressed.connect(_toggle_mute)
	_button.draw.connect(_draw_speaker)
	row.add_child(_button)

	_slider = HSlider.new()
	_slider.name = "Volume"
	_slider.min_value = 0.0
	_slider.max_value = 1.0
	_slider.step = 0.05
	_slider.focus_mode = Control.FOCUS_NONE
	_slider.custom_minimum_size = Vector2(SLIDER_WIDTH, BUTTON_SIZE)
	_slider.tooltip_text = "Volume"
	_slider.value = _sound_effects.get_volume()
	_slider.value_changed.connect(_on_volume_changed)
	row.add_child(_slider)

	_sound_effects.muted_changed.connect(func(_muted: bool) -> void: _refresh())
	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	# Leave Cmd+M, Ctrl+M and the like to the system.
	if key == null or key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return
	if key.pressed and not key.echo and key.keycode == KEY_M:
		_toggle_mute()
		get_viewport().set_input_as_handled()


func _toggle_mute() -> void:
	_sound_effects.toggle_mute()


func _on_volume_changed(value: float) -> void:
	_sound_effects.set_volume(value)
	# Turning the volume up from muted unmutes, as a phone does.
	if value > 0.0 and _sound_effects.is_muted():
		_sound_effects.set_muted(false)
	_refresh()


func _refresh() -> void:
	var silent: bool = _sound_effects.is_muted() or _slider.value <= 0.0
	_button.tooltip_text = "Unmute (M)" if silent else "Mute (M)"
	_slider.modulate.a = 0.5 if _sound_effects.is_muted() else 1.0
	_button.queue_redraw()


## A speaker, with sound waves when on and a cross when muted.
func _draw_speaker() -> void:
	var silent: bool = _sound_effects.is_muted() or _slider.value <= 0.0
	var s := BUTTON_SIZE / 48.0
	var color := MUTED_COLOR if silent else ICON_COLOR
	_button.draw_colored_polygon(PackedVector2Array([
		Vector2(8, 18) * s, Vector2(16, 18) * s, Vector2(26, 9) * s,
		Vector2(26, 39) * s, Vector2(16, 30) * s, Vector2(8, 30) * s,
	]), color)
	if silent:
		_button.draw_line(Vector2(31, 17) * s, Vector2(43, 31) * s, color, 3.5 * s)
		_button.draw_line(Vector2(43, 17) * s, Vector2(31, 31) * s, color, 3.5 * s)
		return
	_button.draw_arc(Vector2(26, 24) * s, 7 * s, -PI / 3.0, PI / 3.0, 12, color, 3.0 * s)
	if _slider.value > 0.5:
		_button.draw_arc(Vector2(26, 24) * s, 14 * s, -PI / 3.0, PI / 3.0, 16, color, 3.0 * s)
