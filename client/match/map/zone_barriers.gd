extends Node2D
## Renders locked zone barriers (#388) as unmistakable glowing energy fences distinct from permanent biome stone
## pillars, flashes barriers about to unlock during their warning window, and exposes minimap + HUD status.

const BYTE_SOLID := 35  # '#'

const OUTER_FRAME := Color("0d2438")
const OUTER_CORE := Color(0.12, 0.85, 1.0, 0.72)
const OUTER_BEAM := Color("7af3ff")
const OUTER_SPARK := Color("e6ffff")

const CENTER_FRAME := Color("3b1626")
const CENTER_CORE := Color(1.0, 0.72, 0.18, 0.78)
const CENTER_BEAM := Color("ffde73")
const CENTER_SPARK := Color("ff6e96")

const MINIMAP_OUTER := Color("4aeaff")
const MINIMAP_CENTER := Color("ffbf36")
const WARN_FLASH_COLOR := Color("ffffff")
## Throttle idle/flash canvas redraws like CollapseWarningView (#446) to keep WebGL frame times flat.
const REDRAW_INTERVAL_SEC := 1.0 / 30.0

## Each entry: {group: String, tiles: PackedInt32Array, open_ms: int, warning_ms: int, is_center: bool, label: String, open_label: String}
var _entries: Array[Dictionary] = []
## Fast lookup: tile index -> 0 (not barrier), 1 (outer_barrier), 2 (center_barrier).
var _tile_kind := PackedByteArray()
## Fast lookup: tile index -> open_ms of the entry that owns it (0 if none).
var _tile_open_ms := PackedInt32Array()
var _map_size := Vector2i.ZERO
var _tile_size := Vector2i(96, 96)
var _origin := Vector2.ZERO
var _tile_bytes := PackedByteArray()
var _elapsed_ms := 0
var _anim_time := 0.0
var _since_redraw := 0.0
var _drawn_bounds := Rect2i()
var _active := false


func clear() -> void:
	_entries.clear()
	_tile_kind.clear()
	_tile_open_ms.clear()
	_tile_bytes.clear()
	_elapsed_ms = 0
	_anim_time = 0.0
	_since_redraw = 0.0
	_drawn_bounds = Rect2i()
	_active = false
	hide()
	set_process(false)
	queue_redraw()


func set_board(map_size: Vector2i, tile_size: Vector2i, origin: Vector2, tile_bytes: PackedByteArray) -> void:
	_map_size = map_size
	_tile_size = tile_size
	_origin = origin
	_tile_bytes = tile_bytes
	_sync_visibility()


func set_tile_bytes(tile_bytes: PackedByteArray) -> void:
	_tile_bytes = tile_bytes
	_sync_visibility()


func set_zones(zones: Variant) -> void:
	_entries.clear()
	_tile_kind.clear()
	_tile_open_ms.clear()
	if not (zones is Array) or zones.is_empty() or _map_size == Vector2i.ZERO:
		_active = false
		hide()
		set_process(false)
		queue_redraw()
		return

	var total := _map_size.x * _map_size.y
	_tile_kind.resize(total)
	_tile_open_ms.resize(total)

	# Collect distinct outer_barrier open times so multi-stage islands name Middle vs Inner cleanly.
	var outer_times: Array[int] = []
	for raw: Variant in zones:
		if not (raw is Dictionary):
			continue
		var group := str(raw.get("group", ""))
		var open_ms := int(raw.get("openMs", 0))
		if group != "center_barrier" and not outer_times.has(open_ms):
			outer_times.append(open_ms)
	outer_times.sort()

	for raw: Variant in zones:
		if not (raw is Dictionary):
			continue
		var raw_tiles: Variant = raw.get("tiles")
		if not (raw_tiles is Array) or raw_tiles.is_empty():
			continue
		var group := str(raw.get("group", "outer_barrier"))
		var is_center := group == "center_barrier"
		var open_ms := int(raw.get("openMs", 0))
		var warning_ms := maxi(1000, int(raw.get("warningMs", 5000)))
		var packed := PackedInt32Array()
		for t: Variant in raw_tiles:
			var idx := int(t)
			if idx >= 0 and idx < total:
				packed.append(idx)
				# Center barrier styling takes priority if a cell ever appears twice.
				if is_center or _tile_kind[idx] == 0:
					_tile_kind[idx] = 2 if is_center else 1
					_tile_open_ms[idx] = open_ms
		if packed.is_empty():
			continue
		var label := _warning_label(is_center, open_ms, outer_times)
		var open_label := _opened_label(is_center, open_ms, outer_times)
		_entries.append({
			"group": group,
			"tiles": packed,
			"open_ms": open_ms,
			"warning_ms": warning_ms,
			"is_center": is_center,
			"label": label,
			"open_label": open_label,
		})
	_sync_visibility()


