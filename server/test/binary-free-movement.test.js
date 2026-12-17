import assert from 'node:assert/strict';
import { on, once } from 'node:events';
import test from 'node:test';
import WebSocket from 'ws';
import { createGameServer } from '../src/server.js';
import { encodeAoiSnapshot, encodeAoiTick, encodePlayers, encodeSnapshot } from '../src/snapshot-codec.js';
import snapshotReader from '../../shared/snapshot-reader.js';

const map = { width: 100, height: 8 };
const delta = { baseTick: 1, changes: [[3, 'c']] };
const positions = [
  { x: 6, y: 3, px: 1320, py: 720, facing: 'right', moving: true, pushing: false },
  { x: 0, y: 0, px: 0, py: 119, facing: 'left', moving: false, pushing: true },
  { x: 99, y: 7, px: 23760, py: 1680, facing: 'up', moving: false, pushing: false },
];
const roster = positions.map((_, i) => ({ playerId: i + 10, squadId: 1 }));
const slots = new Map(roster.map(({ playerId }, i) => [playerId, i]));
const players = positions.map((position, i) => ({ ...roster[i], ...position, hp: 3, invulnerableUntilMs: 0 }));
players[0].curse = { type: 'slow', remainingMs: 500 };
const snapshot = { players, tick: 2, ackSeq: 1, finalStage: false, remainingMs: 1000,
  healCooldowns: [{ x: 1, y: 2, remainingMs: 300 }] };
const match = { roster, map, matchId: 'free', localPlayerId: 10 };

function read(frame) {
  return snapshotReader.decodeBinarySnapshot(Uint8Array.from(frame).buffer, match);
}

function aoiTick(list = players) {
  return encodeAoiTick(list, slots, [], [], 100, 650);
}

function aoiFrame(shared, freeMove, state = snapshot) {
  return encodeAoiSnapshot(state, slots, delta, map.width * map.height, shared,
    { fullEntityState: true, freeMove, slots: [0, 2], knockoutSlots: [], bombIndexes: [], explosionIndexes: [] });
}

test('v8 packs positions and movement into the six v7 bytes and keeps the trailer', () => {
  const grid = encodeSnapshot(snapshot, slots, delta, undefined, undefined, 7);
  const frame = encodeSnapshot(snapshot, slots, delta, undefined, undefined, 8);
  assert.equal(frame[0], 8);
  assert.equal(frame.length, grid.length);
  assert.deepEqual(frame.subarray(14, 20), Buffer.from([0, 0x28, 5, 0xd0, 2, 7]));
  assert.equal(frame[25], 10);
  assert.deepEqual(frame.subarray(32), grid.subarray(32));
  assert.deepEqual(read(frame), { ...read(grid), players });
  assert.deepEqual(encodeSnapshot(snapshot, slots, delta, encodePlayers(players, slots, true), undefined, 8), frame);
});

test('v9 freeMove applies to every carried player and leaves other clients on the same tick unchanged', () => {
  const shared = aoiTick();
  const grid = aoiFrame(shared, false);
  const frame = aoiFrame(shared, true);
  assert.equal(frame[0], 9);
  assert.equal(frame[13], 5);
  assert.equal(frame.length, grid.length);
  assert.deepEqual(read(frame), { ...read(grid), players: [players[0], players[2]] });
  assert.deepEqual(aoiFrame(shared, false), grid);
});

test('grid and non-opted-in clients get identical tile records with or without free movement fields', () => {
  const gridPlayers = players.map(({ px, py, moving, pushing, ...player }) => player);
  const grid = { ...snapshot, players: gridPlayers };
  for (let version = 1; version <= 7; version++) {
    assert.deepEqual(encodeSnapshot(snapshot, slots, delta, undefined, undefined, version),
      encodeSnapshot(grid, slots, delta, undefined, undefined, version));
  }
  const frame = aoiFrame(aoiTick(), false);
  assert.deepEqual(frame, aoiFrame(aoiTick(gridPlayers), undefined, grid));
  assert.equal(frame[13], 1);
  assert.deepEqual(read(frame).players, [gridPlayers[0], gridPlayers[2]]);
});

