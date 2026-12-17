// Bomb placement and hits with free movement (#362): shared/bomb-rules.md and protocol-v0.md "Bombs and hits".
// These build Combat and plain players with px and py directly, so they need no free movement in Game.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { Combat, MAX_HEARTS } from '../src/combat.js';
import { Game, VENT_CALM_MS, VENT_WARNING_MS } from '../src/game.js';
import { centerTile, UNITS_PER_TILE } from '../src/geometry.js';
import { directions } from '../src/protocol.js';

const TICK_MS = 50;
const { hurtboxVectors } = JSON.parse(readFileSync(new URL('../../shared/movement-vectors.json', import.meta.url), 'utf8'));

function openMap(width, height, tiles = '.'.repeat(width * height)) {
  return { width, height, tiles };
}

// A living player at (px, py), with x and y its centre tile as on the server. Each player has a squad of their own.
function makePlayer(playerId, px, py, fields = {}) {
  return { playerId, squadId: playerId, px, py, ...centerTile(px, py), facing: 'down', hp: MAX_HEARTS,
    invulnerableUntilMs: 0, maxBombs: 1, ...fields };
}

// A grid player on the centre of tile (x, y).
function onTile(playerId, x, y, fields = {}) {
  return makePlayer(playerId, x * UNITS_PER_TILE, y * UNITS_PER_TILE, fields);
}

// Sets off bombs on the given tiles at once, each from its own owner, and returns each hit as [playerId, bombId, damage].
// Range 0 keeps a blast to its own tile, so a test can say exactly which tiles burn.
function blast(combat, players, bombs, tick = 1) {
  bombs.forEach(({ x, y, range = 0, squadId }, index) => {
    const owner = onTile(900 + index, x, y, { blastRange: range, ...(squadId && { squadId }) });
    assert.ok(combat.placeBomb(owner, tick), `bomb on (${x}, ${y})`);
    combat.detonateOwn(owner, tick);
  });
  const hits = [];
  combat.advance(tick, players, (player, source, damage) => hits.push([player.playerId, source.bombId, damage]));
  return hits;
}

function bombTiles(combat) {
  return [...combat.bombs.values()].map(({ x, y }) => [x, y]).sort(([ax, ay], [bx, by]) => ay - by || ax - bx);
}

test('a bomb goes on the centre tile: exactly half way between columns 5 and 6 is column 6', () => {
  const combat = new Combat(openMap(10, 10), TICK_MS);
  assert.ok(combat.placeBomb(makePlayer(1, 1320, 720), 0));
  assert.ok(combat.placeBomb(makePlayer(2, 1319, 480), 0));
  assert.ok(combat.placeBomb(makePlayer(3, 960, 840), 0), 'half way down between rows 3 and 4');
  assert.deepEqual(bombTiles(combat), [[5, 2], [6, 3], [4, 4]]);
});

test('placing on a centre tile that already holds a bomb fails and never falls back to the other tile', () => {
  const combat = new Combat(openMap(10, 10), TICK_MS);
  const first = makePlayer(1, 1440, 720);
  // Centre tile 6, overlapping the open tile 5 as well.
  const second = makePlayer(2, 1330, 720);
  // The game asks in ascending playerId order, so the lower ID gets a tile both want.
  assert.ok(combat.placeBomb(first, 0));
  assert.equal(combat.placeBomb(second, 0), false);
  assert.deepEqual(bombTiles(combat), [[6, 3]]);
  assert.equal(combat.hasBombLeft(second), true, 'a failed placement uses no bomb');

  // Once the player's centre is in column 5, the bomb goes there.
  assert.ok(combat.placeBomb(makePlayer(2, 1319, 720), 0));
  assert.deepEqual(bombTiles(combat), [[5, 3], [6, 3]]);
});

test('a player between two tiles is hit by a blast on either tile, but not on a tile beside them', () => {
  for (const [cell, hit] of [[[5, 5], true], [[6, 5], true], [[5, 6], false], [[6, 4], false], [[7, 5], false]]) {
    const combat = new Combat(openMap(12, 12), TICK_MS);
    const player = makePlayer(1, 1320, 1200);
    const [x, y] = cell;
    assert.equal(blast(combat, [player], [{ x, y }]).length, hit ? 1 : 0, `blast on (${x}, ${y})`);
    assert.equal(player.hp, hit ? MAX_HEARTS - 1 : MAX_HEARTS);
  }
  // Vertically too: half way between rows 3 and 4.
  const combat = new Combat(openMap(12, 12), TICK_MS);
  const player = makePlayer(1, 1200, 840);
  assert.equal(blast(combat, [player], [{ x: 5, y: 3 }]).length, 1);
});

