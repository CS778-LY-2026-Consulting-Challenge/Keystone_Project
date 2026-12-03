import { getMap } from './maps.js';
import { createGameServer } from './server.js';
const port = Number(process.env.PORT ?? 3000);
if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid PORT');
const optMs = (name) => process.env[name] ? Number(process.env[name]) : undefined;
const server = createGameServer({
  movementSpeed: Number(process.env.MOVEMENT_SPEED ?? 5),
  inviteBaseUrl: process.env.INVITE_BASE_URL || undefined,
  collapseStartMs: optMs('COLLAPSE_START_MS'),
  collapseIntervalMs: optMs('COLLAPSE_INTERVAL_MS'),
  matchDurationMs: optMs('MATCH_DURATION_MS'),
  map: getMap(process.env.MAP_NAME || 'island'),
});
const address = await server.listen(port, process.env.HOST || '127.0.0.1');
console.log(`Keystone listening on ${address.address}:${address.port} (/ws, /health)`);
for (const signal of ['SIGINT', 'SIGTERM']) process.once(signal, async () => { await server.close(); });
