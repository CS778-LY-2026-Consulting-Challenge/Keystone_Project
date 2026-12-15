import test from 'node:test';
import assert from 'node:assert/strict';
import { Game, HEAL_COOLDOWN_MS, MAP, MAX_SEATS, ROOM_CAPACITY, SQUAD_SIZE } from '../src/game.js';
import { getMap, TERRAIN } from '../src/maps.js';
import { decode } from '../src/protocol.js';
import { CHARACTERS } from '../src/roster.js';

function setup(options = {}) {
  let now = 0;
  const game = new Game({ powerUpShare: 0, fuseMs: 3000, startRange: 1, ...options, now: () => now });
  const clients = [0, 1].map(() => { const messages = []; const client = game.connect((type, data) => messages.push({ type, ...structuredClone(data) })); return { client, messages }; });
  game.handle(clients[0].client, { type: 'create_room', requestId: 1, displayName: 'A' });
  game.handle(clients[1].client, { type: 'join_room', requestId: 1, inviteCode: clients[0].client.room.inviteCode, displayName: 'B' });
  return {
    game, clients, advance(ms) { now += ms; },
    start() {
      game.tick();
      for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true });
      game.tick();
      game.handle(clients[0].client, { type: 'start_match' });
      game.tick();
    }
  };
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
  assert.equal(parse({ v: 0, type: 'switch_squad', squadId: 7 }).message.squadId, 7);
  for (const squadId of [undefined, 0, -1, 1.5, '7']) {
    assert.equal(parse({ v: 0, type: 'switch_squad', squadId }).error.code, 'INVALID_MESSAGE');
  }
  assert.equal(parse({ ...join, squadId: 7 }).message.squadId, 7);
  const create = { v: 0, type: 'create_room', requestId: 1, displayName: 'A' };
  for (const request of [join, create]) {
    assert.equal(parse({ ...request, character: 'knight' }).message.character, 'knight');
    assert.ok(!('character' in parse({ ...request, character: 'no_such_character' }).message), 'an unknown character is dropped');
    for (const character of [null, 7, true, ['knight']]) {
      const { error } = parse({ ...request, character });
      assert.equal(error.code, 'INVALID_MESSAGE');
      assert.equal(error.requestId, 1);
    }
  }
  for (const squadId of [null, 0, -1, 1.5, '7']) {
    const { error } = parse({ ...join, squadId });
    assert.equal(error.code, 'INVALID_MESSAGE');
    assert.equal(error.requestId, 1);
  }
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
    const { width, height, tiles } = c.messages.at(-2).map;
    assert.deepEqual([width, height], [100, 100]);
    assert.equal(tiles.length, width * height);
  }
  Object.assign(a.player, { x: 1, y: 1 });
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
  const spawnX = a.player.x;
  for (let seq = 1; seq <= 120; seq++) s.game.handle(a, { type: 'input', seq, move: seq === 120 ? 'none' : 'right', placeBomb: seq === 50 });
  assert.deepEqual(a.pending, { move: 'none', placeBomb: true, detonate: false, throwBomb: false, lastSeq: 120 });
  s.game.tick(); assert.equal(a.pending, null); assert.equal(a.ackSeq, 120); assert.equal(a.player.x, spawnX);
  s.game.handle(a, { type: 'input', seq: 121, move: 'right', placeBomb: false }); s.game.tick();
  const x = a.player.x;
  s.advance(2000); s.game.handle(a, { type: 'input', seq: 121, move: 'right', placeBomb: false }); s.game.tick();
  assert.equal(a.move, 'none'); assert.equal(a.player.x, x); assert.equal(a.ackSeq, 121);
});

test('collapse warns five seconds early, applies tile deltas and preserves the final arena', () => {
  const s = setup();
  s.start();
  const { client, messages } = s.clients[0];
  const room = client.room;
  room.botControllers.clear();
  const stepAt = ms => {
    room.tick = ms / 50 - 1;
    s.game.tick();
    return messages.at(-1);
  };
  const [outerPlayer, ...innerPlayers] = room.players;
  Object.assign(outerPlayer, { x: 1, y: 1 });
  for (const player of innerPlayers) Object.assign(player, { x: 49, y: 49 });
  room.combat.placeBomb(outerPlayer, 1199);

  assert.equal(stepAt(54_950).collapseWarning, null);
  assert.deepEqual(stepAt(55_000).collapseWarning, { currentInset: 0, nextInset: 5 });
  assert.equal(stepAt(59_950).tileChanges.length, 0);
  const firstWave = stepAt(60_000);
  assert.equal(firstWave.collapseWarning, null);
  assert.equal(firstWave.tileChanges.length, 1900);
  assert.ok(firstWave.tileChanges.every(change => change.tile === '~'));
  assert.equal(firstWave.bombs.length, 0);
  assert.equal(room.combat.isOpenFloor(1, 1), false);
  assert.deepEqual(outerPlayer.knockout, { cause: 'collapse', tick: 1200 });
  assert.equal(stepAt(60_050).tileChanges.length, 0);

  for (let ms = 75_000; ms <= 165_000; ms += 15_000) stepAt(ms);
  const finalWarning = stepAt(175_000);
  assert.equal(finalWarning.finalStage, true);
  assert.deepEqual(finalWarning.collapseWarning, { currentInset: 40, nextInset: 45 });
  assert.equal(stepAt(180_000).tileChanges.length, 300);
  assert.equal(room.combat.tiles.filter(tile => tile !== '~').length, 100);
  assert.equal(stepAt(299_950).result, null);
  assert.deepEqual(stepAt(300_000).result, { winnerSquadId: null, reason: 'time_limit' });
});

test('all surviving squads share first place at the time limit regardless of hearts', () => {
  const s = setup();
  s.start();
  const { client, messages } = s.clients[0];
  const room = client.room;
  room.botControllers.clear();
  const homeSquad = client.player.squadId;
  const squads = new Set(room.players.map(player => player.squadId));
  squads.delete(homeSquad);
  const [second, third] = squads;
  const health = new Map([[homeSquad, [1, 1, 2]], [second, [3, 0, 0]], [third, [2, 1, 0]]]);
  for (const player of room.players) {
    Object.assign(player, { x: 49, y: 49, hp: health.get(player.squadId)?.shift() ?? 0 });
  }
  room.tick = 5999;
  s.game.tick();
  const final = messages.at(-1);
  assert.deepEqual(final.result, { winnerSquadId: null, reason: 'time_limit' });
  assert.equal(final.squadRank, 1);
  assert.equal(final.standings.length, 33);
  assert.deepEqual(new Set(final.standings.filter(entry => entry.rank === 1).map(entry => entry.squadId)),
    new Set([homeSquad, second, third]));
  assert.equal([...room.squadRanks.values()].filter(rank => rank === 4).length, 30);
});

test('collapse settles both surviving squads together and freezes the match', () => {
  for (const survivorEscapes of [true, false]) {
    const s = setup();
    s.start();
    const { client, messages } = s.clients[0];
    const room = client.room;
    room.botControllers.clear();
    const first = room.players[0];
    const other = room.players.find(player => player.squadId !== first.squadId);
    for (const player of room.players) Object.assign(player, { hp: 0 });
    Object.assign(first, { hp: 3, x: 1, y: 1 });
    Object.assign(other, { hp: 3, x: survivorEscapes ? 11 : 1, y: survivorEscapes ? 11 : 1 });
    room.tick = 1199;
    s.game.tick();
    assert.deepEqual(messages.at(-1).result, survivorEscapes
      ? { winnerSquadId: other.squadId, reason: 'last_squad' }
      : { winnerSquadId: null, reason: 'all_eliminated' });
    assert.equal(room.squadRanks.get(first.squadId), survivorEscapes ? 2 : 1);
    assert.equal(room.squadRanks.get(other.squadId), 1);
    const messageCount = messages.length;
    s.game.tick();
    assert.equal(messages.length, messageCount);
  }
});

