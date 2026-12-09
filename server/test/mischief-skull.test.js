import assert from 'node:assert/strict';
import { on, once } from 'node:events';
import test from 'node:test';
import { WebSocket } from 'ws';
import { Combat, FUSE_MS, MAX_HEARTS } from '../src/combat.js';
import { Game, VENT_CALM_MS, VENT_WARNING_MS } from '../src/game.js';
import {
  CURSE_DURATION_MS, CURSE_SLOW_EXTRA_TICKS, CURSE_TRANSFER_COOLDOWN_MS, CURSE_TYPES,
  POWER_UPS, POWER_UP_TILES, START, isSkull, pickCurse, pickPowerUp, reverseMove,
} from '../src/power-ups.js';
import { createGameServer } from '../src/server.js';
import { encodeSnapshot } from '../src/snapshot-codec.js';
import snapshotReader from '../../shared/snapshot-reader.js';

const TICK_MS = 50;
const FUSE_TICKS = FUSE_MS / TICK_MS;

function makeMap(rows, terrainRows = null) {
  return {
    width: rows[0].length,
    height: rows.length,
    tiles: rows.join(''),
    ...(terrainRows ? { terrain: terrainRows.join('') } : {}),
  };
}

function makePlayer(playerId, x, y, extra = {}) {
  return {
    playerId, squadId: playerId, x, y, facing: 'down', hp: MAX_HEARTS, invulnerableUntilMs: 0,
    maxBombs: START.bombs, blastRange: START.range, speed: START.speed, kick: false, shield: false,
    remote: false, pierce: false, curse: null, ...extra,
  };
}

// Deterministic roll in [0, 1) that maps to the requested curse type.
function curseRollFor(type) {
  const index = CURSE_TYPES.indexOf(type);
  assert.ok(index >= 0, `unknown curse type ${type}`);
  return (index + 0.5) / CURSE_TYPES.length;
}

// Sets up a deterministic match with two human players on a 16x16 open map (bots parked out of the way).
function setupMatch({
  map = makeMap(Array(16).fill('.'.repeat(16))),
  curseRandom = () => curseRollFor('reverse'),
  powerUpShare = 0,
  powerUpRandom = () => 0,
  curseDurationMs = CURSE_DURATION_MS,
  curseTransferCooldownMs = CURSE_TRANSFER_COOLDOWN_MS,
  botRandom = () => 0.5,
  firstOptions = { powerUpSnapshots: true, curseSnapshots: true },
  secondOptions = { powerUpSnapshots: true, curseSnapshots: true },
} = {}) {
  let now = 0;
  const game = new Game({
    map, now: () => now, powerUpShare, powerUpRandom, curseRandom, curseDurationMs, curseTransferCooldownMs, botRandom,
  });
  function connect(options) {
    const messages = [];
    const client = game.connect((type, fields) => messages.push([type, fields]), options);
    return {
      client,
      messages,
      send: fields => game.handle(client, fields),
      last: (type = 'snapshot') => messages.findLast(([kind]) => kind === type)?.[1],
    };
  }
  const first = connect(firstOptions);
  first.send({ type: 'create_room', requestId: 1, displayName: 'Alice' });
  const room = first.client.room;
  const second = connect(secondOptions);
  second.send({ type: 'join_room', requestId: 1, displayName: 'Bob', inviteCode: room.inviteCode });
  assert.ok(game.controlMatch(room, 'start'));
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 15, y: 15 });
  Object.assign(first.client.player, { x: 4, y: 4, facing: 'down' });
  Object.assign(second.client.player, { x: 10, y: 10, facing: 'down' });
  return {
    game, room, first, second, connect,
    tile: (x, y) => y * map.width + x,
    advance: (ticks = 1) => {
      for (let i = 0; i < ticks; i++) {
        now += TICK_MS;
        game.tick();
      }
    },
    setNow: ms => { now = ms; },
  };
}

test('Mischief Skull is tile c with a low spawn weight and deterministic curse selection', () => {
  assert.equal(POWER_UPS.c, 'skull');
  assert.ok(POWER_UP_TILES.includes('c'));
  assert.equal(isSkull('c'), true);
  assert.equal(isSkull('b'), false);

  const samples = Array.from({ length: 1000 }, (_, i) => pickPowerUp(i / 1000));
  const skullCount = samples.filter(tile => tile === 'c').length;
  const bombCount = samples.filter(tile => tile === 'b').length;
  assert.ok(skullCount > 0 && skullCount < bombCount / 2, `expected low skull share, got ${skullCount}/1000`);

  for (const curseType of CURSE_TYPES) {
    assert.equal(pickCurse(curseRollFor(curseType)), curseType);
  }
  assert.equal(reverseMove('up'), 'down');
  assert.equal(reverseMove('down'), 'up');
  assert.equal(reverseMove('left'), 'right');
  assert.equal(reverseMove('right'), 'left');
  assert.equal(reverseMove('none'), 'none');
});

