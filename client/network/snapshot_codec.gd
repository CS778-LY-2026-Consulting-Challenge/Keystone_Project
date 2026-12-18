extends RefCounted

const VERSION := 1
const COLLAPSE_VERSION := 2
const RANKED_VERSION := 3
const STANDINGS_VERSION := 4
## Version 5 (#145) adds power-up tiles to the map and each player's power-ups at the end.
const POWER_UPS_VERSION := 5
const POWER_UP_BYTES := 5
## Version 6 (#144) adds the healing tile cooldowns after the power-ups.
const HEAL_VERSION := 6
const HEAL_ENTRY_BYTES := 6
## Version 7 (#322) adds Mischief Skull tiles ('c') and active player curses after healing cooldowns.
const CURSES_VERSION := 7
const CURSE_ENTRY_BYTES := 4
const CURSE_TYPES := ["", "reverse", "slow", "no_bomb", "auto_bomb"]
## Version 8 (#360) carries free-movement positions in 1/240-tile units plus moving/pushing flags in the 6 player bytes.
const FREE_MOVE_VERSION := 8
const UNITS_PER_TILE := 240
const HALF_TILE := 120
## Free-movement player flags: bits 0-1 facing, bit 2 moving, bit 3 pushing, bits 4-7 reserved.
const FREE_MOVE_FACING_MASK := 0x03
const FREE_MOVE_MOVING := 0x04
const FREE_MOVE_PUSHING := 0x08
const FREE_MOVE_ALLOWED_FLAGS := 0x0f
const MATCH_STATE_BYTES := 11
const HEADER_BYTES := 14
const PLAYER_BYTES := 6
const MAP_HEADER_BYTES := 9
const ENTITY_COUNT_BYTES := 6
const FACINGS := ["up", "down", "left", "right"]
const TILE_TYPES := {46: ".", 35: "#", 43: "+", 126: "~"}
## Power-up tiles (#145, #318, #319, #320, #322): extra bomb, longer blast, speed, kick, shield, heal,
## the rare remote, pierce, throw glove and bomb pass, fast fuse, plus Mischief Skull in v7.
const LEGACY_POWER_UP_TILES := "brskphdxtwf"
const POWER_UP_TILES := "brskphdxtwfc"
## Valid power-up flag bits: kick (0), shield (1), remote (2), pierce (3), bombPass (4), throwGlove (5), fastFuse (6).
const ALLOWED_POWER_UP_FLAGS := 0x7f
const RESULT_REASONS := ["", "last_squad", "all_eliminated", "time_limit"]
## Version 9 (#366) carries only what is near the client's focal player. See shared/binary-snapshots.md.
const AOI_VERSION := 9
## The version 7 header plus a flags byte. The alive mask, one bit per roster slot, follows it.
const AOI_HEADER_BYTES := 15
const AOI_BOMB_BYTES := 13
const AOI_STATE_BYTES := 4
const KNOCKOUT_BYTES := 9
## Flags bit 0: the frame lists everything near the focal player, so the client drops what it kept.
const AOI_FULL_ENTITY_STATE := 1
const AOI_HAS_RESULT := 2
## Flags bit 2 (#360): player records use the version 8 free-movement layout instead of whole tiles.
const AOI_FREE_MOVE := 4
## Header flag of a version 9 frame: it ends with the class skills section (#430), for a client that sent skills=1.
const AOI_SKILLS := 8
## Class skills entry: slot u8, state u8 (bit 0x80 a squadmate shield from Mushy), readyInMs u16, stateMs u16, two
## more bytes (the host's slot when riding, the bomb count when holding, the landing tile offset when flying).
const SKILL_ENTRY_BYTES := 8
const SKILL_SHIELD := 0x80
const SKILL_STATES: Array[String] = ["", "armed", "flying", "hidden", "riding", "holding"]
## Maps of up to this many cells use a u16 tile count and 3-byte delta entries in version 9.
const AOI_SMALL_MAP_CELLS := 0xffff
## Bomb rangeAndFlags: bits 0 to 5 are the blast range, bit 6 is pierce and bit 7 is reserved.
const AOI_RANGE_MASK := 0x3f
const AOI_PIERCE := 0x40


