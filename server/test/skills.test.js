import test from 'node:test';
import assert from 'node:assert/strict';
import { Combat, MAX_HEARTS } from '../src/combat.js';
import { tileCentre } from '../src/geometry.js';
import {
  createSkillHooks, DEFAULT_SKILL_SETTINGS, headThrowLanding, isFrozen, normalizeSkillSettings, resetSkill,
  selfDestructArea, skillSnapshot, updateSkills,
} from '../src/skills.js';

const TICK_MS = 50;

// An open 11 x 7 floor with a wall at (5, 1) and a crate at (7, 3), unless `rows` says otherwise.
function room(players, rows = [
  '...........',
  '.....#.....',
  '...........',
  '.......+...',
  '...........',
  '...........',
  '...........',
], settings = {}) {
  const width = rows[0].length;
  const combat = new Combat({ width, height: rows.length, tiles: rows.join('') }, TICK_MS);
  const result = {
    combat, tick: 0, skillSettings: normalizeSkillSettings(settings),
    players: players.map(([playerId, squadId, character, x, y, facing = 'down']) => {
      const player = { playerId, squadId, character, x, y, px: tileCentre(x), py: tileCentre(y), facing, hp: MAX_HEARTS,
        invulnerableUntilMs: 0, shield: false, maxBombs: 3, blastRange: 2, ghostMode: null };
      resetSkill(player);
      return player;
    }),
  };
  result.rosterSlots = new Map(result.players.map((player, index) => [player.playerId, index]));
  combat.skillHooks = createSkillHooks(result);
  return result;
}

// Runs ticks until `ms` have passed, pressing Q for `presses` on the first one. Returns every hit.
function run(state, ms, presses = []) {
  const hits = [];
  const end = state.tick + Math.ceil(ms / TICK_MS);
  let first = true;
  while (state.tick < end) {
    state.tick++;
    const elapsedMs = state.tick * TICK_MS;
    updateSkills(state, first ? presses : [], elapsedMs, (player, source, damage) => hits.push({ player, source, damage, self: true }));
    first = false;
    state.combat.advance(state.tick, state.players, (player, source, damage) => hits.push({ player, source, damage }));
  }
  return hits;
}

test('skill settings default to the prototype values and reject bad ones', () => {
  assert.equal(DEFAULT_SKILL_SETTINGS.selfDestructDelayMs, 500);
  assert.equal(DEFAULT_SKILL_SETTINGS.selfDestructHearts, 1);
  assert.equal(DEFAULT_SKILL_SETTINGS.parasiteMs, 0, 'a ride has no time limit');
  assert.equal(normalizeSkillSettings({ catchMax: 3 }).catchMax, 3);
  assert.equal(normalizeSkillSettings({ selfDestructShape: 'square' }).selfDestructShape, 'square');
  for (const bad of [{ catchMax: 0 }, { catchMax: 1.5 }, { selfDestructShape: 'star' }, { nope: 1 }, null, []]) {
    assert.throws(() => normalizeSkillSettings(bad), RangeError, JSON.stringify(bad));
  }
});

test('Self-destruct goes off after the delay, costs Hothead one heart and hits rivals once, not squadmates', () => {
  const state = room([[1, 1, 'hothead', 3, 3], [2, 2, 'pot', 4, 3], [3, 3, 'nugget', 3, 5], [4, 1, 'magnet', 2, 3]]);
  const [hothead, rival, rival2, squadmate] = state.players;
  run(state, 50, [hothead]);
  assert.ok(hothead.armedUntilMs > 0, 'armed');
  assert.equal(rival.hp, 3, 'nothing yet');
  assert.equal(skillSnapshot(hothead, 50, state).state, 'armed');
  const hits = run(state, 500);
  assert.equal(hothead.hp, 2, 'the blast costs Hothead one heart');
  assert.equal(rival.hp, 2);
  assert.equal(rival2.hp, 2);
  assert.equal(squadmate.hp, 3, 'squadmates are safe');
  assert.ok(hits.some(hit => hit.self && hit.player === hothead && hit.damage === 1));
  assert.ok(state.combat.explosions.some(explosion => explosion.cells.length > 9), 'a big explosion');
  assert.ok(skillSnapshot(hothead, state.tick * TICK_MS, state).readyInMs > 0, 'cooling down');
});

test('Self-destruct knocks out a Hothead on its last heart', () => {
  const state = room([[1, 1, 'hothead', 3, 3]]);
  const [hothead] = state.players;
  hothead.hp = 1;
  run(state, 600, [hothead]);
  assert.equal(hothead.hp, 0);
  assert.equal(hothead.knockout.cause, 'bomb');
  assert.equal(hothead.knockout.ownerPlayerId, 1);
});

