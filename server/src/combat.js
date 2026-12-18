import { directions } from './protocol.js';
import {
  colliderTiles, DEFAULT_COLLIDER_RADIUS, DEFAULT_HURT_RADIUS, hurtTiles, tileOf, UNITS_PER_TILE,
} from './geometry.js';
import {
  POWER_UPS, applyPowerUp, DEFAULT_ENABLED_POWER_UPS, hasEnabledPowerUps, isPowerUp, pickPowerUp, SLIDE_TICKS, START, THROW_DISTANCE,
} from './power-ups.js';
import { regionOfRole } from './zones.js';

export const FUSE_MS = 2000;
export const FAST_FUSE_MS = 1200;
export const INVULNERABILITY_MS = 1000;
const EXPLOSION_DURATION_MS = 650;
export const MAX_HEARTS = 3;
export const ISLAND_INSET_SCALE = 87;
const ISLAND_MAP_SIZE = 100;
// The last standard island wave, which symmetricFinal clips to the central arena.
const ISLAND_FINAL_INSET = 45;

const blastDirections = [directions.up, directions.down, directions.left, directions.right];
// How far from a knocked-out player their power-ups can land (#270).
export const DROP_RADIUS = 2;
// Offsets within DROP_RADIUS steps (Manhattan distance), nearest first, then top to bottom, left to right.
const DROP_OFFSETS = [];
for (let dy = -DROP_RADIUS; dy <= DROP_RADIUS; dy++) {
  for (let dx = -DROP_RADIUS; dx <= DROP_RADIUS; dx++) {
    if (Math.abs(dx) + Math.abs(dy) <= DROP_RADIUS) DROP_OFFSETS.push([dx, dy]);
  }
}
DROP_OFFSETS.sort(([ax, ay], [bx, by]) => Math.abs(ax) + Math.abs(ay) - Math.abs(bx) - Math.abs(by) || ay - by || ax - bx);

// Exact integer squared Euclidean distance from exterior ocean ('#' connected to map borders).
// Matches CollapseWarningView.build_island_dist_sq() bit-for-bit using pure integer arithmetic.
// Returns null if no exterior ocean is present so non-island layouts fall back to rectangular collapse.
export function buildIslandDistSq(width, height, tiles) {
  const size = width * height;
  const ocean = new Uint8Array(size);
  const queue = [];
  for (let x = 0; x < width; x++) {
    if (tiles[x] === '#') { ocean[x] = 1; queue.push(x); }
    const bottom = (height - 1) * width + x;
    if (tiles[bottom] === '#' && !ocean[bottom]) { ocean[bottom] = 1; queue.push(bottom); }
  }
  for (let y = 1; y < height - 1; y++) {
    const left = y * width;
    if (tiles[left] === '#' && !ocean[left]) { ocean[left] = 1; queue.push(left); }
    const right = left + width - 1;
    if (tiles[right] === '#' && !ocean[right]) { ocean[right] = 1; queue.push(right); }
  }
  if (queue.length === 0) return null;
  for (let head = 0; head < queue.length; head++) {
    const idx = queue[head];
    const x = idx % width;
    const y = Math.floor(idx / width);
    for (const [dx, dy] of blastDirections) {
      const nx = x + dx;
      const ny = y + dy;
      if (nx < 0 || ny < 0 || nx >= width || ny >= height) continue;
      const ni = ny * width + nx;
      if (!ocean[ni] && tiles[ni] === '#') {
        ocean[ni] = 1;
        queue.push(ni);
      }
    }
  }

  const inf = width + height;
  const g = new Int32Array(size);
  for (let x = 0; x < width; x++) {
    g[x] = ocean[x] ? 0 : inf;
    for (let y = 1; y < height; y++) {
      const idx = y * width + x;
      g[idx] = ocean[idx] ? 0 : g[idx - width] + 1;
    }
    for (let y = height - 2; y >= 0; y--) {
      const idx = y * width + x;
      const below = g[idx + width] + 1;
      if (below < g[idx]) g[idx] = below;
    }
  }

  const distSq = new Int32Array(size);
  const s = new Int32Array(width);
  const t = new Int32Array(width);
  for (let y = 0; y < height; y++) {
    const row = y * width;
    let k = 0;
    s[0] = 0;
    t[0] = 0;
    for (let u = 1; u < width; u++) {
      const gu = g[row + u];
      while (k >= 0) {
        const i = s[k];
        const gi = g[row + i];
        const tk = t[k];
        if ((tk - i) * (tk - i) + gi * gi > (tk - u) * (tk - u) + gu * gu) k--;
        else break;
      }
      if (k < 0) {
        k = 0;
        s[0] = u;
        t[0] = 0;
      } else {
        const i = s[k];
        const gi = g[row + i];
        const wsep = 1 + Math.floor((u * u - i * i + gu * gu - gi * gi) / (2 * (u - i)));
        if (wsep < width) {
          k++;
          s[k] = u;
          t[k] = wsep;
        }
      }
    }
    for (let u = width - 1; u >= 0; u--) {
      const i = s[k];
      const gi = g[row + i];
      distSq[row + u] = (u - i) * (u - i) + gi * gi;
      if (u === t[k]) k--;
    }
  }
  return distSq;
}