## Decodes one binary snapshot. tick_rate_hz turns version 9's invulnerability times into invulnerableUntilMs.
static func decode(packet: PackedByteArray, roster: Array[Dictionary], map_size: Vector2i, tick_rate_hz := 20) -> Dictionary:
	if map_size.x <= 0 or map_size.y <= 0 or roster.is_empty() or packet.is_empty():
		return {}
	var version := packet[0]
	if version == AOI_VERSION:
		return _decode_aoi(packet, roster, map_size, tick_rate_hz)
	if packet.size() < HEADER_BYTES + MAP_HEADER_BYTES + ENTITY_COUNT_BYTES:
		return {}
	if version not in [VERSION, COLLAPSE_VERSION, RANKED_VERSION, STANDINGS_VERSION, POWER_UPS_VERSION, HEAL_VERSION, CURSES_VERSION, FREE_MOVE_VERSION]:
		return {}
	var collapse := version >= COLLAPSE_VERSION
	var ranked := version >= RANKED_VERSION
	var has_standings := version >= STANDINGS_VERSION
	# Version 7 ends with active curses: 4-byte entries, then a trailing u8 count.
	var has_curses := version >= CURSES_VERSION
	var curse_count := packet[packet.size() - 1] if has_curses else 0
	var curses_start := packet.size() - (1 + curse_count * CURSE_ENTRY_BYTES if has_curses else 0)
	if curses_start < HEADER_BYTES + MAP_HEADER_BYTES + ENTITY_COUNT_BYTES:
		return {}
	# Before them, version 6 and later end with the healing tile cooldowns: entries, then a trailing u16 count.
	var has_heal := version >= HEAL_VERSION
	var heal_count := packet.decode_u16(curses_start - 2) if has_heal else 0
	var heal_start := curses_start - (2 + heal_count * HEAL_ENTRY_BYTES if has_heal else 0)
	if heal_start < HEADER_BYTES + MAP_HEADER_BYTES + ENTITY_COUNT_BYTES:
		return {}
	# Before them, version 5 and later end with the power-ups: entries, then a trailing u8 count.
	var has_power_ups := version >= POWER_UPS_VERSION
	var power_up_count := packet[heal_start - 1] if has_power_ups else 0
	var power_ups_start := heal_start - (power_up_count * POWER_UP_BYTES + 1 if has_power_ups else 0)
	if power_ups_start < 1:
		return {}
	var standing_count := packet[power_ups_start - 1] if has_standings else 0
	var combat_end := power_ups_start - (
		MATCH_STATE_BYTES + 2 + standing_count * 2 if has_standings
		else (MATCH_STATE_BYTES + 1 if ranked else (MATCH_STATE_BYTES if collapse else 0))
	)
	if combat_end < HEADER_BYTES + MAP_HEADER_BYTES + ENTITY_COUNT_BYTES:
		return {}
	var player_count := packet[13]
	var map_offset := HEADER_BYTES + player_count * PLAYER_BYTES
	var data_offset := map_offset + MAP_HEADER_BYTES
	if player_count > roster.size() or data_offset + ENTITY_COUNT_BYTES > combat_end:
		return {}
	var tick := packet.decode_u32(1)
	var ack_seq := packet.decode_u64(5)
	if ack_seq < 0 or ack_seq > 9007199254740991:
		return {}
	var mode := packet[map_offset]
	var base_tick := packet.decode_u32(map_offset + 1)
	var tile_count := packet.decode_u32(map_offset + 5)
	var cells := map_size.x * map_size.y
	if mode > 1 or base_tick > tick or tile_count > cells:
		return {}
	var entity_offset := data_offset + tile_count * (1 if mode == 1 else 5)
	if entity_offset + ENTITY_COUNT_BYTES > combat_end:
		return {}

	var players: Array[Dictionary] = []
	var players_by_slot := {}
	var free_move := version == FREE_MOVE_VERSION
	for i in range(player_count):
		var offset := HEADER_BYTES + i * PLAYER_BYTES
		var player := _decode_player_record(packet, offset, roster, map_size, players_by_slot, free_move, 3)
		if player.is_empty():
			return {}
		players.append(player)
		players_by_slot[packet[offset]] = player

	var bombs := _read_blasts(packet, entity_offset, combat_end, map_size, true)
	if bombs.is_empty():
		return {}
	var explosions := _read_blasts(packet, bombs.offset, combat_end, map_size, false)
	if explosions.is_empty() or not _read_player_states(packet, explosions.offset, tick, roster, players_by_slot, combat_end, collapse):
		return {}
	var snapshot := {
		"type": "snapshot", "tick": tick, "ackSeq": ack_seq, "players": players,
		"bombs": bombs.entries, "explosions": explosions.entries, "mapBaseTick": base_tick,
	}
	var allowed_tiles := ".#+" + ("~" if collapse else "")
	if has_power_ups:
		allowed_tiles += POWER_UP_TILES if has_curses else LEGACY_POWER_UP_TILES
	if mode == 1 and (tile_count != cells or base_tick != tick):
		return {}
	if not _read_tiles(packet, data_offset, tile_count, mode == 1, 5, cells, allowed_tiles, snapshot):
		return {}
	if collapse and not _read_match_state(packet, combat_end, map_size, roster, snapshot, ranked, has_standings, standing_count):
		return {}
	if has_power_ups and not _read_power_ups(packet, power_ups_start, power_up_count, players_by_slot):
		return {}
	if has_heal and not _read_heal_cooldowns(packet, heal_start, heal_count, map_size, snapshot):
		return {}
	if has_curses and not _read_curses(packet, curses_start, curse_count, players_by_slot):
		return {}
	return snapshot


