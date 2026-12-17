@tool
extends Node2D

## Tile coordinates in the atlas of map_tiles.tres. Keep this order when replacing map_tiles.png.
const SOURCE_ID := 0
const FLOOR := Vector2i(0, 0)
const FLOOR_ALT := Vector2i(1, 0)
const SOLID_WALL := Vector2i(2, 0)
const BREAKABLE_WALL := Vector2i(3, 0)
const BYTE_FLOOR := 46 # '.'
const BYTE_SOLID := 35 # '#'
const BYTE_BREAKABLE := 43 # '+'
const BYTE_HOLE := 126 # '~'
## Power-up tiles (#145, #318, #319, #320, #322), in the order of assets/power_ups/power_ups.png: extra bomb, longer blast,
## speed, kick, shield, heal, the rare remote, pierce, throw glove and bomb pass, fast fuse, and the cursed Mischief Skull.
## They are floor that a player picks up by walking onto it.
const POWER_UP_TILES := "brskphdxtwfc"
## Rare power-ups. Their icons have a coloured outline and pulse on the map.
const RARE_POWER_UPS := "dxtw"
## Cursed pickups (#322). Their icons have a purple aura and pulse on the map.
const CURSED_POWER_UPS := "c"
const RARE_PULSE_SECONDS := 0.6
const POWER_UPS_TEX := preload("res://assets/power_ups/power_ups.png")
const MAP_TILES_TEX := preload("res://assets/map/map_tiles.png")
const COLLAPSE_WARNING_SCENE := preload("res://match/map/collapse_warning.tscn")
const CollapseWarningView = preload("res://match/map/collapse_warning.gd")
const Island = preload("res://match/map/island.gd")
const IslandPillars = preload("res://match/map/island_pillars.gd")
const HealingTiles = preload("res://match/map/healing_tiles.gd")
const VolcanicVents = preload("res://match/map/volcanic_vents.gd")
const ZoneBarriers = preload("res://match/map/zone_barriers.gd")
## Above players (0 to 2) and below bombs (4), so nobody can hide a bomb behind a tree.
const OVERHANG_Z_INDEX := 3
## How solid an object looks while a player is behind it, and how long it takes to change. Otherwise it is opaque.
const OVERHANG_ALPHA := 0.5
const OVERHANG_FADE_SECONDS := 0.12
const FRAME_WIDTH := 5.0
const FRAME_COLOR := Color("38555b")
const COLLAPSED_COLOR := Color("111822")
## Matches the surrounding ocean colour in assets/map/island/ground.png (VOID in make_island.gd).
const ISLAND_VOID_COLOR := Color("101a3c")
const CLIFF_TOP_COLOR := Color("8c4a36")
const CLIFF_MID_COLOR := Color("4c4852")
const CLIFF_SIDE_COLOR := Color(0.298, 0.282, 0.322, 0.55)
const FALL_DURATION_SEC := 0.58
const FALL_STEP_DELAY_SEC := 0.05
const FALL_JITTER_DELAY_SEC := 0.06
const FALL_MAX_JITTER_DELAY_SEC := 0.15
const FALL_TILES_PER_SEC := 1800.0
const FALL_CULL_PAD_TILES := 5
const MINIMAP_COLORS := {".": Color("ffcb8d"), "#": Color("5f7160"), "+": Color("e46d3a"), "~": COLLAPSED_COLOR}

const BLAST_DIRECTIONS: Array[Vector2i] = [
	Vector2i.UP,
	Vector2i.DOWN,
	Vector2i.LEFT,
	Vector2i.RIGHT,
]

## The map shown in the Godot editor only, so map.tscn and match.tscn have something to look at.
## A copy of the server's test arena in server/src/game.js. Change it freely: the game always shows
## the map from match_start, and these rows are never saved into a scene.
const EDITOR_PREVIEW: Array[String] = [
	"################",
	"#..............#",
	"#..............#",
	"#..............#",
	"#..............#",
	"#..............#",
	"#.......+......#",
	"#..............#",
	"#..............#",
	"#..............#",
	"#..............#",
	"################",
]

## Sent when tiles change during a match, with the changed tiles, or with none after a full map.
signal tiles_changed(tiles: Array[Vector2i])

var _size := Vector2i.ZERO
var _tile_bytes := PackedByteArray()
var _tile_void_visible := PackedByteArray()
var _has_holes := false
var _fall_x := PackedInt32Array()
var _fall_y := PackedInt32Array()
var _fall_kind := PackedByteArray()
var _fall_started := PackedByteArray()
var _fall_start_at := PackedFloat32Array()
var _fall_time := 0.0
var _fall_hash := PackedFloat32Array()
var _fall_color := PackedColorArray()
var _last_void_bounds := Rect2i()
var _void_overlay: Node2D
var _collapse_overlay: Node2D
var _collapse_warning: CollapseWarningView
## The healing tiles (#144), over the ground and under holes and players.
var _healing: HealingTiles
## The volcanic vent tiles (#290), over the ground and under holes and players.
var _volcanic_vents: VolcanicVents
## Locked zone energy barriers (#388), over the tiles and under collapsed holes.
var _zone_barriers: ZoneBarriers
## The optional match_start.map.name and terrain (#121). "" if the server sends none.
var _name := ""
var _terrain := ""
## The picture under the tiles of a map that has one, or null. It already shows the walls in Island.ROWS.
var _picture: Sprite2D
var _ground_image: Image
var _use_coastline_collapse := false
var _symmetric_final := false
var _island_dist_sq := PackedInt32Array()
var _island_solid := PackedByteArray()
var _default_tile_set: TileSet
var _island_tile_texture: ImageTexture
## The upper part of the object over each tile, and those with a player behind them.
var _overhangs: Dictionary[Vector2i, Sprite2D] = {}
var _faded: Dictionary[Sprite2D, bool] = {}
var _fade_tweens: Dictionary[Sprite2D, Tween] = {}
## The icon on each power-up tile, in a layer over the tiles (#145).
var _power_up_layer: Node2D
var _power_up_sprites: Dictionary[Vector2i, Sprite2D] = {}
## Power-ups that appeared on plain floor in tile changes since take_dropped_power_ups() (#270). A wall that breaks
## uncovers its power-up from '+', so a power-up that appears on '.' is one a knocked-out player dropped.
var _dropped_power_ups: Array[Vector2i] = []

@onready var _tiles: TileMapLayer = $Tiles


