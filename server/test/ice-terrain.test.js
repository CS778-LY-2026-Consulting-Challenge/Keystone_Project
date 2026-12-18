import assert from 'node:assert/strict';
import test from 'node:test';
import { Game, MAP } from '../src/game.js';
import { getMap } from '../src/maps.js';

function makeMap(width, height, terrainRows) {
  return {
    width,
    height,
    tiles: '.'.repeat(width * height),
    ...(terrainRows && { terrain: terrainRows.join('') }),
  };
}

function iceRowMap(width = 20, height = 10, iceRow = 5, plainRow = 2) {
  const rows = Array.from({ length: height }, (_, y) => (y === iceRow ? 'i'.repeat(width) : '.'.repeat(width)));
  return { map: makeMap(width, height, rows), iceRow, plainRow };
}

function startMatch({ map, movementSpeed = 5, ghostsEnabled = false } = {}) {
  let now = 0;
  const game = new Game({ map, movementSpeed, now: () => now, powerUpShare: 0, botRandom: () => 0.5 });
  if (ghostsEnabled) game.configureGhosts({ ghostsEnabled: true });
  const messages = [];
  const client = game.connect((type, fields) => messages.push({ type, ...fields }), { ghostControls: ghostsEnabled });
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Skater' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();
  const room = client.room;
  return { game, room, client, messages, elapse: ms => { now += ms; } };
}

test('ticksPerStep reduces step interval on ice, stacks with speed power-ups, and enforces minimum 1 tick', () => {
  const { map, iceRow, plainRow } = iceRowMap();
  const game = new Game({ map, movementSpeed: 5 });

  // Default speed (5 tiles/s -> moveInterval 4): plain 4/3/2, ice 3/2/1.
  assert.deepEqual([0, 1, 2].map(s => game.ticksPerStep(1, plainRow, s)), [4, 3, 2]);
  assert.deepEqual([0, 1, 2].map(s => game.ticksPerStep(1, iceRow, s)), [3, 2, 1]);

  // High movement speeds clamp cleanly at 1 tick.
  const fast10 = new Game({ map, movementSpeed: 10 });
  assert.deepEqual([0, 1, 2].map(s => fast10.ticksPerStep(1, plainRow, s)), [2, 2, 1]);
  assert.deepEqual([0, 1, 2].map(s => fast10.ticksPerStep(1, iceRow, s)), [1, 1, 1]);

  const fast20 = new Game({ map, movementSpeed: 20 });
  assert.deepEqual([0, 1, 2].map(s => fast20.ticksPerStep(1, plainRow, s)), [1, 1, 1]);
  assert.deepEqual([0, 1, 2].map(s => fast20.ticksPerStep(1, iceRow, s)), [1, 1, 1]);

  // Slower movement speeds scale proportionally and stay whole ticks.
  const slow2 = new Game({ map, movementSpeed: 2 });
  assert.deepEqual([0, 1, 2].map(s => slow2.ticksPerStep(1, plainRow, s)), [10, 8, 6]);
  assert.deepEqual([0, 1, 2].map(s => slow2.ticksPerStep(1, iceRow, s)), [7, 5, 4]);

  // Real island map ice tiles vs plain floor tiles.
  const island = getMap('island');
  const islandGame = new Game({ map: island, movementSpeed: 5 });
  const iceIdx = island.terrain.indexOf('i');
  const plainIdx = island.terrain.indexOf('.');
  assert.ok(iceIdx >= 0 && plainIdx >= 0);
  const iceX = iceIdx % island.width, iceY = Math.floor(iceIdx / island.width);
  const plainX = plainIdx % island.width, plainY = Math.floor(plainIdx / island.width);
  assert.equal(islandGame.ticksPerStep(iceX, iceY, 0), 3);
  assert.equal(islandGame.ticksPerStep(plainX, plainY, 0), 4);
});

