import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { spawn } from 'node:child_process';
import { mkdtemp, rm, rmdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { WebSocket, WebSocketServer } from 'ws';
import { createGameServer } from '../src/server.js';
import { fixture, joinPair, startPair } from '../test-support/websocket.js';

const playerIn = (snapshot, playerId) => snapshot.players.find(p => p.playerId === playerId);

function openStep(client, playerId) {
  const { map } = client.messages.find(m => m.type === 'match_start');
  const { x, y } = playerIn(client.messages.find(m => m.type === 'snapshot' && m.tick === 0), playerId);
  for (const [move, dx, dy] of [['right', 1, 0], ['left', -1, 0], ['down', 0, 1], ['up', 0, -1]]) {
    if (map.tiles[(y + dy) * map.width + x + dx] === '.') {
      return {
        move,
        moved(snapshot) {
          const player = playerIn(snapshot, playerId);
          return player.x !== x || player.y !== y;
        }
      };
    }
  }
  assert.fail('Player spawned without a walkable neighbor');
}

test('metrics count connected WebSockets and sample CPU, tick time and closed HTTP traffic', async t => {
  t.mock.timers.enable({ apis: ['setInterval'] });
  const { server, connect, address } = await fixture(t, { autoTick: false });
  const { metrics } = server;
  assert.equal(metrics.connections, 0);
  assert.equal(metrics.reconnects, 0);
  assert.ok(Number.isSafeInteger(metrics.memoryRssBytes) && metrics.memoryRssBytes > 0);
  assert.ok(Number.isSafeInteger(metrics.memoryHeapUsedBytes) && metrics.memoryHeapUsedBytes > 0);

  const serverSockets = [];
  server.http.on('connection', socket => serverSockets.push(socket));
  const clients = [await connect(), await connect()];
  assert.equal(metrics.connections, 2);
  for (const [index, { socket }] of clients.entries()) {
    const closed = Promise.all([once(socket, 'close'), once(serverSockets[index], 'close')]);
    socket.close();
    await closed;
  }
  assert.equal(metrics.connections, 0);

  // Sample the WebSocket traffic first so the next sample measures only HTTP.
  t.mock.timers.tick(1000);
  const responseClosed = once(server.http, 'connection').then(([socket]) => once(socket, 'close'));
  const response = await fetch(`http://127.0.0.1:${address.port}/health`, {
    headers: { Connection: 'close' }
  });
  assert.deepEqual(await response.json(), { status: 'ok' });
  await responseClosed;

  server.tick();
  t.mock.timers.tick(1000);
  assert.ok(Number.isFinite(metrics.tickDurationMs) && metrics.tickDurationMs > 0);
  assert.ok(Number.isFinite(metrics.cpuPercent) && metrics.cpuPercent > 0);
  assert.ok(Number.isFinite(metrics.outgoingBytesPerSecond) && metrics.outgoingBytesPerSecond > 0);

  t.mock.timers.tick(1000);
  assert.equal(metrics.outgoingBytesPerSecond, 0);
});

test('metrics exclude queued TCP writes even when the socket is destroyed before they drain', async t => {
  t.mock.timers.enable({ apis: ['setInterval'] });
  const { server, connect } = await fixture(t);
  const accepted = once(server.http, 'connection');
  const client = await connect();
  const [socket] = await accepted;
  t.mock.timers.tick(1000);

  // Keep a write in Node's buffer without depending on the OS socket buffer size.
  socket.cork();
  const pending = Buffer.alloc(4096);
  socket.write(pending);
  assert.equal(socket.writableLength, pending.length);
  t.mock.timers.tick(1000);
  const queuedThroughput = server.metrics.outgoingBytesPerSecond;

  const closed = Promise.all([once(socket, 'close'), once(client.socket, 'close')]);
  socket.destroy();
  await closed;
  t.mock.timers.tick(1000);

  assert.equal(queuedThroughput, 0, 'pending writes must not count as throughput');
  assert.equal(server.metrics.outgoingBytesPerSecond, 0, 'discarded writes must not make throughput negative');
});

test('metrics sample memory use at startup and on each interval', async t => {
  let memory = { rss: 40_000_000, heapUsed: 15_000_000 };
  t.mock.method(process, 'memoryUsage', () => memory);
  t.mock.timers.enable({ apis: ['setInterval'] });
  const { server } = await fixture(t);
  assert.equal(server.metrics.memoryRssBytes, 40_000_000);
  assert.equal(server.metrics.memoryHeapUsedBytes, 15_000_000);

  memory = { rss: 52_000_000, heapUsed: 21_000_000 };
  t.mock.timers.tick(1000);
  assert.equal(server.metrics.memoryRssBytes, 52_000_000);
  assert.equal(server.metrics.memoryHeapUsedBytes, 21_000_000);
});

test('metrics count only successful match reconnects', async t => {
  const { server, address } = await fixture(t);
  assert.equal(server.metrics.reconnects, 0);

  const openClient = async (query = '?snapshot=binary') => {
    const socket = new WebSocket(`ws://127.0.0.1:${address.port}/ws${query}`);
    const messages = [];
    socket.on('message', (data, binary) => {
      if (!binary) messages.push(JSON.parse(data));
    });
    await once(socket, 'open');
    t.after(() => socket.terminate());
    return {
      socket,
      send(message) { socket.send(JSON.stringify({ v: 0, ...message })); },
      async wait(predicate) {
        for (let i = 0; i < 200; i++) {
          const found = messages.find(predicate);
          if (found) return found;
          await new Promise(resolve => setTimeout(resolve, 10));
        }
        throw new Error('Timed out waiting for message');
      }
    };
  };

  const host = await openClient();
  host.send({ type: 'create_room', requestId: 1, displayName: 'Host' });
  await host.wait(m => m.type === 'joined');
  host.send({ type: 'client_ready', ready: true });
  await host.wait(m => m.type === 'lobby_state' && m.squadMembers[0].ready);
  host.send({ type: 'start_match' });
  const { resumeToken } = await host.wait(m => m.type === 'match_start');
  assert.equal(server.metrics.reconnects, 0);

  // Unknown token and non-binary clients must not increment the reconnect counter.
  const badToken = await openClient();
  badToken.send({ type: 'resume_match', token: '00000000-0000-4000-8000-000000000000' });
  assert.equal((await badToken.wait(m => m.type === 'error')).code, 'MATCH_RESUME_EXPIRED');
  const plainClient = await openClient('');
  plainClient.send({ type: 'resume_match', token: resumeToken });
  assert.equal((await plainClient.wait(m => m.type === 'error')).code, 'INVALID_ACTION');
  assert.equal(server.metrics.reconnects, 0);

  // Resume after disconnect counts as one reconnect.
  const hostClosed = once(host.socket, 'close');
  host.socket.terminate();
  await hostClosed;
  const resumed = await openClient();
  resumed.send({ type: 'resume_match', token: resumeToken });
  await resumed.wait(m => m.type === 'match_start');
  assert.equal(server.metrics.reconnects, 1);

  // Replacing a still-open socket with resume_match also counts.
  const replaced = once(resumed.socket, 'close');
  const secondResume = await openClient();
  secondResume.send({ type: 'resume_match', token: resumeToken });
  await secondResume.wait(m => m.type === 'match_start');
  assert.equal((await replaced)[0], 4000);
  assert.equal(server.metrics.reconnects, 2);
});

test('two actual WebSockets join, ready, receive 20 Hz state and move together',async t=>{
  const {connect,address}=await fixture(t);const a=await connect(),b=await connect();
  assert.equal((await fetch(`http://127.0.0.1:${address.port}/health`)).status,200);
  a.send({type:'create_room',requestId:1,displayName:'A'});const joined=await a.wait(m=>m.type==='joined');
  b.send({type:'join_room',requestId:1,inviteCode:joined.inviteCode.toLowerCase(),displayName:'B'});await b.wait(m=>m.type==='joined');
  await startPair(a, b);
  const step = openStep(a, joined.playerId);
  for(let seq=1;seq<=120;seq++)a.send({type:'input',seq,move:step.move,placeBomb:false});
  const moved=await a.wait(m=>m.type==='snapshot'&&m.ackSeq===120);
  const other=await b.wait(m=>m.type==='snapshot'&&m.tick===moved.tick);
  assert.deepEqual(moved.players,other.players);assert.ok(step.moved(moved));
  await a.wait(m=>m.type==='snapshot'&&m.tick>=20);
  assert.equal(a.messages.find(m=>m.type==='snapshot'&&m.tick===20).elapsedMs,1000);
  const c=await connect();c.send({type:'join_room',requestId:1,inviteCode:joined.inviteCode,displayName:'C'});
  assert.equal((await c.wait(m=>m.type==='error')).code,'MATCH_ALREADY_STARTED');
});
test('four WebSockets fill a room as two squads and start one 99-seat match', async t => {
  const { server, connect } = await fixture(t, { roomCapacity: 4 });
  assert.equal(server.game.settings.countdownMs, 150);
  const [a, b, c, d, extra] = await Promise.all([connect(), connect(), connect(), connect(), connect()]);
  a.send({ type: 'create_room', requestId: 1, displayName: 'A' });
  const joined = await a.wait(m => m.type === 'joined');
  const inviteCode = new URL(joined.inviteUrl).searchParams.get('invite');
  assert.equal(inviteCode, joined.inviteCode);
  for (const [client, displayName] of [[b, 'B'], [c, 'C']]) {
    client.send({ type: 'join_room', requestId: 1, inviteCode, displayName });
    const friend = await client.wait(m => m.type === 'joined');
    assert.equal(friend.squadId, joined.squadId);
    assert.equal(friend.roomId, joined.roomId);
  }
  d.send({ type: 'join_room', requestId: 1, inviteCode, displayName: 'D' });
  const fourth = await d.wait(m => m.type === 'joined');
  assert.equal(fourth.roomId, joined.roomId);
  assert.notEqual(fourth.squadId, joined.squadId);
  extra.send({ type: 'join_room', requestId: 4, inviteCode, displayName: 'E' });
  assert.equal((await extra.wait(m => m.requestId === 4)).code, 'ROOM_FULL');

  for (const client of [a, b, c, d]) client.send({ type: 'client_ready', ready: true });
  for (const client of [a, b, c, d]) {
    await client.wait(m => m.type === 'snapshot' && m.tick === 0);
    // The broadcast computes remaining time after starting the timer, so the first
    // value can already be below 150 ms; floating-point ceil can also add 1 ms.
    const countdown = client.messages.find(m => m.type === 'lobby_state' && m.countdownMs > 0 && m.countdownMs <= 151);
    assert.ok(countdown, 'a countdown was broadcast before the initial snapshot');
    assert.equal(countdown.seatCount, 4);
    assert.deepEqual(countdown.squads.map(squad => squad.members.length), [3, 1]);
    const start = client.messages.find(m => m.type === 'match_start');
    assert.equal(start.roster.length, 99);
    assert.equal(start.matchId, a.messages.find(m => m.type === 'match_start').matchId);
    assert.equal(start.roster.filter(p => p.squadId === fourth.squadId).length, 3);
  }
  extra.send({ type: 'join_room', requestId: 5, inviteCode, displayName: 'E' });
  assert.equal((await extra.wait(m => m.requestId === 5)).code, 'MATCH_ALREADY_STARTED');
});

test('the default room seats 99 people in 33 full squads, refuses the 100th and counts down into one 99-player match', async t => {
  const { connect } = await fixture(t);
  const members = await Promise.all(Array.from({ length: 99 }, () => connect()));
  const extra = await connect();
  members[0].send({ type: 'create_room', requestId: 1, displayName: 'P1' });
  const joined = [await members[0].wait(m => m.type === 'joined')];
  for (const [index, client] of members.slice(1).entries()) {
    client.send({ type: 'join_room', requestId: 1, inviteCode: joined[0].inviteCode, displayName: `P${index + 2}` });
    joined.push(await client.wait(m => m.type === 'joined'));
  }
  const squadIds = [...new Set(joined.map(m => m.squadId))];
  assert.equal(squadIds.length, 33);
  assert.deepEqual(joined.map(m => m.squadId), squadIds.flatMap(squadId => [squadId, squadId, squadId]));
  extra.send({ type: 'join_room', requestId: 2, inviteCode: joined[0].inviteCode, displayName: 'P100' });
  const refused = await extra.wait(m => m.requestId === 2);
  assert.equal(refused.code, 'ROOM_FULL');
  assert.equal(refused.fatal, false);

  // Nobody sends start_match: a full room of ready players starts by itself after the countdown.
  for (const client of members) client.send({ type: 'client_ready', ready: true });
  const starts = await Promise.all(members.map(client => client.wait(m => m.type === 'match_start')));
  for (const client of members) {
    const countdown = client.messages.find(m => m.type === 'lobby_state' && m.countdownMs > 0);
    assert.equal(countdown.seatCount, 99);
    assert.equal(countdown.maxSeats, 99);
    assert.deepEqual(countdown.squads.map(squad => squad.squadId), squadIds);
    assert.ok(countdown.squads.every(squad => squad.members.length === 3 && squad.members.every(member => member.ready)));
  }
  assert.equal(new Set(starts.map(start => start.matchId)).size, 1);
  const { roster } = starts[0];
  assert.equal(roster.length, 99);
  const humanIds = new Set(joined.map(m => m.playerId));
  assert.deepEqual(new Set(roster.map(player => player.playerId)), humanIds);
  for (const squadId of squadIds) {
    assert.deepEqual(roster.filter(player => player.squadId === squadId).map(player => humanIds.has(player.playerId)), [true, true, true]);
  }
  const squadSizes = new Map();
  for (const { squadId } of roster) squadSizes.set(squadId, (squadSizes.get(squadId) ?? 0) + 1);
  assert.equal(squadSizes.size, 33);
  assert.ok([...squadSizes.values()].every(size => size === 3));
});

test('invalid message retries; incompatible version sends fatal error then closes',async t=>{
  const {connect}=await fixture(t);const a=await connect();
  a.send({type:'join_room',requestId:1,displayName:123,inviteCode:'ABC123'});
  assert.equal((await a.wait(m=>m.type==='error')).code,'INVALID_MESSAGE');
  const closed=once(a.socket,'close');a.send({v:1,type:'new_type'});
  assert.equal((await a.wait(m=>m.code==='UNSUPPORTED_VERSION')).fatal,true);assert.equal((await closed)[0],1008);
});
test('admission deadline closes with 1008',async t=>{
  const {connect}=await fixture(t,{admissionMs:100});const a=await connect();
  assert.equal((await once(a.socket,'close'))[0],1008);
});
test('rate limiting closes an admitted client with 1008',async t=>{
  const {connect}=await fixture(t,{burst:4,rate:0});const b=await connect();
  b.send({type:'create_room',requestId:1,displayName:'B'});
  await b.wait(m=>m.type==='joined'); // admission timer has been cleared
  const closed=once(b.socket,'close',{signal:AbortSignal.timeout(3000)});
  for(let i=0;i<5;i++)b.send({type:'input',seq:i+1,move:'none',placeBomb:false});
  assert.equal((await closed)[0],1008);
});
test('oversized messages close with 1009; missing pong removes lobby seat',async t=>{
  const {connect}=await fixture(t,{maxPayload:1024,pingMs:500});const a=await connect();
  const oversized=once(a.socket,'close');a.socket.send('x'.repeat(1025));assert.equal((await oversized)[0],1009);
  const b=await connect({autoPong:false});
  let respond=true;
  b.socket.on('ping',data=>{if(respond)b.socket.pong(data);});
  b.send({type:'create_room',requestId:1,displayName:'B'});const joined=await b.wait(m=>m.type==='joined');
  const c=await connect();c.send({type:'join_room',requestId:1,inviteCode:joined.inviteCode,displayName:'C'});
  await c.wait(m=>m.type==='lobby_state'&&m.seatCount===2);
  respond=false;
  await c.wait(m=>m.type==='lobby_state'&&m.seatCount===1);
});

test('non-fatal errors retry on the same connection; a connection cannot occupy two rooms', async t => {
  const { connect } = await fixture(t);
  const a = await connect();
  a.send({ type: 'join_room', requestId: 1, inviteCode: '!!!!!!', displayName: 'A' });
  const missing = await a.wait(m => m.requestId === 1 && m.type === 'error');
  assert.equal(missing.code, 'ROOM_NOT_FOUND'); assert.equal(missing.fatal, false);
  a.send({ type: 'create_room', requestId: 2, displayName: ' A ' });
  const joined = await a.wait(m => m.type === 'joined');
  assert.equal(joined.requestId, 2);
  assert.equal((await a.wait(m => m.type === 'lobby_state')).squadMembers[0].displayName, 'A');
  a.send({ type: 'create_room', requestId: 3, displayName: 'A' });
  assert.equal((await a.wait(m => m.requestId === 3 && m.type === 'error')).code, 'INVALID_ACTION');
  assert.equal(a.socket.readyState, WebSocket.OPEN);
});

test('binary application data is non-fatal, invalid UTF-8 closes with 1007', async t => {
  const { connect } = await fixture(t);
  const a = await connect();
  a.socket.send(Buffer.from('{}'));
  const invalid = await a.wait(m => m.type === 'error');
  assert.equal(invalid.code, 'INVALID_MESSAGE'); assert.equal(invalid.fatal, false);
  a.send({ type: 'create_room', requestId: 1, displayName: 'A' });
  await a.wait(m => m.type === 'joined');
  const closed = once(a.socket, 'close');
  a.socket.send(Buffer.from([0xc3, 0x28]), { binary: false });
  assert.equal((await closed)[0], 1007);
});

test('both clients move; valid pre-match input is ignored and post-start phase errors are non-fatal', async t => {
  const { connect } = await fixture(t);
  const a = await connect(), b = await connect();
  a.send({ type: 'client_ready', ready: true });
  assert.equal((await a.wait(m => m.code === 'INVALID_ACTION')).fatal, false);
  a.send({ type: 'input', seq: 900, move: 'right', placeBomb: false });
  a.send({ type: 'create_room', requestId: 1, displayName: 'A' });
  const joined = await a.wait(m => m.type === 'joined');
  b.send({ type: 'join_room', requestId: 1, displayName: 'B', inviteCode: joined.inviteCode });
  const joinedB = await b.wait(m => m.type === 'joined');
  await startPair(a, b);
  const spawn = a.messages.find(m => m.type === 'snapshot' && m.tick === 0);
  assert.equal(spawn.ackSeq, 0);
  const first = openStep(a, joined.playerId), second = openStep(b, joinedB.playerId);
  a.send({ type: 'input', seq: 901, move: first.move, placeBomb: false, x: -123 });
  b.send({ type: 'input', seq: 1, move: second.move, placeBomb: false });
  const state = await a.wait(m => m.type === 'snapshot' && m.ackSeq === 901 &&
    first.moved(m) && second.moved(m));
  const other = await b.wait(m => m.type === 'snapshot' && m.tick === state.tick);
  assert.deepEqual(state.players, other.players); assert.equal(other.ackSeq, 1);
  const errors = b.messages.filter(m => m.type === 'error').length;
  b.send({ type: 'client_ready', ready: false });
  await b.wait(m => m.type === 'error' && m.code === 'INVALID_ACTION');
  assert.equal(b.messages.filter(m => m.type === 'error').length, errors + 1);
  assert.equal(b.socket.readyState, WebSocket.OPEN);
});

test('lobby close lets the host start the remaining ready players in protocol order', async t => {
  const { connect } = await fixture(t);
  const a = await connect(), b = await connect(), c = await connect();
  a.send({ type: 'create_room', requestId: 1, displayName: 'A' });
  const joined = await a.wait(m => m.type === 'joined');
  for (const [client, name] of [[b, 'B'], [c, 'C']]) {
    client.send({ type: 'join_room', requestId: 1, displayName: name, inviteCode: joined.inviteCode });
    await client.wait(m => m.type === 'joined');
  }
  a.send({ type: 'client_ready', ready: true }); b.send({ type: 'client_ready', ready: true });
  await a.wait(m => m.type === 'lobby_state' && m.squadMembers.filter(p => p.ready).length === 2);
  c.socket.close();
  await a.wait(m => m.type === 'lobby_state' && m.seatCount === 2 && m.squadMembers.every(p => p.ready));
  a.send({ type: 'start_match' });
  for (const client of [a, b]) {
    await client.wait(m => m.type === 'snapshot' && m.tick === 0);
    const index = client.messages.findIndex(m => m.type === 'match_start');
    assert.equal(client.messages[index - 1].type, 'lobby_state');
    assert.ok(!client.messages.slice(index).some(m => m.type === 'lobby_state'));
    assert.equal(client.messages[index + 1].type, 'snapshot');
    assert.equal(client.messages[index + 1].players.length, 99);
  }
});


// Capture the real server-side sockets without adding a test hook to production.
// The queue size alone is injected: TCP on loopback otherwise drains too quickly
// for a deterministic backpressure test. Transport sends/closes remain real.
function captureServerPeers(t) {
  const peers = [];
  const emit = WebSocketServer.prototype.emit;
  t.mock.method(WebSocketServer.prototype, 'emit', function (event, ...args) {
    if (event === 'connection') peers.push(args[0]);
    return emit.call(this, event, ...args);
  });
  return peers;
}

test('backpressure closes with 4002 and its deferred lobby update is not overwritten', async t => {
  const peers = captureServerPeers(t);
  const { server, connect } = await fixture(t, { maxBuffered: 1024 });
  const { a, b, joined } = await joinPair(connect);
  const room = server.game.rooms.get(joined.inviteCode);
  let queued = 1024;
  Object.defineProperty(peers[0], 'bufferedAmount', { get: () => queued });
  // At the boundary it remains open. An error provides a deterministic round trip.
  a.send({ type: 'create_room', requestId: 2, displayName: 'A' });
  await a.wait(m => m.code === 'INVALID_ACTION');
  assert.equal(a.socket.readyState, WebSocket.OPEN);
  const start = b.messages.length, closed = once(a.socket, 'close');
  queued++;
  // Broadcasting to A hits the limit while B is still awaiting this same broadcast.
  b.send({ type: 'client_ready', ready: true });
  assert.equal((await closed)[0], 4002);
  await b.wait(m => m.type === 'lobby_state' && m.seatCount === 1);
  b.send({ type: 'create_room', requestId: 2, displayName: 'B' });
  await b.wait(m => m.code === 'INVALID_ACTION');
  assert.deepEqual(b.messages.slice(start).filter(m => m.type === 'lobby_state').map(m => m.seatCount), [2, 1]);
  assert.equal(room.members.size, 1); assert.equal(b.socket.readyState, WebSocket.OPEN);
  assert.equal(b.messages.filter(m => m.type === 'lobby_state').at(-1).squadMembers[0].displayName, 'B');
});

test('backpressure in a match clears pending input and stops the player', async t => {
  const peers = captureServerPeers(t);
  const { server, connect } = await fixture(t, { maxBuffered: 1024 });
  const { a, b, joined } = await joinPair(connect); await startPair(a, b);
  const room = server.game.rooms.get(joined.inviteCode);
  const player = [...room.members][0];
  const step = openStep(a, joined.playerId);
  a.send({ type: 'input', seq: 1, move: step.move, placeBomb: false });
  await a.wait(m => m.type === 'snapshot' && step.moved(m));
  const closed = once(a.socket, 'close');
  Object.defineProperty(peers[0], 'bufferedAmount', { get: () => 1025 });
  // Queue another input then trigger an immediate reply/close before the next tick.
  a.send({ type: 'input', seq: 2, move: 'right', placeBomb: false });
  a.send({ type: 'client_ready', ready: false });
  assert.equal((await closed)[0], 4002);
  assert.equal(player.pending, null); assert.equal(player.move, 'none'); assert.equal(player.connected, false);
  const position = { x: player.player.x, y: player.player.y }, tick = room.tick;
  const later = await b.wait(m => m.type === 'snapshot' && m.tick >= tick + 6);
  const { x, y } = playerIn(later, joined.playerId);
  assert.deepEqual({ x, y }, position);
  assert.equal(b.socket.readyState, WebSocket.OPEN);
});

test('missing pong during a match stops the player while the peer keeps receiving state', async t => {
  const { server, connect } = await fixture(t, { pingMs: 200 });
  const a = await connect({ autoPong: false }), b = await connect();
  let respond = true;
  a.socket.on('ping', data => { if (respond) a.socket.pong(data); });
  a.send({ type: 'create_room', requestId: 1, displayName: 'A' });
  const joined = await a.wait(m => m.type === 'joined');
  b.send({ type: 'join_room', requestId: 1, displayName: 'B', inviteCode: joined.inviteCode });
  await b.wait(m => m.type === 'joined'); await startPair(a, b);
  const room = server.game.rooms.get(joined.inviteCode), player = [...room.members][0];
  const step = openStep(a, joined.playerId);
  a.send({ type: 'input', seq: 1, move: step.move, placeBomb: false });
  await a.wait(m => m.type === 'snapshot' && step.moved(m));
  const closed = once(a.socket, 'close'); respond = false;
  assert.equal((await closed)[0], 1006, 'missing pong terminates the unresponsive transport');
  assert.equal(player.move, 'none'); assert.equal(player.pending, null); assert.equal(player.connected, false);
  const position = { x: player.player.x, y: player.player.y }, tick = room.tick;
  const later = await b.wait(m => m.type === 'snapshot' && m.tick >= tick + 6);
  const { x, y } = playerIn(later, joined.playerId);
  assert.deepEqual({ x, y }, position);
  assert.equal(later.players.length, 99); assert.equal(b.socket.readyState, WebSocket.OPEN);
});

test('backpressure removes a ready lobby member before another synchronous message', async t => {
  const peers = captureServerPeers(t);
  const { server, connect } = await fixture(t, { maxBuffered: 1024 });
  const { a, b, joined } = await joinPair(connect);
  const c = await connect();
  c.send({ type: 'join_room', requestId: 1, displayName: 'C', inviteCode: joined.inviteCode });
  await c.wait(m => m.type === 'joined');
  b.send({ type: 'client_ready', ready: true });
  c.send({ type: 'client_ready', ready: true });
  await a.wait(m => m.type === 'lobby_state' && m.squadMembers.filter(p => p.ready).length === 2);
  const room = server.game.rooms.get(joined.inviteCode), leaving = [...room.members][1];
  Object.defineProperty(peers[1], 'bufferedAmount', { get: () => 1025 });
  const closed = once(b.socket, 'close');
  // Dispatch before yielding to microtasks, as ws does for coalesced frames.
  // A lobby broadcast hits B's buffer; A's next frame must not include B.
  room.lobbyDirty = true;
  server.game.tick();
  peers[0].emit('message', Buffer.from(JSON.stringify({ v: 0, type: 'client_ready', ready: true })), false);
  peers[0].emit('message', Buffer.from(JSON.stringify({ v: 0, type: 'start_match' })), false);
  assert.equal(leaving.connected, false);
  assert.equal(room.members.size, 2);
  assert.equal((await closed)[0], 4002);
  for (const client of [a, c]) {
    const start = await client.wait(m => m.type === 'match_start');
    assert.equal(start.roster.length, 99);
    assert.ok(!start.roster.some(p => p.playerId === leaving.player.playerId));
    assert.equal(start.roster.find(p => p.playerId === joined.playerId).displayName, 'A');
    const snapshot = await client.wait(m => m.type === 'snapshot' && m.tick === 0);
    assert.equal(snapshot.players.length, 99);
  }
});

test('occupied port rejects listen and runtime server errors are reported without dropping rooms', async t => {
  const errors = [];
  const { address, server, connect } = await fixture(t, { onError: error => errors.push(error) });
  const otherErrors = [];
  const other = createGameServer({ onError: error => otherErrors.push(error) });
  t.after(() => other.close());
  await assert.rejects(other.listen(address.port), { code: 'EADDRINUSE' });
  assert.equal(otherErrors.length, 1);
  const { a, b } = await joinPair(connect); await startPair(a, b);
  const before = a.messages.at(-1).tick;
  const error = Object.assign(new Error('simulated accept failure'), { code: 'EMFILE' });
  server.http.emit('error', error);
  assert.deepEqual(errors, [error]);
  await a.wait(m => m.type === 'snapshot' && m.tick > before);
  assert.equal(a.socket.readyState, WebSocket.OPEN);
  assert.equal(b.socket.readyState, WebSocket.OPEN);
});


test('empty HOST binds the entry point to loopback', async t => {
  const probe = createGameServer();
  const { port } = await probe.listen(0);
  await probe.close();
  const directory = await mkdtemp(join(tmpdir(), 'keystone-loopback-test-'));
  const eventLogPath = join(directory, 'events.jsonl');
  const child = spawn(process.execPath, ['src/index.js'], {
    cwd: new URL('..', import.meta.url),
    env: { ...process.env, HOST: '', PORT: String(port), MOVEMENT_SPEED: '5',
      EVENT_LOG_PATH: eventLogPath, GHOST_CONFIG_PATH: join(directory, 'ghost-config.json') },
    stdio: ['ignore', 'pipe', 'pipe']
  });
  t.after(async () => {
    if (child.exitCode === null && child.signalCode === null) {
      const exited = once(child, 'exit'); child.kill('SIGTERM'); await exited;
    }
    await rm(eventLogPath, { force: true });
    await rmdir(directory);
  });
  const [output] = await once(child.stdout, 'data', { signal: AbortSignal.timeout(10000) });
  assert.match(output.toString(), new RegExp(`listening on 127\\.0\\.0\\.1:${port}`));
  assert.equal((await fetch(`http://127.0.0.1:${port}/health`)).status, 200);
});

test('only the current host can start immediately once everyone is ready', async t => {
  const { connect } = await fixture(t, { countdownMs: 10_000 });
  const { a, b, joined } = await joinPair(connect);
  const guestId = b.messages.find(m => m.type === 'joined').playerId;
  assert.equal((await b.wait(m => m.type === 'lobby_state' && m.seatCount === 2)).hostPlayerId, joined.playerId);

  a.send({ type: 'client_ready', ready: true });
  a.send({ type: 'start_match' });
  assert.equal((await a.wait(m => m.code === 'INVALID_ACTION')).fatal, false);
  b.send({ type: 'client_ready', ready: true });
  await b.wait(m => m.type === 'lobby_state' && m.seatCount === 2 && m.countdownMs === null && m.squadMembers.every(p => p.ready));
  b.send({ type: 'start_match', hostPlayerId: joined.playerId });
  assert.equal((await b.wait(m => m.code === 'INVALID_ACTION')).fatal, false);

  a.socket.close();
  await b.wait(m => m.type === 'lobby_state' && m.hostPlayerId === guestId && m.seatCount === 1);
  b.send({ type: 'start_match' });
  b.send({ type: 'start_match' });
  const initial = await b.wait(m => m.type === 'snapshot' && m.tick === 0);
  const index = b.messages.findIndex(m => m.type === 'match_start');
  assert.equal(b.messages[index - 1].countdownMs, 0);
  assert.equal(b.messages[index + 1], initial);
  assert.equal(initial.players.length, 99);
  await b.wait(m => m.type === 'snapshot' && m.tick >= 1);
  assert.equal(b.messages.filter(m => m.type === 'match_start').length, 1);
});

test('host disconnecting right after start_match before the start tick does not start the lobby', async t => {
  const peers = captureServerPeers(t);
  const { server, connect } = await fixture(t, { countdownMs: 10_000, autoTick: false });
  const a = await connect(), b = await connect();
  a.send({ type: 'create_room', requestId: 1, displayName: 'ReproHost' });
  const joined = await a.wait(m => m.type === 'joined', 'host admission');
  b.send({ type: 'join_room', requestId: 1, displayName: 'ReproGuest', inviteCode: joined.inviteCode });
  const guest = await b.wait(m => m.type === 'joined', 'guest admission');
  const room = server.game.rooms.get(joined.inviteCode);

  const readyProcessed = Promise.all([once(peers[0], 'message'), once(peers[1], 'message')]);
  a.send({ type: 'client_ready', ready: true });
  b.send({ type: 'client_ready', ready: true });
  await readyProcessed;
  server.tick();
  await b.wait(m => m.type === 'lobby_state' && m.seatCount === 2 && m.squadMembers.every(p => p.ready));

  let sawStartRequested = false;
  peers[0].on('message', () => {
    if (room.startRequested) sawStartRequested = true;
  });
  const serverClosed = once(peers[0], 'close');
  a.send({ type: 'start_match' });
  a.socket.close();
  await serverClosed;
  assert.equal(sawStartRequested, true);
  assert.equal(room.startRequested, false);

  server.tick();
  const promoted = await b.wait(m => m.type === 'lobby_state' && m.seatCount === 1 && m.hostPlayerId === guest.playerId);
  assert.equal(promoted.countdownMs, null);
  assert.equal(room.phase, 'lobby');
  for (let i = 0; i < 4; i++) server.tick();
  assert.equal(room.phase, 'lobby');
  assert.ok(!b.messages.some(m => m.type === 'match_start'));

  const guestStartProcessed = once(peers[1], 'message');
  b.send({ type: 'start_match' });
  await guestStartProcessed;
  server.tick();
  const start = await b.wait(m => m.type === 'match_start');
  assert.equal(start.roster.length, 99);
  assert.ok(!start.roster.some(p => p.playerId === joined.playerId));
  assert.ok(start.roster.some(p => p.playerId === guest.playerId));
});

test('invalid maxCatchUpTicks throws before starting metrics intervals or opening event log', async t => {
  const setIntervalMock = t.mock.method(globalThis, 'setInterval');
  const dir = await mkdtemp(join(tmpdir(), 'keystone-invalid-scheduler-'));
  t.after(() => rm(dir, { recursive: true, force: true }));
  const eventLogPath = join(dir, 'events.jsonl');

  assert.throws(() => createGameServer({ maxCatchUpTicks: 0, eventLogPath }), RangeError);
  assert.equal(setIntervalMock.mock.callCount(), 0);
  // Directory remains empty only if EventLog was never opened.
  await rmdir(dir);
});
