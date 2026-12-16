import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { WebSocket, WebSocketServer } from 'ws';
import {
  Game,
  MATCHMAKING_LOBBY_COUNTDOWN_MS,
  MATCHMAKING_WAIT_MS,
  MAX_SEATS,
  ROOM_CAPACITY,
  SQUAD_SIZE,
} from '../src/game.js';
import { decode } from '../src/protocol.js';
import { createGameServer } from '../src/server.js';
import { fixture } from '../test-support/websocket.js';

function createUnitHarness(options = {}) {
  let now = 0;
  const events = [];
  const game = new Game({
    powerUpShare: 0,
    ...options,
    now: () => now,
    onEvent: event => events.push(event),
  });
  function connect(clientOptions = {}) {
    const messages = [];
    const client = game.connect((type, data) => {
      messages.push({ type, ...structuredClone(data) });
    }, clientOptions);
    return { client, messages };
  }
  return {
    game,
    events,
    connect,
    now: () => now,
    advance(ms) { now += ms; },
  };
}

test('protocol decode validates find_match and cancel_matchmaking and correlates requestId', () => {
  const parse = m => decode(Buffer.from(JSON.stringify(m)));

  assert.deepEqual(
    parse({ v: 0, type: 'find_match', requestId: 4, displayName: '  Alice  ', character: 'knight' }).message,
    { v: 0, type: 'find_match', requestId: 4, displayName: 'Alice', character: 'knight' }
  );
  const unknownChar = parse({ v: 0, type: 'find_match', requestId: 5, displayName: 'Bob', character: 'future_skin' });
  assert.equal(unknownChar.message.displayName, 'Bob');
  assert.ok(!('character' in unknownChar.message), 'unknown character is dropped');

  for (const badReq of [undefined, 0, -1, 1.5, '1', 9007199254740992]) {
    const { error } = parse({ v: 0, type: 'find_match', requestId: badReq, displayName: 'Alice' });
    assert.equal(error.code, 'INVALID_MESSAGE');
    assert.equal(error.fatal, false);
    assert.equal(error.requestId, undefined);
  }
  for (const badName of [undefined, 123, null, ['Alice']]) {
    const { error } = parse({ v: 0, type: 'find_match', requestId: 7, displayName: badName });
    assert.equal(error.code, 'INVALID_MESSAGE');
    assert.equal(error.fatal, false);
    assert.equal(error.requestId, 7);
  }
  for (const badChar of [null, 42, true, ['knight']]) {
    const { error } = parse({ v: 0, type: 'find_match', requestId: 8, displayName: 'Alice', character: badChar });
    assert.equal(error.code, 'INVALID_MESSAGE');
    assert.equal(error.fatal, false);
    assert.equal(error.requestId, 8);
  }
  for (const invalidName of ['', '   ', 'a\nb', 'a\x7fb', '😀'.repeat(25)]) {
    const { error } = parse({ v: 0, type: 'find_match', requestId: 9, displayName: invalidName });
    assert.equal(error.code, 'INVALID_NAME');
    assert.equal(error.fatal, false);
    assert.equal(error.requestId, 9);
  }
  assert.equal(parse({ v: 0, type: 'find_match', requestId: 10, displayName: '😀'.repeat(24) }).message.displayName, '😀'.repeat(24));

  const versionErr = parse({ v: 1, type: 'find_match', requestId: 11, displayName: 123 });
  assert.equal(versionErr.error.code, 'UNSUPPORTED_VERSION');
  assert.equal(versionErr.error.fatal, true);
  assert.equal(versionErr.error.requestId, 11);

  assert.deepEqual(parse({ v: 0, type: 'cancel_matchmaking' }).message, { v: 0, type: 'cancel_matchmaking' });
  assert.deepEqual(parse({ v: 0, type: 'cancel_matchmaking', extra: 'ignored' }).message, { v: 0, type: 'cancel_matchmaking', extra: 'ignored' });
  assert.equal(parse({ v: 2, type: 'cancel_matchmaking' }).error.code, 'UNSUPPORTED_VERSION');
});

test('matchmaking configuration defaults and validation', () => {
  assert.equal(MATCHMAKING_WAIT_MS, 15_000);
  assert.equal(MATCHMAKING_LOBBY_COUNTDOWN_MS, 5_000);
  const game = new Game();
  assert.equal(game.matchmakingWaitMs, 15_000);
  assert.equal(game.matchmakingLobbyCountdownMs, 5_000);

  for (const bad of [0, -1, 1.5, '15000', null]) {
    assert.throws(() => new Game({ matchmakingWaitMs: bad }), /Matchmaking wait/);
    assert.throws(() => new Game({ matchmakingLobbyCountdownMs: bad }), /Matchmaking lobby countdown/);
  }
});

