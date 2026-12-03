// Shared by the standalone browser smoke page and the Node.js load-test client.
function decodeBinarySnapshot(bytes, match) {
  const { matchId, roster, map } = match;
  const view = new DataView(bytes);
  const facings = ['up', 'down', 'left', 'right'];
  const headerBytes = 14, playerBytes = 6, mapHeaderBytes = 9, entityBytes = 6;
  if (view.byteLength < headerBytes + mapHeaderBytes + entityBytes || view.getUint8(0) !== 1) return null;
  const count = view.getUint8(13);
  const tick = view.getUint32(1, true);
  const ackSeq = Number(view.getBigUint64(5, true));
  const mapOffset = headerBytes + count * playerBytes;
  const dataOffset = mapOffset + mapHeaderBytes;
  if (!Number.isSafeInteger(ackSeq) || count > roster.length || dataOffset + entityBytes > view.byteLength) return null;
  const mode = view.getUint8(mapOffset);
  const mapBaseTick = view.getUint32(mapOffset + 1, true);
  const tileCount = view.getUint32(mapOffset + 5, true);
  const cells = map.width * map.height;
  const entityOffset = dataOffset + tileCount * (mode === 1 ? 1 : 5);
  if (mode > 1 || mapBaseTick > tick || tileCount > cells || entityOffset + entityBytes !== view.byteLength) return null;
  for (let offset = entityOffset; offset < view.byteLength; offset++) if (view.getUint8(offset) !== 0) return null;

  const players = [], slots = new Set();
  for (let i = 0; i < count; i++) {
    const offset = headerBytes + i * playerBytes;
    const slot = view.getUint8(offset);
    const x = view.getUint16(offset + 1, true), y = view.getUint16(offset + 3, true);
    const facing = facings[view.getUint8(offset + 5)];
    if (!roster[slot] || slots.has(slot) || x >= map.width || y >= map.height || !facing) return null;
    slots.add(slot);
    const { playerId, squadId } = roster[slot];
    players.push({ playerId, squadId, x, y, facing });
  }

  const snapshot = { type: 'snapshot', matchId, tick, ackSeq, players, bombs: [], explosions: [], flames: [], effects: [], mapBaseTick };
  if (mode === 1) {
    const tiles = new TextDecoder().decode(new Uint8Array(bytes, dataOffset, tileCount));
    if (tileCount !== cells || mapBaseTick !== tick || tiles.length !== tileCount || /[^.#+]/.test(tiles)) return null;
    snapshot.fullTiles = tiles;
  } else {
    const changes = new Map();
    for (let i = 0; i < tileCount; i++) {
      const offset = dataOffset + i * 5;
      const index = view.getUint32(offset, true);
      const tile = String.fromCharCode(view.getUint8(offset + 4));
      if (index >= cells || changes.has(index) || !'.#+'.includes(tile)) return null;
      changes.set(index, tile);
    }
    snapshot.tileChanges = changes;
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
