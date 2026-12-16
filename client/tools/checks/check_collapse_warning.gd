## Checks the collapse warning flash (#108) without a server: protocol validation, binary v2 decoding,
## scene instantiation inside Map without touching map.tscn, per-tile warning band bounds, flash cadence
## across the 5-second window, full-map resync preservation, transparent crack keying for the island map,
## personal danger notices and minimap warning integration, and the per-frame cost of the warning (#446): redraws at
## 30 Hz, per-tile lookup tables and the danger ring scan.
## Run from the repo root. The first command is only needed once on a fresh clone, to import the art:
##   godot --headless --path client --import
##   godot --headless --path client --script res://tools/checks/check_collapse_warning.gd
## It prints each failed check and exits with code 1 if there are any.
extends SceneTree

const CollapseWarningView = preload("res://match/map/collapse_warning.gd")
const CollapsePlayerCue = preload("res://match/map/collapse_player_cue.gd")
const Island = preload("res://match/map/island.gd")
const ProtocolV0 = preload("res://network/protocol_v0.gd")
const SnapshotCodec = preload("res://network/snapshot_codec.gd")
## Loaded when the checks start: match.gd uses the Connection autoload.
const MATCH_SCENE_PATH := "res://match/match.tscn"

const MAP_SIZE := Vector2i(20, 20)
const YOU := 1

var _checks := 0
var _failures := 0


class CollapseAudioSpy extends Node:
	var events: Array[Dictionary] = []

	func play_warning() -> void:
		events.append({"kind": "warning"})

	func play_collapse_rumble(attenuation_db := 0.0) -> void:
		events.append({"kind": "rumble", "db": attenuation_db})

	func play_collapse_crack(attenuation_db := 0.0, pitch_scale := 1.0) -> void:
		events.append({"kind": "crack", "db": attenuation_db, "pitch": pitch_scale})

	func play_collapse_tick(seconds_left: int, attenuation_db := 0.0) -> void:
		events.append({"kind": "tick", "sec": seconds_left, "db": attenuation_db})

	func play_collapse_fall(attenuation_db := 0.0) -> void:
		events.append({"kind": "fall", "db": attenuation_db})

	func play_collapse_safe() -> void:
		events.append({"kind": "safe"})


func _initialize() -> void:
	_run()


func _run() -> void:
	var sfx := root.get_node_or_null("SoundEffects")
	if sfx != null:
		sfx.set_muted(true)
	_check_protocol_validation()
	_check_binary_v2_warning_decode()
	_check_transparent_crack_texture()
	_check_flash_cap_and_inward_cracks()
	await _check_warning_lifecycle()
	await _check_redraw_throttle()
	await _check_smart_escape_and_player_cue()
	await _check_staged_collapse_audio()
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
		_check(img.get_width() == 16 * CollapseWarningView.CRACK_COLUMNS and img.get_height() == 16 * CollapseWarningView.CRACK_STAGES,
			"crack texture: all branch combinations and growth stages fit the atlas")
		_check(img.get_pixel(0, 0).a == 0.0, "crack texture: background is transparent")
		var opaque_crack_pixels := 0
		for y in range(img.get_height()):
			for x in range(img.get_width()):
				if img.get_pixel(x, y).a > 0.5:
					opaque_crack_pixels += 1
		_check(opaque_crack_pixels > 0, "crack texture: fracture pixels drawn")
		var joined := true
		for y in range(16):
			for x in range(16):
				var col := CollapseWarningView.crack_variant_for(x, y)
				var right := CollapseWarningView.crack_variant_for(x + 1, y)
				var below := CollapseWarningView.crack_variant_for(x, y + 1)
				var last := img.get_height() - 16
				joined = joined and img.get_pixel(col * 16 + 15, last + 7).a == img.get_pixel(right * 16, last + 7).a
				joined = joined and img.get_pixel(col * 16 + 7, last + 15).a == img.get_pixel(below * 16 + 7, last).a
		_check(joined, "cracks meet across horizontal and vertical tile boundaries")


