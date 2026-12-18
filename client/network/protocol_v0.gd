extends RefCounted
## Validates server messages and converts JSON numbers to integers in place.

const MAX_SAFE_INT := 9007199254740991
const MAX_MAP_DIMENSION := 0x7fffffff # Vector2i stores signed 32-bit coordinates.
const MAX_HEARTS := 3
const MIN_GHOST_BOMB_COOLDOWN_MS := 5000
const FACINGS := ["up", "down", "left", "right"]
## Power-up tiles a JSON snapshot can show after a wall breaks (#145, #318, #319, #320, #322), the same as SnapshotCodec.POWER_UP_TILES.
const POWER_UP_TILES := "brskphdxtwfc"
## Each player power-up count and its allowed range, from shared/protocol-v0.md.
const POWER_UP_RANGES := {"bombs": [1, 4], "range": [1, 4], "speed": [0, 2]}
const POWER_UP_FLAGS := ["kick", "shield", "remote", "pierce"]
## Optional boolean flags added after #145 so older servers omitting them stay compatible (#318, #319, #320).
const OPTIONAL_POWER_UP_FLAGS := ["bombPass", "throwGlove", "fastFuse"]
const CURSE_TYPES := ["reverse", "slow", "no_bomb", "auto_bomb"]
## Free-movement settings (#360) from shared/protocol-v0.md.
const FREE_MOVE_UNITS_PER_TILE := 240
const FREE_MOVE_DEFAULTS := {
	"maxUnitsPerTick": 144,
	"colliderRadius": 90,
	"nudgeReach": 90,
	"move2Fallback": true,
	"hurtRadius": 12,
}
const FREE_MOVE_RANGES := {
	"maxUnitsPerTick": [1, 239],
	"colliderRadius": [1, 120],
	"nudgeReach": [0, 120],
	"hurtRadius": [0, 120],
}


static func is_safe_int(value: Variant, minimum := 0) -> bool:
	if value is int:
		return value >= minimum and value <= MAX_SAFE_INT
	if value is float:
		return is_finite(value) and value >= minimum and value <= MAX_SAFE_INT and value == floor(value)
	return false


## Builds a client->server `input` message. Optional fields are omitted when unset so grid-mode payloads stay unchanged.
static func build_input(
		seq: int, move: String, place_bomb: bool, detonate := false, throw_bomb := false,
		move2 := "", tick := -1, skill := false
) -> Dictionary:
	var message := {"type": "input", "seq": seq, "move": move, "placeBomb": place_bomb}
	if skill:
		message["skill"] = true
	if detonate:
		message["detonate"] = true
	if throw_bomb:
		message["throwBomb"] = true
	if not move2.is_empty() and move2 != "none":
		message["move2"] = move2
	if tick >= 0:
		message["tick"] = tick
	return message


static func decode_fields(message: Dictionary, map_size: Vector2i) -> bool:
	var type: Variant = message.get("type")
	if not (type is String):
		return false
	var valid: bool
	match type:
		"joined":
			valid = _read_joined(message)
		"queue_status":
			valid = _read_queue_status(message)
		"matchmaking_cancelled":
			valid = _read_ints(message, ["requestId"], 1)
		"lobby_state":
			valid = _read_lobby(message)
		"match_start":
			valid = _read_match_start(message)
		"sample_pong":
			valid = _non_empty_string(message.get("matchId")) and _read_ints(message, ["sentMs"], 1)
		"snapshot":
			valid = _read_snapshot(message, map_size)
		"ghost_state":
			valid = _read_ghost_state(message)
		"bomb_hits":
			valid = _read_bomb_hits(message)
		"skill_hit":
			valid = _read_skill_hit(message)
		"combat_stats":
			valid = _read_combat_stats(message)
		"spectator_stats":
			valid = _read_spectator_stats(message)
		"error":
			valid = (
				_non_empty_string(message.get("code"))
				and message.get("message") is String
				and message.get("fatal") is bool
				and (not message.has("requestId") or _read_ints(message, ["requestId"], 1))
			)
		_:
			return false
	if not valid:
		push_warning("Connection: ignored a malformed %s message." % type)
	return valid


static func _read_combat_stats(message: Dictionary) -> bool:
	if not _non_empty_string(message.get("matchId")) or not _read_ints(message, ["tick", "kills", "damage"]) \
			or message.kills > message.damage:
		return false
	if message.has("kickedBombs") and not _read_kicked_bomb_stats(message):
		return false
	if message.has("targets") and not _read_combat_rows(message.targets, message):
		return false
	return not message.has("sources") or _read_combat_rows(message.sources)


