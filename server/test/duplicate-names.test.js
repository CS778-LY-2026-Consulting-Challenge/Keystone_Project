import test from 'node:test';
import assert from 'node:assert/strict';
import { Game } from '../src/game.js';
import { getMap } from '../src/maps.js';
import { decode } from '../src/protocol.js';
import { MAX_DISPLAY_NAME_LENGTH, uniqueDisplayName } from '../src/roster.js';
import { fixture } from '../test-support/websocket.js';

function makeClient(game) {
  const messages = [];
  const client = game.connect((type, fields) => messages.push({ type, ...fields }));
  return { client, messages };
}

test('uniqueDisplayName disambiguates duplicates case-insensitively within 24 Unicode code points', () => {
  assert.equal(uniqueDisplayName('Alice', []), 'Alice');
  assert.equal(uniqueDisplayName('Alice', ['Bob']), 'Alice');
  assert.equal(uniqueDisplayName('Alice', ['Alice']), 'Alice (2)');
  assert.equal(uniqueDisplayName('alice', ['Alice']), 'alice (2)');
  assert.equal(uniqueDisplayName('Alice', ['Alice', 'Alice (2)']), 'Alice (3)');
  assert.equal(uniqueDisplayName('Alice', ['Alice', 'ALICE (2)']), 'Alice (3)');

  const maxAscii = 'A'.repeat(MAX_DISPLAY_NAME_LENGTH);
  const secondAscii = uniqueDisplayName(maxAscii, [maxAscii]);
  assert.equal(secondAscii, `${'A'.repeat(20)} (2)`);
  assert.equal(Array.from(secondAscii).length, MAX_DISPLAY_NAME_LENGTH);

  const taken = [maxAscii, ...Array.from({ length: 8 }, (_, i) => `${'A'.repeat(20)} (${i + 2})`)];
  const tenthAscii = uniqueDisplayName(maxAscii, taken);
  assert.equal(tenthAscii, `${'A'.repeat(19)} (10)`);
  assert.equal(Array.from(tenthAscii).length, MAX_DISPLAY_NAME_LENGTH);

  // Truncation before a space should not leave a double space before the suffix.
  const spaced = '1234567890123456789 1234';
  assert.equal(Array.from(spaced).length, MAX_DISPLAY_NAME_LENGTH);
  assert.equal(uniqueDisplayName(spaced, [spaced]), '1234567890123456789 (2)');

  // Multi-byte Unicode code points must not be split in half.
  const maxEmoji = '😀'.repeat(MAX_DISPLAY_NAME_LENGTH);
  const secondEmoji = uniqueDisplayName(maxEmoji, [maxEmoji]);
  assert.equal(secondEmoji, `${'😀'.repeat(20)} (2)`);
  assert.equal(Array.from(secondEmoji).length, MAX_DISPLAY_NAME_LENGTH);
  const decoded = decode(Buffer.from(JSON.stringify({ v: 0, type: 'create_room', requestId: 1, displayName: secondEmoji })));
  assert.equal(decoded.error, undefined);
  assert.equal(decoded.message.displayName, secondEmoji);
});

test('duplicate names are unique in the lobby and roster and stay out of events', () => {
  const events = [];
  const game = new Game({ startCountdownMs: 0, onEvent: event => events.push(event) });
  const a = makeClient(game);
  const b = makeClient(game);
  const c = makeClient(game);

  game.handle(a.client, { type: 'create_room', requestId: 1, displayName: 'Alice' });
  const code = a.client.room.inviteCode;
  game.handle(b.client, { type: 'join_room', requestId: 1, inviteCode: code, displayName: 'Alice' });
  game.handle(c.client, { type: 'join_room', requestId: 1, inviteCode: code, displayName: 'ALICE' });
  game.tick();

  const lobby = a.messages.filter(m => m.type === 'lobby_state').at(-1);
  assert.deepEqual(lobby.squadMembers.map(m => m.displayName), ['Alice', 'Alice (2)', 'ALICE (3)']);
  assert.deepEqual(lobby.squads[0].members.map(m => m.displayName), ['Alice', 'Alice (2)', 'ALICE (3)']);
  for (const member of lobby.squadMembers) {
    assert.equal('requestedDisplayName' in member, false);
  }

  // Leaving frees the disambiguated slot for the next joiner with the same base name.
  game.disconnect(b.client);
  game.tick();
  const d = makeClient(game);
  game.handle(d.client, { type: 'join_room', requestId: 1, inviteCode: code, displayName: 'Alice' });
  game.tick();
  const updatedLobby = a.messages.filter(m => m.type === 'lobby_state').at(-1);
  assert.deepEqual(updatedLobby.squadMembers.map(m => m.displayName), ['Alice', 'ALICE (3)', 'Alice (2)']);

  // Starting the match produces 99 case-insensitively unique names across humans and bots.
  for (const member of [a, c, d]) game.handle(member.client, { type: 'client_ready', ready: true });
  game.handle(a.client, { type: 'start_match' });
  game.tick();

  const start = a.messages.find(m => m.type === 'match_start');
  assert.ok(start);
  assert.equal(start.roster.length, 99);
  const lowerNames = start.roster.map(p => p.displayName.toLowerCase());
  assert.equal(new Set(lowerNames).size, 99, 'every player in the match roster must have a unique name');
  for (const entry of start.roster) {
    assert.equal('requestedDisplayName' in entry, false);
  }

  const joinedIds = events.filter(e => e.type === 'join').map(e => e.playerId);
  assert.deepEqual(joinedIds, [a, b, c, d].map(member => member.client.player.playerId));
  assert.doesNotMatch(JSON.stringify(events), /alice|displayName/i);
});