func _ready() -> void:
	if Engine.is_editor_hint():
		set_process(false)
		_show_editor_preview()
		return
	_healing = HealingTiles.new()
	add_child(_healing)
	_volcanic_vents = VolcanicVents.new()
	add_child(_volcanic_vents)
	_zone_barriers = ZoneBarriers.new()
	add_child(_zone_barriers)
	# Drawn above Tiles so collapsing tiles never need TileMapLayer quadrant rebuilds.
	_void_overlay = Node2D.new()
	add_child(_void_overlay)
	_void_overlay.hide()
	_void_overlay.draw.connect(_draw_void)

	_collapse_overlay = Node2D.new()
	_collapse_overlay.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_collapse_overlay)
	_collapse_overlay.hide()
	_collapse_overlay.draw.connect(_draw_collapse)

	_power_up_layer = Node2D.new()
	_power_up_layer.name = "PowerUps"
	_power_up_layer.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(_power_up_layer)

	# Instantiated from code so map.tscn stays untouched by #108.
	_collapse_warning = COLLAPSE_WARNING_SCENE.instantiate() as CollapseWarningView
	add_child(_collapse_warning)


func _process(delta: float) -> void:
	if _has_holes:
		var bounds := _visible_tile_bounds(1)
		if bounds != _last_void_bounds:
			_last_void_bounds = bounds
			_void_overlay.queue_redraw()
	if not _fall_x.is_empty():
		_step_collapse_animations(delta)


func _step_collapse_animations(delta: float) -> void:
	_fall_time += delta
	var count := _fall_x.size()
	var remaining := 0
	var void_needs_redraw := false
	for i in range(count):
		var age := _fall_time - _fall_start_at[i]
		if _fall_started[i] == 0 and age >= 0.0:
			_fall_started[i] = 1
			var idx := _fall_y[i] * _size.x + _fall_x[i]
			if _tile_bytes[idx] == BYTE_HOLE:
				_tile_void_visible[idx] = 1
				void_needs_redraw = true
		if age >= FALL_DURATION_SEC:
			continue
		if remaining != i:
			_fall_x[remaining] = _fall_x[i]
			_fall_y[remaining] = _fall_y[i]
			_fall_kind[remaining] = _fall_kind[i]
			_fall_started[remaining] = _fall_started[i]
			_fall_start_at[remaining] = _fall_start_at[i]
			_fall_hash[remaining] = _fall_hash[i]
			_fall_color[remaining] = _fall_color[i]
		remaining += 1
	if remaining != count:
		_fall_x.resize(remaining)
		_fall_y.resize(remaining)
		_fall_kind.resize(remaining)
		_fall_started.resize(remaining)
		_fall_start_at.resize(remaining)
		_fall_hash.resize(remaining)
		_fall_color.resize(remaining)
	if void_needs_redraw:
		_void_overlay.queue_redraw()
	if remaining == 0:
		_fall_time = 0.0
		_collapse_overlay.hide()
	else:
		_collapse_overlay.queue_redraw()


## Fills the board from a Protocol v0 map. Returns false and keeps the current board if the map is invalid.
## Pass use_coastline_collapse = true when match_start.collapseShape == "coastline".
func set_layout(layout: Dictionary, use_coastline_collapse: bool = false, symmetric_final: bool = false) -> bool:
	return _apply_layout(layout, true, use_coastline_collapse, symmetric_final)


func _apply_layout(layout: Dictionary, reset_warning: bool, use_coastline_collapse: bool, symmetric_final: bool) -> bool:
	var raw_width: Variant = layout.get("width")
	var raw_height: Variant = layout.get("height")
	var tiles: Variant = layout.get("tiles", null)
	if not _is_positive_int(raw_width) or not _is_positive_int(raw_height):
		push_error("Map.set_layout() requires positive integer dimensions and one tile character (., #, +, ~ or a power-up) per cell.")
		return false

	var width := int(raw_width)
	var height := int(raw_height)
	if (
		not (tiles is String)
		or tiles.length() != width * height
		or _count_known_tiles(tiles) != tiles.length()
	):
		push_error("Map.set_layout() requires positive integer dimensions and one tile character (., #, +, ~ or a power-up) per cell.")
		return false

	var map_name: Variant = layout.get("name")
	var terrain: Variant = layout.get("terrain")
	_name = map_name if map_name is String else ""
	_terrain = terrain if terrain is String and terrain.length() == tiles.length() else ""
	var is_island := _name == Island.NAME and Vector2i(width, height) == Island.size()
	_use_coastline_collapse = is_island and use_coastline_collapse
	_symmetric_final = _use_coastline_collapse and symmetric_final
	_show_picture(is_island)
	_sync_coastline_shape()
	_fill(_tiles, Vector2i(width, height), tiles, reset_warning)
	_hide_collapsed_overhangs()
	_place_healing_tiles()
	_place_volcanic_vents()
	return true


func _place_healing_tiles() -> void:
	if _healing == null:
		return
	var cells: Array[Vector2i] = []
	for i in _terrain.length():
		if _terrain[i] == "h":
			@warning_ignore("integer_division")
			cells.append(Vector2i(i % _size.x, i / _size.x))
	_healing.cell_size = Vector2(tile_size())
	_healing.cell_origin = func(cell: Vector2i) -> Vector2: return tile_center(cell) - Vector2(tile_size()) / 2.0
	_healing.is_open = func(cell: Vector2i) -> bool: return tile_at(cell) == "."
	_healing.set_cells(cells)


## match_start.healCooldownMs, or -1 when the server sends none.
func set_heal_cooldown_ms(value: int) -> void:
	if _healing != null:
		_healing.set_cooldown_ms(value)


## The snapshot's healCooldowns. Tiles not in it are ready.
func show_heal_cooldowns(cooldowns: Variant) -> void:
	if _healing != null:
		_healing.show_cooldowns(cooldowns)


## 1 when the healing tile at cell is ready, less while it rests, and 0 if there is none.
func heal_charge(tile: Vector2i) -> float:
	if _healing == null or not _healing.cells.has(tile):
		return 0.0
	return _healing.charge(tile)


func _place_volcanic_vents() -> void:
	if _volcanic_vents == null:
		return
	var cells: Array[Vector2i] = []
	for i in _terrain.length():
		if _terrain[i] == "v":
			@warning_ignore("integer_division")
			cells.append(Vector2i(i % _size.x, i / _size.x))
	_volcanic_vents.cell_size = Vector2(tile_size())
	_volcanic_vents.cell_origin = func(cell: Vector2i) -> Vector2: return tile_center(cell) - Vector2(tile_size()) / 2.0
	_volcanic_vents.is_open = func(cell: Vector2i) -> bool: return tile_at(cell) != "~"
	_volcanic_vents.set_cells(cells)


## Updates the deterministic volcanic vent visuals from the snapshot's elapsedMs (#290).
func show_volcanic_vents(elapsed_ms: int) -> void:
	if _volcanic_vents != null:
		_volcanic_vents.show_elapsed(elapsed_ms)


func vent_phase() -> String:
	return _volcanic_vents.current_phase() if _volcanic_vents != null else "calm"


