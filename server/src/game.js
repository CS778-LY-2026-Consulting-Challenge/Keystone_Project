import { randomInt, randomUUID } from 'node:crypto';
import { BotController, forecastDanger } from './bots.js';
import { Combat, FUSE_MS, MAX_HEARTS } from './combat.js';
import { POWER_UP_SHARE, POWER_UP_TILES, START, hasDefaultPowerUps, powerUpState } from './power-ups.js';
import { directions } from './protocol.js';
import { fillBots, randomCharacter, shuffle, unusedId } from './roster.js';
import { encodePlayers, encodeSnapshot, encodeCombat } from './snapshot-codec.js';

export const TICK_RATE = 20;
const TICK_MS = 1000 / TICK_RATE;
export const MAX_SEATS = 99;
export const SQUAD_SIZE = 3;
// Human seats in one room. The room has ROOM_CAPACITY / SQUAD_SIZE squads (rounded up). Joiners fill them
// in order, players can switch to a squad with a free seat, and bots fill the rest of the 99 seats.
export const ROOM_CAPACITY = 27;
const COUNTDOWN_MS = 10_000;
const ACK_TIMEOUT_MS = 1000;
const SYNC_COOLDOWN_MS = 250;
const MAP_HISTORY_TICKS = 100;
const RESUME_WINDOW_MS = 30_000;
const MATCH_REPLACED_CLOSE_CODE = 4000;
const INVITE_BASE_URL = 'https://cs778.gaoharry.com/dev/';
const MAP_WIDTH = 100;
const MAP_HEIGHT = 100;
const ARENA_BLOCK_SIZE = 10;
const COLLAPSE_WARNING_MS = 5_000;
const COLLAPSE_START_MS = 60_000;
const COLLAPSE_INTERVAL_MS = 15_000;
const MATCH_DURATION_MS = 210_000;
const COLLAPSE_WAVE_COUNT = 9;
const COLLAPSE_STEP = ARENA_BLOCK_SIZE / 2;
// A healing tile ('h' in map.terrain) gives one heart, then rests this long.
export const HEAL_COOLDOWN_MS = 20_000;

function squadHealth(players) {
  const totals = new Map();
  for (const { squadId, hp } of players) {
    totals.set(squadId, (totals.get(squadId) ?? 0) + hp);
  }
  return totals;
}

function finishMatch(room, health, reason) {
  const standings = Array.from(health, ([squadId, hp]) => ({
    squadId, hp, tick: Infinity, ...room.squadEliminations.get(squadId)
  }));
  standings.sort((a, b) => (a.tick === b.tick ? b.hp - a.hp : b.tick - a.tick));
  let rank = 0;
  for (const [index, squad] of standings.entries()) {
    const previous = standings[index - 1];
    if (!previous || previous.tick !== squad.tick || previous.hp !== squad.hp) rank = index + 1;
    room.squadRanks.set(squad.squadId, rank);
  }
  room.squadStandings = standings.map(({ squadId }) => ({ squadId, rank: room.squadRanks.get(squadId) }));
  const [first, second] = standings;
  const winnerSquadId = room.squadRanks.get(second?.squadId) === 1 ? null : first.squadId;
  room.result = { winnerSquadId, reason };
  room.phase = 'finished';
}

function isPassage(offset) {
  return offset === 4 || offset === 5;
}

function arenaCells(cell) {
  return Array.from({ length: MAP_WIDTH * MAP_HEIGHT }, (_, i) => cell(i % MAP_WIDTH, Math.floor(i / MAP_WIDTH))).join('');
}

