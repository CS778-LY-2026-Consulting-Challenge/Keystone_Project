import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';
import { WebSocket } from 'ws';
import snapshotReader from '../../shared/snapshot-reader.js';
import { ROOM_CAPACITY } from '../src/game.js';
import { createGameServer } from '../src/server.js';

const TOKEN = 'playtest-test-token';
const adminPageSource = readFileSync(new URL('../src/admin-page/admin-page.js', import.meta.url), 'utf8');
const between = (start, end) => adminPageSource.slice(adminPageSource.indexOf(start), adminPageSource.indexOf(end));

async function fixture(t, options = {}) {
  const server = createGameServer({
    countdownMs: 150,
    playAgainCountdownMs: 100,
    startCountdownMs: 0,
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
  const postAdmin = (path, body) => admin(path, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body)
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
  return { server, admin, postAdmin, connect };
}

test('join_playtest validates fields and echoes requestId on errors', async t => {
  const { connect } = await fixture(t);
  const client = await connect();

  for (const bad of [
    { displayName: 'Alice' },
    { requestId: 0, displayName: 'Alice' },
    { requestId: '1', displayName: 'Alice' },
    { requestId: 1, displayName: 123 },
    { requestId: 2, displayName: 'Alice', squadId: 0 },
    { requestId: 3, displayName: 'Alice', character: 42 },
  ]) {
    const before = client.messages.length;
    client.send({ type: 'join_playtest', ...bad });
    const err = await client.wait((m, idx) => idx >= before && m.type === 'error');
    assert.equal(err.code, 'INVALID_MESSAGE');
    assert.equal(err.fatal, false);
    if (Number.isSafeInteger(bad.requestId) && bad.requestId > 0) assert.equal(err.requestId, bad.requestId);
    else assert.equal(err.requestId, undefined);
  }

  client.send({ type: 'join_playtest', requestId: 4, displayName: '   ' });
  const badName = await client.wait(m => m.type === 'error' && m.requestId === 4);
  assert.equal(badName.code, 'INVALID_NAME');
  assert.equal(badName.fatal, false);

  // Unknown character is ignored and join succeeds; a second join_playtest on the same connection is INVALID_ACTION.
  client.send({ type: 'join_playtest', requestId: 5, displayName: 'Alice', character: 'unknown_future_skin' });
  const joined = await client.wait(m => m.type === 'joined' && m.requestId === 5);
  assert.equal(joined.playtest, true);

  client.send({ type: 'join_playtest', requestId: 6, displayName: 'Alice' });
  const duplicate = await client.wait(m => m.type === 'error' && m.requestId === 6);
  assert.equal(duplicate.code, 'INVALID_ACTION');
  assert.equal(duplicate.fatal, false);
});

test('playtest link creates one shared lobby with no host, no player start, and no auto-countdown even when full', async t => {
  const { server, admin, postAdmin, connect } = await fixture(t, { roomCapacity: 3, countdownMs: 100 });
  const [a, b, c, overflow] = await Promise.all([connect(), connect(), connect(), connect()]);

  // First visitor creates the playtest lobby; second and third join the same one.
  a.send({ type: 'join_playtest', requestId: 1, displayName: 'Alice', character: 'knight' });
  const aJoined = await a.wait(m => m.type === 'joined' && m.requestId === 1);
  assert.equal(aJoined.playtest, true);
  assert.equal(new URL(aJoined.inviteUrl).searchParams.get('room'), 'playtest');
  assert.equal(new URL(aJoined.inviteUrl).searchParams.get('invite'), null);

  // A normal join_room with the internal inviteCode is refused so playtest stays isolated from invite codes.
  const wrongJoin = await connect();
  wrongJoin.send({ type: 'join_room', requestId: 9, inviteCode: aJoined.inviteCode, displayName: 'Sneaky' });
  const notFound = await wrongJoin.wait(m => m.type === 'error' && m.requestId === 9);
  assert.equal(notFound.code, 'ROOM_NOT_FOUND');

  b.send({ type: 'join_playtest', requestId: 1, displayName: 'Bob' });
  const bJoined = await b.wait(m => m.type === 'joined' && m.requestId === 1);
  assert.equal(bJoined.roomId, aJoined.roomId);
  assert.equal(bJoined.inviteCode, aJoined.inviteCode);
  assert.equal(bJoined.playtest, true);

  c.send({ type: 'join_playtest', requestId: 1, displayName: 'Alice' });
  const cJoined = await c.wait(m => m.type === 'joined' && m.requestId === 1);
  assert.equal(cJoined.roomId, aJoined.roomId);

  // Fourth visitor is refused with ROOM_FULL because roomCapacity is 3.
  overflow.send({ type: 'join_playtest', requestId: 1, displayName: 'Dan' });
  const fullErr = await overflow.wait(m => m.type === 'error' && m.requestId === 1);
  assert.equal(fullErr.code, 'ROOM_FULL');
  assert.equal(fullErr.fatal, false);

  // Everyone readies up in a full playtest lobby.
  for (const client of [a, b, c]) client.send({ type: 'client_ready', ready: true });
  const fullLobby = await a.wait(m => m.type === 'lobby_state' && m.seatCount === 3 &&
    m.squads.flatMap(s => s.members).every(member => member.ready));
  assert.equal(fullLobby.hostPlayerId, null);
  assert.equal(fullLobby.playtest, true);
  assert.equal(fullLobby.countdownMs, null);
  assert.equal(fullLobby.maxSeats, 3);
  assert.ok(fullLobby.squadMembers.some(member => member.displayName === 'Alice (2)'), 'duplicate names disambiguate');

  // No player can start the match.
  for (const client of [a, b, c]) {
    const before = client.messages.length;
    client.send({ type: 'start_match' });
    const err = await client.wait((m, idx) => idx >= before && m.type === 'error');
    assert.equal(err.code, 'INVALID_ACTION');
    assert.equal(err.fatal, false);
  }

  // Wait longer than countdownMs (100 ms): still no countdown and no automatic match_start.
  await new Promise(resolve => setTimeout(resolve, 250));
  assert.equal(a.messages.some(m => m.type === 'match_start'), false);
  assert.equal(server.game.rooms.get(aJoined.inviteCode).phase, 'lobby');
  assert.equal(server.game.rooms.get(aJoined.inviteCode).countdownEndsAt, null);

  // Admin state identifies the playtest room and lets an admin start it.
  const beforeStart = await (await admin('/admin/api/state')).json();
  const card = beforeStart.rooms.find(r => r.roomId === aJoined.roomId);
  assert.equal(card.playtest, true);
  assert.equal(card.phase, 'lobby');
  assert.equal(card.countdownMs, null);
  assert.equal(card.humans, 3);

  const startedRes = await postAdmin('/admin/api/match/start', { roomId: aJoined.roomId });
  assert.equal(startedRes.status, 200);
  const startedRoom = await startedRes.json();
  assert.equal(startedRoom.playtest, true);
  assert.equal(startedRoom.phase, 'playing');
  assert.equal(startedRoom.humans, 3);
  assert.equal(startedRoom.bots, 96);

  const [aStart, bStart, cStart] = await Promise.all([a, b, c].map(client => client.wait(m => m.type === 'match_start')));
  assert.equal(aStart.matchId, startedRoom.matchId);
  assert.equal(bStart.matchId, startedRoom.matchId);
  assert.equal(cStart.matchId, startedRoom.matchId);
  assert.equal(aStart.roster.length, 99);

  // Admin event log records playtest: true on match_start.
  const eventsBody = await (await admin(`/admin/api/events?roomId=${encodeURIComponent(aJoined.roomId)}`)).json();
  const startEvent = eventsBody.events.find(event => event.type === 'match_start');
  assert.equal(startEvent?.reason, 'admin_start');
  assert.equal(startEvent?.playtest, true);
});

test('playtest lobby reuses roomCapacity setting (default and 99) and accepts reconnect with squadId', async t => {
  const { server, connect } = await fixture(t);
  assert.equal(server.game.roomCapacity, ROOM_CAPACITY);

  const first = await connect();
  first.send({ type: 'join_playtest', requestId: 1, displayName: 'Alice' });
  const joined = await first.wait(m => m.type === 'joined' && m.requestId === 1);
  const lobby = await first.wait(m => m.type === 'lobby_state' && m.roomId === joined.roomId);
  assert.equal(lobby.maxSeats, ROOM_CAPACITY);

  // Switch to squad 2, disconnect, and reconnect with squadId to keep the same squad.
  const targetSquadId = lobby.squads[1].squadId;
  first.send({ type: 'switch_squad', squadId: targetSquadId });
  await first.wait(m => m.type === 'lobby_state' && m.squadId === targetSquadId);

  const keeper = await connect();
  keeper.send({ type: 'join_playtest', requestId: 1, displayName: 'Bob' });
  await keeper.wait(m => m.type === 'joined' && m.requestId === 1);

  first.socket.close();
  await keeper.wait(m => m.type === 'lobby_state' && m.seatCount === 1);

  const reconnected = await connect();
  reconnected.send({ type: 'join_playtest', requestId: 1, displayName: 'Alice', squadId: targetSquadId });
  const rejoined = await reconnected.wait(m => m.type === 'joined' && m.requestId === 1);
  assert.equal(rejoined.roomId, joined.roomId);
  assert.equal(rejoined.squadId, targetSquadId);

  // Verify a 99-capacity server (as in #416) exposes 99 seats and 33 squads automatically.
  const large = await fixture(t, { roomCapacity: 99 });
  const p = await large.connect();
  p.send({ type: 'join_playtest', requestId: 1, displayName: 'BigTest' });
  const bigLobby = await p.wait(m => m.type === 'lobby_state');
  assert.equal(bigLobby.maxSeats, 99);
  assert.equal(bigLobby.squads.length, 33);
});

test('running playtest match refuses new link joins and play_again returns to waiting playtest lobby', async t => {
  const { server, admin, postAdmin, connect } = await fixture(t, { roomCapacity: 6, countdownMs: 120, playAgainCountdownMs: 80 });
  await postAdmin('/admin/api/config', { ghostsEnabled: true });

  const [a, b, c] = await Promise.all([
    connect({ binary: true, ghosts: true }),
    connect({ ghosts: true }),
    connect()
  ]);

  a.send({ type: 'join_playtest', requestId: 1, displayName: 'Alice', character: 'knight' });
  const aJoined1 = await a.wait(m => m.type === 'joined' && m.requestId === 1);
  b.send({ type: 'join_playtest', requestId: 1, displayName: 'Bob' });
  const bJoined1 = await b.wait(m => m.type === 'joined' && m.requestId === 1);
  c.send({ type: 'join_playtest', requestId: 1, displayName: 'Charlie' });
  const cJoined1 = await c.wait(m => m.type === 'joined' && m.requestId === 1);

  // Move Charlie to a second squad so we can verify squad preservation on play_again.
  const lobby1 = await c.wait(m => m.type === 'lobby_state' && m.seatCount === 3);
  const secondSquad = lobby1.squads.find(s => s.squadId !== aJoined1.squadId).squadId;
  c.send({ type: 'switch_squad', squadId: secondSquad });
  await c.wait(m => m.type === 'lobby_state' && m.squadId === secondSquad);

  for (const client of [a, b, c]) client.send({ type: 'client_ready', ready: true });
  await postAdmin('/admin/api/match/start', { roomId: aJoined1.roomId });
  const start1 = await a.wait(m => m.type === 'match_start');
  await Promise.all([b, c].map(client => client.wait(m => m.type === 'match_start')));

  // Opening ?room=playtest while the playtest match is running is refused with MATCH_ALREADY_STARTED.
  const latecomer = await connect();
  latecomer.send({ type: 'join_playtest', requestId: 1, displayName: 'Late' });
  const refused1 = await latecomer.wait(m => m.type === 'error' && m.requestId === 1);
  assert.equal(refused1.code, 'MATCH_ALREADY_STARTED');
  assert.equal(refused1.fatal, false);

  // Knock out Alice during the running match; Alice clicks Play Again.
  const room1 = server.game.rooms.get(aJoined1.inviteCode);
  const aliceSeat = [...room1.members].find(member => member.player.playerId === aJoined1.playerId);
  aliceSeat.player.hp = 0;
  aliceSeat.player.knockout = { cause: 'collapse', tick: room1.tick };
  await a.wait(m => m.type === 'ghost_state' && m.players.some(p => p.playerId === aJoined1.playerId && p.mode === 'choosing'));

  a.send({ type: 'play_again', requestId: 2 });
  const aJoined2 = await a.wait(m => m.type === 'joined' && m.requestId === 2, 'playtest play_again after knockout');
  assert.equal(aJoined2.playtest, true);
  assert.equal(new URL(aJoined2.inviteUrl).searchParams.get('room'), 'playtest');
  assert.notEqual(aJoined2.roomId, aJoined1.roomId);

  // Alice readies up in the waiting playtest lobby: no host, no countdown, cannot start.
  a.send({ type: 'client_ready', ready: true });
  const nextLobbyA = await a.wait(m => m.type === 'lobby_state' && m.roomId === aJoined2.roomId && m.squadMembers[0].ready);
  assert.equal(nextLobbyA.hostPlayerId, null);
  assert.equal(nextLobbyA.playtest, true);
  assert.equal(nextLobbyA.countdownMs, null);

  // Even while Alice is waiting in the next playtest lobby, the running playtest match STILL refuses fresh link opens!
  latecomer.send({ type: 'join_playtest', requestId: 2, displayName: 'Late' });
  const refused2 = await latecomer.wait(m => m.type === 'error' && m.requestId === 2);
  assert.equal(refused2.code, 'MATCH_ALREADY_STARTED');

  // Wait past playAgainCountdownMs and countdownMs: Alice's playtest lobby must NOT auto-start.
  await new Promise(resolve => setTimeout(resolve, 250));
  assert.equal(a.messages.filter(m => m.type === 'match_start').length, 1);
  assert.equal(server.game.rooms.get(aJoined2.inviteCode).phase, 'lobby');

  // Admin ends the running playtest match; Bob and Charlie click Play Again after match end.
  const endedRes = await postAdmin('/admin/api/match/end', { roomId: aJoined1.roomId, matchId: start1.matchId });
  assert.equal(endedRes.status, 200);
  const endedRoom = await endedRes.json();
  assert.equal(endedRoom.playtest, true);
  assert.equal(endedRoom.phase, 'finished');
  await Promise.all([b, c].map(client => client.wait(m => m.type === 'snapshot' && m.result)));

  // Recent results record playtest: true.
  const stateAfterEnd = await (await admin('/admin/api/state')).json();
  assert.equal(stateAfterEnd.recentResults[0].playtest, true);

  b.send({ type: 'play_again', requestId: 2 });
  c.send({ type: 'play_again', requestId: 2 });
  const [bJoined2, cJoined2] = await Promise.all([
    b.wait(m => m.type === 'joined' && m.requestId === 2),
    c.wait(m => m.type === 'joined' && m.requestId === 2)
  ]);
  assert.equal(bJoined2.roomId, aJoined2.roomId, 'Bob joins the same waiting playtest lobby as Alice');
  assert.equal(cJoined2.roomId, aJoined2.roomId, 'Charlie joins the same waiting playtest lobby');
  assert.equal(bJoined2.squadId, aJoined2.squadId, 'former squadmates keep the same squad');
  assert.notEqual(cJoined2.squadId, aJoined2.squadId, 'different squad keeps its own squad');

  // Now that the previous playtest match has finished, Latecomer can open ?room=playtest and join the same waiting lobby!
  latecomer.send({ type: 'join_playtest', requestId: 3, displayName: 'Late' });
  const lateJoined = await latecomer.wait(m => m.type === 'joined' && m.requestId === 3);
  assert.equal(lateJoined.roomId, aJoined2.roomId);
  assert.equal(lateJoined.playtest, true);

  for (const client of [b, c, latecomer]) client.send({ type: 'client_ready', ready: true });
  await a.wait(m => m.type === 'lobby_state' && m.roomId === aJoined2.roomId && m.seatCount === 4);

  // Admin starts the next playtest match; everyone enters together and Alice keeps her chosen character.
  const start2Res = await postAdmin('/admin/api/match/start', { roomId: aJoined2.roomId });
  assert.equal(start2Res.status, 200);
  const start2 = await a.wait(m => m.type === 'match_start' && m.matchId !== start1.matchId);
  assert.equal(start2.roster.find(p => p.playerId === aJoined2.playerId).character, 'knight');
  await Promise.all([b, c, latecomer].map(client => client.wait(m => m.type === 'match_start' && m.matchId === start2.matchId)));
});

test('lobby reconnect with squadId rejoins the waiting playtest lobby while the previous match is still running', async t => {
  const { server, postAdmin, connect } = await fixture(t, { roomCapacity: 6, countdownMs: 120, playAgainCountdownMs: 80 });
  const [a, b, c] = await Promise.all([connect(), connect(), connect()]);

  a.send({ type: 'join_playtest', requestId: 1, displayName: 'Alice' });
  const aJoined1 = await a.wait(m => m.type === 'joined' && m.requestId === 1);
  b.send({ type: 'join_playtest', requestId: 1, displayName: 'Bob' });
  const bJoined1 = await b.wait(m => m.type === 'joined' && m.requestId === 1);
  c.send({ type: 'join_playtest', requestId: 1, displayName: 'Charlie' });
  await c.wait(m => m.type === 'joined' && m.requestId === 1);

  await postAdmin('/admin/api/match/start', { roomId: aJoined1.roomId });
  await Promise.all([a, b, c].map(client => client.wait(m => m.type === 'match_start')));

  // Knock out Alice; Alice presses Play again and waits alone in the next playtest lobby while match 1 still runs.
  const room1 = server.game.rooms.get(aJoined1.inviteCode);
  const aliceSeat = [...room1.members].find(member => member.player.playerId === aJoined1.playerId);
  aliceSeat.player.hp = 0;
  aliceSeat.player.knockout = { cause: 'collapse', tick: room1.tick };

  a.send({ type: 'play_again', requestId: 2 });
  const aWaiting = await a.wait(m => m.type === 'joined' && m.requestId === 2);
  assert.equal(aWaiting.playtest, true);
  assert.notEqual(aWaiting.roomId, aJoined1.roomId);

  // Case 1: Solo waiting player drops and reconnects with squadId while match 1 is still running.
  a.socket.close();
  await new Promise(resolve => setTimeout(resolve, 60));

  const aReconnected1 = await connect();
  aReconnected1.send({ type: 'join_playtest', requestId: 1, displayName: 'Alice', squadId: aWaiting.squadId });
  const aRejoined1 = await aReconnected1.wait(m => m.type === 'joined' && m.requestId === 1);
  assert.equal(aRejoined1.playtest, true);
  assert.notEqual(aRejoined1.roomId, aJoined1.roomId);

  // Case 2: Bob is also knocked out and joins the same waiting lobby; Alice drops and reconnects into that lobby & squad.
  const bobSeat = [...room1.members].find(member => member.player.playerId === bJoined1.playerId);
  bobSeat.player.hp = 0;
  bobSeat.player.knockout = { cause: 'collapse', tick: room1.tick };
  b.send({ type: 'play_again', requestId: 2 });
  const bWaiting = await b.wait(m => m.type === 'joined' && m.requestId === 2);
  assert.equal(bWaiting.roomId, aRejoined1.roomId);

  const waitingLobby = await aReconnected1.wait(m => m.type === 'lobby_state' && m.roomId === aRejoined1.roomId && m.seatCount === 2);
  const targetSquadId = waitingLobby.squads.find(s => s.squadId !== aRejoined1.squadId).squadId;
  aReconnected1.send({ type: 'switch_squad', squadId: targetSquadId });
  await aReconnected1.wait(m => m.type === 'lobby_state' && m.squadId === targetSquadId);

  aReconnected1.socket.close();
  await b.wait(m => m.type === 'lobby_state' && m.roomId === bWaiting.roomId && m.seatCount === 1);

  const aReconnected2 = await connect();
  aReconnected2.send({ type: 'join_playtest', requestId: 1, displayName: 'Alice', squadId: targetSquadId });
  const aRejoined2 = await aReconnected2.wait(m => m.type === 'joined' && m.requestId === 1);
  assert.equal(aRejoined2.roomId, bWaiting.roomId, 'rejoins the same waiting playtest lobby');
  assert.equal(aRejoined2.squadId, targetSquadId, 'keeps the same squad on reconnect');

  // Fresh link opens (without squadId) are still refused with MATCH_ALREADY_STARTED while match 1 runs.
  const newcomer = await connect();
  newcomer.send({ type: 'join_playtest', requestId: 1, displayName: 'Newcomer' });
  const refused = await newcomer.wait(m => m.type === 'error' && m.requestId === 1);
  assert.equal(refused.code, 'MATCH_ALREADY_STARTED');
  assert.equal(refused.fatal, false);
});

test('play_again from a finished playtest match returns ROOM_FULL when the next playtest lobby is full', async t => {
  const { postAdmin, connect } = await fixture(t, { roomCapacity: 1 });
  const [first, newcomer] = await Promise.all([connect(), connect()]);

  first.send({ type: 'join_playtest', requestId: 1, displayName: 'Alice' });
  const joined1 = await first.wait(m => m.type === 'joined' && m.requestId === 1);
  await postAdmin('/admin/api/match/start', { roomId: joined1.roomId });
  const start1 = await first.wait(m => m.type === 'match_start');
  await postAdmin('/admin/api/match/end', { roomId: joined1.roomId, matchId: start1.matchId });
  await first.wait(m => m.type === 'snapshot' && m.result);

  // Newcomer fills the 1-seat next playtest lobby before Alice clicks Play Again.
  newcomer.send({ type: 'join_playtest', requestId: 1, displayName: 'Newcomer' });
  await newcomer.wait(m => m.type === 'joined' && m.requestId === 1);

  first.send({ type: 'play_again', requestId: 2 });
  const err = await first.wait(m => m.type === 'error' && m.requestId === 2);
  assert.equal(err.code, 'ROOM_FULL');
  assert.equal(err.fatal, false);
});

test('normal Create Room, Join Room, and normal play_again stay independent of the playtest lobby and work after restart', async t => {
  const firstRun = await fixture(t, { roomCapacity: 4, countdownMs: 120, playAgainCountdownMs: 80 });
  const [playtester, host, guest] = await Promise.all([firstRun.connect(), firstRun.connect(), firstRun.connect()]);

  // Playtest lobby is open.
  playtester.send({ type: 'join_playtest', requestId: 1, displayName: 'Tester' });
  const ptJoined = await playtester.wait(m => m.type === 'joined' && m.requestId === 1);

  // Normal Create Room + Join Room work as before.
  host.send({ type: 'create_room', requestId: 1, displayName: 'Host' });
  const hostJoined = await host.wait(m => m.type === 'joined' && m.requestId === 1);
  assert.equal(hostJoined.playtest, undefined);
  assert.notEqual(hostJoined.roomId, ptJoined.roomId);
  assert.equal(new URL(hostJoined.inviteUrl).searchParams.get('invite'), hostJoined.inviteCode);

  guest.send({ type: 'join_room', requestId: 1, inviteCode: hostJoined.inviteCode, displayName: 'Guest' });
  const guestJoined = await guest.wait(m => m.type === 'joined' && m.requestId === 1);
  assert.equal(guestJoined.roomId, hostJoined.roomId);

  host.send({ type: 'client_ready', ready: true });
  guest.send({ type: 'client_ready', ready: true });
  const normalLobby = await host.wait(m => m.type === 'lobby_state' && m.seatCount === 2 &&
    m.squadMembers.every(member => member.ready));
  assert.equal(normalLobby.hostPlayerId, hostJoined.playerId);
  assert.equal(normalLobby.playtest, undefined);

  host.send({ type: 'start_match' });
  const normalStart = await host.wait(m => m.type === 'match_start');
  await guest.wait(m => m.type === 'match_start');

  // Normal match ends and host clicks play_again: enters a normal auto-starting play_again lobby, NOT the playtest lobby.
  await firstRun.postAdmin('/admin/api/match/end', { roomId: hostJoined.roomId, matchId: normalStart.matchId });
  await host.wait(m => m.type === 'snapshot' && m.result);
  host.send({ type: 'play_again', requestId: 2 });
  const hostAgain = await host.wait(m => m.type === 'joined' && m.requestId === 2);
  assert.notEqual(hostAgain.roomId, ptJoined.roomId);
  assert.equal(hostAgain.playtest, undefined);
  host.send({ type: 'client_ready', ready: true });
  await host.wait(m => m.type === 'match_start' && m.matchId !== normalStart.matchId, 'normal play_again auto-start');

  // Playtest lobby is still untouched and waiting for admin.
  assert.equal(firstRun.server.game.rooms.get(ptJoined.inviteCode).phase, 'lobby');

  // After a server restart/redeploy, a fresh server lets the fixed playtest link create a fresh lobby immediately.
  const secondRun = await fixture(t);
  const afterRestart = await secondRun.connect();
  afterRestart.send({ type: 'join_playtest', requestId: 1, displayName: 'AfterDeploy' });
  const fresh = await afterRestart.wait(m => m.type === 'joined' && m.requestId === 1);
  assert.equal(fresh.playtest, true);
  assert.equal(new URL(fresh.inviteUrl).searchParams.get('room'), 'playtest');
});

test('admin page roomCard identifies the playtest room in English and Chinese and keeps Start enabled', () => {
  const code = between('const STRINGS = {', 'const $ =')
    + between('function roomCard(', 'function showBots(')
    + between('function element(', 'function setOptions(')
    + between('function formatDuration(', 'function formatBytes(');

  const makeEl = (tag) => ({
    tag,
    className: '',
    textContent: '',
    disabled: false,
    children: [],
    attrs: {},
    listeners: {},
    classes: new Set(),
    classList: {
      add(...names) { for (const name of names) this.target.classes.add(name); }
    },
    append(...nodes) { this.children.push(...nodes); },
    setAttribute(name, value) { this.attrs[name] = value; },
    addEventListener(type, fn) { this.listeners[type] = fn; },
  });

  const runInLang = (language) => {
    const started = [];
    const context = vm.createContext({
      document: {
        createElement(tag) {
          const el = makeEl(tag);
          el.classList.target = el;
          return el;
        }
      },
      t(key, ...values) {
        const text = context.STRINGS[language][key] ?? context.STRINGS.en[key] ?? key;
        return typeof text === 'function' ? text(...values) : text;
      },
      command(room, name) { started.push({ roomId: room.roomId, name }); },
      openMatchEvents() {},
      render() {},
      botsRoomId: null,
      botsData: null,
      location: { hash: '' },
      formatWinner: () => 'no winner',
    });
    vm.runInContext(`${code}\nglobalThis.STRINGS = STRINGS;\nglobalThis.roomCard = roomCard;`, context);
    const card = context.roomCard({
      roomId: 'pt-room',
      inviteCode: 'PT1234',
      playtest: true,
      phase: 'lobby',
      humans: 5,
      connected: 5,
      ready: 5,
      bots: 0,
      alive: 0,
      ghosts: 0,
      countdownMs: null,
    });
    return { card, started };
  };

  const en = runInLang('en');
  assert.ok(en.card.className.includes('playtest'), 'playtest card has playtest class');
  const head = en.card.children[0];
  assert.ok(head.children.some(child => child.className === 'badge playtest' && child.textContent === 'Playtest'));
  assert.ok(head.children.some(child => child.className === 'room-time' && child.textContent === 'Waiting for admin'));
  const buttons = en.card.children.at(-1).children;
  const startBtn = buttons.find(btn => btn.textContent === 'Start');
  assert.ok(startBtn && !startBtn.disabled, 'Start button is enabled on playtest lobby card');
  startBtn.listeners.click();
  assert.deepEqual(en.started, [{ roomId: 'pt-room', name: 'start' }]);

  const zh = runInLang('zh');
  const zhHead = zh.card.children[0];
  assert.ok(zhHead.children.some(child => child.className === 'badge playtest' && child.textContent === '测试房'));
  assert.ok(zhHead.children.some(child => child.className === 'room-time' && child.textContent === '等待管理员开始'));
});
