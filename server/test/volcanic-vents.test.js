import assert from 'node:assert/strict';
import test from 'node:test';
import { forecastDanger } from '../src/bots.js';
import { Game, MAP, VENT_CALM_MS, VENT_CYCLE_MS, VENT_ERUPT_MS, VENT_WARNING_MS, ventPhaseAt } from '../src/game.js';
import { getMap } from '../src/maps.js';
import { SLIDE_TICKS } from '../src/power-ups.js';

function makeMap(width, height, { tiles, terrainRows } = {}) {
  return {
    width,
    height,
    tiles: tiles ?? '.'.repeat(width * height),
    ...(terrainRows && { terrain: terrainRows.join('') }),
  };
}

function ventMap(width = 20, height = 10, ventCoords = [[5, 5]], wallCoords = []) {
  const tileGrid = Array.from({ length: height }, () => Array(width).fill('.'));
  for (const [x, y] of wallCoords) tileGrid[y][x] = '+';
  const terrainGrid = Array.from({ length: height }, () => Array(width).fill('.'));
  for (const [x, y] of ventCoords) terrainGrid[y][x] = 'v';
  return makeMap(width, height, {
    tiles: tileGrid.map(r => r.join('')).join(''),
    terrainRows: terrainGrid.map(r => r.join('')),
  });
}

function startMatch({ map, collapseStartMs } = {}) {
  let now = 0;
  const events = [];
  const game = new Game({
    map,
    movementSpeed: 5,
    now: () => now,
    powerUpShare: 0,
    botRandom: () => 0.5,
    ...(collapseStartMs !== undefined && { collapseStartMs }),
    onEvent: e => events.push(e),
  });
  const messages = [];
  const client = game.connect((type, fields) => messages.push({ type, ...fields }));
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Vulcan' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();
  return { game, room: client.room, client, messages, events };
}

test('ventPhaseAt cycles deterministically through calm, warning and erupting', () => {
  assert.equal(VENT_CALM_MS, 8000);
  assert.equal(VENT_WARNING_MS, 2000);
  assert.equal(VENT_ERUPT_MS, 2000);
  assert.equal(VENT_CYCLE_MS, 12000);

  assert.equal(ventPhaseAt(-50), 'calm');
  assert.equal(ventPhaseAt(0), 'calm');
  assert.equal(ventPhaseAt(7950), 'calm');
  assert.equal(ventPhaseAt(8000), 'warning');
  assert.equal(ventPhaseAt(9950), 'warning');
  assert.equal(ventPhaseAt(10000), 'erupting');
  assert.equal(ventPhaseAt(11950), 'erupting');
  assert.equal(ventPhaseAt(12000), 'calm');
  assert.equal(ventPhaseAt(20000), 'warning');
  assert.equal(ventPhaseAt(22000), 'erupting');
});

