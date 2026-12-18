// Class skills (#430). Each class (#378, the player's `character`) has one skill on Q. The rules are in
// shared/skill-rules.md and the design in docs/design/five-classes.md. Combat calls `skillHooks` while it resolves
// blasts; the game calls updateSkills() once a tick, after bombs are placed and before blasts go off.
import { directions } from './protocol.js';
import { tileCentre, UNITS_PER_TILE } from './geometry.js';
import { SLIDE_TICKS } from './power-ups.js';

export const SKILLS = Object.freeze({
  hothead: 'self_destruct', nugget: 'head_throw', pot: 'lid_down', mushy: 'parasite', magnet: 'catch',
});
// What a player's skill is doing, in snapshots. The order is the binary id, starting at 1.
export const SKILL_STATES = Object.freeze(['armed', 'flying', 'hidden', 'riding', 'holding']);
export const SELF_DESTRUCT_SHAPES = Object.freeze(['diamond', 'square', 'spread']);
// The spread shape grows one ring of tiles this often.
export const SPREAD_RING_MS = 80;
// How long a rider who drops off can't be hit.
export const DROP_OFF_INVULNERABILITY_MS = 1000;
// Ticks between two bombs that Magnet throws in one go.
const THROW_GAP_TICKS = 4;

// Defaults are the prototype's (docs/design/five-classes.md). Each entry is [default, min, max]; times in ms,
// distances in tiles. The admin API and page change them between matches.
const LIMITS = {
  selfDestructDelayMs: [500, 0, 3000],
  selfDestructRange: [3, 1, 4],
  selfDestructHearts: [1, 0, 3],
  selfDestructCooldownMs: [10_000, 1000, 60_000],
  headThrowDistance: [3, 1, 6],
  headThrowFlightMs: [200, 0, 1000],
  headThrowCooldownMs: [8000, 1000, 60_000],
  lidDownMs: [2000, 250, 5000],
  lidBounceRange: [4, 1, 7],
  lidDownCooldownMs: [8000, 1000, 60_000],
  lidDownMissCooldownMs: [3000, 0, 60_000],
  parasiteReach: [2, 1, 4],
  // How long a ride can last; 0, the default, rides until the host is hurt or Mushy gets off.
  parasiteMs: [0, 0, 30_000],
  parasiteCooldownMs: [10_000, 1000, 60_000],
  // How far a rival with Mushy on their head can see, in tiles from their own; 0 leaves their view alone (#430).
  parasiteViewTiles: [1, 0, 5],
  catchReach: [4, 1, 8],
  catchMax: [2, 1, 4],
  catchHoldMs: [3000, 500, 10_000],
  catchCooldownMs: [6000, 1000, 60_000],
};
export const SKILL_LIMITS = Object.freeze(Object.fromEntries(
  Object.entries(LIMITS).map(([key, [value, min, max]]) => [key, Object.freeze({ min, max, default: value })])));
export const DEFAULT_SKILL_SETTINGS = Object.freeze({
  ...Object.fromEntries(Object.entries(LIMITS).map(([key, [value]]) => [key, value])),
  selfDestructShape: 'diamond',
});

// Returns the current settings with `input`'s keys applied, frozen, or throws a RangeError naming the bad key.
export function normalizeSkillSettings(input, current = DEFAULT_SKILL_SETTINGS) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) throw new RangeError('skills must be an object');
  const next = { ...current };
  for (const [key, value] of Object.entries(input)) {
    if (key === 'selfDestructShape') {
      if (!SELF_DESTRUCT_SHAPES.includes(value)) throw new RangeError(`skills.${key} must be one of ${SELF_DESTRUCT_SHAPES.join(', ')}`);
    } else if (Object.hasOwn(LIMITS, key)) {
      const [, min, max] = LIMITS[key];
      if (!Number.isSafeInteger(value) || value < min || value > max) {
        throw new RangeError(`skills.${key} must be an integer in ${min}..${max}`);
      }
    } else {
      throw new RangeError(`Unknown skill setting: ${key}`);
    }
    next[key] = value;
  }
  return Object.freeze(next);
}

export function skillOf(player) {
  return SKILLS[player.character] ?? null;
}

