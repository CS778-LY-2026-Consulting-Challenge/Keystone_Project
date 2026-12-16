import assert from 'node:assert/strict';
import { once } from 'node:events';
import test from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { WebSocket, WebSocketServer } from 'ws';
import { createLagRelay } from '../../tools/lag-relay.js';

async function connect(t, options = {}) {
  const server = new WebSocketServer({ host: '127.0.0.1', port: 0 });
  await once(server, 'listening');
  const relay = createLagRelay({
    listen: '127.0.0.1:0',
    upstream: `ws://127.0.0.1:${server.address().port}/ws`,
    ...options,
  });
  t.after(async () => {
    if (relay.address()) await relay.shutdown();
    for (const peer of server.clients) peer.terminate();
    await new Promise(resolve => server.close(resolve));
  });
  await once(relay, 'listening');
  const accepted = once(server, 'connection');
  const client = new WebSocket(`ws://127.0.0.1:${relay.address().port}/ws?binary=8&x=a%20b`);
  const frames = [];
  client.on('message', (data, binary) => frames.push({ data, binary, at: performance.now() }));
  await once(client, 'open');
  const [remote, request] = await accepted;
  async function receive(count) {
    while (frames.length < count) await once(client, 'message', { signal: AbortSignal.timeout(3000) });
    return frames;
  }
  return { client, remote, request, relay, frames, receive };
}

test('forwards negotiation, text and binary in both directions and server close', async t => {
  const { client, remote, request, receive } = await connect(t);
  assert.equal(request.url, '/ws?binary=8&x=a%20b');
  remote.on('message', (data, binary) => remote.send(data, { binary }));
  client.send('hello');
  client.send(Buffer.from([0, 255]));
  const frames = await receive(2);
  assert.deepEqual(frames.map(({ data, binary }) => [data, binary]), [
    [Buffer.from('hello'), false], [Buffer.from([0, 255]), true],
  ]);
  remote.close(4000, 'replaced');
  const [code, reason] = await once(client, 'close');
  assert.equal(code, 4000);
  assert.equal(reason.toString(), 'replaced');
});

test('delays downstream only and preserves client close', async t => {
  const { client, remote, receive } = await connect(t, { delayMs: 80 });
  const start = performance.now();
  remote.send('delayed');
  client.send('input');
  const [data] = await once(remote, 'message');
  assert.equal(data.toString(), 'input');
  const [frame] = await receive(1);
  assert.ok(frame.at - start >= 75);
  client.close(4001, 'left');
  const [code, reason] = await once(remote, 'close');
  assert.equal(code, 4001);
  assert.equal(reason.toString(), 'left');
});

test('jitter keeps wire order', async t => {
  const { remote, receive } = await connect(t, { delayMs: 25, jitterMs: 25 });
  const messages = Array.from({ length: 30 }, (_, i) => String(i));
  for (const message of messages) remote.send(message);
  assert.deepEqual((await receive(30)).map(frame => frame.data.toString()), messages);
});

test('holds six snapshots together, counting JSON and binary but not control messages', async t => {
  const { remote, frames, receive } = await connect(t, { burstCount: 6, burstEveryMs: 50 });
  await delay(60);
  for (let i = 1; i <= 5; i++) remote.send(Buffer.from([i]));
  remote.send('{"type":"combat_stats"}');
  await delay(50);
  assert.equal(frames.length, 0);
  remote.send('{"type":"snapshot"}');
  await receive(7);
  assert.deepEqual(frames.map(frame => frame.binary ? frame.data[0] : JSON.parse(frame.data).type),
    [1, 2, 3, 4, 5, 'combat_stats', 'snapshot']);
  assert.ok(frames[6].at - frames[0].at < 40);
});

test('a partial six-snapshot burst releases two snapshots and the following result after 600 ms', async t => {
  const { remote, receive } = await connect(t, { burstCount: 6, burstEveryMs: 50 });
  await delay(60);
  const start = performance.now();
  remote.send(Buffer.from([1]));
  remote.send(Buffer.from([2]));
  remote.send('{"type":"result"}');
  const frames = await receive(3);
  assert.deepEqual(frames.map(frame => frame.binary ? frame.data[0] : JSON.parse(frame.data).type), [1, 2, 'result']);
  assert.ok(frames[0].at - start >= 590);
  assert.ok(frames[2].at - start < 1000);
});

test('periodic hold pauses all downstream traffic', async t => {
  const { remote, receive } = await connect(t, { holdMs: 140, holdEveryMs: 200 });
  const start = performance.now();
  await delay(210);
  remote.send('control');
  remote.send(Buffer.from([1]));
  const frames = await receive(2);
  assert.ok(frames[0].at - start >= 310);
  assert.deepEqual(frames.map(frame => frame.binary), [false, true]);
});

test('paces bytes in kilobits per second', async t => {
  const { remote, receive } = await connect(t, { kbps: 80 });
  const start = performance.now();
  remote.send(Buffer.alloc(1000));
  remote.send('x'.repeat(1500));
  const frames = await receive(2);
  assert.ok(frames[0].at - start >= 95);
  assert.ok(frames[1].at - frames[0].at >= 120);
  assert.ok(frames[1].at - start >= 245);
});

test('shutdown cancels pending timers and closes both sockets', async t => {
  const { client, remote, relay } = await connect(t, { delayMs: 60000, burstCount: 600, burstEveryMs: 1 });
  remote.send('pending');
  await delay(10);
  remote.send(Buffer.from([1]));
  await delay(10);
  await Promise.all([once(client, 'close'), once(remote, 'close'), relay.shutdown()]);
  assert.equal(relay.address(), null);
});
