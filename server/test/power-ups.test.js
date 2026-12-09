import assert from 'node:assert/strict';
import { on, once } from 'node:events';
import test from 'node:test';
import { WebSocket } from 'ws';
import { Combat, FUSE_MS, MAX_HEARTS } from '../src/combat.js';
import { Game } from '../src/game.js';
import { MAX, pickPowerUp, POWER_UP_TILES, RARE_POWER_UPS, START, THROW_DISTANCE } from '../src/power-ups.js';
import { decode, directions } from '../src/protocol.js';
import { createGameServer } from '../src/server.js';
import snapshotReader from '../../shared/snapshot-reader.js';

const TICK_MS = 50;
const FUSE_TICKS = FUSE_MS / TICK_MS;

function makeMap(rows) {
  return { width: rows[0].length, height: rows.length, tiles: rows.join('') };
}

function makePlayer(playerId, x, y, extra = {}) {
  return { playerId, squadId: playerId, x, y, facing: 'down', hp: MAX_HEARTS, invulnerableUntilMs: 0,
    maxBombs: START.bombs, blastRange: START.range, speed: START.speed, kick: false, shield: false, ...extra };
}

// A combat whose every breakable wall hides `tile`.
function combatWith(rows, tile = 'b') {
  const roll = Array.from({ length: 1000 }, (_, i) => i / 1000).find(value => pickPowerUp(value) === tile);
  let calls = 0;
  // The first roll of each wall decides whether it hides one (0 < share), the second which kind.
  const random = () => (calls++ % 2 === 0 ? 0 : roll);
  return new Combat(makeMap(rows), TICK_MS, { powerUpShare: 1, random });
}

function detonate(combat, players, tick = FUSE_TICKS) {
  return combat.advance(tick, players);
}

test('each power-up kind can be picked and the share decides how many walls hide one', () => {
  assert.deepEqual(new Set(Array.from({ length: 100 }, (_, i) => pickPowerUp(i / 100))), new Set(POWER_UP_TILES));
  const none = new Combat(makeMap(['+++', '+.+', '+++']), TICK_MS, { powerUpShare: 0 });
  assert.equal(none.hiddenPowerUps.size, 0);
  const all = combatWith(['+++', '+.+', '+++']);
  assert.equal(all.hiddenPowerUps.size, 8);
});

test('new matches hide a power-up when a wall roll is below the default 80% threshold', () => {
  const map = makeMap(['++' + '.'.repeat(14), ...Array(15).fill('.'.repeat(16))]);
  const rolls = [0.799, 0, 0.8];
  const game = new Game({ map, now: () => 0, powerUpRandom: () => rolls.shift() });
  const host = game.connect(() => {});
  game.handle(host, { type: 'create_room', requestId: 1, displayName: 'Host' });
  assert.ok(game.controlMatch(host.room, 'start'));
  assert.deepEqual([...host.room.combat.hiddenPowerUps], [[0, 'b']]);
  assert.deepEqual(rolls, []);
});

test('blowing up a wall uncovers its power-up, and a later blast burns it', () => {
  const combat = combatWith(['#####', '#.+.#', '#####'], 'r');
  const owner = makePlayer(1, 1, 1);
  combat.placeBomb(owner, 0);
  assert.deepEqual(detonate(combat, [owner]), [{ x: 2, y: 1, tile: 'r' }]);
  assert.equal(combat.tiles[7], 'r');
  assert.ok(combat.isOpenFloor(2, 1), 'a power-up lies on floor you can walk on');

  // The next blast through the tile burns the power-up.
  owner.x = 1;
  combat.placeBomb(owner, 100);
  owner.x = 3;
  assert.deepEqual(detonate(combat, [owner], 100 + FUSE_TICKS), [{ x: 2, y: 1, tile: '.' }]);
});

test('a blast passes over power-ups and the same blast does not burn the one it uncovers', () => {
  const combat = combatWith(['#######', '#..h.+#', '#######'], 'k');
  combat.tiles[combat.width + 3] = 'h';
  const owner = makePlayer(1, 1, 1, { blastRange: 4 });
  combat.placeBomb(owner, 0);
  const changes = detonate(combat, [makePlayer(2, 1, 1, { hp: 0 })]);
  assert.deepEqual(changes.sort((a, b) => a.x - b.x), [{ x: 3, y: 1, tile: '.' }, { x: 5, y: 1, tile: 'k' }]);
});

test('picking up power-ups changes the player, up to each limit', () => {
  const combat = new Combat(makeMap(['......']), TICK_MS);
  const player = makePlayer(1, 0, 0);
  const pick = tile => {
    combat.tiles[0] = tile;
    return combat.collect(player, MAX_HEARTS);
  };
  for (let i = 0; i < 10; i++) pick('b');
  assert.equal(player.maxBombs, MAX.bombs);
  for (let i = 0; i < 10; i++) pick('r');
  assert.equal(player.blastRange, MAX.range);
  for (let i = 0; i < 10; i++) pick('s');
  assert.equal(player.speed, MAX.speed);
  assert.deepEqual(pick('k'), { x: 0, y: 0, tile: '.' });
  assert.equal(player.kick, true);
  pick('p');
  assert.equal(player.shield, true);
  assert.equal(pick('.'), null);
});

