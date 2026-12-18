import test from 'node:test';
import assert from 'node:assert/strict';
import { Game, TICK_RATE } from '../src/game.js';
import { fixture } from '../test-support/websocket.js';

const map = { width: 32, height: 32, tiles: '.'.repeat(32 * 32) };

async function openMatch(t, guestSupportsGhosts = true) {
  const { server, connect } = await fixture(t, { autoTick: false, map });
  const { game } = server;
  assert.ok(game.configure({ ghostsEnabled: true, maxBots: 4 }));
  const options = { ghosts: true, ghostDeadline: true, shortGhostCooldown: true };
  const host = await connect(options);
  const guest = await connect(guestSupportsGhosts ? options : {});
  host.send({ type: 'create_room', displayName: 'Host', requestId: 1 });
  const { inviteCode } = await host.wait(message => message.type === 'joined');
  guest.send({ type: 'join_room', displayName: 'Guest', requestId: 1, inviteCode });
  await guest.wait(message => message.type === 'joined');
  const room = game.rooms.get(inviteCode);
  assert.ok(game.controlMatch(room, 'start'));
  const peers = [host, guest];
  const snapshotsAt = tick => Promise.all(peers.map(peer => peer.wait(message =>
    message.type === 'snapshot' && message.matchId === room.matchId && message.tick === tick,
  `snapshot at tick ${tick}`)));
  await snapshotsAt(0);

  // Put the test bot in a clear lane. Hold the other bots away from its blast.
  // Class skills (#430) are held too, so the test bot can not get out of its blast with one.
  for (const player of room.players) Object.assign(player, { x: 25, y: 25, skillReadyAtMs: Infinity });
  for (const controller of room.botControllers.values()) controller.nextMoveTick = Infinity;
  const [bot] = room.bots;
  const controller = room.botControllers.get(bot);
  Object.assign(bot, { hp: 1, x: 6, y: 6 });
  assert.ok(room.combat.placeBomb(bot, 0));
  const bomb = room.combat.bombs.get(6 * map.width + 6);
  bomb.detonateAtMs = room.combat.tickMs;
  controller.nextMoveTick = 2;
  controller.random = () => 0;
  room.botKnockoutCount = 3;
  server.tick();
  await snapshotsAt(1);
  assert.equal(bot.ghostMode, 'ghost');
  return { server, room, bot, peers, snapshotsAt };
}

function ghostAt(peer, matchId, tick, playerId) {
  const state = peer.messages.find(message =>
    message.type === 'ghost_state' && message.matchId === matchId && message.tick === tick);
  return state?.players.find(entry => entry.playerId === playerId);
}

test('two clients observe the same knockout, ghost movement, bomb timer and early result', async t => {
  const { server, room, bot, peers, snapshotsAt } = await openMatch(t);
  const { matchId } = room;
  const { playerId } = bot;
  const ghost = { playerId, mode: 'ghost', wasGhost: true };
  for (const peer of peers) assert.deepEqual(ghostAt(peer, matchId, 1, playerId), ghost);

  server.tick();
  const snapshots = await snapshotsAt(2);
  const lastBombAtMs = 2 * room.combat.tickMs;
  for (const [i, peer] of peers.entries()) {
    const snapshot = snapshots[i];
    const player = snapshot.players.find(entry => entry.playerId === playerId);
    assert.deepEqual([player.x, player.y, player.hp], [6, 5, 0]);
    assert.deepEqual(ghostAt(peer, matchId, 2, playerId), { ...ghost, lastBombAtMs });
    const revision = peer.messages.findIndex(message => message.type === 'ghost_state' && message.tick === 2);
    assert.ok(revision < peer.messages.indexOf(snapshot));
  }

  assert.ok(server.game.controlMatch(room, 'end'));
  const results = await snapshotsAt(3);
  for (const [i, peer] of peers.entries()) {
    assert.ok(results[i].result);
    assert.deepEqual(ghostAt(peer, matchId, 3, playerId), { ...ghost, mode: 'spectating', lastBombAtMs });
  }
});

test('a legacy peer gets ordinary snapshots while a modern peer receives ghost revisions', async t => {
  const { server, room, bot, peers: [host, guest], snapshotsAt } = await openMatch(t, false);
  assert.equal(room.settings.ghostBombCooldownMs, 10000);
  server.tick();
  const [, legacy] = await snapshotsAt(2);
  assert.equal(ghostAt(host, room.matchId, 2, bot.playerId).lastBombAtMs, 100);
  assert.ok(!guest.messages.some(message => message.type === 'ghost_state'));
  assert.equal(legacy.players.find(p => p.playerId === bot.playerId).hp, 0);
  assert.ok(!guest.messages.some(message => message.type === 'error'));
});

