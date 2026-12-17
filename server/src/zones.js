import { shuffle } from './roster.js';

export function regionOfRole(role) {
  if (role <= 0) return 0;
  return Math.ceil(role / 3);
}

// Layout for the two existing maps. Future maps can supply their own roles and barrier lists.
// Role 0 is the center. Assign permanent walls a role too, since throws can pass over them.
export function withZones(map) {
  const { width, height, tiles } = map;
  const island = map.name === 'island';
  const roles = Array.from(tiles, (_, i) => {
    const x = i % width - (width - 1) / 2;
    const y = Math.floor(i / width) - (height - 1) / 2;
    const dx = Math.abs(x), dy = Math.abs(y);
    if (island ? Math.max(dx, dy) < 12 && dx + dy < 17 : Math.max(dx, dy) < 15) return 0;
    if (island) return 1 + Math.floor((Math.atan2(x, -y) * 9 / (2 * Math.PI) + 9.5 + 343 / 360) % 9);
    // Follow the arena's block passages so the divider leaves no isolated pockets.
    const north = y < -21 || (dx < 10 && y < -15);
    if (north) return 1;
    return x < 0 ? 2 : 3;
  });
  const outer = [], center = [], majorOuter = [], minorOuter = [];
  for (let i = 0; i < tiles.length; i++) {
    if (!roles[i] || tiles[i] === '#') continue;
    const neighbors = [roles[i - width], roles[i + width]];
    if (i % width > 0) neighbors.push(roles[i - 1]);
    if (i % width < width - 1) neighbors.push(roles[i + 1]);
    // Seal each boundary on one side only. Center takes priority at junctions.
    if (neighbors.includes(0)) center.push(i);
    else if (neighbors.some(role => role > roles[i])) {
      outer.push(i);
      if (island) {
        const reg = regionOfRole(roles[i]);
        if (neighbors.some(role => role > 0 && regionOfRole(role) !== reg)) majorOuter.push(i);
        else minorOuter.push(i);
      }
    }
  }
  if (!island) {
    return Object.freeze({ ...map, zones: Object.freeze({
      roles: Object.freeze(roles), outer: Object.freeze(outer), center: Object.freeze(center)
    }) });
  }
  const inner = roles.map((r, i) => r > 0 && Math.hypot(i % width - (width - 1) / 2, Math.floor(i / width) - (height - 1) / 2) < 33.25);
  const taken = new Set([...outer, ...center]);
  const early = roles.flatMap((r, i) => r && !inner[i] && tiles[i] !== '#' && !taken.has(i) &&
    [i - 1, i + 1, i - width, i + width].some(j => inner[j]) ? [i] : []);
  const deep = roles.map((r, i) => r > 0 && Math.hypot(i % width - (width - 1) / 2, Math.floor(i / width) - (height - 1) / 2) < 24.25);
  const middle = roles.flatMap((r, i) => r && !deep[i] && tiles[i] !== '#' && !taken.has(i) &&
    [i - 1, i + 1, i - width, i + width].some(j => deep[j]) ? [i] : []);
  outer.push(...early, ...middle);
  return Object.freeze({ ...map, zones: Object.freeze({
    inner: Object.freeze(inner), early: Object.freeze(early), deep: Object.freeze(deep), middle: Object.freeze(middle),
    majorOuter: Object.freeze(majorOuter), minorOuter: Object.freeze(minorOuter),
    roles: Object.freeze(roles), outer: Object.freeze(outer), center: Object.freeze(center),
    anchor: 50 * width + 50
  }) });
}

