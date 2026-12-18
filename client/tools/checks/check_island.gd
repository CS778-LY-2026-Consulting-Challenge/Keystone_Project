## Checks the island map (#121) without a server: the server's files match the client's picture, crates break, a
## full map keeps the picture, other maps still show the default tiles, and the minimap and area names work. Also the
## cheaper collapse and resync paths (#446): a full map changes only the tiles that differ and ends as a fresh map
## would, debris colours come from a table, a big wave animates a limited number of tiles, and power-up icons share
## their textures, shadows and pulse.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_island.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const Island = preload("res://match/map/island.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")
## Loaded when the checks start: match.gd uses the Connection autoload.
const MATCH_SCENE_PATH := "res://match/match.tscn"

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	var tiles := _server_file("island.txt")
	var terrain := _server_file("island_terrain.txt")
	var size := Island.size()
	_check(tiles.length() == size.x * size.y and terrain.length() == tiles.length(), "the server's map has the client's size")
	var walls := "".join(PackedStringArray(Island.Rows.ROWS))
	_check(tiles.replace("+", ".") == walls, "the client's picture shows the server's walls")

	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame
	var map: Node2D = view.get_node("Map")
	var layer: TileMapLayer = map.get_node("Tiles")
	var start := _start("island", {"width": size.x, "height": size.y, "tiles": tiles, "name": Island.NAME, "terrain": terrain})
	var message: Dictionary = JSON.parse_string(JSON.stringify(start))
	message["type"] = "match_start"
	_check(ProtocolV0.decode_fields(message, Vector2i.ZERO), "match_start with a name and terrain is valid")
	view.start_match(start, 1)
	_check(layer.get_used_cells().size() == tiles.count("+"), "only crates are drawn over the picture")
	_check(_is_overhang_open(tiles, size), "players can walk behind everything that is drawn over them")
	await _check_fading(view, map)

	var crate := tiles.find("+")
	@warning_ignore("integer_division")
	var at := Vector2i(crate % size.x, crate / size.x)
	map.apply_tile_changes([{"x": at.x, "y": at.y, "tile": "."}])
	_check(layer.get_cell_source_id(at) == -1 and map.tile_at(at) == ".", "a blown-up crate shows the ground")
	map.apply_tile_changes([{"x": at.x, "y": at.y, "tile": "#"}])
	_check(layer.get_cell_source_id(at) != -1, "a wall the picture doesn't have is drawn")
	_check(map.apply_full_tiles(tiles) and layer.get_used_cells().size() == tiles.count("+"), "a full map keeps the picture")
	var ice := terrain.find("i")
	@warning_ignore("integer_division")
	_check(map.terrain_at(Vector2i(ice % size.x, ice / size.x)) == "i", "terrain_at() reads the special ground, also after a full map")

	var names := {}
	for tile in [Vector2i(50, 50), Vector2i(50, 10), Vector2i(78, 22), Vector2i(90, 50), Vector2i(78, 78), Vector2i(50, 90), Vector2i(22, 78), Vector2i(10, 50), Vector2i(22, 22)]:
		names[map.area_name(tile)] = true
	_check(names.size() == 9 and map.area_name(Vector2i(78, 22)) == "Volcano", "the nine areas have their own names")
	_check(map.minimap().get_size() == size * 2, "the minimap is the island's picture")
	_check_debris_colors(map, size)
	await _check_full_map_diff(view, map, tiles, terrain, size)
	await _check_fall_limit(view, map, tiles, terrain, size)

	view.start_match(_start("plain", {"width": 3, "height": 1, "tiles": ".+#"}), 1)
	_check(layer.get_used_cells().size() == 3 and map.area_name(Vector2i.ZERO) == "", "a map without a name shows the default tiles")
	_check(map.minimap().get_size() == Vector2i(3, 1), "and a minimap of its tiles")
	# The overlay's image is what it uploads: a headless run has no real textures to read back.
	var overlay: CanvasLayer = view._map_overlay
	var texture: Texture2D = overlay._picture.texture
	view.apply_snapshot({"matchId": "plain", "tick": 1, "tileChanges": [{"x": 1, "y": 0, "tile": "."}], "players": [], "bombs": [], "explosions": []})
	_check(overlay._image.get_pixel(1, 0).is_equal_approx(map.MINIMAP_COLORS["."]) and overlay._picture.texture == texture, "a blown-up crate leaves that minimap")
	view.apply_snapshot({"matchId": "plain", "tick": 2, "fullTiles": "+.#", "players": [], "bombs": [], "explosions": []})
	_check(overlay._image.get_pixel(0, 0).is_equal_approx(map.MINIMAP_COLORS["+"]) and overlay._image.get_pixel(1, 0).is_equal_approx(map.MINIMAP_COLORS["."]), "and a full map redraws it")
	view.start_match(_start("small", {"width": 3, "height": 1, "tiles": "...", "name": Island.NAME}), 1)
	_check(layer.get_used_cells().size() == 3, "an island of another size shows the default tiles")
	_check_power_up_icons(view, map)
	_check_zone_barriers(view, map)

	if _failures == 0:
		print("All %d island checks passed." % _checks)
	quit(1 if _failures else 0)