export const MAP = Object.freeze({
  width: MAP_WIDTH,
  height: MAP_HEIGHT,
  tiles: arenaCells((x, y) => {
    if (x === 0 || y === 0 || x === MAP_WIDTH - 1 || y === MAP_HEIGHT - 1) return '#';
    const blockX = x % ARENA_BLOCK_SIZE;
    const blockY = y % ARENA_BLOCK_SIZE;
    if ((blockX === 0 && !isPassage(blockY)) || (blockY === 0 && !isPassage(blockX))) return '#';
    // Breakable walls on a ring around each block's centre (#145 doubled them).
    const ring = blockX >= 3 && blockX <= 7 && blockY >= 3 && blockY <= 7;
    if (ring && (blockX + blockY) % 2 === 0 && (blockX === 3 || blockX === 7 || blockY === 3 || blockY === 7)) return '+';
    return '.';
  }),
  // One healing tile in the middle of every third block, nine in all.
  terrain: arenaCells((x, y) => {
    const blockX = Math.floor(x / ARENA_BLOCK_SIZE), blockY = Math.floor(y / ARENA_BLOCK_SIZE);
    return blockX % 3 === 1 && blockY % 3 === 1 && x % ARENA_BLOCK_SIZE === 5 && y % ARENA_BLOCK_SIZE === 5 ? 'h' : '.';
  })
});
const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
const POWER_UP_PATTERN = new RegExp(`^[${POWER_UP_TILES}]$`);
const POWER_UP_PATTERN_ALL = new RegExp(`[${POWER_UP_TILES}]`, 'g');

// Set iteration follows admission order, including after a lobby departure.
function lobbyHost(room) {
  return room.members.values().next().value;
}

