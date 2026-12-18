// Free movement in a real match (#361): the Game wires stepPlayer, the input queue, bots and snapshots together.
import assert from 'node:assert/strict';
import test from 'node:test';
import { Game, MAP } from '../src/game.js';
import { getMap } from '../src/maps.js';
import { setPlayerTile, syncTile } from '../src/free-movement.js';
import { colliderTiles } from '../src/geometry.js';
import { isFrozen } from '../src/skills.js';
import snapshotReader from '../../shared/snapshot-reader.js';

const FREE = { mode: 'free' };
const V7 = { binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true, standingsSnapshots: true,
  powerUpSnapshots: true, bombPassSnapshots: true, fastFuseSnapshots: true, healSnapshots: true, curseSnapshots: true };
const V8 = { ...V7, freeMoveSnapshots: true };

// A 30 × 30 open map: a wall at (6, 10), ice, mud and quicksand from x = 2 to 6 on rows 5, 8 and 12,
// and a healing tile at (4, 15).
function openMap() {
  const width = 30, height = 30;
  const tiles = Array(width * height).fill('.');
  tiles[10 * width + 6] = '#';
  const terrain = Array(width * height).fill('.');
  for (let x = 2; x <= 6; x++) {
    terrain[5 * width + x] = 'i';
    terrain[8 * width + x] = 'm';
    terrain[12 * width + x] = 'q';
  }
  terrain[15 * width + 4] = 'h';
  return { width, height, tiles: tiles.join(''), terrain: terrain.join('') };
}

function connect(game, options = {}) {
  const messages = [];
  const client = game.connect((type, data) => {
    messages.push([type, Buffer.isBuffer(data) ? data : structuredClone(data)]);
    return 1;
  }, options);
  return { client, messages, send: message => game.handle(client, message),
    last: (type = 'snapshot') => messages.findLast(([kind]) => kind === type)?.[1] };
}

// Two humans in one squad. Bots only when asked, so they cannot get in the way.
function setup({ movement = FREE, map = openMap(), bots = false, ghosts = false, first = {}, second = {}, options = {} } = {}) {
  let now = 0;
  const game = new Game({ map, powerUpShare: 0, fuseMs: 3000, startRange: 1, ...(movement && { movement }), ...options,
    now: () => now });
  game.configure({ botFillEnabled: bots, ...(ghosts && { ghostsEnabled: true }) });
  const a = connect(game, first), b = connect(game, second);
  a.send({ type: 'create_room', requestId: 1, displayName: 'A' });
  b.send({ type: 'join_room', requestId: 1, displayName: 'B', inviteCode: a.client.room.inviteCode });
  for (const member of [a, b]) member.send({ type: 'client_ready', ready: true });
  a.send({ type: 'start_match' });
  game.tick();
  const room = a.client.room;
  const A = a.client.player, B = b.client.player;
  // Keep B out of the way: players never block each other, but a living player stops sliding bombs.
  if (map.tiles[(map.height - 5) * map.width + map.width - 5] === '.') setPlayerTile(B, map.width - 5, map.height - 5);
  return { game, room, a, b, A, B,
    input(fields, member = a) {
      member.seq = (member.seq ?? 0) + 1;
      member.send({ type: 'input', seq: member.seq, move: 'none', placeBomb: false, ...fields });
    },
    tick(count = 1) { for (let i = 0; i < count; i++) { now += 50; game.tick(); } },
    advance(ms) { now += ms; } };
}

const shown = (member, player) => member.last().players.find(entry => entry.playerId === player.playerId);

function readSnapshot(frame, match) {
  const snapshot = snapshotReader.decodeBinarySnapshot(frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength), match);
  assert.ok(snapshot, 'the shared reader accepts the frame');
  return snapshot;
}

