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

function terrainRowsMap(width = 20, height = 10, mudRow = 4, quicksandRow = 6, plainRow = 2) {
  const rows = Array.from({ length: height }, (_, y) => {
    if (y === mudRow) return 'm'.repeat(width);
    if (y === quicksandRow) return 'q'.repeat(width);
    return '.'.repeat(width);
  });
  return { map: makeMap(width, height, rows), mudRow, quicksandRow, plainRow };
}

function startMatch({ map, movementSpeed = 5, ghostsEnabled = false } = {}) {
  let now = 0;
  const game = new Game({ map, movementSpeed, now: () => now, powerUpShare: 0, botRandom: () => 0.5 });
  if (ghostsEnabled) game.configureGhosts({ ghostsEnabled: true });
  const messages = [];
  const client = game.connect((type, fields) => messages.push({ type, ...fields }), { ghostControls: ghostsEnabled });
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Walker' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();
  const room = client.room;
  return { game, room, client, messages, elapse: ms => { now += ms; } };
}

test('ticksPerStep increases step interval on mud and quicksand and stacks with speed power-ups', () => {
  const { map, mudRow, quicksandRow, plainRow } = terrainRowsMap();
  const game = new Game({ map, movementSpeed: 5 });

  // Default speed (5 tiles/s -> moveInterval 4): plain 4/3/2, mud 5/4/3, quicksand 6/5/4.
  assert.deepEqual([0, 1, 2].map(s => game.ticksPerStep(1, plainRow, s)), [4, 3, 2]);
  assert.deepEqual([0, 1, 2].map(s => game.ticksPerStep(1, mudRow, s)), [5, 4, 3]);
  assert.deepEqual([0, 1, 2].map(s => game.ticksPerStep(1, quicksandRow, s)), [6, 5, 4]);

  // High movement speeds still slow down strictly relative to plain floor (+1 / +2 minimum).
  const fast10 = new Game({ map, movementSpeed: 10 });
  assert.deepEqual([0, 1, 2].map(s => fast10.ticksPerStep(1, plainRow, s)), [2, 2, 1]);
  assert.deepEqual([0, 1, 2].map(s => fast10.ticksPerStep(1, mudRow, s)), [3, 3, 2]);
  assert.deepEqual([0, 1, 2].map(s => fast10.ticksPerStep(1, quicksandRow, s)), [4, 4, 3]);

  const fast20 = new Game({ map, movementSpeed: 20 });
  assert.deepEqual([0, 1, 2].map(s => fast20.ticksPerStep(1, plainRow, s)), [1, 1, 1]);
  assert.deepEqual([0, 1, 2].map(s => fast20.ticksPerStep(1, mudRow, s)), [2, 2, 2]);
  assert.deepEqual([0, 1, 2].map(s => fast20.ticksPerStep(1, quicksandRow, s)), [3, 3, 3]);

  // Slower movement speeds scale proportionally and stay whole ticks.
  const slow2 = new Game({ map, movementSpeed: 2 });
  assert.deepEqual([0, 1, 2].map(s => slow2.ticksPerStep(1, plainRow, s)), [10, 8, 6]);
  assert.deepEqual([0, 1, 2].map(s => slow2.ticksPerStep(1, mudRow, s)), [13, 11, 8]);
  assert.deepEqual([0, 1, 2].map(s => slow2.ticksPerStep(1, quicksandRow, s)), [15, 12, 9]);

  // Real island map mud ('m') and quicksand ('q') tiles vs plain floor.
  const island = getMap('island');
  const islandGame = new Game({ map: island, movementSpeed: 5 });
  const mudIdx = island.terrain.indexOf('m');
  const qsIdx = island.terrain.indexOf('q');
  const plainIdx = island.terrain.indexOf('.');
  assert.ok(mudIdx >= 0 && qsIdx >= 0 && plainIdx >= 0);
  assert.equal(islandGame.ticksPerStep(mudIdx % island.width, Math.floor(mudIdx / island.width), 0), 5);
  assert.equal(islandGame.ticksPerStep(qsIdx % island.width, Math.floor(qsIdx / island.width), 0), 6);
  assert.equal(islandGame.ticksPerStep(plainIdx % island.width, Math.floor(plainIdx / island.width), 0), 4);
});