test('maps without terrain or without ice tiles keep their existing movement speed unchanged', () => {
  const noTerrain = new Game({ map: makeMap(20, 10), movementSpeed: 5 });
  const arena = new Game({ map: MAP, movementSpeed: 5 });
  for (const game of [noTerrain, arena]) {
    assert.deepEqual([0, 1, 2].map(s => game.ticksPerStep(5, 5, s)), [4, 3, 2]);
  }
  // Healing tiles ('h') on arena are not boosted like ice.
  assert.equal(arena.terrainAt(15, 15), 'h');
  assert.equal(arena.ticksPerStep(15, 15, 0), 4);
});

test('normal players and players with speed power-ups move faster across ice than plain floor', () => {
  const { map, iceRow, plainRow } = iceRowMap(30, 10, 5, 2);

  function measureStepTicks(row, speed, totalTicks = 24) {
    const { game, room, client } = startMatch({ map, movementSpeed: 5 });
    room.botControllers.clear();
    for (const bot of room.bots) Object.assign(bot, { x: 29, y: 9 });
    Object.assign(client.player, { x: 1, y: row, speed });
    client.nextMoveTick = 1;
    game.handle(client, { type: 'input', seq: 1, move: 'right', placeBomb: false });
    const stepTicks = [];
    for (let i = 0; i < totalTicks; i++) {
      const before = client.player.x;
      game.tick();
      if (client.player.x > before) stepTicks.push(room.tick);
    }
    return stepTicks;
  }

  // Speed 0: plain every 4 ticks vs ice every 3 ticks.
  assert.deepEqual(measureStepTicks(plainRow, 0, 16), [1, 5, 9, 13]);
  assert.deepEqual(measureStepTicks(iceRow, 0, 16), [1, 4, 7, 10, 13, 16]);

  // Speed 1: plain every 3 ticks vs ice every 2 ticks.
  assert.deepEqual(measureStepTicks(plainRow, 1, 12), [1, 4, 7, 10]);
  assert.deepEqual(measureStepTicks(iceRow, 1, 12), [1, 3, 5, 7, 9, 11]);

  // Speed 2: plain every 2 ticks vs ice every 1 tick (minimum 1 tick).
  assert.deepEqual(measureStepTicks(plainRow, 2, 8), [1, 3, 5, 7]);
  assert.deepEqual(measureStepTicks(iceRow, 2, 8), [1, 2, 3, 4, 5, 6, 7, 8]);
});

test('stepping onto and off ice applies the ice boost only when stepping away from an ice tile', () => {
  const rows = Array.from({ length: 10 }, () => '.'.repeat(20));
  // Tiles x = 3 and x = 4 on row 5 are ice; x = 1, 2, 5, 6 are plain.
  rows[5] = '...ii' + '.'.repeat(15);
  const { game, room, client } = startMatch({ map: makeMap(20, 10, rows), movementSpeed: 5 });
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 19, y: 9 });
  Object.assign(client.player, { x: 2, y: 5, speed: 0 });
  client.nextMoveTick = 1;
  game.handle(client, { type: 'input', seq: 1, move: 'right', placeBomb: false });

  const moves = [];
  for (let i = 0; i < 16; i++) {
    const before = client.player.x;
    game.tick();
    if (client.player.x > before) moves.push([room.tick, before, client.player.x]);
  }
  // Tick 1: plain (2) -> ice (3), cooldown +4 -> next tick 5
  // Tick 5: ice (3) -> ice (4), cooldown +3 -> next tick 8
  // Tick 8: ice (4) -> plain (5), cooldown +3 -> next tick 11
  // Tick 11: plain (5) -> plain (6), cooldown +4 -> next tick 15
  assert.deepEqual(moves, [
    [1, 2, 3],
    [5, 3, 4],
    [8, 4, 5],
    [11, 5, 6],
    [15, 6, 7],
  ]);
});

