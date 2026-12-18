extends "res://screens/start/modal_window.gd"
## The window that lists every character, the five classes with a skill first (#378). The one under the mouse or
## the keys walks on the spot and its name, and a class's skill, show at the top. Clicking one picks it, and the dice
## picks one at random. The window is laid out in character_panel.tscn, but its cells are added from here the first time it opens, so a player
## who never opens it does not load every character sheet.

signal picked(character: String)

const ActionButton = preload("res://screens/ui/action_button.gd")
const UiArt = preload("res://screens/ui/ui_art.gd")

const CELL := Vector2(84, 84)
const CELL_DEPTH := 4
const GAP := 8
## Each 16 px art pixel shows as 4 screen pixels, so the small characters stay sharp.
const SPRITE_SCALE := 2.0 / 3.0
const MAX_VISIBLE_ROWS := 8

@onready var close_button: Button = %Close
@onready var dice_button: Button = %Random
var selected := ""

@onready var _scroll: ScrollContainer = %Scroll
@onready var _grid: GridContainer = %Grid
@onready var _hovered_name: Label = %HoveredName
var _cells: Dictionary[String, ActionButton] = {}
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	super()
	_rng.randomize()
	# As many rows as there are characters, up to MAX_VISIBLE_ROWS; the rest scroll.
	var columns := _grid.columns
	var rows := mini(ceili(UiArt.picker_names().size() / float(columns)), MAX_VISIBLE_ROWS)
	_scroll.custom_minimum_size = Vector2(
		columns * (CELL.x + GAP) - GAP,
		rows * (CELL.y + CELL_DEPTH + GAP) - GAP)
	close_button.pressed.connect(close)
	dice_button.pressed.connect(func() -> void:
		var characters := UiArt.picker_names()
		var character := selected
		while characters.size() > 1 and character == selected:
			character = characters[_rng.randi_range(0, characters.size() - 1)]
		_pick(character))


func open(current: String) -> void:
	if _cells.is_empty():
		for character in UiArt.picker_names():
			_grid.add_child(_make_cell(character))
	_select(current)
	_pop_in()
	_hovered_name.text = UiArt.class_title(current)
	focus_default()


## The current character's cell, or Close if there is none.
func focus_default() -> void:
	if _cells.has(selected):
		_cells[selected].grab_focus()
	else:
		close_button.grab_focus()


func cell_for(character: String) -> Button:
	return _cells.get(character)


func _make_cell(character: String) -> ActionButton:
	var cell: ActionButton = ActionButton.new()
	cell.theme_type_variation = &"CharacterCell"
	cell.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	cell.name = character
	cell.custom_minimum_size = CELL + Vector2(0, CELL_DEPTH)
	cell.tooltip_text = UiArt.class_title(character)
	var sprite := AnimatedSprite2D.new()
	sprite.sprite_frames = UiArt.character_frames(character)
	sprite.scale = Vector2.ONE * SPRITE_SCALE
	sprite.position = Vector2(CELL.x / 2.0, CELL.y / 2.0 - 2.0)
	sprite.play("idle_down")
	cell.add_child(sprite)
	var walk := func() -> void:
		sprite.play("walk_down")
		_hovered_name.text = UiArt.class_title(character)
	var stand := func() -> void:
		if not cell.has_focus() and not cell.is_hovered():
			sprite.play("idle_down")
	cell.mouse_entered.connect(walk)
	cell.focus_entered.connect(walk)
	cell.mouse_exited.connect(stand)
	cell.focus_exited.connect(stand)
	cell.button_down.connect(func() -> void: sprite.position.y = CELL.y / 2.0 - 2.0 + CELL_DEPTH - 2)
	cell.button_up.connect(func() -> void: sprite.position.y = CELL.y / 2.0 - 2.0)
	cell.pressed.connect(_pick.bind(character))
	_cells[character] = cell
	return cell


## The picked character's cell keeps a yellow outline.
func _select(character: String) -> void:
	if _cells.has(selected):
		_cells[selected].marked = false
	selected = character
	if _cells.has(selected):
		_cells[selected].marked = true


func _pick(character: String) -> void:
	if not is_open():
		return
	_select(character)
	picked.emit(character)
	close()
