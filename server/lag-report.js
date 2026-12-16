// Offline only. Run with: node server/lag-report.js [logPath] [--match <matchId>] [--player <playerId>] [--json]
import { createReadStream } from 'node:fs';
import { createInterface } from 'node:readline';
import { fileURLToPath, pathToFileURL } from 'node:url';

export const DEFAULT_LOG_PATH = fileURLToPath(new URL('./data/playtest.jsonl', import.meta.url));

/**
 * Nearest-rank percentile matching server/playtest-report.js and server/src/server.js.
 * Returns null for an empty array.
 */
export function percentile(values, p) {
  if (!values.length) return null;
  const sorted = [...values].sort((a, b) => a - b);
  const index = Math.min(sorted.length - 1, Math.max(0, Math.ceil(p * sorted.length) - 1));
  return sorted[index];
}

function numericValues(list, key) {
  const out = [];
  for (const item of list) {
    if (typeof item[key] === 'number' && Number.isFinite(item[key])) out.push(item[key]);
  }
  return out;
}

function maxOf(values) {
  if (!values.length) return null;
  let max = -Infinity;
  for (const v of values) if (v > max) max = v;
  return max;
}

function minOf(values) {
  if (!values.length) return null;
  let min = Infinity;
  for (const v of values) if (v < min) min = v;
  return min;
}

function gapStats(samples, key) {
  const values = numericValues(samples, key);
  return {
    p50: percentile(values, 0.5),
    p90: percentile(values, 0.9),
    p99: percentile(values, 0.99),
    max: maxOf(values),
  };
}

function attributeGaps(clientSamples, serverSamples) {
  const stalls = serverSamples.filter(s => s.maxTickGapMs >= 150 || s.tickMaxMs >= 100)
    .map(s => Date.parse(s.at));
  const gapCounts = { total: 0, server: 0, browser: 0, network: 0 };
  const gaps = [];
  for (const sample of clientSamples) {
    const gapMs = Math.max(sample.maxSnapshotGapMs ?? 0, sample.maxSocketGapMs ?? 0);
    if (gapMs < 200) continue;
    const end = Date.parse(sample.at);
    const serverLate = sample.serverMaxSendGapMs >= 150 || stalls.some(t => t >= end - 6000 && t <= end);
    const cause = serverLate ? 'server' : (sample.maxFrameMs >= 150 ? 'browser' : 'network');
    gapCounts.total++;
    gapCounts[cause]++;
    gaps.push({ at: sample.at ?? null, playerId: sample.playerId ?? null, gapMs, cause });
  }
  return { gapCounts, gaps };
}

// Logs from before #447 have no per-match snapshot counts. This estimate divides every byte the server wrote,
// including other matches, idle sockets and HTTP, by ticks × connections, which counts lobby sockets as recipients.
function estimateBytesPerSnapshot(match, startMs, matchedServerSamples) {
  // Exclude the start countdown (no periodic snapshots are sent) and its straddling first 1 s sample when possible.
  const activeCutoffMs = Number.isFinite(startMs) ? startMs + match.startCountdownMs + 1000 : NaN;
  const postCountdownSamples = Number.isFinite(activeCutoffMs)
    ? matchedServerSamples.filter(s => Date.parse(s.at) > activeCutoffMs)
    : [];
  const byteSamples = postCountdownSamples.length
    ? postCountdownSamples
    : (Number.isFinite(startMs) && match.startCountdownMs > 0
        ? matchedServerSamples.filter(s => Date.parse(s.at) >= startMs + match.startCountdownMs)
        : matchedServerSamples);

  let totalOutgoingBytes = 0;
  let totalSnapshotsSent = 0;
  for (const s of byteSamples) {
    // Legacy samples only have a rate, so assume a one-second interval for those.
    const bytes = s.outgoingBytes === undefined ? s.outgoingBytesPerSecond : s.outgoingBytes;
    if (Number.isFinite(bytes) &&
        typeof s.ticks === 'number' && s.ticks > 0 &&
        typeof s.connections === 'number' && s.connections > 0) {
      totalOutgoingBytes += bytes;
      totalSnapshotsSent += s.ticks * s.connections;
    }
  }
  return totalSnapshotsSent > 0 ? Math.round(totalOutgoingBytes / totalSnapshotsSent) : null;
}

