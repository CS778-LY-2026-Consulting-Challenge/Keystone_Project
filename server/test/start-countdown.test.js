import assert from 'node:assert/strict';
import { on, once } from 'node:events';
import test from 'node:test';
import { WebSocket } from 'ws';
import { Game, START_COUNTDOWN_MS } from '../src/game.js';
import { createGameServer } from '../src/server.js';

// Two humans start a match on an open map. Bots stay out of the way unless a test needs them.
function startMatch(clientOptions, gameOptions = {}) {
  let now = 0;
  const map = { width: 16, height: 16, tiles: '.'.repeat(256) };
  const game = new Game({ map, now: () => now, powerUpShare: 0, ...gameOptions });
  const connect = options => {
    const messages = [];
    const client = game.connect((type, fields) => messages.push({ type, fields }), options);
    return { client, messages, of: type => messages.filter(message => message.type === type).map(({ fields }) => fields) };
  };
  const players = clientOptions.map(connect);
  game.handle(players[0].client, { type: 'create_room', displayName: 'A', requestId: 1 });
  const { room } = players[0].client;
  for (const player of players.slice(1)) {
    game.handle(player.client, { type: 'join_room', displayName: 'B', requestId: 1, inviteCode: room.inviteCode });
  }
  for (const { client } of players) game.handle(client, { type: 'client_ready', ready: true });
  game.handle(players[0].client, { type: 'start_match' });
  game.tick();
  return { game, room, players, connect, advance(ms) { now += ms; }, tick(ms = 50) { now += ms; game.tick(); } };
}

test('the start countdown holds tick 0 and then lets the held direction move the player', () => {
  const s = startMatch([{ startCountdown: true }, { startCountdown: true }]);
  const [a, b] = s.players;
  assert.equal(s.room.phase, 'playing');
  for (const player of s.players) {
    assert.equal(player.of('match_start')[0].startCountdownMs, START_COUNTDOWN_MS);
    assert.deepEqual(player.of('snapshot').map(({ tick }) => tick), [0]);
  }
  const bots = s.room.bots.map(({ x, y }) => ({ x, y }));
  Object.assign(a.client.player, { x: 1, y: 1 });

  // Input during the countdown: the bomb, detonation and throw are dropped.
  s.game.handle(a.client, { type: 'input', seq: 1, move: 'none', placeBomb: true, detonate: true, throwBomb: true });
  assert.deepEqual(a.client.pending, { move: 'none', placeBomb: false, detonate: false, throwBomb: false, lastSeq: 1 });
  for (let ms = 50; ms < START_COUNTDOWN_MS; ms += 50) s.tick();
  assert.equal(s.room.tick, 0);
  assert.ok(s.game.startCountingDown(s.room));
  assert.deepEqual([a.client.player.x, a.client.player.y], [1, 1]);
  // A direction that arrives just before the server's GO, as from a client whose clock runs a little ahead, is kept.
  s.game.handle(a.client, { type: 'input', seq: 2, move: 'right', placeBomb: true });
  assert.deepEqual(a.client.pending, { move: 'right', placeBomb: false, detonate: false, throwBomb: false, lastSeq: 2 });
  assert.deepEqual(s.room.bots.map(({ x, y }) => ({ x, y })), bots, 'bots wait for the countdown too');
  assert.deepEqual(b.of('snapshot').map(({ tick }) => tick), [0], 'no snapshots during the countdown');

  // The first tick after it moves the player with the direction held, and places no bomb.
  const bombsOf = player => [...s.room.combat.bombs.values()].filter(bomb => bomb.ownerPlayerId === player.playerId);
  s.tick();
  assert.equal(s.room.tick, 1);
  assert.equal(a.client.player.x, 2);
  assert.equal(bombsOf(a.client.player).length, 0);
  assert.deepEqual(b.of('snapshot').map(({ tick, elapsedMs }) => [tick, elapsedMs]), [[0, 0], [1, 50]]);

  // From then on bombs count again.
  s.game.handle(a.client, { type: 'input', seq: 3, move: 'none', placeBomb: true });
  s.tick();
  assert.equal(bombsOf(a.client.player).length, 1);
});

