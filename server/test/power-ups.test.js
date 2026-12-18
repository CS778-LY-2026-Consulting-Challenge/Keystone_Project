import assert from 'node:assert/strict';
import { on, once } from 'node:events';
import test from 'node:test';
import { WebSocket } from 'ws';
import { BotController, forecastDanger } from '../src/bots.js';
import { Combat, FAST_FUSE_MS, FUSE_MS, MAX_HEARTS } from '../src/combat.js';
import { Game } from '../src/game.js';
import {
  DEFAULT_ENABLED_POWER_UPS, MAX, pickPowerUp, POWER_UP_KINDS, POWER_UP_TILES, RARE_POWER_UPS, START, THROW_DISTANCE,
} from '../src/power-ups.js';
import { decode, directions } from '../src/protocol.js';
import { createGameServer } from '../src/server.js';
import snapshotReader from '../../shared/snapshot-reader.js';

const TICK_MS = 50;
const FUSE_TICKS = FUSE_MS / TICK_MS;
const ALL_POWER_UPS_ENABLED = { ...DEFAULT_ENABLED_POWER_UPS, throwGlove: true };

function makeMap(rows) {
  return { width: rows[0].length, height: rows.length, tiles: rows.join('') };
}

function makePlayer(playerId, x, y, extra = {}) {
  return { playerId, squadId: playerId, x, y, facing: 'down', hp: MAX_HEARTS, invulnerableUntilMs: 0,
    maxBombs: START.bombs, blastRange: START.range, speed: START.speed, kick: false, shield: false, ...extra };
}

// A combat whose every breakable wall hides `tile`.
function combatWith(rows, tile = 'b') {
  const roll = Array.from({ length: 1000 }, (_, i) => i / 1000).find(value => pickPowerUp(value, ALL_POWER_UPS_ENABLED) === tile);
  let calls = 0;
  // The first roll of each wall decides whether it hides one (0 < share), the second which kind.
  const random = () => (calls++ % 2 === 0 ? 0 : roll);
  return new Combat(makeMap(rows), TICK_MS, { powerUpShare: 1, enabledPowerUps: ALL_POWER_UPS_ENABLED, random });
}

function detonate(combat, players, tick = FUSE_TICKS) {
  return combat.advance(tick, players);
}

test('each power-up kind can be picked and the share decides how many walls hide one', () => {
  assert.deepEqual(new Set(Array.from({ length: 100 }, (_, i) => pickPowerUp(i / 100, ALL_POWER_UPS_ENABLED))), new Set(POWER_UP_TILES));
  assert.deepEqual(new Set(Array.from({ length: 100 }, (_, i) => pickPowerUp(i / 100))),
    new Set(POWER_UP_TILES.replace('t', '')));
  const none = new Combat(makeMap(['+++', '+.+', '+++']), TICK_MS, { powerUpShare: 0 });
  assert.equal(none.hiddenPowerUps.size, 0);
  const all = combatWith(['+++', '+.+', '+++']);
  assert.equal(all.hiddenPowerUps.size, 8);
});

test('enabledPowerUps restricts hidden power-ups while keeping powerUpShare and relative weights', () => {
  const onlyBombAndRemote = Object.fromEntries(POWER_UP_KINDS.map(kind => [kind, kind === 'bomb' || kind === 'remote']));
  // Bomb has weight 24, remote has weight 4 (total 28): threshold is 24/28.
  assert.equal(pickPowerUp(0, onlyBombAndRemote), 'b');
  assert.equal(pickPowerUp(23.9 / 28, onlyBombAndRemote), 'b');
  assert.equal(pickPowerUp(24 / 28, onlyBombAndRemote), 'd');
  assert.equal(pickPowerUp(0.999999, onlyBombAndRemote), 'd');

  // With powerUpShare = 1 and only bomb+remote enabled, every wall still hides a power-up, drawn only from {b, d}.
  let rollIndex = 0;
  const rolls = [0, 0.1, 0, 0.9, 0, 0.5, 0, 0.95];
  const filtered = new Combat(makeMap(['++++']), TICK_MS, {
    powerUpShare: 1,
    enabledPowerUps: onlyBombAndRemote,
    random: () => rolls[rollIndex++],
  });
  assert.deepEqual([...filtered.hiddenPowerUps.values()], ['b', 'd', 'b', 'd']);

  // Disabling every power-up hides nothing in breakable walls.
  const allOff = Object.fromEntries(POWER_UP_KINDS.map(kind => [kind, false]));
  assert.equal(pickPowerUp(0.5, allOff), null);
  const disabled = new Combat(makeMap(['+++', '+.+', '+++']), TICK_MS, {
    powerUpShare: 1,
    enabledPowerUps: allOff,
    random: () => 0,
  });
  assert.equal(disabled.hiddenPowerUps.size, 0);
  assert.equal(DEFAULT_ENABLED_POWER_UPS.bomb, true);
});

test('new matches hide a power-up when a wall roll is below the default 15% threshold', () => {
  const map = makeMap(['++' + '.'.repeat(14), ...Array(15).fill('.'.repeat(16))]);
  const rolls = [0.149, 0, 0.15];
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
  assert.deepEqual(me.powerUps, { bombs: 2, range: 2, speed: 0, kick: false, shield: false, remote: false, pierce: false, bombPass: false, throwGlove: false, fastFuse: false });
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

  // Bombs or range of 0 never happen: both start at 1. Flags above bit 6 (127) are unknown.
  const count = bytes.at(-1);
  const entry = bytes.length - 1 - count * 5;
  for (const offset of [1, 2]) {
    const broken = bytes.slice();
    broken[entry + offset] = 0;
    assert.equal(read(broken), null, offset === 1 ? 'bombs 0' : 'range 0');
  }
  const badFlags = bytes.slice();
  badFlags[entry + 4] = 128;
  assert.equal(read(badFlags), null, 'unknown flag bit 7 rejected');
});

test('bomb pass boots (w) let living players walk through resting bombs and take precedence over kick (#318)', () => {
  let now = 0;
  const game = new Game({ now: () => now, powerUpShare: 0, botRandom: () => 0.5 });
  const seen = [];
  const client = game.connect((type, fields) => seen.push([type, fields]),
    { binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true, standingsSnapshots: true,
      powerUpSnapshots: true, bombPassSnapshots: true });
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Boots' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();

  const room = client.room;
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 98, y: 98 });
  const me = client.player;
  // Clear a horizontal corridor at y = 1: (1,1) .. (5,1).
  for (let x = 1; x <= 5; x++) room.combat.tiles[1 * 100 + x] = '.';
  Object.assign(me, { x: 1, y: 1, hp: 3, maxBombs: 2, kick: false, bombPass: false });

  // Place a resting bomb at (2, 1): without bombPass, walking right is blocked.
  room.combat.placeBomb({ playerId: 999999, squadId: 999999, x: 2, y: 1, maxBombs: 1, blastRange: 1 }, room.tick);
  client.nextMoveTick = room.tick + 1;
  game.handle(client, { type: 'input', seq: 1, move: 'right', placeBomb: false });
  game.tick();
  assert.deepEqual([me.x, me.y], [1, 1], 'resting bomb blocks movement without bombPass');

  // Put a 'w' pickup under the player and collect it; also give kick to test precedence.
  room.combat.tiles[1 * 100 + 1] = 'w';
  me.kick = true;
  game.handle(client, { type: 'input', seq: 2, move: 'none', placeBomb: false });
  game.tick();
  assert.equal(me.bombPass, true, 'picking up w sets bombPass');
  assert.equal(room.combat.tiles[1 * 100 + 1], '.', 'picked-up w clears the tile');

  // Walking right now enters (2, 1) instead of kicking the bomb, and trying to place a second bomb on (2, 1) fails.
  client.nextMoveTick = room.tick + 1;
  game.handle(client, { type: 'input', seq: 3, move: 'right', placeBomb: true });
  game.tick();
  assert.deepEqual([me.x, me.y], [2, 1], 'bombPass steps directly onto resting bomb even when also holding kick');
  const bomb = room.combat.bombs.get(1 * 100 + 2);
  assert.ok(bomb && !bomb.slide, 'bomb was not kicked when stepping onto it with bombPass');
  assert.equal(room.combat.bombs.size, 1, 'cannot stack a second bomb on top of an existing bomb');

  // Binary v5 snapshot carries bombPass in bit 4 (16).
  const start = { ...seen.find(([type]) => type === 'match_start')[1], map: { width: 100, height: 100 } };
  const frame = seen.findLast(([type]) => type === 'snapshot')[1];
  const decoded = snapshotReader.decodeBinarySnapshot(Uint8Array.from(frame).buffer, start);
  const decodedMe = decoded.players.find(p => p.playerId === me.playerId);
  assert.equal(decodedMe.powerUps.bombPass, true);
  assert.equal(decodedMe.powerUps.kick, true);

  // Active ghosts (hp === 0) do not get bombPass pass-through.
  Object.assign(me, { x: 1, y: 1, hp: 0, ghostMode: 'ghost' });
  client.nextMoveTick = room.tick + 1;
  game.handle(client, { type: 'input', seq: 4, move: 'right', placeBomb: false });
  game.tick();
  assert.deepEqual([me.x, me.y], [1, 1], 'ghosts cannot walk through bombs via bombPass');
});

