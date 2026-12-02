extends Node2D
## Draws orbiting mini side markers and corner count badges on tiles with overlapping players.
## All shapes and colours follow ArtStyle (#117) and scale automatically with tile size and camera zoom.

const ArtStyle = preload("res://match/art_style.gd")

const BG_COLOR := Color(0.07, 0.13, 0.16, 0.92)
const BORDER_COLOR := Color(0.25, 0.38, 0.42, 0.95)
const TEXT_COLOR := Color("e8f2ff")

## Flank orbital slots in 16 px art pixels around the tile centre, clear of the top badge and bottom NameLabel.
const ORBIT_SLOTS: Array[Vector2] = [
	Vector2(-6.4, 0.2),
	Vector2(6.4, 0.2),
	Vector2(-5.8, -2.8),
	Vector2(5.8, -2.8),
	Vector2(-5.6, 3.2),
	Vector2(5.6, 3.2),
]
## Marker radii and arrow dimensions in 16 px art pixels.
const ORBIT_OUTLINE_RADIUS := 1.4
const ORBIT_FILL_RADIUS := 1.1
const ORBIT_ARROW_TIP := 0.72
const ORBIT_ARROW_BACK := 0.42
const ORBIT_ARROW_HALF_WIDTH := 0.48
## Top-right corner anchor in 16 px art pixels (tile spans [-8, +8]).
const CORNER_ANCHOR := Vector2(7.6, -7.6)
const FACING_VECTORS := {
	"up": Vector2.UP,
	"down": Vector2.DOWN,
	"left": Vector2.LEFT,
	"right": Vector2.RIGHT,
}

## Count pill dimensions in 1920x1080 screen pixels (inverse-scaled by camera_zoom).
const FONT_SIZE := 12
const DOT_RADIUS := 4.0
const DOT_TEXT_GAP := 3.5
const ITEM_GAP := 7.0
const PADDING_X := 5.0
const PADDING_Y := 2.5
const CORNER_RADIUS := 5

var _art_scale := 1.0
var _camera_zoom := 1.0
var _badges: Array[Dictionary] = []
var _pill_style: StyleBoxFlat


func _ready() -> void:
	z_index = 10
	_pill_style = StyleBoxFlat.new()
	_pill_style.bg_color = BG_COLOR
	_pill_style.border_color = BORDER_COLOR
	_pill_style.set_border_width_all(1)
	_pill_style.set_corner_radius_all(CORNER_RADIUS)


## Sets scaling from the active TileSet tile height and match camera zoom (#117).
func configure(tile_size: float, camera_zoom: float) -> void:
	var new_art_scale := tile_size / float(ArtStyle.TILE_SIZE)
	var new_zoom := maxf(camera_zoom, 0.001)
	if is_equal_approx(new_art_scale, _art_scale) and is_equal_approx(new_zoom, _camera_zoom):
		return
	_art_scale = new_art_scale
	_camera_zoom = new_zoom
	queue_redraw()


## Replaces visible overlap overlays.
## Each entry is {position: Vector2, self: int, squad: int, other: int, orbiters: Array[Dictionary]}
## where each orbiter is {side: int, facing: String}.
func set_badges(badges: Array[Dictionary]) -> void:
	if badges == _badges:
		return
	_badges = badges
	queue_redraw()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var line_height := font.get_height(FONT_SIZE) if font != null else 0.0
	var ascent := font.get_ascent(FONT_SIZE) if font != null else 0.0

	for badge: Dictionary in _badges:
		var center: Vector2 = badge["position"]
		_draw_orbiters(center, badge.get("orbiters", []))
		if font != null:
			_draw_count_pill(center, badge, font, line_height, ascent)


func _draw_orbiters(center: Vector2, orbiters: Array) -> void:
	var s := _art_scale
	var count := mini(orbiters.size(), ORBIT_SLOTS.size())
	for i in range(count):
		var orbiter: Dictionary = orbiters[i]
		var pos := center + ORBIT_SLOTS[i] * s
		var fill := ArtStyle.side_color(int(orbiter.get("side", ArtStyle.Side.OTHER_SQUAD)))
		draw_circle(pos, ORBIT_OUTLINE_RADIUS * s, ArtStyle.MARKER_OUTLINE_COLOR, true, -1.0, true)
		draw_circle(pos, ORBIT_FILL_RADIUS * s, fill, true, -1.0, true)

		var facing: String = orbiter.get("facing", "down")
		var dir: Vector2 = FACING_VECTORS.get(facing, Vector2.DOWN)
		var side := dir.orthogonal()
		var arrow := PackedVector2Array([
			pos + dir * (ORBIT_ARROW_TIP * s),
			pos - dir * (ORBIT_ARROW_BACK * s) + side * (ORBIT_ARROW_HALF_WIDTH * s),
			pos - dir * (ORBIT_ARROW_BACK * s) - side * (ORBIT_ARROW_HALF_WIDTH * s),
		])
		draw_colored_polygon(arrow, ArtStyle.MARKER_OUTLINE_COLOR)


func _draw_count_pill(center: Vector2, badge: Dictionary, font: Font, line_height: float, ascent: float) -> void:
	var items: Array[Dictionary] = []
	var self_count := int(badge.get("self", 0))
	var squad_count := int(badge.get("squad", 0))
	var other_count := int(badge.get("other", 0))
	if self_count > 0:
		items.append({"color": ArtStyle.SELF_COLOR, "text": str(self_count)})
	if squad_count > 0:
		items.append({"color": ArtStyle.SQUAD_COLOR, "text": str(squad_count)})
	if other_count > 0:
		items.append({"color": ArtStyle.OTHER_SQUAD_COLOR, "text": str(other_count)})
	if items.is_empty():
		return

	var content_width := 0.0
	var text_widths: Array[float] = []
	for i in range(items.size()):
		var w := font.get_string_size(items[i]["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
		text_widths.append(w)
		content_width += DOT_RADIUS * 2.0 + DOT_TEXT_GAP + w
		if i > 0:
			content_width += ITEM_GAP

	var size := Vector2(content_width + PADDING_X * 2.0, maxf(line_height, DOT_RADIUS * 2.0) + PADDING_Y * 2.0)
	var anchor := center + CORNER_ANCHOR * _art_scale
	# Draw in screen-pixel space so text and dots keep a constant crisp size at any TileSet / zoom.
	draw_set_transform(anchor, 0.0, Vector2.ONE / _camera_zoom)
	var rect := Rect2(Vector2(-size.x, 0.0), size)
	draw_style_box(_pill_style, rect)

	var cursor_x := rect.position.x + PADDING_X
	var center_y := rect.position.y + size.y * 0.5
	var baseline_y := center_y - line_height * 0.5 + ascent
	for i in range(items.size()):
		var item := items[i]
		draw_circle(Vector2(cursor_x + DOT_RADIUS, center_y), DOT_RADIUS, item["color"], true, -1.0, true)
		cursor_x += DOT_RADIUS * 2.0 + DOT_TEXT_GAP
		draw_string(font, Vector2(cursor_x, baseline_y), item["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, TEXT_COLOR)
		cursor_x += text_widths[i] + ITEM_GAP
	draw_set_transform(Vector2.ZERO)