test('reverse curse inverts movement directions, facing, and bomb kicks until it expires', () => {
  const { game, room, first, tile, advance } = setupMatch({ curseRandom: () => curseRollFor('reverse') });
  const player = first.client.player;
  room.combat.tiles[tile(5, 4)] = 'c';

  // Step onto the skull on tick 1; collect() applies reverse for 8000 ms (expires at elapsedMs 8050, tick 161).
  let seq = 0;
  first.send({ type: 'input', seq: ++seq, move: 'right', placeBomb: false });
  advance(1);
  assert.deepEqual([player.x, player.y], [5, 4]);
  assert.equal(room.combat.tiles[tile(5, 4)], '.');
  assert.equal(player.curse.type, 'reverse');
  assert.equal(player.curse.expiresAtMs, TICK_MS + CURSE_DURATION_MS);

  // Wait for move cooldown (nextMoveTick = 5), then test all 4 directions inverted.
  first.send({ type: 'input', seq: ++seq, move: 'none', placeBomb: false });
  advance(3);
  first.send({ type: 'input', seq: ++seq, move: 'right', placeBomb: false });
  advance(1); // tick 5: right -> left
  assert.deepEqual([player.x, player.y, player.facing], [4, 4, 'left']);

  first.send({ type: 'input', seq: ++seq, move: 'none', placeBomb: false });
  advance(3);
  first.send({ type: 'input', seq: ++seq, move: 'left', placeBomb: false });
  advance(1); // tick 9: left -> right
  assert.deepEqual([player.x, player.y, player.facing], [5, 4, 'right']);

  first.send({ type: 'input', seq: ++seq, move: 'none', placeBomb: false });
  advance(3);
  first.send({ type: 'input', seq: ++seq, move: 'up', placeBomb: false });
  advance(1); // tick 13: up -> down
  assert.deepEqual([player.x, player.y, player.facing], [5, 5, 'down']);

  first.send({ type: 'input', seq: ++seq, move: 'none', placeBomb: false });
  advance(3);
  first.send({ type: 'input', seq: ++seq, move: 'down', placeBomb: false });
  advance(1); // tick 17: down -> up
  assert.deepEqual([player.x, player.y, player.facing], [5, 4, 'up']);

  // Kicking a bomb while reversed kicks in the inverted direction.
  player.kick = true;
  room.combat.placeBomb(makePlayer(999, 4, 4), room.tick);
  first.send({ type: 'input', seq: ++seq, move: 'none', placeBomb: false });
  advance(3);
  first.send({ type: 'input', seq: ++seq, move: 'right', placeBomb: false });
  advance(1); // tick 21: right -> left into bomb at (4, 4)
  first.send({ type: 'input', seq: ++seq, move: 'none', placeBomb: false });
  advance(2);
  assert.equal(room.combat.bombs.get(tile(3, 4))?.x, 3, 'kicked bomb slid left when pressing right under reverse');
  room.combat.bombs.clear();

  // At tick 160 (elapsedMs = 8000), curse still has 50 ms left.
  while (room.tick < 160) advance(1);
  const beforeExpiry = first.last().players.find(p => p.playerId === player.playerId);
  assert.deepEqual(beforeExpiry.curse, { type: 'reverse', remainingMs: 50 });

  // At tick 161 (elapsedMs = 8050), curse expires BEFORE movement so pressing right moves right again.
  first.send({ type: 'input', seq: ++seq, move: 'right', placeBomb: false });
  advance(1);
  assert.equal(player.curse, null);
  assert.deepEqual([player.x, player.y, player.facing], [6, 4, 'right']);
  const afterExpiry = first.last().players.find(p => p.playerId === player.playerId);
  assert.equal(afterExpiry.curse, undefined);
});

test('slow curse adds +2 ticks per step across speeds and terrains, and restores normal speed on expiry', () => {
  const terrainRows = Array(16).fill('.'.repeat(16));
  terrainRows[1] = '.imq' + '.'.repeat(12);
  const map = makeMap(Array(16).fill('.'.repeat(16)), terrainRows);
  const { game, room, first, tile, advance } = setupMatch({ map, curseRandom: () => curseRollFor('slow'), curseDurationMs: 1000 });

  // Verify ticksPerStep formula directly across speeds and terrain.
  assert.equal(game.ticksPerStep(0, 1, 0, room.combat, true), 4 + CURSE_SLOW_EXTRA_TICKS);
  assert.equal(game.ticksPerStep(0, 1, 1, room.combat, true), 3 + CURSE_SLOW_EXTRA_TICKS);
  assert.equal(game.ticksPerStep(0, 1, 2, room.combat, true), 2 + CURSE_SLOW_EXTRA_TICKS);
  assert.equal(game.ticksPerStep(1, 1, 0, room.combat, true), 3 + CURSE_SLOW_EXTRA_TICKS); // ice
  assert.equal(game.ticksPerStep(2, 1, 0, room.combat, true), 5 + CURSE_SLOW_EXTRA_TICKS); // mud
  assert.equal(game.ticksPerStep(3, 1, 0, room.combat, true), 6 + CURSE_SLOW_EXTRA_TICKS); // quicksand

  const player = first.client.player;
  Object.assign(player, { x: 2, y: 4 });
  room.combat.tiles[tile(3, 4)] = 'c';
  first.send({ type: 'input', seq: 1, move: 'right', placeBomb: false });
  advance(1); // tick 1: steps to (3, 4) with normal 4-tick cooldown (nextMoveTick = 5), picks up 'c' (expires tick 21)
  assert.equal(player.curse.type, 'slow');

  const stepTicks = [];
  let prevX = player.x;
  for (let i = 0; i < 28; i++) {
    advance(1);
    if (player.x !== prevX) {
      stepTicks.push(room.tick);
      prevX = player.x;
    }
  }
  // Tick 5 (normal cooldown finished) -> slow step (+6 -> 11) -> slow (+6 -> 17) -> slow (+6 -> 23; expired at tick 21, next step at 23 uses normal +4 -> 27).
  assert.deepEqual(stepTicks, [5, 11, 17, 23, 27]);
});