// The skill fields every match player starts with.
export function resetSkill(player) {
  Object.assign(player, {
    skillReadyAtMs: 0, armedUntilMs: 0, flight: null, hiddenUntilMs: 0, lidHit: false, lidBounced: false,
    ride: null, riderId: 0, skillShield: false, held: [], heldUntilMs: 0, throwQueue: [], skillUses: 0,
  });
}

// Players who can't move: Pot in the pot, Nugget while the head flies and Mushy on someone's head.
export function isFrozen(player) {
  return Boolean(player.hiddenUntilMs || player.flight || player.ride);
}

// Pot in the pot can't place bombs. Mushy can, on the host's tile.
export function canPlaceBomb(player) {
  return !player.hiddenUntilMs && !player.flight;
}

function playerById(room, playerId) {
  const slot = room.rosterSlots.get(playerId);
  return slot === undefined ? null : room.players[slot];
}

// Blasts from skills can't hurt the player they protect: Hothead's own blast, Pot's bounce and the bombs Magnet threw.
// A rider can't be hit at all; the host takes the hit and the rider drops off.
export function createSkillHooks(room) {
  return {
    immune(player, bomb) {
      return Boolean(player.ride) || bomb.immunePlayerId === player.playerId || bomb.safePlayerId === player.playerId;
    },
    // Pot in the pot takes no damage, and the first blast to reach it bounces out (once per Lid down).
    absorb(player, bomb, elapsedMs) {
      if (player.hiddenUntilMs) {
        player.lidHit = true;
        if (!player.lidBounced) {
          player.lidBounced = true;
          const { lidBounceRange } = room.skillSettings;
          room.combat.extraBlasts.push({
            bombId: room.combat.nextBombId++, x: player.x, y: player.y, range: lidBounceRange, pierce: false,
            ownerPlayerId: player.playerId, ownerSquadId: player.squadId, immunePlayerId: player.playerId,
            detonateAtMs: elapsedMs, skill: 'lid_down',
          });
        }
        return true;
      }
      // A squadmate with Mushy on their head: the shield takes the hit.
      if (player.skillShield) {
        player.skillShield = false;
        player.invulnerableUntilMs = elapsedMs + DROP_OFF_INVULNERABILITY_MS;
        return true;
      }
      return false;
    },
    // A hit that hurts the host, or that their shield takes, knocks the rider off. Pot's lid taking it does not.
    afterHit(player, elapsedMs) {
      if (!player.riderId || player.hiddenUntilMs) return;
      const rider = playerById(room, player.riderId);
      if (rider) dropOff(room, rider, elapsedMs);
    },
  };
}

function countSkill(room, player) {
  player.skillUses++;
}

function startCooldown(room, player, elapsedMs, cooldownMs) {
  player.skillReadyAtMs = elapsedMs + cooldownMs;
}

function dropOff(room, rider, elapsedMs) {
  const host = rider.ride && playerById(room, rider.ride.hostId);
  if (host) {
    host.riderId = 0;
    host.skillShield = false;
  }
  rider.ride = null;
  if (rider.hp > 0) rider.invulnerableUntilMs = Math.max(rider.invulnerableUntilMs, elapsedMs + DROP_OFF_INVULNERABILITY_MS);
  startCooldown(room, rider, elapsedMs, room.skillSettings.parasiteCooldownMs);
}

// The tiles Hothead's blast covers from (x, y): a flood that walls stop and crates stop after breaking, out to
// `range` steps. Diamond and spread count steps up, down, left and right; square counts diagonal steps too.
// Returns the tiles with their ring (steps from the centre).
export function selfDestructArea(combat, x, y, range, shape) {
  const { width } = combat;
  const steps = shape === 'square'
    ? [[0, -1], [0, 1], [-1, 0], [1, 0], [-1, -1], [1, -1], [-1, 1], [1, 1]]
    : [[0, -1], [0, 1], [-1, 0], [1, 0]];
  const start = y * width + x;
  const ring = new Map([[start, 0]]);
  const frontier = [start];
  for (let index = 0; index < frontier.length; index++) {
    const tile = frontier[index];
    const r = ring.get(tile);
    if (r === range) continue;
    // A crate takes the blast but passes it no further.
    if (tile !== start && combat.tiles[tile] === '+') continue;
    const tx = tile % width, ty = Math.floor(tile / width);
    for (const [dx, dy] of steps) {
      const nx = tx + dx, ny = ty + dy;
      if (!combat.inBounds(nx, ny)) continue;
      const next = ny * width + nx;
      if (ring.has(next) || combat.tiles[next] === '#' || combat.tiles[next] === '~') continue;
      ring.set(next, r + 1);
      frontier.push(next);
    }
  }
  return ring;
}