test('a heal brings back one heart and stays on the floor while you have them all', () => {
  const combat = new Combat(makeMap(['h.']), TICK_MS);
  const player = makePlayer(1, 0, 0);
  assert.equal(combat.collect(player, MAX_HEARTS), null);
  assert.equal(combat.tiles[0], 'h');
  player.hp = 1;
  assert.deepEqual(combat.collect(player, MAX_HEARTS), { x: 0, y: 0, tile: '.' });
  assert.equal(player.hp, 2);
});

test('bomb +1 lets a player have more bombs out, and range +1 reaches further', () => {
  const combat = new Combat(makeMap(['.........']), TICK_MS);
  const player = makePlayer(1, 0, 0, { maxBombs: 2, blastRange: 3 });
  combat.placeBomb(player, 0);
  player.x = 4;
  combat.placeBomb(player, 0);
  player.x = 8;
  combat.placeBomb(player, 0);
  assert.equal(combat.bombs.size, 2);
  assert.equal(combat.hasBombLeft(player), false);
  const cells = combat.snapshot(0).bombs[1].blastCells.map(({ x }) => x).sort((a, b) => a - b);
  assert.deepEqual(cells, [1, 2, 3, 4, 5, 6, 7]);
  // A bomb keeps the range its owner had when placing it.
  player.blastRange = 1;
  assert.equal(combat.snapshot(0).bombs[1].blastCells.length, 7);
});

test('a shield takes one hit instead of a heart', () => {
  const combat = new Combat(makeMap(['...']), TICK_MS);
  const victim = makePlayer(2, 1, 0, { shield: true });
  combat.placeBomb(makePlayer(1, 0, 0), 0);
  detonate(combat, [victim]);
  assert.equal(victim.hp, MAX_HEARTS);
  assert.equal(victim.shield, false);
  assert.equal(victim.invulnerableUntilMs, FUSE_TICKS * TICK_MS + 1000);
});

test('a kicked bomb slides until a wall, another bomb or a player stops it', () => {
  const combat = new Combat(makeMap(['#........#']), TICK_MS);
  const kicker = makePlayer(3, 1, 0);
  combat.placeBomb(makePlayer(1, 2, 0), 0);
  assert.equal(combat.kickBomb(2, 0, directions.right, 0, kicker), true);
  assert.equal(combat.kickBomb(2, 0, directions.right, 0, kicker), false, 'a sliding bomb cannot be kicked again');
  const blocker = makePlayer(9, 6, 0);
  for (let tick = 1; tick <= 20; tick++) combat.slideBombs(tick, [blocker]);
  assert.deepEqual([...combat.bombs.keys()], [5]);
  const [bomb] = combat.bombs.values();
  assert.equal(bomb.slide, undefined);

  // With nobody in the way it goes on to the wall.
  combat.kickBomb(5, 0, directions.right, 20, kicker);
  for (let tick = 21; tick <= 40; tick++) combat.slideBombs(tick, []);
  assert.deepEqual([...combat.bombs.keys()], [8]);

  // Another bomb stops it on the tile before.
  const twoBombs = new Combat(makeMap(['#........#']), TICK_MS);
  twoBombs.placeBomb(makePlayer(1, 1, 0), 0);
  twoBombs.placeBomb(makePlayer(2, 6, 0), 0);
  twoBombs.kickBomb(1, 0, directions.right, 0, kicker);
  for (let tick = 1; tick <= 20; tick++) twoBombs.slideBombs(tick, []);
  assert.deepEqual([...twoBombs.bombs.keys()].sort((a, b) => a - b), [5, 6]);
});

test('only a kick that moves the bomb can replace the credited attacker', () => {
  const combat = new Combat(makeMap(['#......#']), TICK_MS);
  const placer = makePlayer(1, 2, 0);
  const first = makePlayer(2, 1, 0);
  const second = makePlayer(3, 4, 0);
  const blocker = makePlayer(4, 4, 0);
  const victim = makePlayer(5, 2, 0, { hp: 1 });
  assert.ok(combat.placeBomb(placer, 0));
  const [bomb] = combat.bombs.values();

  assert.ok(combat.kickBomb(2, 0, directions.right, 0, first));
  assert.equal(bomb.lastKicker, undefined);
  combat.slideBombs(2, [blocker]);
  combat.slideBombs(4, [blocker]);
  assert.equal(bomb.x, 3);
  assert.deepEqual(bomb.lastKicker, { playerId: first.playerId, squadId: first.squadId });
  assert.ok(combat.kickBomb(3, 0, directions.left, 4, second));
  combat.slideBombs(6, [victim]);
  assert.deepEqual(bomb.lastKicker, { playerId: first.playerId, squadId: first.squadId });

  assert.ok(combat.kickBomb(3, 0, directions.left, 6, second));
  combat.slideBombs(8, []);
  assert.equal(bomb.x, 2);
  assert.deepEqual(bomb.lastKicker, { playerId: second.playerId, squadId: second.squadId });
  assert.equal(combat.kickBomb(2, 0, directions.right, 9, first), false, 'a moving bomb cannot be kicked');
  combat.slideBombs(10, [first]);
  // The fuse expires before this attempt has a chance to move the bomb.
  assert.ok(combat.kickBomb(2, 0, directions.right, FUSE_TICKS - 1, first));
  combat.slideBombs(FUSE_TICKS, []);
  detonate(combat, [victim]);
  assert.equal(victim.knockout.ownerPlayerId, second.playerId);
  assert.equal(victim.knockout.ownerSquadId, second.squadId);
});