test('resetting a match clears ghost history, cooldowns and difficulty overrides for both peers', async t => {
  const { server, room, bot, peers, snapshotsAt } = await openMatch(t);
  const previousId = room.matchId;
  server.tick();
  await snapshotsAt(2);
  assert.ok(bot.lastGhostBombAtMs);
  assert.ok(server.game.setBotDifficulty(room, 'advanced'));
  assert.ok(server.game.configure({ botMix: { beginner: 100, regular: 0, advanced: 0 } }));
  assert.ok(server.game.controlMatch(room, 'reset'));
  await snapshotsAt(0);
  assert.notEqual(room.matchId, previousId);
  for (const peer of peers) {
    const state = peer.messages.find(message => message.type === 'ghost_state' && message.matchId === room.matchId);
    assert.deepEqual(state.players, []);
  }
  assert.ok(server.game.botList(room).every(entry => entry.alive && !entry.ghost && entry.difficulty === 'beginner'));
  assert.ok(room.bots.every(entry => entry.lastGhostBombAtMs === undefined && !entry.wasGhost));
  assert.equal(room.combat.bombs.size, 0);
});

test('every 4th knocked-out bot becomes a ghost across 97 knockouts and retains its tier, position and cooldown', () => {
  const placements = [];
  const game = new Game({ map, now: () => 0, botRandom: () => 0.5,
    onEvent: event => { if (event.type === 'ghost_bomb') placements.push(event); } });
  assert.ok(game.configure({ ghostsEnabled: true, botMix: { beginner: 34, regular: 33, advanced: 33 } }));
  const host = game.connect(() => {}, { ghostControls: true, ghostDeadline: true, shortGhostCooldown: true });
  game.handle(host, { type: 'create_room', displayName: 'Host', requestId: 1 });
  const { room } = host;
  game.controlMatch(room, 'start');
  assert.equal(room.players.length, 99);
  const rival = room.bots.find(bot => bot.squadId !== host.player.squadId);
  const knockedOut = room.bots.filter(bot => bot !== rival);
  const expectedGhosts = knockedOut.filter((_, index) => (index + 1) % 4 === 0);
  const expectedSpectators = knockedOut.filter((_, index) => (index + 1) % 4 !== 0);
  const tiers = new Map(expectedGhosts.map(bot => [bot.playerId, room.botControllers.get(bot).difficulty]));
  // Keep two squads in play so that the test ends after two full cooldowns.
  host.player.invulnerableUntilMs = rival.invulnerableUntilMs = Infinity;
  room.botControllers.get(rival).nextMoveTick = Infinity;
  knockedOut.forEach((bot, i) => Object.assign(bot, { hp: 0, x: 1 + (i % 10) * 3, y: 1 + Math.floor(i / 10) * 3 }));
  const origins = expectedGhosts.map(bot => bot.y * map.width + bot.x);
  const moved = new Set();
  const cooldownTicks = room.settings.ghostBombCooldownMs / room.combat.tickMs;
  for (let i = 0; i < 2 * cooldownTicks + TICK_RATE; i++) {
    game.tick();
    for (const bot of expectedSpectators) assert.equal(bot.ghostMode, 'spectating');
    for (const [index, bot] of expectedGhosts.entries()) {
      assert.equal(bot.ghostMode, 'ghost');
      assert.equal(bot.hp, 0);
      assert.ok(room.combat.canEnter(bot.x, bot.y, true));
      if (bot.y * map.width + bot.x !== origins[index]) moved.add(bot.playerId);
    }
  }
  assert.equal(expectedGhosts.length, 24);
  assert.equal(moved.size, 24);
  const previous = new Map();
  for (const event of placements) {
    assert.equal(event.playerKind, 'bot');
    assert.ok(tiers.has(event.playerId));
    if (previous.has(event.playerId)) assert.ok(event.tick - previous.get(event.playerId) >= cooldownTicks);
    previous.set(event.playerId, event.tick);
  }
  assert.equal(previous.size, 24);
  assert.ok(placements.length > previous.size);
  for (const bot of expectedGhosts) assert.equal(room.botControllers.get(bot).difficulty, tiers.get(bot.playerId));
});

