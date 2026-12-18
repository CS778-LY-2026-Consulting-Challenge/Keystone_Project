import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { adminState } from '../src/admin.js';
import { EventLog } from '../src/event-log.js';
import { Game, HEAL_COOLDOWN_MS, TICK_RATE } from '../src/game.js';
import { decode } from '../src/protocol.js';

function match({ enabled = true, movementSpeed = 5, ghostControls = true, guestGhostDeadline = true,
  opponents = false, binary = false, ghostDelta = false, terrain, onEvent, matchDurationMs } = {}) {
  let now = 0;
  const map = { width: 100, height: 100, tiles: '.'.repeat(10_000), terrain };
  const game = new Game({ map, now: () => now, movementSpeed, onEvent, ...(matchDurationMs ? { matchDurationMs } : {}) });
  game.configureGhosts({ ghostsEnabled: enabled });
  const connect = (options) => {
    const messages = [];
    const client = game.connect((type, fields) => {
      if (!Buffer.isBuffer(fields)) messages.push({ type, ...fields });
    }, { shortGhostCooldown: true, ghostDeadline: true, ...options });
    return {
      client, messages,
      send: message => game.handle(client, message),
      last: type => messages.findLast(message => message.type === type)
    };
  };
  const first = connect({ ghostControls, binarySnapshots: binary, collapseSnapshots: binary, ghostDelta });
  const second = connect({ ghostControls: true, ghostDeadline: guestGhostDeadline });
  first.send({ type: 'create_room', displayName: 'First', requestId: 1 });
  const { room } = first.client;
  second.send({ type: 'join_room', displayName: 'Second', requestId: 1, inviteCode: room.inviteCode });
  if (opponents) second.send({ type: 'switch_squad', squadId: [...room.squads.keys()][1] });
  for (const player of [first, second]) player.send({ type: 'client_ready', ready: true });
  first.send({ type: 'start_match' });
  game.tick();
  room.botControllers.clear();
  for (const player of room.players) Object.assign(player, { x: 49, y: 49 });
  function knockOut(firstPlayer) {
    firstPlayer.client.player.hp = 0;
    firstPlayer.client.player.knockout = { cause: 'collapse', tick: room.tick };
    game.tick();
  }
  return { game, room, first, second, knockOut, connect, elapse: ms => { now += ms; } };
}

const choose = (player, choice) => player.send({ type: 'knockout_choice', choice });
const input = (player, seq, move = 'none', placeBomb = false) =>
  player.send({ type: 'input', seq, move, placeBomb });

test('playtest events come from resolved damage, knockouts, successful ghost bombs and departures', () => {
  const events = [];
  const { game, room, first, second } = match({ onEvent: event => events.push(event) });
  assert.deepEqual(events.map(event => event.type), ['join', 'join', 'match_start']);
  const start = events.at(-1);
  assert.equal(start.reason, 'lobby');
  assert.equal(start.settings.ghostBombCooldownMs, game.settings.ghostBombCooldownMs);
  assert.deepEqual([start.humans, start.bots], [2, 97]);
  const player = first.client.player;
  const detonate = () => {
    assert.ok(room.combat.placeBomb(player, room.tick));
    for (const bomb of room.combat.bombs.values()) bomb.detonateAtMs = 0;
    game.tick();
  };
  player.shield = true;
  player.hp = 1;
  detonate();
  assert.equal(events.filter(event => event.type === 'hit' && event.playerId === player.playerId).at(-1).damage, 0);
  player.invulnerableUntilMs = 0;
  detonate();
  const hit = events.find(event => event.type === 'hit' && event.playerId === player.playerId && event.damage === 1);
  const knockout = events.find(event => event.type === 'knockout' && event.playerId === player.playerId);
  assert.equal(hit.hp, 0);
  assert.equal(hit.ownerPlayerId, player.playerId);
  assert.equal(knockout.bombId, hit.bombId);
  assert.equal(knockout.tick, hit.tick);
  choose(first, 'ghost');
  input(first, 1, 'none', true);
  game.tick();
  input(first, 2, 'none', true);
  game.tick();
  const ghostBombs = events.filter(event => event.type === 'ghost_bomb');
  assert.equal(ghostBombs.length, 1);
  assert.equal(ghostBombs[0].playerId, player.playerId);
  assert.ok(ghostBombs[0].bombId > 0);
  assert.deepEqual(events.filter(e => e.type === 'ghost_choice').map(e => e.choice), ['ghost']);
  assert.deepEqual([knockout.x, knockout.y, knockout.survivalMs], [49, 49, knockout.tick * 50]);

  const survivor = second.client.player;
  Object.assign(survivor, { x: 1, y: 1 });
  room.tick = game.settings.collapseStartMs * TICK_RATE / 1000 - 1;
  game.tick();
  assert.equal(events.find(event => event.type === 'knockout' && event.playerId === survivor.playerId).cause, 'collapse');
  game.disconnect(first.client);
  game.disconnect(second.client);
  assert.deepEqual(events.slice(-3).map(event => event.type), ['leave', 'leave', 'match_end']);
  assert.equal(events.at(-1).reason, 'abandoned');
  assert.equal(events.at(-1).matchId, start.matchId);
  assert.equal(events.at(-1).winnerSquadId, null);
  assert.equal(events.at(-1).ghostMsByPlayer[player.playerId], 150);
  assert.equal(events.at(-1).ghostMsByPlayer[survivor.playerId], 0);
  assert.equal(events.at(-2).midMatch, true);
});

