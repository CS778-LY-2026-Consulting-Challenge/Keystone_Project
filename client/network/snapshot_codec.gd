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


static func decode(packet: PackedByteArray, roster: Array[Dictionary], map_size: Vector2i) -> Dictionary:
	if map_size.x <= 0 or map_size.y <= 0 or roster.is_empty():
		return {}
	if packet.size() < HEADER_BYTES + MAP_HEADER_BYTES + ENTITY_COUNT_BYTES:
		return {}
	var version := packet[0]
	if version not in [VERSION, COLLAPSE_VERSION, RANKED_VERSION, STANDINGS_VERSION, POWER_UPS_VERSION, HEAL_VERSION, CURSES_VERSION]:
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
	for i in range(player_count):
		var offset := HEADER_BYTES + i * PLAYER_BYTES
		var slot := packet[offset]
		var x := packet.decode_u16(offset + 1)
		var y := packet.decode_u16(offset + 3)
		var facing := packet[offset + 5]
		if slot >= roster.size() or players_by_slot.has(slot) or x >= map_size.x or y >= map_size.y or facing >= FACINGS.size():
			return {}
		var player := {
			"playerId": roster[slot].playerId, "squadId": roster[slot].squadId,
			"x": x, "y": y, "facing": FACINGS[facing], "hp": 3, "invulnerableUntilMs": 0,
		}
		players.append(player)
		players_by_slot[slot] = player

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
	var allowed_power_ups := POWER_UP_TILES if has_curses else LEGACY_POWER_UP_TILES
	if mode == 1:
		if tile_count != cells or base_tick != tick:
			return {}
		var tiles := packet.slice(data_offset, entity_offset).get_string_from_ascii()
		var known := tiles.count(".") + tiles.count("#") + tiles.count("+") + (tiles.count("~") if collapse else 0)
		if has_power_ups:
			for ch in allowed_power_ups:
				known += tiles.count(ch)
		if known != cells:
			return {}
		snapshot["fullTiles"] = tiles
	else:
		var changes := {}
		for i in range(tile_count):
			var offset := data_offset + i * 5
			var index := packet.decode_u32(offset)
			var tile := packet[offset + 4]
			var ch := ""
			if tile == 126:
				if not collapse:
					return {}
				ch = "~"
			elif tile == 46:
				ch = "."
			elif tile == 35:
				ch = "#"
			elif tile == 43:
				ch = "+"
			elif has_power_ups and allowed_power_ups.contains(char(tile)):
				ch = char(tile)
			else:
				return {}
			if index >= cells:
				return {}
			var prev_size := changes.size()
			changes[index] = ch
			if changes.size() == prev_size:
				return {}
		snapshot["tileChanges"] = changes
	if collapse and not _read_match_state(packet, combat_end, map_size, roster, snapshot, ranked, has_standings, standing_count):
		return {}
	if has_power_ups and not _read_power_ups(packet, power_ups_start, power_up_count, players_by_slot):
		return {}
	if has_heal:
		var cooldowns: Array[Dictionary] = []
		for i in range(heal_count):
			var offset := heal_start + i * HEAL_ENTRY_BYTES
			var x := packet.decode_u16(offset)
			var y := packet.decode_u16(offset + 2)
			var remaining := packet.decode_u16(offset + 4)
			if x >= map_size.x or y >= map_size.y or remaining == 0:
				return {}
			cooldowns.append({"x": x, "y": y, "remainingMs": remaining})
		snapshot["healCooldowns"] = cooldowns
	if has_curses and not _read_curses(packet, curses_start, curse_count, players_by_slot):
		return {}
	return snapshot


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
