class_name StartScreen
extends Control
## The first screen: the game's name over a living island, a menu down the left, and your character and
## name on the right. Create Room makes a room for 99 players in 33 squads, Join Room asks for an invite
## code, Find Match joins the online matchmaking queue (#373), and Quit closes the desktop build (the
## web build has no Quit). The character picked here is the one you play in every match (#236).
## Opened with the fixed playtest link (`?room=playtest`, #417), the menu starts with Join Playtest, which takes you
## to the one playtest lobby.
## Everything on it is laid out in start.tscn / matchmaking_start.tscn and styled by ui_theme.tres;
## this script wires it up.

signal create_requested(display_name: String, character: String)
signal join_requested(invite_code: String, display_name: String, character: String)
signal find_match_requested(display_name: String, character: String)
signal playtest_requested(display_name: String, character: String)
signal tutorial_requested
signal cancel_requested
signal cancel_matchmaking_requested

const UiArt = preload("res://screens/ui/ui_art.gd")
const IslandBackground = preload("res://screens/ui/island_background.gd")
const Logo = preload("res://screens/start/logo.gd")
const MenuItem = preload("res://screens/start/menu_item.gd")
const NameField = preload("res://screens/start/name_field.gd")
const JoinPanel = preload("res://screens/start/join_panel.gd")
const QueuePanel = preload("res://screens/start/queue_panel.gd")
const QUEUE_PANEL_SCENE := preload("res://screens/start/queue_panel.tscn")
const SettingsPanel = preload("res://screens/start/settings_panel.gd")
const GameRulesPanel = preload("res://screens/start/game_rules_panel.gd")
const CharacterPanel = preload("res://screens/start/character_panel.gd")
const StatusBanner = preload("res://screens/start/status_banner.gd")
const Hero = preload("res://screens/start/hero.gd")
const Profile = preload("res://screens/start/profile.gd")

@onready var background: IslandBackground = %Background
@onready var name_field: NameField = %NameField
@onready var join_panel: JoinPanel = %JoinPanel
@onready var settings_panel: SettingsPanel = %SettingsWindow
@onready var game_rules_panel: GameRulesPanel = %GameRulesWindow
@onready var character_panel: CharacterPanel = %CharacterWindow
@onready var status_banner: StatusBanner = %Status
## Hidden unless the game was opened with the playtest link (#417).
@onready var playtest_button: Button = %JoinPlaytest
@onready var create_button: Button = %CreateRoom
@onready var join_button: Button = %JoinRoom
@onready var find_match_button: Button = %FindMatch
@onready var game_rules_button: Button = %HowToPlay
@onready var settings_button: Button = %Settings
## Null in the web build, where a page cannot close its own tab.
@onready var quit_button: Button = %Quit
@onready var previous_character_button: Button = %PreviousCharacter
@onready var next_character_button: Button = %NextCharacter
@onready var characters_button: Button = %AllCharacters
@onready var hero: Hero = %Hero

## Everything but the background and the windows. Its controls give up focus while a window is open.
@onready var _page: Control = $Page
@onready var _logo: Logo = %Logo
@onready var _menu: VBoxContainer = %Menu
@onready var _name_card: Control = %NameCard
@onready var _character_title: Label = %CharacterTitle
var _character := ""
var _rng := RandomNumberGenerator.new()
## When the screen opens, the menu lines and the name card fade in one after another...
var _intro_fades: Array[Control] = []
## ...and the menu and the name card slide in from the left to where they rest. The menu slides as a
## whole: its lines sit in a VBoxContainer, which would put any line moved on its own straight back.
var _intro_slides: Dictionary[Control, Vector2] = {}
var _intro_tweens: Array[Tween] = []
## Goes up with each intro, so one that is still waiting for its frame knows it was replaced.
var _intro_run := 0
var _busy := false
var _queueing := false
var _cancelling_matchmaking := false
## "create", "join", "find_match" or "playtest" while a try started here is under way, so a failed join can reopen the code card.
var _last_action := ""
var _tutorial_open := false
var queue_panel: QueuePanel
var replay_tutorial_button: Button


