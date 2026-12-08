@tool
extends StyleBox
## A chunky pixel-art box for the start screen: an ink outline with cut corners, a face, and a darker
## side under the face that makes it look raised. A pressed button sinks by `sunk` pixels.
## The start screen's theme (start_theme.tres) uses it for its cards and buttons, so it draws in the
## editor too, and each value can be changed in the Inspector.

@export var fill := Color.WHITE:
	set(value):
		fill = value
		emit_changed()
## The side under the face. Shows `depth - sunk` pixels of it.
@export var edge := Color.GRAY:
	set(value):
		edge = value
		emit_changed()
@export var outline := Color.BLACK:
	set(value):
		outline = value
		emit_changed()
## A strip along the top of the face.
@export var shine := Color(1, 1, 1, 0):
	set(value):
		shine = value
		emit_changed()
## Diagonal stripes over the face, as on a button that is not ready yet.
@export var stripes := Color(0, 0, 0, 0):
	set(value):
		stripes = value
		emit_changed()
@export var depth := 0:
	set(value):
		depth = value
		emit_changed()
@export var sunk := 0:
	set(value):
		sunk = value
		emit_changed()
@export var outline_width := 3:
	set(value):
		outline_width = value
		emit_changed()
@export var notch := 6:
	set(value):
		notch = value
		emit_changed()
## Draws only the outline, so whatever is under the box shows through.
@export var hollow := false:
	set(value):
		hollow = value
		emit_changed()


func _draw(to_canvas_item: RID, rect: Rect2) -> void:
	var outer := Rect2(rect.position + Vector2(0, sunk), rect.size - Vector2(0, sunk))
	var o := float(outline_width)
	if hollow:
		_border(to_canvas_item, outer, o, outline)
		return
	if outline.a > 0.0 and o > 0.0:
		_notched(to_canvas_item, outer, notch, outline)
	var inner := outer.grow(-o)
	var inner_notch := maxi(notch - outline_width, 2) if notch > 0 else 0
	var face := inner
	var side := depth - sunk
	if side > 0:
		_notched(to_canvas_item, inner, inner_notch, edge)
		face = Rect2(inner.position, inner.size - Vector2(0, side))
	_notched(to_canvas_item, face, inner_notch, fill)
	if stripes.a > 0.0:
		_stripes(to_canvas_item, face.grow_individual(-inner_notch, 0, -inner_notch, 0))
	if shine.a > 0.0:
		RenderingServer.canvas_item_add_rect(to_canvas_item,
			Rect2(face.position + Vector2(inner_notch, 0), Vector2(face.size.x - inner_notch * 2, 4)), shine)


static func _notched(to: RID, r: Rect2, n: int, color: Color) -> void:
	if n <= 0 or r.size.x <= n * 2 or r.size.y <= n * 2:
		RenderingServer.canvas_item_add_rect(to, r, color)
		return
	RenderingServer.canvas_item_add_rect(to, Rect2(r.position.x + n, r.position.y, r.size.x - n * 2, r.size.y), color)
	RenderingServer.canvas_item_add_rect(to, Rect2(r.position.x, r.position.y + n, n, r.size.y - n * 2), color)
	RenderingServer.canvas_item_add_rect(to, Rect2(r.end.x - n, r.position.y + n, n, r.size.y - n * 2), color)


static func _border(to: RID, r: Rect2, width: float, color: Color) -> void:
	RenderingServer.canvas_item_add_rect(to, Rect2(r.position.x + width, r.position.y, r.size.x - width * 2, width), color)
	RenderingServer.canvas_item_add_rect(to, Rect2(r.position.x + width, r.end.y - width, r.size.x - width * 2, width), color)
	RenderingServer.canvas_item_add_rect(to, Rect2(r.position.x, r.position.y + width, width, r.size.y - width * 2), color)
	RenderingServer.canvas_item_add_rect(to, Rect2(r.end.x - width, r.position.y + width, width, r.size.y - width * 2), color)


func _stripes(to: RID, face: Rect2) -> void:
	const WIDTH := 14.0
	const STEP := 32.0
	var box := PackedVector2Array([face.position, Vector2(face.end.x, face.position.y), face.end,
		Vector2(face.position.x, face.end.y)])
	var x := face.position.x - face.size.y
	while x < face.end.x:
		var band := PackedVector2Array([
			Vector2(x, face.end.y), Vector2(x + WIDTH, face.end.y),
			Vector2(x + WIDTH + face.size.y, face.position.y), Vector2(x + face.size.y, face.position.y),
		])
		for piece: PackedVector2Array in Geometry2D.intersect_polygons(band, box):
			RenderingServer.canvas_item_add_polygon(to, piece, PackedColorArray([stripes]))
		x += STEP