test('phase restrictions reject conflicting actions while queued or already admitted', () => {
  const h = createUnitHarness();
  const a = h.connect({ binarySnapshots: true });

  // Cancelling when not queued fails without requestId.
  h.game.handle(a.client, { type: 'cancel_matchmaking' });
  assert.deepEqual(a.messages.at(-1), { type: 'error', code: 'INVALID_ACTION', message: 'invalid action', fatal: false });

  // Enter queue.
  h.game.handle(a.client, { type: 'find_match', requestId: 1, displayName: 'Alice' });
  assert.equal(a.messages.at(-1).type, 'queue_status');

  // Duplicate find_match, create_room, join_room while queued echo requestId.
  h.game.handle(a.client, { type: 'find_match', requestId: 2, displayName: 'Alice' });
  assert.equal(a.messages.at(-1).code, 'INVALID_ACTION');
  assert.equal(a.messages.at(-1).requestId, 2);

  h.game.handle(a.client, { type: 'create_room', requestId: 3, displayName: 'Alice' });
  assert.equal(a.messages.at(-1).code, 'INVALID_ACTION');
  assert.equal(a.messages.at(-1).requestId, 3);

  h.game.handle(a.client, { type: 'join_room', requestId: 4, inviteCode: 'ABC123', displayName: 'Alice' });
  assert.equal(a.messages.at(-1).code, 'INVALID_ACTION');
  assert.equal(a.messages.at(-1).requestId, 4);

  // resume_match, client_ready, start_match, switch_squad, play_again while queued fail cleanly.
  h.game.handle(a.client, { type: 'resume_match', token: '00000000-0000-4000-8000-000000000000' });
  assert.equal(a.messages.at(-1).code, 'INVALID_ACTION');
  assert.equal(a.messages.at(-1).requestId, undefined);

  h.game.handle(a.client, { type: 'client_ready', ready: true });
  assert.equal(a.messages.at(-1).code, 'INVALID_ACTION');

  h.game.handle(a.client, { type: 'play_again', requestId: 5 });
  assert.equal(a.messages.at(-1).code, 'INVALID_ACTION');
  assert.equal(a.messages.at(-1).requestId, 5);

  // Valid pre-match input while queued is silently ignored.
  const countBeforeInput = a.messages.length;
  h.game.handle(a.client, { type: 'input', seq: 99, move: 'right', placeBomb: true });
  assert.equal(a.messages.length, countBeforeInput);
  assert.equal(a.client.highestSeq, 0);

  // Cancel, then create a private room; find_match while in a room fails with INVALID_ACTION echoing requestId.
  h.game.handle(a.client, { type: 'cancel_matchmaking' });
  assert.deepEqual(a.messages.at(-1), { type: 'matchmaking_cancelled', requestId: 1 });

  h.game.handle(a.client, { type: 'cancel_matchmaking' });
  assert.equal(a.messages.at(-1).code, 'INVALID_ACTION');
  assert.equal(a.messages.at(-1).requestId, undefined);

  h.game.handle(a.client, { type: 'create_room', requestId: 6, displayName: 'Alice' });
  assert.equal(a.messages.at(-1).type, 'joined');

  h.game.handle(a.client, { type: 'find_match', requestId: 7, displayName: 'Alice' });
  assert.equal(a.messages.at(-1).code, 'INVALID_ACTION');
  assert.equal(a.messages.at(-1).requestId, 7);
});

