import assert from 'node:assert/strict';
import test from 'node:test';
import { Game } from '../src/game.js';

function startMatch(playerOptions = {}) {
  let now = 0;
  const map = { width: 16, height: 16, tiles: '.'.repeat(256) };
  const game = new Game({ map, now: () => now, startRange: 1 });
  game.configureGhosts({ ghostsEnabled: true });
  const connect = options => {
    const messages = [];
    const client = game.connect((type, fields) => messages.push({ type, fields }), options);
    return { client, messages, stats: () => messages.filter(({ type }) => type === 'combat_stats').map(({ fields }) => fields) };
  };
  const player = connect({ combatStats: true, binarySnapshots: true, collapseSnapshots: true, ghostControls: true, ...playerOptions });
  const legacy = connect();
  game.handle(player.client, { type: 'create_room', displayName: 'Player', requestId: 1 });
  const { room } = player.client;
  game.handle(legacy.client, { type: 'join_room', displayName: 'Teammate', requestId: 1, inviteCode: room.inviteCode });
  for (const { client } of [player, legacy]) game.handle(client, { type: 'client_ready', ready: true });
  game.handle(player.client, { type: 'start_match' });
  game.tick();
  room.botControllers.clear();
  for (const combatant of room.players) Object.assign(combatant, { x: 14, y: 14 });
  return { game, room, player, legacy, connect, tick() { now += 50; game.tick(); } };
}

test('personal combat totals count enemy hearts and knockouts, including ghost bombs', () => {
  const { game, room, player, legacy, tick } = startMatch();
  const owner = player.client.player;
  const teammate = legacy.client.player;
  const enemies = room.bots.filter(bot => bot.squadId !== owner.squadId);
  const [rival, otherRival] = enemies;
  const initial = { matchId: room.matchId, tick: 0, kills: 0, damage: 0 };
  assert.deepEqual(player.stats(), [initial]);
  assert.deepEqual(legacy.stats(), []);

  Object.assign(teammate, { x: 5, y: 6 });
  Object.assign(rival, { x: 7, y: 6, hp: 2, shield: true });
  const explode = (leaveTile = true) => {
    Object.assign(owner, { x: 6, y: 6 });
    assert.ok(room.combat.placeBomb(owner, room.tick));
    if (leaveTile) owner.y = 8;
    for (const bomb of room.combat.bombs.values()) bomb.detonateAtMs = 0;
    tick();
  };

  owner.hp = 2;
  explode(false);
  assert.equal(owner.hp, 1);
  assert.equal(teammate.hp, 3);
  assert.equal(rival.shield, false);
  assert.deepEqual(player.stats(), [initial]);

  explode();
  assert.equal(rival.hp, 2); // Invulnerability after losing the shield.
  assert.deepEqual(player.stats(), [initial]);
  rival.invulnerableUntilMs = 0;
  explode();
  assert.equal(rival.hp, 1);
  assert.deepEqual(player.stats().at(-1), { ...initial, tick: room.tick, damage: 1 });
  rival.invulnerableUntilMs = 0;
  owner.invulnerableUntilMs = 0;
  explode(false);
  assert.equal(owner.hp, 0);
  assert.deepEqual(player.stats().at(-1), { ...initial, tick: room.tick, kills: 1, damage: 2 });

  Object.assign(otherRival, { x: 7, y: 6, hp: 1 });
  game.handle(player.client, { type: 'knockout_choice', choice: 'ghost' });
  game.handle(player.client, { type: 'input', seq: 1, move: 'none', placeBomb: true });
  tick();
  assert.equal(owner.ghostMode, 'ghost');
  assert.equal(room.combat.bombs.size, 1);
  for (const bomb of room.combat.bombs.values()) bomb.detonateAtMs = 0;
  tick();
  assert.deepEqual(player.stats().at(-1), { ...initial, tick: room.tick, kills: 2, damage: 3 });
  assert.ok(game.controlMatch(room, 'end'));
  assert.deepEqual(player.stats().at(-1), { ...initial, tick: room.tick, kills: 2, damage: 3, targets: [
    { playerId: rival.playerId, damage: 2, killed: true },
    { playerId: otherRival.playerId, damage: 1, killed: true },
  ] }, 'report aggregates repeated hits and includes ghost bombs');
  assert.deepEqual(legacy.stats(), []);
});

