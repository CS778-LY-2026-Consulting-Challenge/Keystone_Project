import { MAX_HEARTS } from './combat.js';
import { activeCurse, BOT_SPEED_LIMIT, isSkull, MAX, reverseMove } from './power-ups.js';
import { chooseGhostMove } from './ghost-bots.js';
import { directions } from './protocol.js';

const moves = ['up', 'down', 'left', 'right'];
// The bot tiers, from easiest to hardest. BotController reads its tier on every decision.
export const BOT_DIFFICULTIES = Object.freeze(['beginner', 'regular', 'advanced']);
const ADVANCED_ESCAPE_STEPS = 16;
const REGULAR_ESCAPE_STEPS = 2;
const REGULAR_REACTION_TICKS = 5;
const POWER_UP_SEARCH_STEPS = 5;
const GHOST_PATROL_WAIT_TICKS = 40;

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

function effectiveDetonationTick(combat, bomb, ventDanger) {
  const fuseTick = bomb.detonateAtMs / combat.tickMs;
  if (ventDanger && ventDanger.cells.has(bomb.y * combat.width + bomb.x)) {
    return Math.min(fuseTick, ventDanger.atTick);
  }
  return fuseTick;
}

export function forecastDanger(combat, warnedWave, ventDanger = null) {
  const blastTicks = new Map();
  const seen = new Set();
  // The first chain to reach a bomb determines its earliest detonation.
  const bombs = [...combat.bombs.values()]
    .map(bomb => ({ bomb, tick: effectiveDetonationTick(combat, bomb, ventDanger) }))
    .sort((a, b) => a.tick - b.tick);
  for (const { bomb, tick } of bombs) {
    if (!seen.has(bomb)) markBlast(combat, bomb, tick, blastTicks, seen);
  }
  const safeMask = warnedWave ? combat.collapseSafeMask(warnedWave.inset) : null;
  const forecast = (x, y) => {
    const index = y * combat.width + x;
    let earliest = blastTicks.get(index);
    if (warnedWave && !combat.isSafeAtInset(x, y, warnedWave.inset, safeMask)) {
      earliest = Math.min(earliest ?? Infinity, warnedWave.atMs / combat.tickMs);
    }
    if (ventDanger && ventDanger.cells.has(index)) {
      earliest = Math.min(earliest ?? Infinity, ventDanger.atTick);
    }
    return earliest;
  };
  forecast.unsafe = (x, y) => Boolean(warnedWave && !combat.isSafeAtInset(x, y, warnedWave.inset, safeMask));
  return forecast;
}

function findEscape(combat, player, dangerAt, firstMoveTick, moveInterval, maxSteps, avoidSkulls = true) {
  const start = player.y * combat.width + player.x;
  const bombPass = Boolean(player.bombPass);
  const queue = [{ x: player.x, y: player.y, steps: 0, firstMove: 'none' }];
  const visited = new Set([start]);
  for (const { x, y, steps, firstMove } of queue) {
    const stepTick = firstMoveTick + steps * moveInterval;
    // Movement happens before detonation or collapse, so leaving on that tick still works.
    if (steps === maxSteps || stepTick > dangerAt(x, y)) continue;
    for (const move of moves) {
      const [dx, dy] = directions[move];
      const nextX = x + dx, nextY = y + dy;
      if (!combat.canEnter(nextX, nextY, bombPass)) continue;
      const nextTile = nextY * combat.width + nextX;
      if (visited.has(nextTile)) continue;
      if (avoidSkulls && isSkull(combat.tiles[nextTile])) continue;
      const escapeMove = steps === 0 ? move : firstMove;
      const dangerTick = dangerAt(nextX, nextY);
      if (dangerTick === undefined) return escapeMove;
      if (stepTick >= dangerTick) continue;
      visited.add(nextTile);
      queue.push({ x: nextX, y: nextY, steps: steps + 1, firstMove: escapeMove });
    }
  }
  return avoidSkulls ? findEscape(combat, player, dangerAt, firstMoveTick, moveInterval, maxSteps, false) : 'none';
}

