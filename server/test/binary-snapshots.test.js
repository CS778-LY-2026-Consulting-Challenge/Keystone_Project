import assert from 'node:assert/strict';
import { on, once } from 'node:events';
import test from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { WebSocket } from 'ws';
import { Game } from '../src/game.js';
import { getMap } from '../src/maps.js';
import { createGameServer } from '../src/server.js';
import { decode } from '../src/protocol.js';
import { encodeSnapshot } from '../src/snapshot-codec.js';
import snapshotReader from '../../shared/snapshot-reader.js';

const map = { width: 100, height: 100, tiles: '+'.repeat(50) + '.'.repeat(9950) };

function readSnapshot(frame, match) {
  const bytes = frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength);
  const snapshot = snapshotReader.decodeBinarySnapshot(bytes, match);
  assert.ok(snapshot);
  return snapshot;
}

function setup({ secondBinary = true, secondCollapse = false, secondRanked = false, collapseSnapshots = false, rankedSnapshots = false, standingsSnapshots = false } = {}) {
  let now = 0;
  const game = new Game({ map, now: () => now, powerUpShare: 0, fuseMs: 3000, startRange: 1 });
  function connect(binarySnapshots = true, collapse = false, ranked = false, standings = false) {
    const messages = [];
    const client = game.connect((type, fields) => messages.push([type, fields]),
      { binarySnapshots, collapseSnapshots: collapse, rankedSnapshots: ranked, standingsSnapshots: standings, ghostDeadline: true });
    return { client, messages, send: fields => game.handle(client, fields),
      last: (type = 'snapshot') => messages.findLast(message => message[0] === type)?.[1] };
  }
  const first = connect(true, collapseSnapshots, rankedSnapshots, standingsSnapshots);
  first.send({ type: 'create_room', requestId: 1, displayName: 'First' });
  const second = connect(secondBinary, secondCollapse, secondRanked);
  second.send({ type: 'join_room', requestId: 1, displayName: 'Second', inviteCode: first.last('joined').inviteCode });
  for (const member of [first, second]) member.send({ type: 'client_ready', ready: true });
  first.send({ type: 'start_match' });
  game.tick();
  first.client.room.botControllers.clear();
  return { game, first, second, connect, advance: ms => { now += ms; game.tick(); } };
}

test('binary v2 carries collapse warnings, hole deltas, knockouts and the result after reconnect', () => {
  const { first, second, connect, advance } = setup({ collapseSnapshots: true });
  const start = first.last('match_start');
  assert.equal(start.matchDurationMs, 300_000);
  assert.equal(start.finalStageAtMs, 175_000);
  assert.equal(start.ghostPlayEndsAtMs, 240_000);
  assert.equal(first.last()[0], 2);
  assert.equal(readSnapshot(first.last(), start).remainingMs, 300_000);

  const room = first.client.room;
  const winner = room.players.find(player => player.squadId !== first.client.player.squadId);
  for (const player of room.players) Object.assign(player, { x: 1, y: 1 });
  Object.assign(winner, { x: 50, y: 50 });
  room.tick = 1099;
  advance(50);
  const warning = readSnapshot(first.last(), start);
  assert.deepEqual(warning.collapseWarning, { currentInset: 0, nextInset: 5 });
  for (const client of [first, second]) client.send({ type: 'snapshot_ack', tick: warning.tick });

  room.tick = 1199;
  advance(50);
  const result = { winnerSquadId: winner.squadId, reason: 'last_squad' };
  const last = readSnapshot(first.last(), start);
  assert.equal(last.tileChanges.get(101), '~');
  assert.equal(last.players.find(player => player.playerId === first.client.player.playerId).knockout.cause, 'collapse');
  assert.deepEqual(last.result, result);
  const legacy = readSnapshot(second.last(), second.last('match_start'));
  assert.equal(legacy.tileChanges.get(101), '#');
  assert.deepEqual(legacy.players.map(player => player.playerId), [winner.playerId]);

  const resumed = connect(true, true);
  resumed.send({ type: 'resume_match', token: start.resumeToken });
  const resumedStart = resumed.last('match_start');
  assert.equal(resumedStart.matchDurationMs, 300_000);
  assert.equal(resumedStart.finalStageAtMs, 175_000);
  assert.equal(resumedStart.ghostPlayEndsAtMs, start.ghostPlayEndsAtMs);
  assert.deepEqual(resumedStart.roster, start.roster, 'a resumed client sees the same characters');
  const recovered = readSnapshot(resumed.last(), resumedStart);
  assert.deepEqual(recovered.result, result);
  assert.equal(recovered.fullTiles[101], '~');
});

