## Checks the collapse warning flash (#108) without a server: protocol validation, binary v2 decoding,
## scene instantiation inside Map without touching map.tscn, per-tile warning band bounds, flash cadence
## across the 5-second window, full-map resync preservation, transparent crack keying for the island map,
## and minimap warning integration.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_collapse_warning.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const CollapseWarningView = preload("res://match/map/collapse_warning.gd")
const Island = preload("res://match/map/island.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")
const SnapshotCodec = preload("res://network/snapshot_codec.gd")
## Loaded when the checks start: match.gd uses the Connection autoload.
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(20, 20)
const YOU := 1

var _checks := 0
var _failures := 0


func _initialize() -> void:
	_run()


func _run() -> void:
	var sfx := root.get_node_or_null("SoundEffects")
	if sfx != null:
		sfx.set_muted(true)
	_check_protocol_validation()
	_check_binary_v2_warning_decode()
	_check_transparent_crack_texture()
	await _check_warning_lifecycle()
	await _check_island_compatibility()
	await process_frame
	if _failures == 0:
		print("All %d collapse warning checks passed." % _checks)
	quit(1 if _failures > 0 else 0)


func _check_protocol_validation() -> void:
	var valid := _json_snapshot({"currentInset": 0, "nextInset": 5})
	_check(ProtocolV0.decode_fields(valid, MAP_SIZE), "JSON snapshot: valid collapseWarning passes")
	_check(valid.collapseWarning.currentInset is int and valid.collapseWarning.nextInset is int,
		"JSON snapshot: collapseWarning insets are ints")
	_check(ProtocolV0.decode_fields(_json_snapshot(null), MAP_SIZE), "JSON snapshot: null collapseWarning passes")
	_check(not ProtocolV0.decode_fields(_json_snapshot({"currentInset": 5, "nextInset": 5}), MAP_SIZE),
		"JSON snapshot: equal insets rejected")
	_check(not ProtocolV0.decode_fields(_json_snapshot({"currentInset": 0, "nextInset": 10}), MAP_SIZE),
		"JSON snapshot: inset covering whole map rejected")
	_check(not ProtocolV0.decode_fields(_json_snapshot({"currentInset": -1, "nextInset": 3}), MAP_SIZE),
		"JSON snapshot: negative inset rejected")
	var ms_coast: Dictionary = JSON.parse_string(JSON.stringify({
		"v": 0, "type": "match_start", "matchId": "m1", "tick": 0, "collapseShape": "coastline",
		"map": {"width": 3, "height": 1, "tiles": "..."},
		"roster": [{"playerId": YOU, "squadId": 1, "displayName": "you"}],
	}))
	_check(ProtocolV0.decode_fields(ms_coast, Vector2i.ZERO), "JSON match_start: valid collapseShape passes")
	var ms_bad: Dictionary = JSON.parse_string(JSON.stringify({
		"v": 0, "type": "match_start", "matchId": "m2", "tick": 0, "collapseShape": "circle",
		"map": {"width": 3, "height": 1, "tiles": "..."},
		"roster": [{"playerId": YOU, "squadId": 1, "displayName": "you"}],
	}))
	_check(not ProtocolV0.decode_fields(ms_bad, Vector2i.ZERO), "JSON match_start: unknown collapseShape rejected")
	_check(CollapseWarningView.build_island_dist_sq(["...", "...", "..."]).is_empty(),
		"build_island_dist_sq: borderless map returns empty array")


func _check_binary_v2_warning_decode() -> void:
	var roster: Array[Dictionary] = [{"playerId": YOU, "squadId": 1, "displayName": "you"}]
	var active := SnapshotCodec.decode(_encode_v2_packet(1, 0, 5), roster, MAP_SIZE)
	_check(active.has("collapseWarning") and active.collapseWarning.currentInset == 0 and active.collapseWarning.nextInset == 5,
		"binary v2: active collapseWarning decoded")
	var cleared := SnapshotCodec.decode(_encode_v2_packet(2, 0, 0), roster, MAP_SIZE)
	_check(not cleared.is_empty() and not cleared.has("collapseWarning"),
		"binary v2: nextInset 0 decodes with no collapseWarning")