## Puts the island's picture under the tiles, or takes it away. It goes first among the children, so the tiles,
## holes and collapse warnings are drawn over it.
func _show_picture(shown: bool) -> void:
	if shown == (_picture != null):
		for sprite: Sprite2D in _overhangs.values():
			sprite.show()
		return
	if not shown:
		_picture.queue_free()
		_picture = null
		_ground_image = null
		_island_dist_sq.clear()
		_island_solid.clear()
		_overhangs.clear()
		_faded.clear()
		_fade_tweens.clear()
		_tiles.tile_set = _default_tile_set
		_island_tile_texture = null
		return
	_picture = Sprite2D.new()
	_picture.texture = Island.GROUND
	_picture.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_picture.centered = false
	_picture.position = _tiles.position
	_picture.scale = Vector2(Island.size() * tile_size()) / Island.GROUND.get_size()
	add_child(_picture)
	move_child(_picture, 0)
	_ground_image = Island.GROUND.get_image()
	_add_overhangs()
	# Change a copy, so map_tiles.tres and other maps keep their own look.
	_default_tile_set = _tiles.tile_set
	_island_tile_texture = IslandPillars.build_texture()
	_tiles.tile_set = IslandPillars.configure_tile_set(_default_tile_set, SOURCE_ID, _island_tile_texture)


func _sync_coastline_shape() -> void:
	if _use_coastline_collapse:
		if _island_dist_sq.is_empty():
			_island_dist_sq = CollapseWarningView.build_island_dist_sq(Island.Rows.ROWS)
			_island_solid = CollapseWarningView.build_solid_mask(Island.Rows.ROWS)
	else:
		_island_dist_sq.clear()
		_island_solid.clear()


## One sprite for the upper part of each standing object, so each can fade on its own.
func _add_overhangs() -> void:
	var tile := Island.OVERHANG.get_size() / Vector2(Island.size())
	for rect: Rect2i in Island.Rows.OVERHANGS:
		var sprite := Sprite2D.new()
		sprite.texture = Island.OVERHANG
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		sprite.region_enabled = true
		sprite.region_rect = Rect2(Vector2(rect.position) * tile, Vector2(rect.size) * tile)
		sprite.centered = false
		sprite.position = sprite.region_rect.position
		sprite.z_index = OVERHANG_Z_INDEX
		_picture.add_child(sprite)
		for y in range(rect.position.y, rect.end.y):
			for x in range(rect.position.x, rect.end.x):
				_overhangs[Vector2i(x, y)] = sprite


## Hides the upper part of an object once any tile under it has collapsed, so it doesn't float over the hole.
func _hide_collapsed_overhangs(changed: Array[Vector2i] = []) -> void:
	if _overhangs.is_empty() or not _has_holes:
		return
	var tiles: Array[Vector2i] = changed
	if tiles.is_empty():
		tiles.assign(_overhangs.keys())
	for tile in tiles:
		var sprite: Sprite2D = _overhangs.get(tile)
		if sprite != null and _tile_bytes[tile.y * _size.x + tile.x] == BYTE_HOLE:
			sprite.hide()


## Makes the objects with a player behind them see-through, and the others opaque. spots are the players'
## positions in this node's coordinates.
func fade_overhangs(spots: Array[Vector2]) -> void:
	if _overhangs.is_empty():
		return
	var behind: Dictionary[Sprite2D, bool] = {}
	for spot in spots:
		var sprite: Sprite2D = _overhangs.get(_tiles.local_to_map(spot - _tiles.position))
		if sprite != null:
			behind[sprite] = true
	for sprite: Sprite2D in behind:
		if not _faded.has(sprite):
			_fade(sprite, OVERHANG_ALPHA)
	for sprite: Sprite2D in _faded:
		if not behind.has(sprite):
			_fade(sprite, 1.0)
	_faded = behind


## Fades the sprite alone: the ground picture shows the same art under it, below the players.
## A new fade stops the one still running on the same sprite.
func _fade(sprite: Sprite2D, alpha: float) -> void:
	var running: Tween = _fade_tweens.get(sprite)
	if running != null:
		running.kill()
	var tween := sprite.create_tween()
	tween.tween_property(sprite, "modulate:a", alpha, OVERHANG_FADE_SECONDS)
	_fade_tweens[sprite] = tween


## Paints a checked map onto layer and keeps its size and tiles for the lookups below.
static func _count_known_tiles(tiles: String) -> int:
	var count := tiles.count(".") + tiles.count("#") + tiles.count("+") + tiles.count("~")
	for ch in POWER_UP_TILES:
		count += tiles.count(ch)
	return count


func _fill(layer: TileMapLayer, size: Vector2i, tiles: String, reset_warning: bool = true) -> void:
	layer.clear()
	_clear_power_ups()
	var bytes := tiles.to_ascii_buffer()
	var void_vis := PackedByteArray()
	void_vis.resize(bytes.size())
	var holes := false
	for y in range(size.y):
		var row_offset := y * size.x
		for x in range(size.x):
			var idx := row_offset + x
			var b := bytes[idx]
			if b == BYTE_HOLE:
				holes = true
				void_vis[idx] = 1
			else:
				_set_cell_byte(layer, Vector2i(x, y), b)
				if layer == _tiles:
					_sync_power_up(Vector2i(x, y), b)

	_size = size
	_tile_bytes = bytes
	_tile_void_visible = void_vis
	_has_holes = holes
	_clear_collapse_animations()
	_last_void_bounds = Rect2i()
	if _void_overlay != null:
		_void_overlay.visible = holes
		if holes:
			_void_overlay.queue_redraw()
	if _zone_barriers != null:
		if reset_warning:
			_zone_barriers.clear()
		_zone_barriers.set_board(_size, tile_size(), _tiles.position, _tile_bytes)
	if _collapse_warning != null:
		if reset_warning:
			_collapse_warning.clear_warning()
		_collapse_warning.set_board(_size, tile_size(), _tiles.position, _tile_bytes, _island_dist_sq, _island_solid, _symmetric_final)
	if _collapse_overlay != null:
		_collapse_overlay.hide()
	queue_redraw()


## Paints EDITOR_PREVIEW on an extra layer with no owner. Godot saves only nodes the scene owns, so the
## preview never ends up in map.tscn or in a scene that instances it, and Tiles stays empty until set_layout().
func _show_editor_preview() -> void:
	var preview := TileMapLayer.new()
	preview.tile_set = _tiles.tile_set
	preview.position = _tiles.position
	add_child(preview, false, INTERNAL_MODE_FRONT)
	var size := Vector2i(EDITOR_PREVIEW[0].length(), EDITOR_PREVIEW.size())
	_fill(preview, size, "".join(PackedStringArray(EDITOR_PREVIEW)))


func map_size() -> Vector2i:
	return _size