test('maps without terrain or without mud/quicksand tiles keep movement speed unchanged', () => {
  const noTerrain = new Game({ map: makeMap(20, 10), movementSpeed: 5 });
  const arena = new Game({ map: MAP, movementSpeed: 5 });
  for (const game of [noTerrain, arena]) {
    assert.deepEqual([0, 1, 2].map(s => game.ticksPerStep(5, 5, s)), [4, 3, 2]);
  }
  // Healing ('h') on arena is not slowed down.
  assert.equal(arena.terrainAt(15, 15), 'h');
  assert.equal(arena.ticksPerStep(15, 15, 0), 4);
});

test('normal players and players with speed power-ups move slower across mud and quicksand than plain floor', () => {
  const { map, mudRow, quicksandRow, plainRow } = terrainRowsMap(30, 10, 4, 6, 2);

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

  // Speed 0: plain every 4, mud every 5, quicksand every 6 ticks.
  assert.deepEqual(measureStepTicks(plainRow, 0, 20), [1, 5, 9, 13, 17]);
  assert.deepEqual(measureStepTicks(mudRow, 0, 20), [1, 6, 11, 16]);
  assert.deepEqual(measureStepTicks(quicksandRow, 0, 20), [1, 7, 13, 19]);

  // Speed 1: plain every 3, mud every 4, quicksand every 5 ticks.
  assert.deepEqual(measureStepTicks(plainRow, 1, 16), [1, 4, 7, 10, 13, 16]);
  assert.deepEqual(measureStepTicks(mudRow, 1, 16), [1, 5, 9, 13]);
  assert.deepEqual(measureStepTicks(quicksandRow, 1, 16), [1, 6, 11, 16]);

  // Speed 2: plain every 2, mud every 3, quicksand every 4 ticks.
  assert.deepEqual(measureStepTicks(plainRow, 2, 13), [1, 3, 5, 7, 9, 11, 13]);
  assert.deepEqual(measureStepTicks(mudRow, 2, 13), [1, 4, 7, 10, 13]);
  assert.deepEqual(measureStepTicks(quicksandRow, 2, 13), [1, 5, 9, 13]);
});

test('stepping onto and off mud and quicksand applies slowdown only when stepping away from those tiles', () => {
  const rows = Array.from({ length: 10 }, () => '.'.repeat(20));
  // x=2 plain, x=3 mud, x=4 quicksand, x=5 plain
  rows[5] = '...mq' + '.'.repeat(15);
  const { game, room, client } = startMatch({ map: makeMap(20, 10, rows), movementSpeed: 5 });
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 19, y: 9 });
  Object.assign(client.player, { x: 2, y: 5, speed: 0 });
  client.nextMoveTick = 1;
  game.handle(client, { type: 'input', seq: 1, move: 'right', placeBomb: false });

  const steps = [];
  for (let i = 0; i < 20; i++) {
    const before = client.player.x;
    game.tick();
    if (client.player.x > before) steps.push({ tick: room.tick, x: client.player.x });
  }
  // Tick 1: (2->3, plain=4) next=5
  // Tick 5: (3->4, mud=5) next=10
  // Tick 10: (4->5, quicksand=6) next=16
  // Tick 16: (5->6, plain=4) next=20
  // Tick 20: (6->7, plain=4) next=24
  assert.deepEqual(steps, [
    { tick: 1, x: 3 },
    { tick: 5, x: 4 },
    { tick: 10, x: 5 },
    { tick: 16, x: 6 },
    { tick: 20, x: 7 },
  ]);
});

