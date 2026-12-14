// Ghost decisions use the same grid, blast geometry and visibility as the rest of the match.
// Only the game loop moves players, kicks bombs or commits a placement.
import { directions } from './protocol.js';
import { reverseMove } from './power-ups.js';

const moves = ['up', 'down', 'left', 'right'];
const SEARCH_STEPS = { beginner: 0, regular: 2, advanced: 5 };
const RECENT_TILE_COUNT = 6;

// Friendly fire protection does not stop a bomb from blocking a teammate's path.
export function blocksTeammate(player, x, y, { combat, players }) {
  return players.some(ally => {
    if (ally.hp === 0 || ally.squadId !== player.squadId) return false;
    const distance = Math.abs(ally.x - x) + Math.abs(ally.y - y);
    if (distance === 0) return true;
    if (distance > 1 || ally.bombPass) return false;
    return !moves.some(move => {
      const [dx, dy] = directions[move];
      const tx = ally.x + dx, ty = ally.y + dy;
      return (tx !== x || ty !== y) && combat.canEnter(tx, ty);
    });
  });
}

// Breadth-first search finds the nearest placement with a clear blast path.
// Use the combat engine for wall blocking and the player's actual range.
function approachOpponent(player, room, depth, canSeeOpponent) {
  const { combat, players } = room;
  const targets = new Set();
  for (const other of players) {
    if (other.hp === 0 || other.squadId === player.squadId) continue;
    const distance = Math.abs(player.x - other.x) + Math.abs(player.y - other.y);
    if (distance <= depth + player.blastRange && canSeeOpponent(other)) {
      targets.add(other.y * combat.width + other.x);
    }
  }
  if (!targets.size) return null;

  const queue = [{ x: player.x, y: player.y, steps: 0, first: 'none' }];
  const seen = new Set([player.y * combat.width + player.x]);
  for (const { x, y, steps, first } of queue) {
    if (combat.isOpenFloor(x, y) &&
        combat.blastTiles({ x, y, blastRange: player.blastRange }).some(tile => targets.has(tile)) &&
        !blocksTeammate(player, x, y, room)) return first;
    if (steps === depth) continue;
    for (const move of moves) {
      const [dx, dy] = directions[move];
      const nx = x + dx, ny = y + dy;
      const tile = ny * combat.width + nx;
      if (seen.has(tile) || !combat.canEnter(nx, ny)) continue;
      seen.add(tile);
      queue.push({ x: nx, y: ny, steps: steps + 1, first: steps === 0 ? move : first });
    }
  }
  return null;
}

export function chooseGhostMove(controller, player, room, ready, canSeeOpponent) {
  const { combat, tick } = room;
  const recent = controller.recentGhostTiles;
  const here = player.y * combat.width + player.x;
  if (recent.at(-1) !== here) {
    recent.push(here);
    if (recent.length > RECENT_TILE_COUNT) recent.shift();
  }

  const open = [], fresh = [], kicks = [];
  for (const move of moves) {
    const [dx, dy] = directions[move];
    const x = player.x + dx, y = player.y + dy;
    if (!combat.inBounds(x, y)) continue;
    const tile = y * combat.width + x;
    if (combat.canEnter(x, y)) {
      open.push(move);
      if (!recent.includes(tile)) fresh.push(move);
    } else {
      const bomb = combat.bombs.get(tile);
      if (bomb && !bomb.slide && combat.canEnter(x + dx, y + dy)) kicks.push(move);
    }
  }
  // When trapped, try kicking first even if an opponent is already in range.
  controller.pursuingOpponent = false;
  const depth = SEARCH_STEPS[controller.difficulty];
  if (open.length && ready && depth && combat.hasBombLeft(player)) {
    const approach = approachOpponent(player, room, depth, canSeeOpponent);
    // 'none' means stay on a good placement for this tick. null means no route.
    if (approach !== null) {
      controller.pursuingOpponent = approach !== 'none';
      return approach;
    }
  }

  // A repeated corridor is fine when it is the only way out. Always allow a
  // U-turn at a dead end, but prefer an unexplored branch at a junction.
  const options = fresh.length ? fresh : open.length ? open : kicks;
  if (tick < controller.nextTurnTick && options.includes(controller.move)) return controller.move;
  const forward = options.filter(move => move !== reverseMove(controller.move));
  const choices = forward.length ? forward : options;
  controller.nextTurnTick = tick + 5 + Math.floor(controller.random() * 16);
  return choices.length ? choices[Math.floor(controller.random() * choices.length)] : 'none';
}