test('playtest log links anonymous participants, successful pickups and bounded client samples', () => {
  const events = [];
  const { game, room, first, elapse } = match({ onEvent: event => events.push(event) });
  const { player } = first.client;
  const { matchId, participants } = events.at(-1);
  assert.equal(participants.filter(p => p.playerKind === 'bot').length, 97);
  assert.ok(participants.some(p => p.playerId === player.playerId && p.playerKind === 'human'));
  assert.equal(first.last('match_start').clientSamples, true);
  player.x = 10;
  room.combat.tiles[player.y * 100 + player.x] = 'b';
  game.tick();
  game.tick();
  assert.deepEqual(events.filter(e => e.type === 'pickup').map(e => [e.playerId, e.powerUp]), [[player.playerId, 'b']]);

  const ping = { v: 0, type: 'sample_ping', matchId, sentMs: 123 };
  first.send(decode(JSON.stringify(ping)).message);
  assert.deepEqual(first.last('sample_pong'), { type: 'sample_pong', matchId, sentMs: 123 });
  const sample = { v: 0, type: 'client_sample', matchId, browser: 'edge', width: 1280, height: 720,
    pingMs: 54, fps: 60, displayName: 'First', playerId: 1, userAgent: 'Private' };
  for (const invalid of [{ browser: 'Private' }, { fps: -1 }, { pingMs: 1.5 }, { width: 0 }, { height: 32769 },
    { minFps: 1001 }, { lowFpsMs: -1 }, { maxSnapshotGapMs: 60001 }, { skippedTicks: 1.1 }, { snapshots: '10' },
    { sentMs: 0 }, { sentMs: '123' }]) {
    assert.ok(decode(JSON.stringify({ ...sample, ...invalid })).error);
  }
  const send = () => first.send(decode(JSON.stringify(sample)).message);
  first.send({ ...sample, matchId: 'stale' });
  send();
  send();
  elapse(5000);
  first.send({ ...ping, sentMs: 5123 });
  send();
  game.controlMatch(room, 'end');
  elapse(5000);
  send();
  const samples = events.filter(e => e.type === 'client_sample');
  assert.deepEqual(samples.map(e => [e.playerId, e.pingMs]), [[player.playerId, 54], [player.playerId, 54]]);
  assert.doesNotMatch(JSON.stringify(events), /First|Private|displayName|userAgent/);
});

test('client frame, socket and display metrics are independently optional, bounded and preserved in JSONL', async t => {
  const log = new EventLog(undefined, assert.fail);
  t.after(() => log.close());
  const { first, room, elapse } = match({ onEvent: (event, room) => log.record(event, room) });
  const sample = { v: 0, type: 'client_sample', matchId: room.matchId, browser: 'edge',
    width: 1280, height: 720, pingMs: 54, fps: 60 };
  const invalid = {
    maxFrameMs: [-1, 60001, 12.5], maxSnapshotsPerFrame: [-1, 60001, 12.5],
    maxSocketGapMs: [-1, 60001, 12.5], dpr: [0.249, 16.01, NaN, Infinity],
    canvasWidth: [0, 32769, 1.5], canvasHeight: [0, 32769, 1.5],
  };
  for (const [key, values] of Object.entries(invalid)) {
    for (const value of [...values, '12', true, false, null]) {
      const { error } = decode(JSON.stringify({ ...sample, [key]: value }));
      assert.equal(error?.code, 'INVALID_MESSAGE', key + '=' + value);
    }
  }
  const metrics = [{}, { maxFrameMs: 0 }, { maxSnapshotsPerFrame: 60000 },
    { maxFrameMs: 60000, maxSnapshotsPerFrame: 0 }, { maxSocketGapMs: 0 }, { dpr: 1.25 },
    { canvasWidth: 1 }, { canvasHeight: 1 }, { dpr: 0.25 },
    { maxSocketGapMs: 60000, dpr: 16, canvasWidth: 32768, canvasHeight: 32768 }];
  let sentMs = 1;
  for (const fields of metrics) {
    first.send({ type: 'sample_ping', matchId: room.matchId, sentMs: sentMs++ });
    const payload = { ...sample, ...fields };
    const { message } = decode(JSON.stringify(payload));
    assert.deepEqual(message, payload);
    first.send(message);
    elapse(5000);
  }
  await log.flush();
  const events = (await readFile(log.path, 'utf8')).trim().split('\n').map(JSON.parse);
  const samples = events.filter(e => e.type === 'client_sample');
  assert.equal(samples.length, metrics.length);
  for (const [i, fields] of metrics.entries()) {
    for (const key of Object.keys(invalid)) {
      assert.equal(samples[i][key], fields[key]);
    }
  }
});

test('a delayed pong does not discard the next sample or allow duplicate reports', () => {
  const events = [];
  const { first, room, elapse } = match({ onEvent: e => events.push(e) });
  const ping = sentMs => first.send({ type: 'sample_ping', matchId: room.matchId, sentMs });
  const report = (sentMs, snapshots) => first.send({ type: 'client_sample', matchId: room.matchId,
    sentMs, snapshots, browser: 'native', width: 1280, height: 720, pingMs: 50, fps: 60 });
  report(100, 0); // No ping yet.
  ping(100);
  elapse(1500);
  ping(1600); // Too early, must not replace the outstanding ping.
  report(100, 30);
  report(100, 31);
  elapse(3500);
  ping(5100);
  elapse(50);
  report(100, 32); // Stale report cannot consume the new pong.
  report(5100, 71);
  elapse(5000);
  report(5100, 72);
  assert.deepEqual(first.messages.filter(m => m.type === 'sample_pong').map(m => m.sentMs), [100, 5100]);
  assert.deepEqual(events.filter(e => e.type === 'client_sample').map(e => e.snapshots), [30, 71]);
});