func _check_flash_cap_and_inward_cracks() -> void:
	var f0 := CollapseWarningView._flash_frequency_hz(0.0)
	var f5 := CollapseWarningView._flash_frequency_hz(0.5)
	var f1 := CollapseWarningView._flash_frequency_hz(1.0)
	_check(f0 > 0.0 and f0 <= f5 and f5 <= f1 and f1 <= 2.0,
		"flash cadence: ramps smoothly and stays <= 2.0 Hz for visual comfort (got %.2f -> %.2f -> %.2f)" % [f0, f5, f1])
	var outer_early := CollapseWarningView.crack_stage_for(0.16, 4, 4, 0.0)
	var inner_early := CollapseWarningView.crack_stage_for(0.16, 4, 4, 1.0)
	_check(outer_early > inner_early,
		"inward cracks: outer edge cracks ahead of inner edge (outer=%d, inner=%d)" % [outer_early, inner_early])
	var outer_late := CollapseWarningView.crack_stage_for(0.95, 4, 4, 0.0)
	var inner_late := CollapseWarningView.crack_stage_for(0.95, 4, 4, 1.0)
	_check(outer_late == CollapseWarningView.CRACK_STAGES - 1 and inner_late == CollapseWarningView.CRACK_STAGES - 1,
		"inward cracks: both outer and inner tiles reach full fracture before drop")


## The warning animates every frame but redraws at most 30 times a second, and at once when it starts, when the
## camera moves past the tiles it drew, or when the board changes (#446). A warning view on its own, small enough to
## be all on screen, so no camera moves it.
func _check_redraw_throttle() -> void:
	var warning_view: CollapseWarningView = (load("res://match/map/collapse_warning.tscn") as PackedScene).instantiate()
	root.add_child(warning_view)
	await process_frame
	var bytes := ".".repeat(MAP_SIZE.x * MAP_SIZE.y).to_ascii_buffer()
	warning_view.set_board(MAP_SIZE, Vector2i(8, 8), Vector2.ZERO, bytes)
	var draws := [0]
	warning_view.draw.connect(func() -> void: draws[0] += 1)
	warning_view.set_warning({"currentInset": 0, "nextInset": 3}, 55000)
	# Step by hand: _process would add real frame times.
	warning_view.set_process(false)
	await process_frame
	_check(draws[0] == 1, "throttle: a new warning draws at once (got %d)" % draws[0])
	for fps in [60, 144]:
		draws[0] = 0
		for i in fps:
			warning_view.step_animation(1.0 / fps)
			await process_frame
		_check(draws[0] >= 29 and draws[0] <= 31, "throttle: one second at %d fps redraws about 30 times (got %d)" % [fps, draws[0]])
	_check(is_equal_approx(warning_view.get_progress(), 0.4), "throttle: progress still advances every frame (got %.3f)" % warning_view.get_progress())
	draws[0] = 0
	warning_view.set_warning({"currentInset": 0, "nextInset": 4}, 58000)
	await process_frame
	_check(draws[0] == 1, "throttle: a new band draws at once")
	# The same band again and changed tiles show on the next throttled redraw.
	draws[0] = 0
	warning_view.set_warning({"currentInset": 0, "nextInset": 4}, 58050)
	bytes[5 * MAP_SIZE.x + 1] = CollapseWarningView.BYTE_BREAKABLE
	warning_view.set_tile_bytes(bytes)
	warning_view.step_animation(0.001)
	await process_frame
	_check(draws[0] == 0, "throttle: the same band, new tiles and a short frame wait for the next redraw")
	warning_view.step_animation(CollapseWarningView.REDRAW_INTERVAL_SEC)
	await process_frame
	_check(draws[0] == 1, "throttle: and then redraw")
	# As if the camera had moved past the drawn tiles.
	draws[0] = 0
	warning_view._drawn_bounds = Rect2i()
	warning_view.step_animation(0.001)
	await process_frame
	_check(draws[0] == 1, "throttle: redraws at once when the view leaves the drawn tiles")
	draws[0] = 0
	warning_view.set_board(Vector2i(24, 24), Vector2i(8, 8), Vector2.ZERO, ".".repeat(24 * 24).to_ascii_buffer())
	await process_frame
	_check(draws[0] >= 1, "throttle: a new board draws at once")
	warning_view.free()


