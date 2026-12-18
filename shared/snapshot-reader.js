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

// Version 9 (#366) bombs: 13 bytes each, with the blast range and pierce flag instead of the blast cells.
function readAoiBombs(view, section, end, map) {
  if (section.offset + 2 > end) return null;
  const count = view.getUint16(section.offset, true);
  section.offset += 2;
  const bombs = [];
  for (let i = 0; i < count; i++) {
    const offset = section.offset;
    if (offset + 13 > end) return null;
    const bombId = view.getUint32(offset, true);
    const x = view.getUint16(offset + 4, true), y = view.getUint16(offset + 6, true);
    const fuseRemainingMs = view.getUint16(offset + 8, true), fuseDurationMs = view.getUint16(offset + 10, true);
    const rangeAndFlags = view.getUint8(offset + 12);
    if (!bombId || x >= map.width || y >= map.height || !fuseRemainingMs || fuseRemainingMs > fuseDurationMs ||
        (rangeAndFlags & 0x80)) return null;
    bombs.push({ bombId, x, y, fuseRemainingMs, fuseDurationMs, blastRange: rangeAndFlags & 0x3f,
      pierce: (rangeAndFlags & 0x40) !== 0 });
    section.offset += 13;
  }
  return bombs;
}

// Version 9 explosions: the cells are signed byte offsets from the origin.
function readAoiExplosions(view, section, end, map) {
  if (section.offset + 2 > end) return null;
  const count = view.getUint16(section.offset, true);
  section.offset += 2;
  const explosions = [];
  for (let i = 0; i < count; i++) {
    const offset = section.offset;
    if (offset + 13 > end) return null;
    const explosionId = view.getUint32(offset, true);
    const x = view.getUint16(offset + 4, true), y = view.getUint16(offset + 6, true);
    const remainingMs = view.getUint16(offset + 8, true), durationMs = view.getUint16(offset + 10, true);
    const cellCount = view.getUint8(offset + 12);
    section.offset += 13;
    if (!explosionId || x >= map.width || y >= map.height || !remainingMs || remainingMs > durationMs || !cellCount ||
        section.offset + cellCount * 2 > end) return null;
    const cells = [];
    for (let j = 0; j < cellCount; j++) {
      const cellX = x + view.getInt8(section.offset), cellY = y + view.getInt8(section.offset + 1);
      if (cellX < 0 || cellY < 0 || cellX >= map.width || cellY >= map.height) return null;
      cells.push({ x: cellX, y: cellY });
      section.offset += 2;
    }
    explosions.push({ explosionId, x, y, remainingMs, durationMs, cells });
  }
  return explosions;
}

