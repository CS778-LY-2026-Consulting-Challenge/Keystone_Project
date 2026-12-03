extends Node2D
## Draws orbiting mini side markers and a compact vertical corner count badge on tiles with overlapping players.
## All shapes and colours follow ArtStyle (#117) and scale automatically with tile size and camera zoom.

const ArtStyle = preload("res://match/art_style.gd")

const BG_COLOR := Color(0.07, 0.13, 0.16, 0.92)
const BORDER_COLOR := Color(0.25, 0.38, 0.42, 0.95)
const TEXT_COLOR := Color("e8f2ff")

## Orbital slots in 16 px art pixels around the tile centre (tile spans [-8, +8]).
## Placed along the left arc (plus bottom-right) so they never collide with the top-right vertical count badge
## or the bottom NameLabel, while staying strictly inside the tile bounds.
const ORBIT_SLOTS: Array[Vector2] = [
	Vector2(-6.5, 0.0),
	Vector2(-6.2, -3.0),
	Vector2(-6.2, 3.0),
	Vector2(-5.2, -5.8),
	Vector2(-5.2, 5.8),
	Vector2(5.8, 5.8),
]
## Marker radii and arrow dimensions in 16 px art pixels (6.5 + 1.25 = 7.75 < 8.0 tile half-width).
const ORBIT_OUTLINE_RADIUS := 1.25
const ORBIT_FILL_RADIUS := 1.0
const ORBIT_ARROW_TIP := 0.65
const ORBIT_ARROW_BACK := 0.38
const ORBIT_ARROW_HALF_WIDTH := 0.44
## Top-right corner anchor in 16 px art pixels (inside [-8, +8] tile bounds).
const CORNER_ANCHOR := Vector2(7.75, -7.75)
const FACING_VECTORS := {
	"up": Vector2.UP,
	"down": Vector2.DOWN,
	"left": Vector2.LEFT,
	"right": Vector2.RIGHT,
}

## Vertical count pill dimensions in 1920x1080 screen pixels (inverse-scaled by camera_zoom).
const FONT_SIZE := 10
const DOT_RADIUS := 2.8
const DOT_TEXT_GAP := 2.5
const ROW_GAP := 1.0
const PADDING_X := 3.5
const PADDING_Y := 2.0
const CORNER_RADIUS := 4
## Maximum pill width/height in screen pixels (leaves margin inside ArtStyle.SCREEN_TILE_SIZE = 64 px).
const MAX_PILL_WIDTH := 28.0
const MAX_PILL_HEIGHT := 44.0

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
## where each orbiter is {side: int, facing: String, dimmed: bool}. dimmed draws the marker at
## ArtStyle.BLINK_OPACITY, so a hidden player who was hit blinks on it (#104).
func set_badges(badges: Array[Dictionary]) -> void:
	if badges == _badges:
		return
	_badges = badges
	queue_redraw()


## Computes the pill's screen-space Rect2 relative to the tile centre (in 1920x1080 screen px).
## Useful both for drawing and for verifying the pill stays inside tile bounds.
func measure_pill_screen_rect(badge: Dictionary, font: Font = ThemeDB.fallback_font) -> Rect2:
	if font == null:
		return Rect2()
	var items := _pill_items(badge)
	if items.is_empty():
		return Rect2()
	var raw_size := _measure_raw_pill_size(items, font)
	var fit_scale := minf(1.0, minf(MAX_PILL_WIDTH / raw_size.x, MAX_PILL_HEIGHT / raw_size.y))
	var screen_size := raw_size * fit_scale
	var anchor_screen := CORNER_ANCHOR * _art_scale * _camera_zoom
	return Rect2(Vector2(anchor_screen.x - screen_size.x, anchor_screen.y), screen_size)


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
		var outline := ArtStyle.MARKER_OUTLINE_COLOR
		if orbiter.get("dimmed", false):
			fill.a = ArtStyle.BLINK_OPACITY
			outline.a = ArtStyle.BLINK_OPACITY
		draw_circle(pos, ORBIT_OUTLINE_RADIUS * s, outline, true, -1.0, true)
		draw_circle(pos, ORBIT_FILL_RADIUS * s, fill, true, -1.0, true)

		var facing: String = orbiter.get("facing", "down")
		var dir: Vector2 = FACING_VECTORS.get(facing, Vector2.DOWN)
		var side := dir.orthogonal()
		var arrow := PackedVector2Array([
			pos + dir * (ORBIT_ARROW_TIP * s),
			pos - dir * (ORBIT_ARROW_BACK * s) + side * (ORBIT_ARROW_HALF_WIDTH * s),
			pos - dir * (ORBIT_ARROW_BACK * s) - side * (ORBIT_ARROW_HALF_WIDTH * s),
		])
		draw_colored_polygon(arrow, outline)


func _draw_count_pill(center: Vector2, badge: Dictionary, font: Font, line_height: float, ascent: float) -> void:
	var items := _pill_items(badge)
	if items.is_empty():
		return

	var raw_size := _measure_raw_pill_size(items, font)
	var fit_scale := minf(1.0, minf(MAX_PILL_WIDTH / raw_size.x, MAX_PILL_HEIGHT / raw_size.y))
	var row_height := maxf(line_height, DOT_RADIUS * 2.0)

	var anchor := center + CORNER_ANCHOR * _art_scale
	# Draw in screen-pixel space (clamped by fit_scale) so the badge never leaves the tile bounds.
	draw_set_transform(anchor, 0.0, Vector2.ONE * (fit_scale / _camera_zoom))
	var rect := Rect2(Vector2(-raw_size.x, 0.0), raw_size)
	draw_style_box(_pill_style, rect)

	var cursor_y := PADDING_Y
	for item: Dictionary in items:
		var center_y := cursor_y + row_height * 0.5
		var baseline_y := center_y - line_height * 0.5 + ascent
		var dot_x := rect.position.x + PADDING_X + DOT_RADIUS
		draw_circle(Vector2(dot_x, center_y), DOT_RADIUS, item["color"], true, -1.0, true)
		var text_x := dot_x + DOT_RADIUS + DOT_TEXT_GAP
		draw_string(font, Vector2(text_x, baseline_y), item["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, TEXT_COLOR)
		cursor_y += row_height + ROW_GAP
	draw_set_transform(Vector2.ZERO)


func _pill_items(badge: Dictionary) -> Array[Dictionary]:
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
	return items


func _measure_raw_pill_size(items: Array[Dictionary], font: Font) -> Vector2:
	var row_height := maxf(font.get_height(FONT_SIZE), DOT_RADIUS * 2.0)
	var max_text_width := 0.0
	for item: Dictionary in items:
		var w := font.get_string_size(item["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
		max_text_width = maxf(max_text_width, w)
	var width := PADDING_X * 2.0 + DOT_RADIUS * 2.0 + DOT_TEXT_GAP + max_text_width
	var height := PADDING_Y * 2.0 + row_height * float(items.size()) + ROW_GAP * float(maxi(0, items.size() - 1))
	return Vector2(width, height)