test('collapse and bomb eliminations on the same tick settle together and honor custom timing', () => {
  const s = setup();
  s.start();
  const { client, messages } = s.clients[0];
  const room = client.room;
  room.botControllers.clear();
  const collapseVictim = room.players[0];
  const bombVictim = room.players.find(player => player.squadId !== collapseVictim.squadId);
  const attacker = room.players.find(player => player.squadId !== collapseVictim.squadId && player.squadId !== bombVictim.squadId);
  for (const player of room.players) Object.assign(player, { hp: 0 });
  Object.assign(collapseVictim, { hp: 3, x: 1, y: 1 });
  Object.assign(bombVictim, { hp: 1, x: 49, y: 49, invulnerableUntilMs: 0 });
  Object.assign(attacker, { x: 49, y: 49 });
  room.combat.placeBomb(attacker, 1140); // detonates at tick 1200 (60_000 ms), exact Wave 1 collapse tick

  room.tick = 1199;
  s.game.tick();
  assert.equal(collapseVictim.knockout.cause, 'collapse');
  assert.equal(bombVictim.knockout.cause, 'bomb');
  assert.deepEqual(messages.at(-1).result, { winnerSquadId: collapseVictim.squadId, reason: 'all_eliminated' });
  assert.equal(room.squadRanks.get(collapseVictim.squadId), 1);
  assert.equal(room.squadRanks.get(bombVictim.squadId), 2);

  // Custom collapse schedule and validation.
  assert.throws(() => new Game({ collapseStartMs: 4000 }));
  assert.throws(() => new Game({ collapseIntervalMs: 4000 }));
  assert.throws(() => new Game({ collapseStartMs: 10_000, collapseIntervalMs: 8_000, matchDurationMs: 70_000 }));
  const fast = setup({ collapseStartMs: 10_000, collapseIntervalMs: 8_000, matchDurationMs: 90_000 });
  fast.start();
  const fastStart = fast.clients[0].messages.find(message => message.type === 'match_start');
  assert.equal(fastStart.matchDurationMs, 90_000);
  assert.equal(fastStart.finalStageAtMs, 69_000);
  const fastRoom = fast.clients[0].client.room;
  for (const player of fastRoom.players) Object.assign(player, { x: 49, y: 49 });
  fastRoom.tick = 99; // 5_000 ms
  fast.game.tick();
  assert.deepEqual(fast.clients[0].messages.at(-1).collapseWarning, { currentInset: 0, nextInset: 5 });
  assert.equal(fast.clients[0].messages.at(-1).remainingMs, 85_000);
  fastRoom.tick = 199; // 10_000 ms
  fast.game.tick();
  assert.equal(fast.clients[0].messages.at(-1).tileChanges.length, 1900);
});
test('walls block movement but update facing; lobby and match cleanup', () => {
  const s = setup();s.start();const a=s.clients[0].client;
  Object.assign(a.player, { x: 1, y: 1 });
  s.game.handle(a,{type:'input',seq:1,move:'up',placeBomb:false});s.game.tick();
  assert.equal(a.player.y,1);assert.equal(a.player.facing,'up');assert.equal(a.ackSeq,1);
  s.game.disconnect(a);assert.equal(a.move,'none');assert.equal(a.room.members.size,2);
  s.game.disconnect(s.clients[1].client);
  s.advance(9_999); s.game.tick();
  assert.equal(s.game.rooms.size, 1);
  assert.equal(a.player.hp, 3);
  s.advance(1); s.game.tick();
  assert.equal(a.player.hp, 0);
  assert.equal(s.game.rooms.size, 0);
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
  const wall = MAP.tiles.indexOf('+');
  const x = wall % MAP.width - 1;
  const y = Math.floor(wall / MAP.width);
  Object.assign(a.player, { x, y });
  s.game.handle(a,{type:'input',seq:1,move:'right',placeBomb:false});s.game.tick();
  assert.equal(a.player.x,x);assert.equal(a.player.facing,'right');
  s.game.handle(a,{type:'input',seq:2,move:'down',placeBomb:false});s.game.tick();
  assert.equal(a.player.y,y);
  for(let i=0;i<3;i++)s.game.tick();assert.equal(a.player.y,y+1);
});
test('detonating a bomb publishes the broken wall and clears it for the next movement tick', () => {
  const s = setup({ movementSpeed: 20 });
  const { client, messages } = s.clients[0];
  s.start();
  client.room.botControllers.clear();
  const latest = () => messages.at(-1);
  const { players, bombs, explosions, tileChanges } = latest();
  assert.deepEqual({ bombs, explosions, tileChanges }, { bombs: [], explosions: [], tileChanges: [] });
  const owner = players.find(player => player.playerId === client.player.playerId);
  assert.equal(owner.hp, 3);
  assert.equal(owner.invulnerableUntilMs, 0);
  assert.equal(Object.hasOwn(owner, 'knockout'), false);

  const { width, tiles } = messages.find(message => message.type === 'match_start').map;
  const wallTile = tiles.indexOf('+');
  assert.ok(wallTile > 0 && tiles[wallTile - 1] === '.');
  const wall = { x: wallTile % width, y: Math.floor(wallTile / width) };
  Object.assign(client.player, { x: wall.x - 1, y: wall.y });
  s.game.handle(client, { type: 'input', seq: 1, move: 'none', placeBomb: true });
  for (let tick = 1; tick <= 60; tick++) s.game.tick();
  assert.equal(latest().bombs.length, 1);
  assert.deepEqual(latest().tileChanges, []);

  s.game.handle(client, { type: 'input', seq: 2, move: 'right', placeBomb: false });
  s.game.tick();
  assert.equal(latest().tick, 61);
  assert.equal(client.player.x, wall.x - 1);
  assert.deepEqual(latest().bombs, []);
  assert.ok(latest().explosions[0].cells.some(cell => cell.x === wall.x && cell.y === wall.y));
  assert.deepEqual(latest().tileChanges, [{ ...wall, tile: '.' }]);

  s.game.tick();
  assert.equal(client.player.x, wall.x);
  assert.deepEqual(latest().tileChanges, []);
});
test('players can leave a bomb tile but cannot enter it until the tick after detonation', () => {
  const s = setup({ movementSpeed: 20 });
  const [owner, teammate] = s.clients.map(({ client }) => client);
  const newcomer = s.game.connect(() => {});
  s.game.handle(newcomer, { type: 'join_room', requestId: 1, inviteCode: owner.room.inviteCode, displayName: 'C' });
  s.game.handle(newcomer, { type: 'client_ready', ready: true });
  s.start();
  owner.room.botControllers.clear();
  const latest = () => s.clients[0].messages.at(-1);
  const input = (client, seq, move, placeBomb = false) => {
    s.game.handle(client, { type: 'input', seq, move, placeBomb });
  };
  Object.assign(owner.player, { x: 5, y: 5 });
  Object.assign(teammate.player, { x: 5, y: 5 });
  Object.assign(newcomer.player, { x: 5, y: 6 });

  input(owner, 1, 'none', true);
  s.game.tick();
  assert.equal(latest().bombs.length, 1);

  input(owner, 2, 'left');
  input(newcomer, 1, 'up');
  s.game.tick();
  assert.equal(owner.player.x, 4);
  assert.equal(teammate.player.x, 5);
  assert.equal(newcomer.player.y, 6);

  input(owner, 3, 'right');
  input(teammate, 1, 'right');
  s.game.tick();
  assert.equal(owner.player.x, 4);
  assert.equal(owner.player.facing, 'right');
  assert.equal(teammate.player.x, 6);

  input(teammate, 2, 'left');
  s.game.tick();
  assert.equal(teammate.player.x, 6);

  for (let tick = 5; tick <= 61; tick++) s.game.tick();
  assert.equal(latest().tick, 61);
  assert.equal(latest().bombs.length, 0);
  assert.equal(latest().explosions.length, 1);
  assert.equal(newcomer.player.y, 6);

  s.game.tick();
  assert.equal(newcomer.player.y, 5);
});
// Keep the original squad positions in assertions while ignoring trailing empty squads.
function occupiedSquads(squads) {
  return squads.map(squad => squad.members.map(member => member.displayName))
    .slice(0, squads.findLastIndex(squad => squad.members.length > 0) + 1);
}