static func _read_kicked_bomb_stats(message: Dictionary) -> bool:
	var kicked: Variant = message.kickedBombs
	return kicked is Dictionary and _read_ints(kicked, ["kills", "damage"]) \
			and kicked.kills <= kicked.damage and kicked.kills <= message.kills \
			and kicked.damage <= message.damage and message.kills - kicked.kills <= message.damage - kicked.damage


## Dealt rows match your totals. Taken rows can contain at most one player who knocked you out.
static func _read_combat_rows(rows: Variant, totals: Dictionary = {}) -> bool:
	if not rows is Array or rows.size() > 98:
		return false
	var seen: Dictionary[int, bool] = {}
	var damage := 0
	var kills := 0
	for row: Variant in rows:
		if not row is Dictionary or not _read_ints(row, ["playerId", "damage"], 1) \
				or not row.get("killed") is bool or seen.has(row.playerId):
			return false
		seen[row.playerId] = true
		damage += int(row.damage)
		kills += int(row.killed)
	return kills <= 1 if totals.is_empty() else damage == totals.damage and kills == totals.kills


static func _read_spectator_stats(message: Dictionary) -> bool:
	var players: Variant = message.get("players")
	if not _non_empty_string(message.get("matchId")) or not _read_ints(message, ["tick"]) \
			or not players is Array or players.size() > 99:
		return false
	var seen: Dictionary[int, bool] = {}
	for player: Variant in players:
		if not player is Dictionary or not _read_ints(player, ["playerId"], 1) \
				or not _read_ints(player, ["kills", "damage"]) or player.damage == 0 \
				or player.kills > player.damage or seen.has(player.playerId):
			return false
		seen[player.playerId] = true
	return true


static func _read_joined(message: Dictionary) -> bool:
	var invite_code: Variant = message.get("inviteCode")
	return (
		_read_ints(message, ["requestId", "playerId", "squadId", "tickRateHz"], 1)
		and _non_empty_string(message.get("roomId"))
		and invite_code is String
		and RegEx.create_from_string("^[A-Z0-9]{6}\\z").search(invite_code) != null
		and _non_empty_string(message.get("inviteUrl"))
		and (not message.has("playtest") or message.playtest is bool)
	)


static func _read_queue_status(message: Dictionary) -> bool:
	return (
		_read_ints(message, ["requestId", "queuedCount", "targetCount", "maxWaitMs"], 1)
		and _read_ints(message, ["remainingMs"])
		and message.queuedCount <= message.targetCount
	)


static func _read_lobby(message: Dictionary) -> bool:
	if (
		not _non_empty_string(message.get("roomId"))
		or not message.get("phase") is String
		or message.phase != "lobby"
		or not _read_ints(message, ["maxSeats", "squadId"], 1)
		or not message.has("hostPlayerId")
		or (message.hostPlayerId != null and not _read_ints(message, ["hostPlayerId"], 1))
		or not _read_ints(message, ["seatCount"])
		or message.seatCount > message.maxSeats
		or not message.has("countdownMs")
		or (message.countdownMs != null and not _read_ints(message, ["countdownMs"]))
		or (message.has("playtest") and not message.playtest is bool)
	):
		return false
	if not _read_members(message.get("squadMembers")):
		return false
	if not message.has("squads"):
		return true
	var squads: Variant = message.get("squads")
	if not (squads is Array):
		return false
	for squad: Variant in squads:
		if not (squad is Dictionary) or not _read_ints(squad, ["squadId"], 1) or not _read_members(squad.get("members")):
			return false
	return true


static func _read_members(members: Variant) -> bool:
	if not (members is Array):
		return false
	for member: Variant in members:
		if (
			not (member is Dictionary)
			or not _read_ints(member, ["playerId"], 1)
			or not _non_empty_string(member.get("displayName"))
			or not member.get("ready") is bool
		):
			return false
	return true