test('a kick past the edge of a map with no border does nothing, instead of wrapping to another row', () => {
  const combat = new Combat(makeMap(['...', '...']), TICK_MS);
  combat.placeBomb(makePlayer(1, 0, 1), 0);
  // (3, 0) is off the right edge; without the bounds check it would be tile 3, the bomb at (0, 1).
  const kicker = makePlayer(2, 2, 0);
  assert.equal(combat.kickBomb(3, 0, directions.right, 0, kicker), false);
  assert.equal(combat.kickBomb(-1, 1, directions.left, 0, kicker), false);
  assert.equal(combat.bombs.get(3).slide, undefined);
});

test('a kicked bomb stays put while a living player is standing on it', () => {
  const combat = new Combat(makeMap(['.....']), TICK_MS);
  const owner = makePlayer(1, 1, 0);
  assert.ok(combat.placeBomb(owner, 0));
  assert.ok(combat.kickBomb(1, 0, directions.right, 0, makePlayer(4, 0, 0)));
  combat.slideBombs(2, [owner]);

  const bomb = combat.bombs.get(1);
  assert.ok(bomb);
  assert.equal(bomb.slide, undefined);
  assert.equal(combat.snapshot(2).bombs[0].fuseRemainingMs, FUSE_MS - 2 * TICK_MS);
});

test('a kicked bomb slides through an active ghost and stops before a living player', () => {
  const combat = new Combat(makeMap(['......']), TICK_MS);
  const ghost = makePlayer(2, 2, 0, { hp: 0, ghostMode: 'ghost' });
  const blocker = makePlayer(3, 4, 0);
  assert.ok(combat.placeBomb(makePlayer(1, 1, 0), 0));
  assert.ok(combat.kickBomb(1, 0, directions.right, 0, makePlayer(4, 0, 0)));
  const players = [ghost, blocker];
  combat.slideBombs(2, players);
  const bomb = combat.bombs.get(2);
  assert.ok(bomb, 'the bomb can share the ghost tile');
  combat.slideBombs(4, players);
  combat.slideBombs(6, players);
  assert.equal(combat.bombs.get(3), bomb);
  assert.equal(bomb.slide, undefined);
  assert.equal(combat.snapshot(6).bombs[0].fuseRemainingMs, FUSE_MS - 6 * TICK_MS);
});

for (const isGhost of [false, true]) {
  const expected = isGhost ? 'slides through a moving ghost’s starting tile' : 'stops before a moving player’s starting tile';
  test(`a kicked bomb ${expected}`, () => {
    const game = new Game({ map: makeMap(Array(16).fill('.'.repeat(16))), now: () => 0 });
    const kicker = game.connect(() => {});
    const runner = game.connect(() => {}, { ghostControls: true });
    game.handle(kicker, { type: 'create_room', requestId: 1, displayName: 'Kicker' });
    const room = kicker.room;
    game.handle(runner, { type: 'join_room', requestId: 1, displayName: 'Runner', inviteCode: room.inviteCode });
    assert.ok(game.controlMatch(room, 'start'));
    room.botControllers.clear();
    for (const bot of room.bots) Object.assign(bot, { x: 14, y: 14 });
    Object.assign(kicker.player, { x: 4, y: 6, kick: true });
    Object.assign(runner.player, { x: 7, y: 6 });
    if (isGhost) Object.assign(runner.player, { hp: 0, ghostMode: 'ghost', knockout: { cause: 'collapse', tick: 0 } });
    assert.ok(room.combat.placeBomb({ ...kicker.player, x: 5, y: 6 }, room.tick));

    game.handle(kicker, { type: 'input', seq: 1, move: 'right', placeBomb: false });
    game.tick();
    game.handle(kicker, { type: 'input', seq: 2, move: 'none', placeBomb: false });
    while (room.tick < 3) game.tick();
    const [bomb] = room.combat.bombs.values();
    assert.equal(bomb.x, 6);

    game.handle(runner, { type: 'input', seq: 1, move: 'down', placeBomb: false });
    game.tick();
    game.handle(runner, { type: 'input', seq: 2, move: 'none', placeBomb: false });
    assert.deepEqual([runner.player.x, runner.player.y], [7, 7]);
    game.tick();
    if (isGhost) {
      assert.equal(bomb.x, 7);
      assert.ok(bomb.slide);
      return;
    }
    assert.equal(bomb.x, 6);
    assert.equal(bomb.slide, undefined);

    // The bomb can be kicked again once the runner has completed the step.
    while (room.tick < 8) game.tick();
    assert.equal(bomb.x, 6);
    assert.ok(room.combat.kickBomb(6, 6, directions.right, room.tick, kicker.player));
    game.tick();
    game.tick();
    assert.equal(bomb.x, 7);
  });
}