func _check_smart_escape_and_player_cue() -> void:
	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame

	var map: Node2D = view.get_node("Map")
	var warning_view: CollapseWarningView = map.get_collapse_warning_view()
	var cue: CollapsePlayerCue = view._collapse_player_cue
	_check(cue != null and cue.get_parent() == view, "player cue: CollapsePlayerCue instantiated by MatchView")

	# Build a 12x12 arena where wave 1 warns inset 0..3 (safe inner square is 3..8).
	var sz := Vector2i(12, 12)
	view.start_match(_match_start("escape-bfs", sz, ".".repeat(sz.x * sz.y)), YOU)
	# Put a solid wall directly east of (2, 5) at (3, 5) and above-east at (3, 4),
	# leaving an open corridor south to (2, 6) -> (3, 6).
	map.apply_tile_changes([
		{"x": 3, "y": 5, "tile": "#"},
		{"x": 3, "y": 4, "tile": "#"},
	])
	var snap := _snapshot("escape-bfs", 100, 55000, {"currentInset": 0, "nextInset": 3})
	snap.players[0].x = 2
	snap.players[0].y = 5
	_check(view.apply_snapshot(snap), "escape BFS: snapshot applied")
	_check(cue.is_cue_active(), "player cue: active while standing on collapsing ground")
	_check(cue.get_display_digit() == 4, "player cue: shows '!' emblem at 5-4s remaining")
	_check(cue.get_escape_status() == CollapseWarningView.EscapeStatus.CLEAR,
		"escape BFS: finds open route around solid wall")
	_check(cue.get_escape_direction() == Vector2i.DOWN,
		"escape BFS: directs player DOWN around wall instead of into wall (got %s)" % cue.get_escape_direction())

	# Put an active bomb blast on (2, 6) and (3, 6): BFS should reroute UP around (3, 4) to (3, 3).
	var bomb_snap := _snapshot("escape-bfs", 101, 55050, {"currentInset": 0, "nextInset": 3})
	bomb_snap.players[0].x = 2
	bomb_snap.players[0].y = 5
	bomb_snap["bombs"] = [{"bombId": 7, "x": 2, "y": 6, "fuseRemainingMs": 1200, "blastCells": [{"x": 2, "y": 6}, {"x": 3, "y": 6}]}]
	_check(view.apply_snapshot(bomb_snap), "escape BFS: bomb hazard snapshot applied")
	var hazard_route := warning_view.find_escape_route(Vector2i(2, 5), {Vector2i(2, 6): true, Vector2i(3, 6): true})
	_check(hazard_route.status == CollapseWarningView.EscapeStatus.CLEAR and hazard_route.avoids_hazard
		and hazard_route.direction == Vector2i.UP,
		"escape BFS: avoids bomb blast corridor and routes UP (got %s)" % hazard_route)
	_check(cue.get_escape_direction() == Vector2i.UP,
		"player cue: live bomb hazard reroutes personal arrow UP")

	# Verify mid-slide cue consistency (P1): moving sprite partway through a step stays glued to
	# me.global_position even when a snapshot arrives with the server tile center.
	var me: Node2D = view._player_views[YOU]
	var mid_slide_pos := map.to_global(map.tile_center(Vector2i(2, 5))) + Vector2(12.0, -8.0)
	me.global_position = mid_slide_pos
	_check(view.apply_snapshot(_snapshot_at("escape-bfs", 102, 55100, {"currentInset": 0, "nextInset": 3}, Vector2i(2, 5))),
		"mid-slide: snapshot applied")
	_check(cue.global_position.is_equal_approx(mid_slide_pos),
		"mid-slide: personal cue stays anchored to live player position instead of snapping back to server tile")

	# Crossing onto safe ground (3, 3) on the live sprite must NOT flip-flop back to danger when
	# an in-flight snapshot still reports the old unsafe server tile (2, 5).
	me.global_position = map.to_global(map.tile_center(Vector2i(3, 3)))
	view._update_collapse_personal_cue()
	_check(not cue.is_cue_active() and view._match_status.text == "Outer tiles collapsing",
		"boundary cross: stepping onto safe ground clears cue and danger banner")
	_check(view.apply_snapshot(_snapshot_at("escape-bfs", 103, 55150, {"currentInset": 0, "nextInset": 3}, Vector2i(2, 5))),
		"boundary cross: in-flight unsafe snapshot applied")
	_check(not cue.is_cue_active() and view._match_status.text == "Outer tiles collapsing",
		"boundary cross: in-flight unsafe snapshot does not reopen cue or flip banner back to danger")

	# Surround (1, 8) on 3 sides with '#' and put a breakable crate '+' at (2, 8): must report BLOCKED_CRATE.
	map.apply_tile_changes([
		{"x": 1, "y": 7, "tile": "#"},
		{"x": 1, "y": 9, "tile": "#"},
		{"x": 0, "y": 8, "tile": "#"},
		{"x": 2, "y": 8, "tile": "+"},
	])
	var crate_snap := _snapshot_at("escape-bfs", 104, 56000, {"currentInset": 0, "nextInset": 3}, Vector2i(1, 8))
	_check(view.apply_snapshot(crate_snap), "escape crate: snapshot applied")
	_check(cue.get_escape_status() == CollapseWarningView.EscapeStatus.BLOCKED_CRATE
		and cue.get_escape_direction() == Vector2i.RIGHT,
		"escape crate: detects crate-blocked exit and points toward crate")
	_check(view._match_status.text == "Your tile is collapsing! Blast a crate to escape!",
		"escape crate: HUD warns player to blast a crate")

	# Replace crate with solid wall '#': must report TRAPPED.
	map.apply_tile_changes([{"x": 2, "y": 8, "tile": "#"}])
	var trapped_snap := _snapshot_at("escape-bfs", 105, 57100, {"currentInset": 0, "nextInset": 3}, Vector2i(1, 8))
	_check(view.apply_snapshot(trapped_snap), "escape trapped: snapshot applied")
	_check(cue.get_escape_status() == CollapseWarningView.EscapeStatus.TRAPPED
		and cue.get_escape_direction() == Vector2i.ZERO,
		"escape trapped: reports TRAPPED when walled in")

	# Verify pixel countdown transitions 3 -> 2 -> 1 and clears immediately on safe ground.
	warning_view.step_animation(0.6) # progress ~0.42 -> remaining ~2.9s -> digit 3
	view._update_collapse_personal_cue()
	_check(cue.get_display_digit() == 3, "player cue: switches to orange 3 at <= 3s (got %d)" % cue.get_display_digit())
	_apply_at(view, "escape-bfs", 106, 58200, {"currentInset": 0, "nextInset": 3}, Vector2i(1, 8))
	warning_view.step_animation(1.0) # progress ~0.64 -> remaining ~1.8s -> digit 2
	view._update_collapse_personal_cue()
	_check(cue.get_display_digit() == 2, "player cue: switches to red 2 at <= 2s (got %d)" % cue.get_display_digit())
	_apply_at(view, "escape-bfs", 107, 59300, {"currentInset": 0, "nextInset": 3}, Vector2i(1, 8))
	warning_view.step_animation(1.0) # progress ~0.86 -> remaining ~0.7s -> digit 1
	view._update_collapse_personal_cue()
	_check(cue.get_display_digit() == 1, "player cue: switches to urgent red 1 at <= 1s (got %d)" % cue.get_display_digit())

	# Step onto safe ground (5, 5): personal cue hides immediately.
	_apply_at(view, "escape-bfs", 108, 59350, {"currentInset": 0, "nextInset": 3}, Vector2i(5, 5))
	_check(not cue.is_cue_active() and not cue.visible,
		"player cue: disappears immediately when stepping onto safe ground")
	view.free()


