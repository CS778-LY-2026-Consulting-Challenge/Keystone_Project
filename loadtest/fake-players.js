#!/usr/bin/env node
// Fake players for load testing (#123, #124). Each one is a WebSocket client with no
// graphics that joins a room, readies up and plays like a person at a keyboard:
// it holds a direction for a while, sometimes stops, turns when blocked and now
// and then presses the bomb key. Message format: shared/protocol-v0.md.
//
// Players can be added in steps (--steps 10,30,60,99) and split across several
// computers (--machine 2/3). Each step's results can be saved (--out) and the
// files from every computer combined with merge-results.js.
//
// Usage: node loadtest/fake-players.js [--url ws://localhost:3000/ws] [--players 10]
//        [--steps 10,30,60,99] [--step-hold 60] [--machine 1/1] [--start-at 14:30]
//        [--out results.json] [--duration 60] [--single-room | --squad-size 3] [--ramp-ms 100]
//        [--setup-timeout SECONDS] [--silence-timeout 10] [--report-every 5]
// Needs Node.js 22 or newer (built-in WebSocket); no npm install.

import { writeFileSync } from 'node:fs';
import { hostname } from 'node:os';
import { parseArgs } from 'node:util';
import snapshotReader from '../shared/snapshot-reader.js';

const DIRECTIONS = ['up', 'down', 'left', 'right'];
const SNAPSHOT_SYNC_INTERVAL_MS = 750;
const HEARTBEAT_MS = 1000; // Same as client/match/input_handler.gd; the server drops a held key after 2 s.
const MATCH_LEFT_CLOSE_CODE = 4001; // Same as server/src/protocol.js and client/network/connection.gd.
const MAX_PLAYERS = 1000;
// Match client/network/connection.gd so default load tests exercise real Godot traffic.
const DEFAULT_SNAPSHOT_PARAMS = [
  ['snapshot', 'binary-v2'],
  ['squadRank', '1'],
  ['standings', '1'],
  ['collapseShape', '1'],
  ['symmetricFinal', '1'],
  ['powerUps', '1'],
  ['heal', '1'],
  ['bombPass', '1'],
  ['fastFuse', '1'],
  ['curses', '1'],
  ['freeMove', '1'],
  // Binary version 9: only what is near the player (#366).
  ['aoi', '1']
];
const DEFAULT_FEATURE_PARAMS = [
  ['ghosts', '1'],
  ['ghostCooldown5s', '1'],
  ['ghostDeadline', '1'],
  // ghost_state lists only the changed players after the first one (#366).
  ['ghostDelta', '1'],
  ['hits', '1'],
  ['spectatorStats', '1'],
  ['combatStats', '1'],
  ['startCountdown', '1']
];

const { values: opts } = parseArgs({ options: {
  url: { type: 'string', default: process.env.KEYSTONE_URL ?? 'ws://localhost:3000/ws' },
  players: { type: 'string' },
  steps: { type: 'string' },
  'step-hold': { type: 'string', default: '60' },
  machine: { type: 'string', default: '1/1' },
  'start-at': { type: 'string' },
  out: { type: 'string' },
  duration: { type: 'string', default: '60' },
  'single-room': { type: 'boolean', default: false },
  'squad-size': { type: 'string' },
  'ramp-ms': { type: 'string', default: '100' },
  'setup-timeout': { type: 'string' },
  'silence-timeout': { type: 'string', default: '10' },
  'report-every': { type: 'string', default: '5' },
  help: { type: 'boolean', short: 'h', default: false }
} });
if (opts.help) {
  console.log('node loadtest/fake-players.js [--url URL] [--players N | --steps N1,N2,...] [--step-hold SECONDS] [--machine K/M] [--start-at HH:MM[:SS]] [--out FILE] [--duration SECONDS] [--single-room | --squad-size 1-3] [--ramp-ms MS] [--setup-timeout SECONDS] [--silence-timeout SECONDS] [--report-every SECONDS]');
  process.exit(0);
}
const usage = (message) => { console.error(message); process.exit(2); };
const toInt = (text, name, min, max) => {
  const n = Number(text);
  if (!Number.isInteger(n) || n < min || n > max) usage(`--${name} must be an integer from ${min} to ${max}`);
  return n;
};
const int = (name, min, max) => toInt(opts[name], name, min, max);

