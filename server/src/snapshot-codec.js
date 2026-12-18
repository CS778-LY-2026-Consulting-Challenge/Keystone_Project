import { CURSE_TYPES } from './power-ups.js';
import { SKILL_STATES } from './skills.js';

const FACINGS = ['up', 'down', 'left', 'right'];
const PLAYER_BYTES = 6;

export function encodePlayers(players, rosterSlots, freeMove = false) {
  const bytes = Buffer.alloc(players.length * PLAYER_BYTES);

  for (const [index, player] of players.entries()) {
    const offset = index * PLAYER_BYTES;
    const slot = rosterSlots.get(player.playerId);
    const facing = FACINGS.indexOf(player.facing);

    if (slot === undefined || facing < 0) {
      throw new Error('Invalid snapshot player');
    }

    bytes.writeUInt8(slot, offset);
    bytes.writeUInt16LE(freeMove ? player.px : player.x, offset + 1);
    bytes.writeUInt16LE(freeMove ? player.py : player.y, offset + 3);
    const flags = freeMove ? (player.moving ? 4 : 0) | (player.pushing ? 8 : 0) : 0;
    bytes.writeUInt8(facing | flags, offset + 5);
  }

  return bytes;
}

const HEADER_BYTES = 14;
const MAP_HEADER_BYTES = 9;
const EMPTY_ENTITY_COUNTS = Buffer.alloc(6);
const RESULT_REASONS = [null, 'last_squad', 'all_eliminated', 'time_limit'];

function encodeBlasts(entries, idKey, remainingKey, durationKey, cellsKey) {
  const bytes = Buffer.alloc(2 + entries.reduce((size, entry) => size + 13 + entry[cellsKey].length * 4, 0));
  bytes.writeUInt16LE(entries.length, 0);
  let offset = 2;
  for (const entry of entries) {
    const cells = entry[cellsKey];
    bytes.writeUInt32LE(entry[idKey], offset);
    bytes.writeUInt16LE(entry.x, offset + 4);
    bytes.writeUInt16LE(entry.y, offset + 6);
    bytes.writeUInt16LE(entry[remainingKey], offset + 8);
    bytes.writeUInt16LE(entry[durationKey], offset + 10);
    bytes.writeUInt8(cells.length, offset + 12);
    offset += 13;
    for (const { x, y } of cells) {
      bytes.writeUInt16LE(x, offset);
      bytes.writeUInt16LE(y, offset + 2);
      offset += 4;
    }
  }
  return bytes;
}

// All non-default player combat states are sent on every frame.
export function encodeCombat(players, rosterSlots, { bombs, explosions }) {
  const changed = players.filter(player => player.hp !== 3 || player.invulnerableUntilMs !== 0);
  if (!bombs.length && !explosions.length && !changed.length) return EMPTY_ENTITY_COUNTS;
  const states = Buffer.alloc(2 + changed.reduce((size, player) => size + 10 + (player.knockout ? 9 : 0), 0));
  states.writeUInt16LE(changed.length, 0);
  let offset = 2;
  for (const player of changed) {
    states.writeUInt8(rosterSlots.get(player.playerId), offset);
    states.writeUInt8(player.hp, offset + 1);
    states.writeBigUInt64LE(BigInt(player.invulnerableUntilMs), offset + 2);
    offset += 10;
    if (player.knockout) {
      states.writeUInt32LE(player.knockout.tick, offset);
      states.writeUInt32LE(player.knockout.bombId ?? 0, offset + 4);
      states.writeUInt8(rosterSlots.get(player.knockout.ownerPlayerId) ?? 255, offset + 8);
      offset += 9;
    }
  }
  return Buffer.concat([
    encodeBlasts(bombs, 'bombId', 'fuseRemainingMs', 'fuseDurationMs', 'blastCells'),
    encodeBlasts(explosions, 'explosionId', 'remainingMs', 'durationMs', 'cells'),
    states
  ]);
}

const POWER_UP_BYTES = 5;
const CURSE_BYTES = 4;

