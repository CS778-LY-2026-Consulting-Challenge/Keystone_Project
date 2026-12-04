import { FUSE_MS } from './combat.js';
import { directions } from './protocol.js';

const moves = ['up', 'down', 'left', 'right'];
const MAX_ESCAPE_STEPS = 16;

// Forecast with today's walls. Rebuild on the next tick after a bomb or wall changes.
function markBlast(combat, bomb, tick, danger, seen) {
  const queue = [bomb];
  seen.add(bomb);
  for (const source of queue) {
    for (const tile of combat.blastTiles(source)) {
      const previous = danger.get(tile);
      if (previous === undefined || tick < previous) danger.set(tile, tick);
      const chained = combat.bombs.get(tile);
      if (chained && !seen.has(chained)) {
        seen.add(chained);
        queue.push(chained);
      }
    }
  }
}

export function forecastDanger(combat, warnedWave) {
  const blastTicks = new Map();
  const seen = new Set();
  // The first chain to reach a bomb determines its earliest detonation.
  const bombs = [...combat.bombs.values()].sort((a, b) => a.detonateAtMs - b.detonateAtMs);
  for (const bomb of bombs) {
    if (!seen.has(bomb)) markBlast(combat, bomb, bomb.detonateAtMs / combat.tickMs, blastTicks, seen);
  }
  const safeMask = warnedWave ? combat.collapseSafeMask(warnedWave.inset) : null;
  return (x, y) => {
    const blastTick = blastTicks.get(y * combat.width + x);
    if (!warnedWave || combat.isSafeAtInset(x, y, warnedWave.inset, safeMask)) return blastTick;
    return Math.min(blastTick ?? Infinity, warnedWave.atMs / combat.tickMs);
  };
}

function findEscape(combat, player, dangerAt, firstMoveTick, moveInterval) {
  const start = player.y * combat.width + player.x;
  const queue = [{ x: player.x, y: player.y, steps: 0, firstMove: 'none' }];
  const visited = new Set([start]);
  for (const { x, y, steps, firstMove } of queue) {
    const stepTick = firstMoveTick + steps * moveInterval;
    // Movement happens before detonation or collapse, so leaving on that tick still works.
    if (steps === MAX_ESCAPE_STEPS || stepTick > dangerAt(x, y)) continue;
    for (const move of moves) {
      const [dx, dy] = directions[move];
      const nextX = x + dx, nextY = y + dy;
      if (!combat.isOpenFloor(nextX, nextY)) continue;
      const nextTile = nextY * combat.width + nextX;
      if (visited.has(nextTile)) continue;
      const escapeMove = steps === 0 ? move : firstMove;
      const dangerTick = dangerAt(nextX, nextY);
      if (dangerTick === undefined) return escapeMove;
      if (stepTick >= dangerTick) continue;
      visited.add(nextTile);
      queue.push({ x: nextX, y: nextY, steps: steps + 1, firstMove: escapeMove });
    }
  }
  return 'none';
}

export class BotController {
  constructor(random) {
    this.random = random;
    this.move = 'none';
    this.nextMoveTick = 1;
    this.nextTurnTick = 1;
    this.nextBombTick = 14 + Math.floor(this.random() * 42);
  }

  chooseMove(player, { combat, tick }, dangerAt, moveInterval) {
    if (dangerAt(player.x, player.y) !== undefined) {
      this.move = findEscape(combat, player, dangerAt, tick, moveInterval);
      this.nextTurnTick = tick + 8;
      return this.move;
    }

    const safe = move => {
      const [dx, dy] = directions[move];
      const x = player.x + dx, y = player.y + dy;
      return combat.isOpenFloor(x, y) && dangerAt(x, y) === undefined;
    };
    if (tick < this.nextTurnTick && (this.move === 'none' || safe(this.move))) return this.move;

    const choices = moves.filter(safe);
    if (choices.length === 0 || this.random() < 0.15) {
      this.move = 'none';
      this.nextTurnTick = tick + 4 + Math.floor(this.random() * 9);
    } else {
      this.move = choices[Math.floor(this.random() * choices.length)];
      this.nextTurnTick = tick + 8 + Math.floor(this.random() * 29);
    }
    return this.move;
  }

  wantsBomb(player, { combat, players, tick }, dangerAt, moveInterval) {
    if (tick < this.nextBombTick || combat.activeBombOwners.has(player.playerId)) return false;
    this.nextBombTick = tick + 8 + Math.floor(this.random() * 28);

    const { x, y, squadId } = player;
    if (dangerAt(x, y) !== undefined || !combat.isOpenFloor(x, y)) return false;
    const blast = combat.blastTiles(player);
    if (!blast.some(cell => combat.tiles[cell] === '+') && !players.some(opponent =>
      opponent.hp > 0 && opponent.squadId !== squadId && blast.includes(opponent.y * combat.width + opponent.x))) return false;

    const additionalBlastTicks = new Map();
    markBlast(combat, player, tick + FUSE_MS / combat.tickMs, additionalBlastTicks, new Set());
    const dangerWithBombAt = (x, y) => {
      const existing = dangerAt(x, y);
      const additional = additionalBlastTicks.get(y * combat.width + x);
      return additional === undefined ? existing : Math.min(existing ?? Infinity, additional);
    };
    const firstMoveTick = Math.max(tick + 1, this.nextMoveTick);
    return findEscape(combat, player, dangerWithBombAt, firstMoveTick, moveInterval) !== 'none';
  }
}
