import { randomInt, randomUUID } from 'node:crypto';
import { Combat, MAX_HEARTS } from './combat.js';
import { directions } from './protocol.js';
import { fillBots, shuffle, unusedId } from './roster.js';

export const TICK_RATE = 20;
const TICK_MS = 1000 / TICK_RATE;
export const MAX_SEATS = 99;
export const SQUAD_SIZE = 3;
const COUNTDOWN_MS = 10_000;
const INVITE_BASE_URL = 'https://cs778.gaoharry.com/dev/';
const MAP_WIDTH = 100;
const MAP_HEIGHT = 100;
const ARENA_BLOCK_SIZE = 10;

function isPassage(offset) {
  return offset === 4 || offset === 5;
}

export const MAP = Object.freeze({
  width: MAP_WIDTH,
  height: MAP_HEIGHT,
  tiles: Array.from({ length: MAP_WIDTH * MAP_HEIGHT }, (_, i) => {
    const x = i % MAP_WIDTH;
    const y = Math.floor(i / MAP_WIDTH);
    if (x === 0 || y === 0 || x === MAP_WIDTH - 1 || y === MAP_HEIGHT - 1) return '#';
    const blockX = x % ARENA_BLOCK_SIZE;
    const blockY = y % ARENA_BLOCK_SIZE;
    if ((blockX === 0 && !isPassage(blockY)) || (blockY === 0 && !isPassage(blockX))) return '#';
    if ((blockX === 3 || blockX === 7) && (blockY === 3 || blockY === 7)) return '+';
    return '.';
  }).join('')
});
// The outer wall keeps every floor tile's cardinal neighbors within the map.
const spawnTiles = Array.from(MAP.tiles).flatMap((tile, i) => {
  if (tile !== '.') return [];
  const neighbors = [i - 1, i + 1, i - MAP.width, i + MAP.width];
  const exits = neighbors.filter(neighbor => MAP.tiles[neighbor] === '.').length;
  return exits >= 2 ? [i] : [];
});
const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

// Set iteration follows admission order, including after a lobby departure.
function lobbyHost(room) {
  return room.members.values().next().value;
}

