extends RefCounted

const VERSION := 1
const HEADER_BYTES := 14
const PLAYER_BYTES := 6
const MAP_HEADER_BYTES := 9
const ENTITY_COUNT_BYTES := 6
const FACINGS := ["up", "down", "left", "right"]
const TILE_TYPES := {46: ".", 35: "#", 43: "+"}


static func decode(packet: PackedByteArray, roster: Array[Dictionary], map_size: Vector2i) -> Dictionary:
	if map_size.x <= 0 or map_size.y <= 0 or roster.is_empty():
		return {}
	if packet.size() < HEADER_BYTES + MAP_HEADER_BYTES + ENTITY_COUNT_BYTES or packet[0] != VERSION:
		return {}
	var player_count := packet[13]
	var map_offset := HEADER_BYTES + player_count * PLAYER_BYTES
	var data_offset := map_offset + MAP_HEADER_BYTES
	if player_count > roster.size() or data_offset + ENTITY_COUNT_BYTES > packet.size():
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
	if entity_offset + ENTITY_COUNT_BYTES != packet.size():
		return {}
	# The walking skeleton has no bomb, flame or effect records yet.
	for offset in range(entity_offset, packet.size()):
		if packet[offset] != 0:
			return {}

	var players: Array[Dictionary] = []
	var seen_slots := {}
	for i in range(player_count):
		var offset := HEADER_BYTES + i * PLAYER_BYTES
		var slot := packet[offset]
		var x := packet.decode_u16(offset + 1)
		var y := packet.decode_u16(offset + 3)
		var facing := packet[offset + 5]
		if slot >= roster.size() or seen_slots.has(slot) or x >= map_size.x or y >= map_size.y or facing >= FACINGS.size():
			return {}
		seen_slots[slot] = true
		players.append({
			"playerId": roster[slot].playerId, "squadId": roster[slot].squadId,
			"x": x, "y": y, "facing": FACINGS[facing],
		})

	var snapshot := {
		"type": "snapshot", "tick": tick, "ackSeq": ack_seq, "players": players,
		"bombs": [], "explosions": [], "flames": [], "effects": [], "mapBaseTick": base_tick,
	}
	if mode == 1:
		if tile_count != cells or base_tick != tick:
			return {}
		var tiles := packet.slice(data_offset, entity_offset).get_string_from_ascii()
		if tiles.count(".") + tiles.count("#") + tiles.count("+") != cells:
			return {}
		snapshot["fullTiles"] = tiles
	else:
		var changes := {}
		for i in range(tile_count):
			var offset := data_offset + i * 5
			var index := packet.decode_u32(offset)
			var tile := packet[offset + 4]
			if index >= cells or not TILE_TYPES.has(tile) or changes.has(index):
				return {}
			changes[index] = TILE_TYPES[tile]
		snapshot["tileChanges"] = changes
	return snapshot