test('the knockout choice is validated and an eligible spectator can become a ghost', () => {
  for (const choice of [undefined, 'leave', {}]) {
    const { error } = decode(JSON.stringify({ v: 0, type: 'knockout_choice', choice }));
    assert.equal(error.code, 'INVALID_MESSAGE');
  }
  const withTarget = { v: 0, type: 'knockout_choice', choice: 'ghost', targetPlayerId: 42 };
  assert.deepEqual(decode(JSON.stringify(withTarget)).message, withTarget);
  for (const payload of [{ targetPlayerId: 0 }, { targetPlayerId: '42' }, { choice: 'spectate' }]) {
    assert.equal(decode(JSON.stringify({ ...withTarget, ...payload })).error.code, 'INVALID_MESSAGE');
  }
  const { game, first, second, knockOut } = match();
  assert.equal(first.last('match_start').ghostControls, true);
  assert.deepEqual(first.last('ghost_state').players, []);
  choose(first, 'ghost');
  assert.equal(first.last('error').code, 'INVALID_ACTION');
  knockOut(first);
  const { player } = first.client;
  assert.deepEqual(second.last('ghost_state').players, [{ playerId: player.playerId, mode: 'choosing' }]);
  input(first, 1, 'right', true);
  game.tick();
  assert.equal(first.last('snapshot').ackSeq, 1);
  assert.equal(player.x, 49);
  assert.equal(first.last('snapshot').bombs.length, 0);
  choose(first, 'spectate');
  game.tick();
  assert.equal(second.last('ghost_state').players[0].mode, 'spectating');
  choose(first, 'ghost');
  game.tick();
  assert.equal(second.last('ghost_state').players[0].mode, 'ghost');
  assert.equal(first.last('snapshot').bombs.length, 0, 'inputs sent before the choice are not replayed');
});

test('returning beside a watched player uses their latest position and skips blocked tiles', () => {
  const { game, room, first, second, knockOut } = match();
  knockOut(first);
  choose(first, 'ghost');
  first.client.player.speed = 1; // Set by hand: the knockout dropped the ghost's own power-ups (#270).
  input(first, 1, 'none', true);
  game.tick();
  const { lastGhostBombAtMs } = first.client.player;
  choose(first, 'spectate');
  Object.assign(second.client.player, { x: 74, y: 60 });
  assert.ok(room.combat.placeBomb(second.client.player, room.tick)); // The target can walk off their bomb.
  room.combat.tiles[59 * 100 + 75] = '+';
  room.combat.tiles[60 * 100 + 76] = '~';
  room.combat.tiles[61 * 100 + 75] = 's';
  input(second, 1, 'right');
  first.send({ type: 'knockout_choice', choice: 'ghost', targetPlayerId: second.client.player.playerId });
  game.tick();
  assert.deepEqual([second.client.player.x, second.client.player.y], [75, 60]);
  const { x, y, ghostMode } = first.client.player;
  assert.deepEqual({ x, y, ghostMode }, { x: 75, y: 61, ghostMode: 'ghost' });
  assert.equal(first.client.player.lastGhostBombAtMs, lastGhostBombAtMs);
  assert.equal(first.client.player.hp, 0);
  game.tick();
  assert.deepEqual([first.client.player.x, first.client.player.y], [75, 61]);
  assert.equal(room.combat.tiles[61 * 100 + 75], 's', 'the ghost stands on the floor without picking up the power-up');
  assert.equal(first.client.player.speed, 1);
});

test('ghost movement and possession leave a healing tile ready for a living player', () => {
  const healingTile = { x: 50, y: 49 };
  const index = healingTile.y * 100 + healingTile.x;
  const terrain = '.'.repeat(index) + 'h' + '.'.repeat(9999 - index);
  const { game, first, second, knockOut } = match({ terrain });
  assert.equal(first.last('match_start').healCooldownMs, HEAL_COOLDOWN_MS);
  assert.equal(first.last('match_start').ghostsEnabled, true);

  knockOut(first);
  choose(first, 'ghost');
  input(first, 1, 'right');
  game.tick();
  const ghost = first.client.player;
  assert.deepEqual([ghost.x, ghost.y, ghost.hp], [healingTile.x, healingTile.y, 0]);
  assert.deepEqual(first.last('snapshot').healCooldowns, []);

  choose(first, 'spectate');
  const survivor = second.client.player;
  Object.assign(ghost, { x: 49, y: 49 });
  Object.assign(survivor, { x: 50, y: 50, hp: 2 });
  first.send({ type: 'knockout_choice', choice: 'ghost', targetPlayerId: survivor.playerId });
  game.tick();
  assert.deepEqual([ghost.x, ghost.y, ghost.hp], [healingTile.x, healingTile.y, 0]);
  assert.deepEqual(first.last('snapshot').healCooldowns, []);

  input(second, 1, 'up');
  game.tick();
  assert.equal(survivor.hp, 3, 'a living player can heal while sharing the ghost tile');
  assert.deepEqual(second.last('snapshot').healCooldowns, [{ ...healingTile, remainingMs: HEAL_COOLDOWN_MS }]);
});

