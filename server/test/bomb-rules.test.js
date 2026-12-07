import test from 'node:test';
import assert from 'node:assert/strict';
import { Combat, MAX_HEARTS } from '../src/combat.js';
import { Game, MAP } from '../src/game.js';

const TICK_MS = 50;
const FUSE_MS = 3000;
// These checks were written for the #101 rules: a 3-second fuse (#145 made it 2.5 s) and a blast of one tile.
const RULES_101 = { fuseMs: FUSE_MS, defaultRange: 1 };
const EXPLOSION_MS = 650;
const INVULN_MS = 1000;

function makeMap(rows) {
  const height = rows.length;
  const width = rows[0].length;
  for (const row of rows) assert.equal(row.length, width);
  return { width, height, tiles: rows.join('') };
}

function makePlayer(playerId, squadId, x, y, extra = {}) {
  return {
    playerId,
    squadId,
    x,
    y,
    facing: 'down',
    hp: MAX_HEARTS,
    invulnerableUntilMs: 0,
    ...extra
  };
}

function sortCells(cells) {
  return [...cells].sort((a, b) => (a.y - b.y) || (a.x - b.x));
}

function setupMatch({ playerCount = 2, movementSpeed = 20 } = {}) {
  let now = 0;
  const game = new Game({ movementSpeed, now: () => now, powerUpShare: 0, fuseMs: FUSE_MS, startRange: 1 });
  const clients = [];
  for (let i = 0; i < playerCount; i++) {
    const messages = [];
    const client = game.connect((type, data) => messages.push({ type, ...structuredClone(data) }));
    clients.push({ client, messages, seq: 0 });
  }
  game.handle(clients[0].client, { type: 'create_room', requestId: 1, displayName: 'P1' });
  const inviteCode = clients[0].client.room.inviteCode;
  for (let i = 1; i < clients.length; i++) {
    game.handle(clients[i].client, { type: 'join_room', requestId: 1, inviteCode, displayName: `P${i + 1}` });
  }
  game.tick();
  for (const { client } of clients) {
    game.handle(client, { type: 'client_ready', ready: true });
  }
  game.tick();
  game.handle(clients[0].client, { type: 'start_match' });
  game.tick();

  const room = clients[0].client.room;
  // Keep the participants but isolate these rule checks from autonomous input.
  room.botControllers.clear();
  for (const bot of room.bots) {
    bot.x = 98;
    bot.y = 98;
  }

  return {
    game,
    room,
    clients,
    advance(ms) {
      now += ms;
    },
    tick(count = 1) {
      for (let i = 0; i < count; i++) {
        now += TICK_MS;
        game.tick();
      }
    },
    input(entry, move, placeBomb = false) {
      entry.seq += 1;
      game.handle(entry.client, { type: 'input', seq: entry.seq, move, placeBomb });
      return entry.seq;
    },
    latest(entry = clients[0]) {
      return entry.messages.at(-1);
    },
    playerInSnapshot(playerId, snapshot = clients[0].messages.at(-1)) {
      return snapshot.players.find(p => p.playerId === playerId);
    }
  };
}

// ---------------------------------------------------------------------------
// Arena and initial combat state
// ---------------------------------------------------------------------------

