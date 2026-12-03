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

const SNAPSHOT_VERSION = 1;
const HEADER_BYTES = 14;
const MAP_HEADER_BYTES = 9;
const EMPTY_ENTITY_COUNTS = Buffer.alloc(6);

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
      states.writeUInt32LE(player.knockout.bombId, offset + 4);
      states.writeUInt8(rosterSlots.get(player.knockout.ownerPlayerId), offset + 8);
      offset += 9;
    }
  }
  return Buffer.concat([
    encodeBlasts(bombs, 'bombId', 'fuseRemainingMs', 'fuseDurationMs', 'blastCells'),
    encodeBlasts(explosions, 'explosionId', 'remainingMs', 'durationMs', 'cells'),
    states
  ]);
}

export function encodeSnapshot({ tick, ackSeq, players }, rosterSlots, map, playerBytes = encodePlayers(players, rosterSlots), combatBytes = EMPTY_ENTITY_COUNTS) {
  const header = Buffer.alloc(HEADER_BYTES);

  header.writeUInt8(SNAPSHOT_VERSION, 0);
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

  return Buffer.concat([header, playerBytes, mapHeader, mapBytes, combatBytes]);
}
