class_name StartScreen
extends Control
## The first screen: the game's name over a living island, a menu down the left, and your character and
## name on the right. Create Room makes a room for 27 players in 9 squads, Join Room asks for an invite
## code, Find Match is not ready yet, and Quit closes the desktop build (the web build has no Quit).
## The character picked here is the one you play in every match (#236).

signal create_requested(display_name: String, character: String)
signal join_requested(invite_code: String, display_name: String, character: String)
signal cancel_requested

const StartArt = preload("res://screens/start/start_art.gd")
const StartBackground = preload("res://screens/start/start_background.gd")
const Logo = preload("res://screens/start/logo.gd")
const MenuItem = preload("res://screens/start/menu_item.gd")
const ActionButton = preload("res://screens/start/action_button.gd")
const NameField = preload("res://screens/start/name_field.gd")
const JoinPanel = preload("res://screens/start/join_panel.gd")
const SettingsPanel = preload("res://screens/start/settings_panel.gd")
const GameRulesPanel = preload("res://screens/start/game_rules_panel.gd")
const CharacterPanel = preload("res://screens/start/character_panel.gd")
const StatusBanner = preload("res://screens/start/status_banner.gd")
const Hero = preload("res://screens/start/hero.gd")
const Profile = preload("res://screens/start/profile.gd")

const TAGLINE := "BOMB BATTLE FOR UP TO 99 PLAYERS"
const FIND_MATCH_TOOLTIP := "Matchmaking is coming soon."
## The middle of the character and name column on the right.
const SIDE_X := 1480.0
const CARD_TOP := 760.0

var background: StartBackground
var name_field: NameField
var join_panel: JoinPanel
var settings_panel: SettingsPanel
var game_rules_panel: GameRulesPanel
var character_panel: CharacterPanel
var status_banner: StatusBanner
var create_button: Button
var join_button: Button
var find_match_button: Button
var game_rules_button: Button
var settings_button: Button
## Null in the web build, where a page cannot close its own tab.
var quit_button: Button
var previous_character_button: Button
var next_character_button: Button
var characters_button: Button
var hero: Hero

## Everything but the background and the modal windows. Its controls give up focus while a window is open.
var _page: Control
var _logo: Logo
var _character_title: Label
var _character := ""
var _rng := RandomNumberGenerator.new()
## When the screen opens, these fade in one after another...
var _intro_fades: Array[Control] = []
## ...and these slide in from the left to where they rest. The menu slides as a whole: its lines sit in
## a VBoxContainer, which would put any line moved on its own straight back.
var _intro_slides: Dictionary[Control, Vector2] = {}
var _intro_tweens: Array[Tween] = []
## Goes up with each intro, so one that is still waiting for its frame knows it was replaced.
var _intro_run := 0
var _busy := false
## "create" or "join" while a try started here is under way, so a failed join can reopen the code card.
var _last_action := ""


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	theme = StartArt.make_theme()
	_rng.randomize()
	background = StartBackground.new()
	background.name = "Background"
	background.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	background.focus = Vector2(0.62, 0.5)
	add_child(background)
	_page = Control.new()
	_page.name = "Page"
	_page.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_page.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_page)
	_add_shades()
	_add_title()
	_add_menu()
	_add_player_side()

	join_panel = JoinPanel.new()
	join_panel.name = "JoinPanel"
	join_panel.position = Vector2(640, 356)
	_page.add_child(join_panel)
	status_banner = StatusBanner.new()
	status_banner.name = "Status"
	status_banner.position = Vector2(104, 920)
	status_banner.custom_minimum_size = Vector2(760, 0)
	_page.add_child(status_banner)
	character_panel = CharacterPanel.new()
	character_panel.name = "Characters"
	add_child(character_panel)
	settings_panel = SettingsPanel.new()
	settings_panel.name = "Settings"
	add_child(settings_panel)
	game_rules_panel = GameRulesPanel.new()
	game_rules_panel.name = "GameRules"
	add_child(game_rules_panel)

	create_button.pressed.connect(request_create)
	join_button.pressed.connect(func() -> void:
		if join_panel.visible:
			join_panel.close()
		else:
			join_panel.open())
	settings_button.pressed.connect(_open_settings)
	game_rules_button.pressed.connect(_open_game_rules)
	if quit_button != null:
		quit_button.pressed.connect(get_tree().quit)
	join_panel.join_pressed.connect(request_join)
	join_panel.closed.connect(func() -> void:
		if is_visible_in_tree() and not _busy and not _window_open():
			join_button.grab_focus())
	settings_panel.closed.connect(_on_window_closed.bind(settings_button))
	game_rules_panel.closed.connect(_on_window_closed.bind(game_rules_button))
	character_panel.closed.connect(_on_window_closed.bind(create_button))
	character_panel.picked.connect(set_character)
	status_banner.cancel_pressed.connect(cancel_requested.emit)
	name_field.dice.pressed.connect(hero.hop)
	hero.clicked.connect(_open_characters)
	characters_button.pressed.connect(_open_characters)
	previous_character_button.pressed.connect(step_character.bind(-1))
	next_character_button.pressed.connect(step_character.bind(1))

	set_character(Profile.load_character(_rng, StartArt.character_names()), false)
	set_connection_status(false, "")
	visibility_changed.connect(_on_visibility_changed)
	_play_intro.call_deferred()