func show_collapse_warning(warning: Variant, elapsed_ms: int = -1) -> void:
	if _collapse_warning == null:
		return
	if _size == Vector2i.ZERO:
		_collapse_warning.clear_warning()
		return
	_collapse_warning.set_warning(warning, elapsed_ms)


func is_collapse_warning_active() -> bool:
	return _collapse_warning != null and _collapse_warning.is_warning_active()


func get_collapse_warning_view() -> CollapseWarningView:
	return _collapse_warning


## Configures the locked zone barrier schedule from match_start.zones (#388).
func set_zone_schedule(zones: Variant) -> void:
	if _zone_barriers == null:
		return
	_zone_barriers.set_board(_size, tile_size(), _tiles.position, _tile_bytes)
	_zone_barriers.set_zones(zones)
	# Erase TileMapLayer stone pillars on locked barrier tiles so only the glowing energy fence renders there.
	if zones is Array and _size.x > 0:
		for entry: Variant in zones:
			if not (entry is Dictionary):
				continue
			var tiles: Variant = entry.get("tiles")
			if not (tiles is Array):
				continue
			for raw_idx: Variant in tiles:
				var idx := int(raw_idx)
				if idx >= 0 and idx < _tile_bytes.size() and _tile_bytes[idx] == BYTE_SOLID:
					@warning_ignore("integer_division")
					_tiles.erase_cell(Vector2i(idx % _size.x, idx / _size.x))


func show_zone_barriers(elapsed_ms: int) -> void:
	if _zone_barriers != null:
		_zone_barriers.show_elapsed(elapsed_ms)


func get_zone_barriers() -> ZoneBarriers:
	return _zone_barriers


func _is_standing_land(idx: int) -> bool:
	if _tile_void_visible[idx] != 0:
		return false
	if not _island_dist_sq.is_empty():
		return _island_dist_sq[idx] > 0
	return true


func _void_fill_color() -> Color:
	return ISLAND_VOID_COLOR if _picture != null else COLLAPSED_COLOR


func _draw_void() -> void:
	if not _has_holes or _size == Vector2i.ZERO:
		return
	var bounds := _visible_tile_bounds(1)
	_last_void_bounds = bounds
	var ts := Vector2(tile_size())
	var lip_top := ts.y * 0.22
	var lip_mid := ts.y * 0.14
	var side_shadow := ts.x * 0.10
	var origin := _tiles.position
	var x0 := bounds.position.x
	var x1 := bounds.end.x
	var void_color := _void_fill_color()

	# Draw merged horizontal runs of collapsed void + rocky cliff lips in one GPU batch.
	for y in range(bounds.position.y, bounds.end.y):
		var row_offset := y * _size.x
		var py := origin.y + y * ts.y
		var run_start := -1
		for x in range(x0, x1):
			if _tile_void_visible[row_offset + x] == 1:
				if run_start < 0:
					run_start = x
			elif run_start >= 0:
				_void_overlay.draw_rect(
					Rect2(origin.x + run_start * ts.x, py, (x - run_start) * ts.x, ts.y),
					void_color
				)
				run_start = -1
		if run_start >= 0:
			_void_overlay.draw_rect(
				Rect2(origin.x + run_start * ts.x, py, (x1 - run_start) * ts.x, ts.y),
				void_color
			)

	for y in range(bounds.position.y, bounds.end.y):
		var row_offset := y * _size.x
		var py := origin.y + y * ts.y
		for x in range(x0, x1):
			if _tile_void_visible[row_offset + x] == 0:
				continue
			var px := origin.x + x * ts.x
			if y > 0 and _is_standing_land(row_offset - _size.x + x):
				_void_overlay.draw_rect(Rect2(px, py, ts.x, lip_top), CLIFF_TOP_COLOR)
				_void_overlay.draw_rect(Rect2(px, py + lip_top, ts.x, lip_mid), CLIFF_MID_COLOR)
			if x > 0 and _is_standing_land(row_offset + x - 1):
				_void_overlay.draw_rect(Rect2(px, py, side_shadow, ts.y), CLIFF_SIDE_COLOR)
			if x + 1 < _size.x and _is_standing_land(row_offset + x + 1):
				_void_overlay.draw_rect(Rect2(px + ts.x - side_shadow, py, side_shadow, ts.y), CLIFF_SIDE_COLOR)


func _clear_collapse_animations() -> void:
	_fall_x.clear()
	_fall_y.clear()
	_fall_kind.clear()
	_fall_started.clear()
	_fall_start_at.clear()
	_fall_time = 0.0
	_fall_hash.clear()
	_fall_color.clear()


static func _slice_region(source: Rect2, slice: Rect2) -> Rect2:
	return Rect2(source.position + source.size * slice.position, source.size * slice.size)