func _check_staged_collapse_audio() -> void:
	var real_sfx := root.get_node("SoundEffects")
	real_sfx._ensure_streams()
	for sound_id in [
		real_sfx.Sound.COLLAPSE_RUMBLE,
		real_sfx.Sound.COLLAPSE_CRACK,
		real_sfx.Sound.COLLAPSE_TICK,
		real_sfx.Sound.COLLAPSE_FALL,
		real_sfx.Sound.COLLAPSE_SAFE,
	]:
		_check(real_sfx._streams.has(sound_id), "audio assets: SoundEffects loaded stream %d" % sound_id)

	var view: Node2D = (load(MATCH_SCENE_PATH) as PackedScene).instantiate()
	root.add_child(view)
	await process_frame

	real_sfx.name = "RealSoundEffects"
	var spy := CollapseAudioSpy.new()
	spy.name = "SoundEffects"
	root.add_child(spy)

	var big := Vector2i(40, 40)
	view.start_match(_match_start("audio-collapse", big, ".".repeat(big.x * big.y)), YOU)
	var map: Node2D = view.get_node("Map")
	var warning_view: CollapseWarningView = map.get_collapse_warning_view()

	# Start wave 1 while player stands in danger at (1, 20): full-volume rumble (0 dB).
	_apply_at(view, "audio-collapse", 10, 55000, {"currentInset": 0, "nextInset": 3}, Vector2i(1, 20))
	var rumbles := spy.events.filter(func(e: Dictionary) -> bool: return e.kind == "rumble")
	_check(rumbles.size() == 1 and is_equal_approx(float(rumbles[0].db), 0.0),
		"audio: rumble plays at 0 dB when player is in danger")

	# Advance through cracks and 3-2-1 ticks while in danger.
	var tick_times := [56300, 57100, 58100, 59100]
	for idx in range(tick_times.size()):
		_apply_at(view, "audio-collapse", 11 + idx, tick_times[idx], {"currentInset": 0, "nextInset": 3}, Vector2i(1, 20))
		warning_view.step_animation(1.0)
		view._update_collapse_personal_cue()
	var cracks := spy.events.filter(func(e: Dictionary) -> bool: return e.kind == "crack")
	var ticks := spy.events.filter(func(e: Dictionary) -> bool: return e.kind == "tick")
	_check(cracks.size() == 3, "audio: three staged rock cracks fire during warning (got %d)" % cracks.size())
	_check(ticks.size() == 3 and ticks[0].sec == 3 and ticks[1].sec == 2 and ticks[2].sec == 1,
		"audio: final 3-2-1 countdown pips fire in order while in danger")

	# Step onto safe ground (3, 20) while warning is still active: plays confirmation chime once.
	_apply_at(view, "audio-collapse", 20, 59500, {"currentInset": 0, "nextInset": 3}, Vector2i(3, 20))
	var safes := spy.events.filter(func(e: Dictionary) -> bool: return e.kind == "safe")
	_check(safes.size() == 1, "audio: safe-escape confirmation chime plays when leaving danger")
	# An in-flight snapshot with the adjacent unsafe server tile (2, 20) while sprite is safe on (3, 20)
	# must not reopen danger or replay the chime.
	_apply_at(view, "audio-collapse", 21, 59520, {"currentInset": 0, "nextInset": 3}, Vector2i(2, 20))
	view._update_collapse_personal_cue()
	var safes_after := spy.events.filter(func(e: Dictionary) -> bool: return e.kind == "safe")
	_check(safes_after.size() == 1, "audio: safe-escape chime does not replay on stale unsafe snapshot")

	# Collapse wave: plays falling crumble sound.
	var fall_snap := _snapshot("audio-collapse", 22, 60000, null)
	fall_snap.players[0].x = 3
	fall_snap.players[0].y = 20
	fall_snap["tileChanges"] = [{"x": 1, "y": 20, "tile": "~"}]
	_check(view.apply_snapshot(fall_snap), "audio: collapse snapshot applied")
	var falls := spy.events.filter(func(e: Dictionary) -> bool: return e.kind == "fall")
	_check(falls.size() == 1, "audio: crumbling rock fall sound plays when tiles drop")

	# Wave 2 while player stands deep inside the center (20, 20), far from inset 3..6:
	# rumble is strongly attenuated and distant cracks are suppressed.
	spy.events.clear()
	_apply_at(view, "audio-collapse", 30, 70000, {"currentInset": 3, "nextInset": 6}, Vector2i(20, 20))
	_apply_at(view, "audio-collapse", 31, 74000, {"currentInset": 3, "nextInset": 6}, Vector2i(20, 20))
	warning_view.step_animation(2.0)
	view._update_collapse_personal_cue()
	var far_rumbles := spy.events.filter(func(e: Dictionary) -> bool: return e.kind == "rumble")
	var far_cracks := spy.events.filter(func(e: Dictionary) -> bool: return e.kind == "crack")
	var far_ticks := spy.events.filter(func(e: Dictionary) -> bool: return e.kind == "tick")
	_check(far_rumbles.size() == 1 and float(far_rumbles[0].db) <= -14.0,
		"audio: rumble is attenuated when player is far in the safe zone")
	_check(far_cracks.is_empty() and far_ticks.is_empty(),
		"audio: distant cracks and countdown ticks stay quiet deep in safe zone")

	root.remove_child(spy)
	spy.free()
	real_sfx.name = "SoundEffects"
	view.free()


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
	var edge := _snapshot("collapse-1", 1100, 55000, {"currentInset": 0, "nextInset": 3})
	edge.players[0].x = 2
	_check(view.apply_snapshot(edge), "wave 1: local player starts on the last unsafe tile")
	_check(view._match_status.text == "Your tile is collapsing! Move inward!", "wave 1: personal warning on unsafe ground")
	for i in range(4):
		var edge_tile: Vector2i = [Vector2i(10, 17), Vector2i(2, 10), Vector2i(10, 2), Vector2i(17, 10)][i]
		var sides := warning_view._safe_sides(edge_tile)
		_check(sides == 1 << i, "wave 1: chipped edge faces the safe side at %s" % edge_tile)
		_check(warning_view._exit_direction(edge_tile, sides) == i, "wave 1: arrow points inward from %s" % edge_tile)
	var narrow := Vector2i(2, 9)
	_check(warning_view._exit_direction(narrow, 1 << 1) == -1, "wave 1: space arrows along a straight edge")
	map.apply_tile_changes([{"x": 3, "y": 10, "tile": "+"}, {"x": 3, "y": 8, "tile": "#"}])
	_check(warning_view._exit_direction(narrow, 1 << 1) == 1, "wave 1: isolated crossing keeps its arrow")
	_check(warning_view._exit_direction(Vector2i(2, 10), 1 << 1) == -1, "wave 1: no arrow into a crate")
	# Uncovered power-up tiles on either side of the safe boundary remain walkable exits (P2).
	map.apply_tile_changes([{"x": 2, "y": 10, "tile": "b"}, {"x": 3, "y": 10, "tile": "s"}])
	_check(warning_view._exit_direction(Vector2i(2, 10), 1 << 1) == 1
		and warning_view._has_crossing(Vector2i(2, 10), 1),
		"wave 1: power-up tiles on boundary count as walkable shore exits")
	map.apply_tile_changes([{"x": 2, "y": 10, "tile": "."}, {"x": 3, "y": 10, "tile": "."}, {"x": 3, "y": 8, "tile": "."}])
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
	_check(view._match_status.text == "Outer tiles collapsing", "wave 1: moving to safety clears the personal warning")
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
	_check(view._match_status.text.is_empty(), "collapse: warning text clears when the wave ends")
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
	_check(warning_view.get_island_band() == prepared, "island: first warning reuses the prepared minimap textures")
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
	var corner_found := false
	var wave1_warning_tiles := 0
	for y in range(size.y):
		for x in range(size.x):
			if warning_view.is_tile_warning(Vector2i(x, y)):
				wave1_warning_tiles += 1
				var sides := warning_view._safe_sides(Vector2i(x, y))
				if sides in [3, 6, 12, 9]:
					corner_found = true
	_check(corner_found, "island: coastline corners have two adjacent chipped edges")
	_check(wave1_warning_tiles == 1236, "island: wave 1 warning matches server coastline band (got %d)" % wave1_warning_tiles)
	_check_island_tables(warning_view, size)
	var pocket := _snapshot("island-warn", 1101, 55050, {"currentInset": 0, "nextInset": 5})
	pocket.players[0].x = 50
	pocket.players[0].y = 6
	_check(view.apply_snapshot(pocket) and view._match_status.text.begins_with("Your tile"),
		"island: disconnected pockets trigger the personal warning")

	# A completed wave and a preview restart both reuse masks from the previous warning.
	_apply(view, "island-warn", 1200, 60000, null)
	_apply(view, "island-warn", 1400, 70000, {"currentInset": 5, "nextInset": 10})
	_check(warning_view.get_current_safe_mask().size() == size.x * size.y,
		"island: clearing wave 1 preserves the starting mask for wave 2")
	start.matchId = "island-restart"
	view.start_match(start, YOU)
	_apply(view, "island-restart", 1100, 55000, {"currentInset": 0, "nextInset": 5})
	_check(warning_view.is_tile_warning(Vector2i(50, 6)), "island: restarting restores wave 1")

	# Wave 6 folds disconnected pocket (54, 69) into Wave 6 warning.
	_apply(view, "island-restart", 2600, 130000, {"currentInset": 25, "nextInset": 30})
	_check(warning_view.is_tile_warning(Vector2i(54, 69)),
		"island: disconnected Wave 6 pocket (54, 69) folds into Wave 6 warning")

	# Legacy coastline rooms still use the original 99-tile arena.
	_apply(view, "island-restart", 3500, 175000, {"currentInset": 40, "nextInset": 45})
	var wave9_safe := 0
	for y in range(size.y):
		for x in range(size.x):
			if warning_view.is_tile_safe_after_wave(Vector2i(x, y)):
				wave9_safe += 1
	_check(wave9_safe == 99 and warning_view.is_tile_safe_after_wave(Vector2i(50, 50)),
		"island: wave 9 leaves the exact 99-tile central compass arena (got %d)" % wave9_safe)

	start.matchId = "octagon"
	start.symmetricFinal = true
	view.start_match(start, YOU)
	_apply(view, "octagon", 3500, 175000, {"currentInset": 40, "nextInset": 45})
	var final_mask := warning_view.get_next_safe_mask()
	var exact := true
	for y in range(size.y):
		for x in range(size.x):
			var dx := absf(x - 49.5)
			var dy := absf(y - 49.5)
			var inside := maxf(dx, dy) <= 7.5 and dx + dy <= 10.0
			if inside != (final_mask[y * size.x + x] == 1):
				exact = false
	var pillars := 0
	for y in range(42, 58):
		for x in range(42, 58):
			if final_mask[y * size.x + x] and map.tile_at(Vector2i(x, y)) == "#":
				pillars += 1
				_check(map.tile_at(Vector2i(99 - x, y)) == "#" and map.tile_at(Vector2i(x, 99 - y)) == "#",
					"island: final pillar at (%d, %d) has both reflections" % [x, y])
	_check(pillars == 12, "island: twelve pillars survive wave 9")
	_check(exact and final_mask.count(1) == 196, "island: wave 9 leaves the centered octagon")
	_check(warning_view.get_current_safe_mask().count(1) == 320, "island: wave 8 is unchanged")
	_check(map.apply_full_tiles(tiles) and warning_view.get_next_safe_mask() == final_mask,
		"island: resync keeps the negotiated final arena")

	# Collapse status banner must sit clear of the area-name label (AREA_TOP = 100, height ~50).
	var status_container: Control = view._match_status.get_parent()
	_check(status_container.offset_top >= view._map_overlay.AREA_TOP + 50.0,
		"layout: collapse status banner stays clear of area name label")
	view.free()


