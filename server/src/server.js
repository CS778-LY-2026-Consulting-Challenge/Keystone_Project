import { createServer } from 'node:http';
import { monitorEventLoopDelay } from 'node:perf_hooks';
import { WebSocket, WebSocketServer } from 'ws';
import { Game, TICK_RATE } from './game.js';
import { EventLog } from './event-log.js';
import { readGhostConfig, writeGhostConfig } from './ghost-config-store.js';
import { createHttpApp } from './http-app.js';
import { decode, MATCH_LEFT_CLOSE_CODE, OVERLOADED_CLOSE_CODE } from './protocol.js';
import { createTickScheduler } from './tick-scheduler.js';

export function createGameServer({ movementSpeed = 5, countdownMs, playAgainCountdownMs, startCountdownMs,
  matchmakingWaitMs, matchmakingLobbyCountdownMs, inviteBaseUrl, roomCapacity,
  zonesEnabled, zoneWarningMs, outerZoneOpenMs, centerZoneOpenMs,
  collapseStartMs, collapseIntervalMs, matchDurationMs, map, powerUpShare, adminToken, adminGithub, adminGithubFetch, eventLogPath, ghostConfigPath,
  admissionMs = 30000, pingMs = 30000, maxCatchUpTicks, autoTick = true,
  burst = 240, rate = 60, maxPayload = 4096, maxBuffered = 262144, onError = (error) => console.error('Server error:', error) } = {}) {
  const tickDurations = [];
  let lastTickStartAt = null;
  let maxTickGapMs = 0;
  let game;
  let metrics;
  const runTick = () => {
    const start = performance.now();
    if (lastTickStartAt !== null) maxTickGapMs = Math.max(maxTickGapMs, start - lastTickStartAt);
    lastTickStartAt = start;
    game.tick();
    metrics.tickDurationMs = performance.now() - start;
    tickDurations.push(metrics.tickDurationMs);
  };
  // Validate scheduler options before opening files or starting background intervals.
  const tickLoop = createTickScheduler({
    intervalMs: 1000 / TICK_RATE,
    maxCatchUpTicks,
    onTick: runTick,
  });
  game = new Game({ movementSpeed, countdownMs, playAgainCountdownMs, startCountdownMs, matchmakingWaitMs,
    matchmakingLobbyCountdownMs, inviteBaseUrl, roomCapacity, collapseStartMs, collapseIntervalMs, matchDurationMs, map,
    zonesEnabled, zoneWarningMs, outerZoneOpenMs, centerZoneOpenMs, powerUpShare });
  let saveGhostConfig;
  if (ghostConfigPath) {
    try {
      const saved = readGhostConfig(ghostConfigPath);
      if (saved !== undefined && !game.configureGhosts(saved)) {
        throw new Error('Invalid ghost settings');
      }
    } catch (error) {
      onError(new Error(`Cannot load ghost settings from ${ghostConfigPath}. Using defaults.`, { cause: error }));
    }
    saveGhostConfig = config => writeGhostConfig(ghostConfigPath, config);
  }
  const eventLog = new EventLog(eventLogPath, onError);
  game.onEvent = (event, room) => eventLog.record(event, room);
  const http = createServer();
  const wss = new WebSocketServer({ server: http, path: '/ws', maxPayload, perMessageDeflate: false });
  const initialMemory = process.memoryUsage();
  const metricSampleMs = 1000;
  const metricWindowMs = 5 * 60 * 1000;
  const metricSamples = [];
  metrics = {
    tickDurationMs: 0,
    cpuPercent: 0,
    outgoingBytesPerSecond: 0,
    memoryRssBytes: initialMemory.rss,
    memoryHeapUsedBytes: initialMemory.heapUsed,
    get connections() { return wss.clients.size; },
    get reconnects() { return game.reconnects; },
    get history() {
      const endMs = Math.round(performance.now());
      return {
        endMs,
        windowMs: metricWindowMs,
        samples: metricSamples.filter(([atMs]) => atMs >= endMs - metricWindowMs)
      };
    }
  };
  http.on('request', createHttpApp({ game, metrics, adminToken, adminGithub, adminGithubFetch, eventLog, saveGhostConfig, onError }));

  const sockets = new Set();
  let closedSocketBytes = 0;
  http.on('connection', socket => {
    sockets.add(socket);
    socket.once('close', () => {
      closedSocketBytes += socket.bytesWritten;
      sockets.delete(socket);
    });
  });

  const delay = monitorEventLoopDelay({ resolution: 10 });
  delay.enable();
  let previousSampleAt = performance.now();
  let previousCpu = process.cpuUsage();
  let previousBytes = 0;
  const sampleMetrics = setInterval(() => {
    const now = performance.now();
    const elapsedMs = now - previousSampleAt;
    const cpu = process.cpuUsage();
    const cpuMicros = (cpu.user - previousCpu.user) + (cpu.system - previousCpu.system);
    let bytes = closedSocketBytes;
    for (const socket of sockets) {
      // Pending writes can be discarded when a socket is destroyed.
      bytes += Math.max(0, socket.bytesWritten - socket.writableLength);
    }

    const memory = process.memoryUsage();
    metrics.cpuPercent = 100 * cpuMicros / (elapsedMs * 1000);
    const outgoingBytes = Math.max(0, bytes - previousBytes);
    metrics.outgoingBytesPerSecond = 1000 * outgoingBytes / elapsedMs;
    metrics.memoryRssBytes = memory.rss;
    metrics.memoryHeapUsedBytes = memory.heapUsed;

    tickDurations.sort((a, b) => a - b);
    const p95 = tickDurations[Math.ceil(0.95 * tickDurations.length) - 1];
    const playing = [...game.rooms.values()].some(room => room.phase === 'playing');
    // Snapshot bytes and frames each match sent in this interval. A match that ended during it,
    // after its final snapshot, still gets this one last sample.
    const matchSnapshots = game.drainMatchSnapshotStats();
    if (playing || matchSnapshots) {
      eventLog.record({ type: 'server_sample', at: new Date().toISOString(), roomId: null, matchId: null, tick: null,
        connections: metrics.connections, ticks: tickDurations.length, tickP95Ms: p95 ?? null,
        maxTickGapMs: tickDurations.length < 2 ? null : Math.round(maxTickGapMs * 1000) / 1000,
        eventLoopDelayP99Ms: delay.count ? Math.round(delay.percentile(99) / 1000) / 1000 : null,
        eventLoopDelayMaxMs: delay.count ? Math.round(delay.max / 1000) / 1000 : null,
        tickMaxMs: tickDurations.at(-1) ?? null, cpuPercent: metrics.cpuPercent,
        memoryRssBytes: memory.rss, memoryHeapUsedBytes: memory.heapUsed,
        outgoingBytes: Math.round(outgoingBytes),
        outgoingBytesPerSecond: Math.round(metrics.outgoingBytesPerSecond),
        ...(matchSnapshots && { matchSnapshots }) });
    }
    if (!playing) lastTickStartAt = null;
    maxTickGapMs = 0;
    delay.reset();
    // Compact [atMs, tickP95Ms, outgoingBytesPerSecond] samples keep poll responses small.
    metricSamples.push([Math.round(now), p95 === undefined ? null : Math.round(p95 * 1000) / 1000,
      Math.round(metrics.outgoingBytesPerSecond)]);
    if (metricSamples.length > metricWindowMs / metricSampleMs) metricSamples.shift();
    tickDurations.length = 0;

    previousSampleAt = now;
    previousCpu = cpu;
    previousBytes = bytes;
  }, metricSampleMs);
  // ws forwards HTTP errors; report each error once and retain both listeners.
  const reported = new WeakSet();
  const reportError = (error) => {
    if (reported.has(error)) return;
    reported.add(error); onError(error);
  };
  http.on('error', reportError);
  wss.on('error', reportError);
  const timers = new Set();
  wss.on('connection', (socket, request) => {
    const query = new URL(request.url, 'http://localhost').searchParams;
    const snapshotFormat = query.get('snapshot');
    const collapseSnapshots = snapshotFormat === 'binary-v2';
    const binarySnapshots = collapseSnapshots || snapshotFormat === 'binary';
    const rankedSnapshots = collapseSnapshots && query.get('squadRank') === '1';
    const standingsSnapshots = rankedSnapshots && query.get('standings') === '1';
    const powerUpSnapshots = query.get('powerUps') === '1' && (standingsSnapshots || !binarySnapshots);
    // Bomb Pass (#318) adds tile 'w' and flag bit 4; Fast Fuse (#320) adds tile 'f' and flag bit 6.
    // Older powerUps=1 decoders reject unknown tiles and flags, so each capability is negotiated separately.
    const bombPassSnapshots = powerUpSnapshots && query.get('bombPass') === '1';
    const fastFuseSnapshots = powerUpSnapshots && query.get('fastFuse') === '1';
    // Binary version 6 adds healing tile cooldowns (#144) after the power-ups of version 5.
    const healSnapshots = powerUpSnapshots && standingsSnapshots && query.get('heal') === '1';
    // Binary version 7 adds Mischief Skull tiles ('c') and active player curses (#322) after version 6.
    const curseSnapshots = query.get('curses') === '1' && (healSnapshots || !binarySnapshots);
    const freeMoveSnapshots = binarySnapshots && curseSnapshots && query.get('freeMove') === '1';
    // Binary version 9 sends each client only what is near its player (#366). It builds on version 7.
    const aoiSnapshots = binarySnapshots && curseSnapshots && query.get('aoi') === '1';
    // Class skills (#430): a skill field on JSON snapshot players, or a trailing section in binary version 9.
    const skillSnapshots = query.get('skills') === '1' && (aoiSnapshots || !binarySnapshots);
    // ghost_state carries only the changed entries after the first one (#366).
    const ghostDelta = query.get('ghostDelta') === '1';
    const coastlineCollapse = query.get('collapseShape') === '1';
    const symmetricFinal = coastlineCollapse && query.get('symmetricFinal') === '1';
    const ghostControls = query.get('ghosts') === '1' && snapshotFormat !== 'binary';
    const shortGhostCooldown = query.get('ghostCooldown5s') === '1';
    const ghostDeadline = query.get('ghostDeadline') === '1';
    // bomb_hits messages tell bomb owners whom they hit (#238).
    const hitFeedback = query.get('hits') === '1';
    const combatStats = query.get('combatStats') === '1';
    const spectatorStats = query.get('spectatorStats') === '1';
    // The client shows a 3, 2, 1 countdown while the match holds tick 0.
    const startCountdown = query.get('startCountdown') === '1';
    let stopping = false;
    let admission = null;
    const clearAdmission = () => {
      if (admission === null) return;
      clearTimeout(admission);
      admission = null;
    };
    const close = (code) => {
      if (stopping) return;
      stopping = true;
      clearAdmission();
      // Remove the seat immediately; lobby notifications are coalesced by Game.
      game.disconnect(client);
      socket.close(code);
      const timer = setTimeout(() => { timers.delete(timer); socket.terminate(); }, 1000);
      timers.add(timer); timer.unref();
    };
    const client = game.connect((type, fields) => {
      if (stopping || socket.readyState !== WebSocket.OPEN) return 0;
      if (socket.bufferedAmount > maxBuffered) { close(OVERLOADED_CLOSE_CODE); return 0; }
      const payload = Buffer.isBuffer(fields) ? fields : JSON.stringify({ v: 0, type, ...fields });
      socket.send(payload);
      // The payload bytes sent. Game adds up the snapshot ones for each match (matchSnapshots in server_sample).
      return typeof payload === 'string' ? Buffer.byteLength(payload) : payload.length;
    }, { binarySnapshots, collapseSnapshots, rankedSnapshots, standingsSnapshots, powerUpSnapshots, bombPassSnapshots,
      fastFuseSnapshots, healSnapshots, curseSnapshots, coastlineCollapse, symmetricFinal, ghostControls, shortGhostCooldown,
      ghostDeadline, hitFeedback, combatStats, spectatorStats, startCountdown, freeMoveSnapshots, aoiSnapshots, ghostDelta,
      skillSnapshots, bufferedAmount: () => socket.bufferedAmount, close });
    const armAdmission = () => {
      if (stopping || admission !== null) return;
      admission = setTimeout(() => {
        admission = null;
        if (!client.room && !client.queueEntry) close(1008);
      }, admissionMs);
    };
    let tokens = burst, last = performance.now(), alive = true;
    armAdmission();
    const heartbeat = setInterval(() => {
      if (!alive) { game.disconnect(client); socket.terminate(); return; }
      alive = false; if (socket.readyState === WebSocket.OPEN) socket.ping();
    }, pingMs);
    socket.on('pong', () => { alive = true; });
    socket.on('message', (data, binary) => {
      if (stopping) return;
      const now = performance.now();
      tokens = Math.min(burst, tokens + (now - last) * rate / 1000); last = now;
      if (tokens < 1) { close(1008); return; } tokens--;
      const result = decode(data, binary);
      if (result.error) {
        client.send('error', { ...result.error, message: result.error.code.replaceAll('_', ' ').toLowerCase() });
        if (result.error.fatal) close(1008);
        return;
      }
      game.handle(client, result.message);
      if (client.room || client.queueEntry) clearAdmission();
      else armAdmission();
    });
    // ws closes invalid UTF-8 with 1007 and oversized messages with 1009.
    socket.on('error', () => { game.disconnect(client); });
    socket.on('close', code => {
      stopping = true;
      clearAdmission();
      clearInterval(heartbeat);
      game.disconnect(client, { voluntary: code === MATCH_LEFT_CLOSE_CODE });
    });
  });
  if (autoTick) tickLoop.start();
  return { http, game, metrics, tick: runTick,
    listen(port = 3000, host = '127.0.0.1') { return new Promise((resolve, reject) => {
      http.once('error', reject); http.listen(port, host, () => { http.off('error', reject); resolve(http.address()); });
    }); },
    async close() {
      tickLoop.stop();
      delay.disable();
      clearInterval(sampleMetrics);
      for (const timer of timers) clearTimeout(timer);
      for (const socket of wss.clients) socket.terminate();
      await new Promise((resolve) => wss.close(resolve));
      if (http.listening) await new Promise((resolve, reject) => http.close((error) => error ? reject(error) : resolve()));
      game.recordShutdown();
      await eventLog.close();
    }
  };
}