// Returns a 0/1 mask of island land tiles that remain safe after a wave at `inset`.
// Prunes any walkable/breakable pockets (and detached solid walls) cut off from the map anchor
// by static '#' walls and collapsed tiles. Matches CollapseWarningView.build_island_safe_mask().
export function buildIslandSafeMask(width, height, solid, distSq, inset, symmetricFinal = false, anchor) {
  const size = width * height;
  const thresholdSq = (inset * ISLAND_INSET_SCALE) * (inset * ISLAND_INSET_SCALE);
  const provSafe = new Uint8Array(size);
  if (symmetricFinal && inset === ISLAND_FINAL_INSET && width === ISLAND_MAP_SIZE && height === ISLAND_MAP_SIZE) {
    // Wave 9: cut 5+4+3+2+1 cells off each corner of the central 16 by 16.
    for (let y = 42; y <= 57; y++) {
      const cut = Math.max(0, 47 - y, y - 52);
      provSafe.fill(1, y * width + 42 + cut, y * width + 58 - cut);
    }
  } else {
    for (let i = 0; i < size; i++) {
      if (distSq[i] > 0 && distSq[i] * 10000 > thresholdSq) provSafe[i] = 1;
    }
  }
  const safe = new Uint8Array(size);
  const center = anchor ?? (height >> 1) * width + (width >> 1);
  const queue = [];
  if (provSafe[center] && !solid[center]) {
    safe[center] = 1;
    queue.push(center);
  }
  for (let head = 0; head < queue.length; head++) {
    const idx = queue[head];
    const x = idx % width;
    const y = Math.floor(idx / width);
    for (const [dx, dy] of blastDirections) {
      const nx = x + dx;
      const ny = y + dy;
      if (nx < 0 || ny < 0 || nx >= width || ny >= height) continue;
      const ni = ny * width + nx;
      if (!safe[ni] && provSafe[ni] && !solid[ni]) {
        safe[ni] = 1;
        queue.push(ni);
      }
    }
  }
  // Keep provisionally safe solid walls connected to safe walkable tiles; fold isolated rock nubs into the wave.
  const wallQueue = [];
  for (let i = 0; i < size; i++) {
    if (!provSafe[i] || !solid[i]) continue;
    const x = i % width;
    const y = Math.floor(i / width);
    for (const [dx, dy] of blastDirections) {
      const nx = x + dx;
      const ny = y + dy;
      if (nx >= 0 && ny >= 0 && nx < width && ny < height && safe[ny * width + nx] && !solid[ny * width + nx]) {
        safe[i] = 1;
        wallQueue.push(i);
        break;
      }
    }
  }
  for (let head = 0; head < wallQueue.length; head++) {
    const idx = wallQueue[head];
    const x = idx % width;
    const y = Math.floor(idx / width);
    for (const [dx, dy] of blastDirections) {
      const nx = x + dx;
      const ny = y + dy;
      if (nx < 0 || ny < 0 || nx >= width || ny >= height) continue;
      const ni = ny * width + nx;
      if (!safe[ni] && provSafe[ni] && solid[ni]) {
        safe[ni] = 1;
        wallQueue.push(ni);
      }
    }
  }
  return safe;
}

// The standard island waves (shared/protocol-v0.md), plus inset 0 for the starting land. Their masks are built once
// per map and process, not at match start or on the tick a wave first needs one (#446).
export const ISLAND_COLLAPSE_INSETS = Object.freeze([0, 5, 10, 15, 20, 25, 30, 35, 40, 45]);
// Island tiles string -> the read-only collapse geometry built from it. Combat never writes to these arrays.
const ISLAND_COLLAPSE_CACHE = new Map();

// The read-only coastline collapse geometry for an island map: distance from the ocean, the starting '#' walls, and per
// standard inset the safe-land mask and the land tiles that a wave at that inset sinks, in ascending tile order.
// Returns null for maps that collapse as a rectangle. Builds both the symmetric and the legacy final wave on first use.
export function islandCollapseGeometry({ width, height, tiles, name }, symmetricFinal = false, anchor) {
  if (name !== 'island' || width !== ISLAND_MAP_SIZE || height !== ISLAND_MAP_SIZE) return null;
  const raw = typeof tiles === 'string' ? tiles : Array.from(tiles).join('');
  const key = anchor === undefined ? raw : `${anchor}:${raw}`;
  let entry = ISLAND_COLLAPSE_CACHE.get(key);
  if (entry === undefined) {
    entry = buildIslandCollapseGeometry(width, height, raw, anchor);
    ISLAND_COLLAPSE_CACHE.set(key, entry);
  }
  return entry && (symmetricFinal ? entry.symmetric : entry.legacy);
}

