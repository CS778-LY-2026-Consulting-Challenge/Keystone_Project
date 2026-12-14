import assert from 'node:assert/strict';
import test from 'node:test';
import { Game, MAX_SEATS, ROOM_CAPACITY } from '../src/game.js';
import { MAPS } from '../src/maps.js';

function setup(width = 16, difficulty = 'advanced') {
  const map = { width, height: width, tiles: '.'.repeat(width * width) };
  const game = new Game({ map, now: () => 0, botRandom: () => 0.5, fuseMs: 3000, startRange: 1 });
  const messages = [];
  const client = game.connect((type, fields) => messages.push({ type, ...fields }));
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Alex Lee' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();

  const room = client.room;
  const [bot, controller] = [...room.botControllers].find(([player, controller]) =>
    player.squadId !== client.player.squadId && controller.difficulty === difficulty);
  room.botControllers.clear();
  room.botControllers.set(bot, controller);
  for (const player of room.players) Object.assign(player, { x: 15, y: 15 });
  Object.assign(bot, { x: 4, y: 4 });
  controller.nextTurnTick = 1000;
  controller.nextBombTick = 1;
  return { bot, client, controller, game, room, messages, tile: (x, y) => y * width + x };
}

for (const [humanCount, randomValues, expected] of [
  [1, [0, 0], { beginner: 0, regular: 93, advanced: 5 }],
  [2, [0.5, 0.25], { beginner: 22, regular: 67, advanced: 8 }],
  [27, [0.999, 0.999], { beginner: 62, regular: 0, advanced: 10 }],
  [ROOM_CAPACITY, [], { beginner: 0, regular: 0, advanced: 0 }],
]) {
  test(`a match with ${humanCount} humans fills 99 seats with ${expected.advanced} advanced bots`, () => {
    const rolls = randomValues.values();
    const game = new Game({ now: () => 0, botRandom: () => rolls.next().value ?? 0.5 });
    const host = game.connect(() => {});
    game.handle(host, { type: 'create_room', requestId: 1, displayName: 'Host' });
    game.handle(host, { type: 'client_ready', ready: true });
    const room = host.room;
    for (let i = 1; i < humanCount; i++) {
      const client = game.connect(() => {});
      game.handle(client, { type: 'join_room', requestId: 1, inviteCode: room.inviteCode, displayName: `Player ${i}` });
      game.handle(client, { type: 'client_ready', ready: true });
    }
    game.handle(host, { type: 'start_match' });
    game.tick();

    assert.equal(room.players.length, MAX_SEATS);
    assert.equal(room.bots.length, MAX_SEATS - humanCount);
    const groups = Object.groupBy(room.botControllers.values(), controller => controller.difficulty);
    assert.deepEqual({
      beginner: groups.beginner?.length ?? 0,
      regular: groups.regular?.length ?? 0,
      advanced: groups.advanced?.length ?? 0,
    }, expected);
  });
}

test('an advanced bot takes an open route around a wall to collect a useful power-up', () => {
  const { bot, controller, game, room, tile } = setup();
  controller.nextBombTick = Infinity;
  room.combat.tiles[tile(4, 3)] = 'h';
  room.combat.tiles[tile(5, 4)] = '#';
  room.combat.tiles[tile(6, 4)] = 'r';
  room.combat.tiles[tile(5, 3)] = '#';

  game.tick();
  assert.deepEqual([bot.x, bot.y], [4, 5]);
  while (room.tick < 13) game.tick();
  assert.deepEqual([bot.x, bot.y, bot.blastRange], [6, 4, 2]);
  assert.equal(room.combat.tiles[tile(6, 4)], '.');
  assert.equal(room.combat.tiles[tile(4, 3)], 'h');
});

test('an advanced bot skips remote detonators when searching for power-ups', () => {
  const { bot, controller, game, room, tile } = setup();
  controller.nextBombTick = Infinity;
  room.combat.tiles[tile(4, 3)] = 'd';
  room.combat.tiles[tile(5, 4)] = 'r';

  game.tick();
  assert.deepEqual([bot.x, bot.y, bot.blastRange, bot.remote], [5, 4, 2, false]);
  assert.equal(room.combat.tiles[tile(4, 3)], 'd');
});

for (const difficulty of ['beginner', 'regular', 'advanced']) {
  test(`a ${difficulty} bot picks up one speed power-up and leaves the next for a human`, () => {
    const { bot, client, controller, game, room, tile } = setup(16, difficulty);
    controller.nextBombTick = Infinity;
    controller.move = 'right';
    room.combat.tiles[tile(5, 4)] = 's';
    game.tick();
    assert.equal(bot.speed, 1);
    assert.equal(room.combat.tiles[tile(5, 4)], '.');

    room.combat.tiles[tile(5, 3)] = 's';
    room.combat.tiles[tile(6, 4)] = 's';
    const nextMoveTick = controller.nextMoveTick;
    while (room.tick < nextMoveTick) game.tick();
    assert.deepEqual([bot.x, bot.y, bot.speed], [6, 4, 1]);
    assert.equal(room.combat.tiles[tile(6, 4)], 's');

    Object.assign(client.player, { x: 5, y: 3 });
    game.tick();
    assert.equal(client.player.speed, 1);
    Object.assign(client.player, { x: 6, y: 4 });
    game.tick();
    assert.equal(client.player.speed, 2);
    assert.equal(room.combat.tiles[tile(6, 4)], '.');
  });
}

