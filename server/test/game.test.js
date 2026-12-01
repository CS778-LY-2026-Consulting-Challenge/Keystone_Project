import test from 'node:test';
import assert from 'node:assert/strict';
import { Game, MAP } from '../src/game.js';
import { decode } from '../src/protocol.js';

function setup() {
  let now = 0;
  const game = new Game({ now: () => now });
  const clients = [0, 1].map(() => { const messages = []; const client = game.connect((type, data) => messages.push({ type, ...structuredClone(data) })); return { client, messages }; });
  game.handle(clients[0].client, { type: 'create_room', requestId: 1, displayName: 'A' });
  game.handle(clients[1].client, { type: 'join_room', requestId: 1, inviteCode: clients[0].client.room.inviteCode, displayName: 'B' });
  return { game, clients, advance(ms) { now += ms; }, start() { game.tick(); for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true }); } };
}
test('validation order, Unicode names and field types', () => {
  const parse = (m) => decode(Buffer.from(JSON.stringify(m)));
  for (const v of [undefined, '0', 0.5, true, -1, 9007199254740992]) assert.equal(parse({ v, type: 'unknown' }).error.code, 'INVALID_MESSAGE');
  assert.equal(parse({ v: 1, type: 'unknown' }).error.code, 'UNSUPPORTED_VERSION');
  for (const value of [null, [], 123]) assert.equal(parse(value).error.code, 'INVALID_MESSAGE');
  assert.equal(decode(Buffer.from('garbage')).error.code, 'INVALID_MESSAGE');
  assert.equal(decode(Buffer.from('{}'), true).error.code, 'INVALID_MESSAGE');
  const join = { v: 0, type: 'join_room', requestId: 1, inviteCode: ' ab12cd ', displayName: '😀'.repeat(24) };
  assert.equal(parse(join).message.inviteCode, 'AB12CD');
  assert.equal(parse({ ...join, displayName: '😀'.repeat(25) }).error.code, 'INVALID_NAME');
  assert.equal(parse({ ...join, displayName: 123 }).error.code, 'INVALID_MESSAGE');
  assert.equal(parse({ ...join, inviteCode: '!!!' }).error.code, 'ROOM_NOT_FOUND');
  assert.equal(parse({ ...join, requestId: 0 }).error.requestId, undefined);
  assert.equal(parse({ ...join, displayName: 'a\nb' }).error.requestId, 1);
});
test('readiness, initial state and server-authoritative movement', () => {
  const s = setup(), a = s.clients[0].client;
  s.game.handle(a, { type: 'input', seq: 999, move: 'right', placeBomb: false });
  assert.equal(a.highestSeq, 0);
  s.start();
  for (const c of s.clients) {
    assert.deepEqual(c.messages.slice(-2).map((m) => m.type), ['match_start', 'snapshot']);
    assert.equal(c.messages.at(-1).tick, 0);
    assert.equal(c.messages.at(-1).ackSeq, 0);
    assert.equal(c.messages.at(-2).map.tiles.length, MAP.width * MAP.height);
  }
  s.game.handle(a, { type: 'input', seq: 1, move: 'right', placeBomb: false, x: 999 });
  for (let i = 0; i < 20; i++) { s.advance(50); s.game.tick(); }
  assert.equal(a.player.x, 6); // five steps per second, independent of input count
  assert.equal(a.player.y, 1);
  assert.equal(s.clients[0].messages.at(-1).elapsedMs, 1000);
  assert.deepEqual(s.clients[0].messages.at(-1).players, s.clients[1].messages.at(-1).players);
  assert.equal(s.clients[1].messages.at(-1).ackSeq, 0);
});
test('burst folds to one pending input; stale seq does not overwrite or refresh hold', () => {
  const s = setup(); s.start(); const a = s.clients[0].client;
  for (let seq = 1; seq <= 120; seq++) s.game.handle(a, { type: 'input', seq, move: seq === 120 ? 'none' : 'right', placeBomb: seq === 50 });
  assert.deepEqual(a.pending, { move: 'none', placeBomb: true, lastSeq: 120 });
  s.game.tick(); assert.equal(a.pending, null); assert.equal(a.ackSeq, 120); assert.equal(a.player.x, 1);
  s.game.handle(a, { type: 'input', seq: 121, move: 'right', placeBomb: false }); s.game.tick();
  const x = a.player.x;
  s.advance(2000); s.game.handle(a, { type: 'input', seq: 121, move: 'right', placeBomb: false }); s.game.tick();
  assert.equal(a.move, 'none'); assert.equal(a.player.x, x); assert.equal(a.ackSeq, 121);
});
test('walls block movement but update facing; lobby and match cleanup', () => {
  const s = setup();s.start();const a=s.clients[0].client;
  s.game.handle(a,{type:'input',seq:1,move:'up',placeBomb:false});s.game.tick();
  assert.equal(a.player.y,1);assert.equal(a.player.facing,'up');assert.equal(a.ackSeq,1);
  s.game.disconnect(a);assert.equal(a.move,'none');assert.equal(a.room.members.size,2);
  s.game.disconnect(s.clients[1].client);assert.equal(s.game.rooms.size,0);
  const lobby=setup();lobby.game.disconnect(lobby.clients[0].client);lobby.game.tick();
  assert.equal(lobby.clients[1].messages.at(-1).seatCount,1);
});

