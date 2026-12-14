import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { WebSocket } from 'ws';
import snapshotReader from '../../shared/snapshot-reader.js';
import { createGameServer } from '../src/server.js';

const TOKEN = 'play-again-test-token';

async function fixture(t, options = {}) {
  const server = createGameServer({
    countdownMs: 500,
    playAgainCountdownMs: 150,
    adminToken: TOKEN,
    ...options
  });
  const { port } = await server.listen(0);
  t.after(() => server.close());
  const base = `http://127.0.0.1:${port}`;
  const admin = (path, init = {}) => fetch(`${base}${path}`, {
    ...init,
    headers: { Authorization: `Bearer ${TOKEN}`, ...init.headers }
  });
  const connect = async ({ binary = false, ghosts = false } = {}) => {
    const params = new URLSearchParams();
    if (binary) {
      params.set('snapshot', 'binary-v2');
      params.set('squadRank', '1');
      params.set('standings', '1');
    }
    if (ghosts) params.set('ghosts', '1');
    const query = params.size ? `?${params}` : '';
    const socket = new WebSocket(`ws://127.0.0.1:${port}/ws${query}`);
    const messages = [];
    let match;
    socket.on('message', (data, isBinary) => {
      const message = isBinary
        ? snapshotReader.decodeBinarySnapshot(data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength), match)
        : JSON.parse(data);
      if (message?.type === 'match_start') match = message;
      if (message) messages.push(message);
    });
    await once(socket, 'open');
    t.after(() => socket.terminate());
    return {
      socket,
      messages,
      send(message) { socket.send(JSON.stringify({ v: 0, ...message })); },
      async wait(predicate, label = 'message') {
        for (let i = 0; i < 200; i++) {
          const found = messages.find(predicate);
          if (found) return found;
          await new Promise(resolve => setTimeout(resolve, 25));
        }
        throw new Error(`Timed out waiting for ${label}`);
      }
    };
  };
  return { server, admin, connect };
}

test('play_again validates requestId and phase/knockout eligibility', async t => {
  const { connect } = await fixture(t);
  const client = await connect();

  for (const bad of [{}, { requestId: 0 }, { requestId: -1 }, { requestId: 1.5 }, { requestId: '1' }]) {
    const before = client.messages.length;
    client.send({ type: 'play_again', ...bad });
    const err = await client.wait((m, idx) => idx >= before && m.type === 'error');
    assert.equal(err.code, 'INVALID_MESSAGE');
    assert.equal(err.fatal, false);
    assert.equal(err.requestId, undefined);
  }

  // Before joining any room.
  client.send({ type: 'play_again', requestId: 10 });
  const preJoin = await client.wait(m => m.type === 'error' && m.requestId === 10);
  assert.equal(preJoin.code, 'INVALID_ACTION');
  assert.equal(preJoin.fatal, false);

  // In lobby.
  client.send({ type: 'create_room', requestId: 1, displayName: 'Alice' });
  await client.wait(m => m.type === 'joined' && m.requestId === 1);
  client.send({ type: 'play_again', requestId: 11 });
  const inLobby = await client.wait(m => m.type === 'error' && m.requestId === 11);
  assert.equal(inLobby.code, 'INVALID_ACTION');

  // Still alive in a running match.
  client.send({ type: 'client_ready', ready: true });
  await client.wait(m => m.type === 'lobby_state' && m.squadMembers[0].ready);
  client.send({ type: 'start_match' });
  const start = await client.wait(m => m.type === 'match_start');
  client.send({ type: 'play_again', requestId: 12 });
  const whileAlive = await client.wait(m => m.type === 'error' && m.requestId === 12);
  assert.equal(whileAlive.code, 'INVALID_ACTION');
  // Connection stays open and keeps receiving snapshots for the active match.
  const snap = await client.wait(m => m.type === 'snapshot' && m.matchId === start.matchId && m.tick >= 2);
  assert.equal(snap.matchId, start.matchId);
});