## Version 9 (#366): the header has a flags byte and the alive mask, the players, bombs, explosions, combat states,
## power-ups, healing tiles and curses are only those near the focal player, bombs carry their blast range and pierce
## flag instead of their cells, and explosions come once, with their cells relative to the origin. The rest is as
## in version 7. Adds "aoi": true, "fullEntityState", "aliveIds" (every living player's ID) and "aliveCount".
static func _decode_aoi(packet: PackedByteArray, roster: Array[Dictionary], map_size: Vector2i, tick_rate_hz: int) -> Dictionary:
	var cells := map_size.x * map_size.y
	var wide := cells > AOI_SMALL_MAP_CELLS
	var mask_bytes := ceili(roster.size() / 8.0)
	var header_bytes := AOI_HEADER_BYTES + mask_bytes
	var map_header_bytes := 9 if wide else 7
	var minimum := header_bytes + map_header_bytes + ENTITY_COUNT_BYTES
	if packet.size() < minimum + MATCH_STATE_BYTES + 2 + 1 + 2 + 1:
		return {}
	# As in version 7, the sections after the combat states are read from the end. Class skills come last (#430).
	var has_skills := packet[13] & AOI_SKILLS != 0
	var skill_count := packet[packet.size() - 1] if has_skills else 0
	var skills_start := packet.size() - (1 + skill_count * SKILL_ENTRY_BYTES if has_skills else 0)
	if skills_start < minimum + 3:
		return {}
	var curse_count := packet[skills_start - 1]
	var curses_start := skills_start - 1 - curse_count * CURSE_ENTRY_BYTES
	if curses_start < minimum + 2:
		return {}
	var heal_count := packet.decode_u16(curses_start - 2)
	var heal_start := curses_start - 2 - heal_count * HEAL_ENTRY_BYTES
	if heal_start < minimum + 1:
		return {}
	var power_up_count := packet[heal_start - 1]
	var power_ups_start := heal_start - 1 - power_up_count * POWER_UP_BYTES
	if power_ups_start < minimum + 1:
		return {}
	var standing_count := packet[power_ups_start - 1]
	var combat_end := power_ups_start - (MATCH_STATE_BYTES + 2 + standing_count * 2)
	if combat_end < minimum:
		return {}
	var flags := packet[13]
	var player_count := packet[14]
	var tick := packet.decode_u32(1)
	var ack_seq := packet.decode_u64(5)
	if flags & ~(AOI_FULL_ENTITY_STATE | AOI_HAS_RESULT | AOI_FREE_MOVE | AOI_SKILLS) != 0 or player_count == 0 \
			or player_count > roster.size() or ack_seq < 0 or ack_seq > 9007199254740991:
		return {}
	var free_move := flags & AOI_FREE_MOVE != 0
	var alive_ids: Array[int] = []
	var alive_slots := {}
	for slot in range(mask_bytes * 8):
		if packet[AOI_HEADER_BYTES + (slot >> 3)] & (1 << (slot & 7)) == 0:
			continue
		if slot >= roster.size():
			return {}
		alive_ids.append(int(roster[slot].playerId))
		alive_slots[slot] = true
	var map_offset := header_bytes + player_count * PLAYER_BYTES
	var data_offset := map_offset + map_header_bytes
	if data_offset + ENTITY_COUNT_BYTES > combat_end:
		return {}
	var mode := packet[map_offset]
	var base_tick := packet.decode_u32(map_offset + 1)
	var tile_count := packet.decode_u32(map_offset + 5) if wide else packet.decode_u16(map_offset + 5)
	if mode > 1 or base_tick > tick or tile_count > cells or (mode == 1 and (tile_count != cells or base_tick != tick)):
		return {}
	var delta_bytes := 5 if wide else 3
	var entity_offset := data_offset + tile_count * (1 if mode == 1 else delta_bytes)
	if entity_offset + ENTITY_COUNT_BYTES > combat_end:
		return {}

	var players: Array[Dictionary] = []
	var players_by_slot := {}
	for i in range(player_count):
		var offset := header_bytes + i * PLAYER_BYTES
		var slot := packet[offset]
		# The alive mask gives the hearts: 3, or 0 for the knocked out. Combat states change them.
		var player := _decode_player_record(
				packet, offset, roster, map_size, players_by_slot, free_move, 3 if alive_slots.has(slot) else 0)
		if player.is_empty():
			return {}
		players.append(player)
		players_by_slot[slot] = player

	var elapsed_ms := floori(tick * 1000.0 / maxi(1, tick_rate_hz))
	var bombs := _read_aoi_bombs(packet, entity_offset, combat_end, map_size)
	if bombs.is_empty():
		return {}
	var explosions := _read_aoi_explosions(packet, bombs.offset, combat_end, map_size)
	if explosions.is_empty() or not _read_aoi_player_states(
			packet, explosions.offset, tick, elapsed_ms, roster, players_by_slot, alive_slots, combat_end):
		return {}
	var snapshot := {
		"type": "snapshot", "tick": tick, "ackSeq": ack_seq, "players": players,
		"bombs": bombs.entries, "explosions": explosions.entries, "mapBaseTick": base_tick,
		"aoi": true, "fullEntityState": flags & AOI_FULL_ENTITY_STATE != 0,
		"aliveIds": alive_ids, "aliveCount": alive_ids.size(),
		"aliveMask": packet.slice(AOI_HEADER_BYTES, header_bytes),
	}
	if not _read_tiles(packet, data_offset, tile_count, mode == 1, delta_bytes, cells, ".#+~" + POWER_UP_TILES, snapshot):
		return {}
	if not _read_match_state(packet, combat_end, map_size, roster, snapshot, true, true, standing_count):
		return {}
	if (flags & AOI_HAS_RESULT != 0) != snapshot.has("result"):
		return {}
	if not _read_power_ups(packet, power_ups_start, power_up_count, players_by_slot):
		return {}
	if not _read_heal_cooldowns(packet, heal_start, heal_count, map_size, snapshot):
		return {}
	if not _read_curses(packet, curses_start, curse_count, players_by_slot):
		return {}
	if has_skills and not _read_skills(packet, skills_start, skill_count, players_by_slot, roster):
		return {}
	return snapshot


