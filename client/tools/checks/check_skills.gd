## Checks class skills on the client (#430): Q in input messages, the skills section of binary version 9, skill_hit
## messages, the skill button, the skill effects on players, and that a frozen player sends no movement.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_skills.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const SnapshotCodec = preload("res://network/snapshot_codec.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")
const SKILL_BUTTON_SCENE := preload("res://match/hud/skill_button.tscn")
const PLAYER_SCENE := preload("res://match/player/player.tscn")

## A version 9 frame from server/src/snapshot-codec.js on a 12x10 map, one tick after three squadmates pressed Q: a
## Nugget whose head flies 3 tiles right with a Mushy riding it (so a shield), and a Hothead about to go off. SKILLS is
## what shared/snapshot-reader.js decodes their skill fields to.
const HEX := "0901000000010000000000000008030700040003000301040003000302080006000100000000000000000000000000ae930400000000000000ff0000000000000082401fc8000300010400007017000002011027f401000003"
const ROSTER := [[162165445266904, 172124981890233], [158882307337058, 172124981890233], [115897397406675, 172124981890233]]
const SKILLS := '[{"readyInMs":8000,"state":"flying","stateMs":200,"x":7,"y":3,"shield":true},{"readyInMs":0,"state":"riding","stateMs":6000,"hostPlayerId":162165445266904},{"readyInMs":10000,"state":"armed","stateMs":500}]'

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_check_input()
	_check_frame()
	_check_skill_hit()
	_check_sounds()
	await _check_button()
	await _check_player_effects()
	await _check_frozen_input()
	await _check_parasite_blind()
	if _failures == 0:
		print("All %d skill checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_input() -> void:
	var message := ProtocolV0.build_input(3, "left", false, false, false, "", -1, true)
	_check(message.get("skill") == true, "input: Q adds skill: true")
	_check(not ProtocolV0.build_input(4, "left", false).has("skill"), "input: no skill field without Q")


func _check_frame() -> void:
	var roster := _roster(ROSTER)
	var packet := HEX.hex_decode()
	var snapshot := SnapshotCodec.decode(packet, roster, Vector2i(12, 10))
	_check(not snapshot.is_empty(), "frame: a version 9 frame with flag 8 decodes")
	if snapshot.is_empty():
		return
	var skills := []
	for player: Dictionary in snapshot.players:
		skills.append(player.get("skill", {}))
	_check(JSON.parse_string(JSON.stringify(skills)) == JSON.parse_string(SKILLS),
		"frame: skills decode as the JavaScript reader does")
	# Without flag 8 the last byte is the curse count: here the frame no longer parses, which shows the flag is read.
	var unflagged := packet.duplicate()
	unflagged[13] = unflagged[13] & ~SnapshotCodec.AOI_SKILLS
	_check(SnapshotCodec.decode(unflagged, roster, Vector2i(12, 10)).get("players", [{}])[0].get("skill") == null,
		"frame: without flag 8 nobody has a skill field")
	var bad := packet.duplicate()
	bad[bad.size() - 1 - 3 * SnapshotCodec.SKILL_ENTRY_BYTES + 1] = 9
	_check(SnapshotCodec.decode(bad, roster, Vector2i(12, 10)).is_empty(), "frame: an unknown skill state is rejected")
	var kept := {}
	snapshot["elapsedMs"] = 50
	SnapshotCodec.keep_aoi_entities(kept, snapshot, 172124981890233, {})
	var next := snapshot.duplicate(true)
	next["players"] = [snapshot.players[2]] as Array[Dictionary]
	next["fullEntityState"] = false
	next["elapsedMs"] = 100
	SnapshotCodec.keep_aoi_entities(kept, next, 172124981890233, {})
	var kept_nugget: Array = next.players.filter(func(player: Dictionary) -> bool:
		return int(player.playerId) == ROSTER[0][0])
	_check(kept_nugget.size() == 1 and not kept_nugget[0].has("skill"), "frame: a kept player keeps no skill")


func _check_skill_hit() -> void:
	var good := {"type": "skill_hit", "matchId": "m", "tick": 4,
		"hits": [{"skill": "self_destruct", "attackerPlayerId": 7, "hp": 2}]}
	_check(ProtocolV0.decode_fields(good.duplicate(true), Vector2i(10, 10)), "skill_hit: a valid message is accepted")
	var bad := good.duplicate(true)
	bad.hits[0].erase("skill")
	_check(not ProtocolV0.decode_fields(bad, Vector2i(10, 10)), "skill_hit: a hit without a skill is rejected")


func _check_sounds() -> void:
	var sounds: Dictionary = load("res://audio/sound_effects.gd").SKILL_SOUNDS
	for state: String in ["armed", "flying", "hidden", "riding", "holding"]:
		_check(sounds.has(state), "sound: the %s state has a sound" % state)


func _check_button() -> void:
	var button := SKILL_BUTTON_SCENE.instantiate() as SkillButton
	root.add_child(button)
	await process_frame
	_check(not button.visible, "button: hidden until a class is set")
	button.set_player_class("ninja_blue")
	_check(not button.visible, "button: hidden for a character that is not a class")
	button.set_player_class("pot")
	_check(button.visible and button.is_ready() and button.status_text() == "Ready", "button: a class shows its skill, ready")
	button.set_skill({"readyInMs": 0, "state": "hidden", "stateMs": 1500})
	_check(button.status_text() == "In the pot 2s · Q to come out", "button: Lid down says how to come out")
	button.set_player_class("mushy")
	button.set_skill({"readyInMs": 0, "state": "riding", "stateMs": 0, "hostPlayerId": 2})
	_check(button.status_text() == "Riding · Q to hop off", "button: a ride with no time limit shows no time")
	button.set_skill({"readyInMs": 3000})
	_check(button.status_text() == "Ready in 3.0s" and not button.is_ready(), "button: a cooldown counts down")
	button._process(1.0)
	_check(button.status_text() == "Ready in 2.0s", "button: the countdown runs between snapshots")
	button.set_active(false)
	_check(not button.visible, "button: hides while you can't play")
	button.free()


func _check_player_effects() -> void:
	var player := PLAYER_SCENE.instantiate()
	root.add_child(player)
	await process_frame
	player.set_skill({"readyInMs": 0, "state": "hidden", "stateMs": 1000})
	_check(player.has_skill_effect_visible() and player.get_skill_state() == "hidden", "player: Pot in the pot is drawn")
	player.set_skill({"readyInMs": 0, "state": "riding", "stateMs": 1000, "hostPlayerId": 3})
	_check(not player.has_skill_effect_visible() and player.get_skill_state() == "riding",
		"player: a rider needs no effect, only lift")
	player.set_skill({"readyInMs": 0, "shield": true})
	_check(player.has_skill_effect_visible(), "player: a shield is drawn")
	player.set_knocked_out(true)
	player.set_skill({"readyInMs": 0, "state": "armed", "stateMs": 300})
	_check(not player.has_skill_effect_visible(), "player: nothing shows on a knocked-out player")
	player.free()


func _check_frozen_input() -> void:
	var handler: Node = load("res://match/input_handler.gd").new()
	root.add_child(handler)
	await process_frame
	handler._held_keys[KEY_D] = "right"
	_check(handler._current_move() == "right", "frozen: a held key moves you")
	handler.set_frozen(true)
	_check(handler._current_move() == "none" and handler._current_move2() == "none", "frozen: no movement while frozen")
	handler.set_frozen(false)
	_check(handler._current_move() == "right", "frozen: the held key counts again afterwards")
	handler.free()


## A rival's Mushy on your head darkens your view only when match_start.parasiteViewTiles is set; a squadmate's never.
func _check_parasite_blind() -> void:
	const YOU := 1
	const MATE := 2
	const RIVAL := 3
	for view_tiles: int in [0, 1]:
		var view: Node2D = (load("res://match/match.tscn") as PackedScene).instantiate()
		root.add_child(view)
		await process_frame
		var start := {"matchId": "blind", "tick": 0, "map": {"width": 9, "height": 9, "tiles": ".".repeat(81)},
			"roster": [{"playerId": YOU, "squadId": 1, "displayName": "you"},
				{"playerId": MATE, "squadId": 1, "displayName": "mate", "character": "mushy"},
				{"playerId": RIVAL, "squadId": 2, "displayName": "rival", "character": "mushy"}]}
		if view_tiles > 0:
			start["parasiteViewTiles"] = view_tiles
		view.start_match(start, YOU)
		var rider := func(id: int, on_you: bool) -> Dictionary:
			var state := {"playerId": id, "x": 4, "y": 4, "facing": "down", "hp": 3}
			if on_you:
				# A step behind its host, as interpolation can leave it: the client draws it on the host anyway.
				state["x"] = 5
				state["skill"] = {"readyInMs": 0, "state": "riding", "stateMs": 5000, "hostPlayerId": YOU}
			return state
		var tick := [0]
		var apply := func(mate_on: bool, rival_on: bool) -> void:
			tick[0] += 1
			view.apply_snapshot({"matchId": "blind", "tick": tick[0], "ackSeq": 0, "elapsedMs": tick[0] * 50,
				"bombs": [], "explosions": [], "tileChanges": [], "players": [
					{"playerId": YOU, "x": 4, "y": 4, "facing": "down", "hp": 3}, rider.call(MATE, mate_on),
					rider.call(RIVAL, rival_on)]})
		apply.call(true, false)
		_check(not view.is_parasite_blind(), "view %d: a squadmate's Mushy leaves your view alone" % view_tiles)
		apply.call(false, true)
		_check(view.is_parasite_blind() == (view_tiles > 0),
			"view %d: a rival's Mushy %s" % [view_tiles, "darkens your view" if view_tiles > 0 else "changes nothing"])
		for frame in 3:
			await process_frame
		var rival_view: Node2D = view._player_views[RIVAL]
		var your_view: Node2D = view._player_views[YOU]
		_check(rival_view.visible and rival_view.position == your_view.position,
			"view %d: the rider shows, drawn on its host" % view_tiles)
		if view_tiles > 0:
			var tile_px := float(view.get_node("Map").tile_size().x)
			_check(is_equal_approx(view._parasite_blind.light_radius(), 1.5 * tile_px), "you see one tile around yours")
		apply.call(false, false)
		_check(not view.is_parasite_blind(), "view %d: the view clears when the rival gets off" % view_tiles)
		view.queue_free()
		await process_frame


func _roster(entries: Array) -> Array[Dictionary]:
	var roster: Array[Dictionary] = []
	for entry: Array in entries:
		roster.append({"playerId": entry[0], "squadId": entry[1]})
	return roster


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAILED: %s" % what)