test('with hurtRadius 0 only the centre tile is hit, so half way between columns 5 and 6 is hit in column 6 only', () => {
  const cases = [[1320, [6, 3], true], [1320, [5, 3], false], [1319, [5, 3], true], [1319, [6, 3], false]];
  for (const [px, [x, y], hit] of cases) {
    const combat = new Combat(openMap(12, 12), TICK_MS, { hurtRadius: 0 });
    assert.equal(combat.hurtRadius, 0);
    const player = makePlayer(1, px, 720);
    blast(combat, [player], [{ x, y }]);
    assert.equal(player.hp, hit ? MAX_HEARTS - 1 : MAX_HEARTS, `px ${px}, blast on (${x}, ${y})`);
  }
});

test('the default hurtbox reaches 167 units from a blast tile\'s centre, but not 168', () => {
  assert.equal(new Combat(openMap(3, 3), TICK_MS).hurtRadius, 48);
  const cases = [[1367, 1200, true], [1368, 1200, false], [1033, 1200, true], [1032, 1200, false],
    [1200, 1367, true], [1200, 1368, false], [1200, 1033, true], [1200, 1032, false]];
  for (const [px, py, hit] of cases) {
    const combat = new Combat(openMap(12, 12), TICK_MS);
    const player = makePlayer(1, px, py);
    blast(combat, [player], [{ x: 5, y: 5 }]);
    assert.equal(player.hp, hit ? MAX_HEARTS - 1 : MAX_HEARTS, `(${px}, ${py})`);
  }
  // A larger hurtRadius reaches further: 120 + 60 = 180.
  const wide = new Combat(openMap(12, 12), TICK_MS, { hurtRadius: 60 });
  const player = makePlayer(1, 1379, 1200);
  blast(wide, [player], [{ x: 5, y: 5 }]);
  assert.equal(player.hp, MAX_HEARTS - 1);
});

test('blasts on both tiles a player straddles cost one heart, credited to the lowest eligible bomb ID', () => {
  const combat = new Combat(openMap(12, 12), TICK_MS);
  // Squad 1, between (5, 5) and (6, 5) with centre tile (6, 5), on their last heart.
  const victim = makePlayer(1, 1320, 1200, { squadId: 1, hp: 1 });
  const hits = blast(combat, [victim], [
    { x: 5, y: 5, squadId: 1 }, // Bomb 1, a squadmate's: the victim is immune to it.
    { x: 5, y: 4, range: 1 }, // Bomb 2 hits the left-hand tile, not the centre tile.
    { x: 6, y: 5 }, // Bomb 3 hits the centre tile.
  ]);
  assert.deepEqual(hits, [[1, 2, 1]]);
  assert.equal(victim.hp, 0);
  assert.deepEqual(victim.knockout, { cause: 'bomb', bombId: 2, ownerPlayerId: 901, ownerSquadId: 901, tick: 1 });

  // A survivor loses one heart, then is invulnerable.
  const survivor = makePlayer(1, 1320, 1200);
  const again = new Combat(openMap(12, 12), TICK_MS);
  assert.deepEqual(blast(again, [survivor], [{ x: 5, y: 5 }, { x: 6, y: 5 }]), [[1, 1, 1]]);
  assert.equal(survivor.hp, MAX_HEARTS - 1);
  assert.equal(survivor.invulnerableUntilMs, TICK_MS + 1000);
});

test('hurtboxVectors: each hit and set of hurt tiles in movement-vectors.json', () => {
  for (const { name, px, py, cell: [x, y], hit, hurtRadius } of hurtboxVectors.hits) {
    const combat = new Combat(openMap(12, 12), TICK_MS, hurtRadius === undefined ? {} : { hurtRadius });
    const player = makePlayer(1, px, py);
    assert.equal(combat.playerHurtTiles(player).includes(y * 12 + x), hit, name);
    blast(combat, [player], [{ x, y }]);
    assert.equal(player.hp, hit ? MAX_HEARTS - 1 : MAX_HEARTS, name);
  }
  for (const { px, py, cells, hurtRadius } of hurtboxVectors.hurtCells) {
    const combat = new Combat(openMap(12, 12), TICK_MS, hurtRadius === undefined ? {} : { hurtRadius });
    const tiles = combat.playerHurtTiles(makePlayer(1, px, py)).map(tile => [tile % 12, Math.floor(tile / 12)]);
    assert.deepEqual(tiles, cells, `(${px}, ${py}) hurtRadius ${hurtRadius ?? 48}`);
  }
});

