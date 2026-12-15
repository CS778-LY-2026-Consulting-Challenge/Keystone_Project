import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { mkdir, mkdtemp, readFile, rm, rmdir, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { WebSocket } from 'ws';
import snapshotReader from '../../shared/snapshot-reader.js';
import { getMap } from '../src/maps.js';
import { DEFAULT_ENABLED_POWER_UPS, POWER_UP_KINDS } from '../src/power-ups.js';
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
  const connect = async ({ binary = false, shortGhostCooldown = true, ghostControls = false, ghostDeadline = false } = {}) => {
    const query = new URLSearchParams();
    if (binary) query.set('snapshot', binary === true ? 'binary' : binary);
    if (binary === 'binary-v2') query.set('squadRank', '1');
    if (shortGhostCooldown) query.set('ghostCooldown5s', '1');
    if (ghostControls) query.set('ghosts', '1');
    if (ghostDeadline) query.set('ghostDeadline', '1');
    const socket = new WebSocket(`ws://127.0.0.1:${port}/ws?${query}`);
    const messages = [];
    let match;
    socket.on('message', (data, isBinary) => {
      if (isBinary && binary !== 'binary-v2') return;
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

const post = body => ({ method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });

test('admin commands isolate rooms, reload settings, restart clients and publish a final result', async t => {
  const { server, admin, connect, stateUntil } = await fixture(t);
  const host = await connect({ binary: 'binary-v2' });
  const guest = await connect();
  const dropped = await connect({ binary: true });
  const other = await connect();
  host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
  other.send({ type: 'create_room', displayName: 'Other', requestId: 1 });
  const { roomId, inviteCode, playerId, squadId } = await host.wait(m => m.type === 'joined');
  const { roomId: otherId } = await other.wait(m => m.type === 'joined');
  for (const client of [guest, dropped]) client.send({ type: 'join_room', inviteCode, displayName: 'Guest', requestId: 1 });
  await Promise.all([guest, dropped].map(client => client.wait(m => m.type === 'joined')));
  const command = (type, body = { roomId }) => admin(`/admin/api/match/${type}`, post(body));
  await assertNoStore(await admin('/admin/api/match/start', { ...post({ roomId }), token: null }), 401);
  await assertNoStore(await command('start', {}), 400);
  await assertNoStore(await command('start', { roomId: 'missing' }), 404);
  await assertNoStore(await command('end', { roomId: otherId }), 409);
  await assertNoStore(await command('reset', { roomId: otherId }), 409);
  await assertNoStore(await admin('/admin/api/config', post({ ghostsEnabled: true })), 200);
  const first = await assertNoStore(await command('start'), 200);
  assert.equal(first.settings.ghostsEnabled, true);
  await assertNoStore(await command('start'), 409);
  const original = await host.wait(m => m.type === 'match_start');
  const originalDrop = await dropped.wait(m => m.type === 'match_start');
  assert.equal(original.matchId, first.matchId);
  dropped.socket.terminate();
  await stateUntil(({ rooms }) => rooms.find(room => room.roomId === roomId).connected === 2);
  const room = server.game.rooms.get(inviteCode);
  const hostSeat = [...room.members].find(client => client.player.playerId === playerId);
  server.game.handle(hostSeat, { type: 'input', seq: 7, move: 'up', placeBomb: true });
  await assertNoStore(await admin('/admin/api/config', post({ ghostsEnabled: false })), 200);
  const restarted = await assertNoStore(await command('reset'), 200);
  assert.equal(restarted.settings.ghostsEnabled, false);
  assert.equal(restarted.humans, 2);
  assert.notEqual(restarted.matchId, first.matchId);
  const newStart = await host.wait(m => m.type === 'match_start' && m.matchId === restarted.matchId);
  assert.notEqual(newStart.resumeToken, original.resumeToken);
  assert.ok(!server.game.resumeSeats.has(original.resumeToken) && !server.game.resumeSeats.has(originalDrop.resumeToken));
  const opening = await host.wait(m => m.type === 'snapshot' && m.matchId === restarted.matchId && m.tick === 0);
  assert.equal(opening.fullTiles.length, 10_000);
  assert.equal(opening.ackSeq, 7);
  assert.equal(opening.players.find(player => player.playerId === playerId).hp, 3);
  await guest.wait(m => m.type === 'snapshot' && m.matchId === restarted.matchId && m.tick === 0);
  assert.equal((await stateUntil(({ rooms }) => rooms.find(room => room.roomId === otherId))).phase, 'lobby');

  // Leave one squad ahead on hearts. All squads are still alive when the admin ends the match.
  for (const player of room.players) if (player.squadId !== squadId) player.hp = 1;
  const ended = await assertNoStore(await command('end'), 200);
  assert.deepEqual(ended.result, { winnerSquadId: null, reason: 'time_limit' });
  const final = await host.wait(m => m.type === 'snapshot' && m.matchId === restarted.matchId && m.result?.reason === 'time_limit');
  assert.deepEqual(final.result, ended.result);
  assert.equal(final.squadRank, 1);
  await assertNoStore(await command('end'), 409);

  // Resetting a finished room starts a new match without emitting a second match_end for the finished match.
  const afterFinish = await assertNoStore(await command('reset'), 200);
  assert.equal(afterFinish.phase, 'playing');
  assert.equal(afterFinish.result, null);
  assert.notEqual(afterFinish.matchId, restarted.matchId);
  await host.wait(m => m.type === 'snapshot' && m.matchId === afterFinish.matchId && m.tick === 0);

  const { events } = await assertNoStore(await admin('/admin/api/events'), 200);
  const matchEvents = events.filter(event => event.type === 'match_start' || event.type === 'match_end');
  assert.deepEqual(matchEvents.map(event => [event.type, event.reason, event.matchId]), [
    ['match_start', 'admin_start', first.matchId], ['match_end', 'admin_reset', first.matchId],
    ['match_start', 'admin_reset', restarted.matchId], ['match_end', 'admin_end', restarted.matchId],
    ['match_start', 'admin_reset', afterFinish.matchId]
  ]);
  assert.equal(matchEvents[0].settings.ghostsEnabled, true);
  assert.equal(matchEvents[2].settings.ghostsEnabled, false);
  assert.equal(matchEvents[3].winnerSquadId, null);
  assert.equal(matchEvents[3].elapsedMs, ended.elapsedMs);
  assert.equal(matchEvents[3].humans + matchEvents[3].bots, 99);
});

test('match events have their own window and stay scoped to the match when a room resets', async t => {
  const { server, admin } = await fixture(t);
  const { game } = server;
  t.mock.method(game, 'tick', () => {});
  const createRoom = displayName => {
    const client = game.connect(() => {});
    game.handle(client, { type: 'create_room', displayName });
    return client.room;
  };
  const first = createRoom('First');
  const second = createRoom('Second');
  game.controlMatch(first, 'start');
  game.controlMatch(second, 'start');
  const originalId = first.matchId;
  const matchEvents = (matchId, params = '') => admin(`/admin/api/events?matchId=${matchId}${params}`);

  game.recordEvent(first, 'hit', { index: 1 });
  for (let index = 0; index < 205; index++) game.recordEvent(second, 'hit', { index });
  const { events: global } = await assertNoStore(await admin('/admin/api/events?limit=200'), 200);
  assert.ok(global.every(event => event.matchId === second.matchId));
  const { events: original } = await assertNoStore(await matchEvents(originalId), 200);
  assert.deepEqual(original.map(event => event.type), ['match_start', 'hit']);
  assert.ok(original.every(event => event.matchId === originalId));
  const { events: other } = await assertNoStore(await matchEvents(second.matchId, '&limit=200'), 200);
  assert.deepEqual(other.map(event => event.index), Array.from({ length: 200 }, (_, index) => index + 5));
  await assertNoStore(await matchEvents(originalId, '&matchId=duplicate'), 400);
  await assertNoStore(await admin(`/admin/api/events?matchId=${originalId}`, { token: null }), 401);

  game.controlMatch(first, 'end');
  const { events: finished } = await assertNoStore(await matchEvents(originalId, '&limit=1'), 200);
  assert.deepEqual(finished.map(event => event.type), ['match_end']);
  game.controlMatch(first, 'reset');
  await assertNoStore(await matchEvents(originalId), 404);
  const { events: replacement } = await assertNoStore(await matchEvents(first.matchId), 200);
  assert.deepEqual(replacement.map(event => [event.type, event.matchId]), [['match_start', first.matchId]]);
  game.discardRoom(second);
  await assertNoStore(await matchEvents(second.matchId), 404);
});

test('recent events wrap at 200 while JSONL retains all events across server restarts', async t => {
  const directory = await mkdtemp(join(tmpdir(), 'keystone-event-test-'));
  const eventLogPath = join(directory, 'events.jsonl');
  const create = () => createGameServer({ adminToken: TOKEN, eventLogPath });
  let server = create();
  t.after(async () => {
    await server.close();
    await rm(eventLogPath, { force: true });
    await rmdir(directory);
  });
  let address = await server.listen(0);
  const request = (path, token = TOKEN) => fetch(`http://127.0.0.1:${address.port}/admin/api/${path}`, {
    headers: { Authorization: `Bearer ${token}` }
  });
  const emptyLog = await request('log');
  assert.equal(emptyLog.status, 200);
  assert.equal(emptyLog.headers.get('cache-control'), 'no-store');
  assert.match(emptyLog.headers.get('content-type'), /^application\/x-ndjson/);
  assert.equal(await emptyLog.text(), '');
  for (let i = 0; i < 105; i++) {
    const client = server.game.connect(() => {});
    server.game.handle(client, { type: 'create_room', displayName: `Guest ${i}` });
    server.game.disconnect(client);
  }
  await assertNoStore(await request('events', 'wrong'), 401);
  await assertNoStore(await request('log', 'wrong'), 401);
  for (const limit of ['0', '201', '1.5', '1&limit=2']) {
    await assertNoStore(await request(`events?limit=${limit}`), 400);
  }
  const { events: recent } = await assertNoStore(await request('events?limit=200'), 200);
  assert.equal(recent.length, 200);
  assert.ok(recent.every(event => !('displayName' in event)));
  assert.deepEqual(await assertNoStore(await request('events'), 200), { events: recent.slice(-50) });
  assert.deepEqual(await assertNoStore(await request('events?limit=1'), 200), { events: recent.slice(-1) });

  async function download() {
    const response = await request('log');
    assert.equal(response.status, 200);
    assert.equal(response.headers.get('cache-control'), 'no-store');
    assert.match(response.headers.get('content-type'), /^application\/x-ndjson/);
    assert.match(response.headers.get('content-disposition'), /attachment;.*events\.jsonl/);
    const body = await response.text();
    assert.ok(!body.includes('Guest '));
    assert.ok(body.endsWith('\n'));
    assert.ok(!body.includes('127.0.0.1') && !body.includes(TOKEN));
    return body.trimEnd().split('\n').map(line => JSON.parse(line));
  }
  const history = await download();
  assert.equal(history.length, 210);
  assert.deepEqual(history.slice(-200), recent);
  await server.close();
  server = create();
  address = await server.listen(0);
  assert.deepEqual(await assertNoStore(await request('events'), 200), { events: [] });
  assert.deepEqual(await download(), history);
});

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
  // /admin itself is the admin page (#75); other paths under /admin are not.
  for (const path of ['/admin/apiary', '/admin/missing.js', '/nothing', '/ws']) {
    const response = await admin(path, { token: null });
    assert.equal(response.status, 404, path);
    assert.match(response.headers.get('content-type'), /^application\/json/);
    assert.deepEqual(await response.json(), { error: 'not found' });
  }
  for (const response of [health, await admin('/admin/api/state'), await admin('/admin', { token: null })]) {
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
  assert.deepEqual(Object.keys(empty.metrics).sort(), [
    'connections', 'cpuPercent', 'memoryHeapUsedBytes', 'memoryRssBytes',
    'outgoingBytesPerSecond', 'reconnects', 'tickDurationMs'
  ]);
  assert.equal(empty.metrics.reconnects, 0);
  assert.ok(Number.isSafeInteger(empty.metrics.memoryRssBytes) && empty.metrics.memoryRssBytes > 0);
  assert.ok(Number.isSafeInteger(empty.metrics.memoryHeapUsedBytes) && empty.metrics.memoryHeapUsedBytes > 0);
  assert.ok(Number.isInteger(empty.uptimeSeconds));
  assert.deepEqual(empty.nextMatchSettings, {
    map: { name: null, width: 100, height: 100 }, movementSpeed: 5, countdownMs: 150, matchDurationMs: 210_000,
    zonesEnabled: true, zoneWarningMs: 5000, outerZoneOpenMs: 45000, centerZoneOpenMs: 90000,
    collapseStartMs: 60_000, collapseIntervalMs: 15_000, finalStageAtMs: server.game.finalStageMs,
    ghostsEnabled: false, ghostBombCooldownMs: 5_000, ghostPlayEndsAtMs: 150_000,
    botFillEnabled: true, maxBots: 98, botMix: null,
    powerUpShare: 0.8,
    enabledPowerUps: DEFAULT_ENABLED_POWER_UPS
  });
  // The settings page uses these slot indexes to preview the same waves a new match will run.
  assert.deepEqual(empty.collapseWaveOffsets, server.game.collapseWaves.map(wave =>
    (wave.atMs - empty.nextMatchSettings.collapseStartMs) / empty.nextMatchSettings.collapseIntervalMs));
  assert.ok(empty.collapseWaveOffsets.length > 0);
  assert.equal(empty.collapseWaveOffsets[0], 0);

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

test('admin state reports per-interval tick p95 and expires history by sample time', async t => {
  let now = 0;
  t.mock.method(performance, 'now', () => now);
  t.mock.timers.enable({ apis: ['setInterval'] });
  const { server, state } = await fixture(t, { autoTick: false });
  t.mock.method(server.game, 'tick', () => {
    now += now === 1_500 ? 50 : now > 1_000 ? 12 : 2;
  });

  assert.deepEqual((await state()).metricHistory, { endMs: 0, windowMs: 300_000, samples: [] });
  for (let at = 50; at <= 2_000; at += 50) {
    now = at;
    server.tick();
    t.mock.timers.tick(50);
  }

  const { metrics, metricHistory } = await state();
  const [first, second] = metricHistory.samples;
  assert.equal(metricHistory.samples.length, 2);
  assert.ok(first[0] < second[0] && second[0] <= metricHistory.endMs);
  assert.equal(first[1], 2);
  assert.equal(second[1], 12, 'one slow tick falls above the 95th percentile of 20 ticks');
  assert.ok(first[2] > 0, 'the earlier state request contributed outgoing traffic');
  assert.equal(second[2], Math.round(metrics.outgoingBytesPerSecond));

  now = first[0] + metricHistory.windowMs + 1;
  assert.deepEqual((await state()).metricHistory.samples, [second]);
  now = second[0] + metricHistory.windowMs + 1;
  assert.deepEqual((await state()).metricHistory.samples, []);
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
  for (const config of [{}, [], { ghostsEnabled: 'true' }, { ghostBombCooldownMs: 4999 },
    { ghostBombCooldownMs: 5000.5 }, { ghostsEnabled: true, movementSpeed: 20 },
    { collapseStartMs: 4999 }, { collapseIntervalMs: 4999 }, { collapseStartMs: 10000.5 },
    { collapseIntervalMs: '15000' }, { collapseStartMs: 180_001 }, { collapseIntervalMs: 30_001 },
    { collapseStartMs: 260_001, collapseIntervalMs: 5_000 }, { botFillEnabled: 'false' },
    { botFillEnabled: 0 }, { botFillEnabled: null }, { maxBots: -1 }, { maxBots: 99 },
    { maxBots: 10.5 }, { maxBots: '10' }, { maxBots: null }, { maxBots: true },
    { botMix: 'advanced' },
    { botMix: { beginner: 50, regular: 50 } }, { botMix: { beginner: 50, regular: 40, advanced: 9 } },
    { botMix: { beginner: 50.5, regular: 39.5, advanced: 10 } }, { botMix: { beginner: -10, regular: 100, advanced: 10 } },
    { botMix: { beginner: 50, regular: 40, advanced: 10, expert: 0 } }, { ghostsEnabled: true, botMix: [] }]) {
    await assertNoStore(await configure(config), 400);
  }
  const defaults = (await state()).nextMatchSettings;
  assert.equal(defaults.ghostsEnabled, false);
  assert.equal(defaults.ghostBombCooldownMs, 5_000);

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
  const toggle = await assertNoStore(await configure({ ghostsEnabled: true, ghostBombCooldownMs: 5_000 }), 200);
  assert.equal(toggle.nextMatchSettings.ghostBombCooldownMs, 5_000);
  const { nextMatchSettings } = await assertNoStore(await configure({ ghostBombCooldownMs: 15_000 }), 200);
  assert.equal(nextMatchSettings.ghostsEnabled, true);
  assert.equal(nextMatchSettings.ghostBombCooldownMs, 15_000);
  const second = await startMatch(secondHost);
  assert.equal(first.ghostsEnabled, false);
  assert.equal(first.ghostBombCooldownMs, 5_000);
  assert.equal(second.ghostsEnabled, true);
  assert.equal(second.ghostBombCooldownMs, 15_000);

  const resumed = await connect({ binary: true });
  resumed.send({ type: 'resume_match', token: first.resumeToken });
  const resumedStart = await resumed.wait(m => m.type === 'match_start');
  assert.equal(resumedStart.matchId, first.matchId);
  assert.equal(resumedStart.ghostsEnabled, false);
  assert.equal(resumedStart.ghostBombCooldownMs, 5_000);
  const { rooms, metrics } = await state();
  assert.equal(metrics.reconnects, 1);
  assert.deepEqual(rooms.find(room => room.matchId === first.matchId).settings, defaults);
  assert.deepEqual(rooms.find(room => room.matchId === second.matchId).settings, nextMatchSettings);
});

test('WebSocket ghostDeadline opt-in selects a compatible room deadline', async t => {
  const { admin, connect } = await fixture(t);
  await assertNoStore(await admin('/admin/api/config', post({ ghostsEnabled: true })), 200);

  for (const guests of [
    { ghostControls: true, ghostDeadline: false },
    { ghostControls: false, ghostDeadline: false },
    { ghostControls: true, ghostDeadline: true },
  ]) {
    const host = await connect({ binary: 'binary-v2', ghostControls: true, ghostDeadline: true });
    const guest = await connect({ binary: 'binary-v2', ...guests });
    host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
    const { roomId, inviteCode } = await host.wait(m => m.type === 'joined');
    guest.send({ type: 'join_room', displayName: 'Guest', inviteCode, requestId: 1 });
    await guest.wait(m => m.type === 'joined');
    await assertNoStore(await admin('/admin/api/match/start', post({ roomId })), 200);
    const hostStart = await host.wait(m => m.type === 'match_start');
    const guestStart = await guest.wait(m => m.type === 'match_start');
    const usesLegacyDeadline = guests.ghostControls && !guests.ghostDeadline;
    const expected = usesLegacyDeadline ? hostStart.finalStageAtMs : hostStart.matchDurationMs - 60_000;
    assert.equal(hostStart.ghostPlayEndsAtMs, expected);
    assert.equal(guestStart.ghostPlayEndsAtMs, guests.ghostDeadline ? expected : undefined);
    assert.equal(guestStart.ghostControls, guests.ghostControls || undefined);
  }
});

test('admin collapse timing updates next matches without altering running matches', async t => {
  const { server, admin, connect, state } = await fixture(t);
  const configure = config => admin('/admin/api/config', {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(config)
  });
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

  const defaults = (await state()).nextMatchSettings;
  const firstHost = await makeLobby('First');
  const secondHost = await makeLobby('Second');
  const first = await startMatch(firstHost);

  // Combined payload with invalid collapse timing must reject without toggling ghosts.
  await assertNoStore(await configure({ ghostsEnabled: true, collapseStartMs: 200_000 }), 400);
  assert.equal((await state()).nextMatchSettings.ghostsEnabled, false);

  // Update both collapse fields together, then refine collapseStartMs alone.
  const firstUpdate = await assertNoStore(await configure({ zonesEnabled: false, collapseStartMs: 15_000, collapseIntervalMs: 10_000 }), 200);
  assert.equal(firstUpdate.nextMatchSettings.collapseStartMs, 15_000);
  assert.equal(firstUpdate.nextMatchSettings.collapseIntervalMs, 10_000);
  assert.equal(firstUpdate.nextMatchSettings.finalStageAtMs, 15_000 + 8 * 10_000 - 5_000);

  const { nextMatchSettings } = await assertNoStore(await configure({ collapseStartMs: 10_000 }), 200);
  assert.equal(nextMatchSettings.collapseStartMs, 10_000);
  assert.equal(nextMatchSettings.collapseIntervalMs, 10_000);
  assert.equal(nextMatchSettings.finalStageAtMs, 85_000);
  assert.equal(server.game.finalStageMs, 85_000);
  const preview = await state();
  assert.deepEqual(preview.collapseWaveOffsets, server.game.collapseWaves.map(wave =>
    (wave.atMs - preview.nextMatchSettings.collapseStartMs) / preview.nextMatchSettings.collapseIntervalMs));
  assert.equal(preview.collapseWaveOffsets.at(-1), server.game.collapseWaves.length - 1);

  // Start the second match (which was already in the lobby before the config change).
  const second = await startMatch(secondHost);
  assert.equal(first.finalStageAtMs, defaults.finalStageAtMs);
  assert.equal(second.finalStageAtMs, 85_000);

  // Verify the running first match keeps its original waves while the new match collapses at 10 s.
  const rooms = [...server.game.rooms.values()];
  const firstRoom = rooms.find(room => room.matchId === first.matchId);
  const secondRoom = rooms.find(room => room.matchId === second.matchId);
  assert.equal(firstRoom.collapseWaves[0].atMs, 60_000);
  assert.equal(secondRoom.collapseWaves[0].atMs, 10_000);

  // Advance both rooms to 10 s (tick 200): only the second room collapses wave 0.
  firstRoom.tick = 199;
  secondRoom.tick = 199;
  server.game.tick();
  assert.equal(firstRoom.collapseWave, 0);
  assert.equal(secondRoom.collapseWave, 1);

  // Advance the first room to 60 s (tick 1200): it collapses on its original schedule.
  firstRoom.tick = 1199;
  server.game.tick();
  assert.equal(firstRoom.collapseWave, 1);

  // Resuming the first match keeps its original finalStageAtMs; resetting it applies the new schedule.
  const resumed = await connect({ binary: true });
  resumed.send({ type: 'resume_match', token: first.resumeToken });
  const resumedStart = await resumed.wait(m => m.type === 'match_start');
  assert.equal(resumedStart.finalStageAtMs, defaults.finalStageAtMs);

  const resetReply = await assertNoStore(await admin('/admin/api/match/reset', {
    method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ roomId: firstRoom.roomId, matchId: first.matchId })
  }), 200);
  assert.deepEqual(resetReply.settings, nextMatchSettings);
  assert.equal(firstRoom.collapseWaves[0].atMs, 10_000);
});

test('match start keeps older clients compatible with the five-second ghost default', async t => {
  const { admin, connect, state } = await fixture(t);

  const start = async (shortGhostCooldowns) => {
    const clients = [];
    for (const shortGhostCooldown of shortGhostCooldowns) {
      clients.push(await connect({ binary: 'binary-v2', shortGhostCooldown }));
    }
    const [host, guest] = clients;
    host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
    const { roomId, inviteCode } = await host.wait(m => m.type === 'joined');
    if (guest) {
      guest.send({ type: 'join_room', displayName: 'Guest', requestId: 1, inviteCode });
      await guest.wait(m => m.type === 'joined');
    }
    await assertNoStore(await admin('/admin/api/match/start', post({ roomId })), 200);
    const starts = await Promise.all(clients.map(client => client.wait(m => m.type === 'match_start')));
    return { roomId, starts };
  };

  const legacy = await start([false]);
  assert.equal(legacy.starts[0].ghostsEnabled, false);
  assert.equal(legacy.starts[0].ghostBombCooldownMs, 10_000);

  await assertNoStore(await admin('/admin/api/config', post({ ghostsEnabled: true })), 200);
  const mixed = await start([true, false]);
  assert.deepEqual(mixed.starts.map(match => match.ghostBombCooldownMs), [10_000, 10_000]);

  const modern = await start([true, true]);
  assert.deepEqual(modern.starts.map(match => match.ghostBombCooldownMs), [5_000, 5_000]);

  // A client that uses an older build to resume a short-cooldown match can still read match_start.
  const resumed = await connect({ binary: 'binary-v2', shortGhostCooldown: false });
  resumed.send({ type: 'resume_match', token: modern.starts[0].resumeToken });
  assert.equal((await resumed.wait(m => m.type === 'match_start')).ghostBombCooldownMs, 10_000);

  const current = await state();
  const cooldownOf = ({ roomId }) => current.rooms.find(room => room.roomId === roomId).settings.ghostBombCooldownMs;
  assert.deepEqual([cooldownOf(legacy), cooldownOf(mixed), cooldownOf(modern)], [10_000, 10_000, 5_000]);
  assert.equal(current.nextMatchSettings.ghostBombCooldownMs, 5_000);
});

test('admin ghost settings are restored by a fresh server', async t => {
  const directory = await mkdtemp(join(tmpdir(), 'keystone-ghost-config-'));
  const ghostConfigPath = join(directory, 'ghost-config.json');
  t.after(async () => {
    await rm(ghostConfigPath, { force: true });
    await rmdir(directory);
  });
  const saved = { ghostsEnabled: true, ghostBombCooldownMs: 15_000 };

  await t.test('save each field independently', async t => {
    const { admin } = await fixture(t, { ghostConfigPath });
    await assertNoStore(await admin('/admin/api/config', post({ ghostsEnabled: true })), 200);
    await assertNoStore(await admin('/admin/api/config', post({ ghostBombCooldownMs: 15_000 })), 200);
    await assertNoStore(await admin('/admin/api/config', post({ ghostBombCooldownMs: 1 })), 400);
    assert.deepEqual(JSON.parse(await readFile(ghostConfigPath, 'utf8')), saved);
  });

  await t.test('load both fields after closing the first server', async t => {
    const { state } = await fixture(t, { ghostConfigPath });
    const { ghostsEnabled, ghostBombCooldownMs } = (await state()).nextMatchSettings;
    assert.deepEqual({ ghostsEnabled, ghostBombCooldownMs }, saved);
  });
});

test('a failed ghost settings save leaves the previous settings active', async t => {
  const directory = await mkdtemp(join(tmpdir(), 'keystone-ghost-config-'));
  const ghostConfigPath = join(directory, 'ghost-config.json');
  const errors = [];
  const { admin, state } = await fixture(t, { ghostConfigPath, onError: error => errors.push(error) });
  // A directory at the destination makes the atomic replacement fail.
  await mkdir(ghostConfigPath);
  t.after(async () => {
    await rmdir(ghostConfigPath);
    await rmdir(directory);
  });
  const before = (await state()).nextMatchSettings;
  await assertNoStore(await admin('/admin/api/config', post({ ghostsEnabled: true, botMix: { beginner: 100, regular: 0, advanced: 0 } })), 500);
  assert.deepEqual((await state()).nextMatchSettings, before);
  assert.equal(errors.length, 1);
  const botMix = { beginner: 100, regular: 0, advanced: 0 };
  await assertNoStore(await admin('/admin/api/config', post({ botFillEnabled: false, maxBots: 12, botMix })), 200);
  assert.deepEqual((await state()).nextMatchSettings, { ...before, botFillEnabled: false, maxBots: 12, botMix });
  assert.equal(errors.length, 1, 'bot-only updates do not attempt to save ghost settings');
});

test('invalid saved ghost settings leave the server available with defaults', async t => {
  const defaults = JSON.parse(await readFile(new URL('../src/ghost-config.json', import.meta.url), 'utf8'));
  const cases = [
    ['truncated JSON', '{"ghostsEnabled":'],
    ['invalid cooldown', '{"ghostsEnabled":true,"ghostBombCooldownMs":1}']
  ];
  for (const [name, contents] of cases) {
    await t.test(name, async t => {
      const directory = await mkdtemp(join(tmpdir(), 'keystone-ghost-config-'));
      const ghostConfigPath = join(directory, 'ghost-config.json');
      t.after(async () => {
        await rm(ghostConfigPath, { force: true });
        await rmdir(directory);
      });
      await writeFile(ghostConfigPath, contents);
      const errors = [];
      const { admin, state } = await fixture(t, { ghostConfigPath, onError: error => errors.push(error) });
      assert.equal((await admin('/health', { token: null })).status, 200);
      const { ghostsEnabled, ghostBombCooldownMs } = (await state()).nextMatchSettings;
      assert.deepEqual({ ghostsEnabled, ghostBombCooldownMs }, defaults);
      assert.equal(await readFile(ghostConfigPath, 'utf8'), contents);
      assert.equal(errors.length, 1);
      assert.ok(errors[0].message.includes(ghostConfigPath));

      await assertNoStore(await admin('/admin/api/config', post({ ghostBombCooldownMs: 1 })), 400);
      assert.equal(await readFile(ghostConfigPath, 'utf8'), contents);
      await assertNoStore(await admin('/admin/api/config', post({ ghostsEnabled: true })), 200);
      assert.deepEqual(JSON.parse(await readFile(ghostConfigPath, 'utf8')),
        { ...defaults, ghostsEnabled: true });
    });
  }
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
  const { server, admin, connect, state, stateUntil } = await fixture(t, { map: getMap('island') });
  const host = await connect();
  host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
  const { inviteCode, squadId } = await host.wait(m => m.type === 'joined');
  const guest = await connect({ binary: true });
  guest.send({ type: 'join_room', inviteCode, displayName: 'Guest', requestId: 1 });
  const guestSeat = await guest.wait(m => m.type === 'joined');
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

  // The guest stays alive during grace, then both their grace period and resume seat expire.
  room.botControllers.clear();
  // Integer time keeps 10s + 20s exactly equal to the 30s resume deadline.
  let now = Math.floor(server.game.now());
  server.game.now = () => now;
  guest.socket.terminate();
  const dropped = await stateUntil(s => roomIn(s).connected === 1 && roomIn(s));
  assert.equal(dropped.humans, 2);
  assert.equal(dropped.alive, 99);
  const guestEvents = async () => {
    const { events } = await assertNoStore(await admin('/admin/api/events'), 200);
    return events.filter(event => event.matchId === matchId && event.playerId === guestSeat.playerId);
  };
  assert.deepEqual((await guestEvents()).map(event => event.type), ['leave']);

  now += 10_000;
  await stateUntil(s => roomIn(s).alive === 98);
  assert.equal(room.members.size, 2, 'the knocked-out guest can still resume their seat');
  assert.deepEqual((await guestEvents()).map(event => [event.type, event.cause]), [
    ['leave', undefined], ['knockout', 'disconnect']
  ]);

  now += 20_000;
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
  const { events } = await assertNoStore(await admin('/admin/api/events'), 200);
  const summaries = events.filter(event => event.type === 'match_end' && event.matchId === matchId);
  assert.equal(summaries.length, 1);
  const { ghostMsByPlayer, activity, ...summary } = summaries[0];
  assert.ok(activity[guestSeat.playerId]);
  assert.equal(Object.keys(ghostMsByPlayer).length, 2);
  assert.deepEqual(summary, {
    type: 'match_end', at: summaries[0].at, roomId: finished.roomId, matchId, tick: room.tick,
    reason: 'last_squad', winnerSquadId: squadId, elapsedMs: finished.elapsedMs,
    humans: 2, connected: 1, bots: 97, alive: 2, ghosts: 0
  });
});

test('admin bot controls set the next match difficulty, list bots and change them during a match', async t => {
  const { server, admin, connect, state } = await fixture(t);
  let matchId = 'not-started';
  const send = (path, body) => admin(path, post(path.startsWith('/admin/api/bots/') ? { matchId, ...body } : body));
  const host = await connect();
  host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
  const { roomId } = await host.wait(m => m.type === 'joined');

  // Bots join when the match starts, so a lobby has none to list or change.
  await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 409);
  await assertNoStore(await send('/admin/api/bots/difficulty', { roomId, difficulty: 'beginner' }), 409);
  await assertNoStore(await admin('/admin/api/bots'), 400);
  await assertNoStore(await admin('/admin/api/bots?roomId=nope'), 404);
  await assertNoStore(await admin('/admin/api/bots/difficulty'), 405);

  // 100 % of one tier gives every bot of the next match that tier, and the log keeps the setting.
  const allAdvanced = { beginner: 0, regular: 0, advanced: 100 };
  await assertNoStore(await send('/admin/api/config', { botMix: allAdvanced }), 200);
  assert.deepEqual((await state()).nextMatchSettings.botMix, allAdvanced);
  ({ matchId } = await assertNoStore(await send('/admin/api/match/start', { roomId }), 200));
  const listed = await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 200);
  assert.equal(listed.phase, 'playing');
  assert.equal(listed.matchId, matchId);
  assert.equal(listed.bots.length, 98);
  assert.ok(listed.bots.every(bot => bot.difficulty === 'advanced' && bot.alive && bot.hp > 0));
  assert.deepEqual(Object.keys(listed.bots[0]).sort(),
    ['alive', 'blastRange', 'difficulty', 'displayName', 'ghost', 'hp', 'maxBombs', 'playerId', 'speed', 'squadId', 'x', 'y']);
  const room = [...server.game.rooms.values()].find(candidate => candidate.roomId === roomId);
  const game = () => server.game;
  assert.ok(listed.bots.every(bot => room.players.some(player => player.playerId === bot.playerId && room.botControllers.has(player))));

  // One bot, then all of them. The controllers change, so the next tick uses the new tier.
  const [first] = listed.bots;
  const one = await assertNoStore(await send('/admin/api/bots/difficulty', { roomId, difficulty: 'beginner', playerId: first.playerId }), 200);
  assert.equal(one.changed, 1);
  assert.equal(one.bots.filter(bot => bot.difficulty === 'beginner').length, 1);
  const all = await assertNoStore(await send('/admin/api/bots/difficulty', { roomId, difficulty: 'regular' }), 200);
  assert.equal(all.changed, 98);
  assert.ok([...room.botControllers.values()].every(controller => controller.difficulty === 'regular'));

  for (const body of [{ roomId, difficulty: 'expert' }, { roomId }, { difficulty: 'regular' },
    { roomId, difficulty: 'regular', playerId: String(first.playerId) }, { roomId, difficulty: 'regular', extra: true }]) {
    await assertNoStore(await send('/admin/api/bots/difficulty', body), 400);
  }
  await assertNoStore(await send('/admin/api/bots/difficulty', { roomId, difficulty: 'regular', playerId: 1 }), 404);
  await assertNoStore(await send('/admin/api/bots/difficulty', { roomId: 'nope', difficulty: 'regular' }), 404);

  const events = (await assertNoStore(await admin('/admin/api/events?limit=200'), 200)).events;
  assert.deepEqual(events.find(event => event.type === 'match_start').settings.botMix, allAdvanced);
  assert.deepEqual(events.filter(event => event.type === 'bot_difficulty').map(({ difficulty, bots, playerId }) => ({ difficulty, bots, playerId })),
    [{ difficulty: 'beginner', bots: 1, playerId: first.playerId }, { difficulty: 'regular', bots: 98, playerId: undefined }]);

  // Exact counts for the running match, which must add up to its bots.
  const tally = bots => Object.fromEntries(['beginner', 'regular', 'advanced'].map(tier => [tier, bots.filter(bot => bot.difficulty === tier).length]));
  const mixed = await assertNoStore(await send('/admin/api/bots/mix', { roomId, beginner: 60, regular: 30, advanced: 8 }), 200);
  assert.deepEqual(tally(mixed.bots), { beginner: 60, regular: 30, advanced: 8 });
  assert.deepEqual(tally(game().botList(room)), { beginner: 60, regular: 30, advanced: 8 });
  for (const body of [{ roomId, beginner: 60, regular: 30, advanced: 9 }, { roomId, beginner: 60, regular: 38 },
    { roomId, beginner: 60, regular: 30, advanced: 8, extra: 1 }, { roomId, beginner: -1, regular: 91, advanced: 8 }]) {
    await assertNoStore(await send('/admin/api/bots/mix', body), 400);
  }
  await assertNoStore(await send('/admin/api/bots/mix', { roomId: 'nope', beginner: 98, regular: 0, advanced: 0 }), 404);
  await assertNoStore(await admin('/admin/api/bots/mix'), 405);
  const mixEvent = (await assertNoStore(await admin('/admin/api/events?limit=5'), 200)).events.findLast(event => event.type === 'bot_mix');
  assert.deepEqual({ ...mixEvent, at: undefined, matchId: undefined, tick: undefined },
    { type: 'bot_mix', at: undefined, roomId, matchId: undefined, tick: undefined, beginner: 60, regular: 30, advanced: 8 });

  // Percentages for the next match: 98 bots at 50/40/10 % round to 49/39/10.
  await assertNoStore(await send('/admin/api/config', { botMix: { beginner: 50, regular: 40, advanced: 10 } }), 200);
  ({ matchId } = await assertNoStore(await send('/admin/api/match/reset', { roomId }), 200));
  assert.deepEqual(tally((await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 200)).bots),
    { beginner: 49, regular: 39, advanced: 10 });

  // null brings back the usual split.
  await assertNoStore(await send('/admin/api/config', { botMix: null }), 200);
  assert.equal((await state()).nextMatchSettings.botMix, null);
  ({ matchId } = await assertNoStore(await send('/admin/api/match/reset', { roomId }), 200));
  const usual = tally((await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 200)).bots);
  assert.ok(usual.advanced >= 5 && usual.advanced <= 10, `advanced bots: ${usual.advanced}`);
  await assertNoStore(await send('/admin/api/match/end', { roomId }), 200);
  await assertNoStore(await send('/admin/api/bots/mix', { roomId, beginner: 98, regular: 0, advanced: 0 }), 409);
});

