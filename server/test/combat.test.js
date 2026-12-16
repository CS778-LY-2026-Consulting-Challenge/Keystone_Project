import test from 'node:test';
import assert from 'node:assert/strict';
import {
  buildIslandDistSq, buildIslandSafeMask, Combat, ISLAND_COLLAPSE_INSETS, islandCollapseGeometry, MAX_HEARTS,
} from '../src/combat.js';
import { getMap, MAPS } from '../src/maps.js';

const TICK_MS = 50;
const WAVES = ISLAND_COLLAPSE_INSETS.filter(inset => inset > 0);

// The collapse as it was before the shared island geometry (#446): rebuild the masks and scan every tile.
function referenceCollapse(state, inset, tick, players) {
  const { width, height, tiles, distSq, solid, symmetricFinal, hiddenPowerUps, bombs } = state;
  const mask = distSq ? buildIslandSafeMask(width, height, solid, distSq, inset, symmetricFinal) : null;
  const changes = [];
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      const tile = y * width + x;
      const safe = mask
        ? distSq[tile] === 0 || mask[tile] === 1
        : x >= inset && x < width - inset && y >= inset && y < height - inset;
      if (safe || tiles[tile] === '~') continue;
      tiles[tile] = '~';
      hiddenPowerUps.delete(tile);
      bombs.delete(tile);
      changes.push({ x, y, tile: '~' });
    }
  }
  const knockedOut = [];
  for (const player of players) {
    if (player.hp === 0 || tiles[player.y * width + player.x] !== '~') continue;
    player.hp = 0;
    player.curse = null;
    player.knockout = { cause: 'collapse', tick };
    knockedOut.push(player.playerId);
  }
  return { changes, knockedOut };
}

function referenceState(map, { coastline, symmetricFinal }) {
  const tiles = Array.from(map.tiles);
  const island = coastline && map.name === 'island' && map.width === 100 && map.height === 100;
  const distSq = island ? buildIslandDistSq(map.width, map.height, tiles) : null;
  return {
    width: map.width, height: map.height, tiles, distSq,
    solid: distSq ? Uint8Array.from(tiles, tile => (tile === '#' ? 1 : 0)) : null,
    symmetricFinal: Boolean(distSq && symmetricFinal), hiddenPowerUps: new Map(), bombs: new Set(),
  };
}

// Players spread over the island, so each wave knocks some out, and a bomb and a hidden power-up on every tenth floor
// or crate tile, so the collapse also has to clear those.
function populate(combat, state) {
  const players = [];
  let playerId = 1;
  for (let tile = 0; tile < combat.tiles.length; tile++) {
    const x = tile % combat.width;
    const y = Math.floor(tile / combat.width);
    if (combat.tiles[tile] === '.' && tile % 97 === 0) {
      players.push({ playerId, squadId: playerId, x, y, hp: MAX_HEARTS, invulnerableUntilMs: 0 });
      playerId++;
    }
    if (tile % 10 !== 3) continue;
    if (combat.tiles[tile] === '+') {
      combat.hiddenPowerUps.set(tile, 'b');
      state.hiddenPowerUps.set(tile, 'b');
    } else if (combat.tiles[tile] === '.' && combat.placeBomb({ playerId: 1000 + tile, squadId: 1, x, y, maxBombs: 1 }, 0)) {
      state.bombs.add(tile);
    }
  }
  return players;
}

function assertSameState(combat, state, players, referencePlayers, label) {
  assert.deepEqual(combat.tiles, state.tiles, `${label}: tiles`);
  assert.deepEqual([...combat.hiddenPowerUps.keys()].sort((a, b) => a - b),
    [...state.hiddenPowerUps.keys()].sort((a, b) => a - b), `${label}: hidden power-ups`);
  assert.deepEqual([...combat.bombs.keys()].sort((a, b) => a - b), [...state.bombs].sort((a, b) => a - b),
    `${label}: bombs`);
  assert.deepEqual(players, referencePlayers, `${label}: players`);
}

function runWaves(map, options, insets, beforeWave = () => {}) {
  const combat = new Combat(map, TICK_MS, { coastlineCollapse: options.coastline, symmetricFinal: options.symmetricFinal });
  const state = referenceState(map, options);
  const players = populate(combat, state);
  const referencePlayers = structuredClone(players);
  insets.forEach((inset, wave) => {
    beforeWave(combat, state, wave);
    const knockedOut = [];
    const changes = combat.collapse(inset, wave + 1, players, player => knockedOut.push(player.playerId));
    const reference = referenceCollapse(state, inset, wave + 1, referencePlayers);
    const label = `${map.name} coastline=${options.coastline} symmetric=${options.symmetricFinal} inset=${inset}`;
    assert.deepEqual(changes, reference.changes, `${label}: changes`);
    assert.deepEqual(knockedOut, reference.knockedOut, `${label}: knockouts`);
    assertSameState(combat, state, players, referencePlayers, label);
  });
  return combat;
}

