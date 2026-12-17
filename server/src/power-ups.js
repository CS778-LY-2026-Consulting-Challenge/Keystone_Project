// Power-ups (#145). Some breakable walls hide one; blowing up the wall leaves it on the floor, where the first
// eligible player to stand on it picks it up. Each kind is one lowercase tile character in the map, next to '.', '#', '+' and '~'.
export const POWER_UPS = Object.freeze({
  b: 'bomb', // One more bomb at a time.
  r: 'range', // The blast reaches one more tile.
  s: 'speed', // Steps take fewer ticks.
  k: 'kick', // Walking into a bomb sends it sliding.
  p: 'shield', // The next hit costs no heart.
  h: 'heal', // One heart back. It stays on the floor while you have all your hearts.
  d: 'remote', // Rare: the detonate key sets off all your bombs at once.
  x: 'pierce', // Rare: your blasts go through breakable walls, breaking each one.
  t: 'throwGlove', // Rare: the throw key lobs a bomb over walls, bombs and players.
  w: 'bombPass', // Rare: walk through bombs instead of being blocked by them.
  f: 'fastFuse', // Bombs you place detonate with a shorter fuse (#320).
  c: 'skull', // Mischief Skull (#322): applies a random temporary curse that transfers on contact.
});
// Rare kinds. The client draws them with a coloured outline.
export const RARE_POWER_UPS = 'dxtw';
// Power-ups known before Mischief Skull (#322).
export const LEGACY_POWER_UP_TILES = 'brskphdxtwf';
export const POWER_UP_TILES = Object.keys(POWER_UPS).join('');
export const POWER_UP_KINDS = Object.freeze(Object.values(POWER_UPS));
export const DEFAULT_ENABLED_POWER_UPS = Object.freeze(
  Object.fromEntries(POWER_UP_KINDS.map(kind => [kind, kind !== 'throwGlove']))
);
// Share of breakable walls that hide a power-up when a match starts.
export const POWER_UP_SHARE = 0.15;
// How often each kind turns up, relative to the others.
export const POWER_UP_WEIGHTS = Object.freeze({ b: 24, r: 24, s: 14, k: 10, p: 12, h: 16, d: 4, x: 4, t: 4, w: 4, f: 8, c: 6 });
export const START = Object.freeze({
  bombs: 1, range: 1, speed: 0, kick: false, shield: false, remote: false, pierce: false, bombPass: false, throwGlove: false, fastFuse: false,
});
// Range stops after three range power-ups.
export const MAX = Object.freeze({ bombs: 4, range: 4, speed: 2 });
export const BOT_SPEED_LIMIT = 1;
// A kicked bomb moves one tile every this many ticks: 10 tiles a second at 20 Hz.
export const SLIDE_TICKS = 2;
// How many tiles ahead a Throw Glove lobs a bomb before bouncing past blocked tiles (#319).
export const THROW_DISTANCE = 3;

// Mischief Skull (#322) curses: temporary effects that transfer on contact and clear on expiry or knockout.
export const CURSE_TYPES = Object.freeze(['reverse', 'slow', 'no_bomb', 'auto_bomb']);
export const CURSE_DURATION_MS = 8_000;
export const CURSE_TRANSFER_COOLDOWN_MS = 1_000;
export const CURSE_SLOW_EXTRA_TICKS = 2;
const REVERSE_MOVES = Object.freeze({ up: 'down', down: 'up', left: 'right', right: 'left', none: 'none' });

export function isPowerUp(tile) {
  return tile.length === 1 && POWER_UP_TILES.includes(tile);
}

export function isSkull(tile) {
  return tile === 'c';
}

// Picks a curse type deterministically from `roll` in [0, 1).
export function pickCurse(roll) {
  const clamped = Math.min(Math.max(0, Number.isFinite(roll) ? roll : 0), 1 - Number.EPSILON);
  return CURSE_TYPES[Math.min(CURSE_TYPES.length - 1, Math.floor(clamped * CURSE_TYPES.length))];
}

export function reverseMove(move) {
  return REVERSE_MOVES[move] ?? move;
}

// Active curse summary for a living player at `elapsedMs`, or null when uncursed/expired.
export function activeCurse(player, elapsedMs) {
  if (!player || player.hp === 0 || !player.curse) return null;
  const remainingMs = player.curse.expiresAtMs - elapsedMs;
  if (remainingMs <= 0) return null;
  return { type: player.curse.type, remainingMs };
}