test('returning falls back to the original ghost position if the target dies or has no open neighbor', () => {
  for (const reason of ['knockout', 'blocked']) {
    const { game, room, first, second, knockOut } = match();
    knockOut(first);
    choose(first, 'spectate');
    const target = second.client.player;
    Object.assign(target, { x: 75, y: 60 });
    if (reason === 'knockout') {
      const enemy = room.bots.find(bot => bot.squadId !== target.squadId);
      Object.assign(enemy, { x: target.x, y: target.y });
      target.hp = 1;
      assert.ok(room.combat.placeBomb(enemy, room.tick - 59));
    } else {
      for (const [x, y] of [[75, 59], [74, 60], [76, 60], [75, 61]]) room.combat.tiles[y * 100 + x] = '#';
    }
    first.send({ type: 'knockout_choice', choice: 'ghost', targetPlayerId: target.playerId });
    game.tick();
    const { x, y, ghostMode } = first.client.player;
    assert.deepEqual({ x, y, ghostMode }, { x: 49, y: 49, ghostMode: 'ghost' }, reason);
  }
});

test('a possession target who leaves and a collapsing fallback tile use the nearest open floor', () => {
  const { game, room, first, second, knockOut } = match();
  knockOut(first);
  choose(first, 'spectate');
  const ghost = first.client.player;
  Object.assign(ghost, { x: 4, y: 6 });
  Object.assign(second.client.player, { x: 75, y: 60 });

  const firstCollapseTick = game.collapseWaves[0].atMs * TICK_RATE / 1000;
  room.tick = firstCollapseTick - 1;
  const bombOwner = room.bots[0];
  Object.assign(bombOwner, { x: 5, y: 6 });
  assert.ok(room.combat.placeBomb(bombOwner, room.tick));
  first.send({ type: 'knockout_choice', choice: 'ghost', targetPlayerId: second.client.player.playerId });
  game.disconnect(second.client, { voluntary: true });
  game.tick();

  assert.equal(room.combat.tiles[6 * 100 + 4], '~', 'the old tile collapsed on the return tick');
  assert.equal(ghost.ghostMode, 'ghost');
  assert.deepEqual([ghost.x, ghost.y], [5, 5], 'skip the closer bomb and use the topmost tile on a tie');
});

test('a possession return is rejected when the match ends on the landing tick', () => {
  const { game, room, first, second, knockOut } = match({ opponents: true });
  knockOut(first);
  choose(first, 'spectate');
  const target = second.client.player;
  Object.assign(target, { x: 75, y: 60 });
  first.send({ type: 'knockout_choice', choice: 'ghost', targetPlayerId: target.playerId });

  // The target survives and their squad wins on the tick that would land the ghost.
  for (const bot of room.bots) bot.hp = 0;
  game.tick();

  const { player } = first.client;
  assert.equal(first.last('snapshot').result.winnerSquadId, target.squadId);
  assert.equal(first.last('error').code, 'INVALID_ACTION');
  assert.deepEqual([player.x, player.y], [49, 49]);
  const state = first.last('ghost_state').players.find(entry => entry.playerId === player.playerId);
  assert.deepEqual(state, { playerId: player.playerId, mode: 'spectating' });
});

test('a disabled match or a client without ghost controls goes straight to spectating', () => {
  for (const options of [{ enabled: false }, { ghostControls: false }]) {
    const { first, second, knockOut } = match(options);
    knockOut(first);
    choose(first, 'ghost');
    assert.equal(first.last('error').code, 'INVALID_ACTION');
    assert.equal(second.last('ghost_state').players[0].mode, 'spectating');
    if (options.ghostControls === false) assert.equal(first.last('ghost_state'), undefined);
  }
});

test('a grace timeout and a bomb knockout on the same tick rank by hearts before both knockouts', () => {
  const { game, room, first, second, elapse } = match({ opponents: true });
  const firstSquad = first.client.player.squadId;
  const secondSquad = second.client.player.squadId;
  const enemy = room.bots.find(bot => bot.squadId !== firstSquad && bot.squadId !== secondSquad);
  for (const bot of room.bots) {
    if (bot.squadId === firstSquad || bot.squadId === secondSquad) bot.hp = 0;
  }
  room.tick = 100;
  Object.assign(second.client.player, { x: 10, y: 10, hp: 1 });
  Object.assign(enemy, { x: 10, y: 11 });
  assert.equal(room.combat.placeBomb(enemy, room.tick + 1 - room.combat.fuseMs / room.combat.tickMs), true);
  game.disconnect(first.client);
  elapse(10_000);
  game.tick();
  assert.deepEqual(first.client.player.knockout, { cause: 'disconnect', tick: room.tick });
  assert.equal(second.client.player.knockout.tick, room.tick);

  for (const bot of room.bots) {
    if (bot.squadId !== enemy.squadId) bot.hp = 0;
  }
  game.tick();
  const { standings } = second.last('snapshot');
  const rank = squadId => standings.find(squad => squad.squadId === squadId).rank;
  assert.ok(rank(firstSquad) < rank(secondSquad));
});

