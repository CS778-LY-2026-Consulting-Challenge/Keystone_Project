import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { WebSocket } from 'ws';
import { getMap } from '../src/maps.js';
import { createGameServer } from '../src/server.js';

const TOKEN = 'test-admin-token';

async function fixture(t, options = {}) {
  const server = createGameServer({ countdownMs: 150, adminToken: TOKEN, ...options });
  const { port } = await server.listen(0);
  t.after(() => server.close());
  const base = `http://127.0.0.1:${port}`;
  // token: null sends no Authorization header; authorization sends that header as it is.
  const admin = (path, { token = TOKEN, authorization = token === null ? undefined : `Bearer ${token}`, headers, ...init } = {}) =>
    fetch(`${base}${path}`, {
      ...init,
      headers: { ...headers, ...(authorization !== undefined && { Authorization: authorization }) }
    });
  // A binary client keeps its seat for 30 seconds after a disconnect. Its binary snapshots are skipped here.
  const connect = async ({ binary = false } = {}) => {
    const socket = new WebSocket(`ws://127.0.0.1:${port}/ws${binary ? '?snapshot=binary' : ''}`);
    const messages = [];
    socket.on('message', (data, isBinary) => { if (!isBinary) messages.push(JSON.parse(data)); });
    await once(socket, 'open');
    t.after(() => socket.terminate());
    return {
      socket,
      send(message) { socket.send(JSON.stringify({ v: 0, ...message })); },
      async wait(predicate) {
        for (let i = 0; i < 200; i++) {
          const message = messages.find(predicate);
          if (message) return message;
          await new Promise(resolve => setTimeout(resolve, 25));
        }
        throw new Error('Timed out waiting for message');
      }
    };
  };
  const state = async () => assertNoStore(await admin('/admin/api/state'), 200);
  // Polls the state until check returns something truthy, and returns that.
  const stateUntil = async (check) => {
    for (let i = 0; i < 200; i++) {
      const found = check(await state());
      if (found) return found;
      await new Promise(resolve => setTimeout(resolve, 25));
    }
    throw new Error('Timed out waiting for the admin state');
  };
  return { server, admin, connect, state, stateUntil };
}

async function assertNoStore(response, status) {
  assert.equal(response.status, status);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  assert.match(response.headers.get('content-type'), /^application\/json/);
  return response.json();
}

test('admin api is off when ADMIN_TOKEN is not set', async t => {
  for (const adminToken of [undefined, '', '  ']) {
    const { admin } = await fixture(t, { adminToken });
    await assertNoStore(await admin('/admin/api/state'), 503);
    await assertNoStore(await admin('/admin/api/state', { token: null }), 503);
  }
});

test('admin api rejects requests without the right token in the Authorization header', async t => {
  const { admin } = await fixture(t);
  const rejected = [
    admin('/admin/api/state', { token: null }),
    admin('/admin/api/state', { token: 'wrong' }),
    admin('/admin/api/state', { token: `${TOKEN}x` }),
    admin(`/admin/api/state?token=${TOKEN}`, { token: null }),
    admin('/admin/api/unknown', { token: null }),
    admin('/admin/api', { token: null }),
    admin('/admin/api/state', { authorization: TOKEN }),
    admin('/admin/api/state', { authorization: `Basic ${TOKEN}` }),
    admin('/admin/api/state', { authorization: `Bearer ${TOKEN} extra` })
  ];
  for (const response of await Promise.all(rejected)) {
    assert.deepEqual(await assertNoStore(response, 401), { error: 'unauthorized' });
    assert.equal(response.headers.get('www-authenticate'), 'Bearer');
  }
});

test('admin api accepts a token with spaces and ignores spaces around it', async t => {
  const { admin } = await fixture(t, { adminToken: ' my  secret ' });
  await assertNoStore(await admin('/admin/api/state', { authorization: 'Bearer my  secret' }), 200);
  await assertNoStore(await admin('/admin/api/state', { authorization: 'bearer   my  secret  ' }), 200);
  await assertNoStore(await admin('/admin/api/state', { authorization: 'Bearer my secret' }), 401);
  await assertNoStore(await admin('/admin/api/state', { authorization: 'Bearer my' }), 401);
});