export function hasEnabledPowerUps(enabledPowerUps = DEFAULT_ENABLED_POWER_UPS) {
  return POWER_UP_KINDS.some(kind => enabledPowerUps?.[kind] !== false);
}

// Picks a kind for a hidden power-up among the enabled kinds. `roll` is a number in [0, 1).
// Returns null when every power-up kind is disabled.
export function pickPowerUp(roll, enabledPowerUps = DEFAULT_ENABLED_POWER_UPS) {
  let totalWeight = 0;
  let lastEnabled = null;
  for (const [tile, weight] of Object.entries(POWER_UP_WEIGHTS)) {
    if (enabledPowerUps?.[POWER_UPS[tile]] === false) continue;
    totalWeight += weight;
    lastEnabled = tile;
  }
  if (totalWeight === 0) return null;
  let left = roll * totalWeight;
  for (const [tile, weight] of Object.entries(POWER_UP_WEIGHTS)) {
    if (enabledPowerUps?.[POWER_UPS[tile]] === false) continue;
    left -= weight;
    if (left < 0) return tile;
  }
  return lastEnabled;
}

// Gives a player the power-up on a tile. Returns false when it does nothing and should stay on the floor.
export function applyPowerUp(player, tile, maxHearts, isBot = false,
  { allowBombPass = true, allowFastFuse = true, allowCurse = true, elapsedMs = 0, curseRandom = Math.random, curseDurationMs = CURSE_DURATION_MS } = {}) {
  switch (POWER_UPS[tile]) {
    case 'bomb':
      player.maxBombs = Math.min(MAX.bombs, player.maxBombs + 1);
      return true;
    case 'range':
      player.blastRange = Math.min(MAX.range, player.blastRange + 1);
      return true;
    case 'speed':
      if (isBot && player.speed >= BOT_SPEED_LIMIT) return false;
      player.speed = Math.min(MAX.speed, player.speed + 1);
      return true;
    case 'kick':
      player.kick = true;
      return true;
    case 'shield':
      player.shield = true;
      return true;
    case 'remote':
      player.remote = true;
      return true;
    case 'pierce':
      player.pierce = true;
      return true;
    case 'bombPass':
      if (!allowBombPass) return false;
      player.bombPass = true;
      return true;
    case 'throwGlove':
      player.throwGlove = true;
      return true;
    case 'fastFuse':
      if (!allowFastFuse) return false;
      player.fastFuse = true;
      return true;
    case 'heal':
      if (player.hp >= maxHearts) return false;
      player.hp++;
      return true;
    case 'skull':
      if (!allowCurse) return false;
      player.curse = {
        type: pickCurse(curseRandom()),
        expiresAtMs: elapsedMs + curseDurationMs,
        transferCooldownUntilMs: elapsedMs,
      };
      return true;
    default:
      return false;
  }
}

// What a snapshot says about one player's power-ups.
export function powerUpState({
  maxBombs, blastRange, speed, kick, shield, remote = false, pierce = false, bombPass = false, throwGlove = false, fastFuse = false,
}) {
  return { bombs: maxBombs, range: blastRange, speed, kick, shield, remote, pierce, bombPass, throwGlove, fastFuse };
}

// The power-ups a knocked-out player drops (#270): one tile for each pick-up above the start, in a fixed order.
// Heal is never held, so it never drops.
export function droppedPowerUps(player, start = START) {
  const tiles = [];
  for (let i = start.bombs; i < player.maxBombs; i++) tiles.push('b');
  for (let i = start.range; i < player.blastRange; i++) tiles.push('r');
  for (let i = start.speed; i < player.speed; i++) tiles.push('s');
  if (player.kick) tiles.push('k');
  if (player.shield) tiles.push('p');
  if (player.remote) tiles.push('d');
  if (player.pierce) tiles.push('x');
  if (player.throwGlove) tiles.push('t');
  if (player.bombPass) tiles.push('w');
  if (player.fastFuse) tiles.push('f');
  return tiles;
}

export function hasDefaultPowerUps(player, start = START) {
  return player.maxBombs === start.bombs && player.blastRange === start.range && player.speed === start.speed &&
    !player.kick && !player.shield && !player.remote && !player.pierce && !player.bombPass && !player.throwGlove && !player.fastFuse;
}