test('the final damage is sent before results, survives resume and clears for the next match', () => {
  const { game, room, player, connect, tick } = startMatch();
  const owner = player.client.player;
  const rival = room.bots.find(bot => bot.squadId !== owner.squadId);
  for (const bot of room.bots) {
    if (bot === rival || bot.squadId === owner.squadId) continue;
    bot.hp = 0;
    bot.knockout = { cause: 'collapse', tick: room.tick };
  }
  Object.assign(rival, { x: 7, y: 6, hp: 1 });
  assert.ok(room.combat.placeBomb({ ...owner, x: 6, y: 6 }, room.tick));
  for (const bomb of room.combat.bombs.values()) bomb.detonateAtMs = 0;
  tick();

  assert.equal(room.phase, 'finished');
  const final = { matchId: room.matchId, tick: room.tick, kills: 1, damage: 1,
    targets: [{ playerId: rival.playerId, damage: 1, killed: true }] };
  assert.deepEqual(player.messages.at(-2), { type: 'combat_stats', fields: final });
  assert.equal(player.messages.at(-1).type, 'snapshot');

  const resumed = connect({ combatStats: true, binarySnapshots: true, collapseSnapshots: true });
  game.handle(resumed.client, { type: 'resume_match', token: player.client.resumeToken });
  assert.deepEqual(resumed.messages.map(({ type }) => type), ['match_start', 'combat_stats', 'snapshot']);
  assert.deepEqual(resumed.stats(), [final]);
  game.handle(resumed.client, { type: 'snapshot_sync', tick: room.tick });
  assert.deepEqual(resumed.stats(), [final, final]);

  assert.ok(game.controlMatch(room, 'reset'));
  assert.notEqual(room.matchId, final.matchId);
  assert.deepEqual(resumed.stats().at(-1), { matchId: room.matchId, tick: 0, kills: 0, damage: 0 });
});

test('the player who takes the last heart gets the kill and each hit credits its own damage', () => {
  const { game, room, player, legacy, tick } = startMatch();
  const first = player.client.player;
  const finisher = legacy.client.player;
  const [victim, collapsed] = room.bots.filter(bot => bot.squadId !== first.squadId);
  Object.assign(victim, { x: 7, y: 6, hp: 2 });
  Object.assign(collapsed, { x: 6, y: 7, hp: 2 });

  const blast = attacker => {
    assert.ok(room.combat.placeBomb({ ...attacker, x: 6, y: 6 }, room.tick));
    assert.equal(room.combat.detonateOwn(attacker, room.tick), 1);
    tick();
  };
  blast(first);
  assert.equal(victim.hp, 1);
  assert.equal(collapsed.hp, 1);

  // After invulnerability expires, the finisher hits the first victim. The other
  // victim dies to the ground falling away, outside any player's final attack.
  for (let i = 0; i < 20; i++) tick();
  Object.assign(collapsed, { x: 0, y: 0 });
  game.collapseWaves[0] = { atMs: (room.tick + 1) * 50, inset: 1 };
  blast(finisher);
  assert.equal(victim.knockout.ownerPlayerId, finisher.playerId);
  assert.equal(collapsed.knockout.cause, 'collapse');
  assert.deepEqual(room.combatStats.get(first.playerId), { kills: 0, damage: 2 });
  assert.deepEqual(room.combatStats.get(finisher.playerId), { kills: 1, damage: 1 });
});


test('chain damage is credited to the bomb that hit, even when another player set it off', () => {
  const { room, player, legacy, tick } = startMatch();
  const owner = player.client.player;
  const trigger = legacy.client.player;
  const rivals = room.bots.filter(bot => bot.squadId !== owner.squadId);
  // Both victims are outside the triggering bomb's range. The second bomb hits
  // both in the same tick and should produce one update with both kills.
  Object.assign(rivals[0], { x: 7, y: 6, hp: 1 });
  Object.assign(rivals[1], { x: 6, y: 7, hp: 1 });
  assert.ok(room.combat.placeBomb({ ...trigger, x: 5, y: 6 }, room.tick));
  room.combat.bombs.get(6 * room.combat.width + 5).detonateAtMs = 0;
  assert.ok(room.combat.placeBomb({ ...owner, x: 6, y: 6 }, room.tick));
  tick();

  assert.equal(player.stats().length, 2);
  assert.deepEqual(player.stats().at(-1), { matchId: room.matchId, tick: room.tick, kills: 2, damage: 2 });
  assert.deepEqual(room.combatStats.get(trigger.playerId), { kills: 0, damage: 0 });
  for (const rival of rivals.slice(0, 2)) assert.equal(rival.knockout.ownerPlayerId, owner.playerId);
});