function selfDestruct(room, player, elapsedMs, onSelfHit) {
  const settings = room.skillSettings;
  const { combat } = room;
  const ring = selfDestructArea(combat, player.x, player.y, settings.selfDestructRange, settings.selfDestructShape);
  const base = { x: player.x, y: player.y, range: 0, pierce: false, ownerPlayerId: player.playerId,
    ownerSquadId: player.squadId, immunePlayerId: player.playerId, skill: 'self_destruct' };
  let firstId = 0;
  if (settings.selfDestructShape === 'spread') {
    // One blast per ring, each a little later than the last.
    for (let r = 0; r <= settings.selfDestructRange; r++) {
      const cells = [...ring].filter(([, at]) => at === r).map(([tile]) => tile);
      if (!cells.length) break;
      const bombId = combat.nextBombId++;
      firstId ||= bombId;
      combat.extraBlasts.push({ ...base, bombId, cells, detonateAtMs: elapsedMs + r * SPREAD_RING_MS });
    }
  } else {
    firstId = combat.nextBombId++;
    combat.extraBlasts.push({ ...base, bombId: firstId, cells: [...ring.keys()], detonateAtMs: elapsedMs });
  }
  // The cost: hearts lost straight away, not a blast hit, so a shield or invulnerability doesn't stop it.
  const damage = Math.min(player.hp, settings.selfDestructHearts);
  if (damage > 0) {
    player.hp -= damage;
    const attribution = { cause: 'bomb', bombId: firstId, ownerPlayerId: player.playerId, ownerSquadId: player.squadId };
    if (player.hp === 0) {
      player.curse = null;
      player.knockout = { ...attribution, tick: room.tick };
    }
    onSelfHit?.(player, attribution, damage);
  }
}

// Where Nugget's head lands: `distance` tiles ahead over anything, or the next open tile beyond, or the nearest
// one before it. Null if there is nowhere to land.
export function headThrowLanding(combat, player, distance) {
  const [dx, dy] = directions[player.facing] ?? [0, 0];
  if (!dx && !dy) return null;
  const open = step => combat.isOpenFloor(player.x + step * dx, player.y + step * dy);
  for (let step = distance; combat.inBounds(player.x + step * dx, player.y + step * dy); step++) {
    if (combat.tiles[(player.y + step * dy) * combat.width + player.x + step * dx] === '~') break;
    if (open(step)) return { x: player.x + step * dx, y: player.y + step * dy };
    if (step >= distance * 2) break;
  }
  for (let step = distance - 1; step >= 1; step--) {
    if (open(step)) return { x: player.x + step * dx, y: player.y + step * dy };
  }
  return null;
}

// The nearest living player within reach for Mushy: not a ghost, not ridden, not riding.
function parasiteHost(room, mushy, reach) {
  let best = null, bestDistance = Infinity;
  for (const other of room.players) {
    if (other === mushy || other.hp === 0 || other.ghostMode === 'ghost' || other.riderId || other.ride) continue;
    const distance = Math.hypot(other.px - mushy.px, other.py - mushy.py);
    if (distance <= reach * UNITS_PER_TILE && distance < bestDistance) {
      best = other;
      bestDistance = distance;
    }
  }
  return best;
}

// Bombs on the map within reach of Magnet, nearest first, walls or not.
function catchableBombs(combat, magnet, reach, max) {
  return [...combat.bombs.entries()]
    .filter(([, bomb]) => !bomb.slide)
    .map(([tile, bomb]) => [tile, bomb, Math.hypot(bomb.x - magnet.x, bomb.y - magnet.y)])
    .filter(([, , distance]) => distance <= reach)
    .sort((a, b) => a[2] - b[2] || a[1].bombId - b[1].bombId)
    .slice(0, max);
}

