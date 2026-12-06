import { directions } from './protocol.js';

export const FUSE_MS = 3000;
const BLAST_RANGE = 1;
const INVULNERABILITY_MS = 1000;
const EXPLOSION_DURATION_MS = 650;
export const MAX_HEARTS = 3;
export const ISLAND_INSET_SCALE = 87;
const ISLAND_MAP_SIZE = 100;

const blastDirections = [directions.up, directions.down, directions.left, directions.right];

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
// Prunes any walkable/breakable pockets (and detached solid walls) cut off from the center (50, 50)
// by static '#' walls and collapsed tiles. Matches CollapseWarningView.build_island_safe_mask().
export function buildIslandSafeMask(width, height, solid, distSq, inset) {
  const size = width * height;
  const thresholdSq = (inset * ISLAND_INSET_SCALE) * (inset * ISLAND_INSET_SCALE);
  const provSafe = new Uint8Array(size);
  for (let i = 0; i < size; i++) {
    if (distSq[i] > 0 && distSq[i] * 10000 > thresholdSq) provSafe[i] = 1;
  }
  const safe = new Uint8Array(size);
  const center = (height >> 1) * width + (width >> 1);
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

export class Combat {
  constructor({ width, height, tiles, name }, tickMs, { coastlineCollapse = false } = {}) {
    this.width = width;
    this.height = height;
    this.tiles = Array.from(tiles);
    this.islandDistSq = coastlineCollapse && name === 'island' && width === ISLAND_MAP_SIZE && height === ISLAND_MAP_SIZE
      ? buildIslandDistSq(width, height, this.tiles)
      : null;
    this.initialSolid = this.islandDistSq
      ? Uint8Array.from(this.tiles, tile => (tile === '#' ? 1 : 0))
      : null;
    this.safeMasks = new Map();
    this.tickMs = tickMs;
    this.bombs = new Map();
    this.activeBombOwners = new Set();
    this.explosions = [];
    this.nextBombId = 1;
  }

  inBounds(x, y) {
    return x >= 0 && x < this.width && y >= 0 && y < this.height;
  }

  isOpenFloor(x, y) {
    if (!this.inBounds(x, y)) return false;
    const tile = y * this.width + x;
    return this.tiles[tile] === '.' && !this.bombs.has(tile);
  }

  placeBomb(player, tick) {
    const { x, y } = player;
    if (this.activeBombOwners.has(player.playerId) || !this.isOpenFloor(x, y)) return false;
    const tile = y * this.width + x;
    this.bombs.set(tile, {
      bombId: this.nextBombId++, x, y, ownerPlayerId: player.playerId, ownerSquadId: player.squadId,
      detonateAtMs: tick * this.tickMs + FUSE_MS
    });
    this.activeBombOwners.add(player.playerId);
    return true;
  }

  removeBomb(tile) {
    const bomb = this.bombs.get(tile);
    if (!bomb) return;
    this.bombs.delete(tile);
    this.activeBombOwners.delete(bomb.ownerPlayerId);
    return bomb;
  }

  blastTiles({ x, y }) {
    const tiles = [y * this.width + x];
    for (const [dx, dy] of blastDirections) {
      for (let step = 1; step <= BLAST_RANGE; step++) {
        const nextX = x + step * dx;
        const nextY = y + step * dy;
        if (!this.inBounds(nextX, nextY)) break;
        const tile = nextY * this.width + nextX;
        if (this.tiles[tile] === '#' || this.tiles[tile] === '~') break;
        tiles.push(tile);
        if (this.tiles[tile] === '+') break;
      }
    }
    return tiles;
  }

  coordinates(tile) {
    return { x: tile % this.width, y: Math.floor(tile / this.width) };
  }

  collapseSafeMask(inset) {
    if (!this.islandDistSq) return null;
    let mask = this.safeMasks.get(inset);
    if (!mask) {
      mask = buildIslandSafeMask(this.width, this.height, this.initialSolid, this.islandDistSq, inset);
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

  collapse(inset, tick, players) {
    const changes = [];
    const safeMask = this.collapseSafeMask(inset);
    for (let y = 0; y < this.height; y++) {
      for (let x = 0; x < this.width; x++) {
        if (this.isSafeAtInset(x, y, inset, safeMask)) continue;
        const tile = y * this.width + x;
        if (this.tiles[tile] === '~') continue;
        this.tiles[tile] = '~';
        this.removeBomb(tile);
        changes.push({ x, y, tile: '~' });
      }
    }
    for (const player of players) {
      if (player.hp === 0 || this.tiles[player.y * this.width + player.x] !== '~') continue;
      player.hp = 0;
      player.knockout = { cause: 'collapse', tick };
    }
    return changes;
  }

  advance(tick, players) {
    const elapsedMs = tick * this.tickMs;
    this.explosions = this.explosions.filter(explosion => explosion.endsAtMs > elapsedMs);
    const queue = [];
    for (const [tile, bomb] of this.bombs) {
      if (bomb.detonateAtMs > elapsedMs) continue;
      queue.push(this.removeBomb(tile));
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

    // Every blast in this tick sees the same walls, including chained blasts.
    for (const tile of brokenWalls) this.tiles[tile] = '.';
    for (const player of players) {
      if (player.hp === 0 || player.invulnerableUntilMs > elapsedMs) continue;
      const nearbyBombs = hits.get(player.y * this.width + player.x);
      if (!nearbyBombs) continue;
      let source;
      for (const bomb of nearbyBombs) {
        if (bomb.ownerPlayerId !== player.playerId && bomb.ownerSquadId === player.squadId) continue;
        if (!source || bomb.bombId < source.bombId) source = bomb;
      }
      if (!source) continue;

      player.hp--;
      if (player.hp === 0) {
        player.knockout = { cause: 'bomb', tick, bombId: source.bombId,
          ownerPlayerId: source.ownerPlayerId, ownerSquadId: source.ownerSquadId };
      } else {
        player.invulnerableUntilMs = elapsedMs + INVULNERABILITY_MS;
      }
    }
    return [...brokenWalls].map(tile => ({ ...this.coordinates(tile), tile: '.' }));
  }

  snapshot(tick) {
    const elapsedMs = tick * this.tickMs;
    const bombs = Array.from(this.bombs.values(), bomb => ({
      bombId: bomb.bombId, x: bomb.x, y: bomb.y, fuseRemainingMs: bomb.detonateAtMs - elapsedMs,
      fuseDurationMs: FUSE_MS, blastCells: this.blastTiles(bomb).map(tile => this.coordinates(tile))
    }));
    const explosions = this.explosions.map(({ endsAtMs, ...explosion }) => ({
      ...explosion, remainingMs: endsAtMs - elapsedMs, durationMs: EXPLOSION_DURATION_MS
    }));
    return { bombs, explosions };
  }
}
