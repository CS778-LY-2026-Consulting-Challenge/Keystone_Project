// A tile is 600 units, divisible by the supported step intervals and the ghost speed factor.
// A segment is packed as progress * 4 + direction. Zero means standing at the logical tile centre.
export const MOVE_UNITS = 600;
const HALF_TILE = MOVE_UNITS / 2;
export const MOVE_DIRECTIONS = ['up', 'down', 'left', 'right'];
const AXES = [[0, -1], [0, 1], [-1, 0], [1, 0]];

export function otherMotionCell({ x, y, motion }) {
  const [dx, dy] = AXES[motion % 4];
  const side = motion >= HALF_TILE * 4 ? -1 : 1;
  return [x + dx * side, y + dy * side];
}

// x and y are always the occupied tile. Only the segment is fractional.
// Passable destinations are checked again each tick because bombs and walls can change.
export function advanceMotion(player, move, units, canEnter, blocked) {
  const desired = MOVE_DIRECTIONS.indexOf(move);
  if (desired < 0) {
    player.motion = 0;
    return false;
  }

  const initialX = player.x, initialY = player.y;
  while (units > 0) {
    const progress = Math.floor(player.motion / 4);
    const direction = progress ? player.motion % 4 : desired;
    const [dx, dy] = AXES[direction];
    // Opposite keys reverse on the current line. A perpendicular key takes
    // effect at the next centre, using the remaining distance from this tick.
    const forward = !progress || desired !== (direction ^ 1);
    const farHalf = progress >= HALF_TILE;
    const originX = player.x - (farHalf ? dx : 0);
    const originY = player.y - (farHalf ? dy : 0);
    const targetX = originX + (forward ? dx : 0);
    const targetY = originY + (forward ? dy : 0);
    const facing = MOVE_DIRECTIONS[forward ? direction : direction ^ 1];
    player.facing = facing;
    if ((targetX !== player.x || targetY !== player.y) && !canEnter(targetX, targetY)) {
      player.motion = 0;
      blocked(targetX, targetY, AXES[forward ? direction : direction ^ 1]);
      break;
    }

    const step = Math.min(units, forward ? MOVE_UNITS - progress : progress);
    const next = progress + (forward ? step : -step);
    const passedHalf = next > HALF_TILE || (next === HALF_TILE && forward);
    player.x = originX + (passedHalf ? dx : 0);
    player.y = originY + (passedHalf ? dy : 0);
    // At exactly half a tile, encode the segment in the direction of travel.
    const segmentDirection = next === HALF_TILE && !forward ? direction ^ 1 : direction;
    player.motion = next === 0 || next === MOVE_UNITS ? 0 : next * 4 + segmentDirection;
    units -= step;
  }
  return player.x !== initialX || player.y !== initialY;
}