## Collapsing island tiles shed debris in the ground's colour under them, read once into a table (#446).
func _check_debris_colors(map: Node2D, size: Vector2i) -> void:
	var ground := Island.GROUND.get_image()
	var colors: PackedColorArray = map._debris_colors
	var same := colors.size() == size.x * size.y
	for tile: Vector2i in [Vector2i(0, 0), Vector2i(50, 50), Vector2i(99, 37), Vector2i(13, 88), Vector2i(99, 99)]:
		@warning_ignore("integer_division")
		var px := tile.x * ground.get_width() / size.x + ground.get_width() / (size.x * 2)
		@warning_ignore("integer_division")
		var py := tile.y * ground.get_height() / size.y + ground.get_height() / (size.y * 2)
		same = same and colors[tile.y * size.x + tile.x].is_equal_approx(ground.get_pixel(px, py).darkened(0.18))
	_check(same, "collapse debris takes the colour of the ground under each tile")
	_check(map.get("_ground_image") == null, "the map keeps no copy of the island's picture")


## A full map for the board already shown changes only the tiles that differ, and leaves the map as a match started
## with that map would (#446).
func _check_full_map_diff(view: Node2D, map: Node2D, tiles: String, terrain: String, size: Vector2i) -> void:
	view.start_match(_start("resync", {"width": size.x, "height": size.y, "tiles": tiles, "name": Island.NAME, "terrain": terrain}), 1)
	var crates: Array[int] = []
	var floors: Array[int] = []
	for i in tiles.length():
		if tiles[i] == "+" and crates.size() < 3:
			crates.append(i)
		elif tiles[i] == "." and i > 5000 and floors.size() < 4:
			floors.append(i)
	var overhang: Vector2i = Island.Rows.OVERHANGS[0].position
	var overhang_index := overhang.y * size.x + overhang.x
	# Before: a broken crate, two power-ups, a strip of holes in the north and a hole under an object.
	var before := {crates[0]: ".", floors[0]: "b", floors[1]: "d", overhang_index: "~"}
	for x in range(40, 60):
		before[3 * size.x + x] = "~"
	map.apply_tile_changes(before)
	var kept_icon: Sprite2D = map.power_up_icon(Vector2i(floors[0] % size.x, floors[0] / size.x))
	var hidden_object: bool = not map._overhangs[overhang].visible
	# The full map: one hole filled again, the object's tile back, a power-up changed, another taken, a crate sunk.
	var full := PackedByteArray(map._tile_bytes)
	full[3 * size.x + 45] = 46
	full[overhang_index] = 46
	full[floors[1]] = "x".unicode_at(0)
	full[floors[2]] = "c".unicode_at(0)
	full[crates[1]] = 126
	var full_tiles := full.get_string_from_ascii()
	_check(map.apply_full_tiles(full_tiles), "a full map for the same board is accepted")
	_check(hidden_object and map._overhangs[overhang].visible, "the object over a refilled hole shows again")
	_check(map.power_up_icon(Vector2i(floors[0] % size.x, floors[0] / size.x)) == kept_icon,
		"a full map keeps the icons of power-ups that did not change")

	var fresh: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(fresh)
	await process_frame
	fresh.start_match(_start("fresh", {"width": size.x, "height": size.y, "tiles": full_tiles, "name": Island.NAME, "terrain": terrain}), 1)
	var fresh_map: Node2D = fresh.get_node("Map")
	_check(map._tile_bytes == fresh_map._tile_bytes and map._tile_void_visible == fresh_map._tile_void_visible
		and map._has_holes == fresh_map._has_holes, "after a full map, tiles and holes are as on a fresh map")
	_check(_cells(map) == _cells(fresh_map), "after a full map, the drawn tiles are as on a fresh map")
	_check(map.power_ups() == fresh_map.power_ups(), "after a full map, the power-ups are as on a fresh map")
	var same_objects := true
	for tile: Vector2i in map._overhangs:
		same_objects = same_objects and map._overhangs[tile].visible == fresh_map._overhangs[tile].visible
	_check(same_objects, "after a full map, the objects over holes hide as on a fresh map")
	_check(map.minimap().get_data() == fresh_map.minimap().get_data(), "after a full map, the minimap is as on a fresh map")
	fresh.free()