function resume(connect, previous, ghostControls = true, ghostDeadline = true) {
  const client = connect({ binarySnapshots: true, collapseSnapshots: true, ghostControls, ghostDeadline });
  client.send({ type: 'resume_match', token: previous.last('match_start').resumeToken });
  return client;
}

test('mixed ghost clients use the same final-warning deadline for the whole room', () => {
  const { game, room, first, second, knockOut, connect } = match({ binary: true, guestGhostDeadline: false });
  const deadline = room.settings.finalStageAtMs;
  assert.equal(room.settings.ghostPlayEndsAtMs, deadline);
  assert.equal(first.last('match_start').ghostPlayEndsAtMs, deadline);
  assert.equal(second.last('match_start').ghostPlayEndsAtMs, undefined);
  assert.equal(second.last('match_start').finalStageAtMs, deadline);
  const legacy = resume(connect, first, true, false);
  assert.equal(legacy.last('match_start').ghostControls, true);

  knockOut(legacy);
  knockOut(second);
  choose(legacy, 'ghost');
  choose(second, 'ghost');
  room.tick = deadline / 50 - 2;
  game.tick();
  assert.equal(legacy.client.player.ghostMode, 'ghost');
  assert.equal(second.client.player.ghostMode, 'ghost');
  game.tick();
  assert.equal(legacy.client.player.ghostMode, 'spectating');
  assert.equal(second.client.player.ghostMode, 'spectating');

  const modern = resume(connect, legacy);
  assert.equal(modern.last('match_start').ghostPlayEndsAtMs, deadline, 'reconnect keeps the deadline agreed at start');
  assert.equal(modern.last('ghost_state').players.find(p => p.playerId === modern.client.player.playerId).mode, 'spectating');
});

test('a downgrade can resume a modern match as a spectator without changing its deadline', () => {
  const { game, room, first, second, knockOut, connect } = match({ binary: true });
  const { ghostPlayEndsAtMs, resumeToken } = first.last('match_start');
  assert.equal(ghostPlayEndsAtMs, 120_000);
  knockOut(first);
  choose(first, 'ghost');

  const legacy = resume(connect, first, true, false);
  assert.equal(legacy.last('match_start').resumeToken, resumeToken);
  assert.equal(legacy.last('match_start').ghostControls, undefined);
  assert.equal(legacy.last('ghost_state'), undefined);
  assert.equal(legacy.client.player.ghostMode, 'spectating');
  choose(legacy, 'ghost');
  assert.equal(legacy.last('error').code, 'INVALID_ACTION');
  assert.equal(room.settings.ghostPlayEndsAtMs, ghostPlayEndsAtMs);
  assert.equal(second.last('match_start').ghostPlayEndsAtMs, ghostPlayEndsAtMs);

  const modern = resume(connect, legacy);
  assert.equal(modern.last('match_start').ghostControls, true);
  assert.equal(modern.last('match_start').ghostPlayEndsAtMs, ghostPlayEndsAtMs);
  choose(modern, 'ghost');
  assert.equal(modern.client.player.ghostMode, 'ghost');
});

test('disconnect while choosing activates a ghost and clears held and queued input', () => {
  const { game, first, knockOut, connect, second } = match({ binary: true });
  knockOut(first);
  input(first, 1, 'right', true);
  game.disconnect(first.client);
  assert.equal(first.client.player.ghostMode, 'ghost');
  game.tick();
  const resumed = resume(connect, first);
  game.tick();
  assert.equal(resumed.last('ghost_state').players[0].mode, 'ghost');
  assert.equal(resumed.client.player.x, 49);
  assert.equal(second.last('snapshot').bombs.length, 0);
  input(resumed, 1, 'right');
  game.tick();
  assert.equal(resumed.client.player.x, 50);
});

test('leaving while choosing releases the seat without activating a ghost', () => {
  const { game, room, first, knockOut, connect, second } = match({ binary: true });
  knockOut(first);
  assert.equal(first.last('ghost_state').players[0].mode, 'choosing');
  game.disconnect(first.client, { voluntary: true });
  game.tick();
  assert.ok(!room.members.has(first.client));
  assert.equal(second.last('ghost_state').players[0].mode, 'spectating');
  assert.equal(resume(connect, first).last('error').code, 'MATCH_RESUME_EXPIRED');
});

test('an active ghost keeps its cooldowns across reconnect', () => {
  const { game, room, first, knockOut, connect, second } = match({ binary: true });
  knockOut(first);
  choose(first, 'ghost');
  input(first, 1, 'right', true);
  game.tick();
  const { lastGhostBombAtMs } = first.client.player;
  assert.equal(lastGhostBombAtMs, room.tick * 50);
  const { nextMoveTick } = first.client;
  const [bomb] = second.last('snapshot').bombs;
  room.combat.removeBomb(bomb.y * 100 + bomb.x);
  game.disconnect(first.client);
  const resumed = resume(connect, first);
  game.disconnect(first.client, { voluntary: true }); // A late close from the replaced socket cannot release this seat.
  assert.equal(resumed.last('ghost_state').players[0].lastBombAtMs, lastGhostBombAtMs);
  assert.equal(resumed.client.nextMoveTick, nextMoveTick);
  input(resumed, 1, 'right', true);
  game.tick();
  assert.equal(resumed.client.player.x, 50);
  assert.equal(second.last('snapshot').bombs.length, 0, 'reconnect must not bypass the bomb cooldown');
});

