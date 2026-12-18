## Checks the start screen: random and saved names and characters, Create Room, Join Room and Find Match
## requests, the invite code card, the matchmaking queue card, the character list, the locked state while
## connecting or queueing, error messages, Settings with the volume, M to mute, the How to Play guide,
## and Join Playtest for the playtest link (#417). It needs no server, and keeps its profile in its own file.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_start.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const START_SCENE := preload("res://screens/start/matchmaking_start.tscn")
const Profile = preload("res://screens/start/profile.gd")
const UiArt = preload("res://screens/ui/ui_art.gd")
const MapView = preload("res://match/map/map.gd")
const ConnectionScript = preload("res://network/connection.gd")

const TEST_PROFILE := "user://check_start_profile.cfg"

var _checks := 0
var _failures := 0


func _initialize() -> void:
	Profile.path = TEST_PROFILE
	DirAccess.remove_absolute(TEST_PROFILE)
	_check_names()
	_check_saved_name()
	_check_saved_character()
	await _check_screen()
	_check_playtest_query()
	await _check_playtest()
	DirAccess.remove_absolute(TEST_PROFILE)
	if _failures == 0:
		print("All %d start screen checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_names() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 778
	var shape := RegEx.create_from_string("^[A-Z][a-z]+[A-Z][a-z]+[0-9]{2}$")
	var all_good := true
	for i in 500:
		var display_name := Profile.random_name(rng)
		if not Profile.is_valid(display_name) or shape.search(display_name) == null:
			all_good = false
			print("  bad random name: %s" % display_name)
	_check(all_good, "names: random names are valid, like BraveOtter42")
	_check(not Profile.is_valid(""), "names: empty is not valid")
	_check(not Profile.is_valid("   "), "names: spaces only is not valid")
	_check(Profile.is_valid(" Harry "), "names: spaces around a name are fine")
	_check(Profile.is_valid("x".repeat(24)) and not Profile.is_valid("x".repeat(25)), "names: at most 24 characters")
	_check(not Profile.is_valid("a\tb"), "names: no control characters")
	_check(Profile.clean("a\tb\nc") == "abc", "names: pasted control characters are dropped")


func _check_saved_name() -> void:
	var rng := RandomNumberGenerator.new()
	var first := Profile.load_name(rng)
	_check(Profile.is_valid(first), "profile: the first visit gets a random name")
	_check(Profile.load_name(rng) == first, "profile: the random name is kept for the next visit")
	Profile.save_name("Harry")
	_check(Profile.load_name(rng) == "Harry", "profile: a chosen name is kept")


func _check_saved_character() -> void:
	var rng := RandomNumberGenerator.new()
	var characters := UiArt.picker_names()
	_check(UiArt.class_names() == UiArt.CLASS_NAMES, "classes: the build has a sheet for each of the five classes")
	_check(characters.slice(0, UiArt.CLASS_NAMES.size()) == UiArt.CLASS_NAMES and characters.has("knight")
		and characters.size() == UiArt.character_names().size(), "classes: the picker lists the classes first, then every character")
	var server_names: Variant = JSON.parse_string(FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../server/src/characters.json").simplify_path()))
	var sorted_server: Array = (server_names as Array).duplicate() if server_names is Array else []
	sorted_server.sort()
	_check(sorted_server == Array(UiArt.character_names()) and JSON.stringify(Array(server_names).slice(0, 5)) == JSON.stringify(UiArt.CLASS_NAMES),
		"classes: the client's characters are the names the server accepts, classes first (server/src/characters.json)")
	_check(UiArt.class_title("hothead") == "Hothead: Self-destruct", "classes: the title shows the name and skill")
	var first := Profile.load_character(rng, characters)
	_check(characters.has(first), "profile: the first visit gets a random character")
	_check(Profile.load_character(rng, characters) == first, "profile: the random character is kept for the next visit")
	Profile.save_character("ninja_blue_2")
	_check(Profile.load_character(rng, characters) == "ninja_blue_2", "profile: a character without a skill can still be picked")
	Profile.save_character("no_such_character")
	_check(characters.has(Profile.load_character(rng, characters)), "profile: an unknown saved character is replaced")
	Profile.save_character("pot")
	_check(Profile.load_character(rng, characters) == "pot", "profile: a chosen character is kept")
	_check(UiArt.character_title("ninja_blue_2") == "Ninja Blue 2", "characters: names read like titles")


func _check_screen() -> void:
	var tag := "screen"
	Profile.save_name("Harry")
	Profile.save_character("pot")
	var screen: StartScreen = START_SCENE.instantiate()
	_check(screen.get_node("%CreateRoom").get("caption") == "Host up to 99 players in 33 squads",
		"screen: the scene itself shows the current room capacity before scripts run")
	var raw_find_match: Button = screen.get_node("%FindMatch")
	_check(not raw_find_match.disabled and raw_find_match.focus_mode == Control.FOCUS_ALL
		and raw_find_match.get("badge") == "" and raw_find_match.tooltip_text == "",
		"screen: Find Match is unlocked in the scene itself before scripts run")
	root.add_child(screen)
	await process_frame
	await process_frame

	var created: Array = []
	var joined: Array = []
	var matchmade: Array = []
	var cancelled := [0]
	var matchmaking_cancelled := [0]
	screen.create_requested.connect(func(display_name: String, character: String) -> void:
		created.append([display_name, character]))
	screen.join_requested.connect(func(code: String, display_name: String, character: String) -> void:
		joined.append([code, display_name, character]))
	screen.find_match_requested.connect(func(display_name: String, character: String) -> void:
		matchmade.append([display_name, character]))
	screen.cancel_requested.connect(func() -> void: cancelled[0] += 1)
	screen.cancel_matchmaking_requested.connect(func() -> void: matchmaking_cancelled[0] += 1)

	var field := screen.name_field
	_check(field.current_name() == "Harry" and field.edit.text == "Harry", "%s: shows the saved name" % tag)
	field.edit.text = "  Boni  "
	field.commit()
	_check(field.current_name() == "Boni" and Profile.load_name(RandomNumberGenerator.new()) == "Boni",
		"%s: an edited name is trimmed and saved" % tag)
	field.edit.text = "   "
	field.commit()
	_check(field.current_name() == "Boni" and field.edit.text == "Boni", "%s: an empty name goes back to the last one" % tag)
	field.dice.pressed.emit()
	_check(field.current_name() != "Boni" and Profile.is_valid(field.current_name()), "%s: the dice picks a new name" % tag)
	field.edit.text = "Gabi"
	field.commit()

	_check(not screen.find_match_button.disabled, "%s: Find Match is unlocked" % tag)
	_check(screen.quit_button != null and screen.quit_button.visible, "%s: Quit shows outside the web build" % tag)

	_check(screen.current_character() == "pot" and screen.hero.character == "pot", "%s: shows the saved character" % tag)
	var characters := UiArt.picker_names()
	var pot := characters.find("pot")
	screen.next_character_button.pressed.emit()
	var next := characters[(pot + 1) % characters.size()]
	_check(screen.current_character() == next and screen.hero.character == next, "%s: the right arrow shows the next character" % tag)
	_check(Profile.load_character(RandomNumberGenerator.new(), characters) == next, "%s: a changed character is saved" % tag)
	screen.previous_character_button.pressed.emit()
	screen.previous_character_button.pressed.emit()
	var previous := characters[posmod(pot - 1, characters.size())]
	_check(screen.current_character() == previous, "%s: the left arrow goes back" % tag)
	screen.characters_button.pressed.emit()
	_check(screen.character_panel.visible, "%s: the list button opens all characters" % tag)
	_check(screen.character_panel.cell_for(previous) != null and screen.character_panel.selected == previous,
		"%s: the list marks the current character" % tag)
	screen.character_panel.cell_for("pot").pressed.emit()
	await create_timer(0.3).timeout
	_check(screen.current_character() == "pot" and not screen.character_panel.visible, "%s: picking from the list changes and closes" % tag)
	screen.character_panel.open(screen.current_character())
	screen.character_panel.dice_button.pressed.emit()
	await create_timer(0.3).timeout
	_check(screen.current_character() != "pot" and characters.has(screen.current_character()), "%s: the list's dice picks another" % tag)
	screen.set_character("pot")

	screen.create_button.pressed.emit()
	_check(created == [["Gabi", "pot"]], "%s: Create Room asks for a room with the name and character" % tag)

	screen.join_button.pressed.emit()
	_check(screen.join_panel.visible, "%s: Join Room opens the invite code card" % tag)
	screen.join_panel.code_input.set_code("ab1")
	screen.join_panel.join_button.pressed.emit()
	_check(joined.is_empty() and not screen.join_panel._error.text.is_empty(), "%s: a short code shows an error" % tag)
	var code_edit := screen.join_panel.code_input.edit
	code_edit.clear()
	# A paste goes in at the caret in one go; nothing may cut it before the spaces and dash are dropped.
	code_edit.insert_text_at_caret(" ab-12cd9x ")
	code_edit.text_changed.emit(code_edit.text)
	_check(screen.join_panel.code_input.code() == "AB12CD", "%s: a pasted code is cleaned up, uppercase and six long" % tag)
	_check(code_edit.caret_column == 6, "%s: the caret ends after the code" % tag)
	screen.join_panel.join_button.pressed.emit()
	_check(joined == [["AB12CD", "Gabi", "pot"]], "%s: Join asks for the room with the code, name and character" % tag)

	screen.set_connection_status(true, "Connecting…")
	_check(screen.create_button.disabled and screen.join_button.disabled and screen.find_match_button.disabled,
		"%s: buttons lock while connecting" % tag)
	_check(not field.edit.editable, "%s: the name locks while connecting" % tag)
	_check(screen.next_character_button.disabled, "%s: the character locks while connecting" % tag)
	_check(screen.status_banner.visible and screen.status_banner.cancel_button.visible, "%s: Cancel shows while connecting" % tag)
	screen.status_banner.cancel_button.pressed.emit()
	_check(cancelled[0] == 1, "%s: Cancel asks to stop" % tag)
	screen.create_button.pressed.emit()
	_check(created.size() == 1, "%s: no second request while connecting" % tag)

	screen.show_with_status("Invite code not found. Check it and try again.")
	_check(not screen.create_button.disabled and field.edit.editable, "%s: buttons unlock afterwards" % tag)
	_check(screen.join_panel.visible and screen.join_panel._error.text.begins_with("Invite code not found"),
		"%s: a failed join shows its error on the code card" % tag)
	_check(not screen.status_banner.visible, "%s: no banner for a failed join" % tag)

	screen.join_panel.close()
	await create_timer(0.3).timeout
	screen.create_button.pressed.emit()
	screen.show_with_status("Could not enter the lobby. Try again.")
	_check(screen.status_banner.visible and screen.status_banner.label.text == "Could not enter the lobby. Try again.",
		"%s: a failed create shows its error in the banner" % tag)
	_check(not screen.join_panel.visible, "%s: a failed create leaves the code card shut" % tag)
	screen.show_with_status("")
	_check(not screen.status_banner.visible, "%s: an empty message clears the banner" % tag)

	screen.open_join("xyz789")
	_check(screen.join_panel.visible and screen.join_panel.code_input.code() == "XYZ789", "%s: an invite link fills in the code" % tag)
	screen.join_panel.close()

	screen.settings_button.pressed.emit()
	_check(screen.settings_panel.visible, "%s: Settings opens" % tag)
	_check(screen.create_button.get_focus_mode_with_override() == Control.FOCUS_NONE
		and field.edit.get_focus_mode_with_override() == Control.FOCUS_NONE,
		"%s: the menu cannot take the keyboard focus behind Settings" % tag)
	screen.settings_panel.close_button.pressed.emit()
	await create_timer(0.3).timeout
	_check(not screen.settings_panel.visible, "%s: Settings closes" % tag)
	_check(screen.create_button.get_focus_mode_with_override() != Control.FOCUS_NONE, "%s: the menu takes the focus again" % tag)
	screen.characters_button.pressed.emit()
	_check(screen.join_button.get_focus_mode_with_override() == Control.FOCUS_NONE,
		"%s: the menu cannot take the keyboard focus behind the character list" % tag)
	screen.character_panel.close_button.pressed.emit()
	await create_timer(0.3).timeout

	screen.join_button.pressed.emit()
	screen.create_button.pressed.emit()
	await create_timer(0.3).timeout
	_check(not screen.join_panel.visible, "%s: Create Room shuts the code card" % tag)
	screen.show_with_status("")

	screen.join_button.pressed.emit()
	screen.join_panel.code_input.set_code("abc123")
	screen.join_panel.join_button.pressed.emit()
	screen.set_connection_status(true, "Connecting…")
	screen.status_banner.cancel_button.pressed.emit()
	screen.set_connection_status(false, "")
	_check(screen.join_panel.visible and screen.join_panel.join_button.has_focus(), "%s: after Cancel the code card keeps the focus" % tag)

	# The join worked: the lobby replaces the screen. Settings was left open on the way.
	screen.set_connection_status(true, "Connecting…")
	screen.settings_panel.open()
	screen.hide()
	_check(not screen.join_panel.visible and not screen.settings_panel.visible, "%s: hiding the screen shuts the card and windows" % tag)
	_check(not screen.can_process(), "%s: nothing on the screen runs while it is hidden" % tag)
	screen.show_with_status("Connection lost during the match.")
	_check(screen.can_process(), "%s: the screen runs again when shown" % tag)
	_check(screen.status_banner.visible and screen.status_banner.label.text == "Connection lost during the match.",
		"%s: an error after a joined room shows in the banner" % tag)
	_check(not screen.join_panel.visible, "%s: an error after a joined room does not open the code card" % tag)
	_check(screen.create_button.get_focus_mode_with_override() != Control.FOCUS_NONE, "%s: the menu can take the focus after coming back" % tag)
	screen.request_join("ABC123")
	screen.hide()
	screen.show_with_status("")
	_check(not screen.join_panel.visible and not screen.status_banner.visible, "%s: leaving a room comes back to a clean screen" % tag)

	await _check_find_match(screen, tag, matchmade, matchmaking_cancelled)
	await _check_keys(screen, tag)
	await _check_settings(screen, tag)
	await _check_game_rules(screen, tag)
	await _check_join_card_keys(screen, tag)
	await _check_window_fade(screen, tag)
	await _check_intro(screen, tag)
	screen.queue_free()
	await process_frame
	_check_background_without_width()


## Which page queries count as the fixed playtest link, `?room=playtest` (#417).
func _check_playtest_query() -> void:
	for query: String in ["?room=playtest", "room=playtest", "?x=1&room=playtest", "?room=Playtest", "?room=%20playtest+"]:
		_check(ConnectionScript.is_playtest_query(query), "playtest link: %s opens the playtest" % query)
	for query: String in ["", "?invite=ABC123", "?room=", "?room=other", "?rooms=playtest", "?room=playtests"]:
		_check(not ConnectionScript.is_playtest_query(query), "playtest link: %s does not" % query)


## Opened with the playtest link, the menu starts with Join Playtest, which asks for the playtest lobby with the
## name and character. Without the link it stays hidden.
func _check_playtest() -> void:
	var tag := "playtest"
	Profile.save_name("Tess")
	Profile.save_character("pot")
	var screen: StartScreen = START_SCENE.instantiate()
	root.add_child(screen)
	await process_frame
	await process_frame
	var requested: Array = []
	var created: Array = []
	screen.playtest_requested.connect(func(display_name: String, character: String) -> void:
		requested.append([display_name, character]))
	screen.create_requested.connect(func(display_name: String, character: String) -> void:
		created.append([display_name, character]))

	_check(not screen.playtest_button.visible, "%s: Join Playtest is hidden without the link" % tag)
	_check(screen.create_button.has_focus(), "%s: without the link Create Room has the focus" % tag)
	screen.open_playtest()
	_check(screen.playtest_button.visible, "%s: the link shows Join Playtest" % tag)
	_check(screen.playtest_button.get_index() == 0, "%s: Join Playtest is the first menu line" % tag)
	_check(screen.playtest_button.has_focus(), "%s: Join Playtest takes the focus" % tag)
	_check(screen.create_button.visible and screen.join_button.visible, "%s: Create Room and Join Room stay" % tag)
	var lines := screen.get_node("%Menu").get_children().filter(func(item: Control) -> bool: return item.visible)
	_check(lines.size() == 6 and not screen.find_match_button.visible,
		"%s: a desktop build keeps six menu lines by dropping the locked Find Match" % tag)
	await process_frame
	var menu: Rect2 = screen.get_node("%Menu").get_global_rect()
	_check(menu.end.y <= 944.0, "%s: the menu stays clear of the status strip (ends at %d)" % [tag, menu.end.y])

	screen.playtest_button.pressed.emit()
	_check(requested == [["Tess", "pot"]], "%s: Join Playtest asks for the playtest with the name and character" % tag)
	_check(created.is_empty(), "%s: Join Playtest does not create a room" % tag)

	screen.set_connection_status(true, "Connecting…")
	_check(screen.playtest_button.disabled, "%s: Join Playtest locks while connecting" % tag)
	screen.playtest_button.pressed.emit()
	_check(requested.size() == 1, "%s: no second request while connecting" % tag)
	screen.show_with_status("The playtest match has already started. Try again when it ends.")
	_check(not screen.playtest_button.disabled, "%s: Join Playtest unlocks afterwards" % tag)
	_check(screen.status_banner.visible and screen.status_banner.label.text.begins_with("The playtest match"),
		"%s: a refusal shows in the banner" % tag)
	_check(not screen.join_panel.visible, "%s: a refusal does not open the code card" % tag)
	_check(screen.playtest_button.has_focus(), "%s: Join Playtest has the focus again" % tag)

	screen.hide()
	screen.show_with_status("")
	await process_frame
	await process_frame
	_check(screen.playtest_button.visible and screen.playtest_button.has_focus(),
		"%s: coming back from a lobby keeps Join Playtest first" % tag)
	screen.create_button.pressed.emit()
	_check(created == [["Tess", "pot"]], "%s: Create Room still works on a playtest page" % tag)
	screen.queue_free()
	await process_frame

	# On the web build there is no Quit button; hiding the locked Find Match keeps five lines so a two-line status
	# banner never overlaps Settings or its caption.
	var web_screen: StartScreen = START_SCENE.instantiate()
	root.add_child(web_screen)
	await process_frame
	if web_screen.quit_button != null:
		web_screen.quit_button.hide()
		web_screen.quit_button = null
	web_screen.open_playtest()
	web_screen.show_with_status("The playtest match has already started. Try again when it ends.")
	await process_frame
	await process_frame
	var web_lines: Array = web_screen.get_node("%Menu").get_children().filter(func(item: Control) -> bool: return item.visible)
	_check(web_lines.size() == 5 and not web_screen.find_match_button.visible,
		"%s: a web build keeps five menu lines by dropping the locked Find Match" % tag)
	var last_item: Control = web_lines[-1]
	var banner_top: float = web_screen.status_banner.get_global_rect().position.y
	_check(last_item.get_global_rect().end.y <= banner_top,
		"%s: menu clears a two-line status banner (last ends at %d, banner starts at %d)" % [
			tag, last_item.get_global_rect().end.y, banner_top])
	web_screen.queue_free()
	await process_frame


## The keys stay inside the invite code card, so they never reach the name field.
func _check_join_card_keys(screen: StartScreen, tag: String) -> void:
	var name_before := screen.name_field.current_name()
	screen.open_join("ABC123")
	_check(screen.join_panel.join_button.has_focus(), "%s: a full code puts the focus on Join" % tag)
	for key in [KEY_D, KEY_RIGHT, KEY_S, KEY_DOWN, KEY_A, KEY_LEFT]:
		_press(key)
	_check(screen.join_panel.join_button.has_focus(), "%s: the keys stay on Join" % tag)
	_press(KEY_W)
	_check(screen.join_panel.code_input.edit.has_focus(), "%s: W goes from Join up to the code" % tag)
	_press(KEY_UP)
	_check(screen.join_panel.code_input.edit.has_focus(), "%s: up stays in the code" % tag)
	_check(screen.name_field.current_name() == name_before and not screen.name_field.edit.has_focus(),
		"%s: the name is never reached from the card" % tag)
	screen.join_panel.close()
	await create_timer(0.3).timeout


## A window that is fading out takes no second close and no second pick.
func _check_window_fade(screen: StartScreen, tag: String) -> void:
	var closes := [0]
	var count := func() -> void: closes[0] += 1
	screen.settings_panel.closed.connect(count)
	screen.settings_button.pressed.emit()
	screen.settings_panel.close()
	_check(not screen.settings_panel.is_open() and screen.settings_panel.visible, "%s: Settings is not open while it fades" % tag)
	screen.settings_panel.close()
	_press(KEY_ESCAPE)
	await create_timer(0.3).timeout
	_check(closes[0] == 1 and not screen.settings_panel.visible, "%s: Settings closes once" % tag)
	screen.settings_panel.closed.disconnect(count)

	var characters := UiArt.picker_names()
	var picks: Array[String] = []
	var note := func(character: String) -> void: picks.append(character)
	screen.character_panel.picked.connect(note)
	screen.set_character("pot")
	screen.characters_button.pressed.emit()
	var first := characters[(characters.find("pot") + 1) % characters.size()]
	var second := characters[(characters.find("pot") + 2) % characters.size()]
	screen.character_panel.cell_for(first).pressed.emit()
	screen.character_panel.cell_for(second).pressed.emit()
	await create_timer(0.3).timeout
	_check(picks == [first] and screen.current_character() == first, "%s: a click during the fade picks nothing" % tag)
	screen.character_panel.picked.disconnect(note)
	screen.set_character("pot")


## Hiding the screen in the middle of its intro leaves nothing half faded or moved.
func _check_intro(screen: StartScreen, tag: String) -> void:
	var menu: Control = screen.create_button.get_parent()
	var rest := menu.position
	screen.hide()
	screen.show()
	await process_frame
	screen.hide()
	await create_timer(0.2).timeout
	_check(screen.create_button.modulate.a == 1.0 and menu.position == rest, "%s: hiding mid-intro leaves the menu in place" % tag)
	screen.show()
	await create_timer(1.2).timeout
	_check(menu.position == rest and screen.create_button.position.x == 0.0 and screen.create_button.modulate.a == 1.0,
		"%s: after the intro the menu rests where it belongs" % tag)


## Before its first layout the background has no width; the clouds must not move to NaN.
func _check_background_without_width() -> void:
	var background := StartScreen.IslandBackground.new()
	root.add_child(background)
	background.size = Vector2.ZERO
	background._process(0.0)
	background._process(0.016)
	var finite := true
	for cloud: Dictionary in background._clouds:
		finite = finite and is_finite(cloud.x)
	_check(finite, "background: clouds stay put while the screen has no width")
	background.queue_free()


## Find Match queues with the current name and character, shows live queue status, traps keyboard
## focus on Cancel, handles Cancel and Esc, and returns cleanly on cancel, error or lobby transition.
func _check_find_match(screen: StartScreen, tag: String, matchmade: Array, matchmaking_cancelled: Array) -> void:
	screen.join_button.pressed.emit()
	_check(screen.join_panel.visible, "%s: Join card opens before Find Match" % tag)
	screen.find_match_button.pressed.emit()
	await create_timer(0.25).timeout
	_check(matchmade == [["Gabi", "pot"]], "%s: Find Match sends name and character" % tag)
	_check(not screen.join_panel.visible, "%s: Find Match shuts the code card" % tag)

	screen.show_matchmaking_connecting()
	_check(screen.queue_panel.is_open() and screen.queue_panel.cancel_button.has_focus(),
		"%s: queueing opens the queue card and focuses Cancel" % tag)
	_check(screen.create_button.disabled and screen.join_button.disabled and screen.find_match_button.disabled
		and not screen.name_field.edit.editable and screen.next_character_button.disabled,
		"%s: menu, name and character lock while queueing" % tag)
	_check(not screen.status_banner.visible, "%s: queue card replaces the status strip" % tag)
	screen.find_match_button.pressed.emit()
	_check(matchmade.size() == 1, "%s: no second Find Match while queueing" % tag)

	var name_before := screen.name_field.current_name()
	for key in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT]:
		_press(key)
	_check(screen.queue_panel.cancel_button.has_focus() and screen.name_field.current_name() == name_before,
		"%s: movement keys stay on Cancel in the queue card" % tag)

	screen.update_queue_status({"queuedCount": 4, "targetCount": 99, "remainingMs": 12001, "maxWaitMs": 15000})
	_check(screen.queue_panel.players_value.text == "4 / 99" and screen.queue_panel.wait_value.text == "13s"
		and screen.queue_panel.state_label.text == "Searching for players…",
		"%s: queue status shows player count and rounded-up seconds" % tag)
	screen.update_queue_status({"queuedCount": 12, "targetCount": 99, "remainingMs": 0, "maxWaitMs": 15000})
	_check(screen.queue_panel.players_value.text == "12 / 99" and screen.queue_panel.wait_value.text == "0s"
		and screen.queue_panel.state_label.text == "Match starting soon…",
		"%s: queue status at 0 ms says the match is starting soon" % tag)

	screen.queue_panel.cancel_button.pressed.emit()
	screen.queue_panel.cancel_button.pressed.emit()
	_check(matchmaking_cancelled[0] == 1 and screen.queue_panel.cancel_button.disabled
		and screen.queue_panel.state_label.text == "Cancelling…",
		"%s: Cancel requests cancel_matchmaking once and locks the button" % tag)
	screen.update_queue_status({"queuedCount": 15, "targetCount": 99, "remainingMs": 5000, "maxWaitMs": 15000})
	_check(screen.queue_panel.state_label.text == "Cancelling…",
		"%s: late queue updates do not overwrite Cancelling" % tag)

	screen.show_with_status("")
	await create_timer(0.25).timeout
	_check(not screen.queue_panel.visible and not screen.create_button.disabled
		and not screen.join_button.disabled and not screen.find_match_button.disabled
		and screen.find_match_button.has_focus(),
		"%s: returning from cancelled matchmaking unlocks the menu and focuses Find Match" % tag)

	screen.find_match_button.pressed.emit()
	screen.show_matchmaking_connecting()
	_press(KEY_ESCAPE)
	_press(KEY_ESCAPE)
	_check(matchmaking_cancelled[0] == 2, "%s: Esc cancels matchmaking once" % tag)
	screen.show_with_status("Connection lost while finding a match. Try again.")
	await create_timer(0.25).timeout
	_check(not screen.queue_panel.visible and screen.status_banner.visible
		and screen.status_banner.label.text == "Connection lost while finding a match. Try again."
		and not screen.create_button.disabled and not screen.join_button.disabled,
		"%s: a matchmaking error closes the queue card, shows the banner and leaves room actions usable" % tag)
	screen.show_with_status("")

	screen.find_match_button.pressed.emit()
	screen.show_matchmaking_connecting()
	screen.hide()
	_check(not screen.queue_panel.visible, "%s: entering the lobby dismisses the queue card" % tag)
	screen.show_with_status("")


## W A S D move the focus like the arrow keys, and stay letters in a text field.
func _check_keys(screen: StartScreen, tag: String) -> void:
	screen.create_button.grab_focus()
	_press(KEY_S)
	_check(screen.join_button.has_focus(), "%s: S moves down the menu" % tag)
	_press(KEY_S)
	_check(screen.find_match_button.has_focus(), "%s: S moves down to Find Match" % tag)
	_press(KEY_S)
	_check(screen.game_rules_button.has_focus(), "%s: S moves from Find Match to How to Play" % tag)
	_press(KEY_W)
	_check(screen.find_match_button.has_focus(), "%s: W moves up to Find Match" % tag)
	_press(KEY_W)
	_check(screen.join_button.has_focus(), "%s: W moves up to Join Room" % tag)
	_press(KEY_DOWN)
	_check(screen.find_match_button.has_focus(), "%s: down reaches Find Match" % tag)
	_press(KEY_DOWN)
	_check(screen.game_rules_button.has_focus(), "%s: down reaches How to Play" % tag)
	_press(KEY_DOWN)
	_check(screen.settings_button.has_focus(), "%s: the arrow keys still work" % tag)
	var name_before := screen.name_field.current_name()
	_press(KEY_D)
	_press(KEY_RIGHT)
	_press(KEY_A)
	_press(KEY_W)
	_press(KEY_W)
	_press(KEY_W)
	_check(screen.join_button.has_focus() and screen.name_field.current_name() == name_before,
		"%s: A and D stay in the menu and never reach the name" % tag)

	var field := screen.name_field.edit
	field.grab_focus()
	# The name field selects everything when it takes the focus; type after the name instead.
	field.deselect()
	field.caret_column = field.text.length()
	var before := field.text
	_press(KEY_W)
	_check(field.has_focus() and field.text == before + "w", "%s: W is a letter in the name field" % tag)
	field.text = before
	field.release_focus()

	_press(KEY_S)
	_check(screen.create_button.has_focus(), "%s: with nothing chosen, a key starts at Create Room" % tag)

	screen.characters_button.pressed.emit()
	var characters := UiArt.picker_names()
	var current := characters.find(screen.current_character())
	_press(KEY_D)
	_check(screen.character_panel.cell_for(characters[current + 1]).has_focus(), "%s: D moves right in the character list" % tag)
	_press(KEY_S)
	_check(not screen.create_button.has_focus(), "%s: the keys stay inside the character list" % tag)
	screen.character_panel.close_button.pressed.emit()
	await create_timer(0.3).timeout


## Settings opens on Sound, whose volume control changes SoundEffects; Controls shows its own page. M mutes and
## unmutes on the screen, but is a letter in the name field.
func _check_settings(screen: StartScreen, tag: String) -> void:
	var sound: Node = root.get_node("SoundEffects")
	var settings := screen.settings_panel
	var volume := settings.volume_control
	var sound_page: Control = settings.get_node("%SoundPage")
	var controls_page: Control = settings.get_node("%ControlsPage")
	sound.set_muted(false)
	sound.set_volume(1.0)
	screen.settings_button.pressed.emit()
	await process_frame
	_check(settings.sound_tab.button_pressed and sound_page.visible and not controls_page.visible,
		"%s: Settings opens on Sound" % tag)
	_check(is_equal_approx(volume.slider.value, 1.0) and volume._value_label.text == "100%"
		and volume.mute_button.icon_name == "speaker", "%s: the slider shows the volume" % tag)
	volume.slider.value = 0.4
	_check(is_equal_approx(sound.get_volume(), 0.4) and volume._value_label.text == "40%"
		and volume.mute_button.icon_name == "speaker_low", "%s: the slider sets the volume" % tag)
	volume.mute_button.pressed.emit()
	_check(sound.is_muted() and volume.mute_button.icon_name == "speaker_off" and volume._value_label.text == "Muted",
		"%s: the speaker button mutes" % tag)
	volume.slider.value = 0.6
	_check(not sound.is_muted() and is_equal_approx(sound.get_volume(), 0.6),
		"%s: turning the volume up from muted unmutes" % tag)
	volume.slider.grab_focus()
	_press(KEY_D)
	_check(volume.slider.has_focus() and is_equal_approx(sound.get_volume(), 0.65), "%s: D turns the volume up" % tag)
	_press(KEY_LEFT)
	_press(KEY_A)
	_check(volume.slider.has_focus() and is_equal_approx(sound.get_volume(), 0.55),
		"%s: left and A turn the volume down" % tag)
	sound.set_volume(0.3)
	_check(is_equal_approx(volume.slider.value, 0.3), "%s: the slider follows the volume set elsewhere" % tag)

	settings.sound_tab.grab_focus()
	var tab := settings.sound_tab
	_check(tab.get_theme_stylebox("pressed") == tab.get_theme_stylebox("hover_pressed"),
		"%s: the chosen tab shows when it has the keyboard focus" % tag)
	settings.controls_tab.button_pressed = true
	_check(controls_page.visible and not sound_page.visible and not settings.sound_tab.button_pressed,
		"%s: Controls shows its own page" % tag)
	settings.controls_tab.grab_focus()
	_check(tab.get_theme_stylebox("pressed") != tab.get_theme_stylebox("hover_pressed"),
		"%s: the tab looks as before once the focus leaves" % tag)
	_press(KEY_ESCAPE)
	await create_timer(0.3).timeout
	_check(not settings.visible and screen.settings_button.has_focus(), "%s: Esc shuts Settings" % tag)
	screen.settings_button.pressed.emit()
	_check(sound_page.visible and settings.sound_tab.button_pressed, "%s: Settings opens on Sound again" % tag)
	settings.close_button.pressed.emit()
	await create_timer(0.3).timeout

	_press(KEY_M)
	_check(sound.is_muted(), "%s: M mutes" % tag)
	_press(KEY_M)
	_check(not sound.is_muted(), "%s: M unmutes" % tag)
	var field := screen.name_field.edit
	var before := field.text
	field.grab_focus()
	field.deselect()
	field.caret_column = before.length()
	_press(KEY_M)
	_check(not sound.is_muted() and field.text == before + "m", "%s: M is a letter in the name field" % tag)
	field.text = before
	field.release_focus()
	sound.set_volume(1.0)


func _check_game_rules(screen: StartScreen, tag: String) -> void:
	var guide := screen.game_rules_panel
	screen.game_rules_button.grab_focus()
	_press(KEY_ENTER)
	await create_timer(0.3).timeout
	_check(guide.is_open() and guide.close_button.has_focus(), "%s: How to Play opens and focuses Close" % tag)
	_check(screen.create_button.get_focus_mode_with_override() == Control.FOCUS_NONE,
		"%s: the main menu cannot take focus behind the guide" % tag)
	var controls := guide.find_child("Controls", true, false) as Container
	var tips := guide.find_child("Tips", true, false) as Container
	_check(controls.get_child_count() == 3 and tips.get_child_count() == 4, "%s: controls and all four tips open together" % tag)
	_check(guide.find_children("*", "ScrollContainer", true, false).is_empty()
		and root.get_visible_rect().encloses(guide.card.get_global_rect()), "%s: the whole quick guide fits on one screen" % tag)
	_press(KEY_D)
	_press(KEY_S)
	_check(guide.close_button.has_focus(), "%s: movement keys keep focus inside the guide" % tag)
	var items := guide.find_child("ItemsPage", true, false) as Control
	_check(not items.visible, "%s: the item page stays hidden on opening" % tag)

	_press(KEY_LEFT)
	_check(guide.page_button.has_focus(), "%s: the Items button is reachable from Close by keyboard" % tag)
	_press(KEY_ENTER)
	await process_frame
	var list := guide.find_child("ItemButtons", true, false) as GridContainer
	var demo := guide.find_child("ItemDemo", true, false)
	var item_codes := ""
	for button: Button in list.get_children():
		item_codes += String(button.get_meta(&"item"))
	_check(items.visible and not tips.is_visible_in_tree() and item_codes == MapView.POWER_UP_TILES,
		"%s: every power-up has an item guide entry" % tag)
	_check(root.get_visible_rect().encloses(guide.card.get_global_rect()),
		"%s: the item guide also fits on one screen" % tag)
	_check(demo.item_code == "b" and demo.is_processing(), "%s: the Bomb preview plays first" % tag)
	await create_timer(0.1).timeout
	_check(demo._elapsed > 0.0, "%s: the visible item preview animates" % tag)
	var initial_items_height: float = guide.card.size.y
	var description: Label = guide.get_node("%ItemDescription")
	for name: String in ["Remote", "ThrowGlove", "BombPass", "FastFuse", "MischiefSkull"]:
		var button: Button = list.get_node(name)
		button.grab_focus()
		_press(KEY_ENTER)
		_check(button.button_pressed and demo.item_code == button.get_meta(&"item")
			and description.text == button.get_meta(&"description") and not description.text.is_empty(),
			"%s: selecting %s shows its description and demo" % [tag, button.text])
	await process_frame
	_check(root.get_visible_rect().encloses(guide.card.get_global_rect())
		and is_equal_approx(guide.card.size.y, initial_items_height),
		"%s: the item guide keeps its size with the longest description" % tag)
	_press(KEY_ESCAPE)
	_check(not items.visible and not demo.is_processing() and guide.is_open() and guide.page_button.has_focus(),
		"%s: Esc returns from Items and suspends the animation" % tag)
	_press(KEY_ESCAPE)
	await create_timer(0.3).timeout
	_check(not guide.visible and screen.game_rules_button.has_focus(), "%s: Esc closes the guide and restores focus" % tag)
	screen.game_rules_button.pressed.emit()
	_check(not items.visible and guide.close_button.has_focus(), "%s: reopening returns to the quick guide" % tag)
	screen.hide()
	_check(not guide.visible, "%s: leaving the start screen dismisses the guide" % tag)
	screen.show()


func _press(keycode: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = keycode
		event.physical_keycode = keycode
		event.pressed = pressed
		if keycode >= KEY_A and keycode <= KEY_Z:
			event.unicode = String.chr(keycode).to_lower().unicode_at(0)
		root.push_input(event)


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		print("FAIL: %s" % label)
