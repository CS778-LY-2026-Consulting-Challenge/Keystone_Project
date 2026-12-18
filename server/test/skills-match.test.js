// Class skills in a real match (#430): Q in an input message, the skill field in JSON snapshots and the skills trailer
// in binary version 9, for clients that sent skills=1.
import assert from 'node:assert/strict';
import test from 'node:test';
import { Game } from '../src/game.js';
import { setPlayerTile } from '../src/free-movement.js';
import { decode } from '../src/protocol.js';
import snapshotReader from '../../shared/snapshot-reader.js';

const V7 = { binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true, standingsSnapshots: true,
  powerUpSnapshots: true, bombPassSnapshots: true, fastFuseSnapshots: true, healSnapshots: true, curseSnapshots: true };
const V9 = { ...V7, aoiSnapshots: true, freeMoveSnapshots: true };

function openMap() {
  const width = 30, height = 30;
  return { width, height, tiles: '.'.repeat(width * height) };
}

function connect(game, options = {}) {
  const messages = [];
  const client = game.connect((type, data) => {
    messages.push([type, Buffer.isBuffer(data) ? data : structuredClone(data)]);
    return 1;
  }, options);
  return { client, messages, send: message => game.handle(client, message),
    last: (type = 'snapshot') => messages.findLast(([kind]) => kind === type)?.[1] };
}

// Two humans on different squads, no bots: A with `first`, B with `second`.
function setup({ first = {}, second = {}, characters = ['hothead', 'pot'], skills } = {}) {
  let now = 0;
  const game = new Game({ map: openMap(), powerUpShare: 0, fuseMs: 2000, startRange: 1, movement: { mode: 'free' },
    now: () => now });
  game.configure({ botFillEnabled: false, ...(skills && { skills }) });
  const a = connect(game, first), b = connect(game, second);
  a.send({ type: 'create_room', requestId: 1, displayName: 'A', character: characters[0] });
  b.send({ type: 'join_room', requestId: 1, displayName: 'B', inviteCode: a.client.room.inviteCode, character: characters[1],
 });
  for (const member of [a, b]) member.send({ type: 'client_ready', ready: true });
  a.send({ type: 'start_match' });
  game.tick();
  const A = a.client.player, B = b.client.player;
  setPlayerTile(A, 10, 10);
  setPlayerTile(B, 12, 10);
  return { game, a, b, A, B,
    input(fields, member = a) {
      member.seq = (member.seq ?? 0) + 1;
      member.send({ type: 'input', seq: member.seq, move: 'none', placeBomb: false, ...fields });
    },
    tick(count = 1) { for (let i = 0; i < count; i++) { now += 50; game.tick(); } } };
}

const shown = (member, player) => member.last().players.find(entry => entry.playerId === player.playerId);

test('input accepts an optional boolean skill', () => {
  const input = { v: 0, type: 'input', seq: 1, move: 'none', placeBomb: false };
  assert.equal(decode(JSON.stringify({ ...input, skill: true })).message.skill, true);
  assert.ok(decode(JSON.stringify(input)).message);
  for (const skill of [1, 'yes', null]) assert.equal(decode(JSON.stringify({ ...input, skill })).error.code, 'INVALID_MESSAGE');
});

test('a rival hit by Self-destruct gets skill_hit when it sent skills=1', () => {
  const match = setup({ second: { skillSnapshots: true } });
  match.B.squadId = match.A.squadId + 1;
  match.input({ skill: true });
  match.tick(12);
  const hits = match.b.messages.filter(([type]) => type === 'skill_hit').map(([, message]) => message);
  assert.equal(hits.length, 1);
  assert.deepEqual(hits[0].hits, [{ skill: 'self_destruct', attackerPlayerId: match.A.playerId, hp: 2 }]);
});

test('Q arms Hothead, JSON snapshots show the skill only to clients that asked, and the blast hits the rival', () => {
  const match = setup({ first: { skillSnapshots: true } });
  // A rival, not a squadmate: squadmates are safe from Hothead's blast.
  match.B.squadId = match.A.squadId + 1;
  assert.equal(match.A.character, 'hothead');
  match.input({ skill: true });
  match.tick();
  assert.equal(shown(match.a, match.A).skill.state, 'armed');
  assert.ok(shown(match.a, match.A).skill.readyInMs > 0);
  assert.equal(shown(match.b, match.A).skill, undefined, 'B did not send skills=1');
  match.tick(11);
  assert.equal(match.A.hp, 2, 'Self-destruct cost one heart');
  assert.equal(match.B.hp, 2, 'the rival two tiles away was hit');
  assert.equal(shown(match.a, match.A).skill.state, undefined, 'cooling down, nothing busy');
  // B asked for skills too and hears whose skill it was; A, the Hothead, gets nothing for its own blast.
  assert.equal(match.a.messages.filter(([type]) => type === 'skill_hit').length, 0);
  assert.equal(match.b.messages.filter(([type]) => type === 'skill_hit').length, 0, 'B did not send skills=1');
});

test('Pot in the pot ignores movement and bomb input until it comes out', () => {
  const match = setup({ characters: ['pot', 'hothead'] });
  const { A } = match;
  const { px } = A;
  match.input({ skill: true });
  match.tick();
  assert.ok(A.hiddenUntilMs > 0);
  match.input({ move: 'right', placeBomb: true });
  match.tick(5);
  assert.equal(A.px, px, 'did not move');
  assert.equal(match.game.rooms.values().next().value.combat.bombs.size, 0, 'placed no bomb');
  match.input({ move: 'none', skill: true });
  match.tick();
  assert.equal(A.hiddenUntilMs, 0, 'a second Q comes out');
  match.input({ move: 'right' });
  match.tick(3);
  assert.ok(A.px > px, 'moves again');
});

