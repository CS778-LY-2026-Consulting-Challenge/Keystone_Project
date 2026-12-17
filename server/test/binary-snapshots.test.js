import assert from 'node:assert/strict';
import { on, once } from 'node:events';
import test from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { WebSocket } from 'ws';
import { BotController } from '../src/bots.js';
import { Game } from '../src/game.js';
import { getMap } from '../src/maps.js';
import { createGameServer } from '../src/server.js';
import { decode } from '../src/protocol.js';
import { encodeAoiSnapshot, encodeAoiTick, encodeSnapshot } from '../src/snapshot-codec.js';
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
  assert.equal(start.matchDurationMs, 180_000);
  assert.equal(start.finalStageAtMs, 144_000);
  assert.equal(start.ghostPlayEndsAtMs, 120_000);
  assert.equal(first.last()[0], 2);
  assert.equal(readSnapshot(first.last(), start).remainingMs, 180_000);

  const room = first.client.room;
  const winner = room.players.find(player => player.squadId !== first.client.player.squadId);
  for (const player of room.players) Object.assign(player, { x: 1, y: 1 });
  Object.assign(winner, { x: 50, y: 50 });
  room.tick = 799;
  advance(50);
  const warning = readSnapshot(first.last(), start);
  assert.deepEqual(warning.collapseWarning, { currentInset: 0, nextInset: 5 });
  for (const client of [first, second]) client.send({ type: 'snapshot_ack', tick: warning.tick });

  room.tick = 899;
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
  assert.equal(resumedStart.matchDurationMs, 180_000);
  assert.equal(resumedStart.finalStageAtMs, 144_000);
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

// Binary version 9 (#366): only what is near each player.
const V7 = { binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true, standingsSnapshots: true,
  powerUpSnapshots: true, bombPassSnapshots: true, fastFuseSnapshots: true, healSnapshots: true, curseSnapshots: true };
const V9 = { ...V7, aoiSnapshots: true };

// Two humans in one squad, then bots. first gets version 9, second whatever secondOptions ask for.
function aoiSetup({ rivals = false, secondOptions = V7, gameOptions = {}, matchMap = map, ghostsEnabled } = {}) {
  let now = 0;
  const game = new Game({ map: matchMap, now: () => now, powerUpShare: 0, fuseMs: 3000, startRange: 1, ...gameOptions });
  function connect(options) {
    const messages = [];
    const client = game.connect((type, fields) => messages.push([type, fields]), options);
    return { client, messages, send: fields => game.handle(client, fields),
      last: (type = 'snapshot') => messages.findLast(message => message[0] === type)?.[1],
      all: (type = 'snapshot') => messages.filter(message => message[0] === type).map(message => message[1]) };
  }
  if (ghostsEnabled !== undefined) game.configureGhosts({ ghostsEnabled });
  const first = connect(ghostsEnabled === undefined ? V9 : { ...V9, ghostControls: true, ghostDeadline: true });
  first.send({ type: 'create_room', requestId: 1, displayName: 'First' });
  const second = connect(secondOptions);
  second.send({ type: 'join_room', requestId: 1, displayName: 'Second', inviteCode: first.last('joined').inviteCode });
  if (rivals) second.send({ type: 'switch_squad', squadId: [...first.client.room.squads.keys()][1] });
  for (const member of [first, second]) member.send({ type: 'client_ready', ready: true });
  first.send({ type: 'start_match' });
  game.tick();
  const room = first.client.room;
  room.botControllers.clear();
  const start = first.last('match_start');
  const read = (member = first) => readSnapshot(member.last(), member === first ? start : member.last('match_start'));
  const ack = (member, tick = read(member).tick) => member.send({ type: 'snapshot_ack', tick });
  return { game, room, first, second, connect, start, read, ack,
    advance: (ms = 50) => { now += ms; game.tick(); }, setNow: ms => { now = ms; } };
}

const ids = snapshot => snapshot.players.map(player => player.playerId).sort((a, b) => a - b);
const sorted = list => [...list].sort((a, b) => a - b);