test('solo player waits 15s in queue, enters 5s fixed-countdown matchmade lobby, and starts a 99-player bot match even if unready', () => {
  const h = createUnitHarness();
  const solo = h.connect();

  h.game.handle(solo.client, { type: 'find_match', requestId: 12, displayName: 'Solo', character: 'knight' });
  assert.deepEqual(solo.messages, [{
    type: 'queue_status',
    requestId: 12,
    queuedCount: 1,
    targetCount: ROOM_CAPACITY,
    remainingMs: 15_000,
    maxWaitMs: 15_000,
  }]);

  // Intermediate ticks within the same second do not spam queue_status.
  for (let i = 0; i < 19; i++) {
    h.advance(50);
    h.game.tick();
  }
  assert.equal(solo.messages.length, 1);

  // Reaching 14_000 ms left triggers one update.
  h.advance(50); // t = 1000
  h.game.tick();
  assert.equal(solo.messages.length, 2);
  assert.deepEqual(solo.messages.at(-1), {
    type: 'queue_status',
    requestId: 12,
    queuedCount: 1,
    targetCount: ROOM_CAPACITY,
    remainingMs: 14_000,
    maxWaitMs: 15_000,
  });

  // Advance to 14_950 ms (still queued, 50 ms left).
  h.advance(13_950);
  h.game.tick();
  assert.equal(solo.client.room, null);
  assert.equal(solo.messages.at(-1).type, 'queue_status');
  assert.equal(solo.messages.at(-1).remainingMs, 50);

  // At 15_000 ms, batch launches straight to joined + lobby_state (no remainingMs: 0 queue_status).
  const beforeLaunch = solo.messages.length;
  h.advance(50);
  h.game.tick();
  const launched = solo.messages.slice(beforeLaunch);
  assert.deepEqual(launched.map(m => m.type), ['joined', 'lobby_state']);
  assert.equal(launched[0].requestId, 12);
  assert.equal(launched[1].seatCount, 1);
  assert.equal(launched[1].maxSeats, ROOM_CAPACITY);
  assert.equal(launched[1].countdownMs, 5_000);
  assert.equal(launched[1].hostPlayerId, launched[0].playerId);
  assert.equal(launched[1].squadMembers[0].ready, false);
  assert.equal(launched[1].squadMembers[0].character, 'knight');

  // Cancel after match formed returns INVALID_ACTION.
  h.game.handle(solo.client, { type: 'cancel_matchmaking' });
  assert.equal(solo.messages.at(-1).code, 'INVALID_ACTION');

  // Never send client_ready: true; fixed 5s countdown starts match unconditionally at t = 20_000 ms.
  h.advance(4_950);
  h.game.tick();
  assert.equal(solo.client.room.phase, 'lobby');
  assert.equal(solo.messages.at(-1).countdownMs, 50);

  h.advance(50);
  h.game.tick();
  assert.equal(solo.client.room.phase, 'playing');
  const startMsg = solo.messages.find(m => m.type === 'match_start');
  const snap0 = solo.messages.find(m => m.type === 'snapshot' && m.tick === 0);
  assert.ok(startMsg);
  assert.ok(snap0);
  assert.equal(startMsg.roster.length, MAX_SEATS);
  const humanRoster = startMsg.roster.find(p => p.playerId === launched[0].playerId);
  assert.equal(humanRoster.character, 'knight');
  assert.equal(startMsg.roster.filter(p => p.squadId === launched[0].squadId).length, SQUAD_SIZE,
    'human squad is completed with 2 bots');
  assert.equal(new Set(startMsg.roster.map(p => p.squadId)).size, MAX_SEATS / SQUAD_SIZE);

  // Verify event log records matchmaking join and matchmaking match_start.
  const joinEvent = h.events.find(e => e.type === 'join' && e.roomId === launched[0].roomId);
  assert.equal(joinEvent.matchmaking, true);
  assert.equal(joinEvent.playerId, launched[0].playerId);

  const matchStartEvent = h.events.find(e => e.type === 'match_start' && e.matchId === startMsg.matchId);
  assert.equal(matchStartEvent.reason, 'matchmaking');
  assert.equal(matchStartEvent.humans, 1);
  assert.equal(matchStartEvent.bots, 98);
  const humanParticipant = matchStartEvent.participants.find(p => p.playerId === launched[0].playerId);
  assert.equal(humanParticipant.lobbyMs, 5_000);
});

