import assert from 'node:assert/strict';
import { on, once } from 'node:events';
import test from 'node:test';
import { WebSocket, WebSocketServer } from 'ws';
import {
  ACK_LAG_MIN_TICKS,
  ACK_LAG_SEVERE_TICKS,
  BACKPRESSURE_HIGH_BYTES,
  BACKPRESSURE_LOW_BYTES,
  Game,
  RATE_DOWN_COOLDOWN_MS,
  RATE_DOWN_WINDOW_MS,
  RATE_UP_STABLE_MS,
  SNAPSHOT_STRIDES,
} from '../src/game.js';
import { OVERLOADED_CLOSE_CODE } from '../src/protocol.js';
import { createGameServer } from '../src/server.js';
import snapshotReader from '../../shared/snapshot-reader.js';

const map = { width: 100, height: 100, tiles: '+'.repeat(50) + '.'.repeat(9950) };

function readSnapshot(frame, match) {
  const bytes = frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength);
  const snapshot = snapshotReader.decodeBinarySnapshot(bytes, match);
  assert.ok(snapshot);
  return snapshot;
}

function setup({ firstBinary = true, secondBinary = true, ghosts = false, powerUpShare = 0 } = {}) {
  let now = 0;
  const game = new Game({ map, now: () => now, powerUpShare, fuseMs: 3000, startRange: 1 });
  if (ghosts) game.configureGhosts({ ghostsEnabled: true });

  function connect(binary, extra = {}) {
    let bufferedAmount = 0;
    const messages = [];
    const client = game.connect((type, fields) => messages.push([type, fields]), {
      binarySnapshots: binary,
      collapseSnapshots: binary,
      rankedSnapshots: binary,
      standingsSnapshots: binary,
      powerUpSnapshots: true,
      hitFeedback: true,
      combatStats: true,
      ghostControls: ghosts,
      ghostDeadline: true,
      bufferedAmount: () => bufferedAmount,
      ...extra,
    });
    return {
      client,
      messages,
      setBuffered: bytes => { bufferedAmount = bytes; },
      send: fields => game.handle(client, fields),
      snapshots: () => messages.filter(([type]) => type === 'snapshot').map(([, fields]) => fields),
      ofType: type => messages.filter(([t]) => t === type).map(([, fields]) => fields),
      last: (type = 'snapshot') => messages.findLast(([t]) => t === type)?.[1],
    };
  }

  const slow = connect(firstBinary);
  slow.send({ type: 'create_room', requestId: 1, displayName: 'Slow' });
  const { room } = slow.client;
  const fast = connect(secondBinary);
  fast.send({ type: 'join_room', requestId: 1, displayName: 'Fast', inviteCode: room.inviteCode });
  fast.send({ type: 'switch_squad', squadId: [...room.squads.keys()][1] });
  for (const member of [slow, fast]) member.send({ type: 'client_ready', ready: true });
  slow.send({ type: 'start_match' });
  game.tick();
  room.botControllers.clear();
  // Move bots out of the way while keeping them alive.
  for (const bot of room.bots) Object.assign(bot, { x: 90, y: 90 });

  const advance = (ms = 50) => {
    now += ms;
    game.tick();
  };
  return { game, room, slow, fast, connect, advance, now: () => now };
}