## A wave that sinks more tiles on screen than MAX_VISIBLE_FALL_TILES animates the ones nearest the middle of the
## screen, and the others turn into holes at once (#446).
func _check_fall_limit(view: Node2D, map: Node2D, tiles: String, terrain: String, size: Vector2i) -> void:
	view.start_match(_start("fall", {"width": size.x, "height": size.y, "tiles": tiles, "name": Island.NAME, "terrain": terrain}), 1)
	view.apply_snapshot(_snapshot(1, Vector2i(50, 50), 3, "fall"))
	await process_frame
	var bounds: Rect2i = map._visible_tile_bounds(map.FALL_CULL_PAD_TILES)
	var wave := {}
	for y in range(bounds.position.y, bounds.end.y):
		for x in range(bounds.position.x, bounds.end.x):
			wave[y * size.x + x] = "~"
	_check(wave.size() > map.MAX_VISIBLE_FALL_TILES, "the test wave sinks more tiles on screen than are animated")
	map.apply_tile_changes(wave)
	var falling := {}
	for i in map._fall_x.size():
		falling[Vector2i(map._fall_x[i], map._fall_y[i])] = true
	var center := bounds.get_center()
	var farthest_falling := 0
	var nearest_still := size.x + size.y
	var shown_at_once := true
	for index: int in wave:
		var tile := Vector2i(index % size.x, index / size.x)
		var d := maxi(absi(tile.x - center.x), absi(tile.y - center.y))
		if falling.has(tile):
			farthest_falling = maxi(farthest_falling, d)
		else:
			nearest_still = mini(nearest_still, d)
			shown_at_once = shown_at_once and map._tile_void_visible[index] == 1
	_check(falling.size() == map.MAX_VISIBLE_FALL_TILES, "a big wave animates %d tiles (got %d)" % [map.MAX_VISIBLE_FALL_TILES, falling.size()])
	_check(farthest_falling <= nearest_still, "the animated tiles are the ones nearest the middle of the screen")
	_check(shown_at_once, "the other tiles of the wave are holes at once")
	# Deeper tiles start later: up to FALL_STEP_DELAY_SEC per tile of depth.
	map._step_collapse_animations(5.0)
	_check(map._fall_x.is_empty(), "and the fall ends as before")


