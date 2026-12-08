@tool
extends StyleBox
## A chunky pixel-art box for the menu screens: an ink outline with cut corners, a face, and a darker
## side under the face that makes it look raised. A pressed button sinks by `sunk` pixels.
## The theme (ui_theme.tres) uses it for its cards and buttons, so it draws in the editor too. Its colours
## are names from the palette (ui_palette.tres), picked from a list in the Inspector.

const PALETTE := preload("res://screens/ui/ui_palette.tres")

## The palette colour of the face.
@export var fill := "panel":
	set(value):
		fill = value
		emit_changed()
## The side under the face. Shows `depth - sunk` pixels of it.
@export var edge := "panel_dark":
	set(value):
		edge = value
		emit_changed()
@export var outline := "ink":
	set(value):
		outline = value
		emit_changed()
## A palette colour the face leans towards, by `tint_amount`, as on the How to Play tips. Empty for none.
@export var tint := "":
	set(value):
		tint = value
		emit_changed()
@export_range(0.0, 1.0) var tint_amount := 0.0:
	set(value):
		tint_amount = value
		emit_changed()
## How solid the face and the side are, from 0 to 1. The outline stays solid.
@export_range(0.0, 1.0) var opacity := 1.0:
	set(value):
		opacity = value
		emit_changed()
## A strip along the top of the face, usually white and nearly clear.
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
## With `opacity` below 1, lets what is under the box show through the face and the side. A box is otherwise
## filled with its outline colour first, so a see-through face only shows the outline colour under it. Its corners
## match the solid box when `notch` is 0 or at least `outline_width` + 2.
@export var see_through := false:
	set(value):
		see_through = value
		emit_changed()


func _init() -> void:
	# The palette changes only in the editor. In the game, boxes drawn from code come and go every frame,
	# so they should not each connect to it.
	if Engine.is_editor_hint():
		PALETTE.changed.connect(emit_changed)


## Lists the palette's colours for fill, edge and outline in the Inspector.
func _validate_property(property: Dictionary) -> void:
	if property.name in ["fill", "edge", "outline", "tint"]:
		property.hint = PROPERTY_HINT_ENUM_SUGGESTION
		property.hint_string = ",".join(PALETTE.names())


func _draw(to_canvas_item: RID, rect: Rect2) -> void:
	var fill_color := PALETTE.pick(fill, opacity)
	if not tint.is_empty() and tint_amount > 0.0:
		fill_color = fill_color.lerp(PALETTE.pick(tint, opacity), tint_amount)
	var edge_color := PALETTE.pick(edge, opacity)
	var outline_color := PALETTE.pick(outline)
	var outer := Rect2(rect.position + Vector2(0, sunk), rect.size - Vector2(0, sunk))
	var o := float(outline_width)
	if hollow:
		_border(to_canvas_item, outer, o, outline_color)
		return
	# A see-through box draws only the parts the face does not cover, so nothing under the face hides the map.
	var layered := not see_through or outer.size.x <= notch * 2 or outer.size.y <= notch * 2
	if outline_color.a > 0.0 and o > 0.0:
		if layered:
			_notched(to_canvas_item, outer, notch, outline_color)
		else:
			_ring(to_canvas_item, outer, notch, o, outline_color)
	var inner := outer.grow(-o)
	var inner_notch := maxi(notch - outline_width, 2) if notch > 0 else 0
	var face := inner
	var side := depth - sunk
	if side > 0:
		if layered:
			_notched(to_canvas_item, inner, inner_notch, edge_color)
		else:
			_side(to_canvas_item, inner, inner_notch, side, edge_color)
		face = Rect2(inner.position, inner.size - Vector2(0, side))
	_notched(to_canvas_item, face, inner_notch, fill_color)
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


## The outline of a notched box without its middle: what is left of the box once the face, `width` in from it,
## is drawn over it.
static func _ring(to: RID, r: Rect2, n: int, width: float, color: Color) -> void:
	var corner := float(n) if n > 0 else width
	RenderingServer.canvas_item_add_rect(to, Rect2(r.position.x + n, r.position.y, r.size.x - n * 2, width), color)
	RenderingServer.canvas_item_add_rect(to, Rect2(r.position.x + n, r.end.y - width, r.size.x - n * 2, width), color)
	RenderingServer.canvas_item_add_rect(to, Rect2(r.position.x, r.position.y + corner, width, r.size.y - corner * 2), color)
	RenderingServer.canvas_item_add_rect(to, Rect2(r.end.x - width, r.position.y + corner, width, r.size.y - corner * 2), color)


## The side under the face of a notched box: its bottom `height` pixels, which the face leaves.
static func _side(to: RID, r: Rect2, n: int, height: float, color: Color) -> void:
	RenderingServer.canvas_item_add_rect(to, Rect2(r.position.x + n, r.end.y - height, r.size.x - n * 2, height), color)
	if n <= 0:
		return
	var top := maxf(r.end.y - height - n, r.position.y + n)
	for x: float in [r.position.x, r.end.x - n]:
		RenderingServer.canvas_item_add_rect(to, Rect2(x, top, n, r.end.y - n - top), color)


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