test('replacing the only live socket keeps the seat and starts with fresh input', () => {
  const { game, room, first, second, connect } = match({ binary: true });
  game.disconnect(second.client, { voluntary: true });
  const { resumeToken } = first.last('match_start');
  input(first, 9, 'right', true);

  let replacedWithCode;
  first.client.close = code => {
    replacedWithCode = code;
    // A leave that raced the replacement belongs to the old connection.
    game.disconnect(first.client, { voluntary: true });
  };
  const resumed = resume(connect, first);
  assert.equal(replacedWithCode, 4000);
  assert.equal(game.rooms.get(room.inviteCode), room);
  assert.equal(game.resumeSeats.get(resumeToken), resumed.client);
  assert.deepEqual([...room.members], [resumed.client]);

  const { player } = resumed.client;
  assert.equal(player.hp, 3);
  assert.equal(resumed.last('ghost_state').players.some(entry => entry.playerId === player.playerId), false);
  input(first, 10, 'right', true);
  input(resumed, 1, 'up');
  game.tick();

  assert.equal(resumed.client.ackSeq, 1);
  assert.deepEqual([player.x, player.y], [49, 48]);
  assert.equal(room.combat.bombs.size, 0);
});

test('disconnected seats spectate when ghosts are unavailable or when the player already chose to spectate', () => {
  for (const reason of ['disabled', 'ghost cutoff', 'spectated', 'legacy resume']) {
    const { game, room, first, knockOut, connect, elapse } = match({ binary: true, enabled: reason !== 'disabled' });
    if (reason === 'ghost cutoff') room.tick = room.settings.ghostPlayEndsAtMs / 50;
    if (reason === 'spectated') {
      knockOut(first);
      choose(first, 'spectate');
    }
    game.disconnect(first.client);
    elapse(9_999);
    game.disconnect(first.client); // A second transport notification cannot extend the deadline.
    elapse(1); // Resume at the deadline, before the next tick can expire the grace period.
    const resumed = resume(connect, first, reason !== 'legacy resume');
    assert.equal(resumed.client.player.hp, 0, reason);
    assert.equal(resumed.client.player.ghostMode, 'spectating', reason);
  }
});

test('a spectator reconnects without replaying a pending possession return', () => {
  const { game, first, second, knockOut, connect } = match({ binary: true });
  knockOut(first);
  choose(first, 'spectate');
  const target = second.client.player;
  Object.assign(target, { x: 75, y: 60 });
  const request = { type: 'knockout_choice', choice: 'ghost', targetPlayerId: target.playerId };
  first.send(request);
  assert.equal(first.client.player.ghostMode, 'spectating', 'landing waits for the next tick');

  game.disconnect(first.client);
  const resumed = resume(connect, first);
  game.tick();
  const { player } = resumed.client;
  assert.equal(player.ghostMode, 'spectating');
  assert.deepEqual([player.x, player.y], [49, 49]);

  resumed.send(request);
  game.tick();
  assert.equal(player.ghostMode, 'ghost');
  assert.deepEqual([player.x, player.y], [75, 59], 'a new request prefers the open tile above the target');
});

test('a disconnected ghost expires at the ghost cutoff or when the seat expires', () => {
  for (const reason of ['ghost cutoff', 'seat expired']) {
    const { game, room, first, second, connect, elapse } = match({ binary: true });
    game.disconnect(first.client);
    elapse(10_000);
    game.tick();
    assert.equal(first.client.player.ghostMode, 'ghost');
    if (reason === 'ghost cutoff') room.tick = room.settings.ghostPlayEndsAtMs / 50 - 1;
    else elapse(20_000);
    game.tick();
    assert.equal(second.last('ghost_state').players[0].mode, 'spectating');
    assert.equal(adminState(game, {}).totals.ghosts, 0);
    const resumed = resume(connect, first);
    if (reason === 'ghost cutoff') assert.equal(resumed.last('ghost_state').players[0].mode, 'spectating');
    else assert.equal(resumed.last('error').code, 'MATCH_RESUME_EXPIRED');
  }
});

test('a ghost moves at 80% speed and its bomb cooldown survives a switch to spectating and back', () => {
  const { game, room, first, second, knockOut } = match({ movementSpeed: 10 });
  knockOut(first);
  const { player } = first.client;
  choose(first, 'ghost');
  input(first, 1, 'right');
  for (let i = 0; i < 10; i++) game.tick();
  assert.equal(player.x, 53, 'four steps in ten ticks at 80% of 10 tiles/s');
  assert.equal(player.hp, 0);
  assert.equal(adminState(game, {}).totals.ghosts, 1);

  const enemy = room.bots.find(bot => bot.squadId !== player.squadId);
  Object.assign(enemy, { x: 53, y: 49 });
  assert.equal(room.combat.placeBomb(enemy, room.tick), true);
  Object.assign(enemy, { x: 54, y: 49 });
  room.combat.tiles[48 * 100 + 53] = '+';
  input(first, 2, 'none', true);
  game.tick();
  assert.equal(second.last('snapshot').bombs.length, 1, 'only the bomb already on the tile remains');
  assert.equal(second.last('ghost_state').players[0].lastBombAtMs, undefined, 'blocked placement uses no cooldown');
  room.combat.removeBomb(49 * 100 + 53);
  input(first, 3, 'none', true);
  game.tick();
  const placedAt = room.tick;
  assert.equal(second.last('ghost_state').players[0].lastBombAtMs, placedAt * 50);
  assert.equal(second.last('snapshot').bombs.length, 1);
  choose(first, 'spectate');
  for (let i = 0; i < 60; i++) game.tick();
  assert.equal(enemy.hp, 2);
  assert.equal(room.combat.tiles[48 * 100 + 53], '.');
  assert.equal(second.last('snapshot').bombs.length, 0);

  choose(first, 'ghost');
  // At 20 Hz the default five-second cooldown spans 100 ticks.
  room.tick = placedAt + 98;
  input(first, 4, 'none', true);
  game.tick();
  assert.equal(second.last('snapshot').bombs.length, 0, 'reject a bomb one tick before the deadline');
  assert.equal(second.last('ghost_state').players[0].lastBombAtMs, placedAt * 50);
  input(first, 5, 'none', true);
  game.tick();
  assert.equal(second.last('snapshot').bombs.length, 1, 'accept a bomb exactly five seconds after the first');
});

