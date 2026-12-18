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
    { group: 'outer_barrier', tiles: early, openMs: 25000, warningMs: 5000 },
    { group: 'outer_barrier', tiles: middle, openMs: 79000, warningMs: 5000 },
    { group: 'outer_barrier', tiles: minorOuter, openMs: 79000, warningMs: 5000 },
    { group: 'center_barrier', tiles: [...majorOuter, ...center], openMs: 118000, warningMs: 5000 },
  ]);
  assert.equal(components(combat), 28);
  const changes = new Map();
  combat.openZones(24999, changes);
  assert.equal(changes.size, 0);
  combat.openZones(25000, changes);
  assert.equal(components(combat), 19);
  combat.openZones(79000, changes);
  assert.equal(components(combat), 4);
  combat.openZones(117999, changes);
  assert.ok([...majorOuter, ...center].every(i => combat.tiles[i] === '#'));
  combat.openZones(118000, changes);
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

test('island progressive loot covers shield, heal, skull, custom powerUpShare, and disables heal in final stage', () => {
  const map = MAPS.island;
  const rolls = [];
  for (let i = 0; i < 40; i++) rolls.push(0, i / 40);
  const { combat } = match({ map, powerUpShare: 0.15, powerUpRandom: () => rolls.shift() ?? 0.5 });

  const sampleAt = elapsedMs => {
    const seen = new Set();
    for (let i = 0; i < 40; i++) {
      rolls.push(0, i / 40);
      seen.add(combat.progressiveLoot(100, elapsedMs));
    }
    return seen;
  };

  const stage0 = sampleAt(10_000);
  assert.ok(stage0.has('b') && stage0.has('r') && stage0.has('s'));
  assert.ok(!stage0.has('p') && !stage0.has('h') && !stage0.has('c') && !stage0.has('d'));

  const stage1 = sampleAt(30_000);
  assert.ok(stage1.has('k') && stage1.has('p') && stage1.has('h') && stage1.has('f') && stage1.has('c'));
  assert.ok(!stage1.has('d') && !stage1.has('x') && !stage1.has('w'));

  const stage2 = sampleAt(90_000);
  assert.ok(stage2.has('d') && stage2.has('x') && stage2.has('w') && stage2.has('h'));

  const finalDrops = sampleAt(150_000);
  assert.ok(!finalDrops.has('h'), 'heal pickups do not drop in final stage');
  assert.ok(finalDrops.has('p') && finalDrops.has('d') && finalDrops.has('c'));

  // Admin toggling only a non-basic kind still drops that kind on island, and powerUpShare: 1 stays 100%.
  const s2 = match({ map, powerUpShare: 1, powerUpRandom: () => 0.99 });
  const onlyShield = Object.fromEntries(Object.keys(s2.room.settings.enabledPowerUps).map(k => [k, k === 'shield']));
  s2.room.combat = new s2.room.combat.constructor(s2.game.map, 50, {
    layout: s2.game.zoneLayout, zoneSchedule: s2.game.zoneSchedule, coastlineCollapse: true,
    powerUpShare: 1, enabledPowerUps: onlyShield, random: () => 0.99, finalStageMs: 149_000
  });
  assert.equal(s2.room.combat.progressiveLoot(100, 10_000), 'p');
  assert.equal(s2.room.combat.progressiveLoot(100, 30_000), 'p');
});

test('island final stage enforces fast fuse, minimum range 3, 2-to-3 damage at 2:29/2:39, and disables healing', () => {
  const map = MAPS.island;
  const { room, combat, at } = match({ map });
  const attacker = room.players[0];
  const target = room.players.find(p => p.squadId !== attacker.squadId);
  const finalAtMs = room.collapseWaves.at(-1).atMs;
  assert.equal(finalAtMs, 149_000);

  // Trigger final stage at 2:29 and verify healing is disabled.
  at(finalAtMs);
  assert.equal(room.healingDisabled, true);
  assert.ok([...room.healReadyAtMs.keys()].every(i => combat.tiles[i] !== '~'));

  // Place a bomb at 2:29: fast fuse (1200 ms) and minimum blast range 3.
  Object.assign(attacker, { x: 49, y: 50, px: 49 * 240, py: 50 * 240, hp: 3, blastRange: 1, fastFuse: false, invulnerableUntilMs: 0 });
  Object.assign(target, { x: 50, y: 50, px: 50 * 240, py: 50 * 240, hp: 3, shield: false, invulnerableUntilMs: 0 });
  const tickFinal = finalAtMs / 50;
  assert.ok(combat.placeBomb(attacker, tickFinal));
  const bomb = combat.bombs.get(50 * 100 + 49);
  assert.equal(bomb.range, 3);
  assert.equal(bomb.fuseMs, 1200);

  // Detonate before 2:39 -> deals 2 damage.
  combat.advance(tickFinal + 24, [attacker, target]);
  assert.equal(target.hp, 1);

  // Detonate at 2:39 (finalStageMs + 10_000 = 159_000) -> deals 3 damage sudden death.
  Object.assign(target, { x: 50, y: 50, px: 50 * 240, py: 50 * 240, hp: 3, shield: false, invulnerableUntilMs: 0 });
  const tickSudden = (finalAtMs + 10_000) / 50;
  assert.ok(combat.placeBomb(attacker, tickSudden - 24));
  combat.advance(tickSudden, [attacker, target]);
  assert.equal(target.hp, 0);
});