test('match_start.movement and the JSON position fields appear only in free movement matches', () => {
  const free = setup();
  assert.deepEqual(free.a.last('match_start').movement,
    { mode: 'free', unitsPerTile: 240, maxUnitsPerTick: 144, colliderRadius: 90, nudgeReach: 90, move2Fallback: true, hurtRadius: 12 });
  assert.deepEqual(free.game.settings.movement, free.a.last('match_start').movement);
  for (const player of free.a.last().players) {
    assert.equal(player.px, player.x * 240);
    assert.equal(player.py, player.y * 240);
    assert.equal(player.moving, false);
    assert.equal(player.pushing, false);
  }

  const tuned = setup({ movement: { mode: 'free', maxUnitsPerTick: 100, colliderRadius: 80, nudgeReach: 100, move2Fallback: false, hurtRadius: 0 } });
  assert.deepEqual(tuned.b.last('match_start').movement,
    { mode: 'free', unitsPerTile: 240, maxUnitsPerTick: 100, colliderRadius: 80, nudgeReach: 100, move2Fallback: false, hurtRadius: 0 });

  const grid = setup({ movement: null });
  assert.equal('movement' in grid.a.last('match_start'), false);
  assert.equal('movement' in grid.game.settings, false);
  for (const player of grid.a.last().players) {
    for (const key of ['px', 'py', 'moving', 'pushing']) assert.equal(key in player, false);
  }
  // Every player still has px and py on the server, derived from the tile on the grid.
  assert.ok(grid.room.players.every(player => player.px === player.x * 240 && player.py === player.y * 240));

  assert.throws(() => new Game({ movement: { mode: 'free', nudgeReach: 121 } }), RangeError);
  assert.throws(() => new Game({ movement: { mode: 'free', colliderRadius: 0 } }), RangeError);
  assert.throws(() => new Game({ movement: { mode: 'diagonal' } }), RangeError);
  assert.equal(new Game({ movement: { mode: 'grid' } }).settings.movement, undefined);
});

test('free movement needs a map at most 273 tiles wide and high, so binary positions fit in 16 bits', () => {
  const open = (width, height) => ({ width, height, tiles: '.'.repeat(width * height) });
  assert.equal(new Game({ map: open(273, 5), movement: FREE }).settings.movement.mode, 'free');
  assert.equal(new Game({ map: open(5, 273), movement: FREE }).settings.movement.mode, 'free');
  assert.throws(() => new Game({ map: open(274, 5), movement: FREE }), RangeError);
  assert.throws(() => new Game({ map: open(5, 274), movement: FREE }), RangeError);
  for (const map of [open(274, 5), open(5, 274)]) {
    // The grid still plays on a larger map, and the admin API cannot switch it to free movement.
    const game = new Game({ map });
    assert.equal(game.configure({ movement: FREE }), false);
    assert.equal('movement' in game.settings, false);
    assert.equal(game.configure({ movement: null }), true);
  }
  const fits = new Game({ map: open(273, 273) });
  assert.equal(fits.configure({ movement: FREE }), true);
  assert.equal(fits.settings.movement.mode, 'free');
});

test('the admin API switches the next match between grid and free movement', () => {
  const game = new Game({ powerUpShare: 0 });
  assert.equal(game.configure({ movement: { mode: 'free', maxUnitsPerTick: 300 } }), false);
  assert.equal(game.configure({ movement: 'free' }), false);
  assert.equal(game.configure({ movement: {} }), false);
  assert.equal(game.configure({ movement: { mode: 'free', maxUnitPerTick: 100 } }), false);
  assert.equal(game.configure({ movement: { mode: 'grid', bogus: 123 } }), false);
  assert.equal(game.configure({ movement: { mode: 'free', hurtRadius: 60 } }), true);
  assert.deepEqual(game.settings.movement,
    { mode: 'free', unitsPerTile: 240, maxUnitsPerTick: 144, colliderRadius: 90, nudgeReach: 90, move2Fallback: true, hurtRadius: 60 });
  assert.ok(Object.isFrozen(game.settings.movement));
  assert.equal(game.configure({ movement: { mode: 'grid' } }), true);
  assert.equal('movement' in game.settings, false);
  assert.equal(game.configure({ movement: { mode: 'free' } }), true);
  assert.equal(game.configure({ movement: null }), true);
  assert.equal('movement' in game.settings, false);
});