test('bot mutations require the displayed match and leave a replacement match untouched', async t => {
  const { admin, connect } = await fixture(t);
  const send = (path, body) => admin(path, post(body));
  const host = await connect();
  host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
  const { roomId } = await host.wait(m => m.type === 'joined');
  await assertNoStore(await send('/admin/api/match/start', { roomId }), 200);
  const displayed = await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 200);
  const replacement = await assertNoStore(await send('/admin/api/match/reset', { roomId }), 200);
  assert.notEqual(displayed.matchId, replacement.matchId);
  const before = await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 200);
  const mutations = [
    ['/admin/api/bots/difficulty', { difficulty: 'advanced' }],
    ['/admin/api/bots/difficulty', { difficulty: 'beginner', playerId: displayed.bots[0].playerId }],
    ['/admin/api/bots/mix', { beginner: before.bots.length, regular: 0, advanced: 0 }],
  ];
  for (const [path, fields] of mutations) {
    for (const matchId of [undefined, null, 123, '']) {
      await assertNoStore(await send(path, { roomId, matchId, ...fields }), 400);
    }
    const stale = await assertNoStore(await send(path, { roomId, matchId: displayed.matchId, ...fields }), 409);
    assert.deepEqual(stale, { error: 'the room has moved on to another match', phase: 'playing', matchId: replacement.matchId });
  }
  const after = await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 200);
  assert.equal(after.matchId, replacement.matchId);
  assert.deepEqual(after.bots.map(bot => [bot.playerId, bot.difficulty]), before.bots.map(bot => [bot.playerId, bot.difficulty]));
  const { events } = await assertNoStore(await admin('/admin/api/events?limit=200'), 200);
  assert.ok(!events.some(event => ['bot_difficulty', 'bot_mix'].includes(event.type)), 'rejected writes emit no bot mutation events');
  await assertNoStore(await send('/admin/api/bots/mix', { roomId, matchId: after.matchId, beginner: 0, regular: 0, advanced: after.bots.length }), 200);
  const current = await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 200);
  assert.ok(current.bots.every(bot => bot.difficulty === 'advanced'));
});

