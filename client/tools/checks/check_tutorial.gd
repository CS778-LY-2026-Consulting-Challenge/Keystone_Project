## Checks the first-time interactive tutorial (#432): profile persistence, first-visit gating for normal,
## playtest (?room=playtest) and invite (?invite=CODE) entry links, skipping (Esc / Skip button), non-repeat
## on subsequent visits, Replay Tutorial button, and completing all 6 playable tutorial chapters (moving,
## bombs, kicking bombs, power-ups & Remote Detonator E key, shrinking zone, and ghosts). It needs no server.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_tutorial.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const Profile = preload("res://screens/start/profile.gd")
const TUTORIAL_SCENE_PATH := "res://screens/start/tutorial_panel.tscn"
const MAIN_SCENE_PATH := "res://main/main.tscn"
const TEST_PROFILE := "user://check_tutorial_profile.cfg"

var _checks := 0
var _failures := 0


func _initialize() -> void:
	Profile.path = TEST_PROFILE
	DirAccess.remove_absolute(TEST_PROFILE)
	root.get_node("SoundEffects").set_muted(true)
	_check_profile_persistence()
	await _check_all_six_playable_chapters()
	await _check_skip_and_navigation()
	await _check_main_first_time_flows()
	DirAccess.remove_absolute(TEST_PROFILE)
	if _failures == 0:
		print("All %d tutorial checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_profile_persistence() -> void:
	_check(not Profile.is_tutorial_seen(), "profile: fresh profile has not seen the tutorial")
	Profile.mark_tutorial_seen(true)
	_check(Profile.is_tutorial_seen(), "profile: marking tutorial seen persists")
	Profile.mark_tutorial_seen(false)
	_check(not Profile.is_tutorial_seen(), "profile: tutorial flag can be reset")


func _check_all_six_playable_chapters() -> void:
	var panel: Control = (load(TUTORIAL_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(panel)
	await process_frame
	panel._auto_advance = false
	panel.open("knight", "Enter the Island")
	await process_frame

	_check(panel.step_count() == 6, "chapters: tutorial has 6 chapters")
	_check(root.get_visible_rect().encloses(panel.card.get_global_rect()),
		"layout: tutorial card fits inside the 1920x1080 screen")
	var combined_story := ""
	for chapter: Dictionary in panel.CHAPTERS:
		combined_story += " " + str(chapter.story)
	_check(combined_story.contains("Keystone Island") and combined_story.contains("Compass Arena")
		and combined_story.contains("Ghost"),
		"backstory: chapters tie mechanics into Keystone Island's backstory")

	var arena: Control = panel.arena

	# Step 1: Move to beacon at (8, 3).
	panel.go_to_step(0)
	_check(not arena.is_step_completed(), "step 1 (move): starts incomplete")
	arena.set_move_direction("right")
	_step(arena, 2.0)
	arena.set_move_direction("")
	_check(arena.is_step_completed(), "step 1 (move): walking to the golden beacon completes the step")
	var step1_btn := panel.step_pills.get_child(0) as Button
	_check(step1_btn.icon != null and not step1_btn.text.contains("✓"),
		"progress: completed chapter tab shows a pixel check icon without relying on Unicode glyphs")

	# Step 2: Drop bomb beside crate and step clear.
	panel.go_to_step(1)
	arena.set_move_direction("right")
	_step(arena, 0.45)
	arena.set_move_direction("")
	_check(arena.try_place_bomb(), "step 2 (bombs): Space places a bomb beside the crate")
	arena.set_move_direction("left")
	_step(arena, 0.5)
	arena.set_move_direction("")
	_step(arena, 2.2)
	_check(arena.is_step_completed(), "step 2 (bombs): bomb blast breaks the crate and completes the step")

	# Step 3: Pick up Kick boots and walk into the bomb to kick it at the rival.
	panel.go_to_step(2)
	arena.set_move_direction("right")
	_step(arena, 0.85)
	arena.set_move_direction("")
	_check(arena._has_kick and arena._kicked_a_bomb, "step 3 (kick): walking into the bomb kicks it down the lane")
	_step(arena, 1.5)
	_check(arena.is_step_completed(), "step 3 (kick): kicked bomb knocks out the rival and completes the step")

	# Step 4: Pick up Remote Detonator, place bomb, press E to detonate.
	panel.go_to_step(3)
	arena.set_move_direction("right")
	_step(arena, 0.75)
	arena.set_move_direction("")
	_check(arena._has_remote, "step 4 (remote): walking onto Remote Detonator picks it up")
	_check(arena.try_place_bomb(), "step 4 (remote): placing a remote-armed bomb succeeds")
	_check(arena.try_detonate_remote(), "step 4 (remote): pressing E detonates the remote bomb")
	_step(arena, 0.2)
	_check(arena.is_step_completed(), "step 4 (remote): remote detonation completes the step")

	# Step 5: Escape flashing outer shore into the safe Compass Arena before collapse.
	panel.go_to_step(4)
	_check(is_equal_approx(arena._warning_timer, 5.0),
		"step 5 (shrinking zone): collapse warning timer starts at 5.0 s matching the chapter text")
	arena.set_move_direction("right")
	_step(arena, 0.65)
	arena.set_move_direction("")
	_step(arena, 1.2)
	_check(arena.is_step_completed() and arena._tile_at(Vector2i(0, 0)) == "~",
		"step 5 (shrinking zone): retreating into Compass Arena survives the collapse")

	# Step 6: Play as a Ghost and knock out the rival with a ghost bomb.
	panel.go_to_step(5)
	_check(arena._is_ghost, "step 6 (ghost): player starts in ghost form")
	# Walk around the central crate to reach the rival at (8, 3).
	arena.set_move_direction("up")
	_step(arena, 0.55)
	arena.set_move_direction("right")
	_step(arena, 1.35)
	arena.set_move_direction("down")
	_step(arena, 0.55)
	arena.set_move_direction("")
	_check(arena.try_place_bomb(), "step 6 (ghost): ghost places a bomb near the rival")
	_check(arena._ghost_cooldown > 0.0, "step 6 (ghost): ghost bomb starts its cooldown")
	_step(arena, 2.3)
	_check(arena.is_step_completed(), "step 6 (ghost): ghost bomb knocks out the rival and completes training")

	panel.queue_free()
	await process_frame


func _check_skip_and_navigation() -> void:
	var panel: Control = (load(TUTORIAL_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(panel)
	await process_frame
	var events: Array[bool] = []
	panel.finished.connect(func(skipped: bool) -> void: events.append(skipped))

	panel.open("knight", "Return to Lobby")
	_check(panel.is_open() and panel.current_step() == 0 and not panel.back_button.visible,
		"nav: opens on step 1 with Back hidden")
	_check(not panel.status_label.visible and panel.status_label.text.is_empty(),
		"text: status line stays empty on chapter start instead of repeating the objective")
	panel.next_button.pressed.emit()
	_check(panel.current_step() == 1 and panel.back_button.visible, "nav: Next advances and reveals Back")
	panel.back_button.pressed.emit()
	_check(panel.current_step() == 0, "nav: Back returns to step 1")
	var step4_btn := panel.step_pills.get_child(3) as Button
	_check(step4_btn != null, "nav: chapter pills are clickable buttons")
	step4_btn.pressed.emit()
	_check(panel.current_step() == 3 and step4_btn.button_pressed,
		"nav: clicking a chapter button jumps straight to that chapter")
	panel.go_to_step(5)
	_check(panel.next_button.text == "Return to Lobby", "nav: final step shows the entry-specific button label")

	# Esc skips once cleanly.
	_press(KEY_ESCAPE)
	_press(KEY_ESCAPE)
	await create_timer(0.25).timeout
	_check(events == [true] and not panel.visible, "skip: Esc skips the tutorial once and closes it")

	# Clicking final CTA finishes with skipped = false.
	events.clear()
	panel.open("knight", "Enter the Island")
	panel.go_to_step(5)
	panel.next_button.pressed.emit()
	await create_timer(0.25).timeout
	_check(events == [false] and not panel.visible, "complete: clicking final CTA finishes with skipped=false")

	panel.queue_free()
	await process_frame


func _check_main_first_time_flows() -> void:
	var connection: Node = root.get_node("Connection")
	connection.set_process(false)

	# 1. Normal first visit: tutorial opens before player can use Create Room; finishing marks it seen.
	DirAccess.remove_absolute(TEST_PROFILE)
	var main: Node = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(main)
	await process_frame
	_check(main._tutorial.is_open(), "main (normal first visit): tutorial opens automatically")
	_check(main._home.create_button.get_focus_mode_with_override() == Control.FOCUS_NONE,
		"main (normal first visit): start menu cannot take focus behind the tutorial")
	main._tutorial.skip()
	await create_timer(0.25).timeout
	_check(Profile.is_tutorial_seen(), "main (normal first visit): skipping marks tutorial seen")
	_check(not main._tutorial.visible and main._home.create_button.get_focus_mode_with_override() != Control.FOCUS_NONE,
		"main (normal first visit): start menu unlocks after tutorial closes")

	# Replay Tutorial button reopens it on demand.
	_check(main._home.replay_tutorial_button != null, "start screen: Replay Tutorial button is available")
	main._home.replay_tutorial_button.pressed.emit()
	_check(main._tutorial.is_open(), "start screen: clicking Replay Tutorial reopens the tutorial")
	main._tutorial.dismiss()
	main._home.set_tutorial_open(false)
	main.free()
	await process_frame

	# 2. Second visit: tutorial does NOT show again.
	var main2: Node = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(main2)
	await process_frame
	await process_frame
	_check(not main2._tutorial.is_open() and not main2._tutorial.visible,
		"main (return visit): tutorial does not show again once seen")
	main2.queue_free()
	await process_frame

	# 3. Invite link on first visit: tutorial shows FIRST, join card waits until tutorial ends.
	Profile.mark_tutorial_seen(false)
	var main_inv: Node = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(main_inv)
	await process_frame
	main_inv._dismiss_tutorial()
	main_inv.start_entry(false, "INV432")
	_check(main_inv._tutorial.is_open() and not main_inv._home.join_panel.visible,
		"main (invite first visit): tutorial opens before the invite code card")
	main_inv._tutorial.skip()
	await create_timer(0.25).timeout
	_check(main_inv._home.join_panel.visible and main_inv._home.join_panel.code_input.code() == "INV432",
		"main (invite first visit): invite card opens pre-filled right after tutorial ends")
	main_inv.free()
	await process_frame

	# 4. Playtest link on first visit: joins the playtest lobby immediately so the player claims a seat,
	# then opens the tutorial over the lobby while waiting for the organiser to start.
	Profile.mark_tutorial_seen(false)
	connection.status = connection.Status.OFFLINE
	connection.is_playtest = false
	var main_pt: Node = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(main_pt)
	await process_frame
	main_pt._dismiss_tutorial()
	main_pt.start_entry(true, "")
	_check(main_pt._home.playtest_button.visible and connection.is_playtest
		and connection.status != connection.Status.OFFLINE and not main_pt._tutorial.is_open(),
		"main (playtest first visit): joins the playtest lobby immediately before opening the tutorial")
	connection.invite_code = ""
	connection.invite_url = "https://cs778.gaoharry.com/dev/?room=playtest"
	connection.status = connection.Status.ONLINE
	connection.room_joined.emit()
	await process_frame
	_check(main_pt._lobby.visible and main_pt._tutorial.is_open()
		and main_pt._tutorial._finish_label == "Return to Lobby",
		"main (playtest first visit): tutorial opens over the playtest lobby once joined")
	# Simulate a lobby disconnect + reconnect while the player is on chapter 3: tutorial must stay open.
	main_pt._tutorial.go_to_step(2)
	connection._set_status(connection.Status.RECONNECTING)
	connection.status = connection.Status.ONLINE
	connection.room_joined.emit()
	await process_frame
	_check(main_pt._lobby.visible and main_pt._tutorial.is_open() and main_pt._tutorial.current_step() == 2,
		"main (playtest lobby reconnect): rejoining keeps the tutorial open on its current chapter")
	main_pt._tutorial.skip()
	await create_timer(0.25).timeout
	_check(Profile.is_tutorial_seen() and main_pt._lobby.visible and not main_pt._tutorial.visible,
		"main (playtest first visit): finishing/skipping tutorial returns straight to the lobby")
	var lobby_focus := root.gui_get_focus_owner()
	_check(lobby_focus != null and main_pt._lobby.is_ancestor_of(lobby_focus),
		"main (playtest lobby focus): closing the tutorial restores keyboard focus to the lobby")
	connection.leave()
	main_pt.queue_free()
	await process_frame

	# 5. Playtest link join failure on first visit: still shows the tutorial over the start screen.
	Profile.mark_tutorial_seen(false)
	connection.status = connection.Status.OFFLINE
	connection.is_playtest = false
	var main_pt_fail: Node = (load(MAIN_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(main_pt_fail)
	await process_frame
	main_pt_fail._dismiss_tutorial()
	main_pt_fail.start_entry(true, "")
	connection.error_code = "MATCH_ALREADY_STARTED"
	connection._stop(connection.StopReason.JOIN_FAILED)
	await process_frame
	_check(main_pt_fail._home.visible and main_pt_fail._tutorial.is_open(),
		"main (playtest join failed): tutorial still opens over the start screen while waiting")
	main_pt_fail._dismiss_tutorial()
	main_pt_fail.queue_free()
	await process_frame


func _step(arena: Control, seconds: float) -> void:
	var steps := int(ceil(seconds / 0.05))
	for i in steps:
		arena.step_simulation(0.05)


func _press(keycode: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = keycode
		event.physical_keycode = keycode
		event.pressed = pressed
		root.push_input(event)


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAIL: %s" % label)
