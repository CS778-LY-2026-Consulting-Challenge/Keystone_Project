import { createHash, timingSafeEqual } from 'node:crypto';
import express from 'express';
import { EVENT_LIMIT } from './event-log.js';
import { MIN_GHOST_BOMB_COOLDOWN_MS, playerCounts, TICK_RATE } from './game.js';

// The admin API, mounted at /admin/api. server/ADMIN.md describes it.
const digest = (value) => createHash('sha256').update(value).digest();

export function adminRouter({ game, metrics, eventLog, saveGhostConfig, token }) {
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
  const json = express.json({ limit: '1kb' });
  router.route('/config')
    .post(json, (req, res) => {
      if (!game.configureGhosts(req.body, saveGhostConfig)) {
        return res.status(400).json({
          error: `send ghostsEnabled (boolean), ghostBombCooldownMs (integer >= ${MIN_GHOST_BOMB_COOLDOWN_MS}), or both`
        });
      }
      res.json({ nextMatchSettings: game.settings });
    })
    .all(methodNotAllowed('POST'));
  for (const command of ['start', 'reset', 'end']) {
    router.route(`/match/${command}`)
      .post(json, (req, res) => {
        const { roomId, matchId } = req.body ?? {};
        if (typeof roomId !== 'string' || !roomId.trim() || (matchId !== undefined && typeof matchId !== 'string')) {
          return res.status(400).json({ error: 'send roomId and, optionally, matchId from GET /admin/api/state' });
        }
        const room = [...game.rooms.values()].find(room => room.roomId === roomId);
        if (!room) return res.status(404).json({ error: 'room not found' });
        // A matchId pins the command to the match the operator saw, so a confirmation that
        // outlives that match cannot reset or end the one that replaced it.
        if (matchId !== undefined && room.matchId !== matchId) {
          return res.status(409).json({ error: 'the room has moved on to another match', phase: room.phase,
            matchId: room.matchId ?? null });
        }
        if (!game.controlMatch(room, command)) {
          return res.status(409).json({ error: `cannot ${command} this room`, phase: room.phase });
        }
        res.json(matchState(room));
      })
      .all(methodNotAllowed('POST'));
  }
  router.route('/events')
    .get((req, res) => {
      const { limit = '50', matchId } = req.query;
      if (typeof limit !== 'string' || !/^\d+$/.test(limit) || Number(limit) < 1 || Number(limit) > EVENT_LIMIT) {
        return res.status(400).json({ error: `limit must be an integer from 1 to ${EVENT_LIMIT}` });
      }
      if (matchId === undefined) return res.json({ events: eventLog.recent(Number(limit)) });
      if (typeof matchId !== 'string' || !matchId.trim()) {
        return res.status(400).json({ error: 'matchId must be a single non-empty string' });
      }
      const room = [...game.rooms.values()].find(room => room.matchId === matchId);
      if (!room) return res.status(404).json({ error: 'match not found' });
      res.json({ events: eventLog.recentForMatch(room, Number(limit)) });
    })
    .all(methodNotAllowed('GET, HEAD'));
  router.route('/log')
    .get(async (req, res, next) => {
      await eventLog.flush();
      res.download(eventLog.path, 'events.jsonl', { dotfiles: 'allow', headers: {
        'Content-Type': 'application/x-ndjson', 'Cache-Control': 'no-store'
      } }, error => { if (error) next(error); });
    })
    .all(methodNotAllowed('GET, HEAD'));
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
  const {
    tickDurationMs, cpuPercent, outgoingBytesPerSecond,
    memoryRssBytes, memoryHeapUsedBytes, connections, reconnects
  } = metrics;
  return {
    uptimeSeconds: Math.floor(process.uptime()),
    metrics: {
      tickDurationMs, cpuPercent, outgoingBytesPerSecond,
      memoryRssBytes, memoryHeapUsedBytes, connections, reconnects
    },
    nextMatchSettings: game.settings,
    totals,
    rooms,
    recentResults: game.recentResults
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
    ...playerCounts(room),
    elapsedMs, remainingMs: Math.max(0, room.settings.matchDurationMs - elapsedMs),
    result: room.result, settings: room.settings };
}
