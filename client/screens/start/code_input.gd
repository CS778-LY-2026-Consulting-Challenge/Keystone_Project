extends Control
## Six boxes for an invite code. A see-through LineEdit on top takes the typing and pasting; this
## control draws the boxes and the letters. Letters are made uppercase, anything that is not a letter or
## a digit is dropped, and only the first six are kept. The caret stays at the end, as in a PIN field,
## because the hidden LineEdit's own layout does not line up with the boxes.

signal submitted(code: String)

const StartArt = preload("res://screens/start/start_art.gd")

const LENGTH := 6
const BOX := Vector2(64, 76)
const GAP := 12.0
const FONT_SIZE := 44

var edit: LineEdit

var _not_code := RegEx.create_from_string("[^A-Za-z0-9]")
var _time := 0.0
var _shake := 0.0


func _init() -> void:
	custom_minimum_size = Vector2(BOX.x * LENGTH + GAP * (LENGTH - 1), BOX.y + 6)
	edit = LineEdit.new()
	edit.name = "InviteCode"
	# No max_length: it would cut a pasted " ab-12cd" before the spaces and dash are dropped.
	edit.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	edit.context_menu_enabled = false
	edit.add_theme_color_override("font_color", Color(0, 0, 0, 0))
	edit.add_theme_color_override("caret_color", Color(0, 0, 0, 0))
	edit.add_theme_color_override("selection_color", Color(0, 0, 0, 0))
	edit.add_theme_color_override("font_selected_color", Color(0, 0, 0, 0))
	for state in ["normal", "focus", "read_only"]:
		edit.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	add_child(edit)


func _ready() -> void:
	edit.text_changed.connect(_on_text_changed)
	edit.text_submitted.connect(func(_text: String) -> void: submitted.emit(code()))
	edit.focus_entered.connect(queue_redraw)
	edit.focus_exited.connect(queue_redraw)
	edit.gui_input.connect(_on_edit_input)


func code() -> String:
	return edit.text


func set_code(value: String) -> void:
	edit.text = _clean(value)
	edit.caret_column = edit.text.length()
	queue_redraw()


func shake() -> void:
	_shake = 0.4


func _process(delta: float) -> void:
	_time += delta
	_shake = maxf(_shake - delta, 0.0)
	queue_redraw()


func _clean(text: String) -> String:
	return _not_code.sub(text, "", true).to_upper().left(LENGTH)


func _on_text_changed(text: String) -> void:
	var cleaned := _clean(text)
	if cleaned != text:
		# The caret goes after what was kept of the text before it.
		var before := _clean(text.left(edit.caret_column)).length()
		edit.text = cleaned
		edit.caret_column = mini(before, cleaned.length())
	queue_redraw()


## Clicks and arrow keys would move the hidden caret somewhere the boxes do not show, so it goes back
## to the end.
func _on_edit_input(event: InputEvent) -> void:
	var moves_caret := event is InputEventMouseButton and (event as InputEventMouseButton).pressed
	if event is InputEventKey and event.is_pressed():
		moves_caret = (event as InputEventKey).keycode in [KEY_LEFT, KEY_RIGHT, KEY_HOME, KEY_END, KEY_UP, KEY_DOWN]
	if moves_caret:
		_pin_caret.call_deferred()


func _pin_caret() -> void:
	edit.caret_column = edit.text.length()
	queue_redraw()


func _draw() -> void:
	var font := StartArt.font(0.9)
	var text := edit.text
	var focused := edit.has_focus()
	var active := mini(edit.caret_column, LENGTH - 1)
	var offset := Vector2(sin(_shake * 60.0) * 10.0 * _shake / 0.4, 0)
	for i in LENGTH:
		var rect := Rect2(offset + Vector2(i * (BOX.x + GAP), 0), BOX)
		var filled := i < text.length()
		var style := StartArt.box(Color("15121f") if not filled else StartArt.PANEL_LIGHT, StartArt.PANEL_EDGE, 6, 3, 4)
		if focused and i == active and text.length() < LENGTH:
			style.outline = StartArt.YELLOW
		draw_style_box(style, rect)
		if filled:
			var letter := text[i]
			var width := font.get_string_size(letter, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
			draw_string(font, rect.position + Vector2((BOX.x - width) / 2.0, 52), letter, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, StartArt.TEXT)
		elif focused and i == active and fmod(_time, 1.0) < 0.6:
			draw_rect(Rect2(rect.position + Vector2(BOX.x / 2.0 - 12.0, 54), Vector2(24, 5)), StartArt.YELLOW)