// Version 9 player combat states: 4 bytes, with the invulnerability left in ms instead of its deadline. Carried players
// already have their hearts from the alive mask: 3, or 0 for the knocked out. An entry with zero hearts carries the
// knockout record, and only a knocked-out player can have one.
function readAoiPlayerStates(view, offset, end, tick, elapsedMs, roster, playersBySlot, aliveSlots) {
  if (offset + 2 > end) return false;
  const count = view.getUint16(offset, true);
  offset += 2;
  const seen = new Set();
  for (let i = 0; i < count; i++) {
    if (offset + 4 > end) return false;
    const slot = view.getUint8(offset);
    const player = playersBySlot.get(slot);
    const hp = view.getUint8(offset + 1);
    const invulnerableMs = view.getUint16(offset + 2, true);
    if (!player || seen.has(slot) || hp > 3 || (hp > 0) !== aliveSlots.has(slot)) return false;
    seen.add(slot);
    Object.assign(player, { hp, invulnerableUntilMs: invulnerableMs ? elapsedMs + invulnerableMs : 0 });
    offset += 4;
    if (hp === 0) {
      if (offset + 9 > end || invulnerableMs) return false;
      const knockoutTick = view.getUint32(offset, true), bombId = view.getUint32(offset + 4, true);
      const owner = roster[view.getUint8(offset + 8)];
      if (knockoutTick > tick) return false;
      if (!bombId && view.getUint8(offset + 8) === 255) {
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

const UNITS_PER_TILE = 240;

function tileOf(units) {
  return Math.floor((units + UNITS_PER_TILE / 2) / UNITS_PER_TILE);
}

function decodeBinarySnapshot(bytes, match, localPlayerId = match.localPlayerId) {
  const { matchId, roster, map } = match;
  const view = new DataView(bytes);
  const facings = ['up', 'down', 'left', 'right'];
  if (!view.byteLength) return null;
  const version = view.getUint8(0);
  if (version < 1 || version > 9) return null;
  // Version 9 (#366) adds a flags byte and the alive mask to the header, and on maps of up to 65,535 cells
  // shortens the tile count to a u16 and each delta entry to 3 bytes.
  const aoi = version === 9;
  const maskBytes = aoi ? Math.ceil(roster.length / 8) : 0;
  const wide = map.width * map.height > 0xffff;
  const headerBytes = aoi ? 15 + maskBytes : 14, playerBytes = 6, entityBytes = 6;
  const mapHeaderBytes = aoi && !wide ? 7 : 9, deltaBytes = aoi && !wide ? 3 : 5;
  if (view.byteLength < headerBytes + mapHeaderBytes + entityBytes) return null;
  const collapse = version >= 2;
  const ranked = version >= 3;
  const hasStandings = version >= 4;
  const hasPowerUps = version >= 5;
  const hasCurses = version >= 7;
  // A version 9 frame with header flag 8 ends with class skills (#430): 8 bytes a player, then a u8 count.
  const hasSkills = aoi && (view.getUint8(13) & 8) !== 0;
  const skillCount = hasSkills ? view.getUint8(view.byteLength - 1) : 0;
  const skillStart = view.byteLength - (hasSkills ? 1 + skillCount * 8 : 0);
  if (skillStart < 1) return null;
  // Version 7 ends with active Mischief Skull curses (#322): 4 bytes a player, then a u8 count.
  const curseCount = hasCurses ? view.getUint8(skillStart - 1) : 0;
  const curseStart = skillStart - (hasCurses ? 1 + curseCount * 4 : 0);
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
  const count = view.getUint8(aoi ? 14 : 13);
  const tick = view.getUint32(1, true);
  const ackSeq = Number(view.getBigUint64(5, true));
  const mapOffset = headerBytes + count * playerBytes;
  const dataOffset = mapOffset + mapHeaderBytes;
  if (!Number.isSafeInteger(ackSeq) || count > roster.length || dataOffset + entityBytes > combatEnd) return null;
  const flags = aoi ? view.getUint8(13) : 0;
  const freeMove = version === 8 || (flags & 4) !== 0;
  const aliveIds = [], aliveSlots = new Set();
  if (aoi) {
    // Only fullEntityState, hasResult and freeMove are defined.
    if (!count || flags & ~15) return null;
    for (let slot = 0; slot < maskBytes * 8; slot++) {
      if (!(view.getUint8(15 + (slot >> 3)) & (1 << (slot & 7)))) continue;
      if (slot >= roster.length) return null;
      aliveIds.push(roster[slot].playerId);
      aliveSlots.add(slot);
    }
  }
  const mode = view.getUint8(mapOffset);
  const mapBaseTick = view.getUint32(mapOffset + 1, true);
  const tileCount = mapHeaderBytes === 7 ? view.getUint16(mapOffset + 5, true) : view.getUint32(mapOffset + 5, true);
  const cells = map.width * map.height;
  const entityOffset = dataOffset + tileCount * (mode === 1 ? 1 : deltaBytes);
  if (mode > 1 || mapBaseTick > tick || tileCount > cells || entityOffset + entityBytes > combatEnd) return null;

  const players = [], playersBySlot = new Map();
  for (let i = 0; i < count; i++) {
    const offset = headerBytes + i * playerBytes;
    const slot = view.getUint8(offset);
    const x = view.getUint16(offset + 1, true), y = view.getUint16(offset + 3, true);
    const playerFlags = view.getUint8(offset + 5);
    if (!roster[slot] || playersBySlot.has(slot) || playerFlags & ~(freeMove ? 15 : 3)) return null;
    const { playerId, squadId } = roster[slot];
    const player = { playerId, squadId, x, y, facing: facings[playerFlags & 3],
      hp: !aoi || aliveSlots.has(slot) ? 3 : 0, invulnerableUntilMs: 0 };
    if (freeMove) {
      if (x > (map.width - 1) * UNITS_PER_TILE || y > (map.height - 1) * UNITS_PER_TILE) return null;
      Object.assign(player, { px: x, py: y, x: tileOf(x), y: tileOf(y),
        moving: Boolean(playerFlags & 4), pushing: Boolean(playerFlags & 8) });
    } else if (x >= map.width || y >= map.height) return null;
    players.push(player);
    playersBySlot.set(slot, player);
  }

  if (aoi && localPlayerId !== undefined && !players.some(player => player.playerId === localPlayerId)) return null;

  const section = { offset: entityOffset };
  // The JSON elapsedMs of this tick, for version 9's invulnerability times.
  const elapsedMs = Math.floor(tick * 1000 / (match.tickRateHz ?? 20));
  const bombs = aoi ? readAoiBombs(view, section, combatEnd, map) : readBlasts(view, section, combatEnd, map, true);
  const explosions = aoi ? readAoiExplosions(view, section, combatEnd, map) : readBlasts(view, section, combatEnd, map, false);
  if (!bombs || !explosions || !(aoi
    ? readAoiPlayerStates(view, section.offset, combatEnd, tick, elapsedMs, roster, playersBySlot, aliveSlots)
    : readPlayerStates(view, section.offset, combatEnd, tick, roster, playersBySlot, collapse))) return null;
  const snapshot = { type: 'snapshot', matchId, tick, ackSeq, players, bombs, explosions, mapBaseTick };
  if (aoi) Object.assign(snapshot, { aoi: true, fullEntityState: (flags & 1) === 1, aliveMask: new Uint8Array(bytes, 15, maskBytes).slice(), aliveIds, aliveCount: aliveIds.length });
  if (mode === 1) {
    const tiles = new TextDecoder().decode(new Uint8Array(bytes, dataOffset, tileCount));
    if (tileCount !== cells || mapBaseTick !== tick || tiles.length !== tileCount ||
        (hasCurses ? /[^.#+~brskphdxtwfc]/ : hasPowerUps ? /[^.#+~brskphdxtwf]/ : collapse ? /[^.#+~]/ : /[^.#+]/).test(tiles)) return null;
    snapshot.fullTiles = tiles;
  } else {
    const changes = new Map();
    const allowedTiles = hasCurses ? '.#+~brskphdxtwfc' : hasPowerUps ? '.#+~brskphdxtwf' : collapse ? '.#+~' : '.#+';
    for (let i = 0; i < tileCount; i++) {
      const offset = dataOffset + i * deltaBytes;
      const index = deltaBytes === 3 ? view.getUint16(offset, true) : view.getUint32(offset, true);
      const tile = String.fromCharCode(view.getUint8(offset + deltaBytes - 1));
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
  if (aoi && Boolean(flags & 2) !== Boolean(reason)) return null;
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
  if (hasSkills) {
    const states = [null, 'armed', 'flying', 'hidden', 'riding', 'holding'];
    const seen = new Set();
    for (let i = 0; i < skillCount; i++) {
      const offset = skillStart + i * 8;
      const player = playersBySlot.get(view.getUint8(offset));
      const flags = view.getUint8(offset + 1);
      const state = states[flags & 0x7f];
      if (!player || seen.has(player) || state === undefined) return null;
      seen.add(player);
      const skill = { readyInMs: view.getUint16(offset + 2, true) };
      if (state) {
        skill.state = state;
        skill.stateMs = view.getUint16(offset + 4, true);
        const a = view.getUint8(offset + 6), b = view.getUint8(offset + 7);
        if (state === 'riding') skill.hostPlayerId = roster[a]?.playerId ?? 0;
        if (state === 'holding') skill.held = a;
        if (state === 'flying') {
          skill.x = player.x + view.getInt8(offset + 6);
          skill.y = player.y + view.getInt8(offset + 7);
        }
      }
      if (flags & 0x80) skill.shield = true;
      player.skill = skill;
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

// Version 9 (#366) leaves out what a client already has. This keeps it between frames, as the Godot client does
// (SnapshotCodec.keep_aoi_entities), and fills it back into a decoded version 9 snapshot:
// - knocked-out players who are not ghosts stay where they fell, so they are kept;
// - squadmates, living or ghosts, are kept between their updates while the alive mask lists them or they are ghosts;
// - every other player is only there while the frame carries them;
// - each knockout record arrives until acknowledged, and is kept for the frames that carry the player without it;
// - explosions arrive once and are kept until their time runs out.
// kept starts as {} for each match. squadId is the recipient's squad. ghostModes maps playerId to the mode in the latest
// ghost_state. Frames with fullEntityState replace what was kept. Returns the snapshot with players and explosions filled in.
function keepAoiEntities(kept, snapshot, { localPlayerId, squadId, ghostModes = new Map(), elapsedMs } = {}) {
  if (!snapshot.aoi) return snapshot;
  if (!snapshot.players.length ||
      (localPlayerId !== undefined && !snapshot.players.some(player => player.playerId === localPlayerId))) return null;
  const nowMs = elapsedMs ?? snapshot.elapsedMs ?? snapshot.tick * 50;
  if (snapshot.fullEntityState || !kept.players) {
    kept.players = new Map();
    kept.knockouts = new Map();
    kept.explosions = new Map();
  }
  const alive = new Set(snapshot.aliveIds);
  const present = new Set();
  const players = snapshot.players.map(player => {
    if (player.knockout) kept.knockouts.set(player.playerId, player.knockout);
    else if (player.hp === 0 && kept.knockouts.has(player.playerId)) player = { ...player, knockout: kept.knockouts.get(player.playerId) };
    present.add(player.playerId);
    kept.players.set(player.playerId, { ...player, keptAtMs: nowMs });
    return player;
  });
  for (const [playerId, record] of kept.players) {
    if (present.has(playerId)) continue;
    const ghost = ghostModes.get(playerId) === 'ghost';
    const squadmate = record.squadId === squadId;
    const keep = record.hp > 0 ? squadmate && alive.has(playerId) : !ghost || squadmate;
    if (!keep) {
      kept.players.delete(playerId);
      continue;
    }
    // A skill only shows on players in the frame (#430): a kept one would be out of date.
    const { keptAtMs, skill, ...player } = record;
    // A kept curse keeps counting down.
    if (player.curse) {
      const remainingMs = player.curse.remainingMs - (nowMs - keptAtMs);
      if (remainingMs > 0) player.curse = { ...player.curse, remainingMs };
      else delete player.curse;
    }
    players.push(player);
  }
  for (const explosion of snapshot.explosions) {
    kept.explosions.set(explosion.explosionId, { ...explosion, endsAtMs: nowMs + explosion.remainingMs });
  }
  const explosions = [];
  for (const [explosionId, { endsAtMs, ...explosion }] of kept.explosions) {
    if (endsAtMs <= nowMs) kept.explosions.delete(explosionId);
    else explosions.push({ ...explosion, remainingMs: endsAtMs - nowMs });
  }
  return { ...snapshot, players, explosions, knockedOutPlayers: players.filter(player => !player.hp) };
}

if (typeof module === 'undefined') globalThis.KeystoneSnapshots = { decodeBinarySnapshot, applySnapshotMap, keepAoiEntities };
else module.exports = { decodeBinarySnapshot, applySnapshotMap, keepAoiEntities };