test('no_bomb curse prevents bomb placement while active and allows placement once expired', () => {
  const { room, first, tile, advance } = setupMatch({ curseRandom: () => curseRollFor('no_bomb'), curseDurationMs: 250 });
  const player = first.client.player;
  room.combat.tiles[tile(5, 4)] = 'c';

  let seq = 0;
  first.send({ type: 'input', seq: ++seq, move: 'right', placeBomb: true });
  advance(1); // tick 1: steps onto 'c', gets no_bomb before placement -> placement blocked on same tick
  assert.equal(player.curse.type, 'no_bomb');
  assert.equal(room.combat.bombs.size, 0);

  // Still blocked on ticks 2..5.
  for (let i = 0; i < 4; i++) {
    first.send({ type: 'input', seq: ++seq, move: 'none', placeBomb: true });
    advance(1);
    assert.equal(room.combat.bombs.size, 0);
  }
  // Tick 6 (elapsedMs = 300 >= 50 + 250): expired, placement succeeds.
  first.send({ type: 'input', seq: ++seq, move: 'none', placeBomb: true });
  advance(1);
  assert.equal(player.curse, null);
  assert.equal(room.combat.bombs.size, 1);
});

test('auto_bomb curse automatically drops bombs on open floor up to bomb capacity', () => {
  const { room, first, tile, advance } = setupMatch({ curseRandom: () => curseRollFor('auto_bomb'), curseDurationMs: 1000 });
  const player = first.client.player;
  player.maxBombs = 2;
  room.combat.tiles[tile(5, 4)] = 'c';

  let seq = 0;
  first.send({ type: 'input', seq: ++seq, move: 'right', placeBomb: false });
  advance(1); // tick 1: picks up 'c' at (5, 4), auto_bomb immediately drops bomb #1 at (5, 4)
  assert.equal(player.curse.type, 'auto_bomb');
  assert.ok(room.combat.bombs.has(tile(5, 4)), 'first bomb dropped automatically on pickup tile');
  assert.equal(room.combat.bombs.size, 1);

  // Standing still on the bomb tile does not stack a second bomb.
  first.send({ type: 'input', seq: ++seq, move: 'none', placeBomb: false });
  advance(3);
  assert.equal(room.combat.bombs.size, 1);

  // Stepping onto open floor (6, 4) drops bomb #2 automatically; stepping to (7, 4) respects maxBombs = 2.
  first.send({ type: 'input', seq: ++seq, move: 'right', placeBomb: false });
  advance(1); // tick 5: steps to (6, 4) -> bomb #2
  assert.ok(room.combat.bombs.has(tile(6, 4)), 'second bomb dropped automatically on next open tile');
  assert.equal(room.combat.bombs.size, 2);

  advance(4); // tick 9: steps to (7, 4), but capacity (2) is full
  assert.deepEqual([player.x, player.y], [7, 4]);
  assert.equal(room.combat.bombs.size, 2);
});

test('contact transfer passes remaining curse on shared or adjacent tiles with cooldown preventing ping-pong', () => {
  const { room, first, second, tile, advance } = setupMatch({
    curseRandom: () => curseRollFor('reverse'),
    curseDurationMs: 8000,
    curseTransferCooldownMs: 1000,
  });
  const alice = first.client.player;
  const bob = second.client.player;
  Object.assign(alice, { x: 4, y: 4 });
  Object.assign(bob, { x: 7, y: 4 }); // distance 2 after Alice steps to (5, 4) -> no transfer yet
  room.combat.tiles[tile(5, 4)] = 'c';

  let seq = 0;
  first.send({ type: 'input', seq: ++seq, move: 'right', placeBomb: false });
  advance(1); // tick 1: Alice picks up skull at (5, 4), expiresAtMs = 8050
  assert.equal(alice.curse.type, 'reverse');
  assert.equal(bob.curse, null);

  // Diagonal (distance 2) does not transfer.
  Object.assign(bob, { x: 6, y: 5 });
  first.send({ type: 'input', seq: ++seq, move: 'none', placeBomb: false });
  advance(1); // tick 2
  assert.equal(alice.curse.type, 'reverse');
  assert.equal(bob.curse, null);

  // Adjacent (distance 1) transfers remaining curse to Bob on tick 3 (elapsedMs = 150) with 1000 ms cooldown.
  Object.assign(bob, { x: 6, y: 4 });
  advance(1); // tick 3
  assert.equal(alice.curse, null, 'Alice lost the curse after transfer');
  assert.equal(bob.curse.type, 'reverse');
  assert.equal(bob.curse.expiresAtMs, 8050, 'remaining duration preserved');
  assert.equal(bob.curse.transferCooldownUntilMs, 150 + 1000);

  // Staying adjacent (or even sharing the same tile) during the cooldown does NOT ping-pong back to Alice.
  Object.assign(bob, { x: 5, y: 4 });
  advance(19); // ticks 4..22 (elapsedMs = 1100 < 1150)
  assert.equal(alice.curse, null, 'cooldown prevents ping-pong');
  assert.equal(bob.curse.type, 'reverse');

  // Tick 23 (elapsedMs = 1150): cooldown elapsed, Bob transfers remaining curse back to Alice on shared tile!
  advance(1);
  assert.equal(bob.curse, null);
  assert.equal(alice.curse.type, 'reverse');
  assert.equal(alice.curse.expiresAtMs, 8050);

  // Knocked-out or already-cursed players do not receive a transfer.
  advance(19); // ticks 24..42 (still in Alice's cooldown, elapsedMs = 2100 < 2150)
  bob.hp = 0;
  advance(1); // tick 43 (elapsedMs = 2150): cooldown expired, but Bob is knocked out
  assert.equal(alice.curse.type, 'reverse', 'does not transfer to knocked-out player');
  assert.equal(bob.curse, null);

  bob.hp = 3;
  bob.curse = { type: 'slow', expiresAtMs: 9000, transferCooldownUntilMs: 9000 };
  advance(1);
  assert.equal(alice.curse.type, 'reverse', 'does not overwrite an already-cursed player');
  assert.equal(bob.curse.type, 'slow');
});