function writePowerUp(bytes, offset, slot, powerUps) {
  bytes[offset] = slot;
  bytes[offset + 1] = powerUps.bombs;
  bytes[offset + 2] = powerUps.range;
  bytes[offset + 3] = powerUps.speed;
  bytes[offset + 4] = (powerUps.kick ? 1 : 0) | (powerUps.shield ? 2 : 0) | (powerUps.remote ? 4 : 0) |
    (powerUps.pierce ? 8 : 0) | (powerUps.bombPass ? 16 : 0) | (powerUps.throwGlove ? 32 : 0) | (powerUps.fastFuse ? 64 : 0);
}

// Version 5: every player whose power-ups differ from the start, then the count of them as the last byte.
export function encodePowerUps(players, rosterSlots) {
  const changed = players.filter(player => player.powerUps);
  const bytes = Buffer.alloc(changed.length * POWER_UP_BYTES + 1);
  for (const [index, { playerId, powerUps }] of changed.entries()) {
    const offset = index * POWER_UP_BYTES;
    writePowerUp(bytes, offset, rosterSlots.get(playerId), powerUps);
  }
  bytes[bytes.length - 1] = changed.length;
  return bytes;
}

function writeCurse(bytes, offset, slot, curse) {
  const curseId = CURSE_TYPES.indexOf(curse.type) + 1;
  if (slot === undefined || curseId <= 0 || !Number.isSafeInteger(curse.remainingMs) || curse.remainingMs < 1 || curse.remainingMs > 65535) {
    throw new Error('Invalid snapshot curse');
  }
  bytes[offset] = slot;
  bytes[offset + 1] = curseId;
  bytes.writeUInt16LE(curse.remainingMs, offset + 2);
}

// Version 7 (#322): every player with an active Mischief Skull curse, then the count as the last byte.
export function encodeCurses(players, rosterSlots) {
  const cursed = players.filter(player => player.curse);
  const bytes = Buffer.alloc(cursed.length * CURSE_BYTES + 1);
  for (const [index, { playerId, curse }] of cursed.entries()) {
    const offset = index * CURSE_BYTES;
    writeCurse(bytes, offset, rosterSlots.get(playerId), curse);
  }
  bytes[bytes.length - 1] = cursed.length;
  return bytes;
}

// Match state, rank and standings (version 2 and later). players must be the whole roster: the winner and the standings
// name a member of each squad.
export function encodeMatchSections(snapshot, rosterSlots, version) {
  const { players, remainingMs, finalStage, collapseWarning, result, squadRank, standings } = snapshot;
  const state = Buffer.alloc(11);
  state.writeUInt32LE(remainingMs, 0);
  state.writeUInt16LE(collapseWarning?.currentInset ?? 0, 4);
  state.writeUInt16LE(collapseWarning?.nextInset ?? 0, 6);
  state[8] = Number(finalStage);
  state[9] = RESULT_REASONS.indexOf(result?.reason ?? null);
  // Version 2 only accepts a winner for last_squad.
  const winner = result?.winnerSquadId != null && (version >= 3 || result.reason === 'last_squad')
    ? players.find(player => player.squadId === result.winnerSquadId) : null;
  state[10] = winner ? rosterSlots.get(winner.playerId) : 255;
  if (version === 2) return [state];
  if (version === 3) return [state, Buffer.from([squadRank ?? 0])];
  const entries = result ? (standings ?? []) : [];
  const rankSection = Buffer.alloc(1 + entries.length * 2 + 1);
  rankSection[0] = squadRank ?? 0;
  const squadSlots = new Map();
  for (const player of entries.length ? players : []) {
    if (!squadSlots.has(player.squadId)) squadSlots.set(player.squadId, rosterSlots.get(player.playerId));
  }
  for (const [index, entry] of entries.entries()) {
    const slot = squadSlots.get(entry.squadId);
    if (slot === undefined) throw new Error('Invalid snapshot standing');
    rankSection[1 + index * 2] = slot;
    rankSection[2 + index * 2] = entry.rank;
  }
  rankSection[rankSection.length - 1] = entries.length;
  return [state, rankSection];
}