test('binary v9 round trip: alive mask, compact bombs, relative explosion cells, short combat states and the trailer', () => {
  const rosterSlots = new Map([10, 11, 12, 13, 14, 15, 16, 17, 18].map((playerId, slot) => [playerId, slot]));
  const players = [...rosterSlots.keys()].map((playerId, slot) => ({ playerId, squadId: 1 + (slot % 3), x: slot, y: 2,
    facing: 'left', hp: 3, invulnerableUntilMs: 0 }));
  players[2] = { ...players[2], hp: 2, invulnerableUntilMs: 1350,
    powerUps: { bombs: 2, range: 3, speed: 0, kick: false, shield: true, remote: false, pierce: true, bombPass: false,
      throwGlove: false, fastFuse: true }, curse: { type: 'slow', remainingMs: 900 } };
  players[5] = { ...players[5], hp: 0, knockout: { cause: 'bomb', tick: 19, bombId: 4, ownerPlayerId: 12, ownerSquadId: 3 } };
  players[8] = { ...players[8], hp: 0, knockout: { cause: 'collapse', tick: 3 } };
  const bombs = [{ bombId: 4, x: 3, y: 3, range: 3, pierce: true, fuseMs: 1200, detonateAtMs: 1500 },
    { bombId: 9, x: 90, y: 90, range: 1, pierce: false, fuseMs: 2000, detonateAtMs: 2900 }];
  const explosion = { explosionId: 2, x: 5, y: 5, endsAtMs: 1250,
    cells: [{ x: 5, y: 5 }, { x: 4, y: 5 }, { x: 3, y: 5 }, { x: 5, y: 7 }] };
  const shared = encodeAoiTick(players, rosterSlots, bombs, [explosion], 1000, 650);
  const match = { matchId: 'match', roster: players.map(({ playerId, squadId }) => ({ playerId, squadId })), map };
  const snapshot = { tick: 20, ackSeq: 7, players, remainingMs: 299_000, finalStage: false, collapseWarning: null,
    result: null, healCooldowns: [{ x: 4, y: 4, remainingMs: 2000 }] };
  const frame = encodeAoiSnapshot(snapshot, rosterSlots, { baseTick: 18, changes: [[9999, '~'], [1, 'r']] }, 10_000, shared,
    { fullEntityState: true, slots: [2, 5, 8], knockoutSlots: [5], bombIndexes: [0], explosionIndexes: [0] });
  // Header 15, mask 2, players 18, map 7 + 6, bombs 2 + 13, explosion 2 + 13 + 8, states 2 + 4 + 13 (the client has
  // player 18's knockout record already), match state 11, rank 1, standings 1, power-ups 6, healing 8 and curses 5.
  assert.equal(frame.length, 137);
  assert.equal(frame[0], 9);
  const read = snapshotReader.decodeBinarySnapshot(frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.length), match);
  assert.deepEqual({ ...read, players: undefined }, { type: 'snapshot', matchId: 'match', tick: 20, ackSeq: 7, players: undefined,
    bombs: [{ bombId: 4, x: 3, y: 3, fuseRemainingMs: 500, fuseDurationMs: 1200, blastRange: 3, pierce: true }],
    explosions: [{ explosionId: 2, x: 5, y: 5, remainingMs: 250, durationMs: 650, cells: explosion.cells }],
    mapBaseTick: 18, aoi: true, fullEntityState: true, aliveMask: Uint8Array.of(0xdf, 0), aliveIds: [10, 11, 12, 13, 14, 16, 17], aliveCount: 7,
    tileChanges: new Map([[9999, '~'], [1, 'r']]), remainingMs: 299_000, finalStage: false,
    healCooldowns: [{ x: 4, y: 4, remainingMs: 2000 }] });
  assert.deepEqual(read.players, [
    { playerId: 12, squadId: 3, x: 2, y: 2, facing: 'left', hp: 2, invulnerableUntilMs: 1350, powerUps: players[2].powerUps,
      curse: { type: 'slow', remainingMs: 900 } },
    { playerId: 15, squadId: 3, x: 5, y: 2, facing: 'left', hp: 0, invulnerableUntilMs: 0, knockout: players[5].knockout },
    { playerId: 18, squadId: 3, x: 8, y: 2, facing: 'left', hp: 0, invulnerableUntilMs: 0 }]);
  // The client fills in the knockout records it keeps.
  const kept = { players: new Map(), explosions: new Map(), knockouts: new Map([[18, players[8].knockout]]) };
  assert.deepEqual(snapshotReader.keepAoiEntities(kept, { ...read, fullEntityState: false }, { squadId: 1 }).players[2].knockout,
    players[8].knockout);

  const decode = bytes => snapshotReader.decodeBinarySnapshot(bytes.buffer.slice(0), match);
  const broken = (at, value) => { const bytes = Uint8Array.from(frame); bytes[at] = value; return decode(bytes); };
  assert.equal(broken(13, 3), null, 'result flag without result');
  assert.equal(broken(13, 9), null, 'reserved flag bit');
  assert.equal(broken(16, 0x02), null, 'mask bit past the roster');
  assert.equal(broken(15, 0xff ^ 0x04), null, 'a living player with a combat state missing from the mask');
  assert.equal(broken(15, 0xff), null, 'a knockout record for a player the mask lists alive');
  assert.equal(broken(15 + 2 + 18 + 7 + 6 + 2 + 12, 0x80 | 3), null, 'reserved bomb bit');
  assert.equal(decode(Uint8Array.from(frame.subarray(0, frame.length - 1))), null, 'truncated');

  // The size in shared/binary-snapshots.md: 99 players, nothing changed, only the recipient's player.
  const slots99 = new Map(Array.from({ length: 99 }, (_, slot) => [slot + 1, slot]));
  const everyone = [...slots99.keys()].map(playerId => ({ playerId, squadId: 1, x: 0, y: 0, facing: 'up', hp: 3,
    invulnerableUntilMs: 0 }));
  const lone = encodeAoiSnapshot({ ...snapshot, players: everyone, healCooldowns: [] }, slots99, { baseTick: 19, changes: [] },
    10_000, encodeAoiTick(everyone, slots99, [], [], 1000, 650),
    { fullEntityState: false, slots: [0], knockoutSlots: [], bombIndexes: [], explosionIndexes: [] });
  assert.equal(lone.length, 64);
});

