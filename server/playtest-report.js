// Offline only. Run with node server/playtest-report.js events.jsonl
import { createReadStream } from 'node:fs';
import { createInterface } from 'node:readline';
import { pathToFileURL } from 'node:url';

function increment(counts, key) {
  counts[key] = (counts[key] ?? 0) + 1;
}

function playerStats(seat, streak) {
  return { ...seat, consecutiveMatches: streak, bombs: 0, bombsHittingOthers: 0, ghostBombs: 0,
    damageTaken: 0, damageDealt: 0, ghostBombDamage: 0, kills: 0, selfKnockouts: 0,
    healingTiles: 0, pickups: {}, uses: {}, choices: [], disconnects: 0, resumableDrops: 0,
    reconnectMs: [], pings: [], lowFpsMs: 0, snapshots: 0, skippedTicks: 0 };
}

function summarize(player) {
  const { pings, ...stats } = player;
  pings.sort((a, b) => a - b);
  if (pings.length) {
    stats.pingMs = { samples: pings.length, mean: pings.reduce((a, b) => a + b) / pings.length,
      p95: pings[Math.ceil(pings.length * 0.95) - 1], max: pings.at(-1) };
  }
  stats.hitRate = stats.bombs ? stats.bombsHittingOthers / stats.bombs : null;
  stats.resumeRate = stats.resumableDrops ? stats.reconnectMs.length / stats.resumableDrops : null;
  return stats;
}

// Count assigned seats, including knocked-out bots, across admin difficulty changes.
function updateTiers(match, event) {
  const elapsed = (event.tick - match.tierTick) * match.tickMs;
  match.tierTick = event.tick;
  for (const [tier, count] of Object.entries(match.tiers)) {
    match.botMs[tier] = (match.botMs[tier] ?? 0) + elapsed * count;
  }
  if (event.type === 'bot_mix') {
    const { beginner, regular, advanced } = event;
    match.tiers = { beginner, regular, advanced };
  } else if (event.type === 'bot_difficulty') {
    if (event.playerId === undefined) match.tiers = { [event.difficulty]: event.bots };
    else if (event.previousDifficulty) {
      match.tiers[event.previousDifficulty]--;
      increment(match.tiers, event.difficulty);
    }
  }
}

