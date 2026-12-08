import assert from 'node:assert/strict';
import test from 'node:test';
import { COVER_REVEAL_DISTANCE, Game, MAP } from '../src/game.js';
import { getMap } from '../src/maps.js';

function makeMap(width, height, terrainRows) {
  return {
    width,
    height,
    tiles: '.'.repeat(width * height),
    ...(terrainRows && { terrain: terrainRows.join('') }),
  };
}

function coverMap(width = 20, height = 10, coverTiles = [[5, 5], [6, 5]]) {
  const grid = Array.from({ length: height }, () => Array(width).fill('.'));
  for (const [x, y] of coverTiles) grid[y][x] = 'g';
  return makeMap(width, height, grid.map(row => row.join('')));
}

function startMatch({ map, ghostsEnabled = false } = {}) {
  let now = 0;
  const game = new Game({ map, movementSpeed: 5, now: () => now, powerUpShare: 0, botRandom: () => 0.5 });
  if (ghostsEnabled) game.configureGhosts({ ghostsEnabled: true });
  const client = game.connect(() => {}, { ghostControls: ghostsEnabled });
  game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Scout' });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();
  return { game, room: client.room, client };
}

test('isInCover and isConcealedFromSquad apply Manhattan distance 2 reveal radius and squad visibility', () => {
  assert.equal(COVER_REVEAL_DISTANCE, 2);
  const map = coverMap(20, 10, [[5, 5], [6, 5]]);
  const { game, room, client } = startMatch({ map, ghostsEnabled: true });
  const squadA = client.player.squadId;
  const squadmate = room.players.find(p => p.squadId === squadA && p !== client.player);
  const rival = room.players.find(p => p.squadId !== squadA);
  assert.ok(squadmate && rival);

  // Move all other players far away.
  for (const p of room.players) Object.assign(p, { x: 19, y: 9 });

  // Rival stands in cover at (5, 5); Squad A stands far away at (1, 1).
  Object.assign(rival, { x: 5, y: 5, hp: 3 });
  Object.assign(client.player, { x: 1, y: 1, hp: 3 });
  Object.assign(squadmate, { x: 1, y: 2, hp: 3 });
  assert.equal(game.isInCover(5, 5, room.combat), true);
  assert.equal(game.isInCover(4, 5, room.combat), false);

  // Own squad always sees rival; distant Squad A cannot.
  assert.equal(game.isConcealedFromSquad(rival, rival.squadId, room), false);
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), true);

  // Distance 3 (Manhattan |2-5|+|5-5|=3) stays concealed.
  Object.assign(client.player, { x: 2, y: 5 });
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), true);

  // Distance 2 (Manhattan |3-5|+|5-5|=2) reveals the rival.
  Object.assign(client.player, { x: 3, y: 5 });
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), false);

  // Diagonal distance 2 (|4-5|+|4-5|=2) also reveals; diagonal distance 3 (|3-5|+|4-5|=3) stays concealed.
  Object.assign(client.player, { x: 4, y: 4 });
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), false);
  Object.assign(client.player, { x: 3, y: 4 });
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), true);

  // A living squadmate within distance 2 also reveals the rival for Squad A.
  Object.assign(squadmate, { x: 5, y: 7 });
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), false);

  // Knocked-out (non-ghost) squadmate does not spot; active ghost squadmate does spot.
  Object.assign(squadmate, { hp: 0, ghostMode: 'spectating' });
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), true);
  Object.assign(squadmate, { ghostMode: 'ghost' });
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), false);

  // Knocked-out rivals and active ghost rivals are never concealed by cover.
  Object.assign(squadmate, { x: 1, y: 1, hp: 3, ghostMode: undefined });
  Object.assign(rival, { hp: 0, ghostMode: 'spectating' });
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), false);
  Object.assign(rival, { hp: 0, ghostMode: 'ghost' });
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), false);

  // Collapsed cover ('~') no longer provides cover.
  Object.assign(rival, { hp: 3, ghostMode: undefined });
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), true);
  room.combat.tiles[5 * map.width + 5] = '~';
  assert.equal(game.isInCover(5, 5, room.combat), false);
  assert.equal(game.isConcealedFromSquad(rival, squadA, room), false);
});

