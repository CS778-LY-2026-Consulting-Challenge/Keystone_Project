import { getMap } from './maps.js';
import { createGameServer } from './server.js';
import { fileURLToPath } from 'node:url';
const port = Number(process.env.PORT ?? 3000);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid PORT');
const optMs = (name) => process.env[name] ? Number(process.env[name]) : undefined;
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
const address = await server.listen(port, process.env.HOST || '127.0.0.1');
console.log(`Keystone listening on ${address.address}:${address.port} (/ws, /health)`);
if (!process.env.ADMIN_TOKEN?.trim() && !adminGithub) console.log('Admin authentication is not configured: /admin/api/ answers 503');
for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, async () => { await server.close(); });