func _check_transparent_crack_texture() -> void:
	var tex := CollapseWarningView.build_crack_texture()
	_check(tex != null, "crack texture: built 16x16 pixel-art fracture atlas")
	var img := tex.get_image()
	_check(img != null and not img.is_empty(), "crack texture: image readable")
	if img != null and not img.is_empty():
		_check(img.get_width() == 16 * CollapseWarningView.CRACK_COLUMNS and img.get_height() == 32,
			"crack texture: 16 pre-oriented variants x 2 stages of 16x16 pixel art")
		_check(img.get_pixel(0, 0).a == 0.0, "crack texture: background is transparent")
		var opaque_crack_pixels := 0
		for y in range(img.get_height()):
			for x in range(img.get_width()):
				if img.get_pixel(x, y).a > 0.5:
					opaque_crack_pixels += 1
		_check(opaque_crack_pixels > 0, "crack texture: fracture pixels drawn")


func _check_warning_lifecycle() -> void:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame

	var map: Node2D = view.get_node("Map")
	var warning_view: CollapseWarningView = map.get_collapse_warning_view()
	_check(warning_view != null and warning_view.get_parent() == map, "scene: CollapseWarningView is a child of Map")

	view.start_match(_match_start("collapse-1", MAP_SIZE, ".".repeat(MAP_SIZE.x * MAP_SIZE.y)), YOU)
	_check(not map.is_collapse_warning_active() and not warning_view.visible and not warning_view.is_processing(),
		"idle: warning hidden and not processing at match start")

	# Activate wave 1: inset 0 -> 3 at elapsedMs = 55000.
	_apply(view, "collapse-1", 1100, 55000, {"currentInset": 0, "nextInset": 3})
	_check(map.is_collapse_warning_active() and warning_view.visible and warning_view.is_processing(),
		"wave 1: warning active, visible and processing")
	_check(warning_view.get_current_inset() == 0 and warning_view.get_next_inset() == 3,
		"wave 1: stores currentInset and nextInset")
	_check(warning_view.is_flash_on(), "wave 1: starts on bright half of flash")
	_check(warning_view.is_tile_warning(Vector2i(0, 0)) and warning_view.is_tile_warning(Vector2i(2, 10)),
		"wave 1: perimeter band tiles flagged for flashing")
	_check(not warning_view.is_tile_warning(Vector2i(3, 3)) and not warning_view.is_tile_warning(Vector2i(10, 10)),
		"wave 1: safe inner tiles not flagged")
	_check(view._map_overlay._warning_active and view._map_overlay.is_processing(),
		"wave 1: minimap warning active")

	# Verify flash toggles off and back on while progressing over 5 seconds.
	var saw_off := false
	var saw_on_again := false
	var elapsed_ms := 55000
	for step in range(40):
		elapsed_ms += 50
		_apply(view, "collapse-1", 1101 + step, elapsed_ms, {"currentInset": 0, "nextInset": 3})
		warning_view.step_animation(0.05)
		if not warning_view.is_flash_on():
			saw_off = true
		elif saw_off:
			saw_on_again = true
	_check(saw_off and saw_on_again, "flash: tiles visibly flash off and back on during the warning")
	var mid_progress := warning_view.get_progress()
	_check(mid_progress > 0.3 and mid_progress < 0.6, "progress: tracks 5-second server elapsedMs (got %.2f)" % mid_progress)

	# Full-map resync during an ongoing warning must NOT reset progress back to 0.
	var resync_snapshot := _snapshot("collapse-1", 1141, elapsed_ms + 50, {"currentInset": 0, "nextInset": 3})
	resync_snapshot["fullTiles"] = ".".repeat(MAP_SIZE.x * MAP_SIZE.y)
	_check(view.apply_snapshot(resync_snapshot), "resync: full-map snapshot applied")
	_check(warning_view.get_progress() >= mid_progress - 0.01,
		"resync: full-map update preserves ongoing warning progress")

	# Advance into final second and verify progress reaches urgent tier (> 0.8).
	_apply(view, "collapse-1", 1190, 59500, {"currentInset": 0, "nextInset": 3})
	warning_view.step_animation(0.5)
	_check(warning_view.get_progress() >= 0.8, "urgent: progress reaches final second")

	# Collapse wave 1 to holes and clear warning.
	var changes: Array[Dictionary] = []
	for y in range(MAP_SIZE.y):
		for x in range(MAP_SIZE.x):
			if x < 3 or y < 3 or x >= MAP_SIZE.x - 3 or y >= MAP_SIZE.y - 3:
				changes.append({"x": x, "y": y, "tile": "~"})
	var collapse_snap := _snapshot("collapse-1", 1200, 60000, null)
	collapse_snap["tileChanges"] = changes
	_check(view.apply_snapshot(collapse_snap), "collapse: wave 1 collapse snapshot applied")
	_check(not map.is_collapse_warning_active() and not warning_view.visible and not warning_view.is_processing(),
		"collapse: warning clears and stops processing once tiles fall")
	_check(not view._map_overlay._warning_active and not view._map_overlay.is_processing(),
		"collapse: minimap warning clears")
	_check(map.tile_at(Vector2i(1, 0)) == "~" and map.tile_at(Vector2i(2, 0)) == "~",
		"collapse: adjacent tiles become holes before the fall animation finishes")
	var minimap_image: Image = view._map_overlay._image
	_check(minimap_image.get_pixel(1, 0).is_equal_approx(map.COLLAPSED_COLOR)
		and minimap_image.get_pixel(2, 0).is_equal_approx(map.COLLAPSED_COLOR),
		"collapse: the minimap paints the whole strip of adjacent holes")
	_check(not map._fall_x.is_empty(), "collapse: visible holes retain their fall effect")
	map._step_collapse_animations(1.0)
	_check(map._fall_x.is_empty() and not map._collapse_overlay.visible,
		"collapse: the shared clock finishes and clears the fall effect")

	# Wave 2: inset 3 -> 6 starts fresh at progress 0, excludes already-collapsed outer ring and inner safe zone.
	_apply(view, "collapse-1", 1400, 70000, {"currentInset": 3, "nextInset": 6})
	_check(warning_view.is_warning_active() and warning_view.get_progress() == 0.0,
		"wave 2: new wave resets progress to 0")
	_check(not warning_view.is_tile_warning(Vector2i(1, 1)), "wave 2: already collapsed outer ring excluded")
	_check(warning_view.is_tile_warning(Vector2i(3, 10)) and warning_view.is_tile_warning(Vector2i(5, 5)),
		"wave 2: new perimeter ring flagged")
	_check(not warning_view.is_tile_warning(Vector2i(6, 6)), "wave 2: inner safe area excluded")

	# A hole inside the warning band is also excluded from flashing.
	map.apply_tile_changes([{"x": 4, "y": 4, "tile": "~"}])
	_check(not warning_view.is_tile_warning(Vector2i(4, 4)), "holes: collapsed tile inside band never flashes")

	# Starting a new match clears any active warning.
	view.start_match(_match_start("collapse-2", MAP_SIZE, ".".repeat(MAP_SIZE.x * MAP_SIZE.y)), YOU)
	_check(not map.is_collapse_warning_active() and not warning_view.visible,
		"restart: new match clears active warning")

	# Snapshot without elapsedMs still progresses via local delta.
	var no_elapsed := _snapshot("collapse-2", 1, 0, {"currentInset": 0, "nextInset": 2})
	no_elapsed.erase("elapsedMs")
	_check(view.apply_snapshot(no_elapsed), "no elapsedMs: snapshot applied")
	warning_view.step_animation(1.0)
	_check(is_equal_approx(warning_view.get_progress(), 0.2), "no elapsedMs: local delta advances progress")

	# Malformed warning dict safely clears instead of crashing.
	map.show_collapse_warning({"currentInset": 5, "nextInset": 2}, 1000)
	_check(not map.is_collapse_warning_active(), "invalid band: safely clears warning")

	view.free()


