import test from 'node:test';
import assert from 'node:assert/strict';
import { on, once } from 'node:events';
import { WebSocket } from 'ws';
import { Game } from '../src/game.js';
import { createGameServer } from '../src/server.js';

// Two humans in opposing squads on an open map, with the bots out of the way (#238).
function match({ firstHits = true, secondHits = true, firstBinary = false, ghosts = false } = {}) {
  let now = 0;
  const map = { width: 100, height: 100, tiles: '.'.repeat(10_000) };
  const game = new Game({ map, now: () => now });
  if (ghosts) game.configureGhosts({ ghostsEnabled: true });
  const connect = (hitFeedback, options = {}) => {
    const messages = [];
    const client = game.connect((type, fields) => {
      if (!Buffer.isBuffer(fields)) messages.push({ type, ...fields });
    }, { hitFeedback, ghostControls: ghosts, ...options });
    const hits = () => messages.filter(message => message.type === 'bomb_hits');
    return { client, messages, hits, send: message => game.handle(client, message) };
  };
  const binary = { binarySnapshots: true, collapseSnapshots: true };
  const first = connect(firstHits, firstBinary ? binary : {});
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
  // Sets off the bombs out now on the next tick.
  const detonate = () => {
    for (const bomb of room.combat.bombs.values()) bomb.detonateAtMs = 0;
    for (const player of room.players) player.invulnerableUntilMs = 0;
    game.tick();
  };
  // Sets off a bomb owned by owner at (x, y) on the next tick.
  const explode = (owner, x, y) => {
    const { x: ox, y: oy } = owner;
    Object.assign(owner, { x, y });
    assert.ok(room.combat.placeBomb(owner, room.tick));
    Object.assign(owner, { x: ox, y: oy });
    detonate();
  };
  return { game, room, connect, first, second, me, them, explode, detonate, elapse: ms => { now += ms; } };
}

test('a bomb owner who opted in hears whom their bomb hit, before that tick\'s snapshot', () => {
  const { room, first, second, me, them, explode } = match();
  const before = first.messages.length;
  explode(me, 10, 10);
  assert.equal(them.hp, 2);
  assert.equal(me.hp, 2, 'the owner stands in their own blast');
  const [message] = first.hits();
  assert.deepEqual(message, {
    type: 'bomb_hits', matchId: room.matchId, tick: room.tick, hits: [{ playerId: them.playerId, hp: 2 }]
  });
  const after = first.messages.slice(before).map(entry => entry.type);
  assert.ok(after.indexOf('bomb_hits') < after.indexOf('snapshot'), 'bomb_hits comes before the snapshot');
  assert.equal(second.hits().length, 0, 'the player who was hit gets no bomb_hits');
});

test('a knockout is reported with hp 0, and shields and self-hits are left out', () => {
  const { first, me, them, explode } = match();
  them.shield = true;
  explode(me, 10, 10);
  assert.equal(them.hp, 3);
  assert.equal(first.hits().length, 0, 'a shield that absorbs the hit is not a hit');

  them.hp = 1;
  explode(me, 10, 10);
  assert.equal(them.hp, 0);
  assert.deepEqual(first.hits().at(-1).hits, [{ playerId: them.playerId, hp: 0 }]);
  assert.ok(first.hits().at(-1).hits.every(hit => hit.playerId !== me.playerId), 'your own bomb on you does not count');
});

test('one blast that hits several players sends one message with each once, and no squadmates', () => {
  const { room, first, me, them, explode } = match();
  const enemyBot = room.bots.find(bot => bot.squadId !== me.squadId && bot.squadId !== them.squadId);
  const squadmate = room.bots.find(bot => bot.squadId === me.squadId);
  Object.assign(enemyBot, { x: 9, y: 10 });
  Object.assign(squadmate, { x: 10, y: 11 });
  // Two of your bombs hit them on the same tick: one entry, with the hearts they have left.
  me.maxBombs = 2;
  assert.ok(room.combat.placeBomb(Object.assign(me, { x: 10, y: 10 }), room.tick));
  Object.assign(me, { x: 12, y: 10 });
  explode(me, 12, 10);
  assert.equal(first.hits().length, 1);
  const hits = first.hits()[0].hits;
  assert.deepEqual(hits.map(hit => hit.playerId).sort((a, b) => a - b), [them.playerId, enemyBot.playerId].sort((a, b) => a - b));
  assert.deepEqual(hits.find(hit => hit.playerId === them.playerId), { playerId: them.playerId, hp: them.hp });
  assert.equal(squadmate.hp, 3, 'squadmates take no damage from your bombs');
});

test('clients that did not ask with hits=1 get no bomb_hits', () => {
  const { first, me, them, explode } = match({ firstHits: false });
  explode(me, 10, 10);
  assert.equal(them.hp, 2);
  assert.equal(first.hits().length, 0);
});

test('a client whose binary snapshots are paused gets no bomb_hits, like no snapshot', () => {
  const { first, me, them, explode, elapse } = match({ firstBinary: true });
  elapse(5000);
  const before = first.messages.length;
  explode(me, 10, 10);
  assert.equal(them.hp, 2);
  assert.equal(first.hits().length, 0);
  assert.ok(!first.messages.slice(before).some(message => message.type === 'snapshot'));
});