func _draw_collapse() -> void:
	if _fall_x.is_empty() or _size == Vector2i.ZERO:
		return
	var bounds := _visible_tile_bounds(1)
	var ts := Vector2(tile_size())
	var origin := _tiles.position
	var rects: Array[Rect2] = []
	var slices: Array[Rect2] = []
	var colors := PackedColorArray()
	var progress := PackedFloat32Array()
	var active := PackedInt32Array()
	var walls := PackedInt32Array()
	var pixel := ts.y / float(CollapseWarningView.ArtStyle.TILE_SIZE)
	for i in range(_fall_x.size()):
		var tile := Vector2i(_fall_x[i], _fall_y[i])
		if not bounds.has_point(tile):
			continue
		var pos := origin + Vector2(tile) * ts
		# Keep the fractured surface in place until this slab separates.
		var t := clampf((_fall_time - _fall_start_at[i]) / FALL_DURATION_SEC, 0.0, 1.0)
		var h := _fall_hash[i]
		# Only split a slab when the fracture spans two opposite edges.
		var variant := CollapseWarningView.crack_variant_for(tile.x, tile.y)
		var split_x := (variant & 5) == 5
		var split := t > 0.12 and (split_x or (variant & 10) == 10)
		var axis := Vector2.RIGHT if split_x else Vector2.DOWN
		var cut := 7.0 / 16.0 if h < 0.5 else 9.0 / 16.0
		for part in range(2 if split else 1):
			var slice := Rect2(Vector2.ZERO, Vector2.ONE)
			var drift := Vector2.ZERO
			if split:
				var separation := (t - 0.12) * (1.0 if part == 1 else -1.0)
				if part == 0:
					slice.size -= axis * (1.0 - cut)
				else:
					slice.position = axis * cut
					slice.size -= slice.position
				drift = (axis * 0.23 + Vector2(0.08, 0.31 * t)) * separation
			var fall := t * t * (0.76 + 0.48 * h)
			var lift := maxf(0.0, 1.0 - absf(t - 0.12) / 0.12)
			var scale_factor := 1.0 - 0.62 * fall - 0.14 * smoothstep(0.0, 0.3, t)
			var size := ts * slice.size * scale_factor
			var shift := Vector2((h - 0.5) * 0.68 * t, fall * 0.84 - lift * (0.04 + 0.06 * h))
			var center := pos + ts * (Vector2.ONE * 0.5 + (slice.get_center() - Vector2.ONE * 0.5) * scale_factor)
			center += ((shift + drift) * ts).snapped(Vector2.ONE * pixel)
			var shade := lerpf(1.0, 0.14, t)
			var alpha := 1.0 - smoothstep(0.58, 1.0, t)
			if t > 0.0:
				var lip := Rect2(center + Vector2(-size.x * 0.5, size.y * 0.5 - pixel), Vector2(size.x, size.y * 0.18))
				_collapse_overlay.draw_rect(lip, Color(CLIFF_TOP_COLOR.darkened(t), alpha))
				lip.position.y += lip.size.y
				_collapse_overlay.draw_rect(lip, Color(CLIFF_MID_COLOR.darkened(t), alpha))
			if _fall_kind[i] != 0:
				walls.append(active.size())
			active.append(i)
			rects.append(Rect2(center - size * 0.5, size))
			slices.append(slice)
			colors.append(Color(shade, shade, minf(1.0, shade * 1.15), alpha))
			progress.append(t if part == 0 else 0.0)
	if _picture != null:
		var ground_tile := Island.GROUND.get_size() / Vector2(_size)
		for j in range(active.size()):
			var i := active[j]
			var uv := Vector2(_fall_x[i], _fall_y[i]) * ground_tile
			_collapse_overlay.draw_texture_rect_region(Island.GROUND, rects[j], _slice_region(Rect2(uv, ground_tile), slices[j]), colors[j])

		var pillar_tex: Texture2D = _island_tile_texture if _island_tile_texture != null else Island.TILES
		var atlas_tile := Island.TILES.get_size() / Vector2(4, 1)
		var crate_src := Rect2(Vector2(atlas_tile.x * 3, 0), atlas_tile)
		for j in walls:
			var i := active[j]
			if _fall_kind[i] == 2:
				_collapse_overlay.draw_texture_rect_region(Island.TILES, rects[j], _slice_region(crate_src, slices[j]), colors[j])
			elif _fall_kind[i] == 1:
				var cell := Vector2i(_fall_x[i], _fall_y[i])
				if Island.drawn_tile(cell) != "#":
					var col := IslandPillars.pillar_atlas_coords(cell).x
					var pillar_src := Rect2(Vector2(atlas_tile.x * col, 0), atlas_tile)
					_collapse_overlay.draw_texture_rect_region(pillar_tex, rects[j], _slice_region(pillar_src, slices[j]), colors[j])
	else:
		var atlas_tile := MAP_TILES_TEX.get_size() / Vector2(4, 1)
		for j in range(active.size()):
			var i := active[j]
			var column := (_fall_x[i] + _fall_y[i]) % 2 if _fall_kind[i] == 0 else _fall_kind[i] + 1
			var src := Rect2(Vector2(atlas_tile.x * column, 0), atlas_tile)
			_collapse_overlay.draw_texture_rect_region(MAP_TILES_TEX, rects[j], _slice_region(src, slices[j]), colors[j])

	# Carry the final warning pattern down with the same ground tile on both maps.
	var cracks := _collapse_warning.get_crack_texture()
	var cell := CollapseWarningView.ArtStyle.TILE_SIZE
	for j in range(active.size()):
		var i := active[j]
		var variant := CollapseWarningView.crack_variant_for(_fall_x[i], _fall_y[i])
		var src := Rect2(variant * cell, (CollapseWarningView.CRACK_STAGES - 1) * cell, cell, cell)
		_collapse_overlay.draw_texture_rect_region(cracks, rects[j], _slice_region(src, slices[j]), colors[j])
	for j in range(active.size()):
		var i := active[j]
		var pos := origin + Vector2(_fall_x[i], _fall_y[i]) * ts
		var t := progress[j]
		var debris := _fall_color[i]
		debris.a = colors[j].a
		var h := _fall_hash[i]
		if t <= 0.0:
			continue
		var kind := _fall_kind[i]
		# A short, stepped puff of dust lifts off the newly exposed rock.
		if (h > 0.52 or kind == 1) and t < 0.65:
			var puff := t / 0.65
			var drift := Vector2((h - 0.72) * 1.5, -0.55) * puff
			var at := pos + (ts * (Vector2(0.5, 0.25) + drift)).snapped(Vector2.ONE * pixel)
			var radius := pixel * roundf((1.4 if kind == 1 else 1.0) + 3.0 * puff)
			var dust_tint := Color("bab4cf") if kind == 1 else Color("ffe0ab")
			var dust := Color(debris.lerp(dust_tint, 0.62), (0.76 if kind == 1 else 0.66) * (1.0 - puff))
			_collapse_overlay.draw_rect(Rect2(at - Vector2(radius, pixel), Vector2(radius * 2, pixel * 2)), dust)
			_collapse_overlay.draw_rect(Rect2(at - Vector2(pixel, pixel * 2), Vector2(pixel * 2, pixel)), dust)
		# Material-specific fragments: wooden splinters for crates, heavy rock blocks for solid walls, terrain chips for floor.
		var piece_count := 3 if kind == 2 else 2
		for p in range(piece_count):
			var ph := fposmod(h * 7.13 + float(p) * 0.39, 1.0)
			var side := -1.0 if p % 2 == 0 else 1.0
			var dx := side * (0.15 + (0.22 + 0.4 * ph) * t)
			var gravity := 2.65 if kind == 1 else 2.25
			var lift_v := 1.05 if kind == 2 else (0.72 if kind == 1 else 0.85)
			var dy := 0.4 - (lift_v + ph) * t + gravity * t * t
			var at := pos + (ts * Vector2(0.5 + dx, dy)).snapped(Vector2.ONE * pixel)
			if kind == 2:
				# Tumbling crate wooden splinters (rectangular 2-3px planks).
				var plank_long := pixel * maxf(2.0, roundf((3.0 + ph) * (1.0 - t * 0.65)))
				var plank_short := pixel
				var horizontal := (p + int(t * 10.0)) % 2 == 0
				var plank_size := Vector2(plank_long, plank_short) if horizontal else Vector2(plank_short, plank_long)
				_collapse_overlay.draw_rect(Rect2(at, plank_size), debris)
				_collapse_overlay.draw_rect(Rect2(at, Vector2(pixel, pixel)), Color("f0b07a", debris.a))
			else:
				var base_chunk := 2.4 if kind == 1 else 2.0
				var chunk := pixel * maxf(1.0, roundf((base_chunk + ph) * (1.0 - t)))
				_collapse_overlay.draw_rect(Rect2(at, Vector2(chunk, chunk)), debris)
				if kind == 1 and chunk >= pixel * 2.0:
					_collapse_overlay.draw_rect(Rect2(at + Vector2(0.0, chunk - pixel), Vector2(chunk, pixel)), Color("1b1826", debris.a))
				if chunk > pixel:
					_collapse_overlay.draw_rect(Rect2(at, Vector2(chunk, pixel)), debris.lightened(0.35))