test('an advanced bot checks escape routes using a range power-up picked up on the same tick', () => {
  const { bot, game, room, tile } = setup();
  for (let x = 2; x <= 6; x++) {
    room.combat.tiles[tile(x, 3)] = '#';
    room.combat.tiles[tile(x, 5)] = '#';
  }
  room.combat.tiles[tile(2, 4)] = '#';
  room.combat.tiles[tile(5, 4)] = 'r';
  room.combat.tiles[tile(6, 4)] = '+';

  game.tick();
  assert.deepEqual([bot.x, bot.y, bot.blastRange], [5, 4, 2]);
  assert.equal(room.combat.bombs.size, 0);
});

test('a regular bot ignores nearby power-ups while idle and dodges only when a blast is close', () => {
  const { bot, client, controller, game, room, tile } = setup(16, 'regular');
  controller.nextBombTick = Infinity;
  room.combat.tiles[tile(4, 5)] = 'r';
  Object.assign(client.player, { x: 3, y: 4 });
  room.combat.placeBomb(client.player, 0);

  while (room.tick < 54) game.tick();
  assert.deepEqual([bot.x, bot.y], [4, 4]);
  assert.equal(room.combat.tiles[tile(4, 5)], 'r');
  game.tick();
  assert.deepEqual([bot.x, bot.y], [4, 3]);
});

test('a beginner bot bombs an empty tile and can stay in its own blast', () => {
  const { bot, game, room, tile } = setup(16, 'beginner');
  game.tick();
  assert.equal(room.combat.bombs.get(tile(4, 4))?.ownerPlayerId, bot.playerId);
  while (room.tick < 61) game.tick();
  assert.deepEqual([bot.x, bot.y, bot.hp], [4, 4, 2]);
});

test('a bot places a bomb by a breakable wall and escapes at the normal movement speed', () => {
  const { bot, game, room, messages, tile } = setup();
  room.combat.tiles[tile(5, 4)] = '+';
  game.tick();
  const bomb = room.combat.bombs.get(tile(4, 4));
  assert.equal(bomb.ownerPlayerId, bot.playerId);
  assert.equal(messages.at(-1).bombs[0].bombId, bomb.bombId);
  const publicBot = messages.at(-1).players.find(player => player.playerId === bot.playerId);
  assert.deepEqual(Object.keys(publicBot), ['playerId', 'squadId', 'x', 'y', 'facing', 'hp', 'invulnerableUntilMs']);

  game.tick();
  assert.deepEqual([bot.x, bot.y], [4, 3]);
  for (let i = 0; i < 3; i++) game.tick();
  assert.deepEqual([bot.x, bot.y], [4, 3]);
  game.tick();
  assert.deepEqual([bot.x, bot.y], [4, 2]);

  while (room.tick < 61) game.tick();
  assert.equal(bot.hp, 3);
  assert.equal(room.combat.tiles[tile(5, 4)], '.');
  assert.equal(messages.at(-1).explosions[0].explosionId, bomb.bombId);
});

test('a bot leaves a blast cell before a chain reaches it on the same tick', () => {
  const { bot, client, game, room } = setup();
  const otherBot = room.bots.find(player => player.squadId !== bot.squadId && player !== bot);
  Object.assign(client.player, { x: 2, y: 4 });
  Object.assign(otherBot, { x: 3, y: 4 });
  room.combat.placeBomb(client.player, 0);
  room.combat.placeBomb(otherBot, 30);
  room.tick = 59;
  game.tick();
  assert.deepEqual([bot.x, bot.y], [4, 3]);
  assert.equal(bot.hp, 3);
  assert.equal(room.combat.explosions.length, 2);
});

test('a bot with a target but no escape keeps its bomb, and stops acting after knockout', () => {
  const { bot, controller, game, room, tile } = setup();
  room.combat.tiles[tile(5, 4)] = '+';
  room.combat.tiles[tile(3, 4)] = '#';
  room.combat.tiles[tile(4, 3)] = '#';
  room.combat.tiles[tile(4, 5)] = '#';
  game.tick();
  assert.equal(room.combat.bombs.size, 0);

  room.combat.tiles[tile(4, 3)] = '.';
  controller.move = 'up';
  controller.nextBombTick = room.tick + 1;
  bot.hp = 0;
  game.tick();
  assert.deepEqual([bot.x, bot.y, bot.facing], [4, 4, 'down']);
  assert.equal(room.combat.bombs.size, 0);
});

