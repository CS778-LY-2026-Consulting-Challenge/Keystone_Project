import { randomInt, randomUUID } from 'node:crypto';
import { directions } from './protocol.js';
import { fillBots, shuffle, unusedId } from './roster.js';
import { encodePlayers, encodeSnapshot } from './snapshot-codec.js';

export const TICK_RATE = 20;
export const MAX_SEATS = 99;
export const SQUAD_SIZE = 3;
const COUNTDOWN_MS = 10_000;
const ACK_TIMEOUT_MS = 1000;
const SYNC_COOLDOWN_MS = 250;
const MAP_HISTORY_TICKS = 100;
const RESUME_WINDOW_MS = 30_000;
const MATCH_REPLACED_CLOSE_CODE = 4000;
const INVITE_BASE_URL = 'https://cs778.gaoharry.com/dev/';
// Temporary skeleton arena, not the production map from #101.
export const MAP = Object.freeze({ width: 16, height: 12, tiles: Array.from({ length: 192 }, (_, i) => {
  const x = i % 16, y = Math.floor(i / 16);
  return x === 0 || y === 0 || x === 15 || y === 11 ? '#' : (x === 8 && y === 6 ? '+' : '.');
}).join('') });
const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

// Set iteration follows admission order, including after a lobby departure.
function lobbyHost(room) {
  return room.members.values().next().value;
}