export class Game {
  constructor({ movementSpeed = 5, countdownMs = COUNTDOWN_MS, inviteBaseUrl = INVITE_BASE_URL, roomCapacity = ROOM_CAPACITY,
    collapseStartMs = COLLAPSE_START_MS, collapseIntervalMs = COLLAPSE_INTERVAL_MS,
    matchDurationMs = MATCH_DURATION_MS, map = MAP, now = () => performance.now(), botRandom = Math.random,
    powerUpShare = POWER_UP_SHARE, powerUpRandom = Math.random, fuseMs = FUSE_MS, startRange = START.range } = {}) {
    if (![1, 2, 4, 5, 10, 20].includes(movementSpeed)) throw new Error('Movement speed must be one of 1, 2, 4, 5, 10, 20');
    if (!Number.isSafeInteger(countdownMs) || countdownMs <= 0) throw new Error('Countdown must be a positive number of milliseconds');
    if (!Number.isSafeInteger(roomCapacity) || roomCapacity < 1 || roomCapacity > MAX_SEATS) {
      throw new Error(`Room capacity must be from 1 to ${MAX_SEATS}`);
    }
    if (!Number.isSafeInteger(collapseStartMs) || collapseStartMs < COLLAPSE_WARNING_MS) {
      throw new Error('Collapse start must be at least 5000 ms');
    }
    if (!Number.isSafeInteger(collapseIntervalMs) || collapseIntervalMs < COLLAPSE_WARNING_MS) {
      throw new Error('Collapse interval must be at least 5000 ms');
    }
    const lastWaveAtMs = collapseStartMs + (COLLAPSE_WAVE_COUNT - 1) * collapseIntervalMs;
    if (!Number.isSafeInteger(matchDurationMs) || matchDurationMs < lastWaveAtMs) {
      throw new Error('Match duration must be at least the final collapse time');
    }
    if (typeof powerUpShare !== 'number' || !(powerUpShare >= 0 && powerUpShare <= 1)) {
      throw new Error('Power-up share must be from 0 to 1');
    }
    this.powerUpShare = powerUpShare;
    this.powerUpRandom = powerUpRandom;
    this.fuseMs = fuseMs;
    this.startRange = startRange;
    const invitePage = new URL(inviteBaseUrl);
    if (!['http:', 'https:'].includes(invitePage.protocol) || invitePage.username || invitePage.password) {
      throw new Error('Invite base URL must be an HTTP(S) URL without credentials');
    }
    this.invitePage = invitePage.href;
    this.countdownMs = countdownMs;
    this.roomCapacity = roomCapacity;
    this.moveInterval = TICK_RATE / movementSpeed;
    this.matchDurationMs = matchDurationMs;
    this.now = now;
    this.botRandom = botRandom;
    if (typeof map?.tiles !== 'string' || ![map.width, map.height].every(size => Number.isInteger(size) && size > 0 && size <= 65536) ||
        /[^.#+]/.test(map.tiles) || map.tiles.length !== map.width * map.height) {
      throw new Error('Invalid match map');
    }
    if (map.terrain !== undefined && (typeof map.terrain !== 'string' || map.terrain.length !== map.tiles.length)) {
      throw new Error('Invalid match map');
    }
    // name and terrain are optional. Clients use name to pick the art.
    this.map = { width: map.width, height: map.height, tiles: map.tiles,
      ...(map.name && { name: map.name }), ...(map.terrain && { terrain: map.terrain }) };
    this.collapseWaves = Array.from({ length: COLLAPSE_WAVE_COUNT }, (_, index) => ({
      atMs: collapseStartMs + index * collapseIntervalMs,
      inset: Math.floor((index + 1) * COLLAPSE_STEP * Math.min(map.width, map.height) / MAP_WIDTH)
    })).filter((wave, index, waves) => wave.inset > (waves[index - 1]?.inset ?? 0));
    this.finalStageMs = (this.collapseWaves.at(-1)?.atMs ?? matchDurationMs) - COLLAPSE_WARNING_MS;
    // The settings the next match starts with. Each match keeps a copy in room.settings.
    this.settings = Object.freeze({
      map: Object.freeze({ name: this.map.name ?? null, width: map.width, height: map.height }),
      movementSpeed, countdownMs, matchDurationMs, collapseStartMs, collapseIntervalMs, finalStageAtMs: this.finalStageMs
    });
    this.spawnTiles = Array.from(map.tiles).flatMap((tile, index) => {
      if (tile !== '.') return [];
      const x = index % map.width;
      const neighbors = [index - map.width, index + map.width];
      if (x > 0) neighbors.push(index - 1);
      if (x + 1 < map.width) neighbors.push(index + 1);
      return neighbors.filter(neighbor => map.tiles[neighbor] === '.').length >= 2 ? [index] : [];
    });
    if (this.spawnTiles.length < MAX_SEATS) throw new Error('Invalid match map');
    this.rooms = new Map();
    this.resumeSeats = new Map();
  }
  connect(send, { binarySnapshots = false, collapseSnapshots = false, rankedSnapshots = false, standingsSnapshots = false,
    powerUpSnapshots = false, healSnapshots = false, coastlineCollapse = false, close } = {}) {
    return { send, close, binarySnapshots, collapseSnapshots, rankedSnapshots, standingsSnapshots, powerUpSnapshots, healSnapshots, coastlineCollapse, room: null, player: null, ready: false, startPending: false, highestSeq: 0, ackSeq: 0,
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
      if (!client.binarySnapshots || !['playing', 'finished'].includes(client.room?.phase)) return;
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
      client.pending = { move: message.move, placeBomb: (client.pending?.placeBomb ?? false) || message.placeBomb,
        detonate: (client.pending?.detonate ?? false) || message.detonate === true, lastSeq: message.seq };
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
    if (type === 'switch_squad') {
      const room = client.room;
      const target = room?.squads.get(message.squadId);
      if (room?.phase !== 'lobby' || !target) return this.error(client, 'INVALID_ACTION');
      if (target.has(client)) return;
      if (target.size >= SQUAD_SIZE) return this.error(client, 'SQUAD_FULL');
      room.squads.get(client.player.squadId).delete(client);
      target.add(client);
      client.player.squadId = message.squadId;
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
        roomId: randomUUID(), inviteCode, inviteUrl: inviteUrl.href,
        phase: 'lobby', members: new Set(), squads: new Map(), playerIds: new Set(), tick: 0,
        startRequested: false, countdownEndsAt: null, lastCountdownSeconds: null, lobbyDirty: true
      };
      const squadIds = new Set();
      for (let squad = 0; squad < Math.ceil(this.roomCapacity / SQUAD_SIZE); squad++) {
        room.squads.set(unusedId(squadIds), new Set());
      }
      this.rooms.set(inviteCode, room);
    } else {
      room = this.rooms.get(message.inviteCode);
      if (!room) return this.error(client, 'ROOM_NOT_FOUND', requestId);
      if (room.phase !== 'lobby') return this.error(client, 'MATCH_ALREADY_STARTED', requestId);
      if (room.members.size >= this.roomCapacity) return this.error(client, 'ROOM_FULL', requestId);
    }
    // Take the squad the joiner asks for if it has a free seat. A client asks for its last squad when it rejoins
    // after a dropped connection. Otherwise take the first squad with a free seat; the room has enough for its capacity.
    const asked = type === 'join_room' ? room.squads.get(message.squadId) : undefined;
    const [squadId] = asked?.size < SQUAD_SIZE ? [message.squadId]
      : [...room.squads].find(([, members]) => members.size < SQUAD_SIZE);
    client.room = room;
    client.player = { playerId: unusedId(room.playerIds), squadId, displayName: message.displayName };
    room.members.add(client);
    room.squads.get(squadId).add(client);
    room.startRequested = false;
    room.countdownEndsAt = null;
    room.lobbyDirty = true;
    client.send('joined', { requestId, roomId: room.roomId, inviteCode: room.inviteCode, inviteUrl: room.inviteUrl,
      playerId: client.player.playerId, squadId, tickRateHz: TICK_RATE });
  }
  lobby(room, countdownMs) {
    const squads = Array.from(room.squads, ([squadId, members]) => ({ squadId,
      members: Array.from(members, ({ player: { playerId, displayName }, ready }) => ({ playerId, displayName, ready })) }));
    const state = { roomId: room.roomId, phase: 'lobby', seatCount: room.members.size, maxSeats: this.roomCapacity,
      countdownMs, hostPlayerId: lobbyHost(room).player.playerId };
    for (const client of room.members) {
      // A join or readiness change can cancel a start before the same tick broadcasts.
      if (client.startPending && countdownMs !== 0) {
        client.startPending = false;
        this.error(client, 'INVALID_ACTION');
      }
      const { squadId } = client.player;
      const squadMembers = squads.find(squad => squad.squadId === squadId).members;
      if (client.connected) client.send('lobby_state', { ...state, squadId, squadMembers, squads });
    }
  }
  tickLobby(room) {
    const now = this.now();
    if (room.members.size === this.roomCapacity && [...room.members].every(client => client.ready)) {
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
    room.settings = this.settings;
    const useCoastline = this.map.name === 'island'
      && room.members.size > 0
      && [...room.members].every(member => member.coastlineCollapse);
    room.combat = new Combat(this.map, TICK_MS, { coastlineCollapse: useCoastline,
      powerUpShare: this.powerUpShare, random: this.powerUpRandom, fuseMs: this.fuseMs, defaultRange: this.startRange });
    room.collapseShape = room.combat.islandDistSq ? 'coastline' : 'rectangle';
    room.fullTiles = this.map.tiles;
    room.pendingTiles = new Map();
    room.mapChanges = new Map();
    room.lastMapChangeTick = -1;
    room.collapseWave = 0;
    room.result = null;
    room.squadEliminations = new Map();
    room.squadRanks = new Map();
    room.squadStandings = [];
    // Tile index -> elapsedMs when that healing tile works again.
    room.healReadyAtMs = new Map();
    const humans = [...room.members].map(client => client.player);
    room.bots = fillBots(humans, room.playerIds, MAX_SEATS, SQUAD_SIZE);
    room.botControllers = new Map(room.bots.map(bot => [bot, new BotController(this.botRandom)]));
    const players = [...humans, ...room.bots];
    const tiles = shuffle([...this.spawnTiles]);
    players.forEach((player, index) => {
      const tile = tiles[index];
      Object.assign(player, { x: tile % this.map.width, y: Math.floor(tile / this.map.width), facing: 'down',
        hp: MAX_HEARTS, invulnerableUntilMs: 0, character: randomCharacter(), maxBombs: START.bombs,
        blastRange: this.startRange, speed: START.speed, kick: START.kick, shield: START.shield, remote: START.remote,
        pierce: START.pierce });
    });
    // Keep participant IDs and wire order independent of human or bot status.
    room.players = shuffle(players);
    room.roster = room.players.map(({ playerId, squadId, displayName, character }) => ({
      playerId, squadId, displayName, character }));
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
    const { tiles, ...withoutTiles } = this.map;
    const map = client.binarySnapshots ? withoutTiles : this.map;
    client.send('match_start', { matchId: room.matchId, tick: room.tick, map, roster: room.roster,
      matchDurationMs: this.matchDurationMs, finalStageAtMs: this.finalStageMs, healCooldownMs: HEAL_COOLDOWN_MS,
      ...(room.collapseShape === 'coastline' && { collapseShape: 'coastline' }),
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
  snapshot(room, recipients = room.members, { forceFull = false, sync = false, tileChanges = [] } = {}) {
    const elapsedMs = room.tick * TICK_MS;
    const wave = this.collapseWaves[room.collapseWave];
    const warning = !room.result && wave && elapsedMs >= wave.atMs - COLLAPSE_WARNING_MS
      ? { currentInset: this.collapseWaves[room.collapseWave - 1]?.inset ?? 0, nextInset: wave.inset }
      : null;
    const players = room.players.map(player => {
      const { playerId, squadId, x, y, facing, hp, invulnerableUntilMs, knockout } = player;
      return { playerId, squadId, x, y, facing, hp, invulnerableUntilMs, ...(knockout ? { knockout } : {}),
        ...(!hasDefaultPowerUps(player, { ...START, range: this.startRange }) && { powerUps: powerUpState(player) }) };
    });
    // Clients that did not ask for power-ups see them as floor.
    const plainPlayers = players.map(({ powerUps, ...player }) => player);
    const plainTile = tile => (POWER_UP_PATTERN.test(tile) ? '.' : tile);
    const plainChanges = tileChanges.map(change => ({ ...change, tile: plainTile(change.tile) }));
    const combat = room.combat.snapshot(room.tick);
    const healCooldowns = this.healCooldowns(room, elapsedMs);
    const now = this.now();
    let playerBytes, combatBytes, legacyPlayers, legacyPlayerBytes, legacyCombatBytes;
    for (const client of recipients) {
      if (!client.connected || (!sync && !room.result && client.binarySnapshots && now - client.lastAckAt >= ACK_TIMEOUT_MS)) continue;
      const shown = client.powerUpSnapshots ? players : plainPlayers;
      const snapshot = {
        matchId: room.matchId,
        tick: room.tick,
        ackSeq: client.ackSeq,
        elapsedMs,
        remainingMs: Math.max(0, this.matchDurationMs - elapsedMs),
        finalStage: elapsedMs >= this.finalStageMs,
        collapseWarning: warning,
        result: room.result,
        ...(room.result && {
          squadRank: room.squadRanks.get(client.player.squadId),
          standings: room.squadStandings,
        }),
        players: shown,
        healCooldowns,
      };
      if (!client.binarySnapshots) {
        client.send('snapshot', { ...snapshot, ...combat, tileChanges: client.powerUpSnapshots ? tileChanges : plainChanges });
        continue;
      }
      const baseTick = Math.max(client.lastAckTick, client.fullMapTick);
      const full = forceFull || baseTick < 0 || room.tick - baseTick > MAP_HISTORY_TICKS;
      let map;
      if (full) {
        room.fullTiles ??= room.combat.tiles.join('');
        let tiles = client.powerUpSnapshots ? room.fullTiles : room.fullTiles.replace(POWER_UP_PATTERN_ALL, '.');
        if (!client.collapseSnapshots) tiles = tiles.replaceAll('~', '#');
        map = { tiles };
        client.fullMapTick = room.tick;
      } else {
        const changes = [];
        if (room.lastMapChangeTick > baseTick) {
          for (const [index, changedAt] of room.mapChanges) {
            if (changedAt > baseTick) {
              let tile = room.combat.tiles[index];
              if (!client.powerUpSnapshots) tile = plainTile(tile);
              changes.push([index, tile === '~' && !client.collapseSnapshots ? '#' : tile]);
            }
          }
        }
        map = { baseTick, changes };
      }
      client.lastSentTick = room.tick;
      if (client.collapseSnapshots) {
        playerBytes ??= encodePlayers(players, room.rosterSlots);
        combatBytes ??= encodeCombat(players, room.rosterSlots, combat);
        client.send('snapshot', encodeSnapshot({ ...snapshot, players }, room.rosterSlots, map, playerBytes, combatBytes,
          client.healSnapshots ? 6 : client.powerUpSnapshots ? 5 : client.standingsSnapshots ? 4 : client.rankedSnapshots ? 3 : 2));
      } else {
        legacyPlayers ??= players.filter(player => player.knockout?.cause !== 'collapse');
        legacyPlayerBytes ??= encodePlayers(legacyPlayers, room.rosterSlots);
        legacyCombatBytes ??= encodeCombat(legacyPlayers, room.rosterSlots, combat);
        client.send('snapshot', encodeSnapshot({ ...snapshot, players: legacyPlayers }, room.rosterSlots, map,
          legacyPlayerBytes, legacyCombatBytes));
      }
    }
  }
  // The special ground at a tile: a key of TERRAIN in maps.js, or '.' (also off the map).
  terrainAt(x, y) {
    const { width, height, terrain } = this.map;
    if (!terrain || x < 0 || y < 0 || x >= width || y >= height) return '.';
    return terrain[y * width + x] ?? '.';
  }
  // How long a step away from a tile takes. Ice and mud rules go here, using terrainAt(x, y).
  // Keep the result a whole number of ticks. Each speed power-up makes steps about a quarter quicker.
  ticksPerStep(_x, _y, speed = 0) {
    return Math.max(1, Math.round(this.moveInterval * 3 / (3 + speed)));
  }
  // Returns true when the player stepped onto a new tile this tick.
  movePlayer(player, movement, move, room) {
    // Idle ticks expire old cooldowns without shortening a future one.
    if (move === 'none') {
      movement.nextMoveTick = Math.max(movement.nextMoveTick, room.tick + 1);
      return false;
    }
    player.facing = move;
    if (room.tick < movement.nextMoveTick) return false;
    movement.nextMoveTick = room.tick + this.ticksPerStep(player.x, player.y, player.speed);
    const [dx, dy] = directions[move];
    const x = player.x + dx, y = player.y + dy;
    // Check the destination so players already on a bomb tile can leave it.
    if (room.combat.isOpenFloor(x, y)) {
      Object.assign(player, { x, y });
      return true;
    }
    if (player.kick) room.combat.kickBomb(x, y, directions[move], room.tick);
    return false;
  }
  // Players heal only on the tick they step onto a ready healing tile, so standing still does nothing.
  // When several arrive together, the lowest playerId gets the heart. Full-health players leave the tile ready.
  heal(room, arrivals, elapsedMs) {
    arrivals.sort((a, b) => a.playerId - b.playerId);
    for (const player of arrivals) {
      if (player.hp === 0 || player.hp >= MAX_HEARTS || this.terrainAt(player.x, player.y) !== 'h') continue;
      const index = player.y * this.map.width + player.x;
      if (room.combat.tiles[index] === '~' || (room.healReadyAtMs.get(index) ?? 0) > elapsedMs) continue;
      player.hp++;
      room.healReadyAtMs.set(index, elapsedMs + HEAL_COOLDOWN_MS);
    }
  }
  // Healing tiles that are resting, in tile order. Ready tiles and tiles lost to the collapse are left out.
  healCooldowns(room, elapsedMs) {
    const cooldowns = [];
    for (const [index, readyAtMs] of room.healReadyAtMs) {
      if (readyAtMs <= elapsedMs || room.combat.tiles[index] === '~') {
        room.healReadyAtMs.delete(index);
        continue;
      }
      cooldowns.push({ x: index % this.map.width, y: Math.floor(index / this.map.width), remainingMs: readyAtMs - elapsedMs });
    }
    return cooldowns.sort((a, b) => a.y - b.y || a.x - b.x);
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
      if (room.phase === 'finished') continue;
      room.tick++;
      const tileChanges = new Map();
      for (const [index, tile] of room.pendingTiles) {
        if (room.combat.tiles[index] === tile) continue;
        room.combat.tiles[index] = tile;
        tileChanges.set(index, { x: index % this.map.width, y: Math.floor(index / this.map.width), tile });
      }
      room.pendingTiles.clear();
      const bombPlacements = [];
      const detonations = [];
      const arrivals = [];
      for (const client of room.members) {
        const pending = client.pending;
        if (pending) {
          client.move = pending.move;
          client.ackSeq = pending.lastSeq;
          client.pending = null;
        }
        if (!client.connected || client.player.hp === 0) continue;
        if (now - client.lastInput >= 2000) client.move = 'none';
        if (this.movePlayer(client.player, client, client.move, room)) arrivals.push(client.player);
        if (pending?.placeBomb) bombPlacements.push(client.player);
        // The remote is checked after pick-ups below, so a player who steps onto it can use it the same tick.
        if (pending?.detonate) detonations.push(client.player);
      }
      const elapsedMs = room.tick * TICK_MS;
      const nextWave = this.collapseWaves[room.collapseWave];
      const warnedWave = nextWave && elapsedMs >= nextWave.atMs - COLLAPSE_WARNING_MS ? nextWave : null;
      const dangerAt = forecastDanger(room.combat, warnedWave);
      for (const [bot, controller] of room.botControllers) {
        if (bot.hp === 0 || room.tick < controller.nextMoveTick) continue;
        const move = controller.chooseMove(bot, room, dangerAt, this.moveInterval);
        if (this.movePlayer(bot, controller, move, room)) arrivals.push(bot);
        if (controller.wantsBomb(bot, room, dangerAt, this.moveInterval)) bombPlacements.push(bot);
      }
      room.combat.slideBombs(room.tick, room.players);
      for (const player of room.players) {
        if (player.hp === 0) continue;
        const change = room.combat.collect(player, MAX_HEARTS);
        if (change) tileChanges.set(change.y * this.map.width + change.x, change);
      }
      bombPlacements.sort((a, b) => a.playerId - b.playerId);
      for (const player of bombPlacements) room.combat.placeBomb(player, room.tick);
      for (const player of detonations) if (player.remote) room.combat.detonateOwn(player, room.tick);
      const healthBefore = squadHealth(room.players);
      while (this.collapseWaves[room.collapseWave]?.atMs <= elapsedMs) {
        const wave = this.collapseWaves[room.collapseWave++];
        for (const change of room.combat.collapse(wave.inset, room.tick, room.players)) {
          tileChanges.set(change.y * this.map.width + change.x, change);
        }
      }
      // After the collapse, so a tile that just sank no longer heals; before blasts, so a heart can absorb one.
      this.heal(room, arrivals, elapsedMs);
      for (const change of room.combat.advance(room.tick, room.players)) {
        tileChanges.set(change.y * this.map.width + change.x, change);
      }
      for (const index of tileChanges.keys()) room.mapChanges.set(index, room.tick);
      if (tileChanges.size) {
        room.fullTiles = null;
        room.lastMapChangeTick = room.tick;
      }
      for (const [index, changedAt] of room.mapChanges) {
        if (room.tick - changedAt >= MAP_HISTORY_TICKS) room.mapChanges.delete(index);
      }
      const health = squadHealth(room.players);
      let survivingSquads = 0;
      for (const [squadId, hp] of health) {
        if (hp > 0) {
          survivingSquads++;
        } else if (!room.squadEliminations.has(squadId)) {
          room.squadEliminations.set(squadId, { tick: room.tick, hp: healthBefore.get(squadId) });
        }
      }
      if (survivingSquads <= 1 || elapsedMs >= this.matchDurationMs) {
        finishMatch(room, health, survivingSquads === 1 ? 'last_squad'
          : survivingSquads === 0 ? 'all_eliminated' : 'time_limit');
      }
      this.snapshot(room, room.members, { tileChanges: [...tileChanges.values()] });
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
      room.squads.get(client.player.squadId).delete(client);
      room.countdownEndsAt = null;
      room.lobbyDirty = true;
      // Readiness and broadcasts are reconsidered on the next tick. Removal
      // itself is synchronous, even when disconnect happens during a send.
    }
    if (client.resumeToken) client.resumeUntil = this.now() + RESUME_WINDOW_MS;
    if (![...room.members].some(c => c.connected || c.resumeToken)) this.rooms.delete(room.inviteCode);
  }
}