// Mischief Skulls ('c') are never sought.
function wantsPowerUp(player, tile) {
  switch (tile) {
    case 'b': return player.maxBombs < MAX.bombs;
    case 'r': return player.blastRange < MAX.range;
    case 's': return player.speed < BOT_SPEED_LIMIT;
    case 'k': return !player.kick;
    case 'p': return !player.shield;
    case 'h': return player.hp < MAX_HEARTS;
    case 'x': return !player.pierce;
    case 'w': return !player.bombPass;
    case 'f': return !player.fastFuse;
    default: return false;
  }
}

function findPowerUpMove(combat, player, dangerAt) {
  const bombPass = Boolean(player.bombPass);
  const queue = [{ x: player.x, y: player.y, steps: 0, firstMove: 'none' }];
  const visited = new Set([player.y * combat.width + player.x]);
  for (const { x, y, steps, firstMove } of queue) {
    if (steps === POWER_UP_SEARCH_STEPS) continue;
    for (const move of moves) {
      const [dx, dy] = directions[move];
      const nextX = x + dx, nextY = y + dy;
      const tile = nextY * combat.width + nextX;
      if (visited.has(tile) || !combat.canEnter(nextX, nextY, bombPass) || isSkull(combat.tiles[tile]) ||
          dangerAt(nextX, nextY) !== undefined) continue;
      visited.add(tile);
      const routeMove = steps === 0 ? move : firstMove;
      if (wantsPowerUp(player, combat.tiles[tile])) return routeMove;
      queue.push({ x: nextX, y: nextY, steps: steps + 1, firstMove: routeMove });
    }
  }
  return 'none';
}

function hasBombTarget(player, combat, players, canSeeOpponent) {
  const blast = combat.blastTiles(player);
  return blast.some(cell => combat.tiles[cell] === '+') || players.some(target =>
    target.hp > 0 && target.squadId !== player.squadId &&
    blast.includes(target.y * combat.width + target.x) && canSeeOpponent(target));
}

export class BotController {
  constructor(random, difficulty) {
    this.random = random;
    this.difficulty = difficulty;
    this.move = 'none';
    // With free movement (#361), the direction the game holds until the next tile centre.
    this.freeMove = 'none';
    this.nextMoveTick = 1;
    this.nextTurnTick = 1;
    this.nextBombTick = 14 + Math.floor(this.random() * 42);
  }

  startGhost(tick) {
    this.move = 'none';
    this.freeMove = 'none';
    this.nextMoveTick = Math.max(this.nextMoveTick, tick + 1);
    this.nextTurnTick = tick + 1;
    this.recentGhostTiles = [];
    this.pursuingOpponent = false;
    this.planGhostBomb(tick + 1);
  }

  // Wait up to two seconds for a target before bombing open ground.
  planGhostBomb(readyTick) {
    this.nextBombTick = readyTick + Math.floor(this.random() * GHOST_PATROL_WAIT_TICKS);
  }

  chooseGhostMove(player, room, ready, canSeeOpponent) {
    this.move = chooseGhostMove(this, player, room, ready, canSeeOpponent);
    return this.move;
  }

  wantsGhostBomb(player, room, canSeeOpponent) {
    const { combat, players, tick } = room;
    if (!combat.hasBombLeft(player) || !combat.isOpenFloor(player.x, player.y)) return false;
    // Keep the bomb for the planned approach instead of dropping it halfway there.
    return (!this.pursuingOpponent && tick >= this.nextBombTick) ||
      hasBombTarget(player, combat, players, canSeeOpponent);
  }

