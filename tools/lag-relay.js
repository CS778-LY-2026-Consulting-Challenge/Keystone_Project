// Local WebSocket relay. Only server-to-client traffic is shaped.
const { createRequire } = require('node:module');
const { parseArgs } = require('node:util');
const { WebSocket, WebSocketServer } = createRequire(require.resolve('../server/package.json'))('ws');

const defaults = {
  listen: '127.0.0.1:3001', upstream: 'ws://127.0.0.1:3000/ws',
  delayMs: 0, jitterMs: 0, burstCount: 0, burstEveryMs: 0, holdMs: 0, holdEveryMs: 0, kbps: 0,
};

function isSnapshot(data, binary) {
  if (binary) return true;
  try {
    return JSON.parse(data)?.type === 'snapshot';
  } catch {
    return false;
  }
}

function closePeer(peer, code, reason) {
  if (peer.readyState === WebSocket.CONNECTING || code === 1006) peer.terminate();
  else if (code === 1005) peer.close();
  else peer.close(code, reason);
}

function downstream(client, options) {
  const { delayMs, jitterMs, burstCount, burstEveryMs, holdMs, holdEveryMs, kbps } = options;
  const start = performance.now();
  let nextBurst = start + burstEveryMs;
  const flushMs = Math.max(500, burstCount * 100);
  let burst;
  let flushTimer;
  let timer;
  let closing;
  const queue = [];
  // One kbit/s is 0.125 bytes/ms. Charge the whole frame before sending it.
  const bytesPerMs = kbps / 8;
  let credit = 0;
  let refilledAt = start;

  function releaseBurst() {
    clearTimeout(flushTimer);
    flushTimer = undefined;
    if (burst) burst.remaining = 0;
    burst = undefined;
  }

  function pump() {
    timer = undefined;
    while (queue.length && client.readyState === WebSocket.OPEN) {
      const frame = queue[0];
      if (frame.burst?.remaining) return;
      const now = performance.now();
      const due = Math.max(frame.due, frame.burst?.due ?? 0);
      let wait = due - now;
      if (holdMs && now >= start + holdEveryMs) {
        const phase = (now - start) % holdEveryMs;
        wait = Math.max(wait, holdMs - phase);
      }
      if (bytesPerMs) {
        // A one-frame bucket prevents idle time or a hold from buying a burst.
        const elapsed = Math.max(0, now - Math.max(refilledAt, due));
        credit = Math.min(frame.data.length, credit + elapsed * bytesPerMs);
        refilledAt = now;
        wait = Math.max(wait, (frame.data.length - credit) / bytesPerMs);
      }
      if (wait > 0) {
        timer = setTimeout(pump, Math.ceil(wait));
        return;
      }
      credit = 0;
      queue.shift();
      client.send(frame.data, { binary: frame.binary });
    }
    if (closing) closePeer(client, ...closing);
  }

  return {
    push(data, binary) {
      if (client.readyState !== WebSocket.OPEN) return;
      const now = performance.now();
      const due = now + Math.max(0, delayMs + (2 * Math.random() - 1) * jitterMs);
      const snapshot = burstCount && isSnapshot(data, binary);
      if (snapshot && !burst && now >= nextBurst) {
        burst = { remaining: burstCount, due };
        // Periodic snapshots can stop before the gate fills, especially at match end.
        flushTimer = setTimeout(() => {
          releaseBurst();
          if (!timer) pump();
        }, flushMs);
        nextBurst = now + burstEveryMs;
      }
      // Control frames between snapshots share the gate to preserve wire order.
      queue.push({ data, binary, due, burst });
      if (burst) {
        burst.due = Math.max(burst.due, due);
        if (snapshot && --burst.remaining === 0) releaseBurst();
      }
      if (!timer && !burst) pump();
    },
    finish(code, reason) {
      closing = [code, reason];
      releaseBurst();
      if (!timer) pump();
    },
    stop() {
      releaseBurst();
      clearTimeout(timer);
      queue.length = 0;
    },
  };
}

function createLagRelay(options = {}) {
  const config = { ...defaults, ...options };
  const address = /^(.+):(\d+)$/.exec(config.listen);
  if (!address || Number(address[2]) > 65535) throw Error('Expected --listen host:port');
  const upstream = new URL(config.upstream);
  if (!['ws:', 'wss:'].includes(upstream.protocol) || upstream.hash) throw Error('Invalid upstream WebSocket URL');
  for (const key of Object.keys(defaults)) {
    if (typeof defaults[key] !== 'number') continue;
    if (!Number.isSafeInteger(config[key]) || config[key] < 0) throw Error(`Invalid ${key}`);
  }
  if (!!config.burstCount !== !!config.burstEveryMs) throw Error('Set both burst options');
  if (!!config.holdMs !== !!config.holdEveryMs || (config.holdMs && config.holdMs >= config.holdEveryMs)) {
    throw Error('Set both hold options with hold-ms shorter than hold-every-ms');
  }

  const server = new WebSocketServer({ host: address[1].replace(/^\[|\]$/g, ''), port: Number(address[2]) });
  const connections = new Set();
  server.on('connection', (client, request) => {
    const target = new URL(upstream);
    const query = request.url.indexOf('?');
    if (query >= 0) target.search += (target.search ? '&' : '?') + request.url.slice(query + 1);
    const remote = new WebSocket(target, { perMessageDeflate: false });
    const output = downstream(client, config);
    const pair = { client, remote, output };
    connections.add(pair);
    const pending = [];
    client.on('message', (data, binary) => {
      if (remote.readyState === WebSocket.CONNECTING) pending.push({ data, binary });
      else if (remote.readyState === WebSocket.OPEN) remote.send(data, { binary });
    });
    remote.on('open', () => {
      for (const { data, binary } of pending) remote.send(data, { binary });
      pending.length = 0;
    });
    remote.on('message', output.push);
    remote.on('close', output.finish);
    remote.on('error', () => client.close(1011, 'Upstream unavailable'));
    client.on('error', () => remote.terminate());
    client.on('close', (code, reason) => {
      connections.delete(pair);
      output.stop();
      closePeer(remote, code, reason);
    });
  });
  const close = server.close.bind(server);
  server.close = callback => {
    close(callback);
    for (const { client, remote, output } of connections) {
      output.stop();
      client.terminate();
      remote.terminate();
    }
  };
  server.shutdown = () => new Promise(resolve => server.close(resolve));
  return server;
}

module.exports = { createLagRelay };

if (require.main === module) {
  const flags = Object.keys(defaults).map(key => key.replace(/[A-Z]/g, c => '-' + c.toLowerCase()));
  const { values } = parseArgs({ options: Object.fromEntries(flags.map(flag => [flag, { type: 'string' }])) });
  const options = {};
  for (const [flag, value] of Object.entries(values)) {
    const key = flag.replace(/-([a-z])/g, (_, c) => c.toUpperCase());
    options[key] = typeof defaults[key] === 'number' ? Number(value) : value;
  }
  const relay = createLagRelay(options);
  relay.on('listening', () => console.log(`Lag relay on ${options.listen ?? defaults.listen} -> ${options.upstream ?? defaults.upstream}`));
  process.once('SIGINT', () => relay.shutdown());
  process.once('SIGTERM', () => relay.shutdown());
}