## Power-up icons share one texture per kind, their shadows are drawn by one layer under them, and rare ones pulse on
## the map's clock instead of a tween each (#446). A blast can pierce crates (#329).
func _check_power_up_icons(view: Node2D, map: Node2D) -> void:
	view.start_match(_start("icons", {"width": 6, "height": 1, "tiles": "..+..."}), 1)
	var tweens := get_processed_tweens().size()
	map.apply_tile_changes({0: "b", 3: "b", 4: "d"})
	var first: Sprite2D = map.power_up_icon(Vector2i(0, 0))
	var second: Sprite2D = map.power_up_icon(Vector2i(3, 0))
	var rare: Sprite2D = map.power_up_icon(Vector2i(4, 0))
	_check(first.texture == second.texture and first.texture != rare.texture, "icons of one kind share a texture")
	_check(first.get_child_count() == 0 and map._power_up_shadows.get_index() == 0,
		"one layer draws every shadow, under the icons")
	_check(rare.has_meta("pulse") and get_processed_tweens().size() == tweens, "a rare icon pulses without a tween")
	var rest := first.scale
	map._step_power_up_pulse(map.RARE_PULSE_SECONDS)
	_check(rare.scale.is_equal_approx(rest * 1.12) and first.scale == rest, "a rare icon grows 12% and others stay")
	map._step_power_up_pulse(map.RARE_PULSE_SECONDS)
	_check(rare.scale.is_equal_approx(rest), "and shrinks back")
	map.apply_tile_changes({4: "b"})
	_check(not rare.has_meta("pulse") and rare.scale == rest and rare.texture == first.texture,
		"a rare icon that turns into a common one stops pulsing")
	var stopped: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 0), Vector2i(2, 0)]
	var pierced: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 0), Vector2i(2, 0), Vector2i(3, 0), Vector2i(4, 0)]
	_check(map.compute_blast_cells(Vector2i(1, 0), 3) == stopped, "a blast stops at a crate")
	_check(map.compute_blast_cells(Vector2i(1, 0), 3, true) == pierced, "a piercing blast goes through it")


## The drawn tiles that are not holes. A tile that sinks during a match keeps its cell under the opaque hole drawn over
## it, so the tile layer never rebuilds while a wave falls.
func _cells(map: Node2D) -> Dictionary:
	var layer: TileMapLayer = map.get_node("Tiles")
	var cells := {}
	for cell in layer.get_used_cells():
		if map.tile_at(cell) != "~":
			cells[cell] = layer.get_cell_atlas_coords(cell)
	return cells


## An object is see-through only while a player is behind it.
func _check_fading(view: Node2D, map: Node2D) -> void:
	var behind: Vector2i = Island.Rows.OVERHANGS[0].position
	var sprite: Sprite2D = map._overhangs[behind]
	var other: Sprite2D = map._overhangs[Island.Rows.OVERHANGS[1].position]
	_check(sprite.z_index == 3 and sprite.modulate.a == 1.0, "the upper parts of objects are opaque, above players and below bombs")
	view.apply_snapshot(_snapshot(1, behind))
	await create_timer(0.3).timeout
	_check(is_equal_approx(sprite.modulate.a, map.OVERHANG_ALPHA) and other.modulate.a == 1.0, "only the object with a player behind it fades")
	view.apply_snapshot(_snapshot(2, Vector2i(50, 50)))
	await create_timer(0.3).timeout
	_check(sprite.modulate.a == 1.0, "it is opaque again once the player has left")

	map._fade(sprite, map.OVERHANG_ALPHA)
	var first: Tween = map._fade_tweens[sprite]
	map._fade(sprite, 1.0)
	_check(not first.is_valid(), "a new fade stops the one still running")
	await create_timer(0.3).timeout
	_check(sprite.modulate.a == 1.0, "and the last fade wins")

	view.apply_snapshot(_snapshot(3, behind, 0))
	await create_timer(0.3).timeout
	_check(is_equal_approx(sprite.modulate.a, map.OVERHANG_ALPHA), "a knocked-out player behind an object still fades it")


func _snapshot(tick: int, tile: Vector2i, hp: int = 3, match_id: String = "island") -> Dictionary:
	return {"matchId": match_id, "tick": tick, "players": [{"playerId": 1, "x": tile.x, "y": tile.y, "facing": "down", "alive": hp > 0, "hp": hp}], "bombs": [], "explosions": []}