test('the admin page is served at /admin without the token, with no-store and a strict CSP', async t => {
  const { admin } = await fixture(t, { adminToken: undefined });
  for (const [path, type, text] of [
    ['/admin', 'text/html', '<title>Keystone admin</title>'],
    ['/admin/', 'text/html', '<title>Keystone admin</title>'],
    ['/admin/admin-page.js', 'text/javascript', 'const POLL_MS = 2000;'],
    ['/admin/admin-page.css', 'text/css', '.panel']
  ]) {
    const response = await admin(path, { token: null });
    assert.equal(response.status, 200, path);
    assert.match(response.headers.get('content-type'), new RegExp(`^${type}; charset=utf-8$`), path);
    assert.equal(response.headers.get('cache-control'), 'no-store', path);
    assert.match(response.headers.get('content-security-policy'), /^default-src 'none';.*frame-ancestors 'none'/, path);
    assert.equal(response.headers.get('x-content-type-options'), 'nosniff', path);
    assert.ok((await response.text()).includes(text), path);
  }
  // Only those files: nothing else under /admin, and the API stays closed without a token.
  for (const [path, status] of [['/admin/index.html', 404], ['/admin/../package.json', 404], ['/admin/api/state', 503]]) {
    const response = await admin(path, { token: null });
    assert.equal(response.status, status, path);
    await response.body?.cancel();
  }
  const post = await admin('/admin', { token: null, method: 'POST' });
  assert.equal(post.status, 404);
  await post.body?.cancel();
});