test('joining does not reset deadline, updates coalesce per tick with per-recipient requestId, and seating is FIFO with unique names', () => {
  const h = createUnitHarness();
  const [a, b, c, d] = [h.connect(), h.connect(), h.connect(), h.connect()];

  // A enters at t = 0.
  h.game.handle(a.client, { type: 'find_match', requestId: 10, displayName: 'Alex' });
  assert.equal(a.messages.length, 1);
  assert.equal(a.messages[0].requestId, 10);
  assert.equal(a.messages[0].queuedCount, 1);
  assert.equal(a.messages[0].remainingMs, 15_000);

  // B, C, D enter at t = 4_000, 4_010, 4_020 (all within the same tick before tick() runs).
  h.advance(4_000);
  h.game.handle(b.client, { type: 'find_match', requestId: 20, displayName: 'alex' });
  assert.deepEqual(b.messages.at(-1), {
    type: 'queue_status', requestId: 20, queuedCount: 2, targetCount: ROOM_CAPACITY, remainingMs: 11_000, maxWaitMs: 15_000,
  });

  h.advance(10);
  h.game.handle(c.client, { type: 'find_match', requestId: 30, displayName: 'Charlie' });
  assert.equal(c.messages.at(-1).queuedCount, 3);
  assert.equal(c.messages.at(-1).remainingMs, 10_990);

  h.advance(10);
  h.game.handle(d.client, { type: 'find_match', requestId: 40, displayName: 'Dana' });
  assert.equal(d.messages.at(-1).queuedCount, 4);
  assert.equal(d.messages.at(-1).remainingMs, 10_980);

  // A has not been spammed yet; one tick coalesces B+C+D into one update for A and one for B/C, none for D.
  assert.equal(a.messages.length, 1);
  h.advance(30); // t = 4_050
  h.game.tick();

  assert.equal(a.messages.length, 2, 'A receives one coalesced queue_status update');
  assert.deepEqual(a.messages.at(-1), {
    type: 'queue_status', requestId: 10, queuedCount: 4, targetCount: ROOM_CAPACITY, remainingMs: 10_950, maxWaitMs: 15_000,
  });
  assert.equal(b.messages.at(-1).requestId, 20);
  assert.equal(b.messages.at(-1).queuedCount, 4);
  assert.equal(c.messages.at(-1).requestId, 30);
  assert.equal(c.messages.at(-1).queuedCount, 4);
  assert.equal(d.messages.length, 1, 'D already received queuedCount 4 in the same displayed second');

  // Deadline remains 15_000 ms (A's queuedAt + 15_000), not extended by B/C/D.
  h.advance(10_950); // t = 15_000
  h.game.tick();

  const joined = [a, b, c, d].map(p => p.messages.find(m => m.type === 'joined'));
  assert.deepEqual(joined.map(j => j.requestId), [10, 20, 30, 40]);
  assert.equal(new Set(joined.map(j => j.roomId)).size, 1);

  // FIFO squad seating: A, B, C in Squad 1; D in Squad 2; host is A.
  assert.equal(joined[0].squadId, joined[1].squadId);
  assert.equal(joined[1].squadId, joined[2].squadId);
  assert.notEqual(joined[3].squadId, joined[0].squadId);

  const lobby = a.messages.find(m => m.type === 'lobby_state');
  assert.equal(lobby.hostPlayerId, joined[0].playerId);
  assert.equal(lobby.seatCount, 4);
  assert.deepEqual(lobby.squads[0].members.map(m => m.displayName), ['Alex', 'alex (2)', 'Charlie']);
  assert.deepEqual(lobby.squads[1].members.map(m => m.displayName), ['Dana']);
});

test('queue launches immediately upon reaching roomCapacity without waiting for timer', () => {
  const h = createUnitHarness({ roomCapacity: 4 });
  const players = Array.from({ length: 5 }, () => h.connect());

  for (let i = 0; i < 3; i++) {
    h.game.handle(players[i].client, { type: 'find_match', requestId: i + 1, displayName: `P${i + 1}` });
    assert.equal(players[i].messages.at(-1).type, 'queue_status');
    assert.equal(players[i].messages.at(-1).queuedCount, i + 1);
    assert.equal(players[i].messages.at(-1).targetCount, 4);
  }

  // 4th player triggers immediate launch at t = 0 with no intermediate queue_status for the 4th player.
  h.game.handle(players[3].client, { type: 'find_match', requestId: 4, displayName: 'P4' });
  assert.deepEqual(players[3].messages.map(m => m.type), ['joined', 'lobby_state']);
  assert.equal(players[3].messages[0].requestId, 4);

  const firstRoomId = players[0].messages.find(m => m.type === 'joined').roomId;
  for (let i = 0; i < 4; i++) {
    const j = players[i].messages.find(m => m.type === 'joined');
    assert.equal(j.roomId, firstRoomId);
    assert.equal(j.requestId, i + 1);
    const l = players[i].messages.find(m => m.type === 'lobby_state');
    assert.equal(l.seatCount, 4);
    assert.equal(l.countdownMs, 5_000);
  }
  assert.equal(h.game.matchmakingQueue.length, 0);

  // 5th player enters a fresh queue batch with full 15s wait.
  h.advance(100);
  h.game.handle(players[4].client, { type: 'find_match', requestId: 5, displayName: 'P5' });
  assert.deepEqual(players[4].messages, [{
    type: 'queue_status', requestId: 5, queuedCount: 1, targetCount: 4, remainingMs: 15_000, maxWaitMs: 15_000,
  }]);
});