// Puts a held bomb back on the map at (x, y) as Magnet's, with the fuse it had left. Returns whether it fit.
function putDown(room, magnet, held, x, y, elapsedMs) {
  const { combat } = room;
  if (!combat.isOpenFloor(x, y)) return false;
  const bomb = Object.assign(held.bomb, { x, y, ownerPlayerId: magnet.playerId, ownerSquadId: magnet.squadId,
    detonateAtMs: elapsedMs + held.fuseLeftMs, safePlayerId: magnet.playerId });
  delete bomb.slide;
  delete bomb.lastKicker;
  combat.bombs.set(y * combat.width + x, bomb);
  combat.activeBombs.set(magnet.playerId, (combat.activeBombs.get(magnet.playerId) ?? 0) + 1);
  return bomb;
}

// Magnet held on too long: the bombs drop at Magnet's feet, or on the nearest open tile, still ticking.
function dropHeld(room, magnet, elapsedMs) {
  for (const held of magnet.held) {
    for (const [dx, dy] of [[0, 0], [0, -1], [0, 1], [-1, 0], [1, 0], [-1, -1], [1, -1], [-1, 1], [1, 1]]) {
      if (putDown(room, magnet, held, magnet.x + dx, magnet.y + dy, elapsedMs)) break;
    }
  }
  magnet.held = [];
  magnet.heldUntilMs = 0;
}

// Throws the next held bomb: it lands on the tile ahead and slides on like a kicked bomb.
function throwNext(room, magnet, elapsedMs) {
  const held = magnet.throwQueue.shift();
  if (!held) return;
  const [dx, dy] = directions[magnet.facing] ?? [0, 1];
  const bomb = putDown(room, magnet, held, magnet.x + dx, magnet.y + dy, elapsedMs)
    || putDown(room, magnet, held, magnet.x, magnet.y, elapsedMs);
  if (bomb && (dx || dy)) {
    bomb.slide = { dx, dy, nextTick: room.tick + SLIDE_TICKS, kicker: { playerId: magnet.playerId, squadId: magnet.squadId } };
  }
  magnet.nextThrowTick = room.tick + THROW_GAP_TICKS;
}

function activate(room, player, elapsedMs, events) {
  const skill = skillOf(player);
  const settings = room.skillSettings;
  const { combat } = room;
  // A second press ends what a skill started.
  if (skill === 'lid_down' && player.hiddenUntilMs) return surface(room, player, elapsedMs);
  if (skill === 'parasite' && player.ride) return dropOff(room, player, elapsedMs);
  if (skill === 'catch' && player.held.length) {
    player.throwQueue = player.held;
    player.held = [];
    player.heldUntilMs = 0;
    throwNext(room, player, elapsedMs);
    events.push([player, 'throw']);
    return;
  }
  if (elapsedMs < player.skillReadyAtMs || player.armedUntilMs || player.flight) return;
  switch (skill) {
    case 'self_destruct':
      player.armedUntilMs = elapsedMs + settings.selfDestructDelayMs;
      startCooldown(room, player, elapsedMs, settings.selfDestructCooldownMs);
      break;
    case 'head_throw': {
      const landing = headThrowLanding(combat, player, settings.headThrowDistance);
      if (!landing) return;
      player.flight = { ...landing, landsAtMs: elapsedMs + settings.headThrowFlightMs };
      startCooldown(room, player, elapsedMs, settings.headThrowCooldownMs);
      break;
    }
    case 'lid_down':
      player.hiddenUntilMs = elapsedMs + settings.lidDownMs;
      player.lidHit = false;
      player.lidBounced = false;
      // The cooldown starts when Pot comes out.
      player.skillReadyAtMs = Infinity;
      break;
    case 'parasite': {
      const host = parasiteHost(room, player, settings.parasiteReach);
      if (!host) return;
      player.ride = { hostId: host.playerId, startedAtMs: elapsedMs,
        endsAtMs: settings.parasiteMs > 0 ? elapsedMs + settings.parasiteMs : Infinity };
      host.riderId = player.playerId;
      host.skillShield = host.squadId === player.squadId;
      player.px = host.px;
      player.py = host.py;
      player.x = host.x;
      player.y = host.y;
      player.skillReadyAtMs = Infinity;
      break;
    }
    case 'catch': {
      const caught = catchableBombs(combat, player, settings.catchReach, settings.catchMax);
      if (!caught.length) return;
      for (const [tile, bomb] of caught) {
        combat.removeBomb(tile);
        // Holding a bomb pauses its fuse.
        player.held.push({ bomb, fuseLeftMs: Math.max(1, bomb.detonateAtMs - elapsedMs) });
      }
      player.heldUntilMs = elapsedMs + settings.catchHoldMs;
      startCooldown(room, player, elapsedMs, settings.catchCooldownMs);
      break;
    }
    default:
      return;
  }
  countSkill(room, player);
  events.push([player, 'start']);
}

