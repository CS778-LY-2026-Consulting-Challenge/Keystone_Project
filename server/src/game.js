import { randomInt, randomUUID } from 'node:crypto';
import { BOT_DIFFICULTIES, BotController, forecastDanger } from './bots.js';
import { blocksTeammate } from './ghost-bots.js';
import { Combat, FUSE_MS, INVULNERABILITY_MS, MAX_HEARTS } from './combat.js';
import ghostDefaults from './ghost-config.json' with { type: 'json' };
import {
  CURSE_DURATION_MS, CURSE_SLOW_EXTRA_TICKS, CURSE_TRANSFER_COOLDOWN_MS,
  DEFAULT_ENABLED_POWER_UPS, LEGACY_POWER_UP_TILES, POWER_UP_KINDS, POWER_UP_SHARE, POWER_UP_TILES, START,
  activeCurse, droppedPowerUps, hasDefaultPowerUps, isSkull, powerUpState, reverseMove,
} from './power-ups.js';
import { directions } from './protocol.js';
import { squadSpawns, withZones, zoneSchedule, zoneTiles } from './zones.js';
import { fillBots, randomCharacter, shuffle, uniqueDisplayName, unusedId } from './roster.js';
import {
  AOI_ENTITIES, AOI_PLAYERS, AOI_SMALL_MAP_CELLS, AOI_VERSION, encodeAoiSnapshot, encodeAoiTick, encodeCombat,
  encodeMatchSections, encodePlayers, encodeSnapshot,
} from './snapshot-codec.js';
import { activitySummary, countUse, positions, startActivity, trackActivity } from './playtest.js';
import { DEFAULT_MOVEMENT, normalizeMovement, setPlayerTile, stepPlayer, syncTile, unitsPerTick } from './free-movement.js';
import { colliderTiles, overlaps, UNITS_PER_TILE } from './geometry.js';
import { InputQueue } from './input-queue.js';
import {
  armedDanger, botWantsSkill, canPlaceBomb, createSkillHooks, DEFAULT_SKILL_SETTINGS, isFrozen, normalizeSkillSettings, resetSkill, skillSnapshot,
  syncRiders, updateSkills,
} from './skills.js';

export const TICK_RATE = 20;
export const RECENT_RESULT_LIMIT = 10;
const TICK_MS = 1000 / TICK_RATE;
export const MAX_SEATS = 99;
export const MAX_BOTS = MAX_SEATS - 1;
export const SQUAD_SIZE = 3;
// Human seats in one room. The room has ROOM_CAPACITY / SQUAD_SIZE squads (rounded up). Joiners fill them
// in order, players can switch to a squad with a free seat, and bots fill the rest of the 99 seats.
export const ROOM_CAPACITY = MAX_SEATS;
export const PLAYTEST_ROOM = 'playtest';
// Sending the entire roster to every player can exceed 1 MiB per update in a full room.
const LOBBY_UPDATE_MS = 250;
const COUNTDOWN_MS = 10_000;
const PLAY_AGAIN_COUNTDOWN_MS = 5_000;
export const MATCHMAKING_WAIT_MS = 15_000;
export const MATCHMAKING_LOBBY_COUNTDOWN_MS = 5_000;
// The match holds tick 0 this long after match_start when every human in the room advertises startCountdown=1.
// About the first second passes under the client's screen transition, so players see 3, 2, 1 and then GO.
export const START_COUNTDOWN_MS = 4_000;
const ACK_TIMEOUT_MS = 1000;
const SYNC_COOLDOWN_MS = 250;
const MAP_HISTORY_TICKS = 100;
// Adaptive snapshot throttling (#445): step down from 20 Hz -> 10 Hz -> 5 Hz when a client falls behind.
export const SNAPSHOT_STRIDES = Object.freeze([1, 2, 4]);
export const BACKPRESSURE_HIGH_BYTES = 32 * 1024;
export const BACKPRESSURE_LOW_BYTES = 8 * 1024;
export const RATE_DOWN_WINDOW_MS = 1000;
export const RATE_DOWN_COOLDOWN_MS = 1000;
export const RATE_UP_STABLE_MS = 3000;
export const ACK_LAG_MIN_TICKS = 8;
export const ACK_LAG_GROWTH_TICKS = 4;
export const ACK_LAG_SEVERE_TICKS = 20;
// Version 9 (#366) sends squadmates outside the area around the focal point on every fifth tick (4 Hz), for the
// minimap and the squad markers.
const AOI_SQUAD_INTERVAL_TICKS = 5;
const AOI_PLAYER_RADIUS_X = Math.max(24, AOI_PLAYERS.x);
const AOI_PLAYER_RADIUS_Y = Math.max(16, AOI_PLAYERS.y);
const AOI_ENTITY_RADIUS_X = Math.max(28, AOI_ENTITIES.x);
const AOI_ENTITY_RADIUS_Y = Math.max(20, AOI_ENTITIES.y);
const numericOrder = (a, b) => a - b;
const DISCONNECT_GRACE_MS = 10_000;
const RESUME_WINDOW_MS = 30_000;
const MATCH_REPLACED_CLOSE_CODE = 4000;
const INVITE_BASE_URL = 'https://cs778.gaoharry.com/dev/';
const MAP_WIDTH = 100;
const MAP_HEIGHT = 100;
const ARENA_BLOCK_SIZE = 10;
export const COLLAPSE_WARNING_MS = 5_000;
const COLLAPSE_START_MS = 45_000;
const COLLAPSE_INTERVAL_MS = 13_000;
const MATCH_DURATION_MS = 180_000;
const GHOST_FREE_FINAL_MS = 60_000;
const BOT_GHOST_EVERY_N = 4;
const FINAL_STAGE_MAX_BOT_GHOSTS = 5;
export const COLLAPSE_WAVE_COUNT = 9;
const COLLAPSE_STEP = ARENA_BLOCK_SIZE / 2;
// A healing tile ('h' in map.terrain) gives one heart, then rests this long.
export const HEAL_COOLDOWN_MS = 20_000;
export const MIN_GHOST_BOMB_COOLDOWN_MS = 5_000;
const LEGACY_GHOST_BOMB_COOLDOWN_MS = 10_000;
const GHOST_MOVEMENT_FACTOR = 0.8;
// Stepping away from an ice tile ('i' in map.terrain) takes two-thirds as many ticks (rounded, minimum 1).
const ICE_STEP_FACTOR = 2 / 3;
// Stepping away from mud ('m') or quicksand ('q') increases the step interval (rounded, at least +1 / +2 ticks).
const MUD_STEP_FACTOR = 4 / 3;
const QUICKSAND_STEP_FACTOR = 3 / 2;
// Living players on intact cover ('g' in map.terrain) are hidden from opposing squads beyond this Manhattan distance.
export const COVER_REVEAL_DISTANCE = 2;
// Volcanic vents ('v' in map.terrain) cycle deterministically on elapsedMs: calm -> warning -> erupting (#290).
export const VENT_CALM_MS = 8_000;
export const VENT_WARNING_MS = 2_000;
export const VENT_ERUPT_MS = 2_000;
export const VENT_CYCLE_MS = VENT_CALM_MS + VENT_WARNING_MS + VENT_ERUPT_MS;

function cameraCenter(position, size, halfView) {
  if (size <= 2 * halfView) return Math.floor(size / 2);
  return Math.max(halfView, Math.min(position, size - halfView - 1));
}

export function ventPhaseAt(elapsedMs) {
  if (elapsedMs < 0) return 'calm';
  const offset = elapsedMs % VENT_CYCLE_MS;
  if (offset < VENT_CALM_MS) return 'calm';
  if (offset < VENT_CALM_MS + VENT_WARNING_MS) return 'warning';
  return 'erupting';
}
// Map coordinates grow to the right and down. Use a fixed order for adjacent landings.
const GHOST_LANDING_OFFSETS = [directions.up, directions.left, directions.right, directions.down];
// Free movement (#361): curse transfer reaches one tile centre to centre, dx² + dy² <= 240².
const CURSE_TRANSFER_REACH_SQ = UNITS_PER_TILE * UNITS_PER_TILE;
const RESTING_BOMB = Object.freeze({ sliding: false });
const SLIDING_BOMB = Object.freeze({ sliding: true });

// Binary snapshots send free movement positions as u16 units, so a map can be at most 273 tiles wide and high
// (272 * 240 = 65,280). Larger maps play on the grid only.
export const MAX_FREE_MOVEMENT_TILES = 273;
function fitsFreeMovement({ width, height }) {
  return width <= MAX_FREE_MOVEMENT_TILES && height <= MAX_FREE_MOVEMENT_TILES;
}

// null for grid movement, or the free movement settings sent in match_start.movement.
function movementSetting(movement) {
  if (movement === undefined || movement === null || movement?.mode === 'grid') return null;
  return normalizeMovement(movement);
}

const MOVEMENT_KEYS = new Set(Object.keys(DEFAULT_MOVEMENT));

function validMovementConfig(movement) {
  if (movement === null) return true;
  if (!movement || typeof movement !== 'object' || Array.isArray(movement)) return false;
  if (!Object.hasOwn(movement, 'mode')) return false;
  const keys = Object.keys(movement);
  if (movement.mode === 'grid') return keys.length === 1;
  return movement.mode === 'free' && keys.every(key => MOVEMENT_KEYS.has(key));
}

// The read-only view of the map that stepPlayer needs, built once per match. It reads the live tiles and bombs,
// so it allocates nothing per tick.
function movementWorld(combat) {
  const { width, height } = combat;
  return {
    width, height,
    blockerAt(x, y) {
      if (x < 0 || y < 0 || x >= width || y >= height) return 'edge';
      const tile = combat.tiles[y * width + x];
      if (tile === '#' || tile === '+') return 'wall';
      return tile === '~' ? 'hole' : null;
    },
    bombAt(x, y) {
      if (x < 0 || y < 0 || x >= width || y >= height) return null;
      const bomb = combat.bombs.get(y * width + x);
      if (!bomb) return null;
      return bomb.slide ? SLIDING_BOMB : RESTING_BOMB;
    },
  };
}

// How far a bot may go this tick along dir before it reaches the next tile centre.
function distanceToCentre(player, dir) {
  const [dx, dy] = directions[dir];
  const offset = (dx ? player.px : player.py) % UNITS_PER_TILE;
  if (offset === 0) return UNITS_PER_TILE;
  return dx + dy > 0 ? UNITS_PER_TILE - offset : offset;
}

function onTileCentre(player) {
  return player.px % UNITS_PER_TILE === 0 && player.py % UNITS_PER_TILE === 0;
}

// The direction back to the centre of the player's own tile, or 'none' when already there.
function towardsCentre(player) {
  const dx = player.x * UNITS_PER_TILE - player.px, dy = player.y * UNITS_PER_TILE - player.py;
  if (dx) return dx > 0 ? 'right' : 'left';
  if (dy) return dy > 0 ? 'down' : 'up';
  return 'none';
}

function validGhostConfig(config) {
  if (!config || typeof config !== 'object' || Array.isArray(config)) return false;
  const entries = Object.entries(config);
  return entries.length > 0 && entries.every(([key, value]) => {
    if (key === 'ghostsEnabled') return typeof value === 'boolean';
    if (key === 'ghostBombCooldownMs') return Number.isSafeInteger(value) && value >= MIN_GHOST_BOMB_COOLDOWN_MS;
    return false;
  });
}

// True for { beginner, regular, advanced } with whole, non-negative values that add up to total.
export function validBotMix(mix, total) {
  if (!mix || typeof mix !== 'object' || Array.isArray(mix)) return false;
  const keys = Object.keys(mix);
  return keys.length === BOT_DIFFICULTIES.length && BOT_DIFFICULTIES.every(tier => keys.includes(tier)
    && Number.isSafeInteger(mix[tier]) && mix[tier] >= 0) && BOT_DIFFICULTIES.reduce((sum, tier) => sum + mix[tier], 0) === total;
}

function validCollapseTiming(collapseStartMs, collapseIntervalMs, matchDurationMs) {
  if (!Number.isSafeInteger(collapseStartMs) || collapseStartMs < COLLAPSE_WARNING_MS) return false;
  if (!Number.isSafeInteger(collapseIntervalMs) || collapseIntervalMs < COLLAPSE_WARNING_MS) return false;
  const lastWaveAtMs = collapseStartMs + (COLLAPSE_WAVE_COUNT - 1) * collapseIntervalMs;
  return lastWaveAtMs <= matchDurationMs;
}

function buildCollapseWaves(map, collapseStartMs, collapseIntervalMs) {
  return Array.from({ length: COLLAPSE_WAVE_COUNT }, (_, index) => ({
    atMs: collapseStartMs + index * collapseIntervalMs,
    inset: Math.floor((index + 1) * COLLAPSE_STEP * Math.min(map.width, map.height) / MAP_WIDTH)
  })).filter((wave, index, waves) => wave.inset > (waves[index - 1]?.inset ?? 0));
}

function finalStageAt(collapseWaves, matchDurationMs) {
  return (collapseWaves.at(-1)?.atMs ?? matchDurationMs) - COLLAPSE_WARNING_MS;
}

function validEnabledPowerUps(config) {
  if (!config || typeof config !== 'object' || Array.isArray(config)) return false;
  const entries = Object.entries(config);
  return entries.length > 0 && entries.every(([kind, enabled]) =>
    POWER_UP_KINDS.includes(kind) && typeof enabled === 'boolean'
  );
}

// The next match settings the admin API may change (#111, #159, #160, #285, #361). botMix is null for the
// usual split between bot tiers (#269), or the percentage of bots in each tier, adding up to 100.
function validMatchConfig(config, currentSettings) {
  if (!config || typeof config !== 'object' || Array.isArray(config)) return false;
  const { botMix, botFillEnabled, maxBots, collapseStartMs, collapseIntervalMs, enabledPowerUps, movement, skills,
    ...ghostConfig } = config;
  const hasSkills = Object.hasOwn(config, 'skills');
  const hasBotMix = Object.hasOwn(config, 'botMix');
  const hasBotFill = Object.hasOwn(config, 'botFillEnabled');
  const hasMaxBots = Object.hasOwn(config, 'maxBots');
  const hasCollapseStart = Object.hasOwn(config, 'collapseStartMs');
  const hasCollapseInterval = Object.hasOwn(config, 'collapseIntervalMs');
  const hasEnabledPowerUps = Object.hasOwn(config, 'enabledPowerUps');
  const hasMovement = Object.hasOwn(config, 'movement');
  const hasGhost = Object.keys(ghostConfig).length > 0;
  if (!hasBotMix && !hasBotFill && !hasMaxBots && !hasCollapseStart && !hasCollapseInterval && !hasEnabledPowerUps && !hasMovement &&
      !hasGhost && !hasSkills) {
    return false;
  }
  if (hasMovement) {
    // null or { mode: 'grid' } for grid movement, or free movement settings (#361).
    if (!validMovementConfig(movement)) return false;
    let free;
    try { free = movementSetting(movement); } catch { return false; }
    if (free && !fitsFreeMovement(currentSettings.map)) return false;
  }
  if (hasSkills) {
    try { normalizeSkillSettings(skills, currentSettings.skills ?? DEFAULT_SKILL_SETTINGS); } catch { return false; }
  }
  if (hasBotMix && botMix !== null && !validBotMix(botMix, 100)) return false;
  if (hasBotFill && typeof botFillEnabled !== 'boolean') return false;
  if (hasMaxBots && (!Number.isSafeInteger(maxBots) || maxBots < 0 || maxBots > MAX_BOTS)) return false;
  if (hasEnabledPowerUps && !validEnabledPowerUps(enabledPowerUps)) return false;
  if (hasGhost && !validGhostConfig(ghostConfig)) return false;
  if (hasCollapseStart || hasCollapseInterval) {
    const nextStart = hasCollapseStart ? collapseStartMs : currentSettings.collapseStartMs;
    const nextInterval = hasCollapseInterval ? collapseIntervalMs : currentSettings.collapseIntervalMs;
    if (!validCollapseTiming(nextStart, nextInterval, currentSettings.matchDurationMs)) return false;
  }
  return true;
}

function squadHealth(players) {
  const totals = new Map();
  for (const { squadId, hp } of players) {
    totals.set(squadId, (totals.get(squadId) ?? 0) + hp);
  }
  return totals;
}

// Human seats record attacks in both directions for the final personal report.
function recordCombatRow(rows, playerId, damage, killed) {
  if (!rows) return;
  const row = rows.get(playerId) ?? { damage: 0, killed: false };
  row.damage += damage;
  row.killed ||= killed;
  rows.set(playerId, row);
}

function finishMatch(room, health, reason) {
  const standings = Array.from(health, ([squadId, hp]) => {
    const elimination = room.squadEliminations.get(squadId);
    return {
      squadId,
      tick: elimination?.tick ?? Infinity,
      // At the deadline every surviving squad shares the same rank.
      // Hearts before elimination still break ties among eliminated squads.
      rankHearts: elimination?.hp ?? (reason === 'time_limit' ? 0 : hp)
    };
  });
  standings.sort((a, b) => (a.tick === b.tick ? b.rankHearts - a.rankHearts : b.tick - a.tick));
  let rank = 0;
  for (const [index, squad] of standings.entries()) {
    const previous = standings[index - 1];
    if (!previous || previous.tick !== squad.tick || previous.rankHearts !== squad.rankHearts) rank = index + 1;
    room.squadRanks.set(squad.squadId, rank);
  }
  room.squadStandings = standings.map(({ squadId }) => ({ squadId, rank: room.squadRanks.get(squadId) }));
  const [first, second] = standings;
  const winnerSquadId = (standings.length === 1 && reason === 'all_eliminated')
    || room.squadRanks.get(second?.squadId) === 1 ? null : first.squadId;
  room.result = { winnerSquadId, reason };
  room.phase = 'finished';
}

function isPassage(offset) {
  return offset === 4 || offset === 5;
}

function arenaCells(cell) {
  return Array.from({ length: MAP_WIDTH * MAP_HEIGHT }, (_, i) => cell(i % MAP_WIDTH, Math.floor(i / MAP_WIDTH))).join('');
}