function selectMatch(matches, matchQuery) {
  const ordered = [...matches.values()];
  if (!ordered.length) throw new Error('No matches found in event log');
  if (!matchQuery) return ordered.at(-1);
  const exact = matches.get(matchQuery);
  if (exact) return exact;
  const prefixed = ordered.filter(m => m.matchId.startsWith(matchQuery));
  if (prefixed.length === 1) return prefixed[0];
  const available = ordered.map(m => `${m.matchId} (${m.startedAt ?? 'unknown'})`).join(', ');
  if (prefixed.length > 1) {
    throw new Error(`Ambiguous --match prefix "${matchQuery}". Matches: ${available}`);
  }
  throw new Error(`Match "${matchQuery}" not found. Available matches: ${available}`);
}

export async function analyzeLag(events, options = {}) {
  const { matchId: requestedMatchId = null, playerId: requestedPlayerId = null } = options;
  const matches = new Map();
  const serverSamples = [];
  const skippedEvents = [];
  // Snapshot payload bytes and frames per match, from server_sample matchSnapshots (#447).
  const snapshotTotals = new Map();

  for await (const e of events) {
    if (!e || typeof e !== 'object') continue;
    if (typeof e.skippedSamplesBefore === 'number' && e.skippedSamplesBefore > 0) {
      skippedEvents.push({ at: e.at ?? null, matchId: e.matchId ?? null, count: e.skippedSamplesBefore });
    }
    const { type, matchId } = e;
    if (type === 'server_sample') {
      serverSamples.push(e);
      if (e.matchSnapshots && typeof e.matchSnapshots === 'object') {
        for (const [id, counts] of Object.entries(e.matchSnapshots)) {
          if (!Number.isFinite(counts?.bytes) || !Number.isFinite(counts?.sends)) continue;
          const total = snapshotTotals.get(id) ?? { bytes: 0, sends: 0 };
          total.bytes += counts.bytes;
          total.sends += counts.sends;
          snapshotTotals.set(id, total);
        }
      }
      continue;
    }
    if (type === 'match_start' && matchId) {
      const participants = Array.isArray(e.participants) ? e.participants : [];
      const humans = typeof e.humans === 'number'
        ? e.humans
        : participants.filter(p => p.playerKind === 'human').length;
      const bots = typeof e.bots === 'number'
        ? e.bots
        : participants.filter(p => p.playerKind === 'bot').length;
      matches.set(matchId, {
        matchId,
        map: e.map ?? null,
        gitSha: e.gitSha ?? null,
        startedAt: e.at ?? null,
        endedAt: null,
        lastEventAt: e.at ?? null,
        reason: null,
        elapsedMs: null,
        tickMs: e.tickMs ?? 50,
        startCountdownMs: typeof e.settings?.startCountdownMs === 'number' ? e.settings.startCountdownMs : 0,
        maxTick: typeof e.tick === 'number' ? e.tick : 0,
        humans,
        bots,
        clientSamples: [],
      });
      continue;
    }
    if (!matchId) continue;
    const match = matches.get(matchId);
    if (!match) continue;
    if (e.at && (!match.lastEventAt || Date.parse(e.at) >= Date.parse(match.lastEventAt))) {
      match.lastEventAt = e.at;
    }
    if (typeof e.tick === 'number' && e.tick > match.maxTick) match.maxTick = e.tick;
    if (type === 'match_end') {
      match.endedAt = e.at ?? match.lastEventAt;
      match.reason = e.reason ?? null;
      if (typeof e.elapsedMs === 'number') match.elapsedMs = e.elapsedMs;
    } else if (type === 'client_sample') {
      match.clientSamples.push(e);
    }
  }

  const match = selectMatch(matches, requestedMatchId);
  const allSamplePlayers = [...new Set(match.clientSamples.map(s => s.playerId).filter(id => id !== undefined))];
  let clientSamples = match.clientSamples;
  if (requestedPlayerId !== null) {
    clientSamples = clientSamples.filter(s => s.playerId === requestedPlayerId);
    if (!clientSamples.length) {
      const available = allSamplePlayers.length ? allSamplePlayers.join(', ') : 'none';
      throw new Error(`No client_sample events for player ${requestedPlayerId} in match ${match.matchId} (players with samples: ${available})`);
    }
  }

  const startMs = match.startedAt ? Date.parse(match.startedAt) : NaN;
  const endTimestamp = match.endedAt ?? match.lastEventAt;
  const endMs = endTimestamp ? Date.parse(endTimestamp) : NaN;
  const matchedServerSamples = Number.isFinite(startMs) && Number.isFinite(endMs)
    ? serverSamples.filter(s => {
        const ts = Date.parse(s.at);
        return Number.isFinite(ts) && ts >= startMs && ts <= endMs;
      })
    : [];

  let skippedSamples = 0;
  for (const s of skippedEvents) {
    const ts = s.at ? Date.parse(s.at) : NaN;
    if (Number.isFinite(startMs) && Number.isFinite(endMs) && Number.isFinite(ts)) {
      if (ts >= startMs && ts <= endMs) skippedSamples += s.count;
    } else if (s.matchId === match.matchId) {
      skippedSamples += s.count;
    }
  }

  const fpsValues = numericValues(clientSamples, 'fps');
  const minFpsValues = numericValues(clientSamples, 'minFps');
  const lowFpsValues = numericValues(clientSamples, 'lowFpsMs');
  const maxFrameValues = numericValues(clientSamples, 'maxFrameMs');
  const maxSnapshotsPerFrameValues = numericValues(clientSamples, 'maxSnapshotsPerFrame');
  const pingValues = numericValues(clientSamples, 'pingMs');
  const tickMaxValues = numericValues(matchedServerSamples, 'tickMaxMs');

  // Every snapshot frame the match sent, from the server's own count. Only older logs fall back to an estimate.
  const exactSnapshots = snapshotTotals.get(match.matchId);
  const exact = exactSnapshots?.sends > 0;
  const bytesPerSnapshot = exact
    ? Math.round(exactSnapshots.bytes / exactSnapshots.sends)
    : estimateBytesPerSnapshot(match, startMs, matchedServerSamples);

  const durationMs = match.elapsedMs !== null
    ? match.elapsedMs
    : (match.maxTick > 0 ? match.maxTick * match.tickMs : (Number.isFinite(startMs) && Number.isFinite(endMs) ? Math.max(0, endMs - startMs) : 0));

  const lastSample = clientSamples.at(-1) ?? null;
  const browsers = [...new Set(clientSamples.map(s => s.browser).filter(Boolean))];
  const playerIds = requestedPlayerId !== null ? [requestedPlayerId] : allSamplePlayers;

  return {
    matchId: match.matchId,
    map: match.map,
    gitSha: match.gitSha && match.gitSha !== 'unknown' ? match.gitSha : null,
    startedAt: match.startedAt,
    endedAt: match.endedAt,
    finished: match.endedAt !== null,
    reason: match.reason,
    humans: match.humans,
    bots: match.bots,
    durationSec: Math.round((durationMs / 1000) * 10) / 10,
    playerIds,
    clientSampleCount: clientSamples.length,
    serverSampleCount: matchedServerSamples.length,
    skippedSamples,
    browser: browsers.length === 1 ? browsers[0] : (browsers.length > 1 ? browsers.join(', ') : null),
    screen: lastSample && lastSample.width && lastSample.height
      ? { width: lastSample.width, height: lastSample.height }
      : null,
    dpr: lastSample?.dpr ?? null,
    canvasWidth: lastSample?.canvasWidth ?? null,
    canvasHeight: lastSample?.canvasHeight ?? null,
    fps: {
      median: percentile(fpsValues, 0.5),
      p5: percentile(fpsValues, 0.05),
      min: minOf([...fpsValues, ...minFpsValues]),
    },
    secondsUnder30Fps: lowFpsValues.length
      ? Math.round((lowFpsValues.reduce((a, b) => a + b, 0) / 1000) * 100) / 100
      : null,
    longestFrameMs: {
      max: maxOf(maxFrameValues),
      median: percentile(maxFrameValues, 0.5),
    },
    maxSnapshotsPerFrame: maxOf(maxSnapshotsPerFrameValues),
    snapshotGapMs: gapStats(clientSamples, 'maxSnapshotGapMs'),
    socketGapMs: gapStats(clientSamples, 'maxSocketGapMs'),
    serverMaxSendGapMs: maxOf(numericValues(clientSamples, 'serverMaxSendGapMs')),
    serverMaxBufferedBytes: maxOf(numericValues(clientSamples, 'serverMaxBufferedBytes')),
    serverMaxAckLagTicks: maxOf(numericValues(clientSamples, 'serverMaxAckLagTicks')),
    maxTickGapMs: maxOf(numericValues(matchedServerSamples, 'maxTickGapMs')),
    eventLoopDelayP99Ms: maxOf(numericValues(matchedServerSamples, 'eventLoopDelayP99Ms')),
    eventLoopDelayMaxMs: maxOf(numericValues(matchedServerSamples, 'eventLoopDelayMaxMs')),
    ...attributeGaps(clientSamples, serverSamples),
    pingP50Ms: percentile(pingValues, 0.5),
    bytesPerSnapshot,
    // True when bytesPerSnapshot comes from an older log's total server traffic, not the match's own snapshots.
    bytesPerSnapshotEstimated: !exact && bytesPerSnapshot !== null,
    slowestServerTickMs: maxOf(tickMaxValues),
  };
}

