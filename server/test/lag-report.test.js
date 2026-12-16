import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { once } from 'node:events';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { WebSocket } from 'ws';
import { analyzeLag, formatLagTable, parseArgs, percentile } from '../lag-report.js';
import { Game } from '../src/game.js';
import { createGameServer } from '../src/server.js';

const SCRIPT_PATH = fileURLToPath(new URL('../lag-report.js', import.meta.url));

function makeSyntheticMatch({
  matchId = 'match-11111111-1111-4111-8111-111111111111',
  startIso = '2026-12-16T04:00:00.000Z',
  durationSec = 180,
  finished = true,
  includeNewFields = true,
  playerId = 1,
} = {}) {
  const startMs = Date.parse(startIso);
  const events = [];
  events.push({
    type: 'match_start',
    at: startIso,
    roomId: 'room-1',
    matchId,
    tick: 0,
    map: 'island',
    gitSha: '9f3f4e4',
    tickMs: 50,
    humans: 1,
    bots: 98,
    participants: [
      { playerId, squadId: 1, playerKind: 'human' },
      ...Array.from({ length: 98 }, (_, i) => ({ playerId: i + 2, squadId: Math.floor((i + 1) / 3) + 1, playerKind: 'bot' })),
    ],
  });

  // 20 samples over 100s..180s (every 5s = 36 samples for 180s)
  const sampleCount = Math.floor(durationSec / 5);
  for (let i = 1; i <= sampleCount; i++) {
    const tSec = i * 5;
    const at = new Date(startMs + tSec * 1000).toISOString();
    const fps = i <= 2 ? 25 : (i <= 5 ? 45 : 60);
    const sample = {
      type: 'client_sample',
      at,
      roomId: 'room-1',
      matchId,
      tick: tSec * 20,
      playerId,
      pingMs: i <= 18 ? 4 : 8,
      fps,
      minFps: fps - 4,
      lowFpsMs: i <= 2 ? 600 : 0,
      maxSnapshotGapMs: 50 + i * 5,
      skippedTicks: 0,
      snapshots: 100,
      browser: 'chrome',
      width: 1440,
      height: 900,
    };
    if (includeNewFields) {
      sample.maxFrameMs = i === sampleCount ? 88 : 16 + (i % 5) * 2;
      sample.maxSnapshotsPerFrame = i === sampleCount ? 4 : (i % 3 === 0 ? 2 : 1);
    }
    events.push(sample);
  }

  for (let sec = 1; sec <= durationSec; sec++) {
    events.push({
      type: 'server_sample',
      at: new Date(startMs + sec * 1000).toISOString(),
      roomId: null,
      matchId: null,
      tick: null,
      connections: 1,
      ticks: 20,
      tickP95Ms: 2.1,
      tickMaxMs: sec === 60 ? 12.4 : 3.2,
      cpuPercent: 6.5,
      memoryRssBytes: 90_000_000,
      memoryHeapUsedBytes: 25_000_000,
      outgoingBytesPerSecond: 60_000, // 60,000 B / 20 ticks / 1 conn = 3,000 B/snapshot
    });
  }

  if (finished) {
    events.push({
      type: 'match_end',
      at: new Date(startMs + durationSec * 1000).toISOString(),
      roomId: 'room-1',
      matchId,
      tick: durationSec * 20,
      reason: 'abandoned',
      elapsedMs: durationSec * 1000,
      winnerSquadId: null,
    });
  }
  return events;
}

test('percentile uses nearest-rank and handles empty and single-element arrays', () => {
  assert.equal(percentile([], 0.5), null);
  assert.equal(percentile([42], 0.05), 42);
  assert.equal(percentile([42], 0.99), 42);
  assert.equal(percentile([40, 10, 30, 20], 0.5), 20);
  assert.equal(percentile(Array.from({ length: 20 }, (_, i) => i + 1), 0.05), 1);
  assert.equal(percentile(Array.from({ length: 20 }, (_, i) => i + 1), 0.9), 18);
  assert.equal(percentile(Array.from({ length: 20 }, (_, i) => i + 1), 0.99), 20);
});