test('invite links admit three friends to the same squad and start a second squad for the fourth', () => {
  const { game, clients } = setup({ inviteBaseUrl: 'http://localhost:8000/dev/?mode=local' });
  const [owner, friend] = clients;
  const invite = new URL(owner.messages[0].inviteUrl);
  const code = invite.searchParams.get('invite');
  assert.match(code, /^[A-Z0-9]{6}$/);
  assert.equal(code, owner.messages[0].inviteCode);
  assert.equal(invite.origin + invite.pathname, 'http://localhost:8000/dev/');
  assert.equal(invite.searchParams.get('mode'), 'local');

  const messages = [];
  const third = game.connect((type, fields) => messages.push({ type, ...fields }));
  game.handle(third, { type: 'join_room', requestId: 1, displayName: 'C', inviteCode: code });
  for (const joined of [friend.messages[0], messages[0]]) {
    assert.equal(joined.roomId, owner.messages[0].roomId);
    assert.equal(joined.squadId, owner.messages[0].squadId);
    assert.equal(joined.inviteUrl, invite.href);
  }
  const fourth = [];
  game.handle(game.connect((type, fields) => fourth.push({ type, ...fields })),
    { type: 'join_room', requestId: 2, displayName: 'D', inviteCode: code });
  assert.equal(fourth[0].type, 'joined');
  assert.equal(fourth[0].roomId, owner.messages[0].roomId);
  assert.notEqual(fourth[0].squadId, owner.messages[0].squadId);
  assert.equal(third.room.members.size, 4);
  assert.equal(third.room.squads.size, ROOM_CAPACITY / SQUAD_SIZE);
  assert.deepEqual([...third.room.squads.values()].map(squad => squad.size), [3, 1, ...Array(third.room.squads.size - 2).fill(0)]);
});

test('players switch to a squad with a free seat while the room is in the lobby', () => {
  const { game, clients, advance } = setup();
  const [host, guest] = clients;
  game.tick();
  const lobby = () => guest.messages.findLast(message => message.type === 'lobby_state');
  const squadIds = lobby().squads.map(squad => squad.squadId);
  assert.equal(squadIds.length, ROOM_CAPACITY / SQUAD_SIZE);
  assert.deepEqual(occupiedSquads(lobby().squads), [['A', 'B']]);

  game.handle(guest.client, { type: 'switch_squad', squadId: squadIds[4] });
  game.tick();
  for (const { messages } of clients) {
    const state = messages.findLast(message => message.type === 'lobby_state');
    assert.deepEqual(occupiedSquads(state.squads), [['A'], [], [], [], ['B']]);
  }
  assert.equal(lobby().squadId, squadIds[4]);
  assert.deepEqual(lobby().squadMembers.map(member => member.displayName), ['B']);
  assert.equal(guest.client.player.squadId, squadIds[4]);

  // The next joiner still takes the first squad with a free seat.
  const late = game.connect(() => {});
  game.handle(late, { type: 'join_room', requestId: 1, displayName: 'C', inviteCode: host.client.room.inviteCode });
  assert.equal(late.player.squadId, squadIds[0]);

  // Switching to the same squad changes nothing; a full or unknown squad is refused.
  const before = guest.messages.length;
  game.handle(guest.client, { type: 'switch_squad', squadId: squadIds[4] });
  assert.equal(guest.messages.length, before);
  for (const name of ['D', 'E']) {
    const member = game.connect(() => {});
    game.handle(member, { type: 'join_room', requestId: 1, displayName: name, inviteCode: host.client.room.inviteCode });
  }
  advance(250);
  game.tick();
  assert.deepEqual(occupiedSquads(lobby().squads), [['A', 'C', 'D'], ['E'], [], [], ['B']]);
  game.handle(guest.client, { type: 'switch_squad', squadId: squadIds[0] });
  assert.equal(guest.messages.at(-1).code, 'SQUAD_FULL');
  assert.equal(guest.messages.at(-1).fatal, false);
  game.handle(guest.client, { type: 'switch_squad', squadId: 999 });
  assert.equal(guest.messages.at(-1).code, 'INVALID_ACTION');
  assert.equal(guest.client.player.squadId, squadIds[4]);

  // Players play in the squad they switched to, and the match ignores empty squads.
  for (const member of host.client.room.members) game.handle(member, { type: 'client_ready', ready: true });
  game.handle(host.client, { type: 'start_match' });
  game.tick();
  const start = guest.messages.findLast(message => message.type === 'match_start');
  assert.equal(start.roster.length, MAX_SEATS);
  assert.equal(start.roster.filter(player => player.squadId === squadIds[4]).length, SQUAD_SIZE);
  assert.ok(!start.roster.some(player => player.squadId === squadIds[2]));
  game.handle(guest.client, { type: 'switch_squad', squadId: squadIds[1] });
  assert.equal(guest.messages.at(-1).code, 'INVALID_ACTION');
});

test('a player who rejoins the lobby gets back the squad they chose while it has a free seat', () => {
  const { game, clients } = setup();
  const [host, guest] = clients;
  const room = host.client.room;
  const squadIds = [...room.squads.keys()];
  const join = (displayName, squadId) => {
    const messages = [];
    const next = game.connect((type, fields) => messages.push({ type, ...structuredClone(fields) }));
    game.handle(next, { type: 'join_room', requestId: 1, displayName, inviteCode: room.inviteCode, squadId });
    return { client: next, messages };
  };

  game.handle(guest.client, { type: 'switch_squad', squadId: squadIds[2] });
  game.disconnect(guest.client);
  const back = join('B', squadIds[2]);
  assert.equal(back.messages[0].type, 'joined');
  assert.equal(back.messages[0].squadId, squadIds[2]);
  game.handle(back.client, { type: 'client_ready', ready: true });
  game.tick();
  const lobby = back.messages.findLast(message => message.type === 'lobby_state');
  assert.deepEqual(occupiedSquads(lobby.squads), [['A'], [], ['B']]);

  // A full squad, an unknown squad and create_room fall back to the first squad with a free seat.
  for (const name of ['C', 'D']) join(name, squadIds[2]);
  assert.equal(room.squads.get(squadIds[2]).size, SQUAD_SIZE);
  assert.equal(join('E', squadIds[2]).client.player.squadId, squadIds[0]);
  assert.equal(join('F', 999).client.player.squadId, squadIds[0]);
  const created = game.connect(() => {});
  game.handle(created, { type: 'create_room', requestId: 1, displayName: 'G', squadId: squadIds[2] });
  assert.notEqual(created.room, room);
  assert.equal(created.player.squadId, [...created.room.squads.keys()][0]);
});