## Every tile with art in overhang.png is open and can fade.
func _is_overhang_open(tiles: String, size: Vector2i) -> bool:
	var image := Island.OVERHANG.get_image()
	var pixels := image.get_width() / size.x
	var found := 0
	for y in size.y:
		for x in size.x:
			if image.get_region(Rect2i(x * pixels, y * pixels, pixels, pixels)).is_invisible():
				continue
			found += 1
			if tiles[y * size.x + x] != "." or not Island.Rows.OVERHANGS.any(func(rect: Rect2i) -> bool: return rect.has_point(Vector2i(x, y))):
				return false
	return found > 0


func _check_zone_barriers(view: Node2D, map: Node2D) -> void:
	var raw_tiles := ".#..#."
	var zones := [
		{"group": "outer_barrier", "tiles": [1], "openMs": 25000, "warningMs": 5000},
		{"group": "center_barrier", "tiles": [4], "openMs": 118000, "warningMs": 5000},
	]
	var start := _start("zones-check", {"width": 3, "height": 2, "tiles": raw_tiles})
	start["zones"] = zones
	var msg: Dictionary = JSON.parse_string(JSON.stringify(start))
	msg["type"] = "match_start"
	_check(ProtocolV0.decode_fields(msg, Vector2i.ZERO), "zones: valid match_start.zones decodes cleanly")
	var bad: Dictionary = JSON.parse_string(JSON.stringify(start))
	bad["type"] = "match_start"
	bad.zones[0]["tiles"] = [99]
	_check(not ProtocolV0.decode_fields(bad, Vector2i.ZERO), "zones: out-of-range barrier index is rejected")

	view.start_match(start, 1)
	var barriers = map.get_zone_barriers()
	var overlay: CanvasLayer = view._map_overlay
	_check(barriers != null and barriers.has_active_barriers(), "zones: barriers activate on start_match")
	_check(barriers.is_locked_barrier_tile(Vector2i(1, 0)) and barriers.is_locked_barrier_tile(Vector2i(1, 1)),
		"zones: both outer and center barrier tiles report locked")
	_check(not overlay.is_processing(), "zones: minimap overlay does not run _process outside warning windows")

	view.apply_snapshot({"matchId": "zones-check", "tick": 420, "elapsedMs": 21000, "tileChanges": [], "players": [], "bombs": [], "explosions": []})
	_check(barriers.has_active_warning(21000) and overlay._zone_banner.visible,
		"zones: warning window enables active warning and HUD banner")
	_check(overlay.is_processing(), "zones: minimap overlay animates during active zone warning")

	# Normal tileChanges unlock clears outer barrier while keeping center barrier intact.
	view.apply_snapshot({"matchId": "zones-check", "tick": 500, "elapsedMs": 25000,
		"tileChanges": [{"x": 1, "y": 0, "tile": "."}], "players": [], "bombs": [], "explosions": []})
	_check(not barriers.is_locked_barrier_tile(Vector2i(1, 0)) and barriers.is_locked_barrier_tile(Vector2i(1, 1)),
		"zones: tileChanges unlock clears only the unlocked barrier")
	_check(barriers.has_active_barriers() and overlay._zone_banner.visible,
		"zones: center barrier stays active and open banner displays briefly")

	# Full-map resync (e.g. reconnect) must also sync ZoneBarriers._tile_bytes and deactivate cleared barriers.
	view.apply_snapshot({"matchId": "zones-check", "tick": 2400, "elapsedMs": 120000,
		"fullTiles": "......", "players": [], "bombs": [], "explosions": []})
	_check(not barriers.is_locked_barrier_tile(Vector2i(1, 1)) and not barriers.has_active_barriers(),
		"zones: apply_full_tiles resync clears unlocked barriers from ZoneBarriers")
	_check(not overlay._zone_banner.visible, "zones: unlock banner hides after hold window")


func _start(id: String, map: Dictionary) -> Dictionary:
	return {"matchId": id, "tick": 0, "map": map, "roster": [{"playerId": 1, "squadId": 1, "displayName": "You"}]}


func _server_file(file: String) -> String:
	var path := ProjectSettings.globalize_path("res://").path_join("../server/src/maps/" + file).simplify_path()
	return FileAccess.get_file_as_string(path).replace("\r", "").replace("\n", "")


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: " + what)