// Healing tile cooldowns (#144), read from the end like the standings: entries, then a trailing count.
function encodeHealCooldowns(healCooldowns) {
  const cooldowns = healCooldowns ?? [];
  const heal = Buffer.alloc(cooldowns.length * 6 + 2);
  for (const [index, { x, y, remainingMs }] of cooldowns.entries()) {
    heal.writeUInt16LE(x, index * 6);
    heal.writeUInt16LE(y, index * 6 + 2);
    heal.writeUInt16LE(remainingMs, index * 6 + 4);
  }
  heal.writeUInt16LE(cooldowns.length, heal.length - 2);
  return heal;
}

export function encodeSnapshot(snapshot, rosterSlots, map,
  playerBytes, combatBytes = EMPTY_ENTITY_COUNTS, version = 1) {
  playerBytes ??= encodePlayers(snapshot.players, rosterSlots, version === 8);
  const { tick, ackSeq, players, healCooldowns } = snapshot;
  const header = Buffer.alloc(HEADER_BYTES);

  header.writeUInt8(version, 0);
  header.writeUInt32LE(tick, 1);
  header.writeBigUInt64LE(BigInt(ackSeq), 5);
  header.writeUInt8(players.length, 13);

  const mapHeader = Buffer.alloc(MAP_HEADER_BYTES);
  const full = typeof map.tiles === 'string';
  mapHeader.writeUInt8(full ? 1 : 0, 0);
  mapHeader.writeUInt32LE(full ? tick : map.baseTick, 1);
  mapHeader.writeUInt32LE(full ? map.tiles.length : map.changes.length, 5);
  const mapBytes = full ? Buffer.from(map.tiles, 'ascii') : Buffer.alloc(map.changes.length * 5);
  if (!full) {
    for (const [i, [index, tile]] of map.changes.entries()) {
      mapBytes.writeUInt32LE(index, i * 5);
      mapBytes.writeUInt8(tile.charCodeAt(0), i * 5 + 4);
    }
  }

  const sections = [header, playerBytes, mapHeader, mapBytes, combatBytes];
  if (version >= 2) {
    sections.push(...encodeMatchSections(snapshot, rosterSlots, version));
    if (version >= 5) sections.push(encodePowerUps(players, rosterSlots));
    if (version >= 6) sections.push(encodeHealCooldowns(healCooldowns));
    if (version >= 7) sections.push(encodeCurses(players, rosterSlots));
  }
  return Buffer.concat(sections);
}

// Version 9 (#366): each client gets the players, bombs, explosions and healing tiles near its focal point.
export const AOI_VERSION = 9;
// Header flag 8 of a version 9 frame: the frame ends with the class skills section.
export const AOI_SKILLS = 8;
// Class skills (#430), at the very end of a version 9 frame for clients that sent skills=1: an 8-byte entry for each
// carried player whose skill is cooling down, busy or giving a shield, then the count as the last byte.
// Entry: slot u8, state u8 (0 none, else 1 + index in SKILL_STATES; bit 0x80 a shield from Mushy), readyInMs u16,
// stateMs u16, then two bytes: riding the host's slot and 0, holding the bomb count and 0, flying the landing tile
// relative to the player's tile as two signed bytes, otherwise 0 and 0.
export const SKILL_BYTES = 8;
const SKILL_SHIELD = 0x80;