test('binary v9 rejects empty and missing-recipient frames before replacing cached entities', () => {
  const match = { map, roster: [{ playerId: 10, squadId: 1 }, { playerId: 11, squadId: 2 }] };
  // One mask byte, empty map delta and combat sections, no winner or optional records.
  const empty = new Uint8Array(46);
  empty[0] = 9;
  empty[13] = 1;
  empty[15] = 3;
  empty[39] = 255;
  assert.equal(snapshotReader.decodeBinarySnapshot(empty.buffer, match), null);

  const frame = new Uint8Array(52);
  frame.set(empty.subarray(0, 16));
  frame[14] = 1;
  frame.set(empty.subarray(16), 22);
  const kept = {};
  const local = snapshotReader.decodeBinarySnapshot(frame.buffer, match, 10);
  assert.ok(snapshotReader.keepAoiEntities(kept, local, { localPlayerId: 10 }));
  const before = structuredClone(kept);
  frame[16] = 1; // The mask still lists both, but only the rival has a record.
  assert.equal(snapshotReader.decodeBinarySnapshot(frame.buffer, match, 10), null);
  const rival = snapshotReader.decodeBinarySnapshot(frame.buffer, match);
  assert.deepEqual(ids(rival), [11]);
  assert.equal(snapshotReader.keepAoiEntities(kept, rival, { localPlayerId: 10 }), null);
  assert.equal(snapshotReader.keepAoiEntities(kept, { ...rival, players: [] }), null);
  assert.deepEqual(kept, before);
});

test('binary v9 includes both rivals when the island camera clamps to the left edge', () => {
  const { first, second, read, advance } = aoiSetup({ rivals: true, secondOptions: V9, matchMap: getMap('island') });
  const a = first.client.player, b = second.client.player;
  assert.notEqual(a.squadId, b.squadId);
  Object.assign(a, { x: 4, y: 50 });
  Object.assign(b, { x: 27, y: 50 });
  advance();
  for (const member of [first, second]) {
    const frame = read(member);
    assert.ok(frame.aoi);
    assert.ok(ids(frame).includes(a.playerId) && ids(frame).includes(b.playerId));
  }
});