func show_elapsed(elapsed_ms: int) -> void:
	if elapsed_ms >= 0:
		_elapsed_ms = elapsed_ms
	_sync_visibility()


## True while tile is an intact locked zone barrier (so map.gd skips drawing a biome stone pillar under it).
func is_locked_barrier_tile(tile: Vector2i) -> bool:
	if _entries.is_empty() or _map_size == Vector2i.ZERO:
		return false
	if tile.x < 0 or tile.y < 0 or tile.x >= _map_size.x or tile.y >= _map_size.y:
		return false
	var idx := tile.y * _map_size.x + tile.x
	if idx >= _tile_kind.size() or _tile_kind[idx] == 0:
		return false
	return _tile_bytes.size() == _tile_kind.size() and _tile_bytes[idx] == BYTE_SOLID


func has_active_barriers() -> bool:
	return _active


func has_active_warning(elapsed_ms: int = -1) -> bool:
	return _active and not get_active_warning(elapsed_ms).is_empty()


## Returns the most urgent active unlock warning at elapsed_ms, or {} when none is warning.
func get_active_warning(elapsed_ms: int = -1) -> Dictionary:
	var t := elapsed_ms if elapsed_ms >= 0 else _elapsed_ms
	var best: Dictionary = {}
	for entry in _entries:
		var open_ms: int = entry.open_ms
		var warn_ms: int = entry.warning_ms
		if t >= open_ms - warn_ms and t < open_ms:
			if best.is_empty() or open_ms < int(best.open_ms) or (open_ms == int(best.open_ms) and entry.is_center):
				best = {
					"group": entry.group,
					"is_center": entry.is_center,
					"open_ms": open_ms,
					"warning_ms": warn_ms,
					"remaining_ms": open_ms - t,
					"label": entry.label,
					"open_label": entry.open_label,
				}
	return best


## Returns the label for any barrier that just opened within [open_ms, open_ms + hold_ms), or {}.
func get_recent_unlock(elapsed_ms: int = -1, hold_ms: int = 2000) -> Dictionary:
	var t := elapsed_ms if elapsed_ms >= 0 else _elapsed_ms
	var best: Dictionary = {}
	for entry in _entries:
		var open_ms: int = entry.open_ms
		if t >= open_ms and t < open_ms + hold_ms:
			if best.is_empty() or open_ms > int(best.open_ms) or (open_ms == int(best.open_ms) and entry.is_center):
				best = {
					"group": entry.group,
					"is_center": entry.is_center,
					"open_ms": open_ms,
					"open_label": entry.open_label,
				}
	return best


func _process(delta: float) -> void:
	if not _active:
		set_process(false)
		return
	_anim_time += delta
	_since_redraw += delta
	if _since_redraw >= REDRAW_INTERVAL_SEC or not _drawn_bounds.encloses(_visible_tile_bounds(0)):
		_since_redraw = fmod(_since_redraw, REDRAW_INTERVAL_SEC)
		queue_redraw()


func _sync_visibility() -> void:
	var any_intact := false
	if not _entries.is_empty() and _tile_bytes.size() == _tile_kind.size():
		for entry in _entries:
			var tiles: PackedInt32Array = entry.tiles
			for idx in tiles:
				if _tile_bytes[idx] == BYTE_SOLID:
					any_intact = true
					break
			if any_intact:
				break
	_active = any_intact
	visible = _active
	set_process(_active)
	if _active:
		queue_redraw()