## Version 9 leaves out what the client already has (#366). kept holds it between frames: start each match with {}.
## This fills it back into a decoded version 9 snapshot, the same way as keepAoiEntities in shared/snapshot-reader.js:
## - knocked-out players who are not ghosts stay where they fell, so they are kept;
## - squadmates, living or ghosts, are kept between their 4 Hz updates while the alive mask lists them or they are ghosts;
## - every other player is there only while the frame carries them;
## - each knockout record arrives until acknowledged, and is kept for the frames that carry the player without it;
## - explosions arrive once and are kept, counting down, until their time runs out.
## A frame with fullEntityState replaces what was kept. squad_id is the local player's squad and ghost_states the
## snapshot's ghostStates. Needs the snapshot's elapsedMs. Does nothing to other versions.
static func keep_aoi_entities(kept: Dictionary, snapshot: Dictionary, squad_id: int, ghost_states: Dictionary) -> void:
	if snapshot.get("aoi") != true:
		return
	var now_ms := int(snapshot.elapsedMs)
	if snapshot.fullEntityState or not kept.has("players"):
		kept["players"] = {}
		kept["knockouts"] = {}
		kept["explosions"] = {}
	var kept_players: Dictionary = kept.players
	var kept_knockouts: Dictionary = kept.knockouts
	var kept_explosions: Dictionary = kept.explosions
	var alive := {}
	for player_id: int in snapshot.aliveIds:
		alive[player_id] = true
	var players: Array[Dictionary] = snapshot.players
	var present := {}
	for player: Dictionary in players:
		var player_id := int(player.playerId)
		if player.has("knockout"):
			kept_knockouts[player_id] = player.knockout
		elif int(player.hp) == 0 and kept_knockouts.has(player_id):
			player["knockout"] = kept_knockouts[player_id]
		present[player_id] = true
		kept_players[player_id] = {"player": player, "at": now_ms}
	for player_id: int in kept_players.keys():
		if present.has(player_id):
			continue
		var record: Dictionary = kept_players[player_id].player
		var ghost_state: Variant = ghost_states.get(player_id, {})
		var is_ghost: bool = ghost_state is Dictionary and ghost_state.get("mode") == "ghost"
		var squadmate := int(record.squadId) == squad_id
		var keep := (squadmate and alive.has(player_id)) if int(record.hp) > 0 else (squadmate or not is_ghost)
		if not keep:
			kept_players.erase(player_id)
			continue
		if record.has("skill"):
			# A skill only shows on players in the frame (#430): a kept one would be out of date.
			record = record.duplicate()
			record.erase("skill")
		var curse: Variant = record.get("curse")
		if curse is Dictionary:
			# A kept curse keeps counting down.
			record = record.duplicate()
			var remaining_ms := int(curse.remainingMs) - (now_ms - int(kept_players[player_id].at))
			if remaining_ms > 0:
				record["curse"] = {"type": curse.type, "remainingMs": remaining_ms}
			else:
				record.erase("curse")
		players.append(record)
	for explosion: Dictionary in snapshot.explosions:
		kept_explosions[int(explosion.explosionId)] = {"explosion": explosion, "endsAtMs": now_ms + int(explosion.remainingMs)}
	var explosions: Array[Dictionary] = []
	for explosion_id: int in kept_explosions.keys():
		var entry: Dictionary = kept_explosions[explosion_id]
		var remaining_ms := int(entry.endsAtMs) - now_ms
		if remaining_ms <= 0:
			kept_explosions.erase(explosion_id)
			continue
		var explosion: Dictionary = entry.explosion.duplicate()
		explosion["remainingMs"] = remaining_ms
		explosions.append(explosion)
	snapshot["explosions"] = explosions
	snapshot["knockedOutPlayers"] = players.filter(func(player: Dictionary) -> bool: return player.hp == 0)