test('play_again disambiguates collisions across rooms and restores the base name when free', () => {
  const game = new Game({ startCountdownMs: 0, countdownMs: 5000, playAgainCountdownMs: 5000 });
  const a1 = makeClient(game);
  const a2 = makeClient(game);
  const other = makeClient(game);

  // Room 1 has two Alices ("Alice" and "Alice (2)"); Room 2 has one "Alice".
  game.handle(a1.client, { type: 'create_room', requestId: 1, displayName: 'Alice' });
  game.handle(a2.client, { type: 'join_room', requestId: 1, inviteCode: a1.client.room.inviteCode, displayName: 'Alice' });
  game.handle(other.client, { type: 'create_room', requestId: 1, displayName: 'Alice' });
  for (const p of [a1, a2, other]) game.handle(p.client, { type: 'client_ready', ready: true });
  game.handle(a1.client, { type: 'start_match' });
  game.handle(other.client, { type: 'start_match' });
  game.tick();

  assert.equal(a1.client.player.displayName, 'Alice');
  assert.equal(a2.client.player.displayName, 'Alice (2)');
  assert.equal(other.client.player.displayName, 'Alice');

  // Knock out a2 and other so they can play_again into the same play-again lobby.
  a2.client.player.hp = 0;
  other.client.player.hp = 0;

  // a2 enters the empty play-again lobby first and reclaims their requested base name "Alice".
  game.handle(a2.client, { type: 'play_again', requestId: 2 });
  assert.equal(a2.client.player.displayName, 'Alice');

  // other ("Alice" from Room 2) joins the same play-again lobby and gets disambiguated to "Alice (2)".
  game.handle(other.client, { type: 'play_again', requestId: 2 });
  assert.equal(other.client.room, a2.client.room);
  assert.equal(other.client.player.displayName, 'Alice (2)');
});

test('two duplicate-name players complete a full WebSocket match without errors', { timeout: 15_000 }, async t => {
  let clock;
  t.after(() => clearTimeout(clock));

  const { server, connect } = await fixture(t, {
    map: getMap('island'),
    collapseStartMs: 5_000,
    collapseIntervalMs: 5_000,
    matchDurationMs: 45_000,
    startCountdownMs: 0,
    autoTick: false
  });

  function advanceClock() {
    for (let i = 0; i < 5; i++) server.tick();
    clock = setTimeout(advanceClock, 1);
  }
  clock = setTimeout(advanceClock, 1);

  const a = await connect({ ghostDeadline: true });
  const b = await connect({ ghostDeadline: true });
  a.send({ type: 'create_room', requestId: 1, displayName: 'Player' });
  const aJoined = await a.wait(m => m.type === 'joined', 'host joined');
  b.send({ type: 'join_room', requestId: 1, inviteCode: aJoined.inviteCode, displayName: '  Player  ' });
  const bJoined = await b.wait(m => m.type === 'joined', 'guest joined');
  assert.notEqual(aJoined.playerId, bJoined.playerId);

  const lobby = await a.wait(m => m.type === 'lobby_state' && m.seatCount === 2, 'two players in lobby');
  assert.deepEqual(lobby.squadMembers.map(m => m.displayName), ['Player', 'Player (2)']);

  a.send({ type: 'client_ready', ready: true });
  b.send({ type: 'client_ready', ready: true });
  await a.wait(m => m.type === 'lobby_state' && m.squadMembers.length === 2 && m.squadMembers.every(p => p.ready));
  a.send({ type: 'start_match' });

  const [aStart, bStart] = await Promise.all([
    a.wait(m => m.type === 'match_start', 'host match_start'),
    b.wait(m => m.type === 'match_start', 'guest match_start')
  ]);
  assert.equal(aStart.matchId, bStart.matchId);
  assert.equal(aStart.roster.length, 99);
  assert.equal(aStart.roster.find(p => p.playerId === aJoined.playerId).displayName, 'Player');
  assert.equal(aStart.roster.find(p => p.playerId === bJoined.playerId).displayName, 'Player (2)');
  assert.equal(new Set(aStart.roster.map(p => p.displayName.toLowerCase())).size, 99);

  // Both duplicate-name players send movement and bomb input during the match.
  a.send({ type: 'input', seq: 1, move: 'right', placeBomb: true });
  b.send({ type: 'input', seq: 1, move: 'left', placeBomb: true });

  const isFinal = m => m.type === 'snapshot' && m.matchId === aStart.matchId && m.result;
  const [aFinal, bFinal] = await Promise.all([
    a.wait(isFinal, 'host final snapshot'),
    b.wait(isFinal, 'guest final snapshot')
  ]);
  assert.equal(aFinal.tick, bFinal.tick);
  assert.deepEqual(aFinal.result, bFinal.result);
  assert.ok(aFinal.ackSeq >= 1);
  assert.ok(bFinal.ackSeq >= 1);
  assert.deepEqual(a.messages.filter(m => m.type === 'error'), []);
  assert.deepEqual(b.messages.filter(m => m.type === 'error'), []);
});
