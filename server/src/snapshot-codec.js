import { CURSE_TYPES } from './power-ups.js';

const FACINGS = ['up', 'down', 'left', 'right'];
const PLAYER_BYTES = 6;

export function encodePlayers(players, rosterSlots) {
  const bytes = Buffer.alloc(players.length * PLAYER_BYTES);

  for (const [index, player] of players.entries()) {
    const offset = index * PLAYER_BYTES;
    const slot = rosterSlots.get(player.playerId);
    const facing = FACINGS.indexOf(player.facing);

    if (slot === undefined || facing < 0) {
      throw new Error('Invalid snapshot player');
    }

    bytes.writeUInt8(slot, offset);
    bytes.writeUInt16LE(player.x, offset + 1);
    bytes.writeUInt16LE(player.y, offset + 3);
    bytes.writeUInt8(facing, offset + 5);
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

// Version 5: every player whose power-ups differ from the start, then the count of them as the last byte.
export function encodePowerUps(players, rosterSlots) {
  const changed = players.filter(player => player.powerUps);
  const bytes = Buffer.alloc(changed.length * POWER_UP_BYTES + 1);
  for (const [index, { playerId, powerUps }] of changed.entries()) {
    const offset = index * POWER_UP_BYTES;
    bytes[offset] = rosterSlots.get(playerId);
    bytes[offset + 1] = powerUps.bombs;
    bytes[offset + 2] = powerUps.range;
    bytes[offset + 3] = powerUps.speed;
    bytes[offset + 4] = (powerUps.kick ? 1 : 0) | (powerUps.shield ? 2 : 0) | (powerUps.remote ? 4 : 0) |
      (powerUps.pierce ? 8 : 0) | (powerUps.bombPass ? 16 : 0) | (powerUps.throwGlove ? 32 : 0) | (powerUps.fastFuse ? 64 : 0);
  }
  bytes[bytes.length - 1] = changed.length;
  return bytes;
}

// Version 7 (#322): every player with an active Mischief Skull curse, then the count as the last byte.
export function encodeCurses(players, rosterSlots) {
  const cursed = players.filter(player => player.curse);
  const bytes = Buffer.alloc(cursed.length * CURSE_BYTES + 1);
  for (const [index, { playerId, curse }] of cursed.entries()) {
    const offset = index * CURSE_BYTES;
    const slot = rosterSlots.get(playerId);
    const curseId = CURSE_TYPES.indexOf(curse.type) + 1;
    if (slot === undefined || curseId <= 0 || !Number.isSafeInteger(curse.remainingMs) || curse.remainingMs < 1 || curse.remainingMs > 65535) {
      throw new Error('Invalid snapshot curse');
    }
    bytes[offset] = slot;
    bytes[offset + 1] = curseId;
    bytes.writeUInt16LE(curse.remainingMs, offset + 2);
  }
  bytes[bytes.length - 1] = cursed.length;
  return bytes;
}

export function encodeSnapshot(snapshot, rosterSlots, map,
  playerBytes = encodePlayers(snapshot.players, rosterSlots), combatBytes = EMPTY_ENTITY_COUNTS, version = 1) {
  const { tick, ackSeq, players, remainingMs, finalStage, collapseWarning, result, squadRank, standings, healCooldowns } = snapshot;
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
    sections.push(state);
    if (version === 3) {
      sections.push(Buffer.from([squadRank ?? 0]));
    } else if (version >= 4) {
      const entries = result ? (standings ?? []) : [];
      const rankSection = Buffer.alloc(1 + entries.length * 2 + 1);
      rankSection[0] = squadRank ?? 0;
      const squadSlots = new Map();
      for (const player of players) {
        if (!squadSlots.has(player.squadId)) squadSlots.set(player.squadId, rosterSlots.get(player.playerId));
      }
      for (const [index, entry] of entries.entries()) {
        const slot = squadSlots.get(entry.squadId);
        if (slot === undefined) throw new Error('Invalid snapshot standing');
        rankSection[1 + index * 2] = slot;
        rankSection[2 + index * 2] = entry.rank;
      }
      rankSection[rankSection.length - 1] = entries.length;
      sections.push(rankSection);
    }
    if (version >= 5) sections.push(encodePowerUps(players, rosterSlots));
    if (version >= 6) {
      // Healing tile cooldowns (#144), read from the end like the standings: entries, then a trailing count.
      const cooldowns = healCooldowns ?? [];
      const heal = Buffer.alloc(cooldowns.length * 6 + 2);
      for (const [index, { x, y, remainingMs: healMs }] of cooldowns.entries()) {
        heal.writeUInt16LE(x, index * 6);
        heal.writeUInt16LE(y, index * 6 + 2);
        heal.writeUInt16LE(healMs, index * 6 + 4);
      }
      heal.writeUInt16LE(cooldowns.length, heal.length - 2);
      sections.push(heal);
    }
    if (version >= 7) sections.push(encodeCurses(players, rosterSlots));
  }
  return Buffer.concat(sections);
}