## Centre tile of a free-movement position in 1/240-tile units: floor((units + 120) / 240).
static func tile_of(units: int) -> int:
	var shifted := units + HALF_TILE
	return shifted / UNITS_PER_TILE if shifted >= 0 else -((-shifted + UNITS_PER_TILE - 1) / UNITS_PER_TILE)


## Decodes one 6-byte player record. In free movement (version 8 or version 9 with AOI_FREE_MOVE),
## x/y hold px/py in 1/240-tile units and the trailing byte packs facing, moving and pushing.
static func _decode_player_record(
		packet: PackedByteArray, offset: int, roster: Array[Dictionary], map_size: Vector2i,
		players_by_slot: Dictionary, free_move: bool, initial_hp: int
) -> Dictionary:
	var slot := packet[offset]
	if slot >= roster.size() or players_by_slot.has(slot):
		return {}
	var raw_x := packet.decode_u16(offset + 1)
	var raw_y := packet.decode_u16(offset + 3)
	var raw_flags := packet[offset + 5]
	if free_move:
		var max_px := (map_size.x - 1) * UNITS_PER_TILE
		var max_py := (map_size.y - 1) * UNITS_PER_TILE
		if (raw_flags & ~FREE_MOVE_ALLOWED_FLAGS) != 0 or raw_x > max_px or raw_y > max_py:
			return {}
		return {
			"playerId": roster[slot].playerId,
			"squadId": roster[slot].squadId,
			"x": tile_of(raw_x),
			"y": tile_of(raw_y),
			"px": raw_x,
			"py": raw_y,
			"facing": FACINGS[raw_flags & FREE_MOVE_FACING_MASK],
			"moving": (raw_flags & FREE_MOVE_MOVING) != 0,
			"pushing": (raw_flags & FREE_MOVE_PUSHING) != 0,
			"hp": initial_hp,
			"invulnerableUntilMs": 0,
		}
	if raw_x >= map_size.x or raw_y >= map_size.y or raw_flags >= FACINGS.size():
		return {}
	return {
		"playerId": roster[slot].playerId,
		"squadId": roster[slot].squadId,
		"x": raw_x,
		"y": raw_y,
		"facing": FACINGS[raw_flags],
		"hp": initial_hp,
		"invulnerableUntilMs": 0,
	}


## Sets fullTiles (a full map) or tileChanges (index -> tile) on the snapshot. Delta entries are entry_bytes long: a
## u32 index (5 bytes) or a u16 index (3 bytes, version 9 on small maps), then the tile. allowed lists the valid tiles.
static func _read_tiles(
		packet: PackedByteArray, offset: int, count: int, full: bool, entry_bytes: int, cells: int, allowed: String,
		snapshot: Dictionary
) -> bool:
	if full:
		var tiles := packet.slice(offset, offset + count).get_string_from_ascii()
		var known := 0
		for ch in allowed:
			known += tiles.count(ch)
		if known != cells:
			return false
		snapshot["fullTiles"] = tiles
		return true
	var changes := {}
	for i in range(count):
		var at := offset + i * entry_bytes
		var index := packet.decode_u16(at) if entry_bytes == 3 else packet.decode_u32(at)
		var tile := packet[at + entry_bytes - 1]
		if tile == 0 or not allowed.contains(char(tile)) or index >= cells or changes.has(index):
			return false
		changes[index] = char(tile)
	snapshot["tileChanges"] = changes
	return true


## Sets healCooldowns: the resting healing tiles (#144). Ready tiles are left out.
static func _read_heal_cooldowns(
		packet: PackedByteArray, offset: int, count: int, map_size: Vector2i, snapshot: Dictionary
) -> bool:
	var cooldowns: Array[Dictionary] = []
	for i in range(count):
		var at := offset + i * HEAL_ENTRY_BYTES
		var x := packet.decode_u16(at)
		var y := packet.decode_u16(at + 2)
		var remaining := packet.decode_u16(at + 4)
		if x >= map_size.x or y >= map_size.y or remaining == 0:
			return false
		cooldowns.append({"x": x, "y": y, "remainingMs": remaining})
	snapshot["healCooldowns"] = cooldowns
	return true