test('binary v9 sends the players near the focal point, squadmates at 4 Hz and the local player always', () => {
  const { room, first, second, read, ack, advance } = aoiSetup();
  const me = first.client.player;
  const mate = second.client.player;
  const [near, edge, far] = room.players.filter(player => player.squadId !== me.squadId);
  const squadBot = room.players.find(player => player.squadId === me.squadId && player !== me && player !== mate);
  for (const player of room.players) Object.assign(player, { x: 90, y: 90 });
  Object.assign(me, { x: 10, y: 10 });
  Object.assign(near, { x: 12, y: 11 });
  Object.assign(edge, { x: 39, y: 26 }); // 24 and 16 tiles from the clamped center (15, 10).
  Object.assign(far, { x: 40, y: 10 }); // One tile beyond the right edge.
  Object.assign(mate, { x: 80, y: 80 });
  assert.equal(read().fullEntityState, true);
  assert.ok(ids(read()).includes(mate.playerId) && ids(read()).includes(squadBot.playerId),
    'the first frame has every squadmate, wherever they are');
  ack(first);
  advance();
  const frame = read();
  assert.equal(frame.tick, 1);
  assert.equal(frame.fullEntityState, false);
  assert.deepEqual(ids(frame), sorted([me.playerId, near.playerId, edge.playerId]));
  assert.equal(frame.aliveCount, 99);
  assert.equal(frame.aliveIds.length, 99);
  // The v7 squadmate still gets everyone.
  assert.equal(readSnapshot(second.last(), second.last('match_start')).players.length, 99);
  for (let tick = 2; tick <= 5; tick++) {
    ack(first);
    advance();
  }
  assert.equal(read().tick, 5);
  assert.deepEqual(ids(read()), sorted([me.playerId, near.playerId, edge.playerId, mate.playerId, squadBot.playerId]));
  ack(first);
  advance();
  assert.deepEqual(ids(read()), sorted([me.playerId, near.playerId, edge.playerId]));
  // keepAoiEntities keeps the squadmates between their updates, and drops rivals who leave.
  const kept = {};
  const view = frame => snapshotReader.keepAoiEntities(kept, frame, { squadId: me.squadId });
  view(read());
  Object.assign(near, { x: 60, y: 60 });
  ack(first);
  advance();
  assert.deepEqual(ids(view(read())), sorted([me.playerId, edge.playerId]), 'rival out, squadmates not yet seen');
  for (let tick = 0; tick < 3; tick++) {
    ack(first);
    advance();
  }
  assert.equal(read().tick % 5, 0);
  view(read());
  ack(first);
  advance();
  assert.deepEqual(ids(view(read())), sorted([me.playerId, edge.playerId, mate.playerId, squadBot.playerId]));
});

test('binary v9 sends knockouts until acknowledged: in view, on entering view, and anywhere when credited', () => {
  const { room, first, read, ack, advance } = aoiSetup();
  const me = first.client.player;
  const [inView, credited, stranger] = room.players.filter(player => player.squadId !== me.squadId);
  // Squadmates come every fifth tick wherever they are. Leave them out here.
  const ids = snapshot => snapshot.players.filter(player => player.squadId !== me.squadId || player === snapshot.players
    .find(entry => entry.playerId === me.playerId)).map(player => player.playerId).sort((a, b) => a - b);
  for (const player of room.players) Object.assign(player, { x: 90, y: 90 });
  Object.assign(me, { x: 10, y: 10 });
  Object.assign(inView, { x: 12, y: 10 });
  Object.assign(credited, { x: 50, y: 10 });
  Object.assign(stranger, { x: 40, y: 10 });
  ack(first);
  advance();
  const knockOut = (player, fields = {}) => Object.assign(player, { hp: 0, knockout: { cause: 'collapse', tick: room.tick, ...fields } });
  knockOut(inView);
  knockOut(credited, { cause: 'bomb', bombId: 3, ownerPlayerId: me.playerId, ownerSquadId: me.squadId });
  knockOut(stranger);
  advance();
  const first1 = read();
  assert.deepEqual(ids(first1), sorted([me.playerId, inView.playerId, credited.playerId]));
  assert.equal(first1.players.find(player => player.playerId === credited.playerId).knockout.ownerPlayerId, me.playerId);
  assert.equal(first1.aliveCount, 96);
  advance();
  assert.deepEqual(ids(read()), ids(first1), 'repeated until the client acknowledges a frame with them');
  ack(first);
  advance();
  assert.deepEqual(ids(read()), [me.playerId]);
  // The stranger's marker comes into view once.
  me.x = 25;
  advance();
  assert.deepEqual(ids(read()), sorted([me.playerId, stranger.playerId]));
  ack(first);
  advance();
  assert.deepEqual(ids(read()), [me.playerId]);
  me.x = 26;
  advance();
  assert.deepEqual(ids(read()), [me.playerId], 'a marker the client has is not sent again');
});

test('binary v9 sends a player knocked out while invulnerable with no invulnerability', () => {
  const { room, first, read, ack, advance } = aoiSetup();
  const me = first.client.player;
  const rival = room.players.find(player => player.squadId !== me.squadId);
  Object.assign(rival, { x: me.x, y: me.y, hp: 0, invulnerableUntilMs: room.tick * 50 + 400,
    knockout: { cause: 'collapse', tick: room.tick } });
  ack(first);
  advance();
  const frame = read();
  assert.deepEqual(frame.players.find(player => player.playerId === rival.playerId),
    { playerId: rival.playerId, squadId: rival.squadId, x: me.x, y: me.y, facing: rival.facing, hp: 0, invulnerableUntilMs: 0,
      knockout: { cause: 'collapse', tick: room.tick - 1 } });
});