static func _read_match_start(message: Dictionary) -> bool:
	var layout: Variant = message.get("map")
	if (
		not _non_empty_string(message.get("matchId"))
		or not _read_ints(message, ["tick"])
		or not (layout is Dictionary)
		or not _read_ints(layout, ["width", "height"], 1)
		or layout.width > MAX_MAP_DIMENSION
		or layout.height > MAX_MAP_DIMENSION
	):
		return false
	if message.has("resumeToken") and not _non_empty_string(message.resumeToken):
		return false
	# Optional times for the HUD (#106). Servers without the match timer (#107) send neither.
	if message.has("matchDurationMs") and not _read_ints(message, ["matchDurationMs"], 1):
		return false
	if message.has("finalStageAtMs") and not _read_ints(message, ["finalStageAtMs"]):
		return false
	if message.has("ghostPlayEndsAtMs") and (not _read_ints(message, ["ghostPlayEndsAtMs"])
			or (message.has("matchDurationMs") and message.ghostPlayEndsAtMs >= message.matchDurationMs)):
		return false
	for key: String in ["ghostControls", "ghostsEnabled"]:
		if message.has(key) and not message[key] is bool:
			return false
	if message.has("ghostBombCooldownMs") and not _read_ints(message, ["ghostBombCooldownMs"], MIN_GHOST_BOMB_COOLDOWN_MS):
		return false
	if message.has("healCooldownMs") and not _read_ints(message, ["healCooldownMs"], 1):
		return false
	# How long the server holds tick 0 for the 3, 2, 1 countdown. Only sent to clients that ask with startCountdown=1.
	if message.has("startCountdownMs") and not _read_ints(message, ["startCountdownMs"]):
		return false
	if message.has("movementSpeed"):
		var speed: Variant = message.movementSpeed
		if not ((speed is int or speed is float) and is_finite(float(speed)) and float(speed) > 0.0):
			return false
	if message.has("collapseShape") and (
		not message.collapseShape is String or message.collapseShape not in ["rectangle", "coastline"]
	):
		return false
	if message.has("symmetricFinal") and not message.symmetricFinal is bool:
		return false
	if message.has("zones"):
		var zones: Variant = message.zones
		if not (zones is Array):
			return false
		var max_tile := int(layout.width) * int(layout.height)
		for entry: Variant in zones:
			if not (entry is Dictionary):
				return false
			var group: Variant = entry.get("group")
			var entry_tiles: Variant = entry.get("tiles")
			if (
				not (group is String)
				or group not in ["outer_barrier", "center_barrier"]
				or not _read_ints(entry, ["openMs"])
				or not _read_ints(entry, ["warningMs"], 1)
				or not (entry_tiles is Array)
			):
				return false
			for i in entry_tiles.size():
				var t: Variant = entry_tiles[i]
				if not is_safe_int(t, 0) or int(t) >= max_tile:
					return false
				entry_tiles[i] = int(t)
	# Optional free-movement settings (#360); absent means grid movement.
	if message.has("movement") and not _read_movement(message.movement):
		return false
	# Optional look and special ground of the map (#121).
	if layout.has("name") and not _non_empty_string(layout.name):
		return false
	if layout.has("terrain") and not (layout.terrain is String and layout.terrain.length() == layout.width * layout.height):
		return false
	if layout.has("tiles"):
		var tiles: Variant = layout.tiles
		if (
			not (tiles is String)
			or tiles.length() != layout.width * layout.height
			or tiles.count(".") + tiles.count("#") + tiles.count("+") != tiles.length()
		):
			return false
	elif not message.has("resumeToken"):
		return false # Binary matches send the tiles in the first snapshot.
	var roster: Variant = message.get("roster")
	if not (roster is Array) or roster.is_empty():
		return false
	for player: Variant in roster:
		if (
			not (player is Dictionary)
			or not _read_ints(player, ["playerId", "squadId"], 1)
			or not _non_empty_string(player.get("displayName"))
		):
			return false
	return true


## `bomb_hits` (#238): the players your bombs took a heart from on one tick, and the hearts they have left.
static func _read_bomb_hits(message: Dictionary) -> bool:
	if not _non_empty_string(message.get("matchId")) or not _read_ints(message, ["tick"]) or not message.get("hits") is Array:
		return false
	var seen: Dictionary[int, bool] = {}
	for hit: Variant in message.hits:
		if not hit is Dictionary or not _read_ints(hit, ["playerId"], 1) or seen.has(hit.playerId) \
				or not _read_ints(hit, ["hp"]):
			return false
		seen[hit.playerId] = true
	return true


## `skill_hit` (#430): a rival's class skill took hearts from you on one tick. Each hit names the skill, whose it was
## and the hearts you have left.
static func _read_skill_hit(message: Dictionary) -> bool:
	if not _non_empty_string(message.get("matchId")) or not _read_ints(message, ["tick"]) or not message.get("hits") is Array:
		return false
	for hit: Variant in message.hits:
		if not hit is Dictionary or not _non_empty_string(hit.get("skill")) or not _read_ints(hit, ["attackerPlayerId"], 1) \
				or not _read_ints(hit, ["hp"]):
			return false
	return true


