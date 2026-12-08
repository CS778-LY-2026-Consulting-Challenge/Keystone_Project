## Checks the spill of power-ups a knocked-out player drops (#270): which new power-up tiles count as drops, the
## effect that flies them from the fallen player, the map icons it hides until they land, and clean-up.
## Run from the repo root:
##   godot --headless --path client --script res://tools/checks/check_power_up_drops.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const MATCH_SCENE_PATH := "res://match/match.tscn"
const PowerUpDropEffect = preload("res://match/knockout/power_up_drop_effect.gd")

const MAP_SIZE := Vector2i(10, 10)

var _checks := 0
var _failures := 0


func _initialize() -> void:
	await _check_drops()
	await _check_pick_up_in_flight()
	await _check_shield_dropped()
	if _failures == 0:
		print("All %d power-up drop checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_drops() -> void:
	var view := await _start()
	var map: Node2D = view.get_node("Map")
	var me := _player(1, 1, 0, 0)
	var rival := _player(2, 2, 5, 5)
	_check(view.apply_snapshot(_snapshot(1, [me, rival], [])), "first snapshot applied")
	_check(_effects(view).is_empty(), "no spill before a knockout")

	rival["hp"] = 0
	rival["knockout"] = {"cause": "bomb", "tick": 2, "bombId": 1, "ownerPlayerId": 1, "ownerSquadId": 1}
	var changes: Array = [{"x": 5, "y": 3, "tile": "b"}, {"x": 4, "y": 4, "tile": "k"}, {"x": 2, "y": 0, "tile": "r"}]
	_check(view.apply_snapshot(_snapshot(2, [me, rival], changes)), "knockout snapshot applied")
	var effects := _effects(view)
	_check(effects.size() == 1, "one spill for the fallen player")
	if effects.size() != 1:
		view.queue_free()
		await process_frame
		return
	var effect: Node2D = effects[0]
	var rival_view: Node2D = view.get("_player_views")[2]
	_check(effect.global_position.is_equal_approx(rival_view.global_position), "the spill starts where the player fell")
	_check(effect.flying() == 2, "both dropped power-ups fly; the one a broken crate uncovered does not")
	_check(not map.power_up_icon(Vector2i(5, 3)).visible and not map.power_up_icon(Vector2i(4, 4)).visible,
		"the map hides a dropped power-up until it lands")
	_check(map.power_up_icon(Vector2i(2, 0)).visible, "a power-up from a broken crate shows at once")
	var label: Label = effect.get_node("Label")
	_check(label.text == "LOOT x2", "the label counts the drops")

	effect.call("_step", 0.25)
	var icons: Array[Node] = effect.get_children().filter(func(child: Node) -> bool: return child is Sprite2D)
	_check(icons.size() == 2 and icons[0].visible and icons[0].position.y < 0.0,
		"the first icon is in the air above the body")
	for i in 20:
		if not is_instance_valid(effect) or effect.flying() == 0:
			break
		effect.call("_step", 0.1)
	_check(map.power_up_icon(Vector2i(5, 3)).visible and map.power_up_icon(Vector2i(4, 4)).visible,
		"the map shows each dropped power-up once it lands")

	# A drop with no fallen player near it, such as one from a player out of view, pops up on its own tile.
	_check(view.apply_snapshot(_snapshot(3, [me, rival], [{"x": 9, "y": 9, "tile": "s"}])), "lone drop applied")
	var lone := _effects(view).filter(func(node: Node) -> bool: return node != effect)
	var center: Vector2 = view.to_local(map.to_global(map.tile_center(Vector2i(9, 9))))
	_check(lone.size() == 1 and (lone[0] as Node2D).position.is_equal_approx(center), "a lone drop pops up on its tile")

	# A new match ends any spill and leaves no icon hidden.
	var next := _match_start()
	next.matchId = "check-2"
	view.start_match(next, 1)
	await process_frame
	_check(_effects(view).filter(func(node: Node) -> bool: return not node.is_queued_for_deletion()).is_empty(),
		"a new match clears the spills")
	view.queue_free()
	await process_frame


func _check_pick_up_in_flight() -> void:
	var view := await _start()
	var map: Node2D = view.get_node("Map")
	var me := _player(1, 1, 0, 0)
	var rival := _player(2, 2, 5, 5)
	view.apply_snapshot(_snapshot(1, [me, rival], []))
	rival["hp"] = 0
	rival["knockout"] = {"cause": "collapse", "tick": 2}
	view.apply_snapshot(_snapshot(2, [me, rival], [{"x": 5, "y": 5, "tile": "p"}]))
	var effects := _effects(view)
	_check(effects.size() == 1, "a collapse knockout spills too")
	# Someone walks onto it before it lands.
	_check(view.apply_snapshot(_snapshot(3, [me, rival], [{"x": 5, "y": 5, "tile": "."}])), "pick-up applied")
	_check(map.power_up_icon(Vector2i(5, 5)) == null, "the picked-up power-up leaves the map")
	if effects.size() == 1:
		var effect: Node2D = effects[0]
		for i in 20:
			if effect.flying() == 0:
				break
			effect.call("_step", 0.1)
		_check(effect.flying() == 0, "the spill finishes after its map icon is gone")
	view.queue_free()
	await process_frame


## A knockout drops your shield intact, so it must not say the shield broke. A shield that takes a hit still does.
func _check_shield_dropped() -> void:
	var view := await _start()
	var me := _player(1, 1, 3, 3)
	me["powerUps"] = {"bombs": 1, "range": 1, "speed": 0, "kick": false, "shield": true, "remote": false, "pierce": false}
	var rival := _player(2, 2, 8, 8)
	_check(view.apply_snapshot(_snapshot(1, [me, rival], [])), "snapshot with your shield applied")
	me.erase("powerUps")
	me["hp"] = 0
	me["knockout"] = {"cause": "collapse", "tick": 2}
	_check(view.apply_snapshot(_snapshot(2, [me, rival], [{"x": 3, "y": 3, "tile": "p"}])), "your collapse knockout applied")
	var words: Array[String] = []
	for child in view.get_children():
		if child is Label:
			words.append(child.text)
	_check(not words.has("Shield broke"), "a knockout that drops your shield does not say it broke")
	_check(_effects(view).size() == 1, "your own shield spills out of you")
	view.queue_free()
	await process_frame


func _start() -> Node2D:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.start_match(_match_start(), 1)
	return view


func _match_start() -> Dictionary:
	return {
		"matchId": "check", "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": "..+" + ".".repeat(MAP_SIZE.x * MAP_SIZE.y - 3)},
		"roster": [{"playerId": 1, "squadId": 1, "displayName": "Me"}, {"playerId": 2, "squadId": 2, "displayName": "Rival"}],
	}


func _player(player_id: int, squad_id: int, x: int, y: int) -> Dictionary:
	return {"playerId": player_id, "squadId": squad_id, "x": x, "y": y, "facing": "down", "hp": 3, "invulnerableUntilMs": 0}


func _snapshot(tick: int, players: Array, tile_changes: Array) -> Dictionary:
	return {
		"matchId": "check", "tick": tick, "ackSeq": 0, "elapsedMs": tick * 50,
		"players": players.map(func(player: Dictionary) -> Dictionary: return player.duplicate(true)),
		"bombs": [], "explosions": [], "tileChanges": tile_changes,
	}


func _effects(view: Node) -> Array[Node]:
	return view.get_children().filter(func(child: Node) -> bool: return child.get_script() == PowerUpDropEffect)


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: ", what)
