extends HBoxContainer
## The player's name, ready to edit: click it or the pencil to type a new one, or roll the dice for a
## random one. An empty name goes back to the last good one. Every change is saved (see Profile).
## Its field and buttons are its children in start.tscn.

signal name_changed(display_name: String)

const Profile = preload("res://screens/start/profile.gd")

@onready var edit: LineEdit = $DisplayName
@onready var pencil: Button = $Rename
@onready var dice: Button = $RandomName

var _rng := RandomNumberGenerator.new()
var _committed := ""


func _ready() -> void:
	_rng.randomize()
	edit.max_length = Profile.MAX_LENGTH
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