test('island map has intact cover tiles while arena map has none', () => {
  const island = getMap('island');
  const islandGame = new Game({ map: island, movementSpeed: 5 });
  const coverIdx = island.terrain.indexOf('g');
  assert.ok(coverIdx >= 0);
  assert.equal(islandGame.isInCover(coverIdx % island.width, Math.floor(coverIdx / island.width)), true);

  const arenaGame = new Game({ map: MAP, movementSpeed: 5 });
  assert.equal(arenaGame.isInCover(15, 15), false);
});

test('bots do not target concealed opponents in cover beyond Manhattan distance 2', () => {
  const map = coverMap(20, 10, [[8, 5]]);
  const { game, room, client } = startMatch({ map });
  const [bot, controller] = [...room.botControllers.entries()].find(([p]) => p.squadId !== client.player.squadId);
  room.botControllers.clear();
  for (const p of room.players) Object.assign(p, { x: 19, y: 9 });

  // Give the bot blastRange 4 and place the human in cover at (8, 5), 3 tiles away from bot at (5, 5).
  controller.difficulty = 'regular';
  controller.nextBombTick = 0;
  Object.assign(bot, { x: 5, y: 5, hp: 3, blastRange: 4 });
  Object.assign(client.player, { x: 8, y: 5, hp: 3 });

  const canSee = opponent => !game.isConcealedFromSquad(opponent, bot.squadId, room);
  const noDanger = () => undefined;

  // At distance 3, rival in cover is concealed -> bot should not place a bomb for them.
  assert.equal(controller.wantsBomb(bot, room, noDanger, 4, canSee), false);

  // Move bot to (6, 5) (distance 2) -> rival is revealed -> bot places a bomb.
  bot.x = 6;
  controller.nextBombTick = 0;
  assert.equal(controller.wantsBomb(bot, room, noDanger, 4, canSee), true);

  // Move bot back to (5, 5) and rival onto plain floor at (9, 5) (distance 4, still in blastRange 4) -> visible -> bot bombs.
  bot.x = 5;
  client.player.x = 9;
  controller.nextBombTick = 0;
  assert.equal(controller.wantsBomb(bot, room, noDanger, 4, canSee), true);
});

test('game.tick() wires cover visibility into bot bomb placement', () => {
  const map = coverMap(20, 10, [[8, 5]]);
  const { game, room, client } = startMatch({ map });
  const [bot, controller] = [...room.botControllers.entries()].find(([p]) => p.squadId !== client.player.squadId);
  room.botControllers.clear();
  for (const p of room.players) Object.assign(p, { x: 19, y: 9 });
  room.botControllers.set(bot, controller);

  controller.difficulty = 'regular';
  controller.chooseMove = () => 'none';
  controller.nextMoveTick = 1;
  controller.nextBombTick = 1;
  Object.assign(bot, { x: 5, y: 5, hp: 3, blastRange: 4 });
  Object.assign(client.player, { x: 8, y: 5, hp: 3 });

  // Distance 3 from bot to rival in cover -> game.tick() places no bomb.
  game.tick();
  assert.equal(room.combat.bombs.size, 0);

  // Move bot to distance 2 (6, 5) -> rival in cover is revealed -> game.tick() places a bomb.
  bot.x = 6;
  controller.nextMoveTick = room.tick + 1;
  controller.nextBombTick = room.tick + 1;
  game.tick();
  assert.equal(room.combat.bombs.size, 1);
  assert.equal(room.combat.bombs.get(5 * map.width + 6)?.ownerPlayerId, bot.playerId);
});
