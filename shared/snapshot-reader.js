// Shared by the standalone browser smoke page and the Node.js load-test client.
function readBlasts(view, section, end, map, bomb) {
  if (section.offset + 2 > end) return null;
  const count = view.getUint16(section.offset, true);
  section.offset += 2;
  const entries = [];
  for (let i = 0; i < count; i++) {
    const offset = section.offset;
    if (offset + 13 > end) return null;
    const id = view.getUint32(offset, true);
    const x = view.getUint16(offset + 4, true), y = view.getUint16(offset + 6, true);
    const remaining = view.getUint16(offset + 8, true);
    const duration = view.getUint16(offset + 10, true);
    const count = view.getUint8(offset + 12);
    section.offset += 13;
    if (!id || x >= map.width || y >= map.height || !remaining || remaining > duration ||
        !count || section.offset + count * 4 > end) return null;
    const cells = [];
    for (let j = 0; j < count; j++) {
      const x = view.getUint16(section.offset, true), y = view.getUint16(section.offset + 2, true);
      if (x >= map.width || y >= map.height) return null;
      cells.push({ x, y });
      section.offset += 4;
    }
    entries.push(bomb
      ? { bombId: id, x, y, fuseRemainingMs: remaining, fuseDurationMs: duration, blastCells: cells }
      : { explosionId: id, x, y, remainingMs: remaining, durationMs: duration, cells });
  }
  return entries;
}

function readPlayerStates(view, offset, end, tick, roster, playersBySlot, collapse) {
  if (offset + 2 > end) return false;
  const count = view.getUint16(offset, true);
  offset += 2;
  const seen = new Set();
  for (let i = 0; i < count; i++) {
    if (offset + 10 > end) return false;
    const slot = view.getUint8(offset);
    const player = playersBySlot.get(slot);
    const hp = view.getUint8(offset + 1);
    const invulnerableUntilMs = Number(view.getBigUint64(offset + 2, true));
    if (!player || seen.has(slot) || hp > 3 || !Number.isSafeInteger(invulnerableUntilMs)) return false;
    seen.add(slot);
    Object.assign(player, { hp, invulnerableUntilMs });
    offset += 10;
    if (hp === 0) {
      if (offset + 9 > end) return false;
      const knockoutTick = view.getUint32(offset, true), bombId = view.getUint32(offset + 4, true);
      const slot = view.getUint8(offset + 8);
      const owner = roster[slot];
      if (knockoutTick > tick) return false;
      if (collapse && !bombId && slot === 255) {
        player.knockout = { cause: 'collapse', tick: knockoutTick };
      } else {
        if (!owner || !bombId) return false;
        player.knockout = { cause: 'bomb', tick: knockoutTick, bombId,
          ownerPlayerId: owner.playerId, ownerSquadId: owner.squadId };
      }
      offset += 9;
    }
  }
  return offset === end;
}

