extends CanvasLayer
## Markers on the edge of the screen that point at your squadmates who are off screen. MatchView adds it from match.gd
## and calls update_markers() every frame with where each squadmate is on screen. A marker sits where the line from
## the middle of the screen to its squadmate meets the edge, and slides along the edge out of the HUD's panels and
## away from the markers already placed, so two squadmates in the same direction show as two markers.

const SquadMarker = preload("res://match/squad_markers/squad_marker.gd")
const MARKER_SCENE := preload("res://match/squad_markers/squad_marker.tscn")

## A marker's point is this far inside the edge of the screen, and at least this far from the HUD's panels, so
## nothing of it (SquadMarker.REACH) touches either.
const EDGE_MARGIN := SquadMarker.REACH + 10.0
const PANEL_CLEARANCE := SquadMarker.REACH + 10.0
## Two markers' points are at least this far apart, across and along the edge, so no part of one touches the other.
const MARKER_SPACING := SquadMarker.REACH * 2.0 + 4.0
## A marker appears once its squadmate is this far past the edge of the screen, and goes once they are this far
## inside it, so it does not flicker while they walk along the edge.
const SHOW_OUTSIDE := 24.0
const HIDE_INSIDE := 24.0

## playerId -> marker.
var _markers: Dictionary[int, SquadMarker] = {}


func _ready() -> void:
	layer = 8 # Under the minimap (9) and the HUD (10).


## mates holds one {id, state, at} for each squadmate to show: their playerId, a SquadMarker.State and where they
## are on screen. screen is the visible part of the screen and panels are the HUD's panels on it. Squadmates left out
## fade out, as when they stop being a ghost or their grey marker goes. Markers are placed in playerId order, and each
## keeps clear of the ones before it, so the same squadmate's marker gives way every frame and none jump around.
func update_markers(mates: Array[Dictionary], screen: Rect2, panels: Array[Rect2]) -> void:
	var seen: Dictionary[int, bool] = {}
	var taken: Array[Vector2] = []
	var ordered := mates.duplicate()
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.id) < int(b.id))
	for mate: Dictionary in ordered:
		var id := int(mate.id)
		seen[id] = true
		var marker: SquadMarker = _markers.get(id)
		if marker == null:
			marker = MARKER_SCENE.instantiate() as SquadMarker
			add_child(marker)
			marker.clear()
			_markers[id] = marker
		var at: Vector2 = mate.at
		var shown := marker.visible and not marker.is_fading()
		var on_screen := screen.grow(-HIDE_INSIDE if shown else SHOW_OUTSIDE).has_point(at)
		if on_screen:
			marker.clear()
			continue
		var place := edge_point(at, screen, panels, taken)
		marker.point(place.at, place.direction, int(mate.state))
		taken.append(place.at)
	for id: int in _markers:
		if not seen.has(id):
			_markers[id].fade_out()


## Removes every marker, for a new match.
func clear() -> void:
	for marker: SquadMarker in _markers.values():
		remove_child(marker)
		marker.queue_free()
	_markers.clear()


## The marker for a squadmate, or null. For checks.
func marker_for(player_id: int) -> SquadMarker:
	return _markers.get(player_id)


## Where the marker for a squadmate at target goes, as {at, direction}: on the line from the middle of the screen to
## them, EDGE_MARGIN inside the edge, slid along the edge out of the panels and MARKER_SPACING away from the points of
## markers already placed (taken). direction points from there to them.
static func edge_point(target: Vector2, screen: Rect2, panels: Array[Rect2], taken: Array[Vector2] = []) -> Dictionary:
	var edge := screen.grow(-EDGE_MARGIN)
	var center := edge.get_center()
	var offset := target - center
	if offset.is_zero_approx():
		offset = Vector2.DOWN
	var reach_x := INF
	var reach_y := INF
	if not is_zero_approx(offset.x):
		reach_x = edge.size.x / 2.0 / absf(offset.x)
	if not is_zero_approx(offset.y):
		reach_y = edge.size.y / 2.0 / absf(offset.y)
	var at := center + offset * minf(reach_x, reach_y)
	# Exactly on the side it meets, so sliding along that side stays on it.
	if reach_x <= reach_y:
		at.x = edge.end.x if offset.x > 0.0 else edge.position.x
	if reach_y <= reach_x:
		at.y = edge.end.y if offset.y > 0.0 else edge.position.y
	var zones: Array[Rect2] = []
	for panel: Rect2 in panels:
		zones.append(panel.grow(PANEL_CLEARANCE))
	for point: Vector2 in taken:
		zones.append(Rect2(point - Vector2.ONE * MARKER_SPACING, Vector2.ONE * MARKER_SPACING * 2.0))
	at = _clear_of_zones(at, edge, zones)
	var towards := target - at
	return {"at": at, "direction": towards.normalized() if not towards.is_zero_approx() else offset.normalized()}


## The nearest point to at along the side of edge it is on that is outside every zone, or at itself when it is outside
## them already or there is no such point. At a corner it can slide along either side.
static func _clear_of_zones(at: Vector2, edge: Rect2, zones: Array[Rect2]) -> Vector2:
	var best := at
	var best_distance := INF
	for axis: int in [Vector2.AXIS_X, Vector2.AXIS_Y]:
		# Along the top or bottom side the marker slides in x, along the left or right side in y.
		var across := Vector2.AXIS_Y if axis == Vector2.AXIS_X else Vector2.AXIS_X
		if not (is_equal_approx(at[across], edge.position[across]) or is_equal_approx(at[across], edge.end[across])):
			continue
		var spans: Array[Vector2] = []
		for zone: Rect2 in zones:
			if at[across] >= zone.position[across] and at[across] < zone.end[across]:
				spans.append(Vector2(zone.position[axis], zone.end[axis]))
		var free := _outside_spans(at[axis], spans, edge.position[axis], edge.end[axis])
		if not is_nan(free) and absf(free - at[axis]) < best_distance:
			best = at
			best[axis] = free
			best_distance = absf(free - at[axis])
	return best


## The nearest value to value between low and high that is outside all spans (x to y, y not included), or NAN when
## there is none. Spans that overlap or touch count as one, so the answer never lands in another span.
static func _outside_spans(value: float, spans: Array[Vector2], low: float, high: float) -> float:
	spans.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var merged: Array[Vector2] = []
	for span in spans:
		if not merged.is_empty() and span.x <= merged.back().y + 1.0:
			merged[merged.size() - 1] = Vector2(merged.back().x, maxf(merged.back().y, span.y))
		else:
			merged.append(span)
	for span in merged:
		if value < span.x or value >= span.y:
			continue
		var below := span.x - 1.0
		var above := span.y
		if below >= low and (above > high or value - below <= above - value):
			return below
		return above if above <= high else NAN
	return value
