// Knocked-out players drop their power-ups (#270).
import assert from 'node:assert/strict';
import test from 'node:test';
import { Combat, FUSE_MS } from '../src/combat.js';
import { Game } from '../src/game.js';
import { droppedPowerUps, MAX, START } from '../src/power-ups.js';

const TICK_MS = 50;
const SIZE = 100;
const at = (room, x, y) => room.combat.tiles[y * SIZE + x];

function makeMap(rows) {
  return { width: rows[0].length, height: rows.length, tiles: rows.join('') };
}

// A match on an open 100×100 floor with no hidden power-ups. Bots stand still in a far corner.
function match(humans = 1) {
  const game = new Game({ map: makeMap(Array(SIZE).fill('.'.repeat(SIZE))), now: () => 0, powerUpShare: 0 });
  const clients = [];
  for (let i = 0; i < humans; i++) {
    const messages = [];
    const client = game.connect((type, fields) => messages.push({ type, ...fields }), { powerUpSnapshots: true });
    client.messages = messages;
    if (i === 0) game.handle(client, { type: 'create_room', requestId: 1, displayName: 'Host' });
    else game.handle(client, { type: 'join_room', requestId: 1, displayName: `P${i}`, inviteCode: clients[0].room.inviteCode });
    clients.push(client);
  }
  for (const client of clients) game.handle(client, { type: 'client_ready', ready: true });
  game.handle(clients[0], { type: 'start_match' });
  game.tick();
  const room = clients[0].room;
  room.botControllers.clear();
  for (const player of room.players) Object.assign(player, { x: 99, y: 99 });
  return { game, room, clients };
}

test('each power-up above the start drops as one tile, and heal never drops', () => {
  assert.deepEqual(droppedPowerUps({ ...START, maxBombs: START.bombs, blastRange: START.range }), []);
  assert.deepEqual(droppedPowerUps({ maxBombs: 3, blastRange: 1, speed: 0 }), ['b', 'b']);
  assert.deepEqual(droppedPowerUps({ maxBombs: MAX.bombs, blastRange: MAX.range, speed: MAX.speed,
    kick: true, shield: true, remote: true, pierce: true }), ['b', 'b', 'b', 'r', 'r', 'r', 's', 's', 'k', 'p', 'd', 'x']);
  assert.deepEqual(droppedPowerUps({ maxBombs: 1, blastRange: 3, speed: 0 }, { ...START, range: 2 }), ['r'],
    'counted from the match start range');
});

test('drops fill the fallen tile, then the nearest empty floor, and the rest is lost past 2 tiles', () => {
  const combat = new Combat(makeMap([
    '.......',
    '...#...',
    '..+.~..',
    '..b....',
    '.......',
    '.......',
    '.......',
  ]), TICK_MS, { powerUpShare: 0 });
  combat.placeBomb({ playerId: 9, squadId: 9, x: 4, y: 3, maxBombs: 1 }, 0);
  combat.explosions.push({ cells: [{ x: 3, y: 4 }], endsAtMs: 1000 });
  const changes = combat.drop(3, 3, Array(13).fill('s'));
  // The 13 tiles within 2 steps of (3, 3): a solid wall, a crate, a hole, a power-up, a bomb and a blast are skipped.
  assert.deepEqual(changes.map(({ x, y }) => [x, y]), [[3, 3], [3, 2], [1, 3], [5, 3], [2, 4], [4, 4], [3, 5]]);
  assert.ok(changes.every(change => change.tile === 's'));
  assert.equal(combat.tiles[3 * 7 + 2], 'b', 'the power-up already there stays');
  assert.equal(combat.tiles[1 * 7 + 3], '#');
  assert.equal(combat.tiles[2 * 7 + 4], '~');
  assert.equal(combat.tiles[4 * 7 + 3], '.', 'nothing lands in a blast');
  assert.deepEqual(combat.drop(3, 3, ['b']).map(({ x, y }) => [x, y]), [], 'no room left within 2 tiles');
});