test('analyzeLag computes all #441 metrics accurately for a full 3-minute match', async () => {
  const events = makeSyntheticMatch();
  const summary = await analyzeLag(events);

  assert.equal(summary.matchId, 'match-11111111-1111-4111-8111-111111111111');
  assert.equal(summary.map, 'island');
  assert.equal(summary.humans, 1);
  assert.equal(summary.bots, 98);
  assert.equal(summary.durationSec, 180);
  assert.equal(summary.finished, true);
  assert.equal(summary.clientSampleCount, 36);
  assert.equal(summary.serverSampleCount, 180);
  assert.equal(summary.fps.median, 60);
  assert.equal(summary.fps.p5, 25);
  assert.equal(summary.secondsUnder30Fps, 1.2);
  assert.equal(summary.longestFrameMs.max, 88);
  assert.equal(summary.longestFrameMs.median, 20);
  assert.equal(summary.maxSnapshotsPerFrame, 4);
  assert.equal(summary.snapshotGapMs.p50, 140);
  assert.equal(summary.snapshotGapMs.p90, 215);
  assert.equal(summary.snapshotGapMs.p99, 230);
  assert.equal(summary.snapshotGapMs.max, 230);
  assert.equal(summary.pingP50Ms, 4);
  assert.equal(summary.bytesPerSnapshot, 3000);
  assert.equal(summary.bytesPerSnapshotEstimated, true);
  assert.equal(summary.slowestServerTickMs, 12.4);

  const table = formatLagTable(summary);
  assert.match(table, /\| FPS \(median \/ p5\) \| 60 \/ 25 FPS \|/);
  assert.match(table, /\| Seconds under 30 FPS \| 1\.2 s \|/);
  assert.match(table, /\| Longest frame \(max \/ 5 s median\) \| 88 ms \/ 20 ms \|/);
  assert.match(table, /\| Most snapshots in one frame \| 4 \|/);
  assert.match(table, /\| Snapshot gap, 5 s max \(p50 \/ p90 \/ p99 \/ max\) \| 140 \/ 215 \/ 230 \/ 230 ms \|/);
  assert.match(table, /\| Ping \(p50\) \| 4 ms \|/);
  assert.match(table, /\| Bytes per snapshot \| 3,000 B \(est\.\) \|/);
  assert.match(table, /Note: bytes per snapshot is an estimate from all server traffic/);
  assert.match(table, /\| Slowest server tick \| 12\.4 ms \|/);
});

test('analyzeLag defaults to latest match and supports --match exact or prefix selection', async () => {
  const first = makeSyntheticMatch({
    matchId: 'aaaa1111-0000-4000-8000-000000000001',
    startIso: '2026-12-16T04:00:00.000Z',
    durationSec: 60,
  });
  const second = makeSyntheticMatch({
    matchId: 'bbbb2222-0000-4000-8000-000000000002',
    startIso: '2026-12-16T04:10:00.000Z',
    durationSec: 90,
  });
  const combined = [...first, ...second];

  const latest = await analyzeLag(combined);
  assert.equal(latest.matchId, 'bbbb2222-0000-4000-8000-000000000002');
  assert.equal(latest.durationSec, 90);
  assert.equal(latest.serverSampleCount, 90);

  const selected = await analyzeLag(combined, { matchId: 'aaaa1111' });
  assert.equal(selected.matchId, 'aaaa1111-0000-4000-8000-000000000001');
  assert.equal(selected.durationSec, 60);
  assert.equal(selected.serverSampleCount, 60);

  await assert.rejects(() => analyzeLag(combined, { matchId: 'cccc' }), /not found/);
});

test('analyzeLag handles pre-#441 logs without maxFrameMs or maxSnapshotsPerFrame', async () => {
  const events = makeSyntheticMatch({ includeNewFields: false, durationSec: 30 });
  const summary = await analyzeLag(events);
  assert.equal(summary.longestFrameMs.max, null);
  assert.equal(summary.longestFrameMs.median, null);
  assert.equal(summary.maxSnapshotsPerFrame, null);

  const table = formatLagTable(summary);
  assert.match(table, /\| Longest frame \(max \/ 5 s median\) \| n\/a \|/);
  assert.match(table, /\| Most snapshots in one frame \| n\/a \|/);
});

