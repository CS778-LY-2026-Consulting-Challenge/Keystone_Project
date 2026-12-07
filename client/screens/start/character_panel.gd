extends "res://screens/start/modal_window.gd"
## The window that lists every character. The one under the mouse or the keys walks on the spot and
## its name shows at the top. Clicking one picks it, and the dice picks one at random. The list is built
## the first time it opens, so a player who never opens it does not load every character sheet.

signal picked(character: String)

const ActionButton = preload("res://screens/start/action_button.gd")
const PixelBox = preload("res://screens/start/pixel_box.gd")

const COLUMNS := 12
const CELL := Vector2(84, 84)
const CELL_DEPTH := 4
const GAP := 8
## Each 16 px art pixel shows as 4 screen pixels, so the small characters stay sharp.
const SPRITE_SCALE := 2.0 / 3.0
const MAX_VISIBLE_ROWS := 8

var close_button: Button
var dice_button: Button
var selected := ""

var _grid: GridContainer
var _hovered_name: Label
var _cells: Dictionary[String, Button] = {}
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	super(32.0, 0.94)
	_rng.randomize()
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 18)
	card.add_child(column)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	column.add_child(header)
	var title := Label.new()
	title.text = "Choose a character"
	title.add_theme_font_override("font", StartArt.font(1.0, 2))
	title.add_theme_font_size_override("font_size", 46)
	header.add_child(title)
	_hovered_name = Label.new()
	_hovered_name.size_flags_horizontal = SIZE_EXPAND_FILL
	_hovered_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hovered_name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hovered_name.add_theme_font_override("font", StartArt.font(0.8, 1))
	_hovered_name.add_theme_font_size_override("font_size", 28)
	_hovered_name.add_theme_color_override("font_color", StartArt.YELLOW)
	header.add_child(_hovered_name)
	dice_button = ActionButton.make_icon("dice", "Random character", 56.0, 4.0)
	dice_button.name = "Random"
	header.add_child(dice_button)
	close_button = ActionButton.make_icon("close", "Close (Esc)", 56.0, 4.0)
	close_button.name = "Close"
	header.add_child(close_button)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	_grid = GridContainer.new()
	_grid.columns = COLUMNS
	_grid.add_theme_constant_override("h_separation", GAP)
	_grid.add_theme_constant_override("v_separation", GAP)
	scroll.add_child(_grid)
	var characters := StartArt.character_names()
	var rows := mini(ceili(characters.size() / float(COLUMNS)), MAX_VISIBLE_ROWS)
	scroll.custom_minimum_size = Vector2(
		COLUMNS * (CELL.x + GAP) - GAP,
		rows * (CELL.y + CELL_DEPTH + GAP) - GAP)


func _ready() -> void:
	super()
	close_button.pressed.connect(close)
	dice_button.pressed.connect(func() -> void:
		var characters := StartArt.character_names()
		var character := selected
		while characters.size() > 1 and character == selected:
			character = characters[_rng.randi_range(0, characters.size() - 1)]
		_pick(character))


func open(current: String) -> void:
	if _cells.is_empty():
		for character in StartArt.character_names():
			_grid.add_child(_make_cell(character))
	_select(current)
	_pop_in()
	_hovered_name.text = StartArt.character_title(current)
	focus_default()


## The current character's cell, or Close if there is none.
func focus_default() -> void:
	if _cells.has(selected):
		_cells[selected].grab_focus()
	else:
		close_button.grab_focus()


func cell_for(character: String) -> Button:
	return _cells.get(character)


func _make_cell(character: String) -> Button:
	var cell := ActionButton.make("", "secondary", 20, Vector2.ZERO, CELL_DEPTH)
	cell.name = character
	cell.custom_minimum_size = CELL + Vector2(0, CELL_DEPTH)
	cell.tooltip_text = StartArt.character_title(character)
	var sprite := AnimatedSprite2D.new()
	sprite.sprite_frames = StartArt.character_frames(character)
	sprite.scale = Vector2.ONE * SPRITE_SCALE
	sprite.position = Vector2(CELL.x / 2.0, CELL.y / 2.0 - 2.0)
	sprite.play("idle_down")
	cell.add_child(sprite)
	var walk := func() -> void:
		sprite.play("walk_down")
		_hovered_name.text = StartArt.character_title(character)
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


func _select(character: String) -> void:
	if _cells.has(selected):
		_mark(_cells[selected], false)
	selected = character
	if _cells.has(selected):
		_mark(_cells[selected], true)


## The picked character's cell keeps a yellow outline.
func _mark(cell: Button, on: bool) -> void:
	for style: PixelBox in cell.get_meta(&"pixel_boxes", []):
		style.outline = StartArt.YELLOW if on else StartArt.INK
		style.emit_changed()
	cell.queue_redraw()


func _pick(character: String) -> void:
	if not is_open():
		return
	_select(character)
	picked.emit(character)
	close()