function decodeBinarySnapshot(bytes, match) {
  const { matchId, roster, map } = match;
  const view = new DataView(bytes);
  const facings = ['up', 'down', 'left', 'right'];
  const headerBytes = 14, playerBytes = 6, mapHeaderBytes = 9, entityBytes = 6;
  if (view.byteLength < headerBytes + mapHeaderBytes + entityBytes) return null;
  const version = view.getUint8(0);
  if (version < 1 || version > 7) return null;
  const collapse = version >= 2;
  const ranked = version >= 3;
  const hasStandings = version >= 4;
  const hasPowerUps = version >= 5;
  const hasCurses = version >= 7;
  // Version 7 ends with active Mischief Skull curses (#322): 4 bytes a player, then a u8 count.
  const curseCount = hasCurses ? view.getUint8(view.byteLength - 1) : 0;
  const curseStart = view.byteLength - (hasCurses ? 1 + curseCount * 4 : 0);
  if (curseStart < (version >= 6 ? 2 : 1)) return null;
  // Before that, version 6 ends with the healing tile cooldowns (#144): 6 bytes a tile, then a u16 count.
  const healCount = version >= 6 ? view.getUint16(curseStart - 2, true) : 0;
  const healStart = curseStart - (version >= 6 ? 2 + healCount * 6 : 0);
  if (healStart < 1) return null;
  // Before that, version 5 and later end with the power-up section: 5 bytes a player, then their count.
  const powerUpCount = hasPowerUps ? view.getUint8(healStart - 1) : 0;
  const powerUpBytes = hasPowerUps ? powerUpCount * 5 + 1 : 0;
  // >=: the standing count sits in the byte before this section, so it must exist (#234 review).
  if (powerUpBytes >= healStart) return null;
  const powerUpStart = healStart - powerUpBytes;
  const standingCount = hasStandings ? view.getUint8(powerUpStart - 1) : 0;
  const combatEnd = powerUpStart - (hasStandings ? 13 + standingCount * 2 : ranked ? 12 : collapse ? 11 : 0);
  if (combatEnd < headerBytes + mapHeaderBytes + entityBytes) return null;
  const count = view.getUint8(13);
  const tick = view.getUint32(1, true);
  const ackSeq = Number(view.getBigUint64(5, true));
  const mapOffset = headerBytes + count * playerBytes;
  const dataOffset = mapOffset + mapHeaderBytes;
  if (!Number.isSafeInteger(ackSeq) || count > roster.length || dataOffset + entityBytes > combatEnd) return null;
  const mode = view.getUint8(mapOffset);
  const mapBaseTick = view.getUint32(mapOffset + 1, true);
  const tileCount = view.getUint32(mapOffset + 5, true);
  const cells = map.width * map.height;
  const entityOffset = dataOffset + tileCount * (mode === 1 ? 1 : 5);
  if (mode > 1 || mapBaseTick > tick || tileCount > cells || entityOffset + entityBytes > combatEnd) return null;

  const players = [], playersBySlot = new Map();
  for (let i = 0; i < count; i++) {
    const offset = headerBytes + i * playerBytes;
    const slot = view.getUint8(offset);
    const x = view.getUint16(offset + 1, true), y = view.getUint16(offset + 3, true);
    const facing = facings[view.getUint8(offset + 5)];
    if (!roster[slot] || playersBySlot.has(slot) || x >= map.width || y >= map.height || !facing) return null;
    const { playerId, squadId } = roster[slot];
    const player = { playerId, squadId, x, y, facing, hp: 3, invulnerableUntilMs: 0 };
    players.push(player);
    playersBySlot.set(slot, player);
  }

  const section = { offset: entityOffset };
  const bombs = readBlasts(view, section, combatEnd, map, true);
  const explosions = readBlasts(view, section, combatEnd, map, false);
  if (!bombs || !explosions || !readPlayerStates(view, section.offset, combatEnd, tick, roster, playersBySlot, collapse)) return null;
  const snapshot = { type: 'snapshot', matchId, tick, ackSeq, players, bombs, explosions, mapBaseTick };
  if (mode === 1) {
    const tiles = new TextDecoder().decode(new Uint8Array(bytes, dataOffset, tileCount));
    if (tileCount !== cells || mapBaseTick !== tick || tiles.length !== tileCount ||
        (hasCurses ? /[^.#+~brskphdxtwfc]/ : hasPowerUps ? /[^.#+~brskphdxtwf]/ : collapse ? /[^.#+~]/ : /[^.#+]/).test(tiles)) return null;
    snapshot.fullTiles = tiles;
  } else {
    const changes = new Map();
    const allowedTiles = hasCurses ? '.#+~brskphdxtwfc' : hasPowerUps ? '.#+~brskphdxtwf' : collapse ? '.#+~' : '.#+';
    for (let i = 0; i < tileCount; i++) {
      const offset = dataOffset + i * 5;
      const index = view.getUint32(offset, true);
      const tile = String.fromCharCode(view.getUint8(offset + 4));
      if (index >= cells || changes.has(index) || !allowedTiles.includes(tile)) return null;
      changes.set(index, tile);
    }
    snapshot.tileChanges = changes;
  }
  if (!collapse) return snapshot;
  const currentInset = view.getUint16(combatEnd + 4, true);
  const nextInset = view.getUint16(combatEnd + 6, true);
  const finalStage = view.getUint8(combatEnd + 8);
  const reason = view.getUint8(combatEnd + 9);
  const slot = view.getUint8(combatEnd + 10);
  if (finalStage > 1 || reason > 3 || (slot === 255 ? reason === 1 : !roster[slot] || !reason || (!ranked && reason !== 1)) ||
      (nextInset === 0 ? currentInset !== 0 : currentInset >= nextInset || nextInset * 2 >= Math.min(map.width, map.height))) return null;
  snapshot.remainingMs = view.getUint32(combatEnd, true);
  snapshot.finalStage = finalStage === 1;
  if (nextInset) snapshot.collapseWarning = { currentInset, nextInset };
  if (reason) snapshot.result = { winnerSquadId: slot === 255 ? null : roster[slot].squadId,
    reason: [null, 'last_squad', 'all_eliminated', 'time_limit'][reason] };
  if (ranked) {
    const rank = view.getUint8(combatEnd + 11);
    if (reason ? !rank || rank > roster.length : rank !== 0) return null;
    if (reason) snapshot.squadRank = rank;
  }
  if (hasStandings) {
    if (reason ? !standingCount || standingCount > roster.length : standingCount !== 0) return null;
    if (reason) {
      const standings = [];
      const seenSquads = new Set();
      for (let i = 0; i < standingCount; i++) {
        const memberSlot = view.getUint8(combatEnd + 12 + i * 2);
        const entryRank = view.getUint8(combatEnd + 13 + i * 2);
        const member = roster[memberSlot];
        if (!member || !entryRank || entryRank > roster.length || seenSquads.has(member.squadId)) return null;
        seenSquads.add(member.squadId);
        standings.push({ squadId: member.squadId, rank: entryRank });
      }
      snapshot.standings = standings;
    }
  }
  if (hasPowerUps) {
    const seen = new Set();
    for (let i = 0; i < powerUpCount; i++) {
      const offset = powerUpStart + i * 5;
      const player = playersBySlot.get(view.getUint8(offset));
      const flags = view.getUint8(offset + 4);
      // Bombs and range start at 1, so 0 is malformed, as in the client's snapshot_codec.gd.
      // Flags bits 0-3 (kick, shield, remote, pierce), bit 4 (bombPass, #318), bit 5 (throwGlove, #319) and bit 6 (fastFuse, #320) are valid.
      if (!player || seen.has(player) || (flags & ~0x7f) !== 0 || view.getUint8(offset + 1) === 0 || view.getUint8(offset + 2) === 0) return null;
      seen.add(player);
      player.powerUps = { bombs: view.getUint8(offset + 1), range: view.getUint8(offset + 2), speed: view.getUint8(offset + 3),
        kick: (flags & 1) === 1, shield: (flags & 2) === 2, remote: (flags & 4) === 4, pierce: (flags & 8) === 8,
        bombPass: (flags & 16) === 16, throwGlove: (flags & 32) === 32, fastFuse: (flags & 64) === 64 };
    }
  }
  if (version >= 6) {
    const healCooldowns = [];
    for (let i = 0; i < healCount; i++) {
      const offset = healStart + i * 6;
      const x = view.getUint16(offset, true), y = view.getUint16(offset + 2, true);
      const remainingMs = view.getUint16(offset + 4, true);
      if (x >= map.width || y >= map.height || !remainingMs) return null;
      healCooldowns.push({ x, y, remainingMs });
    }
    snapshot.healCooldowns = healCooldowns;
  }
  if (hasCurses) {
    const curseTypes = [null, 'reverse', 'slow', 'no_bomb', 'auto_bomb'];
    const seen = new Set();
    for (let i = 0; i < curseCount; i++) {
      const offset = curseStart + i * 4;
      const player = playersBySlot.get(view.getUint8(offset));
      const curseType = curseTypes[view.getUint8(offset + 1)];
      const remainingMs = view.getUint16(offset + 2, true);
      if (!player || seen.has(player) || !curseType || !remainingMs) return null;
      seen.add(player);
      player.curse = { type: curseType, remainingMs };
    }
  }
  return snapshot;
}

function applySnapshotMap(map, snapshot, appliedTick) {
  if (snapshot.fullTiles !== undefined) map.tiles = Array.from(snapshot.fullTiles);
  if (!map.tiles || snapshot.mapBaseTick > appliedTick && snapshot.fullTiles === undefined) return false;
  for (const [index, tile] of snapshot.tileChanges ?? []) map.tiles[index] = tile;
  return true;
}

if (typeof module === 'undefined') globalThis.KeystoneSnapshots = { decodeBinarySnapshot, applySnapshotMap };
else module.exports = { decodeBinarySnapshot, applySnapshotMap };