if (opts.players !== undefined && opts.steps !== undefined) usage('Use --players or --steps, not both.');
// Each step is the total number of fake players across every computer once that step has started.
const steps = opts.steps !== undefined
  ? opts.steps.split(',').map((s) => toInt(s.trim(), 'steps', 1, MAX_PLAYERS))
  : [toInt(opts.players ?? '10', 'players', 1, MAX_PLAYERS)];
if (steps.some((n, i) => i > 0 && n <= steps[i - 1])) usage('--steps must go up, for example 10,30,60,99');

const machineMatch = /^(\d+)\/(\d+)$/.exec(opts.machine);
if (!machineMatch) usage('--machine must look like 1/3 (this computer / number of computers)');
const machine = { index: Number(machineMatch[1]), count: Number(machineMatch[2]) };
if (machine.count < 1 || machine.index < 1 || machine.index > machine.count) usage('--machine K/M needs 1 <= K <= M');
const shared = machine.count > 1; // Several computers follow one timetable, so they need the same start time.
if (shared && opts['start-at'] === undefined) usage('--machine with several computers needs the same --start-at on each one, for example --start-at 14:30');
// Several computers always wait out the setup time before measuring, so it is shorter by default.
opts['setup-timeout'] ??= shared ? '20' : '60';

const singleRoom = opts['single-room'];
if (singleRoom && (shared || opts.steps !== undefined || opts['squad-size'] !== undefined)) {
  usage('--single-room requires one computer and one player count. Use --players without --steps or --squad-size.');
}
if (singleRoom && steps[0] > 99) usage('--single-room accepts at most 99 players.');
opts['squad-size'] ??= '3';

const config = { url: opts.url, steps, stepHoldMs: int('step-hold', 1, 86400) * 1000,
  durationMs: int('duration', 1, 86400) * 1000, squadSize: int('squad-size', 1, 3),
  rampMs: int('ramp-ms', 0, 60000), setupMs: int('setup-timeout', 1, 3600) * 1000,
  silenceMs: int('silence-timeout', 1, 3600) * 1000, reportMs: int('report-every', 0, 3600) * 1000 };
if (shared && steps.length > 1 && config.setupMs >= config.stepHoldMs) usage('--setup-timeout must be shorter than --step-hold when several computers share a run');
if (typeof WebSocket !== 'function') usage('Node.js 22 or newer is needed (global WebSocket).');

// Lets several computers start together: each waits for the same clock time.
// Returns that time in milliseconds since 1970, or null to start right away.
function startTime(text) {
  if (text === undefined) return null;
  const m = /^(\d{1,2}):(\d{2})(?::(\d{2}))?$/.exec(text);
  if (!m) usage('--start-at must look like 14:30 or 14:30:15 (local time today)');
  if (Number(m[1]) > 23 || Number(m[2]) > 59 || Number(m[3] ?? 0) > 59) usage(`--start-at ${text} is not a time of day`);
  const at = new Date();
  at.setHours(Number(m[1]), Number(m[2]), Number(m[3] ?? 0), 0);
  if (at.getTime() < Date.now()) usage(`--start-at ${text} has already passed`);
  return at.getTime();
}
const startAtMs = startTime(opts['start-at']);

const random = (min, max) => min + Math.random() * (max - min);
const pick = (list) => list[Math.floor(Math.random() * list.length)];
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// What happens during the current measuring window (one per step). Null while players are still joining.
let measuring = null;

// Match measurements start at GO. Track the busiest rolling second of full roster
// payloads separately, across all clients on this machine in single-room mode.
const lobbyWindow = [];
let lobbyBytes = 0;
let lobbyPeakBytesPerSecond = 0;
function recordLobbyPayload(bytes) {
  const now = performance.now();
  while (lobbyWindow.length && lobbyWindow[0].at <= now - 1000) lobbyBytes -= lobbyWindow.shift().bytes;
  lobbyWindow.push({ at: now, bytes });
  lobbyBytes += bytes;
  lobbyPeakBytesPerSecond = Math.max(lobbyPeakBytesPerSecond, lobbyBytes);
}