test('joiners fill squads of three in order, a full room rejects the next one, and every squad plays', () => {
  const capacity = 7;
  const { game, clients } = setup({ roomCapacity: capacity });
  const code = clients[0].client.room.inviteCode;
  const players = [...clients];
  for (const displayName of ['C', 'D', 'E', 'F', 'G']) {
    const messages = [];
    const client = game.connect((type, fields) => messages.push({ type, ...structuredClone(fields) }));
    game.handle(client, { type: 'join_room', requestId: 1, displayName, inviteCode: code });
    players.push({ client, messages });
  }
  const squadOf = ({ client }) => client.player.squadId;
  const [first, second, third] = [players[0], players[3], players[6]].map(squadOf);
  assert.equal(new Set([first, second, third]).size, 3);
  assert.deepEqual(players.map(squadOf), [first, first, first, second, second, second, third]);

  const rejected = [];
  const extra = game.connect((type, fields) => rejected.push({ type, ...fields }));
  game.handle(extra, { type: 'join_room', requestId: 2, displayName: 'H', inviteCode: code });
  assert.equal(rejected[0].code, 'ROOM_FULL');
  assert.equal(rejected[0].requestId, 2);
  assert.equal(rejected[0].fatal, false);
  assert.equal(extra.room, null);

  // A departure frees a seat in the first squad, and the next arrival takes it.
  const leaving = players.splice(1, 1)[0];
  game.disconnect(leaving.client);
  const late = { messages: [] };
  late.client = game.connect((type, fields) => late.messages.push({ type, ...structuredClone(fields) }));
  game.handle(late.client, { type: 'join_room', requestId: 3, displayName: 'H', inviteCode: code });
  assert.equal(squadOf(late), first);
  players.push(late);

  game.tick();
  for (const player of players) {
    const lobby = player.messages.findLast(message => message.type === 'lobby_state');
    assert.equal(lobby.seatCount, capacity);
    assert.equal(lobby.maxSeats, capacity);
    assert.equal(lobby.hostPlayerId, players[0].client.player.playerId);
    assert.equal(lobby.squadId, squadOf(player));
    assert.deepEqual(lobby.squads.map(squad => squad.squadId), [first, second, third]);
    assert.deepEqual(lobby.squads.map(squad => squad.members.map(member => member.displayName)),
      [['A', 'C', 'H'], ['D', 'E', 'F'], ['G']]);
    assert.deepEqual(lobby.squadMembers, lobby.squads.find(squad => squad.squadId === squadOf(player)).members);
  }

  for (const { client } of players) game.handle(client, { type: 'client_ready', ready: true });
  game.handle(players[0].client, { type: 'start_match' });
  game.tick();
  const start = players[0].messages.findLast(message => message.type === 'match_start');
  assert.equal(start.roster.length, MAX_SEATS);
  for (const player of players) {
    assert.equal(player.messages.findLast(message => message.type === 'match_start').matchId, start.matchId);
  }
  const squadSizes = new Map();
  for (const { squadId } of start.roster) squadSizes.set(squadId, (squadSizes.get(squadId) ?? 0) + 1);
  assert.equal(squadSizes.size, MAX_SEATS / SQUAD_SIZE);
  assert.ok([...squadSizes.values()].every(size => size === SQUAD_SIZE));
  const room = players[0].client.room;
  assert.deepEqual([first, second, third].map(squadId => room.bots.filter(bot => bot.squadId === squadId).length), [0, 0, 2]);
});

test('ready players below the room capacity wait for the host', () => {
  const game = new Game();
  const members = Array.from({ length: SQUAD_SIZE + 1 }, () => game.connect(() => {}));
  game.handle(members[0], { type: 'create_room', requestId: 1, displayName: 'A' });
  for (const member of members.slice(1)) {
    game.handle(member, { type: 'join_room', requestId: 1, displayName: 'B', inviteCode: members[0].room.inviteCode });
  }
  for (const member of members) game.handle(member, { type: 'client_ready', ready: true });
  game.tick();
  assert.ok(members.length < ROOM_CAPACITY);
  assert.equal(members[0].room.countdownEndsAt, null);
  assert.throws(() => new Game({ roomCapacity: 0 }), /Room capacity/);
  assert.throws(() => new Game({ roomCapacity: MAX_SEATS + 1 }), /Room capacity/);
});

