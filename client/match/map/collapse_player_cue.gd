@tool
class_name CollapsePlayerCue
extends Node2D
## Draws the local player's personal collapse countdown (!, 3, 2, 1) and smart BFS
## escape arrow while standing on a collapsing tile (#437).
##
## Instantiated by match.gd above players and explosions so the cue stays readable
## during combat without editing match.tscn or player.tscn.

const ArtStyle = preload("res://match/art_style.gd")
const CollapseWarningView = preload("res://match/map/collapse_warning.gd")
const PALETTE = preload("res://screens/ui/ui_palette.tres")

const POP_DURATION_SEC := 0.22
const ARROW_HOP_STEPS := [0, 0, 1, 2, 3, 2, 1, 0]
const GLYPH_CELL := 16

const GLYPH_EXCLAMATION := [
	".....######.....",
	"....#HHHHHH#....",
	"....#HYYYYH#....",
	"....#HYYYYD#....",
	".....#YYYD#.....",
	".....#YYYD#.....",
	".....#YYYD#.....",
	".....#DDDD#.....",
	"......####......",
	"................",
	".....######.....",
	"....#HYYYYD#....",
	"....#YDDDDD#....",
	".....######.....",
]

const GLYPH_THREE := [
	"...##########...",
	"..#HHHHHHHHHH#..",
	"..#HYYYYYYYYD#..",
	"..#DD####YYYD#..",
	"........#YYYD#..",
	"....#####YYYD#..",
	"...#HYYYYYYD#...",
	"...#DDDDDYYYD#..",
	"........#YYYD#..",
	"..#HH####YYYD#..",
	"..#HYYYYYYYYD#..",
	"..#DDDDDDDDDD#..",
	"...##########...",
]

const GLYPH_TWO := [
	"...##########...",
	"..#HHHHHHHHHH#..",
	"..#HYYYYYYYYD#..",
	"..#DD####YYYD#..",
	"........#YYYD#..",
	".....####YYYD#..",
	"...##HYYYYYD#...",
	"..#HYYYYYDD#....",
	"..#HYYYDD##.....",
	"..#HYYY######...",
	"..#HYYYYYYYYD#..",
	"..#DDDDDDDDDD#..",
	"...##########...",
]

const GLYPH_ONE := [
	".....######.....",
	"....#HHHHHH#....",
	"...#HHYYYYD#....",
	"..#HYYYYYYD#....",
	"..#DDD#YYYD#....",
	"......#YYYD#....",
	"......#YYYD#....",
	"......#YYYD#....",
	"......#YYYD#....",
	"...####YYYD###..",
	"..#HYYYYYYYYYD#.",
	"..#DDDDDDDDDDD#.",
	"...###########..",
]

const PERSONAL_ARROW := [
	".......##.......",
	"......#WW#......",
	".....#WGGW#.....",
	"....#WGGGG#.....",
	"...#WGGGGGG#....",
	"..#WGGGGGGGGD#..",
	".#WGGGGGGGGGGD#.",
	".#DDD#GGGG#DDD#.",
	"..####GGGG####..",
	".....#GGGG#.....",
	".....#GGGG#.....",
	".....#DDDD#.....",
	"......####......",
]

const CRATE_WARN_BADGE := [
	"...##########...",
	"..#HYYYYYYYYD#..",
	"..#Y#DDDDDD#Y#..",
	"..#YD#HHHH#DY#..",
	"..#YDD#YY#DDY#..",
	"..#YDD#YY#DDY#..",
	"..#YDDD##DDDY#..",
	"..#YDD#YY#DDY#..",
	"..#Y#DDDDDD#Y#..",
	"..#DDDDDDDDDD#..",
	"...##########...",
]

const TRAPPED_CROSS := [
	"....###..###....",
	"...#HYY##YYH#...",
	"...#HYYYYYYD#...",
	"....#HYYYYD#....",
	".....#YYYY#.....",
	"....#HYYYYD#....",
	"...#HYYYYYYD#...",
	"...#DDDDDDDD#...",
	"....###..###....",
]