for (const kickedStartsChain of [false, true]) {
  test(kickedStartsChain ? 'a kicked bomb chains into an untouched bomb without transferring credit'
    : 'an untouched bomb chains into a kicked bomb without stealing credit', () => {
    const { game, room, player, connect, tick } = startMatch();
    const kicker = player.client.player;
    const placer = room.bots.find(bot => bot.squadId !== kicker.squadId);
    const immune = room.bots.find(bot => bot !== placer && bot.squadId === placer.squadId);
    const otherPlacer = room.bots.find(bot => bot.squadId !== kicker.squadId && bot.squadId !== placer.squadId);
    const [plainVictim, kickedVictim] = room.bots.filter(bot =>
      ![kicker.squadId, placer.squadId, otherPlacer.squadId].includes(bot.squadId));
    Object.assign(plainVictim, { x: 5, y: 7, hp: 1 });
    Object.assign(kickedVictim, { x: 6, y: 7, hp: 1 });
    Object.assign(immune, { x: 6, y: 5, hp: 1 });
    assert.ok(room.combat.placeBomb({ ...otherPlacer, x: 5, y: 6 }, room.tick));
    assert.ok(room.combat.placeBomb({ ...placer, x: 7, y: 6 }, room.tick));
    const kickedBomb = room.combat.bombs.get(6 * room.combat.width + 7);
    assert.ok(room.combat.kickBomb(7, 6, [-1, 0], room.tick, kicker));
    tick();
    tick();
    assert.equal(kickedBomb.x, 6);
    assert.equal(room.combat.detonateOwn(kickedStartsChain ? placer : otherPlacer, room.tick), 1);
    tick();

    assert.equal(kickedVictim.knockout.ownerPlayerId, kicker.playerId);
    assert.equal(plainVictim.knockout.ownerPlayerId, otherPlacer.playerId);
    assert.equal(immune.hp, 1, 'immunity follows the original bomb placer');
    assert.deepEqual(player.stats().at(-1).kickedBombs, { kills: 1, damage: 1 });

    assert.ok(game.controlMatch(room, 'end'));
    const resumed = connect({ binarySnapshots: true, spectatorStats: true });
    game.handle(resumed.client, { type: 'resume_match', token: player.client.resumeToken });
    const { players } = resumed.messages.find(message => message.type === 'spectator_stats').fields;
    assert.deepEqual(new Map(players.map(({ playerId, kills, damage }) => [playerId, { kills, damage }])),
      new Map([[kicker.playerId, { kills: 1, damage: 1 }], [otherPlacer.playerId, { kills: 1, damage: 1 }]]));
  });
}