test('a hurt tile off the map is dropped rather than wrapping onto the next row', () => {
  // Positions never leave the map, so this needs px past the right edge; (4, 1) must not count as (0, 2).
  const combat = new Combat(openMap(4, 4), TICK_MS, { hurtRadius: 120 });
  assert.deepEqual(combat.playerHurtTiles(makePlayer(1, 3 * UNITS_PER_TILE + 100, 240)), [7]);
  assert.deepEqual(combat.playerHurtTiles(makePlayer(1, 700, 240)), [6, 7]);
});

test('a sliding bomb stops before either tile a player between two tiles overlaps', () => {
  // Between columns 5 and 6 on row 1.
  const straddler = makePlayer(1, 1300, 240);
  const kicker = onTile(2, 0, 0);
  const slide = (blockers, from, dir) => {
    const combat = new Combat(openMap(10, 4), TICK_MS);
    combat.placeBomb(onTile(9, ...from), 0);
    assert.ok(combat.kickBomb(...from, dir, 0, kicker));
    for (let tick = 1; tick <= 40; tick++) combat.slideBombs(tick, blockers);
    return bombTiles(combat);
  };
  assert.deepEqual(slide([straddler], [1, 1], directions.right), [[4, 1]], 'stopped by column 5');
  assert.deepEqual(slide([straddler], [6, 3], directions.up), [[6, 2]], 'stopped by column 6');
  assert.deepEqual(slide([straddler], [9, 1], directions.left), [[7, 1]], 'stopped by column 6 from the other side');
  // On the centre of column 6 the player covers that tile only, so the bomb gets one tile further.
  assert.deepEqual(slide([onTile(1, 6, 1)], [1, 1], directions.right), [[5, 1]]);
  // A bomb the player still overlaps does not move.
  assert.deepEqual(slide([straddler], [6, 1], directions.right), [[6, 1]]);
  // Knocked-out players and ghosts let it through.
  assert.deepEqual(slide([{ ...straddler, hp: 0 }], [1, 1], directions.right), [[9, 1]]);
});

test('on the grid the tile a stepping player is leaving still stops a sliding bomb', () => {
  // The walker stepped from (5, 0) to (6, 0). The bomb slides from (3, 0) to (4, 0) on tick 2 and tries (5, 0) on tick 4.
  const slide = walker => {
    const combat = new Combat(openMap(10, 1), TICK_MS);
    combat.placeBomb(onTile(9, 3, 0), 0);
    combat.kickBomb(3, 0, directions.right, 0, onTile(2, 0, 0));
    for (let tick = 1; tick <= 20; tick++) combat.slideBombs(tick, [walker]);
    return bombTiles(combat);
  };
  assert.deepEqual(slide(onTile(1, 6, 0, { stepFromTile: 5, stepEndsAtTick: 5 })), [[4, 0]], 'still stepping on tick 4');
  assert.deepEqual(slide(onTile(1, 6, 0, { stepFromTile: 5, stepEndsAtTick: 4 })), [[5, 0]], 'the step ended on tick 4');
  const combat = new Combat(openMap(10, 1), TICK_MS);
  assert.deepEqual(combat.occupiedTiles(3, [onTile(1, 6, 0, { stepFromTile: 5, stepEndsAtTick: 4 })]), new Set([6, 5]));
});

test('a thrown bomb does not land on either tile a player between two tiles overlaps', () => {
  const combat = new Combat(openMap(10, 3), TICK_MS);
  const thrower = onTile(1, 1, 1, { facing: 'right', throwGlove: true });
  // Between columns 4 and 5, where the throw would land (1 + 3 = 4).
  const straddler = makePlayer(2, 1000, 240);
  assert.ok(combat.placeBomb(thrower, 0));
  assert.ok(combat.throwBomb(thrower, 0, [thrower, straddler]));
  assert.deepEqual(bombTiles(combat), [[6, 1]]);
});