var _glyphs: Texture2D
var _clear_arrows: Texture2D
var _crate_arrows: Texture2D
var _badges: Texture2D

var _active := false
var _tile_size := 96.0
var _remaining_sec := 0.0
var _display_digit := 0 # 4 = '!', 3 = '3', 2 = '2', 1 = '1'
var _escape_status: int = CollapseWarningView.EscapeStatus.SAFE
var _escape_dir := Vector2i.ZERO
var _escape_steps := 0
var _anim_time := 0.0
var _pop_elapsed := POP_DURATION_SEC


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	if Engine.is_editor_hint():
		set_process(false)
		return
	_ensure_textures()
	clear()


func configure(tile_size: float) -> void:
	_tile_size = maxf(tile_size, 1.0)
	queue_redraw()


func update_cue(
		in_danger: bool,
		world_pos: Vector2,
		remaining_sec: float,
		route: Dictionary
) -> void:
	if not in_danger:
		clear()
		return
	global_position = world_pos
	_remaining_sec = maxf(0.0, remaining_sec)
	var next_digit := _digit_for_remaining(_remaining_sec)
	if not _active or next_digit != _display_digit:
		_pop_elapsed = 0.0
	_display_digit = next_digit
	_escape_status = int(route.get("status", CollapseWarningView.EscapeStatus.CLEAR))
	var raw_dir: Variant = route.get("direction", Vector2i.ZERO)
	_escape_dir = raw_dir if raw_dir is Vector2i else Vector2i.ZERO
	_escape_steps = int(route.get("steps", 0))
	if not _active:
		_active = true
		_anim_time = 0.0
		show()
		set_process(true)
	queue_redraw()


func clear() -> void:
	if not _active and not visible:
		return
	_active = false
	_remaining_sec = 0.0
	_display_digit = 0
	_escape_status = CollapseWarningView.EscapeStatus.SAFE
	_escape_dir = Vector2i.ZERO
	_escape_steps = 0
	_anim_time = 0.0
	_pop_elapsed = POP_DURATION_SEC
	hide()
	set_process(false)


func is_cue_active() -> bool:
	return _active


func get_display_digit() -> int:
	return _display_digit


func get_escape_status() -> int:
	return _escape_status


func get_escape_direction() -> Vector2i:
	return _escape_dir


func _process(delta: float) -> void:
	if not _active:
		set_process(false)
		return
	_anim_time += delta
	if _pop_elapsed < POP_DURATION_SEC:
		_pop_elapsed = minf(_pop_elapsed + delta, POP_DURATION_SEC)
	queue_redraw()