test('releasing and repressing cannot shorten the five-tiles-per-second cooldown', () => {
  const s = setup(); s.start(); const a = s.clients[0].client;
  Object.assign(a.player, { x: 1, y: 1 });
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
  for (const { client } of s.clients) s.game.handle(client, { type: 'client_ready', ready: true });
  s.game.handle(s.clients[0].client, { type: 'start_match' });
  s.game.tick();
  assert.equal(extra.room.phase, 'lobby', 'third member has not readied');
  s.game.disconnect(extra);
  s.game.tick();
  s.game.handle(s.clients[0].client, { type: 'start_match' });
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
  s.game.tick();
  s.game.handle(a, { type: 'start_match' });
  s.game.tick();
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
  for (let i = 1; i < SQUAD_SIZE; i++) game.handle(game.connect(() => {}),
    { type: 'join_room', requestId: 1, displayName: 'B', inviteCode: room.inviteCode });
  game.disconnect(owner);
  assert.equal(owner.connected, false);
  const replacement = game.connect(() => {});
  game.handle(replacement, { type: 'join_room', requestId: 1, displayName: 'C', inviteCode: room.inviteCode });
  assert.equal(replacement.room, room);
  assert.equal(room.members.size, SQUAD_SIZE);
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
    game.tick();
    game.handle(a, { type: 'start_match' });
    game.tick();
    game.handle(a, { type: 'input', seq: 1, move: 'right', placeBomb: false });
    Object.assign(a.player, { x: 1, y: 1 });
    // A bot's bomb on the row would block a step.
    for (const controller of a.room.botControllers.values()) controller.nextBombTick = Infinity;
    const steps = [];
    for (let tick = 1; steps.length < 4 && tick <= 80; tick++) {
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
  game.handle(clients[0].client, { type: 'start_match' });
  game.tick();

  for (const { messages } of clients) {
    assert.deepEqual(messages.map(m => m.type), ['joined', 'lobby_state', 'lobby_state', 'match_start', 'snapshot']);
    assert.equal(messages[1].seatCount, 2);
    assert.deepEqual(messages[1].squadMembers.map(p => p.displayName), ['A', 'B']);
    assert.equal(messages[1].countdownMs, null);
    assert.equal(messages[2].countdownMs, 0);
    assert.equal(messages[4].tick, 0);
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
  game.handle(clients[0].client, { type: 'start_match' });
  game.tick();
  for (const { messages } of clients) {
    assert.deepEqual(messages.slice(2).map(m => m.type), ['lobby_state', 'lobby_state', 'match_start', 'snapshot']);
    assert.equal(messages[2].seatCount, 2);
    assert.deepEqual(messages[2].squadMembers.map(p => p.displayName), ['A', 'B']);
    const departedId = third.player.playerId;
    assert.ok(!messages[4].roster.some(p => p.playerId === departedId));
    assert.equal(messages[5].tick, 0);
  }
});

test('a ready solo player waits for friends and can start manually with 98 bots', () => {
  let now = 0;
  const game = new Game({ now: () => now });
  const messages = [];
  const owner = game.connect((type, data) => messages.push({ type, ...data }));
  game.handle(owner, { type: 'create_room', requestId: 1, displayName: 'Alex Lee' });
  game.handle(owner, { type: 'client_ready', ready: true });
  game.tick();
  assert.equal(messages.at(-1).countdownMs, null);
  now = 11_000;
  game.tick();
  assert.equal(messages.length, 2);
  assert.equal(owner.room.phase, 'lobby');
  game.handle(owner, { type: 'start_match' });
  game.tick();

  const [lastLobby, start, snapshot] = messages.slice(-3);
  assert.equal(lastLobby.countdownMs, 0);
  assert.deepEqual([start.type, snapshot.type], ['match_start', 'snapshot']);
  assert.equal(snapshot.tick, 0);
  assert.equal(snapshot.ackSeq, 0);
  assert.equal(owner.room.bots.length, 98);
  assert.equal(owner.room.members.size, 1);
  assert.equal(start.roster.length, MAX_SEATS);
  assert.equal(snapshot.players.length, MAX_SEATS);
  assert.equal(new Set(start.roster.map(player => player.displayName)).size, MAX_SEATS);
  const ids = start.roster.map(player => player.playerId);
  assert.equal(new Set(ids).size, MAX_SEATS);
  assert.ok(ids.every(id => Number.isSafeInteger(id) && id > 0));
  assert.deepEqual(snapshot.players.map(player => player.playerId), ids);
  assert.equal(new Set(snapshot.players.map(({ x, y }) => y * MAP.width + x)).size, MAX_SEATS);
  for (const { x, y } of snapshot.players) {
    const tile = y * MAP.width + x;
    assert.equal(MAP.tiles[tile], '.');
    const neighbors = [tile - 1, tile + 1, tile - MAP.width, tile + MAP.width];
    assert.ok(neighbors.filter(neighbor => MAP.tiles[neighbor] === '.').length >= 2);
  }

  const squads = new Map();
  for (const player of start.roster) {
    assert.deepEqual(Object.keys(player), ['playerId', 'squadId', 'displayName', 'character']);
    squads.set(player.squadId, (squads.get(player.squadId) ?? 0) + 1);
  }
  assert.equal(squads.size, MAX_SEATS / SQUAD_SIZE);
  assert.ok([...squads.values()].every(size => size === SQUAD_SIZE));
  assert.equal(owner.room.bots.filter(p => p.squadId === owner.player.squadId).length, 2);

  game.disconnect(owner, { voluntary: true });
  assert.equal(owner.player.hp, 0, 'leaving intentionally knocks the player out immediately');
  assert.equal(game.rooms.size, 0, 'bots do not keep an abandoned match alive');
});

test('a busy lobby combines roster updates but never delays a countdown change or start', () => {
  const { game, clients, advance } = setup({ roomCapacity: 5 });
  const [host, guest] = clients;
  const inviteCode = host.client.room.inviteCode;
  const states = () => host.messages.filter(m => m.type === 'lobby_state');
  const join = displayName => {
    const client = game.connect(() => {});
    game.handle(client, { type: 'join_room', requestId: 1, inviteCode, displayName });
    return client;
  };
  const third = join('C');
  const fourth = join('D');
  game.tick();
  assert.equal(states().length, 1);
  const target = states()[0].squads[1].squadId;
  game.handle(guest.client, { type: 'switch_squad', squadId: target });
  const fifth = join('E');
  for (const client of [host.client, guest.client, third, fourth]) {
    game.handle(client, { type: 'client_ready', ready: true });
    advance(50);
    game.tick();
  }
  assert.equal(states().length, 1, 'no intermediate roster broadcasts');
  advance(50);
  game.tick();
  assert.equal(states().length, 2);
  assert.deepEqual(occupiedSquads(states().at(-1).squads), [['A', 'C', 'E'], ['D', 'B']]);
  assert.equal(guest.messages.at(-1).squadId, target);
  assert.equal(states().at(-1).squads.flatMap(s => s.members).filter(m => m.ready).length, 4);

  game.handle(fifth, { type: 'client_ready', ready: true });
  game.tick();
  assert.equal(states().at(-1).countdownMs, 10_000);
  game.handle(fifth, { type: 'client_ready', ready: false });
  game.tick();
  assert.equal(states().at(-1).countdownMs, null);
  game.handle(fifth, { type: 'client_ready', ready: true });
  game.handle(host.client, { type: 'start_match' });
  game.tick();
  assert.equal(states().at(-1).countdownMs, 0);
  assert.equal(host.messages.filter(m => m.type === 'match_start').length, 1);
});

test('a paused first player can queue a 99-player fill and match start within the Godot receive budget', () => {
  let now = 0;
  const game = new Game({ now: () => now });
  let queuedBytes = 0, rosters = 0, started = false;
  const host = game.connect((type, fields) => {
    if (type !== 'lobby_state' && type !== 'match_start') return;
    queuedBytes += Buffer.byteLength(JSON.stringify({ v: 0, type, ...fields }));
    if (type === 'lobby_state') rosters++;
    else started = true;
  });
  for (let i = 0; i < ROOM_CAPACITY; i++) {
    const client = i === 0 ? host : game.connect(() => {});
    const request = i === 0 ? { type: 'create_room' } : { type: 'join_room', inviteCode: host.room.inviteCode };
    game.handle(client, { ...request, requestId: 1, displayName: String(i).padStart(24, 'W'), character: 'knight' });
    game.tick();
    now += 150;
    game.handle(client, { type: 'client_ready', ready: true });
    game.tick();
    now += 100;
  }
  for (let i = 0; i <= 10 && !started; i++) {
    now += 1000;
    game.tick();
  }
  assert.ok(started);
  assert.ok(rosters <= 115, `unexpected roster burst: ${rosters}`);
  assert.ok(queuedBytes < 4 * 1024 * 1024, `queued ${queuedBytes} bytes through match_start`);
});

test('a full room of ready players starts the default countdown, which resets on withdrawal or departure', () => {
  const { game, clients, advance } = setup({ roomCapacity: 3 });
  const [owner, friend] = clients;
  for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true });
  game.tick();
  assert.equal(owner.messages.at(-1).countdownMs, null);
  advance(11_000);
  game.tick();
  assert.equal(owner.client.room.phase, 'lobby');

  const joinThird = () => {
    const third = game.connect(() => {});
    game.handle(third, { type: 'join_room', requestId: 1, displayName: 'C', inviteCode: owner.client.room.inviteCode });
    return third;
  };
  const third = joinThird();
  game.tick();
  assert.equal(owner.messages.at(-1).countdownMs, null);
  game.handle(third, { type: 'client_ready', ready: true });
  game.tick();
  assert.equal(owner.messages.at(-1).countdownMs, 10_000);
  advance(999);
  game.tick();
  assert.equal(owner.messages.at(-1).countdownMs, 10_000, 'wait for the next displayed second');
  advance(51);
  game.tick();
  assert.equal(owner.messages.at(-1).countdownMs, 8950);

  game.handle(third, { type: 'client_ready', ready: false });
  game.tick();
  assert.equal(owner.messages.at(-1).countdownMs, null);
  game.handle(third, { type: 'client_ready', ready: true });
  game.tick();
  assert.equal(owner.messages.at(-1).countdownMs, 10_000);
  advance(9999);
  game.tick();
  assert.equal(owner.messages.at(-1).countdownMs, 1);
  game.disconnect(third);
  advance(1);
  game.tick();
  assert.equal(owner.messages.at(-1).countdownMs, null);
  assert.equal(owner.client.room.phase, 'lobby');

  const replacement = joinThird();
  game.handle(replacement, { type: 'client_ready', ready: true });
  game.tick();
  assert.equal(owner.messages.at(-1).countdownMs, 10_000);
  advance(10_000);
  game.tick();
  assert.equal(owner.messages.at(-3).countdownMs, 0);
  assert.equal(friend.messages.at(-1).type, 'snapshot');
  assert.equal(owner.client.room.bots.length, 96);
  assert.ok(owner.client.room.bots.every(p => p.squadId !== replacement.player.squadId));
});

test('a host start request cannot skip a readiness change before the start tick', () => {
  const { game, clients, advance } = setup({ countdownMs: 10_000 });
  const [host, guest] = clients.map(c => c.client);
  for (const member of [host, guest]) game.handle(member, { type: 'client_ready', ready: true });
  game.tick();
  game.handle(host, { type: 'start_match' });
  game.handle(guest, { type: 'client_ready', ready: false });
  game.tick();
  assert.equal(clients[0].messages.at(-1).countdownMs, null);
  game.handle(guest, { type: 'client_ready', ready: true });
  game.tick();
  assert.equal(clients[0].messages.at(-1).countdownMs, null);
  advance(1);
  game.handle(host, { type: 'start_match' });
  game.tick();
  assert.equal(clients[1].messages.at(-1).type, 'snapshot');
  assert.equal(clients[1].messages.at(-1).players.length, 99);
});