test('curses clear on bomb, collapse, vent, and disconnect knockouts and skulls never drop on knockout', () => {
  // 1. Bomb knockout clears curse and does not drop 'c'.
  const bombMatch = setupMatch({ curseRandom: () => curseRollFor('slow') });
  const victim = bombMatch.first.client.player;
  victim.hp = 1;
  victim.maxBombs = 2;
  victim.curse = { type: 'slow', expiresAtMs: 8000, transferCooldownUntilMs: 0 };
  bombMatch.room.combat.placeBomb(makePlayer(999, 5, 4), bombMatch.room.tick);
  bombMatch.advance(FUSE_TICKS);
  assert.equal(victim.hp, 0);
  assert.equal(victim.curse, null);
  assert.equal(bombMatch.room.combat.tiles.includes('c'), false, 'skull is never dropped on knockout');

  // 2. Collapse knockout clears curse.
  const collapseMatch = setupMatch();
  const collapsed = collapseMatch.first.client.player;
  const firstWaveTick = collapseMatch.game.collapseWaves[0].atMs / TICK_MS;
  Object.assign(collapsed, { x: 0, y: 0, curse: { type: 'reverse', expiresAtMs: firstWaveTick * TICK_MS + 10_000, transferCooldownUntilMs: 0 } });
  collapseMatch.room.tick = firstWaveTick - 1;
  collapseMatch.advance(1);
  assert.equal(collapsed.hp, 0);
  assert.equal(collapsed.curse, null);

  // 3. Vent knockout clears curse.
  const terrainRows = Array(16).fill('.'.repeat(16));
  terrainRows[4] = '....v' + '.'.repeat(11);
  const ventMatch = setupMatch({ map: makeMap(Array(16).fill('.'.repeat(16)), terrainRows) });
  const vented = ventMatch.first.client.player;
  Object.assign(vented, { x: 4, y: 4, hp: 1, curse: { type: 'no_bomb', expiresAtMs: 90_000, transferCooldownUntilMs: 0 } });
  ventMatch.room.tick = (VENT_CALM_MS + VENT_WARNING_MS) / TICK_MS - 1;
  ventMatch.advance(1);
  assert.equal(vented.hp, 0);
  assert.equal(vented.curse, null);

  // 4. Voluntary disconnect knockout clears curse immediately.
  const dcMatch = setupMatch();
  const leaver = dcMatch.first.client.player;
  leaver.curse = { type: 'auto_bomb', expiresAtMs: 8000, transferCooldownUntilMs: 0 };
  dcMatch.game.disconnect(dcMatch.first.client, { voluntary: true });
  assert.equal(leaver.hp, 0);
  assert.equal(leaver.curse, null);
});

test('blasts burn uncovered skulls on floor without burning one uncovered on the same tick', () => {
  const skullRoll = Array.from({ length: 1000 }, (_, i) => i / 1000).find(roll => pickPowerUp(roll) === 'c');
  let calls = 0;
  const combat = new Combat(makeMap(['#######', '#..c.+#', '#######']), TICK_MS, {
    powerUpShare: 1,
    random: () => (calls++ % 2 === 0 ? 0 : skullRoll),
  });
  combat.tiles[combat.width + 3] = 'c';
  const owner = makePlayer(1, 1, 1, { blastRange: 4 });
  combat.placeBomb(owner, 0);
  const changes = combat.advance(FUSE_TICKS, [makePlayer(2, 1, 1, { hp: 0 })]);
  assert.deepEqual(changes.sort((a, b) => a.x - b.x), [
    { x: 3, y: 1, tile: '.' },
    { x: 5, y: 1, tile: 'c' },
  ]);

  // A subsequent blast burns the newly uncovered skull.
  combat.placeBomb(makePlayer(1, 4, 1, { blastRange: 1 }), 100);
  const burned = combat.advance(100 + FUSE_TICKS, []);
  assert.deepEqual(burned, [{ x: 5, y: 1, tile: '.' }]);
});

