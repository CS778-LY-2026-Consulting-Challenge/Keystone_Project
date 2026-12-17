import test from 'node:test';
import assert from 'node:assert/strict';
import vectors from '../../shared/movement-vectors.json' with { type: 'json' };
import {
  DEFAULT_MOVEMENT, normalizeMovement, setPlayerTile, stepPlayer, syncTile, unitsPerTick,
} from '../src/free-movement.js';
import { hitsTile, hurtTiles, tileOf } from '../src/geometry.js';
import { CURSE_SLOW_EXTRA_TICKS } from '../src/power-ups.js';

test('movement settings are frozen and accept the protocol limits', () => {
  const { tickRateHz, movementSpeed, ...defaults } = vectors.defaults;
  assert.deepEqual(DEFAULT_MOVEMENT, { mode: 'free', ...defaults });
  assert.deepEqual(normalizeMovement(), DEFAULT_MOVEMENT);
  assert.ok(Object.isFrozen(DEFAULT_MOVEMENT));
  for (const overrides of [
    { maxUnitsPerTick: 1, colliderRadius: 1, nudgeReach: 0, hurtRadius: 0, move2Fallback: false },
    { maxUnitsPerTick: 239, colliderRadius: 120, nudgeReach: 120, hurtRadius: 120 },
  ]) {
    const settings = normalizeMovement(overrides);
    assert.deepEqual(settings, { ...DEFAULT_MOVEMENT, ...overrides });
    assert.ok(Object.isFrozen(settings));
  }
});

test('invalid movement settings throw RangeError', () => {
  for (const input of [null, [], 'free', { mode: 'grid' }, { unitsPerTile: 241 }, { move2Fallback: 1 }]) {
    assert.throws(() => normalizeMovement(input), RangeError);
  }
  for (const [key, values] of Object.entries({
    maxUnitsPerTick: [0, 240, 1.5, '144'], colliderRadius: [0, 121, 90.5],
    nudgeReach: [-1, 121, 90.5], hurtRadius: [-1, 121, 0.5],
  })) {
    for (const value of values) assert.throws(() => normalizeMovement({ [key]: value }), RangeError);
  }
});

test('tile placement sets both coordinate pairs and sync rounds halfway toward positive', () => {
  const player = {};
  setPlayerTile(player, 3, 5);
  assert.deepEqual(player, { x: 3, y: 5, px: 720, py: 1200 });
  player.px += 120;
  player.py -= 120;
  syncTile(player);
  assert.deepEqual(player, { x: 4, y: 5, px: 840, py: 1080 });
});

// Mirror Game.ticksPerStep using the terrain under the centre at the start of the tick.
function budgetFor({ speedLevel, isGhost, slowCurse }, terrain, config) {
  const moveInterval = config.tickRateHz / config.movementSpeed;
  const base = Math.max(1, Math.round(moveInterval * 3 / (3 + speedLevel)));
  let ticks = base;
  if (terrain === 'i') ticks = Math.max(1, Math.round(base * 2 / 3));
  else if (terrain === 'm') ticks = Math.max(base + 1, Math.round(base * 4 / 3));
  else if (terrain === 'q') ticks = Math.max(base + 2, Math.round(base * 3 / 2));
  if (slowCurse && !isGhost) ticks += CURSE_SLOW_EXTRA_TICKS;
  return unitsPerTick(ticks, { ghost: isGhost, maxUnitsPerTick: config.maxUnitsPerTick });
}

test('speed table on plain floor, ice, mud, quicksand and slow-cursed plain floor', () => {
  const speeds = [[60, 80, 48, 40, 40], [80, 120, 60, 48, 48], [120, 144, 80, 60, 60]];
  for (const [speedLevel, expected] of speeds.entries()) {
    const actual = ['.', 'i', 'm', 'q'].map(tile => budgetFor({ speedLevel }, tile, vectors.defaults));
    actual.push(budgetFor({ speedLevel, slowCurse: true }, '.', vectors.defaults));
    assert.deepEqual(actual, expected);
  }
  assert.equal(unitsPerTick(4, { ghost: true }), 48);
  assert.equal(unitsPerTick(7), 34);
  assert.equal(unitsPerTick(1), 144);
  assert.equal(unitsPerTick(241), 1);
});