test('growing binary ACK lag steps a slow player down to 10 Hz and 5 Hz while fast players stay at 20 Hz', () => {
  const { room, slow, fast, advance } = setup();
  const slowStart = slow.last('match_start');
  const fastStart = fast.last('match_start');
  slow.send({ type: 'snapshot_ack', tick: 0 });
  fast.send({ type: 'snapshot_ack', tick: 0 });

  // Build up growing lag: fast ACKs every tick; slow ACKs slowly (keeps resetting the 1 s pause timer,
  // but falls further behind every few ticks).
  let slowAck = 0;
  for (let i = 1; i <= 70; i++) {
    advance(50);
    fast.send({ type: 'snapshot_ack', tick: room.tick });
    if (i % 4 === 0) {
      slowAck += 1;
      slow.send({ type: 'snapshot_ack', tick: slowAck });
    }
  }

  assert.equal(slow.client.snapshotRateIndex, SNAPSHOT_STRIDES.length - 1, 'slow client reaches 5 Hz minimum');
  assert.equal(fast.client.snapshotRateIndex, 0, 'fast client stays at full 20 Hz');

  // Verify actual snapshot cadence over the next 20 ticks (1 second):
  // fast gets all 20 snapshots, slow gets 5 snapshots (stride 4, never fewer than 5/s).
  const slowBefore = slow.snapshots().length;
  const fastBefore = fast.snapshots().length;
  for (let i = 0; i < 20; i++) {
    advance(50);
    fast.send({ type: 'snapshot_ack', tick: room.tick });
    if (i % 4 === 0) {
      slowAck += 1;
      slow.send({ type: 'snapshot_ack', tick: slowAck });
    }
  }
  const slowSent = slow.snapshots().slice(slowBefore).map(frame => readSnapshot(frame, slowStart).tick);
  const fastSent = fast.snapshots().slice(fastBefore).map(frame => readSnapshot(frame, fastStart).tick);
  assert.equal(fastSent.length, 20, 'fast player still gets 20 snapshots/s');
  assert.equal(slowSent.length, 5, 'slow player gets 5 snapshots/s at stride 4');
  for (let i = 1; i < slowSent.length; i++) {
    assert.equal(slowSent[i] - slowSent[i - 1], 4, 'snapshots stay evenly spaced at 5 Hz');
  }
});

test('steady high ping without growing lag is not falsely throttled', () => {
  const { room, slow, advance } = setup();
  slow.send({ type: 'snapshot_ack', tick: 0 });

  // Warm up to a steady 10-tick (~500 ms) RTT with a 150 ms (3-tick) ACK cadence.
  // Lag oscillates between 10 and 13 ticks (< 20 severe threshold, < +4 growth amplitude).
  for (let i = 1; i <= 10; i++) advance(50);
  for (let i = 1; i <= 120; i++) {
    if (i % 3 === 1) slow.send({ type: 'snapshot_ack', tick: room.tick - 10 });
    advance(50);
  }
  assert.equal(slow.client.snapshotRateIndex, 0, 'steady high ping keeps full 20 Hz');
});

test('severe steady ACK lag (>= 20 ticks for 1 s) steps down to drain backlog', () => {
  const { room, slow, advance } = setup();
  slow.send({ type: 'snapshot_ack', tick: 0 });

  // Reach a fixed 22-tick lag (>= ACK_LAG_SEVERE_TICKS), then hold it steady for > 1 s.
  for (let i = 1; i <= ACK_LAG_SEVERE_TICKS + 2; i++) {
    advance(50);
    if (i === 10) slow.send({ type: 'snapshot_ack', tick: 1 });
  }
  for (let i = 0; i <= RATE_DOWN_WINDOW_MS / 50 + 2; i++) {
    slow.send({ type: 'snapshot_ack', tick: room.tick - (ACK_LAG_SEVERE_TICKS + 1) });
    advance(50);
  }
  assert.ok(slow.client.snapshotRateIndex >= 1, 'severe persistent lag steps rate down');
});

