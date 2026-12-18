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
const SPECTATOR_MARK_RADIUS := 9.0
const NO_SPECTATOR_TILE := Vector2i(-1, -1)
const AREA_FONT_SIZE := 40
## The area name sits under the HUD timer and above its final stage notice.
const AREA_TOP := 100.0
const AREA_TIME := 2.0
const AREA_FADE_TIME := 0.5
const ZONE_BANNER_TOP := 152.0
const ZONE_BANNER_FONT_SIZE := 32
const ZONE_OUTER_BG := Color(0.05, 0.24, 0.36, 0.90)
const ZONE_OUTER_BORDER := Color("59eeff")
const ZONE_CENTER_BG := Color(0.32, 0.12, 0.18, 0.92)
const ZONE_CENTER_BORDER := Color("ffc947")

var _map: MapView
var _area := ""
var _area_notice_suppressed := false
var _warning_active := false
var _upload_pending := false
## Positions on the map, in tiles, and the colour of each dot. Yours is last, so it is on top.
var _dots: Array[Dictionary] = []
var _spectator_tile := NO_SPECTATOR_TILE
var _tween: Tween
## The minimap picture. A minimap of tiles is updated in place when tiles change.
var _image: Image
var _texture: ImageTexture
var _frame := ColorRect.new()
var _picture := TextureRect.new()
var _marks := Control.new()
var _label := Label.new()
var _zone_banner := PanelContainer.new()
var _zone_banner_label := Label.new()
var _zone_banner_style := StyleBoxFlat.new()


func _ready() -> void:
	layer = 9 # Under the HUD (10).
	_frame.color = ArtStyle.MARKER_OUTLINE_COLOR
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_frame.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_frame.offset_left = -MARGIN - MINIMAP_SIZE - FRAME_WIDTH * 2.0
	_frame.offset_top = _frame.offset_left
	_frame.offset_right = -MARGIN
	_frame.offset_bottom = -MARGIN
	add_child(_frame)
	for part: Control in [_picture, _marks]:
		part.mouse_filter = Control.MOUSE_FILTER_IGNORE
		part.position = Vector2.ONE * FRAME_WIDTH
		part.size = Vector2.ONE * MINIMAP_SIZE
		_frame.add_child(part)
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

	_zone_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_zone_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_zone_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_zone_banner.offset_top = ZONE_BANNER_TOP
	_zone_banner_style.bg_color = ZONE_OUTER_BG
	_zone_banner_style.border_color = ZONE_OUTER_BORDER
	_zone_banner_style.set_border_width_all(3)
	_zone_banner_style.set_corner_radius_all(8)
	_zone_banner_style.content_margin_left = 22.0
	_zone_banner_style.content_margin_right = 22.0
	_zone_banner_style.content_margin_top = 8.0
	_zone_banner_style.content_margin_bottom = 8.0
	_zone_banner.add_theme_stylebox_override("panel", _zone_banner_style)
	_zone_banner_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_zone_banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_zone_banner_label.add_theme_font_size_override("font_size", ZONE_BANNER_FONT_SIZE)
	_zone_banner_label.add_theme_color_override("font_color", Color("ffffff"))
	_zone_banner_label.add_theme_color_override("font_outline_color", ArtStyle.MARKER_OUTLINE_COLOR)
	_zone_banner_label.add_theme_constant_override("outline_size", 8)
	_zone_banner.add_child(_zone_banner_label)
	_zone_banner.hide()
	add_child(_zone_banner)
	set_process(false)


func _process(_delta: float) -> void:
	var has_collapse := _warning_active and _map != null and _map.is_collapse_warning_active()
	var barriers := _map.get_zone_barriers() if _map != null else null
	var has_zone_warning := barriers != null and barriers.has_active_warning()
	if not has_collapse and not has_zone_warning:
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
	set_process(false)
	_dots.clear()
	_spectator_tile = NO_SPECTATOR_TILE
	_marks.queue_redraw()
	_label.hide()
	_zone_banner.hide()
	_image = map.minimap()
	_texture = ImageTexture.create_from_image(_image)
	_picture.texture = _texture
	if _map.get_zone_barriers() != null and _map.get_zone_barriers().has_active_warning():
		set_process(true)
	_marks.queue_redraw()


## Shows the prominent 5-second countdown banner before a zone barrier unlocks, or a brief open banner right after.
func show_zone_unlock_status(elapsed_ms: int) -> void:
	if _map == null or _map.get_zone_barriers() == null:
		_zone_banner.hide()
		return
	var barriers := _map.get_zone_barriers()
	var warn := barriers.get_active_warning(elapsed_ms)
	if not warn.is_empty():
		set_process(true)
		var is_center: bool = warn.is_center
		var secs := maxi(1, ceili(float(warn.remaining_ms) / 1000.0))
		_zone_banner_style.bg_color = ZONE_CENTER_BG if is_center else ZONE_OUTER_BG
		_zone_banner_style.border_color = ZONE_CENTER_BORDER if is_center else ZONE_OUTER_BORDER
		_zone_banner_label.text = "%s IN %ds" % [str(warn.label), secs]
		_zone_banner.show()
		return
	var opened := barriers.get_recent_unlock(elapsed_ms, 2000)
	if not opened.is_empty():
		var is_center: bool = opened.is_center
		_zone_banner_style.bg_color = ZONE_CENTER_BG if is_center else ZONE_OUTER_BG
		_zone_banner_style.border_color = ZONE_CENTER_BORDER if is_center else ZONE_OUTER_BORDER
		_zone_banner_label.text = str(opened.open_label)
		_zone_banner.show()
		return
	_zone_banner.hide()


