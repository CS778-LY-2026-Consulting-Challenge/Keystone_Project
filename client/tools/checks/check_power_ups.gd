## Checks power-ups (#145): version 5 snapshots, JSON snapshots with power-ups, power-up tiles on the map, your
## power-ups in the HUD, the E key for the remote, and the music's mute, stop, final-stage and lobby switches.
## Run from the repo root:
##   godot --headless --path client --script res://tools/checks/check_power_ups.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const SnapshotCodec = preload("res://network/snapshot_codec.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")
## Loaded when the checks start, not preloaded: input_handler.gd uses the Connection autoload.
const INPUT_HANDLER_PATH := "res://match/input_handler.gd"
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(10, 10)

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_check_codec()
	_check_json()
	await _check_match_view()
	await _check_pop_up_at_edge()
	await _check_detonate_key()
	await _check_music()
	if _failures == 0:
		print("All %d power-up checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_codec() -> void:
	var roster: Array[Dictionary] = [{"playerId": 1, "squadId": 10}, {"playerId": 2, "squadId": 20}]
	var decoded := SnapshotCodec.decode(_frame(5, "k", [[0, 2, 3, 1, 3]]), roster, MAP_SIZE)
	_check(not decoded.is_empty(), "v5: decodes a frame with a power-up tile and power-ups")
	if decoded.is_empty():
		return
	_check(decoded.tileChanges == {5: "k"}, "v5: reads the power-up tile change")
	var me: Dictionary = decoded.players[0]
	_check(me.get("powerUps") == {"bombs": 2, "range": 3, "speed": 1, "kick": true, "shield": true, "remote": false, "pierce": false, "bombPass": false, "throwGlove": false, "fastFuse": false},
		"v5: reads the player's power-ups")

	var plain := SnapshotCodec.decode(_frame(5, ".", []), roster, MAP_SIZE)
	_check(not plain.is_empty() and not plain.players[0].has("powerUps"), "v5: a player with the starting power-ups has no powerUps")
	_check(SnapshotCodec.decode(_frame(4, "k", []), roster, MAP_SIZE).is_empty(), "v4: rejects a power-up tile")
	_check(SnapshotCodec.decode(_frame(5, "z", []), roster, MAP_SIZE).is_empty(), "v5: rejects an unknown tile")
	_check(SnapshotCodec.decode(_frame(5, ".", [[1, 1, 1, 0, 0]]), roster, MAP_SIZE).is_empty(),
		"v5: rejects power-ups for a player not in the frame")
	_check(SnapshotCodec.decode(_frame(5, ".", [[0, 1, 1, 0, 128]]), roster, MAP_SIZE).is_empty(),
		"v5: rejects unknown flags (bit 7)")
	var rare := SnapshotCodec.decode(_frame(5, "x", [[0, 1, 2, 0, 12]]), roster, MAP_SIZE)
	_check(not rare.is_empty() and rare.tileChanges == {5: "x"} and rare.players[0].powerUps.remote and rare.players[0].powerUps.pierce
		and not rare.players[0].powerUps.bombPass and not rare.players[0].powerUps.throwGlove and not rare.players[0].powerUps.fastFuse,
		"v5: reads the rare pierce tile and the remote and pierce flags")
	var boots := SnapshotCodec.decode(_frame(5, "w", [[0, 1, 1, 0, 16]]), roster, MAP_SIZE)
	_check(not boots.is_empty() and boots.tileChanges == {5: "w"} and boots.players[0].powerUps.bombPass
		and not boots.players[0].powerUps.throwGlove and not boots.players[0].powerUps.fastFuse,
		"v5: reads the rare bomb pass tile and bit 4 flag")
	var glove := SnapshotCodec.decode(_frame(5, "t", [[0, 1, 1, 0, 32]]), roster, MAP_SIZE)
	_check(not glove.is_empty() and glove.tileChanges == {5: "t"} and glove.players[0].powerUps.throwGlove
		and not glove.players[0].powerUps.bombPass and not glove.players[0].powerUps.kick and not glove.players[0].powerUps.fastFuse,
		"v5: reads the rare throw glove tile (t) and bit 5 (0x20) flag")
	var fast_fuse := SnapshotCodec.decode(_frame(5, "f", [[0, 1, 1, 0, 64]]), roster, MAP_SIZE)
	_check(not fast_fuse.is_empty() and fast_fuse.tileChanges == {5: "f"} and fast_fuse.players[0].powerUps.fastFuse
		and not fast_fuse.players[0].powerUps.kick and not fast_fuse.players[0].powerUps.bombPass and not fast_fuse.players[0].powerUps.throwGlove,
		"v5: reads the fast fuse tile f and flag bit 6 (0x40)")
	var all_flags := SnapshotCodec.decode(_frame(5, "f", [[0, 2, 2, 1, 0x7f]], [
		{"id": 1, "x": 2, "y": 2, "remaining": 1150, "duration": 1200},
		{"id": 2, "x": 4, "y": 2, "remaining": 1950, "duration": 2000},
	]), roster, MAP_SIZE)
	_check(not all_flags.is_empty() and all_flags.players[0].powerUps.bombPass and all_flags.players[0].powerUps.throwGlove
		and all_flags.players[0].powerUps.fastFuse and all_flags.players[0].powerUps.pierce and all_flags.bombs.size() == 2
		and all_flags.bombs[0].fuseDurationMs == 1200 and all_flags.bombs[1].fuseDurationMs == 2000,
		"v5: decodes combined flags 0x7f (bits 0-6) and coexisting 1200 ms and 2000 ms bombs")
	_check(SnapshotCodec.decode(_frame(5, ".", [[0, 1, 1, 0, 0], [0, 2, 1, 0, 0]]), roster, MAP_SIZE).is_empty(),
		"v5: rejects a player listed twice")


func _check_json() -> void:
	var player := {"playerId": 1, "squadId": 1, "x": 0, "y": 0, "facing": "down"}
	var snapshot := func(tile: Variant, power_ups: Variant) -> Dictionary:
		var me := player.duplicate()
		if power_ups != null:
			me["powerUps"] = power_ups
		return {"type": "snapshot", "matchId": "m", "tick": 1, "ackSeq": 0, "elapsedMs": 50, "players": [me],
			"tileChanges": [{"x": 1, "y": 0, "tile": tile}]}
	var all_power_ups := {"bombs": 2, "range": 4, "speed": 2, "kick": true, "shield": false, "remote": false, "pierce": true, "bombPass": true}
	for tile: String in SnapshotCodec.POWER_UP_TILES:
		_check(ProtocolV0.decode_fields(snapshot.call(tile, null), MAP_SIZE), "JSON: accepts the %s power-up tile" % tile)
	_check(ProtocolV0.decode_fields(snapshot.call(".", all_power_ups), MAP_SIZE), "JSON: accepts player.powerUps without optional throwGlove or fastFuse")
	var legacy_power_ups := all_power_ups.duplicate()
	legacy_power_ups.erase("bombPass")
	_check(ProtocolV0.decode_fields(snapshot.call(".", legacy_power_ups), MAP_SIZE), "JSON: accepts legacy player.powerUps without bombPass, throwGlove or fastFuse")
	var with_glove := all_power_ups.duplicate()
	with_glove["throwGlove"] = true
	_check(ProtocolV0.decode_fields(snapshot.call("t", with_glove), MAP_SIZE), "JSON: accepts player.powerUps with bombPass and throwGlove")
	var with_fast_fuse := all_power_ups.duplicate()
	with_fast_fuse["fastFuse"] = true
	_check(ProtocolV0.decode_fields(snapshot.call("f", with_fast_fuse), MAP_SIZE), "JSON: accepts f tile and fastFuse flag")
	var with_all := with_glove.duplicate()
	with_all["fastFuse"] = true
	var with_bombs: Dictionary = snapshot.call(".", with_all)
	with_bombs["bombs"] = [
		{"bombId": 1, "x": 1, "y": 1, "fuseRemainingMs": 1200, "fuseDurationMs": 1200, "blastCells": [{"x": 1, "y": 1}]},
		{"bombId": 2, "x": 3, "y": 1, "fuseRemainingMs": 2000, "fuseDurationMs": 2000, "blastCells": [{"x": 3, "y": 1}]},
	]
	_check(ProtocolV0.decode_fields(with_bombs, MAP_SIZE), "JSON: accepts coexisting 1200 ms and 2000 ms bombs")
	_check(not ProtocolV0.decode_fields(snapshot.call("z", null), MAP_SIZE), "JSON: rejects an unknown tile")
	_check(not ProtocolV0.decode_fields(snapshot.call("bb", null), MAP_SIZE), "JSON: rejects a two-letter tile")
	for broken: Dictionary in [{"bombs": 0}, {"range": 5}, {"speed": 3}, {"kick": 1}, {"pierce": null}, {"bombPass": 1}, {"throwGlove": 1}, {"fastFuse": 1}, {"fastFuse": null}]:
		var power_ups := all_power_ups.duplicate()
		power_ups.merge(broken, true)
		_check(not ProtocolV0.decode_fields(snapshot.call(".", power_ups), MAP_SIZE), "JSON: rejects powerUps %s" % broken)
	_check(not ProtocolV0.decode_fields(snapshot.call(".", "lots"), MAP_SIZE), "JSON: rejects powerUps that is not an object")


func _check_detonate_key() -> void:
	var handler: Node = load(INPUT_HANDLER_PATH).new()
	root.add_child(handler)
	var sent: Array = []
	handler.input_sent.connect(func(move: String, place_bomb: bool, detonate: bool, throw_bomb: bool) -> void:
		sent.append([move, place_bomb, detonate, throw_bomb]))
	handler.start()
	await process_frame
	await process_frame
	var press := func(keycode: Key, pressed := true, ctrl := false) -> void:
		var key := InputEventKey.new()
		key.physical_keycode = keycode
		key.keycode = keycode
		key.pressed = pressed
		key.ctrl_pressed = ctrl
		handler._unhandled_input(key)
	sent.clear()
	press.call(KEY_E)
	_check(sent == [["none", false, true, false]], "E key: sends detonate")
	sent.clear()
	press.call(KEY_E, false)
	_check(sent.is_empty(), "E key: releasing it sends nothing")
	press.call(KEY_E, true, true)
	_check(sent.is_empty(), "E key: Ctrl+E is ignored")
	press.call(KEY_F)
	_check(sent == [["none", false, false, true]], "F key: sends throwBomb")
	sent.clear()
	press.call(KEY_F, false)
	_check(sent.is_empty(), "F key: releasing it sends nothing")
	press.call(KEY_F, true, true)
	_check(sent.is_empty(), "F key: Ctrl+F is ignored")
	handler.stop()
	press.call(KEY_E)
	press.call(KEY_F)
	_check(sent.is_empty(), "E/F keys: do nothing after the match")
	handler.queue_free()


func _check_music() -> void:
	var sfx: Node = root.get_node("SoundEffects")
	sfx.music_in_headless = true
	var player := func() -> AudioStreamPlayer: return sfx.get_node("MusicPlayer")

	# Muted before the match starts: the track starts paused and stays silent.
	sfx.set_muted(true)
	sfx.play_music()
	await process_frame
	_check(player.call().stream_paused and not sfx.is_music_playing(), "music: muted before the match, it starts paused")
	sfx.set_muted(false)
	await process_frame
	_check(sfx.is_music_playing() and sfx.current_music() == sfx.Music.MATCH, "music: unmuting plays the match track")

	# Muted during the match: the final-stage track starts paused too.
	sfx.set_muted(true)
	sfx.play_final_stage_music()
	await process_frame
	_check(sfx.current_music() == sfx.Music.FINAL_STAGE and player.call().stream_paused and not sfx.is_music_playing(),
		"music: the final-stage track starts paused while muted")
	sfx.play_final_stage_music()
	_check(sfx.current_music() == sfx.Music.FINAL_STAGE, "music: asking again keeps the final-stage track")

	# Stopped while muted: unmuting later does not bring the old track back.
	sfx.stop_music()
	sfx.set_muted(false)
	await process_frame
	_check(not player.call().playing and not player.call().stream_paused and not sfx.is_music_playing(),
		"music: a track stopped while muted does not resume on unmute")

	# Volume changes while muted reach the music.
	sfx.play_music()
	sfx.set_muted(true)
	sfx.set_volume_db(-10.0)
	_check(is_equal_approx(player.call().volume_db, -10.0 + sfx.MUSIC_VOLUME_DB + sfx._MUSIC_TRIM_DB[sfx.Music.MATCH]),
		"music: the volume changes while muted")
	sfx.set_volume_db(0.0)
	sfx.set_muted(false)

	# Not muted: stopping fades out, then the music is off.
	sfx.stop_music()
	_check(sfx.is_music_playing(), "music: still fading right after stop")
	await create_timer(sfx.MUSIC_FADE_SECONDS + 0.2).timeout
	_check(not player.call().playing and not sfx.is_music_playing(), "music: off after the fade")

	# The lobby track (#239) follows the same rules, and stop_match_music() leaves it playing.
	sfx.set_muted(true)
	sfx.play_lobby_music()
	await process_frame
	_check(sfx.current_music() == sfx.Music.LOBBY and player.call().stream_paused and not sfx.is_music_playing(),
		"music: the lobby track starts paused while muted")
	sfx.stop_match_music()
	_check(sfx._is_music_active() and sfx.current_music() == sfx.Music.LOBBY, "music: stop_match_music() leaves the lobby track")
	sfx.set_muted(false)
	await process_frame
	_check(sfx.is_music_playing(), "music: unmuting plays the lobby track")

	sfx.stop_music(false)
	sfx.music_in_headless = false
	await process_frame


## A long word picked up by the right edge of a map wider than the screen stays on screen (#246).
func _check_pop_up_at_edge() -> void:
	var MatchViewScript: Script = load("res://match/match.gd")
	_check(MatchViewScript.fit_in_span(1526.0, 404.0, 0.0, 1904.0) == 1500.0, "pop-up: moves left off the right edge")
	_check(MatchViewScript.fit_in_span(-30.0, 200.0, 16.0, 1904.0) == 16.0, "pop-up: moves right off the left edge")
	_check(MatchViewScript.fit_in_span(500.0, 200.0, 16.0, 1904.0) == 500.0, "pop-up: stays put in the middle")

	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	var size := Vector2i(100, 10)
	view.start_match({
		"matchId": "edge", "tick": 0,
		"map": {"width": size.x, "height": size.y, "tiles": ".".repeat(size.x * size.y)},
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "Me"}],
	}, 1)
	var me := {"playerId": 1, "squadId": 1, "x": size.x - 1, "y": 5, "facing": "right", "hp": 3, "invulnerableUntilMs": 0}
	var snapshot := _snapshot(1, [me], [])
	snapshot.matchId = "edge"
	view.apply_snapshot(snapshot)
	for i in 30:
		await process_frame
	me["powerUps"] = {"bombs": 1, "range": 1, "speed": 0, "kick": true, "shield": false, "remote": false, "pierce": true}
	snapshot = _snapshot(2, [me], [])
	snapshot.matchId = "edge"
	view.apply_snapshot(snapshot)
	var visible: Rect2 = view.visible_world_rect()
	var player: Node2D = view.get("_player_views")[1]
	_check(player.global_position.x > visible.end.x - 200.0, "pop-up: the player stands by the right edge of the screen")
	var words := 0
	for child in view.get_children():
		if child is Label:
			words += 1
			var rect := Rect2(child.position, child.size)
			_check(child.size.x >= child.get_minimum_size().x, "pop-up: \"%s\" is as wide as its text" % child.text)
			_check(visible.encloses(rect), "pop-up: \"%s\" stays on screen" % child.text)
	_check(words == 2, "pop-up: kick and pierce both pop up")
	view.queue_free()
	await process_frame