test('oldest player cancelling or disconnecting recalculates deadline and launches immediately if next oldest already expired', () => {
  // Case 1: Oldest cancels; deadline recalculates to next oldest's queuedAt + 15_000.
  const h1 = createUnitHarness();
  const a = h1.connect();
  const b = h1.connect();
  h1.game.handle(a.client, { type: 'find_match', requestId: 1, displayName: 'A' });
  h1.advance(5_000);
  h1.game.handle(b.client, { type: 'find_match', requestId: 2, displayName: 'B' });
  assert.equal(b.messages.at(-1).remainingMs, 10_000);

  h1.advance(5_000); // t = 10_000
  h1.game.handle(a.client, { type: 'cancel_matchmaking' });
  assert.deepEqual(a.messages.at(-1), { type: 'matchmaking_cancelled', requestId: 1 });

  h1.game.tick();
  assert.deepEqual(b.messages.at(-1), {
    type: 'queue_status', requestId: 2, queuedCount: 1, targetCount: ROOM_CAPACITY, remainingMs: 10_000, maxWaitMs: 15_000,
  });

  // At t = 15_000 (A's old deadline), B is still waiting (5_000 ms left).
  h1.advance(5_000);
  h1.game.tick();
  assert.equal(b.client.room, null);
  assert.equal(b.messages.at(-1).remainingMs, 5_000);

  // At t = 20_000 (B's queuedAt 5_000 + 15_000), B launches.
  h1.advance(5_000);
  h1.game.tick();
  assert.equal(b.messages.find(m => m.type === 'joined').requestId, 2);

  // Case 2: Oldest disconnects without sending matchmaking_cancelled; next oldest already waited 15s and launches immediately.
  const h2 = createUnitHarness();
  const c = h2.connect();
  const d = h2.connect();
  h2.game.handle(c.client, { type: 'find_match', requestId: 1, displayName: 'C' });
  h2.game.handle(d.client, { type: 'find_match', requestId: 2, displayName: 'D' });
  h2.advance(15_000);
  h2.game.disconnect(c.client);
  assert.ok(!c.messages.some(m => m.type === 'matchmaking_cancelled'));
  assert.equal(d.messages.find(m => m.type === 'joined')?.requestId, 2);
  assert.equal(d.client.room.members.size, 1);

  // Case 3: Last queued player disconnects; queue empties cleanly and subsequent ticks do nothing.
  const h3 = createUnitHarness();
  const e = h3.connect();
  h3.game.handle(e.client, { type: 'find_match', requestId: 1, displayName: 'E' });
  h3.game.disconnect(e.client);
  assert.equal(h3.game.matchmakingQueue.length, 0);
  h3.advance(20_000);
  h3.game.tick();
  assert.equal(h3.game.rooms.size, 0);
});

test('matchmade lobby countdown is fixed across client_ready false, departures, switch_squad, and join_room reconnects', () => {
  const h = createUnitHarness({ roomCapacity: 4 });
  const [a, b, c] = [h.connect(), h.connect(), h.connect()];

  for (const [i, p] of [a, b, c].entries()) {
    h.game.handle(p.client, { type: 'find_match', requestId: i + 1, displayName: `P${i + 1}` });
  }
  h.advance(15_000);
  h.game.tick();
  const room = a.client.room;
  const fixedDeadline = room.countdownEndsAt;
  assert.equal(fixedDeadline, 20_000);

  // B readies up, then withdraws readiness; countdownEndsAt is unchanged.
  h.advance(1_000); // t = 16_000
  h.game.handle(b.client, { type: 'client_ready', ready: true });
  h.game.tick();
  h.game.handle(b.client, { type: 'client_ready', ready: false });
  assert.equal(room.countdownEndsAt, fixedDeadline);
  h.game.tick();
  assert.equal(b.messages.at(-1).countdownMs, 4_000);

  // C switches to an empty squad inside the matchmade lobby.
  const emptySquadId = [...room.squads].find(([, members]) => members.size === 0)[0];
  h.game.handle(c.client, { type: 'switch_squad', squadId: emptySquadId });
  h.game.tick();
  assert.equal(c.client.player.squadId, emptySquadId);
  assert.equal(room.countdownEndsAt, fixedDeadline);

  // Host A leaves: seat releases immediately, B becomes host, countdownEndsAt is unchanged.
  h.advance(1_000); // t = 17_000
  const aSquadId = a.client.player.squadId;
  h.game.disconnect(a.client);
  assert.equal(room.countdownEndsAt, fixedDeadline);
  h.game.tick();
  const afterLeave = b.messages.at(-1);
  assert.equal(afterLeave.seatCount, 2);
  assert.equal(afterLeave.hostPlayerId, b.client.player.playerId);
  assert.equal(afterLeave.countdownMs, 3_000);

  // A reconnects via join_room(inviteCode, displayName, squadId) and reclaims their squad without resetting countdown.
  h.advance(1_000); // t = 18_000
  const aReconnected = h.connect();
  h.game.handle(aReconnected.client, {
    type: 'join_room',
    requestId: 99,
    inviteCode: room.inviteCode,
    displayName: 'P1',
    squadId: aSquadId,
  });
  const rejoined = aReconnected.messages.find(m => m.type === 'joined');
  assert.equal(rejoined.roomId, room.roomId);
  assert.equal(rejoined.squadId, aSquadId);
  assert.equal(room.countdownEndsAt, fixedDeadline);
  h.game.tick();
  assert.equal(aReconnected.messages.at(-1).countdownMs, 2_000);

  // At t = 20_000 (exact fixed deadline), match starts unconditionally even though nobody is ready.
  h.advance(2_000);
  h.game.tick();
  assert.equal(room.phase, 'playing');
  for (const p of [b, c, aReconnected]) {
    assert.ok(p.messages.some(m => m.type === 'match_start'));
  }
});

