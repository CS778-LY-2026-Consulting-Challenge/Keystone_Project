import { createHash, timingSafeEqual } from 'node:crypto';
import express from 'express';
import { TICK_RATE } from './game.js';

// The admin API, mounted at /admin/api. server/ADMIN.md describes it.
const digest = (value) => createHash('sha256').update(value).digest();

export function adminRouter({ game, metrics, token }) {
  // Without a token the API stays closed, so a server started without ADMIN_TOKEN is never open.
  const expected = token?.trim() ? digest(token.trim()) : null;
  const router = express.Router();
  router.use((req, res, next) => {
    // Set first, so every admin response has it, errors included.
    res.set('Cache-Control', 'no-store');
    if (!expected) return res.status(503).json({ error: 'admin api is off: ADMIN_TOKEN is not set' });
    // The token comes only from this header, never from the URL.
    // Everything after "Bearer ", so a token with spaces inside still matches.
    const sent = /^Bearer +(.+)$/i.exec(req.get('Authorization') ?? '')?.[1].trim();
    // Comparing fixed-length digests takes the same time whatever the token.
    if (!sent || !timingSafeEqual(digest(sent), expected)) {
      return res.status(401).set('WWW-Authenticate', 'Bearer').json({ error: 'unauthorized' });
    }
    next();
  });
  router.route('/state')
    .get((req, res) => { res.json(adminState(game, metrics)); })
    .all(methodNotAllowed('GET, HEAD'));
  router.route('/config')
    .post(express.json({ limit: '1kb' }), (req, res) => {
      if (!game.configureGhosts(req.body)) {
        return res.status(400).json({
          error: 'send ghostsEnabled (boolean), ghostBombCooldownMs (integer >= 10000), or both'
        });
      }
      res.json({ nextMatchSettings: game.settings });
    })
    .all(methodNotAllowed('POST'));
  router.use((req, res) => { res.status(404).json({ error: 'not found' }); });
  return router;
}

function methodNotAllowed(allow) {
  return (req, res) => { res.status(405).set('Allow', allow).json({ error: 'method not allowed' }); };
}

export function adminState(game, metrics) {
  const now = game.now();
  const rooms = [...game.rooms.values()].map(room => room.phase === 'lobby' ? lobbyState(room, now) : matchState(room));
  const totals = { rooms: rooms.length, lobby: 0, playing: 0, finished: 0, humans: 0, bots: 0, alive: 0, ghosts: 0 };
  for (const room of rooms) {
    totals[room.phase]++;
    for (const key of ['humans', 'bots', 'alive', 'ghosts']) totals[key] += room[key];
  }
  const { tickDurationMs, cpuPercent, outgoingBytesPerSecond, connections } = metrics;
  return {
    uptimeSeconds: Math.floor(process.uptime()),
    metrics: { tickDurationMs, cpuPercent, outgoingBytesPerSecond, connections },
    nextMatchSettings: game.settings,
    totals,
    rooms
  };
}

function lobbyState(room, now) {
  let countdownMs = null;
  if (room.startRequested) countdownMs = 0;
  else if (room.countdownEndsAt !== null) countdownMs = Math.max(0, Math.ceil(room.countdownEndsAt - now));
  const members = [...room.members];
  return { roomId: room.roomId, inviteCode: room.inviteCode, phase: room.phase,
    humans: members.length, connected: members.filter(client => client.connected).length,
    ready: members.filter(client => client.ready).length, bots: 0, alive: 0, ghosts: 0, countdownMs };
}

function matchState(room) {
  const elapsedMs = room.tick * 1000 / TICK_RATE;
  return { roomId: room.roomId, inviteCode: room.inviteCode, phase: room.phase, matchId: room.matchId,
    humans: room.players.length - room.bots.length,
    connected: [...room.members].filter(client => client.connected).length,
    bots: room.bots.length,
    alive: room.players.filter(player => player.hp > 0).length,
    ghosts: room.players.filter(player => player.ghostMode === 'ghost').length,
    elapsedMs, remainingMs: Math.max(0, room.settings.matchDurationMs - elapsedMs),
    result: room.result, settings: room.settings };
}