class FakePlayer {
  constructor(index, step, onChange) {
    this.index = index;
    this.step = step;
    this.onChange = onChange; // Called when the player reaches a match or fails.
    this.name = `fake-${String(index).padStart(3, '0')}`;
    this.state = 'waiting';
    this.seq = 0;
    this.move = 'none';
    this.timers = new Set();
    this.sentAt = new Map(); // seq -> send time, for input-to-ack latency
    this.stats = { sent: 0, bombs: 0, snapshots: 0, tiles: 0, acks: [], errors: [] };
    this.windowSnapshots = 0;
    this.lastTick = -1;
    this.position = null;
    this.playing = false; // Set at GO of the first match: after match_start and its start countdown.
    this.quietUntil = 0; // The end of the start countdown, when the server sends no snapshots.
  }

  connect({ inviteCode, isHost, groupSize, onJoined, onMatchFinished }) {
    this.isHost = isHost;
    this.groupSize = groupSize;
    this.onJoined = onJoined;
    this.onMatchFinished = onMatchFinished;
    this.state = 'connecting';
    const url = new URL(config.url);
    if (!url.searchParams.has('snapshot')) {
      for (const [key, value] of DEFAULT_SNAPSHOT_PARAMS) {
        if (!url.searchParams.has(key)) url.searchParams.set(key, value);
      }
    }
    for (const [key, value] of DEFAULT_FEATURE_PARAMS) {
      if (!url.searchParams.has(key)) url.searchParams.set(key, value);
    }
    const ws = new WebSocket(url);
    this.ws = ws;
    ws.binaryType = 'arraybuffer';
    ws.addEventListener('open', () => {
      if (this.ws !== ws) return;
      this.state = 'joining';
      this.send(inviteCode
        ? { type: 'join_room', requestId: 1, inviteCode, displayName: this.name }
        : { type: 'create_room', requestId: 1, displayName: this.name });
    });
    ws.addEventListener('message', ({ data }) => {
      if (this.ws !== ws) return;
      if (typeof data === 'string') {
        const message = JSON.parse(data);
        if (singleRoom && message.type === 'lobby_state') recordLobbyPayload(Buffer.byteLength(data));
        this.receive(message);
      } else if (this.match) {
        const snapshot = snapshotReader.decodeBinarySnapshot(data, this.match, this.playerId);
        if (snapshot) this.onSnapshot(snapshot);
        else this.giveUp('invalid binary snapshot');
      }
    });
    ws.addEventListener('error', () => {
      if (this.ws !== ws) return;
      this.fail('socket error');
    });
    ws.addEventListener('close', (event) => {
      if (this.ws !== ws) return;
      this.clearTimers();
      if (this.stopping) return;
      // Any close before the run ends is a failure, in the lobby or in the match.
      this.giveUp(`closed ${event.code}${event.reason ? ` ${event.reason}` : ''}`);
    });
  }

  prepareRestart() {
    this.clearTimers();
    const old = this.ws;
    this.ws = null;
    if (old && old.readyState <= WebSocket.OPEN) old.close(MATCH_LEFT_CLOSE_CODE);
    this.restarting = true;
    this.matchFinished = false;
    this.playerId = null;
    this.seq = 0;
    this.move = 'none';
    this.sentAt.clear();
    this.lastTick = -1;
    this.position = null;
    this.blockedSince = null;
    this.match = null;
    this.map = null;
    this.matchId = null;
    this.lastAckAt = undefined;
    this.startSent = false;
    this.lastSnapshotAt = performance.now();
  }

  send(message) {
    if (this.ws?.readyState !== WebSocket.OPEN) return;
    this.ws.send(JSON.stringify({ v: 0, ...message }));
  }

  fail(reason) {
    if (this.stats.errors.at(-1) !== reason) this.stats.errors.push(reason);
  }

  // Marks this player as failed for the whole run and tells the runner.
  giveUp(reason) {
    if (this.failed) return;
    this.fail(reason);
    this.failed = true;
    this.restarting = false;
    this.state = 'closed';
    this.clearTimers();
    if (this.isHost && !this.playerId) this.onJoined?.(null); // Guests stop waiting for an invite code.
    this.onChange();
  }

  // Like the Godot client (MATCH_SILENCE_LIMIT_MSEC): an open socket with no fresh
  // snapshots for this long counts as a dead connection.
  checkSilence(now) {
    if (this.state !== 'playing' || this.matchFinished || this.restarting || this.quietFor(now) <= config.silenceMs) return;
    this.stopping = true; // Closing it here is part of the failure, not a second one.
    this.giveUp(`no snapshot for ${config.silenceMs / 1000} s`);
    if (this.ws.readyState <= WebSocket.OPEN) this.ws.close(1000);
  }

