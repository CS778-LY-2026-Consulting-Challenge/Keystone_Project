// Position geometry for free movement (#360). Positions are integer units, 240 per tile, with tile (x, y)
// centred on (x * 240, y * 240). Combat, terrain and movement all use these primitives, so the rules in
// shared/protocol-v0.md#free-movement-360 live in one place. shared/movement-vectors.json has the test vectors.

export const UNITS_PER_TILE = 240;
export const HALF_TILE = UNITS_PER_TILE / 2;
export const DEFAULT_HURT_RADIUS = 48;

// The tile a coordinate belongs to. A coordinate exactly half way between two tiles belongs to the one towards +x or +y.
export function tileOf(units) {
  return Math.floor((units + HALF_TILE) / UNITS_PER_TILE);
}

export function tileCentre(tile) {
  return tile * UNITS_PER_TILE;
}

export function centerTile(px, py) {
  return { x: tileOf(px), y: tileOf(py) };
}

// Whether the one-tile collider at (px, py) overlaps tile (tx, ty).
export function overlaps(px, py, tx, ty) {
  return Math.abs(px - tx * UNITS_PER_TILE) < UNITS_PER_TILE && Math.abs(py - ty * UNITS_PER_TILE) < UNITS_PER_TILE;
}

// The one or two tiles the collider overlaps. At least one axis is always on a lane, so it is never more than two.
export function colliderTiles(px, py) {
  const xs = axisTiles(px, HALF_TILE);
  const ys = axisTiles(py, HALF_TILE);
  const tiles = [];
  for (const y of ys) for (const x of xs) tiles.push({ x, y });
  return tiles;
}

// Whether a blast or an erupting vent on tile (cx, cy) hits a player at (px, py).
export function hitsTile(px, py, cx, cy, hurtRadius = DEFAULT_HURT_RADIUS) {
  if (hurtRadius === 0) return tileOf(px) === cx && tileOf(py) === cy;
  const reach = HALF_TILE + hurtRadius;
  return Math.abs(px - cx * UNITS_PER_TILE) < reach && Math.abs(py - cy * UNITS_PER_TILE) < reach;
}

// Every tile a blast could hit the player on, sorted by y then x. Callers drop tiles outside the map.
export function hurtTiles(px, py, hurtRadius = DEFAULT_HURT_RADIUS) {
  if (hurtRadius === 0) return [centerTile(px, py)];
  const xs = axisTiles(px, hurtRadius);
  const ys = axisTiles(py, hurtRadius);
  const tiles = [];
  for (const y of ys) for (const x of xs) tiles.push({ x, y });
  return tiles;
}

// The tiles c with |units - c * 240| < 120 + extra, in ascending order.
function axisTiles(units, extra) {
  const reach = HALF_TILE + extra;
  const first = Math.floor((units - reach) / UNITS_PER_TILE) + 1;
  const last = Math.ceil((units + reach) / UNITS_PER_TILE) - 1;
  const tiles = [];
  for (let c = first; c <= last; c++) tiles.push(c);
  return tiles;
}