test('matchmade lobby host can start early once everyone is ready, and empty matchmade lobby is discarded', () => {
  // Early start by host when everyone is ready.
  const h1 = createUnitHarness();
  const a = h1.connect();
  const b = h1.connect();
  h1.game.handle(a.client, { type: 'find_match', requestId: 1, displayName: 'A' });
  h1.game.handle(b.client, { type: 'find_match', requestId: 2, displayName: 'B' });
  h1.advance(15_000);
  h1.game.tick();

  // Host cannot start while someone is unready; non-host cannot start even when ready.
  h1.game.handle(a.client, { type: 'client_ready', ready: true });
  h1.game.handle(a.client, { type: 'start_match' });
  assert.equal(a.messages.at(-1).code, 'INVALID_ACTION');

  h1.game.handle(b.client, { type: 'client_ready', ready: true });
  h1.game.handle(b.client, { type: 'start_match' });
  assert.equal(b.messages.at(-1).code, 'INVALID_ACTION');

  // Host starts early before the 5s countdown expires.
  h1.advance(500);
  h1.game.handle(a.client, { type: 'start_match' });
  h1.game.tick();
  assert.equal(a.client.room.phase, 'playing');
  const startEvent = h1.events.find(e => e.type === 'match_start');
  assert.equal(startEvent.reason, 'matchmaking');

  // Empty matchmade lobby is discarded without starting.
  const h2 = createUnitHarness();
  const c = h2.connect();
  h2.game.handle(c.client, { type: 'find_match', requestId: 1, displayName: 'C' });
  h2.advance(15_000);
  h2.game.tick();
  assert.equal(h2.game.rooms.size, 1);
  h2.game.disconnect(c.client);
  assert.equal(h2.game.rooms.size, 0);
  h2.advance(10_000);
  h2.game.tick();
  assert.equal(h2.events.filter(e => e.type === 'match_start').length, 0);
});

test('matchmade lobbies are isolated from private and play_again lobbies, and play_again works after a matchmade match', () => {
  const h = createUnitHarness();

  // 1. Open private lobby exists; matchmaking player does NOT join it.
  const priv = h.connect();
  h.game.handle(priv.client, { type: 'create_room', requestId: 1, displayName: 'PrivateHost' });
  const privRoom = priv.client.room;

  // 2. Start a private match and knock out a player to open a play_again lobby.
  const paHost = h.connect();
  h.game.handle(paHost.client, { type: 'create_room', requestId: 1, displayName: 'PAHost' });
  h.game.handle(paHost.client, { type: 'client_ready', ready: true });
  h.game.handle(paHost.client, { type: 'start_match' });
  h.game.tick();
  paHost.client.player.hp = 0;
  h.game.handle(paHost.client, { type: 'play_again', requestId: 2 });
  const paLobby = paHost.client.room;
  assert.equal(paLobby.playAgain, true);
  assert.equal(paLobby.matchmaking, false);

  // 3. Matchmaking player launches into a third, separate lobby.
  const mm = h.connect();
  h.game.handle(mm.client, { type: 'find_match', requestId: 1, displayName: 'MMPlayer', character: 'knight' });
  h.advance(15_000);
  h.game.tick();
  const mmLobby = mm.client.room;
  assert.equal(mmLobby.matchmaking, true);
  assert.equal(mmLobby.playAgain, false);
  assert.notEqual(mmLobby.roomId, privRoom.roomId);
  assert.notEqual(mmLobby.roomId, paLobby.roomId);

  // 4. Another player pressing play_again joins paLobby (not mmLobby).
  const pa2 = h.connect();
  h.game.handle(pa2.client, { type: 'create_room', requestId: 1, displayName: 'PA2' });
  h.game.handle(pa2.client, { type: 'client_ready', ready: true });
  h.game.handle(pa2.client, { type: 'start_match' });
  h.game.tick();
  pa2.client.player.hp = 0;
  h.game.handle(pa2.client, { type: 'play_again', requestId: 2 });
  assert.equal(pa2.client.room.roomId, paLobby.roomId);

  // 5. After mmLobby starts and mm is knocked out, mm can use play_again on the same connection.
  h.advance(5_000);
  h.game.tick();
  assert.equal(mmLobby.phase, 'playing');
  mm.client.player.hp = 0;
  h.game.handle(mm.client, { type: 'play_again', requestId: 3 });
  const mmNextJoined = mm.messages.find(m => m.type === 'joined' && m.requestId === 3);
  assert.ok(mmNextJoined);
  assert.equal(mm.client.room.playAgain, true);
  assert.equal(mm.client.room.matchmaking, false);
  assert.equal(mm.client.player.chosenCharacter, 'knight');
});