test('ghosts move faster on ice than plain floor with GHOST_MOVEMENT_FACTOR and speed power-ups', () => {
  const { map, iceRow, plainRow } = iceRowMap(30, 10, 5, 2);

  function measureGhostSteps(row, speed, totalTicks = 20) {
    const { game, room, client } = startMatch({ map, movementSpeed: 5, ghostsEnabled: true });
    room.botControllers.clear();
    for (const bot of room.bots) Object.assign(bot, { x: 29, y: 9 });
    client.player.hp = 0;
    client.player.knockout = { cause: 'collapse', tick: room.tick };
    game.tick();
    game.handle(client, { type: 'knockout_choice', choice: 'ghost' });
    Object.assign(client.player, { x: 1, y: row, speed });
    client.nextMoveTick = room.tick + 1;
    const startTick = room.tick;
    game.handle(client, { type: 'input', seq: 1, move: 'right', placeBomb: false });
    const relativeTicks = [];
    for (let i = 0; i < totalTicks; i++) {
      const before = client.player.x;
      game.tick();
      if (client.player.x > before) relativeTicks.push(room.tick - startTick);
    }
    return relativeTicks;
  }

  // Speed 0: plain 4/0.8 = 5 ticks vs ice 3/0.8 = 3.75 ticks (1, 5, 9, 13, 16, 20).
  assert.deepEqual(measureGhostSteps(plainRow, 0, 20), [1, 6, 11, 16]);
  assert.deepEqual(measureGhostSteps(iceRow, 0, 20), [1, 5, 9, 13, 16, 20]);

  // Speed 1: plain 3/0.8 = 3.75 ticks (1, 5, 9, 13, 16) vs ice 2/0.8 = 2.5 ticks (1, 4, 6, 9, 11, 14, 16).
  assert.deepEqual(measureGhostSteps(plainRow, 1, 16), [1, 5, 9, 13, 16]);
  assert.deepEqual(measureGhostSteps(iceRow, 1, 16), [1, 4, 6, 9, 11, 14, 16]);

  // Speed 2: plain 2/0.8 = 2.5 ticks vs ice 1/0.8 = 1.25 ticks.
  const plainSpeed2 = measureGhostSteps(plainRow, 2, 12);
  const iceSpeed2 = measureGhostSteps(iceRow, 2, 12);
  assert.deepEqual(plainSpeed2, [1, 4, 6, 9, 11]);
  assert.deepEqual(iceSpeed2, [1, 3, 4, 5, 6, 8, 9, 10, 11]);
});