func _draw() -> void:
	if not _active or _map_size == Vector2i.ZERO or _tile_bytes.size() != _tile_kind.size():
		return
	var bounds := _visible_tile_bounds(1)
	_drawn_bounds = bounds
	var ts := Vector2(_tile_size)
	var px := ts.x / 16.0
	var py := ts.y / 16.0
	var idle_pulse := 0.5 + 0.5 * sin(_anim_time * 3.2)

	for entry in _entries:
		var is_center: bool = entry.is_center
		var open_ms: int = entry.open_ms
		var warn_ms: int = entry.warning_ms
		var warning := _elapsed_ms >= open_ms - warn_ms and _elapsed_ms < open_ms
		var warn_progress := clampf(float(_elapsed_ms - (open_ms - warn_ms)) / float(warn_ms), 0.0, 1.0) if warning else 0.0
		var flash := 0.5 + 0.5 * sin(_anim_time * lerpf(16.0, 38.0, warn_progress)) if warning else 0.0

		var frame_col := CENTER_FRAME if is_center else OUTER_FRAME
		var core_col := CENTER_CORE if is_center else OUTER_CORE
		var beam_col := CENTER_BEAM if is_center else OUTER_BEAM
		var spark_col := CENTER_SPARK if is_center else OUTER_SPARK
		if warning:
			core_col = core_col.lerp(Color(1.0, 1.0, 1.0, 0.92), flash * (0.45 + 0.45 * warn_progress))
			beam_col = beam_col.lerp(WARN_FLASH_COLOR, flash * 0.85)
			spark_col = WARN_FLASH_COLOR

		var tiles: PackedInt32Array = entry.tiles
		for idx in tiles:
			if _tile_bytes[idx] != BYTE_SOLID:
				continue
			@warning_ignore("integer_division")
			var tx := idx % _map_size.x
			@warning_ignore("integer_division")
			var ty := idx / _map_size.x
			if tx < bounds.position.x or tx >= bounds.end.x or ty < bounds.position.y or ty >= bounds.end.y:
				continue
			var pos := _origin + Vector2(tx, ty) * ts

			# Subtle outer energy halo (stronger when warning).
			var glow_alpha := (0.28 + 0.34 * flash) if warning else (0.14 + 0.08 * idle_pulse)
			var glow_pad := px * (2.5 if warning else 1.5)
			draw_rect(
				Rect2(pos - Vector2(glow_pad, glow_pad), ts + Vector2(glow_pad * 2.0, glow_pad * 2.0)),
				Color(beam_col.r, beam_col.g, beam_col.b, glow_alpha)
			)

			# Outer metallic frame + glowing holographic energy core.
			draw_rect(Rect2(pos, ts), frame_col)
			draw_rect(Rect2(pos + Vector2(px, py), ts - Vector2(px * 2.0, py * 2.0)), core_col)

			# Inner energy lattice & corner emitter posts so it never looks like a stone block.
			var post := Vector2(px * 3.0, py * 3.0)
			draw_rect(Rect2(pos + Vector2(px, py), post), frame_col)
			draw_rect(Rect2(pos + Vector2(ts.x - px * 4.0, py), post), frame_col)
			draw_rect(Rect2(pos + Vector2(px, ts.y - py * 4.0), post), frame_col)
			draw_rect(Rect2(pos + Vector2(ts.x - px * 4.0, ts.y - py * 4.0), post), frame_col)

			# Bright emitter LED dots on corners.
			var dot := Vector2(px * 1.5, py * 1.5)
			draw_rect(Rect2(pos + Vector2(px * 1.75, py * 1.75), dot), spark_col)
			draw_rect(Rect2(pos + Vector2(ts.x - px * 3.25, py * 1.75), dot), spark_col)
			draw_rect(Rect2(pos + Vector2(px * 1.75, ts.y - py * 3.25), dot), spark_col)
			draw_rect(Rect2(pos + Vector2(ts.x - px * 3.25, ts.y - py * 3.25), dot), spark_col)

			# Center laser rail / X-lock emblem + connected horizontal/vertical beams between neighboring barrier cells.
			var has_left := tx > 0 and _is_same_barrier(idx - 1, is_center)
			var has_right := tx + 1 < _map_size.x and _is_same_barrier(idx + 1, is_center)
			var has_up := ty > 0 and _is_same_barrier(idx - _map_size.x, is_center)
			var has_down := ty + 1 < _map_size.y and _is_same_barrier(idx + _map_size.x, is_center)
			var beam_thick := py * (2.6 if warning else 2.0)
			var cy := pos.y + (ts.y - beam_thick) * 0.5
			var cx := pos.x + (ts.x - beam_thick) * 0.5
			if has_left or has_right or (not has_up and not has_down):
				var x0 := pos.x if has_left else pos.x + px * 3.0
				var x1 := pos.x + ts.x if has_right else pos.x + ts.x - px * 3.0
				draw_rect(Rect2(x0, cy, x1 - x0, beam_thick), beam_col)
			if has_up or has_down:
				var y0 := pos.y if has_up else pos.y + py * 3.0
				var y1 := pos.y + ts.y if has_down else pos.y + ts.y - py * 3.0
				draw_rect(Rect2(cx, y0, beam_thick, y1 - y0), beam_col)

			# Bright center energy core diamond.
			var core_w := px * (4.0 if is_center else 3.0)
			draw_rect(Rect2(pos + (ts - Vector2(core_w, core_w)) * 0.5, Vector2(core_w, core_w)), spark_col)


