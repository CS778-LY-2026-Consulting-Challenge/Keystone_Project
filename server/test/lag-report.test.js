import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { analyzeLag, formatLagTable, parseArgs, percentile } from '../lag-report.js';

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
  assert.equal(summary.slowestServerTickMs, 12.4);

  const table = formatLagTable(summary);
  assert.match(table, /\| FPS \(median \/ p5\) \| 60 \/ 25 FPS \|/);
  assert.match(table, /\| Seconds under 30 FPS \| 1\.2 s \|/);
  assert.match(table, /\| Longest frame \(max \/ 5 s median\) \| 88 ms \/ 20 ms \|/);
  assert.match(table, /\| Most snapshots in one frame \| 4 \|/);
  assert.match(table, /\| Snapshot gap, 5 s max \(p50 \/ p90 \/ p99 \/ max\) \| 140 \/ 215 \/ 230 \/ 230 ms \|/);
  assert.match(table, /\| Ping \(p50\) \| 4 ms \|/);
  assert.match(table, /\| Bytes per snapshot \| 3,000 B \|/);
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
  assert.equal(summary.slowestServerTickMs, null);

  const table = formatLagTable(summary);
  assert.match(table, /\(unfinished\)/);
  assert.match(table, /\| Bytes per snapshot \| n\/a \|/);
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
    assert.match(mdOut, /\| Bytes per snapshot \| 3,000 B \|/);

    const jsonOut = execFileSync(process.execPath, [SCRIPT_PATH, logFile, '--json'], { encoding: 'utf8' });
    const parsed = JSON.parse(jsonOut);
    assert.equal(parsed.bytesPerSnapshot, 3000);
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