test('recovery steps up one level at a time after 3 s of keeping up and resets on transient spikes', () => {
  const { room, slow, advance } = setup();
  slow.send({ type: 'snapshot_ack', tick: 0 });

  // Step down via send buffer: 20 -> 10 Hz immediately, then 10 -> 5 Hz after cooldown.
  slow.setBuffered(BACKPRESSURE_HIGH_BYTES);
  advance(50);
  assert.equal(slow.client.snapshotRateIndex, 1, 'high buffer steps down immediately to 10 Hz');
  slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });

  for (let elapsed = 50; elapsed < RATE_DOWN_COOLDOWN_MS; elapsed += 50) {
    advance(50);
    slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });
    assert.equal(slow.client.snapshotRateIndex, 1, 'cooldown prevents dropping twice within 1 s');
  }
  advance(50);
  assert.equal(slow.client.snapshotRateIndex, 2, 'sustained high buffer steps down to 5 Hz');
  slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });

  // Drain buffer to healthy level, stay healthy for 2.5 s, then inject a brief spike above low watermark.
  slow.setBuffered(BACKPRESSURE_LOW_BYTES);
  for (let elapsed = 0; elapsed < RATE_UP_STABLE_MS - 500; elapsed += 50) {
    advance(50);
    slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });
  }
  assert.equal(slow.client.snapshotRateIndex, 2, 'still at 5 Hz before 3 s healthy window');

  slow.setBuffered(BACKPRESSURE_LOW_BYTES + 1);
  advance(50);
  slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });
  slow.setBuffered(0);

  // Need a full fresh 3 s window after the spike to step up from 5 -> 10 Hz.
  for (let elapsed = 0; elapsed < RATE_UP_STABLE_MS; elapsed += 50) {
    advance(50);
    slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });
  }
  assert.equal(slow.client.snapshotRateIndex, 2, 'needs one more tick to reach full 3 s after reset');
  advance(50);
  slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });
  assert.equal(slow.client.snapshotRateIndex, 1, 'steps up one level from 5 Hz to 10 Hz');

  // Another 3 s healthy steps up from 10 -> 20 Hz.
  for (let elapsed = 0; elapsed < RATE_UP_STABLE_MS; elapsed += 50) {
    advance(50);
    slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });
  }
  assert.equal(slow.client.snapshotRateIndex, 0, 'steps back up to full 20 Hz');

  // Verify 20 Hz stream is restored.
  const before = slow.snapshots().length;
  for (let i = 0; i < 10; i++) {
    advance(50);
    slow.send({ type: 'snapshot_ack', tick: room.tick });
  }
  assert.equal(slow.snapshots().length - before, 10, 'full 20 Hz stream restored');
});

test('stable 600 ms latency recovers to 20 Hz after a brief send-buffer spike', () => {
  const { room, slow, advance } = setup();
  const slowStart = slow.last('match_start');
  const sentTicks = [0];
  const recordSent = () => {
    const frames = slow.snapshots();
    const latestTick = readSnapshot(frames.at(-1), slowStart).tick;
    if (latestTick > sentTicks.at(-1)) sentTicks.push(latestTick);
  };
  // Deliver ACKs for the latest snapshot available at (room.tick - 12), every 150 ms (3 ticks).
  const ackDelayed = () => {
    if (room.tick < 12 || room.tick % 3 !== 0) return;
    const target = room.tick - 12;
    let ackTick = -1;
    for (const tick of sentTicks) {
      if (tick <= target) ackTick = tick;
    }
    if (ackTick >= 0) slow.send({ type: 'snapshot_ack', tick: ackTick });
  };

  // Run 59 ticks with steady 600 ms delay and empty buffer: must stay at 20 Hz.
  for (let tick = 1; tick < 60; tick++) {
    advance(50);
    recordSent();
    ackDelayed();
  }
  assert.equal(slow.client.snapshotRateIndex, 0, 'steady 600 ms delay stays at 20 Hz without congestion');

  // Tick 60: brief 1-tick send-buffer spike at 32 KiB steps down to 10 Hz, then drains immediately.
  slow.setBuffered(BACKPRESSURE_HIGH_BYTES);
  advance(50);
  recordSent();
  ackDelayed();
  assert.equal(slow.client.snapshotRateIndex, 1, 'brief 32 KiB spike steps down to 10 Hz');
  slow.setBuffered(0);

  // Keep acknowledging at steady 600 ms delay: must recover to 20 Hz within a little over 3 s (well before tick 240).
  for (let tick = 61; tick <= 130; tick++) {
    advance(50);
    recordSent();
    ackDelayed();
  }
  assert.equal(slow.client.snapshotRateIndex, 0, 'stable 600 ms latency recovers back to 20 Hz after spike drains');
});