test('non-string movement cannot crash validation through property-key coercion', () => {
  for (const move of [null, {}, { toString: null }, ['right'], 1, '__proto__']) {
    assert.equal(decode(Buffer.from(JSON.stringify({ v: 0, type: 'input', seq: 1, move, placeBomb: false }))).error.code, 'INVALID_MESSAGE');
  }
});
test('breakable walls block, key changes do not bypass movement cooldown', () => {
  const s=setup();s.start();const a=s.clients[0].client;
  Object.assign(a.player,{x:7,y:6});
  s.game.handle(a,{type:'input',seq:1,move:'right',placeBomb:false});s.game.tick();
  assert.equal(a.player.x,7);assert.equal(a.player.facing,'right');
  s.game.handle(a,{type:'input',seq:2,move:'down',placeBomb:false});s.game.tick();
  assert.equal(a.player.y,6);
  for(let i=0;i<3;i++)s.game.tick();assert.equal(a.player.y,7);
});
test('room capacity is enforced before admitting a hundredth player', () => {
  const game=new Game();const owner=game.connect(()=>{});
  game.handle(owner,{type:'create_room',requestId:1,displayName:'A'});
  for(let i=1;i<99;i++)game.handle(game.connect(()=>{}),{type:'join_room',requestId:1,displayName:'B',inviteCode:owner.room.inviteCode});
  const messages=[];const extra=game.connect((type,m)=>messages.push({type,...m}));
  game.handle(extra,{type:'join_room',requestId:2,displayName:'C',inviteCode:owner.room.inviteCode});
  assert.equal(messages.at(-1).code,'ROOM_FULL');assert.equal(extra.room,null);assert.equal(owner.room.members.size,99);
});

test('releasing and repressing cannot shorten the five-tiles-per-second cooldown', () => {
  const s = setup(); s.start(); const a = s.clients[0].client;
  for (let tick = 1; tick <= 20; tick++) {
    s.game.handle(a, { type: 'input', seq: tick, move: tick % 2 ? 'right' : 'none', placeBomb: false });
    s.advance(50); s.game.tick();
  }
  assert.equal(a.player.x, 6, 'tapping must not exceed the five steps allowed in one second');
  assert.equal(a.ackSeq, 20, 'a release is acknowledged even while movement is cooling down');
});

test('disconnect cleanup is idempotent and removes readiness blockers', () => {
  const s = setup();
  const extra = s.game.connect(() => {});
  s.game.handle(extra, { type: 'join_room', requestId: 1, displayName: 'C', inviteCode: s.clients[0].client.room.inviteCode });
  s.start();
  assert.equal(extra.room.phase, 'lobby', 'third member has not readied');
  s.game.disconnect(extra);
  s.game.tick();
  assert.equal(s.clients[0].client.room.phase, 'playing', 'two remaining ready clients can start');
  const messages = s.clients[0].messages.length;
  s.game.disconnect(extra);
  assert.equal(s.clients[0].messages.length, messages, 'transport error and close must not clean up twice');
});

test('duplicate lobby disconnect does not broadcast another state', () => {
  const s = setup();
  s.game.disconnect(s.clients[0].client);
  const messages = s.clients[1].messages.length;
  s.game.disconnect(s.clients[0].client);
  assert.equal(s.clients[1].messages.length, messages);
});

test('blank names and C0/C1 controls return correlated INVALID_NAME errors', () => {
  for (const displayName of ['   ', '', '\u007f', '\u0085', 'A\u009fB', 'A\u0000B']) {
    const result = decode(Buffer.from(JSON.stringify({ v: 0, type: 'create_room', requestId: 7, displayName })));
    assert.deepEqual(result.error, { code: 'INVALID_NAME', fatal: false, requestId: 7 });
  }
});

test('withdrawing lobby readiness updates peers and prevents start until ready again', () => {
  const s = setup(), [a, b] = s.clients.map(c => c.client);
  s.game.handle(a, { type: 'client_ready', ready: true });
  s.game.handle(a, { type: 'client_ready', ready: false });
  s.game.tick();
  const lobby = s.clients[1].messages.at(-1);
  assert.deepEqual(lobby.squadMembers[0], { playerId: a.player.playerId, displayName: 'A', ready: false });
  assert.equal(lobby.squadId, a.player.squadId);
  s.game.handle(b, { type: 'client_ready', ready: true });
  assert.equal(a.room.phase, 'lobby');
  assert.ok(s.clients.every(c => !c.messages.some(m => m.type === 'match_start')));
  s.game.handle(a, { type: 'client_ready', ready: true });
  assert.equal(a.room.phase, 'playing');
});