test('a held direction moves the player continuously and they stop between tiles', () => {
  const s = setup();
  setPlayerTile(s.A, 2, 2);
  s.input({ move: 'right' });
  s.tick();
  assert.deepEqual([s.A.px, s.A.py, s.A.x, s.A.facing, s.A.moving], [540, 480, 2, 'right', true]);
  s.tick();
  // Past half way the centre tile is the next one.
  assert.deepEqual([s.A.px, s.A.x], [600, 3]);
  assert.deepEqual(shown(s.a, s.A), { ...shown(s.a, s.A), px: 600, py: 480, x: 3, y: 2, moving: true, pushing: false });
  assert.equal(s.a.last().ackSeq, 1);
  s.input({ move: 'none' });
  s.tick(3);
  assert.deepEqual([s.A.px, s.A.py, s.A.facing, s.A.moving], [600, 480, 'right', false]);
  assert.equal(shown(s.b, s.A).moving, false);
});

test('walls and the map edge stop the collider, and only they count as pushing', () => {
  const s = setup({ map: MAP });
  setPlayerTile(s.A, 1, 1);
  s.input({ move: 'right' });
  s.tick(33);
  // The arena's row 1 is open up to the wall at x = 10; with colliderRadius 90 the flush stop is 10*240 - 210 = 2190.
  assert.deepEqual([s.A.px, s.A.moving, s.A.pushing], [2190, true, false]);
  s.tick();
  assert.deepEqual([s.A.px, s.A.moving, s.A.pushing], [2190, false, true]);
  assert.equal(shown(s.a, s.A).pushing, true);
  s.input({ move: 'up' });
  s.tick();
  // Moves 30 units up from y=240 to 210 flush against the wall at row 0, then pushes on the next tick.
  assert.deepEqual([s.A.py, s.A.facing, s.A.moving, s.A.pushing], [210, 'up', true, false]);
  s.tick();
  assert.deepEqual([s.A.py, s.A.facing, s.A.moving, s.A.pushing], [210, 'up', false, true]);

  const edge = setup();
  setPlayerTile(edge.A, 0, 20);
  // A placement counts as moving on its tick, like any other change of position.
  edge.tick();
  edge.input({ move: 'left' });
  edge.tick();
  assert.deepEqual([edge.A.px, edge.A.facing, edge.A.moving, edge.A.pushing], [0, 'left', false, true]);
});

test('ice, mud, quicksand, Speed and the slow curse set the speed from the centre tile at the start of the tick', () => {
  const s = setup();
  const units = (row, speed, curse = null) => {
    setPlayerTile(s.A, 2, row);
    Object.assign(s.A, { speed, curse });
    s.input({ move: 'right' });
    s.tick();
    const moved = s.A.px - 480;
    s.input({ move: 'none' });
    s.tick();
    return moved;
  };
  const slow = { type: 'slow', expiresAtMs: 60_000, transferCooldownUntilMs: 60_000 };
  assert.deepEqual([units(3, 0), units(3, 1), units(3, 2), units(3, 0, slow)], [60, 80, 120, 40]);
  assert.deepEqual([units(5, 0), units(5, 1), units(5, 2)], [80, 120, 144]);
  assert.deepEqual([units(8, 0), units(12, 0)], [48, 40]);

  // Moving left from plain floor onto ice: the speed changes on the tick after the centre tile does.
  Object.assign(s.A, { speed: 0, curse: null });
  setPlayerTile(s.A, 7, 5);
  s.input({ move: 'left' });
  const path = [];
  for (let i = 0; i < 4; i++) {
    s.tick();
    path.push([s.A.px, s.A.x]);
  }
  assert.deepEqual(path, [[1620, 7], [1560, 7], [1500, 6], [1420, 6]]);
});

