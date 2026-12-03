extends CanvasLayer
## A minimap in the bottom right corner with you and your squad, and the name of the area you walk into (#121).
## MatchView adds it from match.gd, calls start() once the map is set and show_players() on each snapshot.

const ArtStyle = preload("res://match/art_style.gd")
const MapView = preload("res://match/map/map.gd")
const CollapseWarningView = preload("res://match/map/collapse_warning.gd")

const MINIMAP_SIZE := 220.0
const MARGIN := 32.0
const FRAME_WIDTH := 4.0
const DOT_RADIUS := 5.0
const AREA_FONT_SIZE := 40
## The area name sits under the HUD timer and above its final stage notice.
const AREA_TOP := 100.0
const AREA_TIME := 2.0
const AREA_FADE_TIME := 0.5

var _map: MapView
var _area := ""
var _warning_active := false
var _warning_mask_key := Vector2i(-1, -1)
var _warning_mask_tex: ImageTexture
var _warning_border_tex: ImageTexture
## Positions on the map, in tiles, and the colour of each dot. Yours is last, so it is on top.
var _dots: Array[Dictionary] = []
var _tween: Tween
## The minimap picture. A minimap of tiles is updated in place when tiles change.
var _image: Image
var _texture: ImageTexture
var _picture := TextureRect.new()
var _marks := Control.new()
var _label := Label.new()


func _ready() -> void:
	layer = 9 # Under the HUD (10).
	var frame := ColorRect.new()
	frame.color = ArtStyle.MARKER_OUTLINE_COLOR
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	frame.offset_left = -MARGIN - MINIMAP_SIZE - FRAME_WIDTH * 2.0
	frame.offset_top = frame.offset_left
	frame.offset_right = -MARGIN
	frame.offset_bottom = -MARGIN
	add_child(frame)
	for part: Control in [_picture, _marks]:
		part.mouse_filter = Control.MOUSE_FILTER_IGNORE
		part.position = Vector2.ONE * FRAME_WIDTH
		part.size = Vector2.ONE * MINIMAP_SIZE
		frame.add_child(part)
	_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_picture.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_marks.draw.connect(_draw_dots)

	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_label.offset_top = AREA_TOP
	_label.add_theme_font_size_override("font_size", AREA_FONT_SIZE)
	_label.add_theme_color_override("font_outline_color", ArtStyle.MARKER_OUTLINE_COLOR)
	_label.add_theme_constant_override("outline_size", 12)
	_label.hide()
	add_child(_label)
	set_process(false)


func _process(_delta: float) -> void:
	if not _warning_active or _map == null or not _map.is_collapse_warning_active():
		_warning_active = false
		set_process(false)
		_marks.queue_redraw()
		return
	_marks.queue_redraw()


func start(map: MapView) -> void:
	if _map != null and _map.tiles_changed.is_connected(_on_tiles_changed):
		_map.tiles_changed.disconnect(_on_tiles_changed)
	_map = map
	_map.tiles_changed.connect(_on_tiles_changed)
	_area = ""
	_warning_active = false
	_warning_mask_key = Vector2i(-1, -1)
	_warning_mask_tex = null
	_warning_border_tex = null
	set_process(false)
	_dots.clear()
	_marks.queue_redraw()
	_label.hide()
	_image = map.minimap()
	_texture = ImageTexture.create_from_image(_image)
	_picture.texture = _texture


## Shows or clears the flashing collapse-warning band on the minimap (#108).
func show_collapse_warning(warning: Variant) -> void:
	var active := warning is Dictionary and _map != null and _map.is_collapse_warning_active()
	if active == _warning_active and not active:
		return
	_warning_active = active
	set_process(_warning_active)
	_marks.queue_redraw()


## Keeps the minimap in step with the board: blown-up crates and holes, and a full map after a resync. tiles is
## empty after a full map.
func _on_tiles_changed(tiles: Array[Vector2i]) -> void:
	if tiles.is_empty():
		_image = _map.minimap()
	else:
		@warning_ignore("integer_division")
		var pixels := _image.get_width() / _map.map_size().x
		for tile in tiles:
			var color := _map.minimap_color(tile)
			if color.a > 0.0:
				_image.fill_rect(Rect2i(tile * pixels, Vector2i.ONE * pixels), color)
	if Vector2i(_texture.get_size()) == _image.get_size():
		_texture.update(_image)
	else:
		_texture.set_image(_image)


## tile is yours. squadmates holds the tiles of your squadmates who are still in.
func show_players(tile: Vector2i, squadmates: Array[Vector2i]) -> void:
	_dots.clear()
	for mate in squadmates:
		_dots.append({"tile": mate, "color": ArtStyle.SQUAD_COLOR})
	_dots.append({"tile": tile, "color": ArtStyle.SELF_COLOR})
	_marks.queue_redraw()

	var area := _map.area_name(tile)
	if area != _area:
		_area = area
		_show_area()