test('in a match, speed shortens steps and kick moves the bomb instead of blocking', () => {
  const game = new Game({ map: makeMap(['.'.repeat(100), ...Array(99).fill('.'.repeat(100))]), now: () => 0, powerUpShare: 0 });
  assert.equal(game.ticksPerStep(0, 0, 0), 4);
  assert.equal(game.ticksPerStep(0, 0, 1), 3);
  assert.equal(game.ticksPerStep(0, 0, 2), 2);

  const client = game.connect(() => {});
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Kicker' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();
  const room = client.room;
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 99, y: 99 });
  const player = client.player;
  Object.assign(player, { x: 10, y: 10, kick: true });
  client.nextMoveTick = 0;
  room.combat.placeBomb(makePlayer(500, 11, 10), room.tick);
  game.movePlayer(player, client, 'right', room);
  assert.equal(player.x, 10, 'the kicker stays put');
  for (let i = 0; i < 10; i++) game.tick();
  const [bomb] = room.combat.bombs.values();
  assert.ok(bomb.x > 11, 'the bomb slid away');
});

test('pierce blasts go through breakable walls and break each one', () => {
  const combat = combatWith(['.+++#+'], 'b');
  combat.hiddenPowerUps.clear();
  const player = makePlayer(1, 0, 0, { blastRange: 5, pierce: true });
  combat.placeBomb(player, 0);
  const [bomb] = combat.snapshot(0).bombs;
  assert.deepEqual(bomb.blastCells.map(({ x }) => x), [0, 1, 2, 3], 'through the crates, stopped by the solid wall');
  const changes = combat.advance(FUSE_TICKS, [player]);
  assert.deepEqual(changes.map(({ x, tile }) => [x, tile]).sort(), [[1, '.'], [2, '.'], [3, '.']]);
  assert.equal(combat.tiles[5], '+', 'the crate behind the solid wall stays');

  const plain = combatWith(['.+++'], 'b');
  plain.placeBomb(makePlayer(2, 0, 0, { blastRange: 5 }), 0);
  assert.deepEqual(plain.snapshot(0).bombs[0].blastCells.map(({ x }) => x), [0, 1], 'without pierce the first crate stops it');
});

test('the detonate key sets off all your bombs at once, but only with the remote power-up', () => {
  const game = new Game({ map: makeMap(Array(100).fill('.'.repeat(100))), now: () => 0, powerUpShare: 0 });
  const client = game.connect(() => {});
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Remote' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();
  const room = client.room;
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 99, y: 99 });
  const player = client.player;
  Object.assign(player, { x: 10, y: 10, maxBombs: 2 });
  room.combat.placeBomb(player, room.tick);
  Object.assign(player, { x: 20, y: 10 });
  room.combat.placeBomb(player, room.tick);
  let seq = 0;
  const press = () => game.handle(client, { type: 'input', seq: ++seq, move: 'none', placeBomb: false, detonate: true });

  press();
  game.tick();
  assert.equal(room.combat.bombs.size, 2, 'no remote, no effect');

  player.remote = true;
  press();
  game.tick();
  assert.equal(room.combat.bombs.size, 0, 'both bombs went off');
  assert.equal(room.combat.explosions.length, 2);
});

test('a player who steps onto the remote can use it on the same tick', () => {
  const game = new Game({ map: makeMap(Array(100).fill('.'.repeat(100))), now: () => 0, powerUpShare: 0 });
  const client = game.connect(() => {});
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Remote' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();
  const room = client.room;
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 99, y: 99 });
  const player = client.player;
  Object.assign(player, { x: 20, y: 10 });
  room.combat.placeBomb(player, room.tick);
  Object.assign(player, { x: 10, y: 10 });
  client.nextMoveTick = 0;
  room.combat.tiles[10 * 100 + 11] = 'd';
  game.handle(client, { type: 'input', seq: 1, move: 'right', placeBomb: false, detonate: true });
  game.tick();
  assert.equal(player.x, 11);
  assert.equal(player.remote, true);
  assert.equal(room.combat.bombs.size, 0, 'the press on the pick-up tick set the bomb off');
});

test('input may carry detonate, which must be a boolean', () => {
  const ok = decode(JSON.stringify({ v: 0, type: 'input', seq: 1, move: 'none', placeBomb: false, detonate: true }));
  assert.equal(ok.message.detonate, true);
  assert.ok(decode(JSON.stringify({ v: 0, type: 'input', seq: 1, move: 'none', placeBomb: false })).message);
  assert.equal(decode(JSON.stringify({ v: 0, type: 'input', seq: 1, move: 'none', placeBomb: false, detonate: 1 })).error.code,
    'INVALID_MESSAGE');
});