test('a bomb knockout drops power-ups once, outside the blast, and anyone can pick them up', () => {
  const { game, room, clients: [host] } = match();
  const victim = room.bots.find(bot => bot.squadId !== host.player.squadId);
  Object.assign(victim, { x: 10, y: 10, hp: 1, maxBombs: 3, kick: true });
  Object.assign(host.player, { x: 10, y: 10 });
  room.combat.placeBomb(host.player, room.tick);
  Object.assign(host.player, { x: 30, y: 30 });
  for (let i = 0; i < FUSE_MS / TICK_MS; i++) game.tick();
  assert.equal(victim.hp, 0);
  // The blast covers the victim's tile and its four neighbours, so the drops land on the next ring out.
  assert.equal(at(room, 10, 8), 'b');
  assert.equal(at(room, 9, 9), 'b');
  assert.equal(at(room, 11, 9), 'k');
  assert.equal(at(room, 10, 10), '.');
  const snapshot = host.messages.findLast(message => message.type === 'snapshot');
  assert.deepEqual(snapshot.tileChanges.filter(change => change.tile !== '.').sort((a, b) => a.y - b.y || a.x - b.x),
    [{ x: 10, y: 8, tile: 'b' }, { x: 9, y: 9, tile: 'b' }, { x: 11, y: 9, tile: 'k' }], 'sent as ordinary tile changes');
  assert.deepEqual([victim.maxBombs, victim.kick], [START.bombs, false], 'the fallen player is back to the start');

  game.tick();
  assert.equal(at(room, 12, 10), '.', 'nothing drops a second time');

  const picker = room.bots.find(bot => bot !== victim && bot.squadId !== host.player.squadId);
  Object.assign(picker, { x: 10, y: 8, maxBombs: MAX.bombs - 1 });
  game.tick();
  assert.equal(picker.maxBombs, MAX.bombs);
  assert.equal(at(room, 10, 8), '.');
  Object.assign(picker, { x: 9, y: 9 });
  game.tick();
  assert.equal(picker.maxBombs, MAX.bombs, 'the usual limit still applies');
});

test('collapse and disconnect knockouts drop power-ups too, never onto a hole', () => {
  const { game, room, clients: [host, leaver] } = match(2);
  const fallen = room.bots[0];
  Object.assign(fallen, { x: 40, y: 40, hp: 0, knockout: { cause: 'collapse', tick: room.tick }, shield: true, speed: 1 });
  room.combat.tiles[40 * SIZE + 40] = '~';
  game.tick();
  assert.equal(at(room, 40, 40), '~');
  assert.equal(at(room, 40, 39), 's');
  assert.equal(at(room, 39, 40), 'p');
  assert.deepEqual([fallen.speed, fallen.shield], [START.speed, false]);

  Object.assign(leaver.player, { x: 60, y: 60, remote: true, pierce: true });
  game.disconnect(leaver, { voluntary: true });
  assert.equal(leaver.player.knockout.cause, 'disconnect');
  game.tick();
  assert.equal(at(room, 60, 60), 'd');
  assert.equal(at(room, 60, 59), 'x');
  assert.ok(host.room, 'the match goes on');
});

test('a new match lets a returning player drop again', () => {
  const { game, room, clients: [host] } = match();
  Object.assign(host.player, { x: 20, y: 20, hp: 0, knockout: { cause: 'collapse', tick: room.tick }, kick: true });
  game.tick();
  assert.equal(at(room, 20, 20), 'k');
  assert.ok(game.controlMatch(room, 'reset'));
  game.tick();
  room.botControllers.clear();
  for (const player of room.players) Object.assign(player, { x: 99, y: 99 });
  Object.assign(host.player, { x: 20, y: 20, hp: 0, knockout: { cause: 'collapse', tick: room.tick }, kick: true });
  game.tick();
  assert.equal(at(room, 20, 20), 'k');
});

test('a ghost has no power-ups after the drop, and its bombs use the start values', () => {
  const { game, room, clients: [host] } = match();
  const player = host.player;
  Object.assign(player, { x: 50, y: 50, maxBombs: MAX.bombs, blastRange: MAX.range, speed: MAX.speed,
    kick: true, remote: true, pierce: true });
  // A bomb placed while alive keeps the range and pierce it was placed with.
  assert.ok(room.combat.placeBomb(player, room.tick));
  Object.assign(player, { x: 52, y: 52, hp: 0, knockout: { cause: 'collapse', tick: room.tick } });
  game.tick();
  const { maxBombs, blastRange, speed, kick, shield, remote, pierce } = player;
  assert.deepEqual({ maxBombs, blastRange, speed, kick, shield, remote, pierce },
    { maxBombs: START.bombs, blastRange: START.range, speed: START.speed, kick: false, shield: false, remote: false, pierce: false });
  const [bomb] = room.combat.bombs.values();
  assert.deepEqual([bomb.range, bomb.pierce], [MAX.range, true]);
  const snapshot = host.messages.findLast(message => message.type === 'snapshot');
  assert.equal(snapshot.players.find(entry => entry.playerId === player.playerId).powerUps, undefined,
    'snapshots show the start values');
});