test('bots do not seek skulls and avoid walking onto skull tiles when possible', () => {
  for (const difficulty of ['beginner', 'regular', 'advanced']) {
    const map = makeMap(Array(16).fill('.'.repeat(16)));
    const game = new Game({ map, now: () => 0, botRandom: () => 0.5, powerUpShare: 0 });
    const host = game.connect(() => {});
    game.handle(host, { type: 'create_room', requestId: 1, displayName: 'Host' });
    assert.ok(game.controlMatch(host.room, 'start'));
    const room = host.room;
    const [bot, controller] = [...room.botControllers].find(([, ctrl]) => ctrl.difficulty === difficulty);
    room.botControllers.clear();
    room.botControllers.set(bot, controller);
    for (const player of room.players) Object.assign(player, { x: 15, y: 15 });
    Object.assign(bot, { x: 4, y: 4 });
    controller.nextBombTick = Infinity;
    controller.nextTurnTick = 1000;
    // Put a skull right ahead of the bot's current heading, and walls on two other sides leaving only one safe floor (4, 3).
    controller.move = 'right';
    room.combat.tiles[4 * 16 + 5] = 'c';
    room.combat.tiles[4 * 16 + 3] = '#';
    room.combat.tiles[5 * 16 + 4] = '#';

    game.tick();
    assert.deepEqual([bot.x, bot.y], [4, 3], `${difficulty} bot avoids stepping onto skull tile`);
    assert.equal(bot.curse, null);
  }

  // Advanced bot routes around a skull to reach a beneficial power-up, never seeking 'c'.
  const map = makeMap(Array(16).fill('.'.repeat(16)));
  const game = new Game({ map, now: () => 0, botRandom: () => 0.5, powerUpShare: 0 });
  const host = game.connect(() => {});
  game.handle(host, { type: 'create_room', requestId: 1, displayName: 'Host' });
  assert.ok(game.controlMatch(host.room, 'start'));
  const room = host.room;
  const [bot, controller] = [...room.botControllers].find(([, ctrl]) => ctrl.difficulty === 'advanced');
  room.botControllers.clear();
  room.botControllers.set(bot, controller);
  for (const player of room.players) Object.assign(player, { x: 15, y: 15 });
  Object.assign(bot, { x: 4, y: 4 });
  controller.nextBombTick = Infinity;
  // Direct tile (5, 4) has a skull; (6, 4) has range 'r'; top (5, 3) is wall -> must route via (4, 5) -> (5, 5) -> (6, 5) -> (6, 4).
  room.combat.tiles[4 * 16 + 5] = 'c';
  room.combat.tiles[3 * 16 + 5] = '#';
  room.combat.tiles[4 * 16 + 6] = 'r';

  while (room.tick < 20 && bot.blastRange === 1) game.tick();
  assert.equal(bot.blastRange, 2, 'advanced bot collected range power-up');
  assert.equal(bot.curse, null, 'advanced bot routed around the skull');
  assert.equal(room.combat.tiles[4 * 16 + 5], 'c', 'skull remained untouched');

  // Escaping a bomb: prefers a non-skull escape route, but steps on a skull if completely trapped behind it.
  Object.assign(bot, { x: 4, y: 4 });
  room.combat.tiles.fill('.');
  room.combat.tiles[4 * 16 + 3] = '#';
  room.combat.tiles[3 * 16 + 4] = '#';
  room.combat.tiles[5 * 16 + 4] = '#';
  room.combat.tiles[4 * 16 + 5] = 'c'; // only exit!
  room.combat.placeBomb(makePlayer(999, 4, 4), room.tick);
  controller.nextMoveTick = room.tick + 1;
  game.tick();
  assert.deepEqual([bot.x, bot.y], [5, 4], 'trapped bot falls back to skull tile to survive blast');
});

