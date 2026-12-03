#!/usr/bin/env node
// Fake players for load testing (#123). Each one is a WebSocket client with no
// graphics that joins a room, readies up and plays like a person at a keyboard:
// it holds a direction for a while, sometimes stops, turns when blocked and now
// and then presses the bomb key. Message format: shared/protocol-v0.md.
//
// Usage: node loadtest/fake-players.js [--url ws://localhost:3000/ws] [--players 10]
//        [--duration 60] [--squad-size 3] [--ramp-ms 100] [--setup-timeout 60]
//        [--silence-timeout 10] [--report-every 5]
// Needs Node.js 22 or newer (built-in WebSocket); no npm install.

import { parseArgs } from 'node:util';
import snapshotReader from '../shared/snapshot-reader.js';

const DIRECTIONS = ['up', 'down', 'left', 'right'];
const HEARTBEAT_MS = 1000; // Same as client/match/input_handler.gd; the server drops a held key after 2 s.

const { values: opts } = parseArgs({ options: {
  url: { type: 'string', default: process.env.KEYSTONE_URL ?? 'ws://localhost:3000/ws' },
  players: { type: 'string', default: '10' },
  duration: { type: 'string', default: '60' },
  'squad-size': { type: 'string', default: '3' },
  'ramp-ms': { type: 'string', default: '100' },
  'setup-timeout': { type: 'string', default: '60' },
  'silence-timeout': { type: 'string', default: '10' },
  'report-every': { type: 'string', default: '5' },
  help: { type: 'boolean', short: 'h', default: false }
} });
if (opts.help) {
  console.log('node loadtest/fake-players.js [--url URL] [--players N] [--duration SECONDS] [--squad-size 1-3] [--ramp-ms MS] [--setup-timeout SECONDS] [--silence-timeout SECONDS] [--report-every SECONDS]');
  process.exit(0);
}
const int = (name, min, max) => {
  const n = Number(opts[name]);
  if (!Number.isInteger(n) || n < min || n > max) { console.error(`--${name} must be an integer from ${min} to ${max}`); process.exit(2); }
  return n;
};
const config = { url: opts.url, players: int('players', 1, 1000), durationMs: int('duration', 1, 86400) * 1000,
  squadSize: int('squad-size', 1, 3), rampMs: int('ramp-ms', 0, 60000), setupMs: int('setup-timeout', 1, 3600) * 1000,
  silenceMs: int('silence-timeout', 1, 3600) * 1000,
  reportMs: int('report-every', 0, 3600) * 1000 };
if (typeof WebSocket !== 'function') { console.error('Node.js 22 or newer is needed (global WebSocket).'); process.exit(2); }

const random = (min, max) => min + Math.random() * (max - min);
const pick = (list) => list[Math.floor(Math.random() * list.length)];
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

class FakePlayer {
  constructor(index, onChange) {
    this.index = index;
    this.onChange = onChange; // Called when the player reaches a match or fails.
    this.name = `fake-${String(index).padStart(3, '0')}`;
    this.state = 'connecting';
    this.seq = 0;
    this.move = 'none';
    this.timers = new Set();
    this.sentAt = new Map(); // seq -> send time, for input-to-ack latency
    this.stats = { sent: 0, bombs: 0, snapshots: 0, tiles: 0, acks: [], errors: [] };
    this.lastTick = -1;
    this.position = null;
  }

  connect({ inviteCode, isHost, groupSize, onJoined }) {
    this.isHost = isHost;
    this.groupSize = groupSize;
    this.onJoined = onJoined;
    const url = new URL(config.url);
    if (!url.searchParams.has('snapshot')) url.searchParams.set('snapshot', 'binary');
    this.ws = new WebSocket(url);
    this.ws.binaryType = 'arraybuffer';
    this.ws.addEventListener('open', () => {
      this.state = 'joining';
      this.send(inviteCode
        ? { type: 'join_room', requestId: 1, inviteCode, displayName: this.name }
        : { type: 'create_room', requestId: 1, displayName: this.name });
    });
    this.ws.addEventListener('message', ({ data }) => {
      if (typeof data === 'string') {
        this.receive(JSON.parse(data));
      } else if (this.match) {
        const snapshot = snapshotReader.decodeBinarySnapshot(data, this.match);
        if (snapshot) this.onSnapshot(snapshot);
        else this.giveUp('invalid binary snapshot');
      }
    });
    this.ws.addEventListener('error', () => this.fail('socket error'));
    this.ws.addEventListener('close', (event) => {
      this.clearTimers();
      if (this.stopping) return;
      // Any close before the run ends is a failure, in the lobby or in the match.
      this.giveUp(`closed ${event.code}${event.reason ? ` ${event.reason}` : ''}`);
    });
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
    this.state = 'closed';
    this.clearTimers();
    if (this.isHost && !this.playerId) this.onJoined?.(null); // Guests stop waiting for an invite code.
    this.onChange();
  }