function buildIslandCollapseGeometry(width, height, tiles, anchor) {
  const distSq = buildIslandDistSq(width, height, tiles);
  if (!distSq) return null;
  const initialSolid = Uint8Array.from(tiles, tile => (tile === '#' ? 1 : 0));
  const variant = (symmetricFinal, shared) => {
    const safeMasks = new Map();
    const waveTiles = new Map();
    for (const inset of ISLAND_COLLAPSE_INSETS) {
      // Only the last wave differs between the two variants.
      if (shared && inset !== ISLAND_FINAL_INSET) {
        safeMasks.set(inset, shared.safeMasks.get(inset));
        waveTiles.set(inset, shared.waveTiles.get(inset));
        continue;
      }
      const mask = buildIslandSafeMask(width, height, initialSolid, distSq, inset, symmetricFinal, anchor);
      safeMasks.set(inset, mask);
      const sunk = [];
      for (let i = 0; i < mask.length; i++) {
        if (distSq[i] > 0 && mask[i] === 0) sunk.push(i);
      }
      waveTiles.set(inset, Int32Array.from(sunk));
    }
    return { distSq, initialSolid, safeMasks, waveTiles };
  };
  const legacy = variant(false, null);
  return { legacy, symmetric: variant(true, legacy) };
}

// Where a player is (#362). A server player has a position (px, py) in units and its centre tile (x, y): with free
// movement x = tileOf(px), on the grid px = x * 240. Where the two disagree, x and y win, so code and tests that move a
// player by setting only x and y, such as `{ ...player, x, y }`, still act on that tile. A player with only px and py
// works too.
function playerUnits({ px, py, x, y }) {
  return { px: unitsOn(px, x), py: unitsOn(py, y) };
}

function unitsOn(units, tile) {
  if (units === undefined) return tile * UNITS_PER_TILE;
  return tile === undefined || tileOf(units) === tile ? units : tile * UNITS_PER_TILE;
}

// The player's centre tile: the tile their bomb goes on, that they pick up from and that a collapse knocks them out on.
function playerTile({ px, py, x, y }) {
  return { x: x ?? tileOf(px), y: y ?? tileOf(py) };
}

