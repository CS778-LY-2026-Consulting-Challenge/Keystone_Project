import {
  DEFAULT_COLLIDER_RADIUS, DEFAULT_HURT_RADIUS, HALF_TILE, overlaps, tileCentre, tileOf, UNITS_PER_TILE,
} from './geometry.js';
import { reverseMove } from './power-ups.js';

export const DEFAULT_MOVEMENT = Object.freeze({
  mode: 'free', unitsPerTile: UNITS_PER_TILE, maxUnitsPerTick: 144,
  colliderRadius: DEFAULT_COLLIDER_RADIUS, nudgeReach: DEFAULT_COLLIDER_RADIUS,
  move2Fallback: true, hurtRadius: DEFAULT_HURT_RADIUS,
});

export function normalizeMovement(input = {}) {
  if (!input || typeof input !== 'object' || Array.isArray(input)) throw new RangeError('Invalid movement settings');
  const movement = { ...DEFAULT_MOVEMENT };
  for (const key of Object.keys(movement)) {
    if (Object.hasOwn(input, key)) movement[key] = input[key];
  }
  if (movement.mode !== 'free') throw new RangeError('movement.mode must be free');
  if (typeof movement.move2Fallback !== 'boolean') throw new RangeError('movement.move2Fallback must be boolean');
  for (const [key, min, max] of [
    ['unitsPerTile', UNITS_PER_TILE, UNITS_PER_TILE],
    ['maxUnitsPerTick', 1, UNITS_PER_TILE - 1],
    ['colliderRadius', 1, HALF_TILE],
    ['nudgeReach', 0, HALF_TILE],
    ['hurtRadius', 0, HALF_TILE],
  ]) {
    const value = movement[key];
    if (!Number.isInteger(value) || value < min || value > max) {
      throw new RangeError(`movement.${key} must be an integer in ${min}..${max}`);
    }
  }
  return Object.freeze(movement);
}

export function setPlayerTile(player, x, y) {
  player.x = x;
  player.y = y;
  player.px = tileCentre(x);
  player.py = tileCentre(y);
}

export function syncTile(player) {
  player.x = tileOf(player.px);
  player.y = tileOf(player.py);
}

export function unitsPerTick(ticksPerStep, { ghost = false, maxUnitsPerTick = DEFAULT_MOVEMENT.maxUnitsPerTick } = {}) {
  const units = ghost ? UNITS_PER_TILE * 4 / (5 * ticksPerStep) : UNITS_PER_TILE / ticksPerStep;
  return Math.min(maxUnitsPerTick, Math.max(1, Math.floor(units)));
}

function isHorizontal(dir) {
  return dir === 'left' || dir === 'right';
}

// Inclusive range [first, last] of tile indices whose 240-unit span overlaps (coord - R, coord + R).
function spanBounds(coord, colliderRadius) {
  const reach = HALF_TILE + colliderRadius;
  const first = Math.floor((coord - reach) / UNITS_PER_TILE) + 1;
  const last = Math.ceil((coord + reach) / UNITS_PER_TILE) - 1;
  return [first, last];
}

// Use the same sweep for both axes, mapping (along, lane) back to map coordinates here.
function blocker(player, world, horizontal, along, lane, colliderRadius) {
  const x = horizontal ? along : lane;
  const y = horizontal ? lane : along;
  const obstacle = world.blockerAt(x, y);
  if (obstacle) return obstacle;
  if ((player.alive && player.bombPass) || overlaps(player.px, player.py, x, y, colliderRadius)) return null;
  const bomb = world.bombAt(x, y);
  if (!bomb) return null;
  return bomb.sliding ? 'sliding' : 'bomb';
}

const OBSTACLE_RANK = { wall: 4, edge: 3, hole: 2, sliding: 1, bomb: 1 };

function primaryObstacle(byLane) {
  let best = null;
  for (const obs of byLane.values()) {
    if (!best || (OBSTACLE_RANK[obs] ?? 0) > (OBSTACLE_RANK[best] ?? 0)) best = obs;
  }
  return best;
}

// Sweep the player's square collider along one axis by up to budget units without entering any impassable tile.
function sweepAxis(start, perp, horizontal, sign, budget, maxCoord, player, world, colliderRadius) {
  const [startMin, startMax] = spanBounds(start, colliderRadius);
  const [perpMin, perpMax] = spanBounds(perp, colliderRadius);
  // A player whose collider already overlaps a newly collapsed hole cannot move deeper toward its centre,
  // but can always retreat away from it back toward safe ground.
  for (let a = startMin; a <= startMax; a++) {
    if (sign * (tileCentre(a) - start) <= 0) continue;
    for (let l = perpMin; l <= perpMax; l++) {
      const x = horizontal ? a : l;
      const y = horizontal ? l : a;
      if (world.blockerAt(x, y) === 'hole') {
        return { target: start, blocked: { along: a, byLane: new Map([[l, 'hole']]) } };
      }
    }
  }

  const desired = Math.max(0, Math.min(maxCoord, start + sign * budget));
  if (desired === start) {
    const edgeAlong = sign > 0 ? Math.floor(maxCoord / UNITS_PER_TILE) + 1 : -1;
    return { target: start, blocked: { along: edgeAlong, byLane: new Map([[tileOf(perp), 'edge']]) } };
  }

  const reach = HALF_TILE + colliderRadius;
  const firstAlong = sign > 0
    ? Math.ceil((start + reach) / UNITS_PER_TILE)
    : Math.floor((start - reach) / UNITS_PER_TILE);
  const lastAlong = sign > 0
    ? Math.floor((desired + reach - 1) / UNITS_PER_TILE)
    : Math.ceil((desired - reach + 1) / UNITS_PER_TILE);

  for (let along = firstAlong; sign > 0 ? along <= lastAlong : along >= lastAlong; along += sign) {
    let byLane = null;
    for (let lane = perpMin; lane <= perpMax; lane++) {
      const obs = blocker(player, world, horizontal, along, lane, colliderRadius);
      if (!obs) continue;
      if (!byLane) byLane = new Map();
      byLane.set(lane, obs);
    }
    if (byLane) {
      const limit = tileCentre(along) - sign * reach;
      const target = sign > 0 ? Math.max(start, limit) : Math.min(start, limit);
      return { target, blocked: { along, byLane } };
    }
  }
  return { target: desired, blocked: null };
}

