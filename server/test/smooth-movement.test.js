import test from 'node:test';
import assert from 'node:assert/strict';
import snapshots from '../../shared/snapshot-reader.js';
import { Game } from '../src/game.js';
import { advanceMotion, otherMotionCell } from '../src/smooth-movement.js';

function move(player, direction, units, canEnter = () => true) {
  advanceMotion(player, direction, units, canEnter, () => {});
}

test('releasing settles on the occupied tile in either direction', () => {
  for (const [direction, dx] of [['left', -1], ['right', 1]]) {
    for (const [units, cells] of [[180, 0], [300, 1], [360, 1]]) {
      const player = { x: 10, y: 10, motion: 0 };
      move(player, direction, units);
      assert.equal(player.x, 10 + dx * cells);
      assert.deepEqual(otherMotionCell(player), [10 + dx * (1 - cells), 10]);
      move(player, 'none', 150);
      assert.deepEqual([player.x, player.y, player.motion], [10 + dx * cells, 10, 0]);
    }
  }
});

test('a reversal can cross the midpoint and a turn uses the leftover distance at the centre', () => {
  const player = { x: 10, y: 10, motion: 0 };
  move(player, 'right', 450);
  move(player, 'left', 150);
  assert.deepEqual([player.x, player.y, player.facing], [10, 10, 'left']);
  assert.deepEqual(otherMotionCell(player), [11, 10]);
  move(player, 'left', 300);
  assert.equal(player.motion, 0);
  move(player, 'right', 450);
  move(player, 'up', 300);
  assert.deepEqual([player.x, player.y, player.facing], [11, 10, 'up']);
  assert.equal(Math.floor(player.motion / 4), 150);
});

test('walls and newly blocked destinations stop movement on the occupied tile', () => {
  const player = { x: 10, y: 10, motion: 0 };
  move(player, 'right', 150, x => x !== 11);
  assert.equal(player.motion, 0);
  move(player, 'right', 150);
  move(player, 'right', 150, x => x !== 11);
  assert.deepEqual([player.x, player.motion], [10, 0]);
  move(player, 'right', 300);
  move(player, 'left', 150, x => x !== 10);
  assert.deepEqual([player.x, player.motion], [11, 0]);
});

function fixture(smoothMovement = true) {
  const game = new Game({ map: { width: 100, height: 100, tiles: '.'.repeat(10000) }, now: () => 0, powerUpShare: 0 });
  const messages = [];
  const seat = game.connect((type, body) => messages.push({ type, body }), {
    binarySnapshots: true, collapseSnapshots: true, rankedSnapshots: true, standingsSnapshots: true,
    powerUpSnapshots: true, healSnapshots: true, ghostControls: true, smoothMovement
  });
  const send = (type, fields = {}) => game.handle(seat, { type, ...fields });
  send('create_room', { requestId: 1, displayName: 'Movement test' });
  send('client_ready', { ready: true });
  send('start_match');
  game.tick();
  seat.room.botControllers.clear();
  Object.assign(seat.player, { x: 49, y: 49 });
  const last = type => messages.findLast(message => message.type === type).body;
  return { game, room: seat.room, player: seat.player, send, last };
}

test('movement crosses half a tile before placing a bomb, and binary version 7 keeps the fractional position', () => {
  for (const [steps, expectedX] of [[1, 49], [2, 50]]) {
    const { game, room, player, send, last } = fixture();
    const start = last('match_start');
    assert.equal(start.smoothMovement, true);
    for (let step = 1; step <= steps; step++) {
      send('input', { seq: step, move: 'right', placeBomb: step === steps });
      game.tick();
    }
    assert.equal(player.x, expectedX);
    assert.equal(room.combat.bombs.get(49 * 100 + expectedX).ownerPlayerId, player.playerId);
    const frame = last('snapshot');
    assert.equal(frame[0], 7);
    const decoded = snapshots.decodeBinarySnapshot(Uint8Array.from(frame).buffer, start);
    assert.equal(decoded.players.length, 99);
    assert.ok(decoded.players.every(entry => Number.isInteger(entry.motion)));
    const me = decoded.players.find(entry => entry.playerId === player.playerId);
    assert.deepEqual([me.x, Math.floor(me.motion / 4)], [expectedX, steps * 150]);
    send('input', { seq: steps + 1, move: 'none', placeBomb: false });
    game.tick();
    assert.deepEqual([player.x, player.motion], [expectedX, 0]);
  }
});

test('a client without fractional snapshots still plays a grid match with version 6', () => {
  const { game, player, send, last } = fixture(false);
  assert.equal(last('match_start').smoothMovement, undefined);
  send('input', { seq: 1, move: 'right', placeBomb: false });
  game.tick();
  assert.equal(player.x, 50);
  assert.equal(last('snapshot')[0], 6);
});

test('a blast uses the occupied tile at the half-tile boundary', () => {
  for (const steps of [1, 2]) {
    const { game, room, player, send } = fixture();
    const rival = room.bots.find(bot => bot.squadId !== player.squadId);
    Object.assign(rival, { x: 51, y: 49 });
    const fuseTicks = room.combat.fuseMs / room.combat.tickMs;
    assert.equal(room.combat.placeBomb(rival, room.tick + steps - fuseTicks), true);
    send('input', { seq: 1, move: 'right', placeBomb: false });
    for (let i = 0; i < steps; i++) game.tick();
    assert.equal(player.hp, steps === 1 ? 3 : 2);
  }
});

test('both ends of an unfinished living step stop a sliding bomb', () => {
  const { room, player } = fixture();
  move(player, 'right', 180);
  const rival = room.bots.find(bot => bot.squadId !== player.squadId);
  Object.assign(rival, { x: 51, y: 49 });
  assert.equal(room.combat.placeBomb(rival, room.tick), true);
  assert.equal(room.combat.kickBomb(51, 49, [-1, 0], room.tick), true);
  room.combat.slideBombs(room.tick + 2, [player]);
  const bomb = room.combat.bombs.get(49 * 100 + 51);
  assert.ok(bomb);
  assert.equal(bomb.slide, undefined);
  move(player, 'none', 150);
  assert.equal(room.combat.kickBomb(51, 49, [-1, 0], room.tick + 2), true);
  room.combat.slideBombs(room.tick + 4, [player]);
  assert.equal(room.combat.bombs.get(49 * 100 + 50), bomb);
});