  // How long the match has been quiet: since the last snapshot, or since the start countdown ended.
  quietFor(now) {
    return now - Math.max(this.lastSnapshotAt, this.quietUntil);
  }

  requestSync(tick, now) {
    if (now - this.lastSyncAt < SNAPSHOT_SYNC_INTERVAL_MS) return;
    this.lastSyncAt = now;
    this.send({ type: 'snapshot_sync', tick });
  }

  receive(message) {
    switch (message.type) {
      case 'joined':
        this.state = 'lobby';
        this.playerId = message.playerId;
        this.onJoined?.(message);
        this.send({ type: 'client_ready', ready: true });
        break;
      case 'lobby_state': {
        if (!this.isHost || this.startSent) break;
        const members = message.squads?.flatMap(squad => squad.members) ?? message.squadMembers;
        // Like a host pressing Start once the whole group is in and ready.
        if (members.length === this.groupSize && members.every((m) => m.ready)) {
          this.startSent = true;
          this.send({ type: 'start_match' });
        }
        break;
      }
      case 'match_start': {
        // Ignore clientSamples. Scripted players have no rendered frames or screen to report.
        // The server holds tick 0 and sends no snapshots for startCountdownMs. Like the Godot client, send input
        // from GO, and count the silence, the snapshot rate and the step's setup up to GO.
        const countdownMs = message.startCountdownMs ?? 0;
        this.clearTimers();
        if (message.matchId !== this.matchId) this.sentAt.clear();
        this.state = 'playing';
        this.restarting = false;
        this.matchFinished = false;
        this.matchId = message.matchId;
        this.match = message;
        this.map = message.map;
        // Version 9 snapshots leave out what the client already has (#366). Keep it like the Godot client.
        this.kept = {};
        this.ghostModes = new Map();
        this.squadId = message.roster?.find((member) => member.playerId === this.playerId)?.squadId;
        this.lastTick = -1;
        this.startedAt ??= performance.now() + countdownMs;
        this.lastSnapshotAt = performance.now();
        this.quietUntil = performance.now() + countdownMs;
        this.lastSyncAt = -Infinity;
        this.lastAckAt = undefined;
        const go = () => {
          this.playing = true;
          this.sendInput(false); // Protocol: send the current held state on match_start, or at GO after a countdown.
          this.onChange();
        };
        if (countdownMs > 0) this.schedule(go, countdownMs);
        else go();
        this.schedule(() => this.decide(), countdownMs + random(200, 800));
        this.onChange();
        break;
      }
      case 'snapshot':
        this.onSnapshot(message);
        break;
      case 'ghost_state':
        // With ghostDelta=1, a delta lists only the players that changed (#366).
        if (message.matchId !== this.matchId) break;
        if (!message.delta) this.ghostModes = new Map();
        for (const { playerId, mode } of message.players) this.ghostModes.set(playerId, mode);
        break;
      case 'error':
        // INVALID_ACTION can answer start_match if the lobby changed; the host retries on the next lobby_state.
        if (message.code === 'INVALID_ACTION' && this.state === 'lobby') { this.startSent = false; break; }
        this.fail(`${message.code}${message.fatal ? ' (fatal)' : ''}`);
        break;
      default: break; // Unknown server types are ignored (forward compatibility).
    }
  }

