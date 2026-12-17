import assert from 'node:assert/strict';
import test from 'node:test';
import { BotController } from '../src/bots.js';
import { Game, MAP } from '../src/game.js';
import { MAPS } from '../src/maps.js';

function match(options = {}) {
  const game = new Game({ now: () => 0, ...options });
  game.configureGhosts({ ghostsEnabled: true });
  const messages = [];
  const client = game.connect((type, fields) => messages.push({ type, ...fields }),
    { ghostControls: true, ghostDeadline: true, coastlineCollapse: true });
  game.handle(client, { type: 'create_room', displayName: 'Host', requestId: 1 });
  game.handle(client, { type: 'client_ready', ready: true });
  game.handle(client, { type: 'start_match' });
  game.tick();
  const { room } = client;
  room.botControllers.clear();
  const at = ms => {
    room.tick = ms / 50 - 1;
    game.tick();
    return messages.findLast(m => m.type === 'snapshot');
  };
  return { client, game, room, combat: room.combat, start: messages.find(m => m.type === 'match_start'), at };
}

// Crates can be cleared. Permanent walls and locked barriers must partition the board exactly.
function components({ tiles, width }) {
  const seen = new Set();
  let count = 0;
  for (let i = 0; i < tiles.length; i++) {
    if (seen.has(i) || tiles[i] === '#') continue;
    count++;
    const queue = [i];
    seen.add(i);
    for (const j of queue) {
      for (const k of [j - 1, j + 1, j - width, j + width]) {
        if (k < 0 || k >= tiles.length || seen.has(k) || tiles[k] === '#') continue;
        queue.push(k);
        seen.add(k);
      }
    }
  }
  return count;
}

test('arena has three balanced spawn zones, then one ring, then one arena', () => {
  const map = MAPS.arena;
  const { room, combat, start } = match({ map });
  const { roles, outer, center } = map.zones;
  const squads = new Map();
  for (const { x, y, squadId } of room.players) {
    const role = roles[y * map.width + x];
    if (squads.has(squadId)) assert.equal(squads.get(squadId), role);
    squads.set(squadId, role);
  }
  for (const role of [1, 2, 3]) assert.equal([...squads.values()].filter(r => r === role).length, 11);
  assert.deepEqual(start.zones, [
    { group: 'outer_barrier', tiles: outer, warningMs: 5000, openMs: 45000 },
    { group: 'center_barrier', tiles: center, warningMs: 5000, openMs: 90000 },
  ]);
  assert.equal(components(combat), 4);
  const changes = new Map();
  combat.openZones(44999, changes);
  assert.equal(changes.size, 0);
  combat.openZones(45000, changes);
  assert.deepEqual([...changes.keys()], outer);
  assert.equal(components(combat), 2);
  combat.openZones(89999, changes);
  assert.ok(center.every(i => combat.tiles[i] === '#'));
  combat.openZones(90000, changes);
  assert.ok([...outer, ...center].every(i => combat.tiles[i] === '.'));
  assert.equal(components(combat), 1);
});

test('island splits squads across 9 outer sectors, merges into 3 mid-game regions, then opens the center', () => {
  const map = MAPS.island;
  const { room, combat, start } = match({ map });
  const { roles, inner, early, middle, minorOuter, majorOuter, center } = map.zones;
  const sectorCounts = Array.from({ length: 9 }, () => new Set());
  for (const { x, y, squadId } of room.players) {
    const idx = y * map.width + x;
    const role = roles[idx];
    assert.ok(role >= 1 && role <= 9);
    assert.equal(inner[idx], false);
    assert.equal(sectorCounts[role - 1].has(squadId), false, 'teammates spawn in distinct outer sectors');
    sectorCounts[role - 1].add(squadId);
  }
  for (const set of sectorCounts) assert.equal(set.size, 11);
  assert.deepEqual(start.zones, [
    { group: 'outer_barrier', tiles: early, openMs: 40000, warningMs: 5000 },
    { group: 'outer_barrier', tiles: middle, openMs: 70000, warningMs: 5000 },
    { group: 'outer_barrier', tiles: minorOuter, openMs: 70000, warningMs: 5000 },
    { group: 'center_barrier', tiles: [...majorOuter, ...center], openMs: 115000, warningMs: 5000 },
  ]);
  assert.equal(components(combat), 28);
  const changes = new Map();
  combat.openZones(39999, changes);
  assert.equal(changes.size, 0);
  combat.openZones(40000, changes);
  assert.equal(components(combat), 19);
  combat.openZones(70000, changes);
  assert.equal(components(combat), 4);
  combat.openZones(114999, changes);
  assert.ok([...majorOuter, ...center].every(i => combat.tiles[i] === '#'));
  combat.openZones(115000, changes);
  assert.ok([...early, ...middle, ...minorOuter, ...majorOuter, ...center].every(i => combat.tiles[i] === '.'));
  assert.equal(components(combat), 1);
});