test('binary v9 sends explosions as they start, bombs with range and pierce, and the client plays explosions out', () => {
  const { room, first, second, read, ack, advance } = aoiSetup();
  const me = first.client.player;
  for (const player of room.players) Object.assign(player, { x: 90, y: 90 });
  Object.assign(me, { x: 10, y: 10, blastRange: 3, pierce: true });
  ack(first);
  first.send({ type: 'input', seq: 1, move: 'none', placeBomb: true });
  advance();
  assert.deepEqual(read().bombs, [{ bombId: 1, x: 10, y: 10, fuseRemainingMs: 3000, fuseDurationMs: 3000, blastRange: 3, pierce: true }]);
  // A far bomb is left out.
  room.combat.placeBomb(room.players.find(player => player.squadId !== me.squadId), room.tick);
  me.x = 12;
  ack(first);
  advance();
  assert.equal(read().bombs.length, 1);
  room.combat.bombs.get(10 * 100 + 10).detonateAtMs = room.tick * 50 + 50;
  advance();
  const blast = read();
  const legacy = readSnapshot(second.last(), second.last('match_start'));
  assert.deepEqual(blast.explosions, legacy.explosions.filter(explosion => explosion.explosionId === 1));
  assert.equal(blast.explosions[0].remainingMs, 650);
  const kept = {};
  const view = frame => snapshotReader.keepAoiEntities(kept, frame, { squadId: me.squadId });
  assert.equal(view(blast).explosions.length, 1);
  advance();
  assert.equal(read().explosions.length, 1, 'repeated until acknowledged');
  ack(first);
  advance();
  assert.deepEqual(read().explosions, []);
  assert.deepEqual(view(read()).explosions.map(explosion => explosion.remainingMs), [550]);
  for (let tick = 0; tick < 11; tick++) {
    ack(first);
    advance();
    view(read());
  }
  assert.deepEqual(view(read()).explosions, [], 'gone once its time runs out');
});

test('binary v9 follows a living squadmate immediately when ghosts are disabled', () => {
  const { room, first, read, advance } = aoiSetup({ ghostsEnabled: false });
  const me = first.client.player;
  Object.assign(me, { hp: 0, knockout: { cause: 'collapse', tick: room.tick } });
  advance();
  assert.equal(first.last('ghost_state').players.find(player => player.playerId === me.playerId).mode, 'spectating');
  const mates = room.players.filter(player => player.squadId === me.squadId && player.hp > 0);
  assert.equal(first.client.aoiFocusId, Math.min(...mates.map(player => player.playerId)));
  assert.equal(read().fullEntityState, true);
});