test('binary v3 preserves the recipient rank and a time-limit draw on recovery', () => {
  const { first, second, connect, advance } = setup({ secondCollapse: true, collapseSnapshots: true, rankedSnapshots: true });
  const start = first.last('match_start');
  assert.equal(first.last()[0], 3);
  assert.equal(second.last()[0], 2);
  assert.equal(readSnapshot(first.last(), start).squadRank, undefined);
  assert.equal(readSnapshot(first.last(), start).standings, undefined);
  const badActiveRank = Uint8Array.from(first.last());
  badActiveRank[badActiveRank.length - 1] = 1;
  assert.equal(snapshotReader.decodeBinarySnapshot(badActiveRank.buffer, start), null);
  const room = first.client.room;
  const homeSquad = first.client.player.squadId;
  for (const player of room.players) {
    Object.assign(player, { x: 49, y: 49, hp: player.squadId === homeSquad ? 2 : 3 });
  }
  const rival = room.players.find(player => player.squadId !== homeSquad).squadId;
  for (const player of room.players) {
    if (player.squadId !== homeSquad && player.squadId !== rival) player.hp = 1;
  }
  room.tick = 5999;
  advance(50);
  const last = readSnapshot(first.last(), start);
  assert.deepEqual(last.result, { winnerSquadId: null, reason: 'time_limit' });
  assert.equal(last.squadRank, 1);
  assert.equal(last.standings, undefined);

  // Version 2 peers receive the same draw without the rank field.
  const v2Last = readSnapshot(second.last(), second.last('match_start'));
  assert.deepEqual(v2Last.result, { winnerSquadId: null, reason: 'time_limit' });
  assert.equal(v2Last.squadRank, undefined);
  assert.equal(v2Last.standings, undefined);

  const resumed = connect(true, true, true);
  resumed.send({ type: 'resume_match', token: start.resumeToken });
  const recovered = readSnapshot(resumed.last(), resumed.last('match_start'));
  assert.deepEqual(recovered.result, last.result);
  assert.equal(recovered.squadRank, last.squadRank);
  for (const badRank of [0, start.roster.length + 1]) {
    const invalid = Uint8Array.from(resumed.last());
    invalid[invalid.length - 1] = badRank;
    assert.equal(snapshotReader.decodeBinarySnapshot(invalid.buffer, start), null);
  }
});