## Draws locked zone barriers onto the minimap control so players see sector & center borders at a glance.
func draw_minimap(control: Control, corner: Vector2, cell_size: float) -> void:
	if not _active or _map_size == Vector2i.ZERO or _tile_bytes.size() != _tile_kind.size():
		return
	var draw_size := maxf(cell_size * 1.15, 2.0)
	for entry in _entries:
		var is_center: bool = entry.is_center
		var open_ms: int = entry.open_ms
		var warn_ms: int = entry.warning_ms
		var warning := _elapsed_ms >= open_ms - warn_ms and _elapsed_ms < open_ms
		var col := MINIMAP_CENTER if is_center else MINIMAP_OUTER
		if warning:
			var flash := 0.5 + 0.5 * sin(_anim_time * 22.0)
			col = col.lerp(WARN_FLASH_COLOR, flash * 0.9)
		var tiles: PackedInt32Array = entry.tiles
		for idx in tiles:
			if _tile_bytes[idx] != BYTE_SOLID:
				continue
			@warning_ignore("integer_division")
			var tx := idx % _map_size.x
			@warning_ignore("integer_division")
			var ty := idx / _map_size.x
			control.draw_rect(Rect2(corner + Vector2(tx, ty) * cell_size, Vector2(draw_size, draw_size)), col)


func _is_same_barrier(idx: int, is_center: bool) -> bool:
	if idx < 0 or idx >= _tile_kind.size() or _tile_bytes[idx] != BYTE_SOLID:
		return false
	return _tile_kind[idx] == (2 if is_center else 1)


func _visible_tile_bounds(pad: int = 1) -> Rect2i:
	var viewport := get_viewport()
	if viewport == null:
		return Rect2i(Vector2i.ZERO, _map_size)
	var inv := get_global_transform_with_canvas().affine_inverse()
	var vp_size := viewport.get_visible_rect().size
	var top_left := inv * Vector2.ZERO
	var bottom_right := inv * vp_size
	var ts := Vector2(_tile_size)
	var x0 := clampi(floori((top_left.x - _origin.x) / ts.x) - pad, 0, _map_size.x)
	var y0 := clampi(floori((top_left.y - _origin.y) / ts.y) - pad, 0, _map_size.y)
	var x1 := clampi(ceili((bottom_right.x - _origin.x) / ts.x) + pad, 0, _map_size.x)
	var y1 := clampi(ceili((bottom_right.y - _origin.y) / ts.y) + pad, 0, _map_size.y)
	return Rect2i(x0, y0, maxi(0, x1 - x0), maxi(0, y1 - y0))


static func _warning_label(is_center: bool, open_ms: int, outer_times: Array[int]) -> String:
	if is_center:
		return "CENTER ARENA OPENING"
	if outer_times.size() >= 2:
		return "MIDDLE RING OPENING" if open_ms == outer_times[0] else "INNER RING & 3 REGIONS OPENING"
	return "OUTER ZONES OPENING"


static func _opened_label(is_center: bool, open_ms: int, outer_times: Array[int]) -> String:
	if is_center:
		return "CENTER ARENA OPEN!"
	if outer_times.size() >= 2:
		return "MIDDLE RING OPEN!" if open_ms == outer_times[0] else "INNER RING & 3 REGIONS OPEN!"
	return "OUTER ZONES OPEN!"