test('analyzeLag uses interval bytes for a two-second server sample', async () => {
  const events = makeSyntheticMatch({ durationSec: 2 });
  const samples = events.filter(event => event.type === 'server_sample');
  events.splice(events.indexOf(samples[0]), 1);
  Object.assign(samples[1], { outgoingBytes: 20_000, outgoingBytesPerSecond: 10_000, ticks: 20, connections: 1 });
  assert.equal((await analyzeLag(events)).bytesPerSnapshot, 1000);
});

test('analyzeLag handles unfinished matches without match_end and missing server_sample rows', async () => {
  const events = makeSyntheticMatch({ finished: false, durationSec: 40 })
    .filter(e => e.type !== 'server_sample');
  const summary = await analyzeLag(events);

  assert.equal(summary.finished, false);
  assert.equal(summary.durationSec, 40);
  assert.equal(summary.bytesPerSnapshot, null);
  assert.equal(summary.bytesPerSnapshotEstimated, false);
  assert.equal(summary.slowestServerTickMs, null);

  const table = formatLagTable(summary);
  assert.match(table, /\(unfinished\)/);
  assert.match(table, /\| Bytes per snapshot \| n\/a \|/);
  assert.doesNotMatch(table, /is an estimate/);
  assert.match(table, /\| Slowest server tick \| n\/a \|/);
});

test('analyzeLag supports --player filtering across multi-human matches', async () => {
  const base = makeSyntheticMatch({ durationSec: 20, playerId: 1 });
  base.push({
    type: 'client_sample',
    at: '2026-12-16T04:00:10.000Z',
    roomId: 'room-1',
    matchId: 'match-11111111-1111-4111-8111-111111111111',
    tick: 200,
    playerId: 7,
    pingMs: 99,
    fps: 15,
    lowFpsMs: 3000,
    maxSnapshotGapMs: 500,
    maxFrameMs: 120,
    maxSnapshotsPerFrame: 6,
    browser: 'safari',
    width: 1280,
    height: 720,
  });

  const combined = await analyzeLag(base);
  assert.deepEqual(combined.playerIds, [1, 7]);
  assert.match(formatLagTable(combined), /aggregated across 2 human seats/);

  const seat7 = await analyzeLag(base, { playerId: 7 });
  assert.deepEqual(seat7.playerIds, [7]);
  assert.equal(seat7.clientSampleCount, 1);
  assert.equal(seat7.pingP50Ms, 99);
  assert.equal(seat7.longestFrameMs.max, 120);
  assert.equal(seat7.maxSnapshotsPerFrame, 6);

  await assert.rejects(() => analyzeLag(base, { playerId: 99 }), /No client_sample events for player 99/);
});