func _visible_tile_bounds(pad: int = 1) -> Rect2i:
	var viewport := get_viewport()
	if viewport == null:
		return Rect2i(Vector2i.ZERO, _size)
	var inv := get_global_transform_with_canvas().affine_inverse()
	var vp_size := viewport.get_visible_rect().size
	var top_left := inv * Vector2.ZERO
	var bottom_right := inv * vp_size
	var ts := Vector2(tile_size())
	var x0 := clampi(floori((top_left.x - _tiles.position.x) / ts.x) - pad, 0, _size.x)
	var y0 := clampi(floori((top_left.y - _tiles.position.y) / ts.y) - pad, 0, _size.y)
	var x1 := clampi(ceili((bottom_right.x - _tiles.position.x) / ts.x) + pad, 0, _size.x)
	var y1 := clampi(ceili((bottom_right.y - _tiles.position.y) / ts.y) + pad, 0, _size.y)
	return Rect2i(x0, y0, maxi(0, x1 - x0), maxi(0, y1 - y0))


func _collapse_depth(tx: int, ty: int, idx: int) -> float:
	if not _island_dist_sq.is_empty():
		return sqrt(float(_island_dist_sq[idx]))
	return float(mini(mini(tx, _size.x - 1 - tx), mini(ty, _size.y - 1 - ty)))


func _sample_debris_color(tx: int, ty: int, kind: int) -> Color:
	if _picture != null and _ground_image != null and _size.x > 0 and _size.y > 0:
		if kind == 2:
			return Color("d3865f")
		@warning_ignore("integer_division")
		var px := clampi(tx * _ground_image.get_width() / _size.x + _ground_image.get_width() / (_size.x * 2), 0, _ground_image.get_width() - 1)
		@warning_ignore("integer_division")
		var py := clampi(ty * _ground_image.get_height() / _size.y + _ground_image.get_height() / (_size.y * 2), 0, _ground_image.get_height() - 1)
		return _ground_image.get_pixel(px, py).darkened(0.18)
	return CLIFF_TOP_COLOR if kind == 0 else (CLIFF_MID_COLOR if kind == 1 else Color("d3865f"))


static func _tile_hash(x: int, y: int) -> float:
	var n := ((x * 73856093) ^ (y * 19349663)) & 0x7fffffff
	return float(n % 1024) / 1024.0


static func _char_to_byte(value: String) -> int:
	if value == ".":
		return BYTE_FLOOR
	if value == "#":
		return BYTE_SOLID
	if value == "+":
		return BYTE_BREAKABLE
	if value == "~":
		return BYTE_HOLE
	if value.length() == 1 and POWER_UP_TILES.contains(value):
		return value.unicode_at(0)
	return -1


static func is_power_up_byte(tile_byte: int) -> bool:
	return tile_byte > 0 and POWER_UP_TILES.contains(String.chr(tile_byte))


## The kind a collapsing tile falls as: 0 floor, 1 solid wall, 2 breakable wall. Power-ups fall as floor.
static func _fall_kind_of(tile_byte: int) -> int:
	if tile_byte == BYTE_FLOOR or is_power_up_byte(tile_byte):
		return 0
	return 1 if tile_byte == BYTE_SOLID else 2


func is_in_bounds(tile: Vector2i) -> bool:
	return tile.x >= 0 and tile.y >= 0 and tile.x < _size.x and tile.y < _size.y


## True when tile is walkable floor ('.' or an uncovered power-up), matching server/src/combat.js isFloor().
func is_floor_tile(tile: Vector2i) -> bool:
	if not is_in_bounds(tile):
		return false
	var idx := tile.y * _size.x + tile.x
	if idx < 0 or idx >= _tile_bytes.size():
		return false
	var b := _tile_bytes[idx]
	return b == BYTE_FLOOR or is_power_up_byte(b)


## True when the point in map coordinates is over a tile the server has already collapsed.
func is_collapsed_at(point: Vector2) -> bool:
	if not _has_holes:
		return false
	var tile := _tiles.local_to_map(point - _tiles.position)
	return is_in_bounds(tile) and _tile_bytes[tile.y * _size.x + tile.x] == BYTE_HOLE


## Returns the tile character at tile, or "" if out of bounds.
func tile_at(tile: Vector2i) -> String:
	if not is_in_bounds(tile):
		return ""
	var b := _tile_bytes[tile.y * _size.x + tile.x]
	if b == BYTE_FLOOR:
		return "."
	if b == BYTE_SOLID:
		return "#"
	if b == BYTE_BREAKABLE:
		return "+"
	if b == BYTE_HOLE:
		return "~"
	if is_power_up_byte(b):
		return String.chr(b)
	return ""


## Returns the special ground at tile, as in Protocol v0's map.terrain ("i", "m", "q", "v", "g" or "h"), or "." for
## plain ground. Healing ("h"), ice ("i"), mud ("m"), quicksand ("q"), cover ("g") and volcanic vents ("v") have gameplay rules.
func terrain_at(tile: Vector2i) -> String:
	if _terrain.is_empty() or not is_in_bounds(tile):
		return "."
	return _terrain[tile.y * _size.x + tile.x]


## The name of the part of the map tile is in, or "" if this map has no named parts.
func area_name(tile: Vector2i) -> String:
	return Island.area_name(tile) if _picture != null and is_in_bounds(tile) else ""


## A small picture of the map as it is now: the island's own picture with its holes, or one pixel per tile.
func minimap() -> Image:
	var image: Image
	if _picture != null:
		image = Island.GROUND.get_image()
		image.convert(Image.FORMAT_RGBA8)
		image.resize(_size.x * 2, _size.y * 2, Image.INTERPOLATE_BILINEAR)
	else:
		image = Image.create(_size.x, _size.y, false, Image.FORMAT_RGBA8)
	@warning_ignore("integer_division")
	var pixels := image.get_width() / _size.x
	for y in _size.y:
		for x in _size.x:
			var color := minimap_color(Vector2i(x, y))
			if color.a > 0.0:
				image.fill_rect(Rect2i(x * pixels, y * pixels, pixels, pixels), color)
	return image


## The colour of tile in minimap(), or a clear colour where the island's picture shows it as it is: the island's
## minimap only marks holes.
func minimap_color(tile: Vector2i) -> Color:
	var value := tile_at(tile)
	if _picture != null:
		return ISLAND_VOID_COLOR if value == "~" else Color.TRANSPARENT
	return MINIMAP_COLORS.get("." if POWER_UP_TILES.contains(value) and value != "" else value, Color.TRANSPARENT)