export class Combat {
  constructor({ width, height, tiles, name }, tickMs, { layout, zoneSchedule = [], coastlineCollapse = false, symmetricFinal = false, powerUpShare = 0,
    enabledPowerUps = DEFAULT_ENABLED_POWER_UPS, random = Math.random, fuseMs = FUSE_MS,
    fastFuseMs = Math.min(FAST_FUSE_MS, fuseMs), defaultRange = START.range, finalStageMs = Infinity,
    colliderRadius = DEFAULT_COLLIDER_RADIUS, hurtRadius = DEFAULT_HURT_RADIUS } = {}) {
    // How long a fuse burns (normally and with Fast Fuse), and the blast range of a player with no blastRange of their own.
    this.fuseMs = fuseMs;
    this.fastFuseMs = fastFuseMs;
    this.defaultRange = defaultRange;
    this.finalStageMs = finalStageMs;
    // Half-width of the square movement collider (match_start.movement.colliderRadius) for blocking sliding/thrown bombs.
    this.colliderRadius = colliderRadius;
    // Half-width of the hurtbox that blasts and erupting vents hit (match_start.movement.hurtRadius); 0 means the centre
    // tile only. On the grid every player stands on a tile centre, where every allowed value (0-120) hits that tile alone.
    this.hurtRadius = hurtRadius;
    this.width = width;
    this.height = height;
    this.tiles = Array.from(tiles);
    // Breakable walls that hide a power-up: tile index to its tile character (#145).
    this.hiddenPowerUps = new Map();
    const isIslandProgressive = name === 'island' && width === ISLAND_MAP_SIZE && height === ISLAND_MAP_SIZE &&
      powerUpShare > 0 && hasEnabledPowerUps(enabledPowerUps);
    if (isIslandProgressive) {
      const pool = chars => Object.fromEntries(
        Object.entries(POWER_UPS).map(([c, k]) => [k, chars.includes(c) && enabledPowerUps[k] !== false])
      );
      const fallback = pool('brskphdxtwfc');
      const noHealFallback = pool('brskpdxtwfc');
      const pools = [
        pool('brs'),
        pool('brskphfc'),
        pool('brskphdxtwfc'),
        pool('brskpdxtwfc'),
        pool('dxtw'),
        pool('kfdxw'),
      ];
      const pick = (preferred, elapsedMs) => {
        const allowHeal = elapsedMs < this.finalStageMs;
        const active = allowHeal ? preferred : { ...preferred, heal: false };
        return pickPowerUp(random(), hasEnabledPowerUps(active) ? active : (allowHeal ? fallback : noHealFallback)) ?? '.';
      };
      const [earlyAtMs, midAtMs, centerAtMs] = zoneSchedule.length >= 4
        ? [zoneSchedule[0].openMs, zoneSchedule[1].openMs, zoneSchedule[3].openMs]
        : [25_000, 79_000, 118_000];
      const centerCaches = new Set([4249, 4957, 5750, 5042]);
      const midCaches = new Set([2257, 3044, 6772, 5968, 6023, 5430]);
      const shares = [1, 0.32 / 0.15, 0.40 / 0.15, 0.45 / 0.15].map(m => Math.min(1, powerUpShare * m));
      this.progressiveLoot = (tile, elapsedMs) => {
        if (centerCaches.has(tile) && elapsedMs >= centerAtMs) return pick(pools[4], elapsedMs);
        if (midCaches.has(tile) && elapsedMs >= earlyAtMs) return pick(pools[5], elapsedMs);
        const stage = elapsedMs < earlyAtMs ? 0 : elapsedMs < midAtMs ? 1 : elapsedMs < centerAtMs ? 2 : 3;
        if (random() >= shares[stage]) return '.';
        const stagePool = elapsedMs >= this.finalStageMs ? pools[3] : pools[Math.min(stage, 2)];
        return pick(stagePool, elapsedMs);
      };
    } else if (powerUpShare > 0 && hasEnabledPowerUps(enabledPowerUps)) {
      this.tiles.forEach((tile, index) => {
        if (tile === '+' && random() < powerUpShare) {
          const picked = pickPowerUp(random(), enabledPowerUps);
          if (picked) this.hiddenPowerUps.set(index, picked);
        }
      });
    }
    this.layout = layout;
    this.lockedZones = [...zoneSchedule];
    // Temporary walls must neither extend the ocean nor split the coastline flood fill.
    const staticTiles = zoneSchedule.length ? [...this.tiles] : this.tiles;
    for (const group of zoneSchedule) for (const i of group.tiles) staticTiles[i] = '.';
    // Shared, read-only island geometry: built once per process, so neither match start nor a wave rebuilds it (#446).
    const island = coastlineCollapse
      ? islandCollapseGeometry({ width, height, tiles: staticTiles, name }, symmetricFinal, layout?.anchor)
      : null;
    this.islandDistSq = island?.distSq ?? null;
    this.initialSolid = island?.initialSolid ?? null;
    this.symmetricFinal = Boolean(island && symmetricFinal);
    // Masks for other insets are built on first use and kept by this match only.
    this.safeMasks = new Map(island?.safeMasks);
    this.waveTiles = island?.waveTiles ?? null;
    this.tickMs = tickMs;
    this.bombs = new Map();
    // Player ID to the number of that player's bombs on the map.
    this.activeBombs = new Map();
    this.explosions = [];
    this.nextBombId = 1;
    // Blasts that are not bombs on the map (#430): Hothead's Self-destruct and Pot's bounce. Each is like a bomb record
    // with `detonateAtMs`, and may list its own `cells` (tile indexes) instead of a range. They go off in advance().
    this.extraBlasts = [];
    // Skill rules for hits (#430), from skills.js createSkillHooks(): immune(player, bomb), absorb(player, bomb, elapsedMs)
    // and afterHit(player, elapsedMs). Null when the match has no skills.
    this.skillHooks = null;
  }

  inBounds(x, y) {
    return x >= 0 && x < this.width && y >= 0 && y < this.height;
  }

  // Floor, with or without a power-up on it.
  isFloor(tile) {
    return this.tiles[tile] === '.' || isPowerUp(this.tiles[tile]);
  }

  isOpenFloor(x, y) {
    if (!this.inBounds(x, y)) return false;
    const tile = y * this.width + x;
    return this.isFloor(tile) && !this.bombs.has(tile);
  }

  // Whether a player may step onto (x, y). Bomb Pass lets living players cross tiles that hold a bomb (#318).
  canEnter(x, y, bombPass = false) {
    if (!this.inBounds(x, y)) return false;
    const tile = y * this.width + x;
    return this.isFloor(tile) && (bombPass || !this.bombs.has(tile));
  }

