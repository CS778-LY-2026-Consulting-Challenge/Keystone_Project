import assert from 'node:assert/strict';
import { on, once } from 'node:events';
import test from 'node:test';
import { WebSocket } from 'ws';
import { Game } from '../src/game.js';
import { createGameServer } from '../src/server.js';
import { decode } from '../src/protocol.js';
import snapshotReader from '../../shared/snapshot-reader.js';

const map = { width: 100, height: 100, tiles: '+'.repeat(50) + '.'.repeat(9950) };

function readSnapshot(frame, match) {
  const bytes = frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength);
  const snapshot = snapshotReader.decodeBinarySnapshot(bytes, match);
  assert.ok(snapshot);
  return snapshot;
}

function setup({ secondBinary = true } = {}) {
  let now = 0;
  const game = new Game({ map, now: () => now });
  function connect(binarySnapshots = true) {
    const messages = [];
    const client = game.connect((type, fields) => messages.push([type, fields]), { binarySnapshots });
    return { client, messages, send: fields => game.handle(client, fields),
      last: (type = 'snapshot') => messages.findLast(message => message[0] === type)?.[1] };
  }
  const first = connect();
  first.send({ type: 'create_room', requestId: 1, displayName: 'First' });
  const second = connect(secondBinary);
  second.send({ type: 'join_room', requestId: 1, displayName: 'Second', inviteCode: first.last('joined').inviteCode });
  for (const member of [first, second]) member.send({ type: 'client_ready', ready: true });
  first.send({ type: 'start_match' });
  game.tick();
  return { game, first, second, connect, advance: ms => { now += ms; game.tick(); } };
}

test('100×100 map and 99 players: sends full state once, then resends tile updates per ACK', () => {
  const { game, first, second, advance } = setup();
  const start = first.last('match_start');
  assert.deepEqual(start.map, { width: 100, height: 100 });
  const full = readSnapshot(first.last(), start);
  assert.equal(full.fullTiles, map.tiles);
  assert.equal(full.players.length, 99);
  assert.equal(first.last().length, 10623);

  const ack = (client, tick) => client.send({ type: 'snapshot_ack', tick });
  ack(first, 0);
  ack(second, 0);
  advance(50);
  assert.equal(first.last().length, 623);
  assert.equal(game.setTile(first.client.room, 1, 0, '.'), true);
  advance(50);
  const delta = readSnapshot(first.last(), start);
  assert.deepEqual([...delta.tileChanges], [[1, '.']]);
  assert.equal(first.last().length, 628);
  ack(first, delta.tick);
  advance(50);
  assert.equal(readSnapshot(first.last(), start).tileChanges.size, 0);
  assert.deepEqual([...readSnapshot(second.last(), second.last('match_start')).tileChanges], [[1, '.']]);
  assert.ok(game.setTile(first.client.room, 1, 0, '#'));
  advance(50);
  assert.deepEqual([...readSnapshot(second.last(), second.last('match_start')).tileChanges], [[1, '#']]);
});

test('binary snapshots carry combat state and wall updates alongside legacy JSON', () => {
  const { first, second, connect, advance } = setup({ secondBinary: false });
  const start = first.last('match_start');
  const player = first.client.player;
  Object.assign(player, { x: 1, y: 1, hp: 1 });
  first.send({ type: 'snapshot_ack', tick: 0 });
  first.send({ type: 'input', seq: 1, move: 'none', placeBomb: true });
  advance(50);

  const planted = readSnapshot(first.last(), start);
  assert.equal(planted.bombs[0].fuseRemainingMs, 3000);
  assert.deepEqual(planted.bombs, second.last().bombs);
  assert.deepEqual(planted.players, second.last().players);
  for (let tick = 1; tick <= 60; tick++) {
    first.send({ type: 'snapshot_ack', tick });
    advance(50);
  }

  const detonation = readSnapshot(first.last(), start);
  assert.deepEqual(detonation.bombs, []);
  assert.equal(detonation.explosions[0].remainingMs, 650);
  assert.deepEqual(detonation.explosions, second.last().explosions);
  assert.deepEqual(detonation.players, second.last().players);
  assert.equal(detonation.players.find(p => p.playerId === player.playerId).knockout.ownerPlayerId, player.playerId);
  assert.deepEqual([...detonation.tileChanges], [[1, '.']]);
  assert.deepEqual(second.last().tileChanges, [{ x: 1, y: 0, tile: '.' }]);

  const resumed = connect();
  resumed.send({ type: 'resume_match', token: start.resumeToken });
  const recovered = readSnapshot(resumed.last(), resumed.last('match_start'));
  assert.equal(recovered.fullTiles[1], '.');
  assert.deepEqual(recovered.players, detonation.players);
  assert.deepEqual(recovered.explosions, detonation.explosions);
});

test('pauses after one second without progress and returns current state immediately on sync', () => {
  const { first, second, advance } = setup();
  first.send({ type: 'snapshot_ack', tick: 0 });
  advance(999);
  assert.equal(readSnapshot(first.last(), first.last('match_start')).tick, 1);
  first.send({ type: 'snapshot_ack', tick: 99 }); // Future ACK cannot keep the stream alive.
  first.send({ type: 'snapshot_ack', tick: 0 });
  const count = first.messages.length;
  advance(1);
  assert.equal(first.messages.length, count);
  assert.equal(second.messages.filter(([type]) => type === 'snapshot').length, 2);

  first.send({ type: 'snapshot_sync', tick: 1 });
  const current = readSnapshot(first.last(), first.last('match_start'));
  assert.equal(current.tick, 2);
  assert.equal(current.mapBaseTick, 1);
  assert.equal(current.fullTiles, undefined);
  assert.equal(current.players.length, 99);
  for (let i = 0; i <= 100; i++) advance(50);
  first.send({ type: 'snapshot_sync', tick: 2 });
  const refresh = readSnapshot(first.last(), first.last('match_start'));
  assert.equal(refresh.fullTiles, map.tiles);
  first.send({ type: 'snapshot_ack', tick: refresh.tick });
  advance(50);
  assert.equal(readSnapshot(first.last(), first.last('match_start')).fullTiles, undefined);
});