test('binary v9 keeps local focus while choosing, then follows the default spectator view and spectate_target', () => {
  const { room, first, second, read, ack, advance } = aoiSetup({ ghostsEnabled: true });
  const me = first.client.player;
  const mate = second.client.player;
  const [rival, nearMate, nearby] = room.players.filter(player => player.squadId !== me.squadId);
  for (const player of room.players) Object.assign(player, { x: 90, y: 90 });
  Object.assign(me, { x: 10, y: 10 });
  Object.assign(mate, { x: 50, y: 50 });
  Object.assign(nearMate, { x: 53, y: 50 });
  Object.assign(rival, { x: 10, y: 80 });
  Object.assign(nearby, { x: 11, y: 10 });
  room.combat.placeBomb(nearby, room.tick);
  const squadBot = room.players.find(player => player.squadId === me.squadId && player !== me && player !== mate);
  // Either squadmate can have the lower ID, so both stand next to nearMate.
  Object.assign(squadBot, { x: 52, y: 50 });
  ack(first);
  advance();
  Object.assign(me, { hp: 0, knockout: { cause: 'collapse', tick: room.tick } });
  advance();
  const choosing = read();
  assert.equal(me.ghostMode, 'choosing');
  assert.equal(first.client.aoiFocusId, me.playerId);
  assert.equal(choosing.fullEntityState, false);
  assert.ok(ids(choosing).includes(nearby.playerId));
  assert.deepEqual(choosing.bombs.map(bomb => bomb.x), [nearby.x]);
  assert.ok(!ids(choosing).includes(nearMate.playerId));
  ack(first);
  first.send({ type: 'knockout_choice', choice: 'spectate' });
  advance();
  // The view moves to the first living squadmate by ID.
  const focus = [mate, squadBot].sort((a, b) => a.playerId - b.playerId)[0];
  const moved = read();
  assert.equal(me.ghostMode, 'spectating');
  assert.equal(first.client.aoiFocusId, focus.playerId);
  assert.equal(moved.fullEntityState, true);
  assert.ok(!ids(moved).includes(nearby.playerId));
  assert.deepEqual(moved.bombs, []);
  assert.ok(ids(moved).includes(focus.playerId));
  assert.ok(ids(moved).includes(me.playerId), 'the local knockout is in the frame');
  assert.ok(ids(moved).includes(nearMate.playerId));
  assert.ok(!ids(moved).includes(rival.playerId));
  ack(first);
  advance();
  assert.equal(read().fullEntityState, false);
  first.send({ type: 'spectate_target', targetPlayerId: rival.playerId });
  advance();
  const switched = read();
  assert.equal(switched.fullEntityState, true);
  assert.ok(ids(switched).includes(rival.playerId));
  assert.ok(!ids(switched).includes(nearMate.playerId));
  assert.ok(ids(switched).includes(focus.playerId), 'a full entity state has every squadmate');
  rival.hp = 0;
  rival.knockout = { cause: 'collapse', tick: room.tick };
  ack(first);
  advance();
  assert.equal(read().fullEntityState, true, 'back to the default when the target is knocked out');
  for (const targetPlayerId of [0, -1, 1.5, '2', undefined]) {
    assert.equal(decode(Buffer.from(JSON.stringify({ v: 0, type: 'spectate_target', targetPlayerId }))).error.code, 'INVALID_MESSAGE');
  }
  assert.deepEqual(decode(Buffer.from(JSON.stringify({ v: 0, type: 'spectate_target', targetPlayerId: 4 }))).message,
    { v: 0, type: 'spectate_target', targetPlayerId: 4 });
});

test('v9 sync restores active explosions and resume preserves result flags, rank and standings', () => {
  const { first, second, room, read, advance, ack, start, connect } = aoiSetup();
  const me = first.client.player;
  Object.assign(me, { x: 49, y: 49 });
  first.send({ type: 'input', seq: 1, move: 'none', placeBomb: true });
  advance();
  room.combat.bombs.get(4949).detonateAtMs = 100;
  advance();
  ack(first);
  advance();
  assert.deepEqual(read().explosions, []);
  first.send({ type: 'snapshot_sync', tick: room.tick });
  assert.equal(read().fullEntityState, true);
  assert.equal(read().explosions[0].remainingMs, 600);

  for (const player of room.players) Object.assign(player, { x: 49, y: 49 });
  room.tick = 5999;
  advance();
  assert.equal(first.last()[13] & 2, 2);
  assert.deepEqual(read().result, read(second).result);
  assert.deepEqual(read().standings, read(second).standings);
  const resumed = connect(V9);
  resumed.send({ type: 'resume_match', token: start.resumeToken });
  assert.equal(resumed.last()[13], 3);
  assert.equal(read(resumed).squadRank, read(second).squadRank);
  assert.deepEqual(read(resumed).result, read(second).result);
});

