## Checks the squad markers (#346) without a server: where a marker sits on the edge of the screen and how it slides
## out of the HUD's panels, that it shows only for squadmates off screen and does not flicker at the edge, its looks
## for a living squadmate, a ghost and one who fell, and that it follows a match: the camera, spectating, a ghost who
## leaves, a collapsed tile and the result. Also checks the blue arrow over a squadmate's head: on while they are
## alive or a ghost, off on a grey marker.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_squad_markers.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const ArtStyle = preload("res://match/art_style.gd")
const SquadMarkers = preload("res://match/squad_markers/squad_markers.gd")
const SquadMarker = preload("res://match/squad_markers/squad_marker.gd")
const MARKER_SCENE := preload("res://match/squad_markers/squad_marker.tscn")
## Loaded when the checks start: match.gd uses the Connection autoload.
const MATCH_SCENE_PATH := "res://match/match.tscn"
const SCREEN := Rect2(0, 0, 1920, 1080)
const MAP_SIZE := Vector2i(100, 60)

var _checks := 0
var _failures := 0


func _initialize() -> void:
	root.get_node("SoundEffects").set_muted(true)
	_check_edge_points()
	_check_panels()
	await _check_marker_looks()
	await _check_showing_and_hiding()
	await _check_match()
	if _failures == 0:
		print("All %d squad marker checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_edge_points() -> void:
	var edge := SCREEN.grow(-SquadMarkers.EDGE_MARGIN)
	var right := SquadMarkers.edge_point(Vector2(3000, 540), SCREEN, [])
	_check(right.at.is_equal_approx(Vector2(edge.end.x, 540)) and right.direction.is_equal_approx(Vector2.RIGHT),
		"edge: a squadmate to the right gets a marker on the right edge, pointing right")
	var up := SquadMarkers.edge_point(Vector2(960, -500), SCREEN, [])
	_check(up.at.is_equal_approx(Vector2(960, edge.position.y)) and up.direction.is_equal_approx(Vector2.UP),
		"edge: a squadmate above gets a marker on the top edge, pointing up")
	var target := Vector2(-1000, 2000)
	var corner := SquadMarkers.edge_point(target, SCREEN, [])
	_check(_on_edge(corner.at, edge) and _points_at(corner, target),
		"edge: a squadmate down to the left gets a marker on the edge, on the line from the middle")


func _check_panels() -> void:
	var edge := SCREEN.grow(-SquadMarkers.EDGE_MARGIN)
	var minimap := Rect2(1656, 816, 232, 232)
	var target := Vector2(3200, 2200)
	var place := SquadMarkers.edge_point(target, SCREEN, [minimap])
	_check(_on_edge(place.at, edge) and _clear_of(place.at, [minimap]) and _points_at(place, target),
		"panels: a marker towards the minimap slides along the edge out of it and still points at the squadmate")

	var hearts := Rect2(32, 32, 148, 40)
	var power_ups := Rect2(32, 84, 300, 40)
	target = Vector2(-2000, -1200)
	place = SquadMarkers.edge_point(target, SCREEN, [hearts, power_ups])
	_check(_on_edge(place.at, edge) and _clear_of(place.at, [hearts, power_ups]) and _points_at(place, target),
		"panels: a marker slides out of the hearts and the power-ups below them")

	var dock := Rect2(680, 900, 560, 140)
	target = Vector2(960, 3000)
	place = SquadMarkers.edge_point(target, SCREEN, [dock])
	_check(is_equal_approx(place.at.y, edge.end.y) and _clear_of(place.at, [dock]) and _points_at(place, target),
		"panels: a marker below the knockout dock slides along the bottom edge beside it")

	# A long row of power-ups comes close enough to the timer that their clearances overlap.
	var long_power_ups := Rect2(32, 84, 760, 44)
	var timer := Rect2(868, 20, 184, 67)
	target = Vector2(500, -500)
	place = SquadMarkers.edge_point(target, SCREEN, [long_power_ups, timer])
	_check(_on_edge(place.at, edge) and _clear_of(place.at, [long_power_ups, timer]) and _points_at(place, target),
		"panels: a marker between two panels whose clearances overlap gets out of both")
	var right_corner := Rect2(1500, 32, 388, 120)
	place = SquadMarkers.edge_point(Vector2(3000, -1000), SCREEN, [right_corner])
	_check(_on_edge(place.at, edge) and _clear_of(place.at, [right_corner]),
		"panels: a marker in a corner panel slides out along either side")

	# Two squadmates below the minimap's corner would both slide to the same spot above it.
	var first_target := Vector2(2100, 1000)
	var second_target := Vector2(2500, 1230)
	var first := SquadMarkers.edge_point(first_target, SCREEN, [minimap])
	var second := SquadMarkers.edge_point(second_target, SCREEN, [minimap], [first.at])
	_check(_on_edge(second.at, edge) and _clear_of(first.at, [minimap]) and _clear_of(second.at, [minimap])
		and _apart(first.at, second.at) and _points_at(first, first_target) and _points_at(second, second_target),
		"panels: two squadmates past the minimap get two markers, apart and each pointing at its squadmate")
	first = SquadMarkers.edge_point(Vector2(3000, 540), SCREEN, [])
	second = SquadMarkers.edge_point(Vector2(3200, 540), SCREEN, [], [first.at])
	_check(_on_edge(second.at, edge) and _apart(first.at, second.at) and _points_at(second, Vector2(3200, 540)),
		"panels: two squadmates straight to the right get two markers")


func _check_marker_looks() -> void:
	var marker := MARKER_SCENE.instantiate() as SquadMarker
	root.add_child(marker)
	await process_frame
	var arrow: Node2D = marker.get_node("Arrow")
	var ghost: Node2D = marker.get_node("Ghost")
	var pointer: Node2D = marker.get_node("Ghost/Pointer")
	_check((marker.get_node("Arrow/Fill") as Polygon2D).color.is_equal_approx(ArtStyle.SQUAD_COLOR)
		and (marker.get_node("Ghost/Ring") as Line2D).default_color.is_equal_approx(ArtStyle.GHOST_TINT)
		and (marker.get_node("Ghost/Pointer/Fill") as Polygon2D).color.is_equal_approx(ArtStyle.GHOST_TINT)
		and (marker.get_node("Arrow/Outline") as Line2D).default_color.is_equal_approx(ArtStyle.MARKER_OUTLINE_COLOR),
		"looks: the scene uses the art style's squad, ghost and outline colours")

	var direction := Vector2(1, -1).normalized()
	marker.point(Vector2(300, 200), direction, SquadMarker.State.ALIVE)
	_check(marker.visible and arrow.visible and not ghost.visible
		and Vector2.DOWN.rotated(arrow.rotation).is_equal_approx(direction),
		"looks: a living squadmate gets only the arrow, pointing at them")
	var base_scale := arrow.scale
	await create_timer(SquadMarker.PULSE_PERIOD / 2.0).timeout
	_check(arrow.scale.x > base_scale.x * 1.05, "looks: the arrow pulses")

	marker.point(Vector2(300, 200), direction, SquadMarker.State.GHOST)
	_check(ghost.visible and not arrow.visible and ghost.modulate == Color.WHITE and ghost.position == Vector2.ZERO
		and pointer.position.is_equal_approx(direction * SquadMarker.POINTER_DISTANCE)
		and Vector2.DOWN.rotated(pointer.rotation).is_equal_approx(direction),
		"looks: a ghost gets the ghost on the marker's point, with its pointer beside it towards the squadmate")
	marker.point(Vector2(300, 200), direction, SquadMarker.State.FALLEN)
	_check(ghost.visible and not arrow.visible and ghost.modulate == SquadMarker.FALLEN_MODULATE,
		"looks: a squadmate who fell gets the dim ghost")

	# Spacing works from REACH, so it must hold for what the scene really draws, in every look and direction.
	var farthest := 0.0
	for look: int in [SquadMarker.State.ALIVE, SquadMarker.State.GHOST, SquadMarker.State.FALLEN]:
		for step in 16:
			marker.point(Vector2(300, 200), Vector2.from_angle(TAU * step / 16.0), look)
			var pulse := 1.0 + SquadMarker.PULSE_GROWTH if look == SquadMarker.State.ALIVE else 1.0
			farthest = maxf(farthest, _reach(marker) * pulse)
	_check(farthest <= SquadMarker.REACH and farthest > SquadMarker.REACH - 8.0,
		"looks: nothing the marker draws reaches past REACH (%.1f of %.1f px)" % [farthest, SquadMarker.REACH])
	marker.queue_free()
	await process_frame


func _check_showing_and_hiding() -> void:
	var markers := SquadMarkers.new()
	root.add_child(markers)
	await process_frame
	var alive := SquadMarker.State.ALIVE
	markers.update_markers([{"id": 2, "state": alive, "at": Vector2(SCREEN.end.x + 10, 540)}], SCREEN, [])
	_check(not markers.marker_for(2).visible, "edge: no marker while a squadmate is just past the edge")
	markers.update_markers([{"id": 2, "state": alive, "at": Vector2(SCREEN.end.x + 30, 540)}], SCREEN, [])
	_check(markers.marker_for(2).visible, "edge: a marker once they are further out")
	markers.update_markers([{"id": 2, "state": alive, "at": Vector2(SCREEN.end.x - 10, 540)}], SCREEN, [])
	_check(markers.marker_for(2).visible, "edge: the marker stays while they are only just back on screen")
	markers.update_markers([{"id": 2, "state": alive, "at": Vector2(SCREEN.end.x - 30, 540)}], SCREEN, [])
	_check(not markers.marker_for(2).visible, "edge: the marker goes once they are on screen")

	markers.update_markers([{"id": 2, "state": alive, "at": Vector2(-500, 540)}], SCREEN, [])
	markers.update_markers([], SCREEN, [])
	_check(markers.marker_for(2).is_fading(), "edge: a squadmate left out fades out")
	await create_timer(SquadMarker.FADE_TIME + 0.1).timeout
	_check(not markers.marker_for(2).visible, "edge: and is gone after the fade")
	markers.update_markers([{"id": 2, "state": alive, "at": Vector2(-500, 540)}], SCREEN, [])
	markers.update_markers([], SCREEN, [])
	markers.update_markers([{"id": 2, "state": alive, "at": Vector2(-500, 540)}], SCREEN, [])
	_check(markers.marker_for(2).visible and not markers.marker_for(2).is_fading()
		and markers.marker_for(2).modulate.a == 1.0, "edge: a squadmate back in stops the fade")
	var minimap := Rect2(1660, 820, 228, 228)
	var mates: Array[Dictionary] = [
		{"id": 3, "state": alive, "at": Vector2(2500, 1230)}, {"id": 2, "state": alive, "at": Vector2(2100, 1000)},
	]
	markers.update_markers(mates, SCREEN, [minimap])
	var pair := [markers.marker_for(2).position, markers.marker_for(3).position]
	_check(markers.marker_for(3).visible and _apart(pair[0], pair[1])
		and _clear_of(pair[0], [minimap]) and _clear_of(pair[1], [minimap]),
		"edge: two squadmates past the minimap show as two markers clear of it")
	mates.reverse()
	markers.update_markers(mates, SCREEN, [minimap])
	_check(markers.marker_for(2).position == pair[0] and markers.marker_for(3).position == pair[1],
		"edge: the markers keep their places whatever order the squadmates come in")

	# Two ghosts by the timer: what is drawn must not overlap, not only the markers' points.
	var timer := Rect2(868, 20, 184, 67)
	var ghost := SquadMarker.State.GHOST
	markers.update_markers([{"id": 2, "state": ghost, "at": Vector2(954, -60)}, {"id": 3, "state": ghost,
		"at": Vector2(600, -171)}], SCREEN, [timer])
	var a := markers.marker_for(2)
	var b := markers.marker_for(3)
	_check(a.visible and b.visible and a.position.distance_to(b.position) >= _reach(a) + _reach(b)
		and _clear_of(a.position, [timer]) and _clear_of(b.position, [timer]),
		"edge: two ghosts by the timer are drawn apart and clear of it")
	markers.clear()
	_check(markers.marker_for(2) == null, "edge: clear() removes the markers")
	markers.queue_free()
	await process_frame


func _check_match() -> void:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	view.start_match({
		"matchId": "markers", "tick": 0,
		"map": {"width": MAP_SIZE.x, "height": MAP_SIZE.y, "tiles": ".".repeat(MAP_SIZE.x * MAP_SIZE.y)},
		"roster": [
			{"playerId": 1, "squadId": 1, "displayName": "Me"},
			{"playerId": 2, "squadId": 1, "displayName": "Mate"},
			{"playerId": 3, "squadId": 1, "displayName": "Other mate"},
			{"playerId": 4, "squadId": 2, "displayName": "Rival"},
		],
		"ghostControls": true, "ghostsEnabled": true, "finalStageAtMs": 600000, "matchDurationMs": 660000,
	}, 1)
	var markers: SquadMarkers = view._squad_markers
	var views: Dictionary = view._player_views
	var screen: Rect2 = view.get_viewport().get_visible_rect()
	var rival := _player(4, 2, 10, 30)

	await _snapshot(view, 1, [_player(1, 1, 50, 30), _player(2, 1, 85, 30), _player(3, 1, 52, 31), rival])
	var mate := markers.marker_for(2)
	_check(mate != null and mate.visible and mate.state == SquadMarker.State.ALIVE
		and absf(mate.position.x - (screen.end.x - SquadMarkers.EDGE_MARGIN)) < 1.0 and mate.direction.x > 0.99,
		"match: a squadmate off to the right gets an arrow on the right edge")
	var near := markers.marker_for(3)
	_check(near == null or not near.visible, "match: a squadmate on screen gets no marker")
	_check(markers.marker_for(4) == null, "match: a rival gets no marker")
	_check(views[3]._head_arrow != null and views[3]._head_arrow.is_visible_in_tree() and views[4]._head_arrow == null,
		"match: a squadmate on screen has a blue arrow over the head, a rival none")

	# You jump 10 tiles up and the camera follows on the same frame: the marker must already use the new view.
	view.apply_snapshot({"matchId": "markers", "tick": 2, "elapsedMs": 100,
		"players": [_player(1, 1, 50, 20), _player(2, 1, 85, 30), _player(3, 1, 52, 31), rival]})
	view._process(0.0)
	var same_frame := mate.position
	for i in 3:
		await process_frame
	_check(mate.position.distance_to(same_frame) < 1.0 and mate.direction.y > 0.1,
		"match: a marker follows the camera on the same frame")

	var fallen := _player(3, 1, 20, 50, 0)
	await _snapshot(view, 3, [_player(1, 1, 50, 30), _player(2, 1, 85, 30), fallen, rival], {3: {"mode": "choosing"}})
	near = markers.marker_for(3)
	_check(near != null and near.visible and near.state == SquadMarker.State.FALLEN and near.direction.x < 0.0,
		"match: a squadmate knocked out off screen gets the dim ghost where they fell")
	_check(not views[3]._head_arrow.visible, "match: a squadmate's grey knockout marker has no arrow over it")
	await _snapshot(view, 4, [_player(1, 1, 50, 30), _player(2, 1, 85, 30), _player(3, 1, 22, 50, 0), rival],
		{3: {"mode": "ghost", "wasGhost": true}})
	_check(near.visible and near.state == SquadMarker.State.GHOST, "match: the marker turns into a ghost when they do")
	_check(views[3]._head_arrow.visible, "match: a squadmate playing as a ghost has the arrow over the head again")
	var gone_ghost := {3: {"mode": "spectating", "wasGhost": true}}
	await _snapshot(view, 5, [_player(1, 1, 50, 30), _player(2, 1, 85, 30), _player(3, 1, 22, 50, 0), rival], gone_ghost)
	_check(near.is_fading() or not near.visible, "match: a ghost who goes to spectate fades out")
	await create_timer(SquadMarker.FADE_TIME + 0.1).timeout
	_check(not near.visible, "match: and is gone after the fade")

	await _snapshot(view, 6, [_player(1, 1, 50, 30), _player(2, 1, 90, 55), _player(3, 1, 22, 50, 0), rival], gone_ghost)
	var minimap: Rect2 = view._map_overlay.screen_panels()[0].get_global_rect()
	_check(mate.visible and _clear_of(mate.position, [minimap]) and mate.direction.x > 0.0 and mate.direction.y > 0.0,
		"match: a marker towards the minimap stays clear of it")
	await _snapshot(view, 7, [_player(1, 1, 50, 30), _player(2, 1, 53, 30), _player(3, 1, 22, 50, 0), rival], gone_ghost)
	_check(not mate.visible, "match: the marker goes when the squadmate walks on screen")
	await _snapshot(view, 8, [_player(1, 1, 50, 30), _player(2, 1, 85, 30), _player(3, 1, 22, 50, 0), rival], gone_ghost)
	_check(mate.visible, "match: and comes back when they walk off it")

	# You are knocked out: the knockout card comes up at the bottom, and the markers keep clear of it.
	var knocked_out_me := _player(1, 1, 50, 30, 0)
	_check(view.apply_snapshot({"matchId": "markers", "tick": 9, "elapsedMs": 450,
		"players": [knocked_out_me, _player(2, 1, 50, 58), _player(3, 1, 22, 50, 0), rival],
		"ghostStates": {1: {"mode": "choosing"}, 3: {"mode": "spectating", "wasGhost": true}}}),
		"match: the snapshot with you knocked out applies")
	for i in 6:
		await process_frame
	var knockout_card: Control = view._results._knockout_dock.get_node("Card")
	var card := knockout_card.get_global_rect()
	_check(knockout_card.is_visible_in_tree() and view._screen_panel_rects().has(card) and mate.visible
		and is_equal_approx(mate.position.y, screen.end.y - SquadMarkers.EDGE_MARGIN) and _clear_of(mate.position, [card]),
		"match: a marker straight below you slides along the bottom edge out of the knockout card")

	# You spectate and pick the rival: the markers still point at your own squad.
	var spectating := {1: {"mode": "spectating"}, 3: {"mode": "spectating", "wasGhost": true}}
	await _snapshot(view, 10, [knocked_out_me, _player(2, 1, 85, 30), _player(3, 1, 22, 50, 0), rival], spectating)
	view._select_spectator_target(4)
	for i in 6:
		await process_frame
	var panels: Array[Rect2] = view._screen_panel_rects()
	_check(view._results.is_spectating() and view._spectator_target_id == 4,
		"match: spectating, the camera follows the rival you picked")
	_check(mate.visible and mate.direction.x > 0.99 and markers.marker_for(4) == null and markers.marker_for(1) == null,
		"match: while you watch a rival, the marker still points at your squadmate")
	_check(panels.has(view._results._dock_card.get_global_rect()) and _clear_of(mate.position, panels),
		"match: the markers keep clear of the spectator panel too")

	await _snapshot(view, 11, [knocked_out_me, _player(2, 1, 85, 30, 0), _player(3, 1, 22, 50, 0), rival], spectating)
	_check(mate.visible and mate.state == SquadMarker.State.FALLEN, "match: the squadmate falls: a dim ghost")
	view.apply_snapshot({"matchId": "markers", "tick": 12, "elapsedMs": 600,
		"players": [knocked_out_me, _player(2, 1, 85, 30, 0), _player(3, 1, 22, 50, 0), rival],
		"ghostStates": spectating, "tileChanges": [{"x": 85, "y": 30, "tile": "~"}]})
	await process_frame
	_check(mate.is_fading() or not mate.visible, "match: the dim ghost fades out when the tile under them collapses")
	await create_timer(SquadMarker.FADE_TIME + 0.1).timeout
	_check(not mate.visible, "match: and is gone after the fade")

	view.apply_snapshot({
		"matchId": "markers", "tick": 13, "elapsedMs": 650,
		"players": [knocked_out_me, _player(2, 1, 85, 30, 0), _player(3, 1, 22, 50, 0), rival],
		"result": {"winnerSquadId": 2, "reason": "last_squad"},
	})
	await create_timer(SquadMarker.FADE_TIME + 0.1).timeout
	_check(markers.get_children().all(func(marker: Node) -> bool: return not marker.visible),
		"match: no marker shows once the match ends")
	_check(not views[2]._head_arrow_enabled and not views[3]._head_arrow_enabled,
		"match: and the arrows over squadmates' heads are switched off")
	view.queue_free()
	await process_frame


func _snapshot(view: Node2D, tick: int, players: Array, ghosts: Dictionary = {}) -> void:
	var snapshot := {"matchId": "markers", "tick": tick, "elapsedMs": tick * 50, "players": players}
	if not ghosts.is_empty():
		snapshot["ghostStates"] = ghosts
	view.apply_snapshot(snapshot)
	for i in 6:
		await process_frame


func _player(id: int, squad_id: int, x: int, y: int, hp: int = 3) -> Dictionary:
	var player := {
		"playerId": id, "squadId": squad_id, "x": x, "y": y, "facing": "down", "hp": hp, "invulnerableUntilMs": 0,
	}
	if hp == 0:
		player["knockout"] = {"cause": "collapse", "tick": 1}
	return player


func _on_edge(at: Vector2, edge: Rect2) -> bool:
	var inside := at.x >= edge.position.x - 0.01 and at.x <= edge.end.x + 0.01 \
			and at.y >= edge.position.y - 0.01 and at.y <= edge.end.y + 0.01
	var on_side := is_equal_approx(at.x, edge.position.x) or is_equal_approx(at.x, edge.end.x) \
			or is_equal_approx(at.y, edge.position.y) or is_equal_approx(at.y, edge.end.y)
	return inside and on_side


func _clear_of(at: Vector2, panels: Array) -> bool:
	for panel: Rect2 in panels:
		if panel.grow(SquadMarkers.PANEL_CLEARANCE - 0.5).has_point(at):
			return false
	return true


## Two markers' points are MARKER_SPACING apart across or along the edge.
## How far the farthest thing a marker draws (polygons, outlines, the ghost picture) is from its point.
func _reach(marker: Node2D) -> float:
	var farthest := 0.0
	var to_marker := marker.get_global_transform().affine_inverse()
	var nodes: Array[Node] = marker.find_children("*", "CanvasItem", true, false)
	for node: Node in nodes:
		var item := node as CanvasItem
		if not item.is_visible_in_tree():
			continue
		var transform: Transform2D = to_marker * item.get_global_transform()
		var points := PackedVector2Array()
		var pad := 0.0
		if item is Polygon2D:
			points = (item as Polygon2D).polygon
		elif item is Line2D:
			points = (item as Line2D).points
			pad = (item as Line2D).width / 2.0 * transform.get_scale().x
		elif item is Sprite2D:
			var rect := (item as Sprite2D).get_rect()
			points = [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]
		for point in points:
			farthest = maxf(farthest, (transform * point).length() + pad)
	return farthest


func _apart(a: Vector2, b: Vector2) -> bool:
	return maxf(absf(a.x - b.x), absf(a.y - b.y)) >= SquadMarkers.MARKER_SPACING - 0.01


func _points_at(place: Dictionary, target: Vector2) -> bool:
	return (target - place.at).normalized().dot(place.direction) > 0.999


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAIL: " + what)
