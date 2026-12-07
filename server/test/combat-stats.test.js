import assert from 'node:assert/strict';
import test from 'node:test';
import { Game } from '../src/game.js';

function startMatch() {
  let now = 0;
  const map = { width: 16, height: 16, tiles: '.'.repeat(256) };
  const game = new Game({ map, now: () => now, startRange: 1 });
  game.configureGhosts({ ghostsEnabled: true });
  const connect = options => {
    const messages = [];
    const client = game.connect((type, fields) => messages.push({ type, fields }), options);
    return { client, messages, stats: () => messages.filter(({ type }) => type === 'combat_stats').map(({ fields }) => fields) };
  };
  const player = connect({ combatStats: true, binarySnapshots: true, collapseSnapshots: true, ghostControls: true });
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
  const final = { matchId: room.matchId, tick: room.tick, kills: 1, damage: 1 };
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