test('admin api answers unknown routes and methods once the token is right', async t => {
  const { admin } = await fixture(t);
  await assertNoStore(await admin('/admin/api/unknown'), 404);
  await assertNoStore(await admin('/admin/api'), 404);
  for (const method of ['POST', 'PUT', 'DELETE']) {
    const response = await admin('/admin/api/state', { method });
    await assertNoStore(response, 405);
    assert.equal(response.headers.get('allow'), 'GET, HEAD');
  }
  const head = await admin('/admin/api/state', { method: 'HEAD' });
  assert.equal(head.status, 200);
  assert.equal(head.headers.get('cache-control'), 'no-store');
  assert.equal(await head.text(), '');
  assert.equal((await admin('/admin/api/state', { method: 'HEAD', token: null })).status, 401);
});

test('paths outside the admin api keep JSON answers without Express headers', async t => {
  const { admin } = await fixture(t);
  const health = await admin('/health', { token: null });
  assert.equal(health.status, 200);
  assert.deepEqual(await health.json(), { status: 'ok' });
  // /admin/apiary is not under /admin/api/, so it neither needs the token nor reaches the admin routes.
  for (const path of ['/admin/apiary', '/admin', '/nothing', '/ws']) {
    const response = await admin(path, { token: null });
    assert.equal(response.status, 404, path);
    assert.match(response.headers.get('content-type'), /^application\/json/);
    assert.deepEqual(await response.json(), { error: 'not found' });
  }
  for (const response of [health, await admin('/admin/api/state')]) {
    assert.equal(response.headers.get('x-powered-by'), null);
    assert.equal(response.headers.get('etag'), null);
  }
});

test('an error in an admin route answers JSON, keeps no-store and reports server errors', async t => {
  const errors = [];
  const { server, admin } = await fixture(t, { onError: error => errors.push(error) });
  let thrown;
  Object.defineProperty(server.game, 'settings', { get() { throw thrown; } });
  // A known 4xx keeps its status. A status Node has no name for, or a thrown non-Error, becomes 500.
  for (const [error, status, body] of [
    [new Error('boom'), 500, 'internal server error'],
    [Object.assign(new Error('teapot'), { status: 418 }), 418, "i'm a teapot"],
    [Object.assign(new Error('odd'), { status: 499 }), 500, 'internal server error'],
    ['a string', 500, 'internal server error']
  ]) {
    thrown = error;
    assert.deepEqual(await assertNoStore(await admin('/admin/api/state'), status), { error: body });
  }
  assert.deepEqual(errors.map(error => error.message ?? error), ['boom', 'odd', 'a string']);
});

test('admin state reports settings, metrics, lobbies and matches', async t => {
  const { server, admin, connect } = await fixture(t, { matchDurationMs: 210_000 });

  const empty = await assertNoStore(await admin('/admin/api/state'), 200);
  assert.deepEqual(empty.totals, { rooms: 0, lobby: 0, playing: 0, finished: 0, humans: 0, bots: 0, alive: 0, ghosts: 0 });
  assert.deepEqual(empty.rooms, []);
  assert.deepEqual(Object.keys(empty.metrics).sort(), ['connections', 'cpuPercent', 'outgoingBytesPerSecond', 'tickDurationMs']);
  assert.ok(Number.isInteger(empty.uptimeSeconds));
  assert.deepEqual(empty.nextMatchSettings, {
    map: { name: null, width: 100, height: 100 }, movementSpeed: 5, countdownMs: 150, matchDurationMs: 210_000,
    collapseStartMs: 60_000, collapseIntervalMs: 15_000, finalStageAtMs: server.game.finalStageMs,
    ghostsEnabled: false, ghostBombCooldownMs: 10_000
  });

  // One room stays in the lobby, the other starts a match.
  const waiting = await connect();
  waiting.send({ type: 'create_room', displayName: 'Waiting', requestId: 1 });
  await waiting.wait(m => m.type === 'joined');
  const host = await connect();
  host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
  await host.wait(m => m.type === 'joined');
  host.send({ type: 'client_ready', ready: true });
  await host.wait(m => m.type === 'lobby_state' && m.squadMembers[0].ready);
  host.send({ type: 'start_match' });
  const { matchId } = await host.wait(m => m.type === 'match_start');

  const state = await assertNoStore(await admin('/admin/api/state'), 200);
  assert.equal(state.metrics.connections, 2);
  assert.deepEqual(state.totals, { rooms: 2, lobby: 1, playing: 1, finished: 0, humans: 2, bots: 98, alive: 99, ghosts: 0 });
  const lobby = state.rooms.find(room => room.phase === 'lobby');
  assert.deepEqual({ ...lobby, roomId: undefined, inviteCode: undefined },
    { roomId: undefined, inviteCode: undefined, phase: 'lobby', humans: 1, connected: 1, ready: 0, bots: 0, alive: 0, ghosts: 0, countdownMs: null });
  const match = state.rooms.find(room => room.phase === 'playing');
  assert.equal(match.matchId, matchId);
  assert.deepEqual({ humans: match.humans, connected: match.connected, bots: match.bots, alive: match.alive, ghosts: match.ghosts },
    { humans: 1, connected: 1, bots: 98, alive: 99, ghosts: 0 });
  assert.equal(match.result, null);
  assert.equal(match.elapsedMs + match.remainingMs, 210_000);
  assert.deepEqual(match.settings, state.nextMatchSettings);

  // Knocked-out players no longer count as alive.
  const room = [...server.game.rooms.values()].find(r => r.matchId === matchId);
  const hostSquad = [...room.members][0].player.squadId;
  room.players.filter(player => player.squadId !== hostSquad).slice(0, 3).forEach(player => { player.hp = 0; });
  const after = await assertNoStore(await admin('/admin/api/state'), 200);
  assert.equal(after.rooms.find(r => r.matchId === matchId).alive, 96);
});