test('reversed bots invert emitted commands so planned and actual movement match around skulls, hazards and power-ups', () => {
  for (const difficulty of ['beginner', 'regular', 'advanced']) {
    const map = makeMap(Array(16).fill('.'.repeat(16)));
    const game = new Game({ map, now: () => 0, botRandom: () => 0.5, powerUpShare: 0 });
    const host = game.connect(() => {});
    game.handle(host, { type: 'create_room', requestId: 1, displayName: 'Host' });
    assert.ok(game.controlMatch(host.room, 'start'));
    const room = host.room;
    const [bot, controller] = [...room.botControllers].find(([, ctrl]) => ctrl.difficulty === difficulty);
    room.botControllers.clear();
    room.botControllers.set(bot, controller);
    for (const player of room.players) Object.assign(player, { x: 15, y: 15 });
    // Safe floor on the right (5, 4); skull on the left (3, 4); walls above and below.
    Object.assign(bot, { x: 4, y: 4, curse: { type: 'reverse', expiresAtMs: 8000, transferCooldownUntilMs: 8000 } });
    controller.nextBombTick = Infinity;
    controller.nextTurnTick = 1000;
    controller.move = 'right';
    room.combat.tiles[4 * 16 + 3] = 'c';
    room.combat.tiles[3 * 16 + 4] = '#';
    room.combat.tiles[5 * 16 + 4] = '#';

    game.tick();
    assert.deepEqual([bot.x, bot.y], [5, 4], `${difficulty} reversed bot walks onto safe right tile, not left skull`);
    assert.equal(room.combat.tiles[4 * 16 + 3], 'c', `${difficulty} reversed bot left skull untouched`);
  }

  // Advanced reversed bot escapes a bomb into the safe corridor rather than stepping into the hazard behind it,
  // and collects a power-up while avoiding a skull on the opposite side.
  const map = makeMap(Array(16).fill('.'.repeat(16)));
  const game = new Game({ map, now: () => 0, botRandom: () => 0.5, powerUpShare: 0 });
  const host = game.connect(() => {});
  game.handle(host, { type: 'create_room', requestId: 1, displayName: 'Host' });
  assert.ok(game.controlMatch(host.room, 'start'));
  const room = host.room;
  const [bot, controller] = [...room.botControllers].find(([, ctrl]) => ctrl.difficulty === 'advanced');
  room.botControllers.clear();
  room.botControllers.set(bot, controller);
  for (const player of room.players) Object.assign(player, { x: 15, y: 15 });
  controller.nextBombTick = Infinity;

  Object.assign(bot, { x: 4, y: 4, curse: { type: 'reverse', expiresAtMs: 8000, transferCooldownUntilMs: 8000 } });
  room.combat.tiles[3 * 16 + 4] = '#';
  room.combat.tiles[5 * 16 + 4] = '#';
  room.combat.tiles[4 * 16 + 3] = 'c'; // left is a skull; right (5, 4) is clear
  room.combat.placeBomb(makePlayer(999, 4, 4), room.tick);
  game.tick();
  assert.deepEqual([bot.x, bot.y], [5, 4], 'reversed advanced bot escapes bomb toward clear floor');

  // Now clear the bomb and put a beneficial range power-up to the right (6, 4) and a skull to the left (4, 4).
  room.combat.bombs.clear();
  room.combat.tiles.fill('.');
  room.combat.tiles[4 * 16 + 4] = 'c';
  room.combat.tiles[4 * 16 + 6] = 'r';
  controller.nextMoveTick = room.tick + 1;
  game.tick();
  assert.deepEqual([bot.x, bot.y], [6, 4], 'reversed advanced bot walks toward power-up instead of opposite skull');
  assert.equal(bot.blastRange, 2, 'reversed advanced bot collected power-up');
});

test('legacy clients without curses=1 leave skulls on the floor, ignore contact transfer, and clear curses on legacy resume', () => {
  const { room, first, second, connect, tile, advance } = setupMatch({
    curseRandom: () => curseRollFor('reverse'),
    firstOptions: {
      binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
      standingsSnapshots: true, powerUpSnapshots: true, healSnapshots: true, curseSnapshots: true,
    },
    secondOptions: {
      binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
      standingsSnapshots: true, powerUpSnapshots: true, healSnapshots: true, curseSnapshots: false,
    },
  });
  const modern = first.client.player;
  const legacy = second.client.player;

  // Legacy human walks onto a skull tile -> leaves 'c' on the floor and stays uncursed.
  Object.assign(legacy, { x: 10, y: 10 });
  room.combat.tiles[tile(11, 10)] = 'c';
  second.send({ type: 'input', seq: 1, move: 'right', placeBomb: false });
  advance(1);
  assert.deepEqual([legacy.x, legacy.y], [11, 10]);
  assert.equal(legacy.curse, null, 'legacy client without curses=1 is not cursed by walking over c');
  assert.equal(room.combat.tiles[tile(11, 10)], 'c', 'skull stays on the floor for eligible players');

  // Modern human picks up the skull and stands adjacent to and on top of legacy human -> no silent transfer.
  Object.assign(modern, { x: 10, y: 10 });
  first.send({ type: 'input', seq: 1, move: 'right', placeBomb: false });
  second.send({ type: 'input', seq: 2, move: 'none', placeBomb: false });
  advance(1); // modern steps onto (11, 10), sharing tile with legacy and picking up 'c'
  assert.equal(modern.curse?.type, 'reverse');
  assert.equal(room.combat.tiles[tile(11, 10)], '.');
  advance(1); // next tick: still sharing tile with legacy, cooldown elapsed -> must NOT transfer to legacy
  assert.equal(legacy.curse, null, 'curse does not transfer to legacy client without curses=1');
  assert.equal(modern.curse?.type, 'reverse', 'modern player keeps curse when only legacy client is adjacent');

  // Bots are still eligible transfer targets even when legacy humans are present.
  const bot = room.bots[0];
  Object.assign(bot, { x: 12, y: 10 }); // adjacent to modern at (11, 10)
  advance(1);
  assert.equal(modern.curse, null, 'modern player transfers curse to eligible bot');
  assert.equal(bot.curse?.type, 'reverse', 'bot received transferred curse');

  // Resuming a cursed modern seat from a legacy client clears the active curse so it is never invisible.
  modern.curse = { type: 'slow', expiresAtMs: room.tick * TICK_MS + 5000, transferCooldownUntilMs: 0 };
  const legacyResume = connect({
    binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
    standingsSnapshots: true, powerUpSnapshots: true, healSnapshots: true, curseSnapshots: false,
  });
  legacyResume.send({ type: 'resume_match', token: first.last('match_start').resumeToken });
  assert.equal(modern.curse, null, 'resuming on a legacy client without curses=1 clears any active curse');
});