## Starts creating a room with the current name and character.
func request_create() -> void:
	if _busy:
		return
	name_field.commit()
	join_panel.close()
	_last_action = "create"
	create_requested.emit(name_field.current_name(), _character)


## Starts joining the room with this invite code, with the current name and character.
func request_join(code: String) -> void:
	if _busy:
		return
	name_field.commit()
	_last_action = "join"
	join_requested.emit(code.to_upper(), name_field.current_name(), _character)


## Opens the invite code card, filled in with `code`. Used when the game is opened from an invite link.
func open_join(code := "") -> void:
	join_panel.open(code)


func current_character() -> String:
	return _character


## Shows this character and, unless `save` is false, saves it. It is sent with the next Create Room or
## Join Room.
func set_character(character: String, save := true) -> void:
	if character.is_empty() or not StartArt.character_names().has(character):
		return
	_character = character
	hero.set_character(character)
	_character_title.text = StartArt.character_title(character)
	if save:
		Profile.save_character(character)


## The next (1) or previous (-1) character in the list.
func step_character(step: int) -> void:
	var characters := StartArt.character_names()
	if characters.is_empty():
		return
	set_character(characters[posmod(characters.find(_character) + step, characters.size())])


## While connecting, the buttons are locked and a Cancel button shows. Otherwise `message` says why the
## last try did not work, or is empty.
func set_connection_status(connecting: bool, message: String) -> void:
	var was_busy := _busy
	_busy = connecting
	_set_enabled(create_button, not connecting)
	_set_enabled(join_button, not connecting)
	_set_enabled(game_rules_button, not connecting)
	for button in [previous_character_button, next_character_button, characters_button]:
		_set_enabled(button, not connecting)
	hero.mouse_filter = MOUSE_FILTER_IGNORE if connecting else MOUSE_FILTER_STOP
	name_field.set_editable(not connecting)
	join_panel.set_busy(connecting)
	if connecting:
		status_banner.show_busy(message)
	elif message.is_empty():
		status_banner.clear()
	elif _last_action == "join":
		status_banner.clear()
		join_panel.open()
		join_panel.show_error(message)
	else:
		status_banner.show_error(message)
	if was_busy and not connecting and is_visible_in_tree() and not _window_open():
		if join_panel.visible:
			join_panel.focus_default()
		else:
			create_button.grab_focus()


## Shows the screen again, for example after leaving a lobby or a match, with an optional message.
func show_with_status(message: String) -> void:
	set_connection_status(false, message)
	_last_action = ""
	show()


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event.is_action_pressed("ui_cancel") and join_panel.visible:
		join_panel.close()
		get_viewport().set_input_as_handled()
		return
	var side := _movement_side(event)
	if side >= 0:
		get_viewport().set_input_as_handled()
		_move_focus(side)


## W A S D move the keyboard focus the way the arrow keys do, as in the match menu (#241). They reach
## this only when nothing used them: a name or code field takes them as letters first.
static func _movement_side(event: InputEvent) -> int:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return -1
	if key.is_action("move_up"):
		return SIDE_TOP
	if key.is_action("move_down"):
		return SIDE_BOTTOM
	if key.is_action("move_left"):
		return SIDE_LEFT
	if key.is_action("move_right"):
		return SIDE_RIGHT
	return -1


func _move_focus(side: Side) -> void:
	var owner := get_viewport().gui_get_focus_owner()
	if owner != null:
		var target := owner.find_valid_focus_neighbor(side)
		if target != null:
			target.grab_focus()
		return
	# Nothing has the focus yet, for example after a click on the island: start where Enter would.
	if character_panel.is_open():
		character_panel.focus_default()
	elif settings_panel.is_open():
		settings_panel.close_button.grab_focus()
	elif join_panel.visible:
		join_panel.focus_default()
	elif not _busy:
		create_button.grab_focus()