test('drifting ACK lag resets the recovery timer so a degrading link does not step up', () => {
  const { room, slow, advance } = setup();
  const slowStart = slow.last('match_start');
  const sentTicks = [0];
  const recordSent = () => {
    const latestTick = readSnapshot(slow.snapshots().at(-1), slowStart).tick;
    if (latestTick > sentTicks.at(-1)) sentTicks.push(latestTick);
  };
  const ackWithDelay = delayTicks => {
    if (room.tick % 3 !== 0) return;
    const target = room.tick - delayTicks;
    let ackTick = -1;
    for (const tick of sentTicks) {
      if (tick <= target) ackTick = tick;
    }
    if (ackTick >= 0) slow.send({ type: 'snapshot_ack', tick: ackTick });
  };
  slow.send({ type: 'snapshot_ack', tick: 0 });
  slow.setBuffered(BACKPRESSURE_HIGH_BYTES);
  advance(50);
  recordSent();
  assert.equal(slow.client.snapshotRateIndex, 1);
  slow.setBuffered(0);

  // Reach 10-tick lag, hold 1.1 s at 10, drift +2 to 12 for 1.1 s, then drift +2 to 14,
  // acknowledging only snapshots the server actually sent every 150 ms.
  // Never grows by >= 4 within any 1 s window (stays at 10 Hz rather than dropping to 5 Hz),
  // while reaching +4 over the recovery baseline resets the 3 s timer so it does not step up to 20 Hz.
  for (let i = 0; i < 10; i++) {
    advance(50);
    recordSent();
  }
  for (const delayTicks of [10, 12, 14]) {
    for (let i = 0; i < 22; i++) {
      ackWithDelay(delayTicks);
      advance(50);
      recordSent();
    }
  }
  assert.equal(slow.client.snapshotRateIndex, 1, 'upward lag drift resets the 3 s recovery window');
});

test('ACK timeout preserves bomb_hits queued on a prior throttled tick and delivers them once on sync', () => {
  const { room, slow, fast, advance } = setup();
  const slowStart = slow.last('match_start');
  slow.send({ type: 'snapshot_ack', tick: 0 });
  fast.send({ type: 'snapshot_ack', tick: 0 });

  // Step slow client to 10 Hz (stride 2) on tick 1 without advancing its ACK past tick 0.
  slow.setBuffered(BACKPRESSURE_HIGH_BYTES);
  advance(50); // tick 1 (now = 50, skipped)
  assert.equal(slow.client.snapshotRateIndex, 1);
  slow.setBuffered(BACKPRESSURE_LOW_BYTES + 1024);

  // Advance to tick 18 (now = 900, even tick sent so lastSentTick = 18; lastAckAt still 0).
  for (let tick = 2; tick <= 18; tick++) advance(50);
  assert.equal(room.tick, 18);
  assert.equal(slow.client.lastSentTick, 18);

  const me = slow.client.player;
  const victim = fast.client.player;
  Object.assign(me, { x: 10, y: 10 });
  Object.assign(victim, { x: 11, y: 10, hp: 3 });

  const hitsBefore = slow.ofType('bomb_hits').length;
  // Tick 19 (now = 950 < 1000): throttled/skipped, hit is queued in pendingBombHits.
  assert.ok(room.combat.placeBomb(me, room.tick));
  for (const bomb of room.combat.bombs.values()) bomb.detonateAtMs = 0;
  advance(50); // tick 19
  assert.equal(room.tick, 19);
  assert.equal(victim.hp, 2);
  assert.equal(slow.client.lastSentTick, 18, 'tick 19 was skipped at 10 Hz');
  assert.equal(slow.ofType('bomb_hits').length, hitsBefore, 'hit waits for next snapshot');

  // Tick 20 (now = 1000 >= ACK_TIMEOUT_MS): ACK timeout pauses stream without clearing queued hit.
  advance(50); // tick 20
  assert.equal(room.tick, 20);
  assert.equal(slow.client.lastSentTick, 18, 'tick 20 was paused by ACK timeout');
  assert.equal(slow.ofType('bomb_hits').length, hitsBefore, 'paused tick does not send bomb_hits');

  // Client sends snapshot_sync(18): receives tick-20 snapshot preceded by the queued bomb_hits.
  slow.send({ type: 'snapshot_sync', tick: 18 });
  const syncHits = slow.ofType('bomb_hits').slice(hitsBefore);
  assert.equal(syncHits.length, 1, 'queued hit delivered on snapshot_sync');
  assert.equal(syncHits[0].tick, 20);
  assert.deepEqual(syncHits[0].hits, [{ playerId: victim.playerId, hp: 2 }]);
  const syncFrame = readSnapshot(slow.last(), slowStart);
  assert.equal(syncFrame.tick, 20);

  // Acknowledging the sync and advancing further must not duplicate the hit.
  slow.send({ type: 'snapshot_ack', tick: 20 });
  advance(50);
  advance(50);
  assert.equal(slow.ofType('bomb_hits').slice(hitsBefore).length, 1, 'queued hit is delivered exactly once');
});