function vectorWorld(map, bombs = []) {
  const tiles = map.map(row => [...row]);
  const active = tiles.map(row => row.map(() => null));
  for (const { x, y, sliding = false } of bombs) active[y][x] = { sliding };
  return {
    width: map[0].length, height: map.length,
    blockerAt(x, y) {
      const tile = tiles[y]?.[x];
      if (tile === undefined) return 'edge';
      if (tile === '#' || tile === '+') return 'wall';
      return tile === '~' ? 'hole' : null;
    },
    bombAt(x, y) {
      return active[y][x];
    },
    apply({ collapse = [], placeBomb }) {
      for (const [x, y] of collapse) {
        tiles[y][x] = '~';
        active[y][x] = null;
      }
      if (placeBomb) {
        const [x, y] = placeBomb;
        active[y][x] = { sliding: false };
      }
    },
  };
}

for (const vector of vectors.movementVectors) {
  test(`free movement: ${vector.name}`, () => {
    const config = { ...vectors.defaults, ...vector.config };
    const movement = normalizeMovement(config);
    const world = vectorWorld(vector.map, vector.bombs);
    const player = { ...vector.player };
    for (const [index, tick] of vector.ticks.entries()) {
      world.apply(tick);
      Object.assign(player, tick.player);
      syncTile(player);
      const terrain = world.blockerAt(player.x, player.y) === 'hole' ? '.' : vector.terrain?.[player.y]?.[player.x];
      const budget = budgetFor(player, terrain, config);
      const state = Object.freeze({ ...player, alive: !player.isGhost, ghost: player.isGhost });
      const { kick, ...result } = stepPlayer(state, tick.move, tick.move2 ?? 'none', world, { ...movement, budget });
      Object.assign(player, result);
      syncTile(player);
      const kickedBomb = kick ? [kick.x, kick.y] : null;
      assert.deepEqual(
        { ...result, x: player.x, y: player.y, kickedBomb },
        { kickedBomb: null, ...tick.expect },
        `tick ${index + 1}`,
      );
      if (kick) {
        assert.equal(kick.dir, tick.expect.facing);
        world.bombAt(kick.x, kick.y).sliding = true;
      }
    }
  });
}

test('a sweep beyond the speed cap stops flush against the first obstacle in either direction', () => {
  const world = vectorWorld(['..~..#..']);
  const options = { budget: 2000 };
  assert.equal(stepPlayer({ px: 0, py: 0 }, 'right', 'none', world, options).px, 270);
  assert.equal(stepPlayer({ px: 1680, py: 0 }, 'left', 'none', world, options).px, 1410);
});

test('a blocked fallback cannot kick or change the primary push', () => {
  const world = vectorWorld(['.#.', '...'], [{ x: 2, y: 1 }]);
  const player = { px: 270, py: 210, alive: true, kick: true };
  assert.deepEqual(stepPlayer(player, 'up', 'right', world, { budget: 60 }), {
    px: 270, py: 210, facing: 'up', moving: false, pushing: true, kick: null,
  });
});

test('a ghost carrying stale bombPass still kicks a resting bomb', () => {
  const world = vectorWorld(['...'], [{ x: 2, y: 0 }]);
  const ghost = { px: 270, py: 0, facing: 'down', alive: false, ghost: true, bombPass: true };
  assert.deepEqual(stepPlayer(ghost, 'right', 'none', world, { budget: 48 }), {
    px: 270, py: 0, facing: 'right', moving: false, pushing: false, kick: { x: 2, y: 0, dir: 'right' },
  });
});

test('geometry matches every hurtbox vector', () => {
  for (const [units, expected] of vectors.hurtboxVectors.tileOf) {
    assert.equal(tileOf(units), expected, `tileOf(${units})`);
  }
  for (const { px, py, hurtRadius, cell: [cx, cy], hit } of vectors.hurtboxVectors.hits) {
    assert.equal(hitsTile(px, py, cx, cy, hurtRadius), hit, `hitsTile(${px}, ${py}, ${cx}, ${cy}, ${hurtRadius})`);
  }
  for (const { px, py, hurtRadius, cells } of vectors.hurtboxVectors.hurtCells) {
    assert.deepEqual(hurtTiles(px, py, hurtRadius).map(({ x, y }) => [x, y]), cells, `hurtTiles(${px}, ${py}, ${hurtRadius})`);
  }
});