func _check_match_view() -> void:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	var tiles := "..+b......" + ".".repeat(MAP_SIZE.x * (MAP_SIZE.y - 1))
	view.start_match({
		"matchId": "check", "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": tiles},
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "Me"}],
	}, 1)
	var map: Node2D = view.get_node("Map")
	_check(map.tile_at(Vector2i(3, 0)) == "b", "map: keeps a power-up tile from match_start")
	_check(map.power_ups() == {Vector2i(3, 0): "b"}, "map: shows an icon on the power-up tile")
	_check(map.compute_blast_cells(Vector2i(4, 0), 2).has(Vector2i(2, 0)), "map: a blast goes over a power-up")

	var hud: CanvasLayer = view.get("_hud")
	var row: Control = hud.get_node("PowerUps")
	_check(not row.visible, "HUD: no power-up row before the first pick-up")
	var me := {"playerId": 1, "squadId": 1, "x": 0, "y": 0, "facing": "down", "hp": 3, "invulnerableUntilMs": 0}
	var tile_changes: Array = [{"x": 2, "y": 0, "tile": "s"}, {"x": 3, "y": 0, "tile": "."}]
	me["powerUps"] = {"bombs": 2, "range": 1, "speed": 0, "kick": true, "shield": false}
	_check(view.apply_snapshot(_snapshot(1, [me], tile_changes)), "snapshot with power-ups applied")
	_check(map.power_ups() == {Vector2i(2, 0): "s"}, "map: a broken wall shows its power-up and a picked-up one goes")
	await process_frame
	_check(row.visible and row.get_child_count() == 3, "HUD: shows bombs, range and kick")
	_check(Array(hud.controls_hint_text()).has("Walk into a bomb: kick it"), "HUD: the controls hint says how to kick")
	var kick_icon: Control = row.get_child(2).get_child(0)
	_check(kick_icon.tooltip_text == hud.POWER_UP_TOOLTIPS["kick"] and kick_icon.mouse_filter != Control.MOUSE_FILTER_IGNORE,
		"HUD: hovering the kick icon says what it does")

	# Picking up Bomb Pass while already holding Kick hides the Kick hint and updates the Kick tooltip (#318).
	me["powerUps"] = {"bombs": 2, "range": 1, "speed": 0, "kick": true, "shield": false, "bombPass": true}
	_check(view.apply_snapshot(_snapshot(2, [me], [])), "snapshot adding bombPass on top of kick applied")
	await process_frame
	_check(Array(hud.controls_hint_text()).slice(3) == ["Walk through bombs"],
		"HUD: acquiring bombPass hides the kick controls hint")
	var overridden_kick_icon: Control = row.get_child(2).get_child(0)
	_check(overridden_kick_icon.tooltip_text == hud.KICK_OVERRIDDEN_TOOLTIP,
		"HUD: kick icon tooltip explains Bomb Pass precedence while both are held")

	me.erase("powerUps")
	_check(view.apply_snapshot(_snapshot(3, [me], [{"x": 2, "y": 0, "tile": "~"}])), "snapshot without power-ups applied")
	_check(map.power_ups().is_empty(), "map: a collapsed tile loses its power-up")
	await process_frame
	_check(not row.visible, "HUD: hides the row when you have the starting power-ups again")
	_check(hud.controls_hint_text().size() == 3, "HUD: the controls hint loses the power-up rows")

	me["powerUps"] = {"bombs": 1, "range": 2, "speed": 0, "kick": false, "shield": true, "remote": false, "pierce": false}
	_check(view.apply_snapshot(_snapshot(4, [me], [])), "snapshot with a new shield applied")
	_check(_words(view).has("Shield"), "feedback: a word pops up for a power-up you just picked up")
	me["hp"] = 2
	me.erase("powerUps")
	_check(view.apply_snapshot(_snapshot(5, [me], [])), "snapshot with a hit applied")
	_check(_words(view).has("Shield broke"), "feedback: a word pops up when your shield breaks")
	var shake: Tween = view.get("_shake_tween")
	_check(shake != null and shake.is_running(), "feedback: the camera shakes when you are hit")

	me["powerUps"] = {"bombs": 1, "range": 1, "speed": 0, "kick": true, "shield": false, "remote": true, "pierce": true, "throwGlove": true, "bombPass": true, "fastFuse": true}
	var bomb_snap := _snapshot(6, [me], [{"x": 4, "y": 0, "tile": "t"}, {"x": 5, "y": 0, "tile": "w"}, {"x": 6, "y": 0, "tile": "f"}])
	bomb_snap["bombs"] = [
		{"bombId": 1, "x": 2, "y": 1, "fuseRemainingMs": 1500, "fuseDurationMs": 2000, "blastCells": [{"x": 2, "y": 1}]},
		{"bombId": 10, "x": 1, "y": 1, "fuseRemainingMs": 1000, "fuseDurationMs": 1200, "blastCells": [{"x": 1, "y": 1}]},
		{"bombId": 11, "x": 5, "y": 1, "fuseRemainingMs": 1800, "fuseDurationMs": 2000, "blastCells": [{"x": 5, "y": 1}]},
	]
	_check(view.apply_snapshot(bomb_snap), "snapshot with kick, remote, pierce, throwGlove, bombPass, fastFuse and mixed-fuse bombs applied")
	_check(map.power_ups() == {Vector2i(4, 0): "t", Vector2i(5, 0): "w", Vector2i(6, 0): "f"}
		and map.power_up_icon(Vector2i(4, 0)) != null and map.power_up_icon(Vector2i(4, 0)).has_meta("pulse")
		and map.power_up_icon(Vector2i(5, 0)) != null and map.power_up_icon(Vector2i(5, 0)).has_meta("pulse")
		and map.power_up_icon(Vector2i(6, 0)) != null and not map.power_up_icon(Vector2i(6, 0)).has_meta("pulse"),
		"map: shows pulsing rare Throw Glove (t) and Bomb Pass (w) icons and non-pulsing Fast Fuse (f) icon")
	var words := _words(view)
	_check(words.has("Kick: walk into a bomb") and words.has("Pierce: blasts go through crates")
		and words.has("Remote: press E") and words.has("Throw Glove: press F")
		and words.has("Bomb Pass: walk through bombs") and words.has("Fast Fuse: 1.2s bombs"),
		"feedback: the action power-ups and Fast Fuse say how they work")
	_check(hud.remote_prompt_visible() and hud.remote_prompt_text().contains("E"),
		"HUD: picking up Remote Detonator shows a dedicated E-key callout")
	var remote_row: Control = row.get_child(row.get_child_count() - 5)
	_check((remote_row.get_child(1) as Label).theme_type_variation == &"HudKeyCap"
		and (remote_row.get_child(1) as Label).text == "E",
		"HUD: Remote Detonator shows its E key as a keycap badge under hearts")
	_check(Array(hud.controls_hint_text()).slice(3) == ["E Set off your bombs",
		"Blasts go through crates", "F Throw a bomb", "Walk through bombs", "Bombs detonate in 1.2s"],
		"HUD: the controls hint hides kick when bombPass is held and keeps remote, pierce, throwGlove, bombPass and fastFuse in order")
	var glove_icon: Control = row.get_child(row.get_child_count() - 3).get_child(0)
	_check(glove_icon.tooltip_text.begins_with("Throw Glove:") and glove_icon.mouse_filter != Control.MOUSE_FILTER_IGNORE,
		"HUD: hovering the throw glove icon says what it does")
	var boots_icon: Control = row.get_child(row.get_child_count() - 2).get_child(0)
	_check(boots_icon.tooltip_text.begins_with("Bomb Pass:") and boots_icon.mouse_filter != Control.MOUSE_FILTER_IGNORE,
		"HUD: hovering the bomb pass icon says what it does")
	var fast_fuse_icon: Control = row.get_child(row.get_child_count() - 1).get_child(0)
	_check(fast_fuse_icon.tooltip_text.begins_with("Fast Fuse:") and fast_fuse_icon.mouse_filter != Control.MOUSE_FILTER_IGNORE,
		"HUD: hovering the fast fuse icon says what it does")
	var bomb_views: Dictionary = view.get("_bomb_views")
	_check(bomb_views.has(10) and bomb_views.has(11)
		and is_equal_approx(bomb_views[10].get_fuse_duration_ms(), 1200.0)
		and is_equal_approx(bomb_views[11].get_fuse_duration_ms(), 2000.0)
		and bomb_views[10]._is_urgent() and not bomb_views[11]._is_urgent(),
		"bombs: 1200 ms fast-fuse bomb and 2000 ms normal bomb coexist with distinct durations and urgency")
	await process_frame
	var combined_kick_icon: Control = row.get_child(2).get_child(0)
	_check(combined_kick_icon.tooltip_text == hud.KICK_OVERRIDDEN_TOOLTIP,
		"HUD: kick tooltip reflects Bomb Pass precedence when held alongside all action power-ups")
	var hint: Control = hud.get_node("ControlsHint")
	_check(hint.get_global_rect().end.y <= 1080.0 - 31.0 and hint.size.y >= hint.get_combined_minimum_size().y,
		"HUD: the controls hint grows upwards and stays on screen")
	_check(view._can_enter_tile(Vector2i(2, 1)), "prediction: living player with bombPass can enter a bomb tile")

	me["hp"] = 0
	var ko_snap := _snapshot(7, [me], [])
	ko_snap["bombs"] = bomb_snap["bombs"]
	_check(view.apply_snapshot(ko_snap), "knocked-out snapshot with bombPass applied")
	_check(not view._can_enter_tile(Vector2i(2, 1)), "prediction: knocked-out/ghost player cannot pass bombs via bombPass")
	_check(not hud.remote_prompt_visible(), "HUD: Remote Detonator callout hides on knockout")

	me["hp"] = 3
	me.erase("powerUps")
	var plain_snap := _snapshot(8, [me], [])
	plain_snap["bombs"] = bomb_snap["bombs"]
	_check(view.apply_snapshot(plain_snap), "plain snapshot with bomb applied")
	_check(not view._can_enter_tile(Vector2i(2, 1)), "prediction: living player without bombPass is blocked by a bomb")

	# Thrown bomb animation: moving a bomb 3 tiles animates smoothly in an arc and lands cleanly at Vector2.ZERO.
	var bomb_before := {"bombId": 7, "x": 1, "y": 1, "fuseRemainingMs": 1800, "fuseDurationMs": 2000, "blastCells": [{"x": 1, "y": 1}]}
	var snap9 := _snapshot(9, [me], [])
	snap9["bombs"] = [bomb_before]
	_check(view.apply_snapshot(snap9), "snapshot with initial bomb applied")
	var bomb_after := {"bombId": 7, "x": 4, "y": 1, "fuseRemainingMs": 1750, "fuseDurationMs": 2000, "blastCells": [{"x": 4, "y": 1}]}
	var snap10 := _snapshot(10, [me], [])
	snap10["bombs"] = [bomb_after]
	_check(view.apply_snapshot(snap10), "snapshot with thrown bomb applied")
	var bomb_view: Node2D = view.get("_bomb_views")[7]
	_check(bomb_view != null and bomb_view.get_cell() == Vector2i(4, 1), "throw anim: bomb targets the authoritative landing cell")
	_check(bomb_view.is_moving() and bomb_view.get_visual_offset().x < -1.0, "throw anim: starts at origin offset before flying")
	bomb_view._process(0.12)
	_check(bomb_view.is_moving() and bomb_view.get_visual_offset().y < -1.0, "throw anim: arcs upward mid-flight")
	bomb_view._process(0.5)
	_check(not bomb_view.is_moving() and bomb_view.get_visual_offset() == Vector2.ZERO,
		"throw anim: settles cleanly on the landing cell")
	view.queue_free()
	await process_frame