test('admin match commands can be pinned to a match, and recent results outlast the event buffer', async t => {
  const { server, admin, connect, state } = await fixture(t);
  const send = (path, body) => admin(path, post(body));
  const host = await connect();
  host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
  const { roomId, inviteCode } = await host.wait(m => m.type === 'joined');
  assert.deepEqual((await state()).recentResults, []);

  // A lobby has no match yet, so a matchId cannot match it.
  assert.deepEqual(await assertNoStore(await send('/admin/api/match/start', { roomId, matchId: 'old' }), 409),
    { error: 'the room has moved on to another match', phase: 'lobby', matchId: null });
  await assertNoStore(await send('/admin/api/match/start', { roomId, matchId: 5 }), 400);
  const { matchId: first } = await assertNoStore(await send('/admin/api/match/start', { roomId }), 200);

  // Someone resets the room; a confirmation for the first match must not end the second.
  const { matchId: second } = await assertNoStore(await send('/admin/api/match/reset', { roomId, matchId: first }), 200);
  assert.notEqual(second, first);
  const stale = await assertNoStore(await send('/admin/api/match/end', { roomId, matchId: first }), 409);
  assert.deepEqual(stale, { error: 'the room has moved on to another match', phase: 'playing', matchId: second });
  assert.equal((await state()).rooms[0].phase, 'playing');
  await assertNoStore(await send('/admin/api/match/end', { roomId, matchId: second }), 200);

  // Both matches are in recentResults, newest first, even after other events fill the event buffer.
  for (let i = 0; i < 250; i++) server.game.onEvent({ type: 'hit', at: new Date().toISOString(), roomId });
  const events = (await assertNoStore(await admin('/admin/api/events?limit=200'), 200)).events;
  assert.ok(!events.some(event => event.type === 'match_end'));
  const { recentResults } = await state();
  assert.deepEqual(recentResults.map(({ matchId, reason, winnerSquadId, inviteCode: code, roomId: id }) =>
    ({ matchId, reason, winnerSquadId, code, id })), [
    { matchId: second, reason: 'admin_end', winnerSquadId: recentResults[0].winnerSquadId, code: inviteCode, id: roomId },
    { matchId: first, reason: 'admin_reset', winnerSquadId: null, code: inviteCode, id: roomId }
  ]);
  assert.deepEqual(Object.keys(recentResults[0]).sort(), ['alive', 'at', 'bots', 'connected', 'elapsedMs', 'ghosts',
    'humans', 'inviteCode', 'matchId', 'reason', 'roomId', 'winnerSquadId']);

  // The list keeps the latest 10.
  for (let i = 0; i < 11; i++) {
    await assertNoStore(await send('/admin/api/match/reset', { roomId }), 200);
    await assertNoStore(await send('/admin/api/match/end', { roomId }), 200);
  }
  assert.equal((await state()).recentResults.length, 10);
});