test('a room with a client that cannot show the countdown starts at once', () => {
  const s = startMatch([{ startCountdown: true }, {}]);
  for (const player of s.players) assert.equal('startCountdownMs' in player.of('match_start')[0], false);
  s.tick();
  assert.equal(s.room.tick, 1);
});

test('startCountdownMs 0 turns the countdown off', () => {
  const s = startMatch([{ startCountdown: true }, { startCountdown: true }], { startCountdownMs: 0 });
  assert.equal('startCountdownMs' in s.players[0].of('match_start')[0], false);
  s.tick();
  assert.equal(s.room.tick, 1);
  assert.throws(() => new Game({ startCountdownMs: -1 }), /Start countdown/);
});

test('binary clients get snapshots right after the countdown, and a resume gets what is left of it', () => {
  const binary = { startCountdown: true, binarySnapshots: true, collapseSnapshots: true };
  const s = startMatch([binary, { startCountdown: true }]);
  const [a] = s.players;
  assert.equal(a.client.lastSentTick, 0);
  s.advance(1500);
  const resumed = s.connect(binary);
  s.game.handle(resumed.client, { type: 'resume_match', token: a.client.resumeToken });
  assert.equal(resumed.of('match_start')[0].startCountdownMs, START_COUNTDOWN_MS - 1500);

  // Nothing was acknowledged for longer than the ack timeout, yet the first tick still reaches the client.
  s.tick(START_COUNTDOWN_MS - 1500);
  assert.equal(s.room.tick, 1);
  assert.equal(resumed.client.lastSentTick, 1);
  const late = s.connect(binary);
  s.game.handle(late.client, { type: 'resume_match', token: resumed.client.resumeToken });
  assert.equal('startCountdownMs' in late.of('match_start')[0], false, 'no countdown once it is over');
});

test('the /ws startCountdown=1 flag and createGameServer({ startCountdownMs }) start a countdown', async (t) => {
  const server = createGameServer({ map: { width: 16, height: 16, tiles: '.'.repeat(256) }, startCountdownMs: 1500 });
  t.after(() => server.close());
  const { port } = await server.listen(0);
  // One player alone in a room, who starts the match and times tick 1 from match_start.
  async function play(query) {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws${query}`);
    t.after(() => ws.terminate());
    const messages = on(ws, 'message', { signal: AbortSignal.timeout(5000) });
    await once(ws, 'open');
    const send = (type, fields = {}) => ws.send(JSON.stringify({ v: 0, type, ...fields }));
    send('create_room', { requestId: 1, displayName: 'Solo' });
    let start, startedAt;
    for await (const [data] of messages) {
      const message = JSON.parse(data);
      if (message.type === 'joined') send('client_ready', { ready: true });
      else if (message.type === 'lobby_state' && message.countdownMs === null && message.squadMembers.every(m => m.ready)) {
        send('start_match');
      } else if (message.type === 'match_start') {
        start = message;
        startedAt = performance.now();
      } else if (message.type === 'snapshot' && message.tick === 1) {
        return { start, tickOneAfterMs: performance.now() - startedAt };
      }
    }
  }

  const counted = await play('?startCountdown=1');
  assert.ok(counted.start.startCountdownMs > 1000 && counted.start.startCountdownMs <= 1500, 'match_start says what is left');
  assert.ok(counted.tickOneAfterMs >= 1400, `tick 1 waits for the countdown (came after ${counted.tickOneAfterMs} ms)`);

  const plain = await play('');
  assert.equal('startCountdownMs' in plain.start, false);
  assert.ok(plain.tickOneAfterMs < 1000, `without the flag tick 1 comes at once (came after ${plain.tickOneAfterMs} ms)`);
});