test('a player walks off a bomb they overlap, can turn back, and is blocked once clear', () => {
  const s = setup();
  setPlayerTile(s.A, 2, 3);
  s.input({ placeBomb: true });
  s.tick();
  assert.ok(s.room.combat.bombs.has(3 * 30 + 2));
  s.input({ move: 'right' });
  s.tick();
  assert.equal(s.A.px, 540);
  s.input({ move: 'left' });
  s.tick();
  assert.equal(s.A.px, 480, 'still overlapping the bomb, so turning back is allowed');
  s.input({ move: 'right' });
  s.tick(4);
  assert.equal(s.A.px, 720);
  s.input({ move: 'left' });
  s.tick();
  // With colliderRadius 90, the bomb at col 2 (x = 480) stops a left move at 480 + 210 = 690.
  assert.deepEqual([s.A.px, s.A.facing, s.A.moving, s.A.pushing], [690, 'left', true, false]);
  s.tick();
  // A bomb blocks without counting as pushing.
  assert.deepEqual([s.A.px, s.A.facing, s.A.moving, s.A.pushing], [690, 'left', false, false]);
  s.A.bombPass = true;
  s.tick();
  assert.equal(s.A.px, 630, 'a living player with Bomb Pass enters the bomb tile');
  assert.equal(s.room.activity.get(s.A).uses.bombPass, 1);
});

test('Kick starts a resting bomb sliding and wins over move2; without Kick move2 slides past', () => {
  for (const kick of [true, false]) {
    const s = setup();
    setPlayerTile(s.B, 6, 3);
    assert.ok(s.room.combat.placeBomb(s.B, s.room.tick));
    setPlayerTile(s.B, 25, 25);
    setPlayerTile(s.A, 4, 3);
    s.A.kick = kick;
    s.input({ move: 'right', move2: 'up' });
    // Four ticks reach 1200; tick 5 moves 30 units flush against the bomb at 1230; tick 6 hits the bomb at start.
    s.tick(5);
    assert.equal(s.A.px, 1230);
    s.tick();
    const bomb = s.room.combat.bombs.get(3 * 30 + 6);
    if (kick) {
      assert.ok(bomb.slide, 'the bomb slides');
      assert.deepEqual([s.A.px, s.A.py, s.A.facing, s.A.moving, s.A.pushing], [1230, 720, 'right', false, false]);
      s.input({ move: 'none' });
      s.tick(2);
      assert.equal(s.room.combat.bombs.get(3 * 30 + 7), bomb);
      assert.equal(s.room.activity.get(s.A).uses.kick, 1);
    } else {
      assert.equal(bomb.slide, undefined);
      assert.deepEqual([s.A.px, s.A.py, s.A.facing, s.A.moving], [1230, 660, 'up', true]);
    }
  }
});

test('a blocked move falls back to move2 unless the match turns move2Fallback off', () => {
  for (const move2Fallback of [true, false]) {
    const s = setup({ movement: { mode: 'free', move2Fallback } });
    // Flush against the wall at column 6 (x = 1440 - 210 = 1230).
    Object.assign(s.A, { px: 1230, py: 2400 });
    syncTile(s.A);
    s.tick();
    s.input({ move: 'right', move2: 'down' });
    s.tick();
    assert.deepEqual([s.A.px, s.A.py, s.A.facing, s.A.moving, s.A.pushing],
      move2Fallback ? [1230, 2460, 'down', true, false] : [1230, 2400, 'right', false, true]);
  }
});