func _on_visibility_changed() -> void:
	if visible:
		process_mode = PROCESS_MODE_INHERIT
		_play_intro()
		return
	# While a lobby or a match is on screen nothing here runs, and nothing from before stays open, so the
	# screen comes back clean and a later error is not taken for a failed join.
	process_mode = PROCESS_MODE_DISABLED
	_stop_intro()
	_last_action = ""
	join_panel.dismiss()
	settings_panel.dismiss()
	game_rules_panel.dismiss()
	character_panel.dismiss()
	_page.focus_behavior_recursive = FOCUS_BEHAVIOR_INHERITED


func _window_open() -> bool:
	return settings_panel.is_open() or character_panel.is_open() or game_rules_panel.is_open()


func _open_settings() -> void:
	_page.focus_behavior_recursive = FOCUS_BEHAVIOR_DISABLED
	settings_panel.open()


func _open_game_rules() -> void:
	if _busy:
		return
	join_panel.close()
	_page.focus_behavior_recursive = FOCUS_BEHAVIOR_DISABLED
	game_rules_panel.open()


func _open_characters() -> void:
	if _busy:
		return
	join_panel.close()
	_page.focus_behavior_recursive = FOCUS_BEHAVIOR_DISABLED
	character_panel.open(_character)


func _on_window_closed(button: Button) -> void:
	_page.focus_behavior_recursive = FOCUS_BEHAVIOR_INHERITED
	if is_visible_in_tree() and not _busy:
		button.grab_focus()


## A locked button also gives up the keyboard focus, so it no longer looks chosen.
func _set_enabled(button: Button, enabled: bool) -> void:
	if button is MenuItem:
		(button as MenuItem).set_disabled_with_focus(not enabled)
		return
	button.disabled = not enabled
	if not enabled and button.has_focus():
		button.release_focus()


## Darkens the island behind the menu and along the bottom, so the text reads well.
func _add_shades() -> void:
	_page.add_child(_shade(Vector2(0, 0.5), Vector2(1, 0.5),
		[Color(StartArt.INK, 0.94), Color(StartArt.INK, 0.82), Color(StartArt.INK, 0.0)], [0.0, 0.3, 0.6]))
	_page.add_child(_shade(Vector2(0.5, 0), Vector2(0.5, 1),
		[Color(StartArt.INK, 0.0), Color(StartArt.INK, 0.0), Color(StartArt.INK, 0.6)], [0.0, 0.7, 1.0]))


func _add_title() -> void:
	_logo = Logo.new()
	_logo.name = "Logo"
	_logo.cell = 14.0
	_logo.position = Vector2(104, 84)
	_page.add_child(_logo)
	var tagline := Label.new()
	tagline.text = TAGLINE
	tagline.position = Vector2(124, _logo.position.y + _logo.custom_minimum_size.y + 4.0)
	tagline.add_theme_font_override("font", StartArt.font(0.7, 4))
	tagline.add_theme_font_size_override("font_size", 24)
	tagline.add_theme_color_override("font_color", StartArt.YELLOW_LIGHT)
	tagline.add_theme_constant_override("outline_size", 8)
	_page.add_child(tagline)


func _add_menu() -> void:
	var menu := VBoxContainer.new()
	menu.name = "Menu"
	menu.position = Vector2(64, 320)
	menu.add_theme_constant_override("separation", 0)
	_page.add_child(menu)
	_intro_slides[menu] = menu.position
	create_button = MenuItem.new("Create Room", "Host a room for 27 players in 9 squads")
	join_button = MenuItem.new("Join Room", "Enter a friend's invite code")
	find_match_button = MenuItem.new("Find Match", "Jump into a game with players online", "SOON")
	game_rules_button = MenuItem.new("How to Play", "Winning, items, ghosts and bots")
	settings_button = MenuItem.new("Settings", "Controls and more")
	var items: Array[Button] = [create_button, join_button, find_match_button, game_rules_button, settings_button]
	if not OS.has_feature("web"):
		quit_button = MenuItem.new("Quit", "Close the game")
		items.append(quit_button)
	for item in items:
		item.name = item.text.replace(" ", "")
		# Left and right stay put. Otherwise A or D would jump into the name field, select the name, and
		# the next W or S would type over it.
		item.focus_neighbor_left = NodePath(".")
		item.focus_neighbor_right = NodePath(".")
		menu.add_child(item)
		_intro_fades.append(item)
	(find_match_button as MenuItem).set_disabled_with_focus(true)
	find_match_button.tooltip_text = FIND_MATCH_TOOLTIP
	find_match_button.mouse_default_cursor_shape = CURSOR_FORBIDDEN