test('throttled binary client never loses map changes, bomb_hits, combat_stats, knockouts or final result', () => {
  const { game, room, slow, fast, advance } = setup({ ghosts: true });
  const slowStart = slow.last('match_start');
  slow.send({ type: 'snapshot_ack', tick: 0 });
  fast.send({ type: 'snapshot_ack', tick: 0 });

  // Drive slow client to 5 Hz (stride 4).
  slow.setBuffered(BACKPRESSURE_HIGH_BYTES);
  advance(50);
  slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });
  for (let elapsed = 0; elapsed < RATE_DOWN_COOLDOWN_MS; elapsed += 50) {
    advance(50);
    slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });
  }
  assert.equal(slow.client.snapshotRateIndex, 2, 'slow client is at 5 Hz');
  // Keep buffer at 16 KiB (between low and high) so rate stays at 5 Hz without stepping up.
  slow.setBuffered(BACKPRESSURE_LOW_BYTES + 1024);

  // Align right after a sent snapshot so the next 3 ticks are skipped for slow.
  while (slow.client.lastSentTick !== room.tick) {
    advance(50);
    slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });
  }
  const baseAckTick = room.tick;
  slow.send({ type: 'snapshot_ack', tick: baseAckTick });

  const me = slow.client.player;
  const victim = fast.client.player;
  const botTarget = room.bots.find(bot => bot.squadId !== me.squadId && bot.squadId !== victim.squadId);
  Object.assign(me, { x: 10, y: 10, maxBombs: 2 });
  Object.assign(victim, { x: 11, y: 10, hp: 2 });
  Object.assign(botTarget, { x: 10, y: 11, hp: 1 });

  const snapshotsBefore = slow.snapshots().length;
  const hitsBefore = slow.ofType('bomb_hits').length;

  // Skipped tick +1: break a wall and hit victim (hp 2 -> 1) + knock out botTarget (hp 1 -> 0).
  assert.equal(game.setTile(room, 5, 0, '.'), true);
  assert.ok(room.combat.placeBomb(me, room.tick));
  for (const bomb of room.combat.bombs.values()) bomb.detonateAtMs = 0;
  advance(50);
  assert.equal(slow.snapshots().length, snapshotsBefore, 'tick +1 was skipped for slow client');
  assert.equal(slow.ofType('bomb_hits').length, hitsBefore, 'bomb_hits waits for next snapshot');

  // Skipped tick +2: another map change on a different tile.
  assert.equal(game.setTile(room, 6, 0, '.'), true);
  advance(50);
  assert.equal(slow.snapshots().length, snapshotsBefore, 'tick +2 was skipped for slow client');

  // Skipped tick +3: overwrite tile (5, 0) to '#' to verify latest tile value is preserved.
  assert.equal(game.setTile(room, 5, 0, '#'), true);
  advance(50);
  assert.equal(slow.snapshots().length, snapshotsBefore, 'tick +3 was skipped for slow client');

  // Tick +4 (stride reached): snapshot arrives with ALL map changes, merged bomb_hits, combat_stats and knockout!
  advance(50);
  assert.equal(slow.snapshots().length, snapshotsBefore + 1, 'tick +4 sends snapshot');
  const frame = readSnapshot(slow.last(), slowStart);
  assert.equal(frame.mapBaseTick, baseAckTick);
  assert.equal(frame.tileChanges.get(5), '#', 'tile (5,0) has latest value from skipped ticks');
  assert.equal(frame.tileChanges.get(6), '.', 'tile (6,0) change from skipped tick is present');

  const hitMessages = slow.ofType('bomb_hits').slice(hitsBefore);
  assert.equal(hitMessages.length, 1, 'flushed one bomb_hits message before the snapshot');
  assert.equal(hitMessages[0].tick, frame.tick);
  const hitByVictim = new Map(hitMessages[0].hits.map(entry => [entry.playerId, entry.hp]));
  assert.equal(hitByVictim.get(victim.playerId), 1, 'victim hit from skipped tick preserved');
  assert.equal(hitByVictim.get(botTarget.playerId), 0, 'bot knockout hit from skipped tick preserved');

  const stats = slow.last('combat_stats');
  assert.equal(stats.damage, 2);
  assert.equal(stats.kills, 1);
  const knockedBot = frame.players.find(player => player.playerId === botTarget.playerId);
  assert.equal(knockedBot.hp, 0);
  assert.equal(knockedBot.knockout.ownerPlayerId, me.playerId);

  // Final result tick must NEVER be skipped, even on tick +1 right after a sent snapshot.
  slow.send({ type: 'snapshot_ack', tick: frame.tick });
  const beforeResult = slow.snapshots().length;
  for (const player of room.players) {
    if (player.squadId !== me.squadId) {
      player.hp = 0;
      player.knockout = { cause: 'collapse', tick: room.tick };
    }
  }
  advance(50);
  assert.equal(slow.snapshots().length, beforeResult + 1, 'final snapshot is never skipped by throttling');
  const finalFrame = readSnapshot(slow.last(), slowStart);
  assert.deepEqual(finalFrame.result, { winnerSquadId: me.squadId, reason: 'last_squad' });
});