test('kicking another squad’s bomb credits the kicker for all other players hit', () => {
  const { game, room, player, legacy, connect, tick } = startMatch({ hitFeedback: true });
  const kicker = player.client.player;
  const teammate = legacy.client.player;
  const placer = room.bots.find(bot => bot.squadId !== kicker.squadId);
  const placersTeammate = room.bots.find(bot => bot !== placer && bot.squadId === placer.squadId);
  const [knockedOut, hurt] = room.bots.filter(bot => bot.squadId !== kicker.squadId && bot.squadId !== placer.squadId);
  Object.assign(kicker, { x: 4, y: 6, kick: true });
  Object.assign(knockedOut, { x: 7, y: 6, hp: 1 });
  Object.assign(hurt, { x: 6, y: 7, hp: 2 });
  Object.assign(teammate, { x: 6, y: 5, hp: 1 });
  assert.ok(room.combat.placeBomb({ ...placer, x: 5, y: 6 }, room.tick));
  const [bomb] = room.combat.bombs.values();

  game.handle(player.client, { type: 'input', seq: 1, move: 'right' });
  tick();
  game.handle(player.client, { type: 'input', seq: 2, move: 'none' });
  tick();
  tick();
  assert.equal(bomb.x, 6);

  // The kick changes credit and leaves capacity, remote control and immunity with the placer.
  Object.assign(placersTeammate, { x: 5, y: 6 });
  assert.ok(room.combat.hasBombLeft(kicker));
  assert.ok(!room.combat.hasBombLeft(placer));
  assert.equal(room.combat.detonateOwn(kicker, room.tick), 0);
  assert.equal(room.combat.detonateOwn(placer, room.tick), 1);
  tick();

  const knockout = { cause: 'bomb', tick: room.tick, bombId: bomb.bombId,
    ownerPlayerId: kicker.playerId, ownerSquadId: kicker.squadId };
  assert.deepEqual(knockedOut.knockout, knockout);
  assert.equal(hurt.hp, 1);
  assert.deepEqual(teammate.knockout, knockout, 'the placer still determines friendly fire');
  assert.equal(placersTeammate.hp, 3);
  assert.ok(room.combat.hasBombLeft(placer));
  const kickedBombs = { kills: 2, damage: 3 };
  assert.deepEqual(player.stats().at(-1), { matchId: room.matchId, tick: room.tick, kills: 2, damage: 3, kickedBombs });
  assert.deepEqual(room.combatStats.get(placer.playerId), { kills: 0, damage: 0 });
  const feedback = player.messages.filter(message => message.type === 'bomb_hits');
  assert.equal(feedback.length, 1);
  assert.deepEqual(new Map(feedback[0].fields.hits.map(hit => [hit.playerId, hit.hp])),
    new Map([[knockedOut.playerId, 0], [hurt.playerId, 1], [teammate.playerId, 0]]));

  const ownBombTarget = room.bots.find(bot => bot !== hurt && bot.hp > 0 && bot.squadId !== kicker.squadId);
  Object.assign(ownBombTarget, { x: 11, y: 6, hp: 1 });
  assert.ok(room.combat.placeBomb({ ...kicker, x: 9, y: 6 }, room.tick));
  assert.ok(room.combat.kickBomb(9, 6, [1, 0], room.tick, kicker));
  tick();
  tick();
  assert.equal(room.combat.detonateOwn(kicker, room.tick), 1);
  tick();
  const mixed = { matchId: room.matchId, tick: room.tick, kills: 3, damage: 4, kickedBombs };
  assert.deepEqual(player.stats().at(-1), mixed, 'moving your own bomb changes only the totals');

  assert.ok(game.controlMatch(room, 'end'));
  const final = player.stats().at(-1);
  assert.equal(final.tick, room.tick, 'the report arrives on the final tick even when damage does not change');
  assert.deepEqual(new Map(final.targets.map(({ playerId, damage, killed }) => [playerId, { damage, killed }])),
    new Map([[knockedOut.playerId, { damage: 1, killed: true }], [hurt.playerId, { damage: 1, killed: false }],
      [teammate.playerId, { damage: 1, killed: true }], [ownBombTarget.playerId, { damage: 1, killed: true }]]));
  const resumed = connect({ binarySnapshots: true, combatStats: true, spectatorStats: true });
  game.handle(resumed.client, { type: 'resume_match', token: player.client.resumeToken });
  assert.deepEqual(resumed.stats(), [final]);
  const table = resumed.messages.find(message => message.type === 'spectator_stats');
  assert.deepEqual(table.fields.players.find(entry => entry.playerId === kicker.playerId),
    { playerId: kicker.playerId, kills: 3, damage: 4 });
  assert.ok(game.controlMatch(room, 'reset'));
  assert.deepEqual(resumed.stats().at(-1), { matchId: room.matchId, tick: 0, kills: 0, damage: 0 });
});