  onSnapshot(decoded) {
    if (decoded.matchId !== this.matchId || decoded.tick <= this.lastTick) return;
    if (decoded.mapBaseTick !== undefined && !snapshotReader.applySnapshotMap(this.map, decoded, this.lastTick)) {
      this.requestSync(-1, performance.now());
      return;
    }
    const snapshot = snapshotReader.keepAoiEntities(this.kept, decoded, { squadId: this.squadId, ghostModes: this.ghostModes });
    if (Array.isArray(snapshot.tileChanges) && snapshot.tileChanges.length) {
      if (typeof this.map.tiles === 'string') this.map.tiles = Array.from(this.map.tiles);
      for (const { x, y, tile } of snapshot.tileChanges) this.map.tiles[y * this.map.width + x] = tile;
    }
    this.lastTick = snapshot.tick;
    this.stats.snapshots++;
    this.windowSnapshots++;
    const now = performance.now();
    this.lastSnapshotAt = now;
    const hasTileChanges = snapshot.tileChanges instanceof Map ? snapshot.tileChanges.size > 0 : Boolean(snapshot.tileChanges?.length);
    if (snapshot.mapBaseTick !== undefined && (snapshot.fullTiles !== undefined || hasTileChanges || this.lastAckAt === undefined || now - this.lastAckAt >= 150)) {
      this.lastAckAt = now;
      this.send({ type: 'snapshot_ack', tick: this.lastTick });
    }
    for (const [seq, at] of this.sentAt) {
      if (seq > snapshot.ackSeq) break;
      this.stats.acks.push(now - at);
      measuring?.acks.push(now - at);
      this.sentAt.delete(seq);
    }
    if (snapshot.result) {
      this.matchFinished = true;
      this.clearTimers();
      this.onMatchFinished?.();
      return;
    }
    const me = snapshot.players.find((p) => p.playerId === this.playerId);
    if (!me) return;
    if (this.position && (me.x !== this.position.x || me.y !== this.position.y)) {
      this.stats.tiles++;
      this.blockedSince = null;
    } else if (this.move !== 'none') {
      this.blockedSince ??= now;
    }
    this.position = { x: me.x, y: me.y };
    // A person walking into a wall turns after a moment, but only while holding a direction.
    if (this.move !== 'none' && this.blockedSince && now - this.blockedSince > random(300, 600)) {
      this.blockedSince = null;
      this.hold(pick(DIRECTIONS.filter((d) => d !== this.move && this.isOpen(d))));
    }
  }

  isOpen(direction) {
    if (!this.map || !this.position) return true;
    const [dx, dy] = { up: [0, -1], down: [0, 1], left: [-1, 0], right: [1, 0] }[direction];
    const x = this.position.x + dx, y = this.position.y + dy;
    if (x < 0 || y < 0 || x >= this.map.width || y >= this.map.height) return false;
    const tile = this.map.tiles[y * this.map.width + x];
    return Boolean(tile) && !'#+~'.includes(tile);
  }

  // One "key press" decision: walk somewhere, stop for a bit, or tap the bomb key.
  decide() {
    if (this.state !== 'playing') return;
    const roll = Math.random();
    if (roll < 0.15) {
      this.hold('none');
      this.schedule(() => this.decide(), random(300, 1500));
      return;
    }
    if (roll < 0.35) this.sendInput(true); // Space press: one placeBomb per press, never held.
    const open = DIRECTIONS.filter((d) => this.isOpen(d));
    this.hold(pick(open.length ? open : DIRECTIONS));
    this.schedule(() => this.decide(), random(500, 3000));
  }

  hold(direction) {
    // Keep the running heartbeat when the key stays held; restarting it could pass the 2 s timeout.
    if (!direction || direction === this.move) return;
    this.move = direction;
    this.blockedSince = null; // A release or a new direction starts a fresh wall check.
    this.sendInput(false);
    clearInterval(this.heartbeat);
    this.timers.delete(this.heartbeat);
    if (direction !== 'none') {
      this.heartbeat = setInterval(() => this.sendInput(false), HEARTBEAT_MS);
      this.timers.add(this.heartbeat);
    }
  }

  sendInput(placeBomb) {
    if (this.ws?.readyState !== WebSocket.OPEN) return;
    this.seq++;
    this.sentAt.set(this.seq, performance.now());
    this.stats.sent++;
    if (placeBomb) this.stats.bombs++;
    if (measuring) {
      measuring.inputs++;
      if (placeBomb) measuring.bombs++;
    }
    this.send({ type: 'input', seq: this.seq, move: this.move, placeBomb });
  }

  schedule(fn, ms) {
    const timer = setTimeout(() => { this.timers.delete(timer); fn(); }, ms);
    this.timers.add(timer);
  }

  clearTimers() {
    for (const timer of this.timers) { clearTimeout(timer); clearInterval(timer); }
    this.timers.clear();
  }

  stop() {
    this.stopping = true;
    this.clearTimers();
    if (this.state === 'playing') {
      this.move = 'none';
      this.sendInput(false); // Release keys before leaving.
      this.state = 'done';
    }
    if (this.ws && this.ws.readyState <= WebSocket.OPEN) this.ws.close(MATCH_LEFT_CLOSE_CODE);
  }
}