test('throttled JSON client merges tileChanges from skipped ticks and preserves capability masking', () => {
  const { game, room, slow, advance } = setup({ firstBinary: false, secondBinary: false });
  // Disable power-up visibility to verify masking applies to merged changes too.
  slow.client.powerUpSnapshots = false;

  // Step JSON client down to 5 Hz via send buffer.
  slow.setBuffered(BACKPRESSURE_HIGH_BYTES);
  advance(50);
  for (let elapsed = 0; elapsed < RATE_DOWN_COOLDOWN_MS; elapsed += 50) advance(50);
  assert.equal(slow.client.snapshotRateIndex, 2);
  slow.setBuffered(BACKPRESSURE_LOW_BYTES + 1024);

  while (slow.client.lastSentTick !== room.tick) advance(50);
  const before = slow.snapshots().length;

  // Skipped tick +1: tile (1, 0) -> '.', tile (2, 0) -> '.'
  assert.equal(game.setTile(room, 1, 0, '.'), true);
  assert.equal(game.setTile(room, 2, 0, '.'), true);
  advance(50);
  assert.equal(slow.snapshots().length, before);

  // Skipped tick +2: tile (1, 0) -> '#' (overwrites previous change at same cell)
  assert.equal(game.setTile(room, 1, 0, '#'), true);
  advance(50);
  assert.equal(slow.snapshots().length, before);

  // Skipped tick +3
  advance(50);
  assert.equal(slow.snapshots().length, before);

  // Tick +4: sends merged tileChanges!
  advance(50);
  assert.equal(slow.snapshots().length, before + 1);
  const snap = slow.last();
  const byCoord = new Map(snap.tileChanges.map(change => [`${change.x},${change.y}`, change.tile]));
  assert.equal(byCoord.get('1,0'), '#');
  assert.equal(byCoord.get('2,0'), '.');
});