// Write successful moves into the one result for this tick. On failure report the primary blocking kind.
function tryMove(player, dir, world, options, result, canKick) {
  const horizontal = isHorizontal(dir);
  const sign = dir === 'right' || dir === 'down' ? 1 : -1;
  const start = horizontal ? player.px : player.py;
  const perp = horizontal ? player.py : player.px;
  const maxCoord = Math.max(0, ((horizontal ? world.width : world.height) - 1) * UNITS_PER_TILE);
  const perpMaxCoord = Math.max(0, ((horizontal ? world.height : world.width) - 1) * UNITS_PER_TILE);
  const colliderRadius = options.colliderRadius ?? DEFAULT_MOVEMENT.colliderRadius;
  const nudgeReach = options.nudgeReach ?? DEFAULT_MOVEMENT.nudgeReach;
  const budget = options.budget;

  const sweep = sweepAxis(start, perp, horizontal, sign, budget, maxCoord, player, world, colliderRadius);
  const moved = Math.abs(sweep.target - start);
  const remBudget = budget - moved;

  if (moved > 0 && (!sweep.blocked || remBudget === 0)) {
    result.px = horizontal ? sweep.target : perp;
    result.py = horizontal ? perp : sweep.target;
    result.facing = dir;
    result.moving = true;
    return null;
  }

  if (moved === 0 && canKick && sweep.blocked) {
    const centerLane = tileOf(perp);
    if (sweep.blocked.byLane.get(centerLane) === 'bomb') {
      const { along } = sweep.blocked;
      result.kick = { x: horizontal ? along : centerLane, y: horizontal ? centerLane : along, dir };
      return 'bomb';
    }
  }

  // Corner assist: when a single clipped corner blocks entry into an adjacent open lane within nudgeReach,
  // slide sideways just enough to clear the corner and spend any leftover budget moving forward.
  if (sweep.blocked && remBudget > 0 && nudgeReach > 0 && sweep.blocked.byLane.size === 1) {
    const [[blockedLane, blockedObs]] = sweep.blocked.byLane;
    if (blockedObs !== 'edge') {
      const laneCenter = tileCentre(blockedLane);
      if (perp !== laneCenter) {
        const slideSign = perp > laneCenter ? 1 : -1;
        const openLane = blockedLane + slideSign;
        const clearPerp = laneCenter + slideSign * (HALF_TILE + colliderRadius);
        const dist = Math.abs(clearPerp - perp);
        if (clearPerp >= 0 && clearPerp <= perpMaxCoord && dist <= nudgeReach
            && !blocker(player, world, horizontal, sweep.blocked.along, openLane, colliderRadius)) {
          const sideSweep = sweepAxis(
            perp, sweep.target, !horizontal, slideSign, Math.min(remBudget, dist), perpMaxCoord,
            player, world, colliderRadius,
          );
          const slid = Math.abs(sideSweep.target - perp);
          if (slid > 0) {
            let finalStart = sweep.target;
            const finalPerp = sideSweep.target;
            if (finalPerp === clearPerp && remBudget > slid) {
              const fwd2 = sweepAxis(
                finalStart, finalPerp, horizontal, sign, remBudget - slid, maxCoord,
                player, world, colliderRadius,
              );
              finalStart = fwd2.target;
            }
            result.px = horizontal ? finalStart : finalPerp;
            result.py = horizontal ? finalPerp : finalStart;
            result.facing = dir;
            result.moving = true;
            return null;
          }
        }
      }
    }
  }

  if (moved > 0) {
    result.px = horizontal ? sweep.target : perp;
    result.py = horizontal ? perp : sweep.target;
    result.facing = dir;
    result.moving = true;
    return null;
  }

  return sweep.blocked ? primaryObstacle(sweep.blocked.byLane) : null;
}

export function stepPlayer(player, move, move2, world, options) {
  if (player.reverseCurse && !player.ghost) {
    move = reverseMove(move);
    move2 = reverseMove(move2);
  }
  const { px, py, facing } = player;
  const result = { px, py, facing, moving: false, pushing: false, kick: null };
  if (move === 'none') return result;

  result.facing = move;
  const canKick = (player.kick || player.ghost) && !(player.alive && player.bombPass);
  const obstacle = tryMove(player, move, world, options, result, canKick);
  if (result.moving || result.kick) return result;
  if ((options.move2Fallback ?? DEFAULT_MOVEMENT.move2Fallback) && move2 && move2 !== 'none'
      && isHorizontal(move2) !== isHorizontal(move)) {
    tryMove(player, move2, world, options, result, false);
  }
  result.pushing = !result.moving && (obstacle === 'wall' || obstacle === 'edge');
  return result;
}