export class Game {
  constructor({ movementSpeed = 5, countdownMs = COUNTDOWN_MS, inviteBaseUrl = INVITE_BASE_URL,
    now = () => performance.now() } = {}) {
    if (![1, 2, 4, 5, 10, 20].includes(movementSpeed)) throw new Error('Movement speed must be one of 1, 2, 4, 5, 10, 20');
    if (!Number.isSafeInteger(countdownMs) || countdownMs <= 0) throw new Error('Countdown must be a positive number of milliseconds');
    const invitePage = new URL(inviteBaseUrl);
    if (!['http:', 'https:'].includes(invitePage.protocol) || invitePage.username || invitePage.password) {
      throw new Error('Invite base URL must be an HTTP(S) URL without credentials');
    }
    this.invitePage = invitePage.href;
    this.countdownMs = countdownMs;
    this.movementSpeed = movementSpeed;
    this.now = now;
    this.rooms = new Map();
  }
  connect(send) {
    return { send, room: null, player: null, ready: false, startPending: false, highestSeq: 0, ackSeq: 0,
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
    if (type === 'start_match') {
      const room = client.room;
      if (room?.phase !== 'lobby' || lobbyHost(room) !== client || ![...room.members].every(member => member.ready)) {
        return this.error(client, 'INVALID_ACTION');
      }
      // The normal tick publishes the final lobby state and starts the match once.
      client.startPending = true;
      room.startRequested = true;
      return;
    }
    if (type === 'client_ready') {
      if (client.room?.phase !== 'lobby') return this.error(client, 'INVALID_ACTION');
      if (client.ready === message.ready) return;
      client.ready = message.ready;
      const room = client.room;
      if (!client.ready) {
        room.startRequested = false;
        room.countdownEndsAt = null;
      }
      room.lobbyDirty = true;
      return;
    }
    if (client.room) return this.error(client, 'INVALID_ACTION', requestId);
    let room;
    if (type === 'create_room') {
      let inviteCode;
      do { inviteCode = Array.from({ length: 6 }, () => alphabet[randomInt(alphabet.length)]).join(''); } while (this.rooms.has(inviteCode));
      const inviteUrl = new URL(this.invitePage);
      inviteUrl.searchParams.set('invite', inviteCode);
      room = {
        roomId: randomUUID(), inviteCode, inviteUrl: inviteUrl.href, squadId: randomInt(1, 2 ** 48),
        phase: 'lobby', members: new Set(), playerIds: new Set(), tick: 0,
        startRequested: false, countdownEndsAt: null, lastCountdownSeconds: null, lobbyDirty: true
      };
      this.rooms.set(inviteCode, room);
    } else {
      room = this.rooms.get(message.inviteCode);
      if (!room) return this.error(client, 'ROOM_NOT_FOUND', requestId);
      if (room.phase !== 'lobby') return this.error(client, 'MATCH_ALREADY_STARTED', requestId);
      if (room.members.size >= SQUAD_SIZE) return this.error(client, 'SQUAD_FULL', requestId);
    }
    client.room = room;
    client.player = { playerId: unusedId(room.playerIds), squadId: room.squadId, displayName: message.displayName };
    room.members.add(client);
    room.startRequested = false;
    room.countdownEndsAt = null;
    room.lobbyDirty = true;
    client.send('joined', { requestId, roomId: room.roomId, inviteCode: room.inviteCode, inviteUrl: room.inviteUrl,
      playerId: client.player.playerId, squadId: room.squadId, tickRateHz: TICK_RATE });
  }
  lobby(room, countdownMs) {
    const state = { roomId: room.roomId, phase: 'lobby', seatCount: room.members.size, maxSeats: MAX_SEATS,
      countdownMs, hostPlayerId: lobbyHost(room).player.playerId, squadId: room.squadId,
      squadMembers: [...room.members].map(({ player: { playerId, displayName }, ready }) => ({ playerId, displayName, ready })) };
    for (const client of room.members) {
      // A join or readiness change can cancel a start before the same tick broadcasts.
      if (client.startPending && countdownMs !== 0) {
        client.startPending = false;
        this.error(client, 'INVALID_ACTION');
      }
      if (client.connected) client.send('lobby_state', state);
    }
  }
  tickLobby(room) {
    const now = this.now();
    if (room.members.size === SQUAD_SIZE && [...room.members].every(client => client.ready)) {
      room.countdownEndsAt ??= now + this.countdownMs;
    }
    let countdownMs = null;
    if (room.startRequested) countdownMs = 0;
    else if (room.countdownEndsAt !== null) countdownMs = Math.max(0, Math.ceil(room.countdownEndsAt - now));
    const countdownSeconds = countdownMs === null ? null : Math.ceil(countdownMs / 1000);
    if (room.lobbyDirty || countdownSeconds !== room.lastCountdownSeconds) {
      room.lobbyDirty = false;
      room.lastCountdownSeconds = countdownSeconds;
      this.lobby(room, countdownMs);
    }
    // A lobby send can disconnect a member synchronously. Publish that change before starting.
    if (countdownMs === 0 && !room.lobbyDirty) this.start(room);
  }
  start(room) {
    room.phase = 'playing';
    room.matchId = randomUUID();
    room.combat = new Combat(MAP, TICK_MS);
    const humans = [...room.members].map(client => client.player);
    room.bots = fillBots(humans, room.playerIds, MAX_SEATS, SQUAD_SIZE);
    const players = [...humans, ...room.bots];
    const tiles = shuffle([...spawnTiles]);
    players.forEach((player, index) => {
      const tile = tiles[index];
      Object.assign(player, { x: tile % MAP.width, y: Math.floor(tile / MAP.width), facing: 'down',
        hp: MAX_HEARTS, invulnerableUntilMs: 0 });
    });
    // Keep participant IDs and wire order independent of human or bot status.
    room.players = shuffle(players);
    const roster = room.players.map(({ playerId, squadId, displayName }) => ({ playerId, squadId, displayName }));
    for (const client of room.members) {
      client.startPending = false;
      client.send('match_start', { matchId: room.matchId, tick: 0, map: MAP, roster });
    }
    this.snapshot(room);
  }
  snapshot(room, tileChanges = []) {
    const players = room.players.map(({ playerId, squadId, x, y, facing, hp, invulnerableUntilMs, knockout }) => ({
      playerId, squadId, x, y, facing, hp, invulnerableUntilMs, ...(knockout ? { knockout } : {})
    }));
    const combat = room.combat.snapshot(room.tick);
    for (const client of room.members) if (client.connected) client.send('snapshot', {
      matchId: room.matchId, tick: room.tick, ackSeq: client.ackSeq, elapsedMs: room.tick * TICK_MS,
      players, ...combat, tileChanges });
  }
  movePlayer(client, room) {
    if (this.now() - client.lastInput >= 2000) client.move = 'none';
    // Idle ticks expire old cooldowns without shortening a future one.
    if (client.move === 'none') {
      client.nextMoveTick = Math.max(client.nextMoveTick, room.tick + 1);
      return;
    }
    client.player.facing = client.move;
    if (room.tick < client.nextMoveTick) return;
    client.nextMoveTick += TICK_RATE / this.movementSpeed;
    const [dx, dy] = directions[client.move];
    const x = client.player.x + dx, y = client.player.y + dy;
    // Check the destination so players already on a bomb tile can leave it.
    if (room.combat.isOpenFloor(x, y)) Object.assign(client.player, { x, y });
  }
  tick() {
    for (const room of this.rooms.values()) {
      if (room.phase === 'lobby') {
        this.tickLobby(room);
        continue;
      }
      room.tick++;
      const bombPlacements = [];
      for (const client of room.members) {
        const pending = client.pending;
        if (pending) {
          client.move = pending.move;
          client.ackSeq = pending.lastSeq;
          client.pending = null;
        }
        if (!client.connected || client.player.hp === 0) continue;
        this.movePlayer(client, room);
        if (pending?.placeBomb) bombPlacements.push(client.player);
      }
      bombPlacements.sort((a, b) => a.playerId - b.playerId);
      for (const player of bombPlacements) room.combat.placeBomb(player, room.tick);
      this.snapshot(room, room.combat.advance(room.tick, room.players));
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
      room.playerIds.delete(client.player.playerId);
      room.countdownEndsAt = null;
      room.lobbyDirty = true;
      // Readiness and broadcasts are reconsidered on the next tick. Removal
      // itself is synchronous, even when disconnect happens during a send.
    }
    // A disconnected participant stays in the match and can still be hit.
    if (![...room.members].some((c) => c.connected)) this.rooms.delete(room.inviteCode);
  }
}