test('only clients that ask for power-ups see them; others see floor', () => {
  const map = makeMap(['+' + '.'.repeat(99), ...Array(99).fill('.'.repeat(100))]);
  const game = new Game({ map, now: () => 0, powerUpShare: 1, powerUpRandom: () => 0 });
  const seen = [];
  const connect = options => {
    const messages = [];
    const client = game.connect((type, fields) => messages.push([type, fields]), options);
    seen.push(messages);
    return client;
  };
  const withPowerUps = connect({ binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
    standingsSnapshots: true, powerUpSnapshots: true });
  const without = connect({ binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true, standingsSnapshots: true });
  const json = connect({ powerUpSnapshots: true });
  game.handle(withPowerUps, { type: 'create_room', requestId: 1, displayName: 'One' });
  const { inviteCode } = withPowerUps.room;
  game.handle(without, { type: 'join_room', requestId: 1, displayName: 'Two', inviteCode });
  game.handle(json, { type: 'join_room', requestId: 1, displayName: 'Three', inviteCode });
  for (const client of [withPowerUps, without, json]) game.handle(client, { type: 'client_ready', ready: true });
  game.handle(withPowerUps, { type: 'start_match' });
  game.tick();
  const room = withPowerUps.room;
  room.botControllers.clear();
  for (const player of room.players) Object.assign(player, { x: 50, y: 50 });
  Object.assign(withPowerUps.player, { x: 1, y: 0, blastRange: 2 });
  room.combat.placeBomb(withPowerUps.player, room.tick);
  withPowerUps.player.x = 3;
  for (let i = 0; i < 61; i++) game.tick();

  const decode = messages => {
    const start = messages.findLast(([type]) => type === 'match_start')[1];
    const frame = messages.findLast(([type]) => type === 'snapshot')[1];
    return snapshotReader.decodeBinarySnapshot(frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength),
      { ...start, map: { width: 100, height: 100 } });
  };
  const frames = messages => messages.filter(([type]) => type === 'snapshot').map(([, frame]) => frame);
  const tileChanges = messages => {
    const start = messages.findLast(([type]) => type === 'match_start')[1];
    return frames(messages).flatMap(frame => [...(snapshotReader.decodeBinarySnapshot(
      frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength),
      { ...start, map: { width: 100, height: 100 } }).tileChanges ?? [])]);
  };
  assert.ok(frames(seen[0]).every(frame => frame[0] === 5));
  assert.ok(frames(seen[1]).every(frame => frame[0] === 4));
  // Deltas repeat until acknowledged, so compare the distinct changes.
  assert.deepEqual([...new Map(tileChanges(seen[0]))], [[0, 'b']], 'the power-up client is told the wall became a bomb power-up');
  assert.deepEqual([...new Map(tileChanges(seen[1]))], [[0, '.']]);
  const jsonChanges = seen[2].filter(([type]) => type === 'snapshot').flatMap(([, s]) => s.tileChanges);
  assert.deepEqual(jsonChanges, [{ x: 0, y: 0, tile: 'b' }]);

  // Step onto it and pick it up: the power-up client sees the new state on the player.
  withPowerUps.player.x = 0;
  game.tick();
  assert.equal(room.combat.tiles[0], '.');
  const latest = decode(seen[0]);
  const me = latest.players.find(player => player.playerId === withPowerUps.player.playerId);
  assert.deepEqual(me.powerUps, { bombs: 2, range: 2, speed: 0, kick: false, shield: false, remote: false, pierce: false, throwGlove: false });
  assert.equal(decode(seen[1]).players.find(player => player.playerId === withPowerUps.player.playerId).powerUps, undefined);
  const jsonMe = seen[2].findLast(([type]) => type === 'snapshot')[1].players.find(player => player.playerId === withPowerUps.player.playerId);
  assert.deepEqual(jsonMe.powerUps, { bombs: 2, range: 2, speed: 0, kick: false, shield: false, remote: false, pierce: false, throwGlove: false });
});

test('bombs start with a range of 1 and detonate after 2 seconds, and three range power-ups reach the limit', () => {
  assert.equal(START.range, 1);
  const combat = combatWith(['......', '......'], 'r');
  const player = makePlayer(1, 0, 0);
  combat.placeBomb(player, 0);
  const [bomb] = combat.snapshot(0).bombs;
  assert.equal(bomb.fuseDurationMs, 2000);
  assert.equal(bomb.fuseRemainingMs, 2000);
  assert.equal(bomb.blastCells.length, 3); // Itself, one to the right and the one below.
  for (let i = 0; i < 4; i++) {
    combat.tiles[0] = 'r';
    combat.collect(player, MAX_HEARTS);
  }
  assert.equal(player.blastRange, START.range + 3);
  assert.equal(MAX.range, START.range + 3);

  combat.advance(FUSE_TICKS - 1, []);
  assert.equal(combat.snapshot(FUSE_TICKS - 1).bombs[0].fuseRemainingMs, TICK_MS);
  assert.equal(combat.snapshot(FUSE_TICKS - 1).explosions.length, 0);
  combat.advance(FUSE_TICKS, []);
  assert.equal(combat.snapshot(FUSE_TICKS).bombs.length, 0);
  assert.equal(combat.snapshot(FUSE_TICKS).explosions.length, 1);
});