test('inputs take effect on their tick, in seq order, and ackSeq follows what was used', () => {
  const s = setup();
  setPlayerTile(s.A, 2, 3);
  s.input({ move: 'right', tick: s.room.tick + 3 });
  s.tick(2);
  assert.deepEqual([s.A.px, s.a.last().ackSeq], [480, 0]);
  s.tick();
  assert.deepEqual([s.A.px, s.a.last().ackSeq], [540, 1]);

  // The worked example in protocol-v0.md: a later input without tick pulls the earlier one forward.
  let next = s.room.tick + 1;
  s.input({ move: 'up', tick: next + 9 });
  s.input({ move: 'none' });
  s.tick();
  assert.deepEqual([s.A.px, s.A.py, s.A.moving, s.a.last().ackSeq, s.a.client.inputQueue.size], [540, 720, false, 3, 0]);
  s.tick(10);
  assert.deepEqual([s.A.px, s.A.py], [540, 720]);

  // A tick that has passed counts as the next one.
  s.input({ move: 'right', tick: 0 });
  s.tick();
  assert.deepEqual([s.A.px, s.a.last().ackSeq], [600, 4]);

  // More than 10 ticks ahead counts as 10 ticks ahead.
  next = s.room.tick + 1;
  s.input({ move: 'none', tick: next + 1000 });
  s.tick(10);
  assert.deepEqual([s.A.px, s.a.last().ackSeq, s.room.tick], [1200, 4, next + 9]);
  s.tick();
  assert.deepEqual([s.A.px, s.A.moving, s.a.last().ackSeq], [1200, false, 5]);

  // A bomb press pulled forward is not lost.
  s.input({ placeBomb: true, tick: s.room.tick + 5 });
  s.input({});
  s.tick();
  assert.ok(s.room.combat.bombs.has(3 * 30 + 5));
  assert.equal(s.a.last().ackSeq, 7);
});

test('the hold timeout and the start countdown apply when an input arrives', () => {
  const s = setup({ first: { startCountdown: true }, second: { startCountdown: true } });
  setPlayerTile(s.A, 2, 3);
  assert.ok(s.room.startCountdownEndsAt > 0);
  s.advance(3000);
  s.input({ move: 'right', placeBomb: true, tick: 1 });
  s.advance(1000);
  s.tick();
  assert.equal(s.room.tick, 1);
  assert.equal(s.A.px, 540, 'the held direction moves the player from the first tick');
  assert.equal(s.room.combat.bombs.size, 0, 'a bomb pressed before GO is dropped');
  // No newer input for two seconds clears both held directions.
  s.tick(18);
  assert.equal(s.A.px, 540 + 18 * 60);
  s.tick();
  assert.deepEqual([s.A.moving, s.a.client.move, s.a.client.move2], [false, 'none', 'none']);
});

test('ghosts land on a tile centre, move at 4/5 speed and kick without the power-up', () => {
  const options = { ghostControls: true, ghostDeadline: true };
  const s = setup({ ghosts: true, first: options, second: options });
  setPlayerTile(s.A, 2, 3);
  s.input({ move: 'right' });
  s.tick(2);
  s.input({ move: 'none' });
  assert.deepEqual([s.A.px, s.A.x], [600, 3]);
  s.A.hp = 0;
  s.tick();
  assert.equal(s.A.ghostMode, 'choosing');
  s.a.send({ type: 'knockout_choice', choice: 'ghost' });
  assert.equal(s.A.ghostMode, 'ghost');
  assert.deepEqual([s.A.px, s.A.py, s.A.x, s.A.y], [720, 720, 3, 3], 'lands on the centre of its centre tile');

  setPlayerTile(s.B, 6, 3);
  assert.ok(s.room.combat.placeBomb(s.B, s.room.tick));
  setPlayerTile(s.B, 25, 25);
  s.input({ move: 'right' });
  s.tick();
  assert.deepEqual([s.A.px, s.A.moving], [768, true]);
  s.tick(10);
  assert.equal(s.A.px, 1230);
  s.tick();
  assert.ok(s.room.combat.bombs.get(3 * 30 + 6).slide, 'a ghost kicks without Kick');
  assert.equal(s.A.px, 1230);
});