test('knocked-out player plays again straight into a new bot-filled match without waiting for the old match to end', async t => {
  const { server, admin, connect } = await fixture(t);
  await admin('/admin/api/config', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ ghostsEnabled: true })
  });

  const a = await connect({ binary: true, ghosts: true });
  const b = await connect({ ghosts: true });
  a.send({ type: 'create_room', requestId: 1, displayName: 'Alice', character: 'knight' });
  const joined1 = await a.wait(m => m.type === 'joined' && m.requestId === 1);
  b.send({ type: 'join_room', requestId: 1, inviteCode: joined1.inviteCode, displayName: 'Bob' });
  await b.wait(m => m.type === 'joined' && m.requestId === 1);
  a.send({ type: 'client_ready', ready: true });
  b.send({ type: 'client_ready', ready: true });
  await a.wait(m => m.type === 'lobby_state' && m.squadMembers.length === 2 && m.squadMembers.every(p => p.ready));
  a.send({ type: 'start_match' });

  const start1 = await a.wait(m => m.type === 'match_start');
  assert.equal(start1.roster.find(p => p.playerId === joined1.playerId).character, 'knight');
  await b.wait(m => m.type === 'match_start');
  const firstSnap = await a.wait(m => m.type === 'snapshot' && m.matchId === start1.matchId && m.tick === 0);
  a.send({ type: 'snapshot_ack', tick: firstSnap.tick });

  // Advance A's input sequence in Match 1, then knock A out and enter ghost mode.
  a.send({ type: 'input', seq: 5, move: 'none', placeBomb: false });
  await a.wait(m => m.type === 'snapshot' && m.matchId === start1.matchId && m.ackSeq === 5);

  const room1 = server.game.rooms.get(joined1.inviteCode);
  const aliceSeat = [...room1.members].find(member => member.player.playerId === joined1.playerId);
  aliceSeat.player.hp = 0;
  aliceSeat.player.knockout = { cause: 'collapse', tick: room1.tick };
  await a.wait(m => m.type === 'ghost_state' && m.players.some(p => p.playerId === joined1.playerId && p.mode === 'choosing'));
  a.send({ type: 'knockout_choice', choice: 'ghost' });
  await a.wait(m => m.type === 'ghost_state' && m.players.some(p => p.playerId === joined1.playerId && p.mode === 'ghost'));

  // Alice clicks Play again on the same WebSocket while Bob is still playing Match 1.
  a.send({ type: 'play_again', requestId: 2 });
  const joined2 = await a.wait(m => m.type === 'joined' && m.requestId === 2, 'play_again joined');
  assert.notEqual(joined2.roomId, joined1.roomId);
  assert.notEqual(joined2.inviteCode, joined1.inviteCode);

  // Old resume token is invalidated immediately.
  const staleResume = await connect({ binary: true });
  staleResume.send({ type: 'resume_match', token: start1.resumeToken });
  const expired = await staleResume.wait(m => m.type === 'error');
  assert.equal(expired.code, 'MATCH_RESUME_EXPIRED');

  // Bob's match stays active and Bob sees Alice's ghost fade out to spectating.
  const fadedForBob = await b.wait(m => m.type === 'ghost_state' &&
    m.players.some(p => p.playerId === joined1.playerId && p.mode === 'spectating' && p.wasGhost));
  assert.equal(fadedForBob.matchId, start1.matchId);
  assert.equal(room1.phase, 'playing');

  // Alice readies up in the new play-again lobby; countdown starts automatically even with 1 human.
  a.send({ type: 'client_ready', ready: true });
  const countdownLobby = await a.wait(m => m.type === 'lobby_state' && m.roomId === joined2.roomId && m.countdownMs !== null,
    'auto-starting play_again lobby');
  assert.equal(countdownLobby.seatCount, 1);

  // Bots fill the remaining 98 seats and Match 2 starts automatically without waiting for Match 1 to end.
  const start2 = await a.wait(m => m.type === 'match_start' && m.matchId !== start1.matchId, 'second match_start');
  assert.equal(start2.roster.length, 99);
  assert.equal(start2.roster.find(p => p.playerId === joined2.playerId).character, 'knight',
    'play again keeps the chosen character');
  assert.notEqual(start2.resumeToken, start1.resumeToken);
  const snap2Tick0 = await a.wait(m => m.type === 'snapshot' && m.matchId === start2.matchId && m.tick === 0, 'second match tick 0');
  assert.equal(snap2Tick0.ackSeq, 0, 'input ackSeq resets to 0 for the new match');
  assert.equal(snap2Tick0.fullTiles.length, 10_000);
  a.send({ type: 'snapshot_ack', tick: snap2Tick0.tick });

  // Sequence restarts from 1 on the reused connection.
  a.send({ type: 'input', seq: 1, move: 'none', placeBomb: false });
  const snap2Ack = await a.wait(m => m.type === 'snapshot' && m.matchId === start2.matchId && m.ackSeq === 1, 'reset seq 1 ack');
  assert.equal(snap2Ack.ackSeq, 1);
  assert.equal(room1.phase, 'playing', 'original match is still running while Match 2 is already active');

  // Verify event log records play_again (without a duplicate leave), play-again join, and play_again match_start.
  const { events } = await (await admin('/admin/api/events?limit=200')).json();
  const playAgainEvents = events.filter(e => e.type === 'play_again');
  assert.equal(playAgainEvents.length, 1);
  assert.equal(playAgainEvents[0].roomId, joined1.roomId);
  assert.equal(playAgainEvents[0].matchId, start1.matchId);
  assert.equal(playAgainEvents[0].playerId, joined1.playerId);
  assert.equal(playAgainEvents[0].nextPlayerId, joined2.playerId);
  assert.equal(playAgainEvents[0].displayName, undefined);
  assert.equal(playAgainEvents[0].playerKind, 'human');
  assert.equal(playAgainEvents[0].nextRoomId, joined2.roomId);
  assert.equal(events.filter(e => e.type === 'leave' && e.roomId === joined1.roomId && e.playerId === joined1.playerId).length, 0);

  const rejoinEvent = events.find(e => e.type === 'join' && e.roomId === joined2.roomId);
  assert.equal(rejoinEvent.playAgain, true);
  assert.equal(rejoinEvent.playerId, joined2.playerId);

  const start2Event = events.find(e => e.type === 'match_start' && e.matchId === start2.matchId);
  assert.equal(start2Event.reason, 'play_again');
  assert.equal(start2Event.humans, 1);
  assert.equal(start2Event.bots, 98);
});