func _check_island_compatibility() -> void:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame

	var size := Island.size()
	var tiles := _server_file("island.txt")
	var terrain := _server_file("island_terrain.txt")

	# Without collapseShape: "coastline" (older server or mixed room), island stays in rectangular fallback.
	var fallback_start := _match_start("island-rect", size, tiles)
	fallback_start.map["name"] = Island.NAME
	fallback_start.map["terrain"] = terrain
	view.start_match(fallback_start, YOU)
	var map: Node2D = view.get_node("Map")
	var warning_view: CollapseWarningView = map.get_collapse_warning_view()
	_check(not warning_view.is_island_shaped(), "island: defaults to rectangular fallback when collapseShape omitted")

	# Active rectangular warning before switching to coastline island must not pollute the prepared band cache.
	_apply(view, "island-rect", 1100, 55000, {"currentInset": 0, "nextInset": 3})
	_check(warning_view.is_warning_active(), "island: rectangular fallback activates warning before switching")

	# With collapseShape: "coastline", island switches to connectivity-pruned coastline collapse.
	var start := _match_start("island-warn", size, tiles)
	start["collapseShape"] = "coastline"
	start.map["name"] = Island.NAME
	start.map["terrain"] = terrain
	view.start_match(start, YOU)
	_check(warning_view.is_island_shaped(), "island: warning switches to coastline-shaped collapse when negotiated")
	_check(not warning_view.is_warning_active() and not warning_view._island_bands.has(Vector2i(0, 3)),
		"island: starting a new coastline match clears any previous warning before setting the board")

	for i in range(11):
		await process_frame
	var prepared: CollapseWarningView.IslandBand = warning_view._island_bands.get(Vector2i(0, 5))
	_check(prepared != null, "island: prepares Wave 1 before receiving a warning")
	_check(warning_view._island_bands.has(Vector2i(40, 45)) and not warning_view.is_processing(),
		"island: finishes preparing standard waves and stops per-frame processing")
	_apply(view, "island-warn", 1100, 55000, {"currentInset": 0, "nextInset": 5})
	_check(warning_view.is_warning_active(), "island: warning activates cleanly on 100x100 island map")
	_check(warning_view.get_island_band() == prepared, "island: first warning reuses the prepared contour and textures")
	if prepared != null:
		var minimap_band := prepared.minimap_band.get_image()
		_check(minimap_band.get_pixel(50, 6) == Color.WHITE and minimap_band.get_pixel(50, 50).a == 0.0,
			"island: minimap shows the same warning band with transparent safe tiles")
	_check(map.apply_full_tiles(tiles), "island: accepts a full map during the warning")
	_check(warning_view.get_island_band() == prepared, "island: full-map resync reuses the active warning geometry")
	_check(not warning_view.is_tile_warning(Vector2i(0, 0)), "island: ocean corner never flashes")
	_check(not warning_view.is_tile_warning(Vector2i(50, 50)), "island: centre of island stays safe during wave 1")
	_check(warning_view.is_tile_warning(Vector2i(50, 6)) and warning_view.is_tile_warning(Vector2i(68, 12)),
		"island: disconnected Wave 1 pockets (50, 6) and (68, 12) fold into Wave 1 warning")
	_check(warning_view.get_contour_segment_count() > 0, "island: generates organic safe-zone contour border")
	var wave1_warning_tiles := 0
	for y in range(size.y):
		for x in range(size.x):
			if warning_view.is_tile_warning(Vector2i(x, y)):
				wave1_warning_tiles += 1
	_check(wave1_warning_tiles == 1236, "island: wave 1 warning matches server coastline band (got %d)" % wave1_warning_tiles)

	# Wave 6 folds disconnected pocket (54, 69) into Wave 6 warning.
	_apply(view, "island-warn", 2600, 130000, {"currentInset": 25, "nextInset": 30})
	_check(warning_view.is_tile_warning(Vector2i(54, 69)),
		"island: disconnected Wave 6 pocket (54, 69) folds into Wave 6 warning")

	# Wave 9 leaves the exact 99-tile central compass arena matching server/test/game.test.js.
	_apply(view, "island-warn", 3500, 175000, {"currentInset": 40, "nextInset": 45})
	var wave9_safe := 0
	for y in range(size.y):
		for x in range(size.x):
			if warning_view.is_tile_safe_after_wave(Vector2i(x, y)):
				wave9_safe += 1
	_check(wave9_safe == 99 and warning_view.is_tile_safe_after_wave(Vector2i(50, 50)),
		"island: wave 9 leaves the exact 99-tile central compass arena (got %d)" % wave9_safe)

	# Collapse status banner must sit clear of the area-name label (AREA_TOP = 100, height ~50).
	var status_container: Control = view._match_status.get_parent()
	_check(status_container.offset_top >= view._map_overlay.AREA_TOP + 50.0,
		"layout: collapse status banner stays clear of area name label")
	view.free()