test('admin ghost settings validate updates and stay fixed once a match starts', async t => {
  const { admin, connect, state } = await fixture(t);
  const configure = (config, options) => admin('/admin/api/config', {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(config), ...options
  });
  await assertNoStore(await configure({ ghostsEnabled: true }, { token: null }), 401);
  await assertNoStore(await configure({}, { body: '{' }), 400);
  await assertNoStore(await configure({ ghostsEnabled: 'a'.repeat(1024) }), 413);
  const getConfig = await admin('/admin/api/config');
  await assertNoStore(getConfig, 405);
  assert.equal(getConfig.headers.get('allow'), 'POST');
  for (const config of [{}, [], { ghostsEnabled: 'true' }, { ghostBombCooldownMs: 9999 },
    { ghostBombCooldownMs: 10000.5 }, { ghostsEnabled: true, movementSpeed: 20 },
    { collapseStartMs: 5000 }, { collapseIntervalMs: 5000 }]) {
    await assertNoStore(await configure(config), 400);
  }
  const defaults = (await state()).nextMatchSettings;
  assert.equal(defaults.ghostsEnabled, false);
  assert.equal(defaults.ghostBombCooldownMs, 10_000);

  const makeLobby = async displayName => {
    const host = await connect({ binary: true });
    host.send({ type: 'create_room', displayName, requestId: 1 });
    await host.wait(m => m.type === 'joined');
    host.send({ type: 'client_ready', ready: true });
    await host.wait(m => m.type === 'lobby_state' && m.squadMembers[0].ready);
    return host;
  };
  const startMatch = async host => {
    host.send({ type: 'start_match' });
    return host.wait(m => m.type === 'match_start');
  };
  const firstHost = await makeLobby('First');
  const secondHost = await makeLobby('Second');
  const first = await startMatch(firstHost);
  const toggle = await assertNoStore(await configure({ ghostsEnabled: true }), 200);
  assert.equal(toggle.nextMatchSettings.ghostBombCooldownMs, 10_000);
  const { nextMatchSettings } = await assertNoStore(await configure({ ghostBombCooldownMs: 15_000 }), 200);
  assert.equal(nextMatchSettings.ghostsEnabled, true);
  assert.equal(nextMatchSettings.ghostBombCooldownMs, 15_000);
  const second = await startMatch(secondHost);
  assert.equal(first.ghostsEnabled, false);
  assert.equal(first.ghostBombCooldownMs, 10_000);
  assert.equal(second.ghostsEnabled, true);
  assert.equal(second.ghostBombCooldownMs, 15_000);

  const resumed = await connect({ binary: true });
  resumed.send({ type: 'resume_match', token: first.resumeToken });
  const resumedStart = await resumed.wait(m => m.type === 'match_start');
  assert.equal(resumedStart.matchId, first.matchId);
  assert.equal(resumedStart.ghostsEnabled, false);
  assert.equal(resumedStart.ghostBombCooldownMs, 10_000);
  const { rooms } = await state();
  assert.deepEqual(rooms.find(room => room.matchId === first.matchId).settings, defaults);
  assert.deepEqual(rooms.find(room => room.matchId === second.matchId).settings, nextMatchSettings);
});