test('erupting vents damage living players, consume shield, respect invulnerability, and knock out at 0 hp', () => {
  const map = ventMap(20, 10, [[5, 5]]);
  const { game, room, client, messages, events } = startMatch({ map });
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 19, y: 9 });

  // Place player on vent (5, 5) with shield = true and hp = 2.
  Object.assign(client.player, { x: 5, y: 5, hp: 2, shield: true, invulnerableUntilMs: 0 });

  // Calm (tick 100 -> 5000 ms) and warning (tick 180 -> 9000 ms) deal no damage.
  room.tick = 99;
  game.tick();
  assert.equal(client.player.hp, 2);
  assert.equal(client.player.shield, true);

  room.tick = 179;
  game.tick();
  assert.equal(client.player.hp, 2);
  assert.equal(client.player.shield, true);

  // Eruption starts at tick 200 (10000 ms): shield absorbs the hit and grants 1000 ms invulnerability.
  room.tick = 199;
  game.tick();
  assert.equal(client.player.hp, 2);
  assert.equal(client.player.shield, false);
  assert.equal(client.player.invulnerableUntilMs, 11000);
  assert.ok(events.some(e => e.type === 'hit' && e.cause === 'vent' && e.damage === 0));

  // Still invulnerable at tick 210 (10500 ms): no damage.
  room.tick = 209;
  game.tick();
  assert.equal(client.player.hp, 2);

  // Invulnerability expires at tick 220 (11000 ms): loses 1 heart -> hp 1, invulnerable until 12000 ms.
  room.tick = 219;
  game.tick();
  assert.equal(client.player.hp, 1);
  assert.equal(client.player.invulnerableUntilMs, 12000);

  // Next eruption at tick 440 (22000 ms): loses final heart -> knocked out with internal cause 'vent',
  // wire snapshot carries 'collapse' for protocol v0 / binary compatibility.
  room.tick = 439;
  game.tick();
  assert.equal(client.player.hp, 0);
  assert.deepEqual(client.player.knockout, { cause: 'vent', tick: 440 });
  assert.ok(events.some(e => e.type === 'knockout' && e.cause === 'vent'));
  const snap = messages.filter(m => m.type === 'snapshot').at(-1);
  const wireMe = snap.players.find(p => p.playerId === client.player.playerId);
  assert.deepEqual(wireMe.knockout, { cause: 'collapse', tick: 440 });
});

test('bombs placed on or sliding onto an erupting vent detonate immediately and trigger chain reactions', () => {
  const map = ventMap(20, 10, [[5, 5]], [[5, 4]]);
  const { game, room, client } = startMatch({ map });
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 19, y: 9 });

  // During calm (tick 20 -> 1000 ms), placing a bomb on (5, 5) does not detonate immediately.
  Object.assign(client.player, { x: 5, y: 5, hp: 3, maxBombs: 2 });
  room.tick = 19;
  game.handle(client, { type: 'input', seq: 1, move: 'none', placeBomb: true });
  game.tick();
  assert.equal(room.combat.bombs.size, 1);
  assert.equal(room.combat.explosions.length, 0);
  room.combat.removeBomb(5 * map.width + 5);

  // During eruption (tick 200 -> 10000 ms), place a chained bomb at (6, 5) and place/trigger a bomb on vent (5, 5).
  room.combat.placeBomb({ playerId: 999999, squadId: 999999, x: 6, y: 5, maxBombs: 1, blastRange: 1 }, 199);
  Object.assign(client.player, { x: 5, y: 5, hp: 3, invulnerableUntilMs: 20000 });
  room.tick = 199;
  game.handle(client, { type: 'input', seq: 2, move: 'none', placeBomb: true });
  game.tick();

  // Both the vent bomb and chained bomb at (6, 5) detonated immediately and broke the crate at (5, 4).
  assert.equal(room.combat.bombs.size, 0);
  assert.equal(room.combat.explosions.length, 2);
  assert.equal(room.combat.tiles[4 * map.width + 5], '.');
});

test('a kicked bomb explodes on the exact tick it slides onto an erupting vent', () => {
  const map = ventMap(20, 10, [[5, 5]], [[5, 4]]);
  const { game, room, client } = startMatch({ map });
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 19, y: 9 });

  // Resting bomb at (4, 5) with fuse far in the future; player with kick power-up stands at (3, 5).
  room.combat.placeBomb({ playerId: 999999, squadId: 999999, x: 4, y: 5, maxBombs: 1, blastRange: 1 }, 199);
  Object.assign(client.player, { x: 3, y: 5, hp: 3, kick: true });
  client.nextMoveTick = 200;

  // Kick right into (4, 5) on eruption tick 200 (10000 ms). The bomb starts sliding and has not detonated yet.
  room.tick = 199;
  game.handle(client, { type: 'input', seq: 1, move: 'right', placeBomb: false });
  game.tick();
  assert.equal(room.combat.bombs.size, 1);
  assert.equal(room.combat.explosions.length, 0);

  // Stop sending movement so the player stays clear; advance until the slide tick that lands on vent (5, 5).
  game.handle(client, { type: 'input', seq: 2, move: 'none', placeBomb: false });
  for (let i = 1; i < SLIDE_TICKS; i++) {
    game.tick();
    assert.equal(room.combat.explosions.length, 0, 'bomb does not detonate before reaching the vent');
  }
  game.tick();
  assert.equal(room.tick, 200 + SLIDE_TICKS);
  assert.equal(room.combat.bombs.size, 0);
  assert.equal(room.combat.explosions.length, 1);
  assert.equal(room.combat.explosions[0].x, 5);
  assert.equal(room.combat.explosions[0].y, 5);
  assert.equal(room.combat.tiles[4 * map.width + 5], '.');
});