for (const ghost of [false, true]) {
  test(`playtest counts a ${ghost ? 'ghost' : 'living'} kick once only after the first successful slide`, () => {
    const events = [];
    const { room, first, second, knockOut, game } = match({ onEvent: e => events.push(e) });
    const player = first.client.player;
    if (ghost) {
      knockOut(first);
      choose(first, 'ghost');
    } else player.kick = true;
    const tile = 49 * room.combat.width + 50;
    assert.ok(room.combat.placeBomb({ ...second.client.player, x: 50, y: 49 }, room.tick));
    const bomb = room.combat.bombs.get(tile);
    room.combat.tiles[tile + 1] = '#';
    input(first, 1, 'right');
    for (let i = 0; i < 12; i++) game.tick();
    assert.equal(bomb.x, 50);
    assert.deepEqual(room.activity.get(player).uses, {});
    room.combat.tiles[tile + 1] = '.';
    for (let i = 0; i < 10; i++) game.tick();
    assert.ok(bomb.x > 51);
    game.controlMatch(room, 'end');
    assert.deepEqual(events.at(-1).activity[player.playerId].uses, { [ghost ? 'ghostKick' : 'kick']: 1 });
  });
}

test('ghosts can kick without the power-up and receive credit when the bomb moves', () => {
  const { game, room, first, second, knockOut } = match({ opponents: true });
  const player = first.client.player;
  Object.assign(second.client.player, { x: 53, y: 49 });
  assert.ok(room.combat.placeBomb({ ...second.client.player, x: 50, y: 49 }, room.tick));
  const bomb = room.combat.bombs.get(49 * room.combat.width + 50);
  assert.equal(player.kick, false);

  input(first, 1, 'right');
  game.tick();
  assert.equal(bomb.slide, undefined, 'a living player without Kick cannot move the bomb');
  knockOut(first);
  choose(first, 'ghost');
  input(first, 2, 'right');
  for (let i = 0; i < 12 && !bomb.lastKicker; i++) game.tick();
  assert.ok(bomb.x > 50);
  assert.deepEqual(bomb.lastKicker, { playerId: player.playerId, squadId: player.squadId });
  assert.equal(player.kick, false, 'the ability does not grant an inventory item');

  Object.assign(second.client.player, { x: bomb.x + 1, y: bomb.y, hp: 1 });
  room.combat.detonateOwn(second.client.player, room.tick);
  game.tick();
  assert.equal(second.client.player.knockout.ownerPlayerId, player.playerId);
  assert.deepEqual(room.combatStats.get(player.playerId), {
    kills: 1, damage: 1, kickedBombs: { kills: 1, damage: 1 },
  });
});

test('an active ghost can stand in its own and a rival blast without losing control', () => {
  const { game, room, first, second, knockOut } = match({ opponents: true });
  knockOut(first);
  choose(first, 'ghost');
  const ghost = first.client.player;
  const originalKnockout = { ...ghost.knockout };
  for (const bot of room.bots) Object.assign(bot, { x: 80, y: 80 });
  const rival = second.client.player;
  Object.assign(rival, { x: 49, y: 50 });

  input(first, 1, 'none', true);
  game.tick();
  assert.equal(room.combat.bombs.size, 1, 'the ghost places a bomb on its own tile');
  assert.ok(room.combat.placeBomb(rival, room.tick));
  const fuseTicks = Math.ceil(room.combat.fuseMs * TICK_RATE / 1000);
  room.tick += fuseTicks - 1;
  game.tick();

  const snapshot = first.last('snapshot');
  assert.equal(snapshot.explosions.length, 2);
  assert.ok(snapshot.explosions.every(blast => blast.cells.some(cell => cell.x === ghost.x && cell.y === ghost.y)));
  assert.equal(rival.hp, 2, 'the blasts still damage living players');
  assert.equal(snapshot.result, null);
  assert.equal(ghost.ghostMode, 'ghost');
  assert.equal(ghost.hp, 0);
  assert.deepEqual(ghost.knockout, originalKnockout, 'the blast does not overwrite the original knockout');

  input(first, 2, 'right');
  game.tick();
  assert.deepEqual([ghost.x, ghost.y], [50, 49], 'the ghost keeps moving through the blast');
});