test('bots seek bomb pass boots (w) and escape through bombs when holding bombPass (#318)', () => {
  const seekCombat = combatWith([
    '#####',
    '#...#',
    '#.#.#',
    '#####',
  ]);
  // Bot at (1, 1) has two legal moves: ['down', 'right']. With random 0.2 (>= 0.15), roaming picks choices[0] ('down').
  const bot = makePlayer(1, 1, 1, { bombPass: false });
  assert.equal(new BotController(() => 0.2, 'advanced').chooseMove(bot, { combat: seekCombat, tick: 1 }, () => undefined, 4), 'down',
    'ordinary roaming picks down when no pickup is present');

  // Advanced bot without bombPass walks right toward 'w' at (3, 1) instead of roaming down.
  seekCombat.tiles[1 * 5 + 3] = 'w';
  assert.equal(new BotController(() => 0.2, 'advanced').chooseMove(bot, { combat: seekCombat, tick: 1 }, () => undefined, 4), 'right',
    'advanced bot seeks w instead of falling back to roaming');

  // Once the bot already holds bombPass, it ignores 'w' and roams down.
  assert.equal(new BotController(() => 0.2, 'advanced').chooseMove({ ...bot, bombPass: true }, { combat: seekCombat, tick: 1 }, () => undefined, 4), 'down',
    'bot holding bombPass ignores additional w pickups');

  // Trapped at (1, 1) behind a resting bomb at (2, 1) with safety at (3, 1):
  // without bombPass cannot escape; with bombPass escapes right through the bomb.
  const escapeCombat = combatWith([
    '#####',
    '#...#',
    '#####',
  ]);
  escapeCombat.placeBomb(makePlayer(99, 2, 1, { blastRange: 1 }), 1);
  // Make (3, 1) safe from blast by putting a bomb only threatening (1, 1) and (2, 1) via custom dangerAt.
  const dangerAt = (x, y) => (y === 1 && (x === 1 || x === 2) ? 20 : undefined);
  const escapeController = new BotController(() => 0.5, 'advanced');
  assert.equal(escapeController.chooseMove(bot, { combat: escapeCombat, tick: 1 }, dangerAt, 4), 'none', 'blocked by bomb without bombPass');
  bot.bombPass = true;
  assert.equal(escapeController.chooseMove(bot, { combat: escapeCombat, tick: 1 }, dangerAt, 4), 'right', 'escapes through bomb with bombPass');
});

test('older powerUps=1 clients without bombPass=1 receive w as floor and no bombPass flag (#318)', () => {
  let now = 0;
  const map = makeMap(['+' + '.'.repeat(99), ...Array(99).fill('.'.repeat(100))]);
  const wRoll = Array.from({ length: 1000 }, (_, i) => i / 1000).find(value => pickPowerUp(value) === 'w');
  const game = new Game({ map, now: () => now, powerUpShare: 1, powerUpRandom: () => wRoll });
  const seen = [];
  const connect = options => {
    const messages = [];
    seen.push(messages);
    return game.connect((type, fields) => messages.push([type, fields]), options);
  };
  const v6WithBoots = connect({ binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
    standingsSnapshots: true, powerUpSnapshots: true, bombPassSnapshots: true, healSnapshots: true });
  const v6Legacy = connect({ binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
    standingsSnapshots: true, powerUpSnapshots: true, healSnapshots: true });
  const jsonWithBoots = connect({ powerUpSnapshots: true, bombPassSnapshots: true });
  const jsonLegacy = connect({ powerUpSnapshots: true });
  const v4BootsOnly = connect({ binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
    standingsSnapshots: true, powerUpSnapshots: false, bombPassSnapshots: true });

  game.handle(v6WithBoots, { type: 'create_room', requestId: 1, displayName: 'New' });
  const inviteCode = seen[0].find(([type]) => type === 'joined')[1].inviteCode;
  for (const [client, name] of [[v6Legacy, 'Old'], [jsonWithBoots, 'JsonNew'], [jsonLegacy, 'JsonOld'], [v4BootsOnly, 'V4']]) {
    game.handle(client, { type: 'join_room', requestId: 1, displayName: name, inviteCode });
  }
  for (const client of [v6WithBoots, v6Legacy, jsonWithBoots, jsonLegacy, v4BootsOnly]) {
    game.handle(client, { type: 'client_ready', ready: true });
  }
  game.handle(v6WithBoots, { type: 'start_match' });
  game.tick();
  const room = v6WithBoots.room;
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 98, y: 98 });
  for (const client of room.members) Object.assign(client.player, { x: 50, y: 50 });

  // Break the wall at (0, 0), which hides 'w' (powerUpRandom = 0.99).
  Object.assign(v6WithBoots.player, { x: 1, y: 0, blastRange: 1, maxBombs: 1 });
  game.handle(v6WithBoots, { type: 'input', seq: 1, move: 'none', placeBomb: true });
  game.tick();
  v6WithBoots.player.x = 5;
  for (let i = 0; i < FUSE_TICKS; i++) game.tick();
  assert.equal(room.combat.tiles[0], 'w');

  const decodeLast = messages => {
    const start = messages.findLast(([type]) => type === 'match_start')[1];
    const frame = messages.findLast(([type]) => type === 'snapshot')[1];
    return snapshotReader.decodeBinarySnapshot(frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength),
      { ...start, map: { width: 100, height: 100 } });
  };
  const allDeltaTiles = messages => {
    const start = messages.findLast(([type]) => type === 'match_start')[1];
    return messages.filter(([type]) => type === 'snapshot').flatMap(([, frame]) => [
      ...(snapshotReader.decodeBinarySnapshot(frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength),
        { ...start, map: { width: 100, height: 100 } }).tileChanges ?? [])
    ]);
  };
  // Delta snapshots: opted-in sees 'w', legacy v6 and v4 see '.', JSON opted-in sees 'w', JSON legacy sees '.'.
  assert.equal(new Map(allDeltaTiles(seen[0])).get(0), 'w');
  assert.equal(new Map(allDeltaTiles(seen[1])).get(0), '.');
  assert.equal(new Map(allDeltaTiles(seen[4])).get(0), '.');
  assert.ok(seen[2].some(([type, s]) => type === 'snapshot' && s.tileChanges.some(c => c.x === 0 && c.y === 0 && c.tile === 'w')));
  assert.ok(!seen[3].some(([type, s]) => type === 'snapshot' && s.tileChanges.some(c => c.tile === 'w')));
  assert.ok(seen[3].some(([type, s]) => type === 'snapshot' && s.tileChanges.some(c => c.x === 0 && c.y === 0 && c.tile === '.')));

  // Forced full snapshot while 'w' is on the map: opted-in gets 'w', legacy gets '.'.
  game.snapshot(room, room.members, { forceFull: true, sync: true });
  assert.equal(decodeLast(seen[0]).fullTiles[0], 'w');
  assert.equal(decodeLast(seen[1]).fullTiles[0], '.');
  assert.ok(!decodeLast(seen[1]).fullTiles.includes('w'));

  // Pick up ONLY 'w': opted-in clients see bombPass: true; legacy clients omit powerUps entirely (no bit 4, no default entry).
  v6WithBoots.player.x = 0;
  v6WithBoots.player.y = 0;
  game.tick();
  assert.equal(v6WithBoots.player.bombPass, true);
  assert.equal(decodeLast(seen[0]).players.find(p => p.playerId === v6WithBoots.player.playerId).powerUps.bombPass, true);
  assert.equal(decodeLast(seen[1]).players.find(p => p.playerId === v6WithBoots.player.playerId).powerUps, undefined);
  assert.equal(seen[2].findLast(([t]) => t === 'snapshot')[1].players.find(p => p.playerId === v6WithBoots.player.playerId).powerUps.bombPass, true);
  assert.equal(seen[3].findLast(([t]) => t === 'snapshot')[1].players.find(p => p.playerId === v6WithBoots.player.playerId).powerUps, undefined);

  // Add kick alongside bombPass: legacy clients receive kick without bombPass (no bit 4, no bombPass key in JSON).
  v6WithBoots.player.kick = true;
  game.tick();
  const newBinMe = decodeLast(seen[0]).players.find(p => p.playerId === v6WithBoots.player.playerId);
  const oldBinMe = decodeLast(seen[1]).players.find(p => p.playerId === v6WithBoots.player.playerId);
  const newJsonMe = seen[2].findLast(([t]) => t === 'snapshot')[1].players.find(p => p.playerId === v6WithBoots.player.playerId);
  const oldJsonMe = seen[3].findLast(([t]) => t === 'snapshot')[1].players.find(p => p.playerId === v6WithBoots.player.playerId);
  assert.equal(newBinMe.powerUps.kick, true);
  assert.equal(newBinMe.powerUps.bombPass, true);
  assert.equal(oldBinMe.powerUps.kick, true);
  assert.equal(oldBinMe.powerUps.bombPass, false);
  assert.equal(newJsonMe.powerUps.kick, true);
  assert.equal(newJsonMe.powerUps.bombPass, true);
  assert.equal(oldJsonMe.powerUps.kick, true);
  assert.equal(Object.hasOwn(oldJsonMe.powerUps, 'bombPass'), false);

  // Confirm raw binary bytes for legacy v6 never set flag bit 4 (flags <= 15).
  const legacyFrame = seen[1].findLast(([t]) => t === 'snapshot')[1];
  const healCount = legacyFrame.readUInt16LE(legacyFrame.length - 2);
  const healStart = legacyFrame.length - (2 + healCount * 6);
  const powerUpCount = legacyFrame[healStart - 1];
  assert.equal(powerUpCount, 1);
  const flags = legacyFrame[healStart - 1 - 5 + 4];
  assert.equal(flags, 1, 'legacy binary frame carries only kick (bit 0), never bombPass (bit 4)');
  assert.equal(seen[4].findLast(([t]) => t === 'snapshot')[1][0], 4, 'bombPass=1 without powerUps=1 stays on version 4');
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