test('the final personal report shows damage received even if the player dealt none', () => {
  const { game, room, player, legacy, connect, tick } = startMatch();
  const victim = player.client.player;
  const [first, finisher] = room.bots.filter(bot => bot.squadId !== victim.squadId);
  Object.assign(victim, { x: 7, y: 6, hp: 2, shield: true });

  const hit = attacker => {
    assert.ok(room.combat.placeBomb({ ...attacker, x: 6, y: 6 }, room.tick));
    room.combat.detonateOwn(attacker, room.tick);
    tick();
  };
  // A shield stops the first hit from counting. The next blast takes a heart.
  hit(finisher);
  assert.equal(victim.hp, 2);
  for (let i = 0; i < 20; i++) tick();
  hit(first);
  assert.equal(victim.hp, 1);
  for (let i = 0; i < 20; i++) tick();
  hit(finisher);
  assert.equal(victim.knockout.ownerPlayerId, finisher.playerId);
  assert.deepEqual(player.stats(), [{ matchId: room.matchId, tick: 0, kills: 0, damage: 0 }],
    'sources are private and kept until the match is over');

  assert.ok(game.controlMatch(room, 'end'));
  const final = { matchId: room.matchId, tick: room.tick, kills: 0, damage: 0,
    sources: [{ playerId: first.playerId, damage: 1, killed: false },
      { playerId: finisher.playerId, damage: 1, killed: true }] };
  assert.deepEqual(player.stats().at(-1), final);
  assert.deepEqual(legacy.stats(), []);

  const resumed = connect({ binarySnapshots: true, combatStats: true });
  game.handle(resumed.client, { type: 'resume_match', token: player.client.resumeToken });
  game.handle(resumed.client, { type: 'snapshot_sync', tick: room.tick });
  assert.deepEqual(resumed.stats(), [final, final]);
  assert.ok(game.controlMatch(room, 'reset'));
  assert.deepEqual(resumed.stats().at(-1), { matchId: room.matchId, tick: 0, kills: 0, damage: 0 });
});


test('spectating shares bot and human totals without sending a live table to active players', () => {
  const { game, room, player, legacy, tick } = startMatch({ spectatorStats: true });
  const owner = player.client.player;
  const bot = room.bots.find(candidate => candidate.squadId !== owner.squadId);
  const rival = room.bots.find(candidate => candidate.squadId !== bot.squadId);
  const spectatorStats = () => player.messages.filter(({ type }) => type === 'spectator_stats').map(({ fields }) => fields);

  const score = (killer, target, x, y) => {
    Object.assign(target, { x: x + 1, y, hp: 1 });
    assert.ok(room.combat.placeBomb({ ...killer, x, y }, room.tick));
    for (const bomb of room.combat.bombs.values()) bomb.detonateAtMs = 0;
    tick();
  };
  const humanTarget = room.bots.find(candidate => candidate.squadId !== owner.squadId && candidate !== bot && candidate !== rival);
  score(owner, humanTarget, 3, 3);
  score(bot, rival, 6, 6);
  assert.deepEqual(spectatorStats(), []);

  Object.assign(owner, { hp: 0, knockout: { cause: 'collapse', tick: room.tick } });
  tick();
  game.handle(player.client, { type: 'knockout_choice', choice: 'ghost' });
  tick();
  assert.equal(owner.ghostMode, 'ghost');
  assert.deepEqual(spectatorStats(), []);

  game.handle(player.client, { type: 'knockout_choice', choice: 'spectate' });
  tick();
  assert.equal(owner.ghostMode, 'spectating');
  const first = spectatorStats()[0];
  assert.equal(first.matchId, room.matchId);
  assert.equal(first.tick, room.tick);
  assert.deepEqual(first.players, [owner, bot].map(({ playerId }) => ({ playerId, kills: 1, damage: 1 })));
  assert.equal(player.messages.at(-1).type, 'snapshot');
  tick();
  assert.equal(spectatorStats().length, 1, 'nothing changed in the totals');
  game.handle(player.client, { type: 'snapshot_sync', tick: room.tick });
  assert.deepEqual(spectatorStats().at(-1), { ...first, tick: room.tick });

  const nextRival = room.bots.find(candidate => candidate.squadId !== bot.squadId && candidate.hp > 0);
  score(bot, nextRival, 9, 9);
  assert.deepEqual(spectatorStats().at(-1), {
    ...first, tick: room.tick, players: [first.players[0], { playerId: bot.playerId, kills: 2, damage: 2 }],
  });
  assert.ok(!legacy.messages.some(({ type }) => type === 'spectator_stats'));
});