test('the host can retry when a new player joins and readies before the start tick', () => {
  const { game, clients } = setup({ countdownMs: 1000, roomCapacity: 3 });
  const [host, guest] = clients;
  for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true });
  game.tick();
  game.handle(host.client, { type: 'start_match' });
  const newcomer = game.connect(() => {});
  game.handle(newcomer, { type: 'join_room', requestId: 1, displayName: 'C', inviteCode: host.client.room.inviteCode });
  game.handle(newcomer, { type: 'client_ready', ready: true });
  game.tick();

  const [error, lobby] = host.messages.slice(-2);
  assert.equal(error.code, 'INVALID_ACTION');
  assert.equal(error.fatal, false);
  assert.equal(lobby.countdownMs, 1000);
  assert.ok(!guest.messages.some(message => message.type === 'error'));
  game.handle(host.client, { type: 'start_match' });
  game.tick();
  assert.equal(guest.messages.at(-1).type, 'snapshot');
  assert.equal(guest.messages.filter(message => message.type === 'match_start').length, 1);
});

test('a lobby disconnect right after start_match before the start tick cancels the start', () => {
  const { game, clients } = setup({ countdownMs: 10_000 });
  const [host, guest] = clients;
  const room = host.client.room;
  for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true });
  game.tick();

  game.handle(host.client, { type: 'start_match' });
  game.disconnect(host.client);
  game.tick();
  assert.equal(room.phase, 'lobby');
  assert.equal(room.startRequested, false);
  assert.equal(guest.messages.at(-1).type, 'lobby_state');
  assert.equal(guest.messages.at(-1).hostPlayerId, guest.client.player.playerId);
  assert.equal(guest.messages.at(-1).seatCount, 1);
  assert.equal(guest.messages.at(-1).countdownMs, null);
  assert.ok(!guest.messages.some(message => message.type === 'match_start'));

  // Subsequent ticks keep waiting until the new host starts.
  game.tick();
  assert.equal(room.phase, 'lobby');
  game.handle(guest.client, { type: 'start_match' });
  game.tick();
  assert.equal(guest.messages.at(-1).type, 'snapshot');
  assert.equal(guest.messages.filter(message => message.type === 'match_start').length, 1);
});

test('a non-host disconnect right after start_match cancels the start and lets the host retry', () => {
  const { game, clients } = setup({ countdownMs: 10_000 });
  const [host, guest] = clients;
  const room = host.client.room;
  for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true });
  game.tick();

  game.handle(host.client, { type: 'start_match' });
  game.disconnect(guest.client);
  game.tick();
  assert.equal(room.phase, 'lobby');
  const [error, lobby] = host.messages.slice(-2);
  assert.equal(error.code, 'INVALID_ACTION');
  assert.equal(error.fatal, false);
  assert.equal(lobby.type, 'lobby_state');
  assert.equal(lobby.seatCount, 1);
  assert.equal(lobby.countdownMs, null);
  assert.ok(!host.messages.some(message => message.type === 'match_start'));

  game.handle(host.client, { type: 'start_match' });
  game.tick();
  assert.equal(host.messages.at(-1).type, 'snapshot');
  assert.equal(host.messages.filter(message => message.type === 'match_start').length, 1);
});

test('a synchronous disconnect during the start broadcast cancels the start on the next tick', () => {
  const { game, clients } = setup({ countdownMs: 10_000 });
  const [host, guest] = clients;
  const room = host.client.room;
  const send = guest.client.send;
  guest.client.send = (type, state) => {
    send(type, state);
    if (type === 'lobby_state' && state.countdownMs === 0) game.disconnect(guest.client);
  };
  for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true });
  game.handle(host.client, { type: 'start_match' });
  game.tick();
  assert.equal(room.phase, 'lobby');
  assert.equal(room.startRequested, false);

  game.tick();
  assert.equal(room.phase, 'lobby');
  const [error, lobby] = host.messages.slice(-2);
  assert.equal(error.code, 'INVALID_ACTION');
  assert.equal(lobby.type, 'lobby_state');
  assert.equal(lobby.seatCount, 1);
  assert.equal(lobby.countdownMs, null);
  assert.ok(!host.messages.some(message => message.type === 'match_start'));
});

test('a deferred start can still notify the host when a new arrival cancels it', () => {
  const { game, clients } = setup();
  const [host, guest] = clients;
  const send = guest.client.send;
  guest.client.send = (type, state) => {
    send(type, state);
    if (type === 'lobby_state' && state.countdownMs === 0) game.disconnect(guest.client);
  };
  for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true });
  game.handle(host.client, { type: 'start_match' });
  game.tick();
  assert.equal(host.messages.at(-1).countdownMs, 0);
  assert.equal(host.client.room.phase, 'lobby');

  const newcomer = game.connect(() => {});
  game.handle(newcomer, { type: 'join_room', requestId: 1, displayName: 'C', inviteCode: host.client.room.inviteCode });
  game.tick();
  assert.equal(host.messages.at(-2).code, 'INVALID_ACTION');
  assert.equal(host.messages.at(-1).countdownMs, null);
});

test('a disconnect while notifying the host of a cancelled start skips the lobby send to that host', () => {
  const { game, clients } = setup();
  const [host, guest] = clients;
  const send = host.client.send;
  host.client.send = (type, state) => {
    send(type, state);
    if (type === 'error' && state.code === 'INVALID_ACTION') game.disconnect(host.client);
  };
  for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true });
  game.tick();
  game.handle(host.client, { type: 'start_match' });
  game.handle(guest.client, { type: 'client_ready', ready: false });
  game.tick();

  assert.equal(host.client.connected, false);
  assert.equal(host.messages.at(-1).type, 'error');
  game.tick();
  assert.equal(guest.messages.at(-1).hostPlayerId, guest.client.player.playerId);
  assert.equal(guest.messages.at(-1).seatCount, 1);
});

test('the island map loads, and match_start carries its name and terrain', () => {
  const island = getMap('island');
  assert.equal(island.width * island.height, island.tiles.length);
  assert.equal(island.terrain.length, island.tiles.length);
  assert.ok([...island.terrain].every(kind => kind === '.' || Object.hasOwn(TERRAIN, kind)));
  const game = new Game({ map: island });
  assert.ok(game.spawnTiles.length >= MAX_SEATS);
  const ice = island.terrain.indexOf('i');
  assert.equal(game.terrainAt(ice % island.width, Math.floor(ice / island.width)), 'i');
  // Off the map is plain ground, not the end of the row above or the start of the row below.
  const { width, height } = island;
  const edges = [...island.terrain];
  edges[width] = 'i';
  edges[width - 1] = 'i';
  const edged = new Game({ map: { ...island, terrain: edges.join('') } });
  assert.equal(edged.terrainAt(0, 1), 'i');
  assert.equal(edged.terrainAt(width - 1, 0), 'i');
  for (const [x, y] of [[width, 0], [-1, 1], [0, -1], [0, height], [-1, -1]]) assert.equal(edged.terrainAt(x, y), '.');
  const sent = [];
  const client = { room: { matchId: 'm', tick: 0, roster: [], settings: game.settings },
    send: (type, message) => sent.push(message) };
  game.sendMatchStart(client);
  game.sendMatchStart({ ...client, binarySnapshots: true });
  assert.deepEqual(sent[0].map, { ...island });
  const { tiles, ...withoutTiles } = island;
  assert.deepEqual(sent[1].map, withoutTiles);
});