test('version errors take precedence while preserving valid request correlation', () => {
  for (const type of ['create_room', 'join_room', 'unknown', null]) {
    for (const requestId of [1, '1', null]) {
      const result = decode(Buffer.from(JSON.stringify({ v: 1, type, requestId, displayName: false })));
      assert.equal(result.error.code, 'UNSUPPORTED_VERSION'); assert.equal(result.error.fatal, true);
      const correlated = ['create_room', 'join_room'].includes(type) && requestId === 1;
      assert.equal(Object.hasOwn(result.error, 'requestId'), correlated);
    }
  }
});

test('lobby bursts coalesce and unchanged readiness produces no broadcast', () => {
  const s = setup(), [a, b] = s.clients.map(c => c.client);
  s.game.tick();
  const before = s.clients[1].messages.length;
  for (let i = 0; i < 240; i++) s.game.handle(a, { type: 'client_ready', ready: i % 2 === 0 });
  assert.equal(s.clients[1].messages.length, before);
  s.game.tick();
  assert.equal(s.clients[1].messages.length, before + 1);
  assert.equal(s.clients[1].messages.at(-1).squadMembers[0].ready, false);
  s.game.handle(a, { type: 'client_ready', ready: false });
  s.game.tick();
  assert.equal(s.clients[1].messages.length, before + 1);
  assert.equal(b.room.phase, 'lobby');
});

test('a departing seat is reusable before the next tick', () => {
  const game = new Game(), owner = game.connect(() => {});
  game.handle(owner, { type: 'create_room', requestId: 1, displayName: 'A' });
  const room = owner.room;
  for (let i = 1; i < 99; i++) game.handle(game.connect(() => {}),
    { type: 'join_room', requestId: 1, displayName: 'B', inviteCode: room.inviteCode });
  game.disconnect(owner);
  assert.equal(owner.connected, false);
  const replacement = game.connect(() => {});
  game.handle(replacement, { type: 'join_room', requestId: 1, displayName: 'C', inviteCode: room.inviteCode });
  assert.equal(replacement.room, room);
  assert.equal(room.members.size, 99);
});

test('supported movement speeds have constant whole-tick step intervals', () => {
  for (const movementSpeed of [0, -1, 0.5, 6, 13, 21, NaN, Infinity])
    assert.throws(() => new Game({ movementSpeed }), /Movement speed/);
  for (const movementSpeed of [1, 2, 4, 5, 10, 20]) {
    const game = new Game({ movementSpeed, now: () => 0 });
    const a = game.connect(() => {}), b = game.connect(() => {});
    game.handle(a, { type: 'create_room', requestId: 1, displayName: 'A' });
    game.handle(b, { type: 'join_room', requestId: 1, displayName: 'B', inviteCode: a.room.inviteCode });
    game.tick();
    for (const c of [a, b]) game.handle(c, { type: 'client_ready', ready: true });
    game.handle(a, { type: 'input', seq: 1, move: 'right', placeBomb: false });
    const steps = [];
    for (let tick = 1; steps.length < 4; tick++) {
      const x = a.player.x; game.tick();
      if (a.player.x !== x) steps.push(tick);
    }
    assert.deepEqual(steps.slice(1).map((tick, i) => tick - steps[i]), Array(3).fill(20 / movementSpeed));
  }
});

test('quick join broadcasts the initial membership before match start', () => {
  const { game, clients } = setup();
  for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true });
  game.tick();

  for (const { messages } of clients) {
    assert.deepEqual(messages.map(m => m.type), ['joined', 'lobby_state', 'match_start', 'snapshot']);
    assert.equal(messages[1].seatCount, 2);
    assert.deepEqual(messages[1].squadMembers.map(p => p.displayName), ['A', 'B']);
    assert.equal(messages[3].tick, 0);
  }
});

test('departure broadcasts the remaining membership before match start', () => {
  const { game, clients } = setup();
  const third = game.connect(() => {});
  game.handle(third, { type: 'join_room', requestId: 1, displayName: 'C', inviteCode: clients[0].client.room.inviteCode });
  for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true });
  game.tick();
  for (const { messages } of clients) assert.equal(messages.at(-1).seatCount, 3);

  game.disconnect(third);
  game.tick();
  for (const { messages } of clients) {
    assert.deepEqual(messages.slice(2).map(m => m.type), ['lobby_state', 'match_start', 'snapshot']);
    assert.equal(messages[2].seatCount, 2);
    assert.deepEqual(messages[2].squadMembers.map(p => p.displayName), ['A', 'B']);
    assert.deepEqual(messages[3].roster.map(p => p.displayName), ['A', 'B']);
    assert.equal(messages[4].tick, 0);
  }
});