test('both peers see inherited difficulty, mid-match tier edits and a bomb that outlives the ghost cutoff', async t => {
  const { server, room, bot, peers, snapshotsAt } = await openMatch(t);
  const controller = room.botControllers.get(bot);
  const inherited = controller.difficulty;
  assert.equal(bot.wasGhost, true);
  assert.ok(['beginner', 'regular', 'advanced'].includes(inherited));

  // Demote only this roaming ghost. Other bots and the next-match mix stay put.
  const otherTier = new Map(server.game.botList(room)
    .filter(entry => entry.playerId !== bot.playerId)
    .map(entry => [entry.playerId, entry.difficulty]));
  assert.equal(server.game.setBotDifficulty(room, 'beginner', bot.playerId), 1);
  assert.equal(controller.difficulty, 'beginner');
  for (const entry of server.game.botList(room)) {
    if (entry.playerId === bot.playerId) continue;
    assert.equal(entry.difficulty, otherTier.get(entry.playerId));
  }
  assert.equal(room.settings.botMix, null);

  server.tick();
  await snapshotsAt(2);
  const lastBombAtMs = bot.lastGhostBombAtMs;
  assert.ok(lastBombAtMs);

  // Freeze the ghost after the placement so the fuse can finish past the cutoff.
  controller.nextMoveTick = Infinity;
  controller.nextBombTick = Infinity;
  const bomb = [...room.combat.bombs.values()].find(entry => entry.ownerPlayerId === bot.playerId);
  assert.ok(bomb);
  const bombTile = bomb.y * map.width + bomb.x;
  room.settings = { ...room.settings, ghostPlayEndsAtMs: (room.tick + 1) * room.combat.tickMs };
  server.tick();
  await snapshotsAt(3);
  for (const peer of peers) {
    assert.deepEqual(ghostAt(peer, room.matchId, 3, bot.playerId), {
      playerId: bot.playerId, mode: 'spectating', wasGhost: true, lastBombAtMs,
    });
  }
  assert.equal(bot.ghostMode, 'spectating');
  assert.equal(room.combat.bombs.get(bombTile), bomb);

  while (room.combat.bombs.has(bombTile)) server.tick();
  assert.equal(bot.ghostMode, 'spectating');
  assert.equal(bot.lastGhostBombAtMs, lastBombAtMs);
});

test('a ghost that loses its floor relocates for both peers and spectates when nowhere is left', async t => {
  const { server, room, bot, peers, snapshotsAt } = await openMatch(t);
  const controller = room.botControllers.get(bot);
  controller.nextMoveTick = Infinity;
  controller.nextBombTick = Infinity;
  Object.assign(bot, { x: 6, y: 6 });

  // Sink only the current tile so the ghost must move, then confirm both peers see the new seat.
  room.combat.tiles[6 * map.width + 6] = '~';
  server.tick();
  const relocated = await snapshotsAt(2);
  assert.equal(bot.ghostMode, 'ghost');
  assert.ok(room.combat.canEnter(bot.x, bot.y, true));
  assert.ok(bot.x !== 6 || bot.y !== 6);
  for (const [i, snapshot] of relocated.entries()) {
    const player = snapshot.players.find(entry => entry.playerId === bot.playerId);
    assert.deepEqual([player.x, player.y, player.hp], [bot.x, bot.y, 0]);
    // Relocation keeps mode "ghost", so peers may reuse the earlier ghost_state revision.
    assert.equal(ghostAt(peers[i], room.matchId, 1, bot.playerId).mode, 'ghost');
  }

  room.combat.tiles.fill('~');
  server.tick();
  await snapshotsAt(3);
  assert.equal(bot.ghostMode, 'spectating');
  for (const peer of peers) {
    assert.equal(ghostAt(peer, room.matchId, 3, bot.playerId).mode, 'spectating');
  }
});

test('only every 4th knocked-out bot becomes a ghost and resetting a match resets the counter', () => {
  const game = new Game({ map, now: () => 0, botRandom: () => 0.5 });
  assert.ok(game.configure({ ghostsEnabled: true, maxBots: 9 }));
  const host = game.connect(() => {}, { ghostControls: true, ghostDeadline: true });
  game.handle(host, { type: 'create_room', displayName: 'Host', requestId: 1 });
  const { room } = host;
  game.controlMatch(room, 'start');
  assert.equal(room.bots.length, 9);
  host.player.invulnerableUntilMs = Infinity;
  const survivor = room.bots.at(-1);
  survivor.invulnerableUntilMs = Infinity;
  room.botControllers.get(survivor).nextMoveTick = Infinity;

  const firstBatch = room.bots.slice(0, 8);
  for (const bot of firstBatch) bot.hp = 0;
  game.tick();
  assert.deepEqual(firstBatch.map(bot => bot.ghostMode),
    ['spectating', 'spectating', 'spectating', 'ghost', 'spectating', 'spectating', 'spectating', 'ghost']);
  assert.equal(room.botKnockoutCount, 8);

  assert.ok(game.controlMatch(room, 'reset'));
  assert.equal(room.botKnockoutCount, 0);
  room.bots[0].hp = 0;
  game.tick();
  assert.equal(room.bots[0].ghostMode, 'spectating');
  assert.equal(room.botKnockoutCount, 1);
});