test('a spectator returning beside a player is moving on that tick and still the next', () => {
  const options = { ghostControls: true, ghostDeadline: true };
  const s = setup({ ghosts: true, first: options, second: options });
  setPlayerTile(s.A, 3, 3);
  setPlayerTile(s.B, 10, 9);
  s.A.hp = 0;
  s.tick();
  s.a.send({ type: 'knockout_choice', choice: 'spectate' });
  s.tick();
  assert.deepEqual([s.A.ghostMode, s.A.px, s.A.py, s.A.moving], ['spectating', 720, 720, false]);
  s.a.send({ type: 'knockout_choice', choice: 'ghost', targetPlayerId: s.B.playerId });
  s.tick();
  // The return lands on the free tile above B.
  assert.deepEqual([s.A.ghostMode, s.A.px, s.A.py, s.A.moving, s.A.pushing], ['ghost', 2400, 1920, true, false]);
  assert.deepEqual(shown(s.a, s.A), { ...shown(s.a, s.A), px: 2400, py: 1920, moving: true, pushing: false });
  s.tick();
  assert.equal(s.A.moving, false, 'standing still on the next tick');

  // Become a ghost between ticks: the landing shows as moving in the next snapshot.
  const c = setup({ ghosts: true, first: options, second: options });
  setPlayerTile(c.A, 2, 3);
  c.input({ move: 'right' });
  c.tick(2);
  c.input({ move: 'none' });
  c.A.hp = 0;
  c.tick();
  assert.deepEqual([c.A.px, c.A.moving], [600, false]);
  c.a.send({ type: 'knockout_choice', choice: 'ghost' });
  c.tick();
  assert.deepEqual([c.A.px, c.A.moving, shown(c.a, c.A).moving], [720, true, true]);
});

test('a survivor can retreat on either axis at a newly collapsed corner', () => {
  const map = { width: 15, height: 15, tiles: '.'.repeat(225) };
  for (const [move, px, py] of [['left', 2880, 2940], ['up', 2940, 2880], ['right', 2940, 2940], ['down', 2940, 2940]]) {
    const { room, A, B, input, tick } = setup({ map });
    Object.assign(A, { px: 2940, py: 2940 });
    syncTile(A);
    room.combat.collapse(2, room.tick, [A, B], () => assert.fail('both centre tiles survive'));
    input({ move });
    tick();
    assert.deepEqual([A.px, A.py], [px, py], move);
  }
});

test('a ghost pushing into the edge is moving, not pushing, when collapse moves it to floor', () => {
  const options = { ghostControls: true, ghostDeadline: true };
  const s = setup({ ghosts: true, first: options, second: options,
    options: { collapseStartMs: 5_000, collapseIntervalMs: 5_000, matchDurationMs: 300_000 } });
  setPlayerTile(s.A, 0, 10);
  s.A.hp = 0;
  s.tick();
  s.a.send({ type: 'knockout_choice', choice: 'ghost' });
  // The first wave sinks the outer ring of the open map at 5 s (tick 100).
  while (s.room.tick < 99) {
    if (s.room.tick % 20 === 0) s.input({ move: 'left' });
    s.tick();
  }
  assert.deepEqual([s.A.px, s.A.moving, s.A.pushing], [0, false, true]);
  s.tick();
  assert.equal(s.room.combat.tiles[10 * 30], '~');
  assert.deepEqual([s.A.ghostMode, s.A.px, s.A.py, s.A.moving, s.A.pushing], ['ghost', 240, 2400, true, false]);
  assert.deepEqual(shown(s.a, s.A), { ...shown(s.a, s.A), px: 240, moving: true, pushing: false });
});