test('a bot places a bomb for a living opponent, not for a squadmate or knocked-out opponent', () => {
  const { bot, client, controller, game, room, tile } = setup();
  const squadmate = room.bots.find(player => player !== bot && player.squadId === bot.squadId);
  Object.assign(squadmate, { x: 5, y: 4 });
  game.tick();
  assert.equal(room.combat.bombs.size, 0);

  Object.assign(squadmate, { x: 15, y: 15 });
  Object.assign(client.player, { x: 5, y: 4, hp: 0 });
  controller.nextBombTick = room.tick + 1;
  game.tick();
  assert.equal(room.combat.bombs.size, 0);

  client.player.hp = 3;
  controller.nextBombTick = room.tick + 1;
  game.tick();
  assert.equal(room.combat.bombs.get(tile(4, 4))?.ownerPlayerId, bot.playerId);
});

test('a bot and human trying to bomb the same tile use the shared player ID ordering', () => {
  const { bot, client, game, room, tile } = setup();
  Object.assign(client.player, { x: bot.x, y: bot.y });
  room.combat.tiles[tile(5, 4)] = '+';
  game.handle(client, { type: 'input', seq: 1, move: 'none', placeBomb: true });
  game.tick();
  assert.equal(room.combat.bombs.size, 1);
  assert.equal(room.combat.bombs.get(tile(4, 4)).ownerPlayerId, Math.min(client.player.playerId, bot.playerId));
});

test('a bot crosses the warned ring before collapse and can replace a bomb lost to it', () => {
  const { bot, controller, game, room, messages } = setup(100);
  for (const player of room.players) Object.assign(player, { x: 8, y: 8 });
  Object.assign(bot, { x: 1, y: 1 });
  controller.nextBombTick = Infinity;
  room.tick = 1099;
  game.tick();
  assert.equal(messages.at(-1).collapseWarning.nextInset, 5);
  while (room.tick < 1199) game.tick();
  assert.ok(room.combat.isSafeAtInset(bot.x, bot.y, 5));

  const { x, y } = bot;
  room.combat.placeBomb({ ...bot, x: 1, y: 1 }, room.tick);
  assert.equal(room.combat.activeBombs.has(bot.playerId), true);
  game.tick();
  assert.equal(bot.hp, 3);
  assert.equal(room.combat.activeBombs.has(bot.playerId), false);
  room.combat.placeBomb({ ...bot, x, y }, room.tick + 1);
  assert.equal(room.combat.activeBombs.has(bot.playerId), true);
});

test('a bot escapes a coastline collapse wave on the island map', () => {
  const game = new Game({ map: MAPS.island, now: () => 0, botRandom: () => 0.5 });
  const client = game.connect(() => {}, { coastlineCollapse: true });
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Alex Lee' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();

  const room = client.room;
  assert.equal(room.collapseShape, 'coastline');
  const [bot, controller] = [...room.botControllers].find(([, controller]) => controller.difficulty === 'advanced');
  room.botControllers.clear();
  room.botControllers.set(bot, controller);
  for (const player of room.players) Object.assign(player, { x: 50, y: 50 });

  // Pick a walkable island tile that is safe in a rectangular inset=5 wave yet collapses on the coastline,
  // with a walk over floor to a safe tile, since this bot places no bombs to clear crates.
  const mask = room.combat.collapseSafeMask(5);
  const reachesSafety = (x, y) => {
    const seen = new Set([y * 100 + x]);
    let frontier = [[x, y]];
    for (let step = 0; step < 12 && frontier.length; step++) {
      const next = [];
      for (const [fx, fy] of frontier) {
        for (const [dx, dy] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
          const nx = fx + dx, ny = fy + dy, tile = ny * 100 + nx;
          if (seen.has(tile) || room.combat.tiles[tile] !== '.') continue;
          if (mask[tile]) return true;
          seen.add(tile);
          next.push([nx, ny]);
        }
      }
      frontier = next;
    }
    return false;
  };
  let start = null;
  for (let y = 5; y < 95 && !start; y++) {
    for (let x = 5; x < 95; x++) {
      const tile = y * 100 + x;
      if (room.combat.tiles[tile] === '.' && !mask[tile] && reachesSafety(x, y)) {
        start = { x, y };
        break;
      }
    }
  }
  assert.ok(start);
  Object.assign(bot, start);
  controller.nextTurnTick = 10000;
  controller.nextBombTick = Infinity;
  room.tick = 1099;
  while (room.tick < 1200) game.tick();
  assert.equal(bot.hp, 3);
  assert.ok(room.combat.isSafeAtInset(bot.x, bot.y, 5));
});