test('admin bot fill switch and limit apply to new matches without restarting', async t => {
  const { server, admin, connect, state } = await fixture(t);
  const send = (path, body) => admin(path, post(body));
  const tally = bots => Object.fromEntries(['beginner', 'regular', 'advanced'].map(tier => [tier, bots.filter(bot => bot.difficulty === tier).length]));

  const host = await connect();
  host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
  const { roomId, inviteCode, squadId: hostSquadId } = await host.wait(m => m.type === 'joined');

  // Running match keeps its initial full bot fill even after config changes.
  const full = await assertNoStore(await send('/admin/api/match/start', { roomId }), 200);
  assert.equal(full.bots, 98);
  assert.equal(full.settings.botFillEnabled, true);
  assert.equal(full.settings.maxBots, 98);

  // Lower maxBots below 5 to verify both the cap and small-count default difficulty assignment.
  const capped = await assertNoStore(await send('/admin/api/config', { maxBots: 4 }), 200);
  assert.equal(capped.nextMatchSettings.botFillEnabled, true);
  assert.equal(capped.nextMatchSettings.maxBots, 4);
  assert.equal((await state()).rooms[0].bots, 98);

  const resetCapped = await assertNoStore(await send('/admin/api/match/reset', { roomId }), 200);
  assert.equal(resetCapped.humans, 1);
  assert.equal(resetCapped.bots, 4);
  assert.equal(resetCapped.alive, 5);
  assert.equal(resetCapped.settings.maxBots, 4);
  const cappedBots = await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 200);
  assert.equal(cappedBots.bots.length, 4);
  assert.equal(cappedBots.bots.filter(bot => bot.squadId === hostSquadId).length, 2, 'human squad is completed first');

  // botMix works with maxBots.
  await assertNoStore(await send('/admin/api/config', { maxBots: 10, botMix: { beginner: 50, regular: 40, advanced: 10 } }), 200);
  await assertNoStore(await send('/admin/api/match/reset', { roomId }), 200);
  const mixedBots = await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 200);
  assert.deepEqual(tally(mixedBots.bots), { beginner: 5, regular: 4, advanced: 1 });

  // Switching bot fill off keeps maxBots saved and starts a solo match with 0 bots that stays playing.
  const off = await assertNoStore(await send('/admin/api/config', { botFillEnabled: false }), 200);
  assert.equal(off.nextMatchSettings.botFillEnabled, false);
  assert.equal(off.nextMatchSettings.maxBots, 10);
  const noBots = await assertNoStore(await send('/admin/api/match/reset', { roomId }), 200);
  assert.equal(noBots.humans, 1);
  assert.equal(noBots.bots, 0);
  assert.equal(noBots.alive, 1);
  assert.equal(noBots.settings.botFillEnabled, false);
  assert.equal(noBots.settings.maxBots, 10);
  const emptyList = await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 200);
  assert.deepEqual(emptyList.bots, []);
  await assertNoStore(await send('/admin/api/bots/difficulty', { roomId, matchId: noBots.matchId, difficulty: 'beginner' }), 404);

  // A solo match with 0 bots keeps running across ticks instead of ending immediately with last_squad.
  const room = server.game.rooms.get(inviteCode);
  server.game.tick();
  server.game.tick();
  assert.equal(room.phase, 'playing');
  assert.equal(room.result, null);
  // Eliminating the sole squad ends with all_eliminated and no winner.
  room.players[0].hp = 0;
  server.game.tick();
  assert.equal(room.phase, 'finished');
  assert.deepEqual(room.result, { winnerSquadId: null, reason: 'all_eliminated' });

  // Resetting a solo match and ending it while alive still finishes via time_limit.
  const soloAgain = await assertNoStore(await send('/admin/api/match/reset', { roomId }), 200);
  const endedSolo = await assertNoStore(await send('/admin/api/match/end', { roomId, matchId: soloAgain.matchId }), 200);
  assert.equal(endedSolo.phase, 'finished');
  assert.deepEqual(endedSolo.result, { winnerSquadId: hostSquadId, reason: 'time_limit' });

  // Switching bot fill back on restores the saved maxBots cap.
  await assertNoStore(await send('/admin/api/config', { botFillEnabled: true, botMix: null }), 200);
  const restored = await assertNoStore(await send('/admin/api/match/reset', { roomId }), 200);
  assert.equal(restored.bots, 10);

  // maxBots: 0 with botFillEnabled: true also spawns 0 bots; multi-squad human matches still end via last_squad.
  await assertNoStore(await send('/admin/api/config', { maxBots: 0 }), 200);
  const p1 = await connect();
  const p2 = await connect();
  p1.send({ type: 'create_room', displayName: 'One', requestId: 1 });
  const lobby2 = await p1.wait(m => m.type === 'joined');
  p2.send({ type: 'join_room', inviteCode: lobby2.inviteCode, displayName: 'Two', requestId: 1 });
  await p2.wait(m => m.type === 'joined');
  const lobbyState = await p2.wait(m => m.type === 'lobby_state' && m.seatCount === 2);
  const secondSquadId = lobbyState.squads.find(squad => squad.squadId !== lobby2.squadId).squadId;
  p2.send({ type: 'switch_squad', squadId: secondSquadId });
  await p2.wait(m => m.type === 'lobby_state' && m.squadId === secondSquadId);
  const pvp = await assertNoStore(await send('/admin/api/match/start', { roomId: lobby2.roomId }), 200);
  assert.equal(pvp.humans, 2);
  assert.equal(pvp.bots, 0);
  const pvpRoom = server.game.rooms.get(lobby2.inviteCode);
  pvpRoom.players.find(player => player.squadId === secondSquadId).hp = 0;
  server.game.tick();
  assert.equal(pvpRoom.phase, 'finished');
  assert.deepEqual(pvpRoom.result, { winnerSquadId: lobby2.squadId, reason: 'last_squad' });
});