test('binary version 9 carries the skills trailer for skills=1 clients, and the shared reader reads it', () => {
  const match = setup({ first: { ...V9, skillSnapshots: true }, second: V9, characters: ['mushy', 'pot'] });
  match.input({ skill: true });
  match.tick();
  assert.equal(match.A.ride?.hostId, match.B.playerId, 'Mushy rides B');
  const startA = match.a.last('match_start');
  const read = (member, skills) => {
    const frame = member.last();
    assert.ok(Buffer.isBuffer(frame));
    const snapshot = snapshotReader.decodeBinarySnapshot(frame.buffer.slice(frame.byteOffset, frame.byteOffset + frame.byteLength),
      { ...startA, map: { ...startA.map, ...openMap() }, localPlayerId: member.client.player.playerId });
    assert.equal((frame[13] & 8) !== 0, skills, 'header flag 8 marks the skills section');
    assert.ok(snapshot, 'the reader accepts the frame');
    return snapshot;
  };
  const withSkills = read(match.a, true);
  const mushy = withSkills.players.find(player => player.playerId === match.A.playerId);
  assert.equal(mushy.skill.state, 'riding');
  assert.equal(mushy.skill.hostPlayerId, match.B.playerId);
  assert.equal(mushy.skill.stateMs, 0, 'a ride with no time limit');
  const plain = read(match.b, false);
  assert.ok(plain.players.every(player => !player.skill), 'no trailer without skills=1');
});

test('the admin skills setting applies to the next match', () => {
  const match = setup({ characters: ['hothead', 'pot'], skills: { selfDestructDelayMs: 1000, selfDestructHearts: 1 } });
  assert.equal(match.game.settings.skills.selfDestructDelayMs, 1000);
  assert.equal(match.game.configure({ skills: { selfDestructDelayMs: 99_999 } }), false, 'out of range');
  match.input({ skill: true });
  match.tick(12);
  assert.equal(match.A.hp, 3, 'not yet after 600 ms');
  match.tick(10);
  assert.equal(match.A.hp, 2, 'one heart, as configured');
});

test('match_start sends parasiteViewTiles, 1 by default, unless the admin turned it off, and only to skills=1 clients', () => {
  const off = setup({ first: { skillSnapshots: true }, skills: { parasiteViewTiles: 0 } });
  assert.equal(off.a.last('match_start').parasiteViewTiles, undefined, 'turned off');
  const on = setup({ first: { skillSnapshots: true } });
  assert.equal(on.a.last('match_start').parasiteViewTiles, 1, 'on by default');
  assert.equal(on.b.last('match_start').parasiteViewTiles, undefined, 'a client without skills=1 cannot draw it');
  assert.equal(on.game.configure({ skills: { parasiteViewTiles: 6 } }), false, 'out of range');
});

// A full bot match with every class, on the grid and with free movement: bots use their skills, nobody is left
// frozen, and the match ends.
for (const movement of [null, { mode: 'free' }]) {
  test(`bots of every class play a whole match ${movement ? 'with free movement' : 'on the grid'}`, { timeout: 60_000 }, async () => {
    const { getMap } = await import('../src/maps.js');
    let now = 0;
    const game = new Game({ map: getMap('island'), collapseStartMs: 20_000, collapseIntervalMs: 5_000,
      matchDurationMs: 120_000, ...(movement && { movement }), now: () => now });
    game.configure({ botFillEnabled: true });
    const a = connect(game);
    a.send({ type: 'create_room', requestId: 1, displayName: 'A' });
    a.send({ type: 'client_ready', ready: true });
    a.send({ type: 'start_match' });
    game.tick();
    const room = a.client.room;
    const classes = ['hothead', 'nugget', 'pot', 'mushy', 'magnet'];
    room.bots.forEach((bot, index) => { bot.character = classes[index % classes.length]; });
    // The human stands still and is knocked out like anyone else.
    let frozenTicks = 0;
    while (room.phase === 'playing' && now < 130_000) {
      now += 50;
      game.tick();
      if (room.bots.some(bot => bot.hp > 0 && (bot.hiddenUntilMs || bot.ride || bot.flight))) frozenTicks++;
      for (const bot of room.bots) {
        if (bot.hp === 0) continue;
        // No busy state outlives its own time limit.
        const elapsedMs = room.tick * 50;
        assert.ok(!bot.hiddenUntilMs || bot.hiddenUntilMs - elapsedMs <= room.skillSettings.lidDownMs, 'lid time');
        assert.ok(!bot.ride || elapsedMs - bot.ride.startedAtMs <= 4100, 'a riding bot gets off');
        assert.ok(!bot.held.length || bot.heldUntilMs - elapsedMs <= room.skillSettings.catchHoldMs, 'hold time');
      }
    }
    assert.notEqual(room.phase, 'playing', 'the match ended');
    const used = new Set(room.bots.filter(bot => bot.skillUses > 0).map(bot => bot.character));
    for (const name of classes) assert.ok(used.has(name), `some ${name} bot used its skill (${[...used]})`);
    assert.ok(frozenTicks > 0);
  });
}