test('the Self-destruct area stops at walls and at the first crate, and the square shape reaches corners', () => {
  const { combat } = room([]);
  const diamond = selfDestructArea(combat, 5, 3, 3, 'diamond');
  assert.ok(!diamond.has(1 * 11 + 5), 'the wall is not hit');
  assert.ok(diamond.has(3 * 11 + 7), 'the crate is hit');
  assert.ok(!diamond.has(3 * 11 + 8), 'nothing past the crate along that row');
  assert.ok(!diamond.has(0 * 11 + 8), 'a diamond leaves the corners');
  const square = selfDestructArea(combat, 5, 3, 3, 'square');
  assert.ok(square.has(0 * 11 + 8) || square.has(6 * 11 + 8), 'a square reaches the corners');
  const big = selfDestructArea(room([], Array(9).fill('.........')).combat, 4, 4, 4, 'square');
  assert.equal(big.size, 81, 'range 4 in a square is 9 x 9');
});

test('the spread shape goes off one ring at a time', () => {
  const state = room([[1, 1, 'hothead', 5, 5], [2, 2, 'pot', 8, 5]], undefined, { selfDestructShape: 'spread' });
  const [hothead, rival] = state.players;
  run(state, 550, [hothead]);
  assert.equal(rival.hp, 3, 'ring 3 has not gone off yet');
  run(state, 300);
  assert.equal(rival.hp, 2, 'ring 3 reached the rival');
});

test('Head throw lands three tiles ahead over a wall and Nugget follows', () => {
  const state = room([[1, 1, 'nugget', 5, 3, 'up']]);
  const [nugget] = state.players;
  assert.deepEqual(headThrowLanding(state.combat, nugget, 3), { x: 5, y: 0 });
  run(state, 50, [nugget]);
  assert.ok(isFrozen(nugget), 'can not move while the head flies');
  run(state, 250);
  assert.deepEqual([nugget.x, nugget.y, nugget.px, nugget.py], [5, 0, tileCentre(5), tileCentre(0)]);
  assert.ok(!isFrozen(nugget));
});

test('Head throw lands nearer when the tile ahead is off the map, and fails with nowhere to land', () => {
  const state = room([[1, 1, 'nugget', 1, 3, 'left']]);
  const [nugget] = state.players;
  assert.deepEqual(headThrowLanding(state.combat, nugget, 3), { x: 0, y: 3 });
  const walled = room([[1, 1, 'nugget', 1, 1, 'left']], ['###', '#.#', '###']);
  assert.equal(headThrowLanding(walled.combat, walled.players[0], 3), null);
  run(walled, 50, [walled.players[0]]);
  assert.equal(walled.players[0].skillReadyAtMs, 0, 'a failed throw costs nothing');
});

test('Lid down takes no damage, bounces the first blast and sets the shorter cooldown when nothing hit', () => {
  // The lid stays down past the 2 s fuse of Pot's own bomb.
  const state = room([[1, 1, 'pot', 3, 3], [2, 2, 'magnet', 3, 6], [3, 3, 'nugget', 6, 6]], undefined, { lidDownMs: 2500 });
  const [pot, rival] = state.players;
  run(state, 50, [pot]);
  assert.ok(isFrozen(pot));
  state.combat.placeBomb(pot, state.tick);
  // Pot's own bomb goes off on Pot: no damage, and the bounce (range 4) reaches the rival 3 tiles below.
  run(state, 2600);
  assert.equal(pot.hp, 3);
  assert.equal(rival.hp, 2, 'the bounce hit the rival');
  assert.ok(!pot.hiddenUntilMs, 'out of the pot after the time');
  assert.ok(pot.skillReadyAtMs - state.tick * TICK_MS > 3000, 'the long cooldown after blocking a blast');

  const quiet = room([[1, 1, 'pot', 3, 3]]);
  run(quiet, 50, [quiet.players[0]]);
  run(quiet, 100, [quiet.players[0]]);
  assert.ok(!quiet.players[0].hiddenUntilMs, 'a second press comes out');
  assert.equal(quiet.players[0].skillReadyAtMs, 100 + 3000, 'the short cooldown when nothing hit');
});

test('Parasite on a rival: Mushy rides along, can not be hit, and drops off when the host is hit', () => {
  const state = room([[1, 1, 'mushy', 3, 3], [2, 2, 'pot', 4, 3], [3, 1, 'magnet', 9, 6]]);
  const [mushy, host] = state.players;
  run(state, 50, [mushy]);
  assert.equal(mushy.ride.hostId, 2);
  assert.equal(host.riderId, 1);
  assert.equal(host.skillShield, false, 'no shield on a rival');
  host.px += 60;
  run(state, 50);
  assert.equal(mushy.px, host.px, 'the rider follows the host');
  // Mushy places a bomb on the host's tile.
  assert.ok(state.combat.placeBomb(mushy, state.tick));
  run(state, 2100);
  assert.equal(host.hp, 2, 'the host is hit');
  assert.equal(mushy.hp, 3, 'the rider is not');
  assert.equal(mushy.ride, null, 'and drops off');
  assert.equal(host.riderId, 0);
  assert.ok(mushy.skillReadyAtMs > state.tick * TICK_MS, 'the cooldown starts on dropping off');
});