func _draw() -> void:
	if Engine.is_editor_hint() or not _active:
		return
	_ensure_textures()
	var art_scale := _tile_size / float(ArtStyle.TILE_SIZE)

	# 1. Retro arcade pixel countdown above the player (! at 5-4s, 3 -> 2 -> 1), clear of self_arrow.
	var pop_t := 1.0 - clampf(_pop_elapsed / POP_DURATION_SEC, 0.0, 1.0)
	var scale_boost := 1.0 + (0.35 if _display_digit <= 2 else 0.22) * pop_t * pop_t
	var bob_y := -roundf(0.5 + 0.5 * sin(_anim_time * 6.0)) * art_scale
	var glyph_size := Vector2.ONE * (float(GLYPH_CELL) * art_scale * scale_boost)
	var up_escape := _escape_dir == Vector2i.UP and _escape_status != CollapseWarningView.EscapeStatus.TRAPPED
	var countdown_x := -8.5 * art_scale if up_escape else 0.0
	var glyph_center := Vector2(countdown_x, -25.0 * art_scale + bob_y).snapped(Vector2.ONE * art_scale)
	var frame := _frame_for_digit(_display_digit)
	var glyph_src := Rect2(frame * GLYPH_CELL, 0, GLYPH_CELL, GLYPH_CELL)
	draw_texture_rect_region(_glyphs, Rect2(glyph_center - glyph_size * 0.5, glyph_size), glyph_src)

	# 2. Smart personal escape direction cue.
	if _escape_status == CollapseWarningView.EscapeStatus.TRAPPED:
		var badge_size := Vector2.ONE * (float(GLYPH_CELL) * art_scale * 0.85)
		var badge_pos := (glyph_center + Vector2(12.5 * art_scale, 0.0)).snapped(Vector2.ONE * art_scale)
		draw_texture_rect_region(_badges, Rect2(badge_pos - badge_size * 0.5, badge_size), Rect2(GLYPH_CELL, 0, GLYPH_CELL, GLYPH_CELL))
		return

	var dir_idx := _direction_index(_escape_dir)
	if dir_idx < 0:
		return
	var hop := float(ARROW_HOP_STEPS[int(_anim_time * 12.0) % ARROW_HOP_STEPS.size()]) * art_scale
	var base_offset := _arrow_anchor(_escape_dir, art_scale)
	var arrow_center := (base_offset + Vector2(_escape_dir) * hop).snapped(Vector2.ONE * art_scale)
	var arrow_size := Vector2.ONE * (float(GLYPH_CELL) * art_scale * 0.95)
	var arrow_src := Rect2(dir_idx * GLYPH_CELL, 0, GLYPH_CELL, GLYPH_CELL)

	# Subtle breadcrumb dots behind the arrow when safety is more than one step away.
	if _escape_steps > 1:
		var dot_color := PALETTE.green if _escape_status == CollapseWarningView.EscapeStatus.CLEAR else PALETTE.orange
		var dot_pos := (base_offset - Vector2(_escape_dir) * (4.0 * art_scale)).snapped(Vector2.ONE * art_scale)
		draw_rect(Rect2(dot_pos - Vector2.ONE * (1.5 * art_scale), Vector2.ONE * (3.0 * art_scale)), PALETTE.ink, true)
		draw_rect(Rect2(dot_pos - Vector2.ONE * (0.5 * art_scale), Vector2.ONE * art_scale), dot_color, true)

	var atlas := _clear_arrows if _escape_status == CollapseWarningView.EscapeStatus.CLEAR else _crate_arrows
	draw_texture_rect_region(atlas, Rect2(arrow_center - arrow_size * 0.5, arrow_size), arrow_src)

	if _escape_status == CollapseWarningView.EscapeStatus.BLOCKED_CRATE:
		var badge_size := Vector2.ONE * (float(GLYPH_CELL) * art_scale * 0.68)
		var perp := Vector2(-_escape_dir.y, _escape_dir.x)
		var badge_center := (arrow_center + perp * (8.5 * art_scale)).snapped(Vector2.ONE * art_scale)
		draw_texture_rect_region(_badges, Rect2(badge_center - badge_size * 0.5, badge_size), Rect2(0, 0, GLYPH_CELL, GLYPH_CELL))


static func _digit_for_remaining(remaining_sec: float) -> int:
	if remaining_sec <= 1.0:
		return 1
	if remaining_sec <= 2.0:
		return 2
	if remaining_sec <= 3.0:
		return 3
	return 4


static func _frame_for_digit(digit: int) -> int:
	match digit:
		3:
			return 1
		2:
			return 2
		1:
			return 3
		_:
			return 0


static func _direction_index(dir: Vector2i) -> int:
	for i in range(CollapseWarningView.DIRECTIONS.size()):
		if CollapseWarningView.DIRECTIONS[i] == dir:
			return i
	return -1


static func _arrow_anchor(dir: Vector2i, art_scale: float) -> Vector2:
	if dir == Vector2i.UP:
		return Vector2(8.5 * art_scale, -25.0 * art_scale)
	if dir == Vector2i.DOWN:
		return Vector2(0.0, 19.5 * art_scale)
	return Vector2(float(dir.x) * 15.0 * art_scale, -2.0 * art_scale)


func _ensure_textures() -> void:
	if _glyphs != null:
		return
	_glyphs = _build_glyph_atlas()
	_clear_arrows = _build_arrow_atlas({
		"#": PALETTE.ink,
		"W": PALETTE.text,
		"G": PALETTE.green,
		"D": Color("2d8b5d"),
	})
	_crate_arrows = _build_arrow_atlas({
		"#": PALETTE.ink,
		"W": PALETTE.yellow_light,
		"G": PALETTE.orange,
		"D": PALETTE.orange_dark,
	})
	_badges = _build_badges_atlas()