## With ghostDelta=1, `delta: true` marks a message that lists only the players whose entries changed (#366).
static func _read_ghost_state(message: Dictionary) -> bool:
	if not _non_empty_string(message.get("matchId")) or not _read_ints(message, ["tick"]) or not message.get("players") is Array \
			or (message.has("delta") and not message.delta is bool):
		return false
	var seen: Dictionary[int, bool] = {}
	for state: Variant in message.players:
		if (
			not state is Dictionary
			or not _read_ints(state, ["playerId"], 1)
			or seen.has(state.playerId)
			or not state.get("mode") is String
			or state.mode not in ["choosing", "ghost", "spectating"]
			or (state.has("lastBombAtMs") and not _read_ints(state, ["lastBombAtMs"]))
			or (state.has("disconnected") and (not state.disconnected is bool or not state.disconnected))
			or (state.has("wasGhost") and (not state.wasGhost is bool or not state.wasGhost))
		):
			return false
		seen[state.playerId] = true
	return true


static func _read_snapshot(message: Dictionary, map_size: Vector2i) -> bool:
	var players: Variant = message.get("players")
	if (
		not _non_empty_string(message.get("matchId"))
		or not _read_ints(message, ["tick", "ackSeq", "elapsedMs"])
		or not (players is Array)
	):
		return false
	for player: Variant in players:
		if not _read_player(player, map_size):
			return false
	for field: String in ["bombs", "explosions", "tileChanges"]:
		if not message.has(field):
			message[field] = []
		elif not message[field] is Array:
			return false
	if not _read_effects(message.bombs, map_size, "bombId", "fuseRemainingMs", "fuseDurationMs", "blastCells"):
		return false
	if not _read_effects(message.explosions, map_size, "explosionId", "remainingMs", "durationMs", "cells"):
		return false
	for change: Variant in message.tileChanges:
		var tile: Variant = change.get("tile") if change is Dictionary else null
		if not _read_cell(change, map_size) or not tile is String or not (tile in [".", "~"] or (tile.length() == 1 and POWER_UP_TILES.contains(tile))):
			return false
	if message.has("remainingMs") and not _read_ints(message, ["remainingMs"]):
		return false
	# Healing tiles that are resting (#144). Older servers send none.
	if message.has("healCooldowns"):
		if not message.healCooldowns is Array:
			return false
		for entry: Variant in message.healCooldowns:
			if not _read_cell(entry, map_size) or not _read_ints(entry, ["remainingMs"], 1):
				return false
	if message.has("finalStage") and not message.finalStage is bool:
		return false
	var warning: Variant = message.get("collapseWarning")
	if warning != null and (
		not warning is Dictionary or not _read_ints(warning, ["currentInset", "nextInset"])
		or warning.nextInset <= warning.currentInset or warning.nextInset * 2 >= mini(map_size.x, map_size.y)
	):
		return false
	var result: Variant = message.get("result")
	if message.has("squadRank") and (result == null or not _read_ints(message, ["squadRank"], 1) or message.squadRank > message.players.size()):
		return false
	if message.has("standings"):
		var standings: Variant = message.get("standings")
		if result == null or not (standings is Array) or standings.is_empty() or standings.size() > message.players.size():
			return false
		var seen_squads := {}
		for entry: Variant in standings:
			if (
				not (entry is Dictionary)
				or not _read_ints(entry, ["squadId", "rank"], 1)
				or entry.rank > message.players.size()
				or seen_squads.has(entry.squadId)
			):
				return false
			seen_squads[entry.squadId] = true
	if result != null:
		if not result is Dictionary or not result.has("winnerSquadId"):
			return false
		var reason: Variant = result.get("reason")
		if reason not in ["last_squad", "all_eliminated", "time_limit"]:
			return false
		return reason != "last_squad" if result.winnerSquadId == null else _read_ints(result, ["winnerSquadId"], 1)
	return true