export function writeSkill(bytes, offset, slot, skill, rosterSlots, player) {
  bytes[offset] = slot;
  const state = skill.state ? SKILL_STATES.indexOf(skill.state) + 1 : 0;
  bytes[offset + 1] = state | (skill.shield ? SKILL_SHIELD : 0);
  bytes.writeUInt16LE(skill.readyInMs ?? 0, offset + 2);
  bytes.writeUInt16LE(skill.stateMs ?? 0, offset + 4);
  let a = 0, b = 0;
  if (skill.state === 'riding') a = rosterSlots.get(skill.hostPlayerId) ?? 255;
  else if (skill.state === 'holding') a = skill.held;
  else if (skill.state === 'flying') {
    a = (skill.x - player.x) & 0xff;
    b = (skill.y - player.y) & 0xff;
  }
  bytes[offset + 6] = a;
  bytes[offset + 7] = b;
}
// Half-widths, in tiles, of the area around the focal point. Players count within AOI_PLAYERS, bombs, explosions and
// healing tiles within the larger AOI_ENTITIES, so a blast reaching the edge of the screen arrives before it does.
export const AOI_PLAYERS = Object.freeze({ x: 22, y: 15 });
export const AOI_ENTITIES = Object.freeze({ x: 26, y: 19 });
const AOI_HEADER_BYTES = 15;
const AOI_BOMB_BYTES = 13;
const AOI_STATE_BYTES = 4;
const KNOCKOUT_BYTES = 9;
// A bomb's range shares a byte with its pierce flag.
const AOI_MAX_RANGE = 63;
const AOI_PIERCE = 0x40;
// Map deltas use a u16 cell index and a u16 count up to this many cells, and u32 on larger maps.
export const AOI_SMALL_MAP_CELLS = 0xffff;
// An explosion's record never changes apart from its remaining time, so each is encoded once in its life.
const aoiExplosionRecords = new WeakMap();

// What every version 9 frame of one tick shares, encoded once: the alive mask, each player's record and combat state,
// and each bomb and explosion. players are the snapshot players in roster order. bombs and explosions are the
// combat objects themselves (Combat.bombs values and Combat.explosions).
export function encodeAoiTick(players, rosterSlots, bombs, explosions, elapsedMs, explosionDurationMs) {
  const alive = Buffer.alloc(Math.ceil(players.length / 8));
  const records = Buffer.alloc(players.length * PLAYER_BYTES);
  const states = Buffer.alloc(players.length * (AOI_STATE_BYTES + KNOCKOUT_BYTES));
  const stateBytes = new Uint8Array(players.length);
  for (const [slot, player] of players.entries()) {
    const facing = FACINGS.indexOf(player.facing);
    if (rosterSlots.get(player.playerId) !== slot || facing < 0) throw new Error('Invalid snapshot player');
    const record = slot * PLAYER_BYTES;
    records[record] = slot;
    records.writeUInt16LE(player.x, record + 1);
    records.writeUInt16LE(player.y, record + 3);
    records[record + 5] = facing;
    if (player.hp > 0) alive[slot >> 3] |= 1 << (slot & 7);
    // The time left rather than the deadline: two bytes instead of eight. A collapse can knock out an invulnerable
    // player, but only the living are invulnerable here.
    const invulnerableMs = player.hp > 0 ? Math.min(0xffff, Math.max(0, player.invulnerableUntilMs - elapsedMs)) : 0;
    if (player.hp === 3 && invulnerableMs === 0) continue;
    const at = slot * (AOI_STATE_BYTES + KNOCKOUT_BYTES);
    states[at] = slot;
    states[at + 1] = player.hp;
    states.writeUInt16LE(invulnerableMs, at + 2);
    stateBytes[slot] = AOI_STATE_BYTES;
    if (player.hp === 0) {
      states.writeUInt32LE(player.knockout?.tick ?? 0, at + 4);
      states.writeUInt32LE(player.knockout?.bombId ?? 0, at + 8);
      states[at + 12] = rosterSlots.get(player.knockout?.ownerPlayerId) ?? 255;
      stateBytes[slot] += KNOCKOUT_BYTES;
    }
  }
  const bombRecords = Buffer.alloc(bombs.length * AOI_BOMB_BYTES);
  for (const [index, bomb] of bombs.entries()) {
    if (!Number.isInteger(bomb.range) || bomb.range < 0 || bomb.range > AOI_MAX_RANGE) throw new Error('Invalid snapshot bomb');
    const at = index * AOI_BOMB_BYTES;
    bombRecords.writeUInt32LE(bomb.bombId, at);
    bombRecords.writeUInt16LE(bomb.x, at + 4);
    bombRecords.writeUInt16LE(bomb.y, at + 6);
    bombRecords.writeUInt16LE(bomb.detonateAtMs - elapsedMs, at + 8);
    bombRecords.writeUInt16LE(bomb.fuseMs, at + 10);
    bombRecords[at + 12] = bomb.range | (bomb.pierce ? AOI_PIERCE : 0);
  }
  const explosionRecords = explosions.map(explosion => {
    let bytes = aoiExplosionRecords.get(explosion);
    if (!bytes) {
      const { explosionId, x, y, cells } = explosion;
      bytes = Buffer.alloc(13 + cells.length * 2);
      bytes.writeUInt32LE(explosionId, 0);
      bytes.writeUInt16LE(x, 4);
      bytes.writeUInt16LE(y, 6);
      bytes.writeUInt16LE(explosionDurationMs, 10);
      bytes[12] = cells.length;
      // Each cell relative to the origin: one signed byte per axis instead of two u16.
      for (const [index, cell] of cells.entries()) {
        bytes.writeInt8(cell.x - x, 13 + index * 2);
        bytes.writeInt8(cell.y - y, 14 + index * 2);
      }
      aoiExplosionRecords.set(explosion, bytes);
    }
    bytes.writeUInt16LE(explosion.endsAtMs - elapsedMs, 8);
    return bytes;
  });
  return { alive, records, states, stateBytes, bombRecords, explosionRecords,
    scratch: Buffer.allocUnsafe(1024), stateSlots: [], knockoutFlags: new Uint8Array(players.length) };
}