function fmtMs(value, decimals = 0) {
  if (value === null || value === undefined) return 'n/a';
  return decimals > 0 ? `${value.toFixed(decimals)} ms` : `${Math.round(value)} ms`;
}

function fmtBytes(value) {
  if (value === null || value === undefined) return 'n/a';
  return `${Math.round(value).toLocaleString('en-US')} B`;
}

export function formatLagTable(summary) {
  const metaParts = [
    `Match \`${summary.matchId}\``,
    summary.map ? `map \`${summary.map}\`` : null,
    `${summary.humans} human, ${summary.bots} bots`,
    `${summary.durationSec.toFixed(1)} s${summary.finished ? '' : ' (unfinished)'}`,
    `${summary.clientSampleCount} client samples`,
    summary.browser
      ? (summary.screen ? `${summary.browser} ${summary.screen.width}×${summary.screen.height}` : summary.browser)
      : null,
    summary.dpr ? `DPR ${summary.dpr}` : null,
    summary.canvasWidth && summary.canvasHeight ? `canvas ${summary.canvasWidth}×${summary.canvasHeight}` : null,
    summary.gitSha ? `commit \`${summary.gitSha}\`` : null,
  ].filter(Boolean);

  const fpsCell = summary.fps.median !== null
    ? `${summary.fps.median} / ${summary.fps.p5} FPS`
    : 'n/a';
  const lowFpsCell = summary.secondsUnder30Fps !== null
    ? `${summary.secondsUnder30Fps.toFixed(1)} s`
    : 'n/a';
  const longestFrameCell = summary.longestFrameMs.max !== null
    ? `${summary.longestFrameMs.max} ms / ${summary.longestFrameMs.median} ms`
    : 'n/a';
  const maxSnapsCell = summary.maxSnapshotsPerFrame !== null
    ? String(summary.maxSnapshotsPerFrame)
    : 'n/a';
  const gapCell = gap => gap.p50 === null ? 'n/a' : `${gap.p50} / ${gap.p90} / ${gap.p99} / ${gap.max} ms`;
  const ackCell = summary.serverMaxAckLagTicks === null ? 'n/a' : `${summary.serverMaxAckLagTicks} ticks`;
  const loopCell = summary.eventLoopDelayP99Ms === null && summary.eventLoopDelayMaxMs === null
    ? 'n/a' : `${fmtMs(summary.eventLoopDelayP99Ms, 3)} / ${fmtMs(summary.eventLoopDelayMaxMs, 3)}`;
  const pingCell = fmtMs(summary.pingP50Ms, 0);
  const bytesCell = `${fmtBytes(summary.bytesPerSnapshot)}${summary.bytesPerSnapshotEstimated ? ' (est.)' : ''}`;
  const tickCell = fmtMs(summary.slowestServerTickMs, 1);

  const lines = [
    metaParts.join(' · '),
    '',
    '| Metric | Value |',
    '| --- | --- |',
    `| FPS (median / p5) | ${fpsCell} |`,
    `| Seconds under 30 FPS | ${lowFpsCell} |`,
    `| Longest frame (max / 5 s median) | ${longestFrameCell} |`,
    `| Most snapshots in one frame | ${maxSnapsCell} |`,
    `| Snapshot gap, 5 s max (p50 / p90 / p99 / max) | ${gapCell(summary.snapshotGapMs)} |`,
    `| Socket gap, 5 s max (p50 / p90 / p99 / max) | ${gapCell(summary.socketGapMs)} |`,
    `| Server send gap max | ${fmtMs(summary.serverMaxSendGapMs, 3)} |`,
    `| Server max buffered bytes | ${fmtBytes(summary.serverMaxBufferedBytes)} |`,
    `| Server max ack lag | ${ackCell} |`,
    `| Ping (p50) | ${pingCell} |`,
    `| Bytes per snapshot | ${bytesCell} |`,
    `| Slowest server tick | ${tickCell} |`,
    `| Max tick gap | ${fmtMs(summary.maxTickGapMs, 3)} |`,
    `| Event-loop delay (p99 / max) | ${loopCell} |`,
  ];

  const { total, server, browser, network } = summary.gapCounts;
  lines.push('', `Gaps >= 200 ms: ${total} total (server: ${server}, browser: ${browser}, network: ${network})`);
  if (total) lines.push('');
  for (const gap of summary.gaps) {
    lines.push(`- ${gap.at ?? 'n/a'} · player ${gap.playerId ?? 'n/a'} · ${gap.gapMs} ms · ${gap.cause}`);
  }

  if (summary.playerIds.length > 1) {
    lines.push('', `Note: aggregated across ${summary.playerIds.length} human seats (${summary.playerIds.join(', ')}). Pass \`--player <id>\` for one seat.`);
  }
  if (summary.bytesPerSnapshotEstimated) {
    lines.push('', 'Note: bytes per snapshot is an estimate from all server traffic, because this log has no per-match snapshot counts. Idle connections and other matches skew it.');
  }
  if (summary.skippedSamples > 0) {
    lines.push('', `Warning: ${summary.skippedSamples} periodic samples were skipped while writing the log.`);
  }
  return lines.join('\n');
}