test('fast fuse (f) sets player.fastFuse once, shortens bomb fuse to 1200 ms, and coexists with 2000 ms bombs', () => {
  const fastFuseTicks = FAST_FUSE_MS / TICK_MS;
  assert.equal(FAST_FUSE_MS, 1200);
  assert.equal(fastFuseTicks, 24);

  const combat = new Combat(makeMap(['..........']), TICK_MS);
  const fastPlayer = makePlayer(1, 0, 0, { maxBombs: 2 });
  const normalPlayer = makePlayer(2, 8, 0);

  // A bomb placed before picking up Fast Fuse keeps the normal 2000 ms fuse.
  assert.ok(combat.placeBomb(fastPlayer, 0));
  fastPlayer.x = 2;
  combat.tiles[2] = 'f';
  assert.deepEqual(combat.collect(fastPlayer, MAX_HEARTS), { x: 2, y: 0, tile: '.' });
  assert.equal(fastPlayer.fastFuse, true);
  // Picking up a second Fast Fuse consumes it with no extra effect.
  combat.tiles[2] = 'f';
  assert.deepEqual(combat.collect(fastPlayer, MAX_HEARTS), { x: 2, y: 0, tile: '.' });
  assert.equal(fastPlayer.fastFuse, true);

  // Place a Fast Fuse bomb and a normal bomb on the same tick (tick 1).
  assert.ok(combat.placeBomb(fastPlayer, 1));
  assert.ok(combat.placeBomb(normalPlayer, 1));
  const byX = tick => Object.fromEntries(combat.snapshot(tick).bombs.map(bomb => [bomb.x, bomb]));
  assert.equal(byX(1)[0].fuseDurationMs, FUSE_MS, 'pre-pickup bomb keeps 2000 ms duration');
  assert.equal(byX(1)[0].fuseRemainingMs, FUSE_MS - TICK_MS);
  assert.equal(byX(1)[2].fuseDurationMs, FAST_FUSE_MS, 'fast-fuse bomb reports 1200 ms duration');
  assert.equal(byX(1)[2].fuseRemainingMs, FAST_FUSE_MS);
  assert.equal(byX(1)[8].fuseDurationMs, FUSE_MS, 'normal bomb coexists with 2000 ms duration');
  assert.equal(byX(1)[8].fuseRemainingMs, FUSE_MS);

  // Kicking a Fast Fuse bomb preserves its 1200 ms fuse duration and remaining time.
  assert.ok(combat.kickBomb(2, 0, directions.right, 1, makePlayer(9, 1, 0)));
  combat.slideBombs(3, []);
  const slid = combat.bombs.get(3);
  assert.equal(slid.fuseMs, FAST_FUSE_MS);
  assert.equal(combat.snapshot(3).bombs.find(b => b.bombId === slid.bombId).fuseRemainingMs, FAST_FUSE_MS - 2 * TICK_MS);

  // Throwing a Fast Fuse bomb also preserves its 1200 ms fuse duration and detonation time.
  const throwCombat = new Combat(makeMap(['.+#.....']), TICK_MS);
  const fastThrower = makePlayer(1, 0, 0, { facing: 'right', throwGlove: true, fastFuse: true });
  assert.ok(throwCombat.placeBomb(fastThrower, 2));
  assert.equal(throwCombat.throwBomb(fastThrower, 5, [fastThrower]), true);
  const thrownFast = throwCombat.bombs.get(THROW_DISTANCE);
  assert.equal(thrownFast.fuseMs, FAST_FUSE_MS);
  assert.equal(thrownFast.detonateAtMs, 2 * TICK_MS + FAST_FUSE_MS);
  assert.equal(throwCombat.snapshot(5).bombs[0].fuseDurationMs, FAST_FUSE_MS);
  assert.equal(throwCombat.snapshot(5).bombs[0].fuseRemainingMs, FAST_FUSE_MS - 3 * TICK_MS);

  // One tick before Fast Fuse detonation (tick 24): 50 ms left, still active.
  combat.advance(1 + fastFuseTicks - 1, []);
  assert.equal(combat.snapshot(1 + fastFuseTicks - 1).bombs.find(b => b.bombId === slid.bombId).fuseRemainingMs, TICK_MS);
  assert.equal(combat.snapshot(1 + fastFuseTicks - 1).explosions.length, 0);

  // On tick 25 (1 + 24): Fast Fuse bomb detonates while both 2000 ms bombs stay active.
  combat.advance(1 + fastFuseTicks, []);
  const afterFast = combat.snapshot(1 + fastFuseTicks);
  assert.equal(afterFast.explosions.length, 1);
  assert.equal(afterFast.explosions[0].explosionId, slid.bombId);
  assert.equal(afterFast.bombs.length, 2);
  assert.equal(afterFast.bombs.find(b => b.x === 0).fuseDurationMs, FUSE_MS);
  assert.equal(afterFast.bombs.find(b => b.x === 8).fuseRemainingMs, FUSE_MS - FAST_FUSE_MS);

  // Normal bombs detonate on their own 40-tick schedules.
  combat.advance(FUSE_TICKS, []);
  assert.deepEqual(combat.snapshot(FUSE_TICKS).bombs.map(b => b.x), [8]);
  combat.advance(1 + FUSE_TICKS, []);
  assert.equal(combat.snapshot(1 + FUSE_TICKS).bombs.length, 0);
});