export async function report(events) {
  const matches = new Map();
  const replays = new Map();
  const bombs = new Map();
  let skippedSamples = 0;
  for await (const e of events) {
    skippedSamples += e.skippedSamplesBefore ?? 0;
    const { matchId, roomId, playerId, type } = e;
    if (type === 'match_start' && e.participants) {
      const players = {}, tiers = {};
      for (const seat of e.participants) {
        if (seat.difficulty) increment(tiers, seat.difficulty);
        const key = roomId + '/' + seat.playerId;
        const previous = replays.get(key);
        if (previous) previous.nextMatchId = matchId;
        replays.delete(key);
        players[seat.playerId] = playerStats(seat, (previous?.consecutiveMatches ?? 0) + 1);
      }
      matches.set(matchId, { matchId, map: e.map, gitSha: e.gitSha, startedAt: e.at, players,
        tickMs: e.tickMs ?? 50, tiers, tierTick: 0, botMs: {},
        killsByMatchup: {}, botKillsByDifficulty: {}, movement: {}, ghostMovement: {}, deaths: {},
        placements: {}, pickups: {} });
      bombs.set(matchId, new Map());
      continue;
    }
    const match = matches.get(matchId);
    if (!match) continue;
    if (type === 'bot_mix' || type === 'bot_difficulty' || type === 'match_end') updateTiers(match, e);
    if (type === 'positions') {
      for (const [, x, y, ghost] of e.points) increment(ghost ? match.ghostMovement : match.movement, [x, y]);
      continue;
    }
    if (type === 'match_end') {
      Object.assign(match, { endedAt: e.at, reason: e.reason, elapsedMs: e.elapsedMs, winnerSquadId: e.winnerSquadId });
      for (const player of Object.values(match.players)) {
        const { uses, ...activity } = e.activity?.[player.playerId] ?? {};
        Object.assign(player.uses, uses);
        Object.assign(player, activity);
        player.survivalMs ??= e.elapsedMs;
        player.ghostMs = e.ghostMsByPlayer?.[player.playerId] ?? 0;
      }
      bombs.delete(matchId);
      continue;
    }
    const player = match.players[playerId];
    if (!player) continue;
    const attacker = match.players[e.ownerPlayerId];
    if (type === 'bomb' || type === 'ghost_bomb') {
      player.bombs++;
      player.firstBombMs ??= e.tick * match.tickMs;
      if (type === 'ghost_bomb') player.ghostBombs++;
      bombs.get(matchId).set(e.bombId, { player, ghost: type === 'ghost_bomb', hit: false });
      increment(match.placements, [e.x, e.y]);
    } else if (type === 'hit') {
      player.damageTaken += e.damage;
      if (e.damage === 0) increment(player.uses, 'shield');
      if (attacker && attacker !== player) attacker.damageDealt += e.damage;
      const bomb = bombs.get(matchId)?.get(e.bombId);
      if (bomb && bomb.player !== player) {
        if (!bomb.hit) bomb.player.bombsHittingOthers++;
        bomb.hit = true;
        if (bomb.ghost) bomb.player.ghostBombDamage += e.damage;
      }
    } else if (type === 'knockout') {
      player.knockoutAt = e.at;
      player.survivalMs = e.survivalMs;
      player.cause = e.cause;
      increment(match.deaths, [e.x, e.y]);
      if (attacker === player) player.selfKnockouts++;
      else if (attacker) {
        attacker.kills++;
        increment(match.killsByMatchup, attacker.playerKind + '->' + player.playerKind);
        if (e.attackerDifficulty) increment(match.botKillsByDifficulty, e.attackerDifficulty);
      }
    } else if (type === 'heal') player.healingTiles++;
    else if (type === 'pickup') {
      increment(player.pickups, e.powerUp);
      if (e.powerUp === 'h') increment(player.uses, 'heal');
      if (e.powerUp === 'c') increment(player.uses, 'skull');
      increment(match.pickups, [e.x, e.y]);
    } else if (type === 'ghost_choice') player.choices.push(e.choice);
    else if (type === 'client_sample') {
      player.pings.push(e.pingMs);
      player.minFps = Math.min(player.minFps ?? Infinity, e.fps, e.minFps ?? Infinity);
      player.lowFpsMs += e.lowFpsMs ?? 0;
      player.maxSnapshotGapMs = Math.max(player.maxSnapshotGapMs ?? 0, e.maxSnapshotGapMs ?? 0);
      if (e.maxFrameMs !== undefined) player.maxFrameMs = Math.max(player.maxFrameMs ?? 0, e.maxFrameMs);
      if (e.maxSnapshotsPerFrame !== undefined) {
        player.maxSnapshotsPerFrame = Math.max(player.maxSnapshotsPerFrame ?? 0, e.maxSnapshotsPerFrame);
      }
      player.skippedTicks += e.skippedTicks ?? 0;
      player.snapshots += e.snapshots ?? 0;
    } else if (type === 'join' && e.resumed) {
      player.reconnectMs.push(e.reconnectMs);
      delete player.exitAfterKnockoutMs;
    } else if (type === 'leave' || type === 'play_again') {
      if (type === 'play_again') {
        player.playAgain = true;
        replays.set(e.nextRoomId + '/' + e.nextPlayerId, player);
      }
      else if (!e.voluntary) player.disconnects++;
      if (e.resumable) player.resumableDrops++;
      if (player.knockoutAt) player.exitAfterKnockoutMs = Date.parse(e.at) - Date.parse(player.knockoutAt);
    }
  }
  for (const match of matches.values()) {
    match.players = Object.values(match.players).map(summarize);
    const decisions = match.players.filter(p => p.choices.length);
    match.firstChoices = { responses: decisions.length, ghostShare: decisions.length
      ? decisions.filter(p => p.choices[0] === 'ghost').length / decisions.length : null };
    if (match.endedAt) {
      match.killsPerBotMinute = Object.fromEntries(Object.entries(match.botMs).map(([tier, ms]) =>
        [tier, ms ? (match.botKillsByDifficulty[tier] ?? 0) * 60000 / ms : null]));
    }
    delete match.tierTick;
    delete match.tiers;
  }
  return { skippedSamples, matches: [...matches.values()] };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (!process.argv[2]) throw new Error('Expected a JSONL log path');
  const lines = createInterface({ input: createReadStream(process.argv[2]), crlfDelay: Infinity });
  async function* events() {
    for await (const line of lines) if (line.trim()) yield JSON.parse(line);
  }
  console.log(JSON.stringify(await report(events()), null, 2));
}