test('collapsed vent tiles stop erupting and no longer harm players or detonate bombs', () => {
  const map = ventMap(20, 10, [[5, 5]]);
  const { game, room, client } = startMatch({ map });
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 19, y: 9 });

  room.combat.tiles[5 * map.width + 5] = '~';
  assert.equal(game.isIntactVent(5, 5, room.combat), false);

  Object.assign(client.player, { x: 5, y: 5, hp: 3, invulnerableUntilMs: 0 });
  room.tick = 199; // tick 200 -> 10000 ms (erupting)
  game.tick();
  assert.equal(client.player.hp, 3);
  assert.equal(game.ventDangerForBots(room, 10000), null);
});

test('a vent that collapses on the same tick as an eruption removes its bomb without detonating', () => {
  const map = ventMap(20, 20, [[0, 5]]);
  const { game, room, client } = startMatch({ map, collapseStartMs: 10000 });
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 19, y: 19 });

  // Place a bomb on perimeter vent (0, 5) with a fuse beyond tick 200, and stand adjacent at (1, 5).
  room.combat.placeBomb({ playerId: 999999, squadId: 999999, x: 0, y: 5, maxBombs: 1, blastRange: 2 }, 190);
  Object.assign(client.player, { x: 1, y: 5, hp: 3, invulnerableUntilMs: 0 });

  // Tick 200 (10000 ms) triggers both collapse wave 1 (inset 1, sinking x = 0) and vent eruption.
  room.tick = 199;
  game.tick();
  assert.equal(room.combat.tiles[5 * map.width + 0], '~');
  assert.equal(room.combat.bombs.size, 0);
  assert.equal(room.combat.explosions.length, 0);
  assert.equal(client.player.hp, 3);
});

test('forecastDanger propagates early vent detonation ticks through blast cells and chains so regular bots escape', () => {
  const map = ventMap(20, 10, [[5, 5]]);
  const { game, room, client } = startMatch({ map });
  Object.assign(client.player, { x: 19, y: 9 });

  const [bot, controller] = [...room.botControllers.entries()][0];
  room.botControllers.clear();
  for (const other of room.bots) Object.assign(other, { x: 19, y: 9 });
  room.botControllers.set(bot, controller);
  // No class skill (#430): the bot has to walk out of danger.
  bot.skillReadyAtMs = Infinity;

  // Bomb on vent (5, 5) has fuse at tick 230, chained bomb at (6, 5) has fuse at tick 220; eruption is at tick 200.
  room.combat.placeBomb({ playerId: 999998, squadId: 999998, x: 5, y: 5, maxBombs: 1, blastRange: 1 }, 190);
  room.combat.placeBomb({ playerId: 999999, squadId: 999999, x: 6, y: 5, maxBombs: 1, blastRange: 1 }, 180);
  const dangerAt = forecastDanger(room.combat, null, { cells: new Set([5 * map.width + 5]), atTick: 200 });
  assert.equal(dangerAt(5, 5), 200);
  assert.equal(dangerAt(6, 5), 200, 'neighboring blast cell uses early vent detonation tick');
  assert.equal(dangerAt(7, 5), 200, 'chained bomb blast cell inherits early vent detonation tick');

  // If the bomb fuse is earlier than the vent eruption (190 < 200), keep the earlier fuse tick.
  room.combat.removeBomb(5 * map.width + 6);
  room.combat.bombs.get(5 * map.width + 5).detonateAtMs = 190 * 50;
  const earlierFuseDanger = forecastDanger(room.combat, null, { cells: new Set([5 * map.width + 5]), atTick: 200 });
  assert.equal(earlierFuseDanger(6, 5), 190);

  // End-to-end: resting bomb on vent (5, 5) with fuse tick 230, regular bot at (6, 5) escapes before tick 200 eruption.
  room.combat.bombs.get(5 * map.width + 5).detonateAtMs = 230 * 50;
  controller.difficulty = 'regular';
  controller.nextMoveTick = 196;
  controller.nextBombTick = 999;
  Object.assign(bot, { x: 6, y: 5, hp: 3 });

  room.tick = 195;
  while (room.tick < 200) game.tick();
  assert.equal(room.combat.bombs.size, 0, 'vent eruption detonated the resting bomb at tick 200');
  assert.equal(bot.hp, 3, 'regular bot escaped the early vent-triggered blast without losing a heart');
});