// Splits every step's new players into squads, numbered across all computers, and keeps
// the squads that belong to this computer. A squad never spans two steps, because a
// match that has started takes no new players.
function planSquads() {
  const groupSize = singleRoom ? config.steps[0] : config.squadSize;
  const plan = [];
  let next = 1, squadNumber = 0;
  config.steps.forEach((target, step) => {
    const squads = [];
    while (next <= target) {
      const size = Math.min(groupSize, target - next + 1);
      if (squadNumber++ % machine.count === machine.index - 1) {
        squads.push(Array.from({ length: size }, (_, i) => next + i));
      }
      next += size;
    }
    plan.push(squads);
  });
  return plan;
}

// Players are grouped like friends sharing an invite link: the first creates
// the room, the rest join with its code. Each room becomes its own 99-seat match.
async function startGroup(players) {
  const [host, ...guests] = players;
  let restarted = false;
  const onMatchFinished = () => {
    if (stopping || restarted) return;
    restarted = true;
    for (const member of players) {
      if (!member.failed) member.prepareRestart();
    }
    startGroup(players.filter((member) => !member.failed));
  };
  if (!host) return;
  const joined = new Promise((resolve) => host.connect({ isHost: true, groupSize: players.length, onJoined: resolve, onMatchFinished }));
  const timeout = sleep(10000).then(() => null);
  const message = await Promise.race([joined, timeout]);
  if (!message) {
    if (!host.failed) { host.stop(); host.giveUp('no joined reply within 10 s'); }
    for (const guest of guests) guest.giveUp('host could not create a room');
    return;
  }
  for (const guest of guests) {
    await sleep(config.rampMs);
    if (stopping) return; // The run ended during ramp-up; open no new sockets.
    guest.connect({ inviteCode: message.inviteCode, isHost: false, groupSize: players.length, onMatchFinished });
  }
}

function percentile(sorted, p) {
  return sorted.length ? sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * p))] : NaN;
}

const round = (n) => Number.isFinite(n) ? Math.round(n * 10) / 10 : null;
const fmt = (n) => Number.isFinite(n) ? n.toFixed(1) : '-';

function report(final = false) {
  const counts = {};
  for (const p of players) counts[p.state] = (counts[p.state] ?? 0) + 1;
  const now = performance.now();
  const rates = players.filter((p) => p.startedAt && now > p.startedAt)
    .map((p) => p.stats.snapshots / ((now - p.startedAt) / 1000));
  const acks = players.flatMap((p) => p.stats.acks).sort((a, b) => a - b);
  const sum = (key) => players.reduce((total, p) => total + p.stats[key], 0);
  const line = [
    `${final ? 'final' : `t=${((now - t0) / 1000).toFixed(0)}s step ${currentStep + 1}/${config.steps.length}`}`,
    Object.entries(counts).map(([k, v]) => `${k}=${v}`).join(' '),
    `snapshots/s per player min=${fmt(Math.min(...rates))} avg=${fmt(rates.reduce((a, b) => a + b, 0) / rates.length)}`,
    `inputs=${sum('sent')} bombs=${sum('bombs')} tiles moved=${sum('tiles')}`,
    `ack ms p50=${fmt(percentile(acks, 0.5))} p95=${fmt(percentile(acks, 0.95))} max=${fmt(acks.at(-1))}`
  ];
  console.log(line.join(' | '));
  if (final) {
    for (const p of players) {
      if (p.stats.errors.length) console.log(`  ${p.name}: ${p.stats.errors.join(', ')}`);
    }
  }
}