test('the power-up share must be from 0 to 1', () => {
  assert.throws(() => new Game({ powerUpShare: -0.1 }), /Power-up share/);
  assert.throws(() => new Game({ powerUpShare: 2 }), /Power-up share/);
  assert.throws(() => new Game({ powerUpShare: Number.NaN }), /Power-up share/);
});


// A version 5 frame for one player with 2 bombs, from a real match.
function powerUpFrame() {
  const game = new Game({ map: makeMap(Array(100).fill('.'.repeat(100))), now: () => 0, powerUpShare: 0 });
  const messages = [];
  const client = game.connect((type, fields) => messages.push([type, fields]), { binarySnapshots: true,
    collapseSnapshots: true, rankedSnapshots: true, standingsSnapshots: true, powerUpSnapshots: true });
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Frame' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();
  client.player.maxBombs = 2;
  game.tick();
  const start = messages.findLast(([type]) => type === 'match_start')[1];
  const frame = messages.findLast(([type]) => type === 'snapshot')[1];
  return { bytes: Uint8Array.from(frame), start: { ...start, map: { width: 100, height: 100 } } };
}

test('the snapshot reader returns null for malformed version 5 power-up sections instead of throwing', () => {
  const { bytes, start } = powerUpFrame();
  const read = frame => snapshotReader.decodeBinarySnapshot(frame.buffer, start);
  assert.equal(read(bytes.slice()).players.find(p => p.powerUps)?.powerUps.bombs, 2, 'the real frame reads');

  // The count says the section fills the whole frame, leaving no byte for the standings count.
  const whole = new Uint8Array(31);
  whole[0] = 5;
  whole[30] = 6;
  assert.doesNotThrow(() => read(whole));
  assert.equal(read(whole), null);

  // Bombs or range of 0 never happen: both start at 1.
  const count = bytes.at(-1);
  const entry = bytes.length - 1 - count * 5;
  for (const offset of [1, 2]) {
    const broken = bytes.slice();
    broken[entry + offset] = 0;
    assert.equal(read(broken), null, offset === 1 ? 'bombs 0' : 'range 0');
  }
});

test('collapse clears hidden and uncovered power-ups', () => {
  const combat = combatWith(['+++++', '+...+', '+...+', '+...+', '+++++']);
  assert.equal(combat.hiddenPowerUps.size, 16);
  combat.tiles[1 * 5 + 1] = 'b';
  combat.collapse(1, 0, []);
  for (let y = 0; y < 5; y++) {
    for (let x = 0; x < 5; x++) {
      const edge = x === 0 || y === 0 || x === 4 || y === 4;
      if (edge) assert.equal(combat.tiles[y * 5 + x], '~');
    }
  }
  assert.equal(combat.hiddenPowerUps.size, 0, 'no power-up stays hidden under a hole');
  combat.collapse(2, 1, []);
  assert.equal(combat.tiles[1 * 5 + 1], '~', 'an uncovered power-up falls with its tile');
});

