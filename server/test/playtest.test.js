import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { monitorEventLoopDelay } from 'node:perf_hooks';
import { setTimeout as wait } from 'node:timers/promises';
import { createGameServer } from '../src/server.js';
import { EventLog, EVENT_LIMIT } from '../src/event-log.js';
import { Game } from '../src/game.js';
import { report } from '../playtest-report.js';

test('high-volume telemetry stays in JSONL without displacing either admin event window', async t => {
  const log = new EventLog(undefined, assert.fail);
  t.after(() => log.close());
  const room = { matchId: 'match' };
  const rows = [{ type: 'knockout', matchId: room.matchId }];
  for (let i = 0; i < EVENT_LIMIT; i++) {
    for (const type of ['bomb', 'positions', 'client_sample', 'server_sample']) {
      rows.push({ type, matchId: type === 'server_sample' ? null : room.matchId, tick: i });
    }
  }
  rows.push({ type: 'leave', matchId: room.matchId });
  for (const row of rows) log.record(row, room);
  await log.flush();
  const expected = [rows[0], rows.at(-1)];
  assert.deepEqual(log.recent(EVENT_LIMIT), expected);
  assert.deepEqual(log.recentForMatch(room, EVENT_LIMIT), expected);
  assert.deepEqual((await readFile(log.path, 'utf8')).trim().split('\n').map(JSON.parse), rows);
});

test('human activity skips the lobby, idle heartbeats, disconnected time and spectator positions', async () => {
  const events = [];
  let now = 0;
  const game = new Game({ now: () => now, onEvent: event => events.push(event),
    map: { width: 100, height: 100, tiles: '.'.repeat(10000), terrain: 'i'.repeat(10000) } });
  const connect = () => game.connect(() => {}, { binarySnapshots: true, collapseSnapshots: true });
  const client = connect();
  game.handle(client, { type: 'create_room', displayName: 'Private' });
  const { room } = client;
  now = 4500;
  game.controlMatch(room, 'start');
  const { player, resumeToken } = client;
  const seat = events.at(-1).participants.find(p => p.playerId === player.playerId);
  assert.deepEqual([seat.lobbyMs, seat.x, seat.y], [4500, player.x, player.y]);
  for (const bot of room.bots) room.botControllers.get(bot).nextMoveTick = Infinity;
  Object.assign(player, { x: 50, y: 50, speed: 1 });
  for (let seq = 1; seq <= 200; seq++) {
    game.handle(client, { type: 'input', seq, move: 'none' });
    now += 50;
    game.tick();
  }
  assert.equal(events.filter(e => e.type === 'positions').length, 10);
  assert.deepEqual(events.at(-1).points, [[player.playerId, 50, 50, 0]]);
  game.disconnect(client);
  now += 1500;
  game.tick();
  const resumed = connect();
  game.handle(resumed, { type: 'resume_match', token: resumeToken });
  game.handle(resumed, { type: 'input', seq: 1, move: 'right', placeBomb: true });
  game.tick();
  player.hp = 0;
  player.ghostMode = 'spectating';
  for (let i = 0; i < 20; i++) game.tick();
  game.controlMatch(room, 'end');
  assert.equal(events.filter(e => e.type === 'positions').length, 10);
  const { matches } = await report(events);
  const stats = matches[0].players.find(p => p.playerId === player.playerId);
  assert.equal(stats.afkMs, 10000);
  assert.deepEqual(stats.terrainMs, { i: 10050 });
  assert.deepEqual(stats.reconnectMs, [1500]);
  assert.equal(stats.resumeRate, 1);
  assert.equal(stats.firstMoveMs, 10100);
  assert.equal(stats.firstBombMs, 10100);
  assert.equal(stats.uses.speed, 1);
  assert.doesNotMatch(JSON.stringify(events), /Private|resumeToken/);
});

test('offline reports keep each frame maximum only when sampled', async () => {
  const participants = [1, 2, 3].map(playerId => ({ playerId, playerKind: 'human' }));
  const sample = { type: 'client_sample', pingMs: 10, fps: 60 };
  const events = [
    { type: 'match_start', participants },
    { ...sample, playerId: 1, maxFrameMs: 45, maxSnapshotsPerFrame: 2 },
    { ...sample, playerId: 1, maxFrameMs: 18, maxSnapshotsPerFrame: 5 },
    { ...sample, playerId: 2, maxFrameMs: 0 },
    { ...sample, playerId: 3 },
  ].map(event => ({ matchId: 'first', roomId: 'a', ...event }));
  const { matches } = await report(events);
  const [both, partial, legacy] = matches[0].players;
  assert.equal(both.maxFrameMs, 45);
  assert.equal(both.maxSnapshotsPerFrame, 5);
  assert.equal(partial.maxFrameMs, 0);
  assert.ok(!('maxSnapshotsPerFrame' in partial));
  assert.ok(!('maxFrameMs' in legacy));
  assert.ok(!('maxSnapshotsPerFrame' in legacy));
});