static func _read_player(player: Variant, map_size: Vector2i) -> bool:
	if (
		not _read_cell(player, map_size)
		or not _read_ints(player, ["playerId", "squadId"], 1)
		or not player.get("facing") is String
		or player.facing not in FACINGS
	):
		return false
	var hp: Variant = player.get("hp", MAX_HEARTS)
	var invulnerable_until: Variant = player.get("invulnerableUntilMs", 0)
	if not is_safe_int(hp) or hp > MAX_HEARTS or not is_safe_int(invulnerable_until):
		return false
	player.hp = int(hp)
	player.invulnerableUntilMs = int(invulnerable_until)
	if player.has("px") or player.has("py"):
		if not _read_ints(player, ["px", "py"]):
			return false
		var max_px := (map_size.x - 1) * FREE_MOVE_UNITS_PER_TILE
		var max_py := (map_size.y - 1) * FREE_MOVE_UNITS_PER_TILE
		if player.px > max_px or player.py > max_py:
			return false
	if player.has("moving") and not (player.moving is bool):
		return false
	if player.has("pushing") and not (player.pushing is bool):
		return false
	if player.has("powerUps") and not _read_power_ups(player.powerUps):
		return false
	if player.has("curse") and not _read_curse(player.curse):
		return false
	if not player.has("knockout"):
		return true
	var knockout: Variant = player.knockout
	if not knockout is Dictionary or not _read_ints(knockout, ["tick"]):
		return false
	match knockout.get("cause"):
		"collapse":
			return true
		"bomb":
			return _read_ints(knockout, ["bombId", "ownerPlayerId", "ownerSquadId"], 1)
		_:
			return false


## Optional match_start.movement (#360): validates free-movement settings and converts integer fields in place.
static func _read_movement(movement: Variant) -> bool:
	if not (movement is Dictionary):
		return false
	var mode: Variant = movement.get("mode")
	if not (mode is String) or mode != "free":
		return false
	var units_per_tile: Variant = movement.get("unitsPerTile")
	if not is_safe_int(units_per_tile, FREE_MOVE_UNITS_PER_TILE) or int(units_per_tile) != FREE_MOVE_UNITS_PER_TILE:
		return false
	movement["unitsPerTile"] = FREE_MOVE_UNITS_PER_TILE
	for key: String in FREE_MOVE_RANGES:
		var value: Variant = movement.get(key, FREE_MOVE_DEFAULTS[key])
		var bounds: Array = FREE_MOVE_RANGES[key]
		if not is_safe_int(value, bounds[0]) or int(value) > bounds[1]:
			return false
		movement[key] = int(value)
	var move2_fallback: Variant = movement.get("move2Fallback", FREE_MOVE_DEFAULTS.move2Fallback)
	if not (move2_fallback is bool):
		return false
	movement["move2Fallback"] = move2_fallback
	return true


## Optional player.powerUps (#145): every count within its range and every flag a boolean.
static func _read_power_ups(power_ups: Variant) -> bool:
	if not power_ups is Dictionary:
		return false
	for key: String in POWER_UP_RANGES:
		var value: Variant = power_ups.get(key)
		if not is_safe_int(value) or value < POWER_UP_RANGES[key][0] or value > POWER_UP_RANGES[key][1]:
			return false
		power_ups[key] = int(value)
	for key: String in POWER_UP_FLAGS:
		if not power_ups.get(key) is bool:
			return false
	for key: String in OPTIONAL_POWER_UP_FLAGS:
		if power_ups.has(key) and not power_ups.get(key) is bool:
			return false
	return true


## Optional player.curse (#322): active Mischief Skull curse type and remaining duration in milliseconds.
static func _read_curse(curse: Variant) -> bool:
	if not curse is Dictionary:
		return false
	var curse_type: Variant = curse.get("type")
	if not (curse_type is String) or curse_type not in CURSE_TYPES:
		return false
	return _read_ints(curse, ["remainingMs"], 1)


static func _read_effects(entries: Array, map_size: Vector2i, id: String, remaining: String, duration: String, cells_key: String) -> bool:
	for entry: Variant in entries:
		if (
			not _read_cell(entry, map_size)
			or not _read_ints(entry, [id, remaining, duration], 1)
			or entry[remaining] > entry[duration]
		):
			return false
		var cells: Variant = entry.get(cells_key)
		if not (cells is Array) or cells.is_empty():
			return false
		for cell: Variant in cells:
			if not _read_cell(cell, map_size):
				return false
	return true


static func _read_cell(value: Variant, map_size: Vector2i) -> bool:
	return (
		value is Dictionary
		and _read_ints(value, ["x", "y"])
		and value.x < map_size.x
		and value.y < map_size.y
	)


static func _read_ints(fields: Dictionary, keys: Array, minimum := 0) -> bool:
	for key: String in keys:
		var value: Variant = fields.get(key)
		if not is_safe_int(value, minimum):
			return false
		fields[key] = int(value)
	return true


static func _non_empty_string(value: Variant) -> bool:
	return value is String and not value.is_empty()