function surface(room, pot, elapsedMs) {
  pot.hiddenUntilMs = 0;
  const { lidDownCooldownMs, lidDownMissCooldownMs } = room.skillSettings;
  startCooldown(room, pot, elapsedMs, pot.lidHit ? lidDownCooldownMs : lidDownMissCooldownMs);
}

function clearSkill(room, player, elapsedMs) {
  if (player.ride) dropOff(room, player, elapsedMs);
  if (player.riderId) {
    const rider = playerById(room, player.riderId);
    if (rider) dropOff(room, rider, elapsedMs);
  }
  player.armedUntilMs = 0;
  player.flight = null;
  if (player.hiddenUntilMs) surface(room, player, elapsedMs);
  player.held = [];
  player.heldUntilMs = 0;
  player.throwQueue = [];
}

// Riders go where their host goes. Called after movement, so a riding Mushy's bomb lands on the host's tile.
export function syncRiders(room) {
  for (const player of room.players) {
    if (!player.ride) continue;
    const host = playerById(room, player.ride.hostId);
    if (!host) continue;
    player.px = host.px;
    player.py = host.py;
    player.x = host.x;
    player.y = host.y;
    player.facing = host.facing;
  }
}

// One tick of skills: presses first, in playerId order, then timers. `presses` are the players who pressed Q.
// onSelfHit(player, attribution, damage) reports the hearts Hothead's blast costs. Returns [player, event] pairs.
export function updateSkills(room, presses, elapsedMs, onSelfHit) {
  const events = [];
  const pressed = new Set(presses);
  for (const player of room.players) {
    if (player.hp === 0 || player.ghostMode === 'ghost') {
      if (player.armedUntilMs || player.flight || player.hiddenUntilMs || player.ride || player.riderId ||
          player.held.length || player.throwQueue.length) {
        clearSkill(room, player, elapsedMs);
      }
      continue;
    }
    if (pressed.has(player)) activate(room, player, elapsedMs, events);
  }
  for (const player of room.players) {
    if (player.hp === 0) continue;
    if (player.armedUntilMs && player.armedUntilMs <= elapsedMs) {
      player.armedUntilMs = 0;
      selfDestruct(room, player, elapsedMs, onSelfHit);
      events.push([player, 'blast']);
    }
    if (player.flight && player.flight.landsAtMs <= elapsedMs) {
      const { x, y } = player.flight;
      player.flight = null;
      player.x = x;
      player.y = y;
      player.px = tileCentre(x);
      player.py = tileCentre(y);
    }
    if (player.hiddenUntilMs && player.hiddenUntilMs <= elapsedMs) surface(room, player, elapsedMs);
    if (player.ride && player.ride.endsAtMs <= elapsedMs) dropOff(room, player, elapsedMs);
    if (player.held.length && player.heldUntilMs <= elapsedMs) dropHeld(room, player, elapsedMs);
    if (player.throwQueue.length && room.tick >= (player.nextThrowTick ?? 0)) throwNext(room, player, elapsedMs);
  }
  syncRiders(room);
  return events;
}