// One step's numbers, measured from openWindow() until the step ends.
// complete is false when the step was cut short (setup timeout, Ctrl+C).
function closeStep(step, complete) {
  const now = performance.now();
  const window = measuring;
  measuring = null;
  const active = players.filter((p) => p.step <= step);
  const record = {
    step: step + 1,
    target: config.steps[step],
    complete,
    players: active.length,
    playing: active.filter((p) => p.state === 'playing' || p.restarting).length,
    failed: active.filter((p) => p.failed || p.stats.errors.length).length,
    setupSeconds: round(stepSetupMs[step] / 1000),
    windowSeconds: window ? round((now - window.startedAt) / 1000) : 0,
    inputs: window?.inputs ?? 0,
    bombs: window?.bombs ?? 0
  };
  const seconds = window ? (now - window.startedAt) / 1000 : 0;
  const rates = seconds > 0 ? active.filter((p) => p.state === 'playing' || p.restarting).map((p) => p.windowSnapshots / seconds) : [];
  record.snapshotsPerSecond = { min: round(rates.length ? Math.min(...rates) : NaN),
    avg: round(rates.reduce((a, b) => a + b, 0) / rates.length) };
  const acks = (window?.acks ?? []).sort((a, b) => a - b);
  record.ackMs = { count: acks.length, p50: round(percentile(acks, 0.5)), p95: round(percentile(acks, 0.95)),
    p99: round(percentile(acks, 0.99)), max: round(acks.at(-1)) };
  record.ackSamples = acks.map(round); // Kept so merge-results.js can combine percentiles across computers.
  stepRecords.push(record);
  const a = record.ackMs, s = record.snapshotsPerSecond;
  console.log(`Step ${record.step} (${record.target} total): ${record.playing}/${record.players} here playing, ${record.failed} failed | ` +
    `snapshots/s min=${fmt(s.min)} avg=${fmt(s.avg)} | ack ms p50=${fmt(a.p50)} p95=${fmt(a.p95)} p99=${fmt(a.p99)} max=${fmt(a.max)} (${a.count} acks)`);
}

function openWindow() {
  for (const p of players) p.windowSnapshots = 0;
  measuring = { startedAt: performance.now(), acks: [], inputs: 0, bombs: 0 };
}

// One invite group can span all 33 squads. Each player still takes a normal seat.
const plan = planSquads();
const players = [];
plan.forEach((squads, step) => {
  for (const squad of squads) for (const index of squad) players.push(new FakePlayer(index, step, onPlayerChange));
});
const stepRecords = [];
const stepSetupMs = [];
let t0, currentStep = -1, stepStartedAt = 0, stepReady = null, setupTimedOut = false, stopping = false;
let startedAtIso = null, interrupted = false;
let setupTimer, holdTimer, stepEnd = null, watchdog, reporter;

// A step's setup ends once each of its players is playing a match (past its start countdown) or has failed.
function onPlayerChange() {
  if (stopping || !stepReady) return;
  const mine = players.filter((p) => p.step === currentStep);
  if (mine.every((p) => p.playing || p.failed)) { const resolve = stepReady; stepReady = null; resolve(); }
}

// Waits until a performance.now() time, or until finish() ends the run.
async function waitUntil(time) {
  await new Promise((resolve) => { holdTimer = setTimeout(resolve, Math.max(0, time - performance.now())); stepEnd = resolve; });
  stepEnd = null;
}

async function runStep(step) {
  currentStep = step;
  stepStartedAt = t0 + step * config.stepHoldMs; // A fixed timetable, the same on every computer.
  const squads = plan[step];
  const target = config.steps[step];
  const here = squads.reduce((n, s) => n + s.length, 0);
  console.log(`Step ${step + 1}/${config.steps.length}: ${target} fake players in total, ${here} on this computer.`);
  const ready = new Promise((resolve) => { stepReady = resolve; });
  // The time limit for joining is the setup timeout, but never past the next step's start.
  const limit = step < config.steps.length - 1 ? Math.min(config.setupMs, config.stepHoldMs) : config.setupMs;
  const timedOut = new Promise((resolve) => { setupTimer = setTimeout(() => resolve('timeout'), limit); });
  if (here === 0) stepReady = null;
  else {
    (async () => {
      for (const squad of squads) {
        if (stopping) return;
        startGroup(squad.map((i) => players.find((p) => p.index === i))); // Groups start in parallel; ramp-ms spaces out every connection.
        await sleep(config.rampMs * squad.length);
      }
    })();
  }
  const outcome = here === 0 ? 'ready' : await Promise.race([ready, timedOut]);
  clearTimeout(setupTimer);
  stepSetupMs[step] = performance.now() - stepStartedAt;
  if (stopping) return false;
  if (outcome === 'timeout') {
    setupTimedOut = true;
    stepReady = null;
    console.log(`Step ${step + 1}: setup did not finish within ${limit / 1000}s.`);
    closeStep(step, false);
    return false;
  }
  const mine = players.filter((p) => p.step === step);
  if (here && mine.every((p) => p.failed)) { console.log(`Step ${step + 1}: every new fake player failed during setup.`); closeStep(step, false); return false; }
  console.log(`Step ${step + 1}: setup took ${(stepSetupMs[step] / 1000).toFixed(1)}s.`);
  // Several computers open the window together, once the setup time is over, and the last step ends
  // at the same time on all of them. So the players they report were all online at once.
  if (shared) await waitUntil(stepStartedAt + config.setupMs);
  if (stopping) return false;
  openWindow();
  const last = step === config.steps.length - 1;
  await waitUntil(last ? measuring.startedAt + config.durationMs : stepStartedAt + config.stepHoldMs);
  if (!measuring) return false; // finish() already closed this step.
  closeStep(step, true);
  return !stopping;
}