for (const version of [8, 9]) {
  test(`v${version} rejects invalid free movement positions and reserved bits`, () => {
    const frame = version === 8 ? encodeSnapshot(snapshot, slots, delta, undefined, undefined, 8)
      : aoiFrame(aoiTick(), true);
    const start = version === 8 ? 14 : 16;
    const invalid = (offset, value) => {
      const copy = Buffer.from(frame);
      copy.writeUInt16LE(value, start + offset);
      assert.equal(read(copy), null);
    };
    invalid(1, (map.width - 1) * 240 + 1);
    invalid(3, (map.height - 1) * 240 + 1);
    // Off-lane positions (including four-tile intersections) are valid in 2D free movement.
    const offLane = Buffer.from(frame);
    offLane.writeUInt16LE(1320, start + 1);
    offLane.writeUInt16LE(840, start + 3);
    const decodedOffLane = read(offLane);
    assert.ok(decodedOffLane);
    assert.deepEqual([decodedOffLane.players[0].px, decodedOffLane.players[0].py, decodedOffLane.players[0].x, decodedOffLane.players[0].y],
      [1320, 840, 6, 4]);
    for (const bit of [16, 32, 64, 128]) {
      const copy = Buffer.from(frame);
      copy[start + 5] |= bit;
      assert.equal(read(copy), null);
    }
    if (version === 9) {
      frame[13] |= 8;
      assert.equal(read(frame), null);
    }
  });
}

test('real WebSocket negotiates freeMove=1 for v8 and v9 on top of curses=1 only', { timeout: 5000 }, async t => {
  const arena = { width: 15, height: 15, tiles: '.'.repeat(225) };
  const server = createGameServer({ map: arena, powerUpShare: 0, startCountdownMs: 0 });
  assert.equal(server.game.configure({ movement: { mode: 'free' }, botFillEnabled: false }), true);
  t.after(() => server.close());
  const { port } = await server.listen(0);
  const v7Query = 'snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1&curses=1';
  async function connect(query) {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?${query}`);
    const stream = on(ws, 'message', { signal: AbortSignal.timeout(4000) });
    await once(ws, 'open');
    return { ws, stream, send: (type, fields = {}) => ws.send(JSON.stringify({ v: 0, type, ...fields })) };
  }
  async function next(client, type) {
    for (;;) {
      const { value: [bytes, binary] } = await client.stream.next();
      if (binary && type === 'snapshot') return bytes;
      if (!binary && JSON.parse(bytes).type === type) return JSON.parse(bytes);
    }
  }
  const v8 = await connect(`${v7Query}&freeMove=1`);
  v8.send('create_room', { requestId: 1, displayName: 'V8' });
  const joined = await next(v8, 'joined');
  const v9Free = await connect(`${v7Query}&aoi=1&freeMove=1`);
  const v9Grid = await connect(`${v7Query}&aoi=1`);
  const noCurses = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1&freeMove=1');
  for (const [client, name] of [[v9Free, 'V9F'], [v9Grid, 'V9G'], [noCurses, 'V6']]) {
    client.send('join_room', { requestId: 1, displayName: name, inviteCode: joined.inviteCode });
    client.playerId = (await next(client, 'joined')).playerId;
  }
  const clients = [v8, v9Free, v9Grid, noCurses];
  for (const client of clients) client.send('client_ready', { ready: true });
  for (;;) {
    const state = await next(v8, 'lobby_state');
    const members = state.squads.flatMap(squad => squad.members);
    if (members.length === 4 && members.every(member => member.ready)) break;
  }
  v8.send('start_match');
  const [start8, start9Free, start9Grid] = await Promise.all([
    next(v8, 'match_start'), next(v9Free, 'match_start'), next(v9Grid, 'match_start'),
  ]);
  assert.equal(start8.movement.mode, 'free');
  const [f8, f9Free, f9Grid, f6] = await Promise.all(clients.map(c => next(c, 'snapshot')));
  assert.equal(f8[0], 8);
  assert.equal(f9Free[0], 9);
  assert.equal(f9Free[13] & 4, 4);
  assert.equal(f9Grid[0], 9);
  assert.equal(f9Grid[13] & 4, 0);
  assert.equal(f6[0], 6);
  const decoded8 = snapshotReader.decodeBinarySnapshot(Uint8Array.from(f8).buffer, start8);
  const decoded9Free = snapshotReader.decodeBinarySnapshot(Uint8Array.from(f9Free).buffer, start9Free);
  const decoded9Grid = snapshotReader.decodeBinarySnapshot(Uint8Array.from(f9Grid).buffer, start9Grid);
  assert.equal(typeof decoded8.players[0].px, 'number');
  assert.equal(typeof decoded9Free.players[0].px, 'number');
  assert.equal('px' in decoded9Grid.players[0], false);
  // Exercise a real sub-tile step alongside the legacy whole-tile v9 client.
  const self = decoded9Free.players.find(p => p.playerId === v9Free.playerId);
  v9Free.send('input', { seq: 1, move: self.x < arena.width / 2 ? 'right' : 'left', placeBomb: false });
  let moved;
  do {
    const frame = await next(v9Free, 'snapshot');
    assert.equal(frame[13] & 0x04, 0x04);
    moved = snapshotReader.decodeBinarySnapshot(Uint8Array.from(frame).buffer, start9Free);
  } while (moved.ackSeq < 1);
  assert.notEqual(moved.players.find(p => p.playerId === self.playerId).px % 240, 0);
  await Promise.all(clients.map(c => c.stream.return()));
});