test('snapshot_sync is never skipped while throttled and resets stale lag timers', () => {
  const { room, slow, advance } = setup();
  slow.send({ type: 'snapshot_ack', tick: 0 });
  slow.setBuffered(BACKPRESSURE_HIGH_BYTES);
  advance(50);
  slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });
  assert.equal(slow.client.snapshotRateIndex, 1);
  slow.setBuffered(BACKPRESSURE_LOW_BYTES + 1024);

  while (slow.client.lastSentTick !== room.tick) {
    advance(50);
    slow.send({ type: 'snapshot_ack', tick: slow.client.lastSentTick });
  }
  const before = slow.snapshots().length;
  slow.send({ type: 'snapshot_sync', tick: slow.client.lastAckTick });
  assert.equal(slow.snapshots().length, before + 1, 'snapshot_sync replies immediately even when throttled');
  assert.equal(slow.client.lagGrowingSince, null);
  assert.equal(slow.client.rateHealthySince, null);
});

test('real WebSocket: overloaded connection closes with 4002 and resumes the match at full rate', { timeout: 5000 }, async t => {
  const peers = [];
  const emit = WebSocketServer.prototype.emit;
  t.mock.method(WebSocketServer.prototype, 'emit', function (event, ...args) {
    if (event === 'connection') peers.push(args[0]);
    return emit.call(this, event, ...args);
  });

  const server = createGameServer({ map, maxBuffered: 4096, startCountdownMs: 0 });
  t.after(() => server.close());
  const { port } = await server.listen(0);

  async function connect() {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?snapshot=binary-v2&squadRank=1&standings=1&hits=1`);
    t.after(() => ws.terminate());
    const stream = on(ws, 'message', { signal: AbortSignal.timeout(4000) });
    await once(ws, 'open');
    return { ws, stream, send: (type, fields = {}) => ws.send(JSON.stringify({ v: 0, type, ...fields })) };
  }
  async function next(client, type) {
    for (;;) {
      const { value: [bytes, binary] } = await client.stream.next();
      if (binary && type === 'snapshot') return bytes;
      if (!binary) {
        const message = JSON.parse(bytes);
        if (message.type === type) return message;
      }
    }
  }

  const first = await connect();
  first.send('create_room', { requestId: 1, displayName: 'Overloaded' });
  const joined = await next(first, 'joined');
  first.send('client_ready', { ready: true });
  first.send('start_match');
  const start = await next(first, 'match_start');
  const initial = readSnapshot(await next(first, 'snapshot'), start);
  assert.equal(initial.tick, 0);

  // Trigger send-buffer overflow on the server peer socket -> must close with 4002 (reconnectable), not 1008.
  const closed = once(first.ws, 'close');
  Object.defineProperty(peers[0], 'bufferedAmount', { get: () => 4097 });
  const [code] = await closed;
  assert.equal(code, OVERLOADED_CLOSE_CODE);
  await first.stream.return();

  // Reconnect on a new socket using the resumeToken -> server reattaches seat with fresh full-rate stream.
  const resumed = await connect();
  resumed.send('resume_match', { token: start.resumeToken });
  const resumedStart = await next(resumed, 'match_start');
  assert.equal(resumedStart.matchId, start.matchId);
  const recovered = readSnapshot(await next(resumed, 'snapshot'), resumedStart);
  assert.equal(recovered.fullTiles, map.tiles);
  const room = server.game.rooms.get(joined.inviteCode);
  const [activeSeat] = room.members;
  assert.equal(activeSeat.snapshotRateIndex, 0, 'resumed connection starts at full 20 Hz');
  await resumed.stream.return();
});

test('real WebSocket: high bufferedAmount below maxBuffered throttles snapshots without disconnecting', { timeout: 5000 }, async t => {
  const peers = [];
  const emit = WebSocketServer.prototype.emit;
  t.mock.method(WebSocketServer.prototype, 'emit', function (event, ...args) {
    if (event === 'connection') peers.push(args[0]);
    return emit.call(this, event, ...args);
  });

  let now = 0;
  const server = createGameServer({ map, autoTick: false, startCountdownMs: 0 });
  server.game.now = () => now;
  t.after(() => server.close());
  const { port } = await server.listen(0);

  const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?snapshot=binary-v2`);
  t.after(() => ws.terminate());
  const stream = on(ws, 'message', { signal: AbortSignal.timeout(4000) });
  await once(ws, 'open');
  const send = (type, fields = {}) => ws.send(JSON.stringify({ v: 0, type, ...fields }));
  const next = async type => {
    for (;;) {
      const { value: [bytes, binary] } = await stream.next();
      if (binary && type === 'snapshot') return bytes;
      if (!binary) {
        const message = JSON.parse(bytes);
        if (message.type === type) return message;
      }
    }
  };

  send('create_room', { requestId: 1, displayName: 'Throttled' });
  const joined = await next('joined');
  const room = server.game.rooms.get(joined.inviteCode);
  send('client_ready', { ready: true });
  send('start_match');
  while (!room.startRequested) await new Promise(resolve => setImmediate(resolve));
  server.tick();
  const start = await next('match_start');
  const tick0 = readSnapshot(await next('snapshot'), start);
  assert.equal(tick0.tick, 0);

  room.botControllers.clear();
  const [seat] = room.members;
  seat.lastAckTick = 0;
  seat.lastAckAt = now;

  // Simulate 40 KiB queued (above 32 KiB high watermark, well below 256 KiB close limit).
  let queued = BACKPRESSURE_HIGH_BYTES + 8192;
  Object.defineProperty(peers[0], 'bufferedAmount', { get: () => queued });

  // Tick 1 steps down immediately to 10 Hz (stride 2) and skips tick 1; tick 2 is sent.
  now += 50;
  server.tick();
  assert.equal(ws.readyState, WebSocket.OPEN, 'stays connected while throttling');
  assert.equal(seat.snapshotRateIndex, 1, 'stepped down to 10 Hz via real socket.bufferedAmount');
  assert.equal(seat.lastSentTick, 0, 'tick 1 skipped immediately at 10 Hz');

  now += 50;
  server.tick();
  const snap2 = readSnapshot(await next('snapshot'), start);
  assert.equal(snap2.tick, 2, 'sent tick 2 at 10 Hz');
  seat.lastAckTick = 2;
  seat.lastAckAt = now;

  // Tick 3 is skipped at 10 Hz; tick 4 is sent.
  now += 50;
  server.tick();
  assert.equal(seat.lastSentTick, 2);
  now += 50;
  server.tick();
  const snap4 = readSnapshot(await next('snapshot'), start);
  assert.equal(snap4.tick, 4, 'skipped tick 3 and sent tick 4 at 10 Hz');

  // Drain buffer to 0 and keep ACKs current for 3 s -> recovers back to 20 Hz.
  queued = 0;
  seat.lastAckTick = 4;
  seat.lastAckAt = now;
  for (let elapsed = 0; elapsed <= RATE_UP_STABLE_MS; elapsed += 50) {
    now += 50;
    server.tick();
    if (seat.lastSentTick > seat.lastAckTick) {
      readSnapshot(await next('snapshot'), start);
      seat.lastAckTick = seat.lastSentTick;
      seat.lastAckAt = now;
    }
  }
  assert.equal(seat.snapshotRateIndex, 0, 'recovered to full 20 Hz after send buffer drained');

  assert.equal(ACK_LAG_MIN_TICKS, 8);
  await stream.return();
});