test('matchmade matches honor admin botFillEnabled and maxBots settings', () => {
  const h = createUnitHarness();
  assert.equal(h.game.configure({ botFillEnabled: false }), true);
  const a = h.connect();
  h.game.handle(a.client, { type: 'find_match', requestId: 1, displayName: 'SoloNoBots' });
  h.advance(15_000);
  h.game.tick();
  h.advance(5_000);
  h.game.tick();
  const startA = a.messages.find(m => m.type === 'match_start');
  assert.equal(startA.roster.length, 1);

  assert.equal(h.game.configure({ botFillEnabled: true, maxBots: 5 }), true);
  const b = h.connect();
  h.game.handle(b.client, { type: 'find_match', requestId: 1, displayName: 'SoloFiveBots' });
  h.advance(15_000);
  h.game.tick();
  h.advance(5_000);
  h.game.tick();
  const startB = b.messages.find(m => m.type === 'match_start');
  assert.equal(startB.roster.length, 6);
});

test('WebSocket admission timeout is paused while queued and re-armed on cancel_matchmaking', async t => {
  const { connect } = await fixture(t, {
    admissionMs: 120,
    matchmakingWaitMs: 5_000,
    matchmakingLobbyCountdownMs: 5_000,
  });

  // Entering the queue satisfies admission so the connection stays open well past admissionMs.
  const a = await connect();
  a.send({ type: 'find_match', requestId: 1, displayName: 'Patient' });
  await a.wait(m => m.type === 'queue_status' && m.requestId === 1);
  await new Promise(resolve => setTimeout(resolve, 250));
  assert.equal(a.socket.readyState, WebSocket.OPEN);

  // Cancelling without closing re-arms the admission timer and closes with 1008 if idle.
  const closed = once(a.socket, 'close');
  a.send({ type: 'cancel_matchmaking' });
  await a.wait(m => m.type === 'matchmaking_cancelled' && m.requestId === 1);
  assert.equal((await closed)[0], 1008);

  // Cancelling and re-queueing before admissionMs expires keeps the socket open.
  const b = await connect();
  b.send({ type: 'find_match', requestId: 1, displayName: 'Requeue' });
  await b.wait(m => m.type === 'queue_status' && m.requestId === 1);
  b.send({ type: 'cancel_matchmaking' });
  await b.wait(m => m.type === 'matchmaking_cancelled' && m.requestId === 1);
  b.send({ type: 'find_match', requestId: 2, displayName: 'Requeue' });
  await b.wait(m => m.type === 'queue_status' && m.requestId === 2);
  await new Promise(resolve => setTimeout(resolve, 250));
  assert.equal(b.socket.readyState, WebSocket.OPEN);
});

