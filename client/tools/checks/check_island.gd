## Checks the island map (#121) without a server: the server's files match the client's picture, crates break, a
## full map keeps the picture, other maps still show the default tiles, and the minimap and area names work.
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

	if _failures == 0:
		print("All %d island checks passed." % _checks)
	quit(1 if _failures else 0)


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