test('admin enabledPowerUps config validates, merges partial updates and controls next-match spawns', async t => {
  const { server, admin, connect, state } = await fixture(t, { powerUpShare: 1 });
  const send = (path, body) => admin(path, post(body));

  // Invalid enabledPowerUps payloads are rejected without altering current settings.
  for (const bad of [{}, null, ['bomb'], { bomb: 1 }, { bomb: 'true' }, { unknownItem: false }]) {
    await assertNoStore(await send('/admin/api/config', { enabledPowerUps: bad }), 400);
  }
  assert.deepEqual((await state()).nextMatchSettings.enabledPowerUps, DEFAULT_ENABLED_POWER_UPS);

  const host = await connect();
  host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
  const { roomId, inviteCode } = await host.wait(m => m.type === 'joined');

  // Start a match with the default power-up settings.
  const first = await assertNoStore(await send('/admin/api/match/start', { roomId }), 200);
  assert.deepEqual(first.settings.enabledPowerUps, DEFAULT_ENABLED_POWER_UPS);
  const firstRoom = server.game.rooms.get(inviteCode);
  assert.ok(firstRoom.combat.hiddenPowerUps.size > 0);
  assert.ok(![...firstRoom.combat.hiddenPowerUps.values()].includes('t'));

  // Enable Throw Glove and disable every other power-up except Bomb Pass and Fast Fuse.
  const kept = new Set(['throwGlove', 'bombPass', 'fastFuse']);
  const disableOthers = Object.fromEntries(
    POWER_UP_KINDS.filter(kind => !kept.has(kind)).map(kind => [kind, false])
  );
  const updated = await assertNoStore(await send('/admin/api/config', { enabledPowerUps: { ...disableOthers, throwGlove: true } }), 200);
  assert.equal(updated.nextMatchSettings.powerUpShare, 1);
  assert.equal(updated.nextMatchSettings.enabledPowerUps.throwGlove, true);
  assert.equal(updated.nextMatchSettings.enabledPowerUps.bombPass, true);
  assert.equal(updated.nextMatchSettings.enabledPowerUps.fastFuse, true);
  assert.equal(updated.nextMatchSettings.enabledPowerUps.bomb, false);

  // Running match retains its original enabledPowerUps snapshot.
  assert.deepEqual((await state()).rooms[0].settings.enabledPowerUps, DEFAULT_ENABLED_POWER_UPS);

  // Reset applies the new toggles: walls still all hide power-ups (powerUpShare=1), only 't', 'w' and 'f'.
  const filtered = await assertNoStore(await send('/admin/api/match/reset', { roomId }), 200);
  assert.deepEqual(filtered.settings.enabledPowerUps, updated.nextMatchSettings.enabledPowerUps);
  const filteredTiles = new Set(server.game.rooms.get(inviteCode).combat.hiddenPowerUps.values());
  assert.ok(filteredTiles.size > 0);
  for (const tile of filteredTiles) assert.ok(tile === 't' || tile === 'w' || tile === 'f', `unexpected tile ${tile}`);

  // Partial update disabling the remaining power-ups leaves every wall empty on reset.
  const allOffReply = await assertNoStore(await send('/admin/api/config', {
    enabledPowerUps: { throwGlove: false, bombPass: false, fastFuse: false },
  }), 200);
  assert.ok(POWER_UP_KINDS.every(kind => allOffReply.nextMatchSettings.enabledPowerUps[kind] === false));
  await assertNoStore(await send('/admin/api/match/reset', { roomId }), 200);
  assert.equal(server.game.rooms.get(inviteCode).combat.hiddenPowerUps.size, 0);
});