test('parseArgs validates flags and CLI runs end-to-end on a JSONL file', () => {
  assert.throws(() => parseArgs(['--unknown']), /Unknown option/);
  assert.throws(() => parseArgs(['--player', '0']), /Invalid --player/);

  const dir = mkdtempSync(join(tmpdir(), 'keystone-lag-report-'));
  try {
    const logFile = join(dir, 'playtest.jsonl');
    const events = makeSyntheticMatch({ durationSec: 30 });
    Object.assign(events.find(e => e.type === 'client_sample'), { maxSocketGapMs: 201, maxFrameMs: 160 });
    writeFileSync(logFile, events.map(e => JSON.stringify(e)).join('\n') + '\n\n');

    const mdOut = execFileSync(process.execPath, [SCRIPT_PATH, logFile], { encoding: 'utf8' });
    assert.match(mdOut, /\| Metric \| Value \|/);
    assert.match(mdOut, /\| Bytes per snapshot \| 3,000 B \(est\.\) \|/);

    const jsonOut = execFileSync(process.execPath, [SCRIPT_PATH, logFile, '--json'], { encoding: 'utf8' });
    const parsed = JSON.parse(jsonOut);
    assert.equal(parsed.bytesPerSnapshot, 3000);
    assert.equal(parsed.bytesPerSnapshotEstimated, true);
    assert.equal(parsed.slowestServerTickMs, 3.2);
    assert.equal(parsed.socketGapMs.max, 201);
    assert.equal(parsed.gapCounts.browser, 1);
    assert.equal(parsed.gaps[0].cause, 'browser');
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('analyzeLag skips countdown server_samples for bytesPerSnapshot, handles mixed minFps and global skippedSamples', async () => {
  const startMs = Date.parse('2026-12-16T04:00:00.000Z');
  const matchId = 'dddd4444-0000-4000-8000-000000000004';
  const events = [
    {
      type: 'match_start',
      at: new Date(startMs).toISOString(),
      roomId: 'room-1',
      matchId,
      tick: 0,
      map: 'island',
      tickMs: 50,
      humans: 1,
      bots: 98,
      settings: { startCountdownMs: 4000 },
      participants: [{ playerId: 1, squadId: 1, playerKind: 'human' }],
    },
    // Mixed optional counters: first omits minFps with fps=10, second has fps=60, minFps=55
    {
      type: 'client_sample',
      at: new Date(startMs + 10_000).toISOString(),
      roomId: 'room-1',
      matchId,
      tick: 120,
      playerId: 1,
      pingMs: 5,
      fps: 10,
      browser: 'chrome',
      width: 1280,
      height: 720,
    },
    {
      type: 'client_sample',
      at: new Date(startMs + 15_000).toISOString(),
      roomId: 'room-1',
      matchId,
      tick: 220,
      playerId: 1,
      pingMs: 5,
      fps: 60,
      minFps: 55,
      browser: 'chrome',
      width: 1280,
      height: 720,
    },
    // Another room's event during this match window carries global skippedSamplesBefore
    {
      type: 'join',
      at: new Date(startMs + 12_000).toISOString(),
      roomId: 'other-room',
      matchId: null,
      tick: null,
      skippedSamplesBefore: 3,
    },
    // 4 s countdown + 1 s straddle have 0 outgoing snapshot bytes; slowest tick during countdown is still captured
    ...Array.from({ length: 5 }, (_, i) => ({
      type: 'server_sample',
      at: new Date(startMs + (i + 1) * 1000).toISOString(),
      roomId: null,
      matchId: null,
      tick: null,
      connections: 1,
      ticks: 20,
      tickMaxMs: i === 0 ? 19.5 : 1.0,
      outgoingBytesPerSecond: 0,
    })),
    // Active play seconds send 50,000 B/s across 20 ticks = 2,500 B/snapshot
    ...Array.from({ length: 10 }, (_, i) => ({
      type: 'server_sample',
      at: new Date(startMs + (i + 6) * 1000).toISOString(),
      roomId: null,
      matchId: null,
      tick: null,
      connections: 1,
      ticks: 20,
      tickMaxMs: 4.0,
      outgoingBytesPerSecond: 50_000,
    })),
    {
      type: 'match_end',
      at: new Date(startMs + 16_000).toISOString(),
      roomId: 'room-1',
      matchId,
      tick: 240,
      reason: 'abandoned',
      elapsedMs: 12_000,
    },
  ];

  const summary = await analyzeLag(events);
  assert.equal(summary.fps.min, 10);
  assert.equal(summary.bytesPerSnapshot, 2500);
  assert.equal(summary.slowestServerTickMs, 19.5);
  assert.equal(summary.skippedSamples, 3);
  assert.match(formatLagTable(summary), /Warning: 3 periodic samples were skipped/);
});

test('lag report attributes each delayed window once, with server before browser before network', async () => {
  const events = makeSyntheticMatch({ durationSec: 30 });
  const clients = events.filter(e => e.type === 'client_sample');
  const servers = events.filter(e => e.type === 'server_sample');
  Object.assign(clients[0], { maxSocketGapMs: 199, maxSnapshotGapMs: 199 });
  Object.assign(clients[1], { maxSocketGapMs: 200, maxFrameMs: 180 });
  Object.assign(servers[3], { maxTickGapMs: 150, eventLoopDelayP99Ms: 11.123, eventLoopDelayMaxMs: 27 });
  // The pause exactly six seconds earlier counts. A future stall must not affect the next window.
  Object.assign(clients[2], { maxSnapshotGapMs: 300, maxSocketGapMs: 250, maxFrameMs: 150 });
  servers[15].tickMaxMs = 100;
  Object.assign(clients[3], { maxSnapshotGapMs: 301 });
  Object.assign(clients[4], { maxSocketGapMs: 320, serverMaxSendGapMs: 150, maxFrameMs: 200 });
  Object.assign(clients[5], { maxSocketGapMs: 410, serverMaxSendGapMs: 149, maxFrameMs: 149,
    serverMaxBufferedBytes: 2048, serverMaxAckLagTicks: 9, dpr: 1.5, canvasWidth: 2160, canvasHeight: 1350 });
  Object.assign(servers[29], { maxTickGapMs: 149, tickMaxMs: 99, eventLoopDelayP99Ms: 10, eventLoopDelayMaxMs: 40 });
  const summary = await analyzeLag(events);
  assert.deepEqual(summary.gapCounts, { total: 5, server: 3, browser: 1, network: 1 });
  assert.deepEqual(summary.gaps.map(g => [g.gapMs, g.cause]), [
    [200, 'server'], [300, 'browser'], [301, 'server'], [320, 'server'], [410, 'network'],
  ]);
  assert.deepEqual(summary.socketGapMs, { p50: 250, p90: 410, p99: 410, max: 410 });
  const table = formatLagTable(summary);
  for (const part of ['DPR 1.5', 'canvas 2160×1350', '250 / 410 / 410 / 410 ms',
    'Server send gap max | 150.000 ms', 'Server max buffered bytes | 2,048 B',
    'Server max ack lag | 9 ticks', 'Max tick gap | 150.000 ms', '11.123 ms / 40.000 ms',
    'Gaps >= 200 ms: 5 total (server: 3, browser: 1, network: 1)',
    clients[5].at + ' · player 1 · 410 ms · network']) assert.ok(table.includes(part), part);
});

test('legacy samples show missing diagnostics as n/a and no gap breakdown when below threshold', async () => {
  const summary = await analyzeLag(makeSyntheticMatch({ durationSec: 10 }));
  assert.deepEqual(summary.gaps, []);
  assert.equal(summary.socketGapMs.max, null);
  const table = formatLagTable(summary);
  assert.match(table, /Gaps >= 200 ms: 0 total/);
  assert.doesNotMatch(table, /DPR|canvas| · player /);
  for (const label of ['Socket gap', 'Server send gap max', 'Server max buffered bytes', 'Server max ack lag',
    'Max tick gap', 'Event-loop delay']) {
    assert.ok(table.split('\n').some(line => line.includes(label) && line.endsWith('| n/a |')), label);
  }
});

test('analyzeLag divides the match\'s own snapshot bytes by its own sends, whatever else the server sent', async () => {
  const matchId = 'eeee5555-0000-4000-8000-000000000005';
  const otherMatchId = 'ffff6666-0000-4000-8000-000000000006';
  const events = makeSyntheticMatch({ matchId, durationSec: 3 });
  const samples = events.filter(e => e.type === 'server_sample');
  // Two idle sockets, admin polling and another match all add to outgoingBytes and connections.
  for (const sample of samples) Object.assign(sample, { connections: 3, outgoingBytes: 250_000 });
  samples[0].matchSnapshots = { [matchId]: { bytes: 24_000, sends: 20 }, [otherMatchId]: { bytes: 90_000, sends: 20 } };
  samples[1].matchSnapshots = { [matchId]: { bytes: 20_000, sends: 20 } };
  samples[2].matchSnapshots = { [otherMatchId]: { bytes: 70_000, sends: 10 } };
  // The final frame goes out after match_end, so the next sample reports it.
  events.push({ type: 'server_sample', at: '2026-12-16T04:00:03.400Z', roomId: null, matchId: null, tick: null,
    connections: 3, ticks: 8, outgoingBytes: 40_000, matchSnapshots: { [matchId]: { bytes: 6_000, sends: 1 } } });

  const summary = await analyzeLag(events);
  assert.equal(summary.bytesPerSnapshot, Math.round(50_000 / 41));
  assert.equal(summary.bytesPerSnapshotEstimated, false);
  const table = formatLagTable(summary);
  assert.match(table, /\| Bytes per snapshot \| 1,220 B \|/);
  assert.doesNotMatch(table, /\(est\.\)|is an estimate/);

  // Without the counters the same log falls back to the estimate, which the extra traffic skews.
  for (const event of events) delete event.matchSnapshots;
  const legacy = await analyzeLag(events);
  assert.equal(legacy.bytesPerSnapshotEstimated, true);
  assert.equal(legacy.bytesPerSnapshot, Math.round(250_000 / 60));
});

test('Game counts each match\'s snapshot frames as sent, without dropped or paused ones', () => {
  let now = 0;
  const game = new Game({ now: () => now });
  game.configure({ botFillEnabled: false });
  const sent = new Map();
  let dropping = false;
  // Returns the payload bytes, like the server's send, or 0 for a frame it drops.
  const sender = matchOf => (type, fields) => {
    if (dropping) return 0;
    const bytes = Buffer.isBuffer(fields) ? fields.length : Buffer.byteLength(JSON.stringify({ v: 0, type, ...fields }));
    if (type === 'snapshot') {
      const totals = sent.get(matchOf()) ?? { bytes: 0, sends: 0 };
      totals.bytes += bytes;
      totals.sends++;
      sent.set(matchOf(), totals);
    }
    return bytes;
  };
  const json = game.connect(sender(() => json.room.matchId));
  game.handle(json, { type: 'create_room', displayName: 'Json' });
  const binary = game.connect(sender(() => binary.room.matchId), { binarySnapshots: true, collapseSnapshots: true });
  game.handle(binary, { type: 'join_room', displayName: 'Binary', inviteCode: json.room.inviteCode });
  const other = game.connect(sender(() => other.room.matchId));
  game.handle(other, { type: 'create_room', displayName: 'Other' });
  game.controlMatch(json.room, 'start');
  game.controlMatch(other.room, 'start');
  for (let i = 0; i < 5; i++) {
    now += 50;
    game.tick();
  }
  dropping = true;
  now += 50;
  game.tick();
  dropping = false;
  // The binary seat has not acknowledged a snapshot for a second, so the server pauses it.
  now += 1000;
  game.tick();

  const { matchId } = json.room;
  assert.equal(sent.get(matchId).sends, 2 + 5 * 2 + 1);
  assert.equal(sent.get(other.room.matchId).sends, 1 + 5 + 1);
  assert.deepEqual(game.drainMatchSnapshotStats(), Object.fromEntries(sent));
  assert.equal(game.drainMatchSnapshotStats(), null);
});

// A 100×100 open map with no bots or power-ups, so every run sends frames of the same sizes.
const OPEN_MAP = Object.freeze({ width: 100, height: 100, tiles: '.'.repeat(100 * 100) });
const V9_QUERY = 'snapshot=binary-v2&squadRank=1&standings=1&collapseShape=1&symmetricFinal=1&powerUps=1&heal=1' +
  '&bombPass=1&fastFuse=1&curses=1&aoi=1';

// Plays one 2.3-second match for a single version 9 client on a local server and returns the event log and the
// sizes of the snapshot frames the client received. idleLobby adds a second socket that waits in another room's
// lobby, and a /health request every second. The 1-second sampler runs on mocked timers, every 20 ticks.
async function runLocalMatch(t, { idleLobby }) {
  const dir = mkdtempSync(join(tmpdir(), 'keystone-lag-live-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const eventLogPath = join(dir, 'events.jsonl');
  const server = createGameServer({ autoTick: false, eventLogPath, map: OPEN_MAP, powerUpShare: 0 });
  const sockets = [];
  let matchId, frames;
  try {
    server.game.configure({ botFillEnabled: false });
    const { port } = await server.listen(0);
    const open = async query => {
      const socket = new WebSocket(`ws://127.0.0.1:${port}/ws${query}`);
      sockets.push(socket);
      const peer = { socket, messages: [], frames: [], wake: () => {} };
      socket.on('message', (data, isBinary) => {
        if (isBinary) {
          peer.frames.push(data.length);
          socket.send(JSON.stringify({ v: 0, type: 'snapshot_ack', tick: data.readUInt32LE(1) }));
        } else {
          peer.messages.push(JSON.parse(data));
        }
        peer.wake();
      });
      peer.until = predicate => new Promise((resolve, reject) => {
        const timer = setTimeout(() => reject(new Error('Timed out waiting for the server')), 5000);
        peer.wake = () => {
          if (!predicate()) return;
          clearTimeout(timer);
          peer.wake = () => {};
          resolve();
        };
        peer.wake();
      });
      await once(socket, 'open');
      return peer;
    };

    const player = await open(`?${V9_QUERY}`);
    player.socket.send(JSON.stringify({ v: 0, type: 'create_room', requestId: 1, displayName: 'Active' }));
    await player.until(() => player.messages.some(m => m.type === 'joined'));
    if (idleLobby) {
      const idle = await open('');
      idle.socket.send(JSON.stringify({ v: 0, type: 'create_room', requestId: 1, displayName: 'Idle' }));
      await idle.until(() => idle.messages.some(m => m.type === 'joined'));
    }
    const room = [...server.game.rooms.values()]
      .find(r => [...r.members].some(member => member.player.displayName === 'Active'));
    assert.ok(server.game.controlMatch(room, 'start'));
    await player.until(() => player.frames.length === 1);
    for (let tick = 1; tick <= 45; tick++) {
      server.tick();
      await player.until(() => player.frames.length === tick + 1);
      if (tick % 20 === 0) {
        if (idleLobby) await (await fetch(`http://127.0.0.1:${port}/health`)).json();
        t.mock.timers.tick(1000);
      }
    }
    assert.ok(server.game.controlMatch(room, 'end'));
    await player.until(() => player.frames.length === 47);
    // No match is playing now, but the frames since the last sample still go out in one more.
    t.mock.timers.tick(1000);
    matchId = room.matchId;
    frames = player.frames;
  } finally {
    for (const socket of sockets) socket.terminate();
    await server.close();
  }
  const events = readFileSync(eventLogPath, 'utf8').trim().split('\n').map(line => JSON.parse(line));
  return { matchId, frames, events };
}

test('bytes per snapshot from a local server matches the frames received and ignores an idle lobby connection',
  { timeout: 30_000 }, async t => {
    t.mock.timers.enable({ apis: ['setInterval'] });
    const alone = await runLocalMatch(t, { idleLobby: false });
    const withIdle = await runLocalMatch(t, { idleLobby: true });

    const summaries = [];
    for (const { matchId, frames, events } of [alone, withIdle]) {
      const samples = events.filter(e => e.type === 'server_sample');
      const counted = samples.map(s => s.matchSnapshots?.[matchId]).filter(Boolean);
      const received = frames.reduce((a, b) => a + b, 0);
      // The tick 0 frame and ticks 1 to 20, ticks 21 to 40, then ticks 41 to 45 and the result frame.
      assert.deepEqual(counted.map(c => c.sends), [21, 20, 6]);
      assert.equal(counted.reduce((sum, c) => sum + c.bytes, 0), received);
      const end = events.findIndex(e => e.type === 'match_end' && e.matchId === matchId);
      assert.ok(events.findIndex(e => e === samples.at(-1)) > end, 'the last frames are reported after match_end');

      const summary = await analyzeLag(events);
      assert.equal(summary.matchId, matchId);
      assert.equal(summary.bytesPerSnapshotEstimated, false);
      assert.equal(summary.bytesPerSnapshot, Math.round(received / frames.length));
      summaries.push(summary);
    }
    assert.equal(withIdle.events.filter(e => e.type === 'server_sample')[0].connections, 2);
    assert.deepEqual(withIdle.frames, alone.frames);
    assert.equal(summaries[1].bytesPerSnapshot, summaries[0].bytesPerSnapshot);

    // The older estimate counts the idle socket as a recipient, which is the bug this replaces.
    const legacy = [];
    for (const { events } of [alone, withIdle]) {
      for (const event of events) delete event.matchSnapshots;
      legacy.push(await analyzeLag(events));
    }
    assert.ok(legacy.every(summary => summary.bytesPerSnapshotEstimated));
    assert.notEqual(legacy[1].bytesPerSnapshot, legacy[0].bytesPerSnapshot);
  });