  // Like the Godot client (MATCH_SILENCE_LIMIT_MSEC): an open socket with no fresh
  // snapshots for this long counts as a dead connection.
  checkSilence(now) {
    if (this.state !== 'playing' || now - this.lastSnapshotAt <= config.silenceMs) return;
    this.stopping = true; // Closing it here is part of the failure, not a second one.
    this.giveUp(`no snapshot for ${config.silenceMs / 1000} s`);
    if (this.ws.readyState <= WebSocket.OPEN) this.ws.close(1000);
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
        const members = message.squadMembers;
        // Like a host pressing Start once the whole group is in and ready.
        if (this.isHost && !this.startSent && members.length === this.groupSize && members.every((m) => m.ready)) {
          this.startSent = true;
          this.send({ type: 'start_match' });
        }
        break;
      }
      case 'match_start':
        this.state = 'playing';
        this.matchId = message.matchId;
        this.match = message;
        this.map = message.map;
        this.lastTick = -1;
        this.startedAt = performance.now();
        this.lastSnapshotAt = this.startedAt;
        this.sendInput(false); // Protocol: send the current held state on match_start.
        this.schedule(() => this.decide(), random(200, 800));
        this.onChange();
        break;
      case 'snapshot':
        this.onSnapshot(message);
        break;
      case 'error':
        // INVALID_ACTION can answer start_match if the lobby changed; the host retries on the next lobby_state.
        if (message.code === 'INVALID_ACTION' && this.state === 'lobby') { this.startSent = false; break; }
        this.fail(`${message.code}${message.fatal ? ' (fatal)' : ''}`);
        break;
      default: break; // Unknown server types are ignored (forward compatibility).
    }
  }

  onSnapshot(snapshot) {
    if (snapshot.matchId !== this.matchId || snapshot.tick <= this.lastTick) return;
    if (snapshot.mapBaseTick !== undefined && !snapshotReader.applySnapshotMap(this.map, snapshot, this.lastTick)) {
      this.send({ type: 'snapshot_sync', tick: -1 });
      return;
    }
    this.lastTick = snapshot.tick;
    this.stats.snapshots++;
    const now = performance.now();
    this.lastSnapshotAt = now;
    if (snapshot.mapBaseTick !== undefined && (this.lastAckAt === undefined || now - this.lastAckAt >= 150)) {
      this.lastAckAt = now;
      this.send({ type: 'snapshot_ack', tick: this.lastTick });
    }
    for (const [seq, at] of this.sentAt) {
      if (seq > snapshot.ackSeq) break;
      this.stats.acks.push(now - at);
      this.sentAt.delete(seq);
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
    return x >= 0 && y >= 0 && x < this.map.width && y < this.map.height && this.map.tiles[y * this.map.width + x] === '.';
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
    if (this.ws && this.ws.readyState <= WebSocket.OPEN) this.ws.close(1000);
  }
}

// Players are grouped like friends sharing an invite link: the first creates
// the room, the rest join with its code. Each room becomes its own 99-seat match.
async function startGroup(players) {
  const [host, ...guests] = players;
  const joined = new Promise((resolve) => host.connect({ isHost: true, groupSize: players.length, onJoined: resolve }));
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
    guest.connect({ inviteCode: message.inviteCode, isHost: false, groupSize: players.length });
  }
}

function percentile(sorted, p) {
  return sorted.length ? sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * p))] : NaN;
}

function report(players, final = false) {
  const counts = {};
  for (const p of players) counts[p.state] = (counts[p.state] ?? 0) + 1;
  const now = performance.now();
  const rates = players.filter((p) => p.startedAt).map((p) => p.stats.snapshots / ((now - p.startedAt) / 1000));
  const acks = players.flatMap((p) => p.stats.acks).sort((a, b) => a - b);
  const sum = (key) => players.reduce((total, p) => total + p.stats[key], 0);
  const fmt = (n) => Number.isFinite(n) ? n.toFixed(1) : '-';
  const line = [
    `${final ? 'final' : `t=${((now - t0) / 1000).toFixed(0)}s`}`,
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

const t0 = performance.now();
let playStartedAt = null, deadline = null, setupTimedOut = false, stopping = false;

// Setup (connect, lobby, match start) has its own timeout. The play duration
// starts once every player is in a match or has failed.
function onPlayerChange() {
  if (stopping || playStartedAt !== null || !players.every((p) => p.startedAt || p.failed)) return;
  clearTimeout(setupTimer);
  if (players.every((p) => p.failed)) { console.log('Every fake player failed during setup.'); finish(); return; }
  playStartedAt = performance.now();
  console.log(`Setup took ${((playStartedAt - t0) / 1000).toFixed(1)}s. Playing for ${config.durationMs / 1000}s.`);
  deadline = setTimeout(() => finish(), config.durationMs);
}

const players = Array.from({ length: config.players }, (_, i) => new FakePlayer(i + 1, onPlayerChange));
console.log(`Starting ${config.players} fake players against ${config.url} (squads of ${config.squadSize}, setup timeout ${config.setupMs / 1000}s)`);

const setupTimer = setTimeout(() => {
  setupTimedOut = true;
  console.log(`Setup did not finish within ${config.setupMs / 1000}s.`);
  finish();
}, config.setupMs);
const watchdog = setInterval(() => { const now = performance.now(); for (const p of players) p.checkSilence(now); }, 1000);
const reporter = config.reportMs ? setInterval(() => report(players), config.reportMs) : null;
async function finish() {
  if (stopping) return;
  stopping = true;
  clearInterval(reporter);
  clearInterval(watchdog);
  const now = performance.now();
  for (const p of players) p.checkSilence(now);
  clearTimeout(setupTimer);
  clearTimeout(deadline);
  report(players, true);
  const reached = players.filter((p) => p.startedAt).length;
  // A player fails if it disconnected early or the server sent it an error.
  const failed = players.filter((p) => p.failed || p.stats.errors.length).length;
  for (const p of players) p.stop();
  await sleep(300);
  console.log(`${reached}/${players.length} fake players reached a match; ${failed} disconnected or got an error.`);
  process.exit(!setupTimedOut && reached === players.length && failed === 0 ? 0 : 1);
}
process.once('SIGINT', () => finish());

for (let i = 0; i < players.length && !stopping; i += config.squadSize) {
  const group = players.slice(i, i + config.squadSize);
  startGroup(group); // Groups start in parallel; ramp-ms spaces out every connection.
  await sleep(config.rampMs * group.length);
}