test('a player between two tiles throws the bomb on their centre tile, or the one ahead of it', () => {
  const combat = new Combat(openMap(12, 3), TICK_MS);
  combat.placeBomb(onTile(9, 6, 1), 0);
  // Centre tile 5 (px 1319), facing right: no bomb on 5, so the bomb ahead on 6 flies to 9.
  assert.ok(combat.throwBomb(makePlayer(1, 1319, 240, { facing: 'right', throwGlove: true }), 0));
  assert.deepEqual(bombTiles(combat), [[9, 1]]);
  // Centre tile 9 (px 2040, half way between 8 and 9): the bomb under them flies left to 6.
  assert.ok(combat.throwBomb(makePlayer(1, 2040, 240, { facing: 'left', throwGlove: true }), 0));
  assert.deepEqual(bombTiles(combat), [[6, 1]]);
});

test('a collapse knocks out a player whose centre tile sinks, not one who only overlaps a sunk tile', () => {
  const combat = new Combat(openMap(10, 10), TICK_MS);
  // Inset 1 sinks the border. Both overlap column 0; only the second has its centre there.
  const overlapping = makePlayer(1, 200, 480);
  const sinking = makePlayer(2, 100, 720);
  const knockedOut = [];
  combat.collapse(1, 7, [overlapping, sinking], player => knockedOut.push(player.playerId));
  assert.deepEqual(knockedOut, [2]);
  assert.equal(overlapping.hp, MAX_HEARTS);
  assert.deepEqual(sinking.knockout, { cause: 'collapse', tick: 7 });
});

test('a player between two power-ups picks up only the one on their centre tile', () => {
  const tiles = Array(10).fill('.');
  tiles[5] = 'b';
  tiles[6] = 'r';
  const combat = new Combat(openMap(10, 1, tiles.join('')), TICK_MS);
  const player = makePlayer(1, 1320, 0, { blastRange: 1 });
  assert.deepEqual(combat.collect(player, MAX_HEARTS), { x: 6, y: 0, tile: '.' });
  assert.equal(player.blastRange, 2);
  assert.equal(player.maxBombs, 1);
  assert.equal(combat.collect(player, MAX_HEARTS), null, 'the bomb power-up on column 5 stays');
  assert.equal(combat.tiles[5], 'b');
});

test('x and y win over px and py that disagree with them, and px and py alone are enough', () => {
  const combat = new Combat(openMap(10, 10), TICK_MS);
  const player = makePlayer(1, 1320, 720, { maxBombs: 3 });
  // How older tests move a player: a copy with new x and y keeps the old px and py.
  assert.ok(combat.placeBomb({ ...player, x: 2, y: 8 }, 0));
  const { x, y, ...unitsOnly } = player;
  assert.ok(combat.placeBomb(unitsOnly, 0));
  assert.deepEqual(bombTiles(combat), [[6, 3], [2, 8]]);
  // The same holds for the hurtbox: (2, 3) only, not (5, 3) and (6, 3).
  assert.deepEqual(combat.playerHurtTiles({ ...player, x: 2 }), [3 * 10 + 2]);
});

function ventMatch() {
  const map = openMap(20, 10);
  map.terrain = '.'.repeat(5 * 20 + 5) + 'v' + '.'.repeat(20 * 10 - 5 * 20 - 6);
  const game = new Game({ map, movementSpeed: 5, now: () => 0, powerUpShare: 0, botRandom: () => 0.5 });
  const client = game.connect(() => {});
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Vulcan' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();
  const room = client.room;
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 19, y: 9, px: 19 * UNITS_PER_TILE, py: 9 * UNITS_PER_TILE });
  return { game, room, player: client.player };
}

test('an erupting vent hits the same hurtbox as a blast', () => {
  const eruptingMs = VENT_CALM_MS + VENT_WARNING_MS;
  // The vent is on (5, 5).
  const cases = [
    [1320, 1200, 48, true], // Centre tile 6, overlapping the vent.
    [1367, 1200, 48, true],
    [1368, 1200, 48, false], // 168 units from the vent's centre.
    [1200, 1080, 48, true], // Half way up to row 4: centre tile 5 is the vent.
    [1320, 1200, 0, false], // Centre-tile mode: centre tile 6 is plain floor.
    [1319, 1200, 0, true],
  ];
  for (const [px, py, hurtRadius, hit] of cases) {
    const { game, room, player } = ventMatch();
    room.combat.hurtRadius = hurtRadius;
    Object.assign(player, { px, py, ...centerTile(px, py), hp: MAX_HEARTS, invulnerableUntilMs: 0, shield: false });
    game.applyVentDamage(room, eruptingMs);
    assert.equal(player.hp, hit ? MAX_HEARTS - 1 : MAX_HEARTS, `(${px}, ${py}) hurtRadius ${hurtRadius}`);
  }
});