test('binary v7 carries skull tiles and curses while older versions stay backward-compatible', () => {
  const { room, first, second, connect, tile, advance } = setupMatch({
    curseRandom: () => curseRollFor('no_bomb'),
    firstOptions: {
      binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
      standingsSnapshots: true, powerUpSnapshots: true, healSnapshots: true, curseSnapshots: true,
    },
    secondOptions: {
      binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
      standingsSnapshots: true, powerUpSnapshots: true, healSnapshots: true, curseSnapshots: false,
    },
  });
  const startV7 = first.last('match_start');
  const startV6 = second.last('match_start');
  const decode = (frame, start) => snapshotReader.decodeBinarySnapshot(
    frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength),
    { ...start, map: { width: 16, height: 16 } },
  );

  // Uncover a skull via bomb blast on a breakable wall.
  const skullRoll = Array.from({ length: 1000 }, (_, i) => i / 1000).find(roll => pickPowerUp(roll) === 'c');
  room.combat.tiles[tile(6, 4)] = '+';
  room.combat.hiddenPowerUps.set(tile(6, 4), 'c');
  room.combat.placeBomb(makePlayer(999, 5, 4), room.tick);
  for (let i = 0; i < FUSE_TICKS; i++) {
    first.send({ type: 'snapshot_ack', tick: room.tick });
    second.send({ type: 'snapshot_ack', tick: room.tick });
    advance(1);
  }

  const v7Uncover = decode(first.last(), startV7);
  const v6Uncover = decode(second.last(), startV6);
  assert.equal(first.last()[0], 7);
  assert.equal(second.last()[0], 6);
  assert.equal(v7Uncover.tileChanges.get(tile(6, 4)), 'c', 'v7 client sees skull tile');
  assert.equal(v6Uncover.tileChanges.get(tile(6, 4)), '.', 'v6 legacy client sees floor instead of skull');
  assert.ok(skullRoll >= 0);

  // Pick up the skull and verify v7 encodes active curse while v6 omits it cleanly.
  first.send({ type: 'snapshot_ack', tick: room.tick });
  second.send({ type: 'snapshot_ack', tick: room.tick });
  Object.assign(first.client.player, { x: 6, y: 4 });
  advance(1);
  const v7Cursed = decode(first.last(), startV7);
  const v6Cursed = decode(second.last(), startV6);
  assert.deepEqual(
    v7Cursed.players.find(p => p.playerId === first.client.player.playerId).curse,
    { type: 'no_bomb', remainingMs: CURSE_DURATION_MS },
  );
  assert.equal(v6Cursed.players.find(p => p.playerId === first.client.player.playerId).curse, undefined);

  // Resuming preserves the active curse in the recovery full-map snapshot.
  const resumed = connect({
    binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true,
    standingsSnapshots: true, powerUpSnapshots: true, healSnapshots: true, curseSnapshots: true,
  });
  resumed.send({ type: 'resume_match', token: startV7.resumeToken });
  const recovered = decode(resumed.last(), resumed.last('match_start'));
  assert.deepEqual(
    recovered.players.find(p => p.playerId === first.client.player.playerId).curse,
    { type: 'no_bomb', remainingMs: CURSE_DURATION_MS },
  );

  // Malformed v7 curse trailers and 'c' in v6 frames are rejected by snapshot-reader.
  const validV7 = Uint8Array.from(first.last());
  const curseEntryOffset = validV7.length - 1 - 4;
  for (const [byteOffset, badValue, label] of [
    [curseEntryOffset + 1, 0, 'curseId 0'],
    [curseEntryOffset + 1, 5, 'curseId 5'],
    [curseEntryOffset + 2, 0, 'remainingMs low=0 when high=0'],
  ]) {
    const broken = validV7.slice();
    if (label.startsWith('remainingMs')) {
      broken[curseEntryOffset + 2] = 0;
      broken[curseEntryOffset + 3] = 0;
    } else {
      broken[byteOffset] = badValue;
    }
    assert.equal(snapshotReader.decodeBinarySnapshot(broken.buffer, { ...startV7, map: { width: 16, height: 16 } }), null, label);
  }
  const badV6WithSkull = encodeSnapshot({
    tick: 1, ackSeq: 0, players: room.players, remainingMs: 1000, finalStage: false,
    collapseWarning: null, result: null, healCooldowns: [],
  }, room.rosterSlots, { baseTick: 0, changes: [[0, 'c']] }, undefined, undefined, 6);
  assert.equal(snapshotReader.decodeBinarySnapshot(
    badV6WithSkull.buffer.slice(badV6WithSkull.byteOffset, badV6WithSkull.byteOffset + badV6WithSkull.byteLength),
    { ...startV6, map: { width: 16, height: 16 } },
  ), null, 'v6 rejects skull tile');
});