## Version 9 bombs: {bombId, x, y, fuseRemainingMs, fuseDurationMs, blastRange, pierce}. The client works out the cells.
static func _read_aoi_bombs(packet: PackedByteArray, offset: int, end: int, map_size: Vector2i) -> Dictionary:
	if offset + 2 > end:
		return {}
	var count := packet.decode_u16(offset)
	offset += 2
	if offset + count * AOI_BOMB_BYTES > end:
		return {}
	var entries: Array[Dictionary] = []
	for i in range(count):
		var id := packet.decode_u32(offset)
		var x := packet.decode_u16(offset + 4)
		var y := packet.decode_u16(offset + 6)
		var remaining := packet.decode_u16(offset + 8)
		var duration := packet.decode_u16(offset + 10)
		var range_and_flags := packet[offset + 12]
		offset += AOI_BOMB_BYTES
		if id == 0 or x >= map_size.x or y >= map_size.y or remaining == 0 or remaining > duration \
				or range_and_flags & ~(AOI_RANGE_MASK | AOI_PIERCE) != 0:
			return {}
		entries.append({"bombId": id, "x": x, "y": y, "fuseRemainingMs": remaining, "fuseDurationMs": duration,
			"blastRange": range_and_flags & AOI_RANGE_MASK, "pierce": range_and_flags & AOI_PIERCE != 0})
	return {"offset": offset, "entries": entries}


## Version 9 explosions, with each cell as a signed byte offset from the origin on each axis.
static func _read_aoi_explosions(packet: PackedByteArray, offset: int, end: int, map_size: Vector2i) -> Dictionary:
	if offset + 2 > end:
		return {}
	var count := packet.decode_u16(offset)
	offset += 2
	var entries: Array[Dictionary] = []
	for i in range(count):
		if offset + 13 > end:
			return {}
		var id := packet.decode_u32(offset)
		var x := packet.decode_u16(offset + 4)
		var y := packet.decode_u16(offset + 6)
		var remaining := packet.decode_u16(offset + 8)
		var duration := packet.decode_u16(offset + 10)
		var cell_count := packet[offset + 12]
		offset += 13
		if id == 0 or x >= map_size.x or y >= map_size.y or remaining == 0 or remaining > duration or cell_count == 0 \
				or offset + cell_count * 2 > end:
			return {}
		var cells: Array[Dictionary] = []
		for j in range(cell_count):
			var cell_x := x + packet.decode_s8(offset)
			var cell_y := y + packet.decode_s8(offset + 1)
			if cell_x < 0 or cell_y < 0 or cell_x >= map_size.x or cell_y >= map_size.y:
				return {}
			cells.append({"x": cell_x, "y": cell_y})
			offset += 2
		entries.append({"explosionId": id, "x": x, "y": y, "remainingMs": remaining, "durationMs": duration, "cells": cells})
	return {"offset": offset, "entries": entries}


## Version 9 combat states: 4 bytes, with the invulnerability left in ms instead of its deadline. An entry with zero
## hearts carries the knockout record, which the server sends until the client acknowledges it, and only a player the
## alive mask lists as knocked out can have one.
static func _read_aoi_player_states(
		packet: PackedByteArray, offset: int, tick: int, elapsed_ms: int, roster: Array[Dictionary],
		players_by_slot: Dictionary, alive_slots: Dictionary, end: int
) -> bool:
	if offset + 2 > end:
		return false
	var count := packet.decode_u16(offset)
	offset += 2
	var seen := {}
	for i in range(count):
		if offset + AOI_STATE_BYTES > end:
			return false
		var slot := packet[offset]
		var hp := packet[offset + 1]
		var invulnerable_ms := packet.decode_u16(offset + 2)
		if not players_by_slot.has(slot) or seen.has(slot) or hp > 3 or (hp > 0) != alive_slots.has(slot) \
				or (hp == 0 and invulnerable_ms > 0):
			return false
		seen[slot] = true
		var player: Dictionary = players_by_slot[slot]
		player["hp"] = hp
		player["invulnerableUntilMs"] = elapsed_ms + invulnerable_ms if invulnerable_ms > 0 else 0
		offset += AOI_STATE_BYTES
		if hp == 0:
			if offset + KNOCKOUT_BYTES > end:
				return false
			var knockout_tick := packet.decode_u32(offset)
			var bomb_id := packet.decode_u32(offset + 4)
			var owner_slot := packet[offset + 8]
			if knockout_tick > tick:
				return false
			if bomb_id == 0 and owner_slot == 255:
				player["knockout"] = {"cause": "collapse", "tick": knockout_tick}
			elif owner_slot < roster.size() and bomb_id > 0:
				var owner := roster[owner_slot]
				player["knockout"] = {
					"cause": "bomb", "tick": knockout_tick, "bombId": bomb_id,
					"ownerPlayerId": owner.playerId, "ownerSquadId": owner.squadId,
				}
			else:
				return false
			offset += KNOCKOUT_BYTES
	return offset == end