test('binary v4 preserves full squad standings on recovery while v3 peers stay compatible', () => {
  const { first, second, connect, advance } = setup({
    secondCollapse: true, secondRanked: true, collapseSnapshots: true, rankedSnapshots: true, standingsSnapshots: true
  });
  const start = first.last('match_start');
  assert.equal(first.last()[0], 4);
  assert.equal(second.last()[0], 3);
  assert.equal(readSnapshot(first.last(), start).standings, undefined);
  const badActiveRank = Uint8Array.from(first.last());
  badActiveRank[badActiveRank.length - 2] = 1;
  assert.equal(snapshotReader.decodeBinarySnapshot(badActiveRank.buffer, start), null);
  const badActiveStandings = Buffer.concat([first.last().subarray(0, first.last().length - 1), Buffer.from([0, 1, 1])]);
  assert.equal(snapshotReader.decodeBinarySnapshot(
    badActiveStandings.buffer.slice(badActiveStandings.byteOffset, badActiveStandings.byteOffset + badActiveStandings.byteLength), start
  ), null);
  const room = first.client.room;
  const homeSquad = first.client.player.squadId;
  for (const player of room.players) {
    Object.assign(player, { x: 49, y: 49, hp: player.squadId === homeSquad ? 2 : 3 });
  }
  const rival = room.players.find(player => player.squadId !== homeSquad).squadId;
  for (const player of room.players) {
    if (player.squadId !== homeSquad && player.squadId !== rival) player.hp = 1;
  }
  room.tick = 5999;
  advance(50);
  const last = readSnapshot(first.last(), start);
  assert.deepEqual(last.result, { winnerSquadId: null, reason: 'time_limit' });
  assert.equal(last.squadRank, 1);
  assert.equal(last.standings.length, 33);
  assert.ok(last.standings.every(entry => entry.rank === 1));

  const v3Last = readSnapshot(second.last(), second.last('match_start'));
  assert.deepEqual(v3Last.result, last.result);
  assert.equal(v3Last.squadRank, 1);
  assert.equal(v3Last.standings, undefined);

  const resumed = connect(true, true, true, true);
  resumed.send({ type: 'resume_match', token: start.resumeToken });
  const recovered = readSnapshot(resumed.last(), resumed.last('match_start'));
  assert.deepEqual(recovered.standings, last.standings);

  const decodeBuf = (buf) => snapshotReader.decodeBinarySnapshot(buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength), start);
  const finalFrame = resumed.last();
  const standingsStart = finalFrame.length - 1 - last.standings.length * 2;
  // Finished v4 frame with standingCount = 0 and no standings entries hits the !standingCount check.
  const missingStandings = Buffer.concat([finalFrame.subarray(0, standingsStart), Buffer.from([0])]);
  assert.equal(decodeBuf(missingStandings), null);
  // Duplicate squadId in standings.
  const duplicateSquad = Buffer.from(finalFrame);
  duplicateSquad[standingsStart + 2] = duplicateSquad[standingsStart];
  assert.equal(decodeBuf(duplicateSquad), null);
  // Out-of-range memberSlot in standings.
  const badSlot = Buffer.from(finalFrame);
  badSlot[standingsStart] = start.roster.length;
  assert.equal(decodeBuf(badSlot), null);
  // Zero and out-of-range entryRank in standings.
  for (const badEntryRank of [0, start.roster.length + 1]) {
    const badRank = Buffer.from(finalFrame);
    badRank[standingsStart + 1] = badEntryRank;
    assert.equal(decodeBuf(badRank), null);
  }
  // Encoding a v4 snapshot fails fast if a standing's squadId is absent from players.
  assert.throws(() => encodeSnapshot({
    tick: 1, ackSeq: 0, players: [room.players[0]], remainingMs: 0, finalStage: true, collapseWarning: null,
    result: { winnerSquadId: room.players[0].squadId, reason: 'last_squad' }, squadRank: 1,
    standings: [{ squadId: 999999999, rank: 1 }],
  }, room.rosterSlots, { baseTick: 0, changes: [] }, undefined, undefined, 4), /Invalid snapshot standing/);
});

test('binary snapshot reader rejects malformed v2 trailers, truncated frames and v1 collapse data', () => {
  const { first, second, advance } = setup({ collapseSnapshots: true });
  const startV2 = first.last('match_start');
  const startV1 = second.last('match_start');
  first.send({ type: 'snapshot_ack', tick: 0 });
  second.send({ type: 'snapshot_ack', tick: 0 });
  advance(50);

  const validV2 = first.last();
  assert.equal(validV2.length, 634);
  const decodeRaw = (buf, match) => snapshotReader.decodeBinarySnapshot(buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength), match);
  assert.ok(decodeRaw(validV2, startV2));

  // Truncated v2 frame shorter than header + map + entity + 11-byte match state trailer.
  assert.equal(decodeRaw(validV2.subarray(0, validV2.length - 1), startV2), null);

  // Invalid finalStage (> 1), invalid reason (> 3), invalid winnerSlot and invalid warning insets.
  const mutate = (offsetFromEnd, fn) => {
    const copy = Buffer.from(validV2);
    fn(copy, copy.length - offsetFromEnd);
    return decodeRaw(copy, startV2);
  };
  assert.equal(mutate(3, (b, o) => b.writeUInt8(2, o)), null); // finalStage = 2
  assert.equal(mutate(2, (b, o) => b.writeUInt8(4, o)), null); // reason = 4
  assert.equal(mutate(1, (b, o) => b.writeUInt8(0, o)), null); // winnerSlot = 0 while reason = 0
  assert.equal(mutate(2, (b, o) => { b.writeUInt8(1, o); b.writeUInt8(255, o + 1); }), null); // last_squad without winner
  assert.equal(mutate(7, (b, o) => b.writeUInt16LE(5, o)), null); // currentInset = 5 while nextInset = 0
  assert.equal(mutate(7, (b, o) => { b.writeUInt16LE(5, o); b.writeUInt16LE(5, o + 2); }), null); // currentInset >= nextInset
  assert.equal(mutate(5, (b, o) => b.writeUInt16LE(50, o)), null); // nextInset * 2 >= map width

  // Version 1 must reject '~' in full map and delta frames.
  const fullV1 = Buffer.from(second.messages.find(m => m[0] === 'snapshot')[1]);
  const fullTilesOffset = 14 + fullV1[13] * 6 + 9;
  fullV1[fullTilesOffset] = '~'.charCodeAt(0);
  assert.equal(decodeRaw(fullV1, startV1), null);
});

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

