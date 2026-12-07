import test from 'node:test';
import assert from 'node:assert/strict';
import { Game } from '../src/game.js';

// Two humans in opposing squads on an open map, with the bots cleared away (#238).
function match({ firstHits = true, secondHits = true } = {}) {
  const map = { width: 100, height: 100, tiles: '.'.repeat(10_000) };
  const game = new Game({ map, now: () => 0 });
  const connect = hitFeedback => {
    const messages = [];
    const client = game.connect((type, fields) => {
      if (!Buffer.isBuffer(fields)) messages.push({ type, ...fields });
    }, { hitFeedback });
    return { client, messages, send: message => game.handle(client, message) };
  };
  const first = connect(firstHits);
  const second = connect(secondHits);
  first.send({ type: 'create_room', displayName: 'First', requestId: 1 });
  const { room } = first.client;
  second.send({ type: 'join_room', displayName: 'Second', requestId: 1, inviteCode: room.inviteCode });
  second.send({ type: 'switch_squad', squadId: [...room.squads.keys()][1] });
  for (const player of [first, second]) player.send({ type: 'client_ready', ready: true });
  first.send({ type: 'start_match' });
  game.tick();
  room.botControllers.clear();
  // Out of the way, but alive, so the match doesn't end when someone is knocked out.
  for (const bot of room.bots) Object.assign(bot, { x: 90, y: 90 });
  const me = first.client.player;
  const them = second.client.player;
  Object.assign(me, { x: 10, y: 10 });
  Object.assign(them, { x: 11, y: 10 });
  // Sets off a bomb owned by owner at (x, y) on the next tick.
  const explode = (owner, x, y) => {
    const { x: ox, y: oy } = owner;
    Object.assign(owner, { x, y });
    assert.ok(room.combat.placeBomb(owner, room.tick));
    Object.assign(owner, { x: ox, y: oy });
    for (const bomb of room.combat.bombs.values()) bomb.detonateAtMs = 0;
    for (const player of room.players) player.invulnerableUntilMs = 0;
    game.tick();
  };
  const hits = player => player.messages.filter(message => message.type === 'bomb_hits');
  return { game, room, first, second, me, them, explode, hits };
}

test('a bomb owner who opted in hears whom their bomb hit, before that tick\'s snapshot', () => {
  const { room, first, second, me, them, explode, hits } = match();
  const before = first.messages.length;
  explode(me, 10, 10);
  assert.equal(them.hp, 2);
  assert.equal(me.hp, 2, 'the owner stands in their own blast');
  const [message] = hits(first);
  assert.deepEqual(message, {
    type: 'bomb_hits', matchId: room.matchId, tick: room.tick, hits: [{ playerId: them.playerId, hp: 2 }]
  });
  const after = first.messages.slice(before).map(entry => entry.type);
  assert.ok(after.indexOf('bomb_hits') < after.indexOf('snapshot'), 'bomb_hits comes before the snapshot');
  assert.equal(hits(second).length, 0, 'the player who was hit gets no bomb_hits');
});

test('a knockout is reported with hp 0, and shields and self-hits are left out', () => {
  const { first, me, them, explode, hits } = match();
  them.shield = true;
  explode(me, 10, 10);
  assert.equal(them.hp, 3);
  assert.equal(hits(first).length, 0, 'a shield that absorbs the hit is not a hit');

  them.hp = 1;
  explode(me, 10, 10);
  assert.equal(them.hp, 0);
  assert.deepEqual(hits(first).at(-1).hits, [{ playerId: them.playerId, hp: 0 }]);
  assert.ok(hits(first).at(-1).hits.every(hit => hit.playerId !== me.playerId), 'your own bomb on you does not count');
});

test('clients that did not ask with hits=1 get no bomb_hits', () => {
  const { first, me, them, explode, hits } = match({ firstHits: false });
  explode(me, 10, 10);
  assert.equal(them.hp, 2);
  assert.equal(hits(first).length, 0);
});