test('healing tiles give one heart on arrival, then rest for the cooldown', () => {
  const s = setup({ movementSpeed: 20 });
  const [a, b] = s.clients.map(({ client }) => client);
  s.start();
  const room = a.room;
  room.botControllers.clear();
  const latest = () => s.clients[0].messages.at(-1);
  let seq = 0;
  const step = (moves) => {
    seq++;
    for (const [client, move] of moves) s.game.handle(client, { type: 'input', seq, move, placeBomb: false });
    s.game.tick();
  };
  assert.equal(s.game.terrainAt(15, 15), 'h');
  assert.equal([...MAP.terrain].filter(kind => kind === 'h').length, 9);
  assert.equal(s.clients[0].messages.find(m => m.type === 'match_start').healCooldownMs, HEAL_COOLDOWN_MS);

  // Arriving heals once and starts the cooldown.
  Object.assign(a.player, { x: 14, y: 15, hp: 2 });
  Object.assign(b.player, { x: 44, y: 15, hp: 3 });
  step([[a, 'right'], [b, 'right']]);
  assert.equal(a.player.hp, 3);
  assert.deepEqual(latest().healCooldowns, [{ x: 15, y: 15, remainingMs: HEAL_COOLDOWN_MS }]);
  // A full-health player leaves the tile ready.
  assert.deepEqual([b.player.x, b.player.hp], [45, 3]);

  // Standing on the tile, or stepping off and back on, does nothing while it rests.
  a.player.hp = 1;
  step([[a, 'none'], [b, 'none']]);
  step([[a, 'left']]);
  step([[a, 'right']]);
  assert.deepEqual([a.player.x, a.player.hp], [15, 1]);
  assert.equal(latest().healCooldowns[0].remainingMs, HEAL_COOLDOWN_MS - 3 * 50);

  // Two players arriving together: the lower playerId gets the heart.
  Object.assign(a.player, { x: 44, y: 15, hp: 1 });
  Object.assign(b.player, { x: 46, y: 15, hp: 1 });
  step([[a, 'right'], [b, 'left']]);
  const [low, high] = [a.player, b.player].sort((p, q) => p.playerId - q.playerId);
  assert.deepEqual([low.hp, high.hp], [2, 1]);
  assert.deepEqual(latest().healCooldowns.map(({ x, y }) => [x, y]), [[15, 15], [45, 15]]);

  // The first tile works again once its cooldown is over.
  Object.assign(a.player, { x: 14, y: 15, hp: 1 });
  while (latest().healCooldowns.some(({ x }) => x === 15)) step([[a, 'none'], [b, 'none']]);
  step([[a, 'right']]);
  assert.equal(a.player.hp, 2);

  // A sunk tile heals no one and drops out of the cooldown list.
  const index = 15 * MAP.width + 45;
  room.combat.tiles[index] = '~';
  room.healReadyAtMs.delete(index);
  Object.assign(b.player, { x: 45, y: 15, hp: 1 });
  s.game.heal(room, [b.player], room.tick * 50);
  assert.equal(b.player.hp, 1);
  room.healReadyAtMs.set(index, room.tick * 50 + 1000);
  assert.ok(s.game.healCooldowns(room, room.tick * 50).every(({ x }) => x !== 45));
  // Knocked-out players are not revived.
  b.player.hp = 0;
  room.combat.tiles[index] = '.';
  room.healReadyAtMs.clear();
  s.game.heal(room, [b.player], room.tick * 50);
  assert.equal(b.player.hp, 0);
});

test('maps are picked by name, and bad terrain is refused', () => {
  assert.equal(getMap('arena'), MAP);
  assert.throws(() => getMap('toString'), /MAP_NAME/);
  assert.throws(() => new Game({ map: { ...MAP, terrain: 'i' } }), /Invalid match map/);
  assert.equal(new Game().terrainAt(5, 5), '.');
});

test('island collapse follows the island coastline, keeps every surviving tile connected, and negotiates fallback', () => {
  const island = getMap('island');
  const connectAll = (options, clientOptions) => {
    let clock = 0;
    const game = new Game({ ...options, now: () => clock });
    const clients = [];
    for (let idx = 0; idx < clientOptions.length; idx++) {
      const messages = [];
      const client = game.connect((type, fields) => messages.push({ type, ...fields }), clientOptions[idx]);
      if (idx === 0) game.handle(client, { type: 'create_room', requestId: 1, displayName: 'A' });
      else game.handle(client, { type: 'join_room', requestId: 1, displayName: 'B', inviteCode: clients[0].messages[0].inviteCode });
      clients.push({ client, messages });
    }
    const start = () => {
      for (const { client } of clients) game.handle(client, { type: 'client_ready', ready: true });
      game.handle(clients[0].client, { type: 'start_match' });
      game.tick();
    };
    return { game, clients, start, advance: (ms) => { clock += ms; } };
  };

  // When every human advertises coastlineCollapse, match_start declares collapseShape: 'coastline'.
  const s = connectAll({ map: island }, [{ coastlineCollapse: true }, { coastlineCollapse: true }]);
  s.start();
  const room = s.clients[0].client.room;
  const matchStart = s.clients[0].messages.find(m => m.type === 'match_start');
  assert.equal(matchStart.collapseShape, 'coastline');

  const centerIdx = 50 * island.width + 50;
  const oceanCornerIdx = 0;
  for (const player of room.players) Object.assign(player, { x: 50, y: 50, hp: 3 });

  const assertAllWalkableConnected = (waveNumber) => {
    const visited = new Uint8Array(island.width * island.height);
    const queue = [centerIdx];
    visited[centerIdx] = 1;
    for (let head = 0; head < queue.length; head++) {
      const idx = queue[head];
      const x = idx % island.width;
      const y = Math.floor(idx / island.width);
      for (const [dx, dy] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
        const nx = x + dx;
        const ny = y + dy;
        if (nx < 0 || ny < 0 || nx >= island.width || ny >= island.height) continue;
        const ni = ny * island.width + nx;
        const tile = room.combat.tiles[ni];
        if (!visited[ni] && tile !== '#' && tile !== '~') {
          visited[ni] = 1;
          queue.push(ni);
        }
      }
    }
    const stranded = [];
    for (let i = 0; i < room.combat.tiles.length; i++) {
      const tile = room.combat.tiles[i];
      if (tile !== '#' && tile !== '~' && !visited[i]) {
        stranded.push(`(${i % island.width},${Math.floor(i / island.width)})`);
      }
    }
    assert.deepEqual(stranded, [], `wave ${waveNumber} left disconnected walkable tiles: ${stranded.join(', ')}`);
  };

  // Step through every single collapse wave (Waves 1..9 at 60 s..180 s) and assert full connectivity.
  for (let wave = 1; wave <= 9; wave++) {
    const targetTick = (60 + (wave - 1) * 15) * 20;
    while (room.tick < targetTick) {
      s.advance(50);
      s.game.tick();
    }
    assert.equal(room.combat.tiles[oceanCornerIdx], '#', `ocean stays solid after wave ${wave}`);
    assert.equal(room.combat.tiles[centerIdx], '.', `center stays open after wave ${wave}`);
    assertAllWalkableConnected(wave);
    if (wave === 1) {
      assert.equal(room.combat.tiles[6 * island.width + 50], '~', '(50, 6) pocket folds into Wave 1');
      assert.equal(room.combat.tiles[12 * island.width + 68], '~', '(68, 12) pocket folds into Wave 1');
      assert.equal(room.combat.tiles.filter(t => t === '~').length, 1236, 'Wave 1 collapses 1236 coastal tiles');
    }
    if (wave === 6) {
      assert.equal(room.combat.tiles[69 * island.width + 54], '~', '(54, 69) pocket folds into Wave 6');
    }
  }
  const remainingLand = room.combat.tiles.reduce((acc, tile, i) => acc + (tile !== '~' && room.combat.islandDistSq[i] > 0 ? 1 : 0), 0);
  assert.equal(remainingLand, 99, 'Wave 9 leaves the 99-tile central showdown arena');

  // Mixed room (one new client + one older client without coastlineCollapse) falls back to rectangular collapse.
  const mixed = connectAll({ map: island }, [{ coastlineCollapse: true }, { coastlineCollapse: false }]);
  mixed.start();
  assert.equal(mixed.clients[0].messages.find(m => m.type === 'match_start').collapseShape, undefined);
  assert.equal(mixed.clients[0].client.room.combat.islandDistSq, null);

  // Non-100x100 maps named 'island' also fall back to rectangular collapse to stay aligned with the client.
  const smallIsland = { width: 20, height: 20, name: 'island', tiles: '.'.repeat(400) };
  const s2 = connectAll({ map: smallIsland }, [{ coastlineCollapse: true }]);
  s2.start();
  assert.equal(s2.clients[0].messages.find(m => m.type === 'match_start').collapseShape, undefined);
  assert.equal(s2.clients[0].client.room.combat.islandDistSq, null);
});