test('players who click play_again together share one new lobby, preserve squads, and start one match', async t => {
  const { server, connect } = await fixture(t, { playAgainCountdownMs: 250 });
  const [a, b, c] = await Promise.all([connect(), connect(), connect()]);

  a.send({ type: 'create_room', requestId: 1, displayName: 'Alice' });
  const aJoined1 = await a.wait(m => m.type === 'joined' && m.requestId === 1);
  b.send({ type: 'join_room', requestId: 1, inviteCode: aJoined1.inviteCode, displayName: 'Bob' });
  const bJoined1 = await b.wait(m => m.type === 'joined' && m.requestId === 1);
  c.send({ type: 'join_room', requestId: 1, inviteCode: aJoined1.inviteCode, displayName: 'Charlie' });
  await c.wait(m => m.type === 'joined' && m.requestId === 1);

  // Move Charlie to a different squad in Room 1.
  const lobby1 = await c.wait(m => m.type === 'lobby_state' && m.seatCount === 3);
  const otherSquadId = lobby1.squads.find(s => s.squadId !== aJoined1.squadId).squadId;
  c.send({ type: 'switch_squad', squadId: otherSquadId });
  await c.wait(m => m.type === 'lobby_state' && m.squadId === otherSquadId);

  for (const client of [a, b, c]) client.send({ type: 'client_ready', ready: true });
  await a.wait(m => m.type === 'lobby_state' && m.seatCount === 3 &&
    m.squads.flatMap(s => s.members).every(member => member.ready));
  a.send({ type: 'start_match' });
  const start1 = await a.wait(m => m.type === 'match_start');

  // Finish Match 1 so Alice & Bob win while still alive (hp > 0).
  const room1 = server.game.rooms.get(aJoined1.inviteCode);
  for (const player of room1.players) {
    if (player.squadId !== aJoined1.squadId) player.hp = 0;
  }
  await Promise.all([a, b, c].map(client => client.wait(m => m.type === 'snapshot' && m.result)));

  // All three click Play again on their existing connections.
  for (const client of [a, b, c]) client.send({ type: 'play_again', requestId: 2 });
  const [aJoined2, bJoined2, cJoined2] = await Promise.all([a, b, c].map(
    client => client.wait(m => m.type === 'joined' && m.requestId === 2)
  ));
  assert.equal(aJoined2.roomId, bJoined2.roomId);
  assert.equal(aJoined2.roomId, cJoined2.roomId);
  assert.equal(aJoined2.squadId, bJoined2.squadId, 'former squadmates stay in the same squad');
  assert.notEqual(cJoined2.squadId, aJoined2.squadId, 'different previous squad gets its own squad');
  assert.ok(!server.game.rooms.has(aJoined1.inviteCode), 'finished room is cleaned up once everyone plays again');

  for (const client of [a, b, c]) client.send({ type: 'client_ready', ready: true });
  const [aStart2, bStart2, cStart2] = await Promise.all([a, b, c].map(
    client => client.wait(m => m.type === 'match_start' && m.matchId !== start1.matchId)
  ));
  assert.equal(aStart2.matchId, bStart2.matchId);
  assert.equal(aStart2.matchId, cStart2.matchId);
  assert.equal(aStart2.roster.length, 99);
});