  // Whether a player may place another bomb: each has `maxBombs` at a time, one to start with.
  hasBombLeft(player) {
    return (this.activeBombs.get(player.playerId) ?? 0) < (player.maxBombs ?? START.bombs);
  }

  // Fuse duration for a bomb placed by player (#320).
  fuseFor(player) {
    return player?.fastFuse ? this.fastFuseMs : this.fuseMs;
  }

  // Places a bomb on the player's centre tile. It fails if that tile already holds one, even when the player overlaps
  // an open neighbour: a bomb never moves to another tile (#362).
  placeBomb(player, tick) {
    const { x, y } = playerTile(player);
    if (!this.hasBombLeft(player) || !this.isOpenFloor(x, y)) return false;
    const tile = y * this.width + x;
    const finalStage = tick * this.tickMs >= this.finalStageMs;
    const fuseMs = finalStage ? this.fastFuseMs : this.fuseFor(player);
    const baseRange = player.blastRange ?? this.defaultRange;
    this.bombs.set(tile, {
      bombId: this.nextBombId++, x, y, ownerPlayerId: player.playerId, ownerSquadId: player.squadId,
      range: finalStage ? Math.max(3, baseRange) : baseRange, pierce: Boolean(player.pierce),
      fuseMs, detonateAtMs: tick * this.tickMs + fuseMs
    });
    this.activeBombs.set(player.playerId, (this.activeBombs.get(player.playerId) ?? 0) + 1);
    return true;
  }

  // The remote power-up: sets all of a player's bombs to go off on this tick. Returns how many there were.
  detonateOwn(player, tick) {
    let count = 0;
    for (const bomb of this.bombs.values()) {
      if (bomb.ownerPlayerId !== player.playerId) continue;
      bomb.detonateAtMs = Math.min(bomb.detonateAtMs, tick * this.tickMs);
      count++;
    }
    return count;
  }

  removeBomb(tile) {
    const bomb = this.bombs.get(tile);
    if (!bomb) return;
    this.bombs.delete(tile);
    const left = this.activeBombs.get(bomb.ownerPlayerId) - 1;
    if (left > 0) this.activeBombs.set(bomb.ownerPlayerId, left);
    else this.activeBombs.delete(bomb.ownerPlayerId);
    return bomb;
  }

  // Starts a bomb sliding away from an eligible player who walks into it.
  kickBomb(x, y, [dx, dy], tick, { playerId, squadId }, onFirstStep) {
    // Without this a step past the left or right edge would wrap to the next row (#234 review).
    if (!this.inBounds(x, y)) return false;
    const bomb = this.bombs.get(y * this.width + x);
    if (!bomb || bomb.slide) return false;
    bomb.slide = { dx, dy, nextTick: tick + SLIDE_TICKS, kicker: { playerId, squadId }, onFirstStep };
    return true;
  }

  // Tiles that stop sliding and thrown bombs: up to four tiles per living player's collider (#362) and,
  // on the grid, the tile a stepping player is still leaving. Free movement has no steps, so it never sets stepEndsAtTick.
  occupiedTiles(tick, players) {
    const occupied = new Set();
    for (const player of players) {
      if (player.hp > 0) {
        const { px, py } = playerUnits(player);
        for (const { x, y } of colliderTiles(px, py, this.colliderRadius)) {
          if (this.inBounds(x, y)) occupied.add(y * this.width + x);
        }
        if (player.stepEndsAtTick > tick) occupied.add(player.stepFromTile);
      }
    }
    return occupied;
  }

  // Moves sliding bombs one tile through open floor. Living players block the path, and keep a bomb they overlap.
  slideBombs(tick, players) {
    let occupied = null;
    for (const bomb of [...this.bombs.values()].sort((a, b) => a.bombId - b.bombId)) {
      if (!bomb.slide || bomb.slide.nextTick > tick) continue;
      // Built for the first bomb due this tick, so most ticks skip it. Players stand still meanwhile, so one set serves all.
      occupied ??= this.occupiedTiles(tick, players);
      const fromTile = bomb.y * this.width + bomb.x;
      const x = bomb.x + bomb.slide.dx, y = bomb.y + bomb.slide.dy;
      const tile = y * this.width + x;
      if (occupied.has(fromTile) || occupied.has(tile) || !this.isOpenFloor(x, y)) {
        delete bomb.slide;
        continue;
      }
      this.bombs.delete(fromTile);
      Object.assign(bomb, { x, y });
      // Award credit once the bomb actually moves. A blocked attempt or detonation
      // before the first slide step leaves the previous attacker in place.
      bomb.lastKicker = bomb.slide.kicker;
      this.bombs.set(tile, bomb);
      if (bomb.slide.onFirstStep) {
        bomb.slide.onFirstStep();
        delete bomb.slide.onFirstStep;
      }
      bomb.slide.nextTick = tick + SLIDE_TICKS;
    }
  }