export function zoneSchedule(layout, { zonesEnabled = true, zoneWarningMs = 5000,
  outerZoneOpenMs = layout?.early ? 70000 : 45000, centerZoneOpenMs = layout?.early ? 115000 : 90000 }) {
  if (typeof zonesEnabled !== 'boolean' ||
      ![zoneWarningMs, outerZoneOpenMs, centerZoneOpenMs].every(Number.isSafeInteger) ||
      zoneWarningMs < 1000 || outerZoneOpenMs < zoneWarningMs || centerZoneOpenMs < outerZoneOpenMs) {
    throw new Error('Invalid zone settings');
  }
  if (!layout || !zonesEnabled) return [];
  if (layout.early) {
    const earlyOpenMs = Math.min(40000, outerZoneOpenMs);
    return [
      { group: 'outer_barrier', tiles: layout.early, openMs: earlyOpenMs, warningMs: Math.min(zoneWarningMs, earlyOpenMs) },
      { group: 'outer_barrier', tiles: layout.middle, openMs: outerZoneOpenMs, warningMs: zoneWarningMs },
      { group: 'outer_barrier', tiles: layout.minorOuter, openMs: outerZoneOpenMs, warningMs: zoneWarningMs },
      { group: 'center_barrier', tiles: [...layout.majorOuter, ...layout.center], openMs: centerZoneOpenMs, warningMs: zoneWarningMs }
    ];
  }
  return [
    { group: 'outer_barrier', tiles: layout.outer, openMs: outerZoneOpenMs, warningMs: zoneWarningMs },
    { group: 'center_barrier', tiles: layout.center, openMs: centerZoneOpenMs, warningMs: zoneWarningMs }
  ];
}

export function zoneTiles(map, locked) {
  if (!map.zones) return map.tiles;
  const tiles = [...map.tiles];
  for (const group of [map.zones.outer, map.zones.center]) {
    for (const i of group) tiles[i] = locked ? '#' : '.';
  }
  return tiles.join('');
}

// On the 11-sector island, assign each squad member to a distinct least-populated sector and spread spawns out.
// On 3-zone arenas, keep each squad together in one outer zone.
export function squadSpawns(players, pools, width) {
  if (pools.length <= 3) {
    const available = shuffle(pools.map(pool => shuffle([...pool])));
    const squads = new Map();
    return players.map(({ squadId }) => {
      if (!squads.has(squadId)) {
        const pool = available[squads.size % available.length];
        const anchor = pool.pop();
        squads.set(squadId, { pool, anchor });
        return anchor;
      }
      const { pool, anchor } = squads.get(squadId);
      const distance = i => Math.abs(i % width - anchor % width) +
        Math.abs(Math.floor(i / width) - Math.floor(anchor / width));
      let best = 0;
      for (let i = 1; i < pool.length; i++) if (distance(pool[i]) < distance(pool[best])) best = i;
      return pool.splice(best, 1)[0];
    });
  }
  const zones = pools.map(pool => ({ pool, seats: [] }));
  const squads = new Map();
  players.forEach(({ squadId }, index) => {
    if (!squads.has(squadId)) squads.set(squadId, []);
    squads.get(squadId).push(index);
  });
  for (const members of shuffle([...squads.values()])) {
    const order = shuffle([...zones]).sort((a, b) => a.seats.length - b.seats.length);
    members.forEach((index, i) => order[i % order.length].seats.push(index));
  }
  const distance = (a, b) => Math.abs(a % width - b % width) + Math.abs(Math.floor(a / width) - Math.floor(b / width));
  const result = [];
  for (const { pool, seats } of zones) {
    if (!seats.length) continue;
    let best, bestScore = -1;
    for (let attempt = 0; attempt < 48 && bestScore < 1; attempt++) {
      const options = shuffle([...pool]), chosen = [];
      let score = 1;
      for (let n = 0; n < seats.length; n++) {
        let index = -1, quality = -1;
        for (let i = 0; i < options.length; i++) {
          let gap = 1;
          for (let j = 0; j < chosen.length; j++) {
            gap = Math.min(gap, distance(options[i], chosen[j]) / 4);
          }
          if (gap > quality) { index = i; quality = gap; }
          if (gap === 1) break;
        }
        chosen.push(options.splice(index, 1)[0]);
        score = Math.min(score, quality);
      }
      if (score > bestScore) { bestScore = score; best = chosen; }
    }
    seats.forEach((index, i) => { result[index] = best[i]; });
  }
  return result;
}