test('admin state exposes effective powerUpShare when configured to 0', async t => {
  const { server, admin, connect, state } = await fixture(t, { powerUpShare: 0 });
  assert.equal((await state()).nextMatchSettings.powerUpShare, 0);
  const host = await connect();
  host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
  const { roomId, inviteCode } = await host.wait(m => m.type === 'joined');
  const started = await assertNoStore(await admin('/admin/api/match/start', post({ roomId })), 200);
  assert.equal(started.settings.powerUpShare, 0);
  assert.equal(server.game.rooms.get(inviteCode).combat.hiddenPowerUps.size, 0);
});

test('one tier follows each bot through knockout, individual and full-roster edits', async t => {
  const { server, admin } = await fixture(t, { autoTick: false });
  const { game } = server;
  assert.ok(game.configure({ ghostsEnabled: true, maxBots: 10, botMix: { beginner: 100, regular: 0, advanced: 0 } }));
  const host = game.connect(() => {}, { ghostControls: true, ghostDeadline: true });
  game.handle(host, { type: 'create_room', displayName: 'Host', requestId: 1 });
  game.handle(host, { type: 'client_ready', ready: true });
  game.handle(host, { type: 'start_match' });
  server.tick();
  const { room } = host;
  const { roomId, matchId } = room;
  const first = room.bots[3];
  const second = room.bots[7];
  const inactive = room.bots[8];
  const edit = async (changes, status = 200) => assertNoStore(await admin('/admin/api/bots/difficulty',
    post({ roomId, matchId, difficulty: 'advanced', ...changes })), status);
  await edit({ playerId: second.playerId, difficulty: 'regular' });
  for (const bot of room.bots.slice(0, 8)) bot.hp = 0;
  inactive.hp = 0;
  inactive.ghostMode = 'spectating';
  server.tick();
  const listed = await assertNoStore(await admin(`/admin/api/bots?roomId=${roomId}`), 200);
  assert.equal(listed.bots.filter(bot => bot.ghost && !bot.alive).length, 2);
  assert.equal(listed.bots.find(bot => bot.playerId === first.playerId).difficulty, 'beginner');
  assert.equal(listed.bots.find(bot => bot.playerId === second.playerId).difficulty, 'regular');
  first.lastGhostBombAtMs = 50;
  const single = await edit({ playerId: first.playerId });
  assert.equal(single.changed, 1);
  assert.equal(room.botControllers.get(first).difficulty, 'advanced');
  assert.equal(room.botControllers.get(second).difficulty, 'regular');
  const bulk = await edit({ difficulty: 'regular' });
  assert.equal(bulk.changed, room.bots.length);
  assert.ok(bulk.bots.every(bot => bot.difficulty === 'regular'));
  assert.equal(first.lastGhostBombAtMs, 50);
  assert.equal(game.settings.botMix.beginner, 100);
  await edit({ scope: 'ghosts' }, 400);
  await edit({ matchId: 'stale' }, 409);
});