test('real WebSocket resumes as a ghost, receives the full map and can place a bomb', { timeout: 5000 }, async t => {
  const server = createGameServer({ map });
  let now = 0;
  server.game.now = () => now;
  server.game.configureGhosts({ ghostsEnabled: true });
  t.after(() => server.close());
  const { port } = await server.listen(0);
  async function connect() {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?snapshot=binary-v2&ghosts=1`);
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
  assert.equal(start.ghostControls, true);
  assert.equal(start.ghostsEnabled, true);
  const room = server.game.rooms.get(joined.inviteCode);
  room.botControllers.clear();
  const original = readSnapshot(await next(old, 'snapshot'), start);
  const [seat] = room.members;
  const closed = once(old.ws, 'close');
  old.ws.terminate();
  await closed;
  await old.stream.return();
  while (seat.connected) await delay(1, undefined, { signal: t.signal });
  now += 10_000;

  const resumed = await connect();
  resumed.send('resume_match', { token: start.resumeToken });
  const resumedStart = await next(resumed, 'match_start');
  const ghosts = await next(resumed, 'ghost_state');
  assert.deepEqual(ghosts.players, [{ playerId: joined.playerId, mode: 'ghost', wasGhost: true, disconnected: true }]);
  const snapshot = readSnapshot(await next(resumed, 'snapshot'), resumedStart);
  assert.equal(resumedStart.matchId, start.matchId);
  assert.equal(snapshot.fullTiles, map.tiles);
  const previous = original.players.find(p => p.playerId === joined.playerId);
  const { knockout, ...player } = snapshot.players.find(p => p.playerId === joined.playerId);
  assert.deepEqual(player, { ...previous, hp: 0 });
  assert.equal(knockout.cause, 'collapse'); // Legacy non-bomb encoding. ghost_state has the actual reason.
  resumed.send('knockout_choice', { choice: 'ghost' });
  assert.equal((await next(resumed, 'error')).code, 'INVALID_ACTION');
  resumed.send('input', { seq: 1, move: 'none', placeBomb: true });
  const placed = await next(resumed, 'ghost_state');
  assert.equal(placed.players[0].lastBombAtMs, placed.tick * 50);
  const after = readSnapshot(await next(resumed, 'snapshot'), resumedStart);
  assert.equal(after.ackSeq, 1);
  assert.ok(after.bombs.some(bomb => bomb.x === player.x && bomb.y === player.y));
  resumed.send('knockout_choice', { choice: 'spectate' });
  const spectating = await next(resumed, 'ghost_state');
  assert.equal(spectating.players[0].mode, 'spectating');
  assert.equal(spectating.players[0].wasGhost, true);
  assert.equal(readSnapshot(await next(resumed, 'snapshot'), resumedStart).bombs.length, 1);
  resumed.send('knockout_choice', { choice: 'ghost' });
  const returned = await next(resumed, 'ghost_state');
  assert.equal(returned.players[0].mode, 'ghost');
  assert.equal(returned.players[0].lastBombAtMs, placed.players[0].lastBombAtMs);
  const left = once(resumed.ws, 'close');
  resumed.ws.close(4001);
  await left;
  await resumed.stream.return();

  const rejoin = await connect();
  rejoin.send('resume_match', { token: start.resumeToken });
  assert.equal((await next(rejoin, 'error')).code, 'MATCH_RESUME_EXPIRED');
  await rejoin.stream.return();
});

test('binary v6 carries healing tile cooldowns after the power-ups', () => {
  const { first } = setup();
  const room = first.client.room;
  const start = { ...first.last('match_start'), map };
  const powerUps = { bombs: 2, range: 3, speed: 1, kick: true, shield: false, remote: false, pierce: true, bombPass: true, throwGlove: true, fastFuse: true };
  const players = room.players.map((player, index) => (index === 0 ? { ...player, powerUps } : player));
  const snapshot = { tick: 7, ackSeq: 0, players, remainingMs: 1000, finalStage: false,
    collapseWarning: null, result: null, healCooldowns: [{ x: 15, y: 15, remainingMs: 20_000 }, { x: 99, y: 2, remainingMs: 1 }] };
  const encode = (fields, version) => encodeSnapshot({ ...snapshot, ...fields }, room.rosterSlots, { baseTick: 7, changes: [] },
    undefined, undefined, version);
  const frame = encode({}, 6);
  assert.equal(frame[0], 6);
  const read = readSnapshot(frame, start);
  assert.deepEqual(read.healCooldowns, snapshot.healCooldowns);
  assert.deepEqual(read.players.find(player => player.playerId === players[0].playerId).powerUps, powerUps);
  // v5 frames are the v6 frame without its heal section, and carry no cooldowns.
  const v5 = encode({}, 5);
  assert.equal(frame.length, v5.length + 2 + 12);
  assert.equal(readSnapshot(v5, start).healCooldowns, undefined);
  assert.deepEqual(readSnapshot(v5, start).players.find(player => player.playerId === players[0].playerId).powerUps, powerUps);
  assert.deepEqual(readSnapshot(encode({ healCooldowns: [] }, 6), start).healCooldowns, []);
  // A cooldown off the map, or one already over, is refused.
  for (const healCooldowns of [[{ x: 100, y: 0, remainingMs: 5 }], [{ x: 1, y: 1, remainingMs: 0 }]]) {
    const bad = encode({ healCooldowns }, 6);
    assert.equal(snapshotReader.decodeBinarySnapshot(bad.buffer.slice(bad.byteOffset, bad.byteOffset + bad.length), start), null);
  }
});

test('real WebSocket negotiates binary v6, v4, v3 and v2 by query params', { timeout: 5000 }, async t => {
  const server = createGameServer({ map });
  t.after(() => server.close());
  const { port } = await server.listen(0);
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
      if (!binary) {
        const message = JSON.parse(bytes);
        if (message.type === type) return message;
      }
    }
  }
  const healing = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1');
  healing.send('create_room', { requestId: 1, displayName: 'Healing' });
  await next(healing, 'joined');
  healing.send('client_ready', { ready: true });
  await next(healing, 'lobby_state');
  healing.send('start_match');
  const healingStart = await next(healing, 'match_start');
  assert.equal(healingStart.healCooldownMs, 20_000);
  const healingFrame = await next(healing, 'snapshot');
  assert.equal(healingFrame[0], 6);
  assert.deepEqual(readSnapshot(healingFrame, healingStart).healCooldowns, []);
  // heal=1 needs powerUps=1 too, so this client still gets version 4.
  const standings = await connect('snapshot=binary-v2&squadRank=1&standings=1&heal=1');
  standings.send('create_room', { requestId: 1, displayName: 'Standings' });
  const joined = await next(standings, 'joined');
  const ranked = await connect('snapshot=binary-v2&squadRank=1');
  ranked.send('join_room', { requestId: 1, displayName: 'Ranked', inviteCode: joined.inviteCode });
  await next(ranked, 'joined');
  const plainV2 = await connect('snapshot=binary-v2');
  plainV2.send('join_room', { requestId: 1, displayName: 'PlainV2', inviteCode: joined.inviteCode });
  await next(plainV2, 'joined');
  for (const client of [standings, ranked, plainV2]) client.send('client_ready', { ready: true });
  for (;;) {
    const state = await next(standings, 'lobby_state');
    if (state.squadMembers.length === 3 && state.squadMembers.every(member => member.ready)) break;
  }
  standings.send('start_match');
  const standingsStart = await next(standings, 'match_start');
  const rankedStart = await next(ranked, 'match_start');
  const v2Start = await next(plainV2, 'match_start');
  const standingsFrame = await next(standings, 'snapshot');
  const rankedFrame = await next(ranked, 'snapshot');
  const v2Frame = await next(plainV2, 'snapshot');
  assert.equal(standingsFrame[0], 4);
  assert.equal(rankedFrame[0], 3);
  assert.equal(v2Frame[0], 2);
  assert.equal(readSnapshot(standingsFrame, standingsStart).standings, undefined);
  assert.equal(readSnapshot(rankedFrame, rankedStart).squadRank, undefined);
  assert.equal(readSnapshot(v2Frame, v2Start).squadRank, undefined);
  await Promise.all([healing.stream.return(), standings.stream.return(), ranked.stream.return(), plainV2.stream.return()]);
});

test('real WebSocket negotiates coastline collapse only when every human in the room opts in', async (t) => {
  const server = createGameServer({ map: getMap('island'), countdownMs: 5000 });
  const { port } = await server.listen(0);
  t.after(() => server.close());
  async function connect(query) {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?${query}`);
    t.after(() => ws.terminate());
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
  // Solo room with collapseShape=1 gets coastline collapse.
  const modern = await connect('snapshot=binary-v2&squadRank=1&collapseShape=1&symmetricFinal=1');
  modern.send('create_room', { requestId: 1, displayName: 'Modern' });
  await next(modern, 'joined');
  modern.send('client_ready', { ready: true });
  modern.send('start_match');
  const modernStart = await next(modern, 'match_start');
  assert.equal(modernStart.collapseShape, 'coastline');
  assert.equal(modernStart.symmetricFinal, true);

  // Mixed room (one modern + one legacy client without collapseShape=1) falls back to rectangular collapse.
  const host = await connect('snapshot=binary-v2&squadRank=1&collapseShape=1');
  host.send('create_room', { requestId: 1, displayName: 'Host' });
  const joined = await next(host, 'joined');
  const legacy = await connect('snapshot=binary-v2&squadRank=1');
  legacy.send('join_room', { requestId: 1, displayName: 'Legacy', inviteCode: joined.inviteCode });
  await next(legacy, 'joined');
  for (const client of [host, legacy]) client.send('client_ready', { ready: true });
  for (;;) {
    const state = await next(host, 'lobby_state');
    if (state.squadMembers.length === 2 && state.squadMembers.every(member => member.ready)) break;
  }
  host.send('start_match');
  const hostStart = await next(host, 'match_start');
  const legacyStart = await next(legacy, 'match_start');
  assert.equal(hostStart.collapseShape, undefined);
  assert.equal(legacyStart.collapseShape, undefined);
  await Promise.all([modern.stream.return(), host.stream.return(), legacy.stream.return()]);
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

test('snapshot_sync is throttled per client and replacing a live socket preserves health', () => {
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
  for (let i = 0; i < 5; i++) advance(50);
  assert.equal(resumed.client.player.x, 52);
  assert.equal(resumed.client.player.hp, 3);
  assert.equal(resumed.client.player.ghostMode, undefined);
  assert.equal(resumed.client.ackSeq, 1);
});

test('resuming during grace preserves the living player and discards input from the dropped socket', () => {
  const { game, first, connect, advance } = setup({ collapseSnapshots: true });
  const start = first.last('match_start');
  const { player } = first.client;
  Object.assign(player, { x: 50, y: 50, hp: 2 });
  first.send({ type: 'input', seq: 10, move: 'right', placeBomb: true });
  game.disconnect(first.client);
  advance(9_999);

  const resumed = connect(true, true);
  resumed.send({ type: 'resume_match', token: start.resumeToken });
  const recovered = readSnapshot(resumed.last(), resumed.last('match_start'));
  assert.equal(recovered.ackSeq, 0);
  assert.equal(recovered.bombs.length, 0);
  assert.deepEqual(recovered.players.find(entry => entry.playerId === player.playerId), {
    playerId: player.playerId, squadId: player.squadId, x: 50, y: 50, facing: 'down', hp: 2, invulnerableUntilMs: 0
  });
  advance(1);
  assert.equal(player.hp, 2);
  resumed.send({ type: 'input', seq: 1, move: 'right' });
  advance(50);
  assert.equal(player.x, 51);
});