func _ready() -> void:
	_rng.randomize()
	if OS.has_feature("web"):
		quit_button.free()
		quit_button = null
	queue_panel = get_node_or_null("%QueuePanel") as QueuePanel
	if queue_panel == null:
		queue_panel = QUEUE_PANEL_SCENE.instantiate() as QueuePanel
		queue_panel.visible = false
		queue_panel.position = Vector2(640.0, 356.0)
		_page.add_child(queue_panel)
	replay_tutorial_button = get_node_or_null("%ReplayTutorial") as Button
	if replay_tutorial_button != null:
		replay_tutorial_button.pressed.connect(func() -> void:
			if not _busy and not _tutorial_open:
				join_panel.close()
				tutorial_requested.emit())
	for item in _menu.get_children():
		_intro_fades.append(item)
	_intro_fades.append(_name_card)
	_intro_slides[_menu] = _menu.position
	_intro_slides[_name_card] = _name_card.position

	playtest_button.pressed.connect(request_playtest)
	create_button.pressed.connect(request_create)
	join_button.pressed.connect(func() -> void:
		if join_panel.visible:
			join_panel.close()
		else:
			join_panel.open())
	find_match_button.pressed.connect(request_find_match)
	settings_button.pressed.connect(_open_settings)
	game_rules_button.pressed.connect(_open_game_rules)
	if quit_button != null:
		quit_button.pressed.connect(get_tree().quit)
	join_panel.join_pressed.connect(request_join)
	join_panel.closed.connect(func() -> void:
		if is_visible_in_tree() and not _busy and not _window_open():
			join_button.grab_focus())
	queue_panel.cancel_pressed.connect(request_cancel_matchmaking)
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

	set_character(Profile.load_character(_rng, UiArt.picker_names()), false)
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


## Starts joining the playtest lobby with the current name and character (#417).
func request_playtest() -> void:
	if _busy:
		return
	name_field.commit()
	join_panel.close()
	_last_action = "playtest"
	playtest_requested.emit(name_field.current_name(), _character)


## Shows Join Playtest at the top of the menu and gives it the focus. Used when the game is opened from the
## playtest link.
func open_playtest() -> void:
	_menu.move_child(playtest_button, 0)
	playtest_button.show()
	# Hide Find Match on the dedicated playtest link so Join Playtest does not push Settings into the status banner below.
	find_match_button.hide()
	if is_visible_in_tree() and not _busy and not join_panel.visible and not _window_open():
		playtest_button.grab_focus()


## Starts joining the room with this invite code, with the current name and character.
func request_join(code: String) -> void:
	if _busy:
		return
	name_field.commit()
	_last_action = "join"
	join_requested.emit(code.to_upper(), name_field.current_name(), _character)


## Starts queueing for a matchmade game with the current name and character (#373).
func request_find_match() -> void:
	if _busy:
		return
	name_field.commit()
	join_panel.close()
	status_banner.clear()
	_last_action = "find_match"
	find_match_requested.emit(name_field.current_name(), _character)


## Cancels an active matchmaking queue search.
func request_cancel_matchmaking() -> void:
	if not _queueing or _cancelling_matchmaking:
		return
	_cancelling_matchmaking = true
	queue_panel.show_cancelling()
	cancel_matchmaking_requested.emit()


## Locks the screen and shows the queue card while connecting to matchmaking.
func show_matchmaking_connecting() -> void:
	_queueing = true
	_cancelling_matchmaking = false
	_set_controls_locked(true)
	join_panel.close()
	status_banner.clear()
	queue_panel.open_connecting()


## Updates the queue card with the latest validated `queue_status` from the server.
func update_queue_status(queue_status: Dictionary) -> void:
	if not _queueing:
		show_matchmaking_connecting()
	if _cancelling_matchmaking:
		return
	queue_panel.apply_queue_status(queue_status)


## Opens the invite code card, filled in with `code`. Used when the game is opened from an invite link.
func open_join(code := "") -> void:
	join_panel.open(code)


func current_character() -> String:
	return _character