// A player's skill in a snapshot, or null when it is ready and idle. readyInMs counts down the cooldown.
export function skillSnapshot(player, elapsedMs, room) {
  if (!skillOf(player) || player.hp === 0) return null;
  let state = null, stateMs = 0;
  const extra = {};
  if (player.armedUntilMs) {
    state = 'armed';
    stateMs = player.armedUntilMs - elapsedMs;
  } else if (player.flight) {
    state = 'flying';
    stateMs = player.flight.landsAtMs - elapsedMs;
    extra.x = player.flight.x;
    extra.y = player.flight.y;
  } else if (player.hiddenUntilMs) {
    state = 'hidden';
    stateMs = player.hiddenUntilMs - elapsedMs;
  } else if (player.ride) {
    state = 'riding';
    // 0 when the ride has no time limit.
    stateMs = Number.isFinite(player.ride.endsAtMs) ? Math.max(1, player.ride.endsAtMs - elapsedMs) : 0;
    extra.hostPlayerId = player.ride.hostId;
  } else if (player.held.length) {
    state = 'holding';
    stateMs = player.heldUntilMs - elapsedMs;
    extra.held = player.held.length;
  }
  const readyInMs = Number.isFinite(player.skillReadyAtMs) ? Math.max(0, player.skillReadyAtMs - elapsedMs) : 0;
  if (!state && !readyInMs && !player.skillShield) return null;
  return {
    readyInMs: Math.min(0xffff, readyInMs),
    ...(state && { state, stateMs: Math.min(0xffff, Math.max(0, stateMs)), ...extra }),
    ...(player.skillShield && { shield: true }),
  };
}

// Whether a player's centre tile is inside the blast an armed Hothead would set off now (for bots to run from).
export function armedDanger(room) {
  const danger = new Set();
  for (const player of room.players) {
    if (!player.armedUntilMs || player.hp === 0) continue;
    const { selfDestructRange, selfDestructShape } = room.skillSettings;
    for (const tile of selfDestructArea(room.combat, player.x, player.y, selfDestructRange + 1, selfDestructShape).keys()) {
      danger.add(tile);
    }
  }
  return danger;
}


// Whether a bot presses Q this tick (#430). `dangerAt(x, y)` is the bots' forecast: the tick a blast reaches the tile.
// Bots use a skill to get out of danger or when it is plainly worth it, never in a way that could leave them stuck:
// every busy state ends on its own (Lid down times out, a riding bot gets off, held bombs drop, a flight lands).
const BOT_RIDE_MS = 4000;

export function botWantsSkill(bot, room, dangerAt, elapsedMs) {
  if (bot.hp === 0 || bot.ghostMode === 'ghost') return false;
  const settings = room.skillSettings;
  const skill = skillOf(bot);
  // Magnet throws what it holds at once: the throw goes the way it faces, away from where it was heading into.
  if (skill === 'catch' && bot.held.length) return true;
  // A riding bot gets off after a while, so it never rides anyone for the rest of the match.
  if (skill === 'parasite' && bot.ride) return elapsedMs - bot.ride.startedAtMs >= BOT_RIDE_MS;
  if (elapsedMs < bot.skillReadyAtMs || bot.armedUntilMs || bot.flight || bot.hiddenUntilMs || bot.ride) return false;
  const soon = tile => {
    const at = dangerAt(tile % room.combat.width, Math.floor(tile / room.combat.width));
    return at !== undefined && at - room.tick <= 8;
  };
  const here = bot.y * room.combat.width + bot.x;
  const rivalsNear = room.players.filter(other => other.hp > 0 && other.squadId !== bot.squadId &&
    other.ghostMode !== 'ghost' && Math.max(Math.abs(other.x - bot.x), Math.abs(other.y - bot.y)) <= 2).length;
  switch (skill) {
    // Enough hearts to pay for it, and two rivals to hit, or one on its last heart.
    case 'self_destruct': return bot.hp > settings.selfDestructHearts && (rivalsNear >= 2 || room.players.some(other =>
      other.hp === 1 && other.squadId !== bot.squadId && other.ghostMode !== 'ghost' &&
      Math.max(Math.abs(other.x - bot.x), Math.abs(other.y - bot.y)) <= 2));
    case 'lid_down': return soon(here);
    case 'head_throw': {
      if (!soon(here)) return false;
      const landing = headThrowLanding(room.combat, bot, settings.headThrowDistance);
      return Boolean(landing) && !soon(landing.y * room.combat.width + landing.x);
    }
    case 'parasite': return soon(here) && Boolean(parasiteHost(room, bot, settings.parasiteReach));
    // A rival's bomb about to go off near Magnet.
    case 'catch': return catchableBombs(room.combat, bot, settings.catchReach, settings.catchMax)
      .some(([tile, bomb]) => bomb.ownerPlayerId !== bot.playerId && soon(tile));
    default: return false;
  }
}
