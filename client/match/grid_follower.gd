extends RefCounted
## Moves a drawn player towards where they should be, along the lines between tile centres.
##
## LocalPredictor and RemoteInterpolator say where each player should be drawn at each moment. Usually that point moves
## smoothly and the follower sits on it. When it jumps, because a prediction was corrected or a snapshot came late,
## the follower walks there instead, at up to CATCH_UP times walking speed, round corners through the tile centre,
## so a player is never drawn cutting across a wall corner or flicking back and forth. Positions are in tiles: tile
## (x, y) has its centre at Vector2(x, y).

## How much faster than walking the follower may move to catch up.
const CATCH_UP := 2.5
## Further than this many tiles away, the follower jumps instead of walking.
const SNAP_TILES := 2.5
const EPSILON := 0.0001

var position := Vector2.ZERO
var placed := false


func place(at: Vector2) -> void:
	position = at
	placed = true


## Moves up to speed * CATCH_UP * delta tiles towards target, speed being the player's walking speed in tiles a second.
## Returns the direction of the last bit moved, or Vector2.ZERO when the follower did not move.
func follow(target: Vector2, speed: float, delta: float) -> Vector2:
	if not placed:
		place(target)
		return Vector2.ZERO
	if position.is_equal_approx(target):
		position = target
		return Vector2.ZERO
	var path := grid_path(position, target)
	var length := 0.0
	var from := position
	for point in path:
		length += absf(point.x - from.x) + absf(point.y - from.y)
		from = point
	if length > SNAP_TILES:
		place(target)
		return Vector2.ZERO
	var budget := maxf(speed, 1.0) * CATCH_UP * maxf(delta, 0.0)
	var direction := Vector2.ZERO
	for point in path:
		var offset := point - position
		var distance := absf(offset.x) + absf(offset.y)
		if distance <= EPSILON:
			position = point
			continue
		direction = offset / distance
		if budget + EPSILON >= distance:
			position = point
			budget -= distance
		else:
			position += direction * budget
			break
	return direction


## Points to pass through from a to b, ending with b, staying on the lines through tile centres.
static func grid_path(a: Vector2, b: Vector2) -> Array[Vector2]:
	var a_row := _whole(a.y)
	var a_column := _whole(a.x)
	var b_row := _whole(b.y)
	var b_column := _whole(b.x)
	if (a_row and b_row and is_equal_approx(a.y, b.y)) or (a_column and b_column and is_equal_approx(a.x, b.x)):
		return [b]
	if a_row and b_column:
		return [Vector2(b.x, a.y), b]
	if a_column and b_row:
		return [Vector2(a.x, b.y), b]
	# Both on rows, or both on columns, but different ones: go through the nearest tile centre first.
	var centre := Vector2(roundf(a.x), a.y) if a_row else Vector2(a.x, roundf(a.y))
	if not (a_row or a_column) or centre.is_equal_approx(a):
		return [b]
	var rest := grid_path(centre, b)
	rest.push_front(centre)
	return rest


static func _whole(value: float) -> bool:
	return absf(value - roundf(value)) < 0.0005