test('real WebSocket negotiates power-ups with powerUps=1', { timeout: 5000 }, async t => {
  const server = createGameServer({ map: makeMap(['+' + '.'.repeat(99), ...Array(99).fill('.'.repeat(100))]) });
  t.after(() => server.close());
  const { port } = await server.listen(0);
  async function connect(query) {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?${query}`);
    const stream = on(ws, 'message', { signal: AbortSignal.timeout(4000) });
    await once(ws, 'open');
    return { ws, stream, send: (type, fields = {}) => ws.send(JSON.stringify({ v: 0, type, ...fields })) };
  }
  async function next(client, type) {
    for (;;) {
      const { value: [bytes, binary] } = await client.stream.next();
      if (binary && type === 'snapshot') return bytes;
      if (!binary) {
        const message = JSON.parse(bytes);
        if (message.type === type) return message;
      }
    }
  }
  const v5 = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1');
  v5.send('create_room', { requestId: 1, displayName: 'Five' });
  const joined = await next(v5, 'joined');
  const v4 = await connect('snapshot=binary-v2&squadRank=1&standings=1');
  const json = await connect('powerUps=1');
  // powerUps=1 needs standings for binary snapshots, so this one stays on version 2.
  const v2 = await connect('snapshot=binary-v2&powerUps=1');
  for (const [client, name] of [[v4, 'Four'], [json, 'Json'], [v2, 'Two']]) {
    client.send('join_room', { requestId: 1, displayName: name, inviteCode: joined.inviteCode });
    await next(client, 'joined');
  }
  const clients = [v5, v4, json, v2];
  for (const client of clients) client.send('client_ready', { ready: true });
  for (;;) {
    const state = await next(v5, 'lobby_state');
    if (state.squadMembers.length === 3 && state.squadMembers.every(member => member.ready)) break;
  }
  v5.send('start_match');
  for (const client of clients) await next(client, 'match_start');
  assert.equal((await next(v5, 'snapshot'))[0], 5);
  assert.equal((await next(v4, 'snapshot'))[0], 4);
  assert.equal((await next(v2, 'snapshot'))[0], 2);
  const jsonSnapshot = await next(json, 'snapshot');
  assert.ok(Array.isArray(jsonSnapshot.players), 'powerUps=1 on its own gets JSON snapshots');
  await Promise.all(clients.map(client => client.stream.return()));
});

test('throw glove (t) is a rare one-time pickup that sets player.throwGlove', () => {
  assert.ok(RARE_POWER_UPS.includes('t'));
  const combat = new Combat(makeMap(['t.']), TICK_MS);
  const player = makePlayer(1, 0, 0);
  assert.deepEqual(combat.collect(player, MAX_HEARTS), { x: 0, y: 0, tile: '.' });
  assert.equal(player.throwGlove, true);
  // Picking up a second one consumes it without changing state.
  combat.tiles[0] = 't';
  assert.deepEqual(combat.collect(player, MAX_HEARTS), { x: 0, y: 0, tile: '.' });
  assert.equal(player.throwGlove, true);
});

test('throw glove lobs a bomb over walls, bombs and players, preserving fuse, owner, range and pierce', () => {
  const combat = new Combat(makeMap(['.+#.....']), TICK_MS);
  const owner = makePlayer(1, 0, 0, { facing: 'right', blastRange: 3, pierce: true, throwGlove: true });
  const blocker = makePlayer(2, 4, 0);
  assert.ok(combat.placeBomb(owner, 0));
  const original = combat.bombs.get(0);
  assert.equal(combat.throwBomb(owner, 5, [owner, blocker]), true);
  assert.equal(combat.bombs.has(0), false);
  const landed = combat.bombs.get(THROW_DISTANCE);
  assert.equal(landed, original);
  assert.deepEqual([landed.x, landed.y], [3, 0]);
  assert.equal(landed.ownerPlayerId, 1);
  assert.equal(landed.ownerSquadId, 1);
  assert.equal(landed.range, 3);
  assert.equal(landed.pierce, true);
  assert.equal(landed.detonateAtMs, FUSE_MS);
  assert.equal(combat.snapshot(5).bombs[0].fuseRemainingMs, FUSE_MS - 5 * TICK_MS);

  // Facing an adjacent resting bomb lobs it over another bomb and a living player.
  const adjacent = new Combat(makeMap(['........']), TICK_MS);
  const thrower = makePlayer(1, 0, 0, { facing: 'right', throwGlove: true });
  const otherBombOwner = makePlayer(2, 1, 0, { blastRange: 2 });
  const obstacleOwner = makePlayer(3, 2, 0);
  const midPlayer = makePlayer(4, 3, 0);
  assert.ok(adjacent.placeBomb(otherBombOwner, 0));
  assert.ok(adjacent.placeBomb(obstacleOwner, 0));
  otherBombOwner.x = 7;
  obstacleOwner.x = 7;
  assert.equal(adjacent.throwBomb(thrower, 1, [thrower, midPlayer, otherBombOwner, obstacleOwner]), true);
  const thrown = adjacent.bombs.get(1 + THROW_DISTANCE);
  assert.ok(thrown, 'adjacent bomb landed 3 tiles past its starting cell, over bomb and player');
  assert.equal(thrown.ownerPlayerId, 2);
  assert.equal(thrown.range, 2);

  // A sliding bomb cannot be thrown.
  const sliding = new Combat(makeMap(['........']), TICK_MS);
  const kicker = makePlayer(1, 0, 0, { facing: 'right', throwGlove: true });
  assert.ok(sliding.placeBomb(makePlayer(2, 1, 0), 0));
  assert.ok(sliding.kickBomb(1, 0, directions.right, 0, kicker));
  assert.equal(sliding.throwBomb(kicker, 1, [kicker]), false);
  assert.ok(sliding.bombs.has(1));
});

test('a thrown bomb bounces forward 1 tile at a time past walls, bombs and living players', () => {
  const map = makeMap(['...#+....']);
  const bounceCombat = new Combat(map, TICK_MS);
  const p1 = makePlayer(1, 0, 0, { facing: 'right', throwGlove: true });
  const p2 = makePlayer(2, 5, 0);
  const p3 = makePlayer(3, 6, 0);
  const ghost = makePlayer(4, 7, 0, { hp: 0, ghostMode: 'ghost' });
  assert.ok(bounceCombat.placeBomb(p1, 0));
  assert.ok(bounceCombat.placeBomb(p2, 0));
  p2.x = 8;
  // Tiles: 3='#', 4='+', 5=bomb, 6=living player, 7=ghost (passable open floor!)
  assert.equal(bounceCombat.throwBomb(p1, 1, [p1, p2, p3, ghost]), true);
  assert.ok(bounceCombat.bombs.has(7), 'bounced past wall, crate, bomb and living player onto tile 7 (ghost tile)');
});

test('a thrown bomb stops safely before map bounds and collapsed (~) tiles, or stays put if completely blocked', () => {
  // Stops safely before collapsed tiles when target distance is collapsed.
  const collapsed = new Combat(makeMap(['...~~']), TICK_MS);
  const p1 = makePlayer(1, 0, 0, { facing: 'right', throwGlove: true });
  assert.ok(collapsed.placeBomb(p1, 0));
  assert.equal(collapsed.throwBomb(p1, 1, [p1]), true);
  assert.ok(collapsed.bombs.has(2), 'dropped safely on tile 2 before collapsed tile 3');

  // Bouncing into a wall directly before collapsed tiles falls back to open floor before the wall.
  const wallBeforeCollapse = new Combat(makeMap(['..+#~~']), TICK_MS);
  const p2 = makePlayer(1, 0, 0, { facing: 'right', throwGlove: true });
  assert.ok(wallBeforeCollapse.placeBomb(p2, 0));
  assert.equal(wallBeforeCollapse.throwBomb(p2, 1, [p2]), true);
  assert.ok(wallBeforeCollapse.bombs.has(1), 'dropped safely at tile 1 before blocked wall and collapse');

  // Near map edge without border wall: clamps safely inside bounds.
  const edge = new Combat(makeMap(['...']), TICK_MS);
  const p3 = makePlayer(1, 0, 0, { facing: 'right', throwGlove: true });
  assert.ok(edge.placeBomb(p3, 0));
  assert.equal(edge.throwBomb(p3, 1, [p3]), true);
  assert.ok(edge.bombs.has(2), 'clamped safely at map edge tile 2');

  // Completely blocked path before collapse/edge leaves the bomb where it is.
  const blocked = new Combat(makeMap(['.##~']), TICK_MS);
  const p4 = makePlayer(1, 0, 0, { facing: 'right', throwGlove: true });
  assert.ok(blocked.placeBomb(p4, 0));
  assert.equal(blocked.throwBomb(p4, 1, [p4]), false);
  assert.ok(blocked.bombs.has(0), 'bomb stays put when no safe landing tile exists');
});

test('input may carry throwBomb as an optional boolean, and game ticks apply it only for living throwGlove holders', () => {
  const ok = decode(JSON.stringify({ v: 0, type: 'input', seq: 1, move: 'none', placeBomb: false, throwBomb: true }));
  assert.equal(ok.message.throwBomb, true);
  assert.ok(decode(JSON.stringify({ v: 0, type: 'input', seq: 1, move: 'none', placeBomb: false })).message);
  assert.equal(decode(JSON.stringify({ v: 0, type: 'input', seq: 1, move: 'none', placeBomb: false, throwBomb: 'yes' })).error.code,
    'INVALID_MESSAGE');

  const game = new Game({ map: makeMap(Array(100).fill('.'.repeat(100))), now: () => 0, powerUpShare: 0 });
  const binaryMessages = [];
  const client = game.connect((type, fields) => binaryMessages.push([type, fields]), {
    binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true, standingsSnapshots: true, powerUpSnapshots: true,
  });
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Thrower' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();
  const room = client.room;
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 99, y: 99 });
  const player = client.player;
  Object.assign(player, { x: 10, y: 10, facing: 'right' });
  room.combat.tiles[10 * 100 + 12] = '#';
  room.combat.placeBomb(player, room.tick);
  let seq = 0;

  // Without throwGlove, throwBomb input has no effect.
  game.handle(client, { type: 'input', seq: ++seq, move: 'none', placeBomb: false, throwBomb: true });
  game.tick();
  assert.ok(room.combat.bombs.has(10 * 100 + 10), 'without throwGlove, bomb stays put');

  // Picking up 't' encodes bit 5 (0x20) in binary v5 snapshots and lets the player throw over the wall.
  room.combat.tiles[10 * 100 + 10] = 't';
  game.handle(client, { type: 'input', seq: ++seq, move: 'none', placeBomb: false, throwBomb: true });
  game.tick();
  assert.equal(player.throwGlove, true);
  assert.ok(room.combat.bombs.has(10 * 100 + 13), 'threw bomb 3 tiles right over the solid wall at x=12 on pickup tick');

  const start = binaryMessages.findLast(([type]) => type === 'match_start')[1];
  const frame = binaryMessages.findLast(([type]) => type === 'snapshot')[1];
  const decoded = snapshotReader.decodeBinarySnapshot(
    frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength),
    { ...start, map: { width: 100, height: 100 } }
  );
  const me = decoded.players.find(p => p.playerId === player.playerId);
  assert.equal(me.powerUps.throwGlove, true);

  // Ghosts cannot throw bombs even if they held throwGlove while alive.
  player.hp = 0;
  player.ghostMode = 'ghost';
  Object.assign(player, { x: 20, y: 20, facing: 'right' });
  room.combat.placeBomb({ playerId: 999, squadId: 999, x: 20, y: 20, blastRange: 1 }, room.tick);
  game.handle(client, { type: 'input', seq: ++seq, move: 'none', placeBomb: false, throwBomb: true });
  game.tick();
  assert.ok(room.combat.bombs.has(20 * 100 + 20), 'ghost cannot throw a bomb');
});