test('sync with an unchanged ACK sends one recovery frame and waits for progress', () => {
  const { first, advance } = setup();
  const start = first.last('match_start');
  first.send({ type: 'snapshot_ack', tick: 0 });
  advance(1000);
  first.send({ type: 'snapshot_sync', tick: 0 });
  const reply = readSnapshot(first.last(), start);
  assert.equal(reply.tick, 1);
  const count = first.messages.length;
  first.send({ type: 'snapshot_sync', tick: 0 });
  advance(50);
  assert.equal(first.messages.length, count);
  first.send({ type: 'snapshot_ack', tick: reply.tick });
  advance(50);
  assert.equal(readSnapshot(first.last(), start).tick, 3);
});

test('server and JavaScript reader reject a trailing non-tile byte in a full map', () => {
  assert.throws(() => new Game({ map: { ...map, tiles: map.tiles.slice(0, -1) + '\n' } }), /Invalid match map/);
  const { first } = setup();
  const frame = Uint8Array.from(first.last());
  const mapEnd = frame.length - 6;
  frame[mapEnd - 1] = 10;
  assert.equal(snapshotReader.decodeBinarySnapshot(frame.buffer, first.last('match_start')), null);
});

test('real WebSocket resumes the same player and receives the full map in its first reply', { timeout: 5000 }, async t => {
  const server = createGameServer({ map });
  t.after(() => server.close());
  const { port } = await server.listen(0);
  async function connect() {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?snapshot=binary`);
    const stream = on(ws, 'message', { signal: AbortSignal.timeout(4000) });
    await once(ws, 'open');
    return { ws, stream, send: (type, fields = {}) => ws.send(JSON.stringify({ v: 0, type, ...fields })) };
  }
  async function next(client, type) {
    for (;;) {
      const { value: [bytes, binary] } = await client.stream.next();
      if (binary && type === 'snapshot') return bytes;
      if (!binary) {
        const message = JSON.parse(bytes);
        if (message.type === type) return message;
      }
    }
  }
  const old = await connect();
  old.send('create_room', { requestId: 1, displayName: 'Tester' });
  const joined = await next(old, 'joined');
  old.send('client_ready', { ready: true });
  old.send('start_match');
  const start = await next(old, 'match_start');
  const original = readSnapshot(await next(old, 'snapshot'), start);
  const closed = once(old.ws, 'close');
  old.ws.terminate();
  await closed;
  await old.stream.return();

  const resumed = await connect();
  resumed.send('resume_match', { token: start.resumeToken });
  const resumedStart = await next(resumed, 'match_start');
  const snapshot = readSnapshot(await next(resumed, 'snapshot'), resumedStart);
  assert.equal(resumedStart.matchId, start.matchId);
  assert.equal(snapshot.fullTiles, map.tiles);
  assert.deepEqual(snapshot.players.find(p => p.playerId === joined.playerId), original.players.find(p => p.playerId === joined.playerId));
  await resumed.stream.return();
});

test('resume seats expire and ACK messages validate their counters', () => {
  const { game, first, second, connect, advance } = setup();
  const { resumeToken } = first.last('match_start');
  game.disconnect(first.client);
  game.disconnect(second.client);
  advance(30_000);
  const attempt = connect();
  attempt.send({ type: 'resume_match', token: resumeToken });
  assert.equal(attempt.last('error').code, 'MATCH_RESUME_EXPIRED');
  assert.equal(game.rooms.size, 0);
  assert.equal(game.resumeSeats.size, 0);
  for (const tick of [-1, 0.5, '1']) {
    assert.equal(decode(Buffer.from(JSON.stringify({ v: 0, type: 'snapshot_ack', tick }))).error.code, 'INVALID_MESSAGE');
  }
});

test('snapshot_sync is throttled per client and resume_match preserves movement cooldown', () => {
  const { first, connect, advance } = setup();
  const { resumeToken } = first.last('match_start');
  const beforeSync = first.messages.length;
  first.send({ type: 'snapshot_sync', tick: -1 });
  assert.equal(first.messages.length, beforeSync + 1);
  // Immediate repeat within the cooldown does not send another full map.
  first.send({ type: 'snapshot_sync', tick: -1 });
  assert.equal(first.messages.length, beforeSync + 1);
  for (let i = 0; i < 5; i++) advance(50);
  const afterCooldown = first.messages.length;
  first.send({ type: 'snapshot_sync', tick: -1 });
  assert.equal(first.messages.length, afterCooldown + 1);

  first.client.player.x = 50;
  first.client.player.y = 50;
  first.send({ type: 'input', seq: 1, move: 'right', placeBomb: false });
  advance(50);
  assert.equal(first.client.player.x, 51);
  const resumed = connect();
  resumed.send({ type: 'resume_match', token: resumeToken });
  resumed.send({ type: 'input', seq: 1, move: 'right', placeBomb: false });
  // Cooldown is 4 ticks at 5 tiles/s: next 3 ticks must not step again.
  for (let i = 0; i < 3; i++) {
    advance(50);
    assert.equal(resumed.client.player.x, 51);
  }
  advance(50);
  assert.equal(resumed.client.player.x, 52);
});