test('Parasite on a squadmate gives a shield that takes one hit, then Mushy drops off', () => {
  const state = room([[1, 1, 'mushy', 3, 3], [2, 1, 'pot', 3, 4], [3, 2, 'magnet', 9, 6]]);
  const [mushy, host, rival] = state.players;
  run(state, 50, [mushy]);
  assert.equal(host.skillShield, true);
  assert.equal(skillSnapshot(host, 50, state).shield, true);
  rival.x = host.x;
  rival.y = host.y;
  state.combat.placeBomb(rival, state.tick);
  run(state, 2100);
  assert.equal(host.hp, 3, 'the shield took the hit');
  assert.equal(host.skillShield, false);
  assert.equal(mushy.ride, null);
});

test('Parasite needs someone within reach, rides until the host is hurt, and can be given a time limit', () => {
  const alone = room([[1, 1, 'mushy', 0, 0], [2, 2, 'pot', 9, 6]]);
  run(alone, 50, [alone.players[0]]);
  assert.equal(alone.players[0].ride, null);
  const state = room([[1, 1, 'mushy', 3, 3], [2, 2, 'pot', 4, 3]], undefined, { lidDownMs: 5000 });
  const [mushy, pot] = state.players;
  run(state, 50, [mushy]);
  run(state, 20_000);
  assert.ok(mushy.ride, 'still riding after 20 seconds');
  assert.equal(skillSnapshot(mushy, state.tick * TICK_MS, state).stateMs, 0, 'no time left to show');
  // Pot hides under its lid: the lid takes the blast, Pot is not hurt, and Mushy stays on.
  run(state, 50, [pot]);
  state.combat.placeBomb({ ...pot, playerId: 9, squadId: 9, x: 4, y: 4 }, state.tick);
  run(state, 2100);
  assert.equal(pot.hp, 3);
  assert.ok(mushy.ride, 'the lid taking a hit does not knock Mushy off');
  const limited = room([[1, 1, 'mushy', 3, 3], [2, 2, 'pot', 4, 3]], undefined, { parasiteMs: 3000 });
  run(limited, 50, [limited.players[0]]);
  run(limited, 3000);
  assert.equal(limited.players[0].ride, null, 'off after the time limit');
});

test('Catch holds nearby bombs with their fuses paused, then throws them as Magnet\'s', () => {
  const state = room([[1, 1, 'magnet', 2, 3, 'right'], [2, 2, 'pot', 4, 0], [3, 2, 'nugget', 9, 3]]);
  const [magnet, owner, target] = state.players;
  state.combat.placeBomb(owner, state.tick);
  run(state, 1000);
  run(state, 50, [magnet]);
  assert.equal(state.combat.bombs.size, 0, 'off the map');
  assert.equal(magnet.held.length, 1);
  run(state, 1500);
  assert.equal(magnet.held.length, 1, 'still held: the fuse does not burn');
  run(state, 50, [magnet]);
  const [bomb] = state.combat.bombs.values();
  assert.equal(bomb.ownerPlayerId, 1, 'now Magnet\'s bomb');
  assert.ok(bomb.slide, 'sliding away');
  run(state, 1500);
  assert.equal(magnet.hp, 3);
  assert.ok(target.hp <= 3);
});

test('Catch drops held bombs at Magnet\'s feet after the hold time, and Magnet\'s own throw can not hurt Magnet', () => {
  const state = room([[1, 1, 'magnet', 3, 3], [2, 2, 'pot', 4, 3]]);
  const [magnet, owner] = state.players;
  state.combat.placeBomb(owner, state.tick);
  run(state, 50, [magnet]);
  run(state, 3000);
  assert.equal(magnet.held.length, 0);
  const [bomb] = state.combat.bombs.values();
  assert.deepEqual([bomb.x, bomb.y], [3, 3], 'dropped at Magnet\'s feet');
  run(state, 2100);
  assert.equal(magnet.hp, 3, 'the dropped bomb can not hurt Magnet');
  assert.equal(owner.hp, 2);
});

test('knocked-out players lose their skill state, and a rider drops off a knocked-out host', () => {
  const state = room([[1, 1, 'mushy', 3, 3], [2, 2, 'pot', 4, 3]]);
  const [mushy, host] = state.players;
  run(state, 50, [mushy]);
  host.hp = 0;
  run(state, 50);
  assert.equal(mushy.ride, null);
  assert.equal(host.riderId, 0);
});