test('fast fuse bombs honor earliest detonation across chain reactions, remote detonation, and volcanic vents', () => {
  const fastFuseTicks = FAST_FUSE_MS / TICK_MS;

  // Chain 1: a later Fast Fuse bomb triggers an earlier normal bomb on the Fast Fuse tick (tick 34 < tick 40).
  const chainFastFirst = new Combat(makeMap(['.....']), TICK_MS);
  chainFastFirst.placeBomb(makePlayer(1, 1, 0), 0);
  chainFastFirst.placeBomb(makePlayer(2, 2, 0, { fastFuse: true }), 10);
  chainFastFirst.advance(10 + fastFuseTicks - 1, []);
  assert.equal(chainFastFirst.bombs.size, 2);
  chainFastFirst.advance(10 + fastFuseTicks, []);
  assert.equal(chainFastFirst.bombs.size, 0);
  assert.equal(chainFastFirst.explosions.length, 2, 'fast-fuse bomb chains the earlier normal bomb at tick 34');

  // Chain 2: an earlier normal bomb triggers a later Fast Fuse bomb on the normal tick (tick 40 < tick 44).
  const chainNormalFirst = new Combat(makeMap(['.....']), TICK_MS);
  chainNormalFirst.placeBomb(makePlayer(1, 1, 0), 0);
  chainNormalFirst.placeBomb(makePlayer(2, 2, 0, { fastFuse: true }), 20);
  chainNormalFirst.advance(FUSE_TICKS - 1, []);
  assert.equal(chainNormalFirst.bombs.size, 2);
  chainNormalFirst.advance(FUSE_TICKS, []);
  assert.equal(chainNormalFirst.bombs.size, 0);
  assert.equal(chainNormalFirst.explosions.length, 2, 'normal bomb chains the later fast-fuse bomb at tick 40');

  // Remote detonation still triggers a Fast Fuse bomb immediately before 1200 ms.
  const remoteCombat = new Combat(makeMap(['...']), TICK_MS);
  const remoteOwner = makePlayer(1, 1, 0, { fastFuse: true, remote: true });
  remoteCombat.placeBomb(remoteOwner, 0);
  assert.equal(remoteCombat.detonateOwn(remoteOwner, 5), 1);
  remoteCombat.advance(5, []);
  assert.equal(remoteCombat.bombs.size, 0);
  assert.equal(remoteCombat.explosions.length, 1);

  // Volcanic vent instant detonation triggers a Fast Fuse bomb immediately during eruption,
  // while a calm vent lets Fast Fuse detonate on its own 1200 ms timer.
  const size = 16;
  const ventAt = 5 * size + 5;
  const terrain = '.'.repeat(ventAt) + 'v' + '.'.repeat(size * size - ventAt - 1);
  const game = new Game({ map: { ...makeMap(Array(size).fill('.'.repeat(size))), terrain }, now: () => 0, powerUpShare: 0 });
  const host = game.connect(() => {}, { powerUpSnapshots: true, fastFuseSnapshots: true });
  game.handle(host, { type: 'create_room', requestId: 1, displayName: 'Vent' });
  assert.ok(game.controlMatch(host.room, 'start'));
  const room = host.room;
  room.botControllers.clear();
  for (const player of room.players) Object.assign(player, { x: 14, y: 14 });
  Object.assign(host.player, { x: 5, y: 5, fastFuse: true });

  // Calm vent at tick 1 (50 ms): Fast Fuse bomb detonates at tick 25 (1250 ms), well before eruption at 10000 ms.
  assert.ok(room.combat.placeBomb(host.player, room.tick));
  host.player.x = 10;
  for (let i = 0; i < fastFuseTicks - 1; i++) game.tick();
  assert.equal(room.combat.bombs.size, 1);
  game.tick();
  assert.equal(room.combat.bombs.size, 0, 'fast-fuse bomb detonates at 1200 ms on a calm vent');

  // Erupting vent at tick 200 (10000 ms): Fast Fuse bomb placed on tick 200 detonates immediately on that tick.
  room.tick = 199;
  Object.assign(host.player, { x: 5, y: 5 });
  game.handle(host, { type: 'input', seq: 1, move: 'none', placeBomb: true });
  game.tick();
  assert.equal(room.tick, 200);
  assert.equal(room.combat.bombs.size, 0, 'erupting vent detonates a fast-fuse bomb immediately');
  assert.equal(room.combat.explosions.length, 1);
});

test('bots forecast fast-fuse detonation and chains, seek f over roaming, and check shorter self-escape fuse', () => {
  const fastFuseTicks = FAST_FUSE_MS / TICK_MS;
  const width = 16;
  const tile = (x, y) => y * width + x;

  // 1. forecastDanger() propagates fast-fuse tick (24) through a chained normal bomb (40),
  //    so a regular bot dodges 5 ticks before tick 24 (on tick 19) rather than waiting for tick 35.
  const combat = new Combat(makeMap(Array(width).fill('.'.repeat(width))), TICK_MS);
  combat.placeBomb(makePlayer(1, 2, 4, { fastFuse: true }), 0);
  combat.placeBomb(makePlayer(2, 3, 4), 0);
  const dangerAt = forecastDanger(combat, null);
  assert.equal(dangerAt(2, 4), fastFuseTicks);
  assert.equal(dangerAt(4, 4), fastFuseTicks, 'chained normal bomb inherits the faster detonation tick');

  const regular = new BotController(() => 0.5, 'regular');
  regular.nextTurnTick = 1000;
  const regularBot = makePlayer(3, 4, 4);
  assert.equal(regular.chooseMove(regularBot, { combat, tick: fastFuseTicks - 6 }, dangerAt, 4), 'none',
    'regular bot stays idle 6 ticks before fast-fuse detonation');
  assert.notEqual(regular.chooseMove(regularBot, { combat, tick: fastFuseTicks - 5 }, dangerAt, 4), 'none',
    'regular bot dodges 5 ticks before fast-fuse detonation');

  // 2. Advanced bot seeks 'f' when needed and falls back to roaming ('down') without 'f' or when already holding it.
  //    With walls blocking up and left, open choices are ['down', 'right']; random 0.2 chooses 'down' when roaming.
  const seekMap = Array.from({ length: width }, () => '.'.repeat(width));
  const makeSeekRoom = () => {
    const c = new Combat(makeMap(seekMap), TICK_MS);
    c.tiles[tile(4, 3)] = '#';
    c.tiles[tile(3, 4)] = '#';
    return c;
  };
  const noPickup = makeSeekRoom();
  const roamBot = new BotController(() => 0.2, 'advanced');
  assert.equal(roamBot.chooseMove(makePlayer(4, 4, 4), { combat: noPickup, tick: 1 }, () => undefined, 4), 'down',
    'ordinary roaming chooses down when no fast-fuse pickup is present');

  const withPickup = makeSeekRoom();
  withPickup.tiles[tile(5, 4)] = 'f';
  const seekBot = new BotController(() => 0.2, 'advanced');
  assert.equal(seekBot.chooseMove(makePlayer(4, 4, 4), { combat: withPickup, tick: 1 }, () => undefined, 4), 'right',
    'advanced bot turns right toward f instead of roaming down');

  const alreadyHolding = new BotController(() => 0.2, 'advanced');
  assert.equal(
    alreadyHolding.chooseMove(makePlayer(4, 4, 4, { fastFuse: true }), { combat: withPickup, tick: 1 }, () => undefined, 4),
    'down',
    'advanced bot stops seeking f once it already holds Fast Fuse'
  );

  // 3. Advanced bot wantsBomb() uses its own shorter 1200 ms fuse when checking escape routes.
  //    In a 1-tile corridor with moveInterval = 6 (quicksand) and blastRange = 4, reaching safety at x = 7 takes
  //    4 steps after firstMoveTick (2 + 4 * 6 = 26): safe for a 40-tick bomb (tick 41), fatal for a 24-tick bomb (tick 25).
  const corridor = new Combat(makeMap(Array(width).fill('.'.repeat(width))), TICK_MS);
  for (let x = 0; x <= 7; x++) {
    corridor.tiles[tile(x, 1)] = '#';
    corridor.tiles[tile(x, 3)] = '#';
  }
  corridor.tiles[tile(0, 2)] = '#';
  corridor.tiles[tile(1, 2)] = '+';
  const normalPlanner = new BotController(() => 0.5, 'advanced');
  normalPlanner.nextBombTick = 1;
  normalPlanner.nextMoveTick = 1;
  assert.equal(
    normalPlanner.wantsBomb(makePlayer(5, 2, 2, { blastRange: 4, fastFuse: false }),
      { combat: corridor, players: [], tick: 1 }, () => undefined, 6),
    true,
    'without Fast Fuse, a 26-tick escape succeeds against a 40-tick fuse'
  );
  const fastPlanner = new BotController(() => 0.5, 'advanced');
  fastPlanner.nextBombTick = 1;
  fastPlanner.nextMoveTick = 1;
  assert.equal(
    fastPlanner.wantsBomb(makePlayer(5, 2, 2, { blastRange: 4, fastFuse: true }),
      { combat: corridor, players: [], tick: 1 }, () => undefined, 6),
    false,
    'with Fast Fuse, wantsBomb refuses a bomb whose escape exceeds the 24-tick fuse'
  );
});