export class Game {
  constructor({ movementSpeed = 5, countdownMs = COUNTDOWN_MS, inviteBaseUrl = INVITE_BASE_URL,
    map = MAP, now = () => performance.now() } = {}) {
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
    if (typeof map?.tiles !== 'string' || ![map.width, map.height].every(size => Number.isInteger(size) && size > 0 && size <= 65536) ||
        /[^.#+]/.test(map.tiles) || map.tiles.length !== map.width * map.height) {
      throw new Error('Invalid match map');
    }
    this.map = { width: map.width, height: map.height, tiles: map.tiles };
    this.spawnTiles = Array.from(map.tiles).flatMap((tile, index) => tile === '.' ? [index] : []);
    if (this.spawnTiles.length < MAX_SEATS) throw new Error('Invalid match map');
    this.rooms = new Map();
    this.resumeSeats = new Map();
  }
  connect(send, { binarySnapshots = false, close } = {}) {
    return { send, close, binarySnapshots, room: null, player: null, ready: false, startPending: false, highestSeq: 0, ackSeq: 0,
      pending: null, move: 'none', lastInput: 0, nextMoveTick: 1, connected: true, resumeToken: null, resumeUntil: 0,
      lastAckTick: -1, lastSentTick: -1, fullMapTick: -1, lastAckAt: 0, lastSyncAt: -SYNC_COOLDOWN_MS };
  }
  error(client, code, requestId) {
    client.send('error', { code, message: code.replaceAll('_', ' ').toLowerCase(), fatal: false,
      ...(requestId === undefined ? {} : { requestId }) });
  }
  handle(client, message) {
    if (!client.connected) return;
    const { type, requestId } = message;
    if (type === 'resume_match') return this.resumeMatch(client, message.token);
    if (type === 'snapshot_ack' || type === 'snapshot_sync') {
      if (!client.binarySnapshots || client.room?.phase !== 'playing') return;
      const { tick } = message;
      if (tick > client.lastSentTick) return;
      const now = this.now();
      if (tick > client.lastAckTick) {
        client.lastAckTick = tick;
        client.lastAckAt = now;
      }
      if (type === 'snapshot_sync') {
        if (now - client.lastSyncAt < SYNC_COOLDOWN_MS) return;
        client.lastSyncAt = now;
        const forceFull = tick < client.fullMapTick || tick < client.lastAckTick;
        this.snapshot(client.room, [client], { forceFull, sync: true });
      }
      return;
    }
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
    room.tiles = Array.from(this.map.tiles);
    room.fullTiles = this.map.tiles;
    room.pendingTiles = new Map();
    room.mapChanges = new Map();
    const humans = [...room.members].map(client => client.player);
    room.bots = fillBots(humans, room.playerIds, MAX_SEATS, SQUAD_SIZE);
    const players = [...humans, ...room.bots];
    const tiles = shuffle([...this.spawnTiles]);
    players.forEach((player, index) => {
      const tile = tiles[index];
      Object.assign(player, { x: tile % this.map.width, y: Math.floor(tile / this.map.width), facing: 'down' });
    });
    // Keep participant IDs and wire order independent of human or bot status.
    room.players = shuffle(players);
    room.roster = room.players.map(({ playerId, squadId, displayName }) => ({ playerId, squadId, displayName }));
    room.rosterSlots = new Map(room.roster.map((player, index) => [player.playerId, index]));
    for (const client of room.members) {
      client.startPending = false;
      if (client.binarySnapshots) {
        client.resumeToken = randomUUID();
        client.lastAckAt = this.now();
        this.resumeSeats.set(client.resumeToken, client);
      }
      this.sendMatchStart(client);
    }
    this.snapshot(room);
  }
  sendMatchStart(client) {
    const { room } = client;
    const map = client.binarySnapshots ? { width: this.map.width, height: this.map.height } : this.map;
    client.send('match_start', { matchId: room.matchId, tick: room.tick, map, roster: room.roster,
      ...(client.resumeToken && { resumeToken: client.resumeToken }) });
  }
  resumeMatch(client, token) {
    if (client.room || !client.binarySnapshots) return this.error(client, 'INVALID_ACTION');
    const previous = this.resumeSeats.get(token);
    if (!previous || (!previous.connected && previous.resumeUntil <= this.now())) {
      return this.error(client, 'MATCH_RESUME_EXPIRED');
    }
    const { room } = previous;
    this.disconnect(previous);
    previous.close?.(MATCH_REPLACED_CLOSE_CODE);
    room.members.delete(previous);
    Object.assign(client, { room, player: previous.player, resumeToken: token, lastAckAt: this.now(),
      nextMoveTick: Math.max(previous.nextMoveTick, room.tick + 1) });
    room.members.add(client);
    this.resumeSeats.set(token, client);
    this.sendMatchStart(client);
    this.snapshot(room, [client], { forceFull: true });
  }
  setTile(room, x, y, tile) {
    if (room.phase !== 'playing' || !Number.isInteger(x) || !Number.isInteger(y) ||
        x < 0 || x >= this.map.width || y < 0 || y >= this.map.height || !['.', '#', '+'].includes(tile)) return false;
    room.pendingTiles.set(y * this.map.width + x, tile);
    return true;
  }
  snapshot(room, recipients = room.members, { forceFull = false, sync = false } = {}) {
    const players = room.players.map(({ playerId, squadId, x, y, facing }) => ({
      playerId, squadId, x, y, facing,
    }));
    const now = this.now();
    let playerBytes;
    for (const client of recipients) {
      if (!client.connected || (!sync && client.binarySnapshots && now - client.lastAckAt >= ACK_TIMEOUT_MS)) continue;
      const snapshot = {
        matchId: room.matchId,
        tick: room.tick,
        ackSeq: client.ackSeq,
        elapsedMs: room.tick * 50,
        players,
      };
      if (!client.binarySnapshots) {
        client.send('snapshot', snapshot);
        continue;
      }
      const baseTick = Math.max(client.lastAckTick, client.fullMapTick);
      const full = forceFull || baseTick < 0 || room.tick - baseTick > MAP_HISTORY_TICKS;
      let map;
      if (full) {
        room.fullTiles ??= room.tiles.join('');
        map = { tiles: room.fullTiles };
        client.fullMapTick = room.tick;
      } else {
        const changes = [];
        for (const [index, changedAt] of room.mapChanges) {
          if (changedAt > baseTick) changes.push([index, room.tiles[index]]);
        }
        map = { baseTick, changes };
      }
      playerBytes ??= encodePlayers(players, room.rosterSlots);
      client.lastSentTick = room.tick;
      client.send('snapshot', encodeSnapshot(snapshot, room.rosterSlots, map, playerBytes));
    }
  }
  tick() {
    const now = this.now();
    for (const room of this.rooms.values()) {
      if (room.phase === 'lobby') {
        this.tickLobby(room);
        continue;
      }
      for (const member of room.members) {
        if (!member.connected && member.resumeToken && member.resumeUntil <= now) {
          this.resumeSeats.delete(member.resumeToken);
          room.members.delete(member);
        }
      }
      if (![...room.members].some(member => member.connected || member.resumeToken)) {
        this.rooms.delete(room.inviteCode);
        continue;
      }
      room.tick++;
      for (const [index, tile] of room.pendingTiles) {
        if (room.tiles[index] === tile) continue;
        room.tiles[index] = tile;
        room.fullTiles = null;
        room.mapChanges.set(index, room.tick);
      }
      room.pendingTiles.clear();
      for (const [index, changedAt] of room.mapChanges) {
        if (room.tick - changedAt >= MAP_HISTORY_TICKS) room.mapChanges.delete(index);
      }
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
        if (x >= 0 && x < this.map.width && y >= 0 && y < this.map.height && room.tiles[y * this.map.width + x] === '.') {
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
      room.playerIds.delete(client.player.playerId);
      room.countdownEndsAt = null;
      room.lobbyDirty = true;
      // Readiness and broadcasts are reconsidered on the next tick. Removal
      // itself is synchronous, even when disconnect happens during a send.
    }
    if (client.resumeToken) client.resumeUntil = this.now() + RESUME_WINDOW_MS;
    if (![...room.members].some(c => c.connected || c.resumeToken)) this.rooms.delete(room.inviteCode);
  }
}