test('ghosts also experience mud and quicksand slowdown scaled by GHOST_MOVEMENT_FACTOR', () => {
  const { map, mudRow, quicksandRow, plainRow } = terrainRowsMap(30, 10, 4, 6, 2);

  function measureGhostSteps(row, speed, totalTicks = 28) {
    const { game, room, client } = startMatch({ map, movementSpeed: 5, ghostsEnabled: true });
    room.botControllers.clear();
    for (const bot of room.bots) Object.assign(bot, { x: 29, y: 9 });
    Object.assign(client.player, { x: 1, y: row, hp: 0, speed, ghostMode: 'ghost', wasGhost: true });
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

  // Plain ghost (speed 0): 4 / 0.8 = 5 ticks -> 1, 6, 11, 16, 21, 26.
  assert.deepEqual(measureGhostSteps(plainRow, 0, 26), [1, 6, 11, 16, 21, 26]);
  // Mud ghost (speed 0): 5 / 0.8 = 6.25 ticks -> 1, 8 (7.25->8, next 13.5), 14 (13.5->14, next 19.75), 20 (19.75->20, next 26), 26.
  assert.deepEqual(measureGhostSteps(mudRow, 0, 26), [1, 8, 14, 20, 26]);
  // Quicksand ghost (speed 0): 6 / 0.8 = 7.5 ticks -> 1, 9 (8.5->9, next 16), 16, 24 (23.5->24).
  assert.deepEqual(measureGhostSteps(quicksandRow, 0, 26), [1, 9, 16, 24]);
});

test('bots receive mud and quicksand moveInterval and step slower on mud and quicksand', () => {
  const { map, mudRow, quicksandRow, plainRow } = terrainRowsMap(30, 10, 4, 6, 2);

  function measureBot(row) {
    const { game, room, client } = startMatch({ map, movementSpeed: 5 });
    Object.assign(client.player, { x: 29, y: 9 });
    const [bot, controller] = [...room.botControllers.entries()][0];
    room.botControllers.clear();
    for (const other of room.bots) Object.assign(other, { x: 29, y: 9 });
    Object.assign(bot, { x: 1, y: row, speed: 0 });
    controller.nextMoveTick = 1;
    const seenIntervals = [];
    const origChoose = controller.chooseMove.bind(controller);
    controller.chooseMove = (player, r, dangerAt, moveInterval) => {
      seenIntervals.push(moveInterval);
      return 'right';
    };
    controller.wantsBomb = () => false;
    room.botControllers.set(bot, controller);
    const stepTicks = [];
    for (let i = 0; i < 19; i++) {
      const before = bot.x;
      game.tick();
      if (bot.x > before) stepTicks.push(room.tick);
    }
    assert.ok(origChoose);
    return { seenIntervals, stepTicks };
  }

  const plain = measureBot(plainRow);
  const mud = measureBot(mudRow);
  const qs = measureBot(quicksandRow);

  assert.deepEqual(plain.seenIntervals, [4, 4, 4, 4, 4]);
  assert.deepEqual(plain.stepTicks, [1, 5, 9, 13, 17]);

  assert.deepEqual(mud.seenIntervals, [5, 5, 5, 5]);
  assert.deepEqual(mud.stepTicks, [1, 6, 11, 16]);

  assert.deepEqual(qs.seenIntervals, [6, 6, 6, 6]);
  assert.deepEqual(qs.stepTicks, [1, 7, 13, 19]);
});

test('collapsed mud and quicksand tiles are impassable and no longer apply slowdown', () => {
  const { map, mudRow, quicksandRow } = terrainRowsMap(20, 10, 4, 6, 2);
  const { game, room, client } = startMatch({ map, movementSpeed: 5 });
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 19, y: 9 });

  const mudCollapsedIdx = mudRow * map.width + 5;
  const qsCollapsedIdx = quicksandRow * map.width + 5;
  room.combat.tiles[mudCollapsedIdx] = '~';
  room.combat.tiles[qsCollapsedIdx] = '~';

  // Impassable: player at (4, mudRow) cannot step right into collapsed mud (5, mudRow).
  Object.assign(client.player, { x: 4, y: mudRow, speed: 0 });
  client.nextMoveTick = 1;
  game.handle(client, { type: 'input', seq: 1, move: 'right', placeBomb: false });
  game.tick();
  assert.deepEqual([client.player.x, client.player.y], [4, mudRow]);

  // Movement rules no longer apply to collapsed mud or quicksand tiles.
  assert.equal(game.terrainAt(5, mudRow), 'm');
  assert.equal(game.terrainAt(5, quicksandRow), 'q');
  assert.equal(game.ticksPerStep(4, mudRow, 0, room.combat), 5, 'intact mud keeps slowdown');
  assert.equal(game.ticksPerStep(5, mudRow, 0, room.combat), 4, 'collapsed mud uses plain-floor interval');
  assert.equal(game.ticksPerStep(4, quicksandRow, 0, room.combat), 6, 'intact quicksand keeps slowdown');
  assert.equal(game.ticksPerStep(5, quicksandRow, 0, room.combat), 4, 'collapsed quicksand uses plain-floor interval');

  // Direct movePlayer from collapsed quicksand uses plain-floor cooldown (4, not 6).
  Object.assign(client.player, { x: 5, y: quicksandRow, speed: 0 });
  client.nextMoveTick = room.tick;
  assert.equal(game.movePlayer(client.player, client, 'left', room), true);
  assert.equal(client.player.x, 4);
  assert.equal(client.nextMoveTick, room.tick + 4);
});