test('a curse passes within one tile centre to centre, measured on px and py', () => {
  const s = setup({ first: { curseSnapshots: true }, second: { curseSnapshots: true } });
  setPlayerTile(s.A, 5, 20);
  s.A.curse = { type: 'slow', expiresAtMs: 60_000, transferCooldownUntilMs: 0 };
  // Diagonally off: dx = 240, dy = 60. On the grid these centre tiles are next to each other.
  Object.assign(s.B, { px: 1440, py: 4860 });
  syncTile(s.B);
  assert.deepEqual([s.B.x, s.B.y], [6, 20]);
  s.tick();
  assert.equal(s.B.curse, null);
  Object.assign(s.B, { px: 1370, py: 4800 });
  syncTile(s.B);
  s.tick();
  assert.equal(s.B.curse?.type, 'slow');
  assert.equal(s.A.curse, null);
});

test('a healing tile heals on the tick the centre tile changes onto it', () => {
  const s = setup();
  setPlayerTile(s.A, 3, 15);
  s.A.hp = 2;
  s.input({ move: 'right' });
  s.tick();
  assert.deepEqual([s.A.px, s.A.hp], [780, 2]);
  s.tick();
  assert.deepEqual([s.A.px, s.A.x, s.A.hp], [840, 4, 3]);
  assert.ok(s.room.healReadyAtMs.has(15 * 30 + 4));
});

test('a bot-filled free match: bots move tile to tile on lanes and nobody overlaps a wall', () => {
  const s = setup({ map: getMap('island'), bots: true, ghosts: true,
    options: { collapseStartMs: 5_000, collapseIntervalMs: 5_000, matchDurationMs: 45_000 } });
  const { room } = s;
  const { width, height } = getMap('island');
  const spawns = new Map(room.bots.map(bot => [bot, [bot.px, bot.py]]));
  let stoppedBetweenTiles = 0, botSamples = 0;
  for (let i = 0; i < 400 && room.phase === 'playing'; i++) {
    s.tick();
    for (const player of room.players) {
      if (player.hp === 0 && player.ghostMode !== 'ghost') continue;
      const { px, py } = player;
      assert.ok(px % 240 === 0 || py % 240 === 0, `player ${player.playerId} is on a lane`);
      assert.ok(px >= 0 && py >= 0 && px <= (width - 1) * 240 && py <= (height - 1) * 240);
      assert.deepEqual([player.x, player.y], [Math.floor((px + 120) / 240), Math.floor((py + 120) / 240)]);
      for (const { x, y } of colliderTiles(px, py)) {
        assert.ok(!['#', '+'].includes(room.combat.tiles[y * width + x]), `player ${player.playerId} overlaps a wall`);
      }
      if (player.hp > 0) assert.notEqual(room.combat.tiles[player.y * width + player.x], '~');
      if (room.botControllers.has(player)) {
        botSamples++;
        // Pot in the pot and Mushy on a head stop wherever they are (#430).
        if (!player.moving && (px % 240 || py % 240) && !isFrozen(player)) stoppedBetweenTiles++;
      }
    }
  }
  const moved = room.bots.filter(bot => bot.px !== spawns.get(bot)[0] || bot.py !== spawns.get(bot)[1]).length;
  assert.ok(moved >= room.bots.length * 0.8, `${moved} of ${room.bots.length} bots moved`);
  assert.ok(room.combat.nextBombId > 20, 'bots place bombs');
  // A bot only stops between two centres for the tick a hole opens in front of it.
  assert.ok(stoppedBetweenTiles <= botSamples / 1000, `${stoppedBetweenTiles} of ${botSamples} bot samples stopped off-centre`);
  // JSON snapshots show the same positions.
  for (const player of s.a.last().players) {
    const actual = room.players.find(entry => entry.playerId === player.playerId);
    assert.deepEqual([player.px, player.py], [actual.px, actual.py]);
  }
});