test('solo player can loop across multiple matches on one connection and abandons empty old matches cleanly', async t => {
  const { server, admin, connect } = await fixture(t, { playAgainCountdownMs: 100 });
  const client = await connect({ binary: true });

  client.send({ type: 'create_room', requestId: 1, displayName: 'Solo' });
  const j1 = await client.wait(m => m.type === 'joined' && m.requestId === 1);
  client.send({ type: 'client_ready', ready: true });
  await client.wait(m => m.type === 'lobby_state' && m.squadMembers[0].ready);
  client.send({ type: 'start_match' });
  const m1 = await client.wait(m => m.type === 'match_start');
  await client.wait(m => m.type === 'snapshot' && m.matchId === m1.matchId && m.tick === 0);

  // Knock out in Match 1 -> Play again -> Match 2.
  const r1 = server.game.rooms.get(j1.inviteCode);
  [...r1.members][0].player.hp = 0;
  client.send({ type: 'play_again', requestId: 2 });
  const j2 = await client.wait(m => m.type === 'joined' && m.requestId === 2);
  assert.ok(!server.game.rooms.has(j1.inviteCode), 'empty Match 1 is discarded');
  client.send({ type: 'client_ready', ready: true });
  const m2 = await client.wait(m => m.type === 'match_start' && m.matchId !== m1.matchId);
  const m2Tick0 = await client.wait(m => m.type === 'snapshot' && m.matchId === m2.matchId && m.tick === 0);
  client.send({ type: 'snapshot_ack', tick: m2Tick0.tick });
  client.send({ type: 'input', seq: 3, move: 'none', placeBomb: false });
  await client.wait(m => m.type === 'snapshot' && m.matchId === m2.matchId && m.ackSeq === 3);

  // Knock out in Match 2 -> Play again -> Match 3 on the same socket.
  const r2 = server.game.rooms.get(j2.inviteCode);
  [...r2.members][0].player.hp = 0;
  client.send({ type: 'play_again', requestId: 3 });
  const j3 = await client.wait(m => m.type === 'joined' && m.requestId === 3);
  assert.notEqual(j3.roomId, j2.roomId);
  client.send({ type: 'client_ready', ready: true });
  const m3 = await client.wait(m => m.type === 'match_start' && m.matchId !== m1.matchId && m.matchId !== m2.matchId);
  const m3Tick0 = await client.wait(m => m.type === 'snapshot' && m.matchId === m3.matchId && m.tick === 0);
  assert.equal(m3Tick0.ackSeq, 0);

  const { events } = await (await admin('/admin/api/events?limit=200')).json();
  assert.equal(events.filter(e => e.type === 'play_again').length, 2);
  const abandoned = events.filter(e => e.type === 'match_end' && e.reason === 'abandoned');
  assert.deepEqual(abandoned.map(e => e.matchId), [m1.matchId, m2.matchId]);
});