export const MAP = withZones({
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
const LEGACY_POWER_UP_PATTERN_ALL = new RegExp(`[${LEGACY_POWER_UP_TILES}]`, 'g');

// 5 to 10 advanced bots (capped to count), and the rest split at random between beginner and regular (#269).
function mixedBotDifficulties(count, random) {
  if (count <= 0) return [];
  const advancedCount = Math.min(count, 5 + Math.floor(random() * 6));
  const remainingCount = count - advancedCount;
  const beginnerCount = Math.floor(random() * (remainingCount + 1));
  return shuffle([
    ...Array(advancedCount).fill('advanced'),
    ...Array(beginnerCount).fill('beginner'),
    ...Array(remainingCount - beginnerCount).fill('regular'),
  ]);
}

// Splits count bots by the percentages in mix. Rounding gives the leftover bots to the tiers
// with the largest remainders, so the counts always add up to count.
export function botDifficultiesFromMix(count, mix) {
  const shares = BOT_DIFFICULTIES.map(tier => ({ tier, exact: count * mix[tier] / 100 }));
  for (const share of shares) share.count = Math.floor(share.exact);
  let left = count - shares.reduce((sum, share) => sum + share.count, 0);
  for (const share of [...shares].sort((a, b) => (b.exact - b.count) - (a.exact - a.count))) {
    if (left === 0) break;
    share.count++;
    left--;
  }
  return shuffle(shares.flatMap(({ tier, count: tierCount }) => Array(tierCount).fill(tier)));
}

// Set iteration follows admission order, including after a lobby departure.
// The character a player picked on the start screen, kept on their lobby seat until each match starts (#236).
function chosen(character) {
  return character ? { chosenCharacter: character } : {};
}

function lobbyHost(room) {
  if (room.playtest) return null;
  return room.members.values().next().value ?? null;
}

export function playerCounts(room) {
  return { humans: room.players.length - room.bots.length, bots: room.bots.length,
    connected: [...room.members].filter(client => client.connected).length,
    alive: room.players.filter(player => player.hp > 0).length,
    ghosts: room.players.filter(player => player.ghostMode === 'ghost').length };
}

function setPlayerGhostMode(room, player, mode) {
  player.ghostMode = mode;
  player.ghostChangedAtRevision = ++room.ghostRevision;
}

// Mode changes consume queued input without carrying held movement into the new mode.
function setGhostMode(client, mode) {
  const activity = client.room.activity?.get(client.player);
  if (activity) activity.idleMs = 0;
  setPlayerGhostMode(client.room, client.player, mode);
  client.pendingGhostReturnTargetId = undefined;
  if (client.pending) client.ackSeq = client.pending.lastSeq;
  client.pending = null;
  // Free movement queues inputs instead (#361): acknowledge them all without using them.
  const queued = client.inputQueue.fold(Infinity);
  if (queued) client.ackSeq = queued.lastSeq;
  client.move = 'none';
  client.move2 = 'none';
}

function endGhostPlay(room) {
  for (const bot of room.bots) {
    if (bot.ghostMode === 'ghost') setPlayerGhostMode(room, bot, 'spectating');
  }
  for (const client of room.members) {
    if (client.player.ghostMode === 'ghost' || client.player.ghostMode === 'choosing') {
      setGhostMode(client, 'spectating');
    }
  }
}

function ghostBombReady(player, room) {
  return player.lastGhostBombAtMs === undefined ||
    room.tick * TICK_MS - player.lastGhostBombAtMs >= room.settings.ghostBombCooldownMs;
}

function ghostPlayOpen(room) {
  return room.phase === 'playing' && room.settings.ghostsEnabled &&
    room.tick * TICK_MS < room.settings.ghostPlayEndsAtMs;
}

// A connection can resume with a different build, but the room's deadline is already frozen.
function hasMatchGhostControls(client) {
  const { ghostsEnabled, ghostPlayEndsAtMs, finalStageAtMs } = client.room.settings;
  return client.ghostControls &&
    (!ghostsEnabled || client.ghostDeadline || ghostPlayEndsAtMs === finalStageAtMs);
}

// A collapse can take the floor away before a player chooses, or under an active ghost.
function ensureGhostFloor(player, combat) {
  const { width, tiles } = combat;
  // A bomb can share a ghost's current floor tile, but blocks a new landing.
  if (combat.isFloor(player.y * width + player.x)) return true;
  let nearest = -1;
  let distance = Infinity;
  for (let index = 0; index < tiles.length; index++) {
    if (!combat.isFloor(index) || combat.bombs.has(index) || !combat.zoneReachable(player, index)) continue;
    const steps = Math.abs(index % width - player.x) + Math.abs(Math.floor(index / width) - player.y);
    if (steps < distance) { // Keep the first tile in map order when distances tie.
      nearest = index;
      distance = steps;
    }
  }
  if (nearest === -1) return false;
  const { x, y } = combat.coordinates(nearest);
  setPlayerTile(player, x, y);
  return true;
}

// A new ghost lands on the centre of its tile, or of the nearest open floor when that tile has gone (#361).
function landGhost(player, combat) {
  if (!ensureGhostFloor(player, combat)) return false;
  setPlayerTile(player, player.x, player.y);
  return true;
}

function findGhostLandingBeside(room, ghost, targetId) {
  const target = room.players.find(player => player.playerId === targetId && player.hp > 0);
  if (!target || !room.combat.zoneReachable(ghost, target.y * room.combat.width + target.x)) return null;
  for (const [dx, dy] of GHOST_LANDING_OFFSETS) {
    const x = target.x + dx, y = target.y + dy;
    if (room.combat.isOpenFloor(x, y)) return { x, y };
  }
  return null;
}

// Resolve bot knockouts after combat so a collapsed tile cannot become a ghost spawn.
// Only 1 in 4 knocked-out bots becomes a ghost; once final stage starts, no new bot ghosts
// spawn and at most 5 randomly chosen active bot ghosts remain.
function updateBotGhosts(room, botRandom = Math.random) {
  if (!ghostPlayOpen(room)) return;
  const inFinalStage = room.tick * TICK_MS >= room.settings.finalStageAtMs;
  const activeBotGhosts = [];
  for (const [bot, controller] of room.botControllers) {
    if (bot.hp > 0 || bot.ghostMode === 'spectating') continue;
    if (bot.ghostMode === 'ghost') {
      if (!ensureGhostFloor(bot, room.combat)) {
        setPlayerGhostMode(room, bot, 'spectating');
      } else {
        activeBotGhosts.push(bot);
      }
      continue;
    }
    if (inFinalStage) {
      setPlayerGhostMode(room, bot, 'spectating');
      continue;
    }
    room.botKnockoutCount = (room.botKnockoutCount ?? 0) + 1;
    if (room.botKnockoutCount % BOT_GHOST_EVERY_N !== 0 || !landGhost(bot, room.combat)) {
      setPlayerGhostMode(room, bot, 'spectating');
      continue;
    }
    bot.wasGhost = true;
    setPlayerGhostMode(room, bot, 'ghost');
    controller.startGhost(room.tick);
    activeBotGhosts.push(bot);
  }
  if (inFinalStage && activeBotGhosts.length > FINAL_STAGE_MAX_BOT_GHOSTS) {
    for (let i = activeBotGhosts.length - 1; i > 0; i--) {
      const j = Math.min(i, Math.floor(botRandom() * (i + 1)));
      [activeBotGhosts[i], activeBotGhosts[j]] = [activeBotGhosts[j], activeBotGhosts[i]];
    }
    for (const bot of activeBotGhosts.slice(FINAL_STAGE_MAX_BOT_GHOSTS)) {
      setPlayerGhostMode(room, bot, 'spectating');
    }
  }
}

function becomeGhost(client, landing = null) {
  const { room, player } = client;
  if (landing) setPlayerTile(player, landing.x, landing.y);
  if (!landGhost(player, room.combat)) return setGhostMode(client, 'spectating');
  player.wasGhost = true;
  setGhostMode(client, 'ghost');
  client.nextMoveTick = Math.max(client.nextMoveTick, room.tick + 1);
}

function holdsSeat(client) {
  return client.connected || client.resumeToken || client.disconnectKnockoutAt !== null;
}

function resetSnapshotRate(client) {
  client.snapshotRateIndex = 0;
  client.lastAckLagTicks = 0;
  client.lagGrowingSince = null;
  client.lagBaselineTicks = 0;
  client.rateChangedAt = -RATE_DOWN_COOLDOWN_MS;
  client.rateHealthySince = null;
  client.rateHealthyBaselineTicks = null;
  client.pendingBombHits = null;
  client.pendingSkillHits = null;
  client.pendingTileChanges = null;
}

function resetSnapshotPeaks(client) {
  client.serverMaxSendGapMs = 0;
  client.serverMaxBufferedBytes = 0;
  client.serverMaxAckLagTicks = null;
}

export class Game {
  constructor({ movementSpeed = 5, countdownMs = COUNTDOWN_MS,
    playAgainCountdownMs = Math.min(countdownMs, PLAY_AGAIN_COUNTDOWN_MS), startCountdownMs = START_COUNTDOWN_MS,
    matchmakingWaitMs = MATCHMAKING_WAIT_MS, matchmakingLobbyCountdownMs = MATCHMAKING_LOBBY_COUNTDOWN_MS,
    inviteBaseUrl = INVITE_BASE_URL, roomCapacity = ROOM_CAPACITY,
    collapseStartMs = COLLAPSE_START_MS, collapseIntervalMs = COLLAPSE_INTERVAL_MS,
    matchDurationMs = MATCH_DURATION_MS, map = MAP, zonesEnabled, zoneWarningMs, outerZoneOpenMs, centerZoneOpenMs,
    now = () => performance.now(), botRandom = Math.random,
    powerUpShare = POWER_UP_SHARE, powerUpRandom = Math.random, curseRandom = powerUpRandom,
    curseDurationMs = CURSE_DURATION_MS, curseTransferCooldownMs = CURSE_TRANSFER_COOLDOWN_MS,
    fuseMs = FUSE_MS, startRange = START.range, movement, onEvent } = {}) {
    if (![1, 2, 4, 5, 10, 20].includes(movementSpeed)) throw new Error('Movement speed must be one of 1, 2, 4, 5, 10, 20');
    if (!Number.isSafeInteger(countdownMs) || countdownMs <= 0) throw new Error('Countdown must be a positive number of milliseconds');
    if (!Number.isSafeInteger(playAgainCountdownMs) || playAgainCountdownMs <= 0) {
      throw new Error('Play-again countdown must be a positive number of milliseconds');
    }
    if (!Number.isSafeInteger(startCountdownMs) || startCountdownMs < 0) {
      throw new Error('Start countdown must be zero or a positive number of milliseconds');
    }
    if (!Number.isSafeInteger(matchmakingWaitMs) || matchmakingWaitMs <= 0) {
      throw new Error('Matchmaking wait must be a positive number of milliseconds');
    }
    if (!Number.isSafeInteger(matchmakingLobbyCountdownMs) || matchmakingLobbyCountdownMs <= 0) {
      throw new Error('Matchmaking lobby countdown must be a positive number of milliseconds');
    }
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
    if (!Number.isSafeInteger(curseDurationMs) || curseDurationMs < TICK_MS || curseDurationMs > 60_000) {
      throw new Error('Curse duration must be from 50 to 60000 ms');
    }
    if (!Number.isSafeInteger(curseTransferCooldownMs) || curseTransferCooldownMs < 0 || curseTransferCooldownMs > 60_000) {
      throw new Error('Curse transfer cooldown must be from 0 to 60000 ms');
    }
    this.powerUpShare = powerUpShare;
    this.powerUpRandom = powerUpRandom;
    this.curseRandom = curseRandom;
    this.curseDurationMs = curseDurationMs;
    this.curseTransferCooldownMs = curseTransferCooldownMs;
    this.fuseMs = fuseMs;
    this.startRange = startRange;
    // Free movement (#361) is per match: absent means grid movement. normalizeMovement throws a RangeError on bad values.
    const movementSettings = movementSetting(movement);
    // Reused for every stepPlayer call. stepPlayer never keeps them, so one of each is enough.
    this.stepView = { px: 0, py: 0, facing: 'down', alive: false, bombPass: false, kick: false, ghost: false, reverseCurse: false };
    this.stepOptions = { budget: 0, nudgeReach: 0, move2Fallback: true };
    const invitePage = new URL(inviteBaseUrl);
    if (!['http:', 'https:'].includes(invitePage.protocol) || invitePage.username || invitePage.password) {
      throw new Error('Invite base URL must be an HTTP(S) URL without credentials');
    }
    this.invitePage = invitePage.href;
    this.countdownMs = countdownMs;
    this.playAgainCountdownMs = playAgainCountdownMs;
    this.startCountdownMs = startCountdownMs;
    this.matchmakingWaitMs = matchmakingWaitMs;
    this.matchmakingLobbyCountdownMs = matchmakingLobbyCountdownMs;
    this.roomCapacity = roomCapacity;
    this.moveInterval = TICK_RATE / movementSpeed;
    this.now = now;
    this.onEvent = onEvent;
    this.botRandom = botRandom;
    if (typeof map?.tiles !== 'string' || ![map.width, map.height].every(size => Number.isInteger(size) && size > 0 && size <= 65536) ||
        /[^.#+]/.test(map.tiles) || map.tiles.length !== map.width * map.height) {
      throw new Error('Invalid match map');
    }
    if (map.terrain !== undefined && (typeof map.terrain !== 'string' || map.terrain.length !== map.tiles.length)) {
      throw new Error('Invalid match map');
    }
    this.zoneLayout = map.zones;
    this.zoneSchedule = zoneSchedule(map.zones, { zonesEnabled, zoneWarningMs, outerZoneOpenMs, centerZoneOpenMs });
    const initialTiles = zoneTiles(map, this.zoneSchedule.length > 0);
    // name and terrain are optional. Clients use name to pick the art.
    this.map = { width: map.width, height: map.height, tiles: initialTiles,
      ...(map.name && { name: map.name }), ...(map.terrain && { terrain: map.terrain }) };
    if (movementSettings && !fitsFreeMovement(map)) {
      throw new RangeError(`Free movement needs a map at most ${MAX_FREE_MOVEMENT_TILES} tiles wide and high`);
    }
    this.collapseWaves = buildCollapseWaves(map, collapseStartMs, collapseIntervalMs);
    this.finalStageMs = finalStageAt(this.collapseWaves, matchDurationMs);
    if (!validGhostConfig(ghostDefaults) || Object.keys(ghostDefaults).length !== 2) {
      throw new Error('Invalid ghost defaults');
    }
    // Freeze each version so matches keep the settings they started with.
    this.settings = Object.freeze({
      map: Object.freeze({ name: this.map.name ?? null, width: map.width, height: map.height }),
      movementSpeed, countdownMs, matchDurationMs, collapseStartMs, collapseIntervalMs, finalStageAtMs: this.finalStageMs,
      ghostPlayEndsAtMs: Math.max(0, matchDurationMs - GHOST_FREE_FINAL_MS),
      ...ghostDefaults, botFillEnabled: true, maxBots: MAX_BOTS, botMix: null,
      powerUpShare,
      enabledPowerUps: DEFAULT_ENABLED_POWER_UPS,
      // Class skill values (#430), changed through the admin API.
      skills: DEFAULT_SKILL_SETTINGS,
      // Absent on the grid, so grid settings look exactly as before #361.
      ...(movementSettings && { movement: movementSettings })
    });
    this.spawnTiles = Array.from(initialTiles).flatMap((tile, index) => {
      if (tile !== '.' || map.zones?.roles[index] === 0 || map.zones?.inner?.[index]) return [];
      const x = index % map.width;
      const neighbors = [index - map.width, index + map.width];
      if (x > 0) neighbors.push(index - 1);
      if (x + 1 < map.width) neighbors.push(index + 1);
      return neighbors.filter(neighbor => initialTiles[neighbor] === '.').length >= 2 ? [index] : [];
    });
    if (this.spawnTiles.length < MAX_SEATS) throw new Error('Invalid match map');
    if (map.zones) {
      const zoneCount = Math.max(...map.zones.roles);
      this.spawnPools = Array.from({ length: zoneCount }, (_, i) => i + 1)
        .map(role => this.spawnTiles.filter(i => map.zones.roles[i] === role));
      if (this.spawnPools.some(pool => pool.length < MAX_SEATS / this.spawnPools.length)) throw new Error('Insufficient zone spawns');
    }
    this.ventTiles = [];
    if (this.map.terrain) {
      for (let i = 0; i < this.map.terrain.length; i++) {
        if (this.map.terrain[i] === 'v') this.ventTiles.push(i);
      }
    }
    this.rooms = new Map();
    this.matchmakingQueue = [];
    // The latest match results, newest first, for the admin page (#75). Kept apart from the
    // event log so a burst of other events cannot push them out.
    this.recentResults = [];
    this.resumeSeats = new Map();
    this.reconnects = 0;
    // Snapshot bytes and frames sent per match ID since the last drainMatchSnapshotStats() call (#447).
    this.matchSnapshotStats = new Map();
  }
  recordEvent(room, type, fields) {
    this.onEvent?.({ type, at: new Date().toISOString(), roomId: room.roomId,
      matchId: room.matchId ?? null, tick: room.matchId ? room.tick : null, ...fields }, room);
  }
  recordPlayerEvent(room, type, player, fields) {
    const { playerId, squadId } = player;
    this.recordEvent(room, type, { playerId, squadId,
      ...(type === 'knockout' && { x: player.x, y: player.y, survivalMs: room.tick * TICK_MS }),
      playerKind: room.botControllers?.has(player) ? 'bot' : 'human', ...fields });
  }
  recordMatchEnd(room, reason, winnerSquadId, counts = playerCounts(room)) {
    const fields = { reason, winnerSquadId, elapsedMs: room.tick * TICK_MS, ...counts };
    this.recordEvent(room, 'match_end', { ...fields, ghostMsByPlayer: Object.fromEntries(room.ghostMs),
      activity: activitySummary(room) });
    this.recentResults.unshift({ at: new Date().toISOString(), roomId: room.roomId, inviteCode: room.inviteCode,
      ...(room.playtest && { playtest: true }),
      matchId: room.matchId ?? null, ...fields });
    this.recentResults.length = Math.min(this.recentResults.length, RECENT_RESULT_LIMIT);
  }
  finish(room, health, reason, eventReason = reason) {
    const counts = playerCounts(room);
    endGhostPlay(room);
    finishMatch(room, health, reason);
    this.recordMatchEnd(room, eventReason, room.result.winnerSquadId, counts);
  }
  discardRoom(room) {
    if (this.rooms.delete(room.inviteCode) && room.phase === 'playing') {
      this.recordMatchEnd(room, 'abandoned', null);
    }
  }
  recordShutdown() {
    for (const room of this.rooms.values()) {
      if (room.phase === 'playing') this.recordMatchEnd(room, 'server_shutdown', null);
    }
  }
  configureGhosts(config, saveGhostConfig) {
    if (!validGhostConfig(config)) return false;
    return this.configure(config, saveGhostConfig);
  }
  // Updates next-match settings, persisting ghost fields before publishing any change.
  // Collapse timing, bot settings (botFillEnabled, maxBots, botMix), power-up toggles and movement stay in memory and
  // reset on restart.
  configure(config, saveGhostConfig) {
    if (!validMatchConfig(config, this.settings)) return false;
    const botMix = config.botMix ? Object.freeze(Object.fromEntries(BOT_DIFFICULTIES.map(tier => [tier, config.botMix[tier]]))) : config.botMix;
    const enabledPowerUps = Object.hasOwn(config, 'enabledPowerUps')
      ? Object.freeze(Object.fromEntries(POWER_UP_KINDS.map(kind => [
        kind,
        Object.hasOwn(config.enabledPowerUps, kind) ? config.enabledPowerUps[kind] : this.settings.enabledPowerUps[kind]
      ])))
      : undefined;
    const nextStart = Object.hasOwn(config, 'collapseStartMs') ? config.collapseStartMs : this.settings.collapseStartMs;
    const nextInterval = Object.hasOwn(config, 'collapseIntervalMs') ? config.collapseIntervalMs : this.settings.collapseIntervalMs;
    const collapseChanged = nextStart !== this.settings.collapseStartMs || nextInterval !== this.settings.collapseIntervalMs;
    const collapseWaves = collapseChanged ? buildCollapseWaves(this.map, nextStart, nextInterval) : this.collapseWaves;
    const finalStageAtMs = collapseChanged ? finalStageAt(collapseWaves, this.settings.matchDurationMs) : this.settings.finalStageAtMs;
    const nextSettings = {
      ...this.settings, ...config,
      ...(Object.hasOwn(config, 'skills') && { skills: normalizeSkillSettings(config.skills, this.settings.skills) }),
      ...(botMix !== undefined && { botMix }),
      ...(enabledPowerUps !== undefined && { enabledPowerUps }),
      finalStageAtMs
    };
    if (Object.hasOwn(config, 'movement')) {
      const movement = movementSetting(config.movement);
      if (movement) nextSettings.movement = movement;
      else delete nextSettings.movement;
    }
    if (Object.hasOwn(config, 'ghostsEnabled') || Object.hasOwn(config, 'ghostBombCooldownMs')) {
      const { ghostsEnabled, ghostBombCooldownMs } = nextSettings;
      saveGhostConfig?.({ ghostsEnabled, ghostBombCooldownMs });
    }
    this.collapseWaves = collapseWaves;
    this.finalStageMs = finalStageAtMs;
    this.settings = Object.freeze(nextSettings);
    return true;
  }
  // The bots of a match for the admin API, in roster order.
  botList(room) {
    return room.players.filter(player => room.botControllers.has(player)).map(bot => {
      const { playerId, displayName, squadId, hp, x, y, maxBombs, blastRange, speed } = bot;
      return { playerId, displayName, squadId, difficulty: room.botControllers.get(bot).difficulty,
        hp, alive: hp > 0, ghost: bot.ghostMode === 'ghost', x, y, maxBombs, blastRange, speed };
    });
  }
  // A bot keeps the same controller and tier when it becomes a ghost.
  // Controllers use the new tier on their next decision without resetting their timers.
  // Returns the number of bots changed, or null when the room or player cannot take it.
  setBotDifficulty(room, difficulty, playerId) {
    if (room.phase !== 'playing' || !BOT_DIFFICULTIES.includes(difficulty)) return null;
    const bots = [...room.botControllers].filter(([bot]) => playerId === undefined || bot.playerId === playerId);
    if (bots.length === 0) return null;
    const previousDifficulty = bots[0][1].difficulty;
    for (const [, controller] of bots) controller.difficulty = difficulty;
    this.recordEvent(room, 'bot_difficulty', { difficulty, bots: bots.length,
      ...(playerId === undefined ? {} : { playerId, previousDifficulty }) });
    return bots.length;
  }
  // Gives a running match's bots exactly mix.beginner, mix.regular and mix.advanced of each tier,
  // in a random order. Returns false when the room is not playing or the counts do not add up.
  setBotMix(room, mix) {
    if (room.phase !== 'playing' || !validBotMix(mix, room.botControllers.size)) return false;
    const tiers = shuffle(BOT_DIFFICULTIES.flatMap(tier => Array(mix[tier]).fill(tier)));
    [...room.botControllers.values()].forEach((controller, index) => { controller.difficulty = tiers[index]; });
    const { beginner, regular, advanced } = mix;
    this.recordEvent(room, 'bot_mix', { beginner, regular, advanced });
    return true;
  }
  connect(send, { binarySnapshots = false, collapseSnapshots = false, rankedSnapshots = false, standingsSnapshots = false,
    powerUpSnapshots = false, bombPassSnapshots = false, fastFuseSnapshots = false, healSnapshots = false,
    curseSnapshots = false, coastlineCollapse = false, symmetricFinal = false, ghostControls = false, shortGhostCooldown = false,
    ghostDeadline = false, hitFeedback = false, combatStats = false, spectatorStats = false, startCountdown = false,
    aoiSnapshots = false, freeMoveSnapshots = false, ghostDelta = false, skillSnapshots = false, bufferedAmount = () => 0,
    close } = {}) {
    const canSeeBombPass = powerUpSnapshots && bombPassSnapshots;
    const canSeeFastFuse = powerUpSnapshots && fastFuseSnapshots;
    const client = { send, close, bufferedAmount, binarySnapshots, collapseSnapshots, rankedSnapshots, standingsSnapshots, powerUpSnapshots,
      bombPassSnapshots: canSeeBombPass, fastFuseSnapshots: canSeeFastFuse, healSnapshots, curseSnapshots, coastlineCollapse, symmetricFinal,
      startCountdown,
      // Version 9 needs binary-v2. aoi* fields track what this client was sent (#366).
      aoiSnapshots: aoiSnapshots && binarySnapshots && collapseSnapshots && curseSnapshots, aoiMatchId: null, aoiFocusId: 0, aoiKnockoutsSent: null,
      // Binary version 8, or version 9 with the freeMove flag, in a free movement match (#361). Needs the version 7 options.
      freeMoveSnapshots: freeMoveSnapshots && binarySnapshots && collapseSnapshots && curseSnapshots,
      spectateTarget: null, ghostDelta,
      // Class skills (#430): JSON clients, or binary clients on version 9.
      skillSnapshots: skillSnapshots && (!binarySnapshots || (aoiSnapshots && collapseSnapshots && curseSnapshots)),
      ghostControls, shortGhostCooldown, ghostDeadline, hitFeedback, lastGhostRevision: -1, combatStats, lastCombatDamage: -1,
      spectatorStats, lastSpectatorStatsRevision: -1,
      room: null, queueEntry: null, player: null, ready: false, startPending: false, highestSeq: 0, ackSeq: 0,
      pending: null, pendingGhostReturnTargetId: undefined, move: 'none', lastInput: 0, nextMoveTick: 1,
      // Free movement matches queue inputs by tick and hold a second direction (#361).
      inputQueue: new InputQueue(), move2: 'none',
      connected: true, disconnectKnockoutAt: null, resumeToken: null, resumeUntil: 0,
      lastAckTick: -1, lastSentTick: -1, fullMapTick: -1, lastAckAt: 0, lastSyncAt: -SYNC_COOLDOWN_MS };
    resetSnapshotRate(client);
    return client;
  }
  error(client, code, requestId) {
    client.send('error', { code, message: code.replaceAll('_', ' ').toLowerCase(), fatal: false,
      ...(requestId === undefined ? {} : { requestId }) });
  }
  handle(client, message) {
    if (!client.connected) return;
    const { type, requestId } = message;
    if (type === 'sample_ping' || type === 'client_sample') {
      const { room, player } = client;
      if (room?.phase !== 'playing' || message.matchId !== room.matchId) return;
      if (type === 'sample_ping') {
        const now = this.now();
        if (now < player.nextPingAt) return;
        player.nextPingAt = now + 4000;
        client.pendingSample = { matchId: room.matchId, sentMs: message.sentMs };
        client.send('sample_pong', { matchId: room.matchId, sentMs: message.sentMs });
      } else {
        // A slow pong can put two valid reports less than four seconds apart.
        // Consume one report per accepted ping, scoped to this socket and match.
        const pending = client.pendingSample;
        if (pending?.matchId !== room.matchId ||
            (message.sentMs !== undefined && message.sentMs !== pending.sentMs)) return;
        client.pendingSample = null;
        const { pingMs, fps, browser, width, height } = message;
        const { minFps, lowFpsMs, maxSnapshotGapMs, skippedTicks, snapshots,
          maxFrameMs, maxSnapshotsPerFrame, maxSocketGapMs, dpr, canvasWidth, canvasHeight } = message;
        const ackLagTicks = client.lastAckTick >= 0 ? room.tick - client.lastAckTick : null;
        this.recordPlayerEvent(room, type, player, { pingMs, fps, browser, width, height,
          minFps, lowFpsMs, maxSnapshotGapMs, skippedTicks, snapshots,
          maxFrameMs, maxSnapshotsPerFrame, maxSocketGapMs, dpr, canvasWidth, canvasHeight, ackLagTicks,
          serverMaxSendGapMs: Math.round(client.serverMaxSendGapMs * 1000) / 1000,
          serverMaxBufferedBytes: client.serverMaxBufferedBytes, serverMaxAckLagTicks: client.serverMaxAckLagTicks });
        resetSnapshotPeaks(client);
      }
      return;
    }
    if (type === 'resume_match') return this.resumeMatch(client, message.token);
    if (type === 'play_again') return this.playAgain(client, requestId);
    if (type === 'find_match') return this.findMatch(client, message);
    if (type === 'cancel_matchmaking') return this.cancelMatchmaking(client);
    if (type === 'knockout_choice') return this.chooseAfterKnockout(client, message.choice, message.targetPlayerId);
    if (type === 'spectate_target') {
      // Version 9 clients send the area around this player while they spectate (#366).
      if (client.room?.matchId) client.spectateTarget = { matchId: client.room.matchId, playerId: message.targetPlayerId };
      return;
    }
    if (type === 'snapshot_ack' || type === 'snapshot_sync') {
      if (!client.binarySnapshots || !['playing', 'finished'].includes(client.room?.phase)) return;
      const { tick } = message;
      if (tick > client.lastSentTick) return;
      const now = this.now();
      if (type === 'snapshot_ack') client.hasSnapshotAck = true;
      if (tick > client.lastAckTick) {
        client.lastAckTick = tick;
        client.lastAckAt = now;
        client.lastAckLagTicks = Math.max(0, client.room.tick - tick);
      }
      if (type === 'snapshot_sync') {
        if (now - client.lastSyncAt < SYNC_COOLDOWN_MS) return;
        client.lastSyncAt = now;
        client.lagGrowingSince = null;
        client.lagBaselineTicks = 0;
        client.rateHealthySince = null;
        client.rateHealthyBaselineTicks = null;
        const forceFull = tick < client.fullMapTick || tick < client.lastAckTick;
        this.snapshot(client.room, [client], { forceFull, sync: true });
      }
      return;
    }
    if (type === 'input') {
      if (client.room?.phase !== 'playing' || message.seq <= client.highestSeq) return;
      client.highestSeq = message.seq;
      // During the start countdown only the held direction counts, so it moves the player from the first tick.
      // Bombs, detonations and throws pressed before GO are dropped.
      const actions = !this.startCountingDown(client.room);
      client.lastInput = this.now();
      if (client.room.movement) {
        // Free movement (#361): every input joins the queue for its tick. The next tick to run is room.tick + 1.
        client.inputQueue.push({ seq: message.seq, move: message.move, move2: message.move2,
          placeBomb: actions && message.placeBomb, detonate: actions && message.detonate === true,
          throwBomb: actions && message.throwBomb === true, skill: actions && message.skill === true, tick: message.tick },
        client.room.tick + 1);
        return;
      }
      client.pending = { move: message.move,
        placeBomb: (client.pending?.placeBomb ?? false) || (actions && message.placeBomb),
        detonate: (client.pending?.detonate ?? false) || (actions && message.detonate === true),
        throwBomb: (client.pending?.throwBomb ?? false) || (actions && message.throwBomb === true),
        // Only present when Q was pressed (#430).
        ...((client.pending?.skill || (actions && message.skill === true)) && { skill: true }), lastSeq: message.seq };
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
        if (!room.matchmaking) room.countdownEndsAt = null;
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
    if (client.room || client.queueEntry) return this.error(client, 'INVALID_ACTION', requestId);
    let room;
    if (type === 'create_room') {
      room = this.createLobbyRoom();
    } else if (type === 'join_playtest') {
      // Fresh link opens (no squadId) are refused while any playtest match is running; lobby reconnects
      // carry squadId so players waiting after Play again can rejoin if their connection drops.
      if (message.squadId === undefined &&
          [...this.rooms.values()].some(existing => existing.playtest && existing.phase === 'playing')) {
        return this.error(client, 'MATCH_ALREADY_STARTED', requestId);
      }
      room = [...this.rooms.values()].find(existing => existing.playtest && existing.phase === 'lobby');
      if (room) {
        if (room.members.size >= this.roomCapacity) return this.error(client, 'ROOM_FULL', requestId);
      } else {
        room = this.createLobbyRoom({ playtest: true });
      }
    } else {
      room = this.rooms.get(message.inviteCode);
      if (!room || room.playtest) return this.error(client, 'ROOM_NOT_FOUND', requestId);
      if (room.phase !== 'lobby') return this.error(client, 'MATCH_ALREADY_STARTED', requestId);
      if (room.members.size >= this.roomCapacity) return this.error(client, 'ROOM_FULL', requestId);
    }
    // Take the squad the joiner asks for if it has a free seat. A client asks for its last squad when it rejoins
    // after a dropped connection. Otherwise take the first squad with a free seat; the room has enough for its capacity.
    const asked = type !== 'create_room' ? room.squads.get(message.squadId) : undefined;
    const [squadId] = asked?.size < SQUAD_SIZE ? [message.squadId]
      : [...room.squads].find(([, members]) => members.size < SQUAD_SIZE);
    const requestedDisplayName = message.displayName;
    const displayName = uniqueDisplayName(requestedDisplayName,
      [...room.members].map(member => member.player.displayName));
    client.room = room;
    client.player = { playerId: unusedId(room.playerIds), squadId, displayName, requestedDisplayName,
      ...chosen(message.character) };
    room.members.add(client);
    room.squads.get(squadId).add(client);
    room.startRequested = false;
    if (!room.matchmaking) room.countdownEndsAt = null;
    room.lobbyDirty = true;
    client.lobbyJoinedAt = this.now();
    this.recordPlayerEvent(room, 'join', client.player);
    client.send('joined', { requestId, roomId: room.roomId, inviteCode: room.inviteCode, inviteUrl: room.inviteUrl,
      playerId: client.player.playerId, squadId, tickRateHz: TICK_RATE, ...(room.playtest && { playtest: true }) });
  }
  createLobbyRoom({ playAgain = false, playtest = false, matchmaking = false, countdownEndsAt = null } = {}) {
    let inviteCode;
    do { inviteCode = Array.from({ length: 6 }, () => alphabet[randomInt(alphabet.length)]).join(''); } while (this.rooms.has(inviteCode));
    const inviteUrl = new URL(this.invitePage);
    if (playtest) inviteUrl.searchParams.set('room', PLAYTEST_ROOM);
    else inviteUrl.searchParams.set('invite', inviteCode);
    const room = {
      roomId: randomUUID(), inviteCode, inviteUrl: inviteUrl.href,
      phase: 'lobby', playAgain, playtest, matchmaking, members: new Set(), squads: new Map(), playerIds: new Set(), tick: 0,
      startRequested: false, countdownEndsAt, lastCountdownSeconds: null, lobbyDirty: true, nextLobbyUpdateAt: 0,
      ...((playAgain || playtest) && { originSquads: new Map() })
    };
    const squadIds = new Set();
    for (let squad = 0; squad < Math.ceil(this.roomCapacity / SQUAD_SIZE); squad++) {
      room.squads.set(unusedId(squadIds), new Set());
    }
    this.rooms.set(inviteCode, room);
    return room;
  }
  findMatch(client, message) {
    const { requestId, displayName, character } = message;
    if (client.room || client.queueEntry) return this.error(client, 'INVALID_ACTION', requestId);
    const now = this.now();
    const entry = {
      client,
      requestId,
      displayName,
      character,
      queuedAt: now,
      lastQueueCount: null,
      lastQueueSeconds: null,
    };
    this.matchmakingQueue.push(entry);
    client.queueEntry = entry;
    if (this.matchmakingQueue.length >= this.roomCapacity || now >= this.matchmakingQueue[0].queuedAt + this.matchmakingWaitMs) {
      this.drainMatchmakingQueue(now);
      return;
    }
    const queuedCount = Math.min(this.matchmakingQueue.length, this.roomCapacity);
    const remainingMs = Math.max(0, Math.ceil(this.matchmakingQueue[0].queuedAt + this.matchmakingWaitMs - now));
    const displayedSeconds = Math.ceil(remainingMs / 1000);
    entry.lastQueueCount = queuedCount;
    entry.lastQueueSeconds = displayedSeconds;
    client.send('queue_status', {
      requestId,
      queuedCount,
      targetCount: this.roomCapacity,
      remainingMs,
      maxWaitMs: this.matchmakingWaitMs,
    });
  }
  cancelMatchmaking(client) {
    const entry = client.queueEntry;
    if (!entry) return this.error(client, 'INVALID_ACTION');
    this.removeQueueEntry(client);
    client.send('matchmaking_cancelled', { requestId: entry.requestId });
    this.drainMatchmakingQueue(this.now());
  }
  removeQueueEntry(client) {
    const entry = client.queueEntry;
    if (!entry) return false;
    client.queueEntry = null;
    const index = this.matchmakingQueue.indexOf(entry);
    if (index !== -1) this.matchmakingQueue.splice(index, 1);
    return true;
  }
  drainMatchmakingQueue(now = this.now()) {
    while (this.matchmakingQueue.length > 0 &&
      (this.matchmakingQueue.length >= this.roomCapacity || now >= this.matchmakingQueue[0].queuedAt + this.matchmakingWaitMs)) {
      this.launchMatchmakingBatch(now);
    }
  }
  launchMatchmakingBatch(now = this.now()) {
    const batch = this.matchmakingQueue.splice(0, this.roomCapacity);
    const active = [];
    for (const entry of batch) {
      entry.client.queueEntry = null;
      if (entry.client.connected && !entry.client.room) active.push(entry);
    }
    if (active.length === 0) return null;
    const room = this.createLobbyRoom({ matchmaking: true, countdownEndsAt: now + this.matchmakingLobbyCountdownMs });
    for (const entry of active) {
      const { client, displayName: requestedDisplayName, character } = entry;
      const [squadId] = [...room.squads].find(([, members]) => members.size < SQUAD_SIZE);
      const displayName = uniqueDisplayName(requestedDisplayName,
        [...room.members].map(member => member.player.displayName));
      client.room = room;
      client.ready = false;
      client.startPending = false;
      client.lobbyJoinedAt = now;
      client.player = { playerId: unusedId(room.playerIds), squadId, displayName, requestedDisplayName,
        ...chosen(character) };
      room.members.add(client);
      room.squads.get(squadId).add(client);
      this.recordPlayerEvent(room, 'join', client.player, { matchmaking: true });
    }
    for (const entry of active) {
      const { client, requestId } = entry;
      if (!client.connected || client.room !== room) continue;
      client.send('joined', {
        requestId,
        roomId: room.roomId,
        inviteCode: room.inviteCode,
        inviteUrl: room.inviteUrl,
        playerId: client.player.playerId,
        squadId: client.player.squadId,
        tickRateHz: TICK_RATE,
      });
    }
    if (this.rooms.has(room.inviteCode)) this.tickLobby(room);
    return room;
  }
  broadcastQueueStatus(now = this.now()) {
    if (this.matchmakingQueue.length === 0) return;
    const queuedCount = Math.min(this.matchmakingQueue.length, this.roomCapacity);
    const remainingMs = Math.max(0, Math.ceil(this.matchmakingQueue[0].queuedAt + this.matchmakingWaitMs - now));
    const displayedSeconds = Math.ceil(remainingMs / 1000);
    for (const entry of [...this.matchmakingQueue]) {
      if (!entry.client.connected || entry.client.queueEntry !== entry) continue;
      if (entry.lastQueueCount === queuedCount && entry.lastQueueSeconds === displayedSeconds) continue;
      entry.lastQueueCount = queuedCount;
      entry.lastQueueSeconds = displayedSeconds;
      entry.client.send('queue_status', {
        requestId: entry.requestId,
        queuedCount,
        targetCount: this.roomCapacity,
        remainingMs,
        maxWaitMs: this.matchmakingWaitMs,
      });
    }
  }
  tickMatchmaking(now = this.now()) {
    if (this.matchmakingQueue.length === 0) return;
    this.drainMatchmakingQueue(now);
    this.broadcastQueueStatus(now);
  }
  playAgain(client, requestId) {
    const oldRoom = client.room;
    if (!oldRoom || (oldRoom.phase !== 'finished' && (oldRoom.phase !== 'playing' || client.player.hp > 0))) {
      return this.error(client, 'INVALID_ACTION', requestId);
    }
    const oldPlayer = client.player;
    const now = this.now();
    let nextRoom;
    if (oldRoom.playtest) {
      nextRoom = [...this.rooms.values()].find(room => room.playtest && room.phase === 'lobby');
      if (nextRoom) {
        if (nextRoom.members.size >= this.roomCapacity) return this.error(client, 'ROOM_FULL', requestId);
        nextRoom.originSquads ??= new Map();
      } else {
        nextRoom = this.createLobbyRoom({ playtest: true });
      }
    } else {
      nextRoom = [...this.rooms.values()].find(room =>
        room.playAgain && !room.playtest && room.phase === 'lobby' && !room.startRequested &&
        room.members.size < this.roomCapacity &&
        (room.countdownEndsAt === null || room.countdownEndsAt > now)
      );
      nextRoom ??= this.createLobbyRoom({ playAgain: true });
    }

    const originKey = `${oldRoom.roomId}:${oldPlayer.squadId}`;
    const mappedSquadId = nextRoom.originSquads.get(originKey);
    const mappedSquad = mappedSquadId !== undefined ? nextRoom.squads.get(mappedSquadId) : undefined;
    const [squadId] = mappedSquad?.size < SQUAD_SIZE ? [mappedSquadId]
      : [...nextRoom.squads].find(([, members]) => members.size === 0)
        ?? [...nextRoom.squads].find(([, members]) => members.size < SQUAD_SIZE);
    if (!mappedSquad || mappedSquad.size >= SQUAD_SIZE) nextRoom.originSquads.set(originKey, squadId);

    const nextPlayerId = unusedId(nextRoom.playerIds);
    this.recordPlayerEvent(oldRoom, 'play_again', oldPlayer, { nextRoomId: nextRoom.roomId,
      nextPlayerId, midMatch: oldRoom.phase === 'playing' });

    if (client.resumeToken) {
      this.resumeSeats.delete(client.resumeToken);
      client.resumeToken = null;
    }
    if (oldRoom.phase === 'playing' && (oldPlayer.ghostMode === 'ghost' || oldPlayer.ghostMode === 'choosing')) {
      setGhostMode(client, 'spectating');
    }
    oldRoom.members.delete(client);
    if (![...oldRoom.members].some(member => member.connected || member.resumeToken)) {
      this.discardRoom(oldRoom);
    }

    // Reusing the connection resets input sequence tracking and match state for the new lobby.
    const requestedDisplayName = oldPlayer.requestedDisplayName ?? oldPlayer.displayName;
    const displayName = uniqueDisplayName(requestedDisplayName,
      [...nextRoom.members].map(member => member.player.displayName));
    Object.assign(client, {
      room: nextRoom,
      player: { playerId: nextPlayerId, squadId, displayName, requestedDisplayName,
        ...chosen(oldPlayer.chosenCharacter) },
      ready: false,
      startPending: false,
      highestSeq: 0,
      ackSeq: 0,
      pending: null,
      pendingGhostReturnTargetId: undefined,
      move: 'none',
      move2: 'none',
      lastInput: 0,
      nextMoveTick: 1,
      lastGhostRevision: -1,
      resumeToken: null,
      resumeUntil: 0,
      lastAckTick: -1,
      lastSentTick: -1,
      fullMapTick: -1,
      lastAckAt: 0,
      lastSyncAt: -SYNC_COOLDOWN_MS
    });
    resetSnapshotRate(client);
    client.inputQueue.clear();
    nextRoom.members.add(client);
    nextRoom.squads.get(squadId).add(client);
    nextRoom.startRequested = false;
    nextRoom.countdownEndsAt = null;
    nextRoom.lobbyDirty = true;
    client.lobbyJoinedAt = now;
    this.recordPlayerEvent(nextRoom, 'join', client.player, { playAgain: true });
    client.send('joined', {
      requestId, roomId: nextRoom.roomId, inviteCode: nextRoom.inviteCode, inviteUrl: nextRoom.inviteUrl,
      playerId: client.player.playerId, squadId, tickRateHz: TICK_RATE, ...(nextRoom.playtest && { playtest: true })
    });
  }
  lobby(room, countdownMs) {
    // Each member's picked character, if any, so the lobby can show it on their seat.
    const squads = Array.from(room.squads, ([squadId, members]) => ({ squadId,
      members: Array.from(members, ({ player: { playerId, displayName, chosenCharacter }, ready }) => ({
        playerId, displayName, ready, ...(chosenCharacter ? { character: chosenCharacter } : {}) })) }));
    const state = { roomId: room.roomId, phase: 'lobby', seatCount: room.members.size, maxSeats: this.roomCapacity,
      countdownMs, hostPlayerId: lobbyHost(room)?.player.playerId ?? null, ...(room.playtest && { playtest: true }) };
    for (const client of room.members) {
      // A join, departure or readiness change can cancel a start before the same tick broadcasts.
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
    if (room.members.size === 0) return;
    const now = this.now();
    if (!room.playtest && !room.matchmaking) {
      const readyToCountdown =
        (room.playAgain || room.members.size === this.roomCapacity) &&
        [...room.members].every(client => client.ready);
      if (readyToCountdown) {
        room.countdownEndsAt ??= now + (room.playAgain ? this.playAgainCountdownMs : this.countdownMs);
      }
    }
    let countdownMs = null;
    if (room.startRequested) countdownMs = 0;
    else if (room.countdownEndsAt !== null) countdownMs = Math.max(0, Math.ceil(room.countdownEndsAt - now));
    const countdownSeconds = countdownMs === null ? null : Math.ceil(countdownMs / 1000);
    // Coalesce roster changes once the player count exceeds one squad. Keep the dirty flag until
    // the latest state goes out. Countdown changes (including cancellation and start) bypass the wait.
    const rosterDue = room.members.size <= SQUAD_SIZE || now >= room.nextLobbyUpdateAt;
    if (countdownSeconds !== room.lastCountdownSeconds || (room.lobbyDirty && rosterDue)) {
      room.nextLobbyUpdateAt = now + LOBBY_UPDATE_MS;
      room.lobbyDirty = false;
      room.lastCountdownSeconds = countdownSeconds;
      this.lobby(room, countdownMs);
    }
    // A lobby send can disconnect a member synchronously. Publish that change before starting.
    if (countdownMs === 0 && !room.lobbyDirty && room.members.size > 0) {
      this.start(room, room.matchmaking ? 'matchmaking' : room.playAgain ? 'play_again' : 'lobby');
    }
  }
  // True while a match holds tick 0 for its start countdown.
  startCountingDown(room, now = this.now()) {
    return room?.phase === 'playing' && room.startCountdownEndsAt != null && now < room.startCountdownEndsAt;
  }
  controlMatch(room, command) {
    if (command === 'start' && room.phase === 'lobby' && room.members.size > 0) {
      this.start(room, 'admin_start');
      return true;
    }
    if (command === 'reset' && room.phase !== 'lobby' && [...room.members].some(client => client.connected)) {
      if (room.phase === 'playing') this.recordMatchEnd(room, 'admin_reset', null);
      for (const client of room.members) {
        this.resumeSeats.delete(client.resumeToken);
        if (!client.connected) room.members.delete(client);
      }
      for (const members of room.squads.values()) members.clear();
      for (const client of room.members) room.squads.get(client.player.squadId).add(client);
      room.playerIds = new Set([...room.members].map(client => client.player.playerId));
      this.start(room, 'admin_reset');
      return true;
    }
    if (command === 'end' && room.phase === 'playing') {
      // Clients only accept snapshots newer than the last one they applied.
      room.tick++;
      const health = squadHealth(room.players);
      for (const [squadId, hp] of health) {
        if (hp === 0 && !room.squadEliminations.has(squadId)) {
          room.squadEliminations.set(squadId, { tick: room.tick, hp: room.disconnectHealth.get(squadId) ?? 0 });
        }
      }
      room.disconnectHealth.clear();
      this.finish(room, health, 'time_limit', 'admin_end');
      this.snapshot(room);
      return true;
    }
    return false;
  }
  start(room, reason = 'lobby') {
    room.phase = 'playing';
    delete room.originSquads;
    room.tick = 0;
    room.startRequested = false;
    room.countdownEndsAt = null;
    room.matchId = randomUUID();
    // Before #275, Godot rejected match_start below 10 seconds even with ghosts disabled.
    // Freeze a compatible ruleset for every seat when an older client is still in the lobby.
    const members = [...room.members];
    const needsLegacyCooldown = this.settings.ghostBombCooldownMs < LEGACY_GHOST_BOMB_COOLDOWN_MS &&
      members.some(member => !member.shortGhostCooldown);
    // A ghost-capable older build always ends ghost play when the final warning starts.
    // Select one deadline for every seat. Matches of a minute or less have no ghost play.
    const needsLegacyDeadline = this.settings.ghostsEnabled && this.settings.ghostPlayEndsAtMs > 0 &&
      members.some(member => member.ghostControls && !member.ghostDeadline);
    room.settings = needsLegacyCooldown || needsLegacyDeadline
      ? Object.freeze({ ...this.settings,
        ...(needsLegacyCooldown && { ghostBombCooldownMs: LEGACY_GHOST_BOMB_COOLDOWN_MS }),
        ...(needsLegacyDeadline && { ghostPlayEndsAtMs: this.settings.finalStageAtMs }),
      })
      : this.settings;
    room.collapseWaves = this.collapseWaves;
    room.ghostRevision = 0;
    room.explosionDurationMs = undefined;
    room.disconnectHealth = new Map();
    const useCoastline = this.map.name === 'island'
      && members.length > 0
      && members.every(member => member.coastlineCollapse);
    // Each match keeps the movement it started with: null on the grid, or the free movement settings (#361).
    room.movement = room.settings.movement ?? null;
    room.combat = new Combat(this.map, TICK_MS, { coastlineCollapse: useCoastline,
      layout: this.zoneLayout, zoneSchedule: this.zoneSchedule,
      symmetricFinal: useCoastline && members.every(member => member.symmetricFinal),
      powerUpShare: this.powerUpShare, enabledPowerUps: room.settings.enabledPowerUps,
      random: this.powerUpRandom, fuseMs: this.fuseMs, defaultRange: this.startRange,
      finalStageMs: this.map.name === 'island' ? (room.collapseWaves.at(-1)?.atMs ?? Infinity) : Infinity,
      ...(room.movement && { colliderRadius: room.movement.colliderRadius, hurtRadius: room.movement.hurtRadius }) });
    room.moveWorld = room.movement ? movementWorld(room.combat) : null;
    // Class skills (#430): each match keeps the values it started with.
    room.skillSettings = room.settings.skills ?? DEFAULT_SKILL_SETTINGS;
    room.combat.skillHooks = createSkillHooks(room);
    room.collapseShape = room.combat.islandDistSq ? 'coastline' : 'rectangle';
    // Hold tick 0 for the start countdown only when every human can show it, so an older client never stands still
    // without knowing why.
    const startCountdownMs = members.length > 0 && members.every(member => member.startCountdown)
      ? this.startCountdownMs : 0;
    room.startCountdownEndsAt = startCountdownMs > 0 ? this.now() + startCountdownMs : null;
    room.fullTiles = this.map.tiles;
    room.pendingTiles = new Map();
    // Power-ups taken from knocked-out players, placed on the map at the end of the next tick (#270).
    room.pendingDrops = [];
    room.mapChanges = new Map();
    room.lastMapChangeTick = -1;
    room.collapseWave = 0;
    room.result = null;
    room.squadEliminations = new Map();
    room.squadRanks = new Map();
    room.squadStandings = [];
    // Tile index -> elapsedMs when that healing tile works again.
    room.healingDisabled = false;
    room.healReadyAtMs = new Map();
    const humans = members.map(client => {
      const { playerId, squadId, displayName, requestedDisplayName, chosenCharacter } = client.player;
      client.player = { playerId, squadId, displayName, requestedDisplayName, ...chosen(chosenCharacter) };
      return client.player;
    });
    const botLimit = room.settings.botFillEnabled ? room.settings.maxBots : 0;
    room.bots = fillBots(humans, room.playerIds, MAX_SEATS, SQUAD_SIZE, botLimit);
    const difficulties = room.settings.botMix
      ? botDifficultiesFromMix(room.bots.length, room.settings.botMix)
      : mixedBotDifficulties(room.bots.length, this.botRandom);
    room.botControllers = new Map(room.bots.map((bot, index) => [bot, new BotController(this.botRandom, difficulties[index])]));
    room.botKnockoutCount = 0;
    const players = [...humans, ...room.bots];
    // Keep the same authoritative totals for humans and bots. A seat retains
    // its totals through reconnects and while another player is watching it.
    room.combatStats = new Map(players.map(({ playerId }) => [playerId, { kills: 0, damage: 0 }]));
    // Only human seats receive personal results. Keep their ledgers across reconnects.
    room.combatReports = new Map(humans.map(({ playerId }) => [playerId, { targets: new Map(), sources: new Map() }]));
    room.spectatorStatsRevision = 0;
    const tiles = this.spawnPools ? squadSpawns(players, this.spawnPools, this.map.width) : shuffle([...this.spawnTiles]);
    players.forEach((player, index) => {
      const tile = tiles[index];
      setPlayerTile(player, tile % this.map.width, Math.floor(tile / this.map.width));
      Object.assign(player, { facing: 'down', moving: false, pushing: false, lastPx: player.px, lastPy: player.py,
        hp: MAX_HEARTS, invulnerableUntilMs: 0, character: player.chosenCharacter ?? randomCharacter(), maxBombs: START.bombs,
        blastRange: this.startRange, speed: START.speed, kick: START.kick, shield: START.shield, remote: START.remote,
        pierce: START.pierce, bombPass: START.bombPass, throwGlove: START.throwGlove, fastFuse: START.fastFuse,
        curse: null, droppedPowerUps: false });
      resetSkill(player);
    });
    // Keep participant IDs and wire order independent of human or bot status.
    room.players = shuffle(players);
    room.roster = room.players.map(({ playerId, squadId, displayName, character }) => ({
      playerId, squadId, displayName, character }));
    room.rosterSlots = new Map(room.roster.map((player, index) => [player.playerId, index]));
    const settings = { ...room.settings, collapseShape: room.collapseShape, symmetricFinal: room.combat.symmetricFinal, powerUpShare: this.powerUpShare,
      fuseMs: this.fuseMs, startRange: this.startRange, healCooldownMs: HEAL_COOLDOWN_MS, startCountdownMs };
    room.ghostMs = new Map(humans.map(player => [player.playerId, 0]));
    startActivity(room, humans);
    const startedAt = this.now();
    const participants = [...humans, ...room.bots].map((player, index) => ({ playerId: player.playerId, squadId: player.squadId,
      x: player.x, y: player.y, ...(index < humans.length
        ? { playerKind: 'human', lobbyMs: reason === 'admin_reset' ? 0 : Math.round(startedAt - members[index].lobbyJoinedAt) }
        : { playerKind: 'bot', difficulty: room.botControllers.get(player).difficulty }) }));
    this.recordEvent(room, 'match_start', { reason, ...(room.playtest && { playtest: true }), settings,
      humans: humans.length, bots: room.bots.length, participants,
      map: this.map.name ?? 'custom', tickMs: TICK_MS,
      gitSha: /^[a-f0-9]{7,40}$/i.test(process.env.GIT_SHA ?? '') ? process.env.GIT_SHA : 'unknown' });
    for (const client of room.members) {
      // Input sequence numbers belong to the socket. Discard any queued input from the old match.
      client.inputQueue.clear();
      Object.assign(client, { startPending: false, pending: null, pendingGhostReturnTargetId: undefined,
        move: 'none', move2: 'none', nextMoveTick: 1, ackSeq: client.highestSeq, lastGhostRevision: -1, lastCombatDamage: -1,
        lastSpectatorStatsRevision: -1,
        resumeUntil: 0, lastAckTick: -1, lastSentTick: -1, fullMapTick: -1, lastSyncAt: -SYNC_COOLDOWN_MS });
      resetSnapshotRate(client);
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
    resetSnapshotPeaks(client);
    client.lastSnapshotSendAt = null;
    client.hasSnapshotAck = false;
    const { room } = client;
    const { tiles, ...withoutTiles } = this.map;
    const map = client.binarySnapshots ? withoutTiles : this.map;
    const { movementSpeed, matchDurationMs, finalStageAtMs, ghostsEnabled, ghostPlayEndsAtMs } = room.settings;
    // A resume can use an older build than the one that originally joined this match.
    // Keep the room's rules frozen and give that build a value it can decode.
    const ghostBombCooldownMs = client.shortGhostCooldown
      ? room.settings.ghostBombCooldownMs
      : Math.max(room.settings.ghostBombCooldownMs, LEGACY_GHOST_BOMB_COOLDOWN_MS);
    // A resume during the countdown gets what is left of it.
    const now = this.now();
    const startCountdownMs = this.startCountingDown(room, now) ? Math.ceil(room.startCountdownEndsAt - now) : 0;
    client.send('match_start', { matchId: room.matchId, tick: room.tick, map, roster: room.roster, clientSamples: true,
      ...(this.zoneSchedule.length && { zones: this.zoneSchedule }),
      movementSpeed, matchDurationMs, finalStageAtMs, ghostsEnabled, ghostBombCooldownMs, healCooldownMs: HEAL_COOLDOWN_MS,
      ...(client.startCountdown && startCountdownMs > 0 && { startCountdownMs }),
      ...(client.ghostDeadline && { ghostPlayEndsAtMs }),
      ...(hasMatchGhostControls(client) && { ghostControls: true }),
      ...(room.collapseShape === 'coastline' && { collapseShape: 'coastline' }),
      ...(room.combat?.symmetricFinal && { symmetricFinal: true }),
      // Only free movement matches send movement, so a grid match looks the same to every client (#361).
      ...(room.movement && { movement: room.movement }),
      // Parasite view blocking, unless the admin turned it off; only skills clients can draw it (#430).
      ...(client.skillSnapshots && room.skillSettings?.parasiteViewTiles > 0 &&
        { parasiteViewTiles: room.skillSettings.parasiteViewTiles }),
      ...(client.resumeToken && { resumeToken: client.resumeToken }) });
  }
  resumeMatch(client, token) {
    if (client.room || client.queueEntry || !client.binarySnapshots) return this.error(client, 'INVALID_ACTION');
    const previous = this.resumeSeats.get(token);
    const now = this.now();
    if (!previous || (!previous.connected && previous.resumeUntil <= now)) {
      return this.error(client, 'MATCH_RESUME_EXPIRED');
    }

    const { room, player } = previous;
    // Honor the deadline even if a resume arrives before the next server tick.
    if (previous.disconnectKnockoutAt !== null && previous.disconnectKnockoutAt <= now) {
      this.settleDisconnectedPlayer(previous);
    }
    this.disconnect(previous);
    previous.disconnectKnockoutAt = null;
    room.members.delete(previous);

    // The player holds their ghost mode and bomb timing. Input sequence numbers,
    // pending input and the snapshot baseline belong to the new connection.
    Object.assign(client, {
      room, player, resumeToken: token, lastAckAt: now,
      nextMoveTick: Math.max(previous.nextMoveTick, room.tick + 1)
    });
    if ((player.ghostMode === 'ghost' || player.ghostMode === 'choosing') && !hasMatchGhostControls(client)) {
      setGhostMode(client, 'spectating');
    }
    if (player.curse && !client.curseSnapshots) {
      player.curse = null;
    }

    // Publish the new owner before closing the old socket so a late leave can
    // only release the seat if it still belongs to the connection that left.
    room.members.add(client);
    this.resumeSeats.set(token, client);
    this.reconnects++;
    this.recordPlayerEvent(room, 'join', player, { resumed: true,
      reconnectMs: Math.max(0, Math.round(now - previous.disconnectedAt)) });
    previous.close?.(MATCH_REPLACED_CLOSE_CODE);
    this.sendMatchStart(client);
    this.snapshot(room, [client], { forceFull: true });
  }
  chooseAfterKnockout(client, choice, targetPlayerId) {
    const { room, player } = client;
    if (room?.phase !== 'playing' || !hasMatchGhostControls(client)) {
      return this.error(client, 'INVALID_ACTION');
    }
    const mode = player.ghostMode;
    if (choice === 'spectate' && (mode === 'choosing' || mode === 'ghost')) {
      this.recordPlayerEvent(room, 'ghost_choice', player, { choice, from: mode });
      return setGhostMode(client, 'spectating');
    }

    const canChooseGhost = mode === 'choosing' || mode === 'spectating';
    if (choice !== 'ghost' || !canChooseGhost || !ghostPlayOpen(room)) {
      return this.error(client, 'INVALID_ACTION');
    }
    if (targetPlayerId === undefined) {
      this.recordPlayerEvent(room, 'ghost_choice', player, { choice, from: mode });
      return becomeGhost(client);
    }
    if (mode !== 'spectating') return this.error(client, 'INVALID_ACTION');

    // Possession only supplies the target ID. The target and map may change
    // before the next tick settles movement, combat and the match result.
    client.pendingGhostReturnTargetId = targetPlayerId;
  }
  updateGhostAfterCombat(client) {
    const { room, player } = client;
    const returnTargetId = client.pendingGhostReturnTargetId;
    if (returnTargetId !== undefined) {
      client.pendingGhostReturnTargetId = undefined;
      if (client.connected && player.ghostMode === 'spectating') {
        // Both the ghost deadline and a result end ghost play. Recheck after
        // combat so a return can't briefly teleport a spectator on the result tick.
        if (!ghostPlayOpen(room)) return this.error(client, 'INVALID_ACTION');
        this.recordPlayerEvent(room, 'ghost_choice', player, { choice: 'ghost', from: 'spectating' });
        return becomeGhost(client, findGhostLandingBeside(room, player, returnTargetId));
      }
    }

    if (player.hp === 0 && !player.ghostMode) {
      if (!client.connected && room.phase === 'playing') return this.settleDisconnectedPlayer(client);
      const canChoose = client.connected && hasMatchGhostControls(client) && ghostPlayOpen(room);
      setGhostMode(client, canChoose ? 'choosing' : 'spectating');
    } else if (player.ghostMode === 'ghost' && !ensureGhostFloor(player, room.combat)) {
      setGhostMode(client, 'spectating');
    }
  }
  setTile(room, x, y, tile) {
    if (room.phase !== 'playing' || !Number.isInteger(x) || !Number.isInteger(y) ||
        x < 0 || x >= this.map.width || y < 0 || y >= this.map.height || !['.', '#', '+'].includes(tile)) return false;
    room.pendingTiles.set(y * this.map.width + x, tile);
    return true;
  }
  // Steps a client's snapshot stride down fast (20 -> 10 -> 5 Hz) when its send buffer builds up
  // or its binary ACKs fall further behind for a second, and rises one level at a time after keeping up (#445).
  updateSnapshotRate(client, room, now) {
    const buffered = client.bufferedAmount?.() ?? 0;
    const bufferHigh = buffered >= BACKPRESSURE_HIGH_BYTES;
    const bufferHealthy = buffered <= BACKPRESSURE_LOW_BYTES;
    const stride = SNAPSHOT_STRIDES[client.snapshotRateIndex];
    const hasAck = client.binarySnapshots && client.lastAckTick >= 0;
    // Measure ACK lag without the normal 150 ms (3-tick) client ACK cadence sawtooth, while still
    // reflecting an overdue ACK that has not arrived yet.
    const ackLag = hasAck ? Math.max(client.lastAckLagTicks, room.tick - client.lastAckTick - Math.max(3, stride)) : 0;
    if (hasAck) {
      if (ackLag < ACK_LAG_MIN_TICKS) {
        client.lagGrowingSince = null;
        client.lagBaselineTicks = 0;
      } else if (client.lagGrowingSince === null || ackLag < client.lagBaselineTicks) {
        client.lagGrowingSince = now;
        client.lagBaselineTicks = ackLag;
      }
    }
    const windowElapsed = hasAck && client.lagGrowingSince !== null && now - client.lagGrowingSince >= RATE_DOWN_WINDOW_MS;
    const lagFallingBehind = windowElapsed
      && (ackLag - client.lagBaselineTicks >= ACK_LAG_GROWTH_TICKS || ackLag >= ACK_LAG_SEVERE_TICKS);
    if (windowElapsed && !lagFallingBehind) {
      client.lagGrowingSince = now;
      client.lagBaselineTicks = ackLag;
    }
    if ((bufferHigh || lagFallingBehind) && now - client.rateChangedAt >= RATE_DOWN_COOLDOWN_MS) {
      if (client.snapshotRateIndex < SNAPSHOT_STRIDES.length - 1) {
        client.snapshotRateIndex++;
        client.rateChangedAt = now;
        client.lagGrowingSince = null;
        client.lagBaselineTicks = 0;
        client.rateHealthySince = null;
        client.rateHealthyBaselineTicks = null;
        return;
      }
    }
    if (client.snapshotRateIndex > 0) {
      let ackHealthy = !client.binarySnapshots;
      if (client.binarySnapshots && hasAck && ackLag < ACK_LAG_SEVERE_TICKS) {
        if (client.rateHealthyBaselineTicks === null || ackLag < client.rateHealthyBaselineTicks) {
          client.rateHealthyBaselineTicks = ackLag;
        }
        ackHealthy = ackLag - client.rateHealthyBaselineTicks < ACK_LAG_GROWTH_TICKS;
      }
      if (bufferHealthy && ackHealthy && !lagFallingBehind) {
        client.rateHealthySince ??= now;
        if (now - client.rateHealthySince >= RATE_UP_STABLE_MS) {
          client.snapshotRateIndex--;
          client.rateHealthySince = client.snapshotRateIndex > 0 ? now : null;
          client.rateHealthyBaselineTicks = client.snapshotRateIndex > 0 && hasAck ? ackLag : null;
          client.lagGrowingSince = null;
          client.lagBaselineTicks = 0;
        }
      } else {
        client.rateHealthySince = null;
        client.rateHealthyBaselineTicks = null;
      }
    }
  }
  sendSnapshot(client, room, payload) {
    const now = this.now();
    // Keep the send baseline across reports, but never measure the intentional tick-zero pause.
    if (client.lastSnapshotSendAt !== null) {
      client.serverMaxSendGapMs = Math.max(client.serverMaxSendGapMs, now - client.lastSnapshotSendAt);
    }
    client.lastSnapshotSendAt = room.startCountdownEndsAt === null ? now : null;
    if (client.hasSnapshotAck) {
      client.serverMaxAckLagTicks = Math.max(client.serverMaxAckLagTicks ?? 0, room.tick - client.lastAckTick);
    }
    const before = client.bufferedAmount();
    // send returns the payload bytes it gave the socket, and nothing for a frame it dropped.
    const bytes = client.send('snapshot', payload);
    client.serverMaxBufferedBytes = Math.max(client.serverMaxBufferedBytes, before, client.bufferedAmount());
    if (bytes > 0) {
      const stats = this.matchSnapshotStats.get(room.matchId);
      if (stats) {
        stats.bytes += bytes;
        stats.sends++;
      } else {
        this.matchSnapshotStats.set(room.matchId, { bytes, sends: 1 });
      }
    }
  }
  // { [matchId]: { bytes, sends } } for the snapshot frames sent since the last call, or null if there were none.
  // Keyed by match rather than room, so a match that ends or a room that is discarded between calls still counts.
  drainMatchSnapshotStats() {
    if (!this.matchSnapshotStats.size) return null;
    const stats = Object.fromEntries(this.matchSnapshotStats);
    this.matchSnapshotStats.clear();
    return stats;
  }
  snapshot(room, recipients = room.members, { forceFull = false, sync = false, tileChanges = [], hitsByAttacker } = {}) {
    const elapsedMs = room.tick * TICK_MS;
    const wave = room.collapseWaves[room.collapseWave];
    const warning = !room.result && wave && elapsedMs >= wave.atMs - COLLAPSE_WARNING_MS
      ? { currentInset: room.collapseWaves[room.collapseWave - 1]?.inset ?? 0, nextInset: wave.inset }
      : null;
    const startPowerUps = { ...START, range: this.startRange };
    const free = Boolean(room.movement);
    // Class skills (#430), only for clients that asked for them (skills=1).
    const skills = new Map();
    if (room.skillSettings) {
      for (const player of room.players) {
        const skill = skillSnapshot(player, elapsedMs, room);
        if (skill) skills.set(player.playerId, skill);
      }
    }
    const players = room.players.map(player => {
      const { playerId, squadId, x, y, facing, hp, invulnerableUntilMs, knockout } = player;
      const curse = activeCurse(player, elapsedMs);
      // Free movement (#361) adds the position in units and this tick's moving and pushing. x and y stay the centre tile.
      return { playerId, squadId, x, y,
        ...(free && { px: player.px, py: player.py, moving: player.moving, pushing: player.pushing }),
        facing, hp, invulnerableUntilMs,
        // Legacy snapshots use the non-bomb knockout form. ghost_state adds the disconnect reason.
        ...(knockout && { knockout: knockout.cause === 'disconnect' || knockout.cause === 'vent'
          ? { ...knockout, cause: 'collapse' } : knockout }),
        ...(!hasDefaultPowerUps(player, startPowerUps) && { powerUps: powerUpState(player) }),
        ...(curse && { curse }),
        ...(skills.get(playerId) && { skill: skills.get(playerId) }) };
    });
    // Mask power-ups, Bomb Pass (#318), Fast Fuse (#320), and Mischief Skull curses (#322) by negotiated capability.
    const stripCurse = ({ curse, ...player }) => player;
    const filterPowerUps = ({ powerUps, ...player }, allowBombPass, allowFastFuse) => {
      if (!powerUps) return player;
      const visible = { ...powerUps };
      if (!allowBombPass) delete visible.bombPass;
      if (!allowFastFuse) delete visible.fastFuse;
      if (visible.bombs === startPowerUps.bombs && visible.range === startPowerUps.range && visible.speed === startPowerUps.speed &&
          !visible.kick && !visible.shield && !visible.remote && !visible.pierce && !visible.bombPass && !visible.throwGlove &&
          !visible.fastFuse) return player;
      return { ...player, powerUps: visible };
    };
    const playerViews = new Map();
    const playersForClient = client => {
      const key = (client.powerUpSnapshots ? 1 : 0) | (client.bombPassSnapshots ? 2 : 0) |
        (client.fastFuseSnapshots ? 4 : 0) | (client.curseSnapshots ? 8 : 0) | (client.skillSnapshots ? 16 : 0);
      let view = playerViews.get(key);
      if (!view) {
        view = players.map(player => {
          let next = client.curseSnapshots ? player : stripCurse(player);
          if (!client.skillSnapshots && next.skill) {
            const { skill, ...withoutSkill } = next;
            next = withoutSkill;
          }
          if (!client.powerUpSnapshots) {
            const { powerUps, ...withoutPowerUps } = next;
            next = withoutPowerUps;
          } else if (!client.bombPassSnapshots || !client.fastFuseSnapshots) {
            next = filterPowerUps(next, client.bombPassSnapshots, client.fastFuseSnapshots);
          }
          return next;
        });
        playerViews.set(key, view);
      }
      return view;
    };
    const tileForClient = (tile, client) => {
      if (isSkull(tile)) return client.curseSnapshots ? tile : '.';
      if (tile === 'w') return client.bombPassSnapshots ? tile : '.';
      if (tile === 'f') return client.fastFuseSnapshots ? tile : '.';
      if (POWER_UP_PATTERN.test(tile)) return client.powerUpSnapshots ? tile : '.';
      return tile;
    };
    const filteredChanges = new Map();
    const tileKey = client => (client.powerUpSnapshots ? 1 : 0) | (client.bombPassSnapshots ? 2 : 0) |
      (client.fastFuseSnapshots ? 4 : 0) | (client.curseSnapshots ? 8 : 0);
    const changesForClient = client => {
      if (client.powerUpSnapshots && client.bombPassSnapshots && client.fastFuseSnapshots && client.curseSnapshots) {
        return tileChanges;
      }
      const key = tileKey(client);
      let cached = filteredChanges.get(key);
      if (!cached) {
        cached = tileChanges.map(change => {
          const tile = tileForClient(change.tile, client);
          return tile === change.tile ? change : { ...change, tile };
        });
        filteredChanges.set(key, cached);
      }
      return cached;
    };
    const ghostRevision = room.ghostRevision;
    const clients = [...recipients];
    const needsGhostState = client => client.connected && hasMatchGhostControls(client) &&
      (client.lastGhostRevision !== ghostRevision || forceFull || sync);
    const ghostPlayers = clients.some(needsGhostState) ? room.players.filter(player => player.ghostMode) : [];
    const ghostState = {
      matchId: room.matchId, tick: room.tick,
      players: ghostPlayers.map(player => ({
        playerId: player.playerId, mode: player.ghostMode,
        ...(player.wasGhost && { wasGhost: true }),
        ...(player.lastGhostBombAtMs !== undefined && { lastBombAtMs: player.lastGhostBombAtMs }),
        ...(player.knockout?.cause === 'disconnect' && { disconnected: true })
      }))
    };
    const ghostDeltas = new Map();
    // Only JSON and binary versions 1 to 7 need every bomb's blast cells, so version 9 rooms skip working them out.
    let combat;
    const combatState = () => combat ??= room.combat.snapshot(room.tick);
    const healCooldowns = this.healCooldowns(room, elapsedMs);
    const now = this.now();
    // Map sections, shared by clients with the same baseline and tile capabilities.
    const cells = this.map.width * this.map.height;
    const deltas = new Map();
    const fullMaps = new Map();
    const mapForClient = (client, entryBytes) => {
      const baseTick = Math.max(client.lastAckTick, client.fullMapTick);
      if (!forceFull && baseTick >= 0 && room.tick - baseTick <= MAP_HISTORY_TICKS) {
        const key = `${tileKey(client) | (client.collapseSnapshots ? 16 : 0)}:${baseTick}`;
        let changes = deltas.get(key);
        if (!changes) {
          changes = [];
          if (room.lastMapChangeTick > baseTick) {
            for (const [index, changedAt] of room.mapChanges) {
              if (changedAt > baseTick) {
                const tile = tileForClient(room.combat.tiles[index], client);
                changes.push([index, tile === '~' && !client.collapseSnapshots ? '#' : tile]);
              }
            }
          }
          deltas.set(key, changes);
        }
        // A full map takes one byte a cell. Send it instead when the changes would take more (#366).
        if (changes.length * entryBytes < cells) return { baseTick, changes };
      }
      const key = tileKey(client) | (client.collapseSnapshots ? 16 : 0);
      let tiles = fullMaps.get(key);
      if (tiles === undefined) {
        room.fullTiles ??= room.combat.tiles.join('');
        tiles = room.fullTiles;
        if (!client.powerUpSnapshots && !client.curseSnapshots) {
          tiles = tiles.replace(POWER_UP_PATTERN_ALL, '.');
        } else {
          if (!client.powerUpSnapshots) {
            tiles = tiles.replace(LEGACY_POWER_UP_PATTERN_ALL, '.');
          } else {
            if (!client.bombPassSnapshots) tiles = tiles.replaceAll('w', '.');
            if (!client.fastFuseSnapshots) tiles = tiles.replaceAll('f', '.');
          }
          if (!client.curseSnapshots) tiles = tiles.replaceAll('c', '.');
        }
        if (!client.collapseSnapshots) tiles = tiles.replaceAll('~', '#');
        fullMaps.set(key, tiles);
      }
      client.fullMapTick = room.tick;
      return { tiles };
    };
    let playerBytes, freePlayerBytes, combatBytes, legacyPlayers, legacyPlayerBytes, legacyCombatBytes, spectatorStats, aoiShared;
    for (const client of clients) {
      if (!client.connected) continue;
      if (!sync && !room.result && client.binarySnapshots && now - client.lastAckAt >= ACK_TIMEOUT_MS) {
        // Keep any hits already queued from throttled ticks before the pause so the next snapshot or sync delivers them.
        continue;
      }
      if (!sync && !forceFull && !room.result && room.tick > 0) {
        this.updateSnapshotRate(client, room, now);
        const stride = SNAPSHOT_STRIDES[client.snapshotRateIndex];
        if (client.lastSentTick >= 0 && room.tick - client.lastSentTick < stride) {
          if (client.hitFeedback) {
            const hits = hitsByAttacker?.get(client.player.playerId);
            if (hits) {
              client.pendingBombHits ??= new Map();
              for (const [playerId, hp] of hits) client.pendingBombHits.set(playerId, hp);
            }
          }
          if (!client.binarySnapshots && tileChanges.length) {
            client.pendingTileChanges ??= new Map();
            for (const change of tileChanges) {
              client.pendingTileChanges.set(change.y * this.map.width + change.x, change);
            }
          }
          continue;
        }
      }
      if (needsGhostState(client)) {
        // With ghostDelta=1, after a full ghost_state only the entries changed since the client's last one (#366).
        const sinceRevision = client.ghostDelta && !forceFull && !sync ? client.lastGhostRevision : -1;
        client.lastGhostRevision = ghostRevision;
        if (sinceRevision < 0) {
          client.send('ghost_state', ghostState);
        } else {
          let changed = ghostDeltas.get(sinceRevision);
          if (!changed) {
            changed = ghostState.players.filter((_, i) => ghostPlayers[i].ghostChangedAtRevision > sinceRevision);
            ghostDeltas.set(sinceRevision, changed);
          }
          if (changed.length) client.send('ghost_state', { matchId: room.matchId, tick: room.tick, delta: true, players: changed });
        }
        if (!client.connected) continue;
      }
      if (client.combatStats) {
        const stats = room.combatStats.get(client.player.playerId);
        // The per-target report goes out with the final snapshot, even when the
        // totals are unchanged on that tick. Send it again on resume or sync.
        const report = room.result ? room.combatReports.get(client.player.playerId) : null;
        const { targets, sources } = report ?? {};
        if (client.lastCombatDamage !== stats.damage || targets?.size || sources?.size || forceFull || sync) {
          client.lastCombatDamage = stats.damage;
          const { kills, damage, kickedBombs } = stats;
          client.send('combat_stats', { matchId: room.matchId, tick: room.tick, kills, damage,
            ...(kickedBombs && { kickedBombs: { ...kickedBombs } }),
            ...(targets?.size && {
              targets: Array.from(targets, ([playerId, target]) => ({ playerId, ...target })),
            }),
            ...(sources?.size && {
              sources: Array.from(sources, ([playerId, source]) => ({ playerId, ...source })),
            }) });
          if (!client.connected) continue;
        }
      }
      if (client.spectatorStats) {
        const canWatch = room.result || client.player.ghostMode === 'spectating';
        if (!canWatch) {
          client.lastSpectatorStatsRevision = -1;
        } else if (client.lastSpectatorStatsRevision !== room.spectatorStatsRevision || room.result || forceFull || sync) {
          // All spectators use the same sparse table. No entry means zero,
          // so switching targets needs no request or extra network round trip.
          spectatorStats ??= {
            matchId: room.matchId, tick: room.tick,
            players: [...room.combatStats].filter(([, stats]) => stats.damage > 0)
              .map(([playerId, { kills, damage }]) => ({ playerId, kills, damage })),
          };
          client.lastSpectatorStatsRevision = room.spectatorStatsRevision;
          client.send('spectator_stats', spectatorStats);
          if (!client.connected) continue;
        }
      }
      // Hearts taken from other players and credited to this client this tick (#238), only to clients that asked with hits=1, and
      // like ghost_state not to the paused ones skipped above. Hits from throttled ticks flush with the next sent snapshot (#445).
      const tickHits = client.hitFeedback ? hitsByAttacker?.get(client.player.playerId) : null;
      let mergedHits = client.pendingBombHits;
      client.pendingBombHits = null;
      if (tickHits) {
        if (mergedHits) {
          for (const [playerId, hp] of tickHits) mergedHits.set(playerId, hp);
        } else {
          mergedHits = tickHits;
        }
      }
      if (mergedHits?.size) {
        client.send('bomb_hits', { matchId: room.matchId, tick: room.tick,
          hits: [...mergedHits].map(([playerId, hp]) => ({ playerId, hp })) });
        if (!client.connected) continue;
      }
      // Hits on this player by a rival's class skill (#430), only to clients that sent skills=1.
      if (client.pendingSkillHits) {
        const hits = client.pendingSkillHits;
        client.pendingSkillHits = null;
        client.send('skill_hit', { matchId: room.matchId, tick: room.tick, hits });
        if (!client.connected) continue;
      }
      const shown = playersForClient(client);
      const snapshot = {
        matchId: room.matchId,
        tick: room.tick,
        ackSeq: client.ackSeq,
        elapsedMs,
        remainingMs: Math.max(0, room.settings.matchDurationMs - elapsedMs),
        finalStage: elapsedMs >= room.settings.finalStageAtMs,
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
        let jsonChanges = changesForClient(client);
        if (client.pendingTileChanges?.size) {
          const merged = new Map(client.pendingTileChanges);
          client.pendingTileChanges = null;
          for (const change of tileChanges) merged.set(change.y * this.map.width + change.x, change);
          jsonChanges = [...merged.values()].map(change => {
            const tile = tileForClient(change.tile, client);
            return tile === change.tile ? change : { ...change, tile };
          });
        }
        client.lastSentTick = room.tick;
        this.sendSnapshot(client, room, { ...snapshot, ...combatState(), tileChanges: jsonChanges });
        continue;
      }
      // Delta entries take 5 bytes, or 3 in version 9 on maps of up to 65,535 cells.
      const map = mapForClient(client, client.aoiSnapshots && cells <= AOI_SMALL_MAP_CELLS ? 3 : 5);
      client.lastSentTick = room.tick;
      if (client.aoiSnapshots) {
        aoiShared ??= this.aoiTick(room, players, elapsedMs);
        // The match sections differ only in the squad rank, once the match is over.
        const rank = snapshot.squadRank ?? 0;
        if (!aoiShared.matchSections.has(rank)) {
          aoiShared.matchSections.set(rank, encodeMatchSections(snapshot, room.rosterSlots, AOI_VERSION));
        }
        this.sendSnapshot(client, room, this.aoiSnapshot(room, client, snapshot, map, aoiShared, forceFull || sync));
      } else if (client.collapseSnapshots) {
        // Version 8 carries positions in units for clients that asked with freeMove=1 (#361).
        const freeMove = free && client.freeMoveSnapshots;
        const records = freeMove ? (freePlayerBytes ??= encodePlayers(players, room.rosterSlots, true))
          : (playerBytes ??= encodePlayers(players, room.rosterSlots));
        combatBytes ??= encodeCombat(players, room.rosterSlots, combatState());
        this.sendSnapshot(client, room, encodeSnapshot(snapshot, room.rosterSlots, map, records, combatBytes,
          freeMove ? 8 : client.curseSnapshots ? 7 : client.healSnapshots ? 6 : client.powerUpSnapshots ? 5
            : client.standingsSnapshots ? 4 : client.rankedSnapshots ? 3 : 2));
      } else {
        legacyPlayers ??= players.filter(player => player.knockout?.cause !== 'collapse');
        legacyPlayerBytes ??= encodePlayers(legacyPlayers, room.rosterSlots);
        legacyCombatBytes ??= encodeCombat(legacyPlayers, room.rosterSlots, combatState());
        this.sendSnapshot(client, room, encodeSnapshot({ ...snapshot, players: legacyPlayers }, room.rosterSlots, map,
          legacyPlayerBytes, legacyCombatBytes));
      }
    }
  }
  // Reuse 16x16-tile buckets and candidate lists across recipients and ticks. Only build the
  // secondary indexes for squadmates and knockout credit once per tick, outside the client loop.
  aoiTick(room, players, elapsedMs) {
    const bombs = [...room.combat.bombs.values()];
    const { explosions } = room.combat;
    const columns = Math.ceil(this.map.width / 16), rows = Math.ceil(this.map.height / 16);
    const grid = room.aoiGrid ??= Array.from({ length: columns * rows },
      () => ({ slots: [], bombs: [], explosions: [] }));
    for (const cell of grid) cell.slots.length = cell.bombs.length = cell.explosions.length = 0;
    const bucket = ({ x, y }) => grid[(y >> 4) * columns + (x >> 4)];
    for (let i = 0; i < bombs.length; i++) bucket(bombs[i]).bombs.push(i);
    for (let i = 0; i < explosions.length; i++) bucket(explosions[i]).explosions.push(i);
    const firstAlive = new Map(), squads = new Map(), credits = new Map();
    let firstAliveOverall;
    for (const [slot, player] of room.players.entries()) {
      bucket(player).slots.push(slot);
      if (!squads.has(player.squadId)) squads.set(player.squadId, []);
      squads.get(player.squadId).push(slot);
      const owner = player.knockout?.ownerPlayerId;
      if (owner) {
        if (!credits.has(owner)) credits.set(owner, []);
        credits.get(owner).push(slot);
      }
      if (player.hp === 0) continue;
      const first = firstAlive.get(player.squadId);
      if (!first || player.playerId < first.playerId) firstAlive.set(player.squadId, player);
      if (!firstAliveOverall || player.playerId < firstAliveOverall.playerId) firstAliveOverall = player;
    }
    return { bombs, explosions, firstAlive, firstAliveOverall, matchSections: new Map(),
      grid, columns, rows, squads, credits, candidates: new Set(), slots: [], knockoutSlots: [], bombIndexes: [], explosionIndexes: [],
      ...encodeAoiTick(players, room.rosterSlots, bombs, explosions, elapsedMs, room.explosionDurationMs) };
  }
  // The camera stays local through the knockout choice. Once spectating, follow the watched player
  // or use the client's default order: living squadmates first, then other survivors, by player ID.
  aoiFocus(room, client, shared) {
    const me = client.player;
    if (me.ghostMode !== 'spectating') return me;
    const { spectateTarget } = client;
    const target = spectateTarget?.matchId === room.matchId
      ? room.players[room.rosterSlots.get(spectateTarget.playerId)] : undefined;
    if (target?.hp > 0) return target;
    return shared.firstAlive.get(me.squadId) ?? shared.firstAliveOverall ?? me;
  }
  // A version 9 frame (#366): the players, bombs, explosions and healing tiles around the client's focal point, or
  // everywhere once the match has a result.
  aoiSnapshot(room, client, snapshot, map, shared, resync) {
    const me = client.player;
    const focus = this.aoiFocus(room, client, shared);
    // The frame with the result is the last one a finished match sends, apart from a resume or sync. It carries every
    // player, bomb, explosion and healing tile, so the results screen can watch any survivor without another frame.
    const everything = Boolean(snapshot.result);
    // A new match, a resume or sync, or another focal player: the frame has everything near the focal point, and the
    // client drops the knocked-out players, knockout records and explosions it kept.
    const fullEntityState = everything || resync || client.aoiMatchId !== room.matchId || client.aoiFocusId !== focus.playerId;
    client.aoiMatchId = room.matchId;
    client.aoiFocusId = focus.playerId;
    if (fullEntityState) client.aoiKnockoutsSent = new Int32Array(room.players.length).fill(-1);
    const knockoutsSent = client.aoiKnockoutsSent;
    const baseTick = Math.max(client.lastAckTick, map.baseTick ?? -1);
    const { grid, columns, rows, candidates, slots, knockoutSlots, bombIndexes, explosionIndexes } = shared;
    candidates.clear();
    slots.length = knockoutSlots.length = bombIndexes.length = explosionIndexes.length = 0;
    // The 30 × 18 camera stops at map edges while its target keeps moving.
    const fx = cameraCenter(focus.x, this.map.width, 15);
    const fy = cameraCenter(focus.y, this.map.height, 9);
    const near = ({ x, y }) => Math.abs(x - fx) <= AOI_ENTITY_RADIUS_X && Math.abs(y - fy) <= AOI_ENTITY_RADIUS_Y;
    const left = Math.max(0, (fx - AOI_ENTITY_RADIUS_X) >> 4);
    const right = Math.min(columns - 1, (fx + AOI_ENTITY_RADIUS_X) >> 4);
    const top = Math.max(0, (fy - AOI_ENTITY_RADIUS_Y) >> 4);
    const bottom = Math.min(rows - 1, (fy + AOI_ENTITY_RADIUS_Y) >> 4);
    if (everything) {
      for (let slot = 0; slot < room.players.length; slot++) candidates.add(slot);
      for (let i = 0; i < shared.bombs.length; i++) bombIndexes.push(i);
      for (let i = 0; i < shared.explosions.length; i++) explosionIndexes.push(i);
    } else {
      for (let y = top; y <= bottom; y++) {
        for (let x = left; x <= right; x++) {
          const cell = grid[y * columns + x];
          for (const slot of cell.slots) {
            const player = room.players[slot];
            if (Math.abs(player.x - fx) <= AOI_PLAYER_RADIUS_X && Math.abs(player.y - fy) <= AOI_PLAYER_RADIUS_Y) {
              candidates.add(slot);
            }
          }
          for (const i of cell.bombs) if (near(shared.bombs[i])) bombIndexes.push(i);
          for (const i of cell.explosions) {
            const explosion = shared.explosions[i];
            const spawnTick = (explosion.endsAtMs - room.explosionDurationMs) / TICK_MS;
            if ((fullEntityState || spawnTick > baseTick) && near(explosion)) explosionIndexes.push(i);
          }
        }
      }
    }
    const mySlot = room.rosterSlots.get(me.playerId);
    candidates.add(mySlot);
    for (const slot of shared.squads.get(me.squadId)) {
      const player = room.players[slot];
      if (fullEntityState || player.knockout?.tick > baseTick ||
          (room.tick % AOI_SQUAD_INTERVAL_TICKS === 0 && (player.hp || player.ghostMode === 'ghost'))) candidates.add(slot);
    }
    const credits = shared.credits.get(me.playerId);
    if (credits) for (const slot of credits) if (room.players[slot].knockout.tick > baseTick) candidates.add(slot);
    for (const slot of candidates) {
      const player = room.players[slot];
      if (!player.hp) {
        const sentAt = knockoutsSent[slot];
        if (sentAt < 0 || sentAt > baseTick) {
          if (sentAt < 0) knockoutsSent[slot] = room.tick;
          knockoutSlots.push(slot);
        } else if (slot !== mySlot && player.ghostMode !== 'ghost') continue;
      }
      slots.push(slot);
    }
    // Preserve roster and creation order even as entities cross bucket boundaries.
    slots.sort(numericOrder);
    bombIndexes.sort(numericOrder);
    explosionIndexes.sort(numericOrder);
    const healCooldowns = everything ? snapshot.healCooldowns : snapshot.healCooldowns.filter(near);
    return encodeAoiSnapshot({ ...snapshot, healCooldowns }, room.rosterSlots, map, this.map.width * this.map.height, shared,
      { fullEntityState, slots, knockoutSlots, bombIndexes, explosionIndexes,
        freeMove: Boolean(room.movement) && client.freeMoveSnapshots, skills: client.skillSnapshots,
        matchSections: shared.matchSections.get(snapshot.squadRank ?? 0) });
  }
  // The special ground at a tile: a key of TERRAIN in maps.js, or '.' (also off the map).
  terrainAt(x, y) {
    const { width, height, terrain } = this.map;
    if (!terrain || x < 0 || y < 0 || x >= width || y >= height) return '.';
    return terrain[y * width + x] ?? '.';
  }
  // Intact cover tile ('g' in map.terrain). Collapsed tiles ('~') no longer provide cover (#289).
  isInCover(x, y, combat = null) {
    const collapsed = combat?.inBounds(x, y) && combat.tiles[y * this.map.width + x] === '~';
    return !collapsed && this.terrainAt(x, y) === 'g';
  }
  // Living players on intact cover are hidden from opposing squads unless a living member or active ghost
  // of the observing squad is within COVER_REVEAL_DISTANCE Manhattan tiles (#289).
  isConcealedFromSquad(target, observerSquadId, room) {
    if (!target || target.hp === 0 || target.squadId === observerSquadId) return false;
    if (!this.isInCover(target.x, target.y, room?.combat)) return false;
    for (const member of room?.players ?? []) {
      if (member.squadId !== observerSquadId) continue;
      if (member.hp === 0 && member.ghostMode !== 'ghost') continue;
      if (Math.abs(member.x - target.x) + Math.abs(member.y - target.y) <= COVER_REVEAL_DISTANCE) {
        return false;
      }
    }
    return true;
  }
  // Intact volcanic vent tile ('v' in map.terrain). Collapsed tiles ('~') stop erupting (#290).
  isIntactVent(x, y, combat = null) {
    const collapsed = combat?.inBounds(x, y) && combat.tiles[y * this.map.width + x] === '~';
    return !collapsed && this.terrainAt(x, y) === 'v';
  }
  ventDangerForBots(room, elapsedMs) {
    if (!this.ventTiles.length) return null;
    const phase = ventPhaseAt(elapsedMs);
    if (phase === 'calm') return null;
    const cells = new Set();
    for (const index of this.ventTiles) {
      if (room.combat.tiles[index] !== '~') cells.add(index);
    }
    if (!cells.size) return null;
    if (phase === 'erupting') return { cells, atTick: room.tick };
    const offset = elapsedMs % VENT_CYCLE_MS;
    const msUntilErupt = VENT_CALM_MS + VENT_WARNING_MS - offset;
    return { cells, atTick: room.tick + Math.ceil(msUntilErupt / TICK_MS) };
  }
  // During an eruption, bombs on intact volcanic vents detonate immediately on this tick (#290).
  triggerVentBombs(room, elapsedMs) {
    if (!this.ventTiles.length || ventPhaseAt(elapsedMs) !== 'erupting') return;
    for (const bomb of room.combat.bombs.values()) {
      if (this.isIntactVent(bomb.x, bomb.y, room.combat)) {
        bomb.detonateAtMs = Math.min(bomb.detonateAtMs, elapsedMs);
      }
    }
  }
  // During an eruption, living non-invulnerable players on intact volcanic vents take 1 heart of damage (or lose shield) (#290).
  // A vent hits the same hurtbox as a blast, so a player between two tiles is hit if either is an erupting vent (#362).
  applyVentDamage(room, elapsedMs) {
    if (!this.ventTiles.length || ventPhaseAt(elapsedMs) !== 'erupting') return;
    const { combat } = room;
    const onVent = tile => this.isIntactVent(tile % combat.width, Math.floor(tile / combat.width), combat);
    for (const player of room.players) {
      if (player.hp === 0 || player.invulnerableUntilMs > elapsedMs) continue;
      // Pot in the pot and a Mushy riding a head are safe from vents too (#430).
      if (player.hiddenUntilMs || player.ride) continue;
      if (!combat.playerHurtTiles(player).some(onVent)) continue;
      // A vent that hurts a host, or that a shield takes, knocks a riding Mushy off, as a blast does (#430).
      const mushyShield = player.skillShield;
      combat.skillHooks?.afterHit(player, elapsedMs);
      if (mushyShield || player.shield) {
        if (mushyShield) player.skillShield = false;
        else player.shield = false;
        player.invulnerableUntilMs = elapsedMs + INVULNERABILITY_MS;
        this.recordPlayerEvent(room, 'hit', player, { cause: 'vent', damage: 0, hp: player.hp });
        continue;
      }
      player.hp--;
      if (player.hp === 0) {
        player.curse = null;
        player.knockout = { cause: 'vent', tick: room.tick };
        this.recordPlayerEvent(room, 'hit', player, { cause: 'vent', damage: 1, hp: 0 });
        this.recordPlayerEvent(room, 'knockout', player, { cause: 'vent' });
      } else {
        player.invulnerableUntilMs = elapsedMs + INVULNERABILITY_MS;
        this.recordPlayerEvent(room, 'hit', player, { cause: 'vent', damage: 1, hp: player.hp });
      }
    }
  }
  // How long a step away from a tile takes. Stepping away from an intact ice ('i'), mud ('m') or quicksand ('q')
  // tile adjusts the step interval. Keep the result a whole number of ticks. Each speed power-up makes steps about
  // a quarter quicker. The 'slow' Mischief Skull curse adds CURSE_SLOW_EXTRA_TICKS ticks per step (#322).
  ticksPerStep(x, y, speed = 0, combat = null, cursedSlow = false) {
    const base = Math.max(1, Math.round(this.moveInterval * 3 / (3 + speed)));
    const collapsed = combat?.inBounds(x, y) && combat.tiles[y * this.map.width + x] === '~';
    let interval = base;
    if (!collapsed) {
      const terrain = this.terrainAt(x, y);
      if (terrain === 'i') interval = Math.max(1, Math.round(base * ICE_STEP_FACTOR));
      else if (terrain === 'm') interval = Math.max(base + 1, Math.round(base * MUD_STEP_FACTOR));
      else if (terrain === 'q') interval = Math.max(base + 2, Math.round(base * QUICKSAND_STEP_FACTOR));
    }
    return cursedSlow ? interval + CURSE_SLOW_EXTRA_TICKS : interval;
  }
  activeCurseType(player, elapsedMs) {
    return activeCurse(player, elapsedMs)?.type ?? null;
  }
  // Clears expired curses and curses on knocked-out players (#322).
  expireCurses(room, elapsedMs) {
    for (const player of room.players) {
      if (player.curse && (player.hp === 0 || player.curse.expiresAtMs <= elapsedMs)) {
        player.curse = null;
      }
    }
  }
  // Contact transfer (#322): a cursed living player sharing a tile with or orthogonally adjacent to an uncursed
  // living eligible player passes the remaining curse, with a transfer cooldown on the receiver to avoid ping-ponging.
  // With free movement the reach is one tile centre to centre instead (#361).
  transferCurses(room, elapsedMs, curseEligible = null) {
    const wasCursed = new Set();
    const senders = [];
    for (const player of room.players) {
      if (player.hp > 0 && player.curse && player.curse.expiresAtMs > elapsedMs) {
        wasCursed.add(player);
        if (elapsedMs >= player.curse.transferCooldownUntilMs) senders.push(player);
      }
    }
    if (senders.length === 0) return;
    senders.sort((a, b) => a.playerId - b.playerId);
    for (const sender of senders) {
      if (!sender.curse || sender.curse.expiresAtMs <= elapsedMs) continue;
      let target = null;
      let bestDist = Infinity;
      for (const candidate of room.players) {
        if (candidate === sender || candidate.hp === 0 || wasCursed.has(candidate)) continue;
        if (curseEligible && !curseEligible.has(candidate)) continue;
        if (candidate.curse && candidate.curse.expiresAtMs > elapsedMs) continue;
        let dist;
        if (room.movement) {
          // Free movement (#361): one tile centre to centre, dx² + dy² <= 240².
          const dx = candidate.px - sender.px, dy = candidate.py - sender.py;
          dist = dx * dx + dy * dy;
          if (dist > CURSE_TRANSFER_REACH_SQ) continue;
        } else {
          dist = Math.abs(candidate.x - sender.x) + Math.abs(candidate.y - sender.y);
          if (dist > 1) continue;
        }
        if (dist < bestDist || (dist === bestDist && candidate.playerId < target.playerId)) {
          bestDist = dist;
          target = candidate;
        }
      }
      if (!target) continue;
      target.curse = {
        type: sender.curse.type,
        expiresAtMs: sender.curse.expiresAtMs,
        transferCooldownUntilMs: elapsedMs + this.curseTransferCooldownMs,
      };
      sender.curse = null;
      countUse(room, sender, 'curseTransfer');
    }
  }
  // Returns true when the player stepped onto a new tile this tick.
  movePlayer(player, movement, move, room) {
    const elapsedMs = room.tick * TICK_MS;
    if (player.hp > 0 && isFrozen(player)) return false;
    const curseType = this.activeCurseType(player, elapsedMs);
    const effectiveMove = curseType === 'reverse' ? reverseMove(move) : move;
    // Idle ticks expire old cooldowns without shortening a future one.
    if (effectiveMove === 'none') {
      movement.nextMoveTick = Math.max(movement.nextMoveTick, room.tick + 1);
      return false;
    }
    player.facing = effectiveMove;
    if (room.tick < movement.nextMoveTick) return false;
    const interval = this.ticksPerStep(player.x, player.y, player.speed, room.combat, curseType === 'slow');
    if (player.ghostMode === 'ghost') {
      // Keep the fractional part when a held direction reaches its next step.
      const stepAt = room.tick - movement.nextMoveTick < 1 ? movement.nextMoveTick : room.tick;
      movement.nextMoveTick = stepAt + interval / GHOST_MOVEMENT_FACTOR;
    } else {
      movement.nextMoveTick = room.tick + interval;
    }
    const [dx, dy] = directions[effectiveMove];
    const x = player.x + dx, y = player.y + dy;
    const canPassBombs = player.hp > 0 && Boolean(player.bombPass);
    // Check the destination so players already on a bomb tile can leave it, and Bomb Pass lets living players cross bombs (#318).
    if (room.combat.canEnter(x, y, canPassBombs)) {
      if (player.hp > 0) {
        // The tile a living player is leaving also blocks sliding bombs until the step ends.
        if (player.speed > START.speed) countUse(room, player, 'speed');
        if (canPassBombs && room.combat.bombs.has(y * room.combat.width + x)) countUse(room, player, 'bombPass');
        player.stepFromTile = player.y * room.combat.width + player.x;
        player.stepEndsAtTick = movement.nextMoveTick;
      }
      setPlayerTile(player, x, y);
      return true;
    }
    if (player.kick || player.ghostMode === 'ghost') {
      const kind = player.hp > 0 ? 'kick' : 'ghostKick';
      room.combat.kickBomb(x, y, [dx, dy], room.tick, player, () => countUse(room, player, kind));
    }
    return false;
  }
  // One tick of free movement for one player (#361). budgetCap stops a bot at the next tile centre.
  // Returns true when the player's centre tile changed.
  stepFree(room, player, move, move2, budgetCap = Infinity) {
    const { movement, combat } = room;
    const alive = player.hp > 0;
    // Pot in the pot, Nugget while the head flies and Mushy on a head can't move (#430).
    if (alive && isFrozen(player)) {
      player.moving = false;
      player.pushing = false;
      return false;
    }
    const ghost = player.ghostMode === 'ghost';
    const curseType = alive ? this.activeCurseType(player, room.tick * TICK_MS) : null;
    // The speed comes from the ground under the centre tile at the start of the tick.
    const interval = this.ticksPerStep(player.x, player.y, player.speed, combat, curseType === 'slow');
    const view = this.stepView;
    view.px = player.px;
    view.py = player.py;
    view.facing = player.facing;
    view.alive = alive;
    view.bombPass = alive && Boolean(player.bombPass);
    view.kick = Boolean(player.kick);
    view.ghost = ghost;
    view.reverseCurse = curseType === 'reverse';
    const options = this.stepOptions;
    options.budget = Math.min(budgetCap, unitsPerTick(interval, { ghost, maxUnitsPerTick: movement.maxUnitsPerTick }));
    options.colliderRadius = movement.colliderRadius;
    options.nudgeReach = movement.nudgeReach;
    options.move2Fallback = movement.move2Fallback;
    const result = stepPlayer(view, move, move2, room.moveWorld, options);
    const { x, y, px, py } = player;
    player.px = result.px;
    player.py = result.py;
    player.facing = result.facing;
    player.moving = result.moving;
    player.pushing = result.pushing;
    // Combat trusts x and y over px and py, so the centre tile must follow every position change.
    syncTile(player);
    if (result.kick) {
      // Ghosts kick without the power-up. The use counts once the bomb actually slides, as on the grid.
      const kind = alive ? 'kick' : 'ghostKick';
      combat.kickBomb(result.kick.x, result.kick.y, directions[result.kick.dir], room.tick, player,
        () => countUse(room, player, kind));
    }
    const arrived = player.x !== x || player.y !== y;
    if (alive && result.moving) {
      // One use per tile reached, as on the grid.
      if (arrived && player.speed > START.speed) countUse(room, player, 'speed');
      if (view.bombPass) this.countBombPass(room, player, px, py);
    }
    return arrived;
  }
  // Human players with free movement (#361): fold each connection's queued inputs for this tick, then step every
  // player who can move in ascending playerId order, before bombs slide or are placed.
  moveFreePlayers(room, now, bombPlacements, bombThrows, detonations, arrivals, skillPresses = []) {
    for (const player of room.players) {
      player.moving = false;
      player.pushing = false;
    }
    const movers = [];
    for (const client of room.members) {
      const pending = client.inputQueue.fold(room.tick);
      if (pending) {
        client.move = pending.move;
        client.move2 = pending.move2;
        client.ackSeq = pending.lastSeq;
      }
      if (!client.connected || (client.player.hp === 0 && client.player.ghostMode !== 'ghost')) continue;
      if (now - client.lastInput >= 2000) {
        client.move = 'none';
        client.move2 = 'none';
      }
      movers.push({ client, pending });
    }
    movers.sort((a, b) => a.client.player.playerId - b.client.player.playerId);
    for (const { client, pending } of movers) {
      const { player } = client;
      if (this.stepFree(room, player, client.move, client.move2)) arrivals.push(player);
      trackActivity(room, client, pending, player.moving, this.terrainAt(player.x, player.y), TICK_MS);
      if (pending?.placeBomb) bombPlacements.push(player);
      // Throw Glove and Remote are checked after pick-ups, so a player who steps onto one can use it the same tick.
      if (pending?.throwBomb && player.hp > 0) bombThrows.push(player);
      if (pending?.detonate) detonations.push(player);
      if (pending?.skill) skillPresses.push(player);
    }
  }
  // moving says whether the position changed since the last tick, so it also covers ghost landings, returns beside a
  // target and moves off collapsed ground, which happen outside the step and even between ticks (#361).
  // A player who was moved somewhere else is not pushing.
  settleMovementFlags(room) {
    for (const player of room.players) {
      const moved = player.px !== player.lastPx || player.py !== player.lastPy;
      player.moving = moved;
      if (moved) player.pushing = false;
      player.lastPx = player.px;
      player.lastPy = player.py;
    }
  }
  // Bomb Pass counts a use when the collider reaches a bomb tile it was not overlapping before the step.
  countBombPass(room, player, fromPx, fromPy) {
    const { bombs, width, colliderRadius } = room.combat;
    for (const { x, y } of colliderTiles(player.px, player.py, colliderRadius)) {
      if (bombs.has(y * width + x) && !overlaps(fromPx, fromPy, x, y, colliderRadius)) {
        countUse(room, player, 'bombPass');
        return;
      }
    }
  }
  // Ticks a bot needs to cross one tile with free movement, for the grid bot planning.
  freeTicksPerTile(room, player, elapsedMs) {
    const interval = this.ticksPerStep(player.x, player.y, player.speed, room.combat,
      this.activeCurseType(player, elapsedMs) === 'slow');
    return Math.ceil(UNITS_PER_TILE / unitsPerTick(interval, { maxUnitsPerTick: room.movement.maxUnitsPerTick }));
  }
  // Bots with free movement (#361) keep their grid logic: a bot decides only on a tile centre, holds that direction
  // to the next centre and stops exactly there. A living bot considers a bomb whenever it stands on a centre.
  moveFreeBots(room, dangerAt, elapsedMs, arrivals, activeBots) {
    for (const [bot, controller] of room.botControllers) {
      if (bot.ghostMode === 'ghost') {
        const ready = ghostBombReady(bot, room);
        if (onTileCentre(bot)) {
          controller.freeMove = controller.chooseGhostMove(bot, room, ready,
            opponent => !this.isConcealedFromSquad(opponent, bot.squadId, room));
        }
        this.stepFreeBot(room, bot, controller, false);
        // Placement is independent of movement, just like a human's input.
        if (ready) activeBots.push([bot, controller]);
        continue;
      }
      if (bot.hp === 0) continue;
      const reversed = this.activeCurseType(bot, elapsedMs) === 'reverse';
      if (onTileCentre(bot)) {
        const command = controller.chooseMove(bot, room, dangerAt, this.freeTicksPerTile(room, bot, elapsedMs));
        // chooseMove returns the key to press, which the reverse curse turns around. Hold the way the bot means to go.
        controller.freeMove = reversed ? reverseMove(command) : command;
      }
      if (this.stepFreeBot(room, bot, controller, reversed)) arrivals.push(bot);
      if (onTileCentre(bot)) activeBots.push([bot, controller]);
    }
  }
  stepFreeBot(room, bot, controller, reversed) {
    // A frozen bot (#430) forgets where it was going. Left between two centres (Mushy dropping off a host), it walks
    // back to a centre along its lane and decides again there.
    if (isFrozen(bot)) controller.freeMove = 'none';
    else if (controller.freeMove === 'none' && !onTileCentre(bot)) controller.freeMove = towardsCentre(bot);
    const move = controller.freeMove;
    if (move === 'none') return this.stepFree(room, bot, 'none', 'none');
    const arrived = this.stepFree(room, bot, reversed ? reverseMove(move) : move, 'none', distanceToCentre(bot, move));
    // Ground that collapsed ahead can stop a bot between two centres. It goes back to the centre of its own tile.
    if (!bot.moving && !onTileCentre(bot)) controller.freeMove = towardsCentre(bot);
    return arrived;
  }
  // Players heal only on the tick they step onto a ready healing tile, so standing still does nothing.
  // When several arrive together, the lowest playerId gets the heart. Full-health players leave the tile ready.
  heal(room, arrivals, elapsedMs) {
    if (room.healingDisabled) return;
    arrivals.sort((a, b) => a.playerId - b.playerId);
    for (const player of arrivals) {
      if (player.hp === 0 || player.hp >= MAX_HEARTS || this.terrainAt(player.x, player.y) !== 'h') continue;
      const index = player.y * this.map.width + player.x;
      if (room.combat.tiles[index] === '~' || (room.healReadyAtMs.get(index) ?? 0) > elapsedMs) continue;
      player.hp++;
      this.recordPlayerEvent(room, 'heal', player, { x: player.x, y: player.y });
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
      cooldowns.push({ x: index % this.map.width, y: Math.floor(index / this.map.width),
        remainingMs: Math.min(HEAL_COOLDOWN_MS, readyAtMs - elapsedMs) });
    }
    return cooldowns.sort((a, b) => a.y - b.y || a.x - b.x);
  }
  tick() {
    const now = this.now();
    this.tickMatchmaking(now);
    for (const room of this.rooms.values()) {
      if (room.phase === 'lobby') {
        this.tickLobby(room);
        continue;
      }
      const playing = room.phase === 'playing';
      // The start countdown holds tick 0: nothing moves and no snapshots go out until it ends.
      const countingDown = playing && this.startCountingDown(room, now);
      if (playing && !countingDown) room.tick++;
      for (const member of room.members) {
        if (playing && !countingDown && member.player.ghostMode === 'ghost') {
          const id = member.player.playerId;
          room.ghostMs.set(id, room.ghostMs.get(id) + TICK_MS);
        }
        if (member.disconnectKnockoutAt !== null && (!playing || member.disconnectKnockoutAt <= now)) {
          this.settleDisconnectedPlayer(member);
        }
        if (!member.connected && member.resumeToken && member.resumeUntil <= now) {
          if (member.player.ghostMode === 'ghost') setGhostMode(member, 'spectating');
          this.resumeSeats.delete(member.resumeToken);
          room.members.delete(member);
        }
      }
      if (![...room.members].some(holdsSeat)) {
        this.discardRoom(room);
        continue;
      }
      if (!playing || countingDown) continue;
      if (room.startCountdownEndsAt !== null) {
        room.startCountdownEndsAt = null;
        // Binary clients had no snapshot to acknowledge during the countdown. Don't take that for a stalled client.
        for (const client of room.members) {
          client.lastAckAt = now;
          client.lagGrowingSince = null;
          client.lagBaselineTicks = 0;
          client.rateHealthySince = null;
          client.rateHealthyBaselineTicks = null;
        }
      }
      const elapsedMs = room.tick * TICK_MS;
      // On the grid px and py follow x and y. Tests and tools that move a player by setting x and y stay in step.
      if (!room.movement) {
        for (const player of room.players) {
          player.px = player.x * UNITS_PER_TILE;
          player.py = player.y * UNITS_PER_TILE;
        }
      }
      const ghostEndsAtMs = room.settings.ghostPlayEndsAtMs;
      const ghostCutoffBegins = elapsedMs >= ghostEndsAtMs && elapsedMs - TICK_MS < ghostEndsAtMs;
      // Shut down ghost controls before consuming this tick's queued input.
      // Already placed bombs continue through the normal combat steps below.
      if (ghostCutoffBegins) endGhostPlay(room);
      this.expireCurses(room, elapsedMs);
      const tileChanges = new Map();
      for (const [index, tile] of room.pendingTiles) {
        if (room.combat.tiles[index] === tile) continue;
        room.combat.tiles[index] = tile;
        tileChanges.set(index, { x: index % this.map.width, y: Math.floor(index / this.map.width), tile });
      }
      room.pendingTiles.clear();
      const finalWaveAtMs = room.collapseWaves.at(-1)?.atMs;
      if (this.map.name === 'island' && !room.healingDisabled && finalWaveAtMs !== undefined && elapsedMs >= finalWaveAtMs) {
        room.healingDisabled = true;
        const { tiles, hiddenPowerUps } = room.combat;
        for (let i = 0; i < tiles.length; i++) {
          if (this.map.terrain?.[i] === 'h' && tiles[i] !== '~') {
            room.healReadyAtMs.set(i, room.settings.matchDurationMs + TICK_MS);
          }
          if (hiddenPowerUps.get(i) === 'h') hiddenPowerUps.delete(i);
          if (tiles[i] !== 'h') continue;
          tiles[i] = '.';
          tileChanges.set(i, { ...room.combat.coordinates(i), tile: '.' });
        }
      }
      // Open before movement. A wave later in this tick overwrites the same entry with '~'.
      room.combat.openZones(elapsedMs, tileChanges);
      const bombPlacements = [];
      const bombThrows = [];
      const detonations = [];
      const arrivals = [];
      // Players who pressed Q this tick (#430).
      const skillPresses = [];
      if (room.movement) {
        this.moveFreePlayers(room, now, bombPlacements, bombThrows, detonations, arrivals, skillPresses);
      } else for (const client of room.members) {
        const pending = client.pending;
        if (pending) {
          client.move = pending.move;
          client.ackSeq = pending.lastSeq;
          client.pending = null;
        }
        if (!client.connected || (client.player.hp === 0 && client.player.ghostMode !== 'ghost')) continue;
        if (now - client.lastInput >= 2000) client.move = 'none';
        const moved = this.movePlayer(client.player, client, client.move, room);
        if (moved) arrivals.push(client.player);
        trackActivity(room, client, pending, moved, this.terrainAt(client.player.x, client.player.y), TICK_MS);
        if (pending?.placeBomb) bombPlacements.push(client.player);
        // Throw Glove and Remote are checked after pick-ups below, so a player who steps onto one can use it the same tick.
        if (pending?.throwBomb && client.player.hp > 0) bombThrows.push(client.player);
        if (pending?.detonate) detonations.push(client.player);
        if (pending?.skill) skillPresses.push(client.player);
      }
      const nextWave = room.collapseWaves[room.collapseWave];
      const warnedWave = nextWave && elapsedMs >= nextWave.atMs - COLLAPSE_WARNING_MS ? nextWave : null;
      const forecast = forecastDanger(room.combat, warnedWave, this.ventDangerForBots(room, elapsedMs));
      // Bots also run from a Hothead about to go off (#430), as if the blast came next tick.
      const armed = armedDanger(room);
      const dangerAt = armed.size === 0 ? forecast : (x, y) => {
        const at = forecast(x, y);
        return armed.has(y * this.map.width + x) ? Math.min(at ?? Infinity, room.tick + 1) : at;
      };
      const activeBots = [];
      if (room.movement) {
        this.moveFreeBots(room, dangerAt, elapsedMs, arrivals, activeBots);
      } else for (const [bot, controller] of room.botControllers) {
        if (bot.ghostMode === 'ghost') {
          const ready = ghostBombReady(bot, room);
          if (room.tick >= controller.nextMoveTick) {
            const move = controller.chooseGhostMove(bot, room, ready,
              opponent => !this.isConcealedFromSquad(opponent, bot.squadId, room));
            this.movePlayer(bot, controller, move, room);
          }
          // Placement is independent of the movement timer, just like a human's input.
          if (ready) activeBots.push([bot, controller]);
          continue;
        }
        if (bot.hp === 0 || room.tick < controller.nextMoveTick) continue;
        const moveInterval = this.ticksPerStep(bot.x, bot.y, bot.speed, room.combat,
          this.activeCurseType(bot, elapsedMs) === 'slow');
        const move = controller.chooseMove(bot, room, dangerAt, moveInterval);
        if (this.movePlayer(bot, controller, move, room)) arrivals.push(bot);
        activeBots.push([bot, controller]);
      }
      // A rider goes where the host went, before bombs are placed (#430).
      syncRiders(room);
      room.combat.slideBombs(room.tick, room.players);
      const bombPassHumans = new Set();
      const fastFuseHumans = new Set();
      const curseEligible = new Set(room.bots);
      for (const client of room.members) {
        if (client.bombPassSnapshots) bombPassHumans.add(client.player);
        if (client.fastFuseSnapshots) fastFuseHumans.add(client.player);
        if (client.curseSnapshots) curseEligible.add(client.player);
      }
      // Human players only receive curses (via pickup or contact transfer) when their client negotiated curses=1 (#322).
      this.transferCurses(room, elapsedMs, curseEligible);
      for (const player of room.players) {
        if (player.hp === 0) continue;
        const isBot = room.botControllers.has(player);
        // Human players only collect Bomb Pass (#318), Fast Fuse (#320), or Mischief Skulls (#322) when their client negotiated them.
        const powerUp = room.combat.tiles[player.y * this.map.width + player.x];
        const change = room.combat.collect(player, MAX_HEARTS, isBot, {
          allowBombPass: isBot || bombPassHumans.has(player),
          allowFastFuse: isBot || fastFuseHumans.has(player),
          allowCurse: curseEligible.has(player),
          elapsedMs,
          curseRandom: this.curseRandom,
          curseDurationMs: this.curseDurationMs,
        });
        if (change) {
          this.recordPlayerEvent(room, 'pickup', player, { powerUp, x: change.x, y: change.y,
            ...(powerUp === 'c' && { curse: player.curse?.type }) });
          tileChanges.set(change.y * this.map.width + change.x, change);
        }
      }
      for (const [bot, controller] of activeBots) {
        const canSeeOpponent = opponent => !this.isConcealedFromSquad(opponent, bot.squadId, room);
        if (bot.ghostMode === 'ghost') {
          if (controller.wantsGhostBomb(bot, room, canSeeOpponent)) bombPlacements.push(bot);
          continue;
        }
        const curseType = this.activeCurseType(bot, elapsedMs);
        if (curseType === 'no_bomb') continue;
        const moveInterval = room.movement ? this.freeTicksPerTile(room, bot, elapsedMs)
          : this.ticksPerStep(bot.x, bot.y, bot.speed, room.combat, curseType === 'slow');
        if (controller.wantsBomb(bot, room, dangerAt, moveInterval, canSeeOpponent)) bombPlacements.push(bot);
      }
      // Class skills for bots (#430), checked every tick so a bot can use one to get out of danger between tiles.
      if (room.skillSettings) {
        for (const bot of room.botControllers.keys()) {
          if (botWantsSkill(bot, room, dangerAt, elapsedMs)) skillPresses.push(bot);
        }
      }
      const placementSet = new Set(bombPlacements);
      for (const player of room.players) {
        if (player.hp > 0 && this.activeCurseType(player, elapsedMs) === 'auto_bomb') placementSet.add(player);
      }
      const orderedPlacements = [...placementSet].sort((a, b) => a.playerId - b.playerId);
      // Only a successful placement starts a cooldown, using the match clock shared with the HUD.
      for (const player of orderedPlacements) {
        const isGhost = player.ghostMode === 'ghost';
        if (!isGhost && this.activeCurseType(player, elapsedMs) === 'no_bomb') continue;
        if (isGhost && !ghostBombReady(player, room)) continue;
        if (!isGhost && !canPlaceBomb(player)) continue;
        // Recheck in placement order: an earlier bomb may have closed another exit.
        if (isGhost && room.botControllers.has(player) && blocksTeammate(player, player.x, player.y, room)) continue;
        if (!room.combat.placeBomb(player, room.tick)) continue;
        const bomb = room.combat.bombs.get(player.y * this.map.width + player.x);
        if (room.combat.activeBombs.get(player.playerId) > START.bombs) countUse(room, player, 'bomb');
        if (bomb.range > this.startRange) countUse(room, player, 'range');
        if (bomb.pierce) countUse(room, player, 'pierce');
        if (player.fastFuse) countUse(room, player, 'fastFuse');
        this.recordPlayerEvent(room, isGhost ? 'ghost_bomb' : 'bomb', player,
          { bombId: bomb.bombId, x: player.x, y: player.y });
        if (isGhost) {
          player.lastGhostBombAtMs = elapsedMs;
          const readyTick = room.tick + Math.ceil(room.settings.ghostBombCooldownMs / TICK_MS);
          room.botControllers.get(player)?.planGhostBomb(readyTick);
          player.ghostChangedAtRevision = ++room.ghostRevision;
        }
      }
      bombThrows.sort((a, b) => a.playerId - b.playerId);
      for (const player of bombThrows) {
        if (player.hp > 0 && player.throwGlove && canPlaceBomb(player) && room.combat.throwBomb(player, room.tick, room.players)) {
          countUse(room, player, 'throwGlove');
        }
      }
      for (const player of detonations) {
        if (player.remote && room.combat.detonateOwn(player, room.tick)) countUse(room, player, 'remote');
      }
      const healthBefore = squadHealth(room.players);
      // Count hearts lost to disconnect knockouts before combat for simultaneous ranks.
      for (const [squadId, hp] of room.disconnectHealth) healthBefore.set(squadId, healthBefore.get(squadId) + hp);
      room.disconnectHealth.clear();
      while (room.collapseWaves[room.collapseWave]?.atMs <= elapsedMs) {
        const wave = room.collapseWaves[room.collapseWave++];
        for (const change of room.combat.collapse(wave.inset, room.tick, room.players, player => {
          this.recordPlayerEvent(room, 'knockout', player, { cause: 'collapse' });
        })) {
          tileChanges.set(change.y * this.map.width + change.x, change);
        }
      }
      // After the collapse, so a tile that just sank no longer heals; before blasts, so a heart can absorb one.
      this.heal(room, arrivals, elapsedMs);
      // After collapse and before combat.advance(), so erupting vents detonate bombs on intact vents this tick.
      this.triggerVentBombs(room, elapsedMs);
      // Class skills (#430) after bombs are placed and before blasts go off, so Hothead's blast and Pot's bounce go
      // off this tick. Hothead's cost is not a hit by anyone, so it only counts in the event log.
      for (const [player, event] of updateSkills(room, skillPresses, elapsedMs, (player, attribution, damage) => {
        this.recordPlayerEvent(room, 'hit', player, { ...attribution, damage, hp: player.hp, skill: 'self_destruct' });
        if (player.hp === 0) this.recordPlayerEvent(room, 'knockout', player, attribution);
      })) {
        this.recordPlayerEvent(room, 'skill', player, { skill: player.character, event });
      }
      // Combat resolves the attacker for each hit. Use the same attribution in the
      // scoreboard, hit feedback and knockout log, even if that attacker has since left.
      const hitsByAttacker = new Map();
      for (const change of room.combat.advance(room.tick, room.players, (player, source, damage, kickedOtherBomb, skill) => {
        const { ownerPlayerId: attackerId } = source;
        // A rival's class skill hit this player (#430): their client says so (skill_hit).
        if (skill && damage > 0 && player.playerId !== attackerId) {
          for (const client of room.members) {
            if (client.player !== player || !client.skillSnapshots) continue;
            (client.pendingSkillHits ??= []).push({ skill, attackerPlayerId: attackerId, hp: player.hp });
          }
        }
        if (damage > 0 && player.playerId !== attackerId) {
          const killed = player.hp === 0;
          const stats = room.combatStats.get(attackerId);
          if (stats) {
            stats.damage += damage;
            stats.kills += Number(killed);
            if (kickedOtherBomb) {
              // These are a subset of the personal totals. The spectator table only needs the totals.
              stats.kickedBombs ??= { kills: 0, damage: 0 };
              stats.kickedBombs.damage += damage;
              stats.kickedBombs.kills += Number(killed);
            }
            room.spectatorStatsRevision++;
          }
          recordCombatRow(room.combatReports.get(attackerId)?.targets, player.playerId, damage, killed);
          recordCombatRow(room.combatReports.get(player.playerId)?.sources, attackerId, damage, killed);
          if (!hitsByAttacker.has(attackerId)) hitsByAttacker.set(attackerId, new Map());
          hitsByAttacker.get(attackerId).set(player.playerId, player.hp);
        }
        const attacker = room.players[room.rosterSlots.get(attackerId)];
        const difficulty = room.botControllers.get(attacker)?.difficulty;
        const credit = difficulty ? { ...source, attackerDifficulty: difficulty } : source;
        this.recordPlayerEvent(room, 'hit', player, { ...credit, damage, hp: player.hp });
        if (player.hp === 0) this.recordPlayerEvent(room, 'knockout', player, credit);
      })) {
        tileChanges.set(change.y * this.map.width + change.x, change);
      }
      // The first active explosion was created this tick. Learn its lifetime from Combat, even in a
      // legacy room that might later resume with v9. This avoids computing bomb previews for v9.
      if (room.combat.explosions.length) room.explosionDurationMs ??= room.combat.explosions[0].endsAtMs - elapsedMs;
      // After bomb blasts, so bomb knockouts keep bomb attribution and at most one heart is lost per tick.
      this.applyVentDamage(room, elapsedMs);
      // After every kind of knockout this tick, so drops avoid this tick's blasts and collapsed tiles (#270).
      for (const change of this.dropPowerUps(room)) tileChanges.set(change.y * this.map.width + change.x, change);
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
      if (room.tick % TICK_RATE === 0) {
        const points = positions(room);
        if (points.length) this.recordEvent(room, 'positions', { points });
      }
      const lastSquad = health.size > 1 && survivingSquads === 1;
      if (lastSquad || survivingSquads === 0 || elapsedMs >= room.settings.matchDurationMs) {
        this.finish(room, health, lastSquad ? 'last_squad'
          : survivingSquads === 0 ? 'all_eliminated' : 'time_limit');
      }
      // Landing uses settled combat tiles and only runs while the match is still playing.
      updateBotGhosts(room, this.botRandom);
      for (const client of room.members) this.updateGhostAfterCombat(client);
      if (room.movement) this.settleMovementFlags(room);
      this.snapshot(room, room.members, { tileChanges: [...tileChanges.values()], hitsByAttacker });
    }
  }
  // Takes a knocked-out player's power-ups once per match (#270), where they fell, and puts the player, and so
  // their ghost, back to the start. Bombs already placed keep the range, pierce and fuse duration they had.
  // A disconnect knockout calls this at once, even between ticks, so a ghost resumed before the next tick never uses them.
  takePowerUps(room, player) {
    player.curse = null;
    if (player.droppedPowerUps) return;
    player.droppedPowerUps = true;
    const tiles = droppedPowerUps(player, { ...START, range: this.startRange });
    Object.assign(player, { maxBombs: START.bombs, blastRange: this.startRange, speed: START.speed, kick: START.kick,
      shield: START.shield, remote: START.remote, pierce: START.pierce, bombPass: START.bombPass, throwGlove: START.throwGlove,
      fastFuse: START.fastFuse });
    if (tiles.length) room.pendingDrops.push({ playerId: player.playerId, x: player.x, y: player.y, tiles });
  }
  // At the end of each tick: knocked-out players drop the power-ups they picked up, in playerId order (#270). This
  // covers bomb, collapse, vent and disconnect knockouts, including a leave or a timed-out grace between ticks.
  dropPowerUps(room) {
    for (const player of room.players) if (player.hp === 0) this.takePowerUps(room, player);
    const changes = [];
    for (const { x, y, tiles } of room.pendingDrops.sort((a, b) => a.playerId - b.playerId)) {
      changes.push(...room.combat.drop(x, y, tiles));
    }
    room.pendingDrops = [];
    return changes;
  }
  settleDisconnectedPlayer(client) {
    client.disconnectKnockoutAt = null;
    const { room, player } = client;
    if (room.phase !== 'playing') return;
    if (player.hp > 0) {
      const { squadId, hp } = player;
      room.disconnectHealth.set(squadId, (room.disconnectHealth.get(squadId) ?? 0) + hp);
      player.hp = 0;
      player.knockout = { cause: 'disconnect', tick: room.tick };
      this.recordPlayerEvent(room, 'knockout', player, { cause: 'disconnect' });
      this.takePowerUps(room, player);
    }
    // An explicit spectator choice survives a drop.
    if (player.ghostMode === 'spectating') return;
    if (!client.resumeToken || !ghostPlayOpen(room)) setGhostMode(client, 'spectating');
    else if (player.ghostMode !== 'ghost') becomeGhost(client);
  }
  disconnect(client, { voluntary = false } = {}) {
    // A clean leave can arrive after a socket error. Only the departing connection can release its seat.
    const ownsResumeSeat = client.resumeToken && this.resumeSeats.get(client.resumeToken) === client;
    if (!client.connected && (!voluntary || (!ownsResumeSeat && client.disconnectKnockoutAt === null))) return;
    const wasConnected = client.connected;
    client.connected = false;
    client.pending = null;
    client.inputQueue.clear();
    client.pendingGhostReturnTargetId = undefined;
    client.move = 'none';
    client.move2 = 'none';
    if (this.removeQueueEntry(client)) {
      this.drainMatchmakingQueue(this.now());
    }
    const room = client.room;
    if (!room) return;
    if (wasConnected) {
      client.disconnectedAt = this.now();
      const activity = room.activity?.get(client.player);
      if (activity) activity.idleMs = 0;
      this.recordPlayerEvent(room, 'leave', client.player, { voluntary, midMatch: room.phase === 'playing',
        resumable: !voluntary && Boolean(client.resumeToken) });
    }
    if (voluntary && client.resumeToken) {
      this.resumeSeats.delete(client.resumeToken);
      client.resumeToken = null;
    }
    if (room.phase === 'lobby') {
      room.members.delete(client);
      client.room = null;
      room.playerIds.delete(client.player.playerId);
      room.squads.get(client.player.squadId).delete(client);
      room.startRequested = false;
      if (!room.matchmaking) room.countdownEndsAt = null;
      room.lobbyDirty = true;
      // Readiness and broadcasts are reconsidered on the next tick. Removal
      // itself is synchronous, even when disconnect happens during a send.
    } else {
      const now = this.now();
      if (room.phase === 'playing' && client.player.hp > 0 && !voluntary) {
        client.disconnectKnockoutAt = now + DISCONNECT_GRACE_MS;
      } else this.settleDisconnectedPlayer(client);
      if (client.resumeToken) client.resumeUntil = now + RESUME_WINDOW_MS;
    }
    if (voluntary) room.members.delete(client);
    if (![...room.members].some(holdsSeat)) this.discardRoom(room);
  }
}