test('match start gives every player, bots included, a random character everyone sees', () => {
  const { game, clients, start } = setup();
  start();
  const [first, second] = clients.map(({ messages }) => messages.find(m => m.type === 'match_start'));
  assert.equal(first.roster.length, MAX_SEATS);
  assert.deepEqual(second.roster, first.roster, 'both players get the same character for each player');
  assert.ok(first.roster.every(({ character }) => CHARACTERS.includes(character)));
  const bots = new Set(clients[0].client.room.bots.map(bot => bot.playerId));
  assert.ok(first.roster.some(({ playerId, character }) => bots.has(playerId) && character));
  assert.ok(first.roster.filter(({ playerId }) => !bots.has(playerId)).every(({ character }) => character));
  // 99 uniform picks all landing on one character is practically impossible.
  assert.ok(new Set(first.roster.map(({ character }) => character)).size > 1);
  const room = clients[0].client.room;
  for (const player of room.players) {
    assert.equal(player.character, first.roster[room.rosterSlots.get(player.playerId)].character);
  }
  void game;
});

test('characters are drawn fresh for each match', () => {
  const picks = Array.from({ length: 20 }, () => {
    const { clients, start } = setup();
    start();
    return clients[0].messages.find(m => m.type === 'match_start').roster
      .find(({ playerId }) => playerId === clients[0].client.player.playerId).character;
  });
  assert.ok(new Set(picks).size > 1, 'the same human does not always get the same character');
});

test('a character picked on the start screen is used in the match, and everyone else stays random', () => {
  const game = new Game({ powerUpShare: 0, fuseMs: 3000, startRange: 1, now: () => 0 });
  const messages = [[], []];
  const [a, b] = messages.map(list => game.connect((type, data) => list.push({ type, ...structuredClone(data) })));
  game.handle(a, { type: 'create_room', requestId: 1, displayName: 'A', character: 'knight' });
  game.handle(b, { type: 'join_room', requestId: 1, inviteCode: a.room.inviteCode, displayName: 'B' });
  game.tick();
  for (const client of [a, b]) game.handle(client, { type: 'client_ready', ready: true });
  game.tick();
  game.handle(a, { type: 'start_match' });
  game.tick();
  const [first, second] = messages.map(list => list.find(m => m.type === 'match_start'));
  const pick = (start, client) => start.roster.find(({ playerId }) => playerId === client.player.playerId).character;
  assert.equal(pick(first, a), 'knight');
  assert.equal(pick(second, a), 'knight', 'everyone sees the chosen character');
  assert.ok(CHARACTERS.includes(pick(first, b)));
  assert.ok(new Set(first.roster.map(({ character }) => character)).size > 1, 'bots still get random characters');
  assert.equal(a.player.chosenCharacter, 'knight', 'the choice stays on the seat for the next match');
});

test('the lobby shows the character each player picked, and none for a player who picked none', () => {
  const game = new Game({ now: () => 0 });
  const messages = [[], []];
  const [a, b] = messages.map(list => game.connect((type, data) => list.push({ type, ...structuredClone(data) })));
  game.handle(a, { type: 'create_room', requestId: 1, displayName: 'A', character: 'knight' });
  game.handle(b, { type: 'join_room', requestId: 1, inviteCode: a.room.inviteCode, displayName: 'B' });
  game.tick();
  for (const list of messages) {
    const state = list.findLast(m => m.type === 'lobby_state');
    const members = state.squads.flatMap(squad => squad.members);
    assert.equal(members.find(({ playerId }) => playerId === a.player.playerId).character, 'knight');
    assert.ok(!('character' in members.find(({ playerId }) => playerId === b.player.playerId)));
    assert.equal(state.squadMembers.find(({ playerId }) => playerId === a.player.playerId).character, 'knight',
      'squadMembers carries it too');
  }
});

test('every character the server can pick has a sprite sheet in the client', async () => {
  const { existsSync } = await import('node:fs');
  const dir = new URL('../../client/assets/player/characters/', import.meta.url);
  assert.ok(CHARACTERS.length >= 4);
  assert.equal(new Set(CHARACTERS).size, CHARACTERS.length);
  for (const name of CHARACTERS) {
    assert.match(name, /^[a-z0-9_]+$/);
    assert.ok(existsSync(new URL(`${name}.png`, dir)), `${name}.png is missing`);
  }
});

test('match_start reports movementSpeed for default and custom speed games', () => {
  const defaultGame = setup();
  defaultGame.start();
  assert.equal(defaultGame.clients[0].messages.find(m => m.type === 'match_start').movementSpeed, 5);

  const fastGame = setup({ movementSpeed: 10 });
  fastGame.start();
  assert.equal(fastGame.clients[0].messages.find(m => m.type === 'match_start').movementSpeed, 10);
});

test('zone timing follows the room clock and collapse wins simultaneous unlocks', () => {
  const tiles = [...MAP.tiles];
  for (const index of [101, 1212, 5050, 5051]) tiles[index] = '#';
  const map = { ...MAP, tiles: tiles.join(''), barriers: { outer_barrier: [5050], center_barrier: [101, 1212, 5051] } };
  const { game, clients, start } = setup({ map });
  start();
  const { client, messages } = clients[0];
  const room = client.room;
  assert.deepEqual(messages.find(m => m.type === 'match_start').zoneTiming,
    { zoneWarningMs: 5000, outerZoneOpenMs: 45000, centerZoneOpenMs: 90000 });
  assert.ok(game.configure({ zonesEnabled: false, matchDurationMs: 240000 }));
  assert.equal(room.settings.matchDurationMs, 300000);
  assert.equal(game.settings.ghostPlayEndsAtMs, 180000);
  room.tick = 898;
  game.tick();
  assert.equal(room.combat.tiles[5050], '#');
  game.tick();
  assert.equal(room.combat.tiles[5050], '.');
  assert.equal(room.combat.tiles[5051], '#');
  assert.ok(messages.at(-1).tileChanges.some(c => c.x === 50 && c.y === 50 && c.tile === '.'));
  room.tick = 1199;
  game.tick();
  assert.equal(room.combat.tiles[101], '~');
  room.tick = 1799;
  game.tick();
  assert.equal(room.combat.tiles[101], '~');
  assert.equal(room.combat.tiles[5051], '.');
  assert.equal(room.combat.tiles[1212], '~');
  assert.deepEqual(messages.at(-1).tileChanges.filter(c => c.x === 12 && c.y === 12),
    [{ x: 12, y: 12, tile: '~' }]);
  assert.equal(room.collapseWave, 3);

  const open = setup({ map });
  assert.ok(open.game.configure({ zonesEnabled: false }));
  open.start();
  const initial = open.clients[0].messages.find(m => m.type === 'match_start');
  assert.equal(initial.map.tiles[5050], '.');
  assert.equal(initial.zoneTiming, undefined);
  assert.equal(map.tiles[5050], '#');
});

test('match pacing validates the merged schedule atomically', () => {
  const game = new Game();
  const before = game.settings;
  for (const patch of [{ zonesEnabled: 1 }, { zoneWarningMs: 999 }, { outerZoneOpenMs: 4999 },
    { outerZoneOpenMs: 90001, centerZoneOpenMs: 100000 }, { centerZoneOpenMs: 44999 },
    { centerZoneOpenMs: 150001 }, { matchDurationMs: 179999 }, { matchDurationMs: 2 ** 32 },
    { matchDurationMs: 305000, zoneWarningMs: 50000 }]) {
    assert.equal(game.configure(patch), false);
    assert.equal(game.settings, before);
  }
  assert.ok(game.configure({ collapseStartMs: 45000, outerZoneOpenMs: 60000 }));
  assert.equal(game.settings.finalStageAtMs, 160000);
  assert.ok(game.configure({ outerZoneOpenMs: 45000, centerZoneOpenMs: 45000 }));
});
