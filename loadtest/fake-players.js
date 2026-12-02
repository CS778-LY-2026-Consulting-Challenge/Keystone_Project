#!/usr/bin/env node
// Fake players for load testing (#123). Each one is a WebSocket client with no
// graphics that joins a room, readies up and plays like a person at a keyboard:
// it holds a direction for a while, sometimes stops, turns when blocked and now
// and then presses the bomb key. Message format: shared/protocol-v0.md.
//
// Usage: node loadtest/fake-players.js [--url ws://localhost:3000/ws] [--players 10]
//        [--duration 60] [--squad-size 3] [--ramp-ms 100] [--report-every 5]
// Needs Node.js 22 or newer (built-in WebSocket); no npm install.

import { parseArgs } from 'node:util';

const DIRECTIONS = ['up', 'down', 'left', 'right'];
const HEARTBEAT_MS = 1000; // Same as client/match/input_handler.gd; the server drops a held key after 2 s.

const { values: opts } = parseArgs({ options: {
  url: { type: 'string', default: process.env.KEYSTONE_URL ?? 'ws://localhost:3000/ws' },
  players: { type: 'string', default: '10' },
  duration: { type: 'string', default: '60' },
  'squad-size': { type: 'string', default: '3' },
  'ramp-ms': { type: 'string', default: '100' },
  'report-every': { type: 'string', default: '5' },
  help: { type: 'boolean', short: 'h', default: false }
} });
if (opts.help) {
  console.log('node loadtest/fake-players.js [--url URL] [--players N] [--duration SECONDS] [--squad-size 1-3] [--ramp-ms MS] [--report-every SECONDS]');
  process.exit(0);
}
const int = (name, min, max) => {
  const n = Number(opts[name]);
  if (!Number.isInteger(n) || n < min || n > max) { console.error(`--${name} must be an integer from ${min} to ${max}`); process.exit(2); }
  return n;
};
const config = { url: opts.url, players: int('players', 1, 1000), durationMs: int('duration', 1, 86400) * 1000,
  squadSize: int('squad-size', 1, 3), rampMs: int('ramp-ms', 0, 60000), reportMs: int('report-every', 0, 3600) * 1000 };
if (typeof WebSocket !== 'function') { console.error('Node.js 22 or newer is needed (global WebSocket).'); process.exit(2); }

const random = (min, max) => min + Math.random() * (max - min);
const pick = (list) => list[Math.floor(Math.random() * list.length)];
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

class FakePlayer {
  constructor(index) {
    this.index = index;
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

  // Resolves with the joined message, or rejects if the server refuses.
  connect({ inviteCode, isHost, groupSize, onJoined }) {
    this.isHost = isHost;
    this.groupSize = groupSize;
    this.onJoined = onJoined;
    this.ws = new WebSocket(config.url);
    this.ws.addEventListener('open', () => {
      this.state = 'joining';
      this.send(inviteCode
        ? { type: 'join_room', requestId: 1, inviteCode, displayName: this.name }
        : { type: 'create_room', requestId: 1, displayName: this.name });
    });
    this.ws.addEventListener('message', (event) => this.receive(JSON.parse(event.data)));
    this.ws.addEventListener('error', () => this.fail('socket error'));
    this.ws.addEventListener('close', (event) => {
      this.clearTimers();
      if (this.state !== 'done') this.fail(`closed ${event.code}${event.reason ? ` ${event.reason}` : ''}`);
      this.state = this.state === 'done' ? 'done' : 'closed';
    });
  }

  send(message) {
    if (this.ws?.readyState !== WebSocket.OPEN) return;
    this.ws.send(JSON.stringify({ v: 0, ...message }));
  }

  fail(reason) {
    if (this.stats.errors.at(-1) !== reason) this.stats.errors.push(reason);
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
        this.map = message.map;
        this.lastTick = -1;
        this.startedAt = performance.now();
        this.sendInput(false); // Protocol: send the current held state on match_start.
        this.schedule(() => this.decide(), random(200, 800));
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
    this.lastTick = snapshot.tick;
    this.stats.snapshots++;
    const now = performance.now();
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
    // A person walking into a wall turns after a moment.
    if (this.blockedSince && now - this.blockedSince > random(300, 600)) {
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
    if (!direction) return;
    const changed = direction !== this.move;
    this.move = direction;
    if (changed) this.sendInput(false);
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
    this.clearTimers();
    if (this.state === 'playing') this.sendInput(false); // Release keys before leaving.
    this.state = this.state === 'playing' ? 'done' : this.state;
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
  if (!message) { host.fail('no joined reply within 10 s'); return; }
  for (const guest of guests) {
    await sleep(config.rampMs);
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
const players = Array.from({ length: config.players }, (_, i) => new FakePlayer(i + 1));
console.log(`Starting ${config.players} fake players against ${config.url} for ${config.durationMs / 1000}s (squads of ${config.squadSize})`);

let stopping = false;
const reporter = config.reportMs ? setInterval(() => report(players), config.reportMs) : null;
async function finish(code) {
  if (stopping) return;
  stopping = true;
  clearInterval(reporter);
  clearTimeout(deadline);
  report(players, true);
  const reached = players.filter((p) => p.startedAt).length;
  for (const p of players) p.stop();
  await sleep(300);
  console.log(`${reached}/${players.length} fake players reached a match.`);
  process.exit(code ?? (reached === players.length ? 0 : 1));
}
const deadline = setTimeout(() => finish(), config.durationMs);
process.once('SIGINT', () => finish());

for (let i = 0; i < players.length && !stopping; i += config.squadSize) {
  const group = players.slice(i, i + config.squadSize);
  startGroup(group); // Groups start in parallel; ramp-ms spaces out every connection.
  await sleep(config.rampMs * group.length);
}
