extends HBoxContainer
## The player's name, ready to edit: click it or the pencil to type a new one, or roll the dice for a
## random one. An empty name goes back to the last good one. Every change is saved (see Profile).

signal name_changed(display_name: String)

const StartArt = preload("res://screens/start/start_art.gd")
const Profile = preload("res://screens/start/profile.gd")
const ActionButton = preload("res://screens/start/action_button.gd")

var edit: LineEdit
var dice: Button
var pencil: Button

var _rng := RandomNumberGenerator.new()
var _committed := ""


func _init(font_size := 40, button_side := 56.0) -> void:
	add_theme_constant_override("separation", 10)
	_rng.randomize()
	edit = LineEdit.new()
	edit.name = "DisplayName"
	edit.max_length = Profile.MAX_LENGTH
	edit.size_flags_horizontal = SIZE_EXPAND_FILL
	edit.select_all_on_focus = true
	edit.caret_blink = true
	edit.placeholder_text = "Your name"
	edit.add_theme_font_override("font", StartArt.font(0.8, 1))
	edit.add_theme_font_size_override("font_size", font_size)
	edit.add_theme_color_override("font_color", StartArt.TEXT)
	edit.add_theme_color_override("caret_color", StartArt.YELLOW)
	edit.add_theme_color_override("selection_color", Color(StartArt.YELLOW, 0.35))
	edit.add_theme_color_override("font_placeholder_color", StartArt.DISABLED_TEXT)
	var field := StartArt.box(StartArt.FIELD, StartArt.FIELD, 0, 0, 4)
	field.content_margin_left = 14
	field.content_margin_right = 14
	field.content_margin_top = 4
	field.content_margin_bottom = 4
	edit.add_theme_stylebox_override("normal", field)
	var focus := StartArt.box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 3, 4)
	focus.hollow = true
	focus.outline = StartArt.YELLOW
	edit.add_theme_stylebox_override("focus", focus)
	add_child(edit)

	pencil = ActionButton.make_icon("pencil", "Change your name", button_side, 4.0)
	pencil.name = "Rename"
	pencil.focus_mode = FOCUS_NONE
	add_child(pencil)
	dice = ActionButton.make_icon("dice", "Pick a random name", button_side, 4.0)
	dice.name = "RandomName"
	dice.focus_mode = FOCUS_NONE
	add_child(dice)


func _ready() -> void:
	_committed = Profile.load_name(_rng)
	edit.text = _committed
	edit.text_changed.connect(_on_text_changed)
	edit.text_submitted.connect(func(_text: String) -> void: edit.release_focus())
	edit.focus_exited.connect(commit)
	pencil.pressed.connect(func() -> void:
		edit.grab_focus()
		edit.select_all())
	dice.pressed.connect(roll)


func current_name() -> String:
	return _committed


func set_editable(editable: bool) -> void:
	edit.editable = editable
	pencil.disabled = not editable
	dice.disabled = not editable


## A new random name, with a little spin of the dice.
func roll() -> void:
	var display_name := Profile.random_name(_rng)
	while display_name == _committed:
		display_name = Profile.random_name(_rng)
	edit.text = display_name
	commit()
	dice.pivot_offset = dice.size / 2.0
	var tween := create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.tween_property(dice, "rotation", TAU, 0.35).from(0.0)
	_flash()


## Keeps a valid name and saves it. An empty one goes back to the last good name.
func commit() -> void:
	var display_name := edit.text.strip_edges()
	if not Profile.is_valid(display_name):
		edit.text = _committed
		return
	edit.text = display_name
	if display_name != _committed:
		_committed = display_name
		Profile.save_name(display_name)
		name_changed.emit(display_name)


func _on_text_changed(text: String) -> void:
	var cleaned := Profile.clean(text)
	if cleaned != text:
		var caret := edit.caret_column
		edit.text = cleaned
		edit.caret_column = mini(caret, cleaned.length())


func _flash() -> void:
	edit.modulate = Color(1.6, 1.5, 0.8)
	create_tween().tween_property(edit, "modulate", Color.WHITE, 0.4)
