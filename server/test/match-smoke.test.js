import test from 'node:test';
import assert from 'node:assert/strict';
import { getMap } from '../src/maps.js';
import { fixture, joinPair, startPair } from '../test-support/websocket.js';

test('scripted players join by invite and receive the result of a bot match', { timeout: 15_000 }, async t => {
  let clock;
  t.after(() => clearTimeout(clock));

  const { server, connect } = await fixture(t, {
    map: getMap('island'),
    outerZoneOpenMs: 5_000,
    centerZoneOpenMs: 10_000,
    collapseStartMs: 5_000,
    collapseIntervalMs: 5_000,
    matchDurationMs: 45_000,
    autoTick: false
  });

  // Advance five game ticks at a time, yielding so both WebSockets can drain.
  function advanceClock() {
    for (let i = 0; i < 5; i++) server.tick();
    clock = setTimeout(advanceClock, 1);
  }
  clock = setTimeout(advanceClock, 1);

  const { a: host, b: client, joined: hostSeat, guest: clientSeat } = await joinPair(() => connect({ ghostDeadline: true }));
  assert.equal(clientSeat.roomId, hostSeat.roomId);
  assert.equal(clientSeat.squadId, hostSeat.squadId);
  assert.notEqual(clientSeat.playerId, hostSeat.playerId);

  const [hostSpawn, clientSpawn] = await startPair(host, client);
  const start = client.messages.find(m => m.type === 'match_start');
  assert.ok(start, 'client should receive match_start before its first snapshot');
  assert.equal(hostSpawn.matchId, start.matchId);
  assert.equal(clientSpawn.matchId, start.matchId);
  assert.equal(start.roster.length, 99);
  assert.equal(start.ghostPlayEndsAtMs, 0, 'a match shorter than one minute has no ghost play window');
  assert.equal(clientSpawn.players.length, 99);
  assert.ok(clientSpawn.players.some(p => p.playerId === clientSeat.playerId));
  const humans = new Set([hostSeat.playerId, clientSeat.playerId]);
  const botSpawns = new Map(clientSpawn.players
    .filter(p => !humans.has(p.playerId))
    .map(p => [p.playerId, p]));

  const isFinalSnapshot = m => m.type === 'snapshot' && m.matchId === start.matchId && m.result;
  const [hostFinal, clientFinal] = await Promise.all([host, client].map(
    peer => peer.wait(isFinalSnapshot, 'final match snapshot')
  ));
  assert.equal(hostFinal.tick, clientFinal.tick);
  assert.deepEqual(hostFinal.result, clientFinal.result);
  assert.ok(clientFinal.tick > clientSpawn.tick);
  assert.ok(clientFinal.elapsedMs <= start.matchDurationMs);
  assert.ok(['last_squad', 'all_eliminated', 'time_limit'].includes(clientFinal.result.reason));
  const { winnerSquadId } = clientFinal.result;
  assert.ok(winnerSquadId === null || start.roster.some(p => p.squadId === winnerSquadId));
  if (clientFinal.result.reason === 'time_limit') assert.equal(winnerSquadId, null);

  const botMoved = client.messages.some(m => m.type === 'snapshot' && m.matchId === start.matchId
    && !m.result && m.players.some(p => {
      const spawn = botSpawns.get(p.playerId);
      return spawn && (p.x !== spawn.x || p.y !== spawn.y);
    }));
  assert.ok(botMoved, 'at least one bot should move before the match ends');

  for (const peer of [host, client]) {
    assert.deepEqual(peer.messages.filter(m => m.type === 'error'), []);
    for (const { tiles, openMs } of start.zones) {
      const update = peer.messages.find(m => m.type === 'snapshot' && m.elapsedMs === openMs);
      const changes = new Map(update.tileChanges.map(({ x, y, tile }) => [y * start.map.width + x, tile]));
      assert.ok(tiles.every(i => start.map.tiles[i] === '#'));
      assert.ok(tiles.some(i => changes.get(i) === '.'), 'each unlock opens a path on both clients');
    }
  }
});