test('unlock deltas preserve earlier holes and give a simultaneous collapse priority', () => {
  const { combat, at } = match({ collapseStartMs: 5000, collapseIntervalMs: 5000,
    outerZoneOpenMs: 10000, centerZoneOpenMs: 10000 });
  at(5000);
  const snapshot = at(10000);
  const deltas = new Map(snapshot.tileChanges.map(({ x, y, tile }) => [100 * y + x, tile]));
  assert.equal(deltas.size, snapshot.tileChanges.length);
  for (const i of [...MAP.zones.outer, ...MAP.zones.center]) {
    const { x, y } = combat.coordinates(i);
    const edge = Math.min(x, y, 99 - x, 99 - y);
    assert.equal(combat.tiles[i], edge < 10 ? '~' : '.');
    assert.equal(deltas.get(i), edge < 5 ? undefined : edge < 10 ? '~' : '.');
  }
});

test('bots turn at barriers and blasts, slides and throws cannot cross', () => {
  const { combat, room, client } = match();
  const player = Object.assign(client.player, { x: 48, y: 74, facing: 'right' });
  assert.equal(combat.canEnter(49, 74, true), false);
  for (const tier of ['beginner', 'regular', 'advanced']) {
    const bot = new BotController(() => 0.5, tier);
    bot.move = 'right';
    bot.nextTurnTick = 100;
    assert.ok(['up', 'down', 'left'].includes(bot.chooseMove(player, room, () => undefined, 4)));
  }
  for (const pierce of [true, false]) {
    assert.ok(!combat.blastTiles({ x: 48, y: 74, range: 4, pierce }).includes(7450));
  }
  assert.ok(combat.placeBomb(player, 0));
  assert.equal(combat.throwBomb(player, 1), false);
  assert.ok(combat.kickBomb(48, 74, [1, 0], 1, player));
  combat.slideBombs(10, []);
  assert.ok(combat.bombs.has(7448));
  combat.openZones(45000, new Map());
  assert.ok(combat.canEnter(49, 74));
  assert.ok(combat.throwBomb(player, 11));
});

test('ghost possession and nearest floor stay in reachable zones', () => {
  const { client, game, room, combat } = match();
  const ghost = Object.assign(client.player, { x: 48, y: 74, hp: 0, ghostMode: 'spectating' });
  const target = Object.assign(room.bots[0], { x: 52, y: 74 });
  const attempt = () => {
    ghost.ghostMode = 'spectating';
    client.pendingGhostReturnTargetId = target.playerId;
    game.updateGhostAfterCombat(client);
  };
  attempt();
  assert.equal(ghost.x, 48);
  combat.openZones(45000, new Map());
  attempt();
  assert.equal(ghost.x, 52);
  assert.equal(ghost.ghostMode, 'ghost');
  combat.tiles.fill('~');
  combat.tiles[4545] = '.';
  game.updateGhostAfterCombat(client);
  assert.equal(ghost.ghostMode, 'spectating');
  combat.openZones(90000, new Map());
  attempt();
  assert.deepEqual([ghost.x, ghost.y], [45, 45]);
});

test('disabled zones start open and omit warning data', () => {
  const { start, combat } = match({ zonesEnabled: false });
  assert.equal(start.zones, undefined);
  assert.ok([...MAP.zones.outer, ...MAP.zones.center].every(i => combat.tiles[i] === '.'));
});