test('advanced and regular bots treat warned and erupting vents as danger tiles and escape', () => {
  const map = ventMap(20, 10, [[5, 5]]);
  const { game, room, client } = startMatch({ map });
  Object.assign(client.player, { x: 19, y: 9 });

  const [bot, controller] = [...room.botControllers.entries()][0];
  room.botControllers.clear();
  for (const other of room.bots) Object.assign(other, { x: 19, y: 9 });
  room.botControllers.set(bot, controller);
  // No class skill (#430): the bot has to walk out of danger.
  bot.skillReadyAtMs = Infinity;

  // Advanced bot on (5, 5) during warning (tick 170 -> 8500 ms) immediately chooses a move off the vent.
  controller.difficulty = 'advanced';
  controller.nextMoveTick = 170;
  Object.assign(bot, { x: 5, y: 5, hp: 3 });
  room.tick = 169;
  game.tick();
  assert.notDeepEqual([bot.x, bot.y], [5, 5], 'advanced bot escapes warned vent');

  // Regular bot on (5, 5) within last 5 ticks of warning (tick 197 -> 9850 ms) escapes before eruption at tick 200.
  controller.difficulty = 'regular';
  controller.nextMoveTick = 197;
  Object.assign(bot, { x: 5, y: 5, hp: 3 });
  room.tick = 196;
  game.tick();
  assert.notDeepEqual([bot.x, bot.y], [5, 5], 'regular bot escapes vent right before eruption');
});

test('island map contains 16 volcanic vents while arena map contains none', () => {
  const island = getMap('island');
  const islandGame = new Game({ map: island, movementSpeed: 5 });
  assert.equal(islandGame.ventTiles.length, 16);

  const arenaGame = new Game({ map: MAP, movementSpeed: 5 });
  assert.equal(arenaGame.ventTiles.length, 0);
});

test('an erupting vent does not hurt Pot in the pot or a Mushy riding a head, and knocks the rider off its hurt host (#430)', () => {
  const map = ventMap(20, 10, [[5, 5]]);
  const { game, room } = startMatch({ map });
  const [pot, rider, plain] = room.players;
  for (const player of [pot, rider, plain]) Object.assign(player, { x: 5, y: 5, px: 5 * 240, py: 5 * 240, hp: 3, invulnerableUntilMs: 0, shield: false });
  pot.hiddenUntilMs = Infinity;
  rider.ride = { hostId: plain.playerId, startedAtMs: 0, endsAtMs: Infinity };
  plain.riderId = rider.playerId;
  const eruptingMs = VENT_CALM_MS + VENT_WARNING_MS;
  assert.equal(ventPhaseAt(eruptingMs), 'erupting');
  game.applyVentDamage(room, eruptingMs);
  assert.deepEqual([pot.hp, rider.hp, plain.hp], [3, 3, 2]);
  assert.equal(rider.ride, null, 'the vent hurt the host, so Mushy drops off');
});