test('arena is 100x100 with solid walls, breakable walls, two-tile passages and valid spawns', () => {
  assert.equal(MAP.width, 100);
  assert.equal(MAP.height, 100);
  assert.equal(MAP.tiles.length, 100 * 100);
  assert.match(MAP.tiles, /^[.#+]+$/);
  assert.ok(MAP.tiles.includes('#'));
  assert.ok(MAP.tiles.includes('+'));
  assert.ok(MAP.tiles.includes('.'));

  // Outer perimeter is solid wall.
  for (let x = 0; x < MAP.width; x++) {
    assert.equal(MAP.tiles[x], '#');
    assert.equal(MAP.tiles[(MAP.height - 1) * MAP.width + x], '#');
  }
  for (let y = 0; y < MAP.height; y++) {
    assert.equal(MAP.tiles[y * MAP.width], '#');
    assert.equal(MAP.tiles[y * MAP.width + (MAP.width - 1)], '#');
  }

  // Passages through both horizontal and vertical internal solid-wall barriers are two adjacent floor tiles wide.
  const tileAt = (x, y) => MAP.tiles[y * MAP.width + x];
  const checkBarriers = (outerLimit, innerLimit, getTile) => {
    let barrierCount = 0;
    for (let outer = 1; outer < outerLimit - 1; outer++) {
      let hasSolidRun = false;
      for (let inner = 1; inner < innerLimit - 2; inner++) {
        if (getTile(outer, inner) === '#' && getTile(outer, inner + 1) === '#') {
          hasSolidRun = true;
          break;
        }
      }
      if (!hasSolidRun) continue;
      barrierCount += 1;
      const openings = [];
      let inner = 1;
      while (inner < innerLimit - 1) {
        if (getTile(outer, inner) === '#') {
          inner += 1;
          continue;
        }
        const tiles = [];
        while (inner < innerLimit - 1 && getTile(outer, inner) !== '#') {
          tiles.push(getTile(outer, inner));
          inner += 1;
        }
        openings.push(tiles);
      }
      assert.ok(openings.length > 0, `barrier at ${outer} must have at least one passage`);
      for (const opening of openings) {
        assert.deepEqual(opening, ['.', '.'], `passage at barrier ${outer} must be two adjacent floor tiles`);
      }
    }
    return barrierCount;
  };
  assert.ok(checkBarriers(MAP.height, MAP.width, (y, x) => tileAt(x, y)) > 0, 'arena must have horizontal barriers');
  assert.ok(checkBarriers(MAP.width, MAP.height, (x, y) => tileAt(x, y)) > 0, 'arena must have vertical barriers');

  // Initial snapshot exposes all combat fields from tick 0.
  const s = setupMatch();
  const snap = s.latest();
  assert.equal(snap.tick, 0);
  assert.equal(snap.elapsedMs, 0);
  assert.deepEqual(snap.bombs, []);
  assert.deepEqual(snap.explosions, []);
  assert.deepEqual(snap.tileChanges, []);
  for (const player of snap.players) {
    assert.equal(player.hp, 3);
    assert.equal(player.invulnerableUntilMs, 0);
    assert.equal(Object.hasOwn(player, 'knockout'), false);
  }

  // Every initial spawn (before setupMatch parks bots) is a floor tile with >= 2 adjacent floor tiles.
  const fresh = new Game({ now: () => 0, powerUpShare: 0, fuseMs: FUSE_MS, startRange: 1 });
  const msgs = [];
  const host = fresh.connect((type, data) => msgs.push({ type, ...structuredClone(data) }));
  fresh.handle(host, { type: 'create_room', requestId: 1, displayName: 'Host' });
  fresh.tick();
  fresh.handle(host, { type: 'client_ready', ready: true });
  fresh.tick();
  fresh.handle(host, { type: 'start_match' });
  fresh.tick();
  const initialSnap = msgs.at(-1);
  for (const { x, y } of initialSnap.players) {
    const idx = y * MAP.width + x;
    assert.equal(MAP.tiles[idx], '.');
    const adj = [idx - 1, idx + 1, idx - MAP.width, idx + MAP.width];
    assert.ok(adj.filter(n => MAP.tiles[n] === '.').length >= 2);
  }
});

// ---------------------------------------------------------------------------
// Placement rules: movement order, single-use request, limits, tie-breaking
// ---------------------------------------------------------------------------

test('bomb is placed on the destination tile after movement on the same tick', () => {
  const s = setupMatch({ movementSpeed: 20 });
  const p1 = s.clients[0];
  Object.assign(p1.client.player, { x: 4, y: 4 });

  s.input(p1, 'right', true);
  s.tick();

  const snap = s.latest();
  assert.equal(p1.client.player.x, 5);
  assert.equal(p1.client.player.y, 4);
  assert.equal(snap.bombs.length, 1);
  assert.equal(snap.bombs[0].x, 5);
  assert.equal(snap.bombs[0].y, 4);
  assert.equal(snap.bombs[0].fuseDurationMs, FUSE_MS);
  assert.equal(snap.bombs[0].fuseRemainingMs, FUSE_MS);
});

test('each player is limited to one active bomb and a failed placement request is consumed', () => {
  const s = setupMatch({ movementSpeed: 20 });
  const p1 = s.clients[0];
  Object.assign(p1.client.player, { x: 2, y: 2 });

  // Place first bomb at tick 1 -> detonates at tick 61.
  s.input(p1, 'none', true);
  s.tick();
  assert.equal(s.latest().bombs.length, 1);
  const firstBombId = s.latest().bombs[0].bombId;

  // Move away and try placing a second bomb while the first is active.
  s.input(p1, 'right', true);
  s.tick();
  assert.equal(p1.client.player.x, 3);
  assert.equal(s.latest().bombs.length, 1);
  assert.equal(s.latest().bombs[0].bombId, firstBombId);

  // Move to a safe tile before detonation and advance to tick 60.
  s.input(p1, 'right', false);
  s.tick(); // tick 3 -> x=4
  s.input(p1, 'none', false);
  s.tick(57); // tick 60
  assert.equal(s.latest().tick, 60);
  assert.equal(s.latest().bombs.length, 1);

  // At tick 61 (detonation tick), placement runs before detonation, so this request fails and is consumed.
  s.input(p1, 'none', true);
  s.tick(); // tick 61
  assert.equal(s.latest().tick, 61);
  assert.equal(s.latest().bombs.length, 0);
  assert.equal(s.latest().explosions.length, 1);

  // At tick 62 without a new request, no bomb appears (failed tick 61 request was not buffered).
  s.tick(); // tick 62
  assert.equal(s.latest().bombs.length, 0);

  // A fresh request at tick 63 succeeds and receives a higher bombId.
  s.input(p1, 'none', true);
  s.tick(); // tick 63
  assert.equal(s.latest().bombs.length, 1);
  assert.ok(s.latest().bombs[0].bombId > firstBombId);
});

test('same-tile placement conflict awards the bomb to the lowest eligible playerId with increasing bombIds', () => {
  const s = setupMatch({ playerCount: 3, movementSpeed: 20 });
  const [c1, c2, c3] = s.clients;
  // Set explicit non-ascending playerIds relative to connection order to ensure sorting by playerId.
  c1.client.player.playerId = 30;
  c2.client.player.playerId = 10;
  c3.client.player.playerId = 20;

  // First, all three stand on (4, 4) and request a bomb on the same tick.
  Object.assign(c1.client.player, { x: 4, y: 4 });
  Object.assign(c2.client.player, { x: 4, y: 4 });
  Object.assign(c3.client.player, { x: 4, y: 4 });
  s.input(c1, 'none', true);
  s.input(c2, 'none', true);
  s.input(c3, 'none', true);
  s.tick(); // tick 1

  assert.equal(s.latest().bombs.length, 1);
  const bomb1 = s.latest().bombs[0];
  assert.equal(bomb1.bombId, 1);

  // Move all three to (6, 4). c2 (id 10) already has an active bomb so it is ineligible;
  // c3 (id 20) must beat c1 (id 30).
  Object.assign(c1.client.player, { x: 6, y: 4 });
  Object.assign(c2.client.player, { x: 6, y: 4 });
  Object.assign(c3.client.player, { x: 6, y: 4 });
  s.input(c1, 'none', true);
  s.input(c2, 'none', true);
  s.input(c3, 'none', true);
  s.tick(); // tick 2

  assert.equal(s.latest().bombs.length, 2);
  const bomb2 = s.latest().bombs.find(b => b.x === 6 && b.y === 4);
  assert.ok(bomb2.bombId > bomb1.bombId);

  // Verify ownership by letting c1 (id 30) place a bomb on (8, 4) — it should still have its slot free,
  // while c3 (id 20) should NOT be able to place another bomb on (8, 6).
  Object.assign(c1.client.player, { x: 8, y: 4 });
  Object.assign(c3.client.player, { x: 8, y: 6 });
  s.input(c1, 'none', true);
  s.input(c3, 'none', true);
  s.tick(); // tick 3

  assert.equal(s.latest().bombs.length, 3);
  assert.ok(s.latest().bombs.some(b => b.x === 8 && b.y === 4));
  assert.ok(!s.latest().bombs.some(b => b.x === 8 && b.y === 6));
  const ids = s.latest().bombs.map(b => b.bombId);
  assert.deepEqual(ids, [1, 2, 3]);
});

test('different-tile placements on the same tick assign bombIds in ascending playerId order', () => {
  const s = setupMatch({ playerCount: 2, movementSpeed: 20 });
  const [c1, c2] = s.clients;
  // Reverse playerId relative to join order.
  c1.client.player.playerId = 50;
  c2.client.player.playerId = 12;
  Object.assign(c1.client.player, { x: 2, y: 2 });
  Object.assign(c2.client.player, { x: 6, y: 6 });

  s.input(c1, 'none', true);
  s.input(c2, 'none', true);
  s.tick();

  const bombs = s.latest().bombs;
  assert.equal(bombs.length, 2);
  const bLow = bombs.find(b => b.x === 6 && b.y === 6);
  const bHigh = bombs.find(b => b.x === 2 && b.y === 2);
  assert.ok(bLow.bombId < bHigh.bombId);
});

// ---------------------------------------------------------------------------
// Bomb collision: exit, blocked entry/re-entry, facing & cooldown
// ---------------------------------------------------------------------------

test('bumping into an active bomb updates facing and consumes movement cooldown like a wall', () => {
  // Default movement speed is 5 tiles/sec -> 4 ticks per move.
  const s = setupMatch({ playerCount: 2, movementSpeed: 5 });
  const [placer, mover] = s.clients;
  Object.assign(placer.client.player, { x: 5, y: 5 });
  Object.assign(mover.client.player, { x: 4, y: 5, facing: 'down' });

  // Place bomb at (5, 5) on tick 1.
  s.input(placer, 'none', true);
  s.tick();
  assert.equal(s.latest().bombs.length, 1);

  // Tick 2: mover tries to step right into the bomb tile (5, 5).
  s.input(mover, 'right', false);
  s.tick();
  assert.equal(mover.client.player.x, 4);
  assert.equal(mover.client.player.y, 5);
  assert.equal(mover.client.player.facing, 'right');

  // Tick 3: mover switches to open downward tile (4, 6); cooldown must still block for ticks 3, 4, 5.
  s.input(mover, 'down', false);
  s.tick(); // tick 3
  assert.equal(mover.client.player.y, 5);
  assert.equal(mover.client.player.facing, 'down');
  s.tick(); // tick 4
  assert.equal(mover.client.player.y, 5);
  s.tick(); // tick 5
  assert.equal(mover.client.player.y, 5);
  s.tick(); // tick 6 -> cooldown elapsed, moves down
  assert.equal(mover.client.player.y, 6);
});

// ---------------------------------------------------------------------------
// Fuse timing, explosion display duration, blast shape, and walls
// ---------------------------------------------------------------------------

test('bomb fuse counts down 3000 ms (60 ticks) and explosion displays for 650 ms (13 ticks)', () => {
  const map = makeMap([
    '.....',
    '.....',
    '.....',
    '.....',
    '.....'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const p = makePlayer(1, 1, 2, 2);

  // Place at tick 10.
  combat.placeBomb(p, 10);
  assert.deepEqual(combat.advance(10, [p]), []);

  let snap = combat.snapshot(10);
  assert.equal(snap.bombs.length, 1);
  assert.equal(snap.bombs[0].fuseDurationMs, FUSE_MS);
  assert.equal(snap.bombs[0].fuseRemainingMs, FUSE_MS);
  assert.equal(snap.explosions.length, 0);
  const bombId = snap.bombs[0].bombId;

  // Tick 11 -> 2950 ms.
  assert.deepEqual(combat.advance(11, [p]), []);
  assert.equal(combat.snapshot(11).bombs[0].fuseRemainingMs, FUSE_MS - TICK_MS);

  // Advance to tick 69 (T + 59) -> final bomb tick with 50 ms remaining.
  for (let t = 12; t <= 69; t++) {
    assert.deepEqual(combat.advance(t, [p]), []);
  }
  snap = combat.snapshot(69);
  assert.equal(snap.bombs.length, 1);
  assert.equal(snap.bombs[0].fuseRemainingMs, TICK_MS);
  assert.equal(snap.explosions.length, 0);

  // Tick 70 (T + 60 = D) -> detonates, explosion starts at 650 ms with explosionId === bombId.
  assert.deepEqual(combat.advance(70, [p]), []);
  snap = combat.snapshot(70);
  assert.equal(snap.bombs.length, 0);
  assert.equal(snap.explosions.length, 1);
  assert.equal(snap.explosions[0].explosionId, bombId);
  assert.equal(snap.explosions[0].x, 2);
  assert.equal(snap.explosions[0].y, 2);
  assert.equal(snap.explosions[0].durationMs, EXPLOSION_MS);
  assert.equal(snap.explosions[0].remainingMs, EXPLOSION_MS);

  // Tick 71 (D + 1) -> 600 ms.
  combat.advance(71, [p]);
  assert.equal(combat.snapshot(71).explosions[0].remainingMs, EXPLOSION_MS - TICK_MS);

  // Tick 82 (D + 12) -> final explosion tick with 50 ms remaining.
  for (let t = 72; t <= 82; t++) combat.advance(t, [p]);
  snap = combat.snapshot(82);
  assert.equal(snap.explosions.length, 1);
  assert.equal(snap.explosions[0].remainingMs, TICK_MS);

  // Tick 83 (D + 13) -> explosion absent.
  combat.advance(83, [p]);
  assert.equal(combat.snapshot(83).explosions.length, 0);
});

test('blast covers five tiles unobstructed, clips at map bounds, stops before solid walls and includes breakable walls', () => {
  // Test 1: Unobstructed 5-tile cross.
  {
    const map = makeMap([
      '.....',
      '.....',
      '.....',
      '.....',
      '.....'
    ]);
    const combat = new Combat(map, TICK_MS, RULES_101);
    const p = makePlayer(1, 1, 2, 2);
    combat.placeBomb(p, 1);
    combat.advance(1, [p]);
    const expected = sortCells([
      { x: 2, y: 2 },
      { x: 2, y: 1 },
      { x: 2, y: 3 },
      { x: 1, y: 2 },
      { x: 3, y: 2 }
    ]);
    assert.deepEqual(sortCells(combat.snapshot(1).bombs[0].blastCells), expected);
    for (let t = 2; t <= 61; t++) combat.advance(t, [p]);
    assert.deepEqual(sortCells(combat.snapshot(61).explosions[0].cells), expected);
  }

  // Test 2: Map corner (0, 0) clips cleanly to in-bounds cells.
  {
    const map = makeMap([
      '...',
      '...',
      '...'
    ]);
    const combat = new Combat(map, TICK_MS, RULES_101);
    const p = makePlayer(1, 1, 0, 0);
    combat.placeBomb(p, 1);
    combat.advance(1, [p]);
    const expected = sortCells([
      { x: 0, y: 0 },
      { x: 1, y: 0 },
      { x: 0, y: 1 }
    ]);
    assert.deepEqual(sortCells(combat.snapshot(1).bombs[0].blastCells), expected);
    for (let t = 2; t <= 61; t++) combat.advance(t, [p]);
    assert.deepEqual(sortCells(combat.snapshot(61).explosions[0].cells), expected);
  }

  // Test 3: Solid walls excluded, breakable walls included and converted to floor in tileChanges.
  {
    const map = makeMap([
      '..#..',
      '.....',
      '#.+.+',
      '.....',
      '.....'
    ]);
    // Bomb at (2, 1): up=(2,0) is '#', down=(2,2) is '+', left=(1,1) is '.', right=(3,1) is '.'.
    const combat = new Combat(map, TICK_MS, RULES_101);
    const p = makePlayer(1, 1, 2, 1);
    combat.placeBomb(p, 1);
    combat.advance(1, [p]);

    const expected = sortCells([
      { x: 2, y: 1 },
      { x: 1, y: 1 },
      { x: 3, y: 1 },
      { x: 2, y: 2 } // breakable wall included; solid wall (2,0) excluded
    ]);
    assert.deepEqual(sortCells(combat.snapshot(1).bombs[0].blastCells), expected);
    assert.equal(combat.isOpenFloor(2, 2), false);

    let tileChanges = [];
    for (let t = 2; t <= 61; t++) {
      tileChanges = combat.advance(t, [p]);
    }
    assert.deepEqual(sortCells(combat.snapshot(61).explosions[0].cells), expected);
    assert.deepEqual(tileChanges, [{ x: 2, y: 2, tile: '.' }]);
    assert.equal(combat.isOpenFloor(2, 2), true);
    assert.equal(combat.isOpenFloor(2, 0), false);
    assert.deepEqual(combat.advance(62, [p]), []);
  }
});

// ---------------------------------------------------------------------------
// Chain explosions & edge cases
// ---------------------------------------------------------------------------

test('chain reactions detonate all reached bombs in the same tick, once each, without triggering diagonals', () => {
  const map = makeMap([
    '.......',
    '.......',
    '.......',
    '.......',
    '.......'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const p1 = makePlayer(1, 1, 1, 2);
  const p2 = makePlayer(2, 2, 2, 2);
  const p3 = makePlayer(3, 3, 3, 2);
  const p4 = makePlayer(4, 4, 2, 3); // adjacent to p2 -> also in chain (creates cycle with p2)
  const pDiag = makePlayer(5, 5, 0, 1); // diagonal to p1 (1,2) -> must NOT detonate
  const players = [p1, p2, p3, p4, pDiag];

  // Stagger placement ticks so only p1's fuse expires at tick 61.
  combat.placeBomb(p1, 1);
  combat.advance(1, players);
  combat.placeBomb(p2, 10);
  combat.placeBomb(p3, 20);
  combat.placeBomb(p4, 25);
  combat.placeBomb(pDiag, 30);

  for (let t = 2; t <= 60; t++) combat.advance(t, players);
  assert.equal(combat.snapshot(60).bombs.length, 5);
  assert.equal(combat.snapshot(60).explosions.length, 0);

  // Move everyone out of harm's way before detonation tick if needed (doesn't affect bombs).
  combat.advance(61, players);
  const snap = combat.snapshot(61);

  // Bombs 1, 2, 3, 4 all detonate on tick 61; diagonal bomb 5 stays active.
  assert.equal(snap.bombs.length, 1);
  assert.equal(snap.bombs[0].x, 0);
  assert.equal(snap.bombs[0].y, 1);
  assert.equal(snap.explosions.length, 4);
  const explosionIds = snap.explosions.map(e => e.explosionId).sort((a, b) => a - b);
  assert.deepEqual(explosionIds, [1, 2, 3, 4]);
  for (const exp of snap.explosions) {
    assert.equal(exp.remainingMs, EXPLOSION_MS);
  }
});

test('a bomb placed on another bomb detonation tick can be chain-detonated immediately and appears only as an explosion', () => {
  const s = setupMatch({ playerCount: 2, movementSpeed: 20 });
  const [p1, p2] = s.clients;
  Object.assign(p1.client.player, { x: 4, y: 4 });
  Object.assign(p2.client.player, { x: 5, y: 4 });

  // p1 places bomb at (4, 4) on tick 1 -> detonates on tick 61.
  s.input(p1, 'none', true);
  s.tick(); // tick 1
  const bomb1Id = s.latest().bombs[0].bombId;

  // Move p1 away safely; keep p2 at (5, 4).
  Object.assign(p1.client.player, { x: 1, y: 1 });
  s.tick(59); // tick 60
  assert.equal(s.latest().tick, 60);
  assert.equal(s.latest().bombs.length, 1);

  // On tick 61, p2 places a bomb at (5, 4). Placement runs before detonation, so Bomb 1 triggers Bomb 2 immediately.
  s.input(p2, 'none', true);
  s.tick(); // tick 61

  const snap = s.latest();
  assert.equal(snap.tick, 61);
  assert.equal(snap.bombs.length, 0);
  assert.equal(snap.explosions.length, 2);
  const exp1 = snap.explosions.find(e => e.explosionId === bomb1Id);
  const exp2 = snap.explosions.find(e => e.explosionId !== bomb1Id);
  assert.ok(exp1 && exp2);
  assert.equal(exp2.x, 5);
  assert.equal(exp2.y, 4);
  assert.equal(exp2.remainingMs, EXPLOSION_MS);

  // p2's bomb slot was released by the immediate detonation, so p2 can place again on tick 62.
  s.input(p2, 'none', true);
  s.tick(); // tick 62
  assert.equal(s.latest().bombs.length, 1);
  assert.equal(s.latest().bombs[0].x, 5);
  assert.equal(s.latest().bombs[0].y, 4);
});

test('multiple blasts hitting the same breakable wall on one tick include it in each blast and report it once in tileChanges', () => {
  const map = makeMap([
    '.....',
    '..+..',
    '.+.+.',
    '..+..',
    '.....'
  ]);
  // Two bombs at (2, 0) and (2, 2) both hit the breakable wall at (2, 1) on the same tick.
  const combat = new Combat(map, TICK_MS, RULES_101);
  const p1 = makePlayer(1, 1, 2, 0);
  const p2 = makePlayer(2, 2, 2, 2);
  const players = [p1, p2];

  combat.placeBomb(p1, 1);
  combat.placeBomb(p2, 1);
  for (let t = 1; t <= 60; t++) assert.deepEqual(combat.advance(t, players), []);

  const tileChanges = combat.advance(61, players);
  const snap = combat.snapshot(61);
  assert.equal(snap.explosions.length, 2);

  // Both explosions include the shared breakable wall (2, 1).
  for (const exp of snap.explosions) {
    assert.ok(exp.cells.some(c => c.x === 2 && c.y === 1));
  }

  // (2, 1) appears exactly once in tileChanges.
  const sharedWallChanges = tileChanges.filter(c => c.x === 2 && c.y === 1);
  assert.deepEqual(sharedWallChanges, [{ x: 2, y: 1, tile: '.' }]);
  // Bomb 2 also destroys (1, 2), (3, 2), (2, 3), all reported once each.
  assert.deepEqual(
    sortCells(tileChanges),
    sortCells([
      { x: 2, y: 1, tile: '.' },
      { x: 1, y: 2, tile: '.' },
      { x: 3, y: 2, tile: '.' },
      { x: 2, y: 3, tile: '.' }
    ])
  );
});

// ---------------------------------------------------------------------------
// Damage, squad immunity, chain ownership, invulnerability, and knockouts
// ---------------------------------------------------------------------------

test('bomb damages owner and opposing squads, while owner squadmates are immune', () => {
  const map = makeMap([
    '.....',
    '.....',
    '.....',
    '.....',
    '.....'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const owner = makePlayer(1, 10, 2, 2);
  const teammate = makePlayer(2, 10, 2, 1);
  const opponent = makePlayer(3, 20, 2, 3);
  const bystander = makePlayer(4, 30, 4, 4);
  const players = [owner, teammate, opponent, bystander];

  combat.placeBomb(owner, 1);
  for (let t = 1; t <= 61; t++) combat.advance(t, players);

  assert.equal(owner.hp, 2);
  assert.equal(owner.invulnerableUntilMs, 61 * TICK_MS + INVULN_MS);
  assert.equal(opponent.hp, 2);
  assert.equal(opponent.invulnerableUntilMs, 61 * TICK_MS + INVULN_MS);
  assert.equal(teammate.hp, 3);
  assert.equal(teammate.invulnerableUntilMs, 0);
  assert.equal(bystander.hp, 3);
  assert.equal(bystander.invulnerableUntilMs, 0);
});

test('chain-triggered bomb preserves its own owner and squad for immunity and knockout attribution', () => {
  // Directly tests the example in shared/protocol-v0.md:
  // A's Bomb 1 triggers B's Bomb 2; only Bomb 2 hits C, B's teammate, and A's teammate.
  const map = makeMap([
    '.......',
    '.......',
    '.......',
    '.......',
    '.......'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const playerA = makePlayer(1, 100, 1, 2);
  const teammateA = makePlayer(2, 100, 2, 1); // only hit by B's Bomb 2 at (2, 2)
  const playerB = makePlayer(3, 200, 2, 2);
  const teammateB = makePlayer(4, 200, 2, 3); // only hit by B's Bomb 2 -> immune!
  const playerC = makePlayer(5, 300, 3, 2, { hp: 1 }); // only hit by B's Bomb 2 -> knocked out by Bomb 2 / B / squad 200
  const players = [playerA, teammateA, playerB, teammateB, playerC];

  combat.placeBomb(playerA, 1); // bombId 1 at (1, 2)
  combat.advance(1, players);
  combat.placeBomb(playerB, 10); // bombId 2 at (2, 2)

  // Move A and B out of the blast so we isolate Bomb 2's effect on teammateA, teammateB, and playerC.
  playerA.x = 6; playerA.y = 4;
  playerB.x = 6; playerB.y = 3;

  for (let t = 2; t <= 61; t++) combat.advance(t, players);

  assert.equal(teammateB.hp, 3, 'B squadmate must be immune to B bomb even when triggered by A');
  assert.equal(teammateB.invulnerableUntilMs, 0);
  assert.equal(teammateA.hp, 2, 'A squadmate must take damage from B bomb even though A triggered it');
  assert.equal(playerC.hp, 0);
  assert.deepEqual(playerC.knockout, {
    cause: 'bomb',
    tick: 61,
    bombId: 2,
    ownerPlayerId: 3,
    ownerSquadId: 200
  });
});

test('a player takes at most one heart of damage per tick from overlapping blasts and lingering visuals cause no damage', () => {
  const map = makeMap([
    '.....',
    '.....',
    '.....',
    '.....',
    '.....'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const attacker1 = makePlayer(1, 10, 1, 2);
  const attacker2 = makePlayer(2, 20, 3, 2);
  const attacker3 = makePlayer(3, 30, 2, 1);
  const target = makePlayer(4, 40, 2, 2); // hit by all three blasts simultaneously
  const walker = makePlayer(5, 50, 4, 4); // walks into lingering explosion on D + 1
  const players = [attacker1, attacker2, attacker3, target, walker];

  combat.placeBomb(attacker1, 1);
  combat.placeBomb(attacker2, 1);
  combat.placeBomb(attacker3, 1);
  // Move attackers away so only target is in the intersection.
  attacker1.x = 0; attacker1.y = 0;
  attacker2.x = 4; attacker2.y = 0;
  attacker3.x = 0; attacker3.y = 4;

  for (let t = 1; t <= 61; t++) combat.advance(t, players);
  assert.equal(target.hp, 2, 'three simultaneous hits in one tick must only deal 1 heart of damage');
  assert.equal(combat.snapshot(61).explosions.length, 3);

  // Move healthy walker into the active explosion cell on tick 62 (D + 1) through 73 (D + 12).
  walker.x = 2;
  walker.y = 2;
  for (let t = 62; t <= 73; t++) {
    combat.advance(t, players);
    assert.equal(combat.snapshot(t).explosions.length, 3);
    assert.equal(walker.hp, 3, `lingering explosion at tick ${t} must not deal damage`);
    assert.equal(walker.invulnerableUntilMs, 0);
  }
});

test('invulnerability lasts 1000 ms (20 ticks) and expires on the exact tick elapsedMs === invulnerableUntilMs', () => {
  const map = makeMap([
    '.......',
    '.......',
    '.......',
    '.......',
    '.......'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const bomber1 = makePlayer(1, 10, 2, 2);
  const bomber2 = makePlayer(2, 10, 3, 2);
  const bomber3 = makePlayer(3, 10, 4, 2);
  const victim = makePlayer(4, 20, 3, 2);
  const players = [bomber1, bomber2, bomber3, victim];

  // Bomb 1 placed tick 1 -> detonates tick 61 (elapsedMs = 3050).
  // Victim becomes invulnerable until 3050 + 1000 = 4050 (tick 81).
  combat.placeBomb(bomber1, 1);
  combat.advance(1, players);

  // Bomb 2 placed tick 20 -> detonates tick 80 (D + 19, elapsedMs = 4000 < 4050) -> MUST be blocked.
  // Bomb 3 placed tick 21 -> detonates tick 81 (D + 20, elapsedMs = 4050 === invulnerableUntilMs) -> MUST hit.
  // Keep bombs 2 and 3 non-adjacent to bomb 1 so bomb 1 doesn't chain-detonate them.
  bomber2.x = 3; bomber2.y = 4;
  bomber3.x = 5; bomber3.y = 4;
  for (let t = 2; t <= 19; t++) combat.advance(t, players);
  combat.placeBomb(bomber2, 20);
  combat.advance(20, players);
  combat.placeBomb(bomber3, 21);

  for (let t = 21; t <= 61; t++) combat.advance(t, players);
  assert.equal(victim.hp, 2);
  assert.equal(victim.invulnerableUntilMs, 61 * TICK_MS + INVULN_MS);

  // Move victim onto bomb 2's blast for tick 80 (last tick of invulnerability).
  victim.x = 3; victim.y = 4;
  for (let t = 62; t <= 80; t++) combat.advance(t, players);
  assert.equal(victim.hp, 2, 'victim must still be invulnerable at D + 19');
  assert.equal(victim.invulnerableUntilMs, 61 * TICK_MS + INVULN_MS, 'blocked hit must not extend invulnerability');

  // Move victim onto bomb 3's blast for tick 81 (exact expiry tick).
  victim.x = 5; victim.y = 4;
  combat.advance(81, players);
  assert.equal(victim.hp, 1, 'victim must take damage on the tick invulnerability expires (D + 20)');
  assert.equal(victim.invulnerableUntilMs, 81 * TICK_MS + INVULN_MS);
});

test('multiple players reaching zero hearts on the same tick are knocked out together, including self-knockout', () => {
  const map = makeMap([
    '.....',
    '.....',
    '.....',
    '.....',
    '.....'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const owner = makePlayer(1, 10, 2, 2, { hp: 1 });
  const enemy1 = makePlayer(2, 20, 2, 1, { hp: 1 });
  const enemy2 = makePlayer(3, 30, 3, 2, { hp: 1 });
  const teammate = makePlayer(4, 10, 1, 2, { hp: 1 });
  const players = [owner, enemy1, enemy2, teammate];

  combat.placeBomb(owner, 1);
  for (let t = 1; t <= 61; t++) combat.advance(t, players);

  const expectedCause = {
    cause: 'bomb',
    tick: 61,
    bombId: 1,
    ownerPlayerId: 1,
    ownerSquadId: 10
  };
  assert.equal(owner.hp, 0);
  assert.deepEqual(owner.knockout, expectedCause);
  assert.equal(enemy1.hp, 0);
  assert.deepEqual(enemy1.knockout, expectedCause);
  assert.equal(enemy2.hp, 0);
  assert.deepEqual(enemy2.knockout, expectedCause);
  assert.equal(teammate.hp, 1, 'squadmate must not be knocked out');
  assert.equal(teammate.knockout, undefined);
});

test('multi-bomb knockout selects the lowest eligible bombId and ignores immune squadmate bombs', () => {
  const map = makeMap([
    '.....',
    '.....',
    '.....',
    '.....',
    '.....'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  // Victim is in squad 10 with 1 HP at (2, 2).
  // Bomb 1 (lowest ID): placed by victim's teammate (squad 10) -> victim is IMMUNE (ineligible).
  // Bomb 2 (second lowest): placed by enemy B (squad 20) -> ELIGIBLE.
  // Bomb 3 (third lowest): placed by enemy C (squad 30) -> ELIGIBLE.
  const teammate = makePlayer(1, 10, 1, 2);
  const enemyB = makePlayer(2, 20, 3, 2);
  const enemyC = makePlayer(3, 30, 2, 1);
  const victim = makePlayer(4, 10, 2, 2, { hp: 1 });
  const players = [teammate, enemyB, enemyC, victim];

  combat.placeBomb(teammate, 1); // bombId 1 (ineligible for victim)
  combat.placeBomb(enemyB, 1);   // bombId 2 (lowest eligible)
  combat.placeBomb(enemyC, 1);   // bombId 3 (higher eligible)

  // Move attackers out of blasts so only victim is checked.
  teammate.x = 0; teammate.y = 0;
  enemyB.x = 4; enemyB.y = 0;
  enemyC.x = 0; enemyC.y = 4;

  for (let t = 1; t <= 61; t++) combat.advance(t, players);

  assert.equal(victim.hp, 0);
  assert.deepEqual(victim.knockout, {
    cause: 'bomb',
    tick: 61,
    bombId: 2,
    ownerPlayerId: 2,
    ownerSquadId: 20
  });

  // Subsequent explosions must not overwrite the existing knockout record.
  const enemyD = makePlayer(5, 40, 2, 3);
  players.push(enemyD);
  combat.placeBomb(enemyD, 62);
  for (let t = 62; t <= 122; t++) combat.advance(t, players);
  assert.deepEqual(victim.knockout, {
    cause: 'bomb',
    tick: 61,
    bombId: 2,
    ownerPlayerId: 2,
    ownerSquadId: 20
  });
});

test('self-bomb is eligible for knockout attribution and wins if it has the lowest bombId', () => {
  const map = makeMap([
    '.....',
    '.....',
    '.....',
    '.....',
    '.....'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const victim = makePlayer(1, 10, 2, 2, { hp: 1 });
  const enemy = makePlayer(2, 20, 3, 2);
  const players = [victim, enemy];

  combat.placeBomb(victim, 1); // bombId 1 (self, eligible)
  combat.placeBomb(enemy, 1);  // bombId 2 (enemy, eligible)
  enemy.x = 4; enemy.y = 4;

  for (let t = 1; t <= 61; t++) combat.advance(t, players);

  assert.equal(victim.hp, 0);
  assert.deepEqual(victim.knockout, {
    cause: 'bomb',
    tick: 61,
    bombId: 1,
    ownerPlayerId: 1,
    ownerSquadId: 10
  });
});

// ---------------------------------------------------------------------------
// Post-knockout and disconnect rules (full Game integration)
// ---------------------------------------------------------------------------

test('knocked-out players stop moving, facing and placing bombs while ackSeq still advances', () => {
  const s = setupMatch({ playerCount: 2, movementSpeed: 20 });
  const [victim, observer] = s.clients;
  Object.assign(victim.client.player, { x: 4, y: 4, facing: 'left', hp: 1 });
  Object.assign(observer.client.player, { x: 8, y: 8 });

  // Victim knocks themselves out with their own bomb on tick 61.
  s.input(victim, 'none', true);
  s.tick(61);

  const koSnap = s.latest(victim);
  const koPlayer = s.playerInSnapshot(victim.client.player.playerId, koSnap);
  assert.equal(koPlayer.hp, 0);
  assert.deepEqual(koPlayer.knockout, {
    cause: 'bomb',
    tick: 61,
    bombId: 1,
    ownerPlayerId: victim.client.player.playerId,
    ownerSquadId: victim.client.player.squadId
  });

  // Send movement + bomb input after knockout.
  const seq = s.input(victim, 'right', true);
  s.tick();

  const nextSnap = s.latest(victim);
  const afterPlayer = s.playerInSnapshot(victim.client.player.playerId, nextSnap);
  assert.equal(nextSnap.ackSeq, seq, 'ackSeq must keep advancing for knocked-out players');
  assert.equal(afterPlayer.x, 4, 'knocked-out player must not move');
  assert.equal(afterPlayer.y, 4);
  assert.equal(afterPlayer.facing, 'left', 'knocked-out player facing must remain fixed');
  assert.equal(nextSnap.bombs.length, 0, 'knocked-out player must not place bombs');
  assert.deepEqual(afterPlayer.knockout, koPlayer.knockout, 'knockout must persist in subsequent snapshots');
});

test('bombs already placed remain in play after owner is knocked out', () => {
  const map = makeMap([
    '.......',
    '.......',
    '.......',
    '.......',
    '.......'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const killer = makePlayer(1, 10, 1, 2);
  const doomed = makePlayer(2, 20, 2, 2, { hp: 1 });
  const target = makePlayer(3, 30, 5, 2, { hp: 1 });
  const players = [killer, doomed, target];

  // Killer places bomb 1 at (1, 2) on tick 1 -> knocks out doomed at tick 61.
  combat.placeBomb(killer, 1);
  combat.advance(1, players);

  // Doomed moves to (5, 2), places bomb 2 at tick 10 (detonates at tick 70), then returns to (2, 2).
  doomed.x = 5; doomed.y = 2;
  combat.placeBomb(doomed, 10);
  doomed.x = 2; doomed.y = 2;
  killer.x = 0; killer.y = 0;

  for (let t = 2; t <= 61; t++) combat.advance(t, players);
  assert.equal(doomed.hp, 0);
  assert.equal(combat.snapshot(61).bombs.length, 1, 'bomb placed by doomed player must remain active after knockout');

  for (let t = 62; t <= 70; t++) combat.advance(t, players);
  assert.equal(target.hp, 0);
  assert.deepEqual(target.knockout, {
    cause: 'bomb',
    tick: 70,
    bombId: 2,
    ownerPlayerId: 2,
    ownerSquadId: 20
  });
});

test('a disconnected player can be knocked out by their already placed bomb during grace', () => {
  const s = setupMatch({ playerCount: 2, movementSpeed: 20 });
  const [leaver, stayer] = s.clients;
  // Put stayer in an opposing squad so leaver's bomb can hit stayer and vice versa.
  stayer.client.player.squadId = leaver.client.player.squadId + 1;
  Object.assign(leaver.client.player, { x: 4, y: 4, hp: 1 });
  Object.assign(stayer.client.player, { x: 5, y: 4, hp: 3 });

  // Leaver places a bomb at (4, 4) on tick 1, then immediately disconnects.
  s.input(leaver, 'none', true);
  s.tick(); // tick 1
  assert.equal(s.latest(stayer).bombs.length, 1);
  const leaverBombId = s.latest(stayer).bombs[0].bombId;

  s.game.disconnect(leaver.client);
  assert.equal(leaver.client.connected, false);
  assert.equal(leaver.client.player.hp, 1);
  assert.equal(leaver.client.player.knockout, undefined);

  // Advance to tick 61: the already-placed bomb detonates and damages the stayer.
  s.tick(60); // tick 61
  const snap = s.latest(stayer);
  assert.equal(snap.tick, 61);
  assert.equal(snap.bombs.length, 0);
  assert.equal(snap.explosions.length, 1);
  assert.equal(snap.explosions[0].explosionId, leaverBombId);

  const leaverState = s.playerInSnapshot(leaver.client.player.playerId, snap);
  const stayerState = s.playerInSnapshot(stayer.client.player.playerId, snap);
  assert.equal(stayerState.hp, 2, 'bomb placed before disconnect must still damage opponents');
  assert.equal(leaverState.hp, 0);
  assert.equal(leaverState.knockout.cause, 'bomb');
  assert.equal(leaverState.knockout.tick, 61);
  s.tick(140); // The disconnect deadline passes without overwriting the combat knockout.
  assert.deepEqual(s.playerInSnapshot(leaver.client.player.playerId, s.latest(stayer)).knockout, leaverState.knockout);
});

// ---------------------------------------------------------------------------
// Additional edge cases: non-floor placement, chain slot release, tick order,
// chain tie-breaking independence, lethal hit invulnerability
// ---------------------------------------------------------------------------

test('bombs cannot be placed on solid walls, breakable walls, or occupied bomb tiles', () => {
  const map = makeMap([
    '#.+..',
    '.....',
    '.....'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const onSolid = makePlayer(1, 1, 0, 0);
  const onBreakable = makePlayer(2, 2, 2, 0);
  const onFloorA = makePlayer(3, 3, 1, 0);
  const onFloorB = makePlayer(4, 4, 1, 0);

  combat.placeBomb(onSolid, 1);
  combat.placeBomb(onBreakable, 1);
  combat.placeBomb(onFloorA, 1);
  combat.placeBomb(onFloorB, 1);
  combat.advance(1, [onSolid, onBreakable, onFloorA, onFloorB]);

  const bombs = combat.snapshot(1).bombs;
  assert.equal(bombs.length, 1);
  assert.equal(bombs[0].x, 1);
  assert.equal(bombs[0].y, 0);
});

test('chain-detonating a bomb early frees its owner slot starting on the next tick', () => {
  const map = makeMap([
    '.....',
    '.....',
    '.....'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const p1 = makePlayer(1, 1, 1, 1);
  const p2 = makePlayer(2, 2, 2, 1);
  const players = [p1, p2];

  combat.placeBomb(p1, 1); // detonates tick 61
  combat.advance(1, players);
  for (let t = 2; t <= 29; t++) combat.advance(t, players);
  combat.placeBomb(p2, 30); // would normally detonate tick 90
  combat.advance(30, players);

  p1.x = 4; p1.y = 2;
  p2.x = 4; p2.y = 0;

  for (let t = 31; t <= 61; t++) combat.advance(t, players);
  assert.equal(combat.snapshot(61).bombs.length, 0);
  assert.equal(combat.snapshot(61).explosions.length, 2);

  // p2 can immediately place a new bomb on tick 62 (without waiting until tick 91).
  combat.placeBomb(p2, 62);
  combat.advance(62, players);
  assert.equal(combat.snapshot(62).bombs.length, 1);
  assert.equal(combat.snapshot(62).bombs[0].x, 4);
  assert.equal(combat.snapshot(62).bombs[0].y, 0);
});

test('chain reaction knockout attribution chooses lowest eligible bombId even when a higher-ID blast reaches the victim first', () => {
  // Single-path chain (BFS depth forces Bomb 8 to detonate and hit victim V BEFORE Bomb 2,
  // independent of cardinal traversal order):
  //   y=0: .  .  .  .  .
  //   y=1: .  B1 B8 B7 B6
  //   y=2: .  .  V  .  B5
  //   y=3: .  .  B2 B3 B4
  //
  // Propagation order from timed Bomb 1 at (1, 1):
  //   depth 0: B1 (1, 1) — diagonal to V (does not hit V)
  //   depth 1: B8 (2, 1) — HIGH ID, hits V (2, 2) FIRST
  //   depth 2..6: B7 (3, 1) -> B6 (4, 1) -> B5 (4, 2) -> B4 (4, 3) -> B3 (3, 3) (none hit V)
  //   depth 7: B2 (2, 3) — LOW ID, hits V (2, 2) LAST
  const map = makeMap([
    '.....',
    '.....',
    '.....',
    '.....',
    '.....'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const p1 = makePlayer(1, 1, 1, 1); // bombId 1 (timed trigger)
  const p2 = makePlayer(2, 2, 2, 3); // bombId 2 (lowest eligible ID, hits V last at depth 7)
  const p3 = makePlayer(3, 3, 3, 3); // bombId 3
  const p4 = makePlayer(4, 4, 4, 3); // bombId 4
  const p5 = makePlayer(5, 5, 4, 2); // bombId 5
  const p6 = makePlayer(6, 6, 4, 1); // bombId 6
  const p7 = makePlayer(7, 7, 3, 1); // bombId 7
  const p8 = makePlayer(8, 8, 2, 1); // bombId 8 (higher eligible ID, hits V first at depth 1)
  const victim = makePlayer(9, 9, 2, 2, { hp: 1 });
  const bombers = [p1, p2, p3, p4, p5, p6, p7, p8];
  const players = [...bombers, victim];

  // Place timed trigger on tick 1, then place bombs 2..8 in ascending ID order on tick 10.
  combat.placeBomb(p1, 1);
  combat.advance(1, players);
  for (let t = 2; t <= 9; t++) combat.advance(t, players);
  for (const bomber of bombers.slice(1)) combat.placeBomb(bomber, 10);

  // Move all bombers to (0, 4) so only victim stands at (2, 2).
  for (const bomber of bombers) {
    bomber.x = 0;
    bomber.y = 4;
  }

  for (let t = 10; t <= 61; t++) combat.advance(t, players);

  assert.equal(combat.snapshot(61).explosions.length, 8);
  assert.equal(victim.hp, 0);
  assert.deepEqual(victim.knockout, {
    cause: 'bomb',
    tick: 61,
    bombId: 2,
    ownerPlayerId: 2,
    ownerSquadId: 2
  });
});

test('a lethal hit does not grant post-hit invulnerability', () => {
  const map = makeMap([
    '...',
    '...',
    '...'
  ]);
  const combat = new Combat(map, TICK_MS, RULES_101);
  const victim = makePlayer(1, 1, 1, 1, { hp: 1, invulnerableUntilMs: 0 });

  combat.placeBomb(victim, 1);
  for (let t = 1; t <= 61; t++) combat.advance(t, [victim]);

  assert.equal(victim.hp, 0);
  assert.ok(victim.knockout);
  assert.equal(victim.invulnerableUntilMs, 0);
});

test('movement runs before detonation on the same tick: stepping out avoids damage and stepping in takes damage', () => {
  const s = setupMatch({ playerCount: 3, movementSpeed: 20 });
  const [bomber, escaper, walkerIn] = s.clients;
  // Make all three opposing squads so blasts can hit everyone.
  escaper.client.player.squadId = bomber.client.player.squadId + 1;
  walkerIn.client.player.squadId = bomber.client.player.squadId + 2;

  Object.assign(bomber.client.player, { x: 4, y: 4 });
  Object.assign(escaper.client.player, { x: 5, y: 4 });  // inside blast, will step right to (6, 4) on detonation tick
  Object.assign(walkerIn.client.player, { x: 4, y: 6 }); // outside blast, will step up to (4, 5) on detonation tick

  // Bomber places bomb at (4, 4) on tick 1 -> detonates on tick 61.
  s.input(bomber, 'none', true);
  s.tick(); // tick 1
  Object.assign(bomber.client.player, { x: 1, y: 1 });
  s.tick(59); // tick 60

  // On tick 61 (detonation tick), escaper moves out and walkerIn moves in.
  s.input(escaper, 'right', false);
  s.input(walkerIn, 'up', false);
  s.tick(); // tick 61

  const snap = s.latest();
  assert.equal(snap.tick, 61);
  assert.equal(snap.explosions.length, 1);

  const escaperState = s.playerInSnapshot(escaper.client.player.playerId, snap);
  const walkerState = s.playerInSnapshot(walkerIn.client.player.playerId, snap);
  assert.deepEqual([escaperState.x, escaperState.y], [6, 4]);
  assert.equal(escaperState.hp, 3, 'moving out on the detonation tick must avoid damage');
  assert.deepEqual([walkerState.x, walkerState.y], [4, 5]);
  assert.equal(walkerState.hp, 2, 'moving into the blast on the detonation tick must take damage');
});

test('a detonated bomb tile stays blocked on the detonation tick and reopens on the next tick while the explosion is still visible', () => {
  const s = setupMatch({ playerCount: 2, movementSpeed: 20 });
  const [placer, mover] = s.clients;
  Object.assign(placer.client.player, { x: 5, y: 5 });
  Object.assign(mover.client.player, { x: 5, y: 6, facing: 'down' });

  // Place bomb at (5, 5) on tick 1 -> detonates on tick 61.
  s.input(placer, 'none', true);
  s.tick(); // tick 1
  assert.equal(s.latest().bombs.length, 1);

  // Placer can leave the bomb tile, then cannot re-enter it.
  s.input(placer, 'left', false);
  s.tick(); // tick 2 -> placer at (4, 5)
  assert.deepEqual([placer.client.player.x, placer.client.player.y], [4, 5]);
  s.input(placer, 'right', false);
  s.tick(); // tick 3 -> blocked re-entry
  assert.deepEqual([placer.client.player.x, placer.client.player.y], [4, 5]);
  assert.equal(placer.client.player.facing, 'right');

  // Stop placer and advance to tick 60.
  s.input(placer, 'none', false);
  s.tick(57); // tick 60
  assert.equal(s.latest().tick, 60);
  assert.equal(s.latest().bombs.length, 1);

  // Tick 61 (detonation tick): mover tries to enter (5, 5) -> blocked during movement phase.
  s.input(mover, 'up', false);
  s.tick(); // tick 61
  let snap = s.latest();
  assert.equal(snap.tick, 61);
  assert.equal(snap.bombs.length, 0);
  assert.equal(snap.explosions.length, 1);
  assert.equal(snap.explosions[0].remainingMs, EXPLOSION_MS);
  assert.deepEqual([mover.client.player.x, mover.client.player.y], [5, 6], 'bomb tile must still block on detonation tick');
  assert.equal(mover.client.player.facing, 'up');

  // Tick 62 (tick after detonation): explosion is still visible (600 ms left), but the tile is now open.
  s.input(mover, 'up', false);
  s.tick(); // tick 62
  snap = s.latest();
  assert.equal(snap.tick, 62);
  assert.equal(snap.explosions.length, 1);
  assert.equal(snap.explosions[0].remainingMs, EXPLOSION_MS - TICK_MS);
  assert.deepEqual([mover.client.player.x, mover.client.player.y], [5, 5], 'bomb tile must reopen on the tick after detonation');
});

test('a destroyed breakable wall stays blocked on the detonation tick and reopens on the next tick', () => {
  const s = setupMatch({ playerCount: 2, movementSpeed: 20 });
  const [bomber, mover] = s.clients;
  const { width, tiles } = s.clients[0].messages.find(m => m.type === 'match_start').map;
  const wallIdx = tiles.indexOf('+');
  assert.ok(wallIdx > 0 && tiles[wallIdx - 1] === '.');
  const wall = { x: wallIdx % width, y: Math.floor(wallIdx / width) };

  Object.assign(bomber.client.player, { x: wall.x - 1, y: wall.y });
  Object.assign(mover.client.player, { x: wall.x - 1, y: wall.y, facing: 'down' });

  // Place bomb adjacent to breakable wall on tick 1 -> detonates on tick 61.
  s.input(bomber, 'none', true);
  s.tick(); // tick 1
  Object.assign(bomber.client.player, { x: 1, y: 1 });
  s.tick(59); // tick 60
  assert.equal(s.latest().tick, 60);
  assert.deepEqual(s.latest().tileChanges, []);

  // Tick 61 (detonation tick): mover attempts to enter the breakable wall -> still blocked this tick.
  s.input(mover, 'right', false);
  s.tick(); // tick 61
  let snap = s.latest();
  assert.equal(snap.tick, 61);
  assert.deepEqual(snap.tileChanges, [{ x: wall.x, y: wall.y, tile: '.' }]);
  assert.deepEqual([mover.client.player.x, mover.client.player.y], [wall.x - 1, wall.y], 'destroyed wall must still block on detonation tick');
  assert.equal(mover.client.player.facing, 'right');

  // Tick 62 (tick after detonation): mover steps into the newly cleared floor tile.
  s.input(mover, 'right', false);
  s.tick(); // tick 62
  snap = s.latest();
  assert.equal(snap.tick, 62);
  assert.deepEqual(snap.tileChanges, []);
  assert.deepEqual([mover.client.player.x, mover.client.player.y], [wall.x, wall.y], 'destroyed wall tile must reopen on the tick after detonation');
});