test('the v9 result frame carries every player, bomb and explosion, so the results screen can watch a distant survivor', () => {
  const { game, room, first, second, read, ack, advance } = aoiSetup({ rivals: true, secondOptions: V9 });
  const me = first.client.player;
  const far = second.client.player;
  for (const player of room.players) Object.assign(player, { x: 12, y: 12 });
  Object.assign(me, { x: 10, y: 10 });
  Object.assign(far, { x: 85, y: 85 });
  const fallen = room.players.find(player => player.squadId === far.squadId && player !== far);
  Object.assign(fallen, { x: 87, y: 86, hp: 0, knockout: { cause: 'collapse', tick: room.tick } });
  // An explosion next to the distant survivor, then a bomb under them.
  second.send({ type: 'input', seq: 1, move: 'none', placeBomb: true });
  advance();
  Object.assign(far, { x: 80, y: 85, hp: 2 });
  room.combat.bombs.get([...room.combat.bombs.keys()][0]).detonateAtMs = (room.tick + 1) * 50;
  advance();
  second.send({ type: 'input', seq: 2, move: 'none', placeBomb: true });
  advance();
  const farBombs = [...room.combat.bombs.values()].map(bomb => bomb.bombId);
  const farExplosions = room.combat.explosions.map(explosion => explosion.explosionId);
  assert.equal(farBombs.length, 1);
  assert.equal(farExplosions.length, 1);
  assert.equal(far.hp, 2, 'the explosion missed the survivor');
  ack(first);
  advance();
  const before = read();
  assert.ok(!ids(before).includes(far.playerId), 'during the match the distant survivor is outside the area');
  assert.deepEqual(before.bombs, []);
  assert.deepEqual(before.explosions, []);

  assert.ok(game.controlMatch(room, 'end'));
  const final = read();
  assert.equal(final.result.reason, 'time_limit');
  assert.equal(final.fullEntityState, true);
  assert.ok(final.aliveIds.includes(far.playerId));
  assert.deepEqual(ids(final), sorted(room.players.map(player => player.playerId)), 'every player, living or not');
  const seen = final.players.find(player => player.playerId === far.playerId);
  assert.deepEqual([seen.x, seen.y, seen.hp], [80, 85, 2]);
  assert.equal(final.players.find(player => player.playerId === fallen.playerId).hp, 0);
  assert.deepEqual(final.bombs.map(bomb => [bomb.bombId, bomb.x, bomb.y]), [[farBombs[0], 80, 85]]);
  assert.deepEqual(final.explosions.map(explosion => [explosion.explosionId, explosion.x, explosion.y]),
    [[farExplosions[0], 85, 85]]);
  assert.ok(ids(read(second)).includes(me.playerId), 'the distant survivor gets the other side of the map too');

  // Watching the survivor after the result needs no new frame. A sync of the finished match resends everything.
  first.send({ type: 'spectate_target', targetPlayerId: far.playerId });
  first.send({ type: 'snapshot_sync', tick: final.tick });
  const synced = read();
  assert.equal(synced.tick, final.tick);
  assert.equal(synced.fullEntityState, true);
  assert.deepEqual(ids(synced), ids(final));
  assert.deepEqual(synced.bombs.map(bomb => bomb.bombId), farBombs);
});

test('a full map replaces a delta that would be larger, in version 7 and version 9', () => {
  const { game, room, first, second, read, ack, advance } = aoiSetup();
  ack(first);
  ack(second);
  advance();
  // 2,100 changed cells: 10,500 bytes as v7 deltas but 6,300 as v9 deltas, against 10,000 for the map.
  for (let index = 200; index < 2300; index++) game.setTile(room, index % 100, Math.floor(index / 100), '#');
  advance();
  assert.equal(readSnapshot(second.last(), second.last('match_start')).fullTiles?.length, 10_000);
  assert.equal(read().tileChanges.size, 2100);
  assert.equal(read().fullTiles, undefined);
  assert.equal(second.client.fullMapTick, room.tick);
  advance();
  assert.equal(readSnapshot(second.last(), second.last('match_start')).tileChanges.size, 0,
    'the full map is the new baseline before the ACK of it');
  for (let index = 2300; index < 3700; index++) game.setTile(room, index % 100, Math.floor(index / 100), '#');
  advance();
  // 3,500 changes since the v9 client's ACK take 10,500 bytes.
  assert.equal(read().fullTiles?.length, 10_000);
  assert.equal(first.client.fullMapTick, room.tick);
  advance();
  assert.equal(read().tileChanges.size, 0);
});

test('an expired invulnerability reads as zero, so frames leave the player out of the combat state', () => {
  const { room, first, second, read, advance } = aoiSetup({ secondOptions: {} });
  const player = second.client.player;
  Object.assign(player, { x: first.client.player.x, y: first.client.player.y, invulnerableUntilMs: 100 });
  advance();
  const entry = () => read().players.find(entry => entry.playerId === player.playerId);
  assert.equal(second.last().players.find(entry => entry.playerId === player.playerId).invulnerableUntilMs, 100);
  assert.equal(entry().invulnerableUntilMs, 100);
  const withState = first.last().length;
  advance();
  assert.equal(room.tick * 50, 100);
  assert.equal(second.last().players.find(entry => entry.playerId === player.playerId).invulnerableUntilMs, 0);
  assert.equal(player.invulnerableUntilMs, 0);
  assert.equal(entry().invulnerableUntilMs, 0);
  assert.equal(first.last().length, withState - 4, 'no 4-byte combat state for a player with 3 hearts');
});