test('offline analysis separates placement from credit, handles multiple hits and links confirmed replay starts', async () => {
  const human = { playerId: 1, playerKind: 'human' };
  const bot = { playerId: 2, playerKind: 'bot', difficulty: 'regular' };
  const events = [
    { type: 'match_start', participants: [human, bot] },
    { type: 'client_sample', pingMs: 10, fps: 60, skippedTicks: 2 },
    { type: 'client_sample', pingMs: 30, fps: 26, lowFpsMs: 750 },
    { type: 'ghost_choice', choice: 'ghost' },
    { type: 'ghost_bomb', tick: 12, x: 2, y: 3, bombId: 7 },
    { type: 'hit', ownerPlayerId: 2, playerId: 2, bombId: 7, damage: 0 },
    { type: 'hit', ownerPlayerId: 1, playerId: 2, bombId: 7, damage: 1 },
    { type: 'bot_difficulty', tick: 600, playerId: undefined, bots: 1, difficulty: 'advanced' },
    { type: 'knockout', ownerPlayerId: 2, attackerDifficulty: 'advanced', cause: 'bomb', survivalMs: 45000, x: 1, y: 3 },
    { type: 'match_end', tick: 1200, elapsedMs: 60000, activity: { 2: { uses: { kick: 2 } } } },
    { type: 'play_again', nextRoomId: 'b', nextPlayerId: 3 },
    { type: 'match_start', roomId: 'b', matchId: 'second', participants: [{ ...human, playerId: 3 }] },
  ].map(event => ({ at: '2026-12-14T00:00:00Z', roomId: 'a', matchId: 'first', playerId: 1, ...event }));
  const { matches: [first, second] } = await report(events);
  const [a, b] = first.players;
  assert.deepEqual(a.pingMs, { samples: 2, mean: 20, p95: 30, max: 30 });
  assert.deepEqual([a.minFps, a.lowFpsMs, a.skippedTicks], [26, 750, 2]);
  assert.deepEqual([a.hitRate, a.ghostBombDamage, a.damageDealt], [1, 1, 1]);
  assert.deepEqual(b.uses, { shield: 1, kick: 2 });
  assert.deepEqual(first.killsPerBotMinute, { regular: 0, advanced: 2 });
  assert.equal(first.killsByMatchup['bot->human'], 1);
  assert.equal(first.firstChoices.ghostShare, 1);
  assert.equal(a.nextMatchId, 'second');
  assert.equal(second.players[0].consecutiveMatches, 2);
});

test('server samples retain cross-window tick gaps, reset delay observations and disable monitoring on close', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'keystone-lag-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const eventLogPath = join(dir, 'events.jsonl');
  let now = 0;
  t.mock.method(performance, 'now', () => now);
  t.mock.timers.enable({ apis: ['setInterval'] });
  const disable = t.mock.method(Object.getPrototypeOf(monitorEventLoopDelay()), 'disable');
  const server = createGameServer({ autoTick: false, eventLogPath });
  try {
    const client = server.game.connect(() => {});
    server.game.handle(client, { type: 'create_room', displayName: 'Test' });
    server.game.controlMatch(client.room, 'start');
    const tickAt = ms => { now = ms; server.tick(); };
    tickAt(990);
    now = 1000;
    t.mock.timers.tick(1000);
    await wait(60); // The native delay histogram runs on real time.
    tickAt(1250.1234);
    tickAt(1300);
    for (let ms = 1350; ms <= 2000; ms += 50) tickAt(ms);
    now = 2000;
    t.mock.timers.tick(1000);
    tickAt(2010);
    tickAt(2060);
    now = 3000;
    t.mock.timers.tick(1000);
  } finally {
    await server.close();
  }
  assert.equal(disable.mock.callCount(), 1);
  assert.equal(disable.mock.calls[0].result, true);
  const events = (await readFile(eventLogPath, 'utf8')).trim().split('\n').map(JSON.parse);
  const samples = events.filter(e => e.type === 'server_sample');
  assert.deepEqual(samples.map(s => s.maxTickGapMs), [null, 260.123, 50]);
  for (const key of ['eventLoopDelayP99Ms', 'eventLoopDelayMaxMs']) {
    assert.equal(samples[0][key], null);
    assert.ok(samples[1][key] > 0);
    assert.equal(samples[1][key], Number(samples[1][key].toFixed(3)));
    assert.equal(samples[2][key], null);
  }
});

test('snapshot peaks are per connection, exclude countdown and reset after reports and resume', () => {
  let now = 0;
  const samples = [];
  const game = new Game({ now: () => now, startCountdownMs: 4000,
    onEvent: e => { if (e.type === 'client_sample') samples.push(e); } });
  let buffered = 0;
  let afterSend = 0;
  const client = game.connect(type => { if (type === 'snapshot') buffered = afterSend; },
    { binarySnapshots: true, startCountdown: true, bufferedAmount: () => buffered });
  game.handle(client, { type: 'create_room', displayName: 'First' });
  const { room } = client;
  const other = game.connect(() => {}, { startCountdown: true });
  game.handle(other, { type: 'join_room', displayName: 'Other', inviteCode: room.inviteCode });
  game.controlMatch(room, 'start');
  const reportPeaks = seat => {
    game.handle(seat, { type: 'sample_ping', matchId: room.matchId, sentMs: now });
    game.handle(seat, { type: 'client_sample', matchId: room.matchId, sentMs: now });
    const s = samples.at(-1);
    assert.equal(s.playerId, seat.player.playerId);
    return [s.serverMaxSendGapMs, s.serverMaxBufferedBytes, s.serverMaxAckLagTicks, s.ackLagTicks];
  };
  game.handle(client, { type: 'snapshot_ack', tick: 0 });
  now = 4000;
  afterSend = 800;
  game.tick();
  buffered = 0;
  afterSend = 0;
  now += 225;
  game.tick();
  game.handle(client, { type: 'snapshot_ack', tick: 2 });
  assert.deepEqual(reportPeaks(client), [225, 800, 2, 0]);
  assert.deepEqual(reportPeaks(other), [225, 0, null, null]);
  buffered = 25;
  now += 55;
  game.tick();
  now += 4000;
  assert.deepEqual(reportPeaks(client), [55, 25, 1, 1]);
  game.disconnect(client);
  now += 4100;
  const resumed = game.connect(() => {}, { binarySnapshots: true });
  game.handle(resumed, { type: 'resume_match', token: client.resumeToken });
  now += 50;
  game.tick();
  assert.deepEqual(reportPeaks(resumed), [50, 0, null, null]);
});