func _match_start(match_id: String, size: Vector2i, tiles: String) -> Dictionary:
	return {
		"matchId": match_id,
		"tick": 0,
		"map": {"width": size.x, "height": size.y, "tiles": tiles},
		"roster": [{"playerId": YOU, "squadId": 1, "displayName": "you"}],
	}


func _snapshot(match_id: String, tick: int, elapsed_ms: int, warning: Variant) -> Dictionary:
	return {
		"matchId": match_id,
		"tick": tick,
		"ackSeq": 0,
		"elapsedMs": elapsed_ms,
		"collapseWarning": warning,
		"players": [{"playerId": YOU, "squadId": 1, "x": 10, "y": 10, "facing": "down", "hp": 3, "invulnerableUntilMs": 0}],
		"bombs": [],
		"explosions": [],
		"tileChanges": [],
	}


func _apply(view: Node2D, match_id: String, tick: int, elapsed_ms: int, warning: Variant) -> void:
	_check(view.apply_snapshot(_snapshot(match_id, tick, elapsed_ms, warning)), "snapshot %d applied" % tick)


func _json_snapshot(warning: Variant) -> Dictionary:
	var msg := {
		"v": 0,
		"type": "snapshot",
		"matchId": "json-warn",
		"tick": 10,
		"ackSeq": 0,
		"elapsedMs": 55000,
		"collapseWarning": warning,
		"players": [{"playerId": YOU, "squadId": 1, "x": 10, "y": 10, "facing": "down"}],
	}
	return JSON.parse_string(JSON.stringify(msg))