## Sets "skill" on each listed player, as in JSON snapshots (#430): {readyInMs, state?, stateMs?, hostPlayerId?,
## held?, x?, y?, shield?}. Players not listed have their skill ready and nothing going on.
static func _read_skills(
		packet: PackedByteArray, offset: int, count: int, players_by_slot: Dictionary, roster: Array[Dictionary]
) -> bool:
	var seen := {}
	for i in range(count):
		var at := offset + i * SKILL_ENTRY_BYTES
		var slot := packet[at]
		var state_id := packet[at + 1] & ~SKILL_SHIELD
		if not players_by_slot.has(slot) or seen.has(slot) or state_id >= SKILL_STATES.size():
			return false
		seen[slot] = true
		var player: Dictionary = players_by_slot[slot]
		var skill := {"readyInMs": packet.decode_u16(at + 2)}
		var state := SKILL_STATES[state_id]
		if not state.is_empty():
			skill["state"] = state
			skill["stateMs"] = packet.decode_u16(at + 4)
			match state:
				"riding":
					var host_slot := packet[at + 6]
					if host_slot < roster.size():
						skill["hostPlayerId"] = roster[host_slot].get("playerId", 0)
				"holding":
					skill["held"] = packet[at + 6]
				"flying":
					skill["x"] = int(player.get("x", 0)) + packet.decode_s8(at + 6)
					skill["y"] = int(player.get("y", 0)) + packet.decode_s8(at + 7)
		if packet[at + 1] & SKILL_SHIELD != 0:
			skill["shield"] = true
		player["skill"] = skill
	return true


## Sets "curse" on each listed player: {type, remainingMs}. Players not listed have no active curse.
static func _read_curses(packet: PackedByteArray, offset: int, count: int, players_by_slot: Dictionary) -> bool:
	var seen := {}
	for i in range(count):
		var at := offset + i * CURSE_ENTRY_BYTES
		var slot := packet[at]
		var curse_id := packet[at + 1]
		var remaining_ms := packet.decode_u16(at + 2)
		if not players_by_slot.has(slot) or seen.has(slot) or curse_id == 0 or curse_id >= CURSE_TYPES.size() or remaining_ms == 0:
			return false
		seen[slot] = true
		players_by_slot[slot]["curse"] = {
			"type": CURSE_TYPES[curse_id],
			"remainingMs": remaining_ms,
		}
	return true


## Sets "powerUps" on each listed player: {bombs, range, speed, kick, shield, remote, pierce, bombPass, throwGlove, fastFuse}. Players not listed have the starting ones.
static func _read_power_ups(packet: PackedByteArray, offset: int, count: int, players_by_slot: Dictionary) -> bool:
	var seen := {}
	for i in range(count):
		var at := offset + i * POWER_UP_BYTES
		var slot := packet[at]
		var flags := packet[at + 4]
		if not players_by_slot.has(slot) or seen.has(slot) or packet[at + 1] == 0 or packet[at + 2] == 0 or (flags & ~ALLOWED_POWER_UP_FLAGS) != 0:
			return false
		seen[slot] = true
		players_by_slot[slot]["powerUps"] = {
			"bombs": packet[at + 1], "range": packet[at + 2], "speed": packet[at + 3],
			"kick": flags & 1 != 0, "shield": flags & 2 != 0, "remote": flags & 4 != 0, "pierce": flags & 8 != 0,
			"bombPass": flags & 0x10 != 0, "throwGlove": flags & 0x20 != 0, "fastFuse": flags & 0x40 != 0,
		}
	return true


static func _read_blasts(packet: PackedByteArray, offset: int, end: int, map_size: Vector2i, bomb: bool) -> Dictionary:
	if offset + 2 > end:
		return {}
	var entry_count := packet.decode_u16(offset)
	offset += 2
	var entries: Array[Dictionary] = []
	for i in range(entry_count):
		if offset + 13 > end:
			return {}
		var id := packet.decode_u32(offset)
		var x := packet.decode_u16(offset + 4)
		var y := packet.decode_u16(offset + 6)
		var remaining := packet.decode_u16(offset + 8)
		var duration := packet.decode_u16(offset + 10)
		var cell_count := packet[offset + 12]
		offset += 13
		if id == 0 or x >= map_size.x or y >= map_size.y or remaining == 0 or remaining > duration or cell_count == 0 or offset + cell_count * 4 > end:
			return {}
		var cells: Array[Dictionary] = []
		for j in range(cell_count):
			var cell_x := packet.decode_u16(offset)
			var cell_y := packet.decode_u16(offset + 2)
			if cell_x >= map_size.x or cell_y >= map_size.y:
				return {}
			cells.append({"x": cell_x, "y": cell_y})
			offset += 4
		if bomb:
			entries.append({"bombId": id, "x": x, "y": y, "fuseRemainingMs": remaining, "fuseDurationMs": duration, "blastCells": cells})
		else:
			entries.append({"explosionId": id, "x": x, "y": y, "remainingMs": remaining, "durationMs": duration, "cells": cells})
	return {"offset": offset, "entries": entries}


