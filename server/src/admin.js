import express from 'express';
import { createAdminAuth } from './admin-auth.js';
import { EVENT_LIMIT } from './event-log.js';
import { BOT_DIFFICULTIES } from './bots.js';
import { COLLAPSE_WARNING_MS, MAX_BOTS, MIN_GHOST_BOMB_COOLDOWN_MS, playerCounts, TICK_RATE } from './game.js';
import { POWER_UP_KINDS } from './power-ups.js';
import { SELF_DESTRUCT_SHAPES, SKILL_LIMITS } from './skills.js';

// The admin API, mounted at /admin/api. server/ADMIN.md describes it.
export function adminRouter({ game, metrics, eventLog, saveGhostConfig, token, authorize }) {
  const router = express.Router();
  router.use(authorize ?? createAdminAuth({ token }).authorize);
  router.route('/state')
    .get((req, res) => { res.json(adminState(game, metrics)); })
    .all(methodNotAllowed('GET, HEAD'));
  const json = express.json({ limit: '1kb' });
  router.route('/config')
    .post(json, (req, res) => {
      if (!game.configure(req.body, saveGhostConfig)) {
        return res.status(400).json({
          error: `send any of ghostsEnabled (boolean), ghostBombCooldownMs (integer >= ${MIN_GHOST_BOMB_COOLDOWN_MS}), `
            + `botFillEnabled (boolean), maxBots (integer from 0 to ${MAX_BOTS}), `
            + `collapseStartMs (integer >= ${COLLAPSE_WARNING_MS}), collapseIntervalMs (integer >= ${COLLAPSE_WARNING_MS}, `
            + `last wave <= ${game.settings.matchDurationMs} ms), `
            + 'botMix (null, or whole percentages for beginner, regular and advanced that add up to 100), '
            + `enabledPowerUps (non-empty object of booleans for ${POWER_UP_KINDS.join(', ')}), `
            + `skills (any of ${Object.keys(SKILL_LIMITS).join(', ')} as whole numbers within skillLimits from `
            + `GET /admin/api/state, and selfDestructShape: ${SELF_DESTRUCT_SHAPES.join(', ')}) and `
            + 'movement (null for grid movement, or { mode: "free" } with optional maxUnitsPerTick 1-239, '
            + 'colliderRadius 1-120, nudgeReach 0-120, move2Fallback boolean and hurtRadius 0-120, on maps up to 273 tiles wide and high)'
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
  const findRoom = roomId => typeof roomId === 'string' && roomId
    ? [...game.rooms.values()].find(room => room.roomId === roomId) : undefined;
  router.route('/bots')
    .get((req, res) => {
      const { roomId } = req.query;
      if (typeof roomId !== 'string' || !roomId) return res.status(400).json({ error: 'send roomId from GET /admin/api/state' });
      const room = findRoom(roomId);
      if (!room) return res.status(404).json({ error: 'room not found' });
      if (room.phase === 'lobby') return res.status(409).json({ error: 'bots join when the match starts', phase: room.phase });
      res.json({ roomId, matchId: room.matchId, phase: room.phase, bots: game.botList(room) });
    })
    .all(methodNotAllowed('GET, HEAD'));
  router.route('/bots/difficulty')
    .post(json, (req, res) => {
      const { roomId, matchId, difficulty, playerId, ...rest } = req.body ?? {};
      if (typeof roomId !== 'string' || !roomId || typeof matchId !== 'string' || !matchId || !BOT_DIFFICULTIES.includes(difficulty)
        || (playerId !== undefined && !Number.isSafeInteger(playerId)) || Object.keys(rest).length > 0) {
        return res.status(400).json({
          error: `send roomId, matchId, difficulty (${BOT_DIFFICULTIES.join(', ')}) and optionally one bot's playerId`
        });
      }
      const room = findRoom(roomId);
      if (!room) return res.status(404).json({ error: 'room not found' });
      if (room.matchId !== matchId) {
        return res.status(409).json({ error: 'the room has moved on to another match', phase: room.phase,
          matchId: room.matchId ?? null });
      }
      if (room.phase !== 'playing') return res.status(409).json({ error: 'the match is not running', phase: room.phase });
      const changed = game.setBotDifficulty(room, difficulty, playerId);
      if (changed === null) return res.status(404).json({ error: 'bot not found' });
      res.json({ changed, bots: game.botList(room) });
    })
    .all(methodNotAllowed('POST'));
  router.route('/bots/mix')
    .post(json, (req, res) => {
      const { roomId, matchId, beginner, regular, advanced, ...rest } = req.body ?? {};
      const mix = { beginner, regular, advanced };
      if (typeof roomId !== 'string' || !roomId || typeof matchId !== 'string' || !matchId || Object.keys(rest).length > 0
        || !BOT_DIFFICULTIES.every(tier => Number.isSafeInteger(mix[tier]) && mix[tier] >= 0)) {
        return res.status(400).json({ error: 'send roomId, matchId and whole bot counts for beginner, regular and advanced' });
      }
      const room = findRoom(roomId);
      if (!room) return res.status(404).json({ error: 'room not found' });
      if (room.matchId !== matchId) {
        return res.status(409).json({ error: 'the room has moved on to another match', phase: room.phase,
          matchId: room.matchId ?? null });
      }
      if (room.phase !== 'playing') return res.status(409).json({ error: 'the match is not running', phase: room.phase });
      if (!game.setBotMix(room, mix)) {
        return res.status(400).json({ error: `the counts must add up to the ${room.botControllers.size} bots in this match` });
      }
      res.json({ bots: game.botList(room) });
    })
    .all(methodNotAllowed('POST'));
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
    metricHistory: metrics.history,
    nextMatchSettings: game.settings,
    // The range of each class skill value (#430), for the Skills tab.
    skillLimits: SKILL_LIMITS,
    // A small map can skip slots whose inset did not grow. Keep the original
    // interval offsets so a draft schedule can be previewed without saving it.
    collapseWaveOffsets: game.collapseWaves.map(wave =>
      (wave.atMs - game.settings.collapseStartMs) / game.settings.collapseIntervalMs),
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
  return { roomId: room.roomId, inviteCode: room.inviteCode, ...(room.playtest && { playtest: true }), phase: room.phase,
    humans: members.length, connected: members.filter(client => client.connected).length,
    ready: members.filter(client => client.ready).length, bots: 0, alive: 0, ghosts: 0, countdownMs };
}

function matchState(room) {
  const elapsedMs = room.tick * 1000 / TICK_RATE;
  return { roomId: room.roomId, inviteCode: room.inviteCode, ...(room.playtest && { playtest: true }), phase: room.phase, matchId: room.matchId,
    ...playerCounts(room),
    elapsedMs, remainingMs: Math.max(0, room.settings.matchDurationMs - elapsedMs),
    result: room.result, settings: room.settings };
}