test('bots move faster across ice tiles than plain floor and use ice speed in escape planning', () => {
  const { map, iceRow, plainRow } = iceRowMap(20, 10, 5, 2);

  function measureBotSteps(row, speed = 0, totalTicks = 16) {
    const { game, room, client } = startMatch({ map, movementSpeed: 5 });
    const [bot, controller] = [...room.botControllers].find(([, c]) => c.difficulty === 'advanced');
    // No class skill (#430): the bot has to walk.
    bot.skillReadyAtMs = Infinity;
    room.botControllers.clear();
    room.botControllers.set(bot, controller);
    for (const player of room.players) Object.assign(player, { x: 19, y: 9 });
    Object.assign(client.player, { x: 19, y: 8 });
    Object.assign(bot, { x: 2, y: row, speed });
    controller.move = 'right';
    controller.nextMoveTick = 1;
    controller.nextTurnTick = 1000;
    controller.nextBombTick = Infinity;

    const stepTicks = [];
    for (let i = 0; i < totalTicks; i++) {
      const before = bot.x;
      game.tick();
      if (bot.x > before) stepTicks.push(room.tick);
    }
    return stepTicks;
  }

  assert.deepEqual(measureBotSteps(plainRow, 0, 16), [1, 5, 9, 13]);
  assert.deepEqual(measureBotSteps(iceRow, 0, 16), [1, 4, 7, 10, 13, 16]);
  assert.deepEqual(measureBotSteps(plainRow, 1, 12), [1, 4, 7, 10]);
  assert.deepEqual(measureBotSteps(iceRow, 1, 12), [1, 3, 5, 7, 9, 11]);

  // Escape check: a bot standing on ice with a bomb detonating in 7 ticks needs 2 steps to leave a 1-tile corridor.
  // On plain floor 2 steps take 8 ticks (cannot escape in time); on ice 2 steps take 6 ticks (escapes safely).
  const corridorRows = Array.from({ length: 10 }, () => '.'.repeat(20));
  corridorRows[5] = 'i'.repeat(20);
  const { game, room, client } = startMatch({ map: makeMap(20, 10, corridorRows), movementSpeed: 5 });
  const [bot, controller] = [...room.botControllers].find(([, c]) => c.difficulty === 'advanced');
  // No class skill (#430): the bot has to walk.
  bot.skillReadyAtMs = Infinity;
  room.botControllers.clear();
  room.botControllers.set(bot, controller);
  for (const player of room.players) Object.assign(player, { x: 19, y: 9 });
  Object.assign(client.player, { x: 3, y: 5, blastRange: 2 });
  // Wall off above and below row 5 so the only escape is walking right along the ice corridor.
  for (let x = 2; x <= 8; x++) {
    room.combat.tiles[4 * 20 + x] = '#';
    room.combat.tiles[6 * 20 + x] = '#';
  }
  Object.assign(bot, { x: 4, y: 5, speed: 0 });
  controller.nextMoveTick = 1;
  controller.nextTurnTick = 1000;
  controller.nextBombTick = Infinity;
  // Place a range-2 bomb at (3, 5) detonating on tick 6 (after 5 ticks: ticks 1..5).
  // Blast reaches x = 3, 4, 5. Bot at x = 4 must reach x = 6 by tick 6.
  // Tick 1: 4 -> 5 (ice cooldown +3 -> tick 4). Tick 4: 5 -> 6 (safe before tick 6 detonation!).
  room.combat.placeBomb(client.player, 0);
  const [bomb] = room.combat.bombs.values();
  bomb.detonateAtMs = 6 * 50;
  for (let i = 0; i < 6; i++) game.tick();
  assert.equal(bot.x, 6);
  assert.equal(bot.hp, 3);
});

test('collapsed ice tiles remain impassable and no longer apply ice movement rules', () => {
  const { map, iceRow } = iceRowMap(20, 10, 5, 2);
  const { game, room, client } = startMatch({ map, movementSpeed: 5 });
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 19, y: 9 });

  // Collapse tile (5, iceRow).
  const collapsedIdx = iceRow * map.width + 5;
  room.combat.tiles[collapsedIdx] = '~';

  // Impassable: player at (4, iceRow) trying to step right into (5, iceRow) is blocked.
  Object.assign(client.player, { x: 4, y: iceRow, speed: 0 });
  client.nextMoveTick = 1;
  game.handle(client, { type: 'input', seq: 1, move: 'right', placeBomb: false });
  game.tick();
  assert.deepEqual([client.player.x, client.player.y], [4, iceRow]);

  // Movement rule no longer applies to the collapsed ice tile.
  assert.equal(game.terrainAt(5, iceRow), 'i');
  assert.equal(game.ticksPerStep(4, iceRow, 0, room.combat), 3, 'intact ice tile keeps speed boost');
  assert.equal(game.ticksPerStep(5, iceRow, 0, room.combat), 4, 'collapsed ice tile uses plain-floor interval');
  assert.equal(game.ticksPerStep(5, iceRow, 1, room.combat), 3);
  assert.equal(game.ticksPerStep(5, iceRow, 2, room.combat), 2);

  // Even if movePlayer is invoked directly from a collapsed ice tile, plain-floor cooldown is used.
  Object.assign(client.player, { x: 5, y: iceRow, speed: 0 });
  client.nextMoveTick = room.tick;
  const moved = game.movePlayer(client.player, client, 'left', room);
  assert.equal(moved, true);
  assert.equal(client.player.x, 4);
  assert.equal(client.nextMoveTick, room.tick + 4, 'cooldown from collapsed ice tile is 4 ticks, not 3');
});