## Shows this character and, unless `save` is false, saves it. It is sent with the next Create Room or
## Join Room.
func set_character(character: String, save := true) -> void:
	if character.is_empty() or not UiArt.picker_names().has(character):
		return
	_character = character
	if save:
		hero.set_character(character)
	else:
		hero.character = character
	_character_title.text = UiArt.class_title(character)
	if save:
		Profile.save_character(character)


## The next (1) or previous (-1) character in the list, the classes first (#378).
func step_character(step: int) -> void:
	var characters := UiArt.picker_names()
	if characters.is_empty():
		return
	set_character(characters[posmod(characters.find(_character) + step, characters.size())])


## While connecting, the buttons are locked and a Cancel button shows. Otherwise `message` says why the
## last try did not work, or is empty.
func set_connection_status(connecting: bool, message: String) -> void:
	var was_busy := _busy
	_queueing = false
	_cancelling_matchmaking = false
	queue_panel.close()
	_set_controls_locked(connecting)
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
		elif _last_action == "find_match" and find_match_button.visible and not find_match_button.disabled:
			find_match_button.grab_focus()
		else:
			_first_button().grab_focus()


func _set_controls_locked(locked: bool) -> void:
	_busy = locked
	_set_enabled(playtest_button, not locked)
	_set_enabled(create_button, not locked)
	_set_enabled(join_button, not locked)
	_set_enabled(find_match_button, not locked)
	_set_enabled(game_rules_button, not locked)
	if replay_tutorial_button != null:
		_set_enabled(replay_tutorial_button, not locked)
	for button in [previous_character_button, next_character_button, characters_button]:
		_set_enabled(button, not locked)
	hero.mouse_filter = MOUSE_FILTER_IGNORE if locked else MOUSE_FILTER_STOP
	name_field.set_editable(not locked)
	join_panel.set_busy(locked)


## Shows the screen again, for example after leaving a lobby or a match, with an optional message.
func show_with_status(message: String) -> void:
	set_connection_status(false, message)
	_last_action = ""
	show()


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _tutorial_open:
		return
	if event.is_action_pressed("ui_cancel"):
		if queue_panel.is_open():
			request_cancel_matchmaking()
			get_viewport().set_input_as_handled()
			return
		if join_panel.visible:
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
	elif queue_panel.is_open():
		queue_panel.focus_default()
	elif join_panel.visible:
		join_panel.focus_default()
	elif not _busy:
		_first_button().grab_focus()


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
	_queueing = false
	_cancelling_matchmaking = false
	join_panel.dismiss()
	queue_panel.dismiss()
	settings_panel.dismiss()
	game_rules_panel.dismiss()
	character_panel.dismiss()
	_page.focus_behavior_recursive = FOCUS_BEHAVIOR_INHERITED


## The menu line that Enter starts on: Join Playtest when it shows, otherwise Create Room.
func _first_button() -> Button:
	return playtest_button if playtest_button.visible else create_button


func _window_open() -> bool:
	return _tutorial_open or settings_panel.is_open() or character_panel.is_open() or game_rules_panel.is_open()


## Keeps the start screen's controls out of keyboard focus while the first-time tutorial overlay is open (#432).
func set_tutorial_open(open: bool) -> void:
	_tutorial_open = open
	if open:
		_page.focus_behavior_recursive = FOCUS_BEHAVIOR_DISABLED
		var focused := get_viewport().gui_get_focus_owner() if get_viewport() != null else null
		if focused != null and _page.is_ancestor_of(focused):
			focused.release_focus()
	else:
		_page.focus_behavior_recursive = FOCUS_BEHAVIOR_INHERITED
		if is_visible_in_tree() and not _busy and not join_panel.visible and not _window_open():
			_first_button().grab_focus()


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
	if is_visible_in_tree():
		if _queueing and queue_panel.is_open():
			queue_panel.focus_default()
		elif not _busy:
			button.grab_focus()


## A locked button also gives up the keyboard focus, so it no longer looks chosen.
func _set_enabled(button: Button, enabled: bool) -> void:
	if button is MenuItem:
		(button as MenuItem).set_disabled_with_focus(not enabled)
		return
	button.disabled = not enabled
	if not enabled and button.has_focus():
		button.release_focus()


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
		_first_button().grab_focus()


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
