## Checks the feedback for your bomb hits and knockouts (#238): bomb_hits messages, the hit notices, the knockout
## celebration from snapshots (banner, burst and camera punch), the Kills badge's bump, and the layout at 1920×1080.
## Run from the repo root:
##   godot --headless --path client --script res://tools/checks/check_hit_feedback.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const ProtocolV0 = preload("res://network/protocol_v0.gd")
const KnockoutEffect = preload("res://match/knockout/knockout_effect.gd")
const AudioControls = preload("res://audio/audio_controls.gd")
const MATCH_SCENE_PATH := "res://match/match.tscn"
const MAP_SIZE := Vector2i(10, 10)
const ME := 1
const SQUADMATE := 2
const ENEMY := 3
const OTHER_ENEMY := 4
const THIRD_ENEMY := 5

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_check_protocol()
	await _check_match_view()
	if _failures == 0:
		print("All %d hit feedback checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_protocol() -> void:
	var valid := {"v": 0, "type": "bomb_hits", "matchId": "m", "tick": 4, "hits": [{"playerId": 3, "hp": 2}, {"playerId": 4, "hp": 0}]}
	_check(ProtocolV0.decode_fields(valid, MAP_SIZE), "protocol: bomb_hits with two hits is valid")
	_check(ProtocolV0.decode_fields({"v": 0, "type": "bomb_hits", "matchId": "m", "tick": 4, "hits": []}, MAP_SIZE),
		"protocol: bomb_hits with no hits is valid")
	for broken: Dictionary in [
		{"matchId": "", "tick": 4, "hits": []},
		{"matchId": "m", "hits": []},
		{"matchId": "m", "tick": 4},
		{"matchId": "m", "tick": 4, "hits": [{"playerId": 0, "hp": 1}]},
		{"matchId": "m", "tick": 4, "hits": [{"playerId": 3}]},
		{"matchId": "m", "tick": 4, "hits": [{"playerId": 3, "hp": -1}]},
		{"matchId": "m", "tick": 4, "hits": [{"playerId": 3, "hp": 2}, {"playerId": 3, "hp": 1}]},
	]:
		var message := broken.merged({"v": 0, "type": "bomb_hits"})
		_check(not ProtocolV0.decode_fields(message, MAP_SIZE), "protocol: rejects bomb_hits %s" % JSON.stringify(broken))


func _check_match_view() -> void:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.start_match(_match_start(), ME)
	var hud: CanvasLayer = view.get("_hud")
	var players := [_player(ME, 1, 3), _player(SQUADMATE, 1, 3), _player(ENEMY, 2, 3), _player(OTHER_ENEMY, 3, 3),
		_player(THIRD_ENEMY, 2, 3)]
	_check(view.apply_snapshot(_snapshot(1, players)), "first snapshot applied")
	_check(hud.feedback_texts().is_empty(), "notices: none at the start")

	view.apply_bomb_hits({"matchId": "check", "tick": 2, "hits": [{"playerId": ENEMY, "hp": 2}]})
	_check(hud.feedback_texts() == PackedStringArray(["You hit Rival"]), "notices: a hit says whom you hit")
	view.apply_bomb_hits({"matchId": "other", "tick": 2, "hits": [{"playerId": OTHER_ENEMY, "hp": 2}]})
	_check(hud.feedback_texts().size() == 1, "notices: bomb_hits from another match are ignored")
	view.apply_bomb_hits({"matchId": "check", "tick": 3, "hits": [{"playerId": OTHER_ENEMY, "hp": 0}]})
	_check(hud.feedback_texts().size() == 1, "notices: a knockout in bomb_hits waits for the snapshot")

	var banner: Control = hud.get_node("KnockoutBanner")
	_check(not banner.visible, "knockouts: no banner before your first")
	# One blast of yours knocks out two players, one of them as they step onto the next tile. Another player's
	# blast knocks out a third.
	players[3] = _knocked_out(OTHER_ENEMY, 3, ME)
	players[3].y = 2
	players[4] = _knocked_out(THIRD_ENEMY, 2, ME)
	players[2] = _knocked_out(ENEMY, 2, OTHER_ENEMY)
	_check(view.apply_snapshot(_snapshot(3, players)), "snapshot with three knockouts applied")
	_check(banner.visible and _banner_texts(banner) == ["DOUBLE KNOCKOUT!", "Bot 7, Cat"],
		"knockouts: two at once both show their names on the banner, and bots look like humans")
	var effects := _effects(view)
	_check(effects.size() == 2, "knockouts: a burst for each player you knocked out")
	var landed: Vector2 = view.get("_players").position + view.get("_map").tile_center(Vector2i(OTHER_ENEMY, 2))
	_check(effects.any(func(effect: Node2D) -> bool: return effect.position.is_equal_approx(landed)),
		"knockouts: the burst is on the tile the player stepped onto, not the one they left")
	_check(hud.feedback_texts() == PackedStringArray(["You hit Rival"]), "knockouts: no extra line in the hit notices")
	var punch: Tween = view.get("_punch_tween")
	_check(punch != null and punch.is_running(), "knockouts: the camera punches in")

	# A bomb that appears during the punch sizes its countdown for the camera's own zoom, not the punched one.
	var with_bomb := _snapshot(4, players)
	with_bomb["bombs"] = [{"bombId": 7, "x": 2, "y": 2, "fuseRemainingMs": 2000}]
	_check(view.apply_snapshot(with_bomb), "snapshot with a bomb applied")
	var bomb: Node = view.get("_bomb_views")[7]
	_check(is_equal_approx(float(bomb.get("_camera_zoom")), float(view.call("_camera_zoom"))),
		"knockouts: a bomb placed during the punch doesn't keep its zoom")

	# The KO! stamp slams, holds, then rises and fades.
	var stamp_effect: Node2D = effects[0]
	var stamp: Label = stamp_effect.get("_stamp")
	var stamp_tween: Tween = stamp_effect.get("_stamp_tween")
	var start_y := stamp.position.y
	stamp_tween.custom_step(KnockoutEffect.STAMP_TIME + KnockoutEffect.STAMP_HOLD - 0.05)
	_check(is_equal_approx(stamp.modulate.a, 1.0) and is_equal_approx(stamp.position.y, start_y),
		"stamp: holds still before it rises and fades")
	stamp_tween.custom_step(0.3)
	_check(stamp.modulate.a < 1.0 and stamp.position.y < start_y, "stamp: then rises and fades")

	_check(hud.celebrate_knockout("A", 10_000) == "KNOCKOUT!", "streak: a first knockout")
	_check(hud.celebrate_knockout("B", 12_000) == "DOUBLE KNOCKOUT!", "streak: a second within 4 s is a double")
	_check(_banner_texts(banner)[1] == "A, B", "banner: a knockout while it is up adds its name")
	_check(hud.celebrate_knockout("C", 15_500) == "TRIPLE KNOCKOUT!", "streak: a third within 4 s of the second")
	_check(hud.celebrate_knockout("D", 16_000) == "QUAD KNOCKOUT!", "streak: a fourth is a quad")
	_check(hud.celebrate_knockout("E", 16_100) == "KNOCKOUT ×5!", "streak: past four it counts")
	_check(_banner_texts(banner)[1] == "A, B, C +2", "banner: past three names it says how many more")
	_check(hud.celebrate_knockout("F", 30_000) == "KNOCKOUT!", "streak: a gap of 4 s or more starts again")
	_check(_banner_texts(banner)[1] == "F", "banner: a new streak starts a new list of names")

	view.apply_bomb_hits({"matchId": "check", "tick": 4, "hits": [{"playerId": ENEMY, "hp": 1}, {"playerId": SQUADMATE, "hp": 2}]})
	view.apply_bomb_hits({"matchId": "check", "tick": 5, "hits": [{"playerId": OTHER_ENEMY, "hp": 1}]})
	_check(hud.feedback_texts().size() == 3, "notices: several in a row stack (at most three)")
	_check(hud.feedback_texts()[0] == "You hit Rival" and hud.feedback_texts()[2] == "You hit Bot 7",
		"notices: past three the oldest goes")
	await _check_layout(view, hud)

	# Your kills are #261's Kills badge, which bumps when they go up, but not for the first totals of a match.
	var kills_badge: Control = hud.get("_combat_stats").get("_kills_value").get_parent().get_parent()
	hud.set_combat_stats({"kills": 0, "damage": 1})
	_check(kills_badge.scale == Vector2.ONE, "kills: the first totals don't bump")
	hud.set_combat_stats({"kills": 2, "damage": 3})
	_check(kills_badge.scale.x > 1.0, "kills: the Kills badge bumps when your kills go up")

	# A kick of another squad's bomb can be credited with taking a teammate's last heart.
	hud.clear_combat_feedback()
	players[1] = _knocked_out(SQUADMATE, 1, ME)
	_check(view.apply_snapshot(_snapshot(6, players)), "snapshot with teammate knockout applied")
	_check(banner.visible and _banner_texts(banner)[1].contains("Mate"),
		"knockouts: a teammate credited to you uses the same feedback")
	players[0] = _knocked_out(ME, 1, ME)
	var result := _snapshot(7, players)
	result["result"] = {"winnerSquadId": 1, "reason": "time_limit"}
	result["squadRank"] = 1
	_check(view.apply_snapshot(result), "result snapshot applied")
	var before: PackedStringArray = hud.feedback_texts()
	view.apply_bomb_hits({"matchId": "check", "tick": 8, "hits": [{"playerId": OTHER_ENEMY, "hp": 1}]})
	_check(hud.feedback_texts() == before, "notices: nothing new after the match ends")

	# A new match mid-celebration starts clean.
	hud.set_combat_stats({"kills": 3, "damage": 4})
	view.call("_celebrate_knockout", ENEMY, view.get("_player_views")[ENEMY])
	view.start_match(_match_start("next"), ME)
	var camera: Camera2D = view.get("_camera")
	await process_frame
	_check(camera.zoom.is_equal_approx(Vector2.ONE * float(view.call("_camera_zoom"))) and camera.offset == Vector2.ZERO,
		"new match: the camera punch and shake stop")
	_check(_effects(view).is_empty(), "new match: no bursts left over")
	_check(not banner.visible, "new match: no banner")
	hud.set_combat_stats({"kills": 1, "damage": 1})
	_check(kills_badge.scale == Vector2.ONE, "new match: the Kills bump stops, and the first totals don't bump")
	view.queue_free()
	await process_frame


## The hit notices and the banner keep clear of the rest of the screen at 1920×1080, the window size, with long names
## and with every state of the knockout dock, which is drawn over the HUD.
func _check_layout(view: Node, hud: CanvasLayer) -> void:
	var final_stage: Control = hud.get_node("FinalStage")
	var results: CanvasLayer = view.get("_results")
	var dock: Control = results.get_node("%Dock").get_child(0)
	var ghost_dock: Control = results.get_node("GhostDock/Stack")
	var area: Label = view.get("_map_overlay").get("_label")
	var status: Label = view.get("_match_status")
	# Show what only shows sometimes, so it has its size, and the longest names: 24 characters, the most allowed.
	final_stage.show()
	area.text = "Ice Field"
	status.text = "Tiles collapsing — move inward"
	hud.set_combat_stats({"kills": 12, "damage": 34})
	hud.show_feedback("You hit %s" % "W".repeat(24))
	hud.celebrate_knockout("W".repeat(24), 50_000)
	hud.celebrate_knockout("W".repeat(24), 50_100)
	hud.celebrate_knockout("W".repeat(24), 50_200)
	var audio := Rect2(1920.0 - AudioControls.RESERVED_WIDTH, AudioControls.TOP,
		AudioControls.RESERVED_WIDTH - AudioControls.MARGIN, AudioControls.BUTTON_SIZE + AudioControls.PANEL_PADDING * 2.0)
	var dock_states := {
		"the knockout dock": func() -> void:
			results.show_knockout("You were hit by a bomb placed by %s, and it took your last heart." % "W".repeat(24)),
		"the dock while choosing to be a ghost": func() -> void: results.set_ghost_mode("choosing", false),
		"the ghost dock": func() -> void:
			results.set_ghost_mode("ghost", false)
			results.set_ghost_cooldown(5000, 10000)
			results.show_transition_notice("Ghost controls restored."),
	}
	for dock_name: String in dock_states:
		dock_states[dock_name].call()
		await process_frame
		await process_frame
		var others := {"the timer": hud.get_node("Timer"), "the match counters": hud.get_node("MatchCounters"),
			"the final stage notice": final_stage, "the area name": area, "the collapse warning": status,
			"the controls hint": hud.get_node("ControlsHint"), dock_name: ghost_dock if ghost_dock.is_visible_in_tree() else dock}
		for node_name: String in ["Feedback", "KnockoutBanner"]:
			var node: Control = hud.get_node(node_name)
			var rect := Rect2(node.global_position, node.size)
			_check(Rect2(0, 0, 1920, 1080).encloses(rect), "layout: %s is on screen with long names" % node_name)
			_check(not rect.intersects(audio), "layout: %s clears the volume control" % node_name)
			for other_name: String in others:
				var other: Control = others[other_name]
				_check(not other.is_visible_in_tree() or not rect.intersects(Rect2(other.global_position, other.size)),
					"layout: %s clears %s" % [node_name, other_name])
	_check(ghost_dock.is_visible_in_tree(), "layout: the ghost dock was on screen to measure")
	final_stage.hide()
	results.reset()
	area.text = ""
	status.text = ""


func _match_start(match_id := "check") -> Dictionary:
	return {
		"matchId": match_id, "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)},
		"roster": [
			{"playerId": ME, "squadId": 1, "displayName": "Me"},
			{"playerId": SQUADMATE, "squadId": 1, "displayName": "Mate"},
			{"playerId": ENEMY, "squadId": 2, "displayName": "Rival"},
			{"playerId": OTHER_ENEMY, "squadId": 3, "displayName": "Bot 7"},
			{"playerId": THIRD_ENEMY, "squadId": 2, "displayName": "Cat"},
		],
	}


func _banner_texts(banner: Control) -> Array:
	return banner.get_children().map(func(label: Label) -> String: return label.text)


## The knockout bursts in the match view.
func _effects(view: Node) -> Array:
	return view.get_children().filter(func(child: Node) -> bool: return child.get_script() == KnockoutEffect)


func _player(id: int, squad: int, hp: int) -> Dictionary:
	return {"playerId": id, "squadId": squad, "x": id, "y": 1, "facing": "down", "hp": hp, "invulnerableUntilMs": 0}


func _knocked_out(id: int, squad: int, owner: int) -> Dictionary:
	var state := _player(id, squad, 0)
	state["knockout"] = {"cause": "bomb", "tick": 3, "bombId": 9, "ownerPlayerId": owner, "ownerSquadId": 1}
	return state


func _snapshot(tick: int, players: Array) -> Dictionary:
	return {"matchId": "check", "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50, "players": players.duplicate(true),
		"bombs": [], "explosions": [], "tileChanges": []}


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: ", what)