test('real WebSocket negotiates binary v7 with curses=1 alongside v6, v2, and JSON clients (including snapshot=json&curses=1)', { timeout: 5000 }, async t => {
  const server = createGameServer({ map: makeMap(Array(16).fill('.'.repeat(16))), powerUpShare: 0, autoTick: false });
  t.after(() => server.close());
  const { port } = await server.listen(0);
  async function connect(query) {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?${query}`);
    const stream = on(ws, 'message', { signal: AbortSignal.timeout(4000) });
    await once(ws, 'open');
    return { ws, stream, send: (type, fields = {}) => ws.send(JSON.stringify({ v: 0, type, ...fields })) };
  }
  async function next(client, type, predicate = () => true) {
    for (;;) {
      const { value: [bytes, binary] } = await client.stream.next();
      if (binary && type === 'snapshot') return bytes;
      if (!binary) {
        const message = JSON.parse(bytes);
        if (message.type === type && predicate(message)) return message;
      }
    }
  }
  const v7 = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1&curses=1');
  v7.send('create_room', { requestId: 1, displayName: 'Seven' });
  const joined = await next(v7, 'joined');
  const v6 = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1');
  const v2 = await connect('snapshot=binary-v2');
  const jsonCurse = await connect('powerUps=1&curses=1');
  const explicitJsonCurse = await connect('snapshot=json&curses=1');
  const legacyJson = await connect('snapshot=json');
  const joinedClients = [
    [v6, 'Six'], [v2, 'Two'], [jsonCurse, 'Json'], [explicitJsonCurse, 'ExplicitJson'], [legacyJson, 'LegacyJson'],
  ];
  const ids = new Map([[v7, joined.playerId]]);
  for (const [client, name] of joinedClients) {
    client.send('join_room', { requestId: 1, displayName: name, inviteCode: joined.inviteCode });
    ids.set(client, (await next(client, 'joined')).playerId);
  }
  const clients = [v7, v6, v2, jsonCurse, explicitJsonCurse, legacyJson];
  const waitFor = async condition => {
    while (!condition()) await new Promise(resolve => setTimeout(resolve, 5));
  };
  const room = [...server.game.rooms.values()][0];
  for (const client of clients) client.send('client_ready', { ready: true });
  await waitFor(() => [...room.members].every(member => member.ready));
  server.tick();
  await next(v7, 'lobby_state', m => m.seatCount === 6 && m.squads.every(s => s.members.every(p => p.ready)));
  v7.send('start_match');
  await waitFor(() => [...room.members].some(member => member.startPending));
  server.tick();
  for (const client of clients) await next(client, 'match_start');
  assert.equal((await next(v7, 'snapshot'))[0], 7);
  assert.equal((await next(v6, 'snapshot'))[0], 6);
  assert.equal((await next(v2, 'snapshot'))[0], 2);
  assert.ok(Array.isArray((await next(jsonCurse, 'snapshot')).players));
  assert.ok(Array.isArray((await next(explicitJsonCurse, 'snapshot')).players));
  assert.ok(Array.isArray((await next(legacyJson, 'snapshot')).players));

  // Verify ?snapshot=json&curses=1 receives skull tiles and player curses while ?snapshot=json hides them.
  room.botControllers.clear();
  for (const player of room.players) Object.assign(player, { x: 15, y: 15 });
  const explicitClient = [...room.members].find(member => member.player.playerId === ids.get(explicitJsonCurse));
  const explicitPlayer = explicitClient.player;
  Object.assign(explicitPlayer, { x: 4, y: 4 });
  room.pendingTiles.set(4 * 16 + 5, 'c');
  server.tick();
  const explicitUncover = await next(explicitJsonCurse, 'snapshot', s => s.tick === 1);
  const legacyUncover = await next(legacyJson, 'snapshot', s => s.tick === 1);
  assert.deepEqual(explicitUncover.tileChanges, [{ x: 5, y: 4, tile: 'c' }], '?snapshot=json&curses=1 sees skull tile');
  assert.deepEqual(legacyUncover.tileChanges, [{ x: 5, y: 4, tile: '.' }], '?snapshot=json hides skull tile');

  // Stepping onto the skull curses the ?snapshot=json&curses=1 player and reports player.curse in JSON.
  explicitJsonCurse.send('input', { seq: 1, move: 'right', placeBomb: false });
  await waitFor(() => explicitClient.pending !== null);
  server.tick();
  const explicitCursed = await next(explicitJsonCurse, 'snapshot', s => s.tick === 2);
  const legacyCursed = await next(legacyJson, 'snapshot', s => s.tick === 2);
  const explicitSelf = explicitCursed.players.find(p => p.playerId === explicitPlayer.playerId);
  const legacyViewOfExplicit = legacyCursed.players.find(p => p.playerId === explicitPlayer.playerId);
  assert.ok(CURSE_TYPES.includes(explicitSelf.curse?.type), '?snapshot=json&curses=1 receives active player curse');
  assert.equal(legacyViewOfExplicit.curse, undefined, '?snapshot=json omits player curse');

  await Promise.all(clients.map(client => client.stream.return()));
});