## Returns the cells reached by a cross-shaped blast from origin up to blast_range tiles in each direction.
## Solid walls ("#") block the blast; breakable walls ("+") are included and stop the blast behind them.
func compute_blast_cells(origin: Vector2i, blast_range: int) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	if not is_in_bounds(origin):
		return cells
	var origin_byte := _tile_bytes[origin.y * _size.x + origin.x]
	if origin_byte == BYTE_SOLID or origin_byte == BYTE_HOLE:
		return cells

	cells.append(origin)
	if blast_range <= 0:
		return cells

	for direction in BLAST_DIRECTIONS:
		for step in range(1, blast_range + 1):
			var cell := origin + direction * step
			if not is_in_bounds(cell):
				break
			var b := _tile_bytes[cell.y * _size.x + cell.x]
			if b == BYTE_SOLID or b == BYTE_HOLE:
				break
			cells.append(cell)
			if b == BYTE_BREAKABLE:
				break

	return cells


func apply_tile_changes(changes: Variant) -> int:
	if _size.x <= 0 or _size.y <= 0:
		return 0
	var vis := _visible_tile_bounds(FALL_CULL_PAD_TILES)
	var vx0 := vis.position.x
	var vy0 := vis.position.y
	var vx1 := vis.end.x
	var vy1 := vis.end.y
	var collapsed_count := 0
	var void_dirty := false
	var min_depth := float(_size.x + _size.y)
	var vis_x := PackedInt32Array()
	var vis_y := PackedInt32Array()
	var vis_kind := PackedByteArray()
	var changed: Array[Vector2i] = []

	if changes is Dictionary:
		@warning_ignore("integer_division")
		for index: Variant in changes:
			if not (index is int) or index < 0 or index >= _tile_bytes.size():
				continue
			var value: Variant = changes[index]
			if not (value is String):
				continue
			var next_byte := _char_to_byte(value)
			if next_byte < 0:
				continue
			var idx := int(index)
			var prev_byte := _tile_bytes[idx]
			if prev_byte == next_byte:
				continue
			var tx := idx % _size.x
			var ty := idx / _size.x
			_tile_bytes[idx] = next_byte
			changed.append(Vector2i(tx, ty))
			_sync_power_up(Vector2i(tx, ty), next_byte)
			if prev_byte == BYTE_FLOOR and is_power_up_byte(next_byte):
				_dropped_power_ups.append(Vector2i(tx, ty))
			if next_byte == BYTE_HOLE:
				collapsed_count += 1
				var depth := _collapse_depth(tx, ty, idx)
				if depth < min_depth:
					min_depth = depth
				if tx >= vx0 and tx < vx1 and ty >= vy0 and ty < vy1:
					vis_x.append(tx)
					vis_y.append(ty)
					vis_kind.append(_fall_kind_of(prev_byte))
				else:
					_tile_void_visible[idx] = 1
					void_dirty = true
			else:
				if prev_byte == BYTE_HOLE:
					_tile_void_visible[idx] = 0
					void_dirty = true
				_set_cell_byte(_tiles, Vector2i(tx, ty), next_byte)
	elif changes is Array:
		for entry: Variant in changes:
			if not (entry is Dictionary):
				continue
			var raw_x: Variant = entry.get("x")
			var raw_y: Variant = entry.get("y")
			var value: Variant = entry.get("tile")
			if (
				not _is_non_negative_int(raw_x)
				or not _is_non_negative_int(raw_y)
				or raw_x >= _size.x
				or raw_y >= _size.y
				or not (value is String)
			):
				continue
			var next_byte := _char_to_byte(value)
			if next_byte < 0:
				continue
			var tx := int(raw_x)
			var ty := int(raw_y)
			var idx := ty * _size.x + tx
			var prev_byte := _tile_bytes[idx]
			if prev_byte == next_byte:
				continue
			_tile_bytes[idx] = next_byte
			changed.append(Vector2i(tx, ty))
			_sync_power_up(Vector2i(tx, ty), next_byte)
			if prev_byte == BYTE_FLOOR and is_power_up_byte(next_byte):
				_dropped_power_ups.append(Vector2i(tx, ty))
			if next_byte == BYTE_HOLE:
				collapsed_count += 1
				var depth := _collapse_depth(tx, ty, idx)
				if depth < min_depth:
					min_depth = depth
				if tx >= vx0 and tx < vx1 and ty >= vy0 and ty < vy1:
					vis_x.append(tx)
					vis_y.append(ty)
					vis_kind.append(_fall_kind_of(prev_byte))
				else:
					_tile_void_visible[idx] = 1
					void_dirty = true
			else:
				if prev_byte == BYTE_HOLE:
					_tile_void_visible[idx] = 0
					void_dirty = true
				_set_cell_byte(_tiles, Vector2i(tx, ty), next_byte)

	if collapsed_count > 0:
		_has_holes = true
		if _void_overlay != null:
			_void_overlay.show()
	if void_dirty and _void_overlay != null:
		_void_overlay.queue_redraw()

	if not vis_x.is_empty():
		# Dense waves spread tile starts over a slightly longer interval.
		var spread := clampf(vis_x.size() / FALL_TILES_PER_SEC, FALL_JITTER_DELAY_SEC, FALL_MAX_JITTER_DELAY_SEC)
		for i in range(vis_x.size()):
			var tx := vis_x[i]
			var ty := vis_y[i]
			var idx := ty * _size.x + tx
			var depth := _collapse_depth(tx, ty, idx)
			var h := _tile_hash(tx, ty)
			var kind := vis_kind[i]
			_fall_x.append(tx)
			_fall_y.append(ty)
			_fall_kind.append(kind)
			_fall_started.append(0)
			var delay := maxf(0.0, depth - min_depth) * FALL_STEP_DELAY_SEC + _tile_hash(ty + 17, tx) * spread
			_fall_start_at.append(_fall_time + delay)
			_fall_hash.append(h)
			_fall_color.append(_sample_debris_color(tx, ty, kind))
		if _collapse_overlay != null:
			_collapse_overlay.show()
			_collapse_overlay.queue_redraw()
	if collapsed_count > 0:
		_hide_collapsed_overhangs(changed)
	if not changed.is_empty():
		if _zone_barriers != null:
			_zone_barriers.set_tile_bytes(_tile_bytes)
		if _collapse_warning != null:
			_collapse_warning.set_tile_bytes(_tile_bytes)
		tiles_changed.emit(changed)
	return collapsed_count


func apply_full_tiles(tiles: String) -> bool:
	if not _apply_layout(
		{"width": _size.x, "height": _size.y, "tiles": tiles, "name": _name, "terrain": _terrain},
		false,
		_use_coastline_collapse, _symmetric_final
	):
		return false
	tiles_changed.emit([] as Array[Vector2i])
	return true