func _encode_v2_packet(tick: int, current_inset: int, next_inset: int) -> PackedByteArray:
	var packet := PackedByteArray()
	# Header (14) + 1 player (6) + map delta header (9) + 0 tile changes + 3 empty combat counts (6) + match state (11) = 46 bytes.
	packet.resize(46)
	packet[0] = SnapshotCodec.COLLAPSE_VERSION
	packet.encode_u32(1, tick)
	packet.encode_u64(5, 0)
	packet[13] = 1
	# Player 0 at (10, 10) facing down (1).
	packet[14] = 0
	packet.encode_u16(15, 10)
	packet.encode_u16(17, 10)
	packet[19] = 1
	# Map header: mode=0 (delta), baseTick=tick, tileCount=0.
	packet[20] = 0
	packet.encode_u32(21, tick)
	packet.encode_u32(25, 0)
	# Combat counts: 0 bombs, 0 explosions, 0 player states (already zeroed).
	# Match state at offset 35: remainingMs, currentInset, nextInset, finalStage, resultReason, winnerRosterIndex.
	packet.encode_u32(35, 155000)
	packet.encode_u16(39, current_inset)
	packet.encode_u16(41, next_inset)
	packet[43] = 0
	packet[44] = 0
	packet[45] = 255
	return packet


func _server_file(file: String) -> String:
	var path := ProjectSettings.globalize_path("res://").path_join("../server/src/maps/" + file).simplify_path()
	return FileAccess.get_file_as_string(path).replace("\r", "").replace("\n", "")


func _check(passed: bool, what: String) -> void:
	_checks += 1
	if not passed:
		_failures += 1
		printerr("FAILED: " + what)