test('real WebSockets queue, match via timer or full capacity, and play a 99-player match', async t => {
  const { connect } = await fixture(t, {
    roomCapacity: 4,
    matchmakingWaitMs: 200,
    matchmakingLobbyCountdownMs: 150,
    startCountdownMs: 0,
  });

  // 1. Timer expiry with 2 players (one never sends client_ready) starts a 99-player match.
  const a = await connect();
  const b = await connect();
  a.send({ type: 'find_match', requestId: 1, displayName: 'Alice' });
  b.send({ type: 'find_match', requestId: 2, displayName: 'Bob' });
  await a.wait(m => m.type === 'queue_status' && m.queuedCount === 2);
  const [aJoined, bJoined] = await Promise.all([
    a.wait(m => m.type === 'joined' && m.requestId === 1),
    b.wait(m => m.type === 'joined' && m.requestId === 2),
  ]);
  assert.equal(aJoined.roomId, bJoined.roomId);
  assert.equal(aJoined.squadId, bJoined.squadId);

  // Only A readies up; B stays unready; match still starts when the fixed countdown expires.
  a.send({ type: 'client_ready', ready: true });
  const [aStart, bStart] = await Promise.all([
    a.wait(m => m.type === 'match_start'),
    b.wait(m => m.type === 'match_start'),
  ]);
  assert.equal(aStart.matchId, bStart.matchId);
  assert.equal(aStart.roster.length, MAX_SEATS);
  const aSnap = await a.wait(m => m.type === 'snapshot' && m.matchId === aStart.matchId && m.tick === 0);
  assert.equal(aSnap.players.length, MAX_SEATS);

  // 2. Full capacity (4 players) launches immediately without waiting for matchmakingWaitMs.
  const { connect: connectSlowTimer } = await fixture(t, {
    roomCapacity: 4,
    matchmakingWaitMs: 30_000,
    matchmakingLobbyCountdownMs: 150,
    startCountdownMs: 0,
  });
  const squad = await Promise.all(Array.from({ length: 4 }, () => connectSlowTimer()));
  for (const [i, client] of squad.entries()) {
    client.send({ type: 'find_match', requestId: i + 10, displayName: `Full${i + 1}` });
  }
  const joinedAll = await Promise.all(squad.map((client, i) =>
    client.wait(m => m.type === 'joined' && m.requestId === i + 10)
  ));
  assert.equal(new Set(joinedAll.map(j => j.roomId)).size, 1);
  assert.equal(new Set(joinedAll.map(j => j.squadId)).size, 2);
  const startsAll = await Promise.all(squad.map(client => client.wait(m => m.type === 'match_start')));
  assert.equal(new Set(startsAll.map(s => s.matchId)).size, 1);
  assert.equal(startsAll[0].roster.length, MAX_SEATS);
});

test('backpressure while queued disconnects the slow client cleanly without disrupting remaining queued players', async t => {
  const peers = [];
  const emit = WebSocketServer.prototype.emit;
  t.mock.method(WebSocketServer.prototype, 'emit', function (event, ...args) {
    if (event === 'connection') peers.push(args[0]);
    return emit.call(this, event, ...args);
  });

  const { server, connect } = await fixture(t, {
    maxBuffered: 1024,
    matchmakingWaitMs: 10_000,
    matchmakingLobbyCountdownMs: 150,
  });
  const a = await connect();
  const b = await connect();
  a.send({ type: 'find_match', requestId: 1, displayName: 'Slow' });
  await a.wait(m => m.type === 'queue_status' && m.queuedCount === 1);

  const aClosed = once(a.socket, 'close');
  Object.defineProperty(peers[0], 'bufferedAmount', { get: () => 1025 });

  // B joining triggers a coalesced queue_status broadcast to A on the next tick, hitting A's buffer limit.
  b.send({ type: 'find_match', requestId: 2, displayName: 'Healthy' });
  assert.equal((await aClosed)[0], 4002);
  await b.wait(m => m.type === 'queue_status' && m.queuedCount === 1);
  assert.equal(server.game.matchmakingQueue.length, 1);
  assert.equal(b.socket.readyState, WebSocket.OPEN);
});

test('99 players fill the default matchmaking room into 33 full squads and start one 99-player match', async t => {
  const { connect } = await fixture(t, {
    matchmakingWaitMs: 30_000,
    matchmakingLobbyCountdownMs: 150,
    startCountdownMs: 0,
  });
  const clients = await Promise.all(Array.from({ length: ROOM_CAPACITY }, () => connect()));
  for (const [i, client] of clients.entries()) {
    client.send({ type: 'find_match', requestId: 1, displayName: `M${i + 1}` });
  }
  const joined = await Promise.all(clients.map(client => client.wait(m => m.type === 'joined')));
  assert.equal(new Set(joined.map(j => j.roomId)).size, 1);
  const squadIds = [...new Set(joined.map(j => j.squadId))];
  assert.equal(squadIds.length, ROOM_CAPACITY / SQUAD_SIZE);

  const starts = await Promise.all(clients.map(client => client.wait(m => m.type === 'match_start')));
  assert.equal(new Set(starts.map(s => s.matchId)).size, 1);
  assert.equal(starts[0].roster.length, MAX_SEATS);
});