## The texts of the words popping up over the player.
func _words(view: Node) -> Array[String]:
	var texts: Array[String] = []
	for child in view.get_children():
		if child is Label:
			texts.append(child.text)
	return texts


func _snapshot(tick: int, players: Array, tile_changes: Array) -> Dictionary:
	return {
		"matchId": "check", "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50,
		"players": players, "bombs": [], "explosions": [], "tileChanges": tile_changes,
	}


## A binary frame with slot 0 at (1, 1), one tile change at index 5, optional bombs
## [{id, x, y, remaining, duration}] and the given power-up entries [slot, bombs, range, speed, flags]. Versions 4 and 5 only.
func _frame(version: int, tile: String, power_ups: Array, bombs: Array = []) -> PackedByteArray:
	var bomb_bytes := bombs.size() * 17
	var bytes := PackedByteArray()
	bytes.resize(14 + 6 + 9 + 5 + 6 + bomb_bytes + 11 + 2)
	bytes[0] = version
	bytes.encode_u32(1, 10)
	bytes[13] = 1
	bytes[14] = 0
	bytes.encode_u16(15, 1)
	bytes.encode_u16(17, 1)
	bytes[19] = 1
	bytes[20] = 0
	bytes.encode_u32(21, 10)
	bytes.encode_u32(25, 1)
	bytes.encode_u32(29, 5)
	bytes[33] = tile.unicode_at(0)
	# Bombs section starts at 34, followed by 0 explosions (2 bytes) and 0 player combat states (2 bytes).
	bytes.encode_u16(34, bombs.size())
	var offset := 36
	for bomb: Dictionary in bombs:
		bytes.encode_u32(offset, int(bomb.id))
		bytes.encode_u16(offset + 4, int(bomb.x))
		bytes.encode_u16(offset + 6, int(bomb.y))
		bytes.encode_u16(offset + 8, int(bomb.remaining))
		bytes.encode_u16(offset + 10, int(bomb.duration))
		bytes[offset + 12] = 1
		bytes.encode_u16(offset + 13, int(bomb.x))
		bytes.encode_u16(offset + 15, int(bomb.y))
		offset += 17
	# Explosions count (0) and player states count (0) are already zeroed; match state starts at offset + 4.
	bytes[offset + 4 + 10] = 255
	if version >= 5:
		for entry: Array in power_ups:
			for value: int in entry:
				bytes.append(value)
		bytes.append(power_ups.size())
	return bytes


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: ", what)