export function parseArgs(argv) {
  let logPath = DEFAULT_LOG_PATH;
  let positionalSeen = false;
  let matchId = null;
  let playerId = null;
  let json = false;
  let help = false;

  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === '-h' || arg === '--help') {
      help = true;
    } else if (arg === '--json') {
      json = true;
    } else if (arg === '--match') {
      const value = argv[++i];
      if (!value) throw new Error('Expected a match ID after --match');
      matchId = value;
    } else if (arg.startsWith('--match=')) {
      matchId = arg.slice('--match='.length);
      if (!matchId) throw new Error('Expected a match ID after --match=');
    } else if (arg === '--player') {
      const raw = argv[++i];
      const parsed = Number(raw);
      if (!raw || !Number.isSafeInteger(parsed) || parsed <= 0) {
        throw new Error(`Invalid --player value "${raw ?? ''}": expected a positive integer`);
      }
      playerId = parsed;
    } else if (arg.startsWith('--player=')) {
      const raw = arg.slice('--player='.length);
      const parsed = Number(raw);
      if (!raw || !Number.isSafeInteger(parsed) || parsed <= 0) {
        throw new Error(`Invalid --player value "${raw}": expected a positive integer`);
      }
      playerId = parsed;
    } else if (arg.startsWith('-')) {
      throw new Error(`Unknown option: ${arg}`);
    } else if (!positionalSeen) {
      logPath = arg;
      positionalSeen = true;
    } else {
      throw new Error(`Unexpected argument: ${arg}`);
    }
  }
  return { logPath, matchId, playerId, json, help };
}

const USAGE = `Usage: node server/lag-report.js [logPath] [--match <matchId>] [--player <playerId>] [--json]

Reads one match from a playtest JSONL log (default: server/data/playtest.jsonl, latest match)
and prints a Markdown lag results table (or JSON with --json).`;

async function* readEvents(logPath) {
  const lines = createInterface({ input: createReadStream(logPath), crlfDelay: Infinity });
  let lineNumber = 0;
  for await (const line of lines) {
    lineNumber++;
    const trimmed = line.trim();
    if (!trimmed) continue;
    try {
      yield JSON.parse(trimmed);
    } catch (error) {
      throw new Error(`Invalid JSON on line ${lineNumber} of ${logPath}: ${error.message}`);
    }
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const opts = parseArgs(process.argv.slice(2));
    if (opts.help) {
      console.log(USAGE);
      process.exit(0);
    }
    const summary = await analyzeLag(readEvents(opts.logPath), {
      matchId: opts.matchId,
      playerId: opts.playerId,
    });
    console.log(opts.json ? JSON.stringify(summary, null, 2) : formatLagTable(summary));
  } catch (error) {
    console.error(`Error: ${error.message}`);
    process.exit(1);
  }
}