static func _read_player_states(
		packet: PackedByteArray, offset: int, tick: int, roster: Array[Dictionary], players_by_slot: Dictionary,
		end: int, collapse: bool
) -> bool:
	if offset + 2 > end:
		return false
	var count := packet.decode_u16(offset)
	offset += 2
	var seen := {}
	for i in range(count):
		if offset + 10 > end:
			return false
		var slot := packet[offset]
		var hp := packet[offset + 1]
		var invulnerable_until := packet.decode_u64(offset + 2)
		if not players_by_slot.has(slot) or seen.has(slot) or hp > 3 or invulnerable_until < 0 or invulnerable_until > 9007199254740991:
			return false
		seen[slot] = true
		var player: Dictionary = players_by_slot[slot]
		player["hp"] = hp
		player["invulnerableUntilMs"] = invulnerable_until
		offset += 10
		if hp == 0:
			if offset + 9 > end:
				return false
			var knockout_tick := packet.decode_u32(offset)
			var bomb_id := packet.decode_u32(offset + 4)
			var owner_slot := packet[offset + 8]
			if knockout_tick > tick:
				return false
			if collapse and bomb_id == 0 and owner_slot == 255:
				player["knockout"] = {"cause": "collapse", "tick": knockout_tick}
			elif owner_slot < roster.size() and bomb_id > 0:
				var owner := roster[owner_slot]
				player["knockout"] = {
					"cause": "bomb", "tick": knockout_tick, "bombId": bomb_id,
					"ownerPlayerId": owner.playerId, "ownerSquadId": owner.squadId,
				}
			else:
				return false
			offset += 9
	return offset == end


static func _read_match_state(
		packet: PackedByteArray, offset: int, map_size: Vector2i, roster: Array[Dictionary], snapshot: Dictionary,
		ranked: bool, has_standings: bool, standing_count: int
) -> bool:
	var current_inset := packet.decode_u16(offset + 4)
	var next_inset := packet.decode_u16(offset + 6)
	var final_stage := packet[offset + 8]
	var reason := packet[offset + 9]
	var winner_slot := packet[offset + 10]
	var has_winner := winner_slot != 255
	if (final_stage > 1 or reason >= RESULT_REASONS.size()
			or (reason == 1 and not has_winner)
			or (has_winner and (winner_slot >= roster.size() or reason == 0 or (not ranked and reason != 1)))
			or (next_inset == 0 and current_inset != 0)
			or (next_inset > 0 and (current_inset >= next_inset or next_inset * 2 >= mini(map_size.x, map_size.y)))):
		return false
	snapshot["remainingMs"] = packet.decode_u32(offset)
	snapshot["finalStage"] = final_stage == 1
	if next_inset > 0:
		snapshot["collapseWarning"] = {"currentInset": current_inset, "nextInset": next_inset}
	if reason > 0:
		snapshot["result"] = {
			"winnerSquadId": roster[winner_slot].squadId if has_winner else null,
			"reason": RESULT_REASONS[reason],
		}
	if ranked:
		var rank := packet[offset + MATCH_STATE_BYTES]
		if (reason == 0 and rank != 0) or (reason > 0 and (rank == 0 or rank > roster.size())):
			return false
		if reason > 0:
			snapshot["squadRank"] = rank
	if has_standings:
		if (reason == 0 and standing_count != 0) or (reason > 0 and (standing_count == 0 or standing_count > roster.size())):
			return false
		if reason > 0:
			var standings: Array[Dictionary] = []
			var seen_squads := {}
			var standings_offset := offset + MATCH_STATE_BYTES + 1
			for i in range(standing_count):
				var member_slot := packet[standings_offset + i * 2]
				var entry_rank := packet[standings_offset + i * 2 + 1]
				if member_slot >= roster.size() or entry_rank == 0 or entry_rank > roster.size():
					return false
				var squad_id: int = roster[member_slot].squadId
				if seen_squads.has(squad_id):
					return false
				seen_squads[squad_id] = true
				standings.append({"squadId": squad_id, "rank": entry_rank})
			snapshot["standings"] = standings
	return true
