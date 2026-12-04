import { directions } from './protocol.js';

export const FUSE_MS = 3000;
const BLAST_RANGE = 1;
const INVULNERABILITY_MS = 1000;
const EXPLOSION_DURATION_MS = 650;
export const MAX_HEARTS = 3;

const blastDirections = [directions.up, directions.down, directions.left, directions.right];

export class Combat {
  constructor({ width, height, tiles }, tickMs) {
    this.width = width;
    this.height = height;
    this.tiles = Array.from(tiles);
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
    if (this.activeBombOwners.has(player.playerId) || !this.isOpenFloor(x, y)) return;
    const tile = y * this.width + x;
    this.bombs.set(tile, {
      bombId: this.nextBombId++, x, y, ownerPlayerId: player.playerId, ownerSquadId: player.squadId,
      detonateAtMs: tick * this.tickMs + FUSE_MS
    });
    this.activeBombOwners.add(player.playerId);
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

  isInsideInset(x, y, inset) {
    return x >= inset && x < this.width - inset && y >= inset && y < this.height - inset;
  }

  collapse(inset, tick, players) {
    const changes = [];
    for (let y = 0; y < this.height; y++) {
      for (let x = 0; x < this.width; x++) {
        if (this.isInsideInset(x, y, inset)) continue;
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