function writeResults(reached, failed) {
  if (!opts.out) return;
  const errors = Object.fromEntries(players.filter((p) => p.stats.errors.length).map((p) => [p.name, p.stats.errors]));
  const result = { version: 2, singleRoom, host: hostname(), machine: `${machine.index}/${machine.count}`, url: config.url,
    startAt: startAtMs === null ? null : new Date(startAtMs).toISOString(), startedAt: startedAtIso, squadSize: config.squadSize, steps: config.steps,
    stepHoldSeconds: config.stepHoldMs / 1000, durationSeconds: config.durationMs / 1000,
    setupTimeoutSeconds: config.setupMs / 1000, players: players.length, reached, failed, setupTimedOut, interrupted, stepResults: stepRecords, errors };
  if (singleRoom) result.lobbyPeakBytesPerSecond = lobbyPeakBytesPerSecond;
  writeFileSync(opts.out, `${JSON.stringify(result, null, 2)}\n`);
  console.log(`Saved results to ${opts.out}`);
}

async function finish() {
  if (stopping) return;
  stopping = true;
  clearInterval(reporter);
  clearInterval(watchdog);
  clearTimeout(setupTimer);
  clearTimeout(holdTimer);
  const now = performance.now();
  for (const p of players) p.checkSilence(now);
  if (measuring) closeStep(currentStep, false); // Stopped early (Ctrl+C): keep what the step measured.
  stepEnd?.();
  report(true);
  const reached = players.filter((p) => p.startedAt).length;
  const started = players.filter((p) => p.state !== 'waiting').length;
  // A player fails if it disconnected early or the server sent it an error.
  const failed = players.filter((p) => p.failed || p.stats.errors.length).length;
  for (const p of players) p.stop();
  await sleep(300);
  writeResults(reached, failed);
  if (singleRoom) console.log(`Lobby roster peak (rolling 1 s): ${(lobbyPeakBytesPerSecond * 8 / 1e6).toFixed(2)} Mbps`);
  console.log(`${reached}/${players.length} fake players reached a match; ${failed} disconnected or got an error.`);
  process.exit(!interrupted && !setupTimedOut && reached === players.length && started === players.length && failed === 0 ? 0 : 1);
}
process.once('SIGINT', () => {
  if (startedAtIso === null) { console.log('Stopped before the run started. Nothing was saved.'); process.exit(1); }
  if (!stopping) interrupted = true; // Ctrl+C after the last step ended changes nothing.
  finish();
});

const grouping = singleRoom ? 'one room' : `squads of ${config.squadSize}`;
console.log(`Fake players against ${config.url}: steps ${config.steps.join(' → ')} in total, computer ${machine.index}/${machine.count} ` +
  `runs ${players.length}, ${grouping}, ${config.stepHoldMs / 1000}s per step, ${config.durationMs / 1000}s for the last.`);
if (startAtMs !== null) {
  const delayMs = Math.max(0, startAtMs - Date.now());
  console.log(`Waiting ${(delayMs / 1000).toFixed(0)}s until ${opts['start-at']}.`);
  await sleep(delayMs);
}
startedAtIso = new Date().toISOString();
// Count from the agreed time, not from when this computer woke up.
t0 = performance.now() - (startAtMs === null ? 0 : Date.now() - startAtMs);
watchdog = setInterval(() => {
  const now = performance.now();
  for (const p of players) {
    p.checkSilence(now);
    if (p.state === 'playing' && !p.matchFinished && !p.restarting && p.match?.resumeToken && p.quietFor(now) >= SNAPSHOT_SYNC_INTERVAL_MS) {
      p.requestSync(p.lastTick, now);
    }
  }
}, 250);
reporter = config.reportMs ? setInterval(() => report(), config.reportMs) : null;
for (let step = 0; step < config.steps.length; step++) {
  if (!(await runStep(step))) break;
}
await finish();