  chooseMove(player, { combat, tick }, dangerAt, moveInterval) {
    // Keep this.move as the desired physical direction; invert the returned command while reversed so movePlayer lands there (#322).
    const reversed = activeCurse(player, tick * combat.tickMs)?.type === 'reverse';
    const commandFor = move => (reversed ? reverseMove(move) : move);
    const advanced = this.difficulty === 'advanced';
    const regular = this.difficulty === 'regular';
    const reactsToDanger = (x, y) => (dangerAt.unsafe?.(x, y) || advanced) ? dangerAt(x, y) !== undefined
      : regular && dangerAt(x, y) <= tick + REGULAR_REACTION_TICKS;
    if (reactsToDanger(player.x, player.y)) {
      const maxSteps = (advanced || dangerAt.unsafe?.(player.x, player.y)) ? ADVANCED_ESCAPE_STEPS : REGULAR_ESCAPE_STEPS;
      const escapeMove = findEscape(combat, player, dangerAt, tick, moveInterval, maxSteps);
      if (advanced || escapeMove !== 'none') {
        this.move = escapeMove;
        this.nextTurnTick = tick + 8;
        return commandFor(this.move);
      }
    }

    if (advanced) {
      const powerUpMove = findPowerUpMove(combat, player, dangerAt);
      if (powerUpMove !== 'none') {
        this.move = powerUpMove;
        return commandFor(this.move);
      }
    }

    const bombPass = Boolean(player.bombPass);
    const safe = move => {
      const [dx, dy] = directions[move];
      const x = player.x + dx, y = player.y + dy;
      return combat.canEnter(x, y, bombPass) && !reactsToDanger(x, y);
    };
    const safeWithoutSkull = move => {
      if (!safe(move)) return false;
      const [dx, dy] = directions[move];
      return !isSkull(combat.tiles[(player.y + dy) * combat.width + (player.x + dx)]);
    };
    if (tick < this.nextTurnTick && (this.move === 'none' || safeWithoutSkull(this.move))) return commandFor(this.move);

    const preferred = moves.filter(safeWithoutSkull);
    const choices = preferred.length > 0 ? preferred : moves.filter(safe);
    if (choices.length === 0 || this.random() < 0.15) {
      this.move = 'none';
      this.nextTurnTick = tick + 4 + Math.floor(this.random() * 9);
    } else {
      this.move = choices[Math.floor(this.random() * choices.length)];
      this.nextTurnTick = tick + 8 + Math.floor(this.random() * 29);
    }
    return commandFor(this.move);
  }

  wantsBomb(player, { combat, players, tick }, dangerAt, moveInterval, canSeeOpponent = () => true) {
    if (tick < this.nextBombTick || !combat.hasBombLeft(player)) return false;
    const { x, y } = player;
    if (this.difficulty === 'beginner') {
      this.nextBombTick = tick + 40 + Math.floor(this.random() * 61);
      return combat.isOpenFloor(x, y);
    }

    const finalStage = tick * combat.tickMs >= combat.finalStageMs;
    this.nextBombTick = finalStage ? tick + 5 : tick + 8 + Math.floor(this.random() * 28);
    if (dangerAt(x, y) !== undefined || !combat.isOpenFloor(x, y)) return false;
    const projected = finalStage ? { ...player, blastRange: Math.max(3, player.blastRange), fastFuse: true } : player;
    if (!hasBombTarget(projected, combat, players, canSeeOpponent)) return false;
    if (this.difficulty === 'regular') return true;

    const additionalBlastTicks = new Map();
    markBlast(combat, projected, tick + combat.fuseFor(projected) / combat.tickMs, additionalBlastTicks, new Set());
    const dangerWithBombAt = (x, y) => {
      const existing = dangerAt(x, y);
      const additional = additionalBlastTicks.get(y * combat.width + x);
      return additional === undefined ? existing : Math.min(existing ?? Infinity, additional);
    };
    const firstMoveTick = Math.max(tick + 1, this.nextMoveTick);
    return findEscape(combat, player, dangerWithBombAt, firstMoveTick, moveInterval, ADVANCED_ESCAPE_STEPS) !== 'none';
  }
}