## Your character with arrows to change it, its name, and your name card under it.
func _add_player_side() -> void:
	hero = Hero.new(2.5)
	hero.name = "Hero"
	var hero_size := hero.custom_minimum_size
	hero.position = Vector2(SIDE_X - hero_size.x / 2.0, CARD_TOP - 70.0 - hero_size.y)
	_page.add_child(hero)
	var arrow_y := hero.position.y + hero_size.y * 0.42
	previous_character_button = ActionButton.make_icon("left", "Previous character", 64.0, 5.0)
	previous_character_button.name = "PreviousCharacter"
	previous_character_button.position = Vector2(SIDE_X - 220.0 - 64.0, arrow_y)
	next_character_button = ActionButton.make_icon("right", "Next character", 64.0, 5.0)
	next_character_button.name = "NextCharacter"
	next_character_button.position = Vector2(SIDE_X + 220.0, arrow_y)
	for button in [previous_character_button, next_character_button]:
		button.focus_mode = FOCUS_NONE
		_page.add_child(button)

	var title_row := HBoxContainer.new()
	title_row.name = "CharacterName"
	title_row.alignment = BoxContainer.ALIGNMENT_CENTER
	title_row.add_theme_constant_override("separation", 12)
	title_row.position = Vector2(SIDE_X - 280.0, CARD_TOP - 62.0)
	title_row.custom_minimum_size = Vector2(560, 0)
	_page.add_child(title_row)
	_character_title = Label.new()
	_character_title.add_theme_font_override("font", StartArt.font(0.9, 1))
	_character_title.add_theme_font_size_override("font_size", 30)
	_character_title.add_theme_color_override("font_color", StartArt.YELLOW)
	_character_title.add_theme_constant_override("outline_size", 10)
	title_row.add_child(_character_title)
	characters_button = ActionButton.make_icon("grid", "All characters", 46.0, 3.0)
	characters_button.name = "AllCharacters"
	characters_button.focus_mode = FOCUS_NONE
	title_row.add_child(characters_button)

	var card := PanelContainer.new()
	card.name = "NameCard"
	card.add_theme_stylebox_override("panel", StartArt.panel_box(24))
	card.custom_minimum_size = Vector2(560, 0)
	card.position = Vector2(SIDE_X - 280.0, CARD_TOP)
	_page.add_child(card)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	card.add_child(column)
	var label := Label.new()
	label.text = "PLAYER NAME"
	label.add_theme_font_override("font", StartArt.font(0.7, 3))
	label.add_theme_font_size_override("font_size", 18)
	label.add_theme_color_override("font_color", StartArt.MUTED)
	column.add_child(label)
	name_field = NameField.new(40, 56.0)
	column.add_child(name_field)
	_intro_fades.append(card)
	_intro_slides[card] = card.position


## A full-screen gradient over the island.
func _shade(from: Vector2, to: Vector2, colors: Array[Color], offsets: Array[float]) -> TextureRect:
	var gradient := Gradient.new()
	gradient.colors = PackedColorArray(colors)
	gradient.offsets = PackedFloat32Array(offsets)
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.width = 256
	texture.height = 256
	texture.fill_from = from
	texture.fill_to = to
	var rect := TextureRect.new()
	rect.texture = texture
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	rect.mouse_filter = MOUSE_FILTER_IGNORE
	return rect


## The name drops in, the menu and the name card slide in, and the menu lines fade in one by one.
func _play_intro() -> void:
	_stop_intro()
	var run := _intro_run
	if not is_visible_in_tree():
		return
	_logo.play_intro()
	await get_tree().process_frame
	if run != _intro_run or not is_visible_in_tree():
		return
	for i in _intro_fades.size():
		var item := _intro_fades[i]
		item.modulate.a = 0.0
		var tween := item.create_tween()
		tween.tween_interval(0.25 + i * 0.06)
		tween.tween_property(item, "modulate:a", 1.0, 0.3)
		_intro_tweens.append(tween)
	for item: Control in _intro_slides:
		item.position = _intro_slides[item] + Vector2(-48, 0)
		var tween := item.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tween.tween_interval(0.2)
		tween.tween_property(item, "position", _intro_slides[item], 0.5)
		_intro_tweens.append(tween)
	if not join_panel.visible and not _busy and not _window_open():
		create_button.grab_focus()


## Ends any intro at once, with everything where it rests, and cancels one still waiting for its frame.
func _stop_intro() -> void:
	_intro_run += 1
	for tween in _intro_tweens:
		if tween.is_valid():
			tween.kill()
	_intro_tweens.clear()
	for item in _intro_fades:
		item.modulate.a = 1.0
	for item: Control in _intro_slides:
		item.position = _intro_slides[item]
