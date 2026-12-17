import { getMap } from './maps.js';
import { createGameServer } from './server.js';
import { fileURLToPath } from 'node:url';
import { normalizeMovement } from './free-movement.js';
const port = Number(process.env.PORT ?? 3000);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid PORT');
const optMs = (name) => process.env[name] ? Number(process.env[name]) : undefined;
// Free movement (#361, #363) is the default for new matches; set MOVEMENT_MODE=grid to use grid movement.
const movementMode = process.env.MOVEMENT_MODE?.trim() || 'free';
if (!['free', 'grid'].includes(movementMode)) throw new Error('MOVEMENT_MODE must be free or grid');
const optInt = (name) => process.env[name]?.trim() ? Number(process.env[name]) : undefined;
const move2Fallback = process.env.MOVE2_FALLBACK?.trim();
if (movementMode === 'free' && move2Fallback && !['true', 'false'].includes(move2Fallback)) {
  throw new Error('MOVE2_FALLBACK must be true or false');
}
const movementOverrides = Object.entries({
  maxUnitsPerTick: optInt('MOVE_MAX_UNITS_PER_TICK'), colliderRadius: optInt('MOVE_COLLIDER_RADIUS'),
  nudgeReach: optInt('MOVE_NUDGE_REACH'),
  move2Fallback: move2Fallback ? move2Fallback === 'true' : undefined, hurtRadius: optInt('HURT_RADIUS'),
}).filter(([, value]) => value !== undefined);
// Throws a RangeError that names the setting when a value is out of range. The overrides only apply to free movement.
const movement = movementMode === 'free' ? normalizeMovement({ mode: 'free', ...Object.fromEntries(movementOverrides) }) : null;
const githubFields = {
  clientId: process.env.ADMIN_GITHUB_CLIENT_ID,
  clientSecret: process.env.ADMIN_GITHUB_CLIENT_SECRET,
  callbackUrl: process.env.ADMIN_GITHUB_CALLBACK_URL,
  allowedUserIds: process.env.ADMIN_GITHUB_ALLOWED_USER_IDS?.split(',').map(id => id.trim()).filter(Boolean),
};
const adminGithub = ['ADMIN_GITHUB_CLIENT_ID', 'ADMIN_GITHUB_CLIENT_SECRET', 'ADMIN_GITHUB_CALLBACK_URL',
  'ADMIN_GITHUB_ALLOWED_USER_IDS'].some(key => process.env[key]?.trim()) ? githubFields : undefined;
const server = createGameServer({
  movementSpeed: Number(process.env.MOVEMENT_SPEED ?? 5),
  inviteBaseUrl: process.env.INVITE_BASE_URL || undefined,
  collapseStartMs: optMs('COLLAPSE_START_MS'),
  collapseIntervalMs: optMs('COLLAPSE_INTERVAL_MS'),
  matchDurationMs: optMs('MATCH_DURATION_MS'),
  matchmakingWaitMs: optMs('MATCHMAKING_WAIT_MS'),
  matchmakingLobbyCountdownMs: optMs('MATCHMAKING_LOBBY_COUNTDOWN_MS'),
  map: getMap(process.env.MAP_NAME || 'island'),
  powerUpShare: process.env.POWER_UP_SHARE ? Number(process.env.POWER_UP_SHARE) : undefined,
  adminToken: process.env.ADMIN_TOKEN,
  adminGithub,
  eventLogPath: process.env.EVENT_LOG_PATH || fileURLToPath(new URL('../data/playtest.jsonl', import.meta.url)),
  ghostConfigPath: process.env.GHOST_CONFIG_PATH || fileURLToPath(new URL('../data/ghost-config.json', import.meta.url)),
});
// Settings for the next match, like the admin API, which can change them again later.
if (movement && !server.game.configure({ movement })) {
  throw new Error('MOVEMENT_MODE=free needs a map at most 273 tiles wide and high');
}
const address = await server.listen(port, process.env.HOST || '127.0.0.1');
console.log(`Keystone listening on ${address.address}:${address.port} (/ws, /health), ${movementMode} movement`);
if (!process.env.ADMIN_TOKEN?.trim() && !adminGithub) console.log('Admin authentication is not configured: /admin/api/ answers 503');
for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, async () => { await server.close(); });