test('binary version 8 and version 9 frames carry positions in units', () => {
  const s = setup({ first: V8, second: { ...V8, aoiSnapshots: true } });
  setPlayerTile(s.A, 2, 3);
  // Version 9 sends B what is near B.
  setPlayerTile(s.B, 5, 6);
  s.input({ move: 'right' });
  s.tick(2);
  const v8 = s.a.last();
  assert.equal(v8[0], 8);
  const fromV8 = readSnapshot(v8, s.a.last('match_start')).players.find(player => player.playerId === s.A.playerId);
  assert.deepEqual([fromV8.px, fromV8.py, fromV8.x, fromV8.y, fromV8.moving, fromV8.pushing, fromV8.facing],
    [600, 720, 3, 3, true, false, 'right']);

  const v9 = s.b.last();
  assert.equal(v9[0], 9);
  assert.equal(v9[13] & 4, 4, 'the freeMove flag');
  const fromV9 = readSnapshot(v9, s.b.last('match_start')).players.find(player => player.playerId === s.A.playerId);
  assert.deepEqual([fromV9.px, fromV9.py, fromV9.x, fromV9.moving], [600, 720, 3, true]);

  // Without freeMove=1, or in a grid match, the client gets version 7 with the centre tile.
  const plain = setup({ first: V7 });
  assert.equal(plain.a.last()[0], 7);
  const grid = setup({ movement: null, first: V8 });
  assert.equal(grid.a.last()[0], 7);
});

test('a resumed seat keeps its position and gets match_start.movement again', () => {
  const s = setup({ first: V8 });
  setPlayerTile(s.A, 2, 3);
  s.input({ move: 'right' });
  s.tick(2);
  const { resumeToken, movement } = s.a.last('match_start');
  s.game.disconnect(s.a.client);
  s.tick();
  assert.deepEqual([s.A.px, s.A.moving], [600, false], 'a dropped connection stops the player where they are');

  const resumed = connect(s.game, V8);
  resumed.send({ type: 'resume_match', token: resumeToken });
  const start = resumed.last('match_start');
  assert.deepEqual(start.movement, movement);
  const player = readSnapshot(resumed.last(), start).players.find(entry => entry.playerId === s.A.playerId);
  assert.deepEqual([player.px, player.py], [600, 720]);
  // The new connection starts its own sequence numbers and input queue.
  resumed.send({ type: 'input', seq: 1, move: 'down', placeBomb: false });
  // True 2D free movement: turning down while between columns goes straight down through the four-tile intersection.
  resumed.send({ type: 'input', seq: 1, move: 'down', placeBomb: false });
  const path = [];
  for (let i = 0; i < 3; i++) {
    s.tick();
    path.push([s.A.px, s.A.py]);
  }
  assert.deepEqual(path, [[600, 780], [600, 840], [600, 900]]);
});

test('merged free-movement combat wires hurtRadius and stops sliding bombs on both collider tiles', () => {
  const s = setup({ movement: { mode: 'free', hurtRadius: 60 } });
  assert.equal(s.room.combat.hurtRadius, 60);
  // B straddles columns 5 and 6 on row 3 (px = 1300 -> centre col 5, collider cols 5 and 6).
  Object.assign(s.B, { px: 1300, py: 720 });
  syncTile(s.B);
  assert.deepEqual([s.B.x, s.B.y], [5, 3]);
  // Place a bomb at (9, 3) and kick it left; it must stop at (7, 3) before B's overlapped column 6.
  setPlayerTile(s.A, 10, 3);
  s.A.kick = true;
  assert.equal(s.room.combat.placeBomb({ ...s.A, x: 9, y: 3, px: 9 * 240, py: 3 * 240 }, s.room.tick), true);
  s.input({ move: 'left' });
  s.tick(10);
  const bombs = [...s.room.combat.bombs.values()];
  assert.equal(bombs.length, 1);
  assert.deepEqual([bombs[0].x, bombs[0].y, Boolean(bombs[0].slide)], [7, 3, false]);
});