  // Lobs a resting bomb on the player's centre tile, or else the one next to it in their facing direction (#319).
  // Passes over walls, bombs and players; bounces forward 1 tile at a time if the landing tile is blocked,
  // stopping safely before map bounds or collapsed '~' tiles. Keeps fuse, owner, range and pierce.
  throwBomb(player, tick, players = []) {
    if (player.hp === 0) return false;
    const delta = directions[player.facing];
    if (!delta || (delta[0] === 0 && delta[1] === 0)) return false;
    const [dx, dy] = delta;

    const centre = playerTile(player);
    let fromX = centre.x, fromY = centre.y;
    let fromTile = fromY * this.width + fromX;
    let bomb = this.bombs.get(fromTile);
    if (!bomb || bomb.slide) {
      fromX = centre.x + dx;
      fromY = centre.y + dy;
      if (!this.inBounds(fromX, fromY)) return false;
      fromTile = fromY * this.width + fromX;
      bomb = this.bombs.get(fromTile);
      if (!bomb || bomb.slide) return false;
    }

    let maxStep = 0;
    while (true) {
      const nextX = fromX + (maxStep + 1) * dx;
      const nextY = fromY + (maxStep + 1) * dy;
      const index = nextY * this.width + nextX;
      if (!this.inBounds(nextX, nextY) || this.tiles[index] === '~' || !this.zoneReachable(player, index)) break;
      maxStep++;
    }
    if (maxStep === 0) return false;

    const occupied = this.occupiedTiles(tick, players);
    const canLand = step => {
      const x = fromX + step * dx;
      const y = fromY + step * dy;
      return this.isOpenFloor(x, y) && !occupied.has(y * this.width + x);
    };

    const initialStep = Math.min(THROW_DISTANCE, maxStep);
    let landStep = 0;
    for (let step = initialStep; step <= maxStep; step++) {
      if (canLand(step)) {
        landStep = step;
        break;
      }
    }
    if (landStep === 0) {
      for (let step = initialStep - 1; step >= 1; step--) {
        if (canLand(step)) {
          landStep = step;
          break;
        }
      }
    }
    if (landStep === 0) return false;

    const x = fromX + landStep * dx;
    const y = fromY + landStep * dy;
    const landTile = y * this.width + x;
    this.bombs.delete(fromTile);
    Object.assign(bomb, { x, y });
    this.bombs.set(landTile, bomb);
    return true;
  }

  // Gives a player the power-up on their centre tile. Returns the tile change, or null.
  collect(player, maxHearts, isBot = false, options = {}) {
    const { x, y } = playerTile(player);
    const tile = y * this.width + x;
    const powerUp = this.tiles[tile];
    if (!isPowerUp(powerUp) || !applyPowerUp(player, powerUp, maxHearts, isBot, options)) return null;
    this.tiles[tile] = '.';
    return { x, y, tile: '.' };
  }

  // Lays power-up tiles on the empty floor nearest (x, y) (#270): plain floor with no power-up, no bomb and no
  // active blast. Tiles that find no room within DROP_RADIUS are lost. Returns the tile changes.
  drop(x, y, powerUps) {
    if (!powerUps.length) return [];
    const burning = new Set();
    for (const explosion of this.explosions) {
      for (const cell of explosion.cells) burning.add(cell.y * this.width + cell.x);
    }
    const changes = [];
    let next = 0;
    for (const [dx, dy] of DROP_OFFSETS) {
      if (next === powerUps.length) break;
      const tileX = x + dx, tileY = y + dy;
      if (!this.inBounds(tileX, tileY)) continue;
      const tile = tileY * this.width + tileX;
      if (this.tiles[tile] !== '.' || this.bombs.has(tile) || burning.has(tile)) continue;
      this.tiles[tile] = powerUps[next++];
      changes.push({ x: tileX, y: tileY, tile: this.tiles[tile] });
    }
    return changes;
  }

  // The tiles a bomb's blast covers. A player stands in for a bomb they might place.
  blastTiles({ x, y, range, blastRange, pierce, cells }) {
    if (cells) return cells;
    const reach = range ?? blastRange ?? this.defaultRange;
    const tiles = [y * this.width + x];
    for (const [dx, dy] of blastDirections) {
      for (let step = 1; step <= reach; step++) {
        const nextX = x + step * dx;
        const nextY = y + step * dy;
        if (!this.inBounds(nextX, nextY)) break;
        const tile = nextY * this.width + nextX;
        if (this.tiles[tile] === '#' || this.tiles[tile] === '~') break;
        tiles.push(tile);
        if (this.tiles[tile] === '+' && !pierce) break;
      }
    }
    return tiles;
  }

