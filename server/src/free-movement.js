import { DEFAULT_HURT_RADIUS, HALF_TILE, overlaps, tileCentre, tileOf, UNITS_PER_TILE } from './geometry.js';
import { reverseMove } from './power-ups.js';

export const DEFAULT_MOVEMENT = Object.freeze({
  mode: 'free', unitsPerTile: UNITS_PER_TILE, maxUnitsPerTick: 144,
  nudgeReach: HALF_TILE, move2Fallback: true, hurtRadius: DEFAULT_HURT_RADIUS,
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
    ['nudgeReach', HALF_TILE, UNITS_PER_TILE - 1],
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

// Use the same sweep for both axes, mapping (along, lane) back to map coordinates here.
function blocker(player, world, horizontal, along, lane) {
  const x = horizontal ? along : lane;
  const y = horizontal ? lane : along;
  const obstacle = world.blockerAt(x, y);
  if (obstacle) return obstacle;
  if ((player.alive && player.bombPass) || overlaps(player.px, player.py, x, y)) return null;
  const bomb = world.bombAt(x, y);
  if (!bomb) return null;
  return bomb.sliding ? 'sliding' : 'bomb';
}

function laneOpen(player, world, horizontal, tile, lane, sign) {
  return !blocker(player, world, horizontal, tile, lane) && !blocker(player, world, horizontal, tile + sign, lane);
}

// Write successful moves into the one result for this tick. On failure report the blocking tile's kind.
function tryMove(player, dir, world, { budget, nudgeReach = DEFAULT_MOVEMENT.nudgeReach }, result, canKick) {
  const horizontal = isHorizontal(dir);
  const sign = dir === 'right' || dir === 'down' ? 1 : -1;
  const start = horizontal ? player.px : player.py;
  const perpendicular = horizontal ? player.py : player.px;
  let lane = tileOf(perpendicular);
  let aligned = perpendicular;

  if (perpendicular !== tileCentre(lane)) {
    const tile = tileOf(start);
    if (!laneOpen(player, world, horizontal, tile, lane, sign)) {
      const other = lane + Math.sign(perpendicular - tileCentre(lane));
      if (Math.abs(tileCentre(other) - perpendicular) > nudgeReach || !laneOpen(player, world, horizontal, tile, other, sign)) {
        return blocker(player, world, horizontal, tile + sign, lane);
      }
      lane = other;
    }
    const offset = tileCentre(lane) - perpendicular;
    const distance = Math.min(budget, Math.abs(offset));
    aligned += Math.sign(offset) * distance;
    budget -= distance;
  }

  // The collider enters each tile as soon as its centre passes the preceding tile centre.
  let target = start + sign * budget;
  let previous = sign > 0 ? Math.floor(start / UNITS_PER_TILE) : Math.ceil(start / UNITS_PER_TILE);
  for (; sign * (target - tileCentre(previous)) > 0; previous += sign) {
    const tile = previous + sign;
    const obstacle = blocker(player, world, horizontal, tile, lane);
    if (!obstacle) continue;
    const limit = tileCentre(previous);
    target = sign > 0 ? Math.max(start, limit) : Math.min(start, limit);
    if (target === start && aligned === perpendicular) {
      if (canKick && obstacle === 'bomb') {
        result.kick = { x: horizontal ? tile : lane, y: horizontal ? lane : tile, dir };
      }
      return obstacle;
    }
    break;
  }

  result.px = horizontal ? target : aligned;
  result.py = horizontal ? aligned : target;
  result.facing = dir;
  result.moving = true;
  return null;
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