test('final stage randomly keeps 5 bot ghosts, blocks new bot ghosts, and allows human ghosts', () => {
  let randomStep = 0;
  const randomValues = [0.1, 0.9, 0.2, 0.8, 0.3, 0.7, 0.4];
  const game = new Game({ map, now: () => 0, botRandom: () => randomValues[randomStep++ % randomValues.length] });
  assert.ok(game.configure({ ghostsEnabled: true, maxBots: 32 }));
  const host = game.connect(() => {}, { ghostControls: true, ghostDeadline: true });
  const humanA = game.connect(() => {}, { ghostControls: true, ghostDeadline: true });
  const humanB = game.connect(() => {}, { ghostControls: true, ghostDeadline: true });
  game.handle(host, { type: 'create_room', displayName: 'Host', requestId: 1 });
  const { room } = host;
  const { inviteCode } = room;
  game.handle(humanA, { type: 'join_room', displayName: 'HumanA', requestId: 1, inviteCode });
  game.handle(humanB, { type: 'join_room', displayName: 'HumanB', requestId: 1, inviteCode });
  game.controlMatch(room, 'start');

  // Ensure finalStage starts before ghostPlayEndsAtMs.
  room.settings = { ...room.settings, finalStageAtMs: 200, ghostPlayEndsAtMs: 5000 };
  host.player.invulnerableUntilMs = Infinity;
  const survivor = room.bots.find(bot => bot.squadId !== host.player.squadId);
  survivor.invulnerableUntilMs = Infinity;
  room.botControllers.get(survivor).nextMoveTick = Infinity;

  // Knock out 28 bots before final stage -> 7 bot ghosts (indices 3, 7, 11, 15, 19, 23, 27).
  const preFinalBots = room.bots.filter(bot => bot !== survivor).slice(0, 28);
  for (const bot of preFinalBots) bot.hp = 0;
  game.tick(); // tick 1 (50 ms)
  const initialBotGhosts = preFinalBots.filter(bot => bot.ghostMode === 'ghost');
  assert.equal(initialBotGhosts.length, 7);

  // Human A becomes a ghost before final stage.
  humanA.player.hp = 0;
  game.tick(); // tick 2 (100 ms)
  game.handle(humanA, { type: 'knockout_choice', choice: 'ghost' });
  assert.equal(humanA.player.ghostMode, 'ghost');

  // Advance to finalStage (tick 4 = 200 ms): 5 random bot ghosts remain, human A stays a ghost.
  room.tick = 3;
  game.tick(); // tick 4 (200 ms)
  const keptBotGhosts = initialBotGhosts.filter(bot => bot.ghostMode === 'ghost');
  const trimmedBotGhosts = initialBotGhosts.filter(bot => bot.ghostMode === 'spectating');
  assert.equal(keptBotGhosts.length, 5);
  assert.equal(trimmedBotGhosts.length, 2);
  assert.equal(humanA.player.ghostMode, 'ghost');

  // Knock out 4 more bots during final stage -> none become ghosts; human B still can become a ghost.
  const duringFinalBots = room.bots.filter(bot => bot !== survivor).slice(28, 32);
  assert.equal(duringFinalBots.length, 3);
  for (const bot of duringFinalBots) bot.hp = 0;
  humanB.player.hp = 0;
  game.tick(); // tick 5 (250 ms)
  for (const bot of duringFinalBots) assert.equal(bot.ghostMode, 'spectating');
  assert.equal(room.bots.filter(bot => bot.ghostMode === 'ghost').length, 5);
  game.handle(humanB, { type: 'knockout_choice', choice: 'ghost' });
  assert.equal(humanB.player.ghostMode, 'ghost');

  // On subsequent final-stage ticks, the same 5 bot ghosts stay active.
  game.tick();
  assert.deepEqual(keptBotGhosts.map(bot => bot.ghostMode), ['ghost', 'ghost', 'ghost', 'ghost', 'ghost']);
});
