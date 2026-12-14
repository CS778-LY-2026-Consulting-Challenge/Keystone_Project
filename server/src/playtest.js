// Kept outside player state so telemetry never becomes part of a snapshot.
export function startActivity(room, humans) {
  room.activity = new Map(humans.map(player => [player, {
    firstMoveMs: null, afkMs: 0, idleMs: 0, terrainMs: {}, uses: {},
  }]));
}

export function countUse(room, player, kind) {
  let stats = room.activity.get(player);
  if (!stats) {
    stats = { uses: {} };
    room.activity.set(player, stats);
  }
  stats.uses[kind] = (stats.uses[kind] ?? 0) + 1;
}

export function trackActivity(room, client, pending, moved, terrain, tickMs) {
  const stats = room.activity.get(client.player);
  if (moved) stats.firstMoveMs ??= room.tick * tickMs;
  stats.terrainMs[terrain] = (stats.terrainMs[terrain] ?? 0) + tickMs;
  if (client.move !== 'none' || pending?.placeBomb || pending?.throwBomb || pending?.detonate) {
    stats.idleMs = 0;
  } else {
    stats.idleMs += tickMs;
    // Count the whole idle stretch once it reaches ten seconds.
    if (stats.idleMs >= 10000) stats.afkMs += stats.idleMs === 10000 ? 10000 : tickMs;
  }
}

export function activitySummary(room) {
  return Object.fromEntries(Array.from(room.activity, ([player, { idleMs, ...stats }]) => [player.playerId, stats]));
}

export function positions(room) {
  const points = [];
  for (const { connected, player } of room.members) {
    const ghost = player.ghostMode === 'ghost';
    if (connected && (player.hp > 0 || ghost)) {
      points.push([player.playerId, player.x, player.y, Number(ghost)]);
    }
  }
  return points;
}