## Paints one tile onto layer: Tiles in a match, or the editor preview's layer. Holes are drawn by the void overlay,
## and on the island, tiles its picture already shows are left out.
func _set_cell_byte(layer: TileMapLayer, tile: Vector2i, tile_byte: int) -> void:
	var drawn := "." if is_power_up_byte(tile_byte) else String.chr(tile_byte)
	if tile_byte == BYTE_HOLE or (_picture != null and drawn == Island.drawn_tile(tile)):
		layer.erase_cell(tile)
		return
	var atlas := FLOOR
	if tile_byte == BYTE_FLOOR or is_power_up_byte(tile_byte):
		if (tile.x + tile.y) % 2 == 1:
			atlas = FLOOR_ALT
	elif tile_byte == BYTE_SOLID:
		if _zone_barriers != null and _zone_barriers.is_locked_barrier_tile(tile):
			layer.erase_cell(tile)
			return
		atlas = IslandPillars.pillar_atlas_coords(tile) if _picture != null else SOLID_WALL
	else:
		atlas = BREAKABLE_WALL
	layer.set_cell(tile, SOURCE_ID, atlas)


## Small soft ground shadow drawn under each map power-up so icons stay grounded on every biome (#432).
class PowerUpShadow extends Node2D:
	const SHADOW_COLOR := Color(0.06, 0.05, 0.10, 0.34)
	var radius_x := 28.0
	var radius_y := 13.0
	var offset_y := 28.0

	func _draw() -> void:
		draw_set_transform(Vector2(0.0, offset_y), 0.0, Vector2(1.0, radius_y / maxf(radius_x, 1.0)))
		draw_circle(Vector2.ZERO, radius_x, SHADOW_COLOR)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Shows the icon of the power-up on tile, or takes it away if the tile has none now.
func _sync_power_up(tile: Vector2i, tile_byte: int) -> void:
	if _power_up_layer == null:
		return
	var kind := POWER_UP_TILES.find(String.chr(tile_byte)) if is_power_up_byte(tile_byte) else -1
	var sprite: Sprite2D = _power_up_sprites.get(tile)
	if kind < 0:
		if sprite != null:
			_power_up_sprites.erase(tile)
			sprite.queue_free()
		return
	if sprite == null:
		sprite = Sprite2D.new()
		var shadow := PowerUpShadow.new()
		shadow.name = "Shadow"
		shadow.show_behind_parent = true
		sprite.add_child(shadow)
		_power_up_sprites[tile] = sprite
		_power_up_layer.add_child(sprite)
	var atlas := AtlasTexture.new()
	@warning_ignore("integer_division")
	var icon := POWER_UPS_TEX.get_width() / POWER_UP_TILES.length()
	atlas.atlas = POWER_UPS_TEX
	atlas.region = Rect2(kind * icon, 0, icon, POWER_UPS_TEX.get_height())
	sprite.texture = atlas
	sprite.scale = Vector2(tile_size()) / Vector2(icon, POWER_UPS_TEX.get_height())
	sprite.position = tile_center(tile)
	var tile_char := POWER_UP_TILES[kind]
	var shadow_node := sprite.get_node_or_null("Shadow") as PowerUpShadow
	if shadow_node != null:
		shadow_node.radius_x = float(icon) * 0.30
		shadow_node.radius_y = float(icon) * 0.13
		shadow_node.offset_y = float(icon) * 0.32
		shadow_node.queue_redraw()
	if (RARE_POWER_UPS.contains(tile_char) or CURSED_POWER_UPS.contains(tile_char)) and not sprite.has_meta("pulse"):
		# Grow and shrink a little, so rare and cursed ones catch the eye.
		var pulse := sprite.create_tween().set_loops()
		pulse.tween_property(sprite, "scale", sprite.scale * 1.12, RARE_PULSE_SECONDS).set_trans(Tween.TRANS_SINE)
		pulse.tween_property(sprite, "scale", sprite.scale, RARE_PULSE_SECONDS).set_trans(Tween.TRANS_SINE)
		sprite.set_meta("pulse", pulse)


func _clear_power_ups() -> void:
	for sprite: Sprite2D in _power_up_sprites.values():
		sprite.queue_free()
	_power_up_sprites.clear()
	_dropped_power_ups.clear()


## The tiles where dropped power-ups appeared since the last call (#270), in the order they arrived, and forgets them.
## Ones already picked up or burnt again are left out.
func take_dropped_power_ups() -> Array[Vector2i]:
	var dropped: Array[Vector2i] = []
	for tile in _dropped_power_ups:
		if _power_up_sprites.has(tile) and not dropped.has(tile):
			dropped.append(tile)
	_dropped_power_ups.clear()
	return dropped


## The icon drawn on a power-up tile, or null when the tile has none.
func power_up_icon(tile: Vector2i) -> Sprite2D:
	return _power_up_sprites.get(tile)


## The power-up tiles on the map now, by tile, as their characters in POWER_UP_TILES.
func power_ups() -> Dictionary[Vector2i, String]:
	var found: Dictionary[Vector2i, String] = {}
	for tile: Vector2i in _power_up_sprites:
		found[tile] = tile_at(tile)
	return found


func tile_center(tile: Vector2i) -> Vector2:
	return _tiles.position + _tiles.map_to_local(tile)


## Tile coordinate containing a position in MapView coordinates.
func tile_at_position(pos: Vector2) -> Vector2i:
	return _tiles.local_to_map(pos - _tiles.position)


## Size of one tile in the TileSet, in pixels.
func tile_size() -> Vector2i:
	return _tiles.tile_set.tile_size


## The board in this node's coordinates, from the top-left corner of tile (0, 0).
func board_rect() -> Rect2:
	return Rect2(_tiles.position, Vector2(_size * _tiles.tile_set.tile_size))


func center() -> Vector2:
	return _tiles.position + Vector2(_size * _tiles.tile_set.tile_size) / 2.0


func _draw() -> void:
	# Draw behind the tiles so the frame surrounds the board.
	if _size == Vector2i.ZERO:
		return
	var board := board_rect()
	draw_rect(board, _void_fill_color())
	if _picture == null:
		draw_rect(board.grow(FRAME_WIDTH / 2.0), FRAME_COLOR, false, FRAME_WIDTH)


func _is_positive_int(value: Variant) -> bool:
	if value is int:
		return value >= 1
	if value is float:
		return is_finite(value) and value >= 1.0 and value == floor(value)
	return false


func _is_non_negative_int(value: Variant) -> bool:
	if value is int:
		return value >= 0
	if value is float:
		return is_finite(value) and value >= 0.0 and value == floor(value)
	return false
