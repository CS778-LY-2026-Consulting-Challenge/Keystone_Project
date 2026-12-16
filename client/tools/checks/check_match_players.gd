## Checks how the match view shows players from snapshots (#104): each player's character from the roster (#236), knocked-out players, the blink after a hit,
## players hidden on a shared tile, and a knockout during a step. It needs no server: it feeds snapshots straight
## to match.tscn, and one through the JSON checks in network/protocol_v0.gd (#103).
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_match_players.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const ArtStyle = preload("res://match/art_style.gd")
const PlayerView = preload("res://match/player/player.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")
## Loaded when the checks start, not preloaded: match.gd uses the Connection autoload, which does not exist yet
## while Godot compiles this script.
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(16, 12)

var _checks := 0
var _failures := 0


func _initialize() -> void:
	await _check_knockouts_and_blink()
	await _check_knockout_cleanup()
	await _check_hidden_player_blinks_on_marker()
	await _check_knockout_during_a_step()
	await _check_json_snapshot()
	await _check_characters()
	await _check_cover_stealth()
	await _check_snapshot_batch()
	if _failures == 0:
		print("All %d match player checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_knockouts_and_blink() -> void:
	var view := await _start_match(1, 4)
	var views := _views(view)

	# A server without combat sends no hp or invulnerableUntilMs: everyone is alive and nobody blinks.
	_apply(view, 1, [_player(1, 2, 2), _player(2, 3, 3), _player(3, 5, 5), _player(4, 5, 5)], false)
	for id: int in views:
		_check(not views[id].is_knocked_out() and not views[id].is_blinking(), "no hp: player %d alive, no blink" % id)
	_check(views[3].visible != views[4].visible, "two living players on one tile: one hidden")
	_check(_badges(view).size() == 1, "two living players on one tile: one badge")
	_check(views[1].z_index == 2 and views[2].z_index == 1 and views[3].z_index == 0, "living players: you, squad, others")
	var arrow: Node2D = views[1]._head_arrow
	var squad_arrow: Node2D = views[2]._head_arrow
	_check(arrow.is_visible_in_tree() and squad_arrow != null and squad_arrow.is_visible_in_tree()
		and views[3]._head_arrow == null and views[4]._head_arrow == null,
		"locator: you and your squadmate have an arrow over the head, rivals don't")
	_check((arrow.get_node("Fill") as Polygon2D).color.is_equal_approx(ArtStyle.SELF_COLOR)
		and (squad_arrow.get_node("Fill") as Polygon2D).color.is_equal_approx(ArtStyle.SQUAD_COLOR),
		"locator: your arrow is yellow and your squadmate's blue")
	_check(arrow.z_index > view._overlap_badges.z_index and not arrow.z_as_relative,
		"locator: draws above blasts, canopy and overlap badges")

	# 3 is knocked out on 4's tile, and 2 is hit with 1 s of invulnerability.
	_apply(view, 2, [_player(1, 2, 2), _player(2, 3, 3, 2, 100 + 1000), _player(3, 5, 5, 0), _player(4, 5, 5)])
	var down: PlayerView = views[3]
	_check(down.is_knocked_out(), "hp 0: knocked out")
	_check(is_equal_approx(down.modulate.a, ArtStyle.KNOCKED_OUT_OPACITY), "knocked out: faded")
	_check(_body(down).material != null, "knocked out: grey")
	_check(not down.get_node("NameLabel").visible, "knocked out: no name")
	_check(down.z_index == 0 and down.get_index() == 0, "knocked out: drawn under the living")
	_check(down.visible and views[4].visible, "knocked out and living on one tile: both shown")
	_check(_badges(view).is_empty(), "knocked out and living on one tile: no badge")

	var hit: PlayerView = views[2]
	_check(hit.is_blinking() and hit.is_processing(), "hit: blinking")
	_check(is_equal_approx(_body(hit).modulate.a, ArtStyle.BLINK_OPACITY), "hit: the blink starts dim")
	_check(not views[4].is_blinking(), "not hit: no blink")
	hit._process(ArtStyle.BLINK_PERIOD * 0.75)
	_check(is_equal_approx(_body(hit).modulate.a, 1.0), "blink: bright in the second half of a period")
	hit._process(ArtStyle.BLINK_PERIOD * 0.5)
	_check(is_equal_approx(_body(hit).modulate.a, ArtStyle.BLINK_OPACITY), "blink: dim again in the next period")

	# The next snapshot sets the time left again, without restarting the rhythm.
	var dimmed := hit.is_dimmed()
	_apply(view, 3, [_player(1, 2, 2), _player(2, 3, 3, 2, 1100), _player(3, 5, 5, 0), _player(4, 5, 5)])
	_check(hit.is_dimmed() == dimmed, "blink: a later snapshot keeps the rhythm")
	for i in 20:
		hit._process(0.05)
	_check(not hit.is_blinking() and not hit.is_processing(), "blink: ends with invulnerableUntilMs")
	_check(is_equal_approx(_body(hit).modulate.a, 1.0), "blink: opaque once it ends")

	# You are knocked out with a squadmate on your tile. Invulnerability never shows on the knocked-out.
	_apply(view, 4, [_player(1, 2, 2, 0, 5000), _player(2, 2, 2, 2), _player(3, 5, 5, 0), _player(4, 5, 5)])
	var me: PlayerView = views[1]
	_check(me.is_knocked_out() and not me.is_blinking(), "you knocked out: no blink")
	_check(me.z_index == 0 and me.get_index() == 0, "you knocked out: drawn under the living")
	_check(me.visible and views[2].visible, "squadmate on your tile: both shown")
	_check(not arrow.visible, "locator: hides on a knocked-out player")

	# Nothing brings a player back in protocol v0, but if something does, they look and sort as before.
	_apply(view, 5, [_player(1, 2, 2), _player(2, 2, 2, 2), _player(3, 5, 5, 0), _player(4, 5, 5)])
	_check(not me.is_knocked_out() and me.z_index == 2 and is_equal_approx(me.modulate.a, 1.0), "back: look restored")
	_check(_body(me).material == null and me.get_node("NameLabel").visible, "back: colour and name restored")
	_check(me.get_index() == view.get_node("Players").get_child_count() - 1, "back: drawn after the knocked-out")
	_check(me.visible != views[2].visible, "back: you and your squadmate share a tile again")
	_check(arrow.is_visible_in_tree(), "locator: visible on a shared tile while playing")
	me.set_invulnerable(1.0)
	_check(me.is_dimmed() and arrow.is_visible_in_tree() and arrow.modulate.a == 1.0,
		"locator: stays visible while the body blinks")
	me.set_knocked_out(true)
	me.set_ghost_state(true, false)
	var old_y := arrow.position.y
	me._process(0.4)
	_check(arrow.is_visible_in_tree() and arrow.position.y < old_y, "locator: follows the local ghost's hover")
	me.set_ghost_state(false, true)
	_check(not arrow.visible, "locator: disappears when the local ghost starts spectating")
	view.free()


func _check_knockout_cleanup() -> void:
	var view := await _start_match(2, 4)
	var views := _views(view)
	var players := [_player(1, 2, 2), _player(2, 3, 3, 0), _player(3, 5, 5, 0), _player(4, 7, 7)]
	_apply(view, 1, players)
	_check(views[2].visible and views[3].visible, "knockout cleanup: both markers appear on intact ground before the warning")

	var index := 3 * MAP_SIZE.x + 3
	var collapsed := ".".repeat(index) + "~" + ".".repeat(MAP_SIZE.x * MAP_SIZE.y - index - 1)
	# A full sync can arrive at the same tick as a delta that the client has already applied.
	_check(view.apply_snapshot({
		"matchId": "check", "tick": 1, "elapsedMs": 50, "players": players, "fullTiles": collapsed,
	}), "knockout cleanup: same-tick full map applies")
	_check(not views[2].is_visible_in_tree() and views[3].is_visible_in_tree(),
		"knockout cleanup: hides the marker only on the collapsed tile")
	var self_marker_found := false
	for dot: Dictionary in view._map_overlay._dots:
		self_marker_found = self_marker_found or dot.color == ArtStyle.SELF_COLOR
	_check(not self_marker_found, "knockout cleanup: removes the local marker from the minimap on the full sync")

	_check(view.apply_snapshot({
		"matchId": "check", "tick": 2, "elapsedMs": 100, "finalStage": true, "players": players,
	}), "knockout cleanup: final warning applies with ghosts disabled")
	_check(not views[2].is_visible_in_tree() and not views[3].is_visible_in_tree(),
		"knockout cleanup: existing markers disappear even on intact ground at the final warning")
	_check(views[1].is_visible_in_tree() and views[4].is_visible_in_tree(),
		"knockout cleanup: the living stay visible")
	players[3] = _player(4, 7, 7, 0)
	_check(view.apply_snapshot({
		"matchId": "check", "tick": 3, "elapsedMs": 150, "players": players,
		"result": {"winnerSquadId": 1, "reason": "last_squad"},
	}), "knockout cleanup: result with another knockout applies")
	view._process(0.016)
	_check(not views[4].is_visible_in_tree() and views[1].is_visible_in_tree(),
		"knockout cleanup: a later knockout leaves no marker and the spectator keeps seeing the survivor")
	view.free()


## A squadmate drops a bomb and stays on it, on your tile: they are hit and hidden under you (you are drawn on top),
## so their blink shows on their overlap marker.
func _check_hidden_player_blinks_on_marker() -> void:
	var view := await _start_match(1, 2)
	var views := _views(view)
	_apply(view, 1, [_player(1, 4, 4), _player(2, 4, 4, 2, 50 + 1000)])
	var mate: PlayerView = views[2]
	_check(views[1].visible and not mate.visible, "shared tile: you on top, squadmate hidden")
	_check(mate.is_blinking(), "hidden and hit: blinking")
	_check(_orbiter(view).get("dimmed") == true, "hidden and hit: marker starts dim")

	mate._process(ArtStyle.BLINK_PERIOD * 0.75)
	view._process(0.0)
	_check(_orbiter(view).get("dimmed") == false, "hidden and hit: marker bright in the second half")
	mate._process(ArtStyle.BLINK_PERIOD * 0.5)
	view._process(0.0)
	_check(_orbiter(view).get("dimmed") == true, "hidden and hit: marker dim again")

	for i in 25:
		mate._process(0.05)
	view._process(0.0)
	_check(_orbiter(view).get("dimmed") == false, "blink over: marker back to normal")
	view.free()


## The server moves players before it resolves blasts, so one snapshot can step a player onto a tile and knock
## them out there. They stand there at once, without walking.
func _check_knockout_during_a_step() -> void:
	var view := await _start_match(1, 2)
	var views := _views(view)
	_apply(view, 1, [_player(1, 2, 2), _player(2, 6, 6)])
	_apply(view, 2, [_player(1, 2, 2), _player(2, 7, 6, 0)])
	var down: PlayerView = views[2]
	var map: Node = view.get_node("Map")
	_check(down.position == map.tile_center(Vector2i(7, 6)), "knocked out during a step: on the new tile")
	_check(not down.is_sliding(), "knocked out during a step: not sliding")
	_check(str(_body(down).animation).begins_with("idle_"), "knocked out during a step: standing, not walking")
	down._process(0.016)
	_check(not down.is_processing(), "knocked out during a step: no per-frame work left")
	view.free()


## A JSON snapshot keeps hp, invulnerableUntilMs, knockout and elapsedMs through ProtocolV0's checks.
func _check_json_snapshot() -> void:
	var view := await _start_match(1, 2)
	var views := _views(view)
	var message: Dictionary = JSON.parse_string(JSON.stringify({
		"v": 0, "type": "snapshot", "matchId": "check", "tick": 40, "ackSeq": 0, "elapsedMs": 2000,
		"players": [
			{"playerId": 1, "squadId": 1, "x": 2, "y": 2, "facing": "down", "hp": 2, "invulnerableUntilMs": 2600},
			{"playerId": 2, "squadId": 2, "x": 3, "y": 3, "facing": "up", "hp": 0, "invulnerableUntilMs": 1500,
				"knockout": {"cause": "bomb", "tick": 30, "bombId": 1, "ownerPlayerId": 1, "ownerSquadId": 1}},
		],
		"bombs": [], "explosions": [], "tileChanges": [],
	}))
	_check(ProtocolV0.decode_fields(message, MAP_SIZE), "JSON snapshot: valid")
	_check(view.apply_snapshot(message), "JSON snapshot: applied")
	_check(views[1].is_blinking() and not views[1].is_knocked_out(), "JSON snapshot: hit player blinks")
	_check(views[2].is_knocked_out() and not views[2].is_blinking(), "JSON snapshot: knocked out")
	view.free()


## Every player is drawn as their roster character, you and your squad included, and keeps the side ring and
## name colour. A missing or unknown character keeps the default sprite, and a knocked-out character turns grey.
func _check_characters() -> void:
	var characters := {1: "knight", 2: "mask_frog", 3: "knight", 4: "not-a-character"}
	var view := await _start_match(1, 5, characters)
	var views := _views(view)
	_apply(view, 1, [_player(1, 2, 2), _player(2, 3, 3), _player(3, 4, 4), _player(4, 5, 5), _player(5, 6, 6, 0)])
	var knight := _body(views[1]).sprite_frames
	_check(knight != null and knight.has_animation("walk_left") and knight.get_frame_count("walk_left") == 4,
		"character: four walk frames per facing")
	_check(knight.get_frame_count("idle_up") == 1, "character: one standing frame per facing")
	_check((knight.get_frame_texture("idle_down", 0) as AtlasTexture).atlas.resource_path.ends_with("characters/knight.png"),
		"character: drawn from its sheet")
	_check(_body(views[3]).sprite_frames == knight, "same character: same sprites, you and an enemy alike")
	_check(_body(views[2]).sprite_frames != knight, "different character: different sprites")
	var defaults: SpriteFrames = views[4].others
	_check(_body(views[4]).sprite_frames == defaults, "unknown character: default sprites")
	_check(_body(views[5]).sprite_frames == defaults, "no character: default sprites")
	_check(views[1].get_side() == ArtStyle.Side.SELF and views[2].get_side() == ArtStyle.Side.SQUAD
		and views[3].get_side() == ArtStyle.Side.OTHER_SQUAD, "character: sides still told apart by ring and name")
	_apply(view, 2, [_player(1, 2, 2), _player(2, 3, 3), _player(3, 4, 4, 0), _player(4, 5, 5), _player(5, 6, 6, 0)])
	_check(views[3].is_knocked_out() and _body(views[3]).material != null, "knocked-out character: grey")
	view.free()


## Cover terrain ("g") conceals living rivals beyond Manhattan distance 2 while showing self and squadmates translucent (#289).
func _check_cover_stealth() -> void:
	var terrain := PackedStringArray()
	for y in range(MAP_SIZE.y):
		var row := ""
		for x in range(MAP_SIZE.x):
			row += "g" if (y == 5 and x in [2, 3, 10, 12]) else "."
		terrain.append(row)
	var view := await _start_match(1, 4, {}, "".join(terrain))
	var views := _views(view)
	var overhang := Sprite2D.new()
	view._map.add_child(overhang)
	view._map._overhangs[Vector2i(10, 5)] = overhang

	# Self (1) on cover (2,5), squadmate (2) on cover (3,5), two rivals (3,4) stacked on cover (10,5), bomb on (10,5).
	_check(view.apply_snapshot({
		"matchId": "check", "tick": 1, "ackSeq": 0, "elapsedMs": 50,
		"players": [_player(1, 2, 5), _player(2, 3, 5), _player(3, 10, 5), _player(4, 10, 5)],
		"bombs": [{"bombId": 1, "x": 10, "y": 5, "fuseRemainingMs": 2000, "fuseDurationMs": 2500, "blastRange": 1}],
		"explosions": [], "tileChanges": [],
	}), "cover: initial snapshot applied")
	_check(views[1].visible and views[1].is_in_cover() and is_equal_approx(views[1].modulate.a, ArtStyle.COVER_OPACITY),
		"cover: local player visible with stealth opacity")
	_check(views[2].visible and views[2].is_in_cover() and is_equal_approx(views[2].modulate.a, ArtStyle.COVER_OPACITY),
		"cover: squadmate visible with stealth opacity")
	_check(not views[3].visible and views[3].is_hidden_in_cover(), "cover: distant rival 3 hidden")
	_check(not views[4].visible and views[4].is_hidden_in_cover(), "cover: distant rival 4 hidden")
	_check(_badges(view).is_empty(), "cover: hidden stacked rivals produce no overlap badge")
	_check(not view._map._faded.has(overhang), "cover: hidden rivals do not fade overhangs")
	_check(view._bomb_views.size() == 1, "cover: bomb placed inside cover stays visible")

	# Distance 3 (7,5 -> 10,5) keeps rivals hidden; distance 2 (8,5 -> 10,5) reveals them and restores overlap badge.
	# Move by >1 tile between discrete test snapshots so the local predictor places the player at once.
	_apply(view, 2, [_player(1, 7, 5), _player(2, 3, 5), _player(3, 10, 5), _player(4, 10, 5)])
	_check(not views[1].is_in_cover() and is_equal_approx(views[1].modulate.a, 1.0), "cover: leaving cover restores opacity")
	_check(not views[3].visible and not views[4].visible, "cover: distance 3 still hides rivals")
	_apply(view, 3, [_player(1, 2, 5), _player(2, 3, 5), _player(3, 10, 5), _player(4, 10, 5)])
	_apply(view, 4, [_player(1, 8, 5), _player(2, 3, 5), _player(3, 10, 5), _player(4, 10, 5)])
	_check(not views[3].is_hidden_in_cover() and not views[4].is_hidden_in_cover(), "cover: distance 2 reveals rivals")
	_check(views[3].visible != views[4].visible and _badges(view).size() == 1, "cover: revealed stacked rivals show overlap badge")
	_check(view._map._faded.has(overhang), "cover: revealed rivals fade overhangs")

	# Squadmate at distance 2 (10,7) reveals rivals even when local player is far away at (2,5).
	_apply(view, 5, [_player(1, 2, 5), _player(2, 10, 7), _player(3, 10, 5), _player(4, 10, 5)])
	_check(not views[3].is_hidden_in_cover() and not views[4].is_hidden_in_cover(), "cover: nearby squadmate reveals rivals")

	# Knocked-out non-ghost squadmate at distance 2 does NOT reveal rivals; active ghost squadmate DOES reveal rivals.
	_apply(view, 6, [_player(1, 2, 5), _player(2, 10, 7, 0), _player(3, 10, 5), _player(4, 10, 5)])
	_check(not views[3].visible and views[3].is_hidden_in_cover(), "cover: knocked-out non-ghost squadmate does not spot")
	_check(view.apply_snapshot({
		"matchId": "check", "tick": 7, "ackSeq": 0, "elapsedMs": 350,
		"players": [_player(1, 2, 5), _player(2, 10, 7, 0), _player(3, 10, 5), _player(4, 10, 5)],
		"ghostStates": {2: {"playerId": 2, "mode": "ghost", "wasGhost": true}},
		"bombs": [], "explosions": [], "tileChanges": [],
	}), "cover: squadmate ghost snapshot applied")
	_check(not views[3].is_hidden_in_cover() and not views[4].is_hidden_in_cover(), "cover: active ghost squadmate reveals rivals")

	# Active local ghost at distance 2 also reveals rivals.
	_check(view.apply_snapshot({
		"matchId": "check", "tick": 8, "ackSeq": 0, "elapsedMs": 400,
		"players": [_player(1, 8, 5, 0), _player(2, 3, 5, 0), _player(3, 10, 5), _player(4, 10, 5)],
		"ghostStates": {1: {"playerId": 1, "mode": "ghost", "wasGhost": true}},
		"bombs": [], "explosions": [], "tileChanges": [],
	}), "cover: local ghost snapshot applied")
	_check(not views[3].is_hidden_in_cover() and not views[4].is_hidden_in_cover(), "cover: active local ghost reveals rivals")

	# Spectating a rival in cover reveals them; exiting spectator mode hides them immediately without a new snapshot.
	_check(view.apply_snapshot({
		"matchId": "check", "tick": 9, "ackSeq": 0, "elapsedMs": 450,
		"players": [_player(1, 2, 5, 0), _player(2, 3, 5, 0), _player(3, 10, 5), _player(4, 10, 5)],
		"ghostStates": {},
		"bombs": [], "explosions": [], "tileChanges": [],
	}), "cover: knocked-out spectator setup applied")
	_check(not views[3].visible and views[3].is_hidden_in_cover(), "cover: rival hidden before spectating")
	view._results._spectate.button_pressed = true
	view._process(0.016)
	_check(not views[3].is_hidden_in_cover() and not views[4].is_hidden_in_cover(), "cover: spectated rival in cover is revealed")
	view._results._spectate.button_pressed = false
	view._process(0.016)
	_check(not views[3].visible and views[3].is_hidden_in_cover(), "cover: exiting spectator mode hides rival immediately")

	# Knocked-out rival and active ghost rival are never concealed by cover while living rival stays hidden.
	_apply(view, 10, [_player(1, 2, 5), _player(2, 3, 5), _player(3, 10, 5, 0), _player(4, 10, 5)])
	_check(views[3].visible and not views[3].is_hidden_in_cover(), "cover: knocked-out rival stays visible")
	_check(not views[4].visible and views[4].is_hidden_in_cover(), "cover: living rival stays hidden")
	_check(view.apply_snapshot({
		"matchId": "check", "tick": 11, "ackSeq": 0, "elapsedMs": 550,
		"players": [_player(1, 2, 5), _player(2, 3, 5), _player(3, 10, 5, 0), _player(4, 10, 5)],
		"ghostStates": {3: {"playerId": 3, "mode": "ghost", "wasGhost": true}},
		"bombs": [], "explosions": [], "tileChanges": [],
	}), "cover: ghost snapshot applied")
	_check(views[3].visible and views[3].is_ghost() and not views[3].is_hidden_in_cover(),
		"cover: active ghost rival is not concealed")

	# Collapsing cover tile (10,5) reveals rival 4; match finish reveals rival 4 on another intact cover tile (12,5).
	_check(view.apply_snapshot({
		"matchId": "check", "tick": 12, "ackSeq": 0, "elapsedMs": 600,
		"players": [_player(1, 2, 5), _player(2, 3, 5), _player(3, 10, 5, 0), _player(4, 10, 5)],
		"bombs": [], "explosions": [], "tileChanges": [{"x": 10, "y": 5, "tile": "~"}],
	}), "cover: collapse snapshot applied")
	_check(views[4].visible and not views[4].is_hidden_in_cover(), "cover: collapsed cover reveals rival")

	var final_players := [_player(1, 2, 5), _player(2, 3, 5), _player(3, 12, 5, 0), _player(4, 12, 5)]
	_apply(view, 13, final_players)
	_check(not views[4].visible and views[4].is_hidden_in_cover(), "cover: rival in intact cover (12,5) hidden before finish")
	_check(views[3].visible and not views[3].is_hidden_in_cover(), "cover: a knockout marker on intact cover is visible before finish")
	_check(view.apply_snapshot({
		"matchId": "check", "tick": 14, "ackSeq": 0, "elapsedMs": 700,
		"players": final_players,
		"result": {"winnerSquadId": 1, "reason": "time_limit"},
		"bombs": [], "explosions": [], "tileChanges": [],
	}), "cover: finish snapshot applied")
	_check(views[4].visible and not views[4].is_hidden_in_cover(), "cover: match finish reveals hidden rivals")
	_check(not views[3].visible, "cover: match finish removes a knockout marker from the same tile")
	view.free()


## Starts a match on an open MAP_SIZE map with players 1 to player_count, where you are you_id and players 1 and 2
## share squad 1. characters maps playerId to the roster's optional character.
func _start_match(you_id: int, player_count: int, characters := {}, terrain := "") -> Node2D:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	var roster: Array[Dictionary] = []
	for id in range(1, player_count + 1):
		roster.append({"playerId": id, "squadId": _squad(id), "displayName": "p%d" % id})
		if characters.has(id):
			roster.back()["character"] = characters[id]
	var map_data := {
		"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y),
	}
	if not terrain.is_empty():
		map_data["terrain"] = terrain
	view.start_match({"matchId": "check", "tick": 0, "map": map_data, "roster": roster}, you_id)
	return view


func _apply(view: Node2D, tick: int, players: Array, combat := true) -> void:
	var snapshot := {"matchId": "check", "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50, "players": players,
		"bombs": [], "explosions": [], "tileChanges": []}
	if not combat:
		for player: Dictionary in players:
			player.erase("hp")
			player.erase("invulnerableUntilMs")
	_check(view.apply_snapshot(snapshot), "snapshot %d applied" % tick)


## A snapshot player. hp 0 adds a knockout record, as the server does.
func _player(id: int, x: int, y: int, hp := 3, invulnerable_until_ms := 0) -> Dictionary:
	var player := {"playerId": id, "squadId": _squad(id), "x": x, "y": y, "facing": "down", "hp": hp,
		"invulnerableUntilMs": invulnerable_until_ms}
	if hp == 0:
		player["knockout"] = {"cause": "bomb", "tick": 0, "bombId": 1, "ownerPlayerId": 4, "ownerSquadId": 4}
	return player


func _squad(id: int) -> int:
	return 1 if id <= 2 else id


func _views(view: Node2D) -> Dictionary:
	return view._player_views


func _badges(view: Node2D) -> Array:
	return view._overlap_badges._badges


func _orbiter(view: Node2D) -> Dictionary:
	var badges := _badges(view)
	if badges.size() != 1 or badges[0].orbiters.size() != 1:
		return {}
	return badges[0].orbiters[0]


func _body(player: Node) -> AnimatedSprite2D:
	return player.get_node("Body")


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: " + what)


class BatchConnection:
	extends "res://network/connection.gd"

	var applied: Array = []

	func snapshot_applied(tick: int, full_map: bool, has_tile_changes: bool) -> void:
		applied.append([tick, full_map, has_tile_changes])
		super.snapshot_applied(tick, full_map, has_tile_changes)


class BatchSounds:
	extends "res://audio/sound_effects.gd"

	var calls: Array[String] = []

	func play(sound: Sound, _volume_offset_db := 0.0, _pitch_scale := 1.0) -> bool:
		calls.append(Sound.keys()[sound])
		return true


func _check_snapshot_batch() -> void:
	var connection := root.get_node("Connection")
	var original: Script = connection.get_script()
	connection.set_script(BatchConnection)
	connection.set_process(false)
	connection.player_id = 1
	var main: Node = load("res://main/main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	var roster: Array[Dictionary] = []
	for id in range(1, 4):
		roster.append({"playerId": id, "squadId": _squad(id), "displayName": "p%d" % id})
	main._on_message_received({"type": "match_start", "matchId": "batch", "tick": 0,
		"map": {"width": 12, "height": 12}, "roster": roster})
	var initial := {"matchId": "batch", "tick": 0, "mapBaseTick": 0, "fullTiles": ".".repeat(144),
		"players": [_player(1, 2, 2), _player(2, 3, 3), _player(3, 5, 5)]}
	var opening: Array[Dictionary] = [{"matchId": "batch", "tick": 0}, initial]
	connection.snapshots_received.emit(opening)
	var view: Node2D = main._match_view
	_check(connection.applied == [[0, true, false]], "batch: pending match opens at the first full map")
	_check(view._active_remote_ids.is_empty(), "batch: settled remote players do not need sampling")
	connection.applied.clear()
	var original_sounds := root.get_node("SoundEffects")
	original_sounds.name = "OriginalSounds"
	var sounds := BatchSounds.new()
	sounds.name = "SoundEffects"
	root.add_child(sounds)
	var batch: Array[Dictionary] = []
	for tick in range(1, 7):
		var rival := _player(3, 5, 5, 0 if tick >= 4 else 3)
		if tick >= 4:
			rival.knockout.ownerPlayerId = 1
		var snapshot := {"matchId": "batch", "tick": tick, "elapsedMs": tick * 50, "mapBaseTick": tick - 1,
			"players": [_player(1, 2, 2, 2 if tick == 1 else 3), _player(2, 4 if tick < 5 else 5, 3), rival]}
		match tick:
			1:
				snapshot.tileChanges = {0: "~", 64: "k"}
			2:
				snapshot.fullTiles = ".".repeat(64) + "k" + ".".repeat(79)
			3:
				snapshot.explosions = [{"explosionId": 11, "cells": [Vector2i(3, 2)]}]
			4:
				snapshot.tileChanges = {53: "b"}
			5:
				snapshot.tileChanges = {1: "~", 2: "~"}
		batch.append(snapshot)
	connection.snapshots_received.emit(batch)
	_check(connection.applied == [[6, true, true]], "batch: one application at newest tick with both map flags")
	_check(view._local_hp == 3 and sounds.calls.slice(0, 2) == ["HIT", "HEAL"], "batch: hit and heal in order")
	for event in ["KNOCKOUT", "BOMB_EXPLODE", "POWER_UP", "COLLAPSE_FALL"]:
		_check(sounds.calls.count(event) == 1, "batch: one " + event)
	var map: Node2D = view.get_node("Map")
	_check(not map.is_collapsed_at(map.tile_center(Vector2i.ZERO)) and map.is_collapsed_at(map.tile_center(Vector2i.RIGHT)),
		"batch: full map replaces earlier deltas and keeps the later wave")
	_check(view._player_views[3].is_knocked_out() and not map.power_up_icon(Vector2i(5, 4)).visible,
		"batch: remote knockout and flying drop")
	_check(not map.power_up_icon(Vector2i(4, 5)).visible, "batch: earlier drop survives a full map")
	_check(view._map_overlay._upload_pending and view._overlaps_dirty, "batch: defer texture and overlap work")
	_check(view._active_remote_ids == [2], "batch: sample the moving remote but skip the knockout")
	var slides: Array = view._remote_interpolator._players[2].slides
	_check(slides.size() == 2 and slides[0].to == slides[1].from and view._followers[2].position == Vector2(3, 3),
		"batch: adjacent steps stay buffered without teleporting")
	_check(not view.apply_snapshot(batch.back()), "batch: duplicate tick ignored")
	var terminal: Dictionary = batch.back().duplicate(true)
	terminal.tick = 7
	terminal.result = {"winnerSquadId": 1, "reason": "last_squad"}
	var after := {"matchId": "batch", "tick": 8, "players": []}
	var end: Array[Dictionary] = [terminal, after]
	connection.snapshots_received.emit(end)
	_check(view._match_finished and connection.applied.back()[0] == 7, "batch: stop at the first result")
	# The first burst of a match can contain a knockout before any player node exists.
	main._close_match()
	main._on_message_received({"type": "match_start", "matchId": "batch", "tick": 0,
		"map": {"width": 12, "height": 12}, "roster": roster})
	sounds.calls.clear()
	batch.push_front(initial)
	connection.snapshots_received.emit(batch)
	_check(sounds.calls.count("KNOCKOUT") == 1 and sounds.calls.count("HEAL") == 1,
		"batch: opening burst preserves a knockout and healing before the first draw")
	# The victim first enters our AOI already knocked out, one tick before the batch ends.
	main._close_match()
	main._on_message_received({"type": "match_start", "matchId": "batch", "tick": 0,
		"map": {"width": 12, "height": 12}, "roster": roster})
	initial.players.pop_back()
	initial.aliveIds = [1, 2, 3]
	initial.fullEntityState = true
	var first: Array[Dictionary] = [initial]
	connection.snapshots_received.emit(first)
	view = main._match_view
	_check(not view._player_views.has(3), "AOI: the distant victim has no view")
	sounds.calls.clear()
	var victim := _player(3, 5, 5, 0)
	victim.knockout.merge({"tick": 1, "ownerPlayerId": 1, "ownerSquadId": 1}, true)
	var credited: Array[Dictionary] = []
	for tick in [1, 2]:
		credited.append({"matchId": "batch", "tick": tick, "elapsedMs": tick * 50, "mapBaseTick": 0,
			"aliveIds": [1, 2], "fullEntityState": false, "players": initial.players + [victim]})
	connection.snapshots_received.emit(credited)
	_check(view._hud._streak == 1 and sounds.calls.count("KNOCKOUT") == 1,
		"AOI: celebrate and sound an unseen victim's knockout once at batch end")
	sounds.free()
	original_sounds.name = "SoundEffects"
	main.queue_free()
	await process_frame
	connection.set_script(original)