func _show_area() -> void:
	if _tween != null:
		_tween.kill()
	_label.visible = not _area.is_empty()
	if not _label.visible:
		return
	_label.text = _area
	_label.modulate.a = 1.0
	_tween = create_tween()
	_tween.tween_interval(AREA_TIME)
	_tween.tween_property(_label, "modulate:a", 0.0, AREA_FADE_TIME)
	_tween.tween_callback(_label.hide)


func _draw_dots() -> void:
	if _map == null:
		return
	var map_size := Vector2(_map.map_size())
	var tile_size := MINIMAP_SIZE / maxf(map_size.x, map_size.y)
	var corner := (Vector2.ONE * MINIMAP_SIZE - map_size * tile_size) / 2.0
	if _warning_active and _map.is_collapse_warning_active():
		var warning_view := _map.get_collapse_warning_view()
		var flash := warning_view.get_flash_strength()
		var progress := warning_view.get_progress()
		var board := Rect2(corner, map_size * tile_size)
		var tint := CollapseWarningView.FLASH_COLOR_EARLY.lerp(CollapseWarningView.FLASH_COLOR_URGENT, progress)
		tint.a = 0.28 + flash * 0.58
		var border := CollapseWarningView.SAFE_BORDER_EARLY.lerp(CollapseWarningView.SAFE_BORDER_URGENT, progress)
		border.a = 0.65 + flash * 0.35
		if warning_view.is_island_shaped():
			_ensure_island_warning_masks(warning_view)
			if _warning_mask_tex != null:
				_marks.draw_texture_rect(_warning_mask_tex, board, false, tint)
			if _warning_border_tex != null:
				_marks.draw_texture_rect(_warning_border_tex, board, false, border)
		else:
			var cur := float(warning_view.get_current_inset()) * tile_size
			var nxt := float(warning_view.get_next_inset()) * tile_size
			var outer := Rect2(board.position + Vector2(cur, cur), board.size - Vector2(cur, cur) * 2.0)
			var inner := Rect2(board.position + Vector2(nxt, nxt), board.size - Vector2(nxt, nxt) * 2.0)
			var band := inner.position.x - outer.position.x
			_marks.draw_rect(Rect2(outer.position, Vector2(outer.size.x, band)), tint)
			_marks.draw_rect(Rect2(outer.position.x, inner.end.y, outer.size.x, band), tint)
			_marks.draw_rect(Rect2(outer.position.x, inner.position.y, band, inner.size.y), tint)
			_marks.draw_rect(Rect2(inner.end.x, inner.position.y, band, inner.size.y), tint)
			_marks.draw_rect(inner, border, false, 1.5)
	for dot in _dots:
		var at := corner + (Vector2(dot.tile) + Vector2.ONE / 2.0) * tile_size
		_marks.draw_circle(at, DOT_RADIUS + 2.0, ArtStyle.MARKER_OUTLINE_COLOR)
		_marks.draw_circle(at, DOT_RADIUS, dot.color)


func _ensure_island_warning_masks(warning_view: CollapseWarningView) -> void:
	var key := Vector2i(warning_view.get_current_inset(), warning_view.get_next_inset())
	if key == _warning_mask_key and _warning_mask_tex != null:
		return
	_warning_mask_key = key
	var size := _map.map_size()
	var dist_sq := warning_view.get_island_dist_sq()
	if size.x <= 0 or size.y <= 0 or dist_sq.size() != size.x * size.y:
		_warning_mask_tex = null
		_warning_border_tex = null
		return
	var w := size.x
	var h := size.y
	var cur_thr := warning_view.get_current_threshold_sq()
	var nxt_thr := warning_view.get_next_threshold_sq()
	var band_img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var border_img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		var row := y * w
		for x in range(w):
			var idx := row + x
			var d := dist_sq[idx]
			if d <= 0:
				continue
			var scaled := d * 10000
			if scaled > cur_thr and scaled <= nxt_thr:
				band_img.set_pixel(x, y, Color.WHITE)
			elif scaled > nxt_thr:
				var touches_edge := (
					x == 0 or dist_sq[idx - 1] * 10000 <= nxt_thr
					or x + 1 >= w or dist_sq[idx + 1] * 10000 <= nxt_thr
					or y == 0 or dist_sq[idx - w] * 10000 <= nxt_thr
					or y + 1 >= h or dist_sq[idx + w] * 10000 <= nxt_thr
				)
				if touches_edge:
					border_img.set_pixel(x, y, Color.WHITE)
	_warning_mask_tex = ImageTexture.create_from_image(band_img)
	_warning_border_tex = ImageTexture.create_from_image(border_img)