test('a ghost knocked out by a collapse gets a playable tile, plays through the last collapse and stops at one minute left', () => {
  const { game, room, first, second, knockOut } = match({ matchDurationMs: 240_000 });
  Object.assign(first.client.player, { x: 1, y: 1 });
  room.tick = 899;
  game.tick(); // First collapse.
  assert.equal(first.client.player.knockout.cause, 'collapse');
  choose(first, 'ghost');
  assert.deepEqual([first.client.player.x, first.client.player.y], [5, 5]);
  // Move the ghost to the final safe area to verify its bomb survives the transition.
  Object.assign(first.client.player, { x: 50, y: 50 });
  room.tick = room.settings.finalStageAtMs / 50 - 1;
  game.tick();
  assert.equal(first.last('snapshot').finalStage, true);
  assert.equal(first.client.player.ghostMode, 'ghost', 'the last collapse warning leaves ghost play open');

  knockOut(second);
  assert.equal(second.client.player.ghostMode, 'choosing', 'players knocked out after the warning can choose a ghost');
  room.tick = room.settings.ghostPlayEndsAtMs / 50 - 2;
  input(first, 1, 'none', true);
  game.tick();
  const [bomb] = first.last('snapshot').bombs;
  assert.ok(bomb);
  choose(second, 'spectate');
  second.send({ type: 'knockout_choice', choice: 'ghost', targetPlayerId: room.bots[0].playerId });
  first.client.player.remote = true;
  first.send({ type: 'input', seq: 2, move: 'right', placeBomb: true, detonate: true });
  game.tick(); // The deadline clears all ghost actions before combat.
  assert.equal(first.client.player.x, 50);
  const cutoff = first.last('snapshot');
  assert.equal(cutoff.remainingMs, 60_000);
  assert.equal(cutoff.ackSeq, 2);
  assert.deepEqual(cutoff.bombs.map(entry => entry.bombId), [bomb.bombId]);
  assert.equal(cutoff.explosions.length, 0, 'the queued remote detonation does not fire');
  const states = first.last('ghost_state').players;
  assert.equal(states.find(state => state.playerId === first.client.player.playerId).mode, 'spectating');
  assert.equal(states.find(state => state.playerId === second.client.player.playerId).mode, 'spectating');
  assert.equal(second.last('error').code, 'INVALID_ACTION', 'a pending landing cannot cross the ghost cutoff');
  choose(first, 'ghost');
  assert.equal(first.last('error').code, 'INVALID_ACTION', 'a former ghost cannot return after the ghost cutoff');
  choose(second, 'ghost');
  assert.equal(second.last('error').code, 'INVALID_ACTION');
  const fuseTicksLeft = cutoff.bombs[0].fuseRemainingMs / room.combat.tickMs;
  for (let i = 0; i < fuseTicksLeft; i++) game.tick();
  assert.ok(first.last('snapshot').explosions.some(explosion => explosion.explosionId === bomb.bombId));
  assert.equal(adminState(game, {}).totals.ghosts, 0);
});

test('with ghostDelta=1, ghost_state lists only the changed players after a full one, and in full on sync', () => {
  const { game, room, first, second, knockOut, elapse } = match({ opponents: true, binary: true, ghostDelta: true });
  const ghostStates = player => player.messages.filter(message => message.type === 'ghost_state');
  // What a client with ghostDelta=1 has after each message: a full message replaces it, a delta changes its entries.
  const merged = () => {
    const states = new Map();
    for (const { delta, players } of ghostStates(first)) {
      if (!delta) states.clear();
      for (const state of players) states.set(state.playerId, state);
    }
    return [...states.values()].sort((a, b) => a.playerId - b.playerId);
  };
  const full = () => [...second.last('ghost_state').players].sort((a, b) => a.playerId - b.playerId);
  assert.deepEqual(ghostStates(first).map(({ delta, players }) => [delta, players]), [[undefined, []]]);

  knockOut(first);
  assert.deepEqual(first.last('ghost_state').players, [{ playerId: first.client.player.playerId, mode: 'choosing' }]);
  assert.equal(first.last('ghost_state').delta, true);
  assert.deepEqual(merged(), full());

  knockOut(second);
  assert.deepEqual(first.last('ghost_state').players, [{ playerId: second.client.player.playerId, mode: 'choosing' }]);
  assert.equal(second.last('ghost_state').players.length, 2, 'a client without ghostDelta=1 gets every entry');
  assert.deepEqual(merged(), full());

  choose(first, 'ghost');
  game.tick();
  assert.deepEqual(first.last('ghost_state').players, [{ playerId: first.client.player.playerId, mode: 'ghost', wasGhost: true }]);
  input(first, 1, 'none', true);
  elapse(50);
  game.tick();
  assert.equal(first.last('ghost_state').players[0].lastBombAtMs, room.tick * 50);
  assert.deepEqual(merged(), full());

  // A revision with no changed entry sends nothing to a ghostDelta client.
  const count = ghostStates(first).length;
  room.ghostRevision++;
  game.tick();
  assert.equal(ghostStates(first).length, count);
  assert.equal(second.last('ghost_state').tick, room.tick);

  first.send({ type: 'snapshot_ack', tick: room.tick });
  first.send({ type: 'snapshot_sync', tick: room.tick });
  const sync = first.last('ghost_state');
  assert.equal(sync.delta, undefined);
  assert.deepEqual([...sync.players].sort((a, b) => a.playerId - b.playerId), full());
  assert.deepEqual(decode(Buffer.from(JSON.stringify({ v: 0, type: 'spectate_target', targetPlayerId: 1 }))).message.type,
    'spectate_target');
});