test('fastFuse=1 negotiates f tiles, flag bit 6, pickup eligibility, and per-bomb fuseDurationMs over WebSocket', { timeout: 5000 }, async t => {
  const server = createGameServer({ map: makeMap(['+' + '.'.repeat(99), ...Array(99).fill('.'.repeat(100))]), powerUpShare: 0 });
  t.after(() => server.close());
  const { port } = await server.listen(0);
  const decodeFrame = (frame, start) => snapshotReader.decodeBinarySnapshot(
    frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength), start
  );
  async function connect(query) {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?${query}`);
    t.after(() => ws.terminate());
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
  async function nextTick(client, minTick, binary) {
    for (;;) {
      const snap = await next(client, 'snapshot');
      const tick = binary ? snap.readUInt32LE(1) : snap.tick;
      if (tick >= minTick) return snap;
    }
  }

  const modernBin = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1&fastFuse=1');
  modernBin.send('create_room', { requestId: 1, displayName: 'ModernBin' });
  const joined = await next(modernBin, 'joined');
  const legacyBin = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1');
  const modernJson = await connect('powerUps=1&fastFuse=1');
  const legacyJson = await connect('powerUps=1');
  for (const [client, name] of [[legacyBin, 'LegacyBin'], [modernJson, 'ModernJson'], [legacyJson, 'LegacyJson']]) {
    client.send('join_room', { requestId: 1, displayName: name, inviteCode: joined.inviteCode });
    await next(client, 'joined');
  }
  const clients = [modernBin, legacyBin, modernJson, legacyJson];
  for (const client of clients) client.send('client_ready', { ready: true });
  for (;;) {
    const state = await next(modernBin, 'lobby_state');
    const members = state.squads.flatMap(squad => squad.members);
    if (members.length === 4 && members.every(member => member.ready)) break;
  }
  modernBin.send('start_match');
  const modernBinStart = await next(modernBin, 'match_start');
  const legacyBinStart = await next(legacyBin, 'match_start');
  await next(modernJson, 'match_start');
  await next(legacyJson, 'match_start');
  await next(modernBin, 'snapshot');
  await next(legacyBin, 'snapshot');
  await next(modernJson, 'snapshot');
  await next(legacyJson, 'snapshot');

  const room = server.game.rooms.get(joined.inviteCode);
  room.botControllers.clear();
  for (const player of room.players) Object.assign(player, { x: 50, y: 50 });
  const [mBinSeat, lBinSeat, mJsonSeat, lJsonSeat] = [...room.members];
  // Acknowledge tick 0 so subsequent binary updates arrive as deltas.
  modernBin.send('snapshot_ack', { tick: 0 });
  legacyBin.send('snapshot_ack', { tick: 0 });

  // Place a Fast Fuse tile 'f' at (2, 2) via wall destruction and check visibility across all 4 clients.
  const fIndex = 2 * 100 + 2;
  room.combat.tiles[fIndex] = '+';
  room.combat.hiddenPowerUps.set(fIndex, 'f');
  room.combat.placeBomb(makePlayer(999, 3, 2), room.tick);
  room.combat.bombs.get(2 * 100 + 3).detonateAtMs = (room.tick + 1) * TICK_MS;
  const uncoverTick = room.tick + 1;
  const [mBinUncover, lBinUncover, mJsonUncover, lJsonUncover] = await Promise.all([
    nextTick(modernBin, uncoverTick, true),
    nextTick(legacyBin, uncoverTick, true),
    nextTick(modernJson, uncoverTick, false),
    nextTick(legacyJson, uncoverTick, false),
  ]);
  assert.equal(decodeFrame(mBinUncover, modernBinStart).tileChanges.get(fIndex), 'f', 'modern binary delta sees f');
  assert.equal(decodeFrame(lBinUncover, legacyBinStart).tileChanges.get(fIndex), '.', 'legacy binary delta sees floor');
  assert.deepEqual(mJsonUncover.tileChanges.find(c => c.x === 2 && c.y === 2), { x: 2, y: 2, tile: 'f' });
  assert.deepEqual(lJsonUncover.tileChanges.find(c => c.x === 2 && c.y === 2), { x: 2, y: 2, tile: '.' });

  // Verify full-map sync also hides 'f' from legacy binary while preserving 'f' for modern binary.
  modernBin.send('snapshot_sync', { tick: -1 });
  legacyBin.send('snapshot_sync', { tick: -1 });
  const [mBinFull, lBinFull] = await Promise.all([
    (async () => {
      for (;;) {
        const s = decodeFrame(await next(modernBin, 'snapshot'), modernBinStart);
        if (s.fullTiles !== undefined) return s;
      }
    })(),
    (async () => {
      for (;;) {
        const s = decodeFrame(await next(legacyBin, 'snapshot'), legacyBinStart);
        if (s.fullTiles !== undefined) return s;
      }
    })(),
  ]);
  assert.equal(mBinFull.fullTiles[fIndex], 'f', 'modern binary full map contains f');
  assert.equal(lBinFull.fullTiles[fIndex], '.', 'legacy binary full map hides f as floor');

  // Legacy human stepping onto 'f' leaves it on the floor and keeps normal 2000 ms bombs.
  Object.assign(lBinSeat.player, { x: 2, y: 2 });
  const afterLegacyStepTick = room.tick + 2;
  await nextTick(modernBin, afterLegacyStepTick, true);
  assert.equal(room.combat.tiles[fIndex], 'f', 'legacy human does not collect invisible f');
  assert.equal(lBinSeat.player.fastFuse, false);
  Object.assign(lBinSeat.player, { x: 10, y: 10 });

  // Modern human steps onto 'f', collects it, and places a 1200 ms bomb alongside legacy human's 2000 ms bomb.
  Object.assign(mBinSeat.player, { x: 2, y: 2 });
  const afterPickupTick = room.tick + 2;
  const [mBinPicked, lBinPicked, mJsonPicked, lJsonPicked] = await Promise.all([
    nextTick(modernBin, afterPickupTick, true),
    nextTick(legacyBin, afterPickupTick, true),
    nextTick(modernJson, afterPickupTick, false),
    nextTick(legacyJson, afterPickupTick, false),
  ]);
  assert.equal(mBinSeat.player.fastFuse, true);
  const mId = mBinSeat.player.playerId;
  const mBinDecoded = decodeFrame(mBinPicked, modernBinStart);
  assert.equal(mBinDecoded.players.find(p => p.playerId === mId).powerUps.fastFuse, true);
  // Check raw wire flags byte for bit 6 (0x40 = 64) in modern binary v6 frame (last 2 bytes are u16 healCount = 0).
  const mHealCount = mBinPicked.readUInt16LE(mBinPicked.length - 2);
  const mPowerUpStart = mBinPicked.length - 2 - mHealCount * 6 - 1 - 5;
  assert.equal(mBinPicked[mPowerUpStart + 4], 0x40, 'binary flags byte encodes fastFuse in bit 6 (0x40)');

  // Legacy clients omit powerUps for a fastFuse-only player (never sending bit 6 or fastFuse).
  assert.equal(decodeFrame(lBinPicked, legacyBinStart).players.find(p => p.playerId === mId).powerUps, undefined);
  assert.equal(mJsonPicked.players.find(p => p.playerId === mId).powerUps.fastFuse, true);
  assert.equal(lJsonPicked.players.find(p => p.playerId === mId).powerUps, undefined);

  // When a player holds throwGlove (without fastFuse or alongside fastFuse), legacy powerUps=1 clients still see throwGlove (bit 5) without bit 6.
  mBinSeat.player.throwGlove = true;
  Object.assign(mBinSeat.player, { x: 20, y: 20 });
  Object.assign(lBinSeat.player, { x: 30, y: 30 });
  room.combat.placeBomb(mBinSeat.player, room.tick);
  room.combat.placeBomb(lBinSeat.player, room.tick);
  const bombsTick = room.tick + 1;
  const [mBinBombs, lBinBombs, mJsonBombs, lJsonBombs] = await Promise.all([
    nextTick(modernBin, bombsTick, true),
    nextTick(legacyBin, bombsTick, true),
    nextTick(modernJson, bombsTick, false),
    nextTick(legacyJson, bombsTick, false),
  ]);
  const lBinDecodedBombs = decodeFrame(lBinBombs, legacyBinStart);
  const lHealCount = lBinBombs.readUInt16LE(lBinBombs.length - 2);
  const lPowerUpCount = lBinBombs[lBinBombs.length - 2 - lHealCount * 6 - 1];
  assert.equal(lPowerUpCount, 1);
  const lPowerUpStart = lBinBombs.length - 2 - lHealCount * 6 - 1 - 5;
  assert.equal(lBinBombs[lPowerUpStart + 4], 0x20, 'legacy binary frame carries throwGlove (bit 5) without bit 6');
  assert.deepEqual(lJsonBombs.players.find(p => p.playerId === mId).powerUps, {
    bombs: 1, range: 1, speed: 0, kick: false, shield: false, remote: false, pierce: false, throwGlove: true,
  });
  assert.equal(mJsonBombs.players.find(p => p.playerId === mId).powerUps.fastFuse, true);
  assert.equal(mJsonBombs.players.find(p => p.playerId === mId).powerUps.throwGlove, true);
  assert.equal(decodeFrame(mBinBombs, modernBinStart).players.find(p => p.playerId === mId).powerUps.fastFuse, true);
  assert.equal(decodeFrame(mBinBombs, modernBinStart).players.find(p => p.playerId === mId).powerUps.throwGlove, true);

  // All clients see each bomb's own fuseDurationMs (1200 vs 2000) simultaneously.
  for (const snap of [decodeFrame(mBinBombs, modernBinStart), lBinDecodedBombs, mJsonBombs, lJsonBombs]) {
    const fastBomb = snap.bombs.find(b => b.x === 20 && b.y === 20);
    const normalBomb = snap.bombs.find(b => b.x === 30 && b.y === 30);
    assert.equal(fastBomb.fuseDurationMs, FAST_FUSE_MS);
    assert.equal(normalBomb.fuseDurationMs, FUSE_MS);
    assert.ok(fastBomb.fuseRemainingMs <= FAST_FUSE_MS && normalBomb.fuseRemainingMs > FAST_FUSE_MS);
  }

  // Reader rejects unknown flag bit 7 (128) while accepting bits 0-6 (0x7f).
  const broken = Buffer.from(mBinPicked);
  broken[mPowerUpStart + 4] = 128;
  assert.equal(decodeFrame(broken, modernBinStart), null, 'rejects unknown flag bit 128');
  const allKnown = Buffer.from(mBinPicked);
  allKnown[mPowerUpStart + 4] = 0x7f;
  const decodedAll = decodeFrame(allKnown, modernBinStart);
  assert.ok(decodedAll);
  assert.deepEqual(decodedAll.players.find(p => p.playerId === mId).powerUps, {
    bombs: 1, range: 1, speed: 0, kick: true, shield: true, remote: true, pierce: true, bombPass: true, throwGlove: true, fastFuse: true,
  });

  // Unused seats kept alive in the room.
  assert.ok(mJsonSeat.player && lJsonSeat.player);
  await Promise.all(clients.map(client => client.stream.return()));
});

test('bombPass=1 and fastFuse=1 filter w/bombPass and f/fastFuse independently per client', () => {
  const map = makeMap(Array(100).fill('.'.repeat(100)));
  const game = new Game({ map, now: () => 0, powerUpShare: 0 });
  const decodeBin = (messages) => {
    const start = { ...messages.findLast(([type]) => type === 'match_start')[1], map: { width: 100, height: 100 } };
    const frame = messages.findLast(([type]) => type === 'snapshot')[1];
    return {
      frame,
      decoded: snapshotReader.decodeBinarySnapshot(frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength), start),
    };
  };
  const connect = (options) => {
    const messages = [];
    const client = game.connect((type, fields) => messages.push([type, fields]), options);
    client.messages = messages;
    return client;
  };
  const baseBin = { binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true, standingsSnapshots: true, powerUpSnapshots: true };
  const bothBin = connect({ ...baseBin, bombPassSnapshots: true, fastFuseSnapshots: true });
  const passOnlyBin = connect({ ...baseBin, bombPassSnapshots: true });
  const fuseOnlyBin = connect({ ...baseBin, fastFuseSnapshots: true });
  const neitherBin = connect(baseBin);
  const passOnlyJson = connect({ powerUpSnapshots: true, bombPassSnapshots: true });
  const fuseOnlyJson = connect({ powerUpSnapshots: true, fastFuseSnapshots: true });
  const neitherJson = connect({ powerUpSnapshots: true });
  const all = [bothBin, passOnlyBin, fuseOnlyBin, neitherBin, passOnlyJson, fuseOnlyJson, neitherJson];

  game.handle(bothBin, { type: 'create_room', requestId: 1, displayName: 'Both' });
  const { inviteCode } = bothBin.room;
  for (const [index, client] of all.slice(1).entries()) {
    game.handle(client, { type: 'join_room', requestId: 1, displayName: `C${index}`, inviteCode });
  }
  for (const client of all) game.handle(client, { type: 'client_ready', ready: true });
  game.handle(bothBin, { type: 'start_match' });
  game.tick();

  const room = bothBin.room;
  room.botControllers.clear();
  for (const p of room.players) Object.assign(p, { x: 50, y: 50 });
  // Acknowledge tick 0 on binary clients so the next tick delivers deltas, then verify full sync too.
  for (const c of [bothBin, passOnlyBin, fuseOnlyBin, neitherBin]) game.handle(c, { type: 'snapshot_ack', tick: 0 });

  // Uncover both 'w' at (1, 0) and 'f' at (2, 0), and give three players bombPass-only, fastFuse-only, and both.
  const wIdx = 1;
  const fIdx = 2;
  room.combat.tiles[wIdx] = '+';
  room.combat.tiles[fIdx] = '+';
  room.combat.hiddenPowerUps.set(wIdx, 'w');
  room.combat.hiddenPowerUps.set(fIdx, 'f');
  room.combat.placeBomb(makePlayer(999, 1, 1, { blastRange: 2 }), room.tick);
  room.combat.placeBomb(makePlayer(998, 2, 1, { blastRange: 2 }), room.tick);
  for (const bomb of room.combat.bombs.values()) bomb.detonateAtMs = (room.tick + 1) * TICK_MS;

  const pPassOnly = room.bots[0];
  const pFuseOnly = room.bots[1];
  const pBoth = room.bots[2];
  pPassOnly.bombPass = true;
  pFuseOnly.fastFuse = true;
  pBoth.bombPass = true;
  pBoth.fastFuse = true;
  game.tick();

  // Check delta tile visibility and per-player powerUps across all 4 capability combinations.
  const bBoth = decodeBin(bothBin.messages).decoded;
  const bPass = decodeBin(passOnlyBin.messages).decoded;
  const bFuse = decodeBin(fuseOnlyBin.messages).decoded;
  const bNone = decodeBin(neitherBin.messages).decoded;
  assert.deepEqual([bBoth.tileChanges.get(wIdx), bBoth.tileChanges.get(fIdx)], ['w', 'f']);
  assert.deepEqual([bPass.tileChanges.get(wIdx), bPass.tileChanges.get(fIdx)], ['w', '.']);
  assert.deepEqual([bFuse.tileChanges.get(wIdx), bFuse.tileChanges.get(fIdx)], ['.', 'f']);
  assert.deepEqual([bNone.tileChanges.get(wIdx), bNone.tileChanges.get(fIdx)], ['.', '.']);

  const pu = (snap, player) => snap.players.find(p => p.playerId === player.playerId).powerUps;
  assert.equal(pu(bBoth, pPassOnly).bombPass, true);
  assert.equal(pu(bBoth, pFuseOnly).fastFuse, true);
  assert.equal(pu(bBoth, pBoth).bombPass, true);
  assert.equal(pu(bBoth, pBoth).fastFuse, true);

  assert.equal(pu(bPass, pPassOnly).bombPass, true);
  assert.equal(pu(bPass, pFuseOnly), undefined, 'bombPass-only client omits fastFuse-only player');
  assert.equal(pu(bPass, pBoth).bombPass, true);
  assert.equal(pu(bPass, pBoth).fastFuse, false, 'bombPass-only client never receives bit 6');

  assert.equal(pu(bFuse, pPassOnly), undefined, 'fastFuse-only client omits bombPass-only player');
  assert.equal(pu(bFuse, pFuseOnly).fastFuse, true);
  assert.equal(pu(bFuse, pBoth).bombPass, false, 'fastFuse-only client never receives bit 4');
  assert.equal(pu(bFuse, pBoth).fastFuse, true);

  assert.equal(pu(bNone, pPassOnly), undefined);
  assert.equal(pu(bNone, pFuseOnly), undefined);
  assert.equal(pu(bNone, pBoth), undefined, 'legacy powerUps-only client omits player holding only bombPass + fastFuse');

  const jPass = passOnlyJson.messages.findLast(([type]) => type === 'snapshot')[1];
  const jFuse = fuseOnlyJson.messages.findLast(([type]) => type === 'snapshot')[1];
  const jNone = neitherJson.messages.findLast(([type]) => type === 'snapshot')[1];
  assert.deepEqual(jPass.tileChanges.find(c => c.x === 1 && c.y === 0).tile, 'w');
  assert.deepEqual(jPass.tileChanges.find(c => c.x === 2 && c.y === 0).tile, '.');
  assert.deepEqual(jFuse.tileChanges.find(c => c.x === 1 && c.y === 0).tile, '.');
  assert.deepEqual(jFuse.tileChanges.find(c => c.x === 2 && c.y === 0).tile, 'f');
  assert.deepEqual(jNone.tileChanges.find(c => c.x === 1 && c.y === 0).tile, '.');
  assert.deepEqual(jNone.tileChanges.find(c => c.x === 2 && c.y === 0).tile, '.');
  assert.equal(pu(jPass, pFuseOnly), undefined);
  assert.equal(Object.hasOwn(pu(jPass, pBoth), 'fastFuse'), false);
  assert.equal(pu(jPass, pBoth).bombPass, true);
  assert.equal(pu(jFuse, pPassOnly), undefined);
  assert.equal(Object.hasOwn(pu(jFuse, pBoth), 'bombPass'), false);
  assert.equal(pu(jFuse, pBoth).fastFuse, true);
  assert.equal(pu(jNone, pBoth), undefined);

  // Full-map sync also filters 'w' and 'f' independently.
  for (const c of [bothBin, passOnlyBin, fuseOnlyBin, neitherBin]) game.handle(c, { type: 'snapshot_sync', tick: -1 });
  assert.deepEqual([decodeBin(bothBin.messages).decoded.fullTiles[wIdx], decodeBin(bothBin.messages).decoded.fullTiles[fIdx]], ['w', 'f']);
  assert.deepEqual([decodeBin(passOnlyBin.messages).decoded.fullTiles[wIdx], decodeBin(passOnlyBin.messages).decoded.fullTiles[fIdx]], ['w', '.']);
  assert.deepEqual([decodeBin(fuseOnlyBin.messages).decoded.fullTiles[wIdx], decodeBin(fuseOnlyBin.messages).decoded.fullTiles[fIdx]], ['.', 'f']);
  assert.deepEqual([decodeBin(neitherBin.messages).decoded.fullTiles[wIdx], decodeBin(neitherBin.messages).decoded.fullTiles[fIdx]], ['.', '.']);
});

test('real WebSocket negotiates bombPass=1 separately from powerUps=1 (#318)', { timeout: 5000 }, async t => {
  const server = createGameServer({ map: makeMap(Array(100).fill('.'.repeat(100))) });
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
  const optedIn = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1&bombPass=1');
  optedIn.send('create_room', { requestId: 1, displayName: 'New' });
  const joined = await next(optedIn, 'joined');
  const legacyV6 = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1');
  const jsonBoots = await connect('powerUps=1&bombPass=1');
  const jsonLegacy = await connect('powerUps=1');
  const bootsWithoutPowerUps = await connect('snapshot=binary-v2&squadRank=1&standings=1&bombPass=1');
  for (const [client, name] of [[legacyV6, 'Old'], [jsonBoots, 'JsonNew'], [jsonLegacy, 'JsonOld'], [bootsWithoutPowerUps, 'NoPU']]) {
    client.send('join_room', { requestId: 1, displayName: name, inviteCode: joined.inviteCode });
    await next(client, 'joined');
  }
  const clients = [optedIn, legacyV6, jsonBoots, jsonLegacy, bootsWithoutPowerUps];
  for (const client of clients) client.send('client_ready', { ready: true });
  for (;;) {
    const state = await next(optedIn, 'lobby_state');
    if (state.squadMembers.length === 3 && state.squadMembers.every(member => member.ready)) break;
  }
  optedIn.send('start_match');
  const starts = new Map();
  for (const client of clients) starts.set(client, { ...(await next(client, 'match_start')), map: { width: 100, height: 100 } });
  for (const client of clients) await next(client, 'snapshot');

  // Put a 'w' tile on the map and give the host bombPass + kick, then request a sync full snapshot from each client.
  const [room] = server.game.rooms.values();
  room.combat.tiles[5] = 'w';
  room.fullTiles = null;
  room.mapChanges.set(5, room.tick + 1);
  room.lastMapChangeTick = room.tick + 1;
  const host = room.players[0];
  host.bombPass = true;
  host.kick = true;

  // Trigger a full snapshot via snapshot_sync (tick: -1) for binary clients, and check the next tick for JSON clients.
  optedIn.send('snapshot_sync', { tick: -1 });
  legacyV6.send('snapshot_sync', { tick: -1 });
  bootsWithoutPowerUps.send('snapshot_sync', { tick: -1 });

  const waitForFull = async (client) => {
    for (;;) {
      const frame = await next(client, 'snapshot');
      const decoded = snapshotReader.decodeBinarySnapshot(Uint8Array.from(frame).buffer, starts.get(client));
      if (decoded.fullTiles && decoded.players.find(p => p.playerId === host.playerId)) {
        return { frame, decoded };
      }
    }
  };
  const newBin = await waitForFull(optedIn);
  const oldBin = await waitForFull(legacyV6);
  const v4Bin = await waitForFull(bootsWithoutPowerUps);
  assert.equal(newBin.frame[0], 6);
  assert.equal(oldBin.frame[0], 6);
  assert.equal(v4Bin.frame[0], 4, 'bombPass=1 alone does not opt into v5/v6 power-ups');
  assert.equal(newBin.decoded.fullTiles[5], 'w', 'opted-in v6 receives w tile');
  assert.equal(oldBin.decoded.fullTiles[5], '.', 'legacy v6 receives w as floor');
  assert.ok(!oldBin.decoded.fullTiles.includes('w'), 'legacy v6 full map never contains w');
  assert.equal(newBin.decoded.players.find(p => p.playerId === host.playerId).powerUps.bombPass, true);
  assert.equal(oldBin.decoded.players.find(p => p.playerId === host.playerId).powerUps.bombPass, false);
  assert.equal(oldBin.decoded.players.find(p => p.playerId === host.playerId).powerUps.kick, true);

  const nextJsonWithKick = async (client) => {
    for (;;) {
      const snap = await next(client, 'snapshot');
      const found = snap.players.find(p => p.playerId === host.playerId);
      if (found?.powerUps?.kick) return found.powerUps;
    }
  };
  const newJsonPU = await nextJsonWithKick(jsonBoots);
  const oldJsonPU = await nextJsonWithKick(jsonLegacy);
  assert.equal(newJsonPU.bombPass, true, 'JSON powerUps=1&bombPass=1 gets bombPass');
  assert.equal(Object.hasOwn(oldJsonPU, 'bombPass'), false, 'JSON powerUps=1 without bombPass=1 omits bombPass');
  await Promise.all(clients.map(client => client.stream.return()));
});

test('mixed-version room: legacy player leaves w on the floor and can still kick a bomb afterward (#318)', () => {
  let now = 0;
  const map = makeMap(Array(100).fill('.'.repeat(100)));
  const game = new Game({ map, now: () => now, powerUpShare: 0, botRandom: () => 0.5 });
  const optedIn = game.connect(() => {}, {
    binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
    standingsSnapshots: true, powerUpSnapshots: true, bombPassSnapshots: true, healSnapshots: true
  });
  const legacy = game.connect(() => {}, {
    binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
    standingsSnapshots: true, powerUpSnapshots: true, healSnapshots: true
  });
  let inviteCode;
  optedIn.send = (type, fields) => { if (type === 'joined') inviteCode = fields.inviteCode; };
  game.handle(optedIn, { type: 'create_room', requestId: 1, displayName: 'New' });
  game.handle(legacy, { type: 'join_room', requestId: 1, displayName: 'Old', inviteCode });
  game.handle(optedIn, { type: 'client_ready', ready: true });
  game.handle(legacy, { type: 'client_ready', ready: true });
  game.handle(optedIn, { type: 'start_match' });
  game.tick();

  const room = optedIn.room;
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 98, y: 98 });
  // Put legacy player with Kick at (1, 1), Bomb Pass boots 'w' at (2, 1), and a resting bomb at (3, 1).
  Object.assign(legacy.player, { x: 1, y: 1, hp: 3, kick: true, bombPass: false });
  Object.assign(optedIn.player, { x: 1, y: 3, hp: 3, kick: true, bombPass: false });
  room.combat.tiles[1 * 100 + 2] = 'w';
  room.combat.placeBomb({ playerId: 999999, squadId: 999999, x: 3, y: 1, maxBombs: 1, blastRange: 1 }, room.tick);

  // Legacy player steps onto (2, 1): does not collect 'w', leaving it on the floor.
  legacy.nextMoveTick = room.tick + 1;
  game.handle(legacy, { type: 'input', seq: 1, move: 'right', placeBomb: false });
  game.tick();
  assert.deepEqual([legacy.player.x, legacy.player.y], [2, 1]);
  assert.equal(legacy.player.bombPass, false, 'legacy client without bombPass=1 does not collect w');
  assert.equal(room.combat.tiles[1 * 100 + 2], 'w', 'w stays on the floor for eligible players');

  // Legacy player then steps right into the resting bomb at (3, 1): kicks it instead of walking onto it.
  legacy.nextMoveTick = room.tick + 1;
  game.handle(legacy, { type: 'input', seq: 2, move: 'right', placeBomb: false });
  game.tick();
  assert.deepEqual([legacy.player.x, legacy.player.y], [2, 1], 'legacy player stays put while kicking the bomb');
  const kickedBomb = [...room.combat.bombs.values()][0];
  assert.ok(kickedBomb.slide && kickedBomb.slide.dx === 1 && kickedBomb.slide.dy === 0,
    'legacy player still kicks the bomb after stepping on w');
  game.tick();
  game.tick();
  assert.equal(kickedBomb.x, 4, 'kicked bomb slides right as expected');

  // Move legacy player out of the way and let the opted-in player step onto (2, 1): collects 'w'.
  legacy.player.y = 5;
  Object.assign(optedIn.player, { x: 1, y: 1 });
  optedIn.nextMoveTick = room.tick + 1;
  game.handle(optedIn, { type: 'input', seq: 1, move: 'right', placeBomb: false });
  game.tick();
  assert.equal(optedIn.player.bombPass, true, 'opted-in bombPass=1 player collects w');
  assert.equal(room.combat.tiles[1 * 100 + 2], '.', 'w clears once an eligible player collects it');

  // Bots remain eligible to collect 'w' as well.
  const bot = room.bots[0];
  const botController = new BotController(() => 0.5, 'beginner');
  botController.nextMoveTick = room.tick + 10;
  room.botControllers.set(bot, botController);
  Object.assign(bot, { x: 10, y: 10, hp: 3, bombPass: false });
  room.combat.tiles[10 * 100 + 10] = 'w';
  game.tick();
  assert.equal(bot.bombPass, true, 'bots still collect w in a mixed-version room');
  assert.equal(room.combat.tiles[10 * 100 + 10], '.');
});

test('real WebSocket mixed-version: legacy player stepping on w still kicks a resting bomb (#318)', { timeout: 5000 }, async t => {
  const server = createGameServer({ map: makeMap(Array(100).fill('.'.repeat(100))), powerUpShare: 0 });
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
  const optedIn = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1&bombPass=1');
  optedIn.send('create_room', { requestId: 1, displayName: 'New' });
  const joined = await next(optedIn, 'joined');
  const legacy = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1');
  legacy.send('join_room', { requestId: 1, displayName: 'Old', inviteCode: joined.inviteCode });
  await next(legacy, 'joined');
  for (const client of [optedIn, legacy]) client.send('client_ready', { ready: true });
  for (;;) {
    const state = await next(optedIn, 'lobby_state');
    if (state.squadMembers.length === 2 && state.squadMembers.every(member => member.ready)) break;
  }
  optedIn.send('start_match');
  const legacyStart = { ...(await next(legacy, 'match_start')), map: { width: 100, height: 100 } };
  await next(optedIn, 'match_start');
  await next(legacy, 'snapshot');
  await next(optedIn, 'snapshot');

  const [room] = server.game.rooms.values();
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 98, y: 98 });
  const legacyMember = [...room.members].find(m => !m.bombPassSnapshots);
  Object.assign(legacyMember.player, { x: 1, y: 1, hp: 3, kick: true, bombPass: false });
  room.combat.tiles[1 * 100 + 2] = 'w';
  room.combat.placeBomb({ playerId: 999999, squadId: 999999, x: 3, y: 1, maxBombs: 1, blastRange: 1 }, room.tick);

  // Legacy client holds right over real WebSocket: steps onto (2, 1), leaves 'w', then kicks the bomb at (3, 1).
  legacy.send('input', { seq: 1, move: 'right', placeBomb: false });
  let kicked = false;
  for (let i = 0; i < 40; i++) {
    const frame = await next(legacy, 'snapshot');
    const decoded = snapshotReader.decodeBinarySnapshot(Uint8Array.from(frame).buffer, legacyStart);
    assert.ok(decoded, 'legacy v6 frame always decodes');
    legacy.send('snapshot_ack', { tick: decoded.tick });
    const me = decoded.players.find(p => p.playerId === legacyMember.player.playerId);
    assert.equal(me.powerUps?.bombPass, false, 'legacy player never receives bombPass');
    const bomb = decoded.bombs[0];
    if (bomb && bomb.x > 3) {
      assert.equal(me.x, 2, 'legacy player kicked the bomb from (2, 1) without walking onto (3, 1)');
      kicked = true;
      break;
    }
  }
  assert.equal(kicked, true, 'legacy player kicked the bomb after stepping over w');
  assert.equal(legacyMember.player.bombPass, false);
  assert.equal(room.combat.tiles[1 * 100 + 2], 'w', 'w remains on the floor');
  await Promise.all([optedIn, legacy].map(client => client.stream.return()));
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