  coordinates(tile) {
    return { x: tile % this.width, y: Math.floor(tile / this.width) };
  }

  openZones(elapsedMs, changes) {
    while (this.lockedZones[0]?.openMs <= elapsedMs) {
      for (const i of this.lockedZones.shift().tiles) {
        if (this.tiles[i] !== '#') continue;
        this.tiles[i] = '.';
        changes.set(i, { ...this.coordinates(i), tile: '.' });
      }
    }
  }

  zoneReachable(from, index) {
    if (!this.lockedZones.length) return true;
    const { roles, inner, deep, majorOuter } = this.layout;
    const source = from.y * this.width + from.x;
    const origin = roles[source];
    const target = roles[index];
    if (!inner) {
      return origin === target || (this.lockedZones.length === 1 && origin !== 0 && target !== 0);
    }
    if (this.lockedZones.length === 1) {
      if (majorOuter?.length) return regionOfRole(origin) === regionOfRole(target);
      return (origin === 0) === (target === 0);
    }
    if (this.lockedZones.length >= 3 && deep[index] !== deep[source]) return false;
    return origin === target && (this.lockedZones.length < 4 || inner[index] === inner[source]);
  }

  // The tiles on the map where a blast or an erupting vent hits the player (#362): their centre tile, plus the tile
  // next to it while their hurtbox reaches into it. Testing these few against the burning tiles is cheaper than
  // testing every burning tile against every player.
  playerHurtTiles(player) {
    const { px, py } = playerUnits(player);
    const tiles = [];
    for (const { x, y } of hurtTiles(px, py, this.hurtRadius)) {
      if (this.inBounds(x, y)) tiles.push(y * this.width + x);
    }
    return tiles;
  }

  collapseSafeMask(inset) {
    if (!this.islandDistSq) return null;
    let mask = this.safeMasks.get(inset);
    if (!mask) {
      mask = buildIslandSafeMask(this.width, this.height, this.initialSolid, this.islandDistSq, inset, this.symmetricFinal, this.layout?.anchor);
      this.safeMasks.set(inset, mask);
    }
    return mask;
  }

  isSafeAtInset(x, y, inset, safeMask = this.collapseSafeMask(inset)) {
    if (safeMask) {
      const tile = y * this.width + x;
      return this.islandDistSq[tile] === 0 || safeMask[tile] === 1;
    }
    return x >= inset && x < this.width - inset && y >= inset && y < this.height - inset;
  }

  collapse(inset, tick, players, onKnockout) {
    const changes = [];
    const sunk = this.waveTiles?.get(inset);
    if (sunk) {
      // A standard island wave: visit only the land it sinks, in the same tile order as the full scan below.
      for (const tile of sunk) {
        if (this.tiles[tile] === '~') continue;
        this.sinkTile(tile, changes);
      }
    } else {
      const safeMask = this.collapseSafeMask(inset);
      for (let y = 0; y < this.height; y++) {
        for (let x = 0; x < this.width; x++) {
          if (this.isSafeAtInset(x, y, inset, safeMask)) continue;
          const tile = y * this.width + x;
          if (this.tiles[tile] === '~') continue;
          this.sinkTile(tile, changes);
        }
      }
    }
    // Only a sunk centre tile knocks a player out; one who merely overlaps a sunk neighbour can walk back (#362).
    for (const player of players) {
      if (player.hp === 0) continue;
      const { x, y } = playerTile(player);
      if (this.tiles[y * this.width + x] !== '~') continue;
      player.hp = 0;
      player.curse = null;
      player.knockout = { cause: 'collapse', tick };
      onKnockout?.(player);
    }
    return changes;
  }

  sinkTile(tile, changes) {
    this.tiles[tile] = '~';
    this.hiddenPowerUps.delete(tile);
    this.removeBomb(tile);
    changes.push({ x: tile % this.width, y: Math.floor(tile / this.width), tile: '~' });
  }