test('every standard island wave sinks the same tiles, in the same order, as a full scan with fresh masks (#446)', () => {
  const island = getMap('island');
  for (const symmetricFinal of [true, false]) {
    const combat = runWaves(island, { coastline: true, symmetricFinal }, WAVES);
    assert.ok(combat.waveTiles, 'the island match uses the precomputed wave tiles');
  }
});

test('the shared island geometry matches masks built from scratch for every standard inset', () => {
  const island = getMap('island');
  const distSq = buildIslandDistSq(island.width, island.height, island.tiles);
  const solid = Uint8Array.from(island.tiles, tile => (tile === '#' ? 1 : 0));
  for (const symmetricFinal of [true, false]) {
    const geometry = islandCollapseGeometry(island, symmetricFinal);
    assert.deepEqual(geometry.distSq, distSq);
    assert.deepEqual(geometry.initialSolid, solid);
    for (const inset of ISLAND_COLLAPSE_INSETS) {
      const mask = buildIslandSafeMask(island.width, island.height, solid, distSq, inset, symmetricFinal);
      assert.deepEqual(geometry.safeMasks.get(inset), mask, `symmetric=${symmetricFinal} inset=${inset}: mask`);
      const sunk = [];
      for (let i = 0; i < mask.length; i++) if (distSq[i] > 0 && !mask[i]) sunk.push(i);
      assert.deepEqual(Array.from(geometry.waveTiles.get(inset)), sunk, `symmetric=${symmetricFinal} inset=${inset}: tiles`);
    }
  }
  // Only the final wave differs between the two variants.
  const legacy = islandCollapseGeometry(island, false);
  const symmetric = islandCollapseGeometry(island, true);
  assert.equal(symmetric.safeMasks.get(40), legacy.safeMasks.get(40));
  assert.notDeepEqual(symmetric.safeMasks.get(45), legacy.safeMasks.get(45));
});

test('island matches share one geometry instead of rebuilding it at match start or on a wave', () => {
  const island = getMap('island');
  const first = new Combat(island, TICK_MS, { coastlineCollapse: true, symmetricFinal: true });
  const second = new Combat({ ...island, tiles: Array.from(island.tiles).join('') }, TICK_MS,
    { coastlineCollapse: true, symmetricFinal: true });
  assert.equal(second.islandDistSq, first.islandDistSq);
  assert.equal(second.initialSolid, first.initialSolid);
  for (const inset of ISLAND_COLLAPSE_INSETS) assert.equal(second.collapseSafeMask(inset), first.collapseSafeMask(inset));
  // A custom inset is built for that match alone and never leaks into the shared geometry.
  const custom = first.collapseSafeMask(7);
  assert.ok(custom instanceof Uint8Array);
  assert.equal(second.safeMasks.has(7), false);
  assert.equal(islandCollapseGeometry(island, true).safeMasks.has(7), false);
});

test('custom, repeated and out-of-order insets still match a full scan', () => {
  const island = MAPS.island;
  runWaves(island, { coastline: true, symmetricFinal: true }, [7, 5, 5, 23, 15, 45, 44]);
  runWaves(island, { coastline: true, symmetricFinal: false }, [45, 10]);
});

test('a tile set back to floor after a wave sinks again in the next wave, as with a full scan', () => {
  const island = MAPS.island;
  runWaves(island, { coastline: true, symmetricFinal: true }, WAVES, (combat, state, wave) => {
    if (wave === 0) return;
    // Like the set_tile debug command: put floor back on some tiles that an earlier wave sank.
    for (let tile = wave; tile < combat.tiles.length; tile += 53) {
      if (combat.tiles[tile] !== '~') continue;
      combat.tiles[tile] = '.';
      state.tiles[tile] = '.';
    }
  });
});

test('maps without coastline collapse keep the rectangular collapse', () => {
  const island = MAPS.island;
  const rectangle = runWaves(island, { coastline: false, symmetricFinal: true }, WAVES);
  assert.equal(rectangle.waveTiles, null);
  assert.equal(rectangle.islandDistSq, null);
  const arena = runWaves(MAPS.arena, { coastline: true, symmetricFinal: true }, [1, 2, 3]);
  assert.equal(arena.waveTiles, null);
  const small = { name: 'island', width: 20, height: 20, tiles: '.'.repeat(400) };
  assert.equal(new Combat(small, TICK_MS, { coastlineCollapse: true }).waveTiles, null);
});