test('version 7 frames are unchanged next to version 9 clients', () => {
  const { room, second, advance } = aoiSetup();
  const start = second.last('match_start');
  advance();
  const frame = second.last();
  const players = readSnapshot(frame, start).players;
  assert.equal(frame[0], 7);
  assert.equal(players.length, 99);
  const expected = encodeSnapshot({ tick: room.tick, ackSeq: 0, players: room.players, remainingMs: start.matchDurationMs - 50,
    finalStage: false, collapseWarning: null, result: null, healCooldowns: [] }, room.rosterSlots,
  { baseTick: 0, changes: [] }, undefined, undefined, 7);
  assert.deepEqual(frame, expected);
});

test('version 9 matches the server state near the player through a whole bot match, at a fraction of the bytes', () => {
  const island = getMap('island');
  const { game, room, first, second, start, read, ack, advance } = aoiSetup({ matchMap: island,
    gameOptions: { powerUpShare: 0.8, fuseMs: 2000 }, secondOptions: { ...V7, ghostControls: true } });
  room.botControllers = new Map(room.bots.map(bot => [bot, new BotController(() => 0.5, 'regular')]));
  const me = first.client.player;
  const kept = {};
  let v9Bytes = 0, v7Bytes = 0, frames = 0;
  for (let tick = 0; tick < 2400 && !room.result; tick++) {
    advance();
    const frame = read();
    v9Bytes += first.last().length;
    v7Bytes += second.last().length;
    frames++;
    ack(first);
    ack(second);
    const merged = snapshotReader.keepAoiEntities(kept, frame, { squadId: me.squadId });
    const focus = game.aoiFocus(room, first.client, game.aoiTick(room, room.players, room.tick * 50));
    const fx = Math.max(15, Math.min(84, focus.x));
    const fy = Math.max(9, Math.min(90, focus.y));
    const byId = new Map(merged.players.map(player => [player.playerId, player]));
    assert.equal(merged.aliveCount, room.players.filter(player => player.hp > 0).length);
    for (const player of room.players) {
      if (Math.abs(player.x - fx) > 24 || Math.abs(player.y - fy) > 16) continue;
      const seen = byId.get(player.playerId);
      assert.ok(seen, `tick ${frame.tick}: player ${player.playerId} near the focal point`);
      assert.deepEqual([seen.x, seen.y, seen.hp], [player.x, player.y, player.hp]);
    }
    const bombs = [...room.combat.bombs.values()].filter(bomb => Math.abs(bomb.x - fx) <= 28 && Math.abs(bomb.y - fy) <= 20);
    assert.deepEqual(merged.bombs.map(bomb => bomb.bombId), bombs.map(bomb => bomb.bombId));
    for (const explosion of merged.explosions) {
      const live = room.combat.explosions.find(entry => entry.explosionId === explosion.explosionId);
      assert.ok(live, `tick ${frame.tick}: explosion ${explosion.explosionId} still burning`);
      assert.equal(explosion.remainingMs, live.endsAtMs - room.tick * 50);
    }
  }
  assert.ok(frames > 1000);
  // One player's frames depend on how crowded their area is: from 7% to 22% of version 7 over many runs.
  assert.ok(v9Bytes < v7Bytes * 0.3, `v9 ${Math.round(v9Bytes / frames)} B against v7 ${Math.round(v7Bytes / frames)} B a frame`);
});

test('real WebSocket negotiates binary v9 with aoi=1 on top of version 7 only', { timeout: 5000 }, async t => {
  const server = createGameServer({ map });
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
  const aoi = await connect(`${v7Query}&aoi=1`);
  aoi.send('create_room', { requestId: 1, displayName: 'Aoi' });
  const joined = await next(aoi, 'joined');
  const withoutCurses = await connect('snapshot=binary-v2&squadRank=1&standings=1&powerUps=1&heal=1&aoi=1');
  withoutCurses.send('join_room', { requestId: 1, displayName: 'Heal', inviteCode: joined.inviteCode });
  await next(withoutCurses, 'joined');
  for (const client of [aoi, withoutCurses]) client.send('client_ready', { ready: true });
  for (;;) {
    const state = await next(aoi, 'lobby_state');
    if (state.squadMembers.length === 2 && state.squadMembers.every(member => member.ready)) break;
  }
  aoi.send('start_match');
  const start = await next(aoi, 'match_start');
  const frame = await next(aoi, 'snapshot');
  assert.equal(frame[0], 9);
  assert.equal(readSnapshot(frame, start).fullTiles, map.tiles);
  assert.equal((await next(withoutCurses, 'snapshot'))[0], 6);
  await Promise.all([aoi.stream.return(), withoutCurses.stream.return()]);
});