  advance(tick, players, onHit) {
    const elapsedMs = tick * this.tickMs;
    // An invulnerability that has run out reads as zero, so snapshots leave the player out of the combat state (#366).
    for (const player of players) {
      if (player.invulnerableUntilMs > 0 && player.invulnerableUntilMs <= elapsedMs) player.invulnerableUntilMs = 0;
    }
    this.explosions = this.explosions.filter(explosion => explosion.endsAtMs > elapsedMs);
    const queue = [];
    for (const [tile, bomb] of this.bombs) {
      if (bomb.detonateAtMs > elapsedMs) continue;
      queue.push(this.removeBomb(tile));
    }
    if (this.extraBlasts.length) {
      this.extraBlasts = this.extraBlasts.filter(blast => {
        if (blast.detonateAtMs > elapsedMs) return true;
        queue.push(blast);
        return false;
      });
    }
    if (queue.length === 0) return [];

    const hits = new Map();
    const brokenWalls = new Set();
    for (const bomb of queue) {
      const tiles = this.blastTiles(bomb);
      this.explosions.push({ explosionId: bomb.bombId, x: bomb.x, y: bomb.y,
        cells: tiles.map(tile => this.coordinates(tile)), endsAtMs: elapsedMs + EXPLOSION_DURATION_MS });
      for (const tile of tiles) {
        const chained = this.removeBomb(tile);
        if (chained) queue.push(chained);
        if (this.tiles[tile] === '+') brokenWalls.add(tile);
        if (!hits.has(tile)) hits.set(tile, []);
        hits.get(tile).push(bomb);
      }
    }

    // Every blast in this tick sees the same walls, including chained blasts. A blast burns the power-ups lying in it,
    // but not the ones it uncovers.
    const changed = [];
    for (const tile of hits.keys()) {
      if (!isPowerUp(this.tiles[tile])) continue;
      this.tiles[tile] = '.';
      changed.push(tile);
    }
    for (const tile of brokenWalls) {
      this.tiles[tile] = this.progressiveLoot ? this.progressiveLoot(tile, elapsedMs) : (this.hiddenPowerUps.get(tile) ?? '.');
      this.hiddenPowerUps.delete(tile);
      changed.push(tile);
    }
    for (const player of players) {
      if (player.hp === 0 || player.invulnerableUntilMs > elapsedMs) continue;
      // A player between two tiles can be hit from either. They still lose one heart at most, and the lowest eligible
      // bomb over all their hurt tiles takes the credit.
      let source;
      for (const tile of this.playerHurtTiles(player)) {
        const nearbyBombs = hits.get(tile);
        if (!nearbyBombs) continue;
        for (const bomb of nearbyBombs) {
          if (bomb.ownerPlayerId !== player.playerId && bomb.ownerSquadId === player.squadId) continue;
          if (this.skillHooks?.immune(player, bomb)) continue;
          if (!source || bomb.bombId < source.bombId) source = bomb;
        }
      }
      if (!source) continue;

      // The placer determines who can take damage. Credit for the resolved hit
      // follows the last successful kick of this bomb, including in a chain.
      const attribution = { cause: 'bomb', bombId: source.bombId,
        ownerPlayerId: source.lastKicker?.playerId ?? source.ownerPlayerId,
        ownerSquadId: source.lastKicker?.squadId ?? source.ownerSquadId };
      const kickedOtherBomb = attribution.ownerPlayerId !== source.ownerPlayerId;
      if (this.skillHooks?.absorb(player, source, elapsedMs)) {
        onHit?.(player, attribution, 0, kickedOtherBomb);
        this.skillHooks.afterHit(player, elapsedMs);
        continue;
      }
      if (player.shield) {
        player.shield = false;
        player.invulnerableUntilMs = elapsedMs + INVULNERABILITY_MS;
        onHit?.(player, attribution, 0, kickedOtherBomb);
        this.skillHooks?.afterHit(player, elapsedMs);
        continue;
      }
      const rawDamage = elapsedMs >= this.finalStageMs + 10_000 ? 3 : elapsedMs >= this.finalStageMs ? 2 : 1;
      const damage = Math.min(player.hp, rawDamage);
      player.hp -= damage;
      if (player.hp === 0) {
        player.curse = null;
        player.knockout = { ...attribution, tick };
      } else {
        player.invulnerableUntilMs = elapsedMs + INVULNERABILITY_MS;
      }
      // The last argument names the class skill whose blast this was (#430), if any.
      onHit?.(player, attribution, damage, kickedOtherBomb, source.skill);
      this.skillHooks?.afterHit(player, elapsedMs);
    }
    return changed.map(tile => ({ ...this.coordinates(tile), tile: this.tiles[tile] }));
  }

  snapshot(tick) {
    const elapsedMs = tick * this.tickMs;
    const bombs = Array.from(this.bombs.values(), bomb => ({
      bombId: bomb.bombId, x: bomb.x, y: bomb.y, fuseRemainingMs: bomb.detonateAtMs - elapsedMs,
      fuseDurationMs: bomb.fuseMs, blastCells: this.blastTiles(bomb).map(tile => this.coordinates(tile))
    }));
    const explosions = this.explosions.map(({ endsAtMs, ...explosion }) => ({
      ...explosion, remainingMs: endsAtMs - elapsedMs, durationMs: EXPLOSION_DURATION_MS
    }));
    return { bombs, explosions };
  }
}
