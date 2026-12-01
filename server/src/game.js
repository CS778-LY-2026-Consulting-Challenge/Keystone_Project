import { randomInt, randomUUID } from 'node:crypto';
import { directions } from './protocol.js';

export const TICK_RATE = 20;
export const MAX_SEATS = 99;
// Temporary skeleton arena, not the production map from #101.
export const MAP = Object.freeze({ width: 16, height: 12, tiles: Array.from({ length: 192 }, (_, i) => {
  const x = i % 16, y = Math.floor(i / 16);
  return x === 0 || y === 0 || x === 15 || y === 11 ? '#' : (x === 8 && y === 6 ? '+' : '.');
}).join('') });
const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

export class Game {
  constructor({ movementSpeed = 5, now = () => performance.now() } = {}) {
    if (![1, 2, 4, 5, 10, 20].includes(movementSpeed)) throw new Error('Movement speed must be one of 1, 2, 4, 5, 10, 20');
    this.movementSpeed = movementSpeed;
    this.now = now;
    this.rooms = new Map();
    this.nextPlayer = 1;
    this.nextSquad = 1;
  }
  connect(send) {
    return { send, room: null, player: null, ready: false, highestSeq: 0, ackSeq: 0,
      pending: null, move: 'none', lastInput: 0, nextMoveTick: 1, connected: true };
  }
  error(client, code, requestId) {
    client.send('error', { code, message: code.replaceAll('_', ' ').toLowerCase(), fatal: false,
      ...(requestId === undefined ? {} : { requestId }) });
  }
  handle(client, message) {
    if (!client.connected) return;
    const { type, requestId } = message;
    if (type === 'input') {
      if (client.room?.phase !== 'playing' || message.seq <= client.highestSeq) return;
      client.highestSeq = message.seq;
      client.pending = { move: message.move, placeBomb: (client.pending?.placeBomb ?? false) || message.placeBomb, lastSeq: message.seq };
      client.lastInput = this.now();
      return;
    }
    if (type === 'client_ready') {
      if (client.room?.phase !== 'lobby') return this.error(client, 'INVALID_ACTION');
      if (client.ready === message.ready) return;
      client.ready = message.ready;
      const room = client.room;
      if (room.pendingLobbyUpdate === 'members') return;
      if (!this.startIfReady(room)) room.pendingLobbyUpdate = 'ready';
      return;
    }
    if (client.room) return this.error(client, 'INVALID_ACTION', requestId);
    let room;
    if (type === 'create_room') {
      let inviteCode;
      do { inviteCode = Array.from({ length: 6 }, () => alphabet[randomInt(alphabet.length)]).join(''); } while (this.rooms.has(inviteCode));
      room = { roomId: randomUUID(), inviteCode, squadId: this.nextSquad++, phase: 'lobby', members: new Set(), tick: 0 };
      this.rooms.set(inviteCode, room);
    } else {
      room = this.rooms.get(message.inviteCode);
      if (!room) return this.error(client, 'ROOM_NOT_FOUND', requestId);
      if (room.phase !== 'lobby') return this.error(client, 'MATCH_ALREADY_STARTED', requestId);
      if (room.members.size >= MAX_SEATS) return this.error(client, 'ROOM_FULL', requestId);
    }
    client.room = room;
    client.player = { playerId: this.nextPlayer++, squadId: room.squadId, displayName: message.displayName };
    room.members.add(client);
    client.send('joined', { requestId, roomId: room.roomId, inviteCode: room.inviteCode,
      playerId: client.player.playerId, squadId: room.squadId, tickRateHz: TICK_RATE });
    room.pendingLobbyUpdate = 'members';
  }
  lobby(room) {
    const state = { roomId: room.roomId, phase: 'lobby', seatCount: room.members.size, maxSeats: MAX_SEATS,
      squadId: room.squadId, squadMembers: [...room.members].map(({ player: { playerId, displayName }, ready }) => ({ playerId, displayName, ready })) };
    for (const client of room.members) client.send('lobby_state', state);
  }
  startIfReady(room) {
    if (room.phase !== 'lobby' || room.members.size < 2 ||
        ![...room.members].every((client) => client.connected && client.ready)) return false;
    this.start(room);
    return true;
  }
  start(room) {
    room.pendingLobbyUpdate = null;
    room.phase = 'playing'; room.matchId = randomUUID();
    const floor = Array.from(MAP.tiles).flatMap((tile, i) => tile === '.' ? [i] : []);
    const roster = [...room.members].map((c) => ({ ...c.player }));
    [...room.members].forEach((client, index) => {
      const i = floor[index];
      Object.assign(client.player, { x: i % MAP.width, y: Math.floor(i / MAP.width), facing: 'down' });
      client.send('match_start', { matchId: room.matchId, tick: 0, map: MAP, roster });
    });
    this.snapshot(room);
  }
  snapshot(room) {
    const players = [...room.members].map(({ player: { playerId, squadId, x, y, facing } }) => ({ playerId, squadId, x, y, facing }));
    for (const client of room.members) if (client.connected) client.send('snapshot', {
      matchId: room.matchId, tick: room.tick, ackSeq: client.ackSeq, elapsedMs: room.tick * 50, players });
  }
  tick() {
    for (const room of this.rooms.values()) {
      if (room.phase === 'lobby') {
        if (room.pendingLobbyUpdate) {
          room.pendingLobbyUpdate = null;
          this.lobby(room);
          // A send can disconnect a member. Publish that change next tick before starting.
          if (!room.pendingLobbyUpdate) this.startIfReady(room);
        }
        continue;
      }
      room.tick++;
      for (const client of room.members) {
        if (client.pending) {
          client.move = client.pending.move; client.ackSeq = client.pending.lastSeq; client.pending = null;
        }
        if (this.now() - client.lastInput >= 2000) client.move = 'none';
        // Idle ticks expire old cooldowns without shortening a future one.
        if (client.move === 'none') { client.nextMoveTick = Math.max(client.nextMoveTick, room.tick + 1); continue; }
        client.player.facing = client.move;
        if (room.tick < client.nextMoveTick) continue;
        client.nextMoveTick += TICK_RATE / this.movementSpeed;
        const [dx, dy] = directions[client.move];
        const x = client.player.x + dx, y = client.player.y + dy;
        if (x >= 0 && x < MAP.width && y >= 0 && y < MAP.height && MAP.tiles[y * MAP.width + x] === '.') {
          Object.assign(client.player, { x, y });
        }
      }
      this.snapshot(room);
    }
  }
  disconnect(client) {
    if (!client.connected) return;
    client.connected = false; client.pending = null; client.move = 'none';
    const room = client.room;
    if (!room) return;
    if (room.phase === 'lobby') {
      room.members.delete(client);
      client.room = null;
      room.pendingLobbyUpdate = 'members';
      // Readiness and broadcasts are reconsidered on the next tick. Removal
      // itself is synchronous, even when disconnect happens during a send.
    }
    // Preserve a disconnected match participant in snapshots; knockout/reconnect are later issues.
    if (![...room.members].some((c) => c.connected)) this.rooms.delete(room.inviteCode);
  }
}