// One version 9 frame. snapshot.players is the recipient's view of every player in roster order: the match sections
// need the whole roster, while the frame carries the players in `slots` (ascending roster slots), the knockout records
// of the knocked-out ones in `knockoutSlots`, the bombs at `bombIndexes` and the explosions at `explosionIndexes` of
// `shared` (from encodeAoiTick), and snapshot.healCooldowns. The alive mask tells the client that the other carried
// knocked-out players have zero hearts. map is { tiles } for a full map or { baseTick, changes: [index, tile][] };
// cells is the map's width * height. matchSections can pass encodeMatchSections(snapshot, rosterSlots, AOI_VERSION)
// when several frames share them.
export function encodeAoiSnapshot(snapshot, rosterSlots, map, cells, shared,
  { fullEntityState, freeMove = false, slots, knockoutSlots, bombIndexes, explosionIndexes, skills = false,
    matchSections = encodeMatchSections(snapshot, rosterSlots, AOI_VERSION) }) {
  const { tick, ackSeq, players, healCooldowns } = snapshot;
  const { stateSlots, knockoutFlags } = shared;
  stateSlots.length = 0;
  knockoutFlags.fill(0);
  for (const slot of knockoutSlots) knockoutFlags[slot] = 1;
  for (const slot of slots) {
    if (shared.stateBytes[slot] === AOI_STATE_BYTES || knockoutFlags[slot]) stateSlots.push(slot);
  }
  const wide = cells > AOI_SMALL_MAP_CELLS;
  const full = typeof map.tiles === 'string';
  const entryBytes = wide ? 5 : 3;
  const tileCount = full ? map.tiles.length : map.changes.length;
  // Reserve the upper bound for sparse combat and trailer entries. Reuse the scratch area
  // across clients, then copy only the written prefix so queued socket writes own their bytes.
  const capacity = AOI_HEADER_BYTES + shared.alive.length + slots.length * (PLAYER_BYTES + AOI_STATE_BYTES +
    KNOCKOUT_BYTES + POWER_UP_BYTES + CURSE_BYTES + (skills ? SKILL_BYTES : 0)) + 10 + tileCount * (full ? 1 : entryBytes) +
    6 + bombIndexes.length * AOI_BOMB_BYTES + 4 + healCooldowns.length * 6;
  let required = capacity;
  for (const index of explosionIndexes) required += shared.explosionRecords[index].length;
  for (const section of matchSections) required += section.length;
  if (shared.scratch.length < required) shared.scratch = Buffer.allocUnsafe(required);
  const bytes = shared.scratch;
  bytes[0] = AOI_VERSION;
  bytes.writeUInt32LE(tick, 1);
  bytes.writeBigUInt64LE(BigInt(ackSeq), 5);
  bytes[13] = (fullEntityState ? 1 : 0) | (snapshot.result ? 2 : 0) | (freeMove ? 4 : 0) | (skills ? AOI_SKILLS : 0);
  bytes[14] = slots.length;
  let offset = AOI_HEADER_BYTES + shared.alive.copy(bytes, AOI_HEADER_BYTES);
  // Both layouts can be requested in one tick. Share each across all its recipients.
  if (freeMove) shared.freeRecords ??= encodePlayers(players, rosterSlots, true);
  const records = freeMove ? shared.freeRecords : shared.records;
  for (const slot of slots) offset += records.copy(bytes, offset, slot * PLAYER_BYTES, (slot + 1) * PLAYER_BYTES);
  bytes[offset] = full ? 1 : 0;
  bytes.writeUInt32LE(full ? tick : map.baseTick, offset + 1);
  if (wide) bytes.writeUInt32LE(tileCount, offset + 5);
  else bytes.writeUInt16LE(tileCount, offset + 5);
  offset += wide ? 9 : 7;
  if (full) {
    offset += bytes.write(map.tiles, offset, 'ascii');
  } else {
    for (const [index, tile] of map.changes) {
      if (wide) bytes.writeUInt32LE(index, offset);
      else bytes.writeUInt16LE(index, offset);
      bytes[offset + entryBytes - 1] = tile.charCodeAt(0);
      offset += entryBytes;
    }
  }
  bytes.writeUInt16LE(bombIndexes.length, offset);
  offset += 2;
  for (const index of bombIndexes) {
    offset += shared.bombRecords.copy(bytes, offset, index * AOI_BOMB_BYTES, (index + 1) * AOI_BOMB_BYTES);
  }
  bytes.writeUInt16LE(explosionIndexes.length, offset);
  offset += 2;
  for (const index of explosionIndexes) offset += shared.explosionRecords[index].copy(bytes, offset);
  bytes.writeUInt16LE(stateSlots.length, offset);
  offset += 2;
  for (const slot of stateSlots) {
    const at = slot * (AOI_STATE_BYTES + KNOCKOUT_BYTES);
    offset += shared.states.copy(bytes, offset, at, at + shared.stateBytes[slot]);
  }
  for (const section of matchSections) offset += section.copy(bytes, offset);
  let count = 0;
  for (const slot of slots) {
    if (!players[slot].powerUps) continue;
    writePowerUp(bytes, offset, slot, players[slot].powerUps);
    offset += POWER_UP_BYTES;
    count++;
  }
  bytes[offset++] = count;
  for (const tile of healCooldowns) {
    bytes.writeUInt16LE(tile.x, offset);
    bytes.writeUInt16LE(tile.y, offset + 2);
    bytes.writeUInt16LE(tile.remainingMs, offset + 4);
    offset += 6;
  }
  bytes.writeUInt16LE(healCooldowns.length, offset);
  offset += 2;
  count = 0;
  for (const slot of slots) {
    if (!players[slot].curse) continue;
    writeCurse(bytes, offset, slot, players[slot].curse);
    offset += CURSE_BYTES;
    count++;
  }
  bytes[offset++] = count;
  if (skills) {
    count = 0;
    for (const slot of slots) {
      if (!players[slot].skill) continue;
      writeSkill(bytes, offset, slot, players[slot].skill, rosterSlots, players[slot]);
      offset += SKILL_BYTES;
      count++;
    }
    bytes[offset++] = count;
  }
  return Buffer.from(bytes.subarray(0, offset));
}