## Shows or clears the flashing collapse-warning band on the minimap (#108).
func show_collapse_warning(warning: Variant) -> void:
	var active := warning is Dictionary and _map != null and _map.is_collapse_warning_active()
	if active == _warning_active and not active:
		return
	_warning_active = active
	var barriers := _map.get_zone_barriers() if _map != null else null
	set_process(_warning_active or (barriers != null and barriers.has_active_warning()))
	_marks.queue_redraw()


## Keeps the minimap in step with the board: blown-up crates and holes, and a full map after a resync. tiles is
## empty after a full map.
func _on_tiles_changed(tiles: Array[Vector2i]) -> void:
	if _map.get_zone_barriers() != null:
		_marks.queue_redraw()
	if tiles.is_empty():
		_image = _map.minimap()
	else:
		var run := Rect2i()
		var run_color := Color.TRANSPARENT
		@warning_ignore("integer_division")
		var pixels := _image.get_width() / _map.map_size().x
		for tile in tiles:
			var color := _map.minimap_color(tile)
			if color.a == 0.0:
				continue
			var pixel := tile * pixels
			if color == run_color and pixel.y == run.position.y and pixel.x == run.end.x:
				run.size.x += pixels
			else:
				if run.has_area():
					_image.fill_rect(run, run_color)
				run = Rect2i(pixel, Vector2i.ONE * pixels)
				run_color = color
		if not run.has_area():
			return
		_image.fill_rect(run, run_color)
	if not _upload_pending:
		_upload_pending = true
		get_tree().process_frame.connect(_upload_minimap, CONNECT_ONE_SHOT)


func _upload_minimap() -> void:
	_upload_pending = false
	if Vector2i(_texture.get_size()) == _image.get_size():
		_texture.update(_image)
	else:
		_texture.set_image(_image)


## tile is yours (or Vector2i(-1, -1) when hidden). squadmates holds your living squadmates;
## ghost_squadmates holds squadmates currently playing as ghosts (#112).
func show_players(
		tile: Vector2i,
		squadmates: Array[Vector2i],
		self_color: Color = ArtStyle.SELF_COLOR,
		ghost_squadmates: Array[Vector2i] = []
) -> void:
	var dots: Array[Dictionary] = []
	for ghost_mate in ghost_squadmates:
		dots.append({"tile": ghost_mate, "color": ArtStyle.GHOST_TINT})
	for mate in squadmates:
		dots.append({"tile": mate, "color": ArtStyle.SQUAD_COLOR})
	if tile.x >= 0 and tile.y >= 0:
		dots.append({"tile": tile, "color": self_color})
	if dots == _dots:
		return
	_dots = dots
	_marks.queue_redraw()

	if tile.x < 0 or tile.y < 0:
		return
	var area := _map.area_name(tile)
	if area != _area:
		_area = area
		_show_area()


## The watched player has a separate marker, even if they are outside your squad.
func set_spectator_tile(tile: Vector2i = NO_SPECTATOR_TILE) -> void:
	if _spectator_tile != tile:
		_spectator_tile = tile
		_marks.queue_redraw()


## The minimap, which the squad markers keep clear of (match.gd).
func screen_panels() -> Array[Control]:
	return [_frame]


## A more important notice can occupy the area-name slot without hiding the minimap.
func set_area_notice_suppressed(suppressed: bool) -> void:
	_area_notice_suppressed = suppressed
	if suppressed:
		_label.hide()


func _show_area() -> void:
	if _tween != null:
		_tween.kill()
	_label.visible = not _area.is_empty() and not _area_notice_suppressed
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
		tint.a = 0.55 + flash * 0.3
		var border := CollapseWarningView.SAFE_BORDER_EARLY.lerp(CollapseWarningView.SAFE_BORDER_URGENT, progress)
		if warning_view.is_island_shaped():
			var band := warning_view.get_island_band()
			if band != null:
				_marks.draw_texture_rect(band.minimap_band, board, false, tint)
				_marks.draw_texture_rect(band.minimap_border, board, false, border)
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
	if _map.get_zone_barriers() != null:
		_map.get_zone_barriers().draw_minimap(_marks, corner, tile_size)
	for dot in _dots:
		var at := corner + (Vector2(dot.tile) + Vector2.ONE / 2.0) * tile_size
		_marks.draw_circle(at, DOT_RADIUS + 2.0, ArtStyle.MARKER_OUTLINE_COLOR)
		_marks.draw_circle(at, DOT_RADIUS, dot.color)
	if _map.is_in_bounds(_spectator_tile):
		var at := corner + (Vector2(_spectator_tile) + Vector2.ONE / 2.0) * tile_size
		var inset := Vector2.ONE * (SPECTATOR_MARK_RADIUS + 2.0)
		at = at.clamp(inset, Vector2.ONE * MINIMAP_SIZE - inset)
		_draw_spectator_marker(at)


func _draw_spectator_marker(at: Vector2) -> void:
	var top := at + Vector2.UP * SPECTATOR_MARK_RADIUS
	var outline := PackedVector2Array([
		top,
		at + Vector2.RIGHT * SPECTATOR_MARK_RADIUS,
		at + Vector2.DOWN * SPECTATOR_MARK_RADIUS,
		at + Vector2.LEFT * SPECTATOR_MARK_RADIUS,
		top,
	])
	_marks.draw_polyline(outline, ArtStyle.MARKER_OUTLINE_COLOR, 5.0, true)
	_marks.draw_polyline(outline, ArtStyle.SPECTATOR_FOCUS_COLOR, 2.0, true)
	_marks.draw_circle(at, 2.0, ArtStyle.SPECTATOR_FOCUS_COLOR, true, -1.0, true)