test('a ghost\'s bombs count as the ghost player\'s', () => {
  const { game, first, me, them, detonate } = match({ ghosts: true });
  me.hp = 0;
  me.knockout = { cause: 'collapse', tick: 1 };
  game.tick();
  first.send({ type: 'knockout_choice', choice: 'ghost' });
  game.tick();
  assert.equal(me.ghostMode, 'ghost');
  Object.assign(me, { x: 10, y: 10 });
  first.send({ type: 'input', seq: 1, move: 'none', placeBomb: true });
  game.tick();
  detonate();
  assert.equal(them.hp, 2);
  assert.deepEqual(first.hits().at(-1).hits, [{ playerId: them.playerId, hp: 2 }]);
});

test('a client that resumes the match gets bomb_hits when its new connection asks', () => {
  const { connect, first, me, them, explode } = match({ firstBinary: true });
  const { resumeToken } = first.messages.find(message => message.type === 'match_start');
  const resumed = connect(true, { binarySnapshots: true, collapseSnapshots: true });
  resumed.send({ type: 'resume_match', token: resumeToken });
  assert.equal(resumed.client.player, me);
  explode(me, 10, 10);
  assert.deepEqual(resumed.hits().at(-1).hits, [{ playerId: them.playerId, hp: 2 }]);
  assert.equal(first.hits().length, 0, 'the old connection gets nothing');
});

test('a real WebSocket asks for bomb_hits with hits=1', { timeout: 5000 }, async t => {
  const server = createGameServer({ map: { width: 100, height: 100, tiles: '.'.repeat(10_000) } });
  t.after(() => server.close());
  const { port } = await server.listen(0);
  async function connect(query) {
    const ws = new WebSocket(`ws://127.0.0.1:${port}/ws?${query}`);
    const stream = on(ws, 'message', { signal: AbortSignal.timeout(4000) });
    await once(ws, 'open');
    const received = [];
    return { ws, stream, received, send: (type, fields = {}) => ws.send(JSON.stringify({ v: 0, type, ...fields })) };
  }
  // Reads messages until one passes match, keeping every JSON message it reads.
  async function wait(client, match) {
    for (;;) {
      const { value: [bytes, binary] } = await client.stream.next();
      if (binary) continue;
      const message = JSON.parse(bytes);
      client.received.push(message);
      if (match(message)) return message;
    }
  }
  const asked = await connect('hits=1');
  const plain = await connect('');
  asked.send('create_room', { requestId: 1, displayName: 'Asked' });
  const joined = await wait(asked, message => message.type === 'joined');
  plain.send('join_room', { requestId: 1, displayName: 'Plain', inviteCode: joined.inviteCode });
  await wait(plain, message => message.type === 'joined');
  plain.send('switch_squad', { squadId: [...server.game.rooms.get(joined.inviteCode).squads.keys()][1] });
  for (const client of [asked, plain]) client.send('client_ready', { ready: true });
  await wait(asked, message => message.type === 'lobby_state' && message.squadMembers.every(member => member.ready));
  asked.send('start_match');
  const start = await wait(asked, message => message.type === 'match_start');
  await wait(plain, message => message.type === 'match_start');

  // Each lands a hit with its own bomb: Asked's bomb hits Plain, and Plain's hits an enemy bot that only Plain's
  // blast reaches. Only Asked, who asked, hears of it.
  const room = [...server.game.rooms.values()].find(candidate => candidate.matchId === start.matchId);
  room.botControllers.clear();
  for (const bot of room.bots) Object.assign(bot, { x: 90, y: 90 });
  const [askedPlayer, plainPlayer] = ['Asked', 'Plain'].map(name => room.players.find(player => player.displayName === name));
  const bot = room.bots.find(candidate => candidate.squadId !== askedPlayer.squadId && candidate.squadId !== plainPlayer.squadId);
  Object.assign(askedPlayer, { x: 10, y: 10 });
  Object.assign(plainPlayer, { x: 11, y: 10 });
  Object.assign(bot, { x: 11, y: 12 });
  assert.ok(room.combat.placeBomb(askedPlayer, room.tick));
  Object.assign(plainPlayer, { y: 11 });
  assert.ok(room.combat.placeBomb(plainPlayer, room.tick));
  Object.assign(plainPlayer, { y: 10 });
  for (const player of room.players) player.invulnerableUntilMs = 0;
  for (const bomb of room.combat.bombs.values()) bomb.detonateAtMs = 0;
  const hits = await wait(asked, message => message.type === 'bomb_hits');
  assert.ok(hits.hits.some(hit => hit.playerId === plainPlayer.playerId));
  await wait(plain, message => message.type === 'snapshot' && message.tick >= hits.tick);
  assert.ok(bot.hp < 3, 'Plain\'s bomb hit the bot, so Plain had a hit to hear of');
  assert.ok(!plain.received.some(message => message.type === 'bomb_hits'), 'no bomb_hits without hits=1');
  await Promise.all([asked, plain].map(client => client.stream.return()));
});