## The lookup tables and the ring scan give what the per-tile code they replace gives (#446).
func _check_island_tables(warning_view: CollapseWarningView, size: Vector2i) -> void:
	var variants := warning_view.get_crack_variants()
	var dist := warning_view.get_island_dist()
	var dist_sq := warning_view.get_island_dist_sq()
	var hashes := warning_view._tile_hash_table
	var same_variants := variants.size() == size.x * size.y
	var same_hashes := hashes.size() == size.x * size.y
	var same_dist := dist.size() == size.x * size.y
	for y in range(size.y):
		for x in range(size.x):
			var idx := y * size.x + x
			same_variants = same_variants and variants[idx] == CollapseWarningView.crack_variant_for(x, y)
			same_hashes = same_hashes and hashes[idx] == CollapseWarningView._tile_hash(x, y)
			same_dist = same_dist and dist[idx] == sqrt(float(dist_sq[idx]))
	_check(same_variants, "tables: crack variants match crack_variant_for() on every tile")
	_check(same_hashes, "tables: tile hashes match _tile_hash() on every tile")
	_check(same_dist, "tables: island distances are the square roots of the squared distances")

	var band := warning_view.get_island_band()
	var same_sides := band != null and band.safe_sides.size() == size.x * size.y
	for y in range(size.y):
		for x in range(size.x):
			var tile := Vector2i(x, y)
			if not warning_view.is_tile_warning(tile):
				continue
			var sides := 0
			for i in range(CollapseWarningView.DIRECTIONS.size()):
				if warning_view.is_tile_safe_after_wave(tile + CollapseWarningView.DIRECTIONS[i]):
					sides |= 1 << i
			same_sides = same_sides and band.safe_sides[y * size.x + x] == sides and warning_view._safe_sides(tile) == sides
	_check(same_sides, "tables: the band's safe sides match the neighbours that survive the wave")

	var same_distance := true
	var probes: Array[Vector2i] = [Vector2i(50, 50), Vector2i(-3, 50), Vector2i(50, 104), Vector2i(0, 0), Vector2i(99, 99)]
	for y in range(0, size.y, 7):
		for x in range(0, size.x, 7):
			probes.append(Vector2i(x, y))
	for tile in probes:
		var expected := _reference_band_distance(warning_view, tile)
		var got := warning_view.distance_to_warning_band(tile)
		if got != expected:
			same_distance = false
			printerr("distance_to_warning_band(%s): got %d, expected %d" % [tile, got, expected])
	_check(same_distance, "tables: the danger ring scan finds the same distance as testing every tile")


## The nearest Chebyshev distance to a warning tile, tile by tile, as distance_to_warning_band() measured it before #446.
func _reference_band_distance(warning_view: CollapseWarningView, tile: Vector2i) -> int:
	var max_radius := CollapseWarningView.AUDIO_SCAN_MAX_RADIUS
	for r in range(0, max_radius + 1):
		for y in range(tile.y - r, tile.y + r + 1):
			for x in range(tile.x - r, tile.x + r + 1):
				if maxi(absi(x - tile.x), absi(y - tile.y)) == r and warning_view.is_tile_warning(Vector2i(x, y)):
					return r
	return max_radius + 1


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


func _snapshot_at(match_id: String, tick: int, elapsed_ms: int, warning: Variant, pos: Vector2i) -> Dictionary:
	var snap := _snapshot(match_id, tick, elapsed_ms, warning)
	snap.players[0].x = pos.x
	snap.players[0].y = pos.y
	return snap


func _apply_at(view: Node2D, match_id: String, tick: int, elapsed_ms: int, warning: Variant, pos: Vector2i) -> void:
	_check(view.apply_snapshot(_snapshot_at(match_id, tick, elapsed_ms, warning, pos)), "snapshot %d applied" % tick)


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