static func _build_glyph_atlas() -> ImageTexture:
	var atlas := Image.create(GLYPH_CELL * 4, GLYPH_CELL, false, Image.FORMAT_RGBA8)
	var specs := [
		{
			"pattern": GLYPH_EXCLAMATION,
			"colors": {"#": PALETTE.ink, "H": PALETTE.yellow_light, "Y": PALETTE.yellow, "D": PALETTE.yellow_dark},
		},
		{
			"pattern": GLYPH_THREE,
			"colors": {"#": PALETTE.ink, "H": PALETTE.gold, "Y": PALETTE.orange, "D": PALETTE.orange_dark},
		},
		{
			"pattern": GLYPH_TWO,
			"colors": {"#": PALETTE.ink, "H": PALETTE.pink, "Y": PALETTE.red, "D": PALETTE.red_dark},
		},
		{
			"pattern": GLYPH_ONE,
			"colors": {"#": PALETTE.ink, "H": PALETTE.text, "Y": PALETTE.red, "D": PALETTE.red_dark},
		},
	]
	for idx in range(specs.size()):
		var pattern: Array = specs[idx].pattern
		var colors: Dictionary = specs[idx].colors
		var top := (GLYPH_CELL - pattern.size()) >> 1
		for y in range(pattern.size()):
			var row: String = pattern[y]
			for x in range(mini(GLYPH_CELL, row.length())):
				var ch := row[x]
				if ch != ".":
					atlas.set_pixel(idx * GLYPH_CELL + x, top + y, colors[ch])
	return ImageTexture.create_from_image(atlas)


static func _build_arrow_atlas(colors: Dictionary) -> ImageTexture:
	var atlas := Image.create(GLYPH_CELL * 4, GLYPH_CELL, false, Image.FORMAT_RGBA8)
	var icon := Image.create(GLYPH_CELL, GLYPH_CELL, false, Image.FORMAT_RGBA8)
	var top := (GLYPH_CELL - PERSONAL_ARROW.size()) >> 1
	for y in range(PERSONAL_ARROW.size()):
		var row: String = PERSONAL_ARROW[y]
		for x in range(mini(GLYPH_CELL, row.length())):
			var ch := row[x]
			if ch != ".":
				icon.set_pixel(x, top + y, colors[ch])
	for i in range(4):
		atlas.blit_rect(icon, Rect2i(0, 0, GLYPH_CELL, GLYPH_CELL), Vector2i(i * GLYPH_CELL, 0))
		icon.rotate_90(CLOCKWISE)
	return ImageTexture.create_from_image(atlas)


static func _build_badges_atlas() -> ImageTexture:
	var atlas := Image.create(GLYPH_CELL * 2, GLYPH_CELL, false, Image.FORMAT_RGBA8)
	var crate_colors := {"#": PALETTE.ink, "H": PALETTE.yellow_light, "Y": PALETTE.orange, "D": PALETTE.orange_dark}
	var top0 := (GLYPH_CELL - CRATE_WARN_BADGE.size()) >> 1
	for y in range(CRATE_WARN_BADGE.size()):
		var row: String = CRATE_WARN_BADGE[y]
		for x in range(mini(GLYPH_CELL, row.length())):
			var ch := row[x]
			if ch != ".":
				atlas.set_pixel(x, top0 + y, crate_colors[ch])
	var trap_colors := {"#": PALETTE.ink, "H": PALETTE.pink, "Y": PALETTE.red, "D": PALETTE.red_dark}
	var top1 := (GLYPH_CELL - TRAPPED_CROSS.size()) >> 1
	for y in range(TRAPPED_CROSS.size()):
		var row: String = TRAPPED_CROSS[y]
		for x in range(mini(GLYPH_CELL, row.length())):
			var ch := row[x]
			if ch != ".":
				atlas.set_pixel(GLYPH_CELL + x, top1 + y, trap_colors[ch])
	return ImageTexture.create_from_image(atlas)