test('admin state shows the lobby countdown', async t => {
  // A full room of ready players starts the countdown by itself.
  const { admin, connect } = await fixture(t, { countdownMs: 60_000, roomCapacity: 3 });
  const host = await connect();
  host.send({ type: 'create_room', displayName: 'A', requestId: 1 });
  const { inviteCode } = await host.wait(m => m.type === 'joined');
  const others = [await connect(), await connect()];
  others.forEach((client, i) => client.send({ type: 'join_room', inviteCode, displayName: `B${i}`, requestId: 1 }));
  for (const client of [host, ...others]) client.send({ type: 'client_ready', ready: true });
  await host.wait(m => m.type === 'lobby_state' && m.countdownMs !== null);
  const { rooms: [lobby] } = await (await admin('/admin/api/state')).json();
  assert.equal(lobby.ready, 3);
  assert.ok(lobby.countdownMs > 0 && lobby.countdownMs <= 60_000);
});

test('admin state follows a match through a disconnect, an expired seat and the finish', async t => {
  const { server, connect, state, stateUntil } = await fixture(t, { map: getMap('island') });
  const host = await connect();
  host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
  const { inviteCode, squadId } = await host.wait(m => m.type === 'joined');
  const guest = await connect({ binary: true });
  guest.send({ type: 'join_room', inviteCode, displayName: 'Guest', requestId: 1 });
  await guest.wait(m => m.type === 'joined');
  for (const client of [host, guest]) client.send({ type: 'client_ready', ready: true });
  await host.wait(m => m.type === 'lobby_state' && m.squadMembers.length === 2 && m.squadMembers.every(member => member.ready));
  host.send({ type: 'start_match' });
  const { matchId } = await host.wait(m => m.type === 'match_start');
  const room = [...server.game.rooms.values()].find(r => r.matchId === matchId);
  const roomIn = ({ rooms }) => rooms.find(r => r.matchId === matchId);

  const started = roomIn(await state());
  assert.deepEqual({ humans: started.humans, connected: started.connected, bots: started.bots, alive: started.alive },
    { humans: 2, connected: 2, bots: 97, alive: 99 });
  assert.deepEqual(started.settings.map, { name: 'island', width: 100, height: 100 });
  const later = await stateUntil(s => roomIn(s).elapsedMs > started.elapsedMs && roomIn(s));
  assert.equal(later.elapsedMs + later.remainingMs, later.settings.matchDurationMs);

  // The guest drops out but keeps the seat, then the seat expires: still two human seats.
  guest.socket.terminate();
  const dropped = await stateUntil(s => roomIn(s).connected === 1 && roomIn(s));
  assert.equal(dropped.humans, 2);
  assert.equal(dropped.alive, 98);
  for (const member of room.members) if (!member.connected) member.resumeUntil = 0;
  await stateUntil(() => room.members.size === 1);
  assert.deepEqual((({ humans, connected }) => ({ humans, connected }))(roomIn(await state())), { humans: 2, connected: 1 });

  // Every other squad is knocked out, so the host's squad wins.
  for (const player of room.players) if (player.squadId !== squadId) player.hp = 0;
  const done = await stateUntil(s => s.totals.finished === 1 && s);
  assert.deepEqual({ playing: done.totals.playing, finished: done.totals.finished, alive: done.totals.alive }, { playing: 0, finished: 1, alive: 2 });
  const finished = roomIn(done);
  assert.equal(finished.phase, 'finished');
  assert.deepEqual(finished.result, { winnerSquadId: squadId, reason: 'last_squad' });
  await new Promise(resolve => setTimeout(resolve, 150));
  const after = roomIn(await state());
  assert.deepEqual([after.elapsedMs, after.remainingMs], [finished.elapsedMs, finished.remainingMs], 'timers stop when the match finishes');
});
